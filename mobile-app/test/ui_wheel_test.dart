import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/ui/select/select.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTranslationService implements ChuniTranslationService {
  _FakeTranslationService(this._dict);

  final Map<String, String> _dict;

  @override
  String languageCode = 'zh_CN';

  @override
  int get entryCount => _dict.length;

  @override
  Future<void> loadFromFile(String filePath) async {}

  @override
  String translate(String original) => _dict[original] ?? original;
}

DecodedRgbaImage _makeTestRgba({int width = 4, int height = 4, int seed = 1}) {
  final pixels = Uint8List(width * height * 4);
  for (int i = 0; i < pixels.length; i += 4) {
    pixels[i] = (seed * 37) & 0xFF;
    pixels[i + 1] = (seed * 73) & 0xFF;
    pixels[i + 2] = (seed * 113) & 0xFF;
    pixels[i + 3] = 255;
  }
  return DecodedRgbaImage(pixels: pixels, width: width, height: height);
}

List<SongEntry> _generateCatalog(int count) {
  const genres = [
    'POPS & ANIME',
    'niconico',
    '東方Project',
    'VARIETY',
    'イロドリミドリ',
    'ゲキマイ',
    'ORIGINAL',
  ];
  const versions = ['v2_50', 'v2_40', 'v2_30', 'v2_20'];

  final songs = <SongEntry>[];
  for (int i = 0; i < count; i++) {
    final id = 1000 + i;
    final genre = genres[i % genres.length];
    final version = versions[i % versions.length];
    // Master constants ranging smoothly from 10.0 to 15.4
    final masterTenths = 100 + (i % 55); // 10.0 .. 15.4
    final masLevel = masterTenths ~/ 10;
    final masDec = (masterTenths % 10) * 10; // e.g., 80 => .8

    final fumens = <int, ChartFumenMeta>{
      0: ChartFumenMeta(
        diffIdx: 0,
        enabled: true,
        c2sRelPath: 'music/music$id/${id}_00.c2s',
        level: 3,
        levelDecimal: 0,
        notesDesigner: 'Mapper Basic',
        defaultBpm: 160,
      ),
      1: ChartFumenMeta(
        diffIdx: 1,
        enabled: true,
        c2sRelPath: 'music/music$id/${id}_01.c2s',
        level: 7,
        levelDecimal: 50,
        notesDesigner: 'Mapper Adv',
        defaultBpm: 160,
      ),
      2: ChartFumenMeta(
        diffIdx: 2,
        enabled: true,
        c2sRelPath: 'music/music$id/${id}_02.c2s',
        level: 11,
        levelDecimal: 40,
        notesDesigner: 'Mapper Exp',
        defaultBpm: 160,
      ),
      3: ChartFumenMeta(
        diffIdx: 3,
        enabled: true,
        c2sRelPath: 'music/music$id/${id}_03.c2s',
        level: masLevel,
        levelDecimal: masDec,
        notesDesigner: 'Designer #$i',
        defaultBpm: 185,
      ),
    };

    final hasUlt = i % 10 == 0;
    if (hasUlt) {
      fumens[4] = ChartFumenMeta(
        diffIdx: 4,
        enabled: true,
        c2sRelPath: 'music/music$id/${id}_04.c2s',
        level: 15,
        levelDecimal: 20,
        notesDesigner: 'Ultima Master',
        defaultBpm: 210,
      );
    }

    songs.add(
      SongEntry(
        musicId: id,
        title: i == 0
            ? '業 -善なる神とこの世の悪について-'
            : (i == 1 ? 'Bad Apple!! feat. nomico' : 'Cyber Track #$id'),
        translatedTitle: i == 1 ? '坏苹果' : null,
        sortName: i == 0 ? 'GOU' : 'TRACK_${id.toString().padLeft(4, '0')}',
        artist: i == 0 ? '光吉猛修 vs 穴山大輔' : 'Composer ${i % 40}',
        genre: genre,
        versionTag: version,
        jacketRelPath: 'music/music$id/CHU_UI_Jacket_$id.dds',
        enableUltima: hasUlt,
        firstLock: i == 2,
        fumens: fumens,
        layerSource: i % 5 == 0 ? 'option/A012' : 'A000',
      ),
    );
  }
  return songs;
}

PlayerProfile _makeTestProfile({double b30Floor = 16.0}) {
  final b30 = List<RatingRecord>.generate(
    30,
    (idx) => RatingRecord(
      musicId: 9000 + idx,
      diffIdx: 3,
      songTitle: 'Top Song $idx',
      constant: 14.5,
      bestScore: 1008000,
      rating: b30Floor + (29 - idx) * 0.02, // 30th entry == b30Floor
      rank: 'SSS',
      updatedAtIso: '2026-01-01T00:00:00Z',
    ),
  );
  return PlayerProfile(
    id: 'tester-1',
    displayName: 'CHUNI_ACE',
    accessCode20: '00001234567890123456',
    felicaIdm: '0077B0F971829381',
    totalRating: 16.45,
    best30: b30,
  );
}

void main() {
  group('JacketTextureCache (LRU + Concurrency Throttling)', () {
    test('enforces maxConcurrent = 4 decode throttling across 20 requests',
        () async {
      int inFlightNow = 0;
      int maxObserved = 0;
      final cache = JacketTextureCache(
        maxEntries: 120,
        maxConcurrent: 4,
        decoder: (path) async {
          inFlightNow++;
          if (inFlightNow > maxObserved) maxObserved = inFlightNow;
          await Future<void>.delayed(const Duration(milliseconds: 8));
          inFlightNow--;
          return _makeTestRgba(seed: path.hashCode);
        },
      );

      final futures = <Future<ui.Image?>>[];
      for (int i = 0; i < 20; i++) {
        futures.add(cache.request('jackets/song_$i.dds'));
      }
      final results = await Future.wait(futures);

      expect(results.whereType<ui.Image>().length, 20);
      expect(maxObserved, lessThanOrEqualTo(4));
      expect(cache.peakConcurrentDecodes, lessThanOrEqualTo(4));
      expect(cache.length, 20);
      cache.dispose();
    });

    test('evicts LRU textures beyond capacity and disposes GPU handles',
        () async {
      final cache = JacketTextureCache(
        maxEntries: 5,
        maxConcurrent: 4,
        decoder: (path) async => _makeTestRgba(seed: path.hashCode),
      );

      final decoded = <String, ui.Image>{};
      for (int i = 0; i < 8; i++) {
        final key = 'jackets/item_$i.dds';
        final img = await cache.request(key);
        expect(img, isNotNull);
        decoded[key] = img!;
        // Touch item_0 right before item_5 would evict it so item_1 is evicted instead
        if (i == 4) {
          expect(cache.getCached('jackets/item_0.dds'), isNotNull);
        }
      }

      expect(cache.length, 5);
      expect(cache.evictionCount, 3);
      // item_0 was touched at i==4, so items 1, 2, 3 should be evicted
      expect(cache.containsKey('jackets/item_1.dds'), isFalse);
      expect(cache.containsKey('jackets/item_2.dds'), isFalse);
      expect(cache.containsKey('jackets/item_3.dds'), isFalse);
      expect(decoded['jackets/item_1.dds']!.debugDisposed, isTrue);
      expect(decoded['jackets/item_2.dds']!.debugDisposed, isTrue);
      expect(decoded['jackets/item_3.dds']!.debugDisposed, isTrue);
      // Most recent items remain live
      expect(cache.containsKey('jackets/item_7.dds'), isTrue);
      expect(decoded['jackets/item_7.dds']!.debugDisposed, isFalse);

      cache.dispose();
      expect(decoded['jackets/item_7.dds']!.debugDisposed, isTrue);
    });
  });

  group('CatalogFilterController (2,000 songs filter, search, rating preview)',
      () {
    late List<SongEntry> catalog2000;
    late _FakeTranslationService translator;
    late PlayerProfile profile;
    late CatalogFilterController controller;

    setUp(() {
      catalog2000 = _generateCatalog(2000);
      translator = _FakeTranslationService({
        '業 -善なる神とこの世の悪について-': '业 -关于善神与世间之恶-',
        '東方Project': '东方Project',
      });
      profile = _makeTestProfile(b30Floor: 16.0);
      controller = CatalogFilterController(
        songs: catalog2000,
        translationService: translator,
        profile: profile,
        bestRecords: {
          CatalogFilterController.recordKey(1000, 3): const RatingRecord(
            musicId: 1000,
            diffIdx: 3,
            songTitle: '業 -善なる神とこの世の悪について-',
            constant: 14.8,
            bestScore: 1008200,
            rating: 16.87,
            rank: 'SSS',
            isFullCombo: true,
            updatedAtIso: '2026-01-01T00:00:00Z',
          ),
        },
      );
    });

    tearDown(() {
      controller.dispose();
    });

    test('filters 2,000 songs by exact decimal constant range 13.0~15.4 fast',
        () {
      controller.setSelectedDifficulty(3);
      controller.setConstantRange(13.0, 15.4);

      expect(controller.filteredSongCount, greaterThan(0));
      expect(controller.filteredSongCount, lessThan(2000));
      for (final song in controller.filteredSongs) {
        final mas = song.fumenFor(3);
        expect(mas, isNotNull);
        expect(mas!.constant, greaterThanOrEqualTo(13.0 - 1e-6));
        expect(mas.constant, lessThanOrEqualTo(15.4 + 1e-6));
      }
      // Must be millisecond-level (< 100ms even in unoptimized debug VM)
      expect(controller.lastFilterDurationUs, lessThan(100000));
    });

    test('matches translatedTitle, translationService, artist, and sortName',
        () {
      // Matches via ChuniTranslationService
      controller.setSearchQuery('善神与世间之恶');
      expect(controller.filteredSongs.map((e) => e.musicId), contains(1000));

      // Matches via SongEntry.translatedTitle
      controller.setSearchQuery('坏苹果');
      expect(controller.filteredSongs.map((e) => e.musicId), contains(1001));

      // Matches via sortName
      controller.setSearchQuery('GOU');
      expect(controller.filteredSongs.map((e) => e.musicId), contains(1000));

      // Matches via artist
      controller.setSearchQuery('穴山大輔');
      expect(controller.filteredSongs.map((e) => e.musicId), contains(1000));
    });

    test('supports genre localization, version filter, and sorting', () {
      expect(controller.localizedGenreLabel('東方Project'), '东方Project');

      controller.setGenre('東方Project');
      expect(controller.filteredSongs, isNotEmpty);
      expect(
        controller.filteredSongs.every((s) => s.genre == '東方Project'),
        isTrue,
      );

      controller.setVersionTag('v2_50');
      expect(
        controller.filteredSongs.every((s) => s.versionTag == 'v2_50'),
        isTrue,
      );

      controller.setSort(CatalogSortField.constant, ascending: false);
      for (int i = 1; i < controller.filteredSongs.length; i++) {
        final prev = controller.filteredSongs[i - 1].fumenFor(3)!.constant;
        final curr = controller.filteredSongs[i].fumenFor(3)!.constant;
        expect(prev, greaterThanOrEqualTo(curr));
      }
    });

    test('enforces career mode lock vs free play all songs', () {
      final lockedSong = catalog2000[2]; // firstLock == true
      expect(lockedSong.firstLock, isTrue);

      // Free play unlocks everything
      controller.setPlayMode(PlayMode.freePlayAllSongs);
      expect(controller.isSongLocked(lockedSong), isFalse);

      // Career mode locks firstLock song unless unlocked
      controller.setPlayMode(PlayMode.careerProgression);
      expect(controller.isSongLocked(lockedSong), isTrue);

      controller.updateContext(unlockedMusicIds: {lockedSong.musicId});
      expect(controller.isSongLocked(lockedSong), isFalse);
    });

    test('computes exact S/SS/SSS/SSS+ RatingGainPreview relative to B30 floor',
        () {
      // Constant 14.8 against B30 floor 16.00 (song not in B30)
      final preview = RatingGainPreview.compute(
        constant: 14.8,
        musicId: 1234,
        diffIdx: 3,
        profile: profile,
      );

      expect(preview.b30Floor, closeTo(16.0, 1e-6));
      expect(preview.tiers.length, 4);

      final s = preview.tiers[0];
      final ss = preview.tiers[1];
      final sss = preview.tiers[2];
      final sssPlus = preview.tiers[3];

      expect(s.rankLabel, 'S');
      expect(s.singleRating, closeTo(14.80, 1e-6));
      expect(s.isImproved, isFalse);

      expect(ss.rankLabel, 'SS');
      expect(ss.singleRating, closeTo(15.80, 1e-6));
      expect(ss.isImproved, isFalse);

      expect(sss.rankLabel, 'SSS');
      expect(sss.singleRating, closeTo(16.80, 1e-6));
      expect(sss.deltaVsB30Floor, closeTo(0.80, 1e-6));
      expect(sss.estimatedTotalDelta, closeTo(0.80 / 50.0, 1e-6));
      expect(sss.isImproved, isTrue);

      expect(sssPlus.rankLabel, 'SSS+');
      expect(sssPlus.singleRating, closeTo(16.95, 1e-6));
      expect(sssPlus.deltaVsB30Floor, closeTo(0.95, 1e-6));
      expect(sssPlus.estimatedTotalDelta, closeTo(0.95 / 50.0, 1e-6));
      expect(sssPlus.isImproved, isTrue);
    });
  });

  group('SongSelectScreen Widget (120fps Virtualization & Interactions)', () {
    testWidgets(
        'virtualizes 2,000 songs, supports localized search, difficulty switch, and callbacks',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final catalog = _generateCatalog(2000);
      final translator = _FakeTranslationService({
        '業 -善なる神とこの世の悪について-': '业 -关于善神与世间之恶-',
        '東方Project': '东方Project',
      });
      final profile = _makeTestProfile(b30Floor: 15.80);

      SongEntry? startedSong;
      int? startedDiff;
      int prepClicks = 0;
      int backClicks = 0;

      final sw = Stopwatch()..start();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildChuniTheme(),
          home: SongSelectScreen(
            songs: catalog,
            translationService: translator,
            profile: profile,
            initialMusicId: 1000,
            initialDiffIdx: 3,
            enableAnimations: false,
            onStartPlay: (s, d) {
              startedSong = s;
              startedDiff = d;
            },
            onOpenPrepDrawer: () => prepClicks++,
            onBackToTitle: () => backClicks++,
          ),
        ),
      );
      await tester.pump();
      sw.stop();

      // 1. Virtualization assertion: out of 2,000 songs, only <= 9 horizontal coverflow cards are built!
      final builtCardsCount = find
          .byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>)
                    .value
                    .startsWith('coverflow_card_'),
          )
          .evaluate()
          .length;
      expect(builtCardsCount, greaterThan(0));
      expect(builtCardsCount, lessThanOrEqualTo(9));
      expect(find.text('2000 / 2000'), findsOneWidget);

      // 2. Rapid horizontal drag through 2,000-song 3D coverflow stays virtualized
      await tester.drag(
        find.byKey(const Key('arcade_coverflow_gesture_area')),
        const Offset(-420, 0),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final builtAfterScroll = find
          .byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>)
                    .value
                    .startsWith('coverflow_card_'),
          )
          .evaluate()
          .length;
      expect(builtAfterScroll, lessThanOrEqualTo(9));

      // Jump back to song 1000 (which has ULT enabled, WE disabled) via scrubber left edge
      await tester.tapAt(
        tester.getTopLeft(find.byKey(const Key('coverflow_scrubber_bar'))) +
            const Offset(0.0, 10.0),
      );
      await tester.pump();

      // 3. Difficulty switching: song 1000 has ULT (diffIdx 4) enabled, WE (5) disabled
      expect(find.byKey(const Key('rating_preview_panel')), findsOneWidget);
      await tester.tap(find.byKey(const Key('diff_pill_4')));
      await tester.pump();
      expect(find.text('ULT  15.2'), findsOneWidget);

      // Unavailable WE (5) is not selectable on song 1000
      expect(find.byKey(const Key('diff_pill_5')), findsNothing);

      // Tap DECIDE / PLAY -> triggers onStartPlay(song 1000, diffIdx 4)
      await tester.tap(find.byKey(const Key('start_play_button')));
      await tester.pump();
      expect(startedSong?.musicId, 1000);
      expect(startedDiff, 4);

      // 4. Localized search via pure-EditableText arcade filter drawer
      await tester.tap(find.byKey(const Key('btn_open_filter_drawer')));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('song_search_field')), '坏苹果');
      await tester.pump();
      expect(find.text('1 / 2000'), findsWidgets);
      await tester.tap(find.byKey(const Key('btn_close_filter_drawer')));
      await tester.pump();
      expect(find.text('Bad Apple!! feat. nomico'), findsWidgets);

      // 5. Arcade lobby action callbacks fire cleanly & zero dev/engineering buttons exist
      expect(find.byKey(const Key('btn_network_pack')), findsNothing);
      expect(find.byKey(const Key('btn_wireless_ctrl')), findsNothing);
      expect(find.byKey(const Key('btn_calibration')), findsNothing);
      await tester.tap(find.byKey(const Key('btn_prep_drawer')));
      await tester.tap(find.byKey(const Key('back_to_title_button')));
      await tester.pump();

      expect(prepClicks, 1);
      expect(backClicks, 1);
    });

    testWidgets('renders cleanly on compact portrait viewport without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final catalog = _generateCatalog(60);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildChuniTheme(),
          home: SongSelectScreen(
            songs: catalog,
            profile: _makeTestProfile(),
            playMode: PlayMode.careerProgression,
            initialMusicId: 1002, // locked song in career mode
            enableAnimations: false,
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('LOCKED (CAREER)'), findsOneWidget);
    });

    testWidgets(
        'SongJacketView shows gradient placeholder then swaps to decoded RawImage',
        (tester) async {
      final testImage = await tester.runAsync(() => createTestImage(width: 8, height: 8));
      expect(testImage, isNotNull);
      addTearDown(() => testImage!.dispose());

      final decodeGate = Completer<DecodedRgbaImage?>();
      final cache = JacketTextureCache(
        decoder: (path) => decodeGate.future,
        imageFactory: (_) async => testImage!.clone(),
      );
      addTearDown(cache.dispose);

      final song = _generateCatalog(1).first;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SongJacketView(
                song: song,
                diffIdx: 3,
                cache: cache,
                size: 120,
              ),
            ),
          ),
        ),
      );

      // Initially renders gradient placeholder while async decode is in flight
      expect(find.byType(SongJacketPlaceholder), findsOneWidget);
      expect(find.byType(RawImage), findsNothing);

      // Complete decoder and pump frame
      decodeGate.complete(_makeTestRgba(width: 8, height: 8, seed: 42));
      await tester.pump();
      await tester.pump();

      expect(find.byType(RawImage), findsOneWidget);
      expect(find.byType(SongJacketPlaceholder), findsNothing);
    });

    testWidgets(
        'Optional DDS stage backdrop and character portrait load when present and fallback gracefully when missing',
        (tester) async {
      final testImage = await tester.runAsync(() => createTestImage(width: 8, height: 8));
      expect(testImage, isNotNull);
      addTearDown(() => testImage!.dispose());

      // Case 1: Native DDS stage & character present
      final cachePresent = JacketTextureCache(
        decoder: (path) async {
          if (path == ChuniArtworkPaths.defaultStageRelPath ||
              path == ChuniArtworkPaths.defaultCharacterRelPath) {
            return _makeTestRgba(width: 8, height: 8, seed: 7);
          }
          return null;
        },
        imageFactory: (_) async => testImage!.clone(),
      );
      addTearDown(cachePresent.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChuniStageBackdropLayer(
              cache: cachePresent,
              child: Center(
                child: ChuniCharacterBadgeAvatar(
                  characterId: 0,
                  cache: cachePresent,
                  size: 40,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byType(RawImage), findsNWidgets(2));

      // Case 2: All DDS missing -> graceful fallback without exception
      final cacheMissing = JacketTextureCache(
        decoder: (_) async => null,
      );
      addTearDown(cacheMissing.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChuniStageBackdropLayer(
              cache: cacheMissing,
              child: Center(
                child: ChuniCharacterBadgeAvatar(
                  characterId: 99,
                  cache: cacheMissing,
                  size: 40,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(RawImage), findsNothing);
      expect(find.byType(ChuniCharacterBadgeAvatar), findsOneWidget);
      expect(find.byType(Icon), findsNothing);
    });
  });
}
