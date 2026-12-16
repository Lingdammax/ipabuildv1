import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app/chuni_app_controller.dart';
import 'app/gameplay_screen.dart';
import 'app/showcase_capture_runner.dart';
import 'arcade_assets/arcade_assets.dart';
import 'audio/audio.dart';
import 'core_types/core_types.dart';
import 'features/features.dart';
import 'ui/attract_and_shutter/attract_and_shutter.dart';
import 'ui/header_and_userbox/header_and_userbox.dart';
import 'ui/result/result.dart';
import 'ui/select/select.dart';

/// Optional compile-time QA route override (`--dart-define=CHUNI_QA_SCREEN=...`).
const String _kCompileTimeQaScreen =
    String.fromEnvironment('CHUNI_QA_SCREEN', defaultValue: '');

String _resolveInitialQaScreen([String? override]) {
  if (override != null && override.trim().isNotEmpty) {
    return override.trim().toLowerCase();
  }
  if (_kCompileTimeQaScreen.trim().isNotEmpty) {
    return _kCompileTimeQaScreen.trim().toLowerCase();
  }
  try {
    final envVal = Platform.environment['CHUNI_QA_SCREEN'];
    if (envVal != null && envVal.trim().isNotEmpty) {
      return envVal.trim().toLowerCase();
    }
  } catch (_) {}
  return '';
}

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final captureDir = parseCaptureShowcaseOutputDir(args);
  if (captureDir != null && captureDir.isNotEmpty) {
    WindowsDisplayController.suppressForShowcaseCapture = true;
    runApp(ShowcaseCaptureApp(outputDir: captureDir));
    return;
  }
  runApp(const ChuniMateApp());
}

enum _AppRoute {
  attract,
  songSelect,
  gameplay,
  result,
  testMenu,
}

/// Root widget for the authentic CHUNITHM X-VERSE (v2.50 / Mate) ChuniMate
/// rhythm-game client.
///
/// Built 100% on `package:flutter/widgets.dart` with ZERO Material widget
/// leakage across Screens 1–7.
class ChuniMateApp extends StatefulWidget {
  const ChuniMateApp({
    super.key,
    this.controller,
    this.initialQaScreen,
    this.forceCanvasFallback = false,
    this.enableTitleAnimation = true,
    this.enableShutterTransitions = true,
    this.showcaseMidSongMode = false,
  });

  /// Optional injected controller (used by tests to run in-memory without I/O).
  final ChuniAppController? controller;

  /// Optional QA screen override (`title`, `entry`, `select`, `userbox`,
  /// `gameplay`, `result`, `test`, `network`, `packs`, `wireless`, `calibration`).
  final String? initialQaScreen;

  /// Forces Canvas 3D fallback in [GameplayStageView] (useful in headless tests).
  final bool forceCanvasFallback;

  /// Enables continuous backdrop / idle animations.
  final bool enableTitleAnimation;

  /// Enables the 780ms mechanical `-16°` interlocking shutter between routes.
  final bool enableShutterTransitions;

  /// Enables deterministic mid-song gameplay showcase state when entering Gameplay.
  final bool showcaseMidSongMode;

  @override
  State<ChuniMateApp> createState() => _ChuniMateAppState();
}

class _ChuniMateAppState extends State<ChuniMateApp> {
  late final ChuniAppController _controller;
  late final bool _ownsController;
  final ArcadeShutterController _shutterController = ArcadeShutterController();

  _AppRoute _route = _AppRoute.attract;
  _AppRoute _returnFromTestRoute = _AppRoute.attract;
  ArcadeTestMenuPage _testMenuInitialPage = ArcadeTestMenuPage.root;
  bool _qaRouteApplied = false;
  bool _showEntryOverlayInitially = false;
  bool _showUserBoxOverlay = false;
  ArcadeUserBoxTab _userBoxInitialTab = ArcadeUserBoxTab.character;

  // Selected song & difficulty tracked across Select -> UserBox -> Gameplay -> Result
  SongEntry? _selectedSong;
  int _selectedDiffIdx = 3;
  int _currentTrack = 1;

  // Latest finished play result state
  PlayResult? _lastResult;
  int? _lastPrevBestScore;
  double? _lastPrevBestRating;
  double? _lastPrevProfileRating;
  List<RatingRecord>? _qaBest30;
  List<RatingRecord>? _qaNew20;
  bool _qaExpandRatingList = false;
  bool _qaSkipResultAnim = false;
  int _gameplayRunNonce = 0;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      _controller = widget.controller!;
      _ownsController = false;
    } else {
      _controller = ChuniAppController();
      _ownsController = true;
    }
    _controller.addListener(_onControllerUpdated);
    HardwareKeyboard.instance.addHandler(_handleGlobalKeyEvent);
    if (_controller.isReady) {
      _qaRouteApplied = true;
      _applyInitialSelectionAndQaRoute();
    } else {
      _controller.initialize();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKeyEvent);
    _controller.removeListener(_onControllerUpdated);
    _shutterController.dispose();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  bool _handleGlobalKeyEvent(KeyEvent event) {
    if (!mounted || !_controller.isReady) return false;
    if (event is! KeyDownEvent) return false;

    final key = event.logicalKey;
    final isF11 = key == LogicalKeyboardKey.f11;
    final isAltEnter =
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        HardwareKeyboard.instance.isAltPressed;

    if (isF11 || isAltEnter) {
      unawaited(_controller.toggleWindowsExclusiveFullscreen());
      return true;
    }
    return false;
  }

  void _onControllerUpdated() {
    if (!mounted) return;
    if (_controller.isReady && !_qaRouteApplied) {
      _qaRouteApplied = true;
      _applyInitialSelectionAndQaRoute();
    }
    setState(() {});
  }

  void _applyInitialSelectionAndQaRoute() {
    if (_selectedSong == null && _controller.catalog.isNotEmpty) {
      _selectedSong = _controller.showcaseSong ?? _controller.catalog.first;
      _selectedDiffIdx = _bestDefaultDiffIdx(_selectedSong!);
    }

    final qa = _resolveInitialQaScreen(widget.initialQaScreen);
    switch (qa) {
      case 'profile':
      case 'entry':
        _showEntryOverlayInitially = true;
        _route = _AppRoute.attract;
        break;
      case 'select':
        _route = _AppRoute.songSelect;
        _syncSystemBgmForRoute(_route);
        break;
      case 'userbox':
        _route = _AppRoute.songSelect;
        _showUserBoxOverlay = true;
        _userBoxInitialTab = ArcadeUserBoxTab.nameplate;
        _syncSystemBgmForRoute(_route);
        break;
      case 'gameplay':
        if (_selectedSong != null) {
          _controller.updateSettings(
            _controller.settings.copyWith(autoPlay: true),
          );
          _route = _AppRoute.gameplay;
        }
        break;
      case 'result':
        _lastResult = _controller.buildQaDemoResult(
          song: _selectedSong,
          diffIdx: _selectedDiffIdx,
        );
        _lastPrevBestScore = 1007200;
        _lastPrevBestRating = 16.72;
        _lastPrevProfileRating = 16.72;
        _qaBest30 = _controller.buildQaDemoBest30(song: _selectedSong);
        _qaNew20 = _controller.buildQaDemoNew20();
        _qaExpandRatingList = true;
        _qaSkipResultAnim = true;
        _route = _AppRoute.result;
        break;
      case 'test':
      case 'testmenu':
        _testMenuInitialPage = ArcadeTestMenuPage.root;
        _route = _AppRoute.testMenu;
        _syncSystemBgmForRoute(_route);
        break;
      case 'network':
        _testMenuInitialPage = ArcadeTestMenuPage.network;
        _route = _AppRoute.testMenu;
        _syncSystemBgmForRoute(_route);
        break;
      case 'packs':
        _testMenuInitialPage = ArcadeTestMenuPage.contentPack;
        _route = _AppRoute.testMenu;
        _syncSystemBgmForRoute(_route);
        break;
      case 'wireless':
        _testMenuInitialPage = ArcadeTestMenuPage.wirelessSlider;
        _route = _AppRoute.testMenu;
        _syncSystemBgmForRoute(_route);
        break;
      case 'calibration':
        _testMenuInitialPage = ArcadeTestMenuPage.audioCalibration;
        _route = _AppRoute.testMenu;
        _syncSystemBgmForRoute(_route);
        break;
      default:
        _route = _AppRoute.attract;
        break;
    }
    debugPrint(
      '[ChuniMate] route=${_route.name} isReady=${_controller.isReady} '
      'mountedSongs=${_controller.catalog.length}',
    );
  }

  int _bestDefaultDiffIdx(SongEntry song) {
    if (song.fumenFor(3)?.enabled == true) return 3;
    for (final d in const [3, 2, 1, 0, 4, 5]) {
      if (song.fumenFor(d)?.enabled == true) return d;
    }
    return 3;
  }

  void _syncSystemBgmForRoute(_AppRoute next) {
    final audio = _controller.audioEngine;
    switch (next) {
      case _AppRoute.songSelect:
        unawaited(audio.playSystemBgm(ArcadeBgmKind.songSelect));
        break;
      case _AppRoute.gameplay:
        unawaited(audio.stopSongPreview(restoreSystemBgm: false));
        unawaited(audio.stopSystemBgm());
        break;
      case _AppRoute.testMenu:
        unawaited(audio.playSystemBgm(ArcadeBgmKind.testMenuSilent));
        break;
      case _AppRoute.attract:
      case _AppRoute.result:
        // Managed by ArcadeAttractScreen & ArcadeResultScreen mount hooks.
        break;
    }
  }

  void _transitionWithShutter(
    _AppRoute next, {
    String? subtitle,
    VoidCallback? beforeSwap,
  }) {
    void applySwap() {
      if (!mounted) return;
      setState(() {
        _showUserBoxOverlay = false;
        _showEntryOverlayInitially = false;
        beforeSwap?.call();
        _route = next;
      });
      _syncSystemBgmForRoute(next);
    }

    if (!widget.enableShutterTransitions) {
      applySwap();
      return;
    }

    unawaited(
      _shutterController.runTransition(
        subtitle: subtitle,
        audioEngine: _controller.audioEngine,
        onMidpointSwap: applySwap,
      ),
    );
  }

  void _enterSongSelectFromAttract() {
    _transitionWithShutter(
      _AppRoute.songSelect,
      subtitle: 'MUSIC SELECT',
    );
  }

  void _returnToAttract() {
    unawaited(_controller.audioEngine.stopSongPreview(restoreSystemBgm: false));
    _transitionWithShutter(
      _AppRoute.attract,
      subtitle: 'CHUNITHM X-VERSE',
    );
  }

  void _startSongGameplay(SongEntry song, int diffIdx) {
    unawaited(_controller.audioEngine.stopSongPreview(restoreSystemBgm: false));
    final titleLabel = song.translatedTitle ?? song.title;
    _transitionWithShutter(
      _AppRoute.gameplay,
      subtitle: 'TRACK $_currentTrack  $titleLabel',
      beforeSwap: () {
        _selectedSong = song;
        _selectedDiffIdx = diffIdx;
        _lastPrevProfileRating = _controller.activeProfile.totalRating;
        _gameplayRunNonce++;
      },
    );
  }

  void _openUserBox({ArcadeUserBoxTab tab = ArcadeUserBoxTab.character}) {
    _controller.audioEngine.triggerConfirm();
    setState(() {
      _userBoxInitialTab = tab;
      _showUserBoxOverlay = true;
    });
  }

  void _closeUserBox() {
    _controller.audioEngine.triggerCancel();
    setState(() {
      _showUserBoxOverlay = false;
    });
  }

  void _enterTestMode({ArcadeTestMenuPage page = ArcadeTestMenuPage.root}) {
    if (_route == _AppRoute.testMenu) return;
    unawaited(_controller.audioEngine.stopSongPreview(restoreSystemBgm: false));
    unawaited(_controller.audioEngine.playSystemBgm(ArcadeBgmKind.testMenuSilent));
    setState(() {
      _returnFromTestRoute = _route;
      _testMenuInitialPage = page;
      _showUserBoxOverlay = false;
      _route = _AppRoute.testMenu;
    });
  }

  void _exitTestMode() {
    final target = _returnFromTestRoute == _AppRoute.testMenu
        ? _AppRoute.attract
        : _returnFromTestRoute;
    setState(() {
      _route = target;
    });
    _syncSystemBgmForRoute(target);
  }

  Widget _buildHeaderBar(
    ArcadeHeaderScreenKind kind, {
    VoidCallback? onOpenUserBox,
  }) {
    final isFreePlay = _controller.storage.playMode == PlayMode.freePlayAllSongs;
    return ArcadePlayerHeaderBar(
      profile: _controller.activeProfile,
      loadout: _controller.loadout,
      screenKind: kind,
      currentTrack: _currentTrack,
      maxTracks: 3,
      remainingSeconds: isFreePlay ? null : 99,
      isFreePlayInfinite: isFreePlay,
      onOpenUserBox: onOpenUserBox,
      atlas: _controller.textureAtlas,
      catalog: _controller.a000Catalog,
      animate: widget.enableTitleAnimation,
    );
  }

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      title: 'ChuniMate',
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
      home: _controller.isReady
          ? ArcadeTestModeTrigger(
              enabled: _route != _AppRoute.testMenu,
              onEnterTestMode: _enterTestMode,
              child: ArcadeShutterTransition(
                controller: _shutterController,
                atlas: _controller.textureAtlas,
                audioEngine: _controller.audioEngine,
                child: _buildActiveRoute(),
              ),
            )
          : _buildSplashScreen(),
    );
  }

  Widget _buildSplashScreen() {
    final statusMsg = _controller.initStatusMessage;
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
          width: 500,
          backgroundColor: ArcadeXversePalette.xverseWhite,
          borderColor: ArcadeXversePalette.xverseCyan,
          accentColor: ArcadeXversePalette.xverseYellow,
          accentWidth: 10.0,
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text(
                'CHUNITHM X-VERSE',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 4.0,
                  color: ArcadeXversePalette.xverseInk,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                statusMsg,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.5,
                  color: Color(0xFF0088CC),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveRoute() {
    final profile = _controller.activeProfile;
    final settings = _controller.settings;
    final segatools = _controller.segatoolsConfig;

    switch (_route) {
      case _AppRoute.attract:
        return ArcadeAttractScreen(
          atlas: _controller.textureAtlas,
          a000Catalog: _controller.a000Catalog,
          audioEngine: _controller.audioEngine,
          versionInfo: _controller.versionInfo,
          networkSyncMode: segatools.networkSyncMode,
          serverEndpoint: segatools.dnsDefault,
          activeProfile: profile,
          profiles: _controller.storage.profiles,
          enableAnimation: widget.enableTitleAnimation,
          showEntryOverlayInitially: _showEntryOverlayInitially,
          creditLabel: _controller.storage.playMode == PlayMode.freePlayAllSongs
              ? 'FREE PLAY'
              : 'CAREER MODE',
          onTapToStart: _enterSongSelectFromAttract,
          onSelectProfile: (p) => _controller.storage.selectProfile(p.id),
          onCreateProfile: (p) => _controller.storage.createProfile(
            displayName: p.displayName,
            accessCode20: p.accessCode20,
            felicaIdm: p.felicaIdm,
            playMode: p.playMode,
          ),
          onUpdateProfile: (p) => _controller.storage.updateProfile(p),
          onDeleteProfile: (id) => _controller.storage.deleteProfile(id),
          onGuestEntry: _enterSongSelectFromAttract,
        );

      case _AppRoute.songSelect:
        final selectedSong = _selectedSong ?? _controller.firstPlayableSong;
        final selectScreen = SongSelectScreen(
          songs: _controller.catalog,
          bridge: _controller.bridge,
          jacketCache: _controller.jacketCache,
          translationService: _controller.translation,
          profile: profile,
          bestRecords: _controller.storage.bestRecordsByChart,
          playMode: _controller.storage.playMode,
          unlockedMusicIds: _controller.storage.careerUnlockedSongIds,
          versionInfo: _controller.versionInfo,
          initialMusicId: selectedSong?.musicId,
          initialDiffIdx: _selectedDiffIdx,
          showDecimalConstant: settings.showDecimalConstant,
          audioEngine: _controller.audioEngine,
          atlas: _controller.textureAtlas,
          settings: settings,
          previewCacheDir: _controller.writablePreviewCacheDir,
          enableAnimations: widget.enableTitleAnimation,
          headerBar: _buildHeaderBar(
            ArcadeHeaderScreenKind.musicSelect,
            onOpenUserBox: () => _openUserBox(tab: ArcadeUserBoxTab.character),
          ),
          onSelectionChanged: (song, diffIdx) {
            _selectedSong = song;
            _selectedDiffIdx = diffIdx;
          },
          onStartPlay: (song, diffIdx) => _startSongGameplay(song, diffIdx),
          onOpenPrepDrawer: () =>
              _openUserBox(tab: ArcadeUserBoxTab.stageAndOptions),
          onBackToTitle: _returnToAttract,
        );

        if (!_showUserBoxOverlay) {
          return selectScreen;
        }

        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            selectScreen,
            ArcadeUserBoxOverlay(
              key: const Key('main_userbox_overlay'),
              settings: settings,
              onSettingsChanged: (next) => _controller.updateSettings(next),
              profile: profile,
              onProfileChanged: (nextProfile) =>
                  _controller.storage.updateProfile(nextProfile),
              loadout: _controller.loadout,
              onLoadoutChanged: (nextLoadout) =>
                  _controller.updateLoadout(nextLoadout),
              song: selectedSong,
              selectedDifficulty: Difficulty.fromIndex(_selectedDiffIdx),
              initialTab: _userBoxInitialTab,
              atlas: _controller.textureAtlas,
              catalog: _controller.a000Catalog,
              autoScanCatalog: _controller.autoDetectMateFiles,
              animate: widget.enableTitleAnimation,
              onPlaySfx: (kind) => _controller.audioEngine.triggerUiSfx(kind),
              onClose: _closeUserBox,
              onStartPlay: selectedSong != null
                  ? () => _startSongGameplay(selectedSong, _selectedDiffIdx)
                  : _closeUserBox,
            ),
          ],
        );

      case _AppRoute.gameplay:
        final song = _selectedSong ?? _controller.firstPlayableSong;
        if (song == null) {
          return _buildActiveRouteFallback();
        }
        final activeStage = _controller.activeStageEntry;
        final activeFrame = _controller.activeFrameEntry;
        return GameplayScreen(
          key: ValueKey('gameplay_run_$_gameplayRunNonce'),
          controller: _controller,
          song: song,
          diffIdx: _selectedDiffIdx,
          forceCanvasFallback: widget.forceCanvasFallback,
          showcaseMidSongMode: widget.showcaseMidSongMode,
          arcadeAtlas: _controller.textureAtlas,
          stageBackgroundPath: activeStage?.imageDdsRelPath,
          stageNotesFieldAfbPath: activeStage?.notesFieldAfbRelPath,
          stageBaseAfbPath: activeStage?.baseAfbRelPath,
          stageLineColor: activeStage?.notesFieldLineColor,
          framePath: activeFrame?.imageDdsRelPath,
          onFinished: (result, prevScore, prevRating) {
            _transitionWithShutter(
              _AppRoute.result,
              subtitle: 'TRACK RESULT',
              beforeSwap: () {
                _lastResult = result;
                _lastPrevBestScore = prevScore;
                _lastPrevBestRating = prevRating;
                _qaBest30 = null;
                _qaNew20 = null;
                _qaExpandRatingList = false;
                _qaSkipResultAnim = false;
                _currentTrack = (_currentTrack % 3) + 1;
              },
            );
          },
          onExit: () => _transitionWithShutter(
            _AppRoute.songSelect,
            subtitle: 'MUSIC SELECT',
          ),
        );

      case _AppRoute.result:
        final song = _selectedSong ?? _controller.firstPlayableSong;
        final result = _lastResult ??
            _controller.buildQaDemoResult(
              song: song,
              diffIdx: _selectedDiffIdx,
            );
        return ArcadeResultScreen(
          result: result,
          song: song,
          profile: profile,
          best30: _qaBest30 ?? profile.best30,
          new20: _qaNew20 ?? profile.new20,
          previousBestScore: _lastPrevBestScore,
          previousProfileRating: _lastPrevProfileRating,
          previousBestRating: _lastPrevBestRating,
          currentJudgeOffsetMs: settings.judgeOffsetMs,
          characterPortraitPath: _controller.resolveCharacterPortraitPath(
            characterId: profile.characterId,
            tier: 0,
          ),
          jacketPath: song?.jacketRelPath,
          headerBar: _buildHeaderBar(ArcadeHeaderScreenKind.result),
          atlas: _controller.textureAtlas,
          audioEngine: _controller.audioEngine,
          bridge: _controller.bridge,
          skipEntryAnimations: _qaSkipResultAnim || !widget.enableTitleAnimation,
          initiallyExpandedRatingDrawer: _qaExpandRatingList,
          onApplyJudgeOffsetSuggestion: (newOffset) {
            _controller.updateSettings(
              settings.copyWith(judgeOffsetMs: newOffset),
            );
          },
          onRetry: () {
            if (song != null) {
              _startSongGameplay(song, _selectedDiffIdx);
            } else {
              _transitionWithShutter(
                _AppRoute.songSelect,
                subtitle: 'MUSIC SELECT',
              );
            }
          },
          onReturnToSelect: () => _transitionWithShutter(
            _AppRoute.songSelect,
            subtitle: 'MUSIC SELECT',
          ),
        );

      case _AppRoute.testMenu:
        return ArcadeTestMenuScreen(
          storage: _controller.storage,
          networkManager: _controller.networkManager,
          packManager: _controller.packManager,
          wirelessServer: _controller.wirelessServer,
          inputCoordinator: _controller.inputCoordinator,
          audioEngine: _controller.audioEngine,
          translation: _controller.translation,
          initialPage: _testMenuInitialPage,
          onVfsReloaded: (_) => _controller.reloadCatalog(),
          onSettingsChanged: (next) => _controller.updateSettings(next),
          onExit: _exitTestMode,
        );
    }
  }

  Widget _buildActiveRouteFallback() {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0xFFFFF8D6),
            Color(0xFFE6F4FF),
          ],
        ),
      ),
      child: Center(
        child: ArcadeTactileButton(
          onPressed: _returnToAttract,
          primaryColor: ArcadeXversePalette.xverseYellow,
          borderColor: ArcadeXversePalette.xverseInk,
          child: const Text(
            'RETURN TO TITLE',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.5,
              color: ArcadeXversePalette.xverseInk,
            ),
          ),
        ),
      ),
    );
  }
}
