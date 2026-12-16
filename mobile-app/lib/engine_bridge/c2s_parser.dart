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

class _RawSlideSegment {
  const _RawSlideSegment({
    required this.startAbsTick,
    required this.endAbsTick,
    required this.startLane,
    required this.startWidth,
    required this.endLane,
    required this.endWidth,
    required this.isCurve,
    required this.hiSpeedGroup,
    this.isEx = false,
    this.parentType,
  });

  final int startAbsTick;
  final int endAbsTick;
  final int startLane;
  final int startWidth;
  final int endLane;
  final int endWidth;
  final bool isCurve;
  final int hiSpeedGroup;
  final bool isEx;
  final String? parentType;
}

class _RawAirHoldSegment {
  const _RawAirHoldSegment({
    required this.startAbsTick,
    required this.endAbsTick,
    required this.startLane,
    required this.startWidth,
    required this.endLane,
    required this.endWidth,
    required this.isCurve,
    required this.hasPath,
    this.parentType,
  });

  final int startAbsTick;
  final int endAbsTick;
  final int startLane;
  final int startWidth;
  final int endLane;
  final int endWidth;
  final bool isCurve;
  final bool hasPath;
  final String? parentType;
}

/// Clean-room pure Dart `.c2s` plaintext chart parser & timeline compiler.
///
/// Supports BPM_DEF, BPM, MET, MET_DEF, RESOLUTION, PROGJUDGE_BPM/AER, SFL, TIL, DCM,
/// TAP, CHR (ExTAP), FLK (FLICK), HLD/HXD (HOLD), SLD/SLC/SXD/SXC (SLIDE straight & curve),
/// AIR/AUL/AUR/ADW/ADL/ADR, AHD/AHX (AIR-HOLD), AAC (AIR-ACTION), ASD/ASC/ALD,
/// and MNE/DMG (DAMAGE mines), plus horizontal mirroring and exact piecewise
/// tick-to-millisecond integration on the authentic fixed 384-tick/measure grid.
class C2sParser {
  static const int defaultResolution = 384;
  static const double defaultProgjudgeBpm = 240.0;
  static const double defaultProgjudgeAer = 0.999;

  /// Computes the CHUNITHM `PROGJUDGE` sampling step in ticks at a given BPM
  /// (exact match to Rust `chuni_chart::compiler::compute_progjudge_step_ticks`).
  static int computeProgjudgeStepTicks(
    double bpm,
    double progjudgeBpm,
    double progjudgeAer,
    int resolution,
  ) {
    final quarter = math.max(1, math.max(4, resolution) ~/ 4).toDouble();
    final threshold = math.max(
      1.0,
      math.max(1.0, progjudgeBpm) * math.max(0.01, progjudgeAer),
    );
    final safeBpm = math.max(1.0, bpm);

    double step = quarter;
    // Subdivide when BPM is slower than threshold (e.g. 170 < 239.76 -> step = 48).
    while (safeBpm * (quarter / step) < threshold && step > 6.0) {
      step *= 0.5;
    }
    // Coarsen when BPM is >= 2x threshold (e.g. 500 >= 479.52 -> step = 192).
    while (safeBpm * (quarter / step) >= threshold * 2.0 &&
        step < resolution * 2.0) {
      step *= 2.0;
    }

    return math.max(1, step.round());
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
    int resolution = defaultResolution;
    double baseBpm = 120.0;
    double progjudgeBpm = defaultProgjudgeBpm;
    double progjudgeAer = defaultProgjudgeAer;
    String creator = '';
    int parsedMusicId = musicId;

    final rawBpms = <_RawBpmEvent>[];
    final metEvents = <_MetEvent>[];
    final rawSfls = <List<String>>[];
    final rawTils = <List<String>>[];
    final rawDcms = <List<String>>[];
    final rawNoteLines = <List<String>>[];

    final lines = content.split(RegExp(r'\r?\n'));
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) {
        continue;
      }
      final parts = line.split(RegExp(r'[\t ]+'));
      if (parts.isEmpty) continue;
      final op = parts[0].toUpperCase();

      switch (op) {
        case 'MUSIC':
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
          if (parts.length >= 2) {
            final v = int.tryParse(parts[1]);
            if (v != null && v > 0) resolution = v;
          }
          break;
        case 'CLK_DEF':
          // Click subdivision metadata only; NEVER overwrites measure resolution!
          break;
        case 'PROGJUDGE_BPM':
          if (parts.length >= 2) {
            final v = double.tryParse(parts[1]);
            if (v != null && v > 0) progjudgeBpm = v;
          }
          break;
        case 'PROGJUDGE_AER':
          if (parts.length >= 2) {
            final v = double.tryParse(parts[1]);
            if (v != null && v > 0) progjudgeAer = v;
          }
          break;
        case 'BPM_DEF':
          if (parts.length >= 2) {
            final v = double.tryParse(parts[1]);
            if (v != null && v > 0) baseBpm = v;
          }
          break;
        case 'MET_DEF':
          // `.c2s` format: MET_DEF <den> <num>
          if (parts.length >= 3) {
            final den = int.tryParse(parts[1]) ?? 4;
            final num = int.tryParse(parts[2]) ?? 4;
            if (metEvents.isEmpty && num > 0 && den > 0) {
              metEvents.add(_MetEvent(measure: 0, tick: 0, numerator: num, denominator: den));
            }
          }
          break;
        case 'BPM':
          if (parts.length >= 4) {
            final m = int.tryParse(parts[1]) ?? 0;
            final t = int.tryParse(parts[2]) ?? 0;
            final b = double.tryParse(parts[3]) ?? baseBpm;
            if (b > 0) {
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
              metEvents.add(_MetEvent(measure: m, tick: t, numerator: num, denominator: den));
            }
          }
          break;
        case 'SFL':
          rawSfls.add(parts);
          break;
        case 'TIL':
          rawTils.add(parts);
          break;
        case 'DCM':
          rawDcms.add(parts);
          break;
        case 'TAP':
        case 'CHR':
        case 'XTP':
        case 'XTR':
        case 'FLK':
        case 'HLD':
        case 'HXD':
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
        case 'MNE':
        case 'DMG':
          rawNoteLines.add(parts);
          break;
        default:
          // Ignore statistics (T_*) and unknown informational opcodes.
          break;
      }
    }

    // 1. Authentic `.c2s` serialized coordinates ALWAYS live on a fixed
    //    `resolution`-tick (384-tick) per measure grid (`specs/c2s_judge_math.md` §1.3).
    //    `MET` changes visual barline division only and does NOT warp absTick.
    int toAbsTick(int measure, int tick) => measure * resolution + tick;

    // 2. Build piecewise-linear tick -> timeMs timeline from BPM events.
    if (rawBpms.isEmpty) {
      rawBpms.add(_RawBpmEvent(measure: 0, tick: 0, bpm: baseBpm));
    }
    final bpmWithAbs = rawBpms
        .map((e) => (absTick: toAbsTick(e.measure, e.tick), event: e))
        .toList()
      ..sort((a, b) => a.absTick.compareTo(b.absTick));

    // Ensure a BPM event exists at tick 0.
    if (bpmWithAbs.first.absTick > 0) {
      bpmWithAbs.insert(
        0,
        (absTick: 0, event: _RawBpmEvent(measure: 0, tick: 0, bpm: baseBpm)),
      );
    } else {
      baseBpm = bpmWithAbs.first.event.bpm;
    }

    // Deduplicate same-tick BPM events (keep last).
    final dedupBpms = <({int absTick, int measure, int tick, double bpm, double timeMs})>[];
    final ticksPerBeat = resolution / 4.0;
    double curTimeMs = 0.0;
    int prevTick = 0;
    double prevBpm = bpmWithAbs.first.event.bpm;

    for (int i = 0; i < bpmWithAbs.length; i++) {
      final item = bpmWithAbs[i];
      if (i > 0 && item.absTick == bpmWithAbs[i - 1].absTick) {
        // Overwrite last entry at same tick.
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
      if (item.absTick > prevTick) {
        final deltaTicks = item.absTick - prevTick;
        curTimeMs += (deltaTicks / ticksPerBeat) * (60000.0 / prevBpm);
      }
      dedupBpms.add((
        absTick: item.absTick,
        measure: item.event.measure,
        tick: item.event.tick,
        bpm: item.event.bpm,
        timeMs: curTimeMs,
      ));
      prevTick = item.absTick;
      prevBpm = item.event.bpm;
    }

    double bpmAtTick(int absTick) {
      if (dedupBpms.isEmpty) return baseBpm;
      if (absTick <= 0) return dedupBpms.first.bpm;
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
      if (absTick <= 0) return 0.0;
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

    // 3. Parse SpeedEvents (SFL, TIL, DCM).
    final speedEvents = <SpeedEvent>[];
    for (final p in rawSfls) {
      if (p.length >= 5) {
        final m = int.tryParse(p[1]) ?? 0;
        final t = int.tryParse(p[2]) ?? 0;
        final lenTicks = int.tryParse(p[3]) ?? 0;
        final scale = double.tryParse(p[4]) ?? 1.0;
        final startTick = toAbsTick(m, t);
        final startMs = tickToMs(startTick);
        final endMs = tickToMs(startTick + math.max(0, lenTicks));
        speedEvents.add(
          SpeedEvent(
            timeMs: startMs,
            durationMs: math.max(0.0, endMs - startMs),
            speedMultiplier: scale,
            hiSpeedGroup: 0,
          ),
        );
      }
    }
    for (final p in rawTils) {
      // Support both:
      //   TIL <group> <measure> <tick> <speedScale>
      //   TIL <measure> <tick> <speedScale>
      if (p.length >= 5) {
        final group = int.tryParse(p[1]) ?? 0;
        final m = int.tryParse(p[2]) ?? 0;
        final t = int.tryParse(p[3]) ?? 0;
        final scale = double.tryParse(p[4]) ?? 1.0;
        speedEvents.add(
          SpeedEvent(
            timeMs: tickToMs(toAbsTick(m, t)),
            durationMs: 0.0,
            speedMultiplier: scale,
            hiSpeedGroup: group,
          ),
        );
      } else if (p.length == 4) {
        final m = int.tryParse(p[1]) ?? 0;
        final t = int.tryParse(p[2]) ?? 0;
        final scale = double.tryParse(p[3]) ?? 1.0;
        speedEvents.add(
          SpeedEvent(
            timeMs: tickToMs(toAbsTick(m, t)),
            durationMs: 0.0,
            speedMultiplier: scale,
            hiSpeedGroup: 0,
          ),
        );
      }
    }
    for (final p in rawDcms) {
      if (p.length >= 5) {
        final m = int.tryParse(p[1]) ?? 0;
        final t = int.tryParse(p[2]) ?? 0;
        final lenTicks = int.tryParse(p[3]) ?? 0;
        final scale = double.tryParse(p[4]) ?? 1.0;
        final startTick = toAbsTick(m, t);
        final startMs = tickToMs(startTick);
        final endMs = tickToMs(startTick + math.max(0, lenTicks));
        speedEvents.add(
          SpeedEvent(
            timeMs: startMs,
            durationMs: math.max(0.0, endMs - startMs),
            speedMultiplier: scale,
            hiSpeedGroup: 0,
          ),
        );
      }
    }
    speedEvents.sort((a, b) => a.timeMs.compareTo(b.timeMs));

    // Mirror helpers
    int mapLane(int lane, int width) {
      final w = width.clamp(1, 16);
      final raw = mirror ? (16 - lane - w) : lane;
      return raw.clamp(0, 16 - w);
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

    // Generate progressive sustain ticks strictly after `startTick` using
    // authentic `PROGJUDGE_BPM` / `PROGJUDGE_AER` octave folding.
    // - `Hold` (`HLD`/`HXD`): `includeEnd = false` (strictly interior ticks).
    // - `Slide` (`SLD`/`SLC`/`SXD`/`SXC`): `includeEnd = !hasAttachedTailChild`.
    // - `AirHold` (`AHD`/`AHX`/`ASD`/`ASC`): interior ticks (`includeEnd = false`)
    //   plus a tail `AirAction` (`AAC`) at each unsuppressed segment endpoint.
    List<double> buildProgjudgeTicks(
      int startTick,
      int endTick, {
      required bool includeEnd,
    }) {
      final result = <double>[];
      if (endTick <= startTick) return result;
      int cur = startTick;
      int guard = 0;
      const maxTicks = 65536;
      while (guard < maxTicks) {
        guard++;
        final step = computeProgjudgeStepTicks(
          bpmAtTick(cur),
          progjudgeBpm,
          progjudgeAer,
          resolution,
        );
        final next = cur + step;
        if (includeEnd) {
          if (next > endTick) break;
        } else {
          if (next >= endTick) break;
        }
        result.add(tickToMs(next));
        cur = next;
      }
      return result;
    }

    // Generate Air-Crush (`ALD`) ticks for `density > 0` (`density <= 0` = decorative 0 units).
    List<double> buildAirCrushTicks(int startTick, int endTick, int density) {
      if (density <= 0) return const <double>[];
      final result = <double>[];
      int cur = startTick;
      int guard = 0;
      const maxTicks = 65536;
      while (cur <= endTick && guard < maxTicks) {
        guard++;
        result.add(tickToMs(cur));
        if (density >= (endTick - startTick) + 1) break;
        cur += density;
      }
      return result;
    }

    // Pre-scan tail-attachment children so Slide & AirHold suppress tail ticks
    // whenever an overlapping AIR* / FLK / playable ALD attaches at `endTick`.
    final slideTailChildren = <int, List<(int lane, int width)>>{};
    final airHoldTailSuppressors = <int, List<(int lane, int width)>>{};
    for (final p in rawNoteLines) {
      if (p.length < 5) continue;
      final op = p[0].toUpperCase();
      final m = int.tryParse(p[1]) ?? 0;
      final t = int.tryParse(p[2]) ?? 0;
      final rawLane = int.tryParse(p[3]) ?? 0;
      final rawWidth = (int.tryParse(p[4]) ?? 4).clamp(1, 16);
      final lane = mapLane(rawLane, rawWidth);
      final absTick = toAbsTick(m, t);

      if (op == 'FLK' ||
          op == 'AIR' ||
          op == 'AUP' ||
          op == 'AUL' ||
          op == 'AUR' ||
          op == 'ADW' ||
          op == 'ADL' ||
          op == 'ADR' ||
          op == 'AHD' ||
          op == 'AHX' ||
          op == 'ASD' ||
          op == 'ASC') {
        slideTailChildren.putIfAbsent(absTick, () => <(int, int)>[]).add((lane, rawWidth));
      }
      if (op == 'AIR' ||
          op == 'AUP' ||
          op == 'AUL' ||
          op == 'AUR' ||
          op == 'ADW' ||
          op == 'ADL' ||
          op == 'ADR' ||
          op == 'AAC' ||
          op == 'AACT') {
        airHoldTailSuppressors
            .putIfAbsent(absTick, () => <(int, int)>[])
            .add((lane, rawWidth));
      } else if (op == 'ALD' || op == 'ACR') {
        final density = p.length >= 8 ? (int.tryParse(p[5]) ?? 0) : 0;
        if (density > 0) {
          airHoldTailSuppressors
              .putIfAbsent(absTick, () => <(int, int)>[])
              .add((lane, rawWidth));
        }
      }
    }

    bool hasOverlappingChild(
      Map<int, List<(int lane, int width)>> map,
      int tick,
      int lane,
      int width,
    ) {
      final list = map[tick];
      if (list == null || list.isEmpty) return false;
      final s0 = lane;
      final s1 = lane + width;
      for (final (cl, cw) in list) {
        if (cl < s1 && s0 < cl + cw) return true;
      }
      return false;
    }

    // 4. Parse all notes; collect SLD/SLC and AHD/ASD segments separately for chaining.
    final notes = <ChartNote>[];
    final slideSegments = <_RawSlideSegment>[];
    final airHoldSegments = <_RawAirHoldSegment>[];
    final rawAirImpulses = <({
      int absTick,
      double timeMs,
      NoteType type,
      AirDirection dir,
      int lane,
      int width,
      String? parentType,
    })>[];
    int nextId = 1;

    for (final p in rawNoteLines) {
      final op = p[0].toUpperCase();
      if (p.length < 5) continue;
      final m = int.tryParse(p[1]) ?? 0;
      final t = int.tryParse(p[2]) ?? 0;
      final rawLane = int.tryParse(p[3]) ?? 0;
      final rawWidth = (int.tryParse(p[4]) ?? 4).clamp(1, 16);
      final lane = mapLane(rawLane, rawWidth);
      final absTick = toAbsTick(m, t);
      final timeMs = tickToMs(absTick);

      switch (op) {
        case 'TAP':
          notes.add(ChartNote(
            id: nextId++,
            type: NoteType.tap,
            lane: lane,
            width: rawWidth,
            timeMs: timeMs,
          ));
          break;

        case 'CHR':
        case 'XTP':
        case 'XTR':
          notes.add(ChartNote(
            id: nextId++,
            type: NoteType.exTap,
            lane: lane,
            width: rawWidth,
            timeMs: timeMs,
            isEx: true,
          ));
          break;

        case 'FLK':
          notes.add(ChartNote(
            id: nextId++,
            type: NoteType.flick,
            lane: lane,
            width: rawWidth,
            timeMs: timeMs,
            isFlick: true,
          ));
          break;

        case 'HLD':
        case 'HXD':
          final lenTicks = p.length >= 6 ? (int.tryParse(p[5]) ?? 0) : 0;
          final endTick = absTick + (lenTicks > 0 ? lenTicks : 0);
          notes.add(ChartNote(
            id: nextId++,
            type: NoteType.hold,
            lane: lane,
            width: rawWidth,
            timeMs: timeMs,
            endTimeMs: tickToMs(endTick),
            isEx: op == 'HXD',
            // Hold has strictly interior ticks (`includeEnd: false`).
            tickTimesMs: buildProgjudgeTicks(absTick, endTick, includeEnd: false),
          ));
          break;

        case 'SLD':
        case 'SLC':
        case 'SXD':
        case 'SXC':
          if (p.length >= 7) {
            final lenTicks = int.tryParse(p[5]) ?? 0;
            final rawEndLane = int.tryParse(p[6]) ?? rawLane;
            final rawEndWidth = (p.length >= 8 ? (int.tryParse(p[7]) ?? rawWidth) : rawWidth)
                .clamp(1, 16);
            final endLane = mapLane(rawEndLane, rawEndWidth);
            final parentType = p.length >= 9 && p[8].isNotEmpty ? p[8].toUpperCase() : null;
            slideSegments.add(_RawSlideSegment(
              startAbsTick: absTick,
              endAbsTick: absTick + math.max(0, lenTicks),
              startLane: lane,
              startWidth: rawWidth,
              endLane: endLane,
              endWidth: rawEndWidth,
              isCurve: op == 'SLC' || op == 'SXC',
              hiSpeedGroup: 0,
              isEx: op == 'SXD' || op == 'SXC',
              parentType: parentType,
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
          final (rawType, rawDir) = switch (op) {
            'AIR' || 'AUP' => (NoteType.airUp, AirDirection.up),
            'AUL' => (NoteType.airUpLeft, AirDirection.upLeft),
            'AUR' => (NoteType.airUpRight, AirDirection.upRight),
            'ADW' => (NoteType.airDown, AirDirection.down),
            'ADL' => (NoteType.airDownLeft, AirDirection.downLeft),
            'ADR' => (NoteType.airDownRight, AirDirection.downRight),
            _ => (NoteType.airUp, AirDirection.up),
          };
          final parentType =
              p.length >= 6 && p[5].isNotEmpty ? p[5].toUpperCase() : null;
          rawAirImpulses.add((
            absTick: absTick,
            timeMs: timeMs,
            type: mapAirType(rawType),
            dir: mapAirDir(rawDir),
            lane: lane,
            width: rawWidth,
            parentType: parentType,
          ));
          break;

        case 'AHD':
        case 'AHX':
          // AHD <measure> <tick> <lane> <width> <parentType> <lengthTicks>
          // Also handle AHD <measure> <tick> <lane> <width> <lengthTicks>
          int lenTicks = 0;
          String? parentType;
          if (p.length >= 7) {
            parentType = p[5].isNotEmpty ? p[5].toUpperCase() : null;
            lenTicks = int.tryParse(p[6]) ?? 0;
          } else if (p.length == 6) {
            lenTicks = int.tryParse(p[5]) ?? 0;
          }
          final endTick = absTick + (lenTicks > 0 ? lenTicks : 0);
          airHoldSegments.add(_RawAirHoldSegment(
            startAbsTick: absTick,
            endAbsTick: endTick,
            startLane: lane,
            startWidth: rawWidth,
            endLane: lane,
            endWidth: rawWidth,
            isCurve: false,
            hasPath: false,
            parentType: parentType,
          ));
          break;

        case 'AAC':
        case 'AACT':
          notes.add(ChartNote(
            id: nextId++,
            type: NoteType.airAction,
            lane: lane,
            width: rawWidth,
            timeMs: timeMs,
            airDirection: AirDirection.up,
          ));
          break;

        case 'ASD':
        case 'ASC':
          // Standard .c2s: ASC/ASD <m> <t> <lane> <width> <parent> <start_h> <dur> <end_lane> <end_width> <end_h> [color]
          int lenTicks = 0;
          int endLane = lane;
          int endWidth = rawWidth;
          String? parentType;
          if (p.length >= 10) {
            parentType = p[5].isNotEmpty ? p[5].toUpperCase() : null;
            lenTicks = int.tryParse(p[7]) ?? 0;
            final rawEndLane = int.tryParse(p[8]) ?? rawLane;
            endWidth = (int.tryParse(p[9]) ?? rawWidth).clamp(1, 16);
            endLane = mapLane(rawEndLane, endWidth);
          } else if (p.length >= 8) {
            parentType = p[5].isNotEmpty ? p[5].toUpperCase() : null;
            lenTicks = int.tryParse(p[7]) ?? int.tryParse(p[6]) ?? 48;
          }
          final endTick = absTick + (lenTicks > 1 ? lenTicks : 1);
          airHoldSegments.add(_RawAirHoldSegment(
            startAbsTick: absTick,
            endAbsTick: endTick,
            startLane: lane,
            startWidth: rawWidth,
            endLane: endLane,
            endWidth: endWidth,
            isCurve: op == 'ASC',
            hasPath: true,
            parentType: parentType,
          ));
          break;

        case 'ALD':
        case 'ACR':
          // Standard .c2s: ALD <m> <t> <lane> <width> <density> <start_h> <dur> <end_lane> <end_width> <end_h>
          final int density;
          final int lenTicks;
          int endLane = lane;
          int endWidth = rawWidth;
          if (p.length >= 8) {
            density = int.tryParse(p[5]) ?? 0;
            lenTicks = int.tryParse(p[7]) ?? 48;
            if (p.length >= 10) {
              final rawEndLane = int.tryParse(p[8]) ?? rawLane;
              endWidth = (int.tryParse(p[9]) ?? rawWidth).clamp(1, 16);
              endLane = mapLane(rawEndLane, endWidth);
            }
          } else {
            density = 0;
            lenTicks = p.length >= 6 ? (int.tryParse(p[5]) ?? 48) : 48;
          }
          final endTick = absTick + (lenTicks > 1 ? lenTicks : 1);
          final endMs = tickToMs(endTick);
          final crushTicks = buildAirCrushTicks(absTick, endTick, density);
          notes.add(ChartNote(
            id: nextId++,
            type: NoteType.airAction,
            lane: lane,
            width: rawWidth,
            timeMs: timeMs,
            endTimeMs: endMs,
            isAirCrush: true,
            airDirection: AirDirection.up,
            slidePoints: [
              SlideControlPoint(
                timeMs: timeMs,
                lane: lane.toDouble(),
                width: rawWidth.toDouble(),
                isCurve: false,
              ),
              SlideControlPoint(
                timeMs: endMs,
                lane: endLane.toDouble(),
                width: endWidth.toDouble(),
                isCurve: false,
              ),
            ],
            tickTimesMs: crushTicks,
          ));
          break;

        case 'MNE':
        case 'DMG':
          notes.add(ChartNote(
            id: nextId++,
            type: NoteType.damage,
            lane: lane,
            width: rawWidth,
            timeMs: timeMs,
          ));
          break;
      }
    }

    // 5. Chain contiguous SLD/SLC segments into multi-point Slide notes.
    slideSegments.sort((a, b) {
      final c = a.startAbsTick.compareTo(b.startAbsTick);
      return c != 0 ? c : a.startLane.compareTo(b.startLane);
    });
    final used = List<bool>.filled(slideSegments.length, false);
    for (int i = 0; i < slideSegments.length; i++) {
      if (used[i]) continue;
      used[i] = true;
      final chain = <_RawSlideSegment>[slideSegments[i]];
      var tail = slideSegments[i];

      bool extended = true;
      while (extended) {
        extended = false;
        for (int j = i + 1; j < slideSegments.length; j++) {
          if (used[j]) continue;
          final cand = slideSegments[j];
          final canContinue = cand.parentType == null ||
              cand.parentType == 'SLD' ||
              cand.parentType == 'SLC' ||
              cand.parentType == 'SXD' ||
              cand.parentType == 'SXC';
          if (canContinue &&
              cand.startAbsTick == tail.endAbsTick &&
              cand.startLane == tail.endLane &&
              cand.startWidth == tail.endWidth) {
            used[j] = true;
            chain.add(cand);
            tail = cand;
            extended = true;
            break;
          }
          if (cand.startAbsTick > tail.endAbsTick) break;
        }
      }

      final first = chain.first;
      final last = chain.last;
      final hasCurve = chain.any((s) => s.isCurve);
      final isExSlide = chain.first.isEx;
      final controlPoints = <SlideControlPoint>[
        SlideControlPoint(
          timeMs: tickToMs(first.startAbsTick),
          lane: first.startLane.toDouble(),
          width: first.startWidth.toDouble(),
          isCurve: false,
          isVisible: true,
        ),
      ];
      for (final seg in chain) {
        controlPoints.add(SlideControlPoint(
          timeMs: tickToMs(seg.endAbsTick),
          lane: seg.endLane.toDouble(),
          width: seg.endWidth.toDouble(),
          isCurve: seg.isCurve,
          isVisible: true,
        ));
      }

      final hasTailChild = hasOverlappingChild(
        slideTailChildren,
        last.endAbsTick,
        last.endLane,
        last.endWidth,
      );

      notes.add(ChartNote(
        id: nextId++,
        type: hasCurve ? NoteType.slideCurve : NoteType.slide,
        lane: first.startLane,
        width: first.startWidth,
        timeMs: tickToMs(first.startAbsTick),
        endTimeMs: tickToMs(last.endAbsTick),
        isEx: isExSlide,
        slidePoints: controlPoints,
        tickTimesMs: buildProgjudgeTicks(
          first.startAbsTick,
          last.endAbsTick,
          includeEnd: !hasTailChild,
        ),
      ));
    }

    // 5b. Chain contiguous AHD/AHX/ASD/ASC segments (`P1-8`: no judge at `start_tick`,
    //     interior `[AIRHOLD]` ticks strictly in `(start, end)`, and purple `AAC`
    //     joint/tail checks at each unsuppressed segment `endTick`).
    airHoldSegments.sort((a, b) {
      final c = a.startAbsTick.compareTo(b.startAbsTick);
      return c != 0 ? c : a.startLane.compareTo(b.startLane);
    });
    final usedAirHold = List<bool>.filled(airHoldSegments.length, false);
    for (int i = 0; i < airHoldSegments.length; i++) {
      if (usedAirHold[i]) continue;
      usedAirHold[i] = true;
      final chain = <_RawAirHoldSegment>[airHoldSegments[i]];
      var tail = airHoldSegments[i];

      bool extended = true;
      while (extended) {
        extended = false;
        for (int j = i + 1; j < airHoldSegments.length; j++) {
          if (usedAirHold[j]) continue;
          final cand = airHoldSegments[j];
          final canContinue = cand.parentType == 'AHD' ||
              cand.parentType == 'AHX' ||
              cand.parentType == 'ASD' ||
              cand.parentType == 'ASC';
          if (canContinue &&
              cand.startAbsTick == tail.endAbsTick &&
              cand.startLane == tail.endLane &&
              cand.startWidth == tail.endWidth) {
            usedAirHold[j] = true;
            chain.add(cand);
            tail = cand;
            extended = true;
            break;
          }
          if (cand.startAbsTick > tail.endAbsTick) break;
        }
      }

      final first = chain.first;
      final last = chain.last;
      final hasPath = chain.any((s) => s.hasPath) || chain.length > 1;
      final slidePts = <SlideControlPoint>[];
      if (hasPath) {
        slidePts.add(SlideControlPoint(
          timeMs: tickToMs(first.startAbsTick),
          lane: first.startLane.toDouble(),
          width: first.startWidth.toDouble(),
          isCurve: false,
        ));
        for (final seg in chain) {
          slidePts.add(SlideControlPoint(
            timeMs: tickToMs(seg.endAbsTick),
            lane: seg.endLane.toDouble(),
            width: seg.endWidth.toDouble(),
            isCurve: seg.isCurve,
          ));
        }
      }

      final airHoldId = nextId++;
      notes.add(ChartNote(
        id: airHoldId,
        type: NoteType.airHold,
        lane: first.startLane,
        width: first.startWidth,
        timeMs: tickToMs(first.startAbsTick),
        endTimeMs: tickToMs(last.endAbsTick),
        omitHeadJudge: true,
        airDirection: AirDirection.up,
        slidePoints: slidePts,
        tickTimesMs: buildProgjudgeTicks(
          first.startAbsTick,
          last.endAbsTick,
          includeEnd: false,
        ),
      ));

      // Place tail / intermediate-joint `AirAction` (`AAC`) at each segment's
      // `endAbsTick` unless suppressed by an overlapping `AIR*`, explicit `AAC`,
      // or playable `ALD`.
      for (final seg in chain) {
        if (seg.endAbsTick <= seg.startAbsTick) continue;
        final suppressed = hasOverlappingChild(
          airHoldTailSuppressors,
          seg.endAbsTick,
          seg.endLane,
          seg.endWidth,
        );
        if (!suppressed) {
          notes.add(ChartNote(
            id: nextId++,
            type: NoteType.airAction,
            lane: seg.endLane,
            width: seg.endWidth,
            timeMs: tickToMs(seg.endAbsTick),
            airDirection: AirDirection.up,
            parentNoteId: airHoldId,
          ));
        }
      }
    }

    // 5c. Materialize AIR/AUL/AUR/ADW/ADL/ADR notes and link `parentNoteId` so
    //     `DartJudgeSession` distinguishes `[AIR.TAPUP]` vs `[AIR.FLICKUP]`.
    int? findGroundParentId(
      double timeMs,
      int lane,
      int width,
      String? parentType,
    ) {
      final preferEnd = parentType == 'HLD' ||
          parentType == 'HXD' ||
          parentType == 'SLD' ||
          parentType == 'SLC' ||
          parentType == 'SXD' ||
          parentType == 'SXC';
      for (final n in notes) {
        if (n.isAirNote || n.type == NoteType.damage) continue;
        final matchTime = preferEnd
            ? (n.effectiveEndMs - timeMs).abs() <= 0.5
            : (n.timeMs - timeMs).abs() <= 0.5;
        if (!matchTime) continue;
        final nLane = preferEnd && n.slidePoints.isNotEmpty
            ? n.slidePoints.last.lane.round()
            : n.lane;
        final nWidth = preferEnd && n.slidePoints.isNotEmpty
            ? n.slidePoints.last.width.round()
            : n.width;
        if (nLane == lane && nWidth == width) return n.id;
      }
      return null;
    }

    for (final air in rawAirImpulses) {
      notes.add(ChartNote(
        id: nextId++,
        type: air.type,
        lane: air.lane,
        width: air.width,
        timeMs: air.timeMs,
        airDirection: air.dir,
        parentNoteId: findGroundParentId(
          air.timeMs,
          air.lane,
          air.width,
          air.parentType,
        ),
      ));
    }

    // Sort notes by start time, then ground before air, then id.
    notes.sort((a, b) {
      final c = a.timeMs.compareTo(b.timeMs);
      if (c != 0) return c;
      final airCmp = (a.isAirNote ? 1 : 0).compareTo(b.isAirNote ? 1 : 0);
      if (airCmp != 0) return airCmp;
      return a.id.compareTo(b.id);
    });

    // Calculate duration & totalComboWeight (exact `.c2s` `T_JUDGE_ALL`:
    // includes `MNE` = +1 unit, decorative `ALD (density==0)` = 0 units,
    // `AirHold` = interior ticks + unsuppressed `AAC` tails).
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
    );
  }
}
