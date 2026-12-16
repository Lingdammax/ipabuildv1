import 'dart:math' as math;
import 'dart:typed_data';

/// Low-latency gameplay hit, UI, transition, and calibration metronome SFX types.
///
/// At runtime, `ChuniAudioEngine` binds these exclusively to authentic game
/// audio files (`extracted_audio_kit/` or live `chu.awb` cues) and never
/// plays procedural/synthetic fallbacks.
enum SfxKind {
  /// Crisp arcade-style drum percussion hit for TAP notes.
  tap,

  /// Golden high-frequency resonant shimmer layered over a punchy core for ExTAP.
  exTap,

  /// Bright upward brush/swipe transient for FLICK notes.
  flick,

  /// Legacy stereo rising wind-chime whoosh for AIR notes (alias of [airUp]).
  air,

  /// Stereo rising wind-chime whoosh for AIR-UP / slanted-up AIR notes.
  airUp,

  /// Stereo descending airy cut whoosh for AIR-DOWN / slanted-down AIR notes.
  airDown,

  /// Shimmering sky-spark bell hit for AIR-ACTION / AIR-HOLD ticks.
  airAction,

  /// Smooth resonant cyan chime for SLIDE / SLIDE_CURVE notes.
  slide,

  /// Warm tactile amber strike for HOLD notes.
  hold,

  /// Subtle warm rhythmic pulse for continuous HOLD ticks.
  holdTick,

  /// Muffled low warning thud for DAMAGE / mine hits (never ear-piercing).
  damage,

  /// Precision sub-millisecond onset click pulse for the calibration wizard.
  metronome,

  /// Accented downbeat pulse (beat 1 of 4) for the calibration wizard.
  metronomeAccent,

  /// Crisp arcade songwheel horizontal coverflow scroll tick.
  wheelTick,

  /// Stereo folder-slide chime when switching song genres / categories.
  genreSwitch,

  /// Ascending crystalline step when changing chart difficulty.
  diffSwitch,

  /// Bright arcade DECIDE / ENTER confirmation chime.
  confirm,

  /// Soft descending BACK / CANCEL pluck.
  cancel,

  /// Heavy mechanical arcade shutter close transition.
  shutterClose,

  /// Bright pneumatic arcade shutter open release.
  shutterOpen,

  /// Iconic ascending Aime / FeliCa card scan chime.
  cardScan,

  /// Weighty result rank badge slam + harmonic shine.
  rankStamp,

  /// Uplifting rising sparkle arpeggio for rating increases.
  ratingUp,
}

/// System voice announcements & musical arcade fanfares.
enum ArcadeVoiceKind {
  /// Title screen "CHUNITHM!" voice call / stinger.
  titleCall,

  /// Pre-song ready / count-in voice cue.
  songStart,

  /// Result / gameplay FULL COMBO announcement.
  fullCombo,

  /// Result / gameplay ALL JUSTICE announcement.
  allJustice,

  /// TRACK CLEAR announcement.
  trackClear,

  /// TRACK FAILED announcement.
  trackFail,

  /// NEW RECORD announcement.
  newRecord,
}

/// Parsed RIFF/WAVE PCM header metadata for validation and diagnostics.
class WavHeaderInfo {
  const WavHeaderInfo({
    required this.riffTag,
    required this.chunkSize,
    required this.waveTag,
    required this.fmtTag,
    required this.fmtChunkSize,
    required this.audioFormat,
    required this.numChannels,
    required this.sampleRate,
    required this.byteRate,
    required this.blockAlign,
    required this.bitsPerSample,
    required this.dataTag,
    required this.dataSize,
    required this.totalBytes,
  });

  final String riffTag;
  final int chunkSize;
  final String waveTag;
  final String fmtTag;
  final int fmtChunkSize;
  final int audioFormat;
  final int numChannels;
  final int sampleRate;
  final int byteRate;
  final int blockAlign;
  final int bitsPerSample;
  final String dataTag;
  final int dataSize;
  final int totalBytes;

  int get frameCount => blockAlign > 0 ? dataSize ~/ blockAlign : 0;

  double get durationMs =>
      sampleRate > 0 ? (frameCount * 1000.0) / sampleRate : 0.0;

  bool get isValidPcm16 =>
      riffTag == 'RIFF' &&
      waveTag == 'WAVE' &&
      fmtTag == 'fmt ' &&
      fmtChunkSize == 16 &&
      audioFormat == 1 &&
      (numChannels == 1 || numChannels == 2) &&
      sampleRate > 0 &&
      bitsPerSample == 16 &&
      blockAlign == numChannels * 2 &&
      byteRate == sampleRate * blockAlign &&
      dataTag == 'data' &&
      dataSize > 0 &&
      chunkSize == 36 + dataSize &&
      totalBytes == 44 + dataSize;
}

/// Pure-Dart 48 kHz 16-bit PCM WAV generator kept ONLY as a test-fixture utility.
///
/// NOTE: `ChuniAudioEngine` NEVER invokes [SfxSynthesizer] or [SfxBank] at
/// runtime — all audible game SFX come strictly from authentic game audio assets.
class SfxSynthesizer {
  const SfxSynthesizer({this.sampleRate = defaultSampleRate});

  static const int defaultSampleRate = 48000;
  static const int bitsPerSample = 16;

  final int sampleRate;

  /// Synthesizes a complete RIFF/WAVE PCM16 buffer for [kind].
  Uint8List synthesize(SfxKind kind) {
    switch (kind) {
      case SfxKind.tap:
        return _synthesizeTap();
      case SfxKind.exTap:
        return _synthesizeExTap();
      case SfxKind.flick:
        return _synthesizeFlick();
      case SfxKind.air:
      case SfxKind.airUp:
        return _synthesizeAir();
      case SfxKind.airDown:
        return _synthesizeAirDown();
      case SfxKind.airAction:
        return _synthesizeAirAction();
      case SfxKind.slide:
        return _synthesizeSlide();
      case SfxKind.hold:
        return _synthesizeHold();
      case SfxKind.holdTick:
        return _synthesizeHoldTick();
      case SfxKind.damage:
        return _synthesizeDamage();
      case SfxKind.metronome:
        return _synthesizeMetronome(accent: false);
      case SfxKind.metronomeAccent:
        return _synthesizeMetronome(accent: true);
      case SfxKind.wheelTick:
        return _synthesizeWheelTick();
      case SfxKind.genreSwitch:
        return _synthesizeGenreSwitch();
      case SfxKind.diffSwitch:
        return _synthesizeDiffSwitch();
      case SfxKind.confirm:
        return _synthesizeConfirm();
      case SfxKind.cancel:
        return _synthesizeCancel();
      case SfxKind.shutterClose:
        return _synthesizeShutterClose();
      case SfxKind.shutterOpen:
        return _synthesizeShutterOpen();
      case SfxKind.cardScan:
        return _synthesizeCardScan();
      case SfxKind.rankStamp:
        return _synthesizeRankStamp();
      case SfxKind.ratingUp:
        return _synthesizeRatingUp();
    }
  }

  /// Synthesizes a polished, non-harsh musical arcade stinger WAV fallback for
  /// [kind] when an authentic recorded system voice cue is unavailable.
  Uint8List synthesizeVoice(ArcadeVoiceKind kind) {
    switch (kind) {
      case ArcadeVoiceKind.titleCall:
        return _synthesizeChordFanfare(
          freqs: const [523.25, 783.99, 1046.50, 1567.98],
          starts: const [0.00, 0.045, 0.095, 0.145],
          durationSec: 0.34,
          targetPeak: 0.84,
        );
      case ArcadeVoiceKind.songStart:
        return _synthesizeChordFanfare(
          freqs: const [783.99, 1046.50, 1567.98],
          starts: const [0.00, 0.075, 0.115],
          durationSec: 0.28,
          targetPeak: 0.84,
        );
      case ArcadeVoiceKind.fullCombo:
        return _synthesizeChordFanfare(
          freqs: const [587.33, 739.99, 880.00, 1174.66, 1479.98],
          starts: const [0.00, 0.04, 0.08, 0.12, 0.16],
          durationSec: 0.38,
          targetPeak: 0.86,
        );
      case ArcadeVoiceKind.allJustice:
        return _synthesizeChordFanfare(
          freqs: const [659.25, 830.61, 987.77, 1318.51, 1661.22, 1975.53],
          starts: const [0.00, 0.032, 0.064, 0.096, 0.128, 0.160],
          durationSec: 0.42,
          targetPeak: 0.88,
        );
      case ArcadeVoiceKind.trackClear:
        return _synthesizeChordFanfare(
          freqs: const [523.25, 659.25, 783.99, 1046.50],
          starts: const [0.00, 0.045, 0.09, 0.135],
          durationSec: 0.36,
          targetPeak: 0.84,
        );
      case ArcadeVoiceKind.trackFail:
        return _synthesizeChordFanfare(
          freqs: const [440.00, 392.00, 329.63, 261.63],
          starts: const [0.00, 0.065, 0.13, 0.195],
          durationSec: 0.38,
          targetPeak: 0.78,
        );
      case ArcadeVoiceKind.newRecord:
        return _synthesizeChordFanfare(
          freqs: const [880.00, 1108.73, 1318.51, 1760.00, 2217.46],
          starts: const [0.00, 0.035, 0.070, 0.105, 0.145],
          durationSec: 0.36,
          targetPeak: 0.86,
        );
    }
  }

  /// Synthesizes all [SfxKind] entries into an in-memory map.
  Map<SfxKind, Uint8List> synthesizeAll() {
    return {
      for (final kind in SfxKind.values) kind: synthesize(kind),
    };
  }

  /// Synthesizes all [ArcadeVoiceKind] fallback stingers into an in-memory map.
  Map<ArcadeVoiceKind, Uint8List> synthesizeAllVoices() {
    return {
      for (final kind in ArcadeVoiceKind.values) kind: synthesizeVoice(kind),
    };
  }

  /// Parses a canonical 44-byte RIFF/WAVE PCM header for verification.
  static WavHeaderInfo? parseWavHeader(Uint8List bytes) {
    if (bytes.length < 44) return null;
    final bd = ByteData.sublistView(bytes);
    String tag(int offset) => String.fromCharCodes(bytes.sublist(offset, offset + 4));

    return WavHeaderInfo(
      riffTag: tag(0),
      chunkSize: bd.getUint32(4, Endian.little),
      waveTag: tag(8),
      fmtTag: tag(12),
      fmtChunkSize: bd.getUint32(16, Endian.little),
      audioFormat: bd.getUint16(20, Endian.little),
      numChannels: bd.getUint16(22, Endian.little),
      sampleRate: bd.getUint32(24, Endian.little),
      byteRate: bd.getUint32(28, Endian.little),
      blockAlign: bd.getUint16(32, Endian.little),
      bitsPerSample: bd.getUint16(34, Endian.little),
      dataTag: tag(36),
      dataSize: bd.getUint32(40, Endian.little),
      totalBytes: bytes.length,
    );
  }

  /// TAP: crisp, punchy arcade drum hit (~68 ms, mono 48 kHz 16-bit).
  Uint8List _synthesizeTap() {
    const durationSec = 0.068;
    final n = (sampleRate * durationSec).round();
    final samples = Float64List(n);
    final rng = _DeterministicNoise(0x54415001);

    double bodyPhase = 0.0;
    double snapPhase = 0.0;
    double prevNoise = 0.0;

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final attack = _smoothAttack(t, 0.00045);
      final release = _smoothRelease(i, n, 120);

      // Pitch-swept drum body: 290 Hz -> 96 Hz for tactile punch.
      final bodyFreq = 96.0 + 194.0 * math.exp(-t / 0.0085);
      bodyPhase += 2.0 * math.pi * bodyFreq / sampleRate;
      final body = math.sin(bodyPhase) * math.exp(-t / 0.017) * 0.62;

      // Crisp woody click transient around 1.85 kHz.
      snapPhase += 2.0 * math.pi * 1850.0 / sampleRate;
      final click = math.sin(snapPhase) * math.exp(-t / 0.0038) * 0.42;

      // High-passed short noise snap (first-order differentiator).
      final white = rng.nextSigned();
      final hpNoise = white - 0.72 * prevNoise;
      prevNoise = white;
      final snap = hpNoise * math.exp(-t / 0.0045) * 0.28;

      samples[i] = (body + click + snap) * attack * release;
    }

    _removeDcAndNormalize(samples, targetPeak: 0.88);
    return _encodeMonoWav(samples);
  }

  /// ExTAP: punchy TAP core + golden high-frequency bell resonance (~145 ms, stereo 48 kHz 16-bit).
  Uint8List _synthesizeExTap() {
    const durationSec = 0.145;
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);
    final rng = _DeterministicNoise(0x45585402);

    double bodyPhase = 0.0;
    double prevNoise = 0.0;

    // Golden harmonic bell chord (A6, E7, A7, C#8, E8) with slight stereo detuning.
    const partials = [1760.0, 2637.02, 3520.0, 4434.92, 5274.04];
    const gains = [0.30, 0.25, 0.22, 0.16, 0.12];
    const decays = [0.052, 0.044, 0.036, 0.028, 0.022];

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final attack = _smoothAttack(t, 0.0004);
      final release = _smoothRelease(i, n, 240);

      // Tighter low-mid impact body.
      final bodyFreq = 115.0 + 230.0 * math.exp(-t / 0.007);
      bodyPhase += 2.0 * math.pi * bodyFreq / sampleRate;
      final core = math.sin(bodyPhase) * math.exp(-t / 0.015) * 0.56;

      // High-passed sparkle burst.
      final white = rng.nextSigned();
      final hp = white - 0.85 * prevNoise;
      prevNoise = white;
      final sparkle = hp * math.exp(-t / 0.006) * 0.24;

      double shimmerL = 0.0;
      double shimmerR = 0.0;
      for (var p = 0; p < partials.length; p++) {
        final env = math.exp(-t / decays[p]);
        final detune = (p.isEven ? 1.0 : -1.0) * 3.5;
        final wL = 2.0 * math.pi * (partials[p] + detune) * t;
        final wR = 2.0 * math.pi * (partials[p] - detune) * t;
        shimmerL += math.sin(wL) * env * gains[p];
        shimmerR += math.sin(wR) * env * gains[p];
      }

      final envScale = attack * release;
      left[i] = (core + sparkle + shimmerL) * envScale;
      right[i] = (core + sparkle + shimmerR) * envScale;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: 0.90);
    return _encodeStereoWav(left, right);
  }

  /// FLICK: bright crisp upward brush/swipe sound (~96 ms, stereo 48 kHz 16-bit).
  Uint8List _synthesizeFlick() {
    const durationSec = 0.096;
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);
    final rng = _DeterministicNoise(0x464C4B03);

    double chirpPhase = 0.0;
    double overtonePhase = 0.0;
    // Simple state-variable bandpass filter for sweeping brush air.
    double bpLow = 0.0;
    double bpBand = 0.0;

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final progress = t / durationSec;
      final attack = _smoothAttack(t, 0.0012);
      final release = _smoothRelease(i, n, 220);

      // Upward glassy chirp: 1350 Hz -> 3900 Hz.
      final freq = 1350.0 + 2550.0 * math.pow(progress, 0.72);
      chirpPhase += 2.0 * math.pi * freq / sampleRate;
      overtonePhase += 2.0 * math.pi * (freq * 1.5) / sampleRate;

      final chirpEnv = math.exp(-t / 0.026);
      final chirp = (math.sin(chirpPhase) * 0.42 +
              math.sin(overtonePhase) * 0.18) *
          chirpEnv;

      // Sweeping bandpass brush noise: 1800 Hz -> 7200 Hz.
      final cutoff = 1800.0 + 5400.0 * progress;
      final f = (2.0 * math.sin(math.pi * cutoff / sampleRate)).clamp(0.05, 0.85);
      const q = 0.35;
      final white = rng.nextSigned();
      final high = white - bpLow - q * bpBand;
      bpBand += f * high;
      bpLow += f * bpBand;
      final brushEnv = math.sin(math.pi * math.min(1.0, progress * 1.15)) *
          math.exp(-t / 0.042);
      final brush = bpBand * brushEnv * 0.72;

      // Gentle left-to-right stereo flick motion.
      final pan = 0.30 + 0.40 * progress; // 0.30 -> 0.70
      final gainL = math.cos(pan * math.pi * 0.5);
      final gainR = math.sin(pan * math.pi * 0.5);
      final sig = (chirp + brush) * attack * release;

      left[i] = sig * gainL * 1.35;
      right[i] = sig * gainR * 1.35;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: 0.86);
    return _encodeStereoWav(left, right);
  }

  /// AIR: stereo rising wind-chime whoosh (~165 ms, stereo 48 kHz 16-bit).
  Uint8List _synthesizeAir() {
    const durationSec = 0.165;
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);
    final rngL = _DeterministicNoise(0x41495204);
    final rngR = _DeterministicNoise(0x41495299);

    // Rising pentatonic crystalline wind-chimes (C6, E6, G6, C7, E7).
    const chimeFreqs = [1046.50, 1318.51, 1567.98, 2093.00, 2637.02];
    const chimeStarts = [0.000, 0.012, 0.024, 0.038, 0.052];
    const chimePans = [0.22, 0.78, 0.30, 0.72, 0.50];

    double bpLowL = 0.0;
    double bpBandL = 0.0;
    double bpLowR = 0.0;
    double bpBandR = 0.0;

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final progress = t / durationSec;
      final release = _smoothRelease(i, n, 360);

      // Rising airy whoosh (sweeping 900 Hz -> 5600 Hz stereo decorrelated noise).
      final cutoff = 900.0 + 4700.0 * math.pow(progress, 0.85);
      final f = (2.0 * math.sin(math.pi * cutoff / sampleRate)).clamp(0.04, 0.82);
      const q = 0.42;

      final nL = rngL.nextSigned();
      final hiL = nL - bpLowL - q * bpBandL;
      bpBandL += f * hiL;
      bpLowL += f * bpBandL;

      final nR = rngR.nextSigned();
      final hiR = nR - bpLowR - q * bpBandR;
      bpBandR += f * hiR;
      bpLowR += f * bpBandR;

      final whooshEnv =
          math.pow(math.sin(math.pi * progress), 0.75).toDouble() * 0.48;
      double sampleL = bpBandL * whooshEnv;
      double sampleR = bpBandR * whooshEnv;

      // Arpeggiated wind-chime bells panning gently across the stereo field.
      for (var c = 0; c < chimeFreqs.length; c++) {
        final localT = t - chimeStarts[c];
        if (localT < 0) continue;
        final cAttack = _smoothAttack(localT, 0.0015);
        final cDecay = math.exp(-localT / 0.048);
        final freq = chimeFreqs[c] * (1.0 + 0.018 * progress);
        final bell = (math.sin(2.0 * math.pi * freq * localT) * 0.75 +
                math.sin(2.0 * math.pi * (freq * 2.005) * localT) * 0.25) *
            cAttack *
            cDecay *
            0.28;
        final pan = chimePans[c];
        sampleL += bell * math.cos(pan * math.pi * 0.5);
        sampleR += bell * math.sin(pan * math.pi * 0.5);
      }

      left[i] = sampleL * release;
      right[i] = sampleR * release;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: 0.86);
    return _encodeStereoWav(left, right);
  }

  /// SLIDE: bright glassy cyan sweep chime (~84 ms, stereo 48 kHz 16-bit).
  Uint8List _synthesizeSlide() {
    const durationSec = 0.084;
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);

    double phaseL = 0.0;
    double phaseR = 0.0;
    double subPhase = 0.0;

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final progress = t / durationSec;
      final attack = _smoothAttack(t, 0.0008);
      final release = _smoothRelease(i, n, 180);
      final env = math.exp(-t / 0.024) * attack * release;

      final baseFreq = 880.0 + 440.0 * progress;
      phaseL += 2.0 * math.pi * (baseFreq + 4.0) / sampleRate;
      phaseR += 2.0 * math.pi * (baseFreq - 4.0) / sampleRate;
      subPhase += 2.0 * math.pi * (baseFreq * 0.5) / sampleRate;

      final sub = math.sin(subPhase) * 0.34;
      final shimmerL =
          math.sin(phaseL) * 0.46 + math.sin(phaseL * 2.0) * 0.20;
      final shimmerR =
          math.sin(phaseR) * 0.46 + math.sin(phaseR * 2.0) * 0.20;

      left[i] = (sub + shimmerL) * env;
      right[i] = (sub + shimmerR) * env;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: 0.84);
    return _encodeStereoWav(left, right);
  }

  /// HOLD: warm amber percussive lock-in strike (~78 ms, mono 48 kHz 16-bit).
  Uint8List _synthesizeHold() {
    const durationSec = 0.078;
    final n = (sampleRate * durationSec).round();
    final samples = Float64List(n);

    double bodyPhase = 0.0;
    double bellPhase = 0.0;

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final attack = _smoothAttack(t, 0.0005);
      final release = _smoothRelease(i, n, 160);

      final bodyFreq = 130.0 + 180.0 * math.exp(-t / 0.009);
      bodyPhase += 2.0 * math.pi * bodyFreq / sampleRate;
      bellPhase += 2.0 * math.pi * 659.25 / sampleRate; // E5 warm overtone

      final body = math.sin(bodyPhase) * math.exp(-t / 0.020) * 0.58;
      final bell = (math.sin(bellPhase) * 0.32 +
              math.sin(bellPhase * 2.0) * 0.14) *
          math.exp(-t / 0.028);

      samples[i] = (body + bell) * attack * release;
    }

    _removeDcAndNormalize(samples, targetPeak: 0.86);
    return _encodeMonoWav(samples);
  }

  /// METRONOME: ultra-sharp onset click pulse for sub-ms offset calibration (~38 ms, mono).
  Uint8List _synthesizeMetronome({required bool accent}) {
    final durationSec = accent ? 0.044 : 0.036;
    final n = (sampleRate * durationSec).round();
    final samples = Float64List(n);

    final f1 = accent ? 1760.0 : 1174.66; // A6 vs D6
    final f2 = f1 * 2.0;
    final f3 = f1 * 3.0;
    final decay = accent ? 0.0085 : 0.0068;

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      // 0.25 ms razor-sharp attack so acoustic onset aligns cleanly to t=0.
      final attack = _smoothAttack(t, 0.00025);
      final release = _smoothRelease(i, n, 96);
      final env = math.exp(-t / decay);
      final transient = math.exp(-t / 0.0018);

      final tone = math.sin(2.0 * math.pi * f1 * t) * 0.65 +
          math.sin(2.0 * math.pi * f2 * t) * 0.25 +
          math.sin(2.0 * math.pi * f3 * t) * 0.14 * transient;

      samples[i] = tone * env * attack * release;
    }

    _removeDcAndNormalize(samples, targetPeak: accent ? 0.90 : 0.80);
    return _encodeMonoWav(samples);
  }

  /// AIR-DOWN: stereo descending airy cut + soft crystal tail (~150 ms, stereo).
  Uint8List _synthesizeAirDown() {
    const durationSec = 0.150;
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);
    final rngL = _DeterministicNoise(0x414952D1);
    final rngR = _DeterministicNoise(0x414952D2);

    const chimeFreqs = [2093.00, 1567.98, 1318.51, 987.77];
    const chimeStarts = [0.000, 0.014, 0.028, 0.044];
    const chimePans = [0.76, 0.28, 0.68, 0.45];

    double bpLowL = 0.0;
    double bpBandL = 0.0;
    double bpLowR = 0.0;
    double bpBandR = 0.0;

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final progress = t / durationSec;
      final release = _smoothRelease(i, n, 320);

      // Sweeping downward airy whoosh: 4800 Hz -> 850 Hz.
      final cutoff = 4800.0 - 3950.0 * math.pow(progress, 0.8);
      final f = (2.0 * math.sin(math.pi * cutoff / sampleRate)).clamp(0.04, 0.82);
      const q = 0.44;

      final nL = rngL.nextSigned();
      final hiL = nL - bpLowL - q * bpBandL;
      bpBandL += f * hiL;
      bpLowL += f * bpBandL;

      final nR = rngR.nextSigned();
      final hiR = nR - bpLowR - q * bpBandR;
      bpBandR += f * hiR;
      bpLowR += f * bpBandR;

      final whooshEnv =
          math.pow(math.sin(math.pi * progress), 0.72).toDouble() * 0.45;
      double sL = bpBandL * whooshEnv;
      double sR = bpBandR * whooshEnv;

      for (var c = 0; c < chimeFreqs.length; c++) {
        final localT = t - chimeStarts[c];
        if (localT < 0) continue;
        final cAttack = _smoothAttack(localT, 0.0014);
        final cDecay = math.exp(-localT / 0.044);
        final freq = chimeFreqs[c] * (1.0 - 0.02 * progress);
        final bell = (math.sin(2.0 * math.pi * freq * localT) * 0.72 +
                math.sin(2.0 * math.pi * (freq * 1.5) * localT) * 0.24) *
            cAttack *
            cDecay *
            0.30;
        final pan = chimePans[c];
        sL += bell * math.cos(pan * math.pi * 0.5);
        sR += bell * math.sin(pan * math.pi * 0.5);
      }

      left[i] = sL * release;
      right[i] = sR * release;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: 0.85);
    return _encodeStereoWav(left, right);
  }

  /// AIR-ACTION: shimmering sky-spark bell hit (~115 ms, stereo).
  Uint8List _synthesizeAirAction() {
    const durationSec = 0.115;
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);

    const freqs = [1318.51, 1975.53, 2637.02, 3951.07];
    const gains = [0.36, 0.30, 0.22, 0.14];
    const decays = [0.046, 0.038, 0.030, 0.022];

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final attack = _smoothAttack(t, 0.0007);
      final release = _smoothRelease(i, n, 240);
      double sL = 0.0;
      double sR = 0.0;
      for (var k = 0; k < freqs.length; k++) {
        final env = math.exp(-t / decays[k]);
        final detune = (k.isEven ? 1.0 : -1.0) * 4.2;
        sL += math.sin(2.0 * math.pi * (freqs[k] + detune) * t) * env * gains[k];
        sR += math.sin(2.0 * math.pi * (freqs[k] - detune) * t) * env * gains[k];
      }
      final punch = math.sin(2.0 * math.pi * 320.0 * t) * math.exp(-t / 0.011) * 0.34;
      final scale = attack * release;
      left[i] = (sL + punch) * scale;
      right[i] = (sR + punch) * scale;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: 0.85);
    return _encodeStereoWav(left, right);
  }

  /// HOLD-TICK: gentle tactile amber pulse (~48 ms, mono).
  Uint8List _synthesizeHoldTick() {
    const durationSec = 0.048;
    final n = (sampleRate * durationSec).round();
    final samples = Float64List(n);

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final attack = _smoothAttack(t, 0.0008);
      final release = _smoothRelease(i, n, 120);
      final env = math.exp(-t / 0.014);
      final sig = math.sin(2.0 * math.pi * 783.99 * t) * 0.58 +
          math.sin(2.0 * math.pi * 1174.66 * t) * 0.28 +
          math.sin(2.0 * math.pi * 392.00 * t) * 0.22;
      samples[i] = sig * env * attack * release;
    }

    _removeDcAndNormalize(samples, targetPeak: 0.78);
    return _encodeMonoWav(samples);
  }

  /// DAMAGE: warm muffled low warning thud (~120 ms, mono, non-harsh).
  Uint8List _synthesizeDamage() {
    const durationSec = 0.120;
    final n = (sampleRate * durationSec).round();
    final samples = Float64List(n);

    double phase1 = 0.0;
    double phase2 = 0.0;
    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final progress = t / durationSec;
      final attack = _smoothAttack(t, 0.0020);
      final release = _smoothRelease(i, n, 260);
      final f1 = 155.0 - 78.0 * progress;
      final f2 = 220.0 - 115.0 * progress;
      phase1 += 2.0 * math.pi * f1 / sampleRate;
      phase2 += 2.0 * math.pi * f2 / sampleRate;
      final env = math.exp(-t / 0.044);
      final sig = math.sin(phase1) * 0.68 +
          math.sin(phase2) * 0.28 +
          math.sin(phase1 * 2.0) * 0.12 * math.exp(-t / 0.018);
      samples[i] = sig * env * attack * release;
    }

    _removeDcAndNormalize(samples, targetPeak: 0.82);
    return _encodeMonoWav(samples);
  }

  /// WHEEL-TICK: crisp arcade songwheel scroll click (~38 ms, mono).
  Uint8List _synthesizeWheelTick() {
    const durationSec = 0.038;
    final n = (sampleRate * durationSec).round();
    final samples = Float64List(n);

    double phase = 0.0;
    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final attack = _smoothAttack(t, 0.0004);
      final release = _smoothRelease(i, n, 96);
      final freq = 1480.0 + 420.0 * math.exp(-t / 0.004);
      phase += 2.0 * math.pi * freq / sampleRate;
      final tone = math.sin(phase) * math.exp(-t / 0.009) * 0.68 +
          math.sin(2.0 * math.pi * 2960.0 * t) * math.exp(-t / 0.0045) * 0.30;
      samples[i] = tone * attack * release;
    }

    _removeDcAndNormalize(samples, targetPeak: 0.80);
    return _encodeMonoWav(samples);
  }

  /// GENRE-SWITCH: warm stereo folder-slide double chime (~96 ms, stereo).
  Uint8List _synthesizeGenreSwitch() {
    const durationSec = 0.096;
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final progress = t / durationSec;
      final release = _smoothRelease(i, n, 220);

      final n1 = math.sin(2.0 * math.pi * 659.25 * t) *
          _smoothAttack(t, 0.0012) *
          math.exp(-t / 0.026) *
          0.55;
      final t2 = t - 0.024;
      final n2 = t2 >= 0
          ? (math.sin(2.0 * math.pi * 987.77 * t2) * 0.62 +
                  math.sin(2.0 * math.pi * 1479.98 * t2) * 0.24) *
              _smoothAttack(t2, 0.0012) *
              math.exp(-t2 / 0.036)
          : 0.0;

      final pan = 0.28 + 0.44 * progress;
      final sig = (n1 + n2) * release;
      left[i] = sig * math.cos(pan * math.pi * 0.5) * 1.3;
      right[i] = sig * math.sin(pan * math.pi * 0.5) * 1.3;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: 0.82);
    return _encodeStereoWav(left, right);
  }

  /// DIFF-SWITCH: bright crystalline pitch step (~74 ms, stereo).
  Uint8List _synthesizeDiffSwitch() {
    const durationSec = 0.074;
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final attack = _smoothAttack(t, 0.0006);
      final release = _smoothRelease(i, n, 180);
      final env1 = math.exp(-t / 0.018);
      final t2 = t - 0.018;
      final env2 = t2 >= 0 ? _smoothAttack(t2, 0.0008) * math.exp(-t2 / 0.028) : 0.0;

      final aL = math.sin(2.0 * math.pi * 1046.50 * t) * env1 * 0.46;
      final aR = math.sin(2.0 * math.pi * 1052.00 * t) * env1 * 0.46;
      final bL = t2 >= 0 ? math.sin(2.0 * math.pi * 1567.98 * t2) * env2 * 0.58 : 0.0;
      final bR = t2 >= 0 ? math.sin(2.0 * math.pi * 1562.00 * t2) * env2 * 0.58 : 0.0;

      left[i] = (aL + bL) * attack * release;
      right[i] = (aR + bR) * attack * release;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: 0.82);
    return _encodeStereoWav(left, right);
  }

  /// CONFIRM: bright arcade DECIDE major-fifth bell chime (~135 ms, stereo).
  Uint8List _synthesizeConfirm() {
    return _synthesizeChordFanfare(
      freqs: const [880.00, 1318.51, 1760.00],
      starts: const [0.000, 0.022, 0.044],
      durationSec: 0.135,
      targetPeak: 0.86,
    );
  }

  /// CANCEL: soft descending minor-third pluck (~90 ms, mono).
  Uint8List _synthesizeCancel() {
    const durationSec = 0.090;
    final n = (sampleRate * durationSec).round();
    final samples = Float64List(n);

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final release = _smoothRelease(i, n, 200);
      final s1 = math.sin(2.0 * math.pi * 659.25 * t) *
          _smoothAttack(t, 0.001) *
          math.exp(-t / 0.024) *
          0.52;
      final t2 = t - 0.026;
      final s2 = t2 >= 0
          ? (math.sin(2.0 * math.pi * 493.88 * t2) * 0.58 +
                  math.sin(2.0 * math.pi * 246.94 * t2) * 0.22) *
              _smoothAttack(t2, 0.0012) *
              math.exp(-t2 / 0.032)
          : 0.0;
      samples[i] = (s1 + s2) * release;
    }

    _removeDcAndNormalize(samples, targetPeak: 0.80);
    return _encodeMonoWav(samples);
  }

  /// SHUTTER-CLOSE: mechanical pneumatic close + cushioned lock thud (~175 ms, stereo).
  Uint8List _synthesizeShutterClose() {
    const durationSec = 0.175;
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);
    final rngL = _DeterministicNoise(0x534855C1);
    final rngR = _DeterministicNoise(0x534855C2);

    double bpLowL = 0.0;
    double bpBandL = 0.0;
    double bpLowR = 0.0;
    double bpBandR = 0.0;
    double subPhase = 0.0;

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final progress = t / durationSec;
      final release = _smoothRelease(i, n, 320);

      // Sweeping pneumatic slide closing into center.
      final cutoff = 2800.0 - 2100.0 * progress;
      final f = (2.0 * math.sin(math.pi * cutoff / sampleRate)).clamp(0.04, 0.78);
      const q = 0.50;
      final wL = rngL.nextSigned();
      bpBandL += f * (wL - bpLowL - q * bpBandL);
      bpLowL += f * bpBandL;
      final wR = rngR.nextSigned();
      bpBandR += f * (wR - bpLowR - q * bpBandR);
      bpLowR += f * bpBandR;

      final slideEnv = _smoothAttack(t, 0.006) * math.exp(-t / 0.075) * 0.48;

      // Metallic center latch impact at t = 62 ms.
      final latchT = t - 0.062;
      double latch = 0.0;
      if (latchT >= 0) {
        final subFreq = 68.0 + 130.0 * math.exp(-latchT / 0.014);
        subPhase += 2.0 * math.pi * subFreq / sampleRate;
        latch = (math.sin(subPhase) * math.exp(-latchT / 0.036) * 0.78 +
                math.sin(2.0 * math.pi * 840.0 * latchT) *
                    math.exp(-latchT / 0.015) *
                    0.26) *
            _smoothAttack(latchT, 0.0008);
      }

      left[i] = (bpBandL * slideEnv + latch) * release;
      right[i] = (bpBandR * slideEnv + latch) * release;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: 0.86);
    return _encodeStereoWav(left, right);
  }

  /// SHUTTER-OPEN: bright pneumatic release + rising harmonic shimmer (~170 ms, stereo).
  Uint8List _synthesizeShutterOpen() {
    const durationSec = 0.170;
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);
    final rngL = _DeterministicNoise(0x53485501);
    final rngR = _DeterministicNoise(0x53485502);

    double bpLowL = 0.0;
    double bpBandL = 0.0;
    double bpLowR = 0.0;
    double bpBandR = 0.0;

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final progress = t / durationSec;
      final attack = _smoothAttack(t, 0.002);
      final release = _smoothRelease(i, n, 340);

      final cutoff = 750.0 + 3600.0 * math.pow(progress, 0.85);
      final f = (2.0 * math.sin(math.pi * cutoff / sampleRate)).clamp(0.04, 0.80);
      const q = 0.45;
      final wL = rngL.nextSigned();
      bpBandL += f * (wL - bpLowL - q * bpBandL);
      bpLowL += f * bpBandL;
      final wR = rngR.nextSigned();
      bpBandR += f * (wR - bpLowR - q * bpBandR);
      bpLowR += f * bpBandR;

      final whooshEnv = math.sin(math.pi * progress) * 0.44;
      final chimeL = (math.sin(2.0 * math.pi * 880.0 * t) * 0.34 +
              math.sin(2.0 * math.pi * 1322.0 * t) * 0.28) *
          math.exp(-t / 0.068);
      final chimeR = (math.sin(2.0 * math.pi * 884.0 * t) * 0.34 +
              math.sin(2.0 * math.pi * 1315.0 * t) * 0.28) *
          math.exp(-t / 0.068);

      left[i] = (bpBandL * whooshEnv + chimeL) * attack * release;
      right[i] = (bpBandR * whooshEnv + chimeR) * attack * release;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: 0.84);
    return _encodeStereoWav(left, right);
  }

  /// CARD-SCAN: iconic 3-note ascending Aime / FeliCa chime (~185 ms, stereo).
  Uint8List _synthesizeCardScan() {
    return _synthesizeChordFanfare(
      freqs: const [1046.50, 1318.51, 2093.00],
      starts: const [0.000, 0.046, 0.092],
      durationSec: 0.185,
      targetPeak: 0.86,
    );
  }

  /// RANK-STAMP: weighty impact slam + bright golden rank chord (~190 ms, stereo).
  Uint8List _synthesizeRankStamp() {
    const durationSec = 0.190;
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);

    double impactPhase = 0.0;
    const chord = [523.25, 783.99, 1046.50, 1567.98];

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final attack = _smoothAttack(t, 0.0006);
      final release = _smoothRelease(i, n, 360);

      final impactFreq = 64.0 + 185.0 * math.exp(-t / 0.012);
      impactPhase += 2.0 * math.pi * impactFreq / sampleRate;
      final slam = math.sin(impactPhase) * math.exp(-t / 0.036) * 0.68;

      double shineL = 0.0;
      double shineR = 0.0;
      for (var k = 0; k < chord.length; k++) {
        final env = math.exp(-t / (0.088 - k * 0.012));
        final detune = (k.isEven ? 1.0 : -1.0) * 3.0;
        shineL += math.sin(2.0 * math.pi * (chord[k] + detune) * t) * env * 0.22;
        shineR += math.sin(2.0 * math.pi * (chord[k] - detune) * t) * env * 0.22;
      }

      left[i] = (slam + shineL) * attack * release;
      right[i] = (slam + shineR) * attack * release;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: 0.88);
    return _encodeStereoWav(left, right);
  }

  /// RATING-UP: uplifting 4-note rising sparkle arpeggio (~185 ms, stereo).
  Uint8List _synthesizeRatingUp() {
    return _synthesizeChordFanfare(
      freqs: const [783.99, 987.77, 1174.66, 1567.98],
      starts: const [0.000, 0.032, 0.064, 0.096],
      durationSec: 0.185,
      targetPeak: 0.86,
    );
  }

  /// Shared gentle stereo arpeggiated bell/chord synthesizer for UI chimes & voice stingers.
  Uint8List _synthesizeChordFanfare({
    required List<double> freqs,
    required List<double> starts,
    required double durationSec,
    required double targetPeak,
  }) {
    final n = (sampleRate * durationSec).round();
    final left = Float64List(n);
    final right = Float64List(n);
    final fadeSamples = math.min(480, n ~/ 6);

    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final release = _smoothRelease(i, n, fadeSamples);
      double sL = 0.0;
      double sR = 0.0;

      for (var k = 0; k < freqs.length; k++) {
        final localT = t - starts[k];
        if (localT < 0) continue;
        final attack = _smoothAttack(localT, 0.0025);
        final decay = math.exp(-localT / (durationSec * 0.42));
        final f = freqs[k];
        final tone = (math.sin(2.0 * math.pi * f * localT) * 0.68 +
                math.sin(2.0 * math.pi * (f * 2.0) * localT) * 0.20 * math.exp(-localT / 0.04) +
                math.sin(2.0 * math.pi * (f * 0.5) * localT) * 0.16) *
            attack *
            decay;
        final pan = freqs.length <= 1
            ? 0.5
            : 0.24 + 0.52 * (k / (freqs.length - 1));
        sL += tone * math.cos(pan * math.pi * 0.5);
        sR += tone * math.sin(pan * math.pi * 0.5);
      }

      left[i] = sL * release;
      right[i] = sR * release;
    }

    _removeDcAndNormalizeStereo(left, right, targetPeak: targetPeak);
    return _encodeStereoWav(left, right);
  }

  static double _smoothAttack(double tSec, double attackSec) {
    if (tSec >= attackSec) return 1.0;
    if (tSec <= 0.0) return 0.0;
    final x = tSec / attackSec;
    return 0.5 - 0.5 * math.cos(math.pi * x);
  }

  static double _smoothRelease(int index, int total, int fadeSamples) {
    final remaining = total - 1 - index;
    if (remaining >= fadeSamples) return 1.0;
    if (remaining <= 0) return 0.0;
    final x = remaining / fadeSamples;
    return 0.5 - 0.5 * math.cos(math.pi * x);
  }

  static void _removeDcAndNormalize(
    Float64List samples, {
    required double targetPeak,
  }) {
    if (samples.isEmpty) return;
    double mean = 0.0;
    for (var i = 0; i < samples.length; i++) {
      mean += samples[i];
    }
    mean /= samples.length;

    double peak = 0.0;
    for (var i = 0; i < samples.length; i++) {
      final v = samples[i] - mean;
      samples[i] = v;
      final absV = v.abs();
      if (absV > peak) peak = absV;
    }
    if (peak <= 1e-9) return;
    final scale = targetPeak / peak;
    for (var i = 0; i < samples.length; i++) {
      samples[i] = (samples[i] * scale).clamp(-1.0, 1.0);
    }
  }

  static void _removeDcAndNormalizeStereo(
    Float64List left,
    Float64List right, {
    required double targetPeak,
  }) {
    if (left.isEmpty) return;
    double meanL = 0.0;
    double meanR = 0.0;
    for (var i = 0; i < left.length; i++) {
      meanL += left[i];
      meanR += right[i];
    }
    meanL /= left.length;
    meanR /= right.length;

    double peak = 0.0;
    for (var i = 0; i < left.length; i++) {
      final l = left[i] - meanL;
      final r = right[i] - meanR;
      left[i] = l;
      right[i] = r;
      if (l.abs() > peak) peak = l.abs();
      if (r.abs() > peak) peak = r.abs();
    }
    if (peak <= 1e-9) return;
    final scale = targetPeak / peak;
    for (var i = 0; i < left.length; i++) {
      left[i] = (left[i] * scale).clamp(-1.0, 1.0);
      right[i] = (right[i] * scale).clamp(-1.0, 1.0);
    }
  }

  Uint8List _encodeMonoWav(Float64List samples) {
    final dataSize = samples.length * 2;
    final bytes = Uint8List(44 + dataSize);
    final bd = ByteData.sublistView(bytes);
    _writeWavHeader(
      bytes,
      bd,
      numChannels: 1,
      sampleRate: sampleRate,
      dataSize: dataSize,
    );
    var offset = 44;
    for (var i = 0; i < samples.length; i++) {
      final pcm = (samples[i] * 32767.0).round().clamp(-32768, 32767);
      bd.setInt16(offset, pcm, Endian.little);
      offset += 2;
    }
    return bytes;
  }

  Uint8List _encodeStereoWav(Float64List left, Float64List right) {
    final frames = left.length;
    final dataSize = frames * 4;
    final bytes = Uint8List(44 + dataSize);
    final bd = ByteData.sublistView(bytes);
    _writeWavHeader(
      bytes,
      bd,
      numChannels: 2,
      sampleRate: sampleRate,
      dataSize: dataSize,
    );
    var offset = 44;
    for (var i = 0; i < frames; i++) {
      final pcmL = (left[i] * 32767.0).round().clamp(-32768, 32767);
      final pcmR = (right[i] * 32767.0).round().clamp(-32768, 32767);
      bd.setInt16(offset, pcmL, Endian.little);
      bd.setInt16(offset + 2, pcmR, Endian.little);
      offset += 4;
    }
    return bytes;
  }

  static void _writeWavHeader(
    Uint8List bytes,
    ByteData bd, {
    required int numChannels,
    required int sampleRate,
    required int dataSize,
  }) {
    final blockAlign = numChannels * (bitsPerSample ~/ 8);
    final byteRate = sampleRate * blockAlign;

    // "RIFF"
    bytes[0] = 0x52;
    bytes[1] = 0x49;
    bytes[2] = 0x46;
    bytes[3] = 0x46;
    bd.setUint32(4, 36 + dataSize, Endian.little);

    // "WAVE"
    bytes[8] = 0x57;
    bytes[9] = 0x41;
    bytes[10] = 0x56;
    bytes[11] = 0x45;

    // "fmt "
    bytes[12] = 0x66;
    bytes[13] = 0x6D;
    bytes[14] = 0x74;
    bytes[15] = 0x20;
    bd.setUint32(16, 16, Endian.little); // PCM fmt chunk size
    bd.setUint16(20, 1, Endian.little); // AudioFormat = 1 (PCM)
    bd.setUint16(22, numChannels, Endian.little);
    bd.setUint32(24, sampleRate, Endian.little);
    bd.setUint32(28, byteRate, Endian.little);
    bd.setUint16(32, blockAlign, Endian.little);
    bd.setUint16(34, bitsPerSample, Endian.little);

    // "data"
    bytes[36] = 0x64;
    bytes[37] = 0x61;
    bytes[38] = 0x74;
    bytes[39] = 0x61;
    bd.setUint32(40, dataSize, Endian.little);
  }
}

/// Test-only in-memory WAV fixture bank (NEVER used by `ChuniAudioEngine`).
class SfxBank {
  SfxBank._(this._buffers, this._voiceBuffers, this.sampleRate);

  factory SfxBank.generate({int sampleRate = SfxSynthesizer.defaultSampleRate}) {
    final synth = SfxSynthesizer(sampleRate: sampleRate);
    return SfxBank._(
      synth.synthesizeAll(),
      synth.synthesizeAllVoices(),
      sampleRate,
    );
  }

  final Map<SfxKind, Uint8List> _buffers;
  final Map<ArcadeVoiceKind, Uint8List> _voiceBuffers;
  final int sampleRate;

  Uint8List bytesFor(SfxKind kind) => _buffers[kind]!;

  Uint8List voiceBytesFor(ArcadeVoiceKind kind) => _voiceBuffers[kind]!;

  Iterable<SfxKind> get kinds => _buffers.keys;

  Iterable<ArcadeVoiceKind> get voiceKinds => _voiceBuffers.keys;

  int get totalMemoryBytes =>
      _buffers.values.fold<int>(0, (sum, b) => sum + b.length) +
      _voiceBuffers.values.fold<int>(0, (sum, b) => sum + b.length);
}

/// Fast deterministic xorshift32 PRNG so synthesized SFX waveforms are bit-reproducible.
class _DeterministicNoise {
  _DeterministicNoise(this._state);

  int _state;

  double nextSigned() {
    var x = _state;
    x ^= (x << 13) & 0xFFFFFFFF;
    x ^= (x >>> 17) & 0xFFFFFFFF;
    x ^= (x << 5) & 0xFFFFFFFF;
    _state = x == 0 ? 0x9E3779B9 : x;
    return (_state / 2147483647.5) - 1.0;
  }
}
