import 'dart:math' as math;

import '../core_types/interfaces.dart';
import '../core_types/models.dart';

/// Timing windows (in milliseconds) for Chunithm-style judgement.
///
/// Defaults match standard 60fps frame timings from `JudgeTiming.ini`:
/// - JUSTICE CRITICAL: ±33.33ms (2 frames)
/// - JUSTICE:          ±66.67ms (4 frames)
/// - ATTACK:          ±100.00ms (6 frames)
/// - MISS:            ±133.33ms (8 frames)
/// - ExTAP (authentic arcade — "黄键碰到就 JC", ONLY JC or MISS):
///   * Hit window:        [-exTapMs, +exTapMs] (default ±100.0ms / ±6 frames)
///   * Fresh tap / lateral slide-in anywhere in [-exTapMs, +exTapMs] -> JC (deltaMs = 0.0, NO FAST/LATE)
///   * Already-held / sliding-over contact at judge line [-16.67ms, +exTapMs] -> JC (deltaMs = 0.0)
///   * Untouched timeout: > +exTapMs -> MISS (NEVER JUSTICE, NEVER ATTACK)
/// - FLICK (authentic arcade — NO FAST EVER, early entry forgiven):
///   * Early contact/slide: -116.67ms..0ms (7 frames) -> JC (deltaMs clamped to 0.0)
///   * Late JC:             0ms..+66.67ms (4 frames) -> JC (deltaMs >= 0.0)
///   * Late JUSTICE:        +66.67ms..+100.0ms (6 frames) -> LATE JUSTICE
///   * Late ATTACK:         +100.0ms..+133.33ms (8 frames) -> LATE ATTACK
///   * Tap-only timeout:    > +133.33ms -> LATE ATTACK (never JUSTICE, never FAST)
///   * Untouched timeout:   > +133.33ms -> MISS
class JudgeTimingConfig {
  const JudgeTimingConfig({
    this.jcMs = 33.333,
    this.jMs = 66.667,
    this.aMs = 100.0,
    this.mMs = 133.333,
    this.exTapMs = 100.0,
    this.flickEarlyMs = 116.667,
    this.flickJcMs = 66.667,
    this.flickJMs = 100.0,
    this.flickAMs = 133.333,
    this.airJcMs = 83.333,
    this.airJMs = 116.667,
    this.airAMs = 150.0,
    this.mineBeforeMs = 16.667,
    this.mineAfterMs = 33.333,
    this.holdGraceMs = 150.0,
    this.judgeOffsetMs = 0.0,
    this.autoPlay = false,
  });

  final double jcMs;
  final double jMs;
  final double aMs;
  final double mMs;
  final double exTapMs;
  final double flickEarlyMs;
  final double flickJcMs;
  final double flickJMs;
  final double flickAMs;
  final double airJcMs;
  final double airJMs;
  final double airAMs;
  final double mineBeforeMs;
  final double mineAfterMs;
  final double holdGraceMs;
  final double judgeOffsetMs;
  final bool autoPlay;

  static const double _msPerFrame = 1000.0 / 60.0;

  /// Parses timing windows from a plaintext `JudgeTiming.ini` file.
  factory JudgeTimingConfig.fromIni(
    String iniContent, {
    bool hardMode = false,
    double judgeOffsetMs = 0.0,
    bool autoPlay = false,
  }) {
    final sections = <String, Map<String, double>>{};
    String currentSection = '';
    for (final rawLine in iniContent.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith(';') || line.startsWith('#')) {
        continue;
      }
      if (line.startsWith('[') && line.endsWith(']')) {
        currentSection = line.substring(1, line.length - 1).trim().toUpperCase();
        sections.putIfAbsent(currentSection, () => <String, double>{});
        continue;
      }
      final eq = line.indexOf('=');
      if (eq > 0 && currentSection.isNotEmpty) {
        final key = line.substring(0, eq).trim().toUpperCase();
        final val = double.tryParse(line.substring(eq + 1).trim());
        if (val != null) {
          sections[currentSection]![key] = val;
        }
      }
    }

    final tapSec = sections[hardMode ? 'TAP.HARD' : 'TAP.EASY'] ?? sections['TAP.EASY'] ?? const {};
    final extSec = sections[hardMode ? 'EXT.HARD' : 'EXT.EASY'] ?? sections['EXT.EASY'] ?? const {};
    final flickSec = sections['FLICK.SLASH'] ?? const {};
    final airSec = sections['AIR.TAPUP'] ?? const {};
    final mineSec = sections['MINE'] ?? const {};
    final offsetSec = sections['OFFSET'] ?? const {};

    double framesToMs(Map<String, double> s, String key, double fallbackMs) {
      final v = s[key];
      if (v == null || v == 0) return fallbackMs;
      return v.abs() * _msPerFrame;
    }

    final jc = framesToMs(tapSec, 'LATE_JCR', 33.333);
    final j = framesToMs(tapSec, 'LATE_JUS', 66.667);
    final a = framesToMs(tapSec, 'LATE_ATK', 100.0);
    final mRaw = framesToMs(tapSec, 'LATE_MIS', 133.333);
    final m = math.max(mRaw, a + 33.333);

    final ex = framesToMs(extSec, 'LATE_JCR', a);
    final flickEarly = framesToMs(flickSec, 'FAST_ATK', 116.667);
    final flickJc = framesToMs(flickSec, 'LATE_JCR', 66.667);
    final flickJ = math.max(framesToMs(flickSec, 'LATE_JUS', 100.0), flickJc);
    final flickA = math.max(framesToMs(flickSec, 'LATE_ATK', 133.333), flickJ);

    final airJc = math.max(framesToMs(airSec, 'LATE_JCR', 100.0), 83.333);
    final airJ = math.max(framesToMs(airSec, 'LATE_JUS', 150.0), airJc + 33.333);
    final airA = math.max(framesToMs(airSec, 'LATE_ATK', 200.0), airJ + 33.333);

    final mineIn = framesToMs(mineSec, 'IN', 16.667);
    final mineOut = framesToMs(mineSec, 'OUT', 33.333);
    final iniJudgeOffset = (offsetSec['JUDGE'] ?? 0.0) * _msPerFrame;

    return JudgeTimingConfig(
      jcMs: jc,
      jMs: j,
      aMs: a,
      mMs: m,
      exTapMs: ex,
      flickEarlyMs: flickEarly,
      flickJcMs: flickJc,
      flickJMs: flickJ,
      flickAMs: flickA,
      airJcMs: airJc,
      airJMs: airJ,
      airAMs: airA,
      mineBeforeMs: mineIn,
      mineAfterMs: mineOut,
      judgeOffsetMs: judgeOffsetMs + iniJudgeOffset,
      autoPlay: autoPlay,
    );
  }

  factory JudgeTimingConfig.fromMap(
    Map<String, dynamic>? cfg, {
    JudgeTimingConfig base = const JudgeTimingConfig(),
  }) {
    if (cfg == null) return base;
    double readNum(String k1, String k2, double fallback) {
      final v = cfg[k1] ?? cfg[k2];
      return v is num ? v.toDouble() : fallback;
    }

    final resolvedAMs = readNum('aMs', 'a_ms', base.aMs);
    final hasExplicitAMs = cfg.containsKey('aMs') || cfg.containsKey('a_ms');

    return JudgeTimingConfig(
      jcMs: readNum('jcMs', 'jc_ms', base.jcMs),
      jMs: readNum('jMs', 'j_ms', base.jMs),
      aMs: resolvedAMs,
      mMs: readNum('mMs', 'm_ms', base.mMs),
      exTapMs: readNum(
        'exTapMs',
        'ex_tap_ms',
        hasExplicitAMs ? resolvedAMs : base.exTapMs,
      ),
      flickEarlyMs: readNum('flickEarlyMs', 'flick_early_ms', base.flickEarlyMs),
      flickJcMs: readNum('flickJcMs', 'flick_jc_ms', base.flickJcMs),
      flickJMs: readNum('flickJMs', 'flick_j_ms', base.flickJMs),
      flickAMs: readNum('flickAMs', 'flick_a_ms', base.flickAMs),
      airJcMs: readNum('airJcMs', 'air_jc_ms', base.airJcMs),
      airJMs: readNum('airJMs', 'air_j_ms', base.airJMs),
      airAMs: readNum('airAMs', 'air_a_ms', base.airAMs),
      mineBeforeMs: readNum('mineBeforeMs', 'mine_before_ms', base.mineBeforeMs),
      mineAfterMs: readNum('mineAfterMs', 'mine_after_ms', base.mineAfterMs),
      holdGraceMs: readNum('holdGraceMs', 'hold_grace_ms', base.holdGraceMs),
      judgeOffsetMs: readNum('judgeOffsetMs', 'judge_offset_ms', base.judgeOffsetMs),
      autoPlay: (cfg['autoPlay'] ?? cfg['auto_play'] ?? base.autoPlay) as bool,
    );
  }
}

enum _NoteRunState {
  pending,
  active,
  completed,
}

class _NoteTracker {
  _NoteTracker(this.note)
      : sustainTicks = DartJudgeSession.extractSustainTicks(note),
        hasSustainBody = DartJudgeSession.hasSustainBody(note);

  final ChartNote note;
  final List<double> sustainTicks;
  final bool hasSustainBody;
  _NoteRunState state = _NoteRunState.pending;
  int nextTickIndex = 0;
  double lastHeldMs = -1e9;
  bool isCurrentlyHeld = false;
  bool flickTouched = false;
  int flickInitialLaneMask16 = 0;
  int flickInitialMask = 0;
  double flickTouchDeltaMs = 0.0;
}

/// Clean-room pure Dart real-time judgement state machine.
///
/// Implements exact 1,010,000-point Chunithm scoring:
/// - JC = 1.01 weight, J = 1.00 weight, A = 0.50 weight, M = 0.00 weight
/// - `score = round((earnedWeight / totalUnits) * 1,000,000)` -> max 1,010,000.
class DartJudgeSession implements ChuniJudgeSession {
  DartJudgeSession({
    required this.chart,
    this.config = const JudgeTimingConfig(),
  }) : _trackers = chart.notes.map(_NoteTracker.new).toList() {
    int units = 0;
    for (final tracker in _trackers) {
      final n = tracker.note;
      if (n.type == NoteType.damage) continue;
      if (_isSustainedNote(n.type)) {
        units += 1 + tracker.sustainTicks.length;
        if (n.type != NoteType.airHold && tracker.hasSustainBody) {
          final (tailLane, tailWidth) = sampleNoteLaneWidth(n, n.effectiveEndMs);
          _holdSlideTails.add((
            endMs: n.effectiveEndMs,
            exactLaneMask16: laneRangeMask16(tailLane, tailWidth, expand: 0),
          ));
        }
      } else {
        units += 1;
      }
    }
    _totalUnits = math.max(1, units);
  }

  final CompiledChart chart;
  final JudgeTimingConfig config;
  final List<_NoteTracker> _trackers;

  late final int _totalUnits;

  int _judgedUnits = 0;
  double _earnedWeight = 0.0;
  int _combo = 0;
  int _maxCombo = 0;
  int _jc = 0;
  int _j = 0;
  int _a = 0;
  int _m = 0;
  int _fastCount = 0;
  int _lateCount = 0;
  double _gaugeRatio = 0.0;
  bool _isFullCombo = true;
  bool _isAllJustice = true;
  final List<double> _deltaHistoryMs = <double>[];
  final Set<int> _activeNoteIds = <int>{};
  final Set<int> _completedNoteIds = <int>{};

  int _prevSliderMask32 = 0;
  int _prevLaneMask16 = 0;
  int _prevAirMask6 = 0;
  int _prevAirMotion = 0;
  double _lastNowMs = 0.0;
  bool _disposed = false;

  /// Authentic CHUNITHM arcade post-hit same/neighbor-lane early-Attack lockout (~4 frames).
  static const double postHitEarlyAttackLockoutMs = 66.67;

  /// Post-Hold/Slide release immunity window against Damage/Mine notes (50ms).
  static const double minePostHoldImmunityMs = 50.0;

  final List<double> _lastJudgedTimeByLane = List<double>.filled(16, -1e9);
  final List<double> _lastJudgedNoteTimeByLane = List<double>.filled(16, -1e9);
  final List<({double endMs, int exactLaneMask16})> _holdSlideTails =
      <({double endMs, int exactLaneMask16})>[];

  static bool isSustainedNoteType(NoteType type) =>
      type == NoteType.hold ||
      type == NoteType.slide ||
      type == NoteType.slideCurve ||
      type == NoteType.airHold;

  static bool _isSustainedNote(NoteType type) => isSustainedNoteType(type);

  /// Extracts sustain tick timestamps strictly after `note.timeMs + 0.5`
  /// (deduplicating any head timestamp included by native Rust chart compilers).
  static List<double> extractSustainTicks(ChartNote note) {
    if (!_isSustainedNote(note.type) || note.tickTimesMs.isEmpty) {
      return const <double>[];
    }
    final filtered = <double>[];
    for (final tick in note.tickTimesMs) {
      if (tick > note.timeMs + 0.5) {
        filtered.add(tick);
      }
    }
    return filtered;
  }

  /// Whether [note] has a sustained body ribbon extending beyond its head timestamp.
  static bool hasSustainBody(ChartNote note) {
    if (!_isSustainedNote(note.type)) return false;
    return note.effectiveEndMs > note.timeMs + 0.5 ||
        extractSustainTicks(note).isNotEmpty;
  }

  /// Maps 32-bit `sliderMask32` (16 lanes x 2 rows, cell = lane*2 + row)
  /// into a 16-bit lane mask where bit `i` is 1 iff either cell of lane `i` is pressed.
  static int sliderMask32ToLaneMask16(int sliderMask32) {
    int lanes = 0;
    for (int lane = 0; lane < 16; lane++) {
      if ((sliderMask32 & (3 << (lane * 2))) != 0) {
        lanes |= (1 << lane);
      }
    }
    return lanes;
  }

  static int laneSpanMask16(int lane, int width, {int expand = 0}) {
    final start = (lane - expand).clamp(0, 15);
    final end = (lane + width + expand).clamp(1, 16);
    int mask = 0;
    for (int i = start; i < end; i++) {
      mask |= (1 << i);
    }
    return mask;
  }

  /// Accurate 16-bit lane mask for fractional `(lane, width)` spans covering
  /// `[lane.floor() - expand, (lane + width).ceil() + expand)`.
  static int laneRangeMask16(double lane, double width, {int expand = 0}) {
    final start = (lane.floor() - expand).clamp(0, 15);
    final end = ((lane + math.max(1.0, width)).ceil() + expand).clamp(1, 16);
    int mask = 0;
    for (int i = start; i < end; i++) {
      mask |= (1 << i);
    }
    return mask;
  }

  static int cellSpanMask32(int lane, int width, {int expand = 0}) {
    final start = (lane - expand).clamp(0, 15);
    final end = (lane + width + expand).clamp(1, 16);
    int mask = 0;
    for (int i = start; i < end; i++) {
      mask |= (3 << (i * 2));
    }
    return mask;
  }

  /// Exact 1D Catmull-Rom spline evaluation matching `Highway3DPainter` and Rust `chuni-chart`.
  static double _catmullRom(double p0, double p1, double p2, double p3, double t) {
    final t2 = t * t;
    final t3 = t2 * t;
    return 0.5 *
        ((2.0 * p1) +
            (-p0 + p2) * t +
            (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 +
            (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3);
  }

  /// Samples the exact `(lane, width)` of a Hold or Slide note at [timeMs]
  /// (using Catmull-Rom interpolation for curved slides, matching the 3D renderer).
  static (double lane, double width) sampleNoteLaneWidth(
    ChartNote note,
    double timeMs,
  ) {
    final pts = note.slidePoints;
    if (pts.length < 2) {
      return (note.lane.toDouble(), note.width.toDouble());
    }
    if (timeMs <= pts.first.timeMs) {
      return (pts.first.lane, pts.first.width);
    }
    if (timeMs >= pts.last.timeMs) {
      return (pts.last.lane, pts.last.width);
    }
    for (int i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      if (timeMs >= a.timeMs && timeMs <= b.timeMs) {
        final span = b.timeMs - a.timeMs;
        final u =
            span <= 1e-6 ? 1.0 : ((timeMs - a.timeMs) / span).clamp(0.0, 1.0);
        final isCurve =
            a.isCurve || b.isCurve || note.type == NoteType.slideCurve;
        final double lane;
        if (isCurve) {
          final pPrev = i > 0 ? pts[i - 1].lane : a.lane;
          final pNext = i + 2 < pts.length ? pts[i + 2].lane : b.lane;
          lane = _catmullRom(pPrev, a.lane, b.lane, pNext, u).clamp(0.0, 16.0);
        } else {
          lane = (a.lane + (b.lane - a.lane) * u).clamp(0.0, 16.0);
        }
        final width = (a.width + (b.width - a.width) * u).clamp(1.0, 16.0);
        return (lane, width);
      }
    }
    return (pts.last.lane, pts.last.width);
  }

  @override
  SessionSnapshot step({
    required double nowMs,
    required int sliderMask32,
    required int airMask6,
    required int airMotion,
  }) {
    if (_disposed) {
      return _buildSnapshot(nowMs, const []);
    }

    final t = nowMs - config.judgeOffsetMs;
    _lastNowMs = nowMs;

    final currentLaneMask16 = sliderMask32ToLaneMask16(sliderMask32);
    final cellRisingMask32 = sliderMask32 & (~_prevSliderMask32);
    int laneRisingMask16 = currentLaneMask16 & (~_prevLaneMask16);
    // Also count a rising edge on the second row of an already-held lane as a tap edge
    // (supports upper/lower row jacks on the same lane!).
    for (int lane = 0; lane < 16; lane++) {
      if ((cellRisingMask32 & (3 << (lane * 2))) != 0) {
        laneRisingMask16 |= (1 << lane);
      }
    }

    final airRising = (airMask6 & (~_prevAirMask6)) != 0;
    final airFalling = (_prevAirMask6 & (~airMask6)) != 0;
    final airMotionUp = airMotion > 0 && _prevAirMotion <= 0;
    final airMotionDown = airMotion < 0 && _prevAirMotion >= 0;
    final airChanged = airMask6 != _prevAirMask6 || airMotion != 0;

    int availableLaneRising16 = laneRisingMask16;
    double? airUpConsumedTimeMs;
    double? airDownConsumedTimeMs;
    double? airActionConsumedTimeMs;
    final frameEvents = <JudgeEvent>[];

    final prevAdjLaneMask16 =
        ((_prevLaneMask16 << 1) | (_prevLaneMask16 >> 1)) & 0xFFFF;
    int activeHoldNeighborMask16 = 0;
    int mineImmuneLaneMask16 = 0;
    final maxLookaheadMs = math.max(
          config.airAMs,
          math.max(config.mMs, config.flickEarlyMs),
        ) +
        50.0;

    if (!config.autoPlay) {
      for (final tracker in _trackers) {
        if (tracker.state != _NoteRunState.active) continue;
        final note = tracker.note;
        if (note.type == NoteType.airHold) continue;
        if (t >= note.timeMs && t <= note.effectiveEndMs) {
          final (curLane, curWidth) = _sampleLaneWidth(note, t);
          activeHoldNeighborMask16 |=
              laneRangeMask16(curLane, curWidth, expand: 1);
        }
      }
      for (final tail in _holdSlideTails) {
        if (t >= tail.endMs - 1.0 &&
            t <= tail.endMs + minePostHoldImmunityMs) {
          mineImmuneLaneMask16 |= tail.exactLaneMask16;
        }
      }

      // Protection 3 — Pass 1 (Exact-Lane Priority, tol = 0):
      // Match all candidate unjudged ground rising-edge notes whose EXACT lane
      // span hits `availableLaneRising16` before any ±1 neighbor fallback runs!
      if (availableLaneRising16 != 0) {
        for (final tracker in _trackers) {
          if (tracker.state != _NoteRunState.pending) continue;
          final note = tracker.note;
          if (note.timeMs > t + maxLookaheadMs) break;

          switch (note.type) {
            case NoteType.tap:
              _tryHitTap(
                tracker: tracker,
                t: t,
                availableLaneRising16: availableLaneRising16,
                expand: 0,
                prevAdjLaneMask16: prevAdjLaneMask16,
                activeHoldNeighborMask16: activeHoldNeighborMask16,
                consume: (consumed) {
                  availableLaneRising16 &= ~consumed;
                },
                outEvents: frameEvents,
              );
              break;

            case NoteType.exTap:
              _tryHitExTapRising(
                tracker: tracker,
                t: t,
                availableLaneRising16: availableLaneRising16,
                expand: 0,
                consume: (consumed) {
                  availableLaneRising16 &= ~consumed;
                },
                outEvents: frameEvents,
              );
              break;

            case NoteType.hold:
            case NoteType.slide:
            case NoteType.slideCurve:
              _tryHitHoldOrSlideHeadRising(
                tracker: tracker,
                t: t,
                availableLaneRising16: availableLaneRising16,
                expand: 0,
                consume: (consumed) {
                  availableLaneRising16 &= ~consumed;
                },
                outEvents: frameEvents,
              );
              break;

            default:
              break;
          }
          if (availableLaneRising16 == 0) break;
        }
      }
    }

    // Pass 2 (Neighbor-Tolerance Fallback + Timeouts + Sustain Bodies + Flick + Air + Damage).
    for (final tracker in _trackers) {
      if (tracker.state == _NoteRunState.completed) continue;
      final note = tracker.note;

      // Early exit for future notes far outside any window.
      if (tracker.state == _NoteRunState.pending &&
          note.timeMs > t + maxLookaheadMs) {
        break;
      }

      if (config.autoPlay) {
        _stepAutoPlay(tracker, t, frameEvents);
        continue;
      }

      switch (note.type) {
        case NoteType.tap:
          _stepTap(
            tracker,
            t,
            availableLaneRising16,
            prevAdjLaneMask16,
            activeHoldNeighborMask16,
            (consumed) {
              availableLaneRising16 &= ~consumed;
            },
            frameEvents,
          );
          break;

        case NoteType.exTap:
          _stepExTap(
            tracker,
            t,
            availableLaneRising16,
            currentLaneMask16,
            (consumed) {
              availableLaneRising16 &= ~consumed;
            },
            frameEvents,
          );
          break;

        case NoteType.flick:
          _stepFlick(
            tracker,
            t,
            sliderMask32,
            cellRisingMask32,
            currentLaneMask16,
            laneRisingMask16,
            frameEvents,
          );
          break;

        case NoteType.hold:
        case NoteType.slide:
        case NoteType.slideCurve:
          _stepHoldOrSlide(
            tracker,
            t,
            currentLaneMask16,
            availableLaneRising16,
            (consumed) {
              availableLaneRising16 &= ~consumed;
            },
            frameEvents,
          );
          break;

        case NoteType.airUp:
        case NoteType.airUpLeft:
        case NoteType.airUpRight:
        case NoteType.airDown:
        case NoteType.airDownLeft:
        case NoteType.airDownRight:
          _stepAirImpulse(
            tracker,
            t,
            airMask6,
            airMotion,
            airRising,
            airFalling,
            airMotionUp,
            airMotionDown,
            airUpConsumedTimeMs,
            airDownConsumedTimeMs,
            (consumedMs) => airUpConsumedTimeMs = consumedMs,
            (consumedMs) => airDownConsumedTimeMs = consumedMs,
            frameEvents,
          );
          break;

        case NoteType.airHold:
          _stepAirHold(tracker, t, airMask6, airMotion, frameEvents);
          break;

        case NoteType.airAction:
          _stepAirAction(
            tracker,
            t,
            airMask6,
            airMotion,
            airChanged,
            airActionConsumedTimeMs,
            (consumedMs) => airActionConsumedTimeMs = consumedMs,
            frameEvents,
          );
          break;

        case NoteType.damage:
          _stepDamage(
            tracker,
            t,
            currentLaneMask16,
            mineImmuneLaneMask16,
            frameEvents,
          );
          break;
      }
    }

    _prevSliderMask32 = sliderMask32;
    _prevLaneMask16 = currentLaneMask16;
    _prevAirMask6 = airMask6;
    _prevAirMotion = airMotion;

    return _buildSnapshot(nowMs, frameEvents);
  }

  void _stepAutoPlay(
    _NoteTracker tracker,
    double t,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    if (note.type == NoteType.damage) {
      if (t > note.timeMs + config.mineAfterMs) {
        _markCompleted(tracker);
      }
      return;
    }

    if (tracker.state == _NoteRunState.pending) {
      if (t >= note.timeMs) {
        _recordJudge(
          note: note,
          kind: JudgeKind.justiceCritical,
          deltaMs: 0.0,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: true,
        );
        if (tracker.hasSustainBody) {
          tracker.state = _NoteRunState.active;
          tracker.lastHeldMs = t;
          tracker.isCurrentlyHeld = true;
          if (t < note.effectiveEndMs) {
            _activeNoteIds.add(note.id);
          }
        } else {
          _markCompleted(tracker);
        }
      }
    }

    if (tracker.state == _NoteRunState.active) {
      final ticks = tracker.sustainTicks;
      while (tracker.nextTickIndex < ticks.length &&
          t >= ticks[tracker.nextTickIndex]) {
        final tickMs = ticks[tracker.nextTickIndex];
        tracker.nextTickIndex++;
        final (tickLane, tickWidth) = _sampleLaneWidth(note, tickMs);
        _recordJudge(
          note: note,
          kind: JudgeKind.justiceCritical,
          deltaMs: 0.0,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: false,
          overrideLane: tickLane.round().clamp(0, 15),
          overrideWidth: tickWidth.round().clamp(1, 16),
        );
      }
      if (tracker.nextTickIndex >= ticks.length && t >= note.effectiveEndMs) {
        _markCompleted(tracker);
      } else {
        _activeNoteIds.add(note.id);
      }
    }
  }

  int _filterFastAttackProtectedLanes16({
    required int candidateMask16,
    required double t,
    required double noteTimeMs,
    required int prevAdjLaneMask16,
    required int activeHoldNeighborMask16,
  }) {
    int allowed = 0;
    for (int lane = 0; lane < 16; lane++) {
      final bit = 1 << lane;
      if ((candidateMask16 & bit) == 0) continue;
      // Layer 2A: Lateral slide-in from previously held adjacent lane OR active Hold/Slide neighbor edge.
      if ((bit & (prevAdjLaneMask16 | activeHoldNeighborMask16)) != 0) {
        continue;
      }
      // Layer 2B: Post-hit same/neighbor-lane early-Attack lockout (66.67ms / 4 frames)
      // for non-simultaneous notes (`note.timeMs > lastJudgedNoteTime + 1.0`).
      final lo = lane > 0 ? lane - 1 : 0;
      final hi = lane < 15 ? lane + 1 : 15;
      bool lockedOut = false;
      for (int adj = lo; adj <= hi; adj++) {
        final elapsed = t - _lastJudgedTimeByLane[adj];
        if (elapsed >= 0.0 &&
            elapsed <= postHitEarlyAttackLockoutMs &&
            noteTimeMs > _lastJudgedNoteTimeByLane[adj] + 1.0) {
          lockedOut = true;
          break;
        }
      }
      if (lockedOut) continue;
      allowed |= bit;
    }
    return allowed;
  }

  bool _tryHitTap({
    required _NoteTracker tracker,
    required double t,
    required int availableLaneRising16,
    required int expand,
    required int prevAdjLaneMask16,
    required int activeHoldNeighborMask16,
    required void Function(int consumedMask) consume,
    required List<JudgeEvent> outEvents,
  }) {
    final note = tracker.note;
    final delta = t - note.timeMs;

    // Protection 1: NEVER consume a rising edge earlier than `-aMs` (zero FAST MISS!).
    // Only late timeout (`delta > mMs`) emits MISS on Tap.
    if (delta < -config.aMs || delta > config.aMs) {
      return false;
    }

    final span = laneSpanMask16(note.lane, note.width, expand: expand);
    int hitMask = availableLaneRising16 & span;
    if (hitMask == 0) return false;

    // Protection 2 (Layers 2A + 2B): suppress FAST ATTACK (`delta < -jMs`)
    // on lateral slide-in, active Hold/Slide neighbor edge, or 66.67ms post-hit bounce.
    if (delta < -config.jMs) {
      hitMask = _filterFastAttackProtectedLanes16(
        candidateMask16: hitMask,
        t: t,
        noteTimeMs: note.timeMs,
        prevAdjLaneMask16: prevAdjLaneMask16,
        activeHoldNeighborMask16: activeHoldNeighborMask16,
      );
      if (hitMask == 0) return false;
    }

    final kind = _classifyTap(delta.abs());
    consume(hitMask);
    _recordJudge(
      note: note,
      kind: kind,
      deltaMs: delta,
      nowMs: t,
      outEvents: outEvents,
      recordTiming: kind != JudgeKind.miss,
    );
    _markCompleted(tracker);
    return true;
  }

  void _stepTap(
    _NoteTracker tracker,
    double t,
    int availableLaneRising16,
    int prevAdjLaneMask16,
    int activeHoldNeighborMask16,
    void Function(int consumedMask) consume,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final delta = t - note.timeMs;

    if (delta > config.mMs) {
      _recordJudge(
        note: note,
        kind: JudgeKind.miss,
        deltaMs: delta,
        nowMs: t,
        outEvents: outEvents,
        recordTiming: false,
      );
      _markCompleted(tracker);
      return;
    }

    // Pass 2: ±1 neighbor-tolerance fallback on remaining unclaimed rising bits.
    _tryHitTap(
      tracker: tracker,
      t: t,
      availableLaneRising16: availableLaneRising16,
      expand: 1,
      prevAdjLaneMask16: prevAdjLaneMask16,
      activeHoldNeighborMask16: activeHoldNeighborMask16,
      consume: consume,
      outEvents: outEvents,
    );
  }

  /// Early contact grace before the judge line (`-1f` ≈ `-16.67ms`) for
  /// authentic CHUNITHM ExTap ("黄键碰到就 JC") held/slide-over detection.
  /// Before `-16.67ms`, only a fresh tap or lateral slide-in triggers early JC
  /// so a resting finger does not prematurely eat an ExTap 100ms ahead.
  static const double exTapContactEarlyMs = 16.67;

  bool _tryHitExTapRising({
    required _NoteTracker tracker,
    required double t,
    required int availableLaneRising16,
    required int expand,
    required void Function(int consumedMask) consume,
    required List<JudgeEvent> outEvents,
  }) {
    final note = tracker.note;
    final delta = t - note.timeMs;
    if (delta < -config.exTapMs || delta > config.exTapMs) {
      return false;
    }
    final span = laneSpanMask16(note.lane, note.width, expand: expand);
    final risingHit = availableLaneRising16 & span;
    if (risingHit == 0) return false;
    consume(risingHit);
    _recordJudge(
      note: note,
      kind: JudgeKind.justiceCritical,
      deltaMs: 0.0,
      nowMs: t,
      outEvents: outEvents,
      recordTiming: false,
    );
    _markCompleted(tracker);
    return true;
  }

  void _stepExTap(
    _NoteTracker tracker,
    double t,
    int availableLaneRising16,
    int currentLaneMask16,
    void Function(int consumedMask) consume,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final delta = t - note.timeMs;

    // Untouched past +exTapMs -> MISS (the ONLY non-JC verdict for ExTap).
    if (delta > config.exTapMs) {
      _recordJudge(
        note: note,
        kind: JudgeKind.miss,
        deltaMs: delta,
        nowMs: t,
        outEvents: outEvents,
        recordTiming: false,
      );
      _markCompleted(tracker);
      return;
    }

    // Authentic CHUNITHM ExTap ("黄键碰到就 JC", ONLY JC or MISS):
    // - Pass 1 already checked exact rising edges; Pass 2 checks ±1 neighbor
    //   rising fallback AND held/sliding-over contact at the judge line
    //   (`[-16.67ms, +exTapMs]`, exact lane only).
    if (delta >= -config.exTapMs && delta <= config.exTapMs) {
      final exactSpan = laneSpanMask16(note.lane, note.width);
      final heldAtJudgeLine = delta >= -exTapContactEarlyMs &&
          (currentLaneMask16 & exactSpan) != 0;
      if (heldAtJudgeLine) {
        _recordJudge(
          note: note,
          kind: JudgeKind.justiceCritical,
          deltaMs: 0.0,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: false,
        );
        _markCompleted(tracker);
        return;
      }
      _tryHitExTapRising(
        tracker: tracker,
        t: t,
        availableLaneRising16: availableLaneRising16,
        expand: 1,
        consume: consume,
        outEvents: outEvents,
      );
    }
  }

  /// Authentic CHUNITHM arcade Flick (浅蓝键) lateral-slide classifier:
  /// - NEVER produces FAST (`deltaMs < 0`): any lateral slide completing at
  ///   `deltaMs <= cfg.flickJcMs` (including ALL early entries in
  ///   `[-cfg.flickEarlyMs, 0]`) awards `JudgeKind.justiceCritical` with
  ///   `deltaMs` clamped to `>= 0.0` (so `isFast == false` & `fastCount == 0`).
  /// - Late slides strictly past `cfg.flickJcMs` award `LATE JUSTICE`
  ///   (`<= cfg.flickJMs`) or `LATE ATTACK` (`<= cfg.flickAMs`) with positive
  ///   `deltaMs`.
  static ({JudgeKind kind, double deltaMs}) classifyAuthenticFlickSlide(
    double deltaMs,
    JudgeTimingConfig cfg,
  ) {
    if (deltaMs <= cfg.flickJcMs) {
      return (
        kind: JudgeKind.justiceCritical,
        deltaMs: deltaMs < 0.0 ? 0.0 : deltaMs,
      );
    }
    if (deltaMs <= cfg.flickJMs) {
      return (kind: JudgeKind.justice, deltaMs: deltaMs);
    }
    return (kind: JudgeKind.attack, deltaMs: deltaMs);
  }

  /// Authentic CHUNITHM arcade Flick tap-only timeout classifier:
  /// If Point 1 (initial contact) latched inside `[-cfg.flickEarlyMs, +cfg.flickAMs]`
  /// but the player never slid laterally to a 2nd lane before the late window
  /// closed, resolves to `LATE ATTACK` (`JudgeKind.attack`, strictly positive
  /// `deltaMs > 16.67` — NEVER `JUSTICE`, NEVER `FAST`, NEVER `MISS`).
  static ({JudgeKind kind, double deltaMs}) classifyAuthenticFlickTapOnlyTimeout(
    double deltaMs,
    JudgeTimingConfig cfg,
  ) {
    return (
      kind: JudgeKind.attack,
      deltaMs: math.max(cfg.flickJMs + 1.0, deltaMs),
    );
  }

  static int _popCount16(int mask) {
    int m = mask & 0xFFFF;
    int count = 0;
    while (m != 0) {
      m &= (m - 1);
      count++;
    }
    return count;
  }

  void _stepFlick(
    _NoteTracker tracker,
    double t,
    int sliderMask32,
    int cellRisingMask32,
    int currentLaneMask16,
    int laneRisingMask16,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final delta = t - note.timeMs;

    // Window expired (`dt > flickAMs`):
    // - If Point 1 (initial contact) was touched (early or on-beat) but player
    //   NEVER slid laterally to a 2nd lane -> authentic CHUNITHM `LATE ATTACK`
    //   (positive `deltaMs > 0`, NEVER `JUSTICE`, NEVER `FAST`, NEVER `MISS`).
    // - If never touched at all -> `MISS`.
    if (delta > config.flickAMs) {
      if (tracker.flickTouched) {
        final verdict = classifyAuthenticFlickTapOnlyTimeout(delta, config);
        _recordJudge(
          note: note,
          kind: verdict.kind,
          deltaMs: verdict.deltaMs,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: true,
        );
      } else {
        _recordJudge(
          note: note,
          kind: JudgeKind.miss,
          deltaMs: delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: false,
        );
      }
      _markCompleted(tracker);
      return;
    }

    // Active Flick window: asymmetric `[-flickEarlyMs, +flickAMs]`.
    // Early contact NEVER emits FAST JUSTICE or FAST ATTACK!
    if (delta >= -config.flickEarlyMs && delta <= config.flickAMs) {
      final span = laneSpanMask16(note.lane, note.width, expand: 1);
      final cellSpan = cellSpanMask32(note.lane, note.width, expand: 1);
      final activeInSpan = currentLaneMask16 & span;
      final activeCells = sliderMask32 & cellSpan;

      // Point 1: Initial touch/contact inside Flick span (with ±1 lane edge forgiveness).
      if (!tracker.flickTouched && activeInSpan != 0) {
        tracker.flickTouched = true;
        tracker.flickInitialLaneMask16 = activeInSpan;
        tracker.flickInitialMask = activeCells;
        tracker.flickTouchDeltaMs = delta;

        // Fast single-frame multi-lane swipe (e.g. GroundSliderEngine supercover
        // crossing >= 2 distinct lanes in one frame) satisfies BOTH Point 1 & Point 2!
        if (_popCount16(activeInSpan) >= 2 && (laneRisingMask16 & span) != 0) {
          final verdict = classifyAuthenticFlickSlide(delta, config);
          _recordJudge(
            note: note,
            kind: verdict.kind,
            deltaMs: verdict.deltaMs,
            nowMs: t,
            outEvents: outEvents,
            recordTiming: true,
          );
          _markCompleted(tracker);
        }
        return;
      }

      // Point 2: After initial contact, lateral slide into any 2nd adjacent lane
      // (left or right) immediately resolves the Flick using authentic no-FAST timing:
      // - `dt <= flickJcMs` (including ALL early `dt < 0`) -> JC (`deltaMs >= 0.0`)
      // - `flickJcMs < dt <= flickJMs` -> LATE JUSTICE (`deltaMs > 0`)
      // - `flickJMs < dt <= flickAMs` -> LATE ATTACK (`deltaMs > 0`)
      if (tracker.flickTouched && activeInSpan != 0) {
        final enteredNewLane =
            (activeInSpan & ~tracker.flickInitialLaneMask16) != 0;
        if (enteredNewLane) {
          final verdict = classifyAuthenticFlickSlide(delta, config);
          _recordJudge(
            note: note,
            kind: verdict.kind,
            deltaMs: verdict.deltaMs,
            nowMs: t,
            outEvents: outEvents,
            recordTiming: true,
          );
          _markCompleted(tracker);
        }
      }
    }
  }

  bool _tryHitHoldOrSlideHeadRising({
    required _NoteTracker tracker,
    required double t,
    required int availableLaneRising16,
    required int expand,
    required void Function(int consumedMask) consume,
    required List<JudgeEvent> outEvents,
  }) {
    if (tracker.state != _NoteRunState.pending) return false;
    final note = tracker.note;
    final delta = t - note.timeMs;
    final headBound = note.isEx ? math.max(config.aMs, config.exTapMs) : config.aMs;

    // Protection 1: NEVER consume a rising edge earlier than `-aMs` (zero FAST MISS!).
    if (delta < -headBound || delta > headBound) {
      return false;
    }

    final span = laneSpanMask16(note.lane, note.width, expand: expand);
    final risingHit = availableLaneRising16 & span;
    if (risingHit == 0) return false;

    final JudgeKind kind = (note.isEx && delta.abs() <= config.exTapMs)
        ? JudgeKind.justiceCritical
        : _classifyTap(delta.abs());
    consume(risingHit);
    _recordJudge(
      note: note,
      kind: kind,
      deltaMs: delta,
      nowMs: t,
      outEvents: outEvents,
      recordTiming: kind != JudgeKind.miss,
    );
    tracker.lastHeldMs = t;
    tracker.isCurrentlyHeld = true;
    if (tracker.hasSustainBody) {
      tracker.state = _NoteRunState.active;
      if (t < note.effectiveEndMs) {
        _activeNoteIds.add(note.id);
      }
    } else {
      _markCompleted(tracker);
    }
    return true;
  }

  void _stepHoldOrSlide(
    _NoteTracker tracker,
    double t,
    int currentLaneMask16,
    int availableLaneRising16,
    void Function(int consumedMask) consume,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final isSlide =
        note.type == NoteType.slide || note.type == NoteType.slideCurve;

    if (tracker.state == _NoteRunState.pending) {
      final delta = t - note.timeMs;
      final headBound =
          note.isEx ? math.max(config.aMs, config.exTapMs) : config.aMs;
      final exactSpan = laneSpanMask16(note.lane, note.width);
      final forgivenSpan = laneSpanMask16(note.lane, note.width, expand: 1);
      final risingHit = availableLaneRising16 & forgivenSpan;

      // Slides and Holds allow catching head smoothly when finger is already on
      // the lane (e.g. chaining from a prior note or sliding onto the lane).
      final headTouchSpan = isSlide ? forgivenSpan : exactSpan;
      final heldAtHead = delta >= -(isSlide ? config.jMs : config.jcMs) &&
          delta <= config.aMs &&
          (currentLaneMask16 & headTouchSpan) != 0;

      // Protection 1: NEVER consume a rising edge earlier than `-aMs` (zero FAST MISS!).
      if (delta >= -headBound &&
          delta <= headBound &&
          (risingHit != 0 || heldAtHead)) {
        final JudgeKind kind;
        if (note.isEx && delta.abs() <= config.exTapMs) {
          kind = JudgeKind.justiceCritical;
        } else if (risingHit != 0) {
          kind = _classifyTap(delta.abs());
        } else {
          kind = _classifyTap(math.min(delta.abs(), config.jMs));
        }
        if (risingHit != 0) consume(risingHit);
        _recordJudge(
          note: note,
          kind: kind,
          deltaMs: delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: kind != JudgeKind.miss,
        );
        tracker.lastHeldMs = t;
        tracker.isCurrentlyHeld = true;
        if (tracker.hasSustainBody) {
          tracker.state = _NoteRunState.active;
          if (t < note.effectiveEndMs) {
            _activeNoteIds.add(note.id);
          }
        } else {
          _markCompleted(tracker);
        }
        return;
      }

      if (delta > config.mMs) {
        // Missed head, but still track body ticks (standard Chunithm allows
        // re-catching mid-hold/slide, and the ribbon dims rather than vanishing).
        _recordJudge(
          note: note,
          kind: JudgeKind.miss,
          deltaMs: delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: false,
        );
        tracker.isCurrentlyHeld = false;
        if (tracker.hasSustainBody) {
          tracker.state = _NoteRunState.active;
          _activeNoteIds.remove(note.id);
        } else {
          _markCompleted(tracker);
        }
        return;
      }
    }

    if (tracker.state == _NoteRunState.active) {
      final (curLane, curWidth) = _sampleLaneWidth(note, t);
      // Generous arcade ±1 lane edge forgiveness on both Hold and Slide sustain
      // so slight finger drift / touchscreen jitter doesn't falsely drop holds.
      final span = laneRangeMask16(curLane, curWidth, expand: 1);
      final isTouchingNow = (currentLaneMask16 & span) != 0;
      if (isTouchingNow) {
        tracker.lastHeldMs = t;
      }
      final withinGrace = (t - tracker.lastHeldMs) <= config.holdGraceMs;
      final isHeldNow = isTouchingNow || withinGrace;
      tracker.isCurrentlyHeld = isHeldNow;

      if (isHeldNow && t < note.effectiveEndMs) {
        _activeNoteIds.add(note.id);
      } else {
        _activeNoteIds.remove(note.id);
      }

      final ticks = tracker.sustainTicks;
      while (tracker.nextTickIndex < ticks.length &&
          t >= ticks[tracker.nextTickIndex]) {
        final tickMs = ticks[tracker.nextTickIndex];
        tracker.nextTickIndex++;

        final (tickLane, tickWidth) = _sampleLaneWidth(note, tickMs);
        final tickSpan = laneRangeMask16(tickLane, tickWidth, expand: 1);
        final heldForTick =
            (currentLaneMask16 & tickSpan) != 0 ||
            (t - tracker.lastHeldMs) <= config.holdGraceMs;

        _recordJudge(
          note: note,
          kind: heldForTick ? JudgeKind.justiceCritical : JudgeKind.miss,
          deltaMs: 0.0,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: false,
          overrideLane: tickLane.round().clamp(0, 15),
          overrideWidth: tickWidth.round().clamp(1, 16),
        );
      }

      if (tracker.nextTickIndex >= ticks.length && t >= note.effectiveEndMs) {
        _markCompleted(tracker);
      }
    }
  }

  void _stepAirImpulse(
    _NoteTracker tracker,
    double t,
    int airMask6,
    int airMotion,
    bool airRising,
    bool airFalling,
    bool airMotionUp,
    bool airMotionDown,
    double? airUpConsumedTimeMs,
    double? airDownConsumedTimeMs,
    void Function(double consumedMs) consumeAirUp,
    void Function(double consumedMs) consumeAirDown,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final delta = t - note.timeMs;

    if (delta > config.airAMs) {
      _recordJudge(
        note: note,
        kind: JudgeKind.miss,
        deltaMs: delta,
        nowMs: t,
        outEvents: outEvents,
        recordTiming: false,
      );
      _markCompleted(tracker);
      return;
    }

    if (delta.abs() <= config.airAMs) {
      final isDown = note.type == NoteType.airDown ||
          note.type == NoteType.airDownLeft ||
          note.type == NoteType.airDownRight;
      final consumedAt = isDown ? airDownConsumedTimeMs : airUpConsumedTimeMs;
      final canUse =
          consumedAt == null || (note.timeMs - consumedAt).abs() <= 1.0;
      final bool triggered = isDown
          ? (airMotionDown || airMotion < 0 || airFalling || (airMask6 != 0 && delta >= 0))
          : (airMotionUp || airMotion > 0 || airRising || (airMask6 != 0 && delta >= 0));

      if (canUse && triggered) {
        final absD = delta.abs();
        final JudgeKind kind;
        if (absD <= config.airJcMs) {
          kind = JudgeKind.justiceCritical;
        } else if (absD <= config.airJMs) {
          kind = JudgeKind.justice;
        } else {
          kind = JudgeKind.attack;
        }
        if (isDown) {
          consumeAirDown(note.timeMs);
        } else {
          consumeAirUp(note.timeMs);
        }
        _recordJudge(
          note: note,
          kind: kind,
          deltaMs: delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: true,
        );
        _markCompleted(tracker);
      }
    }
  }

  void _stepAirHold(
    _NoteTracker tracker,
    double t,
    int airMask6,
    int airMotion,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final handInAir = airMask6 != 0 || airMotion != 0;

    if (tracker.state == _NoteRunState.pending) {
      final delta = t - note.timeMs;
      if (delta.abs() <= config.airAMs && handInAir) {
        _recordJudge(
          note: note,
          kind: delta.abs() <= config.airJcMs ? JudgeKind.justiceCritical : JudgeKind.justice,
          deltaMs: delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: true,
        );
        tracker.lastHeldMs = t;
        tracker.isCurrentlyHeld = true;
        if (tracker.hasSustainBody) {
          tracker.state = _NoteRunState.active;
          if (t < note.effectiveEndMs) {
            _activeNoteIds.add(note.id);
          }
        } else {
          _markCompleted(tracker);
        }
        return;
      }
      if (delta > config.airAMs) {
        _recordJudge(
          note: note,
          kind: JudgeKind.miss,
          deltaMs: delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: false,
        );
        tracker.isCurrentlyHeld = false;
        if (tracker.hasSustainBody) {
          tracker.state = _NoteRunState.active;
          _activeNoteIds.remove(note.id);
        } else {
          _markCompleted(tracker);
        }
        return;
      }
    }

    if (tracker.state == _NoteRunState.active) {
      if (handInAir) {
        tracker.lastHeldMs = t;
      }
      final airGraceMs = config.holdGraceMs * 1.5;
      final isHeldNow = handInAir || (t - tracker.lastHeldMs) <= airGraceMs;
      tracker.isCurrentlyHeld = isHeldNow;
      if (isHeldNow && t < note.effectiveEndMs) {
        _activeNoteIds.add(note.id);
      } else {
        _activeNoteIds.remove(note.id);
      }

      final ticks = tracker.sustainTicks;
      while (tracker.nextTickIndex < ticks.length &&
          t >= ticks[tracker.nextTickIndex]) {
        tracker.nextTickIndex++;
        final held = handInAir || (t - tracker.lastHeldMs) <= airGraceMs;
        _recordJudge(
          note: note,
          kind: held ? JudgeKind.justiceCritical : JudgeKind.miss,
          deltaMs: 0.0,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: false,
        );
      }
      if (tracker.nextTickIndex >= ticks.length && t >= note.effectiveEndMs) {
        _markCompleted(tracker);
      }
    }
  }

  void _stepAirAction(
    _NoteTracker tracker,
    double t,
    int airMask6,
    int airMotion,
    bool airChanged,
    double? airActionConsumedTimeMs,
    void Function(double consumedMs) consumeAirAction,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final delta = t - note.timeMs;

    if (delta > config.airAMs) {
      _recordJudge(
        note: note,
        kind: JudgeKind.miss,
        deltaMs: delta,
        nowMs: t,
        outEvents: outEvents,
        recordTiming: false,
      );
      _markCompleted(tracker);
      return;
    }

    if (delta.abs() <= config.airAMs) {
      final canUse = airActionConsumedTimeMs == null ||
          (note.timeMs - airActionConsumedTimeMs).abs() <= 1.0;
      final triggered = airMotion != 0 || airChanged || (airMask6 != 0 && delta >= 0);
      if (canUse && triggered) {
        final absD = delta.abs();
        final JudgeKind kind;
        if (absD <= config.airJcMs) {
          kind = JudgeKind.justiceCritical;
        } else if (absD <= config.airJMs) {
          kind = JudgeKind.justice;
        } else {
          kind = JudgeKind.attack;
        }
        consumeAirAction(note.timeMs);
        _recordJudge(
          note: note,
          kind: kind,
          deltaMs: delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: true,
        );
        _markCompleted(tracker);
      }
    }
  }

  void _stepDamage(
    _NoteTracker tracker,
    double t,
    int currentLaneMask16,
    int mineImmuneLaneMask16,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final delta = t - note.timeMs;

    // Past mine window safely without touching -> no damage, no penalty!
    if (delta > config.mineAfterMs) {
      _markCompleted(tracker);
      return;
    }

    // Protection 4: Tight Damage/Mine window [-16.67ms, +33.33ms] (exact lane only,
    // tol = 0) plus 50ms post-Hold/Slide release immunity on exact tail lanes!
    if (delta >= -config.mineBeforeMs && delta <= config.mineAfterMs) {
      final span = laneSpanMask16(note.lane, note.width);
      final touched = (currentLaneMask16 & span) & ~mineImmuneLaneMask16;
      if (touched != 0) {
        _combo = 0;
        _isFullCombo = false;
        _isAllJustice = false;
        _m++;
        _gaugeRatio = (_gaugeRatio - 0.08).clamp(0.0, 1.0);
        outEvents.add(JudgeEvent(
          noteId: note.id,
          kind: JudgeKind.miss,
          deltaMs: delta,
          lane: note.lane,
          width: note.width,
          isAir: false,
          timeMs: t,
        ));
        _markCompleted(tracker);
      }
    }
  }

  (double, double) _sampleLaneWidth(ChartNote note, double timeMs) =>
      sampleNoteLaneWidth(note, timeMs);

  JudgeKind _classifyTap(double absDeltaMs) {
    if (absDeltaMs <= config.jcMs) return JudgeKind.justiceCritical;
    if (absDeltaMs <= config.jMs) return JudgeKind.justice;
    if (absDeltaMs <= config.aMs) return JudgeKind.attack;
    return JudgeKind.miss;
  }

  void _recordJudge({
    required ChartNote note,
    required JudgeKind kind,
    required double deltaMs,
    required double nowMs,
    required List<JudgeEvent> outEvents,
    required bool recordTiming,
    int? overrideLane,
    int? overrideWidth,
  }) {
    _judgedUnits++;
    switch (kind) {
      case JudgeKind.justiceCritical:
        _jc++;
        _earnedWeight += 1.01;
        _combo++;
        _gaugeRatio = (_gaugeRatio + (1.0 / _totalUnits) * 1.4).clamp(0.0, 1.0);
        break;
      case JudgeKind.justice:
        _j++;
        _earnedWeight += 1.00;
        _combo++;
        _gaugeRatio = (_gaugeRatio + (1.0 / _totalUnits) * 1.2).clamp(0.0, 1.0);
        break;
      case JudgeKind.attack:
        _a++;
        _earnedWeight += 0.50;
        _combo++;
        _isAllJustice = false;
        _gaugeRatio = (_gaugeRatio + (1.0 / _totalUnits) * 0.4).clamp(0.0, 1.0);
        break;
      case JudgeKind.miss:
        _m++;
        _combo = 0;
        _isFullCombo = false;
        _isAllJustice = false;
        _gaugeRatio = (_gaugeRatio - 0.04).clamp(0.0, 1.0);
        break;
    }

    if (_combo > _maxCombo) _maxCombo = _combo;

    if (recordTiming && kind != JudgeKind.miss) {
      _deltaHistoryMs.add(deltaMs);
      if (deltaMs < -16.67) {
        _fastCount++;
      } else if (deltaMs > 16.67) {
        _lateCount++;
      }
    }

    if (kind != JudgeKind.miss &&
        !note.isAirNote &&
        note.type != NoteType.damage) {
      final hitSpan = laneSpanMask16(
        overrideLane ?? note.lane,
        overrideWidth ?? note.width,
      );
      for (int lane = 0; lane < 16; lane++) {
        if ((hitSpan & (1 << lane)) != 0) {
          _lastJudgedTimeByLane[lane] = nowMs;
          _lastJudgedNoteTimeByLane[lane] = note.timeMs;
        }
      }
    }

    outEvents.add(JudgeEvent(
      noteId: note.id,
      kind: kind,
      deltaMs: deltaMs,
      lane: overrideLane ?? note.lane,
      width: overrideWidth ?? note.width,
      isAir: note.isAirNote,
      timeMs: nowMs,
    ));
  }

  void _markCompleted(_NoteTracker tracker) {
    tracker.state = _NoteRunState.completed;
    _activeNoteIds.remove(tracker.note.id);
    _completedNoteIds.add(tracker.note.id);
  }

  int get _currentScore =>
      ((_earnedWeight / _totalUnits) * 1000000.0).round().clamp(0, 1010000);

  int get _maxPossibleScore {
    final remaining = math.max(0, _totalUnits - _judgedUnits);
    final maxWeight = _earnedWeight + remaining * 1.01;
    return ((maxWeight / _totalUnits) * 1000000.0).round().clamp(0, 1010000);
  }

  SessionSnapshot _buildSnapshot(double nowMs, List<JudgeEvent> recentEvents) {
    return SessionSnapshot(
      nowMs: nowMs,
      score: _currentScore,
      maxPossibleScore: _maxPossibleScore,
      combo: _combo,
      maxCombo: _maxCombo,
      justiceCritical: _jc,
      justice: _j,
      attack: _a,
      miss: _m,
      fastCount: _fastCount,
      lateCount: _lateCount,
      gaugeRatio: _gaugeRatio,
      isFullCombo: _isFullCombo,
      isAllJustice: _isAllJustice,
      recentEvents: List<JudgeEvent>.unmodifiable(recentEvents),
      activeNoteIds: Set<int>.unmodifiable(_activeNoteIds),
      completedNoteIds: Set<int>.unmodifiable(_completedNoteIds),
      deltaHistoryMs: List<double>.unmodifiable(_deltaHistoryMs),
    );
  }

  @override
  PlayResult finish({
    required SongEntry? song,
    required CompiledChart chart,
    bool practiceMode = false,
  }) {
    final score = _currentScore;
    final constant = song?.fumenFor(chart.diffIdx)?.constant ?? chart.constant;
    final title = song?.title.isNotEmpty == true ? song!.title : chart.title;
    final rank = ChuniRatingMath.rankForScore(score);
    final singleRating = ChuniRatingMath.singleSongRating(constant, score);

    return PlayResult(
      musicId: song?.musicId ?? chart.musicId,
      diffIdx: chart.diffIdx,
      songTitle: title,
      constant: constant,
      score: score,
      rank: rank,
      singleRating: singleRating,
      maxCombo: _maxCombo,
      totalNotes: _totalUnits,
      justiceCritical: _jc,
      justice: _j,
      attack: _a,
      miss: _m,
      fastCount: _fastCount,
      lateCount: _lateCount,
      isFullCombo: _isFullCombo && _m == 0,
      isAllJustice: _isAllJustice && _a == 0 && _m == 0,
      deltaHistoryMs: List<double>.unmodifiable(_deltaHistoryMs),
      playedAtIso: DateTime.now().toUtc().toIso8601String(),
      syncedOnline: false,
      practiceMode: practiceMode,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _activeNoteIds.clear();
  }

  /// Exposed for unit testing / telemetry.
  double get lastNowMs => _lastNowMs;
  int get totalUnits => _totalUnits;
  bool get isDisposed => _disposed;
}
