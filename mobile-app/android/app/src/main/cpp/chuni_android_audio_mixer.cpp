// ChuniMate Android Native Low-Latency 32-Voice Lock-Free RAM PCM SFX Mixer
// Uses Android AAudio via runtime dlopen("libaaudio.so") so minSdk 24 builds
// cleanly and API < 26 devices gracefully fall back to SoundPool.
//
// IMMUTABLE GUARDRAILS:
// - Strictly uses AAUDIO_SHARING_MODE_SHARED (never exclusive).
// - NEVER requests Android AudioFocus so gameplay BGM MediaPlayer is 100%
//   undisturbed.
// - Real-time AAudio data callback is 100% lock-free, wait-free, and
//   allocation-free.

#include <aaudio/AAudio.h>
#include <android/log.h>
#include <dlfcn.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <mutex>
#include <thread>
#include <vector>

#define CHUNI_LOG_TAG "ChuniAndroidAudio"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, CHUNI_LOG_TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, CHUNI_LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, CHUNI_LOG_TAG, __VA_ARGS__)

#define CHUNI_EXPORT __attribute__((visibility("default")))

namespace {

constexpr int32_t kMaxSoundSlots = 32;
constexpr int32_t kMaxVoices = 32;
constexpr uint32_t kCmdRingCapacity = 256;
constexpr uint32_t kCmdRingMask = kCmdRingCapacity - 1;
constexpr size_t kMaxWavFileBytes = 16 * 1024 * 1024; // 16 MiB defense-in-depth cap
constexpr uint32_t kDefaultSampleRate = 48000;

static_assert((kCmdRingCapacity & kCmdRingMask) == 0,
              "kCmdRingCapacity must be a power of 2");

struct PcmBuffer {
    std::vector<float> stereoFrames; // interleaved L, R float32
    uint32_t frameCount = 0;
    uint32_t sampleRate = kDefaultSampleRate;
};

enum class CmdType : uint8_t {
    Trigger = 1,
    StopAll = 2,
};

struct MixerCmd {
    CmdType type = CmdType::Trigger;
    int32_t soundId = -1;
    float gain = 1.0f;
};

// Lock-free Single-Producer / Single-Consumer command ring buffer.
// Producer side uses an atomic_flag guard only against unexpected multi-thread
// Dart calls; the real-time AAudio consumer NEVER locks and uses strict
// acquire/release memory ordering.
class LockFreeCmdRing {
public:
    void reset() noexcept {
        while (producerLock_.test_and_set(std::memory_order_acquire)) {
            // Serialize against any in-flight producer push() before zeroing.
        }
        head_.store(0, std::memory_order_release);
        tail_.store(0, std::memory_order_release);
        producerLock_.clear(std::memory_order_release);
    }

    bool push(const MixerCmd& cmd) noexcept {
        while (producerLock_.test_and_set(std::memory_order_acquire)) {
            // Uncontended in single-isolate Dart; spins only on rare concurrent call.
        }
        const uint32_t head = head_.load(std::memory_order_relaxed);
        const uint32_t next = (head + 1u) & kCmdRingMask;
        bool ok = false;
        if (next != tail_.load(std::memory_order_acquire)) {
            ring_[head] = cmd;
            head_.store(next, std::memory_order_release);
            ok = true;
        }
        producerLock_.clear(std::memory_order_release);
        return ok;
    }

    bool pop(MixerCmd& out) noexcept {
        const uint32_t tail = tail_.load(std::memory_order_relaxed);
        if (tail == head_.load(std::memory_order_acquire)) {
            return false;
        }
        out = ring_[tail];
        tail_.store((tail + 1u) & kCmdRingMask, std::memory_order_release);
        return true;
    }

private:
    alignas(64) std::atomic<uint32_t> head_{0};
    alignas(64) std::atomic<uint32_t> tail_{0};
    std::atomic_flag producerLock_ = ATOMIC_FLAG_INIT;
    MixerCmd ring_[kCmdRingCapacity]{};
};

struct Voice {
    const PcmBuffer* buffer = nullptr;
    uint32_t cursorFrame = 0;
    float gain = 1.0f;
    bool active = false;
};

// Smooth C1-continuous soft clipper: linear passthrough for |x| <= 0.85,
// asymptotic compression into (-1.0, +1.0) above 0.85 so stacked chords never
// harshly clip or wrap.
inline float softClip(float x) noexcept {
    const float ax = std::fabs(x);
    if (ax <= 0.85f) {
        return x;
    }
    const float excess = (ax - 0.85f) / 0.15f;
    const float compressed = 0.85f + 0.15f * (excess / (1.0f + excess));
    return x >= 0.0f ? compressed : -compressed;
}

inline uint16_t readU16LE(const uint8_t* p) noexcept {
    return static_cast<uint16_t>(p[0]) |
           (static_cast<uint16_t>(p[1]) << 8);
}

inline uint32_t readU32LE(const uint8_t* p) noexcept {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

inline int16_t readI16LE(const uint8_t* p) noexcept {
    return static_cast<int16_t>(readU16LE(p));
}

inline int32_t readI32LE(const uint8_t* p) noexcept {
    return static_cast<int32_t>(readU32LE(p));
}

inline float readF32LE(const uint8_t* p) noexcept {
    uint32_t bits = readU32LE(p);
    float val = 0.0f;
    std::memcpy(&val, &bits, sizeof(float));
    return val;
}

inline double readF64LE(const uint8_t* p) noexcept {
    uint64_t lo = readU32LE(p);
    uint64_t hi = readU32LE(p + 4);
    uint64_t bits = lo | (hi << 32);
    double val = 0.0;
    std::memcpy(&val, &bits, sizeof(double));
    return val;
}

// Parses a standard RIFF/WAVE file (PCM 8/16/24/32-bit, IEEE Float 32/64-bit,
// WAVE_FORMAT_EXTENSIBLE, mono/stereo/multichannel) into interleaved stereo
// float32 PCM at its native sample rate.
bool decodeWavFileToStereoFloat(const char* filePath, PcmBuffer& out) {
    if (filePath == nullptr || filePath[0] == '\0') {
        return false;
    }

    std::ifstream ifs(filePath, std::ios::binary | std::ios::ate);
    if (!ifs.is_open()) {
        return false;
    }

    const std::streamoff rawSize = ifs.tellg();
    if (rawSize < 44 || static_cast<size_t>(rawSize) > kMaxWavFileBytes) {
        return false;
    }

    std::vector<uint8_t> bytes(static_cast<size_t>(rawSize));
    ifs.seekg(0, std::ios::beg);
    if (!ifs.read(reinterpret_cast<char*>(bytes.data()), rawSize)) {
        return false;
    }

    const uint8_t* base = bytes.data();
    const size_t total = bytes.size();
    if (std::memcmp(base, "RIFF", 4) != 0 ||
        std::memcmp(base + 8, "WAVE", 4) != 0) {
        return false;
    }

    bool foundFmt = false;
    bool foundData = false;
    uint16_t audioFormat = 0;
    uint16_t numChannels = 0;
    uint32_t sampleRate = 0;
    uint16_t blockAlign = 0;
    uint16_t bitsPerSample = 0;
    size_t dataOffset = 0;
    size_t dataSize = 0;

    size_t offset = 12;
    while (offset + 8 <= total) {
        const uint8_t* chunkHdr = base + offset;
        const uint32_t chunkSize = readU32LE(chunkHdr + 4);
        const size_t chunkDataOffset = offset + 8;
        if (chunkDataOffset > total) {
            break;
        }
        const size_t clampedChunkSize =
            std::min<size_t>(chunkSize, total - chunkDataOffset);

        if (std::memcmp(chunkHdr, "fmt ", 4) == 0 && clampedChunkSize >= 16) {
            const uint8_t* fmt = base + chunkDataOffset;
            audioFormat = readU16LE(fmt + 0);
            numChannels = readU16LE(fmt + 2);
            sampleRate = readU32LE(fmt + 4);
            blockAlign = readU16LE(fmt + 12);
            bitsPerSample = readU16LE(fmt + 14);

            // WAVE_FORMAT_EXTENSIBLE (0xFFFE): inspect SubFormat GUID first 2 bytes.
            if (audioFormat == 0xFFFE && clampedChunkSize >= 40) {
                audioFormat = readU16LE(fmt + 24);
            }
            foundFmt = true;
        } else if (std::memcmp(chunkHdr, "data", 4) == 0) {
            dataOffset = chunkDataOffset;
            dataSize = clampedChunkSize;
            foundData = true;
        }

        // RIFF chunks are 2-byte word-aligned.
        const size_t paddedSize =
            static_cast<size_t>(chunkSize) + (static_cast<size_t>(chunkSize) & 1u);
        if (paddedSize > total - chunkDataOffset) {
            break;
        }
        offset = chunkDataOffset + paddedSize;
    }

    if (!foundFmt || !foundData || dataSize == 0) {
        return false;
    }
    if (numChannels == 0 || numChannels > 8) {
        return false;
    }
    if (sampleRate < 8000 || sampleRate > 192000) {
        return false;
    }

    const bool isPcm = (audioFormat == 1);
    const bool isFloat = (audioFormat == 3);
    if (!isPcm && !isFloat) {
        return false;
    }
    if (isPcm && bitsPerSample != 8 && bitsPerSample != 16 &&
        bitsPerSample != 24 && bitsPerSample != 32) {
        return false;
    }
    if (isFloat && bitsPerSample != 32 && bitsPerSample != 64) {
        return false;
    }

    const uint32_t bytesPerSample = bitsPerSample / 8;
    const uint32_t frameStride =
        blockAlign >= numChannels * bytesPerSample
            ? blockAlign
            : static_cast<uint32_t>(numChannels) * bytesPerSample;
    if (frameStride == 0) {
        return false;
    }

    const uint32_t frameCount = static_cast<uint32_t>(dataSize / frameStride);
    if (frameCount == 0) {
        return false;
    }

    auto readSample = [&](const uint8_t* ptr) noexcept -> float {
        if (isPcm) {
            switch (bitsPerSample) {
                case 8:
                    return (static_cast<float>(ptr[0]) - 128.0f) * (1.0f / 128.0f);
                case 16:
                    return static_cast<float>(readI16LE(ptr)) * (1.0f / 32768.0f);
                case 24: {
                    int32_t v = static_cast<int32_t>(ptr[0]) |
                                (static_cast<int32_t>(ptr[1]) << 8) |
                                (static_cast<int32_t>(ptr[2]) << 16);
                    if (v & 0x800000) {
                        v |= ~0xFFFFFF;
                    }
                    return static_cast<float>(v) * (1.0f / 8388608.0f);
                }
                case 32:
                    return static_cast<float>(
                        static_cast<double>(readI32LE(ptr)) / 2147483648.0);
                default:
                    return 0.0f;
            }
        } else {
            if (bitsPerSample == 32) {
                const float s = readF32LE(ptr);
                return std::isfinite(s) ? s : 0.0f;
            }
            const double d = readF64LE(ptr);
            return std::isfinite(d) ? static_cast<float>(d) : 0.0f;
        }
    };

    out.stereoFrames.resize(static_cast<size_t>(frameCount) * 2u);
    out.frameCount = frameCount;
    out.sampleRate = sampleRate;

    const uint8_t* pcmBase = base + dataOffset;
    for (uint32_t f = 0; f < frameCount; ++f) {
        const uint8_t* framePtr = pcmBase + static_cast<size_t>(f) * frameStride;
        const float left = readSample(framePtr);
        const float right = (numChannels >= 2)
                                ? readSample(framePtr + bytesPerSample)
                                : left;
        out.stereoFrames[static_cast<size_t>(f) * 2u] = left;
        out.stereoFrames[static_cast<size_t>(f) * 2u + 1u] = right;
    }
    return true;
}

// Linearly resamples interleaved stereo float32 PCM from src.sampleRate to
// targetSampleRate. Exact memcpy fast path when sample rates match.
PcmBuffer* resampleStereoFloat(const PcmBuffer& src, uint32_t targetSampleRate) {
    if (src.frameCount == 0 || src.sampleRate == 0 || targetSampleRate == 0) {
        return nullptr;
    }
    auto* dst = new PcmBuffer();
    dst->sampleRate = targetSampleRate;

    if (src.sampleRate == targetSampleRate) {
        dst->frameCount = src.frameCount;
        dst->stereoFrames = src.stereoFrames;
        return dst;
    }

    const double ratio =
        static_cast<double>(src.sampleRate) / static_cast<double>(targetSampleRate);
    const uint32_t outFrames = std::max<uint32_t>(
        1u,
        static_cast<uint32_t>(std::llround(
            static_cast<double>(src.frameCount) / ratio)));
    dst->frameCount = outFrames;
    dst->stereoFrames.resize(static_cast<size_t>(outFrames) * 2u);

    const uint32_t maxSrcIdx = src.frameCount - 1u;
    const float* s = src.stereoFrames.data();
    float* d = dst->stereoFrames.data();

    for (uint32_t i = 0; i < outFrames; ++i) {
        const double srcPos = static_cast<double>(i) * ratio;
        uint32_t i0 = static_cast<uint32_t>(srcPos);
        if (i0 > maxSrcIdx) {
            i0 = maxSrcIdx;
        }
        const uint32_t i1 = (i0 < maxSrcIdx) ? (i0 + 1u) : maxSrcIdx;
        const float frac = static_cast<float>(srcPos - static_cast<double>(i0));
        const float invFrac = 1.0f - frac;

        const size_t p0 = static_cast<size_t>(i0) * 2u;
        const size_t p1 = static_cast<size_t>(i1) * 2u;
        d[static_cast<size_t>(i) * 2u] = s[p0] * invFrac + s[p1] * frac;
        d[static_cast<size_t>(i) * 2u + 1u] = s[p0 + 1u] * invFrac + s[p1 + 1u] * frac;
    }
    return dst;
}

// Runtime-resolved AAudio C API pointers via dlopen("libaaudio.so").
struct AAudioApi {
    void* libHandle = nullptr;

    aaudio_result_t (*createStreamBuilder)(AAudioStreamBuilder**) = nullptr;
    void (*builderSetDirection)(AAudioStreamBuilder*, aaudio_direction_t) = nullptr;
    void (*builderSetSampleRate)(AAudioStreamBuilder*, int32_t) = nullptr;
    void (*builderSetChannelCount)(AAudioStreamBuilder*, int32_t) = nullptr;
    void (*builderSetFormat)(AAudioStreamBuilder*, aaudio_format_t) = nullptr;
    void (*builderSetSharingMode)(AAudioStreamBuilder*, aaudio_sharing_mode_t) = nullptr;
    void (*builderSetPerformanceMode)(AAudioStreamBuilder*, aaudio_performance_mode_t) = nullptr;
    void (*builderSetUsage)(AAudioStreamBuilder*, aaudio_usage_t) = nullptr;             // API 28+ optional
    void (*builderSetContentType)(AAudioStreamBuilder*, aaudio_content_type_t) = nullptr; // API 28+ optional
    void (*builderSetDataCallback)(AAudioStreamBuilder*, AAudioStream_dataCallback, void*) = nullptr;
    void (*builderSetErrorCallback)(AAudioStreamBuilder*, AAudioStream_errorCallback, void*) = nullptr;
    aaudio_result_t (*builderOpenStream)(AAudioStreamBuilder*, AAudioStream**) = nullptr;
    aaudio_result_t (*builderDelete)(AAudioStreamBuilder*) = nullptr;

    aaudio_result_t (*streamClose)(AAudioStream*) = nullptr;
    aaudio_result_t (*streamRequestStart)(AAudioStream*) = nullptr;
    aaudio_result_t (*streamRequestPause)(AAudioStream*) = nullptr;
    aaudio_result_t (*streamRequestFlush)(AAudioStream*) = nullptr;
    aaudio_result_t (*streamRequestStop)(AAudioStream*) = nullptr;
    aaudio_stream_state_t (*streamGetState)(AAudioStream*) = nullptr;
    aaudio_result_t (*streamWaitForStateChange)(
        AAudioStream*, aaudio_stream_state_t, aaudio_stream_state_t*, int64_t) = nullptr;
    aaudio_result_t (*streamSetBufferSizeInFrames)(AAudioStream*, int32_t) = nullptr;
    int32_t (*streamGetFramesPerBurst)(AAudioStream*) = nullptr;
    int32_t (*streamGetBufferCapacityInFrames)(AAudioStream*) = nullptr;
    int32_t (*streamGetSampleRate)(AAudioStream*) = nullptr;
    int32_t (*streamGetChannelCount)(AAudioStream*) = nullptr;
    aaudio_format_t (*streamGetFormat)(AAudioStream*) = nullptr;

    bool load() {
        if (libHandle != nullptr) {
            return true;
        }
        libHandle = dlopen("libaaudio.so", RTLD_NOW);
        if (libHandle == nullptr) {
            LOGI("libaaudio.so unavailable (API < 26); falling back to SoundPool");
            return false;
        }

        auto loadReq = [this](auto& fnPtr, const char* name) -> bool {
            fnPtr = reinterpret_cast<std::remove_reference_t<decltype(fnPtr)>>(
                dlsym(libHandle, name));
            return fnPtr != nullptr;
        };
        auto loadOpt = [this](auto& fnPtr, const char* name) {
            fnPtr = reinterpret_cast<std::remove_reference_t<decltype(fnPtr)>>(
                dlsym(libHandle, name));
        };

        const bool ok =
            loadReq(createStreamBuilder, "AAudio_createStreamBuilder") &&
            loadReq(builderSetDirection, "AAudioStreamBuilder_setDirection") &&
            loadReq(builderSetSampleRate, "AAudioStreamBuilder_setSampleRate") &&
            loadReq(builderSetChannelCount, "AAudioStreamBuilder_setChannelCount") &&
            loadReq(builderSetFormat, "AAudioStreamBuilder_setFormat") &&
            loadReq(builderSetSharingMode, "AAudioStreamBuilder_setSharingMode") &&
            loadReq(builderSetPerformanceMode, "AAudioStreamBuilder_setPerformanceMode") &&
            loadReq(builderSetDataCallback, "AAudioStreamBuilder_setDataCallback") &&
            loadReq(builderSetErrorCallback, "AAudioStreamBuilder_setErrorCallback") &&
            loadReq(builderOpenStream, "AAudioStreamBuilder_openStream") &&
            loadReq(builderDelete, "AAudioStreamBuilder_delete") &&
            loadReq(streamClose, "AAudioStream_close") &&
            loadReq(streamRequestStart, "AAudioStream_requestStart") &&
            loadReq(streamRequestPause, "AAudioStream_requestPause") &&
            loadReq(streamRequestFlush, "AAudioStream_requestFlush") &&
            loadReq(streamRequestStop, "AAudioStream_requestStop") &&
            loadReq(streamGetState, "AAudioStream_getState") &&
            loadReq(streamWaitForStateChange, "AAudioStream_waitForStateChange") &&
            loadReq(streamSetBufferSizeInFrames, "AAudioStream_setBufferSizeInFrames") &&
            loadReq(streamGetFramesPerBurst, "AAudioStream_getFramesPerBurst") &&
            loadReq(streamGetBufferCapacityInFrames, "AAudioStream_getBufferCapacityInFrames") &&
            loadReq(streamGetSampleRate, "AAudioStream_getSampleRate") &&
            loadReq(streamGetChannelCount, "AAudioStream_getChannelCount") &&
            loadReq(streamGetFormat, "AAudioStream_getFormat");

        // Optional API 28+ attributes.
        loadOpt(builderSetUsage, "AAudioStreamBuilder_setUsage");
        loadOpt(builderSetContentType, "AAudioStreamBuilder_setContentType");

        if (!ok) {
            LOGW("Failed to resolve required AAudio symbols; closing libaaudio.so");
            unload();
            return false;
        }
        return true;
    }

    void unload() {
        if (libHandle != nullptr) {
            dlclose(libHandle);
            libHandle = nullptr;
        }
        *this = AAudioApi{};
    }
};

class ChuniAndroidAudioMixer {
public:
    ChuniAndroidAudioMixer() {
        for (int i = 0; i < kMaxSoundSlots; ++i) {
            activeBuffers_[i].store(nullptr, std::memory_order_relaxed);
            sourceBuffers_[i] = nullptr;
        }
    }

    ~ChuniAndroidAudioMixer() {
        dispose();
    }

    int32_t init() {
        std::lock_guard<std::mutex> lock(controlMutex_);
        if (initialized_ && stream_ != nullptr &&
            streamRunning_.load(std::memory_order_acquire)) {
            return 1;
        }

        if (!api_.load()) {
            return 0;
        }

        disposing_.store(false, std::memory_order_release);
        paused_.store(false, std::memory_order_release);

        {
            std::lock_guard<std::mutex> rlock(restartMutex_);
            shutdownHelper_ = false;
            restartRequested_ = false;
        }

        if (!openAndStartStreamLocked()) {
            api_.unload();
            initialized_ = false;
            return 0;
        }

        initialized_ = true;
        if (!helperThread_.joinable()) {
            helperThread_ = std::thread(&ChuniAndroidAudioMixer::recoveryLoop, this);
        }
        return 1;
    }

    int32_t loadWav(int32_t soundId, const char* filePath) {
        if (soundId < 0 || soundId >= kMaxSoundSlots || filePath == nullptr) {
            return 0;
        }

        auto* decoded = new PcmBuffer();
        if (!decodeWavFileToStereoFloat(filePath, *decoded)) {
            delete decoded;
            return 0;
        }

        std::lock_guard<std::mutex> lock(controlMutex_);
        if (!initialized_) {
            delete decoded;
            return 0;
        }

        const uint32_t targetRate =
            streamSampleRate_ > 0 ? streamSampleRate_ : kDefaultSampleRate;
        PcmBuffer* resampled = resampleStereoFloat(*decoded, targetRate);
        if (resampled == nullptr) {
            delete decoded;
            return 0;
        }

        // Keep decoded source buffer (control-thread only) so stream sample-rate
        // changes on route switch can transparently re-resample without disk I/O.
        delete sourceBuffers_[soundId];
        sourceBuffers_[soundId] = decoded;

        // Publish resampled buffer lock-free for real-time AAudio callback.
        // Never free previous buffer while stream is open; hold in retiredBuffers_
        // until stream close or dispose().
        const PcmBuffer* oldBuf =
            activeBuffers_[soundId].exchange(resampled, std::memory_order_acq_rel);
        if (oldBuf != nullptr) {
            retiredBuffers_.push_back(oldBuf);
        }
        return 1;
    }

    int32_t trigger(int32_t soundId, float gain) noexcept {
        if (soundId < 0 || soundId >= kMaxSoundSlots) {
            return 0;
        }
        if (!streamRunning_.load(std::memory_order_acquire)) {
            return 0;
        }
        if (paused_.load(std::memory_order_relaxed)) {
            return 0;
        }
        // Only check non-null on the producer thread (never dereference PcmBuffer*,
        // as recoveryLoop may swap & delete old buffers during stream reopen).
        // resampleStereoFloat guarantees frameCount >= 1 for all published buffers.
        if (activeBuffers_[soundId].load(std::memory_order_acquire) == nullptr) {
            return 0;
        }
        const float clampedGain = gain < 0.0f ? 0.0f : (gain > 2.0f ? 2.0f : gain);
        if (clampedGain <= 0.0001f) {
            return 1;
        }
        return cmdRing_.push(MixerCmd{CmdType::Trigger, soundId, clampedGain}) ? 1 : 0;
    }

    void stopAll() noexcept {
        if (!streamRunning_.load(std::memory_order_acquire)) {
            return;
        }
        cmdRing_.push(MixerCmd{CmdType::StopAll, -1, 0.0f});
    }

    void setMasterVolume(float volume) noexcept {
        const float clamped =
            volume < 0.0f ? 0.0f : (volume > 1.0f ? 1.0f : volume);
        masterVolume_.store(clamped, std::memory_order_relaxed);
    }

    void pause() {
        std::lock_guard<std::mutex> lock(controlMutex_);
        if (!initialized_) {
            return;
        }
        paused_.store(true, std::memory_order_release);
        streamRunning_.store(false, std::memory_order_release);
        if (stream_ != nullptr && api_.streamRequestPause != nullptr) {
            aaudio_result_t res = api_.streamRequestPause(stream_);
            if (res == AAUDIO_OK) {
                aaudio_stream_state_t nextState = AAUDIO_STREAM_STATE_UNINITIALIZED;
                api_.streamWaitForStateChange(
                    stream_,
                    AAUDIO_STREAM_STATE_PAUSING,
                    &nextState,
                    100 * 1000000LL);
                if (api_.streamRequestFlush != nullptr) {
                    api_.streamRequestFlush(stream_);
                }
            } else if (api_.streamRequestStop != nullptr) {
                api_.streamRequestStop(stream_);
            }
        }
    }

    void resume() {
        std::lock_guard<std::mutex> lock(controlMutex_);
        if (!initialized_) {
            return;
        }
        paused_.store(false, std::memory_order_release);
        if (stream_ != nullptr && api_.streamGetState != nullptr) {
            const aaudio_stream_state_t state = api_.streamGetState(stream_);
            if (state == AAUDIO_STREAM_STATE_STARTED ||
                state == AAUDIO_STREAM_STATE_STARTING) {
                streamRunning_.store(true, std::memory_order_release);
                return;
            }
            if (state != AAUDIO_STREAM_STATE_DISCONNECTED &&
                state != AAUDIO_STREAM_STATE_CLOSED &&
                state != AAUDIO_STREAM_STATE_CLOSING) {
                const aaudio_result_t res = api_.streamRequestStart(stream_);
                if (res == AAUDIO_OK) {
                    streamRunning_.store(true, std::memory_order_release);
                    return;
                }
            }
        }
        // Stream was disconnected or closed; reopen cleanly.
        openAndStartStreamLocked();
    }

    void dispose() {
        disposing_.store(true, std::memory_order_release);
        streamRunning_.store(false, std::memory_order_release);

        // Stop and join recovery helper thread WITHOUT holding controlMutex_
        // to avoid any possible lock-order inversion.
        {
            std::lock_guard<std::mutex> rlock(restartMutex_);
            shutdownHelper_ = true;
            restartRequested_ = false;
        }
        restartCv_.notify_all();
        if (helperThread_.joinable()) {
            helperThread_.join();
        }

        std::lock_guard<std::mutex> lock(controlMutex_);
        closeStreamLocked();

        for (int i = 0; i < kMaxSoundSlots; ++i) {
            const PcmBuffer* buf =
                activeBuffers_[i].exchange(nullptr, std::memory_order_acq_rel);
            delete buf;
            delete sourceBuffers_[i];
            sourceBuffers_[i] = nullptr;
        }
        freeRetiredBuffersLocked();
        cmdRing_.reset();
        initialized_ = false;
        paused_.store(false, std::memory_order_release);
        api_.unload();
    }

private:
    void freeRetiredBuffersLocked() {
        for (const PcmBuffer* b : retiredBuffers_) {
            delete b;
        }
        retiredBuffers_.clear();
    }

    void closeStreamLocked() {
        streamRunning_.store(false, std::memory_order_release);
        if (stream_ != nullptr) {
            if (api_.streamRequestStop != nullptr) {
                api_.streamRequestStop(stream_);
            }
            if (api_.streamClose != nullptr) {
                // AAudio guarantees no dataCallback or errorCallback executes
                // after AAudioStream_close() returns.
                api_.streamClose(stream_);
            }
            stream_ = nullptr;
        }
        for (int i = 0; i < kMaxVoices; ++i) {
            voices_[i] = Voice{};
        }
        freeRetiredBuffersLocked();
    }

    bool tryOpenStreamWithConfig(
        aaudio_format_t requestedFormat,
        aaudio_performance_mode_t perfMode,
        AAudioStream** outStream) {
        AAudioStreamBuilder* builder = nullptr;
        if (api_.createStreamBuilder(&builder) != AAUDIO_OK || builder == nullptr) {
            return false;
        }

        api_.builderSetDirection(builder, AAUDIO_DIRECTION_OUTPUT);
        // IMMUTABLE GUARDRAIL: SHARED mode only, zero AudioFocus requests!
        api_.builderSetSharingMode(builder, AAUDIO_SHARING_MODE_SHARED);
        api_.builderSetPerformanceMode(builder, perfMode);
        api_.builderSetChannelCount(builder, 2);
        api_.builderSetFormat(builder, requestedFormat);
        api_.builderSetSampleRate(builder, AAUDIO_UNSPECIFIED);
        if (api_.builderSetUsage != nullptr) {
            api_.builderSetUsage(builder, AAUDIO_USAGE_GAME);
        }
        if (api_.builderSetContentType != nullptr) {
            api_.builderSetContentType(builder, AAUDIO_CONTENT_TYPE_SONIFICATION);
        }
        api_.builderSetDataCallback(
            builder, &ChuniAndroidAudioMixer::dataCallbackTrampoline, this);
        api_.builderSetErrorCallback(
            builder, &ChuniAndroidAudioMixer::errorCallbackTrampoline, this);

        const aaudio_result_t res = api_.builderOpenStream(builder, outStream);
        api_.builderDelete(builder);
        return (res == AAUDIO_OK && *outStream != nullptr);
    }

    bool openAndStartStreamLocked() {
        closeStreamLocked();
        cmdRing_.reset();

        AAudioStream* stream = nullptr;
        bool opened = tryOpenStreamWithConfig(
            AAUDIO_FORMAT_PCM_FLOAT, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY, &stream);
        if (!opened) {
            opened = tryOpenStreamWithConfig(
                AAUDIO_FORMAT_PCM_I16, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY, &stream);
        }
        if (!opened) {
            opened = tryOpenStreamWithConfig(
                AAUDIO_FORMAT_PCM_FLOAT, AAUDIO_PERFORMANCE_MODE_NONE, &stream);
        }
        if (!opened) {
            opened = tryOpenStreamWithConfig(
                AAUDIO_FORMAT_PCM_I16, AAUDIO_PERFORMANCE_MODE_NONE, &stream);
        }
        if (!opened || stream == nullptr) {
            LOGE("Failed to open AAudio stream in any mode");
            return false;
        }

        const int32_t rawRate = api_.streamGetSampleRate(stream);
        const uint32_t newRate =
            (rawRate >= 8000 && rawRate <= 192000)
                ? static_cast<uint32_t>(rawRate)
                : kDefaultSampleRate;
        const int32_t channels = api_.streamGetChannelCount(stream);
        const aaudio_format_t format = api_.streamGetFormat(stream);

        // Tune buffer to 2 bursts (clamped to capacity) for minimal latency without xruns.
        const int32_t framesPerBurst = api_.streamGetFramesPerBurst(stream);
        const int32_t capacity = api_.streamGetBufferCapacityInFrames(stream);
        if (framesPerBurst > 0 && capacity > 0) {
            const int32_t targetBufferFrames =
                std::min<int32_t>(capacity, framesPerBurst * 2);
            api_.streamSetBufferSizeInFrames(stream, targetBufferFrames);
        }

        // If device route changed sample rate (e.g. 48kHz -> 44.1kHz Bluetooth),
        // rebuild resampled RAM buffers while stream is closed/stopped.
        if (newRate != streamSampleRate_) {
            streamSampleRate_ = newRate;
            for (int i = 0; i < kMaxSoundSlots; ++i) {
                if (sourceBuffers_[i] != nullptr) {
                    PcmBuffer* resampled =
                        resampleStereoFloat(*sourceBuffers_[i], newRate);
                    if (resampled != nullptr) {
                        const PcmBuffer* oldBuf = activeBuffers_[i].exchange(
                            resampled, std::memory_order_acq_rel);
                        delete oldBuf;
                    }
                }
            }
        }

        stream_ = stream;
        actualChannels_ = channels > 0 ? channels : 2;
        actualFormat_ = format;

        const aaudio_result_t startRes = api_.streamRequestStart(stream_);
        if (startRes != AAUDIO_OK) {
            LOGE("AAudioStream_requestStart failed (%d)", static_cast<int>(startRes));
            closeStreamLocked();
            return false;
        }

        streamRunning_.store(true, std::memory_order_release);
        LOGI("AAudio 32-voice mixer started: rate=%u ch=%d fmt=%d burst=%d",
             streamSampleRate_, actualChannels_, static_cast<int>(actualFormat_),
             framesPerBurst);
        return true;
    }

    void recoveryLoop() {
        while (true) {
            {
                std::unique_lock<std::mutex> lk(restartMutex_);
                restartCv_.wait(lk, [this] {
                    return shutdownHelper_ || restartRequested_;
                });
                if (shutdownHelper_) {
                    return;
                }
                restartRequested_ = false;
            }

            // Brief backoff for AudioFlinger route transition (headset/BT switch).
            constexpr int kBackoffMs[3] = {60, 180, 400};
            for (int attempt = 0; attempt < 3; ++attempt) {
                {
                    std::unique_lock<std::mutex> lk(restartMutex_);
                    if (restartCv_.wait_for(
                            lk,
                            std::chrono::milliseconds(kBackoffMs[attempt]),
                            [this] { return shutdownHelper_; })) {
                        return;
                    }
                }

                if (disposing_.load(std::memory_order_acquire)) {
                    return;
                }

                std::lock_guard<std::mutex> lock(controlMutex_);
                if (!initialized_ || disposing_.load(std::memory_order_acquire)) {
                    return;
                }
                if (paused_.load(std::memory_order_acquire)) {
                    closeStreamLocked();
                    break;
                }
                if (openAndStartStreamLocked()) {
                    break;
                }
            }
        }
    }

    static aaudio_data_callback_result_t dataCallbackTrampoline(
        AAudioStream* stream,
        void* userData,
        void* audioData,
        int32_t numFrames) {
        auto* self = static_cast<ChuniAndroidAudioMixer*>(userData);
        if (self == nullptr) {
            return AAUDIO_CALLBACK_RESULT_STOP;
        }
        return self->onAudioData(stream, audioData, numFrames);
    }

    static void errorCallbackTrampoline(
        AAudioStream* stream,
        void* userData,
        aaudio_result_t error) {
        auto* self = static_cast<ChuniAndroidAudioMixer*>(userData);
        if (self != nullptr) {
            self->onStreamError(stream, error);
        }
    }

    void onStreamError(AAudioStream* /*stream*/, aaudio_result_t error) {
        if (disposing_.load(std::memory_order_acquire)) {
            return;
        }
        LOGW("AAudio stream error=%d; triggering background restart",
             static_cast<int>(error));
        streamRunning_.store(false, std::memory_order_release);
        {
            std::lock_guard<std::mutex> rlock(restartMutex_);
            if (!shutdownHelper_) {
                restartRequested_ = true;
            }
        }
        restartCv_.notify_one();
    }

    void drainCommandsRT() noexcept {
        MixerCmd cmd;
        while (cmdRing_.pop(cmd)) {
            if (cmd.type == CmdType::StopAll) {
                for (int i = 0; i < kMaxVoices; ++i) {
                    voices_[i].active = false;
                    voices_[i].buffer = nullptr;
                }
                continue;
            }
            if (cmd.soundId < 0 || cmd.soundId >= kMaxSoundSlots) {
                continue;
            }
            const PcmBuffer* buf =
                activeBuffers_[cmd.soundId].load(std::memory_order_acquire);
            if (buf == nullptr || buf->frameCount == 0) {
                continue;
            }

            // Pick a free voice first; if all 32 voices are busy, steal the
            // voice with the fewest remaining frames to minimize tail clicks.
            int targetIdx = -1;
            uint32_t minRemaining = UINT32_MAX;
            int stealIdx = 0;
            for (int i = 0; i < kMaxVoices; ++i) {
                if (!voices_[i].active) {
                    targetIdx = i;
                    break;
                }
                const uint32_t rem =
                    (voices_[i].buffer != nullptr &&
                     voices_[i].cursorFrame < voices_[i].buffer->frameCount)
                        ? (voices_[i].buffer->frameCount - voices_[i].cursorFrame)
                        : 0u;
                if (rem < minRemaining) {
                    minRemaining = rem;
                    stealIdx = i;
                }
            }
            if (targetIdx < 0) {
                targetIdx = stealIdx;
            }
            voices_[targetIdx].buffer = buf;
            voices_[targetIdx].cursorFrame = 0;
            voices_[targetIdx].gain = cmd.gain;
            voices_[targetIdx].active = true;
        }
    }

    void mixStereoFloatChunkRT(
        float* stereoOut, uint32_t frames, float masterVol) noexcept {
        std::memset(stereoOut, 0, static_cast<size_t>(frames) * 2u * sizeof(float));

        for (int i = 0; i < kMaxVoices; ++i) {
            Voice& v = voices_[i];
            if (!v.active || v.buffer == nullptr) {
                continue;
            }
            const uint32_t remaining =
                v.cursorFrame < v.buffer->frameCount
                    ? (v.buffer->frameCount - v.cursorFrame)
                    : 0u;
            if (remaining == 0) {
                v.active = false;
                v.buffer = nullptr;
                continue;
            }
            const uint32_t toMix = std::min<uint32_t>(frames, remaining);
            const float g = v.gain * masterVol;
            const float* src =
                v.buffer->stereoFrames.data() + static_cast<size_t>(v.cursorFrame) * 2u;

            for (uint32_t f = 0; f < toMix; ++f) {
                const size_t idx = static_cast<size_t>(f) * 2u;
                stereoOut[idx] += src[idx] * g;
                stereoOut[idx + 1u] += src[idx + 1u] * g;
            }

            v.cursorFrame += toMix;
            if (v.cursorFrame >= v.buffer->frameCount) {
                v.active = false;
                v.buffer = nullptr;
            }
        }

        const size_t totalSamples = static_cast<size_t>(frames) * 2u;
        for (size_t s = 0; s < totalSamples; ++s) {
            stereoOut[s] = softClip(stereoOut[s]);
        }
    }

    aaudio_data_callback_result_t onAudioData(
        AAudioStream* /*stream*/,
        void* audioData,
        int32_t numFrames) noexcept {
        if (audioData == nullptr || numFrames <= 0) {
            return AAUDIO_CALLBACK_RESULT_CONTINUE;
        }

        drainCommandsRT();

        const uint32_t frames = static_cast<uint32_t>(numFrames);
        const int32_t channels = actualChannels_;
        const aaudio_format_t fmt = actualFormat_;
        const float masterVol = masterVolume_.load(std::memory_order_relaxed);
        const bool isPaused = paused_.load(std::memory_order_relaxed);

        // Fast path: 48kHz stereo float32 (99%+ Android devices).
        if (fmt == AAUDIO_FORMAT_PCM_FLOAT && channels == 2) {
            auto* out = static_cast<float*>(audioData);
            if (isPaused || masterVol <= 0.0001f) {
                std::memset(out, 0, static_cast<size_t>(frames) * 2u * sizeof(float));
                // Still advance active voices so silence doesn't freeze tails forever.
                if (!isPaused) {
                    advanceSilentVoicesRT(frames);
                }
                return AAUDIO_CALLBACK_RESULT_CONTINUE;
            }
            mixStereoFloatChunkRT(out, frames, masterVol);
            return AAUDIO_CALLBACK_RESULT_CONTINUE;
        }

        // Generic fallback for int16 or non-stereo streams (stack scratch, 0 alloc).
        constexpr uint32_t kChunkFrames = 256;
        float scratch[kChunkFrames * 2];
        uint32_t done = 0;

        while (done < frames) {
            const uint32_t chunk = std::min<uint32_t>(kChunkFrames, frames - done);
            if (isPaused || masterVol <= 0.0001f) {
                std::memset(scratch, 0, static_cast<size_t>(chunk) * 2u * sizeof(float));
                if (!isPaused) {
                    advanceSilentVoicesRT(chunk);
                }
            } else {
                mixStereoFloatChunkRT(scratch, chunk, masterVol);
            }

            if (fmt == AAUDIO_FORMAT_PCM_FLOAT) {
                auto* outF = static_cast<float*>(audioData) +
                             static_cast<size_t>(done) * static_cast<size_t>(channels);
                for (uint32_t f = 0; f < chunk; ++f) {
                    const float l = scratch[f * 2u];
                    const float r = scratch[f * 2u + 1u];
                    if (channels == 1) {
                        outF[f] = 0.5f * (l + r);
                    } else {
                        outF[f * channels] = l;
                        outF[f * channels + 1] = r;
                        for (int32_t c = 2; c < channels; ++c) {
                            outF[f * channels + c] = 0.0f;
                        }
                    }
                }
            } else if (fmt == AAUDIO_FORMAT_PCM_I16) {
                auto* outI16 = static_cast<int16_t*>(audioData) +
                               static_cast<size_t>(done) * static_cast<size_t>(channels);
                for (uint32_t f = 0; f < chunk; ++f) {
                    const float l = scratch[f * 2u];
                    const float r = scratch[f * 2u + 1u];
                    if (channels == 1) {
                        const float mono = 0.5f * (l + r);
                        outI16[f] = static_cast<int16_t>(
                            std::clamp(mono * 32767.0f, -32768.0f, 32767.0f));
                    } else {
                        outI16[f * channels] = static_cast<int16_t>(
                            std::clamp(l * 32767.0f, -32768.0f, 32767.0f));
                        outI16[f * channels + 1] = static_cast<int16_t>(
                            std::clamp(r * 32767.0f, -32768.0f, 32767.0f));
                        for (int32_t c = 2; c < channels; ++c) {
                            outI16[f * channels + c] = 0;
                        }
                    }
                }
            }
            done += chunk;
        }
        return AAUDIO_CALLBACK_RESULT_CONTINUE;
    }

    void advanceSilentVoicesRT(uint32_t frames) noexcept {
        for (int i = 0; i < kMaxVoices; ++i) {
            Voice& v = voices_[i];
            if (!v.active || v.buffer == nullptr) {
                continue;
            }
            v.cursorFrame += frames;
            if (v.cursorFrame >= v.buffer->frameCount) {
                v.active = false;
                v.buffer = nullptr;
            }
        }
    }

    AAudioApi api_;
    std::mutex controlMutex_;
    AAudioStream* stream_ = nullptr;
    bool initialized_ = false;
    uint32_t streamSampleRate_ = kDefaultSampleRate;
    int32_t actualChannels_ = 2;
    aaudio_format_t actualFormat_ = AAUDIO_FORMAT_PCM_FLOAT;

    std::atomic<bool> streamRunning_{false};
    std::atomic<bool> paused_{false};
    std::atomic<bool> disposing_{false};
    std::atomic<float> masterVolume_{1.0f};

    std::atomic<const PcmBuffer*> activeBuffers_[kMaxSoundSlots]{};
    PcmBuffer* sourceBuffers_[kMaxSoundSlots]{};
    std::vector<const PcmBuffer*> retiredBuffers_;

    LockFreeCmdRing cmdRing_;
    Voice voices_[kMaxVoices]{};

    std::mutex restartMutex_;
    std::condition_variable restartCv_;
    bool restartRequested_ = false;
    bool shutdownHelper_ = false;
    std::thread helperThread_;
};

ChuniAndroidAudioMixer& mixerInstance() {
    static ChuniAndroidAudioMixer instance;
    return instance;
}

} // namespace

extern "C" {

CHUNI_EXPORT int32_t chuni_android_sfx_init(void) {
    return mixerInstance().init();
}

CHUNI_EXPORT int32_t chuni_android_sfx_load_wav(
    int32_t sound_id, const char* file_path) {
    return mixerInstance().loadWav(sound_id, file_path);
}

CHUNI_EXPORT int32_t chuni_android_sfx_trigger(int32_t sound_id, float gain) {
    return mixerInstance().trigger(sound_id, gain);
}

CHUNI_EXPORT void chuni_android_sfx_set_master_volume(float volume) {
    mixerInstance().setMasterVolume(volume);
}

CHUNI_EXPORT void chuni_android_sfx_pause(void) {
    mixerInstance().pause();
}

CHUNI_EXPORT void chuni_android_sfx_resume(void) {
    mixerInstance().resume();
}

CHUNI_EXPORT void chuni_android_sfx_stop_all(void) {
    mixerInstance().stopAll();
}

CHUNI_EXPORT void chuni_android_sfx_dispose(void) {
    mixerInstance().dispose();
}

} // extern "C"
