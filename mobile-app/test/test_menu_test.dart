import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart'
    show
        AppBar,
        Card,
        Checkbox,
        Chip,
        Divider,
        ElevatedButton,
        FilledButton,
        IconButton,
        ListTile,
        Material,
        OutlinedButton,
        Scaffold,
        Slider,
        Switch,
        TextButton,
        TextField;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:chuniport_mobile/input/input.dart';

class _TestEngineBridge implements ChuniEngineBridge {
  _TestEngineBridge({this.nativeFfi = true});

  bool nativeFfi;
  int mountCount = 0;
  int netRequestCount = 0;
  bool upgraded = false;
  VfsVersionInfo? _info;
  List<SongEntry> _songs = _baseSongs();

  static List<SongEntry> _baseSongs() => const [
        SongEntry(
          musicId: 101,
          title: 'ALLS Test Track',
          artist: 'CleanRoom',
          genre: 'ORIGINAL',
          fumens: {
            3: ChartFumenMeta(
              diffIdx: 3,
              enabled: true,
              c2sRelPath: 'music/0101/03.c2s',
              level: 14,
              levelDecimal: 80,
            ),
          },
        ),
      ];

  @override
  VfsVersionInfo? get versionInfo => _info;

  @override
  bool get isUsingNativeFfi => nativeFfi;

  @override
  Future<VfsVersionInfo> mount({
    String? mateRoot,
    String? packDir,
    List<String>? extraLayers,
  }) async {
    mountCount++;
    final layers = <VfsLayerInfo>[
      VfsLayerInfo(
        id: 'A000',
        path: mateRoot ?? 'mock/A000',
        kind: 'baseA000',
        versionString: '2.50.0',
        songCount: 1,
        priority: 0,
      ),
    ];
    final songs = [..._baseSongs()];
    int minor = 50;

    if (upgraded) {
      minor = 60;
      layers.add(
        VfsLayerInfo(
          id: 'Authentic40',
          path: packDir ?? 'packs/authentic',
          kind: 'chupack',
          versionString: '2.60.0',
          songCount: 40,
          priority: 100,
        ),
      );
      songs.add(
        const SongEntry(
          musicId: 2040,
          title: 'Authentic Upgrade Track',
          artist: 'Arcade',
          genre: 'ORIGINAL',
          fumens: {},
          layerSource: 'Authentic40',
        ),
      );
    }

    _songs = songs;
    _info = VfsVersionInfo(
      gameName: 'CHUNITHM',
      verMajor: 2,
      verMinor: minor,
      verRelease: 0,
      totalSongs: songs.length,
      engineBackend: nativeFfi
          ? EngineBackendKind.nativeFfi
          : EngineBackendKind.dartFallback,
      loadedNativeSymbols: nativeFfi
          ? const ['chuni_vfs_mount', 'chuni_pack_import_or_upgrade']
          : const [],
      layers: layers,
    );
    return _info!;
  }

  @override
  Future<List<SongEntry>> queryCatalog({
    String? search,
    String? genre,
    String? versionTag,
    double? minConst,
    double? maxConst,
    bool includeLocked = true,
  }) async =>
      _songs;

  @override
  Future<Map<String, dynamic>> netRequest(
    SegatoolsConfig profile,
    String action,
    Map<String, dynamic> payload,
  ) async {
    netRequestCount++;
    return {
      'ok': true,
      'status': 'ok',
      'message': 'ALLS NET OK ($action)',
    };
  }

  @override
  Future<Map<String, dynamic>> importOrUpgradePack(
    String srcPath,
    String dstPackDir, {
    String? progressJsonPath,
  }) async {
    if (progressJsonPath != null) {
      await File(progressJsonPath).writeAsString(jsonEncode({
        'stage': 'completed',
        'current_file': 'music/music0001/Music.xml',
        'processed_files': 40,
        'total_files': 40,
        'percent': 100.0,
        'added_files': 40,
        'updated_files': 0,
        'unchanged_files': 0,
        'error': null,
      }));
    }
    upgraded = true;
    // Exact Rust chuni_pack_import_or_upgrade JSON schema
    return {
      'src_path': srcPath,
      'dst_pack_dir': dstPackDir,
      'previous_version': null,
      'new_version': {'name': 'CHUNITHM', 'major': 2, 'minor': 60, 'release': 0},
      'added_files': 40,
      'updated_files': 0,
      'unchanged_files': 0,
      'music_count': 40,
      'preserved_user_records': 0,
      'pack_manifest_path': p.join(dstPackDir, 'pack_manifest.json'),
    };
  }

  @override
  Future<CompiledChart> loadChart(int musicId, int diffIdx, {bool mirror = false}) =>
      throw UnimplementedError();

  @override
  Future<ChuniJudgeSession> createSession(CompiledChart chart, {Map<String, dynamic>? judgeConfig}) =>
      throw UnimplementedError();

  @override
  Future<DecodedRgbaImage?> decodeImage(String vfsRelPath) async => null;

  @override
  Future<String?> transcodeAudioToWav(int cueId, String outWavPath) async => null;

  @override
  Future<SegatoolsConfig> loadSegatools(String iniPath) async =>
      SegatoolsIniCodec.parse(await File(iniPath).readAsString(), rawIniPath: iniPath);

  @override
  void dispose() {}
}

/// Pure widgets-only test host (NO MaterialApp!) proving zero Material dependency.
Widget _wrapBareWidgetsHost(Widget child) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: MediaQuery(
      data: const MediaQueryData(size: Size(1280, 800)),
      child: child,
    ),
  );
}

void _assertZeroMaterialWidgets(WidgetTester tester) {
  expect(find.byType(AppBar), findsNothing);
  expect(find.byType(Card), findsNothing);
  expect(find.byType(ListTile), findsNothing);
  expect(find.byType(Chip), findsNothing);
  expect(find.byType(ElevatedButton), findsNothing);
  expect(find.byType(TextButton), findsNothing);
  expect(find.byType(FilledButton), findsNothing);
  expect(find.byType(OutlinedButton), findsNothing);
  expect(find.byType(IconButton), findsNothing);
  expect(find.byType(Icon), findsNothing);
  expect(find.byType(Scaffold), findsNothing);
  expect(find.byType(Material), findsNothing);
  expect(find.byType(TextField), findsNothing);
  expect(find.byType(Slider), findsNothing);
  expect(find.byType(Switch), findsNothing);
  expect(find.byType(Checkbox), findsNothing);
  expect(find.byType(Divider), findsNothing);
}

Future<File> _buildSyntheticChupack(
  Directory dir, {
  String fileName = 'ChuniMate-Authentic-40Songs.chupack',
  bool includeForbiddenDll = false,
  bool includeZipSlip = false,
  bool breakManifestFileSize = false,
  int versionMinor = 60,
}) async {
  final dataConf =
      '[Version]\nName=CHUNITHM\nVerMajor=2\nVerMinor=$versionMinor\nVerRelease=0\n';
  const musicXml = '''
<?xml version="1.0" encoding="utf-8"?>
<MusicData>
  <name><id>4001</id><str>Authentic Pack Song</str></name>
  <sortName>AUTHENTICPACK</sortName>
  <artistName><id>1</id><str>Arcade Team</str></artistName>
  <genreNames><list><StringID><id>0</id><str>ORIGINAL</str></StringID></list></genreNames>
  <releaseTagName><id>1</id><str>v2_60</str></releaseTagName>
  <jaketFile><path>jacket.dds</path></jaketFile>
  <cueFileName><id>4001</id><str>cueFile004001</str></cueFileName>
  <fumens>
    <MusicFumenData>
      <type><id>3</id><str>MASTER</str></type>
      <enable>true</enable>
      <file><path>03.c2s</path></file>
      <level>14</level>
      <levelDecimal>70</levelDecimal>
    </MusicFumenData>
  </fumens>
</MusicData>
''';

  final dataConfBytes = utf8.encode(dataConf);
  final musicXmlBytes = utf8.encode(musicXml);

  final manifest = <String, dynamic>{
    'format_version': 1,
    'pack_kind': 'full',
    'previous_version': null,
    'effective_version': {
      'name': 'CHUNITHM',
      'major': 2,
      'minor': versionMinor,
      'release': 0,
    },
    'layer_versions': {
      'A000': {'name': 'CHUNITHM', 'major': 2, 'minor': versionMinor, 'release': 0},
    },
    'generated_at_ms': 1797383436563,
    'music_count': 1,
    'files': {
      'data.conf': {
        'rel_path': 'data.conf',
        'sha256': '0000000000000000000000000000000000000000000000000000000000000000',
        'size': breakManifestFileSize ? 9999 : dataConfBytes.length,
        'source_layer': 'A000',
      },
      'music/music4001/Music.xml': {
        'rel_path': 'music/music4001/Music.xml',
        'sha256': '0000000000000000000000000000000000000000000000000000000000000000',
        'size': musicXmlBytes.length,
        'source_layer': 'A000',
      },
    },
  };
  final manifestBytes = utf8.encode(jsonEncode(manifest));

  final archive = Archive()
    ..addFile(ArchiveFile('pack_manifest.json', manifestBytes.length, manifestBytes))
    ..addFile(ArchiveFile('data.conf', dataConfBytes.length, dataConfBytes))
    ..addFile(
      ArchiveFile('music/music4001/Music.xml', musicXmlBytes.length, musicXmlBytes),
    );

  if (includeForbiddenDll) {
    final bin = utf8.encode('MZ_FAKE_BINARY');
    archive.addFile(ArchiveFile('bin/bad_hook.dll', bin.length, bin));
  }
  if (includeZipSlip) {
    final evil = utf8.encode('ESCAPE');
    archive.addFile(ArchiveFile('../escape.txt', evil.length, evil));
  }

  final encoded = ZipEncoder().encode(archive);
  final outFile = File(p.join(dir.path, fileName));
  await outFile.writeAsBytes(encoded, flush: true);
  return outFile;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('chunimate_test_menu_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Zero Material Leakage & Authentic CRT Style', () {
    testWidgets(
      'renders all 6 pages inside bare Widgets host with ZERO Material widgets',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final storage = LocalStorageService(
          storageRootOverride: tempDir,
          inMemoryOnly: true,
        );
        await storage.initialize();
        final bridge = _TestEngineBridge(nativeFfi: true);
        final netMgr = NetworkProfileManager(storage: storage, bridge: bridge);
        final packMgr = PackUpgradeManager(bridge: bridge, storage: storage);
        await packMgr.mountCurrent();
        final coordinator = ChuniInputCoordinator();
        final wireless = WirelessControllerServer(coordinator: coordinator);
        final audio = ChuniAudioEngine(enableHardwareAudio: false);
        await audio.initialize();
        final trans = ChuniTranslationLoader(initialLanguageCode: 'zh_CN');

        for (final page in ArcadeTestMenuPage.values) {
          await tester.pumpWidget(
            _wrapBareWidgetsHost(
              ArcadeTestMenuScreen(
                storage: storage,
                networkManager: netMgr,
                packManager: packMgr,
                wirelessServer: wireless,
                inputCoordinator: coordinator,
                audioEngine: audio,
                translation: trans,
                initialPage: page,
                distDir: tempDir.path,
                releaseDir: tempDir.path,
                mateRootOverride: tempDir.path,
              ),
            ),
          );
          await tester.pump();

          _assertZeroMaterialWidgets(tester);
          expect(find.textContaining('CHUNITHM X-VERSE'), findsOneWidget);
          expect(find.textContaining('SYSTEM TEST MENU'), findsOneWidget);
          expect(find.text('ALLS UX / CLEAN-ROOM RUNTIME'), findsOneWidget);
          expect(find.text('NATIVE FFI'), findsOneWidget);
          expect(find.byType(ArcadeCrtBackdrop), findsOneWidget);
        }

        netMgr.dispose();
        wireless.dispose();
        coordinator.dispose();
        audio.dispose();
      },
    );
  });

  group('Keyboard & Touch Navigation Across All SYSTEM TEST MENU Pages', () {
    testWidgets(
      'supports ArrowUp/ArrowDown/2(Service), Enter/Space/1(Test), Escape(Back), and EXIT TEST MODE',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final storage = LocalStorageService(
          storageRootOverride: tempDir,
          inMemoryOnly: true,
        );
        await storage.initialize();
        final bridge = _TestEngineBridge(nativeFfi: false);
        final packMgr = PackUpgradeManager(bridge: bridge, storage: storage);
        await packMgr.mountCurrent();
        final netMgr = NetworkProfileManager(storage: storage, bridge: bridge);
        final coordinator = ChuniInputCoordinator();
        final wireless = WirelessControllerServer(coordinator: coordinator);
        final audio = ChuniAudioEngine(enableHardwareAudio: false);
        await audio.initialize();
        final trans = ChuniTranslationLoader();

        bool exited = false;

        await tester.pumpWidget(
          _wrapBareWidgetsHost(
            ArcadeTestMenuScreen(
              storage: storage,
              networkManager: netMgr,
              packManager: packMgr,
              wirelessServer: wireless,
              inputCoordinator: coordinator,
              audioEngine: audio,
              translation: trans,
              distDir: tempDir.path,
              releaseDir: tempDir.path,
              mateRootOverride: tempDir.path,
              onExit: () => exited = true,
            ),
          ),
        );
        await tester.pump();

        expect(find.text('MAIN MENU'), findsOneWidget);
        expect(find.text('DART'), findsOneWidget);
        // Verify singular/plural grammar on root summary (1 layer, 0 packs)
        expect(find.text('1 LAYER / 0 PACKS'), findsOneWidget);

        // Press '1' (Test switch) on item 0 -> enters Page 1 (NETWORK)
        await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
        await tester.pump();
        expect(find.text('1. NETWORK / SEGATOOLS.INI'), findsOneWidget);

        // Press Escape -> returns to MAIN MENU
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.text('MAIN MENU'), findsOneWidget);

        // Press '2' (Service switch) -> moves cursor to item 1 (CONTENT PACK), Enter opens it
        await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(find.text('2. CONTENT PACK / .CHUPACK UPGRADE'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();

        // ArrowDown -> item 2 (WIRELESS SLIDER), Space opens it
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(find.text('3. WIRELESS SLIDER CONTROLLER'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();

        // Direct tap on item 3 -> AUDIO & JUDGE CALIBRATION
        await tester.tap(find.byKey(const Key('test_menu_root_item_3')));
        await tester.pump();
        expect(find.text('4. AUDIO & JUDGE CALIBRATION'), findsOneWidget);

        // Tap ESC: BACK header button -> MAIN MENU
        await tester.tap(find.byKey(const Key('test_header_back_btn')));
        await tester.pump();
        expect(find.text('MAIN MENU'), findsOneWidget);

        // Direct tap on item 4 -> GAME ASSIGNMENTS & VFS INFO
        await tester.tap(find.byKey(const Key('test_menu_root_item_4')));
        await tester.pump();
        expect(find.text('5. GAME ASSIGNMENTS & VFS INFO'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();

        // ArrowDown from item 4 -> item 5 (EXIT TEST MODE), Enter triggers onExit
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(exited, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(exited, isTrue);

        netMgr.dispose();
        wireless.dispose();
        coordinator.dispose();
        audio.dispose();
      },
    );

    testWidgets(
      'wires Network, Wireless Monitor, Audio/Judge Calibration, and Game Assignments interactively',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final storage = LocalStorageService(
          storageRootOverride: tempDir,
          inMemoryOnly: true,
        );
        await storage.initialize();
        final bridge = _TestEngineBridge(nativeFfi: true);
        final netMgr = NetworkProfileManager(storage: storage, bridge: bridge);
        final packMgr = PackUpgradeManager(bridge: bridge, storage: storage);
        await packMgr.mountCurrent();
        final coordinator = ChuniInputCoordinator();
        final wireless = WirelessControllerServer(coordinator: coordinator);
        final audio = ChuniAudioEngine(enableHardwareAudio: false);
        await audio.initialize();
        final trans = ChuniTranslationLoader(initialLanguageCode: 'zh_CN');

        // Seed 1 pending offline score
        await storage.recordPlayResult(
          const PlayResult(
            musicId: 101,
            diffIdx: 3,
            songTitle: 'ALLS Test Track',
            constant: 14.8,
            score: 1008500,
            rank: 'SSS',
            singleRating: 16.9,
            maxCombo: 500,
            totalNotes: 500,
            justiceCritical: 480,
            justice: 20,
            attack: 0,
            miss: 0,
            fastCount: 8,
            lateCount: 12,
            isFullCombo: true,
            isAllJustice: true,
            deltaHistoryMs: [],
            playedAtIso: '2026-12-16T00:00:00Z',
          ),
          enqueueIfUnsynced: true,
        );
        await netMgr.updateConfig(
          netMgr.config.copyWith(dnsDefault: 'alls.private.test'),
        );

        // 1. Page 1: NETWORK / SEGATOOLS.INI
        await tester.pumpWidget(
          _wrapBareWidgetsHost(
            ArcadeTestMenuScreen(
              storage: storage,
              networkManager: netMgr,
              packManager: packMgr,
              wirelessServer: wireless,
              inputCoordinator: coordinator,
              audioEngine: audio,
              translation: trans,
              initialPage: ArcadeTestMenuPage.network,
              distDir: tempDir.path,
              releaseDir: tempDir.path,
              mateRootOverride: tempDir.path,
            ),
          ),
        );
        await tester.pump();
        expect(netMgr.isOfflineMode, isTrue);

        await tester.tap(find.byKey(const Key('test_net_mode_row')));
        await tester.pump();
        expect(netMgr.isOnlineMode, isTrue);

        await tester.tap(find.byKey(const Key('test_net_sync_btn')));
        await tester.pump();
        expect(storage.pendingSyncQueue, isEmpty);
        expect(bridge.netRequestCount, greaterThanOrEqualTo(1));

        // 2. Page 3: WIRELESS SLIDER CONTROLLER (32-cell + 6-beam live monitor)
        await tester.tap(find.byKey(const Key('test_header_back_btn')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('test_menu_root_item_2')));
        await tester.pump();

        expect(find.byKey(const Key('test_slider_cell_0')), findsOneWidget);
        expect(find.byKey(const Key('test_slider_cell_31')), findsOneWidget);
        expect(find.byKey(const Key('test_air_beam_5')), findsOneWidget);

        await tester.tap(find.byKey(const Key('test_slider_cell_5')));
        await tester.tap(find.byKey(const Key('test_air_beam_2')));
        await tester.pump();
        expect(coordinator.slider.currentSliderMask32() & (1 << 5), isNonZero);
        expect(coordinator.air.currentAirMask6() & (1 << 2), isNonZero);

        // 3. Page 4: AUDIO & JUDGE CALIBRATION
        await tester.tap(find.byKey(const Key('test_header_back_btn')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('test_menu_root_item_3')));
        await tester.pump();

        await tester.tap(find.byKey(const Key('test_audio_plus10')));
        await tester.tap(find.byKey(const Key('test_judge_minus10')));
        await tester.pump();
        expect(storage.settings.audioOffsetMs, 10.0);
        expect(audio.audioOffsetMs, 10.0);
        expect(storage.settings.judgeOffsetMs, -10.0);

        // Start & stop metronome tap test
        await tester.tap(find.byKey(const Key('test_cal_metronome_btn')));
        await tester.pump(const Duration(milliseconds: 120));
        await tester.tap(find.byKey(const Key('test_cal_tap_pad')));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.byKey(const Key('test_cal_metronome_btn')));
        await tester.pump();
        expect(find.textContaining('ANALYSIS'), findsOneWidget);

        // 4. Page 5: GAME ASSIGNMENTS & VFS INFO
        await tester.tap(find.byKey(const Key('test_header_back_btn')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('test_menu_root_item_4')));
        await tester.pump();

        expect(storage.isFreePlayAllSongs, isTrue);
        await tester.tap(find.byKey(const Key('test_assign_playmode_row')));
        await tester.pump();
        expect(storage.isCareerProgression, isTrue);

        expect(storage.settings.showDecimalConstant, isTrue);
        await tester.tap(find.byKey(const Key('test_assign_decimal_row')));
        await tester.pump();
        expect(storage.settings.showDecimalConstant, isFalse);

        expect(storage.settings.autoAir, isFalse);
        await tester.tap(find.byKey(const Key('test_assign_auto_air_row')));
        await tester.pump();
        expect(storage.settings.autoAir, isTrue);

        expect(storage.settings.windowsExclusiveFullscreen, isFalse);
        await tester.tap(find.byKey(const Key('test_assign_win_fullscreen_row')));
        await tester.pump();
        expect(storage.settings.windowsExclusiveFullscreen, isTrue);

        expect(storage.settings.languageCode, 'zh_CN');
        await tester.tap(find.byKey(const Key('test_assign_lang_row')));
        await tester.pump();
        expect(storage.settings.languageCode, 'ja_JP');
        expect(trans.languageCode, 'ja_JP');
        await tester.tap(find.byKey(const Key('test_assign_lang_row')));
        await tester.pump();
        expect(storage.settings.languageCode, 'en_US');
        expect(trans.languageCode, 'en_US');

        // Hidden Touchpad Mode (default true) toggle & judge line height adjustment in System Test Menu
        expect(storage.settings.hiddenTouchpadMode, isTrue);
        await tester.ensureVisible(find.byKey(const Key('test_hidden_judge_line_plus')));
        await tester.tap(find.byKey(const Key('test_hidden_judge_line_plus')));
        await tester.pump();
        expect(storage.settings.hiddenTouchpadJudgeLineBottomRatio, closeTo(0.14, 0.001));
        await tester.ensureVisible(find.byKey(const Key('test_assign_hidden_touchpad_row')));
        await tester.tap(find.byKey(const Key('test_assign_hidden_touchpad_row')));
        await tester.pump();
        expect(storage.settings.hiddenTouchpadMode, isFalse);
        await tester.tap(find.byKey(const Key('test_assign_hidden_touchpad_row')));
        await tester.pump();
        expect(storage.settings.hiddenTouchpadMode, isTrue);

        // Highway Tilt calibration & 0.5° stepping + 15.8° arcade & 20.5° default reset in System Test Menu
        expect(storage.settings.highwayTiltAngle, closeTo(20.5, 0.001));
        await tester.ensureVisible(find.byKey(const Key('test_assign_highway_tilt_row')));
        expect(find.byKey(const Key('test_assign_highway_tilt_row')), findsOneWidget);
        await tester.ensureVisible(find.byKey(const Key('test_highway_tilt_plus')));
        await tester.tap(find.byKey(const Key('test_highway_tilt_plus')));
        await tester.pump();
        expect(storage.settings.highwayTiltAngle, closeTo(21.0, 0.001));
        await tester.ensureVisible(find.byKey(const Key('test_highway_tilt_minus')));
        await tester.tap(find.byKey(const Key('test_highway_tilt_minus')));
        await tester.pump();
        expect(storage.settings.highwayTiltAngle, closeTo(20.5, 0.001));
        await tester.ensureVisible(find.byKey(const Key('test_highway_tilt_arcade')));
        await tester.tap(find.byKey(const Key('test_highway_tilt_arcade')));
        await tester.pump();
        expect(storage.settings.highwayTiltAngle, closeTo(15.8, 0.001));
        await tester.ensureVisible(find.byKey(const Key('test_highway_tilt_default')));
        await tester.tap(find.byKey(const Key('test_highway_tilt_default')));
        await tester.pump();
        expect(storage.settings.highwayTiltAngle, closeTo(20.5, 0.001));

        netMgr.dispose();
        wireless.dispose();
        coordinator.dispose();
        audio.dispose();
      },
    );
  });

  group('ArcadeTestModeTrigger (F1 / 1 key + invisible 1.5s top-left corner hold)', () {
    testWidgets('triggers on F1, digit1, and 1.5s corner hold without short-tap false positives', (tester) async {
      int triggerCount = 0;

      await tester.pumpWidget(
        _wrapBareWidgetsHost(
          ArcadeTestModeTrigger(
            onEnterTestMode: () => triggerCount++,
            child: const ColoredBox(color: Color(0xFF101820)),
          ),
        ),
      );
      await tester.pump();

      // F1 shortcut
      await tester.sendKeyEvent(LogicalKeyboardKey.f1);
      await tester.pump();
      expect(triggerCount, 1);

      // Digit '1' cabinet TEST switch
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pump();
      expect(triggerCount, 2);

      // Short press (500ms) on top-left corner MUST NOT trigger
      final gesture1 = await tester.startGesture(const Offset(16, 16));
      await tester.pump(const Duration(milliseconds: 500));
      await gesture1.up();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(triggerCount, 2);

      // Full 1.5s continuous hold on top-left corner MUST trigger
      final gesture2 = await tester.startGesture(const Offset(20, 20));
      await tester.pump(const Duration(milliseconds: 1550));
      expect(triggerCount, 3);
      await gesture2.up();
      await tester.pump();
    });
  });

  group('.chupack Manifest Validation & PackUpgradeManager Compatibility', () {
    test('validates compliant .chupack and rejects forbidden binaries, zip-slip, and size mismatch', () async {
      final validPack = await _buildSyntheticChupack(tempDir);
      final okSummary = await ChupackInspector.inspect(validPack.path);
      expect(okSummary.isValid, isTrue);
      expect(okSummary.hasPackManifest, isTrue);
      expect(okSummary.hasDataConf, isTrue);
      expect(okSummary.versionDisplay, 'CHUNITHM v2.60.0');
      expect(okSummary.musicCount, 1);
      expect(okSummary.forbiddenBinaries, isEmpty);
      expect(okSummary.hasZipSlip, isFalse);

      // Discovery prioritizes Authentic pack
      final discovered = ChupackInspector.discoverChupackCandidates(
        searchDirs: [tempDir.path],
      );
      expect(discovered, contains(p.normalize(validPack.path)));

      // Forbidden DLL inside .chupack MUST fail validation
      final dllPack = await _buildSyntheticChupack(
        tempDir,
        fileName: 'forbidden_dll.chupack',
        includeForbiddenDll: true,
      );
      final dllSummary = await ChupackInspector.inspect(dllPack.path);
      expect(dllSummary.isValid, isFalse);
      expect(dllSummary.forbiddenBinaries, isNotEmpty);

      // Zip-slip path MUST fail validation
      final slipPack = await _buildSyntheticChupack(
        tempDir,
        fileName: 'zipslip.chupack',
        includeZipSlip: true,
      );
      final slipSummary = await ChupackInspector.inspect(slipPack.path);
      expect(slipSummary.isValid, isFalse);
      expect(slipSummary.hasZipSlip, isTrue);

      // Manifest size mismatch MUST fail validation
      final mismatchPack = await _buildSyntheticChupack(
        tempDir,
        fileName: 'mismatch.chupack',
        breakManifestFileSize: true,
      );
      final mismatchSummary = await ChupackInspector.inspect(mismatchPack.path);
      expect(mismatchSummary.isValid, isFalse);
      expect(mismatchSummary.sizeMismatchFiles, isNotEmpty);
    });

    test('PackUpgradeManager imports & mounts a real .chupack with Rust schema + DartFallbackEngine', () async {
      final packFile = await _buildSyntheticChupack(tempDir);
      final storage = LocalStorageService(storageRootOverride: tempDir);
      await storage.initialize();

      // 1. Test Rust snake_case progress + import result schema handling
      final progress = PackImportProgress.fromJson({
        'stage': 'extracting',
        'current_file': 'music/music4001/Music.xml',
        'processed_files': 12,
        'total_files': 40,
        'percent': 30.0,
        'error': null,
      });
      expect(progress.percent, closeTo(0.30, 0.001));
      expect(progress.processedFiles, 12);
      expect(progress.totalFiles, 40);
      expect(progress.message, contains('music/music4001/Music.xml'));

      final fakeBridge = _TestEngineBridge(nativeFfi: true);
      final packMgr = PackUpgradeManager(bridge: fakeBridge, storage: storage);
      await packMgr.mountCurrent();
      final diff = await packMgr.importOrUpgradePack(packFile.path);
      expect(diff.validationPassed, isTrue);
      expect(diff.validationMessage, contains('CHUNITHM v2.60.0'));
      expect(diff.afterVersion, 'CHUNITHM v2.60.0');

      // 2. End-to-end real ZIP extraction & VFS mount via DartFallbackEngine
      final dartEngine = DartFallbackEngine();
      final dartStorageDir = Directory(p.join(tempDir.path, 'dart_store'));
      final dartStorage = LocalStorageService(storageRootOverride: dartStorageDir);
      await dartStorage.initialize();
      final dartPackMgr = PackUpgradeManager(bridge: dartEngine, storage: dartStorage);

      final realDiff = await dartPackMgr.importOrUpgradePack(packFile.path);
      expect(realDiff.validationPassed, isTrue);
      expect(realDiff.afterVersion, 'CHUNITHM v2.60.0');
      final songs = await dartEngine.queryCatalog();
      expect(songs.any((s) => s.musicId == 4001), isTrue);
      dartEngine.dispose();
    });

    test('validates Account 1 Authentic-40Songs .chupack if present in dist or RELEASE', () async {
      final candidates = ChupackInspector.discoverChupackCandidates();
      for (final packPath in candidates) {
        final summary = await ChupackInspector.inspect(packPath);
        expect(summary.isValid, isTrue, reason: 'Errors: ${summary.errors}');
        expect(summary.forbiddenBinaries, isEmpty);
        expect(summary.hasZipSlip, isFalse);
      }
    });
  });
}
