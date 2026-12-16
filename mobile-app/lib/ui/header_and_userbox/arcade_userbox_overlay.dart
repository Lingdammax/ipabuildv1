import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import '../../audio/chuni_audio_engine.dart';
import '../../audio/sfx_synthesizer.dart';
import '../../core_types/models.dart';
import 'arcade_loadout_models.dart';
import 'arcade_player_header_bar.dart';

/// Right-pane tabs inside [ArcadeUserBoxOverlay].
enum ArcadeUserBoxTab {
  character('CHARACTER', 'A000 PORTRAIT'),
  nameplate('NAMEPLATE', 'A000 PLATE'),
  trophyAndAvatar('TROPHY', 'A000 TITLE'),
  stageAndOptions('STAGE & OPTIONS', 'STAGE / AUDIO / PLAY');

  const ArcadeUserBoxTab(this.title, this.subtitle);

  /// Alias for the Trophy selector tab.
  static const ArcadeUserBoxTab trophy = trophyAndAvatar;

  final String title;
  final String subtitle;
}

class _SkillPresetItem {
  const _SkillPresetItem(this.id, this.name, this.summary);
  final int id;
  final String name;
  final String summary;
}

const List<_SkillPresetItem> _kArcadeSkillPresets = <_SkillPresetItem>[
  _SkillPresetItem(1, 'Gauge Boost +', 'Steady clear gauge gain'),
  _SkillPresetItem(2, 'Guard Shield', 'Reduces miss gauge drop'),
  _SkillPresetItem(3, 'Combo Surge', 'Extra boost past 100 combo'),
  _SkillPresetItem(4, 'Judgment Limit', 'High risk / high reward'),
];

/// Full-featured bright CHUNITHM X-VERSE Arcade UserBox & Play Prep
/// Customization Console (pure `package:flutter/widgets.dart`, zero Material
/// widgets, zero dark backend panels).
///
/// Features:
/// - **Left Live Preview Stage**: Centered `A000/ddsImage/*_00.dds` character
///   portrait showcase card, live `A000/namePlate` preview (`ArcadeNamePlateCard`),
///   and selected `A000/stage` preview card.
/// - **Right Tabbed Arcade Mecha Panels**:
///   1. `CHARACTER` (`A000/ddsImage` thumbnail grid + search + pagination + skill)
///   2. `NAMEPLATE` (~838 `A000/namePlate/*.dds` lazy-loaded grid + search + page jump)
///   3. `TROPHY` (`A000/trophy` rarity ribbons + search + rarity filters + pagination)
///   4. `STAGE & OPTIONS` (`A000/stage`, `AUDIO · 音量設定` BGM & SFX
///      volume steppers, Note Speed `1.0–12.0`, Field Wall / Shutter Cover `0–60%`,
///      Mirror, AutoPlay, Fast/Late, Air Input Mode — all custom arcade mechanical
///      stepper bars).
class ArcadeUserBoxOverlay extends StatefulWidget {
  const ArcadeUserBoxOverlay({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
    required this.profile,
    this.onProfileChanged,
    this.loadout = const ArcadeLoadoutSelection(),
    this.onLoadoutChanged,
    this.song,
    this.selectedDifficulty,
    this.initialTab = ArcadeUserBoxTab.character,
    this.onStartPlay,
    this.onClose,
    this.onPlaySfx,
    this.audioEngine,
    this.atlas,
    this.catalog,
    this.autoScanCatalog = true,
    this.charactersOverride,
    this.namePlatesOverride,
    this.trophiesOverride,
    this.avatarAccessoriesOverride,
    this.stagesOverride,
    this.framesOverride,
    this.animate = true,
  });

  final GameplaySettings settings;
  final ValueChanged<GameplaySettings> onSettingsChanged;
  final PlayerProfile profile;
  final ValueChanged<PlayerProfile>? onProfileChanged;
  final ArcadeLoadoutSelection loadout;
  final ValueChanged<ArcadeLoadoutSelection>? onLoadoutChanged;
  final SongEntry? song;
  final Difficulty? selectedDifficulty;
  final ArcadeUserBoxTab initialTab;
  final VoidCallback? onStartPlay;
  final VoidCallback? onClose;
  final void Function(SfxKind kind)? onPlaySfx;
  final ChuniAudioEngine? audioEngine;
  final ArcadeTextureAtlas? atlas;
  final ArcadeA000Catalog? catalog;
  final bool autoScanCatalog;
  final List<ArcadeCharacterPortraitEntry>? charactersOverride;
  final List<ArcadeNamePlateEntry>? namePlatesOverride;
  final List<ArcadeTrophyEntry>? trophiesOverride;
  final List<ArcadeAvatarAccessoryEntry>? avatarAccessoriesOverride;
  final List<ArcadeStageEntry>? stagesOverride;
  final List<ArcadeFrameEntry>? framesOverride;
  final bool animate;

  /// Pushes [ArcadeUserBoxOverlay] via a pure `widgets.dart` [PageRouteBuilder]
  /// (zero Material `showModalBottomSheet` / `Dialog`).
  static Future<void> showModal(
    BuildContext context, {
    required GameplaySettings initialSettings,
    required ValueChanged<GameplaySettings> onSettingsChanged,
    required PlayerProfile initialProfile,
    ValueChanged<PlayerProfile>? onProfileChanged,
    ArcadeLoadoutSelection initialLoadout = const ArcadeLoadoutSelection(),
    ValueChanged<ArcadeLoadoutSelection>? onLoadoutChanged,
    SongEntry? song,
    Difficulty? selectedDifficulty,
    ArcadeUserBoxTab initialTab = ArcadeUserBoxTab.character,
    VoidCallback? onStartPlay,
    void Function(SfxKind kind)? onPlaySfx,
    ChuniAudioEngine? audioEngine,
    ArcadeTextureAtlas? atlas,
    ArcadeA000Catalog? catalog,
  }) {
    return Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        opaque: false,
        barrierDismissible: false,
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (ctx, animation, secondaryAnimation) {
          var currentSettings = initialSettings;
          var currentProfile = initialProfile;
          var currentLoadout = initialLoadout;
          return StatefulBuilder(
            builder: (ctx, setModalState) {
              return FadeTransition(
                opacity: CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeOutCubic,
                ),
                child: ArcadeUserBoxOverlay(
                  settings: currentSettings,
                  profile: currentProfile,
                  loadout: currentLoadout,
                  song: song,
                  selectedDifficulty: selectedDifficulty,
                  initialTab: initialTab,
                  onPlaySfx: onPlaySfx,
                  audioEngine: audioEngine,
                  atlas: atlas,
                  catalog: catalog,
                  onSettingsChanged: (next) {
                    setModalState(() => currentSettings = next);
                    onSettingsChanged(next);
                  },
                  onProfileChanged: (next) {
                    setModalState(() => currentProfile = next);
                    onProfileChanged?.call(next);
                  },
                  onLoadoutChanged: (next) {
                    setModalState(() => currentLoadout = next);
                    onLoadoutChanged?.call(next);
                  },
                  onStartPlay: () {
                    Navigator.of(ctx).pop();
                    onStartPlay?.call();
                  },
                  onClose: () => Navigator.of(ctx).pop(),
                ),
              );
            },
          );
        },
      ),
    );
  }

  @override
  State<ArcadeUserBoxOverlay> createState() => _ArcadeUserBoxOverlayState();
}

class _ArcadeUserBoxOverlayState extends State<ArcadeUserBoxOverlay> {
  late ArcadeUserBoxTab _activeTab;
  late GameplaySettings _settings;
  late PlayerProfile _profile;
  late ArcadeLoadoutSelection _loadout;

  int? _trophyRarityFilter;

  int _characterPage = 0;
  int _namePlatePage = 0;
  int _trophyPage = 0;
  int _stagePage = 0;

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  String _searchQuery = '';

  List<ArcadeCharacterPortraitEntry> _characters =
      const <ArcadeCharacterPortraitEntry>[];
  List<ArcadeNamePlateEntry> _namePlates = const <ArcadeNamePlateEntry>[];
  List<ArcadeTrophyEntry> _trophies = const <ArcadeTrophyEntry>[];
  List<ArcadeStageEntry> _stages = const <ArcadeStageEntry>[];

  bool _loadingCatalog = false;
  bool _trophiesLoadedFull = false;

  ArcadeTextureAtlas get _atlas => widget.atlas ?? ArcadeTextureAtlas.instance;
  ArcadeA000Catalog get _catalog => widget.catalog ?? ArcadeA000Catalog.instance;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _settings = widget.settings;
    _profile = widget.profile;
    _loadout = widget.loadout;
    _searchController.addListener(_onSearchChanged);
    _syncFromOverridesAndCatalog();
    if (widget.autoScanCatalog) {
      _kickOffCatalogLoad();
    }
  }

  @override
  void didUpdateWidget(covariant ArcadeUserBoxOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      _settings = widget.settings;
    }
    if (oldWidget.profile != widget.profile) {
      _profile = widget.profile;
    }
    if (oldWidget.loadout != widget.loadout) {
      _loadout = widget.loadout;
    }
    if (oldWidget.charactersOverride != widget.charactersOverride ||
        oldWidget.namePlatesOverride != widget.namePlatesOverride ||
        oldWidget.trophiesOverride != widget.trophiesOverride ||
        oldWidget.stagesOverride != widget.stagesOverride) {
      _syncFromOverridesAndCatalog();
    }
  }

  @override
  void dispose() {
    _searchController
      ..removeListener(_onSearchChanged)
      ..dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    final next = _searchController.text.trim().toLowerCase();
    if (next != _searchQuery) {
      setState(() {
        _searchQuery = next;
        _characterPage = 0;
        _namePlatePage = 0;
        _trophyPage = 0;
        _stagePage = 0;
      });
    }
  }

  static bool _isPlaceholderStage(ArcadeStageEntry s) {
    return s.id == 99999 || s.id == 0 || s.name.trim() == '設定なし';
  }

  static bool _isCatalogDummyStage(ArcadeStageEntry s) {
    return _isPlaceholderStage(s) ||
        ArcadeLoadoutSelection.isKnownDummyStageId(s.id);
  }

  static List<ArcadeStageEntry> _filterUsableStages(
    List<ArcadeStageEntry> raw,
  ) {
    final usable = raw.where((s) => !_isCatalogDummyStage(s)).toList();
    if (usable.isNotEmpty) return usable;
    final nonBlank = raw.where((s) => !_isPlaceholderStage(s)).toList();
    return nonBlank.isNotEmpty ? nonBlank : raw;
  }

  void _syncFromOverridesAndCatalog() {
    _characters = widget.charactersOverride ??
        (_catalog.characters.isNotEmpty
            ? _catalog.characters
            : _defaultCharacters());
    _namePlates = widget.namePlatesOverride ??
        (_catalog.namePlates.isNotEmpty
            ? _catalog.namePlates
            : _defaultNamePlates());
    _trophies = widget.trophiesOverride ??
        (_catalog.trophies.isNotEmpty
            ? _catalog.trophies
            : _defaultTrophies());
    _stages = widget.stagesOverride ??
        (_catalog.stages.isNotEmpty
            ? _filterUsableStages(_catalog.stages)
            : _defaultStages());
  }

  Future<void> _kickOffCatalogLoad() async {
    if (_loadingCatalog) return;
    _loadingCatalog = true;
    try {
      final futures = <Future<void>>[];
      if (widget.charactersOverride == null && _catalog.characters.isEmpty) {
        futures.add(_catalog.loadCharacters().then((list) {
          if (mounted && list.isNotEmpty) {
            setState(() => _characters = list);
          }
        }));
      }
      if (widget.namePlatesOverride == null && _catalog.namePlates.isEmpty) {
        futures.add(_catalog.loadNamePlates().then((list) {
          if (mounted && list.isNotEmpty) {
            setState(() => _namePlates = list);
          }
        }));
      }
      if (widget.stagesOverride == null && _catalog.stages.isEmpty) {
        futures.add(_catalog.loadStages().then((list) {
          if (mounted && list.isNotEmpty) {
            setState(() => _stages = _filterUsableStages(list));
          }
        }));
      }
      if (widget.trophiesOverride == null && _catalog.trophies.isEmpty) {
        futures.add(_catalog.loadTrophies(maxItems: 240).then((list) {
          if (mounted && list.isNotEmpty && !_trophiesLoadedFull) {
            setState(() => _trophies = list);
          }
        }));
      }
      await Future.wait<void>(futures);
    } finally {
      _loadingCatalog = false;
    }
  }

  Future<void> _ensureFullTrophiesLoaded() async {
    if (_trophiesLoadedFull ||
        widget.trophiesOverride != null ||
        !widget.autoScanCatalog) {
      return;
    }
    _trophiesLoadedFull = true;
    final list = await _catalog.loadTrophies();
    if (mounted && list.isNotEmpty) {
      setState(() => _trophies = list);
    }
  }

  void _emitSettings(GameplaySettings next) {
    setState(() => _settings = next);
    widget.audioEngine?.applySettings(next);
    widget.onSettingsChanged(next);
  }

  void _emitProfile(PlayerProfile next) {
    setState(() => _profile = next);
    widget.onProfileChanged?.call(next);
  }

  void _emitLoadout(ArcadeLoadoutSelection next) {
    setState(() => _loadout = next);
    widget.onLoadoutChanged?.call(next);
  }

  void _sfx(SfxKind kind) {
    if (widget.onPlaySfx != null) {
      widget.onPlaySfx!(kind);
    } else {
      widget.audioEngine?.triggerUiSfx(kind);
    }
  }

  void _emitSfxVolume(double nextVol) {
    final stepped = double.parse(nextVol.clamp(0.0, 1.0).toStringAsFixed(2));
    final next = _settings.copyWith(sfxVolume: stepped);
    _emitSettings(next);
    if (widget.audioEngine != null) {
      widget.audioEngine!.triggerSfx(SfxKind.tap);
    } else {
      widget.onPlaySfx?.call(SfxKind.tap);
    }
  }

  void _emitBgmVolume(double nextVol) {
    final stepped = double.parse(nextVol.clamp(0.0, 1.0).toStringAsFixed(2));
    final next = _settings.copyWith(bgmVolume: stepped);
    _emitSettings(next);
    _sfx(SfxKind.diffSwitch);
  }

  void _selectTab(ArcadeUserBoxTab tab) {
    if (_activeTab == tab) return;
    _sfx(SfxKind.genreSwitch);
    setState(() {
      _activeTab = tab;
      _searchController.clear();
      _searchQuery = '';
    });
    if (tab == ArcadeUserBoxTab.trophyAndAvatar) {
      _ensureFullTrophiesLoaded();
    }
  }

  ArcadeCharacterPortraitEntry? _currentCharacterEntry() {
    for (final c in _characters) {
      if (c.id == _profile.characterId || c.id == _loadout.characterId) {
        return c;
      }
    }
    return _characters.isNotEmpty ? _characters.first : null;
  }

  ArcadeStageEntry? _currentStageEntry() {
    for (final s in _stages) {
      if (s.id == _loadout.stageId && !_isPlaceholderStage(s)) return s;
    }
    for (final preferredId in const <int>[11, 24201, 24901, 26401]) {
      for (final s in _stages) {
        if (s.id == preferredId) return s;
      }
    }
    for (final s in _stages) {
      if (!_isPlaceholderStage(s)) return s;
    }
    return _stages.isNotEmpty ? _stages.first : null;
  }

  String _resolvedCharacterName(int id, String rawName) {
    return ArcadeCharacterNameResolver.resolveDisplayName(
      characterId: id,
      rawName: rawName,
      mateRoot: _catalog.mateRoot,
    );
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: const _UserBoxSunlitScrimPainter(),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 880;
            final padH = compact ? 10.0 : 20.0;
            final padV = compact ? 8.0 : 12.0;

            return Padding(
              padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
              child: Column(
                children: <Widget>[
                  _buildTopBar(compact),
                  SizedBox(height: compact ? 8 : 12),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        // LEFT LIVE PREVIEW STAGE
                        Expanded(
                          flex: compact ? 38 : 40,
                          child: _buildLivePreviewStage(compact),
                        ),
                        SizedBox(width: compact ? 8 : 14),
                        // RIGHT TABBED ARCADE MECHA CONSOLE
                        Expanded(
                          flex: compact ? 62 : 60,
                          child: _buildRightConsolePanel(compact),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: compact ? 8 : 10),
                  _buildBottomActionDock(compact),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildTopBar(bool compact) {
    final song = widget.song;
    final diff = widget.selectedDifficulty;
    return Row(
      children: <Widget>[
        ArcadeParallelogramStrip(
          skewOffset: 16,
          gradient: const LinearGradient(
            colors: <Color>[
              ArcadeXversePalette.xverseYellow,
              Color(0xFFFFF275),
            ],
          ),
          borderColor: ArcadeXversePalette.xverseNavyOutline,
          borderWidth: 2.2,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 14 : 22,
            vertical: compact ? 5 : 7,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ArcadeOutlinedText(
                'USER BOX',
                fontSize: compact ? 16 : 22,
                fillColor: ArcadeXversePalette.xverseInk,
                outlineColor: ArcadeXversePalette.xverseWhite,
                outlineWidth: 3.0,
                letterSpacing: 1.4,
              ),
              const SizedBox(width: 10),
              Text(
                '& PLAY PREP',
                style: TextStyle(
                  color: const Color(0xFF0369A1),
                  fontSize: compact ? 11 : 14,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        if (song != null)
          Expanded(
            child: ArcadeSlantedPlate(
              skewOffset: 10,
              chamfer: 5,
              backgroundColor: const Color(0xF5FFFFFF),
              borderColor: diff != null
                  ? Color(diff.colorValue)
                  : ArcadeXversePalette.xverseCyan,
              accentColor: diff != null
                  ? Color(diff.colorValue)
                  : ArcadeXversePalette.xverseCyan,
              accentWidth: 6,
              borderWidth: 2,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                children: <Widget>[
                  if (diff != null) ...<Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Color(diff.colorValue),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        diff.shortLabel,
                        style: const TextStyle(
                          color: ArcadeXversePalette.xverseWhite,
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: ArcadeXversePalette.xverseInk,
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          const Spacer(),
        const SizedBox(width: 8),
        ArcadeTactileButton(
          onPressed: () {
            _sfx(SfxKind.cancel);
            widget.onClose?.call();
          },
          primaryColor: ArcadeXversePalette.xverseWhite,
          secondaryColor: ArcadeXversePalette.xverseSilver,
          borderColor: ArcadeXversePalette.xverseNavyOutline,
          glowColor: ArcadeXversePalette.xverseCyan,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 14 : 20,
            vertical: compact ? 6 : 8,
          ),
          semanticLabel: 'Close UserBox Top Button',
          child: Text(
            '✕ CLOSE',
            style: TextStyle(
              color: ArcadeXversePalette.xverseInk,
              fontSize: compact ? 12 : 14,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.0,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLivePreviewStage(bool compact) {
    final charEntry = _currentCharacterEntry();
    final charFullPath = charEntry?.fullDdsRelPath ??
        ArcadeHeaderPresets.characterPortraitRelPath(
          _profile.characterId,
          tier: 0,
        );
    final charDisplayName = _resolvedCharacterName(
      _profile.characterId,
      _profile.characterName.isNotEmpty
          ? _profile.characterName
          : _loadout.characterName,
    );
    final stageEntry = _currentStageEntry();

    return ArcadeSlantedPlate(
      skewOffset: compact ? 10 : 14,
      chamfer: compact ? 8 : 12,
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xFAFFFFFF),
          Color(0xF5FFFCE8),
          Color(0xF0E0F7FF),
        ],
      ),
      borderColor: ArcadeXversePalette.xverseCyan,
      accentColor: ArcadeXversePalette.xverseYellow,
      accentWidth: 6,
      borderWidth: 2.5,
      padding: EdgeInsets.all(compact ? 8 : 12),
      child: LayoutBuilder(
        builder: (context, colConstraints) {
          const double namePlateAspect =
              ArcadeNamePlateCard.canonicalAspectRatio; // 576 / 228 (~2.526:1)
          const double stageAspect = 960.0 / 450.0; // ~2.133:1

          final colW = colConstraints.maxWidth.isFinite
              ? colConstraints.maxWidth
              : 460.0;
          final colH = colConstraints.maxHeight.isFinite
              ? colConstraints.maxHeight
              : 600.0;
          final gap = compact ? 6.0 : 8.0;

          // Keep >= ~40% vertical height for centered Character Portrait showcase,
          // while preserving exact 576:228 NamePlate & 960:450 Stage ratios.
          final maxNpH = math.max(48.0, colH * 0.28);
          final npH = math.min(colW / namePlateAspect, maxNpH);
          final npW = npH * namePlateAspect;

          final maxStgH = math.max(54.0, colH * 0.29);
          final stgH = math.min(colW / stageAspect, maxStgH);
          final stgW = stgH * stageAspect;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Upper visual stage: Centered Character Portrait Showcase (`*_00.dds`)
              Expanded(
                child: ClipRRect(
                  key: const Key('userbox_preview_character_stage'),
                  borderRadius: BorderRadius.circular(10),
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      // Bright X-VERSE prism showcase backdrop behind character
                      const CustomPaint(
                        painter: _PreviewStagePrismPainter(),
                      ),
                      // Centered Character Portrait (`A000/ddsImage/*_00.dds`, 1080x1080)
                      Positioned.fill(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            compact ? 8 : 14,
                            compact ? 6 : 10,
                            compact ? 8 : 14,
                            0,
                          ),
                          child: ArcadeSprite(
                            atlas: _atlas,
                            textureKey: charFullPath,
                            fit: BoxFit.contain,
                            alignment: Alignment.bottomCenter,
                            fallback: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  ArcadeOutlinedText(
                                    charDisplayName,
                                    fontSize: compact ? 18 : 24,
                                    fillColor:
                                        ArcadeXversePalette.xverseYellow,
                                    outlineColor: ArcadeXversePalette
                                        .xverseNavyOutline,
                                    outlineWidth: 4.5,
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'ID ${_profile.characterId}',
                                    style: const TextStyle(
                                      color: Color(0xFF0369A1),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Top-left Character + Skill info tag
                      Positioned(
                        left: 8,
                        top: 8,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.max(120.0, colW * 0.72),
                          ),
                          child: ArcadeParallelogramStrip(
                            skewOffset: 10,
                            color: const Color(0xEEFFFFFF),
                            borderColor:
                                ArcadeXversePalette.xverseNavyOutline,
                            borderWidth: 1.6,
                            showStripes: false,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  charDisplayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: ArcadeXversePalette.xverseInk,
                                    fontSize: compact ? 11 : 13,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Text(
                                  'SKILL: ${_profile.skillName}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: const Color(0xFF0284C7),
                                    fontSize: compact ? 9 : 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: gap),

              // Live NamePlate Preview (`A000/namePlate/*.dds`, authentic 576:228)
              Center(
                child: SizedBox(
                  width: npW,
                  height: npH,
                  child: AspectRatio(
                    aspectRatio: namePlateAspect,
                    child: ArcadeNamePlateCard(
                      key: const Key('userbox_preview_nameplate'),
                      profile: _profile,
                      loadout: _loadout,
                      atlas: _atlas,
                      catalog: _catalog,
                    ),
                  ),
                ),
              ),
              SizedBox(height: gap),

              // Live Stage (`960x450`) Mini Preview Card
              Center(
                child: SizedBox(
                  width: stgW,
                  height: stgH,
                  child: AspectRatio(
                    aspectRatio: stageAspect,
                    child: ClipRRect(
                      key: const Key('userbox_preview_stage'),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: ArcadeXversePalette.xverseNavyOutline,
                            width: 1.8,
                          ),
                          borderRadius: BorderRadius.circular(8),
                          color: ArcadeXversePalette.xverseOffWhite,
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            if (stageEntry != null)
                              ArcadeSprite(
                                atlas: _atlas,
                                textureKey: stageEntry.imageDdsRelPath,
                                fit: BoxFit.cover,
                                fallback: const _StageFallbackBanner(),
                              )
                            else
                              const _StageFallbackBanner(),
                            Positioned(
                              left: 6,
                              right: 6,
                              bottom: 5,
                              child: _MiniInfoBadge(
                                key: const Key('userbox_preview_stage_badge'),
                                label: 'STAGE',
                                value: stageEntry?.name ?? 'CHUNITHM',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildRightConsolePanel(bool compact) {
    return ArcadeSlantedPlate(
      skewOffset: compact ? 8 : 12,
      chamfer: compact ? 8 : 10,
      backgroundColor: const Color(0xF6FFFFFF),
      borderColor: ArcadeXversePalette.xverseNavyOutline,
      accentColor: ArcadeXversePalette.xverseCyan,
      accentWidth: 5,
      borderWidth: 2.2,
      padding: EdgeInsets.all(compact ? 8 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Slanted Bright X-VERSE Tab Strip (ZERO Material TabBar!)
          _buildSlantedTabBar(compact),
          SizedBox(height: compact ? 6 : 10),
          // Active Tab Body
          Expanded(
            child: switch (_activeTab) {
              ArcadeUserBoxTab.character => _buildCharacterTab(compact),
              ArcadeUserBoxTab.nameplate => _buildNamePlateTab(compact),
              ArcadeUserBoxTab.trophyAndAvatar => _buildTrophyTab(compact),
              ArcadeUserBoxTab.stageAndOptions =>
                _buildStageAndOptionsTab(compact),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSlantedTabBar(bool compact) {
    return Row(
      children: <Widget>[
        for (int i = 0; i < ArcadeUserBoxTab.values.length; i++) ...<Widget>[
          if (i > 0) SizedBox(width: compact ? 4 : 6),
          Expanded(
            child: _ArcadeSlantedTabButton(
              tab: ArcadeUserBoxTab.values[i],
              selected: _activeTab == ArcadeUserBoxTab.values[i],
              compact: compact,
              onTap: () => _selectTab(ArcadeUserBoxTab.values[i]),
            ),
          ),
        ],
      ],
    );
  }

  // --- TAB 1: CHARACTER (`A000/ddsImage`) + SKILL ---
  Widget _buildCharacterTab(bool compact) {
    final filtered = _searchQuery.isEmpty
        ? _characters
        : _characters
            .where((c) =>
                c.name.toLowerCase().contains(_searchQuery) ||
                c.id.toString().contains(_searchQuery))
            .toList(growable: false);
    final pageSize = compact ? 9 : 12;
    final totalPages = math.max(1, (filtered.length + pageSize - 1) ~/ pageSize);
    final safePage = _characterPage.clamp(0, totalPages - 1);
    final start = safePage * pageSize;
    final end = math.min(filtered.length, start + pageSize);
    final pageItems =
        start < filtered.length ? filtered.sublist(start, end) : const <ArcadeCharacterPortraitEntry>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildSearchAndPaginationBar(
          hint: 'Search ${filtered.length} characters...',
          page: safePage,
          totalPages: totalPages,
          compact: compact,
          onPageChanged: (p) => setState(() => _characterPage = p),
        ),
        const SizedBox(height: 6),
        // Skill Preset Quick Row
        SizedBox(
          height: compact ? 30 : 34,
          child: Row(
            children: <Widget>[
              Text(
                'SKILL:',
                style: TextStyle(
                  color: ArcadeXversePalette.xverseInk,
                  fontSize: compact ? 10 : 12,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _kArcadeSkillPresets.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    final sk = _kArcadeSkillPresets[idx];
                    final active = _profile.skillId == sk.id;
                    return GestureDetector(
                      onTap: () {
                        _sfx(SfxKind.diffSwitch);
                        _emitProfile(
                          _profile.copyWith(skillId: sk.id, skillName: sk.name),
                        );
                      },
                      child: ArcadeParallelogramStrip(
                        skewOffset: 8,
                        color: active
                            ? ArcadeXversePalette.xverseCyan
                            : ArcadeXversePalette.xverseOffWhite,
                        borderColor: active
                            ? ArcadeXversePalette.xverseNavyOutline
                            : const Color(0xFF94A3B8),
                        borderWidth: 1.5,
                        showStripes: false,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Center(
                          child: Text(
                            sk.name,
                            style: TextStyle(
                              color: active
                                  ? ArcadeXversePalette.xverseWhite
                                  : ArcadeXversePalette.xverseInk,
                              fontSize: compact ? 10 : 11,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, gridConstraints) {
              final cols = compact ? 3 : 4;
              const double spacing = 8.0;
              const double tileChromeH = 26.0;
              final tileW = math.max(
                48.0,
                (gridConstraints.maxWidth - spacing * (cols - 1)) / cols,
              );
              // Exact 1:1 square artwork slot + compact label footer
              final tileAspect = tileW / (tileW + tileChromeH);
              return GridView.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: spacing,
                  crossAxisSpacing: spacing,
                  childAspectRatio: tileAspect,
                ),
                itemCount: pageItems.length,
                itemBuilder: (context, idx) {
                  final item = pageItems[idx];
                  final displayName = _resolvedCharacterName(item.id, item.name);
                  final selected = _profile.characterId == item.id;
                  return GestureDetector(
                    onTap: () {
                      _sfx(SfxKind.confirm);
                      _emitProfile(
                        _profile.copyWith(
                          characterId: item.id,
                          characterName: displayName,
                        ),
                      );
                      _emitLoadout(
                        _loadout.copyWith(
                          characterId: item.id,
                          characterName: displayName,
                        ),
                      );
                    },
                    child: _CatalogThumbnailTile(
                      selected: selected,
                      label: displayName,
                      badge: '#${item.id}',
                      child: ArcadeSprite(
                        atlas: _atlas,
                        textureKey: item.iconDdsRelPath ??
                            item.bustDdsRelPath ??
                            item.fullDdsRelPath,
                        fit: BoxFit.cover,
                        fallback: Center(
                          child: ArcadeOutlinedText(
                            displayName.isNotEmpty
                                ? displayName.substring(0, 1).toUpperCase()
                                : 'C',
                            fontSize: 28,
                            fillColor: ArcadeXversePalette.xverseYellow,
                            outlineColor: ArcadeXversePalette.xverseNavyOutline,
                            outlineWidth: 3.5,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  // --- TAB 2: NAMEPLATE (~838 `A000/namePlate/*.dds`) ---
  Widget _buildNamePlateTab(bool compact) {
    final filtered = _searchQuery.isEmpty
        ? _namePlates
        : _namePlates
            .where((np) =>
                np.name.toLowerCase().contains(_searchQuery) ||
                np.id.toString().contains(_searchQuery))
            .toList(growable: false);
    final pageSize = compact ? 8 : 10;
    final totalPages = math.max(1, (filtered.length + pageSize - 1) ~/ pageSize);
    final safePage = _namePlatePage.clamp(0, totalPages - 1);
    final start = safePage * pageSize;
    final end = math.min(filtered.length, start + pageSize);
    final pageItems = start < filtered.length
        ? filtered.sublist(start, end)
        : const <ArcadeNamePlateEntry>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildSearchAndPaginationBar(
          hint: 'Search ${filtered.length} nameplates...',
          page: safePage,
          totalPages: totalPages,
          compact: compact,
          onPageChanged: (p) => setState(() => _namePlatePage = p),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, gridConstraints) {
              const int cols = 2;
              const double spacing = 8.0;
              const double tileChromeH = 26.0;
              final tileW = math.max(
                100.0,
                (gridConstraints.maxWidth - spacing * (cols - 1)) / cols,
              );
              // Exact 576:228 nameplate artwork slot + compact label footer
              final imageH = tileW / ArcadeNamePlateCard.canonicalAspectRatio;
              final tileAspect = tileW / (imageH + tileChromeH);
              return GridView.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: spacing,
                  crossAxisSpacing: spacing,
                  childAspectRatio: tileAspect,
                ),
                itemCount: pageItems.length,
                itemBuilder: (context, idx) {
                  final item = pageItems[idx];
                  final selected = _loadout.namePlateId == item.id;
                  return GestureDetector(
                    onTap: () {
                      _sfx(SfxKind.confirm);
                      _emitLoadout(_loadout.copyWith(namePlateId: item.id));
                    },
                    child: _CatalogThumbnailTile(
                      selected: selected,
                      label: item.name,
                      badge: 'NP #${item.id}',
                      child: item.id == 1
                          ? _DefaultNormalNamePlateArtwork(
                              atlas: _atlas,
                              ddsRelPath: item.ddsRelPath,
                            )
                          : ArcadeSprite(
                              atlas: _atlas,
                              textureKey: item.ddsRelPath,
                              fit: BoxFit.cover,
                              fallback: const _NamePlateMiniFallback(),
                            ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  // --- TAB 3: TROPHY (`A000/trophy`) ---
  Widget _buildTrophyTab(bool compact) {
    final trophiesFiltered = _trophies.where((t) {
      if (_trophyRarityFilter != null && t.rareType != _trophyRarityFilter) {
        return false;
      }
      if (_searchQuery.isNotEmpty) {
        return t.name.toLowerCase().contains(_searchQuery) ||
            t.id.toString().contains(_searchQuery);
      }
      return true;
    }).toList(growable: false);

    final trophyPageSize = compact ? 10 : 14;
    final trophyTotalPages = math.max(
      1,
      (trophiesFiltered.length + trophyPageSize - 1) ~/ trophyPageSize,
    );
    final safeTrophyPage = _trophyPage.clamp(0, trophyTotalPages - 1);
    final tStart = safeTrophyPage * trophyPageSize;
    final tEnd = math.min(trophiesFiltered.length, tStart + trophyPageSize);
    final trophyPageItems = tStart < trophiesFiltered.length
        ? trophiesFiltered.sublist(tStart, tEnd)
        : const <ArcadeTrophyEntry>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildSearchAndPaginationBar(
          hint: 'Search ${trophiesFiltered.length} trophies...',
          page: safeTrophyPage,
          totalPages: trophyTotalPages,
          compact: compact,
          onPageChanged: (p) => setState(() => _trophyPage = p),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            _SectionMiniHeader(
              title: 'TROPHY (${trophiesFiltered.length})',
              accent: ArcadeXversePalette.xverseYellow,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SizedBox(
                height: 26,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: <Widget>[
                    _RarityFilterPill(
                      label: 'ALL',
                      selected: _trophyRarityFilter == null,
                      color: ArcadeXversePalette.xverseCyan,
                      onTap: () => setState(() {
                        _trophyRarityFilter = null;
                        _trophyPage = 0;
                      }),
                    ),
                    for (final rarity in const <ArcadeTrophyRarity>[
                      ArcadeTrophyRarity.normal,
                      ArcadeTrophyRarity.bronze,
                      ArcadeTrophyRarity.silver,
                      ArcadeTrophyRarity.gold,
                      ArcadeTrophyRarity.platinum,
                      ArcadeTrophyRarity.rainbow,
                    ]) ...<Widget>[
                      const SizedBox(width: 4),
                      _RarityFilterPill(
                        label: rarity.label,
                        selected: _trophyRarityFilter == rarity.rawType,
                        color: Color(rarity.accentColorValue),
                        onTap: () => setState(() {
                          _trophyRarityFilter = rarity.rawType;
                          _trophyPage = 0;
                        }),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: GridView.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 4.5,
            ),
            itemCount: trophyPageItems.length,
            itemBuilder: (context, idx) {
              final t = trophyPageItems[idx];
              final selected = _loadout.trophyId == t.id;
              return GestureDetector(
                onTap: () {
                  _sfx(SfxKind.confirm);
                  _emitLoadout(
                    _loadout.copyWith(
                      trophyId: t.id,
                      trophyName: t.name,
                      trophyRareType: t.rareType,
                    ),
                  );
                },
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: selected
                          ? ArcadeXversePalette.xverseCyan
                          : const Color(0x660F1B33),
                      width: selected ? 2.5 : 1.2,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        ArcadeSprite(
                          atlas: _atlas,
                          textureKey: ArcadeHeaderPresets.trophyRankSheet,
                          crop: ArcadeHeaderPresets.trophyRarityCrop(t.rareType),
                          fit: BoxFit.fill,
                          fallback: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: <Color>[
                                  Color.lerp(
                                    Color(t.rarity.accentColorValue),
                                    ArcadeXversePalette.xverseWhite,
                                    0.45,
                                  )!,
                                  ArcadeXversePalette.xverseWhite,
                                ],
                              ),
                            ),
                          ),
                        ),
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: ArcadeOutlinedText(
                              t.name,
                              fontSize: compact ? 11 : 13,
                              fillColor: ArcadeXversePalette.xverseInk,
                              outlineColor: ArcadeXversePalette.xverseWhite,
                              outlineWidth: 2.5,
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // --- TAB 4: STAGE & MECHANICAL PLAY OPTIONS ---
  Widget _buildStageAndOptionsTab(bool compact) {
    final stagePageSize = compact ? 3 : 4;
    final stageTotalPages =
        math.max(1, (_stages.length + stagePageSize - 1) ~/ stagePageSize);
    final safeStagePage = _stagePage.clamp(0, stageTotalPages - 1);
    final sStart = safeStagePage * stagePageSize;
    final sEnd = math.min(_stages.length, sStart + stagePageSize);
    final visibleStages = sStart < _stages.length
        ? _stages.sublist(sStart, sEnd)
        : const <ArcadeStageEntry>[];

    return SingleChildScrollView(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
        // A000/stage Picker Row
        Row(
          children: <Widget>[
            _SectionMiniHeader(
              title: 'STAGE (${_stages.length})',
              accent: ArcadeXversePalette.xverseCyan,
            ),
            const Spacer(),
            _CompactPager(
              page: safeStagePage,
              totalPages: stageTotalPages,
              onPageChanged: (p) => setState(() => _stagePage = p),
            ),
          ],
        ),
        const SizedBox(height: 5),
        LayoutBuilder(
          builder: (context, stageConstraints) {
            const double stageAspect = 960.0 / 450.0;
            const double spacing = 6.0;
            const double tileChromeH = 26.0;
            final slotCount = math.max(1, stagePageSize);
            final availW = stageConstraints.maxWidth.isFinite
                ? stageConstraints.maxWidth
                : 600.0;
            final tileW = math.max(
              64.0,
              (availW - spacing * (slotCount - 1)) / slotCount,
            );
            final imageH = (tileW / stageAspect).clamp(48.0, 132.0);
            final tileH = imageH + tileChromeH;
            return SizedBox(
              height: tileH,
              child: Row(
                children: <Widget>[
                  for (int i = 0; i < slotCount; i++) ...<Widget>[
                    if (i > 0) const SizedBox(width: spacing),
                    if (i < visibleStages.length)
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            _sfx(SfxKind.confirm);
                            _emitLoadout(
                              _loadout.copyWith(stageId: visibleStages[i].id),
                            );
                          },
                          child: _CatalogThumbnailTile(
                            selected: _loadout.stageId == visibleStages[i].id,
                            label: visibleStages[i].name,
                            badge: 'STG',
                            child: ArcadeSprite(
                              atlas: _atlas,
                              textureKey: visibleStages[i].imageDdsRelPath,
                              fit: BoxFit.cover,
                              fallback: const _StageFallbackBanner(),
                            ),
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                  ],
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 10),

        // --- AUDIO VOLUME CONTROLS (ZERO Material Slider!) ---
        const _SectionMiniHeader(
          title: 'AUDIO · 音量設定',
          accent: ArcadeXversePalette.xverseYellow,
        ),
        const SizedBox(height: 6),

        // BGM Volume (0% – 100%, step 5%)
        _ArcadeMechanicalStepperBar(
          key: const Key('userbox_stepper_bgm_volume'),
          decrementKey: const Key('userbox_bgm_vol_dec'),
          incrementKey: const Key('userbox_bgm_vol_inc'),
          label: 'BGM VOLUME',
          subtitle: '背景音乐音量',
          valueLabel: '${(_settings.bgmVolume.clamp(0.0, 1.0) * 100).round()}%',
          normalizedValue: _settings.bgmVolume.clamp(0.0, 1.0),
          segments: 20,
          accentColor: ArcadeXversePalette.xverseCyan,
          onDecrement: () => _emitBgmVolume(_settings.bgmVolume - 0.05),
          onIncrement: () => _emitBgmVolume(_settings.bgmVolume + 0.05),
          onSelectNormalized: (t) =>
              _emitBgmVolume((t * 20.0).round() * 0.05),
        ),
        const SizedBox(height: 6),

        // SFX Volume (0% – 100%, step 5%, plays tap preview chime on change)
        _ArcadeMechanicalStepperBar(
          key: const Key('userbox_stepper_sfx_volume'),
          decrementKey: const Key('userbox_sfx_vol_dec'),
          incrementKey: const Key('userbox_sfx_vol_inc'),
          label: 'SFX VOLUME',
          subtitle: '按键音音量',
          valueLabel: '${(_settings.sfxVolume.clamp(0.0, 1.0) * 100).round()}%',
          normalizedValue: _settings.sfxVolume.clamp(0.0, 1.0),
          segments: 20,
          accentColor: ArcadeXversePalette.xverseYellow,
          onDecrement: () => _emitSfxVolume(_settings.sfxVolume - 0.05),
          onIncrement: () => _emitSfxVolume(_settings.sfxVolume + 0.05),
          onSelectNormalized: (t) =>
              _emitSfxVolume((t * 20.0).round() * 0.05),
        ),
        const SizedBox(height: 10),

        // --- MECHANICAL PLAY OPTION STEPPERS (ZERO Material Slider / Switch!) ---
        const _SectionMiniHeader(
          title: 'PLAY OPTIONS',
          accent: ArcadeXversePalette.xverseCyan,
        ),
        const SizedBox(height: 6),

        // 1. Note Speed (1.0 – 12.0)
        _ArcadeMechanicalStepperBar(
          key: const Key('userbox_stepper_note_speed'),
          decrementKey: const Key('userbox_note_speed_dec'),
          incrementKey: const Key('userbox_note_speed_inc'),
          label: 'NOTE SPEED',
          valueLabel: _settings.noteSpeed.clamp(1.0, 12.0).toStringAsFixed(2),
          normalizedValue:
              ((_settings.noteSpeed.clamp(1.0, 12.0) - 1.0) / 11.0)
                  .clamp(0.0, 1.0),
          segments: 22,
          accentColor: ArcadeXversePalette.xverseYellow,
          onDecrement: () {
            _sfx(SfxKind.diffSwitch);
            final next = (_settings.noteSpeed - 0.25).clamp(1.0, 12.0);
            _emitSettings(_settings.copyWith(noteSpeed: next));
          },
          onIncrement: () {
            _sfx(SfxKind.diffSwitch);
            final next = (_settings.noteSpeed + 0.25).clamp(1.0, 12.0);
            _emitSettings(_settings.copyWith(noteSpeed: next));
          },
          onSelectNormalized: (t) {
            _sfx(SfxKind.diffSwitch);
            final stepped = (1.0 + (t * 22.0).round() * 0.5).clamp(1.0, 12.0);
            _emitSettings(_settings.copyWith(noteSpeed: stepped));
          },
        ),
        const SizedBox(height: 6),

        // 2. Field Wall / Shutter Cover (0% – 60%)
        _ArcadeMechanicalStepperBar(
          key: const Key('userbox_stepper_field_wall'),
          decrementKey: const Key('userbox_field_wall_dec'),
          incrementKey: const Key('userbox_field_wall_inc'),
          label: 'FIELD WALL',
          valueLabel:
              '${(_settings.trackCoverRatio.clamp(0.0, 0.60) * 100).round()}%',
          normalizedValue:
              (_settings.trackCoverRatio.clamp(0.0, 0.60) / 0.60)
                  .clamp(0.0, 1.0),
          segments: 12,
          accentColor: ArcadeXversePalette.xverseCyan,
          onDecrement: () {
            _sfx(SfxKind.diffSwitch);
            final next = (_settings.trackCoverRatio - 0.05).clamp(0.0, 0.60);
            _emitSettings(_settings.copyWith(trackCoverRatio: next));
          },
          onIncrement: () {
            _sfx(SfxKind.diffSwitch);
            final next = (_settings.trackCoverRatio + 0.05).clamp(0.0, 0.60);
            _emitSettings(_settings.copyWith(trackCoverRatio: next));
          },
          onSelectNormalized: (t) {
            _sfx(SfxKind.diffSwitch);
            final stepped = ((t * 12.0).round() * 0.05).clamp(0.0, 0.60);
            _emitSettings(_settings.copyWith(trackCoverRatio: stepped));
          },
        ),
        const SizedBox(height: 6),

        // 3. Mirror, AutoPlay, Fast/Late mechanical toggles
        Row(
          children: <Widget>[
            Expanded(
              child: _ArcadeMechanicalToggleRow(
                label: 'MIRROR',
                value: _settings.mirrorChart,
                onChanged: (v) {
                  _sfx(SfxKind.diffSwitch);
                  _emitSettings(_settings.copyWith(mirrorChart: v));
                },
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _ArcadeMechanicalToggleRow(
                label: 'AUTOPLAY',
                value: _settings.autoPlay,
                activeColor: ArcadeXversePalette.xverseMagenta,
                onChanged: (v) {
                  _sfx(SfxKind.diffSwitch);
                  _emitSettings(_settings.copyWith(autoPlay: v));
                },
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _ArcadeMechanicalToggleRow(
                label: 'FAST/LATE',
                value: _settings.showFastLate,
                activeColor: ArcadeXversePalette.xverseCyan,
                onChanged: (v) {
                  _sfx(SfxKind.diffSwitch);
                  _emitSettings(_settings.copyWith(showFastLate: v));
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),

        // 4. Auto Air & Windows Exclusive Fullscreen mechanical toggles
        Row(
          children: <Widget>[
            Expanded(
              child: _ArcadeMechanicalToggleRow(
                key: const Key('userbox_toggle_auto_air'),
                label: 'AUTO AIR',
                value: _settings.autoAir,
                activeColor: ArcadeXversePalette.xverseCyan,
                onChanged: (v) {
                  _sfx(SfxKind.diffSwitch);
                  _emitSettings(_settings.copyWith(autoAir: v));
                },
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _ArcadeMechanicalToggleRow(
                key: const Key('userbox_toggle_win_fullscreen'),
                label: 'WIN FULLSCREEN · 独占全屏',
                value: _settings.windowsExclusiveFullscreen,
                activeColor: ArcadeXversePalette.xverseGold,
                onChanged: (v) {
                  _sfx(SfxKind.diffSwitch);
                  _emitSettings(
                    _settings.copyWith(windowsExclusiveFullscreen: v),
                  );
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),

        // 5. Air Input Mode 3-way mechanical selector
        _ArcadeAirModeSelector(
          mode: _settings.airInputMode,
          onChanged: (mode) {
            _sfx(SfxKind.diffSwitch);
            _emitSettings(_settings.copyWith(airInputMode: mode));
          },
        ),
        const SizedBox(height: 10),

        // 5.5. Authentic CHUNITHM Judge Display Options (`判定表示設定`)
        const _SectionMiniHeader(
          title: 'JUDGE DISPLAY · 判定表示設定',
          accent: ArcadeXversePalette.xverseGold,
        ),
        const SizedBox(height: 6),
        _ArcadeOptionSegmentSelector<JudgePosition>(
          label: '判定位置',
          accentColor: ArcadeXversePalette.xverseYellow,
          activeTextColor: ArcadeXversePalette.xverseInk,
          value: _settings.judgePosition,
          options: const <(JudgePosition, String, Key)>[
            (JudgePosition.bottom, '地', Key('userbox_judge_pos_bottom')),
            (JudgePosition.low, '下', Key('userbox_judge_pos_low')),
            (JudgePosition.center, '中', Key('userbox_judge_pos_center')),
            (JudgePosition.high, '上', Key('userbox_judge_pos_high')),
            (JudgePosition.top, '天', Key('userbox_judge_pos_top')),
          ],
          onChanged: (pos) {
            _sfx(SfxKind.diffSwitch);
            _emitSettings(_settings.copyWith(judgePosition: pos));
          },
        ),
        const SizedBox(height: 6),
        _ArcadeOptionSegmentSelector<JudgeDisplayMode>(
          label: '判定表示',
          accentColor: ArcadeXversePalette.xverseCyan,
          activeTextColor: ArcadeXversePalette.xverseWhite,
          value: _settings.judgeDisplayMode,
          options: const <(JudgeDisplayMode, String, Key)>[
            (JudgeDisplayMode.all, '全部', Key('userbox_judge_disp_all')),
            (
              JudgeDisplayMode.justiceAndBelow,
              'J以下',
              Key('userbox_judge_disp_justiceAndBelow'),
            ),
            (
              JudgeDisplayMode.attackAndBelow,
              'A以下',
              Key('userbox_judge_disp_attackAndBelow'),
            ),
            (JudgeDisplayMode.off, 'OFF', Key('userbox_judge_disp_off')),
          ],
          onChanged: (mode) {
            _sfx(SfxKind.diffSwitch);
            _emitSettings(_settings.copyWith(judgeDisplayMode: mode));
          },
        ),
        const SizedBox(height: 6),
        _ArcadeOptionSegmentSelector<FastLateDisplayMode>(
          label: 'FAST/LATE',
          accentColor: ArcadeXversePalette.xverseSky,
          activeTextColor: ArcadeXversePalette.xverseWhite,
          value: _settings.effectiveFastLateDisplayMode,
          options: const <(FastLateDisplayMode, String, Key)>[
            (FastLateDisplayMode.off, 'OFF', Key('userbox_fastlate_off')),
            (
              FastLateDisplayMode.justiceAndBelow,
              'J以下',
              Key('userbox_fastlate_justiceAndBelow'),
            ),
            (FastLateDisplayMode.all, '含JC', Key('userbox_fastlate_all')),
            (
              FastLateDisplayMode.attackAndBelow,
              'A以下',
              Key('userbox_fastlate_attackAndBelow'),
            ),
          ],
          onChanged: (mode) {
            _sfx(SfxKind.diffSwitch);
            _emitSettings(_settings.copyWith(fastLateDisplayMode: mode));
          },
        ),
        const SizedBox(height: 6),
        _ArcadeOptionSegmentSelector<FieldInfoDisplayMode>(
          label: '轨道信息',
          accentColor: ArcadeXversePalette.xverseGold,
          activeTextColor: ArcadeXversePalette.xverseInk,
          value: _settings.fieldInfoDisplayMode,
          options: const <(FieldInfoDisplayMode, String, Key)>[
            (
              FieldInfoDisplayMode.combo,
              'COMBO',
              Key('userbox_field_info_combo'),
            ),
            (
              FieldInfoDisplayMode.scoreBorderSssPlus,
              'SSS+',
              Key('userbox_field_info_scoreBorderSssPlus'),
            ),
            (
              FieldInfoDisplayMode.scoreBorderSss,
              'SSS',
              Key('userbox_field_info_scoreBorderSss'),
            ),
            (
              FieldInfoDisplayMode.judgeCount,
              '判定数',
              Key('userbox_field_info_judgeCount'),
            ),
            (
              FieldInfoDisplayMode.off,
              'OFF',
              Key('userbox_field_info_off'),
            ),
          ],
          onChanged: (mode) {
            _sfx(SfxKind.diffSwitch);
            _emitSettings(_settings.copyWith(fieldInfoDisplayMode: mode));
          },
        ),
        const SizedBox(height: 6),
        _ArcadeMechanicalToggleRow(
          key: const Key('userbox_toggle_judge_stats_hud'),
          label: 'LIVE JUDGE STATS HUD · 实时判定统计 (JC/J/A/M)',
          value: _settings.showJudgeStatsHud,
          activeColor: ArcadeXversePalette.xverseYellow,
          onChanged: (v) {
            _sfx(SfxKind.diffSwitch);
            _emitSettings(_settings.copyWith(showJudgeStatsHud: v));
          },
        ),
        const SizedBox(height: 10),

        // 6. Layout & Scale Controls (Touchpad Mode + Slider/Hidden Touchpad + Track Width/Height + 1:1 Sync)
        Row(
          children: <Widget>[
            const _SectionMiniHeader(
              title: 'SLIDER & TRACK SIZE · 触控板与轨道尺寸',
              accent: ArcadeXversePalette.xverseYellow,
            ),
            const Spacer(),
            GestureDetector(
              key: const Key('userbox_btn_sync_track_slider'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                _sfx(SfxKind.confirm);
                _emitSettings(
                  _settings.copyWith(
                    highwayWidthRatio: _settings.hiddenTouchpadMode
                        ? _settings.hiddenTouchpadWidthRatio
                        : _settings.sliderWidthRatio,
                  ),
                );
              },
              child: ArcadeParallelogramStrip(
                skewOffset: 7,
                color: (_settings.highwayWidthRatio -
                                (_settings.hiddenTouchpadMode
                                    ? _settings.hiddenTouchpadWidthRatio
                                    : _settings.sliderWidthRatio))
                            .abs() <
                        0.005
                    ? ArcadeXversePalette.xverseYellow
                    : ArcadeXversePalette.xverseCyan,
                borderColor: ArcadeXversePalette.xverseNavyOutline,
                borderWidth: 1.5,
                showStripes: false,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 3,
                ),
                child: const Text(
                  '对齐触控板 / SYNC 1:1',
                  style: TextStyle(
                    color: ArcadeXversePalette.xverseInk,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),

        // 6.0 Touchpad Mode Selector: DECK (physical slider) vs HIDDEN (zero-space immersive)
        _ArcadeOptionSegmentSelector<bool>(
          label: 'TOUCHPAD MODE',
          accentColor: ArcadeXversePalette.xverseCyan,
          activeTextColor: ArcadeXversePalette.xverseWhite,
          value: _settings.hiddenTouchpadMode,
          options: const <(bool, String, Key)>[
            (false, 'DECK · 实体手台', Key('userbox_touchpad_mode_deck')),
            (true, 'HIDDEN · 隐藏触摸板', Key('userbox_touchpad_mode_hidden')),
          ],
          onChanged: (hidden) {
            _sfx(SfxKind.diffSwitch);
            _emitSettings(_settings.copyWith(hiddenTouchpadMode: hidden));
          },
        ),
        const SizedBox(height: 6),

        if (_settings.hiddenTouchpadMode) ...<Widget>[
          // 6.1H Hidden Touchpad Judge Line Bottom Ratio (6% – 35%, step 2%, default 12%)
          _ArcadeMechanicalStepperBar(
            key: const Key('userbox_stepper_hidden_judge_line'),
            decrementKey: const Key('userbox_hidden_judge_line_dec'),
            incrementKey: const Key('userbox_hidden_judge_line_inc'),
            label: 'JUDGE LINE Y',
            subtitle: '判定线高度',
            valueLabel:
                '${(_settings.hiddenTouchpadJudgeLineBottomRatio * 100).round()}%',
            normalizedValue: ((_settings.hiddenTouchpadJudgeLineBottomRatio -
                        ChuniLayoutMath
                            .minHiddenTouchpadJudgeLineBottomRatio) /
                    (ChuniLayoutMath.maxHiddenTouchpadJudgeLineBottomRatio -
                        ChuniLayoutMath
                            .minHiddenTouchpadJudgeLineBottomRatio))
                .clamp(0.0, 1.0),
            segments: 15,
            accentColor: ArcadeXversePalette.xverseYellow,
            onDecrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.hiddenTouchpadJudgeLineBottomRatio - 0.02)
                    .toStringAsFixed(2),
              );
              _emitSettings(
                _settings.copyWith(hiddenTouchpadJudgeLineBottomRatio: next),
              );
            },
            onIncrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.hiddenTouchpadJudgeLineBottomRatio + 0.02)
                    .toStringAsFixed(2),
              );
              _emitSettings(
                _settings.copyWith(hiddenTouchpadJudgeLineBottomRatio: next),
              );
            },
            onSelectNormalized: (t) {
              _sfx(SfxKind.diffSwitch);
              final stepped = double.parse(
                (ChuniLayoutMath.minHiddenTouchpadJudgeLineBottomRatio +
                        (t * 14.5).round() * 0.02)
                    .toStringAsFixed(2),
              );
              _emitSettings(
                _settings.copyWith(hiddenTouchpadJudgeLineBottomRatio: stepped),
              );
            },
          ),
          const SizedBox(height: 6),

          // 6.2H Hidden Touchpad Height (15% – 85%, step 5%, default 38%)
          _ArcadeMechanicalStepperBar(
            key: const Key('userbox_stepper_hidden_touch_height'),
            decrementKey: const Key('userbox_hidden_touch_height_dec'),
            incrementKey: const Key('userbox_hidden_touch_height_inc'),
            label: 'TOUCH HEIGHT',
            subtitle: '触控区高度',
            valueLabel:
                '${(_settings.hiddenTouchpadHeightRatio * 100).round()}%',
            normalizedValue: ((_settings.hiddenTouchpadHeightRatio -
                        ChuniLayoutMath.minHiddenTouchpadHeightRatio) /
                    (ChuniLayoutMath.maxHiddenTouchpadHeightRatio -
                        ChuniLayoutMath.minHiddenTouchpadHeightRatio))
                .clamp(0.0, 1.0),
            segments: 14,
            accentColor: ArcadeXversePalette.xverseCyan,
            onDecrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.hiddenTouchpadHeightRatio - 0.05).toStringAsFixed(2),
              );
              _emitSettings(_settings.copyWith(hiddenTouchpadHeightRatio: next));
            },
            onIncrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.hiddenTouchpadHeightRatio + 0.05).toStringAsFixed(2),
              );
              _emitSettings(_settings.copyWith(hiddenTouchpadHeightRatio: next));
            },
            onSelectNormalized: (t) {
              _sfx(SfxKind.diffSwitch);
              final stepped = double.parse(
                (ChuniLayoutMath.minHiddenTouchpadHeightRatio +
                        (t * 14.0).round() * 0.05)
                    .toStringAsFixed(2),
              );
              _emitSettings(
                _settings.copyWith(hiddenTouchpadHeightRatio: stepped),
              );
            },
          ),
          const SizedBox(height: 6),

          // 6.3H Hidden Touchpad Width (50% – 100%, step 5%, default 100%)
          _ArcadeMechanicalStepperBar(
            key: const Key('userbox_stepper_hidden_touch_width'),
            decrementKey: const Key('userbox_hidden_touch_width_dec'),
            incrementKey: const Key('userbox_hidden_touch_width_inc'),
            label: 'TOUCH WIDTH',
            subtitle: '触控区宽度',
            valueLabel:
                '${(_settings.hiddenTouchpadWidthRatio * 100).round()}%',
            normalizedValue: ((_settings.hiddenTouchpadWidthRatio -
                        ChuniLayoutMath.minHiddenTouchpadWidthRatio) /
                    (ChuniLayoutMath.maxHiddenTouchpadWidthRatio -
                        ChuniLayoutMath.minHiddenTouchpadWidthRatio))
                .clamp(0.0, 1.0),
            segments: 10,
            accentColor: ArcadeXversePalette.xverseGold,
            onDecrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.hiddenTouchpadWidthRatio - 0.05).toStringAsFixed(2),
              );
              _emitSettings(_settings.copyWith(hiddenTouchpadWidthRatio: next));
            },
            onIncrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.hiddenTouchpadWidthRatio + 0.05).toStringAsFixed(2),
              );
              _emitSettings(_settings.copyWith(hiddenTouchpadWidthRatio: next));
            },
            onSelectNormalized: (t) {
              _sfx(SfxKind.diffSwitch);
              final stepped = double.parse(
                (ChuniLayoutMath.minHiddenTouchpadWidthRatio +
                        (t * 10.0).round() * 0.05)
                    .toStringAsFixed(2),
              );
              _emitSettings(
                _settings.copyWith(hiddenTouchpadWidthRatio: stepped),
              );
            },
          ),
          const SizedBox(height: 6),

          // 6.4H Hidden Touchpad Bottom Offset (0% – 30%, step 2%, default 0%)
          _ArcadeMechanicalStepperBar(
            key: const Key('userbox_stepper_hidden_touch_bottom'),
            decrementKey: const Key('userbox_hidden_touch_bottom_dec'),
            incrementKey: const Key('userbox_hidden_touch_bottom_inc'),
            label: 'TOUCH BOTTOM',
            subtitle: '触控底边距',
            valueLabel:
                '${(_settings.hiddenTouchpadBottomOffsetRatio * 100).round()}%',
            normalizedValue: ((_settings.hiddenTouchpadBottomOffsetRatio -
                        ChuniLayoutMath.minHiddenTouchpadBottomOffsetRatio) /
                    (ChuniLayoutMath.maxHiddenTouchpadBottomOffsetRatio -
                        ChuniLayoutMath.minHiddenTouchpadBottomOffsetRatio))
                .clamp(0.0, 1.0),
            segments: 15,
            accentColor: ArcadeXversePalette.xverseSky,
            onDecrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.hiddenTouchpadBottomOffsetRatio - 0.02)
                    .toStringAsFixed(2),
              );
              _emitSettings(
                _settings.copyWith(hiddenTouchpadBottomOffsetRatio: next),
              );
            },
            onIncrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.hiddenTouchpadBottomOffsetRatio + 0.02)
                    .toStringAsFixed(2),
              );
              _emitSettings(
                _settings.copyWith(hiddenTouchpadBottomOffsetRatio: next),
              );
            },
            onSelectNormalized: (t) {
              _sfx(SfxKind.diffSwitch);
              final stepped = double.parse(
                (ChuniLayoutMath.minHiddenTouchpadBottomOffsetRatio +
                        (t * 15.0).round() * 0.02)
                    .toStringAsFixed(2),
              );
              _emitSettings(
                _settings.copyWith(hiddenTouchpadBottomOffsetRatio: stepped),
              );
            },
          ),
          const SizedBox(height: 6),

          // 6.5H Hidden Touchpad Subtle Gameplay Guide Toggle
          _ArcadeMechanicalToggleRow(
            key: const Key('userbox_toggle_hidden_touch_guide'),
            label: 'TOUCH GUIDE · 游玩时显示范围引导线',
            value: _settings.showHiddenTouchpadGuide,
            activeColor: ArcadeXversePalette.xverseCyan,
            onChanged: (v) {
              _sfx(SfxKind.diffSwitch);
              _emitSettings(_settings.copyWith(showHiddenTouchpadGuide: v));
            },
          ),
          const SizedBox(height: 6),
        ] else ...<Widget>[
          // 6.1 Slider Height (16% – 44%, step 2%, default 28%)
          _ArcadeMechanicalStepperBar(
            key: const Key('userbox_stepper_slider_height'),
            decrementKey: const Key('userbox_slider_height_dec'),
            incrementKey: const Key('userbox_slider_height_inc'),
            label: 'SLIDER HEIGHT',
            subtitle: '触控板高度',
            valueLabel: '${(_settings.sliderHeightRatio * 100).round()}%',
            normalizedValue: ((_settings.sliderHeightRatio -
                        ChuniLayoutMath.minSliderHeightRatio) /
                    (ChuniLayoutMath.maxSliderHeightRatio -
                        ChuniLayoutMath.minSliderHeightRatio))
                .clamp(0.0, 1.0),
            segments: 14,
            accentColor: ArcadeXversePalette.xverseYellow,
            onDecrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.sliderHeightRatio - 0.02)
                    .clamp(
                      ChuniLayoutMath.minSliderHeightRatio,
                      ChuniLayoutMath.maxSliderHeightRatio,
                    )
                    .toStringAsFixed(2),
              );
              _emitSettings(_settings.copyWith(sliderHeightRatio: next));
            },
            onIncrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.sliderHeightRatio + 0.02)
                    .clamp(
                      ChuniLayoutMath.minSliderHeightRatio,
                      ChuniLayoutMath.maxSliderHeightRatio,
                    )
                    .toStringAsFixed(2),
              );
              _emitSettings(_settings.copyWith(sliderHeightRatio: next));
            },
            onSelectNormalized: (t) {
              _sfx(SfxKind.diffSwitch);
              final stepped = double.parse(
                (ChuniLayoutMath.minSliderHeightRatio +
                        (t * 14.0).round() * 0.02)
                    .clamp(
                      ChuniLayoutMath.minSliderHeightRatio,
                      ChuniLayoutMath.maxSliderHeightRatio,
                    )
                    .toStringAsFixed(2),
              );
              _emitSettings(_settings.copyWith(sliderHeightRatio: stepped));
            },
          ),
          const SizedBox(height: 6),

          // 6.2 Slider Width (65% – 100%, step 5%, default 100%)
          _ArcadeMechanicalStepperBar(
            key: const Key('userbox_stepper_slider_width'),
            decrementKey: const Key('userbox_slider_width_dec'),
            incrementKey: const Key('userbox_slider_width_inc'),
            label: 'SLIDER WIDTH',
            subtitle: '触控板宽度',
            valueLabel: '${(_settings.sliderWidthRatio * 100).round()}%',
            normalizedValue: ((_settings.sliderWidthRatio -
                        ChuniLayoutMath.minSliderWidthRatio) /
                    (ChuniLayoutMath.maxSliderWidthRatio -
                        ChuniLayoutMath.minSliderWidthRatio))
                .clamp(0.0, 1.0),
            segments: 7,
            accentColor: ArcadeXversePalette.xverseGold,
            onDecrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.sliderWidthRatio - 0.05)
                    .clamp(
                      ChuniLayoutMath.minSliderWidthRatio,
                      ChuniLayoutMath.maxSliderWidthRatio,
                    )
                    .toStringAsFixed(2),
              );
              _emitSettings(_settings.copyWith(sliderWidthRatio: next));
            },
            onIncrement: () {
              _sfx(SfxKind.diffSwitch);
              final next = double.parse(
                (_settings.sliderWidthRatio + 0.05)
                    .clamp(
                      ChuniLayoutMath.minSliderWidthRatio,
                      ChuniLayoutMath.maxSliderWidthRatio,
                    )
                    .toStringAsFixed(2),
              );
              _emitSettings(_settings.copyWith(sliderWidthRatio: next));
            },
            onSelectNormalized: (t) {
              _sfx(SfxKind.diffSwitch);
              final stepped = double.parse(
                (ChuniLayoutMath.minSliderWidthRatio + (t * 7.0).round() * 0.05)
                    .clamp(
                      ChuniLayoutMath.minSliderWidthRatio,
                      ChuniLayoutMath.maxSliderWidthRatio,
                    )
                    .toStringAsFixed(2),
              );
              _emitSettings(_settings.copyWith(sliderWidthRatio: stepped));
            },
          ),
          const SizedBox(height: 6),
        ],

        // 6.3 Upper Track Width (60% – 100%, step 5%, default 100% synced 1:1)
        _ArcadeMechanicalStepperBar(
          key: const Key('userbox_stepper_highway_width'),
          decrementKey: const Key('userbox_highway_width_dec'),
          incrementKey: const Key('userbox_highway_width_inc'),
          label: 'TRACK WIDTH',
          subtitle: '上方轨道宽度',
          valueLabel: '${(_settings.highwayWidthRatio * 100).round()}%',
          normalizedValue: ((_settings.highwayWidthRatio -
                      ChuniLayoutMath.minHighwayWidthRatio) /
                  (ChuniLayoutMath.maxHighwayWidthRatio -
                      ChuniLayoutMath.minHighwayWidthRatio))
              .clamp(0.0, 1.0),
          segments: 8,
          accentColor: ArcadeXversePalette.xverseCyan,
          onDecrement: () {
            _sfx(SfxKind.diffSwitch);
            final next = double.parse(
              (_settings.highwayWidthRatio - 0.05)
                  .clamp(
                    ChuniLayoutMath.minHighwayWidthRatio,
                    ChuniLayoutMath.maxHighwayWidthRatio,
                  )
                  .toStringAsFixed(2),
            );
            _emitSettings(_settings.copyWith(highwayWidthRatio: next));
          },
          onIncrement: () {
            _sfx(SfxKind.diffSwitch);
            final next = double.parse(
              (_settings.highwayWidthRatio + 0.05)
                  .clamp(
                    ChuniLayoutMath.minHighwayWidthRatio,
                    ChuniLayoutMath.maxHighwayWidthRatio,
                  )
                  .toStringAsFixed(2),
            );
            _emitSettings(_settings.copyWith(highwayWidthRatio: next));
          },
          onSelectNormalized: (t) {
            _sfx(SfxKind.diffSwitch);
            final stepped = double.parse(
              (ChuniLayoutMath.minHighwayWidthRatio + (t * 8.0).round() * 0.05)
                  .clamp(
                    ChuniLayoutMath.minHighwayWidthRatio,
                    ChuniLayoutMath.maxHighwayWidthRatio,
                  )
                  .toStringAsFixed(2),
            );
            _emitSettings(_settings.copyWith(highwayWidthRatio: stepped));
          },
        ),
        const SizedBox(height: 6),

        // 6.4 Upper Track Height / Size (65% – 115%, step 5%, default 100%)
        _ArcadeMechanicalStepperBar(
          key: const Key('userbox_stepper_highway_height'),
          decrementKey: const Key('userbox_highway_height_dec'),
          incrementKey: const Key('userbox_highway_height_inc'),
          label: 'TRACK HEIGHT',
          subtitle: '上方轨道大小',
          valueLabel: '${(_settings.highwayHeightRatio * 100).round()}%',
          normalizedValue: ((_settings.highwayHeightRatio -
                      ChuniLayoutMath.minHighwayHeightRatio) /
                  (ChuniLayoutMath.maxHighwayHeightRatio -
                      ChuniLayoutMath.minHighwayHeightRatio))
              .clamp(0.0, 1.0),
          segments: 10,
          accentColor: ArcadeXversePalette.xverseSky,
          onDecrement: () {
            _sfx(SfxKind.diffSwitch);
            final next = double.parse(
              (_settings.highwayHeightRatio - 0.05)
                  .clamp(
                    ChuniLayoutMath.minHighwayHeightRatio,
                    ChuniLayoutMath.maxHighwayHeightRatio,
                  )
                  .toStringAsFixed(2),
            );
            _emitSettings(_settings.copyWith(highwayHeightRatio: next));
          },
          onIncrement: () {
            _sfx(SfxKind.diffSwitch);
            final next = double.parse(
              (_settings.highwayHeightRatio + 0.05)
                  .clamp(
                    ChuniLayoutMath.minHighwayHeightRatio,
                    ChuniLayoutMath.maxHighwayHeightRatio,
                  )
                  .toStringAsFixed(2),
            );
            _emitSettings(_settings.copyWith(highwayHeightRatio: next));
          },
          onSelectNormalized: (t) {
            _sfx(SfxKind.diffSwitch);
            final stepped = double.parse(
              (ChuniLayoutMath.minHighwayHeightRatio +
                      (t * 10.0).round() * 0.05)
                  .clamp(
                    ChuniLayoutMath.minHighwayHeightRatio,
                    ChuniLayoutMath.maxHighwayHeightRatio,
                  )
                  .toStringAsFixed(2),
            );
            _emitSettings(_settings.copyWith(highwayHeightRatio: stepped));
          },
        ),
        const SizedBox(height: 6),

        // 6.5 Highway Tilt Angle (13.0° – 36.0°, step 0.5°, default 20.5°)
        _ArcadeMechanicalStepperBar(
          key: const Key('userbox_stepper_highway_tilt'),
          decrementKey: const Key('userbox_highway_tilt_dec'),
          incrementKey: const Key('userbox_highway_tilt_inc'),
          label: 'HIGHWAY TILT',
          subtitle: '轨道斜度 · 20.5° 默认',
          valueLabel: '${_settings.highwayTiltAngle.toStringAsFixed(1)}°',
          normalizedValue: ((_settings.highwayTiltAngle -
                      ChuniLayoutMath.minHighwayTiltAngle) /
                  (ChuniLayoutMath.maxHighwayTiltAngle -
                      ChuniLayoutMath.minHighwayTiltAngle))
              .clamp(0.0, 1.0),
          segments: 12,
          accentColor: ArcadeXversePalette.xverseYellow,
          onDecrement: () {
            _sfx(SfxKind.diffSwitch);
            final next = double.parse(
              (_settings.highwayTiltAngle -
                      ChuniLayoutMath.highwayTiltAngleStep)
                  .clamp(
                    ChuniLayoutMath.minHighwayTiltAngle,
                    ChuniLayoutMath.maxHighwayTiltAngle,
                  )
                  .toStringAsFixed(1),
            );
            _emitSettings(_settings.copyWith(highwayTiltAngle: next));
          },
          onIncrement: () {
            _sfx(SfxKind.diffSwitch);
            final next = double.parse(
              (_settings.highwayTiltAngle +
                      ChuniLayoutMath.highwayTiltAngleStep)
                  .clamp(
                    ChuniLayoutMath.minHighwayTiltAngle,
                    ChuniLayoutMath.maxHighwayTiltAngle,
                  )
                  .toStringAsFixed(1),
            );
            _emitSettings(_settings.copyWith(highwayTiltAngle: next));
          },
          onSelectNormalized: (t) {
            _sfx(SfxKind.diffSwitch);
            final raw = ChuniLayoutMath.minHighwayTiltAngle +
                (t * 46.0).round() * ChuniLayoutMath.highwayTiltAngleStep;
            final stepped = double.parse(
              raw
                  .clamp(
                    ChuniLayoutMath.minHighwayTiltAngle,
                    ChuniLayoutMath.maxHighwayTiltAngle,
                  )
                  .toStringAsFixed(1),
            );
            _emitSettings(_settings.copyWith(highwayTiltAngle: stepped));
          },
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: <(double, String, Key, Color)>[
            (
              13.5,
              '13.5° 低趴',
              const Key('userbox_highway_tilt_preset_low'),
              ArcadeXversePalette.xverseCyan,
            ),
            (
              ChuniLayoutMath.authenticHighwayTiltPreset,
              '15.8° 街机',
              const Key('userbox_highway_tilt_reset_arcade'),
              ArcadeXversePalette.xverseSky,
            ),
            (
              ChuniLayoutMath.defaultHighwayTiltAngle,
              '20.5° 默认',
              const Key('userbox_highway_tilt_reset_default'),
              ArcadeXversePalette.xverseYellow,
            ),
            (
              26.0,
              '26.0° 陡倾',
              const Key('userbox_highway_tilt_preset_steep'),
              ArcadeXversePalette.xverseMagenta,
            ),
            (
              35.0,
              '35.0° 俯视',
              const Key('userbox_highway_tilt_preset_flat'),
              const Color(0xFF8B5CF6),
            ),
          ].map((preset) {
            final (angle, label, key, color) = preset;
            final selected = (_settings.highwayTiltAngle - angle).abs() < 0.05;
            final isLightBg = color == ArcadeXversePalette.xverseYellow;
            return GestureDetector(
              key: key,
              behavior: HitTestBehavior.opaque,
              onTap: () {
                _sfx(SfxKind.confirm);
                _emitSettings(_settings.copyWith(highwayTiltAngle: angle));
              },
              child: ArcadeParallelogramStrip(
                skewOffset: 6,
                color: selected ? color : ArcadeXversePalette.xverseOffWhite,
                borderColor: ArcadeXversePalette.xverseNavyOutline,
                borderWidth: selected ? 1.8 : 1.2,
                showStripes: false,
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                child: Text(
                  label,
                  style: TextStyle(
                    color: selected
                        ? (isLightBg
                            ? ArcadeXversePalette.xverseInk
                            : ArcadeXversePalette.xverseWhite)
                        : ArcadeXversePalette.xverseInk,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        ],
      ),
    );
  }

  Widget _buildSearchAndPaginationBar({
    required String hint,
    required int page,
    required int totalPages,
    required bool compact,
    required ValueChanged<int> onPageChanged,
  }) {
    final hasOverlay = Overlay.maybeOf(context) != null;
    return Row(
      children: <Widget>[
        Expanded(
          child: Container(
            height: compact ? 30 : 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: ArcadeXversePalette.xverseOffWhite,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: ArcadeXversePalette.xverseCyan,
                width: 1.6,
              ),
            ),
            child: Row(
              children: <Widget>[
                const Text(
                  'SEARCH',
                  style: TextStyle(
                    color: Color(0xFF0284C7),
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: <Widget>[
                      if (_searchQuery.isEmpty)
                        Text(
                          hint,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF64748B),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      EditableText(
                        controller: _searchController,
                        focusNode: _searchFocusNode,
                        style: const TextStyle(
                          color: ArcadeXversePalette.xverseInk,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                        cursorColor: ArcadeXversePalette.xverseCyan,
                        backgroundCursorColor: ArcadeXversePalette.xverseSilver,
                        enableInteractiveSelection: hasOverlay,
                      ),
                    ],
                  ),
                ),
                if (_searchQuery.isNotEmpty)
                  GestureDetector(
                    onTap: () => _searchController.clear(),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        '✕',
                        style: TextStyle(
                          color: ArcadeXversePalette.xverseInk,
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        _CompactPager(
          page: page,
          totalPages: totalPages,
          onPageChanged: onPageChanged,
          showJumpEnds: true,
        ),
      ],
    );
  }

  Widget _buildBottomActionDock(bool compact) {
    final dockH = compact ? 42.0 : 52.0;
    return SizedBox(
      key: const Key('userbox_bottom_dock'),
      height: dockH,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          ArcadeTactileButton(
            onPressed: () {
              _sfx(SfxKind.cancel);
              widget.onClose?.call();
            },
            primaryColor: ArcadeXversePalette.xverseWhite,
            secondaryColor: ArcadeXversePalette.xverseSilver,
            borderColor: ArcadeXversePalette.xverseNavyOutline,
            glowColor: ArcadeXversePalette.xverseCyan,
            height: dockH,
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 22 : 34,
              vertical: compact ? 6 : 8,
            ),
            semanticLabel: 'Close UserBox',
            child: Center(
              child: Text(
                'CLOSE',
                style: TextStyle(
                  color: ArcadeXversePalette.xverseInk,
                  fontSize: compact ? 14 : 18,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.4,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ArcadeParallelogramStrip(
              skewOffset: 12,
              color: const Color(0xE8FFFFFF),
              borderColor: ArcadeXversePalette.xverseCyan,
              borderWidth: 1.6,
              showStripes: false,
              height: dockH - 4,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Center(
                child: Text(
                  'SPEED ${_settings.noteSpeed.toStringAsFixed(2)}  •  WALL ${(_settings.trackCoverRatio * 100).round()}%  •  ${_settings.mirrorChart ? "MIRROR" : "NORMAL"}  •  ${_settings.autoPlay ? "AUTO" : (_settings.autoAir ? "AUTO AIR" : "MANUAL")}${compact ? "" : "  •  BGM ${(_settings.bgmVolume * 100).round()}% / SFX ${(_settings.sfxVolume * 100).round()}%"}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: ArcadeXversePalette.xverseInk,
                    fontSize: compact ? 10 : 12.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.7,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          ArcadeTactileButton(
            onPressed: () {
              _sfx(SfxKind.confirm);
              widget.onStartPlay?.call();
            },
            primaryColor: ArcadeXversePalette.xverseYellow,
            secondaryColor: ArcadeXversePalette.xverseGold,
            borderColor: ArcadeXversePalette.xverseNavyOutline,
            glowColor: ArcadeXversePalette.xverseCyan,
            height: dockH,
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 26 : 44,
              vertical: compact ? 6 : 8,
            ),
            semanticLabel: 'Play Start',
            child: Center(
              child: Text(
                'PLAY / START ▶',
                style: TextStyle(
                  color: ArcadeXversePalette.xverseInk,
                  fontSize: compact ? 14 : 19,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.6,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // --- Deterministic fallback seed lists when offline/empty ---
  static List<ArcadeCharacterPortraitEntry> _defaultCharacters() =>
      const <ArcadeCharacterPortraitEntry>[
        ArcadeCharacterPortraitEntry(
          id: 0,
          folderName: 'ddsImage000000',
          name: 'CHUNI PENGUIN',
          fullDdsRelPath:
              'data/A000/ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds',
          bustDdsRelPath:
              'data/A000/ddsImage/ddsImage000000/CHU_UI_Character_0000_00_01.dds',
          iconDdsRelPath:
              'data/A000/ddsImage/ddsImage000000/CHU_UI_Character_0000_00_02.dds',
        ),
        ArcadeCharacterPortraitEntry(
          id: 10,
          folderName: 'ddsImage000010',
          name: 'SERAPHIM',
          fullDdsRelPath:
              'data/A000/ddsImage/ddsImage000010/CHU_UI_Character_0001_00_00.dds',
          bustDdsRelPath:
              'data/A000/ddsImage/ddsImage000010/CHU_UI_Character_0001_00_01.dds',
          iconDdsRelPath:
              'data/A000/ddsImage/ddsImage000010/CHU_UI_Character_0001_00_02.dds',
        ),
      ];

  static List<ArcadeNamePlateEntry> _defaultNamePlates() =>
      const <ArcadeNamePlateEntry>[
        ArcadeNamePlateEntry(
          id: 1,
          folderName: 'namePlate00000001',
          name: 'NORMAL X-VERSE',
          ddsRelPath:
              'data/A000/namePlate/namePlate00000001/CHU_UI_NamePlate_00000001.dds',
          defaultHave: true,
        ),
      ];

  static List<ArcadeTrophyEntry> _defaultTrophies() =>
      const <ArcadeTrophyEntry>[
        ArcadeTrophyEntry(
          id: 0,
          folderName: 'trophy000000',
          name: 'NEW COMER',
          rareType: 0,
          defaultHave: true,
        ),
        ArcadeTrophyEntry(
          id: 1,
          folderName: 'trophy000001',
          name: 'CHUNITHM X-VERSE',
          rareType: 4,
          defaultHave: true,
        ),
      ];

  static List<ArcadeStageEntry> _defaultStages() => const <ArcadeStageEntry>[
        ArcadeStageEntry(
          id: 11,
          folderName: 'stage000011',
          name: 'CHUNITHM VERSE',
          imageDdsRelPath: 'data/A000/stage/stage000011/CHU_UI_Stage_00011.dds',
        ),
        ArcadeStageEntry(
          id: 24201,
          folderName: 'stage024201',
          name: 'Diverse System',
          imageDdsRelPath: 'data/A000/stage/stage024201/CHU_UI_Stage_24201.dds',
        ),
      ];
}

// ---------------------------------------------------------------------------
// Custom Pure-Widgets.dart Arcade Sub-Components (ZERO Material!)
// ---------------------------------------------------------------------------

class _UserBoxSunlitScrimPainter extends CustomPainter {
  const _UserBoxSunlitScrimPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // 100% opaque sunlit X-VERSE backdrop so underlying Song Select text never bleeds through.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFFFFFCE0),
            Color(0xFFF4FBFF),
            Color(0xFFD8F4FF),
          ],
        ).createShader(rect),
    );
    // Diagonal bright X-VERSE geometric rays
    final ray1 = Path()
      ..moveTo(size.width * 0.12, 0)
      ..lineTo(size.width * 0.34, 0)
      ..lineTo(size.width * 0.14, size.height)
      ..lineTo(-size.width * 0.08, size.height)
      ..close();
    canvas.drawPath(
      ray1,
      Paint()..color = ArcadeXversePalette.xverseYellow.withValues(alpha: 0.24),
    );
    final ray2 = Path()
      ..moveTo(size.width * 0.72, 0)
      ..lineTo(size.width * 0.96, 0)
      ..lineTo(size.width * 0.76, size.height)
      ..lineTo(size.width * 0.52, size.height)
      ..close();
    canvas.drawPath(
      ray2,
      Paint()..color = ArcadeXversePalette.xverseCyan.withValues(alpha: 0.16),
    );
  }

  @override
  bool shouldRepaint(covariant _UserBoxSunlitScrimPainter oldDelegate) => false;
}

class _PreviewStagePrismPainter extends CustomPainter {
  const _PreviewStagePrismPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0xFFFFF59D),
            Color(0xFFFFFFFF),
            Color(0xFFB3E5FC),
          ],
        ).createShader(rect),
    );
    // Centered prism sunburst rings behind the character showcase portrait
    final center = Offset(size.width * 0.50, size.height * 0.48);
    canvas.drawCircle(
      center,
      size.shortestSide * 0.44,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..color = ArcadeXversePalette.xverseCyan.withValues(alpha: 0.36),
    );
    canvas.drawCircle(
      center,
      size.shortestSide * 0.33,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..color = ArcadeXversePalette.xverseYellow.withValues(alpha: 0.52),
    );
  }

  @override
  bool shouldRepaint(covariant _PreviewStagePrismPainter oldDelegate) => false;
}

class _StageFallbackBanner extends StatelessWidget {
  const _StageFallbackBanner();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFFBAE6FD),
            Color(0xFFFFF59D),
            Color(0xFFE0F2FE),
          ],
        ),
      ),
    );
  }
}

class _NamePlateMiniFallback extends StatelessWidget {
  const _NamePlateMiniFallback();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: <Color>[
            Color(0xFFFFF8CC),
            Color(0xFFFFFFFF),
            Color(0xFFCFF4FF),
          ],
        ),
      ),
    );
  }
}

/// Authentic styled X-VERSE default artwork for NamePlate #1 (`ノーマル`) so it
/// displays a crisp bright CHUNITHM X-VERSE standard plate instead of Sega's
/// blank grey gradient template box.
class _DefaultNormalNamePlateArtwork extends StatelessWidget {
  const _DefaultNormalNamePlateArtwork({
    required this.atlas,
    required this.ddsRelPath,
  });

  final ArcadeTextureAtlas atlas;
  final String ddsRelPath;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ArcadeSprite(
          atlas: atlas,
          textureKey: ddsRelPath,
          fit: BoxFit.cover,
          fallback: const _NamePlateMiniFallback(),
        ),
        CustomPaint(
          painter: const _DefaultNormalPlatePainter(),
        ),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ArcadeOutlinedText(
                'CHUNITHM X-VERSE',
                fontSize: 16,
                fontWeight: FontWeight.w900,
                fillColor: ArcadeXversePalette.xverseNavyOutline,
                outlineColor: ArcadeXversePalette.xverseWhite,
                outlineWidth: 3.0,
                letterSpacing: 1.4,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 2),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                decoration: BoxDecoration(
                  color: ArcadeXversePalette.xverseYellow,
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(
                    color: ArcadeXversePalette.xverseNavyOutline,
                    width: 1.2,
                  ),
                ),
                child: const Text(
                  'STANDARD EDITION',
                  style: TextStyle(
                    color: ArcadeXversePalette.xverseInk,
                    fontSize: 9,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DefaultNormalPlatePainter extends CustomPainter {
  const _DefaultNormalPlatePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Bright sunlit X-VERSE metallic sheen over the default template
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xE8FFF9CC),
            Color(0xDCFFFFFF),
            Color(0xE8C8F2FF),
          ],
        ).createShader(rect),
    );
    // Signature diagonal X-VERSE yellow & cyan mecha ribbons
    final yellowBand = Path()
      ..moveTo(size.width * 0.06, 0)
      ..lineTo(size.width * 0.22, 0)
      ..lineTo(size.width * 0.12, size.height)
      ..lineTo(-size.width * 0.04, size.height)
      ..close();
    canvas.drawPath(
      yellowBand,
      Paint()..color = ArcadeXversePalette.xverseYellow.withValues(alpha: 0.72),
    );
    final cyanBand = Path()
      ..moveTo(size.width * 0.80, 0)
      ..lineTo(size.width * 0.96, 0)
      ..lineTo(size.width * 0.86, size.height)
      ..lineTo(size.width * 0.70, size.height)
      ..close();
    canvas.drawPath(
      cyanBand,
      Paint()..color = ArcadeXversePalette.xverseCyan.withValues(alpha: 0.45),
    );
    // Crisp inner chrome frame
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.deflate(6),
        const Radius.circular(6),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = ArcadeXversePalette.xverseCyan.withValues(alpha: 0.85),
    );
  }

  @override
  bool shouldRepaint(covariant _DefaultNormalPlatePainter oldDelegate) => false;
}

class _MiniInfoBadge extends StatelessWidget {
  const _MiniInfoBadge({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xEBFFFFFF),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: ArcadeXversePalette.xverseNavyOutline,
          width: 1.2,
        ),
      ),
      child: Row(
        children: <Widget>[
          Text(
            '$label ',
            style: const TextStyle(
              color: Color(0xFF0284C7),
              fontSize: 9,
              fontWeight: FontWeight.w900,
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: ArcadeXversePalette.xverseInk,
                fontSize: 10,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ArcadeSlantedTabButton extends StatelessWidget {
  const _ArcadeSlantedTabButton({
    required this.tab,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final ArcadeUserBoxTab tab;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: Key('userbox_tab_${tab.name}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ArcadeSlantedPlate(
        skewOffset: compact ? 8 : 11,
        chamfer: 5,
        gradient: selected
            ? const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  ArcadeXversePalette.xverseYellow,
                  ArcadeXversePalette.xverseGold,
                ],
              )
            : const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  ArcadeXversePalette.xverseWhite,
                  ArcadeXversePalette.xverseOffWhite,
                ],
              ),
        borderColor: selected
            ? ArcadeXversePalette.xverseNavyOutline
            : ArcadeXversePalette.xverseCyan,
        accentColor: selected
            ? ArcadeXversePalette.xverseCyan
            : ArcadeXversePalette.xverseYellow,
        accentWidth: 4.5,
        borderWidth: selected ? 2.4 : 1.6,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 6 : 8,
          vertical: compact ? 5 : 7,
        ),
        shadowColor: selected
            ? const Color(0x400F1B33)
            : const Color(0x180F1B33),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.center,
              child: Text(
                tab.title,
                maxLines: 1,
                softWrap: false,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: ArcadeXversePalette.xverseInk,
                  fontSize: compact ? 10.5 : 11.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            if (!compact)
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.center,
                child: Text(
                  tab.subtitle,
                  maxLines: 1,
                  softWrap: false,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: selected
                        ? const Color(0xFF1E3A5F)
                        : const Color(0xFF64748B),
                    fontSize: 8.8,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CatalogThumbnailTile extends StatelessWidget {
  const _CatalogThumbnailTile({
    required this.selected,
    required this.label,
    required this.badge,
    required this.child,
  });

  final bool selected;
  final String label;
  final String badge;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: selected
            ? const Color(0xFFFFFCE0)
            : ArcadeXversePalette.xverseOffWhite,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: selected
              ? ArcadeXversePalette.xverseCyan
              : const Color(0xFFCBD5E1),
          width: selected ? 3.0 : 1.5,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  child,
                  Positioned(
                    left: 4,
                    top: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? ArcadeXversePalette.xverseYellow
                            : const Color(0xDDFFFFFF),
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(
                          color: ArcadeXversePalette.xverseNavyOutline,
                          width: 1.0,
                        ),
                      ),
                      child: Text(
                        badge,
                        style: const TextStyle(
                          color: ArcadeXversePalette.xverseInk,
                          fontSize: 8.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              color: selected
                  ? ArcadeXversePalette.xverseYellow
                  : ArcadeXversePalette.xverseWhite,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: ArcadeXversePalette.xverseInk,
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionMiniHeader extends StatelessWidget {
  const _SectionMiniHeader({required this.title, required this.accent});

  final String title;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(width: 5, height: 15, color: accent),
        const SizedBox(width: 6),
        Text(
          title,
          style: const TextStyle(
            color: ArcadeXversePalette.xverseInk,
            fontSize: 12,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.9,
          ),
        ),
      ],
    );
  }
}

class _RarityFilterPill extends StatelessWidget {
  const _RarityFilterPill({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? color : ArcadeXversePalette.xverseOffWhite,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: selected
                ? ArcadeXversePalette.xverseNavyOutline
                : const Color(0xFFCBD5E1),
            width: 1.4,
          ),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: ArcadeXversePalette.xverseInk,
            fontSize: 9.5,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }
}

class _CompactPager extends StatelessWidget {
  const _CompactPager({
    required this.page,
    required this.totalPages,
    required this.onPageChanged,
    this.showJumpEnds = false,
  });

  final int page;
  final int totalPages;
  final ValueChanged<int> onPageChanged;
  final bool showJumpEnds;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (showJumpEnds) ...<Widget>[
          _PagerMiniBtn(
            label: '«',
            enabled: page > 0,
            onTap: () => onPageChanged(0),
          ),
          const SizedBox(width: 3),
        ],
        _PagerMiniBtn(
          label: '◀',
          enabled: page > 0,
          onTap: () => onPageChanged((page - 1).clamp(0, totalPages - 1)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            '${page + 1}/$totalPages',
            style: const TextStyle(
              color: ArcadeXversePalette.xverseInk,
              fontSize: 11,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        _PagerMiniBtn(
          label: '▶',
          enabled: page + 1 < totalPages,
          onTap: () => onPageChanged((page + 1).clamp(0, totalPages - 1)),
        ),
        if (showJumpEnds) ...<Widget>[
          const SizedBox(width: 3),
          _PagerMiniBtn(
            label: '»',
            enabled: page + 1 < totalPages,
            onTap: () => onPageChanged(totalPages - 1),
          ),
        ],
      ],
    );
  }
}

class _PagerMiniBtn extends StatelessWidget {
  const _PagerMiniBtn({
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 26,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: enabled
              ? ArcadeXversePalette.xverseYellow
              : ArcadeXversePalette.xverseSilver,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: enabled
                ? ArcadeXversePalette.xverseNavyOutline
                : const Color(0xFF94A3B8),
            width: 1.4,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: enabled
                ? ArcadeXversePalette.xverseInk
                : const Color(0xFF64748B),
            fontSize: 11,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }
}

/// Custom mechanical arcade segmented stepper bar (ZERO Material `Slider`).
class _ArcadeMechanicalStepperBar extends StatelessWidget {
  const _ArcadeMechanicalStepperBar({
    super.key,
    required this.label,
    this.subtitle,
    required this.valueLabel,
    required this.normalizedValue,
    required this.segments,
    required this.accentColor,
    required this.onDecrement,
    required this.onIncrement,
    required this.onSelectNormalized,
    this.decrementKey,
    this.incrementKey,
  });

  final String label;
  final String? subtitle;
  final String valueLabel;
  final double normalizedValue;
  final int segments;
  final Color accentColor;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;
  final ValueChanged<double> onSelectNormalized;
  final Key? decrementKey;
  final Key? incrementKey;

  @override
  Widget build(BuildContext context) {
    final activeCount = (normalizedValue.clamp(0.0, 1.0) * segments).round();
    return ArcadeSlantedPlate(
      skewOffset: 8,
      chamfer: 4,
      backgroundColor: ArcadeXversePalette.xverseOffWhite,
      borderColor: ArcadeXversePalette.xverseNavyOutline,
      accentColor: accentColor,
      accentWidth: 5,
      borderWidth: 1.6,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      shadowColor: const Color(0x180F1B33),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: subtitle != null ? 108 : 96,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: ArcadeXversePalette.xverseInk,
                    fontSize: 11.0,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.5,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF0369A1),
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
              ],
            ),
          ),
          _StepperButton(key: decrementKey, label: '−', onTap: onDecrement),
          const SizedBox(width: 8),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) {
                    if (constraints.maxWidth > 0) {
                      onSelectNormalized(
                        (d.localPosition.dx / constraints.maxWidth)
                            .clamp(0.0, 1.0),
                      );
                    }
                  },
                  child: SizedBox(
                    height: 22,
                    child: Row(
                      children: <Widget>[
                        for (int i = 0; i < segments; i++) ...<Widget>[
                          if (i > 0) const SizedBox(width: 2),
                          Expanded(
                            child: Container(
                              decoration: BoxDecoration(
                                color: i < activeCount
                                    ? accentColor
                                    : const Color(0xFFDCE6F5),
                                borderRadius: BorderRadius.circular(2),
                                border: Border.all(
                                  color: i < activeCount
                                      ? ArcadeXversePalette.xverseNavyOutline
                                      : const Color(0xFF94A3B8),
                                  width: 0.8,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 8),
          _StepperButton(key: incrementKey, label: '+', onTap: onIncrement),
          const SizedBox(width: 8),
          SizedBox(
            width: 52,
            child: Text(
              valueLabel,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: ArcadeXversePalette.xverseInk,
                fontSize: 13.5,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepperButton extends StatelessWidget {
  const _StepperButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 28,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: ArcadeXversePalette.xverseWhite,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: ArcadeXversePalette.xverseNavyOutline,
            width: 1.8,
          ),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: ArcadeXversePalette.xverseInk,
            fontSize: 16,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }
}

/// Custom mechanical arcade OFF/ON toggle plate (ZERO Material `Switch`).
class _ArcadeMechanicalToggleRow extends StatelessWidget {
  const _ArcadeMechanicalToggleRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.activeColor = ArcadeXversePalette.xverseYellow,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onChanged(!value),
      child: ArcadeSlantedPlate(
        skewOffset: 7,
        chamfer: 4,
        backgroundColor:
            value ? activeColor : ArcadeXversePalette.xverseOffWhite,
        borderColor: ArcadeXversePalette.xverseNavyOutline,
        accentColor: value
            ? ArcadeXversePalette.xverseWhite
            : const Color(0xFF94A3B8),
        accentWidth: 4,
        borderWidth: 1.6,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        shadowColor: const Color(0x180F1B33),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: ArcadeXversePalette.xverseInk,
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: value
                    ? ArcadeXversePalette.xverseInk
                    : ArcadeXversePalette.xverseWhite,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(
                  color: ArcadeXversePalette.xverseNavyOutline,
                  width: 1.2,
                ),
              ),
              child: Text(
                value ? 'ON' : 'OFF',
                style: TextStyle(
                  color: value
                      ? ArcadeXversePalette.xverseYellow
                      : const Color(0xFF64748B),
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArcadeOptionSegmentSelector<T> extends StatelessWidget {
  const _ArcadeOptionSegmentSelector({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.accentColor = ArcadeXversePalette.xverseCyan,
    this.activeTextColor = ArcadeXversePalette.xverseWhite,
  });

  final String label;
  final T value;
  final List<(T, String, Key)> options;
  final ValueChanged<T> onChanged;
  final Color accentColor;
  final Color activeTextColor;

  @override
  Widget build(BuildContext context) {
    return ArcadeSlantedPlate(
      skewOffset: 8,
      chamfer: 4,
      backgroundColor: ArcadeXversePalette.xverseOffWhite,
      borderColor: ArcadeXversePalette.xverseNavyOutline,
      accentColor: accentColor,
      accentWidth: 5,
      borderWidth: 1.6,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      shadowColor: const Color(0x180F1B33),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 74,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: ArcadeXversePalette.xverseInk,
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.4,
              ),
            ),
          ),
          for (int i = 0; i < options.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: GestureDetector(
                key: options[i].$3,
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(options[i].$1),
                child: ArcadeParallelogramStrip(
                  skewOffset: 6,
                  color: value == options[i].$1
                      ? accentColor
                      : ArcadeXversePalette.xverseWhite,
                  borderColor: value == options[i].$1
                      ? ArcadeXversePalette.xverseNavyOutline
                      : const Color(0xFF94A3B8),
                  borderWidth: 1.5,
                  showStripes: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 5,
                  ),
                  child: Center(
                    child: Text(
                      options[i].$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: value == options[i].$1
                            ? activeTextColor
                            : ArcadeXversePalette.xverseInk,
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ArcadeAirModeSelector extends StatelessWidget {
  const _ArcadeAirModeSelector({
    required this.mode,
    required this.onChanged,
  });

  final AirInputMode mode;
  final ValueChanged<AirInputMode> onChanged;

  @override
  Widget build(BuildContext context) {
    const entries = <(AirInputMode, String)>[
      (AirInputMode.topZone, 'TOP ZONE'),
      (AirInputMode.sliderSwipeUp, 'SWIPE UP'),
      (AirInputMode.usbHid, 'USB HID'),
    ];
    return ArcadeSlantedPlate(
      skewOffset: 8,
      chamfer: 4,
      backgroundColor: ArcadeXversePalette.xverseOffWhite,
      borderColor: ArcadeXversePalette.xverseNavyOutline,
      accentColor: ArcadeXversePalette.xverseCyan,
      accentWidth: 5,
      borderWidth: 1.6,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      shadowColor: const Color(0x180F1B33),
      child: Row(
        children: <Widget>[
          const SizedBox(
            width: 96,
            child: Text(
              'AIR INPUT',
              style: TextStyle(
                color: ArcadeXversePalette.xverseInk,
                fontSize: 11.5,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.6,
              ),
            ),
          ),
          for (int i = 0; i < entries.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(entries[i].$1),
                child: ArcadeParallelogramStrip(
                  skewOffset: 7,
                  color: mode == entries[i].$1
                      ? ArcadeXversePalette.xverseCyan
                      : ArcadeXversePalette.xverseWhite,
                  borderColor: mode == entries[i].$1
                      ? ArcadeXversePalette.xverseNavyOutline
                      : const Color(0xFF94A3B8),
                  borderWidth: 1.6,
                  showStripes: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  child: Center(
                    child: Text(
                      entries[i].$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: mode == entries[i].$1
                            ? ArcadeXversePalette.xverseWhite
                            : ArcadeXversePalette.xverseInk,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
