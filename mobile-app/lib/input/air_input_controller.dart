import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core_types/core_types.dart';
import 'ground_slider_engine.dart';

/// Tuning configuration for the three-mode Air input controller.
/// Aligned with `specs/touch_air_controller.md` v1.0.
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
    this.swipeRetriggerCooldownMs = 65.0,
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

  /// Cooldown (ms) before the same pointer can re-trigger an air motion pulse.
  final double swipeRetriggerCooldownMs;

  /// Schmitt upper threshold (`P_on = 48`) for 32-byte analog USB-HID pressure.
  final int hidPressureOnThreshold;

  /// Schmitt lower release threshold (`P_off = 32`) for analog USB-HID pressure.
  final int hidPressureOffThreshold;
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

  final double Function() _clockMsProvider;
  AirInputMode _airMode;
  AirInputConfig _airConfig;
  UsbHidInputAdapter _hidAdapter;
  final AirCentroidMotionEstimator _hidCentroidEstimator;
  final AirCentroidMotionEstimator _wirelessCentroidEstimator;

  final Map<int, _TopZonePointer> _topZonePointers = <int, _TopZonePointer>{};
  final Map<int, _SwipeAirPointer> _swipePointers = <int, _SwipeAirPointer>{};
  final Float64List _topZoneSweepUntilMs = Float64List(airSensorCount);

  // Flick-and-lift virtual Air pulse tail (V_PULSE_TAIL) & motion pulse latch.
  int _pulseTailAirMask6 = 0;
  double _pulseTailUntilMs = 0.0;
  int _latchedMotion = 0;
  double _motionUntilMs = 0.0;

  // Desktop keyboard Air state.
  bool _keyAirUpDown = false;
  bool _keyAirDownDown = false;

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
    _triggerMotionPulse(1, nowMs);
    notifyListeners();
  }

  void handleTopZonePointerMove({
    required int pointerId,
    required double normY,
    double? timestampMs,
  }) {
    final nowMs = timestampMs ?? _clockMsProvider();
    final clampedY = normY.clamp(0.0, 1.0);
    final sensor = sensorIndexFromTopZoneY(clampedY);
    final existing = _topZonePointers[pointerId];
    if (existing == null) {
      handleTopZonePointerDown(
        pointerId: pointerId,
        normY: clampedY,
        timestampMs: nowMs,
      );
      return;
    }

    // Bridge intermediate IR bands on fast vertical swipe (16ms sweep latch).
    final sMin = math.min(existing.sensorIndex, sensor);
    final sMax = math.max(existing.sensorIndex, sensor);
    for (int s = sMin; s <= sMax; s++) {
      _topZoneSweepUntilMs[s] = math.max(_topZoneSweepUntilMs[s], nowMs + 16.0);
    }

    final dtSec = math.max(0.001, (nowMs - existing.lastTimeMs) / 1000.0);
    final instVy = (clampedY - existing.normY) / dtSec;
    existing.smoothedVy = 0.5 * instVy + 0.5 * existing.smoothedVy;

    if (sensor > existing.sensorIndex || existing.smoothedVy < -0.6) {
      _triggerMotionPulse(1, nowMs);
    } else if (sensor < existing.sensorIndex || existing.smoothedVy > 0.6) {
      _triggerMotionPulse(-1, nowMs);
    }

    existing.sensorIndex = sensor;
    existing.normY = clampedY;
    existing.lastTimeMs = nowMs;
    notifyListeners();
  }

  void handleTopZonePointerUp({
    required int pointerId,
    double? timestampMs,
  }) {
    final removed = _topZonePointers.remove(pointerId);
    if (removed != null) {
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

  /// Observes a Slider `PointerMove` on the decoupled vertical Air channel.
  ///
  /// Returns `true` if a virtual Air motion pulse was triggered on this step
  /// (so the coordinator can engage Spec Iron Rule 4 horizontal air-lock).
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

      final cooldownPassed =
          (nowMs - track.lastAirTriggerMs) >= _airConfig.swipeRetriggerCooldownMs;

      if (track.state == _SwipeAirState.ground) {
        if (insideUpCone &&
            cooldownPassed &&
            totalDy <= -_airConfig.swipeUpDistanceRatio &&
            instVy <= -_airConfig.minSwipeUpVelocity) {
          track.state = _SwipeAirState.airRaised;
          track.lastAirTriggerMs = nowMs;
          track.anchorY = normY;
          track.anchorX = normX;
          track.airMask6 = 0x3F;
          _pulseTailAirMask6 = 0x3F;
          _pulseTailUntilMs = nowMs + _airConfig.motionPulseMs;
          _triggerMotionPulse(1, nowMs);
          triggeredAir = true;
          notifyListeners();
        } else if (insideUpCone &&
            cooldownPassed &&
            totalDy >= _airConfig.swipeDownDistanceRatio &&
            instVy >= _airConfig.minSwipeDownVelocity) {
          track.lastAirTriggerMs = nowMs;
          track.anchorY = normY;
          track.anchorX = normX;
          _pulseTailAirMask6 = 0x0F;
          _pulseTailUntilMs = nowMs + _airConfig.motionPulseMs;
          _triggerMotionPulse(-1, nowMs);
          triggeredAir = true;
          notifyListeners();
        }
      } else {
        // V_AIR_RAISED: finger remains on screen -> sustained AIR-HOLD!
        // Rapid down or subsequent up oscillates AIR-ACTION / AIR-DOWN!
        track.airMask6 = 0x3F;
        if (insideActionCone &&
            cooldownPassed &&
            totalDy >= _airConfig.swipeDownDistanceRatio &&
            instVy >= _airConfig.minSwipeDownVelocity) {
          track.lastAirTriggerMs = nowMs;
          track.anchorY = normY;
          track.anchorX = normX;
          _pulseTailAirMask6 = 0x3F;
          _pulseTailUntilMs = nowMs + _airConfig.motionPulseMs;
          _triggerMotionPulse(-1, nowMs);
          triggeredAir = true;
          notifyListeners();
        } else if (insideActionCone &&
            cooldownPassed &&
            totalDy <= -_airConfig.swipeDownDistanceRatio &&
            instVy <= -_airConfig.minSwipeUpVelocity) {
          track.lastAirTriggerMs = nowMs;
          track.anchorY = normY;
          track.anchorX = normX;
          _pulseTailAirMask6 = 0x3F;
          _pulseTailUntilMs = nowMs + _airConfig.motionPulseMs;
          _triggerMotionPulse(1, nowMs);
          triggeredAir = true;
          notifyListeners();
        }
      }
    }

    track.lastX = normX;
    track.lastY = normY;
    track.lastTimeMs = nowMs;
    return triggeredAir;
  }

  /// Observes a Slider `PointerUp` / `PointerCancel` on the vertical Air channel.
  /// If a flick-and-lift occurs within `motionPulseMs`, `V_PULSE_TAIL` keeps
  /// the pulse alive for its full 65ms window (Spec Iron Rule 5).
  void observeSliderPointerUp({
    required int pointerId,
    double? timestampMs,
  }) {
    final removed = _swipePointers.remove(pointerId);
    if (removed != null && removed.state == _SwipeAirState.airRaised) {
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
        _triggerMotionPulse(1, nowMs);
      }
      notifyListeners();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_keyAirDownDown == isDown) return true;
      _keyAirDownDown = isDown;
      if (isDown) {
        _triggerMotionPulse(-1, nowMs);
      }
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

    // Mode A: topZone active pointers + 16ms sweep latches.
    if (_airMode == AirInputMode.topZone || _topZonePointers.isNotEmpty) {
      for (final p in _topZonePointers.values) {
        mask |= (1 << p.sensorIndex);
        if (p.sensorIndex > 0) {
          mask |= (1 << (p.sensorIndex - 1));
        }
      }
      for (int s = 0; s < airSensorCount; s++) {
        if (_topZoneSweepUntilMs[s] > t) {
          mask |= (1 << s);
        }
      }
    }

    // Mode B: active V_AIR_RAISED pointers (infinite AIR-HOLD while touching)
    // plus V_PULSE_TAIL for flick-and-lift compatibility.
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
    if (_keyAirUpDown) {
      mask |= 0x3F;
    }
    if (_keyAirDownDown) {
      mask |= 0x03;
    }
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

  InputFrameState _lastFrame = InputFrameState.empty;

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
    _lastFrame = slider.tick(
      nowMs: nowMs,
      airMask6: airMask,
      airMotion: airMotion,
      extraPointerCount: air.topZonePointerCount,
    );
    return _lastFrame;
  }

  void reset() {
    slider.resetPointers();
    air.reset();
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

/// Real-time Auto-Air signal synthesizer compatible with **both** Native Rust
/// FFI (`chuni_session_step`) and pure Dart fallback (`DartJudgeSession`).
///
/// Synthesizes deterministic `(airMask6, airMotion, airDirection)` pulses and
/// steady holds for all Air note types (`airUp`, `airDown`, `airUpLeft`,
/// `airUpRight`, `airDownLeft`, `airDownRight`, `airHold`, `airAction`,
/// `airCrush`) so every Air unit reliably hits **JUSTICE CRITICAL** with zero
/// misses across 60Hz, 120Hz, and jittery frame intervals, while leaving
/// ground `sliderMask32` touches 100% player-controlled.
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
      if (n.type == NoteType.airHold || n.isAirCrush) {
        _sustainNotes.add(n);
      } else if (isAirUpType(n.type)) {
        _upNotes.add(n);
      } else if (isAirDownType(n.type)) {
        _downNotes.add(n);
      } else if (n.type == NoteType.airAction) {
        _actionNotes.add(n);
      }
    }
  }

  factory AutoAirSynthesizer.fromChart(CompiledChart chart) {
    return AutoAirSynthesizer(notes: chart.notes);
  }

  // Timing constants derived from authentic CHUNITHM JudgeTiming.ini windows:
  // - AirUp:     [-166.67, -100) FAST ATK, [-100, +150/+200] JC, late ATK +316.67/+366.67
  // - AirDown:   [-266.67, -100) FAST J/ATK, [-100, +100/+150] JC, late ATK +266.67/+316.67
  // - AirAction: [-266.67, -100) FAST J/ATK, [-100, +100] JC, late ATK +266.67
  // - AirHold:   OFFSET -8.333ms, KEEP_JCR 200ms (interior ticks)
  // - AirCrush:  ±266.67ms (ONLY JC or MISS)
  static const double _jcSafeLeadMs = 92.0;
  static const double _upFastDangerMaxMs = 175.0;
  static const double _downActionFastDangerMaxMs = 275.0;
  static const double _preTriggerOutsideActionMs = 276.0;
  static const double _clusterEpsMs = 1.0;
  static const double _burstStepBudgetMs = 34.0;
  static const double _burstTargetLateSlackMs = 45.0;
  static const double _burstMaxLeadMs = 84.0;
  static const double _airHoldOffsetMs = -1000.0 / 120.0;

  final List<ChartNote> _airNotes;
  final List<ChartNote> _upNotes = <ChartNote>[];
  final List<ChartNote> _downNotes = <ChartNote>[];
  final List<ChartNote> _actionNotes = <ChartNote>[];
  final List<ChartNote> _sustainNotes = <ChartNote>[];

  final double visualTrailMs;
  final double releaseGuardLookaheadMs;

  /// Fallback trigger memory used ONLY when callers omit `completedNoteIds`.
  /// When `completedNoteIds` is provided, real engine completion is authoritative
  /// for single-unit impulse notes so blocked/deferred triggers always retry!
  final Set<int> _fallbackTriggeredIds = <int>{};
  int _prevAirMask6 = 0;
  double _lastAirPresentMs = -1e9;
  int _visualAirMask6 = 0;
  int _visualAirMotion = 0;
  double _visualUntilMs = -1e9;
  AirDirection _lastDirection = AirDirection.none;

  int get airNoteCount => _airNotes.length;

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

  /// Resets internal trigger memory (call on seek / A-B loop jump / restart).
  void reset() {
    _fallbackTriggeredIds.clear();
    _prevAirMask6 = 0;
    _lastAirPresentMs = -1e9;
    _visualAirMask6 = 0;
    _visualAirMotion = 0;
    _visualUntilMs = -1e9;
    _lastDirection = AirDirection.none;
  }

  bool _isImpulsePending(ChartNote note, Set<int>? completedNoteIds) {
    if (completedNoteIds != null) {
      return !completedNoteIds.contains(note.id);
    }
    return !_fallbackTriggeredIds.contains(note.id);
  }

  /// Computes how early (`0.._burstMaxLeadMs`) the earliest unjudged cluster
  /// in [sortedNotes] should begin draining so high-density streams (e.g.
  /// 16th/24th/32nd AirActions under 60Hz or 33ms jitter) stay inside ±100ms JC.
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
        if (note.timeMs <= nowMs) return 0.0; // Already due now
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
      // To finish `clusterCount` sequential frames within `lastClusterMs + slack`:
      // `start + (clusterCount - 1) * budget <= lastClusterMs + slack`
      final neededStart =
          lastClusterMs + _burstTargetLateSlackMs - (clusterCount - 1) * _burstStepBudgetMs;
      final lead = firstClusterMs - neededStart;
      if (lead > maxLead) {
        maxLead = lead;
      }
    }
    return maxLead.clamp(0.0, _burstMaxLeadMs);
  }

  /// Extracts the earliest unjudged timestamp cluster (`|t - t0| <= 1ms`) from
  /// [sortedNotes] that is currently due (at `nowMs >= t0 - leadMs`) and still
  /// within `[t0 - _burstMaxLeadMs, t0 + lateRecoverMs]`.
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

  /// Picks a strictly-increasing lower-bit mask (`(prev & ~next) == 0`) with
  /// bit 5 kept set (so Rust `highest_air_layer` stays 6 and Dart `airFalling`
  /// is strictly `false`), or returns `null` if all 6 bits are already set.
  static int? _nextMonotonicUpMask(int prev) {
    final p = prev & 0x3F;
    if (p == 0) return 0x20;
    if (p == 0x3F) return null;
    if ((p & 0x20) == 0) return p | 0x20;
    if ((p & 0x10) == 0) return p | 0x10;
    for (int b = 0; b < 4; b++) {
      final bit = 1 << b;
      if ((p & bit) == 0) return p | bit;
    }
    return null;
  }

  /// Picks a strictly-decreasing lower-bit mask (`(next & ~prev) == 0`) while
  /// keeping bit 5 set (so Rust `highest_air_layer` stays 6, `air_present`
  /// stays true, and Dart `airRising` is strictly `false`), or returns `null`
  /// if no lower bits `0..4` remain set.
  static int? _nextMonotonicDownMask(int prev) {
    final p = prev & 0x3F;
    if ((p & 0x20) == 0) return null;
    for (int b = 0; b < 5; b++) {
      final bit = 1 << b;
      if ((p & bit) != 0) return p & ~bit;
    }
    return null;
  }

  /// Computes the synthetic Air input state at [nowMs] (judge timeline ms).
  ///
  /// Guarantees 0 MISS and 100% JUSTICE CRITICAL across BOTH Native Rust FFI
  /// (`chuni-session`) and pure Dart fallback (`DartJudgeSession`) under 60Hz,
  /// 120Hz, and jittery frame timings:
  /// 1. Engine-authoritative completion: when `completedNoteIds` is provided,
  ///    single-unit impulse notes are never prematurely retired before the judge
  ///    actually consumes them, eliminating silent misses from same-frame
  ///    multi-cluster or `motion_taken_by_earlier_air` contention.
  /// 2. AirCrush (`ALD density > 0`) never trusts `completedNoteIds` early
  ///    (native bridge marks `completedNoteIds` on tick #1) and decorative
  ///    `ALD (density == 0)` is strictly ignored.
  /// 3. Burst pre-drain keeps ultra-dense `AirAction`/`AirUp`/`AirDown` streams
  ///    inside `±100ms` JC even under 60Hz / 33ms jitter.
  /// 4. Monotonic bit-ladder (`0x20..0x3F`) + danger-zone guards prevent
  ///    cross-talk edges (`airRising` / `airFalling` / `airChanged`) from
  ///    early-triggering upcoming `AirUp`, `AirDown`, `AirAction`, or `AirHold`
  ///    notes as FAST JUSTICE / FAST ATTACK.
  AutoAirFrame step({
    required double nowMs,
    Set<int>? completedNoteIds,
  }) {
    if (_airNotes.isEmpty) {
      return AutoAirFrame.idle;
    }

    // 1. Scan active sustain spans (`AirHold` & playable `AirCrush`) and detect
    //    upcoming `AirHold(!omitHeadJudge)` heads in Dart's early danger zone.
    bool holdWantsAir = false;
    bool urgentHoldNeed = false;
    bool holdHeadInDanger = false;
    bool upcomingHoldSoon = false;
    double? earliestHoldHeadDangerMs;
    double? earliestPreRaisableHoldMs;

    for (final note in _sustainNotes) {
      if (note.isAirCrush) {
        // NEVER skip playable AirCrush via `completedNoteIds`:
        // `ChartAwareNativeJudgeSession` adds AirCrush ID on tick #1!
        final ticks = note.tickTimesMs;
        if (ticks.isEmpty) continue;
        final firstTick = ticks.first;
        final lastTick = math.max(note.effectiveEndMs, ticks.last);
        if (nowMs >= firstTick && nowMs <= lastTick + 35.0) {
          holdWantsAir = true;
          for (final tk in ticks) {
            if (nowMs >= tk + 160.0 &&
                nowMs <= tk + 265.0 &&
                _lastAirPresentMs < tk - 260.0) {
              urgentHoldNeed = true;
              break;
            }
          }
        } else if (firstTick > nowMs && firstTick <= nowMs + 120.0) {
          upcomingHoldSoon = true;
        }
        continue;
      }

      // `NoteType.airHold`:
      final ticks = note.tickTimesMs;
      final lastTick = ticks.isNotEmpty ? ticks.last : note.effectiveEndMs;
      final endMs = math.max(note.effectiveEndMs, lastTick);
      final isHeadCompleted =
          completedNoteIds != null && completedNoteIds.contains(note.id);

      if (!note.omitHeadJudge && !isHeadCompleted) {
        final dt = note.timeMs - nowMs;
        if (dt > _jcSafeLeadMs && dt <= _downActionFastDangerMaxMs) {
          holdHeadInDanger = true;
          if (earliestHoldHeadDangerMs == null ||
              note.timeMs < earliestHoldHeadDangerMs) {
            earliestHoldHeadDangerMs = note.timeMs;
          }
        } else if (dt > 0.0 && dt <= 88.0) {
          if (earliestPreRaisableHoldMs == null ||
              note.timeMs < earliestPreRaisableHoldMs) {
            earliestPreRaisableHoldMs = note.timeMs;
          }
        }
      }

      if (note.timeMs > nowMs && note.timeMs <= nowMs + 120.0) {
        upcomingHoldSoon = true;
      }

      if (nowMs >= note.timeMs && nowMs <= endMs + 25.0) {
        final hasUnits = !note.omitHeadJudge || ticks.isNotEmpty;
        if (hasUnits) {
          holdWantsAir = true;
        }
        if (!note.omitHeadJudge &&
            !isHeadCompleted &&
            nowMs >= note.timeMs + 85.0 &&
            nowMs <= note.timeMs + 260.0) {
          urgentHoldNeed = true;
        }
        for (final tk in ticks) {
          final effTick = tk + _airHoldOffsetMs;
          // `[AIRHOLD]` JC grace is 200ms (`effTick - 200 <= lastAirPresent <= effTick + 200`).
          if (nowMs >= effTick + 145.0 &&
              nowMs <= effTick + 220.0 &&
              _lastAirPresentMs < effTick - 180.0) {
            urgentHoldNeed = true;
            break;
          }
        }
      }
    }

    // 2. Compute burst pre-drain lead times and scan early danger zones.
    final upBurstLead = _computeBurstLeadMs(_upNotes, nowMs, completedNoteIds, 340.0);
    final downBurstLead = _computeBurstLeadMs(_downNotes, nowMs, completedNoteIds, 260.0);
    final actionBurstLead = _computeBurstLeadMs(_actionNotes, nowMs, completedNoteIds, 260.0);

    // Check if an upcoming AirAction or AirHold(!omitHead) requires pre-triggering
    // a slightly-ahead AirUp/AirDown before the Action/Hold attack window opens.
    double? earliestUpcomingActionDangerOrNearMs;
    bool actionInDanger = false;
    bool upcomingDownOrActionInWindow = false;
    bool upcomingDownSoon = false;
    bool upInDanger = false;
    bool downInDanger = false;

    for (final note in _actionNotes) {
      if (!_isImpulsePending(note, completedNoteIds)) continue;
      final dt = note.timeMs - nowMs;
      if (dt <= 0.0) continue;
      if (dt <= releaseGuardLookaheadMs) {
        upcomingDownOrActionInWindow = true;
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
        upcomingDownOrActionInWindow = true;
      }
      if (dt <= 360.0) {
        upcomingDownSoon = true;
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

    // Earliest upcoming Dart-sensitive target (`AirAction` or `AirHold(!omitHead)`).
    double? earliestDartSensitiveMs = earliestUpcomingActionDangerOrNearMs;
    if (earliestHoldHeadDangerMs != null &&
        (earliestDartSensitiveMs == null ||
            earliestHoldHeadDangerMs < earliestDartSensitiveMs)) {
      earliestDartSensitiveMs = earliestHoldHeadDangerMs;
    }

    // Check if the next unjudged AirDown or AirUp (when air is currently down)
    // should pre-trigger inside [-88ms, 0) BEFORE a trailing AirAction/AirHold
    // (`185..275ms` later) opens its -266.67ms early Attack window.
    double extraDownLead = 0.0;
    double extraUpLead = 0.0;
    if (!actionInDanger && !holdHeadInDanger) {
      // Find first unjudged AirDown in `(nowMs, nowMs + 88ms]` and see if a
      // Dart-sensitive AirAction/AirHold sits `185..275ms` after it.
      for (final dNote in _downNotes) {
        if (!_isImpulsePending(dNote, completedNoteIds)) continue;
        final dtD = dNote.timeMs - nowMs;
        if (dtD <= 0.0 || dtD > 88.0) {
          if (dtD > 88.0) break;
          continue;
        }
        // Look for any upcoming AirAction or AirHold(!omitHead) in `[dNote+180, dNote+280]`
        // that is NOT yet inside `-276ms` of `nowMs`.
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
        if (needsPreFire) {
          extraDownLead = math.max(extraDownLead, dtD + 0.5);
        }
        break;
      }

      if ((_prevAirMask6 & 0x30) == 0) {
        for (final uNote in _upNotes) {
          if (!_isImpulsePending(uNote, completedNoteIds)) continue;
          final dtU = uNote.timeMs - nowMs;
          if (dtU <= 0.0 || dtU > 88.0) {
            if (dtU > 88.0) break;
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

    // 3. Apply safe short deferral when firing right now would cross-trigger an
    //    upcoming note inside its early Attack/Justice window while waiting a
    //    few frames lets BOTH land inside ±100ms JC!
    bool deferUp = false;
    if (dueUp.isNotEmpty) {
      final tU = dueUp.first.timeMs;
      final canUseHighBeam = (_prevAirMask6 & 0x30) != 0 &&
          nowMs >= tU &&
          (dueAction.isEmpty || (dueAction.first.timeMs - tU).abs() > _clusterEpsMs);
      if (!canUseHighBeam && earliestDartSensitiveMs != null) {
        final maxSafeWait = earliestHoldHeadDangerMs != null ? 75.0 : 120.0;
        if (earliestDartSensitiveMs - tU <= maxSafeWait + _jcSafeLeadMs &&
            nowMs < earliestDartSensitiveMs - _jcSafeLeadMs &&
            nowMs < tU + maxSafeWait) {
          deferUp = true;
        }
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
      // Both an upcoming AirUp and an upcoming AirDown are simultaneously in
      // their early non-JC zones: defer briefly (<= 67ms, leaving >= 33ms
      // headroom inside +100ms JC even under 33ms frame jitter!) until the
      // closer one enters its JC window.
      final tA = dueAction.first.timeMs;
      if (nowMs < tA + 67.0) {
        deferAction = true;
      }
    }

    // If an upcoming AirHold (`!omitHeadJudge`) starts within 88ms AND has a
    // trailing AirAction 180..280ms after it whose -266.67ms attack window has
    // NOT opened yet, pre-raise cleanly right now (outside all danger zones!).
    bool preRaiseForHold = false;
    if (!holdWantsAir &&
        _prevAirMask6 == 0 &&
        earliestPreRaisableHoldMs != null &&
        !upInDanger &&
        !actionInDanger &&
        !holdHeadInDanger) {
      for (final aNote in _actionNotes) {
        if (!_isImpulsePending(aNote, completedNoteIds)) continue;
        final gap = aNote.timeMs - earliestPreRaisableHoldMs;
        if (gap > 180.0 &&
            gap <= 280.0 &&
            (aNote.timeMs - nowMs) > _preTriggerOutsideActionMs) {
          preRaiseForHold = true;
          break;
        }
        if (gap > 280.0) break;
      }
    }

    final effDueUp = deferUp ? const <ChartNote>[] : dueUp;
    final effDueDown = deferDown ? const <ChartNote>[] : dueDown;
    final effDueAction = deferAction ? const <ChartNote>[] : dueAction;

    // 4. Choose which due channel fires this frame (earliest target time wins
    //    so rapid mixed streams never starve any channel).
    int chosenChannel = 0; // 0=none, 1=up, 2=down, 3=action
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
    AirDirection outDirection = holdWantsAir ? AirDirection.up : AirDirection.none;
    bool triggeredThisFrame = false;

    if (chosenChannel == 1) {
      // Fire AirUp cluster
      final tU = effDueUp.first.timeMs;
      final sameTimeAction = effDueAction.isNotEmpty &&
          (effDueAction.first.timeMs - tU).abs() <= _clusterEpsMs;
      for (final n in effDueUp) {
        _fallbackTriggeredIds.add(n.id);
      }
      outDirection = directionForNote(effDueUp.first);
      triggeredThisFrame = true;

      if (!sameTimeAction &&
          nowMs >= tU &&
          (_prevAirMask6 & 0x30) != 0 &&
          (upcomingDownOrActionInWindow || actionInDanger || holdHeadInDanger)) {
        // Zero-edge `highBeamHeld`: hits AirUp as JC in BOTH Rust and Dart
        // without generating any rising/falling/changed edge!
        outMask6 = _prevAirMask6;
        outMotion = 0;
      } else {
        if (sameTimeAction) {
          for (final n in effDueAction) {
            _fallbackTriggeredIds.add(n.id);
          }
        }
        // Keep any already-set bits (`airFalling == false`), ensure bits 4..5 set.
        outMask6 = _prevAirMask6 != 0
            ? (_prevAirMask6 | 0x30) & 0x3F
            : (upcomingDownSoon ? 0x30 : 0x3F);
        outMotion = 1;
      }
    } else if (chosenChannel == 2) {
      // Fire AirDown cluster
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
      outMotion = -1;
      if (holdWantsAir) {
        // Never set new bits during AirDown (prevents Dart `airRising` on upcoming AirUp!).
        outMask6 = _prevAirMask6 != 0
            ? _prevAirMask6
            : (upInDanger ? 0 : (upcomingDownSoon ? 0x30 : 0x3F));
      } else {
        // Release directly to 0 during the AirDown pulse: zero `airRising`,
        // zero dangling falling edge on later frames!
        outMask6 = 0;
      }
    } else if (chosenChannel == 3) {
      // Fire AirAction cluster using zero-cross-talk monotonic bit ladder!
      for (final n in effDueAction) {
        _fallbackTriggeredIds.add(n.id);
      }
      outDirection = directionForNote(effDueAction.first);
      triggeredThisFrame = true;

      if (downInDanger && !upInDanger) {
        // Strictly monotonic UP bits (`airFalling == false` in Dart,
        // `highest_air_layer == 6` in Rust -> zero AirDown misfire!).
        final nextUp = _nextMonotonicUpMask(_prevAirMask6);
        if (nextUp != null) {
          outMask6 = nextUp;
          outMotion = 0;
        } else {
          // Already 0x3F: `mot = +1` keeps `airFalling == false` & triggers AirAction!
          outMask6 = 0x3F;
          outMotion = 1;
        }
      } else if (upInDanger && !downInDanger) {
        // Strictly monotonic DOWN bits (`airRising == false` in Dart,
        // `highest_air_layer == 6` in Rust -> zero AirUp misfire!).
        final nextDown = _nextMonotonicDownMask(_prevAirMask6);
        if (nextDown != null) {
          outMask6 = nextDown;
          outMotion = 0;
        } else {
          // Already 0x20 or 0: `mot = -1` keeps `airRising == false` & triggers AirAction!
          outMask6 = _prevAirMask6;
          outMotion = -1;
        }
      } else {
        // Safe toggle keeping bit 5 set (`highest_air_layer == 6`).
        if (_prevAirMask6 == 0) {
          outMask6 = upcomingDownSoon ? 0x20 : 0x3F;
          outMotion = 0;
        } else if (upcomingDownSoon) {
          // Prefer low bits off (`0x20` / `0x30`) to leave monotonic-UP headroom
          // before entering `downInDanger`.
          outMask6 = _prevAirMask6 == 0x20 ? 0x30 : 0x20;
          outMotion = 0;
        } else if (_prevAirMask6 == 0x3F) {
          outMask6 = 0x3E;
          outMotion = 0;
        } else {
          outMask6 = 0x3F;
          outMotion = 0;
        }
      }
    } else if (holdWantsAir) {
      outMotion = 0;
      outDirection = AirDirection.up;
      if (_prevAirMask6 != 0) {
        // Already raised: hold exact mask steady (zero edges!).
        outMask6 = _prevAirMask6;
      } else if (!urgentHoldNeed &&
          (upInDanger || actionInDanger || holdHeadInDanger)) {
        // Delay initial 0 -> nonZero raise until danger zone passes or hold tick
        // actually requires air presence (avoids FAST ATTACK on upcoming AirUp/AirAction!).
        outMask6 = 0;
      } else {
        outMask6 = upcomingDownSoon ? 0x20 : 0x30;
      }
    } else if (preRaiseForHold) {
      outMotion = 0;
      outDirection = AirDirection.up;
      outMask6 = upcomingDownSoon ? 0x20 : 0x30;
    } else {
      outMotion = 0;
      if (_prevAirMask6 != 0 &&
          (upcomingDownOrActionInWindow ||
              (upcomingHoldSoon && !holdHeadInDanger))) {
        // Hold mask steady until upcoming AirDown/AirAction/AirHold arrives so
        // we do not emit a premature falling-edge or pointless drop-and-reraise.
        outMask6 = _prevAirMask6;
      } else {
        outMask6 = 0;
      }
    }

    _prevAirMask6 = outMask6 & 0x3F;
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
    } else if (holdWantsAir) {
      _visualAirMask6 = 0x3F;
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
      airDirection: outDirection != AirDirection.none ? outDirection : _lastDirection,
      visualAirMask6: _visualAirMask6,
      visualAirMotion: _visualAirMotion,
      isActive: triggeredThisFrame || holdWantsAir || _prevAirMask6 != 0,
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
}
