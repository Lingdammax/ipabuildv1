import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Dart bridge to Android scene-gated display, touch-edge gesture exclusion,
/// and ADPF performance-hint controls implemented in `MainActivity.kt`.
///
/// - When `active == true` (active gameplay / calibration):
///   - API 29+: sets bottom `200dp` left/right `40dp` `systemGestureExclusionRects`
///     to protect Ground Slider lanes 1 & 16 from edge-back gesture interception.
///   - Requests 120Hz `preferredDisplayModeId` (respecting [refreshPolicy]) and
///     API 30+ `Surface.setFrameRate` hint.
///   - API 31+: acquires an ADPF `PerformanceHintManager` hint session (`8.33ms`
///     target work duration) to keep UI/Raster threads on performance cores.
/// - When `active == false` (menus, song select, pause, results):
///   - Clears `systemGestureExclusionRects`, restores `preferredDisplayModeId = 0`
///     (adaptive refresh rate to prevent thermal throttling), and closes the
///     ADPF hint session.
///
/// Safe no-op on non-Android platforms and in headless/widget tests (never throws).
class AndroidDisplayPerfBridge {
  AndroidDisplayPerfBridge._();

  static const String channelName = 'chuniport/android_display_perf';
  static const String policyPrefer120 = 'prefer_120';
  static const String policyMaxRefresh = 'max_refresh';

  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  static MethodChannel _channel = _defaultChannel;
  static bool? _isAndroidOverride;
  static bool _lastActiveState = false;
  static String _lastRefreshPolicy = policyPrefer120;

  static bool get _isSupported =>
      _isAndroidOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  /// Last active state passed to [setGameplayActive] (diagnostic/test helper).
  static bool get isGameplayActive => _lastActiveState;

  /// Last refresh policy passed to [setGameplayActive] (diagnostic/test helper).
  static String get lastRefreshPolicy => _lastRefreshPolicy;

  /// Activates or deactivates Android gameplay display, gesture-exclusion,
  /// and ADPF performance-hint mode.
  static Future<void> setGameplayActive(
    bool active, {
    String refreshPolicy = policyPrefer120,
  }) async {
    final normalizedPolicy =
        refreshPolicy == policyMaxRefresh ? policyMaxRefresh : policyPrefer120;
    _lastActiveState = active;
    _lastRefreshPolicy = normalizedPolicy;

    if (!_isSupported) return;

    try {
      await _channel.invokeMethod<void>(
        'setGameplayActive',
        <String, Object>{
          'active': active,
          'refreshPolicy': normalizedPolicy,
        },
      );
    } on MissingPluginException {
      // Headless/widget tests or older Android hosts without channel handler.
    } catch (_) {
      // Never propagate display-hint errors into gameplay lifecycle.
    }
  }

  /// Configures test overrides for deterministic unit/widget testing.
  @visibleForTesting
  static void debugConfigureForTest({
    MethodChannel? channel,
    bool? isAndroidOverride,
  }) {
    _channel = channel ?? _defaultChannel;
    _isAndroidOverride = isAndroidOverride;
  }

  /// Restores default production channel and platform detection after tests.
  @visibleForTesting
  static void debugResetForTest() {
    _channel = _defaultChannel;
    _isAndroidOverride = null;
    _lastActiveState = false;
    _lastRefreshPolicy = policyPrefer120;
  }
}
