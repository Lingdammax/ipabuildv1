import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import 'catalog_filter_controller.dart';

/// Bright CHUNITHM X-VERSE Search, Sort, Quick-Jump (A–Z / Level 1..15+), and
/// Decimal Constant Range drawer built 100% with `package:flutter/widgets.dart`
/// (`EditableText`, zero Material widgets).
class ArcadeFilterDrawer extends StatefulWidget {
  const ArcadeFilterDrawer({
    super.key,
    required this.controller,
    required this.searchTextController,
    required this.onClose,
    this.onJumpToInitial,
    this.onJumpToLevel,
  });

  final CatalogFilterController controller;
  final TextEditingController searchTextController;
  final VoidCallback onClose;
  final ValueChanged<String>? onJumpToInitial;
  final ValueChanged<String>? onJumpToLevel;

  @override
  State<ArcadeFilterDrawer> createState() => _ArcadeFilterDrawerState();
}

class _ArcadeFilterDrawerState extends State<ArcadeFilterDrawer> {
  final FocusNode _searchFocusNode = FocusNode();

  static const List<(String, double, double)> _constantPresets = [
    ('ALL', 0.0, 16.0),
    ('1.0~11.9', 1.0, 11.9),
    ('12.0~12.9', 12.0, 12.9),
    ('13.0~13.4', 13.0, 13.4),
    ('13.5~13.9', 13.5, 13.9),
    ('14.0~14.4', 14.0, 14.4),
    ('14.5~14.9', 14.5, 14.9),
    ('15.0~15.5', 15.0, 15.5),
  ];

  static const List<(CatalogSortField, String)> _sortOptions = [
    (CatalogSortField.defaultId, 'DEFAULT ID'),
    (CatalogSortField.constant, 'CONSTANT'),
    (CatalogSortField.title, 'TITLE A-Z'),
    (CatalogSortField.bestScore, 'BEST SCORE'),
    (CatalogSortField.singleRating, 'RATING'),
  ];

  @override
  void dispose() {
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _stepMinConst(double delta) {
    final lo = (widget.controller.minConstant + delta).clamp(0.0, 15.5);
    final hi = widget.controller.maxConstant < lo
        ? lo
        : widget.controller.maxConstant;
    widget.controller.setConstantRange(
      double.parse(lo.toStringAsFixed(1)),
      double.parse(hi.toStringAsFixed(1)),
    );
  }

  void _stepMaxConst(double delta) {
    final hi = (widget.controller.maxConstant + delta).clamp(1.0, 16.0);
    final lo = widget.controller.minConstant > hi
        ? hi
        : widget.controller.minConstant;
    widget.controller.setConstantRange(
      double.parse(lo.toStringAsFixed(1)),
      double.parse(hi.toStringAsFixed(1)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final hasSearch = widget.searchTextController.text.isNotEmpty;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Bright frosted sky scrim (click outside to dismiss)
        GestureDetector(
          key: const Key('filter_drawer_scrim'),
          onTap: widget.onClose,
          child: ColoredBox(
            color: const Color(0x880F1B33),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500, maxHeight: 680),
              child: ArcadeSlantedPlate(
                key: const Key('arcade_filter_drawer_panel'),
                skewOffset: 10,
                chamfer: 8,
                backgroundColor: ArcadeXversePalette.xverseOffWhite,
                borderColor: ArcadeXversePalette.xverseCyan,
                accentColor: ArcadeXversePalette.xverseYellow,
                accentWidth: 8,
                borderWidth: 2.8,
                padding: const EdgeInsets.fromLTRB(22, 16, 18, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header row
                    Row(
                      children: [
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: ArcadeParallelogramStrip(
                              skewOffset: 8,
                              color: ArcadeXversePalette.xverseYellow,
                              borderColor:
                                  ArcadeXversePalette.xverseNavyOutline,
                              borderWidth: 1.5,
                              showStripes: false,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 4,
                              ),
                              child: const Text(
                                'SEARCH / SORT / FILTER',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.7,
                                  color: ArcadeXversePalette.xverseInk,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${c.filteredSongCount} / ${c.totalSongCount}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: ArcadeXversePalette.xverseInk,
                          ),
                        ),
                        const SizedBox(width: 8),
                        ArcadeTactileButton(
                          key: const Key('btn_close_filter_drawer'),
                          primaryColor: ArcadeXversePalette.xverseWhite,
                          secondaryColor: ArcadeXversePalette.xverseSilver,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          onPressed: widget.onClose,
                          child: const Text(
                            'CLOSE',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              color: ArcadeXversePalette.xverseInk,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Pure Flutter EditableText search input
                    const Text(
                      'SONG / ARTIST / LOCALIZED TITLE SEARCH',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                        color: Color(0xFF3A4D6F),
                      ),
                    ),
                    const SizedBox(height: 4),
                    GestureDetector(
                      onTap: () => _searchFocusNode.requestFocus(),
                      child: Container(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: ArcadeXversePalette.xverseWhite,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: _searchFocusNode.hasFocus
                                ? ArcadeXversePalette.xverseYellow
                                : ArcadeXversePalette.xverseCyan,
                            width: 2.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Stack(
                                alignment: Alignment.centerLeft,
                                children: [
                                  if (!hasSearch)
                                    Text(
                                      c.uiText(
                                        'Type title, translated title, artist, ID...',
                                        zhFallback: '输入曲名 / 汉化名 / 曲师 / ID...',
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: Color(0xFF8C9BB5),
                                      ),
                                    ),
                                  EditableText(
                                    key: const Key('song_search_field'),
                                    controller: widget.searchTextController,
                                    focusNode: _searchFocusNode,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: ArcadeXversePalette.xverseInk,
                                    ),
                                    cursorColor:
                                        ArcadeXversePalette.xverseCyan,
                                    backgroundCursorColor:
                                        ArcadeXversePalette.xverseSilver,
                                    onChanged: (value) {
                                      c.setSearchQuery(value);
                                      setState(() {});
                                    },
                                  ),
                                ],
                              ),
                            ),
                            if (hasSearch)
                              GestureDetector(
                                key: const Key('btn_clear_search'),
                                onTap: () {
                                  widget.searchTextController.clear();
                                  c.setSearchQuery('');
                                  setState(() {});
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFE5EE),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: const Color(0xFFFF2E88),
                                    ),
                                  ),
                                  child: const Text(
                                    'CLR',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFFB3124F),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Scrollable options body
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Sort Mode Selector
                            const Text(
                              'SORT ORDER',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                                color: Color(0xFF3A4D6F),
                              ),
                            ),
                            const SizedBox(height: 5),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final (field, label) in _sortOptions)
                                  _ArcadeToggleTag(
                                    key: Key('sort_opt_${field.name}'),
                                    label: c.sortField == field
                                        ? '$label ${c.sortAscending ? "▲" : "▼"}'
                                        : label,
                                    active: c.sortField == field,
                                    onTap: () => c.setSort(field),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),

                            // Decimal Constant Range Presets + Fine Steppers
                            Row(
                              children: [
                                const Text(
                                  'DECIMAL CONSTANT RANGE',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                    color: Color(0xFF3A4D6F),
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  '${c.minConstant.toStringAsFixed(1)} ~ ${c.maxConstant.toStringAsFixed(1)}',
                                  key: const Key('constant_range_readout'),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF0077CC),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final (label, lo, hi) in _constantPresets)
                                  _ArcadeToggleTag(
                                    key: Key('const_preset_$label'),
                                    label: label,
                                    active: (c.minConstant - lo).abs() < 0.05 &&
                                        (c.maxConstant - hi).abs() < 0.05,
                                    onTap: () {
                                      if (lo <= 0.05 && hi >= 15.95) {
                                        c.resetConstantRange();
                                      } else {
                                        c.setConstantRange(lo, hi);
                                      }
                                    },
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                _MiniStepper(
                                  label: 'MIN',
                                  value: c.minConstant.toStringAsFixed(1),
                                  onDec: () => _stepMinConst(-0.5),
                                  onInc: () => _stepMinConst(0.5),
                                ),
                                const SizedBox(width: 8),
                                _MiniStepper(
                                  label: 'MAX',
                                  value: c.maxConstant.toStringAsFixed(1),
                                  onDec: () => _stepMaxConst(-0.5),
                                  onInc: () => _stepMaxConst(0.5),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),

                            // Extra Filter Toggles
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                _ArcadeToggleTag(
                                  key: const Key('toggle_any_diff_const'),
                                  label:
                                      'ANY DIFF CONSTANT: ${c.filterAnyDifficulty ? "ON" : "OFF"}',
                                  active: c.filterAnyDifficulty,
                                  onTap: () => c.setConstantRange(
                                    c.minConstant,
                                    c.maxConstant,
                                    anyDifficulty: !c.filterAnyDifficulty,
                                  ),
                                ),
                                _ArcadeToggleTag(
                                  key: const Key('toggle_only_selected_diff'),
                                  label:
                                      'ONLY WITH ${c.selectedDifficulty.shortLabel}: ${c.onlyWithSelectedDifficulty ? "ON" : "OFF"}',
                                  active: c.onlyWithSelectedDifficulty,
                                  onTap: () =>
                                      c.setOnlyWithSelectedDifficulty(
                                    !c.onlyWithSelectedDifficulty,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),

                            // Reset / Done actions
                            Row(
                              children: [
                                ArcadeTactileButton(
                                  key: const Key('btn_reset_all_filters'),
                                  primaryColor: ArcadeXversePalette.xverseWhite,
                                  secondaryColor:
                                      ArcadeXversePalette.xverseSilver,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  onPressed: () {
                                    widget.searchTextController.clear();
                                    c.resetAllFilters();
                                    setState(() {});
                                  },
                                  child: const Text(
                                    'RESET ALL',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w900,
                                      color: ArcadeXversePalette.xverseInk,
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                ArcadeTactileButton(
                                  key: const Key('btn_apply_filter_drawer'),
                                  primaryColor:
                                      ArcadeXversePalette.xverseYellow,
                                  secondaryColor:
                                      ArcadeXversePalette.xverseGold,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                    vertical: 8,
                                  ),
                                  onPressed: widget.onClose,
                                  child: const Text(
                                    'APPLY',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                      color: ArcadeXversePalette.xverseInk,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ArcadeToggleTag extends StatelessWidget {
  const _ArcadeToggleTag({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: active
                ? ArcadeXversePalette.xverseYellow
                : ArcadeXversePalette.xverseWhite,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(
              color: active
                  ? ArcadeXversePalette.xverseNavyOutline
                  : ArcadeXversePalette.xverseCyan,
              width: active ? 2.0 : 1.3,
            ),
          ),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w900,
              color: ArcadeXversePalette.xverseInk,
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniStepper extends StatelessWidget {
  const _MiniStepper({
    required this.label,
    required this.value,
    required this.onDec,
    required this.onInc,
  });

  final String label;
  final String value;
  final VoidCallback onDec;
  final VoidCallback onInc;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: ArcadeXversePalette.xverseWhite,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: ArcadeXversePalette.xverseCyan),
        ),
        child: Row(
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: Color(0xFF475569),
              ),
            ),
            const Spacer(),
            GestureDetector(
              onTap: onDec,
              child: Container(
                width: 24,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: ArcadeXversePalette.xverseSilver,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  '-',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: ArcadeXversePalette.xverseInk,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              value,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: ArcadeXversePalette.xverseInk,
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: onInc,
              child: Container(
                width: 24,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: ArcadeXversePalette.xverseYellow,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  '+',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: ArcadeXversePalette.xverseInk,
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
