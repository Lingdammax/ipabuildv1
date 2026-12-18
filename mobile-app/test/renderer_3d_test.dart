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
      expect(find.text('MAX 256'), findsOneWidget);
      expect(find.text('SSS+ +650'), findsOneWidget);
      expect(find.text('256'), findsOneWidget);
      expect(find.text('ALL JUSTICE COMBO'), findsOneWidget);
      // Fast/Late live exclusively in the left judge stats HUD (zero F:/L: duplication in top HUD)
      expect(find.text('F:4'), findsNothing);
      expect(find.text('L:2'), findsNothing);
      expect(find.text('FAST'), findsOneWidget);
      expect(find.text('LATE'), findsOneWidget);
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
                  hiddenTouchpadMode: false,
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
    test('Invariant 1: Zero-seam Touch Slider alignment at Y=0, Z=zBot (authentic 15.8° camera)', () {
      final proj = HighwayProjection(
        viewportSize: const Size(1280, 720),
        highwayTiltAngle: ChuniLayoutMath.authenticHighwayTiltAngle,
      );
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
        highwayTiltAngle: ChuniLayoutMath.authenticHighwayTiltAngle,
      );
      final p35 = HighwayProjection(
        viewportSize: const Size(1280, 720),
        trackCoverRatio: 0.35,
        highwayTiltAngle: ChuniLayoutMath.authenticHighwayTiltAngle,
      );
      final p65 = HighwayProjection(
        viewportSize: const Size(1280, 720),
        trackCoverRatio: 0.65,
        highwayTiltAngle: ChuniLayoutMath.authenticHighwayTiltAngle,
      );

      expect(p0.zCover, closeTo(12.0, 1e-3));
      expect(p35.zCover, closeTo(3.7062, 0.02));
      expect(p65.zCover, closeTo(1.3806, 0.02));

      // Visible AIR arrow at Z=0.20 < Z_cover(0.65) stays visible & tip rises cleanly above coverBottomY
      expect(p65.isWorldZVisible(0.20), isTrue);
      expect(p65.isWorldZVisible(1.80), isFalse);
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
        expect(find.byKey(const Key('hud_difficulty_badge')), findsOneWidget);
        expect(find.textContaining('LV '), findsNothing);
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
    test('classic slider mode aligns HighwayProjection.laneLeftX(i) 1:1 pixel-exact with GroundSliderWidget lanes 0..16', () {
      const defaults = GameplaySettings();
      expect(defaults.hiddenTouchpadMode, isTrue);
      expect(defaults.highwayTiltAngle, closeTo(20.5, 1e-9));
      expect(defaults.sliderHeightRatio, closeTo(0.28, 1e-6));
      expect(defaults.sliderWidthRatio, closeTo(1.0, 1e-6));
      expect(defaults.highwayWidthRatio, closeTo(1.0, 1e-6));
      expect(defaults.highwayHeightRatio, closeTo(1.0, 1e-6));

      const classicDefaults = GameplaySettings(hiddenTouchpadMode: false);

      for (final size in const <Size>[Size(1920, 1080), Size(1280, 720), Size(800, 480)]) {
        final proj = HighwayProjection.fromSettings(
          viewportSize: size,
          settings: classicDefaults,
        );
        final sliderTrack = GroundSliderWidget.computeActiveTrackRect(
          size,
          sliderHeightRatio: classicDefaults.sliderHeightRatio,
          sliderWidthRatio: classicDefaults.sliderWidthRatio,
        );

        // Judge line sits flush right above GroundSliderWidget's top bezel edge!
        expect(proj.judgeY, lessThan(sliderTrack.top));
        expect(sliderTrack.top - proj.judgeY, inInclusiveRange(4.0, 8.0));

        // Default 20.5° wider taper (> authentic 15.8°'s 0.2406).
        expect(proj.perspectiveRatio, greaterThan(0.30));

        // Explicit authentic 15.8° arcade tilt retains exact 0.2406 taper.
        final projArcade = HighwayProjection.fromSettings(
          viewportSize: size,
          settings: classicDefaults.copyWith(
            highwayTiltAngle: ChuniLayoutMath.authenticHighwayTiltPreset,
          ),
        );
        expect(projArcade.perspectiveRatio, closeTo(0.2406, 0.001));

        // Every single lane boundary 0..16 matches GroundSliderWidget to < 1e-6 px!
        for (int i = 0; i <= 16; i++) {
          final hwX = proj.laneLeftX(i);
          final sliderX = GroundSliderWidget.laneDividerX(
            size,
            i,
            sliderHeightRatio: classicDefaults.sliderHeightRatio,
            sliderWidthRatio: classicDefaults.sliderWidthRatio,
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
        hiddenTouchpadMode: false,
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
        settings: const GameplaySettings(
          hiddenTouchpadMode: false,
          sliderHeightRatio: 0.16,
        ),
      );
      final projHighSlider = HighwayProjection.fromSettings(
        viewportSize: size,
        settings: const GameplaySettings(
          hiddenTouchpadMode: false,
          sliderHeightRatio: 0.44,
        ),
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

      // Open pause menu (default is hidden immersive touchpad mode -> switch to classic DECK to test slider height/width steppers)
      await tester.tap(find.byKey(const Key('stage_btn_pause')));
      await tester.pump();

      expect(find.text('TRACK PAUSED'), findsOneWidget);
      await tester.tap(find.byKey(const Key('pause_touchpad_mode_deck')));
      await tester.pump();
      expect(controller.settings.hiddenTouchpadMode, isFalse);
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

      // Live BGM & Hit-SFX Volume steppers inside Pause Console!
      expect(find.text('BGM 音量'), findsOneWidget);
      expect(find.text('按键音音量'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('pause_bgm_vol_dec')));
      await tester.tap(find.byKey(const Key('pause_bgm_vol_dec')));
      await tester.pump();
      expect(controller.settings.bgmVolume, closeTo(0.80, 0.001));
      expect(controller.audioEngine.bgmVolume, closeTo(0.80, 0.001));

      await tester.ensureVisible(find.byKey(const Key('pause_sfx_vol_inc')));
      await tester.tap(find.byKey(const Key('pause_sfx_vol_inc')));
      await tester.pump();
      expect(controller.settings.sfxVolume, closeTo(0.95, 0.001));
      expect(controller.audioEngine.sfxVolume, closeTo(0.95, 0.001));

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
          deltaMs: -22.0, // Outside ±16.667ms JHV deadband -> genuine FAST JC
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

    test('CHU_UI_playing_00_v11.dds maps ULTIMA (diffIdx 4) to row 6 (1139) and WORLDS END (diffIdx 5) to row 4 (759)', () {
      final ultLeft = AuthenticStageSpriteSpecs.playingHudLeftWing(Difficulty.ultima);
      final weLeft = AuthenticStageSpriteSpecs.playingHudLeftWing(Difficulty.worldsEnd);
      final ultRight = AuthenticStageSpriteSpecs.playingHudRightWing(Difficulty.ultima);
      final weRight = AuthenticStageSpriteSpecs.playingHudRightWing(Difficulty.worldsEnd);

      expect(ultLeft, isNot(equals(weLeft)));
      expect(ultRight, isNot(equals(weRight)));
      expect(ultLeft.top, closeTo(1139.0, 1e-6));
      expect(ultRight.top, closeTo(1139.0, 1e-6));
      expect(weLeft.top, closeTo(759.0, 1e-6));
      expect(weRight.top, closeTo(759.0, 1e-6));
      expect(AuthenticStageSpriteSpecs.playingHudLeftWing(Difficulty.basic).top, 0.0);
      expect(AuthenticStageSpriteSpecs.playingHudLeftWing(Difficulty.advanced).top, 189.0);
      expect(AuthenticStageSpriteSpecs.playingHudLeftWing(Difficulty.expert).top, 379.0);
      expect(AuthenticStageSpriteSpecs.playingHudLeftWing(Difficulty.master).top, 569.0);
    });

    testWidgets('Slim unified Top HUD omits A000/frame, keeps 54-62px top-0 height, eliminates duplicate LEVEL/MASTER/F-L & clears judge stats HUD', (tester) async {
      // 1. Verify compact single-tier height contract across mobile/standard/HD widths
      expect(GameplayStageView.topHudHeightForWidth(640), inInclusiveRange(54.0, 62.0));
      expect(GameplayStageView.topHudHeightForWidth(1024), inInclusiveRange(54.0, 62.0));
      expect(GameplayStageView.topHudHeightForWidth(1280), inInclusiveRange(54.0, 62.0));
      expect(GameplayStageView.topHudHeightForWidth(1920), inInclusiveRange(54.0, 62.0));
      expect(GameplayStageView.topHudHeightForWidth(640), 54.0);
      expect(GameplayStageView.topHudHeightForWidth(1024), 58.0);
      expect(GameplayStageView.topHudHeightForWidth(1920), 62.0);

      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final frameImg = await tester.runAsync(() => makeSolidImage(764, 140));
      final hudSheetImg = await tester.runAsync(() => makeSolidImage(2048, 1368));
      addTearDown(() {
        frameImg?.dispose();
        hudSheetImg?.dispose();
      });

      final atlas = NoteTextureAtlas(
        decorativeFrame: frameImg,
        playingHudSheet: hudSheetImg,
      );
      addTearDown(atlas.dispose);

      const chart = CompiledChart(
        musicId: 2048,
        diffIdx: 3,
        title: 'Oshama Scramble!',
        artist: 't+pazolite',
        constant: 14.0,
        baseBpm: 190.0,
        durationMs: 120000.0,
        totalComboWeight: 1480,
        bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 190.0)],
        speedEvents: [],
        notes: [],
      );
      const snap = SessionSnapshot(
        nowMs: 39300,
        score: 147394,
        maxPossibleScore: 912307, // sssPlusPaceDelta = -96,693
        combo: 42,
        maxCombo: 97,
        justiceCritical: 200,
        justice: 38,
        attack: 12,
        miss: 155,
        fastCount: 69,
        lateCount: 94,
        gaugeRatio: 0.40,
        isFullCombo: false,
        isAllJustice: false,
        recentEvents: [],
        activeNoteIds: {},
        completedNoteIds: {},
      );

      bool pauseTapped = false;
      for (final topInset in const <double>[0.0, 28.0]) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(
                size: const Size(1024, 768),
                padding: EdgeInsets.only(top: topInset),
              ),
              child: GameplayStageView(
                chart: chart,
                snapshot: snap,
                inputState: InputFrameState.empty,
                settings: const GameplaySettings(showJudgeStatsHud: true),
                currentTimeMs: 39300,
                textureAtlas: atlas,
                forceCanvasFallback: true,
                onPausePressed: () => pauseTapped = true,
              ),
            ),
          ),
        );

        final topHudFinder = find.byKey(const Key('gameplay_top_hud'));
        final judgeStatsFinder = find.byKey(const Key('gameplay_judge_stats_hud'));
        expect(topHudFinder, findsOneWidget);
        expect(judgeStatsFinder, findsOneWidget);

        final topHudRect = tester.getRect(topHudFinder);
        final judgeStatsRect = tester.getRect(judgeStatsFinder);
        expect(topHudRect.top, closeTo(topInset, 0.5));
        expect(topHudRect.height, closeTo(58.0, 0.5));
        // Judge stats box must sit strictly >= 10px below top HUD bottom progress line!
        expect(
          judgeStatsRect.top,
          greaterThanOrEqualTo(topHudRect.bottom + 10.0),
          reason:
              'Judge stats HUD ($judgeStatsRect) must sit >= 10px below top HUD ($topHudRect)',
        );
      }

      // Legacy bulky A000/frame header slots & 1/3 TRACK overlay are completely removed
      expect(find.byKey(const Key('hud_header_max_combo')), findsNothing);
      expect(find.byKey(const Key('hud_header_score_target')), findsNothing);
      expect(find.text('1 / 3'), findsNothing);

      // Left zone: unique song identity + single difficulty/constant badge
      final topHud = find.byKey(const Key('gameplay_top_hud'));
      expect(find.descendant(of: topHud, matching: find.text('Oshama Scramble!')), findsOneWidget);
      expect(find.descendant(of: topHud, matching: find.text('t+pazolite')), findsOneWidget);
      expect(find.descendant(of: topHud, matching: find.text('MAS 14.0')), findsOneWidget);

      // Zero duplicate LEVEL / MASTER / F: / L: inside top HUD
      expect(find.descendant(of: topHud, matching: find.textContaining('MASTER')), findsNothing);
      expect(find.descendant(of: topHud, matching: find.textContaining('LEVEL')), findsNothing);
      expect(find.descendant(of: topHud, matching: find.textContaining('LV ')), findsNothing);
      expect(find.descendant(of: topHud, matching: find.textContaining('F:')), findsNothing);
      expect(find.descendant(of: topHud, matching: find.textContaining('L:')), findsNothing);

      // Center zone: compact black score core + bitmap score + rank + status lamp + flush gauge
      expect(find.byKey(const Key('hud_score_core')), findsOneWidget);
      expect(find.byKey(const Key('hud_pill_combo')), findsOneWidget);
      expect(find.byKey(const Key('hud_rank_badge')), findsOneWidget);
      expect(find.byKey(const Key('hud_status_lamp')), findsOneWidget);
      expect(find.byKey(const Key('hud_clear_gauge')), findsOneWidget);
      expect(find.bySemanticsLabel('0,147,394'), findsOneWidget);
      expect(find.descendant(of: topHud, matching: find.text('D')), findsOneWidget);
      expect(find.descendant(of: topHud, matching: find.text('PLAY')), findsOneWidget);

      // Right zone: non-duplicate MAX COMBO + SSS+ delta + independent pause trigger
      expect(find.byKey(const Key('hud_max_combo')), findsOneWidget);
      expect(find.byKey(const Key('hud_sss_plus_delta')), findsOneWidget);
      expect(find.text('MAX 97 / 1480'), findsOneWidget);
      expect(find.text('SSS+ -96,693'), findsOneWidget);

      await tester.tap(find.byKey(const Key('stage_btn_pause')));
      await tester.pump();
      expect(pauseTapped, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Slim Top HUD applies ULTIMA black-crimson & WORLDS END rainbow themes and SSS+ gold achieved badge', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // Verify all 6 difficulty HUD themes
      final bas = GameplayStageView.difficultyHudTheme(Difficulty.basic);
      final adv = GameplayStageView.difficultyHudTheme(Difficulty.advanced);
      final exp = GameplayStageView.difficultyHudTheme(Difficulty.expert);
      final mas = GameplayStageView.difficultyHudTheme(Difficulty.master);
      final ult = GameplayStageView.difficultyHudTheme(Difficulty.ultima);
      final we = GameplayStageView.difficultyHudTheme(Difficulty.worldsEnd);

      expect(bas.primary, const Color(0xFF2ECC71));
      expect(adv.primary, const Color(0xFFF39C12));
      expect(exp.primary, const Color(0xFFE74C3C));
      expect(mas.primary, const Color(0xFF9B59B6));
      // ULTIMA: obsidian-black badge with blazing crimson border/accent
      expect(ult.badgeBg, const Color(0xFF140D16));
      expect(ult.primary, const Color(0xFFE11D48));
      expect(ult.badgeBorder, const Color(0xFFFF2A4B));
      expect(ult.isRainbow, isFalse);
      // WORLD'S END: multi-stop rainbow gradient
      expect(we.isRainbow, isTrue);
      expect(we.gradientColors.length, greaterThanOrEqualTo(5));

      const sssPlusSnap = SessionSnapshot(
        nowMs: 80000,
        score: 1009450,
        maxPossibleScore: 1009900,
        combo: 1200,
        maxCombo: 1200,
        justiceCritical: 1185,
        justice: 15,
        attack: 0,
        miss: 0,
        fastCount: 7,
        lateCount: 8,
        gaugeRatio: 1.0,
        isFullCombo: true,
        isAllJustice: true,
        recentEvents: [],
        activeNoteIds: {},
        completedNoteIds: {},
      );

      // Render ULTIMA 16.0 with SSS+ achieved gold badge
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 720)),
            child: GameplayStageView(
              chart: const CompiledChart(
                musicId: 9001,
                diffIdx: 4,
                title: 'ULTIMA BOSS TRACK',
                artist: 'SEGA Sound Team',
                constant: 16.0,
                baseBpm: 220.0,
                durationMs: 120000.0,
                totalComboWeight: 1200,
                bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 220.0)],
                speedEvents: [],
                notes: [],
              ),
              snapshot: sssPlusSnap,
              inputState: InputFrameState.empty,
              settings: const GameplaySettings(),
              currentTimeMs: 80000,
              forceCanvasFallback: true,
              onPausePressed: () {},
            ),
          ),
        ),
      );
      expect(find.text('ULT 16.0'), findsOneWidget);
      expect(find.text('MAX 1200 / 1200'), findsOneWidget);
      expect(find.text('SSS+ CLEAR'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Render WORLD'S END with WE rainbow badge
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 720)),
            child: GameplayStageView(
              chart: const CompiledChart(
                musicId: 9002,
                diffIdx: 5,
                title: 'WORLDS END PARADE',
                artist: 'X-VERSE',
                constant: 0.0,
                baseBpm: 200.0,
                durationMs: 120000.0,
                totalComboWeight: 1200,
                bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 200.0)],
                speedEvents: [],
                notes: [],
              ),
              snapshot: sssPlusSnap.copyWith(score: 1010000),
              inputState: InputFrameState.empty,
              settings: const GameplaySettings(),
              currentTimeMs: 80000,
              forceCanvasFallback: true,
              onPausePressed: () {},
            ),
          ),
        ),
      );
      expect(find.text('WE'), findsOneWidget);
      expect(find.text('SSS+ MAX'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PracticeHudOverlay docks strictly outside the 3D highway with zero Material widgets', (tester) async {
      for (final viewport in const <Size>[Size(1024, 768), Size(1280, 720), Size(1920, 1080), Size(640, 360)]) {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;

        final controller = ChuniAppController(
          storage: LocalStorageService(inMemoryOnly: true),
          bridge: DartFallbackEngine(),
          autoDetectMateFiles: false,
          enableHardwareAudio: false,
        );
        await tester.runAsync(() => controller.initialize());
        await tester.runAsync(
          () => controller.updateSettings(
            controller.settings.copyWith(autoAir: true, showJudgeStatsHud: true),
          ),
        );

        final song = controller.firstPlayableSong!;
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: viewport),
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

        final dockFinder = find.byKey(const Key('gameplay_practice_hud_dock'));
        expect(dockFinder, findsOneWidget);
        final dockRect = tester.getRect(dockFinder);

        final proj = HighwayProjection.fromSettings(
          viewportSize: viewport,
          settings: controller.settings,
        );
        final topLeftX = proj.screenXAt(0.0, 1.0);
        final botLeftX = proj.screenXAt(0.0, 0.0);
        final topRightX = proj.screenXAt(16.0, 1.0);
        final botRightX = proj.screenXAt(16.0, 0.0);
        final spanY = (proj.judgeY - proj.vanishingY).clamp(1.0, double.infinity);
        final tBot = ((dockRect.bottom - proj.vanishingY) / spanY).clamp(0.0, 1.0);
        final leftRailAtBot = topLeftX + (botLeftX - topLeftX) * tBot;
        final rightRailAtBot = topRightX + (botRightX - topRightX) * tBot;

        // Must be strictly to the left of the left rail OR strictly to the right of the right rail!
        final outsideLeft = dockRect.right <= leftRailAtBot;
        final outsideRight = dockRect.left >= rightRailAtBot;
        expect(
          outsideLeft || outsideRight,
          isTrue,
          reason:
              'PracticeHudOverlay $dockRect must never overlap 3D highway [$leftRailAtBot..$rightRailAtBot] at $viewport',
        );

        // Pure widgets.dart — zero Material chrome inside PracticeHudOverlay!
        expect(
          find.descendant(of: dockFinder, matching: find.byType(Material)),
          findsNothing,
        );
        expect(
          find.descendant(of: dockFinder, matching: find.byType(Icon)),
          findsNothing,
        );
        expect(tester.takeException(), isNull);

        controller.dispose();
      }
      tester.view.reset();
    });
  });

  group('Hidden Immersive Touchpad Mode (0px Deck + Adjustable Judge Line & Touch Bounds)', () {
    test('GameplaySettings supports all hidden touchpad fields with copyWith, JSON round-trip, equality & boundary clamp', () {
      const defaults = GameplaySettings();
      expect(defaults.hiddenTouchpadMode, isTrue);
      expect(defaults.hiddenTouchpadJudgeLineBottomRatio, closeTo(0.12, 1e-9));
      expect(defaults.hiddenTouchpadHeightRatio, closeTo(0.38, 1e-9));
      expect(defaults.hiddenTouchpadWidthRatio, closeTo(1.00, 1e-9));
      expect(defaults.hiddenTouchpadBottomOffsetRatio, closeTo(0.00, 1e-9));
      expect(defaults.showHiddenTouchpadGuide, isFalse);

      // Backward-compatible legacy JSON without new keys falls back to defaults.
      final fromLegacy = GameplaySettings.fromJson(const <String, dynamic>{
        'noteSpeed': 8.0,
      });
      expect(fromLegacy.hiddenTouchpadMode, isTrue);
      expect(fromLegacy.hiddenTouchpadJudgeLineBottomRatio, closeTo(0.12, 1e-9));
      expect(fromLegacy.hiddenTouchpadHeightRatio, closeTo(0.38, 1e-9));
      expect(fromLegacy.hiddenTouchpadWidthRatio, closeTo(1.00, 1e-9));
      expect(fromLegacy.hiddenTouchpadBottomOffsetRatio, closeTo(0.00, 1e-9));
      expect(fromLegacy.showHiddenTouchpadGuide, isFalse);

      // copyWith + JSON round-trip + value equality & hashCode (including classic false toggle)
      final custom = defaults.copyWith(
        hiddenTouchpadMode: false,
        hiddenTouchpadJudgeLineBottomRatio: 0.24,
        hiddenTouchpadHeightRatio: 0.55,
        hiddenTouchpadWidthRatio: 0.80,
        hiddenTouchpadBottomOffsetRatio: 0.10,
        showHiddenTouchpadGuide: true,
      );
      final roundTrip = GameplaySettings.fromJson(custom.toJson());
      expect(roundTrip, equals(custom));
      expect(roundTrip.hashCode, equals(custom.hashCode));
      expect(roundTrip, isNot(equals(defaults)));

      // Lower & upper boundary clamping via copyWith and fromJson
      final tooLow = defaults.copyWith(
        hiddenTouchpadJudgeLineBottomRatio: 0.01,
        hiddenTouchpadHeightRatio: 0.02,
        hiddenTouchpadWidthRatio: 0.10,
        hiddenTouchpadBottomOffsetRatio: -0.20,
      );
      expect(tooLow.hiddenTouchpadJudgeLineBottomRatio, closeTo(0.06, 1e-9));
      expect(tooLow.hiddenTouchpadHeightRatio, closeTo(0.15, 1e-9));
      expect(tooLow.hiddenTouchpadWidthRatio, closeTo(0.50, 1e-9));
      expect(tooLow.hiddenTouchpadBottomOffsetRatio, closeTo(0.00, 1e-9));

      final tooHigh = GameplaySettings.fromJson(const <String, dynamic>{
        'hiddenTouchpadMode': true,
        'hiddenTouchpadJudgeLineBottomRatio': 0.99,
        'hiddenTouchpadHeightRatio': 1.50,
        'hiddenTouchpadWidthRatio': 1.80,
        'hiddenTouchpadBottomOffsetRatio': 0.90,
        'showHiddenTouchpadGuide': true,
      });
      expect(tooHigh.hiddenTouchpadMode, isTrue);
      expect(tooHigh.hiddenTouchpadJudgeLineBottomRatio, closeTo(0.35, 1e-9));
      expect(tooHigh.hiddenTouchpadHeightRatio, closeTo(0.85, 1e-9));
      expect(tooHigh.hiddenTouchpadWidthRatio, closeTo(1.00, 1e-9));
      expect(tooHigh.hiddenTouchpadBottomOffsetRatio, closeTo(0.30, 1e-9));
      expect(tooHigh.showHiddenTouchpadGuide, isTrue);
    });

    test('HighwayProjection reserves 0px slider height, tracks judgeLineBottomRatio accurately, extends deck to screen bottom, and keeps classic 1:1 alignment', () {
      const vp = Size(1280, 720);

      // Hidden mode @ 0.08 vs 0.30 bottom ratio
      final lowLineSettings = const GameplaySettings(
        hiddenTouchpadMode: true,
        hiddenTouchpadJudgeLineBottomRatio: 0.08,
      );
      final highLineSettings = const GameplaySettings(
        hiddenTouchpadMode: true,
        hiddenTouchpadJudgeLineBottomRatio: 0.30,
      );
      final pLow = HighwayProjection.fromSettings(
        viewportSize: vp,
        settings: lowLineSettings,
      );
      final pHigh = HighwayProjection.fromSettings(
        viewportSize: vp,
        settings: highLineSettings,
      );

      expect(pLow.isHiddenTouchpadMode, isTrue);
      expect(pLow.sliderReservedHeight, 0.0);
      expect(pLow.sliderTopY, closeTo(vp.height, 1e-6));
      expect(pLow.judgeY, closeTo(vp.height * (1.0 - 0.08), 1e-6));

      expect(pHigh.isHiddenTouchpadMode, isTrue);
      expect(pHigh.sliderReservedHeight, 0.0);
      expect(pHigh.sliderTopY, closeTo(vp.height, 1e-6));
      expect(pHigh.judgeY, closeTo(vp.height * (1.0 - 0.30), 1e-6));
      expect(pHigh.judgeY, lessThan(pLow.judgeY));

      // Perspective deck extends past judge line all the way to bottom edge (`y == vp.height`)
      final deckBotL = pHigh.projectDeckGround(0.0, pHigh.deckBottomZNorm);
      final deckBotR = pHigh.projectDeckGround(16.0, pHigh.deckBottomZNorm);
      expect(deckBotL.y.isFinite, isTrue);
      expect(deckBotR.y.isFinite, isTrue);
      expect(deckBotL.y, closeTo(vp.height, 0.5));
      expect(deckBotR.y, closeTo(vp.height, 0.5));
      expect(deckBotL.x, lessThan(pHigh.laneLeftX(0)));
      expect(deckBotR.x, greaterThan(pHigh.laneLeftX(16)));

      // Degenerate tiny viewport guard: no NaN, judgeY stays safely below vanishingY
      final pTiny = HighwayProjection.fromSettings(
        viewportSize: const Size(320, 120),
        settings: highLineSettings,
      );
      expect(pTiny.judgeY.isFinite, isTrue);
      expect(pTiny.vanishingY.isFinite, isTrue);
      expect(pTiny.judgeY, greaterThan(pTiny.vanishingY));

      // Classic mode regression check: 1:1 sub-pixel (<1e-6 px) alignment preserved
      const classicSettings = GameplaySettings(
        hiddenTouchpadMode: false,
        sliderHeightRatio: 0.30,
        sliderWidthRatio: 0.85,
        highwayWidthRatio: 0.85,
      );
      final pClassic = HighwayProjection.fromSettings(
        viewportSize: vp,
        settings: classicSettings,
      );
      expect(pClassic.isHiddenTouchpadMode, isFalse);
      expect(
        pClassic.sliderReservedHeight,
        closeTo(ChuniLayoutMath.resolveSliderHeight(vp.height, 0.30), 1e-6),
      );
      for (int lane = 0; lane <= 16; lane++) {
        final sliderX = GroundSliderWidget.laneDividerX(
          vp,
          lane,
          sliderHeightRatio: classicSettings.sliderHeightRatio,
          sliderWidthRatio: classicSettings.sliderWidthRatio,
        );
        expect(pClassic.laneLeftX(lane), closeTo(sliderX, 1e-6));
      }
    });

    testWidgets('HiddenImmersiveTouchpad maps 16x2 32 cells accurately under custom bounds and ignores out-of-bounds touches', (tester) async {
      const vp = Size(1000, 500);
      await tester.binding.setSurfaceSize(vp);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final coordinator = ChuniInputCoordinator();
      addTearDown(coordinator.dispose);

      // width=80% -> [100..900] (800px, 50px per lane)
      // height=40% -> 200px, bottomOffset=10% -> 50px => top=250, bottom=450
      // row 0 (upper): y in [250..350), row 1 (lower): y in [350..450]
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: vp),
            child: HiddenImmersiveTouchpad(
              coordinator: coordinator,
              widthRatio: 0.80,
              heightRatio: 0.40,
              bottomOffsetRatio: 0.10,
              topSafeClearance: 80.0,
            ),
          ),
        ),
      );
      await tester.pump();

      final expectedRect = HiddenImmersiveTouchpad.computeTouchRect(
        vp,
        widthRatio: 0.80,
        heightRatio: 0.40,
        bottomOffsetRatio: 0.10,
        topSafeClearance: 80.0,
      );
      expect(expectedRect.left, closeTo(100.0, 1e-6));
      expect(expectedRect.top, closeTo(250.0, 1e-6));
      expect(expectedRect.width, closeTo(800.0, 1e-6));
      expect(expectedRect.height, closeTo(200.0, 1e-6));

      // Out-of-bounds taps MUST NOT trigger any cell:
      // 1) Left margin (x=40), 2) Right margin (x=960), 3) Above zone (y=120), 4) Bottom margin (y=480)
      for (final pos in const <Offset>[
        Offset(40, 300),
        Offset(960, 300),
        Offset(500, 120),
        Offset(500, 480),
      ]) {
        final g = await tester.startGesture(pos);
        await tester.pump();
        expect(
          coordinator.slider.currentSliderMask32(),
          0,
          reason: 'Out-of-bounds tap at $pos must not trigger any slider cell',
        );
        await g.up();
        await tester.pump();
      }

      // Multi-touch hit accuracy across 3 simultaneous fingers:
      // Finger 1: lane 0, row 0 -> cell 0 (x=125, y=280)
      // Finger 2: lane 7, row 1 -> cell 15 (x=100 + 7.5*50 = 475, y=400)
      // Finger 3: lane 15, row 0 -> cell 30 (x=100 + 15.5*50 = 875, y=280)
      final f1 = await tester.startGesture(const Offset(125, 280), pointer: 11);
      final f2 = await tester.startGesture(const Offset(475, 400), pointer: 12);
      final f3 = await tester.startGesture(const Offset(875, 280), pointer: 13);
      await tester.pump();

      final mask = coordinator.slider.currentSliderMask32();
      expect(mask & (1 << 0), isNonZero, reason: 'lane 0 row 0 -> cell 0');
      expect(mask & (1 << 15), isNonZero, reason: 'lane 7 row 1 -> cell 15');
      expect(mask & (1 << 30), isNonZero, reason: 'lane 15 row 0 -> cell 30');

      await f1.up();
      await f2.up();
      await f3.up();
      await tester.pump();
    });

    testWidgets('GameplayScreen hides physical GroundSliderWidget in hidden mode and exposes live Pause Console preview & controls', (tester) async {
      const vp = Size(1280, 720);
      tester.view.physicalSize = vp;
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
      await tester.runAsync(
        () => controller.updateSettings(
          controller.settings.copyWith(hiddenTouchpadMode: true),
        ),
      );

      final song = controller.firstPlayableSong!;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: vp),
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

      // Physical GroundSliderWidget MUST NOT be mounted; HiddenImmersiveTouchpad MUST be active.
      expect(find.byType(GroundSliderWidget), findsNothing);
      expect(find.byType(HiddenImmersiveTouchpad), findsOneWidget);
      // Guide is off by default during active play.
      expect(find.byType(HiddenTouchpadPreviewOverlay), findsNothing);

      // Open Pause Console -> preview overlay auto-activates and 5 hidden controls appear!
      await tester.tap(find.byKey(const Key('practice_hud_toggle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('practice_btn_pause')));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(HiddenTouchpadPreviewOverlay), findsOneWidget);
      expect(find.byKey(const Key('pause_hidden_judge_line_inc')), findsOneWidget);
      expect(find.byKey(const Key('pause_hidden_touch_height_inc')), findsOneWidget);
      expect(find.byKey(const Key('pause_hidden_touch_width_dec')), findsOneWidget);
      expect(find.byKey(const Key('pause_hidden_touch_bottom_inc')), findsOneWidget);
      expect(find.byKey(const Key('pause_hidden_touch_guide_inc')), findsOneWidget);

      await tester.tap(find.byKey(const Key('pause_hidden_judge_line_inc')));
      await tester.pump();
      expect(
        controller.settings.hiddenTouchpadJudgeLineBottomRatio,
        closeTo(0.14, 0.001),
      );

      // Switching back to classic DECK mode restores GroundSliderWidget
      await tester.tap(find.byKey(const Key('pause_touchpad_mode_deck')));
      await tester.pump();
      expect(controller.settings.hiddenTouchpadMode, isFalse);
      expect(find.byType(GroundSliderWidget), findsOneWidget);
      expect(find.byType(HiddenTouchpadPreviewOverlay), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Authentic CHUNITHM 3D Highway Tilt Calibration, Flush Horizon & Adjustable Tilt Angle', () {
    test('GameplaySettings.highwayTiltAngle defaults to 20.5, round-trips JSON, and clamps boundaries', () {
      const defaults = GameplaySettings();
      expect(defaults.highwayTiltAngle, closeTo(20.5, 1e-9));

      // Backward compatibility: legacy JSON missing highwayTiltAngle defaults to 20.5
      final fromLegacy = GameplaySettings.fromJson(const {'noteSpeed': 8.5});
      expect(fromLegacy.highwayTiltAngle, closeTo(20.5, 1e-9));

      // Round-trip serialization + equality / hashCode
      final custom = defaults.copyWith(highwayTiltAngle: 24.5);
      expect(custom.highwayTiltAngle, closeTo(24.5, 1e-9));
      expect(custom == defaults, isFalse);
      final restored = GameplaySettings.fromJson(custom.toJson());
      expect(restored, equals(custom));
      expect(restored.hashCode, equals(custom.hashCode));

      // Boundary clamping [13.0, 36.0] + non-finite guard
      expect(defaults.copyWith(highwayTiltAngle: 5.0).highwayTiltAngle, closeTo(13.0, 1e-9));
      expect(defaults.copyWith(highwayTiltAngle: 60.0).highwayTiltAngle, closeTo(36.0, 1e-9));
      expect(
        GameplaySettings.fromJson(const {'highwayTiltAngle': 2.0}).highwayTiltAngle,
        closeTo(13.0, 1e-9),
      );
      expect(
        GameplaySettings.fromJson(const {'highwayTiltAngle': 90.0}).highwayTiltAngle,
        closeTo(36.0, 1e-9),
      );
      expect(
        ChuniLayoutMath.clampHighwayTiltAngle(double.nan),
        closeTo(20.5, 1e-9),
      );
    });

    test('default 20.5° tilt and explicit 15.8° authentic arcade tilt (0.2406 taper, 17.27x accel, 80.6% s=0.50)', () {
      // 1. Default 20.5° tilt
      final projDefault = HighwayProjection.fromSettings(
        viewportSize: const Size(1920, 1080),
        settings: const GameplaySettings(),
      );
      expect(projDefault.highwayTiltAngle, closeTo(20.5, 1e-9));
      expect(projDefault.effectiveTiltAngleDeg, closeTo(20.5, 1e-9));
      expect(projDefault.perspectiveRatio, greaterThan(0.30));

      // 2. Explicit 15.8° authentic arcade preset still matches exact nf_gamecamera.afb invariants
      final projArcade = HighwayProjection.fromSettings(
        viewportSize: const Size(1920, 1080),
        settings: const GameplaySettings(
          highwayTiltAngle: ChuniLayoutMath.authenticHighwayTiltPreset,
        ),
      );
      expect(
        projArcade.effectiveTiltAngleDeg,
        closeTo(ChuniLayoutMath.authenticHighwayTiltAngle, 1e-6),
      );

      final judgeW = projArcade.laneLeftX(16, zNorm: 0.0) - projArcade.laneLeftX(0, zNorm: 0.0);
      final topW = projArcade.laneLeftX(16, zNorm: 1.0) - projArcade.laneLeftX(0, zNorm: 1.0);
      final taper = topW / judgeW;
      expect(taper, closeTo(0.2406, 0.005));
      expect(projArcade.perspectiveRatio, closeTo(0.2406, 0.0005));

      final gamma = projArcade.depthRatio;
      final accelRatio = gamma * gamma;
      expect(accelRatio, closeTo(17.27, 0.10));

      final yMid = projArcade.screenYAtZ(0.50);
      final midProgress = (projArcade.judgeY - yMid) / (projArcade.judgeY - projArcade.vanishingY);
      expect(midProgress, closeTo(0.8061, 0.002));
    });

    test('trackCover == 0 && highwayHeightRatio == 1.0 flushes highway top edge to compact topHudBottom (<= 4.0px) across viewports, insets & modes', () {
      const viewports = <Size>[
        Size(1920, 1080),
        Size(1280, 720),
        Size(760, 480),
        Size(1920, 1200),
        Size(2048, 1536),
        Size(2400, 1080),
      ];

      for (final vp in viewports) {
        final expectedHudBottom = GameplayStageView.topHudHeightForWidth(vp.width);
        for (final hiddenMode in const <bool>[false, true]) {
          final proj = HighwayProjection.fromSettings(
            viewportSize: vp,
            settings: GameplaySettings(
              hiddenTouchpadMode: hiddenMode,
              trackCoverRatio: 0.0,
              highwayHeightRatio: 1.0,
            ),
          );
          final farPoint = proj.projectGround(8.0, 1.0);
          expect(proj.topHudBottomY, closeTo(expectedHudBottom, 1e-6));
          expect(
            farPoint.y,
            greaterThanOrEqualTo(expectedHudBottom),
            reason: 'Horizon must not collide into top HUD at $vp (hidden=$hiddenMode)',
          );
          expect(
            (farPoint.y - expectedHudBottom).abs(),
            lessThanOrEqualTo(4.0),
            reason: 'Horizon (${farPoint.y}) must sit flush against topHudBottom ($expectedHudBottom) at $vp (hidden=$hiddenMode)',
          );
          expect(proj.coverBottomY, closeTo(farPoint.y, 1e-4));

          // Increasing trackCoverRatio smoothly covers downward from top HUD bottom
          final projCov25 = HighwayProjection.fromSettings(
            viewportSize: vp,
            settings: GameplaySettings(
              hiddenTouchpadMode: hiddenMode,
              trackCoverRatio: 0.25,
              highwayHeightRatio: 1.0,
            ),
          );
          expect(projCov25.vanishingY, closeTo(farPoint.y, 1e-4));
          expect(projCov25.coverBottomY, greaterThan(farPoint.y + 40.0));
          expect(projCov25.screenYAtZ(projCov25.maxVisibleZ), closeTo(projCov25.coverBottomY, 1e-4));

          // Reducing highwayHeightRatio < 1.0 proportionally shifts horizon downward
          final projShorter = HighwayProjection.fromSettings(
            viewportSize: vp,
            settings: GameplaySettings(
              hiddenTouchpadMode: hiddenMode,
              trackCoverRatio: 0.0,
              highwayHeightRatio: 0.80,
            ),
          );
          expect(projShorter.vanishingY, greaterThan(farPoint.y + 20.0));
        }
      }

      // Explicit topHudHeight including top safe-area inset (e.g., 28px notch)
      const insetTopHud = 62.0 + 28.0;
      final projWithInset = HighwayProjection.fromSettings(
        viewportSize: const Size(1920, 1080),
        settings: const GameplaySettings(trackCoverRatio: 0.0, highwayHeightRatio: 1.0),
        topHudHeight: insetTopHud,
      );
      final farWithInset = projWithInset.projectGround(8.0, 1.0);
      expect((farWithInset.y - insetTopHud).abs(), lessThanOrEqualTo(4.0));
    });

    test('tilt angle monotonically widens top edge from 13.5° (low) < 15.8° (arcade) < 35.0° (steep)', () {
      const vp = Size(1920, 1080);
      final angles = <double>[13.0, 13.5, 15.8, 20.5, 26.0, 35.0, 36.0];
      double prevRatio = 0.0;
      double prevTopW = 0.0;
      for (final angle in angles) {
        final proj = HighwayProjection.fromSettings(
          viewportSize: vp,
          settings: GameplaySettings(highwayTiltAngle: angle),
        );
        final topW = proj.laneLeftX(16, zNorm: 1.0) - proj.laneLeftX(0, zNorm: 1.0);
        expect(proj.perspectiveRatio, greaterThan(prevRatio));
        expect(topW, greaterThan(prevTopW));
        prevRatio = proj.perspectiveRatio;
        prevTopW = topW;
      }
    });

    test('all tilt angles (13°..36°) x 4 aspect ratios x both modes preserve <1e-6px alignment, zero NaN, TrackCover & AIR safety', () {
      const angles = <double>[13.0, 13.5, 15.8, 20.5, 26.0, 35.0, 36.0];
      const viewports = <Size>[
        Size(1920, 1080), // 16:9
        Size(1920, 1200), // 16:10
        Size(2048, 1536), // 4:3
        Size(2400, 1080), // 20:9
      ];

      for (final angle in angles) {
        for (final vp in viewports) {
          // 1. Classic docked slider mode
          final classicSettings = GameplaySettings(
            highwayTiltAngle: angle,
            trackCoverRatio: 0.40,
            hiddenTouchpadMode: false,
          );
          final pClassic = HighwayProjection.fromSettings(
            viewportSize: vp,
            settings: classicSettings,
          );
          for (int lane = 0; lane <= 16; lane++) {
            final sliderX = GroundSliderWidget.laneDividerX(
              vp,
              lane,
              sliderHeightRatio: classicSettings.sliderHeightRatio,
              sliderWidthRatio: classicSettings.sliderWidthRatio,
            );
            expect(
              pClassic.laneLeftX(lane, zNorm: 0.0),
              closeTo(sliderX, 1e-6),
              reason: 'Classic alignment failed at tilt=$angle, vp=$vp, lane=$lane',
            );
          }
          expect(pClassic.zFromScreenY(pClassic.screenYAtZ(0.35)), closeTo(0.35, 1e-5));
          expect(pClassic.screenYAtZ(pClassic.maxVisibleZ), closeTo(pClassic.coverBottomY, 1e-4));

          final airFarClassic = pClassic.projectAir(8.0, 1.0, heightUnits: 1.0);
          expect(airFarClassic.x.isFinite && airFarClassic.y.isFinite, isTrue);
          expect(airFarClassic.cameraZ, greaterThan(HighwayProjection.zNearCamera));
          expect(airFarClassic.y, lessThan(pClassic.vanishingY));
          expect(airFarClassic.v, greaterThan(-0.15));

          // 2. Hidden immersive touchpad mode (including extreme judgeLineBottomRatio = 0.35)
          final hiddenSettings = GameplaySettings(
            highwayTiltAngle: angle,
            trackCoverRatio: 0.50,
            hiddenTouchpadMode: true,
            hiddenTouchpadJudgeLineBottomRatio: 0.35,
          );
          final pHidden = HighwayProjection.fromSettings(
            viewportSize: vp,
            settings: hiddenSettings,
          );
          expect(pHidden.deckBottomZNorm.isFinite, isTrue);
          final deckBotL = pHidden.projectDeckGround(0.0, pHidden.deckBottomZNorm);
          final deckBotR = pHidden.projectDeckGround(16.0, pHidden.deckBottomZNorm);
          expect(deckBotL.x.isFinite && deckBotL.y.isFinite, isTrue);
          expect(deckBotR.x.isFinite && deckBotR.y.isFinite, isTrue);
          expect(deckBotL.cameraZ, greaterThanOrEqualTo(2.0));
          expect(deckBotR.cameraZ, greaterThanOrEqualTo(2.0));
          expect(pHidden.zFromScreenY(pHidden.screenYAtZ(0.60)), closeTo(0.60, 1e-5));
          expect(pHidden.screenYAtZ(pHidden.maxVisibleZ), closeTo(pHidden.coverBottomY, 1e-4));

          final airFarHidden = pHidden.projectAir(8.0, 1.0, heightUnits: 1.0);
          expect(airFarHidden.x.isFinite && airFarHidden.y.isFinite, isTrue);
          expect(airFarHidden.cameraZ, greaterThan(HighwayProjection.zNearCamera));
          expect(airFarHidden.y, lessThan(pHidden.vanishingY));
          expect(airFarHidden.v, greaterThan(-0.15));
        }
      }
    });

    testWidgets('GameplayScreen Pause Console adjusts highwayTiltAngle live with 0.5° step, 15.8° arcade & 20.5° default reset', (tester) async {
      const vp = Size(1280, 720);
      tester.view.physicalSize = vp;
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
          data: const MediaQueryData(size: vp),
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

      // Open Pause Console
      await tester.tap(find.byKey(const Key('practice_hud_toggle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('practice_btn_pause')));
      await tester.pump(const Duration(milliseconds: 100));

      expect(controller.settings.highwayTiltAngle, closeTo(20.5, 0.001));
      await tester.ensureVisible(find.byKey(const Key('pause_highway_tilt_inc')));
      await tester.tap(find.byKey(const Key('pause_highway_tilt_inc')));
      await tester.pump();
      expect(controller.settings.highwayTiltAngle, closeTo(21.0, 0.001));

      await tester.ensureVisible(find.byKey(const Key('pause_highway_tilt_preset_steep')));
      await tester.tap(find.byKey(const Key('pause_highway_tilt_preset_steep')));
      await tester.pump();
      expect(controller.settings.highwayTiltAngle, closeTo(26.0, 0.001));

      await tester.ensureVisible(find.byKey(const Key('pause_highway_tilt_reset_arcade')));
      await tester.tap(find.byKey(const Key('pause_highway_tilt_reset_arcade')));
      await tester.pump();
      expect(controller.settings.highwayTiltAngle, closeTo(15.8, 0.001));

      await tester.ensureVisible(find.byKey(const Key('pause_highway_tilt_reset_default')));
      await tester.tap(find.byKey(const Key('pause_highway_tilt_reset_default')));
      await tester.pump();
      expect(controller.settings.highwayTiltAngle, closeTo(20.5, 0.001));
      expect(tester.takeException(), isNull);
    });
  });

  group('Hold & Slide strobe-free note-anchored ribbon rendering', () {
    test('computeNoteAnchoredRibbonV is time-locked, bounded, and seam-free', () {
      const texH = 128.0;

      // 1. Short/medium Hold (600ms): monotonic from head (violet/gold) to tail (coral/gold)
      final vHead = Highway3DPainter.computeNoteAnchoredRibbonV(
        sampleTimeMs: 1000.0,
        noteStartMs: 1000.0,
        noteEndMs: 1600.0,
        texHeight: texH,
        vHeadRatio: 0.91,
        vTailRatio: 0.12,
      );
      final vMid = Highway3DPainter.computeNoteAnchoredRibbonV(
        sampleTimeMs: 1300.0,
        noteStartMs: 1000.0,
        noteEndMs: 1600.0,
        texHeight: texH,
        vHeadRatio: 0.91,
        vTailRatio: 0.12,
      );
      final vTail = Highway3DPainter.computeNoteAnchoredRibbonV(
        sampleTimeMs: 1600.0,
        noteStartMs: 1000.0,
        noteEndMs: 1600.0,
        texHeight: texH,
        vHeadRatio: 0.91,
        vTailRatio: 0.12,
      );
      expect(vHead, greaterThan(vMid));
      expect(vMid, greaterThan(vTail));
      expect(vHead, lessThanOrEqualTo(texH - 0.5));
      expect(vTail, greaterThanOrEqualTo(0.5));
      // Center of note maps cleanly near golden/cyan center (~64px)
      expect(vMid, closeTo(65.9, 3.0));

      // 2. Ultra-long Hold (5000ms): C0 continuous ping-pong, NEVER exceeds [0.5, texH - 0.5]
      //    and never jumps discontinuously across 1600ms/3200ms cycle boundaries.
      double? prevV;
      for (double t = 1000.0; t <= 6000.0; t += 20.0) {
        final v = Highway3DPainter.computeNoteAnchoredRibbonV(
          sampleTimeMs: t,
          noteStartMs: 1000.0,
          noteEndMs: 6000.0,
          texHeight: texH,
          vHeadRatio: 0.85,
          vTailRatio: 0.18,
        );
        expect(v, inInclusiveRange(0.5, texH - 0.5));
        if (prevV != null) {
          // Maximum step per 20ms is ~1.1 px (zero wrap-seam jump!)
          expect((v - prevV).abs(), lessThan(2.5));
        }
        prevV = v;
      }
    });

    test('smoothRibbonEnergy prevents 1-frame touch-jitter strobe while staying deterministic on seeks', () {
      final scratch = HighwayRenderScratch();

      // First frame snaps deterministically to approaching (0.5)
      scratch.beginRibbonEnergyFrame(1000.0);
      expect(
        scratch.smoothRibbonEnergy(7, isActive: false, isDimmed: false),
        closeTo(0.5, 1e-6),
      );

      // Held across 6 frames @ 120fps (8.33ms/frame): smoothly blooms toward 1.0
      double e = 0.5;
      for (int f = 1; f <= 8; f++) {
        scratch.beginRibbonEnergyFrame(1000.0 + f * 8.33);
        e = scratch.smoothRibbonEnergy(7, isActive: true, isDimmed: false);
      }
      expect(e, greaterThan(0.85));

      // Single-frame transient drop (8.33ms jitter): energy stays > 0.78 (no flash!)
      scratch.beginRibbonEnergyFrame(1000.0 + 9 * 8.33);
      final dipped = scratch.smoothRibbonEnergy(7, isActive: false, isDimmed: true);
      expect(dipped, greaterThan(0.78));

      // Seek jump (> 180ms): snaps immediately to dimmed (0.0)
      scratch.beginRibbonEnergyFrame(2000.0);
      expect(
        scratch.smoothRibbonEnergy(7, isActive: false, isDimmed: true),
        closeTo(0.0, 1e-6),
      );
    });

    test('Textured Hold & Curved/Zigzag Slide maintain stable center-body color across consecutive frames (0 Hz strobe)', () async {
      final hasMate = Directory('E:/Game/mate/data/svo').existsSync();
      if (!hasMate) return;

      final arcadeAtlas = ArcadeTextureAtlas(
        mateRoot: 'E:/Game/mate',
        autoDetectDefaultDirs: false,
      );
      final realAtlas = NoteTextureAtlas();
      await realAtlas.loadAuthenticArcadeAssets(
        arcadeAtlas: arcadeAtlas,
        includeHighResReactionFlipbooks: false,
      );

      const chart = CompiledChart(
        musicId: 9001,
        diffIdx: 4,
        title: 'MELODINIQ STROBE REGRESSION',
        artist: 'Tester',
        constant: 15.6,
        baseBpm: 180.0,
        durationMs: 10000.0,
        totalComboWeight: 20,
        bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 180.0)],
        speedEvents: [],
        notes: [
          ChartNote(
            id: 501,
            type: NoteType.hold,
            lane: 2,
            width: 4,
            timeMs: 1000,
            endTimeMs: 1800,
          ),
          ChartNote(
            id: 502,
            type: NoteType.slideCurve,
            lane: 10,
            width: 4,
            timeMs: 1000,
            endTimeMs: 1800,
            slidePoints: [
              SlideControlPoint(timeMs: 1000, lane: 10, width: 4, isCurve: true),
              SlideControlPoint(timeMs: 1400, lane: 7, width: 4, isCurve: true),
              SlideControlPoint(timeMs: 1800, lane: 11, width: 4, isCurve: true),
            ],
          ),
        ],
      );

      final scratch = HighwayRenderScratch();
      const settings = GameplaySettings(noteSpeed: 8.0);
      const vp = Size(960, 540);
      final proj = HighwayProjection.fromSettings(
        viewportSize: vp,
        settings: settings,
      );

      // Sample the EXACT SAME physical midpoint of the Hold (t=1400ms) and Slide (t=1400ms)
      // across 5 consecutive frames (16.67ms apart) at 8.0x speed.
      // Previously (12x normToWorldZ repeat), color violently strobed pink<->gold/cyan<->violet
      // every frame (~21.3 Hz strobe!). Now each physical point keeps its smooth color!
      final holdMidSamples = <(int r, int g, int b)>[];
      final slideMidSamples = <(int r, int g, int b)>[];
      for (int f = 0; f < 5; f++) {
        final nowMs = 950.0 + f * 16.67;
        final painter = Highway3DPainter(
          chart: chart,
          snapshot: SessionSnapshot(
            nowMs: nowMs,
            score: 500000,
            maxPossibleScore: 1010000,
            combo: 50,
            maxCombo: 50,
            justiceCritical: 50,
            justice: 0,
            attack: 0,
            miss: 0,
            fastCount: 0,
            lateCount: 0,
            gaugeRatio: 0.7,
            isFullCombo: true,
            isAllJustice: true,
            recentEvents: const [],
            activeNoteIds: nowMs >= 1000.0 ? const {501, 502} : const {},
            completedNoteIds: const {},
          ),
          inputState: InputFrameState.empty,
          settings: settings,
          currentTimeMs: nowMs,
          wallTimeSec: nowMs * 0.001,
          textureAtlas: realAtlas,
          scratch: scratch,
        );
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        painter.paint(canvas, vp);
        final pic = recorder.endRecording();
        final img = await pic.toImage(vp.width.toInt(), vp.height.toInt());
        final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        pic.dispose();
        img.dispose();

        expect(scratch.lastRenderedRibbonNoteIds, containsAll(const [501, 502]));

        final zMid = proj.visualMsToZ(1400.0 - nowMs);
        final holdPt = proj.projectGround(4.0, zMid); // center of Hold lanes 2..6
        final hPx = holdPt.x.round().clamp(0, vp.width.toInt() - 1);
        final hPy = holdPt.y.round().clamp(0, vp.height.toInt() - 1);
        final hOff = (hPy * vp.width.toInt() + hPx) * 4;
        holdMidSamples.add((
          bd!.getUint8(hOff),
          bd.getUint8(hOff + 1),
          bd.getUint8(hOff + 2),
        ));

        // Sample slightly off the center spine of the Slide (lanes 7..11 -> lane 8.0)
        final slidePt = proj.projectGround(8.0, zMid);
        final sPx = slidePt.x.round().clamp(0, vp.width.toInt() - 1);
        final sPy = slidePt.y.round().clamp(0, vp.height.toInt() - 1);
        final sOff = (sPy * vp.width.toInt() + sPx) * 4;
        slideMidSamples.add((
          bd.getUint8(sOff),
          bd.getUint8(sOff + 1),
          bd.getUint8(sOff + 2),
        ));
      }

      // Across all 5 moving frames, Hold midpoint stays richly golden (R > G > B)
      // and Slide midpoint stays smoothly cyan-blue (B > R) with tiny frame-to-frame drift.
      for (int i = 0; i < holdMidSamples.length; i++) {
        final (r, g, b) = holdMidSamples[i];
        expect(r, greaterThan(140), reason: 'Hold midpoint frame $i should be warm gold');
        expect(g, greaterThan(95), reason: 'Hold midpoint frame $i should be warm gold');
        expect(r, greaterThan(b + 50), reason: 'Hold midpoint frame $i must NOT flash purple/blue');
        if (i > 0) {
          final (pr, pg, pb) = holdMidSamples[i - 1];
          expect((r - pr).abs(), lessThan(45));
          expect((g - pg).abs(), lessThan(45));
          expect((b - pb).abs(), lessThan(45));
        }

        final (sr, sg, sb) = slideMidSamples[i];
        expect(sb, greaterThan(130), reason: 'Slide midpoint frame $i should be luminous cyan');
        expect(sg, greaterThan(120), reason: 'Slide midpoint frame $i should be luminous cyan');
        expect(sb, greaterThan(sr + 30), reason: 'Slide midpoint frame $i must NOT flash magenta');
        if (i > 0) {
          final (psr, psg, psb) = slideMidSamples[i - 1];
          expect((sr - psr).abs(), lessThan(45));
          expect((sg - psg).abs(), lessThan(45));
          expect((sb - psb).abs(), lessThan(45));
        }
      }

      realAtlas.dispose();
      arcadeAtlas.dispose();
    });
  });

  group('ZeroGcQuadBatch Impeller BlendMode.dst, SVO-less fallback & flat pack root', () {
    /// Builds a minimal valid uncompressed 2x2 A8R8G8B8 DDS payload (128B header + 16B pixels).
    Uint8List buildMinimalDds2x2(int r, int g, int b, int a) {
      final out = Uint8List(128 + 16);
      final bd = ByteData.sublistView(out);
      // "DDS "
      out[0] = 0x44;
      out[1] = 0x44;
      out[2] = 0x53;
      out[3] = 0x20;
      bd.setUint32(4, 124, Endian.little); // dwSize
      bd.setUint32(8, 0x0002100F, Endian.little); // flags
      bd.setUint32(12, 2, Endian.little); // height
      bd.setUint32(16, 2, Endian.little); // width
      bd.setUint32(20, 8, Endian.little); // pitch
      // DDS_PIXELFORMAT at offset 76
      bd.setUint32(76, 32, Endian.little); // pfSize
      bd.setUint32(80, 0x41, Endian.little); // DDPF_RGB | DDPF_ALPHAPIXELS
      bd.setUint32(88, 32, Endian.little); // RGBBitCount
      bd.setUint32(92, 0x00FF0000, Endian.little); // RMask
      bd.setUint32(96, 0x0000FF00, Endian.little); // GMask
      bd.setUint32(100, 0x000000FF, Endian.little); // BMask
      bd.setUint32(104, 0xFF000000, Endian.little); // AMask
      bd.setUint32(108, 0x1000, Endian.little); // DDSCAPS_TEXTURE
      for (int i = 0; i < 4; i++) {
        final o = 128 + i * 4;
        out[o] = b;
        out[o + 1] = g;
        out[o + 2] = r;
        out[o + 3] = a;
      }
      return out;
    }

    test('ZeroGcQuadBatch.flush outputs vertex colors cleanly with default black Paint (BlendMode.dst)', () async {
      final batch = ZeroGcQuadBatch(maxQuads: 4);
      batch.addQuad(
        0, 0, 32, 0, 32, 32, 0, 32,
        const Color(0xFFFF1744).toARGB32(),
      );
      batch.addQuad(
        32, 0, 64, 0, 64, 32, 32, 32,
        const Color(0xFFFFD600).toARGB32(),
      );

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      // Default Paint() has color=0xFF000000 and shader=null; with BlendMode.dst
      // vertices.colors must NOT be blackened!
      batch.flush(canvas, Paint());
      final pic = recorder.endRecording();
      final img = await pic.toImage(64, 32);
      final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      pic.dispose();
      img.dispose();

      // Left quad center (16, 16) -> vibrant red
      final leftOff = (16 * 64 + 16) * 4;
      expect(bd!.getUint8(leftOff), greaterThan(230));
      expect(bd.getUint8(leftOff + 1), lessThan(45));
      expect(bd.getUint8(leftOff + 2), inInclusiveRange(50, 90));
      expect(bd.getUint8(leftOff + 3), 255);

      // Right quad center (48, 16) -> vibrant gold
      final rightOff = (16 * 64 + 48) * 4;
      expect(bd.getUint8(rightOff), greaterThan(230));
      expect(bd.getUint8(rightOff + 1), greaterThan(195));
      expect(bd.getUint8(rightOff + 2), lessThan(25));
      expect(bd.getUint8(rightOff + 3), 255);
    });

    test('hasAuthenticNotes == true (holdJoint only, zero SVOs) renders Tap/ExTap/Flick/Damage/Air visibly without silent drops', () async {
      final holdImg = await ArcadeDdsExtractor.rgbaToUiImage(
        _solidRgba2x2(255, 196, 40, 255),
      );
      addTearDown(holdImg.dispose);

      final atlas = NoteTextureAtlas(holdJoint: holdImg);
      addTearDown(atlas.dispose);

      // Confirm exact bug reproduction state: authentic path active, ZERO SVOs!
      expect(atlas.hasAuthenticNotes, isTrue);
      expect(atlas.resolveNoteTexture('tap', 4), isNull);
      expect(atlas.resolveNoteTexture('extap', 4), isNull);
      expect(atlas.resolveNoteTexture('flick', 4), isNull);
      expect(atlas.resolveNoteTexture('dmg', 4), isNull);
      expect(atlas.resolveNoteTexture('airup', 4), isNull);
      expect(atlas.resolveNoteTexture('airdw', 4), isNull);
      expect(atlas.resolveNoteTexture('ahact', 4), isNull);

      const settings = GameplaySettings(noteSpeed: 7.0);
      const vp = Size(960, 540);
      final proj = HighwayProjection.fromSettings(
        viewportSize: vp,
        settings: settings,
      );
      const nowMs = 1000.0;

      const emptyChart = CompiledChart(
        musicId: 9910,
        diffIdx: 3,
        title: 'EMPTY BASELINE',
        artist: 'Tester',
        constant: 12.0,
        baseBpm: 150.0,
        durationMs: 10000.0,
        totalComboWeight: 1,
        bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 150.0)],
        speedEvents: [],
        notes: [],
      );

      const notesChart = CompiledChart(
        musicId: 9911,
        diffIdx: 3,
        title: 'SVO FALLBACK ALL TYPES',
        artist: 'Tester',
        constant: 14.0,
        baseBpm: 150.0,
        durationMs: 10000.0,
        totalComboWeight: 10,
        bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 150.0)],
        speedEvents: [],
        notes: [
          // Row 1 (t=1200ms): Tap, ExTap, Flick, Damage across 16 lanes
          ChartNote(id: 1, type: NoteType.tap, lane: 0, width: 4, timeMs: 1200),
          ChartNote(id: 2, type: NoteType.exTap, lane: 4, width: 4, timeMs: 1200, isEx: true),
          ChartNote(id: 3, type: NoteType.flick, lane: 8, width: 4, timeMs: 1200, isFlick: true),
          ChartNote(id: 4, type: NoteType.damage, lane: 12, width: 4, timeMs: 1200),
          // Row 2 (t=1420ms): AirUp, AirDown, AirAction elevated cleanly above
          ChartNote(id: 5, type: NoteType.airUp, lane: 0, width: 4, timeMs: 1420, airDirection: AirDirection.up),
          ChartNote(id: 6, type: NoteType.airDown, lane: 6, width: 4, timeMs: 1420, airDirection: AirDirection.down),
          ChartNote(id: 7, type: NoteType.airAction, lane: 12, width: 4, timeMs: 1420),
          // Sustained Hold + Slide + AirHold with end caps & ribbons
          ChartNote(id: 8, type: NoteType.hold, lane: 1, width: 2, timeMs: 1550, endTimeMs: 1950),
          ChartNote(
            id: 9,
            type: NoteType.slide,
            lane: 13,
            width: 2,
            timeMs: 1550,
            endTimeMs: 1950,
            slidePoints: [
              SlideControlPoint(timeMs: 1550, lane: 13, width: 2),
              SlideControlPoint(timeMs: 1950, lane: 11, width: 2),
            ],
          ),
          ChartNote(id: 10, type: NoteType.airHold, lane: 7, width: 2, timeMs: 1550, endTimeMs: 1950),
        ],
      );

      Future<Uint8List> renderChartRgba(CompiledChart chart) async {
        final scratch = HighwayRenderScratch();
        final painter = Highway3DPainter(
          chart: chart,
          snapshot: SessionSnapshot.empty,
          inputState: InputFrameState.empty,
          settings: settings,
          currentTimeMs: nowMs,
          wallTimeSec: nowMs * 0.001,
          textureAtlas: atlas,
          scratch: scratch,
        );
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        painter.paint(canvas, vp);
        final pic = recorder.endRecording();
        final img = await pic.toImage(vp.width.toInt(), vp.height.toInt());
        final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        pic.dispose();
        img.dispose();
        return bd!.buffer.asUint8List();
      }

      final basePx = await renderChartRgba(emptyChart);
      final notePx = await renderChartRgba(notesChart);

      ({int maxDelta, int r, int g, int b, int a}) sampleBestDelta(
        double cx,
        double cy, {
        int radiusX = 12,
        int radiusY = 8,
      }) {
        int bestDelta = -1;
        int br = 0, bg = 0, bb = 0, ba = 0;
        final x0 = (cx.round() - radiusX).clamp(0, vp.width.toInt() - 1);
        final x1 = (cx.round() + radiusX).clamp(0, vp.width.toInt() - 1);
        final y0 = (cy.round() - radiusY).clamp(0, vp.height.toInt() - 1);
        final y1 = (cy.round() + radiusY).clamp(0, vp.height.toInt() - 1);
        for (int y = y0; y <= y1; y++) {
          for (int x = x0; x <= x1; x++) {
            final off = (y * vp.width.toInt() + x) * 4;
            final dr = (notePx[off] - basePx[off]).abs();
            final dg = (notePx[off + 1] - basePx[off + 1]).abs();
            final db = (notePx[off + 2] - basePx[off + 2]).abs();
            final delta = dr + dg + db;
            if (delta > bestDelta) {
              bestDelta = delta;
              br = notePx[off];
              bg = notePx[off + 1];
              bb = notePx[off + 2];
              ba = notePx[off + 3];
            }
          }
        }
        return (maxDelta: bestDelta, r: br, g: bg, b: bb, a: ba);
      }

      // 1. Ground notes at t=1200ms
      final zGround = proj.visualMsToZ(1200.0 - nowMs);
      final tapPt = proj.projectGround(2.0, zGround);
      final tapSample = sampleBestDelta(tapPt.x, tapPt.y);
      expect(tapSample.maxDelta, greaterThan(180), reason: 'Tap fallback must render vividly');
      expect(tapSample.a, 255);
      expect(tapSample.r, greaterThan(180), reason: 'Tap fallback must be crimson-red');

      final exPt = proj.projectGround(6.0, zGround);
      final exSample = sampleBestDelta(exPt.x, exPt.y);
      expect(exSample.maxDelta, greaterThan(180), reason: 'ExTap fallback must render vividly');
      expect(exSample.r, greaterThan(190), reason: 'ExTap fallback must be golden');
      expect(exSample.g, greaterThan(165), reason: 'ExTap fallback must be golden');

      final flickPt = proj.projectGround(10.0, zGround);
      final flickSample = sampleBestDelta(flickPt.x, flickPt.y);
      expect(flickSample.maxDelta, greaterThan(180), reason: 'Flick fallback must render vividly');
      expect(flickSample.b, greaterThan(170), reason: 'Flick fallback must be cyan-blue');

      final dmgPt = proj.projectGround(14.0, zGround);
      final dmgSample = sampleBestDelta(dmgPt.x, dmgPt.y);
      expect(dmgSample.maxDelta, greaterThan(120), reason: 'Damage fallback must render visibly (not transparent/black)');
      expect(dmgSample.r + dmgSample.g + dmgSample.b, greaterThan(140));

      // 2. Elevated AirUp / AirDown / AirAction at t=1420ms
      final zAir = proj.visualMsToZ(1420.0 - nowMs);
      final worldZAir = HighwayProjection.normToWorldZ(zAir);

      final airUpPt = proj.projectWorld3D(
        HighwayProjection.laneToWorldX(2.0),
        0.24,
        worldZAir,
      );
      final airUpSample = sampleBestDelta(airUpPt.x, airUpPt.y, radiusX: 14, radiusY: 14);
      expect(airUpSample.maxDelta, greaterThan(140), reason: 'AirUp fallback must render visibly');
      expect(airUpSample.g, greaterThan(140), reason: 'AirUp fallback must be neon-green');

      final airDownPt = proj.projectWorld3D(
        HighwayProjection.laneToWorldX(8.0),
        0.22,
        worldZAir,
      );
      final airDownSample = sampleBestDelta(airDownPt.x, airDownPt.y, radiusX: 14, radiusY: 14);
      expect(airDownSample.maxDelta, greaterThan(140), reason: 'AirDown fallback must render visibly');
      expect(airDownSample.b, greaterThan(130), reason: 'AirDown fallback must be magenta-violet');

      final airActPt = proj.projectWorld3D(
        HighwayProjection.laneToWorldX(14.0),
        0.30,
        worldZAir,
      );
      final airActSample = sampleBestDelta(airActPt.x, airActPt.y, radiusX: 14, radiusY: 12);
      expect(airActSample.maxDelta, greaterThan(120), reason: 'AirAction prism fallback must render visibly');
      expect(airActSample.r, greaterThan(130));
    });

    test('NoteTextureAtlas resolves flat <packsDir>/{svo,acroarts,dds,stage/stage099999} without data/ or A000/ prefixes', () async {
      // 1. Static flat-path fallback helper check
      expect(
        AuthenticStageSpriteSpecs.flatAssetFallbackPaths('data/svo/ntt_tap_04.svo'),
        const ['svo/ntt_tap_04.svo'],
      );
      expect(
        AuthenticStageSpriteSpecs.flatAssetFallbackPaths('data/acroarts/chu_count_combo.afb'),
        const ['acroarts/chu_count_combo.afb'],
      );
      expect(
        AuthenticStageSpriteSpecs.flatAssetFallbackPaths('data/dds/chu_notes_holdjoint_v10.dds'),
        const ['dds/chu_notes_holdjoint_v10.dds'],
      );
      expect(
        AuthenticStageSpriteSpecs.flatAssetFallbackPaths('data/A000/stage/stage099999/nf_99999.afb'),
        const ['stage/stage099999/nf_99999.afb', 'A000/stage/stage099999/nf_99999.afb'],
      );

      // 2. Self-contained flat-only VFS byte reader (rejects any data/ or A000/ path!)
      final fakeDdsRed = buildMinimalDds2x2(255, 40, 60, 255);
      final fakeDdsGold = buildMinimalDds2x2(255, 210, 40, 255);
      final flatAssets = <String, Uint8List>{
        'svo/ntt_tap_04.svo': fakeDdsRed,
        'svo/ntt_extap_04.svo': fakeDdsGold,
        'svo/ntt_flick_04.svo': fakeDdsRed,
        'svo/ntt_dmg_04.svo': fakeDdsRed,
        'svo/ntt_airup_04.svo': fakeDdsGold,
        'svo/chu_goalline_v10.svo': fakeDdsGold,
        'svo/chu_barline_white_v10.svo': fakeDdsGold,
        'svo/chu_notesfield_line_orange_04_v10.svo': fakeDdsGold,
        'svo/chu_notesfield_line_orange_08_v10.svo': fakeDdsGold,
        'acroarts/chu_count_combo.afb': fakeDdsGold,
        'acroarts/chu_count_score.afb': fakeDdsGold,
        'acroarts/CHU_EF_Tap_text_v10.afb': fakeDdsGold,
        'dds/chu_notes_holdjoint_v10.dds': fakeDdsGold,
        'dds/chu_notes_slidejoint_v10.dds': fakeDdsRed,
        'stage/stage099999/nf_99999.afb': fakeDdsGold,
      };
      final flatVfsAtlas = ArcadeTextureAtlas(
        autoDetectDefaultDirs: false,
        vfsByteReader: (relPath) async {
          final norm = relPath.replaceAll('\\', '/');
          // Strictly simulate flat-only store with NO data/ or A000/ prefixes
          if (norm.toLowerCase().startsWith('data/') ||
              norm.toLowerCase().startsWith('a000/')) {
            return null;
          }
          return flatAssets[norm];
        },
      );
      final flatNoteAtlas = NoteTextureAtlas();
      addTearDown(() {
        flatNoteAtlas.dispose();
        flatVfsAtlas.dispose();
      });

      await flatNoteAtlas.loadAuthenticArcadeAssets(
        arcadeAtlas: flatVfsAtlas,
        includeHighResReactionFlipbooks: false,
      );

      expect(flatNoteAtlas.hasAuthenticNotes, isTrue);
      expect(flatNoteAtlas.stageDeckFloor, isNotNull);
      expect(flatNoteAtlas.goalLine, isNotNull);
      expect(flatNoteAtlas.barLineWhite, isNotNull);
      expect(flatNoteAtlas.notesFieldLineMajor, isNotNull);
      expect(flatNoteAtlas.notesFieldLineMinor, isNotNull);
      expect(flatNoteAtlas.comboDigits, isNotNull);
      expect(flatNoteAtlas.judgeTextAtlas, isNotNull);
      expect(flatNoteAtlas.holdJoint, isNotNull);
      expect(flatNoteAtlas.slideJoint, isNotNull);
      expect(flatNoteAtlas.resolveNoteTexture('tap', 4), isNotNull);
      expect(flatNoteAtlas.resolveNoteTexture('extap', 4), isNotNull);
      expect(flatNoteAtlas.resolveNoteTexture('flick', 4), isNotNull);
      expect(flatNoteAtlas.resolveNoteTexture('dmg', 4), isNotNull);
      expect(flatNoteAtlas.resolveNoteTexture('airup', 4), isNotNull);

      // 3. Real filesystem flat <packsDir> verification (read-only copy from E:/Game/mate/data into temp dir)
      if (!Directory('E:/Game/mate/data/svo').existsSync()) return;
      final tmpPacksDir = Directory.systemTemp.createTempSync('chuni_flat_packs_');
      addTearDown(() {
        if (tmpPacksDir.existsSync()) {
          tmpPacksDir.deleteSync(recursive: true);
        }
      });

      final svoDir = Directory('${tmpPacksDir.path}/svo')..createSync(recursive: true);
      final acroDir = Directory('${tmpPacksDir.path}/acroarts')..createSync(recursive: true);
      final ddsDir = Directory('${tmpPacksDir.path}/dds')..createSync(recursive: true);
      final stageDir = Directory('${tmpPacksDir.path}/stage/stage099999')
        ..createSync(recursive: true);

      void copyIfPresent(String src, String dst) {
        final f = File(src);
        if (f.existsSync()) {
          f.copySync(dst);
        }
      }

      // Copy core SVOs into flat <packsDir>/svo/
      for (final f in const <String>[
        'chu_goalline_v10.svo',
        'chu_barline_white_v10.svo',
        'chu_notesfield_line_orange_04_v10.svo',
        'chu_notesfield_line_orange_08_v10.svo',
        'ntt_ahsdw_04.svo',
      ]) {
        copyIfPresent('E:/Game/mate/data/svo/$f', '${svoDir.path}/$f');
      }
      const familyWidths = <String, List<int>>{
        'tap': [1, 2, 4, 8, 16],
        'extap': [1, 2, 4, 5, 8, 16],
        'hold': [1, 2, 4, 8, 16],
        'holdend': [2, 4, 8],
        'slide': [1, 2, 4, 8, 16],
        'slideend': [2, 4, 8],
        'flick': [1, 2, 4, 8, 16],
        'ahtap': [2, 4, 8],
        'ahact': [2, 4, 8],
        'dmg': [2, 4, 5, 8],
        'airup': [2, 4, 8],
        'airuptilt': [2, 4, 8],
        'airdw': [2, 4, 8],
        'airdwtilt': [2, 4, 8],
      };
      for (final entry in familyWidths.entries) {
        for (final w in entry.value) {
          final ww = w.toString().padLeft(2, '0');
          final name = 'ntt_${entry.key}_$ww.svo';
          copyIfPresent('E:/Game/mate/data/svo/$name', '${svoDir.path}/$name');
        }
      }

      // Copy all 15 core Acroarts AFBs into flat <packsDir>/acroarts/
      for (final afb in const <String>[
        'chu_count_combo.afb',
        'chu_count_score.afb',
        'chu_count_border.afb',
        'CHU_EF_Tap_KeyBeam_v10.afb',
        'CHU_EF_AirBounce_KeyBeam_v10.afb',
        'CHU_EF_Tap_text_v10.afb',
        'CHU_EF_Tap_textAirAction_v10.afb',
        'CHU_EF_Tap_bomb_v10.afb',
        'CHU_EF_Tap_reaction_v10.afb',
        'CHU_EF_Flick_reaction_v10.afb',
        'CHU_EF_Flick_bomb_v10.afb',
        'CHU_EF_Slide_Keep_v10.afb',
        'chu_ef_air_bomb_01.afb',
        'chu_ef_airdown_bomb_01.afb',
        'chu_ef_exnt_nml.afb',
      ]) {
        copyIfPresent('E:/Game/mate/data/acroarts/$afb', '${acroDir.path}/$afb');
      }

      // Copy core standalone DDS into flat <packsDir>/dds/
      for (final dds in const <String>[
        'chu_notes_fieldjoint_v10.dds',
        'chu_notes_holdjoint_v10.dds',
        'chu_notes_slidejoint_v10.dds',
        'chu_notes_slidejoint_effect_v10.dds',
        'chu_notes_slide_line_v10.dds',
        'chu_notes_airhold_slidejoint_v10.dds',
        'ntt_ahline.dds',
        'ntt_ahroof.dds',
      ]) {
        copyIfPresent('E:/Game/mate/data/dds/$dds', '${ddsDir.path}/$dds');
      }

      // Copy shared stage deck into flat <packsDir>/stage/stage099999/nf_99999.afb
      copyIfPresent(
        'E:/Game/mate/data/A000/stage/stage099999/nf_99999.afb',
        '${stageDir.path}/nf_99999.afb',
      );

      // Confirm NO data/ or A000/ directories exist under tmpPacksDir
      expect(Directory('${tmpPacksDir.path}/data').existsSync(), isFalse);
      expect(Directory('${tmpPacksDir.path}/A000').existsSync(), isFalse);

      final flatDiskAtlas = ArcadeTextureAtlas(
        mateRoot: tmpPacksDir.path,
        autoDetectDefaultDirs: false,
      );
      final diskNoteAtlas = NoteTextureAtlas();
      addTearDown(() {
        diskNoteAtlas.dispose();
        flatDiskAtlas.dispose();
      });

      await diskNoteAtlas.loadAuthenticArcadeAssets(
        arcadeAtlas: flatDiskAtlas,
        stageBackgroundPath: 'stage/stage099999/CHU_UI_Stage_99999.dds',
        includeHighResReactionFlipbooks: false,
      );

      expect(diskNoteAtlas.hasAuthenticNotes, isTrue);
      // stage/stage099999/nf_99999.afb
      expect(diskNoteAtlas.stageDeckFloor, isNotNull);
      expect(diskNoteAtlas.stageSideRail, isNotNull);
      // Highway SVOs (including skyblue -> orange fallback!)
      expect(diskNoteAtlas.goalLine, isNotNull);
      expect(diskNoteAtlas.barLineWhite, isNotNull);
      expect(diskNoteAtlas.notesFieldLineMajor, isNotNull);
      expect(diskNoteAtlas.notesFieldLineMinor, isNotNull);
      expect(diskNoteAtlas.airHoldShadow, isNotNull);
      // All 14 SVO note families
      for (final fam in familyWidths.keys) {
        expect(
          diskNoteAtlas.resolveNoteTexture(fam, 4),
          isNotNull,
          reason: 'Flat <packsDir>/svo must resolve family $fam',
        );
      }
      // All 15 Acroarts AFBs
      expect(diskNoteAtlas.comboDigits, isNotNull);
      expect(diskNoteAtlas.comboLabel, isNotNull);
      expect(diskNoteAtlas.scoreDigits, isNotNull);
      expect(diskNoteAtlas.scoreComma, isNotNull);
      expect(diskNoteAtlas.borderLabels, isNotNull);
      expect(diskNoteAtlas.judgeTextAtlas, isNotNull);
      expect(diskNoteAtlas.judgeJCritHeaven, isNotNull);
      expect(diskNoteAtlas.judgeAirActionArch, isNotNull);
      expect(diskNoteAtlas.tapKeyBeam, isNotNull);
      expect(diskNoteAtlas.airBounceKeyBeam, isNotNull);
      expect(diskNoteAtlas.tapBombYellow, isNotNull);
      expect(diskNoteAtlas.tapUzuJC, isNotNull);
      expect(diskNoteAtlas.flickArrow, isNotNull);
      expect(diskNoteAtlas.flickBombStar01, isNotNull);
      expect(diskNoteAtlas.slideKeepRing, isNotNull);
      expect(diskNoteAtlas.airBombBelt, isNotNull);
      expect(diskNoteAtlas.airDownBombBelt, isNotNull);
      expect(diskNoteAtlas.exNoteAwa01, isNotNull);
      // Standalone DDS
      expect(diskNoteAtlas.holdJoint, isNotNull);
      expect(diskNoteAtlas.slideJoint, isNotNull);
      expect(diskNoteAtlas.slideLine, isNotNull);
      expect(diskNoteAtlas.airHoldSlideJoint, isNotNull);
    });
  });

  group('Multi-group SLP/SLA, exempt groups, Donkama DCM & monotone ribbon slicing', () {
    test('Unlisted SLA group scrolls at identity 1.0x and never inherits group-0 freeze', () {
      final timeline = SoflanTimeline.fromEvents(const [
        SpeedEvent(timeMs: 1000, durationMs: 2000, speedMultiplier: 0.0, hiSpeedGroup: 0),
      ]);
      // Group 0 freezes during [1000, 3000)
      expect(timeline.visualPositionMs(2500, hiSpeedGroup: 0), closeTo(1000.0, 1e-6));
      // Unlisted group 1 (e.g. 唱 ULT 2586_04 exempt notes) MUST remain 1.0x!
      expect(timeline.visualPositionMs(2500, hiSpeedGroup: 1), closeTo(2500.0, 1e-6));
      expect(
        timeline.relativeVisualMsForPoint(2500, 1500, hiSpeedGroup: 1),
        closeTo(1000.0, 1e-6),
      );
    });

    test('Donkama DCM preserves arrival Z(t;t)==0, supports overtake & reverse, and culls accurately', () {
      const chart = CompiledChart(
        musicId: 9901,
        diffIdx: 5,
        title: 'Donkama Regression',
        artist: 'Tester',
        constant: 0.0,
        durationMs: 4000,
        totalComboWeight: 3,
        bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 120)],
        speedEvents: [
          SpeedEvent(timeMs: 1200, durationMs: 300, speedMultiplier: 0.0, hiSpeedGroup: 0),
        ],
        notes: [
          ChartNote(id: 1, type: NoteType.exTap, lane: 0, width: 4, timeMs: 1900, scrollSpeed: 2.0),
          ChartNote(id: 2, type: NoteType.tap, lane: 4, width: 4, timeMs: 2000, scrollSpeed: 1.0),
          ChartNote(id: 3, type: NoteType.exTap, lane: 8, width: 4, timeMs: 2200, scrollSpeed: -1.0),
        ],
      );

      final idx = SoflanChartIndex.build(chart);
      final tl = idx.timeline;
      expect(idx.isMonotoneGroup0, isFalse);
      expect(idx.specialNoteCount, 2);

      // Exact arrival invariant Z(t; t) == 0 even combined with SFL freeze
      for (final n in chart.notes) {
        expect(
          tl.relativeVisualMsForPoint(
            n.timeMs,
            n.timeMs,
            hiSpeedGroup: n.hiSpeedGroup,
            scrollSpeed: n.scrollSpeed,
          ),
          closeTo(0.0, 1e-9),
        );
      }

      // At now = 1700ms (after the 1200..1500 freeze):
      // - note #1 (1900ms, 2.0x): rel = 2.0 * (1900 - 1700) = +400ms (FARTHER than note #2!)
      // - note #2 (2000ms, 1.0x): rel = 1.0 * (2000 - 1700) = +300ms
      // - note #3 (2200ms, -1.0x): rel = -1.0 * (2200 - 1700) = -500ms (outside [-60, +600])
      expect(
        tl.relativeVisualMsForPoint(1900, 1700, scrollSpeed: 2.0),
        closeTo(400.0, 1e-6),
      );
      expect(
        tl.relativeVisualMsForPoint(2000, 1700, scrollSpeed: 1.0),
        closeTo(300.0, 1e-6),
      );
      expect(
        tl.relativeVisualMsForPoint(2200, 1700, scrollSpeed: -1.0),
        closeTo(-500.0, 1e-6),
      );

      final vis1700 = idx.queryVisibleIndices(
        currentTimeMs: 1700.0,
        minRelativeVisualMs: -60.0,
        maxRelativeVisualMs: 600.0,
      );
      expect(vis1700, equals([0, 1]));

      // At now = 2180ms: reverse note #3 has rel = -1.0 * 20 = -20ms (INSIDE [-60, +600]!)
      final vis2180 = idx.queryVisibleIndices(
        currentTimeMs: 2180.0,
        minRelativeVisualMs: -60.0,
        maxRelativeVisualMs: 600.0,
      );
      expect(vis2180, contains(2));
    });

    test('Monotone Slice Invariant: Hold spanning negative-speed SFL renders visible interior even when both endpoints are behind camera', () {
      const chart = CompiledChart(
        musicId: 9902,
        diffIdx: 3,
        title: 'Reverse Hold Middle',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 4000,
        totalComboWeight: 4,
        bpmEvents: [BpmEvent(measure: 0, tick: 0, timeMs: 0, bpm: 120)],
        speedEvents: [
          SpeedEvent(timeMs: 1500, durationMs: 1000, speedMultiplier: -2.0, hiSpeedGroup: 0),
        ],
        notes: [
          ChartNote(
            id: 42,
            type: NoteType.hold,
            lane: 4,
            width: 4,
            timeMs: 1000.0,
            endTimeMs: 3000.0,
            tickTimesMs: [1500.0, 2000.0, 2500.0],
          ),
        ],
      );

      // At now = 1400ms:
      // - head (1000ms): rel = -400ms (behind camera!)
      // - breakpoint (1500ms): rel = +100ms (VISIBLE on highway!)
      // - tail (3000ms): Phi(3000)=1500 - 2000 + 500 = 0, Phi(1400)=1400 => rel = -1400ms (behind camera!)
      final scratch = HighwayRenderScratch();
      final painter = Highway3DPainter(
        chart: chart,
        snapshot: const SessionSnapshot(
          nowMs: 1400.0,
          score: 0,
          maxPossibleScore: 1010000,
          combo: 0,
          maxCombo: 0,
          justiceCritical: 0,
          justice: 0,
          attack: 0,
          miss: 0,
          fastCount: 0,
          lateCount: 0,
          gaugeRatio: 0.0,
          isFullCombo: true,
          isAllJustice: true,
          recentEvents: <JudgeEvent>[],
          activeNoteIds: <int>{},
          completedNoteIds: <int>{},
        ),
        inputState: InputFrameState.empty,
        settings: const GameplaySettings(noteSpeed: 7.5),
        currentTimeMs: 1400.0,
        scratch: scratch,
      );

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      painter.paint(canvas, const Size(1280, 720));
      recorder.endRecording();

      expect(
        scratch.lastRenderedRibbonNoteIds,
        contains(42),
        reason: 'Hold interior around SFL reversal breakpoint MUST remain visible even when head & tail are behind camera',
      );
    });

    test('Real corpus 0242_03 @ 10.2s/11.3s and 2717_04 @ 93.8s render with zero note pileup', () {
      final f0242 = File(r'E:\Game\mate\bin\option\A001\music\music0242\0242_03.c2s');
      if (f0242.existsSync()) {
        final chart = C2sParser.parse(f0242.readAsStringSync());
        final idx = SoflanChartIndex.build(chart);
        final proj = HighwayProjection(
          viewportSize: const Size(1280, 720),
          noteSpeed: 7.5,
        );
        final minRel = (proj.safeNearClip - 0.14) * HighwayProjection.zFar / proj.kz;
        final maxRel = proj.zCover / proj.kz;

        for (final t in const [10200.0, 11300.0]) {
          final vis = idx.queryVisibleIndices(
            currentTimeMs: t,
            minRelativeVisualMs: minRel,
            maxRelativeVisualMs: maxRel,
          );
          expect(
            vis.length,
            lessThan(80),
            reason: '0242_03 @ ${t}ms must NOT pile thousands of notes onto judge line (got ${vis.length})',
          );
          // Zero notes from measure 112 (~120s+) pulled forward to 10-11s!
          for (final i in vis) {
            expect(
              chart.notes[i].timeMs,
              lessThan(20000.0),
              reason: 'Future note ${chart.notes[i].id} @ ${chart.notes[i].timeMs}ms leaked into ${t}ms',
            );
          }
        }
      }

      final f2717 = File(r'E:\Game\mate\data\A000\music\music2717\2717_04.c2s');
      if (f2717.existsSync()) {
        final chart = C2sParser.parse(f2717.readAsStringSync());
        final idx = SoflanChartIndex.build(chart);
        expect(idx.timeline.speedAt(93800.0, hiSpeedGroup: 0), closeTo(1.0, 1e-9));

        final scratch = HighwayRenderScratch();
        final painter = Highway3DPainter(
          chart: chart,
          snapshot: const SessionSnapshot(
            nowMs: 93800.0,
            score: 0,
            maxPossibleScore: 1010000,
            combo: 0,
            maxCombo: 0,
            justiceCritical: 0,
            justice: 0,
            attack: 0,
            miss: 0,
            fastCount: 0,
            lateCount: 0,
            gaugeRatio: 0.0,
            isFullCombo: true,
            isAllJustice: true,
            recentEvents: <JudgeEvent>[],
            activeNoteIds: <int>{},
            completedNoteIds: <int>{},
          ),
          inputState: InputFrameState.empty,
          settings: const GameplaySettings(noteSpeed: 7.5),
          currentTimeMs: 93800.0,
          scratch: scratch,
        );
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        painter.paint(canvas, const Size(1280, 720));
        recorder.endRecording();
      }
    });

    test('End-to-end native chuni_core.dll FFI -> SoflanChartIndex parity on 0242_03, 2717_04, 2586_04, 2400_03', () async {
      final dll = File(r'E:\ChuniPort\dist\win-x64\chuni_core.dll');
      final mate = Directory(r'E:\Game\mate');
      if (!Platform.isWindows || !dll.existsSync() || !mate.existsSync()) return;

      final bridge = HybridChuniEngineBridge(overrideNativeLibraryPath: dll.path);
      try {
        final ver = await bridge.mount(mateRoot: mate.path);
        expect(ver.engineBackend, EngineBackendKind.nativeFfi);

        // 1. 0242_03 (Garakuta Doll Play clutter remix): zero group-0 freeze & zero pileup at 10.2s / 11.3s
        final c0242 = await bridge.loadChart(242, 3);
        expect(
          c0242.speedEvents.any((e) => e.hiSpeedGroup == 1 && e.speedMultiplier == 0.0 && e.durationMs > 90000),
          isTrue,
        );
        expect(
          c0242.speedEvents.any((e) => e.hiSpeedGroup == 0 && e.speedMultiplier == 0.0 && e.timeMs >= 9000 && e.timeMs <= 110000),
          isFalse,
        );
        final idx0242 = SoflanChartIndex.build(c0242);
        final proj = HighwayProjection(viewportSize: const Size(1280, 720), noteSpeed: 7.5);
        final minRel = (proj.safeNearClip - 0.14) * HighwayProjection.zFar / proj.kz;
        final maxRel = proj.zCover / proj.kz;
        for (final t in const [10200.0, 11300.0]) {
          final vis = idx0242.queryVisibleIndices(
            currentTimeMs: t,
            minRelativeVisualMs: minRel,
            maxRelativeVisualMs: maxRel,
          );
          expect(vis.length, lessThan(80));
          for (final i in vis) {
            expect(c0242.notes[i].timeMs, lessThan(20000.0));
          }
        }

        // 2. 2717_04 (シリウスの輝きのように ULT): multi-group SLP + split-group ALD through native FFI
        final c2717 = await bridge.loadChart(2717, 4);
        expect(c2717.speedEvents.any((e) => e.hiSpeedGroup >= 4), isTrue);
        expect(
          c2717.notes.any((n) =>
              n.isAirCrush &&
              n.slidePoints.length >= 2 &&
              n.slidePoints.first.hiSpeedGroup != n.slidePoints.last.hiSpeedGroup),
          isTrue,
        );
        final idx2717 = SoflanChartIndex.build(c2717);
        expect(idx2717.timeline.speedAt(93800.0, hiSpeedGroup: 0), closeTo(1.0, 1e-9));

        // 3. 2586_04 (唱 ULT): exempt group-1 SLA notes scroll at 1.0x while group 0 freezes
        final c2586 = await bridge.loadChart(2586, 4);
        expect(c2586.notes.any((n) => n.hiSpeedGroup == 1), isTrue);
        expect(c2586.speedEvents.any((e) => e.hiSpeedGroup == 1), isFalse);
        final idx2586 = SoflanChartIndex.build(c2586);
        expect(idx2586.timeline.visualPositionMs(50000.0, hiSpeedGroup: 1), closeTo(50000.0, 1e-6));

        // 4. 2400_03 (LAMIA): 750.0 DCM arrives via scrollSpeed without polluting speedEvents
        final c2400 = await bridge.loadChart(2400, 3);
        expect(c2400.speedEvents.any((e) => (e.speedMultiplier - 750.0).abs() < 1e-6), isFalse);
        expect(
          c2400.notes.any((n) =>
              (n.scrollSpeed - 750.0).abs() < 1e-6 ||
              n.slidePoints.any((p) => (p.scrollSpeed - 750.0).abs() < 1e-6)),
          isTrue,
        );
      } finally {
        bridge.dispose();
      }
    });
  });
}
