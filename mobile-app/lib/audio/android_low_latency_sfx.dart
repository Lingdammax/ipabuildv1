import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import 'sfx_synthesizer.dart';

typedef _ChuniAndroidSfxInitNative = Int32 Function();
typedef _ChuniAndroidSfxInitDart = int Function();

typedef _ChuniAndroidSfxLoadWavNative = Int32 Function(
  Int32 soundId,
  Pointer<Utf8> filePath,
);
typedef _ChuniAndroidSfxLoadWavDart = int Function(
  int soundId,
  Pointer<Utf8> filePath,
);

typedef _ChuniAndroidSfxTriggerNative = Int32 Function(
  Int32 soundId,
  Float gain,
);
typedef _ChuniAndroidSfxTriggerDart = int Function(
  int soundId,
  double gain,
);

typedef _ChuniAndroidSfxSetMasterVolumeNative = Void Function(Float volume);
typedef _ChuniAndroidSfxSetMasterVolumeDart = void Function(double volume);

typedef _ChuniAndroidSfxVoidNative = Void Function();
typedef _ChuniAndroidSfxVoidDart = void Function();

/// Low-level native backend abstraction for `libchuni_android_audio.so`.
///
/// Injectable in unit tests so Android FFI routing, volume sync, and fallback
/// behavior can be verified deterministically on desktop/CI hosts.
abstract class AndroidNativeAudioBackend {
  int init();
  int loadWav(int soundId, String filePath);
  int trigger(int soundId, double gain);
  void setMasterVolume(double volume);
  void pause();
  void resume();
  void stopAll();
  void dispose();
}

class _FfiAndroidNativeAudioBackend implements AndroidNativeAudioBackend {
  _FfiAndroidNativeAudioBackend._(
    this._initFn,
    this._loadWavFn,
    this._triggerFn,
    this._setMasterVolumeFn,
    this._pauseFn,
    this._resumeFn,
    this._stopAllFn,
    this._disposeFn,
  );

  static const String libraryName = 'libchuni_android_audio.so';

  final _ChuniAndroidSfxInitDart _initFn;
  final _ChuniAndroidSfxLoadWavDart _loadWavFn;
  final _ChuniAndroidSfxTriggerDart _triggerFn;
  final _ChuniAndroidSfxSetMasterVolumeDart _setMasterVolumeFn;
  final _ChuniAndroidSfxVoidDart _pauseFn;
  final _ChuniAndroidSfxVoidDart _resumeFn;
  final _ChuniAndroidSfxVoidDart? _stopAllFn;
  final _ChuniAndroidSfxVoidDart _disposeFn;

  static _FfiAndroidNativeAudioBackend? tryOpen() {
    try {
      final lib = DynamicLibrary.open(libraryName);
      final initFn = lib.lookupFunction<_ChuniAndroidSfxInitNative,
          _ChuniAndroidSfxInitDart>('chuni_android_sfx_init');
      final loadWavFn = lib.lookupFunction<_ChuniAndroidSfxLoadWavNative,
          _ChuniAndroidSfxLoadWavDart>('chuni_android_sfx_load_wav');
      final triggerFn = lib.lookupFunction<_ChuniAndroidSfxTriggerNative,
          _ChuniAndroidSfxTriggerDart>('chuni_android_sfx_trigger');
      final setMasterVolumeFn = lib.lookupFunction<
          _ChuniAndroidSfxSetMasterVolumeNative,
          _ChuniAndroidSfxSetMasterVolumeDart>(
        'chuni_android_sfx_set_master_volume',
      );
      final pauseFn = lib.lookupFunction<_ChuniAndroidSfxVoidNative,
          _ChuniAndroidSfxVoidDart>('chuni_android_sfx_pause');
      final resumeFn = lib.lookupFunction<_ChuniAndroidSfxVoidNative,
          _ChuniAndroidSfxVoidDart>('chuni_android_sfx_resume');
      final disposeFn = lib.lookupFunction<_ChuniAndroidSfxVoidNative,
          _ChuniAndroidSfxVoidDart>('chuni_android_sfx_dispose');
      final stopAllFn = lib.providesSymbol('chuni_android_sfx_stop_all')
          ? lib.lookupFunction<_ChuniAndroidSfxVoidNative,
              _ChuniAndroidSfxVoidDart>('chuni_android_sfx_stop_all')
          : null;

      return _FfiAndroidNativeAudioBackend._(
        initFn,
        loadWavFn,
        triggerFn,
        setMasterVolumeFn,
        pauseFn,
        resumeFn,
        stopAllFn,
        disposeFn,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  int init() => _initFn();

  @override
  int loadWav(int soundId, String filePath) {
    final pathPtr = filePath.toNativeUtf8();
    try {
      return _loadWavFn(soundId, pathPtr);
    } finally {
      malloc.free(pathPtr);
    }
  }

  @override
  int trigger(int soundId, double gain) => _triggerFn(soundId, gain);

  @override
  void setMasterVolume(double volume) => _setMasterVolumeFn(volume);

  @override
  void pause() => _pauseFn();

  @override
  void resume() => _resumeFn();

  @override
  void stopAll() => _stopAllFn?.call();

  @override
  void dispose() => _disposeFn();
}

/// Dart `dart:ffi` bridge to the native Android C++17 AAudio 32-voice lock-free
/// RAM PCM SFX mixer (`libchuni_android_audio.so`).
///
/// - Zero MethodChannel IPC and zero Android Main Looper blocking on hit SFX!
/// - Uses `AAUDIO_SHARING_MODE_SHARED` with zero AudioFocus requests so
///   gameplay BGM `MediaPlayer` is 100% undisturbed.
/// - Transparently returns `false` on non-Android platforms, API < 26, or if
///   `libchuni_android_audio.so` fails to load, allowing `ChuniAudioEngine` to
///   fall back cleanly to SoundPool (AND-2a).
class AndroidLowLatencySfxBridge {
  AndroidLowLatencySfxBridge({
    this.backendOverride,
    this.isAndroidOverride,
  });

  static const String libraryName = _FfiAndroidNativeAudioBackend.libraryName;
  static const int maxSoundSlots = 32;

  final AndroidNativeAudioBackend? backendOverride;
  final bool? isAndroidOverride;

  AndroidNativeAudioBackend? _backend;
  bool _initialized = false;
  bool _available = false;
  bool _disposed = false;
  double _masterVolume = 1.0;
  bool _hasExplicitVolume = false;
  int _preloadedMask = 0;
  final Set<SfxKind> _preloadedKinds = <SfxKind>{};

  /// Whether this bridge targets Android (or an explicit test override).
  bool get isSupported =>
      isAndroidOverride ??
      (!kIsWeb &&
          Platform.isAndroid &&
          defaultTargetPlatform == TargetPlatform.android);

  /// Whether the native AAudio mixer is loaded, running, and not disposed.
  bool get isAvailable => isSupported && _available && !_disposed;

  /// Current master SFX mixer volume (`0.0..1.0`).
  double get masterVolume => _masterVolume;

  /// Read-only set of [SfxKind] cues currently loaded in native RAM buffers.
  Set<SfxKind> get preloadedKinds => Set<SfxKind>.unmodifiable(_preloadedKinds);

  /// Fast O(1) bitmask check for whether [kind] is loaded in native RAM.
  bool isKindPreloaded(SfxKind kind) {
    final idx = kind.index;
    if (idx < 0 || idx >= maxSoundSlots) return false;
    return (_preloadedMask & (1 << idx)) != 0;
  }

  /// Opens `libchuni_android_audio.so` and starts the shared low-latency AAudio
  /// 32-voice output stream. Returns `false` safely on API < 26 or load errors.
  bool initialize() {
    if (!isSupported || _disposed) return false;
    if (_initialized) return _available;
    _initialized = true;

    try {
      _backend = backendOverride ?? _FfiAndroidNativeAudioBackend.tryOpen();
      if (_backend == null) {
        _available = false;
        return false;
      }
      final ready = _backend!.init() != 0;
      _available = ready;
      if (_available && _hasExplicitVolume) {
        _backend!.setMasterVolume(_masterVolume);
      }
      return _available;
    } catch (_) {
      _available = false;
      return false;
    }
  }

  /// Decodes and resamples a local PCM WAV file at [wavPath] into the native
  /// RAM slot for [kind]. Returns `false` cleanly on unsupported/invalid files.
  bool loadWav(SfxKind kind, String wavPath) {
    if (!isAvailable || wavPath.isEmpty) return false;
    final idx = kind.index;
    if (idx < 0 || idx >= maxSoundSlots) return false;
    final backend = _backend;
    if (backend == null) return false;

    try {
      final loaded = backend.loadWav(idx, wavPath) != 0;
      if (loaded) {
        _preloadedMask |= (1 << idx);
        _preloadedKinds.add(kind);
        return true;
      }
      _preloadedMask &= ~(1 << idx);
      _preloadedKinds.remove(kind);
      return false;
    } catch (_) {
      _preloadedMask &= ~(1 << idx);
      _preloadedKinds.remove(kind);
      return false;
    }
  }

  /// Lock-free synchronous FFI trigger (`< 1 us`, 0 MethodChannel IPC, 0 alloc).
  ///
  /// [gain] is the per-hit multiplier (`0.0..1.0`), multiplied by
  /// [masterVolume] inside the AAudio real-time callback.
  ///
  /// Returns `true` if accepted by the native mixer (or muted), or `false` if
  /// the caller should fall back to SoundPool for this trigger.
  bool trigger(SfxKind kind, double gain) {
    if (_disposed || !_available) return false;
    final idx = kind.index;
    if (idx < 0 || idx >= maxSoundSlots) return false;
    if ((_preloadedMask & (1 << idx)) == 0) return false;

    final clamped = gain.clamp(0.0, 1.0);
    if (clamped <= 0.001 || _masterVolume <= 0.001) return true;

    final backend = _backend;
    if (backend == null) return false;
    try {
      return backend.trigger(idx, clamped) != 0;
    } catch (_) {
      return false;
    }
  }

  /// Synchronizes global SFX volume (`0.0..1.0`) atomically to the native mixer.
  void setMasterVolume(double volume) {
    if (_disposed) return;
    final clamped = volume.clamp(0.0, 1.0);
    _masterVolume = clamped;
    _hasExplicitVolume = true;
    if (!isAvailable) return;
    try {
      _backend?.setMasterVolume(clamped);
    } catch (_) {}
  }

  /// Pauses the native AAudio stream (e.g. when app enters background).
  void pause() {
    if (!isAvailable) return;
    try {
      _backend?.pause();
    } catch (_) {}
  }

  /// Resumes (or reopens if disconnected) the native AAudio stream.
  void resume() {
    if (!isAvailable) return;
    try {
      _backend?.resume();
    } catch (_) {}
  }

  /// Immediately silences all 32 active voices while keeping loaded RAM PCM
  /// buffers and the AAudio stream warm across song transitions.
  void stopAll() {
    if (!isAvailable) return;
    try {
      _backend?.stopAll();
    } catch (_) {}
  }

  /// Closes the native AAudio stream and frees all resident RAM PCM buffers.
  void dispose() {
    if (_disposed) return;
    final backend = _backend;
    final shouldDisposeNative = _initialized && backend != null;
    _disposed = true;
    _available = false;
    _preloadedMask = 0;
    _preloadedKinds.clear();
    _backend = null;

    if (!shouldDisposeNative) return;
    try {
      backend.dispose();
    } catch (_) {}
  }
}
