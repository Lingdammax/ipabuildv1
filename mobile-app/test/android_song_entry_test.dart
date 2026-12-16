import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:chuniport_mobile/app/chuni_app_controller.dart';
import 'package:chuniport_mobile/app/gameplay_screen.dart';
import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:chuniport_mobile/gameplay/renderer/note_texture_atlas.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _CountingTranscodeBridge extends DartFallbackEngine {
  int transcodeCalls = 0;

  @override
  Future<VfsVersionInfo> mount({
    String? mateRoot,
    String? packDir,
    List<String>? extraLayers,
  }) {
    return super.mount(
      mateRoot: '__nonexistent_mate__',
      packDir: packDir,
      extraLayers: extraLayers,
    );
  }

  @override
  Future<String?> transcodeAudioToWav(int cueId, String outWavPath) async {
    transcodeCalls++;
    return super.transcodeAudioToWav(cueId, outWavPath);
  }
}

void main() {
  group('Android Song Entry Resilience & AudioFocus Fix', () {
    test(
      'ChuniAudioEngine.buildGameAudioContext disables Android exclusive AudioFocus and stayAwake',
      () {
        final ctx = ChuniAudioEngine.buildGameAudioContext();
        expect(ctx.android.audioFocus, equals(AndroidAudioFocus.none));
        expect(ctx.android.usageType, equals(AndroidUsageType.game));
        expect(ctx.android.contentType, equals(AndroidContentType.music));
        expect(ctx.android.stayAwake, isFalse);
        expect(ctx.android.isSpeakerphoneOn, isFalse);

        final ios = ctx.iOS;
        expect(ios.category, equals(AVAudioSessionCategory.playback));
        expect(ios.options, contains(AVAudioSessionOptions.mixWithOthers));
      },
    );

    test(
      'directPlayableBgmExtensions enables direct .ogg on Android and guards Windows Media Foundation',
      () {
        final androidExts = ChuniAppController.directPlayableBgmExtensions(
          isAndroidOverride: true,
          isWindowsOverride: false,
        );
        expect(androidExts.first, equals('ogg'));
        expect(androidExts, containsAll(<String>['ogg', 'flac', 'mp3', 'wav']));

        final windowsExts = ChuniAppController.directPlayableBgmExtensions(
          isAndroidOverride: false,
          isWindowsOverride: true,
        );
        expect(windowsExts, isNot(contains('ogg')));
        expect(windowsExts, contains('wav'));
      },
    );

    test(
      'resolveDirectOpenAudioForSong returns extracted .ogg immediately without WAV transcode',
      () async {
        final tmp = await Directory.systemTemp.createTemp(
          'chuni_android_song_entry_',
        );
        try {
          final storage = LocalStorageService(
            storageRootOverride: tmp,
            inMemoryOnly: false,
          );
          await storage.initialize();

          final cueDir = Directory(
            p.join(
              storage.defaultPacksDirectoryPath,
              'cueFile',
              'cueFile000003',
            ),
          );
          await cueDir.create(recursive: true);
          final oggFile = File(p.join(cueDir.path, 'music0003.ogg'));
          await oggFile.writeAsBytes(List<int>.filled(256, 0x4F));

          final bridge = _CountingTranscodeBridge();
          final controller = ChuniAppController(
            storage: storage,
            bridge: bridge,
            audioEngine: ChuniAudioEngine(enableHardwareAudio: false),
            autoDetectMateFiles: false,
            enableHardwareAudio: false,
            enableWindowsDisplayControl: false,
            enableBundledStarterPack: false,
          );
          await controller.initialize();

          const song = SongEntry(
            musicId: 3,
            title: 'B.B.K.K.B.K.K.',
            artist: 'nora2r',
            genre: 'VARIETY',
            cueId: 3,
            fumens: <int, ChartFumenMeta>{},
          );

          final direct = await controller.resolveDirectOpenAudioForSong(
            song,
            allowedExtensions: const <String>['ogg', 'wav'],
          );
          expect(direct, equals(oggFile.path));
          expect(bridge.transcodeCalls, equals(0));

          controller.dispose();
        } finally {
          await tmp.delete(recursive: true);
        }
      },
    );

    test(
      'AuthenticStageSpriteSpecs.isVerifiedRealStagePath identifies non-DUMMY stages without GPU readback',
      () {
        expect(
          AuthenticStageSpriteSpecs.isVerifiedRealStagePath(
            'data/A000/stage/stage000011/CHU_UI_Stage_00011.dds',
          ),
          isTrue,
        );
        expect(
          AuthenticStageSpriteSpecs.isVerifiedRealStagePath(
            'data/A000/stage/stage024901/CHU_UI_Stage_24901.dds',
          ),
          isTrue,
        );
        expect(
          AuthenticStageSpriteSpecs.isVerifiedRealStagePath(
            'data/A000/stage/stage000001/CHU_UI_Stage_00001.dds',
          ),
          isFalse,
        );
        expect(
          AuthenticStageSpriteSpecs.isKnownDummyStagePath(
            'data/A000/stage/stage099999/CHU_UI_Stage_99999.dds',
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'GameplayScreen enters, advances clock while firing SFX, disposes, and re-enters a second song cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final controller = ChuniAppController(
          storage: LocalStorageService(inMemoryOnly: true),
          bridge: _CountingTranscodeBridge(),
          audioEngine: ChuniAudioEngine(enableHardwareAudio: false),
          autoDetectMateFiles: false,
          enableHardwareAudio: false,
          enableWindowsDisplayControl: false,
          enableBundledStarterPack: false,
        );
        await tester.runAsync(() => controller.initialize());
        addTearDown(controller.dispose);

        expect(controller.catalog.length, greaterThanOrEqualTo(2));
        final firstSong = controller.catalog[0];
        final secondSong = controller.catalog[1];

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: GameplayScreen(
              key: const ValueKey('run_1'),
              controller: controller,
              song: firstSong,
              diffIdx: 3,
              forceCanvasFallback: true,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Simulate shutter-open and hit SFX firing while gameplay clock runs.
        controller.audioEngine.triggerShutterOpen();
        controller.audioEngine.triggerHitSfx(
          NoteType.tap,
          JudgeKind.justiceCritical,
        );
        final t0 = controller.audioEngine.getSynchronizedClockMs();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 250));
        final t1 = controller.audioEngine.getSynchronizedClockMs();

        expect(controller.audioEngine.isBgmPlaying, isTrue);
        expect(t1, greaterThan(t0));
        expect(tester.takeException(), isNull);

        // Dispose first song and immediately enter a second song back-to-back.
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: GameplayScreen(
              key: const ValueKey('run_2'),
              controller: controller,
              song: secondSong,
              diffIdx: 3,
              forceCanvasFallback: true,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(controller.audioEngine.isBgmPlaying, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
