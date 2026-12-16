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

/// Clean-room pure Dart `.c2s` plaintext chart parser & timeline compiler.
///
/// Supports BPM_DEF, BPM, MET, MET_DEF, RESOLUTION, CLK_DEF, SFL, TIL, DCM,
/// TAP, CHR (ExTAP), FLK (FLICK), HLD (HOLD), SLD/SLC (SLIDE straight & curve),
/// AIR/AUL/AUR/ADW/ADL/ADR, AHD (AIR-HOLD), AAC (AIR-ACTION), ASD/ASC/ALD,
/// and MNE/DMG (DAMAGE mines), plus horizontal mirroring and exact piecewise
/// tick-to-millisecond integration.
class C2sParser {
  static const int defaultResolution = 384;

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
        case 'CLK_DEF':
          if (parts.length >= 2) {
            final v = int.tryParse(parts[1]);
            if (v != null && v > 0) resolution = v;
          }
          break;
        case 'BPM_DEF':
          if (parts.length >= 2) {
            final v = double.tryParse(parts[1]);
            if (v != null && v > 0) baseBpm = v;
          }
          break;
        case 'MET_DEF':
          if (parts.length >= 3) {
            final num = int.tryParse(parts[1]) ?? 4;
            final den = int.tryParse(parts[2]) ?? 4;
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
          if (parts.length >= 5) {
            final m = int.tryParse(parts[1]) ?? 0;
            final t = int.tryParse(parts[2]) ?? 0;
            final num = int.tryParse(parts[3]) ?? 4;
            final den = int.tryParse(parts[4]) ?? 4;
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

    // 1. Build measure -> absolute tick table using MET time signatures.
    metEvents.sort((a, b) {
      final c = a.measure.compareTo(b.measure);
      return c != 0 ? c : a.tick.compareTo(b.tick);
    });

    // Deduplicate MET events at the same measure, keeping the last one.
    final metByMeasure = <int, _MetEvent>{};
    for (final e in metEvents) {
      metByMeasure[e.measure] = e;
    }
    metByMeasure.putIfAbsent(
      0,
      () => const _MetEvent(measure: 0, tick: 0, numerator: 4, denominator: 4),
    );
    final sortedMetMeasures = metByMeasure.keys.toList()..sort();

    int measureStartTick(int targetMeasure) {
      if (targetMeasure <= 0) return 0;
      int accTicks = 0;
      int curMeasure = 0;
      int curNum = metByMeasure[0]!.numerator;
      int curDen = metByMeasure[0]!.denominator;

      for (final m in sortedMetMeasures) {
        if (m <= 0) continue;
        if (m >= targetMeasure) break;
        final deltaMeasures = m - curMeasure;
        final ticksPerMeasure = (resolution * curNum / curDen).round();
        accTicks += deltaMeasures * ticksPerMeasure;
        curMeasure = m;
        curNum = metByMeasure[m]!.numerator;
        curDen = metByMeasure[m]!.denominator;
      }
      final remMeasures = targetMeasure - curMeasure;
      final ticksPerMeasure = (resolution * curNum / curDen).round();
      return accTicks + remMeasures * ticksPerMeasure;
    }

    int toAbsTick(int measure, int tick) => measureStartTick(measure) + tick;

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

    // Generate regular hold/slide/air-hold judgement ticks along [startTick, endTick].
    // Standard Chunithm interval is half-beat (resolution / 8 = 48 ticks at 384 res).
    final int tickInterval = math.max(1, resolution ~/ 8);
    List<double> buildHoldTicks(int startTick, int endTick) {
      final result = <double>[];
      if (endTick <= startTick) return result;
      int t = startTick + tickInterval;
      while (t < endTick) {
        result.add(tickToMs(t));
        t += tickInterval;
      }
      result.add(tickToMs(endTick));
      return result;
    }

    // 4. Parse all notes; collect SLD/SLC segments separately for chaining.
    final notes = <ChartNote>[];
    final slideSegments = <_RawSlideSegment>[];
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
            tickTimesMs: buildHoldTicks(absTick, endTick),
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
          notes.add(ChartNote(
            id: nextId++,
            type: mapAirType(rawType),
            lane: lane,
            width: rawWidth,
            timeMs: timeMs,
            airDirection: mapAirDir(rawDir),
          ));
          break;

        case 'AHD':
        case 'AHX':
          // AHD <measure> <tick> <lane> <width> <parentType> <lengthTicks>
          // Also handle AHD <measure> <tick> <lane> <width> <lengthTicks>
          int lenTicks = 0;
          if (p.length >= 7) {
            lenTicks = int.tryParse(p[6]) ?? 0;
          } else if (p.length == 6) {
            lenTicks = int.tryParse(p[5]) ?? 0;
          }
          final endTick = absTick + (lenTicks > 0 ? lenTicks : 0);
          notes.add(ChartNote(
            id: nextId++,
            type: NoteType.airHold,
            lane: lane,
            width: rawWidth,
            timeMs: timeMs,
            endTimeMs: tickToMs(endTick),
            airDirection: AirDirection.up,
            tickTimesMs: buildHoldTicks(absTick, endTick),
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
          if (p.length >= 10) {
            lenTicks = int.tryParse(p[7]) ?? 0;
            final rawEndLane = int.tryParse(p[8]) ?? rawLane;
            endWidth = (int.tryParse(p[9]) ?? rawWidth).clamp(1, 16);
            endLane = mapLane(rawEndLane, endWidth);
          } else if (p.length >= 8) {
            lenTicks = int.tryParse(p[7]) ?? int.tryParse(p[6]) ?? 48;
          }
          final endTick = absTick + (lenTicks > 1 ? lenTicks : 1);
          final endMs = tickToMs(endTick);
          notes.add(ChartNote(
            id: nextId++,
            type: NoteType.airHold,
            lane: lane,
            width: rawWidth,
            timeMs: timeMs,
            endTimeMs: endMs,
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
                isCurve: op == 'ASC',
              ),
            ],
            tickTimesMs: buildHoldTicks(absTick, endTick),
          ));
          break;

        case 'ALD':
        case 'ACR':
          // Standard .c2s: ALD <m> <t> <lane> <width> <density> <start_h> <dur> <end_lane> <end_width> <end_h>
          final int lenTicks;
          if (p.length >= 8) {
            lenTicks = int.tryParse(p[7]) ?? 48;
          } else {
            lenTicks = p.length >= 6 ? (int.tryParse(p[5]) ?? 48) : 48;
          }
          final endTick = absTick + (lenTicks > 1 ? lenTicks : 1);
          notes.add(ChartNote(
            id: nextId++,
            type: NoteType.airAction,
            lane: lane,
            width: rawWidth,
            timeMs: timeMs,
            endTimeMs: tickToMs(endTick),
            airDirection: AirDirection.up,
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

      notes.add(ChartNote(
        id: nextId++,
        type: hasCurve ? NoteType.slideCurve : NoteType.slide,
        lane: first.startLane,
        width: first.startWidth,
        timeMs: tickToMs(first.startAbsTick),
        endTimeMs: tickToMs(last.endAbsTick),
        isEx: isExSlide,
        slidePoints: controlPoints,
        tickTimesMs: buildHoldTicks(first.startAbsTick, last.endAbsTick),
      ));
    }

    // Sort notes by start time, then id.
    notes.sort((a, b) {
      final c = a.timeMs.compareTo(b.timeMs);
      return c != 0 ? c : a.id.compareTo(b.id);
    });

    // Calculate duration & totalComboWeight (sum of judgement units, excluding DAMAGE mines).
    double maxTimeMs = 0.0;
    int totalWeight = 0;
    for (final n in notes) {
      if (n.effectiveEndMs > maxTimeMs) {
        maxTimeMs = n.effectiveEndMs;
      }
      if (n.type == NoteType.damage) {
        continue;
      }
      if (n.type == NoteType.hold ||
          n.type == NoteType.slide ||
          n.type == NoteType.slideCurve ||
          n.type == NoteType.airHold) {
        totalWeight += 1 + n.tickTimesMs.length;
      } else {
        totalWeight += 1;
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
