import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';

typedef _SubstepInput = ({
  double nowMs,
  int sliderMask32,
  int airMask6,
  int airMotion,
});

int _laneBit32(int lane, {int row = 0}) => 1 << (lane.clamp(0, 15) * 2 + row);

/// Builds a dense synthetic 2,000+ judge-unit chart featuring jacks, chords,
/// BPM/Soflan speed changes, curved slides, holds, flicks, mines, air notes,
/// air-holds, air-actions, and playable air-crush ladders, together with a
/// deterministic 120Hz substep input stream.
({CompiledChart chart, List<_SubstepInput> stream}) _buildGoldenScenario({
  int cycles = 20,
}) {
  final notes = <ChartNote>[];
  final bpmEvents = <BpmEvent>[
    const BpmEvent(measure: 0, tick: 0, timeMs: 0.0, bpm: 150.0),
    const BpmEvent(measure: 8, tick: 0, timeMs: 12800.0, bpm: 210.0),
    const BpmEvent(measure: 18, tick: 0, timeMs: 28800.0, bpm: 120.0),
    const BpmEvent(measure: 28, tick: 0, timeMs: 44800.0, bpm: 185.0),
  ];
  final speedEvents = <SpeedEvent>[
    const SpeedEvent(
      timeMs: 0.0,
      durationMs: 12800.0,
      speedMultiplier: 1.0,
      hiSpeedGroup: 0,
    ),
    const SpeedEvent(
      timeMs: 12800.0,
      durationMs: 8000.0,
      speedMultiplier: 0.5,
      hiSpeedGroup: 0,
    ),
    const SpeedEvent(
      timeMs: 20800.0,
      durationMs: 12000.0,
      speedMultiplier: 2.0,
      hiSpeedGroup: 1,
    ),
    const SpeedEvent(
      timeMs: 32800.0,
      durationMs: 36000.0,
      speedMultiplier: 1.0,
      hiSpeedGroup: 0,
    ),
  ];

  // Scheduled point touches: map of step index -> OR'd sliderMask32,
  // and air states: map of step index -> (airMask6, airMotion).
  const double stepMs = 1000.0 / 120.0; // Exact 120Hz = 0.5F @ 60Hz
  final sliderByStep = <int, int>{};
  final airByStep = <int, (int mask6, int motion)>{};

  int stepIdxForMs(double ms) => (ms / stepMs).round();

  void addSliderMask(double ms, int mask32) {
    final idx = stepIdxForMs(ms);
    sliderByStep[idx] = (sliderByStep[idx] ?? 0) | mask32;
  }

  void addSliderHoldRange(double startMs, double endMs, int mask32) {
    final startIdx = stepIdxForMs(startMs);
    final endIdx = stepIdxForMs(endMs);
    for (int i = startIdx; i <= endIdx; i++) {
      sliderByStep[i] = (sliderByStep[i] ?? 0) | mask32;
    }
  }

  void setAir(double ms, int mask6, int motion) {
    airByStep[stepIdxForMs(ms)] = (mask6, motion);
  }

  void setAirRange(double startMs, double endMs, int mask6, int motion) {
    final startIdx = stepIdxForMs(startMs);
    final endIdx = stepIdxForMs(endMs);
    for (int i = startIdx; i <= endIdx; i++) {
      airByStep[i] = (mask6, motion);
    }
  }

  int nextId = 1;
  int totalUnits = 0;

  // Cat 0 timing offsets cycling through all 7 buckets:
  // fastAtk (-74ms), fastJus (-48ms), fastJcr (-24ms), jhv (0ms),
  // lateJcr (+24ms), lateJus (+48ms), lateAtk (+74ms).
  const timingOffsets = <double>[
    0.0,
    -24.0,
    24.0,
    -48.0,
    48.0,
    -74.0,
    74.0,
    0.0,
  ];

  for (int c = 0; c < cycles; c++) {
    final baseT = 1000.0 + c * 3200.0;

    // 1. Dense same-lane 8-note jack burst (110ms spacing -> exercises CUT=1 & earliestTargetPerLane)
    for (int j = 0; j < 8; j++) {
      final t = baseT + j * 110.0;
      final lane = (c.isEven ? 0 : 12);
      final id = nextId++;
      notes.add(ChartNote(
        id: id,
        type: NoteType.tap,
        lane: lane,
        width: 4,
        timeMs: t,
        hiSpeedGroup: j.isEven ? 0 : 1,
      ));
      totalUnits += 1;

      // Deliberately miss 1 jack note every 3rd cycle; otherwise hit with varied Cat 0 offsets
      // using alternating upper/lower rows so rapid consecutive taps always produce rising edges.
      if (!(c % 3 == 2 && j == 7)) {
        final offset = (j == 0 || j == 7) ? 0.0 : timingOffsets[(c + j) % timingOffsets.length];
        // Keep jack hits inside safe non-overlapping intervals.
        final clampedOffset = offset.clamp(-25.0, 25.0);
        addSliderMask(t + clampedOffset, _laneBit32(lane + 1, row: j & 1));
      }
    }

    // 2. Chord sea (16 double/triple chords = 36 notes: Tap + ExTap across lanes 0..15)
    final chordStart = baseT + 960.0;
    for (int k = 0; k < 16; k++) {
      final t = chordStart + k * 75.0;
      final leftLane = (k * 2) % 8;
      final rightLane = 8 + ((k * 2) % 8);
      final isExRight = k % 3 == 0;

      // Left chord Tap — hits all 7 Cat 0 timing buckets across chords!
      final leftId = nextId++;
      notes.add(ChartNote(
        id: leftId,
        type: NoteType.tap,
        lane: leftLane,
        width: 2,
        timeMs: t,
      ));
      totalUnits += 1;
      final offset = timingOffsets[(c * 3 + k) % timingOffsets.length];
      addSliderMask(t + offset, _laneBit32(leftLane, row: k & 1));

      // Right chord Tap / ExTap
      final rightId = nextId++;
      notes.add(ChartNote(
        id: rightId,
        type: isExRight ? NoteType.exTap : NoteType.tap,
        lane: rightLane,
        width: 2,
        timeMs: t,
        isEx: isExRight,
      ));
      totalUnits += 1;
      if (!(c % 4 == 1 && k == 15)) {
        final rightOffset = isExRight ? -50.0 : 0.0;
        addSliderMask(t + rightOffset, _laneBit32(rightLane, row: k & 1));
      }

      // Every 4th chord adds a 3rd center Tap note for dense 3-note chords
      if (k % 4 == 0) {
        final centerId = nextId++;
        notes.add(ChartNote(
          id: centerId,
          type: NoteType.tap,
          lane: 6,
          width: 4,
          timeMs: t,
        ));
        totalUnits += 1;
        addSliderMask(t, _laneBit32(7, row: (k ~/ 4) & 1));
      }
    }

    // 3. Curved Blue Slide (lanes 1 -> 9 -> 3, 6 ticks) + parallel Yellow Hold (lanes 12..15, 4 ticks)
    final sustainStart = baseT + 2240.0;
    final slideId = nextId++;
    final slideTicks = <double>[
      sustainStart + 100.0,
      sustainStart + 200.0,
      sustainStart + 300.0,
      sustainStart + 400.0,
      sustainStart + 500.0,
      sustainStart + 600.0,
    ];
    notes.add(ChartNote(
      id: slideId,
      type: NoteType.slideCurve,
      lane: 1,
      width: 4,
      timeMs: sustainStart,
      endTimeMs: sustainStart + 600.0,
      slidePoints: [
        SlideControlPoint(timeMs: sustainStart, lane: 1.0, width: 4.0, isCurve: true),
        SlideControlPoint(timeMs: sustainStart + 300.0, lane: 9.0, width: 4.0, isCurve: true),
        SlideControlPoint(timeMs: sustainStart + 600.0, lane: 3.0, width: 4.0, isCurve: true),
      ],
      tickTimesMs: slideTicks,
    ));
    totalUnits += 1 + slideTicks.length;

    // Trace curved slide smoothly on every substep across 600ms
    final slideSteps = (600.0 / stepMs).ceil();
    for (int s = 0; s <= slideSteps; s++) {
      final t = sustainStart + s * stepMs;
      final frac = (s / slideSteps).clamp(0.0, 1.0);
      final double lanePos = frac <= 0.5
          ? 1.0 + 8.0 * (frac * 2.0)
          : 9.0 - 6.0 * ((frac - 0.5) * 2.0);
      final targetLane = (lanePos + 1.0).round().clamp(0, 15);
      addSliderMask(t, _laneBit32(targetLane, row: 0));
    }

    final holdId = nextId++;
    final holdTicks = <double>[
      sustainStart + 150.0,
      sustainStart + 300.0,
      sustainStart + 450.0,
      sustainStart + 600.0,
    ];
    notes.add(ChartNote(
      id: holdId,
      type: NoteType.hold,
      lane: 12,
      width: 4,
      timeMs: sustainStart,
      endTimeMs: sustainStart + 600.0,
      tickTimesMs: holdTicks,
    ));
    totalUnits += 1 + holdTicks.length;

    // On odd cycles, briefly release Hold for 180ms mid-body then re-catch (tests dimming + KeepChecker MISS/lit toggle!)
    if (c.isOdd) {
      addSliderHoldRange(sustainStart, sustainStart + 160.0, _laneBit32(13, row: 1));
      // Gap 160..360ms (> 150ms -> dims & misses 300ms tick)
      addSliderHoldRange(sustainStart + 360.0, sustainStart + 610.0, _laneBit32(13, row: 1));
    } else {
      // Brief 30ms release within 50ms KEEP_JHV grace -> stays lit & JHV!
      addSliderHoldRange(sustainStart, sustainStart + 210.0, _laneBit32(13, row: 1));
      addSliderHoldRange(sustainStart + 240.0, sustainStart + 610.0, _laneBit32(13, row: 1));
    }

    // 4. Flick duo + Mine pair (around baseT + 2900..3080ms)
    final flick1T = baseT + 2900.0;
    notes.add(ChartNote(
      id: nextId++,
      type: NoteType.flick,
      lane: 0,
      width: 4,
      timeMs: flick1T,
      isFlick: true,
    ));
    totalUnits += 1;
    // Stage 1 tap + Stage 2 lateral swipe -> JHV
    addSliderMask(flick1T, _laneBit32(1, row: 0));
    addSliderMask(flick1T + 25.0, _laneBit32(3, row: 0));

    final flick2T = baseT + 2960.0;
    notes.add(ChartNote(
      id: nextId++,
      type: NoteType.flick,
      lane: 12,
      width: 4,
      timeMs: flick2T,
      isFlick: true,
    ));
    totalUnits += 1;
    if (c.isEven) {
      // Tap-only without swipe -> resolves to LATE ATTACK after +10F
      addSliderMask(flick2T, _laneBit32(13, row: 0));
    } else {
      // Late tap (+55ms) + slow slash (+110ms) -> HUD LATE JUSTICE (Cat 4, excluded from Cat 0!)
      addSliderMask(flick2T + 55.0, _laneBit32(13, row: 0));
      addSliderMask(flick2T + 110.0, _laneBit32(14, row: 0));
    }

    // Mines (lanes 6..7 and 8..9)
    final mine1T = baseT + 3000.0;
    notes.add(ChartNote(
      id: nextId++,
      type: NoteType.damage,
      lane: 6,
      width: 2,
      timeMs: mine1T,
    ));
    totalUnits += 1;
    // Deliberately touch mine on every 4th cycle -> MISS; otherwise untouched -> safe JHV!
    if (c % 4 == 3) {
      addSliderHoldRange(mine1T - 40.0, mine1T + 20.0, _laneBit32(6, row: 0));
    }

    // 5. Air complex: AirUp + AirHold (3 ticks) + 2 child AirActions + playable AirCrush (3 ticks)
    final airUpT = baseT + 240.0;
    notes.add(ChartNote(
      id: nextId++,
      type: NoteType.airUp,
      lane: 0,
      width: 16,
      timeMs: airUpT,
      airDirection: AirDirection.up,
    ));
    totalUnits += 1;
    setAir(airUpT - 16.0, 0x01, 0);
    setAir(airUpT - 8.0, 0x06, 1);
    setAir(airUpT, 0x18, 1);

    final airHoldT = baseT + 1050.0;
    final airHoldId = nextId++;
    final airHoldTicks = <double>[
      airHoldT + 200.0,
      airHoldT + 400.0,
      airHoldT + 600.0,
    ];
    notes.add(ChartNote(
      id: airHoldId,
      type: NoteType.airHold,
      lane: 4,
      width: 8,
      timeMs: airHoldT,
      endTimeMs: airHoldT + 600.0,
      airDirection: AirDirection.up,
      tickTimesMs: airHoldTicks,
    ));
    totalUnits += 1 + airHoldTicks.length;

    // 2 sequential child AirActions attached to this AirHold
    final act1T = airHoldT + 250.0;
    final act2T = airHoldT + 500.0;
    notes.add(ChartNote(
      id: nextId++,
      type: NoteType.airAction,
      lane: 4,
      width: 8,
      timeMs: act1T,
      airDirection: AirDirection.up,
      parentNoteId: airHoldId,
    ));
    notes.add(ChartNote(
      id: nextId++,
      type: NoteType.airAction,
      lane: 4,
      width: 8,
      timeMs: act2T,
      airDirection: AirDirection.up,
      parentNoteId: airHoldId,
    ));
    totalUnits += 2;

    // Wave up into AirHold head and keep raised, waving for AirActions
    setAir(airHoldT - 16.0, 0x01, 0);
    setAir(airHoldT - 8.0, 0x06, 1);
    setAir(airHoldT, 0x18, 1);
    setAirRange(airHoldT + 8.0, airHoldT + 610.0, 0x0F, 0);
    // Wave impulses for child AirActions
    setAir(act1T - 8.0, 0x03, 0);
    setAir(act1T, 0x1E, 1);
    setAir(act2T - 8.0, 0x03, 0);
    setAir(act2T, 0x1E, 1);

    // Playable AirCrush ladder (3 ticks)
    final crushT = baseT + 2400.0;
    final crushTicks = <double>[crushT, crushT + 120.0, crushT + 240.0];
    notes.add(ChartNote(
      id: nextId++,
      type: NoteType.airUp,
      lane: 0,
      width: 16,
      timeMs: crushT,
      endTimeMs: crushT + 240.0,
      isAirCrush: true,
      isDecorativeAirCrush: false,
      airDirection: AirDirection.up,
      tickTimesMs: crushTicks,
    ));
    totalUnits += crushTicks.length;
    for (final tk in crushTicks) {
      setAir(tk - 8.0, 0x01, 0);
      setAir(tk, 0x0E, 1);
    }
  }

  // Sort notes strictly by timeMs (preserving deterministic ID tiebreak) so
  // `_isSortedByTimeMs == true` activates the monotonic prefix cursor!
  notes.sort((a, b) {
    final cmp = a.timeMs.compareTo(b.timeMs);
    return cmp != 0 ? cmp : a.id.compareTo(b.id);
  });

  final durationMs = 1000.0 + cycles * 3200.0 + 1000.0;
  final chart = CompiledChart(
    musicId: 99999,
    diffIdx: 3, // HARD (±5F)
    title: 'Golden Replay 2000+ Stress Chart',
    artist: 'ChuniPort QA',
    constant: 14.9,
    durationMs: durationMs,
    totalComboWeight: totalUnits,
    bpmEvents: bpmEvents,
    speedEvents: speedEvents,
    notes: notes,
  );

  final totalSteps = (durationMs / stepMs).ceil() + 24;
  final stream = <_SubstepInput>[];
  for (int i = 0; i <= totalSteps; i++) {
    final nowMs = i * stepMs;
    final slider = sliderByStep[i] ?? 0;
    final air = airByStep[i];
    stream.add((
      nowMs: nowMs,
      sliderMask32: slider,
      airMask6: air?.$1 ?? 0,
      airMotion: air?.$2 ?? 0,
    ));
  }

  return (chart: chart, stream: stream);
}

bool _setsEqual(Set<int> a, Set<int> b) {
  if (a.length != b.length) return false;
  for (final x in a) {
    if (!b.contains(x)) return false;
  }
  return true;
}

bool _intListsEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void _assertSnapshotsBitExact(
  SessionSnapshot actual,
  SessionSnapshot expected, {
  required String context,
  bool checkEventTimeMs = true,
  bool verifyFullCompletedSet = true,
}) {
  if (actual.nowMs != expected.nowMs) {
    fail('$context nowMs mismatch: actual=${actual.nowMs} expected=${expected.nowMs}');
  }
  if (actual.score != expected.score) {
    fail('$context score mismatch: actual=${actual.score} expected=${expected.score}');
  }
  if (actual.maxPossibleScore != expected.maxPossibleScore) {
    fail('$context maxPossibleScore mismatch: actual=${actual.maxPossibleScore} expected=${expected.maxPossibleScore}');
  }
  if (actual.combo != expected.combo) {
    fail('$context combo mismatch: actual=${actual.combo} expected=${expected.combo}');
  }
  if (actual.maxCombo != expected.maxCombo) {
    fail('$context maxCombo mismatch: actual=${actual.maxCombo} expected=${expected.maxCombo}');
  }
  if (actual.justiceCritical != expected.justiceCritical) {
    fail('$context jc mismatch: actual=${actual.justiceCritical} expected=${expected.justiceCritical}');
  }
  if (actual.justiceHeaven != expected.justiceHeaven) {
    fail('$context jhv mismatch: actual=${actual.justiceHeaven} expected=${expected.justiceHeaven}');
  }
  if (actual.justice != expected.justice) {
    fail('$context j mismatch: actual=${actual.justice} expected=${expected.justice}');
  }
  if (actual.attack != expected.attack) {
    fail('$context a mismatch: actual=${actual.attack} expected=${expected.attack}');
  }
  if (actual.miss != expected.miss) {
    fail('$context m mismatch: actual=${actual.miss} expected=${expected.miss}');
  }
  if (actual.heavenCombo != expected.heavenCombo) {
    fail('$context heavenCombo mismatch: actual=${actual.heavenCombo} expected=${expected.heavenCombo}');
  }
  if (actual.fastCount != expected.fastCount) {
    fail('$context fastCount mismatch: actual=${actual.fastCount} expected=${expected.fastCount}');
  }
  if (actual.lateCount != expected.lateCount) {
    fail('$context lateCount mismatch: actual=${actual.lateCount} expected=${expected.lateCount}');
  }
  if (actual.gaugeRatio != expected.gaugeRatio) {
    fail('$context gaugeRatio mismatch: actual=${actual.gaugeRatio} expected=${expected.gaugeRatio}');
  }
  if (actual.isFullCombo != expected.isFullCombo) {
    fail('$context isFullCombo mismatch: actual=${actual.isFullCombo} expected=${expected.isFullCombo}');
  }
  if (actual.isAllJustice != expected.isAllJustice) {
    fail('$context isAllJustice mismatch: actual=${actual.isAllJustice} expected=${expected.isAllJustice}');
  }
  if (actual.isAllJusticeCritical != expected.isAllJusticeCritical) {
    fail('$context isAllJusticeCritical mismatch: actual=${actual.isAllJusticeCritical} expected=${expected.isAllJusticeCritical}');
  }
  if (actual.completedNoteIds.length != expected.completedNoteIds.length) {
    fail('$context completedNoteIds.length mismatch: actual=${actual.completedNoteIds.length} expected=${expected.completedNoteIds.length}');
  }
  if (verifyFullCompletedSet &&
      !_setsEqual(actual.completedNoteIds, expected.completedNoteIds)) {
    fail('$context completedNoteIds content mismatch');
  }
  if (!_setsEqual(actual.litSustainNoteIds, expected.litSustainNoteIds)) {
    fail('$context litSustainNoteIds mismatch: actual=${actual.litSustainNoteIds} expected=${expected.litSustainNoteIds}');
  }
  if (!_setsEqual(actual.activeNoteIds, expected.activeNoteIds)) {
    fail('$context activeNoteIds mismatch: actual=${actual.activeNoteIds} expected=${expected.activeNoteIds}');
  }
  if (!_intListsEqual(actual.cat0JudgeDetail, expected.cat0JudgeDetail)) {
    fail('$context cat0JudgeDetail mismatch: actual=${actual.cat0JudgeDetail} expected=${expected.cat0JudgeDetail}');
  }
  if (actual.deltaHistoryMs.isNotEmpty) {
    fail('$context real-time snapshot deltaHistoryMs must be empty, got len=${actual.deltaHistoryMs.length}');
  }
  if (actual.recentEvents.length != expected.recentEvents.length) {
    fail('$context recentEvents.length mismatch: actual=${actual.recentEvents.length} expected=${expected.recentEvents.length}');
  }
  for (int i = 0; i < expected.recentEvents.length; i++) {
    final a = actual.recentEvents[i];
    final e = expected.recentEvents[i];
    if (a.noteId != e.noteId ||
        a.kind != e.kind ||
        a.deltaMs != e.deltaMs ||
        a.lane != e.lane ||
        a.width != e.width ||
        a.isAir != e.isAir ||
        (checkEventTimeMs && a.timeMs != e.timeMs) ||
        a.isHeaven != e.isHeaven ||
        a.isFast != e.isFast ||
        a.isLate != e.isLate ||
        a.scoreCategory != e.scoreCategory ||
        a.sfxStage != e.sfxStage ||
        a.tickSeq != e.tickSeq) {
      fail('$context ev[$i] mismatch: actual=${a.toJson()} expected=${e.toJson()}');
    }
  }
}

void _assertPlayResultsBitExact(
  PlayResult actual,
  PlayResult expected, {
  required String context,
  bool checkDeltaHistoryExact = true,
}) {
  expect(actual.score, expected.score, reason: '$context score');
  expect(actual.rank, expected.rank, reason: '$context rank');
  expect(
    actual.singleRating,
    expected.singleRating,
    reason: '$context singleRating',
  );
  expect(actual.maxCombo, expected.maxCombo, reason: '$context maxCombo');
  expect(actual.totalNotes, expected.totalNotes, reason: '$context totalNotes');
  expect(
    actual.justiceCritical,
    expected.justiceCritical,
    reason: '$context jc',
  );
  expect(
    actual.justiceHeaven,
    expected.justiceHeaven,
    reason: '$context jhv',
  );
  expect(
    actual.heavenCombo,
    expected.heavenCombo,
    reason: '$context heavenCombo',
  );
  expect(actual.justice, expected.justice, reason: '$context j');
  expect(actual.attack, expected.attack, reason: '$context a');
  expect(actual.miss, expected.miss, reason: '$context m');
  expect(actual.fastCount, expected.fastCount, reason: '$context fastCount');
  expect(actual.lateCount, expected.lateCount, reason: '$context lateCount');
  expect(
    actual.isFullCombo,
    expected.isFullCombo,
    reason: '$context isFullCombo',
  );
  expect(
    actual.isAllJustice,
    expected.isAllJustice,
    reason: '$context isAllJustice',
  );
  expect(
    actual.isAllJusticeCritical,
    expected.isAllJusticeCritical,
    reason: '$context isAllJusticeCritical',
  );
  expect(
    actual.cat0JudgeDetail,
    expected.cat0JudgeDetail,
    reason: '$context cat0JudgeDetail',
  );
  if (checkDeltaHistoryExact) {
    expect(
      actual.deltaHistoryMs.length,
      expected.deltaHistoryMs.length,
      reason: '$context deltaHistoryMs.length',
    );
    for (int i = 0; i < expected.deltaHistoryMs.length; i++) {
      expect(
        actual.deltaHistoryMs[i],
        expected.deltaHistoryMs[i],
        reason: '$context deltaHistoryMs[$i]',
      );
    }
  }
}

/// Capturing fake loader to test `HybridChuniEngineBridge._buildNativeMountConfig`
/// deterministic multi-pack sorting without requiring a live native DLL.
class _CapturingMountNativeLoader extends NativeFfiLoader {
  _CapturingMountNativeLoader() : super(autoLoad: false);

  Map<String, dynamic>? lastMountConfig;

  @override
  bool get isLibraryLoaded => true;

  @override
  bool get hasVfsMount => true;

  @override
  bool get hasVfsVersionInfo => true;

  @override
  bool get hasAnyOperationalSymbol => true;

  @override
  int vfsMount(Map<String, dynamic> config) {
    lastMountConfig = config;
    return 101;
  }

  @override
  void vfsUnmount(int handle) {}

  @override
  String? vfsVersionInfoJson(int handle) => jsonEncode({
        'gameName': 'CHUNITHM',
        'verMajor': 2,
        'verMinor': 50,
        'verRelease': 20,
        'totalSongs': 1,
        'layers': const [],
      });
}

/// Fake binary step loader that simulates `chuni_session_step_bin` + lossless
/// overflow fallback via `chuni_session_take_overflow_json` on any platform.
class _FakeBinaryAndOverflowLoader extends NativeFfiLoader {
  _FakeBinaryAndOverflowLoader() : super(autoLoad: false);

  int stepBinCalls = 0;
  int overflowJsonCalls = 0;
  bool triggerOverflowOnNextStep = false;
  String? nextOverflowJson;

  @override
  bool get hasJudgeSession => true;

  @override
  bool get hasJudgeSessionStepBin => true;

  @override
  int sessionStepBin(
    int sessHandle,
    double nowMs,
    int sliderMask32,
    int airMask6,
    int airMotion,
    Pointer<ChuniStepBinBuffer> outBuf,
  ) {
    stepBinCalls++;
    final buf = outBuf.ref;
    buf.nowMs = nowMs;
    buf.abiVersion = ChuniStepBinConst.abiVersionV1;
    if (triggerOverflowOnNextStep) {
      triggerOverflowOnNextStep = false;
      buf.overflowFlag = ChuniStepBinConst.overflowEvents;
      buf.flags = ChuniStepBinConst.flagOverflow;
      return 0;
    }
    buf.overflowFlag = 0;
    buf.flags = 0;
    buf.gaugeValue = 12.5;
    buf.gaugeRatio = 0.125;
    buf.score = 505000;
    buf.maxPossibleScore = 1010000;
    buf.combo = 1;
    buf.maxCombo = 1;
    buf.jc = 1;
    buf.jhv = 1;
    buf.j = 0;
    buf.a = 0;
    buf.m = 0;
    buf.heavenCombo = 1;
    buf.maxHeavenCombo = 1;
    buf.fastCount = 0;
    buf.lateCount = 0;
    buf.totalNotes = 2;
    buf.judgedCount = 1;
    for (int i = 0; i < 7; i++) {
      buf.cat0JudgeDetail[i] = i == 3 ? 1 : 0;
    }
    buf.eventCount = 1;
    buf.totalEventsEmitted = 1;
    buf.events[0].deltaMs = 0.0;
    buf.events[0].noteId = 1;
    buf.events[0].lane = 0;
    buf.events[0].width = 4;
    buf.events[0].tickSeq = 0;
    buf.events[0].noteKind = 4; // Hold
    buf.events[0].grade = ChuniStepBinConst.gradeJusticeCritical;
    buf.events[0].scoreCategory = 0;
    buf.events[0].sfxStage = 0;
    buf.events[0].eventFlags = ChuniStepBinConst.eventFlagIsHeaven;
    buf.completedDeltaCount = 0;
    buf.litSustainCount = 1;
    buf.litSustainIds[0] = 1;
    buf.activeCount = 1;
    buf.activeIds[0] = 1;
    return 0;
  }

  @override
  String? sessionTakeOverflowJson(int sessHandle) {
    overflowJsonCalls++;
    return nextOverflowJson;
  }

  @override
  void sessionDestroy(int sessHandle) {}
}

Future<File> _writeMinimalChupack(
  Directory dir,
  String fileName, {
  required String packKind,
  required int major,
  required int minor,
  required int release,
  int prevRelease = 0,
  int musicCount = 10,
  int generatedAtMs = 1700000000000,
}) async {
  final archive = Archive();
  final dataConf = utf8.encode(
    '[Version]\nName = CHUNITHM\nVerMajor = $major\nVerMinor = $minor\nVerRelease = $release\n',
  );
  archive.addFile(ArchiveFile('data.conf', dataConf.length, dataConf));
  final header = utf8.encode(jsonEncode({
    'format_version': 1,
    'pack_kind': packKind,
    'requires_base': packKind == 'mobile_delta' || packKind == 'delta',
    'effective_version': {
      'name': 'CHUNITHM',
      'major': major,
      'minor': minor,
      'release': release,
    },
    if (prevRelease > 0)
      'previous_version': {
        'name': 'CHUNITHM',
        'major': major,
        'minor': minor,
        'release': prevRelease,
      },
    'music_count': musicCount,
    'generated_at_ms': generatedAtMs,
  }));
  archive.addFile(ArchiveFile('pack_header.json', header.length, header));
  final bytes = ZipEncoder().encode(archive);
  final file = File(p.join(dir.path, fileName));
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

void main() {
  group('Track B OPT-1 / iOS-R1 / AND-1 Binary ABI & Zero-Alloc Invariants', () {
    test('ChuniBinJudgeEvent (32B) and ChuniStepBinBuffer (1680B) match locked C-ABI v1 sizes', () {
      expect(sizeOf<ChuniBinJudgeEvent>(), 32);
      expect(sizeOf<ChuniStepBinBuffer>(), 1680);
    });

    test('DartJudgeSession real-time snapshot views: empty deltaHistoryMs, ping-pong lit isolation, cached unmodifiable views', () {
      const chart = CompiledChart(
        musicId: 77001,
        diffIdx: 3,
        title: 'View Isolation Test',
        artist: 'QA',
        constant: 14.0,
        durationMs: 4000,
        totalComboWeight: 5,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.tap, lane: 0, width: 4, timeMs: 500),
          ChartNote(
            id: 2,
            type: NoteType.hold,
            lane: 4,
            width: 4,
            timeMs: 1000,
            endTimeMs: 1600,
            tickTimesMs: [1300, 1600],
          ),
          ChartNote(
            id: 3,
            type: NoteType.hold,
            lane: 10,
            width: 4,
            timeMs: 1400,
            endTimeMs: 1800,
            tickTimesMs: [1800],
          ),
        ],
      );

      final sess = DartJudgeSession(chart: chart);

      // Step 1: Hit Tap #1 at +24ms (outer JCR LATE -> recorded in deltaHistoryMs & cat0JudgeDetail[4])
      final snap1 = sess.step(
        nowMs: 524.0,
        sliderMask32: _laneBit32(1),
        airMask6: 0,
        airMotion: 0,
      );
      expect(snap1.deltaHistoryMs, isEmpty);
      expect(snap1.completedNoteIds, contains(1));
      expect(() => snap1.completedNoteIds.add(999), throwsUnsupportedError);
      expect(() => snap1.cat0JudgeDetail[0] = 99, throwsUnsupportedError);
      expect(snap1.cat0JudgeDetail, [0, 0, 0, 0, 1, 0, 0]);

      // Step 2: Hit Hold #2 -> litSustainNoteIds == {2}
      sess.step(nowMs: 950.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      final snapHold2Lit = sess.step(
        nowMs: 1000.0,
        sliderMask32: _laneBit32(5),
        airMask6: 0,
        airMotion: 0,
      );
      expect(snapHold2Lit.litSustainNoteIds, {2});
      expect(snapHold2Lit.activeNoteIds, {2});
      expect(identical(snap1.completedNoteIds, snapHold2Lit.completedNoteIds), isTrue);
      expect(identical(snap1.cat0JudgeDetail, snapHold2Lit.cat0JudgeDetail), isTrue);

      // Step 3: On the VERY NEXT step, hold BOTH #2 and #3 -> lit becomes {2, 3}.
      // Ping-pong isolation guarantees `snapHold2Lit` STILL reports `{2}` (not mutated to `{2, 3}`)!
      final snapHold23Lit = sess.step(
        nowMs: 1400.0,
        sliderMask32: _laneBit32(5) | _laneBit32(11),
        airMask6: 0,
        airMotion: 0,
      );
      expect(snapHold23Lit.litSustainNoteIds, {2, 3});
      expect(
        snapHold2Lit.litSustainNoteIds,
        {2},
        reason: 'Ping-pong double buffer must not clobber previous snapshot lit view',
      );

      // Step 4: Release both holds -> dims after KEEP grace -> empty const set!
      sess.step(nowMs: 1450.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      final snapEmptyLit = sess.step(
        nowMs: 1550.0,
        sliderMask32: 0,
        airMask6: 0,
        airMotion: 0,
      );
      expect(snapEmptyLit.litSustainNoteIds, isEmpty);
      expect(identical(snapEmptyLit.litSustainNoteIds, const <int>{}), isTrue);

      // Step 5: Finish song and verify finish() returns full deltaHistoryMs & frozen cat0JudgeDetail
      sess.step(nowMs: 1850.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      final res = sess.finish(song: null, chart: chart);
      expect(res.deltaHistoryMs.length, 3); // Tap #1 (+24ms) + Hold #2 head (0ms) + Hold #3 head (0ms)
      expect(res.deltaHistoryMs.first, closeTo(24.0, 1e-6));
      expect(res.cat0JudgeDetail, [0, 0, 0, 2, 1, 0, 0]);
      expect(identical(res.cat0JudgeDetail, snapHold23Lit.cat0JudgeDetail), isFalse);
      sess.dispose();
    });

    test('ChartAwareNativeJudgeSession binary step + lossless overflow JSON fallback + view caching', () {
      const chart = CompiledChart(
        musicId: 77002,
        diffIdx: 3,
        title: 'Binary Overflow Mock',
        artist: 'QA',
        constant: 14.0,
        durationMs: 3000,
        totalComboWeight: 2,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(
            id: 1,
            type: NoteType.hold,
            lane: 0,
            width: 4,
            timeMs: 1000,
            endTimeMs: 1500,
            tickTimesMs: [1500],
          ),
        ],
      );

      final fakeLoader = _FakeBinaryAndOverflowLoader();
      final sess = ChartAwareNativeJudgeSession(
        loader: fakeLoader,
        sessionHandle: 55,
        chart: chart,
      );
      expect(sess.isUsingBinaryStep, isTrue);

      // Step 1: Normal binary step (Hold #1 head hit + lit)
      final snap1 = sess.step(
        nowMs: 1000.0,
        sliderMask32: _laneBit32(1),
        airMask6: 0,
        airMotion: 0,
      );
      expect(fakeLoader.stepBinCalls, 1);
      expect(fakeLoader.overflowJsonCalls, 0);
      expect(sess.binaryStepCount, 1);
      expect(snap1.score, 505000);
      expect(snap1.combo, 1);
      expect(snap1.justiceHeaven, 1);
      expect(snap1.litSustainNoteIds, {1});
      expect(snap1.deltaHistoryMs, isEmpty);
      expect(snap1.cat0JudgeDetail, [0, 0, 0, 1, 0, 0, 0]);

      // Step 2: Trigger overflow -> falls back losslessly to chuni_session_take_overflow_json
      fakeLoader.triggerOverflowOnNextStep = true;
      fakeLoader.nextOverflowJson = jsonEncode({
        'now_ms': 1500.0,
        'score': 1010000,
        'combo': 2,
        'max_combo': 2,
        'heaven_combo': 2,
        'gauge_value': 25.0,
        'lit_sustain_note_ids': <int>[],
        'completed_note_ids': [1],
        'events': [
          {
            'note_id': 1,
            'kind': 'hold',
            'grade': 'justice_critical',
            'is_heaven': true,
            'delta_ms': 0.0,
            'lane': 0,
            'width': 4,
            'score_category': 1,
            'sfx_stage': 0,
            'tick_seq': 1,
          },
        ],
      });
      final snap2 = sess.step(
        nowMs: 1500.0,
        sliderMask32: _laneBit32(1),
        airMask6: 0,
        airMotion: 0,
      );
      expect(fakeLoader.stepBinCalls, 2);
      expect(fakeLoader.overflowJsonCalls, 1);
      expect(sess.overflowFallbackCount, 1);
      expect(snap2.score, 1010000);
      expect(snap2.combo, 2);
      expect(snap2.isFullCombo, isTrue);
      expect(snap2.isAllJustice, isTrue);
      expect(snap2.isAllJusticeCritical, isTrue);
      expect(snap2.completedNoteIds, {1});
      expect(snap2.litSustainNoteIds, isEmpty);
      // Ping-pong isolation: snap1 still holds {1}!
      expect(snap1.litSustainNoteIds, {1});

      // Fallback finish() still returns full deltaHistoryMs (not empty real-time list!)
      final res = sess.finish(song: null, chart: chart);
      expect(res.deltaHistoryMs, [0.0]);
      expect(res.cat0JudgeDetail, [0, 0, 0, 1, 0, 0, 0]);
      sess.dispose();
    });
  });

  group('§6.2 Golden Replay Bit-Exact Equivalence (2,000+ Judge Units)', () {
    late CompiledChart goldenChart;
    late List<_SubstepInput> goldenStream;

    setUpAll(() {
      // 32 cycles * 69 judge units = 2,208 judge units (>= 2,000) across ~103s
      final scenario = _buildGoldenScenario(cycles: 32);
      goldenChart = scenario.chart;
      goldenStream = scenario.stream;
    });

    test('DartJudgeSession (prefix cursor + cached views) is 100% bit-exact vs unoptimized full-scan reference across all substeps & PlayResult', () {
      expect(goldenChart.totalComboWeight, greaterThanOrEqualTo(2000));
      expect(goldenStream.length, greaterThan(7000));

      const cfg = JudgeTimingConfig(diffIdx: 3, is120Hz: true);
      final refSess = DartJudgeSession(
        chart: goldenChart,
        config: cfg,
        enablePrefixCursor: false,
      );
      final optSess = DartJudgeSession(
        chart: goldenChart,
        config: cfg,
        enablePrefixCursor: true,
      );

      int totalEventsSeen = 0;
      int nonEmptyLitSteps = 0;
      int lastVerifiedCompletedLen = -1;

      for (int i = 0; i < goldenStream.length; i++) {
        final inp = goldenStream[i];
        final refSnap = refSess.step(
          nowMs: inp.nowMs,
          sliderMask32: inp.sliderMask32,
          airMask6: inp.airMask6,
          airMotion: inp.airMotion,
        );
        final optSnap = optSess.step(
          nowMs: inp.nowMs,
          sliderMask32: inp.sliderMask32,
          airMask6: inp.airMask6,
          airMotion: inp.airMotion,
        );

        final completedChanged =
            optSnap.completedNoteIds.length != lastVerifiedCompletedLen;
        _assertSnapshotsBitExact(
          optSnap,
          refSnap,
          context: 'Dart prefix-cursor vs full-scan @ step=$i (${inp.nowMs.toStringAsFixed(2)}ms)',
          verifyFullCompletedSet: completedChanged,
        );
        if (completedChanged) {
          lastVerifiedCompletedLen = optSnap.completedNoteIds.length;
        }
        totalEventsSeen += optSnap.recentEvents.length;
        if (optSnap.litSustainNoteIds.isNotEmpty) {
          nonEmptyLitSteps++;
        }
      }

      final refRes = refSess.finish(song: null, chart: goldenChart);
      final optRes = optSess.finish(song: null, chart: goldenChart);
      _assertPlayResultsBitExact(
        optRes,
        refRes,
        context: 'Dart prefix-cursor vs full-scan PlayResult',
      );

      // Verify the golden chart thoroughly exercised every judgement & Cat 0 bucket!
      expect(optRes.totalNotes, greaterThanOrEqualTo(2000));
      expect(totalEventsSeen, greaterThanOrEqualTo(2000));
      expect(nonEmptyLitSteps, greaterThan(500));
      expect(optRes.justiceHeaven, greaterThan(500));
      expect(optRes.justice, greaterThan(50));
      expect(optRes.attack, greaterThan(50));
      expect(optRes.miss, greaterThan(10));
      expect(optRes.fastCount, greaterThan(50));
      expect(optRes.lateCount, greaterThan(50));
      expect(optRes.deltaHistoryMs.length, greaterThan(500));
      for (int b = 0; b < 7; b++) {
        expect(
          optRes.cat0JudgeDetail[b],
          greaterThan(0),
          reason: 'Golden replay must exercise Cat 0 bucket $b',
        );
      }

      refSess.dispose();
      optSess.dispose();
    });

    test('ChartAwareNativeJudgeSession binary fast path (chuni_session_step_bin) is 100% bit-exact vs JSON path & overflow fallback on chuni_core.dll', () async {
      final candidateDlls = [
        p.join(Directory.current.path, 'windows', 'native', 'chuni_core.dll'),
        r'E:\ChuniPort\dist\win-x64\chuni_core.dll',
      ];
      String? dllPath;
      for (final c in candidateDlls) {
        if (File(c).existsSync()) {
          dllPath = c;
          break;
        }
      }
      if (!Platform.isWindows || dllPath == null) {
        return;
      }

      final bridge = HybridChuniEngineBridge(overrideNativeLibraryPath: dllPath);
      expect(bridge.isUsingNativeFfi, isTrue);

      final jsonSess = await bridge.createSession(
        goldenChart,
        judgeConfig: const <String, dynamic>{
          'diff_idx': 3,
          'is_120hz': true,
          'prefer_binary_step': false,
        },
      );
      final binSess = await bridge.createSession(
        goldenChart,
        judgeConfig: const <String, dynamic>{
          'diff_idx': 3,
          'is_120hz': true,
          'prefer_binary_step': true,
        },
      );
      expect(jsonSess, isA<ChartAwareNativeJudgeSession>());
      expect(binSess, isA<ChartAwareNativeJudgeSession>());

      final jsonNative = jsonSess as ChartAwareNativeJudgeSession;
      final binNative = binSess as ChartAwareNativeJudgeSession;
      expect(jsonNative.isUsingBinaryStep, isFalse);

      int lastNativeCompletedLen = -1;
      for (int i = 0; i < goldenStream.length; i++) {
        final inp = goldenStream[i];
        final js = jsonNative.step(
          nowMs: inp.nowMs,
          sliderMask32: inp.sliderMask32,
          airMask6: inp.airMask6,
          airMotion: inp.airMotion,
        );
        final bs = binNative.step(
          nowMs: inp.nowMs,
          sliderMask32: inp.sliderMask32,
          airMask6: inp.airMask6,
          airMotion: inp.airMotion,
        );
        final completedChanged =
            bs.completedNoteIds.length != lastNativeCompletedLen;
        _assertSnapshotsBitExact(
          bs,
          js,
          context: 'Native BIN vs JSON @ step=$i (${inp.nowMs.toStringAsFixed(2)}ms)',
          verifyFullCompletedSet: completedChanged,
        );
        if (completedChanged) {
          lastNativeCompletedLen = bs.completedNoteIds.length;
        }
      }

      final jsonRes = jsonNative.finish(song: null, chart: goldenChart);
      final binRes = binNative.finish(song: null, chart: goldenChart);
      _assertPlayResultsBitExact(
        binRes,
        jsonRes,
        context: 'Native BIN vs JSON PlayResult',
      );

      if (bridge.nativeLoader.hasJudgeSessionStepBin) {
        expect(binNative.isUsingBinaryStep, isTrue);
        expect(binNative.binaryStepCount, greaterThan(1000));

        // Real DLL overflow test: 40 simultaneous taps timed out on a single substep
        // exceeds CHUNI_BIN_MAX_EVENTS (32), forcing chuni_session_take_overflow_json!
        final overflowNotes = List<ChartNote>.generate(
          40,
          (idx) => ChartNote(
            id: idx + 1,
            type: NoteType.tap,
            lane: (idx % 16),
            width: 1,
            timeMs: 1000.0,
          ),
        );
        final overflowChart = CompiledChart(
          musicId: 99998,
          diffIdx: 3,
          title: 'Overflow 40-Event Chart',
          artist: 'QA',
          constant: 14.0,
          durationMs: 2000.0,
          totalComboWeight: 40,
          bpmEvents: const [],
          speedEvents: const [],
          notes: overflowNotes,
        );
        final ovJson = await bridge.createSession(
          overflowChart,
          judgeConfig: const {'diff_idx': 3, 'prefer_binary_step': false},
        ) as ChartAwareNativeJudgeSession;
        final ovBin = await bridge.createSession(
          overflowChart,
          judgeConfig: const {'diff_idx': 3, 'prefer_binary_step': true},
        ) as ChartAwareNativeJudgeSession;

        for (final t in const [950.0, 1000.0, 1100.0, 1200.0]) {
          final sJson = ovJson.step(nowMs: t, sliderMask32: 0, airMask6: 0, airMotion: 0);
          final sBin = ovBin.step(nowMs: t, sliderMask32: 0, airMask6: 0, airMotion: 0);
          _assertSnapshotsBitExact(
            sBin,
            sJson,
            context: 'Real DLL overflow BIN vs JSON @ ${t}ms',
          );
        }
        expect(ovBin.overflowFallbackCount, greaterThanOrEqualTo(1));
        _assertPlayResultsBitExact(
          ovBin.finish(song: null, chart: overflowChart),
          ovJson.finish(song: null, chart: overflowChart),
          context: 'Real DLL overflow PlayResult',
        );
        ovJson.dispose();
        ovBin.dispose();
      }

      jsonNative.dispose();
      binNative.dispose();
      bridge.dispose();
    });
  });

  group('Track A Point 2: HybridChuniEngineBridge Deterministic Multi-Pack Sorting', () {
    test('sorts pack_paths as Starter < Base < Delta(version asc) and skips disabledPacks', () async {
      final tmpDir = await Directory.systemTemp.createTemp('chuni_hybrid_sort_');
      try {
        final deltaNew = await _writeMinimalChupack(
          tmpDir,
          'aaa_update_2.chupack',
          packKind: 'mobile_delta',
          major: 2,
          minor: 50,
          release: 20,
          prevRelease: 14,
          musicCount: 15,
          generatedAtMs: 1700000020000,
        );
        final basePack = await _writeMinimalChupack(
          tmpDir,
          'zzz_full_base.chupack',
          packKind: 'mobile_authentic',
          major: 2,
          minor: 50,
          release: 1,
          musicCount: 2245,
          generatedAtMs: 1700000000000,
        );
        final deltaOld = await _writeMinimalChupack(
          tmpDir,
          'mmm_update_1.chupack',
          packKind: 'mobile_delta',
          major: 2,
          minor: 50,
          release: 14,
          prevRelease: 1,
          musicCount: 63,
          generatedAtMs: 1700000010000,
        );
        final starterPack = await _writeMinimalChupack(
          tmpDir,
          'kkk_starter.chupack',
          packKind: 'starter',
          major: 2,
          minor: 50,
          release: 1,
          musicCount: 6,
          generatedAtMs: 1700000000000,
        );
        final disabledDelta = await _writeMinimalChupack(
          tmpDir,
          'bbb_disabled_delta.chupack',
          packKind: 'mobile_delta',
          major: 2,
          minor: 50,
          release: 25,
          prevRelease: 20,
          musicCount: 5,
          generatedAtMs: 1700000030000,
        );

        // Mark `bbb_disabled_delta.chupack` as uninstalled-without-delete in .light_mount_state.json
        await File(p.join(tmpDir.path, '.light_mount_state.json')).writeAsString(
          jsonEncode({
            'schemaVersion': 2,
            'disabledPacks': [p.basename(disabledDelta.path).toLowerCase()],
            'packs': const <String, dynamic>{},
          }),
        );

        final loader = _CapturingMountNativeLoader();
        final bridge = HybridChuniEngineBridge(nativeLoader: loader);
        await bridge.mount(
          packDir: tmpDir.path,
          // Deliberately pass shuffled extraLayers order too!
          extraLayers: [deltaNew.path, starterPack.path, basePack.path, deltaOld.path],
        );

        final cfg = loader.lastMountConfig;
        expect(cfg, isNotNull);
        final packPaths = (cfg!['pack_paths'] as List).cast<String>();
        final basenames = packPaths.map(p.basename).toList();
        expect(basenames, [
          'kkk_starter.chupack',
          'zzz_full_base.chupack',
          'mmm_update_1.chupack',
          'aaa_update_2.chupack',
        ]);
        expect(basenames, isNot(contains('bbb_disabled_delta.chupack')));
        bridge.dispose();
      } finally {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      }
    });
  });
}
