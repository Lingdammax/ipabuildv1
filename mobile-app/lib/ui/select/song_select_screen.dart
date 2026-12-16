import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import '../../audio/audio.dart';
import '../../core_types/core_types.dart';
import 'arcade_coverflow_wheel.dart';
import 'arcade_difficulty_dock.dart';
import 'arcade_filter_drawer.dart';
import 'arcade_genre_ribbon.dart';
import 'artwork_loader.dart';
import 'catalog_filter_controller.dart';
import 'jacket_cache.dart';
import 'select_arcade_sprites.dart';

/// Authentic 1:1 CHUNITHM X-VERSE Horizontal 3D Coverflow Song Select Lobby.
///
/// Built 100% with `package:flutter/widgets.dart` (ZERO Material widgets, ZERO
/// dark `#070A14` panels, ZERO engineering/dev buttons).
///
/// Features:
/// - Bright sunlit X-VERSE sky backdrop (`ArcadeSongSelectSkyBackdrop` or custom [backdrop])
/// - Optional top [headerBar] slot for `ArcadePlayerHeaderBar`
/// - Top slanted genre category ribbon (`ArcadeGenreRibbon`) with real DDS crops
///   & A–Z / Level 1..15+ quick-jump + pure-`EditableText` search/filter drawer
/// - 120fps virtualized horizontal 3D Jacket Coverflow (`ArcadeCoverflowWheel`)
///   scaling seamlessly to 2,245+ songs with 250ms debounced song audio preview
/// - Bottom 5/6-color slanted 3D Difficulty Switcher + `USERBOX / OPTIONS` +
///   `DECIDE / PLAY` + `BACK` arcade dock (`ArcadeDifficultyDock`)
class SongSelectScreen extends StatefulWidget {
  const SongSelectScreen({
    super.key,
    required this.songs,
    this.bridge,
    this.jacketCache,
    this.translationService,
    this.profile,
    this.bestRecords = const {},
    this.playMode = PlayMode.freePlayAllSongs,
    this.unlockedMusicIds = const {},
    this.versionInfo,
    this.initialMusicId,
    this.initialDiffIdx = 3,
    this.showDecimalConstant = true,
    this.stageBackdropRelPath,
    this.characterPortraitRelPath,
    this.controller,
    this.audioEngine,
    this.atlas,
    this.backdrop,
    this.headerBar,
    this.settings,
    this.previewCacheDir,
    this.enableAnimations = true,
    this.onStartPlay,
    this.onOpenPrepDrawer,
    this.onBackToTitle,
    this.onSelectionChanged,
    // Legacy compatibility callbacks (intentionally never surfaced as dev buttons
    // on the Song Select lobby; all maintenance tools live in SYSTEM TEST MENU).
    this.onOpenNetworkPack,
    this.onOpenWirelessController,
    this.onOpenCalibration,
    this.onTogglePlayMode,
  });

  final List<SongEntry> songs;
  final ChuniEngineBridge? bridge;
  final JacketTextureCache? jacketCache;
  final ChuniTranslationService? translationService;
  final PlayerProfile? profile;
  final Map<String, RatingRecord> bestRecords;
  final PlayMode playMode;
  final Set<int> unlockedMusicIds;
  final VfsVersionInfo? versionInfo;
  final int? initialMusicId;
  final int initialDiffIdx;
  final bool showDecimalConstant;
  final String? stageBackdropRelPath;
  final String? characterPortraitRelPath;
  final CatalogFilterController? controller;

  /// Optional arcade audio engine for wheel ticks, genre/diff switches, and
  /// 250ms debounced real song preview playback.
  final ChuniAudioEngine? audioEngine;

  /// Optional GPU texture atlas for real CHUNITHM X-VERSE DDS sprite sheets.
  final ArcadeTextureAtlas? atlas;

  /// Optional custom bright backdrop widget (defaults to [ArcadeSongSelectSkyBackdrop]).
  final Widget? backdrop;

  /// Optional top persistent header bar slot (mounts `ArcadePlayerHeaderBar`).
  final Widget? headerBar;

  /// Optional current gameplay settings shown on the `USERBOX / OPTIONS` dock plate.
  final GameplaySettings? settings;

  /// Optional writable cache directory forwarded to [ChuniAudioEngine.requestSongPreview].
  final String? previewCacheDir;

  /// Controls continuous ambient animations (sky clouds / golden spotlight pulse).
  final bool enableAnimations;

  final void Function(SongEntry song, int diffIdx)? onStartPlay;
  final VoidCallback? onOpenPrepDrawer;
  final VoidCallback? onBackToTitle;
  final void Function(SongEntry song, int diffIdx)? onSelectionChanged;

  /// Retained strictly for source compatibility with Phase 1 callers.
  final VoidCallback? onOpenNetworkPack;
  final VoidCallback? onOpenWirelessController;
  final VoidCallback? onOpenCalibration;
  final VoidCallback? onTogglePlayMode;

  @override
  State<SongSelectScreen> createState() => _SongSelectScreenState();
}

class _SongSelectScreenState extends State<SongSelectScreen> {
  late CatalogFilterController _controller;
  late bool _ownsController;
  JacketTextureCache? _jacketCache;
  late bool _ownsJacketCache;

  late final TextEditingController _searchTextController;
  final FocusNode _keyboardFocusNode = FocusNode();

  int? _selectedMusicId;
  bool _isFilterDrawerOpen = false;
  int? _lastPreviewRequestedMusicId;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ??
        CatalogFilterController(
          songs: widget.songs,
          translationService: widget.translationService,
          profile: widget.profile,
          bestRecords: widget.bestRecords,
          playMode: widget.playMode,
          unlockedMusicIds: widget.unlockedMusicIds,
          selectedDiffIdx: widget.initialDiffIdx,
        );
    _controller.addListener(_onControllerChanged);

    if (widget.jacketCache != null) {
      _jacketCache = widget.jacketCache;
      _ownsJacketCache = false;
    } else if (widget.bridge != null) {
      _jacketCache = JacketTextureCache(bridge: widget.bridge);
      _ownsJacketCache = true;
    } else {
      _jacketCache = null;
      _ownsJacketCache = false;
    }

    _searchTextController = TextEditingController(text: _controller.searchQuery);
    _selectedMusicId = widget.initialMusicId;
    _ensureValidSelection(notifyCallback: false, triggerPreview: true);
  }

  @override
  void didUpdateWidget(covariant SongSelectScreen oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.controller != widget.controller) {
      _controller.removeListener(_onControllerChanged);
      if (_ownsController) {
        _controller.dispose();
      }
      _ownsController = widget.controller == null;
      _controller = widget.controller ??
          CatalogFilterController(
            songs: widget.songs,
            translationService: widget.translationService,
            profile: widget.profile,
            bestRecords: widget.bestRecords,
            playMode: widget.playMode,
            unlockedMusicIds: widget.unlockedMusicIds,
            selectedDiffIdx: widget.initialDiffIdx,
          );
      _controller.addListener(_onControllerChanged);
    } else {
      if (!identical(oldWidget.songs, widget.songs)) {
        _controller.setSongs(widget.songs);
      }
      if (oldWidget.translationService != widget.translationService ||
          oldWidget.profile != widget.profile ||
          oldWidget.bestRecords != widget.bestRecords ||
          oldWidget.playMode != widget.playMode ||
          oldWidget.unlockedMusicIds != widget.unlockedMusicIds) {
        _controller.updateContext(
          translationService: widget.translationService,
          profile: widget.profile,
          bestRecords: widget.bestRecords,
          playMode: widget.playMode,
          unlockedMusicIds: widget.unlockedMusicIds,
        );
      }
    }

    if (oldWidget.jacketCache != widget.jacketCache ||
        (widget.jacketCache == null && oldWidget.bridge != widget.bridge)) {
      if (_ownsJacketCache) {
        _jacketCache?.dispose();
      }
      if (widget.jacketCache != null) {
        _jacketCache = widget.jacketCache;
        _ownsJacketCache = false;
      } else if (widget.bridge != null) {
        _jacketCache = JacketTextureCache(bridge: widget.bridge);
        _ownsJacketCache = true;
      } else {
        _jacketCache = null;
        _ownsJacketCache = false;
      }
    }
  }

  @override
  void dispose() {
    // Synchronously cancels any pending 250ms debounce timer on exit.
    final audio = widget.audioEngine;
    if (audio != null) {
      unawaited(
        audio.stopSongPreview(
          fadeOut: Duration.zero,
          restoreSystemBgm: false,
        ),
      );
    }
    _controller.removeListener(_onControllerChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    if (_ownsJacketCache) {
      _jacketCache?.dispose();
    }
    _searchTextController.dispose();
    _keyboardFocusNode.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (_searchTextController.text != _controller.searchQuery) {
      _searchTextController.value = TextEditingValue(
        text: _controller.searchQuery,
        selection: TextSelection.collapsed(
          offset: _controller.searchQuery.length,
        ),
      );
    }
    _ensureValidSelection(notifyCallback: true, triggerPreview: true);
    setState(() {});
  }

  int _resolveSelectedIndex() {
    final list = _controller.filteredSongs;
    if (list.isEmpty) return 0;
    if (_selectedMusicId != null) {
      for (int i = 0; i < list.length; i++) {
        if (list[i].musicId == _selectedMusicId) return i;
      }
    }
    return 0;
  }

  SongEntry? _resolveSelectedSong() {
    final list = _controller.filteredSongs;
    if (list.isEmpty) return null;
    return list[_resolveSelectedIndex()];
  }

  void _requestPreviewFor(SongEntry song) {
    final audio = widget.audioEngine;
    if (audio == null) return;
    if (_lastPreviewRequestedMusicId == song.musicId &&
        (audio.isSongPreviewPending || audio.activePreviewMusicId == song.musicId)) {
      return;
    }
    _lastPreviewRequestedMusicId = song.musicId;
    audio.requestSongPreview(
      song,
      bridge: widget.bridge,
      cacheDir: widget.previewCacheDir,
    );
  }

  void _ensureValidSelection({
    required bool notifyCallback,
    required bool triggerPreview,
  }) {
    final song = _resolveSelectedSong();
    final nextId = song?.musicId;
    final changed = nextId != _selectedMusicId;
    if (changed) {
      _selectedMusicId = nextId;
    }
    if (song != null) {
      if (notifyCallback && changed) {
        final diff = _controller.resolveEffectiveDiffIdx(song);
        widget.onSelectionChanged?.call(song, diff);
      }
      if (triggerPreview) {
        _requestPreviewFor(song);
      }
    }
  }

  void _selectIndex(int index, {bool playTick = false}) {
    final list = _controller.filteredSongs;
    if (list.isEmpty) return;
    final clamped = index.clamp(0, list.length - 1);
    final song = list[clamped];
    if (playTick) {
      widget.audioEngine?.triggerWheelTick();
    }
    final changed = _selectedMusicId != song.musicId;
    if (changed) {
      setState(() {
        _selectedMusicId = song.musicId;
      });
      final effectiveDiff = _controller.resolveEffectiveDiffIdx(song);
      widget.onSelectionChanged?.call(song, effectiveDiff);
      _requestPreviewFor(song);
    }
  }

  void _selectCategory(String category) {
    if (category == _controller.selectedGenre) return;
    widget.audioEngine?.triggerGenreSwitch();
    if (category == CatalogFilterController.ultimaToken) {
      _controller.setSelectedDifficulty(4);
    } else if (category == CatalogFilterController.worldsEndToken) {
      _controller.setSelectedDifficulty(5);
    }
    _controller.setGenre(category);
  }

  void _selectDifficulty(int diffIdx) {
    final currentSong = _resolveSelectedSong();
    if (currentSong != null &&
        !_controller.isDiffAvailable(currentSong, diffIdx)) {
      return;
    }
    if (_controller.selectedDiffIdx == diffIdx) return;
    widget.audioEngine?.triggerDiffSwitch();
    _controller.setSelectedDifficulty(diffIdx);
    if (currentSong != null) {
      widget.onSelectionChanged?.call(currentSong, diffIdx);
    }
  }

  void _stepDifficulty(int delta) {
    final song = _resolveSelectedSong();
    if (song == null) return;
    final current = _controller.resolveEffectiveDiffIdx(song);
    for (int step = 1; step <= 6; step++) {
      final candidate = current + delta * step;
      if (candidate < 0 || candidate > 5) break;
      if (_controller.isDiffAvailable(song, candidate)) {
        _selectDifficulty(candidate);
        return;
      }
    }
  }

  void _handleStartPlay(SongEntry song) {
    if (_controller.isSongLocked(song)) {
      widget.audioEngine?.triggerCancel();
      return;
    }
    final diffIdx = _controller.resolveEffectiveDiffIdx(song);
    widget.audioEngine?.triggerConfirm();
    widget.onStartPlay?.call(song, diffIdx);
  }

  void _handleOpenPrepDrawer() {
    widget.audioEngine?.triggerConfirm();
    widget.onOpenPrepDrawer?.call();
  }

  void _handleBackToTitle() {
    widget.audioEngine?.triggerCancel();
    widget.onBackToTitle?.call();
  }

  void _handleQuickJumpInitial(String bucket) {
    final idx = _controller.findFirstIndexForInitial(bucket);
    if (idx != null) {
      _selectIndex(idx, playTick: true);
    }
  }

  void _handleQuickJumpLevel(String levelBucket) {
    final idx = _controller.findFirstIndexForLevel(levelBucket);
    if (idx != null) {
      _selectIndex(idx, playTick: true);
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.escape) {
      if (_isFilterDrawerOpen) {
        setState(() => _isFilterDrawerOpen = false);
        widget.audioEngine?.triggerCancel();
        return KeyEventResult.handled;
      }
      _handleBackToTitle();
      return KeyEventResult.handled;
    }

    // While search drawer is open, let text input receive typing keys cleanly.
    if (_isFilterDrawerOpen) {
      return KeyEventResult.ignored;
    }

    final list = _controller.filteredSongs;
    final currentIdx = _resolveSelectedIndex();

    if (key == LogicalKeyboardKey.arrowRight) {
      if (list.isNotEmpty && currentIdx < list.length - 1) {
        _selectIndex(currentIdx + 1, playTick: true);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (list.isNotEmpty && currentIdx > 0) {
        _selectIndex(currentIdx - 1, playTick: true);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      if (list.isNotEmpty) {
        _selectIndex(currentIdx + 10, playTick: true);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      if (list.isNotEmpty) {
        _selectIndex(currentIdx - 10, playTick: true);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _stepDifficulty(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _stepDifficulty(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.bracketRight) {
      final cats = _controller.arcadeCategories;
      final idx = cats.indexOf(_controller.selectedGenre);
      final next = (idx < 0 ? 0 : idx + 1) % cats.length;
      _selectCategory(cats[next]);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.bracketLeft) {
      final cats = _controller.arcadeCategories;
      final idx = cats.indexOf(_controller.selectedGenre);
      final next = (idx <= 0 ? cats.length - 1 : idx - 1);
      _selectCategory(cats[next]);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.space) {
      final song = _resolveSelectedSong();
      if (song != null) {
        _handleStartPlay(song);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.slash) {
      setState(() => _isFilterDrawerOpen = true);
      widget.audioEngine?.triggerConfirm();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _controller.filteredSongs;
    final selectedIdx = _resolveSelectedIndex();
    final selectedSong =
        filtered.isNotEmpty ? filtered[selectedIdx] : null;
    final activeDiffIdx = selectedSong != null
        ? _controller.resolveEffectiveDiffIdx(selectedSong)
        : _controller.selectedDiffIdx;

    return DefaultTextStyle(
      style: const TextStyle(
        color: ArcadeXversePalette.xverseInk,
        fontFamily: 'sans-serif',
        decoration: TextDecoration.none,
      ),
      child: Focus(
        key: const Key('song_select_keyboard_focus'),
        focusNode: _keyboardFocusNode,
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Z0: Radiant Bright CHUNITHM X-VERSE Sunlit Sky Backdrop
            Positioned.fill(
              child: widget.backdrop ??
                  ArcadeSongSelectSkyBackdrop(
                    atlas: widget.atlas,
                    animate: widget.enableAnimations,
                  ),
            ),

            // Z1: Fixed-Viewport Arcade Composition (Zero SingleChildScrollView!)
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 760 ||
                      constraints.maxHeight < 520;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Zone A: Persistent Arcade Player Header Bar Slot
                      widget.headerBar ??
                          _DefaultArcadeSelectHeader(
                            profile: widget.profile,
                            playMode: _controller.playMode,
                            jacketCache: _jacketCache,
                            characterPortraitRelPath:
                                widget.characterPortraitRelPath,
                            compact: compact,
                            onTapProfile: widget.onOpenPrepDrawer != null
                                ? _handleOpenPrepDrawer
                                : null,
                          ),

                      SizedBox(height: compact ? 2 : 4),

                      // Zone B: Top Slanted Genre Category Ribbon + Quick-Jump Bar
                      ArcadeGenreRibbon(
                        controller: _controller,
                        atlas: widget.atlas,
                        compact: compact,
                        onSelectCategory: _selectCategory,
                        onOpenFilterDrawer: () {
                          widget.audioEngine?.triggerConfirm();
                          setState(() => _isFilterDrawerOpen = true);
                        },
                        onQuickJumpInitial: _handleQuickJumpInitial,
                        onQuickJumpLevel: _handleQuickJumpLevel,
                      ),

                      // Zone C: Center 3D Horizontal Jacket Coverflow Carousel
                      Expanded(
                        child: ArcadeCoverflowWheel(
                          key: const Key('arcade_coverflow_wheel'),
                          songs: filtered,
                          selectedIndex: selectedIdx,
                          controller: _controller,
                          jacketCache: _jacketCache,
                          atlas: widget.atlas,
                          showDecimalConstant: widget.showDecimalConstant,
                          animateSpotlight: widget.enableAnimations,
                          onDetentTick: () {
                            widget.audioEngine?.triggerWheelTick();
                          },
                          onIndexChanged: (nextIndex) {
                            _selectIndex(nextIndex, playTick: false);
                          },
                          onCenterCardTap: _handleStartPlay,
                        ),
                      ),

                      // Zone D: Bottom 5/6-Color 3D Difficulty Switcher & Action Dock
                      ArcadeDifficultyDock(
                        key: const Key('arcade_difficulty_dock'),
                        song: selectedSong,
                        activeDiffIdx: activeDiffIdx,
                        controller: _controller,
                        settings: widget.settings,
                        atlas: widget.atlas,
                        showDecimalConstant: widget.showDecimalConstant,
                        compact: compact,
                        onSelectDifficulty: _selectDifficulty,
                        onStartPlay: selectedSong != null
                            ? () => _handleStartPlay(selectedSong)
                            : null,
                        onOpenPrepDrawer: widget.onOpenPrepDrawer != null
                            ? _handleOpenPrepDrawer
                            : null,
                        onBackToTitle: widget.onBackToTitle != null
                            ? _handleBackToTitle
                            : null,
                      ),
                    ],
                  );
                },
              ),
            ),

            // Z2: Slide-in Bright X-VERSE Search / Sort / Constant Filter Drawer
            if (_isFilterDrawerOpen)
              Positioned.fill(
                child: ArcadeFilterDrawer(
                  controller: _controller,
                  searchTextController: _searchTextController,
                  onClose: () {
                    setState(() => _isFilterDrawerOpen = false);
                    _keyboardFocusNode.requestFocus();
                  },
                  onJumpToInitial: (bucket) {
                    _handleQuickJumpInitial(bucket);
                    setState(() => _isFilterDrawerOpen = false);
                  },
                  onJumpToLevel: (lvl) {
                    _handleQuickJumpLevel(lvl);
                    setState(() => _isFilterDrawerOpen = false);
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Clean bright X-VERSE fallback header bar rendered when the caller does not
/// inject an external `ArcadePlayerHeaderBar` via `SongSelectScreen.headerBar`.
class _DefaultArcadeSelectHeader extends StatelessWidget {
  const _DefaultArcadeSelectHeader({
    required this.profile,
    required this.playMode,
    required this.jacketCache,
    required this.characterPortraitRelPath,
    required this.compact,
    this.onTapProfile,
  });

  final PlayerProfile? profile;
  final PlayMode playMode;
  final JacketTextureCache? jacketCache;
  final String? characterPortraitRelPath;
  final bool compact;
  final VoidCallback? onTapProfile;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final headerH = compact ? 44.0 : 54.0;

    return Container(
      height: headerH,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            ArcadeXversePalette.xverseWhite.withValues(alpha: 0.94),
            const Color(0xE8FFF8D2),
          ],
        ),
        border: const Border(
          bottom: BorderSide(
            color: ArcadeXversePalette.xverseYellow,
            width: 2.5,
          ),
        ),
      ),
      child: Row(
        children: [
          // Left: Player identity nameplate pill
          GestureDetector(
            onTap: onTapProfile,
            child: ArcadeSlantedPlate(
              skewOffset: 8,
              chamfer: 4,
              backgroundColor: ArcadeXversePalette.xverseWhite,
              borderColor: ArcadeXversePalette.xverseCyan,
              accentColor: ArcadeXversePalette.xverseYellow,
              accentWidth: 5,
              borderWidth: 1.8,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ChuniCharacterBadgeAvatar(
                    characterId: p?.characterId ?? 0,
                    cache: jacketCache,
                    customPortraitPath: characterPortraitRelPath,
                    size: compact ? 22 : 28,
                  ),
                  const SizedBox(width: 8),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p?.displayName ?? 'GUEST PLAYER',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 10.5 : 12.5,
                          fontWeight: FontWeight.w900,
                          color: ArcadeXversePalette.xverseInk,
                        ),
                      ),
                      if (!compact)
                        Text(
                          'RATING ${(p?.totalRating ?? 0.0).toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFFD97706),
                            fontFeatures: <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // Center: Authentic MUSIC SELECT marquee plate
          Expanded(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: ArcadeParallelogramStrip(
                  skewOffset: 14,
                  gradient: const LinearGradient(
                    colors: <Color>[
                      ArcadeXversePalette.xverseYellow,
                      ArcadeXversePalette.xverseGold,
                    ],
                  ),
                  borderColor: ArcadeXversePalette.xverseNavyOutline,
                  borderWidth: 2.0,
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 14 : 28,
                    vertical: compact ? 3 : 5,
                  ),
                  child: Text(
                    'MUSIC SELECT',
                    style: TextStyle(
                      fontSize: compact ? 12 : 16,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.8,
                      color: ArcadeXversePalette.xverseInk,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Right: Arcade Mode status tag (FREE PLAY / EVENT MODE)
          if (!compact)
            ArcadeParallelogramStrip(
              skewOffset: 8,
              color: playMode == PlayMode.freePlayAllSongs
                  ? const Color(0xFFE0F9FF)
                  : const Color(0xFFFFF3C4),
              borderColor: playMode == PlayMode.freePlayAllSongs
                  ? ArcadeXversePalette.xverseCyan
                  : ArcadeXversePalette.xverseGold,
              borderWidth: 1.6,
              showStripes: false,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Text(
                playMode == PlayMode.freePlayAllSongs
                    ? 'FREE PLAY'
                    : 'CAREER MODE',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.6,
                  color: ArcadeXversePalette.xverseInk,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
