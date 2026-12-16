import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/input/ground_slider_engine.dart';

/// Fake NativeFfiLoader to test per-symbol hot-switching (M1 -> M2 -> M3)
/// and runtime hot-reload without requiring a precompiled DLL.
class _FakeProgressiveNativeLoader extends NativeFfiLoader {
  _FakeProgressiveNativeLoader({this.stage = 0}) : super(autoLoad: false);

  /// 0 = no library, 1 = M1 (VFS + Catalog), 2 = M2 (+ Chart + Segatools), 3 = M1 with failing catalog
  int stage;
  int vfsMountCalls = 0;
  int vfsUnmountCalls = 0;
  int catalogCalls = 0;
  int chartCalls = 0;
  int segatoolsCalls = 0;

  @override
  bool get isLibraryLoaded => stage > 0;

  @override
  List<String> get loadedSymbols {
    if (stage == 0) return const [];
    if (stage == 1 || stage == 3) {
      return const [
        'chuni_last_error',
        'chuni_string_free',
        'chuni_vfs_mount',
        'chuni_vfs_unmount',
        'chuni_vfs_version_info',
        'chuni_catalog_query',
      ];
    }
    return const [
      'chuni_last_error',
      'chuni_string_free',
      'chuni_vfs_mount',
      'chuni_vfs_unmount',
      'chuni_vfs_version_info',
      'chuni_catalog_query',
      'chuni_chart_load',
      'chuni_net_load_segatools',
    ];
  }

  @override
  bool get hasVfsMount => stage >= 1;

  @override
  bool get hasVfsVersionInfo => stage >= 1;

  @override
  bool get hasCatalogQuery => stage >= 1;

  @override
  bool get hasChartLoad => stage == 2;

  @override
  bool get hasNetLoadSegatools => stage == 2;

  @override
  bool get hasAnyOperationalSymbol => stage >= 1;

  @override
  bool reloadLibrary({String? overridePath}) {
    if (overridePath == 'upgrade:m1') stage = 1;
    if (overridePath == 'upgrade:m2') stage = 2;
    if (overridePath == 'upgrade:m1_err') stage = 3;
    if (overridePath == 'downgrade:none') stage = 0;
    return stage > 0;
  }

  @override
  int vfsMount(Map<String, dynamic> config) {
    vfsMountCalls++;
    return stage >= 1 ? 42 : -1;
  }

  @override
  void vfsUnmount(int handle) {
    if (handle > 0) vfsUnmountCalls++;
  }

  @override
  String? vfsVersionInfoJson(int handle) {
    if (stage < 1) return null;
    return jsonEncode({
      'gameName': 'CHUNITHM NATIVE',
      'verMajor': 2,
      'verMinor': 55,
      'verRelease': 3,
      'totalSongs': 1,
      'layers': [
        {
          'id': 'A000',
          'path': '/native/A000',
          'kind': 'baseA000',
          'versionString': '2.55.3',
          'songCount': 1,
          'priority': 0,
        }
      ],
    });
  }

  @override
  String? catalogQueryJson(int handle, Map<String, dynamic> filter) {
    catalogCalls++;
    if (stage == 3) {
      // Simulate runtime FFI failure -> Hybrid bridge must fall back to Dart!
      return null;
    }
    return jsonEncode([
      {
        'musicId': 7777,
        'title': 'Native Rust Track',
        'artist': 'Rust Core',
        'genre': 'ORIGINAL',
        'fumens': {
          '3': {
            'diffIdx': 3,
            'enabled': true,
            'c2sRelPath': 'music/music7777/7777_03.c2s',
            'level': 14,
            'levelDecimal': 80,
          }
        },
      }
    ]);
  }

  @override
  String? chartLoadJson(
    int handle,
    int musicId,
    int diffIdx,
    Map<String, dynamic> opts,
  ) {
    chartCalls++;
    if (stage != 2) return null;
    return jsonEncode({
      'musicId': musicId,
      'diffIdx': diffIdx,
      'title': 'Native Chart',
      'artist': 'Rust Core',
      'constant': 14.8,
      'durationMs': 5000.0,
      'totalComboWeight': 1,
      'bpmEvents': [],
      'speedEvents': [],
      'notes': [
        {
          'id': 1,
          'type': 'tap',
          'lane': 4,
          'width': 4,
          'timeMs': 1000.0,
        }
      ],
    });
  }

  @override
  String? netLoadSegatoolsJson(String iniPath) {
    segatoolsCalls++;
    if (stage != 2) return null;
    return jsonEncode({
      'dnsDefault': 'native.chuni.local',
      'aimeDbHost': 'aime.chuni.local',
      'keychipId': 'A624-99999999999',
      'networkSyncMode': 'onlineCustomServer',
    });
  }
}

class _FakeNativeStepLoader extends NativeFfiLoader {
  _FakeNativeStepLoader({this.enableSessionCreate = false}) : super(autoLoad: false);

  final bool enableSessionCreate;
  String? nextStepJson;
  int lastSliderMask32 = 0;
  int lastAirMask6 = 0;
  String? lastChartJson;
  Map<String, dynamic>? lastJudgeConfig;
  int sessionCreateCalls = 0;

  @override
  bool get hasJudgeSession => enableSessionCreate;

  @override
  int sessionCreate(String chartJson, [Map<String, dynamic>? judgeConfig]) {
    sessionCreateCalls++;
    lastChartJson = chartJson;
    lastJudgeConfig = judgeConfig;
    return enableSessionCreate ? 77 : -1;
  }

  @override
  String? sessionStepJson(
    int sessHandle,
    double nowMs,
    int sliderMask32,
    int airMask6,
    int airMotion,
  ) {
    lastSliderMask32 = sliderMask32;
    lastAirMask6 = airMask6;
    return nextStepJson;
  }

  @override
  void sessionDestroy(int sessHandle) {}
}

Uint8List _buildUncompressedDds({
  required int width,
  required int height,
  required bool bgra,
  required Uint8List rawPixels,
}) {
  final out = Uint8List(128 + rawPixels.length);
  final bd = ByteData.sublistView(out);
  bd.setUint32(0, 0x20534444, Endian.little); // 'DDS '
  bd.setUint32(4, 124, Endian.little); // dwSize
  bd.setUint32(12, height, Endian.little);
  bd.setUint32(16, width, Endian.little);
  bd.setUint32(76, 32, Endian.little); // ddspf.dwSize
  bd.setUint32(80, 0x41, Endian.little); // DDPF_RGB | DDPF_ALPHAPIXELS
  bd.setUint32(88, 32, Endian.little); // dwRGBBitCount
  if (bgra) {
    bd.setUint32(92, 0x00FF0000, Endian.little); // R
    bd.setUint32(96, 0x0000FF00, Endian.little); // G
    bd.setUint32(100, 0x000000FF, Endian.little); // B
    bd.setUint32(104, 0xFF000000, Endian.little); // A
  } else {
    bd.setUint32(92, 0x000000FF, Endian.little); // R
    bd.setUint32(96, 0x0000FF00, Endian.little); // G
    bd.setUint32(100, 0x00FF0000, Endian.little); // B
    bd.setUint32(104, 0xFF000000, Endian.little); // A
  }
  out.setRange(128, 128 + rawPixels.length, rawPixels);
  return out;
}

Uint8List _buildBlockCompressedDds({
  required int width,
  required int height,
  required String fourCC,
  required Uint8List blockBytes,
}) {
  final out = Uint8List(128 + blockBytes.length);
  final bd = ByteData.sublistView(out);
  bd.setUint32(0, 0x20534444, Endian.little); // 'DDS '
  bd.setUint32(4, 124, Endian.little);
  bd.setUint32(12, height, Endian.little);
  bd.setUint32(16, width, Endian.little);
  bd.setUint32(76, 32, Endian.little);
  bd.setUint32(80, 0x04, Endian.little); // DDPF_FOURCC
  for (int i = 0; i < 4; i++) {
    out[84 + i] = fourCC.codeUnitAt(i);
  }
  out.setRange(128, 128 + blockBytes.length, blockBytes);
  return out;
}

Uint8List _buildMinimalRgbaPng(int width, int height, List<int> rgba) {
  final builder = BytesBuilder();
  builder.add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

  void addChunk(String type, List<int> data) {
    final lenBytes = ByteData(4)..setUint32(0, data.length, Endian.big);
    builder.add(lenBytes.buffer.asUint8List());
    builder.add(ascii.encode(type));
    builder.add(data);
    builder.add([0, 0, 0, 0]); // dummy CRC (decoder ignores CRC)
  }

  final ihdr = ByteData(13);
  ihdr.setUint32(0, width, Endian.big);
  ihdr.setUint32(4, height, Endian.big);
  ihdr.setUint8(8, 8); // 8-bit depth
  ihdr.setUint8(9, 6); // RGBA
  addChunk('IHDR', ihdr.buffer.asUint8List());

  final rawScanlines = BytesBuilder();
  for (int y = 0; y < height; y++) {
    rawScanlines.addByte(0); // filter None
    rawScanlines.add(rgba.sublist(y * width * 4, (y + 1) * width * 4));
  }
  addChunk('IDAT', zlib.encode(rawScanlines.takeBytes()));
  addChunk('IEND', const []);
  return builder.takeBytes();
}

String _sampleMusicXml({
  required int id,
  required String title,
  required int masterLevel,
  required int masterDecimal,
  String artist = 'Test Artist',
  String genre = 'ORIGINAL',
  String c2sFile = 'test_03.c2s',
}) =>
    '''<?xml version="1.0" encoding="utf-8"?>
<MusicData>
  <dataName>music${id.toString().padLeft(4, '0')}</dataName>
  <releaseTagName><id>1</id><str>v2 2.50.00</str><data /></releaseTagName>
  <disableFlag>false</disableFlag>
  <name><id>$id</id><str>$title</str><data /></name>
  <sortName>$title</sortName>
  <artistName><id>1</id><str>$artist</str><data /></artistName>
  <genreNames><list><StringID><id>0</id><str>$genre</str><data /></StringID></list></genreNames>
  <jaketFile><path>jacket.dds</path></jaketFile>
  <firstLock>false</firstLock>
  <enableUltima>false</enableUltima>
  <releaseDate>20260101</releaseDate>
  <cueFileName><id>$id</id><str>music$id</str><data /></cueFileName>
  <worldsEndTagName><id>-1</id><str>Invalid</str><data /></worldsEndTagName>
  <starDifType>0</starDifType>
  <fumens>
    <MusicFumenData>
      <type><id>3</id><str>Master</str><data>MASTER</data></type>
      <enable>true</enable>
      <file><path>$c2sFile</path></file>
      <level>$masterLevel</level>
      <levelDecimal>$masterDecimal</levelDecimal>
      <notesDesigner>Tester</notesDesigner>
      <defaultBpm>150</defaultBpm>
    </MusicFumenData>
  </fumens>
</MusicData>''';

void main() {
  group('C2sParser', () {
    const fullC2s = '''
VERSION\t1.08.00\t1.08.00
MUSIC\t1001
CREATOR\tCleanRoom Designer
BPM_DEF\t120.000\t120.000\t120.000\t120.000
MET_DEF\t4\t4
RESOLUTION\t384

BPM\t0\t0\t120.000
BPM\t2\t0\t240.000
MET\t0\t0\t4\t4
MET\t1\t0\t3\t4
MET\t2\t0\t4\t4
SFL\t1\t0\t96\t0.500000
TIL\t0\t2\t0\t1.500000

TAP\t1\t0\t0\t4
CHR\t1\t96\t4\t4\tUP
FLK\t1\t192\t8\t4\tL
HLD\t2\t0\t0\t4\t192
SLC\t2\t0\t12\t4\t96\t8\t4
SLD\t2\t96\t8\t4\t96\t4\t4
AUL\t2\t192\t0\t4\tTAP
ADW\t2\t288\t12\t4\tCHR
AHD\t3\t0\t4\t8\tCHR\t192
AAC\t3\t96\t4\t8
MNE\t3\t192\t2\t4
DMG\t3\t288\t10\t4
''';

    test('parses all note types, BPM/MET timeline integration, SFL/TIL, and slide chaining', () {
      final chart = C2sParser.parse(fullC2s, title: 'All Notes', constant: 14.5);

      expect(chart.musicId, 1001);
      expect(chart.creator, 'CleanRoom Designer');
      expect(chart.resolution, 384);
      expect(chart.baseBpm, 120.0);
      expect(chart.bpmEvents.length, 2);
      expect(chart.speedEvents.length, 2);

      // Measure 0 is fixed 384 ticks at 120 BPM => 2000ms.
      final tap = chart.notes.firstWhere((n) => n.type == NoteType.tap);
      expect(tap.timeMs, closeTo(2000.0, 0.01));
      expect(tap.lane, 0);
      expect(tap.width, 4);

      // Authentic `.c2s` fixed 384-tick/measure grid (P0-6): Measure 2 starts at 768 ticks = 4000ms.
      final hold = chart.notes.firstWhere((n) => n.type == NoteType.hold);
      expect(hold.timeMs, closeTo(4000.0, 0.01));
      // At Measure 2, BPM becomes 240 (1 beat = 96 ticks = 250ms), so 192 ticks = 500ms.
      expect(hold.endTimeMs, closeTo(4500.0, 0.01));
      // PROGJUDGE_BPM=240 at BPM=240 => step = 96 ticks; Hold has NO tail tick => 1 interior tick at +96 ticks!
      expect(hold.tickTimesMs.length, 1);
      expect(hold.tickTimesMs.single, closeTo(4250.0, 0.01));

      // SLC + SLD chained into a single slideCurve with 3 control points!
      final slides = chart.notes.where((n) => n.type == NoteType.slideCurve).toList();
      expect(slides.length, 1);
      expect(slides.first.slidePoints.length, 3);
      expect(slides.first.slidePoints[0].lane, 12.0);
      expect(slides.first.slidePoints[1].lane, 8.0);
      expect(slides.first.slidePoints[1].isCurve, isTrue);
      expect(slides.first.slidePoints[2].lane, 4.0);
      expect(slides.first.slidePoints[2].isCurve, isFalse);

      expect(chart.notes.any((n) => n.type == NoteType.exTap && n.isEx), isTrue);
      expect(chart.notes.any((n) => n.type == NoteType.flick && n.isFlick), isTrue);
      expect(chart.notes.any((n) => n.type == NoteType.airUpLeft), isTrue);
      expect(chart.notes.any((n) => n.type == NoteType.airDown), isTrue);
      expect(chart.notes.any((n) => n.type == NoteType.airHold), isTrue);
      expect(chart.notes.any((n) => n.type == NoteType.airAction), isTrue);
      expect(chart.notes.where((n) => n.type == NoteType.damage).length, 2);
    });

    test('mirror mode flips lanes, slide points, and horizontal air directions', () {
      final normal = C2sParser.parse(fullC2s, mirror: false);
      final mirrored = C2sParser.parse(fullC2s, mirror: true);

      final nTap = normal.notes.firstWhere((n) => n.type == NoteType.tap);
      final mTap = mirrored.notes.firstWhere((n) => n.type == NoteType.tap);
      // lane 0, width 4 => 16 - 0 - 4 = 12
      expect(nTap.lane, 0);
      expect(mTap.lane, 12);

      // AUL -> AUR
      expect(mirrored.notes.any((n) => n.type == NoteType.airUpRight), isTrue);
      expect(mirrored.notes.any((n) => n.type == NoteType.airUpLeft), isFalse);

      // Slide points mirrored: (12,4)->0, (8,4)->4, (4,4)->8
      final mSlide = mirrored.notes.firstWhere((n) => n.type == NoteType.slideCurve);
      expect(mSlide.slidePoints[0].lane, 0.0);
      expect(mSlide.slidePoints[1].lane, 4.0);
      expect(mSlide.slidePoints[2].lane, 8.0);
    });
  });

  group('DartJudgeSession & Rating Math', () {
    test('parses JudgeTiming.ini frame windows accurately', () {
      const ini = '''
[TAP.EASY]
FAST_JCR = -2.0
LATE_JCR = 2.0
FAST_JUS = -4.0
LATE_JUS = 4.0
FAST_ATK = -6.0
LATE_ATK = 6.0
FAST_MIS = -6.0
LATE_MIS = 6.0
[EXT.EASY]
LATE_JCR = 6.0
[MINE]
IN = -2.1
OUT = 1.0
''';
      final cfg = JudgeTimingConfig.fromIni(ini);
      expect(cfg.jcMs, closeTo(33.333, 0.1));
      expect(cfg.jMs, closeTo(66.667, 0.1));
      expect(cfg.aMs, closeTo(100.0, 0.1));
      expect(cfg.exTapMs, closeTo(100.0, 0.1));
      expect(cfg.mineBeforeMs, closeTo(35.0, 0.1));
    });

    test('judges TAP, ExTAP(always JC), HOLD, SLIDE, FLICK, AIR, AIR-HOLD, AIR-ACTION, and DAMAGE(safe vs hit)', () {
      final chart = CompiledChart(
        musicId: 100,
        diffIdx: 3,
        title: 'Judge Test',
        artist: 'Tester',
        constant: 14.5,
        durationMs: 10000,
        totalComboWeight: 10,
        bpmEvents: const [],
        speedEvents: const [],
        notes: [
          // 1. TAP at 1000ms, lane 0..3 -> hit +50ms late => JUSTICE
          const ChartNote(id: 1, type: NoteType.tap, lane: 0, width: 4, timeMs: 1000),
          // 2. ExTAP at 1500ms, lane 4..7 -> hit -80ms early (Attack range) => STILL JC!
          const ChartNote(id: 2, type: NoteType.exTap, lane: 4, width: 4, timeMs: 1500, isEx: true),
          // 3. HOLD at 2000..2500ms, lane 8..11, 2 ticks
          const ChartNote(
            id: 3,
            type: NoteType.hold,
            lane: 8,
            width: 4,
            timeMs: 2000,
            endTimeMs: 2500,
            tickTimesMs: [2250, 2500],
          ),
          // 4. SLIDE at 3000..3500ms from lane 0 -> lane 8, 2 ticks
          const ChartNote(
            id: 4,
            type: NoteType.slide,
            lane: 0,
            width: 4,
            timeMs: 3000,
            endTimeMs: 3500,
            slidePoints: [
              SlideControlPoint(timeMs: 3000, lane: 0, width: 4),
              SlideControlPoint(timeMs: 3500, lane: 8, width: 4),
            ],
            tickTimesMs: [3250, 3500],
          ),
          // 5. FLICK at 4000ms, lane 12..15
          const ChartNote(id: 5, type: NoteType.flick, lane: 12, width: 4, timeMs: 4000, isFlick: true),
          // 6. AIR UP at 4500ms
          const ChartNote(id: 6, type: NoteType.airUp, lane: 4, width: 8, timeMs: 4500, airDirection: AirDirection.up),
          // 7. AIR-HOLD at 5000..5400ms with 1 tick
          const ChartNote(
            id: 7,
            type: NoteType.airHold,
            lane: 4,
            width: 8,
            timeMs: 5000,
            endTimeMs: 5400,
            airDirection: AirDirection.up,
            tickTimesMs: [5400],
          ),
          // 8. AIR-ACTION at 5800ms
          const ChartNote(id: 8, type: NoteType.airAction, lane: 4, width: 8, timeMs: 5800, airDirection: AirDirection.up),
          // 9. DAMAGE mine at 6200ms lane 0..3 -> NOT pressed -> safe!
          const ChartNote(id: 9, type: NoteType.damage, lane: 0, width: 4, timeMs: 6200),
        ],
      );

      final session = DartJudgeSession(chart: chart);

      int laneBit32(int lane) => 1 << (lane * 2);

      // Step 1: TAP at 1050ms (+50ms => JUSTICE, Late)
      var snap = session.step(nowMs: 1050, sliderMask32: laneBit32(1), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.justice);
      expect(snap.lateCount, 1);

      // Release
      session.step(nowMs: 1100, sliderMask32: 0, airMask6: 0, airMotion: 0);

      // Step 2: ExTAP at 1420ms (-80ms early => STILL JUSTICE CRITICAL, NO FAST/LATE!)
      snap = session.step(nowMs: 1420, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
      expect(snap.recentEvents.single.deltaMs, 0.0);
      expect(snap.recentEvents.single.isFast, isFalse);
      expect(snap.recentEvents.single.isLate, isFalse);
      expect(snap.fastCount, 0);

      // Step 3: HOLD 2000..2500ms held continuously on lane 9
      session.step(nowMs: 2000, sliderMask32: laneBit32(9), airMask6: 0, airMotion: 0);
      session.step(nowMs: 2250, sliderMask32: laneBit32(9), airMask6: 0, airMotion: 0);
      snap = session.step(nowMs: 2510, sliderMask32: laneBit32(9), airMask6: 0, airMotion: 0);
      expect(snap.completedNoteIds.contains(3), isTrue);

      // Step 4: SLIDE 3000 (lane 0) -> 3250 (lane 4) -> 3500 (lane 8)
      session.step(nowMs: 3000, sliderMask32: laneBit32(1), airMask6: 0, airMotion: 0);
      session.step(nowMs: 3250, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      snap = session.step(nowMs: 3510, sliderMask32: laneBit32(9), airMask6: 0, airMotion: 0);
      expect(snap.completedNoteIds.contains(4), isTrue);

      // Step 5: FLICK at 4000ms (lane 12 -> lane 14 sweep)
      session.step(nowMs: 3980, sliderMask32: laneBit32(12), airMask6: 0, airMotion: 0);
      snap = session.step(nowMs: 4000, sliderMask32: laneBit32(14), airMask6: 0, airMotion: 0);
      expect(snap.completedNoteIds.contains(5), isTrue);

      // Step 6: AIR UP at 4500ms
      snap = session.step(nowMs: 4500, sliderMask32: 0, airMask6: 0x07, airMotion: 1);
      expect(snap.completedNoteIds.contains(6), isTrue);

      // Step 7: AIR-HOLD 5000..5400ms
      session.step(nowMs: 5000, sliderMask32: 0, airMask6: 0x0F, airMotion: 0);
      snap = session.step(nowMs: 5410, sliderMask32: 0, airMask6: 0x0F, airMotion: 0);
      expect(snap.completedNoteIds.contains(7), isTrue);

      // Step 8: AIR-ACTION at 5800ms
      snap = session.step(nowMs: 5800, sliderMask32: 0, airMask6: 0x1F, airMotion: 1);
      expect(snap.completedNoteIds.contains(8), isTrue);

      // Step 9: DAMAGE mine at 6200ms -> DO NOT PRESS -> no miss!
      snap = session.step(nowMs: 6300, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.completedNoteIds.contains(9), isTrue);
      expect(snap.miss, 0);
      expect(snap.isAllJustice, isTrue);
      expect(snap.isFullCombo, isTrue);

      final result = session.finish(song: null, chart: chart);
      expect(result.score, greaterThan(1009000));
      expect(result.rank, 'SSS+');
      expect(result.singleRating, closeTo(16.65, 0.01)); // 14.5 + 2.15
    });

    test('DAMAGE mine penalizes when pressed inside mine window', () {
      const chart = CompiledChart(
        musicId: 101,
        diffIdx: 3,
        title: 'Mine Test',
        artist: 'Tester',
        constant: 12.0,
        durationMs: 3000,
        totalComboWeight: 1,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.tap, lane: 0, width: 4, timeMs: 500),
          ChartNote(id: 2, type: NoteType.damage, lane: 0, width: 4, timeMs: 1000),
        ],
      );
      final session = DartJudgeSession(chart: chart);
      session.step(nowMs: 500, sliderMask32: 1 << 0, airMask6: 0, airMotion: 0);
      // Keep holding lane 0 right through the mine at 1000ms!
      final snap = session.step(nowMs: 1000, sliderMask32: 1 << 0, airMask6: 0, airMotion: 0);
      expect(snap.miss, 1);
      expect(snap.combo, 0);
      expect(snap.isFullCombo, isFalse);
    });

    test('AutoPlay achieves exact 1,010,000 All Justice and avoids mines', () {
      final chart = C2sParser.parse('''
BPM_DEF\t120.0
RESOLUTION\t384
BPM\t0\t0\t120.0
TAP\t1\t0\t0\t4
HLD\t1\t96\t4\t4\t192
MNE\t2\t0\t8\t4
CHR\t2\t96\t12\t4\tUP
''', constant: 15.0);
      final session = DartJudgeSession(
        chart: chart,
        config: const JudgeTimingConfig(autoPlay: true),
      );
      for (double t = 0; t <= chart.durationMs; t += 16.0) {
        session.step(nowMs: t, sliderMask32: 0, airMask6: 0, airMotion: 0);
      }
      final res = session.finish(song: null, chart: chart);
      expect(res.score, 1010000);
      expect(res.rank, 'SSS+');
      expect(res.isAllJustice, isTrue);
      expect(res.miss, 0);
      expect(res.singleRating, closeTo(17.15, 0.01));
    });

    test('Hold, Curved Slide & AirHold stay active after head-hit, tolerate 100ms jitter, dim on early release, and complete only at endTimeMs', () {
      const chart = CompiledChart(
        musicId: 201,
        diffIdx: 3,
        title: 'Sustain Regression',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 6000,
        totalComboWeight: 12,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          // 1. Yellow Hold 1000..2000ms on lanes 2..5 (3 ticks)
          ChartNote(
            id: 10,
            type: NoteType.hold,
            lane: 2,
            width: 4,
            timeMs: 1000,
            endTimeMs: 2000,
            tickTimesMs: [1250, 1500, 1750],
          ),
          // 2. Short zero-tick Hold 1000..1200ms on lanes 10..13 (must NOT vanish on head-hit!)
          ChartNote(
            id: 11,
            type: NoteType.hold,
            lane: 10,
            width: 4,
            timeMs: 1000,
            endTimeMs: 1200,
            tickTimesMs: [],
          ),
          // 3. Curved Blue Slide 2200..3000ms curving lanes 1 -> 9 -> 4 (width 4)
          ChartNote(
            id: 12,
            type: NoteType.slideCurve,
            lane: 1,
            width: 4,
            timeMs: 2200,
            endTimeMs: 3000,
            slidePoints: [
              SlideControlPoint(timeMs: 2200, lane: 1, width: 4, isCurve: true),
              SlideControlPoint(timeMs: 2600, lane: 9, width: 4, isCurve: true),
              SlideControlPoint(timeMs: 3000, lane: 4, width: 4, isCurve: true),
            ],
            tickTimesMs: [2400, 2600, 2800, 3000],
          ),
          // 4. AirHold 3200..4000ms with 2 ticks
          ChartNote(
            id: 13,
            type: NoteType.airHold,
            lane: 4,
            width: 8,
            timeMs: 3200,
            endTimeMs: 4000,
            airDirection: AirDirection.up,
            tickTimesMs: [3500, 3800],
          ),
        ],
      );

      final session = DartJudgeSession(chart: chart);
      int laneBit32(int lane) => 1 << (lane * 2);

      // Hit Hold #10 (lane 3) & short Hold #11 (lane 11) simultaneously at t=1000ms
      var snap = session.step(
        nowMs: 1000,
        sliderMask32: laneBit32(3) | laneBit32(11),
        airMask6: 0,
        airMotion: 0,
      );
      expect(snap.activeNoteIds.contains(10), isTrue);
      expect(snap.completedNoteIds.contains(10), isFalse);
      // Zero-tick short Hold #11 MUST stay active until endTimeMs (1200ms)!
      expect(snap.activeNoteIds.contains(11), isTrue);
      expect(snap.completedNoteIds.contains(11), isFalse);

      // Simulate brief 40ms touchscreen jitter dropout right across the 1250ms tick
      // (effTick = 1241.67ms; 1241.67 - 1210 = 31.67ms <= 50ms [KEEP] KEEP_JCR -> JC & active!).
      session.step(nowMs: 1210, sliderMask32: laneBit32(3) | laneBit32(11), airMask6: 0, airMotion: 0);
      snap = session.step(nowMs: 1250, sliderMask32: 0, airMask6: 0, airMotion: 0);
      // Short Hold #11 completes cleanly at >= 1200ms
      expect(snap.completedNoteIds.contains(11), isTrue);
      // Hold #10 is within 50ms KEEP_JCR grace -> STILL JC & active!
      expect(snap.activeNoteIds.contains(10), isTrue);
      expect(snap.completedNoteIds.contains(10), isFalse);
      expect(
        snap.recentEvents.where((e) => e.noteId == 10).single.kind,
        JudgeKind.justiceCritical,
      );

      // Now intentionally release Hold #10 permanently beyond 150ms [KEEP] grace:
      // It MUST leave activeNoteIds (so renderer dims it) while staying OUT of completedNoteIds!
      snap = session.step(nowMs: 1400, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.activeNoteIds.contains(10), isFalse);
      expect(snap.completedNoteIds.contains(10), isFalse);
      // Tick at 1500ms (effTick = 1491.67ms) times out past +150ms (1641.67ms) -> MISS while released
      snap = session.step(nowMs: 1650, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.where((e) => e.noteId == 10).single.kind, JudgeKind.miss);
      expect(snap.completedNoteIds.contains(10), isFalse);
      // Re-catch Hold #10 at 1700ms on exact lane 5 (`Hold` is `tol = 0`, lanes 2..5;
      // neighbor lane 6 outside exact span MUST NOT re-catch!).
      snap = session.step(nowMs: 1680, sliderMask32: laneBit32(6), airMask6: 0, airMotion: 0);
      expect(snap.activeNoteIds.contains(10), isFalse);
      snap = session.step(nowMs: 1700, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.activeNoteIds.contains(10), isTrue);
      snap = session.step(nowMs: 1750, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.where((e) => e.noteId == 10).single.kind, JudgeKind.justiceCritical);
      // Complete Hold #10 at 2000ms
      snap = session.step(nowMs: 2000, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.completedNoteIds.contains(10), isTrue);
      expect(snap.activeNoteIds.contains(10), isFalse);

      // Curved Blue Slide #12 (2200..3000ms, width 4 => `[SLIDE.04] WIDTH = 4.0` exact):
      session.step(nowMs: 2150, sliderMask32: 0, airMask6: 0, airMotion: 0);
      snap = session.step(nowMs: 2200, sliderMask32: laneBit32(2), airMask6: 0, airMotion: 0);
      expect(snap.activeNoteIds.contains(12), isTrue);
      expect(snap.completedNoteIds.contains(12), isFalse);

      // At 2600ms, Slide #12 is at lane 9..12; touching exact lane 9 must award JC
      // AND emit interpolated lane (~9, NOT stuck at start lane 1)!
      snap = session.step(nowMs: 2600, sliderMask32: laneBit32(9), airMask6: 0, airMotion: 0);
      expect(snap.activeNoteIds.contains(12), isTrue);
      expect(snap.completedNoteIds.contains(12), isFalse);
      final slideEvents = snap.recentEvents.where((e) => e.noteId == 12).toList();
      expect(slideEvents, isNotEmpty);
      expect(slideEvents.last.kind, JudgeKind.justiceCritical);
      expect(slideEvents.last.lane, greaterThanOrEqualTo(8));

      // Follow to tail at 3000ms (lane 4..7)
      session.step(nowMs: 2800, sliderMask32: laneBit32(7), airMask6: 0, airMotion: 0);
      snap = session.step(nowMs: 3000, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.completedNoteIds.contains(12), isTrue);
      expect(snap.activeNoteIds.contains(12), isFalse);

      // AirHold #13 (3200..4000ms): stays active while held, dims on early release, completes at 4000ms
      snap = session.step(nowMs: 3200, sliderMask32: 0, airMask6: 0x0F, airMotion: 1);
      expect(snap.activeNoteIds.contains(13), isTrue);
      expect(snap.completedNoteIds.contains(13), isFalse);
      // Held at 3500ms -> JC
      snap = session.step(nowMs: 3500, sliderMask32: 0, airMask6: 0x0F, airMotion: 0);
      expect(snap.recentEvents.where((e) => e.noteId == 13).single.kind, JudgeKind.justiceCritical);
      expect(snap.completedNoteIds.contains(13), isFalse);
      // Release hand early at 3550ms -> beyond 225ms Air grace at 3790ms -> dims (not active, not completed!)
      snap = session.step(nowMs: 3790, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.activeNoteIds.contains(13), isFalse);
      expect(snap.completedNoteIds.contains(13), isFalse);
      // Completes cleanly at 4000ms (after tick 3800ms resolves past 3800 - 8.33 + 600ms if missed,
      // or re-held at 3800ms -> JC before completion at 4000ms)
      snap = session.step(nowMs: 4000, sliderMask32: 0, airMask6: 0x0F, airMotion: 0);
      expect(snap.completedNoteIds.contains(13), isTrue);
    });

    test('Flick 2-point judgement: tap-only resolves to LATE ATTACK, tap + lateral slide awards JC (no FAST), and GroundSliderEngine swipe triggers Point 2', () {
      const chart = CompiledChart(
        musicId: 202,
        diffIdx: 3,
        title: 'Flick 2-Point Test',
        artist: 'Tester',
        constant: 13.0,
        durationMs: 5000,
        totalComboWeight: 3,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.flick, lane: 2, width: 4, timeMs: 1000, isFlick: true),
          ChartNote(id: 2, type: NoteType.flick, lane: 8, width: 4, timeMs: 2000, isFlick: true),
          ChartNote(id: 3, type: NoteType.flick, lane: 10, width: 4, timeMs: 3000, isFlick: true),
        ],
      );

      final session = DartJudgeSession(chart: chart);
      int laneBit32(int lane) => 1 << (lane * 2);

      // Flick #1: Tap-only (single lane 3 touched at 1000ms, lifted at 1030ms, NO lateral slide)
      var snap = session.step(nowMs: 1000, sliderMask32: laneBit32(3), airMask6: 0, airMotion: 0);
      // Point 1 alone must NOT immediately complete the Flick!
      expect(snap.completedNoteIds.contains(1), isFalse);
      expect(snap.recentEvents, isEmpty);
      snap = session.step(nowMs: 1030, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.completedNoteIds.contains(1), isFalse);
      // When window closes (> 1166.67ms, 10F@60), tap-only resolves to LATE ATTACK (never JUSTICE, never FAST!)
      snap = session.step(nowMs: 1175, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.completedNoteIds.contains(1), isTrue);
      expect(snap.recentEvents.single.kind, JudgeKind.attack);
      expect(snap.recentEvents.single.deltaMs, greaterThan(16.67));
      expect(snap.recentEvents.single.isLate, isTrue);
      expect(snap.recentEvents.single.isFast, isFalse);
      expect(snap.fastCount, 0);
      expect(snap.lateCount, 1);

      // Flick #2: Real GroundSliderEngine multi-frame early tap + lateral slide -> JUSTICE CRITICAL (no FAST!)
      double now = 1980.0;
      final slider = GroundSliderEngine(clockMsProvider: () => now);
      slider.handlePointerDown(pointerId: 1, normX: 9.5 / 16.0, normY: 0.5, timestampMs: now);
      snap = session.step(
        nowMs: now,
        sliderMask32: slider.currentSliderMask32(nowMs: now),
        airMask6: 0,
        airMotion: 0,
      );
      expect(snap.completedNoteIds.contains(2), isFalse); // Point 1 latched

      now = 2005.0;
      slider.handlePointerMove(pointerId: 1, normX: 10.7 / 16.0, normY: 0.5, timestampMs: now);
      snap = session.step(
        nowMs: now,
        sliderMask32: slider.currentSliderMask32(nowMs: now),
        airMask6: 0,
        airMotion: 0,
      );
      expect(snap.completedNoteIds.contains(2), isTrue);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
      expect(snap.recentEvents.single.deltaMs, greaterThanOrEqualTo(0.0));
      expect(snap.fastCount, 0);

      // Flick #3: Never touched -> MISS (past +166.67ms)
      snap = session.step(nowMs: 3175, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.completedNoteIds.contains(3), isTrue);
      expect(snap.recentEvents.single.kind, JudgeKind.miss);
      expect(snap.combo, 0);
      expect(snap.isFullCombo, isFalse);
    });

    test('Authentic CHUNITHM Flick mechanics (NO FAST ever, early slide -> JC delta 0, late -> LATE J/A, tap-only -> LATE ATTACK, untouched -> MISS) on Dart & ChartAwareNativeJudgeSession', () async {
      int laneBit32(int lane) => 1 << (lane * 2);

      CompiledChart singleFlickChart(int id) => CompiledChart(
            musicId: 880 + id,
            diffIdx: 3,
            title: 'Authentic Flick #$id',
            artist: 'Tester',
            constant: 14.0,
            durationMs: 3000,
            totalComboWeight: 1,
            bpmEvents: const [],
            speedEvents: const [],
            notes: [
              ChartNote(
                id: id,
                type: NoteType.flick,
                lane: 6,
                width: 4,
                timeMs: 1000.0,
                isFlick: true,
              ),
            ],
          );

      Future<void> runAllSixAuthenticCases(
        String label,
        Future<ChuniJudgeSession> Function(CompiledChart chart) makeSession,
      ) async {
        // Case 1: Early tap (-90ms) + early lateral slide (-75ms) -> JC, deltaMs == 0.0, NO FAST!
        {
          final chart = singleFlickChart(1);
          final s = await makeSession(chart);
          var snap = s.step(nowMs: 910.0, sliderMask32: laneBit32(7), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label case1 early tap must latch, not emit FAST');
          expect(snap.completedNoteIds.contains(1), isFalse);

          snap = s.step(nowMs: 925.0, sliderMask32: laneBit32(8), airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(1), isTrue, reason: '$label case1');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical, reason: '$label case1');
          expect(snap.recentEvents.single.deltaMs, 0.0, reason: '$label case1 delta clamped to 0.0');
          expect(snap.recentEvents.single.isFast, isFalse, reason: '$label case1 no FAST');
          expect(snap.fastCount, 0, reason: '$label case1 fastCount');
          expect(snap.lateCount, 0, reason: '$label case1 lateCount');
          expect(snap.justiceCritical, 1);
          expect(snap.score, 1010000);
          expect(snap.combo, 1);
          expect(snap.isAllJustice, isTrue);
          expect(snap.isFullCombo, isTrue);

          // Step past Rust's native 150ms miss bound to prove suppressed native timeout never corrupts counters!
          snap = s.step(nowMs: 1200.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label case1 no duplicate event');
          expect(snap.miss, 0, reason: '$label case1 no phantom miss');
          expect(snap.score, 1010000);
          expect(snap.combo, 1);
          final res = s.finish(song: null, chart: chart);
          expect(res.score, 1010000);
          expect(res.justiceCritical, 1);
          expect(res.miss, 0);
          expect(res.fastCount, 0);
          expect(res.lateCount, 0);
          s.dispose();
        }

        // Case 2: On-beat tap (0ms) + lateral slide (+40ms <= 83.33ms JHV) -> JC, deltaMs == 0.0, fastCount == 0, lateCount == 0!
        {
          final chart = singleFlickChart(2);
          final s = await makeSession(chart);
          var snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(7), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label case2 point1 latches');
          expect(snap.completedNoteIds.contains(2), isFalse);

          snap = s.step(nowMs: 1040.0, sliderMask32: laneBit32(8), airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(2), isTrue, reason: '$label case2');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical, reason: '$label case2');
          expect(snap.recentEvents.single.deltaMs, 0.0);
          expect(snap.recentEvents.single.isFast, isFalse);
          expect(snap.recentEvents.single.isLate, isFalse);
          expect(snap.fastCount, 0);
          expect(snap.lateCount, 0);
          expect(snap.justiceCritical, 1);
          expect(snap.score, 1010000);
          expect(snap.combo, 1);
          s.dispose();
        }

        // Case 3: Late tap/slide (+85ms > 83.33ms, <= 166.67ms) -> LATE JUSTICE (deltaMs > 0, lateCount == 1, fastCount == 0)!
        {
          final chart = singleFlickChart(3);
          final s = await makeSession(chart);
          var snap = s.step(nowMs: 1070.0, sliderMask32: laneBit32(7), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label case3 point1 latches');

          snap = s.step(nowMs: 1085.0, sliderMask32: laneBit32(8), airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(3), isTrue, reason: '$label case3');
          expect(snap.recentEvents.single.kind, JudgeKind.justice, reason: '$label case3');
          expect(snap.recentEvents.single.deltaMs, closeTo(85.0, 0.1));
          expect(snap.recentEvents.single.isLate, isTrue);
          expect(snap.recentEvents.single.isFast, isFalse);
          expect(snap.lateCount, 1);
          expect(snap.fastCount, 0);
          expect(snap.justice, 1);
          expect(snap.score, 1000000);
          expect(snap.combo, 1);
          expect(snap.isAllJustice, isTrue);
          s.dispose();
        }

        // Case 4: Late slide (+120ms inside [FLICK.SLASH] +83.33..+166.67ms) -> LATE JUSTICE (deltaMs > 0, lateCount == 1, fastCount == 0)!
        {
          final chart = singleFlickChart(4);
          final s = await makeSession(chart);
          var snap = s.step(nowMs: 1105.0, sliderMask32: laneBit32(7), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label case4 point1 latches');

          snap = s.step(nowMs: 1120.0, sliderMask32: laneBit32(8), airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(4), isTrue, reason: '$label case4');
          expect(snap.recentEvents.single.kind, JudgeKind.justice, reason: '$label case4');
          expect(snap.recentEvents.single.deltaMs, closeTo(120.0, 0.1));
          expect(snap.recentEvents.single.isLate, isTrue);
          expect(snap.recentEvents.single.isFast, isFalse);
          expect(snap.lateCount, 1);
          expect(snap.fastCount, 0);
          expect(snap.justice, 1);
          expect(snap.score, 1000000);
          expect(snap.isAllJustice, isTrue);
          s.dispose();
        }

        // Case 5a: Early tap-only (-90ms) WITHOUT sliding -> stays latched inside window,
        //          then at late timeout (> +166.67ms) resolves to LATE ATTACK (NEVER JUSTICE, NEVER FAST!)
        {
          final chart = singleFlickChart(5);
          final s = await makeSession(chart);
          var snap = s.step(nowMs: 910.0, sliderMask32: laneBit32(7), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label case5a early tap latches');
          expect(snap.completedNoteIds.contains(5), isFalse);

          // Stay stationary / release inside window: STILL latched, no premature verdict!
          snap = s.step(nowMs: 1050.0, sliderMask32: laneBit32(7), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label case5a stationary stays latched');
          expect(snap.completedNoteIds.contains(5), isFalse);

          snap = s.step(nowMs: 1150.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label case5a still inside flickAMs (166.67ms)');

          // Past flickAMs (> 1166.67ms) -> LATE ATTACK!
          snap = s.step(nowMs: 1175.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(5), isTrue, reason: '$label case5a');
          expect(snap.recentEvents.single.kind, JudgeKind.attack, reason: '$label case5a must be ATTACK not JUSTICE');
          expect(snap.recentEvents.single.deltaMs, greaterThan(16.67));
          expect(snap.recentEvents.single.isLate, isTrue);
          expect(snap.recentEvents.single.isFast, isFalse);
          expect(snap.lateCount, 1);
          expect(snap.fastCount, 0);
          expect(snap.attack, 1);
          expect(snap.justice, 0);
          expect(snap.justiceCritical, 0);
          expect(snap.miss, 0);
          expect(snap.isAllJustice, isFalse);
          expect(snap.score, 500000);

          // Ensure past 150ms native Rust timeout does NOT inject a second event or phantom miss!
          snap = s.step(nowMs: 1200.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty);
          expect(snap.miss, 0);
          expect(snap.attack, 1);
          final res = s.finish(song: null, chart: chart);
          expect(res.attack, 1);
          expect(res.justice, 0);
          expect(res.miss, 0);
          expect(res.fastCount, 0);
          expect(res.lateCount, 1);
          expect(res.score, 500000);
          s.dispose();
        }

        // Case 5b: On-beat tap-only (0ms) WITHOUT sliding -> LATE ATTACK!
        {
          final chart = singleFlickChart(6);
          final s = await makeSession(chart);
          var snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(7), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty);
          snap = s.step(nowMs: 1060.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty);
          snap = s.step(nowMs: 1175.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.single.kind, JudgeKind.attack, reason: '$label case5b');
          expect(snap.recentEvents.single.deltaMs, greaterThan(16.67));
          expect(snap.recentEvents.single.isLate, isTrue);
          expect(snap.lateCount, 1);
          expect(snap.fastCount, 0);
          s.dispose();
        }

        // Case 6: Untouched Flick -> MISS!
        {
          final chart = singleFlickChart(7);
          final s = await makeSession(chart);
          var snap = s.step(nowMs: 1000.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty);
          snap = s.step(nowMs: 1175.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(7), isTrue, reason: '$label case6');
          expect(snap.recentEvents.single.kind, JudgeKind.miss, reason: '$label case6');
          expect(snap.miss, 1);
          expect(snap.combo, 0);
          expect(snap.isFullCombo, isFalse);
          expect(snap.isAllJustice, isFalse);
          expect(snap.fastCount, 0);
          expect(snap.lateCount, 0);
          expect(snap.score, 0);
          s.dispose();
        }
      }

      // 1) Pure DartJudgeSession
      await runAllSixAuthenticCases(
        'DartJudgeSession',
        (chart) async => DartJudgeSession(chart: chart),
      );

      // 2) ChartAwareNativeJudgeSession (mock loader proving suppression of stale Rust events)
      await runAllSixAuthenticCases(
        'ChartAwareNativeJudgeSession(mock)',
        (chart) async {
          final fakeLoader = _FakeNativeStepLoader();
          fakeLoader.nextStepJson = jsonEncode({
            'now_ms': 0.0,
            'score': 0,
            'combo': 0,
            'max_combo': 0,
            'gauge_value': 0.0,
            'events': const [],
          });
          return ChartAwareNativeJudgeSession(
            loader: fakeLoader,
            sessionHandle: 555,
            chart: chart,
          );
        },
      );

      // 3) Real Native Rust chuni_core.dll via HybridChuniEngineBridge -> ChartAwareNativeJudgeSession
      final dllExists = File(r'E:\ChuniPort\dist\win-x64\chuni_core.dll').existsSync();
      if (Platform.isWindows && dllExists) {
        final bridge = HybridChuniEngineBridge();
        expect(bridge.isUsingNativeFfi, isTrue);

        await runAllSixAuthenticCases(
          'ChartAwareNativeJudgeSession(real chuni_core.dll)',
          (chart) async {
            final s = await bridge.createSession(chart);
            expect(s, isA<ChartAwareNativeJudgeSession>());
            return s;
          },
        );

        // Mixed-note Dart vs Real Native FFI full-session parity test:
        // TAP (JC) + Early-slide FLICK (JC, no FAST) + Tap-only FLICK (LATE ATTACK) + TAP (JC)
        const mixedChart = CompiledChart(
          musicId: 899,
          diffIdx: 3,
          title: 'Mixed Parity Test',
          artist: 'Tester',
          constant: 14.5,
          durationMs: 5000,
          totalComboWeight: 4,
          bpmEvents: [],
          speedEvents: [],
          notes: [
            ChartNote(id: 1, type: NoteType.tap, lane: 0, width: 4, timeMs: 1000.0),
            ChartNote(id: 2, type: NoteType.flick, lane: 6, width: 4, timeMs: 2000.0, isFlick: true),
            ChartNote(id: 3, type: NoteType.flick, lane: 10, width: 4, timeMs: 3000.0, isFlick: true),
            ChartNote(id: 4, type: NoteType.tap, lane: 0, width: 4, timeMs: 4000.0),
          ],
        );

        final dartSess = DartJudgeSession(chart: mixedChart);
        final nativeSess = await bridge.createSession(mixedChart);
        expect(nativeSess, isA<ChartAwareNativeJudgeSession>());

        final steps = <(double, int)>[
          (1000.0, laneBit32(1)), // TAP #1 -> JC
          (1050.0, 0),
          (1910.0, laneBit32(7)), // FLICK #2 early tap (-90ms)
          (1925.0, laneBit32(8)), // FLICK #2 early slide (-75ms) -> JC (delta 0.0, no FAST!)
          (2200.0, 0), // Past Rust's native 150ms miss window for FLICK #2
          (3000.0, laneBit32(11)), // FLICK #3 on-beat tap-only
          (3050.0, 0),
          (3175.0, 0), // FLICK #3 timeout (> +166.67ms) -> LATE ATTACK
          (3220.0, 0), // Past Rust's native timeout window for FLICK #3
          (4000.0, laneBit32(1)), // TAP #4 -> JC
          (4100.0, 0),
        ];

        for (final (nowMs, mask) in steps) {
          final ds = dartSess.step(nowMs: nowMs, sliderMask32: mask, airMask6: 0, airMotion: 0);
          final ns = nativeSess.step(nowMs: nowMs, sliderMask32: mask, airMask6: 0, airMotion: 0);
          expect(ns.score, ds.score, reason: 'score parity at $nowMs');
          expect(ns.combo, ds.combo, reason: 'combo parity at $nowMs');
          expect(ns.maxCombo, ds.maxCombo, reason: 'maxCombo parity at $nowMs');
          expect(ns.justiceCritical, ds.justiceCritical, reason: 'jc parity at $nowMs');
          expect(ns.justice, ds.justice, reason: 'j parity at $nowMs');
          expect(ns.attack, ds.attack, reason: 'a parity at $nowMs');
          expect(ns.miss, ds.miss, reason: 'm parity at $nowMs');
          expect(ns.fastCount, ds.fastCount, reason: 'fast parity at $nowMs');
          expect(ns.lateCount, ds.lateCount, reason: 'late parity at $nowMs');
          expect(ns.isFullCombo, ds.isFullCombo, reason: 'fc parity at $nowMs');
          expect(ns.isAllJustice, ds.isAllJustice, reason: 'aj parity at $nowMs');
        }

        final dartRes = dartSess.finish(song: null, chart: mixedChart);
        final nativeRes = nativeSess.finish(song: null, chart: mixedChart);
        expect(nativeRes.score, dartRes.score);
        expect(nativeRes.maxCombo, dartRes.maxCombo);
        expect(nativeRes.justiceCritical, 3);
        expect(nativeRes.justice, 0);
        expect(nativeRes.attack, 1);
        expect(nativeRes.miss, 0);
        expect(nativeRes.fastCount, 0);
        expect(nativeRes.lateCount, 1);
        expect(nativeRes.isAllJustice, isFalse);
        expect(nativeRes.isFullCombo, isTrue);

        dartSess.dispose();
        nativeSess.dispose();
        bridge.dispose();
      }
    });

    test('Authentic CHUNITHM ExTap (黄键碰到就 JC: ONLY JC or MISS, zero FAST/LATE, held/slide-over contact) on Dart & ChartAwareNativeJudgeSession', () async {
      int laneBit32(int lane) => 1 << (lane * 2);

      CompiledChart singleExTapChart(int id) => CompiledChart(
            musicId: 910 + id,
            diffIdx: 3,
            title: 'Authentic ExTap #$id',
            artist: 'Tester',
            constant: 14.0,
            durationMs: 3000,
            totalComboWeight: 1,
            bpmEvents: const [],
            speedEvents: const [],
            notes: [
              ChartNote(
                id: id,
                type: NoteType.exTap,
                lane: 4,
                width: 4,
                timeMs: 1000.0,
                isEx: true,
              ),
            ],
          );

      Future<void> runAllExTapCases(
        String label,
        Future<ChuniJudgeSession> Function(CompiledChart chart) makeSession, {
        _FakeNativeStepLoader? mockLoader,
      }) async {
        // Case 1a: Early tap (-85ms) -> JUSTICE CRITICAL, deltaMs == 0.0, NO FAST/LATE!
        {
          final chart = singleExTapChart(1);
          final s = await makeSession(chart);
          if (mockLoader != null) {
            // Simulate buggy native Rust emitting JUSTICE + is_fast on -85ms ExTap
            mockLoader.nextStepJson = jsonEncode({
              'now_ms': 915.0,
              'score': 1000000,
              'combo': 1,
              'max_combo': 1,
              'gauge_value': 100.0,
              'events': [
                {
                  'note_id': 1,
                  'kind': 'ex_tap',
                  'grade': 'justice',
                  'delta_ms': -85.0,
                  'is_fast': true,
                  'lane': 4,
                  'width': 4,
                }
              ],
            });
          }
          var snap = s.step(nowMs: 915.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(1), isTrue, reason: '$label case1a');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical, reason: '$label case1a');
          expect(snap.recentEvents.single.deltaMs, 0.0, reason: '$label case1a');
          expect(snap.recentEvents.single.isFast, isFalse, reason: '$label case1a');
          expect(snap.recentEvents.single.isLate, isFalse, reason: '$label case1a');
          expect(snap.justiceCritical, 1, reason: '$label case1a');
          expect(snap.justice, 0, reason: '$label case1a');
          expect(snap.attack, 0, reason: '$label case1a');
          expect(snap.miss, 0, reason: '$label case1a');
          expect(snap.fastCount, 0, reason: '$label case1a');
          expect(snap.lateCount, 0, reason: '$label case1a');
          expect(snap.isAllJustice, isTrue, reason: '$label case1a');
          expect(snap.isFullCombo, isTrue, reason: '$label case1a');
          expect(snap.score, 1010000, reason: '$label case1a');
          expect(snap.combo, 1, reason: '$label case1a');
          expect(snap.gaugeRatio, greaterThan(0.0), reason: '$label case1a');

          // Step past native Rust's 133.33ms miss timeout -> zero duplicate/phantom miss!
          if (mockLoader != null) {
            mockLoader.nextStepJson = jsonEncode({
              'now_ms': 1200.0,
              'score': 0,
              'combo': 0,
              'max_combo': 0,
              'gauge_value': 0.0,
              'events': [
                {
                  'note_id': 1,
                  'kind': 'ex_tap',
                  'grade': 'miss',
                  'delta_ms': 200.0,
                  'lane': 4,
                  'width': 4,
                }
              ],
            });
          }
          snap = s.step(nowMs: 1200.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label case1a no duplicate');
          expect(snap.miss, 0, reason: '$label case1a no phantom miss');
          expect(snap.score, 1010000, reason: '$label case1a');
          final res = s.finish(song: null, chart: chart);
          expect(res.score, 1010000);
          expect(res.justiceCritical, 1);
          expect(res.justice, 0);
          expect(res.attack, 0);
          expect(res.miss, 0);
          expect(res.fastCount, 0);
          expect(res.lateCount, 0);
          expect(res.isAllJustice, isTrue);
          expect(res.isFullCombo, isTrue);
          s.dispose();
        }

        // Case 1b: On-beat tap (0ms) -> JUSTICE CRITICAL, zero FAST/LATE!
        {
          final chart = singleExTapChart(2);
          final s = await makeSession(chart);
          if (mockLoader != null) {
            mockLoader.nextStepJson = jsonEncode({
              'now_ms': 1000.0, 'score': 0, 'combo': 0, 'max_combo': 0, 'gauge_value': 0.0, 'events': const [],
            });
          }
          final snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(6), airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(2), isTrue, reason: '$label case1b');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical, reason: '$label case1b');
          expect(snap.recentEvents.single.deltaMs, 0.0);
          expect(snap.fastCount, 0);
          expect(snap.lateCount, 0);
          expect(snap.score, 1010000);
          s.dispose();
        }

        // Case 1c: Late tap (+85ms) -> JUSTICE CRITICAL (NEVER JUSTICE/ATTACK, NO LATE)!
        {
          final chart = singleExTapChart(3);
          final s = await makeSession(chart);
          if (mockLoader != null) {
            // Simulate buggy native Rust emitting ATTACK + is_late on +85ms ExTap
            mockLoader.nextStepJson = jsonEncode({
              'now_ms': 1085.0,
              'score': 500000,
              'combo': 1,
              'max_combo': 1,
              'gauge_value': 25.0,
              'events': [
                {
                  'note_id': 3,
                  'kind': 'ex_tap',
                  'grade': 'attack',
                  'delta_ms': 85.0,
                  'is_late': true,
                  'lane': 4,
                  'width': 4,
                }
              ],
            });
          }
          final snap = s.step(nowMs: 1085.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(3), isTrue, reason: '$label case1c');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical, reason: '$label case1c');
          expect(snap.recentEvents.single.deltaMs, 0.0);
          expect(snap.recentEvents.single.isFast, isFalse);
          expect(snap.recentEvents.single.isLate, isFalse);
          expect(snap.justiceCritical, 1);
          expect(snap.justice, 0);
          expect(snap.attack, 0);
          expect(snap.miss, 0);
          expect(snap.fastCount, 0);
          expect(snap.lateCount, 0);
          expect(snap.isAllJustice, isTrue);
          expect(snap.score, 1010000);
          final res = s.finish(song: null, chart: chart);
          expect(res.score, 1010000);
          expect(res.attack, 0);
          expect(res.lateCount, 0);
          expect(res.isAllJustice, isTrue);
          s.dispose();
        }

        // Case 2a: Authentic `CharaTapNote` (`vtable 0x01915310` -> `NotesBase::judgeTap`):
        // Motionless resting finger on lane 5 (NO rising edge!) MUST NOT auto-hit ExTap!
        // Switching rows on the same lane `(5, 0) -> (5, 1)` (上下分割) produces `isLaneTrigger` -> JC!
        {
          final chart = singleExTapChart(4);
          final s = await makeSession(chart);
          if (mockLoader != null) {
            mockLoader.nextStepJson = jsonEncode({
              'now_ms': 800.0, 'score': 0, 'combo': 0, 'max_combo': 0, 'gauge_value': 0.0, 'events': const [],
            });
          }
          // Press upper cell (5, 0) well before ExTap window
          var snap = s.step(nowMs: 800.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty);

          // Hold motionless at -85ms, 0ms -> NEVER auto-hits without `isLaneTrigger`!
          snap = s.step(nowMs: 915.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label case2a must not eat at -85ms');
          expect(snap.completedNoteIds.contains(4), isFalse);

          snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label case2a motionless finger must NOT auto-hit ExTap');
          expect(snap.completedNoteIds.contains(4), isFalse);

          // Tap lower cell (5, 1) while still holding upper cell (5, 0) -> 上下分割 `isLaneTrigger` -> JC!
          final lowerCell5 = 1 << (5 * 2 + 1);
          snap = s.step(nowMs: 1010.0, sliderMask32: laneBit32(5) | lowerCell5, airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(4), isTrue, reason: '$label case2a row split');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical, reason: '$label case2a row split JC');
          expect(snap.recentEvents.single.deltaMs, 0.0);
          expect(snap.fastCount, 0);
          expect(snap.lateCount, 0);
          expect(snap.justiceCritical, 1);
          expect(snap.score, 1010000);
          expect(snap.isAllJustice, isTrue);

          // Past native Rust timeout -> zero phantom miss
          snap = s.step(nowMs: 1200.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.miss, 0);
          expect(snap.score, 1010000);
          final res = s.finish(song: null, chart: chart);
          expect(res.score, 1010000);
          expect(res.justiceCritical, 1);
          expect(res.miss, 0);
          s.dispose();
        }

        // Case 2b: Lateral slide-in from lane 3 into lane 4 at -80ms -> IMMEDIATE JC!
        {
          final chart = singleExTapChart(5);
          final s = await makeSession(chart);
          if (mockLoader != null) {
            mockLoader.nextStepJson = jsonEncode({
              'now_ms': 800.0, 'score': 0, 'combo': 0, 'max_combo': 0, 'gauge_value': 0.0, 'events': const [],
            });
          }
          s.step(nowMs: 850.0, sliderMask32: laneBit32(3), airMask6: 0, airMotion: 0);
          final snap = s.step(nowMs: 920.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(5), isTrue, reason: '$label case2b');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical, reason: '$label case2b');
          expect(snap.recentEvents.single.deltaMs, 0.0);
          expect(snap.fastCount, 0);
          expect(snap.lateCount, 0);
          expect(snap.score, 1010000);
          s.dispose();
        }

        // Case 3: Completely untouched past +100ms -> MISS!
        {
          final chart = singleExTapChart(6);
          final s = await makeSession(chart);
          if (mockLoader != null) {
            mockLoader.nextStepJson = jsonEncode({
              'now_ms': 1000.0, 'score': 0, 'combo': 0, 'max_combo': 0, 'gauge_value': 0.0, 'events': const [],
            });
          }
          var snap = s.step(nowMs: 1000.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty);
          snap = s.step(nowMs: 1110.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.completedNoteIds.contains(6), isTrue, reason: '$label case3');
          expect(snap.recentEvents.single.kind, JudgeKind.miss, reason: '$label case3');
          expect(snap.miss, 1);
          expect(snap.justiceCritical, 0);
          expect(snap.justice, 0);
          expect(snap.attack, 0);
          expect(snap.combo, 0);
          expect(snap.isFullCombo, isFalse);
          expect(snap.isAllJustice, isFalse);
          expect(snap.fastCount, 0);
          expect(snap.lateCount, 0);
          expect(snap.score, 0);

          // Step past native Rust 133.33ms miss window -> no duplicate miss!
          snap = s.step(nowMs: 1200.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty);
          expect(snap.miss, 1);
          final res = s.finish(song: null, chart: chart);
          expect(res.score, 0);
          expect(res.miss, 1);
          expect(res.isFullCombo, isFalse);
          expect(res.isAllJustice, isFalse);
          s.dispose();
        }
      }

      // 1) Pure DartJudgeSession
      await runAllExTapCases(
        'DartJudgeSession',
        (chart) async => DartJudgeSession(chart: chart),
      );

      // 2) ChartAwareNativeJudgeSession (mock loader injecting bogus Rust non-JC/fast/miss events)
      final mockLoader = _FakeNativeStepLoader();
      await runAllExTapCases(
        'ChartAwareNativeJudgeSession(mock)',
        (chart) async => ChartAwareNativeJudgeSession(
          loader: mockLoader,
          sessionHandle: 666,
          chart: chart,
        ),
        mockLoader: mockLoader,
      );

      // 3) Real Native Rust chuni_core.dll via HybridChuniEngineBridge -> ChartAwareNativeJudgeSession
      final dllExists = File(r'E:\ChuniPort\dist\win-x64\chuni_core.dll').existsSync();
      if (Platform.isWindows && dllExists) {
        final bridge = HybridChuniEngineBridge();
        expect(bridge.isUsingNativeFfi, isTrue);

        await runAllExTapCases(
          'ChartAwareNativeJudgeSession(real chuni_core.dll)',
          (chart) async {
            final s = await bridge.createSession(chart);
            expect(s, isA<ChartAwareNativeJudgeSession>());
            return s;
          },
        );

        // Case 4: Full mixed-note Dart vs Real Native FFI parity:
        // TAP(JC) + ExTap(-85ms JC) + ExTap(held 0ms JC) + ExTap(+85ms JC) + ExTap(untouched MISS) + TAP(JC)
        const mixedExChart = CompiledChart(
          musicId: 929,
          diffIdx: 3,
          title: 'Mixed ExTap Parity Test',
          artist: 'Tester',
          constant: 14.5,
          durationMs: 7000,
          totalComboWeight: 6,
          bpmEvents: [],
          speedEvents: [],
          notes: [
            ChartNote(id: 1, type: NoteType.tap, lane: 0, width: 4, timeMs: 1000.0),
            ChartNote(id: 2, type: NoteType.exTap, lane: 4, width: 4, timeMs: 2000.0, isEx: true),
            ChartNote(id: 3, type: NoteType.exTap, lane: 8, width: 4, timeMs: 3000.0, isEx: true),
            ChartNote(id: 4, type: NoteType.exTap, lane: 12, width: 4, timeMs: 4000.0, isEx: true),
            ChartNote(id: 5, type: NoteType.exTap, lane: 4, width: 4, timeMs: 5000.0, isEx: true),
            ChartNote(id: 6, type: NoteType.tap, lane: 0, width: 4, timeMs: 6000.0),
          ],
        );

        final dartSess = DartJudgeSession(chart: mixedExChart);
        final nativeSess = await bridge.createSession(mixedExChart);
        expect(nativeSess, isA<ChartAwareNativeJudgeSession>());

        final steps = <(double, int)>[
          (1000.0, laneBit32(1)), // TAP #1 -> JC
          (1050.0, 0),
          (1915.0, laneBit32(5)), // ExTap #2 early (-85ms) -> JC (delta 0, no FAST)
          (2200.0, 0), // Past Rust native miss bound for ExTap #2
          (2800.0, laneBit32(9)), // Hold upper cell (9, 0) early for ExTap #3
          (2915.0, laneBit32(9)), // Still motionless (-85ms) -> must NOT eat
          (3000.0, laneBit32(9) | (1 << (9 * 2 + 1))), // Upper/lower row split at 0ms -> JC!
          (3200.0, 0), // Past Rust native miss bound for ExTap #3
          (4085.0, laneBit32(13)), // ExTap #4 late (+85ms) -> JC (delta 0, no LATE)
          (4200.0, 0), // Past Rust native miss bound for ExTap #4
          (5110.0, 0), // ExTap #5 untouched past +100ms -> MISS
          (5200.0, 0), // Past Rust native miss bound for ExTap #5
          (6000.0, laneBit32(1)), // TAP #6 -> JC
          (6100.0, 0),
        ];

        SessionSnapshot lastNativeSnap = SessionSnapshot.empty;
        for (final (nowMs, mask) in steps) {
          final ds = dartSess.step(nowMs: nowMs, sliderMask32: mask, airMask6: 0, airMotion: 0);
          final ns = nativeSess.step(nowMs: nowMs, sliderMask32: mask, airMask6: 0, airMotion: 0);
          lastNativeSnap = ns;
          expect(ns.score, ds.score, reason: 'score parity at $nowMs');
          expect(ns.combo, ds.combo, reason: 'combo parity at $nowMs');
          expect(ns.maxCombo, ds.maxCombo, reason: 'maxCombo parity at $nowMs');
          expect(ns.justiceCritical, ds.justiceCritical, reason: 'jc parity at $nowMs');
          expect(ns.justice, ds.justice, reason: 'j parity at $nowMs');
          expect(ns.attack, ds.attack, reason: 'a parity at $nowMs');
          expect(ns.miss, ds.miss, reason: 'm parity at $nowMs');
          expect(ns.fastCount, ds.fastCount, reason: 'fast parity at $nowMs');
          expect(ns.lateCount, ds.lateCount, reason: 'late parity at $nowMs');
          expect(ns.isFullCombo, ds.isFullCombo, reason: 'fc parity at $nowMs');
          expect(ns.isAllJustice, ds.isAllJustice, reason: 'aj parity at $nowMs');
          expect(ns.completedNoteIds, ds.completedNoteIds, reason: 'completed parity at $nowMs');
        }
        expect(lastNativeSnap.gaugeRatio, greaterThan(0.0));

        final dartRes = dartSess.finish(song: null, chart: mixedExChart);
        final nativeRes = nativeSess.finish(song: null, chart: mixedExChart);
        expect(nativeRes.score, dartRes.score);
        expect(nativeRes.maxCombo, 4);
        expect(nativeRes.maxCombo, dartRes.maxCombo);
        expect(nativeRes.justiceCritical, 5);
        expect(nativeRes.justice, 0);
        expect(nativeRes.attack, 0);
        expect(nativeRes.miss, 1);
        expect(nativeRes.fastCount, 0);
        expect(nativeRes.lateCount, 0);
        expect(nativeRes.isFullCombo, isFalse);
        expect(nativeRes.isAllJustice, isFalse);

        dartSess.dispose();
        nativeSess.dispose();
        bridge.dispose();
      }
    });

    test('Authentic CHUNITHM 4 Judge Protection rules (no early FAST MISS, anti-roll-in + 66.67ms post-hit lockout, exact-lane priority, tight Mine + 50ms post-Hold immunity) on Dart & ChartAwareNativeJudgeSession', () async {
      int laneBit32(int lane) => 1 << (lane * 2);

      Future<void> runAllFourProtectionSuites(
        String label,
        Future<ChuniJudgeSession> Function(CompiledChart chart) makeSession,
      ) async {
        // Protection 1: NO early FAST MISS on Tap / Hold in (-133.33ms, -100.0ms)
        {
          const chart = CompiledChart(
            musicId: 941,
            diffIdx: 3,
            title: 'Protection 1 Early Miss',
            artist: 'Tester',
            constant: 13.5,
            durationMs: 3000,
            totalComboWeight: 3,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(id: 1, type: NoteType.tap, lane: 4, width: 2, timeMs: 1000.0),
              ChartNote(
                id: 2,
                type: NoteType.hold,
                lane: 8,
                width: 2,
                timeMs: 2000.0,
                endTimeMs: 2400.0,
                tickTimesMs: [2400.0],
              ),
            ],
          );
          final s = await makeSession(chart);

          // Tap hit at -115ms (885ms) -> IGNORED (zero FAST MISS!)
          var snap = s.step(nowMs: 885.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label P1 tap -115ms must be ignored');
          expect(snap.miss, 0, reason: '$label P1 tap -115ms zero miss');
          expect(snap.completedNoteIds.contains(1), isFalse);

          // Keep holding at -90ms -> must NOT fire a delayed fake rising edge!
          snap = s.step(nowMs: 910.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label P1 held early tap must not fire delayed hit');

          // Release, then tap at 0ms (1000ms) -> JC!
          s.step(nowMs: 940.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.single.noteId, 1, reason: '$label P1 tap 0ms');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical, reason: '$label P1 tap 0ms JC');
          expect(snap.miss, 0);

          s.step(nowMs: 1100.0, sliderMask32: 0, airMask6: 0, airMotion: 0);

          // Hold head hit at -115ms (1885ms) -> IGNORED (zero FAST MISS!)
          snap = s.step(nowMs: 1885.0, sliderMask32: laneBit32(8), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label P1 hold -115ms must be ignored');
          expect(snap.miss, 0);

          // Release, then hit Hold head at 0ms (2000ms) -> JC!
          s.step(nowMs: 1930.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          snap = s.step(nowMs: 2000.0, sliderMask32: laneBit32(8), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.single.noteId, 2, reason: '$label P1 hold 0ms');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical, reason: '$label P1 hold 0ms JC');
          s.dispose();
        }

        // Authentic `巻き込み` check (former non-authentic Layer 2A removed!):
        // Dragging laterally from lane 4 -> empty lane 5 at -85ms on an isolated lane-5 Tap
        // MUST trigger authentic `FAST ATTACK` (`巻き込み`), NEVER be shielded!
        {
          const chart = CompiledChart(
            musicId: 942,
            diffIdx: 3,
            title: 'Authentic Empty-Lane Scrub FAST ATTACK',
            artist: 'Tester',
            constant: 14.0,
            durationMs: 2000,
            totalComboWeight: 1,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(id: 1, type: NoteType.tap, lane: 5, width: 1, timeMs: 1000.0),
            ],
          );
          final s = await makeSession(chart);

          // Hold lane 4 on previous frame
          s.step(nowMs: 850.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          // Drag laterally onto lane 5 at t=915ms (-85ms, FAST ATTACK band) -> FAST ATTACK!
          final snap = s.step(
            nowMs: 915.0,
            sliderMask32: laneBit32(4) | laneBit32(5),
            airMask6: 0,
            airMotion: 0,
          );
          expect(snap.recentEvents.single.noteId, 1, reason: '$label empty-lane scrub must hit');
          expect(snap.recentEvents.single.kind, JudgeKind.attack, reason: '$label empty-lane -85ms scrub must emit FAST ATTACK');
          expect(snap.attack, 1);
          expect(snap.fastCount, 1);
          s.dispose();
        }

        // Authentic `CUT = 1` same-lane overlap bisection (`0x011f0cd0`):
        // Two same-lane notes `N1 (t=500ms)` & `N2 (t=625ms)` (`dt = 125ms < 200ms`):
        // `halfDt = 62.5ms` clamps `N2.laneFastMis[5] = -62.5ms`, so a finger bounce
        // at t=540ms (`-85ms < -62.5ms`) is authentically ignored without FAST ATTACK!
        {
          const chart = CompiledChart(
            musicId: 943,
            diffIdx: 3,
            title: 'Authentic CUT=1 Same-Lane Bisection',
            artist: 'Tester',
            constant: 14.5,
            durationMs: 1500,
            totalComboWeight: 2,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(id: 1, type: NoteType.tap, lane: 5, width: 1, timeMs: 500.0),
              ChartNote(id: 2, type: NoteType.tap, lane: 5, width: 1, timeMs: 625.0),
            ],
          );
          final s = await makeSession(chart);

          // Hit note #1 at t=500ms -> JC
          var snap = s.step(nowMs: 500.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.single.noteId, 1);
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

          // Release at 520ms
          s.step(nowMs: 520.0, sliderMask32: 0, airMask6: 0, airMotion: 0);

          // Finger bounce at t=540ms (-85ms < -62.5ms clamped fastMis) -> ignored!
          snap = s.step(nowMs: 540.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label CUT=1 must ignore bounce before -halfDt');
          expect(snap.attack, 0);

          // Release at 565ms, then tap cleanly at 625ms -> JC!
          s.step(nowMs: 565.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          snap = s.step(nowMs: 625.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.single.noteId, 2);
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical, reason: '$label CUT=1 note #2 JC');
          expect(snap.attack, 0);
          expect(snap.justiceCritical, 2);
          s.dispose();
        }

        // Protection 2B chord check: Simultaneous chord (|dt| <= 1ms) MUST NOT be blocked!
        {
          const chart = CompiledChart(
            musicId: 944,
            diffIdx: 3,
            title: 'Protection 2B Simultaneous Chord',
            artist: 'Tester',
            constant: 14.0,
            durationMs: 1500,
            totalComboWeight: 2,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(id: 1, type: NoteType.tap, lane: 4, width: 1, timeMs: 1000.0),
              ChartNote(id: 2, type: NoteType.tap, lane: 5, width: 1, timeMs: 1000.0),
            ],
          );
          final s = await makeSession(chart);
          final snap = s.step(
            nowMs: 915.0,
            sliderMask32: laneBit32(4) | laneBit32(5),
            airMask6: 0,
            airMotion: 0,
          );
          expect(snap.recentEvents.length, 2, reason: '$label P2B simultaneous chord must hit both notes');
          s.dispose();
        }

        // Protection 3: Exact-lane tap on Lane 5 at t=1000ms hits Lane-5 note (t=1000ms)
        // instead of being stolen by earlier Lane-4 note (t=960ms) via tol=1!
        {
          const chart = CompiledChart(
            musicId: 945,
            diffIdx: 3,
            title: 'Protection 3 Exact-Lane Priority',
            artist: 'Tester',
            constant: 14.5,
            durationMs: 2000,
            totalComboWeight: 2,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(id: 1, type: NoteType.tap, lane: 4, width: 1, timeMs: 960.0),
              ChartNote(id: 2, type: NoteType.tap, lane: 5, width: 1, timeMs: 1000.0),
            ],
          );
          final s = await makeSession(chart);

          // Tap exact Lane 5 at t=1000ms -> MUST hit Note #2 (JC), NOT Note #1!
          var snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.length, 1, reason: '$label P3 single hit');
          expect(snap.recentEvents.single.noteId, 2, reason: '$label P3 exact Lane-5 note must win');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical, reason: '$label P3 exact Lane-5 JC');

          // Keep holding Lane 5 on the next frame (1016ms) -> Note #1 STILL must not steal!
          snap = s.step(nowMs: 1016.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label P3 held Lane-5 must not leak to Lane-4');
          s.dispose();
        }

        // Protection 4A: Authentic `[MINE]` window `[-35.0ms, +16.667ms]` (`[-2.1F, +1.0F] @ 60Hz`)
        // Touched at -100ms (900ms) and -40ms (960ms) -> NO MISS; touched at 0ms (1000ms) -> MISS!
        {
          const chart = CompiledChart(
            musicId: 946,
            diffIdx: 3,
            title: 'Protection 4A Tight Mine',
            artist: 'Tester',
            constant: 13.0,
            durationMs: 2000,
            totalComboWeight: 1,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(id: 1, type: NoteType.damage, lane: 4, width: 2, timeMs: 1000.0),
            ],
          );
          final s = await makeSession(chart);

          var snap = s.step(nowMs: 900.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          expect(snap.miss, 0, reason: '$label P4A -100ms must not trigger mine');
          expect(snap.recentEvents, isEmpty);

          snap = s.step(nowMs: 960.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          expect(snap.miss, 0, reason: '$label P4A -40ms outside -35.0ms must not trigger mine');
          expect(snap.recentEvents, isEmpty);

          snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          expect(snap.miss, 1, reason: '$label P4A 0ms must trigger mine MISS');
          expect(snap.recentEvents.single.noteId, 1);
          expect(snap.recentEvents.single.kind, JudgeKind.miss);
          s.dispose();
        }

        // Protection 4B: 50ms Post-Hold release immunity against Mine on exact same lane
        {
          const chart = CompiledChart(
            musicId: 947,
            diffIdx: 3,
            title: 'Protection 4B Post-Hold Mine Immunity',
            artist: 'Tester',
            constant: 14.0,
            durationMs: 2000,
            totalComboWeight: 2,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(
                id: 1,
                type: NoteType.hold,
                lane: 4,
                width: 2,
                timeMs: 500.0,
                endTimeMs: 980.0,
                tickTimesMs: [980.0],
              ),
              ChartNote(id: 2, type: NoteType.damage, lane: 4, width: 2, timeMs: 1000.0),
            ],
          );
          final s = await makeSession(chart);

          s.step(nowMs: 500.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          s.step(nowMs: 980.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          // Residual finger still down at t=1000ms (20ms <= 50ms after Hold end!) -> IMMUNE!
          var snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          expect(snap.miss, 0, reason: '$label P4B mine must be immune within 50ms of Hold end');
          // Release cleanly past mine window
          snap = s.step(nowMs: 1050.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.miss, 0, reason: '$label P4B mine avoided safely');
          s.dispose();
        }
      }

      // 1) Pure DartJudgeSession
      await runAllFourProtectionSuites(
        'DartJudgeSession',
        (chart) async => DartJudgeSession(chart: chart),
      );

      // 2) Live Native Rust chuni_core.dll via HybridChuniEngineBridge -> ChartAwareNativeJudgeSession
      final dllExists = File(r'E:\ChuniPort\dist\win-x64\chuni_core.dll').existsSync();
      if (Platform.isWindows && dllExists) {
        final bridge = HybridChuniEngineBridge();
        expect(bridge.isUsingNativeFfi, isTrue);

        await runAllFourProtectionSuites(
          'ChartAwareNativeJudgeSession(real chuni_core.dll)',
          (chart) async {
            final s = await bridge.createSession(chart);
            expect(s, isA<ChartAwareNativeJudgeSession>());
            return s;
          },
        );

        bridge.dispose();
      }
    });

    test('AirUp/AirAction are not consumed 180ms early and same-frame Air impulses consume at most one non-simultaneous note', () {
      const chart = CompiledChart(
        musicId: 203,
        diffIdx: 3,
        title: 'Air Non-Disappear Test',
        artist: 'Tester',
        constant: 13.5,
        durationMs: 3000,
        totalComboWeight: 2,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.airUp, lane: 4, width: 4, timeMs: 1000, airDirection: AirDirection.up),
          ChartNote(id: 2, type: NoteType.airUp, lane: 8, width: 4, timeMs: 1080, airDirection: AirDirection.up),
        ],
      );
      final session = DartJudgeSession(chart: chart);
      // 180ms before Air #1 -> MUST NOT be prematurely eaten!
      var snap = session.step(nowMs: 820, sliderMask32: 0, airMask6: 0x07, airMotion: 1);
      expect(snap.completedNoteIds, isEmpty);
      // Reset air, then wave up at 1000ms -> consumes ONLY Air #1 (not Air #2 80ms later!)
      session.step(nowMs: 950, sliderMask32: 0, airMask6: 0, airMotion: 0);
      snap = session.step(nowMs: 1000, sliderMask32: 0, airMask6: 0x07, airMotion: 1);
      expect(snap.completedNoteIds.contains(1), isTrue);
      expect(snap.completedNoteIds.contains(2), isFalse);
    });

    test('C2sParser parses HXD, SXD/SXC, 7-column SLD, and 11-column ASC Air-Slide cleanly', () {
      const c2s = '''
BPM_DEF\t120.0
RESOLUTION\t384
BPM\t0\t0\t120.0
HXD\t1\t0\t0\t4\t192
SLD\t1\t192\t4\t4\t96\t8
SXC\t2\t0\t2\t4\t96\t10\t4
ASC\t2\t192\t4\t4\tAIR\t5.0\t192\t8\t4\t5.0
''';
      final chart = C2sParser.parse(c2s);
      final hxd = chart.notes.firstWhere((n) => n.type == NoteType.hold);
      expect(hxd.isEx, isTrue);
      expect(hxd.endTimeMs, greaterThan(hxd.timeMs));

      final sld7 = chart.notes.firstWhere((n) => n.type == NoteType.slide);
      expect(sld7.slidePoints.length, 2);
      expect(sld7.slidePoints.last.lane, 8.0);
      expect(sld7.slidePoints.last.width, 4.0);

      final sxc = chart.notes.firstWhere((n) => n.type == NoteType.slideCurve);
      expect(sxc.isEx, isTrue);
      expect(sxc.slidePoints.last.lane, 10.0);

      final asc = chart.notes.firstWhere((n) => n.type == NoteType.airHold);
      expect(asc.endTimeMs, closeTo(asc.timeMs + 1000.0, 1.0));
      expect(asc.slidePoints.length, 2);
      expect(asc.slidePoints.last.lane, 8.0);
    });
  });

  group('DdsDecoder (.dds RGBA/BGRA/DXT1/DXT3/DXT5 & .png)', () {
    test('decodes uncompressed RGBA8 and BGRA8 DDS', () {
      final bgraBytes = Uint8List.fromList([
        10, 20, 30, 255, // pixel 0: B=10, G=20, R=30, A=255
        40, 50, 60, 128, // pixel 1: B=40, G=50, R=60, A=128
      ]);
      final dds = _buildUncompressedDds(width: 2, height: 1, bgra: true, rawPixels: bgraBytes);
      final img = DdsDecoder.decodeBytes(dds);
      expect(img, isNotNull);
      expect(img!.width, 2);
      expect(img.height, 1);
      expect(img.pixels, equals([30, 20, 10, 255, 60, 50, 40, 128]));
    });

    test('decodes DXT1 (BC1), DXT3 (BC2), and DXT5 (BC3) 4x4 blocks', () {
      // DXT1 opaque: c0 = 0xF800 (pure red), c1 = 0x001F (pure blue), bits = 0x00000000 (all c0)
      final dxt1Block = Uint8List.fromList([0x00, 0xF8, 0x1F, 0x00, 0, 0, 0, 0]);
      final img1 = DdsDecoder.decodeBytes(
        _buildBlockCompressedDds(width: 4, height: 4, fourCC: 'DXT1', blockBytes: dxt1Block),
      );
      expect(img1, isNotNull);
      expect(img1!.pixels.sublist(0, 4), equals([255, 0, 0, 255]));

      // DXT3: 8 bytes alpha (all 0x88 -> alpha 0x88=136) + 8 bytes DXT1 color (pure green 0x07E0)
      final dxt3Block = Uint8List.fromList([
        0x88, 0x88, 0x88, 0x88, 0x88, 0x88, 0x88, 0x88,
        0xE0, 0x07, 0x00, 0x00, 0, 0, 0, 0,
      ]);
      final img3 = DdsDecoder.decodeBytes(
        _buildBlockCompressedDds(width: 4, height: 4, fourCC: 'DXT3', blockBytes: dxt3Block),
      );
      expect(img3, isNotNull);
      expect(img3!.pixels.sublist(0, 4), equals([0, 255, 0, 0x88]));

      // DXT5: a0 = 200, a1 = 50, all alpha indices = 0 (200) + pure blue 0x001F
      final dxt5Block = Uint8List.fromList([
        200, 50, 0, 0, 0, 0, 0, 0,
        0x1F, 0x00, 0x00, 0x00, 0, 0, 0, 0,
      ]);
      final img5 = DdsDecoder.decodeBytes(
        _buildBlockCompressedDds(width: 4, height: 4, fourCC: 'DXT5', blockBytes: dxt5Block),
      );
      expect(img5, isNotNull);
      expect(img5!.pixels.sublist(0, 4), equals([0, 0, 255, 200]));
    });

    test('decodes standard RGBA PNG in pure Dart', () {
      final png = _buildMinimalRgbaPng(2, 1, [255, 10, 20, 255, 0, 128, 255, 200]);
      final img = DdsDecoder.decodeBytes(png);
      expect(img, isNotNull);
      expect(img!.width, 2);
      expect(img.height, 1);
      expect(img.pixels, equals([255, 10, 20, 255, 0, 128, 255, 200]));
    });
  });

  group('Layered VFS Hot-Upgrade, Pack Importer & Segatools', () {
    late Directory tmpRoot;

    setUp(() async {
      tmpRoot = await Directory.systemTemp.createTemp('chuni_bridge_test_');
    });

    tearDown(() async {
      if (await tmpRoot.exists()) {
        await tmpRoot.delete(recursive: true);
      }
    });

    test('merges A000 + option/A001 + imported .chupack with version & song priority overrides', () async {
      // Base A000 (v2.50.0): song 100 at 13.5
      final a000Music100 = Directory(p.join(tmpRoot.path, 'data', 'A000', 'music', 'music0100'));
      await a000Music100.create(recursive: true);
      await File(p.join(tmpRoot.path, 'data', 'A000', 'data.conf')).writeAsString('''
[Version]
Name = CHUNITHM
VerMajor = 2
VerMinor = 50
VerRelease = 0
''');
      await File(p.join(a000Music100.path, 'Music.xml')).writeAsString(
        _sampleMusicXml(id: 100, title: 'Base Song', masterLevel: 13, masterDecimal: 50),
      );
      await File(p.join(a000Music100.path, 'test_03.c2s')).writeAsString('BPM_DEF\t150\nTAP\t1\t0\t0\t4\n');

      // Option A001 (v2.50.1): overrides song 100 -> 13.8 and adds song 200 -> 14.2
      final a001 = Directory(p.join(tmpRoot.path, 'bin', 'option', 'A001'));
      await Directory(p.join(a001.path, 'music', 'music0100')).create(recursive: true);
      await Directory(p.join(a001.path, 'music', 'music0200')).create(recursive: true);
      await File(p.join(a001.path, 'data.conf')).writeAsString('''
[Version]
Name = CHUNITHM
VerMajor = 2
VerMinor = 50
VerRelease = 1
''');
      await File(p.join(a001.path, 'music', 'music0100', 'Music.xml')).writeAsString(
        _sampleMusicXml(id: 100, title: 'Patched A001 Song', masterLevel: 13, masterDecimal: 80),
      );
      await File(p.join(a001.path, 'music', 'music0200', 'Music.xml')).writeAsString(
        _sampleMusicXml(id: 200, title: 'Option Exclusive', masterLevel: 14, masterDecimal: 20),
      );

      // Create a .chupack ZIP (v2.60.0) that upgrades song 100 -> 14.9 and adds song 300 -> 15.1
      // Also include a malicious "../evil.txt" entry to verify Zip Slip protection!
      final archive = Archive();
      void addText(String name, String text) {
        final data = utf8.encode(text);
        archive.addFile(ArchiveFile(name, data.length, data));
      }

      addText('A050/data.conf', '[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 60\nVerRelease = 0\n');
      addText(
        'A050/music/music0100/Music.xml',
        _sampleMusicXml(id: 100, title: 'Upgraded v2.60 Song', masterLevel: 14, masterDecimal: 90),
      );
      addText(
        'A050/music/music0300/Music.xml',
        _sampleMusicXml(id: 300, title: 'Pack New Boss', masterLevel: 15, masterDecimal: 10),
      );
      addText('../evil.txt', 'should be ignored');

      final zipFile = File(p.join(tmpRoot.path, 'update_v260.chupack'));
      await zipFile.writeAsBytes(ZipEncoder().encode(archive));

      final packDir = p.join(tmpRoot.path, 'packs');
      final progressPath = p.join(tmpRoot.path, 'progress.json');
      final engine = DartFallbackEngine();

      final importRes = await engine.importOrUpgradePack(
        zipFile.path,
        packDir,
        progressJsonPath: progressPath,
      );
      expect(importRes['ok'], isTrue);
      expect(importRes['detectedSongs'], 2);
      expect(await File(p.join(tmpRoot.path, 'evil.txt')).exists(), isFalse);
      expect(await File(progressPath).exists(), isTrue);

      final ver = await engine.mount(mateRoot: tmpRoot.path, packDir: packDir);
      expect(ver.verMajor, 2);
      expect(ver.verMinor, 60);
      expect(ver.verRelease, 0);
      expect(ver.totalSongs, 3);
      expect(ver.layers.length, 3);

      final songs = await engine.queryCatalog();
      final s100 = songs.firstWhere((s) => s.musicId == 100);
      expect(s100.title, 'Upgraded v2.60 Song');
      expect(s100.fumenFor(3)!.constant, closeTo(14.9, 0.001));
      expect(s100.layerSource, 'A050');

      // Filtering by decimal constant range
      final bossSongs = await engine.queryCatalog(minConst: 15.0);
      expect(bossSongs.length, 1);
      expect(bossSongs.first.musicId, 300);

      // Even though A050 didn't duplicate test_03.c2s, VFS resolves it from A000!
      final chart = await engine.loadChart(100, 3);
      expect(chart.notes.length, 1);
    });

    test('falls back to built-in demo catalog when no local data exists', () async {
      final engine = DartFallbackEngine();
      final ver = await engine.mount(mateRoot: p.join(tmpRoot.path, 'nonexistent'));
      expect(ver.totalSongs, 3);
      expect(engine.isUsingDemoCatalog, isTrue);

      final songs = await engine.queryCatalog();
      expect(songs.length, 3);
      final chart = await engine.loadChart(songs.first.musicId, 3);
      expect(chart.notes, isNotEmpty);
      final cover = await engine.decodeImage(songs.first.jacketRelPath);
      expect(cover, isNotNull);
      expect(cover!.width, 128);
    });

    test('parses segatools.ini + DEVICE/felica.txt and keeps offline netRequest zero-network', () async {
      final binDir = Directory(p.join(tmpRoot.path, 'bin'));
      final devDir = Directory(p.join(binDir.path, 'DEVICE'));
      await devDir.create(recursive: true);
      final iniFile = File(p.join(binDir.path, 'segatools.ini'));
      await iniFile.writeAsString('''
[vfs]
amfs=amfs_custom
option=option_custom
appdata=appdata_custom
[dns]
default=play.example.net:8443
AimeDB=aime.example.net
[netenv]
enable=1
[keychip]
id=A624-12345678901
subnet=192.168.10.0
[gpio]
dipsw2=0
''');
      await File(p.join(devDir.path, 'felica.txt')).writeAsString('0123456789ABCDEF\n');

      final engine = DartFallbackEngine();
      final cfg = await engine.loadSegatools(iniFile.path);
      expect(cfg.amfsPath, 'amfs_custom');
      expect(cfg.dnsDefault, 'play.example.net');
      expect(cfg.customServerPort, 8443);
      expect(cfg.aimeDbHost, 'aime.example.net');
      expect(cfg.keychipId, 'A624-12345678901');
      expect(cfg.monitor120fps, isTrue);
      expect(cfg.felicaIdm, '0123456789ABCDEF');
      expect(cfg.networkSyncMode, NetworkSyncMode.onlineCustomServer);

      final offlineCfg = cfg.copyWith(networkSyncMode: NetworkSyncMode.offlineLocalOnly);
      final res = await engine.netRequest(offlineCfg, 'upsertScore', {'score': 1009500});
      expect(res['ok'], isTrue);
      expect(res['offline'], isTrue);
    });
  });

  group('HybridChuniEngineBridge Dual-Mode Per-Symbol Hot-Switching', () {
    test('routes available symbols to native FFI, degrades missing/failing symbols to Dart, and hot-reloads M1->M2', () async {
      final fakeLoader = _FakeProgressiveNativeLoader(stage: 0);
      final bridge = HybridChuniEngineBridge(nativeLoader: fakeLoader);

      // Stage 0: Pure Dart fallback
      expect(bridge.isUsingNativeFfi, isFalse);
      final v0 = await bridge.mount(mateRoot: 'Z:/does_not_exist_chuni_test');
      expect(v0.engineBackend, EngineBackendKind.dartFallback);
      expect(v0.totalSongs, 3); // Demo catalog

      // Hot-reload -> Stage 1 (M1: VFS + Catalog native, Chart + Segatools still Dart!)
      final reloadedM1 = await bridge.reloadNativeLibrary(overridePath: 'upgrade:m1');
      expect(reloadedM1, isTrue);
      expect(bridge.isUsingNativeFfi, isTrue);
      expect(bridge.versionInfo!.gameName, 'CHUNITHM NATIVE');
      expect(bridge.versionInfo!.verMinor, 55);

      final m1Songs = await bridge.queryCatalog();
      expect(fakeLoader.catalogCalls, 1);
      expect(m1Songs.single.musicId, 7777);

      // Chart symbol NOT in M1 -> seamlessly falls back to Dart!
      final dartChart = await bridge.loadChart(90001, 3);
      expect(fakeLoader.chartCalls, 0);
      expect(dartChart.notes, isNotEmpty);

      // Hot-reload -> Stage 2 (M2: Chart + Segatools now native too!)
      await bridge.reloadNativeLibrary(overridePath: 'upgrade:m2');
      expect(fakeLoader.vfsUnmountCalls, 1);
      final m2Chart = await bridge.loadChart(7777, 3);
      expect(fakeLoader.chartCalls, 1);
      expect(m2Chart.title, 'Native Chart');

      final m2Sega = await bridge.loadSegatools('any.ini');
      expect(fakeLoader.segatoolsCalls, 1);
      expect(m2Sega.dnsDefault, 'native.chuni.local');

      // Stage 3: Native catalog returns error/null -> seamlessly falls back to Dart without crashing!
      await bridge.reloadNativeLibrary(overridePath: 'upgrade:m1_err');
      final fallbackSongs = await bridge.queryCatalog();
      expect(fallbackSongs.length, 3);

      bridge.dispose();
    });

    test('ChartAwareNativeJudgeSession keeps Hold/Slide/AirHold visible after native head-hit events, normalizes gauge_value, and gates 2-point Flick', () {
      final fakeLoader = _FakeNativeStepLoader();
      const chart = CompiledChart(
        musicId: 777,
        diffIdx: 3,
        title: 'Native Long Note Test',
        artist: 'Rust Core',
        constant: 14.2,
        durationMs: 5000,
        totalComboWeight: 8,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(
            id: 100,
            type: NoteType.hold,
            lane: 2,
            width: 4,
            timeMs: 1000,
            endTimeMs: 2000,
            tickTimesMs: [1250, 1500, 1750],
          ),
          ChartNote(
            id: 101,
            type: NoteType.slideCurve,
            lane: 4,
            width: 4,
            timeMs: 2100,
            endTimeMs: 2900,
            slidePoints: [
              SlideControlPoint(timeMs: 2100, lane: 4, width: 4, isCurve: true),
              SlideControlPoint(timeMs: 2500, lane: 10, width: 4, isCurve: true),
              SlideControlPoint(timeMs: 2900, lane: 6, width: 4, isCurve: true),
            ],
            tickTimesMs: [2300, 2500, 2700, 2900],
          ),
          ChartNote(
            id: 102,
            type: NoteType.airHold,
            lane: 4,
            width: 8,
            timeMs: 3000,
            endTimeMs: 3800,
            airDirection: AirDirection.up,
            tickTimesMs: [3400],
          ),
          ChartNote(
            id: 103,
            type: NoteType.flick,
            lane: 10,
            width: 4,
            timeMs: 4000,
            isFlick: true,
          ),
        ],
      );

      final session = ChartAwareNativeJudgeSession(
        loader: fakeLoader,
        sessionHandle: 99,
        chart: chart,
      );
      int laneBit32(int lane) => 1 << (lane * 2);

      // 1. Native emits head-hit event for Hold #100 (NO active_note_ids / completed_note_ids in Rust JSON!)
      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 1000.0,
        'score': 126250,
        'combo': 1,
        'max_combo': 1,
        'gauge_value': 15.0,
        'events': [
          {
            'note_id': 100,
            'kind': 'hold',
            'grade': 'justice_critical',
            'delta_ms': 0.0,
            'lane': 2,
            'width': 4,
          }
        ],
      });
      var snap = session.step(nowMs: 1000, sliderMask32: laneBit32(3), airMask6: 0, airMotion: 0);
      // MUST NOT be in completedNoteIds! MUST be in activeNoteIds!
      expect(snap.completedNoteIds.contains(100), isFalse);
      expect(snap.activeNoteIds.contains(100), isTrue);
      // Rust gauge_value (15.0 / 100) normalized cleanly to 0.15!
      expect(snap.gaugeRatio, closeTo(0.15, 1e-6));

      // 2. Brief 1-frame (12ms <= 16.67ms) digitizer tremor -> bridges previous held bit into native FFI!
      //    Longer 80ms release -> does NOT inject fake held bits so Rust grades `[KEEP]` 50/100/150ms authentically!
      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 1012.0,
        'score': 126250,
        'combo': 1,
        'max_combo': 1,
        'gauge_value': 15.0,
        'events': [],
      });
      snap = session.step(nowMs: 1012, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(fakeLoader.lastSliderMask32 & laneBit32(3), isNonZero);
      expect(snap.activeNoteIds.contains(100), isTrue);
      expect(snap.completedNoteIds.contains(100), isFalse);

      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 1080.0,
        'score': 126250,
        'combo': 1,
        'max_combo': 1,
        'gauge_value': 15.0,
        'events': [],
      });
      snap = session.step(nowMs: 1080, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(fakeLoader.lastSliderMask32, 0);
      expect(snap.completedNoteIds.contains(100), isFalse);

      // 3. Early release past 150ms grace -> removed from activeNoteIds (dims!), STILL not completed!
      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 1300.0,
        'score': 126250,
        'combo': 1,
        'max_combo': 1,
        'gauge_value': 15.0,
        'events': [],
      });
      snap = session.step(nowMs: 1300, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(fakeLoader.lastSliderMask32, 0);
      expect(snap.activeNoteIds.contains(100), isFalse);
      expect(snap.completedNoteIds.contains(100), isFalse);

      // 4. At endTimeMs (2000ms) -> cleanly completed!
      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 2000.0,
        'score': 126250,
        'combo': 1,
        'max_combo': 1,
        'gauge_value': 15.0,
        'events': [],
      });
      snap = session.step(nowMs: 2000, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.completedNoteIds.contains(100), isTrue);

      // 5. AirHold #102 head hit -> MUST NOT vanish (not completed, IS active)!
      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 3000.0,
        'score': 252500,
        'combo': 2,
        'max_combo': 2,
        'gauge_value': 30.0,
        'events': [
          {
            'note_id': 102,
            'kind': 'air_hold',
            'grade': 'justice_critical',
            'delta_ms': 0.0,
            'lane': 4,
            'width': 8,
          }
        ],
      });
      snap = session.step(nowMs: 3000, sliderMask32: 0, airMask6: 0x0F, airMotion: 1);
      expect(snap.completedNoteIds.contains(102), isFalse);
      expect(snap.activeNoteIds.contains(102), isTrue);

      // 6. Native Flick #103 authentic 2-point gating: Point 1 (single lane 11 at 3990ms) is
      //    isolated from Rust and held back; Point 2 (slide to lane 12 at 4000ms) emits
      //    authentic JC with deltaMs >= 0.0 and reconciles score/combo cleanly!
      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 3990.0,
        'score': 252500,
        'combo': 2,
        'max_combo': 2,
        'gauge_value': 30.0,
        'events': [],
      });
      snap = session.step(nowMs: 3990, sliderMask32: laneBit32(11), airMask6: 0, airMotion: 0);
      expect(fakeLoader.lastSliderMask32, 0); // Isolated from Rust
      expect(snap.completedNoteIds.contains(103), isFalse);
      expect(snap.recentEvents, isEmpty);

      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 4000.0,
        'score': 252500,
        'combo': 2,
        'max_combo': 2,
        'gauge_value': 30.0,
        'events': [],
      });
      snap = session.step(nowMs: 4000, sliderMask32: laneBit32(12), airMask6: 0, airMotion: 0);
      expect(snap.completedNoteIds.contains(103), isTrue);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
      expect(snap.recentEvents.single.deltaMs, 0.0);
      expect(snap.combo, 3);
      expect(snap.score, 378750);

      // 7. Native Flick tap-only fallback: if Point 1 touched without ever swiping
      //    to a 2nd lane, stays latched inside window then resolves to LATE ATTACK at timeout!
      final flickOnlyChart = CompiledChart(
        musicId: 778,
        diffIdx: 3,
        title: 'Native Flick Tap-Only',
        artist: 'Rust Core',
        constant: 12.0,
        durationMs: 3000,
        totalComboWeight: 1,
        bpmEvents: const [],
        speedEvents: const [],
        notes: const [
          ChartNote(id: 201, type: NoteType.flick, lane: 6, width: 4, timeMs: 1000, isFlick: true),
        ],
      );
      final flickSession = ChartAwareNativeJudgeSession(
        loader: fakeLoader,
        sessionHandle: 100,
        chart: flickOnlyChart,
      );
      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 1000.0, 'score': 0, 'combo': 0, 'max_combo': 0, 'gauge_value': 0.0, 'events': [],
      });
      var tapOnlySnap = flickSession.step(nowMs: 1000, sliderMask32: laneBit32(7), airMask6: 0, airMotion: 0);
      expect(fakeLoader.lastSliderMask32, 0); // Point 1 isolated from Rust
      expect(tapOnlySnap.recentEvents, isEmpty);

      // Even if Rust mistakenly emits a premature FAST or timeout event, it is suppressed!
      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 1175.0, 'score': 0, 'combo': 0, 'max_combo': 0, 'gauge_value': 0.0,
        'events': [
          {'note_id': 201, 'kind': 'flick', 'grade': 'miss', 'delta_ms': 175.0, 'lane': 6, 'width': 4}
        ],
      });
      tapOnlySnap = flickSession.step(nowMs: 1175, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(tapOnlySnap.recentEvents.single.kind, JudgeKind.attack);
      expect(tapOnlySnap.recentEvents.single.deltaMs, greaterThan(16.67));
      expect(tapOnlySnap.recentEvents.single.isLate, isTrue);
      expect(tapOnlySnap.lateCount, 1);
      expect(tapOnlySnap.fastCount, 0);
      expect(tapOnlySnap.attack, 1);
      expect(tapOnlySnap.miss, 0);
      expect(tapOnlySnap.score, 500000);
      flickSession.dispose();

      session.dispose();
    });
  });

  group('Real E:/Game/mate Read-Only Integration (conditional)', () {
    final mateExists = Directory(r'E:\Game\mate\data\A000').existsSync();

    test('mounts full real E:/Game/mate catalog, parses real .c2s, decodes real .dds, and reads segatools.ini', () async {
      if (!mateExists) return;

      final bridge = HybridChuniEngineBridge(
        nativeLoader: NativeFfiLoader(autoLoad: false),
      );
      final info = await bridge.mount(mateRoot: r'E:\Game\mate');

      expect(info.gameName, 'CHUNITHM');
      expect(info.verMajor, greaterThanOrEqualTo(2));
      expect(info.totalSongs, greaterThanOrEqualTo(1699));

      // Verify music0003 (B.B.K.K.B.K.K.) metadata & decimal constants
      final found = await bridge.queryCatalog(search: 'B.B.K.K.B.K.K.');
      expect(found, isNotEmpty);
      final bbkk = found.firstWhere((s) => s.musicId == 3);
      expect(bbkk.artist, 'nora2r');
      expect(bbkk.enableUltima, isTrue);
      expect(bbkk.fumenFor(3)!.constant, closeTo(12.5, 0.01));
      expect(bbkk.fumenFor(4)!.constant, closeTo(13.7, 0.01));

      // Load real MASTER .c2s and verify first note timing matches T_FIRST_MSEC (~7058ms)
      final chart = await bridge.loadChart(3, 3);
      expect(chart.notes.length, greaterThan(400));
      expect(chart.notes.first.timeMs, closeTo(7058.8, 5.0));

      // Decode real 300x300 DXT1 jacket .dds
      final jacket = await bridge.decodeImage(bbkk.jacketRelPath);
      expect(jacket, isNotNull);
      expect(jacket!.width, 300);
      expect(jacket.height, 300);
      expect(jacket.pixels.length, 300 * 300 * 4);

      // Verify mateRoot/data relative .dds path resolution (Incremental Req #1)
      if (File(r'E:\Game\mate\data\dds\chu_notes_fieldjoint_v10.dds').existsSync()) {
        final noteTex = await bridge.decodeImage('data/dds/chu_notes_fieldjoint_v10.dds');
        expect(noteTex, isNotNull);
        expect(noteTex!.width, greaterThan(0));
        expect(noteTex.height, greaterThan(0));
      }
      if (File(r'E:\Game\mate\data\A000\stage\stage000001\CHU_UI_Stage_00001.dds').existsSync()) {
        final stageTex = await bridge.decodeImage('data/A000/stage/stage000001/CHU_UI_Stage_00001.dds');
        expect(stageTex, isNotNull);
        expect(stageTex!.width, greaterThan(0));
      }

      // Parse real plaintext segatools.ini
      final segaPath = r'E:\Game\mate\bin\segatools.ini';
      if (File(segaPath).existsSync()) {
        final cfg = await bridge.loadSegatools(segaPath);
        expect(cfg.keychipId, isNotEmpty);
        expect(cfg.monitor120fps, isTrue);
      }

      bridge.dispose();
    });

    test('loads real native FFI chuni_core.dll (M1) with 100% lossless JSON parsing', () async {
      final dllExists = File(r'E:\ChuniPort\dist\win-x64\chuni_core.dll').existsSync();
      if (!Platform.isWindows || !dllExists || !mateExists) return;

      final bridge = HybridChuniEngineBridge();
      expect(bridge.isUsingNativeFfi, isTrue);
      expect(bridge.loadedNativeSymbols.length, 17);

      // 1. Mount real E:/Game/mate via native chuni_vfs_mount
      final info = await bridge.mount(mateRoot: r'E:\Game\mate');
      expect(bridge.hasNativeVfsHandle, isTrue);
      expect(info.engineBackend, EngineBackendKind.nativeFfi);
      expect(info.gameName, 'CHUNITHM');
      expect(info.verMajor, 2);
      expect(info.verMinor, 50);
      expect(info.verRelease, greaterThanOrEqualTo(1));
      expect(info.totalSongs, greaterThanOrEqualTo(2000)); // A000 (1699) + A001 + A900 = 2245
      expect(info.layers.length, greaterThanOrEqualTo(3));

      // 2. Catalog query via native chuni_catalog_query
      final songs = await bridge.queryCatalog(search: 'B.B.K.K.B.K.K.');
      expect(songs, isNotEmpty);
      final bbkk = songs.firstWhere((s) => s.musicId == 3);
      expect(bbkk.title, 'B.B.K.K.B.K.K.');
      expect(bbkk.artist, 'nora2r');
      expect(bbkk.genre, 'VARIETY');
      expect(bbkk.jacketRelPath, 'music/music0003/CHU_UI_Jacket_0003.dds');
      expect(bbkk.enableUltima, isTrue);
      expect(bbkk.fumenFor(3)!.constant, closeTo(12.5, 0.01));
      expect(bbkk.fumenFor(4)!.constant, closeTo(13.7, 0.01));

      // Verify minConst + genre filtering
      final highSongs = await bridge.queryCatalog(minConst: 15.0, genre: 'ORIGINAL');
      expect(highSongs, isNotEmpty);
      expect(highSongs.every((s) => s.genre == 'ORIGINAL'), isTrue);

      // 3. Chart load via native chuni_chart_load (music 3 MASTER + music 7 MASTER with Soflan)
      final chart3 = await bridge.loadChart(3, 3);
      expect(chart3.musicId, 3);
      expect(chart3.diffIdx, 3);
      expect(chart3.title, 'B.B.K.K.B.K.K.');
      expect(chart3.artist, 'nora2r');
      expect(chart3.constant, closeTo(12.5, 0.01));
      expect(chart3.baseBpm, closeTo(170.0, 0.1));
      expect(chart3.totalComboWeight, greaterThan(900));
      expect(chart3.notes.length, greaterThan(600));
      expect(chart3.notes.first.timeMs, closeTo(7058.8, 5.0));
      expect(chart3.notes.any((n) => n.type == NoteType.exTap), isTrue);
      expect(chart3.notes.any((n) => n.type == NoteType.hold), isTrue);
      expect(chart3.notes.any((n) => n.type == NoteType.slide || n.type == NoteType.slideCurve), isTrue);
      expect(chart3.notes.any((n) => n.type == NoteType.flick), isTrue);
      expect(chart3.notes.any((n) => n.type == NoteType.airUp), isTrue);
      expect(chart3.notes.any((n) => n.type == NoteType.airHold), isTrue);

      final chart7 = await bridge.loadChart(7, 3);
      expect(chart7.speedEvents, isNotEmpty);

      // 4. Judge session via native chuni_session_* (verify ChartAwareNativeJudgeSession + Hold/Slide persistence)
      final session = await bridge.createSession(chart3);
      expect(session, isA<NativeChuniJudgeSession>());
      expect(session, isA<ChartAwareNativeJudgeSession>());
      final snap = session.step(nowMs: 7058.8, sliderMask32: 0x00FF, airMask6: 0, airMotion: 0);
      expect(snap.score, greaterThan(0));
      expect(snap.combo, greaterThanOrEqualTo(1));
      expect(snap.justiceCritical, greaterThanOrEqualTo(1));
      expect(snap.recentEvents, isNotEmpty);
      expect(snap.recentEvents.first.kind, JudgeKind.justiceCritical);

      // Verify a real Hold note in B.B.K.K.B.K.K. MASTER stays visible (NOT completed, IS active)
      // after head-hit until its endTimeMs!
      final firstHold = chart3.notes.firstWhere(
        (n) => n.type == NoteType.hold && n.effectiveEndMs > n.timeMs + 200.0,
      );
      final holdLaneMask = 1 << (firstHold.lane * 2);
      session.step(nowMs: firstHold.timeMs - 20.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      final holdHeadSnap = session.step(
        nowMs: firstHold.timeMs,
        sliderMask32: holdLaneMask,
        airMask6: 0,
        airMotion: 0,
      );
      expect(holdHeadSnap.completedNoteIds.contains(firstHold.id), isFalse);
      expect(holdHeadSnap.activeNoteIds.contains(firstHold.id), isTrue);
      final holdMidSnap = session.step(
        nowMs: (firstHold.timeMs + firstHold.effectiveEndMs) * 0.5,
        sliderMask32: holdLaneMask,
        airMask6: 0,
        airMotion: 0,
      );
      expect(holdMidSnap.completedNoteIds.contains(firstHold.id), isFalse);
      expect(holdMidSnap.activeNoteIds.contains(firstHold.id), isTrue);

      final res = session.finish(song: bbkk, chart: chart3);
      expect(res.musicId, 3);
      expect(res.score, greaterThanOrEqualTo(snap.score));
      expect(res.totalNotes, chart3.totalComboWeight);
      expect(res.justiceCritical, greaterThanOrEqualTo(1));
      session.dispose();

      // 5. Image decode via native chuni_media_decode_image (jacket + stripped stage) + fallback (data/dds/...)
      final jacket = await bridge.decodeImage(bbkk.jacketRelPath);
      expect(jacket, isNotNull);
      expect(jacket!.width, 300);
      expect(jacket.height, 300);
      expect(jacket.pixels.length, 300 * 300 * 4);

      if (File(r'E:\Game\mate\data\A000\stage\stage027901\CHU_UI_Stage_27901.dds').existsSync()) {
        final stageImg = await bridge.decodeImage('data/A000/stage/stage027901/CHU_UI_Stage_27901.dds');
        expect(stageImg, isNotNull);
        expect(stageImg!.width, 960);
        expect(stageImg.height, 450);
      }

      if (File(r'E:\Game\mate\data\dds\chu_notes_fieldjoint_v10.dds').existsSync()) {
        final noteTex = await bridge.decodeImage('data/dds/chu_notes_fieldjoint_v10.dds');
        expect(noteTex, isNotNull);
        expect(noteTex!.width, greaterThan(0));
      }

      // 6. Real M3 audio transcode (BGM cue_id=3 & SFX negative cue_id=-1) -> valid RIFF/WAVE
      final tmpAudioDir = await Directory.systemTemp.createTemp('chuni_m3_audio_test_');
      try {
        final bgmWav = p.join(tmpAudioDir.path, 'bgm_3.wav');
        final bgmOut = await bridge.transcodeAudioToWav(3, bgmWav);
        expect(bgmOut, bgmWav);
        final bgmFile = File(bgmWav);
        expect(await bgmFile.exists(), isTrue);
        expect(await bgmFile.length(), greaterThan(1024 * 1024));
        final bgmHead = await bgmFile.openRead(0, 12).fold<List<int>>([], (a, b) => a..addAll(b));
        expect(String.fromCharCodes(bgmHead.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(bgmHead.sublist(8, 12)), 'WAVE');

        final sfxWav = p.join(tmpAudioDir.path, 'sfx_0.wav');
        final sfxOut = await bridge.transcodeSfxAudioToWav(NativeFfiLoader.sfxCueTapAnswer, sfxWav);
        expect(sfxOut, sfxWav);
        final sfxFile = File(sfxWav);
        expect(await sfxFile.exists(), isTrue);
        expect(await sfxFile.length(), greaterThan(10000));
        final sfxHead = await sfxFile.openRead(0, 12).fold<List<int>>([], (a, b) => a..addAll(b));
        expect(String.fromCharCodes(sfxHead.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(sfxHead.sublist(8, 12)), 'WAVE');

        // 7. Segatools via native chuni_net_load_segatools + chuni_net_request (get_offline_status)
        final segaPath = r'E:\Game\mate\bin\segatools.ini';
        if (File(segaPath).existsSync()) {
          final cfg = await bridge.loadSegatools(segaPath);
          expect(cfg.dnsDefault, isNotEmpty);
          expect(cfg.aimeDbHost, isNotEmpty);
          expect(cfg.keychipId, startsWith('A'));
          expect(cfg.monitor120fps, isTrue);
          expect(cfg.amfsPath, 'amfs');
          expect(cfg.optionPath, 'option');
          expect(cfg.felicaIdm.length, 16);

          final netStatus = await bridge.netRequest(
            cfg,
            'get_offline_status',
            {'offline_db_path': p.join(tmpAudioDir.path, 'offline.sqlite')},
          );
          expect(netStatus['ok'], isTrue);
        }
      } finally {
        await tmpAudioDir.delete(recursive: true);
      }

      bridge.dispose();
    });
  });

  group('Audit P0-1..P0-10 & P1-1..P1-8 Authentic CHUNITHM X-VERSE Verification', () {
    int laneBit32(int lane) => 1 << (lane * 2);

    test('P0-1: 32-cell spatial matrix maps 16 lanes x 2 vertical rows (both rows active)', () {
      // Exact span: lanes 4..7 both rows -> bits 8..15 = 0x0000FF00
      expect(ChartAwareNativeJudgeSession.laneMask32(4.0, 4.0, 0), 0x0000FF00);
      // tol = 1 (pad = 0.5): lanes 3..8 both rows -> bits 6..17 = 0x0003FFC0
      expect(ChartAwareNativeJudgeSession.laneMask32(4.0, 4.0, 1), 0x0003FFC0);
      // Fractional moving slide (lane = 4.5, width = 2.0): lanes 4, 5, 6 both rows -> bits 8..13 = 0x00003F00
      expect(ChartAwareNativeJudgeSession.laneMask32(4.5, 2.0, 0), 0x00003F00);
      // Left-edge clamp: lane = 0, width = 2, tol = 1 -> lanes 0, 1, 2 both rows -> 0x0000003F
      expect(ChartAwareNativeJudgeSession.laneMask32(0.0, 2.0, 1), 0x0000003F);
    });

    test('P0-2: JudgeTimingConfig.fromIni removes +33.33ms mMs inflation and createSession wires JudgeConfig JSON into FFI', () async {
      const sampleIni = '''
[TAP.EASY]
LATE_JCR = 2.0
LATE_JUS = 4.0
LATE_ATK = 6.0
LATE_MIS = 6.0
[EXT.EASY]
LATE_JCR = 6.0
[KEEP]
OFFSET = -0.5
KEEP_JCR = 3.0
KEEP_JUS = 6.0
KEEP_ATK = 9.0
[AIRHOLD]
OFFSET = -0.5
KEEP_JCR = 12.0
KEEP_JUS = 24.0
KEEP_ATK = 36.0
[AIR.TAPUP]
LOG = 6
FAST_JUS = -5.0
FAST_ATK = -10.0
LATE_JCR = 9.0
LATE_JUS = 14.0
LATE_ATK = 19.0
[AIR.FLICKUP]
LATE_JCR = 12.0
LATE_JUS = 17.0
LATE_ATK = 22.0
[AIR.TAPDOWN]
LATE_JCR = 6.0
LATE_JUS = 11.0
LATE_ATK = 16.0
[AIR.LADDER]
LATE_JCR = 16.0
[MINE]
IN = -2.1
OUT = 1.0
[MINE]
CUT = 0
LATE_MIS = 0.0
''';
      final cfg = JudgeTimingConfig.fromIni(sampleIni);
      expect(cfg.jcMs, closeTo(33.3333, 0.01));
      expect(cfg.jMs, closeTo(66.6667, 0.01));
      expect(cfg.aMs, closeTo(100.0, 0.01));
      expect(cfg.mMs, closeTo(100.0, 0.01)); // No +33.33ms zombie gap!
      expect(cfg.keepOffsetMs, closeTo(-8.3333, 0.01));
      expect(cfg.keepJcMs, closeTo(50.0, 0.01));
      expect(cfg.keepJMs, closeTo(100.0, 0.01));
      expect(cfg.keepAMs, closeTo(150.0, 0.01));
      expect(cfg.airHoldJcMs, closeTo(200.0, 0.01));
      expect(cfg.airHoldJMs, closeTo(400.0, 0.01));
      expect(cfg.airHoldAMs, closeTo(600.0, 0.01));
      expect(cfg.airUpLateJcMs, closeTo(150.0, 0.01));
      expect(cfg.airFlickUpLateJcMs, closeTo(200.0, 0.01));
      expect(cfg.airLadderMs, closeTo(266.6667, 0.01));
      expect(cfg.mineBeforeMs, closeTo(35.0, 0.01));
      expect(cfg.mineAfterMs, closeTo(16.6667, 0.01));

      // Verify HybridChuniEngineBridge.createSession NEVER passes null judgeConfig!
      final fakeLoader = _FakeNativeStepLoader(enableSessionCreate: true);
      final bridge = HybridChuniEngineBridge(nativeLoader: fakeLoader);
      const chart = CompiledChart(
        musicId: 5001,
        diffIdx: 3,
        title: 'FFI Config Wire Test',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 2000,
        totalComboWeight: 1,
        bpmEvents: [],
        speedEvents: [],
        notes: [ChartNote(id: 1, type: NoteType.tap, lane: 4, width: 4, timeMs: 1000)],
      );
      final sess = await bridge.createSession(chart);
      expect(fakeLoader.sessionCreateCalls, 1);
      expect(fakeLoader.lastJudgeConfig, isNotNull);
      final tapMap = fakeLoader.lastJudgeConfig!['tap'] as Map<String, dynamic>;
      expect((tapMap['justice_critical'] as num).toDouble(), closeTo(33.3333, 0.01));
      expect((tapMap['miss'] as num).toDouble(), closeTo(100.0, 0.01));
      final holdMap = fakeLoader.lastJudgeConfig!['hold'] as Map<String, dynamic>;
      expect((holdMap['justice_critical'] as num).toDouble(), closeTo(50.0, 0.01));
      expect((holdMap['attack'] as num).toDouble(), closeTo(150.0, 0.01));
      final mineMap = fakeLoader.lastJudgeConfig!['mine'] as Map<String, dynamic>;
      expect((mineMap['justice_critical'] as num).toDouble(), closeTo(35.0, 0.01));
      expect((mineMap['miss'] as num).toDouble(), closeTo(16.6667, 0.01));
      expect(fakeLoader.lastJudgeConfig!['lane_tolerance_half_units'], 0);
      sess.dispose();
      bridge.dispose();
    });

    test('P0-3: Flick +40ms JC has 0 lateCount, early-lift -> FAST J, and Tap+Flick overlap does not leak unrelated rising bits', () {
      const flickChart = CompiledChart(
        musicId: 5002,
        diffIdx: 3,
        title: 'Flick JHV & Early Lift',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 4000,
        totalComboWeight: 2,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.flick, lane: 4, width: 4, timeMs: 1000.0, isFlick: true),
          ChartNote(id: 2, type: NoteType.flick, lane: 4, width: 4, timeMs: 2000.0, isFlick: true),
        ],
      );
      final session = DartJudgeSession(chart: flickChart);
      // Flick #1: +40ms (<= 83.33ms LATE_JHV) -> JC with lateCount == 0!
      session.step(nowMs: 1000, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      var snap = session.step(nowMs: 1040, sliderMask32: laneBit32(6), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
      expect(snap.recentEvents.single.deltaMs, 0.0);
      expect(snap.lateCount, 0);
      expect(snap.fastCount, 0);

      // Flick #2: early swipe at -120ms (1880ms) then lift at -100ms (1900ms < -83.33ms) -> FAST JUSTICE!
      session.step(nowMs: 1860, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      snap = session.step(nowMs: 1880, sliderMask32: laneBit32(6), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents, isEmpty); // Held early slash waits to see if it reaches -83.33ms
      snap = session.step(nowMs: 1900, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.justice);
      expect(snap.recentEvents.single.deltaMs, lessThan(-83.33));
      expect(snap.fastCount, 1);

      // Per-lane Flick isolation on ChartAwareNativeJudgeSession when Tap is outside [-aMs, +aMs]
      final fakeLoader = _FakeNativeStepLoader();
      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 860.0, 'score': 0, 'combo': 0, 'max_combo': 0, 'gauge_value': 0.0, 'events': const [],
      });
      const overlapChart = CompiledChart(
        musicId: 5003,
        diffIdx: 3,
        title: 'Flick Overlap Isolation',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 2000,
        totalComboWeight: 2,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.flick, lane: 4, width: 4, timeMs: 950.0, isFlick: true),
          ChartNote(id: 2, type: NoteType.tap, lane: 4, width: 4, timeMs: 1000.0),
        ],
      );
      final nativeSess = ChartAwareNativeJudgeSession(
        loader: fakeLoader,
        sessionHandle: 10,
        chart: overlapChart,
      );
      // At t=860ms (-140ms for Tap, outside Tap's [-100, +100]ms window; -90ms for Flick):
      // Flick lanes MUST still be isolated from Rust so Rust FlickHead never steals!
      nativeSess.step(nowMs: 860.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(fakeLoader.lastSliderMask32, 0);
      nativeSess.dispose();
    });

    test('P0-4: [KEEP] (50/100/150ms) and [AIRHOLD] (200/400/600ms) emit all 4 tiers (JC/J/A/M) with late re-catch and 0 FAST/LATE', () {
      // Ground Hold with 4 ticks to test JC (<=50ms), J (50..100ms), A (100..150ms), M (>150ms)
      const holdChart = CompiledChart(
        musicId: 5004,
        diffIdx: 3,
        title: '4-Tier KEEP Hold',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 6000,
        totalComboWeight: 5,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(
            id: 1,
            type: NoteType.hold,
            lane: 4,
            width: 4,
            timeMs: 1000.0,
            endTimeMs: 5000.0,
            tickTimesMs: [2000.0, 3000.0, 4000.0, 5000.0],
          ),
        ],
      );
      final s = DartJudgeSession(chart: holdChart);
      // Hit head at 1000ms
      s.step(nowMs: 1000.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);

      // Tick 1 (2000ms, eff=1991.67ms): released at 1960ms (31.67ms <= 50ms) -> JC!
      s.step(nowMs: 1960.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      var snap = s.step(nowMs: 2000.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

      // Tick 2 (3000ms, eff=2991.67ms): unheld at tick, late re-catch at 3070ms (78.33ms in 50..100ms) -> JUSTICE!
      snap = s.step(nowMs: 3000.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.recentEvents, isEmpty); // Waits for late re-catch!
      snap = s.step(nowMs: 3070.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.justice);

      // Tick 3 (4000ms, eff=3991.67ms): released at 3870ms (121.67ms in 100..150ms), never re-caught -> ATTACK at timeout!
      s.step(nowMs: 3870.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      snap = s.step(nowMs: 4160.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.attack);

      // Tick 4 (5000ms, eff=4991.67ms): unheld > 150ms -> MISS at timeout!
      snap = s.step(nowMs: 5160.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.miss);

      // Zero FAST/LATE across all 4 sustain ticks!
      expect(snap.fastCount, 0);
      expect(snap.lateCount, 0);

      // AirHold 4-tier [AIRHOLD] (200 / 400 / 600 ms)
      const airHoldChart = CompiledChart(
        musicId: 5005,
        diffIdx: 3,
        title: '4-Tier AIRHOLD',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 8000,
        totalComboWeight: 4,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(
            id: 1,
            type: NoteType.airHold,
            lane: 4,
            width: 8,
            timeMs: 1000.0,
            endTimeMs: 6500.0,
            omitHeadJudge: true,
            airDirection: AirDirection.up,
            tickTimesMs: [2000.0, 3500.0, 5000.0, 6500.0],
          ),
        ],
      );
      final as = DartJudgeSession(chart: airHoldChart);
      as.step(nowMs: 1000.0, sliderMask32: 0, airMask6: 0x0F, airMotion: 0);
      // Tick 1 (2000, eff=1991.67): held at 1820 (171.67 <= 200ms) -> JC
      as.step(nowMs: 1820.0, sliderMask32: 0, airMask6: 0x0F, airMotion: 0);
      var aSnap = as.step(nowMs: 2000.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(aSnap.recentEvents.single.kind, JudgeKind.justiceCritical);
      // Tick 2 (3500, eff=3491.67): late re-catch at 3800 (308.33 in 200..400ms) -> JUSTICE
      aSnap = as.step(nowMs: 3800.0, sliderMask32: 0, airMask6: 0x0F, airMotion: 0);
      expect(aSnap.recentEvents.single.kind, JudgeKind.justice);
      // Tick 3 (5000, eff=4991.67): late re-catch at 5500 (508.33 in 400..600ms) -> ATTACK
      aSnap = as.step(nowMs: 5500.0, sliderMask32: 0, airMask6: 0x0F, airMotion: 0);
      expect(aSnap.recentEvents.single.kind, JudgeKind.attack);
      // Tick 4 (6500, eff=6491.67): last held at 5500 (991.67 > 600ms) -> MISS past 7091.67!
      as.step(nowMs: 5510.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      aSnap = as.step(nowMs: 7120.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(aSnap.recentEvents.single.kind, JudgeKind.miss);
      expect(aSnap.fastCount, 0);
      expect(aSnap.lateCount, 0);
    });

    test('P0-5: ExHold (HXD) & ExSlide (SXD/SXC) heads emit JC with 0 deltaMs and 0 FAST/LATE', () {
      const chart = CompiledChart(
        musicId: 5006,
        diffIdx: 3,
        title: 'ExHold & ExSlide Head',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 4000,
        totalComboWeight: 2,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.hold, lane: 2, width: 4, timeMs: 1000.0, endTimeMs: 1200.0, isEx: true),
          ChartNote(id: 2, type: NoteType.slide, lane: 8, width: 4, timeMs: 2000.0, endTimeMs: 2200.0, isEx: true),
        ],
      );
      final s = DartJudgeSession(chart: chart);
      // ExHold head hit -80ms early -> JC, deltaMs == 0.0, fastCount == 0!
      var snap = s.step(nowMs: 920.0, sliderMask32: laneBit32(3), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
      expect(snap.recentEvents.single.deltaMs, 0.0);
      expect(snap.fastCount, 0);
      expect(snap.lateCount, 0);

      // ExSlide head hit +80ms late -> JC, deltaMs == 0.0, lateCount == 0!
      s.step(nowMs: 1300.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      snap = s.step(nowMs: 2080.0, sliderMask32: laneBit32(9), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
      expect(snap.recentEvents.single.deltaMs, 0.0);
      expect(snap.fastCount, 0);
      expect(snap.lateCount, 0);
    });

    test('P0-6 & P1-8: C2sParser fixed 384-grid, CLK_DEF ignored, PROGJUDGE octave folding, Hold/Slide/AirHold tick rules, real 0003_00.c2s == 333 units', () {
      expect(C2sParser.computeProgjudgeStepTicks(120.0, 240.0, 0.999, 384), 48);
      expect(C2sParser.computeProgjudgeStepTicks(170.0, 240.0, 0.999, 384), 48);
      expect(C2sParser.computeProgjudgeStepTicks(240.0, 240.0, 0.999, 384), 96);
      expect(C2sParser.computeProgjudgeStepTicks(500.0, 240.0, 0.999, 384), 192);

      const c2s = '''
RESOLUTION\t384
CLK_DEF\t192
BPM_DEF\t120.0
PROGJUDGE_BPM\t240.0
PROGJUDGE_AER\t0.999
BPM\t0\t0\t120.0
MET\t1\t0\t4\t3
HLD\t2\t0\t0\t4\t192
SLD\t3\t0\t0\t4\t192\t4\t4
SLD\t4\t0\t0\t4\t192\t4\t4
AIR\t4\t192\t4\t4\tSLD
AHD\t5\t0\t4\t4\tTAP\t192
''';
      final chart = C2sParser.parse(c2s);
      expect(chart.resolution, 384); // CLK_DEF 192 MUST NOT overwrite resolution!
      final hld = chart.notes.firstWhere((n) => n.type == NoteType.hold);
      expect(hld.timeMs, closeTo(4000.0, 0.01)); // Measure 2 = 768 ticks = 4000ms (fixed 384 grid!)
      expect(hld.tickTimesMs.length, 3); // 48, 96, 144 (NO tail tick at 192!)

      final slides = chart.notes.where((n) => n.type == NoteType.slide).toList();
      expect(slides.length, 2);
      // Slide #1 (no attached AIR/FLK at tail) -> includes tail tick: 48, 96, 144, 192 (4 ticks)
      expect(slides[0].tickTimesMs.length, 4);
      // Slide #2 (AIR attached at 4:192 on lanes 4..7) -> suppresses tail tick: 48, 96, 144 (3 ticks)
      expect(slides[1].tickTimesMs.length, 3);

      // AirHold (AHD 5:0 len 192): omitHeadJudge == true, 3 interior ticks + 1 auto tail AAC!
      final ahd = chart.notes.firstWhere((n) => n.type == NoteType.airHold);
      expect(ahd.omitHeadJudge, isTrue);
      expect(ahd.tickTimesMs.length, 3);
      final tailAac = chart.notes.where((n) => n.type == NoteType.airAction && n.parentNoteId == ahd.id).toList();
      expect(tailAac.length, 1);
      expect(tailAac.single.timeMs, closeTo(ahd.effectiveEndMs, 0.01));

      // Verify exact official T_JUDGE_ALL = 333 on real E:/Game/mate 0003_00.c2s if present
      final f0003 = File(r'E:\Game\mate\data\A000\music\music0003\0003_00.c2s');
      if (f0003.existsSync()) {
        final realChart = C2sParser.parse(f0003.readAsStringSync());
        expect(realChart.totalComboWeight, 333);
        expect(DartJudgeSession(chart: realChart).totalUnits, 333);
      }
    });

    test('P0-7: Motionless raised hand NEVER auto-hits AirDown/AirAction; AirHold head emits JC / J / A', () {
      const chart = CompiledChart(
        musicId: 5007,
        diffIdx: 3,
        title: 'AirDown/AirAction Motion & AirHold Head',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 5000,
        totalComboWeight: 3,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.airDown, lane: 4, width: 4, timeMs: 1000.0, airDirection: AirDirection.down),
          ChartNote(id: 2, type: NoteType.airAction, lane: 4, width: 4, timeMs: 2000.0, airDirection: AirDirection.up),
          ChartNote(id: 3, type: NoteType.airHold, lane: 4, width: 4, timeMs: 3000.0, endTimeMs: 3000.0, airDirection: AirDirection.up),
        ],
      );
      final s = DartJudgeSession(chart: chart);
      // Raise hand BEFORE AirDown window and keep it completely motionless (`airMask6 = 0x3F, airMotion = 0`)
      s.step(nowMs: 500.0, sliderMask32: 0, airMask6: 0x3F, airMotion: 0);
      var snap = s.step(nowMs: 1000.0, sliderMask32: 0, airMask6: 0x3F, airMotion: 0);
      expect(snap.recentEvents, isEmpty); // Must NOT auto-hit AirDown!
      snap = s.step(nowMs: 1300.0, sliderMask32: 0, airMask6: 0x3F, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.miss); // Timed out to MISS!

      // Still motionless at AirAction (2000ms) -> must NOT auto-hit!
      snap = s.step(nowMs: 2000.0, sliderMask32: 0, airMask6: 0x3F, airMotion: 0);
      expect(snap.recentEvents, isEmpty);
      snap = s.step(nowMs: 2300.0, sliderMask32: 0, airMask6: 0x3F, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.miss);

      // AirHold head at +220ms (> 183.33ms airJMs, <= 266.67ms airAMs) -> ATTACK!
      s.step(nowMs: 2600.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      snap = s.step(nowMs: 3220.0, sliderMask32: 0, airMask6: 0x0F, airMotion: 1);
      expect(snap.recentEvents.single.kind, JudgeKind.attack);
    });

    test('P0-8: Decorative ALD (density==0) contributes 0 judge units; playable ALD (density>0) emits JC/MISS ticks', () {
      const c2s = '''
RESOLUTION\t384
BPM_DEF\t120.0
BPM\t0\t0\t120.0
TAP\t1\t0\t0\t4
ALD\t1\t96\t0\t16\t0\t5.0\t192\t0\t16\t5.0
ALD\t2\t0\t4\t8\t96\t5.0\t192\t4\t8\t5.0
''';
      final chart = C2sParser.parse(c2s);
      // 1 TAP + 0 (decorative ALD density=0) + 3 (playable ALD density=96 over 192 ticks: 0, 96, 192) = 4 units!
      expect(chart.totalComboWeight, 4);
      final dartSess = DartJudgeSession(chart: chart);
      expect(dartSess.totalUnits, 4);

      // AutoPlay must emit exactly 4 JC units and 1,010,000 (0 for decorative ALD!)
      final autoSess = DartJudgeSession(
        chart: chart,
        config: const JudgeTimingConfig(autoPlay: true),
      );
      for (double t = 0; t <= chart.durationMs; t += 16.0) {
        autoSess.step(nowMs: t, sliderMask32: 0, airMask6: 0, airMotion: 0);
      }
      final res = autoSess.finish(song: null, chart: chart);
      expect(res.totalNotes, 4);
      expect(res.justiceCritical, 4);
      expect(res.score, 1010000);

      // Verify encodeChartForNativeSession preserves air_crush / ALD & empty judge_ticks_ms for decorative ALD!
      final encoded = jsonDecode(HybridChuniEngineBridge.encodeChartForNativeSession(chart))
          as Map<String, dynamic>;
      final encodedNotes = (encoded['notes'] as List).cast<Map<String, dynamic>>();
      final crushNotes = encodedNotes.where((n) => n['kind'] == 'air_crush').toList();
      expect(crushNotes.length, 2);
      expect(crushNotes[0]['raw_opcode'], 'ALD');
      expect((crushNotes[0]['judge_ticks_ms'] as List), isEmpty);
      expect((crushNotes[1]['judge_ticks_ms'] as List).length, 3);
    });

    test('P0-9: Damage/Mine (MNE) counts as +1 judge unit (avoided -> JC +1 combo; touched in [-35, +16.67]ms -> MISS)', () {
      final chart = C2sParser.parse('''
RESOLUTION\t384
BPM_DEF\t120.0
BPM\t0\t0\t120.0
TAP\t1\t0\t0\t4
MNE\t1\t192\t8\t4
''');
      expect(chart.totalComboWeight, 2); // 1 TAP + 1 MNE!
      final s = DartJudgeSession(chart: chart);
      expect(s.totalUnits, 2);

      // Hit TAP at 2000ms -> JC
      s.step(nowMs: 2000.0, sliderMask32: laneBit32(1), airMask6: 0, airMotion: 0);
      // Touch mine lane at -40ms (2960ms) -> outside -35.0ms, SAFE!
      var snap = s.step(nowMs: 2960.0, sliderMask32: laneBit32(9), airMask6: 0, airMotion: 0);
      expect(snap.miss, 0);
      // Release before -35.0ms and pass +16.67ms (3020ms) -> avoided Mine awards JC (+1 unit, +1 combo, 1,010,000)!
      snap = s.step(nowMs: 3020.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
      expect(snap.justiceCritical, 2);
      expect(snap.combo, 2);
      expect(snap.score, 1010000);
      final res = s.finish(song: null, chart: chart);
      expect(res.isAllJustice, isTrue);
      expect(res.isFullCombo, isTrue);
    });

    test('P0-10: Exact integer floor score GV-6 (332 JC + 1 J on N=333 == 1,009,969, NOT 1,009,970)', () {
      final notes = List<ChartNote>.generate(
        333,
        (i) => ChartNote(id: i + 1, type: NoteType.tap, lane: 4, width: 4, timeMs: 1000.0 + i * 200.0),
      );
      final chart = CompiledChart(
        musicId: 5010,
        diffIdx: 3,
        title: 'GV-6 Floor Score',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 70000,
        totalComboWeight: 333,
        bpmEvents: const [],
        speedEvents: const [],
        notes: notes,
      );
      final s = DartJudgeSession(chart: chart);
      // Hit note #1 at +45ms -> JUSTICE; notes #2..333 at 0ms -> JC
      s.step(nowMs: 1045.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      s.step(nowMs: 1100.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      for (int i = 1; i < 333; i++) {
        final t = 1000.0 + i * 200.0;
        s.step(nowMs: t, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
        s.step(nowMs: t + 50.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      }
      final res = s.finish(song: null, chart: chart);
      expect(res.justiceCritical, 332);
      expect(res.justice, 1);
      expect(res.score, 1009969); // Floor((332*101 + 100)*10000 / 333) == 1009969!
    });

    test('P1-1: Authentic CUT=1 + MINIMALIZE=1 + FAST_FIX=-33.33ms on HoldHead & SlideHead (empty-lane scrub emits FAST ATTACK)', () {
      const chart = CompiledChart(
        musicId: 5011,
        diffIdx: 3,
        title: 'Authentic CUT & MINIMALIZE on HoldHead/SlideHead',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 4000,
        totalComboWeight: 3,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          // Isolated HoldHead at 1000ms (lane 5, width 1): empty-lane -85ms scrub MUST emit FAST ATTACK!
          ChartNote(id: 1, type: NoteType.hold, lane: 5, width: 1, timeMs: 1000.0, endTimeMs: 1200.0),
          // Overlapping pair: Tap (lanes 2..4 @ 2000ms) -> SlideHead (lanes 4..7 @ 2060ms, dt=60ms, halfDt=30ms)
          // MINIMALIZE=1 propagates FAST_FIX=-33.333ms to ALL lanes 4..7 of SlideHead!
          ChartNote(id: 2, type: NoteType.tap, lane: 2, width: 3, timeMs: 2000.0),
          ChartNote(id: 3, type: NoteType.slide, lane: 4, width: 4, timeMs: 2060.0, endTimeMs: 2260.0),
        ],
      );
      final s = DartJudgeSession(chart: chart);
      // Hold lane 4, drag onto empty lane 5 at -85ms (915ms) -> authentic FAST ATTACK (巻き込み)!
      s.step(nowMs: 850.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
      var snap = s.step(nowMs: 915.0, sliderMask32: laneBit32(4) | laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.noteId, 1);
      expect(snap.recentEvents.single.kind, JudgeKind.attack);
      expect(snap.fastCount, 1);

      // Tap #2 at 2000ms -> JC; simultaneous tap on lane 6 (non-overlapping lane of Slide #3)
      // at t=2000ms (-60ms < -33.333ms clamped via MINIMALIZE=1) MUST be ignored!
      s.step(nowMs: 1500.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      snap = s.step(nowMs: 2000.0, sliderMask32: laneBit32(3) | laneBit32(6), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.noteId, 2);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

      // Release and tap lane 6 at t=2030ms (-30ms >= -33.333ms FAST_FIX floor!) -> JC!
      s.step(nowMs: 2015.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      snap = s.step(nowMs: 2030.0, sliderMask32: laneBit32(6), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.noteId, 3);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
    });

    test('P1-2: encodeChartForNativeSession emits HXD/SXD/SXC opcodes & ExTap enforces exact tol=0 lane width', () {
      const chart = CompiledChart(
        musicId: 5012,
        diffIdx: 3,
        title: 'Ex Opcodes & ExTap Exact Width',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 3000,
        totalComboWeight: 4,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.hold, lane: 0, width: 4, timeMs: 500, endTimeMs: 700, isEx: true),
          ChartNote(id: 2, type: NoteType.slide, lane: 4, width: 4, timeMs: 1000, endTimeMs: 1200, isEx: true),
          ChartNote(id: 3, type: NoteType.slideCurve, lane: 8, width: 4, timeMs: 1500, endTimeMs: 1700, isEx: true),
          ChartNote(id: 4, type: NoteType.exTap, lane: 6, width: 2, timeMs: 2000, isEx: true),
        ],
      );
      final encoded = jsonDecode(HybridChuniEngineBridge.encodeChartForNativeSession(chart))
          as Map<String, dynamic>;
      final encodedNotes = (encoded['notes'] as List).cast<Map<String, dynamic>>();
      expect(encodedNotes[0]['raw_opcode'], 'HXD');
      expect(encodedNotes[1]['raw_opcode'], 'SXD');
      expect(encodedNotes[2]['raw_opcode'], 'SXC');
      expect(encodedNotes[3]['raw_opcode'], 'CHR');

      // Authentic `tol = 0` (`0x00c413b1`): ExTap on lanes 6..7 tapped on neighbor lane 5
      // MUST NOT hit (and lane 5 passes through to Rust unmasked); exact lane 6 hits JC!
      final fakeLoader = _FakeNativeStepLoader();
      fakeLoader.nextStepJson = jsonEncode({
        'now_ms': 2000.0, 'score': 0, 'combo': 0, 'max_combo': 0, 'gauge_value': 0.0, 'events': const [],
      });
      const exOnly = CompiledChart(
        musicId: 5013,
        diffIdx: 3,
        title: 'ExTap Exact Width',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 3000,
        totalComboWeight: 1,
        bpmEvents: [],
        speedEvents: [],
        notes: [ChartNote(id: 4, type: NoteType.exTap, lane: 6, width: 2, timeMs: 2000, isEx: true)],
      );
      final sess = ChartAwareNativeJudgeSession(loader: fakeLoader, sessionHandle: 12, chart: exOnly);
      var snap = sess.step(nowMs: 2000.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents, isEmpty);
      expect(fakeLoader.lastSliderMask32, laneBit32(5)); // Neighbor lane 5 NOT swallowed!

      // Slide from lane 5 into exact lane 6 -> `isLaneTrigger` on lane 6 -> JC!
      snap = sess.step(nowMs: 2010.0, sliderMask32: laneBit32(5) | laneBit32(6), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
      expect(snap.recentEvents.single.deltaMs, 0.0);
      expect(fakeLoader.lastSliderMask32 & laneBit32(6), 0); // Exact lane 6 isolated from Rust!
      sess.dispose();
    });

    test('P1-3: Early-aborted / 0-hit finish() NEVER awards isFullCombo or isAllJustice', () {
      const chart = CompiledChart(
        musicId: 5014,
        diffIdx: 3,
        title: 'Incomplete Abort Test',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 3000,
        totalComboWeight: 2,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.tap, lane: 4, width: 4, timeMs: 1000),
          ChartNote(id: 2, type: NoteType.tap, lane: 4, width: 4, timeMs: 2000),
        ],
      );
      final dartSess = DartJudgeSession(chart: chart);
      final zeroRes = dartSess.finish(song: null, chart: chart);
      expect(zeroRes.isFullCombo, isFalse);
      expect(zeroRes.isAllJustice, isFalse);

      // Hit only 1 of 2 notes then abort
      dartSess.step(nowMs: 1000, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      final partialRes = dartSess.finish(song: null, chart: chart);
      expect(partialRes.justiceCritical, 1);
      expect(partialRes.isFullCombo, isFalse);
      expect(partialRes.isAllJustice, isFalse);

      // ChartAwareNativeJudgeSession early abort -> false/false
      final fakeLoader = _FakeNativeStepLoader();
      final nativeSess = ChartAwareNativeJudgeSession(loader: fakeLoader, sessionHandle: 13, chart: chart);
      final nativeAbortRes = nativeSess.finish(song: null, chart: chart);
      expect(nativeAbortRes.isFullCombo, isFalse);
      expect(nativeAbortRes.isAllJustice, isFalse);
      nativeSess.dispose();
    });

    test('P1-4: Stationary pre-held finger does NOT auto-hit HoldHead OR SlideHead; cross-cell scrub triggers SlideHead JC', () {
      const chart = CompiledChart(
        musicId: 5015,
        diffIdx: 3,
        title: 'Authentic Rising Trigger on HoldHead & SlideHead',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 4000,
        totalComboWeight: 3,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.hold, lane: 2, width: 4, timeMs: 1000.0, endTimeMs: 1000.0),
          ChartNote(id: 2, type: NoteType.slide, lane: 8, width: 4, timeMs: 2000.0, endTimeMs: 2000.0),
          ChartNote(id: 3, type: NoteType.slide, lane: 8, width: 4, timeMs: 3000.0, endTimeMs: 3000.0),
        ],
      );
      final s = DartJudgeSession(chart: chart);
      // Pre-hold BOTH lane 3 (Hold) and lane 9 (Slide #2) well before their windows
      s.step(nowMs: 500.0, sliderMask32: laneBit32(3) | laneBit32(9), airMask6: 0, airMotion: 0);
      // At Hold 1000ms without rising edge -> MUST NOT auto-hit!
      var snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(3) | laneBit32(9), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents, isEmpty);
      snap = s.step(nowMs: 1110.0, sliderMask32: laneBit32(3) | laneBit32(9), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.noteId, 1);
      expect(snap.recentEvents.single.kind, JudgeKind.miss);

      // Authentic `SlideNote::updateHead` (`0x00c32c74 -> 0x00c3f0a0`): stationary pre-held
      // finger on lane 9 without `isLaneTrigger` MUST NOT auto-hit Slide #2 either!
      snap = s.step(nowMs: 2000.0, sliderMask32: laneBit32(9), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents, isEmpty);
      snap = s.step(nowMs: 2110.0, sliderMask32: laneBit32(9), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.noteId, 2);
      expect(snap.recentEvents.single.kind, JudgeKind.miss);

      // Cross-cell press-and-drag scrub from lane 7 into lane 8 at 3000ms -> `isLaneTrigger` -> JC!
      s.step(nowMs: 2900.0, sliderMask32: laneBit32(7), airMask6: 0, airMotion: 0);
      snap = s.step(nowMs: 3000.0, sliderMask32: laneBit32(8), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.noteId, 3);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
    });

    test('P1-5: Asymmetric Air windows ([AIR.TAPUP] +150ms JC, [AIR.FLICKUP] +200ms JC, [AIR.ACTION] ±100/183.3/266.7ms)', () {
      const chart = CompiledChart(
        musicId: 5016,
        diffIdx: 3,
        title: 'Asymmetric Air Windows',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 5000,
        totalComboWeight: 4,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.tap, lane: 4, width: 4, timeMs: 1000.0),
          ChartNote(id: 2, type: NoteType.airUp, lane: 4, width: 4, timeMs: 1000.0, airDirection: AirDirection.up, parentNoteId: 1),
          ChartNote(id: 3, type: NoteType.flick, lane: 4, width: 4, timeMs: 2000.0, isFlick: true),
          ChartNote(id: 4, type: NoteType.airUp, lane: 4, width: 4, timeMs: 2000.0, airDirection: AirDirection.up, parentNoteId: 3),
        ],
      );
      final s = DartJudgeSession(chart: chart);
      // AirUp on Tap hit at +140ms (<= +150ms [AIR.TAPUP] LATE_JCR) -> JC with 0 lateCount!
      var snap = s.step(nowMs: 1140.0, sliderMask32: 0, airMask6: 0x07, airMotion: 1);
      final air1 = snap.recentEvents.firstWhere((e) => e.noteId == 2);
      expect(air1.kind, JudgeKind.justiceCritical);
      expect(air1.deltaMs, 0.0);
      expect(snap.lateCount, 0);

      // AirUp on Flick hit at +190ms (<= +200ms [AIR.FLICKUP] LATE_JCR) -> JC with 0 lateCount!
      s.step(nowMs: 1500.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      snap = s.step(nowMs: 2190.0, sliderMask32: 0, airMask6: 0x07, airMotion: 1);
      final air2 = snap.recentEvents.firstWhere((e) => e.noteId == 4);
      expect(air2.kind, JudgeKind.justiceCritical);
      expect(air2.deltaMs, 0.0);
      expect(snap.lateCount, 0);
    });

    test('P1-6 & P1-7: JHV deadband (±16.667ms), ChuniRatingMath 500k..799,999 & +1e-9 trunc2, ChartFumenMeta.constant < 10', () {
      // P1-6: FastLateDisplayMode JHV deadband on JC
      expect(FastLateDisplayMode.all.shouldDisplayFor(JudgeKind.justiceCritical, 10.0), isFalse);
      expect(FastLateDisplayMode.all.shouldDisplayFor(JudgeKind.justiceCritical, -16.0), isFalse);
      expect(FastLateDisplayMode.all.shouldDisplayFor(JudgeKind.justiceCritical, 20.0), isTrue);
      expect(FastLateDisplayMode.all.shouldDisplayFor(JudgeKind.justiceCritical, -20.0), isTrue);
      expect(FastLateDisplayMode.justiceAndBelow.shouldDisplayFor(JudgeKind.justice, 40.0), isTrue);
      // Sustain tick JUSTICE with deltaMs == 0.0 never flashes FAST/LATE!
      expect(FastLateDisplayMode.all.shouldDisplayFor(JudgeKind.justice, 0.0), isFalse);

      // P1-7: IEEE-754 +1e-9 trunc2 fix (`14.90 + 2.15 == 17.05`, NOT `17.04`!)
      expect(ChuniRatingMath.singleSongRating(14.90, 1009000), closeTo(17.05, 1e-9));
      // 500,000 .. 799,999 linear curve: constant=15.0 -> bbb=5.0 -> at 650,000 => 2.50
      expect(ChuniRatingMath.singleSongRating(15.0, 650000), closeTo(2.50, 1e-9));
      expect(ChuniRatingMath.singleSongRating(15.0, 500000), closeTo(0.0, 1e-9));
      expect(ChuniRatingMath.singleSongRating(15.0, 499999), closeTo(0.0, 1e-9));

      // P1-7: ChartFumenMeta.constant always divides levelDecimal by 100.0 (even when < 10!)
      const fumen05 = ChartFumenMeta(
        diffIdx: 3,
        enabled: true,
        c2sRelPath: 'test.c2s',
        level: 14,
        levelDecimal: 5,
      );
      expect(fumen05.constant, closeTo(14.05, 1e-9));
      const fumen50 = ChartFumenMeta(
        diffIdx: 3,
        enabled: true,
        c2sRelPath: 'test.c2s',
        level: 14,
        levelDecimal: 50,
      );
      expect(fumen50.constant, closeTo(14.50, 1e-9));
    });
  });

  group('Authentic chusanApp.exe Scrub, CUT/MINIMALIZE, tol=0, Centroid Flick & Upper/Lower Split', () {
    int laneBit32(int lane) => 1 << (lane * 2);
    int cellBit32(int lane, int row) => 1 << (lane * 2 + row);

    test('Part A.1 + A.4: CUT=1 + MINIMALIZE=1 + FAST_FIX=-33.33ms, disjoint staircase FAST ATTACK, and frozen earliestTargetMsPerLane', () async {
      Future<void> runSuite(
        String label,
        Future<ChuniJudgeSession> Function(CompiledChart chart) makeSession,
      ) async {
        // 1. Disjoint staircase (lanes 0..2 @ 500ms -> lanes 3..5 @ 560ms): ZERO overlap -> NO CUT!
        //    Scrubbing lane 3 at 475ms (-85ms for note #2) MUST emit FAST ATTACK!
        {
          const chart = CompiledChart(
            musicId: 6001,
            diffIdx: 3,
            title: 'Disjoint Staircase No Cut',
            artist: 'Tester',
            constant: 14.5,
            durationMs: 2000,
            totalComboWeight: 2,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(id: 1, type: NoteType.tap, lane: 0, width: 3, timeMs: 500.0),
              ChartNote(id: 2, type: NoteType.tap, lane: 3, width: 3, timeMs: 560.0),
            ],
          );
          final s = await makeSession(chart);
          s.step(nowMs: 450.0, sliderMask32: laneBit32(2), airMask6: 0, airMotion: 0);
          final snap = s.step(nowMs: 475.0, sliderMask32: laneBit32(2) | laneBit32(3), airMask6: 0, airMotion: 0);
          final ev2 = snap.recentEvents.firstWhere((e) => e.noteId == 2);
          expect(ev2.kind, JudgeKind.attack, reason: '$label disjoint staircase must emit FAST ATTACK at -85ms');
          s.dispose();
        }

        // 2. Partial overlap (`N1` lanes 2..4 @ 500ms -> `N2` lanes 4..7 @ 560ms, dt=60ms, halfDt=30ms):
        //    MINIMALIZE=1 propagates FAST_FIX=-33.333ms across ALL lanes 4..7 of N2!
        {
          const chart = CompiledChart(
            musicId: 6002,
            diffIdx: 3,
            title: 'Partial Overlap MINIMALIZE=1',
            artist: 'Tester',
            constant: 14.5,
            durationMs: 2000,
            totalComboWeight: 2,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(id: 1, type: NoteType.tap, lane: 2, width: 3, timeMs: 500.0),
              ChartNote(id: 2, type: NoteType.tap, lane: 4, width: 4, timeMs: 560.0),
            ],
          );
          final s = await makeSession(chart);
          // At 500ms (-60ms for N2), tapping lane 2 AND non-overlapping lane 6 of N2 hits ONLY N1!
          var snap = s.step(nowMs: 500.0, sliderMask32: laneBit32(2) | laneBit32(6), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.length, 1, reason: '$label MINIMALIZE=1 suppresses -60ms on non-overlapping lane 6');
          expect(snap.recentEvents.single.noteId, 1);
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

          // At 530ms (-30ms >= -33.333ms FAST_FIX floor), tapping lane 6 hits N2 as JC!
          s.step(nowMs: 515.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          snap = s.step(nowMs: 530.0, sliderMask32: laneBit32(6), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.single.noteId, 2, reason: '$label FAST_FIX preserves JCR');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
          s.dispose();
        }

        // 3. Frozen per-lane `earliestTargetMsPerLane[0..15]` (`0x00b44510`):
        //    N1 (lane 4 @ 1000ms) & N2 (lane 4 @ 1050ms) are BOTH inside [-33.33, +33.33]ms at t=1025ms.
        //    A single tap on lane 4 MUST hit ONLY N1 (never pierce N2 in the same frame!).
        {
          const chart = CompiledChart(
            musicId: 6003,
            diffIdx: 3,
            title: 'Earliest Target Per Lane Arbitration',
            artist: 'Tester',
            constant: 15.0,
            durationMs: 2000,
            totalComboWeight: 2,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(id: 1, type: NoteType.tap, lane: 4, width: 2, timeMs: 1000.0),
              ChartNote(id: 2, type: NoteType.tap, lane: 4, width: 2, timeMs: 1050.0),
            ],
          );
          final s = await makeSession(chart);
          var snap = s.step(nowMs: 1025.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.length, 1, reason: '$label single trigger must never pierce two notes');
          expect(snap.recentEvents.single.noteId, 1, reason: '$label earliest note wins');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

          // Next tap hits N2 cleanly!
          s.step(nowMs: 1035.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          snap = s.step(nowMs: 1050.0, sliderMask32: laneBit32(4), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.single.noteId, 2);
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
          s.dispose();
        }
      }

      await runSuite('DartJudgeSession', (c) async => DartJudgeSession(chart: c));
      final dllExists = File(r'E:\ChuniPort\dist\win-x64\chuni_core.dll').existsSync();
      if (Platform.isWindows && dllExists) {
        final bridge = HybridChuniEngineBridge();
        await runSuite('ChartAwareNativeJudgeSession(real chuni_core.dll)', (c) => bridge.createSession(c));
        bridge.dispose();
      }
    });

    test('Part A.2: Exact tol=0 width on Tap/Hold/SlideHead/WideSlide vs authentic [SLIDE.01..03] +0.45 margin on narrow Slide body', () {
      const chart = CompiledChart(
        musicId: 6004,
        diffIdx: 3,
        title: 'Authentic Horizontal Widths',
        artist: 'Tester',
        constant: 14.0,
        durationMs: 5000,
        totalComboWeight: 6,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          ChartNote(id: 1, type: NoteType.tap, lane: 6, width: 2, timeMs: 500.0),
          ChartNote(
            id: 2,
            type: NoteType.slide,
            lane: 6,
            width: 2, // width <= 3 -> [SLIDE.02] WIDTH = 2.9 (±0.45 lane on body!)
            timeMs: 1000.0,
            endTimeMs: 1500.0,
            tickTimesMs: [1250.0],
          ),
          ChartNote(
            id: 3,
            type: NoteType.slide,
            lane: 6,
            width: 4, // width >= 4 -> [SLIDE.04] WIDTH = 4.0 (exact tol = 0!)
            timeMs: 2000.0,
            endTimeMs: 2500.0,
            tickTimesMs: [2250.0],
          ),
        ],
      );
      final s = DartJudgeSession(chart: chart);

      // Tap #1 (lanes 6..7): tapping neighbor lane 5 MUST NOT hit!
      var snap = s.step(nowMs: 500.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents, isEmpty);
      snap = s.step(nowMs: 510.0, sliderMask32: laneBit32(6), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.noteId, 1);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

      // Narrow Slide #2 (width 2, lanes 6..7): head requires exact lane 6 (not 5),
      // while body tick at 1250ms accepts lane 5 (`6 - 0.45 = 5.55` intersects lane 5)!
      s.step(nowMs: 900.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents, isEmpty);
      snap = s.step(nowMs: 1005.0, sliderMask32: laneBit32(6), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.noteId, 2);
      snap = s.step(nowMs: 1250.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.noteId, 2);
      expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

      // Wide Slide #3 (width 4, lanes 6..9): body tick at 2250ms is exact tol=0 (lane 5 does NOT hold it!).
      s.step(nowMs: 1900.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
      s.step(nowMs: 2000.0, sliderMask32: laneBit32(6), airMask6: 0, airMotion: 0);
      s.step(nowMs: 2010.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      snap = s.step(nowMs: 2420.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
      expect(snap.recentEvents.single.noteId, 3);
      expect(snap.recentEvents.single.kind, JudgeKind.miss);
    });

    test('Part A.4: Flick cross-frame centroid >= 1.0 lane (no single-frame popCount>=2 instant kill) + -0.5/16.5 outer edge escape', () async {
      Future<void> runFlickCentroidSuite(
        String label,
        Future<ChuniJudgeSession> Function(CompiledChart chart) makeSession,
      ) async {
        // 1. Simultaneous 2-lane seam tap {6, 7} MUST NOT complete Flick on Frame 1;
        //    staying motionless -> LATE ATTACK at timeout!
        {
          const chart = CompiledChart(
            musicId: 6005,
            diffIdx: 3,
            title: 'Flick No Single-Frame PopCount2',
            artist: 'Tester',
            constant: 14.0,
            durationMs: 2000,
            totalComboWeight: 1,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(id: 1, type: NoteType.flick, lane: 6, width: 4, timeMs: 1000.0, isFlick: true),
            ],
          );
          final s = await makeSession(chart);
          // Neighbor lane 5 alone must NOT trigger Stage 1 (`tol = 0` for Stage 1!)
          var snap = s.step(nowMs: 990.0, sliderMask32: laneBit32(5), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty);
          s.step(nowMs: 995.0, sliderMask32: 0, airMask6: 0, airMotion: 0);

          // Press 2 lanes simultaneously {6, 7} on Frame 1 -> Stage 1 latches (cx=7.0), NO instant kill!
          snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(6) | laneBit32(7), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty, reason: '$label single-frame 2-lane press must NOT instant-kill Flick');
          expect(snap.completedNoteIds.contains(1), isFalse);

          // Hold motionless on {6, 7} then release -> resolves to LATE ATTACK!
          snap = s.step(nowMs: 1050.0, sliderMask32: laneBit32(6) | laneBit32(7), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty);
          snap = s.step(nowMs: 1175.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.single.kind, JudgeKind.attack, reason: '$label motionless 2-lane tap -> LATE ATTACK');
          s.dispose();
        }

        // 2. Outer edge escape: lane 0 -> release (-0.5, Δ=1.0) & lane 15 -> release (16.5, Δ=1.0) -> JC!
        {
          const chart = CompiledChart(
            musicId: 6006,
            diffIdx: 3,
            title: 'Flick Outer Edge Escape',
            artist: 'Tester',
            constant: 14.0,
            durationMs: 3000,
            totalComboWeight: 2,
            bpmEvents: [],
            speedEvents: [],
            notes: [
              ChartNote(id: 1, type: NoteType.flick, lane: 0, width: 1, timeMs: 1000.0, isFlick: true),
              ChartNote(id: 2, type: NoteType.flick, lane: 15, width: 1, timeMs: 2000.0, isFlick: true),
            ],
          );
          final s = await makeSession(chart);
          var snap = s.step(nowMs: 1000.0, sliderMask32: laneBit32(0), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty);
          snap = s.step(nowMs: 1016.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.single.noteId, 1, reason: '$label left edge -0.5 escape');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

          snap = s.step(nowMs: 2000.0, sliderMask32: laneBit32(15), airMask6: 0, airMotion: 0);
          expect(snap.recentEvents, isEmpty);
          snap = s.step(nowMs: 2016.0, sliderMask32: 0, airMask6: 0, airMotion: 0);
          expect(snap.recentEvents.single.noteId, 2, reason: '$label right edge 16.5 escape');
          expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);
          s.dispose();
        }
      }

      await runFlickCentroidSuite('DartJudgeSession', (c) async => DartJudgeSession(chart: c));
      final dllExists = File(r'E:\ChuniPort\dist\win-x64\chuni_core.dll').existsSync();
      if (Platform.isWindows && dllExists) {
        final bridge = HybridChuniEngineBridge();
        await runFlickCentroidSuite('ChartAwareNativeJudgeSession(real chuni_core.dll)', (c) => bridge.createSession(c));
        bridge.dispose();
      }
    });

    test('Part B Preservation: Press-and-drag scrub (こすり) & same-lane upper/lower split (上下分割) award 100% JC', () async {
      const chart = CompiledChart(
        musicId: 6007,
        diffIdx: 3,
        title: 'Part B Scrub & Row Split',
        artist: 'Tester',
        constant: 15.0,
        durationMs: 3000,
        totalComboWeight: 7,
        bpmEvents: [],
        speedEvents: [],
        notes: [
          // Press-and-drag staircase without lifting: Tap -> Tap -> ExTap -> SlideHead
          ChartNote(id: 1, type: NoteType.tap, lane: 2, width: 1, timeMs: 500.0),
          ChartNote(id: 2, type: NoteType.tap, lane: 3, width: 1, timeMs: 540.0),
          ChartNote(id: 3, type: NoteType.exTap, lane: 4, width: 1, timeMs: 580.0, isEx: true),
          ChartNote(id: 4, type: NoteType.slide, lane: 5, width: 1, timeMs: 620.0, endTimeMs: 620.0),
          // Same-lane upper/lower split: Hold on lane 10 (1000..1600ms, 1 tick @ 1300ms)
          // while tapping a Tap on exact same lane 10 @ 1200ms via upper row (10, 0)!
          ChartNote(
            id: 5,
            type: NoteType.hold,
            lane: 10,
            width: 1,
            timeMs: 1000.0,
            endTimeMs: 1600.0,
            tickTimesMs: [1300.0],
          ),
          ChartNote(id: 6, type: NoteType.tap, lane: 10, width: 1, timeMs: 1200.0),
        ],
      );

      Future<void> verifyPartB(
        String label,
        Future<ChuniJudgeSession> Function(CompiledChart c) makeSession,
      ) async {
        final s = await makeSession(chart);
        // 1. Single-finger press-and-drag across lanes 2 -> 3 -> 4 -> 5 without lifting!
        var snap = s.step(nowMs: 500.0, sliderMask32: cellBit32(2, 1), airMask6: 0, airMotion: 0);
        expect(snap.recentEvents.single.noteId, 1, reason: '$label scrub #1');
        expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

        snap = s.step(nowMs: 540.0, sliderMask32: cellBit32(3, 1), airMask6: 0, airMotion: 0);
        expect(snap.recentEvents.single.noteId, 2, reason: '$label scrub #2');
        expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

        snap = s.step(nowMs: 580.0, sliderMask32: cellBit32(4, 1), airMask6: 0, airMotion: 0);
        expect(snap.recentEvents.single.noteId, 3, reason: '$label scrub ExTap #3');
        expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

        snap = s.step(nowMs: 620.0, sliderMask32: cellBit32(5, 1), airMask6: 0, airMotion: 0);
        expect(snap.recentEvents.single.noteId, 4, reason: '$label scrub SlideHead #4');
        expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

        s.step(nowMs: 700.0, sliderMask32: 0, airMask6: 0, airMotion: 0);

        // 2. Same-lane upper/lower split: Hold #5 on lower cell (10, 1), then tap Tap #6 on upper cell (10, 0)!
        snap = s.step(nowMs: 1000.0, sliderMask32: cellBit32(10, 1), airMask6: 0, airMotion: 0);
        expect(snap.recentEvents.single.noteId, 5, reason: '$label hold head #5');
        expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

        snap = s.step(
          nowMs: 1200.0,
          sliderMask32: cellBit32(10, 1) | cellBit32(10, 0),
          airMask6: 0,
          airMotion: 0,
        );
        expect(snap.recentEvents.single.noteId, 6, reason: '$label upper/lower split Tap #6');
        expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

        // Release upper cell, keep lower cell held through Hold tick at 1300ms & end at 1600ms!
        snap = s.step(nowMs: 1300.0, sliderMask32: cellBit32(10, 1), airMask6: 0, airMotion: 0);
        expect(snap.recentEvents.single.noteId, 5, reason: '$label hold tick #5');
        expect(snap.recentEvents.single.kind, JudgeKind.justiceCritical);

        snap = s.step(nowMs: 1620.0, sliderMask32: cellBit32(10, 1), airMask6: 0, airMotion: 0);
        final res = s.finish(song: null, chart: chart);
        expect(res.score, 1010000, reason: '$label all 7 units JC');
        expect(res.justiceCritical, 7, reason: '$label 7 JC');
        expect(res.miss, 0, reason: '$label 0 miss');
        s.dispose();
      }

      await verifyPartB('DartJudgeSession', (c) async => DartJudgeSession(chart: c));
      final dllExists = File(r'E:\ChuniPort\dist\win-x64\chuni_core.dll').existsSync();
      if (Platform.isWindows && dllExists) {
        final bridge = HybridChuniEngineBridge();
        await verifyPartB('ChartAwareNativeJudgeSession(real chuni_core.dll)', (c) => bridge.createSession(c));
        bridge.dispose();
      }
    });
  });
}
