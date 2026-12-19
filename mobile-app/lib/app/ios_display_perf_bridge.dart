import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Dart bridge to the native iOS ProMotion display-link performance controller
/// (`ios/Runner/AppDelegate.swift` & `ios/Runner/SceneDelegate.swift`).
///
/// MethodChannel: `chuniport/ios_display_perf`
/// Method: `setGameplayActive` with `{'active': bool, 'minGameplayFps': int}`.
///
/// Only activates the ProMotion high-refresh `CADisplayLink` hint during active
/// unpaused gameplay, and pauses/invalidates it in menus, song select, pause
/// overlays, and result screens to prevent idle thermal throttling.
///
/// Safe no-op on non-iOS platforms and headless/widget tests (never throws).
class IosDisplayPerfBridge {
  IosDisplayPerfBridge._();

  static const String channelName = 'chuniport/ios_display_perf';
  static const int defaultMinGameplayFps = 80;

  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  /// Optional test overrides for deterministic unit tests.
  @visibleForTesting
  static MethodChannel? debugChannelOverride;

  @visibleForTesting
  static bool? debugIsIosOverride;

  /// Whether this bridge targets iOS (or an explicit test override).
  static bool get isSupported =>
      debugIsIosOverride ?? (!kIsWeb && Platform.isIOS);

  /// Notifies iOS native `AppDelegate` whether active unpaused gameplay is
  /// currently running.
  ///
  /// - [active] == `true`: enables the ProMotion `CADisplayLink` hint with
  ///   `CAFrameRateRange` minimum clamped safely to `min(minGameplayFps, maxFps)`
  ///   so Low Power Mode and 60 Hz external displays never receive an invalid
  ///   frame rate range.
  /// - [active] == `false`: pauses/invalidates the ProMotion display link so
  ///   menus, pause overlays, and results do not build unnecessary heat.
  static Future<void> setGameplayActive(
    bool active, {
    int minGameplayFps = defaultMinGameplayFps,
  }) async {
    if (!isSupported) return;
    final clampedMinFps = minGameplayFps.clamp(60, 240);
    final channel = debugChannelOverride ?? _defaultChannel;
    try {
      await channel
          .invokeMethod<void>(
            'setGameplayActive',
            <String, Object>{
              'active': active,
              'minGameplayFps': clampedMinFps,
            },
          )
          .timeout(const Duration(milliseconds: 500));
    } on MissingPluginException {
      // Safe no-op in headless/widget tests or when channel is unregistered.
    } catch (_) {
      // Best-effort performance hint; never disrupt gameplay lifecycle.
    }
  }
}
