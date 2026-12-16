import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// 32-float (8 x `vec4`) std140-aligned uniform layout matching
/// `shaders/highway_3d.frag` and `specs/highway_3d_sync.md` Section 3.5.
class HighwayShaderUniforms {
  const HighwayShaderUniforms._();

  static const String assetKey = 'shaders/highway_3d.frag';

  // u_viewport [0..3]
  static const int viewportOriginX = 0;
  static const int viewportOriginY = 1;
  static const int viewportWidth = 2;
  static const int viewportHeight = 3;

  // u_camParams [4..7]
  static const int camHeight = 4;
  static const int camBack = 5;
  static const int camSinTheta = 6;
  static const int camCosTheta = 7;

  // u_projParams [8..11]
  static const int projFx = 8;
  static const int projFy = 9;
  static const int projZFar = 10;
  static const int projZCover = 11;

  // u_timeScroll [12..15]
  static const int renderMode = 12;
  static const int timeSec = 13;
  static const int beatPhase = 14;
  static const int measureScrollZ = 15;

  // u_inputState [16..19]
  static const int laneMaskLo = 16;
  static const int laneMaskHi = 17;
  static const int airMask6 = 18;
  static const int airMotionPulse = 19;

  // u_styleParams [20..23]
  static const int glowIntensity = 20;
  static const int coverAlpha = 21;
  static const int measureIntervalZ = 22;
  static const int gaugeFever = 23;

  // u_hitBurst01 [24..27]
  static const int hitBurst0Lane = 24;
  static const int hitBurst0KindAge = 25;
  static const int hitBurst1Lane = 26;
  static const int hitBurst1KindAge = 27;

  // u_hitBurst23 [28..31]
  static const int hitBurst2Lane = 28;
  static const int hitBurst2KindAge = 29;
  static const int hitBurst3Lane = 30;
  static const int hitBurst3KindAge = 31;

  static const int totalFloats = 32;

  static const double modeHighway = 0.0;
  static const double modeFxOverlay = 2.0;
}

/// Manages loading, caching, and graceful fallback for `shaders/highway_3d.frag`.
///
/// If the GPU or test environment does not support RuntimeEffect shaders,
/// [isFallback] becomes `true` and [Highway3DPainter] transparently draws
/// the equivalent 3D perspective highway via Canvas vector operations.
class HighwayShaderHost extends ChangeNotifier {
  HighwayShaderHost({this.forceCanvasFallback = false});

  final bool forceCanvasFallback;

  static ui.FragmentProgram? _cachedProgram;
  static bool _globalLoadFailed = false;

  ui.FragmentShader? _highwayShader;
  ui.FragmentShader? _fxShader;
  bool _loading = false;
  bool _failed = false;
  bool _disposed = false;

  /// Active compiled shader for Pass 1 (3D Highway), or `null` in fallback mode.
  ui.FragmentShader? get shader =>
      (forceCanvasFallback || _failed) ? null : _highwayShader;

  /// Active compiled shader for Pass 3 (Additive FX overlay), or `null` in fallback mode.
  ui.FragmentShader? get fxShader =>
      (forceCanvasFallback || _failed) ? null : _fxShader;

  /// True when Canvas vector fallback is active.
  bool get isFallback => forceCanvasFallback || _failed || _highwayShader == null;

  bool get isLoading => _loading;

  /// Loads `shaders/highway_3d.frag` asynchronously without ever throwing.
  Future<void> ensureLoaded() async {
    if (forceCanvasFallback || _disposed || _highwayShader != null || _loading) {
      return;
    }
    if (_globalLoadFailed) {
      _failed = true;
      return;
    }

    _loading = true;
    try {
      final program = _cachedProgram ??
          await ui.FragmentProgram.fromAsset(HighwayShaderUniforms.assetKey);
      _cachedProgram = program;
      if (_disposed) return;
      _highwayShader = program.fragmentShader();
      _fxShader = program.fragmentShader();
      _failed = false;
    } catch (_) {
      _globalLoadFailed = true;
      _failed = true;
      _highwayShader = null;
      _fxShader = null;
    } finally {
      _loading = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Marks runtime draw failure and degrades cleanly to Canvas fallback.
  void markRuntimeFailure() {
    if (_failed) return;
    _failed = true;
    _highwayShader = null;
    _fxShader = null;
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Resets the global static program cache (intended for tests).
  @visibleForTesting
  static void resetCacheForTest() {
    _cachedProgram = null;
    _globalLoadFailed = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _highwayShader = null;
    _fxShader = null;
    super.dispose();
  }
}
