import 'dart:io';

import 'package:chuniport_mobile/app/chuni_app_controller.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:chuniport_mobile/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(WindowsDisplayController.channelName);

  group('WindowsDisplayController', () {
    final recordedCalls = <MethodCall>[];
    bool nativeFullscreen = false;
    bool nativeTouchGuard = false;

    setUp(() {
      recordedCalls.clear();
      nativeFullscreen = false;
      nativeTouchGuard = false;
      WindowsDisplayController.suppressForShowcaseCapture = false;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        recordedCalls.add(call);
        switch (call.method) {
          case 'setExclusiveFullscreen':
            final args = call.arguments as Map<Object?, Object?>;
            nativeFullscreen = args['enabled'] == true;
            nativeTouchGuard = nativeFullscreen;
            return nativeFullscreen;
          case 'setTouchGestureGuard':
            final args = call.arguments as Map<Object?, Object?>;
            nativeTouchGuard = args['enabled'] == true;
            return nativeTouchGuard;
          case 'getDisplayState':
            return <String, Object?>{
              'exclusiveFullscreen': nativeFullscreen,
              'touchGesturesBlocked': nativeTouchGuard,
              'isWindows': true,
            };
          default:
            throw MissingPluginException('Unknown method ${call.method}');
        }
      });
    });

    tearDown(() {
      WindowsDisplayController.suppressForShowcaseCapture = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('invokes native MethodChannel for fullscreen, touch guard, and state',
        () async {
      final display = WindowsDisplayController(
        channel: channel,
        isWindowsOverride: true,
        isTestEnvironmentOverride: false,
        suppressOverride: false,
      );
      addTearDown(display.dispose);

      int notifications = 0;
      display.addListener(() => notifications++);

      expect(display.isSupported, isTrue);
      expect(display.isExclusiveFullscreen, isFalse);
      expect(display.isTouchGesturesBlocked, isFalse);

      final entered = await display.setExclusiveFullscreen(true);
      expect(entered, isTrue);
      expect(display.isExclusiveFullscreen, isTrue);
      expect(display.isTouchGesturesBlocked, isTrue);
      expect(notifications, 1);

      final state = await display.getDisplayState();
      expect(
        state,
        const WindowsDisplayState(
          exclusiveFullscreen: true,
          touchGesturesBlocked: true,
          isWindows: true,
        ),
      );

      final guardOff = await display.setTouchGestureGuard(false);
      expect(guardOff, isFalse);
      expect(display.isTouchGesturesBlocked, isFalse);
      expect(notifications, 2);

      final exited = await display.setExclusiveFullscreen(false);
      expect(exited, isFalse);
      expect(display.isExclusiveFullscreen, isFalse);
      expect(display.isTouchGesturesBlocked, isFalse);

      expect(
        recordedCalls.map((c) => c.method).toList(),
        <String>[
          'setExclusiveFullscreen',
          'getDisplayState',
          'setTouchGestureGuard',
          'setExclusiveFullscreen',
        ],
      );
      expect(recordedCalls[0].arguments, <String, dynamic>{'enabled': true});
      expect(recordedCalls[2].arguments, <String, dynamic>{'enabled': false});
      expect(recordedCalls[3].arguments, <String, dynamic>{'enabled': false});
    });

    test('safely no-ops on non-Windows, headless flutter test, and showcase capture',
        () async {
      final nonWindows = WindowsDisplayController(
        channel: channel,
        isWindowsOverride: false,
        isTestEnvironmentOverride: false,
        suppressOverride: false,
      );
      addTearDown(nonWindows.dispose);
      expect(nonWindows.isSupported, isFalse);
      expect(await nonWindows.setExclusiveFullscreen(true), isFalse);
      expect(await nonWindows.setTouchGestureGuard(true), isFalse);
      final nonWinState = await nonWindows.getDisplayState();
      expect(nonWinState, WindowsDisplayState.unsupported);

      // Default constructor under `flutter test` detects FLUTTER_TEST and no-ops.
      final headlessDefault = WindowsDisplayController(channel: channel);
      addTearDown(headlessDefault.dispose);
      expect(headlessDefault.isHeadlessTest, isTrue);
      expect(headlessDefault.isSupported, isFalse);
      expect(await headlessDefault.setExclusiveFullscreen(true), isFalse);

      // Showcase capture mode suppresses fullscreen hijack even on Windows.
      WindowsDisplayController.suppressForShowcaseCapture = true;
      final showcaseSuppressed = WindowsDisplayController(
        channel: channel,
        isWindowsOverride: true,
        isTestEnvironmentOverride: false,
      );
      addTearDown(showcaseSuppressed.dispose);
      expect(showcaseSuppressed.isSuppressed, isTrue);
      expect(showcaseSuppressed.isSupported, isFalse);
      expect(await showcaseSuppressed.setExclusiveFullscreen(true), isFalse);

      expect(recordedCalls, isEmpty);
    });

    test('swallows MissingPluginException cleanly when native runner absent',
        () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);

      final display = WindowsDisplayController(
        channel: channel,
        isWindowsOverride: true,
        isTestEnvironmentOverride: false,
        suppressOverride: false,
      );
      addTearDown(display.dispose);

      expect(await display.setExclusiveFullscreen(true), isFalse);
      expect(await display.setTouchGestureGuard(true), isFalse);
      final state = await display.getDisplayState();
      expect(state.exclusiveFullscreen, isFalse);
      expect(state.isWindows, isTrue);
    });
  });

  group('ChuniAppController & ChuniMateApp fullscreen integration', () {
    final recordedCalls = <MethodCall>[];

    setUp(() {
      recordedCalls.clear();
      WindowsDisplayController.suppressForShowcaseCapture = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        recordedCalls.add(call);
        if (call.method == 'setExclusiveFullscreen') {
          final args = call.arguments as Map<Object?, Object?>;
          return args['enabled'] == true;
        }
        return false;
      });
    });

    tearDown(() {
      WindowsDisplayController.suppressForShowcaseCapture = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('persists toggle in LocalStorageService and reapplies on startup',
        () async {
      final tempDir = Directory.systemTemp.createTempSync('chuni_win_fs_test_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final display1 = WindowsDisplayController(
        channel: channel,
        isWindowsOverride: true,
        isTestEnvironmentOverride: false,
        suppressOverride: false,
      );
      final controller1 = ChuniAppController(
        storage: LocalStorageService(storageRootOverride: tempDir),
        bridge: DartFallbackEngine(),
        windowsDisplayController: display1,
        autoDetectMateFiles: false,
        enableHardwareAudio: false,
      );
      addTearDown(() {
        controller1.dispose();
        display1.dispose();
      });

      await controller1.initialize();
      expect(controller1.settings.windowsExclusiveFullscreen, isFalse);
      expect(recordedCalls, isEmpty);

      // Toggling ON persists and triggers native channel.
      await controller1.updateSettings(
        controller1.settings.copyWith(windowsExclusiveFullscreen: true),
      );
      expect(controller1.settings.windowsExclusiveFullscreen, isTrue);
      expect(display1.isExclusiveFullscreen, isTrue);
      expect(recordedCalls.length, 1);
      expect(recordedCalls.last.method, 'setExclusiveFullscreen');
      expect(recordedCalls.last.arguments, <String, dynamic>{'enabled': true});

      // Unrelated setting change does NOT spam fullscreen calls.
      await controller1.updateSettings(
        controller1.settings.copyWith(noteSpeed: 9.5),
      );
      expect(recordedCalls.length, 1);

      // Restart with a fresh controller reading the same storage directory:
      // saved `windowsExclusiveFullscreen: true` is applied automatically!
      recordedCalls.clear();
      final display2 = WindowsDisplayController(
        channel: channel,
        isWindowsOverride: true,
        isTestEnvironmentOverride: false,
        suppressOverride: false,
      );
      final controller2 = ChuniAppController(
        storage: LocalStorageService(storageRootOverride: tempDir),
        bridge: DartFallbackEngine(),
        windowsDisplayController: display2,
        autoDetectMateFiles: false,
        enableHardwareAudio: false,
      );
      addTearDown(() {
        controller2.dispose();
        display2.dispose();
      });

      await controller2.initialize();
      expect(controller2.settings.windowsExclusiveFullscreen, isTrue);
      expect(display2.isExclusiveFullscreen, isTrue);
      expect(recordedCalls.length, 1);
      expect(recordedCalls.first.arguments, <String, dynamic>{'enabled': true});

      // Convenience toggle turns it OFF and persists.
      final toggled = await controller2.toggleWindowsExclusiveFullscreen();
      expect(toggled, isFalse);
      expect(controller2.settings.windowsExclusiveFullscreen, isFalse);
      expect(display2.isExclusiveFullscreen, isFalse);
      expect(recordedCalls.length, 2);
      expect(recordedCalls.last.arguments, <String, dynamic>{'enabled': false});
    });

    testWidgets('F11 and Alt+Enter toggle exclusive fullscreen in ChuniMateApp',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final display = WindowsDisplayController(
        channel: channel,
        isWindowsOverride: true,
        isTestEnvironmentOverride: false,
        suppressOverride: false,
      );
      final controller = ChuniAppController(
        storage: LocalStorageService(inMemoryOnly: true),
        bridge: DartFallbackEngine(),
        windowsDisplayController: display,
        autoDetectMateFiles: false,
        enableHardwareAudio: false,
      );
      addTearDown(() {
        controller.dispose();
        display.dispose();
      });

      await tester.runAsync(() => controller.initialize());

      await tester.pumpWidget(
        ChuniMateApp(
          controller: controller,
          forceCanvasFallback: true,
          enableTitleAnimation: false,
          enableShutterTransitions: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(controller.settings.windowsExclusiveFullscreen, isFalse);

      // Press F11 -> enables exclusive fullscreen.
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump(const Duration(milliseconds: 50));
      expect(controller.settings.windowsExclusiveFullscreen, isTrue);
      expect(display.isExclusiveFullscreen, isTrue);
      expect(recordedCalls.length, 1);
      expect(recordedCalls.last.arguments, <String, dynamic>{'enabled': true});

      // Press Alt+Enter -> disables exclusive fullscreen.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump(const Duration(milliseconds: 50));
      expect(controller.settings.windowsExclusiveFullscreen, isFalse);
      expect(display.isExclusiveFullscreen, isFalse);
      expect(recordedCalls.length, 2);
      expect(recordedCalls.last.arguments, <String, dynamic>{'enabled': false});
    });
  });
}
