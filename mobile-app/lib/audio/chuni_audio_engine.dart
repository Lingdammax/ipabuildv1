import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core_types/core_types.dart';
import 'android_low_latency_sfx.dart';
import 'audio_clock_pll.dart';
import 'chu_sfx_resolver.dart';
import 'ios_low_latency_sfx.dart';
import 'sfx_synthesizer.dart';

export 'android_low_latency_sfx.dart';

/// Default round-robin polyphony voice allocation for dedicated gameplay SFX pools.
///
/// UI & transition SFX kinds share a compact low-latency pool automatically so
/// native OS `AudioPlayer` session counts stay lean across Android, iOS, and Windows.
const Map<SfxKind, int> defaultSfxPoolSizes = {
  SfxKind.tap: 5,
  SfxKind.exTap: 3,
  SfxKind.flick: 2,
  SfxKind.air: 2,
  SfxKind.airUp: 2,
  SfxKind.airDown: 2,
  SfxKind.airAction: 2,
  SfxKind.slide: 2,
  SfxKind.hold: 2,
  SfxKind.holdTick: 2,
  SfxKind.damage: 1,
  SfxKind.metronome: 2,
  SfxKind.metronomeAccent: 1,
};

/// Multi-channel low-latency CHUNITHM arcade audio engine implementing
/// [ChuniAudioController].
///
/// Channels:
/// - **Gameplay BGM + PLL Clock**: Plays song `.wav`/`.ogg`/`.mp3` files with
///   `0.5x ~ 1.5x` playback rate control, precise `seekBgm(ms)` for A-B loop
///   practice, and [AudioClockPll] anti-jitter synchronization.
/// - **System BGM (`ArcadeBgmKind`)**: Crossfading looping screen BGM
///   (`titleAttract`, `songSelect`, `resultClear`, `resultFail`, `testMenuSilent`)
///   loaded from `extracted_audio_kit/` or decoded from `chu.awb` via bridge.
/// - **250ms Debounced Song Preview**: Smoothly ducks Select BGM and fades in
///   the selected song's real preview track after 250 ms of coverflow dwell,
///   then restores Select BGM cleanly on [stopSongPreview].
/// - **Gameplay & UI SFX (`SfxKind`)**: Dedicated low-latency round-robin pools
///   for rhythm hits + shared low-latency UI pool for songwheel, shutter, card
///   scan, and result chimes.
/// - **System Voices (`ArcadeVoiceKind`)**: Mismatched entry & song-end system
///   voices are disabled by default (silent no-op unless an authentic clip is
///   explicitly registered via [registerVoicePath]).
/// - **Zero Synthetic/AI Audio**: `ChuniAudioEngine` NEVER generates or plays
///   procedural sine/noise fallback tones — every SFX and BGM cue is strictly
///   backed by authentic game assets (`extracted_audio_kit/` or live `chu.awb`
///   cues decoded via bridge), and any unmounted cue remains cleanly silent.
/// - **Graceful Degradation**: 100% safe headless/test operation when
///   `enableHardwareAudio: false` or when platform channels are unavailable.
class ChuniAudioEngine implements ChuniAudioController {
  ChuniAudioEngine({
    AudioClockPll? clockPll,
    SfxBank? sfxBank,
    Map<SfxKind, int> sfxPoolSizes = defaultSfxPoolSizes,
    this.enableHardwareAudio = true,
    ChuSfxResolver? resolver,
    this.previewDebounceDuration = const Duration(milliseconds: 250),
    this.previewFadeDuration = const Duration(milliseconds: 240),
    this.defaultPreviewStartMs = 28000.0,
    IosLowLatencySfxBridge? iosSfxBridge,
    AndroidLowLatencySfxBridge? androidSfxBridge,
    int Function()? monotonicMicros,
    Duration sfxChordCoalesceWindow = const Duration(milliseconds: 12),
  })  : _clockPll = clockPll ?? AudioClockPll(),
        _sfxPoolSizes = Map<SfxKind, int>.unmodifiable(sfxPoolSizes),
        _resolver = resolver ?? ChuSfxResolver.defaults(),
        _iosSfxBridge = iosSfxBridge ?? IosLowLatencySfxBridge(),
        _androidSfxBridge = androidSfxBridge ?? AndroidLowLatencySfxBridge(),
        _monotonicMicros = monotonicMicros ?? _defaultMonotonicMicros,
        _sfxChordCoalesceWindowMicros = sfxChordCoalesceWindow.inMicroseconds;

  static final Stopwatch _sharedSfxClock = Stopwatch()..start();
  static int _defaultMonotonicMicros() => _sharedSfxClock.elapsedMicroseconds;

  static const int _uiSfxPoolSize = 4;
  static const int _answerTapPoolSize = 2;
  static const double _answerTapVolumeScaleThreshold = 0.5;
  static const double _answerTapDefaultScale = 0.45;
  static const double _systemBgmGain = 0.78;
  static const double _previewMinSeekMs = 25000.0;
  static const double _previewMaxSeekMs = 35000.0;

  final AudioClockPll _clockPll;
  final Map<SfxKind, int> _sfxPoolSizes;
  final bool enableHardwareAudio;
  final Duration previewDebounceDuration;
  final Duration previewFadeDuration;
  final double defaultPreviewStartMs;
  final IosLowLatencySfxBridge _iosSfxBridge;
  final AndroidLowLatencySfxBridge _androidSfxBridge;
  final int Function() _monotonicMicros;
  final int _sfxChordCoalesceWindowMicros;

  ChuSfxResolver _resolver;
  bool _initialized = false;
  bool _hardwareAvailable = false;
  bool _useIosNativeSfx = false;
  bool _useAndroidNativeSfx = false;
  bool _disposed = false;

  // Gameplay BGM player & subscriptions
  AudioPlayer? _bgmPlayer;
  StreamSubscription<Duration>? _bgmPosSub;
  StreamSubscription<PlayerState>? _bgmStateSub;

  // System BGM players (dual slot for smooth crossfade)
  AudioPlayer? _systemBgmPlayerA;
  AudioPlayer? _systemBgmPlayerB;
  bool _useSystemSlotA = true;
  ArcadeBgmKind? _activeSystemBgm;
  String? _activeSystemBgmPath;
  bool _isSystemBgmPlaying = false;
  int _systemBgmGeneration = 0;
  double _systemBgmDuckFactor = 1.0;
  double _systemBgmFadeGain = 1.0;
  final Map<ArcadeBgmKind, String> _resolvedSystemBgmPaths = {};

  // Song Select 250ms debounced preview channel
  AudioPlayer? _previewPlayer;
  Timer? _previewDebounceTimer;
  int _previewGeneration = 0;
  int? _pendingPreviewMusicId;
  int? _activePreviewMusicId;
  String? _activePreviewPath;
  double _activePreviewStartMs = 0.0;
  bool _isSongPreviewPlaying = false;
  bool _isSongPreviewPending = false;
  double _previewFadeGain = 0.0;
  final Map<int, String> _songPreviewPaths = {};

  // Dedicated gameplay SFX pools + isolated Answer Sound tap pool + shared UI pool
  final Map<SfxKind, List<AudioPlayer>> _sfxPools = {};
  final Map<SfxKind, List<bool>> _sfxPreloaded = {};
  final Map<SfxKind, List<double?>> _sfxSlotVolumes = {};
  final Map<SfxKind, int> _sfxCursors = {};
  final Map<SfxKind, Source> _sfxSources = {};
  final Map<SfxKind, Uint8List> _nativeSfxOverrides = {};
  final Map<SfxKind, String> _sfxFilePaths = {};
  final Map<SfxKind, int> _lastSfxDispatchMicros = {};
  final List<AudioPlayer> _answerTapPool = [];
  final List<bool> _answerTapPreloaded = [];
  final List<double?> _answerTapSlotVolumes = [];
  int _answerTapCursor = 0;
  int? _lastAnswerTapDispatchMicros;
  final List<AudioPlayer> _uiSfxPool = [];
  int _uiSfxCursor = 0;
  bool _creatingFallbackUiPool = false;

  static bool get _isAndroidRuntime => !kIsWeb && Platform.isAndroid;
  static bool get _isIosRuntime => !kIsWeb && Platform.isIOS;
  static bool get _isWindowsRuntime => !kIsWeb && Platform.isWindows;

  /// Builds the shared rhythm-game [AudioContext] applied before creating any
  /// `AudioPlayer` instances.
  ///
  /// CRITICAL FOR ANDROID: `audioplayers_android` defaults every player's
  /// `audioFocus` to `AudioManager.AUDIOFOCUS_GAIN`. Without setting
  /// [AndroidAudioFocus.none], playing any UI/shutter/hit SFX on Android
  /// immediately steals audio focus from `_bgmPlayer`, dispatching
  /// `AUDIOFOCUS_LOSS (-1)`, permanently pausing gameplay BGM ~300 ms into the
  /// song, and stalling `AudioClockPll` at `00:00.3`!
  ///
  /// Keep `stayAwake: false` so Android never throws `SecurityException` when
  /// `WAKE_LOCK` is not granted.
  static AudioContext buildGameAudioContext() {
    return AudioContext(
      android: const AudioContextAndroid(
        isSpeakerphoneOn: false,
        stayAwake: false,
        contentType: AndroidContentType.music,
        usageType: AndroidUsageType.game,
        audioFocus: AndroidAudioFocus.none,
      ),
      iOS: AudioContextIOS(
        category: AVAudioSessionCategory.playback,
        options: const <AVAudioSessionOptions>{
          AVAudioSessionOptions.mixWithOthers,
        },
      ),
    );
  }

  /// On Android (`audioplayers_android`), `PlayerMode.lowLatency` uses Android
  /// `SoundPool`, which rejects `BytesSource` (`setForSoundPool` throws
  /// `IllegalStateException`) and stalls `setSource` until timeout.
  /// Materialize SFX WAV buffers to local cache files and use `DeviceFileSource`
  /// so `SoundPool` loads them in milliseconds and shares a single `soundId`.
  Future<Source> _buildSfxSource(
    SfxKind kind,
    Uint8List bytes, {
    String? filePath,
    String mimeType = 'audio/wav',
  }) async {
    final needsLocalFile = _isAndroidRuntime ||
        _isIosRuntime ||
        _iosSfxBridge.isSupported ||
        _androidSfxBridge.isSupported;
    if (needsLocalFile) {
      if (filePath != null && filePath.isNotEmpty) {
        try {
          if (await File(filePath).exists()) {
            _sfxFilePaths[kind] = filePath;
            return DeviceFileSource(filePath, mimeType: mimeType);
          }
        } catch (_) {}
      }
      final materialized = await _materializeLocalSfxFile(
        kind,
        bytes,
        mimeType: mimeType,
      );
      if (materialized != null) {
        _sfxFilePaths[kind] = materialized;
        return DeviceFileSource(materialized, mimeType: mimeType);
      }
    }
    return BytesSource(bytes, mimeType: mimeType);
  }

  Future<String?> _materializeLocalSfxFile(
    SfxKind kind,
    Uint8List bytes, {
    String mimeType = 'audio/wav',
  }) async {
    try {
      final ext = switch (mimeType) {
        'audio/ogg' => 'ogg',
        'audio/mpeg' => 'mp3',
        'audio/flac' => 'flac',
        'audio/aac' => 'm4a',
        _ => 'wav',
      };
      final baseDir = _sanitizeWritableCacheDir(_defaultCacheDir) ??
          p.join(Directory.systemTemp.path, 'chunimate_sfx_bank');
      final dir = Directory(baseDir);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final outPath = p.join(dir.path, 'chuni_pool_${kind.name}.$ext');
      final file = File(outPath);
      if (!await file.exists() || await file.length() != bytes.length) {
        await file.writeAsBytes(bytes, flush: true);
      }
      return outPath;
    } catch (_) {
      return null;
    }
  }

  // System Voice channel (strictly explicit registration only; disabled by default)
  AudioPlayer? _voicePlayer;
  final Map<ArcadeVoiceKind, Source> _voiceSources = {};
  final Map<ArcadeVoiceKind, Uint8List> _nativeVoiceOverrides = {};
  final Map<ArcadeVoiceKind, String> _resolvedVoicePaths = {};
  final Map<String, String> _extractedSlotPaths = {};
  ArcadeVoiceKind? _lastTriggeredVoice;
  int _triggeredVoiceCount = 0;
  int _voiceGeneration = 0;
  String? _lastPlayedExtractedSlot;

  // Shared gameplay BGM & mixer state
  String? _loadedBgmPath;
  bool _bgmSourceReady = false;
  bool _isBgmPlaying = false;
  int _bgmGeneration = 0;
  double _bgmVolume = 0.85;
  double _sfxVolume = 0.90;
  double _voiceVolume = 0.92;
  double _playbackRate = 1.0;

  SfxKind? _lastTriggeredSfx;
  int _triggeredSfxCount = 0;
  int _dispatchedSfxCount = 0;
  int _coalescedSfxCount = 0;

  String? _defaultCacheDir;

  /// Exposed PLL synchronizer for telemetry or spec-aligned runtime tuning.
  AudioClockPll get clockPll => _clockPll;

  /// Active `chu.h` & audio-kit resolver.
  ChuSfxResolver get resolver => _resolver;

  /// Always `false`: synthetic/procedural fallback SFX have been completely
  /// removed; every audible SFX comes strictly from real game audio files.
  bool get hasAnySyntheticSfx => false;

  /// Returns the currently active authentic game audio bytes for [kind], or
  /// `null` if no real game audio file has been loaded yet (stays silent).
  Uint8List? activeSfxBytesFor(SfxKind kind) => _nativeSfxOverrides[kind];

  /// Whether [kind] is currently backed by an authentic native/extracted file.
  bool isUsingNativeSfx(SfxKind kind) => _nativeSfxOverrides.containsKey(kind);

  /// Set of all [SfxKind]s currently backed by authentic native/extracted files.
  Set<SfxKind> get nativeLoadedSfxKinds =>
      Set<SfxKind>.unmodifiable(_nativeSfxOverrides.keys);

  /// Returns the currently active authentic voice bytes for [kind], or `null`
  /// when unregistered/disabled (stays silent).
  Uint8List? activeVoiceBytesFor(ArcadeVoiceKind kind) =>
      _nativeVoiceOverrides[kind];

  /// Whether [kind] is currently backed by an authentic voice recording.
  bool isUsingNativeVoice(ArcadeVoiceKind kind) =>
      _nativeVoiceOverrides.containsKey(kind);

  /// Set of all [ArcadeVoiceKind]s backed by authentic recordings.
  Set<ArcadeVoiceKind> get nativeLoadedVoiceKinds =>
      Set<ArcadeVoiceKind>.unmodifiable(_nativeVoiceOverrides.keys);

  /// Resolved file paths for system BGM channels.
  Map<ArcadeBgmKind, String> get resolvedSystemBgmPaths =>
      Map<ArcadeBgmKind, String>.unmodifiable(_resolvedSystemBgmPaths);

  /// Resolved file paths for song previews indexed by musicId / cueId.
  Map<int, String> get resolvedSongPreviewPaths =>
      Map<int, String>.unmodifiable(_songPreviewPaths);

  /// All raw semantic slots discovered from `extracted_audio_kit/` (e.g.
  /// `voice_countdown_3`, `voice_see_you`, `se_start`, `bgm_title`).
  Map<String, String> get resolvedExtractedSlotPaths =>
      Map<String, String>.unmodifiable(_extractedSlotPaths);

  /// Last raw semantic slot triggered via [playExtractedSlot].
  String? get lastPlayedExtractedSlot => _lastPlayedExtractedSlot;

  bool get isInitialized => _initialized;
  bool get isHardwareAudioAvailable => _hardwareAvailable;
  bool get isUsingIosNativeSfx => _useIosNativeSfx;
  IosLowLatencySfxBridge get iosSfxBridge => _iosSfxBridge;
  bool get isUsingAndroidNativeSfx => _useAndroidNativeSfx;
  AndroidLowLatencySfxBridge get androidSfxBridge => _androidSfxBridge;
  bool get isBgmPlaying => _isBgmPlaying;
  bool get isBgmSourceReady => _bgmSourceReady;
  int get bgmGeneration => _bgmGeneration;
  String? get loadedBgmPath => _loadedBgmPath;
  double get bgmVolume => _bgmVolume;
  double get sfxVolume => _sfxVolume;
  double get voiceVolume => _voiceVolume;
  double get playbackRate => _playbackRate;
  double get audioOffsetMs => _clockPll.audioOffsetMs;
  SfxKind? get lastTriggeredSfx => _lastTriggeredSfx;
  int get triggeredSfxCount => _triggeredSfxCount;
  int get dispatchedSfxCount => _dispatchedSfxCount;
  int get coalescedSfxCount => _coalescedSfxCount;

  // System BGM telemetry
  ArcadeBgmKind? get activeSystemBgm => _activeSystemBgm;
  String? get activeSystemBgmPath => _activeSystemBgmPath;
  bool get isSystemBgmPlaying => _isSystemBgmPlaying;
  int get systemBgmGeneration => _systemBgmGeneration;
  double get systemBgmDuckFactor => _systemBgmDuckFactor;
  double get effectiveSystemBgmVolume =>
      (_bgmVolume * _systemBgmGain * _systemBgmFadeGain * _systemBgmDuckFactor)
          .clamp(0.0, 1.0);

  // Song Preview telemetry
  int? get activePreviewMusicId => _activePreviewMusicId;
  int? get pendingPreviewMusicId => _pendingPreviewMusicId;
  String? get activePreviewPath => _activePreviewPath;
  double get activePreviewStartMs => _activePreviewStartMs;
  bool get isSongPreviewPlaying => _isSongPreviewPlaying;
  bool get isSongPreviewPending => _isSongPreviewPending;
  int get previewGeneration => _previewGeneration;
  double get previewDuckLevel => (1.0 - _systemBgmDuckFactor).clamp(0.0, 1.0);

  // Voice telemetry
  ArcadeVoiceKind? get lastTriggeredVoice => _lastTriggeredVoice;
  int get triggeredVoiceCount => _triggeredVoiceCount;

  set audioOffsetMs(double ms) {
    _clockPll.audioOffsetMs = ms;
  }

  /// Updates the PLL configuration (e.g. when aligning to platform-specific tuning).
  void configurePll(AudioClockPllConfig config) {
    _clockPll.config = config;
  }

  /// Applies audio offset and volumes directly from [GameplaySettings].
  void applySettings(GameplaySettings settings) {
    audioOffsetMs = settings.audioOffsetMs;
    setVolumes(bgm: settings.bgmVolume, sfx: settings.sfxVolume);
  }

  /// Sets the default writable cache directory (used on Android to materialize
  /// low-latency SoundPool WAV buffers and cached audio clips without touching
  /// read-only game directories).
  void setWritableCacheDir(String? cacheDir) {
    final safe = _sanitizeWritableCacheDir(cacheDir);
    if (safe != null) {
      _defaultCacheDir = safe;
    }
  }

  /// Registers a resolved file path for a system BGM channel.
  void registerSystemBgmPath(ArcadeBgmKind kind, String filePath) {
    if (kind == ArcadeBgmKind.testMenuSilent || filePath.isEmpty) return;
    _resolvedSystemBgmPaths[kind] = filePath;
  }

  /// Registers a resolved file path for a song's preview audio.
  void registerSongPreviewPath(int musicId, String filePath) {
    if (musicId <= 0 || filePath.isEmpty) return;
    _songPreviewPaths[musicId] = filePath;
  }

  /// Registers and loads an authentic voice file from disk for [kind].
  Future<bool> registerVoicePath(ArcadeVoiceKind kind, String filePath) async {
    if (_disposed || filePath.isEmpty) return false;
    try {
      final file = File(filePath);
      if (!await file.exists()) return false;
      final bytes = await file.readAsBytes();
      if (!ChuSfxResolver.isValidAudioBytesForPath(
        bytes,
        filePath,
        maxDurationSec: ChuSfxResolver.defaultMaxVoiceDurationSec,
        maxBytes: ChuSfxResolver.defaultMaxVoiceBytes,
      )) {
        return false;
      }
      _nativeVoiceOverrides[kind] = bytes;
      _resolvedVoicePaths[kind] = filePath;
      final mime = _inferMimeType(filePath) ?? 'audio/wav';
      _voiceSources[kind] = (_isAndroidRuntime || _isIosRuntime)
          ? DeviceFileSource(filePath, mimeType: mime)
          : BytesSource(bytes, mimeType: mime);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> initialize() async {
    if (_disposed || _initialized) return;

    // Step 1: Zero procedural/synthetic SFX or Voice pre-population.
    // Authentic game audio files are loaded via `discoverAudioKit()` or
    // `loadNativeSfxFromBridge()`; unmounted cues remain cleanly silent.

    if (!enableHardwareAudio) {
      _hardwareAvailable = false;
      _initialized = true;
      return;
    }

    // Step 2: Probe platform audio backend safely without leaking uncaught errors.
    try {
      await AudioPlayer.global
          .ensureInitialized()
          .timeout(const Duration(milliseconds: 1200));
      _hardwareAvailable = true;
    } catch (_) {
      _hardwareAvailable = false;
      _initialized = true;
      return;
    }

    // Step 2b: Configure shared non-exclusive game audio context BEFORE
    // instantiating any AudioPlayer so Android SFX/UI SoundPool channels never
    // steal AudioFocus from gameplay BGM or from each other.
    if (_isAndroidRuntime || _isIosRuntime) {
      try {
        await AudioPlayer.global
            .setAudioContext(buildGameAudioContext())
            .timeout(const Duration(milliseconds: 1000));
      } catch (_) {}
    }

    // Step 2c: On iOS, warm up the native AVAudioEngine + RAM AVAudioPCMBuffer
    // 16/32-voice SFX mixer (5ms I/O buffer). When available, we skip allocating
    // the 28 audioplayers AVPlayer SFX slots entirely.
    if (_iosSfxBridge.isSupported) {
      _useIosNativeSfx = await _iosSfxBridge.initialize();
      if (_useIosNativeSfx) {
        _iosSfxBridge.setVolume(_sfxVolume);
      }
    }

    // Step 2d: On Android (API 26+), warm up the native C++17 AAudio 32-voice
    // lock-free RAM PCM mixer (`AAUDIO_SHARING_MODE_SHARED`, zero AudioFocus).
    // If unavailable (API < 26 or library load failure), transparently falls
    // back to improved SoundPool pools (AND-2a).
    if (_androidSfxBridge.isSupported) {
      _useAndroidNativeSfx = _androidSfxBridge.initialize();
      if (_useAndroidNativeSfx) {
        _androidSfxBridge.setMasterVolume(_sfxVolume);
      }
    }

    // Step 3: Initialize gameplay BGM player (mediaPlayer mode for seeking & rate).
    try {
      final bgm = AudioPlayer(playerId: 'chuni_bgm_main');
      await bgm
          .setPlayerMode(PlayerMode.mediaPlayer)
          .timeout(const Duration(milliseconds: 1000));
      await bgm
          .setReleaseMode(ReleaseMode.stop)
          .timeout(const Duration(milliseconds: 1000));
      await bgm
          .setVolume(_bgmVolume)
          .timeout(const Duration(milliseconds: 1000));

      _bgmPosSub = bgm.onPositionChanged.listen(
        (Duration pos) {
          if (_isBgmPlaying && !_disposed) {
            _clockPll.onHardwarePosition(
              pos.inMicroseconds / 1000.0,
              epoch: _clockPll.clockEpoch,
            );
          }
        },
        onError: (_) {},
      );

      // Apply platform baseline pipeline latency (iOS 18ms, Windows 22ms, Android 32ms)
      // when using real hardware audioPlayers backend, if not already customized.
      if (_clockPll.config.hardwareLatencyMs == 0.0) {
        final platformBaseline =
            AudioClockPllConfig.forPlatform(defaultTargetPlatform);
        _clockPll.config = _clockPll.config.copyWith(
          hardwareLatencyMs: platformBaseline.hardwareLatencyMs,
        );
      }

      _bgmStateSub = bgm.onPlayerStateChanged.listen(
        (PlayerState state) {
          if (state == PlayerState.completed) {
            _isBgmPlaying = false;
            _clockPll.pause();
          }
        },
        onError: (_) {},
      );

      _bgmPlayer = bgm;
    } catch (_) {
      _hardwareAvailable = false;
      _bgmPlayer = null;
      _initialized = true;
      return;
    }

    // Step 4: Initialize System BGM crossfade pair, Song Preview, & System Voice
    // players concurrently with strict timeouts so startup stays sub-second.
    final mediaPlayers = await Future.wait<AudioPlayer?>(<Future<AudioPlayer?>>[
      _createMediaPlayer('chuni_sys_bgm_a', loop: true),
      _createMediaPlayer('chuni_sys_bgm_b', loop: true),
      _createMediaPlayer('chuni_song_preview', loop: true),
      _createMediaPlayer('chuni_system_voice', loop: false),
    ]);
    _systemBgmPlayerA = mediaPlayers[0];
    _systemBgmPlayerB = mediaPlayers[1];
    _previewPlayer = mediaPlayers[2];
    _voicePlayer = mediaPlayers[3];

    // Step 5: Pre-allocate dedicated low-latency pools for gameplay hit SFX
    // concurrently under a strict total startup budget so slow emulators can
    // never stall splash boot. When iOS AVAudioEngine or Android AAudio native
    // RAM mixer is active, skip creating the 28 audioplayers SFX slots entirely.
    if (!_useIosNativeSfx && !_useAndroidNativeSfx) {
      try {
        await _initializeSfxPools().timeout(const Duration(seconds: 3));
      } catch (_) {
        // Partial pool allocation is safe; remaining slots degrade gracefully.
      }
    }

    _initialized = true;
  }

  Future<void> _initializeSfxPools() async {
    final poolFutures = <Future<void>>[];

    for (final entry in _sfxPoolSizes.entries) {
      final kind = entry.key;
      // Keep Android polyphony compact (SoundPool max 32 total streams across app)
      // while preserving crisp multi-finger chords.
      final maxPerKind = _isAndroidRuntime ? 2 : 8;
      final count = entry.value.clamp(1, maxPerKind);
      final source = _sfxSources[kind];
      final canUseLowLatency =
          !_isAndroidRuntime || source == null || source is! BytesSource;
      final targetMode =
          canUseLowLatency ? PlayerMode.lowLatency : PlayerMode.mediaPlayer;

      poolFutures.add(() async {
        final pool = <AudioPlayer>[];
        final preloaded = <bool>[];
        final slotVolumes = <double?>[];
        for (var i = 0; i < count; i++) {
          if (_disposed) break;
          try {
            final player = AudioPlayer(playerId: 'chuni_sfx_${kind.name}_$i');
            await player
                .setPlayerMode(targetMode)
                .timeout(const Duration(milliseconds: 800));
            await player
                .setReleaseMode(ReleaseMode.stop)
                .timeout(const Duration(milliseconds: 800));
            await player
                .setVolume(_sfxVolume)
                .timeout(const Duration(milliseconds: 800));

            var didPreload = false;
            if (source != null) {
              try {
                await player
                    .setSource(source)
                    .timeout(const Duration(milliseconds: 800));
                didPreload = true;
              } catch (_) {
                didPreload = false;
              }
            }

            pool.add(player);
            preloaded.add(didPreload);
            slotVolumes.add(_sfxVolume);
          } catch (_) {
            // Stop growing this pool if the platform limits player instances.
            break;
          }
        }

        if (pool.isNotEmpty) {
          _sfxPools[kind] = pool;
          _sfxPreloaded[kind] = preloaded;
          _sfxSlotVolumes[kind] = slotVolumes;
          _sfxCursors[kind] = 0;
        }
      }());
    }

    // Step 5b (AND-2a): Dedicated pre-leveled Answer Sound tap pool
    // (`0.45 * _sfxVolume`), isolated from player 1.0x `SfxKind.tap` slots so
    // Answer Sound never triggers alternating `setVolume()` IPC storms.
    final tapSource = _sfxSources[SfxKind.tap];
    final canUseAnswerLowLatency =
        !_isAndroidRuntime || tapSource == null || tapSource is! BytesSource;
    final answerTargetMode =
        canUseAnswerLowLatency ? PlayerMode.lowLatency : PlayerMode.mediaPlayer;
    final initialAnswerVol = (_sfxVolume * _answerTapDefaultScale).clamp(0.0, 1.0);
    poolFutures.add(() async {
      for (var i = 0; i < _answerTapPoolSize; i++) {
        if (_disposed) break;
        try {
          final player = AudioPlayer(playerId: 'chuni_sfx_answer_tap_$i');
          await player
              .setPlayerMode(answerTargetMode)
              .timeout(const Duration(milliseconds: 800));
          await player
              .setReleaseMode(ReleaseMode.stop)
              .timeout(const Duration(milliseconds: 800));
          await player
              .setVolume(initialAnswerVol)
              .timeout(const Duration(milliseconds: 800));

          var didPreload = false;
          if (tapSource != null) {
            try {
              await player
                  .setSource(tapSource)
                  .timeout(const Duration(milliseconds: 800));
              didPreload = true;
            } catch (_) {
              didPreload = false;
            }
          }

          _answerTapPool.add(player);
          _answerTapPreloaded.add(didPreload);
          _answerTapSlotVolumes.add(initialAnswerVol);
        } catch (_) {
          break;
        }
      }
    }());

    // Step 6: Allocate compact shared low-latency pool for UI/transition SFX.
    final uiPoolCount = _isAndroidRuntime ? 2 : _uiSfxPoolSize;
    poolFutures.add(() async {
      for (var i = 0; i < uiPoolCount; i++) {
        if (_disposed) break;
        try {
          final player = AudioPlayer(playerId: 'chuni_ui_sfx_$i');
          await player
              .setPlayerMode(PlayerMode.lowLatency)
              .timeout(const Duration(milliseconds: 800));
          await player
              .setReleaseMode(ReleaseMode.stop)
              .timeout(const Duration(milliseconds: 800));
          await player
              .setVolume(_sfxVolume)
              .timeout(const Duration(milliseconds: 800));
          _uiSfxPool.add(player);
        } catch (_) {
          break;
        }
      }
    }());

    await Future.wait<void>(poolFutures);
  }

  Future<AudioPlayer?> _createMediaPlayer(
    String playerId, {
    required bool loop,
  }) async {
    try {
      final player = AudioPlayer(playerId: playerId);
      await player
          .setPlayerMode(PlayerMode.mediaPlayer)
          .timeout(const Duration(milliseconds: 1000));
      await player
          .setReleaseMode(loop ? ReleaseMode.loop : ReleaseMode.stop)
          .timeout(const Duration(milliseconds: 1000));
      await player
          .setVolume(0.0)
          .timeout(const Duration(milliseconds: 1000));
      return player;
    } catch (_) {
      return null;
    }
  }

  // ===========================================================================
  // System BGM Channels (Title / Song Select / Result Clear / Fail / Test Silent)
  // ===========================================================================

  /// Switches the active system BGM channel with smooth crossfade and looping.
  ///
  /// Passing [ArcadeBgmKind.testMenuSilent] immediately halts both system BGM
  /// and any active song preview.
  Future<void> playSystemBgm(
    ArcadeBgmKind kind, {
    Duration crossfade = const Duration(milliseconds: 350),
    ChuniEngineBridge? bridge,
    String? cacheDir,
    bool loop = true,
  }) async {
    if (_disposed) return;
    if (!_initialized) {
      await initialize();
      if (_disposed) return;
    }

    if (kind == ArcadeBgmKind.testMenuSilent) {
      await stopSongPreview(fadeOut: Duration.zero, restoreSystemBgm: false);
      await stopSystemBgm(fadeOut: crossfade);
      _activeSystemBgm = ArcadeBgmKind.testMenuSilent;
      _activeSystemBgmPath = null;
      _isSystemBgmPlaying = false;
      return;
    }

    // If the same system BGM is already active & playing, simply ensure unducked
    // when no preview is running without restarting the track.
    if (_activeSystemBgm == kind && _isSystemBgmPlaying) {
      if (!_isSongPreviewPlaying) {
        _systemBgmDuckFactor = 1.0;
        _applySystemBgmVolumeNow();
      }
      return;
    }

    final gen = ++_systemBgmGeneration;
    _activeSystemBgm = kind;

    // Resolve audio path: extracted_audio_kit -> local cache -> bridge decode.
    final resolvedPath = await _resolveSystemBgmFile(
      kind,
      bridge: bridge,
      cacheDir: cacheDir ?? _defaultCacheDir,
    );
    if (_disposed || gen != _systemBgmGeneration) return;

    _activeSystemBgmPath = resolvedPath;
    _systemBgmFadeGain = 1.0;
    if (!_isSongPreviewPlaying) {
      _systemBgmDuckFactor = 1.0;
    }
    _isSystemBgmPlaying = true;

    if (!_hardwareAvailable) return;

    final outgoing = _activeSystemBgmPlayer;
    _useSystemSlotA = !_useSystemSlotA;
    final incoming = _activeSystemBgmPlayer;

    // Fade out previous system BGM slot cleanly.
    if (outgoing != null) {
      unawaited(_fadeOutAndStopPlayer(
        outgoing,
        fromVolume: effectiveSystemBgmVolume,
        duration: crossfade,
      ));
    }

    if (incoming == null || resolvedPath == null || resolvedPath.isEmpty) {
      return;
    }

    try {
      await incoming.stop();
      if (_disposed || gen != _systemBgmGeneration) return;
      await incoming.setReleaseMode(loop ? ReleaseMode.loop : ReleaseMode.stop);
      final mime = _inferMimeType(resolvedPath);
      await incoming.setSource(DeviceFileSource(resolvedPath, mimeType: mime));
      if (_disposed || gen != _systemBgmGeneration) return;

      final targetVol = effectiveSystemBgmVolume;
      if (crossfade > Duration.zero && targetVol > 0.001) {
        await incoming.setVolume(0.0);
        await incoming.resume();
        unawaited(_rampSystemBgmIn(
          incoming,
          gen: gen,
          duration: crossfade,
        ));
      } else {
        await incoming.setVolume(targetVol);
        await incoming.resume();
      }
    } catch (_) {
      // Never block UI transitions on audio decode failure.
    }
  }

  /// Smoothly fades out and stops the active system BGM channel.
  Future<void> stopSystemBgm({
    Duration fadeOut = const Duration(milliseconds: 200),
  }) async {
    if (_disposed) return;
    _systemBgmGeneration++;
    final prevVol = effectiveSystemBgmVolume;
    _isSystemBgmPlaying = false;
    _systemBgmFadeGain = 0.0;

    if (!_hardwareAvailable) return;
    final players = [
      ?_systemBgmPlayerA,
      ?_systemBgmPlayerB,
    ];
    if (players.isEmpty) return;

    await Future.wait(
      players.map(
        (pl) => _fadeOutAndStopPlayer(
          pl,
          fromVolume: prevVol,
          duration: fadeOut,
        ),
      ),
    );
  }

  AudioPlayer? get _activeSystemBgmPlayer =>
      _useSystemSlotA ? _systemBgmPlayerA : _systemBgmPlayerB;

  void _applySystemBgmVolumeNow() {
    if (!_hardwareAvailable || _disposed) return;
    final player = _activeSystemBgmPlayer;
    if (player == null || !_isSystemBgmPlaying) return;
    unawaited(player.setVolume(effectiveSystemBgmVolume).catchError((_) {}));
  }

  Future<void> _rampSystemBgmIn(
    AudioPlayer player, {
    required int gen,
    required Duration duration,
  }) async {
    const steps = 8;
    final stepMs = (duration.inMilliseconds / steps).round().clamp(10, 80);
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(Duration(milliseconds: stepMs));
      if (_disposed || gen != _systemBgmGeneration || !_isSystemBgmPlaying) {
        return;
      }
      final frac = i / steps;
      try {
        await player.setVolume((effectiveSystemBgmVolume * frac).clamp(0.0, 1.0));
      } catch (_) {
        return;
      }
    }
  }

  Future<String?> _resolveSystemBgmFile(
    ArcadeBgmKind kind, {
    ChuniEngineBridge? bridge,
    String? cacheDir,
  }) async {
    if (kind == ArcadeBgmKind.testMenuSilent) return null;

    // 1. Pre-registered or extracted_audio_kit file.
    final pre = _resolvedSystemBgmPaths[kind];
    if (pre != null &&
        pre.isNotEmpty &&
        !(_isIosRuntime && pre.toLowerCase().endsWith('.ogg'))) {
      try {
        if (await File(pre).exists()) return pre;
      } catch (_) {}
    }

    // 2. Local cache file in writable app directory (NEVER E:/Game/mate!).
    final fileName = _resolver.bgmCacheFileNameFor(kind);
    final safeCacheDir = _sanitizeWritableCacheDir(cacheDir);
    if (safeCacheDir != null && fileName != null) {
      final cachedPath = p.join(safeCacheDir, fileName);
      if (await _isValidNonEmptyAudioFile(cachedPath)) {
        _resolvedSystemBgmPaths[kind] = cachedPath;
        return cachedPath;
      }

      // 3. Decode from chu.awb via bridge using strictly negative cue ID (< 0).
      final nativeCueId = _resolver.nativeBgmCueIdFor(kind);
      if (bridge != null && nativeCueId != null && nativeCueId < 0) {
        try {
          await Directory(safeCacheDir).create(recursive: true);
          final decoded = await bridge.transcodeAudioToWav(nativeCueId, cachedPath);
          if (decoded != null && await _isValidNonEmptyAudioFile(decoded)) {
            _resolvedSystemBgmPaths[kind] = decoded;
            return decoded;
          }
          if (await _isValidNonEmptyAudioFile(cachedPath)) {
            _resolvedSystemBgmPaths[kind] = cachedPath;
            return cachedPath;
          }
        } catch (_) {}
      }
    }
    return null;
  }

  // ===========================================================================
  // Song Select 250ms Debounced Real Preview & Select BGM Ducking
  // ===========================================================================

  /// Requests a debounced song preview for [song] during coverflow browsing.
  ///
  /// Immediately cancels any prior pending preview timer, waits [debounce]
  /// (default **250 ms**) of dwell, then ducks/fades out Select BGM and fades
  /// in the selected song's real preview audio (seeking to ~25–35 s on full
  /// tracks, or 0 s on dedicated short previews, looping cleanly).
  void requestSongPreview(
    SongEntry song, {
    ChuniEngineBridge? bridge,
    String? cacheDir,
    double? previewStartMs,
    Duration? debounce,
  }) {
    if (_disposed) return;

    // Immediately cancel any previous pending preview timer on scroll.
    _previewDebounceTimer?.cancel();
    _previewDebounceTimer = null;

    final gen = ++_previewGeneration;
    _pendingPreviewMusicId = song.musicId;
    _isSongPreviewPending = true;

    final wait = debounce ?? previewDebounceDuration;
    if (wait <= Duration.zero) {
      unawaited(_executeSongPreview(
        song,
        gen: gen,
        bridge: bridge,
        cacheDir: cacheDir ?? _defaultCacheDir,
        explicitStartMs: previewStartMs,
      ));
      return;
    }

    _previewDebounceTimer = Timer(wait, () {
      _previewDebounceTimer = null;
      if (_disposed || gen != _previewGeneration) return;
      unawaited(_executeSongPreview(
        song,
        gen: gen,
        bridge: bridge,
        cacheDir: cacheDir ?? _defaultCacheDir,
        explicitStartMs: previewStartMs,
      ));
    });
  }

  /// Stops any active or pending song preview and smoothly fades Select BGM
  /// back in when [restoreSystemBgm] is true.
  Future<void> stopSongPreview({
    Duration? fadeOut,
    bool restoreSystemBgm = true,
  }) async {
    if (_disposed) return;
    _previewDebounceTimer?.cancel();
    _previewDebounceTimer = null;
    final gen = ++_previewGeneration;
    _isSongPreviewPending = false;
    _pendingPreviewMusicId = null;

    final wasPlaying = _isSongPreviewPlaying;
    final prevPreviewVol = (_bgmVolume * _previewFadeGain).clamp(0.0, 1.0);
    _isSongPreviewPlaying = false;
    _activePreviewMusicId = null;
    _activePreviewPath = null;
    _activePreviewStartMs = 0.0;
    _previewFadeGain = 0.0;

    final effectiveFade = fadeOut ?? previewFadeDuration;

    if (_hardwareAvailable && _previewPlayer != null && wasPlaying) {
      await _fadeOutAndStopPlayer(
        _previewPlayer!,
        fromVolume: prevPreviewVol,
        duration: effectiveFade,
      );
    }

    if (_disposed || gen != _previewGeneration) return;

    if (restoreSystemBgm &&
        _activeSystemBgm != null &&
        _activeSystemBgm != ArcadeBgmKind.testMenuSilent &&
        _isSystemBgmPlaying) {
      await _animateSystemBgmDuck(
        targetDuckFactor: 1.0,
        duration: effectiveFade,
        gen: gen,
      );
    } else if (!restoreSystemBgm) {
      _systemBgmDuckFactor = 1.0;
    }
  }

  Future<void> _executeSongPreview(
    SongEntry song, {
    required int gen,
    ChuniEngineBridge? bridge,
    String? cacheDir,
    double? explicitStartMs,
  }) async {
    if (_disposed || gen != _previewGeneration) return;
    if (!_initialized) {
      await initialize();
      if (_disposed || gen != _previewGeneration) return;
    }

    final resolvedPath = await _resolveSongPreviewFile(
      song,
      bridge: bridge,
      cacheDir: cacheDir,
    );
    if (_disposed || gen != _previewGeneration) return;

    _isSongPreviewPending = false;
    _pendingPreviewMusicId = null;

    if (resolvedPath == null || resolvedPath.isEmpty) {
      // No preview audio available for this song; keep Select BGM intact.
      return;
    }

    final startMs = await _computePreviewStartMs(
      resolvedPath,
      explicitStartMs: explicitStartMs,
    );
    if (_disposed || gen != _previewGeneration) return;

    _activePreviewMusicId = song.musicId;
    _activePreviewPath = resolvedPath;
    _activePreviewStartMs = startMs;
    _isSongPreviewPlaying = true;
    _previewFadeGain = 1.0;

    // Duck / fade out Select BGM smoothly while fading in song preview.
    if (!_hardwareAvailable || _previewPlayer == null) {
      _systemBgmDuckFactor = 0.0;
      return;
    }

    unawaited(_animateSystemBgmDuck(
      targetDuckFactor: 0.0,
      duration: previewFadeDuration,
      gen: gen,
    ));

    try {
      await _previewPlayer!.stop();
      if (_disposed || gen != _previewGeneration) return;
      await _previewPlayer!.setReleaseMode(ReleaseMode.loop);
      await _previewPlayer!.setSource(
        DeviceFileSource(resolvedPath, mimeType: _inferMimeType(resolvedPath)),
      );
      if (_disposed || gen != _previewGeneration) return;

      if (startMs > 0.0) {
        await _previewPlayer!.seek(
          Duration(microseconds: (startMs * 1000.0).round()),
        );
      } else {
        await _previewPlayer!.seek(Duration.zero);
      }
      if (_disposed || gen != _previewGeneration) return;

      if (previewFadeDuration > Duration.zero && _bgmVolume > 0.001) {
        await _previewPlayer!.setVolume(0.0);
        await _previewPlayer!.resume();
        unawaited(_rampPreviewIn(gen: gen, duration: previewFadeDuration));
      } else {
        await _previewPlayer!.setVolume(_bgmVolume);
        await _previewPlayer!.resume();
      }
    } catch (_) {
      // If preview playback fails, restore Select BGM so screen never goes mute.
      if (gen == _previewGeneration && !_disposed) {
        _isSongPreviewPlaying = false;
        _systemBgmDuckFactor = 1.0;
        _applySystemBgmVolumeNow();
      }
    }
  }

  Future<String?> _resolveSongPreviewFile(
    SongEntry song, {
    ChuniEngineBridge? bridge,
    String? cacheDir,
  }) async {
    final effectiveCueId = song.cueId > 0 ? song.cueId : song.musicId;

    // 1. Pre-registered or extracted_audio_kit preview path (by musicId or cueId).
    for (final key in [song.musicId, effectiveCueId]) {
      final registered = _songPreviewPaths[key];
      if (registered != null &&
          registered.isNotEmpty &&
          !(_isIosRuntime && registered.toLowerCase().endsWith('.ogg'))) {
        if (await _isValidNonEmptyAudioFile(registered)) {
          return registered;
        }
      }
    }

    // 2. Reuse cached full-track or preview WAV in writable cacheDir.
    final safeCacheDir = _sanitizeWritableCacheDir(cacheDir);
    if (safeCacheDir != null && effectiveCueId > 0) {
      final candidates = [
        p.join(safeCacheDir, 'preview_cue_$effectiveCueId.wav'),
        p.join(safeCacheDir, 'bgm_cue_$effectiveCueId.wav'),
        p.join(safeCacheDir, 'music${effectiveCueId.toString().padLeft(4, '0')}.wav'),
      ];
      for (final path in candidates) {
        if (await _isValidNonEmptyAudioFile(path)) {
          _songPreviewPaths[song.musicId] = path;
          return path;
        }
      }

      // 3. Live decode via bridge using positive song cueId (>= 0).
      if (bridge != null) {
        final targetPath = p.join(safeCacheDir, 'preview_cue_$effectiveCueId.wav');
        try {
          await Directory(safeCacheDir).create(recursive: true);
          final decoded =
              await bridge.transcodeAudioToWav(effectiveCueId, targetPath);
          if (decoded != null && await _isValidNonEmptyAudioFile(decoded)) {
            _songPreviewPaths[song.musicId] = decoded;
            return decoded;
          }
          if (await _isValidNonEmptyAudioFile(targetPath)) {
            _songPreviewPaths[song.musicId] = targetPath;
            return targetPath;
          }
        } catch (_) {}
      }
    }
    return null;
  }

  Future<double> _computePreviewStartMs(
    String filePath, {
    double? explicitStartMs,
  }) async {
    if (explicitStartMs != null) {
      return explicitStartMs < 0.0 ? 0.0 : explicitStartMs;
    }

    if (filePath.toLowerCase().endsWith('.wav')) {
      try {
        final file = File(filePath);
        if (await file.exists()) {
          // Read only the first 4 KB header block to compute duration cheaply.
          final raf = await file.open();
          try {
            final fileLen = await raf.length();
            final headerLen = fileLen < 4096 ? fileLen : 4096;
            final headerBytes = await raf.read(headerLen);
            final metrics = _inspectWavHeaderWithFileLength(headerBytes, fileLen);
            if (metrics != null) {
              if (metrics.durationSec < 35.0) {
                // Dedicated preview clip: start from the beginning.
                return 0.0;
              }
              final targetMs = (metrics.durationSec * 0.28 * 1000.0)
                  .clamp(_previewMinSeekMs, _previewMaxSeekMs);
              final maxSafeMs = (metrics.durationSec - 6.0) * 1000.0;
              return targetMs <= maxSafeMs ? targetMs : 0.0;
            }
          } finally {
            await raf.close();
          }
        }
      } catch (_) {}
    }

    return defaultPreviewStartMs;
  }

  /// Fast WAV header inspection using only the leading header bytes + full file length.
  static WavBufferMetrics? _inspectWavHeaderWithFileLength(
    Uint8List headerBytes,
    int fullFileLength,
  ) {
    if (headerBytes.length <= 44 || fullFileLength <= 44) return null;
    if (headerBytes[0] != 0x52 ||
        headerBytes[1] != 0x49 ||
        headerBytes[2] != 0x46 ||
        headerBytes[3] != 0x46 ||
        headerBytes[8] != 0x57 ||
        headerBytes[9] != 0x41 ||
        headerBytes[10] != 0x56 ||
        headerBytes[11] != 0x45) {
      return null;
    }
    final bd = ByteData.sublistView(headerBytes);
    var offset = 12;
    int numChannels = 0;
    int sampleRate = 0;
    int bitsPerSample = 0;
    int dataSize = 0;
    var hasFmt = false;
    var hasData = false;

    while (offset + 8 <= headerBytes.length) {
      final tag = String.fromCharCodes(headerBytes.sublist(offset, offset + 4));
      final chunkSize = bd.getUint32(offset + 4, Endian.little);
      final dataStart = offset + 8;
      if (tag == 'fmt ' && chunkSize >= 16 && dataStart + 16 <= headerBytes.length) {
        numChannels = bd.getUint16(dataStart + 2, Endian.little);
        sampleRate = bd.getUint32(dataStart + 4, Endian.little);
        bitsPerSample = bd.getUint16(dataStart + 14, Endian.little);
        hasFmt = numChannels > 0 && sampleRate > 0 && bitsPerSample >= 8;
      } else if (tag == 'data' && chunkSize > 0) {
        final remaining = fullFileLength - dataStart;
        dataSize = chunkSize <= remaining ? chunkSize : remaining;
        hasData = dataSize > 0;
      }
      if (hasFmt && hasData) break;
      final padded = chunkSize + (chunkSize.isOdd ? 1 : 0);
      final next = dataStart + padded;
      if (next <= offset) break;
      offset = next;
    }

    if (!hasFmt || !hasData) return null;
    final byteRate = sampleRate * numChannels * (bitsPerSample ~/ 8);
    if (byteRate <= 0) return null;
    final durationSec = dataSize / byteRate;
    if (durationSec <= 0.0 || !durationSec.isFinite) return null;
    return WavBufferMetrics(
      numChannels: numChannels,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      dataSize: dataSize,
      totalBytes: fullFileLength,
      durationSec: durationSec,
    );
  }

  Future<void> _animateSystemBgmDuck({
    required double targetDuckFactor,
    required Duration duration,
    required int gen,
  }) async {
    final startDuck = _systemBgmDuckFactor;
    if (!_hardwareAvailable || duration <= Duration.zero) {
      _systemBgmDuckFactor = targetDuckFactor.clamp(0.0, 1.0);
      _applySystemBgmVolumeNow();
      return;
    }

    const steps = 6;
    final stepMs = (duration.inMilliseconds / steps).round().clamp(10, 60);
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(Duration(milliseconds: stepMs));
      if (_disposed || gen != _previewGeneration) return;
      final t = i / steps;
      _systemBgmDuckFactor =
          (startDuck + (targetDuckFactor - startDuck) * t).clamp(0.0, 1.0);
      _applySystemBgmVolumeNow();
    }
  }

  Future<void> _rampPreviewIn({
    required int gen,
    required Duration duration,
  }) async {
    const steps = 6;
    final stepMs = (duration.inMilliseconds / steps).round().clamp(10, 60);
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(Duration(milliseconds: stepMs));
      if (_disposed || gen != _previewGeneration || !_isSongPreviewPlaying) {
        return;
      }
      final frac = i / steps;
      _previewFadeGain = frac;
      try {
        await _previewPlayer?.setVolume((_bgmVolume * frac).clamp(0.0, 1.0));
      } catch (_) {
        return;
      }
    }
  }

  Future<void> _fadeOutAndStopPlayer(
    AudioPlayer player, {
    required double fromVolume,
    required Duration duration,
  }) async {
    try {
      if (duration > Duration.zero && fromVolume > 0.001) {
        const steps = 5;
        final stepMs = (duration.inMilliseconds / steps).round().clamp(8, 50);
        for (var i = steps - 1; i >= 0; i--) {
          await Future<void>.delayed(Duration(milliseconds: stepMs));
          if (_disposed) break;
          await player
              .setVolume((fromVolume * (i / steps)).clamp(0.0, 1.0))
              .catchError((_) {});
        }
      }
      await player.stop().catchError((_) {});
    } catch (_) {}
  }

  // ===========================================================================
  // System Voice Channel (Title Call, Count-in, Full Combo, All Justice, Clear/Fail)
  // ===========================================================================

  /// Plays a system voice announcement ONLY if an authentic voice clip was
  /// explicitly registered for [kind] via [registerVoicePath].
  ///
  /// Mismatched entry & song-end system voices are disabled by default and
  /// execute as a clean silent no-op.
  Future<void> playVoice(
    ArcadeVoiceKind kind, {
    double volumeScale = 1.0,
  }) async {
    if (_disposed) return;
    if (!_initialized) {
      await initialize();
      if (_disposed) return;
    }

    final source = _voiceSources[kind];
    if (source == null) {
      // Disabled / unregistered voice: strictly silent no-op.
      return;
    }

    final gen = ++_voiceGeneration;
    _lastTriggeredVoice = kind;
    _triggeredVoiceCount++;

    final effectiveVolume = (_voiceVolume * volumeScale).clamp(0.0, 1.0);
    if (!_hardwareAvailable || _voicePlayer == null || effectiveVolume <= 0.001) {
      return;
    }

    try {
      await _voicePlayer!.stop();
      if (_disposed || gen != _voiceGeneration) return;
      await _voicePlayer!.play(
        source,
        volume: effectiveVolume,
        mode: PlayerMode.mediaPlayer,
      );
    } catch (_) {}
  }

  /// Immediately stops any currently playing system voice cue.
  Future<void> stopVoice() async {
    if (_disposed) return;
    _voiceGeneration++;
    if (!_hardwareAvailable || _voicePlayer == null) return;
    try {
      await _voicePlayer!.stop();
    } catch (_) {}
  }

  /// Plays any raw semantic slot discovered from `extracted_audio_kit/`
  /// (for example `voice_countdown_3`, `voice_countdown_2`, `voice_countdown_1`,
  /// `voice_countdown_go`, `voice_see_you`, `se_start`, `se_result_full_combo`).
  /// Returns `true` if the slot exists and was dispatched.
  Future<bool> playExtractedSlot(
    String slotName, {
    double volumeScale = 1.0,
  }) async {
    if (_disposed || slotName.isEmpty) return false;
    final path = _extractedSlotPaths[slotName.toLowerCase()];
    if (path == null || path.isEmpty) return false;
    _lastPlayedExtractedSlot = slotName.toLowerCase();

    final effectiveVolume = (_voiceVolume * volumeScale).clamp(0.0, 1.0);
    if (!_hardwareAvailable || effectiveVolume <= 0.001) return true;

    final player = _voicePlayer ?? (_uiSfxPool.isNotEmpty ? _uiSfxPool.first : null);
    if (player == null) return true;
    try {
      await player.stop();
      await player.play(
        DeviceFileSource(path, mimeType: _inferMimeType(path)),
        volume: effectiveVolume,
        mode: PlayerMode.mediaPlayer,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  // ===========================================================================
  // Gameplay BGM + PLL Synchronization (Backward-Compatible Core Contract)
  // ===========================================================================

  /// Immediately stops every active slot across all SFX polyphony pools so no
  /// hit sound tail leaks across song transitions, restarts, or exit.
  Future<void> stopAllSfx() async {
    _lastSfxDispatchMicros.clear();
    _lastAnswerTapDispatchMicros = null;
    if (_disposed) return;
    if (_useAndroidNativeSfx) {
      _androidSfxBridge.stopAll();
    }
    if (_useIosNativeSfx) {
      await _iosSfxBridge.stopAll();
    }
    if (!_hardwareAvailable) return;
    final futures = <Future<void>>[];
    for (final pool in _sfxPools.values) {
      for (final player in pool) {
        if (player.state == PlayerState.playing ||
            player.state == PlayerState.paused) {
          futures.add(
            player
                .stop()
                .timeout(const Duration(milliseconds: 400))
                .catchError((_) {}),
          );
        }
      }
    }
    for (final player in _answerTapPool) {
      if (player.state == PlayerState.playing ||
          player.state == PlayerState.paused) {
        futures.add(
          player
              .stop()
              .timeout(const Duration(milliseconds: 400))
              .catchError((_) {}),
        );
      }
    }
    for (final player in _uiSfxPool) {
      if (player.state == PlayerState.playing ||
          player.state == PlayerState.paused) {
        futures.add(
          player
              .stop()
              .timeout(const Duration(milliseconds: 400))
              .catchError((_) {}),
        );
      }
    }
    if (futures.isNotEmpty) {
      await Future.wait<void>(futures);
    }
  }

  /// Pauses the native Android AAudio stream (e.g. on app lifecycle pause).
  void pauseNativeSfx() {
    if (_disposed) return;
    if (_useAndroidNativeSfx) {
      _androidSfxBridge.pause();
    }
  }

  /// Resumes the native Android AAudio stream (e.g. on app lifecycle resume).
  void resumeNativeSfx() {
    if (_disposed) return;
    if (_useAndroidNativeSfx) {
      _androidSfxBridge.resume();
    }
  }

  /// Stops current BGM & all SFX and completely clears the loaded BGM source
  /// so a subsequent `playBgm()` for a silent/unloaded track can NEVER replay
  /// the previous song's audio buffer.
  Future<void> clearBgm() async {
    if (_disposed) return;
    _bgmGeneration++;
    _isBgmPlaying = false;
    _bgmSourceReady = false;
    _loadedBgmPath = null;
    _clockPll.stop();

    await stopAllSfx();

    if (!_hardwareAvailable || _bgmPlayer == null) return;
    try {
      await _bgmPlayer!.stop();
    } catch (_) {}
    try {
      await _bgmPlayer!.release();
    } catch (_) {}
  }

  @override
  Future<void> loadBgm(String filePath) async {
    if (_disposed) return;
    final gen = ++_bgmGeneration;

    // Immediately halt any previously playing BGM & SFX before loading next track.
    _isBgmPlaying = false;
    _bgmSourceReady = false;
    _loadedBgmPath = filePath.isEmpty ? null : filePath;
    _clockPll.stop();

    if (!_initialized) {
      await initialize();
      if (_disposed || gen != _bgmGeneration) return;
    }

    await stopAllSfx();
    if (_disposed || gen != _bgmGeneration) return;

    if (!_hardwareAvailable || _bgmPlayer == null) {
      return;
    }

    if (filePath.isEmpty) {
      try {
        await _bgmPlayer!.stop();
        await _bgmPlayer!.release();
      } catch (_) {}
      return;
    }

    try {
      await _bgmPlayer!.stop();
      if (_disposed || gen != _bgmGeneration) return;

      final file = File(filePath);
      if (!await file.exists()) {
        if (_disposed || gen != _bgmGeneration) return;
        try {
          await _bgmPlayer!.release();
        } catch (_) {}
        return;
      }
      if (_disposed || gen != _bgmGeneration) return;

      final mimeType = _inferMimeType(filePath);
      await _bgmPlayer!
          .setSource(
            DeviceFileSource(filePath, mimeType: mimeType),
          )
          .timeout(const Duration(milliseconds: 3000));

      if (_disposed || gen != _bgmGeneration) {
        try {
          await _bgmPlayer!.stop();
        } catch (_) {}
        return;
      }
      _bgmSourceReady = true;
    } catch (_) {
      if (gen == _bgmGeneration) {
        _bgmSourceReady = false;
      }
    }
  }

  @override
  Future<void> playBgm({
    double startMs = 0,
    double playbackRate = 1.0,
  }) async {
    if (_disposed) return;
    final gen = ++_bgmGeneration;

    if (!_initialized) {
      await initialize();
      if (_disposed || gen != _bgmGeneration) return;
    }

    // Ensure menu BGM / Song Preview never bleed into active gameplay.
    if (_isSongPreviewPlaying || _isSongPreviewPending) {
      await stopSongPreview(fadeOut: Duration.zero, restoreSystemBgm: false);
      if (_disposed || gen != _bgmGeneration) return;
    }
    if (_isSystemBgmPlaying) {
      await stopSystemBgm(fadeOut: Duration.zero);
      if (_disposed || gen != _bgmGeneration) return;
    }

    final clampedStart = startMs < 0.0 ? 0.0 : startMs;
    final clampedRate = playbackRate.clamp(0.5, 1.5);
    _playbackRate = clampedRate;
    _isBgmPlaying = true;

    _clockPll.start(startMs: clampedStart, playbackRate: clampedRate);

    if (!_hardwareAvailable || _bgmPlayer == null || !_bgmSourceReady) {
      return;
    }

    try {
      await _bgmPlayer!
          .setVolume(_bgmVolume)
          .timeout(const Duration(milliseconds: 1000));
      if (_disposed || gen != _bgmGeneration) return;

      if (clampedStart > 0.0) {
        await _bgmPlayer!
            .seek(
              Duration(microseconds: (clampedStart * 1000.0).round()),
            )
            .timeout(const Duration(milliseconds: 1500));
      } else {
        await _bgmPlayer!
            .seek(Duration.zero)
            .timeout(const Duration(milliseconds: 1500));
      }
      if (_disposed || gen != _bgmGeneration) return;

      await _bgmPlayer!
          .resume()
          .timeout(const Duration(milliseconds: 2000));
      if (_disposed || gen != _bgmGeneration) return;

      if ((clampedRate - 1.0).abs() > 1e-4) {
        await _bgmPlayer!
            .setPlaybackRate(clampedRate)
            .timeout(const Duration(milliseconds: 1000));
        if (_disposed || gen != _bgmGeneration) {
          try {
            await _bgmPlayer!.stop();
          } catch (_) {}
          return;
        }
      }
      _clockPll.start(startMs: clampedStart, playbackRate: clampedRate);
    } catch (_) {}
  }

  @override
  Future<void> pauseBgm() async {
    if (_disposed) return;
    _bgmGeneration++;
    _isBgmPlaying = false;
    _clockPll.pause();

    if (!_hardwareAvailable || _bgmPlayer == null) return;
    try {
      await _bgmPlayer!.pause();
    } catch (_) {}
  }

  @override
  Future<void> resumeBgm() async {
    if (_disposed) return;
    final gen = ++_bgmGeneration;
    _isBgmPlaying = true;
    _clockPll.resume();

    if (!_hardwareAvailable || _bgmPlayer == null || !_bgmSourceReady) return;
    try {
      await _bgmPlayer!.resume();
      if (_disposed || gen != _bgmGeneration) {
        try {
          await _bgmPlayer!.stop();
        } catch (_) {}
        return;
      }
      if ((_playbackRate - 1.0).abs() > 1e-4) {
        await _bgmPlayer!.setPlaybackRate(_playbackRate);
      }
    } catch (_) {}
  }

  @override
  Future<void> stopBgm() async {
    if (_disposed) return;
    _bgmGeneration++;
    _isBgmPlaying = false;
    _clockPll.stop();

    await stopAllSfx();

    if (!_hardwareAvailable || _bgmPlayer == null) return;
    try {
      await _bgmPlayer!.stop();
    } catch (_) {}
  }

  @override
  Future<void> seekBgm(double ms) async {
    if (_disposed) return;
    final clampedMs = ms < 0.0 ? 0.0 : ms;

    _clockPll.onSeek(clampedMs);

    if (!_hardwareAvailable || _bgmPlayer == null || !_bgmSourceReady) return;
    try {
      await _bgmPlayer!.seek(
        Duration(microseconds: (clampedMs * 1000.0).round()),
      );
      _clockPll.onSeek(clampedMs);
    } catch (_) {}
  }

  @override
  Future<void> setPlaybackRate(double rate) async {
    if (_disposed) return;
    final clamped = rate.clamp(0.5, 1.5);
    _playbackRate = clamped;
    _clockPll.onPlaybackRateChanged(clamped);

    if (!_hardwareAvailable || _bgmPlayer == null || !_bgmSourceReady) return;
    try {
      await _bgmPlayer!.setPlaybackRate(clamped);
    } catch (_) {}
  }

  @override
  void setVolumes({double? bgm, double? sfx, double? voice}) {
    if (_disposed) return;
    if (bgm != null) {
      _bgmVolume = bgm.clamp(0.0, 1.0);
      if (_hardwareAvailable) {
        if (_bgmPlayer != null) {
          unawaited(_bgmPlayer!.setVolume(_bgmVolume).catchError((_) {}));
        }
        _applySystemBgmVolumeNow();
        if (_previewPlayer != null && _isSongPreviewPlaying) {
          unawaited(
            _previewPlayer!
                .setVolume((_bgmVolume * _previewFadeGain).clamp(0.0, 1.0))
                .catchError((_) {}),
          );
        }
      }
    }
    if (sfx != null) {
      _sfxVolume = sfx.clamp(0.0, 1.0);
      if (_iosSfxBridge.isSupported) {
        _iosSfxBridge.setVolume(_sfxVolume);
      }
      if (_androidSfxBridge.isSupported) {
        _androidSfxBridge.setMasterVolume(_sfxVolume);
      }
      if (voice == null) {
        _voiceVolume = _sfxVolume;
      }
    }
    if (voice != null) {
      _voiceVolume = voice.clamp(0.0, 1.0);
    }
  }

  @override
  double getSynchronizedClockMs() {
    return _clockPll.getSynchronizedClockMs();
  }

  /// Returns raw monotonic BGM clock `x_bgm` before `audioOffsetMs` subtraction.
  double getRawBgmClockMs() => _clockPll.getRawBgmClockMs();

  /// Returns judgement clock `t_judge = x_bgm - audioOffsetMs - judgeOffsetMs`
  /// per `specs/highway_3d_sync.md` Section 4.4.
  double getJudgeClockMs({double judgeOffsetMs = 0.0}) =>
      _clockPll.getJudgeClockMs(judgeOffsetMs: judgeOffsetMs);

  // ===========================================================================
  // Gameplay & UI SFX Dispatch
  // ===========================================================================

  @override
  void triggerHitSfx(NoteType noteType, JudgeKind judge) {
    if (_disposed) return;
    if (noteType == NoteType.damage) {
      // Dodged damage note (JC/J) is silent; touching a mine triggers damage SFX.
      if (judge == JudgeKind.miss || judge == JudgeKind.attack) {
        triggerSfx(SfxKind.damage, volumeScale: 0.90);
      }
      return;
    }
    if (judge == JudgeKind.miss) return;

    final kind = mapNoteTypeToSfx(noteType);
    final volumeScale = judge == JudgeKind.attack ? 0.82 : 1.0;
    triggerSfx(kind, volumeScale: volumeScale);
  }

  SfxKind? _resolvePreloadedIosNativeSfxKind(SfxKind kind) {
    if (_iosSfxBridge.isKindPreloaded(kind)) return kind;
    if (kind == SfxKind.metronome || kind == SfxKind.metronomeAccent) {
      final primary =
          kind == SfxKind.metronomeAccent ? SfxKind.tap : SfxKind.holdTick;
      final secondary =
          kind == SfxKind.metronomeAccent ? SfxKind.holdTick : SfxKind.tap;
      if (_iosSfxBridge.isKindPreloaded(primary)) return primary;
      if (_iosSfxBridge.isKindPreloaded(secondary)) return secondary;
    }
    return null;
  }

  SfxKind? _resolvePreloadedAndroidNativeSfxKind(SfxKind kind) {
    if (_androidSfxBridge.isKindPreloaded(kind)) return kind;
    if (kind == SfxKind.metronome || kind == SfxKind.metronomeAccent) {
      final primary =
          kind == SfxKind.metronomeAccent ? SfxKind.tap : SfxKind.holdTick;
      final secondary =
          kind == SfxKind.metronomeAccent ? SfxKind.holdTick : SfxKind.tap;
      if (_androidSfxBridge.isKindPreloaded(primary)) return primary;
      if (_androidSfxBridge.isKindPreloaded(secondary)) return secondary;
    }
    return null;
  }

  /// Directly triggers an [SfxKind] through its dedicated low-latency pool (or
  /// the native Android AAudio / iOS `AVAudioEngine` RAM mixer / shared UI pool).
  void triggerSfx(SfxKind kind, {double volumeScale = 1.0}) {
    if (_disposed) return;
    _lastTriggeredSfx = kind;
    _triggeredSfxCount++;

    final clampedScale = volumeScale.clamp(0.0, 1.0);
    final effectiveVolume = (_sfxVolume * clampedScale).clamp(0.0, 1.0);
    if (effectiveVolume <= 0.001) return;

    // Separate Answer Sound (`volumeScale <= 0.5` tap triggers) from player
    // `1.0x` Tap triggers so Answer Sound neither coalesces early player taps
    // nor causes alternating `setVolume()` IPC storms on SoundPool slots.
    final isAnswerTap =
        kind == SfxKind.tap && clampedScale <= _answerTapVolumeScaleThreshold;

    // Cross-platform 12ms same-frame chord coalesce guard: simultaneous chords
    // of the identical SfxKind fire 1 crisp punchy cue instead of stacking
    // multiple overlapping/clipping streams, while keeping triggeredSfxCount
    // and lastTriggeredSfx 100% accurate.
    final nowMicros = _monotonicMicros();
    final lastMicros =
        isAnswerTap ? _lastAnswerTapDispatchMicros : _lastSfxDispatchMicros[kind];
    if (_sfxChordCoalesceWindowMicros > 0 &&
        lastMicros != null &&
        nowMicros - lastMicros < _sfxChordCoalesceWindowMicros) {
      _coalescedSfxCount++;
      return;
    }
    if (isAnswerTap) {
      _lastAnswerTapDispatchMicros = nowMicros;
    } else {
      _lastSfxDispatchMicros[kind] = nowMicros;
    }
    _dispatchedSfxCount++;

    // Android native AAudio 32-voice lock-free FFI fast path (< 1 us, 0 IPC).
    if (_useAndroidNativeSfx && _androidSfxBridge.isAvailable) {
      final nativeKind = _resolvePreloadedAndroidNativeSfxKind(kind);
      if (nativeKind != null &&
          _androidSfxBridge.trigger(nativeKind, clampedScale)) {
        return;
      }
      _dispatchAudioplayersSfxFallback(
        kind,
        effectiveVolume,
        isAnswerTap: isAnswerTap,
      );
      return;
    }

    if (_useIosNativeSfx && _iosSfxBridge.isAvailable) {
      final nativeKind = _resolvePreloadedIosNativeSfxKind(kind);
      if (nativeKind != null) {
        _iosSfxBridge.play(
          nativeKind,
          clampedScale,
          onFallbackNeeded: () {
            _dispatchAudioplayersSfxFallback(
              kind,
              effectiveVolume,
              isAnswerTap: isAnswerTap,
            );
          },
        );
        return;
      }
      _dispatchAudioplayersSfxFallback(
        kind,
        effectiveVolume,
        isAnswerTap: isAnswerTap,
      );
      return;
    }

    _dispatchAudioplayersSfxFallback(
      kind,
      effectiveVolume,
      isAnswerTap: isAnswerTap,
    );
  }

  void _dispatchAudioplayersSfxFallback(
    SfxKind kind,
    double effectiveVolume, {
    bool isAnswerTap = false,
  }) {
    if (_disposed || !_hardwareAvailable || effectiveVolume <= 0.001) return;

    // Resolve authentic game SFX source (calibration metronome falls back to
    // real game `holdTick` / `tap` cues if loaded; unmounted cues stay silent).
    var source = _sfxSources[kind];
    if (source == null &&
        (kind == SfxKind.metronome || kind == SfxKind.metronomeAccent)) {
      source = kind == SfxKind.metronomeAccent
          ? (_sfxSources[SfxKind.tap] ?? _sfxSources[SfxKind.holdTick])
          : (_sfxSources[SfxKind.holdTick] ?? _sfxSources[SfxKind.tap]);
    }
    if (source == null) return;
    if (_isIosRuntime && source is BytesSource) return;

    // AND-2a: Route Answer Sound tap cues to their dedicated pre-leveled slot
    // pool (`0.45 * _sfxVolume`) isolated from the 1.0x `SfxKind.tap` pool.
    if (isAnswerTap && _answerTapPool.isNotEmpty) {
      final slotIndex = _answerTapCursor % _answerTapPool.length;
      _answerTapCursor = (slotIndex + 1) % _answerTapPool.length;

      final player = _answerTapPool[slotIndex];
      final isPreloaded = slotIndex < _answerTapPreloaded.length
          ? _answerTapPreloaded[slotIndex]
          : false;
      final lastVolume = slotIndex < _answerTapSlotVolumes.length
          ? _answerTapSlotVolumes[slotIndex]
          : null;

      unawaited(_fireSfxSlot(
        player: player,
        source: source,
        isPreloaded: isPreloaded,
        volume: effectiveVolume,
        lastAppliedVolume: lastVolume,
        onVolumeApplied: (applied) {
          if (!_disposed && slotIndex < _answerTapSlotVolumes.length) {
            _answerTapSlotVolumes[slotIndex] = applied;
          }
        },
        onPreloadedChanged: (ready) {
          if (!_disposed && slotIndex < _answerTapPreloaded.length) {
            _answerTapPreloaded[slotIndex] = ready;
          }
        },
      ));
      return;
    }

    final pool = _sfxPools[kind];
    if (pool != null && pool.isNotEmpty) {
      final cursor = _sfxCursors[kind] ?? 0;
      final slotIndex = cursor % pool.length;
      _sfxCursors[kind] = (slotIndex + 1) % pool.length;

      final player = pool[slotIndex];
      final preloadedList = _sfxPreloaded[kind]!;
      final isPreloaded = preloadedList[slotIndex];
      final slotVolumes = _sfxSlotVolumes.putIfAbsent(
        kind,
        () => List<double?>.filled(pool.length, null),
      );
      final lastVolume =
          slotIndex < slotVolumes.length ? slotVolumes[slotIndex] : null;

      unawaited(_fireSfxSlot(
        player: player,
        source: source,
        isPreloaded: isPreloaded,
        volume: effectiveVolume,
        lastAppliedVolume: lastVolume,
        onVolumeApplied: (applied) {
          if (!_disposed && slotIndex < slotVolumes.length) {
            slotVolumes[slotIndex] = applied;
          }
        },
        onPreloadedChanged: (ready) {
          if (!_disposed && slotIndex < preloadedList.length) {
            preloadedList[slotIndex] = ready;
          }
        },
      ));
      return;
    }

    // UI / transition cues (and mobile native fallback hits) share a compact
    // low-latency round-robin pool.
    if (_uiSfxPool.isNotEmpty) {
      final slotIndex = _uiSfxCursor % _uiSfxPool.length;
      _uiSfxCursor = (slotIndex + 1) % _uiSfxPool.length;
      final player = _uiSfxPool[slotIndex];
      unawaited(_fireSharedUiSlot(
        player: player,
        source: source,
        volume: effectiveVolume,
      ));
      return;
    }

    // On iOS / Android with native mixer active, upfront pool allocation is
    // skipped while the native RAM mixer is healthy. If a single cue failed
    // preload or native trigger returns `false`, lazily spin up a compact
    // 2-slot fallback pool so gameplay stays audible without crashing.
    if (_iosSfxBridge.isSupported ||
        _isIosRuntime ||
        _androidSfxBridge.isSupported ||
        _isAndroidRuntime) {
      unawaited(_fireLazyMobileFallbackSfx(source, effectiveVolume));
    }
  }

  Future<void> _fireLazyMobileFallbackSfx(Source source, double volume) async {
    if (_disposed || !_hardwareAvailable) return;
    if (_uiSfxPool.isEmpty && !_creatingFallbackUiPool) {
      _creatingFallbackUiPool = true;
      try {
        for (var i = 0; i < 2; i++) {
          if (_disposed) break;
          try {
            final player =
                AudioPlayer(playerId: 'chuni_mobile_fallback_sfx_$i');
            await player
                .setPlayerMode(PlayerMode.lowLatency)
                .timeout(const Duration(milliseconds: 600));
            await player
                .setReleaseMode(ReleaseMode.stop)
                .timeout(const Duration(milliseconds: 600));
            await player
                .setVolume(volume)
                .timeout(const Duration(milliseconds: 600));
            _uiSfxPool.add(player);
          } catch (_) {
            break;
          }
        }
      } finally {
        _creatingFallbackUiPool = false;
      }
    }
    if (_disposed || _uiSfxPool.isEmpty) return;
    final slotIndex = _uiSfxCursor % _uiSfxPool.length;
    _uiSfxCursor = (slotIndex + 1) % _uiSfxPool.length;
    await _fireSharedUiSlot(
      player: _uiSfxPool[slotIndex],
      source: source,
      volume: volume,
    );
  }

  /// Convenience helpers for UI, transition, and gameplay secondary cues.
  void triggerUiSfx(SfxKind kind, {double volumeScale = 0.85}) =>
      triggerSfx(kind, volumeScale: volumeScale);
  void triggerHoldTickSfx({double volumeScale = 0.45}) =>
      triggerSfx(SfxKind.holdTick, volumeScale: volumeScale);
  void triggerDamageSfx({double volumeScale = 0.90}) =>
      triggerSfx(SfxKind.damage, volumeScale: volumeScale);
  void triggerWheelTick() => triggerUiSfx(SfxKind.wheelTick, volumeScale: 0.72);
  void triggerGenreSwitch() => triggerUiSfx(SfxKind.genreSwitch, volumeScale: 0.82);
  void triggerDiffSwitch() => triggerUiSfx(SfxKind.diffSwitch, volumeScale: 0.84);
  void triggerConfirm() => triggerUiSfx(SfxKind.confirm, volumeScale: 0.90);
  void triggerCancel() => triggerUiSfx(SfxKind.cancel, volumeScale: 0.82);
  void triggerShutterClose() => triggerUiSfx(SfxKind.shutterClose, volumeScale: 0.92);
  void triggerShutterOpen() => triggerUiSfx(SfxKind.shutterOpen, volumeScale: 0.90);
  void triggerCardScan() => triggerUiSfx(SfxKind.cardScan, volumeScale: 0.92);
  void triggerRankStamp() => triggerUiSfx(SfxKind.rankStamp, volumeScale: 0.95);
  void triggerRatingUp() => triggerUiSfx(SfxKind.ratingUp, volumeScale: 0.92);

  /// Plays a crisp calibration metronome pulse (accented on downbeats).
  Future<void> playMetronomeTick({bool accent = false}) async {
    if (_disposed) return;
    if (!_initialized) {
      await initialize();
    }
    triggerSfx(accent ? SfxKind.metronomeAccent : SfxKind.metronome);
  }

  // ===========================================================================
  // Hot-Discovery (`extracted_audio_kit/`) & Native Bridge Loader
  // ===========================================================================

  /// Hot-discovers authentic audio assets from [extractedAudioKitDir]
  /// (defaulting to `E:/ChuniPort/dist/extracted_audio_kit/`), parses `chu.h`
  /// when present under [mateRoot], and optionally decodes remaining SFX and
  /// System BGM cues via [bridge] into writable [cacheDir].
  ///
  /// Mismatched entry & song-end system voices are disabled by default
  /// ([loadVoices] = `false`). Missing cues stay cleanly silent (zero synthetic
  /// audio). NEVER writes to `E:/Game/mate/`!
  Future<AudioKitDiscoveryReport> discoverAudioKit({
    String? extractedAudioKitDir,
    String? mateRoot,
    ChuniEngineBridge? bridge,
    String? cacheDir,
    ChuSfxResolver? resolver,
    bool loadUiSfx = true,
    bool loadSystemBgm = true,
    bool loadVoices = false,
    bool? transcodeOggToWav,
  }) async {
    if (!_initialized && !_disposed) {
      await initialize();
    }

    final safeCacheDir = _sanitizeWritableCacheDir(cacheDir ?? _defaultCacheDir);
    if (safeCacheDir != null) {
      _defaultCacheDir = safeCacheDir;
    }
    final shouldTranscodeOgg = transcodeOggToWav ?? _isIosRuntime;

    // 1. Resolve chu.h macros if caller did not pass a custom resolver.
    if (resolver != null) {
      _resolver = resolver;
    } else {
      final headerCandidate = (mateRoot != null && mateRoot.isNotEmpty)
          ? p.join(mateRoot, 'data', 'sound', 'chu.h')
          : (_isWindowsRuntime ? ChuSfxResolver.defaultChuHeaderPath : '');
      if (headerCandidate.isNotEmpty && await File(headerCandidate).exists()) {
        _resolver = await ChuSfxResolver.fromHeaderFile(headerCandidate);
      }
    }

    // 2. Scan extracted_audio_kit/ for .wav/.ogg/.mp3 cues.
    final kitDir = extractedAudioKitDir ??
        (_isWindowsRuntime ? ChuSfxResolver.defaultExtractedAudioKitDir : '');
    final kitIndex = await _resolver.scanExtractedAudioKit(
      kitDir,
      includeVoices: loadVoices,
    );

    final loadedSfx = <SfxKind>{};
    final fallbackSfx = <SfxKind>{};
    final loadedVoices = <ArcadeVoiceKind>{};
    final fallbackVoices = <ArcadeVoiceKind>{};
    final purgedPaths = <String>[];
    final transcodedOggCache = <String, String?>{};

    Future<String?> resolvePlayableKitFile(
      String filePath, {
      int? nativeCueId,
      required String cachePrefix,
    }) async {
      if (!shouldTranscodeOgg || !filePath.toLowerCase().endsWith('.ogg')) {
        return filePath;
      }
      if (transcodedOggCache.containsKey(filePath)) {
        return transcodedOggCache[filePath];
      }
      final resolved = await _ensurePlayableWavForOgg(
        filePath,
        bridge: bridge,
        cacheDir: safeCacheDir,
        nativeCueId: nativeCueId,
        cachePrefix: cachePrefix,
      );
      transcodedOggCache[filePath] = resolved;
      return resolved;
    }

    // 2a. Register all raw semantic slots & discovered System BGM paths.
    for (final entry in kitIndex.slotPaths.entries) {
      if (await _isValidNonEmptyAudioFile(entry.value)) {
        final playable = await resolvePlayableKitFile(
          entry.value,
          nativeCueId: kitIndex.pathToNativeCueId[entry.value],
          cachePrefix: 'ios_slot',
        );
        if (playable != null && await _isValidNonEmptyAudioFile(playable)) {
          _extractedSlotPaths[entry.key] = playable;
        }
      }
    }
    for (final entry in kitIndex.bgmPaths.entries) {
      if (await _isValidNonEmptyAudioFile(entry.value)) {
        final playable = await resolvePlayableKitFile(
          entry.value,
          nativeCueId: kitIndex.pathToNativeCueId[entry.value] ??
              _resolver.nativeBgmCueIdFor(entry.key),
          cachePrefix: 'ios_bgm',
        );
        if (playable != null && await _isValidNonEmptyAudioFile(playable)) {
          _resolvedSystemBgmPaths[entry.key] = playable;
        }
      }
    }

    // 2b. Register discovered Song Preview paths.
    for (final entry in kitIndex.songPreviewPaths.entries) {
      if (await _isValidNonEmptyAudioFile(entry.value)) {
        final playable = await resolvePlayableKitFile(
          entry.value,
          nativeCueId: entry.key,
          cachePrefix: 'ios_preview',
        );
        if (playable != null && await _isValidNonEmptyAudioFile(playable)) {
          _songPreviewPaths[entry.key] = playable;
        }
      }
    }

    // 2c. Load discovered authentic SFX files from extracted_audio_kit/.
    final targetSfxKinds = loadUiSfx
        ? ChuSfxResolver.allNativeSfxKinds
        : ChuSfxResolver.gameplaySfxKinds;
    final preferAndroidNativeWav =
        _useAndroidNativeSfx && _androidSfxBridge.isAvailable;

    Future<String?> resolvePlayableSfxFile(
      String kitFile, {
      required int? nativeCueId,
    }) async {
      final playable = await resolvePlayableKitFile(
        kitFile,
        nativeCueId: nativeCueId,
        cachePrefix: 'ios_sfx',
      );
      if (playable == null) return null;
      // On Android with native AAudio WAV mixer active, resolve sibling or
      // cached/transcoded WAV for .ogg SFX so they load straight into the
      // 32-voice RAM mixer (BGM stays untouched .ogg on MediaPlayer!).
      // If WAV resolution is unavailable, fall back to the original .ogg.
      if (preferAndroidNativeWav &&
          !shouldTranscodeOgg &&
          playable.toLowerCase().endsWith('.ogg')) {
        final wavPath = await _ensurePlayableWavForOgg(
          playable,
          bridge: bridge,
          cacheDir: safeCacheDir,
          nativeCueId: nativeCueId,
          cachePrefix: 'and_sfx',
        );
        if (wavPath != null) {
          return wavPath;
        }
      }
      return playable;
    }

    for (final kind in targetSfxKinds) {
      final kitFile = kitIndex.sfxPaths[kind];
      if (kitFile != null) {
        final nativeCueId = kitIndex.pathToNativeCueId[kitFile] ??
            _resolver.nativeSfxCueIdFor(kind);
        final playable = await resolvePlayableSfxFile(
          kitFile,
          nativeCueId: nativeCueId,
        );
        if (playable != null) {
          var loaded = await _tryInstallSfxFromFile(kind, playable);
          if (!loaded && playable != kitFile) {
            loaded = await _tryInstallSfxFromFile(kind, kitFile);
          }
          if (loaded) {
            loadedSfx.add(kind);
            continue;
          }
        }
      }
      fallbackSfx.add(kind);
    }

    // Also bind calibration metronome cues to real game click/tap assets (never synth).
    for (final metroKind in const [SfxKind.metronome, SfxKind.metronomeAccent]) {
      final metroFile = kitIndex.sfxPaths[metroKind];
      if (metroFile != null) {
        final nativeCueId = kitIndex.pathToNativeCueId[metroFile] ??
            _resolver.nativeSfxCueIdFor(
              metroKind == SfxKind.metronomeAccent
                  ? SfxKind.tap
                  : SfxKind.holdTick,
            );
        final playable = await resolvePlayableSfxFile(
          metroFile,
          nativeCueId: nativeCueId,
        );
        if (playable != null) {
          final loaded = await _tryInstallSfxFromFile(metroKind, playable);
          if (!loaded && playable != metroFile) {
            await _tryInstallSfxFromFile(metroKind, metroFile);
          }
        }
      }
    }

    // 2d. Load discovered Voice files only if explicitly requested (off by default).
    if (loadVoices) {
      for (final kind in ArcadeVoiceKind.values) {
        final kitFile = kitIndex.voicePaths[kind];
        if (kitFile != null) {
          final playable = await resolvePlayableKitFile(
            kitFile,
            nativeCueId: kitIndex.pathToNativeCueId[kitFile] ??
                _resolver.nativeVoiceCueIdFor(kind),
            cachePrefix: 'ios_voice',
          );
          if (playable != null && await registerVoicePath(kind, playable)) {
            loadedVoices.add(kind);
            continue;
          }
        }
        fallbackVoices.add(kind);
      }
    }

    // 3. Optionally decode any still-missing SFX / Voices / BGM via bridge into writable cacheDir.
    if (bridge != null && safeCacheDir != null) {
      final missingSfx = fallbackSfx.toList();
      if (missingSfx.isNotEmpty) {
        final sfxReport = await loadNativeSfxFromBridge(
          bridge,
          cacheDir: safeCacheDir,
          resolver: _resolver,
          kinds: missingSfx,
        );
        loadedSfx.addAll(sfxReport.loadedNativeKinds);
        fallbackSfx.removeAll(sfxReport.loadedNativeKinds);
        purgedPaths.addAll(sfxReport.purgedContaminatedPaths);
      }

      if (loadVoices) {
        for (final kind in fallbackVoices.toList()) {
          final loaded = await _tryLoadVoiceFromBridge(
            kind,
            bridge: bridge,
            cacheDir: safeCacheDir,
            purgedPaths: purgedPaths,
          );
          if (loaded) {
            loadedVoices.add(kind);
            fallbackVoices.remove(kind);
          }
        }
      }

      if (loadSystemBgm) {
        for (final bgmKind in ChuSfxResolver.playableBgmKinds) {
          if (_resolvedSystemBgmPaths.containsKey(bgmKind)) continue;
          await _resolveSystemBgmFile(
            bgmKind,
            bridge: bridge,
            cacheDir: safeCacheDir,
          );
        }
      }
    }

    return AudioKitDiscoveryReport(
      extractedKitIndex: kitIndex,
      loadedSfxKinds: Set<SfxKind>.unmodifiable(loadedSfx),
      fallbackSfxKinds: Set<SfxKind>.unmodifiable(fallbackSfx),
      resolvedBgmPaths: Map<ArcadeBgmKind, String>.unmodifiable(
        _resolvedSystemBgmPaths,
      ),
      loadedVoiceKinds: Set<ArcadeVoiceKind>.unmodifiable(loadedVoices),
      fallbackVoiceKinds: Set<ArcadeVoiceKind>.unmodifiable(fallbackVoices),
      discoveredPreviewCount: _songPreviewPaths.length,
      purgedContaminatedPaths: List<String>.unmodifiable(purgedPaths),
    );
  }

  /// Attempts to load native arcade hit & UI SFX WAV files from [cacheDir] or
  /// by transcoding cues through [bridge].
  ///
  /// **Strict anti-contamination rules**:
  /// 1. ONLY strictly negative SFX cue IDs (`-(chuCueId + 1) < 0`) are ever
  ///    passed to `bridge.transcodeAudioToWav` (positive `cueId >= 0` selects
  ///    full-length BGM songs in `chuni_core` and is strictly forbidden here).
  /// 2. Any pre-existing cached file or transcoded output exceeding
  ///    [maxDurationSec] (default 2.5 s) or [maxBytes] (default 600 KB) is
  ///    immediately deleted from disk so contaminated BGM audio can NEVER enter
  ///    the low-latency SFX pool.
  /// 3. Missing, oversized, or failed cues remain cleanly **SILENT** (zero
  ///    synthetic/procedural fallback tones).
  Future<NativeSfxLoadReport> loadNativeSfxFromBridge(
    ChuniEngineBridge bridge, {
    required String cacheDir,
    ChuSfxResolver? resolver,
    String? chuHeaderPath,
    Iterable<SfxKind>? kinds,
    bool includeUiSfx = true,
    double maxDurationSec = ChuSfxResolver.defaultMaxSfxDurationSec,
    int maxBytes = ChuSfxResolver.defaultMaxSfxBytes,
  }) async {
    final targetKinds = (kinds ??
            (includeUiSfx
                ? ChuSfxResolver.allNativeSfxKinds
                : ChuSfxResolver.gameplaySfxKinds))
        .toList();

    if (_disposed) {
      return NativeSfxLoadReport(
        loadedNativeKinds: const {},
        fallbackSynthKinds: Set<SfxKind>.unmodifiable(targetKinds),
        resolvedPaths: const {},
      );
    }

    if (!_initialized) {
      await initialize();
    }

    final effectiveResolver = resolver ??
        (chuHeaderPath != null
            ? await ChuSfxResolver.fromHeaderFile(chuHeaderPath)
            : _resolver);
    _resolver = effectiveResolver;

    final safeCacheDir = _sanitizeWritableCacheDir(cacheDir);
    if (safeCacheDir != null) {
      _defaultCacheDir = safeCacheDir;
      try {
        final dir = Directory(safeCacheDir);
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
      } catch (_) {}
    }

    final loadedNative = <SfxKind>{};
    final fallbackSynth = <SfxKind>{};
    final resolvedPaths = <SfxKind, String>{};
    final purgedPaths = <String>[];

    for (final kind in targetKinds) {
      final nativeCueId = effectiveResolver.nativeSfxCueIdFor(kind);
      final fileName = effectiveResolver.cacheFileNameFor(kind);
      if (nativeCueId == null || nativeCueId >= 0 || fileName == null) {
        fallbackSynth.add(kind);
        continue;
      }

      final targetPath = (safeCacheDir == null || safeCacheDir.isEmpty)
          ? fileName
          : p.join(safeCacheDir, fileName);
      Uint8List? validBytes;
      String? actualPath;

      // 1. Check existing cache file; if corrupted or contaminated (> 2.5 s / > 600 KB),
      //    immediately purge it from disk before attempting a fresh negative-ID transcode.
      final cacheCheck = await _tryReadOrPurgeSfxWavFile(
        targetPath,
        maxDurationSec: maxDurationSec,
        maxBytes: maxBytes,
      );
      if (cacheCheck.purged) {
        purgedPaths.add(targetPath);
      }
      if (cacheCheck.bytes != null) {
        validBytes = cacheCheck.bytes;
        actualPath = targetPath;
      } else {
        // 2. Ask bridge to transcode using STRICTLY NEGATIVE SFX cue ID (< 0).
        try {
          final transcodedPath =
              await bridge.transcodeAudioToWav(nativeCueId, targetPath);
          if (transcodedPath != null && transcodedPath.isNotEmpty) {
            final check = await _tryReadOrPurgeSfxWavFile(
              transcodedPath,
              maxDurationSec: maxDurationSec,
              maxBytes: maxBytes,
            );
            if (check.purged) {
              purgedPaths.add(transcodedPath);
            }
            if (check.bytes != null) {
              validBytes = check.bytes;
              actualPath = transcodedPath;
            }
          }
          if (validBytes == null && transcodedPath != targetPath) {
            final check = await _tryReadOrPurgeSfxWavFile(
              targetPath,
              maxDurationSec: maxDurationSec,
              maxBytes: maxBytes,
            );
            if (check.purged) {
              purgedPaths.add(targetPath);
            }
            if (check.bytes != null) {
              validBytes = check.bytes;
              actualPath = targetPath;
            }
          }
        } catch (_) {
          // Non-blocking: missing cues stay cleanly silent (no synthetic fallback).
        }
      }

      if (validBytes != null && actualPath != null) {
        await _installNativeSfxOverride(
          kind,
          validBytes,
          filePath: actualPath,
          mimeType: _inferMimeType(actualPath) ?? 'audio/wav',
        );
        loadedNative.add(kind);
        resolvedPaths[kind] = actualPath;
      } else {
        fallbackSynth.add(kind);
      }
    }

    return NativeSfxLoadReport(
      loadedNativeKinds: Set<SfxKind>.unmodifiable(loadedNative),
      fallbackSynthKinds: Set<SfxKind>.unmodifiable(fallbackSynth),
      resolvedPaths: Map<SfxKind, String>.unmodifiable(resolvedPaths),
      purgedContaminatedPaths: List<String>.unmodifiable(purgedPaths),
    );
  }

  /// On iOS, `AVFoundation` (`AVAudioPlayer` / `AVPlayer`) cannot natively play
  /// `.ogg` Vorbis streams. Resolves a sibling pre-extracted `wav/<stem>.wav`
  /// when available, or transcodes once into [cacheDir] via [bridge] using the
  /// slot's native `chuni_core` cue ID so every SFX & System BGM plays cleanly.
  Future<String?> _ensurePlayableWavForOgg(
    String oggPath, {
    required ChuniEngineBridge? bridge,
    required String? cacheDir,
    required int? nativeCueId,
    required String cachePrefix,
  }) async {
    final stem = p.basenameWithoutExtension(oggPath);
    final parentDir = p.dirname(oggPath);
    final siblingCandidates = <String>[
      p.join(parentDir, '$stem.wav'),
      if (p.basename(parentDir).toLowerCase() == 'ogg')
        p.join(p.dirname(parentDir), 'wav', '$stem.wav'),
      if (p.basename(parentDir).toLowerCase() == 'ogg')
        p.join(p.dirname(parentDir), '$stem.wav'),
    ];
    for (final cand in siblingCandidates) {
      if (await _isValidWavFileHeader(cand)) {
        return cand;
      }
    }

    final safeCache = _sanitizeWritableCacheDir(cacheDir);
    if (safeCache == null || safeCache.isEmpty) return null;

    final safeStem = stem.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final cueSuffix = nativeCueId != null ? '_c${nativeCueId.abs()}' : '';
    final outPath = p.join(safeCache, '${cachePrefix}_$safeStem$cueSuffix.wav');
    if (await _isValidWavFileHeader(outPath)) {
      return outPath;
    }

    if (bridge == null || nativeCueId == null) {
      return null;
    }

    try {
      await Directory(safeCache).create(recursive: true);
      final transcoded = await bridge.transcodeAudioToWav(nativeCueId, outPath);
      if (transcoded != null &&
          transcoded.isNotEmpty &&
          await _isValidWavFileHeader(transcoded)) {
        return transcoded;
      }
      if (await _isValidWavFileHeader(outPath)) {
        return outPath;
      }
    } catch (_) {}
    return null;
  }

  static Future<bool> _isValidWavFileHeader(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return false;
      final len = await file.length();
      if (len <= 44) return false;
      final raf = await file.open();
      try {
        final hdr = await raf.read(12);
        return hdr.length == 12 &&
            hdr[0] == 0x52 &&
            hdr[1] == 0x49 &&
            hdr[2] == 0x46 &&
            hdr[3] == 0x46 &&
            hdr[8] == 0x57 &&
            hdr[9] == 0x41 &&
            hdr[10] == 0x56 &&
            hdr[11] == 0x45;
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  Future<bool> _tryInstallSfxFromFile(SfxKind kind, String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return false;
      final bytes = await file.readAsBytes();
      if (!ChuSfxResolver.isValidAudioBytesForPath(
        bytes,
        filePath,
        maxDurationSec: ChuSfxResolver.defaultMaxExtractedSfxDurationSec,
        maxBytes: ChuSfxResolver.defaultMaxExtractedSfxBytes,
      )) {
        return false;
      }
      await _installNativeSfxOverride(
        kind,
        bytes,
        filePath: filePath,
        mimeType: _inferMimeType(filePath) ?? 'audio/wav',
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _tryLoadVoiceFromBridge(
    ArcadeVoiceKind kind, {
    required ChuniEngineBridge bridge,
    required String cacheDir,
    required List<String> purgedPaths,
  }) async {
    final nativeCueId = _resolver.nativeVoiceCueIdFor(kind);
    final fileName = _resolver.voiceCacheFileNameFor(kind);
    if (nativeCueId == null || nativeCueId >= 0 || fileName == null) {
      return false;
    }
    final targetPath = p.join(cacheDir, fileName);

    final cached = await _tryReadOrPurgeSfxWavFile(
      targetPath,
      maxDurationSec: ChuSfxResolver.defaultMaxVoiceDurationSec,
      maxBytes: ChuSfxResolver.defaultMaxVoiceBytes,
    );
    if (cached.purged) purgedPaths.add(targetPath);
    if (cached.bytes != null) {
      _nativeVoiceOverrides[kind] = cached.bytes!;
      _resolvedVoicePaths[kind] = targetPath;
      _voiceSources[kind] = (_isAndroidRuntime || _isIosRuntime)
          ? DeviceFileSource(targetPath, mimeType: 'audio/wav')
          : BytesSource(cached.bytes!, mimeType: 'audio/wav');
      return true;
    }

    try {
      await Directory(cacheDir).create(recursive: true);
      final out = await bridge.transcodeAudioToWav(nativeCueId, targetPath);
      final checkPath = (out != null && out.isNotEmpty) ? out : targetPath;
      final fresh = await _tryReadOrPurgeSfxWavFile(
        checkPath,
        maxDurationSec: ChuSfxResolver.defaultMaxVoiceDurationSec,
        maxBytes: ChuSfxResolver.defaultMaxVoiceBytes,
      );
      if (fresh.purged) purgedPaths.add(checkPath);
      if (fresh.bytes != null) {
        _nativeVoiceOverrides[kind] = fresh.bytes!;
        _resolvedVoicePaths[kind] = checkPath;
        _voiceSources[kind] = (_isAndroidRuntime || _isIosRuntime)
            ? DeviceFileSource(checkPath, mimeType: 'audio/wav')
            : BytesSource(fresh.bytes!, mimeType: 'audio/wav');
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<({Uint8List? bytes, bool purged})> _tryReadOrPurgeSfxWavFile(
    String filePath, {
    required double maxDurationSec,
    required int maxBytes,
  }) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        return (bytes: null, purged: false);
      }
      final fileLen = await file.length();
      if (fileLen <= 44 || fileLen > maxBytes) {
        await _safeDeleteFile(file);
        return (bytes: null, purged: true);
      }
      final bytes = await file.readAsBytes();
      if (!ChuSfxResolver.isValidSfxWavBytes(
        bytes,
        maxDurationSec: maxDurationSec,
        maxBytes: maxBytes,
      )) {
        await _safeDeleteFile(file);
        return (bytes: null, purged: true);
      }
      return (bytes: bytes, purged: false);
    } catch (_) {
      return (bytes: null, purged: false);
    }
  }

  static Future<bool> _isValidNonEmptyAudioFile(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return false;
      final len = await file.length();
      return len > 44;
    } catch (_) {
      return false;
    }
  }

  /// Guards against accidentally writing cache files into the read-only arcade
  /// data folder `E:/Game/mate/`.
  static String? _sanitizeWritableCacheDir(String? dir) {
    if (dir == null || dir.isEmpty) return null;
    final norm = dir.replaceAll('\\', '/').toLowerCase();
    if (norm == 'e:/game/mate' || norm.startsWith('e:/game/mate/')) {
      return null;
    }
    return dir;
  }

  static Future<void> _safeDeleteFile(File file) async {
    try {
      // Never delete files inside read-only E:/Game/mate/.
      final norm = file.path.replaceAll('\\', '/').toLowerCase();
      if (norm.startsWith('e:/game/mate/')) return;
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Future<void> _installNativeSfxOverride(
    SfxKind kind,
    Uint8List bytes, {
    String? filePath,
    String mimeType = 'audio/wav',
  }) async {
    _nativeSfxOverrides[kind] = bytes;
    _lastSfxDispatchMicros.remove(kind);
    final source = await _buildSfxSource(
      kind,
      bytes,
      filePath: filePath,
      mimeType: mimeType,
    );
    _sfxSources[kind] = source;

    if (_disposed) return;

    // On Android, preload resolved WAV cues directly into the native C++17
    // AAudio 32-voice lock-free RAM PCM mixer. Any non-WAV or failed cue stays
    // unloaded in native so triggerSfx falls back cleanly to SoundPool.
    if (_useAndroidNativeSfx && _androidSfxBridge.isAvailable) {
      final localPath = _sfxFilePaths[kind];
      if (localPath != null && localPath.isNotEmpty) {
        _androidSfxBridge.loadWav(kind, localPath);
      }
    }

    // On iOS, preload every resolved WAV cue directly into the native
    // AVAudioEngine RAM buffer mixer.
    if (_useIosNativeSfx && _iosSfxBridge.isAvailable) {
      final localPath = _sfxFilePaths[kind];
      if (localPath != null && localPath.isNotEmpty) {
        final preloadedNative = await _iosSfxBridge.preload(kind, localPath);
        if (!preloadedNative && !_iosSfxBridge.isAvailable) {
          _useIosNativeSfx = false;
        }
      }
    }

    if (!_hardwareAvailable || _disposed) return;

    // Keep the isolated Answer Sound tap pool preloaded in sync with Tap SFX.
    if (kind == SfxKind.tap && _answerTapPool.isNotEmpty) {
      if (_isAndroidRuntime && source is BytesSource) {
        for (var i = 0; i < _answerTapPreloaded.length; i++) {
          _answerTapPreloaded[i] = false;
        }
      } else {
        await Future.wait<void>(
          List<Future<void>>.generate(_answerTapPool.length, (i) async {
            try {
              await _answerTapPool[i]
                  .setSource(source)
                  .timeout(const Duration(milliseconds: 800));
              if (i < _answerTapPreloaded.length) {
                _answerTapPreloaded[i] = true;
              }
            } catch (_) {
              if (i < _answerTapPreloaded.length) {
                _answerTapPreloaded[i] = false;
              }
            }
          }),
        );
      }
    }

    final pool = _sfxPools[kind];
    final preloaded = _sfxPreloaded[kind];
    if (pool == null || preloaded == null) return;

    // Never pass BytesSource to Android SoundPool (lowLatency mode).
    if (_isAndroidRuntime && source is BytesSource) {
      for (var i = 0; i < preloaded.length; i++) {
        preloaded[i] = false;
      }
      return;
    }

    await Future.wait<void>(
      List<Future<void>>.generate(pool.length, (i) async {
        try {
          await pool[i]
              .setSource(source)
              .timeout(const Duration(milliseconds: 800));
          preloaded[i] = true;
        } catch (_) {
          preloaded[i] = false;
        }
      }),
    );
  }

  /// Maps gameplay [NoteType] to its authentic directional/note-type [SfxKind].
  static SfxKind mapNoteTypeToSfx(NoteType noteType) {
    switch (noteType) {
      case NoteType.exTap:
        return SfxKind.exTap;
      case NoteType.flick:
        return SfxKind.flick;
      case NoteType.hold:
        return SfxKind.hold;
      case NoteType.slide:
      case NoteType.slideCurve:
        return SfxKind.slide;
      case NoteType.airUp:
      case NoteType.airUpLeft:
      case NoteType.airUpRight:
        return SfxKind.airUp;
      case NoteType.airDown:
      case NoteType.airDownLeft:
      case NoteType.airDownRight:
        return SfxKind.airDown;
      case NoteType.airHold:
      case NoteType.airAction:
        return SfxKind.airAction;
      case NoteType.damage:
        return SfxKind.damage;
      case NoteType.tap:
        return SfxKind.tap;
    }
  }

  Future<void> _fireSfxSlot({
    required AudioPlayer player,
    required Source? source,
    required bool isPreloaded,
    required double volume,
    required double? lastAppliedVolume,
    required void Function(double volume) onVolumeApplied,
    required void Function(bool ready) onPreloadedChanged,
  }) async {
    if (_disposed || source == null) return;
    try {
      if (isPreloaded) {
        // AND-2a: Do NOT issue a serial `await player.stop()` before
        // retriggering preloaded low-latency slots — avoids an extra
        // MethodChannel roundtrip and EventChannel state-broadcast storm.
        if (lastAppliedVolume == null ||
            (lastAppliedVolume - volume).abs() > 1e-3) {
          await player.setVolume(volume);
          onVolumeApplied(volume);
        }
        await player.resume();
        return;
      }
    } catch (_) {
      onPreloadedChanged(false);
    }

    final mode = (_isAndroidRuntime && source is BytesSource)
        ? PlayerMode.mediaPlayer
        : PlayerMode.lowLatency;
    try {
      await player.play(
        source,
        volume: volume,
        mode: mode,
      );
      onVolumeApplied(volume);
      onPreloadedChanged(true);
    } catch (_) {}
  }

  /// Installs a synthetic test SFX pool to verify slot volume caching and
  /// hardware dispatch behavior deterministically in headless unit tests.
  @visibleForTesting
  void debugInstallTestSfxPool(
    SfxKind kind,
    List<AudioPlayer> players, {
    required Source source,
    bool preloaded = true,
    double? initialVolume,
  }) {
    _hardwareAvailable = true;
    _sfxSources[kind] = source;
    _sfxPools[kind] = List<AudioPlayer>.of(players);
    _sfxPreloaded[kind] = List<bool>.filled(players.length, preloaded);
    _sfxSlotVolumes[kind] = List<double?>.filled(players.length, initialVolume);
    _sfxCursors[kind] = 0;
  }

  /// Installs a synthetic test Answer Sound (`volumeScale <= 0.5`) tap pool to
  /// verify AND-2a volume isolation deterministically in headless unit tests.
  @visibleForTesting
  void debugInstallTestAnswerTapPool(
    List<AudioPlayer> players, {
    required Source source,
    bool preloaded = true,
    double? initialVolume,
  }) {
    _hardwareAvailable = true;
    _sfxSources.putIfAbsent(SfxKind.tap, () => source);
    _answerTapPool
      ..clear()
      ..addAll(players);
    _answerTapPreloaded
      ..clear()
      ..addAll(List<bool>.filled(players.length, preloaded));
    _answerTapSlotVolumes
      ..clear()
      ..addAll(List<double?>.filled(players.length, initialVolume));
    _answerTapCursor = 0;
  }

  /// Enables or disables the iOS native SFX routing flag in headless tests
  /// paired with an injected mock [IosLowLatencySfxBridge].
  @visibleForTesting
  void debugSetIosNativeSfxEnabledForTest(bool enabled) {
    _useIosNativeSfx = enabled;
    if (enabled && _iosSfxBridge.isSupported) {
      _iosSfxBridge.setVolume(_sfxVolume);
    }
  }

  /// Enables or disables the Android native AAudio SFX routing flag in headless
  /// tests paired with an injected mock [AndroidLowLatencySfxBridge].
  @visibleForTesting
  void debugSetAndroidNativeSfxEnabledForTest(bool enabled) {
    _useAndroidNativeSfx = enabled;
    if (enabled && _androidSfxBridge.isSupported) {
      _androidSfxBridge.setMasterVolume(_sfxVolume);
    }
  }

  Future<void> _fireSharedUiSlot({
    required AudioPlayer player,
    required Source source,
    required double volume,
  }) async {
    if (_disposed) return;
    final mode = (_isAndroidRuntime && source is BytesSource)
        ? PlayerMode.mediaPlayer
        : PlayerMode.lowLatency;
    try {
      if (mode != PlayerMode.lowLatency &&
          player.state == PlayerState.playing) {
        await player.stop();
      }
      await player.play(
        source,
        volume: volume,
        mode: mode,
      );
    } catch (_) {}
  }

  static String? _inferMimeType(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.wav')) return 'audio/wav';
    if (lower.endsWith('.ogg')) return 'audio/ogg';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.flac')) return 'audio/flac';
    if (lower.endsWith('.m4a') || lower.endsWith('.aac')) return 'audio/aac';
    return null;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _isBgmPlaying = false;
    _isSystemBgmPlaying = false;
    _isSongPreviewPlaying = false;
    _isSongPreviewPending = false;
    _previewDebounceTimer?.cancel();
    _previewDebounceTimer = null;
    _clockPll.stop();

    unawaited(_bgmPosSub?.cancel());
    unawaited(_bgmStateSub?.cancel());
    _bgmPosSub = null;
    _bgmStateSub = null;

    void disposePlayer(AudioPlayer? p) {
      if (p != null) {
        unawaited(p.dispose().catchError((_) {}));
      }
    }

    disposePlayer(_bgmPlayer);
    disposePlayer(_systemBgmPlayerA);
    disposePlayer(_systemBgmPlayerB);
    disposePlayer(_previewPlayer);
    disposePlayer(_voicePlayer);
    _bgmPlayer = null;
    _systemBgmPlayerA = null;
    _systemBgmPlayerB = null;
    _previewPlayer = null;
    _voicePlayer = null;

    for (final pool in _sfxPools.values) {
      for (final player in pool) {
        disposePlayer(player);
      }
    }
    for (final player in _answerTapPool) {
      disposePlayer(player);
    }
    for (final player in _uiSfxPool) {
      disposePlayer(player);
    }
    if (_androidSfxBridge.isSupported) {
      _androidSfxBridge.dispose();
    }
    if (_iosSfxBridge.isSupported) {
      unawaited(_iosSfxBridge.dispose());
    }
    _useAndroidNativeSfx = false;
    _useIosNativeSfx = false;
    _sfxPools.clear();
    _sfxPreloaded.clear();
    _sfxSlotVolumes.clear();
    _sfxCursors.clear();
    _sfxFilePaths.clear();
    _lastSfxDispatchMicros.clear();
    _answerTapPool.clear();
    _answerTapPreloaded.clear();
    _answerTapSlotVolumes.clear();
    _answerTapCursor = 0;
    _lastAnswerTapDispatchMicros = null;
    _uiSfxPool.clear();
  }
}
