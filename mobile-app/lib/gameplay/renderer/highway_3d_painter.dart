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
    // Use BlendMode.dst so when `paint.shader == null`, both Skia and iOS
    // Impeller Metal output `vertices.colors` directly (BlendMode.srcOver
    // composites default black `paint.color` over vertex colors on Impeller!).
    canvas.drawVertices(vertices, BlendMode.dst, paint);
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

/// Zero-allocation mutable frame state interface consumed directly by
/// [Highway3DPainter.paint] during VSync in-place repaints (`super(repaint: ...)`),
/// allowing 120Hz highway rendering with zero widget tree rebuilds.
abstract interface class HighwayFrameStateProvider {
  double get currentTimeMs;
  double get wallTimeSec;
  SessionSnapshot get snapshot;
  InputFrameState get inputState;
}

/// Reusable zero-GC vertex pool that batches multiple textured quads sharing
/// a single `ui.Image` into ONE `canvas.drawVertices` submission.
class _TexturedQuadBatch {
  _TexturedQuadBatch({int initialCapacity = 32})
      : _capacity = initialCapacity,
        _positions = Float32List(initialCapacity * 8),
        _uvs = Float32List(initialCapacity * 8),
        _colors = Int32List(initialCapacity * 4),
        _indices = _buildQuadIndices(initialCapacity);

  static const int _maxQuads = 16383; // Uint16 vertex index ceiling (65535 / 4)

  int _capacity;
  Float32List _positions;
  Float32List _uvs;
  Int32List _colors;
  Uint16List _indices;
  int quadCount = 0;

  static Uint16List _buildQuadIndices(int cap) {
    final idx = Uint16List(cap * 6);
    for (int i = 0; i < cap; i++) {
      final v = i * 4;
      final o = i * 6;
      idx[o] = v;
      idx[o + 1] = v + 1;
      idx[o + 2] = v + 2;
      idx[o + 3] = v;
      idx[o + 4] = v + 2;
      idx[o + 5] = v + 3;
    }
    return idx;
  }

  void reset() {
    quadCount = 0;
  }

  void _ensureCapacity(int neededQuads) {
    if (neededQuads <= _capacity) return;
    int nextCap = _capacity;
    while (nextCap < neededQuads) {
      nextCap *= 2;
    }
    if (nextCap > _maxQuads) nextCap = _maxQuads;
    final newPos = Float32List(nextCap * 8)
      ..setRange(0, quadCount * 8, _positions);
    final newUv = Float32List(nextCap * 8)..setRange(0, quadCount * 8, _uvs);
    final newCol = Int32List(nextCap * 4)..setRange(0, quadCount * 4, _colors);
    _positions = newPos;
    _uvs = newUv;
    _colors = newCol;
    _indices = _buildQuadIndices(nextCap);
    _capacity = nextCap;
  }

  void addQuad(
    double x0,
    double y0,
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
    double u0,
    double v0,
    double u1,
    double v1,
    int argb, {
    int? bottomArgb,
  }) {
    if (quadCount >= _maxQuads) return;
    if (quadCount >= _capacity) {
      _ensureCapacity(quadCount + 1);
    }
    final p = quadCount * 8;
    _positions[p] = x0;
    _positions[p + 1] = y0;
    _positions[p + 2] = x1;
    _positions[p + 3] = y1;
    _positions[p + 4] = x2;
    _positions[p + 5] = y2;
    _positions[p + 6] = x3;
    _positions[p + 7] = y3;

    _uvs[p] = u0;
    _uvs[p + 1] = v0;
    _uvs[p + 2] = u1;
    _uvs[p + 3] = v0;
    _uvs[p + 4] = u1;
    _uvs[p + 5] = v1;
    _uvs[p + 6] = u0;
    _uvs[p + 7] = v1;

    final c = quadCount * 4;
    final bCol = bottomArgb ?? argb;
    _colors[c] = argb;
    _colors[c + 1] = argb;
    _colors[c + 2] = bCol;
    _colors[c + 3] = bCol;

    quadCount++;
  }

  void addRect(Rect dst, Rect src, int argb) {
    addQuad(
      dst.left,
      dst.top,
      dst.right,
      dst.top,
      dst.right,
      dst.bottom,
      dst.left,
      dst.bottom,
      src.left,
      src.top,
      src.right,
      src.bottom,
      argb,
    );
  }

  void flush(
    Canvas canvas,
    ui.Image image,
    HighwayRenderScratch scratch, {
    BlendMode blendMode = BlendMode.srcOver,
    bool repeatY = false,
  }) {
    if (quadCount == 0) return;
    final paint = scratch.texturedQuadPaint
      ..shader = scratch.shaderFor(image, repeatY: repeatY)
      ..blendMode = blendMode
      ..color = const Color(0xFFFFFFFF)
      ..colorFilter = null;
    final verts = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_positions, 0, quadCount * 8),
      textureCoordinates: Float32List.sublistView(_uvs, 0, quadCount * 8),
      colors: Int32List.sublistView(_colors, 0, quadCount * 4),
      indices: Uint16List.sublistView(_indices, 0, quadCount * 6),
    );
    canvas.drawVertices(verts, BlendMode.modulate, paint);
    quadCount = 0;
  }
}

/// Zero-allocation multi-texture quad batcher grouping same-`ui.Image` quads
/// (e.g. all visible `tap_04`, `extap_04`, `flick_04` capsules) into 1
/// `canvas.drawVertices` per unique texture without per-frame Map allocations.
class _TexturedQuadBatchPool {
  final List<_TexturedQuadBatch> _batches = <_TexturedQuadBatch>[];
  final List<ui.Image> _activeImages = <ui.Image>[];

  void reset() {
    for (int i = 0; i < _activeImages.length; i++) {
      _batches[i].reset();
    }
    _activeImages.clear();
  }

  _TexturedQuadBatch acquire(ui.Image image) {
    final activeLen = _activeImages.length;
    for (int i = 0; i < activeLen; i++) {
      if (identical(_activeImages[i], image)) {
        return _batches[i];
      }
    }
    _activeImages.add(image);
    if (activeLen >= _batches.length) {
      final batch = _TexturedQuadBatch(initialCapacity: 32);
      _batches.add(batch);
      return batch;
    }
    final reused = _batches[activeLen]..reset();
    return reused;
  }

  void flushAll(
    Canvas canvas,
    HighwayRenderScratch scratch, {
    BlendMode blendMode = BlendMode.srcOver,
    bool repeatY = false,
  }) {
    final activeLen = _activeImages.length;
    for (int i = 0; i < activeLen; i++) {
      _batches[i].flush(
        canvas,
        _activeImages[i],
        scratch,
        blendMode: blendMode,
        repeatY: repeatY,
      );
    }
    _activeImages.clear();
  }
}

class _FallbackGroundCapsuleRecord {
  const _FallbackGroundCapsuleRecord({
    required this.family,
    required this.lane,
    required this.width,
    required this.zNorm,
    required this.depthScale,
    required this.alpha,
  });

  final String family;
  final double lane;
  final double width;
  final double zNorm;
  final double depthScale;
  final double alpha;
}

class _FallbackAccentRecord {
  const _FallbackAccentRecord({
    required this.isFlick,
    required this.lane,
    required this.width,
    required this.zNorm,
  });

  final bool isFlick;
  final double lane;
  final double width;
  final double zNorm;
}

/// Reusable scratch pool shared across frames by [Highway3DPainter].
///
/// Caches `ImageShader` handles, preallocated vertex arrays, baked Pass 1
/// static deck image, cached center-lane `TextPainter`s, combo bounce state,
/// per-lane KeyBeam envelopes, and Soflan indices for zero-GC 120fps repaints.
class HighwayRenderScratch {
  HighwayRenderScratch({this.collectPopupTelemetry = true}) {
    for (int q = 0; q < maxRibbonSlices - 1; q++) {
      final v = q * 2;
      final idx = q * 6;
      ribbonIdx[idx] = v;
      ribbonIdx[idx + 1] = v + 1;
      ribbonIdx[idx + 2] = v + 3;
      ribbonIdx[idx + 3] = v;
      ribbonIdx[idx + 4] = v + 3;
      ribbonIdx[idx + 5] = v + 2;
    }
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
    for (final entry in _judgePainters.entries) {
      _judgeAlphaPainters[(entry.key.index << 5) | 16] = entry.value;
    }
  }

  /// Whether [_paintAuthenticJudgePopups] populates [lastPaintedJudgePopups]
  /// telemetry records each frame. Defaults to `true` for full unit-test
  /// compatibility; production `GameplayStageView` passes `false` for zero-GC.
  final bool collectPopupTelemetry;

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

  // Reusable multi-quad textured batchers (COMBO/Border/Barlines/KeyBeams/Notes).
  final _TexturedQuadBatch _singleTexBatch = _TexturedQuadBatch(
    initialCapacity: 64,
  );
  final _TexturedQuadBatchPool _ahtapNoteBatchPool = _TexturedQuadBatchPool();
  final _TexturedQuadBatchPool _groundNoteBatchPool = _TexturedQuadBatchPool();
  final _TexturedQuadBatchPool _additiveNoteOverlayBatchPool =
      _TexturedQuadBatchPool();

  // Zero-alloc ExTap rising sparkle triplet buffer (x, y, radius) x 256.
  static const int maxExTapSparkles = 256;
  final Float32List exTapSparkles = Float32List(maxExTapSparkles * 3);

  // Reusable fallback lists (empty in production when full atlas is loaded).
  final List<_FallbackGroundCapsuleRecord> _fallbackGroundCapsules =
      <_FallbackGroundCapsuleRecord>[];
  final List<_FallbackAccentRecord> _fallbackNoteAccents =
      <_FallbackAccentRecord>[];

  // Reusable KeyBeam hit-impulse scratch arrays (eliminates per-frame allocs).
  final Float64List laneHitStrength = Float64List(16);
  final Int32List laneHitColor = Int32List(16);

  // Reusable deduplicated popup selection buffer (eliminates per-frame list).
  final List<JudgeEvent> selectedJudgePopups = <JudgeEvent>[];

  // Preallocated zero-GC continuous ribbon triangle-strip buffers so each
  // Hold / Slide / Spine / Edge-Aura renders in ONE seamless drawVertices call
  // without per-quad anti-aliasing seams or per-frame heap allocations.
  static const int maxRibbonSlices = 256;
  final Float32List ribbonPos = Float32List(maxRibbonSlices * 4);
  final Float32List ribbonUv = Float32List(maxRibbonSlices * 4);
  final Int32List ribbonCol = Int32List(maxRibbonSlices * 2);
  final Uint16List ribbonIdx = Uint16List((maxRibbonSlices - 1) * 6);
  final Float32List ribbonSliceXL = Float32List(maxRibbonSlices);
  final Float32List ribbonSliceYL = Float32List(maxRibbonSlices);
  final Float32List ribbonSliceXR = Float32List(maxRibbonSlices);
  final Float32List ribbonSliceYR = Float32List(maxRibbonSlices);
  final Float32List ribbonSliceSpinXL = Float32List(maxRibbonSlices);
  final Float32List ribbonSliceSpinYL = Float32List(maxRibbonSlices);
  final Float32List ribbonSliceSpinXR = Float32List(maxRibbonSlices);
  final Float32List ribbonSliceSpinYR = Float32List(maxRibbonSlices);
  final Float64List ribbonSliceTimeMs = Float64List(maxRibbonSlices);
  final Float32List ribbonSliceV = Float32List(maxRibbonSlices);
  final List<double> soflanBreakpoints = <double>[];
  final List<double> soflanSpanTimes = <double>[];

  // Smooth per-note visual highlight/dim envelope (0.0=dimmed, 0.5=normal, 1.0=active)
  // preventing 1-frame bright/dark flash on transient touch/judge jitter.
  final Map<int, double> _ribbonEnergy = <int, double>{};
  double _prevRibbonEnergyTimeMs = -99999.0;
  double _curRibbonEnergyTimeMs = -99999.0;

  void beginRibbonEnergyFrame(double currentTimeMs) {
    _prevRibbonEnergyTimeMs = _curRibbonEnergyTimeMs;
    _curRibbonEnergyTimeMs = currentTimeMs;
  }

  double smoothRibbonEnergy(
    int noteId, {
    required bool isActive,
    required bool isDimmed,
  }) {
    final target = isActive ? 1.0 : (isDimmed ? 0.0 : 0.5);
    final dtMs = _curRibbonEnergyTimeMs - _prevRibbonEnergyTimeMs;
    final prev = _ribbonEnergy[noteId];
    if (prev == null ||
        _prevRibbonEnergyTimeMs < -90000.0 ||
        dtMs <= 0.0 ||
        dtMs > 180.0) {
      _ribbonEnergy[noteId] = target;
      return target;
    }
    final tau = target >= prev ? 45.0 : 95.0;
    final k = 1.0 - math.exp(-dtMs / tau);
    final next = (prev + (target - prev) * k).clamp(0.0, 1.0);
    _ribbonEnergy[noteId] = next;
    return next;
  }

  void pruneRibbonEnergy(Set<int> renderedIds) {
    if (_ribbonEnergy.length > 96) {
      _ribbonEnergy.removeWhere((id, _) => !renderedIds.contains(id));
    }
  }

  // Reusable visible note buckets for back-to-front authentic textured rendering.
  final List<ChartNote> visRibbons = <ChartNote>[];
  final List<ChartNote> visGroundNotes = <ChartNote>[];
  final List<ChartNote> visAirHolds = <ChartNote>[];
  final List<ChartNote> visAirCrushes = <ChartNote>[];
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

  // Cached `HighwayProjection` avoiding per-frame trig & object allocation.
  HighwayProjection? _cachedProj;
  double _projW = double.nan;
  double _projH = double.nan;
  double _projNoteSpeed = double.nan;
  double _projTrackCover = double.nan;
  double _projSliderH = double.nan;
  double _projWidthRatio = double.nan;
  double _projHeightRatio = double.nan;
  double _projTilt = double.nan;
  bool _projHiddenTouchpad = false;
  double _projHiddenJudgeBottom = double.nan;

  HighwayProjection projectionFor(Size size, GameplaySettings settings) {
    final cached = _cachedProj;
    if (cached != null &&
        _projW == size.width &&
        _projH == size.height &&
        _projNoteSpeed == settings.noteSpeed &&
        _projTrackCover == settings.trackCoverRatio &&
        _projSliderH == settings.sliderHeightRatio &&
        _projWidthRatio == settings.highwayWidthRatio &&
        _projHeightRatio == settings.highwayHeightRatio &&
        _projTilt == settings.highwayTiltAngle &&
        _projHiddenTouchpad == settings.hiddenTouchpadMode &&
        _projHiddenJudgeBottom == settings.hiddenTouchpadJudgeLineBottomRatio) {
      return cached;
    }
    final created = HighwayProjection.fromSettings(
      viewportSize: size,
      settings: settings,
    );
    _cachedProj = created;
    _projW = size.width;
    _projH = size.height;
    _projNoteSpeed = settings.noteSpeed;
    _projTrackCover = settings.trackCoverRatio;
    _projSliderH = settings.sliderHeightRatio;
    _projWidthRatio = settings.highwayWidthRatio;
    _projHeightRatio = settings.highwayHeightRatio;
    _projTilt = settings.highwayTiltAngle;
    _projHiddenTouchpad = settings.hiddenTouchpadMode;
    _projHiddenJudgeBottom = settings.hiddenTouchpadJudgeLineBottomRatio;
    return created;
  }

  // Cached Pass 1 static deck geometry `ui.Image` (iOS-R5): bakes ONLY steps
  // 3–5 (dark trapezoid backing, 6/8 perspective `stageDeckFloor` strips,
  // left/right `stageSideRail`, fixed `notesFieldLineMajor/Minor`), leaving
  // steps 1–2 (`stageBackground` breathing & `stageRing0/1` rotation) live.
  ui.Image? _bakedStaticDeckImage;
  double _deckCacheW = double.nan;
  double _deckCacheH = double.nan;
  double _deckCacheTilt = double.nan;
  double _deckCacheWidthRatio = double.nan;
  double _deckCacheHeightRatio = double.nan;
  double _deckCacheSliderRatio = double.nan;
  bool _deckCacheHiddenTouchpad = false;
  double _deckCacheHiddenJudgeBottomRatio = double.nan;
  ui.Image? _deckCacheDeckImg;
  ui.Image? _deckCacheRailImg;
  ui.Image? _deckCacheMajorLineImg;
  ui.Image? _deckCacheMinorLineImg;
  String _deckCacheLineColor = '';

  ui.Image? get bakedStaticDeckImage => _bakedStaticDeckImage;

  bool matchesStaticDeckKey({
    required Size size,
    required HighwayProjection proj,
    required NoteTextureAtlas atlas,
  }) {
    return _bakedStaticDeckImage != null &&
        _deckCacheW == size.width &&
        _deckCacheH == size.height &&
        _deckCacheTilt == proj.effectiveTiltAngleDeg &&
        _deckCacheWidthRatio == proj.highwayWidthRatio &&
        _deckCacheHeightRatio == proj.highwayHeightRatio &&
        _deckCacheSliderRatio == proj.sliderHeightRatio &&
        _deckCacheHiddenTouchpad == proj.isHiddenTouchpadMode &&
        _deckCacheHiddenJudgeBottomRatio ==
            proj.hiddenTouchpadJudgeLineBottomRatio &&
        identical(_deckCacheDeckImg, atlas.stageDeckFloor) &&
        identical(_deckCacheRailImg, atlas.stageSideRail) &&
        identical(_deckCacheMajorLineImg, atlas.notesFieldLineMajor) &&
        identical(_deckCacheMinorLineImg, atlas.notesFieldLineMinor) &&
        _deckCacheLineColor == atlas.stageLineColor;
  }

  void storeBakedStaticDeck({
    required ui.Image? image,
    required Size size,
    required HighwayProjection proj,
    required NoteTextureAtlas atlas,
  }) {
    final prev = _bakedStaticDeckImage;
    if (prev != null && !identical(prev, image)) {
      prev.dispose();
    }
    _bakedStaticDeckImage = image;
    _deckCacheW = size.width;
    _deckCacheH = size.height;
    _deckCacheTilt = proj.effectiveTiltAngleDeg;
    _deckCacheWidthRatio = proj.highwayWidthRatio;
    _deckCacheHeightRatio = proj.highwayHeightRatio;
    _deckCacheSliderRatio = proj.sliderHeightRatio;
    _deckCacheHiddenTouchpad = proj.isHiddenTouchpadMode;
    _deckCacheHiddenJudgeBottomRatio = proj.hiddenTouchpadJudgeLineBottomRatio;
    _deckCacheDeckImg = atlas.stageDeckFloor;
    _deckCacheRailImg = atlas.stageSideRail;
    _deckCacheMajorLineImg = atlas.notesFieldLineMajor;
    _deckCacheMinorLineImg = atlas.notesFieldLineMinor;
    _deckCacheLineColor = atlas.stageLineColor;
  }

  // Cached 8 `TextPainter`s for `_paintCenterLaneJudgeCount`:
  // 4 static labels laid out once per `refScale`; 4 numeric counters re-laid
  // out ONLY when their integer count actually changes.
  static const List<String> _judgeCountLabels = <String>[
    'JUSTICE CRITICAL',
    'JUSTICE',
    'ATTACK',
    'MISS',
  ];
  static const List<Color> _judgeCountColors = <Color>[
    Color(0xD8FFE885),
    Color(0xD8FFB347),
    Color(0xD84ADE80),
    Color(0xD8F87171),
  ];
  static const List<Shadow> _judgeCountShadows = <Shadow>[
    Shadow(color: Color(0xCC060C18), blurRadius: 4, offset: Offset(0, 1.5)),
  ];
  static const List<ui.FontFeature> _tabularFontFeatures = <ui.FontFeature>[
    ui.FontFeature.tabularFigures(),
  ];

  double _judgeCountCachedScale = double.nan;
  final List<TextPainter?> judgeCountLabelPainters =
      List<TextPainter?>.filled(4, null);
  final List<TextPainter?> judgeCountValuePainters =
      List<TextPainter?>.filled(4, null);
  final Int32List _judgeCountCachedValues =
      Int32List.fromList(const <int>[-1, -1, -1, -1]);
  String _judgeCountCachedSummary = '';

  String ensureJudgeCountPainters(
    double refScale,
    int jc,
    int j,
    int a,
    int m,
  ) {
    final scaleChanged = _judgeCountCachedScale.isNaN ||
        (refScale - _judgeCountCachedScale).abs() > 1e-4;
    if (scaleChanged) {
      _judgeCountCachedScale = refScale;
      for (int i = 0; i < 4; i++) {
        judgeCountLabelPainters[i]?.dispose();
        judgeCountLabelPainters[i] = TextPainter(
          text: TextSpan(
            text: _judgeCountLabels[i],
            style: TextStyle(
              color: _judgeCountColors[i],
              fontSize: 15.0 * refScale,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.0,
              shadows: _judgeCountShadows,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
      }
      _judgeCountCachedValues.fillRange(0, 4, -1);
    }

    bool anyCountChanged = false;
    for (int i = 0; i < 4; i++) {
      final count = i == 0
          ? jc
          : (i == 1 ? j : (i == 2 ? a : m));
      if (judgeCountValuePainters[i] == null ||
          _judgeCountCachedValues[i] != count) {
        judgeCountValuePainters[i]?.dispose();
        judgeCountValuePainters[i] = TextPainter(
          text: TextSpan(
            text: '$count',
            style: TextStyle(
              color: _judgeCountColors[i],
              fontSize: 21.0 * refScale,
              fontWeight: FontWeight.w900,
              fontFeatures: _tabularFontFeatures,
              shadows: _judgeCountShadows,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        _judgeCountCachedValues[i] = count;
        anyCountChanged = true;
      }
    }

    if (anyCountChanged || _judgeCountCachedSummary.isEmpty) {
      _judgeCountCachedSummary = 'JC:$jc J:$j A:$a M:$m';
    }
    return _judgeCountCachedSummary;
  }

  // PSO warmup state (AND-5b).
  bool _hasWarmedUpPipelines = false;
  bool _pipelineWarmupRequested = false;

  bool get hasWarmedUpPipelines => _hasWarmedUpPipelines;
  bool get isPipelineWarmupRequested => _pipelineWarmupRequested;

  void requestPipelineWarmup() {
    _pipelineWarmupRequested = true;
  }

  void markPipelinesWarmedUp() {
    _hasWarmedUpPipelines = true;
    _pipelineWarmupRequested = false;
  }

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
  final Map<int, TextPainter> _judgeAlphaPainters = <int, TextPainter>{};
  final Map<int, TextPainter> _deltaAlphaPainters = <int, TextPainter>{};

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

  TextPainter judgePainterFor(JudgeKind kind, {double alpha = 1.0}) {
    final step = (alpha.clamp(0.0, 1.0) * 16.0).round().clamp(1, 16);
    if (step == 16) return _judgePainters[kind]!;
    final key = (kind.index << 5) | step;
    final existing = _judgeAlphaPainters[key];
    if (existing != null) return existing;
    final effAlpha = step / 16.0;
    final (String text, Color baseColor) = switch (kind) {
      JudgeKind.justiceCritical => ('JUSTICE CRITICAL', ChuniColors.judgeJCrit),
      JudgeKind.justice => ('JUSTICE', ChuniColors.judgeJustice),
      JudgeKind.attack => ('ATTACK', ChuniColors.judgeAttack),
      JudgeKind.miss => ('MISS', ChuniColors.judgeMiss),
    };
    final built = _buildJudgePainter(text, baseColor, alpha: effAlpha);
    _judgeAlphaPainters[key] = built;
    return built;
  }

  TextPainter deltaPainterFor(
    String label,
    Color color, {
    double alpha = 1.0,
  }) {
    final step = (alpha.clamp(0.0, 1.0) * 16.0).round().clamp(1, 16);
    final effAlpha = step / 16.0;
    final isFast = label == 'FAST';
    final isLate = label == 'LATE';
    if (isFast || isLate) {
      final key = (isFast ? 32 : 0) | step;
      final cached = _deltaAlphaPainters[key];
      if (cached != null) return cached;
      final built = _buildDeltaPainter(label, color, alpha: effAlpha);
      _deltaAlphaPainters[key] = built;
      return built;
    }
    return _buildDeltaPainter(label, color, alpha: effAlpha);
  }

  static TextPainter _buildDeltaPainter(
    String label,
    Color color, {
    double alpha = 1.0,
  }) {
    return TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: color.withValues(alpha: alpha),
          fontSize: 13,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.9,
          shadows: <Shadow>[
            Shadow(
              color: Colors.black.withValues(alpha: alpha),
              blurRadius: 4,
              offset: const Offset(0, 1),
            ),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  static TextPainter _buildJudgePainter(
    String text,
    Color color, {
    double alpha = 1.0,
  }) {
    return TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color.withValues(alpha: alpha),
          fontSize: 22,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.6,
          shadows: <Shadow>[
            Shadow(
              color: color.withValues(alpha: 0.75 * alpha),
              blurRadius: 12,
            ),
            Shadow(
              color: Colors.black.withValues(alpha: alpha),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  /// Releases the baked static deck `ui.Image`, cached `ImageShader` references,
  /// and cached `TextPainter` native paragraph handles.
  void dispose() {
    _bakedStaticDeckImage?.dispose();
    _bakedStaticDeckImage = null;
    _deckCacheW = double.nan;
    _deckCacheH = double.nan;
    _deckCacheDeckImg = null;
    _deckCacheRailImg = null;
    _deckCacheMajorLineImg = null;
    _deckCacheMinorLineImg = null;
    _clampShaders.clear();
    _repeatYShaders.clear();
    for (int i = 0; i < 4; i++) {
      judgeCountLabelPainters[i]?.dispose();
      judgeCountLabelPainters[i] = null;
      judgeCountValuePainters[i]?.dispose();
      judgeCountValuePainters[i] = null;
    }
    _judgeCountCachedScale = double.nan;
    _judgeCountCachedValues.fillRange(0, 4, -1);
    for (final tp in _judgeAlphaPainters.values) {
      tp.dispose();
    }
    _judgeAlphaPainters.clear();
    for (final tp in _deltaAlphaPainters.values) {
      tp.dispose();
    }
    _deltaAlphaPainters.clear();
  }
}

/// High-performance 120fps 16-Track 3D CHUNITHM X-VERSE Authentic Stage, Note,
/// Bitmap Combo, Judge Art & Additive FX Painter strictly aligned with
/// `specs/authentic_stage_fx.md` and `specs/highway_3d_sync.md`.
class Highway3DPainter extends CustomPainter {
  Highway3DPainter({
    required this.chart,
    SessionSnapshot? snapshot,
    InputFrameState? inputState,
    required this.settings,
    double? currentTimeMs,
    this.shaderHost,
    this.textureAtlas,
    HighwayRenderScratch? scratch,
    double wallTimeSec = 0.0,
    this.frameStateProvider,
    this.warmupPipelineOnFirstPaint = false,
    Listenable? repaint,
  })  : assert(
          frameStateProvider != null ||
              (snapshot != null && inputState != null && currentTimeMs != null),
          'Provide either frameStateProvider or snapshot/inputState/currentTimeMs.',
        ),
        _staticSnapshot = snapshot,
        _staticInputState = inputState,
        _staticCurrentTimeMs = currentTimeMs ?? 0.0,
        _staticWallTimeSec = wallTimeSec,
        scratch = scratch ?? HighwayRenderScratch(),
        super(
          repaint: repaint ??
              (frameStateProvider is Listenable
                  ? frameStateProvider as Listenable
                  : null),
        );

  final CompiledChart chart;
  final SessionSnapshot? _staticSnapshot;
  final InputFrameState? _staticInputState;
  final GameplaySettings settings;
  final double _staticCurrentTimeMs;
  final HighwayShaderHost? shaderHost;
  final NoteTextureAtlas? textureAtlas;
  final HighwayRenderScratch scratch;
  final double _staticWallTimeSec;
  final HighwayFrameStateProvider? frameStateProvider;
  final bool warmupPipelineOnFirstPaint;

  SessionSnapshot get snapshot =>
      frameStateProvider?.snapshot ?? _staticSnapshot!;
  InputFrameState get inputState =>
      frameStateProvider?.inputState ?? _staticInputState!;
  double get currentTimeMs =>
      frameStateProvider?.currentTimeMs ?? _staticCurrentTimeMs;
  double get wallTimeSec =>
      frameStateProvider?.wallTimeSec ?? _staticWallTimeSec;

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

  // Reused constant ColorFilters for Hold/Slide active sparks (zero alloc).
  static const ColorFilter _slideSparkFilter =
      ColorFilter.mode(Color(0xFF00E5FF), BlendMode.modulate);
  static const ColorFilter _holdSparkFilter =
      ColorFilter.mode(Color(0xFFFFD54F), BlendMode.modulate);

  // Tiny preallocated 1x1 vertices for zero-visual-impact Vulkan/Metal PSO warmup.
  static final Float32List _warmupPos = Float32List.fromList(const <double>[
    0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0,
  ]);
  static final Float32List _warmupUv = Float32List.fromList(const <double>[
    0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0,
  ]);
  static final Int32List _warmupCol = Int32List.fromList(const <int>[
    0x01FFFFFF, 0x01FFFFFF, 0x01FFFFFF, 0x01FFFFFF,
  ]);
  static final Uint16List _warmupIdx = Uint16List.fromList(const <int>[
    0, 1, 2, 0, 2, 3,
  ]);
  static const Rect _warmupClipRect = Rect.fromLTWH(0.0, 0.0, 1.0, 1.0);
  static const Color _warmupAlphaColor = Color.fromRGBO(255, 255, 255, 0.004);

  /// Performs a zero-visual-impact Vulkan/Metal PSO (pipeline state object)
  /// warmup pass by drawing tiny 1x1 clipped primitives at `alpha = 0.004`
  /// covering `Vertices.raw + BlendMode.modulate` (`srcOver` & `plus`),
  /// `drawImageRect + BlendMode.plus`, `drawImageRect + ColorFilter.mode`,
  /// untextured `Vertices.raw + BlendMode.dst`, and the optional runtime
  /// [shader] once before playback begins (AND-5b).
  static void paintPipelineWarmup(
    Canvas canvas,
    NoteTextureAtlas? atlas, [
    ui.FragmentShader? shader,
    HighwayRenderScratch? scratch,
  ]) {
    final ui.Image? sampleImg = atlas?.resolveNoteTexture('tap', 4)?.image ??
        atlas?.stageDeckFloor ??
        atlas?.stageBackground ??
        atlas?.comboDigits ??
        atlas?.judgeTextAtlas ??
        atlas?.tapKeyBeam ??
        atlas?.holdJoint ??
        atlas?.slideKeepRing;

    canvas.save();
    canvas.clipRect(_warmupClipRect);

    final paint = Paint()
      ..isAntiAlias = true
      ..filterQuality = FilterQuality.medium;

    // 1. Untextured Vertices.raw + BlendMode.dst (ZeroGcQuadBatch pipeline)
    final untexturedVerts = ui.Vertices.raw(
      ui.VertexMode.triangles,
      _warmupPos,
      colors: _warmupCol,
      indices: _warmupIdx,
    );
    paint
      ..shader = null
      ..blendMode = BlendMode.srcOver
      ..color = _warmupAlphaColor
      ..colorFilter = null;
    canvas.drawVertices(untexturedVerts, BlendMode.dst, paint);

    if (sampleImg != null) {
      final imgShader = scratch != null
          ? scratch.shaderFor(sampleImg, repeatY: false)
          : ui.ImageShader(
              sampleImg,
              TileMode.clamp,
              TileMode.clamp,
              HighwayRenderScratch._identityMat4,
              filterQuality: FilterQuality.medium,
            );
      final texturedVerts = ui.Vertices.raw(
        ui.VertexMode.triangles,
        _warmupPos,
        textureCoordinates: _warmupUv,
        colors: _warmupCol,
        indices: _warmupIdx,
      );

      // 2. Textured Vertices.raw + BlendMode.modulate (srcOver: notes/ribbons/combo)
      paint
        ..shader = imgShader
        ..blendMode = BlendMode.srcOver
        ..color = const Color(0xFFFFFFFF)
        ..colorFilter = null;
      canvas.drawVertices(texturedVerts, BlendMode.modulate, paint);

      // 3. Textured Vertices.raw + BlendMode.modulate (plus: KeyBeams/shimmer/glows)
      paint.blendMode = BlendMode.plus;
      canvas.drawVertices(texturedVerts, BlendMode.modulate, paint);

      final src1x1 = Rect.fromLTWH(
        0.0,
        0.0,
        math.min(1.0, sampleImg.width.toDouble()),
        math.min(1.0, sampleImg.height.toDouble()),
      );

      // 4. drawImageRect + BlendMode.plus (stage rings, starbursts, flares)
      paint
        ..shader = null
        ..blendMode = BlendMode.plus
        ..color = _warmupAlphaColor
        ..colorFilter = null;
      canvas.drawImageRect(sampleImg, src1x1, _warmupClipRect, paint);

      // 5. drawImageRect + ColorFilter.mode (plus & srcOver: Hold/Slide sparks)
      paint
        ..blendMode = BlendMode.plus
        ..color = _warmupAlphaColor
        ..colorFilter = _slideSparkFilter;
      canvas.drawImageRect(sampleImg, src1x1, _warmupClipRect, paint);

      paint
        ..blendMode = BlendMode.srcOver
        ..colorFilter = _holdSparkFilter;
      canvas.drawImageRect(sampleImg, src1x1, _warmupClipRect, paint);
      paint.colorFilter = null;
    }

    // 6. Optional FragmentShader warmup (`shaders/highway_3d.frag`)
    if (shader != null) {
      try {
        for (int i = 0; i < HighwayShaderUniforms.totalFloats; i++) {
          shader.setFloat(i, 0.0);
        }
        shader.setFloat(HighwayShaderUniforms.viewportWidth, 1.0);
        shader.setFloat(HighwayShaderUniforms.viewportHeight, 1.0);
        shader.setFloat(HighwayShaderUniforms.camHeight, HighwayProjection.camHeight);
        shader.setFloat(HighwayShaderUniforms.camBack, HighwayProjection.camBack);
        shader.setFloat(HighwayShaderUniforms.camSinTheta, HighwayProjection.sinTheta);
        shader.setFloat(HighwayShaderUniforms.camCosTheta, HighwayProjection.cosTheta);
        shader.setFloat(HighwayShaderUniforms.projFx, HighwayProjection.fx);
        shader.setFloat(HighwayShaderUniforms.projFy, HighwayProjection.fy);
        shader.setFloat(HighwayShaderUniforms.projZFar, HighwayProjection.zFar);
        shader.setFloat(HighwayShaderUniforms.projZCover, HighwayProjection.zFar);
        shader.setFloat(HighwayShaderUniforms.measureIntervalZ, 1.0);
        shader.setFloat(HighwayShaderUniforms.hitBurst0Lane, -1.0);
        shader.setFloat(HighwayShaderUniforms.hitBurst1Lane, -1.0);
        shader.setFloat(HighwayShaderUniforms.hitBurst2Lane, -1.0);
        shader.setFloat(HighwayShaderUniforms.hitBurst3Lane, -1.0);
        paint
          ..shader = shader
          ..blendMode = BlendMode.srcOver
          ..color = _warmupAlphaColor
          ..colorFilter = null;
        canvas.drawRect(_warmupClipRect, paint);
      } catch (_) {
        // Ignore shader warmup errors on fallback backends.
      }
    }

    canvas.restore();
    scratch?.markPipelinesWarmedUp();
  }

  /// Executes [paintPipelineWarmup] synchronously onto a tiny 4x4 offscreen
  /// `ui.PictureRecorder` -> `toImageSync(4, 4)` surface and disposes it
  /// immediately so Vulkan/Metal drivers precompile PSOs during song boot
  /// before BGM playback starts. Safe no-op in headless/unsupported backends.
  static void runOffscreenPipelineWarmup(
    NoteTextureAtlas? atlas, [
    ui.FragmentShader? shader,
    HighwayRenderScratch? scratch,
  ]) {
    if (scratch != null && scratch.hasWarmedUpPipelines) return;
    ui.Picture? picture;
    ui.Image? image;
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, const Rect.fromLTWH(0.0, 0.0, 4.0, 4.0));
      paintPipelineWarmup(canvas, atlas, shader, scratch);
      picture = recorder.endRecording();
      image = picture.toImageSync(4, 4);
    } catch (_) {
      // Safe no-op on environments without synchronous rasterizer support.
    } finally {
      image?.dispose();
      picture?.dispose();
    }
  }

  double get _timeSec => wallTimeSec > 0 ? wallTimeSec : currentTimeMs * 0.001;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 1.0 || size.height <= 1.0) return;

    if ((warmupPipelineOnFirstPaint || scratch.isPipelineWarmupRequested) &&
        !scratch.hasWarmedUpPipelines) {
      paintPipelineWarmup(
        canvas,
        textureAtlas,
        shaderHost?.shader,
        scratch,
      );
    }

    final proj = scratch.projectionFor(size, settings);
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
    scratch.beginRibbonEnergyFrame(currentTimeMs);
    if (atlas != null && atlas.hasAuthenticNotes) {
      _paintAuthenticNotesPass2(canvas, proj, chartIdx, timeline, atlas);
    } else {
      final batch = scratch.unifiedNoteBatch..reset();
      _emitAllNotesToSortedBatch(batch, proj, chartIdx, timeline);
      batch.flush(canvas, scratch.vertexPaint);
      _paintNoteDetailAccents(canvas, proj, chartIdx, timeline);
    }
    scratch.pruneRibbonEnergy(scratch.lastRenderedRibbonNoteIds);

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

    // 3–5. Pure static highway deck geometry (dark trapezoid backing,
    // 6/8 perspective `stageDeckFloor` slices, flanking golden `stageSideRail`,
    // and fixed `notesFieldLineMajor/Minor` 16-lane dividers) baked once into
    // a cached `ui.Image` keyed by geometry & texture identities (iOS-R5).
    final bakedDeck = _ensureBakedStaticDeck(size, proj, atlas);
    if (bakedDeck != null) {
      scratch.texturePaint
        ..blendMode = BlendMode.srcOver
        ..color = const Color(0xFFFFFFFF)
        ..colorFilter = null;
      canvas.drawImageRect(
        bakedDeck,
        Rect.fromLTWH(
          0.0,
          0.0,
          bakedDeck.width.toDouble(),
          bakedDeck.height.toDouble(),
        ),
        rect,
        scratch.texturePaint,
      );
    } else {
      _paintStaticDeckGeometry(canvas, proj, atlas);
    }

    // 6. Scrolling Measure Barlines (`chu_barline_white_v10.svo` `64x8`)
    final zNear = proj.deckBottomZNorm;
    final lineColor = _stageLineColorValue(atlas.stageLineColor);
    final bpm = chart.baseBpm > 1.0 ? chart.baseBpm : 120.0;
    final msPerBeat = 60000.0 / bpm;
    final firstBeatIndex = (nowVisualMs / msPerBeat).floor();
    final maxBeatsAhead = (proj.visibleDurationMs / msPerBeat).ceil() + 2;
    final barTex = atlas.barLineWhite;
    final barBatch = scratch._singleTexBatch..reset();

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
        barBatch.addQuad(
          tl.x,
          tl.y,
          tr.x,
          tr.y,
          br.x,
          br.y,
          bl.x,
          bl.y,
          0.0,
          0.0,
          barTex.width.toDouble(),
          barTex.height.toDouble(),
          (aByte << 24) | 0x00FFFFFF,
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
    if (barTex != null && barBatch.quadCount > 0) {
      barBatch.flush(canvas, barTex, scratch, blendMode: BlendMode.srcOver);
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

  /// Ensures Pass 1 pure-static deck geometry (steps 3–5) is baked into a
  /// cached `ui.Image` on [scratch], returning `null` to fall back cleanly to
  /// live drawing if synchronous rasterization is unavailable.
  ui.Image? _ensureBakedStaticDeck(
    Size size,
    HighwayProjection proj,
    NoteTextureAtlas atlas,
  ) {
    if (scratch.matchesStaticDeckKey(size: size, proj: proj, atlas: atlas)) {
      return scratch.bakedStaticDeckImage;
    }

    double bakeScale = 1.0;
    final views = ui.PlatformDispatcher.instance.views;
    if (views.isNotEmpty) {
      final dpr = views.first.devicePixelRatio;
      if (dpr > 1.0 && size.width < 1200.0) {
        bakeScale = math.min(dpr, math.min(1.5, 1600.0 / size.width));
      }
    }
    final bakeW = (size.width * bakeScale).round().clamp(1, 2048);
    final bakeH = (size.height * bakeScale).round().clamp(1, 2048);

    ui.Picture? picture;
    try {
      final recorder = ui.PictureRecorder();
      final bakeCanvas = Canvas(
        recorder,
        Rect.fromLTWH(0.0, 0.0, bakeW.toDouble(), bakeH.toDouble()),
      );
      bakeCanvas.scale(bakeW / size.width, bakeH / size.height);
      _paintStaticDeckGeometry(bakeCanvas, proj, atlas);
      picture = recorder.endRecording();
      final baked = picture.toImageSync(bakeW, bakeH);
      scratch.storeBakedStaticDeck(
        image: baked,
        size: size,
        proj: proj,
        atlas: atlas,
      );
      return baked;
    } catch (_) {
      scratch.storeBakedStaticDeck(
        image: null,
        size: size,
        proj: proj,
        atlas: atlas,
      );
      return null;
    } finally {
      picture?.dispose();
    }
  }

  /// Paints Pass 1 steps 3–5 pure static geometry (dark smoked-glass deck
  /// trapezoid, 6/8 perspective `stageDeckFloor` slices, left/right golden
  /// `stageSideRail`, and fixed 16-lane `notesFieldLineMajor/Minor` dividers).
  void _paintStaticDeckGeometry(
    Canvas canvas,
    HighwayProjection proj,
    NoteTextureAtlas atlas,
  ) {
    final zNear = proj.deckBottomZNorm;
    const zFar = 1.0;

    // 3. Translucent 3D Highway Deck Trapezoid (keeps outer stage vivid!)
    final deckTopL = proj.projectDeckGround(0.0, zFar);
    final deckTopR = proj.projectDeckGround(16.0, zFar);
    final deckBotR = proj.projectDeckGround(16.0, zNear);
    final deckBotL = proj.projectDeckGround(0.0, zNear);

    final deckPath = scratch.scratchPath
      ..reset()
      ..moveTo(deckTopL.x, deckTopL.y)
      ..lineTo(deckTopR.x, deckTopR.y)
      ..lineTo(deckBotR.x, deckBotR.y)
      ..lineTo(deckBotL.x, deckBotL.y)
      ..close();

    scratch.fillPaint
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Color(0x9E0B1020),
          Color(0xC2090E1C),
          Color(0xCC0D1324),
        ],
      ).createShader(
        Rect.fromLTRB(deckBotL.x, deckTopL.y, deckBotR.x, deckBotL.y),
      )
      ..blendMode = BlendMode.srcOver;
    canvas.drawPath(deckPath, scratch.fillPaint);
    scratch.fillPaint.shader = null;

    // Textured `nf_*.afb` deck floor (`512x1024`) projected in perspective strips
    final deckImg = atlas.stageDeckFloor;
    if (deckImg != null) {
      final strips = proj.isHiddenTouchpadMode ? 8 : 6;
      final imgW = deckImg.width.toDouble();
      final imgH = deckImg.height.toDouble();
      final batch = scratch._singleTexBatch..reset();
      for (int s = 0; s < strips; s++) {
        final t0 = s / strips;
        final t1 = (s + 1) / strips;
        final za = zNear + (zFar - zNear) * t0;
        final zb = zNear + (zFar - zNear) * t1;
        final pAL = proj.projectDeckGround(0.0, za);
        final pAR = proj.projectDeckGround(16.0, za);
        final pBL = proj.projectDeckGround(0.0, zb);
        final pBR = proj.projectDeckGround(16.0, zb);
        final vTop = (1.0 - t1) * imgH;
        final vBot = (1.0 - t0) * imgH;
        batch.addQuad(
          pBL.x,
          pBL.y,
          pBR.x,
          pBR.y,
          pAR.x,
          pAR.y,
          pAL.x,
          pAL.y,
          0.0,
          vTop,
          imgW,
          vBot,
          0xCCFFFFFF,
        );
      }
      batch.flush(canvas, deckImg, scratch, blendMode: BlendMode.srcOver);
    }

    // 4. Flanking Golden Metallic Side Rails (`nf_*.afb` DDS[2], `32x512`)
    final railImg = atlas.stageSideRail;
    if (railImg != null) {
      final railW = railImg.width.toDouble();
      final railH = railImg.height.toDouble();
      const railSpanL = 0.48;
      final batch = scratch._singleTexBatch..reset();
      // Left rail: [-0.48 .. 0.0]
      final lTL = proj.projectDeckGround(-railSpanL, zFar);
      final lTR = proj.projectDeckGround(0.0, zFar);
      final lBR = proj.projectDeckGround(0.0, zNear);
      final lBL = proj.projectDeckGround(-railSpanL, zNear);
      batch.addQuad(
        lTL.x,
        lTL.y,
        lTR.x,
        lTR.y,
        lBR.x,
        lBR.y,
        lBL.x,
        lBL.y,
        0.0,
        0.0,
        railW,
        railH,
        0xF2FFFFFF,
      );
      // Right rail: [16.0 .. 16.48] (mirrored UV horizontally)
      final rTL = proj.projectDeckGround(16.0, zFar);
      final rTR = proj.projectDeckGround(16.0 + railSpanL, zFar);
      final rBR = proj.projectDeckGround(16.0 + railSpanL, zNear);
      final rBL = proj.projectDeckGround(16.0, zNear);
      batch.addQuad(
        rTL.x,
        rTL.y,
        rTR.x,
        rTR.y,
        rBR.x,
        rBR.y,
        rBL.x,
        rBL.y,
        railW,
        0.0,
        0.0,
        railH,
        0xF2FFFFFF,
      );
      batch.flush(canvas, railImg, scratch, blendMode: BlendMode.srcOver);
    }

    // 5. Stage-colored 16-lane highway dividers (`chu_notesfield_line_<color>_*`)
    final lineColor = _stageLineColorValue(atlas.stageLineColor);
    final majorTex = atlas.notesFieldLineMajor;
    final minorTex = atlas.notesFieldLineMinor;

    if (majorTex != null) {
      final majorH = majorTex.height.toDouble();
      final batch = scratch._singleTexBatch..reset();
      for (int i = 0; i <= HighwayProjection.laneCount; i += 4) {
        final isEdge = i == 0 || i == HighwayProjection.laneCount;
        final halfW = isEdge ? 0.16 : 0.10;
        final tl = proj.projectDeckGround(i - halfW, zFar);
        final tr = proj.projectDeckGround(i + halfW, zFar);
        final br = proj.projectDeckGround(i + halfW, zNear);
        final bl = proj.projectDeckGround(i - halfW, zNear);
        batch.addQuad(
          tl.x,
          tl.y,
          tr.x,
          tr.y,
          br.x,
          br.y,
          bl.x,
          bl.y,
          26.0,
          0.0,
          38.0,
          majorH,
          isEdge ? 0xE6FFFFFF : 0xB8FFFFFF,
        );
      }
      batch.flush(canvas, majorTex, scratch, blendMode: BlendMode.plus);
    }

    if (minorTex != null) {
      final minorH = minorTex.height.toDouble();
      final batch = scratch._singleTexBatch..reset();
      for (int i = 2; i < HighwayProjection.laneCount; i += 4) {
        const halfW = 0.06;
        final tl = proj.projectDeckGround(i - halfW, zFar);
        final tr = proj.projectDeckGround(i + halfW, zFar);
        final br = proj.projectDeckGround(i + halfW, zNear);
        final bl = proj.projectDeckGround(i - halfW, zNear);
        batch.addQuad(
          tl.x,
          tl.y,
          tr.x,
          tr.y,
          br.x,
          br.y,
          bl.x,
          bl.y,
          4.0,
          1.0,
          12.0,
          minorH,
          0x70FFFFFF,
        );
      }
      batch.flush(canvas, minorTex, scratch, blendMode: BlendMode.plus);
    }

    scratch.strokePaint.blendMode = BlendMode.srcOver;
    for (int i = 0; i <= HighwayProjection.laneCount; i++) {
      final isEdge = i == 0 || i == HighwayProjection.laneCount;
      final isMajor = (i % 4) == 0;
      final isOctave = (i % 2) == 0;
      if (majorTex != null && (isEdge || isMajor)) continue;
      if (minorTex != null && isOctave) continue;
      final top = proj.projectDeckGround(i.toDouble(), zFar);
      final bot = proj.projectDeckGround(i.toDouble(), zNear);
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
    const int shadowArgb = 0x70060C18;
    final int tintArgb = tint.toARGB32();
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
      final batch = scratch._singleTexBatch..reset();
      batch.addRect(dst.shift(Offset(0, 3.0 * refScale)), src, shadowArgb);
      batch.addRect(dst, src, tintArgb);
      batch.flush(canvas, borderImg, scratch, blendMode: BlendMode.srcOver);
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

      final digitsStartX = cursorX;
      final digitBatch = scratch._singleTexBatch..reset();
      bool hasComma = false;

      for (int i = 1; i < formatted.length; i++) {
        final ch = formatted[i];
        if (ch == ',') {
          hasComma = true;
          cursorX += commaW + kernPx;
          continue;
        }
        final d = ch.codeUnitAt(0) - 48;
        if (d < 0 || d > 9) continue;
        final tight = AuthenticStageSpriteSpecs.comboDigitTightRects[d];
        final w = digitH * (tight.width / tight.height);
        digitBatch.addRect(
          Rect.fromLTWH(cursorX, topY, w, digitH),
          tight,
          tintArgb,
        );
        cursorX += w + kernPx;
      }
      digitBatch.flush(canvas, digitsImg, scratch, blendMode: BlendMode.srcOver);

      final commaImg = atlas?.borderComma;
      if (hasComma && commaImg != null) {
        const cSrc = AuthenticStageSpriteSpecs.scoreCommaCrop;
        final cH = digitH * 0.65;
        final cW = cH * (cSrc.width / cSrc.height);
        final commaBatch = scratch._singleTexBatch..reset();
        double cx = digitsStartX;
        for (int i = 1; i < formatted.length; i++) {
          final ch = formatted[i];
          if (ch == ',') {
            commaBatch.addRect(
              Rect.fromLTWH(
                cx + (commaW - cW) * 0.5,
                topY + digitH - cH + 4.0 * refScale,
                cW,
                cH,
              ),
              cSrc,
              tintArgb,
            );
            cx += commaW + kernPx;
            continue;
          }
          final d = ch.codeUnitAt(0) - 48;
          if (d < 0 || d > 9) continue;
          final tight = AuthenticStageSpriteSpecs.comboDigitTightRects[d];
          cx += digitH * (tight.width / tight.height) + kernPx;
        }
        commaBatch.flush(canvas, commaImg, scratch, blendMode: BlendMode.srcOver);
      }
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
    scratch.lastPaintedFieldInfoValue = scratch.ensureJudgeCountPainters(
      refScale,
      snapshot.justiceCritical,
      snapshot.justice,
      snapshot.attack,
      snapshot.miss,
    );

    final labels = scratch.judgeCountLabelPainters;
    final values = scratch.judgeCountValuePainters;
    for (int i = 0; i < 4; i++) {
      final y = topY + i * rowH;
      final labelTp = labels[i]!;
      final valTp = values[i]!;
      labelTp.paint(
        canvas,
        Offset(centerX - halfW, y + (rowH - labelTp.height) * 0.5),
      );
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
    const int shadowArgb = 0x70060C18;
    final int tintArgb = tint.toARGB32();

    // 1. `"COMBO"` header label sprite (`512x64` crop `(4, 2, 504, 60)`),
    //    batched shadow + main into ONE drawVertices (zero ColorFilter / Paint alloc).
    final labelImg = atlas.comboLabel;
    if (labelImg != null) {
      const src = AuthenticStageSpriteSpecs.comboLabelCrop;
      final labelW = labelH * (src.width / src.height);
      final labelDst = Rect.fromCenter(
        center: Offset(centerX, centerY - 68.0 * refScale),
        width: labelW,
        height: labelH,
      );
      final batch = scratch._singleTexBatch..reset();
      batch.addRect(labelDst.shift(Offset(0, 3.0 * refScale)), src, shadowArgb);
      batch.addRect(labelDst, src, tintArgb);
      batch.flush(canvas, labelImg, scratch, blendMode: BlendMode.srcOver);
    }

    // 2. Tight-ink bitmap digits `0..9` with +10px kerning at native 128px height,
    //    batched shadow + main glyphs into ONE drawVertices with vertex colors!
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

    final batch = scratch._singleTexBatch..reset();
    final shadowTop = -digitH + 4.0 * refScale;
    double cursorX = -totalW * 0.5;
    for (int i = 0; i < comboStr.length; i++) {
      final d = comboStr.codeUnitAt(i) - 48;
      if (d < 0 || d > 9) continue;
      final tight = AuthenticStageSpriteSpecs.comboDigitTightRects[d];
      final w = digitH * (tight.width / tight.height);
      batch.addQuad(
        cursorX,
        shadowTop,
        cursorX + w,
        shadowTop,
        cursorX + w,
        shadowTop + digitH,
        cursorX,
        shadowTop + digitH,
        tight.left,
        tight.top,
        tight.right,
        tight.bottom,
        shadowArgb,
      );
      cursorX += w + kernPx;
    }

    cursorX = -totalW * 0.5;
    for (int i = 0; i < comboStr.length; i++) {
      final d = comboStr.codeUnitAt(i) - 48;
      if (d < 0 || d > 9) continue;
      final tight = AuthenticStageSpriteSpecs.comboDigitTightRects[d];
      final w = digitH * (tight.width / tight.height);
      batch.addQuad(
        cursorX,
        -digitH,
        cursorX + w,
        -digitH,
        cursorX + w,
        0.0,
        cursorX,
        0.0,
        tight.left,
        tight.top,
        tight.right,
        tight.bottom,
        tintArgb,
      );
      cursorX += w + kernPx;
    }
    batch.flush(canvas, digitsImg, scratch, blendMode: BlendMode.srcOver);
    canvas.restore();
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
    final laneHitStrength = scratch.laneHitStrength..fillRange(0, 16, 0.0);
    final laneHitColor = scratch.laneHitColor..fillRange(0, 16, 0);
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

    final beamBatch = scratch._singleTexBatch..reset();
    final beamW = beamImg?.width.toDouble() ?? 0.0;
    final beamH = beamImg?.height.toDouble() ?? 0.0;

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
        beamBatch.addQuad(
          tl.x,
          tl.y,
          tr.x,
          tr.y,
          br.x,
          br.y,
          bl.x,
          bl.y,
          0.0,
          beamH,
          beamW,
          0.0,
          argb,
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
    if (beamImg != null && beamBatch.quadCount > 0) {
      beamBatch.flush(canvas, beamImg, scratch, blendMode: BlendMode.plus);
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
          note.type == NoteType.airHold ||
          note.isAirCrush) &&
      note.effectiveEndMs > note.timeMs + 0.5;

  /// Soft stack-density alpha attenuation for concurrent AirHold / AirSlide /
  /// AirCrush ribbons so 2~5+ overlapping elevated trails stay crystal-clear
  /// and never stack into an opaque wall over ground notes.
  static double _airRibbonDensityScale(int visibleAirRibbonCount) {
    if (visibleAirRibbonCount >= 5) return 0.74;
    if (visibleAirRibbonCount >= 3) return 0.82;
    if (visibleAirRibbonCount == 2) return 0.90;
    return 1.0;
  }

  /// Gentle attenuation when dense streams of volumetric Air arrows / AirAction
  /// prisms crowd the highway simultaneously.
  static double _airArrowDensityScale(int visibleVolAirCount) {
    if (visibleVolAirCount >= 5) return 0.85;
    if (visibleVolAirCount >= 3) return 0.90;
    return 1.0;
  }

  /// Soft far-horizon compression fade so stacked aerial trails near `z -> 1.0`
  /// do not bunch into an opaque haze over distant ground notes.
  static double _airFarZAttenuation(double zNorm) {
    if (zNorm <= 0.62) return 1.0;
    return (1.0 - ((zNorm - 0.62) / 0.38) * 0.22).clamp(0.78, 1.0);
  }

  static int _argbWithAlpha(int rgb24, double alpha) {
    final aByte = (alpha.clamp(0.0, 1.0) * 255.0).round().clamp(0, 255);
    return (aByte << 24) | (rgb24 & 0x00FFFFFF);
  }

  /// Whether a sustained Hold/Slide note is currently in its dimmed
  /// released/missed state (head passed late window and not actively held).
  bool _isLongNoteDimmed(ChartNote note, bool isActive) =>
      !isActive && currentTimeMs > note.timeMs + 135.0;

  double _pointZ(
    HighwayProjection proj,
    SoflanTimeline timeline,
    double timeMs, {
    int hiSpeedGroup = 0,
    double scrollSpeed = 1.0,
  }) {
    return proj.visualMsToZ(
      timeline.relativeVisualMsForPoint(
        timeMs,
        currentTimeMs,
        hiSpeedGroup: hiSpeedGroup,
        scrollSpeed: scrollSpeed,
      ),
    );
  }

  /// Subdivides a ribbon segment `(t0..t1)` into depth-monotone sub-segments so
  /// ribbons spanning `SFL`/`SLP` freezes (`0.0x`), speed changes, or reversals
  /// (`< 0.0x`) obey the Monotone Slice Invariant without ever clipping away
  /// visible interiors, and cleanly connects split-group / split-DCM vertices.
  void _forEachMonotoneSpan(
    HighwayProjection proj,
    SoflanTimeline timeline, {
    required double t0,
    required double l0,
    required double w0,
    required int g0,
    required double s0,
    required double t1,
    required double l1,
    required double w1,
    required int g1,
    required double s1,
    bool isCurve = false,
    int curveSubSteps = 1,
    double prevLane = 0.0,
    double nextLane = 0.0,
    required void Function(
      double timeA,
      double zA,
      double laneA,
      double widthA,
      double timeB,
      double zB,
      double laneB,
      double widthB,
    ) emit,
  }) {
    final dt = t1 - t0;
    final sameAttrs = g0 == g1 && (s0 - s1).abs() < 1e-9;

    if (dt.abs() <= 1e-6) {
      emit(
        t0,
        _pointZ(proj, timeline, t0, hiSpeedGroup: g0, scrollSpeed: s0),
        l0.clamp(0.0, 16.0),
        w0.clamp(1.0, 16.0),
        t1,
        _pointZ(proj, timeline, t1, hiSpeedGroup: g1, scrollSpeed: s1),
        l1.clamp(0.0, 16.0),
        w1.clamp(1.0, 16.0),
      );
      return;
    }

    double sampleLane(double u) {
      final raw = isCurve
          ? _catmullRom(prevLane, l0, l1, nextLane, u)
          : l0 + (l1 - l0) * u;
      return raw.clamp(0.0, 16.0);
    }

    double sampleWidth(double u) => (w0 + (w1 - w0) * u).clamp(1.0, 16.0);

    if (!sameAttrs) {
      final zStart =
          _pointZ(proj, timeline, t0, hiSpeedGroup: g0, scrollSpeed: s0);
      final zEnd =
          _pointZ(proj, timeline, t1, hiSpeedGroup: g1, scrollSpeed: s1);
      if (!isCurve || curveSubSteps <= 1) {
        emit(
          t0,
          zStart,
          l0.clamp(0.0, 16.0),
          w0.clamp(1.0, 16.0),
          t1,
          zEnd,
          l1.clamp(0.0, 16.0),
          w1.clamp(1.0, 16.0),
        );
        return;
      }
      for (int k = 0; k < curveSubSteps; k++) {
        final u0 = k / curveSubSteps;
        final u1 = (k + 1) / curveSubSteps;
        emit(
          t0 + dt * u0,
          zStart + (zEnd - zStart) * u0,
          sampleLane(u0),
          sampleWidth(u0),
          t0 + dt * u1,
          zStart + (zEnd - zStart) * u1,
          sampleLane(u1),
          sampleWidth(u1),
        );
      }
      return;
    }

    // Uniform (hiSpeedGroup, scrollSpeed) across this span.
    final hasTimelineBreaks = timeline.segmentCountFor(g0) > 1;
    if (!hasTimelineBreaks) {
      if (!isCurve || curveSubSteps <= 1) {
        emit(
          t0,
          _pointZ(proj, timeline, t0, hiSpeedGroup: g0, scrollSpeed: s0),
          l0.clamp(0.0, 16.0),
          w0.clamp(1.0, 16.0),
          t1,
          _pointZ(proj, timeline, t1, hiSpeedGroup: g0, scrollSpeed: s0),
          l1.clamp(0.0, 16.0),
          w1.clamp(1.0, 16.0),
        );
        return;
      }
      for (int k = 0; k < curveSubSteps; k++) {
        final u0 = k / curveSubSteps;
        final u1 = (k + 1) / curveSubSteps;
        final ta = t0 + dt * u0;
        final tb = t0 + dt * u1;
        emit(
          ta,
          _pointZ(proj, timeline, ta, hiSpeedGroup: g0, scrollSpeed: s0),
          sampleLane(u0),
          sampleWidth(u0),
          tb,
          _pointZ(proj, timeline, tb, hiSpeedGroup: g0, scrollSpeed: s0),
          sampleLane(u1),
          sampleWidth(u1),
        );
      }
      return;
    }

    // Collect interior SoflanTimeline breakpoints within (t0, t1) for group g0.
    final bps = scratch.soflanBreakpoints;
    timeline.collectBreakpointsInRange(t0, t1, bps, hiSpeedGroup: g0);
    if (bps.isEmpty) {
      if (!isCurve || curveSubSteps <= 1) {
        emit(
          t0,
          _pointZ(proj, timeline, t0, hiSpeedGroup: g0, scrollSpeed: s0),
          l0.clamp(0.0, 16.0),
          w0.clamp(1.0, 16.0),
          t1,
          _pointZ(proj, timeline, t1, hiSpeedGroup: g0, scrollSpeed: s0),
          l1.clamp(0.0, 16.0),
          w1.clamp(1.0, 16.0),
        );
        return;
      }
      for (int k = 0; k < curveSubSteps; k++) {
        final u0 = k / curveSubSteps;
        final u1 = (k + 1) / curveSubSteps;
        final ta = t0 + dt * u0;
        final tb = t0 + dt * u1;
        emit(
          ta,
          _pointZ(proj, timeline, ta, hiSpeedGroup: g0, scrollSpeed: s0),
          sampleLane(u0),
          sampleWidth(u0),
          tb,
          _pointZ(proj, timeline, tb, hiSpeedGroup: g0, scrollSpeed: s0),
          sampleLane(u1),
          sampleWidth(u1),
        );
      }
      return;
    }

    // Merge uniform curve samples (if any) with Soflan breakpoints into scratch.soflanSpanTimes.
    final times = scratch.soflanSpanTimes..clear();
    final steps = (isCurve && curveSubSteps > 1) ? curveSubSteps : 1;
    for (int k = 0; k <= steps; k++) {
      times.add(t0 + dt * (k / steps));
    }
    for (int b = 0; b < bps.length; b++) {
      times.add(bps[b]);
    }
    if (dt >= 0.0) {
      times.sort();
    } else {
      times.sort((a, b) => b.compareTo(a));
    }

    double prevT = times[0];
    double prevU = 0.0;
    double prevZ =
        _pointZ(proj, timeline, prevT, hiSpeedGroup: g0, scrollSpeed: s0);
    double prevL = sampleLane(0.0);
    double prevW = sampleWidth(0.0);
    for (int i = 1; i < times.length; i++) {
      final curT = times[i];
      if ((curT - prevT).abs() < 1e-5) continue;
      final curU = ((curT - t0) / dt).clamp(0.0, 1.0);
      final curZ =
          _pointZ(proj, timeline, curT, hiSpeedGroup: g0, scrollSpeed: s0);
      final curL = sampleLane(curU);
      final curW = sampleWidth(curU);
      emit(prevT, prevZ, prevL, prevW, curT, curZ, curL, curW);
      prevT = curT;
      prevU = curU;
      prevZ = curZ;
      prevL = curL;
      prevW = curW;
    }
    // Silence unused-local analyzer check while documenting final progress.
    assert(prevU >= 0.0);
  }

  void _paintAuthenticNotesPass2(
    Canvas canvas,
    HighwayProjection proj,
    SoflanChartIndex chartIdx,
    SoflanTimeline timeline,
    NoteTextureAtlas atlas,
  ) {
    final activeIds = snapshot.activeNoteIds;
    final completedIds = snapshot.completedNoteIds;
    // Include Air arrow/prism near-fade margin (`safeNearClip - 0.14`) so
    // fading aerial notes past the judge line are never prematurely culled.
    final minRelVisualMs =
        (proj.safeNearClip - 0.14) * HighwayProjection.zFar / proj.kz;
    final maxRelVisualMs = proj.zCover / proj.kz;

    final ribbons = scratch.visRibbons..clear();
    final groundNotes = scratch.visGroundNotes..clear();
    final airHolds = scratch.visAirHolds..clear();
    final airCrushes = scratch.visAirCrushes..clear();
    final volAir = scratch.visVolumetricAir..clear();

    final notes = chart.notes;
    chartIdx.forEachVisibleIndex(
      currentTimeMs: currentTimeMs,
      minRelativeVisualMs: minRelVisualMs,
      maxRelativeVisualMs: maxRelVisualMs,
      onVisible: (int i) {
        final note = notes[i];
        // Defense-in-depth: NEVER cull a sustained Hold/Slide/AirHold ribbon
        // before `currentTimeMs >= note.effectiveEndMs` even if a session
        // prematurely added its ID to `completedNoteIds`.
        final isSustained = _isSustainedNote(note);
        if (completedIds.contains(note.id) &&
            (!isSustained || currentTimeMs >= note.effectiveEndMs)) {
          return;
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
            if (note.isAirCrush) {
              airCrushes.add(note);
            } else {
              volAir.add(note);
            }
            break;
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
      },
    );

    // Under multi-group `SLA`/`SLP`, Donkama `DCM` overtaking, or reverse
    // Soflan (`speed < 0`), `timeMs` order no longer guarantees far-to-near `Z`
    // order. Sort ascending by relative visual depth so reverse iteration paints
    // strictly far -> near! (Zero overhead on standard monotone charts.)
    if (!chartIdx.isMonotoneGroup0) {
      int compareByAscDepth(ChartNote a, ChartNote b) {
        final za = timeline.relativeVisualMsForPoint(
          a.timeMs,
          currentTimeMs,
          hiSpeedGroup: a.hiSpeedGroup,
          scrollSpeed: a.scrollSpeed,
        );
        final zb = timeline.relativeVisualMsForPoint(
          b.timeMs,
          currentTimeMs,
          hiSpeedGroup: b.hiSpeedGroup,
          scrollSpeed: b.scrollSpeed,
        );
        final c = za.compareTo(zb);
        if (c != 0) return c;
        final tc = a.timeMs.compareTo(b.timeMs);
        return tc != 0 ? tc : a.id.compareTo(b.id);
      }

      if (groundNotes.length > 1) groundNotes.sort(compareByAscDepth);
      if (volAir.length > 1) volAir.sort(compareByAscDepth);
    }

    final airRibbonDensity =
        _airRibbonDensityScale(airHolds.length + airCrushes.length);
    final airArrowDensity = _airArrowDensityScale(volAir.length);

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
        densityScale: airRibbonDensity,
      );
    }

    // --- Layer 2: Ground Note Capsules (sorted far -> near, batched per ui.Image) ---
    _paintBatchedGroundNoteCapsules(
      canvas,
      proj,
      timeline,
      groundNotes,
      activeIds,
      atlas,
    );

    // --- Layer 3a: Ultra-Translucent AirCrush / Decorative ALD 3D Trails ---
    for (int i = 0; i < airCrushes.length; i++) {
      final note = airCrushes[i];
      _paintTexturedAirCrushRibbon(
        canvas,
        proj,
        timeline,
        note,
        atlas,
        isActive: activeIds.contains(note.id),
        densityScale: airRibbonDensity,
      );
    }

    // --- Layer 3b: Elevated Translucent Air-Hold / Air-Slide Ribbons & Roofs ---
    for (int i = 0; i < airHolds.length; i++) {
      final note = airHolds[i];
      _paintTexturedAirHoldRibbon(
        canvas,
        proj,
        timeline,
        note,
        atlas,
        isActive: activeIds.contains(note.id),
        densityScale: airRibbonDensity,
      );
    }

    // --- Layer 4: 3D Volumetric Air Arrows & Air-Action Prisms (far -> near) ---
    for (int i = volAir.length - 1; i >= 0; i--) {
      final note = volAir[i];
      if (note.type == NoteType.airAction) {
        _paintTexturedAirActionPrism(
          canvas,
          proj,
          timeline,
          note,
          atlas,
          densityScale: airArrowDensity,
        );
      } else {
        _paintTexturedAirArrow3D(
          canvas,
          proj,
          timeline,
          note,
          atlas,
          densityScale: airArrowDensity,
        );
      }
    }
  }

  /// Computes a strobe-free, note-anchored vertical texture coordinate (`px`)
  /// for a Hold / Slide / AirHold ribbon sample at [sampleTimeMs].
  ///
  /// Anchoring `V` to note-local progress (instead of camera-relative
  /// `HighwayProjection.normToWorldZ(z) * texHeight`, which packed 12 full
  /// magenta/gold/violet cycles across one highway and strobed at ~20 Hz at
  /// note speed 7.5–8.0) guarantees:
  /// - **0 Hz temporal strobe**: every point on a ribbon keeps its exact smooth
  ///   gradient color as it travels down the highway toward the judge line;
  /// - **Zero wrap seam**: uses smooth triangle-folded (ping-pong) progression
  ///   with `TileMode.clamp` so `y=0` pink never hard-jumps to `y=127` violet;
  /// - **Authentic CHUNITHM sheen**: matches real arcade hardware
  ///   (`Melodiniq ULTIMA 16`), where short/medium notes show a single broad
  ///   smooth gradient from head (`vHeadRatio`) through golden/cyan center
  ///   (`0.50`) to tail (`vTailRatio`).
  @visibleForTesting
  static double computeNoteAnchoredRibbonV({
    required double sampleTimeMs,
    required double noteStartMs,
    required double noteEndMs,
    required double texHeight,
    double vHeadRatio = 0.90,
    double vTailRatio = 0.14,
    double longCycleMs = 1600.0,
  }) {
    if (texHeight <= 2.0) return 0.5;
    final dur = math.max(1.0, noteEndMs - noteStartMs);
    final relMs = (sampleTimeMs - noteStartMs).clamp(0.0, dur);

    // For short/medium notes (<= longCycleMs), map 0..1 cleanly once along the
    // ribbon; for very long notes, gently ping-pong every `longCycleMs` so
    // there is never a hard wrap seam and zero relative motion against the note.
    final double uPingPong;
    if (dur <= longCycleMs) {
      uPingPong = relMs / dur;
    } else {
      final uMod = (relMs / longCycleMs) % 2.0;
      uPingPong = uMod <= 1.0 ? uMod : (2.0 - uMod);
    }

    // Keep very short notes biased slightly toward the luminous gold/cyan core
    // (`0.50`) so brief 120ms holds/slides stay vibrant rather than dark-violet.
    final spanScale = (dur / 320.0).clamp(0.55, 1.0);
    final effHead = 0.50 + (vHeadRatio - 0.50) * spanScale;
    final effTail = 0.50 + (vTailRatio - 0.50) * spanScale;
    final vRatio = effHead + (effTail - effHead) * uPingPong;
    return (vRatio * texHeight).clamp(0.5, texHeight - 0.5);
  }

  static int _lerpArgb(int a, int b, double t) {
    final u = t.clamp(0.0, 1.0);
    final a0 = (a >>> 24) & 0xFF;
    final r0 = (a >>> 16) & 0xFF;
    final g0 = (a >>> 8) & 0xFF;
    final b0 = a & 0xFF;
    final a1 = (b >>> 24) & 0xFF;
    final r1 = (b >>> 16) & 0xFF;
    final g1 = (b >>> 8) & 0xFF;
    final b1 = b & 0xFF;
    final oa = (a0 + (a1 - a0) * u).round().clamp(0, 255);
    final or = (r0 + (r1 - r0) * u).round().clamp(0, 255);
    final og = (g0 + (g1 - g0) * u).round().clamp(0, 255);
    final ob = (b0 + (b1 - b0) * u).round().clamp(0, 255);
    return (oa << 24) | (or << 16) | (og << 8) | ob;
  }

  static int _ribbonStateArgb(
    double energy, {
    required int dimmedArgb,
    required int normalArgb,
    required int activeArgb,
  }) {
    if (energy <= 0.5) {
      return _lerpArgb(dimmedArgb, normalArgb, energy * 2.0);
    }
    return _lerpArgb(normalArgb, activeArgb, (energy - 0.5) * 2.0);
  }

  /// Renders a continuous, zero-seam textured ribbon strip in a SINGLE
  /// `canvas.drawVertices` call using preallocated [HighwayRenderScratch]
  /// buffers (`TileMode.clamp` + `FilterQuality.medium`, zero GC).
  void _drawTexturedRibbonStrip(
    Canvas canvas,
    ui.Image image, {
    required int sliceCount,
    required double uLeft,
    required double uRight,
    required Float32List sliceXL,
    required Float32List sliceYL,
    required Float32List sliceXR,
    required Float32List sliceYR,
    Float32List? sliceV,
    double constantV = 0.5,
    required int argb,
    BlendMode blendMode = BlendMode.srcOver,
  }) {
    if (sliceCount < 2) return;
    final pos = scratch.ribbonPos;
    final uv = scratch.ribbonUv;
    final col = scratch.ribbonCol;
    for (int i = 0; i < sliceCount; i++) {
      final p = i * 4;
      final c = i * 2;
      final v = sliceV != null ? sliceV[i] : constantV;
      pos[p] = sliceXL[i];
      pos[p + 1] = sliceYL[i];
      pos[p + 2] = sliceXR[i];
      pos[p + 3] = sliceYR[i];
      uv[p] = uLeft;
      uv[p + 1] = v;
      uv[p + 2] = uRight;
      uv[p + 3] = v;
      col[c] = argb;
      col[c + 1] = argb;
    }
    final paint = scratch.texturedQuadPaint
      ..shader = scratch.shaderFor(image, repeatY: false)
      ..blendMode = blendMode
      ..color = const Color(0xFFFFFFFF)
      ..colorFilter = null;
    final verts = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(pos, 0, sliceCount * 4),
      textureCoordinates: Float32List.sublistView(uv, 0, sliceCount * 4),
      colors: Int32List.sublistView(col, 0, sliceCount * 2),
      indices: Uint16List.sublistView(
        scratch.ribbonIdx,
        0,
        (sliceCount - 1) * 6,
      ),
    );
    canvas.drawVertices(verts, BlendMode.modulate, paint);
  }

  /// Strokes crisp, continuous left & right luminous side rails along a
  /// ribbon strip in ONE `canvas.drawPath` call (zero segment gaps).
  void _strokeRibbonSideRails(
    Canvas canvas, {
    required int sliceCount,
    required Float32List sliceXL,
    required Float32List sliceYL,
    required Float32List sliceXR,
    required Float32List sliceYR,
    required int argb,
    double strokeWidth = 1.45,
  }) {
    if (sliceCount < 2 || ((argb >>> 24) & 0xFF) < 4) return;
    final path = scratch.scratchPath..reset();
    path.moveTo(sliceXL[0], sliceYL[0]);
    for (int i = 1; i < sliceCount; i++) {
      path.lineTo(sliceXL[i], sliceYL[i]);
    }
    path.moveTo(sliceXR[0], sliceYR[0]);
    for (int i = 1; i < sliceCount; i++) {
      path.lineTo(sliceXR[i], sliceYR[i]);
    }
    scratch.strokePaint
      ..blendMode = BlendMode.srcOver
      ..color = Color(argb)
      ..strokeWidth = strokeWidth;
    canvas.drawPath(path, scratch.strokePaint);
  }

  void _paintTexturedHoldRibbon(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas, {
    required bool isActive,
  }) {
    final pts = note.slidePoints;
    final gHead = pts.isNotEmpty ? pts.first.hiSpeedGroup : note.hiSpeedGroup;
    final sHead = pts.isNotEmpty ? pts.first.scrollSpeed : note.scrollSpeed;
    final gTail = pts.length >= 2 ? pts.last.hiSpeedGroup : note.hiSpeedGroup;
    final sTail = pts.length >= 2 ? pts.last.scrollSpeed : note.scrollSpeed;
    final isDimmed = _isLongNoteDimmed(note, isActive);
    final minClipZ = isActive ? 0.0 : proj.safeNearClip;

    final energy = scratch.smoothRibbonEnergy(
      note.id,
      isActive: isActive,
      isDimmed: isDimmed,
    );
    final ribbonArgb = _ribbonStateArgb(
      energy,
      dimmedArgb: 0x7A9C8E70,
      normalArgb: 0xDCFFFFFF,
      activeArgb: 0xF2FFFFFF,
    );
    final railArgb = _ribbonStateArgb(
      energy,
      dimmedArgb: 0x58B8A888,
      normalArgb: 0xBAFFF4D6,
      activeArgb: 0xEBFFFCE0,
    );

    final holdImg = atlas.holdJoint;
    final sliceXL = scratch.ribbonSliceXL;
    final sliceYL = scratch.ribbonSliceYL;
    final sliceXR = scratch.ribbonSliceXR;
    final sliceYR = scratch.ribbonSliceYR;
    final sliceT = scratch.ribbonSliceTimeMs;

    bool renderedAny = false;
    double bestLeadZ = double.infinity;
    double bestLeadLane = note.lane.toDouble();
    double bestLeadWidth = note.width.toDouble();

    void paintHoldSubSpan(
      double timeA,
      double zA,
      double laneA,
      double widthA,
      double timeB,
      double zB,
      double laneB,
      double widthB,
    ) {
      final clipped = proj.clipSegment(
        z0: zA,
        lane0: laneA,
        width0: widthA,
        z1: zB,
        lane1: laneB,
        width1: widthB,
        minZ: minClipZ,
      );
      if (clipped == null || (clipped.z1 - clipped.z0).abs() < 1e-5) return;

      renderedAny = true;
      final segLeadZ = math.min(clipped.z0, clipped.z1);
      if (segLeadZ < bestLeadZ) {
        bestLeadZ = segLeadZ;
        bestLeadLane = clipped.lane0;
        bestLeadWidth = clipped.width0;
      }

      // Recover exact note-local timestamps at the clipped endpoints so UV V is
      // 100% locked to the note's own body (0 Hz strobe at every note speed).
      final dzRaw = zB - zA;
      double segTime0 = timeA;
      double segTime1 = timeB;
      if (dzRaw.abs() > 1e-7) {
        final tClip0 = ((clipped.z0 - zA) / dzRaw).clamp(0.0, 1.0);
        final tClip1 = ((clipped.z1 - zA) / dzRaw).clamp(0.0, 1.0);
        segTime0 = timeA + (timeB - timeA) * tClip0;
        segTime1 = timeA + (timeB - timeA) * tClip1;
      }

      // Smooth subdivision count (never snaps 4->2->1 abruptly) into ONE
      // continuous zero-seam indexed triangle strip!
      final steps = ((clipped.z1 - clipped.z0).abs() / 0.065)
          .ceil()
          .clamp(2, 16);
      final sliceCount = steps + 1;
      final leftL = clipped.lane0 + 0.04;
      final rightL = clipped.lane0 + clipped.width0 - 0.04;

      for (int i = 0; i < sliceCount; i++) {
        final f = i / steps;
        final z = clipped.z0 + (clipped.z1 - clipped.z0) * f;
        final pL = proj.projectGround(leftL, z);
        final pR = proj.projectGround(rightL, z);
        sliceXL[i] = pL.x;
        sliceYL[i] = pL.y;
        sliceXR[i] = pR.x;
        sliceYR[i] = pR.y;
        sliceT[i] = segTime0 + (segTime1 - segTime0) * f;
      }

      if (holdImg != null) {
        final imgW = holdImg.width.toDouble();
        final imgH = holdImg.height.toDouble();
        final sliceV = scratch.ribbonSliceV;
        for (int i = 0; i < sliceCount; i++) {
          sliceV[i] = computeNoteAnchoredRibbonV(
            sampleTimeMs: sliceT[i],
            noteStartMs: note.timeMs,
            noteEndMs: note.effectiveEndMs,
            texHeight: imgH,
            vHeadRatio: 0.91,
            vTailRatio: 0.12,
          );
        }
        _drawTexturedRibbonStrip(
          canvas,
          holdImg,
          sliceCount: sliceCount,
          uLeft: 0.5,
          uRight: imgW - 0.5,
          sliceXL: sliceXL,
          sliceYL: sliceYL,
          sliceXR: sliceXR,
          sliceYR: sliceYR,
          sliceV: sliceV,
          argb: ribbonArgb,
        );

        // Soft active edge aura (`chu_notes_slidejoint_effect_v10.dds`, bright at
        // left/right borders and transparent in the center) — illuminates edges
        // cleanly when held without blowing out or strobing the ribbon interior!
        if (energy > 0.52 && atlas.slideJointEffect != null) {
          final effImg = atlas.slideJointEffect!;
          final auraStrength = ((energy - 0.52) / 0.48).clamp(0.0, 1.0);
          _drawTexturedRibbonStrip(
            canvas,
            effImg,
            sliceCount: sliceCount,
            uLeft: 0.5,
            uRight: effImg.width - 0.5,
            sliceXL: sliceXL,
            sliceYL: sliceYL,
            sliceXR: sliceXR,
            sliceYR: sliceYR,
            constantV: effImg.height * 0.5,
            argb: _argbWithAlpha(0x00FFF2B2, 0.38 * auraStrength),
            blendMode: BlendMode.plus,
          );
        }
      } else {
        // Vector fallback if `holdJoint` DDS failed to load while SVOs loaded.
        final fillColor = Color(
          _ribbonStateArgb(
            energy,
            dimmedArgb: 0x589E9272,
            normalArgb: ChuniColors.noteHold.withValues(alpha: 0.68).toARGB32(),
            activeArgb: ChuniColors.noteHold.withValues(alpha: 0.86).toARGB32(),
          ),
        );
        scratch.fillPaint
          ..shader = null
          ..blendMode = BlendMode.srcOver
          ..color = fillColor;
        final path = scratch.scratchPath..reset();
        path.moveTo(sliceXL[0], sliceYL[0]);
        for (int i = 1; i < sliceCount; i++) {
          path.lineTo(sliceXL[i], sliceYL[i]);
        }
        for (int i = sliceCount - 1; i >= 0; i--) {
          path.lineTo(sliceXR[i], sliceYR[i]);
        }
        path.close();
        canvas.drawPath(path, scratch.fillPaint);
      }

      // Crisp continuous arcade side rails matching `Melodiniq ULTIMA 16`.
      _strokeRibbonSideRails(
        canvas,
        sliceCount: sliceCount,
        sliceXL: sliceXL,
        sliceYL: sliceYL,
        sliceXR: sliceXR,
        sliceYR: sliceYR,
        argb: railArgb,
      );
    }

    _forEachMonotoneSpan(
      proj,
      timeline,
      t0: note.timeMs,
      l0: note.lane.toDouble(),
      w0: note.width.toDouble(),
      g0: gHead,
      s0: sHead,
      t1: note.effectiveEndMs,
      l1: note.lane.toDouble(),
      w1: note.width.toDouble(),
      g1: gTail,
      s1: sTail,
      emit: paintHoldSubSpan,
    );

    if (!renderedAny) return;

    scratch.lastRenderedRibbonNoteIds.add(note.id);
    if (isActive) scratch.lastActiveRibbonNoteIds.add(note.id);
    if (isDimmed) scratch.lastDimmedRibbonNoteIds.add(note.id);
    scratch.lastRibbonLeadingEdge[note.id] = (
      zNorm: bestLeadZ,
      lane: bestLeadLane,
      width: bestLeadWidth,
    );

    // Hold End cap (`ntt_holdend_<WW>.svo`, or crisp metallic fallback if SVO absent)
    final zTail = _pointZ(
      proj,
      timeline,
      note.effectiveEndMs,
      hiSpeedGroup: gTail,
      scrollSpeed: sTail,
    );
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
          argb: _ribbonStateArgb(
            energy,
            dimmedArgb: 0x99A8B2C2,
            normalArgb: 0xFFFFFFFF,
            activeArgb: 0xFFFFFFFF,
          ),
        );
      } else {
        _paintFallbackGroundNoteCapsule(
          canvas,
          proj,
          family: 'holdend',
          lane: note.lane.toDouble(),
          width: note.width.toDouble(),
          zNorm: zTail,
          depthScale: 0.78,
          alpha: isDimmed ? 0.60 : 1.0,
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
    final effImg = atlas.slideJointEffect;

    final energy = scratch.smoothRibbonEnergy(
      note.id,
      isActive: isActive,
      isDimmed: isDimmed,
    );
    final ribbonArgb = _ribbonStateArgb(
      energy,
      dimmedArgb: 0x7084A6C4,
      normalArgb: 0xD2FFFFFF,
      activeArgb: 0xEEFFFFFF,
    );
    final spineArgb = _ribbonStateArgb(
      energy,
      dimmedArgb: 0x5C6AC8E8,
      normalArgb: 0x9C9CF4FF,
      activeArgb: 0xC8D8FBFF,
    );
    final railArgb = _ribbonStateArgb(
      energy,
      dimmedArgb: 0x5288B4D4,
      normalArgb: 0xB4DCF8FF,
      activeArgb: 0xEAF2FCFF,
    );
    final double halfSpine = 0.24 + 0.02 * ((energy - 0.5) * 2.0).clamp(0.0, 1.0);

    bool renderedAny = false;
    double bestLeadZ = double.infinity;
    double bestLeadLane = note.lane.toDouble();
    double bestLeadWidth = note.width.toDouble();

    final sliceXL = scratch.ribbonSliceXL;
    final sliceYL = scratch.ribbonSliceYL;
    final sliceXR = scratch.ribbonSliceXR;
    final sliceYR = scratch.ribbonSliceYR;
    final spinXL = scratch.ribbonSliceSpinXL;
    final spinYL = scratch.ribbonSliceSpinYL;
    final spinXR = scratch.ribbonSliceSpinXR;
    final spinYR = scratch.ribbonSliceSpinYR;
    final sliceT = scratch.ribbonSliceTimeMs;
    final sliceV = scratch.ribbonSliceV;

    int sliceCount = 0;
    double lastZ = double.nan;
    double lastLane = double.nan;
    double lastWidth = double.nan;

    void writeSlice(
      int idx,
      double z,
      double lane,
      double width,
      double sampleTimeMs,
    ) {
      final pL = proj.projectGround(lane + 0.04, z);
      final pR = proj.projectGround(lane + width - 0.04, z);
      sliceXL[idx] = pL.x;
      sliceYL[idx] = pL.y;
      sliceXR[idx] = pR.x;
      sliceYR[idx] = pR.y;
      sliceT[idx] = sampleTimeMs;
      if (spineImg != null) {
        final center = lane + width * 0.5;
        final sL = proj.projectGround(center - halfSpine, z);
        final sR = proj.projectGround(center + halfSpine, z);
        spinXL[idx] = sL.x;
        spinYL[idx] = sL.y;
        spinXR[idx] = sR.x;
        spinYR[idx] = sR.y;
      }
      lastZ = z;
      lastLane = lane;
      lastWidth = width;
    }

    void flushStrip({bool carryLast = false}) {
      if (sliceCount >= 2) {
        if (slideImg != null) {
          final imgW = slideImg.width.toDouble();
          final imgH = slideImg.height.toDouble();
          for (int i = 0; i < sliceCount; i++) {
            sliceV[i] = computeNoteAnchoredRibbonV(
              sampleTimeMs: sliceT[i],
              noteStartMs: note.timeMs,
              noteEndMs: note.effectiveEndMs,
              texHeight: imgH,
              vHeadRatio: 0.85,
              vTailRatio: 0.18,
            );
          }
          _drawTexturedRibbonStrip(
            canvas,
            slideImg,
            sliceCount: sliceCount,
            uLeft: 0.5,
            uRight: imgW - 0.5,
            sliceXL: sliceXL,
            sliceYL: sliceYL,
            sliceXR: sliceXR,
            sliceYR: sliceYR,
            sliceV: sliceV,
            argb: ribbonArgb,
          );
          if (energy > 0.52 && effImg != null) {
            final auraStrength = ((energy - 0.52) / 0.48).clamp(0.0, 1.0);
            _drawTexturedRibbonStrip(
              canvas,
              effImg,
              sliceCount: sliceCount,
              uLeft: 0.5,
              uRight: effImg.width - 0.5,
              sliceXL: sliceXL,
              sliceYL: sliceYL,
              sliceXR: sliceXR,
              sliceYR: sliceYR,
              constantV: effImg.height * 0.5,
              argb: _argbWithAlpha(0x00B8F4FF, 0.34 * auraStrength),
              blendMode: BlendMode.plus,
            );
          }
        } else {
          // Vector fallback if `slideJoint` DDS failed to load while SVOs loaded.
          scratch.fillPaint
            ..shader = null
            ..blendMode = BlendMode.srcOver
            ..color = Color(
              _ribbonStateArgb(
                energy,
                dimmedArgb: 0x4E6B85A0,
                normalArgb:
                    ChuniColors.noteSlide.withValues(alpha: 0.60).toARGB32(),
                activeArgb:
                    ChuniColors.noteSlide.withValues(alpha: 0.82).toARGB32(),
              ),
            );
          final path = scratch.scratchPath..reset();
          path.moveTo(sliceXL[0], sliceYL[0]);
          for (int i = 1; i < sliceCount; i++) {
            path.lineTo(sliceXL[i], sliceYL[i]);
          }
          for (int i = sliceCount - 1; i >= 0; i--) {
            path.lineTo(sliceXR[i], sliceYR[i]);
          }
          path.close();
          canvas.drawPath(path, scratch.fillPaint);
        }

        // Smooth electric cyan center guide spine (`chu_notes_slide_line_v10.dds`,
        // or crisp vector spine fallback when DDS is absent).
        if (spineImg != null) {
          _drawTexturedRibbonStrip(
            canvas,
            spineImg,
            sliceCount: sliceCount,
            uLeft: AuthenticStageSpriteSpecs.slideLineCrop.left,
            uRight: AuthenticStageSpriteSpecs.slideLineCrop.right,
            sliceXL: spinXL,
            sliceYL: spinYL,
            sliceXR: spinXR,
            sliceYR: spinYR,
            constantV: spineImg.height * 0.5,
            argb: spineArgb,
            blendMode: BlendMode.plus,
          );
        } else {
          final spinePath = scratch.scratchPath..reset();
          spinePath.moveTo(
            (sliceXL[0] + sliceXR[0]) * 0.5,
            (sliceYL[0] + sliceYR[0]) * 0.5,
          );
          for (int i = 1; i < sliceCount; i++) {
            spinePath.lineTo(
              (sliceXL[i] + sliceXR[i]) * 0.5,
              (sliceYL[i] + sliceYR[i]) * 0.5,
            );
          }
          scratch.strokePaint
            ..blendMode = BlendMode.srcOver
            ..color = Color(spineArgb)
            ..strokeWidth = 2.2;
          canvas.drawPath(spinePath, scratch.strokePaint);
        }

        // Crisp continuous arcade side rails.
        _strokeRibbonSideRails(
          canvas,
          sliceCount: sliceCount,
          sliceXL: sliceXL,
          sliceYL: sliceYL,
          sliceXR: sliceXR,
          sliceYR: sliceYR,
          argb: railArgb,
        );
      }

      if (carryLast && sliceCount > 0) {
        final last = sliceCount - 1;
        sliceXL[0] = sliceXL[last];
        sliceYL[0] = sliceYL[last];
        sliceXR[0] = sliceXR[last];
        sliceYR[0] = sliceYR[last];
        spinXL[0] = spinXL[last];
        spinYL[0] = spinYL[last];
        spinXR[0] = spinXR[last];
        spinYR[0] = spinYR[last];
        sliceT[0] = sliceT[last];
        sliceCount = 1;
      } else {
        sliceCount = 0;
        lastZ = double.nan;
      }
    }

    void appendSegment(
      double time0,
      double z0,
      double l0,
      double w0,
      double time1,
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
      if (seg == null) {
        flushStrip();
        return;
      }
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

      final dzRaw = z1 - z0;
      double segTime0 = time0;
      double segTime1 = time1;
      if (dzRaw.abs() > 1e-7) {
        final tClip0 = ((seg.z0 - z0) / dzRaw).clamp(0.0, 1.0);
        final tClip1 = ((seg.z1 - z0) / dzRaw).clamp(0.0, 1.0);
        segTime0 = time0 + (time1 - time0) * tClip0;
        segTime1 = time0 + (time1 - time0) * tClip1;
      }

      final sub = ((seg.z1 - seg.z0).abs() / 0.08).ceil().clamp(1, 10);
      final isContiguous = sliceCount > 0 &&
          (seg.z0 - lastZ).abs() < 1e-4 &&
          (seg.lane0 - lastLane).abs() < 1e-3 &&
          (seg.width0 - lastWidth).abs() < 1e-3;

      if (!isContiguous) {
        flushStrip();
      } else if (sliceCount + sub >= HighwayRenderScratch.maxRibbonSlices) {
        flushStrip(carryLast: true);
      }

      final startK = (isContiguous && sliceCount > 0) ? 1 : 0;
      for (int k = startK; k <= sub; k++) {
        if (sliceCount >= HighwayRenderScratch.maxRibbonSlices) {
          flushStrip(carryLast: true);
        }
        final f = k / sub;
        final z = seg.z0 + (seg.z1 - seg.z0) * f;
        final l = seg.lane0 + (seg.lane1 - seg.lane0) * f;
        final w = seg.width0 + (seg.width1 - seg.width0) * f;
        final tMs = segTime0 + (segTime1 - segTime0) * f;
        writeSlice(sliceCount++, z, l, w, tMs);
      }
    }

    if (pts.length < 2) {
      _forEachMonotoneSpan(
        proj,
        timeline,
        t0: note.timeMs,
        l0: note.lane.toDouble(),
        w0: note.width.toDouble(),
        g0: note.hiSpeedGroup,
        s0: note.scrollSpeed,
        t1: note.effectiveEndMs,
        l1: note.lane.toDouble(),
        w1: note.width.toDouble(),
        g1: note.hiSpeedGroup,
        s1: note.scrollSpeed,
        emit: appendSegment,
      );
      flushStrip();
    } else {
      for (int s = 0; s < pts.length - 1; s++) {
        final p0 = pts[s];
        final p1 = pts[s + 1];
        final isCurve =
            p0.isCurve || p1.isCurve || note.type == NoteType.slideCurve;
        final dtSeg = (p1.timeMs - p0.timeMs).abs();
        final subSteps = isCurve ? (dtSeg < 35.0 ? 3 : 10) : 1;
        final pPrev = s > 0 ? pts[s - 1] : p0;
        final pNext = s + 2 < pts.length ? pts[s + 2] : p1;

        _forEachMonotoneSpan(
          proj,
          timeline,
          t0: p0.timeMs,
          l0: p0.lane,
          w0: p0.width,
          g0: p0.hiSpeedGroup,
          s0: p0.scrollSpeed,
          t1: p1.timeMs,
          l1: p1.lane,
          w1: p1.width,
          g1: p1.hiSpeedGroup,
          s1: p1.scrollSpeed,
          isCurve: isCurve,
          curveSubSteps: subSteps,
          prevLane: pPrev.lane,
          nextLane: pNext.lane,
          emit: appendSegment,
        );
      }
      flushStrip();

      // Slide terminal end cap ONLY (`ntt_slideend_<WW>.svo`) — intermediate
      // curve control points flow smoothly through the luminous cyan ribbon
      // without stamping chunky stacked blue bars across the highway!
      final endPt = pts.last;
      final zEnd = _pointZ(
        proj,
        timeline,
        endPt.timeMs,
        hiSpeedGroup: endPt.hiSpeedGroup,
        scrollSpeed: endPt.scrollSpeed,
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
            argb: _ribbonStateArgb(
              energy,
              dimmedArgb: 0x9998AEC4,
              normalArgb: 0xFFFFFFFF,
              activeArgb: 0xFFFFFFFF,
            ),
          );
        } else {
          _paintFallbackGroundNoteCapsule(
            canvas,
            proj,
            family: 'slideend',
            lane: endPt.lane,
            width: endPt.width,
            zNorm: zEnd,
            depthScale: 0.85,
            alpha: isDimmed ? 0.60 : 1.0,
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

    // Active slide judge-line contact highlight strip (`chu_notes_slidejoint_effect_v10.dds`)
    if (energy > 0.52 && effImg != null) {
      final (curL, curW) = _sampleSlideSpanAt(note, currentTimeMs);
      final auraStrength = ((energy - 0.52) / 0.48).clamp(0.0, 1.0);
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
        argb: _argbWithAlpha(0x00FFF68A, 0.65 * auraStrength),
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

  void _addPerspectiveNoteQuadToBatch(
    _TexturedQuadBatch batch,
    HighwayProjection proj, {
    required Rect srcRect,
    required double lane,
    required double width,
    required double zNorm,
    double depthScale = 1.0,
    int argb = 0xFFFFFFFF,
  }) {
    final worldZ = HighwayProjection.normToWorldZ(zNorm);
    final totalDeltaZ = 0.56 * depthScale;
    final zBackWorld =
        math.min(HighwayProjection.zFar, worldZ + totalDeltaZ * 0.433);
    final zFrontWorld =
        math.max(HighwayProjection.zBot, worldZ - totalDeltaZ * 0.567);

    final zBack = zBackWorld / HighwayProjection.zFar;
    final zFront = zFrontWorld / HighwayProjection.zFar;

    final tl = proj.projectGround(lane, zBack);
    final tr = proj.projectGround(lane + width, zBack);
    final br = proj.projectGround(lane + width, zFront);
    final bl = proj.projectGround(lane, zFront);

    final minHalfH = math.max(5.5, 16.5 * proj.scaleAtZ(zNorm)) * depthScale;
    final curSpan = (bl.y - tl.y).abs();
    double topY = tl.y;
    double botY = bl.y;
    if (curSpan < minHalfH * 2.0) {
      final midY = proj.screenYAtZ(zNorm);
      topY = midY - minHalfH * 0.86;
      botY = midY + minHalfH * 1.14;
    }

    batch.addQuad(
      tl.x,
      topY,
      tr.x,
      topY,
      br.x,
      botY,
      bl.x,
      botY,
      srcRect.left,
      srcRect.top,
      srcRect.right,
      srcRect.bottom,
      argb,
    );
  }

  /// Renders all visible Layer 2 ground note capsules & overlays by grouping
  /// same-texture quads into reusable `HighwayRenderScratch` vertex pools and
  /// submitting ONE `canvas.drawVertices` per `ui.Image` instead of 80–150
  /// discrete `ui.Vertices.raw` calls (OPT-5 / AND-5a).
  void _paintBatchedGroundNoteCapsules(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    List<ChartNote> groundNotes,
    Set<int> activeIds,
    NoteTextureAtlas atlas,
  ) {
    if (groundNotes.isEmpty) return;

    final ahtapPool = scratch._ahtapNoteBatchPool..reset();
    final capsulePool = scratch._groundNoteBatchPool..reset();
    final additivePool = scratch._additiveNoteOverlayBatchPool..reset();
    final fallbackCapsules = scratch._fallbackGroundCapsules..clear();
    final fallbackAccents = scratch._fallbackNoteAccents..clear();
    final sparkles = scratch.exTapSparkles;
    int sparkleCount = 0;

    final shimmerImg = atlas.exTapShimmer;
    final flickArrowImg = atlas.flickArrow;
    final biri04Img = atlas.damageBiri04;
    final biriEfImg = atlas.damageBiriEf01;

    final double timeSec = _timeSec;
    final double exPulseAlpha = 0.40 + 0.35 * math.sin(timeSec * 9.0);
    final int exPulseArgb =
        (((exPulseAlpha * 255).round().clamp(0, 255)) << 24) | 0x00FFF080;
    final double flickOsc = 0.18 * math.sin(timeSec * 2.0 * math.pi * 4.5);
    final double flickAspect = AuthenticStageSpriteSpecs.flickArrowCrop.width /
        AuthenticStageSpriteSpecs.flickArrowCrop.height;
    final int dmgStep = (timeSec * 30.0).floor() % 8;
    final double dmgUOff = (timeSec * 2.4) % 1.0;

    for (int i = groundNotes.length - 1; i >= 0; i--) {
      final note = groundNotes[i];
      final isActive = activeIds.contains(note.id);
      double z = _pointZ(
        proj,
        timeline,
        note.timeMs,
        hiSpeedGroup: note.hiSpeedGroup,
        scrollSpeed: note.scrollSpeed,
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
        final tailGroup = note.slidePoints.isNotEmpty
            ? note.slidePoints.last.hiSpeedGroup
            : note.hiSpeedGroup;
        final tailSpeed = note.slidePoints.isNotEmpty
            ? note.slidePoints.last.scrollSpeed
            : note.scrollSpeed;
        final zTail = _pointZ(
          proj,
          timeline,
          note.effectiveEndMs,
          hiSpeedGroup: tailGroup,
          scrollSpeed: tailSpeed,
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

      if (!proj.isZVisible(z)) continue;

      final family = NoteTextureAtlas.groundFamilyFor(note);
      final sample = atlas.resolveNoteTexture(family, drawWidth.round()) ??
          atlas.resolveNoteTexture('tap', drawWidth.round());

      final double capsuleAlpha = note.type == NoteType.airHold
          ? (isActive ? 0.42 : (note.omitHeadJudge ? 0.46 : 0.62))
          : 1.0;
      final double depthScale = (family == 'extap') ? 1.12 : 1.0;

      // 1. Primary capsule batched by `sample.image` (translucent AirHold bases
      //    go into `ahtapPool` so they flush underneath Tap/ExTap/Hold/Slide).
      if (sample != null) {
        final int capsuleArgb = note.type == NoteType.airHold
            ? _argbWithAlpha(0x00FFFFFF, capsuleAlpha)
            : 0xFFFFFFFF;
        final batch = note.type == NoteType.airHold
            ? ahtapPool.acquire(sample.image)
            : capsulePool.acquire(sample.image);
        _addPerspectiveNoteQuadToBatch(
          batch,
          proj,
          srcRect: sample.srcRect,
          lane: drawLane,
          width: drawWidth,
          zNorm: z,
          depthScale: depthScale,
          argb: capsuleArgb,
        );
      } else {
        fallbackCapsules.add(
          _FallbackGroundCapsuleRecord(
            family: family,
            lane: drawLane,
            width: drawWidth,
            zNorm: z,
            depthScale: depthScale,
            alpha: capsuleAlpha,
          ),
        );
      }

      // 2. ExTap golden shimmer sweep + rising sparkle dots
      if (family == 'extap') {
        if (shimmerImg != null) {
          final phase = (timeSec * 1.8 + note.timeMs * 0.001) % 1.0;
          final sweepW = math.max(0.75, drawWidth * 0.42);
          final sweepStart = drawLane + (drawWidth - sweepW) * phase;
          _addPerspectiveNoteQuadToBatch(
            additivePool.acquire(shimmerImg),
            proj,
            srcRect: Rect.fromLTWH(
              0.0,
              0.0,
              shimmerImg.width.toDouble(),
              shimmerImg.height.toDouble(),
            ),
            lane: sweepStart,
            width: sweepW,
            zNorm: z,
            depthScale: 1.24,
            argb: exPulseArgb,
          );
        }
        final pL = proj.projectGround(drawLane, z);
        final pR = proj.projectGround(drawLane + drawWidth, z);
        final dotR = math.max(1.8, 3.2 * pL.scale);
        for (int k = 0; k < 3; k++) {
          if (sparkleCount >= HighwayRenderScratch.maxExTapSparkles) break;
          final sp = (timeSec * 2.2 + k * 0.33 + drawLane * 0.13) % 1.0;
          final base = sparkleCount * 3;
          sparkles[base] = pL.x + (pR.x - pL.x) * sp;
          sparkles[base + 1] =
              pL.y - math.sin(sp * math.pi) * (18.0 * pL.scale);
          sparkles[base + 2] = dotR;
          sparkleCount++;
        }
      }

      // 3. Flick directional cyan-white chevron
      if (family == 'flick') {
        if (flickArrowImg != null) {
          final cx = drawLane + drawWidth * 0.5 + flickOsc;
          final worldZ = HighwayProjection.normToWorldZ(z);
          final pCenter = proj.projectWorld3D(
            HighwayProjection.laneToWorldX(cx),
            0.07,
            worldZ,
          );
          final h = math.max(14.0, 42.0 * pCenter.scale);
          final w = h * flickAspect;
          final halfW = w * 0.5;
          final halfH = h * 0.5;
          const src = AuthenticStageSpriteSpecs.flickArrowCrop;
          additivePool.acquire(flickArrowImg).addQuad(
                pCenter.x - halfW,
                pCenter.y - halfH,
                pCenter.x + halfW,
                pCenter.y - halfH,
                pCenter.x + halfW,
                pCenter.y + halfH,
                pCenter.x - halfW,
                pCenter.y + halfH,
                src.left,
                src.top,
                src.right,
                src.bottom,
                0xE8E0FFFF,
              );
        } else {
          fallbackAccents.add(
            _FallbackAccentRecord(
              isFlick: true,
              lane: drawLane,
              width: drawWidth,
              zNorm: z,
            ),
          );
        }
      }

      // 4. Damage / Mine crackling electric arcs
      if (family == 'dmg') {
        if (biri04Img != null) {
          final cropW = biri04Img.width * 0.35;
          final leftPx = dmgUOff * (biri04Img.width - cropW);
          _addPerspectiveNoteQuadToBatch(
            additivePool.acquire(biri04Img),
            proj,
            srcRect: Rect.fromLTWH(
              leftPx,
              0.0,
              cropW,
              biri04Img.height.toDouble(),
            ),
            lane: drawLane,
            width: drawWidth,
            zNorm: z,
            depthScale: 1.25,
            argb: 0xD85CDBFF,
          );
        }
        if (biriEfImg != null) {
          final cellW = biriEfImg.width / 8.0;
          _addPerspectiveNoteQuadToBatch(
            additivePool.acquire(biriEfImg),
            proj,
            srcRect: Rect.fromLTWH(
              dmgStep * cellW,
              0.0,
              cellW,
              biriEfImg.height.toDouble(),
            ),
            lane: drawLane,
            width: drawWidth,
            zNorm: z,
            depthScale: 1.35,
            argb: 0xCC90E0FF,
          );
        }
        if (biri04Img == null && biriEfImg == null) {
          fallbackAccents.add(
            _FallbackAccentRecord(
              isFlick: false,
              lane: drawLane,
              width: drawWidth,
              zNorm: z,
            ),
          );
        }
      }
    }

    // Flush Layer 2 batches:
    // (a) Translucent AirHold bases underneath regular capsules
    ahtapPool.flushAll(canvas, scratch, blendMode: BlendMode.srcOver);
    // (b) Primary ground note capsules (1 drawVertices per unique ui.Image!)
    capsulePool.flushAll(canvas, scratch, blendMode: BlendMode.srcOver);
    // (c) Partial-atlas vector fallback capsules (if any SVO missing)
    for (int i = 0; i < fallbackCapsules.length; i++) {
      final fb = fallbackCapsules[i];
      _paintFallbackGroundNoteCapsule(
        canvas,
        proj,
        family: fb.family,
        lane: fb.lane,
        width: fb.width,
        zNorm: fb.zNorm,
        depthScale: fb.depthScale,
        alpha: fb.alpha,
      );
    }
    // (d) Additive note overlays (ExTap shimmer, Flick arrows, Damage arcs)
    additivePool.flushAll(canvas, scratch, blendMode: BlendMode.plus);
    // (e) ExTap rising gold sparkles (single fillPaint setup)
    if (sparkleCount > 0) {
      scratch.fillPaint
        ..shader = null
        ..blendMode = BlendMode.plus
        ..color = const Color(0xD9FFF59D);
      for (int s = 0; s < sparkleCount; s++) {
        final base = s * 3;
        canvas.drawCircle(
          Offset(sparkles[base], sparkles[base + 1]),
          sparkles[base + 2],
          scratch.fillPaint,
        );
      }
      scratch.fillPaint.blendMode = BlendMode.srcOver;
    }
    // (f) Partial-atlas vector accents (only when Flick/Damage AFB is absent)
    for (int i = 0; i < fallbackAccents.length; i++) {
      final acc = fallbackAccents[i];
      if (acc.isFlick) {
        final cx = acc.lane + acc.width * 0.5 + flickOsc;
        final worldZ = HighwayProjection.normToWorldZ(acc.zNorm);
        final pCenter = proj.projectWorld3D(
          HighwayProjection.laneToWorldX(cx),
          0.07,
          worldZ,
        );
        final halfW = math.max(6.0, 14.0 * pCenter.scale);
        final halfH = math.max(4.0, 9.0 * pCenter.scale);
        final chev = scratch.scratchPath
          ..reset()
          ..moveTo(pCenter.x - halfW, pCenter.y + halfH * 0.35)
          ..lineTo(pCenter.x, pCenter.y - halfH)
          ..lineTo(pCenter.x + halfW, pCenter.y + halfH * 0.35);
        scratch.strokePaint
          ..blendMode = BlendMode.srcOver
          ..color = const Color(0xF0E8FFFF)
          ..strokeWidth = math.max(1.8, 2.8 * pCenter.scale);
        canvas.drawPath(chev, scratch.strokePaint);
      } else {
        final pL = proj.projectGround(acc.lane + 0.1, acc.zNorm);
        final pR = proj.projectGround(acc.lane + acc.width - 0.1, acc.zNorm);
        final amp = math.max(2.5, 5.0 * pL.scale);
        final zig = scratch.scratchPath..reset();
        const segs = 4;
        for (int s = 0; s <= segs; s++) {
          final t = s / segs;
          final x = pL.x + (pR.x - pL.x) * t;
          final y = pL.y + ((s & 1) == 0 ? -amp : amp);
          if (s == 0) {
            zig.moveTo(x, y);
          } else {
            zig.lineTo(x, y);
          }
        }
        scratch.strokePaint
          ..blendMode = BlendMode.srcOver
          ..color = const Color(0xE07CE8FF)
          ..strokeWidth = math.max(1.2, 1.8 * pL.scale);
        canvas.drawPath(zig, scratch.strokePaint);
      }
    }
  }

  /// Renders a crisp 3D perspective metallic ground note capsule using
  /// `Canvas.drawPath` + `LinearGradient` + specular highlight + rim stroke
  /// when the corresponding `.svo` texture is missing.
  ///
  /// Uses path fills & strokes only (never `drawVertices` with null shader), so
  /// visuals are 100% vivid and identical across Skia and iOS Impeller Metal.
  void _paintFallbackGroundNoteCapsule(
    Canvas canvas,
    HighwayProjection proj, {
    required String family,
    required double lane,
    required double width,
    required double zNorm,
    double depthScale = 1.0,
    double alpha = 1.0,
  }) {
    final a = alpha.clamp(0.0, 1.0);
    if (a <= 0.01) return;

    final worldZ = HighwayProjection.normToWorldZ(zNorm);
    final totalDeltaZ = 0.56 * depthScale;
    final zBackWorld =
        math.min(HighwayProjection.zFar, worldZ + totalDeltaZ * 0.433);
    final zFrontWorld =
        math.max(HighwayProjection.zBot, worldZ - totalDeltaZ * 0.567);

    final zBack = zBackWorld / HighwayProjection.zFar;
    final zFront = zFrontWorld / HighwayProjection.zFar;

    final tl = proj.projectGround(lane, zBack);
    final tr = proj.projectGround(lane + width, zBack);
    final br = proj.projectGround(lane + width, zFront);
    final bl = proj.projectGround(lane, zFront);

    final minHalfH = math.max(5.5, 16.5 * proj.scaleAtZ(zNorm)) * depthScale;
    final curSpan = (bl.y - tl.y).abs();
    double topY = tl.y;
    double botY = bl.y;
    if (curSpan < minHalfH * 2.0) {
      final midY = proj.screenYAtZ(zNorm);
      topY = midY - minHalfH * 0.86;
      botY = midY + minHalfH * 1.14;
    }

    final (Color topC, Color midC, Color botC, Color coreC, Color borderC) =
        switch (family) {
      'extap' => (
          const Color(0xFFFFF8B0),
          const Color(0xFFFFD600),
          const Color(0xFFFF8F00),
          const Color(0xFFFFFFFF),
          const Color(0xFFFFFDE7),
        ),
      'flick' => (
          const Color(0xFF9CF6FF),
          const Color(0xFF00B8FF),
          const Color(0xFF0056B8),
          const Color(0xFFE8FFFF),
          const Color(0xFFD0FAFF),
        ),
      'hold' || 'holdend' => (
          const Color(0xFFFFEA8A),
          const Color(0xFFFFB300),
          const Color(0xFFC66900),
          const Color(0xFFFFFDE7),
          const Color(0xFFFFF3B0),
        ),
      'slide' || 'slideend' => (
          const Color(0xFF8CEEFF),
          const Color(0xFF00A8FF),
          const Color(0xFF004C99),
          const Color(0xFFE0F7FF),
          const Color(0xFFB8F0FF),
        ),
      'dmg' => (
          const Color(0xFF8E2464),
          const Color(0xFF4A0E38),
          const Color(0xFF21061D),
          const Color(0xFFE040FB),
          const Color(0xFFFF4081),
        ),
      'ahtap' => (
          const Color(0xFFB8FF88),
          const Color(0xFF39E64D),
          const Color(0xFF197A28),
          const Color(0xFFE8FFD8),
          const Color(0xFFC8FFA0),
        ),
      _ => (
          // Authentic CHUNITHM crimson-red Tap capsule
          const Color(0xFFFF6B82),
          const Color(0xFFFF1744),
          const Color(0xFFB5002A),
          const Color(0xFFFFF0F4),
          const Color(0xFFFFE4EA),
        ),
    };

    // 1. Primary 3D perspective metallic body
    final bodyPath = scratch.scratchPath
      ..reset()
      ..moveTo(tl.x, topY)
      ..lineTo(tr.x, topY)
      ..lineTo(br.x, botY)
      ..lineTo(bl.x, botY)
      ..close();

    final boundsLeft = math.min(tl.x, bl.x);
    final boundsRight = math.max(tr.x, br.x);
    final bounds = Rect.fromLTRB(boundsLeft, topY, boundsRight, botY);
    scratch.fillPaint
      ..blendMode = BlendMode.srcOver
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const <double>[0.0, 0.45, 1.0],
        colors: <Color>[
          topC.withValues(alpha: a),
          midC.withValues(alpha: a),
          botC.withValues(alpha: a),
        ],
      ).createShader(bounds);
    canvas.drawPath(bodyPath, scratch.fillPaint);

    // 2. Specular metallic white core band across the strike line (`y = 0.28..0.56`)
    final coreTopY = topY + (botY - topY) * 0.28;
    final coreBotY = topY + (botY - topY) * 0.56;
    final tTop = 0.28;
    final tBot = 0.56;
    final cTLX = tl.x + (bl.x - tl.x) * tTop;
    final cTRX = tr.x + (br.x - tr.x) * tTop;
    final cBLX = tl.x + (bl.x - tl.x) * tBot;
    final cBRX = tr.x + (br.x - tr.x) * tBot;
    final insetTop = (cTRX - cTLX) * 0.05;
    final insetBot = (cBRX - cBLX) * 0.05;
    final corePath = scratch.scratchPath
      ..reset()
      ..moveTo(cTLX + insetTop, coreTopY)
      ..lineTo(cTRX - insetTop, coreTopY)
      ..lineTo(cBRX - insetBot, coreBotY)
      ..lineTo(cBLX + insetBot, coreBotY)
      ..close();
    scratch.fillPaint
      ..shader = null
      ..color = coreC.withValues(alpha: 0.78 * a);
    canvas.drawPath(corePath, scratch.fillPaint);

    // 3. Crisp metallic outer rim stroke
    final rimPath = scratch.scratchPath
      ..reset()
      ..moveTo(tl.x, topY)
      ..lineTo(tr.x, topY)
      ..lineTo(br.x, botY)
      ..lineTo(bl.x, botY)
      ..close();
    scratch.strokePaint
      ..blendMode = BlendMode.srcOver
      ..color = borderC.withValues(alpha: 0.92 * a)
      ..strokeWidth = math.max(1.3, 2.2 * proj.scaleAtZ(zNorm));
    canvas.drawPath(rimPath, scratch.strokePaint);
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
    double densityScale = 1.0,
  }) {
    final sdwImg = atlas.airHoldShadow;
    if (sdwImg == null) return;
    final minClipZ = isActive ? 0.0 : proj.safeNearClip;
    final shadowArgb = _argbWithAlpha(0x00FFFFFF, 0.24 * densityScale);

    void drawShadowSeg(
      double z0,
      double l0,
      double w0,
      double z1,
      double l1,
      double w1,
    ) {
      final effZ0 = (isActive && z0 < 0.0 && z1 >= 0.0) ? 0.0 : z0;
      final seg = proj.clipSegment(
        z0: effZ0,
        lane0: l0,
        width0: w0,
        z1: z1,
        lane1: l1,
        width1: w1,
        minZ: minClipZ,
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
        argb: shadowArgb,
        blendMode: BlendMode.srcOver,
      );
    }

    final pts = note.slidePoints;
    if (pts.length < 2) {
      _forEachMonotoneSpan(
        proj,
        timeline,
        t0: note.timeMs,
        l0: note.lane.toDouble(),
        w0: note.width.toDouble(),
        g0: note.hiSpeedGroup,
        s0: note.scrollSpeed,
        t1: note.effectiveEndMs,
        l1: note.lane.toDouble(),
        w1: note.width.toDouble(),
        g1: note.hiSpeedGroup,
        s1: note.scrollSpeed,
        emit: (_, zA, lA, wA, _, zB, lB, wB) =>
            drawShadowSeg(zA, lA, wA, zB, lB, wB),
      );
    } else {
      for (int s = 0; s < pts.length - 1; s++) {
        final p0 = pts[s];
        final p1 = pts[s + 1];
        final isCurve = p0.isCurve || p1.isCurve;
        final subSteps = isCurve ? 6 : 1;
        final pPrev = s > 0 ? pts[s - 1] : p0;
        final pNext = s + 2 < pts.length ? pts[s + 2] : p1;
        _forEachMonotoneSpan(
          proj,
          timeline,
          t0: p0.timeMs,
          l0: p0.lane,
          w0: p0.width,
          g0: p0.hiSpeedGroup,
          s0: p0.scrollSpeed,
          t1: p1.timeMs,
          l1: p1.lane,
          w1: p1.width,
          g1: p1.hiSpeedGroup,
          s1: p1.scrollSpeed,
          isCurve: isCurve,
          curveSubSteps: subSteps,
          prevLane: pPrev.lane,
          nextLane: pNext.lane,
          emit: (_, zA, lA, wA, _, zB, lB, wB) =>
              drawShadowSeg(zA, lA, wA, zB, lB, wB),
        );
      }
    }
  }

  void _paintTexturedAirHoldRibbon(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas, {
    required bool isActive,
    double densityScale = 1.0,
  }) {
    final isDimmed = !isActive && currentTimeMs > note.timeMs + 165.0;
    final minClipZ = isActive ? 0.0 : proj.safeNearClip;
    final ribbonImg = atlas.airHoldSlideJoint;
    final lineImg = atlas.airHoldLine;
    final roofImg = atlas.airHoldRoof;

    // Glass-translucent AirHold / AirSlide alphas (`BlendMode.srcOver`) so
    // stacked ribbons never occlude red Tap / gold ExTap / yellow Hold / cyan
    // Slide ground notes underneath, paired with crisp high-contrast edges &
    // slim center skeleton (`~0.72` alpha) for clear aerial readability.
    final double baseBodyAlpha = isActive ? 0.40 : (isDimmed ? 0.17 : 0.33);
    final double baseCurtainTopAlpha = isActive ? 0.25 : (isDimmed ? 0.10 : 0.19);
    final double baseCurtainBotAlpha = isActive ? 0.04 : (isDimmed ? 0.02 : 0.03);
    final double baseLineAlpha = isActive ? 0.76 : (isDimmed ? 0.28 : 0.70);
    final double baseEdgeAlpha = isActive ? 0.78 : (isDimmed ? 0.30 : 0.72);
    final int bodyRgb = isDimmed ? 0x0090A4B0 : 0x00FFFFFF;
    final int lineRgb = isDimmed ? 0x0088B098 : 0x00FFFFFF;
    final Color edgeColor = isDimmed
        ? const Color(0xFF8AA898)
        : (isActive ? const Color(0xFFD8FF9E) : const Color(0xFF88FF66));
    final double edgeDensity = math.max(0.78, densityScale);
    final double lineDensity = math.max(0.76, densityScale);

    bool renderedAny = false;
    double bestLeadZ = double.infinity;
    double bestLeadLane = note.lane.toDouble();
    double bestLeadWidth = note.width.toDouble();
    double maxVisibleZ = -double.infinity;

    void drawAirSegment(
      double time0,
      double z0,
      double l0,
      double w0,
      double time1,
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

      final dzRaw = z1 - z0;
      double segTime0 = time0;
      double segTime1 = time1;
      if (dzRaw.abs() > 1e-7) {
        final tClip0 = ((seg.z0 - z0) / dzRaw).clamp(0.0, 1.0);
        final tClip1 = ((seg.z1 - z0) / dzRaw).clamp(0.0, 1.0);
        segTime0 = time0 + (time1 - time0) * tClip0;
        segTime1 = time0 + (time1 - time0) * tClip1;
      }

      renderedAny = true;
      final segLeadZ = seg.z0 <= seg.z1 ? seg.z0 : seg.z1;
      final segFarZ = seg.z0 <= seg.z1 ? seg.z1 : seg.z0;
      if (segLeadZ < bestLeadZ) {
        bestLeadZ = segLeadZ;
        bestLeadLane = seg.z0 <= seg.z1 ? seg.lane0 : seg.lane1;
        bestLeadWidth = seg.z0 <= seg.z1 ? seg.width0 : seg.width1;
      }
      if (segFarZ > maxVisibleZ) {
        maxVisibleZ = segFarZ;
      }

      final steps = math.max(2, proj.perspectiveSubdivisions(seg.z0, seg.z1));
      final rev = seg.z1 < seg.z0;
      for (int s = 0; s < steps; s++) {
        final f0 = s / steps;
        final f1 = (s + 1) / steps;
        final za = seg.z0 + (seg.z1 - seg.z0) * f0;
        final zb = seg.z0 + (seg.z1 - seg.z0) * f1;
        final ta = segTime0 + (segTime1 - segTime0) * f0;
        final tb = segTime0 + (segTime1 - segTime0) * f1;
        final la = seg.lane0 + (seg.lane1 - seg.lane0) * f0;
        final lb = seg.lane0 + (seg.lane1 - seg.lane0) * f1;
        final wa = seg.width0 + (seg.width1 - seg.width0) * f0;
        final wb = seg.width0 + (seg.width1 - seg.width0) * f1;

        final nearZ = rev ? zb : za;
        final farZ = rev ? za : zb;
        final nearTime = rev ? tb : ta;
        final farTime = rev ? ta : tb;
        final nearL = rev ? lb : la;
        final farL = rev ? la : lb;
        final nearW = rev ? wb : wa;
        final farW = rev ? wa : wb;

        final midZ = (nearZ + farZ) * 0.5;
        final farFade = _airFarZAttenuation(midZ);
        final segDensity = densityScale * farFade;

        final centerNear = nearL + nearW * 0.5;
        final centerFar = farL + farW * 0.5;

        // 1. Lightweight vertical guide light-curtain (`0.18–0.28` alpha range)
        final airCenterA = proj.projectAir(centerNear, nearZ, heightUnits: 1.0);
        final airCenterB = proj.projectAir(centerFar, farZ, heightUnits: 1.0);
        final grCenterA = proj.projectGround(centerNear, nearZ);
        final grCenterB = proj.projectGround(centerFar, farZ);

        if (ribbonImg != null) {
          final imgH = ribbonImg.height.toDouble();
          final wA = computeNoteAnchoredRibbonV(
            sampleTimeMs: nearTime,
            noteStartMs: note.timeMs,
            noteEndMs: note.effectiveEndMs,
            texHeight: imgH,
            vHeadRatio: 0.84,
            vTailRatio: 0.20,
          );
          final wB = computeNoteAnchoredRibbonV(
            sampleTimeMs: farTime,
            noteStartMs: note.timeMs,
            noteEndMs: note.effectiveEndMs,
            texHeight: imgH,
            vHeadRatio: 0.84,
            vTailRatio: 0.20,
          );
          _drawTexturedQuad(
            canvas,
            ribbonImg,
            Rect.fromLTRB(0.5, wB, ribbonImg.width - 0.5, wA),
            airCenterB.x,
            airCenterB.y,
            airCenterA.x,
            airCenterA.y,
            grCenterA.x,
            grCenterA.y,
            grCenterB.x,
            grCenterB.y,
            argb: _argbWithAlpha(bodyRgb, baseCurtainTopAlpha * segDensity),
            bottomArgb:
                _argbWithAlpha(0x00FFFFFF, baseCurtainBotAlpha * segDensity),
            blendMode: BlendMode.srcOver,
            repeatY: false,
          );
        } else {
          final curtainPath = scratch.scratchPath
            ..reset()
            ..moveTo(airCenterB.x, airCenterB.y)
            ..lineTo(airCenterA.x, airCenterA.y)
            ..lineTo(grCenterA.x, grCenterA.y)
            ..lineTo(grCenterB.x, grCenterB.y)
            ..close();
          final curtainColor =
              isDimmed ? const Color(0xFF709080) : ChuniColors.noteAirUp;
          scratch.fillPaint
            ..shader = null
            ..blendMode = BlendMode.srcOver
            ..color = curtainColor.withValues(
              alpha: baseCurtainTopAlpha * 0.72 * segDensity,
            );
          canvas.drawPath(curtainPath, scratch.fillPaint);
        }

        // 2. Elevated horizontal Air-Hold / Air-Slide glass body ribbon (`0.32–0.42` alpha)
        final insetNear = math.min(0.16, nearW * 0.12);
        final insetFar = math.min(0.16, farW * 0.12);
        final aL = proj.projectAir(nearL + insetNear, nearZ, heightUnits: 1.0);
        final aR = proj.projectAir(
          nearL + nearW - insetNear,
          nearZ,
          heightUnits: 1.0,
        );
        final bL = proj.projectAir(farL + insetFar, farZ, heightUnits: 1.0);
        final bR = proj.projectAir(
          farL + farW - insetFar,
          farZ,
          heightUnits: 1.0,
        );
        if (ribbonImg != null) {
          final imgH = ribbonImg.height.toDouble();
          final wA = computeNoteAnchoredRibbonV(
            sampleTimeMs: nearTime,
            noteStartMs: note.timeMs,
            noteEndMs: note.effectiveEndMs,
            texHeight: imgH,
            vHeadRatio: 0.84,
            vTailRatio: 0.20,
          );
          final wB = computeNoteAnchoredRibbonV(
            sampleTimeMs: farTime,
            noteStartMs: note.timeMs,
            noteEndMs: note.effectiveEndMs,
            texHeight: imgH,
            vHeadRatio: 0.84,
            vTailRatio: 0.20,
          );
          _drawTexturedQuad(
            canvas,
            ribbonImg,
            Rect.fromLTRB(0.5, wB, ribbonImg.width - 0.5, wA),
            bL.x,
            bL.y,
            bR.x,
            bR.y,
            aR.x,
            aR.y,
            aL.x,
            aL.y,
            argb: _argbWithAlpha(bodyRgb, baseBodyAlpha * segDensity),
            blendMode: BlendMode.srcOver,
            repeatY: false,
          );
        } else {
          // Vector fallback so AirHold ribbon never disappears if DDS is absent.
          scratch.fillPaint
            ..shader = null
            ..blendMode = BlendMode.srcOver
            ..color = (isDimmed
                    ? const Color(0xFF709080)
                    : ChuniColors.noteAirUp)
                .withValues(alpha: baseBodyAlpha * segDensity);
          final path = scratch.scratchPath
            ..reset()
            ..moveTo(bL.x, bL.y)
            ..lineTo(bR.x, bR.y)
            ..lineTo(aR.x, aR.y)
            ..lineTo(aL.x, aL.y)
            ..close();
          canvas.drawPath(path, scratch.fillPaint);
        }

        // 3. Crisp high-contrast glass-rail edge strokes (`~0.72` alpha)
        scratch.strokePaint
          ..blendMode = BlendMode.srcOver
          ..color = edgeColor.withValues(
            alpha: (baseEdgeAlpha * edgeDensity * farFade).clamp(0.0, 1.0),
          )
          ..strokeWidth = math.max(1.1, 1.8 * aL.scale);
        canvas.drawLine(bL.offset, aL.offset, scratch.strokePaint);
        canvas.drawLine(bR.offset, aR.offset, scratch.strokePaint);

        // 4. Slim center neon-lime skeleton (`ntt_ahline.dds`, `BlendMode.srcOver`)
        if (lineImg != null) {
          final halfLNear = math.min(0.24, nearW * 0.15);
          final halfLFar = math.min(0.24, farW * 0.15);
          final laL = proj.projectAir(
            centerNear - halfLNear,
            nearZ,
            heightUnits: 1.02,
          );
          final laR = proj.projectAir(
            centerNear + halfLNear,
            nearZ,
            heightUnits: 1.02,
          );
          final lbL = proj.projectAir(
            centerFar - halfLFar,
            farZ,
            heightUnits: 1.02,
          );
          final lbR = proj.projectAir(
            centerFar + halfLFar,
            farZ,
            heightUnits: 1.02,
          );
          final lineMidV = lineImg.height * 0.5;
          _drawTexturedQuad(
            canvas,
            lineImg,
            Rect.fromLTRB(
              AuthenticStageSpriteSpecs.airHoldLineCrop.left,
              lineMidV,
              AuthenticStageSpriteSpecs.airHoldLineCrop.right,
              lineMidV,
            ),
            lbL.x,
            lbL.y,
            lbR.x,
            lbR.y,
            laR.x,
            laR.y,
            laL.x,
            laL.y,
            argb: _argbWithAlpha(
              lineRgb,
              baseLineAlpha * lineDensity * farFade,
            ),
            blendMode: BlendMode.srcOver,
            repeatY: false,
          );
        } else {
          scratch.strokePaint
            ..blendMode = BlendMode.srcOver
            ..color = edgeColor.withValues(
              alpha: (baseLineAlpha * lineDensity * farFade).clamp(0.0, 1.0),
            )
            ..strokeWidth = math.max(1.4, 2.2 * airCenterA.scale);
          canvas.drawLine(airCenterB.offset, airCenterA.offset, scratch.strokePaint);
        }
      }
    }

    final pts = note.slidePoints;
    if (pts.length < 2) {
      _forEachMonotoneSpan(
        proj,
        timeline,
        t0: note.timeMs,
        l0: note.lane.toDouble(),
        w0: note.width.toDouble(),
        g0: note.hiSpeedGroup,
        s0: note.scrollSpeed,
        t1: note.effectiveEndMs,
        l1: note.lane.toDouble(),
        w1: note.width.toDouble(),
        g1: note.hiSpeedGroup,
        s1: note.scrollSpeed,
        emit: drawAirSegment,
      );
    } else {
      for (int s = 0; s < pts.length - 1; s++) {
        final p0 = pts[s];
        final p1 = pts[s + 1];
        final isCurve = p0.isCurve || p1.isCurve;
        final dtSeg = (p1.timeMs - p0.timeMs).abs();
        final subSteps = isCurve ? (dtSeg < 35.0 ? 2 : 8) : 2;
        final pPrev = s > 0 ? pts[s - 1] : p0;
        final pNext = s + 2 < pts.length ? pts[s + 2] : p1;
        _forEachMonotoneSpan(
          proj,
          timeline,
          t0: p0.timeMs,
          l0: p0.lane,
          w0: p0.width,
          g0: p0.hiSpeedGroup,
          s0: p0.scrollSpeed,
          t1: p1.timeMs,
          l1: p1.lane,
          w1: p1.width,
          g1: p1.hiSpeedGroup,
          s1: p1.scrollSpeed,
          isCurve: isCurve,
          curveSubSteps: subSteps,
          prevLane: pPrev.lane,
          nextLane: pNext.lane,
          emit: drawAirSegment,
        );
      }
    }

    if (!renderedAny) return;

    scratch.lastRenderedRibbonNoteIds.add(note.id);
    if (isActive) scratch.lastActiveRibbonNoteIds.add(note.id);
    if (isDimmed) scratch.lastDimmedRibbonNoteIds.add(note.id);
    scratch.lastRibbonLeadingEdge[note.id] = (
      zNorm: bestLeadZ,
      lane: bestLeadLane,
      width: bestLeadWidth,
    );

    // Top ridge cap (`ntt_ahroof.dds`, or vector ridge cap fallback if DDS absent)
    if (maxVisibleZ > bestLeadZ) {
      final roofAlpha =
          (isActive ? 0.68 : (isDimmed ? 0.28 : 0.60)) * densityScale;
      final aL = proj.projectAir(bestLeadLane, bestLeadZ, heightUnits: 1.05);
      final aR = proj.projectAir(
        bestLeadLane + bestLeadWidth,
        bestLeadZ,
        heightUnits: 1.05,
      );
      final capFarZ = math.min(maxVisibleZ, bestLeadZ + 0.014);
      final bL = proj.projectAir(bestLeadLane, capFarZ, heightUnits: 1.05);
      final bR = proj.projectAir(
        bestLeadLane + bestLeadWidth,
        capFarZ,
        heightUnits: 1.05,
      );
      if (roofImg != null) {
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
          argb: _argbWithAlpha(bodyRgb, roofAlpha),
          blendMode: BlendMode.srcOver,
        );
      } else {
        final roofPath = scratch.scratchPath
          ..reset()
          ..moveTo(bL.x, bL.y)
          ..lineTo(bR.x, bR.y)
          ..lineTo(aR.x, aR.y)
          ..lineTo(aL.x, aL.y)
          ..close();
        scratch.fillPaint
          ..shader = null
          ..blendMode = BlendMode.srcOver
          ..color = edgeColor.withValues(alpha: roofAlpha.clamp(0.0, 1.0));
        canvas.drawPath(roofPath, scratch.fillPaint);
      }
    }
  }

  /// Renders ultra-lightweight translucent `AirCrush` / decorative `ALD` 3D
  /// trajectories (`0.24–0.34` alpha body + crisp thin border lines) so they
  /// add spatial flair without ever obscuring lower ground notes.
  void _paintTexturedAirCrushRibbon(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas, {
    required bool isActive,
    double densityScale = 1.0,
  }) {
    final isDecorative = note.isDecorativeAirCrush;
    final double baseBodyAlpha =
        isDecorative ? 0.24 : (isActive ? 0.33 : 0.30);
    final double baseEdgeAlpha = isDecorative ? 0.56 : 0.68;
    final double baseCenterAlpha = isDecorative ? 0.42 : 0.52;
    final int bodyTintRgb = isDecorative ? 0x00DDA8FF : 0x00FF7AE8;
    final Color edgeColor =
        isDecorative ? const Color(0xFFE6C2FF) : const Color(0xFFFF9CF0);
    final double edgeDensity = math.max(0.75, densityScale);
    final ribbonImg = atlas.airHoldSlideJoint;
    final centerImg = atlas.airLadLine ?? atlas.airHoldLinePink;
    final minClipZ = isActive ? 0.0 : proj.safeNearClip;

    // Point-only AirCrush fallback (zero duration): light translucent floating bar
    if (note.effectiveEndMs <= note.timeMs + 1.0) {
      final z = _pointZ(
        proj,
        timeline,
        note.timeMs,
        hiSpeedGroup: note.hiSpeedGroup,
        scrollSpeed: note.scrollSpeed,
      );
      if (!proj.isZVisible(z)) return;
      final aL = proj.projectAir(note.lane.toDouble(), z, heightUnits: 1.02);
      final aR = proj.projectAir(
        (note.lane + note.width).toDouble(),
        z,
        heightUnits: 1.02,
      );
      scratch.strokePaint
        ..blendMode = BlendMode.srcOver
        ..color = edgeColor.withValues(alpha: baseEdgeAlpha * edgeDensity)
        ..strokeWidth = math.max(2.0, 4.0 * aL.scale);
      canvas.drawLine(aL.offset, aR.offset, scratch.strokePaint);
      return;
    }

    void drawCrushSegment(
      double time0,
      double z0,
      double l0,
      double w0,
      double time1,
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
      final dzRaw = z1 - z0;
      double segTime0 = time0;
      double segTime1 = time1;
      if (dzRaw.abs() > 1e-7) {
        final tClip0 = ((seg.z0 - z0) / dzRaw).clamp(0.0, 1.0);
        final tClip1 = ((seg.z1 - z0) / dzRaw).clamp(0.0, 1.0);
        segTime0 = time0 + (time1 - time0) * tClip0;
        segTime1 = time0 + (time1 - time0) * tClip1;
      }
      final steps = math.max(2, proj.perspectiveSubdivisions(seg.z0, seg.z1));
      final rev = seg.z1 < seg.z0;
      for (int s = 0; s < steps; s++) {
        final f0 = s / steps;
        final f1 = (s + 1) / steps;
        final za = seg.z0 + (seg.z1 - seg.z0) * f0;
        final zb = seg.z0 + (seg.z1 - seg.z0) * f1;
        final ta = segTime0 + (segTime1 - segTime0) * f0;
        final tb = segTime0 + (segTime1 - segTime0) * f1;
        final la = seg.lane0 + (seg.lane1 - seg.lane0) * f0;
        final lb = seg.lane0 + (seg.lane1 - seg.lane0) * f1;
        final wa = seg.width0 + (seg.width1 - seg.width0) * f0;
        final wb = seg.width0 + (seg.width1 - seg.width0) * f1;

        final nearZ = rev ? zb : za;
        final farZ = rev ? za : zb;
        final nearTime = rev ? tb : ta;
        final farTime = rev ? ta : tb;
        final nearL = rev ? lb : la;
        final farL = rev ? la : lb;
        final nearW = rev ? wb : wa;
        final farW = rev ? wa : wb;

        final farFade = _airFarZAttenuation((nearZ + farZ) * 0.5);
        final segDensity = densityScale * farFade;

        final aL = proj.projectAir(nearL + 0.12, nearZ, heightUnits: 1.04);
        final aR =
            proj.projectAir(nearL + nearW - 0.12, nearZ, heightUnits: 1.04);
        final bL = proj.projectAir(farL + 0.12, farZ, heightUnits: 1.04);
        final bR =
            proj.projectAir(farL + farW - 0.12, farZ, heightUnits: 1.04);

        if (ribbonImg != null) {
          final imgH = ribbonImg.height.toDouble();
          final wA = computeNoteAnchoredRibbonV(
            sampleTimeMs: nearTime,
            noteStartMs: note.timeMs,
            noteEndMs: note.effectiveEndMs,
            texHeight: imgH,
            vHeadRatio: 0.84,
            vTailRatio: 0.20,
          );
          final wB = computeNoteAnchoredRibbonV(
            sampleTimeMs: farTime,
            noteStartMs: note.timeMs,
            noteEndMs: note.effectiveEndMs,
            texHeight: imgH,
            vHeadRatio: 0.84,
            vTailRatio: 0.20,
          );
          _drawTexturedQuad(
            canvas,
            ribbonImg,
            Rect.fromLTRB(0.5, wB, ribbonImg.width - 0.5, wA),
            bL.x,
            bL.y,
            bR.x,
            bR.y,
            aR.x,
            aR.y,
            aL.x,
            aL.y,
            argb: _argbWithAlpha(bodyTintRgb, baseBodyAlpha * segDensity),
            blendMode: BlendMode.srcOver,
            repeatY: false,
          );
        } else {
          scratch.fillPaint
            ..shader = null
            ..blendMode = BlendMode.srcOver
            ..color = Color(bodyTintRgb | 0xFF000000)
                .withValues(alpha: baseBodyAlpha * segDensity);
          final path = scratch.scratchPath
            ..reset()
            ..moveTo(bL.x, bL.y)
            ..lineTo(bR.x, bR.y)
            ..lineTo(aR.x, aR.y)
            ..lineTo(aL.x, aL.y)
            ..close();
          canvas.drawPath(path, scratch.fillPaint);
        }

        // Crisp thin edge lines (`BlendMode.srcOver`)
        scratch.strokePaint
          ..blendMode = BlendMode.srcOver
          ..color = edgeColor.withValues(
            alpha: (baseEdgeAlpha * edgeDensity * farFade).clamp(0.0, 1.0),
          )
          ..strokeWidth = math.max(1.0, 1.5 * aL.scale);
        canvas.drawLine(bL.offset, aL.offset, scratch.strokePaint);
        canvas.drawLine(bR.offset, aR.offset, scratch.strokePaint);

        // Slim center trail (`ntt_airlad_line.dds` / `ntt_ahline_pink.dds`)
        if (centerImg != null) {
          final cNear = nearL + nearW * 0.5;
          final cFar = farL + farW * 0.5;
          final hNear = math.min(0.18, nearW * 0.12);
          final hFar = math.min(0.18, farW * 0.12);
          final laL = proj.projectAir(cNear - hNear, nearZ, heightUnits: 1.06);
          final laR = proj.projectAir(cNear + hNear, nearZ, heightUnits: 1.06);
          final lbL = proj.projectAir(cFar - hFar, farZ, heightUnits: 1.06);
          final lbR = proj.projectAir(cFar + hFar, farZ, heightUnits: 1.06);
          final cMidV = centerImg.height * 0.5;
          _drawTexturedQuad(
            canvas,
            centerImg,
            Rect.fromLTRB(0.5, cMidV, centerImg.width - 0.5, cMidV),
            lbL.x,
            lbL.y,
            lbR.x,
            lbR.y,
            laR.x,
            laR.y,
            laL.x,
            laL.y,
            argb: _argbWithAlpha(0x00FFFFFF, baseCenterAlpha * segDensity),
            blendMode: BlendMode.srcOver,
            repeatY: false,
          );
        }
      }
    }

    final pts = note.slidePoints;
    if (pts.length < 2) {
      _forEachMonotoneSpan(
        proj,
        timeline,
        t0: note.timeMs,
        l0: note.lane.toDouble(),
        w0: note.width.toDouble(),
        g0: note.hiSpeedGroup,
        s0: note.scrollSpeed,
        t1: note.effectiveEndMs,
        l1: note.lane.toDouble(),
        w1: note.width.toDouble(),
        g1: note.hiSpeedGroup,
        s1: note.scrollSpeed,
        emit: drawCrushSegment,
      );
    } else {
      for (int s = 0; s < pts.length - 1; s++) {
        final p0 = pts[s];
        final p1 = pts[s + 1];
        _forEachMonotoneSpan(
          proj,
          timeline,
          t0: p0.timeMs,
          l0: p0.lane,
          w0: p0.width,
          g0: p0.hiSpeedGroup,
          s0: p0.scrollSpeed,
          t1: p1.timeMs,
          l1: p1.lane,
          w1: p1.width,
          g1: p1.hiSpeedGroup,
          s1: p1.scrollSpeed,
          emit: drawCrushSegment,
        );
      }
    }

    // Scorable AirCrush floating cross-bars (thin & clear, never opaque blocks)
    if (!isDecorative && note.tickTimesMs.isNotEmpty) {
      final hasSplitPts = pts.length >= 2 &&
          (pts.first.hiSpeedGroup != pts.last.hiSpeedGroup ||
              (pts.first.scrollSpeed - pts.last.scrollSpeed).abs() >= 1e-9);
      final double splitZ0 = hasSplitPts
          ? _pointZ(
              proj,
              timeline,
              pts.first.timeMs,
              hiSpeedGroup: pts.first.hiSpeedGroup,
              scrollSpeed: pts.first.scrollSpeed,
            )
          : 0.0;
      final double splitZ1 = hasSplitPts
          ? _pointZ(
              proj,
              timeline,
              pts.last.timeMs,
              hiSpeedGroup: pts.last.hiSpeedGroup,
              scrollSpeed: pts.last.scrollSpeed,
            )
          : 0.0;
      final double splitSpan =
          hasSplitPts ? math.max(1e-6, pts.last.timeMs - pts.first.timeMs) : 1.0;

      for (int i = 0; i < note.tickTimesMs.length; i++) {
        final tMs = note.tickTimesMs[i];
        final zT = hasSplitPts
            ? splitZ0 +
                (splitZ1 - splitZ0) *
                    ((tMs - pts.first.timeMs) / splitSpan).clamp(0.0, 1.0)
            : _pointZ(
                proj,
                timeline,
                tMs,
                hiSpeedGroup: note.hiSpeedGroup,
                scrollSpeed: note.scrollSpeed,
              );
        if (!proj.isZVisible(zT)) continue;
        final (tLane, tWidth) = _sampleSlideSpanAt(note, tMs);
        final pL = proj.projectAir(tLane + 0.08, zT, heightUnits: 1.07);
        final pR = proj.projectAir(tLane + tWidth - 0.08, zT, heightUnits: 1.07);
        scratch.strokePaint
          ..blendMode = BlendMode.srcOver
          ..color = const Color(0xFFFFB0F8).withValues(
            alpha: (0.62 * edgeDensity * _airFarZAttenuation(zT)).clamp(0.0, 1.0),
          )
          ..strokeWidth = math.max(1.5, 2.5 * pL.scale);
        canvas.drawLine(pL.offset, pR.offset, scratch.strokePaint);
      }
    }
  }

  void _paintTexturedAirActionPrism(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas, {
    double densityScale = 1.0,
  }) {
    final z = _pointZ(
      proj,
      timeline,
      note.timeMs,
      hiSpeedGroup: note.hiSpeedGroup,
      scrollSpeed: note.scrollSpeed,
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
    final xL = HighwayProjection.laneToWorldX(note.lane.toDouble());
    final xR = HighwayProjection.laneToWorldX((note.lane + note.width).toDouble());

    // Lightweight vertical sight pillars (`0.18–0.28` alpha) down to ground plane
    final grL = proj.projectWorld3D(xL, 0.0, worldZ);
    final grR = proj.projectWorld3D(xR, 0.0, worldZ);
    final airL = proj.projectWorld3D(xL, 0.30, worldZ);
    final airR = proj.projectWorld3D(xR, 0.30, worldZ);
    scratch.strokePaint
      ..blendMode = BlendMode.srcOver
      ..color = ChuniColors.noteAirAction
          .withValues(alpha: 0.22 * fadeAlpha * densityScale)
      ..strokeWidth = math.max(1.0, 1.5 * airL.scale);
    canvas.drawLine(airL.offset, grL.offset, scratch.strokePaint);
    canvas.drawLine(airR.offset, grR.offset, scratch.strokePaint);

    // 3D Floating Prism textured with `ntt_ahact_<WW>.svo` (`0.55–0.65` body alpha)
    final topL = proj.projectWorld3D(xL, 0.36, worldZ + 0.06);
    final topR = proj.projectWorld3D(xR, 0.36, worldZ + 0.06);
    final botR = proj.projectWorld3D(xR, 0.24, worldZ - 0.06);
    final botL = proj.projectWorld3D(xL, 0.24, worldZ - 0.06);

    final bodyAlpha = 0.60 * fadeAlpha * densityScale;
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
        argb: _argbWithAlpha(0x00FFFFFF, bodyAlpha),
        blendMode: BlendMode.srcOver,
      );
    } else {
      // Crisp 3D floating hot-pink/magenta prism fallback when `ntt_ahact` SVO is absent
      final prismPath = scratch.scratchPath
        ..reset()
        ..moveTo(topL.x, topL.y)
        ..lineTo(topR.x, topR.y)
        ..lineTo(botR.x, botR.y)
        ..lineTo(botL.x, botL.y)
        ..close();
      final bounds = Rect.fromLTRB(
        math.min(topL.x, botL.x),
        math.min(topL.y, topR.y),
        math.max(topR.x, botR.x),
        math.max(botL.y, botR.y),
      );
      scratch.fillPaint
        ..blendMode = BlendMode.srcOver
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            const Color(0xFFFFB6F8).withValues(alpha: (bodyAlpha * 1.15).clamp(0.0, 1.0)),
            ChuniColors.noteAirAction.withValues(alpha: bodyAlpha.clamp(0.0, 1.0)),
            const Color(0xFFAA1490).withValues(alpha: (bodyAlpha * 0.95).clamp(0.0, 1.0)),
          ],
        ).createShader(bounds);
      canvas.drawPath(prismPath, scratch.fillPaint);
      scratch.fillPaint.shader = null;
    }

    // Controlled hot-pink edge glow (`ntt_ahact_eff.dds`) + crisp specular rim
    final rimImg = atlas.airActionRim;
    if (rimImg != null) {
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
        argb: _argbWithAlpha(0x00FF6AD1, 0.44 * fadeAlpha * densityScale),
        blendMode: BlendMode.plus,
      );
    }
    scratch.strokePaint
      ..blendMode = BlendMode.srcOver
      ..color = const Color(0xFFFFC2F6).withValues(
        alpha: (0.78 * fadeAlpha * math.max(0.82, densityScale)).clamp(0.0, 1.0),
      )
      ..strokeWidth = math.max(1.2, 1.8 * airL.scale);
    canvas.drawLine(topL.offset, topR.offset, scratch.strokePaint);
    canvas.drawLine(botL.offset, botR.offset, scratch.strokePaint);
  }

  /// Renders authentic 3D volumetric Air Up/Down/Slant arrows from
  /// `ntt_airup/airuptilt/airdw/airdwtilt_<WW>.svo` onto a 6-vertex 2-quad
  /// chevron billboard + controlled additive neon bloom (`ntt_airupadd` /
  /// `ntt_airdwadd`), keeping `0.68–0.78` translucent clarity so ground notes
  /// beneath remain legible.
  void _paintTexturedAirArrow3D(
    Canvas canvas,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note,
    NoteTextureAtlas atlas, {
    double densityScale = 1.0,
  }) {
    final z = _pointZ(
      proj,
      timeline,
      note.timeMs,
      hiSpeedGroup: note.hiSpeedGroup,
      scrollSpeed: note.scrollSpeed,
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
    final botA =
        proj.projectWorld3D(xC, math.max(0.02, yBase + apexDeltaY * 0.55), worldZ);
    final botR = proj.projectWorld3D(xR, yBase, worldZ);

    // Lightweight standalone ground anchor & thin vertical guide pillars (`0.20` alpha)
    if (note.parentNoteId == null) {
      final anchorL = proj.projectGround(note.lane.toDouble(), clampedZ);
      final anchorR =
          proj.projectGround((note.lane + note.width).toDouble(), clampedZ);
      final airAccent = isDown ? ChuniColors.noteAirDown : ChuniColors.noteAirUp;
      scratch.strokePaint
        ..blendMode = BlendMode.srcOver
        ..color = airAccent.withValues(alpha: 0.44 * fadeAlpha)
        ..strokeWidth = math.max(1.1, 2.0 * anchorL.scale);
      canvas.drawLine(anchorL.offset, anchorR.offset, scratch.strokePaint);

      scratch.strokePaint
        ..color = airAccent.withValues(alpha: 0.20 * fadeAlpha * densityScale)
        ..strokeWidth = math.max(0.9, 1.4 * botL.scale);
      canvas.drawLine(botL.offset, anchorL.offset, scratch.strokePaint);
      canvas.drawLine(botR.offset, anchorR.offset, scratch.strokePaint);
    }

    // 1. Primary 3D volumetric arrow body (`0.68–0.78` alpha translucent clarity),
    //    or crisp 3D holographic chevron fallback when Air SVOs are absent.
    //    NEVER silently drop AirUp / AirDown notes!
    final bodyAlpha = 0.74 * fadeAlpha * densityScale;
    if (sample != null) {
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
        argb: _argbWithAlpha(0x00FFFFFF, bodyAlpha),
        blendMode: BlendMode.srcOver,
      );

      // 2. Controlled arcade neon bloom (`ntt_airupadd` / `ntt_airdwadd`, `BlendMode.plus`)
      if (sample.additiveImage != null && sample.additiveSrcRect != null) {
        final pulse = 0.76 + 0.24 * math.sin(_timeSec * 10.0 + note.id * 0.5);
        final bloomAlpha =
            (pulse * 0.40 * fadeAlpha * densityScale).clamp(0.0, 1.0);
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
          argb: _argbWithAlpha(bloomTint, bloomAlpha),
          blendMode: BlendMode.plus,
        );
      }
    } else {
      final chevPath = scratch.scratchPath
        ..reset()
        ..moveTo(botL.x, botL.y)
        ..lineTo(topL.x, topL.y)
        ..lineTo(topA.x, topA.y)
        ..lineTo(topR.x, topR.y)
        ..lineTo(botR.x, botR.y)
        ..lineTo(botA.x, botA.y)
        ..close();
      final minX = math.min(math.min(topL.x, botL.x), topA.x);
      final maxX = math.max(math.max(topR.x, botR.x), topA.x);
      final minY = math.min(math.min(topL.y, topR.y), topA.y);
      final maxY = math.max(math.max(botL.y, botR.y), botA.y);
      final bounds = Rect.fromLTRB(minX, minY, maxX, maxY);
      final Color topCol =
          isDown ? const Color(0xFFFF96F6) : const Color(0xFFB4FF80);
      final Color botCol =
          isDown ? const Color(0xFFC81CE8) : const Color(0xFF1EE83A);
      final Color rimCol =
          isDown ? const Color(0xFFFFD8FC) : const Color(0xFFE6FFD4);

      scratch.fillPaint
        ..blendMode = BlendMode.srcOver
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            topCol.withValues(alpha: bodyAlpha.clamp(0.0, 1.0)),
            botCol.withValues(alpha: (bodyAlpha * 0.90).clamp(0.0, 1.0)),
          ],
        ).createShader(bounds);
      canvas.drawPath(chevPath, scratch.fillPaint);
      scratch.fillPaint.shader = null;

      scratch.strokePaint
        ..blendMode = BlendMode.srcOver
        ..color = rimCol.withValues(alpha: (0.92 * fadeAlpha).clamp(0.0, 1.0))
        ..strokeWidth = math.max(1.4, 2.2 * topA.scale);
      canvas.drawPath(chevPath, scratch.strokePaint);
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
    //    Iterate ONLY `scratch.visRibbons` (visible Hold/Slide ribbons) instead
    //    of scanning all `chart.notes`, and reuse static `const ColorFilter`s!
    final activeIds = snapshot.activeNoteIds;
    if (atlas != null && activeIds.isNotEmpty) {
      final ribbons = scratch.visRibbons;
      for (int i = 0; i < ribbons.length; i++) {
        final note = ribbons[i];
        if (!activeIds.contains(note.id)) continue;
        final isSlide =
            note.type == NoteType.slide || note.type == NoteType.slideCurve;
        final (l, w) = isSlide
            ? _sampleSlideSpanAt(note, currentTimeMs)
            : (note.lane.toDouble(), note.width.toDouble());
        final pCenter = proj.projectGround(l + w * 0.5, 0.0);
        final filter = isSlide ? _slideSparkFilter : _holdSparkFilter;

        if (atlas.slideKeepRing != null) {
          final ring = atlas.slideKeepRing!;
          final diam = (136.0 + 8.0 * math.sin(_timeSec * 9.0)) * scaleRef;
          scratch.texturePaint
            ..blendMode = BlendMode.plus
            ..color = const Color(0xB0FFFFFF)
            ..colorFilter = filter;
          canvas.drawImageRect(
            ring,
            Rect.fromLTWH(0, 0, ring.width.toDouble(), ring.height.toDouble()),
            Rect.fromCenter(center: pCenter.offset, width: diam, height: diam),
            scratch.texturePaint,
          );
        }
        if (atlas.slideKeepBall != null) {
          final ball = atlas.slideKeepBall!;
          final sz = 80.0 * scaleRef;
          scratch.texturePaint
            ..blendMode = BlendMode.plus
            ..color = const Color(0xD4FFFFFF)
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
          final frame = (_timeSec * 20.0).floor() % 16;
          final col = frame % 4;
          final row = frame ~/ 4;
          final cw = lt.width / 4.0;
          final ch = lt.height / 4.0;
          final sz = 148.0 * scaleRef;
          scratch.texturePaint
            ..blendMode = BlendMode.plus
            ..color = const Color(0xB8FFFFFF)
            ..colorFilter = filter;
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
    final bool collectTelemetry = scratch.collectPopupTelemetry;
    if (collectTelemetry && scratch.lastPaintedJudgePopups.isNotEmpty) {
      scratch.lastPaintedJudgePopups.clear();
    }
    if (settings.judgeDisplayMode == JudgeDisplayMode.off) return;

    final events = scratch.recentEventsBuffer;
    if (events.isEmpty) return;

    final judgeSheet = atlas?.judgeTextAtlas;
    final airArchSheet = atlas?.judgeAirActionArch;
    final airFLSheet = atlas?.judgeAirActionFL;
    final scaleRef = (size.height / 1080.0).clamp(0.45, 1.35);
    final flMode = settings.effectiveFastLateDisplayMode;

    // Deduplicate overlapping adjacent popups (newest wins) into reusable
    // `scratch.selectedJudgePopups` (zero per-frame List / closure allocation).
    final startIdx = math.max(0, events.length - 24);
    final selected = scratch.selectedJudgePopups..clear();
    for (int i = events.length - 1; i >= startIdx; i--) {
      final ev = events[i];
      if (!settings.judgeDisplayMode.shouldDisplay(ev.kind)) continue;
      final age = currentTimeMs - ev.timeMs;
      if (age < 0.0 || age > _judgePopupLifetimeMs) continue;
      final laneC = ev.lane + ev.width * 0.5;
      bool collides = false;
      for (int s = 0; s < selected.length; s++) {
        final o = selected[s];
        if (o.isAir == ev.isAir &&
            (o.lane + o.width * 0.5 - laneC).abs() < 2.6) {
          collides = true;
          break;
        }
      }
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
        if (collectTelemetry) {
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
        }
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
        if (collectTelemetry) {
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

      if (collectTelemetry) {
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
    // Modulate text/shadow alpha directly via cached alpha-stepped painters
    // (zero `canvas.saveLayer` offscreen RenderPass allocations on Impeller!).
    final painter = scratch.judgePainterFor(kind, alpha: alpha);
    canvas.save();
    canvas.translate(px, py);
    canvas.scale(scale, scale);
    if (showFast || showLate) {
      final flPainter = scratch.deltaPainterFor(
        showFast ? 'FAST' : 'LATE',
        showFast ? const Color(0xFF47C8FF) : const Color(0xFFFF5C77),
        alpha: alpha,
      );
      flPainter.paint(
        canvas,
        Offset(-flPainter.width * 0.5, -painter.height * 0.5 - flPainter.height - 2.0),
      );
    }
    painter.paint(canvas, Offset(-painter.width * 0.5, -painter.height * 0.5));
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

    shader.setFloat(HighwayShaderUniforms.camHeight, proj.cameraHeight);
    shader.setFloat(HighwayShaderUniforms.camBack, proj.cameraBack);
    shader.setFloat(HighwayShaderUniforms.camSinTheta, proj.cameraSinTheta);
    shader.setFloat(HighwayShaderUniforms.camCosTheta, proj.cameraCosTheta);

    shader.setFloat(HighwayShaderUniforms.projFx, proj.cameraFx);
    shader.setFloat(HighwayShaderUniforms.projFy, HighwayProjection.fy);
    shader.setFloat(HighwayShaderUniforms.projZFar, proj.cameraZFar);
    shader.setFloat(HighwayShaderUniforms.projZCover, proj.cameraZCover);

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
    final zNearNorm = proj.deckBottomZNorm;
    const zFarNorm = 1.0;

    final colEvenTop = const Color(0xCC0A1124).toARGB32();
    final colEvenBot = const Color(0xEB0E1833).toARGB32();
    final colOddTop = const Color(0xCC0F1930).toARGB32();
    final colOddBot = const Color(0xEB152445).toARGB32();

    for (int lane = 0; lane < HighwayProjection.laneCount; lane++) {
      final tl = proj.projectDeckGround(lane.toDouble(), zFarNorm);
      final tr = proj.projectDeckGround((lane + 1).toDouble(), zFarNorm);
      final br = proj.projectDeckGround((lane + 1).toDouble(), zNearNorm);
      final bl = proj.projectDeckGround(lane.toDouble(), zNearNorm);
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
      final top = proj.projectDeckGround(i.toDouble(), zFarNorm);
      final bot = proj.projectDeckGround(i.toDouble(), zNearNorm);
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
    final minRelVisualMs =
        (proj.safeNearClip - 0.14) * HighwayProjection.zFar / proj.kz;
    final maxRelVisualMs = proj.zCover / proj.kz;

    final notes = chart.notes;
    final ribbons = scratch.visRibbons..clear();

    // Lightweight first pass to count concurrent visible aerial trails & arrows
    // for zero-GC stack-density alpha attenuation.
    int visibleAirRibbons = 0;
    int visibleVolAir = 0;
    chartIdx.forEachVisibleIndex(
      currentTimeMs: currentTimeMs,
      minRelativeVisualMs: minRelVisualMs,
      maxRelativeVisualMs: maxRelVisualMs,
      onVisible: (int i) {
        final note = notes[i];
        final isSustained = _isSustainedNote(note);
        if (completedIds.contains(note.id) &&
            (!isSustained || currentTimeMs >= note.effectiveEndMs)) {
          return;
        }
        if (note.type == NoteType.hold ||
            note.type == NoteType.slide ||
            note.type == NoteType.slideCurve) {
          ribbons.add(note);
        } else if (note.type == NoteType.airHold || note.isAirCrush) {
          visibleAirRibbons++;
        } else if (note.isAirNote) {
          visibleVolAir++;
        }
      },
    );
    final airRibbonDensity = _airRibbonDensityScale(visibleAirRibbons);
    final airArrowDensity = _airArrowDensityScale(visibleVolAir);

    chartIdx.forEachVisibleIndex(
      currentTimeMs: currentTimeMs,
      minRelativeVisualMs: minRelVisualMs,
      maxRelativeVisualMs: maxRelVisualMs,
      onVisible: (int i) {
        final note = notes[i];
        final isSustained = _isSustainedNote(note);
        if (completedIds.contains(note.id) &&
            (!isSustained || currentTimeMs >= note.effectiveEndMs)) {
          return;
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
            _emitAirHold(
              batch,
              proj,
              timeline,
              note,
              isActive: isActive,
              densityScale: airRibbonDensity,
            );
            break;
          case NoteType.airAction:
            if (note.isAirCrush) {
              _emitAirCrush(
                batch,
                proj,
                timeline,
                note,
                isActive: isActive,
                densityScale: airRibbonDensity,
              );
            } else {
              _emitAirActionPrism(
                batch,
                proj,
                timeline,
                note,
                densityScale: airArrowDensity,
              );
            }
            break;
          case NoteType.airUp:
          case NoteType.airDown:
          case NoteType.airUpLeft:
          case NoteType.airUpRight:
          case NoteType.airDownLeft:
          case NoteType.airDownRight:
            _emitVolumetricAirArrow(
              batch,
              proj,
              timeline,
              note,
              densityScale: airArrowDensity,
            );
            break;
          case NoteType.tap:
          case NoteType.exTap:
          case NoteType.flick:
          case NoteType.damage:
            _emitGroundHeadIfVisible(batch, proj, timeline, note);
            break;
        }
      },
    );
  }

  void _emitHoldRibbon(
    ZeroGcQuadBatch batch,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note, {
    required bool isActive,
  }) {
    final pts = note.slidePoints;
    final gHead = pts.isNotEmpty ? pts.first.hiSpeedGroup : note.hiSpeedGroup;
    final sHead = pts.isNotEmpty ? pts.first.scrollSpeed : note.scrollSpeed;
    final gTail = pts.length >= 2 ? pts.last.hiSpeedGroup : note.hiSpeedGroup;
    final sTail = pts.length >= 2 ? pts.last.scrollSpeed : note.scrollSpeed;
    final isDimmed = _isLongNoteDimmed(note, isActive);
    final minClipZ = isActive ? 0.0 : proj.safeNearClip;
    final bodyArgb = isDimmed
        ? const Color(0xFF9E9272).withValues(alpha: 0.28).toARGB32()
        : ChuniColors.noteHold.withValues(alpha: isActive ? 0.86 : 0.58).toARGB32();

    bool renderedAny = false;
    double bestLeadZ = double.infinity;
    double bestLeadLane = note.lane.toDouble();
    double bestLeadWidth = note.width.toDouble();

    _forEachMonotoneSpan(
      proj,
      timeline,
      t0: note.timeMs,
      l0: note.lane.toDouble(),
      w0: note.width.toDouble(),
      g0: gHead,
      s0: sHead,
      t1: note.effectiveEndMs,
      l1: note.lane.toDouble(),
      w1: note.width.toDouble(),
      g1: gTail,
      s1: sTail,
      emit: (_, zA, lA, wA, _, zB, lB, wB) {
        final clipped = proj.clipSegment(
          z0: zA,
          lane0: lA,
          width0: wA,
          z1: zB,
          lane1: lB,
          width1: wB,
          minZ: minClipZ,
        );
        if (clipped == null || (clipped.z1 - clipped.z0).abs() < 1e-5) return;

        renderedAny = true;
        final zStart = math.min(clipped.z0, clipped.z1);
        final zEnd = math.max(clipped.z0, clipped.z1);
        if (zStart < bestLeadZ) {
          bestLeadZ = zStart;
          bestLeadLane = clipped.lane0;
          bestLeadWidth = clipped.width0;
        }

        final steps =
            math.max(2, proj.perspectiveSubdivisions(clipped.z0, clipped.z1));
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
          batch.addQuad(
            bL.x, bL.y, bR.x, bR.y, aR.x, aR.y, aL.x, aL.y,
            bodyArgb,
            sortKey16: key,
          );
        }
      },
    );

    if (!renderedAny) return;
    scratch.lastRenderedRibbonNoteIds.add(note.id);
    if (isActive) scratch.lastActiveRibbonNoteIds.add(note.id);
    if (isDimmed) scratch.lastDimmedRibbonNoteIds.add(note.id);
    scratch.lastRibbonLeadingEdge[note.id] = (
      zNorm: bestLeadZ,
      lane: bestLeadLane,
      width: bestLeadWidth,
    );

    if (isActive &&
        currentTimeMs >= note.timeMs &&
        currentTimeMs <= note.effectiveEndMs) {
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
      _forEachMonotoneSpan(
        proj,
        timeline,
        t0: note.timeMs,
        l0: note.lane.toDouble(),
        w0: note.width.toDouble(),
        g0: note.hiSpeedGroup,
        s0: note.scrollSpeed,
        t1: note.effectiveEndMs,
        l1: note.lane.toDouble(),
        w1: note.width.toDouble(),
        g1: note.hiSpeedGroup,
        s1: note.scrollSpeed,
        emit: (_, zA, lA, wA, _, zB, lB, wB) =>
            emitSeg(zA, lA, wA, zB, lB, wB),
      );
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

        _forEachMonotoneSpan(
          proj,
          timeline,
          t0: p0.timeMs,
          l0: p0.lane,
          w0: p0.width,
          g0: p0.hiSpeedGroup,
          s0: p0.scrollSpeed,
          t1: p1.timeMs,
          l1: p1.lane,
          w1: p1.width,
          g1: p1.hiSpeedGroup,
          s1: p1.scrollSpeed,
          isCurve: isCurve,
          curveSubSteps: subSteps,
          prevLane: pPrev.lane,
          nextLane: pNext.lane,
          emit: (_, zA, lA, wA, _, zB, lB, wB) =>
              emitSeg(zA, lA, wA, zB, lB, wB),
        );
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
    double z = _pointZ(
      proj,
      timeline,
      note.timeMs,
      hiSpeedGroup: note.hiSpeedGroup,
      scrollSpeed: note.scrollSpeed,
    );
    double drawLane = note.lane.toDouble();
    double drawWidth = note.width.toDouble();

    // Clamp active Hold/Slide head cleanly to judge line Z = 0.0 at interpolated lane!
    if (isActive &&
        (note.type == NoteType.hold ||
            note.type == NoteType.slide ||
            note.type == NoteType.slideCurve) &&
        z < 0.0) {
      final tailGroup = note.slidePoints.isNotEmpty
          ? note.slidePoints.last.hiSpeedGroup
          : note.hiSpeedGroup;
      final tailSpeed = note.slidePoints.isNotEmpty
          ? note.slidePoints.last.scrollSpeed
          : note.scrollSpeed;
      final zTail = _pointZ(
        proj,
        timeline,
        note.effectiveEndMs,
        hiSpeedGroup: tailGroup,
        scrollSpeed: tailSpeed,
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
    double densityScale = 1.0,
  }) {
    final isDimmed = !isActive && currentTimeMs > note.timeMs + 165.0;
    final minClipZ = isActive ? 0.0 : proj.safeNearClip;
    final baseColor = isDimmed ? const Color(0xFF709080) : ChuniColors.noteAirUp;
    bool renderedAny = false;
    double bestLeadZ = double.infinity;
    double bestLeadLane = note.lane.toDouble();
    double bestLeadWidth = note.width.toDouble();

    void emitAirHoldSeg(
      double _,
      double zA,
      double lA,
      double wA,
      double _,
      double zB,
      double lB,
      double wB,
    ) {
      final seg = proj.clipSegment(
        z0: zA,
        lane0: lA,
        width0: wA,
        z1: zB,
        lane1: lB,
        width1: wB,
        minZ: minClipZ,
      );
      if (seg == null) return;
      renderedAny = true;
      final zStart = math.min(seg.z0, seg.z1);
      if (zStart < bestLeadZ) {
        bestLeadZ = zStart;
        bestLeadLane = seg.z0 <= seg.z1 ? seg.lane0 : seg.lane1;
        bestLeadWidth = seg.z0 <= seg.z1 ? seg.width0 : seg.width1;
      }
      final midZ = (seg.z0 + seg.z1) * 0.5;
      final segDensity = densityScale * _airFarZAttenuation(midZ);
      final c0 = seg.lane0 + seg.width0 * 0.5;
      final c1 = seg.lane1 + seg.width1 * 0.5;
      final airA = proj.projectAir(c0, seg.z0, heightUnits: 1.0);
      final airB = proj.projectAir(c1, seg.z1, heightUnits: 1.0);
      final grA = proj.projectGround(c0, seg.z0);
      final grB = proj.projectGround(c1, seg.z1);
      final key = ZeroGcQuadBatch.packSortKey(
        layerId: _layerAirCurtains,
        worldZ: HighwayProjection.normToWorldZ(midZ),
      );
      final curtainAlpha =
          (isActive ? 0.25 : (isDimmed ? 0.10 : 0.19)) * segDensity;
      batch.addGradientQuad(
        airB.x, airB.y, airA.x, airA.y, grA.x, grA.y, grB.x, grB.y,
        baseColor.withValues(alpha: curtainAlpha).toARGB32(),
        baseColor.withValues(alpha: 0.03 * segDensity).toARGB32(),
        sortKey16: key,
      );
      final aL = proj.projectAir(seg.lane0 + 0.14, seg.z0, heightUnits: 1.0);
      final aR = proj.projectAir(seg.lane0 + seg.width0 - 0.14, seg.z0, heightUnits: 1.0);
      final bL = proj.projectAir(seg.lane1 + 0.14, seg.z1, heightUnits: 1.0);
      final bR = proj.projectAir(seg.lane1 + seg.width1 - 0.14, seg.z1, heightUnits: 1.0);
      final bodyAlpha =
          (isActive ? 0.40 : (isDimmed ? 0.17 : 0.33)) * segDensity;
      batch.addQuad(
        bL.x, bL.y, bR.x, bR.y, aR.x, aR.y, aL.x, aL.y,
        baseColor.withValues(alpha: bodyAlpha).toARGB32(),
        sortKey16: key,
      );
    }

    final pts = note.slidePoints;
    if (pts.length < 2) {
      _forEachMonotoneSpan(
        proj,
        timeline,
        t0: note.timeMs,
        l0: note.lane.toDouble(),
        w0: note.width.toDouble(),
        g0: note.hiSpeedGroup,
        s0: note.scrollSpeed,
        t1: note.effectiveEndMs,
        l1: note.lane.toDouble(),
        w1: note.width.toDouble(),
        g1: note.hiSpeedGroup,
        s1: note.scrollSpeed,
        emit: emitAirHoldSeg,
      );
    } else {
      for (int s = 0; s < pts.length - 1; s++) {
        final p0 = pts[s];
        final p1 = pts[s + 1];
        final isCurve = p0.isCurve || p1.isCurve;
        final pPrev = s > 0 ? pts[s - 1] : p0;
        final pNext = s + 2 < pts.length ? pts[s + 2] : p1;
        _forEachMonotoneSpan(
          proj,
          timeline,
          t0: p0.timeMs,
          l0: p0.lane,
          w0: p0.width,
          g0: p0.hiSpeedGroup,
          s0: p0.scrollSpeed,
          t1: p1.timeMs,
          l1: p1.lane,
          w1: p1.width,
          g1: p1.hiSpeedGroup,
          s1: p1.scrollSpeed,
          isCurve: isCurve,
          curveSubSteps: isCurve ? 4 : 1,
          prevLane: pPrev.lane,
          nextLane: pNext.lane,
          emit: emitAirHoldSeg,
        );
      }
    }

    if (!renderedAny) return;
    scratch.lastRenderedRibbonNoteIds.add(note.id);
    if (isActive) scratch.lastActiveRibbonNoteIds.add(note.id);
    if (isDimmed) scratch.lastDimmedRibbonNoteIds.add(note.id);
    scratch.lastRibbonLeadingEdge[note.id] = (
      zNorm: bestLeadZ,
      lane: bestLeadLane,
      width: bestLeadWidth,
    );
  }

  void _emitAirCrush(
    ZeroGcQuadBatch batch,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note, {
    required bool isActive,
    double densityScale = 1.0,
  }) {
    final minClipZ = isActive ? 0.0 : proj.safeNearClip;
    final baseAlpha = note.isDecorativeAirCrush ? 0.24 : 0.30;

    void emitCrushSeg(
      double _,
      double zA,
      double lA,
      double wA,
      double _,
      double zB,
      double lB,
      double wB,
    ) {
      final seg = proj.clipSegment(
        z0: zA,
        lane0: lA,
        width0: wA,
        z1: zB,
        lane1: lB,
        width1: wB,
        minZ: minClipZ,
      );
      if (seg == null) return;
      final midZ = (seg.z0 + seg.z1) * 0.5;
      final alpha = baseAlpha * densityScale * _airFarZAttenuation(midZ);
      final aL = proj.projectAir(seg.lane0 + 0.12, seg.z0, heightUnits: 1.04);
      final aR = proj.projectAir(seg.lane0 + seg.width0 - 0.12, seg.z0, heightUnits: 1.04);
      final bL = proj.projectAir(seg.lane1 + 0.12, seg.z1, heightUnits: 1.04);
      final bR = proj.projectAir(seg.lane1 + seg.width1 - 0.12, seg.z1, heightUnits: 1.04);
      batch.addQuad(
        bL.x, bL.y, bR.x, bR.y, aR.x, aR.y, aL.x, aL.y,
        ChuniColors.noteAirAction.withValues(alpha: alpha).toARGB32(),
        sortKey16: ZeroGcQuadBatch.packSortKey(
          layerId: _layerAirCurtains,
          worldZ: HighwayProjection.normToWorldZ(midZ),
        ),
      );
    }

    final pts = note.slidePoints;
    if (pts.length < 2) {
      _forEachMonotoneSpan(
        proj,
        timeline,
        t0: note.timeMs,
        l0: note.lane.toDouble(),
        w0: note.width.toDouble(),
        g0: note.hiSpeedGroup,
        s0: note.scrollSpeed,
        t1: note.effectiveEndMs,
        l1: note.lane.toDouble(),
        w1: note.width.toDouble(),
        g1: note.hiSpeedGroup,
        s1: note.scrollSpeed,
        emit: emitCrushSeg,
      );
    } else {
      for (int s = 0; s < pts.length - 1; s++) {
        final p0 = pts[s];
        final p1 = pts[s + 1];
        _forEachMonotoneSpan(
          proj,
          timeline,
          t0: p0.timeMs,
          l0: p0.lane,
          w0: p0.width,
          g0: p0.hiSpeedGroup,
          s0: p0.scrollSpeed,
          t1: p1.timeMs,
          l1: p1.lane,
          w1: p1.width,
          g1: p1.hiSpeedGroup,
          s1: p1.scrollSpeed,
          emit: emitCrushSeg,
        );
      }
    }
  }

  void _emitAirActionPrism(
    ZeroGcQuadBatch batch,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note, {
    double densityScale = 1.0,
  }) {
    final z = _pointZ(
      proj,
      timeline,
      note.timeMs,
      hiSpeedGroup: note.hiSpeedGroup,
      scrollSpeed: note.scrollSpeed,
    );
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
      ChuniColors.noteAirAction.withValues(alpha: 0.60 * fadeAlpha * densityScale).toARGB32(),
      sortKey16: ZeroGcQuadBatch.packSortKey(layerId: _layerVolumetricAir, worldZ: worldZ),
    );
  }

  void _emitVolumetricAirArrow(
    ZeroGcQuadBatch batch,
    HighwayProjection proj,
    SoflanTimeline timeline,
    ChartNote note, {
    double densityScale = 1.0,
  }) {
    final z = _pointZ(
      proj,
      timeline,
      note.timeMs,
      hiSpeedGroup: note.hiSpeedGroup,
      scrollSpeed: note.scrollSpeed,
    );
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
      arrowColor.withValues(alpha: 0.72 * fadeAlpha * densityScale).toARGB32(),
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
    final minRelVisualMs = proj.safeNearClip * HighwayProjection.zFar / proj.kz;
    final maxRelVisualMs = proj.zCover / proj.kz;
    final notes = chart.notes;
    chartIdx.forEachVisibleIndex(
      currentTimeMs: currentTimeMs,
      minRelativeVisualMs: minRelVisualMs,
      maxRelativeVisualMs: maxRelVisualMs,
      onVisible: (int i) {
        final note = notes[i];
        if (note.type != NoteType.hold || atlas.holdJoint == null) return;
        if (completedIds.contains(note.id) &&
            currentTimeMs >= note.effectiveEndMs) {
          return;
        }
        final z = _pointZ(
          proj,
          timeline,
          note.timeMs,
          hiSpeedGroup: note.hiSpeedGroup,
          scrollSpeed: note.scrollSpeed,
        );
        if (!proj.isZVisible(z)) return;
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
      },
    );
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
    if (!identical(oldDelegate.frameStateProvider, frameStateProvider)) {
      return true;
    }
    if (oldDelegate.settings != settings ||
        !identical(oldDelegate.chart, chart) ||
        !identical(oldDelegate.textureAtlas, textureAtlas) ||
        oldDelegate.textureAtlas?.loadedCount != textureAtlas?.loadedCount ||
        !identical(oldDelegate.shaderHost, shaderHost) ||
        oldDelegate.warmupPipelineOnFirstPaint != warmupPipelineOnFirstPaint) {
      return true;
    }
    if (frameStateProvider != null) {
      return false;
    }
    return oldDelegate._staticCurrentTimeMs != _staticCurrentTimeMs ||
        oldDelegate._staticInputState?.sliderMask32 !=
            _staticInputState?.sliderMask32 ||
        oldDelegate._staticInputState?.airMask6 != _staticInputState?.airMask6 ||
        oldDelegate._staticInputState?.airMotion !=
            _staticInputState?.airMotion ||
        oldDelegate._staticSnapshot != _staticSnapshot ||
        oldDelegate._staticWallTimeSec != _staticWallTimeSec;
  }
}
