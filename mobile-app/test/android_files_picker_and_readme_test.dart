import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:chuniport_mobile/app/chuni_app_controller.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void _writeTestChupack(
  File outFile, {
  required int musicId,
  required String title,
  bool includeHeavyEntries = true,
  int extraPadBytes = 0,
}) {
  final archive = Archive();
  final dataConf = utf8.encode(
    '[Version]\nName=CHUNITHM X-VERSE\nVerMajor=2\nVerMinor=50\nVerRelease=0\n',
  );
  archive.addFile(ArchiveFile('data.conf', dataConf.length, dataConf));
  final uiMarker = utf8.encode('ui-kit-ok');
  archive.addFile(
    ArchiveFile('extracted_ui_kit/marker.txt', uiMarker.length, uiMarker),
  );
  final audioMarker = utf8.encode('audio-kit-ok');
  archive.addFile(
    ArchiveFile('extracted_audio_kit/marker.txt', audioMarker.length, audioMarker),
  );

  final padded = musicId.toString().padLeft(4, '0');
  final musicXml = utf8.encode('''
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
  archive.addFile(
    ArchiveFile('music/music$padded/Music.xml', musicXml.length, musicXml),
  );

  final c2s = utf8.encode(
    'VERSION\t1.13.00\t1.13.00\nBPM_DEF\t180.0\t180.0\t180.0\t180.0\nTAP\t0\t0\t0\t4\n',
  );
  archive.addFile(
    ArchiveFile('music/music$padded/${padded}_03.c2s', c2s.length, c2s),
  );

  if (includeHeavyEntries) {
    final heavyPayload = List<int>.filled(4096 + extraPadBytes, 0x41);
    archive.addFile(
      ArchiveFile(
        'cueFile/cueFile${musicId.toString().padLeft(6, '0')}/music$padded.ogg',
        heavyPayload.length,
        heavyPayload,
      ),
    );
    archive.addFile(
      ArchiveFile(
        'ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds',
        heavyPayload.length,
        heavyPayload,
      ),
    );
  }

  final zipBytes = ZipEncoder().encode(archive);
  outFile.parent.createSync(recursive: true);
  outFile.writeAsBytesSync(zipBytes, flush: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LocalStorageService Android ChuniMatePacks Put_Chupack_Here.txt', () {
    late Directory tmpRoot;

    setUp(() {
      tmpRoot = Directory.systemTemp.createTempSync('chunimate_android_readme_');
    });

    tearDown(() {
      if (tmpRoot.existsSync()) {
        tmpRoot.deleteSync(recursive: true);
      }
    });

    test('auto-creates ChuniMatePacks/Put_Chupack_Here.txt on first Android launch', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'app_support'));
      final androidPacksDir = Directory(
        p.join(tmpRoot.path, 'Android', 'data', 'com.chuniport.chuniport_mobile', 'files', 'ChuniMatePacks'),
      );

      final storage = LocalStorageService(
        storageRootOverride: storageDir,
        isAndroidOverride: true,
        isIosOverride: false,
        androidExternalPacksDirOverride: androidPacksDir,
      );
      await storage.initialize();

      expect(storage.androidExternalPacksDirPath, equals(androidPacksDir.path));
      expect(androidPacksDir.existsSync(), isTrue);

      final readme = File(
        p.join(androidPacksDir.path, LocalStorageService.androidFilesReadmeFileName),
      );
      expect(readme.existsSync(), isTrue);
      final content = readme.readAsStringSync();
      expect(content, contains('.chupack'));
      expect(content, contains('SYSTEM TEST MENU'));
      expect(content, contains('零拷贝'));
      expect(content, contains('ChuniMatePacks'));
    });

    test('falls back to documentsDir/ChuniMatePacks when external storage is unavailable', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'app_support'));
      final docsDir = Directory(p.join(tmpRoot.path, 'Documents'));

      final storage = LocalStorageService(
        storageRootOverride: storageDir,
        documentsDirOverride: docsDir,
        isAndroidOverride: true,
        isIosOverride: false,
      );
      await storage.initialize();

      final expectedFallback = p.join(
        docsDir.path,
        LocalStorageService.androidExternalPacksDirName,
      );
      expect(storage.androidExternalPacksDirPath, equals(expectedFallback));
      final readme = File(
        p.join(expectedFallback, LocalStorageService.androidFilesReadmeFileName),
      );
      expect(readme.existsSync(), isTrue);
    });

    test('does not overwrite existing Put_Chupack_Here.txt', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'app_support'));
      final androidPacksDir = Directory(p.join(tmpRoot.path, 'ChuniMatePacks'))
        ..createSync(recursive: true);
      final readme = File(
        p.join(androidPacksDir.path, LocalStorageService.androidFilesReadmeFileName),
      );
      const customContent = 'USER CUSTOM ANDROID NOTE - KEEP INTACT';
      readme.writeAsStringSync(customContent, flush: true);

      final storage = LocalStorageService(
        storageRootOverride: storageDir,
        isAndroidOverride: true,
        isIosOverride: false,
        androidExternalPacksDirOverride: androidPacksDir,
      );
      await storage.initialize();

      expect(readme.readAsStringSync(), equals(customContent));
    });

    test('skips Put_Chupack_Here.txt on non-Android or inMemoryOnly', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'app_support'));
      final androidPacksDir = Directory(p.join(tmpRoot.path, 'ChuniMatePacks'));

      final nonAndroid = LocalStorageService(
        storageRootOverride: storageDir,
        isAndroidOverride: false,
        isIosOverride: false,
        androidExternalPacksDirOverride: androidPacksDir,
      );
      await nonAndroid.initialize();

      final readme = File(
        p.join(androidPacksDir.path, LocalStorageService.androidFilesReadmeFileName),
      );
      expect(readme.existsSync(), isFalse);

      final inMem = LocalStorageService(
        storageRootOverride: storageDir,
        inMemoryOnly: true,
        isAndroidOverride: true,
        isIosOverride: false,
        androidExternalPacksDirOverride: androidPacksDir,
      );
      await inMem.initialize();
      expect(readme.existsSync(), isFalse);
    });
  });

  group('AndroidChupackPicker MethodChannel', () {
    const testChannel = MethodChannel('chuniport/test_android_file_picker');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(testChannel, null);
    });

    test('returns picked path on Android success', () async {
      String? invokedMethod;
      messenger.setMockMethodCallHandler(testChannel, (call) async {
        invokedMethod = call.method;
        return '/storage/emulated/0/Android/data/com.chuniport.chuniport_mobile/files/ChuniMatePacks/ChuniMate-Authentic-FullLibrary.chupack';
      });

      final picked = await AndroidChupackPicker.pickChupackToExternalDir(
        channel: testChannel,
        isAndroidOverride: true,
      );

      expect(invokedMethod, equals(AndroidChupackPicker.pickMethodName));
      expect(
        picked,
        equals(
          '/storage/emulated/0/Android/data/com.chuniport.chuniport_mobile/files/ChuniMatePacks/ChuniMate-Authentic-FullLibrary.chupack',
        ),
      );
      expect(AndroidChupackPicker.lastError, isNull);
    });

    test('returns null cleanly when user cancels or native returns empty', () async {
      messenger.setMockMethodCallHandler(testChannel, (call) async => null);
      final cancelled = await AndroidChupackPicker.pickChupackToExternalDir(
        channel: testChannel,
        isAndroidOverride: true,
      );
      expect(cancelled, isNull);
      expect(AndroidChupackPicker.lastError, isNull);

      messenger.setMockMethodCallHandler(testChannel, (call) async => '   ');
      final blank = await AndroidChupackPicker.pickChupackToExternalDir(
        channel: testChannel,
        isAndroidOverride: true,
      );
      expect(blank, isNull);
      expect(AndroidChupackPicker.lastError, isNull);
    });

    test('safely returns null and reports error on PlatformException and MissingPluginException', () async {
      messenger.setMockMethodCallHandler(testChannel, (call) async {
        throw PlatformException(
          code: 'INVALID_CHUPACK',
          message: 'Selected file is not a .chupack archive',
        );
      });

      String? capturedError;
      final res = await AndroidChupackPicker.pickChupackToExternalDir(
        channel: testChannel,
        isAndroidOverride: true,
        onError: (e) => capturedError = e,
      );
      expect(res, isNull);
      expect(capturedError, contains('INVALID_CHUPACK'));
      expect(
        AndroidChupackPicker.lastError,
        contains('Selected file is not a .chupack archive'),
      );

      messenger.setMockMethodCallHandler(testChannel, null);
      String? missingError;
      final resMissing = await AndroidChupackPicker.pickChupackToExternalDir(
        channel: testChannel,
        isAndroidOverride: true,
        onError: (e) => missingError = e,
      );
      expect(resMissing, isNull);
      expect(missingError, isNotNull);
      expect(AndroidChupackPicker.lastError, isNotNull);
    });

    test('returns null on non-Android without invoking MethodChannel', () async {
      bool channelCalled = false;
      messenger.setMockMethodCallHandler(testChannel, (call) async {
        channelCalled = true;
        return '/should/not/be/called.chupack';
      });

      final res = await AndroidChupackPicker.pickChupackToExternalDir(
        channel: testChannel,
        isAndroidOverride: false,
      );
      expect(res, isNull);
      expect(channelCalled, isFalse);
      expect(AndroidChupackPicker.lastError, isNull);
    });
  });

  group('PackUpgradeManager.maybeInstallAndroidExternalPacks & zero-copy mount', () {
    late Directory tmpRoot;

    setUp(() {
      tmpRoot = Directory.systemTemp.createTempSync('chunimate_android_mount_');
    });

    tearDown(() {
      if (tmpRoot.existsSync()) {
        tmpRoot.deleteSync(recursive: true);
      }
    });

    test('zero-copy mounts external Android .chupack, skips heavy dirs, and auto-detects upgraded pack', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'app_support'));
      final androidPacksDir = Directory(p.join(tmpRoot.path, 'ChuniMatePacks'));
      final docsDir = Directory(p.join(tmpRoot.path, 'Documents'));

      final starterPack = File(
        p.join(androidPacksDir.path, 'ChuniMate-Starter-6Songs.chupack'),
      );
      _writeTestChupack(starterPack, musicId: 101, title: 'Android Starter Track');

      final storage = LocalStorageService(
        storageRootOverride: storageDir,
        documentsDirOverride: docsDir,
        isAndroidOverride: true,
        isIosOverride: false,
        androidExternalPacksDirOverride: androidPacksDir,
      );
      await storage.initialize();

      final bridge = DartFallbackEngine();
      addTearDown(bridge.dispose);
      final mgr = PackUpgradeManager(bridge: bridge, storage: storage);

      // 1. First boot mounts Starter zero-copy without extracting heavy dirs.
      final diff1 = await mgr.maybeInstallAndroidExternalPacks(
        isAndroidOverride: true,
      );
      expect(diff1, isNotNull);
      expect(diff1!.validationPassed, isTrue);
      expect(diff1.afterSongCount, greaterThanOrEqualTo(1));
      expect(storage.vfsMountConfig.extraLayers, contains(starterPack.path));

      final packDir = storage.defaultPacksDirectoryPath;
      expect(File(p.join(packDir, 'data.conf')).existsSync(), isTrue);
      expect(
        File(p.join(packDir, 'extracted_ui_kit', 'marker.txt')).existsSync(),
        isTrue,
      );
      expect(Directory(p.join(packDir, 'music')).existsSync(), isFalse);
      expect(Directory(p.join(packDir, 'cueFile')).existsSync(), isFalse);
      expect(Directory(p.join(packDir, 'ddsImage')).existsSync(), isFalse);

      // 2. Second check with unchanged pack is a fast no-op.
      final noop = await mgr.maybeInstallAndroidExternalPacks(
        isAndroidOverride: true,
      );
      expect(noop, isNull);

      // 3. Dropping a FullLibrary pack overrides the 6-song starter pack automatically!
      final fullPack = File(
        p.join(androidPacksDir.path, 'ChuniMate-Authentic-FullLibrary.chupack'),
      );
      _writeTestChupack(
        fullPack,
        musicId: 2245,
        title: 'Android Full Library Track',
        extraPadBytes: 2048,
      );

      final diff2 = await mgr.maybeInstallAndroidExternalPacks(
        isAndroidOverride: true,
      );
      expect(diff2, isNotNull);
      expect(diff2!.validationPassed, isTrue);
      expect(storage.vfsMountConfig.extraLayers, contains(fullPack.path));
      final songs = await bridge.queryCatalog();
      expect(songs.any((s) => s.musicId == 2245), isTrue);

      // 4. Updating the same file with a new size re-mounts automatically.
      _writeTestChupack(
        fullPack,
        musicId: 2246,
        title: 'Android Full Library v2',
        extraPadBytes: 4096,
      );
      final diff3 = await mgr.maybeInstallAndroidExternalPacks(
        isAndroidOverride: true,
      );
      expect(diff3, isNotNull);
      expect(diff3!.validationPassed, isTrue);
      final updatedSongs = await bridge.queryCatalog();
      expect(updatedSongs.any((s) => s.musicId == 2246), isTrue);
    });

    test('ChuniAppController.initialize step 4b auto-mounts Android external pack ahead of bundled starter', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'ctrl_support'));
      final androidPacksDir = Directory(p.join(tmpRoot.path, 'ctrl_ChuniMatePacks'));
      final fullPack = File(
        p.join(androidPacksDir.path, 'ChuniMate-Authentic-FullLibrary.chupack'),
      );
      _writeTestChupack(fullPack, musicId: 9001, title: 'Android Controller AutoMount');

      final storage = LocalStorageService(
        storageRootOverride: storageDir,
        isAndroidOverride: true,
        isIosOverride: false,
        androidExternalPacksDirOverride: androidPacksDir,
      );

      bool starterCheckerCalled = false;
      final controller = ChuniAppController(
        storage: storage,
        bridge: DartFallbackEngine(),
        autoDetectMateFiles: false,
        enableHardwareAudio: false,
        enableWindowsDisplayControl: false,
        enableBundledStarterPack: true,
        isIosOverride: false,
        isAndroidOverride: true,
        bundledStarterPackExistsChecker: (_) async {
          starterCheckerCalled = true;
          return false;
        },
      );
      addTearDown(controller.dispose);

      await controller.initialize();

      expect(controller.isReady, isTrue);
      expect(controller.catalog.any((s) => s.musicId == 9001), isTrue);
      expect(
        starterCheckerCalled,
        isFalse,
        reason: 'External Android FullLibrary pack must override bundled 6-song starter',
      );
    });

    test('importOrUpgradePack supports zero-copy path for .chupack without extracting heavy entries', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'import_support'));
      final packFile = File(p.join(tmpRoot.path, 'LargePack.chupack'));
      _writeTestChupack(packFile, musicId: 7777, title: 'ZeroCopy Import Track');

      final storage = LocalStorageService(storageRootOverride: storageDir);
      await storage.initialize();
      final bridge = DartFallbackEngine();
      addTearDown(bridge.dispose);
      final mgr = PackUpgradeManager(bridge: bridge, storage: storage);

      final diff = await mgr.importOrUpgradePack(
        packFile.path,
        preferZeroCopy: true,
      );
      expect(diff.validationPassed, isTrue);
      expect(diff.afterSongCount, greaterThanOrEqualTo(1));
      expect(storage.vfsMountConfig.extraLayers, contains(packFile.path));
      expect(
        Directory(p.join(storage.defaultPacksDirectoryPath, 'cueFile')).existsSync(),
        isFalse,
      );
    });
  });

  group('ArcadeTestMenuScreen Page 2 Android Files Picker UI', () {
    late Directory tmpRoot;

    setUp(() {
      tmpRoot = Directory.systemTemp.createTempSync('chunimate_test_menu_android_');
    });

    tearDown(() {
      if (tmpRoot.existsSync()) {
        tmpRoot.deleteSync(recursive: true);
      }
    });

    testWidgets('shows Android picker button and zero-copy mounts picked .chupack', (tester) async {
      final storageDir = Directory(p.join(tmpRoot.path, 'app_support'));
      final androidPacksDir = Directory(p.join(tmpRoot.path, 'ChuniMatePacks'));
      final packFile = File(
        p.join(androidPacksDir.path, 'SampleAndroidPack.chupack'),
      );
      _writeTestChupack(packFile, musicId: 889, title: 'Android ZeroCopy Track');

      final storage = LocalStorageService(
        storageRootOverride: storageDir,
        isAndroidOverride: true,
        isIosOverride: false,
        androidExternalPacksDirOverride: androidPacksDir,
      );
      await tester.runAsync(() => storage.initialize());

      final bridge = DartFallbackEngine();
      addTearDown(bridge.dispose);
      final packMgr = PackUpgradeManager(storage: storage, bridge: bridge);
      VfsVersionInfo? reloadedInfo;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 800)),
            child: ArcadeTestMenuScreen(
              storage: storage,
              packManager: packMgr,
              initialPage: ArcadeTestMenuPage.contentPack,
              distDir: p.join(tmpRoot.path, 'dist'),
              releaseDir: p.join(tmpRoot.path, 'release'),
              isIosOverride: false,
              isAndroidOverride: true,
              androidPickChupackOverride: () async => packFile.path,
              onVfsReloaded: (info) => reloadedInfo = info,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('test_pack_android_pick_btn')), findsOneWidget);
      expect(find.text('[ PICK .CHUPACK FROM ANDROID FILES ]'), findsOneWidget);
      expect(find.text(androidPacksDir.path), findsOneWidget);
      expect(find.byKey(const Key('test_pack_ios_pick_btn')), findsNothing);

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('test_pack_android_pick_btn')));
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (reloadedInfo == null && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pump();

      expect(reloadedInfo, isNotNull);
      expect(reloadedInfo!.totalSongs, greaterThanOrEqualTo(1));
      expect(storage.vfsMountConfig.extraLayers, contains(packFile.path));
    });

    testWidgets('hides Android picker button on non-Android platforms', (tester) async {
      final storage = LocalStorageService(
        storageRootOverride: Directory(p.join(tmpRoot.path, 'app_support')),
        inMemoryOnly: true,
        isAndroidOverride: false,
        isIosOverride: false,
      );
      await tester.runAsync(() => storage.initialize());

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 800)),
            child: ArcadeTestMenuScreen(
              storage: storage,
              initialPage: ArcadeTestMenuPage.contentPack,
              distDir: p.join(tmpRoot.path, 'dist'),
              releaseDir: p.join(tmpRoot.path, 'release'),
              isIosOverride: false,
              isAndroidOverride: false,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('test_pack_android_pick_btn')), findsNothing);
    });
  });

  group('Android MainActivity.kt SAF picker integration integrity', () {
    test('MainActivity.kt registers chuniport/android_file_picker with streaming 4 MiB copy and 0-copy fast path', () {
      final ktFile = File(
        'android/app/src/main/kotlin/com/chuniport/chuniport_mobile/MainActivity.kt',
      );
      expect(ktFile.existsSync(), isTrue);
      final text = ktFile.readAsStringSync();

      expect(text, contains('chuniport/android_file_picker'));
      expect(text, contains('pickChupackToExternalDir'));
      expect(text, contains('Intent.ACTION_OPEN_DOCUMENT'));
      expect(text, contains('Intent.CATEGORY_OPENABLE'));
      expect(text, contains('type = "*/*"'));
      expect(text, contains('OpenableColumns.DISPLAY_NAME'));
      expect(text, contains('OpenableColumns.SIZE'));
      expect(text, contains('ChuniMatePacks'));
      expect(text, contains('4 * 1024 * 1024'));
      expect(text, contains('.tmp'));
      expect(text, contains('runOnUiThread'));
      expect(text, contains('Executors.newSingleThreadExecutor'));
    });
  });
}
