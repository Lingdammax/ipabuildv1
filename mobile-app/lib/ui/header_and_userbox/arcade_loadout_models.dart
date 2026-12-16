import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../arcade_assets/arcade_assets.dart';

/// Screen title banner modes rendered in the center marquee of
/// [ArcadePlayerHeaderBar].
///
/// Verified against `CHU_UI_Time_title_00_v11.dds` (`1432x798`):
/// - `(716, 204, 716, 102)` = `USER BOX`
/// - `(716, 306, 716, 102)` = `COURSE SELECT`
/// - `(0, 0, 716, 102)` is `LOGIN` and `(716, 0, 716, 102)` is `TICKET SELECT`,
///   so `musicSelect`, `result`, and `playOptions` render crisp matched bold
///   white arcade typography (`titlePlateCrop == null`).
enum ArcadeHeaderScreenKind {
  musicSelect(
    'MUSIC SELECT',
    '楽曲選択 // CHOOSE YOUR TRACK',
    null,
  ),
  courseSelect(
    'COURSE SELECT',
    'コース選択 // COURSE MODE',
    ArcadeSpriteRect(
      x: 716,
      y: 306,
      width: 716,
      height: 102,
      textureWidth: 1432,
      textureHeight: 798,
      name: 'title_course_select',
    ),
  ),
  playOptions(
    'PLAY OPTIONS',
    'オプション // GAME SETTING',
    null,
  ),
  userBox(
    'USER BOX',
    'カスタマイズ // CUSTOMIZE',
    ArcadeSpriteRect(
      x: 716,
      y: 204,
      width: 716,
      height: 102,
      textureWidth: 1432,
      textureHeight: 798,
      name: 'title_user_box',
    ),
  ),
  result(
    'RESULT',
    'リザルト // TRACK RESULT',
    null,
  );

  const ArcadeHeaderScreenKind(
    this.displayTitle,
    this.subtitle,
    this.titlePlateCrop,
  );

  final String displayTitle;
  final String subtitle;
  final ArcadeSpriteRect? titlePlateCrop;
}

/// 7-tier authentic CHUNITHM X-VERSE persistent header Rating tiers matching
/// `CHU_UI_Common_01_v11.dds` (`y_row` 0..168) and `CHU_UI_Common_rating_00_v13.dds`.
enum ArcadeRatingTier {
  colorGreen(
    label: 'GREEN',
    digitRowY: 112.0,
    plateIndex: 0,
    tintColor: Color(0xFF35E068),
    fallbackGradient: <Color>[Color(0xFF4ADE80), Color(0xFF16A34A)],
  ),
  colorOrange(
    label: 'ORANGE',
    digitRowY: 112.0,
    plateIndex: 0,
    tintColor: Color(0xFFFF9E1B),
    fallbackGradient: <Color>[Color(0xFFFFB74D), Color(0xFFEA580C)],
  ),
  colorRed(
    label: 'RED',
    digitRowY: 112.0,
    plateIndex: 0,
    tintColor: Color(0xFFFF3B5C),
    fallbackGradient: <Color>[Color(0xFFFF6B81), Color(0xFFE11D48)],
  ),
  colorPurple(
    label: 'PURPLE',
    digitRowY: 112.0,
    plateIndex: 0,
    tintColor: Color(0xFFB24BFF),
    fallbackGradient: <Color>[Color(0xFFC084FC), Color(0xFF7E22CE)],
  ),
  bronze(
    label: 'BRONZE',
    digitRowY: 84.0,
    plateIndex: 1,
    tintColor: null,
    fallbackGradient: <Color>[Color(0xFFF0B27A), Color(0xFF9C5221)],
  ),
  silver(
    label: 'SILVER',
    digitRowY: 56.0,
    plateIndex: 1,
    tintColor: null,
    fallbackGradient: <Color>[Color(0xFFF8FAFC), Color(0xFF94A3B8)],
  ),
  gold(
    label: 'GOLD',
    digitRowY: 28.0,
    plateIndex: 2,
    tintColor: null,
    fallbackGradient: <Color>[Color(0xFFFFF176), Color(0xFFF59E0B)],
  ),
  platinum(
    label: 'PLATINUM',
    digitRowY: 0.0,
    plateIndex: 3,
    tintColor: null,
    fallbackGradient: <Color>[Color(0xFFE0F7FF), Color(0xFF38BDF8)],
  ),
  rainbow(
    label: 'RAINBOW',
    digitRowY: 140.0,
    plateIndex: 4,
    tintColor: null,
    fallbackGradient: <Color>[
      Color(0xFFFF6EC7),
      Color(0xFFFFE100),
      Color(0xFF00E5FF),
    ],
  ),
  rainbowKiwami(
    label: 'KIWAMI',
    digitRowY: 168.0,
    plateIndex: 5,
    tintColor: null,
    fallbackGradient: <Color>[
      Color(0xFFFFFFFF),
      Color(0xFFFFE100),
      Color(0xFF00E5FF),
      Color(0xFFFF4FD8),
    ],
  );

  const ArcadeRatingTier({
    required this.label,
    required this.digitRowY,
    required this.plateIndex,
    required this.tintColor,
    required this.fallbackGradient,
  });

  final String label;

  /// Exact Y row inside `CHU_UI_Common_01_v11.dds` (`1024x600`).
  final double digitRowY;

  /// Backing plate index (`0..5`) inside `CHU_UI_Common_rating_00_v13.dds`.
  final int plateIndex;

  /// Non-null modulation tint for the `< 12.00` Color tier row (`y_row = 112`).
  final Color? tintColor;

  /// Bright X-VERSE fallback metallic gradient when DDS textures are unavailable.
  final List<Color> fallbackGradient;

  /// Resolves the exact CHUNITHM X-VERSE Rating tier for [rating].
  static ArcadeRatingTier forRating(double rating) {
    if (rating >= 17.00) return ArcadeRatingTier.rainbowKiwami;
    if (rating >= 16.00) return ArcadeRatingTier.rainbow;
    if (rating >= 15.25) return ArcadeRatingTier.platinum;
    if (rating >= 14.50) return ArcadeRatingTier.gold;
    if (rating >= 13.25) return ArcadeRatingTier.silver;
    if (rating >= 12.00) return ArcadeRatingTier.bronze;
    if (rating >= 10.00) return ArcadeRatingTier.colorPurple;
    if (rating >= 7.00) return ArcadeRatingTier.colorRed;
    if (rating >= 4.00) return ArcadeRatingTier.colorOrange;
    return ArcadeRatingTier.colorGreen;
  }
}

/// Verified Screen 3 Surfride texture paths & pixel-exact UV crop presets
/// documented in `specs/authentic_ui_blueprint.md` (§2.1, §3.1, §3.2, §3A-B).
class ArcadeHeaderPresets {
  ArcadeHeaderPresets._();

  // --- Surfboard DDS paths ---
  static const String timeTitleSheet =
      'data/surfboard/texture/CHU_UI_Time_title_00_v11.dds';
  static const String trophyRankSheet =
      'data/surfboard/texture/CHU_UI_title_rank_00_v10.dds';
  static const String teamEmblemSheet =
      'data/surfboard/texture/CHU_UI_TeamEmblem_00_v14.dds';
  static const String userboxFrameSheet =
      'data/surfboard/texture/CHU_UI_Userbox_00_v11.dds';
  static const String userboxTabSheet =
      'data/surfboard/texture/CHU_UI_Userbox_TabBox_00.dds';
  static const String optionBoxSheet =
      'data/surfboard/texture/CHU_UI_Select_optionbox_00.dds';
  static const String commonButtonsSheet =
      'data/surfboard/texture/CHU_UI_Common_00_v10.dds';
  static const String skillDataSheet =
      'data/surfboard/texture/CHU_UI_SkillData_00.dds';
  static const String commonBgCloud =
      'data/surfboard/texture/CHU_UI_Common_BK_00_Mate_cloud.dds';
  static const String commonBgLoopText =
      'data/surfboard/texture/CHU_UI_Common_BK_03_Mate_a_looptext.dds';

  // --- Title marquee & TIME header crops (`CHU_UI_Time_title_00_v11.dds`, 1432x798) ---
  static const ArcadeSpriteRect titleTopAccentCrop = ArcadeSpriteRect(
    x: 0,
    y: 664,
    width: 713,
    height: 33,
    textureWidth: 1432,
    textureHeight: 798,
    name: 'title_top_accent',
  );

  static const ArcadeSpriteRect timeHeaderCrop = ArcadeSpriteRect(
    x: 716,
    y: 510,
    width: 292,
    height: 56,
    textureWidth: 1432,
    textureHeight: 798,
    name: 'time_header_txt',
  );

  // --- Track counter crops (`CHU_UI_Time_00_v10.dds`, 512x512) ---
  static const ArcadeSpriteRect trackBaseCrop = ArcadeSpriteRect(
    x: 155,
    y: 195,
    width: 176,
    height: 34,
    textureWidth: 512,
    textureHeight: 512,
    name: 'track_base',
  );

  static const ArcadeSpriteRect trackFontCrop = ArcadeSpriteRect(
    x: 1,
    y: 476,
    width: 176,
    height: 34,
    textureWidth: 512,
    textureHeight: 512,
    name: 'track_font',
  );

  /// `NUM_Track` (`0..9`, `20x24`, kerning `-6` px) inside `CHU_UI_Time_00_v10.dds`.
  static ArcadeBitmapFontSpec trackNumberFontSpec() {
    final glyphs = <String, ArcadeSpriteRect>{};
    for (int d = 0; d <= 9; d++) {
      final col = d % 5;
      final row = d ~/ 5;
      glyphs['$d'] = ArcadeSpriteRect(
        x: 155.0 + col * 21.0,
        y: row == 0 ? 230.0 : 256.0,
        width: 20.0,
        height: 24.0,
        textureWidth: 512,
        textureHeight: 512,
        name: 'track_digit_$d',
      );
    }
    return ArcadeBitmapFontSpec(
      glyphs: glyphs,
      defaultAspectRatio: 20.0 / 24.0,
      defaultKerning: -6.0 / 24.0,
    );
  }

  // --- Team emblem crop (`CHU_UI_TeamEmblem_00_v14.dds`) ---
  static const ArcadeSpriteRect teamEmblemCrop = ArcadeSpriteRect(
    x: 2,
    y: 2,
    width: 440,
    height: 52,
    textureWidth: 512,
    textureHeight: 512,
    name: 'team_emblem_base',
  );

  // --- Trophy rarity ribbon crop (`CHU_UI_title_rank_00_v10.dds`, 768x1024) ---
  static ArcadeSpriteRect trophyRarityCrop(int rareType) {
    final k = rareType.clamp(0, 12);
    return ArcadeSpriteRect(
      x: 0,
      y: k * 75.0,
      width: 608,
      height: 72,
      textureWidth: 768,
      textureHeight: 1024,
      name: 'trophy_rank_$k',
    );
  }

  // --- Rating backing plates (`CHU_UI_Common_rating_00_v13.dds`, 340x1024, 6 tiers incl. Kiwami) ---
  static const List<ArcadeSpriteRect> ratingPlates6Tier = <ArcadeSpriteRect>[
    ArcadeSpriteRect(
      x: 11,
      y: 4,
      width: 328,
      height: 90,
      textureWidth: 340,
      textureHeight: 1024,
      name: 'rating_plate_color',
    ),
    ArcadeSpriteRect(
      x: 11,
      y: 98,
      width: 328,
      height: 90,
      textureWidth: 340,
      textureHeight: 1024,
      name: 'rating_plate_bronze_silver',
    ),
    ArcadeSpriteRect(
      x: 11,
      y: 192,
      width: 328,
      height: 90,
      textureWidth: 340,
      textureHeight: 1024,
      name: 'rating_plate_gold',
    ),
    ArcadeSpriteRect(
      x: 11,
      y: 286,
      width: 328,
      height: 90,
      textureWidth: 340,
      textureHeight: 1024,
      name: 'rating_plate_platinum',
    ),
    ArcadeSpriteRect(
      x: 11,
      y: 380,
      width: 328,
      height: 90,
      textureWidth: 340,
      textureHeight: 1024,
      name: 'rating_plate_rainbow',
    ),
    ArcadeSpriteRect(
      x: 11,
      y: 475,
      width: 328,
      height: 90,
      textureWidth: 340,
      textureHeight: 1024,
      name: 'rating_plate_kiwami',
    ),
  ];

  static ArcadeSpriteRect ratingPlateForTier(ArcadeRatingTier tier) {
    return ratingPlates6Tier[tier.plateIndex.clamp(0, 5)];
  }

  // --- 7-Tier Header Rating Digits (`CHU_UI_Common_01_v11.dds`, 1024x600) ---
  static ArcadeSpriteRect headerRatingLabelCrop(ArcadeRatingTier tier) {
    return ArcadeSpriteRect(
      x: 480,
      y: tier.digitRowY,
      width: 68,
      height: 28,
      textureWidth: 1024,
      textureHeight: 600,
      name: 'header_rating_label_${tier.name}',
    );
  }

  /// Exact 7-tier `CHU_UI_Common_01_v11.dds` bitmap font spec (`18x26`, dot `10x20`).
  static ArcadeBitmapFontSpec headerRatingFontSpec(ArcadeRatingTier tier) {
    final yRow = tier.digitRowY;
    final glyphs = <String, ArcadeSpriteRect>{};
    for (int d = 0; d <= 9; d++) {
      glyphs['$d'] = ArcadeSpriteRect(
        x: 551.0 + d * 24.0,
        y: yRow,
        width: 18.0,
        height: 26.0,
        textureWidth: 1024,
        textureHeight: 600,
        name: 'header_rating_${tier.name}_$d',
      );
    }
    glyphs['.'] = ArcadeSpriteRect(
      x: 792.0,
      y: yRow + 5.0,
      width: 10.0,
      height: 20.0,
      textureWidth: 1024,
      textureHeight: 600,
      name: 'header_rating_${tier.name}_dot',
    );
    return ArcadeBitmapFontSpec(
      glyphs: glyphs,
      defaultAspectRatio: 18.0 / 26.0,
      dotAspectRatio: 10.0 / 26.0,
      dotVerticalOffsetRatio: 5.0 / 26.0,
      defaultKerning: 0.0,
    );
  }

  // --- Player Level (`LV.` + digits `28x36`, kern `-8` px) in `CHU_UI_Common_01_v11.dds` ---
  static const ArcadeSpriteRect levelPrefixCrop = ArcadeSpriteRect(
    x: 430,
    y: 0,
    width: 40,
    height: 36,
    textureWidth: 1024,
    textureHeight: 600,
    name: 'player_lv_prefix',
  );

  static const ArcadeSpriteRect characterIconFrameCrop = ArcadeSpriteRect(
    x: 384,
    y: 75,
    width: 88,
    height: 88,
    textureWidth: 1024,
    textureHeight: 600,
    name: 'header_chara_icon_frame',
  );

  static ArcadeBitmapFontSpec playerLevelFontSpec() {
    final glyphs = <String, ArcadeSpriteRect>{};
    for (int d = 0; d <= 9; d++) {
      glyphs['$d'] = ArcadeSpriteRect(
        x: 122.0 + d * 28.0,
        y: 0.0,
        width: 28.0,
        height: 36.0,
        textureWidth: 1024,
        textureHeight: 600,
        name: 'player_lv_$d',
      );
    }
    return ArcadeBitmapFontSpec(
      glyphs: glyphs,
      defaultAspectRatio: 28.0 / 36.0,
      defaultKerning: -8.0 / 36.0,
    );
  }

  // --- Skill badge crop (`CHU_UI_SkillData_00.dds`) ---
  static const ArcadeSpriteRect skillBadgeCrop = ArcadeSpriteRect(
    x: 4,
    y: 4,
    width: 208,
    height: 208,
    textureWidth: 512,
    textureHeight: 512,
    name: 'skill_badge_frame',
  );

  // --- Canonical A000 fallback path builders ---
  static String namePlateRelPath(int id) {
    final padded = id.clamp(1, 99999999).toString().padLeft(8, '0');
    return 'data/A000/namePlate/namePlate$padded/CHU_UI_NamePlate_$padded.dds';
  }

  static String avatarAccessoryTexRelPath(int id) {
    final padded = id.clamp(1, 99999999).toString().padLeft(8, '0');
    return 'data/A000/avatarAccessory/avatarAccessory$padded/CHU_UI_Avatar_Tex_$padded.dds';
  }

  static String avatarAccessoryIconRelPath(int id) {
    final padded = id.clamp(1, 99999999).toString().padLeft(8, '0');
    return 'data/A000/avatarAccessory/avatarAccessory$padded/CHU_UI_Avatar_Icon_$padded.dds';
  }

  static String characterPortraitRelPath(int id, {int tier = 1}) {
    final safeId = id < 0 ? 0 : id;
    final folder = 'ddsImage${safeId.toString().padLeft(6, '0')}';
    final charNum = (safeId ~/ 10).toString().padLeft(4, '0');
    final varNum = (safeId % 10).toString().padLeft(2, '0');
    final t = tier.clamp(0, 2).toString().padLeft(2, '0');
    return 'data/A000/ddsImage/$folder/CHU_UI_Character_${charNum}_${varNum}_$t.dds';
  }

  static String stageRelPath(int id) {
    final folder = 'stage${id.clamp(1, 999999).toString().padLeft(6, '0')}';
    final img = id.clamp(1, 99999).toString().padLeft(5, '0');
    return 'data/A000/stage/$folder/CHU_UI_Stage_$img.dds';
  }

  static String frameRelPath(int id) {
    final padded = id.clamp(1, 99999999).toString().padLeft(8, '0');
    return 'data/A000/frame/frame$padded/CHU_UI_Frame_$padded.dds';
  }
}

/// 7-slot CHUNITHM Penguin paper-doll accessory configuration + facial expression.
class ArcadeAvatarLoadout {
  const ArcadeAvatarLoadout({
    this.wearId = defaultWearId,
    this.headId = defaultHeadId,
    this.faceId = defaultFaceId,
    this.skinId = defaultSkinId,
    this.itemId = defaultItemId,
    this.frontId = defaultFrontId,
    this.backId = defaultBackId,
    this.expressionIndex = 0,
  });

  static const int defaultWearId = 1100001;
  static const int defaultHeadId = 1200001;
  static const int defaultFaceId = 1300001;
  static const int defaultSkinId = 1400001;
  static const int defaultItemId = 1500001;
  static const int defaultFrontId = 1600001;
  static const int defaultBackId = 1700001;

  static const ArcadeAvatarLoadout standard = ArcadeAvatarLoadout();

  /// Category 1: WEAR (`516x436`). Null disables optional wear layer.
  final int? wearId;

  /// Category 2: HEAD (`400x300`).
  final int? headId;

  /// Category 3: FACE accessory (`232x208`).
  final int? faceId;

  /// Category 4: SKIN (`256x512` — body + feet).
  final int? skinId;

  /// Category 5: ITEM (`400x544` — left/right props).
  final int? itemId;

  /// Category 6: FRONT overlay (`520x400`).
  final int? frontId;

  /// Category 7: BACK backdrop (`544x588`).
  final int? backId;

  /// Expression cell index (`0..23` in 4x6 `CHU_UI_Common_Avatar_face_00.dds`).
  final int expressionIndex;

  int? idForCategory(ArcadeAvatarCategory category) {
    return switch (category) {
      ArcadeAvatarCategory.wear => wearId,
      ArcadeAvatarCategory.head => headId,
      ArcadeAvatarCategory.face => faceId,
      ArcadeAvatarCategory.skin => skinId,
      ArcadeAvatarCategory.item => itemId,
      ArcadeAvatarCategory.front => frontId,
      ArcadeAvatarCategory.back => backId,
      ArcadeAvatarCategory.unknown => null,
    };
  }

  ArcadeAvatarLoadout withCategory(ArcadeAvatarCategory category, int? id) {
    return switch (category) {
      ArcadeAvatarCategory.wear => ArcadeAvatarLoadout(
          wearId: id,
          headId: headId,
          faceId: faceId,
          skinId: skinId,
          itemId: itemId,
          frontId: frontId,
          backId: backId,
          expressionIndex: expressionIndex,
        ),
      ArcadeAvatarCategory.head => ArcadeAvatarLoadout(
          wearId: wearId,
          headId: id,
          faceId: faceId,
          skinId: skinId,
          itemId: itemId,
          frontId: frontId,
          backId: backId,
          expressionIndex: expressionIndex,
        ),
      ArcadeAvatarCategory.face => ArcadeAvatarLoadout(
          wearId: wearId,
          headId: headId,
          faceId: id,
          skinId: skinId,
          itemId: itemId,
          frontId: frontId,
          backId: backId,
          expressionIndex: expressionIndex,
        ),
      ArcadeAvatarCategory.skin => ArcadeAvatarLoadout(
          wearId: wearId,
          headId: headId,
          faceId: faceId,
          skinId: id ?? defaultSkinId,
          itemId: itemId,
          frontId: frontId,
          backId: backId,
          expressionIndex: expressionIndex,
        ),
      ArcadeAvatarCategory.item => ArcadeAvatarLoadout(
          wearId: wearId,
          headId: headId,
          faceId: faceId,
          skinId: skinId,
          itemId: id,
          frontId: frontId,
          backId: backId,
          expressionIndex: expressionIndex,
        ),
      ArcadeAvatarCategory.front => ArcadeAvatarLoadout(
          wearId: wearId,
          headId: headId,
          faceId: faceId,
          skinId: skinId,
          itemId: itemId,
          frontId: id,
          backId: backId,
          expressionIndex: expressionIndex,
        ),
      ArcadeAvatarCategory.back => ArcadeAvatarLoadout(
          wearId: wearId,
          headId: headId,
          faceId: faceId,
          skinId: skinId,
          itemId: itemId,
          frontId: frontId,
          backId: id,
          expressionIndex: expressionIndex,
        ),
      ArcadeAvatarCategory.unknown => this,
    };
  }

  ArcadeAvatarLoadout copyWith({
    int? wearId,
    int? headId,
    int? faceId,
    int? skinId,
    int? itemId,
    int? frontId,
    int? backId,
    int? expressionIndex,
  }) {
    return ArcadeAvatarLoadout(
      wearId: wearId ?? this.wearId,
      headId: headId ?? this.headId,
      faceId: faceId ?? this.faceId,
      skinId: skinId ?? this.skinId,
      itemId: itemId ?? this.itemId,
      frontId: frontId ?? this.frontId,
      backId: backId ?? this.backId,
      expressionIndex: (expressionIndex ?? this.expressionIndex).clamp(0, 23),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'wearId': wearId,
        'headId': headId,
        'faceId': faceId,
        'skinId': skinId,
        'itemId': itemId,
        'frontId': frontId,
        'backId': backId,
        'expressionIndex': expressionIndex,
      };

  factory ArcadeAvatarLoadout.fromJson(Map<String, dynamic> j) =>
      ArcadeAvatarLoadout(
        wearId: j['wearId'] as int? ?? defaultWearId,
        headId: j['headId'] as int? ?? defaultHeadId,
        faceId: j['faceId'] as int? ?? defaultFaceId,
        skinId: j['skinId'] as int? ?? defaultSkinId,
        itemId: j['itemId'] as int? ?? defaultItemId,
        frontId: j['frontId'] as int? ?? defaultFrontId,
        backId: j['backId'] as int? ?? defaultBackId,
        expressionIndex: ((j['expressionIndex'] ?? 0) as int).clamp(0, 23),
      );

  @override
  bool operator ==(Object other) {
    return other is ArcadeAvatarLoadout &&
        other.wearId == wearId &&
        other.headId == headId &&
        other.faceId == faceId &&
        other.skinId == skinId &&
        other.itemId == itemId &&
        other.frontId == frontId &&
        other.backId == backId &&
        other.expressionIndex == expressionIndex;
  }

  @override
  int get hashCode => Object.hash(
        wearId,
        headId,
        faceId,
        skinId,
        itemId,
        frontId,
        backId,
        expressionIndex,
      );
}

/// Resolves raw CHUNITHM `DDSImage.xml` identifiers (e.g. `chara0001_00`,
/// `ddsImage000010`) into real human-readable character names from
/// `data/A000/chara/charaXXXXXX/Chara.xml` (read-only, cached in memory).
class ArcadeCharacterNameResolver {
  ArcadeCharacterNameResolver._();

  static final Map<int, String> _cache = <int, String>{};
  static final RegExp _rawIdRe = RegExp(
    r'^(?:chara\d+_\d+|ddsimage\d+)$',
    caseSensitive: false,
  );
  static final RegExp _nameBlockRe = RegExp(
    r'<name>\s*<id>\d+</id>\s*<str>([^<]*)</str>',
    dotAll: true,
  );

  /// Returns true if [name] looks like an internal raw DDS filename/folder ID
  /// rather than a display name.
  static bool isRawCharacterId(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return true;
    return _rawIdRe.hasMatch(trimmed);
  }

  /// Resolves a readable character display name synchronously from cache or
  /// `A000/chara/charaXXXXXX/Chara.xml`, falling back cleanly when offline.
  static String resolveDisplayName({
    required int characterId,
    required String rawName,
    String? mateRoot,
  }) {
    if (!isRawCharacterId(rawName)) {
      return rawName.trim();
    }

    // Derive canonical chara ID: `chara0001_00` -> charaId 10, `id=10` -> 10.
    int lookupId = characterId;
    final m = RegExp(r'^chara(\d+)_(\d+)$', caseSensitive: false)
        .firstMatch(rawName.trim());
    if (m != null) {
      final base = int.tryParse(m.group(1)!) ?? 0;
      final variant = int.tryParse(m.group(2)!) ?? 0;
      lookupId = base * 10 + variant;
    }

    final cached = _cache[lookupId];
    if (cached != null && cached.isNotEmpty) return cached;

    final root = mateRoot ?? ArcadeA000Catalog.instance.mateRoot;
    if (root != null && root.isNotEmpty) {
      for (final candidateId in <int>[
        lookupId,
        (lookupId ~/ 10) * 10,
        characterId,
      ]) {
        if (candidateId < 0) continue;
        final folder = 'chara${candidateId.toString().padLeft(6, '0')}';
        final xmlFile = File(
          p.join(root, 'data', 'A000', 'chara', folder, 'Chara.xml'),
        );
        try {
          if (xmlFile.existsSync()) {
            final xml = xmlFile.readAsStringSync();
            final match = _nameBlockRe.firstMatch(xml);
            final parsed = match?.group(1)?.trim() ?? '';
            if (parsed.isNotEmpty) {
              _cache[lookupId] = parsed;
              return parsed;
            }
          }
        } catch (_) {}
      }
    }

    if (lookupId == 0) return 'CHUNI PENGUIN';
    final numLabel = (lookupId ~/ 10).toString().padLeft(4, '0');
    return 'CHARACTER #$numLabel';
  }
}

/// Complete cosmetic & UserBox loadout selection persisted alongside
/// `PlayerProfile` (without modifying `core_types/models.dart`).
class ArcadeLoadoutSelection {
  const ArcadeLoadoutSelection({
    this.characterId = 0,
    this.characterName = 'CHUNI PENGUIN',
    this.namePlateId = 1,
    this.trophyId = 0,
    this.trophyName = 'NEW COMER',
    this.trophyRareType = 0,
    this.stageId = defaultStageId,
    this.frameId = 4,
    this.avatar = ArcadeAvatarLoadout.standard,
    this.playerLevel = 1,
    this.classEmblem = 'CLASS V',
    this.teamTag = 'CHUNIMATE X-VERSE',
  });

  /// Default verified non-DUMMY authentic stage (`stage000011` = `CHUNITHM VERSE`,
  /// NEVER `stage099999` `"設定なし"` or `stage000000..stage000010` yellow `DUMMY`).
  static const int defaultStageId = 11;

  /// Verified real non-DUMMY `A000/stage` IDs (stages `0..10` incl. `stage000001`
  /// and 73 other legacy stages ship Sega's yellow `DUMMY / 960x450` placeholder).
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

  /// Returns `true` if [id] is Sega's blank `99999` stage or one of the 83
  /// audited yellow `DUMMY` placeholder stages.
  static bool isKnownDummyStageId(int id) {
    if (id <= 0 || id == 99999) return true;
    if (verifiedRealStageIds.contains(id)) return false;
    return id < 28000;
  }

  final int characterId;
  final String characterName;
  final int namePlateId;
  final int trophyId;
  final String trophyName;
  final int trophyRareType;
  final int stageId;
  final int frameId;
  final ArcadeAvatarLoadout avatar;
  final int playerLevel;
  final String classEmblem;
  final String teamTag;

  ArcadeLoadoutSelection copyWith({
    int? characterId,
    String? characterName,
    int? namePlateId,
    int? trophyId,
    String? trophyName,
    int? trophyRareType,
    int? stageId,
    int? frameId,
    ArcadeAvatarLoadout? avatar,
    int? playerLevel,
    String? classEmblem,
    String? teamTag,
  }) {
    return ArcadeLoadoutSelection(
      characterId: characterId ?? this.characterId,
      characterName: characterName ?? this.characterName,
      namePlateId: namePlateId ?? this.namePlateId,
      trophyId: trophyId ?? this.trophyId,
      trophyName: trophyName ?? this.trophyName,
      trophyRareType: trophyRareType ?? this.trophyRareType,
      stageId: stageId ?? this.stageId,
      frameId: frameId ?? this.frameId,
      avatar: avatar ?? this.avatar,
      playerLevel: playerLevel ?? this.playerLevel,
      classEmblem: classEmblem ?? this.classEmblem,
      teamTag: teamTag ?? this.teamTag,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'characterId': characterId,
        'characterName': characterName,
        'namePlateId': namePlateId,
        'trophyId': trophyId,
        'trophyName': trophyName,
        'trophyRareType': trophyRareType,
        'stageId': stageId,
        'frameId': frameId,
        'avatar': avatar.toJson(),
        'playerLevel': playerLevel,
        'classEmblem': classEmblem,
        'teamTag': teamTag,
      };

  factory ArcadeLoadoutSelection.fromJson(Map<String, dynamic> j) {
    final rawStageId = (j['stageId'] ?? defaultStageId) as int;
    final safeStageId =
        isKnownDummyStageId(rawStageId) ? defaultStageId : rawStageId;
    return ArcadeLoadoutSelection(
        characterId: (j['characterId'] ?? 0) as int,
        characterName: (j['characterName'] ?? 'CHUNI PENGUIN') as String,
        namePlateId: (j['namePlateId'] ?? 1) as int,
        trophyId: (j['trophyId'] ?? 0) as int,
        trophyName: (j['trophyName'] ?? 'NEW COMER') as String,
        trophyRareType: (j['trophyRareType'] ?? 0) as int,
        stageId: safeStageId,
        frameId: (j['frameId'] ?? 4) as int,
        avatar: j['avatar'] is Map<String, dynamic>
            ? ArcadeAvatarLoadout.fromJson(j['avatar'] as Map<String, dynamic>)
            : ArcadeAvatarLoadout.standard,
        playerLevel: (j['playerLevel'] ?? 1) as int,
        classEmblem: (j['classEmblem'] ?? 'CLASS V') as String,
        teamTag: (j['teamTag'] ?? 'CHUNIMATE X-VERSE') as String,
      );
  }

  @override
  bool operator ==(Object other) {
    return other is ArcadeLoadoutSelection &&
        other.characterId == characterId &&
        other.characterName == characterName &&
        other.namePlateId == namePlateId &&
        other.trophyId == trophyId &&
        other.trophyName == trophyName &&
        other.trophyRareType == trophyRareType &&
        other.stageId == stageId &&
        other.frameId == frameId &&
        other.avatar == avatar &&
        other.playerLevel == playerLevel &&
        other.classEmblem == classEmblem &&
        other.teamTag == teamTag;
  }

  @override
  int get hashCode => Object.hash(
        characterId,
        characterName,
        namePlateId,
        trophyId,
        trophyName,
        trophyRareType,
        stageId,
        frameId,
        avatar,
        playerLevel,
        classEmblem,
        teamTag,
      );
}
