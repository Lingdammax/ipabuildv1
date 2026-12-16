import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import '../../core_types/core_types.dart';
import 'catalog_filter_controller.dart';
import 'select_arcade_sprites.dart';

/// Bottom CHUNITHM X-VERSE HUD Dock (`Zone D`):
/// - Left: Slanted `BACK` plate + `USERBOX / OPTIONS` plate (`onOpenPrepDrawer`)
/// - Center: Decimal Constant & Single-Song Rating preview + 5/6-Color 3D
///   Slanted Difficulty Switcher (`BAS` / `ADV` / `EXP` / `MAS` / `ULT` / `WE`)
/// - Right: PB Rank Stamp (`CHU_UI_Result_Rank_00.dds`) + FC/AJ badge + Bold
///   glowing yellow/cyan `DECIDE / PLAY` arcade start plate (`onStartPlay`)
///
/// 100% `package:flutter/widgets.dart` — zero Material widgets, zero dev buttons.
class ArcadeDifficultyDock extends StatelessWidget {
  const ArcadeDifficultyDock({
    super.key,
    required this.song,
    required this.activeDiffIdx,
    required this.controller,
    required this.onSelectDifficulty,
    this.onStartPlay,
    this.onOpenPrepDrawer,
    this.onBackToTitle,
    this.settings,
    this.atlas,
    this.showDecimalConstant = true,
    this.compact = false,
  });

  final SongEntry? song;
  final int activeDiffIdx;
  final CatalogFilterController controller;
  final ValueChanged<int> onSelectDifficulty;
  final VoidCallback? onStartPlay;
  final VoidCallback? onOpenPrepDrawer;
  final VoidCallback? onBackToTitle;
  final GameplaySettings? settings;
  final ArcadeTextureAtlas? atlas;
  final bool showDecimalConstant;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final currentSong = song;
    final activeFumen = currentSong?.fumenFor(activeDiffIdx);
    final bestRecord = currentSong != null
        ? controller.bestRecordFor(currentSong.musicId, activeDiffIdx)
        : null;
    final ratingPreview = currentSong != null
        ? controller.ratingPreviewFor(currentSong, activeDiffIdx)
        : null;
    final isLocked =
        currentSong != null && controller.isSongLocked(currentSong);

    final activeStyle = ArcadeDifficultyStyle.of(activeDiffIdx);
    final constLabel = (activeFumen != null && activeFumen.constant > 0)
        ? activeFumen.constantLabel
        : '--';

    // Always display 5 standard slots (BAS..ULT) + 6th WE slot whenever present
    // or active so the dock handles both 5-color and 6-color songs seamlessly.
    final hasWorldsEnd = currentSong != null &&
        (controller.isDiffAvailable(currentSong, 5) ||
            currentSong.isWorldsEnd ||
            activeDiffIdx == 5);
    final diffSlots = <int>[0, 1, 2, 3, 4, if (hasWorldsEnd) 5];

    if (compact) {
      return _buildCompactDock(
        currentSong: currentSong,
        activeFumen: activeFumen,
        activeStyle: activeStyle,
        constLabel: constLabel,
        bestRecord: bestRecord,
        ratingPreview: ratingPreview,
        isLocked: isLocked,
        diffSlots: diffSlots,
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Top micro-strip: Decimal Constant & Single-Song Rating Gain Preview
          if (currentSong != null && ratingPreview != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: _RatingPreviewBanner(
                key: const Key('rating_preview_panel'),
                preview: ratingPreview,
                activeStyle: activeStyle,
                constLabel: constLabel,
                showDecimalConstant: showDecimalConstant,
              ),
            ),

          // Main Horizontal Arcade Dock Row
          SizedBox(
            height: 82,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Left: BACK + USERBOX / OPTIONS
                _BackArcadeButton(
                  key: const Key('back_to_title_button'),
                  onPressed: onBackToTitle,
                ),
                const SizedBox(width: 8),
                _UserboxOptionsPlate(
                  key: const Key('btn_prep_drawer'),
                  settings: settings,
                  profile: controller.profile,
                  atlas: atlas,
                  onPressed: onOpenPrepDrawer,
                ),
                const SizedBox(width: 12),

                // Center: 5/6-Color Slanted 3D Difficulty Switcher
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (int i = 0; i < diffSlots.length; i++) ...[
                        if (i > 0) const SizedBox(width: 5),
                        Expanded(
                          child: _SlantedDifficultySlot(
                            key: Key('diff_pill_${diffSlots[i]}'),
                            diffIdx: diffSlots[i],
                            fumen: currentSong?.fumenFor(diffSlots[i]),
                            available: currentSong != null &&
                                controller.isDiffAvailable(
                                  currentSong,
                                  diffSlots[i],
                                ),
                            selected: diffSlots[i] == activeDiffIdx,
                            showDecimalConstant: showDecimalConstant,
                            onTap: () => onSelectDifficulty(diffSlots[i]),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(width: 12),

                // Right: PB Rank Stamp + Glowing DECIDE / PLAY Arcade Start Plate
                if (bestRecord != null && bestRecord.bestScore > 0) ...[
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ArcadeRankStampBadge(
                        rank: bestRecord.rank.isNotEmpty
                            ? bestRecord.rank
                            : ChuniRatingMath.rankForScore(
                                bestRecord.bestScore,
                              ),
                        atlas: atlas,
                        height: 36,
                      ),
                      const SizedBox(height: 3),
                      ArcadeHonorRibbonBadge(
                        isFullCombo: bestRecord.isFullCombo,
                        isAllJustice: bestRecord.isAllJustice,
                        isAllJusticeCritical: bestRecord.bestScore >= 1010000,
                        atlas: atlas,
                        height: 16,
                      ),
                    ],
                  ),
                  const SizedBox(width: 10),
                ],

                _DecidePlayArcadePlate(
                  key: const Key('start_play_button'),
                  enabled: currentSong != null && !isLocked,
                  isLocked: isLocked,
                  diffLabel: activeStyle.shortLabel,
                  constantLabel: showDecimalConstant
                      ? constLabel
                      : (activeFumen?.levelBadge ?? '--'),
                  atlas: atlas,
                  onPressed: (currentSong != null && !isLocked)
                      ? onStartPlay
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactDock({
    required SongEntry? currentSong,
    required ChartFumenMeta? activeFumen,
    required ArcadeDifficultyStyle activeStyle,
    required String constLabel,
    required RatingRecord? bestRecord,
    required RatingGainPreview? ratingPreview,
    required bool isLocked,
    required List<int> diffSlots,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (currentSong != null && ratingPreview != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: _RatingPreviewBanner(
                key: const Key('rating_preview_panel'),
                preview: ratingPreview,
                activeStyle: activeStyle,
                constLabel: constLabel,
                showDecimalConstant: showDecimalConstant,
                compact: true,
              ),
            ),
          // Compact 5/6-color slanted difficulty row
          SizedBox(
            height: 54,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (int i = 0; i < diffSlots.length; i++) ...[
                  if (i > 0) const SizedBox(width: 4),
                  Expanded(
                    child: _SlantedDifficultySlot(
                      key: Key('diff_pill_${diffSlots[i]}'),
                      diffIdx: diffSlots[i],
                      fumen: currentSong?.fumenFor(diffSlots[i]),
                      available: currentSong != null &&
                          controller.isDiffAvailable(
                            currentSong,
                            diffSlots[i],
                          ),
                      selected: diffSlots[i] == activeDiffIdx,
                      showDecimalConstant: showDecimalConstant,
                      compact: true,
                      onTap: () => onSelectDifficulty(diffSlots[i]),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 6),
          // Compact bottom action row: BACK | OPTIONS | DECIDE PLAY
          SizedBox(
            height: 46,
            child: Row(
              children: [
                _BackArcadeButton(
                  key: const Key('back_to_title_button'),
                  compact: true,
                  onPressed: onBackToTitle,
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 4,
                  child: _UserboxOptionsPlate(
                    key: const Key('btn_prep_drawer'),
                    settings: settings,
                    profile: controller.profile,
                    atlas: atlas,
                    compact: true,
                    onPressed: onOpenPrepDrawer,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 6,
                  child: _DecidePlayArcadePlate(
                    key: const Key('start_play_button'),
                    enabled: currentSong != null && !isLocked,
                    isLocked: isLocked,
                    diffLabel: activeStyle.shortLabel,
                    constantLabel: showDecimalConstant
                        ? constLabel
                        : (activeFumen?.levelBadge ?? '--'),
                    atlas: atlas,
                    compact: true,
                    onPressed: (currentSong != null && !isLocked)
                        ? onStartPlay
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RatingPreviewBanner extends StatelessWidget {
  const _RatingPreviewBanner({
    super.key,
    required this.preview,
    required this.activeStyle,
    required this.constLabel,
    required this.showDecimalConstant,
    this.compact = false,
  });

  final RatingGainPreview preview;
  final ArcadeDifficultyStyle activeStyle;
  final String constLabel;
  final bool showDecimalConstant;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tiers = compact
        ? preview.tiers.where((t) => t.rankLabel == 'SSS' || t.rankLabel == 'SSS+').toList()
        : preview.tiers;

    return Align(
      alignment: Alignment.center,
      child: ArcadeParallelogramStrip(
        skewOffset: 10,
        color: ArcadeXversePalette.xverseWhite.withValues(alpha: 0.95),
        borderColor: activeStyle.isUltima
            ? const Color(0xFFFF1744)
            : ArcadeXversePalette.xverseCyan,
        borderWidth: 1.6,
        showStripes: false,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 12 : 18,
          vertical: 3,
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showDecimalConstant) ...[
                Text(
                  'CONST $constLabel',
                  style: TextStyle(
                    fontSize: compact ? 10 : 11,
                    fontWeight: FontWeight.w900,
                    color: ArcadeXversePalette.xverseInk,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              for (int i = 0; i < tiers.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                _TierPreviewPill(tier: tiers[i], compact: compact),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TierPreviewPill extends StatelessWidget {
  const _TierPreviewPill({
    required this.tier,
    required this.compact,
  });

  final RatingPreviewTier tier;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final deltaStr = tier.estimatedTotalDelta >= 0.005
        ? ' (+${tier.estimatedTotalDelta.toStringAsFixed(2)})'
        : '';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${tier.rankLabel}:',
          style: TextStyle(
            fontSize: compact ? 9.5 : 10.5,
            fontWeight: FontWeight.w900,
            color: tier.rankLabel == 'SSS+'
                ? const Color(0xFFD97706)
                : const Color(0xFF0077CC),
          ),
        ),
        const SizedBox(width: 3),
        Text(
          '${tier.singleRating.toStringAsFixed(2)}$deltaStr',
          style: TextStyle(
            fontSize: compact ? 9.5 : 10.5,
            fontWeight: FontWeight.w900,
            color: tier.isImproved
                ? const Color(0xFF0F766E)
                : ArcadeXversePalette.xverseInk,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _SlantedDifficultySlot extends StatelessWidget {
  const _SlantedDifficultySlot({
    super.key,
    required this.diffIdx,
    required this.fumen,
    required this.available,
    required this.selected,
    required this.showDecimalConstant,
    required this.onTap,
    this.compact = false,
  });

  final int diffIdx;
  final ChartFumenMeta? fumen;
  final bool available;
  final bool selected;
  final bool showDecimalConstant;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final style = ArcadeDifficultyStyle.of(diffIdx);
    final levelText = available ? (fumen?.levelBadge ?? '?') : '--';
    final constText = available && fumen != null && fumen!.constant > 0
        ? fumen!.constantLabel
        : '--';
    final slotH = compact
        ? (selected ? 52.0 : 42.0)
        : (selected ? 78.0 : 62.0);

    return GestureDetector(
      onTap: available ? onTap : null,
      child: MouseRegion(
        cursor: available ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: Opacity(
          opacity: available ? 1.0 : 0.42,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutBack,
            height: slotH,
            transform: Matrix4.translationValues(0, selected ? -4.0 : 0.0, 0),
            child: ArcadeSlantedPlate(
              skewOffset: compact ? 7 : 12,
              chamfer: compact ? 3 : 5,
              gradient: style.buildGradient(dimmed: !available),
              borderColor: selected
                  ? ArcadeXversePalette.xverseYellow
                  : (available
                      ? (style.isUltima
                          ? const Color(0xFFFF1744)
                          : ArcadeXversePalette.xverseWhite)
                      : const Color(0xFF94A3B8)),
              accentColor: selected
                  ? ArcadeXversePalette.xverseWhite
                  : (style.isUltima ? const Color(0xFFFF1744) : style.border),
              accentWidth: selected ? 6 : 4,
              borderWidth: selected ? 3.0 : 1.6,
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 6 : 10,
                vertical: compact ? 3 : 5,
              ),
              shadowColor: selected
                  ? const Color(0x70FFE100)
                  : const Color(0x280F1B33),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Top LED bar on active difficulty slot
                  if (selected)
                    Container(
                      height: 3,
                      margin: const EdgeInsets.only(bottom: 2),
                      decoration: BoxDecoration(
                        color: ArcadeXversePalette.xverseYellow,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  Text(
                    style.shortLabel,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: compact ? 9.5 : (selected ? 11.5 : 10.5),
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.6,
                      color: available
                          ? style.textOnFill
                          : const Color(0xFF475569),
                      shadows: available
                          ? const <Shadow>[
                              Shadow(color: Color(0x88000000), blurRadius: 2),
                            ]
                          : null,
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          levelText,
                          style: TextStyle(
                            fontSize: compact ? 13 : (selected ? 21 : 17),
                            fontWeight: FontWeight.w900,
                            height: 1.05,
                            color: available
                                ? style.textOnFill
                                : const Color(0xFF475569),
                            shadows: available
                                ? const <Shadow>[
                                    Shadow(
                                      color: Color(0x99000000),
                                      blurRadius: 3,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                        if (showDecimalConstant && available && !compact) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: ArcadeXversePalette.xverseWhite
                                  .withValues(alpha: 0.90),
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: Text(
                              constText,
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w900,
                                color: ArcadeXversePalette.xverseInk,
                                fontFeatures: <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BackArcadeButton extends StatelessWidget {
  const _BackArcadeButton({
    super.key,
    required this.onPressed,
    this.compact = false,
  });

  final VoidCallback? onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ArcadeTactileButton(
      onPressed: onPressed,
      primaryColor: ArcadeXversePalette.xverseWhite,
      secondaryColor: ArcadeXversePalette.xverseSilver,
      borderColor: ArcadeXversePalette.xverseNavyOutline,
      skewOffset: compact ? 7 : 10,
      width: compact ? 68 : 96,
      height: compact ? 44 : 68,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      semanticLabel: 'Back to Title',
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '◀ BACK',
            style: TextStyle(
              fontSize: compact ? 10 : 12,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.5,
              color: ArcadeXversePalette.xverseInk,
            ),
          ),
          if (!compact)
            const Text(
              'TITLE',
              style: TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF475569),
              ),
            ),
        ],
      ),
    );
  }
}

class _UserboxOptionsPlate extends StatelessWidget {
  const _UserboxOptionsPlate({
    super.key,
    required this.settings,
    required this.profile,
    required this.atlas,
    required this.onPressed,
    this.compact = false,
  });

  final GameplaySettings? settings;
  final PlayerProfile? profile;
  final ArcadeTextureAtlas? atlas;
  final VoidCallback? onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final speedStr = settings != null
        ? 'SPD ${settings!.noteSpeed.toStringAsFixed(1)}'
        : 'OPTIONS';
    final mirrorStr = (settings?.mirrorChart == true) ? ' • MIR' : '';
    final skillStr = profile?.skillName ?? 'USERBOX';

    return GestureDetector(
      onTap: onPressed,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: SizedBox(
          width: compact ? null : 196,
          height: compact ? 44 : 68,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildPlate(),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 10 : 16,
                  vertical: 4,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      compact ? 'OPTIONS' : 'USERBOX / OPTIONS',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 10.5 : 11.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.4,
                        color: ArcadeXversePalette.xverseInk,
                      ),
                    ),
                    if (!compact) ...[
                      const SizedBox(height: 2),
                      Text(
                        '$speedStr$mirrorStr • $skillStr',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0077CC),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPlate() {
    return ArcadeSlantedPlate(
      skewOffset: compact ? 8 : 11,
      chamfer: 4,
      backgroundColor: ArcadeXversePalette.xverseWhite,
      borderColor: ArcadeXversePalette.xverseCyan,
      accentColor: ArcadeXversePalette.xverseCyan,
      accentWidth: 6,
      borderWidth: 2.2,
      padding: EdgeInsets.zero,
      child: const SizedBox.expand(),
    );
  }
}

class _DecidePlayArcadePlate extends StatelessWidget {
  const _DecidePlayArcadePlate({
    super.key,
    required this.enabled,
    required this.isLocked,
    required this.diffLabel,
    required this.constantLabel,
    required this.atlas,
    required this.onPressed,
    this.compact = false,
  });

  final bool enabled;
  final bool isLocked;
  final String diffLabel;
  final String constantLabel;
  final ArcadeTextureAtlas? atlas;
  final VoidCallback? onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ArcadeTactileButton(
      onPressed: enabled ? onPressed : null,
      enabled: enabled,
      primaryColor: ArcadeXversePalette.xverseYellow,
      secondaryColor: ArcadeXversePalette.xverseGold,
      borderColor: ArcadeXversePalette.xverseNavyOutline,
      glowColor: ArcadeXversePalette.xverseCyan,
      skewOffset: compact ? 10 : 14,
      width: compact ? null : 210,
      height: compact ? 44 : 76,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 18,
        vertical: compact ? 4 : 6,
      ),
      semanticLabel: 'Decide and Play',
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (atlas != null && enabled)
            Positioned.fill(
              child: ArcadeSprite(
                atlas: atlas,
                textureKey: SongSelectArcadeSprites.commonButtons,
                crop: SongSelectArcadeSprites.okStartPlateRect,
                fit: BoxFit.fill,
                opacity: 0.20,
              ),
            ),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                isLocked ? 'LOCKED' : 'DECIDE / PLAY',
                maxLines: 1,
                style: TextStyle(
                  fontSize: compact ? 12 : 16,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.9,
                  color: ArcadeXversePalette.xverseInk,
                ),
              ),
              if (!compact) ...[
                const SizedBox(height: 2),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: ArcadeXversePalette.xverseWhite
                        .withValues(alpha: 0.88),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '$diffLabel  $constantLabel',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5,
                      color: ArcadeXversePalette.xverseInk,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
