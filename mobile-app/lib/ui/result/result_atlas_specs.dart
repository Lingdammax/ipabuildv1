import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import '../../core_types/models.dart';

/// Clear stamp categories matching `CHU_UI_Result_score_batch.dds` (512x512,
/// rows 0..4 are unearned pale silhouettes, row 5 is blank spacer, rows 6..10
/// are earned golden/rainbow `272x44` ribbons).
enum ArcadeResultClearStamp {
  failed(-1, 'FAILED', Color(0xFFE11D48), Color(0xFF881337)),
  clear(6, 'CLEAR', Color(0xFFFFD600), Color(0xFFFF9100)),
  hard(7, 'HARD', Color(0xFFFF6D00), Color(0xFFD53F00)),
  brave(8, 'BRAVE', Color(0xFFFFC400), Color(0xFFE68A00)),
  absolute(9, 'ABSOLUTE', Color(0xFF00C8FF), Color(0xFF7C4DFF)),
  catastrophy(10, 'CATASTROPHY', Color(0xFFFF1744), Color(0xFF7C4DFF));

  const ArcadeResultClearStamp(
    this.rowIndex,
    this.label,
    this.primaryColor,
    this.secondaryColor,
  );

  final int rowIndex;
  final String label;
  final Color primaryColor;
  final Color secondaryColor;

  /// Whether this stamp has a dedicated earned ribbon row in
  /// `CHU_UI_Result_score_batch.dds`.
  bool get hasBatchSprite => rowIndex >= 6;

  /// Exact 272x44 source rect inside `CHU_UI_Result_score_batch.dds` (512x512).
  ArcadeSpriteRect get spriteRect => ArcadeSpriteRect(
        x: 4.0,
        y: 4.0 + (rowIndex < 0 ? 6 : rowIndex) * 44.0,
        width: 272.0,
        height: 44.0,
        textureWidth: 512,
        textureHeight: 512,
        name: 'clear_stamp_${name.toLowerCase()}',
      );

  static ArcadeResultClearStamp resolve({
    String? clearLabel,
    required bool isCleared,
  }) {
    final norm = clearLabel?.trim().toUpperCase();
    if (norm != null && norm.isNotEmpty) {
      for (final stamp in values) {
        if (stamp.label == norm) return stamp;
      }
    }
    return isCleared ? ArcadeResultClearStamp.clear : ArcadeResultClearStamp.failed;
  }
}

/// Combo honor ribbon types matching `CHU_UI_Result_01_v16.dds` (2048x1024).
enum ArcadeComboHonorKind {
  none,
  fullCombo,
  allJustice,
  allJusticeCritical,
}

/// Pixel-exact Screen 6 (Result) DDS asset paths, sprite crops, and bitmap font
/// specs from `specs/authentic_ui_blueprint.md` (§2.1, §3.3, §3.4, Screen 6).
class ResultAtlasSpecs {
  ResultAtlasSpecs._();

  // --- Screen 6 DDS Texture Paths ---
  static const String commonBgMate = ArcadeAtlasPresets.commonBgMate;
  static const String commonBgMateCloud =
      'data/surfboard/texture/CHU_UI_Common_BK_00_Mate_cloud.dds';
  static const String commonBgXverse = ArcadeAtlasPresets.commonBgXverse;
  static const String commonBgSun =
      'data/surfboard/texture/CHU_UI_Common_BK_02_sun.dds';
  static const String commonBgBelt =
      'data/surfboard/texture/CHU_UI_Common_BK_03_Mate_a.dds';
  static const String resultSunbeams =
      'data/surfboard/texture/CHU_UI_effect_04_v16.dds';
  static const String timeTitleSheet =
      'data/surfboard/texture/CHU_UI_Time_title_00_v11.dds';
  static const String commonButtons =
      'data/surfboard/texture/CHU_UI_Common_00_v10.dds';
  static const String commonRatingPlates = ArcadeAtlasPresets.ratingBadges;
  static const String resultFrame00 = ArcadeAtlasPresets.resultFrame00;
  static const String resultFrame01 = ArcadeAtlasPresets.resultFrame01;
  static const String resultScoreBanner =
      'data/surfboard/texture/CHU_UI_Result_score_00.dds';
  static const String resultScoreNumLarge =
      ArcadeAtlasPresets.resultScoreNumbers;
  static const String resultScoreNumSmall =
      'data/surfboard/texture/CHU_UI_Result_score_NUM_00.dds';
  static const String resultScoreBatch =
      'data/surfboard/texture/CHU_UI_Result_score_batch.dds';
  static const String resultRanks = ArcadeAtlasPresets.resultRanks;
  static const String resultCharaMask =
      'data/surfboard/texture/CHU_Result_chara_mask_00_v10.dds';

  /// All Screen 6 core surfboard textures to pre-warm on mount.
  static const List<String> allResultTextures = <String>[
    commonBgMate,
    commonBgMateCloud,
    commonBgXverse,
    commonBgSun,
    commonBgBelt,
    resultSunbeams,
    timeTitleSheet,
    commonButtons,
    commonRatingPlates,
    resultFrame00,
    resultFrame01,
    resultScoreBanner,
    resultScoreNumLarge,
    resultScoreNumSmall,
    resultScoreBatch,
    resultRanks,
    resultCharaMask,
  ];

  // --- Backdrop & Header Crops ---
  static const ArcadeSpriteRect sunbeamShaftCrop = ArcadeSpriteRect(
    x: 10,
    y: 0,
    width: 284,
    height: 508,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'result_sunbeam_shaft',
  );

  static const ArcadeSpriteRect headerTitleAccentCrop = ArcadeSpriteRect(
    x: 0,
    y: 664,
    width: 713,
    height: 33,
    textureWidth: 1432,
    textureHeight: 798,
    name: 'result_header_accent',
  );

  static const ArcadeSpriteRect headerResultTitleCrop = ArcadeSpriteRect(
    x: 716,
    y: 0,
    width: 716,
    height: 102,
    textureWidth: 1432,
    textureHeight: 798,
    name: 'result_header_title',
  );

  static const ArcadeSpriteRect topBeltPlateCrop = ArcadeSpriteRect(
    x: 585,
    y: 6,
    width: 402,
    height: 90,
    textureWidth: 1024,
    textureHeight: 512,
    name: 'result_top_belt',
  );

  static const ArcadeSpriteRect bottomBeltPlateCrop = ArcadeSpriteRect(
    x: 7,
    y: 4,
    width: 331,
    height: 104,
    textureWidth: 1024,
    textureHeight: 512,
    name: 'result_bottom_belt',
  );

  // --- CHU_UI_Result_00_v16.dds (1024x1024) ---
  static const ArcadeSpriteRect resultPrismBackdropCrop = ArcadeSpriteRect(
    x: 0,
    y: 0,
    width: 506,
    height: 310,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'result_prism_backdrop',
  );

  // --- CHU_UI_Result_01_v16.dds (2048x1024) ---
  static const Rect scoreFrameSourceRect = Rect.fromLTWH(0, 0, 619, 112);
  static const EdgeInsets scoreFrameCenterSlice = EdgeInsets.fromLTRB(
    240,
    40,
    240,
    40,
  );

  static const ArcadeSpriteRect scoreDecoLeftCrop = ArcadeSpriteRect(
    x: 451,
    y: 865,
    width: 139,
    height: 79,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'result_deco_left',
  );

  static const ArcadeSpriteRect scoreDecoRightCrop = ArcadeSpriteRect(
    x: 1069,
    y: 309,
    width: 139,
    height: 76,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'result_deco_right',
  );

  static const ArcadeSpriteRect scoreLabelHeaderCrop = ArcadeSpriteRect(
    x: 451,
    y: 741,
    width: 154,
    height: 44,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'result_score_header',
  );

  static const ArcadeSpriteRect notesLabelHeaderCrop = ArcadeSpriteRect(
    x: 451,
    y: 789,
    width: 150,
    height: 44,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'result_notes_header',
  );

  static const ArcadeSpriteRect ratingLabelHeaderCrop = ArcadeSpriteRect(
    x: 451,
    y: 948,
    width: 139,
    height: 39,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'result_rating_header',
  );

  static const ArcadeSpriteRect judgeWindowCrop = ArcadeSpriteRect(
    x: 623,
    y: 776,
    width: 314,
    height: 233,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'C_judge_window_v250',
  );

  static const ArcadeSpriteRect comboBaseCrop = ArcadeSpriteRect(
    x: 623,
    y: 701,
    width: 314,
    height: 71,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'combo_base_v250',
  );

  static const ArcadeSpriteRect graphWindowCrop = ArcadeSpriteRect(
    x: 623,
    y: 0,
    width: 442,
    height: 318,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'graph_s',
  );

  static const Rect ratingFrameSourceRect = Rect.fromLTWH(0, 630, 482, 107);
  static const EdgeInsets ratingFrameCenterSlice = EdgeInsets.fromLTRB(
    90,
    34,
    90,
    34,
  );

  static const ArcadeSpriteRect ratingArrowUpCrop = ArcadeSpriteRect(
    x: 1069,
    y: 485,
    width: 112,
    height: 112,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'rating_vec_up',
  );

  static const ArcadeSpriteRect ratingArrowStayCrop = ArcadeSpriteRect(
    x: 1069,
    y: 658,
    width: 112,
    height: 112,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'rating_vec_stay',
  );

  static const ArcadeSpriteRect fullComboRibbonCrop = ArcadeSpriteRect(
    x: 1349,
    y: 124,
    width: 276,
    height: 48,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'ribbon_full_combo',
  );

  static const ArcadeSpriteRect allJusticeRibbonCrop = ArcadeSpriteRect(
    x: 1629,
    y: 124,
    width: 276,
    height: 48,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'ribbon_all_justice',
  );

  static const ArcadeSpriteRect allJusticeCriticalRibbonCrop = ArcadeSpriteRect(
    x: 1069,
    y: 176,
    width: 276,
    height: 48,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'ribbon_ajc',
  );

  static const ArcadeSpriteRect honorRibbonHaloCrop = ArcadeSpriteRect(
    x: 1069,
    y: 0,
    width: 294,
    height: 120,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'ribbon_honor_halo',
  );

  // --- CHU_UI_Result_score_00.dds (1024x256) ---
  static const ArcadeSpriteRect newRecordBannerCrop = ArcadeSpriteRect(
    x: 0,
    y: 0,
    width: 582,
    height: 39,
    textureWidth: 1024,
    textureHeight: 256,
    name: 'new_record_v250',
  );

  static const ArcadeSpriteRect highScorePlateCrop = ArcadeSpriteRect(
    x: 0,
    y: 39,
    width: 403,
    height: 52,
    textureWidth: 1024,
    textureHeight: 256,
    name: 'high_score_plate',
  );

  // --- CHU_UI_Result_Rank_00.dds (1024x1024) ---
  // Pixel-verified against live E:/Game/mate/data/surfboard/texture/CHU_UI_Result_Rank_00.dds:
  // crop[25]=(276,502,146,176) is the gleaming iridescent rainbow 'S' (composed x3/x2/x1
  // for SSS+/SSS/SS+/SS/S+/S), crop[36]=(808,228,85,86) is rainbow '+',
  // crop[26] gold 'A', crop[33] cyan 'B', crop[27] orange 'C', crop[34] silver 'D',
  // crop[14]=(0,871,152,152) pink starburst, crop[37]=(153,871,88,142) lightning bolt.
  static const ArcadeSpriteRect rankSCrop = ArcadeSpriteRect(
    x: 276,
    y: 502,
    width: 146,
    height: 176,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_s',
  );

  /// Alias kept for backward compatibility (SSS composes 3x [rankSCrop]).
  static const ArcadeSpriteRect rankSssCrop = rankSCrop;

  static const ArcadeSpriteRect rankPlusCrop = ArcadeSpriteRect(
    x: 808,
    y: 228,
    width: 85,
    height: 86,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_plus',
  );

  static const ArcadeSpriteRect rankACrop = ArcadeSpriteRect(
    x: 276,
    y: 679,
    width: 168,
    height: 174,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_a',
  );

  static const ArcadeSpriteRect rankBCrop = ArcadeSpriteRect(
    x: 461,
    y: 830,
    width: 145,
    height: 166,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_b',
  );

  static const ArcadeSpriteRect rankCCrop = ArcadeSpriteRect(
    x: 461,
    y: 317,
    width: 155,
    height: 172,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_c',
  );

  static const ArcadeSpriteRect rankDCrop = ArcadeSpriteRect(
    x: 630,
    y: 490,
    width: 149,
    height: 165,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_d',
  );

  static const ArcadeSpriteRect rankBurstRadialCrop = ArcadeSpriteRect(
    x: 0,
    y: 871,
    width: 152,
    height: 152,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_burst_radial',
  );

  static const ArcadeSpriteRect rankLightningCrop = ArcadeSpriteRect(
    x: 153,
    y: 871,
    width: 88,
    height: 142,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_lightning',
  );

  // --- CHU_UI_Common_00_v10.dds (1280x1024) ---
  static const ArcadeSpriteRect okButtonPlateCrop = ArcadeSpriteRect(
    x: 5,
    y: 152,
    width: 236,
    height: 70,
    textureWidth: 1280,
    textureHeight: 1024,
    name: 'common_ok_button',
  );

  // --- CHU_UI_Common_rating_00_v13.dds (340x1024) 6-Tier Rating Plates ---
  static const List<ArcadeSpriteRect> ratingBackingPlates = <ArcadeSpriteRect>[
    ArcadeSpriteRect(x: 11, y: 4, width: 328, height: 90, textureWidth: 340, textureHeight: 1024, name: 'rating_plate_color'),
    ArcadeSpriteRect(x: 11, y: 98, width: 328, height: 90, textureWidth: 340, textureHeight: 1024, name: 'rating_plate_bronze_silver'),
    ArcadeSpriteRect(x: 11, y: 192, width: 328, height: 90, textureWidth: 340, textureHeight: 1024, name: 'rating_plate_gold'),
    ArcadeSpriteRect(x: 11, y: 286, width: 328, height: 90, textureWidth: 340, textureHeight: 1024, name: 'rating_plate_platinum'),
    ArcadeSpriteRect(x: 11, y: 380, width: 328, height: 90, textureWidth: 340, textureHeight: 1024, name: 'rating_plate_rainbow'),
    ArcadeSpriteRect(x: 11, y: 475, width: 328, height: 90, textureWidth: 340, textureHeight: 1024, name: 'rating_plate_kiwami'),
  ];

  /// Selects the metallic row (0..4) in `CHU_UI_Result_score_NUM_01_v250.dds`
  /// per `specs/authentic_ui_blueprint.md` §3.3:
  /// - 4: Platinum (`SSS+`, `>= 1,009,000`)
  /// - 3: Gold (`SSS` / `SS+`, `1,005,000..1,008,999`)
  /// - 2: Silver (`SS`, `1,000,000..1,004,999`)
  /// - 1: Bronze (`S` / `S+`, `975,000..999,999`)
  /// - 0: Normal (`< 975,000`)
  static int scoreColorRowForScore(int score) {
    if (score >= 1009000) return 4;
    if (score >= 1005000) return 3;
    if (score >= 1000000) return 2;
    if (score >= 975000) return 1;
    return 0;
  }

  /// Exact giant score bitmap font spec (`CHU_UI_Result_score_NUM_01_v250.dds`,
  /// `x=2+d*82, w=78, h=106, kern=-12`, comma `x=832, w=42, h=70`).
  static ArcadeBitmapFontSpec giantScoreFontSpec(int score) {
    final row = scoreColorRowForScore(score);
    return ArcadeBitmapFontSpec(
      glyphs: ArcadeAtlasPresets.resultScoreGlyphs(colorRow: row),
      defaultAspectRatio: 78.0 / 106.0,
      commaAspectRatio: 42.0 / 106.0,
      dotAspectRatio: 32.0 / 106.0,
      commaVerticalOffsetRatio: 36.0 / 106.0,
      dotVerticalOffsetRatio: 76.0 / 106.0,
      defaultKerning: -12.0 / 106.0,
    );
  }

  /// Fast / Late / High-Score Delta digits (`CHU_UI_Result_score_NUM_00.dds`,
  /// `x = 5 + d * 28, y = 0, w = 22, h = 30, kern = -5`).
  static ArcadeBitmapFontSpec smallDeltaFontSpec() {
    final glyphs = <String, ArcadeSpriteRect>{};
    for (int d = 0; d <= 9; d++) {
      glyphs['$d'] = ArcadeSpriteRect(
        x: 5.0 + d * 28.0,
        y: 0.0,
        width: 22.0,
        height: 30.0,
        textureWidth: 1024,
        textureHeight: 1024,
        name: 'result_small_$d',
      );
    }
    glyphs['+'] = const ArcadeSpriteRect(
      x: 285,
      y: 0,
      width: 24,
      height: 30,
      textureWidth: 1024,
      textureHeight: 1024,
      name: 'result_small_plus',
    );
    glyphs['-'] = const ArcadeSpriteRect(
      x: 397,
      y: 0,
      width: 22,
      height: 30,
      textureWidth: 1024,
      textureHeight: 1024,
      name: 'result_small_minus',
    );
    glyphs['.'] = const ArcadeSpriteRect(
      x: 339,
      y: 0,
      width: 22,
      height: 30,
      textureWidth: 1024,
      textureHeight: 1024,
      name: 'result_small_dot',
    );
    return ArcadeBitmapFontSpec(
      glyphs: glyphs,
      defaultAspectRatio: 22.0 / 30.0,
      commaAspectRatio: 12.0 / 30.0,
      dotAspectRatio: 16.0 / 30.0,
      dotVerticalOffsetRatio: 0.0,
      defaultKerning: -5.0 / 30.0,
    );
  }

  /// 4 Color-Coded Judge Breakdown Digit Rows (`CHU_UI_Result_score_NUM_00.dds`,
  /// `x = d * 20, w = 20, h = 26, kern = -3`):
  /// - `JudgeKind.justiceCritical`: `y = 32`
  /// - `JudgeKind.justice`: `y = 60`
  /// - `JudgeKind.attack`: `y = 88`
  /// - `JudgeKind.miss`: `y = 116`
  static ArcadeBitmapFontSpec judgeCountFontSpec(JudgeKind kind) {
    final double yRow = switch (kind) {
      JudgeKind.justiceCritical => 32.0,
      JudgeKind.justice => 60.0,
      JudgeKind.attack => 88.0,
      JudgeKind.miss => 116.0,
    };
    final glyphs = <String, ArcadeSpriteRect>{};
    for (int d = 0; d <= 9; d++) {
      glyphs['$d'] = ArcadeSpriteRect(
        x: d * 20.0,
        y: yRow,
        width: 20.0,
        height: 26.0,
        textureWidth: 1024,
        textureHeight: 1024,
        name: 'judge_${kind.name}_$d',
      );
    }
    return ArcadeBitmapFontSpec(
      glyphs: glyphs,
      defaultAspectRatio: 20.0 / 26.0,
      defaultKerning: -3.0 / 26.0,
    );
  }

  /// Returns 0..9 tier index matching the 10-tier Result Rating bitmap rows
  /// in `CHU_UI_Result_score_NUM_00.dds` (§3.4):
  /// 0: Green (<4.0), 1: Orange (4.0-6.99), 2: Red (7.0-9.99), 3: Purple (10.0-11.99),
  /// 4: Bronze (12.0-13.24), 5: Silver (13.25-14.49), 6: Gold (14.50-15.24),
  /// 7: Platinum (15.25-15.99), 8: Rainbow (16.00-16.99), 9: Rainbow Kiwami (17.00+).
  static int ratingTierIndex(double rating) {
    if (rating >= 17.00) return 9;
    if (rating >= 16.00) return 8;
    if (rating >= 15.25) return 7;
    if (rating >= 14.50) return 6;
    if (rating >= 13.25) return 5;
    if (rating >= 12.00) return 4;
    if (rating >= 10.00) return 3;
    if (rating >= 7.00) return 2;
    if (rating >= 4.00) return 1;
    return 0;
  }

  /// Maps rating value to the 6 backing plates (0..5) in
  /// `CHU_UI_Common_rating_00_v13.dds` (§3.2).
  static ArcadeSpriteRect ratingBackingPlateFor(double rating) {
    if (rating >= 17.00) return ratingBackingPlates[5];
    if (rating >= 16.00) return ratingBackingPlates[4];
    if (rating >= 15.25) return ratingBackingPlates[3];
    if (rating >= 14.50) return ratingBackingPlates[2];
    if (rating >= 12.00) return ratingBackingPlates[1];
    return ratingBackingPlates[0];
  }

  /// Human-readable tier name & signature accent color for fallbacks/halos.
  static ({String label, Color primary, Color secondary}) ratingTierTheme(
    double rating,
  ) {
    final tier = ratingTierIndex(rating);
    return switch (tier) {
      9 => (label: 'RAINBOW KIWAMI', primary: const Color(0xFFFFE100), secondary: const Color(0xFFFF3CAC)),
      8 => (label: 'RAINBOW', primary: const Color(0xFF00E5FF), secondary: const Color(0xFFFF5CA8)),
      7 => (label: 'PLATINUM', primary: const Color(0xFF7DD3FC), secondary: const Color(0xFFE0F2FE)),
      6 => (label: 'GOLD', primary: const Color(0xFFFFD000), secondary: const Color(0xFFFF9500)),
      5 => (label: 'SILVER', primary: const Color(0xFFCBD5E1), secondary: const Color(0xFF94A3B8)),
      4 => (label: 'BRONZE', primary: const Color(0xFFE08E45), secondary: const Color(0xFFB45309)),
      3 => (label: 'PURPLE', primary: const Color(0xFFB24BFF), secondary: const Color(0xFF7E22CE)),
      2 => (label: 'RED', primary: const Color(0xFFFF3B5C), secondary: const Color(0xFFDC2626)),
      1 => (label: 'ORANGE', primary: const Color(0xFFFF9E1B), secondary: const Color(0xFFEA580C)),
      _ => (label: 'GREEN', primary: const Color(0xFF35E068), secondary: const Color(0xFF16A34A)),
    };
  }

  /// 10-Tier Large Result Rating Digit Spec (`CHU_UI_Result_score_NUM_00.dds`,
  /// `x = d * 47, w = 46, h = 62, kern = -5`, dot `(481, yRow + 34, 18, 24)`).
  static ArcadeBitmapFontSpec resultRatingFontSpec(double rating) {
    final tier = ratingTierIndex(rating);
    final double yRow = 144.0 + tier * 62.0;
    final glyphs = <String, ArcadeSpriteRect>{};
    for (int d = 0; d <= 9; d++) {
      glyphs['$d'] = ArcadeSpriteRect(
        x: d * 47.0,
        y: yRow,
        width: 46.0,
        height: 62.0,
        textureWidth: 1024,
        textureHeight: 1024,
        name: 'rating_t${tier}_$d',
      );
    }
    glyphs['.'] = ArcadeSpriteRect(
      x: 481.0,
      y: yRow + 34.0,
      width: 18.0,
      height: 24.0,
      textureWidth: 1024,
      textureHeight: 1024,
      name: 'rating_t${tier}_dot',
    );
    return ArcadeBitmapFontSpec(
      glyphs: glyphs,
      defaultAspectRatio: 46.0 / 62.0,
      dotAspectRatio: 18.0 / 62.0,
      dotVerticalOffsetRatio: 34.0 / 62.0,
      defaultKerning: -5.0 / 62.0,
    );
  }

  /// Resolves Combo Honor Ribbon kind for a [PlayResult].
  static ArcadeComboHonorKind comboHonorFor(PlayResult result) {
    if (result.isAllJustice) {
      final isAjc = result.score >= 1010000 ||
          (result.justice == 0 &&
              result.attack == 0 &&
              result.miss == 0 &&
              result.justiceCritical > 0);
      return isAjc
          ? ArcadeComboHonorKind.allJusticeCritical
          : ArcadeComboHonorKind.allJustice;
    }
    if (result.isFullCombo) return ArcadeComboHonorKind.fullCombo;
    return ArcadeComboHonorKind.none;
  }

  /// Resolves authentic `A000/music/musicXXXX/CHU_UI_Jacket_XXXX.dds` path.
  static String jacketPathFor({
    SongEntry? song,
    required int musicId,
    String? explicitJacketPath,
  }) {
    if (explicitJacketPath != null && explicitJacketPath.trim().isNotEmpty) {
      return explicitJacketPath.trim();
    }
    if (song != null && song.jacketRelPath.trim().isNotEmpty) {
      return song.jacketRelPath.trim();
    }
    final idStr = musicId.clamp(0, 999999).toString().padLeft(4, '0');
    return 'data/A000/music/music$idStr/CHU_UI_Jacket_$idStr.dds';
  }

  /// Resolves candidate `A000/ddsImage/*_00.dds` full-body portrait paths for
  /// a player's `characterId`, ending with the verified fallback portrait.
  static List<String> characterPortraitCandidates({
    String? explicitPortraitPath,
    int? characterId,
    ArcadeA000Catalog? catalog,
  }) {
    final out = <String>[];
    void addUnique(String? path) {
      if (path == null || path.trim().isEmpty) return;
      final p = path.trim();
      if (!out.contains(p)) out.add(p);
    }

    addUnique(explicitPortraitPath);

    final cat = catalog ?? ArcadeA000Catalog.instance;
    if (characterId != null && cat.characters.isNotEmpty) {
      for (final entry in cat.characters) {
        if (entry.id == characterId) {
          addUnique(entry.fullDdsRelPath);
          break;
        }
      }
    }

    if (characterId != null && characterId > 0) {
      // Standard A000 naming: ddsImage000000 (id=0/1), ddsImage000010 (id=2 or 10), etc.
      if (characterId >= 10) {
        final folderId = characterId.toString().padLeft(6, '0');
        final charNum = (characterId ~/ 10).toString().padLeft(4, '0');
        final varNum = (characterId % 10).toString().padLeft(2, '0');
        addUnique(
          'data/A000/ddsImage/ddsImage$folderId/CHU_UI_Character_${charNum}_${varNum}_00.dds',
        );
      } else {
        final zeroBased = characterId - 1;
        final ddsId = zeroBased * 10;
        final folderId = ddsId.toString().padLeft(6, '0');
        final charNum = zeroBased.toString().padLeft(4, '0');
        addUnique(
          'data/A000/ddsImage/ddsImage$folderId/CHU_UI_Character_${charNum}_00_00.dds',
        );
      }
    }

    addUnique(ArcadeAtlasPresets.defaultCharacterPortrait);
    return out;
  }

  /// Cleans raw internal A000 `ddsImage` identifiers like `chara0001_00` into
  /// polished arcade display names while preserving localized / custom names.
  static String friendlyCharacterName(String? rawName, {int? characterId}) {
    final trimmed = rawName?.trim() ?? '';
    final rawMatch = RegExp(r'^chara(\d+)(?:_\d+)?$', caseSensitive: false)
        .firstMatch(trimmed);
    if (trimmed.isEmpty || rawMatch != null) {
      final parsedId = rawMatch != null
          ? int.tryParse(rawMatch.group(1)!)
          : characterId;
      return switch (parsedId) {
        0 => 'CHUNI PENGUIN',
        1 => 'SORA · X-VERSE',
        2 => 'AKIRA · STRIKER',
        3 => 'REINA · SENTINEL',
        null => 'CHUNI PENGUIN',
        _ => 'PARTNER #${parsedId.toString().padLeft(4, '0')}',
      };
    }
    return trimmed;
  }

  /// Authentic vibrant X-VERSE difficulty colors.
  static ({Color primary, Color border}) difficultyColors(Difficulty diff) {
    return switch (diff) {
      Difficulty.basic => (
          primary: const Color(0xFF1FD164),
          border: const Color(0xFF0D7A35),
        ),
      Difficulty.advanced => (
          primary: const Color(0xFFFF9900),
          border: const Color(0xFF9E5400),
        ),
      Difficulty.expert => (
          primary: const Color(0xFFFF3355),
          border: const Color(0xFF990F29),
        ),
      Difficulty.master => (
          primary: const Color(0xFFA633FF),
          border: const Color(0xFF591299),
        ),
      Difficulty.ultima => (
          primary: const Color(0xFF202030),
          border: const Color(0xFFFF1744),
        ),
      Difficulty.worldsEnd => (
          primary: const Color(0xFF00C8FF),
          border: const Color(0xFFFF4081),
        ),
    };
  }
}

/// Pure-Dart 7-column Fast/Late timing bias analysis for the embedded arcade
/// `graph_s` histogram and one-tap judge offset auto-apply button.
class ResultTimingAnalysis {
  const ResultTimingAnalysis({
    required this.sampleCount,
    required this.meanMs,
    required this.stdDevMs,
    required this.fastCount,
    required this.lateCount,
    required this.sevenColumnCounts,
    required this.suggestedOffsetDeltaMs,
  });

  final int sampleCount;
  final double meanMs;
  final double stdDevMs;
  final int fastCount;
  final int lateCount;

  /// 7 authentic columns ordered left-to-right (FAST -> CENTER -> LATE):
  /// `[0] FAST Attack (<-66.7ms)`
  /// `[1] FAST Justice (-66.7..-33.3ms)`
  /// `[2] FAST JC (-33.3..-16.67ms)`
  /// `[3] CENTER JC (-16.67..+16.67ms)`
  /// `[4] LATE JC (+16.67..+33.3ms)`
  /// `[5] LATE Justice (+33.3..+66.7ms)`
  /// `[6] LATE Attack (>+66.7ms)`
  final List<int> sevenColumnCounts;

  /// Recommended delta to add to `currentJudgeOffsetMs` to pull hits toward 0ms.
  final double suggestedOffsetDeltaMs;

  /// Fast share in `[0.0 .. 1.0]` among non-center Fast+Late hits (`0.5` balanced).
  double get fastRatio {
    final total = fastCount + lateCount;
    if (total <= 0) return 0.5;
    return (fastCount / total).clamp(0.0, 1.0);
  }

  /// Late share in `[0.0 .. 1.0]`.
  double get lateRatio => 1.0 - fastRatio;

  /// Signed skew bias in `[-1.0 .. +1.0]` (`-1.0` = all FAST, `+1.0` = all LATE).
  double get skewNormalized {
    if (sampleCount > 0) {
      return (meanMs / 40.0).clamp(-1.0, 1.0);
    }
    return ((lateRatio - fastRatio)).clamp(-1.0, 1.0);
  }

  String get formattedMeanMs {
    final sign = meanMs > 0.05 ? '+' : '';
    return '$sign${meanMs.toStringAsFixed(1)} ms';
  }

  factory ResultTimingAnalysis.fromResult(PlayResult result) {
    final deltas = result.deltaHistoryMs;
    final cols = List<int>.filled(7, 0);
    final totalJudged =
        result.justiceCritical + result.justice + result.attack;

    double? sampleMean;
    double? sampleStdDev;
    if (deltas.isNotEmpty) {
      double sum = 0.0;
      for (final d in deltas) {
        sum += d;
      }
      final mean = sum / deltas.length;
      double sq = 0.0;
      for (final d in deltas) {
        final diff = d - mean;
        sq += diff * diff;
      }
      sampleMean = mean;
      sampleStdDev = math.sqrt(sq / deltas.length);
    }

    // Use raw deltaHistoryMs directly for the 7 bars ONLY when it covers the
    // full judged note set (or when summary counts are absent in unit tests).
    final hasCompleteDeltas = deltas.isNotEmpty &&
        (totalJudged <= 0 ||
            (deltas.length >= totalJudged &&
                deltas.length >= result.fastCount + result.lateCount));

    if (hasCompleteDeltas) {
      int fast = 0;
      int late = 0;
      for (final d in deltas) {
        if (d < -16.67) fast++;
        if (d > 16.67) late++;
        if (d < -66.67) {
          cols[0]++;
        } else if (d < -33.33) {
          cols[1]++;
        } else if (d < -16.67) {
          cols[2]++;
        } else if (d <= 16.67) {
          cols[3]++;
        } else if (d <= 33.33) {
          cols[4]++;
        } else if (d <= 66.67) {
          cols[5]++;
        } else {
          cols[6]++;
        }
      }
      final mean = sampleMean ?? 0.0;
      final suggested = (-mean).clamp(-50.0, 50.0);
      return ResultTimingAnalysis(
        sampleCount: deltas.length,
        meanMs: mean,
        stdDevMs: sampleStdDev ?? 0.0,
        fastCount: fast,
        lateCount: late,
        sevenColumnCounts: List<int>.unmodifiable(cols),
        suggestedOffsetDeltaMs: (suggested * 10).round() / 10.0,
      );
    }

    // Reconcile 7-column distribution against authoritative PlayResult totals
    // so FAST columns always sum to fastCount, LATE columns always sum to
    // lateCount, and all 7 columns sum to totalJudged (JC + J + ATTACK).
    final f = result.fastCount.clamp(0, totalJudged).toInt();
    final l = result.lateCount.clamp(0, math.max(0, totalJudged - f)).toInt();
    final totalFl = f + l;

    final atkFast = totalFl > 0
        ? (result.attack * (f / totalFl))
            .round()
            .clamp(0, math.min(result.attack, f))
            .toInt()
        : 0;
    final atkLate = (result.attack - atkFast).clamp(0, l).toInt();

    final remF1 = math.max(0, f - atkFast);
    final remL1 = math.max(0, l - atkLate);
    final jFast = totalFl > 0
        ? (result.justice * (f / totalFl))
            .round()
            .clamp(0, math.min(result.justice, remF1))
            .toInt()
        : 0;
    final jLate = (result.justice - jFast).clamp(0, remL1).toInt();

    final jcFast = math.max(0, remF1 - jFast);
    final jcLate = math.max(0, remL1 - jLate);
    final jcCenter = math.max(0, totalJudged - f - l);

    cols[0] = atkFast;
    cols[1] = jFast;
    cols[2] = jcFast;
    cols[3] = jcCenter;
    cols[4] = jcLate;
    cols[5] = jLate;
    cols[6] = atkLate;

    final weightedSum = (cols[0] * -78.0) +
        (cols[1] * -48.0) +
        (cols[2] * -24.0) +
        (cols[4] * 24.0) +
        (cols[5] * 48.0) +
        (cols[6] * 78.0);
    final totalSamples = cols.fold<int>(0, (a, b) => a + b);
    final fallbackMean = totalSamples > 0 ? weightedSum / totalSamples : 0.0;
    final mean = sampleMean ?? fallbackMean;
    final suggested = (-mean).clamp(-50.0, 50.0);

    return ResultTimingAnalysis(
      sampleCount: totalSamples,
      meanMs: mean,
      stdDevMs: sampleStdDev ?? (totalFl > 0 ? 18.5 : 4.2),
      fastCount: f,
      lateCount: l,
      sevenColumnCounts: List<int>.unmodifiable(cols),
      suggestedOffsetDeltaMs: (suggested * 10).round() / 10.0,
    );
  }
}
