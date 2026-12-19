import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core_types/core_types.dart';

/// Keyboard mapping mode for desktop (Windows/macOS/Linux) play & debugging.
enum KeyboardLayoutMode {
  /// `A S D F G H J K` maps to upper row (8 pairs covering all 16 lanes),
  /// `Z X C V B N M ,` maps to lower row (same 8 pairs covering all 16 lanes).
  /// Allows comfortable 8-finger play or alternating upper/lower jacks.
  pairedRows,

  /// `Z A X S C D V F B G N H M J , K` maps 1-to-1 to individual lanes 0..15.
  interleaved16,
}

/// Configuration for the 32-cell (16 lanes x 2 rows) multi-touch Ground Slider.
///
/// Defaults to **Arcade Zero-Hysteresis Pure Mode** aligned with `chusanApp.exe`
/// `TouchSliderIF` (`0x00a976c0`) + `InputManager` (`0x00c521c0`):
/// - `hysteresisMargin = 0.0`
/// - `airLockHysteresisMargin = 0.0`
/// - `rowHysteresisMargin = 0.0`
/// - `releaseGraceMs = 0.0`
/// - `enableChordFootprint = false` (no fat-finger adjacent-lane inflation)
/// - `enableSupercoverSweep = false` (no 2D Supercover synthetic Tap rising edges)
class GroundSliderConfig {
  const GroundSliderConfig({
    this.hysteresisMargin = 0.0,
    this.airLockHysteresisMargin = 0.0,
    this.airLockDurationMs = 85.0,
    this.rowHysteresisMargin = 0.0,
    this.releaseGraceMs = 0.0,
    this.sweepGraceMs = 0.0,
    this.afterglowDecayPerSecond = 900.0,
    this.topEdgeSwipeClampTolerance = 2.5,
    this.chordFootprintThresholdLaneUnits = 0.62,
    this.keyboardLayout = KeyboardLayoutMode.pairedRows,
    this.enableChordFootprint = false,
    this.enableSupercoverSweep = false,
  });

  /// Authentic `chusanApp.exe` zero-hysteresis binary 32-cell preset (default).
  static const GroundSliderConfig arcadePure = GroundSliderConfig();

  /// Horizontal boundary hysteresis in lane units (`h_x`, arcade default `0.0`).
  final double hysteresisMargin;

  /// Optional widened horizontal exit hysteresis (`h_{x,airLock}`, arcade default `0.0`)
  /// during upward virtual Air flicks.
  final double airLockHysteresisMargin;

  /// Duration (ms) for which [airLockHysteresisMargin] stays active when enabled.
  final double airLockDurationMs;

  /// Vertical boundary hysteresis between row 0 (upper) and row 1 (lower)
  /// in normalized row units (`h_y`, arcade default `0.0`).
  final double rowHysteresisMargin;

  /// Optional release grace window (`tau_grace`, arcade default `0.0` for zero
  /// sticky-release jack swallowing).
  final double releaseGraceMs;

  /// Deprecated legacy latch duration retained for config API compatibility.
  final double sweepGraceMs;

  /// Afterglow luminance decay speed in intensity units per second (`0..255`).
  final double afterglowDecayPerSecond;

  /// Normalized height above the slider top edge (`normY < 0`, default `2.5`)
  /// within which a slider-origin pointer keeps its ground Y clamped at row 0
  /// so upward Air-Hold gestures NEVER drop ground Holds.
  final double topEdgeSwipeClampTolerance;

  /// Contact ellipse major radius threshold (in lane-width units, default `0.62`)
  /// used only when [enableChordFootprint] is explicitly `true`.
  final double chordFootprintThresholdLaneUnits;

  /// Desktop keyboard mapping layout.
  final KeyboardLayoutMode keyboardLayout;

  /// Enables fat-finger / adjacent-chord lane expansion (`false` in arcade pure mode).
  final bool enableChordFootprint;

  /// Enables 2D Slab-Intersection Supercover intermediate sweep synthesis
  /// (`false` in arcade pure mode: forbidden from synthesizing fake Tap edges).
  final bool enableSupercoverSweep;

  GroundSliderConfig copyWith({
    double? hysteresisMargin,
    double? airLockHysteresisMargin,
    double? airLockDurationMs,
    double? rowHysteresisMargin,
    double? releaseGraceMs,
    double? sweepGraceMs,
    double? afterglowDecayPerSecond,
    double? topEdgeSwipeClampTolerance,
    double? chordFootprintThresholdLaneUnits,
    KeyboardLayoutMode? keyboardLayout,
    bool? enableChordFootprint,
    bool? enableSupercoverSweep,
  }) =>
      GroundSliderConfig(
        hysteresisMargin: (hysteresisMargin ?? this.hysteresisMargin).clamp(0.0, 0.45),
        airLockHysteresisMargin:
            (airLockHysteresisMargin ?? this.airLockHysteresisMargin).clamp(0.0, 0.75),
        airLockDurationMs: (airLockDurationMs ?? this.airLockDurationMs).clamp(0.0, 200.0),
        rowHysteresisMargin:
            (rowHysteresisMargin ?? this.rowHysteresisMargin).clamp(0.0, 0.4),
        releaseGraceMs: (releaseGraceMs ?? this.releaseGraceMs).clamp(0.0, 8.0),
        sweepGraceMs: (sweepGraceMs ?? this.sweepGraceMs).clamp(0.0, 16.0),
        afterglowDecayPerSecond:
            (afterglowDecayPerSecond ?? this.afterglowDecayPerSecond).clamp(50.0, 4000.0),
        topEdgeSwipeClampTolerance:
            (topEdgeSwipeClampTolerance ?? this.topEdgeSwipeClampTolerance).clamp(0.0, 5.0),
        chordFootprintThresholdLaneUnits: (chordFootprintThresholdLaneUnits ??
                this.chordFootprintThresholdLaneUnits)
            .clamp(0.35, 1.5),
        keyboardLayout: keyboardLayout ?? this.keyboardLayout,
        enableChordFootprint: enableChordFootprint ?? this.enableChordFootprint,
        enableSupercoverSweep: enableSupercoverSweep ?? this.enableSupercoverSweep,
      );
}

/// Consumed intra-frame 120Hz half-frame + current 32-cell slider mask pair
/// produced by [GroundSliderEngine.consumeSubstepState].
class SliderSubstepState {
  const SliderSubstepState({
    required this.midSliderMask32,
    required this.curSliderMask32,
    required this.hasIntraFrameTransient,
  });

  /// Half-frame substep (`nowMs - 8.333333ms`) 32-cell mask preserving fast
  /// intra-frame tap-lift (`0->1->0`), jack release-repress (`1->0->1`), and
  /// physically visited cross-cell snapshots.
  final int midSliderMask32;

  /// Current live 32-cell mask at `nowMs`.
  final int curSliderMask32;

  /// `true` when an intra-frame transient edge (`0->1->0` or `1->0->1`) would
  /// otherwise be swallowed by single-sample rendering.
  final bool hasIntraFrameTransient;
}

/// Snapshot of a single tracked touch pointer on the Ground Slider.
class SliderPointerTrack {
  SliderPointerTrack({
    required this.pointerId,
    required this.normX,
    required this.normY,
    required this.lane,
    required this.row,
    required this.downTimeMs,
    required this.lastMoveTimeMs,
    this.pressure = 1.0,
    int? occupiedMask,
  })  : prevNormX = normX,
        prevNormY = normY,
        downNormX = normX,
        downNormY = normY,
        occupiedMask = occupiedMask ?? (1 << (lane * 2 + row));

  final int pointerId;
  final double downNormX;
  final double downNormY;
  final double downTimeMs;

  double normX;
  double normY;
  double prevNormX;
  double prevNormY;
  int lane;
  int row;
  double lastMoveTimeMs;
  double pressure;

  /// Timestamp (ms) until which horizontal exit hysteresis is widened to
  /// `airLockHysteresisMargin` (0.50 lane widths) during vertical Air flicks.
  double airLockUntilMs = 0.0;

  /// 32-bit cell mask currently held by this pointer (primary + hysteresis + chord).
  int occupiedMask;

  int get cellIndex => lane * 2 + row;
}

/// 32-cell (16 lanes x 2 rows) multi-touch Ground Slider state machine.
///
/// Canonical LTR Column-Major bit layout (`sliderMask32`, bits 0..31):
/// - `lane` in `0..15` (left to right)
/// - `row` in `0..1` (`0` = upper half, `1` = lower half)
/// - `cellIndex = 2 * lane + row`
/// - lane `c` is active iff `((sliderMask32 >> (2 * c)) & 0x3) != 0`.
class GroundSliderEngine extends ChangeNotifier {
  GroundSliderEngine({
    GroundSliderConfig config = const GroundSliderConfig(),
    double Function()? clockMsProvider,
  })  : _sliderConfig = config,
        _clockMsProvider = clockMsProvider ?? _defaultClockMs;

  static const int laneCount = 16;
  static const int rowCount = 2;
  static const int cellCount = laneCount * rowCount; // 32

  static final Stopwatch _sharedStopwatch = Stopwatch()..start();
  static double _defaultClockMs() => _sharedStopwatch.elapsedMicroseconds / 1000.0;

  final double Function() _clockMsProvider;
  GroundSliderConfig _sliderConfig;

  final Map<int, SliderPointerTrack> _pointers = <int, SliderPointerTrack>{};
  final Set<LogicalKeyboardKey> _pressedKeys = <LogicalKeyboardKey>{};

  // Pre-allocated zero-GC per-cell state arrays.
  final Float64List _cellGraceUntilMs = Float64List(cellCount);
  final Float64List _cellIntensitiesFloat = Float64List(cellCount);
  final List<int> _cellIntensitiesInt = List<int>.filled(cellCount, 0);
  late final UnmodifiableListView<int> _cellIntensitiesView =
      UnmodifiableListView<int>(_cellIntensitiesInt);

  /// When `true`, skips `notifyListeners()` during high-rate pointer/mask
  /// updates (`_recomputeMasks`) because an external VSync driver (such as
  /// `GameplayScreen`'s frame notifier) handles visual repaints at most once
  /// per VSync frame. Mask calculation, `cellIntensities`, and
  /// `_recordIntraFrameSnapshot` ALWAYS run at 0 latency regardless.
  bool _suppressHighRateNotifications = false;

  // Zero-GC intra-frame discrete touch snapshot history for 120Hz dual-substep
  // capture (prevents 0->1->0 fast tap/lift or 1->0->1 jack swallowing at 60Hz).
  static const int _maxFrameEventCap = 64;
  final Float64List _frameEventTimesMs = Float64List(_maxFrameEventCap);
  final Uint32List _frameEventMasks32 = Uint32List(_maxFrameEventCap);
  int _frameEventCount = 0;
  int _lastEmittedMask32 = 0;
  int _intraFramePressedMask32 = 0;
  int _intraFrameReleasedMask32 = 0;

  int _externalHidMask32 = 0;
  int _externalWirelessMask32 = 0;
  int _transientSweepMask32 = 0;
  double _transientSweepTimestampMs = -1e9;
  int _lastTouchMask32 = 0;
  int _lastCombinedMask32 = 0;
  double _lastTickMs = -1.0;

  /// Optional per-cell 32x3 RGB intensities received from wireless host or effects.
  final Uint8List _externalLedRgb96 = Uint8List(cellCount * 3);
  bool _hasExternalLedRgb = false;

  GroundSliderConfig get config => _sliderConfig;

  set config(GroundSliderConfig value) {
    _sliderConfig = value;
    notifyListeners();
  }

  /// Whether high-frequency pointer/mask `notifyListeners()` calls are
  /// suppressed in favor of an external VSync repaint driver (default `false`).
  bool get suppressHighRateNotifications => _suppressHighRateNotifications;

  set suppressHighRateNotifications(bool value) {
    if (_suppressHighRateNotifications == value) return;
    _suppressHighRateNotifications = value;
    if (!value) {
      notifyListeners();
    }
  }

  /// Currently tracked touch pointers (10+ fingers supported simultaneously).
  Iterable<SliderPointerTrack> get activePointers => _pointers.values;

  int get activePointerCount => _pointers.length;

  /// External 32x3 RGB buffer (read-only view).
  Uint8List get externalLedRgb96 => _externalLedRgb96;

  bool get hasExternalLedRgb => _hasExternalLedRgb;

  /// Helper to convert `(lane, row)` into canonical LTR bit index `0..31`.
  static int cellIndexOf(int lane, int row) {
    final clampedLane = lane.clamp(0, laneCount - 1);
    final clampedRow = row.clamp(0, rowCount - 1);
    return clampedLane * rowCount + clampedRow;
  }

  /// Helper to convert canonical LTR bit index `0..31` into lane `0..15`.
  static int laneOfCell(int cellIndex) => (cellIndex >> 1).clamp(0, laneCount - 1);

  /// Helper to convert canonical LTR bit index `0..31` into row `0..1`.
  static int rowOfCell(int cellIndex) => cellIndex & 1;

  /// O(1) self-inverse involution `pi_rtl` between canonical LTR cell index
  /// (`0..31`) and arcade/Brokenithm right-to-left (RTL) cell index (`0..31`).
  static int rtlInvolutionCell(int cellIndex) {
    final k = cellIndex & 31;
    return (30 - (k & ~1)) | (k & 1);
  }

  /// Applies `pi_rtl` involution across all 32 bits of a slider bitmask.
  static int flipMask32Rtl(int mask32) {
    int out = 0;
    for (int k = 0; k < cellCount; k++) {
      if ((mask32 & (1 << k)) != 0) {
        out |= (1 << rtlInvolutionCell(k));
      }
    }
    return out & 0xFFFFFFFF;
  }

  /// Returns true if either upper or lower cell of `lane` (0..15) is pressed.
  static bool isLaneActive(int sliderMask32, int lane) {
    if (lane < 0 || lane >= laneCount) return false;
    return ((sliderMask32 >> (lane * 2)) & 0x3) != 0;
  }

  /// Converts a 32-bit slider mask into a 16-bit lane mask.
  static int toLaneMask16(int sliderMask32) {
    int out = 0;
    for (int lane = 0; lane < laneCount; lane++) {
      if (((sliderMask32 >> (lane * 2)) & 0x3) != 0) {
        out |= (1 << lane);
      }
    }
    return out;
  }

  /// Engages temporary widened horizontal hysteresis on [pointerId] during an
  /// upward Air swipe (no-op in arcade zero-hysteresis pure mode).
  void notifyPointerAirLock(int pointerId, {double? timestampMs}) {
    if (_sliderConfig.airLockHysteresisMargin <= 0.0 ||
        _sliderConfig.airLockDurationMs <= 0.0) {
      return;
    }
    final track = _pointers[pointerId];
    if (track == null) return;
    final nowMs = timestampMs ?? _clockMsProvider();
    track.airLockUntilMs =
        math.max(track.airLockUntilMs, nowMs + _sliderConfig.airLockDurationMs);
  }

  /// Handles raw `PointerDown` in normalized slider coordinates (`0..1`, `0..1`).
  ///
  /// [radiusMajorLaneUnits] is optional contact ellipse major radius divided by
  /// single-lane width (`w_c`), enabling fat-finger / adjacent-chord footprint
  /// expansion when a capacitative digitizer merges two tight adjacent fingers.
  void handlePointerDown({
    required int pointerId,
    required double normX,
    required double normY,
    double pressure = 1.0,
    double radiusMajorLaneUnits = 0.0,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    final cx = normX.clamp(0.0, 0.999999);
    final cy = normY.clamp(0.0, 0.999999);
    final lane = _laneFromNormX(cx);
    final row = _rowFromNormY(cy);
    final occupied = _computeFootprintMask(
      cx: cx,
      row: row,
      primaryLane: lane,
      radiusMajorLaneUnits: radiusMajorLaneUnits,
    );

    _pointers[pointerId] = SliderPointerTrack(
      pointerId: pointerId,
      normX: cx,
      normY: cy,
      lane: lane,
      row: row,
      downTimeMs: nowMs,
      lastMoveTimeMs: nowMs,
      pressure: pressure.clamp(0.0, 1.0),
      occupiedMask: occupied,
    );

    final intensity = _intensityForPressure(pressure);
    for (int c = 0; c < cellCount; c++) {
      if ((occupied & (1 << c)) != 0) {
        _cellIntensitiesFloat[c] = intensity;
      }
    }
    _recomputeMasks(nowMs, notify: true);
  }

  /// Handles raw `PointerMove` in normalized slider coordinates.
  ///
  /// - Performs exact 2D Slab-Intersection Supercover sweep interpolation so
  ///   high-speed single-frame jumps across 4..16 lanes never miss a cell.
  /// - Applies 2D Schmitt hysteresis (`h_x`, `h_y`) with velocity-coupled
  ///   horizontal air-lock widening (`h_{x,airLock} = 0.50`) during vertical swipes.
  /// - Unconditionally clamps ground Y to row 0 when swiping upward above the
  ///   slider top edge (`normY < 0` up to `-topEdgeSwipeClampTolerance`) so
  ///   ground Holds stay 100% intact during virtual Air / Air-Hold!
  void handlePointerMove({
    required int pointerId,
    required double normX,
    required double normY,
    double pressure = 1.0,
    double radiusMajorLaneUnits = 0.0,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    final track = _pointers[pointerId];
    if (track == null) {
      if (normY >= 0.0 && normY <= 1.0 && normX >= 0.0 && normX <= 1.0) {
        handlePointerDown(
          pointerId: pointerId,
          normX: normX,
          normY: normY,
          pressure: pressure,
          radiusMajorLaneUnits: radiusMajorLaneUnits,
          timestampMs: nowMs,
        );
      }
      return;
    }

    final prevNormX = track.normX;
    final prevNormY = track.normY;
    final prevLane = track.lane;
    final prevRow = track.row;
    final prevOccupied = track.occupiedMask;

    // Release only if sliding way off the bottom edge or beyond full-screen top clamp.
    if (normY < -_sliderConfig.topEdgeSwipeClampTolerance || normY > 1.35) {
      handlePointerUp(pointerId: pointerId, timestampMs: nowMs);
      return;
    }

    // Iron Rule 1: Unconditional ground Y-clamping above top edge (normY < 0 -> 0.0).
    final cx = normX.clamp(0.0, 0.999999);
    final cy = normY.clamp(0.0, 0.999999);
    final newLane = _laneFromNormX(cx);
    final newRow = _rowFromNormY(cy);

    // Optional air-lock horizontal hysteresis (disabled by default in arcade pure mode).
    if (_sliderConfig.airLockHysteresisMargin > 0.0 &&
        _sliderConfig.airLockDurationMs > 0.0) {
      final dtSec = math.max(0.001, (nowMs - track.lastMoveTimeMs) / 1000.0);
      final rawVy = (normY - prevNormY) / dtSec;
      final rawVx = (cx - prevNormX) / dtSec;
      if (rawVy < -1.0 && rawVy.abs() > rawVx.abs() * 1.5) {
        track.airLockUntilMs =
            math.max(track.airLockUntilMs, nowMs + _sliderConfig.airLockDurationMs);
      }
    }

    // Expire any unconsumed transient pulse from a previous timestamp.
    if (_transientSweepMask32 != 0 && nowMs > _transientSweepTimestampMs) {
      _transientSweepMask32 = 0;
    }

    // 1. Arcade pure mode forbids 2D Supercover from synthesizing fake Tap
    //    rising edges; only run if explicitly opted in via `enableSupercoverSweep`.
    if (_sliderConfig.enableSupercoverSweep &&
        ((newLane - prevLane).abs() > 1 ||
            (newLane != prevLane && newRow != prevRow))) {
      _bridgeSweepSlabSupercover(
        u0: prevNormX * laneCount,
        v0: prevNormY * rowCount,
        u1: cx * laneCount,
        v1: cy * rowCount,
        fromLane: prevLane,
        fromRow: prevRow,
        toLane: newLane,
        toRow: newRow,
        nowMs: nowMs,
        pressure: pressure,
      );
    }

    // 2. Exact binary 32-cell mapping (zero-hysteresis arcade pure mode by default).
    int newOccupied = _computeFootprintMask(
      cx: cx,
      row: newRow,
      primaryLane: newLane,
      radiusMajorLaneUnits: radiusMajorLaneUnits,
    );

    final hX = nowMs < track.airLockUntilMs
        ? _sliderConfig.airLockHysteresisMargin
        : _sliderConfig.hysteresisMargin;
    final hY = _sliderConfig.rowHysteresisMargin;

    if (hX > 0.0 || hY > 0.0) {
      final laneCoord = cx * laneCount; // u in [0, 16)
      final rowCoord = cy * rowCount; // v in [0, 2)
      for (int cell = 0; cell < cellCount; cell++) {
        if ((prevOccupied & (1 << cell)) == 0) continue;
        final c = cell >> 1;
        final r = cell & 1;
        final inX = hX > 0.0
            ? (laneCoord >= (c - hX) && laneCoord <= (c + 1.0 + hX))
            : (c == newLane);
        final inY = hY > 0.0
            ? (rowCoord >= (r - hY) && rowCoord <= (r + 1.0 + hY))
            : (r == newRow);
        if (inX && inY) {
          newOccupied |= (1 << cell);
        }
      }
    }

    // Note: Vacated cells outside Schmitt hysteresis release immediately on
    // pointer move (no lingering 7ms trailing tail during fast scrubs);
    // `releaseGraceMs` applies only on `handlePointerUp` cross-hand handovers.

    track.prevNormX = track.normX;
    track.prevNormY = track.normY;
    track.normX = cx;
    track.normY = cy;
    track.lane = newLane;
    track.row = newRow;
    track.lastMoveTimeMs = nowMs;
    track.pressure = pressure.clamp(0.0, 1.0);
    track.occupiedMask = newOccupied;

    final intensity = _intensityForPressure(pressure);
    for (int c = 0; c < cellCount; c++) {
      if ((newOccupied & (1 << c)) != 0) {
        if (intensity > _cellIntensitiesFloat[c]) {
          _cellIntensitiesFloat[c] = intensity;
        }
      }
    }

    _recomputeMasks(nowMs, notify: true);
  }

  /// Handles raw `PointerUp` or `PointerCancel`.
  /// Applies `releaseGraceMs` to vacated cells (unless [immediate] is true).
  void handlePointerUp({
    required int pointerId,
    bool immediate = false,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    final removed = _pointers.remove(pointerId);
    if (removed == null) return;

    if (!immediate && _sliderConfig.releaseGraceMs > 0.0) {
      final graceUntil = nowMs + _sliderConfig.releaseGraceMs;
      for (int c = 0; c < cellCount; c++) {
        if ((removed.occupiedMask & (1 << c)) != 0 &&
            graceUntil > _cellGraceUntilMs[c]) {
          _cellGraceUntilMs[c] = graceUntil;
        }
      }
    }

    _recomputeMasks(nowMs, notify: true);
  }

  /// Injects a short-lived transient pulse (e.g. `recentRisingOrMask32` missing
  /// Tap edge recovery over lossy Wi-Fi UDP, Spec Section 3.3).
  void injectTransientRisingMask(
    int risingMask32, {
    double? durationMs,
    double? timestampMs,
  }) {
    final masked = risingMask32 & 0xFFFFFFFF;
    if (masked == 0) return;
    final nowMs = timestampMs ?? _clockMsProvider();
    final effectiveDur = durationMs ?? _sliderConfig.releaseGraceMs;
    if (effectiveDur > 0.0) {
      final pulseUntil = nowMs + effectiveDur;
      for (int c = 0; c < cellCount; c++) {
        if ((masked & (1 << c)) != 0) {
          if (pulseUntil > _cellGraceUntilMs[c]) {
            _cellGraceUntilMs[c] = pulseUntil;
          }
          _cellIntensitiesFloat[c] = 255.0;
        }
      }
    } else {
      _transientSweepMask32 = (_transientSweepMask32 | masked) & 0xFFFFFFFF;
      _transientSweepTimestampMs = nowMs;
      for (int c = 0; c < cellCount; c++) {
        if ((masked & (1 << c)) != 0) {
          _cellIntensitiesFloat[c] = 255.0;
        }
      }
    }
    _recomputeMasks(nowMs, notify: true);
  }

  /// Clears all active pointers, grace timers, and intra-frame history (e.g., on pause/focus loss).
  void resetPointers({double? timestampMs}) {
    final nowMs = timestampMs ?? _clockMsProvider();
    _pointers.clear();
    _transientSweepMask32 = 0;
    _transientSweepTimestampMs = -1e9;
    _cellGraceUntilMs.fillRange(0, cellCount, 0.0);
    _recomputeMasks(nowMs, notify: true);
    _frameEventCount = 0;
    _intraFramePressedMask32 = 0;
    _intraFrameReleasedMask32 = 0;
    _lastEmittedMask32 = _lastCombinedMask32;
  }

  /// Updates keyboard key state for desktop play & testing.
  /// Returns true if the key is mapped to a slider lane.
  bool setKeyboardKeyState(
    LogicalKeyboardKey key,
    bool isDown, {
    double? timestampMs,
  }) {
    final mappedMask = _maskForLogicalKey(key);
    if (mappedMask == 0) return false;
    final nowMs = timestampMs ?? _clockMsProvider();

    final changed = isDown ? _pressedKeys.add(key) : _pressedKeys.remove(key);
    if (!changed) return true;

    if (isDown) {
      for (int c = 0; c < cellCount; c++) {
        if ((mappedMask & (1 << c)) != 0) {
          _cellIntensitiesFloat[c] = 255.0;
        }
      }
    } else if (_sliderConfig.releaseGraceMs > 0.0) {
      final graceUntil = nowMs + _sliderConfig.releaseGraceMs;
      for (int c = 0; c < cellCount; c++) {
        if ((mappedMask & (1 << c)) != 0 && graceUntil > _cellGraceUntilMs[c]) {
          _cellGraceUntilMs[c] = graceUntil;
        }
      }
    }

    _recomputeMasks(nowMs, notify: true);
    return true;
  }

  /// Convenience Flutter `KeyEvent` handler for desktop keyboard debugging.
  bool handleKeyEvent(KeyEvent event, {double? timestampMs}) {
    if (event is KeyDownEvent) {
      return setKeyboardKeyState(event.logicalKey, true, timestampMs: timestampMs);
    } else if (event is KeyUpEvent) {
      return setKeyboardKeyState(event.logicalKey, false, timestampMs: timestampMs);
    }
    return false;
  }

  /// Injects external USB-HID 32-bit slider bitmask and optional raw pressures.
  void setExternalHidSliderMask(
    int mask32, {
    List<int>? pressures32,
    double? timestampMs,
  }) {
    final masked = mask32 & 0xFFFFFFFF;
    _externalHidMask32 = masked;
    final nowMs = timestampMs ?? _clockMsProvider();
    for (int c = 0; c < cellCount; c++) {
      if (pressures32 != null && c < pressures32.length) {
        final v = pressures32[c].clamp(0, 255).toDouble();
        if (v > _cellIntensitiesFloat[c]) {
          _cellIntensitiesFloat[c] = v;
        }
      } else if ((masked & (1 << c)) != 0) {
        _cellIntensitiesFloat[c] = 255.0;
      }
    }
    _recomputeMasks(nowMs, notify: true);
  }

  /// Injects external Wi-Fi wireless controller 32-bit slider bitmask and
  /// optional 32-byte raw sensor intensities (`0..255`).
  void setExternalWirelessSliderMask(
    int mask32, {
    List<int>? intensities32,
    double? timestampMs,
  }) {
    final masked = mask32 & 0xFFFFFFFF;
    _externalWirelessMask32 = masked;
    final nowMs = timestampMs ?? _clockMsProvider();
    for (int c = 0; c < cellCount; c++) {
      if (intensities32 != null && c < intensities32.length) {
        final v = intensities32[c].clamp(0, 255).toDouble();
        if (v > _cellIntensitiesFloat[c]) {
          _cellIntensitiesFloat[c] = v;
        }
      } else if ((masked & (1 << c)) != 0) {
        _cellIntensitiesFloat[c] = 255.0;
      }
    }
    _recomputeMasks(nowMs, notify: true);
  }

  /// Applies a 32x3 RGB LED array (96 bytes) received from a wireless host.
  void setExternalLedRgb(Uint8List rgb96) {
    final len = math.min(rgb96.length, _externalLedRgb96.length);
    for (int i = 0; i < len; i++) {
      _externalLedRgb96[i] = rgb96[i];
    }
    _hasExternalLedRgb = true;
    notifyListeners();
  }

  void clearExternalLedRgb() {
    if (!_hasExternalLedRgb) return;
    _externalLedRgb96.fillRange(0, _externalLedRgb96.length, 0);
    _hasExternalLedRgb = false;
    notifyListeners();
  }

  /// Advances afterglow decay & expires grace windows, returning the current
  /// [InputFrameState] merged with supplied Air sensor state.
  InputFrameState tick({
    double? nowMs,
    int airMask6 = 0,
    int airMotion = 0,
    int extraPointerCount = 0,
  }) {
    final t = nowMs ?? _clockMsProvider();
    final mask32 = _computeCombinedMask32(t);
    _transientSweepMask32 = 0;
    _clearIntraFrameHistory(mask32);
    return finalizeSubstepFrame(
      nowMs: t,
      curSliderMask32: mask32,
      airMask6: airMask6,
      airMotion: airMotion,
      extraPointerCount: extraPointerCount,
    );
  }

  /// Consumes discrete intra-frame touch snapshots since the last [tick] or
  /// [consumeSubstepState] call and returns the half-frame (`nowMs - halfFrameMs`)
  /// and live (`nowMs`) 32-cell masks so fast `0->1->0` taps, `1->0->1` jacks,
  /// and rapid cross-cell touches are never swallowed on 60Hz render frames.
  SliderSubstepState consumeSubstepState({
    required double nowMs,
    double halfFrameMs = 1000.0 / 120.0,
  }) {
    final curMask = _computeCombinedMask32(nowMs);
    final prevMask = _lastEmittedMask32;

    // Cells that rose & fell (`0->1->0`) or fell & re-rose (`1->0->1`) within
    // this frame would be invisible to single-point sampling at `nowMs`.
    final transientPulseBits =
        (~prevMask & ~curMask) & _intraFramePressedMask32 & 0xFFFFFFFF;
    final transientDropBits =
        (prevMask & curMask) & _intraFrameReleasedMask32 & 0xFFFFFFFF;
    final hasTransient = transientPulseBits != 0 || transientDropBits != 0;

    int midMask;
    if (_frameEventCount == 0) {
      midMask = curMask;
    } else {
      final lastEvTs = _frameEventTimesMs[_frameEventCount - 1];
      final refNow =
          (lastEvTs - nowMs).abs() <= 500.0 ? nowMs : _clockMsProvider();
      final midCutoff = refNow - halfFrameMs * 0.5;
      midMask = prevMask;
      for (int i = 0; i < _frameEventCount; i++) {
        if (_frameEventTimesMs[i] <= midCutoff) {
          midMask = _frameEventMasks32[i];
        } else {
          break;
        }
      }
    }

    // Guarantee every intra-frame 0->1->0 pulse is present in the half-frame
    // substep and every 1->0->1 jack release is visible prior to `nowMs`.
    midMask = ((midMask | transientPulseBits) & ~transientDropBits) & 0xFFFFFFFF;

    _transientSweepMask32 = 0;
    _clearIntraFrameHistory(curMask);
    return SliderSubstepState(
      midSliderMask32: midMask,
      curSliderMask32: curMask,
      hasIntraFrameTransient: hasTransient,
    );
  }

  /// Finalizes per-cell visual afterglow decay and builds an [InputFrameState]
  /// for a substepped frame already consumed via [consumeSubstepState].
  InputFrameState finalizeSubstepFrame({
    required double nowMs,
    required int curSliderMask32,
    int airMask6 = 0,
    int airMotion = 0,
    int extraPointerCount = 0,
  }) {
    final dtSec = _lastTickMs < 0.0
        ? 0.0
        : math.max(0.0, (nowMs - _lastTickMs) / 1000.0).clamp(0.0, 0.25);
    _lastTickMs = nowMs;

    final mask32 = curSliderMask32 & 0xFFFFFFFF;
    final decay = _sliderConfig.afterglowDecayPerSecond * dtSec;

    for (int c = 0; c < cellCount; c++) {
      if ((mask32 & (1 << c)) != 0) {
        if (_cellIntensitiesFloat[c] < 220.0) {
          _cellIntensitiesFloat[c] = 255.0;
        }
      } else if (_cellIntensitiesFloat[c] > 0.0) {
        _cellIntensitiesFloat[c] = math.max(0.0, _cellIntensitiesFloat[c] - decay);
      }
      _cellIntensitiesInt[c] = _cellIntensitiesFloat[c].round().clamp(0, 255);
    }

    _lastCombinedMask32 = mask32;

    return InputFrameState(
      sliderMask32: mask32,
      airMask6: airMask6 & 0x3F,
      airMotion: airMotion.clamp(-1, 1),
      cellIntensities: _cellIntensitiesView,
      activePointerCount: _pointers.length + extraPointerCount,
    );
  }

  /// Current 32-bit slider bitmask at `nowMs` (without modifying decay clock).
  int currentSliderMask32({double? nowMs}) {
    final t = nowMs ?? _clockMsProvider();
    return _computeCombinedMask32(t);
  }

  /// Bitwise OR of all 32 cells observed pressed since the last tick/substep consume.
  int get intraFramePressedMask32 => _intraFramePressedMask32;

  /// Whether any discrete cell mask transitions are queued since the last consume.
  bool get hasPendingIntraFrameEvents => _frameEventCount > 0;

  void _clearIntraFrameHistory(int emittedMask32) {
    _frameEventCount = 0;
    _intraFramePressedMask32 = 0;
    _intraFrameReleasedMask32 = 0;
    _lastEmittedMask32 = emittedMask32 & 0xFFFFFFFF;
  }

  void _recordIntraFrameSnapshot(double eventMs, int mask32) {
    final m = mask32 & 0xFFFFFFFF;
    _intraFramePressedMask32 |= m;
    _intraFrameReleasedMask32 |= (~m & 0xFFFFFFFF);
    if (_frameEventCount == 0 || _frameEventMasks32[_frameEventCount - 1] != m) {
      if (_frameEventCount < _maxFrameEventCap) {
        _frameEventTimesMs[_frameEventCount] = eventMs;
        _frameEventMasks32[_frameEventCount] = m;
        _frameEventCount++;
      } else {
        for (int i = 1; i < _maxFrameEventCap; i++) {
          _frameEventTimesMs[i - 1] = _frameEventTimesMs[i];
          _frameEventMasks32[i - 1] = _frameEventMasks32[i];
        }
        _frameEventTimesMs[_maxFrameEventCap - 1] = eventMs;
        _frameEventMasks32[_maxFrameEventCap - 1] = m;
      }
    }
  }

  /// Current pure-touch (excluding HID/wireless/keyboard) 32-bit slider mask.
  int get lastTouchMask32 => _lastTouchMask32;

  int get lastCombinedMask32 => _lastCombinedMask32;

  List<int> get cellIntensities => _cellIntensitiesInt;

  /// Builds a 32-byte slider sensor array (`0..255` per cell) for Brokenithm packets.
  Uint8List exportSliderBytes32({double? nowMs}) {
    final mask = currentSliderMask32(nowMs: nowMs);
    final out = Uint8List(cellCount);
    for (int c = 0; c < cellCount; c++) {
      out[c] = (mask & (1 << c)) != 0 ? 0xFF : 0x00;
    }
    return out;
  }

  int _computeFootprintMask({
    required double cx,
    required int row,
    required int primaryLane,
    required double radiusMajorLaneUnits,
  }) {
    int mask = 1 << cellIndexOf(primaryLane, row);
    if (_sliderConfig.enableChordFootprint &&
        radiusMajorLaneUnits > _sliderConfig.chordFootprintThresholdLaneUnits) {
      final rho = math.min(0.55, math.max(0.0, radiusMajorLaneUnits - 0.35));
      final u = cx * laneCount;
      final minLane = (u - rho).floor().clamp(0, laneCount - 1);
      final maxLane = (u + rho).floor().clamp(0, laneCount - 1);
      for (int l = minLane; l <= maxLane; l++) {
        mask |= (1 << cellIndexOf(l, row));
      }
    }
    return mask & 0xFFFFFFFF;
  }

  int _computeCombinedMask32(double nowMs) {
    int touchMask = 0;
    for (final track in _pointers.values) {
      touchMask |= track.occupiedMask;
    }
    _lastTouchMask32 = touchMask & 0xFFFFFFFF;

    int graceMask = 0;
    for (int c = 0; c < cellCount; c++) {
      if (_cellGraceUntilMs[c] > nowMs) {
        graceMask |= (1 << c);
      }
    }

    int keyboardMask = 0;
    for (final key in _pressedKeys) {
      keyboardMask |= _maskForLogicalKey(key);
    }

    return (touchMask |
            _transientSweepMask32 |
            graceMask |
            keyboardMask |
            _externalHidMask32 |
            _externalWirelessMask32) &
        0xFFFFFFFF;
  }

  void _recomputeMasks(double nowMs, {required bool notify}) {
    final mask32 = _computeCombinedMask32(nowMs);
    _lastCombinedMask32 = mask32;
    _recordIntraFrameSnapshot(nowMs, mask32);
    for (int c = 0; c < cellCount; c++) {
      if ((mask32 & (1 << c)) != 0 && _cellIntensitiesFloat[c] < 220.0) {
        _cellIntensitiesFloat[c] = 255.0;
      }
      _cellIntensitiesInt[c] = _cellIntensitiesFloat[c].round().clamp(0, 255);
    }
    if (notify && !_suppressHighRateNotifications) {
      notifyListeners();
    }
  }

  /// Exact 2D Slab-Intersection Supercover algorithm (`specs/touch_air_controller.md` §1.4).
  /// Activates every cell `(c, r)` physically intersected by the segment
  /// `(u0, v0) -> (u1, v1)`, ensuring zero gaps on single-frame fast slides.
  void _bridgeSweepSlabSupercover({
    required double u0,
    required double v0,
    required double u1,
    required double v1,
    required int fromLane,
    required int fromRow,
    required int toLane,
    required int toRow,
    required double nowMs,
    required double pressure,
  }) {
    final intensity = _intensityForPressure(pressure);
    _transientSweepTimestampMs = nowMs;

    final cMin = math.min(fromLane, toLane);
    final cMax = math.max(fromLane, toLane);
    final du = u1 - u0;
    final dv = v1 - v0;

    void markCell(int lane, int row) {
      final cell = cellIndexOf(lane, row);
      _transientSweepMask32 |= (1 << cell);
      if (intensity > _cellIntensitiesFloat[cell]) {
        _cellIntensitiesFloat[cell] = intensity;
      }
    }

    for (int c = cMin; c <= cMax; c++) {
      double sMin = 0.0;
      double sMax = 1.0;
      if (du.abs() >= 1e-6) {
        final sa = (c - u0) / du;
        final sb = ((c + 1.0) - u0) / du;
        sMin = math.max(0.0, math.min(sa, sb));
        sMax = math.min(1.0, math.max(sa, sb));
      }
      if (sMin <= sMax + 1e-6) {
        final va = v0 + dv * sMin;
        final vb = v0 + dv * sMax;
        final vMin = math.min(va, vb);
        final vMax = math.max(va, vb);
        if (vMin < 1.0) markCell(c, 0);
        if (vMax >= 1.0) markCell(c, 1);
      }
    }
  }

  int _laneFromNormX(double normX) =>
      (normX * laneCount).floor().clamp(0, laneCount - 1);

  int _rowFromNormY(double normY) =>
      (normY * rowCount).floor().clamp(0, rowCount - 1);

  double _intensityForPressure(double pressure) {
    if (pressure <= 0.0) return 230.0;
    return (255.0 * (0.75 + 0.25 * pressure.clamp(0.0, 1.0)).clamp(0.8, 1.0));
  }

  static final List<LogicalKeyboardKey> _upperKeys = <LogicalKeyboardKey>[
    LogicalKeyboardKey.keyA,
    LogicalKeyboardKey.keyS,
    LogicalKeyboardKey.keyD,
    LogicalKeyboardKey.keyF,
    LogicalKeyboardKey.keyG,
    LogicalKeyboardKey.keyH,
    LogicalKeyboardKey.keyJ,
    LogicalKeyboardKey.keyK,
  ];

  static final List<LogicalKeyboardKey> _lowerKeys = <LogicalKeyboardKey>[
    LogicalKeyboardKey.keyZ,
    LogicalKeyboardKey.keyX,
    LogicalKeyboardKey.keyC,
    LogicalKeyboardKey.keyV,
    LogicalKeyboardKey.keyB,
    LogicalKeyboardKey.keyN,
    LogicalKeyboardKey.keyM,
    LogicalKeyboardKey.comma,
  ];

  static final List<LogicalKeyboardKey> _interleaved16Keys = <LogicalKeyboardKey>[
    LogicalKeyboardKey.keyZ,
    LogicalKeyboardKey.keyA,
    LogicalKeyboardKey.keyX,
    LogicalKeyboardKey.keyS,
    LogicalKeyboardKey.keyC,
    LogicalKeyboardKey.keyD,
    LogicalKeyboardKey.keyV,
    LogicalKeyboardKey.keyF,
    LogicalKeyboardKey.keyB,
    LogicalKeyboardKey.keyG,
    LogicalKeyboardKey.keyN,
    LogicalKeyboardKey.keyH,
    LogicalKeyboardKey.keyM,
    LogicalKeyboardKey.keyJ,
    LogicalKeyboardKey.comma,
    LogicalKeyboardKey.keyK,
  ];

  int _maskForLogicalKey(LogicalKeyboardKey key) {
    if (_sliderConfig.keyboardLayout == KeyboardLayoutMode.interleaved16) {
      final idx = _interleaved16Keys.indexOf(key);
      if (idx < 0) return 0;
      return (0x3 << (idx * 2)) & 0xFFFFFFFF;
    }

    final upperIdx = _upperKeys.indexOf(key);
    if (upperIdx >= 0) {
      final laneA = upperIdx * 2;
      final laneB = laneA + 1;
      return ((1 << cellIndexOf(laneA, 0)) | (1 << cellIndexOf(laneB, 0))) &
          0xFFFFFFFF;
    }

    final lowerIdx = _lowerKeys.indexOf(key);
    if (lowerIdx >= 0) {
      final laneA = lowerIdx * 2;
      final laneB = laneA + 1;
      return ((1 << cellIndexOf(laneA, 1)) | (1 << cellIndexOf(laneB, 1))) &
          0xFFFFFFFF;
    }

    return 0;
  }
}
