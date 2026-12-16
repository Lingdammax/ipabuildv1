import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:chuniport_mobile/app/chuni_app_controller.dart';
import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:chuniport_mobile/main.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Audio engine test double whose [initialize] hangs indefinitely (simulating
/// an Android/emulator platform audio deadlock).
class _HangingAudioEngine extends ChuniAudioEngine {
  _HangingAudioEngine() : super(enableHardwareAudio: false);

  final Completer<void> neverCompletes = Completer<void>();
  int initCallCount = 0;

  @override
  Future<void> initialize() {
    initCallCount++;
    return neverCompletes.future;
  }
}

/// Engine bridge test double whose [mount] hangs indefinitely on first call.
class _HangingMountBridge extends DartFallbackEngine {
  final Completer<VfsVersionInfo> neverCompletes = Completer<VfsVersionInfo>();
  int mountCalls = 0;

  @override
  Future<VfsVersionInfo> mount({
    String? mateRoot,
    String? packDir,
    List<String>? extraLayers,
  }) {
    mountCalls++;
    if (mountCalls == 1) {
      return neverCompletes.future;
    }
    return super.mount(
      mateRoot: mateRoot,
      packDir: packDir,
      extraLayers: extraLayers,
    );
  }
}

Uint8List _buildMiniStarterChupackBytes() {
  final archive = Archive();

  void addText(String name, String text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  addText(
    'data.conf',
    '[Version]\nName=CHUNITHM\nVerMajor=2\nVerMinor=50\nVerRelease=1\n',
  );
  addText(
    'chusan_trans.txt',
    'Starter Track One|测试曲目一\n',
  );
  addText(
    'music/music0003/Music.xml',
    '''<?xml version="1.0" encoding="utf-8"?>
<MusicData>
  <disableFlag>false</disableFlag>
  <name><id>3</id><str>Starter Track One</str></name>
  <sortName>STARTERTRACKONE</sortName>
  <artistName><id>1</id><str>ChuniMate Artist</str></artistName>
  <genreNames><list><StringID><id>5</id><str>ORIGINAL</str></StringID></list></genreNames>
  <releaseTagName><id>1</id><str>v2_50</str></releaseTagName>
  <releaseDate>20260101</releaseDate>
  <firstLock>false</firstLock>
  <enableUltima>false</enableUltima>
  <cueFileName><id>3</id><str>music0003</str></cueFileName>
  <jaketFile><path>CHU_UI_Jacket_0003.dds</path></jaketFile>
  <fumens>
    <MusicFumenData>
      <type><id>3</id><str>Master</str></type>
      <enable>true</enable>
      <file><path>0003_03.c2s</path></file>
      <level>13</level>
      <levelDecimal>50</levelDecimal>
      <notesDesigner>TestDesigner</notesDesigner>
      <defaultBpm>180</defaultBpm>
    </MusicFumenData>
  </fumens>
</MusicData>
''',
  );
  addText(
    'music/music0003/0003_03.c2s',
    'VERSION\t1.08.00\t1.08.00\n'
        'MUSIC\t3\n'
        'DIFFICULT\t03\n'
        'BPM_DEF\t180\t180\t180\t180\n'
        'MET_DEF\t4\t4\n'
        'RESOLUTION\t384\n'
        'BPM\t0\t0\t180\n'
        'TAP\t1\t0\t0\t4\n',
  );
  addText(
    'extracted_ui_kit/arcade_gfx_manifest.json',
    '{"entries": []}',
  );
  final synthWav = SfxBank.generate().bytesFor(SfxKind.tap);
  archive.addFile(
    ArchiveFile(
      'extracted_audio_kit/sfx_tap.wav',
      synthWav.length,
      synthWav,
    ),
  );
  addText(
    'pack_manifest.json',
    jsonEncode(<String, dynamic>{
      'schema_version': '1.0',
      'music_count': 1,
      'files': <dynamic>[],
    }),
  );

  final encoded = ZipEncoder().encode(archive);
  return Uint8List.fromList(encoded);
}

void main() {
  group('Android Boot Resilience & Bundled Starter Pack', () {
    test(
      'ChuniAppController recovers cleanly when audioEngine.initialize hangs',
      () async {
        final hangingAudio = _HangingAudioEngine();
        final storage = LocalStorageService(inMemoryOnly: true);
        final controller = ChuniAppController(
          storage: storage,
          bridge: DartFallbackEngine(),
          audioEngine: hangingAudio,
          autoDetectMateFiles: false,
          enableHardwareAudio: false,
          enableWindowsDisplayControl: false,
          enableBundledStarterPack: false,
          initStepTimeout: const Duration(milliseconds: 120),
        );

        final sw = Stopwatch()..start();
        await controller.initialize();
        sw.stop();

        expect(controller.isReady, isTrue);
        expect(controller.isInitializing, isFalse);
        expect(controller.initStatusMessage, equals('READY'));
        expect(hangingAudio.initCallCount, equals(1));
        expect(controller.catalog, isNotEmpty);
        expect(sw.elapsedMilliseconds, lessThan(2000));

        controller.dispose();
      },
    );

    test(
      'ChuniAppController recovers cleanly when primary VFS mount hangs',
      () async {
        final hangingBridge = _HangingMountBridge();
        final storage = LocalStorageService(inMemoryOnly: true);
        final controller = ChuniAppController(
          storage: storage,
          bridge: hangingBridge,
          autoDetectMateFiles: false,
          enableHardwareAudio: false,
          enableWindowsDisplayControl: false,
          enableBundledStarterPack: false,
          initStepTimeout: const Duration(milliseconds: 120),
        );

        await controller.initialize();

        expect(controller.isReady, isTrue);
        expect(hangingBridge.mountCalls, greaterThanOrEqualTo(2));
        expect(controller.catalog, isNotEmpty);

        controller.dispose();
      },
    );

    test(
      'PackUpgradeManager skips cleanly when no bundled starter pack asset exists (lean APK)',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('chuni_lean_apk_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final storage = LocalStorageService(storageRootOverride: tempDir);
        await storage.initialize();
        await storage.updateVfsMountConfig(
          VfsMountConfig(
            mateRoot: '',
            packDir: storage.defaultPacksDirectoryPath,
          ),
        );

        final bridge = DartFallbackEngine();
        final packManager = PackUpgradeManager(
          bridge: bridge,
          storage: storage,
        );
        await packManager.mountCurrent();
        expect(packManager.hasRealMountedCharts, isFalse);

        final diff = await packManager.maybeInstallBundledStarterPack(
          assetExistsChecker: (_) async => false,
        );
        expect(diff, isNull);
        expect(packManager.hasRealMountedCharts, isFalse);

        bridge.dispose();
        packManager.dispose();
        storage.dispose();
      },
    );

    test(
      'First-boot bundled starter pack extracts, mounts real charts, binds UI/audio/trans, and skips re-extraction on second boot',
      () async {
        final tempDir =
            await Directory.systemTemp.createTemp('chuni_starter_pack_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final packBytes = _buildMiniStarterChupackBytes();
        int assetLoadCount = 0;

        // First boot: fresh writable storage with mateRoot = '' (Android-like).
        final storage1 = LocalStorageService(storageRootOverride: tempDir);
        await storage1.initialize();
        await storage1.updateVfsMountConfig(
          VfsMountConfig(
            mateRoot: '',
            packDir: storage1.defaultPacksDirectoryPath,
          ),
        );

        final controller1 = ChuniAppController(
          storage: storage1,
          bridge: DartFallbackEngine(),
          autoDetectMateFiles: false,
          enableHardwareAudio: false,
          enableWindowsDisplayControl: false,
          enableBundledStarterPack: true,
          bundledStarterPackExistsChecker: (path) async =>
              path == PackUpgradeManager.defaultBundledStarterPackAsset,
          bundledStarterPackLoader: (_) async {
            assetLoadCount++;
            return ByteData.sublistView(packBytes);
          },
        );

        final seenStatuses = <String>[];
        controller1.addListener(() {
          seenStatuses.add(controller1.initStatusMessage);
        });

        await controller1.initialize();

        expect(controller1.isReady, isTrue);
        expect(assetLoadCount, equals(1));
        expect(controller1.packManager.hasRealMountedCharts, isTrue);
        expect(controller1.catalog.length, equals(1));
        expect(controller1.catalog.first.musicId, equals(3));
        expect(controller1.catalog.first.title, equals('Starter Track One'));
        expect(
          controller1.translation.translate('Starter Track One'),
          equals('测试曲目一'),
        );
        expect(
          controller1.textureAtlas.extractedUiKitDir,
          equals(p.join(storage1.defaultPacksDirectoryPath, 'extracted_ui_kit')),
        );
        expect(
          controller1.audioEngine.isUsingNativeSfx(SfxKind.tap),
          isTrue,
        );
        expect(
          seenStatuses.any((s) => s.contains('STARTER PACK')),
          isTrue,
        );

        // Staged copy should be cleaned up to save device storage.
        final stagedFile = File(
          p.join(
            storage1.defaultStarterPackDirectoryPath,
            'ChuniMate-Starter-6Songs.chupack',
          ),
        );
        expect(stagedFile.existsSync(), isFalse);

        controller1.dispose();

        // Second boot: real charts already on disk, asset must NOT be loaded again!
        final storage2 = LocalStorageService(storageRootOverride: tempDir);
        final controller2 = ChuniAppController(
          storage: storage2,
          bridge: DartFallbackEngine(),
          autoDetectMateFiles: false,
          enableHardwareAudio: false,
          enableWindowsDisplayControl: false,
          enableBundledStarterPack: true,
          bundledStarterPackExistsChecker: (_) async => true,
          bundledStarterPackLoader: (_) async {
            assetLoadCount++;
            return ByteData.sublistView(packBytes);
          },
        );

        await controller2.initialize();

        expect(controller2.isReady, isTrue);
        expect(assetLoadCount, equals(1), reason: 'Should not re-extract on 2nd boot');
        expect(controller2.catalog.length, equals(1));
        expect(controller2.catalog.first.musicId, equals(3));

        controller2.dispose();
      },
    );

    testWidgets(
      'ChuniMateApp transitions from splash to Attract screen even if audio init hangs',
      (WidgetTester tester) async {
        final hangingAudio = _HangingAudioEngine();
        final controller = ChuniAppController(
          storage: LocalStorageService(inMemoryOnly: true),
          bridge: DartFallbackEngine(),
          audioEngine: hangingAudio,
          autoDetectMateFiles: false,
          enableHardwareAudio: false,
          enableWindowsDisplayControl: false,
          enableBundledStarterPack: false,
          initStepTimeout: const Duration(milliseconds: 80),
        );

        await tester.pumpWidget(
          ChuniMateApp(
            controller: controller,
            forceCanvasFallback: true,
            enableTitleAnimation: false,
            enableShutterTransitions: false,
          ),
        );

        // Let real async I/O inside mount() settle, then advance FakeAsync clock
        // past the 80ms audio init timeout so controller finishes boot.
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump(const Duration(milliseconds: 150));
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump();

        expect(controller.isReady, isTrue);
        expect(
          find.text('MOUNTING CLEAN-ROOM ENGINE & VFS CATALOG...'),
          findsNothing,
        );

        controller.dispose();
      },
    );
  });
}
