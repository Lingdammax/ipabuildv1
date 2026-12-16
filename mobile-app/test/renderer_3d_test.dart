import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuniport_mobile/app/chuni_app_controller.dart';
import 'package:chuniport_mobile/app/gameplay_screen.dart';
import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:chuniport_mobile/gameplay/renderer/renderer.dart';
import 'package:chuniport_mobile/input/input.dart';

class _FakeTextureBridge implements ChuniEngineBridge {
  _FakeTextureBridge(this.handlers);

  final Map<String, DecodedRgbaImage? Function()> handlers;
  final List<String> requestedPaths = [];

  @override
  Future<DecodedRgbaImage?> decodeImage(String vfsRelPath) async {
    requestedPaths.add(vfsRelPath);
    final fn = handlers[vfsRelPath];
    if (fn == null) return null;
    return fn();
  }

  @override
  VfsVersionInfo? get versionInfo => null;

  @override
  bool get isUsingNativeFfi => false;

  @override
  Future<VfsVersionInfo> mount({
    String? mateRoot,
    String? packDir,
    List<String>? extraLayers,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<SongEntry>> queryCatalog({
    String? search,
    String? genre,
    String? versionTag,
    double? minConst,
    double? maxConst,
    bool includeLocked = true,
  }) =>
      throw UnimplementedError();

  @override
  Future<CompiledChart> loadChart(
    int musicId,
    int diffIdx, {
    bool mirror = false,
  }) =>
      throw UnimplementedError();

  @override
  Future<ChuniJudgeSession> createSession(
    CompiledChart chart, {
    Map<String, dynamic>? judgeConfig,
  }) =>
      throw UnimplementedError();

  @override
  Future<String?> transcodeAudioToWav(int cueId, String outWavPath) =>
      throw UnimplementedError();

  @override
  Future<SegatoolsConfig> loadSegatools(String iniPath) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> netRequest(
    SegatoolsConfig profile,
    String action,
    Map<String, dynamic> payload,
  ) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> importOrUpgradePack(
    String srcPath,
    String dstPackDir, {
    String? progressJsonPath,
  }) =>
      throw UnimplementedError();

  @override
  void dispose() {}
}

DecodedRgbaImage _solidRgba2x2(int r, int g, int b, int a) {
  final px = Uint8List(2 * 2 * 4);
  for (int i = 0; i < px.length; i += 4) {
    px[i] = r;
    px[i + 1] = g;
    px[i + 2] = b;
    px[i + 3] = a;
  }
  return DecodedRgbaImage(pixels: px, width: 2, height: 2);
}

CompiledChart _buildFullNoteChart() {
  return CompiledChart(
    musicId: 1001,
    diffIdx: Difficulty.master.diffIdx,
    title: 'TEST HIGHWAY SYMPHONY',
    artist: 'CleanRoom Composer',
    constant: 14.8,
    baseBpm: 160.0,
    durationMs: 120000.0,
    totalComboWeight: 20,
    bpmEvents: const [
      BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 160.0),
    ],
    speedEvents: const [
      SpeedEvent(timeMs: 1000, durationMs: 500, speedMultiplier: 2.0),
      SpeedEvent(timeMs: 2000, durationMs: 400, speedMultiplier: 0.0),
      SpeedEvent(timeMs: 3000, durationMs: 300, speedMultiplier: -0.5),
    ],
    notes: const [
      ChartNote(
        id: 1,
        type: NoteType.tap,
        lane: 0,
        width: 4,
        timeMs: 1200,
      ),
      ChartNote(
        id: 2,
        type: NoteType.exTap,
        lane: 4,
        width: 4,
        timeMs: 1300,
        isEx: true,
      ),
      ChartNote(
        id: 3,
        type: NoteType.flick,
        lane: 8,
        width: 4,
        timeMs: 1400,
        isFlick: true,
      ),
      ChartNote(
        id: 4,
        type: NoteType.hold,
        lane: 12,
        width: 4,
        timeMs: 1100,
        endTimeMs: 1900,
      ),
      ChartNote(
        id: 5,
        type: NoteType.slide,
        lane: 2,
        width: 4,
        timeMs: 1050,
        endTimeMs: 1750,
        slidePoints: [
          SlideControlPoint(timeMs: 1050, lane: 2, width: 4),
          SlideControlPoint(timeMs: 1400, lane: 6, width: 4),
          SlideControlPoint(timeMs: 1750, lane: 10, width: 4),
        ],
      ),
      ChartNote(
        id: 6,
        type: NoteType.slideCurve,
        lane: 10,
        width: 3,
        timeMs: 1150,
        endTimeMs: 1850,
        slidePoints: [
          SlideControlPoint(timeMs: 1150, lane: 10, width: 3, isCurve: true),
          SlideControlPoint(timeMs: 1500, lane: 3, width: 5, isCurve: true),
          SlideControlPoint(timeMs: 1850, lane: 11, width: 3, isCurve: true),
        ],
      ),
      ChartNote(
        id: 7,
        type: NoteType.airUp,
        lane: 0,
        width: 4,
        timeMs: 1250,
        airDirection: AirDirection.up,
      ),
      ChartNote(
        id: 8,
        type: NoteType.airDown,
        lane: 4,
        width: 4,
        timeMs: 1350,
        airDirection: AirDirection.down,
      ),
      ChartNote(
        id: 9,
        type: NoteType.airUpLeft,
        lane: 8,
        width: 4,
        timeMs: 1450,
        airDirection: AirDirection.upLeft,
      ),
      ChartNote(
        id: 10,
        type: NoteType.airUpRight,
        lane: 12,
        width: 4,
        timeMs: 1450,
        airDirection: AirDirection.upRight,
      ),
      ChartNote(
        id: 11,
        type: NoteType.airDownLeft,
        lane: 2,
        width: 4,
        timeMs: 1550,
        airDirection: AirDirection.downLeft,
      ),
      ChartNote(
        id: 12,
        type: NoteType.airDownRight,
        lane: 10,
        width: 4,
        timeMs: 1550,
        airDirection: AirDirection.downRight,
      ),
      ChartNote(
        id: 13,
        type: NoteType.airHold,
        lane: 6,
        width: 4,
        timeMs: 1100,
        endTimeMs: 1800,
      ),
      ChartNote(
        id: 14,
        type: NoteType.airAction,
        lane: 6,
        width: 4,
        timeMs: 1450,
      ),
      ChartNote(
        id: 15,
        type: NoteType.damage,
        lane: 0,
        width: 3,
        timeMs: 1500,
      ),
    ],
  );
}

void main() {
  group('HighwayProjection perspective & Track Cover math', () {
    test('perspective projection is strictly monotonic in depth and lane', () {
      final proj = HighwayProjection(
        viewportSize: const Size(1280, 720),
        noteSpeed: 8.0,
        trackCoverRatio: 0.0,
      );

      // Anchor invariants at z = 0 (judge line) and z = 1 (vanishing edge).
      expect(proj.screenYAtZ(0.0), closeTo(proj.judgeY, 1e-6));
      expect(proj.scaleAtZ(0.0), closeTo(1.0, 1e-6));
      expect(proj.screenYAtZ(1.0), closeTo(proj.vanishingY, 1e-6));
      expect(proj.scaleAtZ(1.0), closeTo(proj.perspectiveRatio, 1e-6));

      // Strict monotonicity across depth z in [0.0 .. 1.0]:
      // Farther depth => higher on screen (smaller Y) and smaller perspective scale.
      double prevY = double.infinity;
      double prevScale = double.infinity;
      double prevWidth = double.infinity;
      for (int i = 0; i <= 50; i++) {
        final z = i / 50.0;
        final y = proj.screenYAtZ(z);
        final s = proj.scaleAtZ(z);
        final leftX = proj.screenXAt(0.0, z);
        final rightX = proj.screenXAt(16.0, z);
        final trackW = rightX - leftX;

        expect(y, lessThan(prevY));
        expect(s, lessThan(prevScale));
        expect(trackW, lessThan(prevWidth));
        prevY = y;
        prevScale = s;
        prevWidth = trackW;

        // Round-trip inverse mapping z -> screenY -> z
        expect(proj.zFromScreenY(y), closeTo(z, 1e-5));
      }

      // Strict monotonicity across all 16 lanes at any depth.
      for (final z in [0.0, 0.25, 0.5, 0.9, 1.0]) {
        double prevX = -double.infinity;
        for (int lane = 0; lane <= 16; lane++) {
          final x = proj.screenXAt(lane.toDouble(), z);
          expect(x, greaterThan(prevX));
          prevX = x;
        }
      }
    });

    test('near-plane clamp prevents perspective singularity or NaN', () {
      final proj = HighwayProjection(
        viewportSize: const Size(1280, 720),
        noteSpeed: 10.0,
      );

      final extremeNear = proj.projectGround(8.0, -5.0);
      expect(extremeNear.x.isFinite, isTrue);
      expect(extremeNear.y.isFinite, isTrue);
      expect(extremeNear.scale, greaterThan(0.0));
      expect(extremeNear.zNorm, closeTo(proj.safeNearClip, 1e-6));
    });

    test('Track Cover ratio strictly tightens maxVisibleZ and clips segments', () {
      final p0 = HighwayProjection(
        viewportSize: const Size(1280, 720),
        trackCoverRatio: 0.0,
      );
      final p30 = HighwayProjection(
        viewportSize: const Size(1280, 720),
        trackCoverRatio: 0.30,
      );
      final p65 = HighwayProjection(
        viewportSize: const Size(1280, 720),
        trackCoverRatio: 0.65,
      );

      expect(p0.maxVisibleZ, closeTo(1.0, 1e-6));
      expect(p30.maxVisibleZ, lessThan(p0.maxVisibleZ));
      expect(p65.maxVisibleZ, lessThan(p30.maxVisibleZ));
      expect(p65.maxVisibleZ, greaterThan(0.0));

      // Verify exact alignment between coverBottomY and screenYAtZ(maxVisibleZ).
      expect(p30.screenYAtZ(p30.maxVisibleZ), closeTo(p30.coverBottomY, 1e-4));
      expect(p65.screenYAtZ(p65.maxVisibleZ), closeTo(p65.coverBottomY, 1e-4));

      // Point occluded by cover is hidden.
      expect(p65.isZVisible(p65.maxVisibleZ + 0.01), isFalse);
      expect(p65.isZVisible(p65.maxVisibleZ - 0.01), isTrue);

      // Segment crossing the Track Cover boundary gets cleanly clipped.
      final clipped = p65.clipSegment(
        z0: 0.05,
        lane0: 2.0,
        width0: 4.0,
        z1: 0.95,
        lane1: 10.0,
        width1: 4.0,
      );
      expect(clipped, isNotNull);
      expect(clipped!.z0, closeTo(0.05, 1e-6));
      expect(clipped.z1, closeTo(p65.maxVisibleZ, 1e-6));
      expect(clipped.lane1, greaterThan(2.0));
      expect(clipped.lane1, lessThan(10.0));
    });

    test('noteSpeed clamps to [1.0, 16.0] and scales visibleDurationMs inversely', () {
      final slow = HighwayProjection(
        viewportSize: const Size(1280, 720),
        noteSpeed: 0.2, // clamps to 1.0
      );
      final mid = HighwayProjection(
        viewportSize: const Size(1280, 720),
        noteSpeed: 8.0,
      );
      final fast = HighwayProjection(
        viewportSize: const Size(1280, 720),
        noteSpeed: 25.0, // clamps to 16.0
      );

      expect(slow.noteSpeed, 1.0);
      expect(fast.noteSpeed, 16.0);
      expect(slow.visibleDurationMs, greaterThan(mid.visibleDurationMs));
      expect(mid.visibleDurationMs, greaterThan(fast.visibleDurationMs));
      expect(
        slow.visibleDurationMs / fast.visibleDurationMs,
        closeTo(16.0, 1e-6),
      );
    });
  });

  group('SoflanTimeline visual-distance integration', () {
    test('integrates acceleration, slowdown, freeze (0x), and reverse (<0x)', () {
      final timeline = SoflanTimeline.fromEvents(const [
        SpeedEvent(timeMs: 1000, durationMs: 500, speedMultiplier: 2.0),
        SpeedEvent(timeMs: 2000, durationMs: 400, speedMultiplier: 0.0),
        SpeedEvent(timeMs: 3000, durationMs: 300, speedMultiplier: -1.0),
      ]);

      // [0, 1000): 1.0x => visualPos(1000) = 1000
      expect(timeline.visualPositionMs(1000), closeTo(1000.0, 1e-6));

      // [1000, 1500): 2.0x => +1000 => visualPos(1500) = 2000
      expect(timeline.visualPositionMs(1500), closeTo(2000.0, 1e-6));

      // [1500, 2000): back to 1.0x => +500 => visualPos(2000) = 2500
      expect(timeline.visualPositionMs(2000), closeTo(2500.0, 1e-6));

      // [2000, 2400): 0.0x freeze => stays constant at 2500
      expect(timeline.visualPositionMs(2200), closeTo(2500.0, 1e-6));
      expect(timeline.visualPositionMs(2400), closeTo(2500.0, 1e-6));

      // [2400, 3000): 1.0x => +600 => visualPos(3000) = 3100
      expect(timeline.visualPositionMs(3000), closeTo(3100.0, 1e-6));

      // [3000, 3300): -1.0x reverse => -300 => visualPos(3300) = 2800
      expect(timeline.visualPositionMs(3300), closeTo(2800.0, 1e-6));
      expect(
        timeline.relativeVisualMs(3200, 3000),
        closeTo(-200.0, 1e-6),
      );

      // [3300, ...): 1.0x => visualPos(3500) = 3000
      expect(timeline.visualPositionMs(3500), closeTo(3000.0, 1e-6));
    });

    test('supports persistent speed events (durationMs == 0) and separate hiSpeedGroups', () {
      final timeline = SoflanTimeline.fromEvents(const [
        SpeedEvent(timeMs: 500, durationMs: 0, speedMultiplier: 0.5, hiSpeedGroup: 0),
        SpeedEvent(timeMs: 500, durationMs: 0, speedMultiplier: 3.0, hiSpeedGroup: 1),
      ]);

      expect(timeline.visualPositionMs(1500, hiSpeedGroup: 0), closeTo(1000.0, 1e-6));
      expect(timeline.visualPositionMs(1500, hiSpeedGroup: 1), closeTo(3500.0, 1e-6));
    });

    test('clipSegment handles reversed depth segments (z0 > z1) without tearing', () {
      final proj = HighwayProjection(
        viewportSize: const Size(1280, 720),
        trackCoverRatio: 0.25,
      );
      final clipped = proj.clipSegment(
        z0: 1.2,
        lane0: 4.0,
        width0: 4.0,
        z1: -0.5,
        lane1: 12.0,
        width1: 4.0,
      );
      expect(clipped, isNotNull);
      expect(clipped!.z0, closeTo(proj.maxVisibleZ, 1e-6));
      expect(clipped.z1, closeTo(proj.safeNearClip, 1e-6));
    });
  });

  group('ZeroGcQuadBatch & Highway3DPainter rendering', () {
    test('ZeroGcQuadBatch records and flushes cleanly without overflow', () {
      final batch = ZeroGcQuadBatch(maxQuads: 4);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint();

      for (int i = 0; i < 6; i++) {
        batch.addQuad(0, 0, 10, 0, 10, 10, 0, 10, 0xFFFF0000);
      }
      expect(batch.quadCount, 4); // capped safely at maxQuads
      batch.flush(canvas, paint);
      expect(batch.quadCount, 0);
      recorder.endRecording().dispose();
    });

    test('Highway3DPainter renders all note types & FX on Canvas fallback without throwing', () {
      final chart = _buildFullNoteChart();
      final snapshot = SessionSnapshot(
        nowMs: 1200,
        score: 998500,
        maxPossibleScore: 1009450,
        combo: 128,
        maxCombo: 128,
        justiceCritical: 120,
        justice: 6,
        attack: 2,
        miss: 0,
        fastCount: 3,
        lateCount: 5,
        gaugeRatio: 0.78,
        isFullCombo: true,
        isAllJustice: false,
        recentEvents: const [
          JudgeEvent(
            noteId: 1,
            kind: JudgeKind.justiceCritical,
            deltaMs: -19.5,
            lane: 4,
            width: 4,
            isAir: false,
            timeMs: 1150,
          ),
        ],
        activeNoteIds: const {4, 5, 13},
        completedNoteIds: const {},
      );
      final inputState = InputFrameState(
        sliderMask32: 0x000F0033,
        airMask6: 0x15,
        airMotion: 1,
        cellIntensities: List<int>.filled(32, 180),
        activePointerCount: 4,
      );
      const settings = GameplaySettings(
        noteSpeed: 8.5,
        trackCoverRatio: 0.25,
        showFastLate: true,
        showDecimalConstant: true,
        showSssPlusPace: true,
        autoPlay: true,
      );

      final host = HighwayShaderHost(forceCanvasFallback: true);
      final painter = Highway3DPainter(
        chart: chart,
        snapshot: snapshot,
        inputState: inputState,
        settings: settings,
        currentTimeMs: 1200,
        shaderHost: host,
      );

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      expect(
        () => painter.paint(canvas, const Size(1280, 720)),
        returnsNormally,
      );
      recorder.endRecording().dispose();
      host.dispose();
    });

    test('Hold, Curved Slide, and AirHold remain visible after head-hit (clamped to z=0), dim on early release, and never cull early', () {
      const chart = CompiledChart(
        musicId: 3003,
        diffIdx: 3,
        title: 'LONG NOTE VISIBILITY REGRESSION',
        artist: 'Tester',
        constant: 14.5,
        baseBpm: 150.0,
        durationMs: 10000.0,
        totalComboWeight: 15,
        bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 150.0)],
        speedEvents: [],
        notes: [
          ChartNote(
            id: 40,
            type: NoteType.hold,
            lane: 1,
            width: 4,
            timeMs: 1000,
            endTimeMs: 2000,
          ),
          ChartNote(
            id: 41,
            type: NoteType.slideCurve,
            lane: 2,
            width: 4,
            timeMs: 1000,
            endTimeMs: 2000,
            slidePoints: [
              SlideControlPoint(timeMs: 1000, lane: 2, width: 4, isCurve: true),
              SlideControlPoint(timeMs: 1500, lane: 10, width: 4, isCurve: true),
              SlideControlPoint(timeMs: 2000, lane: 4, width: 4, isCurve: true),
            ],
          ),
          ChartNote(
            id: 42,
            type: NoteType.airHold,
            lane: 6,
            width: 4,
            timeMs: 1000,
            endTimeMs: 2000,
            airDirection: AirDirection.up,
          ),
          ChartNote(
            id: 43,
            type: NoteType.airUp,
            lane: 8,
            width: 4,
            timeMs: 1470,
            airDirection: AirDirection.up,
          ),
        ],
      );

      final host = HighwayShaderHost(forceCanvasFallback: true);
      final scratch = HighwayRenderScratch();
      const settings = GameplaySettings(noteSpeed: 7.5);

      void paintAt({
        required double nowMs,
        required Set<int> activeIds,
        required Set<int> completedIds,
      }) {
        final painter = Highway3DPainter(
          chart: chart,
          snapshot: SessionSnapshot(
            nowMs: nowMs,
            score: 500000,
            maxPossibleScore: 1010000,
            combo: 20,
            maxCombo: 20,
            justiceCritical: 20,
            justice: 0,
            attack: 0,
            miss: 0,
            fastCount: 0,
            lateCount: 0,
            gaugeRatio: 0.5,
            isFullCombo: true,
            isAllJustice: true,
            recentEvents: const [],
            activeNoteIds: activeIds,
            completedNoteIds: completedIds,
          ),
          inputState: InputFrameState.empty,
          settings: settings,
          currentTimeMs: nowMs,
          shaderHost: host,
          scratch: scratch,
        );
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        painter.paint(canvas, const Size(1280, 720));
        recorder.endRecording().dispose();
      }

      // 1. Mid-sustain (1500ms) while actively held — EVEN IF completedNoteIds erroneously
      //    contains the note IDs (defense-in-depth!), ALL 3 ribbons MUST render & clamp at z = 0.0!
      paintAt(
        nowMs: 1500.0,
        activeIds: const {40, 41, 42},
        completedIds: const {40, 41, 42},
      );
      expect(scratch.lastRenderedRibbonNoteIds, containsAll(const [40, 41, 42]));
      expect(scratch.lastActiveRibbonNoteIds, containsAll(const [40, 41, 42]));
      expect(scratch.lastDimmedRibbonNoteIds, isEmpty);
      expect(scratch.lastRibbonLeadingEdge[40]!.zNorm, closeTo(0.0, 1e-4));
      expect(scratch.lastRibbonLeadingEdge[41]!.zNorm, closeTo(0.0, 1e-4));
      // Curved Slide #41 leading edge at 1500ms must track the curve (lane ~10, NOT start lane 2!)
      expect(scratch.lastRibbonLeadingEdge[41]!.lane, closeTo(10.0, 0.25));
      expect(scratch.lastRibbonLeadingEdge[42]!.zNorm, closeTo(0.0, 1e-4));

      // 2. Released early at 1500ms (removed from activeNoteIds): ALL 3 ribbons MUST stay visible
      //    in dimmed translucent state (NEVER vanishing abruptly mid-track!)
      paintAt(
        nowMs: 1500.0,
        activeIds: const {},
        completedIds: const {},
      );
      expect(scratch.lastRenderedRibbonNoteIds, containsAll(const [40, 41, 42]));
      expect(scratch.lastDimmedRibbonNoteIds, containsAll(const [40, 41, 42]));
      expect(scratch.lastActiveRibbonNoteIds, isEmpty);

      // 3. Past endTimeMs (2050ms) and completed: ALL 3 ribbons are cleanly culled!
      paintAt(
        nowMs: 2050.0,
        activeIds: const {},
        completedIds: const {40, 41, 42},
      );
      expect(scratch.lastRenderedRibbonNoteIds, isEmpty);

      host.dispose();
    });
  });

  group('GameplayStageView widget & HUD tests', () {
    testWidgets('renders 3D stage + full arcade HUD with SSS+ delta, constant, combo, AutoPlay & practice callbacks', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      double? updatedRate;
      bool loopASet = false;
      bool paused = false;

      final chart = _buildFullNoteChart();
      const snapshot = SessionSnapshot(
        nowMs: 1250,
        score: 1008250,
        maxPossibleScore: 1009650, // SSS+ pace delta = +650
        combo: 256,
        maxCombo: 256,
        justiceCritical: 250,
        justice: 6,
        attack: 0,
        miss: 0,
        fastCount: 4,
        lateCount: 2,
        gaugeRatio: 0.88,
        isFullCombo: true,
        isAllJustice: true,
        recentEvents: [
          JudgeEvent(
            noteId: 2,
            kind: JudgeKind.justiceCritical,
            deltaMs: 21.0,
            lane: 4,
            width: 4,
            isAir: false,
            timeMs: 1210,
          ),
        ],
        activeNoteIds: {4, 13},
        completedNoteIds: {},
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildChuniTheme(),
          home: Scaffold(
            body: GameplayStageView(
              chart: chart,
              snapshot: snapshot,
              inputState: InputFrameState.empty,
              settings: const GameplaySettings(
                noteSpeed: 9.0,
                trackCoverRatio: 0.2,
                showDecimalConstant: true,
                showSssPlusPace: true,
                showFastLate: true,
                autoPlay: true,
                abLoopEnabled: true,
                playbackRate: 0.75,
              ),
              currentTimeMs: 1250,
              forceCanvasFallback: true,
              showBuiltInPracticeBar: true,
              onPausePressed: () => paused = true,
              onPlaybackRateChanged: (r) => updatedRate = r,
              onSetLoopA: () => loopASet = true,
            ),
          ),
        ),
      );

      expect(find.text('TEST HIGHWAY SYMPHONY'), findsOneWidget);
      expect(find.text('MAS 14.8'), findsOneWidget);
      expect(find.bySemanticsLabel('1,008,250'), findsOneWidget);
      expect(find.text('SSS+ +650'), findsOneWidget);
      expect(find.text('256'), findsOneWidget);
      expect(find.text('ALL JUSTICE COMBO'), findsOneWidget);
      expect(find.text('F:4'), findsOneWidget);
      expect(find.text('L:2'), findsOneWidget);
      expect(find.text('AUTO'), findsOneWidget);
      expect(find.text('0.75x'), findsOneWidget);

      // Zero Material chrome inside GameplayStageView
      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(Card), findsNothing);
      expect(find.byType(ListTile), findsNothing);
      expect(find.byType(Chip), findsNothing);
      expect(find.byType(ElevatedButton), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      expect(find.byType(Icon), findsNothing);

      await tester.tap(find.text('0.75x'));
      await tester.pump();
      expect(updatedRate, closeTo(1.0, 1e-6));

      await tester.tap(find.text('SET A'));
      await tester.pump();
      expect(loopASet, isTrue);

      await tester.tap(find.byKey(const Key('stage_btn_pause')));
      await tester.pump();
      expect(paused, isTrue);
    });

    testWidgets('displays negative SSS+ pace delta cleanly (e.g. -350)', (tester) async {
      tester.view.physicalSize = const Size(1024, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildChuniTheme(),
          home: Scaffold(
            body: GameplayStageView(
              chart: _buildFullNoteChart(),
              snapshot: const SessionSnapshot(
                nowMs: 500,
                score: 985000,
                maxPossibleScore: 1008650, // -350 relative to 1,009,000
                combo: 12,
                maxCombo: 12,
                justiceCritical: 10,
                justice: 1,
                attack: 1,
                miss: 0,
                fastCount: 1,
                lateCount: 1,
                gaugeRatio: 0.45,
                isFullCombo: true,
                isAllJustice: false,
                recentEvents: [],
                activeNoteIds: {},
                completedNoteIds: {},
              ),
              inputState: InputFrameState.empty,
              settings: const GameplaySettings(),
              currentTimeMs: 500,
              forceCanvasFallback: true,
            ),
          ),
        ),
      );

      expect(find.bySemanticsLabel('0,985,000'), findsOneWidget);
      expect(find.text('SSS+ -350'), findsOneWidget);
    });

    testWidgets('renders cleanly across compact phone (640x360) and desktop (1920x1080) with overlay slots', (tester) async {
      for (final size in const [Size(640, 360), Size(1920, 1080)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildChuniTheme(),
            home: Scaffold(
              body: GameplayStageView(
                chart: _buildFullNoteChart(),
                snapshot: SessionSnapshot.empty,
                inputState: InputFrameState.empty,
                settings: const GameplaySettings(
                  autoPlay: true,
                  showFastLate: true,
                  showSssPlusPace: true,
                  showDecimalConstant: true,
                ),
                currentTimeMs: 1200,
                forceCanvasFallback: true,
                practiceOverlay: const Text('CUSTOM PRACTICE'),
                airOverlay: const SizedBox.shrink(),
                sliderOverlay: const SizedBox(height: 60, child: Text('SLIDER SLOT')),
              ),
            ),
          ),
        );

        expect(find.text('CUSTOM PRACTICE'), findsOneWidget);
        expect(find.text('SLIDER SLOT'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    test('HighwayProjection.projectAir elevates strictly above ground and scales monotonically', () {
      final proj = HighwayProjection(viewportSize: const Size(1280, 720));
      final g0 = proj.projectGround(8.0, 0.0);
      final a0 = proj.projectAir(8.0, 0.0, heightUnits: 1.0);
      final g5 = proj.projectGround(8.0, 0.5);
      final a5 = proj.projectAir(8.0, 0.5, heightUnits: 1.0);
      final g1 = proj.projectGround(8.0, 1.0);
      final a1 = proj.projectAir(8.0, 1.0, heightUnits: 1.0);

      expect(a0.y, lessThan(g0.y));
      expect(a5.y, lessThan(g5.y));
      expect(a1.y, lessThan(g1.y));
      expect(g0.y - a0.y, greaterThan(g5.y - a5.y));
      expect(g5.y - a5.y, greaterThan(g1.y - a1.y));
    });

    test('HighwayShaderHost degrades cleanly to Canvas fallback on failure', () async {
      HighwayShaderHost.resetCacheForTest();
      final host = HighwayShaderHost();
      await host.ensureLoaded();
      host.markRuntimeFailure();
      expect(host.isFallback, isTrue);
      expect(host.shader, isNull);
      host.dispose();
    });

    test('NoteTextureAtlas loads available DDS textures and gracefully falls back on missing/errors', () async {
      final bridge = _FakeTextureBridge({
        NoteTextureAtlas.fieldJointPath: () => _solidRgba2x2(0, 229, 255, 255),
        NoteTextureAtlas.holdJointPath: () => _solidRgba2x2(255, 159, 28, 255),
        NoteTextureAtlas.slideJointPath: () => throw StateError('corrupt dds'),
        NoteTextureAtlas.slideLinePath: () => _solidRgba2x2(0, 180, 216, 255),
        NoteTextureAtlas.airHoldSlideJointPath: () => null,
        NoteTextureAtlas.airTrainPath: () => _solidRgba2x2(57, 255, 20, 255),
        NoteTextureAtlas.defaultStageBackgroundPath: () =>
            _solidRgba2x2(16, 24, 56, 255),
      });

      final atlas = NoteTextureAtlas();
      await atlas.loadFromBridge(bridge);

      expect(atlas.hasAttemptedLoad, isTrue);
      expect(atlas.hasAnyTexture, isTrue);
      expect(atlas.loadedCount, 5);
      expect(atlas.fieldJoint, isNotNull);
      expect(atlas.holdJoint, isNotNull);
      expect(atlas.slideJoint, isNull); // threw -> gracefully null
      expect(atlas.slideLine, isNotNull);
      expect(atlas.airHoldSlideJoint, isNull); // missing -> gracefully null
      expect(atlas.airTrain, isNotNull);
      expect(atlas.stageBackground, isNotNull);

      // Paint Highway3DPainter with loaded atlas without throwing
      final host = HighwayShaderHost(forceCanvasFallback: true);
      final painter = Highway3DPainter(
        chart: _buildFullNoteChart(),
        snapshot: SessionSnapshot.empty,
        inputState: InputFrameState.empty,
        settings: const GameplaySettings(trackCoverRatio: 0.2),
        currentTimeMs: 1200,
        shaderHost: host,
        textureAtlas: atlas,
      );
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      expect(
        () => painter.paint(canvas, const Size(1280, 720)),
        returnsNormally,
      );
      recorder.endRecording().dispose();
      host.dispose();
      atlas.dispose();
      expect(atlas.loadedCount, 0);
    });
  });

  group('specs/highway_3d_sync.md quantitative acceptance invariants', () {
    test('Invariant 1: Zero-seam Touch Slider alignment at Y=0, Z=zBot', () {
      final proj = HighwayProjection(viewportSize: const Size(1280, 720));
      for (int k = 0; k <= 16; k++) {
        final worldX = HighwayProjection.laneToWorldX(k.toDouble());
        final p = proj.projectWorld3D(worldX, 0.0, HighwayProjection.zBot);
        expect(p.u, closeTo(k / 16.0, 1e-5));
        expect(p.v, closeTo(1.0, 1e-5));
      }
    });

    test('Invariant 2 & 4: Track Cover 3D world depth Z_cover(0.65) and anti-decapitation', () {
      final p0 = HighwayProjection(
        viewportSize: const Size(1280, 720),
        trackCoverRatio: 0.0,
      );
      final p35 = HighwayProjection(
        viewportSize: const Size(1280, 720),
        trackCoverRatio: 0.35,
      );
      final p65 = HighwayProjection(
        viewportSize: const Size(1280, 720),
        trackCoverRatio: 0.65,
      );

      expect(p0.zCover, closeTo(12.0, 1e-3));
      expect(p35.zCover, closeTo(2.6685, 0.02));
      expect(p65.zCover, closeTo(0.9268, 0.02));

      // Visible AIR arrow at Z=0.20 < Z_cover(0.65) stays visible & tip rises cleanly above coverBottomY
      expect(p65.isWorldZVisible(0.20), isTrue);
      expect(p65.isWorldZVisible(1.20), isFalse);
      final airTip = p65.projectWorld3D(0.0, 0.50, 0.20);
      expect(airTip.y.isFinite, isTrue);
      expect(airTip.y, lessThan(p65.coverBottomY));
    });

    test('Invariant 3: 3D camera-space near-plane Sutherland-Hodgman clip enforces z_c >= 0.35', () {
      final a = HighwayProjection.worldToCamera(-0.5, 0.0, -5.0);
      final b = HighwayProjection.worldToCamera(0.5, 0.0, 5.0);
      final clipped = HighwayProjection.clipCameraSegment(
        xc0: a.$1,
        yc0: a.$2,
        zc0: a.$3,
        xc1: b.$1,
        yc1: b.$2,
        zc1: b.$3,
      );
      expect(clipped, isNotNull);
      expect(clipped!.zc0, greaterThanOrEqualTo(HighwayProjection.zNearCamera - 1e-9));
      expect(clipped.zc1, greaterThanOrEqualTo(HighwayProjection.zNearCamera - 1e-9));
    });

    test('Invariant 5: Reverse Soflan suffix-min culler never drops folded-back notes', () {
      const chart = CompiledChart(
        musicId: 2002,
        diffIdx: 3,
        title: 'SOFLAN REVERSE TEST',
        artist: 'Tester',
        constant: 15.0,
        durationMs: 10000,
        totalComboWeight: 2,
        bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 120)],
        speedEvents: [
          // Strong acceleration pushes t1=2000 far ahead, then strong reverse pulls t2=2400 back!
          SpeedEvent(timeMs: 1000, durationMs: 1000, speedMultiplier: 5.0),
          SpeedEvent(timeMs: 2000, durationMs: 400, speedMultiplier: -12.0),
        ],
        notes: [
          ChartNote(id: 1, type: NoteType.tap, lane: 2, width: 4, timeMs: 2000),
          ChartNote(id: 2, type: NoteType.tap, lane: 8, width: 4, timeMs: 2400),
        ],
      );

      final index = SoflanChartIndex.build(chart);
      // At currentTimeMs = 1000 (phi = 1000):
      // t1 = 2000 => phi = 6000 (delta = +5000, far outside [0, 600])
      // t2 = 2400 => phi = 6000 - 4800 = 1200 (delta = +200, INSIDE [0, 600]!)
      final visible = index.queryVisibleIndices(
        currentTimeMs: 1000.0,
        minRelativeVisualMs: -20.0,
        maxRelativeVisualMs: 600.0,
      );
      expect(visible, contains(1)); // note index 1 (id=2, t=2400) MUST NOT be culled!
      expect(visible, isNot(contains(0)));
    });

    test('Invariant 2 (Ramp): Linear ramp SpeedEvent quadratic integral & judge identity', () {
      final rampTimeline = SoflanTimeline.fromEvents(
        const [
          SpeedEvent(timeMs: 1000, durationMs: 1000, speedMultiplier: 3.0),
        ],
        rampDurationEvents: true,
      );
      // [0, 1000]: 1.0x => 1000
      // [1000, 2000]: linear ramp 1.0 -> 3.0 => avg 2.0 * 1000 = +2000 => 3000
      expect(rampTimeline.visualPositionMs(2000), closeTo(3000.0, 1e-6));
      expect(rampTimeline.relativeVisualMs(1750, 1750), closeTo(0.0, 1e-9));
    });

    test('Invariant 7: 16-bit 2-pass LSB Radix Sort orders by layer & depth stably', () {
      final batch = ZeroGcQuadBatch(maxQuads: 16);
      final kAirNear = ZeroGcQuadBatch.packSortKey(layerId: 4, worldZ: 1.0);
      final kGroundFar = ZeroGcQuadBatch.packSortKey(layerId: 2, worldZ: 8.0);
      final kGroundNear = ZeroGcQuadBatch.packSortKey(layerId: 2, worldZ: 0.5);
      final kRibbon = ZeroGcQuadBatch.packSortKey(layerId: 0, worldZ: 4.0);

      // Add in scrambled order, including two equal-key quads (indices 0 & 4)
      batch.addQuad(0, 0, 1, 0, 1, 1, 0, 1, 0xFF111111, sortKey16: kAirNear); // q0
      batch.addQuad(0, 0, 1, 0, 1, 1, 0, 1, 0xFF222222, sortKey16: kGroundNear); // q1
      batch.addQuad(0, 0, 1, 0, 1, 1, 0, 1, 0xFF333333, sortKey16: kRibbon); // q2
      batch.addQuad(0, 0, 1, 0, 1, 1, 0, 1, 0xFF444444, sortKey16: kGroundFar); // q3
      batch.addQuad(0, 0, 1, 0, 1, 1, 0, 1, 0xFF555555, sortKey16: kAirNear); // q4 (same key as q0!)

      final sorted = batch.sortIndicesInPlace();
      final order = [for (int i = 0; i < sorted.length; i++) sorted[i] & 0xFFFF];
      // Expected: q2 (layer 0) -> q3 (layer 2 far) -> q1 (layer 2 near) -> q0 (layer 4 first) -> q4 (layer 4 second)
      expect(order, equals([2, 3, 1, 0, 4]));
    });

    test('Canonical sliderMask32 (k = 2*lane + row) maps cleanly to 16-lane bitmask', () {
      // Lane 0 row 0 -> bit 0; Lane 3 row 1 -> bit 7; Lane 15 row 0 -> bit 30
      const mask32 = (1 << 0) | (1 << 7) | (1 << 30);
      final lane16 = HighwayProjection.laneMask16FromSlider32(mask32);
      expect(lane16, equals((1 << 0) | (1 << 3) | (1 << 15)));
    });
  });

  group('Authentic CHUNITHM X-VERSE SVO/DDS/AFB stage & showcase mode', () {
    test('AuthenticStageSpriteSpecs enforces SVO index traps & non-POT horizontal ink crops', () {
      // Index traps from specs/authentic_stage_fx.md Section 1.3
      expect(AuthenticStageSpriteSpecs.svoBodyDdsIndex('extap', 4), 0);
      expect(AuthenticStageSpriteSpecs.svoBodyDdsIndex('extap', 5), 1);
      expect(AuthenticStageSpriteSpecs.svoBodyDdsIndex('extap', 6), 1);
      expect(AuthenticStageSpriteSpecs.svoEffectDdsIndex('extap', 5), 0);
      expect(AuthenticStageSpriteSpecs.svoBodyDdsIndex('dmg', 4), 0);
      expect(AuthenticStageSpriteSpecs.svoBodyDdsIndex('dmg', 5), 2);
      expect(AuthenticStageSpriteSpecs.svoBodyDdsIndex('dmg', 6), 2);

      // Non-POT horizontal ink crop rects flush left/right lane caps
      final tap3 = AuthenticStageSpriteSpecs.svoActiveCropRect('tap', 3, 256, 128);
      expect(tap3.left, closeTo(34.0, 1e-6));
      expect(tap3.right, closeTo(222.0, 1e-6));
      expect(tap3.top, closeTo(2.0, 1e-6));
      expect(tap3.bottom, closeTo(121.0, 1e-6));

      final tap5 = AuthenticStageSpriteSpecs.svoActiveCropRect('tap', 5, 512, 128);
      expect(tap5.left, closeTo(66.0, 1e-6));
      expect(tap5.right, closeTo(446.0, 1e-6));

      final dmg5 = AuthenticStageSpriteSpecs.svoActiveCropRect('dmg', 5, 512, 128);
      expect(dmg5.left, closeTo(64.0, 1e-6));
      expect(dmg5.right, closeTo(448.0, 1e-6));

      // Judge atlas UV lookup (chu_ef_textset.dds 512x512)
      expect(
        AuthenticStageSpriteSpecs.judgeRectFor(
          JudgeKind.justiceCritical,
          showFastLate: false,
          isFast: false,
          isLate: false,
        ),
        AuthenticStageSpriteSpecs.judgeJCritGold,
      );
      expect(
        AuthenticStageSpriteSpecs.judgeRectFor(
          JudgeKind.justiceCritical,
          showFastLate: true,
          isFast: true,
          isLate: false,
        ),
        AuthenticStageSpriteSpecs.judgeJCritFast,
      );
      expect(
        AuthenticStageSpriteSpecs.judgeRectFor(
          JudgeKind.justice,
          showFastLate: true,
          isFast: false,
          isLate: true,
        ),
        AuthenticStageSpriteSpecs.judgeJusticeLate,
      );
      expect(AuthenticStageSpriteSpecs.comboDigitTightRects.length, 10);
      expect(AuthenticStageSpriteSpecs.scoreDigitTightRects.length, 10);
    });

    test('NoteTextureAtlas decodes live SVO/DDS/AFB/Stage/Frame textures & paints authentic 3D stage', () async {
      final hasMateData = Directory('E:/Game/mate/data/svo').existsSync();
      if (!hasMateData) return;

      final arcadeAtlas = ArcadeTextureAtlas(
        mateRoot: 'E:/Game/mate',
        autoDetectDefaultDirs: false,
      );
      final noteAtlas = NoteTextureAtlas();
      await noteAtlas.loadAuthenticArcadeAssets(
        arcadeAtlas: arcadeAtlas,
        includeHighResReactionFlipbooks: false,
      );

      expect(noteAtlas.hasAuthenticNotes, isTrue);
      expect(noteAtlas.stageBackground, isNotNull);
      expect(noteAtlas.stageDeckFloor, isNotNull);
      expect(noteAtlas.stageSideRail, isNotNull);
      expect(noteAtlas.decorativeFrame, isNotNull);
      expect(noteAtlas.playingHudSheet, isNotNull);
      expect(noteAtlas.goalLine, isNotNull);
      expect(noteAtlas.comboDigits, isNotNull);
      expect(noteAtlas.comboLabel, isNotNull);
      expect(noteAtlas.scoreDigits, isNotNull);
      expect(noteAtlas.scoreComma, isNotNull);
      expect(noteAtlas.judgeTextAtlas, isNotNull);
      expect(noteAtlas.judgeJCritHeaven, isNotNull);
      expect(noteAtlas.tapKeyBeam, isNotNull);
      expect(noteAtlas.tapBombYellow, isNotNull);
      expect(noteAtlas.slideKeepLightning, isNotNull);
      expect(noteAtlas.resolveNoteTexture('tap', 4), isNotNull);
      expect(noteAtlas.resolveNoteTexture('extap', 5), isNotNull);
      expect(noteAtlas.resolveNoteTexture('dmg', 5), isNotNull);
      expect(noteAtlas.resolveNoteTexture('airup', 4)?.additiveImage, isNotNull);

      final painter = Highway3DPainter(
        chart: _buildFullNoteChart(),
        snapshot: const SessionSnapshot(
          nowMs: 1250,
          score: 1008420,
          maxPossibleScore: 1009680,
          combo: 342,
          maxCombo: 342,
          justiceCritical: 334,
          justice: 8,
          attack: 0,
          miss: 0,
          fastCount: 3,
          lateCount: 5,
          gaugeRatio: 0.88,
          isFullCombo: true,
          isAllJustice: true,
          recentEvents: [
            JudgeEvent(
              noteId: 2,
              kind: JudgeKind.justiceCritical,
              deltaMs: 4.0,
              lane: 4,
              width: 4,
              isAir: false,
              timeMs: 1210,
            ),
            JudgeEvent(
              noteId: 7,
              kind: JudgeKind.justiceCritical,
              deltaMs: -2.0,
              lane: 8,
              width: 4,
              isAir: true,
              timeMs: 1220,
            ),
          ],
          activeNoteIds: {4, 5, 13},
          completedNoteIds: {},
        ),
        inputState: InputFrameState(
          sliderMask32: 0x00FF00F0,
          airMask6: 0x1C,
          airMotion: 1,
          cellIntensities: List<int>.filled(32, 200),
          activePointerCount: 2,
        ),
        settings: const GameplaySettings(
          noteSpeed: 8.5,
          trackCoverRatio: 0.15,
          autoPlay: true,
        ),
        currentTimeMs: 1250,
        wallTimeSec: 12.4,
        textureAtlas: noteAtlas,
      );

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      expect(
        () => painter.paint(canvas, const Size(1920, 1080)),
        returnsNormally,
      );
      recorder.endRecording().dispose();
      noteAtlas.dispose();
      arcadeAtlas.dispose();
    });

    testWidgets('GameplayScreen showcaseMidSongMode renders mid-song deterministic FX with zero Material widgets', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final controller = ChuniAppController(
        storage: LocalStorageService(inMemoryOnly: true),
        bridge: DartFallbackEngine(),
        autoDetectMateFiles: false,
        enableHardwareAudio: false,
      );
      addTearDown(controller.dispose);
      await tester.runAsync(() => controller.initialize());

      final song = controller.firstPlayableSong!;

      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(size: Size(1920, 1080)),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: GameplayScreen(
                controller: controller,
                song: song,
                diffIdx: 3,
                forceCanvasFallback: true,
                showcaseMidSongMode: true,
              ),
            ),
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
        await tester.pump();

        expect(find.byType(GameplayStageView), findsOneWidget);
        expect(find.bySemanticsLabel('1,008,420'), findsOneWidget);
        expect(find.text('342'), findsOneWidget);
        expect(find.textContaining('LV '), findsOneWidget);
        expect(find.byType(AppBar), findsNothing);
        expect(find.byType(Card), findsNothing);
        expect(find.byType(ElevatedButton), findsNothing);
        expect(find.byType(FilledButton), findsNothing);
        expect(find.byType(Icon), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });
  });

  group('1:1 Slider & Upper Highway Alignment + Non-DUMMY Stage Guard', () {
    test('default GameplaySettings aligns HighwayProjection.laneLeftX(i) 1:1 pixel-exact with GroundSliderWidget lanes 0..16', () {
      const defaults = GameplaySettings();
      expect(defaults.sliderHeightRatio, closeTo(0.28, 1e-6));
      expect(defaults.sliderWidthRatio, closeTo(1.0, 1e-6));
      expect(defaults.highwayWidthRatio, closeTo(1.0, 1e-6));
      expect(defaults.highwayHeightRatio, closeTo(1.0, 1e-6));

      for (final size in const <Size>[Size(1920, 1080), Size(1280, 720), Size(800, 480)]) {
        final proj = HighwayProjection.fromSettings(
          viewportSize: size,
          settings: defaults,
        );
        final sliderTrack = GroundSliderWidget.computeActiveTrackRect(
          size,
          sliderHeightRatio: defaults.sliderHeightRatio,
          sliderWidthRatio: defaults.sliderWidthRatio,
        );

        // Judge line sits flush right above GroundSliderWidget's top bezel edge!
        expect(proj.judgeY, lessThan(sliderTrack.top));
        expect(sliderTrack.top - proj.judgeY, inInclusiveRange(4.0, 8.0));

        // Authentic 3D perspective ratio (~0.356 top/bottom width).
        expect(proj.perspectiveRatio, inInclusiveRange(0.32, 0.38));

        // Every single lane boundary 0..16 matches GroundSliderWidget to < 1e-6 px!
        for (int i = 0; i <= 16; i++) {
          final hwX = proj.laneLeftX(i);
          final sliderX = GroundSliderWidget.laneDividerX(
            size,
            i,
            sliderHeightRatio: defaults.sliderHeightRatio,
            sliderWidthRatio: defaults.sliderWidthRatio,
          );
          expect(
            hwX,
            closeTo(sliderX, 1e-6),
            reason: 'Lane divider $i must align 1:1 at ${size.width}x${size.height}',
          );
        }
      }
    });

    test('dynamic sliderHeightRatio, sliderWidthRatio, highwayWidthRatio & highwayHeightRatio resize cleanly and keep 1:1 sync', () {
      const size = Size(1920, 1080);

      // Synced 80% width aligns 1:1 pixel-exact!
      const synced80 = GameplaySettings(
        sliderHeightRatio: 0.20,
        sliderWidthRatio: 0.80,
        highwayWidthRatio: 0.80,
        highwayHeightRatio: 1.00,
      );
      final proj80 = HighwayProjection.fromSettings(
        viewportSize: size,
        settings: synced80,
      );
      for (int i = 0; i <= 16; i++) {
        expect(
          proj80.laneLeftX(i),
          closeTo(
            GroundSliderWidget.laneDividerX(
              size,
              i,
              sliderHeightRatio: synced80.sliderHeightRatio,
              sliderWidthRatio: synced80.sliderWidthRatio,
            ),
            1e-6,
          ),
        );
      }

      // Independent sliderHeightRatio moves judgeY flush above slider across 0.16..0.44.
      final projLowSlider = HighwayProjection.fromSettings(
        viewportSize: size,
        settings: const GameplaySettings(sliderHeightRatio: 0.16),
      );
      final projHighSlider = HighwayProjection.fromSettings(
        viewportSize: size,
        settings: const GameplaySettings(sliderHeightRatio: 0.44),
      );
      expect(projLowSlider.judgeY, greaterThan(projHighSlider.judgeY));
      expect(projLowSlider.sliderTopY - projLowSlider.judgeY, inInclusiveRange(4.0, 8.0));
      expect(projHighSlider.sliderTopY - projHighSlider.judgeY, inInclusiveRange(4.0, 8.0));

      // Independent highwayWidthRatio scales bottom judge width smoothly.
      final projNarrowTrack = HighwayProjection.fromSettings(
        viewportSize: size,
        settings: const GameplaySettings(highwayWidthRatio: 0.65),
      );
      final projFullTrack = HighwayProjection.fromSettings(
        viewportSize: size,
        settings: const GameplaySettings(highwayWidthRatio: 1.00),
      );
      expect(
        projNarrowTrack.laneLeftX(16) - projNarrowTrack.laneLeftX(0),
        lessThan(projFullTrack.laneLeftX(16) - projFullTrack.laneLeftX(0)),
      );

      // Independent highwayHeightRatio scales vanishingY & highwaySpanY while preserving exact zFromScreenY & trackCover inversion.
      final projCompact = HighwayProjection.fromSettings(
        viewportSize: size,
        settings: const GameplaySettings(
          highwayHeightRatio: 0.65,
          trackCoverRatio: 0.30,
        ),
      );
      final projTall = HighwayProjection.fromSettings(
        viewportSize: size,
        settings: const GameplaySettings(
          highwayHeightRatio: 1.15,
          trackCoverRatio: 0.30,
        ),
      );
      expect(projCompact.highwaySpanY, lessThan(projTall.highwaySpanY));
      expect(projCompact.vanishingY, greaterThan(projTall.vanishingY));
      for (final p in <HighwayProjection>[projCompact, projTall]) {
        expect(p.screenYAtZ(0.0), closeTo(p.judgeY, 1e-5));
        expect(p.screenYAtZ(1.0), closeTo(p.vanishingY, 1e-5));
        expect(p.zFromScreenY(p.screenYAtZ(0.42)), closeTo(0.42, 1e-5));
        expect(p.screenYAtZ(p.maxVisibleZ), closeTo(p.coverBottomY, 1e-4));
      }
    });

    test('AuthenticStageSpriteSpecs rejects yellow DUMMY stages and defaults to verified non-DUMMY stage000011', () {
      expect(AuthenticStageSpriteSpecs.isKnownDummyStageId(11), isFalse);
      expect(AuthenticStageSpriteSpecs.isKnownDummyStageId(24201), isFalse);
      expect(AuthenticStageSpriteSpecs.isKnownDummyStageId(24901), isFalse);
      expect(AuthenticStageSpriteSpecs.isKnownDummyStageId(26401), isFalse);

      // Audited yellow DUMMY & blank stages are strictly rejected!
      expect(AuthenticStageSpriteSpecs.isKnownDummyStageId(0), isTrue);
      expect(AuthenticStageSpriteSpecs.isKnownDummyStageId(1), isTrue);
      expect(AuthenticStageSpriteSpecs.isKnownDummyStageId(10), isTrue);
      expect(AuthenticStageSpriteSpecs.isKnownDummyStageId(99999), isTrue);
      expect(
        AuthenticStageSpriteSpecs.isKnownDummyStagePath(
          'data/A000/stage/stage000001/CHU_UI_Stage_00001.dds',
        ),
        isTrue,
      );
      expect(
        AuthenticStageSpriteSpecs.isKnownDummyStagePath(
          AuthenticStageSpriteSpecs.defaultStageBackdropPath,
        ),
        isFalse,
      );
    });

    testWidgets('GameplayScreen pause overlay exposes live layout scale steppers & 1:1 sync with zero overflow', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final controller = ChuniAppController(
        storage: LocalStorageService(inMemoryOnly: true),
        bridge: DartFallbackEngine(),
        autoDetectMateFiles: false,
        enableHardwareAudio: false,
      );
      addTearDown(controller.dispose);
      await tester.runAsync(() => controller.initialize());

      final song = controller.firstPlayableSong!;

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(1280, 720)),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: GameplayScreen(
              controller: controller,
              song: song,
              diffIdx: 3,
              forceCanvasFallback: true,
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pump();

      // Open pause menu
      await tester.tap(find.byKey(const Key('stage_btn_pause')));
      await tester.pump();

      expect(find.text('TRACK PAUSED'), findsOneWidget);
      expect(find.byKey(const Key('pause_slider_height_inc')), findsOneWidget);
      expect(find.byKey(const Key('pause_slider_width_dec')), findsOneWidget);
      expect(find.byKey(const Key('pause_highway_width_dec')), findsOneWidget);
      expect(find.byKey(const Key('pause_highway_height_inc')), findsOneWidget);

      await tester.tap(find.byKey(const Key('pause_slider_height_inc')));
      await tester.pump();
      expect(controller.settings.sliderHeightRatio, closeTo(0.30, 0.001));

      await tester.tap(find.byKey(const Key('pause_slider_width_dec')));
      await tester.pump();
      expect(controller.settings.sliderWidthRatio, closeTo(0.95, 0.001));

      await tester.tap(find.byKey(const Key('gameplay_pause_sync_1to1')));
      await tester.pump();
      expect(
        controller.settings.highwayWidthRatio,
        closeTo(controller.settings.sliderWidthRatio, 0.001),
      );

      await tester.tap(find.byKey(const Key('pause_highway_height_inc')));
      await tester.pump();
      expect(controller.settings.highwayHeightRatio, closeTo(1.05, 0.001));

      // Live Judge Display settings inside Pause Console!
      await tester.ensureVisible(find.byKey(const Key('pause_judge_pos_inc')));
      await tester.tap(find.byKey(const Key('pause_judge_pos_inc')));
      await tester.pump();
      expect(controller.settings.judgePosition, JudgePosition.high);

      await tester.ensureVisible(find.byKey(const Key('pause_judge_disp_inc')));
      await tester.tap(find.byKey(const Key('pause_judge_disp_inc')));
      await tester.pump();
      expect(controller.settings.judgeDisplayMode, JudgeDisplayMode.justiceAndBelow);

      await tester.ensureVisible(find.byKey(const Key('pause_fastlate_inc')));
      await tester.tap(find.byKey(const Key('pause_fastlate_inc')));
      await tester.pump();
      expect(controller.settings.fastLateDisplayMode, FastLateDisplayMode.all);

      await tester.ensureVisible(find.byKey(const Key('pause_field_info_inc')));
      await tester.tap(find.byKey(const Key('pause_field_info_inc')));
      await tester.pump();
      expect(
        controller.settings.fieldInfoDisplayMode,
        FieldInfoDisplayMode.scoreBorderSssPlus,
      );

      await tester.ensureVisible(find.byKey(const Key('pause_judge_hud_inc')));
      await tester.tap(find.byKey(const Key('pause_judge_hud_inc')));
      await tester.pump();
      expect(controller.settings.showJudgeStatsHud, isFalse);

      expect(tester.takeException(), isNull);
    });
  });

  group('Authentic CHUNITHM Judge Display, Persistence & Field Info', () {
    Future<ui.Image> makeSolidImage(int w, int h) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()..color = const Color(0xFFFFFFFF),
      );
      final picture = recorder.endRecording();
      final img = await picture.toImage(w, h);
      picture.dispose();
      return img;
    }

    test('GameplaySettings serializes all judge display enums & stays backward-compatible with legacy showFastLate', () {
      const custom = GameplaySettings(
        judgePosition: JudgePosition.high,
        judgeDisplayMode: JudgeDisplayMode.justiceAndBelow,
        fastLateDisplayMode: FastLateDisplayMode.all,
        fieldInfoDisplayMode: FieldInfoDisplayMode.scoreBorderSssPlus,
        showJudgeStatsHud: false,
      );
      final roundTrip = GameplaySettings.fromJson(custom.toJson());
      expect(roundTrip.judgePosition, JudgePosition.high);
      expect(roundTrip.judgeDisplayMode, JudgeDisplayMode.justiceAndBelow);
      expect(roundTrip.fastLateDisplayMode, FastLateDisplayMode.all);
      expect(roundTrip.showFastLate, isTrue);
      expect(
        roundTrip.fieldInfoDisplayMode,
        FieldInfoDisplayMode.scoreBorderSssPlus,
      );
      expect(roundTrip.showJudgeStatsHud, isFalse);

      // Legacy JSON with only `showFastLate: false` cleanly derives `FastLateDisplayMode.off`
      final legacyOff = GameplaySettings.fromJson(const <String, dynamic>{
        'showFastLate': false,
      });
      expect(legacyOff.showFastLate, isFalse);
      expect(legacyOff.effectiveFastLateDisplayMode, FastLateDisplayMode.off);

      // Legacy copyWith(showFastLate: false) disables Fast/Late, and true restores default
      final toggledOff = custom.copyWith(showFastLate: false);
      expect(toggledOff.effectiveFastLateDisplayMode, FastLateDisplayMode.off);
      final toggledOn = toggledOff.copyWith(showFastLate: true);
      expect(
        toggledOn.effectiveFastLateDisplayMode,
        FastLateDisplayMode.justiceAndBelow,
      );
    });

    test('Live DartJudgeSession single-frame JudgeEvents persist across empty frames and render from frame 0 with authentic sprite atlas', () async {
      final judgeTex = await makeSolidImage(512, 512);
      final comboTex = await makeSolidImage(2048, 128);
      final borderTex = await makeSolidImage(512, 256);
      addTearDown(() {
        judgeTex.dispose();
        comboTex.dispose();
        borderTex.dispose();
      });

      final atlas = NoteTextureAtlas(
        judgeTextAtlas: judgeTex,
        comboDigits: comboTex,
        borderLabels: borderTex,
      );
      addTearDown(atlas.dispose);

      const chart = CompiledChart(
        musicId: 9901,
        diffIdx: 3,
        title: 'LIVE JUDGE PERSISTENCE TEST',
        artist: 'Tester',
        constant: 14.0,
        baseBpm: 140.0,
        durationMs: 10000.0,
        totalComboWeight: 2,
        bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 140.0)],
        speedEvents: [],
        notes: [
          ChartNote(
            id: 1,
            type: NoteType.tap,
            lane: 4,
            width: 4,
            timeMs: 1000.0,
          ),
          ChartNote(
            id: 2,
            type: NoteType.tap,
            lane: 10,
            width: 4,
            timeMs: 2000.0,
          ),
        ],
      );

      final session = DartJudgeSession(chart: chart);
      final scratch = HighwayRenderScratch();
      final host = HighwayShaderHost(forceCanvasFallback: true);
      addTearDown(host.dispose);

      void paintFrame(SessionSnapshot snap, double nowMs, GameplaySettings cfg) {
        final painter = Highway3DPainter(
          chart: chart,
          snapshot: snap,
          inputState: InputFrameState.empty,
          settings: cfg,
          currentTimeMs: nowMs,
          shaderHost: host,
          textureAtlas: atlas,
          scratch: scratch,
        );
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        painter.paint(canvas, const Size(1280, 720));
        recorder.endRecording().dispose();
      }

      const settings = GameplaySettings();

      // Frame 0: Player hits Note #1 slightly late (+45ms -> LATE JUSTICE!)
      final hitSnap = session.step(
        nowMs: 1045.0,
        sliderMask32: 0x0000FF00, // covers lanes 4..7
        airMask6: 0,
        airMotion: 0,
      );
      expect(hitSnap.recentEvents.length, 1);
      expect(hitSnap.recentEvents.first.kind, JudgeKind.justice);

      // Even on frame 0 (`age == 0.0`), popup MUST be immediately visible using real sprite!
      paintFrame(hitSnap, 1045.0, settings);
      expect(scratch.lastPaintedJudgePopups.length, 1);
      expect(scratch.lastPaintedJudgePopups.first.kind, JudgeKind.justice);
      expect(scratch.lastPaintedJudgePopups.first.alpha, greaterThanOrEqualTo(0.60));
      expect(scratch.lastPaintedJudgePopups.first.showLate, isTrue);
      expect(scratch.lastPaintedJudgePopups.first.showFast, isFalse);
      expect(scratch.lastPaintedJudgePopups.first.usedSprite, isTrue);

      // Frame +16ms & +150ms: real DartJudgeSession returns EMPTY `recentEvents`!
      // Popup MUST STILL be painted cleanly across its 400ms lifetime!
      final nextSnap16 = session.step(
        nowMs: 1061.0,
        sliderMask32: 0,
        airMask6: 0,
        airMotion: 0,
      );
      expect(nextSnap16.recentEvents, isEmpty);
      paintFrame(nextSnap16, 1061.0, settings);
      expect(scratch.lastPaintedJudgePopups.length, 1);
      expect(scratch.lastPaintedJudgePopups.first.kind, JudgeKind.justice);

      final nextSnap150 = session.step(
        nowMs: 1195.0,
        sliderMask32: 0,
        airMask6: 0,
        airMotion: 0,
      );
      expect(nextSnap150.recentEvents, isEmpty);
      paintFrame(nextSnap150, 1195.0, settings);
      expect(scratch.lastPaintedJudgePopups.length, 1);
      expect(scratch.lastPaintedJudgePopups.first.alpha, closeTo(1.0, 0.01));

      // Frame +420ms: popup cleanly expires past 400ms lifetime!
      final expiredSnap = session.step(
        nowMs: 1465.0,
        sliderMask32: 0,
        airMask6: 0,
        airMotion: 0,
      );
      paintFrame(expiredSnap, 1465.0, settings);
      expect(scratch.lastPaintedJudgePopups, isEmpty);
    });

    test('All 5 JudgePosition levels, 4 JudgeDisplayModes, 4 FastLateDisplayModes, and 5 FieldInfoDisplayModes behave accurately', () async {
      final judgeTex = await makeSolidImage(512, 512);
      final comboTex = await makeSolidImage(2048, 128);
      final borderTex = await makeSolidImage(512, 256);
      addTearDown(() {
        judgeTex.dispose();
        comboTex.dispose();
        borderTex.dispose();
      });

      final atlas = NoteTextureAtlas(
        judgeTextAtlas: judgeTex,
        comboDigits: comboTex,
        borderLabels: borderTex,
      );
      addTearDown(atlas.dispose);

      final chart = _buildFullNoteChart();
      final host = HighwayShaderHost(forceCanvasFallback: true);
      addTearDown(host.dispose);

      SessionSnapshot makeSnap(List<JudgeEvent> events) => SessionSnapshot(
            nowMs: 1200.0,
            score: 1008500,
            maxPossibleScore: 1009400,
            combo: 88,
            maxCombo: 88,
            justiceCritical: 80,
            justice: 5,
            attack: 2,
            miss: 1,
            fastCount: 3,
            lateCount: 4,
            gaugeRatio: 0.85,
            isFullCombo: false,
            isAllJustice: false,
            recentEvents: events,
            activeNoteIds: const {},
            completedNoteIds: const {},
          );

      HighwayRenderScratch paintOne(
        SessionSnapshot snap,
        GameplaySettings cfg,
      ) {
        final scratch = HighwayRenderScratch();
        final painter = Highway3DPainter(
          chart: chart,
          snapshot: snap,
          inputState: InputFrameState.empty,
          settings: cfg,
          currentTimeMs: 1200.0,
          shaderHost: host,
          textureAtlas: atlas,
          scratch: scratch,
        );
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        painter.paint(canvas, const Size(1280, 720));
        recorder.endRecording().dispose();
        return scratch;
      }

      // 1. Verify all 5 JudgePosition vertical anchors are strictly monotonic (地 > 下 > 中 > 上 > 天 in screen Y!)
      final singleEvSnap = makeSnap(const [
        JudgeEvent(
          noteId: 10,
          kind: JudgeKind.justiceCritical,
          deltaMs: -8.0,
          lane: 6,
          width: 4,
          isAir: false,
          timeMs: 1120.0,
        ),
      ]);
      final ys = <JudgePosition, double>{};
      for (final pos in JudgePosition.values) {
        final s = paintOne(
          singleEvSnap,
          GameplaySettings(judgePosition: pos),
        );
        expect(s.lastPaintedJudgePopups.length, 1);
        ys[pos] = s.lastPaintedJudgePopups.first.y;
      }
      expect(ys[JudgePosition.bottom]!, greaterThan(ys[JudgePosition.low]!));
      expect(ys[JudgePosition.low]!, greaterThan(ys[JudgePosition.center]!));
      expect(ys[JudgePosition.center]!, greaterThan(ys[JudgePosition.high]!));
      expect(ys[JudgePosition.high]!, greaterThan(ys[JudgePosition.top]!));

      // 2. Verify all 4 JudgeDisplayModes filter JC/J/A/M cleanly (4 spaced lanes so zero collision!)
      final allFourSnap = makeSnap(const [
        JudgeEvent(
          noteId: 1,
          kind: JudgeKind.justiceCritical,
          deltaMs: -5.0,
          lane: 0,
          width: 2,
          isAir: false,
          timeMs: 1140.0,
        ),
        JudgeEvent(
          noteId: 2,
          kind: JudgeKind.justice,
          deltaMs: -42.0,
          lane: 4,
          width: 2,
          isAir: false,
          timeMs: 1145.0,
        ),
        JudgeEvent(
          noteId: 3,
          kind: JudgeKind.attack,
          deltaMs: 78.0,
          lane: 8,
          width: 2,
          isAir: false,
          timeMs: 1150.0,
        ),
        JudgeEvent(
          noteId: 4,
          kind: JudgeKind.miss,
          deltaMs: 150.0,
          lane: 12,
          width: 2,
          isAir: false,
          timeMs: 1155.0,
        ),
      ]);

      final dispAll = paintOne(
        allFourSnap,
        const GameplaySettings(judgeDisplayMode: JudgeDisplayMode.all),
      );
      expect(dispAll.lastPaintedJudgePopups.map((e) => e.kind).toSet(), {
        JudgeKind.justiceCritical,
        JudgeKind.justice,
        JudgeKind.attack,
        JudgeKind.miss,
      });

      final dispJ = paintOne(
        allFourSnap,
        const GameplaySettings(
          judgeDisplayMode: JudgeDisplayMode.justiceAndBelow,
        ),
      );
      expect(dispJ.lastPaintedJudgePopups.map((e) => e.kind).toSet(), {
        JudgeKind.justice,
        JudgeKind.attack,
        JudgeKind.miss,
      });

      final dispA = paintOne(
        allFourSnap,
        const GameplaySettings(
          judgeDisplayMode: JudgeDisplayMode.attackAndBelow,
        ),
      );
      expect(dispA.lastPaintedJudgePopups.map((e) => e.kind).toSet(), {
        JudgeKind.attack,
        JudgeKind.miss,
      });

      final dispOff = paintOne(
        allFourSnap,
        const GameplaySettings(judgeDisplayMode: JudgeDisplayMode.off),
      );
      expect(dispOff.lastPaintedJudgePopups, isEmpty);

      // 3. Verify all 4 FastLateDisplayModes
      final flOff = paintOne(
        allFourSnap,
        const GameplaySettings(
          fastLateDisplayMode: FastLateDisplayMode.off,
          showFastLate: false,
        ),
      );
      expect(
        flOff.lastPaintedJudgePopups.every((e) => !e.showFast && !e.showLate),
        isTrue,
      );

      final flJ = paintOne(
        allFourSnap,
        const GameplaySettings(
          fastLateDisplayMode: FastLateDisplayMode.justiceAndBelow,
        ),
      );
      final flJMap = {for (final p in flJ.lastPaintedJudgePopups) p.kind: p};
      expect(flJMap[JudgeKind.justiceCritical]!.showFast, isFalse);
      expect(flJMap[JudgeKind.justice]!.showFast, isTrue);
      expect(flJMap[JudgeKind.attack]!.showLate, isTrue);
      expect(flJMap[JudgeKind.miss]!.showLate, isFalse);

      final flAll = paintOne(
        allFourSnap,
        const GameplaySettings(fastLateDisplayMode: FastLateDisplayMode.all),
      );
      final flAllMap = {
        for (final p in flAll.lastPaintedJudgePopups) p.kind: p,
      };
      expect(flAllMap[JudgeKind.justiceCritical]!.showFast, isTrue);
      expect(flAllMap[JudgeKind.justice]!.showFast, isTrue);
      expect(flAllMap[JudgeKind.attack]!.showLate, isTrue);
      expect(flAllMap[JudgeKind.miss]!.showLate, isFalse);

      final flA = paintOne(
        allFourSnap,
        const GameplaySettings(
          fastLateDisplayMode: FastLateDisplayMode.attackAndBelow,
        ),
      );
      final flAMap = {for (final p in flA.lastPaintedJudgePopups) p.kind: p};
      expect(flAMap[JudgeKind.justiceCritical]!.showFast, isFalse);
      expect(flAMap[JudgeKind.justice]!.showFast, isFalse);
      expect(flAMap[JudgeKind.attack]!.showLate, isTrue);

      // 4. Verify all 5 FieldInfoDisplayModes paint cleanly
      final fiCombo = paintOne(
        allFourSnap,
        const GameplaySettings(fieldInfoDisplayMode: FieldInfoDisplayMode.combo),
      );
      expect(fiCombo.lastPaintedFieldInfoKind, 'combo');
      expect(fiCombo.lastPaintedFieldInfoValue, '88');

      final fiSssPlus = paintOne(
        allFourSnap,
        const GameplaySettings(
          fieldInfoDisplayMode: FieldInfoDisplayMode.scoreBorderSssPlus,
        ),
      );
      expect(fiSssPlus.lastPaintedFieldInfoKind, 'scoreBorderSssPlus');
      expect(fiSssPlus.lastPaintedFieldInfoValue, '+400');

      final fiSss = paintOne(
        allFourSnap,
        const GameplaySettings(
          fieldInfoDisplayMode: FieldInfoDisplayMode.scoreBorderSss,
        ),
      );
      expect(fiSss.lastPaintedFieldInfoKind, 'scoreBorderSss');
      expect(fiSss.lastPaintedFieldInfoValue, '+1,900');

      final fiJudge = paintOne(
        allFourSnap,
        const GameplaySettings(
          fieldInfoDisplayMode: FieldInfoDisplayMode.judgeCount,
        ),
      );
      expect(fiJudge.lastPaintedFieldInfoKind, 'judgeCount');
      expect(fiJudge.lastPaintedFieldInfoValue, 'JC:80 J:5 A:2 M:1');

      final fiOff = paintOne(
        allFourSnap,
        const GameplaySettings(fieldInfoDisplayMode: FieldInfoDisplayMode.off),
      );
      expect(fiOff.lastPaintedFieldInfoKind, 'off');
      expect(fiOff.lastPaintedFieldInfoValue, isEmpty);
    });

    testWidgets('GameplayStageView displays live JC/J/A/M Judge Stats HUD when enabled and hides when disabled', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final chart = _buildFullNoteChart();
      const snap = SessionSnapshot(
        nowMs: 1250,
        score: 1005000,
        maxPossibleScore: 1009200,
        combo: 95,
        maxCombo: 95,
        justiceCritical: 90,
        justice: 4,
        attack: 1,
        miss: 0,
        fastCount: 2,
        lateCount: 3,
        gaugeRatio: 0.80,
        isFullCombo: true,
        isAllJustice: false,
        recentEvents: [],
        activeNoteIds: {},
        completedNoteIds: {},
      );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 720)),
            child: GameplayStageView(
              chart: chart,
              snapshot: snap,
              inputState: InputFrameState.empty,
              settings: const GameplaySettings(showJudgeStatsHud: true),
              currentTimeMs: 1250,
              forceCanvasFallback: true,
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('gameplay_judge_stats_hud')), findsOneWidget);
      expect(find.text('JC'), findsOneWidget);
      expect(find.text('90'), findsOneWidget);
      expect(find.text('FAST'), findsOneWidget);
      expect(find.text('LATE'), findsOneWidget);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 720)),
            child: GameplayStageView(
              chart: chart,
              snapshot: snap,
              inputState: InputFrameState.empty,
              settings: const GameplaySettings(showJudgeStatsHud: false),
              currentTimeMs: 1250,
              forceCanvasFallback: true,
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('gameplay_judge_stats_hud')), findsNothing);
    });
  });
}
