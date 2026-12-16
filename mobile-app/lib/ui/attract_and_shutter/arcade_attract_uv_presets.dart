import 'dart:math' as math;
import 'dart:ui';

import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';

/// Verified CHUNITHM X-VERSE (v2.50 / `Mate`) DDS relative paths and pixel-exact
/// Surfride `.srd` crop rects for Attract Title, Aime Entry, Bright Sky Backdrop,
/// and Global Mechanical Shutter transitions.
class ArcadeAttractUvPresets {
  ArcadeAttractUvPresets._();

  // --- Shared Bright X-VERSE Sky Backdrop DDS paths ---
  static const String texCommonBkMate =
      'data/surfboard/texture/CHU_UI_Common_BK_00_Mate.dds';
  static const String texCommonBkCloud =
      'data/surfboard/texture/CHU_UI_Common_BK_00_Mate_cloud.dds';
  static const String texCommonBkXverseX =
      'data/surfboard/texture/CHU_UI_Common_BK_00_x_verse_x.dds';
  static const String texCommonBkShards =
      'data/surfboard/texture/CHU_UI_Common_BK_01_Mate.dds';
  static const String texCommonBkXverseWings =
      'data/surfboard/texture/CHU_UI_Common_BK_01_x_verse_x.dds';
  static const String texCommonBkScatter =
      'data/surfboard/texture/CHU_UI_Common_BK_02_Mate_a.dds';
  static const String texCommonBkSun =
      'data/surfboard/texture/CHU_UI_Common_BK_02_sun.dds';
  static const String texCommonBkBelt =
      'data/surfboard/texture/CHU_UI_Common_BK_03_Mate_a.dds';
  static const String texCommonBkLoopText =
      'data/surfboard/texture/CHU_UI_Common_BK_03_Mate_a_looptext.dds';

  // --- Attract Title & Advertise DDS paths ---
  static const String texAdvertiseMain =
      'data/surfboard/texture/CHU_UI_Advertise_00_v250.dds';
  static const String texAdvertiseEff =
      'data/surfboard/texture/CHU_UI_Advertise_00_eff_00.dds';
  static const String texAdvertiseLogoBg =
      'data/surfboard/texture/CHU_UI_Advertise_chunilogo_BG.dds';
  static const String texAdvertiseSegaLogo =
      'data/surfboard/texture/CHU_UI_Advertise_segalogo.dds';
  static const String texAdvertiseAllnetLogo =
      'data/surfboard/texture/CHU_UI_Advertise_Allnetlogo.dds';

  // --- Aime Entry & Profile DDS paths ---
  static const String texEntryMain =
      'data/surfboard/texture/CHU_UI_Entry_00_v11.dds';
  static const String texEntryAimeCard =
      'data/surfboard/texture/CHU_UI_Entry_00_aime_v11.dds';
  static const String texEntryReader =
      'data/surfboard/texture/CHU_UI_Entry_01_v10.dds';
  static const String texCommonButtons =
      'data/surfboard/texture/CHU_UI_Common_00_v10.dds';
  static const String texCommonFrame01 =
      'data/surfboard/texture/CHU_UI_Common_01_v11.dds';
  static const String texCommonRating =
      'data/surfboard/texture/CHU_UI_Common_rating_00_v13.dds';
  static const String texTimeSheet =
      'data/surfboard/texture/CHU_UI_Time_00_v10.dds';

  // --- Global Mechanical Shutter DDS paths ---
  static const String texShutterRibbing =
      'data/surfboard/texture/CHU_UI_UnlockChallenge_shutter.dds';
  static const String texTransitionEmblem =
      'data/surfboard/texture/CHU_UI_Transition_v250.dds';

  // --- Common Backdrop Belt Crops (`CHU_UI_Common_BK_03_Mate_a.dds`, 1024x512) ---
  static const ArcadeSpriteRect beltTopCrop = ArcadeSpriteRect(
    x: 585,
    y: 6,
    width: 402,
    height: 90,
    textureWidth: 1024,
    textureHeight: 512,
    name: 'bk_belt_top',
  );

  static const ArcadeSpriteRect beltBottomCrop = ArcadeSpriteRect(
    x: 7,
    y: 4,
    width: 331,
    height: 104,
    textureWidth: 1024,
    textureHeight: 512,
    name: 'bk_belt_bottom',
  );

  // --- Advertise Hero Logo Crops (`CHU_UI_Advertise_00_v250.dds`, 2048x1024) ---
  static const ArcadeSpriteRect logoBackingShadow = ArcadeSpriteRect(
    x: 0,
    y: 687,
    width: 514,
    height: 271,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'adv_logo_shadow',
  );

  static const ArcadeSpriteRect logoWingLeft = ArcadeSpriteRect(
    x: 1232,
    y: 180,
    width: 296,
    height: 166,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'adv_wing_left',
  );

  static const ArcadeSpriteRect logoWingRight = ArcadeSpriteRect(
    x: 1232,
    y: 843,
    width: 257,
    height: 137,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'adv_wing_right',
  );

  static const ArcadeSpriteRect logoChunithmWordmark = ArcadeSpriteRect(
    x: 770,
    y: 0,
    width: 489,
    height: 88,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'adv_chunithm_wordmark',
  );

  static const ArcadeSpriteRect logoTmMark = ArcadeSpriteRect(
    x: 660,
    y: 671,
    width: 23,
    height: 13,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'adv_tm_mark',
  );

  static const ArcadeSpriteRect logoXverseMain = ArcadeSpriteRect(
    x: 0,
    y: 303,
    width: 768,
    height: 300,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'adv_xverse_main',
  );

  static const ArcadeSpriteRect logoXverseHighlight = ArcadeSpriteRect(
    x: 0,
    y: 0,
    width: 768,
    height: 301,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'adv_xverse_highlight',
  );

  static const ArcadeSpriteRect logoJpSubtitle = ArcadeSpriteRect(
    x: 0,
    y: 960,
    width: 329,
    height: 42,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'adv_jp_subtitle',
  );

  static const ArcadeSpriteRect logoCopyrightStrip = ArcadeSpriteRect(
    x: 0,
    y: 605,
    width: 658,
    height: 80,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'adv_copyright',
  );

  // --- Advertise Eff & Info Banner Crops ---
  /// Clamped safely inside `CHU_UI_Advertise_00_eff_00.dds` (`1024x512`).
  static const ArcadeSpriteRect advertiseGlintSweep = ArcadeSpriteRect(
    x: 749,
    y: 111,
    width: 275,
    height: 183,
    textureWidth: 1024,
    textureHeight: 512,
    name: 'adv_glint_sweep',
  );

  static const ArcadeSpriteRect infoTopStrip = ArcadeSpriteRect(
    x: 2,
    y: 292,
    width: 364,
    height: 36,
    textureWidth: 1024,
    textureHeight: 512,
    name: 'adv_info_strip',
  );

  static const ArcadeSpriteRect infoFreePlayStrip = ArcadeSpriteRect(
    x: 2,
    y: 371,
    width: 320,
    height: 30,
    textureWidth: 1024,
    textureHeight: 512,
    name: 'adv_free_play_strip',
  );

  // --- Entry & Aime Card Crops ---
  static const ArcadeSpriteRect entryStartBelt = ArcadeSpriteRect(
    x: 1028,
    y: 496,
    width: 776,
    height: 68,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'entry_start_belt',
  );

  static const ArcadeSpriteRect entryAimeLogo = ArcadeSpriteRect(
    x: 732,
    y: 102,
    width: 156,
    height: 36,
    textureWidth: 2048,
    textureHeight: 1024,
    name: 'entry_aime_logo',
  );

  static const ArcadeSpriteRect entryAimeCardCrop = ArcadeSpriteRect(
    x: 0,
    y: 1,
    width: 511,
    height: 414,
    textureWidth: 512,
    textureHeight: 512,
    name: 'entry_aime_card',
  );

  static const ArcadeSpriteRect entryReaderDiagramCrop = ArcadeSpriteRect(
    x: 5,
    y: 4,
    width: 668,
    height: 380,
    textureWidth: 1024,
    textureHeight: 1024,
    name: 'entry_reader_diagram',
  );

  static const Rect commonAcrylicWindowSrc = Rect.fromLTWH(812, 388, 210, 210);

  // --- Transition Emblem Crops (`CHU_UI_Transition_v250.dds`, 512x120) ---
  static const ArcadeSpriteRect transitionMainEmblem = ArcadeSpriteRect(
    x: 0,
    y: 58,
    width: 399,
    height: 44,
    textureWidth: 512,
    textureHeight: 120,
    name: 'transition_v250_main',
  );

  static const ArcadeSpriteRect transitionSubEmblem = ArcadeSpriteRect(
    x: 0,
    y: 0,
    width: 268,
    height: 44,
    textureWidth: 512,
    textureHeight: 120,
    name: 'transition_v250_sub',
  );

  // --- 7-Tier Header Rating Plates & Digits ---
  /// Returns the backing plate crop in `CHU_UI_Common_rating_00_v13.dds` (340x1024).
  static ArcadeSpriteRect ratingPlateFor(double rating) {
    final double y;
    if (rating >= 17.0) {
      y = 475;
    } else if (rating >= 16.0) {
      y = 380;
    } else if (rating >= 15.25) {
      y = 286;
    } else if (rating >= 14.5) {
      y = 192;
    } else if (rating >= 12.0) {
      y = 98;
    } else {
      y = 4;
    }
    return ArcadeSpriteRect(
      x: 11,
      y: y,
      width: 328,
      height: 90,
      textureWidth: 340,
      textureHeight: 1024,
      name: 'rating_plate_${y.toInt()}',
    );
  }

  /// Builds a bitmap font spec from `CHU_UI_Common_01_v11.dds` (1024x600)
  /// for the 7-tier header rating digits (`18x26`).
  static ArcadeBitmapFontSpec headerRatingFontSpec(double rating) {
    final double yRow;
    if (rating >= 17.0) {
      yRow = 168; // Rainbow Kiwami
    } else if (rating >= 16.0) {
      yRow = 140; // Rainbow
    } else if (rating >= 15.25) {
      yRow = 0; // Platinum
    } else if (rating >= 14.5) {
      yRow = 28; // Gold
    } else if (rating >= 13.25) {
      yRow = 56; // Silver
    } else if (rating >= 12.0) {
      yRow = 84; // Bronze
    } else {
      yRow = 112; // Color tier
    }

    final glyphs = <String, ArcadeSpriteRect>{};
    for (int d = 0; d <= 9; d++) {
      glyphs['$d'] = ArcadeSpriteRect(
        x: 551.0 + d * 24.0,
        y: yRow,
        width: 18,
        height: 26,
        textureWidth: 1024,
        textureHeight: 600,
        name: 'hdr_rating_${yRow.toInt()}_$d',
      );
    }
    glyphs['.'] = ArcadeSpriteRect(
      x: 792,
      y: yRow + 5,
      width: 10,
      height: 20,
      textureWidth: 1024,
      textureHeight: 600,
      name: 'hdr_rating_dot_${yRow.toInt()}',
    );

    return ArcadeBitmapFontSpec(
      glyphs: glyphs,
      defaultAspectRatio: 18.0 / 26.0,
      dotAspectRatio: 10.0 / 26.0,
      dotVerticalOffsetRatio: 0.22,
      defaultKerning: 0.02,
    );
  }

  /// Accent color corresponding to CHUNITHM X-VERSE rating tier.
  static Color ratingTierColor(double rating) {
    if (rating >= 17.0) return const Color(0xFFFF3DA6); // Kiwami Rainbow
    if (rating >= 16.0) return const Color(0xFF00C8FF); // Rainbow
    if (rating >= 15.25) return const Color(0xFFFFE100); // Platinum
    if (rating >= 14.5) return const Color(0xFFFFB300); // Gold
    if (rating >= 13.25) return const Color(0xFF60A5FA); // Silver
    if (rating >= 12.0) return const Color(0xFFD97706); // Bronze
    if (rating >= 10.0) return const Color(0xFFB24BFF); // Purple
    if (rating >= 7.0) return const Color(0xFFFF3B5C); // Red
    if (rating >= 4.0) return const Color(0xFFFF9E1B); // Orange
    return const Color(0xFF22C55E); // Green
  }

  /// All core texture keys used across Attract, Entry, Backdrop, and Shutter.
  static const List<String> allAttractAndShutterTexturePaths = <String>[
    texCommonBkMate,
    texCommonBkCloud,
    texCommonBkXverseX,
    texCommonBkShards,
    texCommonBkScatter,
    texCommonBkSun,
    texCommonBkBelt,
    texCommonBkLoopText,
    texAdvertiseMain,
    texAdvertiseEff,
    texAdvertiseLogoBg,
    texAdvertiseSegaLogo,
    texAdvertiseAllnetLogo,
    texEntryMain,
    texEntryAimeCard,
    texEntryReader,
    texCommonButtons,
    texCommonFrame01,
    texCommonRating,
    texTimeSheet,
    texShutterRibbing,
    texTransitionEmblem,
  ];
}

/// Pure-Dart Aime / FeliCa card formatting and validation helpers (zero Material imports).
class ArcadeAimeCardUtils {
  ArcadeAimeCardUtils._();

  static final RegExp _accessCodeRegex = RegExp(r'^\d{20}$');
  static final RegExp _felicaIdmRegex = RegExp(r'^[0-9A-Fa-f]{16}$');

  static String generateAccessCode20([math.Random? rng]) {
    final random = rng ?? math.Random();
    final buf = StringBuffer();
    const firstDigits = <int>[0, 1, 2, 4, 5, 6, 7, 8, 9];
    buf.write(firstDigits[random.nextInt(firstDigits.length)]);
    for (int i = 1; i < 20; i++) {
      buf.write(random.nextInt(10));
    }
    return buf.toString();
  }

  static String generateFelicaIdm([math.Random? rng]) {
    final random = rng ?? math.Random();
    const hexChars = '0123456789ABCDEF';
    final buf = StringBuffer('012E');
    for (int i = 4; i < 16; i++) {
      buf.write(hexChars[random.nextInt(16)]);
    }
    return buf.toString();
  }

  static bool isValidAccessCode20(String code) {
    final clean = code.replaceAll(RegExp(r'\s+'), '');
    return _accessCodeRegex.hasMatch(clean) && !clean.startsWith('3');
  }

  static bool isValidFelicaIdm(String idm) {
    return _felicaIdmRegex.hasMatch(idm.trim());
  }

  static String formatAccessCode20(String raw) {
    final clean = raw.replaceAll(RegExp(r'\s+'), '');
    if (clean.length != 20) return raw;
    return '${clean.substring(0, 4)} ${clean.substring(4, 8)} '
        '${clean.substring(8, 12)} ${clean.substring(12, 16)} '
        '${clean.substring(16, 20)}';
  }
}
