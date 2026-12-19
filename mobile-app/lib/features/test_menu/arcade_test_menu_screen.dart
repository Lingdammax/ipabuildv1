import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../audio/calibration_wizard_dialog.dart'
    show CalibrationAnalysis, OffsetCalibrationAnalyzer;
import '../../audio/chuni_audio_engine.dart';
import '../../audio/sfx_synthesizer.dart';
import '../../core_types/core_types.dart';
import '../../gameplay/gameplay_perf_telemetry.dart';
import '../../input/air_input_controller.dart';
import '../../input/wireless_controller_server.dart';
import '../android_file_picker.dart';
import '../chupack_zip_reader.dart';
import '../ios_file_picker.dart';
import '../local_storage_service.dart';
import '../network_profile_manager.dart';
import '../pack_upgrade_manager.dart';
import 'arcade_test_theme.dart';
import 'chupack_inspector.dart';

/// Pages inside the Sega ALLS / CHUNITHM `SYSTEM TEST MENU`.
enum ArcadeTestMenuPage {
  root,
  network,
  contentPack,
  wirelessSlider,
  audioCalibration,
  gameAssignments,
}

/// Read-only filesystem inspection snapshot for Page 5 (`GAME ASSIGNMENTS & VFS INFO`).
class ArcadeVfsKitInspection {
  const ArcadeVfsKitInspection({
    required this.mateRoot,
    required this.mateRootExists,
    required this.a000DataConfVersion,
    required this.segatoolsIniExists,
    required this.chusanTransExists,
    required this.optionLayerCount,
    required this.extractedUiKitExists,
    required this.uiAtlasManifestExists,
    required this.extractedUiFileCount,
    required this.extractedAudioKitExists,
    required this.extractedAudioFileCount,
    required this.coreReadyV2Exists,
    required this.coreReadyV1Exists,
    required this.authenticPackPath,
  });

  final String mateRoot;
  final bool mateRootExists;
  final String? a000DataConfVersion;
  final bool segatoolsIniExists;
  final bool chusanTransExists;
  final int optionLayerCount;
  final bool extractedUiKitExists;
  final bool uiAtlasManifestExists;
  final int extractedUiFileCount;
  final bool extractedAudioKitExists;
  final int extractedAudioFileCount;
  final bool coreReadyV2Exists;
  final bool coreReadyV1Exists;
  final String? authenticPackPath;

  static ArcadeVfsKitInspection probe({
    required String mateRoot,
    required String distDir,
    required String releaseDir,
  }) {
    final effectiveMate = mateRoot.trim().isEmpty ? 'E:/Game/mate' : mateRoot.trim();
    final mateDir = Directory(effectiveMate);
    final mateExists = mateDir.existsSync();

    String? dataConfVer;
    final confFile = File(p.join(effectiveMate, 'data', 'A000', 'data.conf'));
    if (confFile.existsSync()) {
      try {
        final parsed = DataConfParser.parse(
          confFile.readAsStringSync(),
          sourcePath: confFile.path,
        );
        dataConfVer = parsed.displayTitle;
      } catch (_) {}
    }

    final segatoolsExists =
        File(p.join(effectiveMate, 'bin', 'segatools.ini')).existsSync();
    final transExists =
        File(p.join(effectiveMate, 'bin', 'chusan_trans.txt')).existsSync();

    int optionCount = 0;
    final optDir = Directory(p.join(effectiveMate, 'bin', 'option'));
    if (optDir.existsSync()) {
      try {
        for (final e in optDir.listSync(followLinks: false)) {
          if (e is Directory) optionCount++;
        }
      } catch (_) {}
    }

    final uiKitDir = Directory(p.join(distDir, 'extracted_ui_kit'));
    final uiKitExists = uiKitDir.existsSync();
    final uiManifestExists =
        File(p.join(uiKitDir.path, 'ui_atlas_manifest.json')).existsSync() ||
            File(p.join(distDir, 'ui_atlas_manifest.json')).existsSync();
    int uiFiles = 0;
    if (uiKitExists) {
      try {
        uiFiles = uiKitDir.listSync(recursive: true).whereType<File>().length;
      } catch (_) {}
    }

    final audioKitDir = Directory(p.join(distDir, 'extracted_audio_kit'));
    final audioKitExists = audioKitDir.existsSync();
    int audioFiles = 0;
    if (audioKitExists) {
      try {
        audioFiles =
            audioKitDir.listSync(recursive: true).whereType<File>().length;
      } catch (_) {}
    }

    final v2Ready =
        File(p.join(distDir, 'CORE_READY_V2_AUTHENTIC.json')).existsSync();
    final v1Ready = File(p.join(distDir, 'CORE_READY_V1.json')).existsSync();

    String? authPack;
    for (final dir in [distDir, releaseDir]) {
      final candidate = File(p.join(dir, 'ChuniMate-Authentic-40Songs.chupack'));
      if (candidate.existsSync()) {
        authPack = candidate.path;
        break;
      }
    }

    return ArcadeVfsKitInspection(
      mateRoot: effectiveMate,
      mateRootExists: mateExists,
      a000DataConfVersion: dataConfVer,
      segatoolsIniExists: segatoolsExists,
      chusanTransExists: transExists,
      optionLayerCount: optionCount,
      extractedUiKitExists: uiKitExists,
      uiAtlasManifestExists: uiManifestExists,
      extractedUiFileCount: uiFiles,
      extractedAudioKitExists: audioKitExists,
      extractedAudioFileCount: audioFiles,
      coreReadyV2Exists: v2Ready,
      coreReadyV1Exists: v1Ready,
      authenticPackPath: authPack,
    );
  }
}

/// 100% Authentic Sega ALLS / CHUNITHM X-VERSE Arcade `SYSTEM TEST MENU`.
///
/// Built exclusively with `package:flutter/widgets.dart` primitives (ZERO
/// Material `AppBar`, `Card`, `ListTile`, `Chip`, `ElevatedButton`, `Icons.*`,
/// `Scaffold`, or `TextField`). Supports full cabinet keyboard navigation
/// (`ArrowUp`/`ArrowDown` or `2` Service, `Enter`/`Space` or `1` Test,
/// `Escape` Back) AND direct tap/click interaction across all 6 pages.
class ArcadeTestMenuScreen extends StatefulWidget {
  const ArcadeTestMenuScreen({
    super.key,
    required this.storage,
    this.networkManager,
    this.packManager,
    this.wirelessServer,
    this.inputCoordinator,
    this.audioEngine,
    this.translation,
    this.onExit,
    this.onVfsReloaded,
    this.onSettingsChanged,
    this.initialPage = ArcadeTestMenuPage.root,
    this.distDir = 'E:/ChuniPort/dist',
    this.releaseDir = 'E:/ChuniPort/RELEASE',
    this.mateRootOverride,
    this.isIosOverride,
    this.iosPickChupackOverride,
    this.isAndroidOverride,
    this.androidPickChupackOverride,
    this.perfSummaryOverride,
  });

  final LocalStorageService storage;
  final NetworkProfileManager? networkManager;
  final PackUpgradeManager? packManager;
  final WirelessControllerServer? wirelessServer;
  final ChuniInputCoordinator? inputCoordinator;
  final ChuniAudioController? audioEngine;
  final ChuniTranslationService? translation;
  final VoidCallback? onExit;
  final ValueChanged<VfsVersionInfo>? onVfsReloaded;
  final ValueChanged<GameplaySettings>? onSettingsChanged;
  final ArcadeTestMenuPage initialPage;
  final String distDir;
  final String releaseDir;
  final String? mateRootOverride;
  final bool? isIosOverride;
  final Future<String?> Function()? iosPickChupackOverride;
  final bool? isAndroidOverride;
  final Future<String?> Function()? androidPickChupackOverride;
  final GameplayPerfSummary? perfSummaryOverride;

  static const List<String> rootMenuLabels = <String>[
    'NETWORK / SEGATOOLS.INI',
    'CONTENT PACK / .CHUPACK UPGRADE',
    'WIRELESS SLIDER CONTROLLER',
    'AUDIO & JUDGE CALIBRATION',
    'GAME ASSIGNMENTS & VFS INFO',
    'EXIT TEST MODE',
  ];

  @override
  State<ArcadeTestMenuScreen> createState() => _ArcadeTestMenuScreenState();
}

class _ArcadeTestMenuScreenState extends State<ArcadeTestMenuScreen>
    with SingleTickerProviderStateMixin {
  late ArcadeTestMenuPage _page;
  int _rootSelection = 0;
  int _subSelection = 0;

  late final FocusNode _screenFocusNode;
  final ScrollController _scrollController = ScrollController();

  // Page 1: Network / segatools.ini controllers
  late final TextEditingController _iniPathCtrl;
  late final TextEditingController _dnsHostCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _aimeDbCtrl;
  late final TextEditingController _keychipCtrl;
  final FocusNode _iniPathFocus = FocusNode();
  final FocusNode _dnsHostFocus = FocusNode();
  final FocusNode _portFocus = FocusNode();
  final FocusNode _aimeDbFocus = FocusNode();
  final FocusNode _keychipFocus = FocusNode();

  // Page 2: Content Pack / .chupack controllers
  late final TextEditingController _chupackPathCtrl;
  final FocusNode _chupackPathFocus = FocusNode();
  List<String> _discoveredPacks = const <String>[];
  ChupackManifestSummary? _inspectedPack;
  bool _isInspectingPack = false;
  bool _isPickingIosPack = false;
  bool _isPickingAndroidPack = false;

  bool get _isIosPlatform => widget.isIosOverride ?? (!kIsWeb && Platform.isIOS);
  bool get _isAndroidPlatform =>
      widget.isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  // Page 4: Audio & Judge calibration metronome
  final OffsetCalibrationAnalyzer _calAnalyzer =
      const OffsetCalibrationAnalyzer(bpm: 120.0);
  late final Ticker _metronomeTicker;
  final Stopwatch _metronomeWatch = Stopwatch();
  bool _metronomeRunning = false;
  bool _calTargetIsJudge = false;
  int _lastBeatIdx = -1;
  double _beatPhase = 0.0;
  double _beatFlash = 0.0;
  final List<double> _tapDeltasMs = <double>[];
  CalibrationAnalysis? _calAnalysis;
  double? _lastTapDeltaMs;

  // Page 5: VFS / Kit filesystem audit
  ArcadeVfsKitInspection? _kitInspection;

  // Live CRT status line
  String _statusMessage = 'READY - SELECT ITEM WITH UP/DOWN OR 2(SERVICE), ENTER OR 1(TEST)';
  bool _statusIsError = false;

  // Diagnostic touch simulator mask for Page 3 when no coordinator is attached
  int _localDiagSliderMask = 0;
  int _localDiagAirMask = 0;

  @override
  void initState() {
    super.initState();
    _page = widget.initialPage;
    _screenFocusNode = FocusNode(debugLabel: 'arcade_test_menu_root');

    final netCfg = _netConfig;
    _iniPathCtrl = TextEditingController(
      text: netCfg.rawIniPath.isNotEmpty
          ? netCfg.rawIniPath
          : NetworkProfileManager.defaultMateSegatoolsPath,
    );
    _dnsHostCtrl = TextEditingController(text: netCfg.dnsDefault);
    _portCtrl = TextEditingController(text: netCfg.customServerPort.toString());
    _aimeDbCtrl = TextEditingController(text: netCfg.aimeDbHost);
    _keychipCtrl = TextEditingController(text: netCfg.keychipId);
    _chupackPathCtrl = TextEditingController();

    _metronomeTicker = createTicker(_onMetronomeTick);

    widget.storage.addListener(_onServiceChanged);
    widget.networkManager?.addListener(_onServiceChanged);
    widget.packManager?.addListener(_onServiceChanged);
    widget.wirelessServer?.addListener(_onServiceChanged);
    widget.inputCoordinator?.addListener(_onServiceChanged);

    _refreshDiscoveredPacks();
    _refreshKitInspection();
    _refreshMountedPackMetaIfNeeded();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _screenFocusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _stopMetronome(updateState: false);
    _metronomeTicker.dispose();

    widget.storage.removeListener(_onServiceChanged);
    widget.networkManager?.removeListener(_onServiceChanged);
    widget.packManager?.removeListener(_onServiceChanged);
    widget.wirelessServer?.removeListener(_onServiceChanged);
    widget.inputCoordinator?.removeListener(_onServiceChanged);

    _screenFocusNode.dispose();
    _scrollController.dispose();
    _iniPathCtrl.dispose();
    _dnsHostCtrl.dispose();
    _portCtrl.dispose();
    _aimeDbCtrl.dispose();
    _keychipCtrl.dispose();
    _chupackPathCtrl.dispose();
    _iniPathFocus.dispose();
    _dnsHostFocus.dispose();
    _portFocus.dispose();
    _aimeDbFocus.dispose();
    _keychipFocus.dispose();
    _chupackPathFocus.dispose();
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  SegatoolsConfig get _netConfig =>
      widget.networkManager?.config ?? widget.storage.segatoolsConfig;

  GameplaySettings get _settings => widget.storage.settings;

  bool get _anyInputFocused =>
      _iniPathFocus.hasFocus ||
      _dnsHostFocus.hasFocus ||
      _portFocus.hasFocus ||
      _aimeDbFocus.hasFocus ||
      _keychipFocus.hasFocus ||
      _chupackPathFocus.hasFocus;

  void _setStatus(String msg, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _statusMessage = msg;
      _statusIsError = isError;
    });
  }

  void _syncNetworkControllersFromConfig(SegatoolsConfig cfg) {
    if (cfg.rawIniPath.isNotEmpty) _iniPathCtrl.text = cfg.rawIniPath;
    _dnsHostCtrl.text = cfg.dnsDefault;
    _portCtrl.text = cfg.customServerPort.toString();
    _aimeDbCtrl.text = cfg.aimeDbHost;
    _keychipCtrl.text = cfg.keychipId;
  }

  void _refreshDiscoveredPacks() {
    final docsDir = widget.storage.documentsDirectoryPath;
    final androidExtDir = widget.storage.androidExternalPacksDirPath;
    final dirs = <String>[
      if (androidExtDir != null && androidExtDir.trim().isNotEmpty)
        androidExtDir.trim(),
      if (docsDir != null && docsDir.trim().isNotEmpty) docsDir.trim(),
      if (Platform.isIOS) PackUpgradeManager.defaultIosBundledPackDirPath(),
      widget.distDir,
      widget.releaseDir,
      if (widget.storage.vfsMountConfig.packDir.trim().isNotEmpty)
        widget.storage.vfsMountConfig.packDir.trim(),
    ];
    _discoveredPacks = ChupackInspector.discoverChupackCandidates(
      searchDirs: dirs,
    );
    if (_chupackPathCtrl.text.trim().isEmpty && _discoveredPacks.isNotEmpty) {
      _chupackPathCtrl.text = _discoveredPacks.first;
    }
  }

  void _refreshKitInspection() {
    final mateRoot = widget.mateRootOverride ??
        (widget.storage.vfsMountConfig.mateRoot.trim().isNotEmpty
            ? widget.storage.vfsMountConfig.mateRoot.trim()
            : 'E:/Game/mate');
    _kitInspection = ArcadeVfsKitInspection.probe(
      mateRoot: mateRoot,
      distDir: widget.distDir,
      releaseDir: widget.releaseDir,
    );
  }

  void _openPage(ArcadeTestMenuPage next) {
    if (_page == ArcadeTestMenuPage.audioCalibration &&
        next != ArcadeTestMenuPage.audioCalibration) {
      _stopMetronome(updateState: false);
    }
    setState(() {
      _page = next;
      _subSelection = 0;
      if (next == ArcadeTestMenuPage.contentPack) {
        _refreshDiscoveredPacks();
        _refreshMountedPackMetaIfNeeded();
      } else if (next == ArcadeTestMenuPage.gameAssignments) {
        _refreshKitInspection();
      }
      _statusIsError = false;
      _statusMessage = next == ArcadeTestMenuPage.root
          ? 'SYSTEM TEST MENU - SELECT ITEM'
          : '${_pageTitle(next)} - ESC TO RETURN';
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    _screenFocusNode.requestFocus();
  }

  void _exitTestMode() {
    _stopMetronome(updateState: false);
    if (widget.onExit != null) {
      widget.onExit!();
    } else {
      Navigator.maybePop(context);
    }
  }

  String _pageTitle(ArcadeTestMenuPage page) {
    return switch (page) {
      ArcadeTestMenuPage.root => 'MAIN SYSTEM MENU',
      ArcadeTestMenuPage.network => 'NETWORK / SEGATOOLS.INI',
      ArcadeTestMenuPage.contentPack => 'CONTENT PACK / .CHUPACK UPGRADE',
      ArcadeTestMenuPage.wirelessSlider => 'WIRELESS SLIDER CONTROLLER',
      ArcadeTestMenuPage.audioCalibration => 'AUDIO & JUDGE CALIBRATION',
      ArcadeTestMenuPage.gameAssignments => 'GAME ASSIGNMENTS & VFS INFO',
    };
  }

  int _subItemCount(ArcadeTestMenuPage page) {
    return switch (page) {
      ArcadeTestMenuPage.root => ArcadeTestMenuScreen.rootMenuLabels.length,
      ArcadeTestMenuPage.network => 7,
      ArcadeTestMenuPage.contentPack => 4,
      ArcadeTestMenuPage.wirelessSlider => 3,
      ArcadeTestMenuPage.audioCalibration => 5,
      ArcadeTestMenuPage.gameAssignments => 23,
    };
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;

    // Escape exits an active text field back to menu focus, or navigates back.
    if (key == LogicalKeyboardKey.escape) {
      if (_anyInputFocused) {
        _screenFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
      if (_page != ArcadeTestMenuPage.root) {
        _openPage(ArcadeTestMenuPage.root);
      } else {
        _exitTestMode();
      }
      return KeyEventResult.handled;
    }

    // Do not intercept typing keys while editing an input field.
    if (_anyInputFocused) {
      return KeyEventResult.ignored;
    }

    // Calibration metronome quick tap key
    if (_page == ArcadeTestMenuPage.audioCalibration &&
        _metronomeRunning &&
        (key == LogicalKeyboardKey.keyT || key == LogicalKeyboardKey.space)) {
      _recordCalibrationTap();
      return KeyEventResult.handled;
    }

    final isDown = key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.digit2 ||
        key == LogicalKeyboardKey.numpad2;
    final isUp = key == LogicalKeyboardKey.arrowUp;
    final isConfirm = key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.digit1 ||
        key == LogicalKeyboardKey.numpad1;
    final isLeft = key == LogicalKeyboardKey.arrowLeft;
    final isRight = key == LogicalKeyboardKey.arrowRight;

    if (isDown) {
      setState(() {
        if (_page == ArcadeTestMenuPage.root) {
          _rootSelection =
              (_rootSelection + 1) % ArcadeTestMenuScreen.rootMenuLabels.length;
        } else {
          final count = _subItemCount(_page);
          _subSelection = (_subSelection + 1) % count;
        }
      });
      return KeyEventResult.handled;
    }

    if (isUp) {
      setState(() {
        if (_page == ArcadeTestMenuPage.root) {
          final len = ArcadeTestMenuScreen.rootMenuLabels.length;
          _rootSelection = (_rootSelection - 1 + len) % len;
        } else {
          final count = _subItemCount(_page);
          _subSelection = (_subSelection - 1 + count) % count;
        }
      });
      return KeyEventResult.handled;
    }

    if (isConfirm) {
      if (_page == ArcadeTestMenuPage.root) {
        _activateRootIndex(_rootSelection);
      } else {
        _activateSubItem(_page, _subSelection);
      }
      return KeyEventResult.handled;
    }

    if (isLeft || isRight) {
      final delta = isRight ? 1 : -1;
      if (_page == ArcadeTestMenuPage.audioCalibration) {
        if (_subSelection == 0) {
          _adjustAudioOffset(delta * 5.0);
          return KeyEventResult.handled;
        } else if (_subSelection == 1) {
          _adjustJudgeOffset(delta * 5.0);
          return KeyEventResult.handled;
        }
      } else if (_page == ArcadeTestMenuPage.gameAssignments) {
        if (_subSelection == 10) {
          _toggleHiddenTouchpadMode();
        } else if (_subSelection == 11) {
          _adjustHiddenJudgeLineBottom(delta * 0.02);
        } else if (_subSelection == 12) {
          _adjustHiddenTouchHeight(delta * 0.05);
        } else if (_subSelection == 13) {
          _adjustHiddenTouchWidth(delta * 0.05);
        } else if (_subSelection == 14) {
          _adjustHiddenTouchBottom(delta * 0.02);
        } else if (_subSelection == 15) {
          _toggleHiddenTouchGuide();
        } else if (_subSelection == 16) {
          _adjustSliderHeight(delta * 0.02);
        } else if (_subSelection == 17) {
          _adjustSliderWidth(delta * 0.05);
        } else if (_subSelection == 18) {
          _adjustHighwayWidth(delta * 0.05);
        } else if (_subSelection == 19) {
          _adjustHighwayHeight(delta * 0.05);
        } else if (_subSelection == 20) {
          _adjustHighwayTilt(delta * ChuniLayoutMath.highwayTiltAngleStep);
        } else {
          _activateSubItem(_page, _subSelection);
        }
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  void _activateRootIndex(int index) {
    setState(() => _rootSelection = index);
    switch (index) {
      case 0:
        _openPage(ArcadeTestMenuPage.network);
        break;
      case 1:
        _openPage(ArcadeTestMenuPage.contentPack);
        break;
      case 2:
        _openPage(ArcadeTestMenuPage.wirelessSlider);
        break;
      case 3:
        _openPage(ArcadeTestMenuPage.audioCalibration);
        break;
      case 4:
        _openPage(ArcadeTestMenuPage.gameAssignments);
        break;
      case 5:
        _exitTestMode();
        break;
    }
  }

  void _activateSubItem(ArcadeTestMenuPage page, int idx) {
    switch (page) {
      case ArcadeTestMenuPage.root:
        break;
      case ArcadeTestMenuPage.network:
        switch (idx) {
          case 0:
            _toggleNetworkMode();
            break;
          case 1:
            _togglePlaintextHttpCompat();
            break;
          case 2:
            _autoDetectSegatools();
            break;
          case 3:
            _saveNetworkConfig();
            break;
          case 4:
            _probeServer();
            break;
          case 5:
            _syncPendingScores();
            break;
          case 6:
            _openPage(ArcadeTestMenuPage.root);
            break;
        }
        break;
      case ArcadeTestMenuPage.contentPack:
        switch (idx) {
          case 0:
            _inspectSelectedPack();
            break;
          case 1:
            _importSelectedPack();
            break;
          case 2:
            _hotReloadVfs();
            break;
          case 3:
            _openPage(ArcadeTestMenuPage.root);
            break;
        }
        break;
      case ArcadeTestMenuPage.wirelessSlider:
        switch (idx) {
          case 0:
            _toggleWirelessServer();
            break;
          case 1:
            _clearDiagnostics();
            break;
          case 2:
            _openPage(ArcadeTestMenuPage.root);
            break;
        }
        break;
      case ArcadeTestMenuPage.audioCalibration:
        switch (idx) {
          case 0:
            _adjustAudioOffset(5.0);
            break;
          case 1:
            _adjustJudgeOffset(5.0);
            break;
          case 2:
            _toggleMetronome();
            break;
          case 3:
            _applyRecommendedCalibration();
            break;
          case 4:
            _openPage(ArcadeTestMenuPage.root);
            break;
        }
        break;
      case ArcadeTestMenuPage.gameAssignments:
        switch (idx) {
          case 0:
            _togglePlayMode();
            break;
          case 1:
            _toggleDecimalConstant();
            break;
          case 2:
            _cycleFastLateMode();
            break;
          case 3:
            _cycleJudgePosition();
            break;
          case 4:
            _cycleJudgeDisplayMode();
            break;
          case 5:
            _cycleFieldInfoDisplayMode();
            break;
          case 6:
            _toggleJudgeStatsHud();
            break;
          case 7:
            _toggleAutoAir();
            break;
          case 8:
            _toggleWindowsExclusiveFullscreen();
            break;
          case 9:
            _cycleLanguage();
            break;
          case 10:
            _toggleHiddenTouchpadMode();
            break;
          case 11:
            _adjustHiddenJudgeLineBottom(0.02);
            break;
          case 12:
            _adjustHiddenTouchHeight(0.05);
            break;
          case 13:
            _adjustHiddenTouchWidth(0.05);
            break;
          case 14:
            _adjustHiddenTouchBottom(0.02);
            break;
          case 15:
            _toggleHiddenTouchGuide();
            break;
          case 16:
            _adjustSliderHeight(0.02);
            break;
          case 17:
            _adjustSliderWidth(0.05);
            break;
          case 18:
            _adjustHighwayWidth(0.05);
            break;
          case 19:
            _adjustHighwayHeight(0.05);
            break;
          case 20:
            _adjustHighwayTilt(ChuniLayoutMath.highwayTiltAngleStep);
            break;
          case 21:
            _refreshKitInspection();
            _setStatus('RE-SCANNED E:/GAME/MATE & DIST ARTIFACTS');
            break;
          case 22:
            _openPage(ArcadeTestMenuPage.root);
            break;
        }
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // Page 1 Actions: NETWORK / SEGATOOLS.INI
  // ---------------------------------------------------------------------------

  Future<void> _toggleNetworkMode() async {
    final next = _netConfig.networkSyncMode == NetworkSyncMode.offlineLocalOnly
        ? NetworkSyncMode.onlineCustomServer
        : NetworkSyncMode.offlineLocalOnly;
    if (widget.networkManager != null) {
      await widget.networkManager!.setNetworkSyncMode(next);
    } else {
      await widget.storage.updateSegatoolsConfig(
        _netConfig.copyWith(networkSyncMode: next),
      );
    }
    _setStatus(
      'NETWORK MODE -> ${next == NetworkSyncMode.onlineCustomServer ? 'ONLINE CUSTOM SERVER' : 'OFFLINE LOCAL ONLY'}',
    );
  }

  Future<void> _togglePlaintextHttpCompat() async {
    final next = !_netConfig.plaintextHttpCompat;
    if (widget.networkManager != null) {
      await widget.networkManager!.setPlaintextHttpCompat(next);
    } else {
      await widget.storage.updateSegatoolsConfig(
        _netConfig.copyWith(plaintextHttpCompat: next),
      );
    }
    _setStatus('PLAINTEXT HTTP/ZLIB COMPAT -> ${next ? 'ON' : 'OFF'}');
  }

  Future<void> _autoDetectSegatools() async {
    final detected = widget.networkManager?.detectDefaultSegatoolsPath() ??
        (File(NetworkProfileManager.defaultMateSegatoolsPath).existsSync()
            ? NetworkProfileManager.defaultMateSegatoolsPath
            : null);
    if (detected == null) {
      _setStatus(
        'SEGATOOLS.INI NOT FOUND AT ${NetworkProfileManager.defaultMateSegatoolsPath}',
        isError: true,
      );
      return;
    }
    _iniPathCtrl.text = detected;
    await _importSegatoolsFromInput();
  }

  Future<void> _importSegatoolsFromInput() async {
    final path = _iniPathCtrl.text.trim();
    if (path.isEmpty) {
      _setStatus('SEGATOOLS.INI PATH IS EMPTY', isError: true);
      return;
    }
    try {
      SegatoolsConfig imported;
      if (widget.networkManager != null) {
        imported = await widget.networkManager!.importSegatoolsFromFile(path);
      } else {
        final file = File(path);
        if (!file.existsSync()) {
          throw FileSystemException('File not found', path);
        }
        imported = SegatoolsIniCodec.parse(
          await file.readAsString(),
          rawIniPath: path,
          base: _netConfig,
        );
        await widget.storage.updateSegatoolsConfig(imported);
      }
      _syncNetworkControllersFromConfig(imported);
      _setStatus('IMPORTED SEGATOOLS.INI -> DNS=${imported.dnsDefault.isEmpty ? '(LOCAL)' : imported.dnsDefault}');
    } catch (e) {
      _setStatus('IMPORT FAILED: $e', isError: true);
    }
  }

  Future<void> _saveNetworkConfig() async {
    final parsedPort = int.tryParse(_portCtrl.text.trim()) ?? _netConfig.customServerPort;
    final next = _netConfig.copyWith(
      rawIniPath: _iniPathCtrl.text.trim(),
      dnsDefault: _dnsHostCtrl.text.trim(),
      customServerPort: parsedPort.clamp(1, 65535),
      aimeDbHost: _aimeDbCtrl.text.trim(),
      keychipId: _keychipCtrl.text.trim(),
    );
    if (widget.networkManager != null) {
      await widget.networkManager!.updateConfig(next);
    } else {
      await widget.storage.updateSegatoolsConfig(next);
    }
    _setStatus('SAVED NETWORK CONFIG (${next.dnsDefault.isEmpty ? 'LOCAL' : next.dnsDefault}:${next.customServerPort})');
  }

  Future<void> _generateAccessCode() async {
    if (widget.networkManager != null) {
      final code = await widget.networkManager!.generateAndApplyAccessCode20();
      _setStatus('GENERATED AIME ACCESS CODE: ${FelicaCardCodec.formatAccessCode20(code)}');
    } else {
      final code = FelicaCardCodec.generateAccessCode20();
      await widget.storage.updateSegatoolsConfig(_netConfig.copyWith(accessCode20: code));
      _setStatus('GENERATED AIME ACCESS CODE: ${FelicaCardCodec.formatAccessCode20(code)}');
    }
  }

  Future<void> _generateFelicaIdm() async {
    if (widget.networkManager != null) {
      final idm = await widget.networkManager!.generateAndApplyFelicaIdm();
      _setStatus('GENERATED FELICA IDM: $idm');
    } else {
      final idm = FelicaCardCodec.generateFelicaIdm();
      await widget.storage.updateSegatoolsConfig(_netConfig.copyWith(felicaIdm: idm));
      _setStatus('GENERATED FELICA IDM: $idm');
    }
  }

  Future<void> _probeServer() async {
    final mgr = widget.networkManager;
    if (mgr == null) {
      _setStatus('NETWORK MANAGER NOT ATTACHED', isError: true);
      return;
    }
    await _saveNetworkConfig();
    final res = await mgr.probeConnectivity();
    _setStatus(
      'PROBE [${res.reachable ? 'OK' : 'NG'}] ${res.latencyMs}ms - ${res.message}',
      isError: !res.reachable && !res.offlineBlocked,
    );
  }

  Future<void> _syncPendingScores() async {
    final mgr = widget.networkManager;
    if (mgr == null) {
      _setStatus('NETWORK MANAGER NOT ATTACHED', isError: true);
      return;
    }
    final report = await mgr.syncPendingScores();
    if (report.skippedOffline) {
      _setStatus('SYNC SKIPPED: OFFLINE MODE ACTIVE (0 REQUESTS)');
    } else {
      _setStatus(
        'SYNC COMPLETE: ${report.succeeded}/${report.attempted} UPLOADED (FAILED=${report.failed})',
        isError: report.failed > 0,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Page 2 Actions: CONTENT PACK / .CHUPACK UPGRADE
  // ---------------------------------------------------------------------------

  Future<void> _inspectSelectedPack([String? overridePath]) async {
    final target = (overridePath ?? _chupackPathCtrl.text).trim();
    if (overridePath != null) {
      _chupackPathCtrl.text = target;
    }
    if (target.isEmpty) {
      _setStatus('ENTER A .CHUPACK ARCHIVE OR PACK FOLDER PATH FIRST', isError: true);
      return;
    }
    setState(() => _isInspectingPack = true);
    try {
      final summary = await ChupackInspector.inspect(target);
      if (!mounted) return;
      setState(() => _inspectedPack = summary);
      _setStatus(
        'INSPECT ${summary.fileName}: ${summary.statusLabel} (${summary.versionDisplay}, ${summary.musicCount} SONGS, ${summary.entryCount} FILES)',
        isError: !summary.isValid,
      );
    } finally {
      if (mounted) setState(() => _isInspectingPack = false);
    }
  }

  Future<void> _importSelectedPack() async {
    final mgr = widget.packManager;
    if (mgr == null) {
      _setStatus('PACK UPGRADE MANAGER NOT ATTACHED', isError: true);
      return;
    }
    final target = _chupackPathCtrl.text.trim();
    if (target.isEmpty) {
      _setStatus('NO .CHUPACK PATH SPECIFIED', isError: true);
      return;
    }
    try {
      final targetFile = File(target);
      final isChupackArchive = targetFile.existsSync() &&
          target.toLowerCase().endsWith('.chupack');
      int targetSize = 0;
      if (isChupackArchive) {
        try {
          targetSize = targetFile.lengthSync();
        } catch (_) {}
      }
      final skipFullZipInspect = isChupackArchive &&
          (_isAndroidPlatform ||
              _isIosPlatform ||
              targetSize >= PackUpgradeManager.zeroCopyAutoThresholdBytes);

      if (!skipFullZipInspect) {
        final summary = await ChupackInspector.inspect(target);
        if (mounted) {
          setState(() => _inspectedPack = summary);
        }
        if (!summary.isValid) {
          _setStatus(
            'BLOCKED INVALID PACK: ${summary.errors.join(' | ')}',
            isError: true,
          );
          return;
        }
      }
      final diff = await mgr.importOrUpgradePack(
        target,
        preferZeroCopy: skipFullZipInspect ? true : null,
      );
      if (diff.validationPassed) {
        if (mgr.versionInfo != null) {
          widget.onVfsReloaded?.call(mgr.versionInfo!);
        }
        _setStatus(
          'UPGRADE OK: ${diff.beforeVersion} -> ${diff.afterVersion} (${diff.songDelta >= 0 ? '+${diff.songDelta}' : diff.songDelta} SONGS)',
        );
      } else {
        _setStatus('IMPORT REJECTED: ${diff.validationMessage}', isError: true);
      }
    } catch (e) {
      _setStatus('IMPORT ERROR: $e', isError: true);
    }
  }

  Future<void> _hotReloadVfs() async {
    final mgr = widget.packManager;
    if (mgr == null) {
      _setStatus('PACK UPGRADE MANAGER NOT ATTACHED', isError: true);
      return;
    }
    try {
      final info = await mgr.mountCurrent();
      widget.onVfsReloaded?.call(info);
      _setStatus('VFS HOT-RELOADED: ${info.versionDisplay} (${info.totalSongs} SONGS)');
    } catch (e) {
      _setStatus('VFS RELOAD FAILED: $e', isError: true);
    }
  }

  void _refreshMountedPackMetaIfNeeded() {
    final mgr = widget.packManager;
    if (mgr == null) return;
    final hasUncachedPack = mgr.activeMountedChupackPaths.any(
      (path) => mgr.packMetaForPath(path) == null,
    );
    if (hasUncachedPack) {
      unawaited(
        mgr
            .refreshMountedPackMetadata()
            .catchError((_) => <String, ChupackPackMeta>{}),
      );
    }
  }

  Future<PackUpgradeDiff> _mergePickedChupackIntoStack(
    PackUpgradeManager mgr,
    String resolvedPath, {
    required String sourceLabel,
  }) async {
    // `mountChupackZeroCopy` clears any prior uninstall-disabled mark for
    // explicitly picked archives, preserves all existing mounted layers (e.g.
    // FullLibrary.chupack), sorts the combined stack deterministically
    // (Starter < Base < Delta1 < Delta2 < Custom), and mounts in one shot.
    return mgr.mountChupackZeroCopy(
      resolvedPath,
      onStatus: (msg) => _setStatus('[$sourceLabel] $msg'),
    );
  }

  Future<void> _uninstallDeltaLayer(String deltaPath) async {
    final mgr = widget.packManager;
    if (mgr == null) {
      _setStatus('PACK UPGRADE MANAGER NOT ATTACHED', isError: true);
      return;
    }
    try {
      final diff = await mgr.uninstallDeltaLayer(
        deltaPath,
        deleteArchiveFile: false,
        onStatus: (msg) => _setStatus(msg),
      );
      if (!mounted) return;
      _refreshDiscoveredPacks();
      if (diff.validationPassed) {
        if (mgr.versionInfo != null) {
          widget.onVfsReloaded?.call(mgr.versionInfo!);
        }
        _setStatus(
          'UNINSTALLED DELTA ${p.basename(deltaPath)} -> ${diff.afterVersion} (${diff.afterSongCount} SONGS, user_data/ PRESERVED)',
        );
      } else {
        _setStatus(
          'UNINSTALL REJECTED: ${diff.validationMessage}',
          isError: true,
        );
      }
    } catch (e) {
      _setStatus('DELTA UNINSTALL ERROR: $e', isError: true);
    }
  }

  Future<void> _pickChupackFromIosFiles() async {
    if (_isPickingIosPack) return;
    final mgr = widget.packManager;
    if (mgr == null) {
      _setStatus('PACK UPGRADE MANAGER NOT ATTACHED', isError: true);
      return;
    }
    setState(() => _isPickingIosPack = true);
    _setStatus('OPENING iOS FILES PICKER (SELECT .CHUPACK)...');
    try {
      String? pickError;
      final pickedPath = widget.iosPickChupackOverride != null
          ? await widget.iosPickChupackOverride!()
          : await IosChupackPicker.pickChupackToDocuments(
              isIosOverride: widget.isIosOverride,
              onError: (err) => pickError = err,
            );
      if (!mounted) return;
      if (pickedPath == null || pickedPath.trim().isEmpty) {
        if (pickError != null) {
          _setStatus('iOS FILES PICK FAILED: $pickError', isError: true);
        } else {
          _setStatus('iOS FILES PICK CANCELLED');
        }
        return;
      }

      final resolvedPath = pickedPath.trim();
      _chupackPathCtrl.text = resolvedPath;
      _refreshDiscoveredPacks();
      _setStatus('MERGING ${p.basename(resolvedPath)} INTO MULTI-PACK STACK...');

      final diff = await _mergePickedChupackIntoStack(
        mgr,
        resolvedPath,
        sourceLabel: 'iOS FILES',
      );
      if (!mounted) return;
      _refreshDiscoveredPacks();
      if (diff.validationPassed) {
        if (mgr.versionInfo != null) {
          widget.onVfsReloaded?.call(mgr.versionInfo!);
        }
        _setStatus(
          'ZERO-COPY MOUNT OK: ${p.basename(resolvedPath)} -> ${diff.afterVersion} (${diff.afterSongCount} SONGS)',
        );
      } else {
        _setStatus(
          'ZERO-COPY MOUNT REJECTED: ${diff.validationMessage}',
          isError: true,
        );
      }
    } catch (e) {
      _setStatus('iOS PACK PICK / MOUNT ERROR: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() => _isPickingIosPack = false);
      }
    }
  }

  Future<void> _pickChupackFromAndroidFiles() async {
    if (_isPickingAndroidPack) return;
    final mgr = widget.packManager;
    if (mgr == null) {
      _setStatus('PACK UPGRADE MANAGER NOT ATTACHED', isError: true);
      return;
    }
    setState(() => _isPickingAndroidPack = true);
    _setStatus('OPENING ANDROID FILES PICKER (SELECT .CHUPACK)...');
    try {
      String? pickError;
      final pickedPath = widget.androidPickChupackOverride != null
          ? await widget.androidPickChupackOverride!()
          : await AndroidChupackPicker.pickChupackToExternalDir(
              isAndroidOverride: widget.isAndroidOverride,
              onError: (err) => pickError = err,
            );
      if (!mounted) return;
      if (pickedPath == null || pickedPath.trim().isEmpty) {
        if (pickError != null) {
          _setStatus('ANDROID FILES PICK FAILED: $pickError', isError: true);
        } else {
          _setStatus('ANDROID FILES PICK CANCELLED');
        }
        return;
      }

      final resolvedPath = pickedPath.trim();
      _chupackPathCtrl.text = resolvedPath;
      _refreshDiscoveredPacks();
      _setStatus('MERGING ${p.basename(resolvedPath)} INTO MULTI-PACK STACK...');

      final diff = await _mergePickedChupackIntoStack(
        mgr,
        resolvedPath,
        sourceLabel: 'ANDROID FILES',
      );
      if (!mounted) return;
      _refreshDiscoveredPacks();
      if (diff.validationPassed) {
        if (mgr.versionInfo != null) {
          widget.onVfsReloaded?.call(mgr.versionInfo!);
        }
        _setStatus(
          'ZERO-COPY MOUNT OK: ${p.basename(resolvedPath)} -> ${diff.afterVersion} (${diff.afterSongCount} SONGS)',
        );
      } else {
        _setStatus(
          'ZERO-COPY MOUNT REJECTED: ${diff.validationMessage}',
          isError: true,
        );
      }
    } catch (e) {
      _setStatus('ANDROID PACK PICK / MOUNT ERROR: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() => _isPickingAndroidPack = false);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Page 3 Actions: WIRELESS SLIDER CONTROLLER
  // ---------------------------------------------------------------------------

  Future<void> _toggleWirelessServer() async {
    final srv = widget.wirelessServer;
    if (srv == null) {
      _setStatus('WIRELESS CONTROLLER SERVER NOT ATTACHED', isError: true);
      return;
    }
    try {
      if (srv.isRunning) {
        await srv.stop();
        _setStatus('WIRELESS SLIDER RECEIVER STOPPED');
      } else {
        await srv.start();
        final ip = srv.localIps.isNotEmpty ? srv.localIps.first : '127.0.0.1';
        _setStatus('LISTENING ON $ip (UDP ${srv.udpPort} / WS ${srv.wsPort})');
      }
    } catch (e) {
      _setStatus('WIRELESS SERVER ERROR: $e', isError: true);
    }
  }

  void _clearDiagnostics() {
    setState(() {
      _localDiagSliderMask = 0;
      _localDiagAirMask = 0;
    });
    widget.inputCoordinator?.reset();
    _setStatus('CLEARED SLIDER & AIR DIAGNOSTIC SENSORS');
  }

  void _toggleDiagSliderCell(int cellIndex) {
    final bit = 1 << cellIndex;
    setState(() {
      _localDiagSliderMask ^= bit;
    });
    widget.inputCoordinator?.applyWirelessInput(
      sliderMask32: _localDiagSliderMask,
      airMask6: _localDiagAirMask,
    );
  }

  void _toggleDiagAirBeam(int beamIndex) {
    final bit = 1 << beamIndex;
    setState(() {
      _localDiagAirMask ^= bit;
    });
    widget.inputCoordinator?.applyWirelessInput(
      sliderMask32: _localDiagSliderMask,
      airMask6: _localDiagAirMask,
    );
  }

  // ---------------------------------------------------------------------------
  // Page 4 Actions: AUDIO & JUDGE CALIBRATION
  // ---------------------------------------------------------------------------

  Future<void> _adjustAudioOffset(double deltaMs) async {
    final next = (_settings.audioOffsetMs + deltaMs).clamp(-200.0, 200.0);
    await _applyOffsets(audioOffsetMs: next);
  }

  Future<void> _adjustJudgeOffset(double deltaMs) async {
    final next = (_settings.judgeOffsetMs + deltaMs).clamp(-100.0, 100.0);
    await _applyOffsets(judgeOffsetMs: next);
  }

  Future<void> _applyOffsets({
    double? audioOffsetMs,
    double? judgeOffsetMs,
  }) async {
    final clampedAudio = (audioOffsetMs ?? _settings.audioOffsetMs)
        .clamp(-200.0, 200.0)
        .toDouble();
    final clampedJudge = (judgeOffsetMs ?? _settings.judgeOffsetMs)
        .clamp(-100.0, 100.0)
        .toDouble();
    final updated = _settings.copyWith(
      audioOffsetMs: double.parse(clampedAudio.toStringAsFixed(1)),
      judgeOffsetMs: double.parse(clampedJudge.toStringAsFixed(1)),
    );
    await widget.storage.updateSettings(updated);
    final engine = widget.audioEngine;
    if (engine is ChuniAudioEngine) {
      engine.audioOffsetMs = updated.audioOffsetMs;
    }
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'OFFSET SAVED: AUDIO=${_fmtSignedMs(updated.audioOffsetMs)}  JUDGE=${_fmtSignedMs(updated.judgeOffsetMs)}',
    );
  }

  void _toggleMetronome() {
    if (_metronomeRunning) {
      _stopMetronome();
      _setStatus('METRONOME STOPPED');
    } else {
      _startMetronome();
      _setStatus('METRONOME 120 BPM RUNNING - TAP PAD OR PRESS SPACE/T ON BEAT');
    }
  }

  void _startMetronome() {
    _metronomeWatch
      ..reset()
      ..start();
    _lastBeatIdx = -1;
    _beatPhase = 0.0;
    _beatFlash = 0.0;
    _metronomeRunning = true;
    if (!_metronomeTicker.isActive) {
      _metronomeTicker.start();
    }
    if (mounted) setState(() {});
  }

  void _stopMetronome({bool updateState = true}) {
    _metronomeRunning = false;
    _metronomeWatch.stop();
    if (_metronomeTicker.isActive) {
      _metronomeTicker.stop();
    }
    if (updateState && mounted) setState(() {});
  }

  void _onMetronomeTick(Duration _) {
    if (!mounted || !_metronomeRunning) return;
    final elapsedMs = _metronomeWatch.elapsedMicroseconds / 1000.0;
    final periodMs = _calAnalyzer.beatPeriodMs;
    final beatFloat = elapsedMs / periodMs;
    final beatIdx = beatFloat.floor();
    final phase = beatFloat - beatIdx;

    if (beatIdx > _lastBeatIdx) {
      _lastBeatIdx = beatIdx;
      _beatFlash = 1.0;
      final engine = widget.audioEngine;
      if (engine is ChuniAudioEngine) {
        engine.playMetronomeTick(accent: beatIdx % 4 == 0);
      } else {
        engine?.triggerHitSfx(
          beatIdx % 4 == 0 ? NoteType.exTap : NoteType.tap,
          JudgeKind.justiceCritical,
        );
      }
    } else {
      _beatFlash = math.exp(-phase * 7.0);
    }

    setState(() {
      _beatPhase = phase;
    });
  }

  void _recordCalibrationTap() {
    if (!_metronomeRunning) {
      _startMetronome();
      return;
    }
    if (_tapDeltasMs.length >= 16) return;

    final nowMs = _metronomeWatch.elapsedMicroseconds / 1000.0;
    final originMs = _calTargetIsJudge ? _settings.audioOffsetMs : 0.0;
    final delta = _calAnalyzer.signedBeatErrorMs(
      tapTimeMs: nowMs,
      beatOriginMs: originMs,
    );
    _tapDeltasMs.add(delta);
    _lastTapDeltaMs = delta;

    final engine = widget.audioEngine;
    if (_calTargetIsJudge && engine is ChuniAudioEngine) {
      engine.triggerSfx(SfxKind.tap, volumeScale: 0.65);
    }

    final analysis = _calAnalyzer.analyze(_tapDeltasMs);
    setState(() {
      _calAnalysis = analysis;
      if (_tapDeltasMs.length >= 16) {
        _stopMetronome(updateState: false);
      }
    });
  }

  void _resetCalibrationSamples() {
    setState(() {
      _tapDeltasMs.clear();
      _calAnalysis = null;
      _lastTapDeltaMs = null;
    });
    _setStatus('CALIBRATION SAMPLES CLEARED');
  }

  Future<void> _applyRecommendedCalibration() async {
    final analysis = _calAnalysis;
    if (analysis == null || analysis.totalCount == 0) {
      _setStatus('NO METRONOME SAMPLES RECORDED YET', isError: true);
      return;
    }
    if (_calTargetIsJudge) {
      await _applyOffsets(
        judgeOffsetMs: analysis.recommendedOffsetMs.clamp(-100.0, 100.0),
      );
    } else {
      await _applyOffsets(
        audioOffsetMs: analysis.recommendedOffsetMs.clamp(-200.0, 200.0),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Page 5 Actions: GAME ASSIGNMENTS & VFS INFO
  // ---------------------------------------------------------------------------

  Future<void> _togglePlayMode() async {
    final next = await widget.storage.togglePlayMode();
    _setStatus(
      'PLAY MODE -> ${next == PlayMode.freePlayAllSongs ? 'FREE PLAY (ALL SONGS)' : 'CAREER PROGRESSION'}',
    );
  }

  Future<void> _toggleDecimalConstant() async {
    final updated = _settings.copyWith(
      showDecimalConstant: !_settings.showDecimalConstant,
    );
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus('DECIMAL CONSTANT DISPLAY -> ${updated.showDecimalConstant ? 'ON' : 'OFF'}');
  }

  Future<void> _cycleFastLateMode() async {
    final cur = _settings.effectiveFastLateDisplayMode;
    final next = FastLateDisplayMode
        .values[(cur.index + 1) % FastLateDisplayMode.values.length];
    final updated = _settings.copyWith(fastLateDisplayMode: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus('FAST / LATE DISPLAY -> ${next.labelEn} (${next.labelZh})');
  }

  Future<void> _cycleJudgePosition() async {
    final next = JudgePosition
        .values[(_settings.judgePosition.index + 1) % JudgePosition.values.length];
    final updated = _settings.copyWith(judgePosition: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus('JUDGE POSITION -> ${next.labelZh} (${next.labelEn})');
  }

  Future<void> _cycleJudgeDisplayMode() async {
    final next = JudgeDisplayMode.values[
        (_settings.judgeDisplayMode.index + 1) % JudgeDisplayMode.values.length];
    final updated = _settings.copyWith(judgeDisplayMode: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus('JUDGE DISPLAY -> ${next.labelEn} (${next.labelZh})');
  }

  Future<void> _cycleFieldInfoDisplayMode() async {
    final next = FieldInfoDisplayMode.values[
        (_settings.fieldInfoDisplayMode.index + 1) %
            FieldInfoDisplayMode.values.length];
    final updated = _settings.copyWith(fieldInfoDisplayMode: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus('FIELD INFO -> ${next.labelEn} (${next.labelZh})');
  }

  Future<void> _toggleJudgeStatsHud() async {
    final updated = _settings.copyWith(
      showJudgeStatsHud: !_settings.showJudgeStatsHud,
    );
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'LIVE JUDGE STATS HUD -> ${updated.showJudgeStatsHud ? 'ON' : 'OFF'}',
    );
  }

  Future<void> _toggleAutoAir() async {
    final updated = _settings.copyWith(autoAir: !_settings.autoAir);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus('AUTO AIR MODE -> ${updated.autoAir ? 'ON' : 'OFF'}');
  }

  Future<void> _toggleWindowsExclusiveFullscreen() async {
    final updated = _settings.copyWith(
      windowsExclusiveFullscreen: !_settings.windowsExclusiveFullscreen,
    );
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'WINDOWS EXCLUSIVE FULLSCREEN -> ${updated.windowsExclusiveFullscreen ? 'ON (F11 / ALT+ENTER)' : 'OFF'}',
    );
  }

  Future<void> _cycleLanguage() async {
    const langs = <String>['zh_CN', 'ja_JP', 'en_US'];
    final curIdx = langs.indexOf(_settings.languageCode);
    final nextLang = langs[(curIdx + 1) % langs.length];
    final updated = _settings.copyWith(languageCode: nextLang);
    await widget.storage.updateSettings(updated);
    if (widget.translation != null) {
      widget.translation!.languageCode = nextLang;
    }
    widget.onSettingsChanged?.call(updated);
    _setStatus('SYSTEM LANGUAGE -> ${_langDisplay(nextLang)}');
  }

  Future<void> _toggleHiddenTouchpadMode() async {
    final updated = _settings.copyWith(
      hiddenTouchpadMode: !_settings.hiddenTouchpadMode,
    );
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'TOUCHPAD MODE -> ${updated.hiddenTouchpadMode ? 'HIDDEN IMMERSIVE (0PX)' : 'CLASSIC DECK'}',
    );
  }

  Future<void> _adjustHiddenJudgeLineBottom(double delta) async {
    final next = double.parse(
      ChuniLayoutMath.clampHiddenTouchpadJudgeLineBottomRatio(
        _settings.hiddenTouchpadJudgeLineBottomRatio + delta,
      ).toStringAsFixed(2),
    );
    final updated = _settings.copyWith(hiddenTouchpadJudgeLineBottomRatio: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'HIDDEN JUDGE LINE Y -> ${(updated.hiddenTouchpadJudgeLineBottomRatio * 100).round()}%',
    );
  }

  Future<void> _adjustHiddenTouchHeight(double delta) async {
    final next = double.parse(
      ChuniLayoutMath.clampHiddenTouchpadHeightRatio(
        _settings.hiddenTouchpadHeightRatio + delta,
      ).toStringAsFixed(2),
    );
    final updated = _settings.copyWith(hiddenTouchpadHeightRatio: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'HIDDEN TOUCH HEIGHT -> ${(updated.hiddenTouchpadHeightRatio * 100).round()}%',
    );
  }

  Future<void> _adjustHiddenTouchWidth(double delta) async {
    final next = double.parse(
      ChuniLayoutMath.clampHiddenTouchpadWidthRatio(
        _settings.hiddenTouchpadWidthRatio + delta,
      ).toStringAsFixed(2),
    );
    final updated = _settings.copyWith(hiddenTouchpadWidthRatio: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'HIDDEN TOUCH WIDTH -> ${(updated.hiddenTouchpadWidthRatio * 100).round()}%',
    );
  }

  Future<void> _adjustHiddenTouchBottom(double delta) async {
    final next = double.parse(
      ChuniLayoutMath.clampHiddenTouchpadBottomOffsetRatio(
        _settings.hiddenTouchpadBottomOffsetRatio + delta,
      ).toStringAsFixed(2),
    );
    final updated = _settings.copyWith(hiddenTouchpadBottomOffsetRatio: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'HIDDEN TOUCH BOTTOM -> ${(updated.hiddenTouchpadBottomOffsetRatio * 100).round()}%',
    );
  }

  Future<void> _toggleHiddenTouchGuide() async {
    final updated = _settings.copyWith(
      showHiddenTouchpadGuide: !_settings.showHiddenTouchpadGuide,
    );
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'HIDDEN TOUCH GUIDE -> ${updated.showHiddenTouchpadGuide ? 'ON' : 'OFF'}',
    );
  }

  Future<void> _adjustSliderHeight(double delta) async {
    final next = double.parse(
      (_settings.sliderHeightRatio + delta)
          .clamp(
            ChuniLayoutMath.minSliderHeightRatio,
            ChuniLayoutMath.maxSliderHeightRatio,
          )
          .toStringAsFixed(2),
    );
    final updated = _settings.copyWith(sliderHeightRatio: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus('SLIDER HEIGHT -> ${(updated.sliderHeightRatio * 100).round()}%');
  }

  Future<void> _adjustSliderWidth(double delta) async {
    final next = double.parse(
      (_settings.sliderWidthRatio + delta)
          .clamp(
            ChuniLayoutMath.minSliderWidthRatio,
            ChuniLayoutMath.maxSliderWidthRatio,
          )
          .toStringAsFixed(2),
    );
    final updated = _settings.copyWith(sliderWidthRatio: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus('SLIDER WIDTH -> ${(updated.sliderWidthRatio * 100).round()}%');
  }

  Future<void> _adjustHighwayWidth(double delta) async {
    final next = double.parse(
      (_settings.highwayWidthRatio + delta)
          .clamp(
            ChuniLayoutMath.minHighwayWidthRatio,
            ChuniLayoutMath.maxHighwayWidthRatio,
          )
          .toStringAsFixed(2),
    );
    final updated = _settings.copyWith(highwayWidthRatio: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus('TRACK WIDTH -> ${(updated.highwayWidthRatio * 100).round()}%');
  }

  Future<void> _adjustHighwayHeight(double delta) async {
    final next = double.parse(
      (_settings.highwayHeightRatio + delta)
          .clamp(
            ChuniLayoutMath.minHighwayHeightRatio,
            ChuniLayoutMath.maxHighwayHeightRatio,
          )
          .toStringAsFixed(2),
    );
    final updated = _settings.copyWith(highwayHeightRatio: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus('TRACK HEIGHT -> ${(updated.highwayHeightRatio * 100).round()}%');
  }

  Future<void> _adjustHighwayTilt(double delta) async {
    final next = double.parse(
      (_settings.highwayTiltAngle + delta)
          .clamp(
            ChuniLayoutMath.minHighwayTiltAngle,
            ChuniLayoutMath.maxHighwayTiltAngle,
          )
          .toStringAsFixed(1),
    );
    final updated = _settings.copyWith(highwayTiltAngle: next);
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'HIGHWAY TILT -> ${updated.highwayTiltAngle.toStringAsFixed(1)}°',
    );
  }

  Future<void> _resetHighwayTiltDefault() async {
    final updated = _settings.copyWith(
      highwayTiltAngle: ChuniLayoutMath.defaultHighwayTiltAngle,
    );
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'HIGHWAY TILT RESET -> ${updated.highwayTiltAngle.toStringAsFixed(1)}° [DEFAULT]',
    );
  }

  Future<void> _setHighwayTiltArcade() async {
    final updated = _settings.copyWith(
      highwayTiltAngle: ChuniLayoutMath.authenticHighwayTiltPreset,
    );
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'HIGHWAY TILT -> ${updated.highwayTiltAngle.toStringAsFixed(1)}° [ARCADE]',
    );
  }

  Future<void> _syncTrackWidthWithSlider() async {
    final updated = _settings.copyWith(
      highwayWidthRatio: _settings.sliderWidthRatio,
    );
    await widget.storage.updateSettings(updated);
    widget.onSettingsChanged?.call(updated);
    _setStatus(
      'TRACK WIDTH SYNCED 1:1 WITH SLIDER (${(updated.highwayWidthRatio * 100).round()}%)',
    );
  }

  String _langDisplay(String code) {
    final lower = code.toLowerCase();
    if (lower.startsWith('ja')) return 'JA (ja_JP)';
    if (lower.startsWith('en')) return 'EN (en_US)';
    return 'ZH (zh_CN)';
  }

  String _fmtSignedMs(double ms) {
    final sign = ms >= 0 ? '+' : '';
    return '$sign${ms.toStringAsFixed(1)} ms';
  }

  String _fmtBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  ChupackRole? _resolveLayerRole(VfsLayerInfo layer, ChupackPackMeta? meta) {
    if (meta != null) return meta.role;
    final lowerPath = layer.path.toLowerCase();
    final lowerKind = layer.kind.toLowerCase();
    final lowerId = layer.id.toLowerCase();
    final isChupackLayer =
        lowerPath.endsWith('.chupack') || lowerKind.contains('chupack');
    if (!isChupackLayer) {
      return null;
    }
    if (lowerId.contains('starter') ||
        lowerPath.contains('starter') ||
        lowerKind.contains('starter')) {
      return ChupackRole.starter;
    }
    if (lowerId.contains('delta') ||
        lowerPath.contains('delta') ||
        lowerKind.contains('delta')) {
      return ChupackRole.delta;
    }
    return ChupackRole.base;
  }

  Color _colorForChupackRole(ChupackRole role) {
    return switch (role) {
      ChupackRole.base => ArcadeTestPalette.statusCyan,
      ChupackRole.delta => const Color(0xFFFF4FD8),
      ChupackRole.starter => ArcadeTestPalette.textMuted,
      ChupackRole.custom => ArcadeTestPalette.selectYellow,
    };
  }

  int _resolveLayerFileSize(VfsLayerInfo layer, ChupackPackMeta? meta) {
    if (meta != null && meta.fileSize > 0) return meta.fileSize;
    if (!layer.path.toLowerCase().endsWith('.chupack')) return 0;
    try {
      final f = File(layer.path);
      if (f.existsSync()) return f.lengthSync();
    } catch (_) {}
    return 0;
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _screenFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: ArcadeCrtBackdrop(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(),
                const ArcadeTestDivider(
                  color: ArcadeTestPalette.statusCyan,
                  verticalMargin: 8,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _scrollController,
                    child: _buildActivePage(),
                  ),
                ),
                const ArcadeTestDivider(verticalMargin: 6),
                _buildFooterStatus(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final vfs = widget.packManager?.versionInfo;
    final isNative = widget.packManager?.isUsingNativeFfi ?? false;
    final verTag = vfs != null
        ? 'v${vfs.verMajor}.${vfs.verMinor.toString().padLeft(2, '0')}'
        : 'v2.50';
    final songCount = vfs?.totalSongs ?? 0;
    final layerCount = vfs?.layers.length ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'CHUNITHM X-VERSE ($verTag)   SYSTEM TEST MENU',
                style: ArcadeTestTypography.style(
                  size: 16,
                  color: ArcadeTestPalette.textPrimary,
                  weight: FontWeight.w700,
                  letterSpacing: 1.0,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            ArcadeStatusBadge(
              label: isNative ? 'NATIVE FFI' : 'DART',
              color: isNative
                  ? ArcadeTestPalette.statusCyan
                  : ArcadeTestPalette.selectYellow,
            ),
          ],
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            Expanded(
              child: Text(
                'ALLS UX / CLEAN-ROOM RUNTIME',
                style: ArcadeTestTypography.style(
                  size: 12,
                  color: ArcadeTestPalette.statusCyan,
                  weight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              'ENGINE: ${isNative ? 'NATIVE FFI' : 'DART'}  |  SONGS: $songCount  |  VFS LAYERS: $layerCount',
              style: ArcadeTestTypography.style(
                size: 11,
                color: ArcadeTestPalette.textMuted,
                weight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActivePage() {
    return switch (_page) {
      ArcadeTestMenuPage.root => _buildRootPage(),
      ArcadeTestMenuPage.network => _buildNetworkPage(),
      ArcadeTestMenuPage.contentPack => _buildContentPackPage(),
      ArcadeTestMenuPage.wirelessSlider => _buildWirelessSliderPage(),
      ArcadeTestMenuPage.audioCalibration => _buildAudioCalibrationPage(),
      ArcadeTestMenuPage.gameAssignments => _buildGameAssignmentsPage(),
    };
  }

  // ---------------------------------------------------------------------------
  // Root Page
  // ---------------------------------------------------------------------------

  Widget _buildRootPage() {
    final netModeStr = _netConfig.networkSyncMode == NetworkSyncMode.onlineCustomServer
        ? 'ONLINE'
        : 'OFFLINE';
    final layersCount = widget.packManager?.orderedLayers.length ?? 0;
    final wirelessRunning = widget.wirelessServer?.isRunning ?? false;
    final playModeLabel =
        widget.storage.isFreePlayAllSongs ? 'FREE PLAY' : 'CAREER';

    final layersLabel =
        layersCount == 1 ? '1 LAYER' : '$layersCount LAYERS';
    final packsCount = _discoveredPacks.length;
    final packsLabel =
        packsCount == 1 ? '1 PACK' : '$packsCount PACKS';

    final summaries = <String>[
      '$netModeStr / Q:${widget.storage.pendingSyncQueue.length}',
      '$layersLabel / $packsLabel',
      wirelessRunning
          ? 'LISTENING (${widget.wirelessServer!.connectedClientCount})'
          : 'STOPPED',
      'AUD ${_fmtSignedMs(_settings.audioOffsetMs)} / JDG ${_fmtSignedMs(_settings.judgeOffsetMs)}',
      '$playModeLabel / ${_langDisplay(_settings.languageCode)}',
      'RETURN TO GAME',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            'MAIN MENU',
            style: ArcadeTestTypography.style(
              size: 13,
              color: ArcadeTestPalette.statusCyan,
              weight: FontWeight.w700,
              letterSpacing: 1.5,
            ),
          ),
        ),
        for (int i = 0; i < ArcadeTestMenuScreen.rootMenuLabels.length; i++)
          ArcadeMenuRow(
            key: Key('test_menu_root_item_$i'),
            label: '${i + 1}. ${ArcadeTestMenuScreen.rootMenuLabels[i]}',
            value: summaries[i],
            valueColor: i == 5
                ? ArcadeTestPalette.warningRed
                : (_rootSelection == i
                    ? ArcadeTestPalette.selectYellow
                    : ArcadeTestPalette.statusCyan),
            selected: _rootSelection == i,
            onTap: () => _activateRootIndex(i),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Page 1: NETWORK / SEGATOOLS.INI
  // ---------------------------------------------------------------------------

  Widget _buildNetworkPage() {
    final cfg = _netConfig;
    final mgr = widget.networkManager;
    final pendingCount = widget.storage.pendingSyncQueue.length;
    final probe = mgr?.lastProbeResult;
    final syncReport = mgr?.lastSyncReport;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSubPageHeader('1. NETWORK / SEGATOOLS.INI'),
        ArcadeMenuRow(
          key: const Key('test_net_mode_row'),
          label: 'NETWORK SYNC MODE',
          value: cfg.networkSyncMode == NetworkSyncMode.onlineCustomServer
              ? 'ONLINE CUSTOM SERVER'
              : 'OFFLINE LOCAL ONLY',
          valueColor: cfg.networkSyncMode == NetworkSyncMode.onlineCustomServer
              ? ArcadeTestPalette.statusCyan
              : ArcadeTestPalette.selectYellow,
          selected: _subSelection == 0,
          onTap: () {
            setState(() => _subSelection = 0);
            _toggleNetworkMode();
          },
        ),
        ArcadeMenuRow(
          key: const Key('test_net_plaintext_row'),
          label: 'PLAINTEXT HTTP / ZLIB COMPAT',
          value: cfg.plaintextHttpCompat ? 'ENABLED' : 'DISABLED',
          selected: _subSelection == 1,
          onTap: () {
            setState(() => _subSelection = 1);
            _togglePlaintextHttpCompat();
          },
        ),
        const ArcadeTestDivider(),
        ArcadeTextInputField(
          key: const Key('test_net_ini_path_input'),
          label: 'SEGATOOLS.INI PATH',
          controller: _iniPathCtrl,
          focusNode: _iniPathFocus,
          placeholder: NetworkProfileManager.defaultMateSegatoolsPath,
          onSubmitted: (_) => _importSegatoolsFromInput(),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: ArcadeTextInputField(
                key: const Key('test_net_dns_input'),
                label: '[DNS] DEFAULT HOST',
                controller: _dnsHostCtrl,
                focusNode: _dnsHostFocus,
                placeholder: '127.0.0.1 / private.server',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 1,
              child: ArcadeTextInputField(
                key: const Key('test_net_port_input'),
                label: 'PORT',
                controller: _portCtrl,
                focusNode: _portFocus,
                placeholder: '80',
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: ArcadeTextInputField(
                key: const Key('test_net_aimedb_input'),
                label: '[DNS] AIMEDB HOST',
                controller: _aimeDbCtrl,
                focusNode: _aimeDbFocus,
                placeholder: 'aimedb.local',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ArcadeTextInputField(
                key: const Key('test_net_keychip_input'),
                label: '[KEYCHIP] ID',
                controller: _keychipCtrl,
                focusNode: _keychipFocus,
                placeholder: 'A624-00000000000',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _buildKeyValueRow(
          'AIME ACCESS CODE',
          FelicaCardCodec.formatAccessCode20(cfg.accessCode20),
          ArcadeTestPalette.statusCyan,
        ),
        _buildKeyValueRow(
          'FELICA IDM (16-HEX)',
          cfg.felicaIdm,
          ArcadeTestPalette.statusCyan,
        ),
        _buildKeyValueRow(
          'PENDING OFFLINE SCORES',
          '$pendingCount RECORD(S)',
          pendingCount > 0
              ? ArcadeTestPalette.selectYellow
              : ArcadeTestPalette.textPrimary,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ArcadeActionButton(
              key: const Key('test_net_autodetect_btn'),
              label: 'AUTO-DETECT INI',
              highlighted: _subSelection == 2,
              onTap: _autoDetectSegatools,
            ),
            ArcadeActionButton(
              key: const Key('test_net_import_btn'),
              label: 'IMPORT INI',
              onTap: _importSegatoolsFromInput,
            ),
            ArcadeActionButton(
              key: const Key('test_net_save_btn'),
              label: 'SAVE CONFIG',
              highlighted: _subSelection == 3,
              onTap: _saveNetworkConfig,
            ),
            ArcadeActionButton(
              key: const Key('test_net_gen_aime_btn'),
              label: 'GEN AIME',
              onTap: _generateAccessCode,
            ),
            ArcadeActionButton(
              key: const Key('test_net_gen_felica_btn'),
              label: 'GEN FELICA',
              onTap: _generateFelicaIdm,
            ),
            ArcadeActionButton(
              key: const Key('test_net_probe_btn'),
              label: (mgr?.isProbing ?? false) ? 'PROBING...' : 'PROBE SERVER',
              highlighted: _subSelection == 4,
              enabled: !(mgr?.isProbing ?? false),
              onTap: _probeServer,
            ),
            ArcadeActionButton(
              key: const Key('test_net_sync_btn'),
              label: (mgr?.isSyncing ?? false)
                  ? 'SYNCING...'
                  : 'SYNC PENDING SCORES ($pendingCount)',
              color: ArcadeTestPalette.selectYellow,
              highlighted: _subSelection == 5,
              enabled: !(mgr?.isSyncing ?? false),
              onTap: _syncPendingScores,
            ),
          ],
        ),
        if (probe != null) ...[
          const SizedBox(height: 8),
          _buildKeyValueRow(
            'LAST PROBE',
            '${probe.reachable ? 'REACHABLE' : 'UNREACHABLE'} (${probe.latencyMs}ms) ${probe.message}',
            probe.reachable
                ? ArcadeTestPalette.okGreen
                : (probe.offlineBlocked
                    ? ArcadeTestPalette.selectYellow
                    : ArcadeTestPalette.warningRed),
          ),
        ],
        if (syncReport != null) ...[
          const SizedBox(height: 4),
          _buildKeyValueRow(
            'LAST SYNC',
            syncReport.skippedOffline
                ? 'OFFLINE SKIPPED'
                : 'OK=${syncReport.succeeded}/${syncReport.attempted} FAIL=${syncReport.failed}',
            syncReport.failed > 0
                ? ArcadeTestPalette.warningRed
                : ArcadeTestPalette.statusCyan,
          ),
        ],
        const SizedBox(height: 10),
        ArcadeMenuRow(
          key: const Key('test_page_back_row'),
          label: 'RETURN TO MAIN MENU',
          selected: _subSelection == 6,
          valueColor: ArcadeTestPalette.warningRed,
          onTap: () => _openPage(ArcadeTestMenuPage.root),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Page 2: CONTENT PACK / .CHUPACK UPGRADE
  // ---------------------------------------------------------------------------

  Widget _buildContentPackPage() {
    final mgr = widget.packManager;
    final layers = mgr?.orderedLayers ?? const <VfsLayerInfo>[];
    final progress = mgr?.progress ?? PackImportProgress.idle;
    final diff = mgr?.lastUpgradeDiff;
    final inspected = _inspectedPack;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSubPageHeader('2. CONTENT PACK / .CHUPACK UPGRADE'),
        if (mgr?.hasMissingBaseWarning() == true) ...[
          Container(
            key: const Key('test_pack_missing_base_warning'),
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: ArcadeTestPalette.selectBg,
              border: Border.all(
                color: ArcadeTestPalette.selectYellow,
                width: 1.2,
              ),
            ),
            child: Text(
              'WARNING: DELTA PACK MOUNTED WITHOUT BASE (FullLibrary.chupack) - PLACE BASE PACK IN SAME DIR FOR FULL LIBRARY & UI/AUDIO',
              style: ArcadeTestTypography.style(
                size: 11,
                color: ArcadeTestPalette.selectYellow,
                weight: FontWeight.w700,
              ),
            ),
          ),
        ],
        Text(
          'MOUNTED VFS LAYERS (HIGHEST PRIORITY FIRST):',
          style: ArcadeTestTypography.style(
            size: 12,
            color: ArcadeTestPalette.statusCyan,
            weight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        if (layers.isEmpty)
          Text(
            '  (NO VFS LAYERS MOUNTED YET)',
            style: ArcadeTestTypography.style(
              size: 12,
              color: ArcadeTestPalette.warningRed,
            ),
          )
        else
          for (final layer in layers)
            _buildMountedLayerRow(layer, mgr),
        const ArcadeTestDivider(),
        if (_isIosPlatform) ...[
          _buildKeyValueRow(
            'FILES APP',
            'ON MY iPad -> ChuniMate',
            ArcadeTestPalette.statusCyan,
          ),
          if (widget.storage.documentsDirectoryPath != null &&
              widget.storage.documentsDirectoryPath!.trim().isNotEmpty)
            _buildKeyValueRow(
              'DOCUMENTS DIR',
              widget.storage.documentsDirectoryPath!.trim(),
              ArcadeTestPalette.textMuted,
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ArcadeActionButton(
                key: const Key('test_pack_ios_pick_btn'),
                label: _isPickingIosPack
                    ? 'PICKING / STAGING .CHUPACK...'
                    : 'PICK .CHUPACK FROM iOS FILES',
                color: ArcadeTestPalette.okGreen,
                highlighted: true,
                enabled: !_isPickingIosPack && !(mgr?.isBusy ?? false),
                onTap: _pickChupackFromIosFiles,
              ),
            ],
          ),
          const ArcadeTestDivider(),
        ],
        if (_isAndroidPlatform) ...[
          _buildKeyValueRow(
            'ANDROID PACKS DIR',
            (widget.storage.androidExternalPacksDirPath != null &&
                    widget.storage.androidExternalPacksDirPath!.trim().isNotEmpty)
                ? widget.storage.androidExternalPacksDirPath!.trim()
                : 'Android/data/com.chuniport.chuniport_mobile/files/ChuniMatePacks',
            ArcadeTestPalette.statusCyan,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ArcadeActionButton(
                key: const Key('test_pack_android_pick_btn'),
                label: _isPickingAndroidPack
                    ? 'PICKING / STAGING .CHUPACK...'
                    : 'PICK .CHUPACK FROM ANDROID FILES',
                color: ArcadeTestPalette.okGreen,
                highlighted: true,
                enabled: !_isPickingAndroidPack && !(mgr?.isBusy ?? false),
                onTap: _pickChupackFromAndroidFiles,
              ),
            ],
          ),
          const ArcadeTestDivider(),
        ],
        Text(
          'DISCOVERED .CHUPACK ARCHIVES (DIST / RELEASE / PACKDIR):',
          style: ArcadeTestTypography.style(
            size: 12,
            color: ArcadeTestPalette.statusCyan,
            weight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        if (_discoveredPacks.isEmpty)
          Text(
            '  NONE FOUND (WATCHING FOR ChuniMate-Authentic-40Songs.chupack)',
            style: ArcadeTestTypography.style(
              size: 12,
              color: ArcadeTestPalette.textMuted,
            ),
          )
        else
          for (final packPath in _discoveredPacks)
            ArcadeMenuRow(
              label: p.basename(packPath),
              value: 'SELECT',
              selected: _chupackPathCtrl.text.trim() == packPath,
              onTap: () => _inspectSelectedPack(packPath),
            ),
        const SizedBox(height: 8),
        ArcadeTextInputField(
          key: const Key('test_pack_path_input'),
          label: '.CHUPACK ARCHIVE OR UPGRADE FOLDER PATH',
          controller: _chupackPathCtrl,
          focusNode: _chupackPathFocus,
          placeholder: 'E:/ChuniPort/dist/ChuniMate-Authentic-40Songs.chupack',
          onSubmitted: (_) => _inspectSelectedPack(),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ArcadeActionButton(
              key: const Key('test_pack_verify_btn'),
              label: _isInspectingPack ? 'VERIFYING...' : 'VERIFY / INSPECT MANIFEST',
              highlighted: _subSelection == 0,
              enabled: !_isInspectingPack,
              onTap: _inspectSelectedPack,
            ),
            ArcadeActionButton(
              key: const Key('test_pack_import_btn'),
              label: (mgr?.isBusy ?? false) ? 'IMPORTING...' : 'IMPORT / UPGRADE PACK',
              color: ArcadeTestPalette.selectYellow,
              highlighted: _subSelection == 1,
              enabled: !(mgr?.isBusy ?? false),
              onTap: _importSelectedPack,
            ),
            ArcadeActionButton(
              key: const Key('test_pack_reload_btn'),
              label: 'RELOAD VFS',
              highlighted: _subSelection == 2,
              enabled: !(mgr?.isBusy ?? false),
              onTap: _hotReloadVfs,
            ),
          ],
        ),
        if (progress.stage != 'idle') ...[
          const SizedBox(height: 8),
          _buildAsciiProgressBar(progress),
        ],
        if (inspected != null) ...[
          const ArcadeTestDivider(),
          Text(
            'PACK MANIFEST INSPECTION [${inspected.statusLabel}]:',
            style: ArcadeTestTypography.style(
              size: 12,
              color: inspected.isValid
                  ? ArcadeTestPalette.okGreen
                  : ArcadeTestPalette.warningRed,
              weight: FontWeight.w700,
            ),
          ),
          _buildKeyValueRow('FILE', '${inspected.fileName} (${_fmtBytes(inspected.fileSizeBytes)})', ArcadeTestPalette.textPrimary),
          _buildKeyValueRow('VERSION / KIND', '${inspected.versionDisplay} [${inspected.packKind}]', ArcadeTestPalette.statusCyan),
          _buildKeyValueRow('MANIFEST / DATA.CONF', '${inspected.hasPackManifest ? 'MANIFEST OK' : 'NO MANIFEST'} / ${inspected.hasDataConf ? 'DATA.CONF OK' : 'NO DATA.CONF'}', ArcadeTestPalette.textPrimary),
          _buildKeyValueRow('FILES / SONGS', '${inspected.entryCount} FILES (MANIFEST:${inspected.manifestFileCount}) / ${inspected.musicCount} SONGS', ArcadeTestPalette.statusCyan),
          _buildKeyValueRow(
            'SECURITY AUDIT',
            (inspected.forbiddenBinaries.isEmpty && !inspected.hasZipSlip)
                ? 'PASS (NO BINARIES / NO ZIP-SLIP)'
                : 'FAIL (BINARIES=${inspected.forbiddenBinaries.length}, ZIP-SLIP=${inspected.hasZipSlip})',
            (inspected.forbiddenBinaries.isEmpty && !inspected.hasZipSlip)
                ? ArcadeTestPalette.okGreen
                : ArcadeTestPalette.warningRed,
          ),
          for (final err in inspected.errors)
            Text(
              '  ! $err',
              style: ArcadeTestTypography.style(
                size: 12,
                color: ArcadeTestPalette.warningRed,
              ),
            ),
        ],
        if (diff != null) ...[
          const SizedBox(height: 8),
          _buildKeyValueRow(
            'LAST UPGRADE DIFF',
            '${diff.beforeVersion} -> ${diff.afterVersion} | SONGS ${diff.beforeSongCount} -> ${diff.afterSongCount} (${diff.addedSongCount > 0 || diff.updatedSongCount > 0 ? '+${diff.addedSongCount} NEW / ${diff.updatedSongCount} UPD, ' : ''}${diff.validationPassed ? 'OK' : 'FAIL'})',
            diff.validationPassed
                ? ArcadeTestPalette.okGreen
                : ArcadeTestPalette.warningRed,
          ),
        ],
        const SizedBox(height: 10),
        ArcadeMenuRow(
          key: const Key('test_page_back_row'),
          label: 'RETURN TO MAIN MENU',
          selected: _subSelection == 3,
          valueColor: ArcadeTestPalette.warningRed,
          onTap: () => _openPage(ArcadeTestMenuPage.root),
        ),
      ],
    );
  }

  Widget _buildMountedLayerRow(VfsLayerInfo layer, PackUpgradeManager? mgr) {
    final meta = mgr?.packMetaForPath(layer.path);
    final role = _resolveLayerRole(layer, meta);
    final fileSize = _resolveLayerFileSize(layer, meta);
    final versionLabel = (meta != null && meta.effectiveVersion.isNonZero)
        ? meta.effectiveVersion.versionString
        : layer.versionString;
    final sizeToken = fileSize > 0 ? ' ${_fmtBytes(fileSize)}' : '';
    final isDeltaArchive = role == ChupackRole.delta &&
        layer.path.toLowerCase().endsWith('.chupack');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (role != null) ...[
            ArcadeStatusBadge(
              label: role.badgeLabel,
              color: _colorForChupackRole(role),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              '[P${layer.priority.toString().padLeft(3, '0')}] ${layer.id} (${layer.kind}) v$versionLabel$sizeToken  SONGS:${layer.songCount}  ${layer.path}',
              style: ArcadeTestTypography.style(
                size: 12,
                color: role == ChupackRole.delta
                    ? ArcadeTestPalette.selectYellow
                    : (layer.kind.toLowerCase().contains('pack')
                        ? ArcadeTestPalette.statusCyan
                        : ArcadeTestPalette.textPrimary),
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (isDeltaArchive) ...[
            const SizedBox(width: 8),
            ArcadeActionButton(
              key: Key('test_pack_uninstall_${layer.id}'),
              label: 'UNINSTALL DELTA',
              color: ArcadeTestPalette.warningRed,
              enabled: !(mgr?.isBusy ?? false),
              onTap: () => _uninstallDeltaLayer(layer.path),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAsciiProgressBar(PackImportProgress progress) {
    const slots = 24;
    final filled = (progress.percent.clamp(0.0, 1.0) * slots).round();
    final bar = '${'#' * filled}${'.' * (slots - filled)}';
    final pct = (progress.percent * 100).round();
    return Text(
      'PROGRESS [$bar] ${pct.toString().padLeft(3)}%  ${progress.stage.toUpperCase()}  ${progress.message}',
      style: ArcadeTestTypography.style(
        size: 12,
        color: progress.stage == 'error'
            ? ArcadeTestPalette.warningRed
            : ArcadeTestPalette.selectYellow,
      ),
      overflow: TextOverflow.ellipsis,
    );
  }

  // ---------------------------------------------------------------------------
  // Page 3: WIRELESS SLIDER CONTROLLER
  // ---------------------------------------------------------------------------

  Widget _buildWirelessSliderPage() {
    final srv = widget.wirelessServer;
    final coord = widget.inputCoordinator;
    final running = srv?.isRunning ?? false;
    final ips = (srv != null && srv.localIps.isNotEmpty)
        ? srv.localIps.join(', ')
        : '127.0.0.1';

    final combinedSliderMask = (srv?.latestSliderMask32 ?? 0) |
        (coord?.slider.currentSliderMask32() ?? 0) |
        _localDiagSliderMask;
    final combinedAirMask = (srv?.latestAirMask6 ?? 0) |
        (coord?.air.currentAirMask6() ?? 0) |
        _localDiagAirMask;
    final airMotion = coord?.air.currentAirMotion() ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSubPageHeader('3. WIRELESS SLIDER CONTROLLER'),
        ArcadeMenuRow(
          key: const Key('test_wireless_toggle_row'),
          label: 'WI-FI SLIDER RECEIVER (WS / UDP)',
          value: running ? 'RUNNING [STOP]' : 'STOPPED [START]',
          valueColor: running
              ? ArcadeTestPalette.okGreen
              : ArcadeTestPalette.warningRed,
          selected: _subSelection == 0,
          onTap: () {
            setState(() => _subSelection = 0);
            _toggleWirelessServer();
          },
        ),
        const SizedBox(height: 6),
        _buildKeyValueRow('LOCAL LAN IP', ips, ArcadeTestPalette.statusCyan),
        _buildKeyValueRow(
          'PORTS (WS / UDP)',
          'WS:${srv?.wsPort ?? BrokenithmCodec.defaultWsPort}  /  UDP:${srv?.udpPort ?? BrokenithmCodec.defaultUdpPort}',
          ArcadeTestPalette.textPrimary,
        ),
        _buildKeyValueRow(
          'CONNECTED CLIENTS',
          '${srv?.connectedClientCount ?? 0} (WS:${srv?.wsClientCount ?? 0}  UDP:${srv?.udpPeerCount ?? 0})',
          (srv?.connectedClientCount ?? 0) > 0
              ? ArcadeTestPalette.okGreen
              : ArcadeTestPalette.textMuted,
        ),
        _buildKeyValueRow(
          'TELEMETRY',
          'RX:${srv?.packetsReceived ?? 0}  RATE:${(srv?.incomingHz ?? 0).toStringAsFixed(0)}Hz  LOST:${srv?.lostPackets ?? 0}  RECOVERED:${srv?.recoveredTapPulses ?? 0}',
          ArcadeTestPalette.statusCyan,
        ),
        const ArcadeTestDivider(),
        Text(
          'LIVE 6-BEAM AIR INFRARED MONITOR (TAP BEAM TO TEST):',
          style: ArcadeTestTypography.style(
            size: 12,
            color: ArcadeTestPalette.statusCyan,
            weight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (int beam = 0; beam < 6; beam++)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: beam < 5 ? 4 : 0),
                  child: GestureDetector(
                    key: Key('test_air_beam_$beam'),
                    onTap: () => _toggleDiagAirBeam(beam),
                    child: Container(
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: (combinedAirMask & (1 << beam)) != 0
                            ? ArcadeTestPalette.statusCyan
                            : ArcadeTestPalette.panelFill,
                        border: Border.all(
                          color: (combinedAirMask & (1 << beam)) != 0
                              ? ArcadeTestPalette.selectYellow
                              : ArcadeTestPalette.borderDim,
                        ),
                      ),
                      child: Text(
                        'IR${beam + 1}',
                        style: ArcadeTestTypography.style(
                          size: 11,
                          color: (combinedAirMask & (1 << beam)) != 0
                              ? ArcadeTestPalette.backdrop
                              : ArcadeTestPalette.textMuted,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(width: 8),
            ArcadeStatusBadge(
              label: airMotion > 0
                  ? 'UP'
                  : (airMotion < 0 ? 'DOWN' : 'IDLE'),
              color: airMotion == 0
                  ? ArcadeTestPalette.textMuted
                  : ArcadeTestPalette.selectYellow,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'LIVE 32-CELL GROUND SLIDER MONITOR (16 LANES x 2 ROWS - TAP CELL TO TEST):',
          style: ArcadeTestTypography.style(
            size: 12,
            color: ArcadeTestPalette.statusCyan,
            weight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        // Canonical LTR Column-Major layout: row 0 = TOP (even bits), row 1 = BOT (odd bits)
        for (int row = 0; row < 2; row++) ...[
          Row(
            children: [
              SizedBox(
                width: 34,
                child: Text(
                  row == 0 ? 'TOP' : 'BOT',
                  style: ArcadeTestTypography.style(
                    size: 10,
                    color: ArcadeTestPalette.textMuted,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
              for (int lane = 0; lane < 16; lane++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(1),
                    child: _buildSliderDiagCell(
                      cellIndex: lane * 2 + row,
                      lane: lane,
                      active: (combinedSliderMask & (1 << (lane * 2 + row))) != 0,
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 6),
        Text(
          'SLIDER MASK32: 0x${combinedSliderMask.toRadixString(16).toUpperCase().padLeft(8, '0')}   AIR MASK6: 0x${combinedAirMask.toRadixString(16).toUpperCase().padLeft(2, '0')}',
          style: ArcadeTestTypography.style(
            size: 11,
            color: ArcadeTestPalette.selectYellow,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ArcadeActionButton(
              key: const Key('test_wireless_clear_btn'),
              label: 'CLEAR DIAGNOSTIC SENSORS',
              highlighted: _subSelection == 1,
              onTap: _clearDiagnostics,
            ),
          ],
        ),
        const SizedBox(height: 10),
        ArcadeMenuRow(
          key: const Key('test_page_back_row'),
          label: 'RETURN TO MAIN MENU',
          selected: _subSelection == 2,
          valueColor: ArcadeTestPalette.warningRed,
          onTap: () => _openPage(ArcadeTestMenuPage.root),
        ),
      ],
    );
  }

  Widget _buildSliderDiagCell({
    required int cellIndex,
    required int lane,
    required bool active,
  }) {
    return GestureDetector(
      key: Key('test_slider_cell_$cellIndex'),
      onTap: () => _toggleDiagSliderCell(cellIndex),
      child: Container(
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active
              ? ArcadeTestPalette.selectYellow
              : ArcadeTestPalette.panelFill,
          border: Border.all(
            color: active
                ? ArcadeTestPalette.textPrimary
                : ArcadeTestPalette.borderDim,
          ),
        ),
        child: Text(
          '${lane + 1}',
          style: ArcadeTestTypography.style(
            size: 10,
            color: active
                ? ArcadeTestPalette.backdrop
                : ArcadeTestPalette.textMuted,
            weight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Page 4: AUDIO & JUDGE CALIBRATION
  // ---------------------------------------------------------------------------

  Widget _buildAudioCalibrationPage() {
    final engine = widget.audioEngine is ChuniAudioEngine
        ? widget.audioEngine as ChuniAudioEngine
        : null;
    final hwLatency = engine?.clockPll.config.hardwareLatencyMs ?? 0.0;
    final hwBackend = engine == null
        ? 'UNATTACHED'
        : (engine.isHardwareAudioAvailable
            ? 'HARDWARE AUDIO'
            : 'SOFTWARE CLOCK');
    final pllPhase = engine?.clockPll.phase.name.toUpperCase() ?? 'N/A';
    final hardSyncs = engine?.clockPll.hardSyncCount ?? 0;
    final analysis = _calAnalysis;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSubPageHeader('4. AUDIO & JUDGE CALIBRATION'),
        ArcadeMenuRow(
          key: const Key('test_cal_audio_row'),
          label: 'AUDIO OFFSET (-200 .. +200 MS)',
          value: _fmtSignedMs(_settings.audioOffsetMs),
          selected: _subSelection == 0,
          onTap: () => setState(() => _subSelection = 0),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 34, bottom: 6),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ArcadeActionButton(
                key: const Key('test_audio_minus10'),
                label: '-10',
                onTap: () => _adjustAudioOffset(-10),
              ),
              ArcadeActionButton(
                key: const Key('test_audio_minus1'),
                label: '-1',
                onTap: () => _adjustAudioOffset(-1),
              ),
              ArcadeActionButton(
                key: const Key('test_audio_reset'),
                label: '0.0',
                onTap: () => _applyOffsets(audioOffsetMs: 0.0),
              ),
              ArcadeActionButton(
                key: const Key('test_audio_plus1'),
                label: '+1',
                onTap: () => _adjustAudioOffset(1),
              ),
              ArcadeActionButton(
                key: const Key('test_audio_plus10'),
                label: '+10',
                onTap: () => _adjustAudioOffset(10),
              ),
            ],
          ),
        ),
        ArcadeMenuRow(
          key: const Key('test_cal_judge_row'),
          label: 'JUDGE OFFSET (-100 .. +100 MS)',
          value: _fmtSignedMs(_settings.judgeOffsetMs),
          selected: _subSelection == 1,
          onTap: () => setState(() => _subSelection = 1),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 34, bottom: 6),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ArcadeActionButton(
                key: const Key('test_judge_minus10'),
                label: '-10',
                onTap: () => _adjustJudgeOffset(-10),
              ),
              ArcadeActionButton(
                key: const Key('test_judge_minus1'),
                label: '-1',
                onTap: () => _adjustJudgeOffset(-1),
              ),
              ArcadeActionButton(
                key: const Key('test_judge_reset'),
                label: '0.0',
                onTap: () => _applyOffsets(judgeOffsetMs: 0.0),
              ),
              ArcadeActionButton(
                key: const Key('test_judge_plus1'),
                label: '+1',
                onTap: () => _adjustJudgeOffset(1),
              ),
              ArcadeActionButton(
                key: const Key('test_judge_plus10'),
                label: '+10',
                onTap: () => _adjustJudgeOffset(10),
              ),
            ],
          ),
        ),
        const ArcadeTestDivider(),
        Text(
          'HARDWARE LATENCY & PLL READOUT:',
          style: ArcadeTestTypography.style(
            size: 12,
            color: ArcadeTestPalette.statusCyan,
            weight: FontWeight.w700,
          ),
        ),
        _buildKeyValueRow('AUDIO BACKEND', hwBackend, ArcadeTestPalette.statusCyan),
        _buildKeyValueRow(
          'HW PIPELINE LATENCY',
          '${hwLatency.toStringAsFixed(1)} ms',
          ArcadeTestPalette.selectYellow,
        ),
        _buildKeyValueRow(
          'PLL PHASE / HARD SYNCS',
          '$pllPhase / $hardSyncs',
          ArcadeTestPalette.textPrimary,
        ),
        _buildKeyValueRow(
          'BGM / SFX VOLUME',
          '${(_settings.bgmVolume * 100).round()}% / ${(_settings.sfxVolume * 100).round()}%',
          ArcadeTestPalette.textPrimary,
        ),
        const ArcadeTestDivider(),
        Text(
          '120 BPM BEAT METRONOME TAP TEST (TARGET: ${_calTargetIsJudge ? 'JUDGE' : 'AUDIO'}):',
          style: ArcadeTestTypography.style(
            size: 12,
            color: ArcadeTestPalette.selectYellow,
            weight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 26,
          child: CustomPaint(
            painter: _CrtMetronomePainter(
              beatPhase: _beatPhase,
              beatFlash: _beatFlash,
              running: _metronomeRunning,
            ),
            size: const Size(double.infinity, 26),
          ),
        ),
        const SizedBox(height: 6),
        Listener(
          key: const Key('test_cal_tap_pad'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => _recordCalibrationTap(),
          child: Container(
            height: 54,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _metronomeRunning
                  ? ArcadeTestPalette.selectBg
                  : ArcadeTestPalette.panelFill,
              border: Border.all(
                color: _metronomeRunning
                    ? ArcadeTestPalette.selectYellow
                    : ArcadeTestPalette.borderDim,
                width: 1.5,
              ),
            ),
            child: Text(
              _metronomeRunning
                  ? 'TAP HERE ON THE BEAT  (${_tapDeltasMs.length}/16)  LAST: ${_lastTapDeltaMs == null ? '--' : _fmtSignedMs(_lastTapDeltaMs!)}'
                  : 'TAP HERE OR PRESS [START METRONOME] TO BEGIN 120 BPM TEST',
              style: ArcadeTestTypography.style(
                size: 12,
                color: _metronomeRunning
                    ? ArcadeTestPalette.selectYellow
                    : ArcadeTestPalette.textPrimary,
                weight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ArcadeActionButton(
              key: const Key('test_cal_metronome_btn'),
              label: _metronomeRunning ? 'STOP METRONOME' : 'START METRONOME',
              highlighted: _subSelection == 2,
              onTap: _toggleMetronome,
            ),
            ArcadeActionButton(
              key: const Key('test_cal_target_btn'),
              label: _calTargetIsJudge ? 'TARGET: JUDGE' : 'TARGET: AUDIO',
              onTap: () {
                setState(() => _calTargetIsJudge = !_calTargetIsJudge);
              },
            ),
            ArcadeActionButton(
              key: const Key('test_cal_apply_btn'),
              label: analysis == null
                  ? 'APPLY RECOMMENDED (--)'
                  : 'APPLY ${_fmtSignedMs(analysis.recommendedOffsetMs)}',
              color: ArcadeTestPalette.selectYellow,
              highlighted: _subSelection == 3,
              enabled: analysis != null && analysis.totalCount > 0,
              onTap: _applyRecommendedCalibration,
            ),
            ArcadeActionButton(
              key: const Key('test_cal_reset_samples_btn'),
              label: 'RESET SAMPLES',
              onTap: _resetCalibrationSamples,
            ),
          ],
        ),
        if (analysis != null) ...[
          const SizedBox(height: 6),
          _buildKeyValueRow(
            'ANALYSIS',
            'REC=${_fmtSignedMs(analysis.recommendedOffsetMs)}  MED=${_fmtSignedMs(analysis.medianMs)}  STD=${analysis.stdDevMs.toStringAsFixed(1)}ms  INLIERS=${analysis.inlierCount}/${analysis.totalCount}',
            ArcadeTestPalette.okGreen,
          ),
        ],
        const ArcadeTestDivider(),
        _buildStutterTelemetrySection(keyPrefix: 'cal'),
        const SizedBox(height: 10),
        ArcadeMenuRow(
          key: const Key('test_page_back_row'),
          label: 'RETURN TO MAIN MENU',
          selected: _subSelection == 4,
          valueColor: ArcadeTestPalette.warningRed,
          onTap: () => _openPage(ArcadeTestMenuPage.root),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Page 5: GAME ASSIGNMENTS & VFS INFO
  // ---------------------------------------------------------------------------

  Widget _buildGameAssignmentsPage() {
    final inspect = _kitInspection;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSubPageHeader('5. GAME ASSIGNMENTS & VFS INFO'),
        ArcadeMenuRow(
          key: const Key('test_assign_playmode_row'),
          label: 'PLAY MODE ASSIGNMENT',
          value: widget.storage.isFreePlayAllSongs
              ? 'FREE PLAY (ALL SONGS)'
              : 'CAREER PROGRESSION',
          selected: _subSelection == 0,
          onTap: () {
            setState(() => _subSelection = 0);
            _togglePlayMode();
          },
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_decimal_row'),
          label: 'DECIMAL CONSTANT DISPLAY',
          value: _settings.showDecimalConstant ? 'ON (14.8)' : 'OFF (14+)',
          selected: _subSelection == 1,
          onTap: () {
            setState(() => _subSelection = 1);
            _toggleDecimalConstant();
          },
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_fastlate_row'),
          label: 'FAST / LATE DETAIL',
          value:
              '${_settings.effectiveFastLateDisplayMode.labelEn} (${_settings.effectiveFastLateDisplayMode.labelZh})',
          selected: _subSelection == 2,
          onTap: () {
            setState(() => _subSelection = 2);
            _cycleFastLateMode();
          },
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_judge_pos_row'),
          label: 'JUDGE POSITION (地/下/中/上/天)',
          value:
              '${_settings.judgePosition.labelZh} (${_settings.judgePosition.labelEn})',
          selected: _subSelection == 3,
          onTap: () {
            setState(() => _subSelection = 3);
            _cycleJudgePosition();
          },
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_judge_disp_row'),
          label: 'JUDGE DISPLAY FILTER',
          value:
              '${_settings.judgeDisplayMode.labelEn} (${_settings.judgeDisplayMode.labelZh})',
          selected: _subSelection == 4,
          onTap: () {
            setState(() => _subSelection = 4);
            _cycleJudgeDisplayMode();
          },
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_field_info_row'),
          label: 'FIELD INFO DISPLAY',
          value:
              '${_settings.fieldInfoDisplayMode.labelEn} (${_settings.fieldInfoDisplayMode.labelZh})',
          selected: _subSelection == 5,
          onTap: () {
            setState(() => _subSelection = 5);
            _cycleFieldInfoDisplayMode();
          },
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_judge_stats_hud_row'),
          label: 'LIVE JUDGE STATS HUD (JC/J/A/M)',
          value: _settings.showJudgeStatsHud ? 'ON' : 'OFF',
          valueColor: _settings.showJudgeStatsHud
              ? ArcadeTestPalette.okGreen
              : ArcadeTestPalette.textMuted,
          selected: _subSelection == 6,
          onTap: () {
            setState(() => _subSelection = 6);
            _toggleJudgeStatsHud();
          },
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_auto_air_row'),
          label: 'AUTO AIR MODE',
          value: _settings.autoAir ? 'ON' : 'OFF',
          valueColor: _settings.autoAir
              ? ArcadeTestPalette.okGreen
              : ArcadeTestPalette.textMuted,
          selected: _subSelection == 7,
          onTap: () {
            setState(() => _subSelection = 7);
            _toggleAutoAir();
          },
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_win_fullscreen_row'),
          label: 'WINDOWS EXCLUSIVE FULLSCREEN (F11 / ALT+ENTER)',
          value: _settings.windowsExclusiveFullscreen ? 'ON' : 'OFF',
          valueColor: _settings.windowsExclusiveFullscreen
              ? ArcadeTestPalette.selectYellow
              : ArcadeTestPalette.textMuted,
          selected: _subSelection == 8,
          onTap: () {
            setState(() => _subSelection = 8);
            _toggleWindowsExclusiveFullscreen();
          },
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_lang_row'),
          label: 'DISPLAY LANGUAGE (ZH / JA / EN)',
          value: _langDisplay(_settings.languageCode),
          selected: _subSelection == 9,
          onTap: () {
            setState(() => _subSelection = 9);
            _cycleLanguage();
          },
        ),
        const ArcadeTestDivider(),
        Text(
          'SLIDER & HIGHWAY LAYOUT SCALE (LEFT/RIGHT OR BUTTONS):',
          style: ArcadeTestTypography.style(
            size: 12,
            color: ArcadeTestPalette.selectYellow,
            weight: FontWeight.w700,
          ),
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_hidden_touchpad_row'),
          label: 'TOUCHPAD MODE (DECK / HIDDEN)',
          value: _settings.hiddenTouchpadMode
              ? 'HIDDEN IMMERSIVE (0PX)'
              : 'CLASSIC DECK',
          valueColor: _settings.hiddenTouchpadMode
              ? ArcadeTestPalette.statusCyan
              : ArcadeTestPalette.textPrimary,
          selected: _subSelection == 10,
          onTap: () {
            setState(() => _subSelection = 10);
            _toggleHiddenTouchpadMode();
          },
        ),
        if (_settings.hiddenTouchpadMode) ...[
          ArcadeMenuRow(
            key: const Key('test_assign_hidden_judge_line_row'),
            label: 'HIDDEN JUDGE LINE Y (6% .. 35%)',
            value:
                '${(_settings.hiddenTouchpadJudgeLineBottomRatio * 100).round()}%',
            selected: _subSelection == 11,
            onTap: () => setState(() => _subSelection = 11),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 34, bottom: 4),
            child: Wrap(
              spacing: 6,
              children: [
                ArcadeActionButton(
                  key: const Key('test_hidden_judge_line_minus'),
                  label: '-2%',
                  onTap: () => _adjustHiddenJudgeLineBottom(-0.02),
                ),
                ArcadeActionButton(
                  key: const Key('test_hidden_judge_line_default'),
                  label: '12%',
                  onTap: () => _adjustHiddenJudgeLineBottom(
                    ChuniLayoutMath.defaultHiddenTouchpadJudgeLineBottomRatio -
                        _settings.hiddenTouchpadJudgeLineBottomRatio,
                  ),
                ),
                ArcadeActionButton(
                  key: const Key('test_hidden_judge_line_plus'),
                  label: '+2%',
                  onTap: () => _adjustHiddenJudgeLineBottom(0.02),
                ),
              ],
            ),
          ),
          ArcadeMenuRow(
            key: const Key('test_assign_hidden_touch_height_row'),
            label: 'HIDDEN TOUCH HEIGHT (15% .. 85%)',
            value: '${(_settings.hiddenTouchpadHeightRatio * 100).round()}%',
            selected: _subSelection == 12,
            onTap: () => setState(() => _subSelection = 12),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 34, bottom: 4),
            child: Wrap(
              spacing: 6,
              children: [
                ArcadeActionButton(
                  key: const Key('test_hidden_touch_height_minus'),
                  label: '-5%',
                  onTap: () => _adjustHiddenTouchHeight(-0.05),
                ),
                ArcadeActionButton(
                  key: const Key('test_hidden_touch_height_default'),
                  label: '38%',
                  onTap: () => _adjustHiddenTouchHeight(
                    ChuniLayoutMath.defaultHiddenTouchpadHeightRatio -
                        _settings.hiddenTouchpadHeightRatio,
                  ),
                ),
                ArcadeActionButton(
                  key: const Key('test_hidden_touch_height_plus'),
                  label: '+5%',
                  onTap: () => _adjustHiddenTouchHeight(0.05),
                ),
              ],
            ),
          ),
          ArcadeMenuRow(
            key: const Key('test_assign_hidden_touch_width_row'),
            label: 'HIDDEN TOUCH WIDTH (50% .. 100%)',
            value: '${(_settings.hiddenTouchpadWidthRatio * 100).round()}%',
            selected: _subSelection == 13,
            onTap: () => setState(() => _subSelection = 13),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 34, bottom: 4),
            child: Wrap(
              spacing: 6,
              children: [
                ArcadeActionButton(
                  key: const Key('test_hidden_touch_width_minus'),
                  label: '-5%',
                  onTap: () => _adjustHiddenTouchWidth(-0.05),
                ),
                ArcadeActionButton(
                  key: const Key('test_hidden_touch_width_default'),
                  label: '100%',
                  onTap: () => _adjustHiddenTouchWidth(
                    ChuniLayoutMath.defaultHiddenTouchpadWidthRatio -
                        _settings.hiddenTouchpadWidthRatio,
                  ),
                ),
                ArcadeActionButton(
                  key: const Key('test_hidden_touch_width_plus'),
                  label: '+5%',
                  onTap: () => _adjustHiddenTouchWidth(0.05),
                ),
              ],
            ),
          ),
          ArcadeMenuRow(
            key: const Key('test_assign_hidden_touch_bottom_row'),
            label: 'HIDDEN TOUCH BOTTOM (0% .. 30%)',
            value:
                '${(_settings.hiddenTouchpadBottomOffsetRatio * 100).round()}%',
            selected: _subSelection == 14,
            onTap: () => setState(() => _subSelection = 14),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 34, bottom: 4),
            child: Wrap(
              spacing: 6,
              children: [
                ArcadeActionButton(
                  key: const Key('test_hidden_touch_bottom_minus'),
                  label: '-2%',
                  onTap: () => _adjustHiddenTouchBottom(-0.02),
                ),
                ArcadeActionButton(
                  key: const Key('test_hidden_touch_bottom_default'),
                  label: '0%',
                  onTap: () => _adjustHiddenTouchBottom(
                    ChuniLayoutMath.defaultHiddenTouchpadBottomOffsetRatio -
                        _settings.hiddenTouchpadBottomOffsetRatio,
                  ),
                ),
                ArcadeActionButton(
                  key: const Key('test_hidden_touch_bottom_plus'),
                  label: '+2%',
                  onTap: () => _adjustHiddenTouchBottom(0.02),
                ),
              ],
            ),
          ),
          ArcadeMenuRow(
            key: const Key('test_assign_hidden_touch_guide_row'),
            label: 'HIDDEN TOUCH GUIDE OVERLAY',
            value: _settings.showHiddenTouchpadGuide ? 'ON' : 'OFF',
            valueColor: _settings.showHiddenTouchpadGuide
                ? ArcadeTestPalette.okGreen
                : ArcadeTestPalette.textMuted,
            selected: _subSelection == 15,
            onTap: () {
              setState(() => _subSelection = 15);
              _toggleHiddenTouchGuide();
            },
          ),
        ],
        ArcadeMenuRow(
          key: const Key('test_assign_slider_height_row'),
          label: 'SLIDER HEIGHT (16% .. 44%)',
          value: '${(_settings.sliderHeightRatio * 100).round()}%',
          selected: _subSelection == 16,
          onTap: () => setState(() => _subSelection = 16),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 34, bottom: 4),
          child: Wrap(
            spacing: 6,
            children: [
              ArcadeActionButton(
                key: const Key('test_slider_height_minus'),
                label: '-2%',
                onTap: () => _adjustSliderHeight(-0.02),
              ),
              ArcadeActionButton(
                key: const Key('test_slider_height_default'),
                label: '28%',
                onTap: () => _adjustSliderHeight(
                  ChuniLayoutMath.defaultSliderHeightRatio -
                      _settings.sliderHeightRatio,
                ),
              ),
              ArcadeActionButton(
                key: const Key('test_slider_height_plus'),
                label: '+2%',
                onTap: () => _adjustSliderHeight(0.02),
              ),
            ],
          ),
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_slider_width_row'),
          label: 'SLIDER WIDTH (65% .. 100%)',
          value: '${(_settings.sliderWidthRatio * 100).round()}%',
          selected: _subSelection == 17,
          onTap: () => setState(() => _subSelection = 17),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 34, bottom: 4),
          child: Wrap(
            spacing: 6,
            children: [
              ArcadeActionButton(
                key: const Key('test_slider_width_minus'),
                label: '-5%',
                onTap: () => _adjustSliderWidth(-0.05),
              ),
              ArcadeActionButton(
                key: const Key('test_slider_width_default'),
                label: '100%',
                onTap: () => _adjustSliderWidth(
                  ChuniLayoutMath.defaultSliderWidthRatio -
                      _settings.sliderWidthRatio,
                ),
              ),
              ArcadeActionButton(
                key: const Key('test_slider_width_plus'),
                label: '+5%',
                onTap: () => _adjustSliderWidth(0.05),
              ),
            ],
          ),
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_highway_width_row'),
          label: 'TRACK WIDTH (60% .. 100%)',
          value: '${(_settings.highwayWidthRatio * 100).round()}%',
          selected: _subSelection == 18,
          onTap: () => setState(() => _subSelection = 18),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 34, bottom: 4),
          child: Wrap(
            spacing: 6,
            children: [
              ArcadeActionButton(
                key: const Key('test_highway_width_minus'),
                label: '-5%',
                onTap: () => _adjustHighwayWidth(-0.05),
              ),
              ArcadeActionButton(
                key: const Key('test_highway_width_sync'),
                label: 'SYNC 1:1',
                color: ArcadeTestPalette.selectYellow,
                onTap: _syncTrackWidthWithSlider,
              ),
              ArcadeActionButton(
                key: const Key('test_highway_width_plus'),
                label: '+5%',
                onTap: () => _adjustHighwayWidth(0.05),
              ),
            ],
          ),
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_highway_height_row'),
          label: 'TRACK HEIGHT (65% .. 115%)',
          value: '${(_settings.highwayHeightRatio * 100).round()}%',
          selected: _subSelection == 19,
          onTap: () => setState(() => _subSelection = 19),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 34, bottom: 4),
          child: Wrap(
            spacing: 6,
            children: [
              ArcadeActionButton(
                key: const Key('test_highway_height_minus'),
                label: '-5%',
                onTap: () => _adjustHighwayHeight(-0.05),
              ),
              ArcadeActionButton(
                key: const Key('test_highway_height_default'),
                label: '100%',
                onTap: () => _adjustHighwayHeight(
                  ChuniLayoutMath.defaultHighwayHeightRatio -
                      _settings.highwayHeightRatio,
                ),
              ),
              ArcadeActionButton(
                key: const Key('test_highway_height_plus'),
                label: '+5%',
                onTap: () => _adjustHighwayHeight(0.05),
              ),
            ],
          ),
        ),
        ArcadeMenuRow(
          key: const Key('test_assign_highway_tilt_row'),
          label: 'HIGHWAY TILT (13.0° .. 36.0°)',
          value:
              '${_settings.highwayTiltAngle.toStringAsFixed(1)}°${(_settings.highwayTiltAngle - ChuniLayoutMath.defaultHighwayTiltAngle).abs() < 0.05 ? ' [DEFAULT]' : ((_settings.highwayTiltAngle - ChuniLayoutMath.authenticHighwayTiltPreset).abs() < 0.05 ? ' [ARCADE]' : '')}',
          selected: _subSelection == 20,
          onTap: () => setState(() => _subSelection = 20),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 34, bottom: 4),
          child: Wrap(
            spacing: 6,
            children: [
              ArcadeActionButton(
                key: const Key('test_highway_tilt_minus'),
                label: '-0.5°',
                onTap: () =>
                    _adjustHighwayTilt(-ChuniLayoutMath.highwayTiltAngleStep),
              ),
              ArcadeActionButton(
                key: const Key('test_highway_tilt_default'),
                label: '20.5° 默认',
                color: ArcadeTestPalette.selectYellow,
                onTap: _resetHighwayTiltDefault,
              ),
              ArcadeActionButton(
                key: const Key('test_highway_tilt_arcade'),
                label: '15.8° 街机',
                onTap: _setHighwayTiltArcade,
              ),
              ArcadeActionButton(
                key: const Key('test_highway_tilt_plus'),
                label: '+0.5°',
                onTap: () =>
                    _adjustHighwayTilt(ChuniLayoutMath.highwayTiltAngleStep),
              ),
            ],
          ),
        ),
        const ArcadeTestDivider(),
        Text(
          'E:/GAME/MATE ROOT INSPECTION (READ-ONLY):',
          style: ArcadeTestTypography.style(
            size: 12,
            color: ArcadeTestPalette.statusCyan,
            weight: FontWeight.w700,
          ),
        ),
        if (inspect != null) ...[
          _buildKeyValueRow(
            'MATE ROOT',
            '${inspect.mateRoot} [${inspect.mateRootExists ? 'MOUNTED' : 'NOT FOUND'}]',
            inspect.mateRootExists
                ? ArcadeTestPalette.okGreen
                : ArcadeTestPalette.warningRed,
          ),
          _buildKeyValueRow(
            'A000 DATA.CONF',
            inspect.a000DataConfVersion ?? 'NOT FOUND',
            inspect.a000DataConfVersion != null
                ? ArcadeTestPalette.statusCyan
                : ArcadeTestPalette.textMuted,
          ),
          _buildKeyValueRow(
            'SEGATOOLS / TRANS / OPTION',
            'INI:${inspect.segatoolsIniExists ? 'OK' : 'NO'}  TRANS:${inspect.chusanTransExists ? 'OK' : 'NO'}  OPTION LAYERS:${inspect.optionLayerCount}',
            ArcadeTestPalette.textPrimary,
          ),
          const ArcadeTestDivider(),
          Text(
            'EXTRACTED AUTHENTIC KIT & DIST STATUS:',
            style: ArcadeTestTypography.style(
              size: 12,
              color: ArcadeTestPalette.statusCyan,
              weight: FontWeight.w700,
            ),
          ),
          _buildKeyValueRow(
            'extracted_ui_kit',
            inspect.extractedUiKitExists
                ? 'MOUNTED (${inspect.extractedUiFileCount} FILES, MANIFEST:${inspect.uiAtlasManifestExists ? 'OK' : 'NO'})'
                : 'NOT PRESENT (LIVE DDS/SVO/AFB FALLBACK ACTIVE)',
            inspect.extractedUiKitExists
                ? ArcadeTestPalette.okGreen
                : ArcadeTestPalette.selectYellow,
          ),
          _buildKeyValueRow(
            'extracted_audio_kit',
            inspect.extractedAudioKitExists
                ? 'MOUNTED (${inspect.extractedAudioFileCount} FILES)'
                : 'NOT PRESENT (NATIVE ACB/SYNTH FALLBACK ACTIVE)',
            inspect.extractedAudioKitExists
                ? ArcadeTestPalette.okGreen
                : ArcadeTestPalette.selectYellow,
          ),
          _buildKeyValueRow(
            'CORE READY MARKER',
            inspect.coreReadyV2Exists
                ? 'CORE_READY_V2_AUTHENTIC.json [OK]'
                : (inspect.coreReadyV1Exists
                    ? 'CORE_READY_V1.json (V2 PENDING)'
                    : 'NONE'),
            inspect.coreReadyV2Exists
                ? ArcadeTestPalette.okGreen
                : ArcadeTestPalette.selectYellow,
          ),
          _buildKeyValueRow(
            'AUTHENTIC 40-SONG PACK',
            inspect.authenticPackPath ?? 'NOT FOUND IN DIST/RELEASE',
            inspect.authenticPackPath != null
                ? ArcadeTestPalette.okGreen
                : ArcadeTestPalette.textMuted,
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            ArcadeActionButton(
              key: const Key('test_assign_rescan_btn'),
              label: 'RE-SCAN VFS & KITS',
              highlighted: _subSelection == 21,
              onTap: () {
                setState(() => _subSelection = 21);
                _refreshKitInspection();
                _setStatus('RE-SCANNED E:/GAME/MATE & DIST ARTIFACTS');
              },
            ),
          ],
        ),
        const ArcadeTestDivider(),
        _buildStutterTelemetrySection(keyPrefix: 'assign'),
        const SizedBox(height: 10),
        ArcadeMenuRow(
          key: const Key('test_page_back_row'),
          label: 'RETURN TO MAIN MENU',
          selected: _subSelection == 22,
          valueColor: ArcadeTestPalette.warningRed,
          onTap: () => _openPage(ArcadeTestMenuPage.root),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Shared Helpers
  // ---------------------------------------------------------------------------

  Widget _buildStutterTelemetrySection({required String keyPrefix}) {
    final summary = widget.perfSummaryOverride ?? GameplayPerfTelemetry.lastSummary;
    final hasData = summary != null;

    return Column(
      key: Key('test_telemetry_section_$keyPrefix'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'STUTTER & PLL CLOCK TELEMETRY (LAST SONG / READ-ONLY):',
          style: ArcadeTestTypography.style(
            size: 12,
            color: ArcadeTestPalette.statusCyan,
            weight: FontWeight.w700,
          ),
        ),
        if (!hasData) ...[
          _buildKeyValueRow(
            'LAST SONG',
            'NO GAMEPLAY RUN RECORDED YET',
            ArcadeTestPalette.textMuted,
          ),
          _buildKeyValueRow(
            'FRAMES >12.5ms / >20.0ms',
            '0 (0.00%) / 0 (0.00%)',
            ArcadeTestPalette.textMuted,
          ),
          _buildKeyValueRow(
            'PLL HARD SYNCS',
            '0',
            ArcadeTestPalette.textMuted,
          ),
          _buildKeyValueRow(
            'AUDIO STALLED',
            '0 EVENTS (0 FRAMES)',
            ArcadeTestPalette.textMuted,
          ),
          _buildKeyValueRow(
            'AUDIO ROUTE',
            'N/A',
            ArcadeTestPalette.textMuted,
          ),
        ] else ...[
          _buildKeyValueRow(
            'LAST SONG',
            '${summary.songTitle} (#${summary.musicId}, FRAMES:${summary.totalFrames}, AVG:${summary.avgFrameDtMs.toStringAsFixed(1)}ms, MAX:${summary.maxFrameDtMs.toStringAsFixed(1)}ms)',
            ArcadeTestPalette.textPrimary,
          ),
          _buildKeyValueRow(
            'FRAMES >12.5ms / >20.0ms',
            '${summary.framesOver12p5Ms} (${summary.drop12p5RatePercent.toStringAsFixed(2)}%) / ${summary.framesOver20Ms} (${summary.stutter20RatePercent.toStringAsFixed(2)}%)',
            summary.framesOver20Ms > 0
                ? ArcadeTestPalette.warningRed
                : (summary.framesOver12p5Ms > 0
                    ? ArcadeTestPalette.selectYellow
                    : ArcadeTestPalette.okGreen),
          ),
          _buildKeyValueRow(
            'PLL HARD SYNCS',
            '${summary.hardSyncCountDelta}',
            summary.hardSyncCountDelta > 0
                ? ArcadeTestPalette.selectYellow
                : ArcadeTestPalette.okGreen,
          ),
          _buildKeyValueRow(
            'AUDIO STALLED',
            '${summary.audioStallCount} EVENTS (${summary.audioStalledFrames} FRAMES)',
            summary.audioStallCount > 0
                ? ArcadeTestPalette.warningRed
                : ArcadeTestPalette.okGreen,
          ),
          _buildKeyValueRow(
            'AUDIO ROUTE',
            summary.audioRouteHint,
            ArcadeTestPalette.statusCyan,
          ),
        ],
      ],
    );
  }

  Widget _buildSubPageHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: ArcadeTestTypography.style(
                size: 14,
                color: ArcadeTestPalette.selectYellow,
                weight: FontWeight.w700,
                letterSpacing: 1.0,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ArcadeActionButton(
            key: const Key('test_header_back_btn'),
            label: 'ESC: BACK',
            color: ArcadeTestPalette.textMuted,
            onTap: () => _openPage(ArcadeTestMenuPage.root),
          ),
        ],
      ),
    );
  }

  Widget _buildKeyValueRow(String label, String value, Color valueColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 210,
            child: Text(
              label,
              style: ArcadeTestTypography.style(
                size: 12,
                color: ArcadeTestPalette.textMuted,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: ArcadeTestTypography.style(
                size: 12,
                color: valueColor,
                weight: FontWeight.w700,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooterStatus() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'STATUS: $_statusMessage',
          style: ArcadeTestTypography.style(
            size: 12,
            color: _statusIsError
                ? ArcadeTestPalette.warningRed
                : ArcadeTestPalette.statusCyan,
            weight: FontWeight.w700,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 3),
        Text(
          '[UP/DOWN or 2:SERVICE] SELECT   [ENTER/SPACE or 1:TEST] ENTER   [ESC] BACK',
          style: ArcadeTestTypography.style(
            size: 11,
            color: ArcadeTestPalette.textMuted,
          ),
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

/// Pure CRT metronome phase bar painter (zero Material widgets).
class _CrtMetronomePainter extends CustomPainter {
  const _CrtMetronomePainter({
    required this.beatPhase,
    required this.beatFlash,
    required this.running,
  });

  final double beatPhase;
  final double beatFlash;
  final bool running;

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = ArcadeTestPalette.panelFill;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final borderPaint = Paint()
      ..color = running
          ? ArcadeTestPalette.statusCyan
          : ArcadeTestPalette.borderDim
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawRect(Offset.zero & size, borderPaint);

    // Center beat line
    final centerX = size.width * 0.5;
    final centerPaint = Paint()
      ..color = running
          ? ArcadeTestPalette.selectYellow
              .withValues(alpha: (0.45 + 0.55 * beatFlash).clamp(0.0, 1.0))
          : ArcadeTestPalette.borderDim
      ..strokeWidth = 2.0 + beatFlash * 2.0;
    canvas.drawLine(
      Offset(centerX, 2),
      Offset(centerX, size.height - 2),
      centerPaint,
    );

    if (!running) return;

    // Symmetric converging sweep bars
    final dist = (1.0 - beatPhase).clamp(0.0, 1.0) * (size.width * 0.48);
    final sweepPaint = Paint()
      ..color = ArcadeTestPalette.statusCyan
      ..strokeWidth = 3.0;
    canvas.drawLine(
      Offset(centerX - dist, 4),
      Offset(centerX - dist, size.height - 4),
      sweepPaint,
    );
    canvas.drawLine(
      Offset(centerX + dist, 4),
      Offset(centerX + dist, size.height - 4),
      sweepPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _CrtMetronomePainter oldDelegate) {
    return oldDelegate.beatPhase != beatPhase ||
        oldDelegate.beatFlash != beatFlash ||
        oldDelegate.running != running;
  }
}
