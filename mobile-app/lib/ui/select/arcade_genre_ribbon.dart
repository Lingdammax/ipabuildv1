import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import 'catalog_filter_controller.dart';
import 'select_arcade_sprites.dart';

/// Top slanted CHUNITHM X-VERSE genre category ribbon backed by real DDS crops:
/// - `CHU_UI_select_tag_base_v11.dds` (`316x76` genre color plates)
/// - `CHU_UI_select_genre_00.dds` (`(0,80,322,78)` silver metal & `(0,160,322,78)` gold active frame)
/// - `CHU_UI_select_genre_badge_00.dds` (genre clear/FC/AJ completion medals)
/// - `CHU_UI_select_00.dds` (horizontal chrome rail)
///
/// Also includes a compact quick-jump bar (A–Z / Level 1..15+) and pure-widgets
/// Search & Decimal Constant filter drawer trigger. Zero Material widgets.
class ArcadeGenreRibbon extends StatefulWidget {
  const ArcadeGenreRibbon({
    super.key,
    required this.controller,
    required this.onSelectCategory,
    required this.onOpenFilterDrawer,
    this.onQuickJumpInitial,
    this.onQuickJumpLevel,
    this.atlas,
    this.compact = false,
  });

  final CatalogFilterController controller;
  final ValueChanged<String> onSelectCategory;
  final VoidCallback onOpenFilterDrawer;
  final ValueChanged<String>? onQuickJumpInitial;
  final ValueChanged<String>? onQuickJumpLevel;
  final ArcadeTextureAtlas? atlas;
  final bool compact;

  @override
  State<ArcadeGenreRibbon> createState() => _ArcadeGenreRibbonState();
}

class _ArcadeGenreRibbonState extends State<ArcadeGenreRibbon> {
  final ScrollController _tabScrollController = ScrollController();
  bool _showLevelJump = true;

  static const List<String> _levelBuckets = <String>[
    '1',
    '3',
    '5',
    '7',
    '8',
    '9',
    '10',
    '11',
    '12',
    '12+',
    '13',
    '13+',
    '14',
    '14+',
    '15',
    '15+',
  ];

  static const List<String> _azBuckets = <String>[
    '#',
    'A',
    'B',
    'C',
    'D',
    'E',
    'F',
    'G',
    'H',
    'I',
    'J',
    'K',
    'L',
    'M',
    'N',
    'O',
    'P',
    'Q',
    'R',
    'S',
    'T',
    'U',
    'V',
    'W',
    'X',
    'Y',
    'Z',
  ];

  @override
  void initState() {
    super.initState();
    _warmTextures();
  }

  @override
  void didUpdateWidget(covariant ArcadeGenreRibbon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.atlas != widget.atlas) {
      _warmTextures();
    }
  }

  void _warmTextures() {
    final a = widget.atlas;
    if (a == null) return;
    a.loadTexture(SongSelectArcadeSprites.selectTagBase);
    a.loadTexture(SongSelectArcadeSprites.selectGenreFrame);
    a.loadTexture(SongSelectArcadeSprites.selectGenreBadge);
    a.loadTexture(SongSelectArcadeSprites.selectCommon);
  }

  @override
  void dispose() {
    _tabScrollController.dispose();
    super.dispose();
  }

  void _stepCategory(int delta) {
    final cats = widget.controller.arcadeCategories;
    if (cats.isEmpty) return;
    final idx = cats.indexOf(widget.controller.selectedGenre);
    final base = idx < 0 ? 0 : idx;
    final next = (base + delta) % cats.length;
    final resolved = next < 0 ? next + cats.length : next;
    widget.onSelectCategory(cats[resolved]);
  }

  @override
  Widget build(BuildContext context) {
    final categories = widget.controller.arcadeCategories;
    final selected = widget.controller.selectedGenre;
    final hasExtraFilters = widget.controller.searchQuery.isNotEmpty ||
        widget.controller.isConstantFilterActive ||
        widget.controller.onlyWithSelectedDifficulty ||
        widget.controller.sortField != CatalogSortField.defaultId;

    final ribbonH = widget.compact ? 42.0 : 52.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Row 1: Slanted Genre Category Ribbon + Sort/Search Trigger
        SizedBox(
          height: ribbonH,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Horizontal chrome rail line (CHU_UI_select_00.dds C_5line)
              Positioned(
                left: 0,
                right: 0,
                bottom: 4,
                height: 12,
                child: widget.atlas != null
                    ? ArcadeSprite(
                        atlas: widget.atlas,
                        textureKey: SongSelectArcadeSprites.selectCommon,
                        crop: SongSelectArcadeSprites.selectRailLine,
                        fit: BoxFit.fill,
                        fallback: const _FallbackGenreRail(),
                      )
                    : const _FallbackGenreRail(),
              ),
              Row(
                children: [
                  const SizedBox(width: 8),
                  // Search / Sort / Constant Filter Trigger Pill
                  _SortFilterTriggerPlate(
                    key: const Key('btn_open_filter_drawer'),
                    atlas: widget.atlas,
                    hasActiveFilters: hasExtraFilters,
                    filteredCount: widget.controller.filteredSongCount,
                    totalCount: widget.controller.totalSongCount,
                    compact: widget.compact,
                    onTap: widget.onOpenFilterDrawer,
                  ),
                  const SizedBox(width: 6),
                  // Left Genre Cycle Chevron
                  _RibbonArrowButton(
                    key: const Key('btn_genre_prev'),
                    isLeft: true,
                    onTap: () => _stepCategory(-1),
                  ),
                  const SizedBox(width: 4),
                  // Scrollable Slanted Genre Tabs
                  Expanded(
                    child: ListView.separated(
                      key: const Key('arcade_genre_tab_list'),
                      controller: _tabScrollController,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      itemCount: categories.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 4),
                      itemBuilder: (context, index) {
                        final cat = categories[index];
                        final active = cat == selected;
                        final count = widget.controller.countForCategory(cat);
                        final comp =
                            widget.controller.categoryCompletionFor(cat);
                        final localized =
                            widget.controller.localizedGenreLabel(cat);
                        return _SlantedGenreTab(
                          key: Key('genre_tab_$cat'),
                          category: cat,
                          localizedSubtitle:
                              localized != cat ? localized : null,
                          songCount: count,
                          selected: active,
                          hasClear: comp.hasClear,
                          hasFullCombo: comp.hasFullCombo,
                          hasAllJustice: comp.hasAllJustice,
                          atlas: widget.atlas,
                          height: ribbonH - 4,
                          compact: widget.compact,
                          onTap: () => widget.onSelectCategory(cat),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 4),
                  // Right Genre Cycle Chevron
                  _RibbonArrowButton(
                    key: const Key('btn_genre_next'),
                    isLeft: false,
                    onTap: () => _stepCategory(1),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ],
          ),
        ),
        // Row 2: Compact Quick-Jump Bar (Level 1..15+ / A–Z toggle + active filter readout)
        if (!widget.compact) ...[
          const SizedBox(height: 3),
          SizedBox(
            height: 26,
            child: Row(
              children: [
                const SizedBox(width: 10),
                // Mode toggle: LV 1..15+ vs A-Z
                GestureDetector(
                  key: const Key('btn_toggle_quick_jump_mode'),
                  onTap: () => setState(() => _showLevelJump = !_showLevelJump),
                  child: ArcadeParallelogramStrip(
                    skewOffset: 7,
                    color: _showLevelJump
                        ? ArcadeXversePalette.xverseYellow
                        : ArcadeXversePalette.xverseCyan,
                    borderColor: ArcadeXversePalette.xverseNavyOutline,
                    borderWidth: 1.4,
                    showStripes: false,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 2,
                    ),
                    child: Text(
                      _showLevelJump ? 'JUMP: LV 1-15+' : 'JUMP: A-Z',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.5,
                        color: ArcadeXversePalette.xverseInk,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _showLevelJump
                        ? _levelBuckets.length
                        : _azBuckets.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 3),
                    itemBuilder: (context, idx) {
                      final token = _showLevelJump
                          ? _levelBuckets[idx]
                          : _azBuckets[idx];
                      return _QuickJumpToken(
                        key: Key(
                          _showLevelJump
                              ? 'quick_jump_lv_$token'
                              : 'quick_jump_az_$token',
                        ),
                        label: token,
                        accent: _showLevelJump
                            ? const Color(0xFF00A8E8)
                            : const Color(0xFFFF9900),
                        onTap: () {
                          if (_showLevelJump) {
                            widget.onQuickJumpLevel?.call(token);
                          } else {
                            widget.onQuickJumpInitial?.call(token);
                          }
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                // Filtered catalog count badge
                ArcadeParallelogramStrip(
                  skewOffset: 7,
                  color: ArcadeXversePalette.xverseWhite,
                  borderColor: ArcadeXversePalette.xverseCyan,
                  borderWidth: 1.4,
                  showStripes: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 2,
                  ),
                  child: Text(
                    '${widget.controller.filteredSongCount} / ${widget.controller.totalSongCount}',
                    key: const Key('catalog_count_badge'),
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: ArcadeXversePalette.xverseInk,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _FallbackGenreRail extends StatelessWidget {
  const _FallbackGenreRail();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: <Color>[
            Color(0x00FFFFFF),
            Color(0xE6FFFFFF),
            Color(0xFFFFE100),
            Color(0xE6FFFFFF),
            Color(0x00FFFFFF),
          ],
        ),
        border: Border.symmetric(
          horizontal: BorderSide(
            color: ArcadeXversePalette.xverseNavyOutline.withValues(alpha: 0.25),
            width: 1.0,
          ),
        ),
      ),
    );
  }
}

class _SortFilterTriggerPlate extends StatelessWidget {
  const _SortFilterTriggerPlate({
    super.key,
    required this.atlas,
    required this.hasActiveFilters,
    required this.filteredCount,
    required this.totalCount,
    required this.compact,
    required this.onTap,
  });

  final ArcadeTextureAtlas? atlas;
  final bool hasActiveFilters;
  final int filteredCount;
  final int totalCount;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final w = compact ? 104.0 : 148.0;
    final h = compact ? 36.0 : 42.0;

    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: SizedBox(
          width: w,
          height: h,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Real CHU_UI_select_tag_base_v11.dds sort pill crop (4,618,240,40)
              if (atlas != null)
                ArcadeSprite(
                  atlas: atlas,
                  textureKey: SongSelectArcadeSprites.selectTagBase,
                  crop: SongSelectArcadeSprites.sortPillRect,
                  fit: BoxFit.fill,
                  fallback: _buildFallbackPlate(),
                )
              else
                _buildFallbackPlate(),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: hasActiveFilters
                              ? const Color(0xFFFF2E88)
                              : ArcadeXversePalette.xverseCyan,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          compact ? 'FILTER' : 'SEARCH / SORT',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 10 : 11,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.4,
                            color: ArcadeXversePalette.xverseInk,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFallbackPlate() {
    return ArcadeSlantedPlate(
      skewOffset: 10,
      chamfer: 4,
      backgroundColor: hasActiveFilters
          ? const Color(0xFFFFF3B0)
          : ArcadeXversePalette.xverseWhite,
      borderColor: hasActiveFilters
          ? const Color(0xFFFF2E88)
          : ArcadeXversePalette.xverseCyan,
      accentColor: ArcadeXversePalette.xverseYellow,
      accentWidth: 5,
      borderWidth: 2.0,
      padding: EdgeInsets.zero,
      child: const SizedBox.expand(),
    );
  }
}

class _SlantedGenreTab extends StatelessWidget {
  const _SlantedGenreTab({
    super.key,
    required this.category,
    required this.localizedSubtitle,
    required this.songCount,
    required this.selected,
    required this.hasClear,
    required this.hasFullCombo,
    required this.hasAllJustice,
    required this.atlas,
    required this.height,
    required this.compact,
    required this.onTap,
  });

  final String category;
  final String? localizedSubtitle;
  final int songCount;
  final bool selected;
  final bool hasClear;
  final bool hasFullCombo;
  final bool hasAllJustice;
  final ArcadeTextureAtlas? atlas;
  final double height;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tabW = compact
        ? (selected ? 132.0 : 108.0)
        : (selected ? 182.0 : 150.0);
    final baseColor = SongSelectArcadeSprites.genreColorFor(category);
    final frameCrop = selected
        ? SongSelectArcadeSprites.genreFrameGold
        : SongSelectArcadeSprites.genreFrameSilver;
    final darkFill = category == CatalogFilterController.ultimaToken;
    final textColor = darkFill
        ? ArcadeXversePalette.xverseWhite
        : (selected
            ? ArcadeXversePalette.xverseInk
            : const Color(0xFF1A253D));

    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          width: tabW,
          height: height,
          transform: Matrix4.translationValues(0, selected ? -2.0 : 2.0, 0),
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              // Layer 1: Clean vibrant color-coded fill flush inside the metallic bezel
              Padding(
                padding: EdgeInsets.all(atlas != null ? 2.5 : 0.0),
                child: _FallbackGenreTabPlate(
                  color: baseColor,
                  selected: selected,
                  isUltima: darkFill,
                  rectangularFill: atlas != null,
                ),
              ),
              // Layer 2: Authentic Metallic Silver / Active Gold Frame (CHU_UI_select_genre_00.dds)
              if (atlas != null)
                ArcadeSprite(
                  atlas: atlas,
                  textureKey: SongSelectArcadeSprites.selectGenreFrame,
                  crop: frameCrop,
                  fit: BoxFit.fill,
                ),
              // Layer 3: Crisp label + song count (zero double-text blur)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            category,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact
                                  ? (selected ? 11.0 : 10.0)
                                  : (selected ? 12.5 : 11.0),
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.2,
                              color: textColor,
                            ),
                          ),
                        ),
                        if (!compact) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: darkFill
                                  ? const Color(0xFFFF1744)
                                  : ArcadeXversePalette.xverseWhite
                                      .withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '$songCount',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w900,
                                color: darkFill
                                    ? ArcadeXversePalette.xverseWhite
                                    : ArcadeXversePalette.xverseInk,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (!compact && localizedSubtitle != null)
                      Text(
                        localizedSubtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          color: darkFill
                              ? const Color(0xFFFFCCD8)
                              : textColor.withValues(alpha: 0.86),
                        ),
                      ),
                  ],
                ),
              ),
              // Layer 4: Genre Completion Badge (CHU_UI_select_genre_badge_00.dds)
              if (hasClear || hasFullCombo || hasAllJustice)
                Positioned(
                  right: 6,
                  top: -5,
                  child: _GenreCompletionMedal(
                    atlas: atlas,
                    hasAllJustice: hasAllJustice,
                    hasFullCombo: hasFullCombo,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FallbackGenreTabPlate extends StatelessWidget {
  const _FallbackGenreTabPlate({
    required this.color,
    required this.selected,
    required this.isUltima,
    this.rectangularFill = false,
  });

  final Color color;
  final bool selected;
  final bool isUltima;
  final bool rectangularFill;

  @override
  Widget build(BuildContext context) {
    final topColor = isUltima
        ? const Color(0xFF28121E)
        : Color.lerp(color, ArcadeXversePalette.xverseWhite, selected ? 0.14 : 0.38)!;
    final botColor = isUltima
        ? const Color(0xFF14121C)
        : Color.lerp(color, ArcadeXversePalette.xverseWhite, selected ? 0.04 : 0.22)!;

    if (rectangularFill) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[topColor, botColor],
          ),
          borderRadius: BorderRadius.circular(3),
        ),
      );
    }

    return ArcadeSlantedPlate(
      skewOffset: 11,
      chamfer: 4,
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[topColor, botColor],
      ),
      borderColor: selected
          ? ArcadeXversePalette.xverseYellow
          : (isUltima
              ? const Color(0xFFFF1744)
              : ArcadeXversePalette.xverseWhite),
      accentColor: selected
          ? ArcadeXversePalette.xverseWhite
          : color,
      accentWidth: selected ? 6 : 4,
      borderWidth: selected ? 2.6 : 1.6,
      showGloss: !isUltima,
      padding: EdgeInsets.zero,
      shadowColor: selected
          ? const Color(0x55FFB800)
          : const Color(0x220F1B33),
      child: const SizedBox.expand(),
    );
  }
}

class _GenreCompletionMedal extends StatelessWidget {
  const _GenreCompletionMedal({
    required this.atlas,
    required this.hasAllJustice,
    required this.hasFullCombo,
  });

  final ArcadeTextureAtlas? atlas;
  final bool hasAllJustice;
  final bool hasFullCombo;

  @override
  Widget build(BuildContext context) {
    final crop = hasAllJustice
        ? SongSelectArcadeSprites.genreBadgeAj
        : hasFullCombo
            ? SongSelectArcadeSprites.genreBadgeFc
            : SongSelectArcadeSprites.genreBadgeClear;
    final label = hasAllJustice ? 'AJ' : (hasFullCombo ? 'FC' : 'CL');
    final badgeColor = hasAllJustice
        ? ArcadeXversePalette.xverseYellow
        : hasFullCombo
            ? ArcadeXversePalette.xverseCyan
            : ArcadeXversePalette.xverseLime;

    final fallback = Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: badgeColor,
        border: Border.all(color: ArcadeXversePalette.xverseWhite, width: 1.5),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 7.5,
          fontWeight: FontWeight.w900,
          color: ArcadeXversePalette.xverseInk,
        ),
      ),
    );

    if (atlas == null) return fallback;
    return ArcadeSprite(
      atlas: atlas,
      textureKey: SongSelectArcadeSprites.selectGenreBadge,
      crop: crop,
      width: 20,
      height: 22,
      fit: BoxFit.contain,
      fallback: fallback,
    );
  }
}

class _RibbonArrowButton extends StatelessWidget {
  const _RibbonArrowButton({
    super.key,
    required this.isLeft,
    required this.onTap,
  });

  final bool isLeft;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          width: 28,
          height: 34,
          decoration: BoxDecoration(
            color: ArcadeXversePalette.xverseWhite.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(5),
            border: Border.all(
              color: ArcadeXversePalette.xverseCyan,
              width: 1.6,
            ),
          ),
          child: CustomPaint(
            painter: _ChevronArrowPainter(
              isLeft: isLeft,
              color: ArcadeXversePalette.xverseInk,
            ),
          ),
        ),
      ),
    );
  }
}

class _ChevronArrowPainter extends CustomPainter {
  const _ChevronArrowPainter({
    required this.isLeft,
    required this.color,
  });

  final bool isLeft;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    final dx = math.min(size.width * 0.22, 6.0);
    final dy = math.min(size.height * 0.26, 7.0);

    final path = Path();
    if (isLeft) {
      path
        ..moveTo(cx + dx, cy - dy)
        ..lineTo(cx - dx, cy)
        ..lineTo(cx + dx, cy + dy);
    } else {
      path
        ..moveTo(cx - dx, cy - dy)
        ..lineTo(cx + dx, cy)
        ..lineTo(cx - dx, cy + dy);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _ChevronArrowPainter oldDelegate) =>
      oldDelegate.isLeft != isLeft || oldDelegate.color != color;
}

class _QuickJumpToken extends StatelessWidget {
  const _QuickJumpToken({
    super.key,
    required this.label,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          constraints: const BoxConstraints(minWidth: 26),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: ArcadeXversePalette.xverseWhite.withValues(alpha: 0.90),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: accent.withValues(alpha: 0.72),
              width: 1.2,
            ),
          ),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w900,
              color: ArcadeXversePalette.xverseInk,
            ),
          ),
        ),
      ),
    );
  }
}
