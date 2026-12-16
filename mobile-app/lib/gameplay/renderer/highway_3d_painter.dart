import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core_types/core_types.dart';
import 'highway_projection.dart';
import 'highway_shader_host.dart';
import 'note_texture_atlas.dart';

/// Preallocated zero-GC quad vertex batcher with 16-bit two-pass LSB Radix Sort
/// aligned with `specs/highway_3d_sync.md` Sections 3.2 & 3.4.
///
/// Key layout: `key16 = (layerId << 13) | invZ13`, where smaller `invZ13`
/// corresponds to farther depth `Z`, yielding strict back-to-front Painter's
/// Algorithm ordering with stable preservation of emission order for equal keys.
class ZeroGcQuadBatch {
  ZeroGcQuadBatch({this.maxQuads = 4096})
      : _positions = Float32List(maxQuads * 8),
        _colors = Int32List(maxQuads * 4),
        _indices = Uint16List(maxQuads * 6),
        _sortKeysA = Uint32List(maxQuads),
        _sortKeysB = Uint32List(maxQuads),
        _radixHist = Int32List(256) {
    _writeIdentityIndices(maxQuads);
  }

  final int maxQuads;
  final Float32List _positions;
  final Int32List _colors;
  final Uint16List _indices;
  final Uint32List _sortKeysA;
  final Uint32List _sortKeysB;
  final Int32List _radixHist;

  int _quadCount = 0;
  bool _needsSort = false;

  int get quadCount => _quadCount;
  bool get isEmpty => _quadCount == 0;

  void _writeIdentityIndices(int count) {
    for (int i = 0; i < count; i++) {
      final v = i * 4;
      final idx = i * 6;
      _indices[idx] = v;
      _indices[idx + 1] = v + 1;
      _indices[idx + 2] = v + 2;
      _indices[idx + 3] = v;
      _indices[idx + 4] = v + 2;
      _indices[idx + 5] = v + 3;
    }
  }

  /// Computes 16-bit composite sort key `(layerId << 13) | invZ13`.
  static int packSortKey({required int layerId, required double worldZ}) {
    final norm =
        (worldZ - HighwayProjection.zBot) /
        (HighwayProjection.zFar - HighwayProjection.zBot);
    final invZ13 = (8191 - (norm * 8191.0).floor()).clamp(0, 8191);
    return ((layerId & 0x7) << 13) | invZ13;
  }

  void reset() {
    _quadCount = 0;
    _needsSort = false;
  }

  bool addQuad(
    double x0,
    double y0,
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
    int argb, {
    int? sortKey16,
  }) {
    if (_quadCount >= maxQuads) return false;
    final p = _quadCount * 8;
    _positions[p] = x0;
    _positions[p + 1] = y0;
    _positions[p + 2] = x1;
    _positions[p + 3] = y1;
    _positions[p + 4] = x2;
    _positions[p + 5] = y2;
    _positions[p + 6] = x3;
    _positions[p + 7] = y3;

    final c = _quadCount * 4;
    _colors[c] = argb;
    _colors[c + 1] = argb;
    _colors[c + 2] = argb;
    _colors[c + 3] = argb;

    if (sortKey16 != null) {
      _sortKeysA[_quadCount] = ((sortKey16 & 0xFFFF) << 16) | _quadCount;
      _needsSort = true;
    } else {
      _sortKeysA[_quadCount] = _quadCount;
    }

    _quadCount++;
    return true;
  }

  bool addGradientQuad(
    double x0,
    double y0,
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
    int topArgb,
    int bottomArgb, {
    int? sortKey16,
  }) {
    if (_quadCount >= maxQuads) return false;
    final p = _quadCount * 8;
    _positions[p] = x0;
    _positions[p + 1] = y0;
    _positions[p + 2] = x1;
    _positions[p + 3] = y1;
    _positions[p + 4] = x2;
    _positions[p + 5] = y2;
    _positions[p + 6] = x3;
    _positions[p + 7] = y3;

    final c = _quadCount * 4;
    _colors[c] = topArgb;
    _colors[c + 1] = topArgb;
    _colors[c + 2] = bottomArgb;
    _colors[c + 3] = bottomArgb;

    if (sortKey16 != null) {
      _sortKeysA[_quadCount] = ((sortKey16 & 0xFFFF) << 16) | _quadCount;
      _needsSort = true;
    } else {
      _sortKeysA[_quadCount] = _quadCount;
    }

    _quadCount++;
    return true;
  }

  Uint32List sortIndicesInPlace() {
    final n = _quadCount;
    if (n <= 1 || !_needsSort) {
      _writeIdentityIndices(n);
      return Uint32List.sublistView(_sortKeysA, 0, n);
    }

    _radixHist.fillRange(0, 256, 0);
    for (int i = 0; i < n; i++) {
      _radixHist[(_sortKeysA[i] >>> 16) & 0xFF]++;
    }
    int sum = 0;
    for (int b = 0; b < 256; b++) {
      final c = _radixHist[b];
      _radixHist[b] = sum;
      sum += c;
    }
    for (int i = 0; i < n; i++) {
      final v = _sortKeysA[i];
      final bucket = (v >>> 16) & 0xFF;
      _sortKeysB[_radixHist[bucket]++] = v;
    }

    _radixHist.fillRange(0, 256, 0);
    for (int i = 0; i < n; i++) {
      _radixHist[(_sortKeysB[i] >>> 24) & 0xFF]++;
    }
    sum = 0;
    for (int b = 0; b < 256; b++) {
      final c = _radixHist[b];
      _radixHist[b] = sum;
      sum += c;
    }
    for (int i = 0; i < n; i++) {
      final v = _sortKeysB[i];
      final bucket = (v >>> 24) & 0xFF;
      _sortKeysA[_radixHist[bucket]++] = v;
    }

    for (int i = 0; i < n; i++) {
      final q = _sortKeysA[i] & 0xFFFF;
      final v = q * 4;
      final idx = i * 6;
      _indices[idx] = v;
      _indices[idx + 1] = v + 1;
      _indices[idx + 2] = v + 2;
      _indices[idx + 3] = v;
      _indices[idx + 4] = v + 2;
      _indices[idx + 5] = v + 3;
    }

    return Uint32List.sublistView(_sortKeysA, 0, n);
  }

  void flush(Canvas canvas, Paint paint) {
    if (_quadCount == 0) return;
    if (_needsSort) {
      sortIndicesInPlace();
    } else {
      _writeIdentityIndices(_quadCount);
    }

    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_positions, 0, _quadCount * 8),
      colors: Int32List.sublistView(_colors, 0, _quadCount * 4),
      indices: Uint16List.sublistView(_indices, 0, _quadCount * 6),
    );
    canvas.drawVertices(vertices, BlendMode.srcOver, paint);
    _quadCount = 0;
    _needsSort = false;
  }
}

/// Per-frame telemetry record for a judge popup actually painted onto the
/// 3D highway canvas (used for deterministic verification & layout assertions).
class PaintedJudgePopupTelemetry {
  const PaintedJudgePopupTelemetry({
    required this.noteId,
    required this.kind,
    required this.x,
    required this.y,
    required this.scale,
    required this.alpha,
    required this.showFast,
    required this.showLate,
    required this.usedSprite,
  });

  final int noteId;
  final JudgeKind kind;
  final double x;
  final double y;
  final double scale;
  final double alpha;
  final bool showFast;
  final bool showLate;
  final bool usedSprite;
}

/// Reusable scratch pool shared across frames by [Highway3DPainter].
///
/// Caches `ImageShader` handles, preallocated vertex arrays, combo bounce state,
/// per-lane KeyBeam envelopes, and Soflan indices for zero-GC 120fps repaints.
class HighwayRenderScratch {
  HighwayRenderScratch() {
    _judgePainters = {
      JudgeKind.justiceCritical: _buildJudgePainter(
        'JUSTICE CRITICAL',
        ChuniColors.judgeJCrit,
      ),
      JudgeKind.justice: _buildJudgePainter(
        'JUSTICE',
        ChuniColors.judgeJustice,
      ),
      JudgeKind.attack: _buildJudgePainter(
        'ATTACK',
        ChuniColors.judgeAttack,
      ),
      JudgeKind.miss: _buildJudgePainter(
        'MISS',
        ChuniColors.judgeMiss,
      ),
    };
  }

  static final Float64List _identityMat4 = Float64List.fromList(const <double>[
    1, 0, 0, 0,
    0, 1, 0, 0,
    0, 0, 1, 0,
    0, 0, 0, 1,
  ]);

  final ZeroGcQuadBatch bgBatch = ZeroGcQuadBatch(maxQuads: 512);
  final ZeroGcQuadBatch unifiedNoteBatch = ZeroGcQuadBatch(maxQuads: 4096);
  final ZeroGcQuadBatch fxBatch = ZeroGcQuadBatch(maxQuads: 1024);

  final Paint vertexPaint = Paint()..isAntiAlias = true;
  final Paint fillPaint = Paint()
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;
  final Paint strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..isAntiAlias = true
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final Paint shaderPaint = Paint();
  final Paint fxShaderPaint = Paint()..blendMode = BlendMode.plus;
  final Paint texturePaint = Paint()
    ..isAntiAlias = true
    ..filterQuality = FilterQuality.medium;
  final Paint texturedQuadPaint = Paint()
    ..isAntiAlias = true
    ..filterQuality = FilterQuality.medium;
  final Path scratchPath = Path();

  // Preallocated textured quad / 6-vertex chevron buffers (zero per-note GC).
  final Float32List quadPos = Float32List(8);
  final Float32List quadUv = Float32List(8);
  final Int32List quadCol = Int32List(4);
  final Uint16List quadIdx = Uint16List.fromList(const <int>[0, 1, 2, 0, 2, 3]);

  final Float32List chevPos = Float32List(12);
  final Float32List chevUv = Float32List(12);
  final Int32List chevCol = Int32List(6);
  final Uint16List chevIdx = Uint16List.fromList(
    const <int>[0, 1, 4, 0, 4, 3, 1, 2, 5, 1, 5, 4],
  );

  // Reusable visible note buckets for back-to-front authentic textured rendering.
  final List<ChartNote> visRibbons = <ChartNote>[];
  final List<ChartNote> visGroundNotes = <ChartNote>[];
  final List<ChartNote> visAirHolds = <ChartNote>[];
  final List<ChartNote> visVolumetricAir = <ChartNote>[];

  // Lightweight per-frame long-note & judge-popup render telemetry (zero GC).
  final Set<int> lastRenderedRibbonNoteIds = <int>{};
  final Set<int> lastActiveRibbonNoteIds = <int>{};
  final Set<int> lastDimmedRibbonNoteIds = <int>{};
  final Map<int, ({double zNorm, double lane, double width})>
      lastRibbonLeadingEdge =
      <int, ({double zNorm, double lane, double width})>{};
  final List<JudgeEvent> recentEventsBuffer = <JudgeEvent>[];
  final List<PaintedJudgePopupTelemetry> lastPaintedJudgePopups =
      <PaintedJudgePopupTelemetry>[];
  String lastPaintedFieldInfoKind = '';
  String lastPaintedFieldInfoValue = '';
  double _lastEventFrameTimeMs = -99999.0;

  /// Merges incoming per-frame or buffered [JudgeEvent]s into a persistent
  /// rolling 650ms buffer so single-frame `step()` snapshots NEVER drop judge
  /// popups, starbursts, or KeyBeam impulses on the next frame.
  void ingestRecentEvents(List<JudgeEvent> incoming, double currentTimeMs) {
    if (_lastEventFrameTimeMs > -90000.0 &&
        currentTimeMs < _lastEventFrameTimeMs - 200.0) {
      recentEventsBuffer.clear();
    }
    _lastEventFrameTimeMs = currentTimeMs;

    for (int i = 0; i < incoming.length; i++) {
      final ev = incoming[i];
      // Clamp slightly-future event timestamps (e.g. negative judgeOffsetMs or
      // early Rust note.timeMs) to the current render clock so age >= 0.
      final effTimeMs =
          ev.timeMs > currentTimeMs ? currentTimeMs : ev.timeMs;
      final age = currentTimeMs - effTimeMs;
      if (age > 650.0) continue;

      bool duplicate = false;
      for (int j = recentEventsBuffer.length - 1; j >= 0; j--) {
        final existing = recentEventsBuffer[j];
        if (existing.noteId == ev.noteId &&
            existing.kind == ev.kind &&
            existing.lane == ev.lane &&
            existing.width == ev.width &&
            existing.isAir == ev.isAir &&
            (existing.timeMs - effTimeMs).abs() < 40.0) {
          duplicate = true;
          break;
        }
      }
      if (!duplicate) {
        recentEventsBuffer.add(
          effTimeMs == ev.timeMs ? ev : ev.copyWith(timeMs: effTimeMs),
        );
      }
    }

    recentEventsBuffer.removeWhere((ev) {
      final age = currentTimeMs - ev.timeMs;
      return age < -50.0 || age > 650.0;
    });
    if (recentEventsBuffer.length > 64) {
      recentEventsBuffer.removeRange(0, recentEventsBuffer.length - 64);
    }
  }

  // Cached `ui.ImageShader` instances keyed by image identity (clamp vs repeatY).
  final Map<ui.Image, ui.ImageShader> _clampShaders = <ui.Image, ui.ImageShader>{};
  final Map<ui.Image, ui.ImageShader> _repeatYShaders = <ui.Image, ui.ImageShader>{};

  // Combo bounce tracking across frames.
  int lastComboValue = 0;
  double lastComboBumpTimeMs = -9999.0;

  // Per-lane KeyBeam sustain/release envelope state.
  int prevLaneMask16 = 0;
  final Float64List lanePressStartMs = Float64List(16);
  final Float64List laneReleaseMs = Float64List(16)..fillRange(0, 16, -9999.0);

  CompiledChart? _cachedChart;
  SoflanChartIndex? _cachedChartIndex;
  late final Map<JudgeKind, TextPainter> _judgePainters;
  String _lastDeltaLabel = '';
  Color _lastDeltaColor = Colors.white;
  TextPainter? _deltaPainter;

  ui.ImageShader shaderFor(ui.Image image, {bool repeatY = false}) {
    final cache = repeatY ? _repeatYShaders : _clampShaders;
    if (cache.length > 220) {
      cache.clear();
    }
    return cache.putIfAbsent(
      image,
      () => ui.ImageShader(
        image,
        TileMode.clamp,
        repeatY ? TileMode.repeated : TileMode.clamp,
        _identityMat4,
        filterQuality: FilterQuality.medium,
      ),
    );
  }

  SoflanChartIndex chartIndexFor(CompiledChart chart) {
    if (!identical(_cachedChart, chart) || _cachedChartIndex == null) {
      _cachedChart = chart;
      _cachedChartIndex = SoflanChartIndex.build(chart);
    }
    return _cachedChartIndex!;
  }

  SoflanTimeline timelineFor(CompiledChart chart) =>
      chartIndexFor(chart).timeline;

  TextPainter judgePainterFor(JudgeKind kind) => _judgePainters[kind]!;

  TextPainter deltaPainterFor(String label, Color color) {
    if (_deltaPainter != null &&
        _lastDeltaLabel == label &&
        _lastDeltaColor == color) {
      return _deltaPainter!;
    }
    _lastDeltaLabel = label;
    _lastDeltaColor = color;
    _deltaPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: color,
          fontSize: 13,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.9,
          shadows: const [
            Shadow(color: Colors.black, blurRadius: 4, offset: Offset(0, 1)),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    return _deltaPainter!;
  }

  static TextPainter _buildJudgePainter(String text, Color color) {
    return TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 22,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.6,
          shadows: [
            Shadow(color: color.withValues(alpha: 0.75), blurRadius: 12),
            const Shadow(
              color: Colors.black,
              blurRadius: 4,
              offset: Offset(0, 2),
            ),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  }
}

/// High-performance 120fps 16-Track 3D CHUNITHM X-VERSE Authentic Stage, Note,
/// Bitmap Combo, Judge Art & Additive FX Painter strictly aligned with
/// `specs/authentic_stage_fx.md` and `specs/highway_3d_sync.md`.
class Highway3DPainter extends CustomPainter {
  Highway3DPainter({
    required this.chart,
    required this.snapshot,
    required this.inputState,
    required this.settings,
    required this.currentTimeMs,
    this.shaderHost,
    this.textureAtlas,
    HighwayRenderScratch? scratch,
    this.wallTimeSec = 0.0,
    super.repaint,
  }) : scratch = scratch ?? HighwayRenderScratch();

  final CompiledChart chart;
  final SessionSnapshot snapshot;
  final InputFrameState inputState;
  final GameplaySettings settings;
  final double currentTimeMs;
  final HighwayShaderHost? shaderHost;
  final NoteTextureAtlas? textureAtlas;
  final HighwayRenderScratch scratch;
  final double wallTimeSec;

  // Painter's Algorithm layer IDs (`specs/highway_3d_sync.md` Section 3.4)
  static const int _layerRibbons = 0;
  static const int _layerGroundNotes = 2;
  static const int _layerAirCurtains = 3;
  static const int _layerVolumetricAir = 4;
  static const int _layerJudgeLocks = 5;

  // Effect timing windows (ms) per `specs/authentic_stage_fx.md`
  static const double _keyBeamReleaseMs = 140.0;
  static const double _judgePopupLifetimeMs = 400.0;
  static const double _crossFlareDurationMs = 180.0;
  static const double _tapReactionJcMs = 467.0;
  static const double _tapReactionOtherMs = 417.0;
  static const double _hitColumnDurationMs = 240.0;
  static const double _exBurstDurationMs = 340.0;

  double get _timeSec => wallTimeSec > 0 ? wallTimeSec : currentTimeMs * 0.001;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 1.0 || size.height <= 1.0) return;

    final proj = HighwayProjection.fromSettings(
      viewportSize: size,
      settings: settings,
    );
    final chartIdx = scratch.chartIndexFor(chart);
    final timeline = chartIdx.timeline;
    final nowVisualMs = timeline.visualPositionMs(currentTimeMs);
    final laneMask16 = HighwayProjection.laneMask16FromSlider32(
      inputState.sliderMask32,
    );
    scratch.ingestRecentEvents(snapshot.recentEvents, currentTimeMs);
    final judgePulse = _computeJudgePulse();
    _updateFrameTrackingState(laneMask16);

    final atlas = textureAtlas;
    final hasAuthenticStage = atlas != null &&
        (atlas.stageBackground != null ||
            atlas.stageDeckFloor != null ||
            atlas.hasAuthenticNotes);

    // -------------------------------------------------------------------------
    // PASS 1: Authentic Stage Backdrop (`A000/stage`), 3D Highway Floor,
    // Side Rails, Stage-Colored Lane Dividers, Barlines & Ground Track Cover
    // -------------------------------------------------------------------------
    bool usedShader = false;
    if (hasAuthenticStage) {
      _paintAuthenticStageAndHighwayPass1(
        canvas,
        size,
        proj,
        nowVisualMs,
        atlas,
        judgePulse,
      );
    } else {
      usedShader = _paintHighwayShaderPass1(
        canvas,
        size,
        proj,
        nowVisualMs,
        laneMask16,
      );
      if (!usedShader) {
        _paintHighwayFallbackPass1(
          canvas,
          size,
          proj,
          nowVisualMs,
          laneMask16,
          judgePulse,
        );
      }
    }

    // -------------------------------------------------------------------------
    // PASS 1.5: Authentic CHUNITHM Center-Lane Field Info (`フィールド情報`):
    // COMBO (`chu_count_combo.afb`), SSS+/SSS Border (`chu_count_border.afb`),
    // Live Judge Counts (`JC/J/A/M`), or OFF — drawn ABOVE highway deck and
    // BELOW approaching 3D notes!
    // -------------------------------------------------------------------------
    _paintCenterFieldInfo(canvas, size, proj, atlas);

    // -------------------------------------------------------------------------
    // PASS 1.8: Perspective `chu_goalline_v10.svo` Golden Judgment Line
    // -------------------------------------------------------------------------
    _paintAuthenticGoalLine(canvas, proj, atlas, judgePulse);

    // -------------------------------------------------------------------------
    // PASS 1.9: 16-Lane Additive Vertical `KeyBeam` (`CHU_EF_Tap_KeyBeam_v10.afb`)
    // -------------------------------------------------------------------------
    _paintAuthenticKeyBeams(canvas, proj, laneMask16, atlas);

    // -------------------------------------------------------------------------
    // PASS 2: 100% Authentic Textured 3D Notes (or headless unit-test fallback)
    // -------------------------------------------------------------------------
    scratch.lastRenderedRibbonNoteIds.clear();
    scratch.lastActiveRibbonNoteIds.clear();
    scratch.lastDimmedRibbonNoteIds.clear();
    scratch.lastRibbonLeadingEdge.clear();
    if (atlas != null && atlas.hasAuthenticNotes) {
      _paintAuthenticNotesPass2(canvas, proj, chartIdx, timeline, atlas);
    } else {
      final batch = scratch.unifiedNoteBatch..reset();
      _emitAllNotesToSortedBatch(batch, proj, chartIdx, timeline);
      batch.flush(canvas, scratch.vertexPaint);
      _paintNoteDetailAccents(canvas, proj, chartIdx, timeline);
    }

    // -------------------------------------------------------------------------
    // PASS 3: Additive Hit Starbursts, Cross-Flares, Continuous Slide/Hold
    // Sparks, Elevated Air Bursts & Authentic Judge Art Popups
    // -------------------------------------------------------------------------
    _paintAuthenticHitFxPass3(
      canvas,
      size,
      proj,
      timeline,
      nowVisualMs,
      laneMask16,
      judgePulse,
      atlas,
      usedShader: usedShader,
    );

    _paintAuthenticJudgePopups(canvas, size, proj, atlas);
  }

  void _updateFrameTrackingState(int laneMask16) {
    if (snapshot.combo != scratch.lastComboValue) {
      if (snapshot.combo > scratch.lastComboValue) {
        scratch.lastComboBumpTimeMs = currentTimeMs;
      }
      scratch.lastComboValue = snapshot.combo;
    }

    final prev = scratch.prevLaneMask16;
    for (int k = 0; k < 16; k++) {
      final bit = 1 << k;
      final nowOn = (laneMask16 & bit) != 0;
      final wasOn = (prev & bit) != 0;
      if (nowOn && !wasOn) {
        scratch.lanePressStartMs[k] = currentTimeMs;
      } else if (!nowOn && wasOn) {
        scratch.laneReleaseMs[k] = currentTimeMs;
      }
    }
    scratch.prevLaneMask16 = laneMask16;
  }

  double _computeJudgePulse() {
    double best = 0.0;
    final events = scratch.recentEventsBuffer;
    for (int i = events.length - 1; i >= 0; i--) {
      final ev = events[i];
      final age = currentTimeMs - ev.timeMs;
      if (age >= 0 && age <= 180.0 && ev.kind != JudgeKind.miss) {
        final strength = (1.0 - age / 180.0).clamp(0.0, 1.0);
        if (strength > best) best = strength;
      }
    }
    return best;
  }

  // ===========================================================================
  // Textured Perspective Quad & 6-Vertex Chevron Helpers (Zero-GC)
  // ===========================================================================

  void _drawTexturedQuad(
    Canvas canvas,
    ui.Image image,
    Rect srcRect,
    double x0,
    double y0,
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3, {
    int argb = 0xFFFFFFFF,
    int? bottomArgb,
    BlendMode blendMode = BlendMode.srcOver,
    bool repeatY = false,
  }) {
    final pos = scratch.quadPos;
    pos[0] = x0;
    pos[1] = y0;
    pos[2] = x1;
    pos[3] = y1;
    pos[4] = x2;
    pos[5] = y2;
    pos[6] = x3;
    pos[7] = y3;

    final uv = scratch.quadUv;
    uv[0] = srcRect.left;
    uv[1] = srcRect.top;
    uv[2] = srcRect.right;
    uv[3] = srcRect.top;
    uv[4] = srcRect.right;
    uv[5] = srcRect.bottom;
    uv[6] = srcRect.left;
    uv[7] = srcRect.bottom;

    final col = scratch.quadCol;
    final bCol = bottomArgb ?? argb;
    col[0] = argb;
    col[1] = argb;
    col[2] = bCol;
    col[3] = bCol;

    final paint = scratch.texturedQuadPaint
      ..shader = scratch.shaderFor(image, repeatY: repeatY)
      ..blendMode = blendMode
      ..color = const Color(0xFFFFFFFF)
      ..colorFilter = null;

    final verts = ui.Vertices.raw(
      ui.VertexMode.triangles,
      pos,
      textureCoordinates: uv,
      colors: col,
      indices: scratch.quadIdx,
    );
    canvas.drawVertices(verts, BlendMode.modulate, paint);
  }

  void _drawTexturedChevronBillboard(
    Canvas canvas,
    ui.Image image,
    Rect srcRect, {
    required ProjectedPoint topLeft,
    required ProjectedPoint topApex,
    required ProjectedPoint topRight,
    required ProjectedPoint botLeft,
    required ProjectedPoint botApex,
    required ProjectedPoint botRight,
    int argb = 0xFFFFFFFF,
    BlendMode blendMode = BlendMode.srcOver,
  }) {
    final pos = scratch.chevPos;
    pos[0] = topLeft.x;
    pos[1] = topLeft.y;
    pos[2] = topApex.x;
    pos[3] = topApex.y;
    pos[4] = topRight.x;
    pos[5] = topRight.y;
    pos[6] = botLeft.x;
    pos[7] = botLeft.y;
    pos[8] = botApex.x;
    pos[9] = botApex.y;
    pos[10] = botRight.x;
    pos[11] = botRight.y;

    final midU = (srcRect.left + srcRect.right) * 0.5;
    final uv = scratch.chevUv;
    uv[0] = srcRect.left;
    uv[1] = srcRect.top;
    uv[2] = midU;
    uv[3] = srcRect.top;
    uv[4] = srcRect.right;
    uv[5] = srcRect.top;
    uv[6] = srcRect.left;
    uv[7] = srcRect.bottom;
    uv[8] = midU;
    uv[9] = srcRect.bottom;
    uv[10] = srcRect.right;
    uv[11] = srcRect.bottom;

    final col = scratch.chevCol;
    for (int i = 0; i < 6; i++) {
      col[i] = argb;
    }

    final paint = scratch.texturedQuadPaint
      ..shader = scratch.shaderFor(image)
      ..blendMode = blendMode
      ..color = const Color(0xFFFFFFFF)
      ..colorFilter = null;

    final verts = ui.Vertices.raw(
      ui.VertexMode.triangles,
      pos,
      textureCoordinates: uv,
      colors: col,
      indices: scratch.chevIdx,
    );
    canvas.drawVertices(verts, BlendMode.modulate, paint);
  }

  // ===========================================================================
  // PASS 1: Authentic Stage Backdrop, Translucent 3D Highway Deck & Rails
  // ===========================================================================

  void _paintAuthenticStageAndHighwayPass1(
    Canvas canvas,
    Size size,
    HighwayProjection proj,
    double nowVisualMs,
    NoteTextureAtlas atlas,
    double judgePulse,
  ) {
    final rect = Offset.zero & size;

    // 1. Full-bleed authentic A000/stage backdrop (`CHU_UI_Stage_99999.dds` etc.)
    // with gentle 1.02x breathing scale so the bright arcade stage shines on
    // left, right, and horizon!
    final stageBg = atlas.stageBackground;
    if (stageBg != null) {
      final breath = 1.02 + 0.008 * math.sin(_timeSec * 0.7);
      final dstW = size.width * breath;
      final dstH = size.height * breath;
      final dst = Rect.fromCenter(
        center: Offset(size.width * 0.5, size.height * 0.48),
        width: dstW,
        height: dstH,
      );
      _drawCoverImage(
        canvas,
        stageBg,
        dst,
        alpha: 1.0,
        blendMode: BlendMode.srcOver,
      );
    } else {
      scratch.fillPaint
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0xFF1A3568),
            Color(0xFF285598),
            Color(0xFF132244),
          ],
        ).createShader(rect)
        ..blendMode = BlendMode.srcOver;
      canvas.drawRect(rect, scratch.fillPaint);
      scratch.fillPaint.shader = null;
    }

    // 2. Animated `st_*.afb` rotating stage rings at horizon (`BlendMode.plus`)
    if (atlas.stageRing0 != null) {
      final ring = atlas.stageRing0!;
      final rSize = math.min(size.width, size.height) * 0.56;
      canvas.save();
      canvas.translate(proj.centerX, proj.vanishingY + size.height * 0.06);
      canvas.rotate(_timeSec * 0.16);
      scratch.texturePaint
        ..color = Color.fromRGBO(255, 240, 170, 0.24 + 0.08 * judgePulse)
        ..blendMode = BlendMode.plus
        ..colorFilter = null;
      canvas.drawImageRect(
        ring,
        Rect.fromLTWH(0, 0, ring.width.toDouble(), ring.height.toDouble()),
        Rect.fromCenter(center: Offset.zero, width: rSize, height: rSize),
        scratch.texturePaint,
      );
      canvas.restore();
    }
    if (atlas.stageRing1 != null) {
      final ring1 = atlas.stageRing1!;
      final rSize = math.min(size.width, size.height) * 0.40;
      canvas.save();
      canvas.translate(proj.centerX, proj.vanishingY + size.height * 0.06);
      canvas.rotate(-_timeSec * 0.22);
      scratch.texturePaint
        ..color = const Color.fromRGBO(160, 235, 255, 0.18)
        ..blendMode = BlendMode.plus
        ..colorFilter = null;
      canvas.drawImageRect(
        ring1,
        Rect.fromLTWH(0, 0, ring1.width.toDouble(), ring1.height.toDouble()),
        Rect.fromCenter(center: Offset.zero, width: rSize, height: rSize),
        scratch.texturePaint,
      );
      canvas.restore();
    }

    // 3. Translucent 3D Highway Deck Trapezoid (keeps outer stage vivid!)
    final zNear = proj.safeNearClip;
    const zFar = 1.0;

    final deckTopL = proj.projectGround(0.0, zFar);
    final deckTopR = proj.projectGround(16.0, zFar);
    final deckBotR = proj.projectGround(16.0, zNear);
    final deckBotL = proj.projectGround(0.0, zNear);

    final deckPath = scratch.scratchPath
      ..reset()
      ..moveTo(deckTopL.x, deckTopL.y)
      ..lineTo(deckTopR.x, deckTopR.y)
      ..lineTo(deckBotR.x, deckBotR.y)
      ..lineTo(deckBotL.x, deckBotL.y)
      ..close();

    // Dark translucent smoked-glass backing STRICTLY inside highway lanes 0..16
    scratch.fillPaint
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          const Color(0x9E0B1020),
          const Color(0xC2090E1C),
          const Color(0xCC0D1324),
        ],
      ).createShader(
        Rect.fromLTRB(deckBotL.x, deckTopL.y, deckBotR.x, deckBotL.y),
      )
      ..blendMode = BlendMode.srcOver;
    canvas.drawPath(deckPath, scratch.fillPaint);
    scratch.fillPaint.shader = null;

    // Textured `nf_*.afb` deck floor (`512x1024`) projected in 6 perspective strips
    final deckImg = atlas.stageDeckFloor;
    if (deckImg != null) {
      const strips = 6;
      final imgW = deckImg.width.toDouble();
      final imgH = deckImg.height.toDouble();
      for (int s = 0; s < strips; s++) {
        final t0 = s / strips;
        final t1 = (s + 1) / strips;
        final za = zNear + (zFar - zNear) * t0;
        final zb = zNear + (zFar - zNear) * t1;
        final pAL = proj.projectGround(0.0, za);
        final pAR = proj.projectGround(16.0, za);
        final pBL = proj.projectGround(0.0, zb);
        final pBR = proj.projectGround(16.0, zb);
        final vTop = (1.0 - t1) * imgH;
        final vBot = (1.0 - t0) * imgH;
        _drawTexturedQuad(
          canvas,
          deckImg,
          Rect.fromLTRB(0, vTop, imgW, vBot),
          pBL.x,
          pBL.y,
          pBR.x,
          pBR.y,
          pAR.x,
          pAR.y,
          pAL.x,
          pAL.y,
          argb: 0xCCFFFFFF,
          blendMode: BlendMode.srcOver,
        );
      }
    }

    // 4. Flanking Golden Metallic Side Rails (`nf_*.afb` DDS[2], `32x512`)
    final railImg = atlas.stageSideRail;
    if (railImg != null) {
      final railRect = Rect.fromLTWH(
        0,
        0,
        railImg.width.toDouble(),
        railImg.height.toDouble(),
      );
      const railSpanL = 0.48;
      // Left rail: [-0.48 .. 0.0]
      final lTL = proj.projectGround(-railSpanL, zFar);
      final lTR = proj.projectGround(0.0, zFar);
      final lBR = proj.projectGround(0.0, zNear);
      final lBL = proj.projectGround(-railSpanL, zNear);
      _drawTexturedQuad(
        canvas,
        railImg,
        railRect,
        lTL.x,
        lTL.y,
        lTR.x,
        lTR.y,
        lBR.x,
        lBR.y,
        lBL.x,
        lBL.y,
        argb: 0xF2FFFFFF,
      );
      // Right rail: [16.0 .. 16.48] (mirrored UV horizontally)
      final rTL = proj.projectGround(16.0, zFar);
      final rTR = proj.projectGround(16.0 + railSpanL, zFar);
      final rBR = proj.projectGround(16.0 + railSpanL, zNear);
      final rBL = proj.projectGround(16.0, zNear);
      _drawTexturedQuad(
        canvas,
        railImg,
        Rect.fromLTRB(railRect.right, railRect.top, railRect.left, railRect.bottom),
        rTL.x,
        rTL.y,
        rTR.x,
        rTR.y,
        rBR.x,
        rBR.y,
        rBL.x,
        rBL.y,
        argb: 0xF2FFFFFF,
      );
    }

    // 5. Stage-colored 16-lane highway dividers (`chu_notesfield_line_<color>_*`)
    final lineColor = _stageLineColorValue(atlas.stageLineColor);
    final majorTex = atlas.notesFieldLineMajor;
    final minorTex = atlas.notesFieldLineMinor;

    for (int i = 0; i <= HighwayProjection.laneCount; i++) {
      final isEdge = i == 0 || i == HighwayProjection.laneCount;
      final isMajor = (i % 4) == 0;
      final isOctave = (i % 2) == 0;

      if (majorTex != null && (isEdge || isMajor)) {
        final halfW = isEdge ? 0.16 : 0.10;
        final tl = proj.projectGround(i - halfW, zFar);
        final tr = proj.projectGround(i + halfW, zFar);
        final br = proj.projectGround(i + halfW, zNear);
        final bl = proj.projectGround(i - halfW, zNear);
        _drawTexturedQuad(
          canvas,
          majorTex,
          Rect.fromLTRB(26, 0, 38, majorTex.height.toDouble()),
          tl.x,
          tl.y,
          tr.x,
          tr.y,
          br.x,
          br.y,
          bl.x,
          bl.y,
          argb: isEdge ? 0xE6FFFFFF : 0xB8FFFFFF,
          blendMode: BlendMode.plus,
        );
      } else if (minorTex != null && isOctave) {
        const halfW = 0.06;
        final tl = proj.projectGround(i - halfW, zFar);
        final tr = proj.projectGround(i + halfW, zFar);
        final br = proj.projectGround(i + halfW, zNear);
        final bl = proj.projectGround(i - halfW, zNear);
        _drawTexturedQuad(
          canvas,
          minorTex,
          Rect.fromLTRB(4, 1, 12, minorTex.height.toDouble()),
          tl.x,
          tl.y,
          tr.x,
          tr.y,
          br.x,
          br.y,
          bl.x,
          bl.y,
          argb: 0x70FFFFFF,
          blendMode: BlendMode.plus,
        );
      } else {
        final top = proj.projectGround(i.toDouble(), zFar);
        final bot = proj.projectGround(i.toDouble(), zNear);
        scratch.strokePaint
          ..color = lineColor.withValues(
            alpha: isEdge
                ? 0.90
                : isMajor
                    ? 0.52
                    : isOctave
                        ? 0.30
                        : 0.14,
          )
          ..strokeWidth = isEdge
              ? 2.4
              : isMajor
                  ? 1.5
                  : 0.85;
        canvas.drawLine(top.offset, bot.offset, scratch.strokePaint);
      }
    }

    // 6. Scrolling Measure Barlines (`chu_barline_white_v10.svo` `64x8`)
    final bpm = chart.baseBpm > 1.0 ? chart.baseBpm : 120.0;
    final msPerBeat = 60000.0 / bpm;
    final firstBeatIndex = (nowVisualMs / msPerBeat).floor();
    final maxBeatsAhead = (proj.visibleDurationMs / msPerBeat).ceil() + 2;
    final barTex = atlas.barLineWhite;

    for (int b = firstBeatIndex; b <= firstBeatIndex + maxBeatsAhead; b++) {
      final isMeasure = (b % 4) == 0;
      if (!isMeasure && (b % 2) != 0) continue; // crisp measure + half-measure grid
      final beatVisualMs = b * msPerBeat;
      final z = proj.visualMsToZ(beatVisualMs - nowVisualMs);
      if (z < 0.0 || z > proj.maxVisibleZ) continue;

      final alpha = (1.0 - z * 0.68).clamp(0.15, 1.0);
      if (barTex != null && isMeasure) {
        final dz = 0.0045;
        final tl = proj.projectGround(0.0, math.min(1.0, z + dz));
        final tr = proj.projectGround(16.0, math.min(1.0, z + dz));
        final br = proj.projectGround(16.0, math.max(zNear, z - dz));
        final bl = proj.projectGround(0.0, math.max(zNear, z - dz));
        final aByte = (alpha * 225).round().clamp(0, 255);
        _drawTexturedQuad(
          canvas,
          barTex,
          Rect.fromLTWH(0, 0, barTex.width.toDouble(), barTex.height.toDouble()),
          tl.x,
          tl.y,
          tr.x,
          tr.y,
          br.x,
          br.y,
          bl.x,
          bl.y,
          argb: (aByte << 24) | 0x00FFFFFF,
          blendMode: BlendMode.srcOver,
        );
      } else {
        final left = proj.projectGround(0.0, z);
        final right = proj.projectGround(16.0, z);
        scratch.strokePaint
          ..color = (isMeasure ? Colors.white : lineColor)
              .withValues(alpha: (isMeasure ? 0.55 : 0.20) * alpha)
          ..strokeWidth = (isMeasure ? 1.8 : 0.9) * math.max(0.4, left.scale);
        canvas.drawLine(left.offset, right.offset, scratch.strokePaint);
      }
    }

    // 7. 3D Ground-Plane Track Cover (`CHU_UI_Fieldwall_0003.dds`, `Z > zCover`)
    // Drawn BEFORE Pass 2 notes so 3D elevated Air arrows fly cleanly in front!
    if (settings.trackCoverRatio > 0.001) {
      final topL = proj.projectGround(0.0, 1.0);
      final topR = proj.projectGround(16.0, 1.0);
      final botL = proj.projectGround(0.0, proj.maxVisibleZ);
      final botR = proj.projectGround(16.0, proj.maxVisibleZ);

      final fw = atlas.fieldWall;
      if (fw != null) {
        _drawTexturedQuad(
          canvas,
          fw,
          Rect.fromLTWH(0, 0, fw.width.toDouble(), fw.height.toDouble()),
          topL.x - 4,
          topL.y - 2,
          topR.x + 4,
          topR.y - 2,
          botR.x + 4,
          botR.y,
          botL.x - 4,
          botL.y,
          argb: 0xEEFFFFFF,
        );
      } else {
        final coverPath = scratch.scratchPath
          ..reset()
          ..moveTo(topL.x - 4, topL.y - 2)
          ..lineTo(topR.x + 4, topR.y - 2)
          ..lineTo(botR.x + 4, botR.y)
          ..lineTo(botL.x - 4, botL.y)
          ..close();
        scratch.fillPaint
          ..shader = null
          ..color = const Color(0xE810182C);
        canvas.drawPath(coverPath, scratch.fillPaint);
      }

      scratch.strokePaint
        ..color = const Color(0xFFFFE100).withValues(alpha: 0.92)
        ..strokeWidth = 2.6;
      canvas.drawLine(
        Offset(botL.x - 4, botL.y),
        Offset(botR.x + 4, botR.y),
        scratch.strokePaint,
      );
    }

    // 8. Side Air sensor aura when any IR beam is active
    if (inputState.airMask6 != 0) {
      final tl = proj.projectGround(0.0, 1.0);
      final bl = proj.projectGround(0.0, 0.0);
      final tr = proj.projectGround(16.0, 1.0);
      final br = proj.projectGround(16.0, 0.0);
      final airColor = inputState.airMotion < 0
          ? ChuniColors.noteAirDown
          : ChuniColors.noteAirUp;
      scratch.strokePaint
        ..color = airColor.withValues(alpha: 0.72)
        ..strokeWidth = 5.0;
      canvas.drawLine(tl.offset, bl.offset, scratch.strokePaint);
      canvas.drawLine(tr.offset, br.offset, scratch.strokePaint);
    }
  }

  static Color _stageLineColorValue(String colorName) {
    switch (colorName.trim().toLowerCase()) {
      case 'white':
        return const Color(0xFFF4F4F4);
      case 'skyblue':
        return const Color(0xFF40D8FF);
      case 'yellow':
        return const Color(0xFFFFE100);
      case 'blue':
        return const Color(0xFF3B82F6);
      case 'green':
        return const Color(0xFF22E58B);
      case 'purple':
        return const Color(0xFFC084FC);
      case 'red':
        return const Color(0xFFFF4D6D);
      case 'orange':
      default:
        return const Color(0xFFFF9100);
    }
  }

  // ===========================================================================
  // PASS 1.5: Authentic CHUNITHM Center-Lane Field Information (`フィールド情報`)
  // ===========================================================================

  void _paintCenterFieldInfo(
    Canvas canvas,
    Size size,
    HighwayProjection proj,
    NoteTextureAtlas? atlas,
  ) {
    scratch.lastPaintedFieldInfoKind = settings.fieldInfoDisplayMode.name;
    scratch.lastPaintedFieldInfoValue = '';
    switch (settings.fieldInfoDisplayMode) {
      case FieldInfoDisplayMode.off:
        return;
      case FieldInfoDisplayMode.combo:
        scratch.lastPaintedFieldInfoValue = '${snapshot.combo}';
        if (snapshot.combo >= 2 && atlas?.comboDigits != null) {
          _paintCenterLaneBitmapCombo(canvas, size, proj, atlas!);
        }
        return;
      case FieldInfoDisplayMode.scoreBorderSssPlus:
        _paintCenterLaneScoreBorder(
          canvas,
          size,
          proj,
          atlas,
          isSssPlus: true,
        );
        return;
      case FieldInfoDisplayMode.scoreBorderSss:
        _paintCenterLaneScoreBorder(
          canvas,
          size,
          proj,
          atlas,
          isSssPlus: false,
        );
        return;
      case FieldInfoDisplayMode.judgeCount:
        _paintCenterLaneJudgeCount(canvas, size, proj);
        return;
    }
  }

  static String _formatSignedDeltaWithCommas(int delta) {
    final sign = delta >= 0 ? '+' : '-';
    final absVal = delta.abs().toString();
    final buf = StringBuffer();
    for (int i = 0; i < absVal.length; i++) {
      final rem = absVal.length - i;
      if (i > 0 && rem % 3 == 0) buf.write(',');
      buf.write(absVal[i]);
    }
    return '$sign$buf';
  }

  void _paintCenterLaneScoreBorder(
    Canvas canvas,
    Size size,
    HighwayProjection proj,
    NoteTextureAtlas? atlas, {
    required bool isSssPlus,
  }) {
    final delta =
        isSssPlus ? snapshot.sssPlusPaceDelta : snapshot.sssPaceDelta;
    final formatted = _formatSignedDeltaWithCommas(delta);
    scratch.lastPaintedFieldInfoValue = formatted;

    final refScale = math
        .min(size.height / 1080.0, proj.highwaySpanY / 580.0)
        .clamp(0.40, 1.35);
    final centerX = proj.centerX;
    final centerY = proj.vanishingY + proj.highwaySpanY * 0.45;
    final bool isPassing = delta >= 0;
    final Color tint = isPassing
        ? (isSssPlus ? const Color(0xE0FFE885) : const Color(0xDCE0F7FA))
        : const Color(0xE0FF6B81);

    // 1. Authentic `chu_count_border.afb` Rank Border header (`RANK SSS+` / `RANK SSS`)
    final borderImg = atlas?.borderLabels;
    final labelH = 30.0 * refScale;
    if (borderImg != null) {
      final src = isSssPlus
          ? AuthenticStageSpriteSpecs.borderRankSssPlus
          : AuthenticStageSpriteSpecs.borderRankSss;
      final labelW = labelH * (src.width / src.height);
      final dst = Rect.fromCenter(
        center: Offset(centerX, centerY - 58.0 * refScale),
        width: labelW,
        height: labelH,
      );
      final shadowPaint = scratch.texturePaint
        ..blendMode = BlendMode.srcOver
        ..color = const Color(0x70FFFFFF)
        ..colorFilter = const ColorFilter.mode(
          Color(0xFF060C18),
          BlendMode.srcATop,
        );
      canvas.drawImageRect(
        borderImg,
        src,
        dst.shift(Offset(0, 3.0 * refScale)),
        shadowPaint,
      );
      final labelPaint = scratch.texturePaint
        ..blendMode = BlendMode.srcOver
        ..color = Color.fromRGBO(255, 255, 255, tint.a)
        ..colorFilter = ColorFilter.mode(
          tint.withValues(alpha: 1.0),
          BlendMode.modulate,
        );
      canvas.drawImageRect(borderImg, src, dst, labelPaint);
      labelPaint.colorFilter = null;
    } else {
      final tp = TextPainter(
        text: TextSpan(
          text: isSssPlus ? 'RANK SSS+ BORDER' : 'RANK SSS BORDER',
          style: TextStyle(
            color: tint,
            fontSize: 18.0 * refScale,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.8,
            shadows: const <Shadow>[
              Shadow(color: Color(0xCC060C18), blurRadius: 5, offset: Offset(0, 2)),
            ],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(centerX - tp.width * 0.5, centerY - 68.0 * refScale),
      );
    }

    // 2. Deductible point value using authentic bitmap digits (`chu_count_combo.afb`
    //    or `chu_count_border.afb` / `chu_count_score.afb`) with crisp vector sign!
    final digitsImg = atlas?.comboDigits;
    if (digitsImg != null) {
      final digitH = 82.0 * refScale;
      final kernPx = (8.0 / 116.0) * digitH;
      final signW = 34.0 * refScale;
      final commaW = 22.0 * refScale;

      double totalW = signW + kernPx;
      for (int i = 1; i < formatted.length; i++) {
        final ch = formatted[i];
        if (ch == ',') {
          totalW += commaW;
        } else {
          final d = ch.codeUnitAt(0) - 48;
          if (d >= 0 && d <= 9) {
            final tight = AuthenticStageSpriteSpecs.comboDigitTightRects[d];
            totalW += digitH * (tight.width / tight.height);
          }
        }
        if (i + 1 < formatted.length) totalW += kernPx;
      }

      double cursorX = centerX - totalW * 0.5;
      final topY = centerY - digitH * 0.32;

      // Crisp +/- sign bar aligned to digit midline
      final signCenterY = topY + digitH * 0.52;
      final barHalf = signW * 0.36;
      final strokeW = math.max(3.0, 8.5 * refScale);
      scratch.strokePaint
        ..color = const Color(0x88060C18)
        ..strokeWidth = strokeW + 3.0;
      canvas.drawLine(
        Offset(cursorX + signW * 0.5 - barHalf, signCenterY + 2.0),
        Offset(cursorX + signW * 0.5 + barHalf, signCenterY + 2.0),
        scratch.strokePaint,
      );
      if (isPassing) {
        canvas.drawLine(
          Offset(cursorX + signW * 0.5, signCenterY - barHalf + 2.0),
          Offset(cursorX + signW * 0.5, signCenterY + barHalf + 2.0),
          scratch.strokePaint,
        );
      }
      scratch.strokePaint
        ..color = tint
        ..strokeWidth = strokeW;
      canvas.drawLine(
        Offset(cursorX + signW * 0.5 - barHalf, signCenterY),
        Offset(cursorX + signW * 0.5 + barHalf, signCenterY),
        scratch.strokePaint,
      );
      if (isPassing) {
        canvas.drawLine(
          Offset(cursorX + signW * 0.5, signCenterY - barHalf),
          Offset(cursorX + signW * 0.5, signCenterY + barHalf),
          scratch.strokePaint,
        );
      }
      cursorX += signW + kernPx;

      final digitPaint = scratch.texturePaint
        ..blendMode = BlendMode.srcOver
        ..color = Color.fromRGBO(255, 255, 255, tint.a)
        ..colorFilter = ColorFilter.mode(
          tint.withValues(alpha: 1.0),
          BlendMode.modulate,
        );
      final commaImg = atlas?.borderComma;

      for (int i = 1; i < formatted.length; i++) {
        final ch = formatted[i];
        if (ch == ',') {
          if (commaImg != null) {
            const cSrc = AuthenticStageSpriteSpecs.scoreCommaCrop;
            final cH = digitH * 0.65;
            final cW = cH * (cSrc.width / cSrc.height);
            canvas.drawImageRect(
              commaImg,
              cSrc,
              Rect.fromLTWH(
                cursorX + (commaW - cW) * 0.5,
                topY + digitH - cH + 4.0 * refScale,
                cW,
                cH,
              ),
              digitPaint,
            );
          }
          cursorX += commaW + kernPx;
          continue;
        }
        final d = ch.codeUnitAt(0) - 48;
        if (d < 0 || d > 9) continue;
        final tight = AuthenticStageSpriteSpecs.comboDigitTightRects[d];
        final w = digitH * (tight.width / tight.height);
        canvas.drawImageRect(
          digitsImg,
          tight,
          Rect.fromLTWH(cursorX, topY, w, digitH),
          digitPaint,
        );
        cursorX += w + kernPx;
      }
      digitPaint.colorFilter = null;
    } else {
      final tp = TextPainter(
        text: TextSpan(
          text: formatted,
          style: TextStyle(
            color: tint,
            fontSize: 54.0 * refScale,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.5,
            fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
            shadows: const <Shadow>[
              Shadow(color: Color(0xCC060C18), blurRadius: 8, offset: Offset(0, 3)),
            ],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(centerX - tp.width * 0.5, centerY - tp.height * 0.35),
      );
    }
  }

  void _paintCenterLaneJudgeCount(
    Canvas canvas,
    Size size,
    HighwayProjection proj,
  ) {
    final refScale = math
        .min(size.height / 1080.0, proj.highwaySpanY / 580.0)
        .clamp(0.42, 1.30);
    final centerX = proj.centerX;
    final topY = proj.vanishingY + proj.highwaySpanY * 0.30;
    final rowH = 34.0 * refScale;
    final halfW = 148.0 * refScale;
    scratch.lastPaintedFieldInfoValue =
        'JC:${snapshot.justiceCritical} J:${snapshot.justice} A:${snapshot.attack} M:${snapshot.miss}';

    final rows = <(String, int, Color)>[
      ('JUSTICE CRITICAL', snapshot.justiceCritical, const Color(0xD8FFE885)),
      ('JUSTICE', snapshot.justice, const Color(0xD8FFB347)),
      ('ATTACK', snapshot.attack, const Color(0xD84ADE80)),
      ('MISS', snapshot.miss, const Color(0xD8F87171)),
    ];

    for (int i = 0; i < rows.length; i++) {
      final (label, count, color) = rows[i];
      final y = topY + i * rowH;
      final labelTp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: color,
            fontSize: 15.0 * refScale,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.0,
            shadows: const <Shadow>[
              Shadow(color: Color(0xCC060C18), blurRadius: 4, offset: Offset(0, 1.5)),
            ],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final valTp = TextPainter(
        text: TextSpan(
          text: '$count',
          style: TextStyle(
            color: color,
            fontSize: 21.0 * refScale,
            fontWeight: FontWeight.w900,
            fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
            shadows: const <Shadow>[
              Shadow(color: Color(0xCC060C18), blurRadius: 4, offset: Offset(0, 1.5)),
            ],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      labelTp.paint(canvas, Offset(centerX - halfW, y + (rowH - labelTp.height) * 0.5));
      valTp.paint(
        canvas,
        Offset(centerX + halfW - valTp.width, y + (rowH - valTp.height) * 0.5),
      );
    }
  }

  void _paintCenterLaneBitmapCombo(
    Canvas canvas,
    Size size,
    HighwayProjection proj,
    NoteTextureAtlas atlas,
  ) {
    final digitsImg = atlas.comboDigits;
    if (digitsImg == null) return;

    final comboStr = snapshot.combo.toString();
    final refScale = math
        .min(size.height / 1080.0, proj.highwaySpanY / 580.0)
        .clamp(0.40, 1.35);
    final digitH = 112.0 * refScale;
    final labelH = 29.0 * refScale;
    final centerX = proj.centerX;
    final centerY = proj.vanishingY + proj.highwaySpanY * 0.46;

    // 90ms pop-scale bounce curve per `specs/authentic_stage_fx.md` 3.1
    final dt = (currentTimeMs - scratch.lastComboBumpTimeMs).clamp(0.0, 90.0);
    final u = dt / 90.0;
    final ease = 1.0 - (1.0 - u) * (1.0 - u) * (1.0 - u);
    final scaleY = dt < 90.0 ? (1.22 - 0.22 * ease) : 1.0;
    final scaleX = dt < 90.0 ? (1.06 - 0.06 * ease) : 1.0;

    // Tint & translucency by FC / AJ state — boosted clarity so 342 COMBO reads
    // crisply on the 3D highway while approaching notes still fly cleanly over it!
    final Color tint = snapshot.isAllJustice
        ? const Color(0xE0FFE885)
        : snapshot.isFullCombo
            ? const Color(0xD6E0F7FA)
            : const Color(0xC8FFFFFF);

    final shadowPaint = scratch.texturePaint
      ..blendMode = BlendMode.srcOver
      ..color = const Color(0x70FFFFFF)
      ..colorFilter = const ColorFilter.mode(
        Color(0xFF060C18),
        BlendMode.srcATop,
      );

    // 1. `"COMBO"` header label sprite (`512x64` crop `(4, 2, 504, 60)`)
    final labelImg = atlas.comboLabel;
    if (labelImg != null) {
      const src = AuthenticStageSpriteSpecs.comboLabelCrop;
      final labelW = labelH * (src.width / src.height);
      final labelDst = Rect.fromCenter(
        center: Offset(centerX, centerY - 68.0 * refScale),
        width: labelW,
        height: labelH,
      );
      canvas.drawImageRect(
        labelImg,
        src,
        labelDst.shift(Offset(0, 3.0 * refScale)),
        shadowPaint,
      );
      final mainPaint = Paint()
        ..isAntiAlias = true
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(255, 255, 255, tint.a)
        ..colorFilter = ColorFilter.mode(
          tint.withValues(alpha: 1.0),
          BlendMode.modulate,
        );
      canvas.drawImageRect(labelImg, src, labelDst, mainPaint);
    }

    // 2. Tight-ink bitmap digits `0..9` with +10px kerning at native 128px height
    final kernPx = (10.0 / 116.0) * digitH;
    double totalW = 0.0;
    for (int i = 0; i < comboStr.length; i++) {
      final d = comboStr.codeUnitAt(i) - 48;
      if (d < 0 || d > 9) continue;
      final tight = AuthenticStageSpriteSpecs.comboDigitTightRects[d];
      totalW += digitH * (tight.width / tight.height);
      if (i + 1 < comboStr.length) totalW += kernPx;
    }

    final baselineY = centerY + 10.0 * refScale + digitH * 0.5;
    canvas.save();
    canvas.translate(centerX, baselineY);
    canvas.scale(scaleX, scaleY);

    // Subtle crisp drop-shadow contour strictly on the glyph alpha (zero box!)
    double cursorX = -totalW * 0.5;
    for (int i = 0; i < comboStr.length; i++) {
      final d = comboStr.codeUnitAt(i) - 48;
      if (d < 0 || d > 9) continue;
      final tight = AuthenticStageSpriteSpecs.comboDigitTightRects[d];
      final w = digitH * (tight.width / tight.height);
      final dst = Rect.fromLTWH(cursorX, -digitH + 4.0 * refScale, w, digitH);
      canvas.drawImageRect(digitsImg, tight, dst, shadowPaint);
      cursorX += w + kernPx;
    }

    final digitPaint = scratch.texturePaint
      ..blendMode = BlendMode.srcOver
      ..color = Color.fromRGBO(255, 255, 255, tint.a)
      ..colorFilter = ColorFilter.mode(
        tint.withValues(alpha: 1.0),
        BlendMode.modulate,
      );
    cursorX = -totalW * 0.5;
    for (int i = 0; i < comboStr.length; i++) {
      final d = comboStr.codeUnitAt(i) - 48;
      if (d < 0 || d > 9) continue;
      final tight = AuthenticStageSpriteSpecs.comboDigitTightRects[d];
      final w = digitH * (tight.width / tight.height);
      final dst = Rect.fromLTWH(cursorX, -digitH, w, digitH);
      canvas.drawImageRect(digitsImg, tight, dst, digitPaint);
      cursorX += w + kernPx;
    }
    canvas.restore();
    digitPaint.colorFilter = null;
  }

  // ===========================================================================
  // PASS 1.8: `chu_goalline_v10.svo` Golden Perspective Judgment Line
  // ===========================================================================

  void _paintAuthenticGoalLine(
    Canvas canvas,
    HighwayProjection proj,
    NoteTextureAtlas? atlas,
    double judgePulse,
  ) {
    final goalImg = atlas?.goalLine;
    if (goalImg != null) {
      const double halfZ = 0.095;
      final zBackNorm = halfZ / HighwayProjection.zFar;
      final zFrontNorm = -halfZ / HighwayProjection.zFar;
      final tl = proj.projectGround(0.0, zBackNorm);
      final tr = proj.projectGround(16.0, zBackNorm);
      final br = proj.projectGround(16.0, zFrontNorm);
      final bl = proj.projectGround(0.0, zFrontNorm);
      final src = Rect.fromLTWH(
        0,
        0,
        goalImg.width.toDouble(),
        goalImg.height.toDouble(),
      );
      _drawTexturedQuad(
        canvas,
        goalImg,
        src,
        tl.x,
        tl.y,
        tr.x,
        tr.y,
        br.x,
        br.y,
        bl.x,
        bl.y,
        argb: 0xFFFFFFFF,
        blendMode: BlendMode.srcOver,
      );
      if (judgePulse > 0.05) {
        final pAlpha = (judgePulse * 145).round().clamp(0, 255);
        _drawTexturedQuad(
          canvas,
          goalImg,
          src,
          tl.x,
          tl.y,
          tr.x,
          tr.y,
          br.x,
          br.y,
          bl.x,
          bl.y,
          argb: (pAlpha << 24) | 0x00FFF4B0,
          blendMode: BlendMode.plus,
        );
      }
      return;
    }

    // Headless vector fallback
    final jl = proj.projectGround(0.0, 0.0);
    final jr = proj.projectGround(16.0, 0.0);
    scratch.strokePaint
      ..color = Color.lerp(
        const Color(0xFFF8B500),
        const Color(0xFFFFE100),
        judgePulse * 0.65,
      )!
          .withValues(alpha: 0.55 + 0.35 * judgePulse)
      ..strokeWidth = 9.0 + 3.5 * judgePulse;
    canvas.drawLine(jl.offset, jr.offset, scratch.strokePaint);
    scratch.strokePaint
      ..color = Colors.white.withValues(alpha: 0.96)
      ..strokeWidth = 2.6;
    canvas.drawLine(jl.offset, jr.offset, scratch.strokePaint);
  }

  // ===========================================================================
  // PASS 1.9: 16-Lane Additive Vertical `KeyBeam` (`CHU_EF_Tap_KeyBeam_v10.afb`)
  // ===========================================================================

  void _paintAuthenticKeyBeams(
    Canvas canvas,
    HighwayProjection proj,
    int laneMask16,
    NoteTextureAtlas? atlas,
  ) {
    final beamImg = atlas?.tapKeyBeam;

    // Collect recent hit intensities per lane (so AutoPlay & showcase frames
    // blaze with authentic golden KeyBeams on every judged lane!).
    final laneHitStrength = Float64List(16);
    final laneHitColor = Int32List(16);
    final events = scratch.recentEventsBuffer;
    for (int i = events.length - 1; i >= 0; i--) {
      final ev = events[i];
      final age = currentTimeMs - ev.timeMs;
      if (age < 0 || age > 160.0 || ev.kind == JudgeKind.miss) continue;
      final s = math.exp(-age / 52.0);
      final col = _keyBeamRgbForJudge(ev.kind);
      final lStart = ev.lane.clamp(0, 15);
      final lEnd = (ev.lane + ev.width).clamp(1, 16);
      for (int k = lStart; k < lEnd; k++) {
        if (s > laneHitStrength[k]) {
          laneHitStrength[k] = s;
          laneHitColor[k] = col;
        }
      }
    }

    for (int k = 0; k < 16; k++) {
      final pressed = (laneMask16 & (1 << k)) != 0;
      double alpha = 0.0;
      double lengthFactor = 1.0;

      if (pressed) {
        final dtPress = (currentTimeMs - scratch.lanePressStartMs[k]).clamp(0.0, 1000.0);
        if (dtPress < 12.0) {
          alpha = 0.78 * (dtPress / 12.0);
        } else {
          alpha = 0.62 + 0.08 * math.sin(_timeSec * 24.0);
        }
      } else {
        final dtRel = currentTimeMs - scratch.laneReleaseMs[k];
        if (dtRel >= 0.0 && dtRel <= _keyBeamReleaseMs) {
          alpha = 0.62 * math.exp(-dtRel / 42.0);
          lengthFactor = 1.0 + 0.15 * (dtRel / _keyBeamReleaseMs);
        }
      }

      // Blend with hit-driven KeyBeam impulse (covers AutoPlay + touch hits!)
      final hitS = laneHitStrength[k];
      int rgb = 0x00FFF3D6; // neutral champagne-white
      if (hitS > 0.04) {
        rgb = laneHitColor[k];
        final hitAlpha = (0.94 * hitS).clamp(0.0, 0.96);
        if (hitAlpha > alpha) alpha = hitAlpha;
        lengthFactor = math.max(lengthFactor, 1.15 + 0.22 * hitS);
      } else if (pressed) {
        alpha = math.max(alpha, 0.74);
        lengthFactor = math.max(lengthFactor, 1.08);
      }

      if (alpha <= 0.02) continue;

      final zTop = math.min(0.46 * lengthFactor, proj.maxVisibleZ);
      final tl = proj.projectGround(k.toDouble(), zTop);
      final tr = proj.projectGround((k + 1).toDouble(), zTop);
      final br = proj.projectGround((k + 1).toDouble(), 0.0);
      final bl = proj.projectGround(k.toDouble(), 0.0);
      final aByte = (alpha * 255).round().clamp(0, 255);
      final argb = (aByte << 24) | rgb;

      if (beamImg != null) {
        // Flip V vertically so y=0 (alpha=255 base) lands on judge line z=0
        // and y=127 (alpha=0 tip) fades smoothly up the 3D highway!
        _drawTexturedQuad(
          canvas,
          beamImg,
          Rect.fromLTRB(
            0,
            beamImg.height.toDouble(),
            beamImg.width.toDouble(),
            0,
          ),
          tl.x,
          tl.y,
          tr.x,
          tr.y,
          br.x,
          br.y,
          bl.x,
          bl.y,
          argb: argb,
          blendMode: BlendMode.plus,
        );
      } else {
        final path = scratch.scratchPath
          ..reset()
          ..moveTo(tl.x, tl.y)
          ..lineTo(tr.x, tr.y)
          ..lineTo(br.x, br.y)
          ..lineTo(bl.x, bl.y)
          ..close();
        scratch.fillPaint
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: <Color>[
              Color(argb),
              Color(rgb),
            ],
          ).createShader(Rect.fromLTRB(bl.x, tl.y, br.x, bl.y))
          ..blendMode = BlendMode.plus;
        canvas.drawPath(path, scratch.fillPaint);
        scratch.fillPaint
          ..shader = null
          ..blendMode = BlendMode.srcOver;
      }
    }
  }

  static int _keyBeamRgbForJudge(JudgeKind kind) {
    switch (kind) {
      case JudgeKind.justiceCritical:
        return 0x00FFE040;
      case JudgeKind.justice:
        return 0x00FF9E2C;
      case JudgeKind.attack:
        return 0x0039FF7A;
      case JudgeKind.miss:
        return 0x00B0B8C8;
    }
  }

  // ===========================================================================
  // PASS 2: 100% Authentic Textured 3D Notes (`specs/authentic_stage_fx.md`)
  // ===========================================================================

  static bool _isSustainedNote(ChartNote note) =>
      (note.type == NoteType.hold ||
          note.type == NoteType.slide ||
          note.type == NoteType.slideCurve ||
          note.type == NoteType.airHold) &&
      note.effectiveEndMs > note.timeMs + 0.5;

  /// Whether a sustained Hold/Slide note is currently in its dimmed
  /// released/missed state (head passed late window and not actively held).
  bool _isLongNoteDimmed(ChartNote note, bool isActive) =>
      !isActive && currentTimeMs > note.timeMs + 135.0;

  void _paintAuthenticNotesPass2(
    Canvas canvas,
    HighwayProjection proj,
    SoflanChartIndex chartIdx,
    SoflanTimeline timeline,
    NoteTextureAtlas atlas,
  ) {
    final activeIds = snapshot.activeNoteIds;
    final completedIds = snapshot.completedNoteIds;
    final nowPhi0 = timeline.visualPositionMs(currentTimeMs);
    final phiLow0 = nowPhi0 + HighwayProjection.zBot / proj.kz;
    final phiHigh0 = nowPhi0 + proj.zCover / proj.kz;

    final ribbons = scratch.visRibbons..clear();
    final groundNotes = scratch.visGroundNotes..clear();
    final airHolds = scratch.visAirHolds..clear();
    final volAir = scratch.visVolumetricAir..clear();

    final notes = chart.notes;
    final singleGroup = chart.speedEvents.every((e) => e.hiSpeedGroup == 0);
    for (int i = 0; i < notes.length; i++) {
      final note = notes[i];
      if (note.hiSpeedGroup == 0) {
        if (singleGroup &&
            chartIdx.suffixPhiMin[i] > phiHigh0 &&
            chartIdx.notePhiMin[i] > phiHigh0) {
          break;
        }
        if (chartIdx.notePhiMax[i] < phiLow0 ||
            chartIdx.notePhiMin[i] > phiHigh0) {
          continue;
        }
      }
      // Defense-in-depth: NEVER cull a sustained Hold/Slide/AirHold ribbon
      // before `currentTimeMs >= note.effectiveEndMs` even if a session
      // prematurely added its ID to `completedNoteIds`.
      final isSustained = _isSustainedNote(note);
      if (completedIds.contains(note.id) &&
          (!isSustained || currentTimeMs >= note.effectiveEndMs)) {
        continue;
      }

      switch (note.type) {
        case NoteType.hold:
        case NoteType.slide:
        case NoteType.slideCurve:
          ribbons.add(note);
          groundNotes.add(note);
          break;
        case NoteType.airHold:
          airHolds.add(note);
          groundNotes.add(note);
          break;
        case NoteType.airAction:
        case NoteType.airUp:
        case NoteType.airDown:
        case NoteType.airUpLeft:
        case NoteType.airUpRight:
        case NoteType.airDownLeft:
        case NoteType.airDownRight:
          volAir.add(note);
          break;
        case NoteType.tap:
        case NoteType.exTap:
        case NoteType.flick:
        case NoteType.damage:
          groundNotes.add(note);
          break;
      }
    }

    // --- Layer 0 & 1: Textured Hold & Slide Ribbons + Cyan Spines + End Caps ---
    for (int i = 0; i < ribbons.length; i++) {
      final note = ribbons[i];
      final isActive = activeIds.contains(note.id);
      if (note.type == NoteType.hold) {
        _paintTexturedHoldRibbon(canvas, proj, timeline, note, atlas, isActive: isActive);
      } else {
        _paintTexturedSlideRibbon(canvas, proj, timeline, note, atlas, isActive: isActive);
      }
    }

    // Air-Hold ground shadows on Layer 0 (`ntt_ahsdw_04.svo`)
    for (int i = 0; i < airHolds.length; i++) {
      final note = airHolds[i];
      _paintAirHoldGroundShadow(
        canvas,
        proj,
        timeline,
        note,
        atlas,
        isActive: activeIds.contains(note.id),
      );
    }

    // --- Layer 2: Ground Note Capsules (sorted far -> near by timeMs) ---
    for (int i = groundNotes.length - 1; i >= 0; i--) {
      final note = groundNotes[i];
      final isActive = activeIds.contains(note.id);
      _paintTexturedGroundNoteCapsule(
        canvas,
        proj,
        timeline,
        note,
        atlas,
        isActive: isActive,
      );
    }

    // --- Layer 3: Elevated Translucent Air-Hold Ribbons & Roofs ---
    for (int i = 0; i < airHolds.length; i++) {
      final note = airHolds[i];
      _paintTexturedAirHoldRibbon(
        canvas,
        proj,
        timeline,
        note,
        atlas,
        isActive: activeIds.contains(note.id),
      );
    }

    // --- Layer 4: 3D Volumetric Air Arrows & Air-Action Prisms (far -> near) ---
    for (int i = volAir.length - 1; i >= 0; i--) {
      final note = volAir[i];
      if (note.type == NoteType.airAction) {
        _paintTexturedAirActionPrism(canvas, proj, timeline, note, atlas);
      } else {
        _paintTexturedAirArrow3D(canvas, proj, timeline, note, atlas);
      }
    }
  }

  void _paintTexturedHoldRibbon(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas, {
    required bool isActive,
  }) {
    final zHead = proj.visualMsToZ(
      timeline.relativeVisualMs(
        note.timeMs,
        currentTimeMs,
        hiSpeedGroup: note.hiSpeedGroup,
      ),
    );
    final zTail = proj.visualMsToZ(
      timeline.relativeVisualMs(
        note.effectiveEndMs,
        currentTimeMs,
        hiSpeedGroup: note.hiSpeedGroup,
      ),
    );
    final isDimmed = _isLongNoteDimmed(note, isActive);
    final effHeadZ = (isActive && zHead < 0.0 && zTail >= 0.0) ? 0.0 : zHead;
    final clipped = proj.clipSegment(
      z0: effHeadZ,
      lane0: note.lane.toDouble(),
      width0: note.width.toDouble(),
      z1: zTail,
      lane1: note.lane.toDouble(),
      width1: note.width.toDouble(),
      minZ: isActive ? 0.0 : proj.safeNearClip,
    );
    if (clipped == null || (clipped.z1 - clipped.z0).abs() < 1e-5) return;

    final zStart = math.min(clipped.z0, clipped.z1);
    final zEnd = math.max(clipped.z0, clipped.z1);
    scratch.lastRenderedRibbonNoteIds.add(note.id);
    if (isActive) scratch.lastActiveRibbonNoteIds.add(note.id);
    if (isDimmed) scratch.lastDimmedRibbonNoteIds.add(note.id);
    scratch.lastRibbonLeadingEdge[note.id] = (
      zNorm: zStart,
      lane: clipped.lane0,
      width: clipped.width0,
    );

    final holdImg = atlas.holdJoint;
    final steps = math.max(2, proj.perspectiveSubdivisions(clipped.z0, clipped.z1));
    final leftL = clipped.lane0 + 0.04;
    final rightL = clipped.lane0 + clipped.width0 - 0.04;
    final int ribbonArgb =
        isActive ? 0xF8FFFFFF : (isDimmed ? 0x6CA8B2C2 : 0xD8FFFFFF);

    if (holdImg != null) {
      final imgW = holdImg.width.toDouble();
      final imgH = holdImg.height.toDouble();
      for (int s = 0; s < steps; s++) {
        final za = zStart + (zEnd - zStart) * (s / steps);
        final zb = zStart + (zEnd - zStart) * ((s + 1) / steps);
        final aL = proj.projectGround(leftL, za);
        final aR = proj.projectGround(rightL, za);
        final bL = proj.projectGround(leftL, zb);
        final bR = proj.projectGround(rightL, zb);

        final vA = HighwayProjection.normToWorldZ(za) * imgH;
        final vB = HighwayProjection.normToWorldZ(zb) * imgH;
        _drawTexturedQuad(
          canvas,
          holdImg,
          Rect.fromLTRB(0, vB, imgW, vA),
          bL.x,
          bL.y,
          bR.x,
          bR.y,
          aR.x,
          aR.y,
          aL.x,
          aL.y,
          argb: ribbonArgb,
          repeatY: true,
        );
        if (isActive) {
          _drawTexturedQuad(
            canvas,
            holdImg,
            Rect.fromLTRB(0, vB, imgW, vA),
            bL.x,
            bL.y,
            bR.x,
            bR.y,
            aR.x,
            aR.y,
            aL.x,
            aL.y,
            argb: 0x4EFFD54F,
            blendMode: BlendMode.plus,
            repeatY: true,
          );
        }
      }
    } else {
      // Vector fallback if `holdJoint` DDS failed to load while SVOs loaded.
      final fillColor = isDimmed
          ? const Color(0xFF9E9272).withValues(alpha: 0.34)
          : ChuniColors.noteHold.withValues(alpha: isActive ? 0.84 : 0.62);
      scratch.fillPaint
        ..shader = null
        ..blendMode = BlendMode.srcOver
        ..color = fillColor;
      for (int s = 0; s < steps; s++) {
        final za = zStart + (zEnd - zStart) * (s / steps);
        final zb = zStart + (zEnd - zStart) * ((s + 1) / steps);
        final aL = proj.projectGround(leftL, za);
        final aR = proj.projectGround(rightL, za);
        final bL = proj.projectGround(leftL, zb);
        final bR = proj.projectGround(rightL, zb);
        final path = scratch.scratchPath
          ..reset()
          ..moveTo(bL.x, bL.y)
          ..lineTo(bR.x, bR.y)
          ..lineTo(aR.x, aR.y)
          ..lineTo(aL.x, aL.y)
          ..close();
        canvas.drawPath(path, scratch.fillPaint);
      }
    }

    // Hold End cap (`ntt_holdend_<WW>.svo`)
    if (proj.isZVisible(zTail)) {
      final tailTex = atlas.resolveNoteTexture('holdend', note.width) ??
          atlas.resolveNoteTexture('hold', note.width);
      if (tailTex != null) {
        _paintPerspectiveNoteQuad(
          canvas,
          proj,
          sample: tailTex,
          lane: note.lane.toDouble(),
          width: note.width.toDouble(),
          zNorm: zTail,
          depthScale: 0.78,
          argb: isDimmed ? 0x99A8B2C2 : 0xFFFFFFFF,
        );
      }
    }
  }

  void _paintTexturedSlideRibbon(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas, {
    required bool isActive,
  }) {
    final pts = note.slidePoints;
    final isDimmed = _isLongNoteDimmed(note, isActive);
    final minClipZ = isActive ? 0.0 : proj.safeNearClip;
    final slideImg = atlas.slideJoint;
    final spineImg = atlas.slideLine;
    final int ribbonArgb =
        isActive ? 0xF4FFFFFF : (isDimmed ? 0x6698AEC4 : 0xD4FFFFFF);
    final int spineArgb =
        isActive ? 0xFFFFFFFF : (isDimmed ? 0x4890B8D0 : 0xDCFFFFFF);

    bool renderedAny = false;
    double bestLeadZ = double.infinity;
    double bestLeadLane = note.lane.toDouble();
    double bestLeadWidth = note.width.toDouble();

    void drawSegment(
      double z0,
      double l0,
      double w0,
      double z1,
      double l1,
      double w1,
    ) {
      final seg = proj.clipSegment(
        z0: z0,
        lane0: l0,
        width0: w0,
        z1: z1,
        lane1: l1,
        width1: w1,
        minZ: minClipZ,
      );
      if (seg == null) return;
      if ((seg.z1 - seg.z0).abs() < 1e-5 &&
          (seg.lane1 - seg.lane0).abs() + (seg.width1 - seg.width0).abs() <
              1e-4) {
        return;
      }

      renderedAny = true;
      final segLeadZ = seg.z0 <= seg.z1 ? seg.z0 : seg.z1;
      if (segLeadZ < bestLeadZ) {
        bestLeadZ = segLeadZ;
        bestLeadLane = seg.z0 <= seg.z1 ? seg.lane0 : seg.lane1;
        bestLeadWidth = seg.z0 <= seg.z1 ? seg.width0 : seg.width1;
      }

      final sub = proj.perspectiveSubdivisions(seg.z0, seg.z1);
      final rev = seg.z1 < seg.z0;
      for (int k = 0; k < sub; k++) {
        final f0 = k / sub;
        final f1 = (k + 1) / sub;
        final za = seg.z0 + (seg.z1 - seg.z0) * f0;
        final zb = seg.z0 + (seg.z1 - seg.z0) * f1;
        final la = seg.lane0 + (seg.lane1 - seg.lane0) * f0;
        final lb = seg.lane0 + (seg.lane1 - seg.lane0) * f1;
        final wa = seg.width0 + (seg.width1 - seg.width0) * f0;
        final wb = seg.width0 + (seg.width1 - seg.width0) * f1;

        final nearZ = rev ? zb : za;
        final farZ = rev ? za : zb;
        final nearL = rev ? lb : la;
        final farL = rev ? la : lb;
        final nearW = rev ? wb : wa;
        final farW = rev ? wa : wb;

        final aL = proj.projectGround(nearL + 0.04, nearZ);
        final aR = proj.projectGround(nearL + nearW - 0.04, nearZ);
        final bL = proj.projectGround(farL + 0.04, farZ);
        final bR = proj.projectGround(farL + farW - 0.04, farZ);

        if (slideImg != null) {
          final imgW = slideImg.width.toDouble();
          final imgH = slideImg.height.toDouble();
          final vNear = HighwayProjection.normToWorldZ(nearZ) * imgH;
          final vFar = HighwayProjection.normToWorldZ(farZ) * imgH;
          _drawTexturedQuad(
            canvas,
            slideImg,
            Rect.fromLTRB(0, vFar, imgW, vNear),
            bL.x,
            bL.y,
            bR.x,
            bR.y,
            aR.x,
            aR.y,
            aL.x,
            aL.y,
            argb: ribbonArgb,
            repeatY: true,
          );
        } else {
          // Vector fallback if `slideJoint` DDS failed to load while SVOs loaded.
          scratch.fillPaint
            ..shader = null
            ..blendMode = BlendMode.srcOver
            ..color = isDimmed
                ? const Color(0xFF6B85A0).withValues(alpha: 0.30)
                : ChuniColors.noteSlide.withValues(alpha: isActive ? 0.80 : 0.56);
          final path = scratch.scratchPath
            ..reset()
            ..moveTo(bL.x, bL.y)
            ..lineTo(bR.x, bR.y)
            ..lineTo(aR.x, aR.y)
            ..lineTo(aL.x, aL.y)
            ..close();
          canvas.drawPath(path, scratch.fillPaint);
        }

        // Electric cyan center guide spine (`chu_notes_slide_line_v10.dds`)
        if (spineImg != null) {
          final cNear = nearL + nearW * 0.5;
          final cFar = farL + farW * 0.5;
          const halfSpine = 0.30;
          final sAL = proj.projectGround(cNear - halfSpine, nearZ);
          final sAR = proj.projectGround(cNear + halfSpine, nearZ);
          final sBL = proj.projectGround(cFar - halfSpine, farZ);
          final sBR = proj.projectGround(cFar + halfSpine, farZ);
          final spH = spineImg.height.toDouble();
          final vNear = HighwayProjection.normToWorldZ(nearZ) * spH;
          final vFar = HighwayProjection.normToWorldZ(farZ) * spH;
          _drawTexturedQuad(
            canvas,
            spineImg,
            Rect.fromLTRB(
              AuthenticStageSpriteSpecs.slideLineCrop.left,
              vFar,
              AuthenticStageSpriteSpecs.slideLineCrop.right,
              vNear,
            ),
            sBL.x,
            sBL.y,
            sBR.x,
            sBR.y,
            sAR.x,
            sAR.y,
            sAL.x,
            sAL.y,
            argb: spineArgb,
            blendMode: BlendMode.plus,
            repeatY: true,
          );
        }
      }
    }

    if (pts.length < 2) {
      final z0 = proj.visualMsToZ(
        timeline.relativeVisualMs(
          note.timeMs,
          currentTimeMs,
          hiSpeedGroup: note.hiSpeedGroup,
        ),
      );
      final z1 = proj.visualMsToZ(
        timeline.relativeVisualMs(
          note.effectiveEndMs,
          currentTimeMs,
          hiSpeedGroup: note.hiSpeedGroup,
        ),
      );
      drawSegment(
        z0,
        note.lane.toDouble(),
        note.width.toDouble(),
        z1,
        note.lane.toDouble(),
        note.width.toDouble(),
      );
    } else {
      for (int s = 0; s < pts.length - 1; s++) {
        final p0 = pts[s];
        final p1 = pts[s + 1];
        final isCurve =
            p0.isCurve || p1.isCurve || note.type == NoteType.slideCurve;
        final dtSeg = (p1.timeMs - p0.timeMs).abs();
        final subSteps = isCurve ? (dtSeg < 35.0 ? 2 : 8) : 2;
        final pPrev = s > 0 ? pts[s - 1] : p0;
        final pNext = s + 2 < pts.length ? pts[s + 2] : p1;

        for (int k = 0; k < subSteps; k++) {
          final t0 = k / subSteps;
          final t1 = (k + 1) / subSteps;
          final timeA = p0.timeMs + (p1.timeMs - p0.timeMs) * t0;
          final timeB = p0.timeMs + (p1.timeMs - p0.timeMs) * t1;
          final zA = proj.visualMsToZ(
            timeline.relativeVisualMs(
              timeA,
              currentTimeMs,
              hiSpeedGroup: note.hiSpeedGroup,
            ),
          );
          final zB = proj.visualMsToZ(
            timeline.relativeVisualMs(
              timeB,
              currentTimeMs,
              hiSpeedGroup: note.hiSpeedGroup,
            ),
          );
          final laneA = isCurve
              ? _catmullRom(pPrev.lane, p0.lane, p1.lane, pNext.lane, t0)
              : p0.lane + (p1.lane - p0.lane) * t0;
          final laneB = isCurve
              ? _catmullRom(pPrev.lane, p0.lane, p1.lane, pNext.lane, t1)
              : p0.lane + (p1.lane - p0.lane) * t1;
          final wA = p0.width + (p1.width - p0.width) * t0;
          final wB = p0.width + (p1.width - p0.width) * t1;
          drawSegment(
            zA,
            laneA.clamp(0.0, 16.0),
            wA.clamp(1.0, 16.0),
            zB,
            laneB.clamp(0.0, 16.0),
            wB.clamp(1.0, 16.0),
          );
        }
      }

      // Slide terminal end cap ONLY (`ntt_slideend_<WW>.svo`) — intermediate
      // curve control points flow smoothly through the luminous cyan ribbon
      // without stamping chunky stacked blue bars across the highway!
      final endPt = pts.last;
      final zEnd = proj.visualMsToZ(
        timeline.relativeVisualMs(
          endPt.timeMs,
          currentTimeMs,
          hiSpeedGroup: note.hiSpeedGroup,
        ),
      );
      if (proj.isZVisible(zEnd)) {
        final endTex = atlas.resolveNoteTexture('slideend', endPt.width.round()) ??
            atlas.resolveNoteTexture('slide', endPt.width.round());
        if (endTex != null) {
          _paintPerspectiveNoteQuad(
            canvas,
            proj,
            sample: endTex,
            lane: endPt.lane,
            width: endPt.width,
            zNorm: zEnd,
            depthScale: 0.85,
            argb: isDimmed ? 0x9998AEC4 : 0xFFFFFFFF,
          );
        }
      }
    }

    if (renderedAny) {
      scratch.lastRenderedRibbonNoteIds.add(note.id);
      if (isActive) scratch.lastActiveRibbonNoteIds.add(note.id);
      if (isDimmed) scratch.lastDimmedRibbonNoteIds.add(note.id);
      scratch.lastRibbonLeadingEdge[note.id] = (
        zNorm: bestLeadZ,
        lane: bestLeadLane,
        width: bestLeadWidth,
      );
    }

    // Active slide highlight strip (`chu_notes_slidejoint_effect_v10.dds`)
    if (isActive && atlas.slideJointEffect != null) {
      final (curL, curW) = _sampleSlideSpanAt(note, currentTimeMs);
      final effImg = atlas.slideJointEffect!;
      final tl = proj.projectGround(curL, 0.008);
      final tr = proj.projectGround(curL + curW, 0.008);
      final br = proj.projectGround(curL + curW, -0.008);
      final bl = proj.projectGround(curL, -0.008);
      _drawTexturedQuad(
        canvas,
        effImg,
        Rect.fromLTWH(0, 0, effImg.width.toDouble(), effImg.height.toDouble()),
        tl.x,
        tl.y,
        tr.x,
        tr.y,
        br.x,
        br.y,
        bl.x,
        bl.y,
        argb: 0xE6FFF65E,
        blendMode: BlendMode.plus,
      );
    }
  }

  (double lane, double width) _sampleSlideSpanAt(ChartNote note, double nowMs) {
    final pts = note.slidePoints;
    if (pts.length < 2) {
      return (note.lane.toDouble(), note.width.toDouble());
    }
    if (nowMs <= pts.first.timeMs) {
      return (pts.first.lane, pts.first.width);
    }
    if (nowMs >= pts.last.timeMs) {
      return (pts.last.lane, pts.last.width);
    }
    for (int s = 0; s < pts.length - 1; s++) {
      final a = pts[s];
      final b = pts[s + 1];
      if (nowMs >= a.timeMs && nowMs <= b.timeMs) {
        final span = math.max(1e-6, b.timeMs - a.timeMs);
        final t = ((nowMs - a.timeMs) / span).clamp(0.0, 1.0);
        final isCurve = a.isCurve || b.isCurve || note.type == NoteType.slideCurve;
        final lane = isCurve
            ? _catmullRom(
                s > 0 ? pts[s - 1].lane : a.lane,
                a.lane,
                b.lane,
                s + 2 < pts.length ? pts[s + 2].lane : b.lane,
                t,
              )
            : a.lane + (b.lane - a.lane) * t;
        final width = a.width + (b.width - a.width) * t;
        return (lane.clamp(0.0, 16.0), width.clamp(1.0, 16.0));
      }
    }
    return (note.lane.toDouble(), note.width.toDouble());
  }

  void _paintTexturedGroundNoteCapsule(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas, {
    required bool isActive,
  }) {
    double z = proj.visualMsToZ(
      timeline.relativeVisualMs(
        note.timeMs,
        currentTimeMs,
        hiSpeedGroup: note.hiSpeedGroup,
      ),
    );
    double drawLane = note.lane.toDouble();
    double drawWidth = note.width.toDouble();

    // Clamp active Hold/Slide/AirHold head cleanly to judge line Z = 0.0!
    if (isActive &&
        (note.type == NoteType.hold ||
            note.type == NoteType.slide ||
            note.type == NoteType.slideCurve ||
            note.type == NoteType.airHold) &&
        z < 0.0) {
      final zTail = proj.visualMsToZ(
        timeline.relativeVisualMs(
          note.effectiveEndMs,
          currentTimeMs,
          hiSpeedGroup: note.hiSpeedGroup,
        ),
      );
      if (zTail >= 0.0) {
        z = 0.0;
        if (note.type == NoteType.slide || note.type == NoteType.slideCurve) {
          final span = _sampleSlideSpanAt(note, currentTimeMs);
          drawLane = span.$1;
          drawWidth = span.$2;
        }
      }
    }

    if (!proj.isZVisible(z)) return;

    final family = NoteTextureAtlas.groundFamilyFor(note);
    final sample = atlas.resolveNoteTexture(family, drawWidth.round()) ??
        atlas.resolveNoteTexture('tap', drawWidth.round());
    if (sample == null) return;

    // 1. Primary pre-lit 3D metallic capsule from `ntt_<family>_<WW>.svo`
    _paintPerspectiveNoteQuad(
      canvas,
      proj,
      sample: sample,
      lane: drawLane,
      width: drawWidth,
      zNorm: z,
      depthScale: (family == 'extap') ? 1.12 : 1.0,
    );

    // 2. ExTap mandatory golden shimmer sweep (`chu_notes_chara_effect_v110.dds`)
    if (family == 'extap') {
      final shimmer = atlas.exTapShimmer;
      final phase = (_timeSec * 1.8 + note.timeMs * 0.001) % 1.0;
      final pulseAlpha = 0.40 + 0.35 * math.sin(_timeSec * 9.0);
      if (shimmer != null) {
        final sweepW = math.max(0.75, drawWidth * 0.42);
        final sweepStart = drawLane + (drawWidth - sweepW) * phase;
        final aByte = (pulseAlpha * 255).round().clamp(0, 255);
        _paintPerspectiveNoteQuad(
          canvas,
          proj,
          sample: ArcadeNoteTextureSample(
            image: shimmer,
            srcRect: Rect.fromLTWH(
              0,
              0,
              shimmer.width.toDouble(),
              shimmer.height.toDouble(),
            ),
          ),
          lane: sweepStart,
          width: sweepW,
          zNorm: z,
          depthScale: 1.24,
          argb: (aByte << 24) | 0x00FFF080,
          blendMode: BlendMode.plus,
        );
      }
      // Rising gold sparkles above ExTap bar
      final pL = proj.projectGround(drawLane, z);
      final pR = proj.projectGround(drawLane + drawWidth, z);
      final dotR = math.max(1.8, 3.2 * pL.scale);
      scratch.fillPaint
        ..shader = null
        ..blendMode = BlendMode.plus
        ..color = const Color(0xFFFFF59D).withValues(alpha: 0.85);
      for (int k = 0; k < 3; k++) {
        final sp = (_timeSec * 2.2 + k * 0.33 + drawLane * 0.13) % 1.0;
        final sx = pL.x + (pR.x - pL.x) * sp;
        final sy = pL.y - math.sin(sp * math.pi) * (18.0 * pL.scale);
        canvas.drawCircle(Offset(sx, sy), dotR, scratch.fillPaint);
      }
      scratch.fillPaint.blendMode = BlendMode.srcOver;
    }

    // 3. Flick directional cyan-white chevron (`chu_ef_flick_arrow.dds`)
    if (family == 'flick') {
      final arrowImg = atlas.flickArrow;
      if (arrowImg != null) {
        final osc = 0.18 * math.sin(_timeSec * 2.0 * math.pi * 4.5);
        final cx = drawLane + drawWidth * 0.5 + osc;
        final worldZ = HighwayProjection.normToWorldZ(z);
        final pCenter = proj.projectWorld3D(
          HighwayProjection.laneToWorldX(cx),
          0.07,
          worldZ,
        );
        final h = math.max(14.0, 42.0 * pCenter.scale);
        final w = h *
            (AuthenticStageSpriteSpecs.flickArrowCrop.width /
                AuthenticStageSpriteSpecs.flickArrowCrop.height);
        scratch.texturePaint
          ..blendMode = BlendMode.plus
          ..color = const Color(0xE8E0FFFF)
          ..colorFilter = null;
        canvas.drawImageRect(
          arrowImg,
          AuthenticStageSpriteSpecs.flickArrowCrop,
          Rect.fromCenter(center: pCenter.offset, width: w, height: h),
          scratch.texturePaint,
        );
      }
    }

    // 4. Damage / Mine crackling electric arcs (`biri04` + 30Hz `birief01`)
    if (family == 'dmg') {
      final biri04 = atlas.damageBiri04;
      if (biri04 != null) {
        final uOff = (_timeSec * 2.4) % 1.0;
        final cropW = biri04.width * 0.35;
        final leftPx = (uOff * (biri04.width - cropW));
        _paintPerspectiveNoteQuad(
          canvas,
          proj,
          sample: ArcadeNoteTextureSample(
            image: biri04,
            srcRect: Rect.fromLTWH(
              leftPx,
              0,
              cropW,
              biri04.height.toDouble(),
            ),
          ),
          lane: drawLane,
          width: drawWidth,
          zNorm: z,
          depthScale: 1.25,
          argb: 0xD85CDBFF,
          blendMode: BlendMode.plus,
        );
      }
      final biriEf = atlas.damageBiriEf01;
      if (biriEf != null) {
        final step = ((_timeSec * 30.0).floor() % 8);
        final cellW = biriEf.width / 8.0;
        _paintPerspectiveNoteQuad(
          canvas,
          proj,
          sample: ArcadeNoteTextureSample(
            image: biriEf,
            srcRect: Rect.fromLTWH(
              step * cellW,
              0,
              cellW,
              biriEf.height.toDouble(),
            ),
          ),
          lane: drawLane,
          width: drawWidth,
          zNorm: z,
          depthScale: 1.35,
          argb: 0xCC90E0FF,
          blendMode: BlendMode.plus,
        );
      }
    }
  }

  /// Projects a ground note texture onto a perspective-tapered 3D ground quad
  /// spanning `[zBack, zFront]` centered so the `y = 52/120 = 0.433` specular
  /// strike line aligns strictly with `Z_note` (`specs/authentic_stage_fx.md` 2.1).
  void _paintPerspectiveNoteQuad(
    Canvas canvas,
    HighwayProjection proj, {
    required ArcadeNoteTextureSample sample,
    required double lane,
    required double width,
    required double zNorm,
    double depthScale = 1.0,
    int argb = 0xFFFFFFFF,
    BlendMode blendMode = BlendMode.srcOver,
  }) {
    final worldZ = HighwayProjection.normToWorldZ(zNorm);
    // Crisp 3D capsule depth thickness (`0.56` world Z units, with a minimum
    // screen height floor so mid/far highway Tap/ExTap/Hold/Slide capsules stay
    // bold and unmistakable all the way to the horizon!).
    final totalDeltaZ = 0.56 * depthScale;
    final zBackWorld = math.min(HighwayProjection.zFar, worldZ + totalDeltaZ * 0.433);
    final zFrontWorld =
        math.max(HighwayProjection.zBot, worldZ - totalDeltaZ * 0.567);

    final zBack = zBackWorld / HighwayProjection.zFar;
    final zFront = zFrontWorld / HighwayProjection.zFar;

    final tl = proj.projectGround(lane, zBack);
    final tr = proj.projectGround(lane + width, zBack);
    final br = proj.projectGround(lane + width, zFront);
    final bl = proj.projectGround(lane, zFront);

    // Ensure minimum readable capsule height in screen pixels even at mid/far Z
    final minHalfH = math.max(5.5, 16.5 * proj.scaleAtZ(zNorm)) * depthScale;
    final curSpan = (bl.y - tl.y).abs();
    double topY = tl.y;
    double botY = bl.y;
    if (curSpan < minHalfH * 2.0) {
      final midY = proj.screenYAtZ(zNorm);
      topY = midY - minHalfH * 0.86;
      botY = midY + minHalfH * 1.14;
    }

    _drawTexturedQuad(
      canvas,
      sample.image,
      sample.srcRect,
      tl.x,
      topY,
      tr.x,
      topY,
      br.x,
      botY,
      bl.x,
      botY,
      argb: argb,
      blendMode: blendMode,
    );
  }

  void _paintAirHoldGroundShadow(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas, {
    required bool isActive,
  }) {
    final sdwImg = atlas.airHoldShadow;
    if (sdwImg == null) return;
    final z0 = proj.visualMsToZ(
      timeline.relativeVisualMs(
        note.timeMs,
        currentTimeMs,
        hiSpeedGroup: note.hiSpeedGroup,
      ),
    );
    final z1 = proj.visualMsToZ(
      timeline.relativeVisualMs(
        note.effectiveEndMs,
        currentTimeMs,
        hiSpeedGroup: note.hiSpeedGroup,
      ),
    );
    final effZ0 = (isActive && z0 < 0.0 && z1 >= 0.0) ? 0.0 : z0;
    final seg = proj.clipSegment(
      z0: effZ0,
      lane0: note.lane.toDouble(),
      width0: note.width.toDouble(),
      z1: z1,
      lane1: note.lane.toDouble(),
      width1: note.width.toDouble(),
      minZ: isActive ? 0.0 : proj.safeNearClip,
    );
    if (seg == null) return;

    final aL = proj.projectGround(seg.lane0, seg.z0);
    final aR = proj.projectGround(seg.lane0 + seg.width0, seg.z0);
    final bL = proj.projectGround(seg.lane1, seg.z1);
    final bR = proj.projectGround(seg.lane1 + seg.width1, seg.z1);

    _drawTexturedQuad(
      canvas,
      sdwImg,
      AuthenticStageSpriteSpecs.airHoldShadowCrop,
      bL.x,
      bL.y,
      bR.x,
      bR.y,
      aR.x,
      aR.y,
      aL.x,
      aL.y,
      argb: 0x73FFFFFF,
    );
  }

  void _paintTexturedAirHoldRibbon(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas, {
    required bool isActive,
  }) {
    final z0 = proj.visualMsToZ(
      timeline.relativeVisualMs(
        note.timeMs,
        currentTimeMs,
        hiSpeedGroup: note.hiSpeedGroup,
      ),
    );
    final z1 = proj.visualMsToZ(
      timeline.relativeVisualMs(
        note.effectiveEndMs,
        currentTimeMs,
        hiSpeedGroup: note.hiSpeedGroup,
      ),
    );
    final isDimmed = !isActive && currentTimeMs > note.timeMs + 165.0;
    final effZ0 = (isActive && z0 < 0.0 && z1 >= 0.0) ? 0.0 : z0;
    final seg = proj.clipSegment(
      z0: effZ0,
      lane0: note.lane.toDouble(),
      width0: note.width.toDouble(),
      z1: z1,
      lane1: note.lane.toDouble(),
      width1: note.width.toDouble(),
      minZ: isActive ? 0.0 : proj.safeNearClip,
    );
    if (seg == null) return;

    final steps = math.max(2, proj.perspectiveSubdivisions(seg.z0, seg.z1));
    final zStart = math.min(seg.z0, seg.z1);
    final zEnd = math.max(seg.z0, seg.z1);
    scratch.lastRenderedRibbonNoteIds.add(note.id);
    if (isActive) scratch.lastActiveRibbonNoteIds.add(note.id);
    if (isDimmed) scratch.lastDimmedRibbonNoteIds.add(note.id);
    scratch.lastRibbonLeadingEdge[note.id] = (
      zNorm: zStart,
      lane: seg.lane0,
      width: seg.width0,
    );

    final centerLane = seg.lane0 + seg.width0 * 0.5;
    final ribbonImg = atlas.airHoldSlideJoint;
    final lineImg = atlas.airHoldLine;
    final roofImg = atlas.airHoldRoof;
    final int curtainTopArgb =
        isActive ? 0x6EFFFFFF : (isDimmed ? 0x2890A4B0 : 0x48FFFFFF);
    final int bodyArgb =
        isActive ? 0x8CFFFFFF : (isDimmed ? 0x3690A4B0 : 0x62FFFFFF);
    final int lineArgb =
        isActive ? 0xFFFFFFFF : (isDimmed ? 0x4888B098 : 0xF0FFFFFF);

    for (int s = 0; s < steps; s++) {
      final za = zStart + (zEnd - zStart) * (s / steps);
      final zb = zStart + (zEnd - zStart) * ((s + 1) / steps);

      // Translucent vertical light curtain from Y = 0.30 down to ground Y = 0.0
      final airCenterA = proj.projectAir(centerLane, za, heightUnits: 1.0);
      final airCenterB = proj.projectAir(centerLane, zb, heightUnits: 1.0);
      final grCenterA = proj.projectGround(centerLane, za);
      final grCenterB = proj.projectGround(centerLane, zb);

      if (ribbonImg != null) {
        final wA = HighwayProjection.normToWorldZ(za) * ribbonImg.height;
        final wB = HighwayProjection.normToWorldZ(zb) * ribbonImg.height;
        _drawTexturedQuad(
          canvas,
          ribbonImg,
          Rect.fromLTRB(0, wB, ribbonImg.width.toDouble(), wA),
          airCenterB.x,
          airCenterB.y,
          airCenterA.x,
          airCenterA.y,
          grCenterA.x,
          grCenterA.y,
          grCenterB.x,
          grCenterB.y,
          argb: curtainTopArgb,
          bottomArgb: 0x10FFFFFF,
          repeatY: true,
        );
      }

      // Elevated horizontal Air-Hold body ribbon at Y = 0.30
      final aL = proj.projectAir(seg.lane0 + 0.16, za, heightUnits: 1.0);
      final aR = proj.projectAir(seg.lane0 + seg.width0 - 0.16, za, heightUnits: 1.0);
      final bL = proj.projectAir(seg.lane0 + 0.16, zb, heightUnits: 1.0);
      final bR = proj.projectAir(seg.lane0 + seg.width0 - 0.16, zb, heightUnits: 1.0);
      if (ribbonImg != null) {
        final wA = HighwayProjection.normToWorldZ(za) * ribbonImg.height;
        final wB = HighwayProjection.normToWorldZ(zb) * ribbonImg.height;
        _drawTexturedQuad(
          canvas,
          ribbonImg,
          Rect.fromLTRB(0, wB, ribbonImg.width.toDouble(), wA),
          bL.x,
          bL.y,
          bR.x,
          bR.y,
          aR.x,
          aR.y,
          aL.x,
          aL.y,
          argb: bodyArgb,
          repeatY: true,
        );
      } else {
        // Vector fallback so AirHold ribbon never disappears if DDS is absent.
        scratch.fillPaint
          ..shader = null
          ..blendMode = BlendMode.srcOver
          ..color = isDimmed
              ? const Color(0xFF709080).withValues(alpha: 0.24)
              : ChuniColors.noteAirUp.withValues(alpha: isActive ? 0.65 : 0.42);
        final path = scratch.scratchPath
          ..reset()
          ..moveTo(bL.x, bL.y)
          ..lineTo(bR.x, bR.y)
          ..lineTo(aR.x, aR.y)
          ..lineTo(aL.x, aL.y)
          ..close();
        canvas.drawPath(path, scratch.fillPaint);
      }

      // Center neon-lime guide (`ntt_ahline.dds`)
      if (lineImg != null) {
        final halfL = math.min(0.45, seg.width0 * 0.28);
        final laL = proj.projectAir(centerLane - halfL, za, heightUnits: 1.02);
        final laR = proj.projectAir(centerLane + halfL, za, heightUnits: 1.02);
        final lbL = proj.projectAir(centerLane - halfL, zb, heightUnits: 1.02);
        final lbR = proj.projectAir(centerLane + halfL, zb, heightUnits: 1.02);
        final vA = HighwayProjection.normToWorldZ(za) * lineImg.height;
        final vB = HighwayProjection.normToWorldZ(zb) * lineImg.height;
        _drawTexturedQuad(
          canvas,
          lineImg,
          Rect.fromLTRB(
            AuthenticStageSpriteSpecs.airHoldLineCrop.left,
            vB,
            AuthenticStageSpriteSpecs.airHoldLineCrop.right,
            vA,
          ),
          lbL.x,
          lbL.y,
          lbR.x,
          lbR.y,
          laR.x,
          laR.y,
          laL.x,
          laL.y,
          argb: lineArgb,
          blendMode: BlendMode.plus,
          repeatY: true,
        );
      }
    }

    // Top ridge cap (`ntt_ahroof.dds`) at near edge
    if (roofImg != null) {
      final aL = proj.projectAir(seg.lane0, zStart, heightUnits: 1.05);
      final aR = proj.projectAir(seg.lane0 + seg.width0, zStart, heightUnits: 1.05);
      final bL = proj.projectAir(seg.lane0, math.min(zEnd, zStart + 0.014), heightUnits: 1.05);
      final bR = proj.projectAir(seg.lane0 + seg.width0, math.min(zEnd, zStart + 0.014), heightUnits: 1.05);
      _drawTexturedQuad(
        canvas,
        roofImg,
        Rect.fromLTWH(0, 0, roofImg.width.toDouble(), roofImg.height.toDouble()),
        bL.x,
        bL.y,
        bR.x,
        bR.y,
        aR.x,
        aR.y,
        aL.x,
        aL.y,
        argb: isDimmed ? 0x6690A4B0 : 0xF2FFFFFF,
      );
    }
  }

  void _paintTexturedAirActionPrism(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas,
  ) {
    final z = proj.visualMsToZ(
      timeline.relativeVisualMs(
        note.timeMs,
        currentTimeMs,
        hiSpeedGroup: note.hiSpeedGroup,
      ),
    );
    // Keep unhit AirAction smoothly visible past judge line during late window
    // instead of popping out abruptly at +11ms (`safeNearClip`).
    final minAirZ = proj.safeNearClip - 0.14;
    if (z < minAirZ || z > proj.maxVisibleZ) return;
    final fadeAlpha = z < proj.safeNearClip
        ? ((z - minAirZ) / 0.14).clamp(0.0, 1.0)
        : 1.0;
    final clampedZ = math.max(z, proj.safeNearClip);
    final worldZ = HighwayProjection.normToWorldZ(clampedZ);
    final aByte = (fadeAlpha * 255.0).round().clamp(0, 255);
    final xL = HighwayProjection.laneToWorldX(note.lane.toDouble());
    final xR = HighwayProjection.laneToWorldX((note.lane + note.width).toDouble());

    // Subtle vertical sight lines down to ground plane
    final grL = proj.projectWorld3D(xL, 0.0, worldZ);
    final grR = proj.projectWorld3D(xR, 0.0, worldZ);
    final airL = proj.projectWorld3D(xL, 0.30, worldZ);
    final airR = proj.projectWorld3D(xR, 0.30, worldZ);
    scratch.strokePaint
      ..color = ChuniColors.noteAirAction.withValues(alpha: 0.45 * fadeAlpha)
      ..strokeWidth = math.max(1.2, 2.2 * airL.scale);
    canvas.drawLine(airL.offset, grL.offset, scratch.strokePaint);
    canvas.drawLine(airR.offset, grR.offset, scratch.strokePaint);

    // 3D Floating Prism textured with `ntt_ahact_<WW>.svo`
    final topL = proj.projectWorld3D(xL, 0.36, worldZ + 0.06);
    final topR = proj.projectWorld3D(xR, 0.36, worldZ + 0.06);
    final botR = proj.projectWorld3D(xR, 0.24, worldZ - 0.06);
    final botL = proj.projectWorld3D(xL, 0.24, worldZ - 0.06);

    final sample = atlas.resolveNoteTexture('ahact', note.width);
    if (sample != null) {
      _drawTexturedQuad(
        canvas,
        sample.image,
        sample.srcRect,
        topL.x,
        topL.y,
        topR.x,
        topR.y,
        botR.x,
        botR.y,
        botL.x,
        botL.y,
        argb: (aByte << 24) | 0x00FFFFFF,
      );
    }

    // Additive hot-pink rim (`ntt_ahact_eff.dds`)
    final rimImg = atlas.airActionRim;
    if (rimImg != null) {
      final rimA = (fadeAlpha * 0xC8).round().clamp(0, 255);
      _drawTexturedQuad(
        canvas,
        rimImg,
        Rect.fromLTWH(0, 0, rimImg.width.toDouble(), rimImg.height.toDouble()),
        topL.x - 2,
        topL.y - 2,
        topR.x + 2,
        topR.y - 2,
        botR.x + 2,
        botR.y + 2,
        botL.x - 2,
        botL.y + 2,
        argb: (rimA << 24) | 0x00FF6AD1,
        blendMode: BlendMode.plus,
      );
    }
  }

  /// Renders authentic 3D volumetric Air Up/Down/Slant arrows from
  /// `ntt_airup/airuptilt/airdw/airdwtilt_<WW>.svo` onto a 6-vertex 2-quad
  /// chevron billboard + additive neon bloom (`ntt_airupadd` / `ntt_airdwadd`).
  void _paintTexturedAirArrow3D(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas,
  ) {
    final z = proj.visualMsToZ(
      timeline.relativeVisualMs(
        note.timeMs,
        currentTimeMs,
        hiSpeedGroup: note.hiSpeedGroup,
      ),
    );
    final minAirZ = proj.safeNearClip - 0.14;
    if (z < minAirZ || z > proj.maxVisibleZ) return;
    final fadeAlpha = z < proj.safeNearClip
        ? ((z - minAirZ) / 0.14).clamp(0.0, 1.0)
        : 1.0;
    final clampedZ = math.max(z, proj.safeNearClip);

    final family = NoteTextureAtlas.airFamilyFor(note.type);
    final sample = atlas.resolveNoteTexture(family, note.width) ??
        atlas.resolveNoteTexture('airup', note.width);
    if (sample == null) return;

    final worldZ = HighwayProjection.normToWorldZ(clampedZ);
    final isDown = note.type == NoteType.airDown ||
        note.type == NoteType.airDownLeft ||
        note.type == NoteType.airDownRight;
    final tiltLanes = (note.type == NoteType.airUpLeft ||
            note.type == NoteType.airDownLeft)
        ? -0.58
        : (note.type == NoteType.airUpRight ||
                note.type == NoteType.airDownRight)
            ? 0.58
            : 0.0;

    // Standalone Air anchor line on ground plane
    if (note.parentNoteId == null && atlas.goalLine != null) {
      final anchorL = proj.projectGround(note.lane.toDouble(), clampedZ);
      final anchorR = proj.projectGround((note.lane + note.width).toDouble(), clampedZ);
      scratch.strokePaint
        ..color = (isDown ? ChuniColors.noteAirDown : ChuniColors.noteAirUp)
            .withValues(alpha: 0.72 * fadeAlpha)
        ..strokeWidth = math.max(1.5, 3.0 * anchorL.scale);
      canvas.drawLine(anchorL.offset, anchorR.offset, scratch.strokePaint);
    }

    final inset = math.min(0.18, note.width * 0.08);
    final laneL = note.lane.toDouble() + inset;
    final laneR = (note.lane + note.width).toDouble() - inset;
    final laneC = (laneL + laneR) * 0.5;

    final xL = HighwayProjection.laneToWorldX(laneL);
    final xC = HighwayProjection.laneToWorldX(laneC);
    final xR = HighwayProjection.laneToWorldX(laneR);
    final shearX = tiltLanes / 8.0;

    // Sleek 3D holographic CHUNITHM Air chevron proportions (elevated cleanly
    // above ground notes without oversized edge distortion).
    const double yBase = 0.08;
    const double yWingTop = 0.36;
    final double apexDeltaY = isDown ? -0.10 : 0.11;

    final topL = proj.projectWorld3D(xL + shearX, yWingTop, worldZ);
    final topA = proj.projectWorld3D(xC + shearX, yWingTop + apexDeltaY, worldZ);
    final topR = proj.projectWorld3D(xR + shearX, yWingTop, worldZ);
    final botL = proj.projectWorld3D(xL, yBase, worldZ);
    final botA = proj.projectWorld3D(xC, math.max(0.02, yBase + apexDeltaY * 0.55), worldZ);
    final botR = proj.projectWorld3D(xR, yBase, worldZ);

    // 1. Primary 3D volumetric arrow body + translucent motion skirt
    final bodyA = (0xFA * fadeAlpha).round().clamp(0, 255);
    _drawTexturedChevronBillboard(
      canvas,
      sample.image,
      sample.srcRect,
      topLeft: topL,
      topApex: topA,
      topRight: topR,
      botLeft: botL,
      botApex: botA,
      botRight: botR,
      argb: (bodyA << 24) | 0x00FFFFFF,
      blendMode: BlendMode.srcOver,
    );

    // 2. Self-luminous arcade neon bloom (`ntt_airupadd` / `ntt_airdwadd`, `BlendMode.plus`)
    if (sample.additiveImage != null && sample.additiveSrcRect != null) {
      final pulse = 0.72 + 0.28 * math.sin(_timeSec * 10.0 + note.id * 0.5);
      final aByte = (pulse * 225 * fadeAlpha).round().clamp(0, 255);
      final bloomTint = isDown ? 0x00FF75EC : 0x0055FF40;
      _drawTexturedChevronBillboard(
        canvas,
        sample.additiveImage!,
        sample.additiveSrcRect!,
        topLeft: topL,
        topApex: topA,
        topRight: topR,
        botLeft: botL,
        botApex: botA,
        botRight: botR,
        argb: (aByte << 24) | bloomTint,
        blendMode: BlendMode.plus,
      );
    }
  }

  // ===========================================================================
  // PASS 3: Additive Starbursts, Cross-Flares, Continuous Slide/Hold Sparks
  //         & Authentic Judge Art Popups (`CHU_EF_Tap_text_v10.afb`)
  // ===========================================================================

  void _paintAuthenticHitFxPass3(
    Canvas canvas,
    Size size,
    HighwayProjection proj,
    SoflanTimeline timeline,
    double nowVisualMs,
    int laneMask16,
    double judgePulse,
    NoteTextureAtlas? atlas, {
    required bool usedShader,
  }) {
    final scaleRef = (size.width / 1920.0).clamp(0.45, 1.35);

    // 1. Continuous Hold / Slide Lock Sparks (`CHU_EF_Slide_Keep_v10.afb`, `BlendMode.plus`)
    if (atlas != null && snapshot.activeNoteIds.isNotEmpty) {
      for (int i = 0; i < chart.notes.length; i++) {
        final note = chart.notes[i];
        if (!snapshot.activeNoteIds.contains(note.id)) continue;
        if (note.type != NoteType.hold &&
            note.type != NoteType.slide &&
            note.type != NoteType.slideCurve) {
          continue;
        }
        final isSlide =
            note.type == NoteType.slide || note.type == NoteType.slideCurve;
        final (l, w) = isSlide
            ? _sampleSlideSpanAt(note, currentTimeMs)
            : (note.lane.toDouble(), note.width.toDouble());
        final pCenter = proj.projectGround(l + w * 0.5, 0.0);
        final tint = isSlide ? const Color(0xFF00E5FF) : const Color(0xFFFFD54F);

        if (atlas.slideKeepRing != null) {
          final ring = atlas.slideKeepRing!;
          final diam = (140.0 + 18.0 * math.sin(_timeSec * 18.0)) * scaleRef;
          scratch.texturePaint
            ..blendMode = BlendMode.plus
            ..color = const Color(0xD8FFFFFF)
            ..colorFilter = ColorFilter.mode(tint, BlendMode.modulate);
          canvas.drawImageRect(
            ring,
            Rect.fromLTWH(0, 0, ring.width.toDouble(), ring.height.toDouble()),
            Rect.fromCenter(center: pCenter.offset, width: diam, height: diam),
            scratch.texturePaint,
          );
        }
        if (atlas.slideKeepBall != null) {
          final ball = atlas.slideKeepBall!;
          final sz = 84.0 * scaleRef;
          scratch.texturePaint
            ..blendMode = BlendMode.plus
            ..color = const Color(0xF0FFFFFF)
            ..colorFilter = null;
          canvas.drawImageRect(
            ball,
            Rect.fromLTWH(0, 0, ball.width.toDouble(), ball.height.toDouble()),
            Rect.fromCenter(center: pCenter.offset, width: sz, height: sz),
            scratch.texturePaint,
          );
        }
        if (atlas.slideKeepLightning != null) {
          final lt = atlas.slideKeepLightning!;
          final frame = (_timeSec * 30.0).floor() % 16;
          final col = frame % 4;
          final row = frame ~/ 4;
          final cw = lt.width / 4.0;
          final ch = lt.height / 4.0;
          final sz = 160.0 * scaleRef;
          scratch.texturePaint
            ..blendMode = BlendMode.plus
            ..color = const Color(0xE8FFFFFF)
            ..colorFilter = ColorFilter.mode(tint, BlendMode.modulate);
          canvas.drawImageRect(
            lt,
            Rect.fromLTWH(col * cw, row * ch, cw, ch),
            Rect.fromCenter(center: pCenter.offset, width: sz, height: sz),
            scratch.texturePaint,
          );
        }
        scratch.texturePaint.colorFilter = null;
      }
    }

    // 2. Per-Hit Starburst Flipbooks, Cross-Flares & Air Bursts (`BlendMode.plus`)
    final hasAuthenticFx = atlas != null &&
        (atlas.tapBombYellow != null ||
            atlas.tapReactionJC != null ||
            atlas.tapUzuJC != null);

    if (hasAuthenticFx) {
      final events = scratch.recentEventsBuffer;
      for (int i = events.length - 1; i >= 0; i--) {
        final ev = events[i];
        final age = currentTimeMs - ev.timeMs;
        if (age < 0 || age > _tapReactionJcMs || ev.kind == JudgeKind.miss) {
          continue;
        }
        final laneCenter = ev.lane + ev.width * 0.5;
        final rawAnchor = ev.isAir
            ? proj.projectAir(laneCenter, 0.0, heightUnits: 1.05)
            : proj.projectGround(laneCenter, 0.0);
        // Lift ground starburst slightly above the slider bezel so the full
        // golden radial flare shines unobstructed across the judge line!
        final anchorOffset = ev.isAir
            ? rawAnchor.offset
            : Offset(rawAnchor.x, rawAnchor.y - 16.0 * scaleRef);

        // 2a. 60fps 8x8 Starburst Flipbook (`CHU_EF_Tap_reaction_v20.afb`)
        final ui.Image? flipbook = ev.kind == JudgeKind.justiceCritical
            ? atlas.tapReactionJC
            : ev.kind == JudgeKind.justice
                ? atlas.tapReactionJ
                : atlas.tapReactionA;
        final maxFrames = ev.kind == JudgeKind.justiceCritical ? 28 : 25;
        final frameIdx = (age / 16.667).floor();

        if (flipbook != null && frameIdx >= 0 && frameIdx < maxFrames) {
          final col = frameIdx % 8;
          final row = frameIdx ~/ 8;
          final cw = flipbook.width / 8.0;
          final ch = flipbook.height / 8.0;
          final sz = 310.0 * scaleRef;
          scratch.texturePaint
            ..blendMode = BlendMode.plus
            ..color = const Color(0xFAFFFFFF)
            ..colorFilter = null;
          canvas.drawImageRect(
            flipbook,
            Rect.fromLTWH(col * cw, row * ch, cw, ch),
            Rect.fromCenter(center: anchorOffset, width: sz, height: sz),
            scratch.texturePaint,
          );
        } else if (age <= _tapReactionOtherMs) {
          // Low-VRAM modular Tap reaction (`CHU_EF_Tap_reaction_v10.afb`)
          final t = (age / _tapReactionOtherMs).clamp(0.0, 1.0);
          final alpha = (1.0 - t).clamp(0.0, 1.0);
          final uzu = ev.kind == JudgeKind.justiceCritical
              ? atlas.tapUzuJC
              : ev.kind == JudgeKind.justice
                  ? atlas.tapUzuJ
                  : atlas.tapUzuA;
          if (uzu != null) {
            final sz = (120.0 + 165.0 * t) * scaleRef;
            canvas.save();
            canvas.translate(anchorOffset.dx, anchorOffset.dy);
            canvas.rotate(t * 1.4);
            scratch.texturePaint
              ..blendMode = BlendMode.plus
              ..color = Color.fromRGBO(255, 255, 255, alpha * 0.92)
              ..colorFilter = null;
            canvas.drawImageRect(
              uzu,
              Rect.fromLTWH(0, 0, uzu.width.toDouble(), uzu.height.toDouble()),
              Rect.fromCenter(center: Offset.zero, width: sz, height: sz),
              scratch.texturePaint,
            );
            canvas.restore();
          }
          if (atlas.tapHamonRing != null) {
            final ring = atlas.tapHamonRing!;
            final sz = (95.0 + 190.0 * t) * scaleRef;
            scratch.texturePaint
              ..blendMode = BlendMode.plus
              ..color = Color.fromRGBO(255, 240, 160, alpha * 0.85)
              ..colorFilter = null;
            canvas.drawImageRect(
              ring,
              Rect.fromLTWH(0, 0, ring.width.toDouble(), ring.height.toDouble()),
              Rect.fromCenter(center: anchorOffset, width: sz, height: sz),
              scratch.texturePaint,
            );
          }
        }

        // 2b. Instantaneous 4-Point Cross-Flare Punch (`CHU_EF_Tap_bomb_v10.afb`)
        if (age <= _crossFlareDurationMs) {
          final flare = ev.kind == JudgeKind.justiceCritical
              ? atlas.tapBombYellow
              : ev.kind == JudgeKind.justice
                  ? atlas.tapBombOrange
                  : atlas.tapBombGreen;
          if (flare != null) {
            final u = (age / _crossFlareDurationMs).clamp(0.0, 1.0);
            final easeQuad = 1.0 - (1.0 - u) * (1.0 - u);
            final scale = (0.65 + 1.15 * easeQuad) *
                (ev.kind == JudgeKind.justiceCritical ? 1.35 : 1.0);
            final sz = 156.0 * scale * scaleRef;
            final alpha = (1.0 - u).clamp(0.0, 1.0);
            canvas.save();
            canvas.translate(anchorOffset.dx, anchorOffset.dy);
            canvas.rotate(u * 0.35);
            scratch.texturePaint
              ..blendMode = BlendMode.plus
              ..color = Color.fromRGBO(255, 255, 255, alpha)
              ..colorFilter = null;
            canvas.drawImageRect(
              flare,
              Rect.fromLTWH(
                0,
                0,
                flare.width.toDouble(),
                flare.height.toDouble(),
              ),
              Rect.fromCenter(center: Offset.zero, width: sz, height: sz),
              scratch.texturePaint,
            );
            canvas.restore();
          }
        }

        // 2c. Elevated 3D Air Hit Burst (`chu_ef_air_bomb_01.afb`)
        if (ev.isAir && age <= 260.0) {
          final u = (age / 260.0).clamp(0.0, 1.0);
          final alpha = (1.0 - u).clamp(0.0, 1.0);
          final belt = atlas.airBombBelt ?? atlas.airDownBombBelt;
          if (belt != null) {
            final pL = proj.projectAir(ev.lane.toDouble(), 0.0, heightUnits: 1.05);
            final pR = proj.projectAir(
              (ev.lane + ev.width).toDouble(),
              0.0,
              heightUnits: 1.05,
            );
            final beltW = math.max(120.0 * scaleRef, (pR.x - pL.x) * (1.25 + 0.55 * u));
            final beltH = (62.0 + 38.0 * u) * scaleRef;
            scratch.texturePaint
              ..blendMode = BlendMode.plus
              ..color = Color.fromRGBO(180, 255, 160, alpha * 0.92)
              ..colorFilter = null;
            canvas.drawImageRect(
              belt,
              Rect.fromLTWH(0, 0, belt.width.toDouble(), belt.height.toDouble()),
              Rect.fromCenter(center: anchorOffset, width: beltW, height: beltH),
              scratch.texturePaint,
            );
          }
          if (atlas.airBombGlowline != null) {
            final gl = atlas.airBombGlowline!;
            final glW = 46.0 * scaleRef;
            final glH = (190.0 + 80.0 * u) * scaleRef;
            scratch.texturePaint
              ..blendMode = BlendMode.plus
              ..color = Color.fromRGBO(210, 255, 175, alpha * 0.85)
              ..colorFilter = null;
            canvas.drawImageRect(
              gl,
              Rect.fromLTWH(0, 0, gl.width.toDouble(), gl.height.toDouble()),
              Rect.fromCenter(center: anchorOffset, width: glW, height: glH),
              scratch.texturePaint,
            );
          }
        }
      }
      scratch.texturePaint
        ..blendMode = BlendMode.srcOver
        ..colorFilter = null;
      return;
    }

    // Headless unit-test vector FX fallback
    final fxBatch = scratch.fxBatch..reset();
    for (int lane = 0; lane < HighwayProjection.laneCount; lane++) {
      if ((laneMask16 & (1 << lane)) == 0) continue;
      final upperOn = (inputState.sliderMask32 & (1 << (lane * 2))) != 0;
      final pL = proj.projectGround(lane.toDouble(), 0.0);
      final pR = proj.projectGround((lane + 1).toDouble(), 0.0);
      final glowColor =
          upperOn ? ChuniColors.goldAccent : ChuniColors.cyanAccent;
      fxBatch.addQuad(
        pL.x, pL.y - 6.0, pR.x, pR.y - 6.0, pR.x, pR.y + 6.0, pL.x, pL.y + 6.0,
        glowColor.withValues(alpha: 0.85).toARGB32(),
      );
    }

    final fallbackEvents = scratch.recentEventsBuffer;
    for (int i = fallbackEvents.length - 1; i >= 0; i--) {
      final ev = fallbackEvents[i];
      final age = currentTimeMs - ev.timeMs;
      if (age < 0 || age > _exBurstDurationMs || ev.kind == JudgeKind.miss) {
        continue;
      }
      final judgeColor = ChuniColors.forJudge(ev.kind);
      if (age <= _hitColumnDurationMs) {
        final t = age / _hitColumnDurationMs;
        final alpha =
            (1.0 - t) * (ev.kind == JudgeKind.justiceCritical ? 0.72 : 0.48);
        final colHeight = (95.0 + 55.0 * (1.0 - t)) * (ev.isAir ? 1.35 : 1.0);
        final pL = proj.projectGround(ev.lane.toDouble(), 0.0);
        final pR = proj.projectGround((ev.lane + ev.width).toDouble(), 0.0);
        fxBatch.addGradientQuad(
          pL.x, pL.y - colHeight, pR.x, pR.y - colHeight, pR.x, pR.y + 4.0, pL.x, pL.y + 4.0,
          judgeColor.withValues(alpha: 0.0).toARGB32(),
          judgeColor.withValues(alpha: alpha).toARGB32(),
        );
      }
    }
    fxBatch.flush(canvas, scratch.vertexPaint);

    if (usedShader) {
      final fxShader = shaderHost?.fxShader;
      if (fxShader != null) {
        try {
          _uploadSharedShaderUniforms(
            fxShader,
            size: size,
            proj: proj,
            nowVisualMs: nowVisualMs,
            laneMask16: laneMask16,
            renderMode: HighwayShaderUniforms.modeFxOverlay,
          );
          scratch.fxShaderPaint.shader = fxShader;
          canvas.drawRect(Offset.zero & size, scratch.fxShaderPaint);
        } catch (_) {
          shaderHost?.markRuntimeFailure();
        }
      }
    }
  }

  // ===========================================================================
  // Authentic Judge Art Popups (`CHU_EF_Tap_text_v10.afb` & AirAction Arch)
  // ===========================================================================

  void _paintAuthenticJudgePopups(
    Canvas canvas,
    Size size,
    HighwayProjection proj,
    NoteTextureAtlas? atlas,
  ) {
    scratch.lastPaintedJudgePopups.clear();
    if (settings.judgeDisplayMode == JudgeDisplayMode.off) return;

    final events = scratch.recentEventsBuffer;
    if (events.isEmpty) return;

    final judgeSheet = atlas?.judgeTextAtlas;
    final airArchSheet = atlas?.judgeAirActionArch;
    final airFLSheet = atlas?.judgeAirActionFL;
    final scaleRef = (size.height / 1080.0).clamp(0.45, 1.35);
    final flMode = settings.effectiveFastLateDisplayMode;

    // Deduplicate overlapping adjacent popups (newest wins) so rapid streams
    // & simultaneous chord hits stay razor-sharp without illegible stacking.
    final startIdx = math.max(0, events.length - 24);
    final selected = <JudgeEvent>[];
    for (int i = events.length - 1; i >= startIdx; i--) {
      final ev = events[i];
      if (!settings.judgeDisplayMode.shouldDisplay(ev.kind)) continue;
      final age = currentTimeMs - ev.timeMs;
      if (age < 0.0 || age > _judgePopupLifetimeMs) continue;
      final laneC = ev.lane + ev.width * 0.5;
      final collides = selected.any(
        (o) =>
            o.isAir == ev.isAir &&
            (o.lane + o.width * 0.5 - laneC).abs() < 2.6,
      );
      if (!collides) selected.add(ev);
      if (selected.length >= 10) break;
    }

    if (selected.isEmpty) return;

    final judgePos = settings.judgePosition;
    final double depthScale =
        proj.scaleAtZ(judgePos.zNorm).clamp(0.68, 1.08).toDouble();

    for (int i = selected.length - 1; i >= 0; i--) {
      final ev = selected[i];
      final age = (currentTimeMs - ev.timeMs).clamp(0.0, _judgePopupLifetimeMs);

      // Authentic 4-phase CHUNITHM bounce-pop curve (`0..400ms`):
      // Frame 0 starts immediately visible (`alpha >= 0.62`), pops `0.62 -> 1.18 -> 1.00`,
      // holds crisply with subtle upward float, then fades out smoothly!
      final double scale;
      final double alpha;
      final double yOffsetPx;
      if (age < 55.0) {
        final u = age / 55.0;
        scale = 0.62 + 0.56 * (1.0 - (1.0 - u) * (1.0 - u));
        alpha = (0.62 + 0.38 * (age / 25.0)).clamp(0.62, 1.0);
        yOffsetPx = -10.0 * u;
      } else if (age < 115.0) {
        final u = (age - 55.0) / 60.0;
        scale = 1.18 - 0.18 * u;
        alpha = 1.0;
        yOffsetPx = -10.0;
      } else if (age < 280.0) {
        scale = 1.0;
        alpha = 1.0;
        yOffsetPx = -10.0 - 3.0 * ((age - 115.0) / 165.0);
      } else {
        final u = (age - 280.0) / 120.0;
        scale = 1.0 + 0.04 * u;
        alpha = (1.0 - u * u).clamp(0.0, 1.0);
        yOffsetPx = -13.0 - 6.0 * u;
      }
      if (alpha <= 0.01) continue;

      final laneCenter = ev.lane + ev.width * 0.5;
      final anchor = ev.isAir
          ? proj.projectAir(
              laneCenter,
              judgePos.zNorm * 0.55,
              heightUnits: judgePos.airHeightUnits,
            )
          : proj.projectGround(laneCenter, judgePos.zNorm);

      // Keep popup safely inside highway width at this depth
      final leftEdge = proj.screenXAt(0.8, ev.isAir ? judgePos.zNorm * 0.55 : judgePos.zNorm);
      final rightEdge = proj.screenXAt(15.2, ev.isAir ? judgePos.zNorm * 0.55 : judgePos.zNorm);
      final minX = math.max(size.width * 0.10, math.min(leftEdge, rightEdge));
      final maxX = math.min(size.width * 0.90, math.max(leftEdge, rightEdge));
      final px = minX < maxX
          ? anchor.x.clamp(minX, maxX).toDouble()
          : proj.centerX;

      final showFL = flMode.shouldDisplayFor(ev.kind, ev.deltaMs);
      final isFast = showFL && ev.isFastTiming;
      final isLate = showFL && ev.isLateTiming;

      final minSafeY = proj.vanishingY + 26.0 * scaleRef;
      final maxSafeY = proj.judgeY - 26.0 * scaleRef;

      if (judgeSheet == null) {
        final py = (anchor.y + yOffsetPx * scaleRef)
            .clamp(minSafeY, math.max(minSafeY, maxSafeY))
            .toDouble();
        _paintSingleJudgeVectorFallback(
          canvas,
          kind: ev.kind,
          px: px,
          py: py,
          scale: scale * depthScale,
          alpha: alpha,
          showFast: isFast,
          showLate: isLate,
        );
        scratch.lastPaintedJudgePopups.add(
          PaintedJudgePopupTelemetry(
            noteId: ev.noteId,
            kind: ev.kind,
            x: px,
            y: py,
            scale: scale * depthScale,
            alpha: alpha,
            showFast: isFast,
            showLate: isLate,
            usedSprite: false,
          ),
        );
        continue;
      }

      // Crowned Air Arch Emblem for Air hits when `CHU_EF_Tap_textAirAction_v10.afb` is loaded
      if (ev.isAir && airArchSheet != null) {
        final archSrc = AuthenticStageSpriteSpecs.airArchRectFor(ev.kind);
        final archH = 112.0 * scaleRef * depthScale * scale;
        final archW = archH * (archSrc.width / archSrc.height);
        final py = (anchor.y + yOffsetPx * scaleRef)
            .clamp(
              proj.vanishingY + archH * 0.45 + 6.0,
              math.max(
                proj.vanishingY + archH * 0.45 + 6.0,
                proj.judgeY - archH * 0.55 - 16.0 * scaleRef,
              ),
            )
            .toDouble();
        final dst = Rect.fromCenter(
          center: Offset(px, py),
          width: archW,
          height: archH,
        );
        scratch.texturePaint
          ..blendMode = BlendMode.srcOver
          ..color = Color.fromRGBO(255, 255, 255, alpha)
          ..colorFilter = null;
        canvas.drawImageRect(airArchSheet, archSrc, dst, scratch.texturePaint);

        if (showFL && airFLSheet != null) {
          final flSrc = isFast
              ? AuthenticStageSpriteSpecs.airArchFast
              : AuthenticStageSpriteSpecs.airArchLate;
          canvas.drawImageRect(airFLSheet, flSrc, dst, scratch.texturePaint);
        }
        scratch.lastPaintedJudgePopups.add(
          PaintedJudgePopupTelemetry(
            noteId: ev.noteId,
            kind: ev.kind,
            x: px,
            y: py,
            scale: scale * depthScale,
            alpha: alpha,
            showFast: isFast,
            showLate: isLate,
            usedSprite: true,
          ),
        );
        continue;
      }

      // Authentic Ground Judge Sprite (`chu_ef_textset.dds` — all 12 original crops!)
      final baseSrc = AuthenticStageSpriteSpecs.judgeRectFor(
        ev.kind,
        showFastLate: showFL,
        isFast: isFast,
        isLate: isLate,
      );
      final drawW = baseSrc.width * 0.86 * scaleRef * depthScale * scale;
      final drawH = baseSrc.height * 0.86 * scaleRef * depthScale * scale;
      final topClamp = proj.vanishingY + drawH * 0.52 + 6.0;
      final botClamp = proj.judgeY - drawH * 0.58 - 14.0 * scaleRef;
      final py = (anchor.y + yOffsetPx * scaleRef)
          .clamp(topClamp, math.max(topClamp, botClamp))
          .toDouble();
      final dst = Rect.fromCenter(
        center: Offset(px, py),
        width: drawW,
        height: drawH,
      );

      scratch.texturePaint
        ..blendMode = BlendMode.srcOver
        ..color = Color.fromRGBO(255, 255, 255, alpha)
        ..colorFilter = null;
      canvas.drawImageRect(judgeSheet, baseSrc, dst, scratch.texturePaint);

      // Subtle golden additive gleam using the EXACT SAME `baseSrc` sprite
      // (NEVER overlay `chu_ef_textset_v10_heaven.dds` which spells "HEAVEN").
      if (ev.kind == JudgeKind.justiceCritical) {
        final shimmerAlpha =
            (0.20 + 0.16 * math.sin(age * 0.045)).clamp(0.0, 0.36) * alpha;
        scratch.texturePaint
          ..blendMode = BlendMode.plus
          ..color = Color.fromRGBO(255, 244, 175, shimmerAlpha)
          ..colorFilter = null;
        canvas.drawImageRect(judgeSheet, baseSrc, dst, scratch.texturePaint);
        scratch.texturePaint.blendMode = BlendMode.srcOver;
      }

      scratch.lastPaintedJudgePopups.add(
        PaintedJudgePopupTelemetry(
          noteId: ev.noteId,
          kind: ev.kind,
          x: px,
          y: py,
          scale: scale * depthScale,
          alpha: alpha,
          showFast: isFast,
          showLate: isLate,
          usedSprite: true,
        ),
      );
    }
  }

  void _paintSingleJudgeVectorFallback(
    Canvas canvas, {
    required JudgeKind kind,
    required double px,
    required double py,
    required double scale,
    required double alpha,
    required bool showFast,
    required bool showLate,
  }) {
    final painter = scratch.judgePainterFor(kind);
    canvas.save();
    canvas.translate(px, py);
    canvas.scale(scale, scale);
    if (alpha < 0.99) {
      canvas.saveLayer(
        Rect.fromCenter(
          center: Offset.zero,
          width: painter.width + 32,
          height: painter.height + 64,
        ),
        Paint()..color = Color.fromRGBO(255, 255, 255, alpha),
      );
    }
    if (showFast || showLate) {
      final flPainter = scratch.deltaPainterFor(
        showFast ? 'FAST' : 'LATE',
        showFast ? const Color(0xFF47C8FF) : const Color(0xFFFF5C77),
      );
      flPainter.paint(
        canvas,
        Offset(-flPainter.width * 0.5, -painter.height * 0.5 - flPainter.height - 2.0),
      );
    }
    painter.paint(canvas, Offset(-painter.width * 0.5, -painter.height * 0.5));
    if (alpha < 0.99) {
      canvas.restore();
    }
    canvas.restore();
  }

  // ===========================================================================
  // Headless Unit-Test & Shader Mode 0 Fallback Pipeline (Preserved Intact)
  // ===========================================================================

  void _uploadSharedShaderUniforms(
    ui.FragmentShader shader, {
    required Size size,
    required HighwayProjection proj,
    required double nowVisualMs,
    required int laneMask16,
    required double renderMode,
  }) {
    final bpm = chart.baseBpm > 1.0 ? chart.baseBpm : 120.0;
    final msPerBeat = 60000.0 / bpm;
    final msPerMeasure = msPerBeat * 4.0;
    final beatPhase = (currentTimeMs / msPerBeat) % 1.0;
    final measureIntervalZ = math.max(0.35, msPerMeasure * proj.kz);
    final measureScrollZ = (nowVisualMs * proj.kz) % measureIntervalZ;

    final laneMaskLo = (laneMask16 & 0xFF).toDouble();
    final laneMaskHi = ((laneMask16 >>> 8) & 0xFF).toDouble();
    final airMask = (inputState.airMask6 & 0x3F).toDouble();
    final airPulse = inputState.airMotion.toDouble().clamp(-1.0, 1.0);
    final fever = snapshot.gaugeRatio >= 0.70 ? 1.0 : snapshot.gaugeRatio / 0.70;

    shader.setFloat(HighwayShaderUniforms.viewportOriginX, proj.viewportOrigin.dx);
    shader.setFloat(HighwayShaderUniforms.viewportOriginY, proj.viewportOrigin.dy);
    shader.setFloat(HighwayShaderUniforms.viewportWidth, size.width);
    shader.setFloat(HighwayShaderUniforms.viewportHeight, size.height);

    shader.setFloat(HighwayShaderUniforms.camHeight, HighwayProjection.camHeight);
    shader.setFloat(HighwayShaderUniforms.camBack, HighwayProjection.camBack);
    shader.setFloat(HighwayShaderUniforms.camSinTheta, HighwayProjection.sinTheta);
    shader.setFloat(HighwayShaderUniforms.camCosTheta, HighwayProjection.cosTheta);

    shader.setFloat(HighwayShaderUniforms.projFx, HighwayProjection.fx);
    shader.setFloat(HighwayShaderUniforms.projFy, HighwayProjection.fy);
    shader.setFloat(HighwayShaderUniforms.projZFar, HighwayProjection.zFar);
    shader.setFloat(HighwayShaderUniforms.projZCover, proj.zCover);

    shader.setFloat(HighwayShaderUniforms.renderMode, renderMode);
    shader.setFloat(HighwayShaderUniforms.timeSec, _timeSec);
    shader.setFloat(HighwayShaderUniforms.beatPhase, beatPhase < 0 ? 0.0 : beatPhase);
    shader.setFloat(HighwayShaderUniforms.measureScrollZ, measureScrollZ);

    shader.setFloat(HighwayShaderUniforms.laneMaskLo, laneMaskLo);
    shader.setFloat(HighwayShaderUniforms.laneMaskHi, laneMaskHi);
    shader.setFloat(HighwayShaderUniforms.airMask6, airMask);
    shader.setFloat(HighwayShaderUniforms.airMotionPulse, airPulse);

    shader.setFloat(HighwayShaderUniforms.glowIntensity, 1.0);
    shader.setFloat(HighwayShaderUniforms.coverAlpha, 0.92);
    shader.setFloat(HighwayShaderUniforms.measureIntervalZ, measureIntervalZ);
    shader.setFloat(HighwayShaderUniforms.gaugeFever, fever.clamp(0.0, 1.0));

    double b0L = -1.0, b0K = 0.0;
    double b1L = -1.0, b1K = 0.0;
    double b2L = -1.0, b2K = 0.0;
    double b3L = -1.0, b3K = 0.0;
    int slot = 0;
    final shaderEvents = scratch.recentEventsBuffer;
    for (int i = shaderEvents.length - 1; i >= 0 && slot < 4; i--) {
      final ev = shaderEvents[i];
      final ageMs = currentTimeMs - ev.timeMs;
      if (ageMs < 0.0 || ageMs >= _exBurstDurationMs || ev.kind == JudgeKind.miss) {
        continue;
      }
      final ageNorm = (ageMs / _exBurstDurationMs).clamp(0.001, 0.989);
      final laneCenter = ev.lane + ev.width * 0.5;
      final kindAge = ev.kind.index.toDouble() + ageNorm;
      if (slot == 0) {
        b0L = laneCenter;
        b0K = kindAge;
      } else if (slot == 1) {
        b1L = laneCenter;
        b1K = kindAge;
      } else if (slot == 2) {
        b2L = laneCenter;
        b2K = kindAge;
      } else {
        b3L = laneCenter;
        b3K = kindAge;
      }
      slot++;
    }
    shader.setFloat(HighwayShaderUniforms.hitBurst0Lane, b0L);
    shader.setFloat(HighwayShaderUniforms.hitBurst0KindAge, b0K);
    shader.setFloat(HighwayShaderUniforms.hitBurst1Lane, b1L);
    shader.setFloat(HighwayShaderUniforms.hitBurst1KindAge, b1K);
    shader.setFloat(HighwayShaderUniforms.hitBurst2Lane, b2L);
    shader.setFloat(HighwayShaderUniforms.hitBurst2KindAge, b2K);
    shader.setFloat(HighwayShaderUniforms.hitBurst3Lane, b3L);
    shader.setFloat(HighwayShaderUniforms.hitBurst3KindAge, b3K);
  }

  bool _paintHighwayShaderPass1(
    Canvas canvas,
    Size size,
    HighwayProjection proj,
    double nowVisualMs,
    int laneMask16,
  ) {
    final host = shaderHost;
    final shader = host?.shader;
    if (host == null ||
        shader == null ||
        host.isFallback ||
        proj.isLayoutDocked) {
      return false;
    }
    try {
      _uploadSharedShaderUniforms(
        shader,
        size: size,
        proj: proj,
        nowVisualMs: nowVisualMs,
        laneMask16: laneMask16,
        renderMode: HighwayShaderUniforms.modeHighway,
      );
      scratch.shaderPaint.shader = shader;
      canvas.drawRect(Offset.zero & size, scratch.shaderPaint);
      return true;
    } catch (_) {
      host.markRuntimeFailure();
      return false;
    }
  }

  void _paintHighwayFallbackPass1(
    Canvas canvas,
    Size size,
    HighwayProjection proj,
    double nowVisualMs,
    int laneMask16,
    double judgePulse,
  ) {
    scratch.fillPaint
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF152950),
          Color(0xFF1E3A6E),
          Color(0xFF0E1B36),
        ],
      ).createShader(Offset.zero & size)
      ..blendMode = BlendMode.srcOver;
    canvas.drawRect(Offset.zero & size, scratch.fillPaint);
    scratch.fillPaint.shader = null;

    final batch = scratch.bgBatch..reset();
    final zNearNorm = proj.safeNearClip;
    const zFarNorm = 1.0;

    final colEvenTop = const Color(0xCC0A1124).toARGB32();
    final colEvenBot = const Color(0xEB0E1833).toARGB32();
    final colOddTop = const Color(0xCC0F1930).toARGB32();
    final colOddBot = const Color(0xEB152445).toARGB32();

    for (int lane = 0; lane < HighwayProjection.laneCount; lane++) {
      final tl = proj.projectGround(lane.toDouble(), zFarNorm);
      final tr = proj.projectGround((lane + 1).toDouble(), zFarNorm);
      final br = proj.projectGround((lane + 1).toDouble(), zNearNorm);
      final bl = proj.projectGround(lane.toDouble(), zNearNorm);
      final isOdd = (lane & 1) == 1;
      batch.addGradientQuad(
        tl.x, tl.y, tr.x, tr.y, br.x, br.y, bl.x, bl.y,
        isOdd ? colOddTop : colEvenTop,
        isOdd ? colOddBot : colEvenBot,
      );
    }
    batch.flush(canvas, scratch.vertexPaint);

    for (int i = 0; i <= HighwayProjection.laneCount; i++) {
      final isEdge = i == 0 || i == HighwayProjection.laneCount;
      final isMajor = (i % 4) == 0;
      final top = proj.projectGround(i.toDouble(), zFarNorm);
      final bot = proj.projectGround(i.toDouble(), zNearNorm);
      scratch.strokePaint
        ..color = isEdge
            ? const Color(0xFFFFB800).withValues(alpha: 0.88)
            : isMajor
                ? const Color(0xFFFF9100).withValues(alpha: 0.45)
                : const Color(0xFF42639E).withValues(alpha: 0.26)
        ..strokeWidth = isEdge ? 2.4 : (isMajor ? 1.5 : 0.85);
      canvas.drawLine(top.offset, bot.offset, scratch.strokePaint);
    }

    if (settings.trackCoverRatio > 0.001) {
      final topL = proj.projectGround(0.0, 1.0);
      final topR = proj.projectGround(16.0, 1.0);
      final botL = proj.projectGround(0.0, proj.maxVisibleZ);
      final botR = proj.projectGround(16.0, proj.maxVisibleZ);
      final path = scratch.scratchPath
        ..reset()
        ..moveTo(topL.x - 4, topL.y - 2)
        ..lineTo(topR.x + 4, topR.y - 2)
        ..lineTo(botR.x + 4, botR.y)
        ..lineTo(botL.x - 4, botL.y)
        ..close();
      scratch.fillPaint
        ..shader = null
        ..color = const Color(0xEB0E1528);
      canvas.drawPath(path, scratch.fillPaint);
      scratch.strokePaint
        ..color = const Color(0xFFFFE100).withValues(alpha: 0.94)
        ..strokeWidth = 2.6;
      canvas.drawLine(
        Offset(botL.x - 4, botL.y),
        Offset(botR.x + 4, botR.y),
        scratch.strokePaint,
      );
    }
  }

  void _emitAllNotesToSortedBatch(
    ZeroGcQuadBatch batch,
    HighwayProjection proj,
    SoflanChartIndex chartIdx,
    SoflanTimeline timeline,
  ) {
    final activeIds = snapshot.activeNoteIds;
    final completedIds = snapshot.completedNoteIds;
    final nowPhi0 = timeline.visualPositionMs(currentTimeMs);
    final phiLow0 = nowPhi0 + HighwayProjection.zBot / proj.kz;
    final phiHigh0 = nowPhi0 + proj.zCover / proj.kz;

    final notes = chart.notes;
    for (int i = 0; i < notes.length; i++) {
      final note = notes[i];
      if (note.hiSpeedGroup == 0) {
        if (chartIdx.suffixPhiMin[i] > phiHigh0 &&
            chartIdx.notePhiMin[i] > phiHigh0) {
          if (chart.speedEvents.every((e) => e.hiSpeedGroup == 0)) break;
        }
        if (chartIdx.notePhiMax[i] < phiLow0 ||
            chartIdx.notePhiMin[i] > phiHigh0) {
          continue;
        }
      }
      final isSustained = _isSustainedNote(note);
      if (completedIds.contains(note.id) &&
          (!isSustained || currentTimeMs >= note.effectiveEndMs)) {
        continue;
      }

      final isActive = activeIds.contains(note.id);
      switch (note.type) {
        case NoteType.hold:
          _emitHoldRibbon(batch, proj, timeline, note, isActive: isActive);
          _emitGroundHeadIfVisible(
            batch,
            proj,
            timeline,
            note,
            isActive: isActive,
          );
          break;
        case NoteType.slide:
        case NoteType.slideCurve:
          _emitSlideRibbon(batch, proj, timeline, note, isActive: isActive);
          _emitGroundHeadIfVisible(
            batch,
            proj,
            timeline,
            note,
            isActive: isActive,
          );
          break;
        case NoteType.airHold:
          _emitAirHold(batch, proj, timeline, note, isActive: isActive);
          break;
        case NoteType.airAction:
          _emitAirActionPrism(batch, proj, timeline, note);
          break;
        case NoteType.airUp:
        case NoteType.airDown:
        case NoteType.airUpLeft:
        case NoteType.airUpRight:
        case NoteType.airDownLeft:
        case NoteType.airDownRight:
          _emitVolumetricAirArrow(batch, proj, timeline, note);
          break;
        case NoteType.tap:
        case NoteType.exTap:
        case NoteType.flick:
        case NoteType.damage:
          _emitGroundHeadIfVisible(batch, proj, timeline, note);
          break;
      }
    }
  }

  void _emitHoldRibbon(
    ZeroGcQuadBatch batch,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note, {
    required bool isActive,
  }) {
    final zHead = proj.visualMsToZ(
      timeline.relativeVisualMs(note.timeMs, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup),
    );
    final zTail = proj.visualMsToZ(
      timeline.relativeVisualMs(note.effectiveEndMs, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup),
    );
    final isDimmed = _isLongNoteDimmed(note, isActive);
    final effHeadZ = (isActive && zHead < 0.0 && zTail >= 0.0) ? 0.0 : zHead;
    final clipped = proj.clipSegment(
      z0: effHeadZ,
      lane0: note.lane.toDouble(),
      width0: note.width.toDouble(),
      z1: zTail,
      lane1: note.lane.toDouble(),
      width1: note.width.toDouble(),
      minZ: isActive ? 0.0 : proj.safeNearClip,
    );
    if (clipped == null || (clipped.z1 - clipped.z0).abs() < 1e-5) return;

    final zStart = math.min(clipped.z0, clipped.z1);
    final zEnd = math.max(clipped.z0, clipped.z1);
    scratch.lastRenderedRibbonNoteIds.add(note.id);
    if (isActive) scratch.lastActiveRibbonNoteIds.add(note.id);
    if (isDimmed) scratch.lastDimmedRibbonNoteIds.add(note.id);
    scratch.lastRibbonLeadingEdge[note.id] = (
      zNorm: zStart,
      lane: clipped.lane0,
      width: clipped.width0,
    );

    final steps = math.max(2, proj.perspectiveSubdivisions(clipped.z0, clipped.z1));
    final bodyArgb = isDimmed
        ? const Color(0xFF9E9272).withValues(alpha: 0.28).toARGB32()
        : ChuniColors.noteHold.withValues(alpha: isActive ? 0.86 : 0.58).toARGB32();
    final leftL = clipped.lane0 + 0.08;
    final rightL = clipped.lane0 + clipped.width0 - 0.08;

    for (int s = 0; s < steps; s++) {
      final za = zStart + (zEnd - zStart) * (s / steps);
      final zb = zStart + (zEnd - zStart) * ((s + 1) / steps);
      final key = ZeroGcQuadBatch.packSortKey(
        layerId: _layerRibbons,
        worldZ: HighwayProjection.normToWorldZ((za + zb) * 0.5),
      );
      final aL = proj.projectGround(leftL, za);
      final aR = proj.projectGround(rightL, za);
      final bL = proj.projectGround(leftL, zb);
      final bR = proj.projectGround(rightL, zb);
      batch.addQuad(bL.x, bL.y, bR.x, bR.y, aR.x, aR.y, aL.x, aL.y, bodyArgb, sortKey16: key);
    }
    if (isActive && zHead <= 0.0 && zTail >= 0.0) {
      _addNoteBarQuad(
        batch, proj,
        lane: note.lane.toDouble(), width: note.width.toDouble(), z: 0.0, halfThickPx: 5.5,
        argb: const Color(0xFFFFF59D).toARGB32(),
        sortKey16: ZeroGcQuadBatch.packSortKey(layerId: _layerJudgeLocks, worldZ: 0.0),
      );
    }
  }

  void _emitSlideRibbon(
    ZeroGcQuadBatch batch,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note, {
    required bool isActive,
  }) {
    final pts = note.slidePoints;
    final isDimmed = _isLongNoteDimmed(note, isActive);
    final fillArgb = isDimmed
        ? const Color(0xFF6B85A0).withValues(alpha: 0.25).toARGB32()
        : ChuniColors.noteSlide.withValues(alpha: isActive ? 0.84 : 0.54).toARGB32();
    final minClipZ = isActive ? 0.0 : proj.safeNearClip;

    bool renderedAny = false;
    double bestLeadZ = double.infinity;
    double bestLeadLane = note.lane.toDouble();
    double bestLeadWidth = note.width.toDouble();

    void emitSeg(
      double z0,
      double l0,
      double w0,
      double z1,
      double l1,
      double w1,
    ) {
      final seg = proj.clipSegment(
        z0: z0,
        lane0: l0,
        width0: w0,
        z1: z1,
        lane1: l1,
        width1: w1,
        minZ: minClipZ,
      );
      if (seg == null) return;
      renderedAny = true;
      final segLeadZ = seg.z0 <= seg.z1 ? seg.z0 : seg.z1;
      if (segLeadZ < bestLeadZ) {
        bestLeadZ = segLeadZ;
        bestLeadLane = seg.z0 <= seg.z1 ? seg.lane0 : seg.lane1;
        bestLeadWidth = seg.z0 <= seg.z1 ? seg.width0 : seg.width1;
      }
      final aL = proj.projectGround(seg.lane0 + 0.06, seg.z0);
      final aR = proj.projectGround(seg.lane0 + seg.width0 - 0.06, seg.z0);
      final bL = proj.projectGround(seg.lane1 + 0.06, seg.z1);
      final bR = proj.projectGround(seg.lane1 + seg.width1 - 0.06, seg.z1);
      batch.addQuad(
        bL.x,
        bL.y,
        bR.x,
        bR.y,
        aR.x,
        aR.y,
        aL.x,
        aL.y,
        fillArgb,
        sortKey16: ZeroGcQuadBatch.packSortKey(
          layerId: _layerRibbons,
          worldZ: HighwayProjection.normToWorldZ((seg.z0 + seg.z1) * 0.5),
        ),
      );
    }

    if (pts.length < 2) {
      final z0 = proj.visualMsToZ(timeline.relativeVisualMs(note.timeMs, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup));
      final z1 = proj.visualMsToZ(timeline.relativeVisualMs(note.effectiveEndMs, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup));
      emitSeg(z0, note.lane.toDouble(), note.width.toDouble(), z1, note.lane.toDouble(), note.width.toDouble());
    } else {
      for (int s = 0; s < pts.length - 1; s++) {
        final p0 = pts[s];
        final p1 = pts[s + 1];
        final isCurve =
            p0.isCurve || p1.isCurve || note.type == NoteType.slideCurve;
        final dtSeg = (p1.timeMs - p0.timeMs).abs();
        final subSteps = isCurve ? (dtSeg < 35.0 ? 2 : 6) : 1;
        final pPrev = s > 0 ? pts[s - 1] : p0;
        final pNext = s + 2 < pts.length ? pts[s + 2] : p1;

        for (int k = 0; k < subSteps; k++) {
          final t0 = k / subSteps;
          final t1 = (k + 1) / subSteps;
          final timeA = p0.timeMs + (p1.timeMs - p0.timeMs) * t0;
          final timeB = p0.timeMs + (p1.timeMs - p0.timeMs) * t1;
          final zA = proj.visualMsToZ(timeline.relativeVisualMs(timeA, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup));
          final zB = proj.visualMsToZ(timeline.relativeVisualMs(timeB, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup));
          final laneA = isCurve
              ? _catmullRom(pPrev.lane, p0.lane, p1.lane, pNext.lane, t0)
              : p0.lane + (p1.lane - p0.lane) * t0;
          final laneB = isCurve
              ? _catmullRom(pPrev.lane, p0.lane, p1.lane, pNext.lane, t1)
              : p0.lane + (p1.lane - p0.lane) * t1;
          final wA = p0.width + (p1.width - p0.width) * t0;
          final wB = p0.width + (p1.width - p0.width) * t1;
          emitSeg(
            zA,
            laneA.clamp(0.0, 16.0),
            wA.clamp(1.0, 16.0),
            zB,
            laneB.clamp(0.0, 16.0),
            wB.clamp(1.0, 16.0),
          );
        }
      }
    }

    if (renderedAny) {
      scratch.lastRenderedRibbonNoteIds.add(note.id);
      if (isActive) scratch.lastActiveRibbonNoteIds.add(note.id);
      if (isDimmed) scratch.lastDimmedRibbonNoteIds.add(note.id);
      scratch.lastRibbonLeadingEdge[note.id] = (
        zNorm: bestLeadZ,
        lane: bestLeadLane,
        width: bestLeadWidth,
      );
    }

    if (isActive &&
        currentTimeMs >= note.timeMs &&
        currentTimeMs <= note.effectiveEndMs) {
      final (curL, curW) = _sampleSlideSpanAt(note, currentTimeMs);
      _addNoteBarQuad(
        batch,
        proj,
        lane: curL,
        width: curW,
        z: 0.0,
        halfThickPx: 5.5,
        argb: const Color(0xFF80F4FF).toARGB32(),
        sortKey16: ZeroGcQuadBatch.packSortKey(
          layerId: _layerJudgeLocks,
          worldZ: 0.0,
        ),
      );
    }
  }

  void _emitGroundHeadIfVisible(
    ZeroGcQuadBatch batch,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note, {
    bool isActive = false,
  }) {
    double z = proj.visualMsToZ(
      timeline.relativeVisualMs(note.timeMs, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup),
    );
    double drawLane = note.lane.toDouble();
    double drawWidth = note.width.toDouble();

    // Clamp active Hold/Slide head cleanly to judge line Z = 0.0 at interpolated lane!
    if (isActive &&
        (note.type == NoteType.hold ||
            note.type == NoteType.slide ||
            note.type == NoteType.slideCurve) &&
        z < 0.0) {
      final zTail = proj.visualMsToZ(
        timeline.relativeVisualMs(note.effectiveEndMs, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup),
      );
      if (zTail >= 0.0) {
        z = 0.0;
        if (note.type == NoteType.slide || note.type == NoteType.slideCurve) {
          final span = _sampleSlideSpanAt(note, currentTimeMs);
          drawLane = span.$1;
          drawWidth = span.$2;
        }
      }
    }

    if (!proj.isZVisible(z)) return;
    final halfH = proj.noteHalfThicknessPx(z);
    final key = ZeroGcQuadBatch.packSortKey(
      layerId: _layerGroundNotes,
      worldZ: HighwayProjection.normToWorldZ(z),
    );
    final color = switch (note.type) {
      NoteType.exTap => ChuniColors.noteExTap,
      NoteType.hold => ChuniColors.noteHold,
      NoteType.slide || NoteType.slideCurve => ChuniColors.noteSlide,
      NoteType.flick => ChuniColors.noteFlick,
      NoteType.damage => ChuniColors.noteDamage,
      _ => ChuniColors.noteTap,
    };
    _addNoteBarQuad(
      batch, proj,
      lane: drawLane + 0.04,
      width: math.max(0.2, drawWidth - 0.08),
      z: z,
      halfThickPx: halfH,
      argb: color.toARGB32(),
      sortKey16: key,
    );
    _addNoteBarQuad(
      batch, proj,
      lane: drawLane + 0.14,
      width: math.max(0.15, drawWidth - 0.28),
      z: z,
      halfThickPx: halfH * 0.38,
      argb: 0xFFFFFFFF,
      sortKey16: key,
    );
  }

  void _emitAirHold(
    ZeroGcQuadBatch batch,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note, {
    required bool isActive,
  }) {
    final z0 = proj.visualMsToZ(timeline.relativeVisualMs(note.timeMs, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup));
    final z1 = proj.visualMsToZ(timeline.relativeVisualMs(note.effectiveEndMs, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup));
    final isDimmed = !isActive && currentTimeMs > note.timeMs + 165.0;
    final seg = proj.clipSegment(
      z0: (isActive && z0 < 0.0 && z1 >= 0.0) ? 0.0 : z0,
      lane0: note.lane.toDouble(),
      width0: note.width.toDouble(),
      z1: z1,
      lane1: note.lane.toDouble(),
      width1: note.width.toDouble(),
      minZ: isActive ? 0.0 : proj.safeNearClip,
    );
    if (seg == null) return;
    final zStart = math.min(seg.z0, seg.z1);
    scratch.lastRenderedRibbonNoteIds.add(note.id);
    if (isActive) scratch.lastActiveRibbonNoteIds.add(note.id);
    if (isDimmed) scratch.lastDimmedRibbonNoteIds.add(note.id);
    scratch.lastRibbonLeadingEdge[note.id] = (
      zNorm: zStart,
      lane: seg.lane0,
      width: seg.width0,
    );
    final c = seg.lane0 + seg.width0 * 0.5;
    final airA = proj.projectAir(c, seg.z0, heightUnits: 1.0);
    final airB = proj.projectAir(c, seg.z1, heightUnits: 1.0);
    final grA = proj.projectGround(c, seg.z0);
    final grB = proj.projectGround(c, seg.z1);
    final key = ZeroGcQuadBatch.packSortKey(
      layerId: _layerAirCurtains,
      worldZ: HighwayProjection.normToWorldZ((seg.z0 + seg.z1) * 0.5),
    );
    final topColor = isDimmed
        ? const Color(0xFF709080).withValues(alpha: 0.22)
        : ChuniColors.purpleAccent.withValues(alpha: isActive ? 0.65 : 0.45);
    batch.addGradientQuad(
      airB.x, airB.y, airA.x, airA.y, grA.x, grA.y, grB.x, grB.y,
      topColor.toARGB32(),
      topColor.withValues(alpha: 0.05).toARGB32(),
      sortKey16: key,
    );
  }

  void _emitAirActionPrism(
    ZeroGcQuadBatch batch,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
  ) {
    final z = proj.visualMsToZ(timeline.relativeVisualMs(note.timeMs, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup));
    final minAirZ = proj.safeNearClip - 0.14;
    if (z < minAirZ || z > proj.maxVisibleZ) return;
    final fadeAlpha = z < proj.safeNearClip
        ? ((z - minAirZ) / 0.14).clamp(0.0, 1.0)
        : 1.0;
    final worldZ = HighwayProjection.normToWorldZ(math.max(z, proj.safeNearClip));
    final xL = HighwayProjection.laneToWorldX(note.lane.toDouble());
    final xR = HighwayProjection.laneToWorldX((note.lane + note.width).toDouble());
    final topL = proj.projectWorld3D(xL, 0.34, worldZ);
    final topR = proj.projectWorld3D(xR, 0.34, worldZ);
    final botL = proj.projectWorld3D(xL, 0.26, worldZ);
    final botR = proj.projectWorld3D(xR, 0.26, worldZ);
    batch.addQuad(
      topL.x, topL.y, topR.x, topR.y, botR.x, botR.y, botL.x, botL.y,
      ChuniColors.noteAirAction.withValues(alpha: fadeAlpha).toARGB32(),
      sortKey16: ZeroGcQuadBatch.packSortKey(layerId: _layerVolumetricAir, worldZ: worldZ),
    );
  }

  void _emitVolumetricAirArrow(
    ZeroGcQuadBatch batch,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
  ) {
    final z = proj.visualMsToZ(timeline.relativeVisualMs(note.timeMs, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup));
    final minAirZ = proj.safeNearClip - 0.14;
    if (z < minAirZ || z > proj.maxVisibleZ) return;
    final fadeAlpha = z < proj.safeNearClip
        ? ((z - minAirZ) / 0.14).clamp(0.0, 1.0)
        : 1.0;
    final worldZ = HighwayProjection.normToWorldZ(math.max(z, proj.safeNearClip));
    final isDown = note.type == NoteType.airDown ||
        note.type == NoteType.airDownLeft ||
        note.type == NoteType.airDownRight;
    final arrowColor = isDown ? ChuniColors.noteAirDown : ChuniColors.noteAirUp;
    final xC = HighwayProjection.laneToWorldX(note.lane + note.width * 0.5);
    final halfW = math.max(0.14, note.width * 0.125 * 0.42);
    final fTL = proj.projectWorld3D(xC - halfW, 0.50, worldZ);
    final fTR = proj.projectWorld3D(xC + halfW, 0.50, worldZ);
    final fBR = proj.projectWorld3D(xC + halfW, 0.06, worldZ);
    final fBL = proj.projectWorld3D(xC - halfW, 0.06, worldZ);
    batch.addQuad(
      fTL.x, fTL.y, fTR.x, fTR.y, fBR.x, fBR.y, fBL.x, fBL.y,
      arrowColor.withValues(alpha: 0.72 * fadeAlpha).toARGB32(),
      sortKey16: ZeroGcQuadBatch.packSortKey(layerId: _layerVolumetricAir, worldZ: worldZ),
    );
  }

  void _addNoteBarQuad(
    ZeroGcQuadBatch batch,
    HighwayProjection proj, {
    required double lane,
    required double width,
    required double z,
    required double halfThickPx,
    required int argb,
    int? sortKey16,
  }) {
    final left = proj.projectGround(lane, z);
    final right = proj.projectGround(lane + width, z);
    batch.addQuad(
      left.x, left.y - halfThickPx, right.x, right.y - halfThickPx,
      right.x, right.y + halfThickPx, left.x, left.y + halfThickPx,
      argb,
      sortKey16: sortKey16,
    );
  }

  void _paintNoteDetailAccents(
    Canvas canvas,
    HighwayProjection proj,
    SoflanChartIndex chartIdx,
    SoflanTimeline timeline,
  ) {
    final atlas = textureAtlas;
    if (atlas == null || !atlas.hasAnyTexture) return;
    final completedIds = snapshot.completedNoteIds;
    for (int i = chart.notes.length - 1; i >= 0; i--) {
      final note = chart.notes[i];
      if (completedIds.contains(note.id) &&
          (!_isSustainedNote(note) || currentTimeMs >= note.effectiveEndMs)) {
        continue;
      }
      final z = proj.visualMsToZ(
        timeline.relativeVisualMs(note.timeMs, currentTimeMs, hiSpeedGroup: note.hiSpeedGroup),
      );
      if (!proj.isZVisible(z)) continue;
      if (note.type == NoteType.hold && atlas.holdJoint != null) {
        final pL = proj.projectGround(note.lane.toDouble(), z);
        final pR = proj.projectGround((note.lane + note.width).toDouble(), z);
        final halfH = proj.noteHalfThicknessPx(z, baseThicknessPx: 7.0);
        _drawTextureOverlay(
          canvas,
          atlas.holdJoint!,
          Rect.fromLTRB(pL.x, pL.y - halfH, pR.x, pR.y + halfH),
          alpha: 0.42,
          blendMode: BlendMode.plus,
        );
      }
    }
  }

  void _drawCoverImage(
    Canvas canvas,
    ui.Image image,
    Rect dst, {
    required double alpha,
    required BlendMode blendMode,
  }) {
    if (dst.width <= 0 || dst.height <= 0) return;
    final imgW = image.width.toDouble();
    final imgH = image.height.toDouble();
    final dstAspect = dst.width / dst.height;
    final imgAspect = imgW / imgH;

    late final Rect src;
    if (imgAspect > dstAspect) {
      final croppedW = imgH * dstAspect;
      src = Rect.fromLTWH((imgW - croppedW) * 0.5, 0, croppedW, imgH);
    } else {
      final croppedH = imgW / dstAspect;
      src = Rect.fromLTWH(0, (imgH - croppedH) * 0.5, imgW, croppedH);
    }

    scratch.texturePaint
      ..color = Color.fromRGBO(255, 255, 255, alpha)
      ..blendMode = blendMode
      ..colorFilter = null;
    canvas.drawImageRect(image, src, dst, scratch.texturePaint);
  }

  void _drawTextureOverlay(
    Canvas canvas,
    ui.Image image,
    Rect dst, {
    required double alpha,
    required BlendMode blendMode,
  }) {
    if (dst.width <= 0.5 || dst.height <= 0.5) return;
    final src = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    scratch.texturePaint
      ..color = Color.fromRGBO(255, 255, 255, alpha)
      ..blendMode = blendMode
      ..colorFilter = null;
    canvas.drawImageRect(image, src, dst, scratch.texturePaint);
  }

  static double _catmullRom(
    double p0,
    double p1,
    double p2,
    double p3,
    double t,
  ) {
    final t2 = t * t;
    final t3 = t2 * t;
    return 0.5 *
        ((2.0 * p1) +
            (-p0 + p2) * t +
            (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 +
            (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3);
  }

  @override
  bool shouldRepaint(covariant Highway3DPainter oldDelegate) {
    return oldDelegate.currentTimeMs != currentTimeMs ||
        oldDelegate.inputState.sliderMask32 != inputState.sliderMask32 ||
        oldDelegate.inputState.airMask6 != inputState.airMask6 ||
        oldDelegate.inputState.airMotion != inputState.airMotion ||
        oldDelegate.snapshot != snapshot ||
        oldDelegate.settings != settings ||
        !identical(oldDelegate.chart, chart) ||
        oldDelegate.textureAtlas?.loadedCount != textureAtlas?.loadedCount ||
        oldDelegate.wallTimeSec != wallTimeSec;
  }
}
