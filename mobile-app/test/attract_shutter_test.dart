import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/ui/attract_and_shutter/attract_and_shutter.dart';

/// Pure `package:flutter/widgets.dart` test host — deliberately omits MaterialApp
/// and Scaffold to prove zero Material dependency across all deliverables!
Widget _pureWidgetsHost(Widget child, {Size size = const Size(1920, 1080)}) {
  return MediaQuery(
    data: MediaQueryData(size: size, devicePixelRatio: 1.0),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: DefaultTextStyle(
        style: const TextStyle(
          color: Color(0xFF0F1B33),
          fontSize: 16,
          decoration: TextDecoration.none,
        ),
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: child,
        ),
      ),
    ),
  );
}

PlayerProfile _sampleProfile({
  String id = 'p-1',
  String name = 'YUME-X',
  double rating = 16.85,
  int playCount = 42,
}) {
  return PlayerProfile(
    id: id,
    displayName: name,
    accessCode20: '01234567890123456789',
    felicaIdm: '012E456789ABCDEF',
    totalRating: rating,
    playCount: playCount,
    playMode: PlayMode.freePlayAllSongs,
  );
}

VfsVersionInfo _sampleVersionInfo() {
  return const VfsVersionInfo(
    gameName: 'CHUNITHM X-VERSE',
    verMajor: 2,
    verMinor: 50,
    verRelease: 0,
    totalSongs: 2245,
    engineBackend: EngineBackendKind.dartFallback,
    loadedNativeSymbols: <String>[],
    layers: <VfsLayerInfo>[],
  );
}

void main() {
  late ArcadeTextureAtlas testAtlas;
  late ArcadeA000Catalog testCatalog;

  setUp(() {
    // Isolate tests from disk I/O so widget pumps finish deterministically.
    testAtlas = ArcadeTextureAtlas(autoDetectDefaultDirs: false);
    testCatalog = ArcadeA000Catalog(autoDetectDefaultDirs: false);
  });

  tearDown(() {
    testAtlas.dispose();
  });

  group('Anti-AI-Slop & Zero Material Audit', () {
    test('lib/ui/attract_and_shutter has zero Material imports or banned widgets',
        () {
      final dir = Directory('lib/ui/attract_and_shutter');
      expect(dir.existsSync(), isTrue);

      final dartFiles = dir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();
      expect(dartFiles.length, greaterThanOrEqualTo(5));

      final bannedRe = RegExp(
        r'package:flutter/material\.dart|AppBar|(?<![A-Za-z])Card\(|ListTile|(?<![A-Za-z])Chip\(|OutlinedButton|ElevatedButton|FilledButton|FloatingActionButton|Icons\.|Scaffold|TextField|0xFF070A14|0xFF10172A|0xFF162038|ChuniColors\.bgDeep|ChuniColors\.bgPanel|ChuniColors\.bgCard',
      );

      final violations = <String>[];
      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        for (final match in bannedRe.allMatches(content)) {
          violations.add('${file.path}: ${match.group(0)}');
        }
      }
      expect(violations, isEmpty, reason: 'Banned tokens found: $violations');
    });
  });

  group('ArcadeBrightSkyBackdrop', () {
    testWidgets('renders cleanly in animated and static deterministic modes',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _pureWidgetsHost(
          ArcadeBrightSkyBackdrop(
            atlas: testAtlas,
            animate: false,
            staticPhase: 0.35,
            child: const Center(child: Text('SKY CHILD')),
          ),
          size: const Size(1280, 720),
        ),
      );
      await tester.pump();

      expect(find.text('SKY CHILD'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);

      await tester.pumpWidget(
        _pureWidgetsHost(
          ArcadeBrightSkyBackdrop(
            atlas: testAtlas,
            animate: true,
            showMechaBelts: true,
            showPrismWatermark: true,
            showSunFlare: true,
          ),
          size: const Size(1280, 720),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(ArcadeBrightSkyBackdrop), findsOneWidget);
    });
  });

  group('ArcadeAttractScreen', () {
    testWidgets(
      'renders authentic X-VERSE attract screen with zero dev buttons and plays title audio',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final audio = ChuniAudioEngine(enableHardwareAudio: false);
        addTearDown(audio.dispose);

        bool started = false;
        final profile = _sampleProfile();

        await tester.pumpWidget(
          _pureWidgetsHost(
            ArcadeAttractScreen(
              atlas: testAtlas,
              a000Catalog: testCatalog,
              audioEngine: audio,
              versionInfo: _sampleVersionInfo(),
              networkSyncMode: NetworkSyncMode.offlineLocalOnly,
              activeProfile: profile,
              profiles: <PlayerProfile>[profile],
              enableAnimation: false,
              onTapToStart: () => started = true,
            ),
            size: const Size(1280, 720),
          ),
        );
        await tester.pump();

        // Core authentic arcade elements present
        expect(find.byKey(const Key('attract_touch_to_start')), findsOneWidget);
        expect(find.byKey(const Key('attract_player_switch_pill')), findsOneWidget);
        expect(find.byKey(const Key('attract_sega_logo')), findsOneWidget);
        expect(find.byKey(const Key('attract_allnet_logo')), findsOneWidget);
        expect(find.byKey(const Key('attract_credit_marquee')), findsOneWidget);
        expect(find.text('TOUCH AIME / TAP TO START'), findsWidgets);
        expect(find.text('YUME-X'), findsOneWidget);
        expect(find.text('FREE PLAY'), findsWidgets);
        expect(find.text('CREDIT(S) 0'), findsOneWidget);
        expect(find.text('v2.50 X-VERSE'), findsOneWidget);

        // Zero engineering/dev buttons on Title Screen
        for (final forbidden in const <String>[
          '探测路径',
          'JSON 预览',
          '导入包',
          '校准',
          '无线手台',
          'Rust Native FFI',
          'Wi-Fi 无线触控手台模式',
          '网络源与资源包中心',
        ]) {
          expect(find.textContaining(forbidden), findsNothing);
        }

        // Audio triggers: titleAttract BGM only (mismatched titleCall voice removed)
        expect(audio.activeSystemBgm, ArcadeBgmKind.titleAttract);
        expect(audio.lastTriggeredVoice, isNull);
        expect(audio.triggeredVoiceCount, 0);

        // Tap Touch-to-Start fires cardScan/confirm SFX + callback
        final beforeSfxCount = audio.triggeredSfxCount;
        await tester.tap(find.byKey(const Key('attract_touch_to_start')));
        await tester.pump();

        expect(started, isTrue);
        expect(audio.triggeredSfxCount, greaterThanOrEqualTo(beforeSfxCount + 2));
        expect(audio.lastTriggeredSfx, SfxKind.confirm);
      },
    );

    testWidgets('supports Enter key start and opens embedded Aime Entry overlay on player pill tap',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final audio = ChuniAudioEngine(enableHardwareAudio: false);
      addTearDown(audio.dispose);

      int startCount = 0;
      final profile = _sampleProfile();

      await tester.pumpWidget(
        _pureWidgetsHost(
          ArcadeAttractScreen(
            atlas: testAtlas,
            a000Catalog: testCatalog,
            audioEngine: audio,
            activeProfile: profile,
            profiles: <PlayerProfile>[profile],
            enableAnimation: false,
            onTapToStart: () => startCount++,
          ),
          size: const Size(1280, 720),
        ),
      );
      await tester.pump();

      // Press Enter to start
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(startCount, 1);

      // Tap player switch pill -> opens bright ArcadeEntryProfileOverlay
      await tester.tap(find.byKey(const Key('attract_player_switch_pill')));
      await tester.pump();
      expect(find.byKey(const Key('attract_embedded_entry_overlay')),
          findsOneWidget);
      expect(find.text('AIME CARD ENTRY'), findsWidgets);
    });
  });

  group('ArcadeEntryProfileOverlay', () {
    testWidgets(
      'selects existing card, validates & creates new card via pure EditableText, and supports guest entry',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final audio = ChuniAudioEngine(enableHardwareAudio: false);
        addTearDown(audio.dispose);

        final p1 = _sampleProfile(id: 'p-1', name: 'ALPHA', rating: 15.60);
        final p2 = _sampleProfile(id: 'p-2', name: 'BETA', rating: 17.12);
        PlayerProfile? selected;
        PlayerProfile? created;
        PlayerProfile? confirmed;
        bool guestEntered = false;

        await tester.pumpWidget(
          _pureWidgetsHost(
            ArcadeEntryProfileOverlay(
              profiles: <PlayerProfile>[p1, p2],
              activeProfileId: p1.id,
              atlas: testAtlas,
              a000Catalog: testCatalog,
              audioEngine: audio,
              showBackdrop: true,
              enableAnimation: false,
              onSelectProfile: (p) => selected = p,
              onCreateProfile: (p) => created = p,
              onConfirmEntry: (p) => confirmed = p,
              onGuestEntry: () => guestEntered = true,
            ),
            size: const Size(1280, 720),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('entry_nameplate_preview')), findsOneWidget);
        expect(find.text('ALPHA'), findsWidgets);
        expect(find.text('BETA'), findsOneWidget);

        // Select second profile
        await tester.tap(find.byKey(const Key('entry_profile_item_p-2')));
        await tester.pump();
        expect(selected?.id, 'p-2');
        expect(audio.lastTriggeredSfx, SfxKind.cardScan);

        // Confirm entry with selected profile
        await tester.tap(find.byKey(const Key('entry_confirm_enter_btn')));
        await tester.pump();
        expect(confirmed?.id, 'p-2');

        // Guest entry button
        await tester.tap(find.byKey(const Key('entry_guest_btn')));
        await tester.pump();
        expect(guestEntered, isTrue);

        // Switch to Register New Card tab (pure EditableText, zero Material TextField)
        await tester.tap(find.byKey(const Key('entry_tab_create')));
        await tester.pump();

        expect(find.byType(EditableText), findsNWidgets(3));
        expect(find.byKey(const Key('entry_create_name_input')), findsOneWidget);

        // Randomize codes and enter a custom player name
        await tester.tap(find.byKey(const Key('entry_random_access_btn')));
        await tester.tap(find.byKey(const Key('entry_random_felica_btn')));
        await tester.enterText(
          find.byKey(const Key('entry_create_name_input')),
          'KIRA-250',
        );
        await tester.pump();

        // Issue new Aime card
        await tester.tap(find.byKey(const Key('entry_create_submit_btn')));
        await tester.pump();

        expect(created, isNotNull);
        expect(created!.displayName, 'KIRA-250');
        expect(ArcadeAimeCardUtils.isValidAccessCode20(created!.accessCode20),
            isTrue);
        expect(ArcadeAimeCardUtils.isValidFelicaIdm(created!.felicaIdm), isTrue);
        expect(selected?.displayName, 'KIRA-250');
      },
    );
  });

  group('ArcadeShutterTransition & ArcadeShutterController', () {
    test('exposes exact 780ms (280/180/320ms) timing constants and deterministic pinnedProgress',
        () {
      expect(ArcadeShutterController.closeDuration,
          const Duration(milliseconds: 280));
      expect(ArcadeShutterController.holdDuration,
          const Duration(milliseconds: 180));
      expect(ArcadeShutterController.openDuration,
          const Duration(milliseconds: 320));
      expect(ArcadeShutterController.totalDuration,
          const Duration(milliseconds: 780));

      final openSnap = ArcadeShutterSnapshot.fromPinnedProgress(0.0);
      expect(openSnap.phase, ArcadeShutterPhase.idle);
      expect(openSnap.isVisible, isFalse);
      expect(openSnap.doorClosure, 0.0);

      final midSlamSnap = ArcadeShutterSnapshot.fromPinnedProgress(0.38);
      expect(midSlamSnap.phase, ArcadeShutterPhase.closing);
      expect(midSlamSnap.isVisible, isTrue);
      expect(midSlamSnap.doorClosure, greaterThan(0.75));
      expect(midSlamSnap.doorClosure, lessThan(0.95));

      final lockedSnap = ArcadeShutterSnapshot.fromPinnedProgress(0.50);
      expect(lockedSnap.phase, ArcadeShutterPhase.holding);
      expect(lockedSnap.isVisible, isTrue);
      expect(lockedSnap.isLocked, isTrue);
      expect(lockedSnap.doorClosure, 1.0);
      expect(lockedSnap.emblemOpacity, 1.0);
      expect(lockedSnap.flashIntensity, 1.0);

      final doneSnap = ArcadeShutterSnapshot.fromPinnedProgress(1.0);
      expect(doneSnap.phase, ArcadeShutterPhase.idle);
      expect(doneSnap.isVisible, isFalse);
    });

    testWidgets(
      'runs 280ms Close -> 180ms Hold (midpoint route swap) -> 320ms Open with shutterClose/shutterOpen SFX',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final controller = ArcadeShutterController();
        addTearDown(controller.dispose);

        final audio = ChuniAudioEngine(enableHardwareAudio: false);
        addTearDown(audio.dispose);

        String activeRoute = 'TITLE';

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              return _pureWidgetsHost(
                ArcadeShutterTransition(
                  controller: controller,
                  atlas: testAtlas,
                  audioEngine: audio,
                  child: Center(
                    child: GestureDetector(
                      key: const Key('trigger_shutter_btn'),
                      onTap: () {
                        controller.runTransition(
                          subtitle: 'MUSIC SELECT',
                          onMidpointSwap: () {
                            setState(() => activeRoute = 'SONG_SELECT');
                          },
                        );
                      },
                      child: Text('ROUTE:$activeRoute'),
                    ),
                  ),
                ),
                size: const Size(1280, 720),
              );
            },
          ),
        );
        await tester.pump();

        expect(find.text('ROUTE:TITLE'), findsOneWidget);
        expect(find.byKey(const Key('arcade_shutter_overlay')), findsNothing);
        expect(controller.phase, ArcadeShutterPhase.idle);

        // Trigger transition
        await tester.tap(find.byKey(const Key('trigger_shutter_btn')));
        await tester.pump(); // t = 0ms

        expect(audio.lastTriggeredSfx, SfxKind.shutterClose);
        expect(controller.isActive, isTrue);

        // Mid-close (140ms): closing, route has NOT swapped yet
        await tester.pump(const Duration(milliseconds: 140));
        expect(controller.phase, ArcadeShutterPhase.closing);
        expect(find.byKey(const Key('arcade_shutter_overlay')), findsOneWidget);
        expect(activeRoute, 'TITLE');

        // Complete 280ms close -> enters Hold & executes midpoint swap while occluded
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(); // flush microtask for Hold + onMidpointSwap
        expect(controller.phase, ArcadeShutterPhase.holding);
        expect(controller.isLocked, isTrue);
        expect(controller.doorClosure, 1.0);
        expect(activeRoute, 'SONG_SELECT');

        // Advance past 180ms Hold -> triggers shutterOpen SFX & enters Opening
        await tester.pump(const Duration(milliseconds: 190));
        await tester.pump();
        expect(audio.lastTriggeredSfx, SfxKind.shutterOpen);
        expect(controller.phase, ArcadeShutterPhase.opening);

        // Advance past 320ms Open -> returns cleanly to idle
        await tester.pump(const Duration(milliseconds: 340));
        await tester.pump();
        expect(controller.phase, ArcadeShutterPhase.idle);
        expect(controller.isActive, isFalse);
        expect(find.byKey(const Key('arcade_shutter_overlay')), findsNothing);
        expect(find.text('ROUTE:SONG_SELECT'), findsOneWidget);
      },
    );

    testWidgets('supports deterministic pinnedProgress for 0.38 mid-slam and 0.50 locked captures',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // pinnedProgress = 0.0 -> hidden
      await tester.pumpWidget(
        _pureWidgetsHost(
          ArcadeShutterTransition(
            atlas: testAtlas,
            pinnedProgress: 0.0,
            child: const Center(child: Text('UNDERLYING')),
          ),
          size: const Size(1280, 720),
        ),
      );
      expect(find.byKey(const Key('arcade_shutter_overlay')), findsNothing);

      // pinnedProgress = 0.38 -> visible mid-slam jaws
      await tester.pumpWidget(
        _pureWidgetsHost(
          ArcadeShutterTransition(
            atlas: testAtlas,
            pinnedProgress: 0.38,
            pinnedSubtitle: 'MUSIC SELECT',
            child: const Center(child: Text('UNDERLYING')),
          ),
          size: const Size(1280, 720),
        ),
      );
      expect(find.byKey(const Key('arcade_shutter_overlay')), findsOneWidget);

      // pinnedProgress = 0.50 -> visible locked & glowing
      await tester.pumpWidget(
        _pureWidgetsHost(
          ArcadeShutterTransition(
            atlas: testAtlas,
            pinnedProgress: 0.50,
            pinnedSubtitle: 'TRACK START',
            child: const Center(child: Text('UNDERLYING')),
          ),
          size: const Size(1280, 720),
        ),
      );
      expect(find.byKey(const Key('arcade_shutter_overlay')), findsOneWidget);
    });
  });
}
