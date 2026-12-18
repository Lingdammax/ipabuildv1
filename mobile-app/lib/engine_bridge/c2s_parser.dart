import 'dart:math' as math;

import '../core_types/models.dart';

class _MetEvent {
  const _MetEvent({
    required this.measure,
    required this.tick,
    required this.numerator,
    required this.denominator,
  });

  final int measure;
  final int tick;
  final int numerator;
  final int denominator;
}

class _RawBpmEvent {
  const _RawBpmEvent({
    required this.measure,
    required this.tick,
    required this.bpm,
  });

  final int measure;
  final int tick;
  final double bpm;
}

class _RawSpeedArea {
  const _RawSpeedArea({
    required this.startTick,
    required this.endTick,
    required this.lane,
    required this.width,
    required this.group,
  });

  final int startTick;
  final int endTick;
  final int lane;
  final int width;
  final int group;
}

class _RawDcmEvent {
  const _RawDcmEvent({
    required this.startTick,
    required this.endTick,
    required this.speed,
  });

  final int startTick;
  final int endTick;
  final double speed;
}

class _GroundSeg {
  const _GroundSeg({
    required this.startTick,
    required this.endTick,
    required this.startLane,
    required this.startWidth,
    required this.startHeight,
    required this.endLane,
    required this.endWidth,
    required this.endHeight,
    required this.endHeightX10,
    required this.endHeight2X10,
    required this.isJoint,
    required this.isCurve,
  });

  final int startTick;
  final int endTick;
  final int startLane;
  final int startWidth;
  final double startHeight;
  final int endLane;
  final int endWidth;
  final double endHeight;
  final int endHeightX10;
  final int endHeight2X10;
  final bool isJoint;
  final bool isCurve;
}

class _AirSeg {
  _AirSeg({
    required this.startTick,
    required this.endTick,
    required this.startLane,
    required this.startWidth,
    required this.startHeight,
    required this.endLane,
    required this.endWidth,
    required this.endHeight,
    required this.endHeightX10,
    required this.isAction,
    required this.isCurve,
  });

  final int startTick;
  int endTick;
  final int startLane;
  final int startWidth;
  final double startHeight;
  final int endLane;
  final int endWidth;
  final double endHeight;
  final int endHeightX10;
  bool isAction;
  final bool isCurve;
}

class _AttachedAirImpulse {
  const _AttachedAirImpulse({
    required this.type,
    required this.dir,
    required this.absTick,
    required this.lane,
    required this.width,
  });

  final NoteType type;
  final AirDirection dir;
  final int absTick;
  final int lane;
  final int width;
}

class _AttachedAirSustain {
  _AttachedAirSustain({
    required this.airType,
    required this.startTick,
    required this.endTick,
    required this.lane,
    required this.width,
    required this.startHeight,
    required this.hasEndAction,
    required this.segs,
    required this.airParentType,
  });

  /// `5` = `AHD`/`AHX`, `8` = `ASD`/`ASC`.
  final int airType;
  final int startTick;
  int endTick;
  final int lane;
  final int width;
  final double startHeight;
  bool hasEndAction;
  final List<_AirSeg> segs;
  final NoteType? airParentType;
}

class _DraftNote {
  _DraftNote({
    required this.noteType,
    required this.isEx,
    required this.isHeavenHold,
    required this.modifier,
    required this.startTick,
    required this.endTick,
    required this.lane,
    required this.width,
    required this.endLane,
    required this.endWidth,
    required this.startHeight,
    required this.slideGroup,
    required this.groundSegs,
    required this.aldDensity,
    required this.aldColor,
  });

  /// Authentic `chusanApp.exe` internal `NoteType` (`0,1,2,4,6,7,9,10,11,13`).
  final int noteType;
  final bool isEx;
  final bool isHeavenHold;
  final String? modifier;
  final int startTick;
  int endTick;
  final int lane;
  final int width;
  int endLane;
  int endWidth;
  final double startHeight;
  final int slideGroup;
  final List<_GroundSeg> groundSegs;
  final int aldDensity;
  final String aldColor;

  /// `-1` = none, `3` = `AIR*`, `5` = `AHD`/`AHX`, `8` = `ASD`/`ASC` (mutually exclusive).
  int airType = -1;
  _AttachedAirImpulse? attachedImpulse;
  _AttachedAirSustain? attachedSustain;
}

enum _ParentLinkKind { none, ground, airHold }

class _StagedNote {
  _StagedNote({
    required this.layer,
    required this.parentKind,
    required this.parentSlot,
    required this.groundSlot,
    required this.airHoldSlot,
    required this.order,
    required this.absTick,
    required this.note,
  });

  final int layer; // 0 = ground, 1 = air/airHold/airCrush/airSolid, 2 = airAction
  final _ParentLinkKind parentKind;
  final int parentSlot;
  final int? groundSlot;
  final int? airHoldSlot;
  final int order;
  final int absTick;
  final ChartNote note;
}

/// Clean-room pure Dart `.c2s` plaintext chart parser & timeline compiler
/// matching `chusanApp.exe` (`0x011fb9b0`, `0x011f1a70`, `0x011faac0`, `0x011f5cf0`)
/// and Rust `chuni-chart` 1:1.
///
/// Supports `BPM_DEF` (default `150.0`), `BPM`, `MET`, `MET_DEF`, `RESOLUTION` (no-op, fixed `384`),
/// `PROGJUDGE_BPM` (`240.0`), `PROGJUDGE_AER` (`0.999`, `>= 0.0` valid), `TUTORIAL`,
/// `SFL`/`SLP`/`SLA`/`STP`/`TIL`/`DCM`/`DCS`, `TAP`, `CHR`/`XTP`/`XTR`, `FLK`, `MNE`/`DMG`,
/// `HLD`/`HXD`, `HHD`/`HHX`, `SLD`/`SLC`/`SXD`/`SXC` (strict piecewise-linear, zero Catmull-Rom),
/// `AIR`/`AUP`/`AUL`/`AUR`/`ADW`/`ADL`/`ADR`, `AHD`/`AHX`, `ASD`/`ASC`, `ALD`/`ACR`, `ASO`,
/// and explicit `AAC`/`AACT`, with exact `ProgJudgeTick` generation and 1,132/1,132 corpus parity.
class C2sParser {
  static const int defaultResolution = 384;
  static const double defaultBaseBpm = 150.0;
  static const double defaultProgjudgeBpm = 240.0;
  static const double defaultProgjudgeAer = 0.999;

  /// Authentic `chusanApp.exe` `fold_step(bpm, PROGJUDGE_BPM)` (`0x011fa3f0`).
  ///
  /// Starts at `step = 384` (fixed regardless of `RESOLUTION`) and halves `step` while
  /// `bpm < progjudgeBpm * 4.0`. Never multiplies by `PROGJUDGE_AER`.
  static int foldStep(double bpm, double progjudgeBpm) {
    int step = 384;
    final limit = progjudgeBpm * 4.0;
    double b = bpm;
    if (!b.isFinite || b <= 0.0 || !limit.isFinite || limit <= 0.0) {
      return step;
    }
    while (b < limit && step > 1) {
      b += b;
      step ~/= 2;
    }
    return math.max(1, step);
  }

  /// Computes the CHUNITHM `PROGJUDGE` sampling step in ticks at a given BPM
  /// (delegates directly to authentic [foldStep], ignoring `progjudgeAer` and `resolution`).
  static int computeProgjudgeStepTicks(
    double bpm,
    double progjudgeBpm,
    double progjudgeAer,
    int resolution,
  ) {
    return foldStep(bpm, progjudgeBpm);
  }

  static bool _ticksMatchChusan(int a, int b) => (a - b).abs() <= 0.5;

  static int _quantizeHeightX10(double h) => (h * 10.0 + 0.5).floor();

  static int _parentTypeCode(String? raw) {
    if (raw == null || raw.isEmpty) return -1;
    switch (raw.trim().toUpperCase()) {
      case 'TAP':
        return 0;
      case 'HLD':
      case 'HXD':
        return 1;
      case 'SLD':
      case 'SLC':
      case 'SXD':
      case 'SXC':
        return 2;
      case 'AIR':
      case 'AUP':
      case 'AUR':
      case 'AUL':
      case 'ADW':
      case 'ADR':
      case 'ADL':
        return 3;
      case 'CHR':
      case 'XTP':
      case 'XTR':
        return 4;
      case 'AHD':
      case 'AHX':
        return 5;
      case 'FLK':
        return 6;
      case 'ASD':
      case 'ASC':
        return 8;
      case 'ALD':
      case 'ACR':
        return 9;
      case 'ASO':
        return 10;
      case 'MNE':
      case 'DMG':
        return 11;
      case 'SLA':
        return 12;
      case 'HHD':
      case 'HHX':
        return 13;
      default:
        return -1;
    }
  }

  static NoteType? _groundCodeToNoteType(int code) {
    switch (code) {
      case 0:
        return NoteType.tap;
      case 1:
      case 13:
        return NoteType.hold;
      case 2:
        return NoteType.slide;
      case 4:
        return NoteType.exTap;
      case 6:
        return NoteType.flick;
      case 11:
        return NoteType.damage;
      default:
        return null;
    }
  }

  static CompiledChart parse(
    String content, {
    int musicId = 0,
    int diffIdx = 3,
    String title = '',
    String artist = '',
    double constant = 0.0,
    bool mirror = false,
  }) {
    // Authentic `0x011fc535`: `RESOLUTION` directive is a no-op; grid is fixed at 384 ticks/measure.
    const int resolution = defaultResolution;
    double baseBpm = defaultBaseBpm;
    double progjudgeBpm = defaultProgjudgeBpm;
    double progjudgeAer = defaultProgjudgeAer;
    bool isTutorial = false;
    String creator = '';
    int parsedMusicId = musicId;

    final rawBpms = <_RawBpmEvent>[];
    final metEvents = <_MetEvent>[];
    final rawSpeedLines = <List<String>>[];
    final rawSlas = <List<String>>[];
    final rawDcms = <List<String>>[];
    final rawNoteLines = <List<String>>[];

    final lines = content.split(RegExp(r'\r?\n'));
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty ||
          line.startsWith('#') ||
          line.startsWith('//') ||
          line.startsWith(';')) {
        continue;
      }
      final parts = line.contains('\t')
          ? line.split('\t').map((s) => s.trim()).toList()
          : line.split(RegExp(r'[\t ]+'));
      if (parts.isEmpty || parts[0].isEmpty) continue;
      final op = parts[0].toUpperCase();

      switch (op) {
        case 'MUSIC':
        case 'MUSICID':
          if (parts.length >= 2 && parsedMusicId == 0) {
            parsedMusicId = int.tryParse(parts[1]) ?? parsedMusicId;
          }
          break;
        case 'CREATOR':
          final idx = rawLine.indexOf(parts[0]);
          if (idx >= 0) {
            creator = rawLine.substring(idx + parts[0].length).trim();
          }
          break;
        case 'RESOLUTION':
          // Authentic `0x011fc535`: no-op, coordinate grid is unconditionally 384.
          break;
        case 'CLK_DEF':
          // Click subdivision metadata only; NEVER overwrites measure resolution.
          break;
        case 'PROGJUDGE_BPM':
          if (parts.length >= 2) {
            final v = double.tryParse(parts[1]);
            if (v != null && v.isFinite && v > 0.0) progjudgeBpm = v;
          }
          break;
        case 'PROGJUDGE_AER':
          // Authentic `0x011f3802`: `>= 0.0` is valid (including `0.0`); negative disables AER.
          if (parts.length >= 2) {
            final v = double.tryParse(parts[1]);
            if (v != null && v.isFinite) progjudgeAer = v;
          }
          break;
        case 'TUTORIAL':
          if (parts.length >= 2) {
            final v = int.tryParse(parts[1]) ?? 0;
            isTutorial = v != 0;
          }
          break;
        case 'BPM_DEF':
          if (parts.length >= 2) {
            final v = double.tryParse(parts[1]);
            if (v != null && v.isFinite && v > 0.0) baseBpm = v;
          }
          break;
        case 'MET_DEF':
          // `.c2s` format: MET_DEF <den> <num>
          if (parts.length >= 3) {
            final den = int.tryParse(parts[1]) ?? 4;
            final num = int.tryParse(parts[2]) ?? 4;
            if (metEvents.isEmpty && num > 0 && den > 0) {
              metEvents.add(_MetEvent(
                measure: 0,
                tick: 0,
                numerator: num,
                denominator: den,
              ));
            }
          }
          break;
        case 'BPM':
          if (parts.length >= 4) {
            final m = int.tryParse(parts[1]) ?? 0;
            final t = int.tryParse(parts[2]) ?? 0;
            final b = double.tryParse(parts[3]) ?? baseBpm;
            if (b.isFinite && b > 0.0) {
              rawBpms.add(_RawBpmEvent(measure: m, tick: t, bpm: b));
            }
          }
          break;
        case 'MET':
          // `.c2s` format: MET <measure> <tick> <den> <num>
          if (parts.length >= 5) {
            final m = int.tryParse(parts[1]) ?? 0;
            final t = int.tryParse(parts[2]) ?? 0;
            final den = int.tryParse(parts[3]) ?? 4;
            final num = int.tryParse(parts[4]) ?? 4;
            if (num > 0 && den > 0) {
              metEvents.add(_MetEvent(
                measure: m,
                tick: t,
                numerator: num,
                denominator: den,
              ));
            }
          }
          break;
        case 'SFL':
        case 'SLP':
        case 'STP':
        case 'TIL':
          rawSpeedLines.add(parts);
          break;
        case 'SLA':
          rawSlas.add(parts);
          break;
        case 'DCM':
        case 'DCS':
          rawDcms.add(parts);
          break;
        case 'TAP':
        case 'CHR':
        case 'XTP':
        case 'XTR':
        case 'FLK':
        case 'HLD':
        case 'HXD':
        case 'HHD':
        case 'HHX':
        case 'SLD':
        case 'SLC':
        case 'SXD':
        case 'SXC':
        case 'AIR':
        case 'AUP':
        case 'AUL':
        case 'AUR':
        case 'ADW':
        case 'ADL':
        case 'ADR':
        case 'AHD':
        case 'AHX':
        case 'AAC':
        case 'AACT':
        case 'ASD':
        case 'ASC':
        case 'ALD':
        case 'ACR':
        case 'ASO':
        case 'MNE':
        case 'DMG':
          rawNoteLines.add(parts);
          break;
        default:
          // Ignore footer statistics (T_*) and unknown informational opcodes.
          break;
      }
    }

    // 1. Authentic fixed 384-tick/measure grid (`MET` does not warp absTick).
    int toAbsTick(int measure, int tick) => measure * resolution + tick;

    // 2. Build piecewise-linear tick -> timeMs timeline from BPM events.
    if (rawBpms.isEmpty) {
      rawBpms.add(_RawBpmEvent(measure: 0, tick: 0, bpm: baseBpm));
    }
    final bpmWithAbs = <({int absTick, int order, _RawBpmEvent event})>[];
    for (int i = 0; i < rawBpms.length; i++) {
      final e = rawBpms[i];
      bpmWithAbs.add((absTick: toAbsTick(e.measure, e.tick), order: i, event: e));
    }
    bpmWithAbs.sort((a, b) {
      final c = a.absTick.compareTo(b.absTick);
      return c != 0 ? c : a.order.compareTo(b.order);
    });

    if (bpmWithAbs.first.absTick > 0) {
      bpmWithAbs.insert(
        0,
        (
          absTick: 0,
          order: -1,
          event: _RawBpmEvent(measure: 0, tick: 0, bpm: baseBpm),
        ),
      );
    } else {
      baseBpm = bpmWithAbs.first.event.bpm;
    }

    // Deduplicate same-tick BPM events (keep last in file order).
    final dedupBpms =
        <({int absTick, int measure, int tick, double bpm, double timeMs})>[];
    const double ticksPerBeat = resolution / 4.0;
    double curTimeMs = 0.0;
    double compensation = 0.0;
    int prevTick = 0;
    double prevBpm = bpmWithAbs.first.event.bpm;

    for (int i = 0; i < bpmWithAbs.length; i++) {
      final item = bpmWithAbs[i];
      if (i > 0 && item.absTick == bpmWithAbs[i - 1].absTick) {
        final last = dedupBpms.removeLast();
        dedupBpms.add((
          absTick: item.absTick,
          measure: item.event.measure,
          tick: item.event.tick,
          bpm: item.event.bpm,
          timeMs: last.timeMs,
        ));
        prevBpm = item.event.bpm;
        continue;
      }
      if (i == 0) {
        curTimeMs = item.absTick == 0
            ? 0.0
            : (item.absTick / ticksPerBeat) * (60000.0 / item.event.bpm);
      } else if (item.absTick > prevTick) {
        final deltaTicks = item.absTick - prevTick;
        final deltaMs = (deltaTicks / ticksPerBeat) * (60000.0 / prevBpm);
        final t = curTimeMs + deltaMs;
        if (curTimeMs.abs() >= deltaMs.abs()) {
          compensation += (curTimeMs - t) + deltaMs;
        } else {
          compensation += (deltaMs - t) + curTimeMs;
        }
        curTimeMs = t;
      }
      dedupBpms.add((
        absTick: item.absTick,
        measure: item.event.measure,
        tick: item.event.tick,
        bpm: item.event.bpm,
        timeMs: curTimeMs + compensation,
      ));
      prevTick = item.absTick;
      prevBpm = item.event.bpm;
    }

    double bpmAtTick(int absTick) {
      if (dedupBpms.isEmpty) return baseBpm;
      if (absTick <= dedupBpms.first.absTick) return dedupBpms.first.bpm;
      int lo = 0;
      int hi = dedupBpms.length - 1;
      while (lo < hi) {
        final mid = (lo + hi + 1) >> 1;
        if (dedupBpms[mid].absTick <= absTick) {
          lo = mid;
        } else {
          hi = mid - 1;
        }
      }
      return dedupBpms[lo].bpm;
    }

    double tickToMs(int absTick) {
      if (dedupBpms.isEmpty) return 0.0;
      if (absTick <= dedupBpms.first.absTick) {
        final seg = dedupBpms.first;
        final deltaTicks = absTick - seg.absTick;
        return seg.timeMs + (deltaTicks / ticksPerBeat) * (60000.0 / seg.bpm);
      }
      int lo = 0;
      int hi = dedupBpms.length - 1;
      while (lo < hi) {
        final mid = (lo + hi + 1) >> 1;
        if (dedupBpms[mid].absTick <= absTick) {
          lo = mid;
        } else {
          hi = mid - 1;
        }
      }
      final seg = dedupBpms[lo];
      final deltaTicks = absTick - seg.absTick;
      return seg.timeMs + (deltaTicks / ticksPerBeat) * (60000.0 / seg.bpm);
    }

    final compiledBpmEvents = dedupBpms
        .map(
          (e) => BpmEvent(
            measure: e.measure,
            tick: e.tick,
            timeMs: e.timeMs,
            bpm: e.bpm,
          ),
        )
        .toList();

    // 3. Parse SpeedEvents (`SFL`, `SLP`, `STP`, `TIL`), `SLA` layer regions,
    //    `DCM`/`DCS` overrides, and `TUTORIAL` `SFL == 0` open intervals (`0x011fb740`).
    final orderedSpeedEvents = <({int order, SpeedEvent event})>[];
    final sflZeroIntervalsMs = <(double startMs, double endMs)>[];
    int speedOrder = 0;
    for (final p in rawSpeedLines) {
      final op = p[0].toUpperCase();
      if (op == 'SFL' && p.length >= 5) {
        final m = int.tryParse(p[1]) ?? 0;
        final t = int.tryParse(p[2]) ?? 0;
        final lenTicks = math.max(0, int.tryParse(p[3]) ?? 0);
        final scale = double.tryParse(p[4]) ?? 1.0;
        final startTick = toAbsTick(m, t);
        final startMs = tickToMs(startTick);
        final endMs = tickToMs(startTick + lenTicks);
        if (isTutorial && lenTicks > 0 && scale.abs() < 1e-6) {
          sflZeroIntervalsMs.add((startMs, endMs));
        }
        orderedSpeedEvents.add((
          order: speedOrder++,
          event: SpeedEvent(
            timeMs: startMs,
            durationMs: math.max(0.0, endMs - startMs),
            speedMultiplier: scale,
            hiSpeedGroup: 0,
          ),
        ));
      } else if (op == 'SLP' && p.length >= 5) {
        final m = int.tryParse(p[1]) ?? 0;
        final t = int.tryParse(p[2]) ?? 0;
        final lenTicks = math.max(0, int.tryParse(p[3]) ?? 0);
        final scale = double.tryParse(p[4]) ?? 1.0;
        final group = p.length >= 6 ? (int.tryParse(p[5]) ?? 0) : 0;
        final startTick = toAbsTick(m, t);
        final startMs = tickToMs(startTick);
        final endMs = tickToMs(startTick + lenTicks);
        orderedSpeedEvents.add((
          order: speedOrder++,
          event: SpeedEvent(
            timeMs: startMs,
            durationMs: math.max(0.0, endMs - startMs),
            speedMultiplier: scale,
            hiSpeedGroup: group,
          ),
        ));
      } else if (op == 'STP' && p.length >= 4) {
        final m = int.tryParse(p[1]) ?? 0;
        final t = int.tryParse(p[2]) ?? 0;
        final lenTicks = math.max(0, int.tryParse(p[3]) ?? 0);
        final startTick = toAbsTick(m, t);
        final startMs = tickToMs(startTick);
        final endMs = tickToMs(startTick + lenTicks);
        orderedSpeedEvents.add((
          order: speedOrder++,
          event: SpeedEvent(
            timeMs: startMs,
            durationMs: math.max(0.0, endMs - startMs),
            speedMultiplier: 0.0,
            hiSpeedGroup: 0,
          ),
        ));
      } else if (op == 'TIL') {
        if (p.length >= 5) {
          final group = int.tryParse(p[1]) ?? 0;
          final m = int.tryParse(p[2]) ?? 0;
          final t = int.tryParse(p[3]) ?? 0;
          final scale = double.tryParse(p[4]) ?? 1.0;
          orderedSpeedEvents.add((
            order: speedOrder++,
            event: SpeedEvent(
              timeMs: tickToMs(toAbsTick(m, t)),
              durationMs: 0.0,
              speedMultiplier: scale,
              hiSpeedGroup: group,
            ),
          ));
        } else if (p.length == 4) {
          final m = int.tryParse(p[1]) ?? 0;
          final t = int.tryParse(p[2]) ?? 0;
          final scale = double.tryParse(p[3]) ?? 1.0;
          orderedSpeedEvents.add((
            order: speedOrder++,
            event: SpeedEvent(
              timeMs: tickToMs(toAbsTick(m, t)),
              durationMs: 0.0,
              speedMultiplier: scale,
              hiSpeedGroup: 0,
            ),
          ));
        }
      }
    }
    orderedSpeedEvents.sort((a, b) {
      final c = a.event.timeMs.compareTo(b.event.timeMs);
      return c != 0 ? c : a.order.compareTo(b.order);
    });
    final speedEvents = orderedSpeedEvents.map((e) => e.event).toList();

    bool isInSflZero(double ms) {
      if (!isTutorial || sflZeroIntervalsMs.isEmpty) return false;
      for (final (s0, s1) in sflZeroIntervalsMs) {
        if (s0 < ms && ms < s1) return true;
      }
      return false;
    }

    final slaAreas = <_RawSpeedArea>[];
    for (final p in rawSlas) {
      if (p.length >= 7) {
        final m = int.tryParse(p[1]) ?? 0;
        final t = int.tryParse(p[2]) ?? 0;
        final slaLane = int.tryParse(p[3]) ?? 0;
        final slaWidth = int.tryParse(p[4]) ?? 0;
        final lenTicks = int.tryParse(p[5]) ?? 0;
        final group = int.tryParse(p[6]) ?? 0;
        if (lenTicks > 0 && slaWidth > 0) {
          final startTick = toAbsTick(m, t);
          slaAreas.add(_RawSpeedArea(
            startTick: startTick,
            endTick: startTick + lenTicks,
            lane: slaLane,
            width: slaWidth,
            group: group,
          ));
        }
      }
    }

    final dcmEvents = <_RawDcmEvent>[];
    for (final p in rawDcms) {
      if (p.length >= 5) {
        final m = int.tryParse(p[1]) ?? 0;
        final t = int.tryParse(p[2]) ?? 0;
        final lenTicks = int.tryParse(p[3]) ?? 0;
        final scale = double.tryParse(p[4]) ?? 1.0;
        if (lenTicks > 0) {
          final startTick = toAbsTick(m, t);
          dcmEvents.add(_RawDcmEvent(
            startTick: startTick,
            endTick: startTick + lenTicks,
            speed: scale,
          ));
        }
      }
    }

    // Resolve `SLA` in pre-mirror chart coordinates (`st <= t < en` and full containment).
    int resolveHiSpeedGroup(int absTick, int rawLane, int rawWidth) {
      int group = 0;
      final noteEnd = rawLane + rawWidth;
      for (final s in slaAreas) {
        if (s.startTick <= absTick &&
            absTick < s.endTick &&
            s.lane <= rawLane &&
            noteEnd <= s.lane + s.width) {
          group = s.group;
        }
      }
      return group;
    }

    double dcmSpeedAtTick(int absTick) {
      double speed = 1.0;
      for (final d in dcmEvents) {
        if (d.startTick <= absTick && absTick < d.endTick) {
          speed = d.speed;
        }
      }
      return speed;
    }

    int mapLane(int rawLane, int width) {
      final w = width.clamp(1, 16);
      final mapped = mirror ? (16 - rawLane - w) : rawLane;
      return mapped.clamp(0, 16 - w);
    }

    AirDirection mapAirDir(AirDirection dir) {
      if (!mirror) return dir;
      switch (dir) {
        case AirDirection.upLeft:
          return AirDirection.upRight;
        case AirDirection.upRight:
          return AirDirection.upLeft;
        case AirDirection.downLeft:
          return AirDirection.downRight;
        case AirDirection.downRight:
          return AirDirection.downLeft;
        default:
          return dir;
      }
    }

    NoteType mapAirType(NoteType type) {
      if (!mirror) return type;
      switch (type) {
        case NoteType.airUpLeft:
          return NoteType.airUpRight;
        case NoteType.airUpRight:
          return NoteType.airUpLeft;
        case NoteType.airDownLeft:
          return NoteType.airDownRight;
        case NoteType.airDownRight:
          return NoteType.airDownLeft;
        default:
          return type;
      }
    }

    // 4. Pass 1 (`0x011fc8a0`): Authentic file-order forward-scan chaining and attachment
    //    in pre-mirror chart coordinates.
    final drafts = <_DraftNote>[];
    final orphanImpulses = <(_AttachedAirImpulse impulse, NoteType? parentType)>[];
    final orphanSustains = <_AttachedAirSustain>[];

    for (final p in rawNoteLines) {
      if (p.length < 5) continue;
      final op = p[0].toUpperCase();
      final m = int.tryParse(p[1]) ?? 0;
      final t = int.tryParse(p[2]) ?? 0;
      final lane = int.tryParse(p[3]) ?? 0;
      final width = (int.tryParse(p[4]) ?? 1).clamp(1, 16);
      final st = toAbsTick(m, t);

      switch (op) {
        case 'TAP':
        case 'CHR':
        case 'XTP':
        case 'XTR':
        case 'FLK':
        case 'MNE':
        case 'DMG':
          final nt = switch (op) {
            'TAP' => 0,
            'CHR' || 'XTP' || 'XTR' => 4,
            'FLK' => 6,
            _ => 11,
          };
          drafts.add(_DraftNote(
            noteType: nt,
            isEx: op == 'CHR' || op == 'XTP' || op == 'XTR',
            isHeavenHold: false,
            modifier: p.length >= 6 && p[5].isNotEmpty ? p[5] : null,
            startTick: st,
            endTick: st,
            lane: lane,
            width: width,
            endLane: lane,
            endWidth: width,
            startHeight: 0.0,
            slideGroup: 0,
            groundSegs: const [],
            aldDensity: 0,
            aldColor: '',
          ));
          break;

        case 'HLD':
        case 'HXD':
          final dur = math.max(0, p.length >= 6 ? (int.tryParse(p[5]) ?? 0) : 0);
          drafts.add(_DraftNote(
            noteType: 1,
            isEx: op == 'HXD',
            isHeavenHold: false,
            modifier: p.length >= 7 && p[6].isNotEmpty ? p[6] : null,
            startTick: st,
            endTick: st + dur,
            lane: lane,
            width: width,
            endLane: lane,
            endWidth: width,
            startHeight: 0.0,
            slideGroup: 0,
            groundSegs: const [],
            aldDensity: 0,
            aldColor: '',
          ));
          break;

        case 'HHD':
        case 'HHX':
          if (p.length < 6) break;
          final isEx = op == 'HHX';
          double sh = 0.0;
          int dur = 0;
          int el = lane;
          int ew = width;
          double eh = 0.0;
          int grp = 0;
          String? mod;
          if (p.length >= 10) {
            sh = double.tryParse(p[5]) ?? 0.0;
            dur = math.max(0, int.tryParse(p[6]) ?? 0);
            el = int.tryParse(p[7]) ?? lane;
            ew = (int.tryParse(p[8]) ?? width).clamp(1, 16);
            eh = double.tryParse(p[9]) ?? sh;
            grp = p.length >= 11 ? (int.tryParse(p[10]) ?? 0) : 0;
            mod = p.length >= 12 && p[11].isNotEmpty ? p[11] : null;
          } else {
            dur = math.max(0, int.tryParse(p[5]) ?? 0);
            mod = p.length >= 7 && p[6].isNotEmpty ? p[6] : null;
          }
          final en = st + dur;
          final shX10 = _quantizeHeightX10(sh);
          final ehX10 = _quantizeHeightX10(eh);
          final seg = _GroundSeg(
            startTick: st,
            endTick: en,
            startLane: lane,
            startWidth: width,
            startHeight: sh,
            endLane: el,
            endWidth: ew,
            endHeight: eh,
            endHeightX10: ehX10,
            endHeight2X10: 0,
            isJoint: true,
            isCurve: false,
          );
          _DraftNote? parent;
          for (final d in drafts) {
            if (d.noteType != 13 ||
                d.isEx != isEx ||
                d.slideGroup != grp ||
                d.groundSegs.isEmpty) {
              continue;
            }
            if (isEx && d.modifier != mod) continue;
            final last = d.groundSegs.last;
            if (last.endLane == lane &&
                last.endWidth == width &&
                _ticksMatchChusan(last.endTick, st) &&
                last.endHeightX10 == shX10) {
              parent = d;
              break;
            }
          }
          if (parent != null) {
            parent.groundSegs.add(seg);
            parent.endTick = en;
            parent.endLane = el;
            parent.endWidth = ew;
          } else {
            drafts.add(_DraftNote(
              noteType: 13,
              isEx: isEx,
              isHeavenHold: true,
              modifier: mod,
              startTick: st,
              endTick: en,
              lane: lane,
              width: width,
              endLane: el,
              endWidth: ew,
              startHeight: sh,
              slideGroup: grp,
              groundSegs: <_GroundSeg>[seg],
              aldDensity: 0,
              aldColor: '',
            ));
          }
          break;

        case 'SLD':
        case 'SLC':
        case 'SXD':
        case 'SXC':
          if (p.length < 7) break;
          final dur = math.max(0, int.tryParse(p[5]) ?? 0);
          final el = int.tryParse(p[6]) ?? lane;
          final ew = (p.length >= 8 ? (int.tryParse(p[7]) ?? width) : width)
              .clamp(1, 16);
          // Authentic `0x011fa510` -> `0x01204370`: `"NCL"` -> 1, else 0.
          final grp = (p.length >= 9 && p[8].toUpperCase() == 'NCL') ? 1 : 0;
          final isJoint = op == 'SLD' || op == 'SXD';
          final isCurve = op == 'SLC' || op == 'SXC';
          final en = st + dur;
          final seg = _GroundSeg(
            startTick: st,
            endTick: en,
            startLane: lane,
            startWidth: width,
            startHeight: 0.0,
            endLane: el,
            endWidth: ew,
            endHeight: 0.0,
            endHeightX10: 0,
            endHeight2X10: 0,
            isJoint: isJoint,
            isCurve: isCurve,
          );
          _DraftNote? parent;
          for (final d in drafts) {
            if (d.noteType != 2 || d.slideGroup != grp || d.groundSegs.isEmpty) {
              continue;
            }
            final last = d.groundSegs.last;
            if (last.endLane == lane &&
                last.endWidth == width &&
                _ticksMatchChusan(last.endTick, st)) {
              parent = d;
              break;
            }
          }
          if (parent != null) {
            parent.groundSegs.add(seg);
            parent.endTick = en;
            parent.endLane = el;
            parent.endWidth = ew;
          } else {
            drafts.add(_DraftNote(
              noteType: 2,
              isEx: op == 'SXD' || op == 'SXC',
              isHeavenHold: false,
              modifier: p.length >= 10 && p[9].isNotEmpty ? p[9] : null,
              startTick: st,
              endTick: en,
              lane: lane,
              width: width,
              endLane: el,
              endWidth: ew,
              startHeight: 0.0,
              slideGroup: grp,
              groundSegs: <_GroundSeg>[seg],
              aldDensity: 0,
              aldColor: '',
            ));
          }
          break;

        case 'AIR':
        case 'AUP':
        case 'AUL':
        case 'AUR':
        case 'ADW':
        case 'ADL':
        case 'ADR':
          final (airTypeEnum, airDirEnum) = switch (op) {
            'AIR' || 'AUP' => (NoteType.airUp, AirDirection.up),
            'AUL' => (NoteType.airUpLeft, AirDirection.upLeft),
            'AUR' => (NoteType.airUpRight, AirDirection.upRight),
            'ADW' => (NoteType.airDown, AirDirection.down),
            'ADL' => (NoteType.airDownLeft, AirDirection.downLeft),
            'ADR' => (NoteType.airDownRight, AirDirection.downRight),
            _ => (NoteType.airUp, AirDirection.up),
          };
          final pStr = p.length >= 6 && p[5].isNotEmpty ? p[5] : null;
          final ptype = _parentTypeCode(pStr);
          final impulse = _AttachedAirImpulse(
            type: airTypeEnum,
            dir: airDirEnum,
            absTick: st,
            lane: lane,
            width: width,
          );
          _DraftNote? parent;
          for (final d in drafts) {
            if (d.airType == -1 &&
                (ptype < 0 || d.noteType == ptype) &&
                d.endLane == lane &&
                d.endWidth == width &&
                _ticksMatchChusan(d.endTick, st)) {
              parent = d;
              break;
            }
          }
          if (parent != null) {
            parent.airType = 3;
            parent.attachedImpulse = impulse;
          } else {
            orphanImpulses.add((impulse, _groundCodeToNoteType(ptype)));
          }
          break;

        case 'AHD':
        case 'AHX':
          if (p.length < 6) break;
          String? pStr;
          int dur = 0;
          if (p.length >= 7) {
            pStr = p[5].isNotEmpty ? p[5] : null;
            dur = math.max(0, int.tryParse(p[6]) ?? 0);
          } else {
            dur = math.max(0, int.tryParse(p[5]) ?? 0);
          }
          final ptype = _parentTypeCode(pStr);
          final hasEnd = op == 'AHD';
          final en = st + dur;
          final seg = _AirSeg(
            startTick: st,
            endTick: en,
            startLane: lane,
            startWidth: width,
            startHeight: 5.0,
            endLane: lane,
            endWidth: width,
            endHeight: 5.0,
            endHeightX10: 50,
            isAction: hasEnd,
            isCurve: false,
          );

          bool attached = false;
          for (final d in drafts) {
            if (d.endLane != lane || d.endWidth != width) continue;
            if (d.airType == 5 && ptype == 5 && d.attachedSustain != null) {
              final sus = d.attachedSustain!;
              if (_ticksMatchChusan(sus.endTick, st)) {
                // `0x011fd95b`: push intermediate split ONLY if previous segment had hasEndAction == true!
                if (sus.hasEndAction) {
                  sus.segs.add(seg);
                } else if (sus.segs.isNotEmpty) {
                  sus.segs.last.endTick = en;
                  sus.segs.last.isAction = hasEnd;
                }
                sus.endTick = en;
                sus.hasEndAction = hasEnd;
                attached = true;
                break;
              }
            } else if ((ptype < 0 || d.noteType == ptype) &&
                _ticksMatchChusan(d.endTick, st) &&
                d.airType == -1) {
              d.airType = 5;
              d.attachedSustain = _AttachedAirSustain(
                airType: 5,
                startTick: st,
                endTick: en,
                lane: lane,
                width: width,
                startHeight: 5.0,
                hasEndAction: hasEnd,
                segs: <_AirSeg>[seg],
                airParentType: _groundCodeToNoteType(d.noteType),
              );
              attached = true;
              break;
            }
          }
          if (!attached) {
            bool extOrphan = false;
            if (ptype == 5) {
              for (final sus in orphanSustains) {
                if (sus.airType == 5 &&
                    sus.lane == lane &&
                    sus.width == width &&
                    _ticksMatchChusan(sus.endTick, st)) {
                  if (sus.hasEndAction) {
                    sus.segs.add(seg);
                  } else if (sus.segs.isNotEmpty) {
                    sus.segs.last.endTick = en;
                    sus.segs.last.isAction = hasEnd;
                  }
                  sus.endTick = en;
                  sus.hasEndAction = hasEnd;
                  extOrphan = true;
                  break;
                }
              }
            }
            if (!extOrphan) {
              orphanSustains.add(_AttachedAirSustain(
                airType: 5,
                startTick: st,
                endTick: en,
                lane: lane,
                width: width,
                startHeight: 5.0,
                hasEndAction: hasEnd,
                segs: <_AirSeg>[seg],
                airParentType: _groundCodeToNoteType(ptype),
              ));
            }
          }
          break;

        case 'ASD':
        case 'ASC':
          if (p.length < 8) break;
          final pStr = p[5].isNotEmpty ? p[5].toUpperCase() : null;
          double sh = 5.0;
          int dur = 0;
          int el = lane;
          int ew = width;
          double eh = 5.0;
          if (p.length >= 11) {
            sh = double.tryParse(p[6]) ?? 5.0;
            dur = math.max(0, int.tryParse(p[7]) ?? 0);
            el = int.tryParse(p[8]) ?? lane;
            ew = (int.tryParse(p[9]) ?? width).clamp(1, 16);
            eh = double.tryParse(p[10]) ?? sh;
          } else if (p.length >= 10) {
            sh = double.tryParse(p[6]) ?? 5.0;
            dur = math.max(0, int.tryParse(p[7]) ?? 0);
            el = int.tryParse(p[8]) ?? lane;
            ew = (int.tryParse(p[9]) ?? width).clamp(1, 16);
            eh = sh;
          } else {
            dur = math.max(0, int.tryParse(p[7]) ?? int.tryParse(p[6]) ?? 0);
          }
          final en = st + dur;
          final isAct = op == 'ASD';
          final isCurve = op == 'ASC';
          final shX10 = _quantizeHeightX10(sh);
          final ehX10 = _quantizeHeightX10(eh);
          final seg = _AirSeg(
            startTick: st,
            endTick: en,
            startLane: lane,
            startWidth: width,
            startHeight: sh,
            endLane: el,
            endWidth: ew,
            endHeight: eh,
            endHeightX10: ehX10,
            isAction: isAct,
            isCurve: isCurve,
          );
          if (pStr == 'ASD' || pStr == 'ASC') {
            final wantAct = pStr == 'ASD';
            bool attached = false;
            for (final d in drafts) {
              if (d.airType != 8 || d.attachedSustain == null) continue;
              final sus = d.attachedSustain!;
              if (sus.segs.isEmpty) continue;
              final last = sus.segs.last;
              if (_ticksMatchChusan(last.endTick, st) &&
                  last.endLane == lane &&
                  last.endWidth == width &&
                  last.endHeightX10 == shX10 &&
                  last.isAction == wantAct) {
                sus.segs.add(seg);
                sus.endTick = en;
                sus.hasEndAction = isAct;
                attached = true;
                break;
              }
            }
            if (!attached) {
              for (final sus in orphanSustains) {
                if (sus.airType != 8 || sus.segs.isEmpty) continue;
                final last = sus.segs.last;
                if (_ticksMatchChusan(last.endTick, st) &&
                    last.endLane == lane &&
                    last.endWidth == width &&
                    last.endHeightX10 == shX10 &&
                    last.isAction == wantAct) {
                  sus.segs.add(seg);
                  sus.endTick = en;
                  sus.hasEndAction = isAct;
                  attached = true;
                  break;
                }
              }
            }
            if (!attached) {
              orphanSustains.add(_AttachedAirSustain(
                airType: 8,
                startTick: st,
                endTick: en,
                lane: lane,
                width: width,
                startHeight: sh,
                hasEndAction: isAct,
                segs: <_AirSeg>[seg],
                airParentType: null,
              ));
            }
          } else {
            final ptype = _parentTypeCode(pStr);
            _DraftNote? parent;
            for (final d in drafts) {
              if (d.airType == -1 &&
                  (ptype < 0 || d.noteType == ptype) &&
                  _ticksMatchChusan(d.endTick, st) &&
                  d.endLane == lane &&
                  d.endWidth == width) {
                parent = d;
                break;
              }
            }
            if (parent != null) {
              parent.airType = 8;
              parent.attachedSustain = _AttachedAirSustain(
                airType: 8,
                startTick: st,
                endTick: en,
                lane: lane,
                width: width,
                startHeight: sh,
                hasEndAction: isAct,
                segs: <_AirSeg>[seg],
                airParentType: _groundCodeToNoteType(parent.noteType),
              );
            } else {
              orphanSustains.add(_AttachedAirSustain(
                airType: 8,
                startTick: st,
                endTick: en,
                lane: lane,
                width: width,
                startHeight: sh,
                hasEndAction: isAct,
                segs: <_AirSeg>[seg],
                airParentType: _groundCodeToNoteType(ptype),
              ));
            }
          }
          break;

        case 'ALD':
        case 'ACR':
          int density = 0;
          double sh = 1.0;
          int dur = 0;
          int el = lane;
          int ew = width;
          double eh = 1.0;
          String color = 'DEF';
          if (p.length >= 11) {
            density = int.tryParse(p[5]) ?? 0;
            sh = double.tryParse(p[6]) ?? 1.0;
            dur = math.max(0, int.tryParse(p[7]) ?? 0);
            el = int.tryParse(p[8]) ?? lane;
            ew = (int.tryParse(p[9]) ?? width).clamp(1, 16);
            eh = double.tryParse(p[10]) ?? sh;
            if (p.length >= 12 && p[11].isNotEmpty) color = p[11];
          } else if (p.length >= 8) {
            density = int.tryParse(p[5]) ?? 0;
            sh = double.tryParse(p[6]) ?? 1.0;
            dur = math.max(0, int.tryParse(p[7]) ?? 0);
            if (p.length >= 10) {
              el = int.tryParse(p[8]) ?? lane;
              ew = (int.tryParse(p[9]) ?? width).clamp(1, 16);
            }
            eh = sh;
          } else {
            dur = math.max(0, p.length >= 6 ? (int.tryParse(p[5]) ?? 0) : 0);
          }
          final en = st + dur;
          final shX10 = _quantizeHeightX10(sh);
          final ehX10 = _quantizeHeightX10(eh);
          final seg = _GroundSeg(
            startTick: st,
            endTick: en,
            startLane: lane,
            startWidth: width,
            startHeight: sh,
            endLane: el,
            endWidth: ew,
            endHeight: eh,
            endHeightX10: ehX10,
            endHeight2X10: 0,
            isJoint: false,
            isCurve: false,
          );
          _DraftNote? parent;
          for (final d in drafts) {
            if (d.noteType != 9 ||
                d.aldDensity != density ||
                d.aldColor != color ||
                d.groundSegs.isEmpty) {
              continue;
            }
            final last = d.groundSegs.last;
            if (last.endLane == lane &&
                last.endWidth == width &&
                _ticksMatchChusan(last.endTick, st) &&
                last.endHeightX10 == shX10) {
              parent = d;
              break;
            }
          }
          if (parent != null) {
            parent.groundSegs.add(seg);
            parent.endTick = en;
            parent.endLane = el;
            parent.endWidth = ew;
          } else {
            drafts.add(_DraftNote(
              noteType: 9,
              isEx: false,
              isHeavenHold: false,
              modifier: color,
              startTick: st,
              endTick: en,
              lane: lane,
              width: width,
              endLane: el,
              endWidth: ew,
              startHeight: sh,
              slideGroup: 0,
              groundSegs: <_GroundSeg>[seg],
              aldDensity: density,
              aldColor: color,
            ));
          }
          break;

        case 'ASO':
          if (p.length < 8) break;
          final sh1 = double.tryParse(p[5]) ?? 1.0;
          final sh2 = double.tryParse(p[6]) ?? sh1;
          final dur = math.max(0, int.tryParse(p[7]) ?? 0);
          final el = p.length >= 9 ? (int.tryParse(p[8]) ?? lane) : lane;
          final ew = (p.length >= 10 ? (int.tryParse(p[9]) ?? width) : width)
              .clamp(1, 16);
          final eh1 = p.length >= 11 ? (double.tryParse(p[10]) ?? sh1) : sh1;
          double eh2 = eh1;
          String color = 'DEF';
          if (p.length >= 13) {
            eh2 = double.tryParse(p[11]) ?? eh1;
            if (p[12].isNotEmpty) color = p[12];
          } else if (p.length == 12 && p[11].isNotEmpty) {
            final parsedEh2 = double.tryParse(p[11]);
            if (parsedEh2 != null && parsedEh2.isFinite) {
              eh2 = parsedEh2;
            } else {
              color = p[11];
            }
          }
          final en = st + dur;
          final sh1X10 = _quantizeHeightX10(sh1);
          final sh2X10 = _quantizeHeightX10(sh2);
          final eh1X10 = _quantizeHeightX10(eh1);
          final eh2X10 = _quantizeHeightX10(eh2);
          final seg = _GroundSeg(
            startTick: st,
            endTick: en,
            startLane: lane,
            startWidth: width,
            startHeight: sh1,
            endLane: el,
            endWidth: ew,
            endHeight: eh1,
            endHeightX10: eh1X10,
            endHeight2X10: eh2X10,
            isJoint: false,
            isCurve: false,
          );
          _DraftNote? parent;
          for (final d in drafts) {
            if (d.noteType != 10 || d.aldColor != color || d.groundSegs.isEmpty) {
              continue;
            }
            final last = d.groundSegs.last;
            if (last.endLane == lane &&
                last.endWidth == width &&
                _ticksMatchChusan(last.endTick, st) &&
                last.endHeightX10 == sh1X10 &&
                last.endHeight2X10 == sh2X10) {
              parent = d;
              break;
            }
          }
          if (parent != null) {
            parent.groundSegs.add(seg);
            parent.endTick = en;
            parent.endLane = el;
            parent.endWidth = ew;
          } else {
            drafts.add(_DraftNote(
              noteType: 10,
              isEx: false,
              isHeavenHold: false,
              modifier: color,
              startTick: st,
              endTick: en,
              lane: lane,
              width: width,
              endLane: el,
              endWidth: ew,
              startHeight: sh1,
              slideGroup: 0,
              groundSegs: <_GroundSeg>[seg],
              aldDensity: 0,
              aldColor: color,
            ));
          }
          break;

        case 'AAC':
        case 'AACT':
          drafts.add(_DraftNote(
            noteType: 7,
            isEx: false,
            isHeavenHold: false,
            modifier: null,
            startTick: st,
            endTick: st,
            lane: lane,
            width: width,
            endLane: lane,
            endWidth: width,
            startHeight: 5.0,
            slideGroup: 0,
            groundSegs: const [],
            aldDensity: 0,
            aldColor: '',
          ));
          break;
      }
    }

    // 5. Pass 2 (`0x011f1a70` / `0x011faac0`): Generate `ProgJudgeTick` lists, apply two-stage
    //    `PROGJUDGE_AER` exclusion & `TUTORIAL` `SFL == 0` suppression, and materialize notes.
    const int maxTicksPerNote = 65536;
    final staged = <_StagedNote>[];
    int nextGroundSlot = 0;
    int nextAirHoldSlot = 0;
    int orderCounter = 0;

    List<SlideControlPoint> buildGroundPoints(List<_GroundSeg> segs) {
      if (segs.isEmpty) return const [];
      final first = segs.first;
      final pts = <SlideControlPoint>[
        SlideControlPoint(
          timeMs: tickToMs(first.startTick),
          lane: mapLane(first.startLane, first.startWidth).toDouble(),
          width: first.startWidth.toDouble(),
          isCurve: false,
          isVisible: true,
          hiSpeedGroup: resolveHiSpeedGroup(
            first.startTick,
            first.startLane,
            first.startWidth,
          ),
          scrollSpeed: dcmSpeedAtTick(first.startTick),
        ),
      ];
      for (final seg in segs) {
        pts.add(SlideControlPoint(
          timeMs: tickToMs(seg.endTick),
          lane: mapLane(seg.endLane, seg.endWidth).toDouble(),
          width: seg.endWidth.toDouble(),
          isCurve: seg.isCurve,
          isVisible: true,
          hiSpeedGroup: resolveHiSpeedGroup(
            seg.endTick,
            seg.endLane,
            seg.endWidth,
          ),
          scrollSpeed: dcmSpeedAtTick(seg.endTick),
        ));
      }
      return pts;
    }

    List<ProgJudgeTick> buildAirProgTicks(_AttachedAirSustain sus) {
      final segs = sus.segs;
      if (segs.isEmpty) return const [];
      final raw = <({int absTick, double timeMs, int kind, bool isJudge})>[];
      int guard = 0;
      bool skipFirst = true;
      int cur = segs.first.startTick +
          foldStep(bpmAtTick(segs.first.startTick), progjudgeBpm);

      for (int si = 0; si < segs.length; si++) {
        final seg = segs[si];
        if (si > 0 && segs[si - 1].isAction) {
          raw.add((
            absTick: seg.startTick,
            timeMs: tickToMs(seg.startTick),
            kind: 6,
            isJudge: false,
          ));
          skipFirst = true;
          cur = seg.startTick + foldStep(bpmAtTick(seg.startTick), progjudgeBpm);
        }
        while (cur < seg.endTick && guard < maxTicksPerNote) {
          guard++;
          raw.add((
            absTick: cur,
            timeMs: tickToMs(cur),
            kind: 5,
            isJudge: !skipFirst,
          ));
          skipFirst = false;
          cur += foldStep(bpmAtTick(cur), progjudgeBpm);
        }
      }

      final finalEnd = segs.last.endTick;
      raw.add((
        absTick: finalEnd,
        timeMs: tickToMs(finalEnd),
        kind: 7,
        isJudge: false,
      ));

      // Air `PROGJUDGE_AER` tail exclusion (`0x011f3a7a..0x011f3c7b`):
      // ONLY when ending segment has NO tail AirAction (`AHX` or final `ASC`).
      final noEndAction = (sus.airType == 5 && !sus.hasEndAction) ||
          (sus.airType == 8 && !segs.last.isAction);

      final result = <ProgJudgeTick>[];
      for (final item in raw) {
        bool keep = item.isJudge;
        if (keep && noEndAction && progjudgeAer >= 0.0) {
          final step = foldStep(bpmAtTick(item.absTick), progjudgeBpm);
          final aerMargin = (step * progjudgeAer).floor();
          if (item.absTick + aerMargin >= sus.endTick) {
            keep = false;
          }
        }
        if (keep && isInSflZero(item.timeMs)) {
          keep = false;
        }
        result.add(ProgJudgeTick(
          absTick: item.absTick,
          timeMs: item.timeMs,
          kind: item.kind,
          isJudge: keep,
        ));
      }
      return result;
    }

    void materializeAirSustain(
      _AttachedAirSustain sus,
      _ParentLinkKind parentKind,
      int parentSlot,
      int airHoldSlot,
    ) {
      final startMs = tickToMs(sus.startTick);
      final endMs = tickToMs(sus.endTick);
      final progAir = buildAirProgTicks(sus);
      final activeTicksMs = <double>[
        for (final t in progAir)
          if (t.isJudge) t.timeMs,
      ];

      final first = sus.segs.first;
      final headGroup = resolveHiSpeedGroup(first.startTick, first.startLane, first.startWidth);
      final headSpeed = dcmSpeedAtTick(first.startTick);
      bool hasSplitSpeed = false;
      for (final s in sus.segs) {
        if (resolveHiSpeedGroup(s.startTick, s.startLane, s.startWidth) != headGroup ||
            resolveHiSpeedGroup(s.endTick, s.endLane, s.endWidth) != headGroup ||
            (dcmSpeedAtTick(s.startTick) - headSpeed).abs() > 1e-9 ||
            (dcmSpeedAtTick(s.endTick) - headSpeed).abs() > 1e-9) {
          hasSplitSpeed = true;
          break;
        }
      }
      final hasPath = sus.airType == 8 || sus.segs.length > 1 || hasSplitSpeed;
      final slidePts = <SlideControlPoint>[];
      if (hasPath) {
        slidePts.add(SlideControlPoint(
          timeMs: tickToMs(first.startTick),
          lane: mapLane(first.startLane, first.startWidth).toDouble(),
          width: first.startWidth.toDouble(),
          isCurve: false,
          hiSpeedGroup: headGroup,
          scrollSpeed: headSpeed,
        ));
        for (final seg in sus.segs) {
          slidePts.add(SlideControlPoint(
            timeMs: tickToMs(seg.endTick),
            lane: mapLane(seg.endLane, seg.endWidth).toDouble(),
            width: seg.endWidth.toDouble(),
            isCurve: seg.isCurve,
            hiSpeedGroup: resolveHiSpeedGroup(seg.endTick, seg.endLane, seg.endWidth),
            scrollSpeed: dcmSpeedAtTick(seg.endTick),
          ));
        }
      }

      final hasEndAction = sus.airType == 8
          ? (sus.segs.isNotEmpty && sus.segs.last.isAction)
          : sus.hasEndAction;

      staged.add(_StagedNote(
        layer: 1,
        parentKind: parentKind,
        parentSlot: parentSlot,
        groundSlot: null,
        airHoldSlot: airHoldSlot,
        order: orderCounter++,
        absTick: sus.startTick,
        note: ChartNote(
          id: 0,
          type: NoteType.airHold,
          lane: mapLane(sus.lane, sus.width),
          width: sus.width,
          timeMs: startMs,
          endTimeMs: endMs,
          // Authentic `chusanApp.exe`: AirHold/AirSlide retains `+1` initial AirUp head judge!
          omitHeadJudge: false,
          airDirection: AirDirection.up,
          slidePoints: slidePts,
          tickTimesMs: activeTicksMs,
          hiSpeedGroup: headGroup,
          scrollSpeed: headSpeed,
          isAirSlide: sus.airType == 8,
          hasEndAction: hasEndAction,
          airParentType: sus.airParentType,
          progJudgeTicks: progAir,
        ),
      ));

      // Emit one `AirAction` ONLY for `AHD` and `ASD` segments (`isAction == true`).
      // `AHX` and `ASC` NEVER emit ghost `AirAction`s.
      for (final seg in sus.segs) {
        if (!seg.isAction) continue;
        final segEndMs = tickToMs(seg.endTick);
        staged.add(_StagedNote(
          layer: 2,
          parentKind: _ParentLinkKind.airHold,
          parentSlot: airHoldSlot,
          groundSlot: null,
          airHoldSlot: null,
          order: orderCounter++,
          absTick: seg.endTick,
          note: ChartNote(
            id: 0,
            type: NoteType.airAction,
            lane: mapLane(seg.endLane, seg.endWidth),
            width: seg.endWidth,
            timeMs: segEndMs,
            airDirection: AirDirection.up,
            hiSpeedGroup: resolveHiSpeedGroup(seg.endTick, seg.endLane, seg.endWidth),
            scrollSpeed: dcmSpeedAtTick(seg.endTick),
          ),
        ));
      }
    }

    for (final d in drafts) {
      final startMs = tickToMs(d.startTick);
      final endMs = tickToMs(d.endTick);
      final headGroup = resolveHiSpeedGroup(d.startTick, d.lane, d.width);
      final headSpeed = dcmSpeedAtTick(d.startTick);
      int? groundSlot;

      switch (d.noteType) {
        case 0:
        case 4:
        case 6:
        case 11:
          final noteType = switch (d.noteType) {
            0 => NoteType.tap,
            4 => NoteType.exTap,
            6 => NoteType.flick,
            _ => NoteType.damage,
          };
          groundSlot = nextGroundSlot++;
          staged.add(_StagedNote(
            layer: 0,
            parentKind: _ParentLinkKind.none,
            parentSlot: -1,
            groundSlot: groundSlot,
            airHoldSlot: null,
            order: orderCounter++,
            absTick: d.startTick,
            note: ChartNote(
              id: 0,
              type: noteType,
              lane: mapLane(d.lane, d.width),
              width: d.width,
              timeMs: startMs,
              isEx: d.noteType == 4,
              isFlick: d.noteType == 6,
              hiSpeedGroup: headGroup,
              scrollSpeed: headSpeed,
            ),
          ));
          break;

        case 1:
        case 13:
          // Hold (`HLD`/`HXD`) & HeavenHold (`HHD`/`HHX`) (`0x011f2593..0x011f2c6f`):
          // Always pushes `kind=1, isJudge=true` tail before ground AER filtering.
          final rawProg = <({int absTick, double timeMs, int kind})>[];
          final dur = d.endTick - d.startTick;
          int offset = foldStep(bpmAtTick(d.startTick), progjudgeBpm);
          int guard = 0;
          while (offset < dur && guard < maxTicksPerNote) {
            guard++;
            final t = d.startTick + offset;
            rawProg.add((absTick: t, timeMs: tickToMs(t), kind: 0));
            offset += foldStep(bpmAtTick(t), progjudgeBpm);
          }
          rawProg.add((absTick: d.endTick, timeMs: endMs, kind: 1));

          final hasAttachedAir = d.airType == 3 || d.airType == 5 || d.airType == 8;
          final progGround = <ProgJudgeTick>[];
          for (final item in rawProg) {
            bool keep = true;
            if (hasAttachedAir) {
              if (isTutorial) {
                keep = false;
              } else if (progjudgeAer >= 0.0) {
                final step = foldStep(bpmAtTick(item.absTick), progjudgeBpm);
                final aerMargin = (step * progjudgeAer).floor();
                if (item.absTick + aerMargin >= d.endTick) {
                  keep = false;
                }
              }
            }
            if (keep && isInSflZero(item.timeMs)) {
              keep = false;
            }
            progGround.add(ProgJudgeTick(
              absTick: item.absTick,
              timeMs: item.timeMs,
              kind: item.kind,
              isJudge: keep,
            ));
          }
          final activeTicksMs = <double>[
            for (final t in progGround)
              if (t.isJudge) t.timeMs,
          ];

          final mappedLane = mapLane(d.lane, d.width);
          final List<SlideControlPoint> holdPts;
          if (d.groundSegs.isNotEmpty) {
            holdPts = buildGroundPoints(d.groundSegs);
          } else {
            final tailGroup = resolveHiSpeedGroup(d.endTick, d.lane, d.width);
            final tailSpeed = dcmSpeedAtTick(d.endTick);
            final splitHold =
                tailGroup != headGroup || (tailSpeed - headSpeed).abs() > 1e-9;
            holdPts = splitHold
                ? <SlideControlPoint>[
                    SlideControlPoint(
                      timeMs: startMs,
                      lane: mappedLane.toDouble(),
                      width: d.width.toDouble(),
                      hiSpeedGroup: headGroup,
                      scrollSpeed: headSpeed,
                    ),
                    SlideControlPoint(
                      timeMs: endMs,
                      lane: mappedLane.toDouble(),
                      width: d.width.toDouble(),
                      hiSpeedGroup: tailGroup,
                      scrollSpeed: tailSpeed,
                    ),
                  ]
                : const [];
          }

          groundSlot = nextGroundSlot++;
          staged.add(_StagedNote(
            layer: 0,
            parentKind: _ParentLinkKind.none,
            parentSlot: -1,
            groundSlot: groundSlot,
            airHoldSlot: null,
            order: orderCounter++,
            absTick: d.startTick,
            note: ChartNote(
              id: 0,
              type: NoteType.hold,
              lane: mappedLane,
              width: d.width,
              timeMs: startMs,
              endTimeMs: endMs,
              isEx: d.isEx,
              isHeavenHold: d.isHeavenHold,
              slideGroup: d.slideGroup,
              slidePoints: holdPts,
              tickTimesMs: activeTicksMs,
              progJudgeTicks: progGround,
              hiSpeedGroup: headGroup,
              scrollSpeed: headSpeed,
            ),
          ));
          break;

        case 2:
          // Slide (`SLD`/`SLC`/`SXD`/`SXC`) (`0x011f1b53..0x011f258e`):
          // `SLD`/`SXD` (`isJoint=true`) emits `kind=3` and resets grid; `SLC`/`SXC`
          // steps continuously; `kind=4` tail always pushed before ground AER filtering.
          final rawProg = <({int absTick, double timeMs, int kind})>[];
          if (d.groundSegs.isNotEmpty) {
            final segs = d.groundSegs;
            int cur = segs.first.startTick +
                foldStep(bpmAtTick(segs.first.startTick), progjudgeBpm);
            int guard = 0;
            for (int si = 0; si < segs.length; si++) {
              final seg = segs[si];
              if (si > 0 && segs[si - 1].isJoint) {
                rawProg.add((
                  absTick: seg.startTick,
                  timeMs: tickToMs(seg.startTick),
                  kind: 3,
                ));
                cur = seg.startTick + foldStep(bpmAtTick(seg.startTick), progjudgeBpm);
              }
              while (cur < seg.endTick && guard < maxTicksPerNote) {
                guard++;
                rawProg.add((absTick: cur, timeMs: tickToMs(cur), kind: 2));
                cur += foldStep(bpmAtTick(cur), progjudgeBpm);
              }
            }
            final lastEnd = segs.last.endTick;
            rawProg.add((absTick: lastEnd, timeMs: tickToMs(lastEnd), kind: 4));
          }

          final hasAttachedAir = d.airType == 3 || d.airType == 5 || d.airType == 8;
          final progGround = <ProgJudgeTick>[];
          for (final item in rawProg) {
            bool keep = true;
            if (hasAttachedAir) {
              if (isTutorial) {
                keep = false;
              } else if (progjudgeAer >= 0.0) {
                final step = foldStep(bpmAtTick(item.absTick), progjudgeBpm);
                final aerMargin = (step * progjudgeAer).floor();
                if (item.absTick + aerMargin >= d.endTick) {
                  keep = false;
                }
              }
            }
            if (keep && isInSflZero(item.timeMs)) {
              keep = false;
            }
            progGround.add(ProgJudgeTick(
              absTick: item.absTick,
              timeMs: item.timeMs,
              kind: item.kind,
              isJudge: keep,
            ));
          }
          final activeTicksMs = <double>[
            for (final t in progGround)
              if (t.isJudge) t.timeMs,
          ];
          final hasCurve = d.groundSegs.any((s) => s.isCurve);
          final slidePts = buildGroundPoints(d.groundSegs);

          groundSlot = nextGroundSlot++;
          staged.add(_StagedNote(
            layer: 0,
            parentKind: _ParentLinkKind.none,
            parentSlot: -1,
            groundSlot: groundSlot,
            airHoldSlot: null,
            order: orderCounter++,
            absTick: d.startTick,
            note: ChartNote(
              id: 0,
              type: hasCurve ? NoteType.slideCurve : NoteType.slide,
              lane: mapLane(d.lane, d.width),
              width: d.width,
              timeMs: startMs,
              endTimeMs: endMs,
              isEx: d.isEx,
              slideGroup: d.slideGroup,
              slidePoints: slidePts,
              tickTimesMs: activeTicksMs,
              progJudgeTicks: progGround,
              hiSpeedGroup: headGroup,
              scrollSpeed: headSpeed,
            ),
          ));
          break;

        case 9:
          // AirLadder / AirCrush (`ALD`/`ACR`, `0x011faac0`):
          // Merged chain; `density <= 0 || end <= start` emits 0 ticks.
          final progTicks = <ProgJudgeTick>[];
          final tickTimes = <double>[];
          if (d.aldDensity > 0 && d.endTick > d.startTick) {
            int t = d.startTick;
            int guard = 0;
            while (t < d.endTick && guard < maxTicksPerNote) {
              guard++;
              final ms = tickToMs(t);
              progTicks.add(ProgJudgeTick(
                absTick: t,
                timeMs: ms,
                kind: 8,
                isJudge: true,
              ));
              tickTimes.add(ms);
              t += d.aldDensity;
            }
            if (t == d.endTick) {
              final ms = tickToMs(d.endTick);
              progTicks.add(ProgJudgeTick(
                absTick: d.endTick,
                timeMs: ms,
                kind: 8,
                isJudge: true,
              ));
              tickTimes.add(ms);
            }
          }
          final aldPts = buildGroundPoints(d.groundSegs);
          staged.add(_StagedNote(
            layer: 1,
            parentKind: _ParentLinkKind.none,
            parentSlot: -1,
            groundSlot: null,
            airHoldSlot: null,
            order: orderCounter++,
            absTick: d.startTick,
            note: ChartNote(
              id: 0,
              type: NoteType.airAction,
              lane: mapLane(d.lane, d.width),
              width: d.width,
              timeMs: startMs,
              endTimeMs: endMs,
              isAirCrush: true,
              isDecorativeAirCrush: progTicks.isEmpty,
              airDirection: AirDirection.up,
              slidePoints: aldPts,
              tickTimesMs: tickTimes,
              progJudgeTicks: progTicks,
              hiSpeedGroup: headGroup,
              scrollSpeed: headSpeed,
            ),
          ));
          break;

        case 10:
          // AirSolid (`ASO`, `0x011fd0aa`): pure decorative, 0 judge units.
          final asoPts = buildGroundPoints(d.groundSegs);
          staged.add(_StagedNote(
            layer: 1,
            parentKind: _ParentLinkKind.none,
            parentSlot: -1,
            groundSlot: null,
            airHoldSlot: null,
            order: orderCounter++,
            absTick: d.startTick,
            note: ChartNote(
              id: 0,
              type: NoteType.airAction,
              lane: mapLane(d.lane, d.width),
              width: d.width,
              timeMs: startMs,
              endTimeMs: endMs,
              isAirCrush: true,
              isDecorativeAirCrush: true,
              airDirection: AirDirection.up,
              slidePoints: asoPts,
              tickTimesMs: const [],
              progJudgeTicks: const [],
              hiSpeedGroup: headGroup,
              scrollSpeed: headSpeed,
            ),
          ));
          break;

        case 7:
          // Explicit standalone `AAC` / `AACT`.
          staged.add(_StagedNote(
            layer: 2,
            parentKind: _ParentLinkKind.none,
            parentSlot: -1,
            groundSlot: null,
            airHoldSlot: null,
            order: orderCounter++,
            absTick: d.startTick,
            note: ChartNote(
              id: 0,
              type: NoteType.airAction,
              lane: mapLane(d.lane, d.width),
              width: d.width,
              timeMs: startMs,
              airDirection: AirDirection.up,
              hiSpeedGroup: headGroup,
              scrollSpeed: headSpeed,
            ),
          ));
          break;
      }

      if (d.attachedImpulse != null) {
        final imp = d.attachedImpulse!;
        final impMs = tickToMs(imp.absTick);
        staged.add(_StagedNote(
          layer: 1,
          parentKind:
              groundSlot != null ? _ParentLinkKind.ground : _ParentLinkKind.none,
          parentSlot: groundSlot ?? -1,
          groundSlot: null,
          airHoldSlot: null,
          order: orderCounter++,
          absTick: imp.absTick,
          note: ChartNote(
            id: 0,
            type: mapAirType(imp.type),
            lane: mapLane(imp.lane, imp.width),
            width: imp.width,
            timeMs: impMs,
            airDirection: mapAirDir(imp.dir),
            airParentType: _groundCodeToNoteType(d.noteType),
            hiSpeedGroup: resolveHiSpeedGroup(imp.absTick, imp.lane, imp.width),
            scrollSpeed: dcmSpeedAtTick(imp.absTick),
          ),
        ));
      }

      if (d.attachedSustain != null) {
        final ahSlot = nextAirHoldSlot++;
        materializeAirSustain(
          d.attachedSustain!,
          groundSlot != null ? _ParentLinkKind.ground : _ParentLinkKind.none,
          groundSlot ?? -1,
          ahSlot,
        );
      }
    }

    // Materialize synthetic-test orphan Air impulses & AirHold/AirSlide chains.
    for (final (imp, pType) in orphanImpulses) {
      final impMs = tickToMs(imp.absTick);
      staged.add(_StagedNote(
        layer: 1,
        parentKind: _ParentLinkKind.none,
        parentSlot: -1,
        groundSlot: null,
        airHoldSlot: null,
        order: orderCounter++,
        absTick: imp.absTick,
        note: ChartNote(
          id: 0,
          type: mapAirType(imp.type),
          lane: mapLane(imp.lane, imp.width),
          width: imp.width,
          timeMs: impMs,
          airDirection: mapAirDir(imp.dir),
          airParentType: pType,
          hiSpeedGroup: resolveHiSpeedGroup(imp.absTick, imp.lane, imp.width),
          scrollSpeed: dcmSpeedAtTick(imp.absTick),
        ),
      ));
    }

    for (final sus in orphanSustains) {
      final ahSlot = nextAirHoldSlot++;
      materializeAirSustain(sus, _ParentLinkKind.none, -1, ahSlot);
    }

    // Sort deterministically by (absTick, layer, lane, width, order).
    staged.sort((a, b) {
      final c = a.absTick.compareTo(b.absTick);
      if (c != 0) return c;
      final lc = a.layer.compareTo(b.layer);
      if (lc != 0) return lc;
      final laneC = a.note.lane.compareTo(b.note.lane);
      if (laneC != 0) return laneC;
      final wC = a.note.width.compareTo(b.note.width);
      if (wC != 0) return wC;
      return a.order.compareTo(b.order);
    });

    // Assign final stable 1-based IDs and resolve `parentNoteId`.
    final groundSlotToId = <int, int>{};
    final airHoldSlotToId = <int, int>{};
    for (int i = 0; i < staged.length; i++) {
      final id = i + 1;
      final item = staged[i];
      if (item.groundSlot != null) groundSlotToId[item.groundSlot!] = id;
      if (item.airHoldSlot != null) airHoldSlotToId[item.airHoldSlot!] = id;
    }

    final notes = <ChartNote>[];
    for (int i = 0; i < staged.length; i++) {
      final id = i + 1;
      final item = staged[i];
      final n = item.note;
      final int? resolvedParentId = switch (item.parentKind) {
        _ParentLinkKind.none => null,
        _ParentLinkKind.ground => groundSlotToId[item.parentSlot],
        _ParentLinkKind.airHold => airHoldSlotToId[item.parentSlot],
      };
      notes.add(ChartNote(
        id: id,
        type: n.type,
        lane: n.lane,
        width: n.width,
        timeMs: n.timeMs,
        endTimeMs: n.endTimeMs,
        isEx: n.isEx,
        isFlick: n.isFlick,
        isAirCrush: n.isAirCrush,
        omitHeadJudge: n.omitHeadJudge,
        airDirection: n.airDirection,
        parentNoteId: resolvedParentId,
        slidePoints: n.slidePoints,
        tickTimesMs: n.tickTimesMs,
        hiSpeedGroup: n.hiSpeedGroup,
        scrollSpeed: n.scrollSpeed,
        isHeavenHold: n.isHeavenHold,
        isAirSlide: n.isAirSlide,
        isDecorativeAirCrush: n.isAirCrush ? n.isDecorativeAirCrush : null,
        hasEndAction: n.hasEndAction,
        airParentType: n.airParentType,
        slideGroup: n.slideGroup,
        progJudgeTicks: n.progJudgeTicks,
      ));
    }

    // Compute durationMs & exact totalComboWeight (`T_JUDGE_ALL`).
    double maxTimeMs = 0.0;
    int totalWeight = 0;
    for (final n in notes) {
      if (!n.isDecorativeAirCrush && n.effectiveEndMs > maxTimeMs) {
        maxTimeMs = n.effectiveEndMs;
      }
      if (n.isAirCrush) {
        totalWeight += n.tickTimesMs.length;
      } else if (n.type == NoteType.hold ||
          n.type == NoteType.slide ||
          n.type == NoteType.slideCurve ||
          n.type == NoteType.airHold) {
        totalWeight += (n.omitHeadJudge ? 0 : 1) + n.tickTimesMs.length;
      } else {
        totalWeight += 1;
      }
    }
    if (maxTimeMs == 0.0) {
      for (final n in notes) {
        if (n.effectiveEndMs > maxTimeMs) maxTimeMs = n.effectiveEndMs;
      }
    }

    return CompiledChart(
      musicId: parsedMusicId,
      diffIdx: diffIdx,
      title: title,
      artist: artist,
      constant: constant,
      creator: creator,
      resolution: resolution,
      baseBpm: baseBpm,
      durationMs: maxTimeMs + 2000.0,
      totalComboWeight: math.max(1, totalWeight),
      bpmEvents: compiledBpmEvents,
      speedEvents: speedEvents,
      notes: notes,
      isTutorial: isTutorial,
    );
  }
}
