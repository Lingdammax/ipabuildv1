import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuniport_mobile/app/chuni_app_controller.dart';
import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:chuniport_mobile/main.dart';
import 'package:chuniport_mobile/ui/attract_and_shutter/attract_and_shutter.dart';
import 'package:chuniport_mobile/ui/flow/flow.dart';
import 'package:chuniport_mobile/ui/header_and_userbox/header_and_userbox.dart';
import 'package:chuniport_mobile/ui/result/result.dart';
import 'package:chuniport_mobile/ui/select/select.dart';

Widget _wrapLegacyMaterialHost(
  Widget child, {
  Size surfaceSize = const Size(1024, 900),
}) {
  return MaterialApp(
    theme: buildChuniTheme(),
    home: MediaQuery(
      data: MediaQueryData(size: surfaceSize),
      child: child,
    ),
  );
}

ChuniAppController _offlineController() {
  return ChuniAppController(
    storage: LocalStorageService(inMemoryOnly: true),
    bridge: DartFallbackEngine(),
    autoDetectMateFiles: false,
    enableHardwareAudio: false,
  );
}

void main() {
  group('ChuniFlowUtils & TimingStats unit checks', () {
    test('generates valid 20-digit access code and 16-hex FeliCa IDm', () {
      for (int i = 0; i < 20; i++) {
        final code = ChuniFlowUtils.generateAccessCode20();
        expect(code.length, 20);
        expect(ChuniFlowUtils.isValidAccessCode20(code), isTrue);
        expect(code.startsWith('3'), isFalse);

        final idm = ChuniFlowUtils.generateFelicaIdm();
        expect(idm.length, 16);
        expect(ChuniFlowUtils.isValidFelicaIdm(idm), isTrue);
      }
      expect(ChuniFlowUtils.isValidAccessCode20('30001234567890123456'), isFalse);
      expect(ChuniFlowUtils.isValidFelicaIdm('ZZZZ1234567890AB'), isFalse);
      expect(ChuniFlowUtils.formatScore(1009420), '1,009,420');
      expect(ChuniFlowUtils.formatScore(985000), '0,985,000');
      expect(ChuniFlowUtils.formatCount(2245), '2,245');
    });

    test('computes mean, stdDev, histogram bins, and offset suggestion', () {
      final deltas = List<double>.filled(20, 14.0);
      final stats = TimingStats.fromDeltas(deltas);
      expect(stats.sampleCount, 20);
      expect(stats.meanMs, closeTo(14.0, 0.01));
      expect(stats.stdDevMs, closeTo(0.0, 0.01));
      expect(stats.hasSuggestion, isTrue);
      expect(stats.suggestedOffsetDeltaMs, -14.0);
      expect(stats.bins.reduce((a, b) => a + b), 20);
    });
  });

  group('Phase 2 Authentic Arcade Flow (Attract -> Entry -> Select -> UserBox -> Result -> F1 Test)',
      () {
    testWidgets('Attract -> Aime Entry profile creation -> Song Select',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final controller = _offlineController();
      addTearDown(controller.dispose);
      await tester.runAsync(() => controller.initialize());

      await tester.pumpWidget(
        ChuniMateApp(
          controller: controller,
          initialQaScreen: 'entry',
          forceCanvasFallback: true,
          enableTitleAnimation: false,
          enableShutterTransitions: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(ArcadeAttractScreen), findsOneWidget);
      expect(find.byType(ArcadeEntryProfileOverlay), findsOneWidget);

      // Confirm entry enters Song Select cleanly
      await tester.tap(find.byKey(const Key('entry_confirm_enter_btn')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byType(SongSelectScreen), findsOneWidget);
      expect(find.byType(ArcadePlayerHeaderBar), findsOneWidget);
    });

    testWidgets('UserBox updates loadout & settings and persists in controller',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final controller = _offlineController();
      addTearDown(controller.dispose);
      await tester.runAsync(() => controller.initialize());

      await tester.pumpWidget(
        ChuniMateApp(
          controller: controller,
          initialQaScreen: 'userbox',
          forceCanvasFallback: true,
          enableTitleAnimation: false,
          enableShutterTransitions: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.byType(ArcadeUserBoxOverlay), findsOneWidget);
      expect(find.byType(ArcadePenguinAvatar), findsWidgets);

      // Update loadout directly via controller and confirm notification
      await controller.updateLoadout(
        controller.loadout.copyWith(
          trophyName: 'X-VERSE MASTER',
          trophyRareType: 5,
        ),
      );
      await tester.pump();
      expect(controller.loadout.trophyName, 'X-VERSE MASTER');
    });

    testWidgets('Pinned ArcadeShutterTransition renders clean mechanical jaws at 0.44',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final atlas = ArcadeTextureAtlas(autoDetectDefaultDirs: false);
      addTearDown(atlas.dispose);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 720)),
            child: ArcadeShutterTransition(
              atlas: atlas,
              pinnedProgress: 0.44,
              pinnedSubtitle: 'TRACK 1  NOW LOADING...',
              child: const ColoredBox(color: Color(0xFFFFFDF2)),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('arcade_shutter_overlay')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Result screen displays SSS+, rating delta & opens F1 Test Menu cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final controller = _offlineController();
      addTearDown(controller.dispose);
      await tester.runAsync(() => controller.initialize());

      await tester.pumpWidget(
        ChuniMateApp(
          controller: controller,
          initialQaScreen: 'result',
          forceCanvasFallback: true,
          enableTitleAnimation: false,
          enableShutterTransitions: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.byType(ArcadeResultScreen), findsOneWidget);
      expect(find.byKey(const Key('arcade_result_giant_score')), findsOneWidget);

      // F1 opens SYSTEM TEST MENU from Result too
      await tester.sendKeyDownEvent(LogicalKeyboardKey.f1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.f1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ArcadeTestMenuScreen), findsOneWidget);

      await tester.tap(find.textContaining('EXIT TEST MODE').first);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ArcadeResultScreen), findsOneWidget);
    });
  });

  group('PracticeHudOverlay widget tests', () {
    testWidgets(
        'controls A-B loop, speed 0.5x~1.5x, auto-play, pause/restart/exit & collapse',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      double playbackRate = 1.0;
      bool autoPlay = false;
      bool isPaused = false;
      double? aPoint;
      double? bPoint;
      bool abEnabled = false;
      int jumpACount = 0;
      int restartCount = 0;
      int exitCount = 0;

      await tester.pumpWidget(
        _wrapLegacyMaterialHost(
          Scaffold(
            body: Stack(
              children: [
                StatefulBuilder(
                  builder: (ctx, setState) {
                    return PracticeHudOverlay(
                      currentMs: 24500,
                      totalDurationMs: 120000,
                      playbackRate: playbackRate,
                      autoPlay: autoPlay,
                      isPaused: isPaused,
                      abLoopEnabled: abEnabled,
                      abStartMs: aPoint,
                      abEndMs: bPoint,
                      onSetPointA: () => setState(() {
                        aPoint = 24500;
                        abEnabled = aPoint != null && bPoint != null;
                      }),
                      onSetPointB: () => setState(() {
                        bPoint = 48000;
                        abEnabled = aPoint != null && bPoint != null;
                      }),
                      onClearAbLoop: () => setState(() {
                        aPoint = null;
                        bPoint = null;
                        abEnabled = false;
                      }),
                      onJumpToA: () => jumpACount++,
                      onPlaybackRateChanged: (r) =>
                          setState(() => playbackRate = r),
                      onToggleAutoPlay: (v) => setState(() => autoPlay = v),
                      onTogglePause: () =>
                          setState(() => isPaused = !isPaused),
                      onRestart: () => restartCount++,
                      onExit: () => exitCount++,
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('练习控制台'), findsOneWidget);
      expect(find.text('1.00x'), findsOneWidget);

      await tester.tap(find.byKey(const Key('practice_btn_set_a')));
      await tester.pump();
      expect(aPoint, 24500);

      await tester.tap(find.byKey(const Key('practice_btn_set_b')));
      await tester.pump();
      expect(bPoint, 48000);
      expect(abEnabled, isTrue);

      await tester.tap(find.byKey(const Key('practice_btn_jump_a')));
      await tester.pump();
      expect(jumpACount, 1);

      await tester.tap(find.byKey(const Key('practice_btn_clear_ab')));
      await tester.pump();
      expect(aPoint, isNull);
      expect(bPoint, isNull);
      expect(abEnabled, isFalse);

      await tester.tap(find.byKey(const Key('practice_speed_dec')));
      await tester.pump();
      expect(playbackRate, closeTo(0.9, 0.001));
      expect(find.text('0.90x'), findsOneWidget);

      await tester.tap(find.byKey(const Key('practice_speed_inc')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('practice_speed_inc')));
      await tester.pump();
      expect(playbackRate, closeTo(1.1, 0.001));

      await tester.tap(find.byKey(const Key('practice_autoplay_chip')));
      await tester.tap(find.byKey(const Key('practice_btn_pause')));
      await tester.tap(find.byKey(const Key('practice_btn_restart')));
      await tester.tap(find.byKey(const Key('practice_btn_exit')));
      await tester.pump();

      expect(autoPlay, isTrue);
      expect(isPaused, isTrue);
      expect(restartCount, 1);
      expect(exitCount, 1);

      await tester.tap(find.byKey(const Key('practice_hud_toggle')));
      await tester.pumpAndSettle();
      expect(find.text('练习控制台'), findsNothing);
      expect(find.text('AUTO'), findsOneWidget);

      await tester.tap(find.byKey(const Key('practice_hud_toggle')));
      await tester.pumpAndSettle();
      expect(find.text('练习控制台'), findsOneWidget);
    });
  });
}
