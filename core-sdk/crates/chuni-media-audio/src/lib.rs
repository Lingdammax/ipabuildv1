//! Clean-room audio pipeline: native decoders + configurable CLI bridge + BPM synth fallback.
//! Owned by neon-media-audio.

pub mod catalog;
pub mod cli;
pub mod config;
pub mod native;
pub mod sfx;
pub mod synth;

pub use catalog::{
    compute_preview_start_ms, discover_system_voices, probe_preview_start_ms,
    AuthenticAudioCatalog, ResolvedSemanticSlot, SemanticAudioSlot, SystemVoiceProfile,
};
pub use chuni_types::*;
pub use config::{
    AudioDecoderConfig, DEFAULT_CONFIG_PATH, DEFAULT_VGMSTREAM_PATH, TARGET_BITS_PER_SAMPLE,
    TARGET_CHANNELS, TARGET_SAMPLE_RATE,
};
pub use native::{
    audio_input_priority_rank, probe_open_audio_candidates_for_stem,
    resolve_prioritized_audio_inputs, validate_ogg_file, verify_ogg_full_decode,
    OggDecodeVerification, OggSummary, OPEN_AUDIO_PRIORITY_EXTS,
};
pub use sfx::{
    ArchiveSubsongEntry, ArchiveSubsongIndex, SfxCategory, SfxCueEntry, SfxCueMap, SfxFallbackKind,
};
pub use synth::{
    AudioFallbackMeta, DEFAULT_FALLBACK_BPM, DEFAULT_FALLBACK_DURATION_MS,
    MAX_FALLBACK_DURATION_MS, MIN_FALLBACK_DURATION_MS,
};

pub const DEFAULT_OGG_BITRATE_KBPS: u32 = 192;
pub const DEFAULT_PREVIEW_FADE_IN_MS: f64 = 500.0;
pub const DEFAULT_PREVIEW_FADE_OUT_MS: f64 = 1_000.0;

use hound::{SampleFormat, WavReader};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::fs::File;
use std::io::{BufReader, Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

static TMP_SEQ: AtomicU64 = AtomicU64::new(1);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AudioTranscodeBackend {
    CacheHit,
    NativeSymphonia,
    ExternalVgmstream,
    ExternalFfmpeg,
    BpmSynthFallback,
    SfxSynthFallback,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AudioTranscodeReport {
    pub out_wav_path: PathBuf,
    pub source_path: Option<PathBuf>,
    pub backend: AudioTranscodeBackend,
    pub sample_rate: u32,
    pub channels: u16,
    pub bits_per_sample: u16,
    pub duration_ms: f64,
    pub bytes_written: u64,
    pub cache_hit: bool,
    pub warnings: Vec<String>,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WavSummary {
    pub sample_rate: u32,
    pub channels: u16,
    pub bits_per_sample: u16,
    pub is_int_pcm: bool,
    pub total_frames: u64,
    pub duration_ms: f64,
    pub file_bytes: u64,
}

/// Strictly validate that a file on disk is a non-empty RIFF/WAVE file (len > 44)
/// readable by `hound::WavReader`.
pub fn validate_wav_file(path: &Path) -> Option<WavSummary> {
    let meta = std::fs::metadata(path).ok()?;
    let file_bytes = meta.len();
    if !meta.is_file() || file_bytes <= 44 {
        return None;
    }

    // Fast header magic check: RIFF .... WAVE
    {
        let mut f = File::open(path).ok()?;
        let mut hdr = [0u8; 12];
        if f.read_exact(&mut hdr).is_err() {
            return None;
        }
        if &hdr[0..4] != b"RIFF" || &hdr[8..12] != b"WAVE" {
            return None;
        }
    }

    let file = File::open(path).ok()?;
    let reader = WavReader::new(BufReader::new(file)).ok()?;
    let spec = reader.spec();
    if spec.sample_rate == 0 || spec.channels == 0 {
        return None;
    }
    let total_frames = reader.duration() as u64;
    if total_frames == 0 {
        return None;
    }
    let duration_ms = (total_frames as f64 / spec.sample_rate as f64) * 1000.0;

    Some(WavSummary {
        sample_rate: spec.sample_rate,
        channels: spec.channels,
        bits_per_sample: spec.bits_per_sample,
        is_int_pcm: spec.sample_format == SampleFormat::Int,
        total_frames,
        duration_ms,
        file_bytes,
    })
}

/// Convenience predicate matching `vfs_ffi_arch.md` §3.1.
pub fn is_valid_pcm_wav(path: &Path) -> bool {
    validate_wav_file(path).is_some()
}

/// Compute a deterministic SHA-256 cache key for a `cue_id` and its candidate source files
/// (hashing cue_id + file sizes + first 64KB and last 64KB chunks per `vfs_ffi_arch.md` §3.1).
pub fn compute_cache_key(cue_id: i32, input_paths: &[PathBuf]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(b"chuni-audio-v1:");
    hasher.update(cue_id.to_le_bytes());

    for path in input_paths {
        if let Ok(meta) = std::fs::metadata(path) {
            if meta.is_file() {
                if let Some(name) = path.file_name().and_then(|n| n.to_str()) {
                    hasher.update(name.as_bytes());
                }
                let len = meta.len();
                hasher.update(len.to_le_bytes());
                if let Ok(mut f) = File::open(path) {
                    let mut buf = vec![0u8; 65_536];
                    if let Ok(n) = f.read(&mut buf) {
                        hasher.update(&buf[..n]);
                    }
                    if len > 65_536 {
                        let tail_offset = len.saturating_sub(65_536);
                        if f.seek(SeekFrom::Start(tail_offset)).is_ok() {
                            if let Ok(n) = f.read(&mut buf) {
                                hasher.update(&buf[..n]);
                            }
                        }
                    }
                }
            }
        }
    }

    let digest = hasher.finalize();
    format!("cue_{cue_id:06}_{}", &hex::encode(digest)[..16])
}

/// Build the canonical cache WAV file path inside `cache_dir`.
pub fn cache_wav_path(cache_dir: &Path, cue_id: i32, input_paths: &[PathBuf]) -> PathBuf {
    cache_dir.join(format!("{}.wav", compute_cache_key(cue_id, input_paths)))
}

struct TempFileGuard {
    path: PathBuf,
    armed: bool,
}

impl TempFileGuard {
    fn new(path: PathBuf) -> Self {
        Self { path, armed: true }
    }

    fn path(&self) -> &Path {
        &self.path
    }

    fn disarm(&mut self) {
        self.armed = false;
    }
}

impl Drop for TempFileGuard {
    fn drop(&mut self) {
        if self.armed {
            let _ = std::fs::remove_file(&self.path);
        }
    }
}

fn make_sibling_tmp_file(dst: &Path, ext: &str) -> ChuniResult<TempFileGuard> {
    let parent = dst
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    std::fs::create_dir_all(parent).map_err(|e| {
        ChuniError::Io(format!(
            "failed to create output directory {}: {e}",
            parent.display()
        ))
    })?;
    let stem = dst
        .file_stem()
        .and_then(|s| s.to_str())
        .filter(|s| !s.is_empty())
        .unwrap_or("audio");
    let pid = std::process::id();
    let seq = TMP_SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp_name = format!(".{stem}.{pid}.{seq}.tmp.{ext}");
    Ok(TempFileGuard::new(parent.join(tmp_name)))
}

fn make_sibling_tmp_wav(dst: &Path) -> ChuniResult<TempFileGuard> {
    make_sibling_tmp_file(dst, "wav")
}

fn make_sibling_tmp_ogg(dst: &Path) -> ChuniResult<TempFileGuard> {
    make_sibling_tmp_file(dst, "ogg")
}

/// Atomically replace `dst` with `tmp_guard` (handles Windows `rename` when `dst` exists).
fn commit_temp_file_with_validator<F>(
    tmp_guard: &mut TempFileGuard,
    dst: &Path,
    is_dst_valid: F,
) -> ChuniResult<()>
where
    F: Fn(&Path) -> bool,
{
    let tmp_path = tmp_guard.path().to_path_buf();

    // Fast path: destination does not exist (standard atomic rename on POSIX & Windows).
    match std::fs::rename(&tmp_path, dst) {
        Ok(()) => {
            tmp_guard.disarm();
            return Ok(());
        }
        Err(first_err) => {
            // If another thread concurrently wrote a valid output file to `dst`, keep it and clean up tmp.
            if dst.exists() && is_dst_valid(dst) {
                let _ = std::fs::remove_file(&tmp_path);
                tmp_guard.disarm();
                return Ok(());
            }

            // Destination existed as a corrupt/empty file (Windows rename won't overwrite).
            for _ in 0..3 {
                if dst.exists() {
                    let _ = std::fs::remove_file(dst);
                }
                if std::fs::rename(&tmp_path, dst).is_ok() {
                    tmp_guard.disarm();
                    return Ok(());
                }
                std::thread::sleep(Duration::from_millis(10));
            }

            Err(ChuniError::Io(format!(
                "atomic rename {} -> {} failed: {first_err}",
                tmp_path.display(),
                dst.display()
            )))
        }
    }
}

/// Atomically replace `dst` with `tmp_guard` (handles Windows `rename` when `dst` exists).
fn commit_temp_wav(tmp_guard: &mut TempFileGuard, dst: &Path) -> ChuniResult<()> {
    commit_temp_file_with_validator(tmp_guard, dst, |p| validate_wav_file(p).is_some())
}

/// Atomically replace `dst` with `tmp_guard` for `.ogg` files.
fn commit_temp_ogg(tmp_guard: &mut TempFileGuard, dst: &Path) -> ChuniResult<()> {
    commit_temp_file_with_validator(tmp_guard, dst, |p| validate_ogg_file(p).is_some())
}

fn is_ogg_output_path(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .map(|ext| ext.eq_ignore_ascii_case("ogg") || ext.eq_ignore_ascii_case("oga"))
        .unwrap_or(false)
}

#[derive(Debug, Clone)]
pub struct AudioPipeline {
    config: AudioDecoderConfig,
}

impl Default for AudioPipeline {
    fn default() -> Self {
        Self::from_config_path(None)
    }
}

impl AudioPipeline {
    pub fn new(mut config: AudioDecoderConfig) -> Self {
        config.auto_detect_missing_tools();
        Self { config }
    }

    pub fn from_config_path(config_path: Option<&Path>) -> Self {
        Self {
            config: AudioDecoderConfig::load_or_probe(config_path),
        }
    }

    pub fn config(&self) -> &AudioDecoderConfig {
        &self.config
    }

    fn target_sample_rate(&self) -> u32 {
        if self.config.sample_rate == 0 {
            TARGET_SAMPLE_RATE
        } else {
            self.config.sample_rate
        }
    }

    fn target_channels(&self) -> u16 {
        if self.config.channels == 0 {
            TARGET_CHANNELS
        } else {
            self.config.channels
        }
    }

    fn cli_timeout(&self) -> Duration {
        if let Some(ms) = self.config.timeout_ms {
            return Duration::from_millis(ms.max(1_000));
        }
        Duration::from_secs(self.config.cli_timeout_secs.max(5))
    }

    /// Dual-layer cache wrapper (`vfs_ffi_arch.md` §3.1): checks `out_wav_path` first, then
    /// `<cache_dir>/audio/cue_{cue_id:06}_{sha256_16}.wav`, and populates the shared cache
    /// atomically on miss.
    pub fn transcode_to_wav_with_cache(
        &self,
        input_paths: &[PathBuf],
        out_wav_path: &Path,
        cache_dir: Option<&Path>,
        meta: &AudioFallbackMeta,
    ) -> ChuniResult<AudioTranscodeReport> {
        if let Some(summary) = validate_wav_file(out_wav_path) {
            return Ok(AudioTranscodeReport {
                out_wav_path: out_wav_path.to_path_buf(),
                source_path: None,
                backend: AudioTranscodeBackend::CacheHit,
                sample_rate: summary.sample_rate,
                channels: summary.channels,
                bits_per_sample: summary.bits_per_sample,
                duration_ms: summary.duration_ms,
                bytes_written: summary.file_bytes,
                cache_hit: true,
                warnings: Vec::new(),
            });
        }

        if let Some(dir) = cache_dir {
            let shared_wav = cache_wav_path(&dir.join("audio"), meta.cue_id, input_paths);
            if shared_wav != out_wav_path {
                if let Some(summary) = validate_wav_file(&shared_wav) {
                    let mut tmp = make_sibling_tmp_wav(out_wav_path)?;
                    std::fs::copy(&shared_wav, tmp.path()).map_err(|e| {
                        ChuniError::Io(format!(
                            "copy shared audio cache {} -> {}: {e}",
                            shared_wav.display(),
                            tmp.path().display()
                        ))
                    })?;
                    commit_temp_wav(&mut tmp, out_wav_path)?;
                    return Ok(AudioTranscodeReport {
                        out_wav_path: out_wav_path.to_path_buf(),
                        source_path: Some(shared_wav),
                        backend: AudioTranscodeBackend::CacheHit,
                        sample_rate: summary.sample_rate,
                        channels: summary.channels,
                        bits_per_sample: summary.bits_per_sample,
                        duration_ms: summary.duration_ms,
                        bytes_written: summary.file_bytes,
                        cache_hit: true,
                        warnings: Vec::new(),
                    });
                }

                let report = self.transcode_to_wav(input_paths, out_wav_path, meta)?;
                if let Ok(mut cache_tmp) = make_sibling_tmp_wav(&shared_wav) {
                    if std::fs::copy(out_wav_path, cache_tmp.path()).is_ok() {
                        let _ = commit_temp_wav(&mut cache_tmp, &shared_wav);
                    }
                }
                return Ok(report);
            }
        }

        self.transcode_to_wav(input_paths, out_wav_path, meta)
    }

    /// Four-tier clean-room transcode pipeline. Always produces a standard 48kHz 16-bit stereo
    /// PCM WAV (written to a sibling `.tmp.wav` first, then atomically renamed to `out_wav_path`):
    /// 1. Cache hit (valid existing WAV header & len > 44)
    /// 2. Native pure-Rust `symphonia` + `hound` decoding & resampling
    /// 3. External open CLI bridge (`vgmstream-cli` preferred -> `ffmpeg`, no shell, timeout-guarded)
    /// 4. BPM-accurate beat guide WAV synthesizer fallback (`hound`)
    pub fn transcode_to_wav(
        &self,
        input_paths: &[PathBuf],
        out_wav_path: &Path,
        meta: &AudioFallbackMeta,
    ) -> ChuniResult<AudioTranscodeReport> {
        let target_sr = self.target_sample_rate();
        let target_ch = self.target_channels();
        let mut warnings = Vec::new();

        // ---------------------------------------------------------------------
        // Tier 1: Cache Hit
        // ---------------------------------------------------------------------
        if let Some(summary) = validate_wav_file(out_wav_path) {
            return Ok(AudioTranscodeReport {
                out_wav_path: out_wav_path.to_path_buf(),
                source_path: None,
                backend: AudioTranscodeBackend::CacheHit,
                sample_rate: summary.sample_rate,
                channels: summary.channels,
                bits_per_sample: summary.bits_per_sample,
                duration_ms: summary.duration_ms,
                bytes_written: summary.file_bytes,
                cache_hit: true,
                warnings,
            });
        }

        // ---------------------------------------------------------------------
        // Tier 2: Native Pure-Rust Decode (`symphonia` + `hound`)
        // Enforces canonical open-audio priority: `.ogg > .flac > .mp3 > .wav > .awb`.
        // ---------------------------------------------------------------------
        let prioritized_inputs = resolve_prioritized_audio_inputs(input_paths);
        for input in &prioritized_inputs {
            if !native::is_native_audio_candidate(input) {
                continue;
            }
            let mut tmp = make_sibling_tmp_wav(out_wav_path)?;
            match native::decode_with_symphonia(input, tmp.path(), target_sr, target_ch) {
                Ok(_) => {
                    if let Some(summary) = validate_wav_file(tmp.path()) {
                        commit_temp_wav(&mut tmp, out_wav_path)?;
                        return Ok(AudioTranscodeReport {
                            out_wav_path: out_wav_path.to_path_buf(),
                            source_path: Some(input.clone()),
                            backend: AudioTranscodeBackend::NativeSymphonia,
                            sample_rate: summary.sample_rate,
                            channels: summary.channels,
                            bits_per_sample: summary.bits_per_sample,
                            duration_ms: summary.duration_ms,
                            bytes_written: summary.file_bytes,
                            cache_hit: false,
                            warnings,
                        });
                    } else {
                        warnings.push(format!(
                            "native decode produced invalid wav for {}",
                            input.display()
                        ));
                    }
                }
                Err(e) => {
                    warnings.push(format!("native decode failed for {}: {e}", input.display()));
                }
            }
        }

        // ---------------------------------------------------------------------
        // Tier 3A: External CLI Bridge — `vgmstream-cli` (preferred)
        // ---------------------------------------------------------------------
        if let Some(vgm_exe) = self.config.resolved_vgmstream_path() {
            let candidates = cli::sort_inputs_for_vgmstream(input_paths);
            for input in candidates {
                let mut raw_tmp = make_sibling_tmp_wav(out_wav_path)?;
                let args = cli::build_vgmstream_args(&self.config, &input, raw_tmp.path());
                match cli::run_cli_with_timeout(&vgm_exe, &args, self.cli_timeout()) {
                    Ok(()) => {
                        match self.finalize_cli_wav(
                            &mut raw_tmp,
                            out_wav_path,
                            target_sr,
                            target_ch,
                        ) {
                            Ok(summary) => {
                                return Ok(AudioTranscodeReport {
                                    out_wav_path: out_wav_path.to_path_buf(),
                                    source_path: Some(input),
                                    backend: AudioTranscodeBackend::ExternalVgmstream,
                                    sample_rate: summary.sample_rate,
                                    channels: summary.channels,
                                    bits_per_sample: summary.bits_per_sample,
                                    duration_ms: summary.duration_ms,
                                    bytes_written: summary.file_bytes,
                                    cache_hit: false,
                                    warnings,
                                });
                            }
                            Err(e) => {
                                warnings.push(format!(
                                    "vgmstream output validation failed for {}: {e}",
                                    input.display()
                                ));
                            }
                        }
                    }
                    Err(e) => {
                        warnings.push(format!("vgmstream failed for {}: {e}", input.display()));
                    }
                }
            }
        }

        // ---------------------------------------------------------------------
        // Tier 3B: External CLI Bridge — `ffmpeg`
        // ---------------------------------------------------------------------
        if let Some(ffmpeg_exe) = self.config.resolved_ffmpeg_path() {
            let candidates = cli::sort_inputs_for_ffmpeg(input_paths);
            for input in candidates {
                let mut raw_tmp = make_sibling_tmp_wav(out_wav_path)?;
                let args = cli::build_ffmpeg_args(&self.config, &input, raw_tmp.path());
                match cli::run_cli_with_timeout(&ffmpeg_exe, &args, self.cli_timeout()) {
                    Ok(()) => {
                        match self.finalize_cli_wav(
                            &mut raw_tmp,
                            out_wav_path,
                            target_sr,
                            target_ch,
                        ) {
                            Ok(summary) => {
                                return Ok(AudioTranscodeReport {
                                    out_wav_path: out_wav_path.to_path_buf(),
                                    source_path: Some(input),
                                    backend: AudioTranscodeBackend::ExternalFfmpeg,
                                    sample_rate: summary.sample_rate,
                                    channels: summary.channels,
                                    bits_per_sample: summary.bits_per_sample,
                                    duration_ms: summary.duration_ms,
                                    bytes_written: summary.file_bytes,
                                    cache_hit: false,
                                    warnings,
                                });
                            }
                            Err(e) => {
                                warnings.push(format!(
                                    "ffmpeg output validation failed for {}: {e}",
                                    input.display()
                                ));
                            }
                        }
                    }
                    Err(e) => {
                        warnings.push(format!("ffmpeg failed for {}: {e}", input.display()));
                    }
                }
            }
        }

        // ---------------------------------------------------------------------
        // Tier 4: BPM-Accurate Beat Guide Synth Fallback
        // ---------------------------------------------------------------------
        if !self.config.fallback_synth_bpm_guide {
            return Err(ChuniError::Media(format!(
                "all audio decoders failed and fallback synth is disabled: {}",
                warnings.join("; ")
            )));
        }

        let mut synth_tmp = make_sibling_tmp_wav(out_wav_path)?;
        synth::synthesize_bpm_guide_wav(synth_tmp.path(), meta, target_sr, target_ch)?;
        let summary = validate_wav_file(synth_tmp.path())
            .ok_or_else(|| ChuniError::Media("synthesized wav failed validation".to_string()))?;
        commit_temp_wav(&mut synth_tmp, out_wav_path)?;

        Ok(AudioTranscodeReport {
            out_wav_path: out_wav_path.to_path_buf(),
            source_path: input_paths.iter().find(|p| p.is_file()).cloned(),
            backend: AudioTranscodeBackend::BpmSynthFallback,
            sample_rate: summary.sample_rate,
            channels: summary.channels,
            bits_per_sample: summary.bits_per_sample,
            duration_ms: summary.duration_ms,
            bytes_written: summary.file_bytes,
            cache_hit: false,
            warnings,
        })
    }

    /// Clean-room on-demand SFX cue export to a standard 48kHz 16-bit stereo PCM WAV
    /// (atomic `.tmp.wav` -> rename):
    /// 1. Cache hit if `out_wav_path` is already a valid PCM WAV.
    /// 2. Optional open-format override in `sound_dir` (`<stream_name>.{wav,ogg,flac,mp3}` or `sfx_<cue_id>.*`).
    /// 3. External `vgmstream-cli -i -s <1-based subsong>` extraction from `chu.acb` / `chu.awb`
    ///    using cached `chu.h` + `vgmstream-cli -m -s 1 -S 0` subsong name resolution (fallback to `cue_id + 1`).
    /// 4. Crisp synthesized 48kHz 16-bit stereo PCM WAV hit SFX tailored to `sfx_kind` (never fails).
    pub fn transcode_sfx_cue_to_wav(
        &self,
        sound_dir: &Path,
        cue_id: i32,
        out_wav_path: &Path,
        sfx_kind: SfxFallbackKind,
    ) -> ChuniResult<AudioTranscodeReport> {
        let target_sr = self.target_sample_rate();
        let target_ch = self.target_channels();
        let mut warnings = Vec::new();

        // Tier 1: Cache Hit
        if let Some(summary) = validate_wav_file(out_wav_path) {
            return Ok(AudioTranscodeReport {
                out_wav_path: out_wav_path.to_path_buf(),
                source_path: None,
                backend: AudioTranscodeBackend::CacheHit,
                sample_rate: summary.sample_rate,
                channels: summary.channels,
                bits_per_sample: summary.bits_per_sample,
                duration_ms: summary.duration_ms,
                bytes_written: summary.file_bytes,
                cache_hit: true,
                warnings,
            });
        }

        let cue_map = sfx::cached_sfx_cue_map(sound_dir);
        let cue_entry = cue_map
            .as_ref()
            .and_then(|m| m.entry_by_id(cue_id))
            .cloned();
        let stream_name = cue_entry.as_ref().map(|e| e.stream_name.clone());

        // Tier 2: Optional open-format override files inside `sound_dir`
        // Enforces `.ogg > .flac > .mp3 > .wav` priority.
        if sound_dir.is_dir() {
            let mut override_stems = Vec::new();
            if let Some(ref sname) = stream_name {
                override_stems.push(sname.clone());
            }
            if cue_id >= 0 {
                override_stems.push(format!("sfx_{cue_id}"));
                override_stems.push(format!("cue_{cue_id}"));
            }
            for stem in &override_stems {
                for ext in OPEN_AUDIO_PRIORITY_EXTS {
                    let candidate = sound_dir.join(format!("{stem}.{ext}"));
                    if candidate.is_file() {
                        let mut tmp = make_sibling_tmp_wav(out_wav_path)?;
                        match native::decode_with_symphonia(&candidate, tmp.path(), target_sr, target_ch) {
                            Ok(_) => {
                                if let Some(summary) = validate_wav_file(tmp.path()) {
                                    commit_temp_wav(&mut tmp, out_wav_path)?;
                                    return Ok(AudioTranscodeReport {
                                        out_wav_path: out_wav_path.to_path_buf(),
                                        source_path: Some(candidate),
                                        backend: AudioTranscodeBackend::NativeSymphonia,
                                        sample_rate: summary.sample_rate,
                                        channels: summary.channels,
                                        bits_per_sample: summary.bits_per_sample,
                                        duration_ms: summary.duration_ms,
                                        bytes_written: summary.file_bytes,
                                        cache_hit: false,
                                        warnings,
                                    });
                                }
                            }
                            Err(e) => {
                                warnings.push(format!(
                                    "native sfx override decode failed for {}: {e}",
                                    candidate.display()
                                ));
                            }
                        }
                    }
                }
            }
        }

        // Tier 3: External `vgmstream-cli -i -s <1-based subsong>` extraction from `chu.acb` / `chu.awb`
        if let Some(vgm_exe) = self.config.resolved_vgmstream_path() {
            let acb_path = sound_dir.join("chu.acb");
            let awb_path = sound_dir.join("chu.awb");
            let mut targets: Vec<(PathBuf, usize)> = Vec::new();

            let prefer_awb_first = matches!(
                cue_entry.as_ref().map(|e| e.category),
                Some(SfxCategory::Bgm | SfxCategory::Voice)
            );
            let archive_order: [&PathBuf; 2] = if prefer_awb_first {
                [&awb_path, &acb_path]
            } else {
                [&acb_path, &awb_path]
            };

            // 3A. Exact / variant stream-name match via cached vgmstream subsong index.
            // Strictly prefer non-prefetch full streams over `[pre]` prefetch headers!
            if let Some(ref sname) = stream_name {
                let mut prefetch_targets: Vec<(PathBuf, usize)> = Vec::new();
                for archive in archive_order {
                    if let Some(index) =
                        sfx::cached_archive_subsong_index(&vgm_exe, archive, self.cli_timeout())
                    {
                        if let Some(entry) = index.resolve_subsong_entry(sname) {
                            if entry.is_prefetch {
                                prefetch_targets.push((archive.clone(), entry.subsong));
                            } else {
                                targets.push((archive.clone(), entry.subsong));
                            }
                        }
                    }
                }
                targets.extend(prefetch_targets);
            }

            // 3B. Fallback to direct 1-based subsong index (`cue_id + 1`) if no name match found
            if targets.is_empty() && cue_id >= 0 {
                let direct_subsong = (cue_id as usize).saturating_add(1);
                for archive in archive_order {
                    if archive.is_file() {
                        if let Some(index) =
                            sfx::cached_archive_subsong_index(&vgm_exe, archive, self.cli_timeout())
                        {
                            if direct_subsong <= index.stream_count {
                                targets.push((archive.clone(), direct_subsong));
                            }
                        } else {
                            targets.push((archive.clone(), direct_subsong));
                        }
                    }
                }
            }

            for (archive, subsong) in targets {
                let mut raw_tmp = make_sibling_tmp_wav(out_wav_path)?;
                let args = vec![
                    std::ffi::OsString::from("-i"),
                    std::ffi::OsString::from("-s"),
                    std::ffi::OsString::from(subsong.to_string()),
                    std::ffi::OsString::from("-o"),
                    raw_tmp.path().as_os_str().to_os_string(),
                    archive.as_os_str().to_os_string(),
                ];
                match cli::run_cli_with_timeout(&vgm_exe, &args, self.cli_timeout()) {
                    Ok(()) => {
                        match self.finalize_cli_wav(
                            &mut raw_tmp,
                            out_wav_path,
                            target_sr,
                            target_ch,
                        ) {
                            Ok(summary) => {
                                return Ok(AudioTranscodeReport {
                                    out_wav_path: out_wav_path.to_path_buf(),
                                    source_path: Some(archive),
                                    backend: AudioTranscodeBackend::ExternalVgmstream,
                                    sample_rate: summary.sample_rate,
                                    channels: summary.channels,
                                    bits_per_sample: summary.bits_per_sample,
                                    duration_ms: summary.duration_ms,
                                    bytes_written: summary.file_bytes,
                                    cache_hit: false,
                                    warnings,
                                });
                            }
                            Err(e) => {
                                warnings.push(format!(
                                    "vgmstream sfx validation failed for {}#{subsong}: {e}",
                                    archive.display()
                                ));
                            }
                        }
                    }
                    Err(e) => {
                        warnings.push(format!(
                            "vgmstream sfx extract failed for {}#{subsong}: {e}",
                            archive.display()
                        ));
                    }
                }
            }
        }

        // Tier 4: Crisp Synthesized Hit SFX Fallback (always succeeds)
        let mut synth_tmp = make_sibling_tmp_wav(out_wav_path)?;
        sfx::synthesize_sfx_fallback_wav(synth_tmp.path(), sfx_kind, target_sr, target_ch)?;
        let summary = validate_wav_file(synth_tmp.path())
            .ok_or_else(|| ChuniError::Media("synthesized sfx wav failed validation".to_string()))?;
        commit_temp_wav(&mut synth_tmp, out_wav_path)?;

        Ok(AudioTranscodeReport {
            out_wav_path: out_wav_path.to_path_buf(),
            source_path: None,
            backend: AudioTranscodeBackend::SfxSynthFallback,
            sample_rate: summary.sample_rate,
            channels: summary.channels,
            bits_per_sample: summary.bits_per_sample,
            duration_ms: summary.duration_ms,
            bytes_written: summary.file_bytes,
            cache_hit: false,
            warnings,
        })
    }

    fn finalize_cli_wav(
        &self,
        raw_tmp: &mut TempFileGuard,
        out_wav_path: &Path,
        target_sr: u32,
        target_ch: u16,
    ) -> ChuniResult<WavSummary> {
        let raw_summary = validate_wav_file(raw_tmp.path())
            .ok_or_else(|| ChuniError::Media("cli produced invalid or empty wav".to_string()))?;

        let matches_target = raw_summary.sample_rate == target_sr
            && raw_summary.channels == target_ch
            && raw_summary.bits_per_sample == TARGET_BITS_PER_SAMPLE
            && raw_summary.is_int_pcm;

        if matches_target {
            commit_temp_wav(raw_tmp, out_wav_path)?;
            return Ok(raw_summary);
        }

        let mut norm_tmp = make_sibling_tmp_wav(out_wav_path)?;
        native::normalize_wav_to_target(raw_tmp.path(), norm_tmp.path(), target_sr, target_ch)?;
        let norm_summary = validate_wav_file(norm_tmp.path())
            .ok_or_else(|| ChuniError::Media("normalized wav failed validation".to_string()))?;
        commit_temp_wav(&mut norm_tmp, out_wav_path)?;
        Ok(norm_summary)
    }

    /// Encode an existing WAV/open-audio file to 48kHz stereo Ogg Vorbis (`libvorbis`) using
    /// `ffmpeg` with atomic sibling `.tmp.ogg` write and pure-Rust `symphonia` validation.
    pub fn transcode_wav_to_ogg(
        &self,
        in_wav_path: &Path,
        out_ogg_path: &Path,
        bitrate_kbps: u32,
    ) -> ChuniResult<OggSummary> {
        if let Some(summary) = validate_ogg_file(out_ogg_path) {
            return Ok(summary);
        }
        let ffmpeg_exe = self.config.resolved_ffmpeg_path().ok_or_else(|| {
            ChuniError::Media(
                "ffmpeg is required to encode Ogg Vorbis (.ogg) but is not configured/available"
                    .to_string(),
            )
        })?;
        let target_sr = self.target_sample_rate();
        let target_ch = self.target_channels();
        let effective_br = if bitrate_kbps == 0 {
            DEFAULT_OGG_BITRATE_KBPS
        } else {
            bitrate_kbps
        };

        let mut tmp_ogg = make_sibling_tmp_ogg(out_ogg_path)?;
        let args = cli::build_ffmpeg_ogg_args(
            in_wav_path,
            tmp_ogg.path(),
            target_sr,
            target_ch,
            effective_br,
        );
        cli::run_cli_with_timeout(&ffmpeg_exe, &args, self.cli_timeout())?;

        let summary = validate_ogg_file(tmp_ogg.path()).ok_or_else(|| {
            ChuniError::Media(format!(
                "ffmpeg produced invalid or non-symphonia-decodable ogg for {}",
                in_wav_path.display()
            ))
        })?;
        commit_temp_ogg(&mut tmp_ogg, out_ogg_path)?;
        Ok(summary)
    }

    /// Transcode candidate audio inputs (`.ogg > .flac > .mp3 > .wav > .awb > .acb`) to
    /// 48kHz stereo Ogg Vorbis (`-c:a libvorbis -b:a <bitrate_kbps>k -ar 48000 -ac 2`) using
    /// `vgmstream-cli` -> `ffmpeg` with atomic `.tmp.ogg` write & pure-Rust `symphonia` verification.
    /// Ideal for `chuni-pack` mobile `.chupack` packing!
    pub fn transcode_to_ogg(
        &self,
        input_paths: &[PathBuf],
        out_ogg_path: &Path,
        bitrate_kbps: u32,
    ) -> ChuniResult<()> {
        if validate_ogg_file(out_ogg_path).is_some() {
            return Ok(());
        }

        let target_sr = self.target_sample_rate();
        let target_ch = self.target_channels();
        let effective_br = if bitrate_kbps == 0 {
            DEFAULT_OGG_BITRATE_KBPS
        } else {
            bitrate_kbps
        };

        let prioritized = resolve_prioritized_audio_inputs(input_paths);
        if prioritized.is_empty() {
            return Err(ChuniError::NotFound(
                "no existing audio input files provided for transcode_to_ogg".to_string(),
            ));
        }

        // Fast path: highest-priority input is already a valid target-spec `.ogg` file.
        if let Some(first) = prioritized.first() {
            if is_ogg_output_path(first) {
                if let Some(summary) = validate_ogg_file(first) {
                    if summary.sample_rate == target_sr && summary.channels == target_ch {
                        let mut tmp_ogg = make_sibling_tmp_ogg(out_ogg_path)?;
                        std::fs::copy(first, tmp_ogg.path()).map_err(|e| {
                            ChuniError::Io(format!(
                                "copy ogg {} -> {}: {e}",
                                first.display(),
                                tmp_ogg.path().display()
                            ))
                        })?;
                        commit_temp_ogg(&mut tmp_ogg, out_ogg_path)?;
                        return Ok(());
                    }
                }
            }
        }

        // Decode to temporary normalized 48kHz stereo PCM WAV without BPM synth fallback,
        // then encode to Ogg Vorbis with `ffmpeg -c:a libvorbis`.
        let mut no_fallback_cfg = self.config.clone();
        no_fallback_cfg.fallback_synth_bpm_guide = false;
        let decode_pipeline = AudioPipeline {
            config: no_fallback_cfg,
        };

        let tmp_wav = make_sibling_tmp_wav(out_ogg_path)?;
        let _report = decode_pipeline.transcode_to_wav(
            &prioritized,
            tmp_wav.path(),
            &AudioFallbackMeta::default(),
        )?;
        let _summary = self.transcode_wav_to_ogg(tmp_wav.path(), out_ogg_path, effective_br)?;
        Ok(())
    }

    /// Export a single SFX/BGM/Voice cue from `sound_dir` (`chu.h` + `chu.acb`/`chu.awb`)
    /// directly to a verified 48kHz stereo Ogg Vorbis file (atomic `.tmp.ogg` -> rename).
    pub fn transcode_sfx_cue_to_ogg(
        &self,
        sound_dir: &Path,
        cue_id: i32,
        out_ogg_path: &Path,
        sfx_kind: SfxFallbackKind,
        bitrate_kbps: u32,
    ) -> ChuniResult<AudioTranscodeReport> {
        if let Some(summary) = validate_ogg_file(out_ogg_path) {
            return Ok(AudioTranscodeReport {
                out_wav_path: out_ogg_path.to_path_buf(),
                source_path: None,
                backend: AudioTranscodeBackend::CacheHit,
                sample_rate: summary.sample_rate,
                channels: summary.channels,
                bits_per_sample: TARGET_BITS_PER_SAMPLE,
                duration_ms: summary.duration_ms.unwrap_or(0.0),
                bytes_written: summary.file_bytes,
                cache_hit: true,
                warnings: Vec::new(),
            });
        }

        let tmp_wav = make_sibling_tmp_wav(out_ogg_path)?;
        let report =
            self.transcode_sfx_cue_to_wav(sound_dir, cue_id, tmp_wav.path(), sfx_kind)?;
        let ogg_summary = self.transcode_wav_to_ogg(tmp_wav.path(), out_ogg_path, bitrate_kbps)?;

        Ok(AudioTranscodeReport {
            out_wav_path: out_ogg_path.to_path_buf(),
            source_path: report.source_path,
            backend: report.backend,
            sample_rate: ogg_summary.sample_rate,
            channels: ogg_summary.channels,
            bits_per_sample: TARGET_BITS_PER_SAMPLE,
            duration_ms: ogg_summary.duration_ms.unwrap_or(report.duration_ms),
            bytes_written: ogg_summary.file_bytes,
            cache_hit: false,
            warnings: report.warnings,
        })
    }

    /// Song preview / chorus clip extraction pipeline:
    /// - Resolves preview start from caller `preview_start_ms`, optional `CueFile.xml` / `.acb`
    ///   metadata, or smart chorus heuristic (30% into track / 30,000ms if track > 45s, clamped safely).
    /// - Extracts `[start_ms, start_ms + preview_duration_ms)` with smooth raised-cosine
    ///   500ms fade-in and 1000ms fade-out.
    /// - Exports atomically to `.ogg` (192kbps Vorbis 48kHz stereo, symphonia-verified) when
    ///   `out_path` ends with `.ogg`/`.oga`, or 48kHz 16-bit stereo PCM `.wav` otherwise.
    pub fn transcode_preview_clip_to_path(
        &self,
        input_paths: &[PathBuf],
        out_path: &Path,
        preview_start_ms: Option<f64>,
        preview_duration_ms: f64,
        cache_dir: Option<&Path>,
        meta: &AudioFallbackMeta,
    ) -> ChuniResult<AudioTranscodeReport> {
        let want_ogg = is_ogg_output_path(out_path);

        // Tier 1A: Direct output cache hit
        if want_ogg {
            if let Some(summary) = validate_ogg_file(out_path) {
                return Ok(AudioTranscodeReport {
                    out_wav_path: out_path.to_path_buf(),
                    source_path: None,
                    backend: AudioTranscodeBackend::CacheHit,
                    sample_rate: summary.sample_rate,
                    channels: summary.channels,
                    bits_per_sample: TARGET_BITS_PER_SAMPLE,
                    duration_ms: summary.duration_ms.unwrap_or(preview_duration_ms),
                    bytes_written: summary.file_bytes,
                    cache_hit: true,
                    warnings: Vec::new(),
                });
            }
        } else if let Some(summary) = validate_wav_file(out_path) {
            return Ok(AudioTranscodeReport {
                out_wav_path: out_path.to_path_buf(),
                source_path: None,
                backend: AudioTranscodeBackend::CacheHit,
                sample_rate: summary.sample_rate,
                channels: summary.channels,
                bits_per_sample: summary.bits_per_sample,
                duration_ms: summary.duration_ms,
                bytes_written: summary.file_bytes,
                cache_hit: true,
                warnings: Vec::new(),
            });
        }

        let prioritized = resolve_prioritized_audio_inputs(input_paths);
        let eff_inputs: &[PathBuf] = if prioritized.is_empty() {
            input_paths
        } else {
            &prioritized
        };

        let resolved_hint_start_ms = preview_start_ms
            .filter(|v| v.is_finite() && *v >= 0.0)
            .or_else(|| probe_preview_start_ms(eff_inputs));
        let eff_dur_ms = if preview_duration_ms.is_finite() && preview_duration_ms > 0.0 {
            preview_duration_ms
        } else {
            20_000.0
        };

        // Tier 1B: Shared preview cache directory check
        let shared_preview_path = cache_dir.map(|dir| {
            let ext = if want_ogg { "ogg" } else { "wav" };
            let start_tag = resolved_hint_start_ms
                .map(|v| format!("{}", v.round() as u64))
                .unwrap_or_else(|| "auto".to_string());
            let dur_tag = eff_dur_ms.round() as u64;
            let key = compute_cache_key(meta.cue_id, eff_inputs);
            dir.join("preview")
                .join(format!("preview_{key}_s{start_tag}_d{dur_tag}.{ext}"))
        });

        if let Some(ref shared) = shared_preview_path {
            if shared != out_path {
                if want_ogg {
                    if let Some(summary) = validate_ogg_file(shared) {
                        let mut tmp = make_sibling_tmp_ogg(out_path)?;
                        std::fs::copy(shared, tmp.path()).map_err(|e| {
                            ChuniError::Io(format!(
                                "copy preview cache {} -> {}: {e}",
                                shared.display(),
                                tmp.path().display()
                            ))
                        })?;
                        commit_temp_ogg(&mut tmp, out_path)?;
                        return Ok(AudioTranscodeReport {
                            out_wav_path: out_path.to_path_buf(),
                            source_path: Some(shared.clone()),
                            backend: AudioTranscodeBackend::CacheHit,
                            sample_rate: summary.sample_rate,
                            channels: summary.channels,
                            bits_per_sample: TARGET_BITS_PER_SAMPLE,
                            duration_ms: summary.duration_ms.unwrap_or(eff_dur_ms),
                            bytes_written: summary.file_bytes,
                            cache_hit: true,
                            warnings: Vec::new(),
                        });
                    }
                } else if let Some(summary) = validate_wav_file(shared) {
                    let mut tmp = make_sibling_tmp_wav(out_path)?;
                    std::fs::copy(shared, tmp.path()).map_err(|e| {
                        ChuniError::Io(format!(
                            "copy preview cache {} -> {}: {e}",
                            shared.display(),
                            tmp.path().display()
                        ))
                    })?;
                    commit_temp_wav(&mut tmp, out_path)?;
                    return Ok(AudioTranscodeReport {
                        out_wav_path: out_path.to_path_buf(),
                        source_path: Some(shared.clone()),
                        backend: AudioTranscodeBackend::CacheHit,
                        sample_rate: summary.sample_rate,
                        channels: summary.channels,
                        bits_per_sample: summary.bits_per_sample,
                        duration_ms: summary.duration_ms,
                        bytes_written: summary.file_bytes,
                        cache_hit: true,
                        warnings: Vec::new(),
                    });
                }
            }
        }

        // Obtain full 48kHz stereo 16-bit PCM WAV (reusing shared full-audio cache if available).
        let (full_wav_path, _temp_full_guard, full_report) = if let Some(dir) = cache_dir {
            let cached_full = cache_wav_path(&dir.join("audio"), meta.cue_id, eff_inputs);
            let rep = self.transcode_to_wav(eff_inputs, &cached_full, meta)?;
            (cached_full, None, rep)
        } else {
            let tmp_full = make_sibling_tmp_wav(out_path)?;
            let rep = self.transcode_to_wav(eff_inputs, tmp_full.path(), meta)?;
            let p = tmp_full.path().to_path_buf();
            (p, Some(tmp_full), rep)
        };

        let actual_start_ms = compute_preview_start_ms(
            resolved_hint_start_ms,
            full_report.duration_ms,
            eff_dur_ms,
        );

        let mut clip_tmp_wav = make_sibling_tmp_wav(out_path)?;
        let (_frames, _used_start_ms, clip_dur_ms) = native::extract_wav_clip_with_fades(
            &full_wav_path,
            clip_tmp_wav.path(),
            actual_start_ms,
            eff_dur_ms,
            DEFAULT_PREVIEW_FADE_IN_MS,
            DEFAULT_PREVIEW_FADE_OUT_MS,
        )?;

        let final_report = if want_ogg {
            let ogg_summary = self.transcode_wav_to_ogg(
                clip_tmp_wav.path(),
                out_path,
                DEFAULT_OGG_BITRATE_KBPS,
            )?;
            AudioTranscodeReport {
                out_wav_path: out_path.to_path_buf(),
                source_path: full_report.source_path,
                backend: full_report.backend,
                sample_rate: ogg_summary.sample_rate,
                channels: ogg_summary.channels,
                bits_per_sample: TARGET_BITS_PER_SAMPLE,
                duration_ms: ogg_summary.duration_ms.unwrap_or(clip_dur_ms),
                bytes_written: ogg_summary.file_bytes,
                cache_hit: false,
                warnings: full_report.warnings,
            }
        } else {
            let wav_summary = validate_wav_file(clip_tmp_wav.path()).ok_or_else(|| {
                ChuniError::Media("preview clip wav failed validation".to_string())
            })?;
            commit_temp_wav(&mut clip_tmp_wav, out_path)?;
            AudioTranscodeReport {
                out_wav_path: out_path.to_path_buf(),
                source_path: full_report.source_path,
                backend: full_report.backend,
                sample_rate: wav_summary.sample_rate,
                channels: wav_summary.channels,
                bits_per_sample: wav_summary.bits_per_sample,
                duration_ms: wav_summary.duration_ms,
                bytes_written: wav_summary.file_bytes,
                cache_hit: false,
                warnings: full_report.warnings,
            }
        };

        // Populate shared preview cache atomically on miss
        if let Some(ref shared) = shared_preview_path {
            if shared != out_path {
                if want_ogg {
                    if let Ok(mut tmp) = make_sibling_tmp_ogg(shared) {
                        if std::fs::copy(out_path, tmp.path()).is_ok() {
                            let _ = commit_temp_ogg(&mut tmp, shared);
                        }
                    }
                } else if let Ok(mut tmp) = make_sibling_tmp_wav(shared) {
                    if std::fs::copy(out_path, tmp.path()).is_ok() {
                        let _ = commit_temp_wav(&mut tmp, shared);
                    }
                }
            }
        }

        Ok(final_report)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use hound::{SampleFormat, WavSpec, WavWriter};
    use std::f64::consts::TAU;
    use tempfile::tempdir;

    fn write_test_wav_mono_22050(path: &Path, seconds: f64) {
        let spec = WavSpec {
            channels: 1,
            sample_rate: 22_050,
            bits_per_sample: 16,
            sample_format: SampleFormat::Int,
        };
        let mut writer = WavWriter::create(path, spec).expect("create input wav");
        let total = (22_050.0 * seconds) as usize;
        for i in 0..total {
            let t = i as f64 / 22_050.0;
            let sample = ((TAU * 440.0 * t).sin() * 0.5 * 32767.0).round() as i16;
            writer.write_sample(sample).expect("write sample");
        }
        writer.finalize().expect("finalize wav");
    }

    fn write_test_wav_float32_44100(path: &Path, seconds: f64) {
        let spec = WavSpec {
            channels: 2,
            sample_rate: 44_100,
            bits_per_sample: 32,
            sample_format: SampleFormat::Float,
        };
        let mut writer = WavWriter::create(path, spec).expect("create float wav");
        let total = (44_100.0 * seconds) as usize;
        for i in 0..total {
            let t = i as f64 / 44_100.0;
            let l = (TAU * 330.0 * t).sin() as f32 * 0.4;
            let r = (TAU * 660.0 * t).sin() as f32 * 0.4;
            writer.write_sample(l).unwrap();
            writer.write_sample(r).unwrap();
        }
        writer.finalize().unwrap();
    }

    fn disabled_cli_config() -> AudioDecoderConfig {
        AudioDecoderConfig {
            vgmstream_cli: None,
            vgmstream_available: Some(false),
            ffmpeg: None,
            ffmpeg_available: Some(false),
            fallback_synth_bpm_guide: true,
            ..AudioDecoderConfig::default()
        }
    }

    #[test]
    fn test_native_wav_resample_22050_mono_to_48k_stereo() {
        let dir = tempdir().unwrap();
        let src = dir.path().join("tone_22k_mono.wav");
        let dst = dir.path().join("out_48k_stereo.wav");
        write_test_wav_mono_22050(&src, 1.0);

        let pipeline = AudioPipeline::new(disabled_cli_config());
        let report = pipeline
            .transcode_to_wav(&[src.clone()], &dst, &AudioFallbackMeta::default())
            .expect("native transcode should succeed");

        assert_eq!(report.backend, AudioTranscodeBackend::NativeSymphonia);
        assert!(!report.cache_hit);
        assert_eq!(report.sample_rate, 48_000);
        assert_eq!(report.channels, 2);
        assert_eq!(report.bits_per_sample, 16);
        assert!((report.duration_ms - 1000.0).abs() < 25.0);

        // Verify with hound::WavReader
        let mut reader = WavReader::open(&dst).expect("open output wav");
        let spec = reader.spec();
        assert_eq!(spec.sample_rate, 48_000);
        assert_eq!(spec.channels, 2);
        assert_eq!(spec.bits_per_sample, 16);
        assert_eq!(spec.sample_format, SampleFormat::Int);

        let samples: Vec<i16> = reader.samples::<i16>().map(|s| s.unwrap()).collect();
        assert!(samples.len() >= 95_000);
        let peak = samples.iter().map(|s| s.unsigned_abs()).max().unwrap_or(0);
        assert!(peak > 10_000, "expected non-silent waveform, peak={peak}");
        // Mono source duplicated equally to L and R
        for pair in samples.chunks_exact(2).take(1000) {
            assert_eq!(pair[0], pair[1]);
        }
    }

    #[test]
    fn test_normalize_float32_wav_to_48k_i16_stereo() {
        let dir = tempdir().unwrap();
        let src = dir.path().join("float_44k.wav");
        let dst = dir.path().join("norm_48k.wav");
        write_test_wav_float32_44100(&src, 0.5);

        let frames = native::normalize_wav_to_target(&src, &dst, 48_000, 2)
            .expect("normalize float32 wav");
        assert!((frames as f64 - 24_000.0).abs() < 200.0);

        let summary = validate_wav_file(&dst).expect("valid wav");
        assert_eq!(summary.sample_rate, 48_000);
        assert_eq!(summary.channels, 2);
        assert_eq!(summary.bits_per_sample, 16);
        assert!(summary.is_int_pcm);
    }

    #[test]
    fn test_config_parsing_and_safe_cli_args() {
        let json = r#"{
            "vgmstream_cli": "E:/ChuniPort/toolchain/bin/vgmstream-cli.exe",
            "vgmstream_available": true,
            "ffmpeg": "ffmpeg",
            "ffmpeg_available": true,
            "output_format": "wav",
            "sample_rate": 48000,
            "channels": 2,
            "sample_fmt": "s16",
            "pcm_codec": "pcm_s16le",
            "ffmpeg_args": ["-y", "-ar", "48000", "-ac", "2", "-c:a", "pcm_s16le"],
            "vgmstream_args": ["-o", "{out_wav}", "{input}"],
            "fallback_synth_bpm_guide": true
        }"#;

        let cfg = AudioDecoderConfig::from_json_str(json).expect("parse json");
        assert_eq!(cfg.sample_rate, 48_000);
        assert_eq!(cfg.channels, 2);
        assert!(cfg.fallback_synth_bpm_guide);

        // Path with shell metacharacters must stay single OsString argv elements (no shell injection).
        let tricky_in = Path::new("dir & echo pwned/song (1);rm.awb");
        let tricky_out = Path::new("cache/out & file.tmp.wav");

        let vgm_args = cli::build_vgmstream_args(&cfg, tricky_in, tricky_out);
        assert_eq!(vgm_args.len(), 3);
        assert_eq!(vgm_args[0], "-o");
        assert_eq!(vgm_args[1], tricky_out.as_os_str());
        assert_eq!(vgm_args[2], tricky_in.as_os_str());

        let ff_args = cli::build_ffmpeg_args(&cfg, tricky_in, tricky_out);
        assert!(ff_args.contains(&tricky_in.as_os_str().to_os_string()));
        assert_eq!(ff_args.last().unwrap(), tricky_out.as_os_str());
        assert!(ff_args.iter().any(|a| a == "-i"));
        assert!(ff_args.iter().any(|a| a == "pcm_s16le"));

        // Also test loading real contract file if present
        let contract = Path::new(DEFAULT_CONFIG_PATH);
        if contract.is_file() {
            let loaded = AudioDecoderConfig::load_or_probe(Some(contract));
            assert_eq!(loaded.sample_rate, 48_000);
            assert_eq!(loaded.channels, 2);
            assert!(loaded.fallback_synth_bpm_guide);
        }
    }

    #[test]
    fn test_bpm_synth_fallback_wav_verified_with_hound() {
        let dir = tempdir().unwrap();
        let fake_input = dir.path().join("restricted.bin");
        std::fs::write(&fake_input, b"NOT_A_VALID_AUDIO_CONTAINER_1234567890").unwrap();
        let out_wav = dir.path().join("nested").join("fallback_bpm.wav");

        let pipeline = AudioPipeline::new(disabled_cli_config());
        let meta = AudioFallbackMeta {
            cue_id: 42,
            title: "Test BPM Track".to_string(),
            bpm: 150.0,
            duration_ms: 12_000.0,
            beats_per_bar: 4,
        };

        let report = pipeline
            .transcode_to_wav(&[fake_input], &out_wav, &meta)
            .expect("BPM synth fallback must never fail");

        assert_eq!(report.backend, AudioTranscodeBackend::BpmSynthFallback);
        assert!(!report.cache_hit);
        assert_eq!(report.sample_rate, 48_000);
        assert_eq!(report.channels, 2);
        assert_eq!(report.bits_per_sample, 16);
        assert!((report.duration_ms - 12_000.0).abs() < 5.0);
        assert!(report.bytes_written > 44);

        let mut reader = WavReader::open(&out_wav).expect("hound open synth wav");
        let spec = reader.spec();
        assert_eq!(spec.sample_rate, 48_000);
        assert_eq!(spec.channels, 2);
        assert_eq!(spec.bits_per_sample, 16);
        assert_eq!(spec.sample_format, SampleFormat::Int);
        assert_eq!(reader.duration(), 48_000 * 12);

        let samples: Vec<i16> = reader.samples::<i16>().map(|s| s.unwrap()).collect();
        let max_abs = samples.iter().map(|s| s.unsigned_abs()).max().unwrap_or(0);
        let non_zero = samples.iter().filter(|&&s| s != 0).count();
        assert!(max_abs > 5_000, "synth waveform should have audible beats, max={max_abs}");
        assert!(non_zero > samples.len() / 2, "synth waveform should be non-silent");

        // Verify strong downbeat at bar 1 (t = 1.6s at 150 BPM -> frame 76,800) is louder than weak beat (t = 2.0s -> frame 96,000)
        let peak_window = |start_frame: usize, len_frames: usize| -> u16 {
            samples[start_frame * 2..(start_frame + len_frames) * 2]
                .iter()
                .map(|s| s.unsigned_abs())
                .max()
                .unwrap_or(0)
        };
        let downbeat_peak = peak_window(76_800, 2400);
        let weakbeat_peak = peak_window(96_000, 2400);
        assert!(
            downbeat_peak > weakbeat_peak,
            "downbeat ({downbeat_peak}) should be stronger than weak beat ({weakbeat_peak})"
        );
    }

    #[test]
    fn test_bpm_synth_default_duration_at_least_10s() {
        let dir = tempdir().unwrap();
        let out_wav = dir.path().join("default_len.wav");
        let pipeline = AudioPipeline::new(disabled_cli_config());
        let meta = AudioFallbackMeta {
            cue_id: 7,
            title: "Unknown Duration".to_string(),
            bpm: 0.0,         // invalid -> fallback 120 BPM
            duration_ms: 0.0, // invalid -> fallback 15s (>= 10s)
            beats_per_bar: 0, // invalid -> fallback 4
        };

        let report = pipeline
            .transcode_to_wav(&[], &out_wav, &meta)
            .expect("empty input should cleanly synthesize fallback");
        assert_eq!(report.backend, AudioTranscodeBackend::BpmSynthFallback);
        assert!(report.duration_ms >= 10_000.0);
    }

    #[test]
    fn test_cache_hit_and_corrupt_cache_recovery() {
        let dir = tempdir().unwrap();
        let out_wav = dir.path().join("cached.wav");
        let pipeline = AudioPipeline::new(disabled_cli_config());
        let meta = AudioFallbackMeta {
            cue_id: 99,
            title: "Cache Test".to_string(),
            bpm: 128.0,
            duration_ms: 10_000.0,
            beats_per_bar: 4,
        };

        // 1. Corrupt pre-existing file (<= 44 bytes) must NOT be treated as cache hit
        std::fs::write(&out_wav, b"CORRUPT").unwrap();
        let first = pipeline
            .transcode_to_wav(&[], &out_wav, &meta)
            .expect("should overwrite corrupt cache");
        assert_eq!(first.backend, AudioTranscodeBackend::BpmSynthFallback);
        assert!(!first.cache_hit);

        // No stray .tmp.wav files left behind
        let stray_tmps: Vec<_> = std::fs::read_dir(dir.path())
            .unwrap()
            .filter_map(|e| e.ok())
            .filter(|e| e.file_name().to_string_lossy().contains(".tmp."))
            .collect();
        assert!(stray_tmps.is_empty(), "found stray tmp files: {stray_tmps:?}");

        // 2. Second call must hit cache instantly
        let second = pipeline
            .transcode_to_wav(&[], &out_wav, &meta)
            .expect("second call should hit cache");
        assert_eq!(second.backend, AudioTranscodeBackend::CacheHit);
        assert!(second.cache_hit);
        assert_eq!(second.bytes_written, first.bytes_written);
        assert_eq!(second.sample_rate, 48_000);
        assert_eq!(second.channels, 2);
    }

    #[test]
    fn test_cache_key_determinism() {
        let dir = tempdir().unwrap();
        let a = dir.path().join("music0003.acb");
        let b = dir.path().join("music0003.awb");
        std::fs::write(&a, b"@UTF_test_acb").unwrap();
        std::fs::write(&b, b"AFS2_test_awb").unwrap();

        let k1 = compute_cache_key(3, &[a.clone(), b.clone()]);
        let k2 = compute_cache_key(3, &[a.clone(), b.clone()]);
        let k3 = compute_cache_key(4, &[a.clone(), b.clone()]);
        assert_eq!(k1, k2);
        assert_ne!(k1, k3);
        assert!(k1.starts_with("cue_000003_"));

        let path = cache_wav_path(dir.path(), 3, &[a, b]);
        assert_eq!(path.extension().and_then(|e| e.to_str()), Some("wav"));
    }

    #[test]
    fn test_real_sample_cuefile_transcode_and_cache() {
        let sample_dir = Path::new("E:/ChuniPort/contracts/sample_pack/cueFile/cueFile000003");
        let acb = sample_dir.join("music0003.acb");
        let awb = sample_dir.join("music0003.awb");
        if !acb.is_file() || !awb.is_file() {
            // Skip gracefully on machines without local sample_pack
            return;
        }

        let tmp_dir = tempdir().unwrap();
        let out_wav = tmp_dir.path().join("cue_000003.wav");
        let pipeline = AudioPipeline::from_config_path(Some(Path::new(DEFAULT_CONFIG_PATH)));
        let meta = AudioFallbackMeta {
            cue_id: 3,
            title: "Sample CueFile 0003".to_string(),
            bpm: 135.0,
            duration_ms: 120_000.0,
            beats_per_bar: 4,
        };

        // Pass .acb first, .awb second to verify vgmstream input ordering prioritizes .awb cleanly!
        let report = pipeline
            .transcode_to_wav(&[acb.clone(), awb.clone()], &out_wav, &meta)
            .expect("real CueFile sample transcode should succeed");

        assert_eq!(report.sample_rate, 48_000);
        assert_eq!(report.channels, 2);
        assert_eq!(report.bits_per_sample, 16);
        assert!(!report.cache_hit);
        assert!(report.duration_ms >= 10_000.0);

        if pipeline.config().resolved_vgmstream_path().is_some() {
            assert_eq!(report.backend, AudioTranscodeBackend::ExternalVgmstream);
            assert!(
                report.duration_ms > 60_000.0,
                "expected full decoded track >60s, got {}ms",
                report.duration_ms
            );
        }

        // Verify valid PCM WAV & non-silent waveform with hound::WavReader
        let mut reader = WavReader::open(&out_wav).expect("open decoded wav");
        let spec = reader.spec();
        assert_eq!(spec.sample_rate, 48_000);
        assert_eq!(spec.channels, 2);
        assert_eq!(spec.bits_per_sample, 16);
        assert_eq!(spec.sample_format, SampleFormat::Int);

        // Sample peak across first ~5 seconds (240k stereo frames = 480k samples)
        let peak = reader
            .samples::<i16>()
            .take(480_000)
            .filter_map(|s| s.ok())
            .map(|s| s.unsigned_abs())
            .max()
            .unwrap_or(0);
        assert!(peak > 100, "decoded sample cue wav should be non-silent, peak={peak}");

        // Second call must hit Tier 1 cache instantly
        let cached = pipeline
            .transcode_to_wav(&[acb, awb], &out_wav, &meta)
            .expect("cached call should succeed");
        assert_eq!(cached.backend, AudioTranscodeBackend::CacheHit);
        assert!(cached.cache_hit);
        assert_eq!(cached.bytes_written, report.bytes_written);
    }

    #[test]
    fn test_external_ffmpeg_bridge_end_to_end() {
        let default_cfg = AudioDecoderConfig::load_or_probe(Some(Path::new(DEFAULT_CONFIG_PATH)));
        let Some(ffmpeg_exe) = default_cfg.resolved_ffmpeg_path() else {
            return;
        };

        let dir = tempdir().unwrap();
        let src_wav = dir.path().join("seed.wav");
        let src_opus = dir.path().join("seed.opus");
        let out_wav = dir.path().join("ffmpeg_out.wav");
        write_test_wav_mono_22050(&src_wav, 0.5);

        // Encode an Ogg Opus file (not decoded natively by symphonia's default features)
        let encode_status = std::process::Command::new(&ffmpeg_exe)
            .args([
                "-hide_banner",
                "-loglevel",
                "error",
                "-y",
                "-i",
                src_wav.to_str().unwrap(),
                "-c:a",
                "libopus",
                src_opus.to_str().unwrap(),
            ])
            .status();
        if !matches!(encode_status, Ok(s) if s.success()) || !src_opus.is_file() {
            return;
        }

        // Disable vgmstream so Tier 3B (ffmpeg) handles the .opus file
        let mut cfg = default_cfg;
        cfg.vgmstream_cli = None;
        cfg.vgmstream_available = Some(false);
        let pipeline = AudioPipeline::new(cfg);

        let report = pipeline
            .transcode_to_wav(&[src_opus], &out_wav, &AudioFallbackMeta::default())
            .expect("ffmpeg bridge transcode should succeed");
        assert_eq!(report.backend, AudioTranscodeBackend::ExternalFfmpeg);
        assert_eq!(report.sample_rate, 48_000);
        assert_eq!(report.channels, 2);
        assert_eq!(report.bits_per_sample, 16);
        assert!(!report.cache_hit);

        let summary = validate_wav_file(&out_wav).expect("valid wav from ffmpeg");
        assert_eq!(summary.sample_rate, 48_000);
        assert_eq!(summary.channels, 2);
        assert_eq!(summary.bits_per_sample, 16);
        assert!(summary.is_int_pcm);
    }

    #[test]
    fn test_all_five_sample_pack_cuefiles() {
        let root = Path::new("E:/ChuniPort/contracts/sample_pack/cueFile");
        if !root.is_dir() {
            return;
        }

        let pipeline = AudioPipeline::from_config_path(Some(Path::new(DEFAULT_CONFIG_PATH)));
        let tmp_dir = tempdir().unwrap();
        let cue_ids = [3, 18, 37, 47, 59];
        let mut tested = 0usize;

        for cue_id in cue_ids {
            let folder = root.join(format!("cueFile{cue_id:06}"));
            let acb = folder.join(format!("music{cue_id:04}.acb"));
            let awb = folder.join(format!("music{cue_id:04}.awb"));
            if !acb.is_file() || !awb.is_file() {
                continue;
            }
            let out_wav = cache_wav_path(tmp_dir.path(), cue_id, &[acb.clone(), awb.clone()]);
            let meta = AudioFallbackMeta {
                cue_id,
                title: format!("music{cue_id:04}"),
                bpm: 130.0,
                duration_ms: 15_000.0,
                beats_per_bar: 4,
            };
            let report = pipeline
                .transcode_to_wav(&[acb, awb], &out_wav, &meta)
                .expect("sample cueFile transcode must succeed");
            assert_eq!(report.sample_rate, 48_000);
            assert_eq!(report.channels, 2);
            assert_eq!(report.bits_per_sample, 16);
            assert!(report.bytes_written > 44);
            tested += 1;
        }

        assert_eq!(tested, 5, "expected all 5 sample_pack CueFiles to be tested");
    }

    #[test]
    fn test_shared_cache_dir_and_timeout_ms_config() {
        let dir = tempdir().unwrap();
        let cache_dir = dir.path().join("shared_cache");
        let out1 = dir.path().join("play_1.wav");
        let out2 = dir.path().join("play_2.wav");

        let cfg = AudioDecoderConfig::from_json_str(
            r#"{"vgmstream_available":false,"ffmpeg_available":false,"timeout_ms":15000,"fallback_synth_bpm_guide":true}"#,
        )
        .expect("parse timeout_ms config");
        assert_eq!(cfg.timeout_ms, Some(15_000));

        let pipeline = AudioPipeline::new(cfg);
        assert_eq!(pipeline.cli_timeout(), Duration::from_millis(15_000));

        let meta = AudioFallbackMeta {
            cue_id: 77,
            title: "Shared Cache Track".to_string(),
            bpm: 140.0,
            duration_ms: 10_000.0,
            beats_per_bar: 4,
        };

        let r1 = pipeline
            .transcode_to_wav_with_cache(&[], &out1, Some(&cache_dir), &meta)
            .expect("first transcode populates shared cache");
        assert_eq!(r1.backend, AudioTranscodeBackend::BpmSynthFallback);
        assert!(is_valid_pcm_wav(&out1));

        let r2 = pipeline
            .transcode_to_wav_with_cache(&[], &out2, Some(&cache_dir), &meta)
            .expect("second different out path hits shared cache");
        assert_eq!(r2.backend, AudioTranscodeBackend::CacheHit);
        assert!(r2.cache_hit);
        assert_eq!(r2.bytes_written, r1.bytes_written);
        assert!(is_valid_pcm_wav(&out2));
    }

    #[test]
    fn test_sfx_fallback_synth_all_kinds_verified_with_hound() {
        let dir = tempdir().unwrap();
        let pipeline = AudioPipeline::new(disabled_cli_config());
        let kinds = [
            SfxFallbackKind::Tap,
            SfxFallbackKind::ExTap,
            SfxFallbackKind::Flick,
            SfxFallbackKind::Air,
            SfxFallbackKind::Slide,
            SfxFallbackKind::Hold,
            SfxFallbackKind::Ui,
            SfxFallbackKind::Answer,
            SfxFallbackKind::Miss,
        ];

        for (i, kind) in kinds.iter().enumerate() {
            let out_wav = dir.path().join(format!("sfx_fallback_{i}.wav"));
            let report = pipeline
                .transcode_sfx_cue_to_wav(dir.path(), i as i32, &out_wav, *kind)
                .expect("sfx fallback synthesis must succeed");
            assert_eq!(report.backend, AudioTranscodeBackend::SfxSynthFallback);
            assert!(!report.cache_hit);
            assert_eq!(report.sample_rate, 48_000);
            assert_eq!(report.channels, 2);
            assert_eq!(report.bits_per_sample, 16);
            assert!(report.duration_ms >= 40.0 && report.duration_ms <= 250.0);

            let mut reader = WavReader::open(&out_wav).expect("open synth sfx wav");
            let spec = reader.spec();
            assert_eq!(spec.sample_rate, 48_000);
            assert_eq!(spec.channels, 2);
            assert_eq!(spec.bits_per_sample, 16);
            assert_eq!(spec.sample_format, SampleFormat::Int);
            let peak = reader
                .samples::<i16>()
                .filter_map(|s| s.ok())
                .map(|s| s.unsigned_abs())
                .max()
                .unwrap_or(0);
            assert!(peak > 3_000, "sfx {:?} should be clearly audible, peak={peak}", kind);

            // Second call must hit Tier 1 cache
            let cached = pipeline
                .transcode_sfx_cue_to_wav(dir.path(), i as i32, &out_wav, *kind)
                .expect("cached sfx call should succeed");
            assert_eq!(cached.backend, AudioTranscodeBackend::CacheHit);
            assert!(cached.cache_hit);
        }
    }

    #[test]
    fn test_real_sound_headers_and_five_core_sfx_exports() {
        let sound_dir = Path::new("E:/Game/mate/data/sound");
        if !sound_dir.join("chu.h").is_file() {
            return;
        }

        let map = SfxCueMap::from_sound_dir(sound_dir).expect("parse real chu.h + chu_acf.h");
        assert!(map.total_cues() >= 900, "expected >=900 cues, got {}", map.total_cues());
        assert_eq!(map.declared_cue_num, Some(941));
        assert!(map.acf_categories.len() >= 25);
        assert!(map.acf_aisac_controls.len() >= 12);
        let tap_insts = map
            .acf_selectors
            .get("Options_Tap_Inst")
            .expect("Options_Tap_Inst selector should be parsed from chu_acf.h");
        assert!(tap_insts.iter().any(|s| s == "Woodblock"));
        assert!(tap_insts.iter().any(|s| s == "Taiko"));

        // Verify bidirectional mapping & logical category classification
        assert_eq!(map.id_by_name("CRI_CHU_SE_TOUCH_TAP_JCRITICAL"), Some(60));
        assert_eq!(map.id_by_name("se_touch_tap_jcritical"), Some(60));
        assert_eq!(map.name_by_id(60), Some("CRI_CHU_SE_TOUCH_TAP_JCRITICAL"));
        assert!(!map.entries_by_category(SfxCategory::Tap).is_empty());
        assert!(!map.entries_by_category(SfxCategory::ExTap).is_empty());
        assert!(!map.entries_by_category(SfxCategory::Flick).is_empty());
        assert!(!map.entries_by_category(SfxCategory::Air).is_empty());
        assert!(!map.entries_by_category(SfxCategory::Slide).is_empty());
        assert!(!map.entries_by_category(SfxCategory::Hold).is_empty());
        assert!(!map.entries_by_category(SfxCategory::SystemUi).is_empty());

        // Export 7 core gameplay & UI SFX cues from real E:/Game/mate/data/sound
        let pipeline = AudioPipeline::from_config_path(Some(Path::new(DEFAULT_CONFIG_PATH)));
        let tmp_dir = tempdir().unwrap();
        let cases = [
            ("tap", SfxFallbackKind::Tap),
            ("extap", SfxFallbackKind::ExTap),
            ("flick", SfxFallbackKind::Flick),
            ("air", SfxFallbackKind::Air),
            ("slide", SfxFallbackKind::Slide),
            ("hold", SfxFallbackKind::Hold),
            ("ui", SfxFallbackKind::Ui),
        ];

        for (label, kind) in cases {
            let cue_id = map
                .canonical_cue_id(kind)
                .unwrap_or_else(|| panic!("missing canonical cue_id for {label}"));
            let out_wav = tmp_dir.path().join(format!("real_sfx_{label}_{cue_id}.wav"));

            let report = pipeline
                .transcode_sfx_cue_to_wav(sound_dir, cue_id, &out_wav, kind)
                .unwrap_or_else(|e| panic!("sfx export failed for {label} (cue {cue_id}): {e}"));

            assert_eq!(report.sample_rate, 48_000);
            assert_eq!(report.channels, 2);
            assert_eq!(report.bits_per_sample, 16);
            assert!(!report.cache_hit);
            if pipeline.config().resolved_vgmstream_path().is_some() {
                assert_eq!(
                    report.backend,
                    AudioTranscodeBackend::ExternalVgmstream,
                    "expected vgmstream decode for {label} (cue {cue_id}), warnings={:?}",
                    report.warnings
                );
            }

            let mut reader = WavReader::open(&out_wav).expect("hound open real sfx wav");
            let spec = reader.spec();
            assert_eq!(spec.sample_rate, 48_000);
            assert_eq!(spec.channels, 2);
            assert_eq!(spec.bits_per_sample, 16);
            assert_eq!(spec.sample_format, SampleFormat::Int);
            let peak = reader
                .samples::<i16>()
                .take(480_000)
                .filter_map(|s| s.ok())
                .map(|s| s.unsigned_abs())
                .max()
                .unwrap_or(0);
            assert!(
                peak > 100,
                "real exported sfx {label} (cue {cue_id}) should be non-silent, peak={peak}"
            );

            // Second call must hit cache instantly
            let cached = pipeline
                .transcode_sfx_cue_to_wav(sound_dir, cue_id, &out_wav, kind)
                .expect("cached sfx call should succeed");
            assert_eq!(cached.backend, AudioTranscodeBackend::CacheHit);
            assert!(cached.cache_hit);
            assert_eq!(cached.bytes_written, report.bytes_written);
        }
    }

    #[test]
    fn test_open_audio_priority_order_ogg_first() {
        assert_eq!(OPEN_AUDIO_PRIORITY_EXTS, &["ogg", "flac", "mp3", "wav"]);

        let dir = tempdir().unwrap();
        let f_acb = dir.path().join("track.acb");
        let f_awb = dir.path().join("track.awb");
        let f_wav = dir.path().join("track.wav");
        let f_mp3 = dir.path().join("track.mp3");
        let f_flac = dir.path().join("track.flac");
        let f_ogg = dir.path().join("track.ogg");
        for f in [&f_acb, &f_awb, &f_wav, &f_mp3, &f_flac, &f_ogg] {
            std::fs::write(f, b"dummy").unwrap();
        }

        let sorted = resolve_prioritized_audio_inputs(&[
            f_acb.clone(),
            f_wav.clone(),
            f_awb.clone(),
            f_mp3.clone(),
            f_ogg.clone(),
            f_flac.clone(),
            f_ogg.clone(), // duplicate
        ]);
        assert_eq!(sorted, vec![f_ogg.clone(), f_flac.clone(), f_mp3.clone(), f_wav.clone(), f_awb, f_acb]);

        let probed = probe_open_audio_candidates_for_stem(dir.path(), "track");
        assert_eq!(probed, vec![f_ogg, f_flac, f_mp3, f_wav]);
    }

    #[test]
    fn test_native_symphonia_vorbis_ogg_accuracy_and_throughput() {
        let default_cfg = AudioDecoderConfig::load_or_probe(Some(Path::new(DEFAULT_CONFIG_PATH)));
        if default_cfg.resolved_ffmpeg_path().is_none() {
            return;
        }

        let dir = tempdir().unwrap();
        let src_wav = dir.path().join("tone_48k_stereo.wav");
        let enc_ogg = dir.path().join("tone_192k.ogg");
        let dec_wav = dir.path().join("decoded_from_ogg.wav");

        // Write a clean 48kHz 16-bit stereo 3-second test sine chord
        {
            let spec = WavSpec {
                channels: 2,
                sample_rate: 48_000,
                bits_per_sample: 16,
                sample_format: SampleFormat::Int,
            };
            let mut writer = WavWriter::create(&src_wav, spec).unwrap();
            for i in 0..(48_000 * 3) {
                let t = i as f64 / 48_000.0;
                let l = ((TAU * 440.0 * t).sin() * 0.6 * 32767.0).round() as i16;
                let r = ((TAU * 659.25 * t).sin() * 0.6 * 32767.0).round() as i16;
                writer.write_sample(l).unwrap();
                writer.write_sample(r).unwrap();
            }
            writer.finalize().unwrap();
        }

        let encode_pipeline = AudioPipeline::new(default_cfg);
        encode_pipeline
            .transcode_to_ogg(&[src_wav.clone()], &enc_ogg, 192)
            .expect("transcode_to_ogg should encode 192k Vorbis OGG");

        // Verify pure-Rust Symphonia full decode of Vorbis OGG with zero errors
        let verify = verify_ogg_full_decode(&enc_ogg).expect("verify_ogg_full_decode must succeed");
        assert_eq!(verify.sample_rate, 48_000);
        assert_eq!(verify.channels, 2);
        assert_eq!(verify.decode_errors, 0, "expected zero Vorbis decode errors");
        assert!(
            (verify.duration_ms - 3000.0).abs() < 30.0,
            "expected ~3000ms decoded OGG, got {}ms",
            verify.duration_ms
        );
        assert!(verify.peak_abs_i16 > 12_000, "peak={}", verify.peak_abs_i16);

        // Decode with NativeSymphonia ONLY (all external CLIs disabled — simulates Android/iOS)
        let mobile_pipeline = AudioPipeline::new(disabled_cli_config());
        let report = mobile_pipeline
            .transcode_to_wav(&[src_wav, enc_ogg.clone()], &dec_wav, &AudioFallbackMeta::default())
            .expect("NativeSymphonia must decode OGG cleanly");

        // Confirm `.ogg` won priority over `.wav`!
        assert_eq!(report.backend, AudioTranscodeBackend::NativeSymphonia);
        assert_eq!(report.source_path.as_deref(), Some(enc_ogg.as_path()));
        assert_eq!(report.sample_rate, 48_000);
        assert_eq!(report.channels, 2);
        assert_eq!(report.bits_per_sample, 16);
        assert!((report.duration_ms - 3000.0).abs() < 30.0);

        let mut reader = WavReader::open(&dec_wav).unwrap();
        let spec = reader.spec();
        assert_eq!(spec.sample_rate, 48_000);
        assert_eq!(spec.channels, 2);
        assert_eq!(spec.bits_per_sample, 16);
        assert_eq!(spec.sample_format, SampleFormat::Int);
        let peak = reader
            .samples::<i16>()
            .filter_map(|s| s.ok())
            .map(|s| s.unsigned_abs())
            .max()
            .unwrap_or(0);
        assert!(peak > 12_000, "decoded OGG->WAV peak={peak}");
    }

    #[test]
    fn test_preview_clip_extraction_wav_and_ogg_with_fades() {
        let dir = tempdir().unwrap();
        let cache_dir = dir.path().join("cache");
        let src_wav = dir.path().join("full_song.wav");

        // Create a 12-second 48kHz stereo test track with distinct tone across time
        {
            let spec = WavSpec {
                channels: 2,
                sample_rate: 48_000,
                bits_per_sample: 16,
                sample_format: SampleFormat::Int,
            };
            let mut writer = WavWriter::create(&src_wav, spec).unwrap();
            for i in 0..(48_000 * 12) {
                let t = i as f64 / 48_000.0;
                let s = ((TAU * 523.25 * t).sin() * 0.7 * 32767.0).round() as i16;
                writer.write_sample(s).unwrap();
                writer.write_sample(s).unwrap();
            }
            writer.finalize().unwrap();
        }

        // Verify chorus heuristic math
        assert!((compute_preview_start_ms(None, 120_000.0, 20_000.0) - 30_000.0).abs() < 1.0);
        assert!((compute_preview_start_ms(None, 50_000.0, 15_000.0) - 15_000.0).abs() < 1.0);
        assert!((compute_preview_start_ms(Some(95_000.0), 100_000.0, 20_000.0) - 80_000.0).abs() < 1.0);

        // Verify CueFile.xml previewStartTime probing
        let xml_dir = dir.path().join("xml_probe");
        std::fs::create_dir_all(&xml_dir).unwrap();
        std::fs::write(
            xml_dir.join("CueFile.xml"),
            "<CueFileData><previewStartTime>24500</previewStartTime></CueFileData>",
        )
        .unwrap();
        let dummy_awb = xml_dir.join("song.awb");
        std::fs::write(&dummy_awb, b"AFS2").unwrap();
        assert_eq!(probe_preview_start_ms(&[dummy_awb]), Some(24_500.0));

        // 1. Export WAV preview clip (5s starting at 3s)
        let mobile_pipeline = AudioPipeline::new(disabled_cli_config());
        let out_wav = dir.path().join("preview_clip.wav");
        let meta = AudioFallbackMeta {
            cue_id: 303,
            title: "Preview Test".to_string(),
            bpm: 140.0,
            duration_ms: 12_000.0,
            beats_per_bar: 4,
        };
        let rep = mobile_pipeline
            .transcode_preview_clip_to_path(
                &[src_wav.clone()],
                &out_wav,
                Some(3_000.0),
                5_000.0,
                Some(&cache_dir),
                &meta,
            )
            .expect("preview wav export should succeed");
        assert_eq!(rep.sample_rate, 48_000);
        assert_eq!(rep.channels, 2);
        assert!((rep.duration_ms - 5_000.0).abs() < 25.0);

        // Verify smooth fade-in (first 5ms very quiet) & fade-out (last 5ms very quiet) vs loud middle
        let mut reader = WavReader::open(&out_wav).unwrap();
        let samples: Vec<i16> = reader.samples::<i16>().map(|s| s.unwrap()).collect();
        let head_peak = samples[..480].iter().map(|s| s.unsigned_abs()).max().unwrap_or(0);
        let mid_start = samples.len() / 2;
        let mid_peak = samples[mid_start..mid_start + 4800]
            .iter()
            .map(|s| s.unsigned_abs())
            .max()
            .unwrap_or(0);
        let tail_peak = samples[samples.len() - 480..]
            .iter()
            .map(|s| s.unsigned_abs())
            .max()
            .unwrap_or(0);
        assert!(mid_peak > 15_000, "middle should be full amplitude, mid_peak={mid_peak}");
        assert!(head_peak < mid_peak / 10, "fade-in head_peak={head_peak} vs mid={mid_peak}");
        assert!(tail_peak < mid_peak / 10, "fade-out tail_peak={tail_peak} vs mid={mid_peak}");

        // Cache hit check on second call
        let rep2 = mobile_pipeline
            .transcode_preview_clip_to_path(
                &[src_wav.clone()],
                &out_wav,
                Some(3_000.0),
                5_000.0,
                Some(&cache_dir),
                &meta,
            )
            .expect("second preview call should hit cache");
        assert_eq!(rep2.backend, AudioTranscodeBackend::CacheHit);
        assert!(rep2.cache_hit);

        // 2. Export OGG preview clip if ffmpeg is available
        let full_cfg = AudioDecoderConfig::load_or_probe(Some(Path::new(DEFAULT_CONFIG_PATH)));
        if full_cfg.resolved_ffmpeg_path().is_some() {
            let ogg_pipeline = AudioPipeline::new(full_cfg);
            let out_ogg = dir.path().join("preview_clip.ogg");
            let ogg_rep = ogg_pipeline
                .transcode_preview_clip_to_path(
                    &[src_wav],
                    &out_ogg,
                    None,
                    4_000.0,
                    Some(&cache_dir),
                    &meta,
                )
                .expect("preview ogg export should succeed");
            assert_eq!(ogg_rep.sample_rate, 48_000);
            assert_eq!(ogg_rep.channels, 2);
            let v = verify_ogg_full_decode(&out_ogg).expect("preview ogg must decode cleanly");
            assert_eq!(v.decode_errors, 0);
            assert!((v.duration_ms - 4_000.0).abs() < 40.0);
        }
    }

    #[test]
    fn test_authentic_audio_catalog_941_cues_and_system_voices() {
        let sound_dir = Path::new("E:/Game/mate/data/sound");
        let sv_dir = Path::new("E:/Game/mate/data/A000/systemVoice");
        let cf_dir = Path::new("E:/Game/mate/data/A000/cueFile");
        if !sound_dir.join("chu.h").is_file() || !sv_dir.is_dir() {
            return;
        }

        let pipeline = AudioPipeline::from_config_path(Some(Path::new(DEFAULT_CONFIG_PATH)));
        let catalog = AuthenticAudioCatalog::build(
            sound_dir,
            Some(sv_dir),
            Some(cf_dir),
            Some(&pipeline),
        )
        .expect("build AuthenticAudioCatalog");

        assert_eq!(catalog.total_chu_cues(), 941);
        assert_eq!(catalog.system_voices.len(), 66);
        assert_eq!(catalog.semantic_slots.len(), SemanticAudioSlot::ALL.len());

        if pipeline.config().resolved_vgmstream_path().is_some() {
            assert_eq!(
                catalog.playable_slot_count(),
                SemanticAudioSlot::ALL.len(),
                "every required semantic slot must resolve to a playable chu.acb/chu.awb stream"
            );
            for slot in catalog.semantic_slots.values() {
                assert!(
                    !slot.is_prefetch,
                    "slot {} unexpectedly resolved to [pre] prefetch stream",
                    slot.slot_key
                );
            }
            // Verify bgm_select_loop points to full chu.awb stream (NOT chu.acb [pre])
            let select_bgm = catalog
                .resolve_slot(SemanticAudioSlot::BgmSelectLoop)
                .expect("bgm_select_loop");
            assert_eq!(
                select_bgm
                    .source_archive
                    .as_ref()
                    .and_then(|p| p.file_name())
                    .and_then(|n| n.to_str()),
                Some("chu.awb")
            );
        }

        // Verify systemVoice0001 resolved its backing cueFile010001 archives
        let sv1 = catalog
            .system_voices
            .iter()
            .find(|v| v.voice_id == 1)
            .expect("systemVoice0001 present");
        assert_eq!(sv1.cue_id, 10001);
        assert!(sv1.awb_path.as_ref().map(|p| p.is_file()).unwrap_or(false));
        assert!(sv1.acb_path.as_ref().map(|p| p.is_file()).unwrap_or(false));
    }
}
