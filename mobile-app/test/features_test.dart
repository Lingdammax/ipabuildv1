import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/features/features.dart';

class _FakeEngineBridge implements ChuniEngineBridge {
  _FakeEngineBridge({
    this.nativeFfi = false,
  });

  bool failNetRequest = false;
  bool failPackImport = false;
  bool nativeFfi;
  Duration? simulatedNetDelay;

  int netRequestCount = 0;
  final List<(String action, Map<String, dynamic> payload)> netCalls = [];
  int mountCount = 0;
  bool upgradedPackInstalled = false;

  VfsVersionInfo? _info;
  List<SongEntry> _songs = _initialSongs();

  static List<SongEntry> _initialSongs() => [
        const SongEntry(
          musicId: 1001,
          title: 'First Song',
          artist: 'Artist A',
          genre: 'ORIGINAL',
          fumens: {
            3: ChartFumenMeta(
              diffIdx: 3,
              enabled: true,
              c2sRelPath: 'music/1001/03.c2s',
              level: 14,
              levelDecimal: 50,
            ),
          },
        ),
        const SongEntry(
          musicId: 1002,
          title: 'Locked Boss',
          artist: 'Artist B',
          genre: '東方Project',
          firstLock: true,
          fumens: {
            3: ChartFumenMeta(
              diffIdx: 3,
              enabled: true,
              c2sRelPath: 'music/1002/03.c2s',
              level: 15,
              levelDecimal: 20,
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
        songCount: 2,
        priority: 0,
      ),
    ];

    final songs = [..._initialSongs()];
    int minor = 50;
    int prio = 10;

    if (extraLayers != null) {
      for (final layerPath in extraLayers) {
        layers.add(
          VfsLayerInfo(
            id: p.basename(layerPath),
            path: layerPath,
            kind: 'optionLayer',
            versionString: '2.55.0',
            songCount: 1,
            priority: prio,
          ),
        );
        prio += 10;
        minor = 55;
        songs.add(
          SongEntry(
            musicId: 2000 + prio,
            title: 'Option Song $prio',
            artist: 'Option Artist',
            genre: 'VARIETY',
            fumens: const {},
            layerSource: p.basename(layerPath),
          ),
        );
      }
    }

    if (upgradedPackInstalled) {
      minor = 60;
      layers.add(
        VfsLayerInfo(
          id: 'PACK_v2_60',
          path: p.join(packDir ?? 'packs', 'chuni_v2_60'),
          kind: 'chupack',
          versionString: '2.60.0',
          songCount: 2,
          priority: 100,
        ),
      );
      songs.addAll([
        const SongEntry(
          musicId: 3001,
          title: 'Upgrade Anthem I',
          artist: 'New Era',
          genre: 'ORIGINAL',
          fumens: {},
          layerSource: 'PACK_v2_60',
        ),
        const SongEntry(
          musicId: 3002,
          title: 'Upgrade Anthem II',
          artist: 'New Era',
          genre: 'POPS & ANIME',
          fumens: {},
          layerSource: 'PACK_v2_60',
        ),
      ]);
    }

    _songs = songs;
    _info = VfsVersionInfo(
      gameName: 'CHUNITHM',
      verMajor: 2,
      verMinor: minor,
      verRelease: 0,
      totalSongs: _songs.length,
      engineBackend:
          nativeFfi ? EngineBackendKind.nativeFfi : EngineBackendKind.dartFallback,
      loadedNativeSymbols: nativeFfi ? const ['chuni_vfs_mount', 'chuni_pack_import_or_upgrade'] : const [],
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
  }) async {
    return _songs;
  }

  @override
  Future<Map<String, dynamic>> netRequest(
    SegatoolsConfig profile,
    String action,
    Map<String, dynamic> payload,
  ) async {
    netRequestCount++;
    netCalls.add((action, payload));
    if (simulatedNetDelay != null) {
      await Future<void>.delayed(simulatedNetDelay!);
    }
    if (failNetRequest) {
      return {'ok': false, 'error': 'Simulated network error'};
    }
    return {
      'ok': true,
      'status': 'ok',
      'action': action,
      'message': 'Accepted by ${profile.dnsDefault}',
    };
  }

  @override
  Future<Map<String, dynamic>> importOrUpgradePack(
    String srcPath,
    String dstPackDir, {
    String? progressJsonPath,
  }) async {
    if (progressJsonPath != null) {
      await File(progressJsonPath).writeAsString(
        jsonEncode({
          'stage': 'extracting',
          'percent': 0.65,
          'message': 'Extracting v2.60 assets...',
          'processedFiles': 13,
          'totalFiles': 20,
        }),
      );
    }
    if (failPackImport) {
      return {'ok': false, 'error': 'SHA-256 checksum mismatch'};
    }
    upgradedPackInstalled = true;
    return {
      'ok': true,
      'message': 'Verified SHA-256 & extracted chuni_v2_60',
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
  Future<SegatoolsConfig> loadSegatools(String iniPath) async {
    return SegatoolsIniCodec.parse(await File(iniPath).readAsString(), rawIniPath: iniPath);
  }

  @override
  void dispose() {}
}

PlayResult _samplePlayResult({
  required int musicId,
  required String title,
  required double constant,
  required int score,
  bool syncedOnline = false,
  bool practiceMode = false,
}) {
  return PlayResult(
    musicId: musicId,
    diffIdx: 3,
    songTitle: title,
    constant: constant,
    score: score,
    rank: ChuniRatingMath.rankForScore(score),
    singleRating: ChuniRatingMath.singleSongRating(constant, score),
    maxCombo: 900,
    totalNotes: 900,
    justiceCritical: 890,
    justice: 10,
    attack: 0,
    miss: 0,
    fastCount: 4,
    lateCount: 6,
    isFullCombo: true,
    isAllJustice: true,
    deltaHistoryMs: const [-5.0, 2.0, 0.0],
    playedAtIso: '2026-12-16T08:00:00Z',
    syncedOnline: syncedOnline,
    practiceMode: practiceMode,
  );
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('chunimate_features_test_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('segatools.ini & Virtual Card (felica.txt / 20-digit Access Code)', () {
    test('parses and exports segatools.ini round-trip cleanly', () async {
      const sampleIni = '''
; Sample clean-room segatools.ini
[vfs]
amfs=custom_amfs
option=custom_option
appdata=custom_appdata

[dns]
default=play.chunimate.test:8443
AimeDB=aime.chunimate.test

[netenv]
enable=0

[keychip]
id=A624-12345678901
subnet=192.168.50.0

[gpio]
dipsw1=1
dipsw2=1
''';
      final parsed = SegatoolsIniCodec.parse(sampleIni, rawIniPath: 'C:/tmp/segatools.ini');
      expect(parsed.amfsPath, 'custom_amfs');
      expect(parsed.optionPath, 'custom_option');
      expect(parsed.appdataPath, 'custom_appdata');
      expect(parsed.dnsDefault, 'play.chunimate.test');
      expect(parsed.customServerPort, 8443);
      expect(parsed.aimeDbHost, 'aime.chunimate.test');
      expect(parsed.netenvEnabled, isFalse);
      expect(parsed.keychipId, 'A624-12345678901');
      expect(parsed.subnet, '192.168.50.0');
      expect(parsed.monitor120fps, isFalse);

      final exported = SegatoolsIniCodec.export(parsed);
      final reparsed = SegatoolsIniCodec.parse(exported);
      expect(reparsed.dnsDefault, parsed.dnsDefault);
      expect(reparsed.customServerPort, parsed.customServerPort);
      expect(reparsed.aimeDbHost, parsed.aimeDbHost);
      expect(reparsed.keychipId, parsed.keychipId);
      expect(reparsed.subnet, parsed.subnet);
      expect(reparsed.netenvEnabled, parsed.netenvEnabled);
      expect(reparsed.amfsPath, parsed.amfsPath);
      expect(reparsed.optionPath, parsed.optionPath);
      expect(reparsed.appdataPath, parsed.appdataPath);
      expect(reparsed.monitor120fps, parsed.monitor120fps);
    });

    test('imports real E:/Game/mate/bin/segatools.ini read-only if present and refuses writing to E:/Game/mate', () async {
      final storage = LocalStorageService(storageRootOverride: tempDir);
      await storage.initialize();
      final mgr = NetworkProfileManager(storage: storage);

      expect(
        () => mgr.exportSegatoolsToFile('E:/Game/mate/bin/segatools.ini'),
        throwsA(isA<FileSystemException>()),
      );

      final detected = mgr.detectDefaultSegatoolsPath();
      if (detected != null) {
        final cfg = await mgr.importSegatoolsFromFile(detected);
        expect(cfg.dnsDefault, isNotEmpty);
        expect(cfg.keychipId, isNotEmpty);
        expect(FelicaCardCodec.isValidFelicaIdm(cfg.felicaIdm), isTrue);
      }

      mgr.dispose();
    });

    test('generates compliant 20-digit Access Code and 16-hex FeliCa IDm and exports felica.txt', () async {
      final rng = math.Random(42);
      for (int i = 0; i < 50; i++) {
        final code = FelicaCardCodec.generateAccessCode20(random: rng);
        expect(code.length, 20);
        expect(code.startsWith('3'), isFalse);
        expect(FelicaCardCodec.isValidAccessCode20(code), isTrue);
        expect(FelicaCardCodec.formatAccessCode20(code).split('-').length, 5);

        final idm = FelicaCardCodec.generateFelicaIdm(random: rng);
        expect(idm.length, 16);
        expect(FelicaCardCodec.isValidFelicaIdm(idm), isTrue);
      }

      expect(FelicaCardCodec.isValidAccessCode20('30001234567890123456'), isFalse);
      expect(FelicaCardCodec.isValidAccessCode20('00000000000000000000'), isFalse);
      expect(FelicaCardCodec.isValidFelicaIdm('ZZZZ000011112222'), isFalse);

      final storage = LocalStorageService(storageRootOverride: tempDir);
      await storage.initialize();
      final mgr = NetworkProfileManager(storage: storage);

      final newIdm = await mgr.generateAndApplyFelicaIdm(random: math.Random(7));
      final felicaPath = p.join(tempDir.path, 'exports', 'felica.txt');
      await mgr.exportFelicaToFile(felicaPath);

      final reimported = await mgr.importFelicaFromFile(felicaPath);
      expect(reimported, newIdm);
      expect(storage.activeProfile.felicaIdm, newIdm);

      mgr.dispose();
    });
  });

  group('LocalStorageService, PlayMode & Offline Pending Sync Queue', () {
    test('persists settings, profiles, Best30/New20 and PlayMode across restarts', () async {
      final storage1 = LocalStorageService(storageRootOverride: tempDir);
      await storage1.initialize();

      await storage1.updateSettings(
        storage1.settings.copyWith(noteSpeed: 10.5, mirrorChart: true, languageCode: 'ja_JP'),
      );
      final p2 = await storage1.createProfile(
        displayName: 'PLAYER_TWO',
        accessCode20: '12345678901234567890',
        felicaIdm: '012EABCDEF123456',
        playMode: PlayMode.careerProgression,
      );

      final lockedSong = const SongEntry(
        musicId: 999,
        title: 'Secret Boss',
        artist: 'Composer',
        genre: 'ORIGINAL',
        firstLock: true,
        fumens: {},
      );
      expect(storage1.isSongUnlocked(lockedSong), isFalse);
      await storage1.unlockCareerSong(999);
      expect(storage1.isSongUnlocked(lockedSong), isTrue);

      await storage1.setPlayMode(PlayMode.freePlayAllSongs);
      final anotherLocked = const SongEntry(
        musicId: 888,
        title: 'Another Locked',
        artist: 'Composer',
        genre: 'ORIGINAL',
        firstLock: true,
        fumens: {},
      );
      expect(storage1.isSongUnlocked(anotherLocked), isTrue);

      final res = _samplePlayResult(
        musicId: 1001,
        title: 'First Song',
        constant: 14.5,
        score: 1009200,
      );
      await storage1.recordPlayResult(res);
      expect(storage1.activeProfile.best30.length, 1);
      expect(storage1.activeProfile.totalRating, greaterThan(0));
      expect(storage1.pendingSyncQueue.length, 1);

      // Re-instantiate against the same directory to verify JSON persistence.
      final storage2 = LocalStorageService(storageRootOverride: tempDir);
      await storage2.initialize();
      expect(storage2.settings.noteSpeed, 10.5);
      expect(storage2.settings.mirrorChart, isTrue);
      expect(storage2.settings.languageCode, 'ja_JP');
      expect(storage2.activeProfileId, p2.id);
      expect(storage2.activeProfile.displayName, 'PLAYER_TWO');
      expect(storage2.activeProfile.best30.length, 1);
      expect(storage2.playHistory.length, 1);
      expect(storage2.pendingSyncQueue.length, 1);
      expect(storage2.careerUnlockedSongIds.contains(999), isTrue);
    });

    test('enforces 100% zero network requests in offline mode and syncs pending queue when online', () async {
      final storage = LocalStorageService(storageRootOverride: tempDir);
      await storage.initialize();
      final bridge = _FakeEngineBridge();
      final mgr = NetworkProfileManager(storage: storage, bridge: bridge);

      await mgr.updateConfig(
        mgr.config.copyWith(
          dnsDefault: 'play.example.org',
          networkSyncMode: NetworkSyncMode.offlineLocalOnly,
        ),
      );

      // Offline mode: probe, submit score, and sync MUST make zero netRequest calls.
      final offlineProbe = await mgr.probeConnectivity();
      expect(offlineProbe.offlineBlocked, isTrue);
      expect(bridge.netRequestCount, 0);

      await mgr.submitPlayResult(
        _samplePlayResult(musicId: 1001, title: 'Offline Song 1', constant: 14.0, score: 1008000),
      );
      await mgr.submitPlayResult(
        _samplePlayResult(musicId: 1002, title: 'Offline Song 2', constant: 15.0, score: 1009500),
      );
      expect(bridge.netRequestCount, 0);
      expect(mgr.pendingQueue.length, 2);

      final offlineSync = await mgr.syncPendingScores();
      expect(offlineSync.skippedOffline, isTrue);
      expect(bridge.netRequestCount, 0);
      expect(mgr.pendingQueue.length, 2);

      // Switch to online custom server: probe succeeds and one-click sync uploads all pending scores!
      await mgr.setNetworkSyncMode(NetworkSyncMode.onlineCustomServer);
      final onlineProbe = await mgr.probeConnectivity();
      expect(onlineProbe.reachable, isTrue);
      expect(bridge.netRequestCount, 1);

      final report = await mgr.syncPendingScores();
      expect(report.attempted, 2);
      expect(report.succeeded, 2);
      expect(report.failed, 0);
      expect(mgr.pendingQueue, isEmpty);
      expect(storage.playHistory.every((r) => r.syncedOnline), isTrue);

      // Verify failed upload keeps record in pending queue with incremented retryCount.
      bridge.failNetRequest = true;
      await mgr.submitPlayResult(
        _samplePlayResult(musicId: 1003, title: 'Flaky Song', constant: 13.5, score: 1005000),
      );
      expect(mgr.pendingQueue.length, 1);
      final failedBatch = await mgr.syncPendingScores();
      expect(failedBatch.failed, 1);
      expect(mgr.pendingQueue.length, 1);
      expect(mgr.pendingQueue.first.retryCount, 1);

      mgr.dispose();
    });

    test('supports plaintext HTTP/zlib compat, network_codec.json validation, and timeout auto-fallback to offline', () async {
      final storage = LocalStorageService(storageRootOverride: tempDir);
      await storage.initialize();
      final bridge = _FakeEngineBridge();
      final mgr = NetworkProfileManager(storage: storage, bridge: bridge);

      // 1. Validate & import custom network_codec.json
      final codecFile = File(p.join(tempDir.path, 'network_codec.json'));
      await codecFile.writeAsString(jsonEncode({
        'protocol': 'open-private-http-zlib',
        'compression': 'zlib',
        'encryption': 'none',
        'endpoints': {
          'ping': '/ChuniServlet/GetGameSettingApi',
          'upsert_score': '/ChuniServlet/UpsertUserAllApi',
        },
      }));

      final preview = await mgr.importAndValidateNetworkCodec(codecFile.path);
      expect(preview.isValid, isTrue);
      expect(preview.protocolName, 'open-private-http-zlib');
      expect(preview.compression, 'zlib');
      expect(preview.encryption, 'none');
      expect(preview.endpointCount, 2);
      expect(mgr.config.networkCodecJsonPath, codecFile.path);

      // Invalid JSON fails cleanly without overwriting saved valid path
      final badCodecFile = File(p.join(tempDir.path, 'bad_codec.json'));
      await badCodecFile.writeAsString('{ not valid json');
      final badPreview = await mgr.importAndValidateNetworkCodec(badCodecFile.path);
      expect(badPreview.isValid, isFalse);
      expect(mgr.config.networkCodecJsonPath, codecFile.path);

      // 2. Enable Plaintext HTTP/zlib mode and probe online endpoint
      await mgr.updateConfig(
        mgr.config.copyWith(
          dnsDefault: 'private.local',
          customServerPort: 8080,
          networkSyncMode: NetworkSyncMode.onlineCustomServer,
        ),
      );
      await mgr.setPlaintextHttpCompat(true);
      expect(mgr.isPlaintextHttpCompat, isTrue);

      final okProbe = await mgr.probeConnectivity();
      expect(okProbe.reachable, isTrue);
      expect(okProbe.plaintextHttpCompat, isTrue);
      expect(bridge.netCalls.last.$1, 'ping_plaintext_zlib');
      expect(bridge.netCalls.last.$2['transport'], 'plaintext_http_zlib');
      expect(bridge.netCalls.last.$2['networkCodecJsonPath'], codecFile.path);

      // 3. Timeout triggers suggestOfflineFallback & autoFallbackToOfflineOnFailure switches to offline
      bridge.simulatedNetDelay = const Duration(milliseconds: 200);
      final timedOutProbe = await mgr.probeConnectivity(
        timeout: const Duration(milliseconds: 30),
        autoFallbackToOfflineOnFailure: true,
      );
      expect(timedOutProbe.reachable, isFalse);
      expect(timedOutProbe.timedOut, isTrue);
      expect(timedOutProbe.suggestOfflineFallback, isTrue);
      expect(timedOutProbe.autoFellBackToOffline, isTrue);
      expect(mgr.isOfflineMode, isTrue);

      // Wait briefly so the simulated delayed Future finishes cleanly before tearDown
      await Future<void>.delayed(const Duration(milliseconds: 220));
      mgr.dispose();
    });
  });

  group('PackUpgradeManager & Layered VFS Major-Version Upgrade', () {
    test('parses data.conf and upgrades layered VFS via option/Axxx and .chupack with diff & hot-reload', () async {
      final conf = DataConfParser.parse('''
[Version]
Name = CHUNITHM
VerMajor   = 2
VerMinor   = 50
VerRelease = 0
''');
      expect(conf.displayTitle, 'CHUNITHM v2.50.0');

      final storage = LocalStorageService(storageRootOverride: tempDir);
      await storage.initialize();
      final bridge = _FakeEngineBridge(nativeFfi: true);
      final packMgr = PackUpgradeManager(bridge: bridge, storage: storage);

      final initialInfo = await packMgr.mountCurrent();
      expect(initialInfo.versionDisplay, 'CHUNITHM v2.50.0');
      expect(initialInfo.totalSongs, 2);
      expect(packMgr.isUsingNativeFfi, isTrue);

      // Add an option/A002 layer directory.
      final optionA002 = Directory(p.join(tempDir.path, 'option', 'A002'));
      await optionA002.create(recursive: true);
      await File(p.join(optionA002.path, 'data.conf')).writeAsString('''
[Version]
Name = CHUNITHM
VerMajor = 2
VerMinor = 55
VerRelease = 0
''');
      final inspected = await DataConfParser.inspectDirectory(optionA002.path);
      expect(inspected?.displayTitle, 'CHUNITHM v2.55.0');

      final layerDiff = await packMgr.addExtraLayer(optionA002.path);
      expect(layerDiff.validationPassed, isTrue);
      expect(layerDiff.beforeVersion, 'CHUNITHM v2.50.0');
      expect(layerDiff.afterVersion, 'CHUNITHM v2.55.0');
      expect(layerDiff.songDelta, 1);

      // Import a .chupack incremental upgrade package -> hot-reloads to v2.60.0 (+2 songs).
      final fakePackFile = File(p.join(tempDir.path, 'chuni_v2_60.chupack'));
      await fakePackFile.writeAsString('MOCK_CHUPACK_ARCHIVE');

      final packDiff = await packMgr.importOrUpgradePack(fakePackFile.path);
      expect(packDiff.validationPassed, isTrue);
      expect(packDiff.beforeVersion, 'CHUNITHM v2.55.0');
      expect(packDiff.afterVersion, 'CHUNITHM v2.60.0');
      expect(packDiff.songDelta, 2);
      expect(packDiff.addedSongIds, [3001, 3002]);
      expect(packMgr.versionInfo?.versionDisplay, 'CHUNITHM v2.60.0');
      expect(packMgr.orderedLayers.first.id, 'PACK_v2_60');

      // Verify validation failure surfaces cleanly.
      bridge.failPackImport = true;
      final badDiff = await packMgr.importOrUpgradePack(fakePackFile.path);
      expect(badDiff.validationPassed, isFalse);
      expect(badDiff.validationMessage, contains('SHA-256'));
    });
  });

  group('ChuniTranslationLoader (chusan_trans.txt & zh_CN / ja_JP / en_US)', () {
    test('parses chusan_trans.txt mappings and switches languages at runtime', () async {
      final loader = ChuniTranslationLoader(initialLanguageCode: 'zh_CN');
      loader.loadFromString('''
# comment line
POPS & ANIME|流行 & 动漫
読み取り終了|读取完成\t
カスタム曲名|自定义曲名
''');

      expect(loader.fileEntryCount, 3);
      expect(loader.entryCount, greaterThanOrEqualTo(3));
      expect(loader.translate('カスタム曲名'), '自定义曲名');
      expect(loader.translate('読み取り終了'), '读取完成');
      expect(loader.t('ui.network_center'), '网络源与虚拟卡中心');

      loader.languageCode = 'ja_JP';
      expect(loader.translate('カスタム曲名'), 'カスタム曲名');
      expect(loader.t('ui.network_center'), 'ネットワーク設定・仮想カード');

      loader.languageCode = 'en_US';
      expect(loader.translate('東方Project'), 'Touhou Project');
      expect(loader.t('ui.network_center'), 'Network & Virtual Card Center');

      expect(loader.cycleLanguage(), 'zh_CN');

      // Test loading real E:/Game/mate/bin/chusan_trans.txt if present on machine.
      final loadedDefault = await loader.autoLoadDefault();
      if (loadedDefault) {
        expect(loader.fileEntryCount, greaterThan(10));
        expect(loader.translate('東方Project'), '东方Project');
      }
    });
  });

  group('Widget Tests: NetworkCenterScreen & PackManagerScreen', () {
    testWidgets('NetworkCenterScreen renders, toggles offline/online/plaintext, probes with fallback, and generates virtual card', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final storage = LocalStorageService(storageRootOverride: tempDir, inMemoryOnly: true);
      await storage.initialize();
      final bridge = _FakeEngineBridge()..failNetRequest = true;
      final mgr = NetworkProfileManager(storage: storage, bridge: bridge);
      await mgr.updateConfig(mgr.config.copyWith(dnsDefault: 'private.test'));
      final translation = ChuniTranslationLoader(initialLanguageCode: 'zh_CN');

      await tester.pumpWidget(
        MaterialApp(
          theme: buildChuniTheme(),
          home: NetworkCenterScreen(
            manager: mgr,
            translation: translation,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('网络源与虚拟卡中心'), findsOneWidget);
      expect(mgr.isOfflineMode, isTrue);

      await tester.tap(find.byKey(const Key('mode_online_chip')));
      await tester.pumpAndSettle();
      expect(mgr.isOnlineMode, isTrue);

      // Toggle Plaintext HTTP/zlib compatibility switch
      await tester.ensureVisible(find.byKey(const Key('plaintext_http_compat_switch')));
      await tester.tap(find.byKey(const Key('plaintext_http_compat_switch')));
      await tester.pumpAndSettle();
      expect(mgr.isPlaintextHttpCompat, isTrue);

      // Probe failing server -> shows one-click fallback to offline button -> click it
      await tester.ensureVisible(find.byKey(const Key('probe_server_btn')));
      await tester.tap(find.byKey(const Key('probe_server_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('probe_fallback_offline_btn')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('probe_fallback_offline_btn')));
      await tester.tap(find.byKey(const Key('probe_fallback_offline_btn')));
      await tester.pumpAndSettle();
      expect(mgr.isOfflineMode, isTrue);

      // Generate compliant 20-digit Access Code
      await tester.ensureVisible(find.byKey(const Key('gen_access_code_btn')));
      await tester.tap(find.byKey(const Key('gen_access_code_btn')));
      await tester.pumpAndSettle();
      expect(FelicaCardCodec.isValidAccessCode20(mgr.config.accessCode20), isTrue);

      mgr.dispose();
    });

    testWidgets('PackManagerScreen renders version, backend badge, layers and hot-reloads', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final storage = LocalStorageService(storageRootOverride: tempDir, inMemoryOnly: true);
      await storage.initialize();
      final bridge = _FakeEngineBridge(nativeFfi: true);
      final packMgr = PackUpgradeManager(bridge: bridge, storage: storage);
      await packMgr.mountCurrent();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildChuniTheme(),
          home: PackManagerScreen(
            manager: packMgr,
            translation: ChuniTranslationLoader(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('CHUNITHM v2.50.0'), findsOneWidget);
      expect(find.text('Rust Native FFI'), findsOneWidget);
      expect(find.text('A000'), findsOneWidget);
      expect(find.text('2 首曲目'), findsOneWidget);
      expect(find.text('2 项资源'), findsOneWidget);

      final beforeMounts = bridge.mountCount;
      await tester.tap(find.byKey(const Key('pack_hot_reload_btn')));
      await tester.pumpAndSettle();
      expect(bridge.mountCount, greaterThan(beforeMounts));
    });
  });
}
