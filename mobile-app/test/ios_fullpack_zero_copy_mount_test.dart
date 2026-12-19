import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:chuniport_mobile/app/chuni_app_controller.dart';
import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const String _realFullLibraryPath =
    r'E:\ChuniPort\RELEASE\ChuniMate-Authentic-FullLibrary.chupack';
const String _realStarterPackPath =
    r'E:\ChuniPort\RELEASE\ChuniMate-Starter-6Songs.chupack';

int _measureDirectoryBytes(Directory dir) {
  if (!dir.existsSync()) return 0;
  int total = 0;
  for (final entity in dir.listSync(recursive: true, followLinks: false)) {
    if (entity is File) {
      try {
        total += entity.lengthSync();
      } catch (_) {}
    }
  }
  return total;
}

void _writeSyntheticChupack(
  File outFile, {
  required int musicId,
  required String title,
  bool includeHeavyEntries = true,
  String? wrapperDir,
}) {
  final archive = Archive();
  String wrap(String rel) => wrapperDir == null ? rel : '$wrapperDir/$rel';

  void addStr(String rel, String text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(wrap(rel), bytes.length, bytes));
  }

  addStr(
    'data.conf',
    '[Version]\nName=CHUNITHM TEST\nVerMajor=2\nVerMinor=50\nVerRelease=1\n',
  );
  addStr('chusan_trans.txt', '$title\t$title (EN)\n');
  addStr('extracted_ui_kit/marker.txt', 'ui-kit-ok');
  addStr('extracted_audio_kit/marker.txt', 'audio-kit-ok');

  final padded = musicId.toString().padLeft(4, '0');
  addStr('music/music$padded/Music.xml', '''
<?xml version="1.0" encoding="utf-8"?>
<MusicData>
  <name><id>$musicId</id><str>$title</str></name>
  <artistName><id>1</id><str>Test Artist</str></artistName>
  <genreNames><list><StringID><id>0</id><str>ORIGINAL</str></StringID></list></genreNames>
  <cueFileName><id>$musicId</id><str>cueFile${musicId.toString().padLeft(6, '0')}</str></cueFileName>
  <jaketFile><path>CHU_UI_Jacket_$padded.dds</path></jaketFile>
  <firstLock>false</firstLock>
  <fumens>
    <MusicFumenData>
      <type><id>3</id><str>MASTER</str></type>
      <enable>true</enable>
      <file><path>${padded}_03.c2s</path></file>
      <level>14</level>
      <levelDecimal>50</levelDecimal>
    </MusicFumenData>
  </fumens>
</MusicData>
''');
  addStr(
    'music/music$padded/${padded}_03.c2s',
    'VERSION\t1.13.00\t1.13.00\nBPM_DEF\t180.0\t180.0\t180.0\t180.0\nTAP\t0\t0\t0\t4\n',
  );

  if (includeHeavyEntries) {
    final dummyPayload = List<int>.filled(4096, 0x42);
    archive.addFile(
      ArchiveFile(
        wrap('cueFile/cueFile${musicId.toString().padLeft(6, '0')}/music$padded.ogg'),
        dummyPayload.length,
        dummyPayload,
      ),
    );
    archive.addFile(
      ArchiveFile(
        wrap('ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds'),
        dummyPayload.length,
        dummyPayload,
      ),
    );
    addStr('ddsImage/ddsImage000000/DDSImage.xml', '''
<?xml version="1.0" encoding="utf-8"?>
<DDSImageData>
  <name><id>0</id><str>chara0000_00</str></name>
  <ddsFile0><path>CHU_UI_Character_0000_00_00.dds</path></ddsFile0>
</DDSImageData>
''');
    addStr('namePlate/namePlate00000001/NamePlate.xml', '''
<?xml version="1.0" encoding="utf-8"?>
<NamePlateData>
  <name><id>1</id><str>Test Plate</str></name>
  <image><path>CHU_UI_NamePlate_00000001.dds</path></image>
</NamePlateData>
''');
  }

  final zipBytes = ZipEncoder().encode(archive);
  outFile.parent.createSync(recursive: true);
  outFile.writeAsBytesSync(zipBytes, flush: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ChupackZipReader streaming ZIP64 & light-asset filter', () {
    late Directory tmpRoot;

    setUp(() {
      tmpRoot = Directory.systemTemp.createTempSync('chunimate_zip_reader_');
    });

    tearDown(() {
      if (tmpRoot.existsSync()) {
        try {
          tmpRoot.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('strips wrapper root, filters light vs heavy paths, and reads entries on demand', () async {
      final pack = File(p.join(tmpRoot.path, 'wrapped.chupack'));
      _writeSyntheticChupack(
        pack,
        musicId: 42,
        title: 'Wrapped Track',
        wrapperDir: 'ChuniPackRoot',
      );

      final reader = await ChupackZipReader.open(pack.path);
      addTearDown(reader.close);

      expect(reader.containsEntry('data.conf'), isTrue);
      expect(reader.containsEntry('data/A000/ddsImage/ddsImage000000/DDSImage.xml'), isTrue);
      expect(
        await reader.readEntryText('data.conf'),
        contains('CHUNITHM TEST'),
      );

      final outDir = Directory(p.join(tmpRoot.path, 'packs'));
      final report = await reader.extractLightAssetsTo(outDir.path);
      expect(report.extractedFiles, greaterThanOrEqualTo(4));
      expect(File(p.join(outDir.path, 'data.conf')).existsSync(), isTrue);
      expect(File(p.join(outDir.path, 'extracted_ui_kit', 'marker.txt')).existsSync(), isTrue);
      expect(File(p.join(outDir.path, 'extracted_audio_kit', 'marker.txt')).existsSync(), isTrue);
      // Heavy directories must NEVER be extracted to flash.
      expect(Directory(p.join(outDir.path, 'music')).existsSync(), isFalse);
      expect(Directory(p.join(outDir.path, 'cueFile')).existsSync(), isFalse);
      expect(Directory(p.join(outDir.path, 'ddsImage')).existsSync(), isFalse);
      expect(Directory(p.join(outDir.path, 'namePlate')).existsSync(), isFalse);

      // A000 catalog scans characters and nameplates directly from the archive!
      final catalog = ArcadeA000Catalog(
        autoDetectDefaultDirs: false,
        archiveReaders: [reader],
      );
      final plates = await catalog.loadNamePlates();
      final chars = await catalog.loadCharacters();
      expect(plates.any((e) => e.name == 'Test Plate'), isTrue);
      expect(chars.any((e) => e.id == 0), isTrue);
    });
  });

  group('iOS UUID rotation healing & partial-extraction recovery', () {
    late Directory tmpRoot;

    setUp(() {
      tmpRoot = Directory.systemTemp.createTempSync('chunimate_ios_uuid_');
    });

    tearDown(() {
      if (tmpRoot.existsSync()) {
        try {
          tmpRoot.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('heals rotated iOS container UUID without re-extracting light assets and prioritizes Documents', () async {
      final storageRoot = Directory(p.join(tmpRoot.path, 'container_v2', 'app_support'))
        ..createSync(recursive: true);
      final docsNew = Directory(p.join(tmpRoot.path, 'container_v2', 'Documents'))
        ..createSync(recursive: true);
      final bundledNew = Directory(p.join(tmpRoot.path, 'bundle_v2', 'BundledPack'))
        ..createSync(recursive: true);

      final docPack = File(p.join(docsNew.path, 'ChuniMate-Authentic-FullLibrary.chupack'));
      _writeSyntheticChupack(docPack, musicId: 888, title: 'Documents Permanent FullPack');
      final bundledPack = File(p.join(bundledNew.path, 'ChuniMate-Starter-6Songs.chupack'));
      _writeSyntheticChupack(bundledPack, musicId: 101, title: 'Bundled Starter');

      // First launch: mount permanent Documents pack.
      final storage1 = LocalStorageService(
        storageRootOverride: storageRoot,
        documentsDirOverride: docsNew,
      );
      await storage1.initialize();
      await storage1.updateVfsMountConfig(storage1.vfsMountConfig.copyWith(mateRoot: ''));
      final bridge1 = DartFallbackEngine();
      addTearDown(bridge1.dispose);
      final mgr1 = PackUpgradeManager(bridge: bridge1, storage: storage1);
      await mgr1.mountCurrent();

      final diff1 = await mgr1.maybeInstallIosExternalPacks(
        bundledPackDirOverride: bundledNew.path,
        documentsDirOverride: docsNew.path,
        isIosOverride: true,
      );
      expect(diff1, isNotNull);
      expect(diff1!.validationPassed, isTrue);
      expect(diff1.afterSongCount, equals(1));
      expect((await bridge1.queryCatalog()).first.musicId, equals(888));

      // Simulate iOS IPA reinstall/resign: persisted vfs_mount_config.json now
      // points at an OLD dead container UUID for both packDir and extraLayers!
      final fakeOldPackDir = p.join(tmpRoot.path, 'OLD_UUID', 'app_support', 'packs');
      final fakeOldDocPack = p.join(tmpRoot.path, 'OLD_UUID', 'Documents', 'ChuniMate-Authentic-FullLibrary.chupack');
      await storage1.updateVfsMountConfig(
        VfsMountConfig(
          mateRoot: '',
          packDir: fakeOldPackDir,
          extraLayers: <String>[fakeOldDocPack],
        ),
      );

      // Re-launch on new container UUID (same storageRoot data migrated by iOS,
      // new Documents path).
      final storage2 = LocalStorageService(
        storageRootOverride: storageRoot,
        documentsDirOverride: docsNew,
      );
      await storage2.initialize();
      // Stale non-existent packDir is healed automatically on load.
      expect(storage2.vfsMountConfig.packDir, equals(storage2.defaultPacksDirectoryPath));

      final bridge2 = DartFallbackEngine();
      addTearDown(bridge2.dispose);
      final mgr2 = PackUpgradeManager(bridge: bridge2, storage: storage2);
      await mgr2.mountCurrent();

      final diff2 = await mgr2.maybeInstallIosExternalPacks(
        bundledPackDirOverride: bundledNew.path,
        documentsDirOverride: docsNew.path,
        isIosOverride: true,
      );
      expect(diff2, isNotNull);
      expect(diff2!.validationPassed, isTrue);
      expect(diff2.validationMessage, contains('reused cached light assets'));
      expect(diff2.afterSongCount, equals(1));
      expect((await bridge2.queryCatalog()).first.musicId, equals(888));
      // Stale OLD_UUID path must be pruned from persisted extraLayers!
      expect(
        storage2.vfsMountConfig.extraLayers.any((e) => e.contains('OLD_UUID')),
        isFalse,
      );
      expect(
        storage2.vfsMountConfig.extraLayers,
        contains(docPack.path),
      );
    });

    test('recovers cleanly from interrupted old 60s full-extraction partial leftovers', () async {
      final storageRoot = Directory(p.join(tmpRoot.path, 'app_support'))
        ..createSync(recursive: true);
      final packsDir = Directory(p.join(storageRoot.path, 'packs'))
        ..createSync(recursive: true);
      final bundledDir = Directory(p.join(tmpRoot.path, 'BundledPack'))
        ..createSync(recursive: true);

      // Simulate partial leftover files left behind by old 60s timeout crash
      // (extracted_ui_kit exists, NO music/ extracted, NO extraLayers set).
      File(p.join(packsDir.path, 'extracted_ui_kit', 'partial.png'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      File(p.join(packsDir.path, '.auto_imported_packs.json'))
        .writeAsStringSync(jsonEncode({'chunimate-authentic-fulllibrary.chupack': 123}));

      final pack = File(p.join(bundledDir.path, 'ChuniMate-Authentic-FullLibrary.chupack'));
      _writeSyntheticChupack(pack, musicId: 777, title: 'Recovered FullPack Track');

      final storage = LocalStorageService(storageRootOverride: storageRoot);
      await storage.initialize();
      await storage.updateVfsMountConfig(storage.vfsMountConfig.copyWith(mateRoot: ''));

      final bridge = DartFallbackEngine();
      addTearDown(bridge.dispose);
      final mgr = PackUpgradeManager(bridge: bridge, storage: storage);
      await mgr.mountCurrent();
      expect(mgr.hasRealMountedCharts, isFalse);

      final diff = await mgr.maybeInstallIosExternalPacks(
        bundledPackDirOverride: bundledDir.path,
        documentsDirOverride: '',
        isIosOverride: true,
      );
      expect(diff, isNotNull);
      expect(diff!.validationPassed, isTrue);
      expect(mgr.hasRealMountedCharts, isTrue);
      expect((await bridge.queryCatalog()).map((s) => s.musicId), contains(777));
    });
  });

  group('Real 7.2GB FullLibrary.chupack & Starter-6Songs E2E (iOS zero-copy)', () {
    final fullPackExists = File(_realFullLibraryPath).existsSync();
    final starterPackExists = File(_realStarterPackPath).existsSync();

    test(
      'first launch, real chart/jacket/BGM/Cue46/UI/portrait/nameplate, cold restart, and UUID heal on real 7.2GB FullLibrary.chupack',
      () async {
        final tmpRoot = Directory.systemTemp.createTempSync('chunimate_real_7gb_e2e_');
        addTearDown(() {
          if (tmpRoot.existsSync()) {
            try {
              tmpRoot.deleteSync(recursive: true);
            } catch (_) {}
          }
        });

        final storageRoot = Directory(p.join(tmpRoot.path, 'app_support'))
          ..createSync(recursive: true);
        final emptyDocsDir = Directory(p.join(tmpRoot.path, 'Documents'))
          ..createSync(recursive: true);
        final releaseDir = p.dirname(_realFullLibraryPath);

        // --- BOOT 1: Clean iOS first launch with 7.2GB FullLibrary.chupack ---
        final storage1 = LocalStorageService(
          storageRootOverride: storageRoot,
          documentsDirOverride: emptyDocsDir,
        );
        await storage1.initialize();
        await storage1.updateVfsMountConfig(
          storage1.vfsMountConfig.copyWith(mateRoot: ''),
        );

        final bridge1 = HybridChuniEngineBridge();
        expect(
          bridge1.isUsingNativeFfi,
          isTrue,
          reason: 'Real 7.2GB E2E requires native Rust chuni_core.dll',
        );

        final controller1 = ChuniAppController(
          storage: storage1,
          bridge: bridge1,
          autoDetectMateFiles: false,
          enableHardwareAudio: false,
          enableWindowsDisplayControl: false,
          isIosOverride: true,
          iosBundledPackDirOverride: releaseDir,
          iosDocumentsDirOverride: emptyDocsDir.path,
        );
        addTearDown(controller1.dispose);

        final bootSw = Stopwatch()..start();
        await controller1.initialize();
        bootSw.stop();

        final packsBytesAfterBoot1 = _measureDirectoryBytes(
          Directory(storage1.defaultPacksDirectoryPath),
        );
        final totalSandboxBytesAfterBoot1 = _measureDirectoryBytes(storageRoot);
        final packsMb = packsBytesAfterBoot1 / (1024 * 1024);
        final totalMb = totalSandboxBytesAfterBoot1 / (1024 * 1024);

        // ignore: avoid_print
        print(
          '[7.2GB E2E Boot 1] elapsed=${bootSw.elapsedMilliseconds}ms '
          'songs=${controller1.catalog.length} '
          'packsSize=${packsMb.toStringAsFixed(2)}MB '
          'sfxCache=${(_measureDirectoryBytes(Directory(p.join(storageRoot.path, 'sfx_cache'))) / (1024 * 1024)).toStringAsFixed(2)}MB '
          'totalSandbox=${totalMb.toStringAsFixed(2)}MB '
          'sfxLoaded=${controller1.audioKitReport?.loadedSfxKinds.length ?? 0}',
        );

        // Core guarantees: fast boot, < 100MB light-asset packs written, all 2,245 base songs
        // (or 2,304+ when incremental Delta .chupack(s) coexist in RELEASE/ and auto-overlay!).
        final hasDeltaInRelease = Directory(releaseDir)
            .listSync(followLinks: false)
            .whereType<File>()
            .any(
              (f) =>
                  f.path.toLowerCase().endsWith('.chupack') &&
                  p.basename(f.path).toLowerCase().contains('delta'),
            );
        expect(bootSw.elapsed.inSeconds, lessThan(15));
        expect(packsBytesAfterBoot1, lessThan(100 * 1024 * 1024));
        expect(totalSandboxBytesAfterBoot1, lessThan(160 * 1024 * 1024));
        if (hasDeltaInRelease) {
          expect(controller1.catalog.length, greaterThanOrEqualTo(2304));
        } else {
          expect(controller1.catalog.length, equals(2245));
        }
        final expectedCatalogSongs = controller1.catalog.length;
        expect(controller1.packManager.hasRealMountedCharts, isTrue);

        // Verify real chart loading from 7.2GB .chupack
        final sampleSong = controller1.catalog.firstWhere(
          (s) => s.fumenFor(3)?.enabled == true && s.jacketRelPath.isNotEmpty,
          orElse: () => controller1.catalog.first,
        );
        final chart = await bridge1.loadChart(sampleSong.musicId, 3);
        expect(chart.notes.length, greaterThan(50));

        // Verify real DDS jacket decoding from 7.2GB .chupack
        final jacket = await bridge1.decodeImage(sampleSong.jacketRelPath);
        expect(jacket, isNotNull);
        expect(jacket!.width, greaterThan(0));
        expect(jacket.height, greaterThan(0));

        // Verify real BGM .ogg -> .wav transcoding from 7.2GB .chupack (iOS path)
        final bgmWavPath = await controller1.prepareBgmWavForSong(sampleSong);
        expect(bgmWavPath, isNotNull);
        final bgmFile = File(bgmWavPath!);
        expect(bgmFile.existsSync(), isTrue);
        expect(bgmFile.lengthSync(), greaterThan(1024 * 1024));
        final bgmRaf = bgmFile.openSync();
        final bgmHeader = bgmRaf.readSync(12);
        bgmRaf.closeSync();
        expect(utf8.decode(bgmHeader.sublist(0, 4)), equals('RIFF'));
        expect(utf8.decode(bgmHeader.sublist(8, 12)), equals('WAVE'));

        // Verify Cue 46 ExTap SFX loaded from extracted_audio_kit + transcoded via -47
        expect(controller1.audioKitReport, isNotNull);
        expect(
          controller1.audioKitReport!.loadedSfxKinds,
          contains(SfxKind.exTap),
        );
        final extapWavPath = p.join(tmpRoot.path, 'verify_extap_cue46.wav');
        final transcodedExtap =
            await bridge1.transcodeSfxAudioToWav(46, extapWavPath);
        expect(transcodedExtap, isNotNull);
        expect(File(extapWavPath).lengthSync(), greaterThan(100 * 1024));

        // Verify extracted_ui_kit extracted and manifest loads cleanly
        final uiKitDir = Directory(
          p.join(storage1.defaultPacksDirectoryPath, 'extracted_ui_kit'),
        );
        expect(uiKitDir.existsSync(), isTrue);
        final manifest = await controller1.textureAtlas.ensureManifestLoaded();
        expect(manifest.entriesByKey, isNotEmpty);

        // Verify zero-copy character portraits & nameplates directly from 7.2GB .chupack
        expect(controller1.mountedArchiveReaders, isNotEmpty);
        final reader = controller1.mountedArchiveReaders.first;
        final charBytes = await reader.readEntryBytes(
          'data/A000/ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds',
        );
        expect(charBytes, isNotNull);
        expect(charBytes!.length, greaterThan(1024));

        final plateBytes = await reader.readEntryBytes(
          'data/A000/namePlate/namePlate00000001/CHU_UI_NamePlate_00000001.dds',
        );
        expect(plateBytes, isNotNull);
        expect(plateBytes!.length, greaterThan(1024));

        final plates = await controller1.a000Catalog.loadNamePlates(maxItems: 50);
        final chars = await controller1.a000Catalog.loadCharacters(maxItems: 50);
        expect(plates.length, equals(50));
        expect(chars.length, equals(50));

        // Dispose first instance cleanly before simulating cold restart.
        controller1.dispose();

        // --- BOOT 2: Simulated cold restart on same sandbox ---
        final storage2 = LocalStorageService(
          storageRootOverride: storageRoot,
          documentsDirOverride: emptyDocsDir,
        );
        await storage2.initialize();

        final bridge2 = HybridChuniEngineBridge();
        final controller2 = ChuniAppController(
          storage: storage2,
          bridge: bridge2,
          autoDetectMateFiles: false,
          enableHardwareAudio: false,
          enableWindowsDisplayControl: false,
          isIosOverride: true,
          iosBundledPackDirOverride: releaseDir,
          iosDocumentsDirOverride: emptyDocsDir.path,
        );
        addTearDown(controller2.dispose);

        final restartSw = Stopwatch()..start();
        await controller2.initialize();
        restartSw.stop();

        // ignore: avoid_print
        print(
          '[7.2GB E2E Boot 2 (Cold Restart)] elapsed=${restartSw.elapsedMilliseconds}ms '
          'songs=${controller2.catalog.length}',
        );

        expect(restartSw.elapsed.inSeconds, lessThan(10));
        expect(controller2.catalog.length, equals(expectedCatalogSongs));
        expect(
          _measureDirectoryBytes(Directory(storage2.defaultPacksDirectoryPath)),
          equals(packsBytesAfterBoot1),
        );

        // --- BOOT 3: Simulated iOS IPA reinstall (container UUID rotated!) ---
        final fakeDeadUuidPack = p.join(
          tmpRoot.path,
          'DEAD_IOS_UUID_1234',
          'BundledPack',
          p.basename(_realFullLibraryPath),
        );
        await storage2.updateVfsMountConfig(
          VfsMountConfig(
            mateRoot: '',
            packDir: p.join(tmpRoot.path, 'DEAD_IOS_UUID_1234', 'packs'),
            extraLayers: <String>[fakeDeadUuidPack],
          ),
        );
        controller2.dispose();

        final storage3 = LocalStorageService(
          storageRootOverride: storageRoot,
          documentsDirOverride: emptyDocsDir,
        );
        await storage3.initialize();
        final bridge3 = HybridChuniEngineBridge();
        final controller3 = ChuniAppController(
          storage: storage3,
          bridge: bridge3,
          autoDetectMateFiles: false,
          enableHardwareAudio: false,
          enableWindowsDisplayControl: false,
          isIosOverride: true,
          iosBundledPackDirOverride: releaseDir,
          iosDocumentsDirOverride: emptyDocsDir.path,
        );
        addTearDown(controller3.dispose);

        final uuidHealSw = Stopwatch()..start();
        await controller3.initialize();
        uuidHealSw.stop();

        // ignore: avoid_print
        print(
          '[7.2GB E2E Boot 3 (UUID Rotation Heal)] elapsed=${uuidHealSw.elapsedMilliseconds}ms '
          'songs=${controller3.catalog.length} '
          'msg="${controller3.packManager.lastUpgradeDiff?.validationMessage ?? ""}"',
        );

        expect(uuidHealSw.elapsed.inSeconds, lessThan(10));
        expect(controller3.catalog.length, equals(expectedCatalogSongs));
        expect(
          controller3.packManager.lastUpgradeDiff?.validationMessage,
          contains('reused cached light assets'),
        );
        expect(
          storage3.vfsMountConfig.extraLayers
              .any((e) => e.contains('DEAD_IOS_UUID_1234')),
          isFalse,
        );
      },
      skip: !fullPackExists
          ? 'Real 7.2GB ChuniMate-Authentic-FullLibrary.chupack not present'
          : false,
    );

    test(
      'zero-copy mount works cleanly with 55MB ChuniMate-Starter-6Songs.chupack',
      () async {
        final tmpRoot = Directory.systemTemp.createTempSync('chunimate_starter6_e2e_');
        addTearDown(() {
          if (tmpRoot.existsSync()) {
            try {
              tmpRoot.deleteSync(recursive: true);
            } catch (_) {}
          }
        });

        final storageRoot = Directory(p.join(tmpRoot.path, 'app_support'))
          ..createSync(recursive: true);
        final storage = LocalStorageService(storageRootOverride: storageRoot);
        await storage.initialize();
        await storage.updateVfsMountConfig(
          storage.vfsMountConfig.copyWith(mateRoot: ''),
        );

        final bridge = HybridChuniEngineBridge();
        addTearDown(bridge.dispose);
        final mgr = PackUpgradeManager(bridge: bridge, storage: storage);
        await mgr.mountCurrent();

        final diff = await mgr.mountChupackZeroCopy(_realStarterPackPath);
        expect(diff.validationPassed, isTrue);
        expect(diff.afterSongCount, equals(6));
        expect(
          _measureDirectoryBytes(Directory(storage.defaultPacksDirectoryPath)),
          lessThan(100 * 1024 * 1024),
        );
      },
      skip: !starterPackExists
          ? 'Real ChuniMate-Starter-6Songs.chupack not present'
          : false,
    );
  });
}
