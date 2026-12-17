import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void _writeTestChupack(File outFile, {required int musicId, required String title}) {
  final archive = Archive();
  final dataConf = utf8.encode(
    '[Version]\nName=CHUNITHM X-VERSE\nVerMajor=2\nVerMinor=50\nVerRelease=0\n',
  );
  archive.addFile(ArchiveFile('data.conf', dataConf.length, dataConf));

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

  final zipBytes = ZipEncoder().encode(archive);
  outFile.parent.createSync(recursive: true);
  outFile.writeAsBytesSync(zipBytes, flush: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LocalStorageService iOS Documents Put_Chupack_Here.txt', () {
    late Directory tmpRoot;

    setUp(() {
      tmpRoot = Directory.systemTemp.createTempSync('chunimate_ios_readme_');
    });

    tearDown(() {
      if (tmpRoot.existsSync()) {
        tmpRoot.deleteSync(recursive: true);
      }
    });

    test('auto-creates Documents/Put_Chupack_Here.txt on first iOS launch', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'app_support'));
      final docsDir = Directory(p.join(tmpRoot.path, 'Documents'));

      final storage = LocalStorageService(
        storageRootOverride: storageDir,
        documentsDirOverride: docsDir,
        isIosOverride: true,
      );
      await storage.initialize();

      final readme = File(
        p.join(docsDir.path, LocalStorageService.iosFilesReadmeFileName),
      );
      expect(readme.existsSync(), isTrue);
      final content = readme.readAsStringSync();
      expect(content, contains('.chupack'));
      expect(content, contains('我的 iPad'));
      expect(content, contains('On My iPad -> ChuniMate'));
    });

    test('does not overwrite existing Put_Chupack_Here.txt', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'app_support'));
      final docsDir = Directory(p.join(tmpRoot.path, 'Documents'))
        ..createSync(recursive: true);
      final readme = File(
        p.join(docsDir.path, LocalStorageService.iosFilesReadmeFileName),
      );
      const customContent = 'USER CUSTOM NOTE - DO NOT OVERWRITE';
      readme.writeAsStringSync(customContent, flush: true);

      final storage = LocalStorageService(
        storageRootOverride: storageDir,
        documentsDirOverride: docsDir,
        isIosOverride: true,
      );
      await storage.initialize();

      expect(readme.readAsStringSync(), equals(customContent));
    });

    test('skips Put_Chupack_Here.txt on non-iOS or inMemoryOnly', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'app_support'));
      final docsDir = Directory(p.join(tmpRoot.path, 'Documents'));

      final nonIos = LocalStorageService(
        storageRootOverride: storageDir,
        documentsDirOverride: docsDir,
        isIosOverride: false,
      );
      await nonIos.initialize();

      final readme = File(
        p.join(docsDir.path, LocalStorageService.iosFilesReadmeFileName),
      );
      expect(readme.existsSync(), isFalse);

      final inMem = LocalStorageService(
        storageRootOverride: storageDir,
        documentsDirOverride: docsDir,
        inMemoryOnly: true,
        isIosOverride: true,
      );
      await inMem.initialize();
      expect(readme.existsSync(), isFalse);
    });
  });

  group('IosChupackPicker MethodChannel', () {
    const testChannel = MethodChannel('chuniport/test_ios_file_picker');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(testChannel, null);
    });

    test('returns picked path on iOS success', () async {
      String? invokedMethod;
      messenger.setMockMethodCallHandler(testChannel, (call) async {
        invokedMethod = call.method;
        return '/var/mobile/Containers/Data/Application/UUID/Documents/FullPack.chupack';
      });

      final picked = await IosChupackPicker.pickChupackToDocuments(
        channel: testChannel,
        isIosOverride: true,
      );

      expect(invokedMethod, equals(IosChupackPicker.pickMethodName));
      expect(
        picked,
        equals('/var/mobile/Containers/Data/Application/UUID/Documents/FullPack.chupack'),
      );
      expect(IosChupackPicker.lastError, isNull);
    });

    test('returns null cleanly when user cancels or native returns empty', () async {
      messenger.setMockMethodCallHandler(testChannel, (call) async => null);
      final cancelled = await IosChupackPicker.pickChupackToDocuments(
        channel: testChannel,
        isIosOverride: true,
      );
      expect(cancelled, isNull);
      expect(IosChupackPicker.lastError, isNull);

      messenger.setMockMethodCallHandler(testChannel, (call) async => '   ');
      final blank = await IosChupackPicker.pickChupackToDocuments(
        channel: testChannel,
        isIosOverride: true,
      );
      expect(blank, isNull);
      expect(IosChupackPicker.lastError, isNull);
    });

    test('safely returns null and reports error on PlatformException and MissingPluginException', () async {
      messenger.setMockMethodCallHandler(testChannel, (call) async {
        throw PlatformException(
          code: 'INVALID_CHUPACK',
          message: 'Not a valid .chupack archive',
        );
      });

      String? capturedError;
      final res = await IosChupackPicker.pickChupackToDocuments(
        channel: testChannel,
        isIosOverride: true,
        onError: (e) => capturedError = e,
      );
      expect(res, isNull);
      expect(capturedError, contains('INVALID_CHUPACK'));
      expect(IosChupackPicker.lastError, contains('Not a valid .chupack archive'));

      // MissingPluginException when no handler is registered
      messenger.setMockMethodCallHandler(testChannel, null);
      String? missingError;
      final resMissing = await IosChupackPicker.pickChupackToDocuments(
        channel: testChannel,
        isIosOverride: true,
        onError: (e) => missingError = e,
      );
      expect(resMissing, isNull);
      expect(missingError, isNotNull);
      expect(IosChupackPicker.lastError, isNotNull);
    });

    test('returns null on non-iOS without invoking MethodChannel', () async {
      bool channelCalled = false;
      messenger.setMockMethodCallHandler(testChannel, (call) async {
        channelCalled = true;
        return '/should/not/be/called.chupack';
      });

      final res = await IosChupackPicker.pickChupackToDocuments(
        channel: testChannel,
        isIosOverride: false,
      );
      expect(res, isNull);
      expect(channelCalled, isFalse);
      expect(IosChupackPicker.lastError, isNull);
    });
  });

  group('ArcadeTestMenuScreen Page 2 iOS Files Picker UI', () {
    late Directory tmpRoot;

    setUp(() {
      tmpRoot = Directory.systemTemp.createTempSync('chunimate_test_menu_ios_');
    });

    tearDown(() {
      if (tmpRoot.existsSync()) {
        tmpRoot.deleteSync(recursive: true);
      }
    });

    testWidgets('shows iOS picker button and zero-copy mounts picked .chupack', (tester) async {
      final storageDir = Directory(p.join(tmpRoot.path, 'app_support'));
      final docsDir = Directory(p.join(tmpRoot.path, 'Documents'));
      final packFile = File(p.join(docsDir.path, 'SampleIosPack.chupack'));
      _writeTestChupack(packFile, musicId: 888, title: 'iOS ZeroCopy Track');

      final storage = LocalStorageService(
        storageRootOverride: storageDir,
        documentsDirOverride: docsDir,
        isIosOverride: true,
      );
      await tester.runAsync(() => storage.initialize());

      final bridge = DartFallbackEngine();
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
              isIosOverride: true,
              iosPickChupackOverride: () async => packFile.path,
              onVfsReloaded: (info) => reloadedInfo = info,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('ON MY iPad -> ChuniMate'), findsOneWidget);
      expect(find.byKey(const Key('test_pack_ios_pick_btn')), findsOneWidget);
      expect(find.text('[ PICK .CHUPACK FROM iOS FILES ]'), findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('test_pack_ios_pick_btn')));
        // Allow async disk I/O + zero-copy mount to complete in real async zone.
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

    testWidgets('hides iOS picker button on non-iOS platforms', (tester) async {
      final storage = LocalStorageService(
        storageRootOverride: Directory(p.join(tmpRoot.path, 'app_support')),
        inMemoryOnly: true,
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
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('test_pack_ios_pick_btn')), findsNothing);
      expect(find.text('ON MY iPad -> ChuniMate'), findsNothing);
    });
  });

  group('iOS Xcode project.pbxproj & Swift integration integrity', () {
    test('project.pbxproj cleanly mounts ChuniIosFilePicker.swift & ChuniIosAudioMixer.swift with 0 duplicate UUIDs', () {
      final pbxFile = File('ios/Runner.xcodeproj/project.pbxproj');
      expect(pbxFile.existsSync(), isTrue);
      final text = pbxFile.readAsStringSync();

      // Strip comments and quoted strings for bracket/paren balance audit.
      final stripped = text
          .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
          .replaceAll(RegExp(r'//.*'), '')
          .replaceAll(RegExp(r'"(?:\\.|[^"\\])*"'), '""');

      int braceBal = 0;
      int parenBal = 0;
      for (final rune in stripped.runes) {
        if (rune == 0x7B) braceBal++; // {
        if (rune == 0x7D) braceBal--; // }
        if (rune == 0x28) parenBal++; // (
        if (rune == 0x29) parenBal--; // )
        expect(braceBal, greaterThanOrEqualTo(0));
        expect(parenBal, greaterThanOrEqualTo(0));
      }
      expect(braceBal, equals(0));
      expect(parenBal, equals(0));

      // Verify unique 24-hex object definition UUIDs.
      final defRegex = RegExp(r'^\t\t([0-9A-F]{24})\b.*?=\s*\{', multiLine: true);
      final defs = defRegex.allMatches(text).map((m) => m.group(1)!).toList();
      expect(defs.length, equals(defs.toSet().length));

      // Verify both ChuniIosAudioMixer.swift and ChuniIosFilePicker.swift are wired in all 4 sections.
      for (final entry in const <List<String>>[
        ['ChuniIosAudioMixer.swift', 'C4010A012F00100100C40001', 'C4010A022F00100100C40001'],
        ['ChuniIosFilePicker.swift', 'C4010A032F00100200C40002', 'C4010A042F00100200C40002'],
      ]) {
        final name = entry[0];
        final fileRef = entry[1];
        final buildFile = entry[2];
        expect(defs, contains(fileRef), reason: 'Missing PBXFileReference for $name');
        expect(defs, contains(buildFile), reason: 'Missing PBXBuildFile for $name');
        expect(
          RegExp(RegExp.escape('$buildFile /* $name in Sources */')).allMatches(text).length,
          equals(2),
          reason: '$name must appear in PBXBuildFile and PBXSourcesBuildPhase',
        );
        expect(
          RegExp(RegExp.escape('$fileRef /* $name */')).allMatches(text).length,
          equals(3),
          reason: '$name must appear in PBXBuildFile, PBXFileReference, and Runner PBXGroup',
        );
      }
    });

    test('AppDelegate.swift and ChuniIosFilePicker.swift follow Swift 5 / Xcode 16.4 safety rules', () {
      final appDelegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
      expect(appDelegate, contains('ChuniIosAudioMixer.registerAndCreate'));
      expect(appDelegate, contains('ChuniIosFilePicker.registerAndCreate'));

      final pickerSwift = File('ios/Runner/ChuniIosFilePicker.swift').readAsStringSync();
      expect(pickerSwift, contains('chuniport/ios_file_picker'));
      expect(pickerSwift, contains('pickChupackToDocuments'));
      expect(pickerSwift, contains('UTType.item'));
      expect(pickerSwift, contains('if #available(iOS 14.0, *)'));
      expect(pickerSwift, contains('startAccessingSecurityScopedResource()'));
      expect(pickerSwift, contains('stopAccessingSecurityScopedResource()'));
      expect(pickerSwift, contains('connectedScenes'));
      expect(
        pickerSwift,
        isNot(contains('UIApplication.shared.keyWindow')),
        reason: 'Must not use deprecated UIApplication.shared.keyWindow',
      );
    });
  });
}
