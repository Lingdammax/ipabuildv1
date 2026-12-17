import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Native Android SAF `.chupack` picker bridge (`chuniport/android_file_picker`).
///
/// Opens Android's `Intent.ACTION_OPEN_DOCUMENT` (`*/*`) so custom `.chupack`
/// archives are selectable from Downloads, internal storage, SD cards, and
/// USB-OTG without dangerous storage permissions. On the native Kotlin side,
/// if the chosen file already exists in `ChuniMatePacks/` with identical byte
/// size, its path is returned immediately with 0 copy; otherwise it is streamed
/// on a background thread with a fixed 4 MiB buffer into a `.tmp` file and
/// atomically renamed into place (safe even for 7.2 GB archives).
///
/// On non-Android platforms, [pickChupackToExternalDir] safely returns `null`
/// without invoking any platform channel.
class AndroidChupackPicker {
  AndroidChupackPicker._();

  static const String channelName = 'chuniport/android_file_picker';
  static const String pickMethodName = 'pickChupackToExternalDir';

  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  /// Last error message recorded during [pickChupackToExternalDir], or `null`
  /// when the last invocation succeeded, was cancelled, or ran on non-Android.
  static String? lastError;

  /// Returns `true` when running on Android (or when [isAndroidOverride] is `true`).
  static bool isSupported({bool? isAndroidOverride}) {
    return isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
  }

  /// Presents the native Android SAF document picker and returns the resolved
  /// path inside `ChuniMatePacks/`, or `null` if cancelled, unsupported on
  /// this platform, or if an error occurred.
  ///
  /// Injectable [channel] and [isAndroidOverride] are provided for unit tests.
  static Future<String?> pickChupackToExternalDir({
    MethodChannel? channel,
    bool? isAndroidOverride,
    void Function(String message)? onError,
  }) async {
    lastError = null;
    if (!isSupported(isAndroidOverride: isAndroidOverride)) {
      return null;
    }
    final activeChannel = channel ?? _defaultChannel;
    try {
      final result = await activeChannel.invokeMethod<String>(pickMethodName);
      final trimmed = result?.trim();
      if (trimmed == null || trimmed.isEmpty) {
        return null;
      }
      return trimmed;
    } on MissingPluginException catch (e) {
      final msg = e.message?.trim().isNotEmpty == true
          ? e.message!.trim()
          : 'Android file picker plugin unavailable';
      lastError = msg;
      onError?.call(msg);
      return null;
    } on PlatformException catch (e) {
      final msg = e.message?.trim().isNotEmpty == true
          ? '${e.code}: ${e.message!.trim()}'
          : e.code;
      lastError = msg;
      onError?.call(msg);
      return null;
    } catch (e) {
      final msg = e.toString();
      lastError = msg;
      onError?.call(msg);
      return null;
    }
  }
}
