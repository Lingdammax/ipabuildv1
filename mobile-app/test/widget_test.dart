import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuniport_mobile/app/chuni_app_controller.dart';
import 'package:chuniport_mobile/app/gameplay_screen.dart';
import 'package:chuniport_mobile/app/showcase_capture_runner.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:chuniport_mobile/input/input.dart';
import 'package:chuniport_mobile/main.dart';
import 'package:chuniport_mobile/ui/attract_and_shutter/attract_and_shutter.dart';
import 'package:chuniport_mobile/ui/flow/flow.dart';
import 'package:chuniport_mobile/ui/header_and_userbox/header_and_userbox.dart';
import 'package:chuniport_mobile/ui/result/result.dart';
import 'package:chuniport_mobile/ui/select/select.dart';

ChuniAppController _createTestController() {
  return ChuniAppController(
    storage: LocalStorageService(inMemoryOnly: true),
    bridge: DartFallbackEngine(),
    autoDetectMateFiles: false,
    enableHardwareAudio: false,
  );
}

Future<void> _pumpThroughShutter(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 220));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 360));
  await tester.pump();
}

void main() {
  group('Phase 2 Zero Material Leakage & Daylight Theme Audit', () {
    test('main.dart & showcase_capture_runner.dart have zero Material widgets or #070A14',
        () {
      final bannedRe = RegExp(
        r'package:flutter/material\.dart|Scaffold\(|AppBar\(|(?<![A-Za-z])Card\(|FilledButton|IconButton|SegmentedButton|Icons\.|CircularProgressIndicator|0xFF070A14|0xFF10172A|0xFF162038',
      );
      for (final path in const <String>[
        'lib/main.dart',
        'lib/app/showcase_capture_runner.dart',
      ]) {
        final content = File(path).readAsStringSync();
        final matches =
            bannedRe.allMatches(content).map((m) => m.group(0)).toList();
        expect(matches, isEmpty, reason: '$path contains banned tokens: $matches');
      }

      // theme.dart must be bright daylight X-VERSE (no #070A14 dark defaults)
      final themeSrc = File('lib/core_types/theme.dart').readAsStringSync();
      expect(themeSrc.toUpperCase().contains('070A14'), isFalse);
      expect(ChuniColors.bgDeep, const Color(0xFFFFFDF2));
      expect(ChuniColors.xverseYellow, const Color(0xFFFFE100));
      expect(ChuniColors.xverseCyan, const Color(0xFF00C8FF));
      expect(ChuniColors.xverseInk, const Color(0xFF1A2233));
      expect(buildChuniTheme().brightness, Brightness.light);
    });

    test('parseCaptureShowcaseOutputDir parses CLI flags accurately', () {
      expect(
        parseCaptureShowcaseOutputDir(
          const ['--capture-showcase', 'E:/ChuniPort/RELEASE/visual_qa_round1'],
        ),
        'E:/ChuniPort/RELEASE/visual_qa_round1',
      );
      expect(
        parseCaptureShowcaseOutputDir(
          const ['--capture-showcase=E:/tmp/out'],
        ),
        'E:/tmp/out',
      );
      expect(parseCaptureShowcaseOutputDir(const ['--other']), isNull);
    });
  });

  group('ChuniMate Phase 2 Authentic Arcade End-to-End Integration', () {
    testWidgets(
      'full loop: Attract -> Entry -> Shutter -> Song Select -> UserBox -> Gameplay -> Result -> F1 Test Menu',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final controller = _createTestController();
        addTearDown(controller.dispose);
        await tester.runAsync(() => controller.initialize());

        await tester.pumpWidget(
          ChuniMateApp(
            controller: controller,
            forceCanvasFallback: true,
            enableTitleAnimation: false,
            enableShutterTransitions: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        // 1. Authentic Attract Title Screen (ZERO dev buttons!)
        expect(find.byType(ArcadeAttractScreen), findsOneWidget);
        expect(find.byKey(const Key('btn_network_pack_center')), findsNothing);
        expect(find.byKey(const Key('btn_wifi_controller')), findsNothing);
        expect(controller.catalog, isNotEmpty);

        // 2. Open Aime Entry Profile Overlay & return
        await tester.tap(find.byKey(const Key('attract_player_switch_pill')));
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byType(ArcadeEntryProfileOverlay), findsOneWidget);

        await tester.tap(find.byKey(const Key('entry_back_btn')));
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byType(ArcadeEntryProfileOverlay), findsNothing);

        // 3. Touch-to-Start -> Mechanical Shutter -> Song Select + Persistent Header
        await tester.tap(find.byKey(const Key('attract_touch_to_start')));
        await _pumpThroughShutter(tester);
        expect(find.byType(SongSelectScreen), findsOneWidget);
        expect(find.byType(ArcadePlayerHeaderBar), findsOneWidget);

        // 4. Open ArcadeUserBoxOverlay via Persistent Header USER BOX button
        await tester.tap(find.text('USER BOX'));
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byType(ArcadeUserBoxOverlay), findsOneWidget);

        // Close UserBox overlay cleanly, then launch Gameplay via DECIDE / PLAY
        await tester.tap(find.text('CLOSE'));
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byType(ArcadeUserBoxOverlay), findsNothing);

        await tester.tap(find.byKey(const Key('start_play_button')));
        await _pumpThroughShutter(tester);
        await tester.pump(const Duration(milliseconds: 200));

        // 5. GameplayScreen running with default HiddenImmersiveTouchpad & PracticeHudOverlay
        expect(find.byType(GameplayScreen), findsOneWidget);
        expect(find.byType(HiddenImmersiveTouchpad), findsOneWidget);
        expect(find.byType(GroundSliderWidget), findsNothing);
        expect(find.byType(PracticeHudOverlay), findsOneWidget);

        // Expand practice overlay -> Pause -> Finish Now -> Shutter -> ArcadeResultScreen
        await tester.tap(find.byKey(const Key('practice_hud_toggle')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.byKey(const Key('practice_btn_pause')));
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.byKey(const Key('gameplay_pause_finish_now')),
          findsOneWidget,
        );
        await tester.ensureVisible(
          find.byKey(const Key('gameplay_pause_finish_now')),
        );
        await tester.tap(find.byKey(const Key('gameplay_pause_finish_now')));
        await _pumpThroughShutter(tester);

        // 6. ArcadeResultScreen + Persistent Header -> return to Song Select
        expect(find.byType(ArcadeResultScreen), findsOneWidget);
        expect(find.byType(ArcadePlayerHeaderBar), findsOneWidget);
        expect(find.byKey(const Key('arcade_result_giant_score')), findsOneWidget);

        await tester.tap(find.byKey(const Key('arcade_result_btn_next')));
        await _pumpThroughShutter(tester);
        expect(find.byType(SongSelectScreen), findsOneWidget);

        // 7. Press F1 -> Sega ALLS SYSTEM TEST MENU -> Exit back to Song Select
        await tester.sendKeyDownEvent(LogicalKeyboardKey.f1);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.f1);
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byType(ArcadeTestMenuScreen), findsOneWidget);
        expect(find.textContaining('SYSTEM TEST MENU'), findsOneWidget);

        await tester.tap(find.textContaining('EXIT TEST MODE').first);
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byType(SongSelectScreen), findsOneWidget);
      },
    );

    testWidgets('QA route flags jump directly to Phase 2 Result, UserBox, and Test Menu',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final resultController = _createTestController();
      addTearDown(resultController.dispose);
      await tester.runAsync(() => resultController.initialize());

      await tester.pumpWidget(
        ChuniMateApp(
          controller: resultController,
          initialQaScreen: 'result',
          forceCanvasFallback: true,
          enableTitleAnimation: false,
          enableShutterTransitions: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byType(ArcadeResultScreen), findsOneWidget);
      expect(find.byType(ArcadePlayerHeaderBar), findsOneWidget);

      final testController = _createTestController();
      addTearDown(testController.dispose);
      await tester.runAsync(() => testController.initialize());

      await tester.pumpWidget(
        ChuniMateApp(
          key: const ValueKey('qa_test_menu'),
          controller: testController,
          initialQaScreen: 'wireless',
          forceCanvasFallback: true,
          enableTitleAnimation: false,
          enableShutterTransitions: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byType(ArcadeTestMenuScreen), findsOneWidget);
      expect(find.textContaining('WIRELESS SLIDER'), findsWidgets);
    });

    testWidgets(
        'GameplayScreen clears stale BGM source on boot and exit so tracks never overlap',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final controller = _createTestController();
      addTearDown(controller.dispose);
      await tester.runAsync(() => controller.initialize());

      await controller.audioEngine.loadBgm('stale_previous_song.wav');
      expect(controller.audioEngine.loadedBgmPath, 'stale_previous_song.wav');

      final song = controller.firstPlayableSong!;
      int exitCount = 0;

      await tester.pumpWidget(
        WidgetsApp(
          color: ChuniColors.xverseYellow,
          localizationsDelegates: chuniLocalizationsDelegates(),
          pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) {
            return PageRouteBuilder<T>(
              settings: settings,
              pageBuilder: (context, animation, secondaryAnimation) =>
                  builder(context),
            );
          },
          home: GameplayScreen(
            controller: controller,
            song: song,
            diffIdx: 3,
            forceCanvasFallback: true,
            onExit: () => exitCount++,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));

      expect(controller.audioEngine.loadedBgmPath, isNull);

      await tester.tap(find.byKey(const Key('practice_hud_toggle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('practice_btn_exit')));
      await tester.pump(const Duration(milliseconds: 100));

      expect(exitCount, 1);
      expect(controller.audioEngine.isBgmPlaying, isFalse);
      expect(controller.audioEngine.loadedBgmPath, isNull);
    });
  });
}
