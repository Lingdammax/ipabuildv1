import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Snapshot of the Windows native display and anti-touch-gesture state returned
/// by the `chuniport/windows_display` platform channel.
@immutable
class WindowsDisplayState {
  const WindowsDisplayState({
    required this.exclusiveFullscreen,
    required this.touchGesturesBlocked,
    required this.isWindows,
  });

  final bool exclusiveFullscreen;
  final bool touchGesturesBlocked;
  final bool isWindows;

  static const WindowsDisplayState unsupported = WindowsDisplayState(
    exclusiveFullscreen: false,
    touchGesturesBlocked: false,
    isWindows: false,
  );

  @override
  bool operator ==(Object other) {
    return other is WindowsDisplayState &&
        other.exclusiveFullscreen == exclusiveFullscreen &&
        other.touchGesturesBlocked == touchGesturesBlocked &&
        other.isWindows == isWindows;
  }

  @override
  int get hashCode =>
      Object.hash(exclusiveFullscreen, touchGesturesBlocked, isWindows);

  @override
  String toString() =>
      'WindowsDisplayState(exclusiveFullscreen: $exclusiveFullscreen, '
      'touchGesturesBlocked: $touchGesturesBlocked, isWindows: $isWindows)';
}

/// Bridges Dart application settings & hotkeys to the Win32 `FlutterWindow`
/// exclusive fullscreen + anti-touch-edge-gesture implementation via the
/// `chuniport/windows_display` [MethodChannel].
///
/// Gracefully acts as a safe no-op on non-Windows platforms, headless
/// `flutter test` runs, and `--capture-showcase` automated capture runs.
class WindowsDisplayController extends ChangeNotifier {
  WindowsDisplayController({
    MethodChannel? channel,
    this.isWindowsOverride,
    this.isTestEnvironmentOverride,
    this.suppressOverride,
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'chuniport/windows_display';

  /// Set to `true` during `--capture-showcase` runs so automated 1920x1080
  /// showcase captures stay deterministic and never hijack the host display.
  static bool suppressForShowcaseCapture = false;

  final MethodChannel _channel;
  final bool? isWindowsOverride;
  final bool? isTestEnvironmentOverride;
  final bool? suppressOverride;

  bool _exclusiveFullscreen = false;
  bool _touchGesturesBlocked = false;
  bool _disposed = false;

  bool get isWindows {
    if (isWindowsOverride != null) return isWindowsOverride!;
    if (kIsWeb) return false;
    try {
      return Platform.isWindows;
    } catch (_) {
      return false;
    }
  }

  bool get isHeadlessTest {
    if (isTestEnvironmentOverride != null) return isTestEnvironmentOverride!;
    if (kIsWeb) return false;
    try {
      return Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  bool get isSuppressed {
    if (suppressOverride != null) return suppressOverride!;
    if (suppressForShowcaseCapture) return true;
    if (kIsWeb) return false;
    try {
      final envCapture = Platform.environment['CHUNI_CAPTURE_SHOWCASE']?.trim();
      if (envCapture != null && envCapture.isNotEmpty) {
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// True only when native Win32 display channel calls should be issued.
  bool get isSupported => isWindows && !isHeadlessTest && !isSuppressed;

  bool get isExclusiveFullscreen => _exclusiveFullscreen;
  bool get isTouchGesturesBlocked => _touchGesturesBlocked;

  /// Enters or exits Windows exclusive fullscreen (and automatically toggles
  /// Win32 anti-touch-edge-gesture protection in sync).
  Future<bool> setExclusiveFullscreen(bool enabled) async {
    if (!isSupported) {
      return false;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'setExclusiveFullscreen',
        <String, dynamic>{'enabled': enabled},
      );
      final nextFullscreen = result ?? enabled;
      final changed = _exclusiveFullscreen != nextFullscreen ||
          _touchGesturesBlocked != nextFullscreen;
      _exclusiveFullscreen = nextFullscreen;
      _touchGesturesBlocked = nextFullscreen;
      if (changed && !_disposed) {
        notifyListeners();
      }
      return _exclusiveFullscreen;
    } on MissingPluginException {
      return _exclusiveFullscreen;
    } on PlatformException {
      return _exclusiveFullscreen;
    }
  }

  /// Independently enables or disables Win32 anti-touch-gesture guards
  /// (`PKEY_EdgeGesture_DisableTouchWhenFullscreen`, tablet pen service flags,
  /// `SetGestureConfig`, and `SetWindowFeedbackSetting`).
  Future<bool> setTouchGestureGuard(bool enabled) async {
    if (!isSupported) {
      return false;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'setTouchGestureGuard',
        <String, dynamic>{'enabled': enabled},
      );
      final nextGuard = result ?? enabled;
      final changed = _touchGesturesBlocked != nextGuard;
      _touchGesturesBlocked = nextGuard;
      if (changed && !_disposed) {
        notifyListeners();
      }
      return _touchGesturesBlocked;
    } on MissingPluginException {
      return _touchGesturesBlocked;
    } on PlatformException {
      return _touchGesturesBlocked;
    }
  }

  /// Queries the current native display state from the Win32 runner.
  Future<WindowsDisplayState> getDisplayState() async {
    if (!isSupported) {
      return WindowsDisplayState(
        exclusiveFullscreen: false,
        touchGesturesBlocked: false,
        isWindows: isWindows,
      );
    }
    try {
      final raw = await _channel.invokeMethod<Object?>('getDisplayState');
      if (raw is Map) {
        final fs = raw['exclusiveFullscreen'] == true;
        final touch = raw['touchGesturesBlocked'] == true;
        final win = raw['isWindows'] == true;
        final changed =
            _exclusiveFullscreen != fs || _touchGesturesBlocked != touch;
        _exclusiveFullscreen = fs;
        _touchGesturesBlocked = touch;
        if (changed && !_disposed) {
          notifyListeners();
        }
        return WindowsDisplayState(
          exclusiveFullscreen: fs,
          touchGesturesBlocked: touch,
          isWindows: win,
        );
      }
    } on MissingPluginException {
      // Safe fallback when runner channel is absent.
    } on PlatformException {
      // Safe fallback on platform error.
    }
    return WindowsDisplayState(
      exclusiveFullscreen: _exclusiveFullscreen,
      touchGesturesBlocked: _touchGesturesBlocked,
      isWindows: isWindows,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
