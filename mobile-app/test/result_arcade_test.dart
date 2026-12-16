import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/core_types/interfaces.dart';
import 'package:chuniport_mobile/core_types/models.dart';
import 'package:chuniport_mobile/ui/result/result.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ui.Image> _makeSyntheticImage(int width, int height, int rgbaHex) async {
  final pixels = Uint8List(width * height * 4);
  final r = (rgbaHex >> 24) & 0xFF;
  final g = (rgbaHex >> 16) & 0xFF;
  final b = (rgbaHex >> 8) & 0xFF;
  final a = rgbaHex & 0xFF;
  for (int i = 0; i < pixels.length; i += 4) {
    pixels[i] = r;
    pixels[i + 1] = g;
    pixels[i + 2] = b;
    pixels[i + 3] = a;
  }
  return ArcadeDdsExtractor.rgbaToUiImage(
    DecodedRgbaImage(pixels: pixels, width: width, height: height),
  );
}

PlayResult _sampleSssPlusResult({
  int score = 1009850,
  String rank = 'SSS+',
  bool isFullCombo = true,
  bool isAllJustice = true,
  int justice = 4,
  int attack = 0,
  int miss = 0,
  List<double>? deltas,
}) {
  return PlayResult(
    musicId: 2450,
    diffIdx: 3,
    songTitle: 'Contrapasso -paradiso-',
    constant: 14.8,
    score: score,
    rank: rank,
    singleRating: 16.95,
    maxCombo: 1842,
    totalNotes: 1842,
    justiceCritical: 1838,
    justice: justice,
    attack: attack,
    miss: miss,
    fastCount: 28,
    lateCount: 12,
    isFullCombo: isFullCombo,
    isAllJustice: isAllJustice,
    deltaHistoryMs: deltas ??
        const <double>[
          -18.0,
          -12.0,
          -6.0,
          -4.0,
          -2.0,
          0.0,
          2.0,
          -22.0,
          19.0,
          -3.0,
          -1.5,
          -5.5,
          12.0,
          -36.0,
          4.0,
        ],
    playedAtIso: '2026-12-16T09:00:00Z',
    syncedOnline: true,
  );
}

PlayerProfile _sampleProfile({double totalRating = 16.85}) {
  final best30 = <RatingRecord>[
    const RatingRecord(
      musicId: 2450,
      diffIdx: 3,
      songTitle: 'Contrapasso -paradiso-',
      constant: 14.8,
      bestScore: 1009850,
      rating: 16.95,
      rank: 'SSS+',
      isFullCombo: true,
      isAllJustice: true,
      updatedAtIso: '2026-12-16T09:00:00Z',
    ),
    const RatingRecord(
      musicId: 1099,
      diffIdx: 3,
      songTitle: 'TiamaT:F minor',
      constant: 14.9,
      bestScore: 1008900,
      rating: 17.04,
      rank: 'SSS',
      isFullCombo: true,
      updatedAtIso: '2026-12-15T12:00:00Z',
    ),
  ];
  final new20 = <RatingRecord>[
    const RatingRecord(
      musicId: 3001,
      diffIdx: 3,
      songTitle: 'X-VERSE Overture',
      constant: 14.6,
      bestScore: 1009200,
      rating: 16.75,
      rank: 'SSS+',
      isNewVersion: true,
      isFullCombo: true,
      updatedAtIso: '2026-12-16T08:00:00Z',
    ),
  ];
  return PlayerProfile(
    id: 'p1',
    displayName: 'CHUNIMATE',
    accessCode20: '00001234567890123456',
    felicaIdm: '0077B0F971829381',
    characterId: 1,
    characterName: 'Chuni Penguin',
    skillId: 1,
    skillName: 'Gauge Boost +',
    totalRating: totalRating,
    best30: best30,
    new20: new20,
    playCount: 42,
  );
}

Widget _wrapPureWidgetsHost(Widget child, {Size size = const Size(1280, 720)}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: MediaQuery(
      data: MediaQueryData(size: size),
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: child,
      ),
    ),
  );
}

void main() {
  group('ResultAtlasSpecs & ResultTimingAnalysis unit checks', () {
    test('giant score tier color rows match specs/authentic_ui_blueprint.md §3.3', () {
      expect(ResultAtlasSpecs.scoreColorRowForScore(1010000), 4); // Platinum (SSS+)
      expect(ResultAtlasSpecs.scoreColorRowForScore(1009000), 4);
      expect(ResultAtlasSpecs.scoreColorRowForScore(1008999), 3); // Gold (SSS/SS+)
      expect(ResultAtlasSpecs.scoreColorRowForScore(1005000), 3);
      expect(ResultAtlasSpecs.scoreColorRowForScore(1004999), 2); // Silver (SS)
      expect(ResultAtlasSpecs.scoreColorRowForScore(1000000), 2);
      expect(ResultAtlasSpecs.scoreColorRowForScore(999999), 1); // Bronze (S/S+)
      expect(ResultAtlasSpecs.scoreColorRowForScore(975000), 1);
      expect(ResultAtlasSpecs.scoreColorRowForScore(974999), 0); // Normal
    });

    test('10-tier Result Rating bitmap font rows cover y=144..702 accurately', () {
      final lowSpec = ResultAtlasSpecs.resultRatingFontSpec(2.50);
      expect(lowSpec.glyphs['0']!.y, 144.0);
      expect(lowSpec.glyphs['0']!.width, 46.0);
      expect(lowSpec.glyphs['0']!.height, 62.0);
      expect(lowSpec.glyphs['.']!.x, 481.0);
      expect(lowSpec.glyphs['.']!.y, 178.0);

      final rainbowSpec = ResultAtlasSpecs.resultRatingFontSpec(16.85);
      expect(rainbowSpec.glyphs['9']!.y, 640.0);
      expect(rainbowSpec.glyphs['9']!.x, 9 * 47.0);

      final kiwamiSpec = ResultAtlasSpecs.resultRatingFontSpec(17.15);
      expect(kiwamiSpec.glyphs['0']!.y, 702.0);
      expect(ResultAtlasSpecs.ratingBackingPlateFor(17.15).y, 475.0);
    });

    test('4-color judge breakdown font specs match y=32,60,88,116', () {
      expect(ResultAtlasSpecs.judgeCountFontSpec(JudgeKind.justiceCritical).glyphs['0']!.y, 32.0);
      expect(ResultAtlasSpecs.judgeCountFontSpec(JudgeKind.justice).glyphs['0']!.y, 60.0);
      expect(ResultAtlasSpecs.judgeCountFontSpec(JudgeKind.attack).glyphs['0']!.y, 88.0);
      expect(ResultAtlasSpecs.judgeCountFontSpec(JudgeKind.miss).glyphs['0']!.y, 116.0);
    });

    test('ResultTimingAnalysis computes 7-column Fast/Late distribution and offset suggestion', () {
      // Complete delta history (totalJudged == deltas.length)
      final fullResult = PlayResult(
        musicId: 2450,
        diffIdx: 3,
        songTitle: 'Test',
        constant: 14.8,
        score: 1005000,
        rank: 'SS+',
        singleRating: 16.3,
        maxCombo: 9,
        totalNotes: 9,
        justiceCritical: 5,
        justice: 2,
        attack: 2,
        miss: 0,
        fastCount: 3,
        lateCount: 3,
        isFullCombo: true,
        isAllJustice: false,
        deltaHistoryMs: const <double>[-72, -45, -22, -4, 0, 5, 24, 50, 75],
        playedAtIso: '2026-12-16T09:00:00Z',
      );
      final analysis = ResultTimingAnalysis.fromResult(fullResult);
      expect(analysis.sampleCount, 9);
      expect(analysis.sevenColumnCounts, <int>[1, 1, 1, 3, 1, 1, 1]);
      expect(analysis.meanMs, closeTo(1.22, 0.05));
      expect(analysis.suggestedOffsetDeltaMs, closeTo(-1.2, 0.1));

      // Sparse deltaHistoryMs (e.g. 20 samples vs 1480 judged notes, 16 FAST / 32 LATE)
      // must reconcile 7-bar totals so FAST bars == 16, LATE bars == 32, total == 1480.
      final sparseResult = PlayResult(
        musicId: 893,
        diffIdx: 3,
        songTitle: 'Giselle',
        constant: 15.1,
        score: 1009420,
        rank: 'SSS+',
        singleRating: 17.25,
        maxCombo: 1480,
        totalNotes: 1480,
        justiceCritical: 1432,
        justice: 48,
        attack: 0,
        miss: 0,
        fastCount: 16,
        lateCount: 32,
        isFullCombo: true,
        isAllJustice: true,
        deltaHistoryMs: const <double>[-4, -2, 0, 3, 5, 8, 12, 18],
        playedAtIso: '2026-12-16T09:00:00Z',
      );
      final reconciled = ResultTimingAnalysis.fromResult(sparseResult);
      final cols = reconciled.sevenColumnCounts;
      expect(cols[0] + cols[1] + cols[2], 16);
      expect(cols[4] + cols[5] + cols[6], 32);
      expect(cols.fold<int>(0, (a, b) => a + b), 1480);
    });

    test('Round 1 QA sprite crops and partner name sanitizer are pixel-verified', () {
      // Rainbow 'S' crop[25] and '+' crop[36] in CHU_UI_Result_Rank_00.dds
      expect(ResultAtlasSpecs.rankSCrop.x, 276.0);
      expect(ResultAtlasSpecs.rankSCrop.y, 502.0);
      expect(ResultAtlasSpecs.rankSCrop.width, 146.0);
      expect(ResultAtlasSpecs.rankSCrop.height, 176.0);
      expect(ResultAtlasSpecs.rankPlusCrop.x, 808.0);
      expect(ResultAtlasSpecs.rankPlusCrop.y, 228.0);

      // Earned golden CLEAR stamp is row 6 (y=268), NOT empty spacer row 5 (y=224)
      expect(ArcadeResultClearStamp.clear.hasBatchSprite, isTrue);
      expect(ArcadeResultClearStamp.clear.spriteRect.y, 268.0);
      expect(ArcadeResultClearStamp.failed.hasBatchSprite, isFalse);

      // Raw A000 partner ID sanitizer
      expect(
        ResultAtlasSpecs.friendlyCharacterName('chara0001_00'),
        isNot(contains('chara0001')),
      );
      expect(
        ResultAtlasSpecs.friendlyCharacterName('Chuni Penguin'),
        'Chuni Penguin',
      );
    });

    test('ArcadeRankStamp slamScaleFor peaks at 2.4x and settles at 1.0x', () {
      expect(ArcadeRankStamp.slamScaleFor(0.0), closeTo(2.4, 0.001));
      expect(ArcadeRankStamp.slamScaleFor(0.72), closeTo(0.94, 0.01));
      expect(ArcadeRankStamp.slamScaleFor(1.0), closeTo(1.0, 0.001));
    });
  });

  group('ArcadeResultScreen widget & audio verification (pure widgets.dart)', () {
    testWidgets(
      'renders giant bitmap score, SSS+ rank stamp, character portrait, Fast/Late bar, and Rating delta immediately with skipEntryAnimations',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final atlas = ArcadeTextureAtlas(autoDetectDefaultDirs: false);
        final audio = ChuniAudioEngine(enableHardwareAudio: false);
        addTearDown(() {
          atlas.dispose();
          audio.dispose();
        });

        double? appliedOffset;
        int retryTaps = 0;
        int nextTaps = 0;

        final result = _sampleSssPlusResult();
        final profile = _sampleProfile(totalRating: 16.85);
        const song = SongEntry(
          musicId: 2450,
          title: 'Contrapasso -paradiso-',
          artist: 't+pazolite',
          genre: 'ORIGINAL',
          fumens: <int, ChartFumenMeta>{},
        );

        await tester.pumpWidget(
          _wrapPureWidgetsHost(
            ArcadeResultScreen(
              result: result,
              song: song,
              profile: profile,
              previousBestScore: 1006400,
              previousProfileRating: 16.72,
              currentJudgeOffsetMs: -1.5,
              atlas: atlas,
              audioEngine: audio,
              skipEntryAnimations: true,
              headerBar: const SizedBox(
                key: Key('custom_arcade_header_bar'),
                height: 120,
              ),
              onApplyJudgeOffsetSuggestion: (val) => appliedOffset = val,
              onRetry: () => retryTaps++,
              onReturnToSelect: () => nextTaps++,
            ),
          ),
        );
        await tester.pump();

        // Top custom header slot mounted cleanly
        expect(find.byKey(const Key('custom_arcade_header_bar')), findsOneWidget);

        // Bright sunlit X-VERSE backdrop & left character stage
        expect(find.byKey(const Key('arcade_result_sky_backdrop')), findsOneWidget);
        expect(find.byKey(const Key('arcade_result_character_stage')), findsOneWidget);
        expect(find.text('Chuni Penguin'), findsOneWidget);

        // Song Info Banner with slanted difficulty tag, decimal constant, title & artist
        expect(find.byKey(const Key('arcade_result_song_jacket')), findsOneWidget);
        expect(find.text('MAS  14.8'), findsOneWidget);
        expect(find.text('Contrapasso -paradiso-'), findsOneWidget);
        expect(find.text('t+pazolite'), findsOneWidget);

        // Giant Authentic Bitmap Score + NEW RECORD + Score Delta + Rank Stamp + Ribbons
        final scoreWidget = tester.widget<ArcadeBitmapNumberText>(
          find.byKey(const Key('arcade_result_giant_score')),
        );
        expect(scoreWidget.value, '1,009,850');
        expect(find.byKey(const Key('arcade_result_new_record_badge')), findsOneWidget);
        expect(find.byKey(const Key('arcade_result_score_delta_badge')), findsOneWidget);
        expect(find.byKey(const Key('arcade_result_rank_stamp')), findsOneWidget);
        expect(find.text('SSS+'), findsWidgets);
        expect(find.byKey(const Key('arcade_result_clear_stamp_CLEAR')), findsOneWidget);
        expect(find.byKey(const Key('arcade_result_combo_honor_allJustice')), findsOneWidget);

        // Judge Breakdown (JC/J/A/M + Max Combo)
        expect(find.byKey(const Key('arcade_result_judge_panel')), findsOneWidget);
        expect(find.text('JUSTICE CRITICAL'), findsOneWidget);
        expect(find.text('JUSTICE'), findsOneWidget);
        expect(find.text('ATTACK'), findsOneWidget);
        expect(find.text('MISS'), findsOneWidget);
        final maxComboWidget = tester.widget<ArcadeBitmapNumberText>(
          find.byKey(const Key('arcade_result_max_combo_digits')),
        );
        expect(maxComboWidget.value, '1842');
        // Ensures white y=0 NUM_00 digits are explicitly tinted dark ink (never white-on-white)
        expect(maxComboWidget.tintColor, ArcadeXversePalette.xverseInk);

        // Embedded Fast/Late Bias Bar + one-tap Judge Offset auto-apply
        expect(find.byKey(const Key('arcade_result_fast_late_panel')), findsOneWidget);
        expect(find.byKey(const Key('arcade_result_fast_late_histogram')), findsOneWidget);
        expect(find.byKey(const Key('arcade_result_fast_late_skew_bar')), findsOneWidget);
        expect(find.byKey(const Key('arcade_result_mean_offset_readout')), findsOneWidget);

        await tester.tap(find.byKey(const Key('arcade_result_apply_offset_btn')));
        await tester.pump();
        expect(appliedOffset, isNotNull);
        expect(find.text('OFFSET APPLIED'), findsOneWidget);

        // Rating Delta Panel (16.72 -> 16.85, +0.13, Single Song 16.95)
        expect(find.byKey(const Key('arcade_result_rating_panel')), findsOneWidget);
        expect(find.text('16.72 → 16.85'), findsOneWidget);
        expect(
          tester
              .widget<ArcadeBitmapNumberText>(
                find.byKey(const Key('arcade_result_profile_rating_digits')),
              )
              .value,
          '16.85',
        );
        expect(find.byKey(const Key('arcade_result_rating_delta_badge')), findsOneWidget);
        expect(
          tester
              .widget<ArcadeBitmapNumberText>(
                find.byKey(const Key('arcade_result_rating_delta_digits')),
              )
              .value,
          '+0.13',
        );
        expect(
          tester
              .widget<ArcadeBitmapNumberText>(
                find.byKey(const Key('arcade_result_single_rating_digits')),
              )
              .value,
          '16.95',
        );

        // Expandable pure-widgets Best 30 / New 20 Drawer
        expect(find.byKey(const Key('arcade_result_rating_drawer')), findsNothing);
        await tester.tap(find.byKey(const Key('arcade_result_open_rating_drawer_btn')));
        await tester.pump();
        expect(find.byKey(const Key('arcade_result_rating_drawer')), findsOneWidget);
        expect(find.text('TiamaT:F minor'), findsOneWidget);

        // Switch to New 20 tab
        await tester.tap(find.byKey(const Key('arcade_result_drawer_tab_n20')));
        await tester.pump();
        expect(find.text('X-VERSE Overture'), findsOneWidget);

        // Close drawer
        await tester.tap(find.byKey(const Key('arcade_result_close_rating_drawer_btn')));
        await tester.pump();
        expect(find.byKey(const Key('arcade_result_rating_drawer')), findsNothing);

        // Bottom slanted RETRY and NEXT / SONG SELECT buttons
        await tester.tap(find.byKey(const Key('arcade_result_btn_retry')));
        await tester.pump();
        expect(retryTaps, 1);

        await tester.tap(find.byKey(const Key('arcade_result_btn_next')));
        await tester.pump();
        expect(nextTaps, 1);

        // Audio choreography verification (BGM, rankStamp, ratingUp — zero mismatched voices)
        expect(audio.activeSystemBgm, ArcadeBgmKind.resultClear);
        expect(audio.lastTriggeredVoice, isNull);
        expect(audio.triggeredVoiceCount, 0);
        expect(audio.triggeredSfxCount, greaterThanOrEqualTo(2));
      },
    );

    testWidgets(
      'animates score count-up, slam-in rank stamp, and audio triggers over entry timeline',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final atlas = ArcadeTextureAtlas(autoDetectDefaultDirs: false);
        final audio = ChuniAudioEngine(enableHardwareAudio: false);
        addTearDown(() {
          atlas.dispose();
          audio.dispose();
        });

        final fcResult = _sampleSssPlusResult(
          score: 1005400,
          rank: 'SS+',
          isFullCombo: true,
          isAllJustice: false,
          attack: 2,
        );

        await tester.pumpWidget(
          _wrapPureWidgetsHost(
            ArcadeResultScreen(
              result: fcResult,
              profile: _sampleProfile(totalRating: 16.50),
              previousProfileRating: 16.45,
              atlas: atlas,
              audioEngine: audio,
              skipEntryAnimations: false,
            ),
          ),
        );

        // At t = 0, score starts at 0 and rank stamp SFX hasn't fired yet
        expect(
          tester
              .widget<ArcadeBitmapNumberText>(
                find.byKey(const Key('arcade_result_giant_score')),
              )
              .value,
          '0',
        );
        expect(audio.triggeredVoiceCount, 0);

        // Advance past rank slam & rating delta (1200ms)
        await tester.pump(const Duration(milliseconds: 520));
        await tester.pump(const Duration(milliseconds: 700));

        expect(
          tester
              .widget<ArcadeBitmapNumberText>(
                find.byKey(const Key('arcade_result_giant_score')),
              )
              .value,
          '1,005,400',
        );
        expect(audio.activeSystemBgm, ArcadeBgmKind.resultClear);
        expect(audio.lastTriggeredVoice, isNull);
        expect(audio.triggeredVoiceCount, 0);
        expect(audio.lastTriggeredSfx, SfxKind.ratingUp);
      },
    );

    testWidgets(
      'renders real DDS composer branches for portrait mask, rank stamp, and fail BGM cleanly',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final images = (await tester.runAsync(() async {
          return <ui.Image>[
            await _makeSyntheticImage(128, 128, 0xFFCC44FF),
            await _makeSyntheticImage(128, 4, 0xFFFFFFFF),
            await _makeSyntheticImage(1024, 1024, 0xFFE100FF),
          ];
        }))!;
        final portrait = images[0];
        final mask = images[1];
        final rankSheet = images[2];
        addTearDown(() {
          portrait.dispose();
          mask.dispose();
          rankSheet.dispose();
        });

        await tester.pumpWidget(
          _wrapPureWidgetsHost(
            Row(
              children: <Widget>[
                Expanded(
                  child: FittedBox(
                    child: ArcadeResultCharacterStage(
                      characterName: 'Neon Valkyrie',
                      portraitImage: portrait,
                      maskImage: mask,
                      entryProgress: 1.0,
                      loopPhase: 0.2,
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: ArcadeRankStamp(
                      rank: 'SSS+',
                      rankAtlasImage: rankSheet,
                      slamProgress: 1.0,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const Key('arcade_result_character_dds_image')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('arcade_result_rank_dds_painter')),
          findsOneWidget,
        );

        // Verify fail BGM selection & zero mismatched fail voice
        final failAudio = ChuniAudioEngine(enableHardwareAudio: false);
        final atlas = ArcadeTextureAtlas(autoDetectDefaultDirs: false);
        addTearDown(() {
          atlas.dispose();
          failAudio.dispose();
        });

        final failResult = _sampleSssPlusResult(
          score: 420000,
          rank: 'D',
          isFullCombo: false,
          isAllJustice: false,
          miss: 180,
        );

        await tester.pumpWidget(
          _wrapPureWidgetsHost(
            ArcadeResultScreen(
              result: failResult,
              previousBestScore: 950000,
              atlas: atlas,
              audioEngine: failAudio,
              skipEntryAnimations: true,
            ),
          ),
        );
        await tester.pump();

        expect(failAudio.activeSystemBgm, ArcadeBgmKind.resultFail);
        expect(failAudio.lastTriggeredVoice, isNull);
        expect(failAudio.triggeredVoiceCount, 0);
        expect(find.byKey(const Key('arcade_result_clear_stamp_FAILED')), findsOneWidget);
      },
    );
  });

  group('Anti-AI-Slop & Zero-Material Static Enforcement', () {
    test('lib/ui/result/ contains zero Material imports, Material widgets, or dark #070A14 panels', () {
      final dir = Directory('lib/ui/result');
      expect(dir.existsSync(), isTrue);
      final dartFiles = dir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();
      expect(dartFiles, isNotEmpty);

      final banned = RegExp(
        r"package:flutter/material\.dart|AppBar|(?<![A-Za-z])Card\(|ListTile|(?<![A-Za-z])Chip\(|OutlinedButton|ElevatedButton|FloatingActionButton|Icons\.|Scaffold|ExpansionTile|0xFF070A14|0xFF10172A|0xFF162038|ChuniColors\.bgDeep|ChuniColors\.bgPanel|ChuniColors\.bgCard",
      );

      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        final match = banned.firstMatch(content);
        expect(
          match,
          isNull,
          reason:
              'Forbidden Material or dark-backend pattern "${match?.group(0)}" found in ${file.path}',
        );
      }
    });
  });
}
