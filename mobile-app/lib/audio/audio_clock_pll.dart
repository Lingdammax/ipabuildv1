import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Lifecycle phase of the cross-platform audio-visual PLL clock
/// (aligned with `specs/highway_3d_sync.md` Section 4.5).
enum AudioClockPhase {
  stopped,
  leadIn,
  warmupLock,
  tracking,
  rateSettle,
  seekFence,
  paused,
}

/// Configuration parameters for the critically damped 2nd-order Type-II
/// alpha-beta audio-visual PLL (`specs/highway_3d_sync.md` Section 4).
class AudioClockPllConfig {
  const AudioClockPllConfig({
    this.naturalFrequencyHz = 0.80,
    this.dampingRatio = 1.0,
    this.minAlpha = 0.02,
    this.maxAlpha = 0.35,
    this.fastCaptureAlpha = 0.28,
    this.microDeadbandMs = 0.35,
    this.hardSyncThresholdMs = 45.0,
    this.hardSyncConfirmCount = 2,
    this.maxRateTrimFraction = 0.015,
    this.slewGainPerMs = 0.008,
    this.minSlewRateFactor = 0.96,
    this.maxSlewRateFactor = 1.04,
    this.medianWindowSize = 5,
    this.hampelMinThresholdMs = 12.0,
    this.hampelMadMultiplier = 3.5,
    this.duplicateEdgeEpsilonMs = 0.05,
    this.duplicateStallThresholdMs = 65.0,
    this.warmupWindowMs = 250.0,
    this.seekFenceWindowMs = 60.0,
    this.seekFenceRejectDistanceMs = 250.0,
    this.rateSettleSilenceMs = 40.0,
    this.rateFastCaptureWindowMs = 300.0,
    this.hardwareLatencyMs = 0.0,
  });

  /// Platform-calibrated default baseline pipeline latency from
  /// `specs/highway_3d_sync.md` Section 4.2 (iOS 18 ms, Windows 22 ms, Android 32 ms).
  factory AudioClockPllConfig.forPlatform(TargetPlatform platform) {
    final latencyMs = switch (platform) {
      TargetPlatform.iOS || TargetPlatform.macOS => 18.0,
      TargetPlatform.windows => 22.0,
      TargetPlatform.android => 32.0,
      _ => 22.0,
    };
    return AudioClockPllConfig(hardwareLatencyMs: latencyMs);
  }

  /// Continuous-domain natural frequency f_n (default 0.80 Hz => omega_n = 0.0050265 rad/ms).
  final double naturalFrequencyHz;

  /// Damping ratio zeta (1.0 = critically damped, zero overshoot/ringing).
  final double dampingRatio;

  /// Lower clamp for discrete proportional gain alpha(dt).
  final double minAlpha;

  /// Upper clamp for discrete proportional gain alpha(dt).
  final double maxAlpha;

  /// Fast-capture alpha used for 300 ms following a playback-rate change.
  final double fastCaptureAlpha;

  /// Micro-deadband threshold (ms): freezes frequency integrator inside ±0.35 ms.
  final double microDeadbandMs;

  /// Phase residual threshold (ms) above which hard sync is triggered (45.0 ms).
  final double hardSyncThresholdMs;

  /// Consecutive valid hardware edges exceeding [hardSyncThresholdMs] required
  /// outside the warmup window to execute a confirmed hard sync.
  final int hardSyncConfirmCount;

  /// Maximum fractional clock frequency trim (±1.5% => r_hat in [0.985r, 1.015r]).
  final double maxRateTrimFraction;

  /// VSync frame-level slew coupling gain k_slew (default 0.008 ms^-1).
  final double slewGainPerMs;

  /// Minimum output visual clock velocity multiplier (0.96 * r => strictly monotonic).
  final double minSlewRateFactor;

  /// Maximum output visual clock velocity multiplier (1.04 * r => <= ±4% speed variance).
  final double maxSlewRateFactor;

  /// Sliding window length for rate-normalized median + Hampel/MAD filter (W = 5).
  final int medianWindowSize;

  /// Minimum Hampel/MAD spike rejection threshold (12.0 ms).
  final double hampelMinThresholdMs;

  /// Hampel/MAD multiplier (3.5 * MAD).
  final double hampelMadMultiplier;

  /// Threshold below which consecutive hardware positions are treated as
  /// duplicate reads within the same mixer buffer period (0.05 ms).
  final double duplicateEdgeEpsilonMs;

  /// Duration (ms) of unchanged raw hardware position before marking audio underrun stall.
  final double duplicateStallThresholdMs;

  /// Initial warmup lock window (250 ms) allowing rapid first-edge phase lock.
  final double warmupWindowMs;

  /// Post-seek stale callback rejection window (60 ms).
  final double seekFenceWindowMs;

  /// Distance threshold (250 ms) during seek fence to drop stale pre-seek callbacks.
  final double seekFenceRejectDistanceMs;

  /// Post-rate-change DSP group-delay silence window (40 ms).
  final double rateSettleSilenceMs;

  /// Fast-capture window following DSP settle (300 ms).
  final double rateFastCaptureWindowMs;

  /// Platform baseline audio pipeline output latency L_hw (ms).
  final double hardwareLatencyMs;

  /// Continuous-domain natural angular frequency omega_n in rad/ms.
  double get omegaNRadPerMs => (2.0 * math.pi * naturalFrequencyHz) / 1000.0;

  /// Computes variable-step critically damped alpha(dtMs) per Section 4.3(1).
  double alphaForDtMs(double dtMs) {
    final dt = dtMs.clamp(1.0, 100.0);
    final raw = 1.0 - math.exp(-2.0 * dampingRatio * omegaNRadPerMs * dt);
    return raw.clamp(minAlpha, maxAlpha);
  }

  /// Computes variable-step critically damped beta(dtMs) in ms^-1 per Section 4.3(1).
  double betaForDtMs(double dtMs) {
    final dt = dtMs.clamp(1.0, 100.0);
    final wn = omegaNRadPerMs;
    return (wn * wn * dt) / (1.0 + dampingRatio * wn * dt);
  }

  AudioClockPllConfig copyWith({
    double? naturalFrequencyHz,
    double? dampingRatio,
    double? minAlpha,
    double? maxAlpha,
    double? fastCaptureAlpha,
    double? microDeadbandMs,
    double? hardSyncThresholdMs,
    int? hardSyncConfirmCount,
    double? maxRateTrimFraction,
    double? slewGainPerMs,
    double? minSlewRateFactor,
    double? maxSlewRateFactor,
    int? medianWindowSize,
    double? hampelMinThresholdMs,
    double? hampelMadMultiplier,
    double? duplicateEdgeEpsilonMs,
    double? duplicateStallThresholdMs,
    double? warmupWindowMs,
    double? seekFenceWindowMs,
    double? seekFenceRejectDistanceMs,
    double? rateSettleSilenceMs,
    double? rateFastCaptureWindowMs,
    double? hardwareLatencyMs,
  }) =>
      AudioClockPllConfig(
        naturalFrequencyHz: naturalFrequencyHz ?? this.naturalFrequencyHz,
        dampingRatio: dampingRatio ?? this.dampingRatio,
        minAlpha: minAlpha ?? this.minAlpha,
        maxAlpha: maxAlpha ?? this.maxAlpha,
        fastCaptureAlpha: fastCaptureAlpha ?? this.fastCaptureAlpha,
        microDeadbandMs: microDeadbandMs ?? this.microDeadbandMs,
        hardSyncThresholdMs: hardSyncThresholdMs ?? this.hardSyncThresholdMs,
        hardSyncConfirmCount: hardSyncConfirmCount ?? this.hardSyncConfirmCount,
        maxRateTrimFraction: maxRateTrimFraction ?? this.maxRateTrimFraction,
        slewGainPerMs: slewGainPerMs ?? this.slewGainPerMs,
        minSlewRateFactor: minSlewRateFactor ?? this.minSlewRateFactor,
        maxSlewRateFactor: maxSlewRateFactor ?? this.maxSlewRateFactor,
        medianWindowSize: medianWindowSize ?? this.medianWindowSize,
        hampelMinThresholdMs: hampelMinThresholdMs ?? this.hampelMinThresholdMs,
        hampelMadMultiplier: hampelMadMultiplier ?? this.hampelMadMultiplier,
        duplicateEdgeEpsilonMs:
            duplicateEdgeEpsilonMs ?? this.duplicateEdgeEpsilonMs,
        duplicateStallThresholdMs:
            duplicateStallThresholdMs ?? this.duplicateStallThresholdMs,
        warmupWindowMs: warmupWindowMs ?? this.warmupWindowMs,
        seekFenceWindowMs: seekFenceWindowMs ?? this.seekFenceWindowMs,
        seekFenceRejectDistanceMs:
            seekFenceRejectDistanceMs ?? this.seekFenceRejectDistanceMs,
        rateSettleSilenceMs: rateSettleSilenceMs ?? this.rateSettleSilenceMs,
        rateFastCaptureWindowMs:
            rateFastCaptureWindowMs ?? this.rateFastCaptureWindowMs,
        hardwareLatencyMs: hardwareLatencyMs ?? this.hardwareLatencyMs,
      );
}

/// Snapshot of internal PLL telemetry for diagnostics and verification.
class AudioClockPllDiagnostics {
  const AudioClockPllDiagnostics({
    required this.phase,
    required this.clockEpoch,
    required this.estimatedMediaMs,
    required this.rawBgmClockMs,
    required this.synchronizedClockMs,
    required this.playbackRate,
    required this.estimatedRate,
    required this.rateTrim,
    required this.audioOffsetMs,
    required this.lastPhaseErrorMs,
    required this.hardSyncCount,
    required this.hardwareSampleCount,
    required this.droppedStaleCount,
    required this.isRunning,
    required this.isAudioStalled,
  });

  final AudioClockPhase phase;
  final int clockEpoch;
  final double estimatedMediaMs;
  final double rawBgmClockMs;
  final double synchronizedClockMs;
  final double playbackRate;
  final double estimatedRate;
  final double rateTrim;
  final double audioOffsetMs;
  final double lastPhaseErrorMs;
  final int hardSyncCount;
  final int hardwareSampleCount;
  final int droppedStaleCount;
  final bool isRunning;
  final bool isAudioStalled;
}

/// Cross-platform zero-drift anti-jitter PLL audio-visual clock synchronizer.
///
/// Strictly implements `specs/highway_3d_sync.md` Section 4:
/// 1. **Stage 1**: Epoch fencing, 60 ms A-B seek fence, duplicate mixer-buffer
///    edge-only filtering, hardware pipeline latency compensation, and a
///    5-point rate-normalized sliding median + Hampel/MAD spike filter.
/// 2. **Stage 2**: Critically damped ($\zeta = 1.0$, $f_n = 0.80\text{ Hz}$)
///    variable-step Type-II $\alpha$-$\beta$ PLL with 0.35 ms micro-deadband,
///    ±1.5% frequency trim clamping, and 2-edge confirmed 45 ms hard sync.
/// 3. **Stage 3**: 120fps VSync slew-limited strictly monotonic output
///    integrator ($v_{\text{out}} \in [0.96 r, 1.04 r]$) with zero per-frame GC.
/// 4. **Offset Sign Contract**: $t_{\text{vis}} = x_{\text{bgm}} - \text{audioOffsetMs}$,
///    $t_{\text{judge}} = t_{\text{vis}} - \text{judgeOffsetMs}$.
class AudioClockPll {
  AudioClockPll({
    this.config = const AudioClockPllConfig(),
    int Function()? monotonicMicros,
  }) : _monotonicMicros = monotonicMicros ?? _defaultStopwatchClock();

  static int Function() _defaultStopwatchClock() {
    final sw = Stopwatch()..start();
    return () => sw.elapsedMicroseconds;
  }

  AudioClockPllConfig config;
  final int Function() _monotonicMicros;

  // Pre-allocated fixed-capacity ring buffers (zero GC in hot callback/frame loops).
  static const int _maxWindowCap = 9;
  final List<double> _edgeTimesMs = List<double>.filled(_maxWindowCap, 0.0);
  final List<double> _edgePositionsMs = List<double>.filled(_maxWindowCap, 0.0);
  final List<double> _scratchProj = List<double>.filled(_maxWindowCap, 0.0);
  final List<double> _scratchAbsDev = List<double>.filled(_maxWindowCap, 0.0);
  int _edgeWindowCount = 0;
  int _edgeWindowHead = 0;

  bool _isRunning = false;
  bool _isAudioStalled = false;
  AudioClockPhase _phase = AudioClockPhase.stopped;
  int _clockEpoch = 0;

  double _playbackRate = 1.0; // Nominal r in [0.5, 1.5]
  double _xHatMs = 0.0; // PLL estimated phase x_hat_m
  double _rHat = 1.0; // PLL estimated effective rate r_hat_m
  double _xBgmMs = 0.0; // Slew-limited strictly monotonic visual BGM clock
  double _audioOffsetMs = 0.0;

  double _lastEdgeObsMs = 0.0; // t_m of last valid PLL edge
  double _lastFrameMs = 0.0; // t_{frame,n-1}
  double _lastRawPosMs = 0.0;
  bool _hasLastRawPos = false;
  bool _hasCrossedZero = true;

  double _warmupUntilMs = -1.0;
  double _seekFenceUntilMs = -1.0;
  double _seekTargetMs = 0.0;
  double _rateSettleUntilMs = -1.0;
  double _fastCaptureUntilMs = -1.0;

  int _consecutiveHardSyncEdges = 0;
  int _consecutiveSpikeCount = 0;
  double _lastPhaseErrorMs = 0.0;
  int _hardSyncCount = 0;
  int _hardwareSampleCount = 0;
  int _droppedStaleCount = 0;

  bool get isRunning => _isRunning;
  bool get isAudioStalled => _isAudioStalled;
  AudioClockPhase get phase => _phase;
  int get clockEpoch => _clockEpoch;
  double get playbackRate => _playbackRate;
  double get estimatedRate => _rHat;

  /// Fractional frequency trim relative to nominal playback rate `(rHat / r) - 1`.
  double get rateTrim =>
      _playbackRate > 0.0 ? (_rHat / _playbackRate) - 1.0 : 0.0;

  double get audioOffsetMs => _audioOffsetMs;
  double get lastPhaseErrorMs => _lastPhaseErrorMs;
  int get hardSyncCount => _hardSyncCount;
  int get hardwareSampleCount => _hardwareSampleCount;
  int get droppedStaleCount => _droppedStaleCount;

  /// Updates user-calibrated audio offset in milliseconds (`-200 .. +200`).
  ///
  /// Positive `audioOffsetMs` compensates for delayed audio output (e.g. +120 ms
  /// Bluetooth lag) via `t_vis = x_bgm - audioOffsetMs`.
  set audioOffsetMs(double value) {
    _audioOffsetMs = value.clamp(-200.0, 200.0);
  }

  double _nowMs() => _monotonicMicros() / 1000.0;

  void _clearEdgeWindow() {
    _edgeWindowCount = 0;
    _edgeWindowHead = 0;
    _hasLastRawPos = false;
    _consecutiveHardSyncEdges = 0;
    _consecutiveSpikeCount = 0;
    _isAudioStalled = false;
  }

  /// Starts or restarts playback synchronization from [startMs] at [playbackRate].
  ///
  /// Supports negative [startMs] (e.g. `-2500.0` ms) for pre-song lead-in.
  void start({double startMs = 0.0, double playbackRate = 1.0}) {
    final nowMs = _nowMs();
    _clockEpoch++;
    _clearEdgeWindow();

    _playbackRate = playbackRate.clamp(0.5, 1.5);
    _rHat = _playbackRate;
    _xHatMs = startMs;
    _xBgmMs = startMs;
    _lastEdgeObsMs = nowMs;
    _lastFrameMs = nowMs;
    _lastPhaseErrorMs = 0.0;
    _hasCrossedZero = startMs >= 0.0;
    _seekFenceUntilMs = -1.0;
    _rateSettleUntilMs = -1.0;
    _fastCaptureUntilMs = -1.0;
    _isRunning = true;

    if (startMs < 0.0) {
      _phase = AudioClockPhase.leadIn;
      _warmupUntilMs = -1.0;
    } else {
      _phase = AudioClockPhase.warmupLock;
      _warmupUntilMs = nowMs + config.warmupWindowMs;
    }
  }

  /// Freezes the clock at the current propagated BGM timestamp.
  void pause() {
    if (!_isRunning) return;
    _advanceOutputTo(_nowMs());
    _isRunning = false;
    _phase = AudioClockPhase.paused;
  }

  /// Resumes propagation seamlessly from the frozen timestamp, incrementing
  /// `clockEpoch` and clearing the median filter to guard against pause gaps.
  void resume() {
    if (_isRunning) return;
    final nowMs = _nowMs();
    _clockEpoch++;
    _clearEdgeWindow();

    _xHatMs = _xBgmMs;
    _rHat = _playbackRate;
    _lastEdgeObsMs = nowMs;
    _lastFrameMs = nowMs;
    _warmupUntilMs = nowMs + config.warmupWindowMs;
    _phase = AudioClockPhase.warmupLock;
    _isRunning = true;
  }

  /// Stops and resets the clock to 0 ms.
  void stop() {
    final nowMs = _nowMs();
    _clockEpoch++;
    _clearEdgeWindow();

    _isRunning = false;
    _phase = AudioClockPhase.stopped;
    _xHatMs = 0.0;
    _xBgmMs = 0.0;
    _rHat = _playbackRate;
    _lastEdgeObsMs = nowMs;
    _lastFrameMs = nowMs;
    _lastPhaseErrorMs = 0.0;
    _hasCrossedZero = true;
    _warmupUntilMs = -1.0;
    _seekFenceUntilMs = -1.0;
    _rateSettleUntilMs = -1.0;
    _fastCaptureUntilMs = -1.0;
  }

  /// Performs an atomic, glitch-free hard sync to [targetMs] (e.g. A-B loop jump).
  ///
  /// Increments [clockEpoch] and opens a 60 ms seek fence to drop stale async
  /// callbacks originating near the pre-seek position.
  void onSeek(double targetMs) {
    final nowMs = _nowMs();
    final clampedTarget = targetMs < 0.0 ? 0.0 : targetMs;
    _clockEpoch++;
    _clearEdgeWindow();

    _xHatMs = clampedTarget;
    _xBgmMs = clampedTarget;
    _rHat = _playbackRate;
    _lastEdgeObsMs = nowMs;
    _lastFrameMs = nowMs;
    _lastPhaseErrorMs = 0.0;
    _hasCrossedZero = true;

    _seekTargetMs = clampedTarget;
    _seekFenceUntilMs = nowMs + config.seekFenceWindowMs;
    _warmupUntilMs = nowMs + config.warmupWindowMs;
    _rateSettleUntilMs = -1.0;
    _fastCaptureUntilMs = -1.0;
    if (_isRunning) {
      _phase = AudioClockPhase.seekFence;
    }
  }

  /// Transitions playback rate (`0.5x ~ 1.5x`) with continuous phase anchoring
  /// (zero pixel jump), 40 ms DSP settle silence, and 300 ms fast capture.
  void onPlaybackRateChanged(double newRate) {
    final nowMs = _nowMs();
    if (_isRunning) {
      _advanceOutputTo(nowMs);
    } else {
      _lastFrameMs = nowMs;
    }

    final anchorMs = _xBgmMs;
    _clockEpoch++;
    _clearEdgeWindow();

    _playbackRate = newRate.clamp(0.5, 1.5);
    _rHat = _playbackRate;
    _xHatMs = anchorMs;
    _xBgmMs = anchorMs;
    _lastEdgeObsMs = nowMs;
    _lastFrameMs = nowMs;

    _rateSettleUntilMs = nowMs + config.rateSettleSilenceMs;
    _fastCaptureUntilMs =
        _rateSettleUntilMs + config.rateFastCaptureWindowMs;
    if (_isRunning) {
      _phase = AudioClockPhase.rateSettle;
    }
  }

  /// Feeds a hardware audio playback position sample (in ms) into the 2-stage PLL.
  ///
  /// Pass [epoch] (captured when the listener or playback session started) to
  /// drop callbacks from superseded seek/rate-change epochs immediately.
  void onHardwarePosition(double rawPosMs, {int? epoch}) {
    if (!_isRunning) {
      final clamped = rawPosMs < 0.0 ? 0.0 : rawPosMs;
      _xHatMs = clamped;
      _xBgmMs = clamped;
      return;
    }

    final nowMs = _nowMs();

    // 1. Epoch fencing (Section 4.2 rule 1).
    if (epoch != null && epoch != _clockEpoch) {
      _droppedStaleCount++;
      return;
    }

    // Ignore hardware samples during pre-song negative lead-in.
    if (_phase == AudioClockPhase.leadIn) {
      _advanceOutputTo(nowMs);
      if (_phase == AudioClockPhase.leadIn) {
        _droppedStaleCount++;
        return;
      }
    }

    // Seek fence: reject stale callbacks far from seekTarget within 60 ms.
    if (_seekFenceUntilMs > 0.0 && nowMs < _seekFenceUntilMs) {
      if ((rawPosMs - _seekTargetMs).abs() > config.seekFenceRejectDistanceMs) {
        _droppedStaleCount++;
        return;
      }
      // First callback near target clears the seek fence cleanly.
      _seekFenceUntilMs = -1.0;
    }

    // Rate-change 40 ms DSP group-delay silence window (Section 4.5 rule 2).
    if (_rateSettleUntilMs > 0.0 && nowMs < _rateSettleUntilMs) {
      _droppedStaleCount++;
      return;
    }

    // 2. Duplicate mixer-buffer step rejection / Edge-Only Trigger (Section 4.2 rule 2).
    if (_hasLastRawPos &&
        (rawPosMs - _lastRawPosMs).abs() < config.duplicateEdgeEpsilonMs) {
      if (nowMs - _lastEdgeObsMs > config.duplicateStallThresholdMs) {
        _isAudioStalled = true;
      }
      return;
    }
    _hasLastRawPos = true;
    _lastRawPosMs = rawPosMs;
    _isAudioStalled = false;

    // 3. Hardware pipeline output latency compensation (Section 4.2 rule 3).
    var pDacMs = rawPosMs - _playbackRate * config.hardwareLatencyMs;
    if (_hasCrossedZero && pDacMs < 0.0) {
      pDacMs = 0.0;
    }

    final dtMs = (nowMs - _lastEdgeObsMs).clamp(1.0, 100.0);
    final xPredMs = _xHatMs + _rHat * dtMs;
    final rawErrorMs = pDacMs - xPredMs;
    final inWarmup = _warmupUntilMs > 0.0 && nowMs <= _warmupUntilMs;

    _hardwareSampleCount++;

    // Fast-path check for genuine large discontinuity (> 45 ms):
    // 2 consecutive edges (or 1 during 250 ms warmup) confirm Hard Sync without
    // being delayed by the 5-point sliding median buffer.
    if (rawErrorMs.abs() > config.hardSyncThresholdMs) {
      _consecutiveHardSyncEdges++;
      _lastPhaseErrorMs = rawErrorMs;
      if (inWarmup ||
          _consecutiveHardSyncEdges >= config.hardSyncConfirmCount) {
        _executeHardSync(pDacMs, nowMs);
        return;
      }
      // First isolated >45ms glitch: fall through to Hampel/median filter
      // without poisoning the sliding window.
      if (_edgeWindowCount >= 3) {
        final med = _computeProjectedMedian(nowMs, pDacMs, includeCurrent: false);
        _updatePllFromFilteredObservation(med, nowMs, dtMs, inWarmup: false);
      }
      return;
    }
    _consecutiveHardSyncEdges = 0;

    // 4. 5-point rate-normalized sliding median + Hampel/MAD spike filter (Section 4.2 rule 4).
    final filteredPosMs = _pushAndFilterEdge(nowMs, pDacMs);

    // 5. Stage 2: Critically damped 2nd-order Type-II alpha-beta update.
    _updatePllFromFilteredObservation(
      filteredPosMs,
      nowMs,
      dtMs,
      inWarmup: inWarmup,
    );
  }

  /// Returns the raw slew-limited monotonic BGM clock `x_bgm` (ms) BEFORE
  /// `audioOffsetMs` subtraction.
  double getRawBgmClockMs() {
    if (_isRunning) {
      _advanceOutputTo(_nowMs());
    }
    return _xBgmMs;
  }

  /// Returns the visual synchronized song clock `t_vis = x_bgm - audioOffsetMs` (ms).
  ///
  /// Implements `ChuniAudioController.getSynchronizedClockMs()` with zero GC.
  double getSynchronizedClockMs() {
    return getRawBgmClockMs() - _audioOffsetMs;
  }

  /// Returns the judgement clock `t_judge = x_bgm - audioOffsetMs - judgeOffsetMs` (ms)
  /// per `specs/highway_3d_sync.md` Section 4.4.
  double getJudgeClockMs({double judgeOffsetMs = 0.0}) {
    return getRawBgmClockMs() - _audioOffsetMs - judgeOffsetMs;
  }

  /// Returns a diagnostic snapshot of the current PLL state.
  AudioClockPllDiagnostics snapshot() {
    final raw = getRawBgmClockMs();
    return AudioClockPllDiagnostics(
      phase: _phase,
      clockEpoch: _clockEpoch,
      estimatedMediaMs: _xHatMs,
      rawBgmClockMs: raw,
      synchronizedClockMs: raw - _audioOffsetMs,
      playbackRate: _playbackRate,
      estimatedRate: _rHat,
      rateTrim: rateTrim,
      audioOffsetMs: _audioOffsetMs,
      lastPhaseErrorMs: _lastPhaseErrorMs,
      hardSyncCount: _hardSyncCount,
      hardwareSampleCount: _hardwareSampleCount,
      droppedStaleCount: _droppedStaleCount,
      isRunning: _isRunning,
      isAudioStalled: _isAudioStalled,
    );
  }

  void _executeHardSync(double targetMs, double nowMs) {
    final clamped = (_hasCrossedZero && targetMs < 0.0) ? 0.0 : targetMs;
    _clearEdgeWindow();
    _hasLastRawPos = true;
    _xHatMs = clamped;
    _xBgmMs = clamped;
    _rHat = _playbackRate;
    _lastEdgeObsMs = nowMs;
    _lastFrameMs = nowMs;
    _hardSyncCount++;
    _pushEdgeOnly(nowMs, clamped);
    _updatePhaseState(nowMs);
  }

  void _pushEdgeOnly(double nowMs, double pDacMs) {
    final cap = config.medianWindowSize.clamp(1, _maxWindowCap);
    _edgeTimesMs[_edgeWindowHead] = nowMs;
    _edgePositionsMs[_edgeWindowHead] = pDacMs;
    _edgeWindowHead = (_edgeWindowHead + 1) % cap;
    if (_edgeWindowCount < cap) {
      _edgeWindowCount++;
    }
  }

  double _pushAndFilterEdge(double nowMs, double pDacMs) {
    if (_edgeWindowCount < 2) {
      _pushEdgeOnly(nowMs, pDacMs);
      return pDacMs;
    }

    // Evaluate candidate against existing projected window for Hampel/MAD spike check.
    final cap = config.medianWindowSize.clamp(1, _maxWindowCap);
    final countWithCurrent = math.min(_edgeWindowCount + 1, cap);
    final existingCount =
        _edgeWindowCount == cap ? cap - 1 : _edgeWindowCount;

    // Project the most recent `existingCount` stored edges to `nowMs`.
    var n = 0;
    for (var i = 0; i < existingCount; i++) {
      final idx = (_edgeWindowHead - 1 - i + cap * 2) % cap;
      _scratchProj[n++] =
          _edgePositionsMs[idx] + _playbackRate * (nowMs - _edgeTimesMs[idx]);
    }
    _scratchProj[n++] = pDacMs;

    final med = _medianInPlace(_scratchProj, countWithCurrent);
    for (var i = 0; i < countWithCurrent; i++) {
      _scratchAbsDev[i] = (_scratchProj[i] - med).abs();
    }
    final mad = _medianInPlace(_scratchAbsDev, countWithCurrent);
    final spikeLimit = math.max(
      config.hampelMinThresholdMs,
      config.hampelMadMultiplier * mad,
    );

    if ((pDacMs - med).abs() > spikeLimit && _consecutiveSpikeCount < 3) {
      _consecutiveSpikeCount++;
      // Reject isolated OS/GC jitter spike without corrupting ring buffer.
      return med;
    }

    _consecutiveSpikeCount = 0;
    _pushEdgeOnly(nowMs, pDacMs);
    return med;
  }

  double _computeProjectedMedian(
    double nowMs,
    double currentPosMs, {
    required bool includeCurrent,
  }) {
    final cap = config.medianWindowSize.clamp(1, _maxWindowCap);
    var n = 0;
    for (var i = 0; i < _edgeWindowCount; i++) {
      final idx = (_edgeWindowHead - 1 - i + cap * 2) % cap;
      _scratchProj[n++] =
          _edgePositionsMs[idx] + _playbackRate * (nowMs - _edgeTimesMs[idx]);
    }
    if (includeCurrent && n < _maxWindowCap) {
      _scratchProj[n++] = currentPosMs;
    }
    if (n == 0) return currentPosMs;
    return _medianInPlace(_scratchProj, n);
  }

  void _updatePllFromFilteredObservation(
    double pTildeMs,
    double nowMs,
    double dtMs, {
    required bool inWarmup,
  }) {
    final xPredMs = _xHatMs + _rHat * dtMs;
    final errorMs = pTildeMs - xPredMs;
    _lastPhaseErrorMs = errorMs;

    if (errorMs.abs() > config.hardSyncThresholdMs) {
      _executeHardSync(pTildeMs, nowMs);
      return;
    }

    final inFastCapture =
        _fastCaptureUntilMs > 0.0 && nowMs <= _fastCaptureUntilMs;
    final alpha =
        inFastCapture ? config.fastCaptureAlpha : config.alphaForDtMs(dtMs);
    final beta = config.betaForDtMs(dtMs);

    if (errorMs.abs() <= config.microDeadbandMs) {
      // Micro-deadband: half proportional nudge, freeze frequency integrator.
      _xHatMs = xPredMs + 0.5 * alpha * errorMs;
    } else {
      // Critically damped Type-II alpha-beta tracking.
      _xHatMs = xPredMs + alpha * errorMs;
      final minRate = _playbackRate * (1.0 - config.maxRateTrimFraction);
      final maxRate = _playbackRate * (1.0 + config.maxRateTrimFraction);
      _rHat = (_rHat + beta * errorMs).clamp(minRate, maxRate);
    }

    if (_hasCrossedZero && _xHatMs < 0.0) {
      _xHatMs = 0.0;
    }

    _lastEdgeObsMs = nowMs;
    _updatePhaseState(nowMs);
  }

  void _advanceOutputTo(double nowMs) {
    final rawDtMs = nowMs - _lastFrameMs;
    if (rawDtMs <= 0.0) return;

    // Lead-in pure monotonic countdown (Section 4.5 rule 1).
    if (_phase == AudioClockPhase.leadIn) {
      final nextMs = _xBgmMs + _playbackRate * rawDtMs;
      _xBgmMs = nextMs;
      _xHatMs = nextMs;
      _lastFrameMs = nowMs;
      _lastEdgeObsMs = nowMs;
      if (_xBgmMs >= 0.0) {
        _hasCrossedZero = true;
        _phase = AudioClockPhase.warmupLock;
        _warmupUntilMs = nowMs + config.warmupWindowMs;
      }
      return;
    }

    // Audio underrun stall freezes extrapolation until fresh hardware edge arrives.
    if (_isAudioStalled) {
      _lastFrameMs = nowMs;
      return;
    }

    // Subdivide coarse wall steps (> 33.34 ms) into 120fps-safe substeps so
    // slew dynamics remain exact in both 120fps VSync loops and coarse unit tests.
    var remainingMs = rawDtMs;
    var cursorMs = _lastFrameMs;
    while (remainingMs > 1e-6) {
      final stepMs = remainingMs > 33.34 ? 16.6667 : remainingMs;

      // Evaluate x_pll and x_bgm at the same timestamp `cursorMs` (t_{n-1})
      // so zero-error tracking yields v_out == r_hat with zero steady-state bias.
      // Do NOT clamp negative (cursorMs - _lastEdgeObsMs), because an audio
      // callback at nowMs > cursorMs anchors the PLL line at nowMs while the
      // frame integrator is still stepping from _lastFrameMs up to nowMs.
      final dtSinceEdgeStart = cursorMs - _lastEdgeObsMs;
      final xPllStartMs = _xHatMs + _rHat * dtSinceEdgeStart;
      final gapMs = xPllStartMs - _xBgmMs;

      cursorMs += stepMs;
      remainingMs -= stepMs;

      if (gapMs.abs() > config.hardSyncThresholdMs) {
        // Large discontinuity hard sync to end-of-step PLL reference.
        final dtSinceEdgeEnd = cursorMs - _lastEdgeObsMs;
        _xBgmMs = _xHatMs + _rHat * dtSinceEdgeEnd;
      } else {
        // Section 4.3(2): slew-limited strictly monotonic visual integrator.
        final minV = _playbackRate * config.minSlewRateFactor;
        final maxV = _playbackRate * config.maxSlewRateFactor;
        final vOut = (_rHat + config.slewGainPerMs * gapMs).clamp(minV, maxV);
        _xBgmMs += vOut * stepMs;
      }
    }

    if (_hasCrossedZero && _xBgmMs < 0.0) {
      _xBgmMs = 0.0;
    }
    _lastFrameMs = nowMs;
    _updatePhaseState(nowMs);
  }

  void _updatePhaseState(double nowMs) {
    if (!_isRunning) return;
    if (_phase == AudioClockPhase.leadIn) return;
    if (_seekFenceUntilMs > 0.0 && nowMs < _seekFenceUntilMs) {
      _phase = AudioClockPhase.seekFence;
    } else if (_rateSettleUntilMs > 0.0 && nowMs < _rateSettleUntilMs) {
      _phase = AudioClockPhase.rateSettle;
    } else if (_warmupUntilMs > 0.0 && nowMs < _warmupUntilMs) {
      _phase = AudioClockPhase.warmupLock;
    } else {
      _phase = AudioClockPhase.tracking;
    }
  }

  /// Zero-allocation insertion sort median over `buf[0..length-1]`.
  static double _medianInPlace(List<double> buf, int length) {
    for (var i = 1; i < length; i++) {
      final key = buf[i];
      var j = i - 1;
      while (j >= 0 && buf[j] > key) {
        buf[j + 1] = buf[j];
        j--;
      }
      buf[j + 1] = key;
    }
    final mid = length ~/ 2;
    if (length.isOdd) {
      return buf[mid];
    }
    return 0.5 * (buf[mid - 1] + buf[mid]);
  }
}
