import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import 'catalog_filter_controller.dart';

/// Pixel-exact CHUNITHM X-VERSE (v2.50 / Mate) DDS texture paths, Surfride UV
/// crops, and bitmap font specs for Screen 4 Song Select.
class SongSelectArcadeSprites {
  SongSelectArcadeSprites._();

  // --- Bright X-VERSE Sky Backdrop Textures ---
  static const String bkMate =
      'data/surfboard/texture/CHU_UI_Common_BK_00_Mate.dds';
  static const String bkCloud =
      'data/surfboard/texture/CHU_UI_Common_BK_00_Mate_cloud.dds';
  static const String bkXverse =
      'data/surfboard/texture/CHU_UI_Common_BK_00_x_verse_x.dds';
  static const String bkSun =
      'data/surfboard/texture/CHU_UI_Common_BK_02_sun.dds';
  static const String bkMechaBelt =
      'data/surfboard/texture/CHU_UI_Common_BK_03_Mate_a.dds';
  static const String bkLoopText =
      'data/surfboard/texture/CHU_UI_Common_BK_03_Mate_a_looptext.dds';

  // --- Song Select Genre Ribbon & Chrome ---
  static const String selectTagBase =
      'data/surfboard/texture/CHU_UI_select_tag_base_v11.dds';
  static const String selectGenreFrame =
      'data/surfboard/texture/CHU_UI_select_genre_00.dds';
  static const String selectGenreBadge =
      'data/surfboard/texture/CHU_UI_select_genre_badge_00.dds';
  static const String selectCommon =
      'data/surfboard/texture/CHU_UI_select_00.dds';
  static const String commonButtons =
      'data/surfboard/texture/CHU_UI_Common_00_v10.dds';

  // --- Song Select 3D Musicbox Cards & Bitmap Digits ---
  static const String selectBox00 =
      'data/surfboard/texture/CHU_UI_Common_select_box_00.dds';
  static const String selectBox01 =
      'data/surfboard/texture/CHU_UI_Common_select_box_01.dds';
  static const String selectMusicBox =
      'data/surfboard/texture/CHU_UI_Select_musicbox_00.dds';

  // --- Rank Stamps & Honor Badges ---
  static const String resultRanks =
      'data/surfboard/texture/CHU_UI_Result_Rank_00.dds';
  static const String resultFrame01 =
      'data/surfboard/texture/CHU_UI_Result_01_v16.dds';

  // --- Top Genre Tab Metallic Frames (`CHU_UI_select_genre_00.dds`, 512x256) ---
  static const ArcadeSpriteRect genreFrameSilver = ArcadeSpriteRect(
    x: 0,
    y: 80,
    width: 322,
    height: 78,
    textureWidth: 512,
    textureHeight: 256,
    name: 'genre_frame_silver',
  );

  static const ArcadeSpriteRect genreFrameGold = ArcadeSpriteRect(
    x: 0,
    y: 160,
    width: 322,
    height: 78,
    textureWidth: 512,
    textureHeight: 256,
    name: 'genre_frame_gold',
  );

  // --- Genre Completion Medals (`CHU_UI_select_genre_badge_00.dds`, 512x256) ---
  static const ArcadeSpriteRect genreBadgeClear = ArcadeSpriteRect(
    x: 4,
    y: 4,
    width: 66,
    height: 76,
    textureWidth: 512,
    textureHeight: 256,
    name: 'genre_badge_clear',
  );

  static const ArcadeSpriteRect genreBadgeFc = ArcadeSpriteRect(
    x: 74,
    y: 4,
    width: 66,
    height: 76,
    textureWidth: 512,
    textureHeight: 256,
    name: 'genre_badge_fc',
  );

  static const ArcadeSpriteRect genreBadgeAj = ArcadeSpriteRect(
    x: 144,
    y: 4,
    width: 66,
    height: 76,
    textureWidth: 512,
    textureHeight: 256,
    name: 'genre_badge_aj',
  );

  // --- Genre Color Tag Bases (`CHU_UI_select_tag_base_v11.dds`, 964x664) ---
  static ArcadeSpriteRect genreTagBaseFor(String category) {
    return switch (category) {
      'POPS & ANIME' => const ArcadeSpriteRect(
          x: 4,
          y: 4,
          width: 316,
          height: 76,
          textureWidth: 964,
          textureHeight: 664,
          name: 'tag_pops',
        ),
      'niconico' => const ArcadeSpriteRect(
          x: 4,
          y: 84,
          width: 316,
          height: 76,
          textureWidth: 964,
          textureHeight: 664,
          name: 'tag_niconico',
        ),
      '東方Project' => const ArcadeSpriteRect(
          x: 4,
          y: 164,
          width: 316,
          height: 76,
          textureWidth: 964,
          textureHeight: 664,
          name: 'tag_touhou',
        ),
      'VARIETY' => const ArcadeSpriteRect(
          x: 4,
          y: 244,
          width: 316,
          height: 76,
          textureWidth: 964,
          textureHeight: 664,
          name: 'tag_variety',
        ),
      'イロドリミドリ' => const ArcadeSpriteRect(
          x: 4,
          y: 324,
          width: 316,
          height: 76,
          textureWidth: 964,
          textureHeight: 664,
          name: 'tag_irodori',
        ),
      'ゲキマイ' => const ArcadeSpriteRect(
          x: 324,
          y: 84,
          width: 316,
          height: 76,
          textureWidth: 964,
          textureHeight: 664,
          name: 'tag_gekimai',
        ),
      'ORIGINAL' => const ArcadeSpriteRect(
          x: 324,
          y: 164,
          width: 316,
          height: 76,
          textureWidth: 964,
          textureHeight: 664,
          name: 'tag_original',
        ),
      CatalogFilterController.worldsEndToken => const ArcadeSpriteRect(
          x: 324,
          y: 324,
          width: 316,
          height: 76,
          textureWidth: 964,
          textureHeight: 664,
          name: 'tag_worlds_end',
        ),
      CatalogFilterController.ultimaToken => const ArcadeSpriteRect(
          x: 644,
          y: 4,
          width: 316,
          height: 76,
          textureWidth: 964,
          textureHeight: 664,
          name: 'tag_ultima',
        ),
      _ => const ArcadeSpriteRect(
          x: 324,
          y: 244,
          width: 316,
          height: 76,
          textureWidth: 964,
          textureHeight: 664,
          name: 'tag_all',
        ),
    };
  }

  /// Vibrant fallback color for each genre tab (matches X-VERSE arcade chrome).
  static Color genreColorFor(String category) {
    return switch (category) {
      'POPS & ANIME' => const Color(0xFF00C8FF),
      'niconico' => const Color(0xFF3B68FF),
      '東方Project' => const Color(0xFFA83BFF),
      'VARIETY' => const Color(0xFF27C957),
      'イロドリミドリ' => const Color(0xFFFF5CA8),
      'ゲキマイ' => const Color(0xFFFF8C1A),
      'ORIGINAL' => const Color(0xFFFFE100),
      CatalogFilterController.worldsEndToken => const Color(0xFF00D4FF),
      CatalogFilterController.ultimaToken => const Color(0xFFE11D48),
      _ => const Color(0xFFFFB800),
    };
  }

  static const ArcadeSpriteRect sortPillRect = ArcadeSpriteRect(
    x: 4,
    y: 618,
    width: 240,
    height: 40,
    textureWidth: 964,
    textureHeight: 664,
    name: 'sort_pill',
  );

  // --- Select Rail & Option Plate (`CHU_UI_select_00.dds`, 1024x1024) ---
  static const ArcadeSpriteRect selectRailLine = ArcadeSpriteRect(
    x: 975,
    y: 153,
    width: 19,
    height: 38,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'select_rail_line',
  );

  static const ArcadeSpriteRect optionPlateRect = ArcadeSpriteRect(
    x: 414,
    y: 2,
    width: 300,
    height: 86,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'option_plate',
  );

  // --- Common Nav Arrows & Start Plate (`CHU_UI_Common_00_v10.dds`, 1280x1024) ---
  static const ArcadeSpriteRect navArrowRect = ArcadeSpriteRect(
    x: 658,
    y: 20,
    width: 178,
    height: 90,
    textureWidth: 1280,
    textureHeight: 1024,
    name: 'nav_arrow',
  );

  static const ArcadeSpriteRect okStartPlateRect = ArcadeSpriteRect(
    x: 5,
    y: 152,
    width: 236,
    height: 70,
    textureWidth: 1280,
    textureHeight: 1024,
    name: 'ok_start_plate',
  );

  // --- Difficulty-Colored 3D Musicbox Bodies (`CHU_UI_Common_select_box_00.dds`, 2048x2352) ---
  static ArcadeSpriteRect musicboxBodyForDiff(int diffIdx) {
    return switch (diffIdx.clamp(0, 5)) {
      0 => const ArcadeSpriteRect(
          x: 0,
          y: 0,
          width: 438,
          height: 584,
          textureWidth: 2048,
          textureHeight: 2352,
          name: 'box_basic',
        ),
      1 => const ArcadeSpriteRect(
          x: 442,
          y: 0,
          width: 438,
          height: 584,
          textureWidth: 2048,
          textureHeight: 2352,
          name: 'box_advanced',
        ),
      2 => const ArcadeSpriteRect(
          x: 884,
          y: 0,
          width: 438,
          height: 584,
          textureWidth: 2048,
          textureHeight: 2352,
          name: 'box_expert',
        ),
      3 => const ArcadeSpriteRect(
          x: 1326,
          y: 0,
          width: 438,
          height: 584,
          textureWidth: 2048,
          textureHeight: 2352,
          name: 'box_master',
        ),
      4 => const ArcadeSpriteRect(
          x: 0,
          y: 588,
          width: 438,
          height: 584,
          textureWidth: 2048,
          textureHeight: 2352,
          name: 'box_ultima',
        ),
      _ => const ArcadeSpriteRect(
          x: 442,
          y: 588,
          width: 438,
          height: 584,
          textureWidth: 2048,
          textureHeight: 2352,
          name: 'box_worlds_end',
        ),
    };
  }

  /// Highlighted special card overlay (`CHU_UI_Common_select_box_01.dds`, 2400x2400).
  static const ArcadeSpriteRect musicboxHighlightOverlay = ArcadeSpriteRect(
    x: 0,
    y: 0,
    width: 438,
    height: 584,
    textureWidth: 2400,
    textureHeight: 2400,
    name: 'box_highlight_01',
  );

  // --- Musicbox Overlays & Bitmap Font Specs (`CHU_UI_Select_musicbox_00.dds`, 512x1024) ---
  static const ArcadeSpriteRect levelBoxBacking = ArcadeSpriteRect(
    x: 4,
    y: 378,
    width: 80,
    height: 88,
    textureWidth: 512,
    textureHeight: 1024,
    name: 'level_box_base',
  );

  static const ArcadeSpriteRect levelPlusGlyph = ArcadeSpriteRect(
    x: 404,
    y: 512,
    width: 26,
    height: 28,
    textureWidth: 512,
    textureHeight: 1024,
    name: 'level_plus',
  );

  /// Big arcade Level bitmap font (`40x52` digits at `y=512` + `+` at `(404,512,26,28)`).
  static final ArcadeBitmapFontSpec musicboxLevelFontSpec = ArcadeBitmapFontSpec(
    glyphs: <String, ArcadeSpriteRect>{
      for (int d = 0; d <= 9; d++)
        '$d': ArcadeSpriteRect(
          x: 4.0 + d * 40.0,
          y: 512.0,
          width: 40.0,
          height: 52.0,
          textureWidth: 512,
          textureHeight: 1024,
          name: 'mb_lvl_$d',
        ),
      '+': levelPlusGlyph,
    },
    defaultAspectRatio: 40.0 / 52.0,
    defaultKerning: -0.18,
  );

  /// Musicbox PB Score bitmap font (`16x20` digits at `y=488`, `kern=-4`).
  static final ArcadeBitmapFontSpec musicboxScoreFontSpec = ArcadeBitmapFontSpec(
    glyphs: <String, ArcadeSpriteRect>{
      for (int d = 0; d <= 9; d++)
        '$d': ArcadeSpriteRect(
          x: 4.0 + d * 16.0,
          y: 488.0,
          width: 16.0,
          height: 20.0,
          textureWidth: 512,
          textureHeight: 1024,
          name: 'mb_score_$d',
        ),
    },
    defaultAspectRatio: 16.0 / 20.0,
    commaAspectRatio: 0.34,
    defaultKerning: -0.14,
  );

  /// Musicbox BPM bitmap font (`y=470..483`, 14px tall) in
  /// `CHU_UI_Select_musicbox_00.dds` (`512x1024`).
  ///
  /// Pixel-verified per-digit non-overlapping rects (each glyph includes a
  /// clean >=1px transparent horizontal gutter on both sides; the sheet pitch
  /// is ~11.8–12px rather than 11px, so a fixed `4 + d * 11` formula clipped
  /// `3`..`9` and sliced `7`/`8` together into `{`).
  static final ArcadeBitmapFontSpec musicboxBpmFontSpec = ArcadeBitmapFontSpec(
    glyphs: const <String, ArcadeSpriteRect>{
      '0': ArcadeSpriteRect(
        x: 4.0,
        y: 470.0,
        width: 12.0,
        height: 14.0,
        textureWidth: 512,
        textureHeight: 1024,
        name: 'mb_bpm_0',
      ),
      '1': ArcadeSpriteRect(
        x: 16.0,
        y: 470.0,
        width: 10.0,
        height: 14.0,
        textureWidth: 512,
        textureHeight: 1024,
        name: 'mb_bpm_1',
      ),
      '2': ArcadeSpriteRect(
        x: 28.0,
        y: 470.0,
        width: 11.0,
        height: 14.0,
        textureWidth: 512,
        textureHeight: 1024,
        name: 'mb_bpm_2',
      ),
      '3': ArcadeSpriteRect(
        x: 39.0,
        y: 470.0,
        width: 12.0,
        height: 14.0,
        textureWidth: 512,
        textureHeight: 1024,
        name: 'mb_bpm_3',
      ),
      '4': ArcadeSpriteRect(
        x: 51.0,
        y: 470.0,
        width: 12.0,
        height: 14.0,
        textureWidth: 512,
        textureHeight: 1024,
        name: 'mb_bpm_4',
      ),
      '5': ArcadeSpriteRect(
        x: 63.0,
        y: 470.0,
        width: 12.0,
        height: 14.0,
        textureWidth: 512,
        textureHeight: 1024,
        name: 'mb_bpm_5',
      ),
      '6': ArcadeSpriteRect(
        x: 75.0,
        y: 470.0,
        width: 12.0,
        height: 14.0,
        textureWidth: 512,
        textureHeight: 1024,
        name: 'mb_bpm_6',
      ),
      '7': ArcadeSpriteRect(
        x: 87.0,
        y: 470.0,
        width: 11.0,
        height: 14.0,
        textureWidth: 512,
        textureHeight: 1024,
        name: 'mb_bpm_7',
      ),
      '8': ArcadeSpriteRect(
        x: 99.0,
        y: 470.0,
        width: 11.0,
        height: 14.0,
        textureWidth: 512,
        textureHeight: 1024,
        name: 'mb_bpm_8',
      ),
      '9': ArcadeSpriteRect(
        x: 110.0,
        y: 470.0,
        width: 12.0,
        height: 14.0,
        textureWidth: 512,
        textureHeight: 1024,
        name: 'mb_bpm_9',
      ),
    },
    defaultAspectRatio: 12.0 / 14.0,
    defaultKerning: 0.0,
  );

  // --- Rank Stamp Crops (`CHU_UI_Result_Rank_00.dds`, 1024x1024) ---
  static const ArcadeSpriteRect rankSssRect = ArcadeSpriteRect(
    x: 0,
    y: 0,
    width: 460,
    height: 316,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_sss',
  );
  static const ArcadeSpriteRect rankPlusRect = ArcadeSpriteRect(
    x: 808,
    y: 228,
    width: 85,
    height: 86,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_plus',
  );
  static const ArcadeSpriteRect rankSRect = ArcadeSpriteRect(
    x: 276,
    y: 502,
    width: 146,
    height: 176,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_s',
  );
  static const ArcadeSpriteRect rankARect = ArcadeSpriteRect(
    x: 276,
    y: 679,
    width: 168,
    height: 174,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_a',
  );
  static const ArcadeSpriteRect rankBRect = ArcadeSpriteRect(
    x: 617,
    y: 317,
    width: 168,
    height: 170,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_b',
  );
  static const ArcadeSpriteRect rankCRect = ArcadeSpriteRect(
    x: 461,
    y: 317,
    width: 155,
    height: 172,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_c',
  );
  static const ArcadeSpriteRect rankDRect = ArcadeSpriteRect(
    x: 630,
    y: 490,
    width: 149,
    height: 165,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'rank_d',
  );

  // --- FC / AJ / AJC Ribbons (`CHU_UI_Result_01_v16.dds`, 2048x1024) ---
  static const ArcadeSpriteRect ribbonFullCombo = ArcadeSpriteRect(
    x: 1349,
    y: 124,
    width: 276,
    height: 48,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'ribbon_fc',
  );
  static const ArcadeSpriteRect ribbonAllJustice = ArcadeSpriteRect(
    x: 1629,
    y: 124,
    width: 276,
    height: 48,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'ribbon_aj',
  );
  static const ArcadeSpriteRect ribbonAllJusticeCritical = ArcadeSpriteRect(
    x: 1069,
    y: 176,
    width: 276,
    height: 48,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'ribbon_ajc',
  );
}

/// Authentic bright CHUNITHM X-VERSE color styling for each of the 6 difficulties.
class ArcadeDifficultyStyle {
  const ArcadeDifficultyStyle({
    required this.diffIdx,
    required this.shortLabel,
    required this.fullLabel,
    required this.primary,
    required this.secondary,
    required this.border,
    required this.textOnFill,
    this.isRainbow = false,
    this.isUltima = false,
  });

  final int diffIdx;
  final String shortLabel;
  final String fullLabel;
  final Color primary;
  final Color secondary;
  final Color border;
  final Color textOnFill;
  final bool isRainbow;
  final bool isUltima;

  static ArcadeDifficultyStyle of(int diffIdx) {
    return switch (diffIdx.clamp(0, 5)) {
      0 => const ArcadeDifficultyStyle(
          diffIdx: 0,
          shortLabel: 'BAS',
          fullLabel: 'BASIC',
          primary: Color(0xFF1FD164),
          secondary: Color(0xFF12A84D),
          border: Color(0xFF0D7A35),
          textOnFill: Color(0xFFFFFFFF),
        ),
      1 => const ArcadeDifficultyStyle(
          diffIdx: 1,
          shortLabel: 'ADV',
          fullLabel: 'ADVANCED',
          primary: Color(0xFFFF9900),
          secondary: Color(0xFFE07600),
          border: Color(0xFF9E5400),
          textOnFill: Color(0xFFFFFFFF),
        ),
      2 => const ArcadeDifficultyStyle(
          diffIdx: 2,
          shortLabel: 'EXP',
          fullLabel: 'EXPERT',
          primary: Color(0xFFFF3355),
          secondary: Color(0xFFD6193E),
          border: Color(0xFF990F29),
          textOnFill: Color(0xFFFFFFFF),
        ),
      3 => const ArcadeDifficultyStyle(
          diffIdx: 3,
          shortLabel: 'MAS',
          fullLabel: 'MASTER',
          primary: Color(0xFFA633FF),
          secondary: Color(0xFF7D1CD4),
          border: Color(0xFF591299),
          textOnFill: Color(0xFFFFFFFF),
        ),
      4 => const ArcadeDifficultyStyle(
          diffIdx: 4,
          shortLabel: 'ULT',
          fullLabel: 'ULTIMA',
          primary: Color(0xFF1A1A24),
          secondary: Color(0xFF2B1222),
          border: Color(0xFFFF1744),
          textOnFill: Color(0xFFFFE4EA),
          isUltima: true,
        ),
      _ => const ArcadeDifficultyStyle(
          diffIdx: 5,
          shortLabel: 'WE',
          fullLabel: "WORLD'S END",
          primary: Color(0xFF00C8FF),
          secondary: Color(0xFFFF46B8),
          border: Color(0xFFFFE100),
          textOnFill: Color(0xFFFFFFFF),
          isRainbow: true,
        ),
    };
  }

  Gradient buildGradient({bool dimmed = false}) {
    if (dimmed) {
      return const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0xFFD5DCE8), Color(0xFFB4C0D4)],
      );
    }
    if (isRainbow) {
      return const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xFFFF3D8B),
          Color(0xFFFFE100),
          Color(0xFF22E58B),
          Color(0xFF00C8FF),
          Color(0xFFA633FF),
        ],
      );
    }
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[primary, secondary],
    );
  }
}

/// Renders an authentic CHUNITHM Rank Stamp (`SSS+`, `SSS`, `SS+`, `SS`, `S+`,
/// `S`, `AAA`..`D`) using real `CHU_UI_Result_Rank_00.dds` crops with a crisp
/// bright metallic fallback when the atlas image is not yet loaded.
class ArcadeRankStampBadge extends StatelessWidget {
  const ArcadeRankStampBadge({
    super.key,
    required this.rank,
    this.atlas,
    this.height = 38,
  });

  final String rank;
  final ArcadeTextureAtlas? atlas;
  final double height;

  Color _rankAccentColor(String r) {
    if (r.startsWith('SSS')) return const Color(0xFFFFB800);
    if (r.startsWith('SS')) return const Color(0xFF00C8FF);
    if (r.startsWith('S')) return const Color(0xFFFF6B35);
    if (r.startsWith('A')) return const Color(0xFFFF3366);
    return const Color(0xFF5C6E8C);
  }

  @override
  Widget build(BuildContext context) {
    final normalized = rank.trim().toUpperCase();
    if (normalized.isEmpty) return const SizedBox.shrink();

    final hasPlus = normalized.endsWith('+');
    final base = hasPlus
        ? normalized.substring(0, normalized.length - 1)
        : normalized;

    final fallback = Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: height * 0.24),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            ArcadeXversePalette.xverseWhite,
            Color.lerp(
              ArcadeXversePalette.xverseWhite,
              _rankAccentColor(normalized),
              0.28,
            )!,
          ],
        ),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: _rankAccentColor(normalized),
          width: 1.8,
        ),
      ),
      child: Text(
        normalized,
        style: TextStyle(
          fontSize: (height * 0.56).clamp(10.0, 28.0),
          fontWeight: FontWeight.w900,
          letterSpacing: -0.4,
          color: ArcadeXversePalette.xverseInk,
        ),
      ),
    );

    final effectiveAtlas = atlas;
    if (effectiveAtlas == null) return fallback;

    final img = effectiveAtlas.getCached(SongSelectArcadeSprites.resultRanks);
    if (img == null) {
      // Trigger async load without blocking build, show crisp fallback meanwhile.
      effectiveAtlas.loadTexture(SongSelectArcadeSprites.resultRanks);
      return fallback;
    }

    final (ArcadeSpriteRect glyphCrop, int count) = switch (base) {
      'SSS' => (SongSelectArcadeSprites.rankSRect, 3),
      'SS' => (SongSelectArcadeSprites.rankSRect, 2),
      'S' => (SongSelectArcadeSprites.rankSRect, 1),
      'AAA' => (SongSelectArcadeSprites.rankARect, 3),
      'AA' => (SongSelectArcadeSprites.rankARect, 2),
      'A' => (SongSelectArcadeSprites.rankARect, 1),
      'BBB' => (SongSelectArcadeSprites.rankBRect, 3),
      'BB' => (SongSelectArcadeSprites.rankBRect, 2),
      'B' => (SongSelectArcadeSprites.rankBRect, 1),
      'C' => (SongSelectArcadeSprites.rankCRect, 1),
      _ => (SongSelectArcadeSprites.rankDRect, 1),
    };

    final glyphW = height * (glyphCrop.width / glyphCrop.height);
    final step = glyphW * 0.72;
    final plusSize = height * 0.44;
    final totalW = glyphW + (count - 1) * step + (hasPlus ? plusSize * 0.65 : 0);

    return SizedBox(
      width: totalW,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (int i = 0; i < count; i++)
            Positioned(
              left: i * step,
              top: 0,
              child: ArcadeSprite(
                image: img,
                crop: glyphCrop,
                width: glyphW,
                height: height,
                fit: BoxFit.contain,
              ),
            ),
          if (hasPlus)
            Positioned(
              right: 0,
              top: -height * 0.04,
              child: ArcadeSprite(
                image: img,
                crop: SongSelectArcadeSprites.rankPlusRect,
                width: plusSize,
                height: plusSize,
                fit: BoxFit.contain,
              ),
            ),
        ],
      ),
    );
  }
}

/// Renders an authentic `FULL COMBO` / `ALL JUSTICE` / `AJC` honor badge using
/// `CHU_UI_Result_01_v16.dds` with a bright slanted vector fallback.
class ArcadeHonorRibbonBadge extends StatelessWidget {
  const ArcadeHonorRibbonBadge({
    super.key,
    required this.isFullCombo,
    required this.isAllJustice,
    this.isAllJusticeCritical = false,
    this.atlas,
    this.height = 22,
  });

  final bool isFullCombo;
  final bool isAllJustice;
  final bool isAllJusticeCritical;
  final ArcadeTextureAtlas? atlas;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (!isFullCombo && !isAllJustice && !isAllJusticeCritical) {
      return const SizedBox.shrink();
    }
    final (String label, Color bg, Color border, ArcadeSpriteRect crop) =
        isAllJusticeCritical
            ? (
                'AJC',
                const Color(0xFFFFE100),
                const Color(0xFFFF6B00),
                SongSelectArcadeSprites.ribbonAllJusticeCritical,
              )
            : isAllJustice
                ? (
                    'ALL JUSTICE',
                    const Color(0xFFFFD54F),
                    const Color(0xFFFF8F00),
                    SongSelectArcadeSprites.ribbonAllJustice,
                  )
                : (
                    'FULL COMBO',
                    const Color(0xFF00C8FF),
                    const Color(0xFF0077CC),
                    SongSelectArcadeSprites.ribbonFullCombo,
                  );

    final fallback = ArcadeParallelogramStrip(
      skewOffset: 7,
      color: bg,
      borderColor: border,
      borderWidth: 1.4,
      showStripes: false,
      padding: EdgeInsets.symmetric(horizontal: height * 0.45, vertical: 2),
      height: height,
      child: Center(
        child: Text(
          label,
          style: TextStyle(
            fontSize: (height * 0.50).clamp(9.0, 14.0),
            fontWeight: FontWeight.w900,
            letterSpacing: 0.4,
            color: ArcadeXversePalette.xverseInk,
          ),
        ),
      ),
    );

    final effectiveAtlas = atlas;
    if (effectiveAtlas == null) return fallback;
    final img = effectiveAtlas.getCached(SongSelectArcadeSprites.resultFrame01);
    if (img == null) {
      effectiveAtlas.loadTexture(SongSelectArcadeSprites.resultFrame01);
      return fallback;
    }

    return ArcadeSprite(
      image: img,
      crop: crop,
      width: height * (crop.width / crop.height),
      height: height,
      fit: BoxFit.contain,
    );
  }
}

/// Radiant CHUNITHM X-VERSE bright sunlit sky backdrop with real DDS layers
/// (`CHU_UI_Common_BK_00_Mate.dds`, `CHU_UI_Common_BK_00_Mate_cloud.dds`,
/// `CHU_UI_Common_BK_00_x_verse_x.dds`, `CHU_UI_Common_BK_02_sun.dds`) and
/// `-16°` `#FFE100` / `#00C8FF` / `#FFFFFF` mecha diagonal prism strips.
class ArcadeSongSelectSkyBackdrop extends StatefulWidget {
  const ArcadeSongSelectSkyBackdrop({
    super.key,
    this.atlas,
    this.animate = true,
  });

  final ArcadeTextureAtlas? atlas;
  final bool animate;

  @override
  State<ArcadeSongSelectSkyBackdrop> createState() =>
      _ArcadeSongSelectSkyBackdropState();
}

class _ArcadeSongSelectSkyBackdropState
    extends State<ArcadeSongSelectSkyBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _loopController;

  @override
  void initState() {
    super.initState();
    _loopController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 36),
    );
    if (widget.animate) {
      _loopController.repeat();
    }
    _warmTextures();
  }

  @override
  void didUpdateWidget(covariant ArcadeSongSelectSkyBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.atlas != widget.atlas) {
      _warmTextures();
    }
    if (oldWidget.animate != widget.animate) {
      if (widget.animate) {
        _loopController.repeat();
      } else {
        _loopController.stop();
      }
    }
  }

  void _warmTextures() {
    final a = widget.atlas;
    if (a == null) return;
    a.loadTexture(SongSelectArcadeSprites.bkMate);
    a.loadTexture(SongSelectArcadeSprites.bkCloud);
    a.loadTexture(SongSelectArcadeSprites.bkXverse);
    a.loadTexture(SongSelectArcadeSprites.bkSun);
  }

  @override
  void dispose() {
    _loopController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final atlas = widget.atlas;
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Radiant high-key X-VERSE sunlit sky gradient base (never dark!)
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                stops: <double>[0.0, 0.35, 0.72, 1.0],
                colors: <Color>[
                  Color(0xFFFFE74C),
                  Color(0xFFFFF8D2),
                  Color(0xFFE6F8FF),
                  Color(0xFFC4EEFF),
                ],
              ),
            ),
          ),
          // Real CHU_UI_Common_BK_00_Mate.dds full sky canvas
          if (atlas != null)
            Positioned.fill(
              child: ArcadeSprite(
                atlas: atlas,
                textureKey: SongSelectArcadeSprites.bkMate,
                fit: BoxFit.cover,
              ),
            ),
          // Scrolling cloud layer (CHU_UI_Common_BK_00_Mate_cloud.dds)
          if (atlas != null)
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _loopController,
                builder: (context, child) {
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      final w = constraints.maxWidth;
                      final dx = -_loopController.value * w;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: dx,
                            top: 0,
                            width: w,
                            height: constraints.maxHeight,
                            child: child!,
                          ),
                          Positioned(
                            left: dx + w,
                            top: 0,
                            width: w,
                            height: constraints.maxHeight,
                            child: child,
                          ),
                        ],
                      );
                    },
                  );
                },
                child: ArcadeSprite(
                  atlas: atlas,
                  textureKey: SongSelectArcadeSprites.bkCloud,
                  fit: BoxFit.cover,
                  opacity: 0.88,
                ),
              ),
            ),
          // Full-bleed X-VERSE geometric prism plate (CHU_UI_Common_BK_00_x_verse_x.dds)
          if (atlas != null)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _loopController,
                  builder: (context, child) {
                    final bob =
                        math.sin(_loopController.value * math.pi * 12.0) * 5.0;
                    return Transform.translate(
                      offset: Offset(0, bob),
                      child: child,
                    );
                  },
                  child: ArcadeSprite(
                    atlas: atlas,
                    textureKey: SongSelectArcadeSprites.bkXverse,
                    fit: BoxFit.cover,
                    opacity: 0.72,
                  ),
                ),
              ),
            ),
          // Additive sun flare glow (CHU_UI_Common_BK_02_sun.dds)
          if (atlas != null)
            Positioned(
              top: -120,
              left: 0,
              right: 0,
              height: 460,
              child: IgnorePointer(
                child: ArcadeSprite(
                  atlas: atlas,
                  textureKey: SongSelectArcadeSprites.bkSun,
                  fit: BoxFit.contain,
                  blendMode: BlendMode.plus,
                  opacity: 0.30,
                ),
              ),
            ),
          // -16 degree bright X-VERSE #FFE100 / #00C8FF / #FFFFFF mecha prism strips
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _XVerseMechaStripsPainter(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _XVerseMechaStripsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    // -16° slant vector: tan(16°) ≈ 0.2867
    final slantDx = size.height * 0.2867;

    void drawBand(double xFrac, double widthPx, Color color) {
      final topX = size.width * xFrac;
      final path = Path()
        ..moveTo(topX, 0)
        ..lineTo(topX + widthPx, 0)
        ..lineTo(topX + widthPx - slantDx, size.height)
        ..lineTo(topX - slantDx, size.height)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.fill,
      );
    }

    // Crisp sunlit diagonal prism ribbons
    drawBand(0.08, 72, const Color(0x45FFE100));
    drawBand(0.14, 22, const Color(0x55FFFFFF));
    drawBand(0.84, 90, const Color(0x3300C8FF));
    drawBand(0.91, 28, const Color(0x52FFFFFF));
    drawBand(0.95, 16, const Color(0x44FFE100));

    // Bottom crisp white/yellow sloped structural floor band
    final floorH = (size.height * 0.14).clamp(64.0, 148.0);
    final floorRect = Rect.fromLTWH(0, size.height - floorH, size.width, floorH);
    canvas.drawRect(
      floorRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0x00FFFFFF),
            Color(0xA6FFFFFF),
            Color(0xD9FFFBE0),
          ],
        ).createShader(floorRect),
    );
  }

  @override
  bool shouldRepaint(covariant _XVerseMechaStripsPainter oldDelegate) => false;
}
