import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core_types/core_types.dart';
import 'ground_slider_engine.dart';

/// Tuning configuration for the three-mode Air input controller.
///
/// Aligned with authentic `chusanApp.exe` 6-beam IR semantics (`0x00c52527`):
/// - Zero artificial trigger cooldown (`swipeRetriggerCooldownMs` deprecated no-op)
/// - Continuous 6-beam (`bit 0..5`) height expression (`75..205`) + over-top `0b000000`
///   exit (`215 > 205` AirHold disconnect) + stationary `sumAbs == 0` stability.
class AirInputConfig {
  const AirInputConfig({
    this.swipeUpDistanceRatio = 0.20,
    this.minSwipeUpVelocity = 0.85,
    this.swipeDownDistanceRatio = 0.15,
    this.minSwipeDownVelocity = 0.85,
    this.elevationConeSlope = 1.192,
    this.motionPulseMs = 65.0,
    this.irMotionPulseMs = 55.0,
    this.virtualAirSustainMs = 220.0,
    this.swipeRetriggerCooldownMs = 0.0,
    this.overTopBreakNormY = -1.20,
    this.hidPressureOnThreshold = 48,
    this.hidPressureOffThreshold = 32,
  });

  /// Minimum upward normalized displacement (`D_up = 0.20 * H_s`) to fire
  /// virtual Air Up in `AirInputMode.sliderSwipeUp`.
  final double swipeUpDistanceRatio;

  /// Minimum upward velocity (in normalized slider heights per second).
  final double minSwipeUpVelocity;

  /// Minimum downward normalized displacement (`0.75 * D_up = 0.15 * H_s`)
  /// to fire virtual Air Down / downward Air-Action.
  final double swipeDownDistanceRatio;

  /// Minimum downward velocity (in normalized slider heights per second).
  final double minSwipeDownVelocity;

  /// Elevation cone slope (`tan(50°) ≈ 1.192`, Spec Iron Rule 3).
  /// Requires `|dy| > elevationConeSlope * |dx|` in normalized physical aspect
  /// so fast horizontal/diagonal Slides and Flicks NEVER false-trigger Air.
  final double elevationConeSlope;

  /// Duration (ms) an `airMotion` (+1 or -1) pulse stays latched (`65ms`).
  final double motionPulseMs;

  /// Duration (ms) an infrared 6-beam centroid motion pulse stays latched (`55ms`).
  final double irMotionPulseMs;

  /// Minimum sustain duration (ms) for flick-and-lift virtual Air pulse tail.
  final double virtualAirSustainMs;

  /// Deprecated legacy cooldown field retained ONLY for constructor compatibility.
  /// Authentic `chusanApp.exe` `getAirTrig` (`0x00c52010`) has ZERO trigger cooldown.
  final double swipeRetriggerCooldownMs;

  /// Normalized Y threshold above the slider top edge (`normY < overTopBreakNormY`,
  /// default `-1.20`) at which a raised swipe exits above top IR beam 5 and emits
  /// `0b000000`, letting the judge naturally transition `>= 140 -> 215 > 205`.
  final double overTopBreakNormY;

  /// Schmitt upper threshold (`P_on = 48`) for 32-byte analog USB-HID pressure.
  final int hidPressureOnThreshold;

  /// Schmitt lower release threshold (`P_off = 32`) for analog USB-HID pressure.
  final int hidPressureOffThreshold;
}

/// Consumed intra-frame 120Hz half-frame + current 6-beam Air state pair
/// produced by [AirInputController.consumeSubstepState].
class AirSubstepState {
  const AirSubstepState({
    required this.midAirMask6,
    required this.midAirMotion,
    required this.curAirMask6,
    required this.curAirMotion,
    required this.hasIntraFrameTransient,
  });

  final int midAirMask6;
  final int midAirMotion;
  final int curAirMask6;
  final int curAirMotion;
  final bool hasIntraFrameTransient;
}

class _TopZonePointer {
  _TopZonePointer({
    required this.pointerId,
    required this.sensorIndex,
    required this.normY,
    required this.lastTimeMs,
  });

  final int pointerId;
  int sensorIndex; // 0 (bottom) .. 5 (top)
  double normY;
  double lastTimeMs;
  double smoothedVy = 0.0;
}

enum _SwipeAirState {
  ground,
  airRaised,
}

/// Strictly decoupled vertical gesture state per slider pointer (Spec §2.3).
/// Never writes to or clears `GroundSliderEngine`'s lane occupancy.
class _SwipeAirPointer {
  _SwipeAirPointer({
    required this.pointerId,
    required this.anchorX,
    required this.anchorY,
    required this.lastX,
    required this.lastY,
    required this.lastTimeMs,
  });

  final int pointerId;
  double anchorX;
  double anchorY;
  double lastX;
  double lastY;
  double lastTimeMs;
  double smoothedVy = 0.0;
  _SwipeAirState state = _SwipeAirState.ground;
  int airMask6 = 0;
  double lastAirTriggerMs = -10000.0;
}

/// 6-Beam Centroid Derivative Estimator (`specs/touch_air_controller.md` §2.4).
/// Deterministically derives `airMotion` (`-1`, `0`, `+1`) from pure 6-bit
/// infrared occlusion sequences (USB-HID or Brokenithm wireless frames).
class AirCentroidMotionEstimator {
  AirCentroidMotionEstimator({this.pulseMs = 55.0});

  final double pulseMs;

  int _prevCount = 0;
  double _refCentroid = 0.0;
  double _lastCentroid = 0.0;
  int _lastTrend = 0;

  /// Consumes a new 6-bit mask and returns newly triggered motion (`-1, 0, +1`).
  int update(int mask6) {
    final m = mask6 & 0x3F;
    int count = 0;
    int sum = 0;
    int lowest = -1;
    for (int b = 0; b < 6; b++) {
      if ((m & (1 << b)) != 0) {
        if (lowest < 0) lowest = b;
        sum += b;
        count++;
      }
    }

    int triggered = 0;
    if (_prevCount == 0 && count > 0) {
      final centroid = sum / count;
      if (lowest <= 2) {
        triggered = 1;
        _lastTrend = 1;
      } else if (lowest >= 4) {
        triggered = -1;
        _lastTrend = -1;
      }
      _refCentroid = centroid;
      _lastCentroid = centroid;
    } else if (_prevCount > 0 && count > 0) {
      final centroid = sum / count;
      final delta = centroid - _refCentroid;
      if (delta >= 0.50) {
        triggered = 1;
        _lastTrend = 1;
        _refCentroid = centroid;
      } else if (delta <= -0.50) {
        triggered = -1;
        _lastTrend = -1;
        _refCentroid = centroid;
      }
      _lastCentroid = centroid;
    } else if (_prevCount > 0 && count == 0) {
      if (_lastCentroid <= 1.2 && _lastTrend < 0) {
        triggered = -1;
      } else if (_lastCentroid >= 4.0 && _lastTrend > 0) {
        triggered = 1;
      }
      _lastTrend = 0;
    }

    _prevCount = count;
    return triggered;
  }

  void reset() {
    _prevCount = 0;
    _refCentroid = 0.0;
    _lastCentroid = 0.0;
    _lastTrend = 0;
  }
}

/// Decoded payload from a standardized USB-HID external controller packet.
class UsbHidPacket {
  const UsbHidPacket({
    required this.sliderMask32,
    required this.airMask6,
    this.airMotion,
    this.sliderIntensities32,
  });

  final int sliderMask32;
  final int airMask6;
  final int? airMotion;
  final Uint8List? sliderIntensities32;
}

/// Standardized USB-HID packet decoder for external 32-cell + 6-air controllers.
class UsbHidInputAdapter {
  const UsbHidInputAdapter({
    this.pressureOnThreshold = 48,
    this.pressureOffThreshold = 32,
  });

  static const int compactReportHeader = 0x48; // 'H'
  final int pressureOnThreshold;
  final int pressureOffThreshold;

  /// Parses a raw USB-HID binary report into [UsbHidPacket].
  ///
  /// Supported formats:
  /// 1. Compact 6-or-7-byte report:
  ///    `[0x48, s0, s1, s2, s3 (uint32 LE sliderMask32), airMask6 (, int8 airMotion)]`
  /// 2. Raw 38-byte sensor report (arcade / Brokenithm-compatible order):
  ///    `[air0..air5 (6 bytes), slider0..slider31 (32 bytes)]`
  UsbHidPacket? parseReport(
    Uint8List bytes, {
    int previousSliderMask32 = 0,
    bool isArcadeRtlOrder = false,
  }) {
    if (bytes.length >= 6 &&
        bytes[0] == compactReportHeader &&
        bytes.length < 38) {
      final bd = ByteData.sublistView(bytes);
      int sliderMask = bd.getUint32(1, Endian.little);
      if (isArcadeRtlOrder) {
        sliderMask = GroundSliderEngine.flipMask32Rtl(sliderMask);
      }
      final airMask = bytes[5] & 0x3F;
      int? motion;
      if (bytes.length >= 7) {
        motion = bd.getInt8(6).clamp(-1, 1);
      }
      return UsbHidPacket(
        sliderMask32: sliderMask,
        airMask6: airMask,
        airMotion: motion,
      );
    }

    if (bytes.length >= 38) {
      int airMask = 0;
      for (int i = 0; i < 6; i++) {
        if (bytes[i] > 0) {
          airMask |= (1 << i);
        }
      }
      int sliderMask = 0;
      final intensities = Uint8List(32);
      for (int c = 0; c < 32; c++) {
        final v = bytes[6 + c];
        final dst = isArcadeRtlOrder ? GroundSliderEngine.rtlInvolutionCell(c) : c;
        intensities[dst] = v;
        final wasPressed = (previousSliderMask32 & (1 << dst)) != 0;
        final isPressed =
            wasPressed ? (v >= pressureOffThreshold) : (v >= pressureOnThreshold);
        if (isPressed) {
          sliderMask |= (1 << dst);
        }
      }
      return UsbHidPacket(
        sliderMask32: sliderMask & 0xFFFFFFFF,
        airMask6: airMask & 0x3F,
        sliderIntensities32: intensities,
      );
    }

    return null;
  }

  /// Encodes a compact 7-byte USB-HID report (useful for loopback tests / bridges).
  static Uint8List encodeCompactReport({
    required int sliderMask32,
    required int airMask6,
    int airMotion = 0,
  }) {
    final out = Uint8List(7);
    final bd = ByteData.sublistView(out);
    out[0] = compactReportHeader;
    bd.setUint32(1, sliderMask32 & 0xFFFFFFFF, Endian.little);
    out[5] = airMask6 & 0x3F;
    bd.setInt8(6, airMotion.clamp(-1, 1));
    return out;
  }
}

/// Three-mode Air input engine (`specs/touch_air_controller.md` §2):
/// - [AirInputMode.topZone]: 6-band upper-screen infrared touch strip.
/// - [AirInputMode.sliderSwipeUp]: Dual-channel orthogonal vertical swipe
///   gesture on the Ground Slider that triggers virtual Air-Up / Air-Hold /
///   Air-Down / Air-Action WITHOUT ever breaking ground Holds!
/// - [AirInputMode.usbHid]: Standardized USB-HID external controller ingestion
///   with Schmitt pressure thresholds & 6-beam centroid motion estimation.
class AirInputController extends ChangeNotifier {
  AirInputController({
    AirInputMode mode = AirInputMode.sliderSwipeUp,
    AirInputConfig config = const AirInputConfig(),
    double Function()? clockMsProvider,
  })  : _airMode = mode,
        _airConfig = config,
        _clockMsProvider = clockMsProvider ?? _defaultClockMs,
        _hidAdapter = UsbHidInputAdapter(
          pressureOnThreshold: config.hidPressureOnThreshold,
          pressureOffThreshold: config.hidPressureOffThreshold,
        ),
        _hidCentroidEstimator =
            AirCentroidMotionEstimator(pulseMs: config.irMotionPulseMs),
        _wirelessCentroidEstimator =
            AirCentroidMotionEstimator(pulseMs: config.irMotionPulseMs);

  static const int airSensorCount = 6;
  static final Stopwatch _sharedStopwatch = Stopwatch()..start();
  static double _defaultClockMs() => _sharedStopwatch.elapsedMicroseconds / 1000.0;

  /// 11-level monotonic 6-beam IR mask ladder spanning `[75, 205]` in `10..20`
  /// height increments (`|delta| <= 50` across every adjacent transition).
  static const List<int> continuousAirMaskLadder = <int>[
    0x01, // 75
    0x03, // 95
    0x02, // 110
    0x06, // 120
    0x04, // 130
    0x0C, // 140
    0x08, // 150
    0x18, // 160
    0x10, // 170
    0x30, // 185
    0x20, // 205
  ];

  /// Exact `chusanApp.exe` (`0x00c5280a..0x00c52a01`) 6-beam IR mask to hand
  /// height mapping (`65..215`).
  ///
  /// - `0b000000` -> `prevHeight >= 140 ? 215 : 65` (`215 > 205` breaks AirHold!)
  /// - `0b000001` -> `75`
  /// - `0b000011` -> `95`
  /// - `0b110000` -> `185`
  /// - `0b100000` -> `205`
  /// - all other non-zero masks -> `floor((sumIdx / popcnt) * 20.0) + 90` (`110..170`).
  static int airHeightFromMask6(int mask6, {int prevHeight = 65}) {
    final m = mask6 & 0x3F;
    switch (m) {
      case 0x00:
        return prevHeight >= 140 ? 215 : 65;
      case 0x01:
        return 75;
      case 0x03:
        return 95;
      case 0x30:
        return 185;
      case 0x20:
        return 205;
      default:
        int sumIdx = 0;
        int popcnt = 0;
        for (int b = 0; b < 6; b++) {
          if ((m & (1 << b)) != 0) {
            sumIdx += b;
            popcnt++;
          }
        }
        return ((sumIdx / popcnt) * 20.0).floor() + 90;
    }
  }

  /// Authentic 2-beam hand footprint for `topZone` sensor index `0..5`:
  /// `0->0x01(75), 1->0x03(95), 2->0x06(120), 3->0x0C(140), 4->0x18(160), 5->0x30(185)`.
  /// Out-of-bounds (`< 0` below bottom, `>= 6` above top) returns `0b000000`.
  static int topZoneMaskForSensor(int sensorIndex) {
    if (sensorIndex < 0 || sensorIndex >= airSensorCount) return 0;
    int m = 1 << sensorIndex;
    if (sensorIndex > 0) {
      m |= (1 << (sensorIndex - 1));
    }
    return m & 0x3F;
  }

  final double Function() _clockMsProvider;
  AirInputMode _airMode;
  AirInputConfig _airConfig;
  UsbHidInputAdapter _hidAdapter;
  final AirCentroidMotionEstimator _hidCentroidEstimator;
  final AirCentroidMotionEstimator _wirelessCentroidEstimator;

  final Map<int, _TopZonePointer> _topZonePointers = <int, _TopZonePointer>{};
  final Map<int, _SwipeAirPointer> _swipePointers = <int, _SwipeAirPointer>{};
  final Float64List _topZoneSweepUntilMs = Float64List(airSensorCount);

  // Zero-GC intra-frame Air transition log for 120Hz dual-substep capture.
  static const int _maxAirEventCap = 32;
  final Float64List _airEventTimesMs = Float64List(_maxAirEventCap);
  final Uint8List _airEventMasks6 = Uint8List(_maxAirEventCap);
  final Int8List _airEventMotions = Int8List(_maxAirEventCap);
  int _airEventCount = 0;
  int _lastEmittedAirMask6 = 0;
  int _lastEmittedAirMotion = 0;
  int _lastEmittedAirHeight = 65;

  // Flick-and-lift virtual Air pulse tail (V_PULSE_TAIL) & motion pulse latch.
  int _pulseTailAirMask6 = 0;
  double _pulseTailUntilMs = 0.0;
  int _latchedMotion = 0;
  double _motionUntilMs = 0.0;

  // Desktop keyboard Air state (real cross-beam masks, never 0x00->0x3F +75 spike).
  bool _keyAirUpDown = false;
  bool _keyAirDownDown = false;
  int _keyAirMask6 = 0;

  // External USB-HID state.
  int _hidAirMask6 = 0;
  int _hidSliderMask32 = 0;

  // External Wi-Fi wireless controller state.
  int _wirelessAirMask6 = 0;

  AirInputMode get mode => _airMode;

  set mode(AirInputMode value) {
    if (_airMode == value) return;
    _airMode = value;
    notifyListeners();
  }

  AirInputConfig get config => _airConfig;

  set config(AirInputConfig value) {
    _airConfig = value;
    _hidAdapter = UsbHidInputAdapter(
      pressureOnThreshold: value.hidPressureOnThreshold,
      pressureOffThreshold: value.hidPressureOffThreshold,
    );
    notifyListeners();
  }

  int get topZonePointerCount => _topZonePointers.length;
  int get latestHidSliderMask32 => _hidSliderMask32;
  int get latestHidAirMask6 => _hidAirMask6;

  /// Sensor index (`0..5`, 0 = lowest near slider, 5 = highest near top) from
  /// normalized vertical coordinate `normY` (`0.0` = top, `1.0` = bottom).
  static int sensorIndexFromTopZoneY(double normY) {
    final inverted = 1.0 - normY.clamp(0.0, 0.999999);
    return (inverted * airSensorCount).floor().clamp(0, airSensorCount - 1);
  }

  // ---------------------------------------------------------------------------
  // Mode A: AirInputMode.topZone (6-band infrared touch zone)
  // ---------------------------------------------------------------------------

  void handleTopZonePointerDown({
    required int pointerId,
    required double normY,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    final sensor = sensorIndexFromTopZoneY(normY);
    _topZonePointers[pointerId] = _TopZonePointer(
      pointerId: pointerId,
      sensorIndex: sensor,
      normY: normY.clamp(0.0, 1.0),
      lastTimeMs: nowMs,
    );
    _triggerMotionPulse(sensor >= 4 ? -1 : 1, nowMs);
    _recordAirTransition(nowMs);
    notifyListeners();
  }

  void handleTopZonePointerMove({
    required int pointerId,
    required double normY,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    final existing = _topZonePointers[pointerId];
    if (existing == null) {
      if (normY >= 0.0 && normY <= 1.0) {
        handleTopZonePointerDown(
          pointerId: pointerId,
          normY: normY,
          timestampMs: nowMs,
        );
      }
      return;
    }

    // Authentic 6-beam boundaries:
    // - normY < 0.0: hand lifted OVER top IR beam 5 -> `0b000000` (215 > 205 break!)
    // - normY > 1.0: hand dropped BELOW bottom IR beam 0 -> `0b000000` (65 < 75)
    // - 0.0 <= normY <= 1.0: continuous 6-beam index 0..5.
    final int sensor;
    if (normY < 0.0) {
      sensor = airSensorCount; // 6 = over-top overshoot -> mask 0b000000
    } else if (normY > 1.0) {
      sensor = -1; // below bottom -> mask 0b000000
    } else {
      sensor = sensorIndexFromTopZoneY(normY);
    }

    final prevSensor = existing.sensorIndex;
    final dtSec = math.max(0.001, (nowMs - existing.lastTimeMs) / 1000.0);
    final instVy = (normY - existing.normY) / dtSec;
    existing.smoothedVy = 0.5 * instVy + 0.5 * existing.smoothedVy;

    // If a single move skipped >= 2 beams, record an intermediate crossed beam
    // snapshot so 120Hz substepping preserves `|delta| <= 50` continuous motion.
    if (prevSensor >= 0 &&
        prevSensor < airSensorCount &&
        sensor >= 0 &&
        sensor < airSensorCount &&
        (sensor - prevSensor).abs() >= 2) {
      final midSensor = (prevSensor + sensor) ~/ 2;
      existing.sensorIndex = midSensor;
      _recordAirTransition(
        nowMs,
        overrideMotion: sensor > prevSensor ? 1 : -1,
      );
    } else if (sensor == airSensorCount &&
        prevSensor >= 0 &&
        prevSensor < 4) {
      // Swept from low beam straight above top: record top beam first so judge
      // reaches `>= 140` before `0b000000` transitions naturally to `215`.
      existing.sensorIndex = airSensorCount - 1;
      _recordAirTransition(nowMs, overrideMotion: 1);
    }

    // Only emit motion pulses on genuine beam transition or vertical velocity;
    // stationary hold keeps `airMask6` constant (`sumAbs == 0`) with zero fake pulses.
    if (sensor > prevSensor || (sensor != prevSensor && existing.smoothedVy < -0.6)) {
      _triggerMotionPulse(1, nowMs);
    } else if (sensor < prevSensor || (sensor != prevSensor && existing.smoothedVy > 0.6)) {
      _triggerMotionPulse(-1, nowMs);
    } else if (sensor >= 0 && sensor < airSensorCount && (normY - existing.normY).abs() > 0.02) {
      if (existing.smoothedVy < -0.6) {
        _triggerMotionPulse(1, nowMs);
      } else if (existing.smoothedVy > 0.6) {
        _triggerMotionPulse(-1, nowMs);
      }
    }

    existing.sensorIndex = sensor;
    existing.normY = normY;
    existing.lastTimeMs = nowMs;
    _recordAirTransition(nowMs);
    notifyListeners();
  }

  void handleTopZonePointerUp({
    required int pointerId,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    final removed = _topZonePointers.remove(pointerId);
    if (removed != null) {
      _recordAirTransition(nowMs);
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // Mode B: AirInputMode.sliderSwipeUp (dual-channel orthogonal decoupling)
  // ---------------------------------------------------------------------------

  /// Observes a Slider `PointerDown` on the decoupled vertical Air channel.
  /// Never modifies ground slider lane state.
  void observeSliderPointerDown({
    required int pointerId,
    required double normX,
    required double normY,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    _swipePointers[pointerId] = _SwipeAirPointer(
      pointerId: pointerId,
      anchorX: normX,
      anchorY: normY,
      lastX: normX,
      lastY: normY,
      lastTimeMs: nowMs,
    );
  }

  /// Maps vertical swipe position [normY] in `AirInputMode.sliderSwipeUp` to an
  /// authentic 6-beam IR mask across [continuousAirMaskLadder] (`75..205`),
  /// returning `0b000000` when lifting past [AirInputConfig.overTopBreakNormY]
  /// (naturally triggering `215 > 205` over-top AirHold disconnect) or dropping
  /// back below the virtual IR zone (`normY > 0.85`).
  int _swipeAirMaskForNormY(double normY) {
    final topLimit = _airConfig.overTopBreakNormY;
    if (normY < topLimit || normY > 0.85) {
      return 0;
    }
    const bottomNormY = 0.60;
    final span = math.max(0.4, bottomNormY - topLimit);
    final t = ((bottomNormY - normY) / span).clamp(0.0, 0.999999);
    // Use ladder indices 1..10 (`0x03(95)..0x20(205)`) on entry/climb so the
    // very first step from `0x00(65)` is `+30 >= 25` (`sumAbs >= 25` immediately)
    // and lifting above `topLimit` cleanly transitions `>= 140 -> 215 > 205`.
    final ladderLen = continuousAirMaskLadder.length - 1; // 10 levels (1..10)
    final idx = 1 + (t * ladderLen).floor().clamp(0, ladderLen - 1);
    return continuousAirMaskLadder[idx];
  }

  /// Ensures a single swipe step from [prevMask] toward [targetMask] respects
  /// `|delta| <= 50` by recording an intermediate beam snapshot when jumping
  /// across multiple beams in one touch event.
  void _recordBridgeIfLargeJump(int prevMask, int targetMask, double nowMs, int motion) {
    if (prevMask == targetMask) return;
    final hPrev = airHeightFromMask6(prevMask, prevHeight: _lastEmittedAirHeight);
    final hTarget = airHeightFromMask6(targetMask, prevHeight: hPrev);
    if ((hTarget - hPrev).abs() <= 50) return;

    // Pick ladder rung closest to midpoint height so both halves stay <= 50.
    final midH = (hPrev + hTarget) * 0.5;
    int bestMask = 0x03;
    double bestDist = double.infinity;
    for (final m in continuousAirMaskLadder) {
      final hm = airHeightFromMask6(m, prevHeight: hPrev);
      if ((hm - hPrev).abs() <= 50 && (hTarget - hm).abs() <= 50) {
        final d = (hm - midH).abs();
        if (d < bestDist) {
          bestDist = d;
          bestMask = m;
        }
      }
    }
    _pushAirEvent(nowMs, bestMask, motion);
  }

  /// Picks an adjacent ladder mask stepped in [dir] (`+1` up / `-1` down) by
  /// `25..45` height units when a rapid oscillation occurs within the same band.
  int _stepLadderMask(int currentMask, int dir) {
    final curH = airHeightFromMask6(currentMask, prevHeight: _lastEmittedAirHeight);
    int? best;
    int bestScore = -1;
    for (final m in continuousAirMaskLadder) {
      final h = airHeightFromMask6(m, prevHeight: curH);
      final delta = h - curH;
      final absD = delta.abs();
      if (absD < 25 || absD > 45) continue;
      int score = 0;
      if ((dir > 0 && delta > 0) || (dir < 0 && delta < 0)) {
        score += 100;
      }
      score += 45 - (absD - 30).abs();
      if (score > bestScore) {
        bestScore = score;
        best = m;
      }
    }
    return best ?? (curH >= 140 ? 0x03 : 0x0C);
  }

  /// Observes a Slider `PointerMove` on the decoupled vertical Air channel.
  ///
  /// Returns `true` if a virtual Air motion pulse was triggered on this step.
  ///
  /// [aspectRatioWidthOverHeight] converts normalized `dx` vs `dy` into physical
  /// proportions for the elevation cone gate (`|dy_px| > 1.192 * |dx_px|`).
  bool observeSliderPointerMove({
    required int pointerId,
    required double normX,
    required double normY,
    double aspectRatioWidthOverHeight = 3.5,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    final track = _swipePointers[pointerId];
    if (track == null) {
      observeSliderPointerDown(
        pointerId: pointerId,
        normX: normX,
        normY: normY,
        timestampMs: nowMs,
      );
      return false;
    }

    bool triggeredAir = false;
    if (_airMode == AirInputMode.sliderSwipeUp) {
      final dtSec = math.max(0.001, (nowMs - track.lastTimeMs) / 1000.0);
      final stepDy = normY - track.lastY;
      final instVy = stepDy / dtSec; // negative = moving upward
      track.smoothedVy = track.smoothedVy == 0.0
          ? instVy
          : (0.65 * instVy + 0.35 * track.smoothedVy);

      // Reset anchor on vertical direction reversal (extremum re-anchoring for
      // continuous Air-Action up/down oscillation without lifting finger).
      if (track.state == _SwipeAirState.ground) {
        if (stepDy > 0.01 && normY > track.anchorY) {
          track.anchorY = normY;
          track.anchorX = normX;
        }
      } else {
        // In V_AIR_RAISED: track local peak/trough anchor when motion reverses.
        if (stepDy > 0.005 && track.smoothedVy < 0) {
          track.anchorY = track.lastY;
          track.anchorX = track.lastX;
        } else if (stepDy < -0.005 && track.smoothedVy > 0) {
          track.anchorY = track.lastY;
          track.anchorX = track.lastX;
        }
      }

      final totalDy = normY - track.anchorY;
      final totalDxPhysical = (normX - track.anchorX) * aspectRatioWidthOverHeight;

      // Elevation cone gate (Spec Iron Rule 3): |dy| > 1.192 * |dx_physical|.
      final insideUpCone = totalDy.abs() >
          totalDxPhysical.abs() * _airConfig.elevationConeSlope;
      final insideActionCone = totalDy.abs() > totalDxPhysical.abs();

      // Zero artificial retrigger cooldown (authentic `0x00c52010` semantics).
      if (track.state == _SwipeAirState.ground) {
        if (insideUpCone &&
            totalDy <= -_airConfig.swipeUpDistanceRatio &&
            instVy <= -_airConfig.minSwipeUpVelocity) {
          final prevMask = track.airMask6;
          final targetMask = normY < _airConfig.overTopBreakNormY
              ? 0
              : _swipeAirMaskForNormY(normY);
          track.state = _SwipeAirState.airRaised;
          track.lastAirTriggerMs = nowMs;
          track.anchorY = normY;
          track.anchorX = normX;
          if (normY < _airConfig.overTopBreakNormY) {
            // Swept straight over top in one event: cross upper beam first, then 0b000000.
            _pushAirEvent(nowMs, 0x30, 1);
            track.airMask6 = 0;
            _pulseTailAirMask6 = 0;
            _pulseTailUntilMs = 0.0;
          } else {
            _recordBridgeIfLargeJump(prevMask, targetMask, nowMs, 1);
            track.airMask6 = targetMask;
            _pulseTailAirMask6 = targetMask;
            _pulseTailUntilMs = nowMs + _airConfig.motionPulseMs;
          }
          _triggerMotionPulse(1, nowMs);
          triggeredAir = true;
          _recordAirTransition(nowMs);
          notifyListeners();
        } else if (insideUpCone &&
            totalDy >= _airConfig.swipeDownDistanceRatio &&
            instVy >= _airConfig.minSwipeDownVelocity) {
          track.lastAirTriggerMs = nowMs;
          track.anchorY = normY;
          track.anchorX = normX;
          // Emit real lower-beam crossing `0x03 (h=95, delta=+30)` so 6-beam IR
          // `sumAbs >= 25` registers authentically without spike filtering.
          _pulseTailAirMask6 = 0x03;
          _pulseTailUntilMs = nowMs + _airConfig.motionPulseMs;
          _triggerMotionPulse(-1, nowMs);
          triggeredAir = true;
          _recordAirTransition(nowMs);
          notifyListeners();
        }
      } else {
        // V_AIR_RAISED: continuous 6-beam height mapping.
        // Stationary hold keeps exact same `airMask6` (`sumAbs == 0`, zero fake pulses).
        // Pushing past `overTopBreakNormY` emits `0b000000` -> `215 > 205` over-top break!
        final prevMask = track.airMask6;
        if (normY < _airConfig.overTopBreakNormY) {
          if (prevMask != 0) {
            // Ensure high beam (`>= 140`) preceded `0b000000` so judge sees `215 > 205`.
            final prevH = airHeightFromMask6(prevMask, prevHeight: _lastEmittedAirHeight);
            if (prevH < 140) {
              _pushAirEvent(nowMs, 0x30, 1);
            }
            track.airMask6 = 0;
            _pulseTailAirMask6 = 0;
            _pulseTailUntilMs = 0.0;
            _triggerMotionPulse(1, nowMs);
            _recordAirTransition(nowMs);
            notifyListeners();
          }
        } else if (normY > 0.85 && stepDy > 0.01) {
          track.state = _SwipeAirState.ground;
          track.airMask6 = 0;
          _pulseTailAirMask6 = 0;
          _pulseTailUntilMs = 0.0;
          if (prevMask != 0) {
            _triggerMotionPulse(-1, nowMs);
          }
          _recordAirTransition(nowMs);
          notifyListeners();
        } else {
          int nextMask = _swipeAirMaskForNormY(normY);
          if (insideActionCone &&
              totalDy >= _airConfig.swipeDownDistanceRatio &&
              instVy >= _airConfig.minSwipeDownVelocity) {
            track.lastAirTriggerMs = nowMs;
            track.anchorY = normY;
            track.anchorX = normX;
            final hPrev = airHeightFromMask6(prevMask, prevHeight: _lastEmittedAirHeight);
            final hNext = airHeightFromMask6(nextMask, prevHeight: hPrev);
            if ((hNext - hPrev).abs() < 25) {
              nextMask = _stepLadderMask(prevMask, -1);
            }
            _recordBridgeIfLargeJump(prevMask, nextMask, nowMs, -1);
            track.airMask6 = nextMask;
            _pulseTailAirMask6 = nextMask;
            _pulseTailUntilMs = nowMs + _airConfig.motionPulseMs;
            _triggerMotionPulse(-1, nowMs);
            triggeredAir = true;
            _recordAirTransition(nowMs);
            notifyListeners();
          } else if (insideActionCone &&
              totalDy <= -_airConfig.swipeDownDistanceRatio &&
              instVy <= -_airConfig.minSwipeUpVelocity) {
            track.lastAirTriggerMs = nowMs;
            track.anchorY = normY;
            track.anchorX = normX;
            final hPrev = airHeightFromMask6(prevMask, prevHeight: _lastEmittedAirHeight);
            final hNext = airHeightFromMask6(nextMask, prevHeight: hPrev);
            if ((hNext - hPrev).abs() < 25) {
              nextMask = _stepLadderMask(prevMask, 1);
            }
            _recordBridgeIfLargeJump(prevMask, nextMask, nowMs, 1);
            track.airMask6 = nextMask;
            _pulseTailAirMask6 = nextMask;
            _pulseTailUntilMs = nowMs + _airConfig.motionPulseMs;
            _triggerMotionPulse(1, nowMs);
            triggeredAir = true;
            _recordAirTransition(nowMs);
            notifyListeners();
          } else if (nextMask != prevMask && stepDy.abs() > 1e-4) {
            final dir = stepDy < 0 ? 1 : -1;
            _recordBridgeIfLargeJump(prevMask, nextMask, nowMs, dir);
            track.airMask6 = nextMask;
            _recordAirTransition(nowMs);
            notifyListeners();
          }
        }
      }
    }

    track.lastX = normX;
    track.lastY = normY;
    track.lastTimeMs = nowMs;
    return triggeredAir;
  }

  /// Observes a Slider `PointerUp` / `PointerCancel` on the vertical Air channel.
  void observeSliderPointerUp({
    required int pointerId,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    final removed = _swipePointers.remove(pointerId);
    if (removed != null && removed.state == _SwipeAirState.airRaised) {
      _recordAirTransition(nowMs);
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // Mode C: AirInputMode.usbHid (external USB-HID peripheral adapter)
  // ---------------------------------------------------------------------------

  /// Standardized USB-HID raw state update (`specs/touch_air_controller.md` §2.4).
  void updateUsbHidRawState({
    required int sliderMask32,
    required int airMask6,
    Uint8List? cellPressures32,
    bool isArcadeRtlOrder = false,
    List<int>? airBitPermutation6,
    int? explicitAirMotion,
    GroundSliderEngine? sliderEngine,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();

    int normalizedSlider = sliderMask32 & 0xFFFFFFFF;
    if (isArcadeRtlOrder) {
      normalizedSlider = GroundSliderEngine.flipMask32Rtl(normalizedSlider);
    }

    int normalizedAir = airMask6 & 0x3F;
    if (airBitPermutation6 != null && airBitPermutation6.length >= 6) {
      int permuted = 0;
      for (int i = 0; i < 6; i++) {
        if ((normalizedAir & (1 << i)) != 0) {
          permuted |= (1 << airBitPermutation6[i].clamp(0, 5));
        }
      }
      normalizedAir = permuted & 0x3F;
    }

    _hidSliderMask32 = normalizedSlider;
    _hidAirMask6 = normalizedAir;

    if (explicitAirMotion != null && explicitAirMotion != 0) {
      _triggerMotionPulse(explicitAirMotion.clamp(-1, 1), nowMs);
    } else {
      final derived = _hidCentroidEstimator.update(normalizedAir);
      if (derived != 0) {
        _triggerMotionPulse(derived, nowMs, durationMs: _airConfig.irMotionPulseMs);
      }
    }

    sliderEngine?.setExternalHidSliderMask(
      _hidSliderMask32,
      pressures32: cellPressures32,
      timestampMs: nowMs,
    );
    _recordAirTransition(nowMs);
    notifyListeners();
  }

  /// Ingests a raw binary USB-HID packet and optionally forwards its 32-bit
  /// slider bitmask into [sliderEngine].
  UsbHidPacket? ingestUsbHidReport(
    Uint8List bytes, {
    GroundSliderEngine? sliderEngine,
    bool isArcadeRtlOrder = false,
    double? timestampMs,
  }) {
    final packet = _hidAdapter.parseReport(
      bytes,
      previousSliderMask32: _hidSliderMask32,
      isArcadeRtlOrder: isArcadeRtlOrder,
    );
    if (packet == null) return null;
    updateUsbHidRawState(
      sliderMask32: packet.sliderMask32,
      airMask6: packet.airMask6,
      cellPressures32: packet.sliderIntensities32,
      explicitAirMotion: packet.airMotion,
      sliderEngine: sliderEngine,
      timestampMs: timestampMs,
    );
    return packet;
  }

  /// Convenience structured ingestion alias.
  void ingestUsbHidState({
    required int sliderMask32,
    required int airMask6,
    int? airMotion,
    GroundSliderEngine? sliderEngine,
    double? timestampMs,
  }) {
    updateUsbHidRawState(
      sliderMask32: sliderMask32,
      airMask6: airMask6,
      explicitAirMotion: airMotion,
      sliderEngine: sliderEngine,
      timestampMs: timestampMs,
    );
  }

  // ---------------------------------------------------------------------------
  // External Wi-Fi Wireless Controller & Desktop Keyboard Air
  // ---------------------------------------------------------------------------

  /// Injects 6-bit Air state received from a LAN wireless controller.
  void setExternalWirelessAir(
    int airMask6, {
    int? airMotion,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    final masked = airMask6 & 0x3F;
    _wirelessAirMask6 = masked;

    if (airMotion != null && airMotion != 0) {
      _triggerMotionPulse(airMotion.clamp(-1, 1), nowMs);
    } else {
      final derived = _wirelessCentroidEstimator.update(masked);
      if (derived != 0) {
        _triggerMotionPulse(derived, nowMs, durationMs: _airConfig.irMotionPulseMs);
      }
    }
    _recordAirTransition(nowMs);
    notifyListeners();
  }

  /// Updates desktop keyboard Air keys (`Space`, `ArrowUp` -> Air Up;
  /// `ArrowDown` -> Air Down). Returns true if the key is handled.
  bool setKeyboardKeyState(
    LogicalKeyboardKey key,
    bool isDown, {
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.arrowUp) {
      if (_keyAirUpDown == isDown) return true;
      _keyAirUpDown = isDown;
      if (isDown) {
        // Real 6-beam progression `0x00(65) -> 0x03(95,+30) -> 0x0C(140,+45)`
        // (never spikes `+75` into `0x3F`, and holds steadily in-zone while held).
        final prevMask = _keyAirMask6;
        if (prevMask == 0) {
          _pushAirEvent(nowMs, 0x03, 1);
          _keyAirMask6 = 0x0C;
        } else {
          _keyAirMask6 = _stepLadderMask(prevMask, 1);
        }
        _triggerMotionPulse(1, nowMs);
      } else {
        _keyAirMask6 = _keyAirDownDown ? 0x03 : 0;
      }
      _recordAirTransition(nowMs);
      notifyListeners();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_keyAirDownDown == isDown) return true;
      _keyAirDownDown = isDown;
      if (isDown) {
        _keyAirMask6 = _keyAirUpDown ? _stepLadderMask(_keyAirMask6, -1) : 0x03;
        _triggerMotionPulse(-1, nowMs);
      } else {
        _keyAirMask6 = _keyAirUpDown ? 0x0C : 0;
      }
      _recordAirTransition(nowMs);
      notifyListeners();
      return true;
    }
    return false;
  }

  bool handleKeyEvent(KeyEvent event, {double? timestampMs}) {
    if (event is KeyDownEvent) {
      return setKeyboardKeyState(event.logicalKey, true, timestampMs: timestampMs);
    } else if (event is KeyUpEvent) {
      return setKeyboardKeyState(event.logicalKey, false, timestampMs: timestampMs);
    }
    return false;
  }

  /// Returns current combined 6-bit Air sensor mask at [nowMs].
  int currentAirMask6({double? nowMs}) {
    final t = nowMs ?? _clockMsProvider();
    int mask = 0;

    // Mode A: topZone active pointers (`0..5` -> 2-beam hand footprint;
    // `< 0` or `>= 6` over-top -> `0b000000`).
    if (_airMode == AirInputMode.topZone || _topZonePointers.isNotEmpty) {
      for (final p in _topZonePointers.values) {
        mask |= topZoneMaskForSensor(p.sensorIndex);
      }
      for (int s = 0; s < airSensorCount; s++) {
        if (_topZoneSweepUntilMs[s] > t) {
          mask |= (1 << s);
        }
      }
    }

    // Mode B: active V_AIR_RAISED pointers (continuous 6-beam mask; `0b000000`
    // when pushed over-top) plus V_PULSE_TAIL for flick-and-lift compatibility.
    if (_airMode == AirInputMode.sliderSwipeUp) {
      for (final p in _swipePointers.values) {
        if (p.state == _SwipeAirState.airRaised) {
          mask |= p.airMask6;
        }
      }
      if (_pulseTailUntilMs > t) {
        mask |= _pulseTailAirMask6;
      }
    }

    // Mode C: USB-HID Air sensors.
    if (_airMode == AirInputMode.usbHid || _hidAirMask6 != 0) {
      mask |= _hidAirMask6;
    }

    // Keyboard & wireless overrides.
    mask |= _keyAirMask6;
    mask |= _wirelessAirMask6;

    return mask & 0x3F;
  }

  /// Returns current Air motion (`-1` down, `0` idle, `+1` up) at [nowMs].
  int currentAirMotion({double? nowMs}) {
    final t = nowMs ?? _clockMsProvider();
    if (_motionUntilMs > t) {
      return _latchedMotion;
    }
    return 0;
  }

  /// Consumes intra-frame 6-beam Air transitions since the last step/substep
  /// consume so rapid cross-beam sweeps and flick-and-lift pulses are preserved
  /// at 120Hz substep resolution without tripping the `|delta| > 50` spike gate.
  AirSubstepState consumeSubstepState({
    required double nowMs,
    double halfFrameMs = 1000.0 / 120.0,
  }) {
    final curMask = currentAirMask6(nowMs: nowMs);
    final curMotion = currentAirMotion(nowMs: nowMs);
    final prevMask = _lastEmittedAirMask6;
    final prevMotion = _lastEmittedAirMotion;

    int midMask = curMask;
    int midMotion = curMotion;
    bool hasTransient = false;

    if (_airEventCount > 0) {
      final lastEvTs = _airEventTimesMs[_airEventCount - 1];
      final refNow =
          (lastEvTs - nowMs).abs() <= 500.0 ? nowMs : _clockMsProvider();
      final midCutoff = refNow - halfFrameMs * 0.5;

      midMask = prevMask;
      midMotion = prevMotion;
      for (int i = 0; i < _airEventCount; i++) {
        if (_airEventTimesMs[i] <= midCutoff) {
          midMask = _airEventMasks6[i];
          midMotion = _airEventMotions[i];
        } else {
          break;
        }
      }

      // Detect any intermediate air mask/motion that would be swallowed by
      // single-point sampling (e.g. `0->beam->0` or multi-beam `0->0x03->0x0C`).
      for (int i = 0; i < _airEventCount; i++) {
        final evMask = _airEventMasks6[i];
        final evMot = _airEventMotions[i];
        if ((evMask != prevMask && evMask != curMask) ||
            (evMask != curMask && prevMask == curMask)) {
          hasTransient = true;
          if (midMask == prevMask || midMask == curMask) {
            midMask = evMask;
            midMotion = evMot;
          }
          break;
        }
      }
    }

    final hAfterMid = airHeightFromMask6(
      midMask,
      prevHeight: _lastEmittedAirHeight,
    );
    _lastEmittedAirHeight = airHeightFromMask6(curMask, prevHeight: hAfterMid);
    _lastEmittedAirMask6 = curMask;
    _lastEmittedAirMotion = curMotion;
    _airEventCount = 0;

    return AirSubstepState(
      midAirMask6: midMask & 0x3F,
      midAirMotion: midMotion.clamp(-1, 1),
      curAirMask6: curMask & 0x3F,
      curAirMotion: curMotion.clamp(-1, 1),
      hasIntraFrameTransient: hasTransient,
    );
  }

  /// Flushes intra-frame Air history when callers use legacy single-frame [step].
  void flushSubstepHistory({double? nowMs}) {
    final curMask = currentAirMask6(nowMs: nowMs);
    final curMotion = currentAirMotion(nowMs: nowMs);
    _lastEmittedAirHeight =
        airHeightFromMask6(curMask, prevHeight: _lastEmittedAirHeight);
    _lastEmittedAirMask6 = curMask;
    _lastEmittedAirMotion = curMotion;
    _airEventCount = 0;
  }

  void _recordAirTransition(double nowMs, {int? overrideMotion}) {
    final mask = currentAirMask6(nowMs: nowMs);
    final mot = overrideMotion ?? currentAirMotion(nowMs: nowMs);
    _pushAirEvent(nowMs, mask, mot);
  }

  void _pushAirEvent(double nowMs, int mask6, int motion) {
    final m = mask6 & 0x3F;
    final mot = motion.clamp(-1, 1);
    if (_airEventCount > 0 &&
        _airEventMasks6[_airEventCount - 1] == m &&
        _airEventMotions[_airEventCount - 1] == mot) {
      return;
    }
    if (_airEventCount < _maxAirEventCap) {
      _airEventTimesMs[_airEventCount] = nowMs;
      _airEventMasks6[_airEventCount] = m;
      _airEventMotions[_airEventCount] = mot;
      _airEventCount++;
    } else {
      for (int i = 1; i < _maxAirEventCap; i++) {
        _airEventTimesMs[i - 1] = _airEventTimesMs[i];
        _airEventMasks6[i - 1] = _airEventMasks6[i];
        _airEventMotions[i - 1] = _airEventMotions[i];
      }
      _airEventTimesMs[_maxAirEventCap - 1] = nowMs;
      _airEventMasks6[_maxAirEventCap - 1] = m;
      _airEventMotions[_maxAirEventCap - 1] = mot;
    }
  }

  /// Exports a 6-byte Air array (`0xFF` / `0x00`) for Brokenithm packets.
  Uint8List exportAirBytes6({double? nowMs}) {
    final mask = currentAirMask6(nowMs: nowMs);
    final out = Uint8List(airSensorCount);
    for (int i = 0; i < airSensorCount; i++) {
      out[i] = (mask & (1 << i)) != 0 ? 0xFF : 0x00;
    }
    return out;
  }

  /// Resets all active touch & latch states.
  void reset() {
    _topZonePointers.clear();
    _swipePointers.clear();
    _topZoneSweepUntilMs.fillRange(0, airSensorCount, 0.0);
    _pulseTailAirMask6 = 0;
    _pulseTailUntilMs = 0.0;
    _latchedMotion = 0;
    _motionUntilMs = 0.0;
    _keyAirUpDown = false;
    _keyAirDownDown = false;
    _keyAirMask6 = 0;
    _airEventCount = 0;
    _lastEmittedAirMask6 = 0;
    _lastEmittedAirMotion = 0;
    _lastEmittedAirHeight = 65;
    _hidCentroidEstimator.reset();
    _wirelessCentroidEstimator.reset();
    notifyListeners();
  }

  void _triggerMotionPulse(int direction, double nowMs, {double? durationMs}) {
    _latchedMotion = direction.clamp(-1, 1);
    _motionUntilMs = nowMs + (durationMs ?? _airConfig.motionPulseMs);
  }
}

/// Unified controller binding [GroundSliderEngine] and [AirInputController]
/// so gameplay loops, widgets, and wireless bridges share one frame state.
class ChuniInputCoordinator extends ChangeNotifier {
  ChuniInputCoordinator({
    GroundSliderEngine? sliderEngine,
    AirInputController? airController,
    AirInputMode initialAirMode = AirInputMode.sliderSwipeUp,
    double Function()? clockMsProvider,
  })  : slider = sliderEngine ??
            GroundSliderEngine(clockMsProvider: clockMsProvider),
        air = airController ??
            AirInputController(
              mode: initialAirMode,
              clockMsProvider: clockMsProvider,
            ) {
    slider.addListener(_forwardNotify);
    air.addListener(_forwardNotify);
  }

  final GroundSliderEngine slider;
  final AirInputController air;

  /// Exact 120Hz half-frame interval (`0.5 F@60 = 8.333333 ms`).
  static const double halfFrame60Ms = 1000.0 / 120.0;

  /// Render-frame interval threshold (`>= 12.5 ms`, e.g. 60Hz 16.67ms) at which
  /// [stepSubsteps] emits authentic arcade 60Hz dual substeps (`[-0.5F, 0.0F]`).
  static const double dualSubstepDtThresholdMs = 12.5;

  InputFrameState _lastFrame = InputFrameState.empty;
  double? _lastSubstepNowMs;

  InputFrameState get lastFrame => _lastFrame;

  /// Dispatches a Ground Slider `PointerDown` to both the ground bitmask engine
  /// and the strictly decoupled swipe-up Air recognizer.
  void onSliderPointerDown({
    required int pointerId,
    required double normX,
    required double normY,
    double pressure = 1.0,
    double radiusMajorLaneUnits = 0.0,
    double? timestampMs,
  }) {
    slider.handlePointerDown(
      pointerId: pointerId,
      normX: normX,
      normY: normY,
      pressure: pressure,
      radiusMajorLaneUnits: radiusMajorLaneUnits,
      timestampMs: timestampMs,
    );
    air.observeSliderPointerDown(
      pointerId: pointerId,
      normX: normX,
      normY: normY,
      timestampMs: timestampMs,
    );
  }

  /// Dispatches a Ground Slider `PointerMove` to both channels independently.
  void onSliderPointerMove({
    required int pointerId,
    required double normX,
    required double normY,
    double pressure = 1.0,
    double radiusMajorLaneUnits = 0.0,
    double aspectRatioWidthOverHeight = 3.5,
    double? timestampMs,
  }) {
    final airTriggered = air.observeSliderPointerMove(
      pointerId: pointerId,
      normX: normX,
      normY: normY,
      aspectRatioWidthOverHeight: aspectRatioWidthOverHeight,
      timestampMs: timestampMs,
    );
    if (airTriggered) {
      // Spec Iron Rule 4: temporarily widen horizontal exit hysteresis to 0.50.
      slider.notifyPointerAirLock(pointerId, timestampMs: timestampMs);
    }
    slider.handlePointerMove(
      pointerId: pointerId,
      normX: normX,
      normY: normY,
      pressure: pressure,
      radiusMajorLaneUnits: radiusMajorLaneUnits,
      timestampMs: timestampMs,
    );
  }

  /// Dispatches a Ground Slider `PointerUp` / `PointerCancel` to both channels.
  void onSliderPointerUp({
    required int pointerId,
    bool immediate = false,
    double? timestampMs,
  }) {
    slider.handlePointerUp(
      pointerId: pointerId,
      immediate: immediate,
      timestampMs: timestampMs,
    );
    air.observeSliderPointerUp(
      pointerId: pointerId,
      timestampMs: timestampMs,
    );
  }

  /// Dispatches a desktop `KeyEvent` to both slider and air engines.
  bool handleKeyEvent(KeyEvent event, {double? timestampMs}) {
    final s = slider.handleKeyEvent(event, timestampMs: timestampMs);
    final a = air.handleKeyEvent(event, timestampMs: timestampMs);
    return s || a;
  }

  /// Applies an incoming wireless controller frame (from [WirelessControllerServer]).
  void applyWirelessInput({
    required int sliderMask32,
    required int airMask6,
    int? airMotion,
    List<int>? sliderIntensities32,
    int? missingRisingEdgeMask32,
    double? timestampMs,
  }) {
    slider.setExternalWirelessSliderMask(
      sliderMask32,
      intensities32: sliderIntensities32,
      timestampMs: timestampMs,
    );
    if (missingRisingEdgeMask32 != null && missingRisingEdgeMask32 != 0) {
      slider.injectTransientRisingMask(
        missingRisingEdgeMask32,
        timestampMs: timestampMs,
      );
    }
    air.setExternalWirelessAir(
      airMask6,
      airMotion: airMotion,
      timestampMs: timestampMs,
    );
  }

  /// Advances decay timers and builds the merged [InputFrameState] for the judge.
  InputFrameState step({double? nowMs}) {
    final airMask = air.currentAirMask6(nowMs: nowMs);
    final airMotion = air.currentAirMotion(nowMs: nowMs);
    air.flushSubstepHistory(nowMs: nowMs);
    if (nowMs != null) {
      _lastSubstepNowMs = nowMs;
    }
    _lastFrame = slider.tick(
      nowMs: nowMs,
      airMask6: airMask,
      airMotion: airMotion,
      extraPointerCount: air.topZonePointerCount,
    );
    return _lastFrame;
  }

  /// Frozen Wave 0 120Hz input substep queue (`0x00dd9600` 60Hz dual-substep semantics).
  ///
  /// - Returns 1 item `[InputSubstep(nowMs: nowMs, ...)]` on steady 120Hz ticks
  ///   with no swallowed intra-frame transient edges.
  /// - Returns an ordered 2-item ascending queue `[nowMs - 8.333333, nowMs]` when
  ///   running at 60Hz frame cadence (`dt >= 12.5ms`) OR whenever an intra-frame
  ///   fast tap-lift (`0->1->0`), jack (`1->0->1`), cross-cell move, or rapid
  ///   cross-beam Air transition occurred since the previous step.
  List<InputSubstep> stepSubsteps({required double nowMs}) {
    final prevNow = _lastSubstepNowMs;
    final bool monotonicForward = prevNow != null && nowMs > prevNow;
    final double dtMs = monotonicForward ? (nowMs - prevNow) : 0.0;
    final bool is60HzInterval =
        monotonicForward && dtMs >= dualSubstepDtThresholdMs;

    final sliderSub = slider.consumeSubstepState(
      nowMs: nowMs,
      halfFrameMs: halfFrame60Ms,
    );
    final airSub = air.consumeSubstepState(
      nowMs: nowMs,
      halfFrameMs: halfFrame60Ms,
    );

    _lastFrame = slider.finalizeSubstepFrame(
      nowMs: nowMs,
      curSliderMask32: sliderSub.curSliderMask32,
      airMask6: airSub.curAirMask6,
      airMotion: airSub.curAirMotion,
      extraPointerCount: air.topZonePointerCount,
    );

    final bool emitDual = is60HzInterval ||
        sliderSub.hasIntraFrameTransient ||
        airSub.hasIntraFrameTransient;
    _lastSubstepNowMs = nowMs;

    if (!emitDual) {
      return <InputSubstep>[
        InputSubstep(
          nowMs: nowMs,
          sliderMask32: sliderSub.curSliderMask32,
          airMask6: airSub.curAirMask6,
          airMotion: airSub.curAirMotion,
        ),
      ];
    }

    final double firstNowMs;
    if (!monotonicForward || dtMs >= dualSubstepDtThresholdMs) {
      firstNowMs = nowMs - halfFrame60Ms;
    } else {
      final halfDt = math.min(halfFrame60Ms, dtMs * 0.5);
      firstNowMs = math.max(prevNow + 1e-3, nowMs - halfDt);
    }

    return <InputSubstep>[
      InputSubstep(
        nowMs: firstNowMs,
        sliderMask32: sliderSub.midSliderMask32,
        airMask6: airSub.midAirMask6,
        airMotion: airSub.midAirMotion,
      ),
      InputSubstep(
        nowMs: nowMs,
        sliderMask32: sliderSub.curSliderMask32,
        airMask6: airSub.curAirMask6,
        airMotion: airSub.curAirMotion,
      ),
    ];
  }

  void reset() {
    slider.resetPointers();
    air.reset();
    _lastSubstepNowMs = null;
  }

  void _forwardNotify() => notifyListeners();

  @override
  void dispose() {
    slider.removeListener(_forwardNotify);
    air.removeListener(_forwardNotify);
    super.dispose();
  }
}

/// Synthetic Air frame generated by [AutoAirSynthesizer] when `settings.autoAir`
/// is active (`autoAir == true && autoPlay == false`).
class AutoAirFrame {
  const AutoAirFrame({
    required this.airMask6,
    required this.airMotion,
    required this.airDirection,
    required this.visualAirMask6,
    required this.visualAirMotion,
    required this.isActive,
  });

  /// 6-bit infrared beam mask (`0..0x3F`) fed to `ChuniJudgeSession.step`.
  final int airMask6;

  /// Motion impulse (`-1` down, `0` steady/idle, `+1` up) fed to judge.
  final int airMotion;

  /// Semantic direction of the active/triggered Air note.
  final AirDirection airDirection;

  /// Latched 6-bit bezel LED mask (120ms visual trail) for `ChuniInputSurface`.
  final int visualAirMask6;

  /// Latched bezel direction (`-1`, `0`, `+1`) for `ChuniInputSurface`.
  final int visualAirMotion;

  /// Whether Auto-Air currently owns a live trigger or active Air-Hold.
  final bool isActive;

  static const AutoAirFrame idle = AutoAirFrame(
    airMask6: 0,
    airMotion: 0,
    airDirection: AirDirection.none,
    visualAirMask6: 0,
    visualAirMotion: 0,
    isActive: false,
  );
}

/// Real-time Auto-Air signal synthesizer upgraded for the authentic `chusanApp.exe`
/// 6-beam IR state machine (`0x00c52527..0x00c52da0`) and compatible with both
/// Native Rust FFI (`chuni-session`) and pure Dart fallback (`DartJudgeSession`).
///
/// Guarantees 0 MISS and 100% `JHV` (`JUSTICE CRITICAL`) across 60Hz, 120Hz,
/// and jittery cadences while leaving ground `sliderMask32` 100% player-controlled:
/// - Synthesizes genuine cross-beam 6-bit mask step sequences for `AirUp`,
///   `AirDown`, `AirAction`, playable `AirCrush` (`ALD`), and `AirHold`/`AirSlide`
///   starts with every adjacent step strictly obeying `25 <= |delta| <= 50`
///   (never zeroed by the `|delta| > 50` spike filter, immediately achieving
///   `sumAbs >= 25` inside the `100ms` `LOG` window to activate `mode 6` & `armed`).
/// - Maintains steady in-zone beams (`75 <= h <= 205`, never `65` or `215`)
///   throughout `AirHold`/`AirSlide` bodies.
/// - Clears beams to `0b000000` during idle gaps so `DIS_LOG/DIS_LIMIT` bad-beam
///   auto-disable can never be tripped.
class AutoAirSynthesizer {
  AutoAirSynthesizer({
    required List<ChartNote> notes,
    this.visualTrailMs = 120.0,
    this.releaseGuardLookaheadMs = 295.0,
  }) : _airNotes = notes.where((n) => n.isAirNote).toList()
          ..sort((a, b) {
            final cmp = a.timeMs.compareTo(b.timeMs);
            return cmp != 0 ? cmp : a.id.compareTo(b.id);
          }) {
    for (final n in _airNotes) {
      if (n.isDecorativeAirCrush) continue;
      if (n.isAirCrush) {
        final ticks = _playableTicksOf(n);
        if (ticks.isNotEmpty) {
          _ladderNotes.add(_AutoLadderEntry(note: n, ticks: ticks));
        }
      } else if (n.type == NoteType.airHold) {
        _holdNotes.add(_AutoHoldEntry(note: n, ticks: _playableTicksOf(n)));
      } else if (isAirUpType(n.type)) {
        _upNotes.add(n);
      } else if (isAirDownType(n.type)) {
        _downNotes.add(n);
      } else if (n.type == NoteType.airAction) {
        _actionNotes.add(n);
      }
    }

    // If an `AHD`/`ASD` carries `hasEndAction == true` without an explicit
    // separate `NoteType.airAction` at its end timestamp, synthesize an internal
    // action target so `AirHoldSlideState.actions` always receives `sumAbs >= 25`.
    bool addedSyntheticAction = false;
    for (final h in _holdNotes) {
      if (!h.note.hasEndAction) continue;
      final endMs = h.note.effectiveEndMs;
      final alreadyExists = _actionNotes.any(
        (a) => (a.timeMs - endMs).abs() <= 2.0,
      );
      if (!alreadyExists) {
        _actionNotes.add(
          ChartNote(
            id: -1000000 - h.note.id,
            type: NoteType.airAction,
            lane: h.note.lane,
            width: h.note.width,
            timeMs: endMs,
            airDirection: AirDirection.up,
            parentNoteId: h.note.id,
          ),
        );
        addedSyntheticAction = true;
      }
    }
    if (addedSyntheticAction) {
      _actionNotes.sort((a, b) {
        final cmp = a.timeMs.compareTo(b.timeMs);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    }
  }

  factory AutoAirSynthesizer.fromChart(CompiledChart chart) {
    return AutoAirSynthesizer(notes: chart.notes);
  }

  static List<double> _playableTicksOf(ChartNote note) {
    if (note.progJudgeTicks.isNotEmpty) {
      final out = <double>[];
      for (final tk in note.progJudgeTicks) {
        if (tk.isJudge) {
          out.add(tk.timeMs);
        }
      }
      if (out.isNotEmpty) {
        out.sort();
        return out;
      }
    }
    if (note.tickTimesMs.isEmpty) return const <double>[];
    final sorted = List<double>.of(note.tickTimesMs)..sort();
    return sorted;
  }

  // Authentic `chusanApp.exe` 6-beam IR mask palette (all heights in [75, 205]):
  // First 11 entries are contiguous 1-or-2-beam arcade masks; remaining 6 entries
  // provide monotonic superset/subset bridges with identical `25 <= |delta| <= 45`
  // guarantees for zero cross-talk under both authentic and legacy engines.
  static const List<int> _authenticMaskPalette = <int>[
    0x01, // 75
    0x03, // 95
    0x02, // 110
    0x06, // 120
    0x04, // 130
    0x0C, // 140
    0x08, // 150
    0x18, // 160
    0x10, // 170
    0x30, // 185
    0x20, // 205
    0x07, // 110
    0x0F, // 120
    0x1F, // 130
    0x3F, // 140
    0x3C, // 160
    0x38, // 170
  ];

  // Timing constants derived from authentic CHUNITHM JudgeTiming.ini windows:
  // - LOG window: 6F@60 = 12F@120 = 100.0ms (sumAbs >= 25 persists for 100ms)
  // - AirUp:     FAST_JHV=0F (LOG carries early trigger <=72ms into dt>=0 JHV), LATE_JHV=+9F/+12F
  // - AirDown:   FAST_JHV=-6F (-100ms), LATE_JHV=+6F/+9F
  // - AirAction: FAST_JHV=-6F (-100ms), LATE_JHV=+6F (+100ms)
  // - AirHold:   OFFSET=-0.5F (-8.333ms), KEEP_JHV=12F (200ms), armed gate
  // - AirCrush:  ±16F (±266.67ms), mode 6 motion (`sumAbs >= 25`), JHV or MISS
  static const double _jcSafeLeadMs = 92.0;
  static const double _upFastDangerMaxMs = 175.0;
  static const double _downActionFastDangerMaxMs = 275.0;
  static const double _preTriggerOutsideActionMs = 276.0;
  static const double _clusterEpsMs = 1.0;
  static const double _burstStepBudgetMs = 34.0;
  static const double _burstTargetLateSlackMs = 45.0;
  static const double _burstMaxLeadMs = 72.0;
  static const double _airHoldOffsetMs = -1000.0 / 120.0;
  static const double _ladderRepulseIntervalMs = 45.0;

  final List<ChartNote> _airNotes;
  final List<ChartNote> _upNotes = <ChartNote>[];
  final List<ChartNote> _downNotes = <ChartNote>[];
  final List<ChartNote> _actionNotes = <ChartNote>[];
  final List<_AutoHoldEntry> _holdNotes = <_AutoHoldEntry>[];
  final List<_AutoLadderEntry> _ladderNotes = <_AutoLadderEntry>[];

  final double visualTrailMs;
  final double releaseGuardLookaheadMs;

  final Set<int> _fallbackTriggeredIds = <int>{};
  final Set<int> _armedHoldIds = <int>{};
  final Set<int> _preArmedHoldIds = <int>{};
  final Map<int, int> _ladderNextTickIdx = <int, int>{};

  int _prevAirMask6 = 0;
  int _simHandHeight = 65;
  double _lastAirPresentMs = -1e9;
  double _lastMotionEmitMs = -1e9;
  double _idleCarryStartMs = -1e9;
  int _visualAirMask6 = 0;
  int _visualAirMotion = 0;
  double _visualUntilMs = -1e9;
  AirDirection _lastDirection = AirDirection.none;

  int get airNoteCount => _airNotes.length;

  /// Current mirrored authentic `chusanApp.exe` hand height (`65..215`).
  int get simulatedHandHeight => _simHandHeight;

  static bool isAirUpType(NoteType type) =>
      type == NoteType.airUp ||
      type == NoteType.airUpLeft ||
      type == NoteType.airUpRight;

  static bool isAirDownType(NoteType type) =>
      type == NoteType.airDown ||
      type == NoteType.airDownLeft ||
      type == NoteType.airDownRight;

  static AirDirection directionForNote(ChartNote note) {
    if (note.airDirection != AirDirection.none) return note.airDirection;
    return switch (note.type) {
      NoteType.airUp => AirDirection.up,
      NoteType.airUpLeft => AirDirection.upLeft,
      NoteType.airUpRight => AirDirection.upRight,
      NoteType.airDown => AirDirection.down,
      NoteType.airDownLeft => AirDirection.downLeft,
      NoteType.airDownRight => AirDirection.downRight,
      NoteType.airHold => AirDirection.up,
      NoteType.airAction => AirDirection.up,
      _ => AirDirection.none,
    };
  }

  /// Resets internal trigger memory & simulated IR hand height (call on seek /
  /// A-B loop jump / restart).
  void reset() {
    _fallbackTriggeredIds.clear();
    _armedHoldIds.clear();
    _preArmedHoldIds.clear();
    _ladderNextTickIdx.clear();
    _prevAirMask6 = 0;
    _simHandHeight = 65;
    _lastAirPresentMs = -1e9;
    _lastMotionEmitMs = -1e9;
    _idleCarryStartMs = -1e9;
    _visualAirMask6 = 0;
    _visualAirMotion = 0;
    _visualUntilMs = -1e9;
    _lastDirection = AirDirection.none;
  }

  bool _isImpulsePending(ChartNote note, Set<int>? completedNoteIds) {
    if (note.id < 0 || completedNoteIds == null) {
      return !_fallbackTriggeredIds.contains(note.id);
    }
    return !completedNoteIds.contains(note.id);
  }

  static int _highestBitIndex(int mask6) {
    final m = mask6 & 0x3F;
    for (int b = 5; b >= 0; b--) {
      if ((m & (1 << b)) != 0) return b;
    }
    return -1;
  }

  /// Selects a 6-bit IR mask whose authentic height transition from
  /// `_simHandHeight` strictly satisfies `25 <= |delta| <= 50` (specifically
  /// `25..45`, never zeroed by the `|delta| > 50` spike filter and immediately
  /// achieving `sumAbs >= 25` in 1 step!) while staying inside `75 <= h <= 205`
  /// (or cleanly dropping `95/110 -> 65` when [allowDropToZero] is true).
  int _pickAuthenticMotionMask({
    required int preferredDir,
    bool allowDropToZero = false,
    bool avoidFallingBits = false,
    bool avoidRisingBits = false,
  }) {
    final curH = _simHandHeight;
    final prevM = _prevAirMask6 & 0x3F;

    if (allowDropToZero && prevM != 0 && curH >= 90 && curH <= 115) {
      // `0x03(95)/0x02(110)/0x07(110) -> 0x00(65)`: delta = -30..-45 (`|delta|<=50`,
      // `sumAbs>=25`, zero `airRising`, immediate idle beam clearance!).
      return 0;
    }

    final prevHi = _highestBitIndex(prevM);
    int bestMask = 0x03;
    int bestScore = -1000000;

    for (int i = 0; i < _authenticMaskPalette.length; i++) {
      final m = _authenticMaskPalette[i];
      if (m == prevM) continue;
      final h = AirInputController.airHeightFromMask6(m, prevHeight: curH);
      if (h < 75 || h > 205) continue;
      final delta = h - curH;
      final absD = delta.abs();
      if (absD < 25 || absD > 50) continue;

      int score = 0;
      if (absD <= 45) {
        score += 40;
      }
      if ((preferredDir > 0 && delta > 0) || (preferredDir < 0 && delta < 0)) {
        score += 100;
      } else if (preferredDir == 0) {
        score += 50;
      }

      final mHi = _highestBitIndex(m);
      if (avoidFallingBits) {
        if ((prevM & ~m) == 0) score += 90;
        if (mHi >= prevHi) score += 30;
      }
      if (avoidRisingBits) {
        if ((m & ~prevM) == 0) score += 90;
        if (mHi <= prevHi) score += 30;
      }

      // Prefer clean 1-or-2-beam arcade masks (`i < 11`).
      if (i < 11) {
        score += 20;
      }
      // Prefer sub-140 / mid-zone heights so idle drops settle at 65 and both
      // upward & downward next steps have maximum headroom.
      if (h >= 95 && h <= 130) {
        score += 16;
      } else if (h >= 140 && h <= 170) {
        score += 10;
      }
      // Rotate bits cleanly to avoid dwelling on a single beam (`DIS_LOG`).
      if ((m & prevM) == 0) {
        score += 10;
      }
      score -= (absD - 32).abs();

      if (score > bestScore) {
        bestScore = score;
        bestMask = m;
      }
    }

    return bestMask;
  }

  /// Computes how early (`0.._burstMaxLeadMs`, strictly `< LOG = 100ms`) the
  /// earliest unjudged cluster in [sortedNotes] should begin draining.
  double _computeBurstLeadMs(
    List<ChartNote> sortedNotes,
    double nowMs,
    Set<int>? completedNoteIds,
    double lateRecoverMs,
  ) {
    double? firstClusterMs;
    double lastClusterMs = 0.0;
    int clusterCount = 0;
    double maxLead = 0.0;

    for (final note in sortedNotes) {
      if (!_isImpulsePending(note, completedNoteIds)) continue;
      if (note.timeMs < nowMs - lateRecoverMs) continue;
      if (firstClusterMs == null) {
        if (note.timeMs <= nowMs) return 0.0;
        if (note.timeMs > nowMs + _burstMaxLeadMs) return 0.0;
        firstClusterMs = note.timeMs;
        lastClusterMs = note.timeMs;
        clusterCount = 1;
        continue;
      }
      if (note.timeMs - firstClusterMs > 320.0) break;
      if ((note.timeMs - lastClusterMs).abs() <= _clusterEpsMs) continue;
      lastClusterMs = note.timeMs;
      clusterCount++;
      final neededStart = lastClusterMs +
          _burstTargetLateSlackMs -
          (clusterCount - 1) * _burstStepBudgetMs;
      final lead = firstClusterMs - neededStart;
      if (lead > maxLead) {
        maxLead = lead;
      }
    }
    return maxLead.clamp(0.0, _burstMaxLeadMs);
  }

  List<ChartNote> _collectEarliestDueCluster(
    List<ChartNote> sortedNotes,
    double nowMs,
    Set<int>? completedNoteIds, {
    required double lateRecoverMs,
    required double leadMs,
  }) {
    double? targetMs;
    final cluster = <ChartNote>[];
    for (final note in sortedNotes) {
      if (!_isImpulsePending(note, completedNoteIds)) continue;
      if (note.timeMs < nowMs - lateRecoverMs) continue;
      if (note.timeMs > nowMs + leadMs) break;
      if (targetMs == null) {
        targetMs = note.timeMs;
        cluster.add(note);
      } else if ((note.timeMs - targetMs).abs() <= _clusterEpsMs) {
        cluster.add(note);
      } else {
        break;
      }
    }
    return cluster;
  }

  /// Computes the synthetic 6-beam IR Air state at [nowMs] (judge timeline ms).
  AutoAirFrame step({
    required double nowMs,
    Set<int>? completedNoteIds,
  }) {
    if (_airNotes.isEmpty) {
      return AutoAirFrame.idle;
    }

    // 1. Scan active `AirHold` / `AirSlide` spans and playable `AirCrush` (`ALD`).
    bool holdWantsAir = false;
    bool urgentHoldNeed = false;
    bool holdHeadInDanger = false;
    bool upcomingHoldSoon = false;
    double? earliestHoldHeadDangerMs;
    _AutoHoldEntry? dueHoldStart;

    for (final entry in _holdNotes) {
      final note = entry.note;
      final ticks = entry.ticks;
      final lastTick = ticks.isNotEmpty ? ticks.last : note.effectiveEndMs;
      final endMs = math.max(note.effectiveEndMs, lastTick);
      final isCompleted =
          completedNoteIds != null && completedNoteIds.contains(note.id);
      final isArmed = _armedHoldIds.contains(note.id);

      if (!isCompleted && !isArmed) {
        final dt = note.timeMs - nowMs;
        if (!note.omitHeadJudge &&
            dt > _jcSafeLeadMs &&
            dt <= _downActionFastDangerMaxMs) {
          holdHeadInDanger = true;
          if (earliestHoldHeadDangerMs == null ||
              note.timeMs < earliestHoldHeadDangerMs) {
            earliestHoldHeadDangerMs = note.timeMs;
          }
        }
      }

      if (note.timeMs > nowMs && note.timeMs <= nowMs + 120.0) {
        upcomingHoldSoon = true;
      }

      if (nowMs >= note.timeMs && nowMs <= endMs + 25.0) {
        final hasUnits = !note.omitHeadJudge || ticks.isNotEmpty || note.hasEndAction;
        if (hasUnits) {
          holdWantsAir = true;
        }
        if (!isArmed && !isCompleted) {
          // Every `AirHold`/`AirSlide` start requires `sumAbs >= 25` to judge its
          // initial AirUp head AND latch `armed = true` (even on back-to-back holds!).
          final recentMotionStillInLog =
              ((nowMs - _lastMotionEmitMs) <= 95.0 ||
                  _preArmedHoldIds.contains(note.id)) &&
              _prevAirMask6 != 0 &&
              _simHandHeight >= 75 &&
              _simHandHeight <= 205;
          if (recentMotionStillInLog) {
            _armedHoldIds.add(note.id);
          } else {
            dueHoldStart ??= entry;
          }
        }
        if (!note.omitHeadJudge &&
            !isCompleted &&
            nowMs >= note.timeMs + 85.0 &&
            nowMs <= note.timeMs + 260.0) {
          urgentHoldNeed = true;
        }
        for (final tk in ticks) {
          final effTick = tk + _airHoldOffsetMs;
          if (nowMs >= effTick + 145.0 &&
              nowMs <= effTick + 220.0 &&
              _lastAirPresentMs < effTick - 180.0) {
            urgentHoldNeed = true;
            break;
          }
        }
      }
    }

    // Playable `AirCrush` (`ALD`): authentic engine evaluates every tick via
    // `JudgeAirChecker(type=7 -> mode 6)` requiring motion (`sumAbs >= 25`)!
    bool ladderActive = false;
    bool dueLadderMotion = false;
    bool urgentLadderMotion = false;

    for (final entry in _ladderNotes) {
      final ticks = entry.ticks;
      if (ticks.isEmpty) continue;
      final firstTick = ticks.first;
      final lastTick = math.max(entry.note.effectiveEndMs, ticks.last);
      if (nowMs >= firstTick && nowMs <= lastTick + 35.0) {
        ladderActive = true;
        int nextIdx = _ladderNextTickIdx[entry.note.id] ?? 0;
        while (nextIdx < ticks.length && ticks[nextIdx] < nowMs - 240.0) {
          nextIdx++;
        }
        _ladderNextTickIdx[entry.note.id] = nextIdx;
        if (nextIdx < ticks.length) {
          final nextTk = ticks[nextIdx];
          if (nowMs >= nextTk - 8.0) {
            if (_prevAirMask6 == 0 ||
                (nowMs - _lastMotionEmitMs) >= _ladderRepulseIntervalMs) {
              dueLadderMotion = true;
            }
            if (nowMs >= nextTk + 150.0 &&
                _lastMotionEmitMs < nextTk - 240.0) {
              urgentLadderMotion = true;
            }
          }
        }
      } else if (firstTick > nowMs && firstTick <= nowMs + 100.0) {
        upcomingHoldSoon = true;
      }
    }

    // 2. Compute burst pre-drain lead times and scan early danger zones.
    final upBurstLead =
        _computeBurstLeadMs(_upNotes, nowMs, completedNoteIds, 340.0);
    final downBurstLead =
        _computeBurstLeadMs(_downNotes, nowMs, completedNoteIds, 260.0);
    final actionBurstLead =
        _computeBurstLeadMs(_actionNotes, nowMs, completedNoteIds, 260.0);

    double? earliestUpcomingActionDangerOrNearMs;
    bool actionInDanger = false;
    bool upcomingDownOrActionSoon = false;
    bool upInDanger = false;
    bool downInDanger = false;

    for (final note in _actionNotes) {
      if (!_isImpulsePending(note, completedNoteIds)) continue;
      final dt = note.timeMs - nowMs;
      if (dt <= 0.0) continue;
      if (dt <= releaseGuardLookaheadMs) {
        upcomingDownOrActionSoon = true;
      }
      if (dt > _jcSafeLeadMs && dt <= _downActionFastDangerMaxMs) {
        actionInDanger = true;
        if (earliestUpcomingActionDangerOrNearMs == null ||
            note.timeMs < earliestUpcomingActionDangerOrNearMs) {
          earliestUpcomingActionDangerOrNearMs = note.timeMs;
        }
      }
      if (dt > releaseGuardLookaheadMs) break;
    }

    for (final note in _downNotes) {
      if (!_isImpulsePending(note, completedNoteIds)) continue;
      final dt = note.timeMs - nowMs;
      if (dt <= 0.0) continue;
      if (dt <= releaseGuardLookaheadMs) {
        upcomingDownOrActionSoon = true;
      }
      if (dt > _jcSafeLeadMs && dt <= _downActionFastDangerMaxMs) {
        downInDanger = true;
      }
      if (dt > 360.0) break;
    }

    for (final note in _upNotes) {
      if (!_isImpulsePending(note, completedNoteIds)) continue;
      final dt = note.timeMs - nowMs;
      if (dt <= 0.0) continue;
      if (dt > _jcSafeLeadMs && dt <= _upFastDangerMaxMs) {
        upInDanger = true;
      }
      if (dt > _upFastDangerMaxMs) break;
    }

    double? earliestDartSensitiveMs = earliestUpcomingActionDangerOrNearMs;
    if (earliestHoldHeadDangerMs != null &&
        (earliestDartSensitiveMs == null ||
            earliestHoldHeadDangerMs < earliestDartSensitiveMs)) {
      earliestDartSensitiveMs = earliestHoldHeadDangerMs;
    }

    // Pre-fire lead (strictly <= 72ms < LOG 100ms) when an AirDown/AirUp precedes
    // a trailing AirAction (180..280ms later) or when an idle AirDown precedes an
    // AirUp right at 166.7ms.
    double extraDownLead = 0.0;
    double extraUpLead = 0.0;
    if (!actionInDanger && !holdHeadInDanger) {
      for (final dNote in _downNotes) {
        if (!_isImpulsePending(dNote, completedNoteIds)) continue;
        final dtD = dNote.timeMs - nowMs;
        if (dtD <= 0.0 || dtD > _burstMaxLeadMs) {
          if (dtD > _burstMaxLeadMs) break;
          continue;
        }
        bool needsPreFire = false;
        for (final aNote in _actionNotes) {
          if (!_isImpulsePending(aNote, completedNoteIds)) continue;
          final gap = aNote.timeMs - dNote.timeMs;
          if (gap > 180.0 &&
              gap <= 280.0 &&
              (aNote.timeMs - nowMs) > _preTriggerOutsideActionMs) {
            needsPreFire = true;
            break;
          }
          if (gap > 280.0) break;
        }
        if (!needsPreFire && _prevAirMask6 == 0 && dtD <= 18.0) {
          for (final uNote in _upNotes) {
            if (!_isImpulsePending(uNote, completedNoteIds)) continue;
            final gap = uNote.timeMs - dNote.timeMs;
            if (gap >= 158.0 &&
                gap <= 178.0 &&
                (uNote.timeMs - nowMs) > _upFastDangerMaxMs) {
              needsPreFire = true;
              break;
            }
            if (gap > 178.0) break;
          }
        }
        if (needsPreFire) {
          extraDownLead = math.max(extraDownLead, dtD + 0.5);
        }
        break;
      }

      for (final uNote in _upNotes) {
        if (!_isImpulsePending(uNote, completedNoteIds)) continue;
        final dtU = uNote.timeMs - nowMs;
        if (dtU <= 0.0 || dtU > _burstMaxLeadMs) {
          if (dtU > _burstMaxLeadMs) break;
          continue;
        }
        bool needsPreFire = false;
        for (final aNote in _actionNotes) {
          if (!_isImpulsePending(aNote, completedNoteIds)) continue;
          final gap = aNote.timeMs - uNote.timeMs;
          if (gap > 215.0 &&
              gap <= 280.0 &&
              (aNote.timeMs - nowMs) > _preTriggerOutsideActionMs) {
            needsPreFire = true;
            break;
          }
          if (gap > 280.0) break;
        }
        if (needsPreFire) {
          extraUpLead = math.max(extraUpLead, dtU + 0.5);
        }
        break;
      }
    }

    final dueUp = _collectEarliestDueCluster(
      _upNotes,
      nowMs,
      completedNoteIds,
      lateRecoverMs: 340.0,
      leadMs: math.max(upBurstLead, extraUpLead),
    );
    final dueDown = _collectEarliestDueCluster(
      _downNotes,
      nowMs,
      completedNoteIds,
      lateRecoverMs: 260.0,
      leadMs: math.max(downBurstLead, extraDownLead),
    );
    final dueAction = _collectEarliestDueCluster(
      _actionNotes,
      nowMs,
      completedNoteIds,
      lateRecoverMs: 260.0,
      leadMs: actionBurstLead,
    );

    // 3. Brief deferral when waiting lets both current and upcoming note land in JHV.
    bool deferUp = false;
    if (dueUp.isNotEmpty && earliestDartSensitiveMs != null) {
      final tU = dueUp.first.timeMs;
      final maxSafeWait = earliestHoldHeadDangerMs != null ? 75.0 : 120.0;
      if (earliestDartSensitiveMs - tU <= maxSafeWait + _jcSafeLeadMs &&
          nowMs < earliestDartSensitiveMs - _jcSafeLeadMs &&
          nowMs < tU + maxSafeWait) {
        deferUp = true;
      }
    }

    bool deferDown = false;
    if (dueDown.isNotEmpty && earliestDartSensitiveMs != null) {
      final tD = dueDown.first.timeMs;
      if (earliestDartSensitiveMs - tD <= 75.0 + _jcSafeLeadMs &&
          nowMs < earliestDartSensitiveMs - _jcSafeLeadMs &&
          nowMs < tD + 75.0) {
        deferDown = true;
      }
    }

    bool deferAction = false;
    if (dueAction.isNotEmpty && upInDanger && downInDanger) {
      final tA = dueAction.first.timeMs;
      if (nowMs < tA + 67.0) {
        deferAction = true;
      }
    }

    // Defer hold-start arming briefly only if an upcoming AirAction/AirUp is inside
    // its early danger window and waiting <= 125ms keeps AirHold well inside
    // its `+150ms` LATE_JHV head window and `200ms` KEEP_JHV body window.
    bool deferHoldStart = false;
    if (dueHoldStart != null &&
        !urgentHoldNeed &&
        (actionInDanger || holdHeadInDanger || upInDanger) &&
        nowMs < dueHoldStart.note.timeMs + 125.0) {
      deferHoldStart = true;
    }

    // Defer non-urgent ALD motion pulse while a trailing AirAction/Up/Down is
    // in its legacy early danger zone (ALD window is ±266.67ms!).
    bool deferLadderMotion = false;
    if (dueLadderMotion &&
        !urgentLadderMotion &&
        _prevAirMask6 != 0 &&
        (actionInDanger || holdHeadInDanger || upInDanger || downInDanger)) {
      deferLadderMotion = true;
    }

    bool preRaiseForHold = false;
    final preRaiseHoldTargets = <ChartNote>[];
    if (!upInDanger && !actionInDanger && !holdHeadInDanger) {
      for (final entry in _holdNotes) {
        final note = entry.note;
        final isCompleted =
            completedNoteIds != null && completedNoteIds.contains(note.id);
        if (isCompleted ||
            _armedHoldIds.contains(note.id) ||
            _preArmedHoldIds.contains(note.id)) {
          continue;
        }
        final dt = note.timeMs - nowMs;
        if (dt <= 0.0 || dt > _burstMaxLeadMs) {
          if (dt > _burstMaxLeadMs) break;
          continue;
        }
        if (_prevAirMask6 != 0 && (nowMs - _lastMotionEmitMs) <= 25.0) {
          continue;
        }
        for (final aNote in _actionNotes) {
          if (!_isImpulsePending(aNote, completedNoteIds)) continue;
          final gap = aNote.timeMs - note.timeMs;
          final dtAction = aNote.timeMs - nowMs;
          if (gap > 160.0 &&
              gap <= 285.0 &&
              dtAction >= _preTriggerOutsideActionMs - 4.0 &&
              dtAction <= _preTriggerOutsideActionMs + 40.0) {
            preRaiseForHold = true;
            preRaiseHoldTargets.add(note);
            break;
          }
          if (gap > 285.0) break;
        }
      }
    }

    final effDueUp = deferUp ? const <ChartNote>[] : dueUp;
    final effDueDown = deferDown ? const <ChartNote>[] : dueDown;
    final effDueAction = deferAction ? const <ChartNote>[] : dueAction;

    // 4. Choose earliest due impulse channel (1=up, 2=down, 3=action).
    int chosenChannel = 0;
    double chosenTime = double.infinity;
    if (effDueUp.isNotEmpty && effDueUp.first.timeMs < chosenTime) {
      chosenChannel = 1;
      chosenTime = effDueUp.first.timeMs;
    }
    if (effDueDown.isNotEmpty && effDueDown.first.timeMs < chosenTime) {
      chosenChannel = 2;
      chosenTime = effDueDown.first.timeMs;
    }
    if (effDueAction.isNotEmpty && effDueAction.first.timeMs < chosenTime) {
      chosenChannel = 3;
      chosenTime = effDueAction.first.timeMs;
    }

    int outMask6 = 0;
    int outMotion = 0;
    AirDirection outDirection =
        (holdWantsAir || ladderActive) ? AirDirection.up : AirDirection.none;
    bool triggeredThisFrame = false;
    bool emittedMotionStep = false;

    if (chosenChannel == 1) {
      // Fire AirUp cluster with genuine 6-beam cross-beam step (`25 <= |delta| <= 45`).
      final tU = effDueUp.first.timeMs;
      final sameTimeAction = effDueAction.isNotEmpty &&
          (effDueAction.first.timeMs - tU).abs() <= _clusterEpsMs;
      for (final n in effDueUp) {
        _fallbackTriggeredIds.add(n.id);
      }
      if (sameTimeAction) {
        for (final n in effDueAction) {
          _fallbackTriggeredIds.add(n.id);
        }
      }
      outDirection = directionForNote(effDueUp.first);
      triggeredThisFrame = true;
      emittedMotionStep = true;
      outMask6 = _pickAuthenticMotionMask(
        preferredDir: 1,
        avoidFallingBits: downInDanger && !upInDanger,
      );
      outMotion = 1;
    } else if (chosenChannel == 2) {
      // Fire AirDown cluster with genuine 6-beam step (`25 <= |delta| <= 45`).
      final tD = effDueDown.first.timeMs;
      final sameTimeAction = effDueAction.isNotEmpty &&
          (effDueAction.first.timeMs - tD).abs() <= _clusterEpsMs;
      for (final n in effDueDown) {
        _fallbackTriggeredIds.add(n.id);
      }
      if (sameTimeAction) {
        for (final n in effDueAction) {
          _fallbackTriggeredIds.add(n.id);
        }
      }
      outDirection = directionForNote(effDueDown.first);
      triggeredThisFrame = true;
      emittedMotionStep = true;
      outMotion = -1;
      outMask6 = _pickAuthenticMotionMask(
        preferredDir: -1,
        allowDropToZero: !holdWantsAir && !ladderActive,
        avoidRisingBits: upInDanger && !downInDanger,
      );
    } else if (chosenChannel == 3) {
      // Fire AirAction cluster with genuine 6-beam step (`25 <= |delta| <= 45`).
      for (final n in effDueAction) {
        _fallbackTriggeredIds.add(n.id);
      }
      outDirection = directionForNote(effDueAction.first);
      triggeredThisFrame = true;
      emittedMotionStep = true;
      final dir = (downInDanger && !upInDanger)
          ? 1
          : (upInDanger && !downInDanger)
              ? -1
              : 0;
      outMask6 = _pickAuthenticMotionMask(
        preferredDir: dir,
        avoidFallingBits: downInDanger && !upInDanger,
        avoidRisingBits: upInDanger && !downInDanger,
      );
      if (upInDanger &&
          !downInDanger &&
          _highestBitIndex(outMask6) > _highestBitIndex(_prevAirMask6)) {
        outMotion = -1;
      } else if (downInDanger &&
          !upInDanger &&
          _highestBitIndex(outMask6) < _highestBitIndex(_prevAirMask6)) {
        outMotion = 1;
      } else {
        outMotion = 0;
      }
    } else if (dueHoldStart != null && !deferHoldStart) {
      // Arm `AirHold`/`AirSlide` & judge initial AirUp head (`sumAbs >= 25`, `75<=h<=205`).
      outDirection = AirDirection.up;
      triggeredThisFrame = true;
      emittedMotionStep = true;
      outMask6 = _pickAuthenticMotionMask(
        preferredDir: 1,
        avoidFallingBits: downInDanger && !upInDanger,
      );
      outMotion = 1;
      _armedHoldIds.add(dueHoldStart.note.id);
    } else if (dueLadderMotion && !deferLadderMotion) {
      // Playable `AirCrush` (`ALD`): real `mode 6` motion step (`sumAbs >= 25`, `75<=h<=205`).
      outDirection = AirDirection.up;
      triggeredThisFrame = true;
      emittedMotionStep = true;
      outMask6 = _pickAuthenticMotionMask(
        preferredDir: 0,
        avoidFallingBits: downInDanger && !upInDanger,
        avoidRisingBits: upInDanger && !downInDanger,
      );
      outMotion = 0;
    } else if (preRaiseForHold) {
      // Pre-raise/re-arm within 72ms (< LOG 100ms) BEFORE a trailing AirAction
      // enters its -266.67ms window (works even while an earlier AirHold is
      // already active, keeping 75 <= h <= 205 continuously!).
      outDirection = AirDirection.up;
      outMotion = 1;
      emittedMotionStep = true;
      outMask6 = _pickAuthenticMotionMask(
        preferredDir: 1,
        avoidFallingBits: downInDanger && !upInDanger,
      );
      for (final hNote in preRaiseHoldTargets) {
        _preArmedHoldIds.add(hNote.id);
      }
    } else if (holdWantsAir || ladderActive) {
      // Steady in-zone sustain (`75 <= h <= 205`, `delta = 0`, zero jitter!).
      outMotion = 0;
      outDirection = AirDirection.up;
      if (_prevAirMask6 != 0 &&
          _simHandHeight >= 75 &&
          _simHandHeight <= 205) {
        outMask6 = _prevAirMask6;
      } else if (!urgentHoldNeed &&
          !urgentLadderMotion &&
          (upInDanger || actionInDanger || holdHeadInDanger)) {
        outMask6 = 0;
      } else {
        outMask6 = _pickAuthenticMotionMask(preferredDir: 1);
        emittedMotionStep = true;
      }
    } else {
      // IDLE period: clear all 6 beams to `0b000000` so `DIS_LOG/DIS_LIMIT`
      // bad-beam auto-disable is NEVER triggered. Only bridge short gaps
      // directly into an imminent AirDown/AirAction (whose active window
      // engages `block_auto_disable`) or upcoming AirHold.
      outMotion = 0;
      final canBriefCarry = _prevAirMask6 != 0 &&
          (upcomingDownOrActionSoon || (upcomingHoldSoon && !holdHeadInDanger));
      if (canBriefCarry) {
        if (_idleCarryStartMs < -1e8) {
          _idleCarryStartMs = nowMs;
        }
        if ((nowMs - _idleCarryStartMs) < releaseGuardLookaheadMs) {
          outMask6 = _prevAirMask6;
        } else {
          outMask6 = 0;
        }
      } else {
        outMask6 = 0;
      }
    }

    if (outMask6 == 0 || triggeredThisFrame || holdWantsAir || ladderActive) {
      _idleCarryStartMs = -1e9;
    }

    // Advance mirrored `chusanApp.exe` hand height (`0x00c5280a`) identically to
    // the judge session so every subsequent step stays strictly `<= 50`.
    final prevH = _simHandHeight;
    final nextMask = outMask6 & 0x3F;
    final nextH = AirInputController.airHeightFromMask6(
      nextMask,
      prevHeight: prevH,
    );
    final rawDelta = nextH - prevH;
    final effDelta = rawDelta.abs() <= 50 ? rawDelta.abs() : 0;

    _simHandHeight = nextH;
    _prevAirMask6 = nextMask;

    if (emittedMotionStep || effDelta >= 25) {
      _lastMotionEmitMs = nowMs;
      // Advance playable `ALD` tick pointers covered by this `LOG=100ms` motion pulse.
      for (final entry in _ladderNotes) {
        int idx = _ladderNextTickIdx[entry.note.id] ?? 0;
        while (idx < entry.ticks.length && entry.ticks[idx] <= nowMs + 35.0) {
          idx++;
        }
        _ladderNextTickIdx[entry.note.id] = idx;
      }
      // Mark any AirHold starting near this live motion pulse as armed.
      if (nextH >= 75 && nextH <= 205) {
        for (final entry in _holdNotes) {
          if (nowMs >= entry.note.timeMs &&
              nowMs <= entry.note.timeMs + 100.0) {
            _armedHoldIds.add(entry.note.id);
          }
        }
      }
    }

    if (_prevAirMask6 != 0 || outMotion != 0) {
      _lastAirPresentMs = nowMs;
    }

    if (triggeredThisFrame) {
      _visualAirMask6 = _prevAirMask6 != 0 ? _prevAirMask6 : 0x3F;
      _visualAirMotion = outMotion != 0
          ? outMotion
          : (outDirection == AirDirection.down ||
                  outDirection == AirDirection.downLeft ||
                  outDirection == AirDirection.downRight
              ? -1
              : 1);
      _visualUntilMs = nowMs + visualTrailMs;
      _lastDirection = outDirection;
    } else if (holdWantsAir || ladderActive) {
      _visualAirMask6 = _prevAirMask6 != 0 ? _prevAirMask6 : 0x3F;
      if (nowMs > _visualUntilMs) {
        _visualAirMotion = 0;
      }
      _visualUntilMs = math.max(_visualUntilMs, nowMs + 40.0);
      _lastDirection = AirDirection.up;
    } else if (nowMs > _visualUntilMs) {
      _visualAirMask6 = 0;
      _visualAirMotion = 0;
      _lastDirection = AirDirection.none;
    }

    return AutoAirFrame(
      airMask6: _prevAirMask6,
      airMotion: outMotion,
      airDirection:
          outDirection != AirDirection.none ? outDirection : _lastDirection,
      visualAirMask6: _visualAirMask6,
      visualAirMotion: _visualAirMotion,
      isActive: triggeredThisFrame || holdWantsAir || ladderActive || _prevAirMask6 != 0,
    );
  }

  /// Combines a player's manual ground [InputFrameState] with an [AutoAirFrame],
  /// guaranteeing ground `sliderMask32`, `cellIntensities`, and pointer state
  /// remain 100% untouched.
  static InputFrameState mergeWithManualFrame(
    InputFrameState manual,
    AutoAirFrame autoAir,
  ) {
    return InputFrameState(
      sliderMask32: manual.sliderMask32,
      airMask6: autoAir.airMask6,
      airMotion: autoAir.airMotion,
      cellIntensities: manual.cellIntensities,
      activePointerCount: manual.activePointerCount,
    );
  }

  /// Combines a manual ground [InputSubstep] with an [AutoAirFrame], preserving
  /// `nowMs` and `sliderMask32` untouched for 120Hz substepped judge sessions.
  static InputSubstep mergeWithSubstep(
    InputSubstep manual,
    AutoAirFrame autoAir,
  ) {
    return InputSubstep(
      nowMs: manual.nowMs,
      sliderMask32: manual.sliderMask32,
      airMask6: autoAir.airMask6,
      airMotion: autoAir.airMotion,
    );
  }
}

class _AutoHoldEntry {
  const _AutoHoldEntry({required this.note, required this.ticks});
  final ChartNote note;
  final List<double> ticks;
}

class _AutoLadderEntry {
  const _AutoLadderEntry({required this.note, required this.ticks});
  final ChartNote note;
  final List<double> ticks;
}
