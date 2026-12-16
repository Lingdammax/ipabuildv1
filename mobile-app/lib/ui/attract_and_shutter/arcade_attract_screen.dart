import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/features/test_menu/arcade_test_mode_trigger.dart';

import 'arcade_attract_uv_presets.dart';
import 'arcade_bright_sky_backdrop.dart';
import 'arcade_entry_profile_screen.dart';

/// Authentic CHUNITHM X-VERSE (`v2.50 / Mate`) Attract Title Screen.
///
/// Built 100% with `package:flutter/widgets.dart` and real DDS sprite slices:
/// - [ArcadeBrightSkyBackdrop] (bright sunlit yellow/white sky, scrolling clouds,
///   prism watermark, additive sun flare, `-16°` X-VERSE mecha accent belts).
/// - Official `CHU_UI_Advertise_00_v250.dds` hero logo assembly (`CHUNITHM`,
///   `X-VERSE` main emblem, mecha wings, JP subtitle, copyright strip) with
///   subtle breathing and diagonal specular glint sweep.
/// - Anchored `CHU_UI_Advertise_segalogo.dds` & `CHU_UI_Advertise_Allnetlogo.dds`.
/// - Interactive Aime card / Touch-to-Start guide panel (`CHU_UI_Entry_00_aime_v11.dds`
///   + `CHU_UI_Entry_01_v10.dds` + `CHU_UI_Entry_00_v11.dds`) with animated
///   pulsing radar light ring and quick player switch pill.
/// - Slanted bottom arcade status marquee (`FREE PLAY` / `CREDIT(S) 0` +
///   `v2.50 X-VERSE` + online/offline ALL.Net status).
/// - ZERO engineering/dev buttons on screen (all maintenance lives behind the
///   invisible [ArcadeTestModeTrigger] when [onEnterTestMode] is supplied).
class ArcadeAttractScreen extends StatefulWidget {
  const ArcadeAttractScreen({
    super.key,
    this.atlas,
    this.a000Catalog,
    this.audioEngine,
    this.versionInfo,
    this.networkSyncMode = NetworkSyncMode.offlineLocalOnly,
    this.serverEndpoint,
    this.activeProfile,
    this.profiles = const <PlayerProfile>[],
    this.onTapToStart,
    this.onOpenProfileOverlay,
    this.onSelectProfile,
    this.onCreateProfile,
    this.onUpdateProfile,
    this.onDeleteProfile,
    this.onGuestEntry,
    this.onEnterTestMode,
    this.enableAnimation = true,
    this.autoPlayAudio = true,
    this.showEntryOverlayInitially = false,
    this.openEntryOnTap = false,
    this.creditLabel = 'FREE PLAY',
    this.credits = 0,
  });

  final ArcadeTextureAtlas? atlas;
  final ArcadeA000Catalog? a000Catalog;
  final ChuniAudioEngine? audioEngine;
  final VfsVersionInfo? versionInfo;
  final NetworkSyncMode networkSyncMode;
  final String? serverEndpoint;
  final PlayerProfile? activeProfile;
  final List<PlayerProfile> profiles;

  /// Fired when the player taps Touch-to-Start / Aime Guide (or presses Enter/Space).
  final VoidCallback? onTapToStart;

  /// Optional external handler when the player taps the quick player switch pill.
  /// If omitted, [ArcadeAttractScreen] opens its built-in [ArcadeEntryProfileOverlay].
  final VoidCallback? onOpenProfileOverlay;

  final ValueChanged<PlayerProfile>? onSelectProfile;
  final ValueChanged<PlayerProfile>? onCreateProfile;
  final ValueChanged<PlayerProfile>? onUpdateProfile;
  final ValueChanged<String>? onDeleteProfile;
  final VoidCallback? onGuestEntry;

  /// Optional hidden `SYSTEM TEST MENU` trigger (`F1` / `1` / 1.5s top-left hold).
  final VoidCallback? onEnterTestMode;

  final bool enableAnimation;
  final bool autoPlayAudio;
  final bool showEntryOverlayInitially;
  final bool openEntryOnTap;
  final String creditLabel;
  final int credits;

  @override
  State<ArcadeAttractScreen> createState() => _ArcadeAttractScreenState();
}

class _ArcadeAttractScreenState extends State<ArcadeAttractScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  bool _showingEntryOverlay = false;

  // Cached DDS images
  ui.Image? _advMainImg;
  ui.Image? _segaLogoImg;
  ui.Image? _allnetLogoImg;
  ui.Image? _entryMainImg;
  ui.Image? _entryAimeImg;
  ui.Image? _entryReaderImg;
  ui.Image? _commonFrame01Img;
  ui.Image? _ratingPlateImg;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _showingEntryOverlay = widget.showEntryOverlayInitially;
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    );
    if (widget.enableAnimation) {
      _animController.repeat();
    }
    _bindTextures();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);

    if (widget.autoPlayAudio && widget.audioEngine != null) {
      unawaited(
        widget.audioEngine!.playSystemBgm(ArcadeBgmKind.titleAttract),
      );
    }
  }

  @override
  void didUpdateWidget(covariant ArcadeAttractScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enableAnimation && !_animController.isAnimating) {
      _animController.repeat();
    } else if (!widget.enableAnimation && _animController.isAnimating) {
      _animController.stop();
    }
    if (widget.atlas != oldWidget.atlas) {
      _bindTextures();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _animController.dispose();
    super.dispose();
  }

  void _bindTextures() {
    final atlas = widget.atlas ?? ArcadeTextureAtlas.instance;
    final token = ++_loadToken;

    _advMainImg = atlas.getCached(ArcadeAttractUvPresets.texAdvertiseMain);
    _segaLogoImg = atlas.getCached(ArcadeAttractUvPresets.texAdvertiseSegaLogo);
    _allnetLogoImg =
        atlas.getCached(ArcadeAttractUvPresets.texAdvertiseAllnetLogo);
    _entryMainImg = atlas.getCached(ArcadeAttractUvPresets.texEntryMain);
    _entryAimeImg = atlas.getCached(ArcadeAttractUvPresets.texEntryAimeCard);
    _entryReaderImg = atlas.getCached(ArcadeAttractUvPresets.texEntryReader);
    _commonFrame01Img = atlas.getCached(ArcadeAttractUvPresets.texCommonFrame01);
    _ratingPlateImg = atlas.getCached(ArcadeAttractUvPresets.texCommonRating);

    void load(String key, void Function(ui.Image?) assign) {
      if (atlas.getCached(key) != null) return;
      atlas.loadTexture(key).then((img) {
        if (!mounted || token != _loadToken || img == null) return;
        setState(() => assign(img));
      });
    }

    load(ArcadeAttractUvPresets.texAdvertiseMain, (i) => _advMainImg = i);
    load(ArcadeAttractUvPresets.texAdvertiseSegaLogo, (i) => _segaLogoImg = i);
    load(ArcadeAttractUvPresets.texAdvertiseAllnetLogo,
        (i) => _allnetLogoImg = i);
    load(ArcadeAttractUvPresets.texEntryMain, (i) => _entryMainImg = i);
    load(ArcadeAttractUvPresets.texEntryAimeCard, (i) => _entryAimeImg = i);
    load(ArcadeAttractUvPresets.texEntryReader, (i) => _entryReaderImg = i);
    load(ArcadeAttractUvPresets.texCommonFrame01, (i) => _commonFrame01Img = i);
    load(ArcadeAttractUvPresets.texCommonRating, (i) => _ratingPlateImg = i);
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!mounted || _showingEntryOverlay) return false;
    if (event is! KeyDownEvent) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      _handleTouchToStart();
      return true;
    }
    return false;
  }

  void _handleTouchToStart() {
    widget.audioEngine?.triggerCardScan();
    widget.audioEngine?.triggerConfirm();
    if (widget.openEntryOnTap) {
      setState(() => _showingEntryOverlay = true);
      return;
    }
    widget.onTapToStart?.call();
  }

  void _handleOpenProfileSwitch() {
    widget.audioEngine?.triggerCardScan();
    if (widget.onOpenProfileOverlay != null) {
      widget.onOpenProfileOverlay!();
      return;
    }
    setState(() => _showingEntryOverlay = true);
  }

  String _versionCodeLabel() {
    final info = widget.versionInfo;
    if (info == null) return 'SDHD 2.50.00';
    final minor = info.verMinor.toString().padLeft(2, '0');
    final rel = info.verRelease.toString().padLeft(2, '0');
    return 'SDHD ${info.verMajor}.$minor.$rel';
  }

  String _shortVersionTag() {
    final info = widget.versionInfo;
    if (info == null) return 'v2.50 X-VERSE';
    final minor = info.verMinor.toString().padLeft(2, '0');
    return 'v${info.verMajor}.$minor X-VERSE';
  }

  @override
  Widget build(BuildContext context) {
    final isOnline =
        widget.networkSyncMode == NetworkSyncMode.onlineCustomServer;

    final Widget screen = Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // Z0: Shared Bright X-VERSE Sky Backdrop
        ArcadeBrightSkyBackdrop(
          atlas: widget.atlas,
          animate: widget.enableAnimation,
        ),

        // Z1-Z4: Fixed-Viewport Canonical 1920x1080 Attract Composition
        Arcade1080pCanvas(
          child: Stack(
            children: <Widget>[
              // Z1: Top Arcade Telemetry Ribbon (NO dev/engineering buttons!)
              Positioned(
                left: 34,
                top: 14,
                child: _buildTopLeftArcadeTelemetry(isOnline: isOnline),
              ),

              // Top-Right Quick Player Switch Pill (pure non-Material slanted plate)
              if (widget.activeProfile != null)
                Positioned(
                  right: 36,
                  top: 14,
                  child: _buildQuickPlayerSwitchPill(widget.activeProfile!),
                ),

              // Z2: Official CHUNITHM X-VERSE Hero Logo Assembly (Center 960, 345)
              Positioned(
                left: 160,
                top: 96,
                width: 1600,
                height: 495,
                child: _buildHeroLogoAssembly(),
              ),

              // Z3: Interactive Aime Card / Touch-to-Start Guide Panel
              Positioned(
                left: 240,
                top: 598,
                width: 1440,
                height: 258,
                child: _buildTouchAimeStartPanel(),
              ),

              // Z4: Anchored Corporate Logos (ALL.Net & SEGA) + Copyright Strip
              Positioned(
                left: 44,
                bottom: 92,
                child: _buildAllnetCornerLogo(),
              ),
              Positioned(
                right: 44,
                bottom: 92,
                child: _buildSegaCornerLogo(),
              ),
              Positioned(
                left: 560,
                right: 560,
                bottom: 92,
                height: 64,
                child: _buildCopyrightStrip(),
              ),

              // Bottom Slanted Arcade Status Marquee Bar
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 82,
                child: _buildBottomArcadeStatusMarquee(isOnline: isOnline),
              ),
            ],
          ),
        ),

        // Optional Built-In Bright X-VERSE Aime Entry / Profile Overlay
        if (_showingEntryOverlay)
          Positioned.fill(
            child: ArcadeEntryProfileOverlay(
              key: const Key('attract_embedded_entry_overlay'),
              profiles: widget.profiles.isNotEmpty
                  ? widget.profiles
                  : (widget.activeProfile != null
                      ? <PlayerProfile>[widget.activeProfile!]
                      : const <PlayerProfile>[]),
              activeProfileId: widget.activeProfile?.id,
              atlas: widget.atlas,
              a000Catalog: widget.a000Catalog,
              audioEngine: widget.audioEngine,
              enableAnimation: widget.enableAnimation,
              onSelectProfile: (profile) =>
                  widget.onSelectProfile?.call(profile),
              onCreateProfile: (profile) =>
                  widget.onCreateProfile?.call(profile),
              onUpdateProfile: (profile) =>
                  widget.onUpdateProfile?.call(profile),
              onDeleteProfile: (id) => widget.onDeleteProfile?.call(id),
              onConfirmEntry: (_) {
                setState(() => _showingEntryOverlay = false);
                widget.onTapToStart?.call();
              },
              onGuestEntry: () {
                setState(() => _showingEntryOverlay = false);
                if (widget.onGuestEntry != null) {
                  widget.onGuestEntry!();
                } else {
                  widget.onTapToStart?.call();
                }
              },
              onBack: () => setState(() => _showingEntryOverlay = false),
            ),
          ),
      ],
    );

    if (widget.onEnterTestMode != null) {
      return ArcadeTestModeTrigger(
        onEnterTestMode: widget.onEnterTestMode!,
        child: screen,
      );
    }
    return screen;
  }

  Widget _buildTopLeftArcadeTelemetry({required bool isOnline}) {
    final statusDotColor =
        isOnline ? const Color(0xFF00E676) : const Color(0xFFFFB300);
    final statusText = isOnline ? 'ONLINE' : 'LOCAL';

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ArcadeSlantedPlate(
          key: const Key('attract_version_strip'),
          skewOffset: 14,
          backgroundColor: const Color(0xF6FFFFFF),
          borderColor: ArcadeXversePalette.xverseNavyOutline,
          accentColor: ArcadeXversePalette.xverseYellow,
          accentWidth: 6,
          borderWidth: 2.0,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                _versionCodeLabel(),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  fontFamily: 'monospace',
                  color: ArcadeXversePalette.xverseInk,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(width: 14),
              CustomPaint(
                size: const Size(12, 12),
                painter: _StatusBeaconPainter(color: statusDotColor),
              ),
              const SizedBox(width: 6),
              Text(
                'ALL.Net $statusText',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  color: ArcadeXversePalette.xverseInk,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        ArcadeParallelogramStrip(
          color: ArcadeXversePalette.xverseYellow,
          borderColor: ArcadeXversePalette.xverseNavyOutline,
          skewOffset: 14,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
          child: Text(
            widget.creditLabel,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w900,
              color: ArcadeXversePalette.xverseInk,
              letterSpacing: 1.2,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickPlayerSwitchPill(PlayerProfile profile) {
    final tierColor =
        ArcadeAttractUvPresets.ratingTierColor(profile.totalRating);
    return GestureDetector(
      key: const Key('attract_player_switch_pill'),
      onTap: _handleOpenProfileSwitch,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: ArcadeSlantedPlate(
          skewOffset: 16,
          backgroundColor: const Color(0xF6FFFFFF),
          borderColor: ArcadeXversePalette.xverseCyan,
          accentColor: tierColor,
          accentWidth: 8,
          borderWidth: 2.5,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // Mini Aime indicator badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                color: ArcadeXversePalette.xverseNavyOutline,
                child: const Text(
                  'Aime',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: ArcadeXversePalette.xverseYellow,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                profile.displayName,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: ArcadeXversePalette.xverseInk,
                ),
              ),
              const SizedBox(width: 14),
              // Tiered Rating Plate (`CHU_UI_Common_rating_00_v13.dds`) + Bitmap Rating readout
              SizedBox(
                height: 36,
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    if (_ratingPlateImg != null)
                      ArcadeSprite(
                        image: _ratingPlateImg,
                        crop: ArcadeAttractUvPresets.ratingPlateFor(
                          profile.totalRating,
                        ),
                        width: 132,
                        height: 36,
                        fit: BoxFit.contain,
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Text(
                            'RT ',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF475569),
                            ),
                          ),
                          ArcadeBitmapNumberText(
                            value: profile.totalRating.toStringAsFixed(2),
                            fontSpec:
                                ArcadeAttractUvPresets.headerRatingFontSpec(
                              profile.totalRating,
                            ),
                            image: _commonFrame01Img,
                            digitHeight: 22,
                            fallbackColor: tierColor,
                            fallbackOutlineColor:
                                ArcadeXversePalette.xverseNavyOutline,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                color: ArcadeXversePalette.xverseYellow,
                child: const Text(
                  'SWITCH',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: ArcadeXversePalette.xverseInk,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroLogoAssembly() {
    return AnimatedBuilder(
      animation: _animController,
      builder: (context, _) {
        final t = widget.enableAnimation ? _animController.value : 0.25;
        final breath = 1.0 + 0.014 * math.sin(t * math.pi * 2);
        final floatDy = math.sin(t * math.pi * 2) * 5.0;
        final glintProgress = (t * 1.45) % 1.0;

        return Transform.translate(
          offset: Offset(0, floatDy),
          child: Transform.scale(
            scale: breath,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                if (_advMainImg != null) ...[
                  // Backing shadow (`crop[13]=(0, 687, 514, 271)`)
                  Positioned(
                    top: 66,
                    child: ArcadeSprite(
                      image: _advMainImg,
                      crop: ArcadeAttractUvPresets.logoBackingShadow,
                      width: 771,
                      height: 406,
                      opacity: 0.78,
                    ),
                  ),
                  // Left Mecha Wing (`crop[24]=(1232, 180, 296, 166)`)
                  Positioned(
                    left: 268,
                    top: 162,
                    child: ArcadeSprite(
                      image: _advMainImg,
                      crop: ArcadeAttractUvPresets.logoWingLeft,
                      width: 318,
                      height: 178,
                    ),
                  ),
                  // Right Mecha Wing (`crop[22]=(1232, 843, 257, 137)`)
                  Positioned(
                    right: 282,
                    top: 176,
                    child: ArcadeSprite(
                      image: _advMainImg,
                      crop: ArcadeAttractUvPresets.logoWingRight,
                      width: 282,
                      height: 150,
                    ),
                  ),
                  // CHUNITHM Main Wordmark (`crop[48]=(770, 0, 489, 88)`) + TM
                  Positioned(
                    top: 24,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        ArcadeSprite(
                          image: _advMainImg,
                          crop: ArcadeAttractUvPresets.logoChunithmWordmark,
                          width: 612,
                          height: 110,
                        ),
                        const SizedBox(width: 4),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: ArcadeSprite(
                            image: _advMainImg,
                            crop: ArcadeAttractUvPresets.logoTmMark,
                            width: 28,
                            height: 16,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // X-VERSE Main Emblem (`crop[26]=(0, 303, 768, 300)`)
                  Positioned(
                    top: 126,
                    child: ArcadeSprite(
                      image: _advMainImg,
                      crop: ArcadeAttractUvPresets.logoXverseMain,
                      width: 820,
                      height: 320,
                    ),
                  ),
                  // X-VERSE Shimmer Highlight (`crop[18]=(0, 0, 768, 301)`)
                  Positioned(
                    top: 126,
                    child: ArcadeSprite(
                      image: _advMainImg,
                      crop: ArcadeAttractUvPresets.logoXverseHighlight,
                      width: 820,
                      height: 320,
                      blendMode: BlendMode.plus,
                      opacity: 0.20 + 0.16 * math.sin(t * math.pi * 2).abs(),
                    ),
                  ),
                  // Japanese Subtitle Ribbon (`crop[37]=(0, 960, 329, 42)`)
                  Positioned(
                    bottom: 8,
                    child: ArcadeSprite(
                      image: _advMainImg,
                      crop: ArcadeAttractUvPresets.logoJpSubtitle,
                      width: 376,
                      height: 48,
                    ),
                  ),
                ] else
                  _buildVectorFallbackLogo(),

                // Subtle radial-feathered diagonal specular glint sweep (zero hard rectangular clip edges!)
                if (widget.enableAnimation)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _LogoDiagonalGlintPainter(
                          progress: glintProgress,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildVectorFallbackLogo() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        const ArcadeOutlinedText(
          'CHUNITHM',
          fontSize: 64,
          fillColor: ArcadeXversePalette.xverseWhite,
          outlineColor: ArcadeXversePalette.xverseNavyOutline,
          outlineWidth: 10.0,
          letterSpacing: 12.0,
        ),
        const SizedBox(height: 6),
        ArcadeParallelogramStrip(
          color: ArcadeXversePalette.xverseYellow,
          borderColor: ArcadeXversePalette.xverseNavyOutline,
          borderWidth: 5.0,
          skewOffset: 34,
          padding: const EdgeInsets.symmetric(horizontal: 66, vertical: 18),
          child: const ArcadeOutlinedText(
            'X-VERSE',
            fontSize: 112,
            fillGradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                Color(0xFFFFFFFF),
                Color(0xFF00C8FF),
                Color(0xFF13264D),
              ],
            ),
            outlineColor: ArcadeXversePalette.xverseWhite,
            outlineWidth: 8.0,
            letterSpacing: 10.0,
          ),
        ),
        const SizedBox(height: 12),
        const ArcadeOutlinedText(
          'チュウニズム クロスバース',
          fontSize: 24,
          fillColor: ArcadeXversePalette.xverseInk,
          outlineColor: ArcadeXversePalette.xverseWhite,
          outlineWidth: 5.0,
          letterSpacing: 4.0,
        ),
      ],
    );
  }

  Widget _buildTouchAimeStartPanel() {
    return AnimatedBuilder(
      animation: _animController,
      builder: (context, _) {
        final t = widget.enableAnimation ? _animController.value : 0.25;
        final pulse = 0.5 + 0.5 * math.sin(t * math.pi * 4);
        final cardBob = math.sin(t * math.pi * 2) * 8.0;

        return GestureDetector(
          key: const Key('attract_touch_to_start'),
          behavior: HitTestBehavior.opaque,
          onTap: _handleTouchToStart,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                // Interactive Aime Guide Cluster (left-center) + Start Belt (right-center)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    // Pulsing Aime Reader & Card Guide Badge
                    SizedBox(
                      width: 280,
                      height: 224,
                      child: Stack(
                        alignment: Alignment.center,
                        children: <Widget>[
                          // Pulsing light ring
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _TouchRingPulsePainter(phase: t),
                            ),
                          ),
                          if (_entryReaderImg != null)
                            Positioned(
                              bottom: 12,
                              child: ArcadeSprite(
                                image: _entryReaderImg,
                                crop: ArcadeAttractUvPresets
                                    .entryReaderDiagramCrop,
                                width: 220,
                                height: 126,
                                fit: BoxFit.contain,
                              ),
                            ),
                          Positioned(
                            top: 16 + cardBob,
                            child: _entryAimeImg != null
                                ? ArcadeSprite(
                                    image: _entryAimeImg,
                                    crop: ArcadeAttractUvPresets
                                        .entryAimeCardCrop,
                                    width: 158,
                                    height: 128,
                                    fit: BoxFit.contain,
                                  )
                                : ArcadeSlantedPlate(
                                    width: 132,
                                    height: 82,
                                    backgroundColor:
                                        ArcadeXversePalette.xverseWhite,
                                    borderColor:
                                        ArcadeXversePalette.xverseCyan,
                                    accentColor:
                                        ArcadeXversePalette.xverseYellow,
                                    child: const Center(
                                      child: Text(
                                        'Aime',
                                        style: TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w900,
                                          color: ArcadeXversePalette.xverseInk,
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 24),

                    // Center Pulsing Slanted Start Belt
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          // Main yellow/white/cyan slanted Start Belt
                          Transform.scale(
                            scale: 1.0 + 0.018 * pulse,
                            child: ArcadeSlantedPlate(
                              width: 960,
                              height: 112,
                              skewOffset: 28,
                              chamfer: 10,
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: <Color>[
                                  Color.lerp(
                                    ArcadeXversePalette.xverseYellow,
                                    ArcadeXversePalette.xverseWhite,
                                    0.18 * pulse,
                                  )!,
                                  ArcadeXversePalette.xverseGold,
                                ],
                              ),
                              borderColor: ArcadeXversePalette.xverseWhite,
                              borderWidth: 4.5,
                              accentColor: ArcadeXversePalette.xverseCyan,
                              accentWidth: 14,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 34,
                                vertical: 10,
                              ),
                              child: Stack(
                                alignment: Alignment.center,
                                children: <Widget>[
                                  if (_entryMainImg != null)
                                    Opacity(
                                      opacity: 0.24,
                                      child: ArcadeSprite(
                                        image: _entryMainImg,
                                        crop: ArcadeAttractUvPresets
                                            .entryStartBelt,
                                        width: 760,
                                        height: 64,
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        CustomPaint(
                                          size: const Size(28, 32),
                                          painter: _ArcadeChevronPainter(
                                            color:
                                                ArcadeXversePalette.xverseCyan,
                                            pointingRight: true,
                                          ),
                                        ),
                                        const SizedBox(width: 18),
                                        const ArcadeOutlinedText(
                                          'TOUCH AIME / TAP TO START',
                                          fontSize: 34,
                                          fillColor:
                                              ArcadeXversePalette.xverseInk,
                                          outlineColor:
                                              ArcadeXversePalette.xverseWhite,
                                          outlineWidth: 6.0,
                                          letterSpacing: 2.2,
                                        ),
                                        const SizedBox(width: 18),
                                        CustomPaint(
                                          size: const Size(28, 32),
                                          painter: _ArcadeChevronPainter(
                                            color:
                                                ArcadeXversePalette.xverseCyan,
                                            pointingRight: false,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          // Sub-prompt row centered cleanly below start belt (zero white-on-cream ghost text)
                          SizedBox(
                            width: 960,
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: const ArcadeOutlinedText(
                                  'PRESS ENTER / SPACE OR TAP ANYWHERE ON THE START BELT',
                                  fontSize: 16,
                                  fillColor: ArcadeXversePalette.xverseInk,
                                  outlineColor: ArcadeXversePalette.xverseWhite,
                                  outlineWidth: 4.5,
                                  letterSpacing: 1.1,
                                ),
                              ),
                            ),
                          ),
                        ],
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

  Widget _buildAllnetCornerLogo() {
    if (_allnetLogoImg != null) {
      return ArcadeSprite(
        key: const Key('attract_allnet_logo'),
        image: _allnetLogoImg,
        width: 210,
        height: 105,
        fit: BoxFit.contain,
      );
    }
    return const ArcadeOutlinedText(
      'ALL.Net',
      key: Key('attract_allnet_logo'),
      fontSize: 28,
      fillColor: ArcadeXversePalette.xverseInk,
      outlineColor: ArcadeXversePalette.xverseWhite,
      outlineWidth: 4.0,
    );
  }

  Widget _buildSegaCornerLogo() {
    if (_segaLogoImg != null) {
      return ArcadeSprite(
        key: const Key('attract_sega_logo'),
        image: _segaLogoImg,
        width: 240,
        height: 114,
        fit: BoxFit.contain,
      );
    }
    return const ArcadeOutlinedText(
      'SEGA',
      key: Key('attract_sega_logo'),
      fontSize: 34,
      fillColor: Color(0xFF0066CC),
      outlineColor: ArcadeXversePalette.xverseWhite,
      outlineWidth: 5.0,
      letterSpacing: 4.0,
    );
  }

  Widget _buildCopyrightStrip() {
    if (_advMainImg != null) {
      return Center(
        child: ArcadeSprite(
          image: _advMainImg,
          crop: ArcadeAttractUvPresets.logoCopyrightStrip,
          width: 560,
          height: 64,
          fit: BoxFit.contain,
        ),
      );
    }
    return const Center(
      child: ArcadeOutlinedText(
        '© SEGA  /  CHUNITHM X-VERSE CLEAN-ROOM CLIENT',
        fontSize: 15,
        fillColor: ArcadeXversePalette.xverseInk,
        outlineColor: ArcadeXversePalette.xverseWhite,
        outlineWidth: 3.0,
      ),
    );
  }

  Widget _buildBottomArcadeStatusMarquee({required bool isOnline}) {
    final statusDotColor =
        isOnline ? const Color(0xFF00E676) : const Color(0xFFFFB300);
    final statusLabel = isOnline
        ? (widget.serverEndpoint != null && widget.serverEndpoint!.isNotEmpty
            ? 'ALL.Net ONLINE (${widget.serverEndpoint})'
            : 'ALL.Net ONLINE')
        : 'ALL.Net OFFLINE / LOCAL';

    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 16, 26, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          // Left: FREE PLAY / CREDIT(S) slanted black-and-yellow mecha plate
          ArcadeParallelogramStrip(
            key: const Key('attract_credit_marquee'),
            color: ArcadeXversePalette.xverseInk,
            borderColor: ArcadeXversePalette.xverseYellow,
            borderWidth: 2.5,
            skewOffset: 18,
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  widget.creditLabel,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: ArcadeXversePalette.xverseYellow,
                    letterSpacing: 1.6,
                  ),
                ),
                const SizedBox(width: 18),
                Text(
                  'CREDIT(S) ${widget.credits}',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    fontFamily: 'monospace',
                    color: ArcadeXversePalette.xverseWhite,
                    letterSpacing: 1.2,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 18),
          // Center: Mounted Version Strip
          ArcadeParallelogramStrip(
            color: ArcadeXversePalette.xverseWhite,
            borderColor: ArcadeXversePalette.xverseCyan,
            borderWidth: 2.0,
            skewOffset: 16,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
            child: Text(
              _shortVersionTag(),
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w900,
                color: ArcadeXversePalette.xverseInk,
                letterSpacing: 1.4,
              ),
            ),
          ),
          const Spacer(),
          // Right: Online / Offline ALL.Net Status
          ArcadeParallelogramStrip(
            key: const Key('attract_allnet_status_marquee'),
            color: ArcadeXversePalette.xverseWhite,
            borderColor: ArcadeXversePalette.xverseNavyOutline,
            borderWidth: 2.0,
            skewOffset: 16,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                CustomPaint(
                  size: const Size(14, 14),
                  painter: _StatusBeaconPainter(color: statusDotColor),
                ),
                const SizedBox(width: 10),
                Text(
                  statusLabel,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: ArcadeXversePalette.xverseInk,
                    letterSpacing: 0.9,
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

/// Soft radial-feathered diagonal specular glint across the logo assembly.
class _LogoDiagonalGlintPainter extends CustomPainter {
  const _LogoDiagonalGlintPainter({
    required this.progress,
  });

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Brief bright sweep across 0.0..0.38 of each animation cycle
    if (progress > 0.38) return;
    final t = (progress / 0.38).clamp(0.0, 1.0);
    final cx = size.width * (0.24 + t * 0.52);
    final cy = size.height * 0.50;
    final alpha = math.sin(t * math.pi) * 0.34;
    final radius = math.min(size.width, size.height) * 0.44;

    canvas.save();
    canvas.translate(cx, cy);
    canvas.rotate(-0.32);
    final rect = Rect.fromCenter(
      center: Offset.zero,
      width: radius * 0.68,
      height: radius * 1.45,
    );
    canvas.drawOval(
      rect,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = RadialGradient(
          colors: <Color>[
            Color.fromRGBO(255, 255, 255, alpha),
            Color.fromRGBO(255, 245, 190, alpha * 0.45),
            const Color(0x00FFFFFF),
          ],
          stops: const <double>[0.0, 0.45, 1.0],
        ).createShader(rect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LogoDiagonalGlintPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Pulsing concentric light ring around the interactive Aime guide.
class _TouchRingPulsePainter extends CustomPainter {
  const _TouchRingPulsePainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = Offset(size.width * 0.5, size.height * 0.55);
    final maxR = math.min(size.width, size.height) * 0.48;

    // Soft radiant backing glow
    canvas.drawCircle(
      center,
      maxR * 0.85,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            ArcadeXversePalette.xverseCyan.withValues(alpha: 0.24),
            ArcadeXversePalette.xverseYellow.withValues(alpha: 0.14),
            const Color(0x00FFFFFF),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: maxR * 0.85)),
    );

    for (int i = 0; i < 3; i++) {
      final t = (phase * 2.0 + i / 3.0) % 1.0;
      final r = maxR * (0.25 + 0.75 * t);
      final alpha = (1.0 - t) * 0.78;
      final c = i == 1
          ? ArcadeXversePalette.xverseYellow
          : ArcadeXversePalette.xverseCyan;
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..color = c.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TouchRingPulsePainter oldDelegate) =>
      oldDelegate.phase != phase;
}

/// Crisp geometric double-chevron arrow (pure CustomPaint vector chrome).
class _ArcadeChevronPainter extends CustomPainter {
  const _ArcadeChevronPainter({
    required this.color,
    required this.pointingRight,
  });

  final Color color;
  final bool pointingRight;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter;

    for (final dx in <double>[0.0, size.width * 0.36]) {
      final path = Path();
      if (pointingRight) {
        path
          ..moveTo(dx + 2, 4)
          ..lineTo(dx + size.width * 0.52, size.height * 0.5)
          ..lineTo(dx + 2, size.height - 4);
      } else {
        path
          ..moveTo(size.width - dx - 2, 4)
          ..lineTo(size.width - dx - size.width * 0.52, size.height * 0.5)
          ..lineTo(size.width - dx - 2, size.height - 4);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ArcadeChevronPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.pointingRight != pointingRight;
}

/// Crisp geometric status beacon dot (replaces Material icons).
class _StatusBeaconPainter extends CustomPainter {
  const _StatusBeaconPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final r = math.min(size.width, size.height) * 0.45;
    canvas.drawCircle(
      center,
      r,
      Paint()..color = color,
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = ArcadeXversePalette.xverseNavyOutline,
    );
  }

  @override
  bool shouldRepaint(covariant _StatusBeaconPainter oldDelegate) =>
      oldDelegate.color != color;
}
