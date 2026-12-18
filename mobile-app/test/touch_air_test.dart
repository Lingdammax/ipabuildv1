import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/input/input.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('GroundSliderEngine — 32-cell 10+ multi-touch & anti-drop state machine', () {
    test('tracks 12 simultaneous independent pointers across 32 cells with afterglow decay', () {
      double now = 1000.0;
      final engine = GroundSliderEngine(clockMsProvider: () => now);

      for (int i = 0; i < 12; i++) {
        final normX = (i + 0.5) / 16.0;
        final normY = i.isEven ? 0.25 : 0.75;
        engine.handlePointerDown(
          pointerId: 100 + i,
          normX: normX,
          normY: normY,
          pressure: 0.9,
          timestampMs: now,
        );
      }

      final frame = engine.tick(nowMs: now);
      expect(frame.activePointerCount, 12);
      for (int i = 0; i < 12; i++) {
        final expectedCell = GroundSliderEngine.cellIndexOf(i, i.isEven ? 0 : 1);
        expect((frame.sliderMask32 & (1 << expectedCell)) != 0, isTrue);
        expect(frame.cellIntensities[expectedCell], greaterThanOrEqualTo(200));
      }
      for (int lane = 12; lane < 16; lane++) {
        expect(GroundSliderEngine.isLaneActive(frame.sliderMask32, lane), isFalse);
      }

      engine.handlePointerUp(pointerId: 100, immediate: true, timestampMs: now);
      now += 100.0;
      final afterDecay = engine.tick(nowMs: now);
      expect(afterDecay.activePointerCount, 11);
      expect((afterDecay.sliderMask32 & 1) == 0, isTrue);
      expect(afterDecay.cellIntensities[0], lessThan(220));
      expect(afterDecay.cellIntensities[0], greaterThan(50));
    });

    test('authentic arcade default disables Supercover; opt-in 2D slab supercover bridges swept lanes', () {
      // 1. Authentic arcade default (`GroundSliderConfig()`): zero hysteresis, zero release grace,
      //    zero chord footprint, zero synthetic Supercover Tap rising edges (P0-07).
      {
        double now = 1500.0;
        final pure = GroundSliderEngine(clockMsProvider: () => now);
        expect(pure.config.hysteresisMargin, 0.0);
        expect(pure.config.airLockHysteresisMargin, 0.0);
        expect(pure.config.rowHysteresisMargin, 0.0);
        expect(pure.config.releaseGraceMs, 0.0);
        expect(pure.config.enableChordFootprint, isFalse);
        expect(pure.config.enableSupercoverSweep, isFalse);

        pure.handlePointerDown(pointerId: 1, normX: 2.5 / 16.0, normY: 0.25, timestampMs: now);
        pure.tick(nowMs: now);
        now += 8.0;
        pure.handlePointerMove(pointerId: 1, normX: 8.5 / 16.0, normY: 0.75, timestampMs: now);
        final pureFrame = pure.tick(nowMs: now);
        expect(GroundSliderEngine.isLaneActive(pureFrame.sliderMask32, 8), isTrue);
        for (int lane = 2; lane <= 7; lane++) {
          expect(
            GroundSliderEngine.isLaneActive(pureFrame.sliderMask32, lane),
            isFalse,
            reason: 'Authentic pure mode must NOT fabricate Supercover pulses on lane $lane',
          );
        }
      }

      // 2. Explicit opt-in `enableSupercoverSweep: true` bridges intermediate lanes for 1 frame.
      double now = 2000.0;
      final engine = GroundSliderEngine(
        config: const GroundSliderConfig(
          enableSupercoverSweep: true,
          sweepGraceMs: 8.0,
          releaseGraceMs: 7.0,
        ),
        clockMsProvider: () => now,
      );

      engine.handlePointerDown(
        pointerId: 1,
        normX: 2.5 / 16.0,
        normY: 0.25,
        timestampMs: now,
      );

      // Single-frame diagonal jump across 6 lanes (lane 2 row 0 -> lane 8 row 1).
      now += 8.0;
      engine.handlePointerMove(
        pointerId: 1,
        normX: 8.5 / 16.0,
        normY: 0.75,
        timestampMs: now,
      );

      final frame = engine.tick(nowMs: now);
      for (int lane = 2; lane <= 8; lane++) {
        expect(
          GroundSliderEngine.isLaneActive(frame.sliderMask32, lane),
          isTrue,
          reason: 'Intermediate swept lane $lane must not be missed',
        );
      }
      expect(GroundSliderEngine.isLaneActive(frame.sliderMask32, 1), isFalse);
      expect(GroundSliderEngine.isLaneActive(frame.sliderMask32, 9), isFalse);

      // Authentic §5 Part A.5: Intermediate Supercover cells are strictly a
      // 1-frame transient pulse and MUST release immediately on the next tick!
      now += 4.0;
      final nextFrame = engine.tick(nowMs: now);
      for (int lane = 2; lane <= 7; lane++) {
        expect(
          GroundSliderEngine.isLaneActive(nextFrame.sliderMask32, lane),
          isFalse,
          reason: 'Intermediate swept lane $lane must release on next tick (no 8ms slam)',
        );
      }
      expect(GroundSliderEngine.isLaneActive(nextFrame.sliderMask32, 8), isTrue);
    });

    test('no fake single-lane dx>=0.45 neighbor pulse; preserves press-and-drag scrub & same-lane row split', () {
      double now = 2500.0;
      final engine = GroundSliderEngine(clockMsProvider: () => now);

      // 1. Fast micro-wobble within a single lane (5.10 -> 5.90, dx = 0.80 lanes)
      //    MUST NOT emit any fake pulse into adjacent lanes 4 or 6!
      engine.handlePointerDown(
        pointerId: 1,
        normX: 5.10 / 16.0,
        normY: 0.25,
        timestampMs: now,
      );
      engine.tick(nowMs: now);

      now += 8.0;
      engine.handlePointerMove(
        pointerId: 1,
        normX: 5.90 / 16.0,
        normY: 0.25,
        timestampMs: now,
      );
      final wobbleFrame = engine.tick(nowMs: now);
      expect(GroundSliderEngine.isLaneActive(wobbleFrame.sliderMask32, 5), isTrue);
      expect(GroundSliderEngine.isLaneActive(wobbleFrame.sliderMask32, 4), isFalse);
      expect(GroundSliderEngine.isLaneActive(wobbleFrame.sliderMask32, 6), isFalse);

      // 2. Same-lane vertical upper/lower row split ((5, 0) -> (5, 1)) produces
      //    a clean 32-cell rising edge on (5, 1) (Part B Rule 2: 上下分割).
      final prevMask = wobbleFrame.sliderMask32;
      now += 8.0;
      engine.handlePointerMove(
        pointerId: 1,
        normX: 5.50 / 16.0,
        normY: 0.80,
        timestampMs: now,
      );
      final splitFrame = engine.tick(nowMs: now);
      final rising32 = splitFrame.sliderMask32 & ~prevMask;
      expect(rising32 & (1 << GroundSliderEngine.cellIndexOf(5, 1)), isNonZero);

      // 3. Press-and-drag scrub (lane 5 -> 6 -> 7 -> 8) cleanly releases vacated
      //    lanes outside hysteresis without trailing 7ms tail (Part B Rule 1: こすり).
      int lastMask = splitFrame.sliderMask32;
      for (int targetLane = 6; targetLane <= 8; targetLane++) {
        now += 8.0;
        engine.handlePointerMove(
          pointerId: 1,
          normX: (targetLane + 0.5) / 16.0,
          normY: 0.80,
          timestampMs: now,
        );
        final scrubFrame = engine.tick(nowMs: now);
        final cellRising = scrubFrame.sliderMask32 & ~lastMask;
        expect(
          cellRising & (3 << (targetLane * 2)),
          isNonZero,
          reason: 'Scrubbing into lane $targetLane must produce rising trigger',
        );
        expect(
          GroundSliderEngine.isLaneActive(scrubFrame.sliderMask32, targetLane - 1),
          isFalse,
          reason: 'Vacated lane ${targetLane - 1} past 0.15 hysteresis must release immediately',
        );
        lastMask = scrubFrame.sliderMask32;
      }
    });

    test('opt-in hysteresis margin, fat-finger chord footprint & release grace prevent Hold drops', () {
      double now = 3000.0;
      final engine = GroundSliderEngine(
        config: const GroundSliderConfig(
          hysteresisMargin: 0.15,
          releaseGraceMs: 7.0,
          enableChordFootprint: true,
        ),
        clockMsProvider: () => now,
      );

      // Hand A holds lane 5.
      engine.handlePointerDown(
        pointerId: 10,
        normX: 5.5 / 16.0,
        normY: 0.5,
        timestampMs: now,
      );

      // Slight boundary jitter into lane 6 within hysteresis (0.08 < 0.15):
      // Make-Before-Break keeps lane 5 active while activating lane 6 immediately.
      now += 4.0;
      engine.handlePointerMove(
        pointerId: 10,
        normX: 6.08 / 16.0,
        normY: 0.5,
        timestampMs: now,
      );
      final jitterMask = engine.currentSliderMask32(nowMs: now);
      expect(GroundSliderEngine.isLaneActive(jitterMask, 5), isTrue);
      expect(GroundSliderEngine.isLaneActive(jitterMask, 6), isTrue);

      // Cross-hand handover: Hand A lifts at t=3010, Hand B lands at t=3015 (within 7ms).
      now = 3010.0;
      engine.handlePointerUp(pointerId: 10, timestampMs: now);

      for (double t = 3010.0; t <= 3015.0; t += 1.0) {
        if (t == 3015.0) {
          engine.handlePointerDown(
            pointerId: 20,
            normX: 6.4 / 16.0,
            normY: 0.75,
            timestampMs: t,
          );
        }
        expect(
          GroundSliderEngine.isLaneActive(engine.currentSliderMask32(nowMs: t), 6),
          isTrue,
        );
      }

      engine.handlePointerUp(pointerId: 20, timestampMs: 3020.0);
      expect(GroundSliderEngine.isLaneActive(engine.currentSliderMask32(nowMs: 3025.0), 6), isTrue);
      expect(GroundSliderEngine.isLaneActive(engine.currentSliderMask32(nowMs: 3030.0), 6), isFalse);

      // Fat-finger / merged adjacent-chord footprint (`radiusMajorLaneUnits = 0.85`).
      now = 3100.0;
      engine.handlePointerDown(
        pointerId: 30,
        normX: 10.02 / 16.0,
        normY: 0.25,
        radiusMajorLaneUnits: 0.85,
        timestampMs: now,
      );
      final chordMask = engine.currentSliderMask32(nowMs: now);
      expect(GroundSliderEngine.isLaneActive(chordMask, 9), isTrue);
      expect(GroundSliderEngine.isLaneActive(chordMask, 10), isTrue);

      // Verify O(1) RTL involution self-inverse property across all 32 cells.
      for (int k = 0; k < 32; k++) {
        final rtl = GroundSliderEngine.rtlInvolutionCell(k);
        expect(GroundSliderEngine.rtlInvolutionCell(rtl), k);
      }
      expect(GroundSliderEngine.rtlInvolutionCell(0), 30);
      expect(GroundSliderEngine.rtlInvolutionCell(1), 31);
    });

    test('desktop keyboard mapping covers all 16 lanes across A..K and Z..,', () {
      double now = 4000.0;
      final engine = GroundSliderEngine(clockMsProvider: () => now);

      expect(engine.setKeyboardKeyState(LogicalKeyboardKey.keyA, true, timestampMs: now), isTrue);
      expect(engine.setKeyboardKeyState(LogicalKeyboardKey.comma, true, timestampMs: now), isTrue);

      final mask = engine.currentSliderMask32(nowMs: now);
      expect(GroundSliderEngine.isLaneActive(mask, 0), isTrue);
      expect(GroundSliderEngine.isLaneActive(mask, 1), isTrue);
      expect(GroundSliderEngine.isLaneActive(mask, 14), isTrue);
      expect(GroundSliderEngine.isLaneActive(mask, 15), isTrue);
      expect(GroundSliderEngine.isLaneActive(mask, 7), isFalse);

      engine.config = engine.config.copyWith(
        keyboardLayout: KeyboardLayoutMode.interleaved16,
      );
      engine.setKeyboardKeyState(LogicalKeyboardKey.keyA, false, timestampMs: now);
      engine.setKeyboardKeyState(LogicalKeyboardKey.comma, false, timestampMs: now);
      now += 20.0;
      engine.setKeyboardKeyState(LogicalKeyboardKey.keyZ, true, timestampMs: now);
      engine.setKeyboardKeyState(LogicalKeyboardKey.keyK, true, timestampMs: now);

      final mask16 = engine.currentSliderMask32(nowMs: now);
      expect(GroundSliderEngine.isLaneActive(mask16, 0), isTrue);
      expect(GroundSliderEngine.isLaneActive(mask16, 1), isFalse);
      expect(GroundSliderEngine.isLaneActive(mask16, 15), isTrue);
    });
  });

  group('AirInputController — three-mode Air & strict ground decoupling', () {
    test('Mode B (sliderSwipeUp) triggers virtual Air, sustains AIR-HOLD & AIR-ACTION without breaking ground Hold', () {
      double now = 5000.0;
      final coordinator = ChuniInputCoordinator(
        initialAirMode: AirInputMode.sliderSwipeUp,
        clockMsProvider: () => now,
      );

      // Finger 1 holds narrow ground Hold on lane 4; Finger 2 holds lane 11.
      coordinator.onSliderPointerDown(
        pointerId: 1,
        normX: 4.5 / 16.0,
        normY: 0.80,
        timestampMs: now,
      );
      coordinator.onSliderPointerDown(
        pointerId: 2,
        normX: 11.5 / 16.0,
        normY: 0.75,
        timestampMs: now,
      );

      bool sawAirUp = false;
      // Finger 1 swipes rapidly upward past the slider top edge (-0.80 normY)
      // with slight thumb physiological horizontal drift (+0.30 lane widths).
      final swipeSteps = [
        (4.55 / 16.0, 0.55),
        (4.62 / 16.0, 0.25),
        (4.70 / 16.0, -0.15),
        (4.80 / 16.0, -0.80),
      ];
      for (final (nx, ny) in swipeSteps) {
        now += 12.0;
        coordinator.onSliderPointerMove(
          pointerId: 1,
          normX: nx,
          normY: ny,
          timestampMs: now,
        );
        final frame = coordinator.step(nowMs: now);
        expect(GroundSliderEngine.isLaneActive(frame.sliderMask32, 4), isTrue);
        expect(GroundSliderEngine.isLaneActive(frame.sliderMask32, 11), isTrue);
        if (frame.airMotion == 1 && frame.airMask6 != 0) {
          sawAirUp = true;
        }
      }
      expect(sawAirUp, isTrue);

      // Keep finger 1 stationary for 300ms -> airMotion returns to 0, while
      // authentic 6-beam IR ladder keeps handHeight in [75, 205] (AirHold sustain zone)
      // AND ground lane 4 stays 100% latched!
      now += 300.0;
      var holdFrame = coordinator.step(nowMs: now);
      expect(holdFrame.airMotion, 0);
      expect(holdFrame.airMask6, isNonZero);
      final holdHeight = AirInputController.airHeightFromMask6(holdFrame.airMask6);
      expect(holdHeight, inInclusiveRange(75, 205));
      expect(GroundSliderEngine.isLaneActive(holdFrame.sliderMask32, 4), isTrue);

      // Oscillate downward for AIR-DOWN / AIR-ACTION without lifting finger 1!
      now += 15.0;
      coordinator.onSliderPointerMove(
        pointerId: 1,
        normX: 4.75 / 16.0,
        normY: -0.50,
        timestampMs: now,
      );
      final actionFrame = coordinator.step(nowMs: now);
      expect(actionFrame.airMotion, -1);
      expect(GroundSliderEngine.isLaneActive(actionFrame.sliderMask32, 4), isTrue);
    });

    test('Mode B elevation cone rejects horizontal-dominant fast Slide/Flick', () {
      double now = 6000.0;
      final coordinator = ChuniInputCoordinator(
        initialAirMode: AirInputMode.sliderSwipeUp,
        clockMsProvider: () => now,
      );

      coordinator.onSliderPointerDown(
        pointerId: 1,
        normX: 0.15,
        normY: 0.70,
        timestampMs: now,
      );
      now += 16.0;
      coordinator.onSliderPointerMove(
        pointerId: 1,
        normX: 0.75,
        normY: 0.45,
        timestampMs: now,
      );

      final frame = coordinator.step(nowMs: now);
      expect(frame.airMotion, 0);
      expect(frame.airMask6, 0);
    });

    test('Mode A (topZone) tracks 6 infrared heights and upward/downward motion', () {
      double now = 7000.0;
      final air = AirInputController(
        mode: AirInputMode.topZone,
        clockMsProvider: () => now,
      );

      air.handleTopZonePointerDown(pointerId: 1, normY: 0.92, timestampMs: now);
      expect(air.currentAirMask6(nowMs: now) & 0x01, isNonZero);
      expect(air.currentAirMotion(nowMs: now), 1);

      now += 20.0;
      air.handleTopZonePointerMove(pointerId: 1, normY: 0.05, timestampMs: now);
      expect(air.currentAirMask6(nowMs: now) & (1 << 5), isNonZero);
      expect(air.currentAirMotion(nowMs: now), 1);

      now += 20.0;
      air.handleTopZonePointerMove(pointerId: 1, normY: 0.85, timestampMs: now);
      expect(air.currentAirMotion(nowMs: now), -1);
    });

    test('Mode C (usbHid) parses compact & 38B Schmitt reports and derives 6-beam centroid airMotion', () {
      double now = 8000.0;
      final coordinator = ChuniInputCoordinator(
        initialAirMode: AirInputMode.usbHid,
        clockMsProvider: () => now,
      );

      final compact = UsbHidInputAdapter.encodeCompactReport(
        sliderMask32: 0xA0000005,
        airMask6: 0x03, // sensors 0,1 -> entry from bottom -> +1
        airMotion: 0,
      );
      coordinator.air.ingestUsbHidReport(
        compact,
        sliderEngine: coordinator.slider,
        timestampMs: now,
      );
      var frame = coordinator.step(nowMs: now);
      expect(frame.sliderMask32, 0xA0000005);
      expect(frame.airMask6, 0x03);
      expect(frame.airMotion, 1);

      // Raw 38-byte analog pressure report with Schmitt hysteresis (P_on=48, P_off=32).
      // Move air centroid upward to sensors 4,5 -> triggers airMotion = +1.
      final raw38 = Uint8List(38);
      raw38[4] = 255;
      raw38[5] = 255;
      raw38[6 + 3] = 60; // >= 48 -> ON
      raw38[6 + 4] = 40; // < 48 (was OFF) -> stays OFF
      now += 80.0;
      coordinator.air.ingestUsbHidReport(
        raw38,
        sliderEngine: coordinator.slider,
        timestampMs: now,
      );
      frame = coordinator.step(nowMs: now);
      expect((frame.sliderMask32 & (1 << 3)) != 0, isTrue);
      expect((frame.sliderMask32 & (1 << 4)) == 0, isTrue);
      expect(frame.airMask6, (1 << 4) | (1 << 5));
      expect(frame.airMotion, 1);
    });
  });

  group('Brokenithm / CBN1 Protocol & LAN WS/UDP Loopback', () {
    test('auto-demuxes CBN1 56B INP, legacy 41B/38B INP, 108B/126B/99B/97B LED, HBT & DSC/ANN', () {
      const sliderMask = 0x80010003;
      const airMask = 0x2A;
      final cbnInp = BrokenithmCodec.encodeInputMasks(
        sliderMask32: sliderMask,
        airMask6: airMask,
        sequence: 42,
        timestampUs: 123456,
        airMotion: 1,
        recentRisingOrMask32: 0x00000003,
      );
      expect(cbnInp.length, 56);
      final decodedCbn = BrokenithmCodec.decodeInput(cbnInp);
      expect(decodedCbn, isNotNull);
      expect(decodedCbn!.isCbn1, isTrue);
      expect(decodedCbn.sliderMask32, sliderMask);
      expect(decodedCbn.airMask6, airMask);
      expect(decodedCbn.sequence, 42);
      expect(decodedCbn.airMotion, 1);
      expect(decodedCbn.recentRisingOrMask32, 0x00000003);

      // Legacy 41B Brokenithm ("INP" + air[6] + slider[32]).
      final legacy41 = BrokenithmCodec.encodeLegacyInput41(
        airBytes6: Uint8List.fromList([255, 0, 0, 0, 0, 255]),
        sliderBytes32: Uint8List(32)..[0] = 255,
        rtlOrder: false,
      );
      final decoded41 = BrokenithmCodec.decodeInput(legacy41);
      expect(decoded41, isNotNull);
      expect(decoded41!.airMask6, 0x21);
      expect(decoded41.sliderMask32, 0x01);

      // Raw 38B frame.
      final raw38 = Uint8List(38)
        ..[2] = 255
        ..[6 + 15] = 200;
      final decoded38 = BrokenithmCodec.decodeInput(raw38);
      expect(decoded38, isNotNull);
      expect(decoded38!.airMask6, 1 << 2);
      expect(decoded38.sliderMask32, 1 << 15);

      // CBN1 108B LED with BRG + RTL flags round-trip to canonical LTR RGB.
      final rgb96 = Uint8List.fromList(List<int>.generate(96, (i) => (i * 7) & 0xFF));
      final ledBrgRtl = BrokenithmCodec.encodeLedRgb96(
        rgb96,
        sequence: 9,
        rtlOrder: true,
        brgColorOrder: true,
      );
      expect(ledBrgRtl.length, 108);
      final decodedLed = BrokenithmCodec.decodeLed(ledBrgRtl);
      expect(decodedLed, isNotNull);
      expect(decodedLed!.rgb96, equals(rgb96));
      expect(decodedLed.sequence, 9);

      // CBN1 HBT 28B & DSC 24B / ANN 64B.
      final hbt = BrokenithmCodec.encodeHeartbeat(
        isPong: true,
        pingSeq: 7,
        t1ClientTxUs: 1000,
        t2ServerRxUs: 1500,
        t3ServerTxUs: 1550,
      );
      expect(hbt.length, 28);
      final decodedHbt = BrokenithmCodec.decodeHeartbeat(hbt);
      expect(decodedHbt, isNotNull);
      expect(decodedHbt!.isPong, isTrue);
      expect(decodedHbt.pingSeq, 7);
      expect(decodedHbt.t3ServerTxUs - decodedHbt.t2ServerRxUs, 50);

      final dsc = BrokenithmCodec.encodeDiscoveryQuery(clientNonce: 0x1234ABCD);
      expect(dsc.length, 24);
      expect(BrokenithmCodec.isDiscoveryQuery(dsc), isTrue);
      expect(BrokenithmCodec.extractDiscoveryNonce(dsc), 0x1234ABCD);

      final ann = BrokenithmCodec.encodeDiscoveryAnnounce(
        const BrokenithmDiscoveryInfo(
          hostName: 'ChuniMate-PC',
          udpPort: 24864,
          wsPort: 24865,
          echoNonce: 0x1234ABCD,
        ),
      );
      expect(ann.length, 64);
      final decodedAnn = BrokenithmCodec.decodeDiscoveryAnnounce(ann);
      expect(decodedAnn, isNotNull);
      expect(decodedAnn!.hostName, 'ChuniMate-PC');
      expect(decodedAnn.echoNonce, 0x1234ABCD);
    });

    test('seqDiff32 & UdpSequenceTracker prevent stale rollback and recover missing Tap edges', () {
      expect(seqDiff32(11, 10), 1);
      expect(seqDiff32(9, 10), -1);
      expect(seqDiff32(0, 0xFFFFFFFF), 1);

      final tracker = UdpSequenceTracker();
      expect(tracker.accept(10), isTrue);
      expect(tracker.accept(11), isTrue);
      expect(tracker.accept(11), isFalse);
      expect(tracker.accept(9), isFalse);
      expect(tracker.droppedCount, 2);

      // Gap detection (seq 11 -> 13 drops 12).
      final gapEval = tracker.evaluate(13);
      expect(gapEval.accepted, isTrue);
      expect(gapEval.gapDetected, isTrue);
      expect(tracker.lostCount, 1);
    });

    test('WebSocket loopback delivers 32-cell input to host and 32x3 RGB LED back to client', () async {
      final hostCoordinator = ChuniInputCoordinator();
      final server = WirelessControllerServer(
        coordinator: hostCoordinator,
        autoEchoLedFeedback: true,
        staleZeroTimeoutMs: 0,
      );
      final clientCoordinator = ChuniInputCoordinator();
      final client = WirelessControllerClient(coordinator: clientCoordinator);

      final inputCompleter = Completer<BrokenithmInputFrame>();
      final ledCompleter = Completer<Uint8List>();

      server.onInputFrame = (frame) {
        if (!inputCompleter.isCompleted && frame.sliderMask32 == 0x00FF000F) {
          inputCompleter.complete(frame);
        }
      };
      client.onLedReceived = (rgb96) {
        final cell0Brightness = rgb96[0] + rgb96[1] + rgb96[2];
        if (!ledCompleter.isCompleted && cell0Brightness > 100) {
          ledCompleter.complete(Uint8List.fromList(rgb96));
        }
      };

      try {
        await server.start(
          wsPort: 0,
          udpPort: 0,
          bindAddress: InternetAddress.loopbackIPv4,
        );
        await client.connect(
          host: '127.0.0.1',
          port: server.wsPort,
          transport: WirelessTransportMode.websocket,
          startPeriodicStream: false,
        );

        client.sendInputMasks(
          sliderMask32: 0x00FF000F,
          airMask6: 0x07,
          airMotion: 1,
        );

        final receivedInput =
            await inputCompleter.future.timeout(const Duration(seconds: 3));
        final receivedLed =
            await ledCompleter.future.timeout(const Duration(seconds: 3));

        expect(receivedInput.sliderMask32, 0x00FF000F);
        expect(receivedInput.airMask6, 0x07);
        final hostState = hostCoordinator.step();
        expect(hostState.sliderMask32, 0x00FF000F);
        expect(hostState.airMask6, 0x07);

        expect(receivedLed.length, 96);
        expect(clientCoordinator.slider.hasExternalLedRgb, isTrue);
        final cell0Brightness = receivedLed[0] + receivedLed[1] + receivedLed[2];
        final cell31Brightness = receivedLed[93] + receivedLed[94] + receivedLed[95];
        expect(cell0Brightness, greaterThan(cell31Brightness));
      } finally {
        await client.disconnect();
        await server.stop();
        client.dispose();
        server.dispose();
        clientCoordinator.dispose();
        hostCoordinator.dispose();
      }
    });

    test('UDP loopback delivers CBN1 input, echoes LED RGB & releases stuck keys after 80ms watchdog', () async {
      final hostCoordinator = ChuniInputCoordinator();
      final server = WirelessControllerServer(
        coordinator: hostCoordinator,
        autoEchoLedFeedback: true,
        staleZeroTimeoutMs: 80,
      );
      final client = WirelessControllerClient();

      final udpInputCompleter = Completer<BrokenithmInputFrame>();
      final udpLedCompleter = Completer<Uint8List>();

      server.onInputFrame = (frame) {
        if (!udpInputCompleter.isCompleted && frame.sliderMask32 == 0x55550000) {
          udpInputCompleter.complete(frame);
        }
      };
      client.onLedReceived = (rgb96) {
        if (!udpLedCompleter.isCompleted) {
          udpLedCompleter.complete(Uint8List.fromList(rgb96));
        }
      };

      try {
        await server.start(
          wsPort: 0,
          udpPort: 0,
          bindAddress: InternetAddress.loopbackIPv4,
        );
        await client.connect(
          host: '127.0.0.1',
          port: server.udpPort,
          transport: WirelessTransportMode.udp,
          startPeriodicStream: false,
        );

        client.sendInputMasks(
          sliderMask32: 0x55550000,
          airMask6: 0x3F,
          airMotion: 1,
        );

        final received =
            await udpInputCompleter.future.timeout(const Duration(seconds: 3));
        final led =
            await udpLedCompleter.future.timeout(const Duration(seconds: 3));

        expect(received.sliderMask32, 0x55550000);
        expect(received.airMask6, 0x3F);
        expect(led.length, 96);
        expect(server.udpPeerCount, greaterThanOrEqualTo(1));

        // Wait 140ms (> 80ms watchdog) with no further packets -> stuck key safely cleared!
        await Future<void>.delayed(const Duration(milliseconds: 140));
        expect(server.latestSliderMask32, 0);
        expect(server.latestAirMask6, 0);
      } finally {
        await client.disconnect();
        await server.stop();
        client.dispose();
        server.dispose();
        hostCoordinator.dispose();
      }
    });
  });

  group('Widget tests — GroundSliderWidget, ChuniInputSurface & WirelessControllerScreen', () {
    testWidgets('GroundSliderWidget tracks multi-touch Listener events & heightRatio', (tester) async {
      final coordinator = ChuniInputCoordinator();
      addTearDown(coordinator.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: GroundSliderWidget(
                coordinator: coordinator,
                height: 200,
                showKeyHints: true,
                showLaneNumbers: true,
              ),
            ),
          ),
        ),
      );

      final rect = tester.getRect(find.byType(GroundSliderWidget));
      expect(rect.height, closeTo(200, 0.5));

      final g1 = await tester.startGesture(
        Offset(rect.left + rect.width * (1.5 / 16.0), rect.top + rect.height * 0.25),
        pointer: 1,
      );
      final g2 = await tester.startGesture(
        Offset(rect.left + rect.width * (14.5 / 16.0), rect.top + rect.height * 0.75),
        pointer: 2,
      );
      await tester.pump();

      final frame = coordinator.step();
      expect(frame.activePointerCount, 2);
      expect(GroundSliderEngine.isLaneActive(frame.sliderMask32, 1), isTrue);
      expect(GroundSliderEngine.isLaneActive(frame.sliderMask32, 14), isTrue);

      await g1.up();
      await g2.up();
      await tester.pump();
    });

    testWidgets('WirelessControllerScreen renders transmitter & receiver modes cleanly', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildChuniTheme(),
          home: const WirelessControllerScreen(),
        ),
      );
      await tester.pump();

      expect(find.text('Wi-Fi 无线触控手台 (Brokenithm 兼容)'), findsOneWidget);
      expect(find.byType(GroundSliderWidget), findsOneWidget);
      expect(find.byType(AirTopZoneWidget), findsOneWidget);

      await tester.tap(find.text('接收端'));
      await tester.pump();
      expect(find.text('一键开启接收服务'), findsOneWidget);
    });
  });

  group('AutoAirSynthesizer & GameplaySettings persistence', () {
    test('GameplaySettings persists autoAir and windowsExclusiveFullscreen with false defaults', () {
      const defaults = GameplaySettings();
      expect(defaults.autoAir, isFalse);
      expect(defaults.windowsExclusiveFullscreen, isFalse);

      final updated = defaults.copyWith(
        autoAir: true,
        windowsExclusiveFullscreen: true,
      );
      expect(updated.autoAir, isTrue);
      expect(updated.windowsExclusiveFullscreen, isTrue);

      final roundTrip = GameplaySettings.fromJson(updated.toJson());
      expect(roundTrip.autoAir, isTrue);
      expect(roundTrip.windowsExclusiveFullscreen, isTrue);

      // Legacy JSON missing new keys gracefully defaults to false.
      final legacy = GameplaySettings.fromJson(const <String, dynamic>{
        'noteSpeed': 8.0,
      });
      expect(legacy.autoAir, isFalse);
      expect(legacy.windowsExclusiveFullscreen, isFalse);
    });

    CompiledChart buildMixedGroundAndAirChart() {
      return const CompiledChart(
        musicId: 9999,
        diffIdx: 3,
        title: 'AutoAir Verification Chart',
        artist: 'Test',
        constant: 14.0,
        durationMs: 4200.0,
        totalComboWeight: 14,
        bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0.0, bpm: 150.0)],
        speedEvents: [],
        notes: [
          // Ground Tap #1 (must remain 100% manual)
          ChartNote(id: 1, type: NoteType.tap, lane: 2, width: 4, timeMs: 500.0),
          // AirUp family
          ChartNote(
            id: 2,
            type: NoteType.airUp,
            lane: 2,
            width: 4,
            timeMs: 800.0,
            airDirection: AirDirection.up,
          ),
          ChartNote(
            id: 3,
            type: NoteType.airUpLeft,
            lane: 0,
            width: 4,
            timeMs: 1100.0,
            airDirection: AirDirection.upLeft,
          ),
          ChartNote(
            id: 4,
            type: NoteType.airUpRight,
            lane: 12,
            width: 4,
            timeMs: 1400.0,
            airDirection: AirDirection.upRight,
          ),
          // AirHold + rapid AirActions inside hold
          ChartNote(
            id: 5,
            type: NoteType.airHold,
            lane: 4,
            width: 8,
            timeMs: 1700.0,
            endTimeMs: 2500.0,
            airDirection: AirDirection.up,
            tickTimesMs: [1900.0, 2100.0, 2300.0, 2500.0],
          ),
          ChartNote(
            id: 6,
            type: NoteType.airAction,
            lane: 4,
            width: 8,
            timeMs: 1950.0,
            airDirection: AirDirection.up,
          ),
          ChartNote(
            id: 7,
            type: NoteType.airAction,
            lane: 4,
            width: 8,
            timeMs: 2250.0,
            airDirection: AirDirection.up,
          ),
          // Ground Tap #2 right in the middle of AirHold (must remain 100% manual)
          ChartNote(id: 8, type: NoteType.tap, lane: 10, width: 4, timeMs: 2050.0),
          // AirDown family
          ChartNote(
            id: 9,
            type: NoteType.airDown,
            lane: 6,
            width: 4,
            timeMs: 2800.0,
            airDirection: AirDirection.down,
          ),
          ChartNote(
            id: 10,
            type: NoteType.airDownLeft,
            lane: 1,
            width: 4,
            timeMs: 3100.0,
            airDirection: AirDirection.downLeft,
          ),
          ChartNote(
            id: 11,
            type: NoteType.airDownRight,
            lane: 11,
            width: 4,
            timeMs: 3400.0,
            airDirection: AirDirection.downRight,
          ),
        ],
      );
    }

    test('triggers JUSTICE CRITICAL on every Air note type without affecting manual ground notes (DartJudgeSession)', () {
      final chart = buildMixedGroundAndAirChart();
      final synth = AutoAirSynthesizer.fromChart(chart);
      final session = DartJudgeSession(chart: chart);
      final noteById = {for (final n in chart.notes) n.id: n};

      int airJcCount = 0;
      int airNonJcCount = 0;
      int groundHitCount = 0;
      int groundMissCount = 0;
      bool sawBezelUp = false;
      bool sawBezelDown = false;

      SessionSnapshot snap = SessionSnapshot.empty;
      // Step at ~125Hz (8ms) from 0ms to 3800ms.
      // Player taps Ground Tap #1 at 500ms, intentionally skips Ground Tap #2 at 2050ms.
      for (double t = 0.0; t <= 3800.0; t += 8.0) {
        final manualSliderMask = (t >= 496.0 && t <= 520.0)
            ? DartJudgeSession.cellSpanMask32(2, 4)
            : 0;
        final manualFrame = InputFrameState(
          sliderMask32: manualSliderMask,
          airMask6: 0,
          airMotion: 0,
          cellIntensities: List<int>.filled(32, 0),
          activePointerCount: manualSliderMask != 0 ? 1 : 0,
        );
        final autoAir = synth.step(
          nowMs: t,
          completedNoteIds: snap.completedNoteIds,
        );
        if (autoAir.visualAirMask6 != 0 && autoAir.visualAirMotion > 0) {
          sawBezelUp = true;
        }
        if (autoAir.visualAirMask6 != 0 && autoAir.visualAirMotion < 0) {
          sawBezelDown = true;
        }
        final merged = AutoAirSynthesizer.mergeWithManualFrame(manualFrame, autoAir);
        // Ground slider mask must be preserved 1:1 untouched!
        expect(merged.sliderMask32, manualSliderMask);

        snap = session.step(
          nowMs: t,
          sliderMask32: merged.sliderMask32,
          airMask6: merged.airMask6,
          airMotion: merged.airMotion,
        );
        for (final ev in snap.recentEvents) {
          final n = noteById[ev.noteId]!;
          if (n.isAirNote) {
            expect(
              ev.deltaMs.abs(),
              lessThanOrEqualTo(20.0),
              reason: 'Auto-Air must trigger strictly near judge line (|dt| <= 20ms) for note ${n.id} (${n.type})',
            );
            if (ev.kind == JudgeKind.justiceCritical) {
              airJcCount++;
            } else {
              airNonJcCount++;
            }
          } else {
            if (ev.kind == JudgeKind.miss) {
              groundMissCount++;
            } else {
              groundHitCount++;
            }
          }
        }
      }

      // 9 Air notes + 4 AirHold ticks = 13 Air judgement units -> ALL JUSTICE CRITICAL!
      expect(airJcCount, 13);
      expect(airNonJcCount, 0);
      // Ground Tap #1 hit manually -> 1 hit; Ground Tap #2 untouched -> 1 miss!
      expect(groundHitCount, 1);
      expect(groundMissCount, 1);
      expect(sawBezelUp, isTrue);
      expect(sawBezelDown, isTrue);
      session.dispose();
    });

    test('triggers JUSTICE CRITICAL with zero Air misses under live Native Rust FFI on real chart when available', () async {
      final mateDir = Directory(r'E:\Game\mate');
      final bridge = HybridChuniEngineBridge();
      addTearDown(bridge.dispose);
      if (!bridge.nativeLoader.hasJudgeSession || !mateDir.existsSync()) {
        return; // Skip only if native chuni_core.dll or E:/Game/mate is absent
      }

      await bridge.mount(mateRoot: mateDir.path);
      final chart = await bridge.loadChart(3, 3); // B.B.K.K.B.K.K. MASTER
      final session = await bridge.createSession(chart);
      addTearDown(session.dispose);
      expect(session, isNot(isA<DartJudgeSession>()));

      final synth = AutoAirSynthesizer.fromChart(chart);
      expect(synth.airNoteCount, greaterThan(10));

      final noteById = {for (final n in chart.notes) n.id: n};
      SessionSnapshot snap = SessionSnapshot.empty;
      int airJc = 0;
      int airNonJc = 0;
      int groundMiss = 0;
      int groundHit = 0;

      final endMs = chart.durationMs + 400.0;
      for (double t = 0.0; t <= endMs; t += 8.0) {
        final autoAir = synth.step(
          nowMs: t,
          completedNoteIds: snap.completedNoteIds,
        );
        snap = session.step(
          nowMs: t,
          sliderMask32: 0, // Ground slider untouched -> ground notes must NOT auto-hit!
          airMask6: autoAir.airMask6,
          airMotion: autoAir.airMotion,
        );
        for (final ev in snap.recentEvents) {
          final n = noteById[ev.noteId];
          final isAir = ev.isAir || (n?.isAirNote ?? false);
          if (isAir) {
            expect(
              ev.deltaMs.abs(),
              lessThanOrEqualTo(20.0),
              reason: 'Native FFI Auto-Air must trigger near judge line (|dt| <= 20ms), got ${ev.deltaMs}ms on note ${ev.noteId} (${n?.type})',
            );
            if (ev.kind == JudgeKind.justiceCritical) {
              airJc++;
            } else {
              airNonJc++;
            }
          } else {
            if (ev.kind == JudgeKind.miss) {
              groundMiss++;
            } else {
              groundHit++;
            }
          }
        }
      }

      expect(airJc, greaterThan(20));
      expect(airNonJc, 0, reason: 'Every Air unit under Native FFI Auto-Air must be JUSTICE CRITICAL');
      expect(groundMiss, greaterThan(100), reason: 'Ground notes must remain 100% manual');
      expect(groundHit, 0);
    });

    test('handles long playable AirCrush, ignores decorative ALD, and survives dense bursts under 60Hz/120Hz/jitter', () async {
      final chart = CompiledChart(
        musicId: 99998,
        diffIdx: 4,
        title: 'AutoAir Extreme Boundary Stress Chart',
        artist: 'Test',
        constant: 15.0,
        durationMs: 5600.0,
        totalComboWeight: 42,
        bpmEvents: const [BpmEvent(measure: 0, tick: 0, timeMs: 0.0, bpm: 180.0)],
        speedEvents: const [],
        notes: [
          // Decorative ALD (density == 0 -> empty tickTimesMs): MUST emit 0 units and NEVER trigger sensors!
          const ChartNote(
            id: 1,
            type: NoteType.airAction,
            lane: 0,
            width: 16,
            timeMs: 300.0,
            endTimeMs: 700.0,
            isAirCrush: true,
            airDirection: AirDirection.up,
            tickTimesMs: [],
          ),
          // AirUp right after decorative ALD (would suffer FAST ATTACK if decorative ALD raised airMask6)
          const ChartNote(
            id: 2,
            type: NoteType.airUp,
            lane: 4,
            width: 4,
            timeMs: 520.0,
            airDirection: AirDirection.up,
          ),
          // Long playable AirCrush (20 ticks over 1900ms — exposes Native FFI completedNoteIds tick-#1 bug!)
          ChartNote(
            id: 3,
            type: NoteType.airAction,
            lane: 2,
            width: 12,
            timeMs: 900.0,
            endTimeMs: 2800.0,
            isAirCrush: true,
            airDirection: AirDirection.up,
            tickTimesMs: List<double>.generate(20, (i) => 900.0 + i * 100.0),
          ),
          // Dense 6-cluster AirAction burst (4..25ms spacing) + simultaneous AirDown + AirAction + tail AirHold
          const ChartNote(
            id: 4,
            type: NoteType.airHold,
            lane: 2,
            width: 6,
            timeMs: 3100.0,
            endTimeMs: 3600.0,
            airDirection: AirDirection.up,
            tickTimesMs: [3300.0, 3500.0],
          ),
          const ChartNote(id: 5, type: NoteType.airAction, lane: 2, width: 6, timeMs: 3200.0, airDirection: AirDirection.up),
          const ChartNote(id: 6, type: NoteType.airAction, lane: 2, width: 6, timeMs: 3212.0, airDirection: AirDirection.up),
          const ChartNote(id: 7, type: NoteType.airAction, lane: 2, width: 6, timeMs: 3228.0, airDirection: AirDirection.up),
          const ChartNote(id: 8, type: NoteType.airAction, lane: 2, width: 6, timeMs: 3240.0, airDirection: AirDirection.up),
          const ChartNote(id: 9, type: NoteType.airAction, lane: 2, width: 6, timeMs: 3255.0, airDirection: AirDirection.up),
          const ChartNote(id: 10, type: NoteType.airAction, lane: 2, width: 6, timeMs: 3270.0, airDirection: AirDirection.up),
          // Simultaneous opposing AirDown + AirAction (4ms apart!) + AirUp
          const ChartNote(id: 11, type: NoteType.airDownLeft, lane: 0, width: 4, timeMs: 3600.0, airDirection: AirDirection.downLeft),
          const ChartNote(id: 12, type: NoteType.airAction, lane: 2, width: 6, timeMs: 3604.0, airDirection: AirDirection.up),
          const ChartNote(id: 13, type: NoteType.airUpRight, lane: 12, width: 4, timeMs: 3600.0, airDirection: AirDirection.upRight),
          // AirDown followed 166.7ms later by AirUp (tests zero airRising during AirDown!)
          const ChartNote(id: 14, type: NoteType.airDown, lane: 4, width: 4, timeMs: 4100.0, airDirection: AirDirection.down),
          const ChartNote(id: 15, type: NoteType.airUp, lane: 4, width: 4, timeMs: 4266.67, airDirection: AirDirection.up),
          // Dense 4-note AirUp stream (28ms spacing)
          const ChartNote(id: 16, type: NoteType.airUpLeft, lane: 0, width: 4, timeMs: 4600.0, airDirection: AirDirection.upLeft),
          const ChartNote(id: 17, type: NoteType.airUpLeft, lane: 0, width: 4, timeMs: 4628.0, airDirection: AirDirection.upLeft),
          const ChartNote(id: 18, type: NoteType.airUpLeft, lane: 0, width: 4, timeMs: 4656.0, airDirection: AirDirection.upLeft),
          const ChartNote(id: 19, type: NoteType.airUpLeft, lane: 0, width: 4, timeMs: 4684.0, airDirection: AirDirection.upLeft),
          // Ground Tap right in the middle of AirCrush (must NEVER auto-hit!)
          const ChartNote(id: 20, type: NoteType.tap, lane: 6, width: 4, timeMs: 1800.0),
        ],
      );

      final bridge = HybridChuniEngineBridge();
      addTearDown(bridge.dispose);
      final backends = <String>[
        'dart',
        if (bridge.nativeLoader.hasJudgeSession) 'native',
      ];
      final noteById = {for (final n in chart.notes) n.id: n};

      for (final backend in backends) {
        for (final mode in ['120hz', '60hz', 'jitter']) {
          final session = backend == 'native'
              ? await bridge.createSession(chart)
              : DartJudgeSession(chart: chart);
          final synth = AutoAirSynthesizer.fromChart(chart);
          final rng = math.Random(1337);
          SessionSnapshot snap = SessionSnapshot.empty;
          int airJc = 0;
          int airJ = 0;
          int airA = 0;
          int airM = 0;
          int groundMiss = 0;
          int groundHit = 0;

          double t = 0.0;
          while (t <= 5500.0) {
            final autoAir = synth.step(
              nowMs: t,
              completedNoteIds: snap.completedNoteIds,
            );
            // Decorative ALD at 300..420ms (before AirUp #2 @ 520ms) must NOT raise airMask6!
            if (t >= 300.0 && t <= 420.0) {
              expect(
                autoAir.airMask6,
                0,
                reason: 'Decorative ALD (density==0) must never raise airMask6 ($backend/$mode @ ${t}ms)',
              );
            }
            snap = session.step(
              nowMs: t,
              sliderMask32: 0,
              airMask6: autoAir.airMask6,
              airMotion: autoAir.airMotion,
            );
            for (final ev in snap.recentEvents) {
              final n = noteById[ev.noteId];
              final isAir = ev.isAir || (n?.isAirNote ?? false);
              if (isAir) {
                switch (ev.kind) {
                  case JudgeKind.justiceCritical:
                    airJc++;
                    break;
                  case JudgeKind.justice:
                    airJ++;
                    break;
                  case JudgeKind.attack:
                    airA++;
                    break;
                  case JudgeKind.miss:
                    airM++;
                    break;
                }
              } else {
                if (ev.kind == JudgeKind.miss) {
                  groundMiss++;
                } else {
                  groundHit++;
                }
              }
            }
            if (mode == '120hz') {
              t += 1000.0 / 120.0;
            } else if (mode == '60hz') {
              t += 1000.0 / 60.0;
            } else {
              t += 16.0 + rng.nextDouble() * 17.0;
            }
          }
          session.dispose();

          // 1 (AirUp) + 20 (AirCrush) + 3 (AirHold head + 2 ticks) + 6 (AirAction burst)
          // + 3 (Down/Act/Up) + 2 (Down/Up) + 4 (AirUp stream) = 39 authentic Air units!
          expect(airJc, 39, reason: 'Expected 39/39 Air JC on $backend/$mode');
          expect(airJ, 0, reason: 'Expected 0 Air JUSTICE on $backend/$mode');
          expect(airA, 0, reason: 'Expected 0 Air ATTACK on $backend/$mode');
          expect(airM, 0, reason: 'Expected 0 Air MISS on $backend/$mode');
          expect(groundHit, 0, reason: 'Ground Tap must never be hit by AutoAir ($backend/$mode)');
          expect(groundMiss, 1, reason: 'Untouched Ground Tap must miss ($backend/$mode)');
        }
      }
    });

    test('Wave 2: InputSubstep intra-frame 0->1->0 fast tap/release never drops rising edge across Rust FFI & Dart', () async {
      const chart = CompiledChart(
        musicId: 99201,
        diffIdx: 3,
        title: 'InputSubstep Fast 0->1->0',
        artist: 'Wave2',
        constant: 14.0,
        durationMs: 1500.0,
        totalComboWeight: 1,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.tap, lane: 4, width: 2, timeMs: 1000.0),
        ],
      );

      final bridge = HybridChuniEngineBridge();
      addTearDown(bridge.dispose);
      final backends = <String>[
        'dart',
        if (bridge.nativeLoader.hasJudgeSession) 'native',
      ];
      expect(backends, contains('native'), reason: 'Live chuni_core.dll must be loaded for Wave 2 FFI substep test');

      for (final backend in backends) {
        double now = 988.0;
        final coordinator = ChuniInputCoordinator(clockMsProvider: () => now);
        final session = backend == 'native'
            ? await bridge.createSession(chart)
            : DartJudgeSession(chart: chart);

        // Baseline frame at 988.0ms (all released)
        for (final sub in coordinator.stepSubsteps(nowMs: now)) {
          session.step(
            nowMs: sub.nowMs,
            sliderMask32: sub.sliderMask32,
            airMask6: sub.airMask6,
            airMotion: sub.airMotion,
          );
        }

        // Fast 4ms tap-and-release completely INSIDE a single 60Hz frame (996ms down -> 1000ms up -> 1004.67ms poll)!
        coordinator.onSliderPointerDown(
          pointerId: 77,
          normX: 4.5 / 16.0,
          normY: 0.25,
          timestampMs: 996.0,
        );
        coordinator.onSliderPointerUp(
          pointerId: 77,
          timestampMs: 1000.0,
        );

        now = 1004.67;
        final substeps = coordinator.stepSubsteps(nowMs: now);
        expect(substeps.length, 2, reason: '0->1->0 intra-frame transient must split into 2 ordered InputSubsteps ($backend)');
        expect(substeps[0].nowMs, lessThan(substeps[1].nowMs));
        expect(GroundSliderEngine.isLaneActive(substeps[0].sliderMask32, 4), isTrue);
        expect(GroundSliderEngine.isLaneActive(substeps[1].sliderMask32, 4), isFalse);

        final hitEvents = <JudgeEvent>[];
        for (final sub in substeps) {
          final snap = session.step(
            nowMs: sub.nowMs,
            sliderMask32: sub.sliderMask32,
            airMask6: sub.airMask6,
            airMotion: sub.airMotion,
          );
          hitEvents.addAll(snap.recentEvents);
        }
        expect(hitEvents.length, 1, reason: 'Fast 0->1->0 tap must NEVER drop across $backend FFI');
        expect(hitEvents.single.noteId, 1);
        expect(hitEvents.single.kind, JudgeKind.justiceCritical);
        expect(hitEvents.single.isHeaven, isTrue);

        final res = session.finish(song: null, chart: chart);
        expect(res.score, 1010000);
        expect(res.isAllJusticeCritical, isTrue);
        session.dispose();
      }
    });

    test(
      'achieves 0 MISS & 100% JUSTICE CRITICAL across real high-difficulty .c2s charts (60Hz/120Hz/jitter, Native FFI + Pure Dart)',
      () async {
        final mateDir = Directory(r'E:\Game\mate');
        if (!mateDir.existsSync()) {
          return; // Skip only when local E:/Game/mate dataset is absent
        }

        final bridge = HybridChuniEngineBridge();
        addTearDown(bridge.dispose);
        await bridge.mount(mateRoot: mateDir.path);
        final hasNative = bridge.nativeLoader.hasJudgeSession;

        File? locateC2s(int musicId, int diffIdx) {
          final idStr = musicId.toString().padLeft(4, '0');
          final diffStr = diffIdx.toString().padLeft(2, '0');
          for (final rel in [
            'data/A000/music/music$idStr/${idStr}_$diffStr.c2s',
            'bin/option/A900/music/music$idStr/${idStr}_$diffStr.c2s',
          ]) {
            final f = File('${mateDir.path}/$rel');
            if (f.existsSync()) return f;
          }
          return null;
        }

        // Real-world stress benchmark suite covering FREEDOM DiVE (EXP 11.5 & MAS),
        // Oshama Scramble! (ULT 15.0 w/ 163 AirCrush), B.B.K.K.B.K.K. (MAS & ULT),
        // 0428_04, 8206_05, plus ultra-dense AirAction/AirUp/AirDown charts.
        const benchmarks = <(String, int, int)>[
          ('FREEDOM DiVE EXP 11.5', 196, 2),
          ('FREEDOM DiVE MAS', 196, 3),
          ('Oshama Scramble! ULT 15.0', 333, 4),
          ('B.B.K.K.B.K.K. MAS', 3, 3),
          ('B.B.K.K.B.K.K. ULT', 3, 4),
          ('0428 ULT', 428, 4),
          ('8206 WE', 8206, 5),
          ('Tiger Rampage ULT', 27, 4),
          ('Gate of Fate ULT', 63, 4),
          ('luna blu ULT', 76, 4),
          ('Marisa ULT', 98, 4),
        ];

        int grandTotalAirJc = 0;
        int totalRunsVerified = 0;

        for (final (label, musicId, diffIdx) in benchmarks) {
          final c2sFile = locateC2s(musicId, diffIdx);
          if (c2sFile == null) continue;

          final dartChart = C2sParser.parse(
            c2sFile.readAsStringSync(),
            musicId: musicId,
            diffIdx: diffIdx,
            title: label,
          );
          final CompiledChart? nativeChart =
              hasNative ? await bridge.loadChart(musicId, diffIdx) : null;

          final backendEntries = <(String, CompiledChart)>[
            ('dart', dartChart),
            if (nativeChart != null && nativeChart.notes.isNotEmpty)
              ('native', nativeChart),
          ];

          for (final (backend, chart) in backendEntries) {
            final noteById = {for (final n in chart.notes) n.id: n};
            for (final mode in ['120hz', '60hz', 'jitter']) {
              totalRunsVerified++;
              final session = backend == 'native'
                  ? await bridge.createSession(chart)
                  : DartJudgeSession(chart: chart);
              final synth = AutoAirSynthesizer.fromChart(chart);
              final rng = math.Random(42);
              SessionSnapshot snap = SessionSnapshot.empty;

              int airJc = 0;
              int airJ = 0;
              int airA = 0;
              int airM = 0;
              int groundHit = 0;
              int groundMiss = 0;
              final nonJcDetails = <String>[];

              final endMs = chart.durationMs + 800.0;
              double t = 0.0;
              while (t <= endMs) {
                final autoAir = synth.step(
                  nowMs: t,
                  completedNoteIds: snap.completedNoteIds,
                );
                snap = session.step(
                  nowMs: t,
                  sliderMask32: 0, // Player ground input stays 100% untouched
                  airMask6: autoAir.airMask6,
                  airMotion: autoAir.airMotion,
                );
                for (final ev in snap.recentEvents) {
                  final n = noteById[ev.noteId];
                  final isAir = ev.isAir || (n?.isAirNote ?? false);
                  if (isAir) {
                    switch (ev.kind) {
                      case JudgeKind.justiceCritical:
                        airJc++;
                        break;
                      case JudgeKind.justice:
                        airJ++;
                        if (nonJcDetails.length < 5) {
                          nonJcDetails.add('J(id=${ev.noteId},${n?.type.name},dt=${ev.deltaMs.toStringAsFixed(1)})');
                        }
                        break;
                      case JudgeKind.attack:
                        airA++;
                        if (nonJcDetails.length < 5) {
                          nonJcDetails.add('A(id=${ev.noteId},${n?.type.name},dt=${ev.deltaMs.toStringAsFixed(1)})');
                        }
                        break;
                      case JudgeKind.miss:
                        airM++;
                        if (nonJcDetails.length < 5) {
                          nonJcDetails.add('MISS(id=${ev.noteId},${n?.type.name},dt=${ev.deltaMs.toStringAsFixed(1)})');
                        }
                        break;
                    }
                  } else {
                    if (ev.kind == JudgeKind.miss) {
                      groundMiss++;
                    } else if (n?.type != NoteType.damage) {
                      // Passive mine avoidance yields JC when untouched; all other
                      // ground notes (Tap/ExTap/Flick/Hold/Slide) must NOT hit!
                      groundHit++;
                    }
                  }
                }
                if (mode == '120hz') {
                  t += 1000.0 / 120.0;
                } else if (mode == '60hz') {
                  t += 1000.0 / 60.0;
                } else {
                  t += 16.0 + rng.nextDouble() * 17.0;
                }
              }
              session.dispose();
              grandTotalAirJc += airJc;

              expect(
                airJc,
                greaterThan(0),
                reason: 'Chart $label ($backend/$mode) must judge Air units',
              );
              expect(
                airM,
                0,
                reason: 'Zero Air MISS required on $label ($backend/$mode): $nonJcDetails',
              );
              expect(
                airA,
                0,
                reason: 'Zero Air ATTACK required on $label ($backend/$mode): $nonJcDetails',
              );
              expect(
                airJ,
                0,
                reason: '100% Air JUSTICE CRITICAL required on $label ($backend/$mode): $nonJcDetails',
              );
              expect(
                groundHit,
                0,
                reason: 'AutoAir must NEVER interfere with manual ground notes on $label ($backend/$mode)',
              );
              expect(
                groundMiss,
                greaterThan(0),
                reason: 'Untouched ground notes must miss normally on $label ($backend/$mode)',
              );
            }
          }
        }

        expect(totalRunsVerified, greaterThanOrEqualTo(30));
        expect(grandTotalAirJc, greaterThan(10000));
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });

  group('Adjustable Slider & Highway Layout Persistence & Touch Mapping', () {
    test('GameplaySettings persists sliderHeightRatio, sliderWidthRatio, highwayWidthRatio & highwayHeightRatio with clamping', () {
      const defaults = GameplaySettings();
      expect(defaults.sliderHeightRatio, closeTo(0.28, 1e-6));
      expect(defaults.sliderWidthRatio, closeTo(1.00, 1e-6));
      expect(defaults.highwayWidthRatio, closeTo(1.00, 1e-6));
      expect(defaults.highwayHeightRatio, closeTo(1.00, 1e-6));

      final custom = defaults.copyWith(
        sliderHeightRatio: 0.36,
        sliderWidthRatio: 0.85,
        highwayWidthRatio: 0.85,
        highwayHeightRatio: 1.10,
      );
      final restored = GameplaySettings.fromJson(custom.toJson());
      expect(restored.sliderHeightRatio, closeTo(0.36, 1e-6));
      expect(restored.sliderWidthRatio, closeTo(0.85, 1e-6));
      expect(restored.highwayWidthRatio, closeTo(0.85, 1e-6));
      expect(restored.highwayHeightRatio, closeTo(1.10, 1e-6));

      // Out-of-range values clamp cleanly.
      final clamped = defaults.copyWith(
        sliderHeightRatio: 0.99,
        sliderWidthRatio: 0.10,
        highwayWidthRatio: 0.20,
        highwayHeightRatio: 2.00,
      );
      expect(clamped.sliderHeightRatio, closeTo(0.44, 1e-6));
      expect(clamped.sliderWidthRatio, closeTo(0.65, 1e-6));
      expect(clamped.highwayWidthRatio, closeTo(0.60, 1e-6));
      expect(clamped.highwayHeightRatio, closeTo(1.15, 1e-6));

      // Legacy JSON missing new fields defaults cleanly.
      final legacy = GameplaySettings.fromJson(const <String, dynamic>{
        'noteSpeed': 8.0,
      });
      expect(legacy.sliderHeightRatio, closeTo(0.28, 1e-6));
      expect(legacy.sliderWidthRatio, closeTo(1.00, 1e-6));
      expect(legacy.highwayWidthRatio, closeTo(1.00, 1e-6));
      expect(legacy.highwayHeightRatio, closeTo(1.00, 1e-6));
    });

    testWidgets('ChuniInputSurface centers GroundSliderWidget at custom widthRatio & maps active track lanes accurately', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final coordinator = ChuniInputCoordinator();
      addTearDown(coordinator.dispose);

      const settings = GameplaySettings(
        hiddenTouchpadMode: false,
        sliderHeightRatio: 0.24,
        sliderWidthRatio: 0.80,
        highwayWidthRatio: 0.80,
        highwayHeightRatio: 0.95,
      );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 720)),
            child: ChuniInputSurface(
              coordinator: coordinator,
              settings: settings,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      final trackRect = GroundSliderWidget.computeActiveTrackRect(
        const Size(1280, 720),
        sliderHeightRatio: settings.sliderHeightRatio,
        sliderWidthRatio: settings.sliderWidthRatio,
      );
      expect(trackRect.height, closeTo(720 * 0.24, 0.5));
      expect(
        trackRect.width,
        closeTo(1280 * 0.80 - GroundSliderWidget.kAirBezelWidth * 2, 0.5),
      );

      // Tap center of lane 0 and lane 15 using exact computed active track coordinates!
      final lane0X = (GroundSliderWidget.laneDividerX(
                const Size(1280, 720),
                0,
                sliderHeightRatio: settings.sliderHeightRatio,
                sliderWidthRatio: settings.sliderWidthRatio,
              ) +
              GroundSliderWidget.laneDividerX(
                const Size(1280, 720),
                1,
                sliderHeightRatio: settings.sliderHeightRatio,
                sliderWidthRatio: settings.sliderWidthRatio,
              )) *
          0.5;
      final lane15X = (GroundSliderWidget.laneDividerX(
                const Size(1280, 720),
                15,
                sliderHeightRatio: settings.sliderHeightRatio,
                sliderWidthRatio: settings.sliderWidthRatio,
              ) +
              GroundSliderWidget.laneDividerX(
                const Size(1280, 720),
                16,
                sliderHeightRatio: settings.sliderHeightRatio,
                sliderWidthRatio: settings.sliderWidthRatio,
              )) *
          0.5;

      final g1 = await tester.startGesture(
        Offset(lane0X, trackRect.top + trackRect.height * 0.5),
        pointer: 101,
      );
      final g2 = await tester.startGesture(
        Offset(lane15X, trackRect.top + trackRect.height * 0.5),
        pointer: 102,
      );
      await tester.pump();

      final frame = coordinator.step();
      expect(GroundSliderEngine.isLaneActive(frame.sliderMask32, 0), isTrue);
      expect(GroundSliderEngine.isLaneActive(frame.sliderMask32, 15), isTrue);
      expect(GroundSliderEngine.isLaneActive(frame.sliderMask32, 7), isFalse);

      await g1.up();
      await g2.up();
      await tester.pump();
    });
  });
}
