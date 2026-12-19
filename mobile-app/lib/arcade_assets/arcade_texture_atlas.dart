import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core_types/interfaces.dart';
import 'arcade_dds_extractor.dart';

/// Verified CHUNITHM X-VERSE (v2.50) authentic texture paths, embedded SVO/AFB
/// keys, and pixel-exact Surfride (`.srd`) UV crop presets.
class ArcadeAtlasPresets {
  ArcadeAtlasPresets._();

  // --- Title / Attract / Entry / Shutter ---
  static const String commonBgXverse =
      'data/surfboard/texture/CHU_UI_Common_BK_00_x_verse_x.dds';
  static const String commonBgMate =
      'data/surfboard/texture/CHU_UI_Common_BK_00_Mate.dds';
  static const String commonBgMateCloud =
      'data/surfboard/texture/CHU_UI_Common_BK_00_Mate_cloud.dds';
  static const String commonBgSun =
      'data/surfboard/texture/CHU_UI_Common_BK_02_sun.dds';
  static const String commonBgMateBelt =
      'data/surfboard/texture/CHU_UI_Common_BK_03_Mate_a.dds';
  static const String commonBgMateLoopText =
      'data/surfboard/texture/CHU_UI_Common_BK_03_Mate_a_looptext.dds';
  static const String advertiseAtlas =
      'data/surfboard/texture/CHU_UI_Advertise_00_v250.dds';
  static const String advertiseChuniLogoBg =
      'data/surfboard/texture/CHU_UI_Advertise_chunilogo_BG.dds';
  static const String advertiseSegaLogo =
      'data/surfboard/texture/CHU_UI_Advertise_segalogo.dds';
  static const String advertiseAllnetLogo =
      'data/surfboard/texture/CHU_UI_Advertise_Allnetlogo.dds';
  static const String entryAimeGuide =
      'data/surfboard/texture/CHU_UI_Entry_00_aime_v11.dds';
  static const String entryReader =
      'data/surfboard/texture/CHU_UI_Entry_01_v10.dds';
  static const String entryUiAtlas =
      'data/surfboard/texture/CHU_UI_Entry_00_v11.dds';
  static const String transitionBanner =
      'data/surfboard/texture/CHU_UI_Transition_v250.dds';
  static const String shutterFull =
      'data/surfboard/texture/CHU_UI_UnlockChallenge_shutter.dds';
  static const String transitionCropMask =
      'data/surfboard/texture/CHU_UI_Common_Transition_CropMask_01.dds';

  // --- Common Player Header / Avatar / Rating / Timer ---
  static const String ratingBadges =
      'data/surfboard/texture/CHU_UI_Common_rating_00_v13.dds';
  static const String timerSheet =
      'data/surfboard/texture/CHU_UI_Time_00_v10.dds';
  static const String timerTitleHeaders =
      'data/surfboard/texture/CHU_UI_Time_title_00_v11.dds';
  static const String trophyRankRibbons =
      'data/surfboard/texture/CHU_UI_title_rank_00_v10.dds';
  static const String avatarBody =
      'data/surfboard/texture/CHU_UI_Common_Avatar_body_00.dds';
  static const String avatarFace =
      'data/surfboard/texture/CHU_UI_Common_Avatar_face_00.dds';
  static const String avatarBox =
      'data/surfboard/texture/CHU_UI_Common_AvatarBox_00.dds';
  static const String commonUiFrame =
      'data/surfboard/texture/CHU_UI_Common_01_v11.dds';

  // --- Song Select ---
  static const String selectTagBase =
      'data/surfboard/texture/CHU_UI_select_tag_base_v11.dds';
  static const String selectGenreTabs =
      'data/surfboard/texture/CHU_UI_select_genre_00.dds';
  static const String selectGenreBadges =
      'data/surfboard/texture/CHU_UI_select_genre_badge_00.dds';
  static const String selectCommonBox =
      'data/surfboard/texture/CHU_UI_Common_select_box_00.dds';
  static const String selectMusicBox =
      'data/surfboard/texture/CHU_UI_Select_musicbox_00.dds';

  // --- Playing HUD & Result ---
  static const String playingHud =
      'data/surfboard/texture/CHU_UI_playing_00_v11.dds';
  static const String resultFrame00 =
      'data/surfboard/texture/CHU_UI_Result_00_v16.dds';
  static const String resultFrame01 =
      'data/surfboard/texture/CHU_UI_Result_01_v16.dds';
  static const String resultScoreNumbers =
      'data/surfboard/texture/CHU_UI_Result_score_NUM_01_v250.dds';
  static const String resultDetailNumbers =
      'data/surfboard/texture/CHU_UI_Result_score_NUM_00.dds';
  static const String resultRanks =
      'data/surfboard/texture/CHU_UI_Result_Rank_00.dds';
  static const String resultScoreBatch =
      'data/surfboard/texture/CHU_UI_Result_score_batch.dds';
  static const String resultCharaMask =
      'data/surfboard/texture/CHU_Result_chara_mask_00_v10.dds';

  // --- Gameplay Standalone DDS ---
  static const String noteFieldJoint =
      'data/dds/chu_notes_fieldjoint_v10.dds';
  static const String noteHoldJoint = 'data/dds/chu_notes_holdjoint_v10.dds';
  static const String noteSlideJoint = 'data/dds/chu_notes_slidejoint_v10.dds';
  static const String noteSlideJointEffect =
      'data/dds/chu_notes_slidejoint_effect_v10.dds';
  static const String noteSlideLine = 'data/dds/chu_notes_slide_line_v10.dds';
  static const String noteAirHoldSlideJoint =
      'data/dds/chu_notes_airhold_slidejoint_v10.dds';
  static const String noteAirHoldLine = 'data/dds/ntt_ahline.dds';
  static const String noteAirHoldLinePink = 'data/dds/ntt_ahline_pink.dds';
  static const String noteAirHoldLineSky = 'data/dds/ntt_ahline_sky.dds';
  static const String noteAirHoldRoof = 'data/dds/ntt_ahroof.dds';
  static const String noteAirHoldRoofPink = 'data/dds/ntt_ahroof_pink.dds';
  static const String noteAirHoldRoofSky = 'data/dds/ntt_ahroof_sky.dds';
  static const String noteAirLadLine = 'data/dds/ntt_airlad_line.dds';
  static const String noteAirTrain = 'data/dds/ntt_airtrain_04.dds';

  // --- Gameplay SVO Embedded Textures ---
  static const String svoGoalLine = 'data/svo/chu_goalline_v10.svo';
  static const String svoBarLineWhite = 'data/svo/chu_barline_white_v10.svo';
  static const String svoBarLineYellow = 'data/svo/chu_barline_yellow_v10.svo';
  static const String svoBarLineOrange = 'data/svo/chu_barline_orange_v10.svo';
  static const String svoNotesFieldLineOrange04 =
      'data/svo/chu_notesfield_line_orange_04_v10.svo';
  static const String svoNotesFieldLineWhite04 =
      'data/svo/chu_notesfield_line_white_04_v10.svo';
  static const String svoNotesFieldLineSkyBlue04 =
      'data/svo/chu_notesfield_line_skyblue_04_v10.svo';
  static const String svoTapNote04 = 'data/svo/ntt_tap_04.svo';
  static const String svoExTapNote04 = 'data/svo/ntt_extap_04.svo';
  static const String svoHoldNote04 = 'data/svo/ntt_hold_04.svo';
  static const String svoHoldEndNote04 = 'data/svo/ntt_holdend_04.svo';
  static const String svoSlideNote04 = 'data/svo/ntt_slide_04.svo';
  static const String svoSlideEndNote04 = 'data/svo/ntt_slideend_04.svo';
  static const String svoFlickNote04 = 'data/svo/ntt_flick_04.svo';
  static const String svoAirUp04 = 'data/svo/ntt_airup_04.svo';
  static const String svoAirUpTilt04 = 'data/svo/ntt_airuptilt_04.svo';
  static const String svoAirDown04 = 'data/svo/ntt_airdw_04.svo';
  static const String svoAirDownTilt04 = 'data/svo/ntt_airdwtilt_04.svo';
  static const String svoAirHoldTap04 = 'data/svo/ntt_ahtap_04.svo';
  static const String svoAirHoldTapEnd04 = 'data/svo/ntt_ahtapend_04.svo';
  static const String svoAirHoldRoof04 = 'data/svo/ntt_ahroof_04.svo';
  static const String svoAirHoldAction04 = 'data/svo/ntt_ahact_04.svo';
  static const String svoAirHoldShadow04 = 'data/svo/ntt_ahsdw_04.svo';
  static const String svoAirHoldLine = 'data/svo/ntt_ahline.svo';
  static const String svoDamageNote04 = 'data/svo/ntt_dmg_04.svo';

  static String svoBarLineForColor(String colorName) =>
      'data/svo/chu_barline_${colorName.toLowerCase()}_v10.svo';

  static String svoNotesFieldLineForColor(
    String colorName, {
    int division = 4,
  }) {
    final div = division.toString().padLeft(2, '0');
    return 'data/svo/chu_notesfield_line_${colorName.toLowerCase()}_${div}_v10.svo';
  }

  // --- Gameplay Acroarts AFB Embedded Effects & Bitmap Fonts ---
  static const String afbComboCount = 'data/acroarts/chu_count_combo.afb';
  static const String afbComboCountSmall =
      'data/acroarts/chu_count_combo_s.afb';
  static const String afbScoreCount = 'data/acroarts/chu_count_score.afb';
  static const String afbScoreCountSmall =
      'data/acroarts/chu_count_score_s.afb';
  static const String afbBorderCount = 'data/acroarts/chu_count_border.afb';
  static const String afbTapKeyBeam =
      'data/acroarts/CHU_EF_Tap_KeyBeam_v10.afb';
  static const String afbAirBounceKeyBeam =
      'data/acroarts/CHU_EF_AirBounce_KeyBeam_v10.afb';
  static const String afbTapText = 'data/acroarts/CHU_EF_Tap_text_v10.afb';
  static const String afbTapTextAirAction =
      'data/acroarts/CHU_EF_Tap_textAirAction_v10.afb';
  static const String afbTapReaction =
      'data/acroarts/CHU_EF_Tap_reaction_v20.afb';
  static const String afbTapReactionV10 =
      'data/acroarts/CHU_EF_Tap_reaction_v10.afb';
  static const String afbTapBomb = 'data/acroarts/CHU_EF_Tap_bomb_v10.afb';
  static const String afbFlickReaction =
      'data/acroarts/CHU_EF_Flick_reaction_v20.afb';
  static const String afbFlickReactionV10 =
      'data/acroarts/CHU_EF_Flick_reaction_v10.afb';
  static const String afbFlickBomb = 'data/acroarts/CHU_EF_Flick_bomb_v10.afb';
  static const String afbSlideKeep = 'data/acroarts/CHU_EF_Slide_Keep_v10.afb';
  static const String afbAirHoldKeep =
      'data/acroarts/CHU_EF_Airhold_Keep_v10.afb';
  static const String afbAirHoldFloat =
      'data/acroarts/CHU_EF_Airhold_Float_v10.afb';
  static const String afbAirHoldSection01 =
      'data/acroarts/chu_ef_airhold_section_01.afb';
  static const String afbAirBomb01 = 'data/acroarts/chu_ef_air_bomb_01.afb';
  static const String afbAirDownBomb01 =
      'data/acroarts/chu_ef_airdown_bomb_01.afb';
  static const String afbDamageLightning =
      'data/acroarts/chu_ef_dmg_notes_lightning_v110.afb';
  static const String afbExNoteAura = 'data/acroarts/chu_ef_exnt_nml.afb';

  // --- Default A000 Stage, Frame & Character ---
  /// Official CHUNITHM VERSE stage (`stage000011`, `CHU_UI_Stage_00011.dds` + `nf_00011.afb`).
  /// Note: `stage099999` (`CHU_UI_Stage_99999.dds`) is Sega's grey `[/]` "設定なし"
  /// placeholder icon — use [stageNonePlaceholder] only when explicitly inspecting it!
  static const String defaultStageXverse =
      'data/A000/stage/stage000011/CHU_UI_Stage_00011.dds';
  static const String stageNonePlaceholder =
      'data/A000/stage/stage099999/CHU_UI_Stage_99999.dds';
  static const String defaultStageXverseNotesField =
      'data/A000/stage/stage000011/nf_00011.afb';
  static const String defaultStageXverseRings =
      'data/A000/stage/stage000011/st_00011.afb';
  static const String defaultStageBackdrop =
      'data/A000/stage/stage027901/CHU_UI_Stage_27901.dds';
  static const String fallbackStageBackdrop =
      'data/A000/stage/stage024201/CHU_UI_Stage_24201.dds';
  static const String fallbackFieldWall =
      'data/A000/ddsFieldWall/ddsFieldWall0003/CHU_UI_Fieldwall_0003.dds';
  static const String defaultFrameVrs =
      'data/A000/frame/frame00000004/CHU_UI_Frame_00000004.dds';
  static const String defaultFrameMat =
      'data/A000/frame/frame00000005/CHU_UI_Frame_00000005.dds';
  static const String defaultCharacterPortrait =
      'data/A000/ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds';
  static const String defaultNamePlate =
      'data/A000/namePlate/namePlate00000001/CHU_UI_NamePlate_00000001.dds';

  // --- Surfride SRD Files ---
  static const String srdTime = 'data/surfboard/common/time/CHU_UI_Time_00_v10.srd';
  static const String srdAdvertise =
      'data/surfboard/advertise/CHU_UI_Advertise_00_v10.srd';
  static const String srdResult01 =
      'data/surfboard/play/result/CHU_UI_Result_01_v10.srd';
  static const String srdPlayerData =
      'data/surfboard/common/playerData/CHU_UI_PlayerData_00_v10.srd';

  // --- Pixel-Exact SRD Crop Rects: CHU_UI_Result_score_NUM_01_v250.dds (1024x640) ---
  /// 5 rows of 0..9 + comma; each digit is 78x106 with x-stride 82 and y-stride 110.
  static Map<String, ArcadeSpriteRect> resultScoreGlyphs({int colorRow = 0}) {
    final row = colorRow.clamp(0, 4);
    final top = 2.0 + row * 110.0;
    final bottom = top + 106.0;
    final map = <String, ArcadeSpriteRect>{};
    for (int d = 0; d <= 9; d++) {
      final left = 2.0 + d * 82.0;
      map['$d'] = ArcadeSpriteRect.fromLTRB(
        left,
        top,
        left + 78.0,
        bottom,
        textureWidth: 1024,
        textureHeight: 640,
        name: 'result_digit_${row}_$d',
      );
    }
    map[','] = ArcadeSpriteRect.fromLTRB(
      832.0,
      top + 36.0,
      874.0,
      bottom,
      textureWidth: 1024,
      textureHeight: 640,
      name: 'result_comma_$row',
    );
    map['.'] = ArcadeSpriteRect.fromLTRB(
      836.0,
      bottom - 30.0,
      868.0,
      bottom,
      textureWidth: 1024,
      textureHeight: 640,
      name: 'result_dot_$row',
    );
    return map;
  }

  // --- Pixel-Exact SRD Crop Rects: CHU_UI_Time_00_v10.dds (512x512) ---
  static final Map<String, ArcadeSpriteRect> timerGlyphs =
      <String, ArcadeSpriteRect>{
    '0': ArcadeSpriteRect.fromLTRB(3, 3, 75, 97, textureWidth: 512, textureHeight: 512, name: 'time_0'),
    '1': ArcadeSpriteRect.fromLTRB(78, 3, 150, 97, textureWidth: 512, textureHeight: 512, name: 'time_1'),
    '2': ArcadeSpriteRect.fromLTRB(153, 3, 225, 97, textureWidth: 512, textureHeight: 512, name: 'time_2'),
    '3': ArcadeSpriteRect.fromLTRB(227, 3, 299, 97, textureWidth: 512, textureHeight: 512, name: 'time_3'),
    '4': ArcadeSpriteRect.fromLTRB(302, 3, 374, 97, textureWidth: 512, textureHeight: 512, name: 'time_4'),
    '5': ArcadeSpriteRect.fromLTRB(3, 100, 75, 194, textureWidth: 512, textureHeight: 512, name: 'time_5'),
    '6': ArcadeSpriteRect.fromLTRB(78, 100, 150, 194, textureWidth: 512, textureHeight: 512, name: 'time_6'),
    '7': ArcadeSpriteRect.fromLTRB(153, 100, 225, 194, textureWidth: 512, textureHeight: 512, name: 'time_7'),
    '8': ArcadeSpriteRect.fromLTRB(227, 100, 299, 194, textureWidth: 512, textureHeight: 512, name: 'time_8'),
    '9': ArcadeSpriteRect.fromLTRB(302, 100, 374, 194, textureWidth: 512, textureHeight: 512, name: 'time_9'),
  };

  static final ArcadeSpriteRect timerInfinityRect = ArcadeSpriteRect.fromLTRB(
    2,
    196,
    154,
    280,
    textureWidth: 512,
    textureHeight: 512,
    name: 'time_infinity',
  );

  static final ArcadeSpriteRect timerLabelRect = ArcadeSpriteRect.fromLTRB(
    155,
    195,
    331,
    229,
    textureWidth: 512,
    textureHeight: 512,
    name: 'time_label',
  );

  // --- Pixel-Exact SRD Crop Rects: CHU_UI_Common_rating_00_v13.dds (340x1024) ---
  static final List<ArcadeSpriteRect> ratingTierPlates = <ArcadeSpriteRect>[
    ArcadeSpriteRect.fromLTRB(11, 4, 339, 94, textureWidth: 340, textureHeight: 1024, name: 'rating_tier_0'),
    ArcadeSpriteRect.fromLTRB(11, 98, 339, 188, textureWidth: 340, textureHeight: 1024, name: 'rating_tier_1'),
    ArcadeSpriteRect.fromLTRB(11, 192, 339, 282, textureWidth: 340, textureHeight: 1024, name: 'rating_tier_2'),
    ArcadeSpriteRect.fromLTRB(11, 286, 339, 376, textureWidth: 340, textureHeight: 1024, name: 'rating_tier_3'),
    ArcadeSpriteRect.fromLTRB(11, 380, 339, 470, textureWidth: 340, textureHeight: 1024, name: 'rating_tier_4'),
    ArcadeSpriteRect.fromLTRB(11, 475, 339, 565, textureWidth: 340, textureHeight: 1024, name: 'rating_tier_5'),
  ];

  /// 7-tier bitmap Rating digits in `CHU_UI_Common_01_v11.dds` (1024x600):
  /// rows `0`=Platinum (`y=0`), `1`=Gold (`28`), `2`=Silver (`56`), `3`=Bronze (`84`),
  /// `4`=Color (`112`), `5`=Rainbow (`140`), `6`=Kiwami 17.00+ (`168`).
  static Map<String, ArcadeSpriteRect> headerRatingGlyphs({int tierRow = 5}) {
    final row = tierRow.clamp(0, 6);
    final top = row * 28.0;
    final map = <String, ArcadeSpriteRect>{};
    for (int d = 0; d <= 9; d++) {
      map['$d'] = ArcadeSpriteRect(
        x: 551.0 + d * 24.0,
        y: top,
        width: 18.0,
        height: 26.0,
        textureWidth: 1024,
        textureHeight: 600,
        name: 'rating_digit_${row}_$d',
      );
    }
    map['.'] = ArcadeSpriteRect(
      x: 792.0,
      y: top + 5.0,
      width: 10.0,
      height: 20.0,
      textureWidth: 1024,
      textureHeight: 600,
      name: 'rating_dot_$row',
    );
    return map;
  }

  /// `CHU_UI_title_rank_00_v10.dds` (768x1024) rarity ribbon (`608x72`, step `75`).
  static ArcadeSpriteRect trophyRankRibbonRect(int row) {
    final r = row.clamp(0, 12);
    return ArcadeSpriteRect(
      x: 0,
      y: r * 75.0,
      width: 608,
      height: 72,
      textureWidth: 768,
      textureHeight: 1024,
      name: 'trophy_rank_$r',
    );
  }

  // --- Screen 1 & 6 Verified UI Crop Rects (specs/authentic_ui_blueprint.md) ---
  static const ArcadeSpriteRect advertiseChunithmWord = ArcadeSpriteRect(x: 770, y: 0, width: 489, height: 88, textureWidth: 2048, textureHeight: 1024, name: 'advertise_chunithm');
  static const ArcadeSpriteRect advertiseXverseMain = ArcadeSpriteRect(x: 0, y: 303, width: 768, height: 300, textureWidth: 2048, textureHeight: 1024, name: 'advertise_xverse_main');
  static const ArcadeSpriteRect advertiseXverseAlt = ArcadeSpriteRect(x: 0, y: 0, width: 768, height: 301, textureWidth: 2048, textureHeight: 1024, name: 'advertise_xverse_alt');
  static const ArcadeSpriteRect advertiseWingTop = ArcadeSpriteRect(x: 1232, y: 180, width: 296, height: 166, textureWidth: 2048, textureHeight: 1024, name: 'advertise_wing_top');
  static const ArcadeSpriteRect advertiseWingBottom = ArcadeSpriteRect(x: 1232, y: 843, width: 257, height: 137, textureWidth: 2048, textureHeight: 1024, name: 'advertise_wing_bottom');
  static const ArcadeSpriteRect advertiseCopyright = ArcadeSpriteRect(x: 0, y: 605, width: 658, height: 80, textureWidth: 2048, textureHeight: 1024, name: 'advertise_copyright');
  static const ArcadeSpriteRect entryAimeCardCrop = ArcadeSpriteRect(x: 0, y: 1, width: 511, height: 414, textureWidth: 512, textureHeight: 512, name: 'entry_aime_card');
  static const ArcadeSpriteRect entryReaderCrop = ArcadeSpriteRect(x: 5, y: 4, width: 668, height: 380, textureWidth: 1024, textureHeight: 1024, name: 'entry_reader');

  static const ArcadeSpriteRect resultJudgeWindow = ArcadeSpriteRect(x: 623, y: 776, width: 314, height: 233, textureWidth: 2048, textureHeight: 1024, name: 'result_judge_window');
  static const ArcadeSpriteRect resultFastLateGraph = ArcadeSpriteRect(x: 623, y: 0, width: 442, height: 318, textureWidth: 2048, textureHeight: 1024, name: 'result_fast_late_graph');
  static const ArcadeSpriteRect resultBadgeFullCombo = ArcadeSpriteRect(x: 1349, y: 124, width: 276, height: 48, textureWidth: 2048, textureHeight: 1024, name: 'result_fc');
  static const ArcadeSpriteRect resultBadgeAllJustice = ArcadeSpriteRect(x: 1629, y: 124, width: 276, height: 48, textureWidth: 2048, textureHeight: 1024, name: 'result_aj');
  static const ArcadeSpriteRect resultBadgeAjc = ArcadeSpriteRect(x: 1069, y: 176, width: 276, height: 48, textureWidth: 2048, textureHeight: 1024, name: 'result_ajc');

  /// Verified single-letter rank crops inside `CHU_UI_Result_Rank_00.dds` (1024x1024).
  /// Note: CHUNITHM composes `SS` / `SSS` / `SSS+` by drawing 2–3x [rankSRect] + [rankPlusRect]!
  static const ArcadeSpriteRect rankSRect = ArcadeSpriteRect(x: 276, y: 502, width: 146, height: 176, textureWidth: 1024, textureHeight: 1024, name: 'rank_s');
  static const ArcadeSpriteRect rankPlusRect = ArcadeSpriteRect(x: 808, y: 228, width: 85, height: 86, textureWidth: 1024, textureHeight: 1024, name: 'rank_plus');
  static const ArcadeSpriteRect rankSssRect = rankSRect;
  static const ArcadeSpriteRect rankARect = ArcadeSpriteRect(x: 276, y: 679, width: 168, height: 174, textureWidth: 1024, textureHeight: 1024, name: 'rank_a');
  static const ArcadeSpriteRect rankBRect = ArcadeSpriteRect(x: 617, y: 317, width: 168, height: 170, textureWidth: 1024, textureHeight: 1024, name: 'rank_b');
  static const ArcadeSpriteRect rankCRect = ArcadeSpriteRect(x: 461, y: 317, width: 155, height: 172, textureWidth: 1024, textureHeight: 1024, name: 'rank_c');
  static const ArcadeSpriteRect rankDRect = ArcadeSpriteRect(x: 630, y: 490, width: 149, height: 165, textureWidth: 1024, textureHeight: 1024, name: 'rank_d');
  static const ArcadeSpriteRect rankNewRecordRect = ArcadeSpriteRect(x: 461, y: 0, width: 445, height: 38, textureWidth: 1024, textureHeight: 1024, name: 'rank_new_record');

  // --- Pixel-Exact SRD Crop Rects: CHU_UI_Transition_v250.dds (512x120) ---
  static final ArcadeSpriteRect transitionLogoStrip =
      ArcadeSpriteRect.fromLTRB(
    0,
    58,
    399,
    102,
    textureWidth: 512,
    textureHeight: 120,
    name: 'transition_logo_strip',
  );

  static final ArcadeSpriteRect transitionSubStrip =
      ArcadeSpriteRect.fromLTRB(
    0,
    0,
    268,
    44,
    textureWidth: 512,
    textureHeight: 120,
    name: 'transition_sub_strip',
  );

  // --- Gameplay AFB Embedded Bitmap Digit Strips (specs/authentic_stage_fx.md §3.1-3.2) ---

  /// `chu_count_combo.afb` embedded[0] (`chu_count_number_combo_v110.dds`, 2048x128):
  /// Binary-verified tight ink rects (default) or uniform 1x10 `204.8x128` grid.
  static Map<String, ArcadeSpriteRect> comboCountGlyphs({
    bool tightInk = true,
  }) {
    if (!tightInk) {
      return <String, ArcadeSpriteRect>{
        for (int d = 0; d <= 9; d++)
          '$d': ArcadeSpriteRect(
            x: d * 204.8,
            y: 0.0,
            width: 204.8,
            height: 128.0,
            textureWidth: 2048,
            textureHeight: 128,
            name: 'combo_digit_uniform_$d',
          ),
      };
    }
    return const <String, ArcadeSpriteRect>{
      '0': ArcadeSpriteRect(x: 29, y: 7, width: 144, height: 116, textureWidth: 2048, textureHeight: 128, name: 'combo_digit_0'),
      '1': ArcadeSpriteRect(x: 264, y: 7, width: 68, height: 116, textureWidth: 2048, textureHeight: 128, name: 'combo_digit_1'),
      '2': ArcadeSpriteRect(x: 440, y: 7, width: 144, height: 116, textureWidth: 2048, textureHeight: 128, name: 'combo_digit_2'),
      '3': ArcadeSpriteRect(x: 644, y: 7, width: 144, height: 116, textureWidth: 2048, textureHeight: 128, name: 'combo_digit_3'),
      '4': ArcadeSpriteRect(x: 846, y: 7, width: 151, height: 116, textureWidth: 2048, textureHeight: 128, name: 'combo_digit_4'),
      '5': ArcadeSpriteRect(x: 1054, y: 7, width: 144, height: 116, textureWidth: 2048, textureHeight: 128, name: 'combo_digit_5'),
      '6': ArcadeSpriteRect(x: 1255, y: 7, width: 147, height: 116, textureWidth: 2048, textureHeight: 128, name: 'combo_digit_6'),
      '7': ArcadeSpriteRect(x: 1463, y: 7, width: 145, height: 116, textureWidth: 2048, textureHeight: 128, name: 'combo_digit_7'),
      '8': ArcadeSpriteRect(x: 1666, y: 7, width: 149, height: 116, textureWidth: 2048, textureHeight: 128, name: 'combo_digit_8'),
      '9': ArcadeSpriteRect(x: 1871, y: 7, width: 147, height: 116, textureWidth: 2048, textureHeight: 128, name: 'combo_digit_9'),
    };
  }

  /// `chu_count_combo.afb` embedded[1] (`chu_count_text_combo_v110.dds`, 512x64): `"COMBO"` label.
  static const ArcadeSpriteRect comboLabelRect = ArcadeSpriteRect(
    x: 4,
    y: 2,
    width: 504,
    height: 60,
    textureWidth: 512,
    textureHeight: 64,
    name: 'combo_label',
  );

  /// `chu_count_score.afb` embedded[0] (`chu_count_text_score_v110.dds`, 512x64): `"SCORE"` label.
  static const ArcadeSpriteRect scoreLabelRect = ArcadeSpriteRect(
    x: 5,
    y: 1,
    width: 502,
    height: 61,
    textureWidth: 512,
    textureHeight: 64,
    name: 'score_label',
  );

  /// `chu_count_score.afb` embedded[1] (`chu_count_number_white_v110.dds`, 1024x64):
  /// Binary-verified tight ink rects (default) or uniform 1x10 `102.4x64` grid.
  static Map<String, ArcadeSpriteRect> scoreCountGlyphs({
    bool tightInk = true,
  }) {
    if (!tightInk) {
      return <String, ArcadeSpriteRect>{
        for (int d = 0; d <= 9; d++)
          '$d': ArcadeSpriteRect(
            x: d * 102.4,
            y: 0.0,
            width: 102.4,
            height: 64.0,
            textureWidth: 1024,
            textureHeight: 64,
            name: 'score_digit_uniform_$d',
          ),
      };
    }
    return const <String, ArcadeSpriteRect>{
      '0': ArcadeSpriteRect(x: 15, y: 3, width: 72, height: 59, textureWidth: 1024, textureHeight: 64, name: 'score_digit_0'),
      '1': ArcadeSpriteRect(x: 132, y: 3, width: 34, height: 59, textureWidth: 1024, textureHeight: 64, name: 'score_digit_1'),
      '2': ArcadeSpriteRect(x: 220, y: 3, width: 72, height: 59, textureWidth: 1024, textureHeight: 64, name: 'score_digit_2'),
      '3': ArcadeSpriteRect(x: 322, y: 3, width: 72, height: 59, textureWidth: 1024, textureHeight: 64, name: 'score_digit_3'),
      '4': ArcadeSpriteRect(x: 423, y: 3, width: 76, height: 59, textureWidth: 1024, textureHeight: 64, name: 'score_digit_4'),
      '5': ArcadeSpriteRect(x: 527, y: 3, width: 72, height: 59, textureWidth: 1024, textureHeight: 64, name: 'score_digit_5'),
      '6': ArcadeSpriteRect(x: 628, y: 3, width: 73, height: 59, textureWidth: 1024, textureHeight: 64, name: 'score_digit_6'),
      '7': ArcadeSpriteRect(x: 731, y: 3, width: 73, height: 59, textureWidth: 1024, textureHeight: 64, name: 'score_digit_7'),
      '8': ArcadeSpriteRect(x: 833, y: 3, width: 75, height: 59, textureWidth: 1024, textureHeight: 64, name: 'score_digit_8'),
      '9': ArcadeSpriteRect(x: 936, y: 3, width: 73, height: 59, textureWidth: 1024, textureHeight: 64, name: 'score_digit_9'),
    };
  }

  /// `chu_count_score.afb` embedded[2] (`chu_count_number_comma_v110.dds`, 64x64): comma `,`.
  static const ArcadeSpriteRect scoreCommaRect = ArcadeSpriteRect(
    x: 13,
    y: 3,
    width: 38,
    height: 58,
    textureWidth: 64,
    textureHeight: 64,
    name: 'score_comma',
  );

  // --- Judge Callouts & FAST/LATE Atlas (`CHU_EF_Tap_text_v10.afb`, §3.3) ---
  /// All 12 binary-verified rects inside `chu_ef_textset.dds` (embedded[0], 512x512).
  static const ArcadeSpriteRect judgeMiss = ArcadeSpriteRect(x: 51, y: 4, width: 142, height: 49, textureWidth: 512, textureHeight: 512, name: 'judgeMiss');
  static const ArcadeSpriteRect judgeJustice = ArcadeSpriteRect(x: 256, y: 4, width: 245, height: 49, textureWidth: 512, textureHeight: 512, name: 'judgeJustice');
  static const ArcadeSpriteRect judgeAttack = ArcadeSpriteRect(x: 10, y: 61, width: 223, height: 49, textureWidth: 512, textureHeight: 512, name: 'judgeAttack');
  static const ArcadeSpriteRect judgeJCritGold = ArcadeSpriteRect(x: 256, y: 61, width: 245, height: 73, textureWidth: 512, textureHeight: 512, name: 'judgeJCritGold');
  static const ArcadeSpriteRect judgeAttackLate = ArcadeSpriteRect(x: 10, y: 140, width: 223, height: 78, textureWidth: 512, textureHeight: 512, name: 'judgeAttackLate');
  static const ArcadeSpriteRect judgeJusticeLate = ArcadeSpriteRect(x: 256, y: 140, width: 245, height: 78, textureWidth: 512, textureHeight: 512, name: 'judgeJusticeLate');
  static const ArcadeSpriteRect judgeAttackFast = ArcadeSpriteRect(x: 10, y: 225, width: 223, height: 78, textureWidth: 512, textureHeight: 512, name: 'judgeAttackFast');
  static const ArcadeSpriteRect judgeJusticeFast = ArcadeSpriteRect(x: 256, y: 225, width: 245, height: 78, textureWidth: 512, textureHeight: 512, name: 'judgeJusticeFast');
  static const ArcadeSpriteRect badgeLateOnly = ArcadeSpriteRect(x: 6, y: 309, width: 110, height: 36, textureWidth: 512, textureHeight: 512, name: 'badgeLateOnly');
  static const ArcadeSpriteRect badgeFastOnly = ArcadeSpriteRect(x: 129, y: 309, width: 109, height: 36, textureWidth: 512, textureHeight: 512, name: 'badgeFastOnly');
  static const ArcadeSpriteRect judgeJCritLate = ArcadeSpriteRect(x: 256, y: 310, width: 245, height: 96, textureWidth: 512, textureHeight: 512, name: 'judgeJCritLate');
  static const ArcadeSpriteRect judgeJCritFast = ArcadeSpriteRect(x: 256, y: 413, width: 245, height: 96, textureWidth: 512, textureHeight: 512, name: 'judgeJCritFast');

  /// `CHU_EF_Tap_text_v10.afb` embedded[1] (`chu_ef_textset_v10_heaven.dds`, 268x88):
  /// Iridescent gold-rainbow `JUSTICE CRITICAL` additive shimmer overlay.
  static const ArcadeSpriteRect judgeJCritHeaven = ArcadeSpriteRect(
    x: 11,
    y: 5,
    width: 249,
    height: 75,
    textureWidth: 268,
    textureHeight: 88,
    name: 'judgeJCritHeaven',
  );

  static const Map<String, ArcadeSpriteRect> tapJudgeRects =
      <String, ArcadeSpriteRect>{
    'judgeMiss': judgeMiss,
    'judgeJustice': judgeJustice,
    'judgeAttack': judgeAttack,
    'judgeJCritGold': judgeJCritGold,
    'judgeAttackLate': judgeAttackLate,
    'judgeJusticeLate': judgeJusticeLate,
    'judgeAttackFast': judgeAttackFast,
    'judgeJusticeFast': judgeJusticeFast,
    'badgeLateOnly': badgeLateOnly,
    'badgeFastOnly': badgeFastOnly,
    'judgeJCritLate': judgeJCritLate,
    'judgeJCritFast': judgeJCritFast,
  };

  /// `CHU_EF_Tap_textAirAction_v10.afb` embedded[1] (`512x384` 2x2 Air arch emblems)
  /// and embedded[2] (`512x384` Fast/Late arch sub-banners).
  static const ArcadeSpriteRect airJudgeJCrit = ArcadeSpriteRect(x: 7, y: 14, width: 242, height: 164, textureWidth: 512, textureHeight: 384, name: 'airJudgeJCrit');
  static const ArcadeSpriteRect airJudgeJustice = ArcadeSpriteRect(x: 263, y: 14, width: 242, height: 164, textureWidth: 512, textureHeight: 384, name: 'airJudgeJustice');
  static const ArcadeSpriteRect airJudgeAttack = ArcadeSpriteRect(x: 7, y: 206, width: 242, height: 164, textureWidth: 512, textureHeight: 384, name: 'airJudgeAttack');
  static const ArcadeSpriteRect airJudgeMiss = ArcadeSpriteRect(x: 263, y: 206, width: 242, height: 164, textureWidth: 512, textureHeight: 384, name: 'airJudgeMiss');
  static const ArcadeSpriteRect airBadgeFast = ArcadeSpriteRect(x: 7, y: 14, width: 242, height: 164, textureWidth: 512, textureHeight: 384, name: 'airBadgeFast');
  static const ArcadeSpriteRect airBadgeLate = ArcadeSpriteRect(x: 263, y: 14, width: 242, height: 164, textureWidth: 512, textureHeight: 384, name: 'airBadgeLate');

  // --- Note & FX Auxiliary Crop Rects (§1.2, §1.3, §2.2) ---
  static const ArcadeSpriteRect slideSpineCrop = ArcadeSpriteRect(
    x: 12,
    y: 0,
    width: 39,
    height: 128,
    textureWidth: 64,
    textureHeight: 128,
    name: 'slide_spine',
  );
  static const ArcadeSpriteRect airHoldLineCrop = ArcadeSpriteRect(
    x: 12,
    y: 0,
    width: 40,
    height: 64,
    textureWidth: 64,
    textureHeight: 64,
    name: 'airhold_line',
  );
  static const ArcadeSpriteRect airHoldShadowCrop = ArcadeSpriteRect(
    x: 3,
    y: 3,
    width: 200,
    height: 58,
    textureWidth: 256,
    textureHeight: 64,
    name: 'airhold_shadow',
  );
  static const ArcadeSpriteRect flickArrowCrop = ArcadeSpriteRect(
    x: 130,
    y: 7,
    width: 80,
    height: 120,
    textureWidth: 256,
    textureHeight: 128,
    name: 'flick_arrow',
  );

  /// Resolves the exact `.svo` file path, embedded body/effect DDS indices
  /// (handling the `ntt_extap_05..06` `[1]` and `ntt_dmg_05..06` `[2]` traps),
  /// and non-POT horizontal active ink crop rect for any note width `1..16`.
  static ArcadeSvoNoteSpec svoNoteSpec(
    ArcadeSvoNoteFamily family,
    int laneWidth, {
    bool fiveBucketShortcut = false,
  }) {
    final rawW = laneWidth.clamp(1, 16);
    final w = fiveBucketShortcut ? _fiveBucketWidth(rawW) : rawW;
    final ww = w.toString().padLeft(2, '0');

    final String prefix = switch (family) {
      ArcadeSvoNoteFamily.tap => 'ntt_tap',
      ArcadeSvoNoteFamily.exTap => 'ntt_extap',
      ArcadeSvoNoteFamily.hold => 'ntt_hold',
      ArcadeSvoNoteFamily.holdEnd => 'ntt_holdend',
      ArcadeSvoNoteFamily.slide => 'ntt_slide',
      ArcadeSvoNoteFamily.slideEnd => 'ntt_slideend',
      ArcadeSvoNoteFamily.flick => 'ntt_flick',
      ArcadeSvoNoteFamily.airHoldTap => 'ntt_ahtap',
      ArcadeSvoNoteFamily.airHoldTapEnd => 'ntt_ahtapend',
      ArcadeSvoNoteFamily.airAction => 'ntt_ahact',
      ArcadeSvoNoteFamily.damage => 'ntt_dmg',
      ArcadeSvoNoteFamily.airUp => 'ntt_airup',
      ArcadeSvoNoteFamily.airUpTilt => 'ntt_airuptilt',
      ArcadeSvoNoteFamily.airDown => 'ntt_airdw',
      ArcadeSvoNoteFamily.airDownTilt => 'ntt_airdwtilt',
    };
    final path = 'data/svo/${prefix}_$ww.svo';

    // Handle exact exporter index order traps documented in authentic_stage_fx.md §1.3!
    int bodyIndex = 0;
    int? effectIndex;
    int? secondaryEffectIndex;
    if (family == ArcadeSvoNoteFamily.exTap) {
      if (w == 5 || w == 6) {
        bodyIndex = 1;
        effectIndex = 0; // chu_notes_chara_effect_v110.dds (8x64 DXT5)
      } else {
        bodyIndex = 0;
        effectIndex = 1;
      }
    } else if (family == ArcadeSvoNoteFamily.damage) {
      if (w == 5 || w == 6) {
        bodyIndex = 2;
        effectIndex = 0; // chu_notes_dnt_biri04_v110.dds
        secondaryEffectIndex = 1; // chu_notes_dnt_birief01_v110.dds
      } else {
        bodyIndex = 0;
        effectIndex = 1;
        secondaryEffectIndex = 2;
      }
    } else if (family == ArcadeSvoNoteFamily.airAction ||
        family == ArcadeSvoNoteFamily.airUp ||
        family == ArcadeSvoNoteFamily.airUpTilt ||
        family == ArcadeSvoNoteFamily.airDown ||
        family == ArcadeSvoNoteFamily.airDownTilt) {
      bodyIndex = 0;
      effectIndex = 1;
    }

    final crop = _svoActiveCropFor(family, w);
    ArcadeSpriteRect? arrowBodyCrop;
    ArcadeSpriteRect? arrowSkirtCrop;
    if (family == ArcadeSvoNoteFamily.airUp ||
        family == ArcadeSvoNoteFamily.airUpTilt ||
        family == ArcadeSvoNoteFamily.airDown ||
        family == ArcadeSvoNoteFamily.airDownTilt) {
      arrowBodyCrop = ArcadeSpriteRect.fromLTRB(
        crop.x,
        3,
        crop.x + crop.width,
        104,
        textureWidth: crop.textureWidth,
        textureHeight: 256,
        name: '${prefix}_${ww}_body',
      );
      arrowSkirtCrop = ArcadeSpriteRect.fromLTRB(
        crop.x,
        105,
        crop.x + crop.width,
        185,
        textureWidth: crop.textureWidth,
        textureHeight: 256,
        name: '${prefix}_${ww}_skirt',
      );
    }

    return ArcadeSvoNoteSpec(
      family: family,
      laneWidth: rawW,
      svoWidthBucket: w,
      svoRelPath: path,
      bodyDdsIndex: bodyIndex,
      effectDdsIndex: effectIndex,
      secondaryEffectDdsIndex: secondaryEffectIndex,
      activeCrop: crop,
      arrowBodyCrop: arrowBodyCrop,
      arrowSkirtCrop: arrowSkirtCrop,
    );
  }

  static int _fiveBucketWidth(int w) {
    if (w <= 1) return 1;
    if (w == 2) return 2;
    if (w <= 4) return 4;
    if (w <= 8) return 8;
    return 16;
  }

  static ArcadeSpriteRect _svoActiveCropFor(ArcadeSvoNoteFamily family, int w) {
    if (family == ArcadeSvoNoteFamily.airAction) {
      final texW = w == 1
          ? 64
          : w == 2
              ? 128
              : w <= 4
                  ? 256
                  : w <= 8
                      ? 512
                      : 1024;
      return ArcadeSpriteRect(
        x: 0,
        y: 0,
        width: texW.toDouble(),
        height: 64,
        textureWidth: texW,
        textureHeight: 64,
        name: 'ahact_$w',
      );
    }

    if (family == ArcadeSvoNoteFamily.airUp ||
        family == ArcadeSvoNoteFamily.airUpTilt ||
        family == ArcadeSvoNoteFamily.airDown ||
        family == ArcadeSvoNoteFamily.airDownTilt) {
      return switch (w) {
        1 => ArcadeSpriteRect.fromLTRB(10, 3, 54, 186, textureWidth: 64, textureHeight: 256),
        2 => ArcadeSpriteRect.fromLTRB(29, 3, 99, 186, textureWidth: 128, textureHeight: 256),
        3 => ArcadeSpriteRect.fromLTRB(61, 3, 195, 186, textureWidth: 256, textureHeight: 256),
        4 => ArcadeSpriteRect.fromLTRB(30, 3, 226, 186, textureWidth: 256, textureHeight: 256),
        5 || 6 => ArcadeSpriteRect.fromLTRB(101, 3, 411, 186, textureWidth: 512, textureHeight: 256),
        7 || 8 => ArcadeSpriteRect.fromLTRB(36, 3, 476, 186, textureWidth: 512, textureHeight: 256),
        _ => ArcadeSpriteRect.fromLTRB(1, 3, 1023, 186, textureWidth: 1024, textureHeight: 256),
      };
    }

    if (family == ArcadeSvoNoteFamily.damage) {
      if (w == 5 || w == 6) {
        return ArcadeSpriteRect.fromLTRB(64, 0, 448, 121, textureWidth: 512, textureHeight: 128);
      }
      final texW = w == 1
          ? 64
          : w == 2
              ? 128
              : w <= 4
                  ? 256
                  : w <= 8
                      ? 512
                      : 1024;
      return ArcadeSpriteRect(
        x: 0,
        y: 0,
        width: texW.toDouble(),
        height: 121,
        textureWidth: texW,
        textureHeight: 128,
      );
    }

    if (family == ArcadeSvoNoteFamily.slideEnd) {
      return switch (w) {
        1 => ArcadeSpriteRect.fromLTRB(1, 2, 63, 121, textureWidth: 64, textureHeight: 128),
        2 => ArcadeSpriteRect.fromLTRB(2, 2, 126, 121, textureWidth: 128, textureHeight: 128),
        3 => ArcadeSpriteRect.fromLTRB(34, 2, 222, 121, textureWidth: 256, textureHeight: 128),
        4 => ArcadeSpriteRect.fromLTRB(2, 2, 254, 121, textureWidth: 256, textureHeight: 128),
        5 => ArcadeSpriteRect.fromLTRB(34, 3, 350, 122, textureWidth: 384, textureHeight: 128),
        6 => ArcadeSpriteRect.fromLTRB(66, 2, 446, 121, textureWidth: 512, textureHeight: 128),
        7 || 8 => ArcadeSpriteRect.fromLTRB(2, 2, 510, 121, textureWidth: 512, textureHeight: 128),
        9 || 10 => ArcadeSpriteRect.fromLTRB(194, 2, 830, 121, textureWidth: 1024, textureHeight: 128),
        11 || 12 => ArcadeSpriteRect.fromLTRB(130, 3, 894, 122, textureWidth: 1024, textureHeight: 128),
        13 || 14 => ArcadeSpriteRect.fromLTRB(66, 3, 958, 122, textureWidth: 1024, textureHeight: 128),
        _ => ArcadeSpriteRect.fromLTRB(2, 2, 1022, 121, textureWidth: 1024, textureHeight: 128),
      };
    }

    // Standard ground capsule (Tap / ExTap / Hold / HoldEnd / Slide / Flick / AhTap / AhTapEnd)
    return switch (w) {
      1 => ArcadeSpriteRect.fromLTRB(1, 2, 63, 121, textureWidth: 64, textureHeight: 128),
      2 => ArcadeSpriteRect.fromLTRB(2, 2, 126, 121, textureWidth: 128, textureHeight: 128),
      3 => ArcadeSpriteRect.fromLTRB(34, 2, 222, 121, textureWidth: 256, textureHeight: 128),
      4 => ArcadeSpriteRect.fromLTRB(2, 2, 254, 121, textureWidth: 256, textureHeight: 128),
      5 || 6 => ArcadeSpriteRect.fromLTRB(66, 2, 446, 121, textureWidth: 512, textureHeight: 128),
      7 || 8 => ArcadeSpriteRect.fromLTRB(2, 2, 510, 121, textureWidth: 512, textureHeight: 128),
      _ => ArcadeSpriteRect.fromLTRB(2, 2, 1022, 121, textureWidth: 1024, textureHeight: 128),
    };
  }

  /// Core UI & gameplay textures warmed by [ArcadeTextureAtlas.preloadCoreArcadeAssets]
  /// (includes all 33 Screen 1–6 DDS files from `specs/authentic_ui_blueprint.md`).
  static const List<String> coreUiTexturePaths = <String>[
    commonBgMate,
    commonBgMateCloud,
    commonBgXverse,
    commonBgSun,
    commonBgMateBelt,
    commonBgMateLoopText,
    advertiseAtlas,
    advertiseChuniLogoBg,
    advertiseSegaLogo,
    advertiseAllnetLogo,
    entryAimeGuide,
    entryReader,
    entryUiAtlas,
    shutterFull,
    transitionBanner,
    ratingBadges,
    commonUiFrame,
    timerSheet,
    timerTitleHeaders,
    trophyRankRibbons,
    avatarBody,
    avatarFace,
    selectTagBase,
    selectGenreTabs,
    selectGenreBadges,
    selectCommonBox,
    selectMusicBox,
    playingHud,
    resultFrame00,
    resultFrame01,
    resultScoreNumbers,
    resultDetailNumbers,
    resultRanks,
    resultScoreBatch,
    resultCharaMask,
    defaultStageXverse,
    defaultStageBackdrop,
    defaultFrameVrs,
    fallbackFieldWall,
  ];

  static const List<String> coreGameplayDdsPaths = <String>[
    noteFieldJoint,
    noteHoldJoint,
    noteSlideJoint,
    noteSlideJointEffect,
    noteSlideLine,
    noteAirHoldSlideJoint,
    noteAirHoldLine,
    noteAirHoldLinePink,
    noteAirHoldLineSky,
    noteAirHoldRoof,
    noteAirHoldRoofPink,
    noteAirHoldRoofSky,
    noteAirLadLine,
    noteAirTrain,
  ];

  static const List<String> coreGameplaySvoPaths = <String>[
    svoGoalLine,
    svoBarLineWhite,
    svoBarLineOrange,
    svoNotesFieldLineOrange04,
    svoTapNote04,
    svoExTapNote04,
    svoHoldNote04,
    svoHoldEndNote04,
    svoSlideNote04,
    svoSlideEndNote04,
    svoFlickNote04,
    svoAirUp04,
    svoAirDown04,
    svoAirHoldTap04,
    svoAirHoldRoof04,
    svoAirHoldAction04,
    svoAirHoldShadow04,
    svoDamageNote04,
  ];

  static const List<String> coreGameplayAfbPaths = <String>[
    afbComboCount,
    afbScoreCount,
    afbTapKeyBeam,
    afbTapText,
    afbTapTextAirAction,
    afbTapBomb,
    afbTapReactionV10,
    afbFlickReactionV10,
    afbFlickBomb,
    afbSlideKeep,
    afbAirHoldKeep,
    afbAirBomb01,
    defaultStageXverseNotesField,
  ];
}

/// Note texture family backed by `data/svo/ntt_<type>_<WW>.svo`.
enum ArcadeSvoNoteFamily {
  tap,
  exTap,
  hold,
  holdEnd,
  slide,
  slideEnd,
  flick,
  airHoldTap,
  airHoldTapEnd,
  airAction,
  damage,
  airUp,
  airUpTilt,
  airDown,
  airDownTilt,
}

/// Binary-verified `.svo` note extraction descriptor (handles width buckets,
/// non-POT horizontal ink crops, and exporter DDS index swaps on `w05,06`).
class ArcadeSvoNoteSpec {
  const ArcadeSvoNoteSpec({
    required this.family,
    required this.laneWidth,
    required this.svoWidthBucket,
    required this.svoRelPath,
    required this.bodyDdsIndex,
    required this.activeCrop,
    this.effectDdsIndex,
    this.secondaryEffectDdsIndex,
    this.arrowBodyCrop,
    this.arrowSkirtCrop,
  });

  final ArcadeSvoNoteFamily family;
  final int laneWidth;
  final int svoWidthBucket;
  final String svoRelPath;
  final int bodyDdsIndex;
  final int? effectDdsIndex;
  final int? secondaryEffectDdsIndex;
  final ArcadeSpriteRect activeCrop;
  final ArcadeSpriteRect? arrowBodyCrop;
  final ArcadeSpriteRect? arrowSkirtCrop;
}

/// Optional byte-level VFS reader callback (e.g., backed by `.chupack` or a
/// custom `ChuniEngineBridge` extension on mobile platforms).
typedef VfsByteReader = Future<Uint8List?> Function(String relPath);

/// Unified GPU texture atlas & asynchronous cache for authentic CHUNITHM arcade
/// assets (`.dds`, `.png`, `.svo`, `.afb`, `.srd`, and `extracted_ui_kit`).
///
/// Designed for both UI widgets (`Future<ui.Image?> loadTexture(...)`) and
/// 120fps `CustomPainter` gameplay loops (`ui.Image? getCached(...)`).
class ArcadeTextureAtlas extends ChangeNotifier {
  ArcadeTextureAtlas({
    String? mateRoot,
    String? extractedUiKitDir,
    ChuniEngineBridge? bridge,
    VfsByteReader? vfsByteReader,
    this.maxCachedTextures = 512,
    bool autoDetectDefaultDirs = true,
  })  : _mateRoot = mateRoot ??
            (autoDetectDefaultDirs ? _detectDefaultMateRoot() : null),
        _extractedUiKitDir = extractedUiKitDir ??
            (autoDetectDefaultDirs ? _detectDefaultExtractedUiKitDir() : null) {
    _bridge = bridge;
    _vfsByteReader = vfsByteReader;
  }

  static ArcadeTextureAtlas? _instance;

  /// Shared global singleton instance (auto-detects `E:/Game/mate` and
  /// `E:/ChuniPort/dist/extracted_ui_kit` when available).
  static ArcadeTextureAtlas get instance => _instance ??= ArcadeTextureAtlas();

  /// Replaces the global singleton (useful for dependency injection / tests).
  @visibleForTesting
  static set instance(ArcadeTextureAtlas value) => _instance = value;

  static const String defaultMateRoot = 'E:/Game/mate';
  static const String defaultExtractedUiKitDir =
      'E:/ChuniPort/dist/extracted_ui_kit';

  final int maxCachedTextures;

  String? _mateRoot;
  String? _extractedUiKitDir;
  ChuniEngineBridge? _bridge;
  VfsByteReader? _vfsByteReader;

  UiAtlasManifest? _manifest;
  bool _manifestLoaded = false;

  final Map<String, ui.Image?> _cache = <String, ui.Image?>{};
  final Map<String, Future<ui.Image?>> _inFlight = <String, Future<ui.Image?>>{};
  final Map<String, List<EmbeddedDdsEntry>> _embeddedCache =
      <String, List<EmbeddedDdsEntry>>{};
  final Map<String, Future<List<EmbeddedDdsEntry>>> _embeddedInFlight =
      <String, Future<List<EmbeddedDdsEntry>>>{};
  final Map<String, Map<String, SrdTextureCrops>> _srdCache =
      <String, Map<String, SrdTextureCrops>>{};
  final Set<String> _yellowDummyKeys = <String>{};

  bool _isPreloading = false;
  bool _hasPreloadedCore = false;
  bool _disposed = false;

  String? get mateRoot => _mateRoot;
  String? get extractedUiKitDir => _extractedUiKitDir;
  ChuniEngineBridge? get bridge => _bridge;
  bool get isPreloading => _isPreloading;
  bool get hasPreloadedCore => _hasPreloadedCore;
  int get cachedTextureCount => <ui.Image>{for (final v in _cache.values) ?v}.length;
  int get cachedEmbeddedBundleCount => _embeddedCache.length;

  /// Updates roots/bridge at runtime (for example after mounting `.chupack` or
  /// changing `mateRoot` in SYSTEM TEST MENU).
  void configure({
    String? mateRoot,
    String? extractedUiKitDir,
    ChuniEngineBridge? bridge,
    VfsByteReader? vfsByteReader,
    bool clearCache = false,
  }) {
    if (mateRoot != null) _mateRoot = mateRoot;
    if (extractedUiKitDir != null) {
      _extractedUiKitDir = extractedUiKitDir;
      _manifestLoaded = false;
      _manifest = null;
    }
    if (bridge != null) _bridge = bridge;
    if (vfsByteReader != null) _vfsByteReader = vfsByteReader;
    if (clearCache) {
      clear();
    }
  }

  static String? _detectDefaultMateRoot() {
    if (kIsWeb || !Platform.isWindows) return null;
    try {
      if (Directory(p.join(defaultMateRoot, 'data')).existsSync()) {
        return defaultMateRoot;
      }
    } catch (_) {}
    return null;
  }

  static String? _detectDefaultExtractedUiKitDir() {
    if (kIsWeb || !Platform.isWindows) return null;
    try {
      if (Directory(defaultExtractedUiKitDir).existsSync()) {
        return defaultExtractedUiKitDir;
      }
    } catch (_) {}
    return null;
  }

  static String normalizeKey(String keyOrRelPath) {
    return keyOrRelPath
        .replaceAll('\\', '/')
        .replaceFirst(RegExp(r'^/+'), '')
        .trim();
  }

  /// Synchronously fetches an already-decoded [ui.Image] for zero-allocation
  /// 120fps `CustomPainter` rendering.
  ///
  /// Accepts either a full relative path (`data/dds/chu_notes_holdjoint_v10.dds`),
  /// an embedded key (`data/acroarts/chu_count_combo.afb#0` or
  /// `data/acroarts/chu_count_combo.afb#chu_count_number_combo_v110.dds`), or a
  /// manifest/basename key.
  ui.Image? getCached(String key, {int? maxDimension}) {
    final norm = normalizeKey(key);
    final lower = norm.toLowerCase();
    if (maxDimension != null) {
      final sized = _cache['$lower@max$maxDimension'];
      if (sized != null) return sized;
    }
    final exact = _cache[norm] ?? _cache[lower];
    if (exact != null &&
        (maxDimension == null ||
            (exact.width <= maxDimension && exact.height <= maxDimension))) {
      return exact;
    }
    final base = lower.split('/').last;
    final byBase = _cache[base];
    if (byBase != null &&
        (maxDimension == null ||
            (byBase.width <= maxDimension && byBase.height <= maxDimension))) {
      return byBase;
    }
    return null;
  }

  /// Returns `true` when [key] already has a cache record (either a decoded
  /// [ui.Image] or a cached negative lookup confirming the asset is absent).
  bool hasCachedTextureEntry(String key, {int? maxDimension}) {
    final lower = normalizeKey(key).toLowerCase();
    if (lower.isEmpty) return false;
    if (maxDimension != null && _cache.containsKey('$lower@max$maxDimension')) {
      return true;
    }
    if (_cache.containsKey(lower)) {
      final img = _cache[lower];
      if (img == null ||
          maxDimension == null ||
          (img.width <= maxDimension && img.height <= maxDimension)) {
        return true;
      }
    }
    return false;
  }

  /// Returns `true` when [key] was previously identified on CPU pixels as
  /// Sega's bright-yellow `DUMMY / 960x450` stage placeholder (O(1), zero GPU
  /// `toByteData()` readback).
  bool isCachedYellowDummyStage(String key) {
    final lower = normalizeKey(key).toLowerCase();
    if (lower.isEmpty) return false;
    if (_yellowDummyKeys.contains(lower)) return true;
    final base = lower.split('/').last;
    return _yellowDummyKeys.contains(base);
  }

  /// Synchronously fetches an already-decoded embedded `.svo`/`.afb` texture
  /// bundle. Returns `null` if the bundle has not been decoded yet, or an empty
  /// list if it was already checked and found absent/empty.
  List<EmbeddedDdsEntry>? getCachedEmbeddedTextures(
    String svoOrAfbRelPath, {
    int? maxDimension,
  }) {
    if (_disposed || svoOrAfbRelPath.trim().isEmpty) return null;
    final lower = normalizeKey(svoOrAfbRelPath).toLowerCase();
    if (maxDimension != null) {
      final exact = _embeddedCache['$lower@max$maxDimension'];
      if (exact != null) return exact;
      final unsized = _embeddedCache[lower];
      if (unsized != null) {
        bool allFit = true;
        for (final e in unsized) {
          if (e.width > maxDimension || e.height > maxDimension) {
            allFit = false;
            break;
          }
        }
        if (allFit) return unsized;
      }
      return null;
    }
    return _embeddedCache[lower];
  }

  /// Ensures all available extracted UI kit manifests (`arcade_gfx_manifest.json`,
  /// `ui/surfride_ui_kit_manifest.json`, and `ui_atlas_manifest.json`) are loaded
  /// and merged once.
  Future<UiAtlasManifest> ensureManifestLoaded() async {
    if (_manifestLoaded) return _manifest ?? UiAtlasManifest.empty;
    _manifestLoaded = true;
    final dir = _extractedUiKitDir;
    if (dir == null || dir.isEmpty) {
      _manifest = UiAtlasManifest.empty;
      return _manifest!;
    }

    final mergedByKey = <String, UiAtlasManifestEntry>{};
    final mergedBySource = <String, UiAtlasManifestEntry>{};

    for (final candidate in <String>[
      p.join(dir, 'arcade_gfx_manifest.json'),
      p.join(dir, 'ui', 'surfride_ui_kit_manifest.json'),
      p.join(dir, 'ui_atlas_manifest.json'),
      p.join(p.dirname(dir), 'ui_atlas_manifest.json'),
    ]) {
      final f = File(candidate);
      if (await f.exists()) {
        try {
          final raw = await f.readAsString();
          final parsed = UiAtlasManifest.parseJsonString(raw);
          parsed.entriesByKey.forEach((k, v) {
            // Prefer entries that point to an extracted PNG over crop-only entries.
            if (!mergedByKey.containsKey(k) ||
                (mergedByKey[k]!.pngRelPath.isEmpty && v.pngRelPath.isNotEmpty)) {
              mergedByKey[k] = v;
            }
          });
          parsed.entriesBySource.forEach((k, v) {
            if (!mergedBySource.containsKey(k) ||
                (mergedBySource[k]!.pngRelPath.isEmpty &&
                    v.pngRelPath.isNotEmpty)) {
              mergedBySource[k] = v;
            }
          });
        } catch (_) {}
      }
    }
    _manifest = UiAtlasManifest(
      entriesByKey: mergedByKey,
      entriesBySource: mergedBySource,
    );
    return _manifest!;
  }

  /// Convenience loader for semantic sprite keys in Account 1's
  /// `extracted_ui_kit` (`arcade_gfx_manifest.json` & `surfride_ui_kit_manifest.json`),
  /// e.g. `'note/tap'`, `'digit/combo/label'`, `'rank_s'`, `'title_wordmark_chunithm'`,
  /// or `'sprite://arcade/note/tap'`.
  Future<ui.Image?> loadKitSprite(String semanticKeyOrUri) =>
      loadTexture(semanticKeyOrUri);

  /// Looks up a named crop rect from `ui_atlas_manifest.json` (if loaded).
  ArcadeSpriteRect? getManifestCrop(String textureKey, String cropName) {
    final entry = _manifest?.lookup(textureKey);
    return entry?.crops[cropName];
  }

  /// Loads and caches a standalone `.dds` / `.png` texture (or manifest key).
  ///
  /// Resolution order:
  /// 1. In-memory GPU cache.
  /// 2. Pre-extracted PNG from `extractedUiKitDir` / `ui_atlas_manifest.json`.
  /// 3. Custom [vfsByteReader] (e.g. `.chupack` VFS — read on main Isolate,
  ///    DDS decoded & premultiplied in background Worker Isolate).
  /// 4. Direct live `.dds`/`.png` decode from `mateRoot`.
  /// 5. [ChuniEngineBridge.decodeImage] (native Rust FFI / Dart fallback VFS).
  ///
  /// When [rejectYellowDummyStage] is `true`, Sega's 960x450 yellow DUMMY stage
  /// placeholder is rejected directly on CPU RGBA pixels BEFORE GPU upload,
  /// completely eliminating Vulkan/Metal `image.toByteData()` readback stalls.
  Future<ui.Image?> loadTexture(
    String keyOrRelPath, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) {
    if (_disposed || keyOrRelPath.trim().isEmpty) {
      return Future<ui.Image?>.value(null);
    }
    final norm = normalizeKey(keyOrRelPath);
    final lower = norm.toLowerCase();
    if (rejectYellowDummyStage && isCachedYellowDummyStage(lower)) {
      return Future<ui.Image?>.value(null);
    }

    final sizedKey = maxDimension == null ? lower : '$lower@max$maxDimension';
    if (maxDimension != null && _cache.containsKey(sizedKey)) {
      return Future<ui.Image?>.value(_cache[sizedKey]);
    }
    if (_cache.containsKey(lower)) {
      final cached = _cache[lower];
      if (cached == null ||
          maxDimension == null ||
          (cached.width <= maxDimension && cached.height <= maxDimension)) {
        return Future<ui.Image?>.value(cached);
      }
    }

    final inFlightKey =
        rejectYellowDummyStage ? '$sizedKey#nodummy' : sizedKey;
    return _inFlight.putIfAbsent(inFlightKey, () async {
      try {
        final decoded = await _resolveAndDecodeTexture(
          norm,
          maxDimension: maxDimension,
          rejectYellowDummyStage: rejectYellowDummyStage,
        );
        if (_disposed) {
          decoded.image?.dispose();
          return null;
        }
        if (decoded.isYellowDummyStage) {
          _yellowDummyKeys.add(lower);
          final base = lower.split('/').last;
          if (base.isNotEmpty && !base.contains('#')) {
            _yellowDummyKeys.add(base);
          }
          if (rejectYellowDummyStage) {
            decoded.image?.dispose();
            return null;
          }
        }
        final storeKey =
            (maxDimension != null && decoded.wasDownscaled) ? sizedKey : norm;
        _putCache(storeKey, decoded.image);
        return decoded.image;
      } catch (_) {
        return null;
      } finally {
        _inFlight.remove(inFlightKey);
      }
    });
  }

  /// Loads and caches all embedded DDS textures inside an `.svo` or `.afb` file.
  ///
  /// Container bytes are ALWAYS read on the main Isolate (never sharing
  /// `ChupackZipReader`'s `RandomAccessFile` across Isolates), then transferred
  /// via `TransferableTypedData` to the persistent background DDS worker Isolate
  /// for `scanEmbeddedDds` + `decodeDds` + `premultiplyRgba` (+ optional downscale).
  Future<List<EmbeddedDdsEntry>> loadEmbeddedTextures(
    String svoOrAfbRelPath, {
    int? maxDimension,
  }) {
    if (_disposed || svoOrAfbRelPath.trim().isEmpty) {
      return Future<List<EmbeddedDdsEntry>>.value(const <EmbeddedDdsEntry>[]);
    }
    final norm = normalizeKey(svoOrAfbRelPath);
    final lower = norm.toLowerCase();
    final cached = getCachedEmbeddedTextures(norm, maxDimension: maxDimension);
    if (cached != null) {
      return Future<List<EmbeddedDdsEntry>>.value(cached);
    }

    final cacheKey = maxDimension == null ? lower : '$lower@max$maxDimension';
    return _embeddedInFlight.putIfAbsent(cacheKey, () async {
      try {
        final bytes = await _readContainerBytes(norm);
        if (bytes == null || bytes.isEmpty) {
          _embeddedCache[lower] = const <EmbeddedDdsEntry>[];
          return const <EmbeddedDdsEntry>[];
        }
        final extracted = await ArcadeDdsExtractor.extractEmbeddedImagesDetailed(
          bytes,
          maxDimension: maxDimension,
        );
        final entries = extracted.entries;
        if (_disposed) {
          for (final e in entries) {
            e.dispose();
          }
          return const <EmbeddedDdsEntry>[];
        }
        final storeKey =
            (maxDimension != null && extracted.anyDownscaled) ? cacheKey : lower;
        _embeddedCache[storeKey] = entries;
        for (final e in entries) {
          _cache['$lower#${e.index}'] = e.image;
          _cache['$lower#${e.name.toLowerCase()}'] = e.image;
          if (e.index == 0) {
            _cache[lower] = e.image;
          }
        }
        return entries;
      } catch (_) {
        return const <EmbeddedDdsEntry>[];
      } finally {
        _embeddedInFlight.remove(cacheKey);
      }
    });
  }

  /// Loads a single embedded DDS texture from an `.svo` or `.afb` file by
  /// [index] or case-insensitive [nameContains] filter.
  ///
  /// Unlike [loadEmbeddedTextures], if the bundle is not already decoded this
  /// only decodes the single matching chunk (critical for huge multi-4K `.afb`
  /// bundles like `CHU_EF_Tap_reaction_v20.afb`).
  Future<ui.Image?> loadEmbeddedTexture(
    String svoOrAfbRelPath, {
    int index = 0,
    String? nameContains,
    int? maxDimension,
  }) async {
    if (_disposed || svoOrAfbRelPath.trim().isEmpty) return null;
    final norm = normalizeKey(svoOrAfbRelPath);
    final lower = norm.toLowerCase();

    // Check already-loaded embedded bundle first.
    final bundle = getCachedEmbeddedTextures(norm, maxDimension: maxDimension);
    if (bundle != null && bundle.isNotEmpty) {
      if (nameContains != null && nameContains.isNotEmpty) {
        final needle = nameContains.toLowerCase();
        for (final e in bundle) {
          if (e.name.toLowerCase().contains(needle)) return e.image;
        }
      }
      if (index >= 0 && index < bundle.length) return bundle[index].image;
    }

    final specificKey = (nameContains != null && nameContains.isNotEmpty)
        ? '$lower#match:${nameContains.toLowerCase()}'
        : '$lower#$index';
    if (_cache.containsKey(specificKey)) {
      final cached = _cache[specificKey];
      if (cached == null ||
          maxDimension == null ||
          (cached.width <= maxDimension && cached.height <= maxDimension)) {
        return cached;
      }
    }

    // Check extracted_ui_kit PNG override if present.
    final manifest = await ensureManifestLoaded();
    final manifestHit = manifest.lookup(specificKey) ??
        (nameContains != null ? manifest.lookup(nameContains) : null);
    if (manifestHit != null) {
      final pngRes = await _loadExtractedPng(
        manifestHit.pngRelPath,
        maxDimension: maxDimension,
      );
      if (pngRes.image != null) {
        _putCache(specificKey, pngRes.image);
        return pngRes.image;
      }
    }

    return _inFlight.putIfAbsent(specificKey, () async {
      try {
        final bytes = await _readContainerBytes(norm);
        if (bytes == null || bytes.isEmpty) return null;
        final img = await ArcadeDdsExtractor.extractEmbeddedImage(
          bytes,
          index: index,
          nameContains: nameContains,
          maxDimension: maxDimension,
        );
        if (_disposed) {
          img?.dispose();
          return null;
        }
        _putCache(specificKey, img);
        if (index == 0 && (nameContains == null || nameContains.isEmpty)) {
          _cache[lower] = img;
        }
        return img;
      } catch (_) {
        return null;
      } finally {
        _inFlight.remove(specificKey);
      }
    });
  }

  /// Convenience loader for width-bucketed `.svo` note body textures that
  /// automatically handles `ntt_extap_05..06` (`[1]`) and `ntt_dmg_05..06` (`[2]`)
  /// exporter index swaps.
  Future<ui.Image?> loadSvoNoteBody(
    ArcadeSvoNoteFamily family,
    int laneWidth, {
    bool fiveBucketShortcut = false,
  }) {
    final spec = ArcadeAtlasPresets.svoNoteSpec(
      family,
      laneWidth,
      fiveBucketShortcut: fiveBucketShortcut,
    );
    return loadEmbeddedTexture(spec.svoRelPath, index: spec.bodyDdsIndex);
  }

  /// Synchronously fetches a cached `.svo` note body texture for 120fps painting.
  ui.Image? getCachedSvoNoteBody(
    ArcadeSvoNoteFamily family,
    int laneWidth, {
    bool fiveBucketShortcut = false,
  }) {
    final spec = ArcadeAtlasPresets.svoNoteSpec(
      family,
      laneWidth,
      fiveBucketShortcut: fiveBucketShortcut,
    );
    return getCached('${spec.svoRelPath}#${spec.bodyDdsIndex}');
  }

  /// Convenience loader for `.svo` secondary effect textures (ExTap shimmer,
  /// Air arrow additive bloom, Air-Action rim, Damage lightning).
  Future<ui.Image?> loadSvoNoteEffect(
    ArcadeSvoNoteFamily family,
    int laneWidth, {
    bool secondary = false,
    bool fiveBucketShortcut = false,
  }) {
    final spec = ArcadeAtlasPresets.svoNoteSpec(
      family,
      laneWidth,
      fiveBucketShortcut: fiveBucketShortcut,
    );
    final idx = secondary ? spec.secondaryEffectDdsIndex : spec.effectDdsIndex;
    if (idx == null) return Future<ui.Image?>.value(null);
    return loadEmbeddedTexture(spec.svoRelPath, index: idx);
  }

  /// Parses and caches Surfride `.srd` crop tables from `mateRoot` or VFS.
  Future<Map<String, SrdTextureCrops>> loadSrdCrops(String srdRelPath) async {
    final norm = normalizeKey(srdRelPath);
    final lower = norm.toLowerCase();
    if (_srdCache.containsKey(lower)) return _srdCache[lower]!;

    final bytes = await _readContainerBytes(norm);
    if (bytes == null || bytes.isEmpty) {
      return const <String, SrdTextureCrops>{};
    }
    final parsed = ArcadeDdsExtractor.parseSrdCrops(bytes);
    _srdCache[lower] = parsed;
    return parsed;
  }

  /// Warms up core arcade textures (title, shutter, common header, song select,
  /// gameplay notes/effects/digits, and result screen) cleanly without blocking
  /// UI startup. Awaitable for deterministic `--capture-showcase` captures.
  Future<int> preloadCoreArcadeAssets({
    bool includeUi = true,
    bool includeGameplayNotes = true,
    bool includeEffects = true,
  }) async {
    if (_disposed) return 0;
    _isPreloading = true;
    int loaded = 0;

    try {
      await ensureManifestLoaded();

      final isMobile = !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS);
      final int? mobileMaxDim = isMobile ? 2048 : null;

      final tasks = <Future<void> Function()>[];

      if (includeUi) {
        for (final path in ArcadeAtlasPresets.coreUiTexturePaths) {
          tasks.add(() async {
            final img = await loadTexture(path, maxDimension: mobileMaxDim);
            if (img != null) loaded++;
          });
        }
      }

      if (includeGameplayNotes) {
        for (final path in ArcadeAtlasPresets.coreGameplayDdsPaths) {
          tasks.add(() async {
            final img = await loadTexture(path, maxDimension: mobileMaxDim);
            if (img != null) loaded++;
          });
        }
        for (final svo in ArcadeAtlasPresets.coreGameplaySvoPaths) {
          tasks.add(() async {
            final entries =
                await loadEmbeddedTextures(svo, maxDimension: 2048);
            loaded += entries.length;
          });
        }
      }

      if (includeEffects) {
        for (final afb in ArcadeAtlasPresets.coreGameplayAfbPaths) {
          tasks.add(() async {
            final entries =
                await loadEmbeddedTextures(afb, maxDimension: 2048);
            loaded += entries.length;
          });
        }
      }

      // Run in truly lazy bounded batches (3 on mobile, 6 on desktop) so we
      // never flood disk I/O or starve the UI thread during boot.
      final batchSize = isMobile ? 3 : 6;
      for (int i = 0; i < tasks.length; i += batchSize) {
        if (_disposed) break;
        final end = i + batchSize > tasks.length ? tasks.length : i + batchSize;
        await Future.wait<void>(tasks.sublist(i, end).map((fn) => fn()));
        if (isMobile && !_disposed) {
          await Future<void>.delayed(Duration.zero);
        }
      }

      _hasPreloadedCore = true;
    } finally {
      _isPreloading = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
    return loaded;
  }

  Future<DecodedUiImageResult> _resolveAndDecodeTexture(
    String normRelPath, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) async {
    // 1. Check extracted_ui_kit manifest or direct PNG mirror first.
    final manifest = await ensureManifestLoaded();
    final manifestEntry = manifest.lookup(normRelPath);
    if (manifestEntry != null && manifestEntry.pngRelPath.isNotEmpty) {
      final pngRes = await _loadExtractedPng(
        manifestEntry.pngRelPath,
        maxDimension: maxDimension,
        rejectYellowDummyStage: rejectYellowDummyStage,
      );
      if (pngRes.image != null || pngRes.isYellowDummyStage) return pngRes;
    }
    final directPng = await _tryLoadMirroredExtractedPng(
      normRelPath,
      maxDimension: maxDimension,
      rejectYellowDummyStage: rejectYellowDummyStage,
    );
    if (directPng.image != null || directPng.isYellowDummyStage) {
      return directPng;
    }

    // 2. Check custom VFS byte reader (.chupack / mobile VFS).
    // SAFETY BOUNDARY: Read raw compressed entry bytes on main Isolate via
    // ChupackZipReader._ioChain; only raw Uint8List crosses to decode Isolate!
    final reader = _vfsByteReader;
    if (reader != null) {
      try {
        final raw = await reader(normRelPath);
        if (raw != null && raw.isNotEmpty) {
          final res = await ArcadeDdsExtractor.decodeToUiImageDetailed(
            raw,
            maxDimension: maxDimension,
            rejectYellowDummyStage: rejectYellowDummyStage,
          );
          if (res.image != null || res.isYellowDummyStage) return res;
        }
      } catch (_) {}
    }

    // 3. Check mateRoot filesystem directly (read bytes on main Isolate, decode off-thread).
    final file = await _resolveMateFile(normRelPath);
    if (file != null) {
      try {
        final bytes = await file.readAsBytes();
        final res = await ArcadeDdsExtractor.decodeToUiImageDetailed(
          bytes,
          maxDimension: maxDimension,
          rejectYellowDummyStage: rejectYellowDummyStage,
        );
        if (res.image != null || res.isYellowDummyStage) return res;
      } catch (_) {}
    }

    // 4. Fall back to ChuniEngineBridge.decodeImage (covers mounted .chupack / native FFI).
    final b = _bridge;
    if (b != null) {
      try {
        final rgba = await b.decodeImage(normRelPath);
        if (rgba != null &&
            rgba.width > 0 &&
            rgba.height > 0 &&
            rgba.pixels.length >= rgba.width * rgba.height * 4) {
          return ArcadeDdsExtractor.premultiplyRgbaToUiImageDetailed(
            rgba,
            maxDimension: maxDimension,
            rejectYellowDummyStage: rejectYellowDummyStage,
          );
        }
      } catch (_) {}
    }

    return const DecodedUiImageResult();
  }

  Future<Uint8List?> _readContainerBytes(String normRelPath) async {
    final reader = _vfsByteReader;
    if (reader != null) {
      try {
        final bytes = await reader(normRelPath);
        if (bytes != null && bytes.isNotEmpty) return bytes;
      } catch (_) {}
    }
    final file = await _resolveMateFile(normRelPath);
    if (file != null) {
      try {
        return await file.readAsBytes();
      } catch (_) {}
    }
    return null;
  }

  Future<DecodedUiImageResult> _loadExtractedPng(
    String pngRelPath, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) async {
    final dir = _extractedUiKitDir;
    if (dir == null || dir.isEmpty) return const DecodedUiImageResult();
    final cleaned = normalizeKey(pngRelPath);
    final candidate =
        File(p.isAbsolute(pngRelPath) ? pngRelPath : p.join(dir, cleaned));
    if (!await candidate.exists()) return const DecodedUiImageResult();
    try {
      final bytes = await candidate.readAsBytes();
      return ArcadeDdsExtractor.decodeToUiImageDetailed(
        bytes,
        maxDimension: maxDimension,
        rejectYellowDummyStage: rejectYellowDummyStage,
      );
    } catch (_) {
      return const DecodedUiImageResult();
    }
  }

  Future<DecodedUiImageResult> _tryLoadMirroredExtractedPng(
    String normRelPath, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) async {
    final dir = _extractedUiKitDir;
    if (dir == null || dir.isEmpty) return const DecodedUiImageResult();
    final stem = normRelPath.replaceFirst(RegExp(r'\.dds$', caseSensitive: false), '');
    final baseStem = p.basenameWithoutExtension(normRelPath);
    for (final candidate in <String>[
      p.join(dir, '$stem.png'),
      p.join(dir, '$baseStem.png'),
      p.join(dir, 'textures', '$baseStem.png'),
      p.join(dir, 'ui', '$baseStem.png'),
    ]) {
      final f = File(candidate);
      if (await f.exists()) {
        try {
          final bytes = await f.readAsBytes();
          final res = await ArcadeDdsExtractor.decodeToUiImageDetailed(
            bytes,
            maxDimension: maxDimension,
            rejectYellowDummyStage: rejectYellowDummyStage,
          );
          if (res.image != null || res.isYellowDummyStage) return res;
        } catch (_) {}
      }
    }
    return const DecodedUiImageResult();
  }

  Future<File?> _resolveMateFile(String normRelPath) async {
    // Allow direct absolute path if passed in tests.
    if (p.isAbsolute(normRelPath)) {
      final abs = File(normRelPath);
      if (await abs.exists()) return abs;
    }
    final root = _mateRoot;
    if (root == null || root.isEmpty) return null;

    final base = p.basename(normRelPath);
    final lowerNorm = normRelPath.toLowerCase();
    final String? strippedA000 = lowerNorm.startsWith('data/a000/')
        ? normRelPath.substring('data/A000/'.length)
        : null;
    final String? strippedData = lowerNorm.startsWith('data/')
        ? normRelPath.substring('data/'.length)
        : null;

    final candidates = <String>[
      p.join(root, normRelPath),
      if (strippedA000 != null && strippedA000.isNotEmpty)
        p.join(root, strippedA000),
      if (strippedData != null && strippedData.isNotEmpty)
        p.join(root, strippedData),
      if (!lowerNorm.startsWith('data/')) p.join(root, 'data', normRelPath),
      if (!lowerNorm.startsWith('data/a000/'))
        p.join(root, 'data', 'A000', normRelPath),
      if (base.toLowerCase().endsWith('.dds')) ...<String>[
        p.join(root, 'data', 'surfboard', 'texture', base),
        p.join(root, 'surfboard', 'texture', base),
        p.join(root, 'data', 'dds', base),
        p.join(root, 'dds', base),
      ],
      if (base.toLowerCase().endsWith('.svo')) ...<String>[
        p.join(root, 'data', 'svo', base),
        p.join(root, 'svo', base),
      ],
      if (base.toLowerCase().endsWith('.afb')) ...<String>[
        p.join(root, 'data', 'acroarts', base),
        p.join(root, 'acroarts', base),
      ],
    ];

    for (final path in candidates) {
      final f = File(path);
      if (await f.exists()) return f;
    }
    return null;
  }

  static bool _isProtectedGameplayKey(String lowerKey) {
    return lowerKey.contains('chu_notes_') ||
        lowerKey.contains('ntt_') ||
        lowerKey.contains('chu_ui_playing_') ||
        lowerKey.contains('chu_ui_stage_') ||
        lowerKey.contains('chu_ui_frame_') ||
        lowerKey.contains('chu_ui_fieldwall_') ||
        lowerKey.contains('chu_ef_') ||
        lowerKey.contains('chu_count_') ||
        lowerKey.contains('digits/combo/') ||
        lowerKey.contains('digits/border/');
  }

  void _putCache(String normKey, ui.Image? image) {
    final lower = normKey.toLowerCase();
    if (image == null) {
      _cache[lower] = null;
      return;
    }

    final embeddedImages = <ui.Image>{
      for (final list in _embeddedCache.values)
        for (final entry in list) entry.image,
    };

    // Never evict textures actively borrowed by GameplayStageView / NoteTextureAtlas.
    final protectedImages = <ui.Image>{
      ...embeddedImages,
      for (final entry in _cache.entries)
        if (entry.value != null && _isProtectedGameplayKey(entry.key))
          entry.value!,
    };

    // Count unique standalone GPU handles (never double-count basename aliases
    // or embedded SVO/AFB entries).
    final uniqueStandalone = <ui.Image>{
      for (final v in _cache.values)
        if (v != null && !embeddedImages.contains(v)) v,
    };

    if (!uniqueStandalone.contains(image) &&
        uniqueStandalone.length >= maxCachedTextures) {
      ui.Image? evictImage;
      for (final v in _cache.values) {
        if (v != null && !protectedImages.contains(v)) {
          evictImage = v;
          break;
        }
      }
      if (evictImage != null) {
        // Remove ALL keys (including basename aliases) pointing to evictImage
        // so no dangling disposed handle ever remains in _cache.
        _cache.removeWhere((_, v) => identical(v, evictImage));
        evictImage.dispose();
      }
    }

    _cache[lower] = image;
    final base = lower.split('/').last;
    if (!base.contains('#') && !base.contains('@max')) {
      _cache.putIfAbsent(base, () => image);
    }
  }

  /// Clears all cached textures and embedded bundles, disposing GPU handles.
  void clear() {
    final disposedSet = <ui.Image>{};
    for (final img in _cache.values) {
      if (img != null && disposedSet.add(img)) {
        img.dispose();
      }
    }
    for (final list in _embeddedCache.values) {
      for (final entry in list) {
        if (disposedSet.add(entry.image)) {
          entry.dispose();
        }
      }
    }
    _cache.clear();
    _inFlight.clear();
    _embeddedCache.clear();
    _embeddedInFlight.clear();
    _srdCache.clear();
    _yellowDummyKeys.clear();
    _hasPreloadedCore = false;
  }

  @override
  void dispose() {
    _disposed = true;
    clear();
    super.dispose();
  }
}
