import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'sfx_synthesizer.dart';

/// Dart bridge to the native iOS `AVAudioEngine` + RAM `AVAudioPCMBuffer`
/// 16-voice polyphonic SFX mixer (`ios/Runner/ChuniIosAudioMixer.swift`).
///
/// Safe no-op on non-iOS platforms and headless `flutter test` runs. Accepts an
/// injectable [MethodChannel] and [isIosOverride] for deterministic unit tests.
class IosLowLatencySfxBridge {
  IosLowLatencySfxBridge({
    MethodChannel? channel,
    this.isIosOverride,
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'chuniport/ios_sfx';

  final MethodChannel _channel;
  final bool? isIosOverride;

  bool _available = true;
  bool _disposed = false;
  double _masterVolume = 1.0;
  bool _hasExplicitVolume = false;
  final Set<SfxKind> _preloadedKinds = <SfxKind>{};

  /// Whether this bridge targets iOS (or an explicit test override).
  bool get isSupported => isIosOverride ?? (!kIsWeb && Platform.isIOS);

  /// Whether the native mixer channel is supported, alive, and not disposed.
  bool get isAvailable => isSupported && _available && !_disposed;

  /// Current master SFX mixer volume synced to native `mainMixerNode.outputVolume`.
  double get masterVolume => _masterVolume;

  /// Read-only set of [SfxKind] cues currently resident in native RAM buffers.
  Set<SfxKind> get preloadedKinds => Set<SfxKind>.unmodifiable(_preloadedKinds);

  /// Whether [kind] has been preloaded into the native iOS mixer.
  bool isKindPreloaded(SfxKind kind) => _preloadedKinds.contains(kind);

  /// Probes and warms up the native iOS `AVAudioEngine` mixer (including
  /// configuring the 5 ms `AVAudioSession` I/O buffer duration).
  ///
  /// Returns `false` safely on non-iOS platforms or if the native channel is
  /// unavailable (e.g. headless unit tests).
  Future<bool> initialize() async {
    if (!isSupported || _disposed) return false;
    try {
      final ready = await _channel
          .invokeMethod<bool>('initialize')
          .timeout(const Duration(milliseconds: 1000));
      _available = ready == true;
      if (_available && _hasExplicitVolume) {
        setVolume(_masterVolume);
      }
      return _available;
    } on MissingPluginException {
      _available = false;
      return false;
    } catch (_) {
      _available = false;
      return false;
    }
  }

  /// Synchronizes the global SFX volume (`0.0..1.0`) directly to the native
  /// `AVAudioEngine.mainMixerNode.outputVolume` so live slider changes in
  /// UserBox or the Pause Menu take effect immediately on both ringing tails
  /// and subsequent note hits.
  void setVolume(double volume) {
    if (_disposed) return;
    final clamped = volume.clamp(0.0, 1.0);
    _masterVolume = clamped;
    _hasExplicitVolume = true;
    if (!isAvailable) return;

    unawaited(
      _channel
          .invokeMethod<void>(
            'setVolume',
            <String, Object>{'volume': clamped},
          )
          .catchError((Object error) {
        if (error is MissingPluginException) {
          _available = false;
        }
      }),
    );
  }

  /// Decodes a local WAV file at [wavPath] once into a RAM `AVAudioPCMBuffer`
  /// on the native iOS background decode queue.
  Future<bool> preload(SfxKind kind, String wavPath) async {
    if (!isSupported || _disposed || wavPath.isEmpty) return false;
    try {
      final loaded = await _channel
          .invokeMethod<bool>(
            'preload',
            <String, Object>{
              'kind': kind.name,
              'path': wavPath,
            },
          )
          .timeout(const Duration(milliseconds: 2000));
      if (loaded == true) {
        _available = true;
        _preloadedKinds.add(kind);
        return true;
      }
      _preloadedKinds.remove(kind);
      return false;
    } on MissingPluginException {
      _available = false;
      _preloadedKinds.remove(kind);
      return false;
    } catch (_) {
      _preloadedKinds.remove(kind);
      return false;
    }
  }

  /// Dispatches a non-blocking, fire-and-forget sub-millisecond SFX trigger to
  /// the native iOS 16-voice `AVAudioPlayerNode` ring buffer.
  ///
  /// [volume] is the per-hit gain multiplier (`0.0..1.0`), multiplied by native
  /// `mainMixerNode.outputVolume` ([masterVolume]) inside CoreAudio.
  ///
  /// If the native channel returns `false` or throws an error, invokes
  /// [onFallbackNeeded] (if provided) so the caller can gracefully fall back
  /// without silencing gameplay SFX or leaking uncaught async exceptions.
  void play(
    SfxKind kind,
    double volume, {
    VoidCallback? onFallbackNeeded,
  }) {
    if (_disposed) return;
    final clamped = volume.clamp(0.0, 1.0);
    if (clamped <= 0.001 || _masterVolume <= 0.001) return;
    if (!isAvailable) {
      onFallbackNeeded?.call();
      return;
    }

    unawaited(
      _channel
          .invokeMethod<bool>(
            'play',
            <String, Object>{
              'kind': kind.name,
              'volume': clamped,
            },
          )
          .then((bool? played) {
        if (played == false && !_disposed) {
          onFallbackNeeded?.call();
        }
      }).catchError((Object error) {
        if (error is MissingPluginException) {
          _available = false;
        }
        if (!_disposed) {
          onFallbackNeeded?.call();
        }
      }),
    );
  }

  /// Immediately stops all 16 native voice nodes while keeping preloaded RAM
  /// buffers and `AVAudioEngine` warm for the next song.
  Future<void> stopAll() async {
    if (!isAvailable) return;
    try {
      await _channel
          .invokeMethod<void>('stopAll')
          .timeout(const Duration(milliseconds: 400));
    } on MissingPluginException {
      _available = false;
    } catch (_) {}
  }

  /// Stops the native `AVAudioEngine` and releases cached PCM buffers.
  Future<void> dispose() async {
    if (_disposed) return;
    final shouldNotifyNative = isAvailable;
    _disposed = true;
    _available = false;
    _preloadedKinds.clear();

    if (!shouldNotifyNative) return;
    try {
      await _channel
          .invokeMethod<void>('dispose')
          .timeout(const Duration(milliseconds: 400));
    } catch (_) {}
  }
}
