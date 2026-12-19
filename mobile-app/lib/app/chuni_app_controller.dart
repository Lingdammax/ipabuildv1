import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../arcade_assets/arcade_assets.dart';
import '../audio/audio.dart';
import '../core_types/core_types.dart';
import '../engine_bridge/engine_bridge.dart';
import '../features/features.dart';
import '../gameplay/renderer/note_texture_atlas.dart';
import '../input/input.dart';
import '../ui/flow/flow.dart';
import '../ui/header_and_userbox/header_and_userbox.dart';
import '../ui/select/select.dart';

/// Central application state coordinator wiring all clean-room ChuniMate
/// subsystems together: storage, localization, hybrid Rust/Dart engine bridge,
/// layered VFS & pack upgrades, network source/offline sync, low-latency audio
/// with extracted audio kit discovery, GPU DDS/SVO/AFB texture atlas, A000
/// cosmetic catalog & UserBox loadout, jacket cache, multi-touch/Air input
/// coordinator, and Wi-Fi wireless receiver.
class ChuniAppController extends ChangeNotifier {
  ChuniAppController({
    LocalStorageService? storage,
    ChuniTranslationLoader? translation,
    ChuniEngineBridge? bridge,
    ChuniAudioEngine? audioEngine,
    ChuniInputCoordinator? inputCoordinator,
    WirelessControllerServer? wirelessServer,
    ArcadeTextureAtlas? textureAtlas,
    ArcadeA000Catalog? a000Catalog,
    WindowsDisplayController? windowsDisplayController,
    this.extractedUiKitDir = ArcadeTextureAtlas.defaultExtractedUiKitDir,
    this.extractedAudioKitDir = ChuSfxResolver.defaultExtractedAudioKitDir,
    this.autoDetectMateFiles = true,
    this.enableHardwareAudio = true,
    this.enableWindowsDisplayControl = true,
    this.enableBundledStarterPack = true,
    this.initStepTimeout = const Duration(seconds: 8),
    this.mountStepTimeout,
    this.starterPackTimeout = const Duration(seconds: 60),
    this.bundledStarterPackExistsChecker,
    this.bundledStarterPackLoader,
    this.isIosOverride,
    this.iosBundledPackDirOverride,
    this.iosDocumentsDirOverride,
    this.isAndroidOverride,
    this.androidExternalPacksDirOverride,
    this.bgmCacheMaxFiles = defaultBgmCacheMaxFiles,
    this.bgmCacheMaxBytes = defaultBgmCacheMaxBytes,
  })  : storage = storage ?? LocalStorageService(),
        translation = translation ?? ChuniTranslationLoader(),
        bridge = bridge ?? HybridChuniEngineBridge(),
        audioEngine = audioEngine ??
            ChuniAudioEngine(enableHardwareAudio: enableHardwareAudio),
        inputCoordinator = inputCoordinator ?? ChuniInputCoordinator() {
    if (textureAtlas != null) {
      this.textureAtlas = textureAtlas;
      _ownsTextureAtlas = false;
    } else if (autoDetectMateFiles) {
      this.textureAtlas = ArcadeTextureAtlas.instance;
      _ownsTextureAtlas = false;
    } else {
      this.textureAtlas = ArcadeTextureAtlas(
        autoDetectDefaultDirs: false,
        bridge: this.bridge,
      );
      _ownsTextureAtlas = true;
    }

    if (a000Catalog != null) {
      this.a000Catalog = a000Catalog;
    } else if (autoDetectMateFiles) {
      this.a000Catalog = ArcadeA000Catalog.instance;
    } else {
      this.a000Catalog = ArcadeA000Catalog(autoDetectDefaultDirs: false);
    }

    this.wirelessServer = wirelessServer ??
        WirelessControllerServer(
          coordinator: this.inputCoordinator,
          autoEchoLedFeedback: true,
        );
    networkManager = NetworkProfileManager(
      storage: this.storage,
      bridge: this.bridge,
    );
    packManager = PackUpgradeManager(
      bridge: this.bridge,
      storage: this.storage,
    );
    jacketCache = JacketTextureCache(bridge: this.bridge);

    if (windowsDisplayController != null) {
      windowsDisplay = windowsDisplayController;
      _ownsWindowsDisplay = false;
    } else {
      windowsDisplay = WindowsDisplayController();
      _ownsWindowsDisplay = true;
    }

    this.storage.addListener(_forwardNotify);
    this.translation.addListener(_forwardNotify);
    networkManager.addListener(_forwardNotify);
    packManager.addListener(_forwardNotify);
    windowsDisplay.addListener(_forwardNotify);
  }

  final LocalStorageService storage;
  final ChuniTranslationLoader translation;
  final ChuniEngineBridge bridge;
  final ChuniAudioEngine audioEngine;
  final ChuniInputCoordinator inputCoordinator;
  late final ArcadeTextureAtlas textureAtlas;
  late final ArcadeA000Catalog a000Catalog;
  late final bool _ownsTextureAtlas;
  late final WirelessControllerServer wirelessServer;
  late final NetworkProfileManager networkManager;
  late final PackUpgradeManager packManager;
  late final JacketTextureCache jacketCache;
  late final WindowsDisplayController windowsDisplay;
  late final bool _ownsWindowsDisplay;

  final String extractedUiKitDir;
  final String extractedAudioKitDir;
  final bool autoDetectMateFiles;
  final bool enableHardwareAudio;
  final bool enableWindowsDisplayControl;
  final bool enableBundledStarterPack;
  final Duration initStepTimeout;
  final Duration? mountStepTimeout;
  final Duration starterPackTimeout;

  Duration get _effectiveMountStepTimeout =>
      mountStepTimeout ??
      (initStepTimeout < const Duration(seconds: 2)
          ? initStepTimeout
          : const Duration(seconds: 45));
  static const int defaultBgmCacheMaxFiles = 18;
  static const int defaultBgmCacheMaxBytes = 600 * 1024 * 1024;
  static const Duration defaultBgmPrewarmDebounce = Duration(milliseconds: 250);

  final Future<bool> Function(String assetPath)? bundledStarterPackExistsChecker;
  final Future<ByteData> Function(String assetPath)? bundledStarterPackLoader;
  final bool? isIosOverride;
  final String? iosBundledPackDirOverride;
  final String? iosDocumentsDirOverride;
  final bool? isAndroidOverride;
  final String? androidExternalPacksDirOverride;
  final int bgmCacheMaxFiles;
  final int bgmCacheMaxBytes;

  final List<ChupackZipReader> _mountedArchiveReaders = <ChupackZipReader>[];
  String? _lastCleanedBgmFingerprint;
  final Map<String, Future<String?>> _inFlightBgmPrepares =
      <String, Future<String?>>{};
  final Map<String, int> _bgmCacheTouchSeq = <String, int>{};
  int _bgmTouchCounter = 0;
  Timer? _bgmPrewarmTimer;
  int _bgmPrewarmGeneration = 0;
  int? _lastPrewarmedCueId;
  String? _lastPrewarmedFingerprint;

  bool get _isIosRuntime => isIosOverride ?? (!kIsWeb && Platform.isIOS);
  bool get _isAndroidRuntime =>
      isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
  bool get _isMobileRuntime => _isIosRuntime || _isAndroidRuntime;
  List<ChupackZipReader> get mountedArchiveReaders =>
      List<ChupackZipReader>.unmodifiable(_mountedArchiveReaders);

  bool _isReady = false;
  bool _isInitializing = false;
  bool _disposed = false;
  String? _initError;
  String _initStatusMessage = 'MOUNTING CLEAN-ROOM ENGINE & VFS CATALOG...';
  List<SongEntry> _catalog = const [];

  ArcadeLoadoutSelection _loadout = const ArcadeLoadoutSelection();
  bool _hasPersistedLoadout = false;
  AudioKitDiscoveryReport? _audioKitReport;

  SongEntry? _showcaseSong;
  int _showcaseDiffIdx = 3;

  bool get _isWindowsRuntime =>
      !_isIosRuntime && !_isAndroidRuntime && !kIsWeb && Platform.isWindows;

  bool get isReady => _isReady;
  bool get isInitializing => _isInitializing;
  String? get initError => _initError;
  String get initStatusMessage => _initStatusMessage;
  List<SongEntry> get catalog => _catalog;
  VfsVersionInfo? get versionInfo =>
      packManager.versionInfo ?? bridge.versionInfo;

  GameplaySettings get settings => storage.settings;
  PlayerProfile get activeProfile => storage.activeProfile;
  SegatoolsConfig get segatoolsConfig => storage.segatoolsConfig;
  ArcadeLoadoutSelection get loadout => _loadout;
  AudioKitDiscoveryReport? get audioKitReport => _audioKitReport;

  SongEntry? get showcaseSong => _showcaseSong ?? firstPlayableSong;
  int get showcaseDiffIdx => _showcaseDiffIdx;

  SongEntry? get firstPlayableSong =>
      _catalog.isNotEmpty ? _catalog.first : null;

  /// Deterministic 8-hex FNV-1a fingerprint derived from all currently mounted
  /// VFS layers (`id + versionString + songCount`).
  ///
  /// Isolates `bgm_cache/cue_<cueId>_<fp>.(wav|ogg)` across multi-pack stack
  /// upgrades and rollbacks without invalidating on iOS container UUID rotation.
  static String computeVfsFingerprint(VfsVersionInfo? info) {
    final layers = info?.layers ?? const <VfsLayerInfo>[];
    if (layers.isEmpty) return '00000000';
    var hash = 0x811c9dc5;
    void mix(String value) {
      for (int i = 0; i < value.length; i++) {
        hash ^= value.codeUnitAt(i);
        hash = (hash * 0x01000193) & 0xFFFFFFFF;
      }
      hash ^= 0x1F;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }

    for (final layer in layers) {
      mix(layer.id);
      mix(layer.versionString);
      mix(layer.songCount.toString());
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  /// Canonical fingerprinted BGM cache filename (`cue_<cueId>_<fp>.<ext>`).
  static String bgmCacheFileName(
    int cueId,
    String fingerprint, {
    String extension = 'wav',
  }) {
    final cleanExt =
        extension.startsWith('.') ? extension.substring(1) : extension;
    return 'cue_${cueId}_$fingerprint.$cleanExt';
  }

  /// Deterministic 8-hex fingerprint of the active mounted VFS layer stack.
  String get vfsFingerprint => computeVfsFingerprint(versionInfo);

  /// `true` when only `mobile_delta` pack(s) with `requiresBase == true` are
  /// mounted without any full/base layer (`FullLibrary` / `A000`).
  bool get hasMissingBaseWarning => packManager.hasMissingBaseWarning();

  /// Human-readable non-blocking missing-base advisory banner copy, or `null`
  /// when a base layer is mounted or no delta pack requires one.
  String? get missingBaseWarningMessage => hasMissingBaseWarning
      ? '仅检测到增量更新包，缺少基础全量包 FullLibrary.chupack，请将基础包放入同一目录以启用完整曲库与 UI/音效'
      : null;

  /// Uninstalls a mounted Delta `.chupack` layer cleanly via [PackUpgradeManager],
  /// hot-reloading back to the Base stack and purging stale audio caches
  /// without ever touching `user_data/`.
  Future<PackUpgradeDiff> uninstallDeltaLayer(
    String deltaArchivePath, {
    bool deleteArchiveFile = false,
    void Function(String statusMessage)? onStatus,
  }) async {
    final diff = await packManager.uninstallDeltaLayer(
      deltaArchivePath,
      deleteArchiveFile: deleteArchiveFile,
      onStatus: onStatus,
    );
    await reloadCatalog(clearCaches: true);
    return diff;
  }

  /// Writable cache directory used for debounced song previews and audio cache,
  /// isolated by the active [vfsFingerprint].
  String? get writablePreviewCacheDir {
    if (storage.inMemoryOnly) return null;
    try {
      return p.join(storage.rootDirectory.path, 'preview_cache', vfsFingerprint);
    } catch (_) {
      return null;
    }
  }

  ArcadeStageEntry? get activeStageEntry =>
      a000Catalog.findStage(_loadout.stageId);

  ArcadeFrameEntry? get activeFrameEntry =>
      a000Catalog.findFrame(_loadout.frameId);

  /// Resolves the best available DDS portrait path for [characterId] (or the
  /// active loadout/profile character).
  /// `tier`: 0 = full `1080x1080` (`_00.dds`), 1 = bust (`_01.dds`), 2 = icon (`_02.dds`).
  String resolveCharacterPortraitPath({
    int? characterId,
    int tier = 0,
  }) {
    final targetId = characterId ?? _loadout.characterId;
    final entry = a000Catalog.findCharacter(targetId) ??
        a000Catalog.findCharacter(activeProfile.characterId) ??
        (a000Catalog.characters.isNotEmpty
            ? a000Catalog.characters.first
            : null);
    if (entry != null) {
      if (tier == 2) {
        return entry.iconDdsRelPath ??
            entry.bustDdsRelPath ??
            entry.fullDdsRelPath;
      }
      if (tier == 1) {
        return entry.bustDdsRelPath ?? entry.fullDdsRelPath;
      }
      return entry.fullDdsRelPath;
    }
    return ArcadeHeaderPresets.characterPortraitRelPath(targetId, tier: tier);
  }

  /// Resolves the best available DDS nameplate path for [namePlateId].
  String resolveNamePlatePath({int? namePlateId}) {
    final targetId = namePlateId ?? _loadout.namePlateId;
    final entry = a000Catalog.findNamePlate(targetId) ??
        (a000Catalog.namePlates.isNotEmpty
            ? a000Catalog.namePlates.first
            : null);
    if (entry != null) return entry.ddsRelPath;
    return ArcadeHeaderPresets.namePlateRelPath(targetId);
  }

  void _forwardNotify() {
    if (!_disposed) {
      if (_lastCleanedBgmFingerprint != null &&
          vfsFingerprint != _lastCleanedBgmFingerprint) {
        unawaited(_cleanupStaleBgmCacheIfFingerprintChanged());
      }
      notifyListeners();
    }
  }

  void _setInitStatus(String message) {
    if (_disposed || _initStatusMessage == message) return;
    _initStatusMessage = message;
    notifyListeners();
  }

  String? _resolveEffectiveMateRoot() {
    final configured = storage.vfsMountConfig.mateRoot.trim();
    if (configured.isNotEmpty) {
      // Never probe Windows drive letters (e.g. E:/Game/mate) on Android/iOS.
      final looksLikeWindowsDrive =
          configured.length >= 2 && configured[1] == ':';
      if ((!looksLikeWindowsDrive || _isWindowsRuntime) &&
          Directory(configured).existsSync()) {
        return configured;
      }
    }
    if (autoDetectMateFiles &&
        _isWindowsRuntime &&
        Directory(p.join(ArcadeTextureAtlas.defaultMateRoot, 'data'))
            .existsSync()) {
      return ArcadeTextureAtlas.defaultMateRoot;
    }
    return null;
  }

  /// Resolves an extracted `.chupack` root directory (containing `extracted_ui_kit`,
  /// `extracted_audio_kit`, `surfboard`, `dds`, `stage`, `namePlate`, or `ddsImage`)
  /// so mobile builds with bundled or imported `.chupack`s get full arcade visuals & audio.
  String? _resolvePackAssetRoot() {
    final candidates = <String>[];
    if (!storage.inMemoryOnly) {
      final configuredPack = storage.vfsMountConfig.packDir.trim();
      if (configuredPack.isNotEmpty) candidates.add(configuredPack);
      try {
        candidates.add(storage.defaultPacksDirectoryPath);
      } catch (_) {}
    }
    for (final layer in versionInfo?.layers ?? const <VfsLayerInfo>[]) {
      if (layer.path.isNotEmpty && !layer.path.startsWith('builtin://')) {
        candidates.add(layer.path);
      }
    }

    bool hasPackAssets(String dirPath) {
      final d = Directory(dirPath);
      if (!d.existsSync()) return false;
      return Directory(p.join(dirPath, 'extracted_ui_kit')).existsSync() ||
          Directory(p.join(dirPath, 'extracted_audio_kit')).existsSync() ||
          Directory(p.join(dirPath, 'surfboard')).existsSync() ||
          Directory(p.join(dirPath, 'dds')).existsSync() ||
          Directory(p.join(dirPath, 'stage')).existsSync() ||
          Directory(p.join(dirPath, 'frame')).existsSync() ||
          Directory(p.join(dirPath, 'namePlate')).existsSync() ||
          Directory(p.join(dirPath, 'ddsImage')).existsSync() ||
          File(p.join(dirPath, 'data.conf')).existsSync();
    }

    for (final cand in candidates) {
      try {
        if (hasPackAssets(cand)) return cand;
      } catch (_) {}
    }
    return null;
  }

  String _resolveEffectiveExtractedUiKitDir(String? packAssetRoot) {
    if (packAssetRoot != null && packAssetRoot.isNotEmpty) {
      final packUi = p.join(packAssetRoot, 'extracted_ui_kit');
      if (Directory(packUi).existsSync()) return packUi;
    }
    if (!autoDetectMateFiles || extractedUiKitDir.isEmpty) return '';
    final isDefaultWinPath =
        extractedUiKitDir == ArcadeTextureAtlas.defaultExtractedUiKitDir;
    if (isDefaultWinPath && !_isWindowsRuntime) return '';
    return Directory(extractedUiKitDir).existsSync() ? extractedUiKitDir : '';
  }

  String _resolveEffectiveExtractedAudioKitDir(String? packAssetRoot) {
    if (packAssetRoot != null && packAssetRoot.isNotEmpty) {
      final packAudio = p.join(packAssetRoot, 'extracted_audio_kit');
      if (Directory(packAudio).existsSync()) return packAudio;
    }
    if (!autoDetectMateFiles || extractedAudioKitDir.isEmpty) return '';
    final isDefaultWinPath =
        extractedAudioKitDir == ChuSfxResolver.defaultExtractedAudioKitDir;
    if (isDefaultWinPath && !_isWindowsRuntime) return '';
    return Directory(extractedAudioKitDir).existsSync()
        ? extractedAudioKitDir
        : '';
  }

  /// Initializes every subsystem safely with bounded timeouts and zero writes
  /// to read-only game paths so startup can never hang indefinitely on splash.
  Future<void> initialize() async {
    if (_isReady || _isInitializing || _disposed) return;
    _isInitializing = true;
    _initError = null;
    _initStatusMessage = 'INITIALIZING LOCAL STORAGE...';
    notifyListeners();

    try {
      // 1. Local JSON persistence (always writes to app-writable folder).
      try {
        await storage.initialize().timeout(initStepTimeout);
        await _loadPersistedLoadout().timeout(initStepTimeout);
      } catch (e) {
        _initError = 'storage: $e';
      }

      if (!storage.inMemoryOnly && storage.isInitialized) {
        try {
          audioEngine.setWritableCacheDir(
            p.join(storage.rootDirectory.path, 'sfx_cache'),
          );
        } catch (_) {}
      }

      // 2. Localization loader (only auto-probes Windows E:/Game/mate path on Windows).
      translation.languageCode = storage.settings.languageCode;
      if (autoDetectMateFiles && _isWindowsRuntime) {
        try {
          await translation.autoLoadDefault().timeout(initStepTimeout);
        } catch (_) {}
      }

      // 3. Auto-detect plaintext segatools.ini on first run (Windows only).
      if (autoDetectMateFiles &&
          _isWindowsRuntime &&
          storage.segatoolsConfig.rawIniPath.isEmpty &&
          storage.segatoolsConfig.dnsDefault.isEmpty) {
        try {
          final detectedIni = networkManager.detectDefaultSegatoolsPath();
          if (detectedIni != null) {
            final preservedMode = storage.segatoolsConfig.networkSyncMode;
            final imported = await networkManager
                .importSegatoolsFromFile(
                  detectedIni,
                  alsoImportSiblingFelica: true,
                )
                .timeout(initStepTimeout);
            if (imported.networkSyncMode != preservedMode) {
              await networkManager
                  .updateConfig(
                    imported.copyWith(networkSyncMode: preservedMode),
                  )
                  .timeout(initStepTimeout);
            }
          }
        } catch (_) {}
      }

      // 4. Mount layered VFS (read-only E:/Game/mate, packs, or demo fallback).
      _setInitStatus('MOUNTING CLEAN-ROOM ENGINE & VFS CATALOG...');
      try {
        await packManager.mountCurrent().timeout(_effectiveMountStepTimeout);
      } catch (_) {
        // Fallback mount with no mateRoot guarantees built-in demo songs load cleanly.
        try {
          await bridge
              .mount(
                mateRoot: null,
                packDir: storage.isInitialized
                    ? storage.defaultPacksDirectoryPath
                    : null,
                extraLayers: const [],
              )
              .timeout(_effectiveMountStepTimeout);
        } catch (_) {}
      }

      // 4b. Mobile auto-discovery & zero-copy mount:
      //     - iOS: Files App (Documents) & Runner.app/BundledPack/*.chupack
      //     - Android: External ChuniMatePacks & Documents/*.chupack (45s timeout)
      if (enableBundledStarterPack && !storage.inMemoryOnly && _isIosRuntime) {
        try {
          await packManager
              .maybeInstallIosExternalPacks(
                bundledPackDirOverride: iosBundledPackDirOverride,
                documentsDirOverride: iosDocumentsDirOverride,
                isIosOverride: _isIosRuntime,
                onStatus: _setInitStatus,
              )
              .timeout(starterPackTimeout);
        } catch (e) {
          debugPrint('[ChuniMate] iOS external pack auto-mount skipped: $e');
        }
      }
      if (enableBundledStarterPack &&
          !storage.inMemoryOnly &&
          _isAndroidRuntime) {
        try {
          await packManager
              .maybeInstallAndroidExternalPacks(
                externalPacksDirOverride: androidExternalPacksDirOverride,
                isAndroidOverride: _isAndroidRuntime,
                onStatus: _setInitStatus,
              )
              .timeout(_effectiveMountStepTimeout);
        } catch (e) {
          debugPrint('[ChuniMate] Android external pack auto-mount skipped: $e');
        }
      }
      if (enableBundledStarterPack &&
          !storage.inMemoryOnly &&
          _isWindowsRuntime) {
        try {
          await packManager
              .maybeSyncWindowsPacksDir(
                isWindowsOverride: _isWindowsRuntime,
                onStatus: _setInitStatus,
              )
              .timeout(_effectiveMountStepTimeout);
        } catch (e) {
          debugPrint('[ChuniMate] Windows packs dir auto-sync skipped: $e');
        }
      }

      // 4c. Optional first-boot bundled starter-pack auto-extraction (no-op for lean APKs).
      if (enableBundledStarterPack &&
          !storage.inMemoryOnly &&
          !packManager.hasRealMountedCharts) {
        try {
          await packManager
              .maybeInstallBundledStarterPack(
                assetExistsChecker: bundledStarterPackExistsChecker,
                assetLoader: bundledStarterPackLoader,
                onStatus: _setInitStatus,
              )
              .timeout(starterPackTimeout);
        } catch (e) {
          debugPrint('[ChuniMate] starter pack auto-install skipped: $e');
        }
      }

      _setInitStatus('LOADING SONG CATALOG...');
      try {
        await reloadCatalog(clearCaches: false)
            .timeout(_effectiveMountStepTimeout);
      } catch (_) {}

      // 5. Configure GPU Texture Atlas, A000 Catalog, zero-copy ZIP64 readers,
      //    pack metadata cache, stale BGM cache pruning, and pack translations.
      await _syncMountedArchiveReaders();
      try {
        await packManager.refreshMountedPackMetadata().timeout(initStepTimeout);
      } catch (_) {}
      await _cleanupStaleBgmCacheIfFingerprintChanged();
      await enforceBgmCacheLruCap();
      final effectiveMateRoot = _resolveEffectiveMateRoot();
      final packAssetRoot = _resolvePackAssetRoot();
      final effectiveAssetRoot = effectiveMateRoot ?? packAssetRoot;
      final effectiveUiKitDir =
          _resolveEffectiveExtractedUiKitDir(packAssetRoot);
      final effectiveAudioKitDir =
          _resolveEffectiveExtractedAudioKitDir(packAssetRoot);

      if (packAssetRoot != null && translation.fileEntryCount == 0) {
        final packTrans = File(p.join(packAssetRoot, 'chusan_trans.txt'));
        if (packTrans.existsSync()) {
          try {
            await translation
                .loadFromFile(packTrans.path)
                .timeout(initStepTimeout);
          } catch (_) {}
        }
      }

      textureAtlas.configure(
        mateRoot: effectiveAssetRoot,
        extractedUiKitDir: effectiveUiKitDir,
        bridge: bridge,
        vfsByteReader: _mountedArchiveReaders.isNotEmpty
            ? _readFromMountedArchives
            : null,
      );
      if (effectiveMateRoot != null) {
        a000Catalog.configure(
          mateRoot: effectiveMateRoot,
          archiveReaders: _mountedArchiveReaders,
          clearCache: false,
        );
      } else if (packAssetRoot != null || _mountedArchiveReaders.isNotEmpty) {
        a000Catalog.configure(
          a000Root: packAssetRoot,
          archiveReaders: _mountedArchiveReaders,
          clearCache: false,
        );
      }

      // 6. Initialize low-latency audio engine & discover extracted audio slots.
      _setInitStatus('INITIALIZING LOW-LATENCY AUDIO ENGINE...');
      audioEngine.applySettings(storage.settings);
      try {
        await audioEngine.initialize().timeout(initStepTimeout);
      } catch (e) {
        debugPrint('[ChuniMate] audioEngine.initialize timeout/error: $e');
      }

      if (effectiveAudioKitDir.isNotEmpty ||
          (autoDetectMateFiles && effectiveMateRoot != null)) {
        final sfxCacheDir = (!storage.inMemoryOnly && storage.isInitialized)
            ? p.join(storage.rootDirectory.path, 'sfx_cache')
            : null;
        final needsIosOggTranscode = _isIosRuntime;
        try {
          _audioKitReport = await audioEngine
              .discoverAudioKit(
                extractedAudioKitDir: effectiveAudioKitDir,
                mateRoot: effectiveMateRoot,
                bridge: needsIosOggTranscode ? bridge : null,
                cacheDir: sfxCacheDir,
                transcodeOggToWav: needsIosOggTranscode,
              )
              .timeout(
                needsIosOggTranscode
                    ? const Duration(seconds: 30)
                    : initStepTimeout,
              );
        } catch (_) {}

        if (sfxCacheDir != null && effectiveMateRoot != null) {
          // Fire-and-forget optional bridge fallback for any cues not in extracted kit.
          // ignore: unawaited_futures
          audioEngine
              .discoverAudioKit(
                extractedAudioKitDir: effectiveAudioKitDir,
                mateRoot: effectiveMateRoot,
                bridge: bridge,
                cacheDir: sfxCacheDir,
              )
              .then((report) {
                if (!_disposed) {
                  _audioKitReport = report;
                }
              })
              .catchError((_) {});
        }
      }

      // 7. Kick off non-blocking A000 scan & core UI texture warm-up on real installs or packs.
      final hasGameplayTextureSource =
          _mountedArchiveReaders.any(_archiveHasGameplayTextures) ||
              effectiveMateRoot != null ||
              (packAssetRoot != null && _dirHasGameplayTextures(packAssetRoot));
      if ((effectiveAssetRoot != null || _mountedArchiveReaders.isNotEmpty) &&
          (autoDetectMateFiles ||
              packAssetRoot != null ||
              _mountedArchiveReaders.isNotEmpty)) {
        // ignore: unawaited_futures
        a000Catalog
            .scanAll(parseXmlMetadata: true, maxTrophies: 240)
            .then((_) async {
              if (!_disposed) {
                _hydrateAuthenticLoadoutDefaults();
                final resolvedName = await a000Catalog
                    .lookupCharacterNameFromArchives(_loadout.characterId);
                if (!_disposed &&
                    resolvedName != null &&
                    resolvedName.isNotEmpty &&
                    RegExp(r'^(chara|ddsImage)\d+', caseSensitive: false)
                        .hasMatch(_loadout.characterName)) {
                  _loadout = _loadout.copyWith(characterName: resolvedName);
                }
                if (!_disposed) {
                  notifyListeners();
                  if (hasGameplayTextureSource) {
                    unawaited(triggerIdleCoreTexturePrewarm());
                  }
                }
              }
            })
            .catchError((_) {});
        // ignore: unawaited_futures
        textureAtlas
            .preloadCoreArcadeAssets(
              includeUi: true,
              includeGameplayNotes: false,
              includeEffects: false,
            )
            .catchError((_) => 0);
        // Idle gameplay texture prewarm (OPT-2 / iOS-R2 / AND-3) so first
        // song entry hits 0ms synchronous texture binding.
        if (hasGameplayTextureSource) {
          unawaited(triggerIdleCoreTexturePrewarm());
        }
      }

      // 8. Align input coordinator with persisted Air input mode.
      inputCoordinator.air.mode = storage.settings.airInputMode;

      // 9. Apply persisted Windows exclusive fullscreen + anti-touch-gesture
      //    protection (automatically skipped on non-Windows, headless tests,
      //    and --capture-showcase runs).
      if (enableWindowsDisplayControl &&
          storage.settings.windowsExclusiveFullscreen) {
        try {
          await windowsDisplay
              .setExclusiveFullscreen(true)
              .timeout(initStepTimeout);
        } catch (_) {}
      }

      debugPrint(
        '[ChuniMate] boot complete: isReady=true '
        'backend=${versionInfo?.engineBackend.name ?? "unknown"} '
        'mountedSongs=${_catalog.length} '
        'uiKit=${effectiveUiKitDir.isNotEmpty} '
        'audioKit=${effectiveAudioKitDir.isNotEmpty}',
      );
    } catch (e) {
      _initError = e.toString();
      debugPrint('[ChuniMate] boot error (recovering to ready): $e');
    } finally {
      _isInitializing = false;
      _isReady = true;
      _initStatusMessage = 'READY';
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  Future<void> _loadPersistedLoadout() async {
    final profile = storage.activeProfile;
    _loadout = _loadout.copyWith(
      characterId: profile.characterId,
      characterName: profile.characterName,
    );
    if (storage.inMemoryOnly) return;

    try {
      final sidecar = File(
        p.join(storage.rootDirectory.path, 'arcade_loadout.json'),
      );
      if (await sidecar.exists()) {
        final raw = await sidecar.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _loadout = ArcadeLoadoutSelection.fromJson(decoded);
          _hasPersistedLoadout = true;
        }
      }
    } catch (_) {}
  }

  /// Persists an updated [ArcadeLoadoutSelection] (character portrait,
  /// nameplate, trophy, penguin accessories, stage, frame) to a sidecar JSON
  /// inside `storage.rootDirectory` without altering `LocalStorageService`.
  Future<void> updateLoadout(ArcadeLoadoutSelection next) async {
    _loadout = next;
    _hasPersistedLoadout = true;
    if (!storage.inMemoryOnly) {
      try {
        final outPath = p.join(
          storage.rootDirectory.path,
          'arcade_loadout.json',
        );
        assertSafeWritablePath(outPath);
        final file = File(outPath);
        if (!await file.parent.exists()) {
          await file.parent.create(recursive: true);
        }
        await file.writeAsString(
          const JsonEncoder.withIndent('  ').convert(next.toJson()),
        );
      } catch (_) {}
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _hydrateAuthenticLoadoutDefaults({bool forceVibrantShowcase = false}) {
    if (_hasPersistedLoadout && !forceVibrantShowcase) return;

    int charId = _loadout.characterId;
    String charName = _loadout.characterName;
    if (a000Catalog.characters.isNotEmpty) {
      final matched = forceVibrantShowcase
          ? null
          : a000Catalog.findCharacter(activeProfile.characterId);
      if (matched != null) {
        charId = matched.id;
        charName = _resolveHumanCharacterName(matched.id, matched.name);
      } else {
        // Pick a rich character portrait (prefer a heroine/lead portrait over id=0 if available)
        final preferred = a000Catalog.characters.firstWhere(
          (c) => c.id > 0 && c.fullDdsRelPath.isNotEmpty,
          orElse: () => a000Catalog.characters.first,
        );
        charId = preferred.id;
        charName = _resolveHumanCharacterName(preferred.id, preferred.name);
      }
    }

    int plateId = _loadout.namePlateId;
    if (a000Catalog.namePlates.isNotEmpty) {
      final existing =
          forceVibrantShowcase ? null : a000Catalog.findNamePlate(plateId);
      if (existing == null) {
        // Pick an expressive colorful nameplate from the A000 catalog
        final pickIndex = a000Catalog.namePlates.length > 5 ? 5 : 0;
        plateId = a000Catalog.namePlates[pickIndex].id;
      }
    }

    int trophyId = _loadout.trophyId;
    String trophyName = _loadout.trophyName;
    int trophyRare = _loadout.trophyRareType;
    if (a000Catalog.trophies.isNotEmpty) {
      final preferredTrophy = a000Catalog.trophies.firstWhere(
        (t) => t.rareType >= 4 && t.name.trim().isNotEmpty,
        orElse: () => a000Catalog.trophies.firstWhere(
          (t) => t.rareType >= 3 && t.name.trim().isNotEmpty,
          orElse: () => a000Catalog.trophies.first,
        ),
      );
      trophyId = preferredTrophy.id;
      trophyName = preferredTrophy.name;
      trophyRare = preferredTrophy.rareType;
    }

    // IMPORTANT: In A000/stage, stage000000..stage000010 and 72 others share
    // Sega's yellow "DUMMY / CHU_UI_Stage 960 x 450 px" placeholder DDS.
    // Always prefer verified real non-DUMMY stages (stage000011 CHUNITHM VERSE,
    // stage024201, stage024901, stage026401) and filter out known DUMMY IDs.
    int stageId = _loadout.stageId;
    if (a000Catalog.stages.isNotEmpty) {
      final preferredStage = a000Catalog.findStage(11) ??
          a000Catalog.findStage(24201) ??
          a000Catalog.findStage(24901) ??
          a000Catalog.findStage(26401) ??
          a000Catalog.stages.firstWhere(
            (s) =>
                s.id > 0 &&
                s.id != 99999 &&
                !ArcadeLoadoutSelection.isKnownDummyStageId(s.id) &&
                !s.name.contains('設定なし') &&
                s.imageDdsRelPath.isNotEmpty,
            orElse: () => a000Catalog.stages.first,
          );
      stageId = preferredStage.id;
    }

    int frameId = _loadout.frameId;
    if (a000Catalog.frames.isNotEmpty) {
      final preferredFrame = a000Catalog.findFrame(4) ??
          a000Catalog.findFrame(frameId) ??
          a000Catalog.frames.first;
      frameId = preferredFrame.id;
    }

    var avatar = _loadout.avatar;
    int? pickAccessory(ArcadeAvatarCategory cat, int? current) {
      final items = a000Catalog.accessoriesByCategory(cat);
      if (items.isEmpty) return current;
      if (current != null && items.any((e) => e.id == current)) {
        return current;
      }
      return items.first.id;
    }

    avatar = ArcadeAvatarLoadout(
      wearId: pickAccessory(ArcadeAvatarCategory.wear, avatar.wearId),
      headId: pickAccessory(ArcadeAvatarCategory.head, avatar.headId),
      faceId: pickAccessory(ArcadeAvatarCategory.face, avatar.faceId),
      skinId: pickAccessory(ArcadeAvatarCategory.skin, avatar.skinId),
      itemId: pickAccessory(ArcadeAvatarCategory.item, avatar.itemId),
      frontId: pickAccessory(ArcadeAvatarCategory.front, avatar.frontId),
      backId: pickAccessory(ArcadeAvatarCategory.back, avatar.backId),
      expressionIndex: avatar.expressionIndex,
    );

    _loadout = _loadout.copyWith(
      characterId: charId,
      characterName: charName,
      namePlateId: plateId,
      trophyId: trophyId,
      trophyName: trophyName,
      trophyRareType: trophyRare,
      stageId: stageId,
      frameId: frameId,
      avatar: avatar,
      playerLevel: forceVibrantShowcase ? 42 : _loadout.playerLevel,
      classEmblem: 'CLASS ∞',
      teamTag: 'CHUNIMATE X-VERSE',
    );
  }

  /// Preloads all core UI/gameplay/result textures, scans `A000`, picks a
  /// vibrant showcase song with a real DDS jacket and enabled MASTER chart,
  /// and pre-decodes its jacket (plus neighboring carousel jackets), active
  /// character portrait (`_00.dds`, `_01.dds`, `_02.dds`), active nameplate +
  /// UserBox grid thumbnails, and active penguin accessories so every
  /// `--capture-showcase` frame renders 100% real textures on frame 1 with
  /// ZERO loading spinners or placeholders.
  Future<void> warmUpAuthenticAssetsForShowcase() async {
    if (_disposed) return;

    // 1. Scan real A000 metadata (namePlates, portraits, trophies, avatarAccessories, stages, frames).
    try {
      await a000Catalog.scanAll(parseXmlMetadata: true, maxTrophies: 240);
      final sampledTrophies = await a000Catalog.loadTrophies(
        parseXmlMetadata: true,
        maxItems: 120,
      );
      if (sampledTrophies.isNotEmpty) {
        final pick = sampledTrophies.firstWhere(
          (t) => t.rareType >= 4 && t.name.trim().isNotEmpty,
          orElse: () => sampledTrophies.firstWhere(
            (t) => t.rareType >= 3 && t.name.trim().isNotEmpty,
            orElse: () => sampledTrophies.first,
          ),
        );
        _loadout = _loadout.copyWith(
          trophyId: pick.id,
          trophyName: pick.name,
          trophyRareType: pick.rareType,
        );
      }
    } catch (_) {}

    // 2. Hydrate vibrant authentic loadout from scanned A000 entries.
    _hydrateAuthenticLoadoutDefaults(forceVibrantShowcase: true);

    // 3. Preload core UI, gameplay SVO/DDS notes, and AFB FX sheets.
    await textureAtlas.preloadCoreArcadeAssets(
      includeUi: true,
      includeGameplayNotes: true,
      includeEffects: true,
    );

    // 4. Preload auxiliary Screen 1–6 surfboard textures not in coreUiTexturePaths.
    const extraUiTextures = <String>[
      'data/surfboard/texture/CHU_UI_Common_BK_01_Mate.dds',
      'data/surfboard/texture/CHU_UI_Common_BK_02_Mate_a.dds',
      'data/surfboard/texture/CHU_UI_Advertise_00_eff_00.dds',
      'data/surfboard/texture/CHU_UI_select_00.dds',
      ArcadeHeaderPresets.teamEmblemSheet,
      ArcadeHeaderPresets.userboxFrameSheet,
      ArcadeHeaderPresets.userboxTabSheet,
      ArcadeHeaderPresets.optionBoxSheet,
      ArcadeHeaderPresets.commonButtonsSheet,
      ArcadeHeaderPresets.skillDataSheet,
      ArcadeAtlasPresets.avatarBox,
    ];
    await Future.wait<void>(
      extraUiTextures.map((path) => textureAtlas.loadTexture(path).then((_) {})),
    );

    // 5. Verify & pre-decode active character portrait (_00, _01, _02) + UserBox grid thumbnails.
    ArcadeCharacterPortraitEntry? verifiedChar;
    final candidateChars = <ArcadeCharacterPortraitEntry>[
      if (a000Catalog.findCharacter(_loadout.characterId) != null)
        a000Catalog.findCharacter(_loadout.characterId)!,
      ...a000Catalog.characters.take(16),
    ];
    for (final c in candidateChars) {
      final img = await textureAtlas.loadTexture(c.fullDdsRelPath);
      if (img != null && img.width >= 64) {
        verifiedChar = c;
        break;
      }
    }
    if (verifiedChar != null) {
      _loadout = _loadout.copyWith(
        characterId: verifiedChar.id,
        characterName: _resolveHumanCharacterName(
          verifiedChar.id,
          verifiedChar.name,
        ),
      );
      await Future.wait<void>(<Future<void>>[
        textureAtlas.loadTexture(verifiedChar.fullDdsRelPath).then((_) {}),
        if (verifiedChar.bustDdsRelPath != null)
          textureAtlas.loadTexture(verifiedChar.bustDdsRelPath!).then((_) {}),
        if (verifiedChar.iconDdsRelPath != null)
          textureAtlas.loadTexture(verifiedChar.iconDdsRelPath!).then((_) {}),
      ]);
    }
    // Pre-decode first 12 character icons for UserBox grid
    for (final c in a000Catalog.characters.take(12)) {
      final path = c.iconDdsRelPath ?? c.bustDdsRelPath ?? c.fullDdsRelPath;
      await textureAtlas.loadTexture(path);
    }

    // 6. Verify & pre-decode active nameplate + first 16 nameplates for UserBox grid.
    ArcadeNamePlateEntry? verifiedPlate;
    final candidatePlates = <ArcadeNamePlateEntry>[
      if (a000Catalog.findNamePlate(_loadout.namePlateId) != null)
        a000Catalog.findNamePlate(_loadout.namePlateId)!,
      ...a000Catalog.namePlates.take(16),
    ];
    for (final plate in candidatePlates) {
      final img = await textureAtlas.loadTexture(plate.ddsRelPath);
      if (img != null && img.width >= 64) {
        verifiedPlate ??= plate;
      }
    }
    if (verifiedPlate != null) {
      _loadout = _loadout.copyWith(namePlateId: verifiedPlate.id);
    }

    // 7. Pre-decode active penguin avatar accessories + active stage & frame.
    final avatarPaths = <String>[];
    for (final cat in const <ArcadeAvatarCategory>[
      ArcadeAvatarCategory.wear,
      ArcadeAvatarCategory.head,
      ArcadeAvatarCategory.face,
      ArcadeAvatarCategory.skin,
      ArcadeAvatarCategory.item,
      ArcadeAvatarCategory.front,
      ArcadeAvatarCategory.back,
    ]) {
      final id = _loadout.avatar.idForCategory(cat);
      if (id == null) continue;
      for (final item in a000Catalog.accessoriesByCategory(cat)) {
        if (item.id == id) {
          if (item.textureDdsRelPath.isNotEmpty) {
            avatarPaths.add(item.textureDdsRelPath);
          }
          if (item.iconDdsRelPath.isNotEmpty) {
            avatarPaths.add(item.iconDdsRelPath);
          }
          break;
        }
      }
    }
    final activeStage = activeStageEntry;
    final activeFrame = activeFrameEntry;
    await Future.wait<void>(<Future<void>>[
      ...avatarPaths.map((p) => textureAtlas.loadTexture(p).then((_) {})),
      if (activeStage != null && activeStage.imageDdsRelPath.isNotEmpty)
        textureAtlas.loadTexture(activeStage.imageDdsRelPath).then((_) {}),
      if (activeFrame != null && activeFrame.imageDdsRelPath.isNotEmpty)
        textureAtlas.loadTexture(activeFrame.imageDdsRelPath).then((_) {}),
    ]);

    // 8. Pick a vibrant showcase song with a real decoded DDS jacket and rich MASTER chart.
    await _selectAndWarmShowcaseSong();

    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> _selectAndWarmShowcaseSong() async {
    if (_catalog.isEmpty) return;

    // Build prioritized candidates: MASTER enabled with constant 13.5..15.2 & non-empty jacket.
    final candidates = <SongEntry>[];
    for (final song in _catalog) {
      final master = song.fumenFor(3);
      if (master != null &&
          master.enabled &&
          song.jacketRelPath.isNotEmpty &&
          master.constant >= 13.5 &&
          master.constant <= 15.2) {
        candidates.add(song);
      }
    }
    // Prefer a mid-catalog or high-ID vibrant track (e.g., iconic X-VERSE/NEW/PARADISE era)
    // while still checking early tracks if needed.
    final orderedCandidates = <SongEntry>[
      if (candidates.length > 24) ...candidates.sublist(candidates.length ~/ 3),
      ...candidates,
      ..._catalog,
    ];

    SongEntry? picked;
    int pickedDiff = 3;
    final triedIds = <int>{};
    for (final song in orderedCandidates) {
      if (!triedIds.add(song.musicId)) continue;
      if (triedIds.length > 60 && picked != null) break;

      final diffIdx = (song.fumenFor(3)?.enabled == true)
          ? 3
          : _firstEnabledDiffIdx(song);
      if (song.jacketRelPath.isEmpty) continue;

      final jacketImg = await jacketCache.request(song.jacketRelPath);
      if (jacketImg == null) continue;

      // Also warm ArcadeTextureAtlas for ResultScreen jacket display
      await textureAtlas.loadTexture(song.jacketRelPath);

      try {
        final chart = await bridge.loadChart(song.musicId, diffIdx);
        if (chart.notes.length >= 120 || triedIds.length > 25) {
          picked = song;
          pickedDiff = diffIdx;
          break;
        }
      } catch (_) {
        continue;
      }
    }

    picked ??= _catalog.first;
    _showcaseSong = picked;
    _showcaseDiffIdx = pickedDiff;

    // Pre-decode neighboring songs' jackets around the picked song so all
    // visible flanking cards in the 3D coverflow carousel are crisp on frame 1!
    final centerIdx = _catalog.indexWhere((s) => s.musicId == picked!.musicId);
    if (centerIdx >= 0) {
      final start = (centerIdx - 5).clamp(0, _catalog.length - 1);
      final end = (centerIdx + 5).clamp(0, _catalog.length - 1);
      for (int i = start; i <= end; i++) {
        final neighbor = _catalog[i];
        if (neighbor.jacketRelPath.isNotEmpty) {
          await jacketCache.request(neighbor.jacketRelPath);
        }
      }
    }
  }

  int _firstEnabledDiffIdx(SongEntry song) {
    for (final d in const [3, 2, 1, 0, 4, 5]) {
      if (song.fumenFor(d)?.enabled == true) return d;
    }
    return 3;
  }

  /// Synchronizes streaming ZIP64 [ChupackZipReader] handles with all
  /// currently mounted `.chupack` archives so `ArcadeTextureAtlas` and
  /// `ArcadeA000Catalog` read portraits, nameplates, and surfboard textures
  /// zero-copy on demand without extracting gigabytes to flash.
  Future<void> _syncMountedArchiveReaders() async {
    final desiredPaths = packManager.activeMountedChupackPaths;
    final desiredKeys = desiredPaths
        .map((e) => p.normalize(e).toLowerCase())
        .toSet();

    final existingByKey = <String, ChupackZipReader>{};
    for (final reader in _mountedArchiveReaders) {
      final key = p.normalize(reader.archivePath).toLowerCase();
      if (desiredKeys.contains(key) && !reader.isClosed) {
        existingByKey[key] = reader;
      } else {
        await reader.close();
      }
    }

    final nextReaders = <ChupackZipReader>[];
    for (final path in desiredPaths) {
      final key = p.normalize(path).toLowerCase();
      final reused = existingByKey[key];
      if (reused != null) {
        nextReaders.add(reused);
        continue;
      }
      try {
        nextReaders.add(await ChupackZipReader.open(path));
      } catch (_) {}
    }

    _mountedArchiveReaders
      ..clear()
      ..addAll(nextReaders);
  }

  /// Zero-copy VFS byte reader callback wired into [ArcadeTextureAtlas] to
  /// stream DDS/SVO/AFB bytes on demand from mounted `.chupack` archives
  /// (highest-priority archive first).
  Future<Uint8List?> _readFromMountedArchives(String relPath) async {
    for (int i = _mountedArchiveReaders.length - 1; i >= 0; i--) {
      final reader = _mountedArchiveReaders[i];
      if (reader.isClosed) continue;
      final bytes = await reader.readEntryBytes(relPath);
      if (bytes != null) return bytes;
    }
    return null;
  }

  /// Queries the latest song catalog from the mounted VFS and optionally
  /// clears decoded texture caches after a VFS pack upgrade.
  Future<void> reloadCatalog({bool clearCaches = true}) async {
    if (clearCaches) {
      jacketCache.clear();
      DdsArtworkCache.instance.clear();
    }
    try {
      final songs = await bridge.queryCatalog(includeLocked: true);
      _catalog = songs;
    } catch (_) {
      _catalog = const [];
    }
    if (clearCaches) {
      await _syncMountedArchiveReaders();
      try {
        await packManager.refreshMountedPackMetadata();
      } catch (_) {}
      await _cleanupStaleBgmCacheIfFingerprintChanged();
      if (_mountedArchiveReaders.isNotEmpty) {
        textureAtlas.configure(
          vfsByteReader: _readFromMountedArchives,
          clearCache: false,
        );
        a000Catalog.configure(
          archiveReaders: _mountedArchiveReaders,
          clearCache: false,
        );
      }
      if (!_disposed &&
          (_mountedArchiveReaders.any(_archiveHasGameplayTextures) ||
              (autoDetectMateFiles &&
                  (_resolveEffectiveMateRoot() != null ||
                      _resolvePackAssetRoot() != null)))) {
        unawaited(triggerIdleCoreTexturePrewarm());
      }
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  bool _archiveHasGameplayTextures(ChupackZipReader reader) {
    if (reader.isClosed) return false;
    for (final relPath in reader.entryPaths) {
      final lower = relPath.toLowerCase();
      if (lower.endsWith('.svo') ||
          lower.endsWith('.afb') ||
          lower.startsWith('dds/') ||
          lower.startsWith('data/dds/')) {
        return true;
      }
    }
    return false;
  }

  bool _dirHasGameplayTextures(String dirPath) {
    try {
      return Directory(p.join(dirPath, 'svo')).existsSync() ||
          Directory(p.join(dirPath, 'data', 'svo')).existsSync() ||
          Directory(p.join(dirPath, 'acroarts')).existsSync() ||
          Directory(p.join(dirPath, 'data', 'acroarts')).existsSync() ||
          Directory(p.join(dirPath, 'dds')).existsSync() ||
          Directory(p.join(dirPath, 'data', 'dds')).existsSync();
    } catch (_) {
      return false;
    }
  }

  /// Triggers non-blocking idle prewarm of core gameplay `.svo`/`.afb`/`.dds`
  /// textures into [textureAtlas] via [NoteTextureAtlas.prewarmCoreArcadeAssets]
  /// so first gameplay entry hits the 0ms synchronous cache binding fast path.
  Future<void> triggerIdleCoreTexturePrewarm() async {
    if (_disposed) return;
    final activeStage = activeStageEntry;
    final activeFrame = activeFrameEntry;
    try {
      await NoteTextureAtlas.prewarmCoreArcadeAssets(
        arcadeAtlas: textureAtlas,
        bridge: bridge,
        stageBackgroundPath: activeStage?.imageDdsRelPath,
        stageNotesFieldAfbPath: activeStage?.notesFieldAfbRelPath,
        stageBaseAfbPath: activeStage?.baseAfbRelPath,
        stageLineColor: activeStage?.notesFieldLineColor,
        framePath: activeFrame?.imageDdsRelPath,
      );
    } catch (_) {}
  }

  /// Persists updated gameplay settings and propagates them to live subsystems.
  Future<void> updateSettings(GameplaySettings next) async {
    final prevFullscreen = storage.settings.windowsExclusiveFullscreen;
    // Apply live audio volumes & offset synchronously before async disk flush
    // so UserBox/Pause Menu preview chimes immediately reflect the new volume.
    audioEngine.applySettings(next);
    inputCoordinator.air.mode = next.airInputMode;
    if (translation.languageCode != next.languageCode) {
      translation.languageCode = next.languageCode;
    }
    await storage.updateSettings(next);
    if (enableWindowsDisplayControl &&
        (prevFullscreen != next.windowsExclusiveFullscreen ||
            windowsDisplay.isExclusiveFullscreen !=
                next.windowsExclusiveFullscreen)) {
      await windowsDisplay.setExclusiveFullscreen(
        next.windowsExclusiveFullscreen,
      );
    }
  }

  /// Toggles Windows exclusive fullscreen + anti-touch-gesture protection and
  /// persists the updated [GameplaySettings].
  Future<bool> toggleWindowsExclusiveFullscreen() async {
    final nextEnabled = !storage.settings.windowsExclusiveFullscreen;
    await updateSettings(
      storage.settings.copyWith(windowsExclusiveFullscreen: nextEnabled),
    );
    return nextEnabled;
  }

  /// Returns open-audio extensions supported natively by the current platform's
  /// `MediaPlayer` / `AVPlayer` backend without requiring WAV transcoding.
  ///
  /// - Android (`MediaPlayer` + `c2.android.vorbis.decoder`) natively plays
  ///   `.ogg`, `.flac`, `.mp3`, and `.wav` directly with 0 ms transcode cost.
  /// - Windows Media Foundation lacks built-in `.ogg` Vorbis support, so `.ogg`
  ///   continues through Rust WAV transcoding on Windows.
  static List<String> directPlayableBgmExtensions({
    bool? isAndroidOverride,
    bool? isWindowsOverride,
  }) {
    final isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    final isWindows = isWindowsOverride ?? (!kIsWeb && Platform.isWindows);
    if (isAndroid) {
      return const <String>['ogg', 'flac', 'mp3', 'wav'];
    }
    if (isWindows) {
      return const <String>['wav', 'mp3', 'flac'];
    }
    return const <String>['wav', 'mp3', 'm4a', 'flac'];
  }

  Directory? _bgmCacheDirectory() {
    if (storage.inMemoryOnly || !storage.isInitialized) return null;
    try {
      return Directory(p.join(storage.rootDirectory.path, 'bgm_cache'));
    } catch (_) {
      return null;
    }
  }

  void _recordBgmCacheTouch(String filePath) {
    final norm = p.normalize(filePath).toLowerCase();
    _bgmCacheTouchSeq[norm] = ++_bgmTouchCounter;
    try {
      final file = File(filePath);
      if (file.existsSync()) {
        file.setLastModifiedSync(DateTime.now());
      }
    } catch (_) {}
  }

  Future<void> _writeFileAtomically(String outPath, Uint8List bytes) async {
    assertSafeWritablePath(outPath);
    final outFile = File(outPath);
    if (!outFile.parent.existsSync()) {
      await outFile.parent.create(recursive: true);
    }
    final tmpPath = '$outPath.${DateTime.now().microsecondsSinceEpoch}.tmp';
    assertSafeWritablePath(tmpPath);
    final tmpFile = File(tmpPath);
    try {
      await tmpFile.writeAsBytes(bytes, flush: true);
      try {
        await tmpFile.rename(outPath);
      } catch (_) {
        if (await outFile.exists()) {
          await outFile.delete();
        }
        await tmpFile.rename(outPath);
      }
    } catch (_) {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
      rethrow;
    }
  }

  /// Removes stale `bgm_cache/` files (and outdated `preview_cache/` fingerprint
  /// subdirectories) whose VFS fingerprint does not match the active mount stack.
  Future<int> cleanupStaleBgmCacheFiles({String? activeFingerprint}) async {
    final fp = activeFingerprint ?? vfsFingerprint;
    int removed = 0;

    final cacheDir = _bgmCacheDirectory();
    if (cacheDir != null && cacheDir.existsSync()) {
      final validWavSuffix = '_$fp.wav';
      final validOggSuffix = '_$fp.ogg';
      try {
        await for (final entity in cacheDir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path).toLowerCase();
          if (!name.startsWith('cue_')) continue;
          final isAudioOrTmp = name.endsWith('.wav') ||
              name.endsWith('.ogg') ||
              name.endsWith('.tmp');
          if (!isAudioOrTmp) continue;
          if (name.endsWith(validWavSuffix) || name.endsWith(validOggSuffix)) {
            continue;
          }
          try {
            await entity.delete();
            _bgmCacheTouchSeq.remove(p.normalize(entity.path).toLowerCase());
            removed++;
          } catch (_) {}
        }
      } catch (_) {}
    }

    if (!storage.inMemoryOnly && storage.isInitialized) {
      try {
        final previewRoot =
            Directory(p.join(storage.rootDirectory.path, 'preview_cache'));
        if (previewRoot.existsSync()) {
          await for (final entity in previewRoot.list(followLinks: false)) {
            final base = p.basename(entity.path);
            if (entity is Directory && base != fp) {
              try {
                await entity.delete(recursive: true);
                removed++;
              } catch (_) {}
            } else if (entity is File &&
                base.toLowerCase().startsWith('preview_cue_')) {
              try {
                await entity.delete();
                removed++;
              } catch (_) {}
            }
          }
        }
      } catch (_) {}
    }

    _lastCleanedBgmFingerprint = fp;
    if (_lastPrewarmedFingerprint != fp) {
      _lastPrewarmedCueId = null;
      _lastPrewarmedFingerprint = null;
    }
    return removed;
  }

  Future<void> _cleanupStaleBgmCacheIfFingerprintChanged() async {
    final fp = vfsFingerprint;
    if (_lastCleanedBgmFingerprint == fp) return;
    await cleanupStaleBgmCacheFiles(activeFingerprint: fp);
  }

  /// Enforces an LRU file-count and total-byte cap on `bgm_cache/` (iOS-R2:
  /// default latest 18 files / ~600 MiB) so mobile sandboxes never bloat.
  Future<int> enforceBgmCacheLruCap({
    int? maxFiles,
    int? maxBytes,
  }) async {
    final cacheDir = _bgmCacheDirectory();
    if (cacheDir == null || !cacheDir.existsSync()) return 0;

    final fileLimit = (maxFiles ?? bgmCacheMaxFiles).clamp(1, 10000);
    final byteLimit = (maxBytes ?? bgmCacheMaxBytes).clamp(1, 1 << 60);

    final entries = <({
      File file,
      String normKey,
      int size,
      DateTime modified,
      int touchSeq,
    })>[];
    try {
      await for (final entity in cacheDir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path).toLowerCase();
        if (!name.startsWith('cue_')) continue;
        if (!name.endsWith('.wav') && !name.endsWith('.ogg')) continue;
        try {
          final stat = await entity.stat();
          final normKey = p.normalize(entity.path).toLowerCase();
          entries.add((
            file: entity,
            normKey: normKey,
            size: stat.size,
            modified: stat.modified,
            touchSeq: _bgmCacheTouchSeq[normKey] ?? 0,
          ));
        } catch (_) {}
      }
    } catch (_) {
      return 0;
    }

    if (entries.isEmpty) return 0;

    entries.sort((a, b) {
      final diffMs = b.modified.difference(a.modified).inMilliseconds;
      if (diffMs.abs() >= 1000) {
        return diffMs.compareTo(0);
      }
      final seqCmp = b.touchSeq.compareTo(a.touchSeq);
      if (seqCmp != 0) return seqCmp;
      final mtimeCmp = b.modified.compareTo(a.modified);
      if (mtimeCmp != 0) return mtimeCmp;
      return b.normKey.compareTo(a.normKey);
    });

    int keptCount = 0;
    int keptBytes = 0;
    int evicted = 0;
    for (final entry in entries) {
      final mustKeepNewest = keptCount == 0;
      final withinCount = keptCount < fileLimit;
      final withinBytes = keptBytes + entry.size <= byteLimit;
      if (mustKeepNewest || (withinCount && withinBytes)) {
        keptCount++;
        keptBytes += entry.size;
        continue;
      }
      try {
        await entry.file.delete();
        _bgmCacheTouchSeq.remove(entry.normKey);
        evicted++;
      } catch (_) {}
    }
    return evicted;
  }

  Future<Uint8List?> _readCueAudioFromMountedArchives(
    int cueId,
    String ext,
  ) async {
    final cueDirName = 'cueFile${cueId.toString().padLeft(6, '0')}';
    final musicName = 'music${cueId.toString().padLeft(4, '0')}';
    final cleanExt = ext.toLowerCase();

    final primary = await _readFromMountedArchives(
      'cueFile/$cueDirName/$musicName.$cleanExt',
    );
    if (primary != null && primary.length > 44) return primary;

    final a000Rel = await _readFromMountedArchives(
      'data/A000/cueFile/$cueDirName/$musicName.$cleanExt',
    );
    if (a000Rel != null && a000Rel.length > 44) return a000Rel;

    final folderToken = 'cuefile/${cueDirName.toLowerCase()}/';
    final extSuffix = '.$cleanExt';
    final previewSuffix = '_preview.$cleanExt';
    for (int i = _mountedArchiveReaders.length - 1; i >= 0; i--) {
      final reader = _mountedArchiveReaders[i];
      if (reader.isClosed) continue;
      for (final relPath in reader.entryPaths) {
        final lower = relPath.toLowerCase();
        if ((lower.startsWith(folderToken) ||
                lower.startsWith('data/a000/$folderToken')) &&
            lower.endsWith(extSuffix) &&
            !lower.endsWith(previewSuffix)) {
          final bytes = await reader.readEntryBytes(relPath);
          if (bytes != null && bytes.length > 44) {
            return bytes;
          }
        }
      }
    }
    return null;
  }

  /// Resolves an open-audio song file (`cueFile/cueFileXXXXXX/musicXXXX.<ext>`)
  /// from mounted `.chupack` archives (streaming directly into
  /// `bgm_cache/cue_<cueId>_<vfsFingerprint>.<ext>` on Android to bypass ~35MB
  /// Rust WAV transcoding) or from mounted physical directories.
  Future<String?> resolveDirectOpenAudioForSong(
    SongEntry song, {
    List<String>? allowedExtensions,
  }) async {
    if (song.cueId < 0) return null;
    final exts = allowedExtensions ??
        directPlayableBgmExtensions(
          isAndroidOverride: _isAndroidRuntime,
          isWindowsOverride: _isWindowsRuntime,
        );
    if (exts.isEmpty) return null;

    final cueDirName = 'cueFile${song.cueId.toString().padLeft(6, '0')}';
    final musicName = 'music${song.cueId.toString().padLeft(4, '0')}';

    // Ensure zero-copy archive readers are open if archives are mounted.
    if (_mountedArchiveReaders.isEmpty &&
        packManager.activeMountedChupackPaths.isNotEmpty) {
      await _syncMountedArchiveReaders();
    }

    // 1. Android / direct-open zero-copy `.chupack` archive fast path:
    //    stream the ~3 MB `.ogg` directly to fingerprinted `bgm_cache/` via
    //    `_readFromMountedArchives` (highest-priority archive first).
    if (_mountedArchiveReaders.isNotEmpty &&
        !storage.inMemoryOnly &&
        storage.isInitialized) {
      await _cleanupStaleBgmCacheIfFingerprintChanged();
      final fp = vfsFingerprint;
      final cacheDir = _bgmCacheDirectory();
      if (cacheDir != null) {
        // Fast hit: already extracted for this exact VFS mount fingerprint.
        for (final ext in exts) {
          final cachedPath = p.join(
            cacheDir.path,
            bgmCacheFileName(song.cueId, fp, extension: ext),
          );
          final cachedFile = File(cachedPath);
          try {
            if (await cachedFile.exists() && await cachedFile.length() > 44) {
              _recordBgmCacheTouch(cachedPath);
              return cachedPath;
            }
          } catch (_) {}
        }

        // Stream directly from mounted archives (Delta overrides Base).
        for (final ext in exts) {
          try {
            final bytes = await _readCueAudioFromMountedArchives(
              song.cueId,
              ext,
            );
            if (bytes != null && bytes.length > 44) {
              final outPath = p.join(
                cacheDir.path,
                bgmCacheFileName(song.cueId, fp, extension: ext),
              );
              await _writeFileAtomically(outPath, bytes);
              _recordBgmCacheTouch(outPath);
              await enforceBgmCacheLruCap();
              return outPath;
            }
          } catch (_) {}
        }
      }
    }

    // 2. Physical directory fallback (highest-priority mounted layers first).
    final roots = <String>[];
    void addRoot(String? raw) {
      if (raw == null) return;
      final t = raw.trim();
      if (t.isEmpty ||
          t.startsWith('builtin://') ||
          t.toLowerCase().endsWith('.chupack')) {
        return;
      }
      if (!roots.contains(t)) roots.add(t);
    }

    final layers = versionInfo?.layers ?? const <VfsLayerInfo>[];
    for (int i = layers.length - 1; i >= 0; i--) {
      addRoot(layers[i].path);
    }
    if (!storage.inMemoryOnly) {
      addRoot(storage.vfsMountConfig.packDir);
      for (final extra in storage.vfsMountConfig.extraLayers) {
        addRoot(extra);
      }
      try {
        addRoot(storage.defaultPacksDirectoryPath);
      } catch (_) {}
    }

    for (final root in roots) {
      final cueDir = p.join(root, 'cueFile', cueDirName);
      for (final ext in exts) {
        final cand = File(p.join(cueDir, '$musicName.$ext'));
        try {
          if (await cand.exists() && await cand.length() > 44) {
            return cand.path;
          }
        } catch (_) {}
      }
    }
    return null;
  }

  /// Schedules a debounced (default 250 ms) background BGM cache prewarm when
  /// song selection/preview settles (iOS-R2), avoiding a sudden WAV transcode
  /// or archive write stall on the Play button tap.
  ///
  /// Rapid browsing cancels any prior pending timer so only the settled song is
  /// prepared. Deduplicates cleanly with [prepareBgmWavForSong].
  void scheduleBgmPrewarmForSong(
    SongEntry song, {
    Duration debounce = defaultBgmPrewarmDebounce,
    bool mobileOnly = false,
  }) {
    if (_disposed || song.cueId < 0 || storage.inMemoryOnly) return;
    if (mobileOnly && !_isMobileRuntime) return;

    _bgmPrewarmTimer?.cancel();
    _bgmPrewarmTimer = null;
    final gen = ++_bgmPrewarmGeneration;

    Future<void> runPrewarm() async {
      if (_disposed || gen != _bgmPrewarmGeneration) return;
      final fp = vfsFingerprint;
      if (_lastPrewarmedCueId == song.cueId &&
          _lastPrewarmedFingerprint == fp) {
        return;
      }
      final preparedPath = await prepareBgmWavForSong(song);
      if (_disposed || gen != _bgmPrewarmGeneration) return;
      if (preparedPath != null && preparedPath.isNotEmpty) {
        _lastPrewarmedCueId = song.cueId;
        _lastPrewarmedFingerprint = fp;
        if (!(_isIosRuntime && preparedPath.toLowerCase().endsWith('.ogg'))) {
          audioEngine.registerSongPreviewPath(song.musicId, preparedPath);
        }
      }
    }

    if (debounce <= Duration.zero) {
      unawaited(runPrewarm());
      return;
    }

    _bgmPrewarmTimer = Timer(debounce, () {
      _bgmPrewarmTimer = null;
      unawaited(runPrewarm());
    });
  }

  /// Cancels any pending debounced BGM prewarm timer.
  void cancelPendingBgmPrewarm() {
    _bgmPrewarmTimer?.cancel();
    _bgmPrewarmTimer = null;
    _bgmPrewarmGeneration++;
  }

  /// Resolves, streams, or transcodes a song's cue audio inside the app-writable
  /// `bgm_cache/` directory isolated by [vfsFingerprint] (never touching
  /// read-only game directories).
  ///
  /// - Android: streams ~3 MB `.ogg` directly from mounted `.chupack` archives
  ///   (or physical pack dirs) into `bgm_cache/cue_<cueId>_<fp>.ogg`, skipping
  ///   ~35 MB Rust WAV decoding.
  /// - iOS / Windows: caches transcoded WAVs at `bgm_cache/cue_<cueId>_<fp>.wav`
  ///   with automatic LRU eviction ([enforceBgmCacheLruCap]).
  Future<String?> prepareBgmWavForSong(SongEntry song) {
    if (song.cueId < 0) return Future<String?>.value(null);
    final fp = vfsFingerprint;
    final inFlightKey = '${song.cueId}_$fp';
    final existing = _inFlightBgmPrepares[inFlightKey];
    if (existing != null) return existing;

    final future = _prepareBgmForSongInternal(song, fp).whenComplete(() {
      _inFlightBgmPrepares.remove(inFlightKey);
    });
    _inFlightBgmPrepares[inFlightKey] = future;
    return future;
  }

  Future<String?> _prepareBgmForSongInternal(SongEntry song, String fp) async {
    try {
      await _cleanupStaleBgmCacheIfFingerprintChanged();
      final directPath = await resolveDirectOpenAudioForSong(song);
      if (directPath != null && directPath.isNotEmpty) {
        return directPath;
      }
      if (storage.inMemoryOnly) return null;
      final cacheDir = _bgmCacheDirectory();
      if (cacheDir == null) return null;
      if (!cacheDir.existsSync()) {
        await cacheDir.create(recursive: true);
      }
      final outPath = p.join(
        cacheDir.path,
        bgmCacheFileName(song.cueId, fp, extension: 'wav'),
      );
      assertSafeWritablePath(outPath);
      final outFile = File(outPath);
      if (outFile.existsSync() && outFile.lengthSync() > 44) {
        _recordBgmCacheTouch(outPath);
        return outPath;
      }

      // Reuse a full-track WAV already decoded during Song Select preview dwell
      // for the exact same VFS fingerprint, avoiding a duplicate 35 MB transcode.
      final previewDir = writablePreviewCacheDir;
      if (previewDir != null) {
        final previewWav = File(
          p.join(previewDir, 'preview_cue_${song.cueId}.wav'),
        );
        try {
          if (await previewWav.exists() && await previewWav.length() > 512 * 1024) {
            final bytes = await previewWav.readAsBytes();
            await _writeFileAtomically(outPath, bytes);
            _recordBgmCacheTouch(outPath);
            await enforceBgmCacheLruCap();
            return outPath;
          }
        } catch (_) {}
      }

      final transcoded = await bridge.transcodeAudioToWav(song.cueId, outPath);
      if (transcoded != null && transcoded.isNotEmpty) {
        _recordBgmCacheTouch(transcoded);
        await enforceBgmCacheLruCap();
      }
      return transcoded;
    } catch (_) {
      return null;
    }
  }

  /// Persists a finished play result locally and syncs/queues according to the
  /// active online/offline network mode.
  Future<PlayResult> submitPlayResult(
    PlayResult result, {
    SongEntry? song,
  }) async {
    final isNewVersion = _isNewVersionSong(song);
    return networkManager.submitPlayResult(
      result,
      isNewVersion: isNewVersion,
    );
  }

  bool _isNewVersionSong(SongEntry? song) {
    if (song == null) return false;
    final tag = song.versionTag.toLowerCase();
    return tag.contains('2_50') ||
        tag.contains('2.50') ||
        tag.contains('verse') ||
        tag.contains('new');
  }

  /// Builds representative Best30 sample records for QA result screen showcase.
  List<RatingRecord> buildQaDemoBest30({SongEntry? song}) {
    final target = song ?? showcaseSong;
    final nowIso = DateTime.now().toIso8601String();
    return [
      RatingRecord(
        musicId: target?.musicId ?? 2048,
        diffIdx: 3,
        songTitle: target?.translatedTitle ??
            target?.title ??
            'Luminaria Overdrive',
        constant: target?.fumenFor(3)?.constant ?? 14.8,
        bestScore: 1009420,
        rating: ChuniRatingMath.singleSongRating(
          target?.fumenFor(3)?.constant ?? 14.8,
          1009420,
        ),
        rank: 'SSS+',
        isFullCombo: true,
        isAllJustice: true,
        updatedAtIso: nowIso,
      ),
      RatingRecord(
        musicId: 1002,
        diffIdx: 3,
        songTitle: 'End Time',
        constant: 14.9,
        bestScore: 1008350,
        rating: ChuniRatingMath.singleSongRating(14.9, 1008350),
        rank: 'SSS',
        isFullCombo: true,
        updatedAtIso: nowIso,
      ),
      RatingRecord(
        musicId: 1003,
        diffIdx: 3,
        songTitle: 'TiamaT:F minor',
        constant: 15.1,
        bestScore: 1007680,
        rating: ChuniRatingMath.singleSongRating(15.1, 1007680),
        rank: 'SSS',
        isFullCombo: false,
        updatedAtIso: nowIso,
      ),
    ];
  }

  /// Builds representative New20 sample records for QA result screen showcase.
  List<RatingRecord> buildQaDemoNew20() {
    final nowIso = DateTime.now().toIso8601String();
    return [
      RatingRecord(
        musicId: 3001,
        diffIdx: 4,
        songTitle: 'Verse Horizon',
        constant: 15.0,
        bestScore: 1009120,
        rating: ChuniRatingMath.singleSongRating(15.0, 1009120),
        rank: 'SSS+',
        isNewVersion: true,
        isFullCombo: true,
        isAllJustice: true,
        updatedAtIso: nowIso,
      ),
      RatingRecord(
        musicId: 3002,
        diffIdx: 3,
        songTitle: 'Cybernetic Pulse v2.50',
        constant: 14.5,
        bestScore: 1008100,
        rating: ChuniRatingMath.singleSongRating(14.5, 1008100),
        rank: 'SSS',
        isNewVersion: true,
        isFullCombo: true,
        updatedAtIso: nowIso,
      ),
    ];
  }

  /// Resolves a human-readable character name from read-only `A000/chara/`
  /// (`Chara.xml`) when `ddsImage` metadata only carries a raw technical tag
  /// like `chara0001_00`.
  String _resolveHumanCharacterName(int charaId, String fallbackName) {
    final trimmed = fallbackName.trim();
    final looksTechnical = trimmed.isEmpty ||
        RegExp(r'^(chara|ddsImage)\d+', caseSensitive: false).hasMatch(trimmed);
    if (!looksTechnical) return trimmed;

    final mateRoot = _resolveEffectiveMateRoot();
    final packRoot = _resolvePackAssetRoot();
    final padded = charaId.toString().padLeft(6, '0');
    final candidates = <String>[
      if (mateRoot != null && mateRoot.isNotEmpty)
        p.join(mateRoot, 'data', 'A000', 'chara', 'chara$padded', 'Chara.xml'),
      if (packRoot != null && packRoot.isNotEmpty)
        p.join(packRoot, 'chara', 'chara$padded', 'Chara.xml'),
    ];
    for (final xmlPath in candidates) {
      final xmlFile = File(xmlPath);
      if (xmlFile.existsSync()) {
        try {
          final xml = xmlFile.readAsStringSync();
          final m = RegExp(
            r'<name>\s*<id>\d+</id>\s*<str>([^<]+)</str>',
            dotAll: true,
          ).firstMatch(xml);
          final parsed = m?.group(1)?.trim();
          if (parsed != null && parsed.isNotEmpty) {
            return parsed;
          }
        } catch (_) {}
      }
    }
    return trimmed.isEmpty ? 'CHUNI PENGUIN' : trimmed;
  }

  /// Builds a representative arcade [PlayResult] for QA / visual inspection.
  ///
  /// Uses a mathematically consistent 1,480-note timing distribution matching
  /// `justiceCritical: 1432`, `justice: 48`, `fastCount: 16`, `lateCount: 32`
  /// so the 7-column Fast/Late bias graph and summary badges align 100%.
  PlayResult buildQaDemoResult({SongEntry? song, int diffIdx = 3}) {
    final target = song ?? showcaseSong;
    final constant = target?.fumenFor(diffIdx)?.constant ?? 14.8;
    const score = 1009420;

    // 16 FAST Justice (-44..-36ms), 32 LATE Justice (+36..+46ms),
    // 1432 Center JC (-12..+12ms, slight +2.4ms mean skew).
    final deltas = <double>[
      for (int i = 0; i < 16; i++) -36.0 - (i % 9) * 1.1,
      for (int i = 0; i < 32; i++) 36.0 + (i % 10) * 1.2,
      for (int i = 0; i < 1432; i++) ((i % 25) - 12) * 0.95 + 1.8,
    ];

    return PlayResult(
      musicId: target?.musicId ?? 2048,
      diffIdx: diffIdx,
      songTitle: target?.translatedTitle ?? target?.title ?? 'Luminaria Overdrive',
      constant: constant > 0 ? constant : 14.8,
      score: score,
      rank: ChuniRatingMath.rankForScore(score),
      singleRating: ChuniRatingMath.singleSongRating(
        constant > 0 ? constant : 14.8,
        score,
      ),
      maxCombo: 1480,
      totalNotes: 1480,
      justiceCritical: 1432,
      justice: 48,
      attack: 0,
      miss: 0,
      fastCount: 16,
      lateCount: 32,
      isFullCombo: true,
      isAllJustice: true,
      deltaHistoryMs: deltas,
      playedAtIso: DateTime.now().toIso8601String(),
      syncedOnline: networkManager.isOnlineMode,
      practiceMode: false,
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _bgmPrewarmTimer?.cancel();
    _bgmPrewarmTimer = null;
    _inFlightBgmPrepares.clear();
    storage.removeListener(_forwardNotify);
    translation.removeListener(_forwardNotify);
    networkManager.removeListener(_forwardNotify);
    packManager.removeListener(_forwardNotify);
    windowsDisplay.removeListener(_forwardNotify);
    if (_ownsWindowsDisplay) {
      windowsDisplay.dispose();
    }
    wirelessServer.dispose();
    inputCoordinator.dispose();
    jacketCache.dispose();
    if (_ownsTextureAtlas) {
      textureAtlas.dispose();
    }
    for (final reader in _mountedArchiveReaders) {
      unawaited(reader.close());
    }
    _mountedArchiveReaders.clear();
    packManager.dispose();
    networkManager.dispose();
    audioEngine.dispose();
    bridge.dispose();
    translation.dispose();
    storage.dispose();
    super.dispose();
  }
}
