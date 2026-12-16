import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import '../../core_types/models.dart';
import 'arcade_loadout_models.dart';
import 'arcade_penguin_avatar.dart';

/// Reusable authentic CHUNITHM X-VERSE Player Nameplate card displaying:
/// - Real `A000/namePlate/*.dds` (`576x228`) backdrop
/// - Team / mode header ribbon (`CHU_UI_TeamEmblem_00_v14.dds`)
/// - Trophy rarity ribbon (`CHU_UI_title_rank_00_v10.dds`) + trophy title text
/// - Player Level (`LV.` + bitmap digits from `CHU_UI_Common_01_v11.dds`) & Class pill
/// - Player Name in bold arcade outlined typography
/// - Tiered Rating Badge (`CHU_UI_Common_rating_00_v13.dds` + 7-tier bitmap digits
///   from `CHU_UI_Common_01_v11.dds`)
class ArcadeNamePlateCard extends StatelessWidget {
  const ArcadeNamePlateCard({
    super.key,
    required this.profile,
    required this.loadout,
    this.atlas,
    this.catalog,
    this.width,
    this.height,
    this.showMiniCharacterIcon = false,
  });

  /// Authentic `A000/namePlate/*.dds` dimensions (`576 x 228`, ratio `~2.526 : 1`).
  static const double canonicalWidth = 576.0;
  static const double canonicalHeight = 228.0;
  static const double canonicalAspectRatio = canonicalWidth / canonicalHeight;

  final PlayerProfile profile;
  final ArcadeLoadoutSelection loadout;
  final ArcadeTextureAtlas? atlas;
  final ArcadeA000Catalog? catalog;
  final double? width;
  final double? height;
  final bool showMiniCharacterIcon;

  String _resolveNamePlatePath() {
    final cat = catalog ?? ArcadeA000Catalog.instance;
    final found = cat.findNamePlate(loadout.namePlateId);
    if (found != null) return found.ddsRelPath;
    return ArcadeHeaderPresets.namePlateRelPath(loadout.namePlateId);
  }

  String _resolveCharacterIconPath() {
    final cat = catalog ?? ArcadeA000Catalog.instance;
    final found = cat.findCharacter(profile.characterId) ??
        cat.findCharacter(loadout.characterId);
    if (found != null) {
      return found.iconDdsRelPath ??
          found.bustDdsRelPath ??
          found.fullDdsRelPath;
    }
    return ArcadeHeaderPresets.characterPortraitRelPath(
      profile.characterId,
      tier: 2,
    );
  }

  ({String name, int rareType}) _resolveTrophy() {
    final cat = catalog ?? ArcadeA000Catalog.instance;
    final found = cat.findTrophy(loadout.trophyId);
    if (found != null) {
      return (name: found.name, rareType: found.rareType);
    }
    return (name: loadout.trophyName, rareType: loadout.trophyRareType);
  }

  @override
  Widget build(BuildContext context) {
    final effectiveAtlas = atlas ?? ArcadeTextureAtlas.instance;
    final ratingTier = ArcadeRatingTier.forRating(profile.totalRating);
    final ratingText = profile.totalRating.toStringAsFixed(2);
    final trophy = _resolveTrophy();
    final levelNum = math.max(1, loadout.playerLevel + (profile.playCount ~/ 3));

    final plateCanvas = FittedBox(
      fit: BoxFit.contain,
      alignment: Alignment.center,
      child: SizedBox(
        width: canonicalWidth,
        height: canonicalHeight,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10.0),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              // Real 576x228 A000 NamePlate DDS (or bright X-VERSE fallback).
              ArcadeSprite(
                atlas: effectiveAtlas,
                textureKey: _resolveNamePlatePath(),
                fit: BoxFit.cover,
                fallback: _NamePlateFallbackBackdrop(tier: ratingTier),
              ),
              // Crisp sunlit specular bevel border around nameplate.
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10.0),
                  border: Border.all(
                    color: ArcadeXversePalette.xverseWhite,
                    width: 2.5,
                  ),
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      Color(0x2AFFFFFF),
                      Color(0x00FFFFFF),
                      Color(0x200F1B33),
                    ],
                  ),
                ),
              ),

              // Top Team / Mode Strip (`CHU_UI_TeamEmblem_00_v14.dds`).
              Positioned(
                left: 16,
                top: 10,
                width: showMiniCharacterIcon ? 430 : 544,
                height: 32,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    ArcadeSprite(
                      atlas: effectiveAtlas,
                      textureKey: ArcadeHeaderPresets.teamEmblemSheet,
                      crop: ArcadeHeaderPresets.teamEmblemCrop,
                      fit: BoxFit.fill,
                      fallback: const ArcadeParallelogramStrip(
                        skewOffset: 10,
                        color: ArcadeXversePalette.xverseWhite,
                        borderColor: ArcadeXversePalette.xverseCyan,
                        borderWidth: 1.5,
                        padding: EdgeInsets.zero,
                        child: SizedBox.shrink(),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: ArcadeXversePalette.xverseCyan,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              loadout.teamTag,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: ArcadeXversePalette.xverseInk,
                                fontSize: 14,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.0,
                              ),
                            ),
                          ),
                          Text(
                            loadout.classEmblem,
                            style: const TextStyle(
                              color: Color(0xFF0284C7),
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Trophy Honor Ribbon (`CHU_UI_title_rank_00_v10.dds`).
              Positioned(
                left: 16,
                top: 48,
                width: showMiniCharacterIcon ? 430 : 544,
                height: 46,
                child: _TrophyRibbonBar(
                  atlas: effectiveAtlas,
                  title: trophy.name,
                  rareType: trophy.rareType,
                ),
              ),

              // Player Level (`LV.` + bitmap digits) + Player Name plate.
              Positioned(
                left: 16,
                top: 102,
                width: showMiniCharacterIcon ? 430 : 544,
                height: 52,
                child: ArcadeSlantedPlate(
                  skewOffset: 12,
                  chamfer: 5,
                  backgroundColor: const Color(0xF2FFFFFF),
                  borderColor: ArcadeXversePalette.xverseNavyOutline,
                  accentColor: ArcadeXversePalette.xverseYellow,
                  accentWidth: 6,
                  borderWidth: 2.0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 4,
                  ),
                  shadowColor: const Color(0x220F1B33),
                  child: Row(
                    children: <Widget>[
                      // LV. sprite + bitmap digits
                      SizedBox(
                        width: 34,
                        height: 28,
                        child: ArcadeSprite(
                          atlas: effectiveAtlas,
                          textureKey: ArcadeAtlasPresets.commonUiFrame,
                          crop: ArcadeHeaderPresets.levelPrefixCrop,
                          fit: BoxFit.contain,
                          fallback: const Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'LV.',
                              style: TextStyle(
                                color: ArcadeXversePalette.xverseInk,
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      ArcadeBitmapNumberText(
                        value: '$levelNum',
                        fontSpec: ArcadeHeaderPresets.playerLevelFontSpec(),
                        atlas: effectiveAtlas,
                        textureKey: ArcadeAtlasPresets.commonUiFrame,
                        digitHeight: 28,
                        alignment: TextAlign.left,
                        fallbackColor: ArcadeXversePalette.xverseInk,
                        fallbackOutlineColor: ArcadeXversePalette.xverseWhite,
                      ),
                      const SizedBox(width: 14),
                      Container(
                        width: 2,
                        height: 28,
                        color: const Color(0x440F1B33),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ArcadeOutlinedText(
                          profile.displayName,
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                          fillColor: ArcadeXversePalette.xverseInk,
                          outlineColor: ArcadeXversePalette.xverseWhite,
                          outlineWidth: 3.4,
                          letterSpacing: 0.7,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Bottom-Left Tiered Rating Badge (`CHU_UI_Common_rating_00_v13.dds`
              // + 7-tier bitmap digits from `CHU_UI_Common_01_v11.dds`).
              Positioned(
                left: 16,
                bottom: 10,
                width: 268,
                height: 54,
                child: _TieredRatingBadge(
                  atlas: effectiveAtlas,
                  tier: ratingTier,
                  ratingText: ratingText,
                ),
              ),

              // Play-mode & Play-count pill next to Rating Badge.
              if (!showMiniCharacterIcon)
                Positioned(
                  right: 16,
                  bottom: 14,
                  height: 44,
                  child: ArcadeParallelogramStrip(
                    skewOffset: 12,
                    color: const Color(0xF0FFFFFF),
                    borderColor: ArcadeXversePalette.xverseCyan,
                    borderWidth: 2.0,
                    showStripes: false,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          profile.playMode == PlayMode.freePlayAllSongs
                              ? 'FREE PLAY'
                              : 'CAREER',
                          style: const TextStyle(
                            color: Color(0xFF0284C7),
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'PLAYS ${profile.playCount}',
                          style: const TextStyle(
                            color: ArcadeXversePalette.xverseInk,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // Optional inline mini character icon (`*_02.dds`).
              if (showMiniCharacterIcon)
                Positioned(
                  right: 14,
                  bottom: 14,
                  width: 108,
                  height: 108,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      ArcadeSprite(
                        atlas: effectiveAtlas,
                        textureKey: ArcadeAtlasPresets.commonUiFrame,
                        crop: ArcadeHeaderPresets.characterIconFrameCrop,
                        fit: BoxFit.fill,
                        fallback: DecoratedBox(
                          decoration: BoxDecoration(
                            color: ArcadeXversePalette.xverseOffWhite,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: ArcadeXversePalette.xverseYellow,
                              width: 3,
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(5),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: ArcadeSprite(
                            atlas: effectiveAtlas,
                            textureKey: _resolveCharacterIconPath(),
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    if (width != null && height != null) {
      return SizedBox(width: width, height: height, child: plateCanvas);
    }
    if (width != null) {
      return SizedBox(
        width: width,
        height: width! / canonicalAspectRatio,
        child: plateCanvas,
      );
    }
    if (height != null) {
      return SizedBox(
        width: height! * canonicalAspectRatio,
        height: height,
        child: plateCanvas,
      );
    }
    return AspectRatio(
      aspectRatio: canonicalAspectRatio,
      child: plateCanvas,
    );
  }
}

class _NamePlateFallbackBackdrop extends StatelessWidget {
  const _NamePlateFallbackBackdrop({required this.tier});

  final ArcadeRatingTier tier;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _NamePlateFallbackPainter(accent: tier.fallbackGradient.last),
    );
  }
}

class _NamePlateFallbackPainter extends CustomPainter {
  const _NamePlateFallbackPainter({required this.accent});

  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFFFFFCE0),
            Color(0xFFFFFFFF),
            Color(0xFFDFF6FF),
          ],
        ).createShader(rect),
    );
    // Diagonal X-VERSE prism bands
    final band1 = Path()
      ..moveTo(size.width * 0.58, 0)
      ..lineTo(size.width * 0.78, 0)
      ..lineTo(size.width * 0.64, size.height)
      ..lineTo(size.width * 0.44, size.height)
      ..close();
    canvas.drawPath(
      band1,
      Paint()..color = ArcadeXversePalette.xverseYellow.withValues(alpha: 0.45),
    );
    final band2 = Path()
      ..moveTo(size.width * 0.78, 0)
      ..lineTo(size.width * 0.90, 0)
      ..lineTo(size.width * 0.76, size.height)
      ..lineTo(size.width * 0.64, size.height)
      ..close();
    canvas.drawPath(
      band2,
      Paint()..color = accent.withValues(alpha: 0.25),
    );
  }

  @override
  bool shouldRepaint(covariant _NamePlateFallbackPainter oldDelegate) =>
      oldDelegate.accent != accent;
}

class _TrophyRibbonBar extends StatelessWidget {
  const _TrophyRibbonBar({
    required this.atlas,
    required this.title,
    required this.rareType,
  });

  final ArcadeTextureAtlas atlas;
  final String title;
  final int rareType;

  @override
  Widget build(BuildContext context) {
    final rarity = ArcadeTrophyRarity.fromRaw(rareType);
    final accent = Color(rarity.accentColorValue);
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ArcadeSprite(
          atlas: atlas,
          textureKey: ArcadeHeaderPresets.trophyRankSheet,
          crop: ArcadeHeaderPresets.trophyRarityCrop(rareType),
          fit: BoxFit.fill,
          fallback: ArcadeParallelogramStrip(
            skewOffset: 12,
            gradient: LinearGradient(
              colors: <Color>[
                Color.lerp(accent, ArcadeXversePalette.xverseWhite, 0.45)!,
                ArcadeXversePalette.xverseWhite,
                Color.lerp(accent, ArcadeXversePalette.xverseWhite, 0.35)!,
              ],
            ),
            borderColor: ArcadeXversePalette.xverseNavyOutline,
            borderWidth: 1.6,
            padding: EdgeInsets.zero,
            child: const SizedBox.shrink(),
          ),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: ArcadeOutlinedText(
              title,
              fontSize: 18,
              fontWeight: FontWeight.w900,
              fillColor: ArcadeXversePalette.xverseInk,
              outlineColor: ArcadeXversePalette.xverseWhite,
              outlineWidth: 3.6,
              textAlign: TextAlign.center,
              letterSpacing: 0.6,
            ),
          ),
        ),
      ],
    );
  }
}

class _TieredRatingBadge extends StatelessWidget {
  const _TieredRatingBadge({
    required this.atlas,
    required this.tier,
    required this.ratingText,
  });

  final ArcadeTextureAtlas atlas;
  final ArcadeRatingTier tier;
  final String ratingText;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ArcadeSprite(
          atlas: atlas,
          textureKey: ArcadeAtlasPresets.ratingBadges,
          crop: ArcadeHeaderPresets.ratingPlateForTier(tier),
          fit: BoxFit.fill,
          fallback: ArcadeSlantedPlate(
            skewOffset: 10,
            chamfer: 4,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: tier.fallbackGradient,
            ),
            borderColor: ArcadeXversePalette.xverseNavyOutline,
            accentColor: ArcadeXversePalette.xverseWhite,
            accentWidth: 4,
            borderWidth: 2,
            padding: EdgeInsets.zero,
            shadowColor: const Color(0x280F1B33),
            child: const SizedBox.shrink(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              // Authentic `RATING` bitmap label crop from `CHU_UI_Common_01_v11.dds`
              SizedBox(
                width: 78,
                height: 28,
                child: ArcadeSprite(
                  atlas: atlas,
                  textureKey: ArcadeAtlasPresets.commonUiFrame,
                  crop: ArcadeHeaderPresets.headerRatingLabelCrop(tier),
                  tint: tier.tintColor,
                  fit: BoxFit.contain,
                  fallback: const Align(
                    alignment: Alignment.centerLeft,
                    child: ArcadeOutlinedText(
                      'RATING',
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      fillColor: ArcadeXversePalette.xverseWhite,
                      outlineColor: ArcadeXversePalette.xverseNavyOutline,
                      outlineWidth: 3.2,
                    ),
                  ),
                ),
              ),
              // 7-tier authentic bitmap Rating digits (`CHU_UI_Common_01_v11.dds`)
              ArcadeBitmapNumberText(
                value: ratingText,
                fontSpec: ArcadeHeaderPresets.headerRatingFontSpec(tier),
                atlas: atlas,
                textureKey: ArcadeAtlasPresets.commonUiFrame,
                digitHeight: 34,
                alignment: TextAlign.right,
                tintColor: tier.tintColor,
                fallbackColor: ArcadeXversePalette.xverseWhite,
                fallbackOutlineColor: ArcadeXversePalette.xverseNavyOutline,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Persistent CHUNITHM X-VERSE Arcade Player Header Bar (~165px height on
/// 1920x1080, responsively scaled to any viewport width/aspect ratio).
///
/// Mounted across Song Select, UserBox, and Result screens:
/// - **Left**: Active Character Portrait Frame (`A000/ddsImage/*_01.dds` / `*_02.dds`)
///   + character name plate.
/// - **Center-Left**: Real `A000/namePlate/*.dds` with Trophy ribbon, Player Name,
///   Level/Class, and 7-tier bitmap Rating Badge (`CHU_UI_Common_rating_00_v13.dds`
///   + `CHU_UI_Common_01_v11.dds`).
/// - **Center-Right**: Screen Title Marquee (`CHU_UI_Time_title_00_v11.dds`) +
///   Track counter (`TRACK 1/3` via `CHU_UI_Time_00_v10.dds`).
/// - **Right**: Live `ArcadePenguinAvatar` paper-doll + animated bitmap Countdown
///   Timer (`CHU_UI_Time_00_v10.dds` or `∞` in Free Play) + UserBox tap trigger.
class ArcadePlayerHeaderBar extends StatefulWidget {
  const ArcadePlayerHeaderBar({
    super.key,
    required this.profile,
    this.loadout = const ArcadeLoadoutSelection(),
    this.screenKind = ArcadeHeaderScreenKind.musicSelect,
    this.currentTrack = 1,
    this.maxTracks = 3,
    this.remainingSeconds,
    this.isFreePlayInfinite = false,
    this.onOpenUserBox,
    this.atlas,
    this.catalog,
    this.height,
    this.animate = true,
  });

  /// Canonical 1080p header bar dimensions (`1920 x 165`).
  static const double canonicalWidth = 1920.0;
  static const double canonicalHeight = 165.0;

  final PlayerProfile profile;
  final ArcadeLoadoutSelection loadout;
  final ArcadeHeaderScreenKind screenKind;
  final int currentTrack;
  final int maxTracks;

  /// Countdown seconds (`0..99`). When `null` or [isFreePlayInfinite] is true,
  /// displays the authentic `C_infinity` (`∞`) sprite.
  final int? remainingSeconds;
  final bool isFreePlayInfinite;
  final VoidCallback? onOpenUserBox;
  final ArcadeTextureAtlas? atlas;
  final ArcadeA000Catalog? catalog;

  /// Optional explicit rendered height. When `null`, scales proportionally from
  /// `165px` at `1920px` width.
  final double? height;

  /// Enables Penguin idle bounce & critical timer pulse animations.
  final bool animate;

  @override
  State<ArcadePlayerHeaderBar> createState() => _ArcadePlayerHeaderBarState();
}

class _ArcadePlayerHeaderBarState extends State<ArcadePlayerHeaderBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant ArcadePlayerHeaderBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate ||
        oldWidget.remainingSeconds != widget.remainingSeconds ||
        oldWidget.isFreePlayInfinite != widget.isFreePlayInfinite) {
      _syncPulse();
    }
  }

  bool get _isCriticalTimer =>
      !widget.isFreePlayInfinite &&
      widget.remainingSeconds != null &&
      widget.remainingSeconds! <= 9;

  void _syncPulse() {
    if (widget.animate && _isCriticalTimer) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat();
      }
    } else {
      _pulseController.stop();
      _pulseController.value = 0.0;
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  String _resolveCharacterBustPath() {
    final cat = widget.catalog ?? ArcadeA000Catalog.instance;
    final found = cat.findCharacter(widget.profile.characterId) ??
        cat.findCharacter(widget.loadout.characterId);
    if (found != null) {
      return found.bustDdsRelPath ??
          found.iconDdsRelPath ??
          found.fullDdsRelPath;
    }
    return ArcadeHeaderPresets.characterPortraitRelPath(
      widget.profile.characterId,
      tier: 1,
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveAtlas = widget.atlas ?? ArcadeTextureAtlas.instance;
    final effectiveCatalog = widget.catalog ?? ArcadeA000Catalog.instance;

    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : ArcadePlayerHeaderBar.canonicalWidth;
        final computedH = widget.height ??
            (availW *
                    (ArcadePlayerHeaderBar.canonicalHeight /
                        ArcadePlayerHeaderBar.canonicalWidth))
                .clamp(68.0, 210.0);

        return SizedBox(
          width: availW,
          height: computedH,
          child: CustomPaint(
            painter: const _HeaderChromeBackdropPainter(),
            child: FittedBox(
              fit: BoxFit.contain,
              alignment: Alignment.center,
              child: SizedBox(
                width: ArcadePlayerHeaderBar.canonicalWidth,
                height: ArcadePlayerHeaderBar.canonicalHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      // LEFT: Active Character Portrait Frame (`*_01.dds` / `*_02.dds`)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onOpenUserBox,
                        child: _CharacterPortraitFrame(
                          atlas: effectiveAtlas,
                          texturePath: _resolveCharacterBustPath(),
                          characterName: ArcadeCharacterNameResolver
                              .resolveDisplayName(
                            characterId: widget.profile.characterId,
                            rawName: widget.profile.characterName.isNotEmpty
                                ? widget.profile.characterName
                                : widget.loadout.characterName,
                            mateRoot: effectiveCatalog.mateRoot,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),

                      // CENTER-LEFT: Authentic 576x228 NamePlate + Trophy + Rating
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onOpenUserBox,
                        child: ArcadeNamePlateCard(
                          profile: widget.profile,
                          loadout: widget.loadout,
                          atlas: effectiveAtlas,
                          catalog: effectiveCatalog,
                          height: 150,
                        ),
                      ),
                      const SizedBox(width: 18),

                      // CENTER-RIGHT: Screen Title Marquee + Track Counter
                      Expanded(
                        child: _ScreenTitleAndTrackCluster(
                          atlas: effectiveAtlas,
                          screenKind: widget.screenKind,
                          currentTrack: widget.currentTrack,
                          maxTracks: widget.maxTracks,
                        ),
                      ),
                      const SizedBox(width: 16),

                      // RIGHT: Countdown Timer + Live Penguin Avatar + UserBox Trigger
                      _RightTimerAndAvatarCluster(
                        atlas: effectiveAtlas,
                        catalog: effectiveCatalog,
                        loadout: widget.loadout,
                        remainingSeconds: widget.remainingSeconds,
                        isFreePlayInfinite: widget.isFreePlayInfinite ||
                            widget.remainingSeconds == null,
                        pulseAnimation: _pulseController,
                        animate: widget.animate,
                        onOpenUserBox: widget.onOpenUserBox,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HeaderChromeBackdropPainter extends CustomPainter {
  const _HeaderChromeBackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Bright sunlit X-VERSE translucent metallic white/yellow top belt.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0xF5FFFFFF),
            Color(0xEBFFFCE6),
            Color(0xE0E8F9FF),
          ],
        ).createShader(rect),
    );

    // Top X-VERSE signature yellow mechanical stripe
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, math.max(3.0, size.height * 0.04)),
      Paint()..color = ArcadeXversePalette.xverseYellow,
    );

    // Diagonal light-beam geometric shards
    final shardPaint = Paint()
      ..color = ArcadeXversePalette.xverseCyan.withValues(alpha: 0.14);
    for (final frac in const <double>[0.42, 0.56, 0.78]) {
      final x = size.width * frac;
      final p = Path()
        ..moveTo(x, 0)
        ..lineTo(x + size.height * 0.45, 0)
        ..lineTo(x + size.height * 0.12, size.height)
        ..lineTo(x - size.height * 0.33, size.height)
        ..close();
      canvas.drawPath(p, shardPaint);
    }

    // Bottom crisp cyan + navy trim rail
    final railH = math.max(2.5, size.height * 0.03);
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - railH * 2, size.width, railH),
      Paint()..color = ArcadeXversePalette.xverseCyan,
    );
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - railH, size.width, railH),
      Paint()..color = ArcadeXversePalette.xverseNavyOutline,
    );
  }

  @override
  bool shouldRepaint(covariant _HeaderChromeBackdropPainter oldDelegate) =>
      false;
}

class _CharacterPortraitFrame extends StatelessWidget {
  const _CharacterPortraitFrame({
    required this.atlas,
    required this.texturePath,
    required this.characterName,
  });

  final ArcadeTextureAtlas atlas;
  final String texturePath;
  final String characterName;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 196,
      height: 150,
      child: ArcadeSlantedPlate(
        skewOffset: 14,
        chamfer: 8,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFFFFFFFF),
            Color(0xFFE0F7FF),
          ],
        ),
        borderColor: ArcadeXversePalette.xverseCyan,
        accentColor: ArcadeXversePalette.xverseYellow,
        accentWidth: 7,
        borderWidth: 3.0,
        padding: const EdgeInsets.fromLTRB(12, 5, 12, 5),
        child: Column(
          children: <Widget>[
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[
                            Color(0xFFFFF6B3),
                            Color(0xFFB3EEFF),
                          ],
                        ),
                      ),
                    ),
                    ArcadeSprite(
                      atlas: atlas,
                      textureKey: texturePath,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      fallback: Center(
                        child: ArcadeOutlinedText(
                          characterName.isNotEmpty
                              ? characterName.substring(0, 1).toUpperCase()
                              : 'C',
                          fontSize: 44,
                          fillColor: ArcadeXversePalette.xverseYellow,
                          outlineColor: ArcadeXversePalette.xverseNavyOutline,
                          outlineWidth: 5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            ArcadeParallelogramStrip(
              skewOffset: 8,
              color: ArcadeXversePalette.xverseYellow,
              borderColor: ArcadeXversePalette.xverseNavyOutline,
              borderWidth: 1.5,
              showStripes: false,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              height: 24,
              child: Center(
                child: Text(
                  characterName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: ArcadeXversePalette.xverseInk,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScreenTitleAndTrackCluster extends StatelessWidget {
  const _ScreenTitleAndTrackCluster({
    required this.atlas,
    required this.screenKind,
    required this.currentTrack,
    required this.maxTracks,
  });

  final ArcadeTextureAtlas atlas;
  final ArcadeHeaderScreenKind screenKind;
  final int currentTrack;
  final int maxTracks;

  @override
  Widget build(BuildContext context) {
    final trackFont = ArcadeHeaderPresets.trackNumberFontSpec();
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        // Top accent trim (`CHU_UI_Time_title_00_v11.dds` white mask tinted X-VERSE yellow/cyan)
        SizedBox(
          width: 470,
          height: 18,
          child: ArcadeSprite(
            atlas: atlas,
            textureKey: ArcadeHeaderPresets.timeTitleSheet,
            crop: ArcadeHeaderPresets.titleTopAccentCrop,
            tint: ArcadeXversePalette.xverseCyan,
            fit: BoxFit.contain,
            fallback: const ArcadeParallelogramStrip(
              skewOffset: 10,
              color: ArcadeXversePalette.xverseYellow,
              borderColor: ArcadeXversePalette.xverseNavyOutline,
              borderWidth: 1.2,
              padding: EdgeInsets.zero,
              child: Center(
                child: Text(
                  'CHUNITHM X-VERSE // VER 2.50',
                  style: TextStyle(
                    color: ArcadeXversePalette.xverseInk,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.8,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),

        // Main Screen Title Header Plate (`CHU_UI_Time_title_00_v11.dds` verified
        // sprite when available, or crisp bold white arcade title + subtitle
        // matched to X-VERSE cabinet styling so it is 100% bold & unmistakable).
        ArcadeSlantedPlate(
          width: 506,
          height: 72,
          skewOffset: 18,
          chamfer: 8,
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              Color(0xFF00A8E8),
              Color(0xFF0284C7),
              Color(0xFF1D4ED8),
            ],
          ),
          borderColor: ArcadeXversePalette.xverseNavyOutline,
          accentColor: ArcadeXversePalette.xverseYellow,
          accentWidth: 9,
          borderWidth: 2.5,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 3),
          child: Center(
            child: screenKind.titlePlateCrop != null
                ? ArcadeSprite(
                    atlas: atlas,
                    textureKey: ArcadeHeaderPresets.timeTitleSheet,
                    crop: screenKind.titlePlateCrop,
                    width: 452,
                    height: 58,
                    tint: ArcadeXversePalette.xverseWhite,
                    fit: BoxFit.contain,
                    fallback: _ArcadeTitleMarqueeLabel(screenKind: screenKind),
                  )
                : _ArcadeTitleMarqueeLabel(screenKind: screenKind),
          ),
        ),
        const SizedBox(height: 5),

        // Track Counter (`TRACK 1/3` using `CHU_UI_Time_00_v10.dds` white-mask sprites
        // tinted to authentic CHUNITHM navy pill + yellow TRACK + crisp white digits).
        SizedBox(
          width: 248,
          height: 36,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              Positioned.fill(
                child: ArcadeSprite(
                  atlas: atlas,
                  textureKey: ArcadeAtlasPresets.timerSheet,
                  crop: ArcadeHeaderPresets.trackBaseCrop,
                  tint: ArcadeXversePalette.xverseNavyOutline,
                  fit: BoxFit.fill,
                  fallback: const ArcadeParallelogramStrip(
                    skewOffset: 12,
                    color: ArcadeXversePalette.xverseNavyOutline,
                    borderColor: ArcadeXversePalette.xverseCyan,
                    borderWidth: 2,
                    showStripes: false,
                    padding: EdgeInsets.zero,
                    child: SizedBox.shrink(),
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  SizedBox(
                    width: 108,
                    height: 24,
                    child: ArcadeSprite(
                      atlas: atlas,
                      textureKey: ArcadeAtlasPresets.timerSheet,
                      crop: ArcadeHeaderPresets.trackFontCrop,
                      tint: ArcadeXversePalette.xverseYellow,
                      fit: BoxFit.contain,
                      fallback: const Center(
                        child: Text(
                          'TRACK',
                          style: TextStyle(
                            color: ArcadeXversePalette.xverseYellow,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.6,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ArcadeBitmapNumberText(
                    value: '$currentTrack',
                    fontSpec: trackFont,
                    atlas: atlas,
                    textureKey: ArcadeAtlasPresets.timerSheet,
                    digitHeight: 24,
                    tintColor: ArcadeXversePalette.xverseWhite,
                    fallbackColor: ArcadeXversePalette.xverseWhite,
                    fallbackOutlineColor: ArcadeXversePalette.xverseNavyOutline,
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      '/',
                      style: TextStyle(
                        color: ArcadeXversePalette.xverseCyan,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  ArcadeBitmapNumberText(
                    value: '$maxTracks',
                    fontSpec: trackFont,
                    atlas: atlas,
                    textureKey: ArcadeAtlasPresets.timerSheet,
                    digitHeight: 22,
                    tintColor: const Color(0xFFBAE6FD),
                    fallbackColor: const Color(0xFFBAE6FD),
                    fallbackOutlineColor: ArcadeXversePalette.xverseNavyOutline,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ArcadeTitleMarqueeLabel extends StatelessWidget {
  const _ArcadeTitleMarqueeLabel({required this.screenKind});

  final ArcadeHeaderScreenKind screenKind;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ArcadeOutlinedText(
          screenKind.displayTitle,
          fontSize: 33,
          fontWeight: FontWeight.w900,
          fillColor: ArcadeXversePalette.xverseWhite,
          outlineColor: ArcadeXversePalette.xverseNavyOutline,
          outlineWidth: 5.0,
          letterSpacing: 3.2,
          textAlign: TextAlign.center,
          shadows: const <Shadow>[
            Shadow(
              color: Color(0x8800E5FF),
              blurRadius: 10,
            ),
          ],
        ),
        const SizedBox(height: 1),
        Text(
          screenKind.subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: ArcadeXversePalette.xverseYellow,
            fontSize: 12,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.8,
          ),
        ),
      ],
    );
  }
}

class _RightTimerAndAvatarCluster extends StatelessWidget {
  const _RightTimerAndAvatarCluster({
    required this.atlas,
    required this.catalog,
    required this.loadout,
    required this.remainingSeconds,
    required this.isFreePlayInfinite,
    required this.pulseAnimation,
    required this.animate,
    this.onOpenUserBox,
  });

  final ArcadeTextureAtlas atlas;
  final ArcadeA000Catalog catalog;
  final ArcadeLoadoutSelection loadout;
  final int? remainingSeconds;
  final bool isFreePlayInfinite;
  final Animation<double> pulseAnimation;
  final bool animate;
  final VoidCallback? onOpenUserBox;

  @override
  Widget build(BuildContext context) {
    final secs = (remainingSeconds ?? 99).clamp(0, 99);
    // `CHU_UI_Time_00_v10.dds` digits & infinity glyph are pure white alpha-masks
    // meant to be vertex-tinted in Surfride. Tint with high-contrast X-VERSE ink /
    // urgency colors so they pop sharply on the sunlit yellow/white timer plate!
    final Color timerTint;
    if (isFreePlayInfinite) {
      timerTint = const Color(0xFF0284C7);
    } else if (secs > 15) {
      timerTint = ArcadeXversePalette.xverseNavyOutline;
    } else if (secs >= 10) {
      timerTint = const Color(0xFFD97706);
    } else {
      timerTint = const Color(0xFFE11D48);
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        // Countdown Timer (`CHU_UI_Time_00_v10.dds` 72x94 or `∞`)
        SizedBox(
          width: 176,
          height: 146,
          child: ArcadeSlantedPlate(
            skewOffset: 12,
            chamfer: 6,
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[Color(0xFFFFFFFF), Color(0xFFFFF5B3)],
            ),
            borderColor: ArcadeXversePalette.xverseNavyOutline,
            accentColor: ArcadeXversePalette.xverseYellow,
            accentWidth: 6,
            borderWidth: 2.4,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                SizedBox(
                  width: 136,
                  height: 26,
                  child: ArcadeSprite(
                    atlas: atlas,
                    textureKey: ArcadeHeaderPresets.timeTitleSheet,
                    crop: ArcadeHeaderPresets.timeHeaderCrop,
                    tint: const Color(0xFF0284C7),
                    fit: BoxFit.contain,
                    fallback: const Center(
                      child: Text(
                        'TIME',
                        style: TextStyle(
                          color: Color(0xFF0284C7),
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 2.4,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Expanded(
                  child: Center(
                    child: isFreePlayInfinite
                        ? ArcadeSprite(
                            atlas: atlas,
                            textureKey: ArcadeAtlasPresets.timerSheet,
                            crop: ArcadeAtlasPresets.timerInfinityRect,
                            tint: timerTint,
                            width: 118,
                            height: 66,
                            fit: BoxFit.contain,
                            fallback: const ArcadeOutlinedText(
                              '∞',
                              fontSize: 58,
                              fontWeight: FontWeight.w900,
                              fillColor: Color(0xFF0284C7),
                              outlineColor:
                                  ArcadeXversePalette.xverseNavyOutline,
                              outlineWidth: 5.0,
                              textAlign: TextAlign.center,
                            ),
                          )
                        : AnimatedBuilder(
                            animation: pulseAnimation,
                            builder: (context, child) {
                              final critical = secs <= 9 && animate;
                              final pulse = critical
                                  ? 1.0 +
                                      0.12 *
                                          (1.0 - pulseAnimation.value)
                                  : 1.0;
                              return Transform.scale(
                                scale: pulse,
                                child: child,
                              );
                            },
                            child: ArcadeBitmapNumberText.timer(
                              seconds: secs,
                              atlas: atlas,
                              digitHeight: 74,
                              tintColor: timerTint,
                              glowColor: secs <= 9
                                  ? const Color(0x88E11D48)
                                  : const Color(0x4400C8FF),
                              glowSigma: secs <= 9 ? 5.0 : 2.0,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),

        // UserBox / Play Prep Trigger Button
        ArcadeTactileButton(
          onPressed: onOpenUserBox,
          primaryColor: ArcadeXversePalette.xverseYellow,
          secondaryColor: ArcadeXversePalette.xverseGold,
          borderColor: ArcadeXversePalette.xverseNavyOutline,
          glowColor: ArcadeXversePalette.xverseCyan,
          width: 162,
          height: 116,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          semanticLabel: 'Open UserBox and Play Options',
          child: const Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(
                'USER BOX',
                style: TextStyle(
                  color: ArcadeXversePalette.xverseInk,
                  fontSize: 21,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                ),
              ),
              SizedBox(height: 4),
              Text(
                'OPTIONS / AVATAR',
                style: TextStyle(
                  color: Color(0xFF1E3A5F),
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.7,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),

        // Live 16-layer CHUNITHM Penguin Paper-Doll Avatar
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onOpenUserBox,
          child: Container(
            width: 138,
            height: 150,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[Color(0xAAFFFFFF), Color(0xDDCCF2FF)],
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: ArcadeXversePalette.xverseCyan,
                width: 2.2,
              ),
            ),
            child: ArcadePenguinAvatar(
              loadout: loadout.avatar,
              atlas: atlas,
              catalog: catalog,
              width: 134,
              height: 146,
              animate: animate,
            ),
          ),
        ),
      ],
    );
  }
}
