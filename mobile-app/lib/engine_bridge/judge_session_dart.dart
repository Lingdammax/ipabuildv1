import 'dart:math' as math;

import '../core_types/interfaces.dart';
import '../core_types/models.dart';

/// Timing windows (in milliseconds) for authentic CHUNITHM v2.50 (X-VERSE) judgement.
///
/// All `JudgeTiming.ini` frame values are authored in **60Hz frames**
/// (`1.0 F@60 = 1000 / 60 = 16.666667 ms = 2.0 F@120`), evaluated in continuous
/// milliseconds regardless of 60Hz/120Hz polling rate:
/// - `[TAP.EASY]`:    JCR ±33.333ms (±2F), JUS ±66.667ms (±4F), ATK/MIS ±100.0ms (±6F), JHV ±16.667ms (±1F)
/// - `[EXT.EASY]`:    JCR ±100.0ms (±6F), JHV ±100.0ms (ONLY JC or MISS, zero FAST/LATE)
/// - `[FLICK.SLASH]`: JCR ±83.333ms (±5F, JHV ±5F -> zero FAST/LATE), JUS ±166.667ms (±10F), tap-only timeout -> LATE ATTACK
/// - `[KEEP]`:        OFFSET -8.333ms (-0.5F), JCR 50ms (3F), JUS 100ms (6F), ATK 150ms (9F), >150ms MISS (zero FAST/LATE)
/// - `[AIRHOLD]`:     OFFSET -8.333ms (-0.5F), JCR 200ms (12F), JUS 400ms (24F), ATK 600ms (36F), >600ms MISS (zero FAST/LATE)
/// - `[AIR.TAPUP]`:   JCR [-100*(LOG=6F), +150]ms, JUS [-83.33, +233.33]ms, ATK [-166.67, +316.67]ms
/// - `[AIR.FLICKUP]`: JCR [-100*, +200]ms, JUS [-83.33, +283.33]ms, ATK [-166.67, +366.67]ms
/// - `[AIR.TAPDOWN]` & `[AIR.ACTION]`: JCR ±100ms, JUS ±183.333ms, ATK ±266.667ms
/// - `[AIR.LADDER]` (`ALD` density > 0): JCR ±266.667ms (ONLY JC or MISS)
/// - `[MINE]`:        IN -35.0ms (-2.1F), OUT +16.667ms (+1.0F), exact lane (`tol = 0`), +1 unit
class JudgeTimingConfig {
  static const double msPerFrame = 1000.0 / 60.0;
  static const double jhvTapMs = 1000.0 / 60.0; // ±1.0 F@60 = ±16.666667 ms

  const JudgeTimingConfig({
    this.jcMs = 1000.0 / 30.0, // 33.333333 ms (2.0 F@60)
    this.jMs = 2000.0 / 30.0, // 66.666667 ms (4.0 F@60)
    this.aMs = 100.0, // 100.000 ms (6.0 F@60)
    this.mMs = 100.0, // 100.000 ms (6.0 F@60, no zombie gap)
    this.exTapMs = 100.0, // 100.000 ms (6.0 F@60)
    this.flickEarlyMs = 1000.0 / 6.0, // 166.666667 ms (10.0 F@60)
    this.flickJcMs = 500.0 / 6.0, // 83.333333 ms (5.0 F@60)
    this.flickJMs = 1000.0 / 6.0, // 166.666667 ms (10.0 F@60)
    this.flickAMs = 1000.0 / 6.0, // 166.666667 ms (10.0 F@60)
    this.keepOffsetMs = -1000.0 / 120.0, // -8.333333 ms (-0.5 F@60)
    this.keepJcMs = 50.0, // 3.0 F@60
    this.keepJMs = 100.0, // 6.0 F@60
    this.keepAMs = 150.0, // 9.0 F@60
    this.airHoldOffsetMs = -1000.0 / 120.0, // -8.333333 ms (-0.5 F@60)
    this.airHoldJcMs = 200.0, // 12.0 F@60
    this.airHoldJMs = 400.0, // 24.0 F@60
    this.airHoldAMs = 600.0, // 36.0 F@60
    this.airJcMs = 100.0, // 6.0 F@60 (AirDown / AirAction)
    this.airJMs = 1100.0 / 6.0, // 183.333333 ms (11.0 F@60)
    this.airAMs = 1600.0 / 6.0, // 266.666667 ms (16.0 F@60)
    this.airUpFastJcMs = 100.0, // LOG = 6 F@60 latch -> [-100, 0]ms
    this.airUpFastJMs = 500.0 / 6.0, // 83.333333 ms (-5.0 F@60)
    this.airUpFastAMs = 1000.0 / 6.0, // 166.666667 ms (-10.0 F@60)
    this.airUpLateJcMs = 150.0, // +9.0 F@60
    this.airUpLateJMs = 1400.0 / 6.0, // 233.333333 ms (+14.0 F@60)
    this.airUpLateAMs = 1900.0 / 6.0, // 316.666667 ms (+19.0 F@60)
    this.airFlickUpLateJcMs = 200.0, // +12.0 F@60
    this.airFlickUpLateJMs = 1700.0 / 6.0, // 283.333333 ms (+17.0 F@60)
    this.airFlickUpLateAMs = 2200.0 / 6.0, // 366.666667 ms (+22.0 F@60)
    this.airFlickDownLateJcMs = 150.0, // +9.0 F@60
    this.airFlickDownLateJMs = 1400.0 / 6.0, // 233.333333 ms (+14.0 F@60)
    this.airFlickDownLateAMs = 1900.0 / 6.0, // 316.666667 ms (+19.0 F@60)
    this.airLadderMs = 1600.0 / 6.0, // 266.666667 ms (±16.0 F@60)
    this.mineBeforeMs = 35.0, // -2.1 F@60
    this.mineAfterMs = 100.0 / 6.0, // +1.0 F@60 = 16.666667 ms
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
  final double keepOffsetMs;
  final double keepJcMs;
  final double keepJMs;
  final double keepAMs;
  final double airHoldOffsetMs;
  final double airHoldJcMs;
  final double airHoldJMs;
  final double airHoldAMs;
  final double airJcMs;
  final double airJMs;
  final double airAMs;
  final double airUpFastJcMs;
  final double airUpFastJMs;
  final double airUpFastAMs;
  final double airUpLateJcMs;
  final double airUpLateJMs;
  final double airUpLateAMs;
  final double airFlickUpLateJcMs;
  final double airFlickUpLateJMs;
  final double airFlickUpLateAMs;
  final double airFlickDownLateJcMs;
  final double airFlickDownLateJMs;
  final double airFlickDownLateAMs;
  final double airLadderMs;
  final double mineBeforeMs;
  final double mineAfterMs;
  final double holdGraceMs;
  final double judgeOffsetMs;
  final bool autoPlay;

  static const double _msPerFrame = msPerFrame;

  /// Serializes this timing configuration into the exact JSON schema accepted
  /// by native Rust `chuni_session_create` (`chuni_types::JudgeConfig`).
  ///
  /// Defaults to `laneToleranceHalfUnits = 0` (authentic `chusanApp.exe`
  /// `0x00c413b1` exact chart lane width, zero ±1 neighbor inflation).
  Map<String, dynamic> toNativeJudgeConfigJson({
    String skillGaugeMode = 'normal',
    double audioOffsetMs = 0.0,
    int laneToleranceHalfUnits = 0,
  }) =>
      <String, dynamic>{
        'tap': <String, double>{
          'justice_critical': jcMs,
          'justice': jMs,
          'attack': aMs,
          'miss': mMs,
        },
        'ex_tap': <String, double>{
          'justice_critical': exTapMs,
          'justice': exTapMs,
          'attack': exTapMs,
          'miss': exTapMs,
        },
        'flick': <String, double>{
          'justice_critical': flickJcMs,
          'justice': flickJMs,
          'attack': flickAMs,
          'miss': flickAMs,
        },
        'hold': <String, double>{
          'justice_critical': keepJcMs,
          'justice': keepJMs,
          'attack': keepAMs,
          'miss': keepAMs,
        },
        'slide': <String, double>{
          'justice_critical': keepJcMs,
          'justice': keepJMs,
          'attack': keepAMs,
          'miss': keepAMs,
        },
        'air': <String, double>{
          'justice_critical': airJcMs,
          'justice': airJMs,
          'attack': airAMs,
          'miss': airAMs,
        },
        'air_action': <String, double>{
          'justice_critical': airJcMs,
          'justice': airJMs,
          'attack': airAMs,
          'miss': airAMs,
        },
        'air_hold': <String, double>{
          'justice_critical': airHoldJcMs,
          'justice': airHoldJMs,
          'attack': airHoldAMs,
          'miss': airHoldAMs,
        },
        'air_crush': <String, double>{
          'justice_critical': airLadderMs,
          'justice': airLadderMs,
          'attack': airLadderMs,
          'miss': airLadderMs,
        },
        'mine': <String, double>{
          'justice_critical': mineBeforeMs,
          'justice': mineBeforeMs,
          'attack': mineBeforeMs,
          'miss': mineAfterMs,
        },
        'audio_offset_ms': audioOffsetMs,
        'judge_offset_ms': judgeOffsetMs,
        'lane_tolerance_half_units': laneToleranceHalfUnits,
        'skill_gauge_mode': skillGaugeMode,
      };

  /// Parses timing windows from a plaintext `JudgeTiming.ini` file (60Hz frame units).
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

    final tapSec =
        sections[hardMode ? 'TAP.HARD' : 'TAP.EASY'] ?? sections['TAP.EASY'] ?? const {};
    final extSec =
        sections[hardMode ? 'EXT.HARD' : 'EXT.EASY'] ?? sections['EXT.EASY'] ?? const {};
    final flickSec = sections['FLICK.SLASH'] ?? const {};
    final keepSec = sections['KEEP'] ?? const {};
    final airHoldSec = sections['AIRHOLD'] ?? const {};
    final airTapUpSec = sections['AIR.TAPUP'] ?? const {};
    final airFlickUpSec = sections['AIR.FLICKUP'] ?? const {};
    final airTapDownSec = sections['AIR.TAPDOWN'] ?? sections['AIR.ACTION'] ?? const {};
    final airFlickDownSec = sections['AIR.FLICKDOWN'] ?? const {};
    final airLadderSec = sections['AIR.LADDER'] ?? const {};
    final mineSec = sections['MINE'] ?? const {};
    final offsetSec = sections['OFFSET'] ?? const {};

    double framesToMs(Map<String, double> s, String key, double fallbackMs) {
      final v = s[key];
      if (v == null || v == 0) return fallbackMs;
      return v.abs() * _msPerFrame;
    }

    double signedFramesToMs(Map<String, double> s, String key, double fallbackMs) {
      final v = s[key];
      if (v == null) return fallbackMs;
      return v * _msPerFrame;
    }

    final jc = framesToMs(tapSec, 'LATE_JCR', 1000.0 / 30.0);
    final j = framesToMs(tapSec, 'LATE_JUS', 2000.0 / 30.0);
    final a = framesToMs(tapSec, 'LATE_ATK', 100.0);
    // Authentic `LATE_MIS` matches `LATE_ATK` (6F = 100.0ms) — never inflate by +33.33ms!
    final m = framesToMs(tapSec, 'LATE_MIS', a);

    final ex = framesToMs(extSec, 'LATE_JCR', a);
    final flickEarly = framesToMs(flickSec, 'FAST_ATK', 1000.0 / 6.0);
    final flickJc = framesToMs(flickSec, 'LATE_JCR', 500.0 / 6.0);
    final flickJ = math.max(framesToMs(flickSec, 'LATE_JUS', 1000.0 / 6.0), flickJc);
    final flickA = math.max(framesToMs(flickSec, 'LATE_ATK', flickJ), flickJ);

    final keepOffset = signedFramesToMs(keepSec, 'OFFSET', -1000.0 / 120.0);
    final keepJc = framesToMs(keepSec, 'KEEP_JCR', 50.0);
    final keepJ = math.max(framesToMs(keepSec, 'KEEP_JUS', 100.0), keepJc);
    final keepA = math.max(framesToMs(keepSec, 'KEEP_ATK', 150.0), keepJ);

    final airHoldOffset = signedFramesToMs(airHoldSec, 'OFFSET', -1000.0 / 120.0);
    final airHoldJc = framesToMs(airHoldSec, 'KEEP_JCR', 200.0);
    final airHoldJ = math.max(framesToMs(airHoldSec, 'KEEP_JUS', 400.0), airHoldJc);
    final airHoldA = math.max(framesToMs(airHoldSec, 'KEEP_ATK', 600.0), airHoldJ);

    final airJc = framesToMs(airTapDownSec, 'LATE_JCR', 100.0);
    final airJ = math.max(framesToMs(airTapDownSec, 'LATE_JUS', 1100.0 / 6.0), airJc);
    final airA = math.max(framesToMs(airTapDownSec, 'LATE_ATK', 1600.0 / 6.0), airJ);

    final airUpLog = framesToMs(airTapUpSec, 'LOG', 100.0);
    final airUpFastJ = framesToMs(airTapUpSec, 'FAST_JUS', 500.0 / 6.0);
    final airUpFastA = framesToMs(airTapUpSec, 'FAST_ATK', 1000.0 / 6.0);
    final airUpLateJc = framesToMs(airTapUpSec, 'LATE_JCR', 150.0);
    final airUpLateJ = math.max(framesToMs(airTapUpSec, 'LATE_JUS', 1400.0 / 6.0), airUpLateJc);
    final airUpLateA = math.max(framesToMs(airTapUpSec, 'LATE_ATK', 1900.0 / 6.0), airUpLateJ);

    final airFlickUpLateJc = framesToMs(airFlickUpSec, 'LATE_JCR', 200.0);
    final airFlickUpLateJ = math.max(
      framesToMs(airFlickUpSec, 'LATE_JUS', 1700.0 / 6.0),
      airFlickUpLateJc,
    );
    final airFlickUpLateA = math.max(
      framesToMs(airFlickUpSec, 'LATE_ATK', 2200.0 / 6.0),
      airFlickUpLateJ,
    );

    final airFlickDownLateJc = framesToMs(airFlickDownSec, 'LATE_JCR', 150.0);
    final airFlickDownLateJ = math.max(
      framesToMs(airFlickDownSec, 'LATE_JUS', 1400.0 / 6.0),
      airFlickDownLateJc,
    );
    final airFlickDownLateA = math.max(
      framesToMs(airFlickDownSec, 'LATE_ATK', 1900.0 / 6.0),
      airFlickDownLateJ,
    );

    final airLadder = framesToMs(airLadderSec, 'LATE_JCR', 1600.0 / 6.0);

    final mineIn = framesToMs(mineSec, 'IN', 35.0);
    final mineOut = framesToMs(mineSec, 'OUT', 100.0 / 6.0);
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
      keepOffsetMs: keepOffset,
      keepJcMs: keepJc,
      keepJMs: keepJ,
      keepAMs: keepA,
      airHoldOffsetMs: airHoldOffset,
      airHoldJcMs: airHoldJc,
      airHoldJMs: airHoldJ,
      airHoldAMs: airHoldA,
      airJcMs: airJc,
      airJMs: airJ,
      airAMs: airA,
      airUpFastJcMs: airUpLog,
      airUpFastJMs: airUpFastJ,
      airUpFastAMs: airUpFastA,
      airUpLateJcMs: airUpLateJc,
      airUpLateJMs: airUpLateJ,
      airUpLateAMs: airUpLateA,
      airFlickUpLateJcMs: airFlickUpLateJc,
      airFlickUpLateJMs: airFlickUpLateJ,
      airFlickUpLateAMs: airFlickUpLateA,
      airFlickDownLateJcMs: airFlickDownLateJc,
      airFlickDownLateJMs: airFlickDownLateJ,
      airFlickDownLateAMs: airFlickDownLateA,
      airLadderMs: airLadder,
      mineBeforeMs: mineIn,
      mineAfterMs: mineOut,
      holdGraceMs: keepA,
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
    final resolvedKeepAMs = readNum(
      'keepAMs',
      'keep_a_ms',
      readNum('holdGraceMs', 'hold_grace_ms', base.keepAMs),
    );

    return JudgeTimingConfig(
      jcMs: readNum('jcMs', 'jc_ms', base.jcMs),
      jMs: readNum('jMs', 'j_ms', base.jMs),
      aMs: resolvedAMs,
      mMs: readNum('mMs', 'm_ms', hasExplicitAMs ? resolvedAMs : base.mMs),
      exTapMs: readNum(
        'exTapMs',
        'ex_tap_ms',
        hasExplicitAMs ? resolvedAMs : base.exTapMs,
      ),
      flickEarlyMs: readNum('flickEarlyMs', 'flick_early_ms', base.flickEarlyMs),
      flickJcMs: readNum('flickJcMs', 'flick_jc_ms', base.flickJcMs),
      flickJMs: readNum('flickJMs', 'flick_j_ms', base.flickJMs),
      flickAMs: readNum('flickAMs', 'flick_a_ms', base.flickAMs),
      keepOffsetMs: readNum('keepOffsetMs', 'keep_offset_ms', base.keepOffsetMs),
      keepJcMs: readNum('keepJcMs', 'keep_jc_ms', base.keepJcMs),
      keepJMs: readNum('keepJMs', 'keep_j_ms', base.keepJMs),
      keepAMs: resolvedKeepAMs,
      airHoldOffsetMs:
          readNum('airHoldOffsetMs', 'air_hold_offset_ms', base.airHoldOffsetMs),
      airHoldJcMs: readNum('airHoldJcMs', 'air_hold_jc_ms', base.airHoldJcMs),
      airHoldJMs: readNum('airHoldJMs', 'air_hold_j_ms', base.airHoldJMs),
      airHoldAMs: readNum('airHoldAMs', 'air_hold_a_ms', base.airHoldAMs),
      airJcMs: readNum('airJcMs', 'air_jc_ms', base.airJcMs),
      airJMs: readNum('airJMs', 'air_j_ms', base.airJMs),
      airAMs: readNum('airAMs', 'air_a_ms', base.airAMs),
      airUpFastJcMs: readNum('airUpFastJcMs', 'air_up_fast_jc_ms', base.airUpFastJcMs),
      airUpFastJMs: readNum('airUpFastJMs', 'air_up_fast_j_ms', base.airUpFastJMs),
      airUpFastAMs: readNum('airUpFastAMs', 'air_up_fast_a_ms', base.airUpFastAMs),
      airUpLateJcMs: readNum('airUpLateJcMs', 'air_up_late_jc_ms', base.airUpLateJcMs),
      airUpLateJMs: readNum('airUpLateJMs', 'air_up_late_j_ms', base.airUpLateJMs),
      airUpLateAMs: readNum('airUpLateAMs', 'air_up_late_a_ms', base.airUpLateAMs),
      airFlickUpLateJcMs: readNum(
        'airFlickUpLateJcMs',
        'air_flick_up_late_jc_ms',
        base.airFlickUpLateJcMs,
      ),
      airFlickUpLateJMs: readNum(
        'airFlickUpLateJMs',
        'air_flick_up_late_j_ms',
        base.airFlickUpLateJMs,
      ),
      airFlickUpLateAMs: readNum(
        'airFlickUpLateAMs',
        'air_flick_up_late_a_ms',
        base.airFlickUpLateAMs,
      ),
      airFlickDownLateJcMs: readNum(
        'airFlickDownLateJcMs',
        'air_flick_down_late_jc_ms',
        base.airFlickDownLateJcMs,
      ),
      airFlickDownLateJMs: readNum(
        'airFlickDownLateJMs',
        'air_flick_down_late_j_ms',
        base.airFlickDownLateJMs,
      ),
      airFlickDownLateAMs: readNum(
        'airFlickDownLateAMs',
        'air_flick_down_late_a_ms',
        base.airFlickDownLateAMs,
      ),
      airLadderMs: readNum('airLadderMs', 'air_ladder_ms', base.airLadderMs),
      mineBeforeMs: readNum('mineBeforeMs', 'mine_before_ms', base.mineBeforeMs),
      mineAfterMs: readNum('mineAfterMs', 'mine_after_ms', base.mineAfterMs),
      holdGraceMs: resolvedKeepAMs,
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

/// Precomputed authentic `chusanApp.exe` (`0x011f0cd0` + `0x00c3cc69`) per-lane
/// timing bounds for a `CUT = 1` ground head-judged note (`Tap`, `ExTap`,
/// `HoldHead`, `SlideHead`).
class NoteLaneWindows {
  const NoteLaneWindows({
    required this.laneFastMis,
    required this.laneLateMis,
    required this.maxLateMis,
  });

  /// Per-lane (`0..15`) clamped earliest hittable delta in ms (`<= 0.0`).
  final List<double> laneFastMis;

  /// Per-lane (`0..15`) clamped latest hittable delta in ms (`>= 0.0`).
  final List<double> laneLateMis;

  /// Latest hittable delta across all exact covered lanes of this note.
  final double maxLateMis;
}

class _NoteTracker {
  _NoteTracker(this.note, {this.cutWindows})
      : sustainTicks = DartJudgeSession.extractSustainTicks(note),
        hasSustainBody = DartJudgeSession.hasSustainBody(note);

  final ChartNote note;
  final NoteLaneWindows? cutWindows;
  final List<double> sustainTicks;
  final bool hasSustainBody;
  _NoteRunState state = _NoteRunState.pending;
  int nextTickIndex = 0;
  double lastHeldMs = -1e9;
  bool isCurrentlyHeld = false;
  bool flickTouched = false;
  bool flickSlashedEarly = false;
  double flickMinCentroid = 0.0;
  double flickMaxCentroid = 0.0;
  double flickLastCentroid = 0.0;
  int flickLastActiveLanes16 = 0;
  double flickTouchDeltaMs = 0.0;
}

/// Clean-room pure Dart real-time judgement state machine.
///
/// Implements exact authentic 1,010,000-point CHUNITHM integer-floor scoring:
/// - JC = 101, J = 100, A = 50, M = 0 (`weightX100`)
/// - `score = ((earnedWeightX100 * 10000) ~/ totalUnits).clamp(0, 1010000)`.
class DartJudgeSession implements ChuniJudgeSession {
  DartJudgeSession({
    required this.chart,
    this.config = const JudgeTimingConfig(),
  }) : _trackers = _buildTrackers(chart.notes, config) {
    int units = 0;
    for (final tracker in _trackers) {
      final n = tracker.note;
      _noteById[n.id] = n;
      if (n.isAirCrush) {
        // Decorative `ALD` (`density == 0`, empty `tickTimesMs`) contributes 0 units;
        // playable `ALD` (`density > 0`) contributes `tickTimesMs.length` units.
        units += n.tickTimesMs.length;
      } else if (_isSustainedNote(n.type)) {
        units += (n.omitHeadJudge ? 0 : 1) + tracker.sustainTicks.length;
        if (n.type != NoteType.airHold && tracker.hasSustainBody) {
          final (tailLane, tailWidth) = sampleNoteLaneWidth(n, n.effectiveEndMs);
          _holdSlideTails.add((
            endMs: n.effectiveEndMs,
            exactLaneMask16: laneRangeMask16(tailLane, tailWidth, expand: 0),
          ));
        }
      } else {
        // Includes `NoteType.damage` (`MNE` = +1 judge unit, matching `.c2s` `T_JUDGE_ALL`).
        units += 1;
      }
    }
    _totalUnits = math.max(1, units);
  }

  static List<_NoteTracker> _buildTrackers(
    List<ChartNote> notes,
    JudgeTimingConfig config,
  ) {
    final cutList = computeAuthenticCutWindows(notes, config);
    return List<_NoteTracker>.generate(
      notes.length,
      (i) => _NoteTracker(notes[i], cutWindows: cutList[i]),
      growable: false,
    );
  }

  /// Whether [note] is a `CUT = 1` ground head-judged note (`Tap`, `ExTap`,
  /// non-omitted `HoldHead` / `SlideHead`). `Flick` (`CUT = 0`), `Damage`, and
  /// `Air*` notes do NOT participate in `CUT` overlap clamping.
  static bool isCutEligibleHead(ChartNote note) {
    if (note.type == NoteType.tap || note.type == NoteType.exTap) return true;
    if ((note.type == NoteType.hold ||
            note.type == NoteType.slide ||
            note.type == NoteType.slideCurve) &&
        !note.omitHeadJudge) {
      return true;
    }
    return false;
  }

  /// Exact `chusanApp.exe` `FumenData::calcNoteOverlaps` (`0x011f0cd0`) +
  /// `JudgeTapChecker::init` (`0x00c3cc69`) chart-load overlap window clamping:
  /// 1. Pairwise `0.5 * (t2 - t1)` bisection on exact shared lanes (`tol = 0`)
  ///    for `CUT = 1` pairs with `0 < t2 - t1 < |FAST_MIS(N2)| + LATE_MIS(N1)`.
  /// 2. `MINIMALIZE = 1` propagation (non-Ex notes only) of
  ///    `max(|FAST_FIX|, minPrevCut)` & `max(LATE_FIX, minNextCut)` across all
  ///    covered lanes of the note.
  /// 3. Per-lane clamping floored at `FAST_FIX = -33.333ms` / `LATE_FIX = +33.333ms`
  ///    for non-Ex notes (preserving `JCR` unconditionally) and `±exTapMs` for Ex.
  static List<NoteLaneWindows?> computeAuthenticCutWindows(
    List<ChartNote> notes,
    JudgeTimingConfig config,
  ) {
    final result = List<NoteLaneWindows?>.filled(notes.length, null);
    final eligible = <int>[];
    for (int i = 0; i < notes.length; i++) {
      if (isCutEligibleHead(notes[i])) {
        eligible.add(i);
      }
    }
    if (eligible.isEmpty) return result;

    // Sort eligible indices by target time ascending for O(N * window) pairwise scan.
    eligible.sort((a, b) => notes[a].timeMs.compareTo(notes[b].timeMs));

    final m = eligible.length;
    final isEx = List<bool>.filled(m, false);
    final baseFast = List<double>.filled(m, 0.0);
    final baseLate = List<double>.filled(m, 0.0);
    final fastFixAbs = List<double>.filled(m, 0.0);
    final lateFixAbs = List<double>.filled(m, 0.0);
    final lStart = List<int>.filled(m, 0);
    final lEnd = List<int>.filled(m, 0);
    final hasPrev = List<List<bool>>.generate(m, (_) => List<bool>.filled(16, false));
    final prevCut = List<List<double>>.generate(m, (_) => List<double>.filled(16, double.infinity));
    final hasNext = List<List<bool>>.generate(m, (_) => List<bool>.filled(16, false));
    final nextCut = List<List<double>>.generate(m, (_) => List<double>.filled(16, double.infinity));

    double maxBaseFast = 0.0;
    double maxBaseLate = 0.0;
    for (int k = 0; k < m; k++) {
      final n = notes[eligible[k]];
      final ex = n.type == NoteType.exTap || n.isEx;
      isEx[k] = ex;
      baseFast[k] = ex ? config.exTapMs : config.aMs;
      baseLate[k] = ex ? config.exTapMs : config.mMs;
      fastFixAbs[k] = ex ? config.exTapMs : config.jcMs;
      lateFixAbs[k] = ex ? config.exTapMs : config.jcMs;
      if (baseFast[k] > maxBaseFast) maxBaseFast = baseFast[k];
      if (baseLate[k] > maxBaseLate) maxBaseLate = baseLate[k];
      final s = n.lane.clamp(0, 15);
      final e = (n.lane + n.width - 1).clamp(s, 15);
      lStart[k] = s;
      lEnd[k] = e;
    }
    final maxPairWindow = maxBaseFast + maxBaseLate;

    // Step 1 (`0x011f0dc2..0x011f0fcd`): Pairwise exact-lane overlap bisection (`CUT = 1`).
    for (int a = 0; a < m; a++) {
      final t1 = notes[eligible[a]].timeMs;
      for (int b = a + 1; b < m; b++) {
        final dt = notes[eligible[b]].timeMs - t1;
        if (dt <= 0.5) continue; // Simultaneous chords (`t1 == t2`) are never cut.
        if (dt >= maxPairWindow) break;
        if (dt >= baseLate[a] + baseFast[b]) continue;

        final ovStart = math.max(lStart[a], lStart[b]);
        final ovEnd = math.min(lEnd[a], lEnd[b]);
        if (ovStart > ovEnd) continue; // Disjoint lanes (`tol = 0`) -> no cut!

        final halfDt = 0.5 * dt;
        for (int l = ovStart; l <= ovEnd; l++) {
          hasNext[a][l] = true;
          if (halfDt < nextCut[a][l]) nextCut[a][l] = halfDt;
          hasPrev[b][l] = true;
          if (halfDt < prevCut[b][l]) prevCut[b][l] = halfDt;
        }
      }
    }

    // Step 2 (`0x011f0fd3..0x011f1168`): `MINIMALIZE = 1` full-width propagation (non-Ex only).
    for (int k = 0; k < m; k++) {
      if (isEx[k]) continue; // `[EXT.*] MINIMALIZE = 0` skips full-width propagation.
      final s = lStart[k];
      final e = lEnd[k];

      bool anyPrev = false;
      double minPrev = double.infinity;
      for (int l = s; l <= e; l++) {
        if (hasPrev[k][l]) {
          anyPrev = true;
          if (prevCut[k][l] < minPrev) minPrev = prevCut[k][l];
        }
      }
      if (anyPrev) {
        final propPrev = math.max(fastFixAbs[k], minPrev);
        for (int l = 0; l < 16; l++) {
          hasPrev[k][l] = true;
          prevCut[k][l] = propPrev;
        }
      }

      bool anyNext = false;
      double minNext = double.infinity;
      for (int l = s; l <= e; l++) {
        if (hasNext[k][l]) {
          anyNext = true;
          if (nextCut[k][l] < minNext) minNext = nextCut[k][l];
        }
      }
      if (anyNext) {
        final propNext = math.max(lateFixAbs[k], minNext);
        for (int l = 0; l < 16; l++) {
          hasNext[k][l] = true;
          nextCut[k][l] = propNext;
        }
      }
    }

    // Step 3 (`0x00c3cc69..0x00c3cd56`): Per-lane window clamping with `FAST_FIX`/`LATE_FIX` floor.
    for (int k = 0; k < m; k++) {
      final laneFastMis = List<double>.filled(16, -baseFast[k]);
      final laneLateMis = List<double>.filled(16, baseLate[k]);
      for (int l = 0; l < 16; l++) {
        if (hasPrev[k][l]) {
          final clampFast = math.min(-prevCut[k][l], -fastFixAbs[k]);
          laneFastMis[l] = math.max(-baseFast[k], clampFast);
        }
        if (hasNext[k][l]) {
          final clampLate = math.max(nextCut[k][l], lateFixAbs[k]);
          laneLateMis[l] = math.min(baseLate[k], clampLate);
        }
      }
      double maxLate = 0.0;
      for (int l = lStart[k]; l <= lEnd[k]; l++) {
        if (laneLateMis[l] > maxLate) maxLate = laneLateMis[l];
      }
      result[eligible[k]] = NoteLaneWindows(
        laneFastMis: laneFastMis,
        laneLateMis: laneLateMis,
        maxLateMis: maxLate,
      );
    }

    return result;
  }

  final CompiledChart chart;
  final JudgeTimingConfig config;
  final List<_NoteTracker> _trackers;
  final Map<int, ChartNote> _noteById = <int, ChartNote>{};

  late final int _totalUnits;

  int _judgedUnits = 0;
  int _earnedWeightX100 = 0;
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

  /// Post-Hold/Slide release immunity window against Damage/Mine notes (50ms).
  static const double minePostHoldImmunityMs = 50.0;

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

  /// Authentic `chusanApp.exe` / `JudgeTiming.ini` horizontal hit mask for
  /// sustained ground bodies:
  /// - `Hold` (`0x00c4de91`): exact `[lane, lane + width)` (`tol = 0`).
  /// - `Slide` (`[SLIDE.01..03]` `width <= 3`): `±0.45` lane expansion (`+0.9` total).
  /// - `Slide` (`[SLIDE.04..16]` `width >= 4`): exact `[lane, lane + width)` (`tol = 0`).
  static int sustainBodyLaneMask16(NoteType type, double lane, double width) {
    final effWidth = math.max(1.0, width);
    final isSlide = type == NoteType.slide || type == NoteType.slideCurve;
    final pad = (isSlide && effWidth <= 3.0 + 1e-6) ? 0.45 : 0.0;
    final start = (lane - pad + 1e-4).floor().clamp(0, 15);
    final end = (lane + effWidth + pad - 1e-4).ceil().clamp(1, 16);
    int mask = 0;
    for (int i = start; i < end; i++) {
      mask |= (1 << i);
    }
    return mask;
  }

  /// 32-cell equivalent of [sustainBodyLaneMask16].
  static int sustainBodyCellMask32(NoteType type, double lane, double width) {
    final lanes16 = sustainBodyLaneMask16(type, lane, width);
    int mask = 0;
    for (int i = 0; i < 16; i++) {
      if ((lanes16 & (1 << i)) != 0) {
        mask |= (3 << (i * 2));
      }
    }
    return mask;
  }

  /// Computes the horizontal touch centroid in lane coordinates (`l + 0.5` for
  /// each active lane `l in 0..15`), matching `chusanApp.exe` `0x00c44800`
  /// Flick centroid tracking (`-0.5` / `16.5` outer-edge escape = exact `1.0` lane).
  static double? computeLaneCentroid16(int laneMask16) {
    final m = laneMask16 & 0xFFFF;
    if (m == 0) return null;
    double sum = 0.0;
    int count = 0;
    for (int l = 0; l < 16; l++) {
      if ((m & (1 << l)) != 0) {
        sum += l + 0.5;
        count++;
      }
    }
    return count == 0 ? null : sum / count;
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

    double? airUpConsumedTimeMs;
    double? airDownConsumedTimeMs;
    double? airActionConsumedTimeMs;
    final frameEvents = <JudgeEvent>[];

    int mineImmuneLaneMask16 = 0;
    final maxLookaheadMs = math.max(
          math.max(config.airAMs, config.airFlickUpLateAMs),
          math.max(
            config.airLadderMs,
            math.max(config.mMs, config.flickEarlyMs),
          ),
        ) +
        50.0;

    // Authentic `chusanApp.exe` `NotesManager::updateJudge` (`0x00b444d0..0x00b44564`)
    // Pass 1: Freeze `earliestTargetMsPerLane[0..15]` across all pending `CUT = 1`
    // ground head notes currently inside their exact-lane (`tol = 0`) clamped windows.
    final earliestTargetMsPerLane = List<double>.filled(16, double.infinity);

    if (!config.autoPlay) {
      for (final tail in _holdSlideTails) {
        if (t >= tail.endMs - 1.0 &&
            t <= tail.endMs + minePostHoldImmunityMs) {
          mineImmuneLaneMask16 |= tail.exactLaneMask16;
        }
      }

      for (final tracker in _trackers) {
        if (tracker.state != _NoteRunState.pending) continue;
        final cw = tracker.cutWindows;
        if (cw == null) continue;
        final note = tracker.note;
        if (note.timeMs > t + maxLookaheadMs) break;

        final delta = t - note.timeMs;
        final lStart = note.lane.clamp(0, 15);
        final lEnd = (note.lane + note.width - 1).clamp(lStart, 15);
        for (int l = lStart; l <= lEnd; l++) {
          if (delta >= cw.laneFastMis[l] && delta <= cw.laneLateMis[l]) {
            if (note.timeMs < earliestTargetMsPerLane[l]) {
              earliestTargetMsPerLane[l] = note.timeMs;
            }
          }
        }
      }
    }

    // Pass 2 (`0x00b44580..0x00b4458d`): Evaluate all notes against the frozen
    // `earliestTargetMsPerLane[0..15]` arbitration table (zero ±1 neighbor fallback).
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
            laneRisingMask16,
            earliestTargetMsPerLane,
            frameEvents,
          );
          break;

        case NoteType.exTap:
          _stepExTap(
            tracker,
            t,
            laneRisingMask16,
            earliestTargetMsPerLane,
            frameEvents,
          );
          break;

        case NoteType.flick:
          _stepFlick(
            tracker,
            t,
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
            laneRisingMask16,
            earliestTargetMsPerLane,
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
        _recordJudge(
          note: note,
          kind: JudgeKind.justiceCritical,
          deltaMs: 0.0,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: false,
        );
        _markCompleted(tracker);
      }
      return;
    }

    if (note.isAirCrush) {
      final ticks = note.tickTimesMs;
      if (ticks.isEmpty) {
        // Decorative visual-only ALD (`density == 0`): 0 judge units!
        if (t >= note.effectiveEndMs) {
          _markCompleted(tracker);
        }
        return;
      }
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
      }
      return;
    }

    if (tracker.state == _NoteRunState.pending) {
      if (t >= note.timeMs) {
        if (!note.omitHeadJudge) {
          _recordJudge(
            note: note,
            kind: JudgeKind.justiceCritical,
            deltaMs: 0.0,
            nowMs: t,
            outEvents: outEvents,
            recordTiming: false,
          );
        }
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

  /// Checks whether any exact covered lane (`tol = 0`) of [tracker] has a
  /// rising trigger `isLaneTrigger(l)` (`laneRisingMask16`), lies inside that
  /// lane's `CUT`-clamped `[laneFastMis[l], laneLateMis[l]]`, and matches the
  /// frame-frozen `earliestTargetMsPerLane[l]` (`0x00c3f18d..0x00c3f1b3`).
  static bool _matchesAuthenticTapTrigger({
    required _NoteTracker tracker,
    required double delta,
    required int laneRisingMask16,
    required List<double> earliestTargetMsPerLane,
  }) {
    if (laneRisingMask16 == 0) return false;
    final cw = tracker.cutWindows;
    if (cw == null) return false;
    final note = tracker.note;
    final lStart = note.lane.clamp(0, 15);
    final lEnd = (note.lane + note.width - 1).clamp(lStart, 15);
    for (int l = lStart; l <= lEnd; l++) {
      if ((laneRisingMask16 & (1 << l)) == 0) continue;
      if (delta < cw.laneFastMis[l] || delta > cw.laneLateMis[l]) continue;
      if ((note.timeMs - earliestTargetMsPerLane[l]).abs() <= 1.0) {
        return true;
      }
    }
    return false;
  }

  void _stepTap(
    _NoteTracker tracker,
    double t,
    int laneRisingMask16,
    List<double> earliestTargetMsPerLane,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final cw = tracker.cutWindows!;
    final delta = t - note.timeMs;

    if (delta > cw.maxLateMis) {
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

    if (_matchesAuthenticTapTrigger(
      tracker: tracker,
      delta: delta,
      laneRisingMask16: laneRisingMask16,
      earliestTargetMsPerLane: earliestTargetMsPerLane,
    )) {
      final kind = _classifyTap(delta.abs());
      _recordJudge(
        note: note,
        kind: kind,
        deltaMs: delta,
        nowMs: t,
        outEvents: outEvents,
        recordTiming: kind != JudgeKind.miss,
      );
      _markCompleted(tracker);
    }
  }

  void _stepExTap(
    _NoteTracker tracker,
    double t,
    int laneRisingMask16,
    List<double> earliestTargetMsPerLane,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final cw = tracker.cutWindows!;
    final delta = t - note.timeMs;

    // Untouched past +exTapMs -> MISS (the ONLY non-JC verdict for ExTap).
    if (delta > cw.maxLateMis) {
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

    // Authentic `CharaTapNote` (`vtable 0x01915310` -> `NotesBase::judgeTap`
    // `0x00c3f0a0`): strictly requires `isLaneTrigger` rising edge on exact
    // chart lanes (`tol = 0`, including cross-cell scrub or upper/lower row
    // split — NEVER motionless held auto-hit!).
    if (_matchesAuthenticTapTrigger(
      tracker: tracker,
      delta: delta,
      laneRisingMask16: laneRisingMask16,
      earliestTargetMsPerLane: earliestTargetMsPerLane,
    )) {
      _recordJudge(
        note: note,
        kind: JudgeKind.justiceCritical,
        deltaMs: 0.0,
        nowMs: t,
        outEvents: outEvents,
        recordTiming: false,
      );
      _markCompleted(tracker);
    }
  }

  /// Authentic CHUNITHM arcade Flick (浅蓝键) `[FLICK.SLASH]` classifier:
  /// - `deltaMs in [-cfg.flickJcMs, +cfg.flickJcMs]` (`±83.333ms`, `±5F@60`):
  ///   `JudgeKind.justiceCritical` with `deltaMs = 0.0` (`JHV == JCR` -> ZERO FAST & ZERO LATE!).
  /// - `deltaMs < -cfg.flickJcMs` (early swipe + lift before `-83.333ms`):
  ///   `JudgeKind.justice` (`FAST JUSTICE`, `deltaMs < 0`).
  /// - `deltaMs in (+cfg.flickJcMs, +cfg.flickJMs]` (`+83.333..+166.667ms`):
  ///   `JudgeKind.justice` (`LATE JUSTICE`, `deltaMs > 0`).
  /// - `deltaMs > cfg.flickJMs` (only if custom config has `flickAMs > flickJMs`):
  ///   `JudgeKind.attack` (`LATE ATTACK`, `deltaMs > 0`).
  static ({JudgeKind kind, double deltaMs}) classifyAuthenticFlickSlide(
    double deltaMs,
    JudgeTimingConfig cfg,
  ) {
    if (deltaMs.abs() <= cfg.flickJcMs) {
      return (kind: JudgeKind.justiceCritical, deltaMs: 0.0);
    }
    if (deltaMs < -cfg.flickJcMs) {
      return (kind: JudgeKind.justice, deltaMs: deltaMs);
    }
    if (deltaMs <= cfg.flickJMs) {
      return (kind: JudgeKind.justice, deltaMs: deltaMs);
    }
    return (kind: JudgeKind.attack, deltaMs: deltaMs);
  }

  /// Authentic CHUNITHM arcade `[FLICK.TAP]` tap-only timeout classifier:
  /// If Point 1 (initial contact) latched inside `[-cfg.flickEarlyMs, +cfg.flickAMs]`
  /// but the player never slid laterally to a 2nd lane before the late window
  /// closed (`> +166.667ms`), resolves to `LATE ATTACK` (`JudgeKind.attack`,
  /// `deltaMs >= cfg.flickAMs`, `isLate == true`, `isFast == false`).
  static ({JudgeKind kind, double deltaMs}) classifyAuthenticFlickTapOnlyTimeout(
    double deltaMs,
    JudgeTimingConfig cfg,
  ) {
    return (
      kind: JudgeKind.attack,
      deltaMs: math.max(cfg.flickAMs, deltaMs),
    );
  }

  void _stepFlick(
    _NoteTracker tracker,
    double t,
    int currentLaneMask16,
    int laneRisingMask16,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final delta = t - note.timeMs;

    // Window expired (`dt > flickAMs`, default +166.667ms):
    // - If early-slashed & held across -> JC (`deltaMs = 0.0`, zero FAST/LATE).
    // - If Stage 1 touched without >= 1.0 lane cross-frame centroid slide -> `LATE ATTACK`.
    // - If untouched -> `MISS`.
    if (delta > config.flickAMs) {
      if (tracker.flickSlashedEarly) {
        _recordJudge(
          note: note,
          kind: JudgeKind.justiceCritical,
          deltaMs: 0.0,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: false,
        );
      } else if (tracker.flickTouched) {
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

    // Active `[FLICK.SLASH]` window: `[-flickEarlyMs, +flickAMs]` (`±166.667ms`, `CUT = 0`).
    if (delta >= -config.flickEarlyMs && delta <= config.flickAMs) {
      // Stage 1 uses exact chart lane span (`tol = 0`, `0x00c4465f..0x00c44696`).
      // Stage 2 tracks touch centroid inside `WIDTH = w + 2` (`expand: 1`, `0x00c44772`).
      final exactSpan = laneSpanMask16(note.lane, note.width, expand: 0);
      final stage2Span = laneSpanMask16(note.lane, note.width, expand: 1);
      final activeInStage2 = currentLaneMask16 & stage2Span;

      // Early slash already completed while `delta < -flickJcMs`:
      // - If finger stays in `stage2Span` into `[-flickJcMs, +flickJcMs]` -> JC (0 FAST/LATE)!
      // - If finger lifts off `stage2Span` completely while still `< -flickJcMs` -> FAST JUSTICE!
      if (tracker.flickSlashedEarly) {
        if (delta >= -config.flickJcMs) {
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
        if (activeInStage2 == 0) {
          _recordJudge(
            note: note,
            kind: JudgeKind.justice,
            deltaMs: delta,
            nowMs: t,
            outEvents: outEvents,
            recordTiming: true,
          );
          _markCompleted(tracker);
          return;
        }
        return;
      }

      void commitSlash(double slashDelta) {
        if (slashDelta < -config.flickJcMs) {
          tracker.flickSlashedEarly = true;
          return;
        }
        final verdict = classifyAuthenticFlickSlide(slashDelta, config);
        _recordJudge(
          note: note,
          kind: verdict.kind,
          deltaMs: verdict.deltaMs,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: verdict.kind != JudgeKind.justiceCritical,
        );
        _markCompleted(tracker);
      }

      // Stage 1 (`0x00c446a9`): Requires `isLaneTrigger` rising edge on exact span `[lane..lane+w-1]`.
      // Records initial touch centroid and ALWAYS waits for cross-frame displacement (no single-frame shortcut!).
      if (!tracker.flickTouched) {
        final triggerInExact = laneRisingMask16 & exactSpan;
        if (triggerInExact != 0) {
          final seedMask = activeInStage2 != 0 ? activeInStage2 : triggerInExact;
          final cx = computeLaneCentroid16(seedMask)!;
          tracker.flickTouched = true;
          tracker.flickMinCentroid = cx;
          tracker.flickMaxCentroid = cx;
          tracker.flickLastCentroid = cx;
          tracker.flickLastActiveLanes16 = activeInStage2;
          tracker.flickTouchDeltaMs = delta;
        }
        return;
      }

      // Stage 2 (`0x00c44800..0x00c44943`): Cross-frame centroid displacement >= 1.0 lane
      // inside `[lane-1..lane+w]`, including outer-edge escape (`lane 0 -> -0.5`, `lane 15 -> 16.5`).
      if (activeInStage2 != 0) {
        final cx = computeLaneCentroid16(activeInStage2)!;
        if (cx < tracker.flickMinCentroid) tracker.flickMinCentroid = cx;
        if (cx > tracker.flickMaxCentroid) tracker.flickMaxCentroid = cx;
        tracker.flickLastCentroid = cx;
        tracker.flickLastActiveLanes16 = activeInStage2;
        if (tracker.flickMaxCentroid - tracker.flickMinCentroid >= 1.0 - 1e-6) {
          commitSlash(delta);
        }
      } else if (tracker.flickLastActiveLanes16 != 0) {
        // Outer-edge release escape: sliding off bezel past lane 0 jumps centroid to -0.5;
        // sliding off bezel past lane 15 jumps centroid to 16.5 (exact 1.0-lane escape).
        if (tracker.flickLastActiveLanes16 == (1 << 0)) {
          if (-0.5 < tracker.flickMinCentroid) tracker.flickMinCentroid = -0.5;
        } else if (tracker.flickLastActiveLanes16 == (1 << 15)) {
          if (16.5 > tracker.flickMaxCentroid) tracker.flickMaxCentroid = 16.5;
        }
        tracker.flickLastActiveLanes16 = 0;
        if (tracker.flickMaxCentroid - tracker.flickMinCentroid >= 1.0 - 1e-6) {
          commitSlash(delta);
        }
      }
    }
  }

  /// Evaluates authentic 4-tier `[KEEP]` / `[AIRHOLD]` sustain ticks with
  /// `OFFSET = -8.333ms` (`-0.5 F@60`), pre-tick grace, late re-catch, and
  /// zero `FAST`/`LATE` timing pollution (`recordTiming: false`, `deltaMs: 0.0`).
  void _evaluateSustainTicks({
    required _NoteTracker tracker,
    required double t,
    required double prevLastHeldMs,
    required bool Function(double tickMs) isTouchingForTick,
    required double keepOffsetMs,
    required double keepJcMs,
    required double keepJMs,
    required double keepAMs,
    required List<JudgeEvent> outEvents,
  }) {
    final note = tracker.note;
    final ticks = tracker.sustainTicks;
    while (tracker.nextTickIndex < ticks.length) {
      final tickMs = ticks[tracker.nextTickIndex];
      final effTickMs = tickMs + keepOffsetMs;
      if (t < effTickMs) break;

      final touchingNow = isTouchingForTick(tickMs);
      final lateDt = t - effTickMs;
      JudgeKind? verdict;

      if (touchingNow) {
        if (lateDt <= keepJcMs || prevLastHeldMs >= effTickMs - keepJcMs) {
          verdict = JudgeKind.justiceCritical;
        } else if (lateDt <= keepJMs) {
          verdict = JudgeKind.justice;
        } else if (lateDt <= keepAMs) {
          verdict = JudgeKind.attack;
        } else {
          verdict = JudgeKind.miss;
        }
      } else if (prevLastHeldMs >= effTickMs - keepJcMs) {
        // Released within `keepJcMs` (50ms ground / 200ms AirHold) before effTickMs -> JC!
        verdict = JudgeKind.justiceCritical;
      } else if (t > effTickMs + keepAMs) {
        // Past late re-catch window: grade by how recently finger was held before effTickMs.
        if (prevLastHeldMs >= effTickMs - keepJMs) {
          verdict = JudgeKind.justice;
        } else if (prevLastHeldMs >= effTickMs - keepAMs) {
          verdict = JudgeKind.attack;
        } else {
          verdict = JudgeKind.miss;
        }
      } else {
        // Still inside `(effTickMs, effTickMs + keepAMs]`: wait for late re-catch or timeout.
        break;
      }

      tracker.nextTickIndex++;
      final (tickLane, tickWidth) = _sampleLaneWidth(note, tickMs);
      _recordJudge(
        note: note,
        kind: verdict,
        deltaMs: 0.0,
        nowMs: t,
        outEvents: outEvents,
        recordTiming: false,
        overrideLane: tickLane.round().clamp(0, 15),
        overrideWidth: tickWidth.round().clamp(1, 16),
      );
    }
  }

  void _stepHoldOrSlide(
    _NoteTracker tracker,
    double t,
    int currentLaneMask16,
    int laneRisingMask16,
    List<double> earliestTargetMsPerLane,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;

    if (tracker.state == _NoteRunState.pending) {
      final delta = t - note.timeMs;

      if (note.omitHeadJudge) {
        if (delta >= 0.0) {
          if (tracker.hasSustainBody) {
            tracker.state = _NoteRunState.active;
            final (curLane, curWidth) = _sampleLaneWidth(note, t);
            final span = sustainBodyLaneMask16(note.type, curLane, curWidth);
            if ((currentLaneMask16 & span) != 0) {
              tracker.lastHeldMs = t;
              tracker.isCurrentlyHeld = true;
              if (t < note.effectiveEndMs) {
                _activeNoteIds.add(note.id);
              }
            }
          } else {
            _markCompleted(tracker);
          }
        }
        return;
      }

      // Authentic `HoldNote::updateHead` (`0x00c4e4f2`) & `SlideNote::updateHead`
      // (`0x00c32c74`) -> `NotesBase::judgeTap` (`0x00c3f0a0`): strictly requires
      // `isLaneTrigger` rising edge on exact chart lanes (`tol = 0`), obeying
      // `CUT`/`MINIMALIZE` windows and `earliestTargetMsPerLane[0..15]`.
      if (_matchesAuthenticTapTrigger(
        tracker: tracker,
        delta: delta,
        laneRisingMask16: laneRisingMask16,
        earliestTargetMsPerLane: earliestTargetMsPerLane,
      )) {
        final bool isExHit = note.isEx && delta.abs() <= config.exTapMs;
        final JudgeKind kind =
            isExHit ? JudgeKind.justiceCritical : _classifyTap(delta.abs());
        _recordJudge(
          note: note,
          kind: kind,
          deltaMs: isExHit ? 0.0 : delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: !isExHit && kind != JudgeKind.miss,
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

      final missBound = tracker.cutWindows?.maxLateMis ??
          (note.isEx ? config.exTapMs : config.mMs);
      if (delta > missBound) {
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
      final prevLastHeldMs = tracker.lastHeldMs;
      final (curLane, curWidth) = _sampleLaneWidth(note, t);
      final span = sustainBodyLaneMask16(note.type, curLane, curWidth);
      final isTouchingNow = (currentLaneMask16 & span) != 0;
      if (isTouchingNow) {
        tracker.lastHeldMs = t;
      }
      final withinVisualGrace = (t - tracker.lastHeldMs) <= config.keepJcMs;
      final isHeldNow = isTouchingNow || withinVisualGrace;
      tracker.isCurrentlyHeld = isHeldNow;

      if (isHeldNow && t < note.effectiveEndMs) {
        _activeNoteIds.add(note.id);
      } else {
        _activeNoteIds.remove(note.id);
      }

      _evaluateSustainTicks(
        tracker: tracker,
        t: t,
        prevLastHeldMs: prevLastHeldMs,
        isTouchingForTick: (tickMs) {
          final (tickLane, tickWidth) = _sampleLaneWidth(note, tickMs);
          final tickSpan = sustainBodyLaneMask16(note.type, tickLane, tickWidth);
          return (currentLaneMask16 & tickSpan) != 0;
        },
        keepOffsetMs: config.keepOffsetMs,
        keepJcMs: config.keepJcMs,
        keepJMs: config.keepJMs,
        keepAMs: config.keepAMs,
        outEvents: outEvents,
      );

      if (tracker.nextTickIndex >= tracker.sustainTicks.length &&
          t >= note.effectiveEndMs) {
        _markCompleted(tracker);
      }
    }
  }

  bool _isFlickOrSlideParent(ChartNote note) {
    final pid = note.parentNoteId;
    if (pid == null) return false;
    final parent = _noteById[pid];
    if (parent == null) return false;
    return parent.type == NoteType.flick ||
        parent.type == NoteType.slide ||
        parent.type == NoteType.slideCurve;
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
    final isDown = note.type == NoteType.airDown ||
        note.type == NoteType.airDownLeft ||
        note.type == NoteType.airDownRight;
    final flickParent = _isFlickOrSlideParent(note);

    // `P1-5` Asymmetric `JudgeTiming.ini` Air windows:
    // - `[AIR.TAPUP]`   / `[AIR.FLICKUP]`
    // - `[AIR.TAPDOWN]` / `[AIR.FLICKDOWN]`
    final double fastJcMs;
    final double fastJMs;
    final double fastAMs;
    final double lateJcMs;
    final double lateJMs;
    final double lateAMs;
    if (isDown) {
      fastJcMs = config.airJcMs;
      fastJMs = config.airJMs;
      fastAMs = config.airAMs;
      lateJcMs = flickParent ? config.airFlickDownLateJcMs : config.airJcMs;
      lateJMs = flickParent ? config.airFlickDownLateJMs : config.airJMs;
      lateAMs = flickParent ? config.airFlickDownLateAMs : config.airAMs;
    } else {
      fastJcMs = config.airUpFastJcMs;
      fastJMs = config.airUpFastJMs;
      fastAMs = config.airUpFastAMs;
      lateJcMs = flickParent ? config.airFlickUpLateJcMs : config.airUpLateJcMs;
      lateJMs = flickParent ? config.airFlickUpLateJMs : config.airUpLateJMs;
      lateAMs = flickParent ? config.airFlickUpLateAMs : config.airUpLateAMs;
    }

    if (delta > lateAMs) {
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

    if (delta >= -fastAMs && delta <= lateAMs) {
      final consumedAt = isDown ? airDownConsumedTimeMs : airUpConsumedTimeMs;
      final canUse =
          consumedAt == null || (note.timeMs - consumedAt).abs() <= 1.0;

      // `P0-7`: NEVER auto-hit AirDown on motionless raised hand (`airMask6 != 0 && delta >= 0`)!
      // For AirUp, allow passive high-beam presence `(airMask6 & 0x30) != 0` only in `[0, lateJcMs]`.
      final highBeamHeld = !isDown &&
          airMotion >= 0 &&
          (airMask6 & 0x30) != 0 &&
          delta >= 0.0 &&
          delta <= lateJcMs;
      final bool triggered = isDown
          ? (airMotionDown || airMotion < 0 || airFalling)
          : (airMotionUp || airMotion > 0 || airRising || highBeamHeld);

      if (canUse && triggered) {
        final JudgeKind kind;
        if (delta < 0.0) {
          final absD = -delta;
          if (absD <= fastJcMs) {
            kind = JudgeKind.justiceCritical;
          } else if (absD <= fastJMs) {
            kind = JudgeKind.justice;
          } else {
            kind = JudgeKind.attack;
          }
        } else {
          if (delta <= lateJcMs) {
            kind = JudgeKind.justiceCritical;
          } else if (delta <= lateJMs) {
            kind = JudgeKind.justice;
          } else {
            kind = JudgeKind.attack;
          }
        }
        if (isDown) {
          consumeAirDown(note.timeMs);
        } else {
          consumeAirUp(note.timeMs);
        }
        final isJc = kind == JudgeKind.justiceCritical;
        _recordJudge(
          note: note,
          kind: kind,
          deltaMs: isJc ? 0.0 : delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: !isJc,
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
      if (note.omitHeadJudge) {
        // Authentic `.c2s` `AHD`/`AHX`/`ASD`/`ASC`: no judge unit at `start_tick`.
        if (delta >= -config.airAMs) {
          if (handInAir) {
            tracker.lastHeldMs = t;
            tracker.isCurrentlyHeld = true;
          }
          if (delta >= 0.0) {
            if (tracker.hasSustainBody) {
              tracker.state = _NoteRunState.active;
              if (handInAir && t < note.effectiveEndMs) {
                _activeNoteIds.add(note.id);
              }
            } else {
              _markCompleted(tracker);
            }
          }
        }
        return;
      }

      if (delta.abs() <= config.airAMs && handInAir) {
        // `P0-7`: Full 3-tier classification (`JC / J / A`) for AirHold head.
        final absD = delta.abs();
        final JudgeKind kind;
        if (absD <= config.airJcMs) {
          kind = JudgeKind.justiceCritical;
        } else if (absD <= config.airJMs) {
          kind = JudgeKind.justice;
        } else {
          kind = JudgeKind.attack;
        }
        final isJc = kind == JudgeKind.justiceCritical;
        _recordJudge(
          note: note,
          kind: kind,
          deltaMs: isJc ? 0.0 : delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: !isJc,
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
      final prevLastHeldMs = tracker.lastHeldMs;
      if (handInAir) {
        tracker.lastHeldMs = t;
      }
      final isHeldNow = handInAir || (t - tracker.lastHeldMs) <= config.airHoldJcMs;
      tracker.isCurrentlyHeld = isHeldNow;
      if (isHeldNow && t < note.effectiveEndMs) {
        _activeNoteIds.add(note.id);
      } else {
        _activeNoteIds.remove(note.id);
      }

      // `P0-4`: Authentic 4-tier `[AIRHOLD]` (`OFFSET = -8.333ms`, `200 / 400 / 600 ms`).
      _evaluateSustainTicks(
        tracker: tracker,
        t: t,
        prevLastHeldMs: prevLastHeldMs,
        isTouchingForTick: (_) => handInAir,
        keepOffsetMs: config.airHoldOffsetMs,
        keepJcMs: config.airHoldJcMs,
        keepJMs: config.airHoldJMs,
        keepAMs: config.airHoldAMs,
        outEvents: outEvents,
      );

      if (tracker.nextTickIndex >= tracker.sustainTicks.length &&
          t >= note.effectiveEndMs) {
        _markCompleted(tracker);
      }
    }
  }

  void _stepAirCrush(
    _NoteTracker tracker,
    double t,
    int airMask6,
    int airMotion,
    List<JudgeEvent> outEvents,
  ) {
    final note = tracker.note;
    final ticks = note.tickTimesMs;
    if (ticks.isEmpty) {
      // `P0-8`: Decorative `ALD` (`density == 0`) emits 0 judge units!
      if (t >= note.effectiveEndMs) {
        _markCompleted(tracker);
      }
      return;
    }

    final airPresent = airMask6 != 0 || airMotion != 0;
    final ladderWindow = config.airLadderMs;
    while (tracker.nextTickIndex < ticks.length) {
      final tickMs = ticks[tracker.nextTickIndex];
      final delta = t - tickMs;
      if (delta < -ladderWindow) break;

      if (delta > ladderWindow) {
        tracker.nextTickIndex++;
        final (tickLane, tickWidth) = _sampleLaneWidth(note, tickMs);
        _recordJudge(
          note: note,
          kind: JudgeKind.miss,
          deltaMs: delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: false,
          overrideLane: tickLane.round().clamp(0, 15),
          overrideWidth: tickWidth.round().clamp(1, 16),
        );
        continue;
      }

      if (airPresent) {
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
      } else {
        break;
      }
    }

    if (tracker.nextTickIndex >= ticks.length && t >= note.effectiveEndMs) {
      _markCompleted(tracker);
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
    if (note.isAirCrush) {
      _stepAirCrush(tracker, t, airMask6, airMotion, outEvents);
      return;
    }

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
      // `P0-7`: NEVER auto-hit AirAction on motionless raised hand (`airMask6 != 0 && delta >= 0`)!
      final triggered = airMotion != 0 || airChanged;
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
        final isJc = kind == JudgeKind.justiceCritical;
        _recordJudge(
          note: note,
          kind: kind,
          deltaMs: isJc ? 0.0 : delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: !isJc,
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

    // `P0-9`: Passed `[MINE]` window safely past `+OUT` (`+16.667ms`) ->
    // authentic `+1` unit `JUSTICE CRITICAL` (`+1` combo, `101%` score, zero FAST/LATE)!
    if (delta > config.mineAfterMs) {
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

    // Authentic `[MINE]` active window `[-35.0ms, +16.667ms]` (`[-2.1F, +1.0F] @ 60Hz`),
    // exact lane only (`tol = 0`) + 50ms post-Hold/Slide release immunity!
    if (delta >= -config.mineBeforeMs && delta <= config.mineAfterMs) {
      final span = laneSpanMask16(note.lane, note.width);
      final touched = (currentLaneMask16 & span) & ~mineImmuneLaneMask16;
      if (touched != 0) {
        _recordJudge(
          note: note,
          kind: JudgeKind.miss,
          deltaMs: delta,
          nowMs: t,
          outEvents: outEvents,
          recordTiming: false,
        );
        // Extra damage-mine gauge drain (total -0.08 with _recordJudge's -0.04).
        _gaugeRatio = (_gaugeRatio - 0.04).clamp(0.0, 1.0);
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
        _earnedWeightX100 += 101;
        _combo++;
        _gaugeRatio = (_gaugeRatio + (1.0 / _totalUnits) * 1.4).clamp(0.0, 1.0);
        break;
      case JudgeKind.justice:
        _j++;
        _earnedWeightX100 += 100;
        _combo++;
        _gaugeRatio = (_gaugeRatio + (1.0 / _totalUnits) * 1.2).clamp(0.0, 1.0);
        break;
      case JudgeKind.attack:
        _a++;
        _earnedWeightX100 += 50;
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
      // `P1-6`: Unified JHV deadband (`±16.666667ms` for Tap/HoldHead/SlideHead JC;
      // `±1.0ms` for Justice/Attack; JC Flick/Air/ExTap/sustain ticks pass `recordTiming: false`).
      final deadband =
          kind == JudgeKind.justiceCritical ? JudgeTimingConfig.jhvTapMs : 1.0;
      if (deltaMs < -deadband) {
        _fastCount++;
      } else if (deltaMs > deadband) {
        _lateCount++;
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

  /// `P0-10`: Exact authentic CHUNITHM integer-floor 1,010,000 score formula.
  int get _currentScore => _totalUnits <= 0
      ? 0
      : ((_earnedWeightX100 * 10000) ~/ _totalUnits).clamp(0, 1010000);

  int get _maxPossibleScore {
    if (_totalUnits <= 0) return 0;
    final remaining = math.max(0, _totalUnits - _judgedUnits);
    final maxWeightX100 = _earnedWeightX100 + remaining * 101;
    return ((maxWeightX100 * 10000) ~/ _totalUnits).clamp(0, 1010000);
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
    // `P1-3`: Incomplete/early-aborted sessions NEVER award FC or AJ!
    final allJudged = _totalUnits > 0 && _judgedUnits >= _totalUnits;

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
      isFullCombo: allJudged && _isFullCombo && _m == 0,
      isAllJustice: allJudged && _isAllJustice && _a == 0 && _m == 0,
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
