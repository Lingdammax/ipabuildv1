import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../arcade_assets/arcade_assets.dart';
import '../core_types/core_types.dart';
import '../features/test_menu/test_menu.dart';
import '../ui/attract_and_shutter/attract_and_shutter.dart';
import '../ui/header_and_userbox/header_and_userbox.dart';
import '../ui/result/result.dart';
import '../ui/select/select.dart';
import 'chuni_app_controller.dart';
import 'gameplay_screen.dart';

/// Parses CLI args (`--capture-showcase <outputDir>` or `--capture-showcase=<dir>`)
/// with fallback to `CHUNI_CAPTURE_SHOWCASE` environment variable.
String? parseCaptureShowcaseOutputDir(List<String> args) {
  for (int i = 0; i < args.length; i++) {
    final arg = args[i].trim();
    if (arg == '--capture-showcase' && i + 1 < args.length) {
      final next = args[i + 1].trim();
      if (next.isNotEmpty) return next;
    } else if (arg.startsWith('--capture-showcase=')) {
      final val = arg.substring('--capture-showcase='.length).trim();
      if (val.isNotEmpty) return val;
    }
  }
  try {
    final envVal = Platform.environment['CHUNI_CAPTURE_SHOWCASE']?.trim();
    if (envVal != null && envVal.isNotEmpty) {
      return envVal;
    }
  } catch (_) {}
  return null;
}

class _CaptureStageSpec {
  const _CaptureStageSpec({
    required this.index,
    required this.filename,
    required this.label,
    required this.settleDelay,
    required this.frameTicks,
  });

  final int index;
  final String filename;
  final String label;
  final Duration settleDelay;
  final int frameTicks;
}

const List<_CaptureStageSpec> _kShowcaseStages = <_CaptureStageSpec>[
  _CaptureStageSpec(
    index: 1,
    filename: '01_title_attract.png',
    label: 'Title / Attract Screen',
    settleDelay: Duration(milliseconds: 220),
    frameTicks: 5,
  ),
  _CaptureStageSpec(
    index: 2,
    filename: '02_shutter_transition.png',
    label: 'Mechanical Shutter Transition (0.44)',
    settleDelay: Duration(milliseconds: 260),
    frameTicks: 5,
  ),
  _CaptureStageSpec(
    index: 3,
    filename: '03_song_select_carousel.png',
    label: 'Song Select 3D Coverflow + Persistent Header',
    settleDelay: Duration(milliseconds: 350),
    frameTicks: 6,
  ),
  _CaptureStageSpec(
    index: 4,
    filename: '04_userbox_chara_nameplate.png',
    label: 'UserBox Character / Nameplate / Penguin Overlay',
    settleDelay: Duration(milliseconds: 350),
    frameTicks: 6,
  ),
  _CaptureStageSpec(
    index: 5,
    filename: '05_gameplay_mid_song_fx.png',
    label: 'Gameplay 3D Stage Mid-Song FX & Notes',
    settleDelay: Duration(milliseconds: 1600),
    frameTicks: 10,
  ),
  _CaptureStageSpec(
    index: 6,
    filename: '06_result_screen.png',
    label: 'Arcade Result Screen (SSS+ / AJ)',
    settleDelay: Duration(milliseconds: 350),
    frameTicks: 6,
  ),
  _CaptureStageSpec(
    index: 7,
    filename: '07_arcade_test_menu.png',
    label: 'Sega ALLS System Test Menu (CRT)',
    settleDelay: Duration(milliseconds: 220),
    frameTicks: 5,
  ),
];

/// Deterministic 1920x1080 7-screen visual QA showcase capture application.
///
/// Renders each of the 7 Phase 2 authentic arcade screens inside a fixed logical
/// `1920x1080` `RepaintBoundary` (wrapped in `FittedBox` for window preview and
/// captured at `pixelRatio: 1.0`), ensuring exact `1920x1080` PNG output on any
/// monitor DPI, writes `<outputDir>/capture_manifest.json`, and exits cleanly.
class ShowcaseCaptureApp extends StatefulWidget {
  const ShowcaseCaptureApp({
    super.key,
    required this.outputDir,
    this.controller,
    this.exitOnComplete = true,
    this.forceCanvasFallback = false,
    this.onCompleted,
  });

  final String outputDir;
  final ChuniAppController? controller;
  final bool exitOnComplete;
  final bool forceCanvasFallback;
  final ValueChanged<Map<String, dynamic>>? onCompleted;

  @override
  State<ShowcaseCaptureApp> createState() => _ShowcaseCaptureAppState();
}

class _ShowcaseCaptureAppState extends State<ShowcaseCaptureApp> {
  static const double _kWidth = 1920.0;
  static const double _kHeight = 1080.0;

  final GlobalKey _captureBoundaryKey = GlobalKey();

  late final ChuniAppController _controller;
  late final bool _ownsController;

  bool _booting = true;
  int _stageIndex = 0; // 1..7
  String _statusLabel = 'Initializing engine & warming authentic DDS textures...';
  bool _disposed = false;

  late PlayerProfile _showcaseProfile;
  late Map<String, RatingRecord> _showcaseBestRecords;
  late PlayResult _showcaseResult;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      _controller = widget.controller!;
      _ownsController = false;
    } else {
      _controller = ChuniAppController(
        enableHardwareAudio: false,
      );
      _ownsController = true;
    }
    _showcaseProfile = _buildShowcaseProfile(
      characterId: 0,
      characterName: 'CHUNI PENGUIN',
    );
    _showcaseBestRecords = const <String, RatingRecord>{};
    _showcaseResult = _controller.buildQaDemoResult();

    // Start the deterministic capture sequence right after initial mount.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _runCaptureSequence();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  PlayerProfile _buildShowcaseProfile({
    required int characterId,
    required String characterName,
  }) {
    final best30 = _controller.buildQaDemoBest30();
    final new20 = _controller.buildQaDemoNew20();
    return PlayerProfile(
      id: 'showcase-aime-001',
      displayName: 'YUME-X',
      accessCode20: '10002500881234567890',
      felicaIdm: '012E456789ABCDEF',
      characterId: characterId,
      characterName: characterName,
      skillId: 1,
      skillName: 'Gauge Boost +',
      totalRating: 16.85,
      playCount: 128,
      playMode: PlayMode.freePlayAllSongs,
      best30: best30,
      new20: new20,
    );
  }

  Future<void> _waitFrames(int count) async {
    for (int i = 0; i < count; i++) {
      if (_disposed || !mounted) return;
      final completer = Completer<void>();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!completer.isCompleted) completer.complete();
      });
      WidgetsBinding.instance.scheduleFrame();
      await completer.future;
    }
  }

  Future<void> _runCaptureSequence() async {
    final captures = <Map<String, dynamic>>[];
    final outDir = Directory(widget.outputDir);

    try {
      if (!await outDir.exists()) {
        await outDir.create(recursive: true);
      }

      if (!_controller.isReady) {
        await _controller.initialize();
      }
      if (_disposed || !mounted) return;

      await _controller.warmUpAuthenticAssetsForShowcase();
      if (_disposed || !mounted) return;

      final loadout = _controller.loadout;
      final song = _controller.showcaseSong;
      final diffIdx = _controller.showcaseDiffIdx;

      _showcaseProfile = _buildShowcaseProfile(
        characterId: loadout.characterId,
        characterName: loadout.characterName,
      );
      _showcaseResult = _controller.buildQaDemoResult(
        song: song,
        diffIdx: diffIdx,
      );

      final records = Map<String, RatingRecord>.from(
        _controller.storage.bestRecordsByChart,
      );
      if (song != null) {
        final constant = song.fumenFor(diffIdx)?.constant ?? 14.8;
        records['${song.musicId}_$diffIdx'] = RatingRecord(
          musicId: song.musicId,
          diffIdx: diffIdx,
          songTitle: song.translatedTitle ?? song.title,
          constant: constant > 0 ? constant : 14.8,
          bestScore: 1009420,
          rating: ChuniRatingMath.singleSongRating(
            constant > 0 ? constant : 14.8,
            1009420,
          ),
          rank: 'SSS+',
          isFullCombo: true,
          isAllJustice: true,
          updatedAtIso: DateTime.now().toIso8601String(),
        );
      }
      _showcaseBestRecords = records;

      if (mounted) {
        setState(() {
          _booting = false;
        });
      }

      // Capture all 7 authentic Phase 2 screens sequentially at exact 1920x1080.
      for (final stage in _kShowcaseStages) {
        if (_disposed || !mounted) return;
        setState(() {
          _stageIndex = stage.index;
          _statusLabel = 'Capturing ${stage.index}/7: ${stage.label}';
        });

        await _waitFrames(stage.frameTicks);
        if (stage.settleDelay > Duration.zero) {
          await Future<void>.delayed(stage.settleDelay);
        }
        await _waitFrames(3);

        final entry = await _captureBoundaryToPng(
          stage: stage,
          outDirPath: outDir.path,
        );
        captures.add(entry);
      }

      final versionInfo = _controller.versionInfo;
      final songObj = _controller.showcaseSong;
      final audioReport = _controller.audioKitReport;

      final manifest = <String, dynamic>{
        'schema_version': '2.0',
        'generated_at': DateTime.now().toIso8601String(),
        'output_dir': outDir.path,
        'target_resolution': '1920x1080',
        'mounted_song_count': _controller.catalog.length,
        'engine_backend':
            (versionInfo?.engineBackend ?? EngineBackendKind.dartFallback).name,
        'using_native_ffi': _controller.bridge.isUsingNativeFfi,
        'loaded_native_symbols_count':
            versionInfo?.loadedNativeSymbols.length ?? 0,
        'vfs_layer_count': versionInfo?.layers.length ?? 0,
        'loaded_dds_texture_count': _controller.textureAtlas.cachedTextureCount,
        'loaded_embedded_bundle_count':
            _controller.textureAtlas.cachedEmbeddedBundleCount,
        'jacket_cache_count': _controller.jacketCache.length,
        'a000_catalog_counts': <String, int>{
          'characters': _controller.a000Catalog.characters.length,
          'nameplates': _controller.a000Catalog.namePlates.length,
          'trophies': _controller.a000Catalog.trophies.length,
          'avatar_accessories': _controller.a000Catalog.avatarAccessories.length,
          'stages': _controller.a000Catalog.stages.length,
          'frames': _controller.a000Catalog.frames.length,
        },
        'audio_kit_summary': <String, int>{
          'raw_slots': audioReport?.extractedKitIndex.slotPaths.length ?? 0,
          'bgm_channels': audioReport?.resolvedBgmPaths.length ?? 0,
          'loaded_sfx': audioReport?.loadedSfxKinds.length ?? 0,
          'loaded_voices': audioReport?.loadedVoiceKinds.length ?? 0,
        },
        'showcase_song': songObj == null
            ? null
            : <String, dynamic>{
                'music_id': songObj.musicId,
                'title': songObj.title,
                'translated_title': songObj.translatedTitle,
                'diff_idx': _controller.showcaseDiffIdx,
                'jacket_rel_path': songObj.jacketRelPath,
                'jacket_decoded':
                    _controller.jacketCache.containsKey(songObj.jacketRelPath),
              },
        'all_captures_1920x1080': captures.every(
          (c) =>
              c['ok'] == true &&
              c['width'] == 1920 &&
              c['height'] == 1080 &&
              (c['bytes'] as int) > 0,
        ),
        'captures': captures,
      };

      final manifestPath = p.join(outDir.path, 'capture_manifest.json');
      await File(manifestPath).writeAsString(
        const JsonEncoder.withIndent('  ').convert(manifest),
      );

      widget.onCompleted?.call(manifest);
      if (widget.exitOnComplete) {
        exit(0);
      }
    } catch (e, st) {
      try {
        if (!await outDir.exists()) {
          await outDir.create(recursive: true);
        }
        final errPath = p.join(outDir.path, 'capture_error.txt');
        await File(errPath).writeAsString('$e\n\n$st');
      } catch (_) {}
      if (widget.exitOnComplete) {
        exit(1);
      }
    }
  }

  Future<Map<String, dynamic>> _captureBoundaryToPng({
    required _CaptureStageSpec stage,
    required String outDirPath,
  }) async {
    final filePath = p.join(outDirPath, stage.filename);
    final renderObj = _captureBoundaryKey.currentContext?.findRenderObject();
    if (renderObj is! RenderRepaintBoundary) {
      return <String, dynamic>{
        'index': stage.index,
        'filename': stage.filename,
        'path': filePath,
        'label': stage.label,
        'width': 0,
        'height': 0,
        'bytes': 0,
        'ok': false,
        'error': 'RenderRepaintBoundary not mounted',
      };
    }

    // Ensure the layer tree has flushed a fresh painted frame (never call
    // debug-only RenderObject.debugNeedsPaint in Release AOT builds!).
    await _waitFrames(2);

    final ui.Image image = await renderObj.toImage(pixelRatio: 1.0);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      final bytes = byteData?.buffer.asUint8List();
      if (bytes == null || bytes.isEmpty) {
        return <String, dynamic>{
          'index': stage.index,
          'filename': stage.filename,
          'path': filePath,
          'label': stage.label,
          'width': image.width,
          'height': image.height,
          'bytes': 0,
          'ok': false,
          'error': 'PNG encoding returned empty bytes',
        };
      }

      await File(filePath).writeAsBytes(bytes, flush: true);
      return <String, dynamic>{
        'index': stage.index,
        'filename': stage.filename,
        'path': filePath,
        'label': stage.label,
        'width': image.width,
        'height': image.height,
        'bytes': bytes.length,
        'ok': true,
      };
    } finally {
      image.dispose();
    }
  }

  Widget _buildHeaderBar(ArcadeHeaderScreenKind kind) {
    return ArcadePlayerHeaderBar(
      profile: _showcaseProfile,
      loadout: _controller.loadout,
      screenKind: kind,
      currentTrack: 1,
      maxTracks: 3,
      isFreePlayInfinite: true,
      atlas: _controller.textureAtlas,
      catalog: _controller.a000Catalog,
      animate: false,
    );
  }

  Widget _buildSongSelectWidget({bool includeHeader = true}) {
    final song = _controller.showcaseSong;
    return SongSelectScreen(
      songs: _controller.catalog,
      bridge: _controller.bridge,
      jacketCache: _controller.jacketCache,
      translationService: _controller.translation,
      profile: _showcaseProfile,
      bestRecords: _showcaseBestRecords,
      playMode: PlayMode.freePlayAllSongs,
      unlockedMusicIds: _controller.storage.careerUnlockedSongIds,
      versionInfo: _controller.versionInfo,
      initialMusicId: song?.musicId,
      initialDiffIdx: _controller.showcaseDiffIdx,
      showDecimalConstant: true,
      atlas: _controller.textureAtlas,
      settings: _controller.settings,
      enableAnimations: false,
      headerBar: includeHeader
          ? _buildHeaderBar(ArcadeHeaderScreenKind.musicSelect)
          : null,
    );
  }

  Widget _buildActiveCaptureStage() {
    if (_booting || _stageIndex == 0) {
      return DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              Color(0xFFFFF8D6),
              Color(0xFFFFFDF2),
              Color(0xFFE6F4FF),
            ],
          ),
        ),
        child: Center(
          child: ArcadeSlantedPlate(
            width: 680,
            backgroundColor: ArcadeXversePalette.xverseWhite,
            borderColor: ArcadeXversePalette.xverseCyan,
            accentColor: ArcadeXversePalette.xverseYellow,
            accentWidth: 10.0,
            padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Text(
                  'CHUNITHM X-VERSE  SHOWCASE CAPTURE',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 3.0,
                    color: ArcadeXversePalette.xverseInk,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  _statusLabel,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF475569),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final song = _controller.showcaseSong;
    final diffIdx = _controller.showcaseDiffIdx;
    final activeStage = _controller.activeStageEntry;
    final activeFrame = _controller.activeFrameEntry;

    switch (_stageIndex) {
      case 1:
        return ArcadeAttractScreen(
          key: const ValueKey('capture_01_attract'),
          atlas: _controller.textureAtlas,
          a000Catalog: _controller.a000Catalog,
          versionInfo: _controller.versionInfo,
          networkSyncMode: _controller.segatoolsConfig.networkSyncMode,
          serverEndpoint: _controller.segatoolsConfig.dnsDefault,
          activeProfile: _showcaseProfile,
          profiles: <PlayerProfile>[_showcaseProfile],
          enableAnimation: false,
          autoPlayAudio: false,
          creditLabel: 'FREE PLAY',
        );

      case 2:
        return ArcadeShutterTransition(
          key: const ValueKey('capture_02_shutter'),
          atlas: _controller.textureAtlas,
          pinnedProgress: 0.44,
          pinnedSubtitle: 'TRACK 1  NOW LOADING...',
          child: _buildSongSelectWidget(),
        );

      case 3:
        return KeyedSubtree(
          key: const ValueKey('capture_03_select'),
          child: _buildSongSelectWidget(),
        );

      case 4:
        return Stack(
          key: const ValueKey('capture_04_userbox'),
          fit: StackFit.expand,
          children: <Widget>[
            _buildSongSelectWidget(),
            ArcadeUserBoxOverlay(
              settings: _controller.settings,
              onSettingsChanged: (_) {},
              profile: _showcaseProfile,
              loadout: _controller.loadout,
              song: song,
              selectedDifficulty: Difficulty.fromIndex(diffIdx),
              initialTab: ArcadeUserBoxTab.nameplate,
              atlas: _controller.textureAtlas,
              catalog: _controller.a000Catalog,
              autoScanCatalog: false,
              animate: false,
            ),
          ],
        );

      case 5:
        if (song == null) {
          return _buildSongSelectWidget();
        }
        return GameplayScreen(
          key: const ValueKey('capture_05_gameplay'),
          controller: _controller,
          song: song,
          diffIdx: diffIdx,
          forceCanvasFallback: widget.forceCanvasFallback,
          showcaseMidSongMode: true,
          arcadeAtlas: _controller.textureAtlas,
          stageBackgroundPath: activeStage?.imageDdsRelPath,
          stageNotesFieldAfbPath: activeStage?.notesFieldAfbRelPath,
          stageBaseAfbPath: activeStage?.baseAfbRelPath,
          stageLineColor: activeStage?.notesFieldLineColor,
          framePath: activeFrame?.imageDdsRelPath,
        );

      case 6:
        return ArcadeResultScreen(
          key: const ValueKey('capture_06_result'),
          result: _showcaseResult,
          song: song,
          profile: _showcaseProfile,
          best30: _showcaseProfile.best30,
          new20: _showcaseProfile.new20,
          previousBestScore: 1007200,
          previousProfileRating: 16.72,
          previousBestRating: 16.72,
          currentJudgeOffsetMs: 2.0,
          clearLabel: 'CLEAR',
          isCleared: true,
          characterPortraitPath: _controller.resolveCharacterPortraitPath(
            characterId: _showcaseProfile.characterId,
            tier: 0,
          ),
          jacketPath: song?.jacketRelPath,
          headerBar: _buildHeaderBar(ArcadeHeaderScreenKind.result),
          atlas: _controller.textureAtlas,
          bridge: _controller.bridge,
          skipEntryAnimations: true,
        );

      case 7:
      default:
        return ArcadeTestMenuScreen(
          key: const ValueKey('capture_07_test_menu'),
          storage: _controller.storage,
          networkManager: _controller.networkManager,
          packManager: _controller.packManager,
          wirelessServer: _controller.wirelessServer,
          inputCoordinator: _controller.inputCoordinator,
          audioEngine: _controller.audioEngine,
          translation: _controller.translation,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      title: 'ChuniMate Showcase Capture',
      color: ChuniColors.xverseYellow,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: chuniLocalizationsDelegates(),
      textStyle: const TextStyle(
        fontFamilyFallback: <String>[
          'Microsoft YaHei',
          'PingFang SC',
          'Noto Sans CJK SC',
          'sans-serif',
        ],
        color: ChuniColors.xverseInk,
        decoration: TextDecoration.none,
      ),
      pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) {
        return PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
        );
      },
      home: ColoredBox(
        color: ChuniColors.xverseCream,
        child: Center(
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: _kWidth,
              height: _kHeight,
              child: MediaQuery(
                data: const MediaQueryData(
                  size: Size(_kWidth, _kHeight),
                  devicePixelRatio: 1.0,
                ),
                child: RepaintBoundary(
                  key: _captureBoundaryKey,
                  child: ClipRect(
                    child: _buildActiveCaptureStage(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
