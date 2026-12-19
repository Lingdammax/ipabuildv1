import 'package:flutter/foundation.dart';

/// Read-only per-song frame timing & PLL clock stutter summary (OPT-8 / AND-7).
///
/// Constructed lazily on song end / pause / diagnostic inspection so the 120Hz
/// gameplay loop performs **zero** heap allocations while recording frames.
class GameplayPerfSummary {
  const GameplayPerfSummary({
    required this.songTitle,
    required this.musicId,
    required this.diffIdx,
    required this.audioRouteHint,
    required this.totalFrames,
    required this.framesOver12p5Ms,
    required this.framesOver20Ms,
    required this.hardSyncCountDelta,
    required this.audioStallCount,
    required this.audioStalledFrames,
    required this.maxFrameDtMs,
    required this.avgFrameDtMs,
    required this.lastSongTimeSec,
    required this.isActive,
    required this.recordedAtEpochMs,
    this.over12p5MsTimestampsSec = const <double>[],
    this.over20MsTimestampsSec = const <double>[],
    this.audioStallTimestampsSec = const <double>[],
    this.hardSyncTimestampsSec = const <double>[],
  });

  final String songTitle;
  final int musicId;
  final int diffIdx;

  /// Best-effort audio output route hint (e.g. `speaker/default`, `bluetooth (est)`,
  /// `ios-native-mixer`, `android-native-mixer`, `headless`).
  final String audioRouteHint;

  /// Total measured frames (excluding the initial anchor frame after start/resume).
  final int totalFrames;

  /// Count of frames with `frameDtMs > 12.5ms` (missed 120Hz budget; includes `> 20.0ms`).
  final int framesOver12p5Ms;

  /// Count of frames with `frameDtMs > 20.0ms` (visible severe stutter).
  final int framesOver20Ms;

  /// Increment in `AudioClockPll.hardSyncCount` observed during this song.
  final int hardSyncCountDelta;

  /// Count of rising-edge transitions into `AudioClockPll.isAudioStalled == true`.
  final int audioStallCount;

  /// Total frames observed while `AudioClockPll.isAudioStalled == true`.
  final int audioStalledFrames;

  /// Maximum single-frame wall delta in milliseconds.
  final double maxFrameDtMs;

  /// Average frame wall delta in milliseconds across [totalFrames].
  final double avgFrameDtMs;

  /// Latest visual song position in seconds reached during recording.
  final double lastSongTimeSec;

  /// `true` if captured while the song is still running.
  final bool isActive;

  /// Wall-clock epoch milliseconds when this summary snapshot was captured.
  final int recordedAtEpochMs;

  /// Chronological song-time timestamps (seconds) of the most recent
  /// `frameDtMs > 12.5ms` events (up to [GameplayPerfTelemetry.ringCapacity]).
  final List<double> over12p5MsTimestampsSec;

  /// Chronological song-time timestamps (seconds) of the most recent
  /// `frameDtMs > 20.0ms` events (up to [GameplayPerfTelemetry.ringCapacity]).
  final List<double> over20MsTimestampsSec;

  /// Chronological song-time timestamps (seconds) of the most recent
  /// `isAudioStalled` trigger edges (up to [GameplayPerfTelemetry.ringCapacity]).
  final List<double> audioStallTimestampsSec;

  /// Chronological song-time timestamps (seconds) of the most recent
  /// `clockPll.hardSyncCount` increments (up to [GameplayPerfTelemetry.ringCapacity]).
  final List<double> hardSyncTimestampsSec;

  /// Percentage of measured frames exceeding `12.5ms`.
  double get drop12p5RatePercent =>
      totalFrames > 0 ? (framesOver12p5Ms * 100.0) / totalFrames : 0.0;

  /// Percentage of measured frames exceeding `20.0ms`.
  double get stutter20RatePercent =>
      totalFrames > 0 ? (framesOver20Ms * 100.0) / totalFrames : 0.0;
}

/// Zero-allocation per-song frame timing & PLL clock stutter recorder (OPT-8 / AND-7).
///
/// Strictly read-only diagnostic instrumentation: NEVER mutates `AudioClockPll`,
/// Timing A/B offsets, input sampling, or judgement state.
///
/// Pre-allocates fixed [Float64List] ring buffers so [recordFrame] executes
/// with **0 heap allocations** at 120Hz.
class GameplayPerfTelemetry {
  GameplayPerfTelemetry._();

  /// Shared singleton instance populated by `GameplayScreen` and read by
  /// `ArcadeTestMenuScreen` (via [lastSummary]).
  static final GameplayPerfTelemetry instance = GameplayPerfTelemetry._();

  /// Fixed ring buffer capacity per event category.
  static const int ringCapacity = 32;

  /// 120Hz dropped-frame threshold (`1.5 * 8.333ms`).
  static const double dropThresholdMs = 12.5;

  /// Severe visible stutter threshold.
  static const double severeThresholdMs = 20.0;

  static GameplayPerfSummary? _lastCompletedSummary;

  /// Read-only summary of the latest completed or currently active gameplay run.
  ///
  /// Returns `null` if no song has started yet in this app session.
  static GameplayPerfSummary? get lastSummary {
    final active = instance;
    if (active._hasSession && active._isActive) {
      return active.buildSummarySnapshot();
    }
    return _lastCompletedSummary;
  }

  /// Clears stored telemetry state (intended for unit tests).
  @visibleForTesting
  static void resetForTest() {
    instance._clearAll();
    _lastCompletedSummary = null;
  }

  /// Derives a lightweight, zero-I/O audio route hint for diagnostic attribution.
  static String inferAudioRouteHint({
    required bool hardwareAudioAvailable,
    required bool isUsingIosNativeSfx,
    required double audioOffsetMs,
    TargetPlatform? platform,
  }) {
    if (!hardwareAudioAvailable) {
      return 'headless / no-hw-audio';
    }
    final target = platform ?? defaultTargetPlatform;
    final platformTag = kIsWeb
        ? 'web'
        : switch (target) {
            TargetPlatform.iOS =>
              isUsingIosNativeSfx ? 'iOS AVAudioEngine' : 'iOS AVPlayer',
            TargetPlatform.android => 'Android Audio',
            TargetPlatform.windows => 'Windows Audio',
            TargetPlatform.macOS => 'macOS Audio',
            TargetPlatform.linux => 'Linux Audio',
            TargetPlatform.fuchsia => 'Fuchsia Audio',
          };
    if (audioOffsetMs >= 80.0) {
      return '$platformTag (BT/high-latency est.)';
    }
    return '$platformTag (speaker/wired default)';
  }

  // Pre-allocated fixed-capacity ring buffers (zero allocation in recordFrame).
  final Float64List _over12p5Timestamps = Float64List(ringCapacity);
  int _over12p5Head = 0;
  int _over12p5Stored = 0;

  final Float64List _over20Timestamps = Float64List(ringCapacity);
  int _over20Head = 0;
  int _over20Stored = 0;

  final Float64List _audioStallTimestamps = Float64List(ringCapacity);
  int _audioStallHead = 0;
  int _audioStallStored = 0;

  final Float64List _hardSyncTimestamps = Float64List(ringCapacity);
  int _hardSyncHead = 0;
  int _hardSyncStored = 0;

  bool _hasSession = false;
  bool _isActive = false;
  String _songTitle = '';
  int _musicId = 0;
  int _diffIdx = 0;
  String _audioRouteHint = 'unknown';

  int _totalFrames = 0;
  int _framesOver12p5Ms = 0;
  int _framesOver20Ms = 0;
  int _hardSyncDelta = 0;
  int _lastHardSyncCount = 0;
  int _audioStallCount = 0;
  int _audioStalledFrames = 0;
  bool _wasAudioStalled = false;

  double _maxFrameDtMs = 0.0;
  double _sumFrameDtMs = 0.0;
  double _lastElapsedMs = -1.0;
  double _lastSongTimeSec = 0.0;

  void _clearAll() {
    _hasSession = false;
    _isActive = false;
    _songTitle = '';
    _musicId = 0;
    _diffIdx = 0;
    _audioRouteHint = 'unknown';
    _totalFrames = 0;
    _framesOver12p5Ms = 0;
    _framesOver20Ms = 0;
    _hardSyncDelta = 0;
    _lastHardSyncCount = 0;
    _audioStallCount = 0;
    _audioStalledFrames = 0;
    _wasAudioStalled = false;
    _maxFrameDtMs = 0.0;
    _sumFrameDtMs = 0.0;
    _lastElapsedMs = -1.0;
    _lastSongTimeSec = 0.0;
    _over12p5Head = 0;
    _over12p5Stored = 0;
    _over20Head = 0;
    _over20Stored = 0;
    _audioStallHead = 0;
    _audioStallStored = 0;
    _hardSyncHead = 0;
    _hardSyncStored = 0;
  }

  /// Starts a fresh per-song telemetry session (call right before starting Ticker).
  void beginSong({
    required String songTitle,
    required int musicId,
    required int diffIdx,
    required int initialHardSyncCount,
    required String audioRouteHint,
  }) {
    _clearAll();
    _hasSession = true;
    _isActive = true;
    _songTitle = songTitle;
    _musicId = musicId;
    _diffIdx = diffIdx;
    _audioRouteHint = audioRouteHint;
    _lastHardSyncCount = initialHardSyncCount;
  }

  /// Resets the frame-delta anchor across pause/resume/seek discontinuities so
  /// paused wall-clock gaps are never misattributed as frame stutters.
  void resetFrameDeltaAnchor({bool publishSnapshot = false}) {
    _lastElapsedMs = -1.0;
    _wasAudioStalled = false;
    if (publishSnapshot && _hasSession) {
      _lastCompletedSummary = buildSummarySnapshot();
    }
  }

  /// Records a single 120Hz frame tick with **zero heap allocations**.
  ///
  /// - [elapsedMs]: monotonic Ticker elapsed milliseconds (`elapsed.inMicroseconds / 1000.0`).
  /// - [songTimeMs]: current visual song position in milliseconds.
  /// - [currentHardSyncCount]: read-only `audioEngine.clockPll.hardSyncCount`.
  /// - [isAudioStalled]: read-only `audioEngine.clockPll.isAudioStalled`.
  void recordFrame({
    required double elapsedMs,
    required double songTimeMs,
    required int currentHardSyncCount,
    required bool isAudioStalled,
  }) {
    if (!_isActive) return;

    final songSec = songTimeMs * 0.001;
    _lastSongTimeSec = songSec;

    if (_lastElapsedMs >= 0.0 && elapsedMs >= _lastElapsedMs) {
      final dtMs = elapsedMs - _lastElapsedMs;
      _totalFrames++;
      _sumFrameDtMs += dtMs;
      if (dtMs > _maxFrameDtMs) {
        _maxFrameDtMs = dtMs;
      }
      if (dtMs > dropThresholdMs) {
        _framesOver12p5Ms++;
        _over12p5Timestamps[_over12p5Head] = songSec;
        _over12p5Head = (_over12p5Head + 1) % ringCapacity;
        if (_over12p5Stored < ringCapacity) {
          _over12p5Stored++;
        }
      }
      if (dtMs > severeThresholdMs) {
        _framesOver20Ms++;
        _over20Timestamps[_over20Head] = songSec;
        _over20Head = (_over20Head + 1) % ringCapacity;
        if (_over20Stored < ringCapacity) {
          _over20Stored++;
        }
      }
    }
    _lastElapsedMs = elapsedMs;

    if (currentHardSyncCount > _lastHardSyncCount) {
      final delta = currentHardSyncCount - _lastHardSyncCount;
      _hardSyncDelta += delta;
      _hardSyncTimestamps[_hardSyncHead] = songSec;
      _hardSyncHead = (_hardSyncHead + 1) % ringCapacity;
      if (_hardSyncStored < ringCapacity) {
        _hardSyncStored++;
      }
    }
    _lastHardSyncCount = currentHardSyncCount;

    if (isAudioStalled) {
      _audioStalledFrames++;
      if (!_wasAudioStalled) {
        _audioStallCount++;
        _audioStallTimestamps[_audioStallHead] = songSec;
        _audioStallHead = (_audioStallHead + 1) % ringCapacity;
        if (_audioStallStored < ringCapacity) {
          _audioStallStored++;
        }
      }
    }
    _wasAudioStalled = isAudioStalled;
  }

  /// Finalizes the active song session and publishes its immutable summary to
  /// [lastSummary]. Safe to call multiple times (idempotent after end).
  GameplayPerfSummary? endSong() {
    if (!_hasSession) return _lastCompletedSummary;
    _isActive = false;
    _lastElapsedMs = -1.0;
    final summary = buildSummarySnapshot();
    _lastCompletedSummary = summary;
    return summary;
  }

  /// Materializes an immutable [GameplayPerfSummary] from the pre-allocated
  /// counters and ring buffers (only called outside the 120Hz hot loop).
  GameplayPerfSummary buildSummarySnapshot() {
    final avgDt = _totalFrames > 0 ? (_sumFrameDtMs / _totalFrames) : 0.0;
    return GameplayPerfSummary(
      songTitle: _songTitle,
      musicId: _musicId,
      diffIdx: _diffIdx,
      audioRouteHint: _audioRouteHint,
      totalFrames: _totalFrames,
      framesOver12p5Ms: _framesOver12p5Ms,
      framesOver20Ms: _framesOver20Ms,
      hardSyncCountDelta: _hardSyncDelta,
      audioStallCount: _audioStallCount,
      audioStalledFrames: _audioStalledFrames,
      maxFrameDtMs: _maxFrameDtMs,
      avgFrameDtMs: avgDt,
      lastSongTimeSec: _lastSongTimeSec,
      isActive: _isActive,
      recordedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
      over12p5MsTimestampsSec: _extractChronological(
        _over12p5Timestamps,
        _over12p5Head,
        _over12p5Stored,
      ),
      over20MsTimestampsSec: _extractChronological(
        _over20Timestamps,
        _over20Head,
        _over20Stored,
      ),
      audioStallTimestampsSec: _extractChronological(
        _audioStallTimestamps,
        _audioStallHead,
        _audioStallStored,
      ),
      hardSyncTimestampsSec: _extractChronological(
        _hardSyncTimestamps,
        _hardSyncHead,
        _hardSyncStored,
      ),
    );
  }

  static List<double> _extractChronological(
    Float64List ring,
    int head,
    int stored,
  ) {
    if (stored <= 0) return const <double>[];
    final out = List<double>.filled(stored, 0.0, growable: false);
    final start = stored < ringCapacity ? 0 : head;
    for (int i = 0; i < stored; i++) {
      out[i] = ring[(start + i) % ringCapacity];
    }
    return List<double>.unmodifiable(out);
  }
}
