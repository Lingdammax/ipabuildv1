import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Native iOS Files app `.chupack` picker bridge (`chuniport/ios_file_picker`).
///
/// Opens iOS `UIDocumentPickerViewController` (`UTType.item` on iOS 14+,
/// `public.item` on iOS 13) so custom `.chupack` extensions are always
/// selectable. If the chosen file is already inside the app's `Documents/`
/// directory, the native side returns its path immediately (0 ms, 0 copy);
/// otherwise it streams the file into `Documents/<fileName>` on a background
/// queue without loading multi-GB archives into memory.
///
/// On non-iOS platforms, [pickChupackToDocuments] safely returns `null`
/// without invoking any platform channel.
class IosChupackPicker {
  IosChupackPicker._();

  static const String channelName = 'chuniport/ios_file_picker';
  static const String pickMethodName = 'pickChupackToDocuments';

  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  /// Last error message recorded during [pickChupackToDocuments], or `null`
  /// when the last invocation succeeded, was cancelled, or ran on non-iOS.
  static String? lastError;

  /// Returns `true` when running on iOS (or when [isIosOverride] is `true`).
  static bool isSupported({bool? isIosOverride}) {
    return isIosOverride ?? (!kIsWeb && Platform.isIOS);
  }

  /// Presents the native iOS Files picker and returns the resolved path inside
  /// the app's `Documents/` directory, or `null` if cancelled, unsupported on
  /// this platform, or if an error occurred.
  ///
  /// Injectable [channel] and [isIosOverride] are provided for unit tests.
  static Future<String?> pickChupackToDocuments({
    MethodChannel? channel,
    bool? isIosOverride,
    void Function(String message)? onError,
  }) async {
    lastError = null;
    if (!isSupported(isIosOverride: isIosOverride)) {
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
          : 'iOS file picker plugin unavailable';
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
