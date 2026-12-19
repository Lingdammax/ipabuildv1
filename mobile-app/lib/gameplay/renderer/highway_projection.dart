import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../../core_types/core_types.dart';

/// Piecewise-quadratic Soflan segment:
/// `speed(t) = s0 + accel * (t - startMs)`
/// `Phi(t)   = startVisualMs + s0 * dt + 0.5 * accel * dt^2`.
class _SoflanSegment {
  const _SoflanSegment({
    required this.startMs,
    required this.endMs,
    required this.speed0,
    required this.accel,
    required this.startVisualMs,
  });

  final double startMs;
  final double endMs; // double.infinity for final open segment
  final double speed0;
  final double accel; // 0 for constant speed, non-zero for linear ramp
  final double startVisualMs;

  double evalVisual(double t) {
    final dt = t - startMs;
    return startVisualMs + speed0 * dt + 0.5 * accel * dt * dt;
  }

  double evalSpeed(double t) => speed0 + accel * (t - startMs);
}

/// Precomputed exact piecewise-quadratic Soflan visual-distance integral engine
/// aligned with `specs/highway_3d_sync.md` Section 2.2.
///
/// Computes `Phi_g(t) = ∫_0^t s_g(u) du` in O(log M) per query, supporting:
/// - Positive acceleration (`speed > 1.0`)
/// - Slowdown (`0 < speed < 1.0`)
/// - Complete freeze (`speed == 0.0`)
/// - Reverse scroll (`speed < 0.0`)
/// - Linear speed ramps (`rampDurationEvents: true`) and constant windowed SFL
/// - Independent `hiSpeedGroup` tracks
class SoflanTimeline {
  SoflanTimeline._(this._groupSegments);

  static const List<_SoflanSegment> _identitySegments = [
    _SoflanSegment(
      startMs: 0.0,
      endMs: double.infinity,
      speed0: 1.0,
      accel: 0.0,
      startVisualMs: 0.0,
    ),
  ];

  /// Identity timeline (constant 1.0x speed everywhere).
  static final SoflanTimeline identity = SoflanTimeline.fromEvents(const []);

  final Map<int, List<_SoflanSegment>> _groupSegments;

  /// Builds a precomputed Soflan timeline from [SpeedEvent]s.
  ///
  /// - When [rampDurationEvents] is `false` (default, standard `.c2s` `SFL`/`SLP`/`STP`/`TIL`):
  ///   events with `durationMs > 0` override speed on `[timeMs, timeMs + durationMs)`
  ///   and revert to the underlying baseline speed afterward; events with
  ///   `durationMs <= 0` act as persistent step changes.
  /// - When [rampDurationEvents] is `true` (`specs/highway_3d_sync.md` Section 2.2):
  ///   events with `durationMs > 0` smoothly ramp speed linearly from `s_prev`
  ///   to `speedMultiplier` over `[timeMs, timeMs + durationMs]` and hold
  ///   `speedMultiplier` afterward (exact quadratic visual integral).
  factory SoflanTimeline.fromEvents(
    List<SpeedEvent> events, {
    bool rampDurationEvents = false,
  }) {
    if (events.isEmpty) {
      return SoflanTimeline._(const {0: _identitySegments});
    }

    final byGroup = <int, List<SpeedEvent>>{};
    for (final ev in events) {
      (byGroup[ev.hiSpeedGroup] ??= []).add(ev);
    }
    byGroup.putIfAbsent(0, () => const []);

    final groupSegments = <int, List<_SoflanSegment>>{};
    for (final entry in byGroup.entries) {
      groupSegments[entry.key] = rampDurationEvents
          ? _buildRampSegments(entry.value)
          : _buildWindowedSegments(entry.value);
    }

    return SoflanTimeline._(groupSegments);
  }

  static List<_SoflanSegment> _buildRampSegments(List<SpeedEvent> rawEvents) {
    if (rawEvents.isEmpty) {
      return _identitySegments;
    }

    final indexed = [
      for (int i = 0; i < rawEvents.length; i++) (order: i, ev: rawEvents[i]),
    ]..sort((a, b) {
        final c = a.ev.timeMs.compareTo(b.ev.timeMs);
        return c != 0 ? c : a.order.compareTo(b.order);
      });
    final sorted = [for (final item in indexed) item.ev];
    final segments = <_SoflanSegment>[];
    double curT = math.min(0.0, sorted.first.timeMs);
    double curSpeed = 1.0;
    double accVisual = curT; // integrate from 0 at 1.0x

    for (int i = 0; i < sorted.length; i++) {
      final ev = sorted[i];
      final t0 = ev.timeMs.isFinite ? ev.timeMs : 0.0;
      final nextEvT = (i + 1 < sorted.length)
          ? sorted[i + 1].timeMs
          : double.infinity;

      if (t0 > curT + 1e-9) {
        segments.add(
          _SoflanSegment(
            startMs: curT,
            endMs: t0,
            speed0: curSpeed,
            accel: 0.0,
            startVisualMs: accVisual,
          ),
        );
        accVisual += (t0 - curT) * curSpeed;
        curT = t0;
      }

      if (ev.durationMs > 1e-9 && ev.durationMs.isFinite) {
        final rampEnd = math.min(t0 + ev.durationMs, nextEvT);
        final dt = rampEnd - t0;
        final accel = (ev.speedMultiplier - curSpeed) / ev.durationMs;
        if (dt > 1e-9) {
          segments.add(
            _SoflanSegment(
              startMs: t0,
              endMs: rampEnd,
              speed0: curSpeed,
              accel: accel,
              startVisualMs: accVisual,
            ),
          );
          accVisual += curSpeed * dt + 0.5 * accel * dt * dt;
          curSpeed = curSpeed + accel * dt;
          curT = rampEnd;
        } else {
          curSpeed = ev.speedMultiplier;
        }
      } else {
        curSpeed = ev.speedMultiplier;
      }
    }

    segments.add(
      _SoflanSegment(
        startMs: curT,
        endMs: double.infinity,
        speed0: curSpeed,
        accel: 0.0,
        startVisualMs: accVisual,
      ),
    );
    return segments;
  }

  static List<_SoflanSegment> _buildWindowedSegments(
    List<SpeedEvent> rawEvents,
  ) {
    if (rawEvents.isEmpty) {
      return _identitySegments;
    }

    final bpSet = <double>{0.0};
    for (final ev in rawEvents) {
      final t0 = ev.timeMs.isFinite ? ev.timeMs : 0.0;
      bpSet.add(t0);
      if (ev.durationMs > 0.0 && ev.durationMs.isFinite) {
        bpSet.add(t0 + ev.durationMs);
      }
    }
    final breakpoints = bpSet.toList()..sort();

    // Preserve file-order tie-breaking for simultaneous overlapping events
    // (proven in corpus: last/latest event overrides previous).
    final persistentIdx = <({int order, SpeedEvent ev})>[];
    final windowedIdx = <({int order, SpeedEvent ev})>[];
    for (int i = 0; i < rawEvents.length; i++) {
      final ev = rawEvents[i];
      if (ev.durationMs <= 0.0) {
        persistentIdx.add((order: i, ev: ev));
      } else {
        windowedIdx.add((order: i, ev: ev));
      }
    }
    persistentIdx.sort((a, b) {
      final c = a.ev.timeMs.compareTo(b.ev.timeMs);
      return c != 0 ? c : a.order.compareTo(b.order);
    });
    windowedIdx.sort((a, b) {
      final c = a.ev.timeMs.compareTo(b.ev.timeMs);
      return c != 0 ? c : a.order.compareTo(b.order);
    });
    final persistent = [for (final item in persistentIdx) item.ev];
    final windowed = [for (final item in windowedIdx) item.ev];

    double speedAtSample(double sampleMs) {
      double baseSpeed = 1.0;
      for (final p in persistent) {
        if (p.timeMs <= sampleMs) {
          baseSpeed = p.speedMultiplier;
        } else {
          break;
        }
      }
      bool hasWindow = false;
      double winSpeed = baseSpeed;
      for (final w in windowed) {
        if (w.timeMs <= sampleMs && sampleMs < w.timeMs + w.durationMs) {
          winSpeed = w.speedMultiplier;
          hasWindow = true;
        }
      }
      return hasWindow ? winSpeed : baseSpeed;
    }

    final segments = <_SoflanSegment>[];
    final firstBp = breakpoints.first;
    double accVisual = firstBp < 0.0 ? firstBp : 0.0;

    if (firstBp > 0.0) {
      segments.add(
        _SoflanSegment(
          startMs: 0.0,
          endMs: firstBp,
          speed0: 1.0,
          accel: 0.0,
          startVisualMs: 0.0,
        ),
      );
      accVisual = firstBp;
    }

    for (int i = 0; i < breakpoints.length; i++) {
      final start = breakpoints[i];
      final end = (i + 1 < breakpoints.length)
          ? breakpoints[i + 1]
          : double.infinity;
      if (end - start < 1e-9) continue;

      final sampleT = end.isFinite ? (start + end) * 0.5 : start + 1.0;
      final spd = speedAtSample(sampleT);

      if (segments.isNotEmpty &&
          segments.last.accel == 0.0 &&
          (segments.last.speed0 - spd).abs() < 1e-9 &&
          (segments.last.endMs - start).abs() < 1e-9) {
        final prev = segments.removeLast();
        segments.add(
          _SoflanSegment(
            startMs: prev.startMs,
            endMs: end,
            speed0: prev.speed0,
            accel: 0.0,
            startVisualMs: prev.startVisualMs,
          ),
        );
      } else {
        segments.add(
          _SoflanSegment(
            startMs: start,
            endMs: end,
            speed0: spd,
            accel: 0.0,
            startVisualMs: accVisual,
          ),
        );
      }

      if (end.isFinite) {
        accVisual += (end - start) * spd;
      }
    }

    return segments.isEmpty ? _identitySegments : segments;
  }

  /// Unlisted `SLA` groups (with no matching `SLP` events, e.g., *唱* ULT
  /// `2586_04` group 1) MUST scroll at constant identity `1.0x`, NEVER fall
  /// back to group `0`'s stops or warps!
  List<_SoflanSegment> _segmentsFor(int hiSpeedGroup) {
    return _groupSegments[hiSpeedGroup] ?? _identitySegments;
  }

  int segmentCountFor(int hiSpeedGroup) => _segmentsFor(hiSpeedGroup).length;

  /// Returns `true` if group [hiSpeedGroup] never has negative speed anywhere
  /// (so `Phi_g(t)` is monotonically non-decreasing in `t`).
  bool isNonNegativeForGroup(int hiSpeedGroup) {
    final segs = _segmentsFor(hiSpeedGroup);
    for (int i = 0; i < segs.length; i++) {
      final seg = segs[i];
      if (seg.speed0 < -1e-9) return false;
      if (seg.accel < -1e-12) {
        if (!seg.endMs.isFinite) return false;
        if (seg.evalSpeed(seg.endMs) < -1e-9) return false;
      }
    }
    return true;
  }

  /// Appends strictly interior `SoflanTimeline` breakpoints (and ramp
  /// stationary points `s(t*) == 0`) within `(loMs, hiMs)` for [hiSpeedGroup]
  /// into [out] in ascending order. Fast-path no-op when `segmentCount <= 1`.
  void collectBreakpointsInRange(
    double startMs,
    double endMs,
    List<double> out, {
    int hiSpeedGroup = 0,
  }) {
    out.clear();
    final segs = _segmentsFor(hiSpeedGroup);
    if (segs.length <= 1) return;
    final loT = math.min(startMs, endMs);
    final hiT = math.max(startMs, endMs);
    for (int i = 0; i < segs.length; i++) {
      final seg = segs[i];
      if (seg.endMs <= loT + 1e-6) continue;
      if (seg.startMs >= hiT - 1e-6) break;
      if (i > 0 && seg.startMs > loT + 1e-6 && seg.startMs < hiT - 1e-6) {
        out.add(seg.startMs);
      }
      if (seg.accel.abs() > 1e-12) {
        final tStar = seg.startMs - seg.speed0 / seg.accel;
        if (tStar > math.max(loT, seg.startMs) + 1e-6 &&
            tStar < math.min(hiT, seg.endMs) - 1e-6) {
          out.add(tStar);
        }
      }
    }
  }

  /// Integrated visual position `Phi_g(timeMs)` in visual milliseconds (vms).
  double visualPositionMs(double timeMs, {int hiSpeedGroup = 0}) {
    final segs = _segmentsFor(hiSpeedGroup);
    if (timeMs < segs.first.startMs) {
      return segs.first.startVisualMs + (timeMs - segs.first.startMs);
    }

    int lo = 0;
    int hi = segs.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final seg = segs[mid];
      if (timeMs < seg.startMs) {
        hi = mid - 1;
      } else if (timeMs >= seg.endMs) {
        lo = mid + 1;
      } else {
        return seg.evalVisual(timeMs);
      }
    }

    return segs.last.evalVisual(timeMs);
  }

  /// Relative visual distance `Phi_g(targetTimeMs) - Phi_g(currentTimeMs)`.
  ///
  /// Identity invariant: `relativeVisualMs(t, t) == 0.0` regardless of stops or reversals.
  double relativeVisualMs(
    double targetTimeMs,
    double currentTimeMs, {
    int hiSpeedGroup = 0,
  }) {
    return visualPositionMs(targetTimeMs, hiSpeedGroup: hiSpeedGroup) -
        visualPositionMs(currentTimeMs, hiSpeedGroup: hiSpeedGroup);
  }

  /// Per-point relative visual distance applying both `SLA`/`SLP` group [hiSpeedGroup]
  /// and Donkama `DCM`/`DCS` per-vertex multiplier [scrollSpeed]:
  /// `scrollSpeed * (Phi_g(targetTimeMs) - Phi_g(currentTimeMs))`.
  ///
  /// Preserves exact arrival invariant `relativeVisualMsForPoint(t, t, ...) == 0.0`
  /// even when `DCM` is combined with `SFL`/`SLP` stops or reversals.
  double relativeVisualMsForPoint(
    double targetTimeMs,
    double currentTimeMs, {
    int hiSpeedGroup = 0,
    double scrollSpeed = 1.0,
  }) {
    final rel = relativeVisualMs(
      targetTimeMs,
      currentTimeMs,
      hiSpeedGroup: hiSpeedGroup,
    );
    return scrollSpeed == 1.0 ? rel : rel * scrollSpeed;
  }

  /// Instantaneous speed multiplier `s_g(timeMs)`.
  double speedAt(double timeMs, {int hiSpeedGroup = 0}) {
    final segs = _segmentsFor(hiSpeedGroup);
    if (timeMs < segs.first.startMs) return 1.0;
    int lo = 0;
    int hi = segs.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final seg = segs[mid];
      if (timeMs < seg.startMs) {
        hi = mid - 1;
      } else if (timeMs >= seg.endMs) {
        lo = mid + 1;
      } else {
        return seg.evalSpeed(timeMs);
      }
    }
    return segs.last.evalSpeed(timeMs);
  }

  /// Computes exact visual envelope `[minPhi, maxPhi]` over `[startMs, endMs]`,
  /// checking endpoints, internal SpeedEvent breakpoints, and ramp stationary
  /// points where `s_g(t*) == 0` (`specs/highway_3d_sync.md` Section 2.3).
  (double minPhi, double maxPhi) visualEnvelopeMs(
    double startMs,
    double endMs, {
    int hiSpeedGroup = 0,
  }) {
    final loT = math.min(startMs, endMs);
    final hiT = math.max(startMs, endMs);
    final pStart = visualPositionMs(loT, hiSpeedGroup: hiSpeedGroup);
    final pEnd = visualPositionMs(hiT, hiSpeedGroup: hiSpeedGroup);
    double minP = math.min(pStart, pEnd);
    double maxP = math.max(pStart, pEnd);

    final segs = _segmentsFor(hiSpeedGroup);
    for (int i = 0; i < segs.length; i++) {
      final seg = segs[i];
      if (seg.endMs <= loT) continue;
      if (seg.startMs >= hiT) break;

      if (seg.startMs > loT && seg.startMs < hiT) {
        final v = seg.startVisualMs;
        if (v < minP) minP = v;
        if (v > maxP) maxP = v;
      }
      if (seg.accel.abs() > 1e-12) {
        final tStar = seg.startMs - seg.speed0 / seg.accel;
        if (tStar > math.max(loT, seg.startMs) &&
            tStar < math.min(hiT, seg.endMs)) {
          final v = seg.evalVisual(tStar);
          if (v < minP) minP = v;
          if (v > maxP) maxP = v;
        }
      }
    }
    return (minP, maxP);
  }
}

class _SpecialNoteSpan {
  const _SpecialNoteSpan({
    required this.hiSpeedGroup,
    required this.scrollSpeed,
    required this.phiMin,
    required this.phiMax,
  });

  final int hiSpeedGroup;
  final double scrollSpeed;
  final double phiMin;
  final double phiMax;
}

class _SpecialNoteEntry {
  const _SpecialNoteEntry({
    required this.noteIndex,
    required this.spans,
  });

  final int noteIndex;
  final List<_SpecialNoteSpan> spans;
}

/// Load-time precomputed non-monotone suffix-minimum culling index for
/// reverse Soflan, multi-group `SLA`/`SLP`, and Donkama `DCM` charts
/// (`specs/highway_3d_sync.md` Section 2.3).
///
/// Partitions notes into:
/// 1. Standard group-0 (`hiSpeedGroup == 0`, `scrollSpeed == 1.0`, uniform vertices)
///    with a pure group-0 `suffixPhiMin` table for O(K_vis) early-break scanning.
/// 2. Special notes (`hiSpeedGroup != 0`, `scrollSpeed != 1.0`, or split-group /
///    split-DCM vertices) evaluated against each span's own group `Phi_g(now)`
///    and Donkama multiplier without ever polluting group-0 suffix bounds.
class SoflanChartIndex {
  SoflanChartIndex._({
    required this.timeline,
    required this.notePhiMin,
    required this.notePhiMax,
    required this.prefixPhiMax,
    required this.suffixPhiMin,
    required this.noteCount,
    required this._specialNotes,
    required this.isMonotoneGroup0,
  });

  factory SoflanChartIndex.build(
    CompiledChart chart, {
    bool rampDurationEvents = false,
  }) {
    final timeline = SoflanTimeline.fromEvents(
      chart.speedEvents,
      rampDurationEvents: rampDurationEvents,
    );
    final n = chart.notes.length;
    final phiMin = Float64List(n);
    final phiMax = Float64List(n);
    final prefMax = Float64List(n);
    final sufMin = Float64List(n);
    final specialNotes = <_SpecialNoteEntry>[];

    for (int i = 0; i < n; i++) {
      final note = chart.notes[i];
      final pts = note.slidePoints;
      bool isUniform = true;
      for (int p = 0; p < pts.length; p++) {
        final pt = pts[p];
        if (pt.hiSpeedGroup != note.hiSpeedGroup ||
            (pt.scrollSpeed - note.scrollSpeed).abs() >= 1e-9) {
          isUniform = false;
          break;
        }
      }

      if (isUniform &&
          note.hiSpeedGroup == 0 &&
          (note.scrollSpeed - 1.0).abs() < 1e-9) {
        final env = timeline.visualEnvelopeMs(
          note.timeMs,
          note.effectiveEndMs,
          hiSpeedGroup: 0,
        );
        phiMin[i] = env.$1;
        phiMax[i] = env.$2;
      } else {
        // Mark out of group-0 arrays so group-0 prefix/suffix bounds stay 100% pure!
        phiMin[i] = double.infinity;
        phiMax[i] = double.negativeInfinity;

        final spans = <_SpecialNoteSpan>[];
        if (isUniform || pts.length < 2) {
          final env = timeline.visualEnvelopeMs(
            note.timeMs,
            note.effectiveEndMs,
            hiSpeedGroup: note.hiSpeedGroup,
          );
          spans.add(
            _SpecialNoteSpan(
              hiSpeedGroup: note.hiSpeedGroup,
              scrollSpeed: note.scrollSpeed,
              phiMin: env.$1,
              phiMax: env.$2,
            ),
          );
        } else {
          for (int s = 0; s < pts.length - 1; s++) {
            final a = pts[s];
            final b = pts[s + 1];
            if (a.hiSpeedGroup == b.hiSpeedGroup &&
                (a.scrollSpeed - b.scrollSpeed).abs() < 1e-9) {
              final env = timeline.visualEnvelopeMs(
                a.timeMs,
                b.timeMs,
                hiSpeedGroup: a.hiSpeedGroup,
              );
              spans.add(
                _SpecialNoteSpan(
                  hiSpeedGroup: a.hiSpeedGroup,
                  scrollSpeed: a.scrollSpeed,
                  phiMin: env.$1,
                  phiMax: env.$2,
                ),
              );
            } else {
              final pa = timeline.visualPositionMs(
                a.timeMs,
                hiSpeedGroup: a.hiSpeedGroup,
              );
              final pb = timeline.visualPositionMs(
                b.timeMs,
                hiSpeedGroup: b.hiSpeedGroup,
              );
              spans.add(
                _SpecialNoteSpan(
                  hiSpeedGroup: a.hiSpeedGroup,
                  scrollSpeed: a.scrollSpeed,
                  phiMin: pa,
                  phiMax: pa,
                ),
              );
              spans.add(
                _SpecialNoteSpan(
                  hiSpeedGroup: b.hiSpeedGroup,
                  scrollSpeed: b.scrollSpeed,
                  phiMin: pb,
                  phiMax: pb,
                ),
              );
            }
          }
        }
        specialNotes.add(_SpecialNoteEntry(noteIndex: i, spans: spans));
      }
    }

    double runningMax = double.negativeInfinity;
    for (int i = 0; i < n; i++) {
      if (phiMax[i] > runningMax) runningMax = phiMax[i];
      prefMax[i] = runningMax;
    }

    double runningMin = double.infinity;
    for (int i = n - 1; i >= 0; i--) {
      if (phiMin[i] < runningMin) runningMin = phiMin[i];
      sufMin[i] = runningMin;
    }

    final isMonotoneGroup0 =
        specialNotes.isEmpty && timeline.isNonNegativeForGroup(0);

    return SoflanChartIndex._(
      timeline: timeline,
      notePhiMin: phiMin,
      notePhiMax: phiMax,
      prefixPhiMax: prefMax,
      suffixPhiMin: sufMin,
      noteCount: n,
      specialNotes: specialNotes,
      isMonotoneGroup0: isMonotoneGroup0,
    );
  }

  final SoflanTimeline timeline;
  final Float64List notePhiMin;
  final Float64List notePhiMax;

  /// Monotonically non-decreasing prefix maximum `max_{0 <= j <= i} notePhiMax[j]`
  /// for exact O(log N) / O(1) cursor skip past already-passed notes without
  /// ever missing long Hold/Slide spans or out-of-order entries.
  final Float64List prefixPhiMax;
  final Float64List suffixPhiMin;
  final int noteCount;
  final List<_SpecialNoteEntry> _specialNotes;

  /// `true` when all notes are standard group-0 (`scrollSpeed == 1.0`) and
  /// group 0 never has negative speed, guaranteeing ascending `timeMs` order
  /// matches ascending `Z` order with zero per-frame sorting.
  final bool isMonotoneGroup0;

  /// Cached frame start cursor for O(1) steady-state forward progression on
  /// `prefixPhiMax` (self-correcting via binary search on jumps or seeks).
  int _lastStartIdx = 0;

  int get specialNoteCount => _specialNotes.length;

  int _lowerBoundPrefixPhiMax(double phiLow0, int lo, int hi) {
    while (lo < hi) {
      final mid = (lo + hi) >>> 1;
      if (prefixPhiMax[mid] < phiLow0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Invokes [onVisible] for every note index whose visual envelope (across
  /// group-0 `SFL`/`STP`, per-group `SLA`/`SLP`, Donkama `DCM`, and split
  /// control points) intersects `[minRelativeVisualMs, maxRelativeVisualMs]`.
  void forEachVisibleIndex({
    required double currentTimeMs,
    required double minRelativeVisualMs,
    required double maxRelativeVisualMs,
    required void Function(int noteIdx) onVisible,
  }) {
    final nowPhi0 = timeline.visualPositionMs(currentTimeMs);
    final phiLow0 = nowPhi0 + minRelativeVisualMs;
    final phiHigh0 = nowPhi0 + maxRelativeVisualMs;

    int startIdx;
    if (noteCount == 0 || phiLow0.isNaN) {
      startIdx = 0;
    } else if (isMonotoneGroup0) {
      // O(1) steady-state forward cursor with O(log N) binary-search fallback.
      // Because `prefixPhiMax` is strictly non-decreasing and equals
      // `max_{0..i} notePhiMax[j]`, every index `< startIdx` is mathematically
      // guaranteed to have `notePhiMax[j] < phiLow0`.
      int cur = _lastStartIdx;
      if (cur > noteCount) cur = noteCount;
      if (cur > 0 && prefixPhiMax[cur - 1] >= phiLow0) {
        startIdx = _lowerBoundPrefixPhiMax(phiLow0, 0, cur);
      } else if (cur < noteCount && prefixPhiMax[cur] < phiLow0) {
        int steps = 0;
        while (cur < noteCount && prefixPhiMax[cur] < phiLow0 && steps < 8) {
          cur++;
          steps++;
        }
        startIdx = (cur < noteCount && prefixPhiMax[cur] < phiLow0)
            ? _lowerBoundPrefixPhiMax(phiLow0, cur, noteCount)
            : cur;
      } else {
        startIdx = cur;
      }
      _lastStartIdx = startIdx;
    } else {
      // Exact O(log N) prefix skip works even for non-monotone/multi-group charts!
      startIdx = _lowerBoundPrefixPhiMax(phiLow0, 0, noteCount);
    }

    for (int i = startIdx; i < noteCount; i++) {
      if (suffixPhiMin[i] > phiHigh0) break;
      if (notePhiMax[i] < phiLow0 || notePhiMin[i] > phiHigh0) continue;
      onVisible(i);
    }

    for (int s = 0; s < _specialNotes.length; s++) {
      final entry = _specialNotes[s];
      final spans = entry.spans;
      double noteMinRel = double.infinity;
      double noteMaxRel = double.negativeInfinity;
      for (int k = 0; k < spans.length; k++) {
        final sp = spans[k];
        final nowPhi = sp.hiSpeedGroup == 0
            ? nowPhi0
            : timeline.visualPositionMs(
                currentTimeMs,
                hiSpeedGroup: sp.hiSpeedGroup,
              );
        final rA = sp.scrollSpeed == 1.0
            ? (sp.phiMin - nowPhi)
            : (sp.phiMin - nowPhi) * sp.scrollSpeed;
        final rB = sp.scrollSpeed == 1.0
            ? (sp.phiMax - nowPhi)
            : (sp.phiMax - nowPhi) * sp.scrollSpeed;
        final lo = rA < rB ? rA : rB;
        final hi = rA > rB ? rA : rB;
        if (lo < noteMinRel) noteMinRel = lo;
        if (hi > noteMaxRel) noteMaxRel = hi;
      }
      if (noteMaxRel >= minRelativeVisualMs &&
          noteMinRel <= maxRelativeVisualMs) {
        onVisible(entry.noteIndex);
      }
    }
  }

  /// Returns sorted indices of all notes whose visual envelope intersects
  /// `[minRelativeVisualMs, maxRelativeVisualMs]` across all `SLA`/`SLP` groups
  /// and Donkama `DCM` multipliers.
  List<int> queryVisibleIndices({
    required double currentTimeMs,
    required double minRelativeVisualMs,
    required double maxRelativeVisualMs,
  }) {
    final result = <int>[];
    forEachVisibleIndex(
      currentTimeMs: currentTimeMs,
      minRelativeVisualMs: minRelativeVisualMs,
      maxRelativeVisualMs: maxRelativeVisualMs,
      onVisible: result.add,
    );
    if (_specialNotes.isNotEmpty && result.length > 1) {
      result.sort();
    }
    return result;
  }
}

/// Result of clipping a 1D depth segment `(z0, lane0, width0) -> (z1, lane1, width1)`
/// against a visible depth interval `[minZ, maxZ]`.
class ClippedDepthSegment {
  const ClippedDepthSegment({
    required this.z0,
    required this.lane0,
    required this.width0,
    required this.z1,
    required this.lane1,
    required this.width1,
  });

  final double z0;
  final double lane0;
  final double width0;
  final double z1;
  final double lane1;
  final double width1;
}

/// Result of 3D camera-space near-plane clipping (`z_c >= z_near`).
class ClippedCameraSegment {
  const ClippedCameraSegment({
    required this.xc0,
    required this.yc0,
    required this.zc0,
    required this.xc1,
    required this.yc1,
    required this.zc1,
  });

  final double xc0;
  final double yc0;
  final double zc0;
  final double xc1;
  final double yc1;
  final double zc1;
}

/// Projected 2D screen point with exact 3D camera-space depth and normalized `(u, v)`.
class ProjectedPoint {
  const ProjectedPoint({
    required this.x,
    required this.y,
    required this.u,
    required this.v,
    required this.scale,
    required this.zNorm,
    required this.worldZ,
    required this.cameraZ,
  });

  final double x;
  final double y;
  final double u;
  final double v;
  final double scale;
  final double zNorm;
  final double worldZ;
  final double cameraZ;

  Offset get offset => Offset(x, y);
}

/// 16-Track 3D Pinhole Perspective Camera & Highway Projection Model
/// strictly aligned with `specs/highway_3d_sync.md` Sections 1 & 2.
///
/// Key mathematical guarantees:
/// - **Theorem 1.1 (Zero-Seam Touch Slider Alignment)**:
///   At `Y = 0, Z = zBot (-0.248035)`, every lane divider `k = 0..16` maps
///   precisely to `u = k / 16` and `v = 1.0` across all aspect ratios!
/// - **Anti-Distortion Near-Plane Guard**:
///   Camera space `z_c` is clamped / clipped at `zNearCamera = 0.35`, preventing
///   singularities (`1 / 0`) or inverted polygons behind the camera.
/// - **3D Track Cover Depth Inversion**:
///   `trackCoverRatio` in `[0.0, 0.65]` maps linearly in screen `v` from
///   `vFar` to `vJudge` and inverts analytically to 3D world depth `zCover`,
///   so elevated 3D `AIR` arrows (`Y in [0.06, 0.50]`) are NEVER decapitated!
class HighwayProjection {
  HighwayProjection({
    required this.viewportSize,
    double noteSpeed = 7.5,
    double trackCoverRatio = 0.0,
    this.viewportOrigin = Offset.zero,
    double? sliderHeightRatio,
    double? highwayWidthRatio,
    double? highwayHeightRatio,
    double? highwayTiltAngle,
    double? topHudHeight,
    bool hiddenTouchpadMode = false,
    double? hiddenTouchpadJudgeLineBottomRatio,
  })  : noteSpeed = noteSpeed.clamp(1.0, 16.0),
        trackCoverRatio = trackCoverRatio.clamp(0.0, 0.65),
        highwayTiltAngle = ChuniLayoutMath.clampHighwayTiltAngle(
          highwayTiltAngle ?? ChuniLayoutMath.defaultHighwayTiltAngle,
        ),
        _isLayoutDocked = hiddenTouchpadMode ||
            hiddenTouchpadJudgeLineBottomRatio != null ||
            sliderHeightRatio != null ||
            highwayWidthRatio != null ||
            highwayHeightRatio != null ||
            topHudHeight != null,
        _hiddenTouchpadMode = hiddenTouchpadMode,
        _hiddenTouchpadJudgeLineBottomRatio =
            ChuniLayoutMath.clampHiddenTouchpadJudgeLineBottomRatio(
          hiddenTouchpadJudgeLineBottomRatio ??
              ChuniLayoutMath.defaultHiddenTouchpadJudgeLineBottomRatio,
        ),
        _sliderHeightRatio =
            (sliderHeightRatio ?? ChuniLayoutMath.defaultSliderHeightRatio)
                .clamp(
                  ChuniLayoutMath.minSliderHeightRatio,
                  ChuniLayoutMath.maxSliderHeightRatio,
                ),
        _highwayWidthRatio =
            (highwayWidthRatio ?? ChuniLayoutMath.defaultHighwayWidthRatio)
                .clamp(
                  ChuniLayoutMath.minHighwayWidthRatio,
                  ChuniLayoutMath.maxHighwayWidthRatio,
                ),
        _highwayHeightRatio =
            (highwayHeightRatio ?? ChuniLayoutMath.defaultHighwayHeightRatio)
                .clamp(
                  ChuniLayoutMath.minHighwayHeightRatio,
                  ChuniLayoutMath.maxHighwayHeightRatio,
                ) {
    _visibleDurationMs = baseApproachMsAtSpeed1 / this.noteSpeed;
    _kz = zFar / _visibleDurationMs; // == noteSpeed / 375.0 world-units/ms
    _centerX = viewportOrigin.dx + viewportSize.width * 0.5;
    _safeNearClip = zBot / zFar;

    // Physically-Framed Orbital Camera (`specs/authentic_highway_tilt.md` §3.2):
    // Anchor authentic arcade preset `15.8°` to exact SEGA `nf_gamecamera.afb`
    // `15.826154°`, while default `20.5°` and all other angles use exact degrees.
    _effectiveTiltAngleDeg =
        (this.highwayTiltAngle - ChuniLayoutMath.authenticHighwayTiltAngle)
                    .abs() <
                0.05
            ? authenticPitchDeg
            : this.highwayTiltAngle;
    final thetaRad = _effectiveTiltAngleDeg * math.pi / 180.0;
    _sinTheta = math.sin(thetaRad);
    _cosTheta = math.cos(thetaRad);

    final betaJudge = thetaRad + _angJudgeRel;
    final betaFar = thetaRad + _angFarRel;
    _camHeight = _arcRadius * math.sin(betaJudge);
    _camBack = _arcRadius * math.cos(betaJudge);
    _lCam = _camHeight / math.tan(betaFar) - _camBack;
    _depthCompression = _lCam / zFar;
    _zcFarEff = _camHeight * _sinTheta + (_lCam + _camBack) * _cosTheta;
    final ycFarEff = -_camHeight * _cosTheta + (_lCam + _camBack) * _sinTheta;
    _vFarRaw = 0.5 - 0.5 * fy * ycFarEff / _zcFarEff;

    if (!_isLayoutDocked) {
      _fxEff = fx;
      _yScale = 1.0;
      _vJudgeTarget = vJudge;
      _vFarTarget = _vFarRaw;
      _topHudHeight = 0.0;
      _sliderReservedHeight = 0.0;
      _sliderTopY = viewportOrigin.dy + viewportSize.height;
      _judgeY = viewportOrigin.dy + _vJudgeTarget * viewportSize.height;
      _vanishingY = viewportOrigin.dy + _vFarTarget * viewportSize.height;
      _highwaySpanY = math.max(1.0, _judgeY - _vanishingY);
      _bottomWidthRatio = _fxEff / zcJudgeOrbital;
      _topWidthRatio = _fxEff / _zcFarEff;
      _deckBottomZNorm = _safeNearClip;

      final vCov = _vFarRaw + this.trackCoverRatio * (vJudge - _vFarRaw);
      _coverBottomY = viewportOrigin.dy + vCov * viewportSize.height;
      _zCover = this.trackCoverRatio <= 1e-6
          ? zFar
          : (_camZFromRawV(vCov) / _depthCompression).clamp(0.0, zFar);
      _maxVisibleZ = (_zCover / zFar).clamp(0.0, 1.0);
    } else {
      final safeW = math.max(1.0, viewportSize.width);
      final safeH = math.max(1.0, viewportSize.height);

      // Exact 1:1 horizontal span matching GroundSliderWidget active 16-lane track
      // (after subtracting left/right Air bezels) whenever
      // `highwayWidthRatio == sliderWidthRatio`, invariant across ALL tilt angles!
      final bounds = ChuniLayoutMath.resolveHorizontalTrackBounds(
        viewportWidth: safeW,
        widthRatio: _highwayWidthRatio,
        originX: viewportOrigin.dx,
      );
      _bottomWidthRatio = bounds.trackWidth / safeW;
      _fxEff = _bottomWidthRatio * zcJudgeOrbital;
      _topWidthRatio = _bottomWidthRatio * (zcJudgeOrbital / _zcFarEff);

      final rawTopHudH = (topHudHeight != null && topHudHeight.isFinite)
          ? math.max(0.0, topHudHeight)
          : ChuniLayoutMath.resolveTopHudHeight(safeW);
      _topHudHeight = rawTopHudH.clamp(0.0, safeH * 0.45).toDouble();
      final flushHorizonY = viewportOrigin.dy +
          _topHudHeight +
          ChuniLayoutMath.horizonTopHudGapPx;

      if (_hiddenTouchpadMode) {
        // Hidden immersive touchpad occupies 0px vertical space: the 3D stage
        // fills 100% height and the judgment line sits at `hiddenTouchpadJudgeLineBottomRatio`
        // above the bottom edge, while guaranteeing safe track clearance below top HUD.
        _sliderReservedHeight = 0.0;
        _sliderTopY = viewportOrigin.dy + safeH;
        final rawJudgeY =
            viewportOrigin.dy + safeH * (1.0 - _hiddenTouchpadJudgeLineBottomRatio);
        final minAllowedJudgeY = math.min(
          viewportOrigin.dy + safeH - 4.0,
          math.min(flushHorizonY + 48.0, viewportOrigin.dy + safeH * 0.55),
        );
        _judgeY = rawJudgeY
            .clamp(minAllowedJudgeY, viewportOrigin.dy + safeH - 4.0)
            .toDouble();
      } else {
        // Dock judgeY flush right above GroundSliderWidget's top golden LED bezel
        // at ANY `sliderHeightRatio` (0.16..0.44), and scale horizon reach by
        // `highwayHeightRatio` (0.65..1.15).
        final sliderH =
            ChuniLayoutMath.resolveSliderHeight(safeH, _sliderHeightRatio);
        _sliderReservedHeight = sliderH;
        _sliderTopY = viewportOrigin.dy + safeH - sliderH;
        final judgeGapPx = (sliderH * 0.025).clamp(4.0, 8.0);
        _judgeY = _sliderTopY - judgeGapPx;
      }

      // When `highwayHeightRatio == 1.0` and `trackCoverRatio == 0.0`, place the
      // 3D far horizon (`z = 1.0`) flush against the compact Top HUD bottom edge
      // (`topHudBottom + 2.0px`), reclaiming 100% of vertical headroom!
      // Lowering `highwayHeightRatio < 1.0` shifts the horizon proportionally
      // downward; raising `highwayHeightRatio > 1.0` extends upward toward the
      // top edge while staying finite and inside the viewport.
      final safeFlushHorizonY = math.min(flushHorizonY, _judgeY - 24.0);
      final baseSpanY = math.max(24.0, _judgeY - safeFlushHorizonY);
      final minVanishingY = viewportOrigin.dy +
          math.min(16.0, math.max(0.0, _topHudHeight * 0.25));
      final maxSpanY = math.max(24.0, _judgeY - minVanishingY);
      final minSpanY = math.min(maxSpanY, math.max(24.0, safeH * 0.18));
      _highwaySpanY =
          (baseSpanY * _highwayHeightRatio).clamp(minSpanY, maxSpanY).toDouble();
      _vanishingY = _judgeY - _highwaySpanY;

      _vJudgeTarget = (_judgeY - viewportOrigin.dy) / safeH;
      _vFarTarget = (_vanishingY - viewportOrigin.dy) / safeH;
      _yScale = (_vJudgeTarget - _vFarTarget) /
          math.max(1e-4, vJudge - _vFarRaw);

      if (_hiddenTouchpadMode) {
        // Analytically invert screen bottom (`v = 1.0`) onto the 3D ground plane
        // so the highway deck, golden side rails, and 16 lane dividers extend
        // smoothly past the judgment line all the way to the screen bottom!
        final rawVBottom =
            vJudge - (_vJudgeTarget - 1.0) / math.max(1e-4, _yScale);
        final rawZCamBottom = _camZFromRawV(rawVBottom);
        final minSafeZCam =
            ((zNearCamera + 0.15) - _camHeight * _sinTheta) / _cosTheta -
                _camBack;
        final safeZCamBottom = math.max(rawZCamBottom, minSafeZCam);
        final computedBottomZNorm = (safeZCamBottom / _depthCompression) / zFar;
        _deckBottomZNorm = computedBottomZNorm.isFinite
            ? math.min(_safeNearClip, computedBottomZNorm)
            : _safeNearClip;
      } else {
        _deckBottomZNorm = _safeNearClip;
      }

      final vCovScreen =
          _vFarTarget + this.trackCoverRatio * (_vJudgeTarget - _vFarTarget);
      _coverBottomY = viewportOrigin.dy + vCovScreen * safeH;
      final vCovRaw = _vFarRaw + this.trackCoverRatio * (vJudge - _vFarRaw);
      _zCover = this.trackCoverRatio <= 1e-6
          ? zFar
          : (_camZFromRawV(vCovRaw) / _depthCompression).clamp(0.0, zFar);
      _maxVisibleZ = (_zCover / zFar).clamp(0.0, 1.0);
    }
  }

  /// Creates a slider-docked, 1:1 lane-aligned [HighwayProjection] directly
  /// from [GameplaySettings].
  factory HighwayProjection.fromSettings({
    required Size viewportSize,
    required GameplaySettings settings,
    Offset viewportOrigin = Offset.zero,
    double? topHudHeight,
  }) {
    return HighwayProjection(
      viewportSize: viewportSize,
      noteSpeed: settings.noteSpeed,
      trackCoverRatio: settings.trackCoverRatio,
      viewportOrigin: viewportOrigin,
      sliderHeightRatio: settings.sliderHeightRatio,
      highwayWidthRatio: settings.highwayWidthRatio,
      highwayHeightRatio: settings.highwayHeightRatio,
      highwayTiltAngle: settings.highwayTiltAngle,
      topHudHeight: topHudHeight,
      hiddenTouchpadMode: settings.hiddenTouchpadMode,
      hiddenTouchpadJudgeLineBottomRatio:
          settings.hiddenTouchpadJudgeLineBottomRatio,
    );
  }

  /// Authentic SEGA CHUNITHM (`nf_gamecamera.afb` / `chusanApp.exe`) camera &
  /// frustum invariants normalized by half-track width `32.0`
  /// (`specs/authentic_highway_tilt.md` §3.2).
  static const int laneCount = 16;
  static const double authenticFovYDeg = 27.5;
  static const double authenticFovYRad = authenticFovYDeg * math.pi / 180.0;
  static final double authenticFy = 1.0 / math.tan(authenticFovYRad * 0.5);

  static const double _arcH = 57.0 / 32.0; // 1.78125
  static const double _arcD = 109.0 / 32.0; // 3.40625
  static const double _arcL = (460.0 - 65.0) / 32.0; // 12.34375
  static final double _arcRadius =
      math.sqrt(_arcH * _arcH + _arcD * _arcD); // 3.8438818

  static final double authenticPitchRad =
      math.atan2(54.0, 190.5); // 0.2762185 rad (15.826154°)
  static const double authenticPitchDeg =
      ChuniLayoutMath.authenticHighwayTiltAngle;

  static const double camHeight = _arcH;
  static const double camBack = _arcD;
  static final double pitchRad = authenticPitchRad;
  static const double fovYRad = authenticFovYRad;
  static final double sinTheta = math.sin(authenticPitchRad); // 0.2727229
  static final double cosTheta = math.cos(authenticPitchRad); // 0.9620926
  static final double fy = authenticFy; // 4.0866627
  static const double zJudge = 0.0;
  static const double zFar = 12.0;
  static const double zNearCamera = 0.3500;

  /// Base visible lookahead window at speed 1.0 (`T_vis(V) = 4500 / V` ms;
  /// at default speed 7.5 -> 600ms, matching `specs/highway_3d_sync.md` 2.2).
  static const double baseApproachMsAtSpeed1 = 4500.0;

  /// Precomputed authentic arcade judge-line & far-horizon camera parameters.
  static final double zcJudge = _arcH * sinTheta + _arcD * cosTheta; // 3.7629241
  static final double ycJudge = -_arcH * cosTheta + _arcD * sinTheta; // -0.7847248
  static final double refVJudge =
      0.5 - 0.5 * fy * ycJudge / zcJudge; // 0.9261188
  static final double vJudge = refVJudge;

  static final double zcFar =
      _arcH * sinTheta + (_arcL + _arcD) * cosTheta; // 15.638834
  static final double ycFar = -_arcH * cosTheta + (_arcL + _arcD) * sinTheta;
  static final double refVFar = 0.5 - 0.5 * fy * ycFar / zcFar; // 0.1627049
  static final double vFar = refVFar;

  /// Constant angular offsets of judge-ray & far-ray relative to optical axis.
  static final double _angJudgeRel = math.atan((2.0 * refVJudge - 1.0) / fy);
  static final double _angFarRel = math.atan((2.0 * refVFar - 1.0) / fy);

  /// Orbital invariants: strictly constant across every tilt angle `theta`.
  static final double zcJudgeOrbital = _arcRadius * math.cos(_angJudgeRel);
  static final double ycJudgeOrbital = -_arcRadius * math.sin(_angJudgeRel);

  static final double _zCamBotArc =
      _arcH / math.tan(authenticPitchRad + authenticFovYRad * 0.5) - _arcD;
  static final double zBot = _zCamBotArc / (_arcL / zFar); // -0.260053
  static final double fx =
      _arcH * sinTheta + (_zCamBotArc + _arcD) * cosTheta; // 3.505543

  /// Normalized bottom-width and top-width ratios for UI reference.
  static final double judgeWidthRatio = fx / zcJudge;
  static final double farWidthRatio = fx / zcFar;

  final Size viewportSize;
  final Offset viewportOrigin;
  final double noteSpeed;
  final double trackCoverRatio;
  final double highwayTiltAngle;
  final bool _isLayoutDocked;
  final bool _hiddenTouchpadMode;
  final double _hiddenTouchpadJudgeLineBottomRatio;
  final double _sliderHeightRatio;
  final double _highwayWidthRatio;
  final double _highwayHeightRatio;

  late final double _effectiveTiltAngleDeg;
  late final double _sinTheta;
  late final double _cosTheta;
  late final double _camHeight;
  late final double _camBack;
  late final double _lCam;
  late final double _visibleDurationMs;
  late final double _kz;
  late final double _depthCompression;
  late final double _zcFarEff;
  late final double _vFarRaw;
  late final double _fxEff;
  late final double _yScale;
  late final double _vJudgeTarget;
  late final double _vFarTarget;
  late final double _topHudHeight;
  late final double _sliderReservedHeight;
  late final double _sliderTopY;
  late final double _judgeY;
  late final double _vanishingY;
  late final double _highwaySpanY;
  late final double _centerX;
  late final double _coverBottomY;
  late final double _zCover;
  late final double _maxVisibleZ;
  late final double _safeNearClip;
  late final double _deckBottomZNorm;
  late final double _bottomWidthRatio;
  late final double _topWidthRatio;

  double get visibleDurationMs => _visibleDurationMs;
  double get kz => _kz;
  double get judgeY => _judgeY;
  double get vanishingY => _vanishingY;
  double get highwaySpanY => _highwaySpanY;
  double get centerX => _centerX;
  double get coverBottomY => _coverBottomY;
  double get topHudHeight => _topHudHeight;
  double get topHudBottomY => viewportOrigin.dy + _topHudHeight;
  double get sliderReservedHeight => _sliderReservedHeight;
  double get sliderTopY => _sliderTopY;
  bool get isLayoutDocked => _isLayoutDocked;
  bool get isHiddenTouchpadMode => _hiddenTouchpadMode;
  double get hiddenTouchpadJudgeLineBottomRatio =>
      _hiddenTouchpadJudgeLineBottomRatio;
  double get sliderHeightRatio => _sliderHeightRatio;
  double get highwayWidthRatio => _highwayWidthRatio;
  double get highwayHeightRatio => _highwayHeightRatio;
  double get effectiveTiltAngleDeg => _effectiveTiltAngleDeg;
  double get cameraHeight => _camHeight;
  double get cameraBack => _camBack;
  double get cameraSinTheta => _sinTheta;
  double get cameraCosTheta => _cosTheta;
  double get cameraFx => _fxEff;
  double get cameraFy => fy * _yScale;
  double get cameraZFar => _lCam;
  double get cameraZCover => _zCover * _depthCompression;

  /// Exact 3D world depth clip plane `Z_cover(trackCoverRatio)` in `[0, zFar]`.
  double get zCover => _zCover;

  /// Normalized `zCover / zFar` in `[0.0, 1.0]`.
  double get maxVisibleZ => _maxVisibleZ;

  /// Normalized bottom-edge clip `zBot / zFar`.
  double get safeNearClip => _safeNearClip;

  /// Normalized bottom depth of the 3D highway deck surface (`safeNearClip` in
  /// classic docked mode; extends past the judgment line to `v = 1.0` at screen
  /// bottom in hidden immersive touchpad mode).
  double get deckBottomZNorm => _deckBottomZNorm;

  /// Perspective ratio `farWidth / judgeWidth` (`~0.2406` at authentic `15.8°`).
  double get perspectiveRatio => zcJudgeOrbital / _zcFarEff;

  /// Depth compression ratio `gamma = zcFar / zcJudge = 1 / perspectiveRatio`
  /// (`~4.156` at authentic `15.8°`, giving `gamma^2 ≈ 17.27x` acceleration).
  double get depthRatio => _zcFarEff / zcJudgeOrbital;

  double get vanishingYRatio => _vFarTarget;
  double get judgeYRatio => _vJudgeTarget;
  double get topWidthRatio => _topWidthRatio;
  double get bottomWidthRatio => _bottomWidthRatio;

  /// Maps continuous lane coordinate `[0..16]` to normalized world `X in [-1..+1]`.
  static double laneToWorldX(double lane) => (lane - 8.0) / 8.0;

  /// Collapses canonical 32-bit `sliderMask32` (`k = 2 * lane + row`) into a
  /// 16-bit per-lane pressed mask (`bit i = lane i pressed on either row`).
  static int laneMask16FromSlider32(int sliderMask32) {
    int mask16 = 0;
    for (int lane = 0; lane < laneCount; lane++) {
      if (((sliderMask32 >>> (lane * 2)) & 0x3) != 0) {
        mask16 |= (1 << lane);
      }
    }
    return mask16;
  }

  /// Converts Soflan relative visual distance (ms) to 3D world depth `Z`.
  double visualMsToWorldZ(double visualDeltaMs) => visualDeltaMs * _kz;

  /// Converts Soflan relative visual distance (ms) to normalized depth `zNorm = Z / zFar`.
  double visualMsToZ(double visualDeltaMs) =>
      visualDeltaMs / _visibleDurationMs;

  /// Converts normalized depth `zNorm` (`0 = judge, 1 = far`) to world depth `Z`.
  static double normToWorldZ(double zNorm) => zNorm * zFar;

  /// Converts world depth `Z` to normalized depth `zNorm = Z / zFar`.
  static double worldZToNorm(double worldZ) => worldZ / zFar;

  /// Camera-space `(xc, yc, zc)` for world point `(X, Y, Z)`.
  static (double xc, double yc, double zc) worldToCamera(
    double worldX,
    double worldY,
    double worldZ,
  ) {
    final yc = (worldY - camHeight) * cosTheta + (worldZ + camBack) * sinTheta;
    final zc = (camHeight - worldY) * sinTheta + (worldZ + camBack) * cosTheta;
    return (worldX, yc, zc);
  }

  /// Exact 3D Sutherland-Hodgman near-plane clip in camera space (`z_c >= zNearCamera`).
  ///
  /// Returns `null` if both endpoints lie behind `zNearCamera`.
  static ClippedCameraSegment? clipCameraSegment({
    required double xc0,
    required double yc0,
    required double zc0,
    required double xc1,
    required double yc1,
    required double zc1,
  }) {
    if (zc0 < zNearCamera && zc1 < zNearCamera) return null;
    double ax = xc0, ay = yc0, az = zc0;
    double bx = xc1, by = yc1, bz = zc1;

    if (az < zNearCamera) {
      final t = (zNearCamera - az) / (bz - az);
      ax = ax + (bx - ax) * t;
      ay = ay + (by - ay) * t;
      az = zNearCamera;
    } else if (bz < zNearCamera) {
      final t = (zNearCamera - az) / (bz - az);
      bx = ax + (bx - ax) * t;
      by = ay + (by - ay) * t;
      bz = zNearCamera;
    }

    return ClippedCameraSegment(
      xc0: ax,
      yc0: ay,
      zc0: az,
      xc1: bx,
      yc1: by,
      zc1: bz,
    );
  }

  /// Exact analytical inverse ground projection for default arcade camera.
  static double worldZFromV(double v) {
    final eta = (1.0 - 2.0 * v) / fy;
    final denom = math.max(1e-4, sinTheta - eta * cosTheta);
    return camHeight * (cosTheta + eta * sinTheta) / denom - camBack;
  }

  /// Instance analytical inverse ground projection for the current tilt angle.
  double _camZFromRawV(double rawV) {
    final eta = (1.0 - 2.0 * rawV) / fy;
    final denom = math.max(1e-4, _sinTheta - eta * _cosTheta);
    return _camHeight * (_cosTheta + eta * _sinTheta) / denom - _camBack;
  }

  /// Exact inverse of [screenYAtZ]: recovers normalized `zNorm = Z / zFar` from screen Y.
  double zFromScreenY(double screenY) {
    final vScreen =
        (screenY - viewportOrigin.dy) / math.max(1.0, viewportSize.height);
    final rawV = vJudge - (_vJudgeTarget - vScreen) / math.max(1e-4, _yScale);
    final zCam = _camZFromRawV(rawV);
    return (zCam / _depthCompression) / zFar;
  }

  /// Projects an arbitrary 3D world point `(worldX, worldY, worldZ)` to screen coordinates.
  ProjectedPoint projectWorld3D(double worldX, double worldY, double worldZ) {
    final zCam = worldZ * _depthCompression;
    final yc =
        (worldY - _camHeight) * _cosTheta + (zCam + _camBack) * _sinTheta;
    final rawZc =
        (_camHeight - worldY) * _sinTheta + (zCam + _camBack) * _cosTheta;
    final zc = math.max(rawZc, zNearCamera);
    final q = 1.0 / zc;
    final u = 0.5 + 0.5 * _fxEff * worldX * q;
    final rawV = 0.5 - 0.5 * fy * yc * q;
    final v = _vJudgeTarget - _yScale * (vJudge - rawV);
    return ProjectedPoint(
      x: viewportOrigin.dx + u * viewportSize.width,
      y: viewportOrigin.dy + v * viewportSize.height,
      u: u,
      v: v,
      scale: zcJudgeOrbital * q,
      zNorm: worldZ / zFar,
      worldZ: worldZ,
      cameraZ: zc,
    );
  }

  /// Perspective scale factor `s(zNorm) = zcJudge / zc(0, 0, zNorm * zFar)`.
  /// `s(0.0) == 1.0` at judgment line, `s(1.0) == perspectiveRatio` at horizon.
  double scaleAtZ(double zNorm) {
    final zCam = math.max(zNorm * zFar, zBot) * _depthCompression;
    final zc = math.max(
      _camHeight * _sinTheta + (zCam + _camBack) * _cosTheta,
      zNearCamera,
    );
    return zcJudgeOrbital / zc;
  }

  /// Screen Y coordinate for ground point at normalized depth `zNorm`.
  double screenYAtZ(double zNorm) {
    final worldZ = math.max(zNorm * zFar, zBot);
    return projectWorld3D(0.0, 0.0, worldZ).y;
  }

  /// Screen X coordinate for ground point `(lane, zNorm)`.
  double screenXAt(double lane, double zNorm) {
    final worldZ = math.max(zNorm * zFar, zBot);
    return projectWorld3D(laneToWorldX(lane), 0.0, worldZ).x;
  }

  /// Exact screen X coordinate of the left boundary of [lane] (`0..16`) at
  /// normalized depth [zNorm] (defaults to `0.0`, the judgment line).
  ///
  /// When docked (`HighwayProjection.fromSettings`) with
  /// `highwayWidthRatio == sliderWidthRatio`, `laneLeftX(i)` at `zNorm = 0.0`
  /// equals `GroundSliderWidget.laneDividerX(..., i)` to sub-pixel precision.
  double laneLeftX(num lane, {double zNorm = 0.0}) =>
      screenXAt(lane.toDouble(), zNorm);

  /// Exact screen X coordinate of the right boundary of [lane] at [zNorm].
  double laneRightX(num lane, {double zNorm = 0.0}) =>
      screenXAt(lane.toDouble() + 1.0, zNorm);

  /// Exact screen X coordinate of the center of [lane] at [zNorm].
  double laneCenterX(num lane, {double zNorm = 0.0}) =>
      screenXAt(lane.toDouble() + 0.5, zNorm);

  /// Projects a ground point `(lane, zNorm)` onto screen coordinates.
  ProjectedPoint projectGround(double lane, double zNorm) {
    final worldZ = math.max(zNorm * zFar, zBot);
    return projectWorld3D(laneToWorldX(lane), 0.0, worldZ);
  }

  /// Projects a 3D highway deck / rail / lane-divider point `(lane, zNorm)`
  /// down to [deckBottomZNorm], allowing smooth perspective continuation past
  /// the judgment line to the bottom edge of the screen in hidden touchpad mode
  /// while staying bit-identical to [projectGround] in classic slider mode.
  ProjectedPoint projectDeckGround(double lane, double zNorm) {
    final minWorldZ = math.min(zBot, _deckBottomZNorm * zFar);
    final worldZ = math.max(zNorm * zFar, minWorldZ);
    return projectWorld3D(laneToWorldX(lane), 0.0, worldZ);
  }

  /// Projects an elevated 3D Air point `(lane, zNorm, heightUnits)` using
  /// true 3D camera height `Y = 0.30 * heightUnits` (`specs/highway_3d_sync.md` 1.1).
  ProjectedPoint projectAir(
    double lane,
    double zNorm, {
    double heightUnits = 1.0,
  }) {
    final worldZ = math.max(zNorm * zFar, zBot);
    return projectWorld3D(laneToWorldX(lane), 0.30 * heightUnits, worldZ);
  }

  /// Returns whether a note at normalized depth `zNorm` lies inside the visible
  /// 3D world frustum `[safeNearClip, maxVisibleZ]`.
  bool isZVisible(double zNorm, {bool ignoreTrackCover = false}) {
    final zMax = ignoreTrackCover ? 1.0 : _maxVisibleZ;
    return zNorm >= _safeNearClip && zNorm <= zMax;
  }

  /// Returns whether a note at 3D world depth `worldZ` lies inside `[zBot, zCover]`.
  bool isWorldZVisible(double worldZ, {bool ignoreTrackCover = false}) {
    final hi = ignoreTrackCover ? zFar : _zCover;
    return worldZ >= zBot && worldZ <= hi;
  }

  /// Clips a depth segment `(z0, lane0, width0) -> (z1, lane1, width1)` in
  /// normalized depth space against `[minZ, maxZ]` (defaults to `[safeNearClip, maxVisibleZ]`).
  ///
  /// Handles both forward (`z0 <= z1`) and reverse Soflan (`z0 > z1`) segments cleanly.
  ClippedDepthSegment? clipSegment({
    required double z0,
    required double lane0,
    required double width0,
    required double z1,
    required double lane1,
    required double width1,
    double? minZ,
    double? maxZ,
  }) {
    final lo = minZ ?? _safeNearClip;
    final hi = maxZ ?? _maxVisibleZ;
    if (lo > hi) return null;

    if ((z0 < lo && z1 < lo) || (z0 > hi && z1 > hi)) {
      return null;
    }

    final dz = z1 - z0;
    if (dz.abs() < 1e-9) {
      if (z0 < lo || z0 > hi) return null;
      return ClippedDepthSegment(
        z0: z0,
        lane0: lane0,
        width0: width0,
        z1: z1,
        lane1: lane1,
        width1: width1,
      );
    }

    double tMin = 0.0;
    double tMax = 1.0;

    final tLo = (lo - z0) / dz;
    final tHi = (hi - z0) / dz;

    if (dz > 0) {
      if (tLo > tMin) tMin = tLo;
      if (tHi < tMax) tMax = tHi;
    } else {
      if (tHi > tMin) tMin = tHi;
      if (tLo < tMax) tMax = tLo;
    }

    if (tMin > tMax) return null;

    return ClippedDepthSegment(
      z0: z0 + dz * tMin,
      lane0: lane0 + (lane1 - lane0) * tMin,
      width0: width0 + (width1 - width0) * tMin,
      z1: z0 + dz * tMax,
      lane1: lane0 + (lane1 - lane0) * tMax,
      width1: width0 + (width1 - width0) * tMax,
    );
  }

  /// Perspective-affine error bound subdivision count (`specs/highway_3d_sync.md` 2.5):
  /// ensures adjacent micro-quad camera depth ratio `rho <= 1.12` (UV error < 0.08%).
  int perspectiveSubdivisions(double zNorm0, double zNorm1) {
    final zCam0 = math.max(zNorm0 * zFar, zBot) * _depthCompression;
    final zCam1 = math.max(zNorm1 * zFar, zBot) * _depthCompression;
    final zc0 = math.max(
      _camHeight * _sinTheta + (zCam0 + _camBack) * _cosTheta,
      zNearCamera,
    );
    final zc1 = math.max(
      _camHeight * _sinTheta + (zCam1 + _camBack) * _cosTheta,
      zNearCamera,
    );
    final rho = math.max(zc0, zc1) / math.max(1e-4, math.min(zc0, zc1));
    if (rho <= 1.12) return 1;
    if (rho <= 1.25) return 2;
    return 4;
  }

  /// Half-thickness in pixels for a note bar at normalized depth `zNorm`.
  double noteHalfThicknessPx(double zNorm, {double baseThicknessPx = 7.5}) {
    return math.max(1.2, baseThicknessPx * scaleAtZ(zNorm));
  }
}
