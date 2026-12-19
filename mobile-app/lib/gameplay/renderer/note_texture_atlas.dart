import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import '../../arcade_assets/arcade_assets.dart';
import '../../core_types/core_types.dart';

/// A resolved arcade texture handle paired with its exact active-ink crop rect
/// (handling power-of-two horizontal margins in Sega `.svo` / `.afb` DDS files).
class ArcadeNoteTextureSample {
  const ArcadeNoteTextureSample({
    required this.image,
    required this.srcRect,
    this.additiveImage,
    this.additiveSrcRect,
  });

  final ui.Image image;
  final Rect srcRect;
  final ui.Image? additiveImage;
  final Rect? additiveSrcRect;
}

/// Pixel-verified crop tables & SVO index rules from `specs/authentic_stage_fx.md`
/// and `specs/authentic_ui_blueprint.md` (CHUNITHM X-VERSE v2.50).
class AuthenticStageSpriteSpecs {
  const AuthenticStageSpriteSpecs._();

  // --- Default Stage & Frame paths (verified non-DUMMY CHUNITHM VERSE stage000011;
  // NEVER stage099999 blank void OR stage000000..stage000010 yellow DUMMY!) ---
  static const String defaultStageBackdropPath =
      'data/A000/stage/stage000011/CHU_UI_Stage_00011.dds';
  static const String defaultStageNotesFieldAfb =
      'data/A000/stage/stage000011/nf_00011.afb';
  static const String defaultStageBaseAfb =
      'data/A000/stage/stage000011/st_00011.afb';
  static const String defaultStageLineColor = 'SkyBlue';

  /// Verified non-DUMMY CHUNITHM X-VERSE `A000/stage` IDs audited against
  /// `E:/Game/mate/data/A000/stage/`. Stages `0..10` (incl. `stage000001`) and
  /// 73 other legacy stages ship Sega's yellow `DUMMY / 960x450` placeholder DDS.
  static const Set<int> verifiedRealStageIds = <int>{
    11,
    10201,
    22501,
    23801,
    24201,
    24301,
    24401,
    24501,
    24701,
    24801,
    24901,
    25201,
    25401,
    25801,
    26101,
    26201,
    26401,
    26601,
    26701,
    26801,
    26901,
    27001,
    27101,
    27201,
    27301,
    27401,
    27501,
    27601,
    27701,
    27801,
    27901,
  };

  /// Verified non-DUMMY fallback backdrop order (includes `stage000011` from
  /// `E:/Game/mate` + 6-song starter pack, plus `stage024201`/`024901`/`026401`
  /// which exist in BOTH the 6-song starter pack AND 40-song authentic pack!).
  static const List<String> verifiedRealStageBackdropFallbacks = <String>[
    'data/A000/stage/stage000011/CHU_UI_Stage_00011.dds',
    'data/A000/stage/stage024201/CHU_UI_Stage_24201.dds',
    'data/A000/stage/stage024901/CHU_UI_Stage_24901.dds',
    'data/A000/stage/stage026401/CHU_UI_Stage_26401.dds',
    'data/A000/stage/stage027901/CHU_UI_Stage_27901.dds',
  ];

  static final RegExp _stagePathIdRe = RegExp(
    r'(?:stage|CHU_UI_Stage_)(\d+)',
    caseSensitive: false,
  );

  /// Returns `true` when [stageId] is known to be Sega's blank `stage099999` or
  /// one of the 83 yellow `DUMMY / CHU_UI_Stage 960x450` placeholder stages.
  static bool isKnownDummyStageId(int stageId) {
    if (stageId <= 0 || stageId == 99999) return true;
    if (verifiedRealStageIds.contains(stageId)) return false;
    // All audited A000/stage IDs below 28000 outside verifiedRealStageIds are
    // identical to Sega's yellow DUMMY DDS (MD5 898f43ead6229dd2aecd9637d9c94851).
    return stageId < 28000;
  }

  /// Returns `true` when [relPath] points to a verified non-DUMMY stage ID so
  /// mobile renderers can skip even the CPU 4-corner DUMMY stage check.
  static bool isVerifiedRealStagePath(String? relPath) {
    if (relPath == null || relPath.trim().isEmpty) return false;
    final match = _stagePathIdRe.firstMatch(relPath);
    if (match == null) return false;
    final id = int.tryParse(match.group(1)!);
    if (id == null) return false;
    return verifiedRealStageIds.contains(id);
  }

  /// Returns `true` when [relPath] points to a known blank or yellow `DUMMY` stage.
  static bool isKnownDummyStagePath(String? relPath) {
    if (relPath == null || relPath.trim().isEmpty) return false;
    final lower = relPath.toLowerCase();
    if (lower.contains('dummy') || lower.contains('99999')) return true;
    final match = _stagePathIdRe.firstMatch(relPath);
    if (match == null) return false;
    final id = int.tryParse(match.group(1)!);
    if (id == null) return false;
    return isKnownDummyStageId(id);
  }
  static const String defaultFramePath =
      'data/A000/frame/frame00000004/CHU_UI_Frame_00000004.dds';
  static const String fallbackFramePath =
      'data/A000/frame/frame00000005/CHU_UI_Frame_00000005.dds';
  static const String playingHudPath =
      'data/surfboard/texture/CHU_UI_playing_00_v11.dds';

  // --- Standalone DDS note textures ---
  static const String fieldJointPath = 'data/dds/chu_notes_fieldjoint_v10.dds';
  static const String holdJointPath = 'data/dds/chu_notes_holdjoint_v10.dds';
  static const String slideJointPath = 'data/dds/chu_notes_slidejoint_v10.dds';
  static const String slideJointEffectPath =
      'data/dds/chu_notes_slidejoint_effect_v10.dds';
  static const String slideLinePath = 'data/dds/chu_notes_slide_line_v10.dds';
  static const String airHoldSlideJointPath =
      'data/dds/chu_notes_airhold_slidejoint_v10.dds';
  static const String airHoldLinePath = 'data/dds/ntt_ahline.dds';
  static const String airHoldLinePinkPath = 'data/dds/ntt_ahline_pink.dds';
  static const String airHoldRoofPath = 'data/dds/ntt_ahroof.dds';
  static const String airHoldRoofPinkPath = 'data/dds/ntt_ahroof_pink.dds';
  static const String airLadLinePath = 'data/dds/ntt_airlad_line.dds';
  static const String airTrainPath = 'data/dds/ntt_airtrain_04.dds';
  static const String fallbackFieldWallPath =
      'data/A000/ddsFieldWall/ddsFieldWall0003/CHU_UI_Fieldwall_0003.dds';

  // --- SVO highway lines ---
  static const String svoGoalLine = 'data/svo/chu_goalline_v10.svo';
  static const String svoBarLineWhite = 'data/svo/chu_barline_white_v10.svo';
  static const String svoNotesFieldLineOrange04 =
      'data/svo/chu_notesfield_line_orange_04_v10.svo';
  static const String svoNotesFieldLineOrange08 =
      'data/svo/chu_notesfield_line_orange_08_v10.svo';
  static const String svoAirHoldShadow04 = 'data/svo/ntt_ahsdw_04.svo';

  // --- Acroarts AFB paths ---
  static const String afbComboCount = 'data/acroarts/chu_count_combo.afb';
  static const String afbScoreCount = 'data/acroarts/chu_count_score.afb';
  static const String afbBorderCount = 'data/acroarts/chu_count_border.afb';
  static const String afbTapKeyBeam =
      'data/acroarts/CHU_EF_Tap_KeyBeam_v10.afb';
  static const String afbAirBounceKeyBeam =
      'data/acroarts/CHU_EF_AirBounce_KeyBeam_v10.afb';
  static const String afbTapText = 'data/acroarts/CHU_EF_Tap_text_v10.afb';
  static const String afbTapTextAirAction =
      'data/acroarts/CHU_EF_Tap_textAirAction_v10.afb';
  static const String afbTapBomb = 'data/acroarts/CHU_EF_Tap_bomb_v10.afb';
  static const String afbTapReactionV10 =
      'data/acroarts/CHU_EF_Tap_reaction_v10.afb';
  static const String afbTapReactionV20 =
      'data/acroarts/CHU_EF_Tap_reaction_v20.afb';
  static const String afbFlickReactionV10 =
      'data/acroarts/CHU_EF_Flick_reaction_v10.afb';
  static const String afbFlickBomb = 'data/acroarts/CHU_EF_Flick_bomb_v10.afb';
  static const String afbSlideKeep = 'data/acroarts/CHU_EF_Slide_Keep_v10.afb';
  static const String afbAirBomb01 = 'data/acroarts/chu_ef_air_bomb_01.afb';
  static const String afbAirDownBomb01 =
      'data/acroarts/chu_ef_airdown_bomb_01.afb';
  static const String afbExNoteNml = 'data/acroarts/chu_ef_exnt_nml.afb';

  // --- Tight Ink Bounding Boxes for `chu_count_combo.afb` [0] (`2048x128`) ---
  static const List<Rect> comboDigitTightRects = <Rect>[
    Rect.fromLTWH(29, 7, 144, 116), // 0
    Rect.fromLTWH(264, 7, 68, 116), // 1
    Rect.fromLTWH(440, 7, 144, 116), // 2
    Rect.fromLTWH(644, 7, 144, 116), // 3
    Rect.fromLTWH(846, 7, 151, 116), // 4
    Rect.fromLTWH(1054, 7, 144, 116), // 5
    Rect.fromLTWH(1255, 7, 147, 116), // 6
    Rect.fromLTWH(1463, 7, 145, 116), // 7
    Rect.fromLTWH(1666, 7, 149, 116), // 8
    Rect.fromLTWH(1871, 7, 147, 116), // 9
  ];
  static const Rect comboLabelCrop = Rect.fromLTWH(4, 2, 504, 60);

  // --- Tight Ink Bounding Boxes for `chu_count_score.afb` [1] (`1024x64`) ---
  static const List<Rect> scoreDigitTightRects = <Rect>[
    Rect.fromLTWH(15, 3, 72, 59), // 0
    Rect.fromLTWH(132, 3, 34, 59), // 1
    Rect.fromLTWH(220, 3, 72, 59), // 2
    Rect.fromLTWH(322, 3, 72, 59), // 3
    Rect.fromLTWH(423, 3, 76, 59), // 4
    Rect.fromLTWH(527, 3, 72, 59), // 5
    Rect.fromLTWH(628, 3, 73, 59), // 6
    Rect.fromLTWH(731, 3, 73, 59), // 7
    Rect.fromLTWH(833, 3, 75, 59), // 8
    Rect.fromLTWH(936, 3, 73, 59), // 9
  ];
  static const Rect scoreLabelCrop = Rect.fromLTWH(5, 1, 502, 61);
  static const Rect scoreCommaCrop = Rect.fromLTWH(13, 3, 38, 58);

  // --- `chu_count_border.afb` [2] (`512x256` `chu_count_border.dds`) ---
  // Pixel-verified 7-row rank border labels from original CHUNITHM X-VERSE data
  static const Rect borderMyBest = Rect.fromLTWH(102, 2, 308, 31);
  static const Rect borderRankS = Rect.fromLTWH(123, 38, 265, 31);
  static const Rect borderRankSs = Rect.fromLTWH(99, 74, 313, 30);
  static const Rect borderRankSss = Rect.fromLTWH(76, 109, 360, 30);
  static const Rect borderRankSPlus = Rect.fromLTWH(97, 145, 316, 30);
  static const Rect borderRankSsPlus = Rect.fromLTWH(74, 181, 363, 31);
  static const Rect borderRankSssPlus = Rect.fromLTWH(51, 217, 410, 30);

  // --- `CHU_EF_Tap_text_v10.afb` [0] (`512x512` `chu_ef_textset.dds`) ---
  static const Rect judgeMiss = Rect.fromLTWH(51, 4, 142, 49);
  static const Rect judgeJustice = Rect.fromLTWH(256, 4, 245, 49);
  static const Rect judgeAttack = Rect.fromLTWH(10, 61, 223, 49);
  static const Rect judgeJCritGold = Rect.fromLTWH(256, 61, 245, 73);
  static const Rect judgeAttackLate = Rect.fromLTWH(10, 140, 223, 78);
  static const Rect judgeJusticeLate = Rect.fromLTWH(256, 140, 245, 78);
  static const Rect judgeAttackFast = Rect.fromLTWH(10, 225, 223, 78);
  static const Rect judgeJusticeFast = Rect.fromLTWH(256, 225, 245, 78);
  static const Rect badgeLateOnly = Rect.fromLTWH(6, 309, 110, 36);
  static const Rect badgeFastOnly = Rect.fromLTWH(129, 309, 109, 36);
  static const Rect judgeJCritLate = Rect.fromLTWH(256, 310, 245, 96);
  static const Rect judgeJCritFast = Rect.fromLTWH(256, 413, 245, 96);

  // --- `CHU_EF_Tap_text_v10.afb` [1] (`268x88` `chu_ef_textset_v10_heaven.dds`) ---
  static const Rect judgeJCritHeaven = Rect.fromLTWH(11, 5, 249, 75);

  // --- `CHU_EF_Tap_textAirAction_v10.afb` [1] & [2] (`512x384`) ---
  static const Rect airArchJCrit = Rect.fromLTWH(7, 14, 242, 164);
  static const Rect airArchJustice = Rect.fromLTWH(263, 14, 242, 164);
  static const Rect airArchAttack = Rect.fromLTWH(7, 206, 242, 164);
  static const Rect airArchMiss = Rect.fromLTWH(263, 206, 242, 164);
  static const Rect airArchFast = Rect.fromLTWH(7, 14, 242, 164);
  static const Rect airArchLate = Rect.fromLTWH(263, 14, 242, 164);

  // --- `CHU_EF_Flick_reaction_v10.afb` [0] (`256x128`) ---
  static const Rect flickArrowCrop = Rect.fromLTWH(130, 7, 80, 120);

  // --- Standalone note ribbon crops ---
  static const Rect slideLineCrop = Rect.fromLTWH(12, 0, 39, 128);
  static const Rect airHoldLineCrop = Rect.fromLTWH(12, 0, 40, 64);
  static const Rect airHoldShadowCrop = Rect.fromLTWH(3, 3, 200, 58);

  // --- `CHU_UI_playing_00_v11.dds` (`2048x1368`) Screen 5 Top HUD Crops ---
  // Pixel-verified rows in CHUNITHM X-VERSE `CHU_UI_playing_00_v11.dds`:
  // row 0 (0): BASIC (green), row 1 (189): ADVANCED (orange),
  // row 2 (379): EXPERT (red), row 3 (569): MASTER (purple),
  // row 4 (759): WORLD'S END (rainbow), row 5 (949): Course/Class (gold),
  // row 6 (1139): ULTIMA (black/crimson).
  static double playingHudWingYForDifficulty(Difficulty diff) {
    switch (diff) {
      case Difficulty.basic:
        return 0.0;
      case Difficulty.advanced:
        return 189.0;
      case Difficulty.expert:
        return 379.0;
      case Difficulty.master:
        return 569.0;
      case Difficulty.ultima:
        return 1139.0;
      case Difficulty.worldsEnd:
        return 759.0;
    }
  }

  static Rect playingHudLeftWing(Difficulty diff) =>
      Rect.fromLTWH(0, playingHudWingYForDifficulty(diff), 598, 182);

  static Rect playingHudRightWing(Difficulty diff) =>
      Rect.fromLTWH(598, playingHudWingYForDifficulty(diff), 586, 182);

  static const Rect playingHudCenterTopBar = Rect.fromLTWH(2, 1330, 764, 36);
  static const Rect playingHudGaugeEmpty = Rect.fromLTWH(1190, 293, 544, 58);
  static const Rect playingHudGaugeFilled = Rect.fromLTWH(1190, 231, 544, 58);
  static const Rect playingHudSpeedBar = Rect.fromLTWH(1187, 2, 489, 36);

  /// Resolves the exact embedded DDS index for the body texture inside
  /// `data/svo/ntt_<family>_<WW>.svo`, accounting for the documented
  /// `ntt_extap_05..06` (`[1]`) and `ntt_dmg_05..06` (`[2]`) exporter order traps!
  static int svoBodyDdsIndex(String family, int width) {
    final w = width.clamp(1, 16);
    if (family == 'extap' && (w == 5 || w == 6)) return 1;
    if (family == 'dmg' && (w == 5 || w == 6)) return 2;
    return 0;
  }

  /// Resolves the exact embedded DDS index for the secondary/effect texture
  /// (e.g. ExTap shimmer `[1]`/`[0]`, Air additive bloom `[1]`, AirAction rim `[1]`).
  static int svoEffectDdsIndex(String family, int width) {
    final w = width.clamp(1, 16);
    if (family == 'extap' && (w == 5 || w == 6)) return 0;
    return 1;
  }

  /// Maps any 1..16 lane width to one of our preloaded SVO widths.
  ///
  /// For power-of-two widths (`1, 2, 4, 8, 16`) and common odd widths (`3, 5, 6`),
  /// exact width files are matched directly; remaining widths snap cleanly to
  /// the nearest POT bucket (`01, 02, 04, 08, 16`) which has zero side margin.
  static int bucketWidthFor(int laneWidth, {bool hasNonPot = true}) {
    final w = laneWidth.clamp(1, 16);
    if (hasNonPot && (w == 3 || w == 5 || w == 6)) return w;
    if (w <= 1) return 1;
    if (w == 2) return 2;
    if (w <= 4) return 4;
    if (w <= 8) return 8;
    return 16;
  }

  /// Returns the exact active-ink crop rectangle for `ntt_<family>_<WW>.svo`
  /// body DDS per `specs/authentic_stage_fx.md` Section 1.3.
  static Rect svoActiveCropRect(
    String family,
    int width,
    int texW,
    int texH,
  ) {
    final w = width.clamp(1, 16);
    final tw = texW.toDouble();
    final th = texH.toDouble();

    if (family == 'airup' ||
        family == 'airuptilt' ||
        family == 'airdw' ||
        family == 'airdwtilt') {
      // Air arrow textures are Wx256: y=3..185 contains 3D arrow body + trail skirt.
      final double x0;
      final double x1;
      switch (w) {
        case 1:
          x0 = 10;
          x1 = 53;
          break;
        case 2:
          x0 = 29;
          x1 = 98;
          break;
        case 3:
          x0 = 61;
          x1 = 194;
          break;
        case 4:
          x0 = 30;
          x1 = 225;
          break;
        case 5:
        case 6:
          x0 = 101;
          x1 = 410;
          break;
        case 7:
        case 8:
          x0 = 36;
          x1 = 475;
          break;
        default:
          x0 = 1;
          x1 = tw - 2;
          break;
      }
      return Rect.fromLTRB(
        x0.clamp(0.0, tw - 1.0),
        3.0.clamp(0.0, th - 1.0),
        (x1 + 1.0).clamp(1.0, tw),
        math.min(186.0, th),
      );
    }

    if (family == 'ahact') {
      return Rect.fromLTWH(0, 0, tw, th);
    }

    if (family == 'dmg') {
      if ((w == 5 || w == 6) && texW == 512) {
        return Rect.fromLTRB(64, 0, 448, math.min(121.0, th));
      }
      return Rect.fromLTRB(0, 0, tw, math.min(121.0, th));
    }

    if (family == 'slideend') {
      if (w == 5 && texW == 384) {
        return Rect.fromLTRB(34, 3, 350, math.min(122.0, th));
      }
      if ((w == 9 || w == 10) && texW == 1024) {
        return Rect.fromLTRB(194, 2, 830, math.min(121.0, th));
      }
      if ((w == 11 || w == 12) && texW == 1024) {
        return Rect.fromLTRB(130, 3, 894, math.min(122.0, th));
      }
      if ((w == 13 || w == 14) && texW == 1024) {
        return Rect.fromLTRB(66, 3, 958, math.min(122.0, th));
      }
    }

    // Standard ground capsule (tap, extap, hold, holdend, slide, flick, ahtap):
    // Active vertical span y = 2..120; non-POT widths 03 (256w) and 05..06 (512w)
    // have transparent horizontal side margins that MUST be cropped flush!
    double x0 = 2.0;
    double x1 = tw - 3.0;
    if (w == 1 && texW == 64) {
      x0 = 1.0;
      x1 = 62.0;
    } else if (w == 3 && texW == 256) {
      x0 = 34.0;
      x1 = 221.0;
    } else if ((w == 5 || w == 6) && texW == 512) {
      x0 = 66.0;
      x1 = 445.0;
    }
    return Rect.fromLTRB(
      x0.clamp(0.0, tw - 1.0),
      2.0.clamp(0.0, th - 1.0),
      (x1 + 1.0).clamp(1.0, tw),
      math.min(121.0, th),
    );
  }

  /// Active additive bloom crop for `ntt_airupadd_<WW>.dds` / `ntt_airdwadd_<WW>.dds`.
  static Rect airAdditiveCropRect(int width, int texW, int texH) {
    final base = svoActiveCropRect('airup', width, texW, texH);
    return Rect.fromLTRB(
      base.left,
      12.0.clamp(0.0, texH - 1.0),
      base.right,
      math.min(84.0, texH.toDouble()),
    );
  }

  /// Resolves the `chu_ef_textset.dds` (`512x512`) judge sprite rect for a
  /// given [JudgeKind] and Fast/Late state.
  static Rect judgeRectFor(
    JudgeKind kind, {
    required bool showFastLate,
    required bool isFast,
    required bool isLate,
  }) {
    switch (kind) {
      case JudgeKind.justiceCritical:
        if (showFastLate && isFast) return judgeJCritFast;
        if (showFastLate && isLate) return judgeJCritLate;
        return judgeJCritGold;
      case JudgeKind.justice:
        if (showFastLate && isFast) return judgeJusticeFast;
        if (showFastLate && isLate) return judgeJusticeLate;
        return judgeJustice;
      case JudgeKind.attack:
        if (showFastLate && isFast) return judgeAttackFast;
        if (showFastLate && isLate) return judgeAttackLate;
        return judgeAttack;
      case JudgeKind.miss:
        return judgeMiss;
    }
  }

  /// Resolves the `CHU_EF_Text_AirAction_v10.dds` (`512x384`) crowned arch rect.
  static Rect airArchRectFor(JudgeKind kind) {
    switch (kind) {
      case JudgeKind.justiceCritical:
        return airArchJCrit;
      case JudgeKind.justice:
        return airArchJustice;
      case JudgeKind.attack:
        return airArchAttack;
      case JudgeKind.miss:
        return airArchMiss;
    }
  }

  static String svoPath(String family, int width) {
    final ww = width.clamp(1, 16).toString().padLeft(2, '0');
    return 'data/svo/ntt_${family}_$ww.svo';
  }

  /// Returns flat top-level fallback relative paths for lightweight mounted
  /// pack directories (`<packsDir>/{svo,acroarts,dds,stage/...}`) that omit
  /// Sega's nested `data/` and `data/A000/` prefixes.
  static List<String> flatAssetFallbackPaths(String relPath) {
    final norm = relPath
        .replaceAll('\\', '/')
        .replaceFirst(RegExp(r'^/+'), '')
        .trim();
    if (norm.isEmpty) return const <String>[];
    final lower = norm.toLowerCase();
    final out = <String>[];
    if (lower.startsWith('data/a000/')) {
      final strippedA000 = norm.substring('data/A000/'.length);
      if (strippedA000.isNotEmpty) out.add(strippedA000);
      final strippedData = norm.substring('data/'.length);
      if (strippedData.isNotEmpty && strippedData != strippedA000) {
        out.add(strippedData);
      }
    } else if (lower.startsWith('data/')) {
      final strippedData = norm.substring('data/'.length);
      if (strippedData.isNotEmpty) out.add(strippedData);
    }
    return out;
  }
}

/// Complete GPU texture atlas for the authentic 120fps CHUNITHM X-VERSE 3D stage,
/// notes, bitmap digits, judge callouts, additive FX, stage backdrops, and HUD.
///
/// Supports BOTH:
/// 1. [loadAuthenticArcadeAssets] via [ArcadeTextureAtlas] (decoding live `.dds`,
///    `.svo`, and `.afb` containers from `E:/Game/mate/data/` or `.chupack` VFS).
/// 2. Legacy [loadFromBridge] via [ChuniEngineBridge.decodeImage] (preserving
///    100% compatibility with headless unit tests and minimal mock bridges).
class NoteTextureAtlas extends ChangeNotifier {
  NoteTextureAtlas({
    ui.Image? fieldJoint,
    ui.Image? holdJoint,
    ui.Image? slideJoint,
    ui.Image? slideLine,
    ui.Image? airHoldSlideJoint,
    ui.Image? airTrain,
    ui.Image? stageBackground,
    ui.Image? comboDigits,
    ui.Image? comboLabel,
    ui.Image? scoreDigits,
    ui.Image? scoreComma,
    ui.Image? borderLabels,
    ui.Image? judgeTextAtlas,
    ui.Image? judgeAirActionArch,
    ui.Image? judgeAirActionFL,
    ui.Image? decorativeFrame,
    ui.Image? playingHudSheet,
  }) {
    _fieldJoint = fieldJoint;
    _holdJoint = holdJoint;
    _slideJoint = slideJoint;
    _slideLine = slideLine;
    _airHoldSlideJoint = airHoldSlideJoint;
    _airTrain = airTrain;
    _stageBackground = stageBackground;
    _comboDigits = comboDigits;
    _comboLabel = comboLabel;
    _scoreDigits = scoreDigits;
    _scoreComma = scoreComma;
    _borderLabels = borderLabels;
    _judgeTextAtlas = judgeTextAtlas;
    _judgeAirActionArch = judgeAirActionArch;
    _judgeAirActionFL = judgeAirActionFL;
    _decorativeFrame = decorativeFrame;
    _playingHudSheet = playingHudSheet;
  }

  // Backward-compatible static path constants.
  static const String fieldJointPath = AuthenticStageSpriteSpecs.fieldJointPath;
  static const String holdJointPath = AuthenticStageSpriteSpecs.holdJointPath;
  static const String slideJointPath = AuthenticStageSpriteSpecs.slideJointPath;
  static const String slideLinePath = AuthenticStageSpriteSpecs.slideLinePath;
  static const String airHoldSlideJointPath =
      AuthenticStageSpriteSpecs.airHoldSlideJointPath;
  static const String airTrainPath = AuthenticStageSpriteSpecs.airTrainPath;
  static const String defaultStageBackgroundPath =
      AuthenticStageSpriteSpecs.defaultStageBackdropPath;
  static const String fallbackFieldWallPath =
      AuthenticStageSpriteSpecs.fallbackFieldWallPath;

  // Images created directly by [loadFromBridge] and owned by this atlas.
  // Images borrowed from [ArcadeTextureAtlas] MUST NOT be disposed here.
  final Set<ui.Image> _ownedBridgeImages = <ui.Image>{};

  // --- Standalone DDS note textures ---
  ui.Image? _fieldJoint;
  ui.Image? _holdJoint;
  ui.Image? _slideJoint;
  ui.Image? _slideJointEffect;
  ui.Image? _slideLine;
  ui.Image? _airHoldSlideJoint;
  ui.Image? _airHoldLine;
  ui.Image? _airHoldLinePink;
  ui.Image? _airHoldRoof;
  ui.Image? _airHoldRoofPink;
  ui.Image? _airLadLine;
  ui.Image? _airTrain;
  ui.Image? _fieldWall;

  // --- Stage & Frame & Top HUD ---
  ui.Image? _stageBackground;
  ui.Image? _stageDeckFloor;
  ui.Image? _stageSideRail;
  ui.Image? _stageRing0;
  ui.Image? _stageRing1;
  ui.Image? _decorativeFrame;
  ui.Image? _playingHudSheet;
  String _stageLineColor = 'Orange';

  // --- SVO Highway Lines ---
  ui.Image? _goalLine;
  ui.Image? _barLineWhite;
  ui.Image? _notesFieldLineMajor;
  ui.Image? _notesFieldLineMinor;
  ui.Image? _airHoldShadow;

  // --- SVO Note Capsules (`family -> {width -> ui.Image}`) ---
  final Map<String, Map<int, ui.Image>> _noteBodies =
      <String, Map<int, ui.Image>>{};
  final Map<String, Map<int, ui.Image>> _noteAdditives =
      <String, Map<int, ui.Image>>{};
  ui.Image? _exTapShimmer;
  ui.Image? _airActionRim;
  ui.Image? _damageBiri04;
  ui.Image? _damageBiriEf01;

  // --- Acroarts AFB Bitmap Counters, Judge Art & Additive FX ---
  ui.Image? _comboDigits;
  ui.Image? _comboLabel;
  ui.Image? _scoreLabel;
  ui.Image? _scoreDigits;
  ui.Image? _scoreComma;
  ui.Image? _borderLabels;
  ui.Image? _borderDigits;
  ui.Image? _borderComma;
  ui.Image? _judgeTextAtlas;
  ui.Image? _judgeJCritHeaven;
  ui.Image? _judgeAirActionArch;
  ui.Image? _judgeAirActionFL;
  ui.Image? _tapKeyBeam;
  ui.Image? _airBounceKeyBeam;
  ui.Image? _tapBombYellow;
  ui.Image? _tapBombOrange;
  ui.Image? _tapBombGreen;
  ui.Image? _tapReactionJC;
  ui.Image? _tapReactionJ;
  ui.Image? _tapReactionA;
  ui.Image? _tapUzuJC;
  ui.Image? _tapUzuJ;
  ui.Image? _tapUzuA;
  ui.Image? _tapHamonRing;
  ui.Image? _tapFlash;
  ui.Image? _flickArrow;
  ui.Image? _flickBombStar01;
  ui.Image? _flickBombStar02;
  ui.Image? _slideKeepRing;
  ui.Image? _slideKeepBall;
  ui.Image? _slideKeepLightning;
  ui.Image? _airBombBelt;
  ui.Image? _airBombGlowline;
  ui.Image? _airBombFlareYellow;
  ui.Image? _airDownBombBelt;
  ui.Image? _exNoteAwa01;
  ui.Image? _exNoteRing;

  bool _isLoading = false;
  bool _hasAttemptedLoad = false;
  bool _authenticLoaded = false;
  bool _disposed = false;

  // --- Getters ---
  ui.Image? get fieldJoint => _fieldJoint;
  ui.Image? get holdJoint => _holdJoint;
  ui.Image? get slideJoint => _slideJoint;
  ui.Image? get slideJointEffect => _slideJointEffect;
  ui.Image? get slideLine => _slideLine;
  ui.Image? get airHoldSlideJoint => _airHoldSlideJoint;
  ui.Image? get airHoldLine => _airHoldLine;
  ui.Image? get airHoldLinePink => _airHoldLinePink;
  ui.Image? get airHoldRoof => _airHoldRoof;
  ui.Image? get airHoldRoofPink => _airHoldRoofPink;
  ui.Image? get airLadLine => _airLadLine;
  ui.Image? get airTrain => _airTrain;
  ui.Image? get fieldWall => _fieldWall;

  ui.Image? get stageBackground => _stageBackground;
  ui.Image? get stageDeckFloor => _stageDeckFloor;
  ui.Image? get stageSideRail => _stageSideRail;
  ui.Image? get stageRing0 => _stageRing0;
  ui.Image? get stageRing1 => _stageRing1;
  ui.Image? get decorativeFrame => _decorativeFrame;
  ui.Image? get playingHudSheet => _playingHudSheet;
  String get stageLineColor => _stageLineColor;

  ui.Image? get goalLine => _goalLine;
  ui.Image? get barLineWhite => _barLineWhite;
  ui.Image? get notesFieldLineMajor => _notesFieldLineMajor;
  ui.Image? get notesFieldLineMinor => _notesFieldLineMinor;
  ui.Image? get airHoldShadow => _airHoldShadow;

  ui.Image? get exTapShimmer => _exTapShimmer;
  ui.Image? get airActionRim => _airActionRim;
  ui.Image? get damageBiri04 => _damageBiri04;
  ui.Image? get damageBiriEf01 => _damageBiriEf01;

  ui.Image? get comboDigits => _comboDigits;
  ui.Image? get comboLabel => _comboLabel;
  ui.Image? get scoreLabel => _scoreLabel;
  ui.Image? get scoreDigits => _scoreDigits;
  ui.Image? get scoreComma => _scoreComma;
  ui.Image? get borderLabels => _borderLabels;
  ui.Image? get borderDigits => _borderDigits ?? _scoreDigits;
  ui.Image? get borderComma => _borderComma ?? _scoreComma;
  ui.Image? get judgeTextAtlas => _judgeTextAtlas;
  ui.Image? get judgeJCritHeaven => _judgeJCritHeaven;
  ui.Image? get judgeAirActionArch => _judgeAirActionArch;
  ui.Image? get judgeAirActionFL => _judgeAirActionFL;
  ui.Image? get tapKeyBeam => _tapKeyBeam;
  ui.Image? get airBounceKeyBeam => _airBounceKeyBeam;
  ui.Image? get tapBombYellow => _tapBombYellow;
  ui.Image? get tapBombOrange => _tapBombOrange;
  ui.Image? get tapBombGreen => _tapBombGreen;
  ui.Image? get tapReactionJC => _tapReactionJC;
  ui.Image? get tapReactionJ => _tapReactionJ;
  ui.Image? get tapReactionA => _tapReactionA;
  ui.Image? get tapUzuJC => _tapUzuJC;
  ui.Image? get tapUzuJ => _tapUzuJ;
  ui.Image? get tapUzuA => _tapUzuA;
  ui.Image? get tapHamonRing => _tapHamonRing;
  ui.Image? get tapFlash => _tapFlash;
  ui.Image? get flickArrow => _flickArrow;
  ui.Image? get flickBombStar01 => _flickBombStar01;
  ui.Image? get flickBombStar02 => _flickBombStar02;
  ui.Image? get slideKeepRing => _slideKeepRing;
  ui.Image? get slideKeepBall => _slideKeepBall;
  ui.Image? get slideKeepLightning => _slideKeepLightning;
  ui.Image? get airBombBelt => _airBombBelt;
  ui.Image? get airBombGlowline => _airBombGlowline;
  ui.Image? get airBombFlareYellow => _airBombFlareYellow;
  ui.Image? get airDownBombBelt => _airDownBombBelt;
  ui.Image? get exNoteAwa01 => _exNoteAwa01;
  ui.Image? get exNoteRing => _exNoteRing;

  bool get isLoading => _isLoading;
  bool get hasAttemptedLoad => _hasAttemptedLoad;
  bool get hasAuthenticNotes =>
      _noteBodies.values.any((map) => map.isNotEmpty) ||
      _holdJoint != null ||
      _slideJoint != null ||
      _airHoldSlideJoint != null;
  bool get hasAuthenticLoaded => _authenticLoaded;

  /// Resolves the best width-matched SVO note texture & exact active-ink crop.
  ArcadeNoteTextureSample? resolveNoteTexture(String family, int laneWidth) {
    final map = _noteBodies[family];
    if (map == null || map.isEmpty) return null;

    final clamped = laneWidth.clamp(1, 16);
    int? chosenWidth;
    if (map.containsKey(clamped)) {
      chosenWidth = clamped;
    } else {
      final pot = AuthenticStageSpriteSpecs.bucketWidthFor(
        clamped,
        hasNonPot: false,
      );
      if (map.containsKey(pot)) {
        chosenWidth = pot;
      } else {
        // Fallback to nearest available width in map.
        int bestDist = 999;
        for (final k in map.keys) {
          final d = (k - clamped).abs();
          if (d < bestDist) {
            bestDist = d;
            chosenWidth = k;
          }
        }
      }
    }
    if (chosenWidth == null) return null;
    final img = map[chosenWidth];
    if (img == null) return null;

    final srcRect = AuthenticStageSpriteSpecs.svoActiveCropRect(
      family,
      chosenWidth,
      img.width,
      img.height,
    );
    final addImg = _noteAdditives[family]?[chosenWidth];
    final addRect = addImg != null
        ? AuthenticStageSpriteSpecs.airAdditiveCropRect(
            chosenWidth,
            addImg.width,
            addImg.height,
          )
        : null;

    return ArcadeNoteTextureSample(
      image: img,
      srcRect: srcRect,
      additiveImage: addImg,
      additiveSrcRect: addRect,
    );
  }

  /// Resolves the SVO family key (`tap`, `extap`, `hold`, `slide`, `flick`, `dmg`)
  /// for a ground [ChartNote].
  static String groundFamilyFor(ChartNote note) {
    switch (note.type) {
      case NoteType.exTap:
        return 'extap';
      case NoteType.flick:
        return 'flick';
      case NoteType.hold:
        return 'hold';
      case NoteType.slide:
      case NoteType.slideCurve:
        return 'slide';
      case NoteType.damage:
        return 'dmg';
      case NoteType.airHold:
        return 'ahtap';
      case NoteType.tap:
      default:
        if (note.isEx) return 'extap';
        if (note.isFlick) return 'flick';
        return 'tap';
    }
  }

  /// Resolves the SVO family key (`airup`, `airuptilt`, `airdw`, `airdwtilt`)
  /// for a directional Air [ChartNote].
  static String airFamilyFor(NoteType type) {
    switch (type) {
      case NoteType.airUpLeft:
      case NoteType.airUpRight:
        return 'airuptilt';
      case NoteType.airDown:
        return 'airdw';
      case NoteType.airDownLeft:
      case NoteType.airDownRight:
        return 'airdwtilt';
      case NoteType.airUp:
      default:
        return 'airup';
    }
  }

  int get loadedCount {
    int count = 0;
    if (_fieldJoint != null) count++;
    if (_holdJoint != null) count++;
    if (_slideJoint != null) count++;
    if (_slideJointEffect != null) count++;
    if (_slideLine != null) count++;
    if (_airHoldSlideJoint != null) count++;
    if (_airHoldLine != null) count++;
    if (_airHoldLinePink != null) count++;
    if (_airHoldRoof != null) count++;
    if (_airHoldRoofPink != null) count++;
    if (_airLadLine != null) count++;
    if (_airTrain != null) count++;
    if (_fieldWall != null) count++;
    if (_stageBackground != null) count++;
    if (_stageDeckFloor != null) count++;
    if (_stageSideRail != null) count++;
    if (_stageRing0 != null) count++;
    if (_stageRing1 != null) count++;
    if (_decorativeFrame != null) count++;
    if (_playingHudSheet != null) count++;
    if (_goalLine != null) count++;
    if (_barLineWhite != null) count++;
    if (_notesFieldLineMajor != null) count++;
    if (_notesFieldLineMinor != null) count++;
    if (_airHoldShadow != null) count++;
    if (_exTapShimmer != null) count++;
    if (_airActionRim != null) count++;
    if (_damageBiri04 != null) count++;
    if (_damageBiriEf01 != null) count++;
    if (_comboDigits != null) count++;
    if (_comboLabel != null) count++;
    if (_scoreLabel != null) count++;
    if (_scoreDigits != null) count++;
    if (_scoreComma != null) count++;
    if (_borderLabels != null) count++;
    if (_borderDigits != null) count++;
    if (_borderComma != null) count++;
    if (_judgeTextAtlas != null) count++;
    if (_judgeJCritHeaven != null) count++;
    if (_judgeAirActionArch != null) count++;
    if (_judgeAirActionFL != null) count++;
    if (_tapKeyBeam != null) count++;
    if (_airBounceKeyBeam != null) count++;
    if (_tapBombYellow != null) count++;
    if (_tapBombOrange != null) count++;
    if (_tapBombGreen != null) count++;
    if (_tapReactionJC != null) count++;
    if (_tapReactionJ != null) count++;
    if (_tapReactionA != null) count++;
    if (_tapUzuJC != null) count++;
    if (_tapUzuJ != null) count++;
    if (_tapUzuA != null) count++;
    if (_tapHamonRing != null) count++;
    if (_tapFlash != null) count++;
    if (_flickArrow != null) count++;
    if (_flickBombStar01 != null) count++;
    if (_flickBombStar02 != null) count++;
    if (_slideKeepRing != null) count++;
    if (_slideKeepBall != null) count++;
    if (_slideKeepLightning != null) count++;
    if (_airBombBelt != null) count++;
    if (_airBombGlowline != null) count++;
    if (_airBombFlareYellow != null) count++;
    if (_airDownBombBelt != null) count++;
    if (_exNoteAwa01 != null) count++;
    if (_exNoteRing != null) count++;
    for (final m in _noteBodies.values) {
      count += m.length;
    }
    for (final m in _noteAdditives.values) {
      count += m.length;
    }
    return count;
  }

  bool get hasAnyTexture => loadedCount > 0;

  /// Returns `true` on mobile platforms (Android and iOS, excluding web) where
  /// textures are capped at 2048px, decoded with bounded concurrency, and heavy
  /// 4K v20 flipbooks default to `false`.
  static bool get isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static const List<({String family, List<int> widths, bool loadAdditive, bool loadSecondary})>
      _noteFamilySpecs = <({
    String family,
    List<int> widths,
    bool loadAdditive,
    bool loadSecondary,
  })>[
    (family: 'tap', widths: <int>[1, 2, 4, 8, 16], loadAdditive: false, loadSecondary: false),
    (family: 'extap', widths: <int>[1, 2, 4, 5, 8, 16], loadAdditive: false, loadSecondary: true),
    (family: 'hold', widths: <int>[1, 2, 4, 8, 16], loadAdditive: false, loadSecondary: false),
    (family: 'holdend', widths: <int>[2, 4, 8], loadAdditive: false, loadSecondary: false),
    (family: 'slide', widths: <int>[1, 2, 4, 8, 16], loadAdditive: false, loadSecondary: false),
    (family: 'slideend', widths: <int>[2, 4, 8], loadAdditive: false, loadSecondary: false),
    (family: 'flick', widths: <int>[1, 2, 4, 8, 16], loadAdditive: false, loadSecondary: false),
    (family: 'ahtap', widths: <int>[2, 4, 8], loadAdditive: false, loadSecondary: false),
    (family: 'ahact', widths: <int>[2, 4, 8], loadAdditive: false, loadSecondary: true),
    (family: 'dmg', widths: <int>[2, 4, 5, 8], loadAdditive: false, loadSecondary: true),
    (family: 'airup', widths: <int>[2, 4, 8], loadAdditive: true, loadSecondary: false),
    (family: 'airuptilt', widths: <int>[2, 4, 8], loadAdditive: true, loadSecondary: false),
    (family: 'airdw', widths: <int>[2, 4, 8], loadAdditive: true, loadSecondary: false),
    (family: 'airdwtilt', widths: <int>[2, 4, 8], loadAdditive: true, loadSecondary: false),
  ];

  static const List<String> _batch2AfbPaths = <String>[
    AuthenticStageSpriteSpecs.afbComboCount,
    AuthenticStageSpriteSpecs.afbScoreCount,
    AuthenticStageSpriteSpecs.afbTapText,
    AuthenticStageSpriteSpecs.afbTapTextAirAction,
    AuthenticStageSpriteSpecs.afbTapKeyBeam,
    AuthenticStageSpriteSpecs.afbAirBounceKeyBeam,
    AuthenticStageSpriteSpecs.afbTapBomb,
    AuthenticStageSpriteSpecs.afbTapReactionV10,
    AuthenticStageSpriteSpecs.afbFlickReactionV10,
    AuthenticStageSpriteSpecs.afbFlickBomb,
    AuthenticStageSpriteSpecs.afbSlideKeep,
    AuthenticStageSpriteSpecs.afbAirBomb01,
    AuthenticStageSpriteSpecs.afbAirDownBomb01,
    AuthenticStageSpriteSpecs.afbExNoteNml,
    AuthenticStageSpriteSpecs.afbBorderCount,
  ];

  static const List<String> _batch4StandalonePaths = <String>[
    AuthenticStageSpriteSpecs.playingHudPath,
    AuthenticStageSpriteSpecs.fieldJointPath,
    AuthenticStageSpriteSpecs.holdJointPath,
    AuthenticStageSpriteSpecs.slideJointPath,
    AuthenticStageSpriteSpecs.slideJointEffectPath,
    AuthenticStageSpriteSpecs.slideLinePath,
    AuthenticStageSpriteSpecs.airHoldSlideJointPath,
    AuthenticStageSpriteSpecs.airHoldLinePath,
    AuthenticStageSpriteSpecs.airHoldLinePinkPath,
    AuthenticStageSpriteSpecs.airHoldRoofPath,
    AuthenticStageSpriteSpecs.airHoldRoofPinkPath,
    AuthenticStageSpriteSpecs.airLadLinePath,
    AuthenticStageSpriteSpecs.airTrainPath,
    AuthenticStageSpriteSpecs.fallbackFieldWallPath,
  ];

  static final Expando<Future<void>> _inFlightPrewarm =
      Expando<Future<void>>('note_texture_atlas_prewarm');

  static ({
    String lineColorRaw,
    String lineColorKey,
    String effectiveStageBg,
    String effectiveNfAfb,
    String effectiveBaseAfb,
    String effectiveFrame,
  }) _resolveEffectivePaths({
    required String fallbackLineColor,
    String? stageBackgroundPath,
    String? stageNotesFieldAfbPath,
    String? stageBaseAfbPath,
    String? stageLineColor,
    String? framePath,
  }) {
    // Guard against Sega's blank `"設定なし"` (`stage099999`) AND the 83 yellow
    // `DUMMY / CHU_UI_Stage 960x450` placeholder stages (including `stage000001..000010`);
    // upgrade cleanly to verified real CHUNITHM VERSE `stage000011` / real fallbacks!
    final isPlaceholderStage =
        AuthenticStageSpriteSpecs.isKnownDummyStagePath(stageBackgroundPath);

    final rawColor = isPlaceholderStage
        ? AuthenticStageSpriteSpecs.defaultStageLineColor
        : (stageLineColor ?? fallbackLineColor);
    final lineColorKey = _sanitizeLineColor(rawColor.toLowerCase());

    final effectiveStageBg = (!isPlaceholderStage &&
            stageBackgroundPath != null &&
            stageBackgroundPath.isNotEmpty)
        ? stageBackgroundPath
        : AuthenticStageSpriteSpecs.defaultStageBackdropPath;
    final effectiveNfAfb = (!isPlaceholderStage &&
            stageNotesFieldAfbPath != null &&
            stageNotesFieldAfbPath.isNotEmpty)
        ? stageNotesFieldAfbPath
        : AuthenticStageSpriteSpecs.defaultStageNotesFieldAfb;
    final effectiveBaseAfb = (!isPlaceholderStage &&
            stageBaseAfbPath != null &&
            stageBaseAfbPath.isNotEmpty)
        ? stageBaseAfbPath
        : AuthenticStageSpriteSpecs.defaultStageBaseAfb;
    final effectiveFrame = (framePath != null && framePath.isNotEmpty)
        ? framePath
        : AuthenticStageSpriteSpecs.defaultFramePath;

    return (
      lineColorRaw: rawColor,
      lineColorKey: lineColorKey,
      effectiveStageBg: effectiveStageBg,
      effectiveNfAfb: effectiveNfAfb,
      effectiveBaseAfb: effectiveBaseAfb,
      effectiveFrame: effectiveFrame,
    );
  }

  static ({List<EmbeddedDdsEntry>? entries, bool resolved})
      _lookupCachedEmbeddedWithFlatFallback(
    ArcadeTextureAtlas atlas,
    String relPath, {
    int? maxDimension,
  }) {
    final primary = atlas.getCachedEmbeddedTextures(
      relPath,
      maxDimension: maxDimension,
    );
    if (primary != null && primary.isNotEmpty) {
      return (entries: primary, resolved: true);
    }
    bool allChecked = primary != null;
    for (final alt in AuthenticStageSpriteSpecs.flatAssetFallbackPaths(relPath)) {
      final entries = atlas.getCachedEmbeddedTextures(
        alt,
        maxDimension: maxDimension,
      );
      if (entries != null && entries.isNotEmpty) {
        return (entries: entries, resolved: true);
      }
      if (entries == null) {
        allChecked = false;
      }
    }
    if (allChecked) {
      return (entries: const <EmbeddedDdsEntry>[], resolved: true);
    }
    return (entries: null, resolved: false);
  }

  static ({ui.Image? image, bool resolved}) _lookupCachedTextureWithFlatFallback(
    ArcadeTextureAtlas atlas,
    String relPath, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) {
    final candidates = <String>[
      relPath,
      ...AuthenticStageSpriteSpecs.flatAssetFallbackPaths(relPath),
    ];
    for (final cand in candidates) {
      if (rejectYellowDummyStage && atlas.isCachedYellowDummyStage(cand)) {
        continue;
      }
      final img = atlas.getCached(cand, maxDimension: maxDimension);
      if (img != null) {
        return (image: img, resolved: true);
      }
      if (!atlas.hasCachedTextureEntry(cand, maxDimension: maxDimension)) {
        return (image: null, resolved: false);
      }
    }
    return (image: null, resolved: true);
  }

  static ({ui.Image? image, bool resolved}) _lookupCachedFirstTexture(
    ArcadeTextureAtlas atlas,
    List<String> paths, {
    int? maxDimension,
    bool filterDummyStage = false,
  }) {
    final tried = <String>{};
    for (final p in paths) {
      if (p.isEmpty || !tried.add(p)) continue;
      if (filterDummyStage &&
          AuthenticStageSpriteSpecs.isKnownDummyStagePath(p)) {
        continue;
      }
      final rejectDummy = filterDummyStage &&
          !AuthenticStageSpriteSpecs.isVerifiedRealStagePath(p);
      final hit = _lookupCachedTextureWithFlatFallback(
        atlas,
        p,
        maxDimension: maxDimension,
        rejectYellowDummyStage: rejectDummy,
      );
      if (hit.image != null) {
        return (image: hit.image, resolved: true);
      }
      if (!hit.resolved) {
        return (image: null, resolved: false);
      }
    }
    return (image: null, resolved: true);
  }

  void _applyNfEntries(List<EmbeddedDdsEntry> nfEntries) {
    if (nfEntries.isEmpty) return;
    _stageDeckFloor = nfEntries[0].image;
    for (final e in nfEntries) {
      if (e.name.toLowerCase().contains('side')) {
        _stageSideRail = e.image;
        break;
      }
    }
    _stageSideRail ??= nfEntries.length > 2 ? nfEntries[2].image : null;
  }

  void _applyBaseAfbEntries(List<EmbeddedDdsEntry> stEntries) {
    if (stEntries.isEmpty) return;
    _stageRing0 = stEntries[0].image;
    if (stEntries.length > 1) _stageRing1 = stEntries[1].image;
  }

  void _applyBatch2Afb(int index, List<EmbeddedDdsEntry> entries) {
    switch (index) {
      case 0:
        if (entries.isNotEmpty) _comboDigits = entries[0].image;
        if (entries.length > 1) _comboLabel = entries[1].image;
        break;
      case 1:
        if (entries.isNotEmpty) _scoreLabel = entries[0].image;
        if (entries.length > 1) _scoreDigits = entries[1].image;
        if (entries.length > 2) _scoreComma = entries[2].image;
        break;
      case 2:
        if (entries.isNotEmpty) _judgeTextAtlas = entries[0].image;
        if (entries.length > 1) _judgeJCritHeaven = entries[1].image;
        break;
      case 3:
        if (entries.length > 1) _judgeAirActionArch = entries[1].image;
        if (entries.length > 2) _judgeAirActionFL = entries[2].image;
        break;
      case 4:
        if (entries.isNotEmpty) _tapKeyBeam = entries[0].image;
        break;
      case 5:
        if (entries.isNotEmpty) _airBounceKeyBeam = entries[0].image;
        break;
      case 6:
        if (entries.isNotEmpty) _tapBombYellow = entries[0].image;
        if (entries.length > 1) _tapBombOrange = entries[1].image;
        if (entries.length > 2) _tapBombGreen = entries[2].image;
        break;
      case 7:
        if (entries.length > 6) {
          _tapFlash = entries[1].image;
          _tapUzuA = entries[2].image;
          _tapHamonRing = entries[3].image;
          _tapUzuJC = entries[5].image;
          _tapUzuJ = entries[6].image;
        }
        break;
      case 8:
        if (entries.isNotEmpty) _flickArrow = entries[0].image;
        break;
      case 9:
        if (entries.isNotEmpty) _flickBombStar01 = entries[0].image;
        if (entries.length > 1) _flickBombStar02 = entries[1].image;
        break;
      case 10:
        if (entries.isNotEmpty) _slideKeepRing = entries[0].image;
        if (entries.length > 1) _slideKeepBall = entries[1].image;
        if (entries.length > 2) _slideKeepLightning = entries[2].image;
        break;
      case 11:
        if (entries.length > 1) _airBombGlowline = entries[1].image;
        if (entries.length > 2) _airBombBelt = entries[2].image;
        if (entries.length > 6) _airBombFlareYellow = entries[6].image;
        break;
      case 12:
        if (entries.length > 2) _airDownBombBelt = entries[2].image;
        break;
      case 13:
        if (entries.isNotEmpty) _exNoteAwa01 = entries[0].image;
        if (entries.length > 4) _exNoteRing = entries[4].image;
        break;
      case 14:
        if (entries.isNotEmpty) _borderDigits = entries[0].image;
        if (entries.length > 1) _borderComma = entries[1].image;
        if (entries.length > 2) _borderLabels = entries[2].image;
        break;
    }
  }

  void _applyNoteSvoEntries(
    String family,
    int w,
    List<EmbeddedDdsEntry> entries, {
    required bool loadAdditive,
    required bool loadSecondary,
  }) {
    if (entries.isEmpty) return;
    final bodyIdx = AuthenticStageSpriteSpecs.svoBodyDdsIndex(family, w);
    if (bodyIdx < entries.length) {
      _noteBodies.putIfAbsent(family, () => <int, ui.Image>{})[w] =
          entries[bodyIdx].image;
    }
    if (loadAdditive) {
      final effIdx = AuthenticStageSpriteSpecs.svoEffectDdsIndex(family, w);
      if (effIdx < entries.length) {
        _noteAdditives.putIfAbsent(family, () => <int, ui.Image>{})[w] =
            entries[effIdx].image;
      }
    }
    if (loadSecondary && w == 4) {
      if (family == 'extap' && entries.length > 1) {
        _exTapShimmer ??= entries[1].image;
      } else if (family == 'ahact' && entries.length > 1) {
        _airActionRim ??= entries[1].image;
      } else if (family == 'dmg' && entries.length > 2) {
        _damageBiri04 ??= entries[1].image;
        _damageBiriEf01 ??= entries[2].image;
      }
    }
  }

  void _applyBatch4Standalone(int idx, ui.Image? img) {
    if (img == null) return;
    switch (idx) {
      case 0:
        _playingHudSheet = img;
        break;
      case 1:
        _fieldJoint = img;
        break;
      case 2:
        _holdJoint = img;
        break;
      case 3:
        _slideJoint = img;
        break;
      case 4:
        _slideJointEffect = img;
        break;
      case 5:
        _slideLine = img;
        break;
      case 6:
        _airHoldSlideJoint = img;
        break;
      case 7:
        _airHoldLine = img;
        break;
      case 8:
        _airHoldLinePink = img;
        break;
      case 9:
        _airHoldRoof = img;
        break;
      case 10:
        _airHoldRoofPink = img;
        break;
      case 11:
        _airLadLine = img;
        break;
      case 12:
        _airTrain = img;
        break;
      case 13:
        _fieldWall = img;
        break;
    }
  }

  /// Synchronously binds all already-cached core `.svo`, `.afb`, and `.dds`
  /// textures (plus stage backdrop / frame / HUD if cached) from [atlas]
  /// (defaulting to [ArcadeTextureAtlas.instance]) in 0ms without microtasks or
  /// redundant `notifyListeners()`.
  ///
  /// Returns `true` when ALL requested gameplay textures are already bound (so
  /// callers can skip [loadAuthenticArcadeAssets] entirely). Returns `false`
  /// when any texture (such as an uncached stage background or unwarmed core
  /// bundle) still needs asynchronous decoding via [loadAuthenticArcadeAssets];
  /// any textures that WERE cached remain bound.
  bool tryBindCachedAssetsSynchronously(
    ArcadeTextureAtlas? atlas, {
    String? stageBackgroundPath,
    String? stageNotesFieldAfbPath,
    String? stageBaseAfbPath,
    String? stageLineColor,
    String? framePath,
    bool? includeHighResReactionFlipbooks,
  }) {
    if (_disposed) return false;
    final effectiveAtlas = atlas ?? ArcadeTextureAtlas.instance;
    if (effectiveAtlas.cachedTextureCount == 0 &&
        effectiveAtlas.cachedEmbeddedBundleCount == 0) {
      return false;
    }

    final paths = _resolveEffectivePaths(
      fallbackLineColor: _stageLineColor,
      stageBackgroundPath: stageBackgroundPath,
      stageNotesFieldAfbPath: stageNotesFieldAfbPath,
      stageBaseAfbPath: stageBaseAfbPath,
      stageLineColor: stageLineColor,
      framePath: framePath,
    );
    _stageLineColor = paths.lineColorRaw;

    final mobile = isMobile;
    final int? mobileMaxDim = mobile ? 2048 : null;
    final bool loadV20 = includeHighResReactionFlipbooks ?? !mobile;

    bool allResolved = true;

    // Batch 1: Stage nf_*.afb + st_*.afb + SVO lines
    var nfHit = _lookupCachedEmbeddedWithFlatFallback(
      effectiveAtlas,
      paths.effectiveNfAfb,
      maxDimension: mobileMaxDim,
    );
    if (!nfHit.resolved) {
      allResolved = false;
    } else if (nfHit.entries!.isEmpty &&
        paths.effectiveNfAfb != 'data/A000/stage/stage099999/nf_99999.afb') {
      nfHit = _lookupCachedEmbeddedWithFlatFallback(
        effectiveAtlas,
        'data/A000/stage/stage099999/nf_99999.afb',
        maxDimension: mobileMaxDim,
      );
      if (!nfHit.resolved) allResolved = false;
    }
    if (nfHit.entries != null && nfHit.entries!.isNotEmpty) {
      _applyNfEntries(nfHit.entries!);
    }

    final stHit = _lookupCachedEmbeddedWithFlatFallback(
      effectiveAtlas,
      paths.effectiveBaseAfb,
      maxDimension: mobileMaxDim,
    );
    if (!stHit.resolved) {
      allResolved = false;
    } else if (stHit.entries!.isNotEmpty) {
      _applyBaseAfbEntries(stHit.entries!);
    }

    final goalHit = _lookupCachedEmbeddedWithFlatFallback(
      effectiveAtlas,
      AuthenticStageSpriteSpecs.svoGoalLine,
      maxDimension: mobileMaxDim,
    );
    if (!goalHit.resolved) {
      allResolved = false;
    } else if (goalHit.entries!.isNotEmpty) {
      _goalLine = goalHit.entries![0].image;
    }

    final barHit = _lookupCachedEmbeddedWithFlatFallback(
      effectiveAtlas,
      AuthenticStageSpriteSpecs.svoBarLineWhite,
      maxDimension: mobileMaxDim,
    );
    if (!barHit.resolved) {
      allResolved = false;
    } else if (barHit.entries!.isNotEmpty) {
      _barLineWhite = barHit.entries![0].image;
    }

    var majorHit = _lookupCachedEmbeddedWithFlatFallback(
      effectiveAtlas,
      'data/svo/chu_notesfield_line_${paths.lineColorKey}_04_v10.svo',
      maxDimension: mobileMaxDim,
    );
    if (!majorHit.resolved) {
      allResolved = false;
    } else if (majorHit.entries!.isEmpty && paths.lineColorKey != 'orange') {
      majorHit = _lookupCachedEmbeddedWithFlatFallback(
        effectiveAtlas,
        AuthenticStageSpriteSpecs.svoNotesFieldLineOrange04,
        maxDimension: mobileMaxDim,
      );
      if (!majorHit.resolved) allResolved = false;
    }
    if (majorHit.entries != null && majorHit.entries!.isNotEmpty) {
      _notesFieldLineMajor = majorHit.entries![0].image;
    }

    var minorHit = _lookupCachedEmbeddedWithFlatFallback(
      effectiveAtlas,
      'data/svo/chu_notesfield_line_${paths.lineColorKey}_08_v10.svo',
      maxDimension: mobileMaxDim,
    );
    if (!minorHit.resolved) {
      allResolved = false;
    } else if (minorHit.entries!.isEmpty && paths.lineColorKey != 'orange') {
      minorHit = _lookupCachedEmbeddedWithFlatFallback(
        effectiveAtlas,
        AuthenticStageSpriteSpecs.svoNotesFieldLineOrange08,
        maxDimension: mobileMaxDim,
      );
      if (!minorHit.resolved) allResolved = false;
    }
    if (minorHit.entries != null && minorHit.entries!.isNotEmpty) {
      _notesFieldLineMinor = minorHit.entries![0].image;
    }

    final shadowHit = _lookupCachedEmbeddedWithFlatFallback(
      effectiveAtlas,
      AuthenticStageSpriteSpecs.svoAirHoldShadow04,
      maxDimension: mobileMaxDim,
    );
    if (!shadowHit.resolved) {
      allResolved = false;
    } else if (shadowHit.entries!.isNotEmpty) {
      _airHoldShadow = shadowHit.entries![0].image;
    }

    // Batch 2: Bitmap Counters, Judge Art & Core Additive FX (.afb + PNG fallbacks)
    for (int i = 0; i < _batch2AfbPaths.length; i++) {
      final hit = _lookupCachedEmbeddedWithFlatFallback(
        effectiveAtlas,
        _batch2AfbPaths[i],
        maxDimension: mobileMaxDim,
      );
      if (!hit.resolved) {
        allResolved = false;
      } else if (hit.entries!.isNotEmpty) {
        _applyBatch2Afb(i, hit.entries!);
      }
    }

    if (_judgeTextAtlas == null) {
      final r = _lookupCachedFirstTexture(
        effectiveAtlas,
        const <String>[
          'judge/chu_ef_textset_full.png',
          'extracted_ui_kit/judge/chu_ef_textset_full.png',
        ],
        maxDimension: mobileMaxDim,
      );
      if (!r.resolved) allResolved = false;
      if (r.image != null) _judgeTextAtlas = r.image;
    }
    if (_borderLabels == null) {
      final r = _lookupCachedFirstTexture(
        effectiveAtlas,
        const <String>[
          'digits/border/border.png',
          'extracted_ui_kit/digits/border/border.png',
        ],
        maxDimension: mobileMaxDim,
      );
      if (!r.resolved) allResolved = false;
      if (r.image != null) _borderLabels = r.image;
    }
    if (_comboDigits == null) {
      final r = _lookupCachedFirstTexture(
        effectiveAtlas,
        const <String>[
          'digits/combo/sheet.png',
          'extracted_ui_kit/digits/combo/sheet.png',
        ],
        maxDimension: mobileMaxDim,
      );
      if (!r.resolved) allResolved = false;
      if (r.image != null) _comboDigits = r.image;
    }
    if (_comboLabel == null) {
      final r = _lookupCachedFirstTexture(
        effectiveAtlas,
        const <String>[
          'digits/combo/label_combo.png',
          'extracted_ui_kit/digits/combo/label_combo.png',
        ],
        maxDimension: mobileMaxDim,
      );
      if (!r.resolved) allResolved = false;
      if (r.image != null) _comboLabel = r.image;
    }

    // Batch 3: 14 SVO Note Families
    for (final spec in _noteFamilySpecs) {
      for (final w in spec.widths) {
        final hit = _lookupCachedEmbeddedWithFlatFallback(
          effectiveAtlas,
          AuthenticStageSpriteSpecs.svoPath(spec.family, w),
          maxDimension: mobileMaxDim,
        );
        if (!hit.resolved) {
          allResolved = false;
        } else if (hit.entries!.isNotEmpty) {
          _applyNoteSvoEntries(
            spec.family,
            w,
            hit.entries!,
            loadAdditive: spec.loadAdditive,
            loadSecondary: spec.loadSecondary,
          );
        }
      }
    }

    // Batch 4: Stage backdrop, decorative frame, Top HUD & standalone DDS ribbons
    final stageHit = _lookupCachedFirstTexture(
      effectiveAtlas,
      <String>[
        paths.effectiveStageBg,
        ...AuthenticStageSpriteSpecs.verifiedRealStageBackdropFallbacks,
      ],
      maxDimension: mobileMaxDim,
      filterDummyStage: true,
    );
    if (!stageHit.resolved) {
      allResolved = false;
    } else if (stageHit.image != null) {
      _stageBackground = stageHit.image;
    }

    final frameHit = _lookupCachedFirstTexture(
      effectiveAtlas,
      <String>[
        paths.effectiveFrame,
        AuthenticStageSpriteSpecs.defaultFramePath,
        AuthenticStageSpriteSpecs.fallbackFramePath,
      ],
      maxDimension: mobileMaxDim,
    );
    if (!frameHit.resolved) {
      allResolved = false;
    } else if (frameHit.image != null) {
      _decorativeFrame = frameHit.image;
    }

    for (int i = 0; i < _batch4StandalonePaths.length; i++) {
      final hit = _lookupCachedTextureWithFlatFallback(
        effectiveAtlas,
        _batch4StandalonePaths[i],
        maxDimension: mobileMaxDim,
      );
      if (!hit.resolved) {
        allResolved = false;
      } else if (hit.image != null) {
        _applyBatch4Standalone(i, hit.image);
      }
    }

    // Batch 5 (optional): High-res v20 Starburst Flipbooks
    if (loadV20) {
      final v20Hit = _lookupCachedEmbeddedWithFlatFallback(
        effectiveAtlas,
        AuthenticStageSpriteSpecs.afbTapReactionV20,
        maxDimension: 2048,
      );
      if (!v20Hit.resolved) {
        allResolved = false;
      } else if (v20Hit.entries!.length >= 3) {
        _tapReactionA = v20Hit.entries![0].image;
        _tapReactionJC = v20Hit.entries![1].image;
        _tapReactionJ = v20Hit.entries![2].image;
      }
    }

    if (hasAnyTexture) {
      _authenticLoaded = true;
    }
    if (allResolved) {
      _hasAttemptedLoad = true;
    }
    return allResolved;
  }

  /// Idle prewarm helper that decodes all core gameplay `.svo`, `.afb`, and
  /// standalone `.dds` textures (plus optional stage/frame) into [arcadeAtlas]
  /// (defaulting to [ArcadeTextureAtlas.instance]) using the persistent
  /// background Isolate and mobile bounded concurrency.
  ///
  /// Call once after song library mounts (`ChuniAppController`) so subsequent
  /// gameplay entries hit [tryBindCachedAssetsSynchronously] in 0ms!
  /// Concurrent calls on the same [ArcadeTextureAtlas] share one in-flight task.
  static Future<void> prewarmCoreArcadeAssets({
    ArcadeTextureAtlas? arcadeAtlas,
    ChuniEngineBridge? bridge,
    String? stageBackgroundPath,
    String? stageNotesFieldAfbPath,
    String? stageBaseAfbPath,
    String? stageLineColor,
    String? framePath,
    bool? includeHighResReactionFlipbooks,
  }) {
    final atlas = arcadeAtlas ?? ArcadeTextureAtlas.instance;
    final existing = _inFlightPrewarm[atlas];
    if (existing != null) return existing;

    final future = () async {
      final temp = NoteTextureAtlas();
      try {
        if (temp.tryBindCachedAssetsSynchronously(
          atlas,
          stageBackgroundPath: stageBackgroundPath,
          stageNotesFieldAfbPath: stageNotesFieldAfbPath,
          stageBaseAfbPath: stageBaseAfbPath,
          stageLineColor: stageLineColor,
          framePath: framePath,
          includeHighResReactionFlipbooks: includeHighResReactionFlipbooks,
        )) {
          return;
        }
        await temp.loadAuthenticArcadeAssets(
          arcadeAtlas: atlas,
          bridge: bridge,
          stageBackgroundPath: stageBackgroundPath,
          stageNotesFieldAfbPath: stageNotesFieldAfbPath,
          stageBaseAfbPath: stageBaseAfbPath,
          stageLineColor: stageLineColor,
          framePath: framePath,
          includeHighResReactionFlipbooks: includeHighResReactionFlipbooks,
        );
      } finally {
        temp.dispose();
      }
    }();

    _inFlightPrewarm[atlas] = future;
    future.whenComplete(() {
      if (identical(_inFlightPrewarm[atlas], future)) {
        _inFlightPrewarm[atlas] = null;
      }
    });
    return future;
  }

  /// Loads ALL authentic CHUNITHM X-VERSE stage, note SVO, DDS ribbon, AFB
  /// bitmap counter, judge art, and additive particle FX textures via
  /// [ArcadeTextureAtlas].
  ///
  /// Binds already-cached textures synchronously first, skipping already-cached
  /// bundles/textures so stage switches only decode the newly requested assets.
  /// On mobile (Android & iOS), caps textures at 2048px, uses bounded
  /// concurrency (`2..3`), offloads DDS decoding/premultiplication to the
  /// background Isolate, and defaults [includeHighResReactionFlipbooks] to
  /// `false` (crisp low-VRAM v10 modular FX unless explicitly opted in).
  ///
  /// Gracefully degrades to whatever textures are available (and never throws
  /// in headless test environments where `E:/Game/mate/` is absent).
  Future<void> loadAuthenticArcadeAssets({
    ArcadeTextureAtlas? arcadeAtlas,
    ChuniEngineBridge? bridge,
    String? stageBackgroundPath,
    String? stageNotesFieldAfbPath,
    String? stageBaseAfbPath,
    String? stageLineColor,
    String? framePath,
    bool? includeHighResReactionFlipbooks,
  }) async {
    if (_disposed || _isLoading) return;
    _isLoading = true;
    final atlas = arcadeAtlas ?? ArcadeTextureAtlas.instance;
    if (bridge != null && atlas.bridge == null) {
      atlas.configure(bridge: bridge);
    }

    try {
      final mobile = isMobile;
      final int? mobileMaxDim = mobile ? 2048 : null;
      final bool loadV20 = includeHighResReactionFlipbooks ?? !mobile;

      // 0ms synchronous cache-hit fast path: bind everything already cached!
      final alreadyComplete = tryBindCachedAssetsSynchronously(
        atlas,
        stageBackgroundPath: stageBackgroundPath,
        stageNotesFieldAfbPath: stageNotesFieldAfbPath,
        stageBaseAfbPath: stageBaseAfbPath,
        stageLineColor: stageLineColor,
        framePath: framePath,
        includeHighResReactionFlipbooks: loadV20,
      );
      if (alreadyComplete) {
        return;
      }

      final paths = _resolveEffectivePaths(
        fallbackLineColor: _stageLineColor,
        stageBackgroundPath: stageBackgroundPath,
        stageNotesFieldAfbPath: stageNotesFieldAfbPath,
        stageBaseAfbPath: stageBaseAfbPath,
        stageLineColor: stageLineColor,
        framePath: framePath,
      );
      _stageLineColor = paths.lineColorRaw;

      Future<List<T>> runBounded<T>(
        List<Future<T> Function()> tasks, {
        int concurrency = 3,
      }) async {
        if (tasks.isEmpty) return <T>[];
        if (!mobile) {
          return Future.wait<T>(tasks.map((fn) => fn()));
        }
        final results = <T>[];
        for (int i = 0; i < tasks.length; i += concurrency) {
          if (_disposed) break;
          final end = math.min(i + concurrency, tasks.length);
          final chunk = await Future.wait<T>(
            tasks.sublist(i, end).map((fn) => fn()),
          );
          results.addAll(chunk);
          // Yield to frame pump between decode chunks on mobile to avoid jank/OOM spikes.
          await Future<void>.delayed(Duration.zero);
        }
        return results;
      }

      // Batch 1: Stage nf_*.afb + st_*.afb + SVO goalline/barline/lane lines
      // (skipping items already bound from cache to avoid unnecessary yields).
      final batch1Paths = <String>[
        paths.effectiveNfAfb,
        paths.effectiveBaseAfb,
        AuthenticStageSpriteSpecs.svoGoalLine,
        AuthenticStageSpriteSpecs.svoBarLineWhite,
        'data/svo/chu_notesfield_line_${paths.lineColorKey}_04_v10.svo',
        'data/svo/chu_notesfield_line_${paths.lineColorKey}_08_v10.svo',
        AuthenticStageSpriteSpecs.svoAirHoldShadow04,
      ];
      final batch1Results = List<List<EmbeddedDdsEntry>?>.filled(7, null);
      final batch1Tasks = <Future<void> Function()>[];
      for (int i = 0; i < batch1Paths.length; i++) {
        final hit = _lookupCachedEmbeddedWithFlatFallback(
          atlas,
          batch1Paths[i],
          maxDimension: mobileMaxDim,
        );
        if (hit.resolved) {
          batch1Results[i] = hit.entries!;
        } else {
          final idx = i;
          batch1Tasks.add(() async {
            batch1Results[idx] = await _loadEmbeddedWithFlatFallback(
              atlas,
              batch1Paths[idx],
              maxDimension: mobileMaxDim,
            );
          });
        }
      }
      if (batch1Tasks.isNotEmpty) {
        await runBounded<void>(batch1Tasks, concurrency: 3);
      }
      if (_disposed) return;

      var nfEntries = batch1Results[0] ?? const <EmbeddedDdsEntry>[];
      // Modern stages (e.g. stage000011 VERSE, stage000010 LUMINOUS) ship a
      // thin 31KB nf_*.afb stub referencing the shared notes-field deck floor
      // and brushed side rails in stage099999/nf_99999.afb.
      if (nfEntries.isEmpty &&
          paths.effectiveNfAfb != 'data/A000/stage/stage099999/nf_99999.afb') {
        final nfFallbackHit = _lookupCachedEmbeddedWithFlatFallback(
          atlas,
          'data/A000/stage/stage099999/nf_99999.afb',
          maxDimension: mobileMaxDim,
        );
        nfEntries = nfFallbackHit.resolved
            ? nfFallbackHit.entries!
            : await _loadEmbeddedWithFlatFallback(
                atlas,
                'data/A000/stage/stage099999/nf_99999.afb',
                maxDimension: mobileMaxDim,
              );
        if (_disposed) return;
      }
      _applyNfEntries(nfEntries);
      _applyBaseAfbEntries(batch1Results[1] ?? const <EmbeddedDdsEntry>[]);
      if (batch1Results[2] != null && batch1Results[2]!.isNotEmpty) {
        _goalLine = batch1Results[2]![0].image;
      }
      if (batch1Results[3] != null && batch1Results[3]!.isNotEmpty) {
        _barLineWhite = batch1Results[3]![0].image;
      }

      var fieldLineMajorEntries = batch1Results[4] ?? const <EmbeddedDdsEntry>[];
      if (fieldLineMajorEntries.isEmpty && paths.lineColorKey != 'orange') {
        final hit = _lookupCachedEmbeddedWithFlatFallback(
          atlas,
          AuthenticStageSpriteSpecs.svoNotesFieldLineOrange04,
          maxDimension: mobileMaxDim,
        );
        fieldLineMajorEntries = hit.resolved
            ? hit.entries!
            : await _loadEmbeddedWithFlatFallback(
                atlas,
                AuthenticStageSpriteSpecs.svoNotesFieldLineOrange04,
                maxDimension: mobileMaxDim,
              );
        if (_disposed) return;
      }
      var fieldLineMinorEntries = batch1Results[5] ?? const <EmbeddedDdsEntry>[];
      if (fieldLineMinorEntries.isEmpty && paths.lineColorKey != 'orange') {
        final hit = _lookupCachedEmbeddedWithFlatFallback(
          atlas,
          AuthenticStageSpriteSpecs.svoNotesFieldLineOrange08,
          maxDimension: mobileMaxDim,
        );
        fieldLineMinorEntries = hit.resolved
            ? hit.entries!
            : await _loadEmbeddedWithFlatFallback(
                atlas,
                AuthenticStageSpriteSpecs.svoNotesFieldLineOrange08,
                maxDimension: mobileMaxDim,
              );
        if (_disposed) return;
      }
      if (fieldLineMajorEntries.isNotEmpty) {
        _notesFieldLineMajor = fieldLineMajorEntries[0].image;
      }
      if (fieldLineMinorEntries.isNotEmpty) {
        _notesFieldLineMinor = fieldLineMinorEntries[0].image;
      }
      if (batch1Results[6] != null && batch1Results[6]!.isNotEmpty) {
        _airHoldShadow = batch1Results[6]![0].image;
      }

      // Batch 2: Bitmap Counters, Judge Art & Core Additive FX (.afb).
      final batch2Tasks = <Future<void> Function()>[];
      for (int i = 0; i < _batch2AfbPaths.length; i++) {
        final hit = _lookupCachedEmbeddedWithFlatFallback(
          atlas,
          _batch2AfbPaths[i],
          maxDimension: mobileMaxDim,
        );
        if (hit.resolved) {
          _applyBatch2Afb(i, hit.entries!);
        } else {
          final idx = i;
          batch2Tasks.add(() async {
            final entries = await _loadEmbeddedWithFlatFallback(
              atlas,
              _batch2AfbPaths[idx],
              maxDimension: mobileMaxDim,
            );
            if (!_disposed) {
              _applyBatch2Afb(idx, entries);
            }
          });
        }
      }
      bool loadedNewBatch2 = batch2Tasks.isNotEmpty;
      if (batch2Tasks.isNotEmpty) {
        await runBounded<void>(batch2Tasks, concurrency: 3);
      }
      if (_disposed) return;

      // Fallback to pre-extracted `extracted_ui_kit` PNGs on mobile / lightweight
      // starter packs if any .afb container wasn't bundled in the VFS layer.
      if (_judgeTextAtlas == null) {
        final cached = _lookupCachedFirstTexture(
          atlas,
          const <String>[
            'judge/chu_ef_textset_full.png',
            'extracted_ui_kit/judge/chu_ef_textset_full.png',
          ],
          maxDimension: mobileMaxDim,
        );
        _judgeTextAtlas = cached.resolved
            ? cached.image
            : await _loadFirstTexture(
                atlas,
                const <String>[
                  'judge/chu_ef_textset_full.png',
                  'extracted_ui_kit/judge/chu_ef_textset_full.png',
                ],
                maxDimension: mobileMaxDim,
              );
        if (_disposed) return;
      }
      if (_borderLabels == null) {
        final cached = _lookupCachedFirstTexture(
          atlas,
          const <String>[
            'digits/border/border.png',
            'extracted_ui_kit/digits/border/border.png',
          ],
          maxDimension: mobileMaxDim,
        );
        _borderLabels = cached.resolved
            ? cached.image
            : await _loadFirstTexture(
                atlas,
                const <String>[
                  'digits/border/border.png',
                  'extracted_ui_kit/digits/border/border.png',
                ],
                maxDimension: mobileMaxDim,
              );
        if (_disposed) return;
      }
      if (_comboDigits == null) {
        final cached = _lookupCachedFirstTexture(
          atlas,
          const <String>[
            'digits/combo/sheet.png',
            'extracted_ui_kit/digits/combo/sheet.png',
          ],
          maxDimension: mobileMaxDim,
        );
        _comboDigits = cached.resolved
            ? cached.image
            : await _loadFirstTexture(
                atlas,
                const <String>[
                  'digits/combo/sheet.png',
                  'extracted_ui_kit/digits/combo/sheet.png',
                ],
                maxDimension: mobileMaxDim,
              );
        if (_disposed) return;
      }
      if (_comboLabel == null) {
        final cached = _lookupCachedFirstTexture(
          atlas,
          const <String>[
            'digits/combo/label_combo.png',
            'extracted_ui_kit/digits/combo/label_combo.png',
          ],
          maxDimension: mobileMaxDim,
        );
        _comboLabel = cached.resolved
            ? cached.image
            : await _loadFirstTexture(
                atlas,
                const <String>[
                  'digits/combo/label_combo.png',
                  'extracted_ui_kit/digits/combo/label_combo.png',
                ],
                maxDimension: mobileMaxDim,
              );
        if (_disposed) return;
      }

      // Immediately expose judge sprites, bitmap counters & hit FX to the 120fps
      // renderer if Batch 2 actually decoded new textures!
      if (!_disposed && loadedNewBatch2 && hasAnyTexture) {
        notifyListeners();
      }

      // Batch 3: Authentic 3D Note SVO capsules using the Fast 5-Bucket
      // Preload Shortcut (`specs/authentic_stage_fx.md` 1.3) + verified w05
      // index-trap samples (`extap_05`, `dmg_05`), pinned in `_embeddedCache`!
      for (final spec in _noteFamilySpecs) {
        await _loadNoteFamilySvos(
          atlas,
          spec.family,
          spec.widths,
          loadAdditive: spec.loadAdditive,
          loadSecondary: spec.loadSecondary,
        );
        if (_disposed) return;
      }

      // Batch 4 (LAST so standalone textures sit at the hottest tail of
      // ArcadeTextureAtlas._cache and are never evicted): Stage backdrop,
      // decorative frame, Top HUD, standalone DDS ribbons & FieldWall.
      final batch4Tasks = <Future<void> Function()>[];

      final stagePaths = <String>[
        paths.effectiveStageBg,
        ...AuthenticStageSpriteSpecs.verifiedRealStageBackdropFallbacks,
      ];
      final cachedStage = _lookupCachedFirstTexture(
        atlas,
        stagePaths,
        maxDimension: mobileMaxDim,
        filterDummyStage: true,
      );
      if (cachedStage.resolved) {
        _stageBackground = cachedStage.image ?? _stageBackground;
      } else {
        batch4Tasks.add(() async {
          final img = await _loadFirstNonDummyStageTexture(
            atlas,
            stagePaths,
            maxDimension: mobileMaxDim,
          );
          if (!_disposed && img != null) _stageBackground = img;
        });
      }

      final framePaths = <String>[
        paths.effectiveFrame,
        AuthenticStageSpriteSpecs.defaultFramePath,
        AuthenticStageSpriteSpecs.fallbackFramePath,
      ];
      final cachedFrame = _lookupCachedFirstTexture(
        atlas,
        framePaths,
        maxDimension: mobileMaxDim,
      );
      if (cachedFrame.resolved) {
        _decorativeFrame = cachedFrame.image ?? _decorativeFrame;
      } else {
        batch4Tasks.add(() async {
          final img = await _loadFirstTexture(
            atlas,
            framePaths,
            maxDimension: mobileMaxDim,
          );
          if (!_disposed && img != null) _decorativeFrame = img;
        });
      }

      for (int i = 0; i < _batch4StandalonePaths.length; i++) {
        final hit = _lookupCachedTextureWithFlatFallback(
          atlas,
          _batch4StandalonePaths[i],
          maxDimension: mobileMaxDim,
        );
        if (hit.resolved) {
          _applyBatch4Standalone(i, hit.image);
        } else {
          final idx = i;
          batch4Tasks.add(() async {
            final img = await _loadTextureWithFlatFallback(
              atlas,
              _batch4StandalonePaths[idx],
              maxDimension: mobileMaxDim,
            );
            if (!_disposed) {
              _applyBatch4Standalone(idx, img);
            }
          });
        }
      }

      if (batch4Tasks.isNotEmpty) {
        await runBounded<void>(batch4Tasks, concurrency: 3);
      }
      if (_disposed) return;

      // Notify listeners as soon as core notes/stage/HUD/modular FX are ready
      // when optional Batch 5 is about to run; otherwise `finally` notifies once.
      _authenticLoaded = hasAnyTexture;
      _hasAttemptedLoad = true;

      // Batch 5 (optional): 60fps 8x8 Starburst Flipbooks (`CHU_EF_Tap_reaction_v20.afb`,
      // downsampled to 2048x2048 = 256x256 per cell for low VRAM & blazing speed).
      if (loadV20 && !_disposed) {
        notifyListeners();
        final v20Hit = _lookupCachedEmbeddedWithFlatFallback(
          atlas,
          AuthenticStageSpriteSpecs.afbTapReactionV20,
          maxDimension: 2048,
        );
        final react20 = v20Hit.resolved
            ? v20Hit.entries!
            : await _loadEmbeddedWithFlatFallback(
                atlas,
                AuthenticStageSpriteSpecs.afbTapReactionV20,
                maxDimension: 2048,
              );
        if (!_disposed && react20.length >= 3) {
          _tapReactionA = react20[0].image;
          _tapReactionJC = react20[1].image;
          _tapReactionJ = react20[2].image;
        }
      }
    } finally {
      _isLoading = false;
      _hasAttemptedLoad = true;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  Future<List<EmbeddedDdsEntry>> _loadEmbeddedWithFlatFallback(
    ArcadeTextureAtlas atlas,
    String relPath, {
    int? maxDimension,
  }) async {
    final primary = await atlas.loadEmbeddedTextures(
      relPath,
      maxDimension: maxDimension,
    );
    if (primary.isNotEmpty || _disposed) return primary;
    for (final alt in AuthenticStageSpriteSpecs.flatAssetFallbackPaths(relPath)) {
      if (_disposed) return const <EmbeddedDdsEntry>[];
      final entries = await atlas.loadEmbeddedTextures(
        alt,
        maxDimension: maxDimension,
      );
      if (entries.isNotEmpty) return entries;
    }
    return const <EmbeddedDdsEntry>[];
  }

  static Future<ui.Image?> _loadTextureWithFlatFallback(
    ArcadeTextureAtlas atlas,
    String relPath, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) async {
    final primary = await atlas.loadTexture(
      relPath,
      maxDimension: maxDimension,
      rejectYellowDummyStage: rejectYellowDummyStage,
    );
    if (primary != null) return primary;
    for (final alt in AuthenticStageSpriteSpecs.flatAssetFallbackPaths(relPath)) {
      final img = await atlas.loadTexture(
        alt,
        maxDimension: maxDimension,
        rejectYellowDummyStage: rejectYellowDummyStage,
      );
      if (img != null) return img;
    }
    return null;
  }

  Future<void> _loadNoteFamilySvos(
    ArcadeTextureAtlas atlas,
    String family,
    List<int> widths, {
    bool loadAdditive = false,
    bool loadSecondary = false,
  }) async {
    if (_disposed) return;

    final mobile = isMobile;
    final int? mobileMaxDim = mobile ? 2048 : null;

    // Bind already-cached widths synchronously and only queue uncached widths.
    final pendingWidths = <int>[];
    for (final w in widths) {
      final relPath = AuthenticStageSpriteSpecs.svoPath(family, w);
      final hit = _lookupCachedEmbeddedWithFlatFallback(
        atlas,
        relPath,
        maxDimension: mobileMaxDim,
      );
      if (hit.resolved) {
        _applyNoteSvoEntries(
          family,
          w,
          hit.entries!,
          loadAdditive: loadAdditive,
          loadSecondary: loadSecondary,
        );
      } else {
        pendingWidths.add(w);
      }
    }
    if (pendingWidths.isEmpty) return;

    Future<void> loadWidth(int w) async {
      final relPath = AuthenticStageSpriteSpecs.svoPath(family, w);
      final entries = await _loadEmbeddedWithFlatFallback(
        atlas,
        relPath,
        maxDimension: mobileMaxDim,
      );
      if (_disposed || entries.isEmpty) return;
      _applyNoteSvoEntries(
        family,
        w,
        entries,
        loadAdditive: loadAdditive,
        loadSecondary: loadSecondary,
      );
    }

    if (mobile) {
      for (int i = 0; i < pendingWidths.length; i += 2) {
        if (_disposed) return;
        final end = math.min(i + 2, pendingWidths.length);
        await Future.wait<void>(pendingWidths.sublist(i, end).map(loadWidth));
        await Future<void>.delayed(Duration.zero);
      }
      return;
    }

    await Future.wait<void>(pendingWidths.map(loadWidth));
  }

  static Future<ui.Image?> _loadFirstNonDummyStageTexture(
    ArcadeTextureAtlas atlas,
    List<String> paths, {
    int? maxDimension,
  }) async {
    final tried = <String>{};
    for (final p in paths) {
      if (p.isEmpty || !tried.add(p)) continue;
      if (AuthenticStageSpriteSpecs.isKnownDummyStagePath(p)) continue;
      // Verified non-DUMMY stages (e.g. stage000011, 24201, 24901, 26401)
      // skip even the CPU 4-corner check; custom/third-party stages are checked
      // directly on CPU RGBA pixels BEFORE GPU upload (zero GPU readback!).
      final rejectDummy = !AuthenticStageSpriteSpecs.isVerifiedRealStagePath(p);
      final img = await _loadTextureWithFlatFallback(
        atlas,
        p,
        maxDimension: maxDimension,
        rejectYellowDummyStage: rejectDummy,
      );
      if (img != null) return img;
    }
    return null;
  }

  /// Pure-CPU 4-corner pixel check that detects Sega's bright-yellow symmetric
  /// `DUMMY / CHU_UI_Stage 960 x 450 px` placeholder directly on RGBA8888 bytes
  /// BEFORE uploading to the GPU (eliminating Vulkan/Metal GPU readback stalls).
  static bool isYellowDummyStageRgba(
    Uint8List rgbaBytes,
    int width,
    int height,
  ) =>
      ArcadeDdsExtractor.isYellowDummyStageRgba(rgbaBytes, width, height);

  static Future<ui.Image?> _loadFirstTexture(
    ArcadeTextureAtlas atlas,
    List<String> paths, {
    int? maxDimension,
  }) async {
    for (final p in paths) {
      final img = await _loadTextureWithFlatFallback(
        atlas,
        p,
        maxDimension: maxDimension,
      );
      if (img != null) return img;
    }
    return null;
  }

  static String _sanitizeLineColor(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'white':
        return 'white';
      case 'skyblue':
        return 'skyblue';
      case 'yellow':
        return 'yellow';
      case 'blue':
        return 'blue';
      case 'green':
        return 'green';
      case 'navy':
        return 'navy';
      case 'olive':
        return 'olive';
      case 'purple':
        return 'purple';
      case 'red':
        return 'red';
      case 'orange':
      default:
        return 'orange';
    }
  }

  /// Legacy bridge loader (kept 100% compatible with existing unit tests).
  Future<void> loadFromBridge(
    ChuniEngineBridge bridge, {
    String? stageBackgroundPath,
  }) async {
    if (_disposed || _isLoading) return;
    _isLoading = true;

    final stagePath =
        (stageBackgroundPath != null && stageBackgroundPath.isNotEmpty)
            ? stageBackgroundPath
            : defaultStageBackgroundPath;

    final results = await Future.wait<ui.Image?>([
      _decodeOne(bridge, fieldJointPath),
      _decodeOne(bridge, holdJointPath),
      _decodeOne(bridge, slideJointPath),
      _decodeOne(bridge, slideLinePath),
      _decodeOne(bridge, airHoldSlideJointPath),
      _decodeOne(bridge, airTrainPath),
      _decodeFirstAvailable(bridge, [
        stagePath,
        if (stagePath != fallbackFieldWallPath) fallbackFieldWallPath,
      ]),
    ]);

    if (_disposed) {
      for (final img in results) {
        img?.dispose();
      }
      return;
    }

    _replaceOwnedImage(_fieldJoint, results[0], (v) => _fieldJoint = v);
    _replaceOwnedImage(_holdJoint, results[1], (v) => _holdJoint = v);
    _replaceOwnedImage(_slideJoint, results[2], (v) => _slideJoint = v);
    _replaceOwnedImage(_slideLine, results[3], (v) => _slideLine = v);
    _replaceOwnedImage(
      _airHoldSlideJoint,
      results[4],
      (v) => _airHoldSlideJoint = v,
    );
    _replaceOwnedImage(_airTrain, results[5], (v) => _airTrain = v);
    _replaceOwnedImage(
      _stageBackground,
      results[6],
      (v) => _stageBackground = v,
    );

    _isLoading = false;
    _hasAttemptedLoad = true;
    notifyListeners();
  }

  void _replaceOwnedImage(
    ui.Image? previous,
    ui.Image? next,
    void Function(ui.Image?) assign,
  ) {
    if (identical(previous, next)) return;
    if (previous != null && _ownedBridgeImages.remove(previous)) {
      previous.dispose();
    }
    if (next != null) {
      _ownedBridgeImages.add(next);
    }
    assign(next);
  }

  static Future<ui.Image?> _decodeFirstAvailable(
    ChuniEngineBridge bridge,
    List<String> paths,
  ) async {
    for (final p in paths) {
      final img = await _decodeOne(bridge, p);
      if (img != null) return img;
    }
    return null;
  }

  static Future<ui.Image?> _decodeOne(
    ChuniEngineBridge bridge,
    String vfsRelPath,
  ) async {
    final candidates = <String>[
      vfsRelPath,
      ...AuthenticStageSpriteSpecs.flatAssetFallbackPaths(vfsRelPath),
    ];
    for (final candidate in candidates) {
      try {
        final decoded = await bridge.decodeImage(candidate);
        if (decoded == null ||
            decoded.width <= 0 ||
            decoded.height <= 0 ||
            decoded.pixels.length < decoded.width * decoded.height * 4) {
          continue;
        }
        return await _rgbaToUiImage(decoded);
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  static Future<ui.Image> _rgbaToUiImage(DecodedRgbaImage img) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      img.pixels,
      img.width,
      img.height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  void _clearAllReferences() {
    for (final img in _ownedBridgeImages) {
      img.dispose();
    }
    _ownedBridgeImages.clear();

    _fieldJoint = null;
    _holdJoint = null;
    _slideJoint = null;
    _slideJointEffect = null;
    _slideLine = null;
    _airHoldSlideJoint = null;
    _airHoldLine = null;
    _airHoldLinePink = null;
    _airHoldRoof = null;
    _airHoldRoofPink = null;
    _airLadLine = null;
    _airTrain = null;
    _fieldWall = null;
    _stageBackground = null;
    _stageDeckFloor = null;
    _stageSideRail = null;
    _stageRing0 = null;
    _stageRing1 = null;
    _decorativeFrame = null;
    _playingHudSheet = null;
    _goalLine = null;
    _barLineWhite = null;
    _notesFieldLineMajor = null;
    _notesFieldLineMinor = null;
    _airHoldShadow = null;
    _exTapShimmer = null;
    _airActionRim = null;
    _damageBiri04 = null;
    _damageBiriEf01 = null;
    _comboDigits = null;
    _comboLabel = null;
    _scoreLabel = null;
    _scoreDigits = null;
    _scoreComma = null;
    _borderLabels = null;
    _borderDigits = null;
    _borderComma = null;
    _judgeTextAtlas = null;
    _judgeJCritHeaven = null;
    _judgeAirActionArch = null;
    _judgeAirActionFL = null;
    _tapKeyBeam = null;
    _airBounceKeyBeam = null;
    _tapBombYellow = null;
    _tapBombOrange = null;
    _tapBombGreen = null;
    _tapReactionJC = null;
    _tapReactionJ = null;
    _tapReactionA = null;
    _tapUzuJC = null;
    _tapUzuJ = null;
    _tapUzuA = null;
    _tapHamonRing = null;
    _tapFlash = null;
    _flickArrow = null;
    _flickBombStar01 = null;
    _flickBombStar02 = null;
    _slideKeepRing = null;
    _slideKeepBall = null;
    _slideKeepLightning = null;
    _airBombBelt = null;
    _airBombGlowline = null;
    _airBombFlareYellow = null;
    _airDownBombBelt = null;
    _exNoteAwa01 = null;
    _exNoteRing = null;
    _noteBodies.clear();
    _noteAdditives.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    _clearAllReferences();
    super.dispose();
  }
}
