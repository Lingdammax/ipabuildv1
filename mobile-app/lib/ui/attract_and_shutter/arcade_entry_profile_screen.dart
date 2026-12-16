import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';

import 'arcade_attract_uv_presets.dart';
import 'arcade_bright_sky_backdrop.dart';

/// Bright CHUNITHM X-VERSE arcade Aime Card-Scan, Profile Select & New Card
/// Registration console (`L_Entry_aime`).
///
/// Built 100% with `package:flutter/widgets.dart` (pure `EditableText`,
/// `ArcadeNineSlice`, `ArcadeSprite`, `ArcadeSlantedPlate`, `ArcadeTactileButton`,
/// `ArcadeBitmapNumberText`) — ZERO Material widgets or dark `#070A14` surfaces.
class ArcadeEntryProfileOverlay extends StatefulWidget {
  const ArcadeEntryProfileOverlay({
    super.key,
    required this.profiles,
    this.activeProfileId,
    required this.onSelectProfile,
    this.onConfirmEntry,
    this.onCreateProfile,
    this.onUpdateProfile,
    this.onDeleteProfile,
    this.onGuestEntry,
    this.onBack,
    this.atlas,
    this.a000Catalog,
    this.audioEngine,
    this.showBackdrop = false,
    this.countdownSeconds = 30,
    this.enableAnimation = true,
    this.initialCreateMode = false,
  });

  final List<PlayerProfile> profiles;
  final String? activeProfileId;
  final ValueChanged<PlayerProfile> onSelectProfile;
  final ValueChanged<PlayerProfile?>? onConfirmEntry;
  final ValueChanged<PlayerProfile>? onCreateProfile;
  final ValueChanged<PlayerProfile>? onUpdateProfile;
  final ValueChanged<String>? onDeleteProfile;
  final VoidCallback? onGuestEntry;
  final VoidCallback? onBack;
  final ArcadeTextureAtlas? atlas;
  final ArcadeA000Catalog? a000Catalog;
  final ChuniAudioEngine? audioEngine;

  /// When `true`, renders [ArcadeBrightSkyBackdrop] behind the console so it
  /// can be mounted directly as a full-screen route (replacing old ProfileSelect).
  final bool showBackdrop;
  final int countdownSeconds;
  final bool enableAnimation;
  final bool initialCreateMode;

  @override
  State<ArcadeEntryProfileOverlay> createState() =>
      _ArcadeEntryProfileOverlayState();
}

class _ArcadeEntryProfileOverlayState extends State<ArcadeEntryProfileOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;

  bool _createMode = false;
  late String _selectedId;
  int _selectedNamePlateIdx = 0;

  // Pure widgets-only EditableText controllers & focus nodes
  late final TextEditingController _nameCtrl;
  late final TextEditingController _accessCtrl;
  late final TextEditingController _felicaCtrl;
  late final FocusNode _nameFocus;
  late final FocusNode _accessFocus;
  late final FocusNode _felicaFocus;
  PlayMode _newCardPlayMode = PlayMode.freePlayAllSongs;
  String? _validationError;

  // Cached textures
  ui.Image? _frameImg;
  ui.Image? _entryMainImg;
  ui.Image? _aimeCardImg;
  ui.Image? _readerImg;
  ui.Image? _ratingPlateImg;
  ui.Image? _namePlateImg;
  List<ArcadeNamePlateEntry> _namePlates = const <ArcadeNamePlateEntry>[];
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _createMode = widget.initialCreateMode || widget.profiles.isEmpty;
    _selectedId = widget.activeProfileId ??
        (widget.profiles.isNotEmpty ? widget.profiles.first.id : '');

    _nameCtrl = TextEditingController(
      text: 'PLAYER ${widget.profiles.length + 1}',
    );
    _accessCtrl = TextEditingController(
      text: ArcadeAimeCardUtils.generateAccessCode20(),
    );
    _felicaCtrl = TextEditingController(
      text: ArcadeAimeCardUtils.generateFelicaIdm(),
    );
    _nameFocus = FocusNode();
    _accessFocus = FocusNode();
    _felicaFocus = FocusNode();

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    if (widget.enableAnimation) {
      _animController.repeat();
    }

    _loadAssets();
  }

  @override
  void didUpdateWidget(covariant ArcadeEntryProfileOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activeProfileId != oldWidget.activeProfileId &&
        widget.activeProfileId != null) {
      _selectedId = widget.activeProfileId!;
    } else if (_selectedId.isEmpty && widget.profiles.isNotEmpty) {
      _selectedId = widget.profiles.first.id;
    }
    if (widget.enableAnimation && !_animController.isAnimating) {
      _animController.repeat();
    } else if (!widget.enableAnimation && _animController.isAnimating) {
      _animController.stop();
    }
    if (widget.atlas != oldWidget.atlas ||
        widget.a000Catalog != oldWidget.a000Catalog) {
      _loadAssets();
    }
  }

  @override
  void dispose() {
    _animController.dispose();
    _nameCtrl.dispose();
    _accessCtrl.dispose();
    _felicaCtrl.dispose();
    _nameFocus.dispose();
    _accessFocus.dispose();
    _felicaFocus.dispose();
    super.dispose();
  }

  PlayerProfile? get _selectedProfile {
    for (final p in widget.profiles) {
      if (p.id == _selectedId) return p;
    }
    return widget.profiles.isNotEmpty ? widget.profiles.first : null;
  }

  void _loadAssets() {
    final atlas = widget.atlas ?? ArcadeTextureAtlas.instance;
    final catalog = widget.a000Catalog ?? ArcadeA000Catalog.instance;
    final token = ++_loadToken;

    _frameImg = atlas.getCached(ArcadeAttractUvPresets.texCommonFrame01);
    _entryMainImg = atlas.getCached(ArcadeAttractUvPresets.texEntryMain);
    _aimeCardImg = atlas.getCached(ArcadeAttractUvPresets.texEntryAimeCard);
    _readerImg = atlas.getCached(ArcadeAttractUvPresets.texEntryReader);
    _ratingPlateImg = atlas.getCached(ArcadeAttractUvPresets.texCommonRating);
    _namePlateImg = atlas.getCached(ArcadeAtlasPresets.defaultNamePlate);

    void loadTex(String key, void Function(ui.Image?) setImg) {
      if (atlas.getCached(key) != null) return;
      atlas.loadTexture(key).then((img) {
        if (!mounted || token != _loadToken || img == null) return;
        setState(() => setImg(img));
      });
    }

    loadTex(ArcadeAttractUvPresets.texCommonFrame01, (i) => _frameImg = i);
    loadTex(ArcadeAttractUvPresets.texEntryMain, (i) => _entryMainImg = i);
    loadTex(ArcadeAttractUvPresets.texEntryAimeCard, (i) => _aimeCardImg = i);
    loadTex(ArcadeAttractUvPresets.texEntryReader, (i) => _readerImg = i);
    loadTex(ArcadeAttractUvPresets.texCommonRating, (i) => _ratingPlateImg = i);
    loadTex(ArcadeAtlasPresets.defaultNamePlate, (i) => _namePlateImg = i);

    catalog.loadNamePlates(parseXmlMetadata: true, maxItems: 24).then((plates) {
      if (!mounted || token != _loadToken) return;
      setState(() => _namePlates = plates);
      if (plates.isNotEmpty) {
        final target = plates[_selectedNamePlateIdx % plates.length];
        loadTex(target.ddsRelPath, (i) => _namePlateImg = i);
      }
    });
  }

  void _cycleNamePlate(int delta) {
    if (_namePlates.isEmpty) return;
    widget.audioEngine?.triggerWheelTick();
    setState(() {
      _selectedNamePlateIdx =
          (_selectedNamePlateIdx + delta) % _namePlates.length;
      if (_selectedNamePlateIdx < 0) {
        _selectedNamePlateIdx += _namePlates.length;
      }
    });
    final atlas = widget.atlas ?? ArcadeTextureAtlas.instance;
    final entry = _namePlates[_selectedNamePlateIdx];
    final cached = atlas.getCached(entry.ddsRelPath);
    if (cached != null) {
      setState(() => _namePlateImg = cached);
    } else {
      final token = _loadToken;
      atlas.loadTexture(entry.ddsRelPath).then((img) {
        if (!mounted || token != _loadToken || img == null) return;
        setState(() => _namePlateImg = img);
      });
    }
  }

  void _handleSelectProfile(PlayerProfile profile) {
    widget.audioEngine?.triggerCardScan();
    setState(() {
      _selectedId = profile.id;
      _createMode = false;
    });
    widget.onSelectProfile(profile);
  }

  void _handleCreateSubmit() {
    final name = _nameCtrl.text.trim();
    final access = _accessCtrl.text.replaceAll(RegExp(r'\s+'), '');
    final felica = _felicaCtrl.text.trim().toUpperCase();

    if (name.isEmpty) {
      widget.audioEngine?.triggerCancel();
      setState(() => _validationError = 'PLEASE ENTER A PLAYER NAME');
      return;
    }
    if (!ArcadeAimeCardUtils.isValidAccessCode20(access)) {
      widget.audioEngine?.triggerCancel();
      setState(
        () => _validationError =
            'ACCESS CODE MUST BE 20 DIGITS (NOT STARTING WITH 3)',
      );
      return;
    }
    if (!ArcadeAimeCardUtils.isValidFelicaIdm(felica)) {
      widget.audioEngine?.triggerCancel();
      setState(
        () => _validationError = 'FELICA IDm MUST BE 16 HEX CHARACTERS',
      );
      return;
    }

    final created = PlayerProfile(
      id: 'aime-${DateTime.now().microsecondsSinceEpoch}',
      displayName: name,
      accessCode20: access,
      felicaIdm: felica,
      playMode: _newCardPlayMode,
    );

    widget.audioEngine?.triggerCardScan();
    widget.audioEngine?.triggerConfirm();
    setState(() {
      _validationError = null;
      _selectedId = created.id;
      _createMode = false;
    });
    widget.onCreateProfile?.call(created);
    widget.onSelectProfile(created);
  }

  void _handleConfirmEnter() {
    widget.audioEngine?.triggerCardScan();
    widget.audioEngine?.triggerConfirm();
    final profile = _selectedProfile;
    if (profile != null) {
      widget.onSelectProfile(profile);
    }
    widget.onConfirmEntry?.call(profile);
  }

  void _handleGuestEntry() {
    widget.audioEngine?.triggerConfirm();
    widget.onGuestEntry?.call();
  }

  void _handleBack() {
    widget.audioEngine?.triggerCancel();
    widget.onBack?.call();
  }

  @override
  Widget build(BuildContext context) {
    final content = Arcade1080pCanvas(
      child: Stack(
        children: <Widget>[
          // Bright translucent white/yellow frosted arcade scrim
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: widget.showBackdrop
                      ? const <Color>[
                          Color(0x28FFF8DC),
                          Color(0x38FFFFFF),
                        ]
                      : const <Color>[
                          Color(0xB8FFF9E2),
                          Color(0xD8F2F8FF),
                        ],
                ),
              ),
            ),
          ),

          // Top Arcade Header: AIME ENTRY Title + Countdown Bitmap Timer
          Positioned(
            left: 56,
            right: 56,
            top: 30,
            height: 112,
            child: _buildTopHeader(),
          ),

          // Main 2-Column Bright Acrylic Console (`L_Entry_aime` expanded cleanly)
          Positioned(
            left: 88,
            top: 158,
            width: 1744,
            height: 762,
            child: _buildConsoleFrame(),
          ),

          // Bottom Action Pedals
          Positioned(
            left: 88,
            right: 88,
            bottom: 34,
            height: 92,
            child: _buildBottomPedals(),
          ),
        ],
      ),
    );

    if (widget.showBackdrop) {
      return ArcadeBrightSkyBackdrop(
        atlas: widget.atlas,
        animate: widget.enableAnimation,
        child: content,
      );
    }
    return content;
  }

  Widget _buildTopHeader() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        // Left AIME ENTRY slanted marquee ribbon
        ArcadeParallelogramStrip(
          color: ArcadeXversePalette.xverseYellow,
          borderColor: ArcadeXversePalette.xverseNavyOutline,
          borderWidth: 3.0,
          skewOffset: 24,
          padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (_entryMainImg != null) ...[
                ArcadeSprite(
                  image: _entryMainImg,
                  crop: ArcadeAttractUvPresets.entryAimeLogo,
                  width: 148,
                  height: 34,
                  fit: BoxFit.contain,
                ),
                const SizedBox(width: 18),
              ],
              const ArcadeOutlinedText(
                'AIME CARD ENTRY',
                fontSize: 30,
                fillColor: ArcadeXversePalette.xverseWhite,
                outlineColor: ArcadeXversePalette.xverseNavyOutline,
                outlineWidth: 5.0,
                letterSpacing: 1.8,
              ),
            ],
          ),
        ),
        const SizedBox(width: 24),
        // Sub-tag
        ArcadeSlantedPlate(
          backgroundColor: ArcadeXversePalette.xverseWhite,
          borderColor: ArcadeXversePalette.xverseCyan,
          accentColor: ArcadeXversePalette.xverseCyan,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
          child: const Text(
            'TOUCH AIME / SELECT PLAYER DATA OR REGISTER NEW CARD',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: ArcadeXversePalette.xverseInk,
              letterSpacing: 1.1,
            ),
          ),
        ),
        const Spacer(),
        // Right authentic bitmap countdown timer (`CHU_UI_Time_00_v10.dds`)
        ArcadeSlantedPlate(
          backgroundColor: ArcadeXversePalette.xverseWhite,
          borderColor: ArcadeXversePalette.xverseYellow,
          accentColor: ArcadeXversePalette.xverseYellow,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const ArcadeOutlinedText(
                'TIME',
                fontSize: 18,
                fillColor: ArcadeXversePalette.xverseYellow,
                outlineColor: ArcadeXversePalette.xverseNavyOutline,
                outlineWidth: 4.0,
              ),
              const SizedBox(width: 14),
              ArcadeBitmapNumberText.timer(
                seconds: widget.countdownSeconds,
                atlas: widget.atlas,
                digitHeight: 62,
                tintColor: widget.countdownSeconds <= 9
                    ? const Color(0xFFFF3838)
                    : ArcadeXversePalette.xverseWhite,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildConsoleFrame() {
    final innerContent = Padding(
      padding: const EdgeInsets.all(28),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Left Column: Aime Card Reader Diagram + Bobbing Aime Card + Real A000 Nameplate Preview
          SizedBox(
            width: 680,
            child: _buildLeftAimeAndNameplateColumn(),
          ),
          const SizedBox(width: 28),
          // Right Column: Profile Selector / New Card Pure EditableText Form
          Expanded(
            child: _buildRightProfileConsole(),
          ),
        ],
      ),
    );

    if (_frameImg != null) {
      return ArcadeNineSlice(
        image: _frameImg,
        sourceRect: ArcadeAttractUvPresets.commonAcrylicWindowSrc,
        centerSlice: const EdgeInsets.all(36),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xECFFFFFF),
            border: Border.all(
              color: ArcadeXversePalette.xverseCyan,
              width: 3.0,
            ),
          ),
          child: innerContent,
        ),
      );
    }

    return ArcadeSlantedPlate(
      skewOffset: 18,
      chamfer: 14,
      backgroundColor: const Color(0xF6FFFFFF),
      borderColor: ArcadeXversePalette.xverseCyan,
      accentColor: ArcadeXversePalette.xverseYellow,
      accentWidth: 10,
      borderWidth: 3.5,
      padding: EdgeInsets.zero,
      child: innerContent,
    );
  }

  Widget _buildLeftAimeAndNameplateColumn() {
    final previewProfile = _selectedProfile;
    final previewName = _createMode
        ? (_nameCtrl.text.trim().isEmpty ? 'NEW PLAYER' : _nameCtrl.text.trim())
        : (previewProfile?.displayName ?? 'GUEST PLAYER');
    final previewRating = _createMode ? 0.0 : (previewProfile?.totalRating ?? 0.0);
    final previewPlateName = _namePlates.isNotEmpty
        ? _namePlates[_selectedNamePlateIdx % _namePlates.length].name
        : 'X-VERSE DEFAULT PLATE';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Top Card Reader Illustration + Animated Bobbing Aime Card & Sonar Rings
        Expanded(
          flex: 56,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[Color(0xFFFFFCE8), Color(0xFFE6F8FF)],
              ),
              border: Border.all(
                color: ArcadeXversePalette.xverseCyan,
                width: 2.5,
              ),
            ),
            child: AnimatedBuilder(
              animation: _animController,
              builder: (context, _) {
                final t = widget.enableAnimation ? _animController.value : 0.25;
                final bobY = math.sin(t * math.pi * 2) * 14.0;
                return Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    // Pulsing cyan/yellow radar rings
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _AimeSonarRingsPainter(phase: t),
                      ),
                    ),
                    // Cabinet Aime reader diagram (`CHU_UI_Entry_01_v10.dds`)
                    if (_readerImg != null)
                      Positioned(
                        bottom: 18,
                        child: ArcadeSprite(
                          image: _readerImg,
                          crop: ArcadeAttractUvPresets.entryReaderDiagramCrop,
                          width: 560,
                          height: 318,
                          fit: BoxFit.contain,
                        ),
                      ),
                    // Floating / bobbing Aime Card (`CHU_UI_Entry_00_aime_v11.dds`)
                    Positioned(
                      top: 26 + bobY,
                      child: _aimeCardImg != null
                          ? ArcadeSprite(
                              image: _aimeCardImg,
                              crop: ArcadeAttractUvPresets.entryAimeCardCrop,
                              width: 280,
                              height: 226,
                              fit: BoxFit.contain,
                            )
                          : ArcadeSlantedPlate(
                              width: 230,
                              height: 140,
                              backgroundColor: ArcadeXversePalette.xverseWhite,
                              borderColor: ArcadeXversePalette.xverseCyan,
                              accentColor: ArcadeXversePalette.xverseYellow,
                              child: const Center(
                                child: ArcadeOutlinedText(
                                  'Aime / IC',
                                  fontSize: 28,
                                  fillColor: ArcadeXversePalette.xverseCyan,
                                  outlineColor:
                                      ArcadeXversePalette.xverseNavyOutline,
                                ),
                              ),
                            ),
                    ),
                    // Bottom prompt banner
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 10,
                      child: ArcadeParallelogramStrip(
                        color: ArcadeXversePalette.xverseNavyOutline,
                        borderColor: ArcadeXversePalette.xverseYellow,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 6,
                        ),
                        child: const Center(
                          child: Text(
                            'HOLD AIME CARD OVER READER · ACCESS CODE / FELICA READY',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: ArcadeXversePalette.xverseYellow,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 18),

        // Bottom Real `A000/namePlate` Preview Box (`576x228` authentic ratio)
        Expanded(
          flex: 44,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const ArcadeOutlinedText(
                    'A000 NAMEPLATE PREVIEW',
                    fontSize: 16,
                    fillColor: ArcadeXversePalette.xverseInk,
                    outlineColor: ArcadeXversePalette.xverseYellow,
                    outlineWidth: 3.0,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      previewPlateName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF334155),
                      ),
                    ),
                  ),
                  if (_namePlates.length > 1) ...[
                    ArcadeTactileButton(
                      key: const Key('entry_prev_nameplate_btn'),
                      onPressed: () => _cycleNamePlate(-1),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      primaryColor: ArcadeXversePalette.xverseWhite,
                      secondaryColor: ArcadeXversePalette.xverseSilver,
                      child: const Text('<', style: TextStyle(fontSize: 16)),
                    ),
                    const SizedBox(width: 6),
                    ArcadeTactileButton(
                      key: const Key('entry_next_nameplate_btn'),
                      onPressed: () => _cycleNamePlate(1),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      primaryColor: ArcadeXversePalette.xverseWhite,
                      secondaryColor: ArcadeXversePalette.xverseSilver,
                      child: const Text('>', style: TextStyle(fontSize: 16)),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Container(
                  key: const Key('entry_nameplate_preview'),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF4F8FF),
                    border: Border.all(
                      color: ArcadeXversePalette.xverseNavyOutline,
                      width: 3.0,
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      if (_namePlateImg != null)
                        ArcadeSprite(
                          image: _namePlateImg,
                          fit: BoxFit.cover,
                        )
                      else
                        DecoratedBox(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: <Color>[
                                Color(0xFFFFE100),
                                Color(0xFFFFFFFF),
                                Color(0xFF00C8FF),
                              ],
                            ),
                          ),
                        ),
                      // Nameplate content overlay (Name + Tiered Rating Plate & Bitmap Digits)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 16,
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: <Widget>[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 3,
                                    ),
                                    color: ArcadeXversePalette.xverseYellow,
                                    child: const Text(
                                      'CHUNITHM X-VERSE',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w900,
                                        color: ArcadeXversePalette.xverseInk,
                                        letterSpacing: 1.0,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xECFFFFFF),
                                      border: Border.all(
                                        color: ArcadeXversePalette
                                            .xverseNavyOutline,
                                        width: 2.0,
                                      ),
                                    ),
                                    child: Text(
                                      previewName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 26,
                                        fontWeight: FontWeight.w900,
                                        color: ArcadeXversePalette.xverseInk,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            // Authentic Tiered Rating Plate + Bitmap Rating Digits
                            SizedBox(
                              width: 224,
                              height: 76,
                              child: Stack(
                                alignment: Alignment.center,
                                children: <Widget>[
                                  if (_ratingPlateImg != null)
                                    ArcadeSprite(
                                      image: _ratingPlateImg,
                                      crop: ArcadeAttractUvPresets
                                          .ratingPlateFor(previewRating),
                                      width: 224,
                                      height: 76,
                                      fit: BoxFit.contain,
                                    )
                                  else
                                    ArcadeSlantedPlate(
                                      width: 220,
                                      height: 70,
                                      backgroundColor:
                                          ArcadeXversePalette.xverseWhite,
                                      borderColor: ArcadeAttractUvPresets
                                          .ratingTierColor(previewRating),
                                      accentColor: ArcadeAttractUvPresets
                                          .ratingTierColor(previewRating),
                                      child: const SizedBox.shrink(),
                                    ),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: <Widget>[
                                      const ArcadeOutlinedText(
                                        'RT',
                                        fontSize: 15,
                                        fillColor:
                                            ArcadeXversePalette.xverseYellow,
                                        outlineColor: ArcadeXversePalette
                                            .xverseNavyOutline,
                                        outlineWidth: 3.0,
                                      ),
                                      const SizedBox(width: 8),
                                      ArcadeBitmapNumberText(
                                        value: previewRating.toStringAsFixed(2),
                                        fontSpec: ArcadeAttractUvPresets
                                            .headerRatingFontSpec(
                                                previewRating),
                                        image: _frameImg,
                                        digitHeight: 28,
                                        fallbackColor: ArcadeAttractUvPresets
                                            .ratingTierColor(previewRating),
                                        fallbackOutlineColor:
                                            ArcadeXversePalette
                                                .xverseNavyOutline,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRightProfileConsole() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Mode Tabs (SELECT CARD vs REGISTER NEW CARD)
        Row(
          children: <Widget>[
            Expanded(
              child: ArcadeTactileButton(
                key: const Key('entry_tab_select'),
                height: 54,
                primaryColor: !_createMode
                    ? ArcadeXversePalette.xverseYellow
                    : ArcadeXversePalette.xverseOffWhite,
                secondaryColor: !_createMode
                    ? ArcadeXversePalette.xverseGold
                    : ArcadeXversePalette.xverseSilver,
                onPressed: () {
                  widget.audioEngine?.triggerGenreSwitch();
                  setState(() {
                    _createMode = false;
                    _validationError = null;
                  });
                },
                child: Center(
                  child: Text(
                    'SELECT AIME CARD (${widget.profiles.length})',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: ArcadeXversePalette.xverseInk,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: ArcadeTactileButton(
                key: const Key('entry_tab_create'),
                height: 54,
                primaryColor: _createMode
                    ? ArcadeXversePalette.xverseCyan
                    : ArcadeXversePalette.xverseOffWhite,
                secondaryColor: _createMode
                    ? ArcadeXversePalette.xverseSky
                    : ArcadeXversePalette.xverseSilver,
                onPressed: () {
                  widget.audioEngine?.triggerGenreSwitch();
                  setState(() {
                    _createMode = true;
                    _validationError = null;
                  });
                },
                child: const Center(
                  child: Text(
                    '+ REGISTER NEW CARD',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: ArcadeXversePalette.xverseInk,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // Tab Body
        Expanded(
          child: _createMode
              ? _buildCreateCardForm()
              : _buildProfileListSection(),
        ),
      ],
    );
  }

  Widget _buildProfileListSection() {
    if (widget.profiles.isEmpty) {
      return Center(
        child: ArcadeSlantedPlate(
          backgroundColor: ArcadeXversePalette.xverseOffWhite,
          borderColor: ArcadeXversePalette.xverseCyan,
          accentColor: ArcadeXversePalette.xverseYellow,
          padding: const EdgeInsets.symmetric(horizontal: 42, vertical: 34),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const ArcadeOutlinedText(
                'NO AIME CARDS REGISTERED',
                fontSize: 24,
                fillColor: ArcadeXversePalette.xverseInk,
                outlineColor: ArcadeXversePalette.xverseYellow,
                outlineWidth: 3.0,
              ),
              const SizedBox(height: 12),
              const Text(
                'CREATE A NEW VIRTUAL AIME CARD OR ENTER AS GUEST',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 22),
              ArcadeTactileButton(
                onPressed: () {
                  widget.audioEngine?.triggerConfirm();
                  setState(() => _createMode = true);
                },
                child: const Text(
                  '+ REGISTER NEW AIME CARD',
                  style: TextStyle(fontSize: 18),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      itemCount: widget.profiles.length,
      separatorBuilder: (context, index) => const SizedBox(height: 14),
      itemBuilder: (context, index) {
        final profile = widget.profiles[index];
        final isSelected = profile.id == _selectedId;
        final tierColor =
            ArcadeAttractUvPresets.ratingTierColor(profile.totalRating);
        final isFreePlay = profile.playMode == PlayMode.freePlayAllSongs;

        return GestureDetector(
          key: Key('entry_profile_item_${profile.id}'),
          onTap: () => _handleSelectProfile(profile),
          child: ArcadeSlantedPlate(
            skewOffset: 16,
            backgroundColor: isSelected
                ? const Color(0xFFFFFCE0)
                : ArcadeXversePalette.xverseWhite,
            borderColor: isSelected
                ? ArcadeXversePalette.xverseCyan
                : const Color(0xFFCBD5E1),
            borderWidth: isSelected ? 3.5 : 2.0,
            accentColor:
                isSelected ? ArcadeXversePalette.xverseYellow : tierColor,
            accentWidth: isSelected ? 10.0 : 6.0,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    // Active marker diamond
                    Container(
                      width: 14,
                      height: 14,
                      transform: Matrix4.rotationZ(math.pi / 4),
                      transformAlignment: Alignment.center,
                      color: isSelected
                          ? ArcadeXversePalette.xverseCyan
                          : const Color(0xFFCBD5E1),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  profile.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w900,
                                    color: ArcadeXversePalette.xverseInk,
                                  ),
                                ),
                              ),
                              if (isSelected) ...[
                                const SizedBox(width: 10),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 3,
                                  ),
                                  color: ArcadeXversePalette.xverseCyan,
                                  child: const Text(
                                    'SELECTED',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                      color: ArcadeXversePalette.xverseWhite,
                                      letterSpacing: 1.0,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'ACCESS: ${ArcadeAimeCardUtils.formatAccessCode20(profile.accessCode20)}  |  IDm: ${profile.felicaIdm.toUpperCase()}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              fontFamily: 'monospace',
                              color: Color(0xFF475569),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Rating & Play Count telemetry
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Text(
                          'RATING ${profile.totalRating.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            color: tierColor,
                          ),
                        ),
                        Text(
                          '${profile.playCount} PLAYS  ·  B30:${profile.best30.length} / N20:${profile.new20.length}',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Mode switch & optional delete
                Row(
                  children: <Widget>[
                    ArcadeTactileButton(
                      key: Key('entry_mode_free_${profile.id}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      primaryColor: isFreePlay
                          ? ArcadeXversePalette.xverseYellow
                          : ArcadeXversePalette.xverseOffWhite,
                      secondaryColor: isFreePlay
                          ? ArcadeXversePalette.xverseGold
                          : ArcadeXversePalette.xverseSilver,
                      onPressed: () {
                        widget.audioEngine?.triggerDiffSwitch();
                        widget.onUpdateProfile?.call(
                          profile.copyWith(playMode: PlayMode.freePlayAllSongs),
                        );
                      },
                      child: const Text(
                        'FREE PLAY ALL',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ArcadeTactileButton(
                      key: Key('entry_mode_career_${profile.id}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      primaryColor: !isFreePlay
                          ? ArcadeXversePalette.xverseCyan
                          : ArcadeXversePalette.xverseOffWhite,
                      secondaryColor: !isFreePlay
                          ? ArcadeXversePalette.xverseSky
                          : ArcadeXversePalette.xverseSilver,
                      onPressed: () {
                        widget.audioEngine?.triggerDiffSwitch();
                        widget.onUpdateProfile?.call(
                          profile.copyWith(
                              playMode: PlayMode.careerProgression),
                        );
                      },
                      child: const Text(
                        'CAREER MODE',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                    const Spacer(),
                    if (widget.onDeleteProfile != null &&
                        widget.profiles.length > 1)
                      ArcadeTactileButton(
                        key: Key('entry_delete_${profile.id}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        primaryColor: const Color(0xFFFFE4E6),
                        secondaryColor: const Color(0xFFFECDD3),
                        borderColor: const Color(0xFFE11D48),
                        onPressed: () {
                          widget.audioEngine?.triggerCancel();
                          widget.onDeleteProfile!(profile.id);
                        },
                        child: const Text(
                          'DELETE',
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFFBE123C),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCreateCardForm() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FBFF),
        border: Border.all(
          color: ArcadeXversePalette.xverseCyan,
          width: 2.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const ArcadeOutlinedText(
            'ISSUE NEW VIRTUAL AIME CARD',
            fontSize: 22,
            fillColor: ArcadeXversePalette.xverseInk,
            outlineColor: ArcadeXversePalette.xverseYellow,
            outlineWidth: 3.0,
          ),
          const SizedBox(height: 18),

          // Player Name (pure EditableText)
          _ArcadeEditableInputField(
            inputKey: const Key('entry_create_name_input'),
            label: 'PLAYER NAME',
            controller: _nameCtrl,
            focusNode: _nameFocus,
            onChanged: (_) => setState(() => _validationError = null),
          ),
          const SizedBox(height: 16),

          // 20-digit Access Code (pure EditableText + Randomize)
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: _ArcadeEditableInputField(
                  inputKey: const Key('entry_create_access_input'),
                  label: '20-DIGIT AIME ACCESS CODE',
                  controller: _accessCtrl,
                  focusNode: _accessFocus,
                  keyboardType: TextInputType.number,
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(20),
                  ],
                  monospace: true,
                  onChanged: (_) => setState(() => _validationError = null),
                ),
              ),
              const SizedBox(width: 12),
              ArcadeTactileButton(
                key: const Key('entry_random_access_btn'),
                height: 52,
                primaryColor: ArcadeXversePalette.xverseWhite,
                secondaryColor: ArcadeXversePalette.xverseSilver,
                onPressed: () {
                  widget.audioEngine?.triggerWheelTick();
                  setState(() {
                    _accessCtrl.text = ArcadeAimeCardUtils.generateAccessCode20();
                    _validationError = null;
                  });
                },
                child: const Center(
                  child: Text('RANDOM', style: TextStyle(fontSize: 15)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // 16-hex felica.txt IDm (pure EditableText + Randomize)
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: _ArcadeEditableInputField(
                  inputKey: const Key('entry_create_felica_input'),
                  label: 'FELICA.TXT 16-HEX IDm',
                  controller: _felicaCtrl,
                  focusNode: _felicaFocus,
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9A-Fa-f]')),
                    LengthLimitingTextInputFormatter(16),
                  ],
                  monospace: true,
                  onChanged: (_) => setState(() => _validationError = null),
                ),
              ),
              const SizedBox(width: 12),
              ArcadeTactileButton(
                key: const Key('entry_random_felica_btn'),
                height: 52,
                primaryColor: ArcadeXversePalette.xverseWhite,
                secondaryColor: ArcadeXversePalette.xverseSilver,
                onPressed: () {
                  widget.audioEngine?.triggerWheelTick();
                  setState(() {
                    _felicaCtrl.text = ArcadeAimeCardUtils.generateFelicaIdm();
                    _validationError = null;
                  });
                },
                child: const Center(
                  child: Text('RANDOM', style: TextStyle(fontSize: 15)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Play Mode Selector
          Row(
            children: <Widget>[
              const Text(
                'PLAY MODE:',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  color: ArcadeXversePalette.xverseInk,
                ),
              ),
              const SizedBox(width: 16),
              ArcadeTactileButton(
                height: 44,
                primaryColor: _newCardPlayMode == PlayMode.freePlayAllSongs
                    ? ArcadeXversePalette.xverseYellow
                    : ArcadeXversePalette.xverseWhite,
                secondaryColor: _newCardPlayMode == PlayMode.freePlayAllSongs
                    ? ArcadeXversePalette.xverseGold
                    : ArcadeXversePalette.xverseSilver,
                onPressed: () {
                  widget.audioEngine?.triggerDiffSwitch();
                  setState(
                    () => _newCardPlayMode = PlayMode.freePlayAllSongs,
                  );
                },
                child: const Center(
                  child: Text('FREE PLAY ALL', style: TextStyle(fontSize: 15)),
                ),
              ),
              const SizedBox(width: 10),
              ArcadeTactileButton(
                height: 44,
                primaryColor: _newCardPlayMode == PlayMode.careerProgression
                    ? ArcadeXversePalette.xverseCyan
                    : ArcadeXversePalette.xverseWhite,
                secondaryColor: _newCardPlayMode == PlayMode.careerProgression
                    ? ArcadeXversePalette.xverseSky
                    : ArcadeXversePalette.xverseSilver,
                onPressed: () {
                  widget.audioEngine?.triggerDiffSwitch();
                  setState(
                    () => _newCardPlayMode = PlayMode.careerProgression,
                  );
                },
                child: const Center(
                  child: Text('CAREER PROGRESSION',
                      style: TextStyle(fontSize: 15)),
                ),
              ),
            ],
          ),

          if (_validationError != null) ...[
            const SizedBox(height: 14),
            Container(
              key: const Key('entry_validation_error'),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: const Color(0xFFFFE4E6),
              child: Text(
                _validationError!,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFBE123C),
                ),
              ),
            ),
          ],

          const Spacer(),

          // Submit New Card Button
          ArcadeTactileButton(
            key: const Key('entry_create_submit_btn'),
            height: 64,
            primaryColor: ArcadeXversePalette.xverseYellow,
            secondaryColor: ArcadeXversePalette.xverseGold,
            onPressed: _handleCreateSubmit,
            child: const Center(
              child: ArcadeOutlinedText(
                'ISSUE & ACTIVATE AIME CARD',
                fontSize: 22,
                fillColor: ArcadeXversePalette.xverseInk,
                outlineColor: ArcadeXversePalette.xverseWhite,
                outlineWidth: 3.0,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomPedals() {
    return Row(
      children: <Widget>[
        if (widget.onBack != null)
          ArcadeTactileButton(
            key: const Key('entry_back_btn'),
            width: 240,
            height: 76,
            primaryColor: ArcadeXversePalette.xverseWhite,
            secondaryColor: ArcadeXversePalette.xverseSilver,
            onPressed: _handleBack,
            child: const Center(
              child: Text(
                '< BACK',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
              ),
            ),
          ),
        const Spacer(),
        if (widget.onGuestEntry != null) ...[
          ArcadeTactileButton(
            key: const Key('entry_guest_btn'),
            width: 340,
            height: 76,
            primaryColor: ArcadeXversePalette.xverseCyan,
            secondaryColor: ArcadeXversePalette.xverseSky,
            onPressed: _handleGuestEntry,
            child: const Center(
              child: ArcadeOutlinedText(
                'GUEST ENTRY',
                fontSize: 24,
                fillColor: ArcadeXversePalette.xverseWhite,
                outlineColor: ArcadeXversePalette.xverseNavyOutline,
                outlineWidth: 4.0,
              ),
            ),
          ),
          const SizedBox(width: 22),
        ],
        ArcadeTactileButton(
          key: const Key('entry_confirm_enter_btn'),
          width: 480,
          height: 76,
          primaryColor: ArcadeXversePalette.xverseYellow,
          secondaryColor: ArcadeXversePalette.xverseGold,
          onPressed: _handleConfirmEnter,
          child: const Center(
            child: ArcadeOutlinedText(
              'TAP AIME / ENTER GAME  >>',
              fontSize: 26,
              fillColor: ArcadeXversePalette.xverseInk,
              outlineColor: ArcadeXversePalette.xverseWhite,
              outlineWidth: 4.0,
            ),
          ),
        ),
      ],
    );
  }
}

/// Pure `package:flutter/widgets.dart` beveled bright arcade text input
/// backed by [EditableText] (ZERO Material widgets).
class _ArcadeEditableInputField extends StatefulWidget {
  const _ArcadeEditableInputField({
    required this.inputKey,
    required this.label,
    required this.controller,
    required this.focusNode,
    this.keyboardType = TextInputType.text,
    this.inputFormatters,
    this.monospace = false,
    this.onChanged,
  });

  final Key inputKey;
  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;
  final TextInputType keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final bool monospace;
  final ValueChanged<String>? onChanged;

  @override
  State<_ArcadeEditableInputField> createState() =>
      _ArcadeEditableInputFieldState();
}

class _ArcadeEditableInputFieldState extends State<_ArcadeEditableInputField> {
  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    super.dispose();
  }

  void _onFocusChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final focused = widget.focusNode.hasFocus;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          widget.label,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w900,
            color: Color(0xFF334155),
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 6),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.focusNode.requestFocus(),
          child: Container(
            height: 52,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: ArcadeXversePalette.xverseWhite,
              border: Border.all(
                color: focused
                    ? ArcadeXversePalette.xverseCyan
                    : ArcadeXversePalette.xverseNavyOutline,
                width: focused ? 3.0 : 2.0,
              ),
            ),
            child: EditableText(
              key: widget.inputKey,
              controller: widget.controller,
              focusNode: widget.focusNode,
              keyboardType: widget.keyboardType,
              inputFormatters: widget.inputFormatters,
              onChanged: widget.onChanged,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                fontFamily: widget.monospace ? 'monospace' : null,
                color: ArcadeXversePalette.xverseInk,
              ),
              cursorColor: ArcadeXversePalette.xverseCyan,
              backgroundCursorColor: ArcadeXversePalette.xverseSilver,
              selectionColor: const Color(0x5500C8FF),
              maxLines: 1,
            ),
          ),
        ),
      ],
    );
  }
}

/// Pulsing expanding cyan & yellow radar rings behind the Aime reader illustration.
class _AimeSonarRingsPainter extends CustomPainter {
  const _AimeSonarRingsPainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = Offset(size.width * 0.5, size.height * 0.52);
    final maxR = math.min(size.width, size.height) * 0.46;

    for (int i = 0; i < 3; i++) {
      final t = (phase + i / 3.0) % 1.0;
      final r = maxR * (0.18 + 0.82 * t);
      final alpha = (1.0 - t) * 0.65;
      final color = i.isEven
          ? ArcadeXversePalette.xverseCyan
          : ArcadeXversePalette.xverseYellow;
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5 * (1.0 - t * 0.5)
          ..color = color.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _AimeSonarRingsPainter oldDelegate) =>
      oldDelegate.phase != phase;
}
