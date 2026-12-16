import 'dart:io';
import 'dart:typed_data';

import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/ui/select/select.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _FakeTranslationService implements ChuniTranslationService {
  _FakeTranslationService(this._dict);

  final Map<String, String> _dict;

  @override
  String get languageCode => 'zh_CN';

  @override
  set languageCode(String code) {}

  @override
  int get entryCount => _dict.length;

  @override
  Future<int> loadFromFile(String filePath) async => _dict.length;

  @override
  String translate(String original) => _dict[original] ?? original;
}

List<SongEntry> _generateArcadeCatalog(int count) {
  const genres = <String>[
    'POPS & ANIME',
    'niconico',
    '東方Project',
    'VARIETY',
    'イロドリミドリ',
    'ゲキマイ',
    'ORIGINAL',
  ];

  final out = <SongEntry>[];
  for (int i = 0; i < count; i++) {
    final id = 1000 + i;
    final genre = genres[i % genres.length];
    final hasUlt = i % 5 == 0;
    final isWe = i % 25 == 7;
    final masLevel = 11 + (i % 5); // 11..15
    final masDec = (i % 10) * 10; // .0 .. .9

    final fumens = <int, ChartFumenMeta>{
      0: ChartFumenMeta(
        diffIdx: 0,
        enabled: true,
        c2sRelPath: 'music$id/0000_00.c2s',
        level: 4,
        levelDecimal: 0,
        notesDesigner: 'SEGA',
        defaultBpm: 165.0 + (i % 50),
      ),
      1: ChartFumenMeta(
        diffIdx: 1,
        enabled: true,
        c2sRelPath: 'music$id/0000_01.c2s',
        level: 8,
        levelDecimal: 50,
        notesDesigner: 'SEGA',
        defaultBpm: 165.0 + (i % 50),
      ),
      2: ChartFumenMeta(
        diffIdx: 2,
        enabled: true,
        c2sRelPath: 'music$id/0000_02.c2s',
        level: 12,
        levelDecimal: 30,
        notesDesigner: 'ChartMaker',
        defaultBpm: 165.0 + (i % 50),
      ),
      3: ChartFumenMeta(
        diffIdx: 3,
        enabled: true,
        c2sRelPath: 'music$id/0000_03.c2s',
        level: masLevel,
        levelDecimal: masDec,
        notesDesigner: 'X-VERSE ND',
        defaultBpm: 165.0 + (i % 50),
      ),
      if (hasUlt)
        4: ChartFumenMeta(
          diffIdx: 4,
          enabled: true,
          c2sRelPath: 'music$id/0000_04.c2s',
          level: 15,
          levelDecimal: 20,
          notesDesigner: 'ULTIMA Team',
          defaultBpm: 165.0 + (i % 50),
        ),
      if (isWe)
        5: ChartFumenMeta(
          diffIdx: 5,
          enabled: true,
          c2sRelPath: 'music$id/0000_05.c2s',
          level: 14,
          levelDecimal: 0,
          notesDesigner: 'WE Staff',
          defaultBpm: 165.0 + (i % 50),
        ),
    };

    final title = i == 0
        ? '業 -善なる神とこの世の悪について-'
        : i == 1
            ? 'Bad Apple!! feat. nomico'
            : i == 2
                ? 'Titania'
                : 'X-VERSE Track #$id';
    final sortLetter = String.fromCharCode(65 + (i % 26));

    out.add(
      SongEntry(
        musicId: id,
        title: title,
        translatedTitle: i == 1 ? '坏苹果' : null,
        sortName: '$sortLetter$id',
        artist: i == 0 ? '光吉猛修 VS 穴山大輔' : 'Artist ${i % 40}',
        genre: isWe ? "WORLD'S END" : genre,
        versionTag: i % 2 == 0 ? 'v2_50' : 'v2_40',
        jacketRelPath: 'data/A000/music/music$id/CHU_UI_Jacket_$id.dds',
        cueId: id,
        enableUltima: hasUlt,
        isWorldsEnd: isWe,
        firstLock: i == 3,
        fumens: fumens,
      ),
    );
  }
  return out;
}

PlayerProfile _makeProfile() {
  final b30 = List<RatingRecord>.generate(
    30,
    (i) => RatingRecord(
      musicId: 9000 + i,
      diffIdx: 3,
      songTitle: 'Best $i',
      constant: 14.2,
      bestScore: 1007500,
      rating: 16.20,
      rank: 'SSS',
      updatedAtIso: '2026-12-16T00:00:00Z',
    ),
  );
  return PlayerProfile(
    id: 'arcade-p1',
    displayName: 'CHUNIMATE',
    accessCode20: '00001234567890123456',
    felicaIdm: '0077B0F971829381',
    characterId: 0,
    characterName: 'Penguin',
    skillId: 1,
    skillName: 'Gauge Boost +',
    totalRating: 16.72,
    best30: b30,
  );
}

/// Builds a tiny valid 48kHz stereo PCM WAV file for testing real preview resolution.
Uint8List _makeMinimalWavBytes() {
  const sampleRate = 48000;
  const numChannels = 2;
  const bitsPerSample = 16;
  const dataSize = 4800; // short clip (< 35s -> previewStartMs = 0)
  final totalLen = 44 + dataSize;
  final bytes = Uint8List(totalLen);
  final bd = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  bd.setUint32(4, totalLen - 8, Endian.little);
  bytes.setRange(8, 12, 'WAVE'.codeUnits);
  bytes.setRange(12, 16, 'fmt '.codeUnits);
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little);
  bd.setUint16(22, numChannels, Endian.little);
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * numChannels * (bitsPerSample ~/ 8), Endian.little);
  bd.setUint16(32, numChannels * (bitsPerSample ~/ 8), Endian.little);
  bd.setUint16(34, bitsPerSample, Endian.little);
  bytes.setRange(36, 40, 'data'.codeUnits);
  bd.setUint32(40, dataSize, Endian.little);
  return bytes;
}

/// Pure `widgets.dart` test host with ZERO MaterialApp / Scaffold / Material ancestor.
Widget _pureWidgetsHost(Widget child, {Size size = const Size(1920, 1080)}) {
  return MediaQuery(
    data: MediaQueryData(size: size, devicePixelRatio: 1.0),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: child,
    ),
  );
}

void main() {
  group('SongSelectScreen — Authentic CHUNITHM X-VERSE Horizontal 3D Coverflow', () {
    testWidgets(
      'virtualizes 2,245 songs in horizontal 3D coverflow with zero Material widgets and zero dev buttons',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final catalog = _generateArcadeCatalog(2245);
        final audio = ChuniAudioEngine(enableHardwareAudio: false);
        addTearDown(audio.dispose);
        final translator = _FakeTranslationService({
          '業 -善なる神とこの世の悪について-': '业 -关于善神与世间之恶-',
        });

        SongEntry? selectedSong;
        int? selectedDiff;

        await tester.pumpWidget(
          _pureWidgetsHost(
            SongSelectScreen(
              songs: catalog,
              profile: _makeProfile(),
              translationService: translator,
              audioEngine: audio,
              bestRecords: <String, RatingRecord>{
                '1000_3': const RatingRecord(
                  musicId: 1000,
                  diffIdx: 3,
                  songTitle: '業 -善なる神とこの世の悪について-',
                  constant: 14.9,
                  bestScore: 1009420,
                  rating: 17.05,
                  rank: 'SSS+',
                  isFullCombo: true,
                  isAllJustice: true,
                  updatedAtIso: '2026-12-16T00:00:00Z',
                ),
              },
              initialMusicId: 1000,
              initialDiffIdx: 3,
              enableAnimations: false,
              headerBar: const SizedBox(
                key: Key('injected_arcade_header'),
                height: 60,
                child: Center(child: Text('ARCADE HEADER SLOT')),
              ),
              onSelectionChanged: (s, d) {
                selectedSong = s;
                selectedDiff = d;
              },
            ),
          ),
        );
        await tester.pump();

        // 1. Mounts cleanly with ZERO Material ancestor & ZERO Material widgets!
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('injected_arcade_header')), findsOneWidget);

        final forbiddenWidgetTypes = <String>{
          'Material',
          'MaterialApp',
          'Scaffold',
          'AppBar',
          'Card',
          'ListTile',
          'SwitchListTile',
          'Chip',
          'ActionChip',
          'ChoiceChip',
          'FilterChip',
          'ElevatedButton',
          'OutlinedButton',
          'FilledButton',
          'FloatingActionButton',
          'TextField',
          'Icon',
          'IconButton',
        };
        final materialMatches = find.byWidgetPredicate(
          (w) => forbiddenWidgetTypes.contains(w.runtimeType.toString()),
        );
        expect(materialMatches, findsNothing);

        // 2. ZERO engineering / dev buttons on Song Select lobby!
        expect(find.byKey(const Key('btn_network_pack')), findsNothing);
        expect(find.byKey(const Key('btn_wireless_ctrl')), findsNothing);
        expect(find.byKey(const Key('btn_calibration')), findsNothing);

        // 3. 2,245-song horizontal coverflow virtualization (<= 9 cards built!)
        final builtCards = find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>)
                      .value
                      .startsWith('coverflow_card_'),
            )
            .evaluate()
            .length;
        expect(builtCards, greaterThan(0));
        expect(builtCards, lessThanOrEqualTo(9));
        expect(find.text('2245 / 2245'), findsOneWidget);
        expect(find.text('0001 / 2245'), findsOneWidget);
        expect(find.text('业 -关于善神与世间之恶-'), findsOneWidget);

        // 4. Horizontal drag scrolls coverflow and fires SfxKind.wheelTick!
        final sfxBeforeDrag = audio.triggeredSfxCount;
        await tester.drag(
          find.byKey(const Key('arcade_coverflow_gesture_area')),
          const Offset(-460, 0),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(audio.triggeredSfxCount, greaterThan(sfxBeforeDrag));
        expect(audio.lastTriggeredSfx, SfxKind.wheelTick);
        expect(selectedSong, isNotNull);
        expect(selectedSong!.musicId, greaterThan(1000));
        expect(selectedDiff, 3);

        // 5. Keyboard Left / Right arrows step the coverflow cleanly
        final idAfterDrag = selectedSong!.musicId;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(selectedSong!.musicId, idAfterDrag + 1);
        expect(audio.lastTriggeredSfx, SfxKind.wheelTick);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(selectedSong!.musicId, idAfterDrag);

        // 6. Tapping a flanking card snaps it smoothly to center
        final nextFlankId = selectedSong!.musicId + 1;
        await tester.tap(find.byKey(Key('coverflow_flank_card_$nextFlankId')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(selectedSong!.musicId, nextFlankId);
      },
    );

    testWidgets(
      'supports slanted genre category ribbon (including ULTIMA & WORLD\'S END) and fires genreSwitch SFX',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final catalog = _generateArcadeCatalog(200);
        final audio = ChuniAudioEngine(enableHardwareAudio: false);
        addTearDown(audio.dispose);

        await tester.pumpWidget(
          _pureWidgetsHost(
            SongSelectScreen(
              songs: catalog,
              profile: _makeProfile(),
              audioEngine: audio,
              enableAnimations: false,
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('genre_tab_ALL')), findsOneWidget);
        expect(find.byKey(const Key('genre_tab_東方Project')), findsOneWidget);

        // Switch to 東方Project
        await tester.tap(find.byKey(const Key('genre_tab_東方Project')));
        await tester.pump();
        expect(audio.lastTriggeredSfx, SfxKind.genreSwitch);
        expect(find.text('200 / 200'), findsNothing);

        // Scroll ribbon right to reveal ULTIMA & WORLD'S END tabs
        await tester.drag(
          find.byKey(const Key('arcade_genre_tab_list')),
          const Offset(-800, 0),
        );
        await tester.pump();

        await tester.tap(find.byKey(const Key('genre_tab_ULTIMA')));
        await tester.pump();
        expect(audio.lastTriggeredSfx, SfxKind.genreSwitch);
        expect(find.text('40 / 200'), findsOneWidget);

        await tester.tap(find.byKey(const Key("genre_tab_WORLD'S END")));
        await tester.pump();
        expect(audio.lastTriggeredSfx, SfxKind.genreSwitch);
        expect(find.text('8 / 200'), findsOneWidget);

        // Scroll back and return to ALL
        await tester.drag(
          find.byKey(const Key('arcade_genre_tab_list')),
          const Offset(800, 0),
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('genre_tab_ALL')));
        await tester.pump();
        expect(find.text('200 / 200'), findsOneWidget);
      },
    );

    testWidgets(
      'switches 5/6-color slanted difficulties, fires diffSwitch SFX, and triggers dock callbacks',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final catalog = _generateArcadeCatalog(40);
        final audio = ChuniAudioEngine(enableHardwareAudio: false);
        addTearDown(audio.dispose);

        SongEntry? playedSong;
        int? playedDiff;
        int prepTaps = 0;
        int backTaps = 0;

        await tester.pumpWidget(
          _pureWidgetsHost(
            SongSelectScreen(
              songs: catalog,
              profile: _makeProfile(),
              audioEngine: audio,
              settings: const GameplaySettings(noteSpeed: 9.5, mirrorChart: true),
              initialMusicId: 1000, // has BAS, ADV, EXP, MAS, ULT (no WE)
              initialDiffIdx: 3,
              enableAnimations: false,
              onStartPlay: (s, d) {
                playedSong = s;
                playedDiff = d;
              },
              onOpenPrepDrawer: () => prepTaps++,
              onBackToTitle: () => backTaps++,
            ),
            size: const Size(1280, 720),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('rating_preview_panel')), findsOneWidget);
        expect(find.textContaining('SPD 9.5'), findsOneWidget);

        // Switch MAS (3) -> ULT (4)
        await tester.tap(find.byKey(const Key('diff_pill_4')));
        await tester.pump();
        expect(audio.lastTriggeredSfx, SfxKind.diffSwitch);
        expect(find.text('ULT  15.2'), findsOneWidget);

        // Switch ULT (4) -> EXP (2)
        await tester.tap(find.byKey(const Key('diff_pill_2')));
        await tester.pump();
        expect(audio.lastTriggeredSfx, SfxKind.diffSwitch);
        expect(find.text('EXP  12.3'), findsOneWidget);

        // Tap USERBOX / OPTIONS, BACK, and DECIDE / PLAY
        await tester.tap(find.byKey(const Key('btn_prep_drawer')));
        await tester.tap(find.byKey(const Key('back_to_title_button')));
        await tester.tap(find.byKey(const Key('start_play_button')));
        await tester.pump();

        expect(prepTaps, 1);
        expect(backTaps, 1);
        expect(playedSong?.musicId, 1000);
        expect(playedDiff, 2);
      },
    );

    testWidgets(
      'debounces song preview requests for 250ms and activates preview only for settled centered song',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tempDir =
            Directory.systemTemp.createTempSync('chuni_preview_test_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final wavBytes = _makeMinimalWavBytes();
        final wav1000 = p.join(tempDir.path, 'preview_1000.wav');
        final wav1001 = p.join(tempDir.path, 'preview_1001.wav');
        final wav1002 = p.join(tempDir.path, 'preview_1002.wav');
        File(wav1000).writeAsBytesSync(wavBytes);
        File(wav1001).writeAsBytesSync(wavBytes);
        File(wav1002).writeAsBytesSync(wavBytes);

        final audio = ChuniAudioEngine(
          enableHardwareAudio: false,
          previewDebounceDuration: const Duration(milliseconds: 250),
        );
        await tester.runAsync(() => audio.initialize());
        audio.registerSongPreviewPath(1000, wav1000);
        audio.registerSongPreviewPath(1001, wav1001);
        audio.registerSongPreviewPath(1002, wav1002);
        addTearDown(audio.dispose);

        final catalog = _generateArcadeCatalog(12);

        await tester.pumpWidget(
          _pureWidgetsHost(
            SongSelectScreen(
              songs: catalog,
              profile: _makeProfile(),
              audioEngine: audio,
              initialMusicId: 1000,
              enableAnimations: false,
            ),
            size: const Size(1280, 720),
          ),
        );
        await tester.pump();

        // Initially 1000 is pending, NOT yet playing before 250ms
        expect(audio.pendingPreviewMusicId, 1000);
        expect(audio.activePreviewMusicId, isNull);

        // Rapidly step 1000 -> 1001 -> 1002 within 120ms (cancels intermediate timers)
        await tester.pump(const Duration(milliseconds: 60));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 60));
        expect(audio.pendingPreviewMusicId, 1001);
        expect(audio.activePreviewMusicId, isNull);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 60));
        expect(audio.pendingPreviewMusicId, 1002);
        expect(audio.activePreviewMusicId, isNull);

        // Fire the 250ms debounce timer and flush async file I/O hops cleanly
        await tester.pump(const Duration(milliseconds: 260));
        for (int i = 0; i < 16; i++) {
          if (audio.isSongPreviewPlaying) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump();
        }

        expect(audio.activePreviewMusicId, 1002);
        expect(audio.isSongPreviewPlaying, isTrue);
      },
    );

    testWidgets(
      'supports pure EditableText search drawer, decimal constant filter, and compact portrait viewport without overflow',
      (tester) async {
        // Test 1: Search & Constant Filter Drawer on desktop viewport
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final catalog = _generateArcadeCatalog(120);
        await tester.pumpWidget(
          _pureWidgetsHost(
            SongSelectScreen(
              songs: catalog,
              profile: _makeProfile(),
              enableAnimations: false,
            ),
            size: const Size(1280, 720),
          ),
        );
        await tester.pump();

        await tester.tap(find.byKey(const Key('btn_open_filter_drawer')));
        await tester.pump();
        expect(find.byKey(const Key('arcade_filter_drawer_panel')), findsOneWidget);
        expect(find.byType(EditableText), findsOneWidget);

        // Enter localized Chinese query into pure EditableText
        await tester.enterText(find.byKey(const Key('song_search_field')), '坏苹果');
        await tester.pump();
        expect(find.text('1 / 120'), findsWidgets);

        // Clear search and test constant preset 15.0~15.5
        await tester.tap(find.byKey(const Key('btn_clear_search')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('const_preset_15.0~15.5')));
        await tester.pump();
        expect(find.text('15.0 ~ 15.5'), findsOneWidget);

        await tester.tap(find.byKey(const Key('btn_close_filter_drawer')));
        await tester.pump();
        expect(find.byKey(const Key('arcade_filter_drawer_panel')), findsNothing);

        // Test 2: Compact portrait viewport (412x915) renders cleanly without overflow
        tester.view.physicalSize = const Size(412, 915);
        await tester.pumpWidget(
          _pureWidgetsHost(
            SongSelectScreen(
              key: const ValueKey<String>('compact_portrait_select'),
              songs: catalog,
              profile: _makeProfile(),
              playMode: PlayMode.careerProgression,
              initialMusicId: 1003, // locked song in career mode
              enableAnimations: false,
            ),
            size: const Size(412, 915),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('LOCKED (CAREER)'), findsOneWidget);
      },
    );

    testWidgets(
      'renders pixel-verified non-overlapping BPM bitmap digits and pill bounds for BPM 90, 138, 215, 1024 without clipping or collision',
      (tester) async {
        // 1. Verify exact non-overlapping bitmap font glyph crops for digits 0..9
        final bpmSpec = SongSelectArcadeSprites.musicboxBpmFontSpec;
        expect(bpmSpec.defaultKerning, greaterThanOrEqualTo(0.0));
        double prevRight = 0.0;
        for (int d = 0; d <= 9; d++) {
          final rect = bpmSpec.glyphs['$d'];
          expect(rect, isNotNull, reason: 'Missing BPM glyph $d');
          expect(rect!.y, 470.0);
          expect(rect.height, 14.0);
          expect(rect.width, greaterThanOrEqualTo(10.0));
          expect(
            rect.x,
            greaterThanOrEqualTo(prevRight),
            reason: 'BPM glyph $d overlaps previous glyph',
          );
          prevRight = rect.x + rect.width;
        }
        // Specifically guard against the old 11px-stride regression where '8'
        // started at x=92 and sliced '7'+'8' together as '{'.
        expect(bpmSpec.glyphs['8']!.x, greaterThanOrEqualTo(99.0));
        expect(
          bpmSpec.glyphs['9']!.x + bpmSpec.glyphs['9']!.width,
          greaterThanOrEqualTo(121.0),
        );

        // Also lock down verified CHU_UI_Common_select_box_00.dds mapping:
        // diffIdx 4 = ULTIMA (black/crimson at (0, 588)),
        // diffIdx 5 = WORLD'S END (rainbow at (442, 588)).
        final ultimaBox = SongSelectArcadeSprites.musicboxBodyForDiff(4);
        final worldsEndBox = SongSelectArcadeSprites.musicboxBodyForDiff(5);
        expect(ultimaBox.name, 'box_ultima');
        expect(ultimaBox.x, 0);
        expect(ultimaBox.y, 588);
        expect(worldsEndBox.name, 'box_worlds_end');
        expect(worldsEndBox.x, 442);
        expect(worldsEndBox.y, 588);
        expect(ultimaBox.x, isNot(equals(worldsEndBox.x)));

        // Verify clean positive measured widths for 2-, 3-, 4-digit & decimal BPMs
        final w90 = ArcadeBitmapNumberPainter.measureWidth(
          text: '90',
          fontSpec: bpmSpec,
          digitHeight: 12.0,
        );
        final w138 = ArcadeBitmapNumberPainter.measureWidth(
          text: '138',
          fontSpec: bpmSpec,
          digitHeight: 12.0,
        );
        final w215 = ArcadeBitmapNumberPainter.measureWidth(
          text: '215',
          fontSpec: bpmSpec,
          digitHeight: 12.0,
        );
        final w1024 = ArcadeBitmapNumberPainter.measureWidth(
          text: '1024',
          fontSpec: bpmSpec,
          digitHeight: 12.0,
        );
        final wDecimal = ArcadeBitmapNumberPainter.measureWidth(
          text: '138.0',
          fontSpec: bpmSpec,
          digitHeight: 12.0,
        );
        expect(w90, greaterThan(14.0));
        expect(w138, greaterThan(w90));
        expect(w215, greaterThan(w90));
        expect(w1024, greaterThan(w138));
        expect(wDecimal, greaterThan(w138));

        // 2. Verify live card pill bounds & zero collision on BPM 138, 215, 90, 1024
        // across both desktop (1920x1080) and compact portrait (412x915) viewports.
        final bpmSongs = <SongEntry>[
          SongEntry(
            musicId: 2001,
            title: 'Bad Apple!! feat. nomico',
            sortName: 'BADAPPLE',
            artist: 'Alstroemeria Records',
            genre: '東方Project',
            versionTag: 'v2_50',
            jacketRelPath: 'data/A000/music/music2001/CHU_UI_Jacket_2001.dds',
            fumens: <int, ChartFumenMeta>{
              3: const ChartFumenMeta(
                diffIdx: 3,
                enabled: true,
                c2sRelPath: 'music2001/0000_03.c2s',
                level: 13,
                levelDecimal: 20,
                notesDesigner: 'SEGA',
                defaultBpm: 138.0,
              ),
            },
          ),
          SongEntry(
            musicId: 2002,
            title: 'Freedom Dive',
            sortName: 'FREEDOMDIVE',
            artist: 'xi',
            genre: 'VARIETY',
            versionTag: 'v2_50',
            jacketRelPath: 'data/A000/music/music2002/CHU_UI_Jacket_2002.dds',
            fumens: <int, ChartFumenMeta>{
              3: const ChartFumenMeta(
                diffIdx: 3,
                enabled: true,
                c2sRelPath: 'music2002/0000_03.c2s',
                level: 14,
                levelDecimal: 90,
                notesDesigner: 'SEGA',
                defaultBpm: 215.0,
              ),
            },
          ),
          SongEntry(
            musicId: 2003,
            title: 'Slow Ballad',
            sortName: 'SLOWBALLAD',
            artist: 'Composer',
            genre: 'POPS & ANIME',
            versionTag: 'v2_50',
            jacketRelPath: 'data/A000/music/music2003/CHU_UI_Jacket_2003.dds',
            fumens: <int, ChartFumenMeta>{
              3: const ChartFumenMeta(
                diffIdx: 3,
                enabled: true,
                c2sRelPath: 'music2003/0000_03.c2s',
                level: 11,
                levelDecimal: 0,
                notesDesigner: 'SEGA',
                defaultBpm: 90.0,
              ),
            },
          ),
          SongEntry(
            musicId: 2004,
            title: 'Hyper Speed WE',
            sortName: 'HYPERSPEED',
            artist: 'WE Team',
            genre: 'イロドリミドリ',
            versionTag: 'v2_50',
            jacketRelPath: 'data/A000/music/music2004/CHU_UI_Jacket_2004.dds',
            isWorldsEnd: true,
            fumens: <int, ChartFumenMeta>{
              5: const ChartFumenMeta(
                diffIdx: 5,
                enabled: true,
                c2sRelPath: 'music2004/0000_05.c2s',
                level: 14,
                levelDecimal: 0,
                notesDesigner: 'WE Staff',
                defaultBpm: 1024.0,
              ),
            },
          ),
        ];

        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (final viewport in const <Size>[
          Size(1920, 1080),
          Size(412, 915),
        ]) {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;

          for (final entry in <(int, int, String)>[
            (2001, 3, '138'),
            (2002, 3, '215'),
            (2003, 3, '90'),
            (2004, 5, '1024'),
          ]) {
            final (musicId, diffIdx, expectedBpm) = entry;
            await tester.pumpWidget(
              _pureWidgetsHost(
                SongSelectScreen(
                  key: ValueKey<String>(
                    'bpm_check_${viewport.width.toInt()}_$musicId',
                  ),
                  songs: bpmSongs,
                  profile: _makeProfile(),
                  initialMusicId: musicId,
                  initialDiffIdx: diffIdx,
                  enableAnimations: false,
                ),
                size: viewport,
              ),
            );
            await tester.pump();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow on viewport=$viewport bpm=$expectedBpm',
            );

            final cardRect =
                tester.getRect(find.byKey(const Key('coverflow_center_card')));
            final diffRect =
                tester.getRect(find.byKey(const Key('center_card_diff_pill')));
            final genreRect = tester.getRect(
              find.byKey(const Key('center_card_genre_label')),
            );
            final bpmPillRect =
                tester.getRect(find.byKey(const Key('center_card_bpm_pill')));
            final bpmDigitsFinder =
                find.byKey(const Key('center_card_bpm_digits'));
            final bpmDigitsWidget =
                tester.widget<ArcadeBitmapNumberText>(bpmDigitsFinder);
            final bpmDigitsRect = tester.getRect(bpmDigitsFinder);

            expect(bpmDigitsWidget.value, expectedBpm);
            // BPM pill stays cleanly inside center card with zero right-edge clipping
            expect(bpmPillRect.left, greaterThanOrEqualTo(cardRect.left));
            expect(bpmPillRect.right, lessThanOrEqualTo(cardRect.right + 0.5));
            // Bitmap digits sit cleanly inside the white BPM pill
            expect(
              bpmDigitsRect.left,
              greaterThanOrEqualTo(bpmPillRect.left - 0.5),
            );
            expect(
              bpmDigitsRect.right,
              lessThanOrEqualTo(bpmPillRect.right + 0.5),
            );
            expect(bpmDigitsRect.width, greaterThan(10.0));
            // Difficulty & genre on the left never collide with the BPM pill on the right
            expect(diffRect.right, lessThanOrEqualTo(bpmPillRect.left));
            expect(genreRect.right, lessThanOrEqualTo(bpmPillRect.left));
          }
        }
      },
    );
  });
}
