import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import '../../core_types/core_types.dart';
import 'highway_3d_painter.dart';
import 'highway_shader_host.dart';
import 'note_texture_atlas.dart';

/// Complete 120fps CHUNITHM X-VERSE arcade gameplay stage combining:
/// - Authentic textured 16-track 3D highway (`Highway3DPainter`)
/// - In-lane translucent bitmap combo (`chu_count_combo.afb`) & judge art (`CHU_EF_Tap_text_v10.afb`)
/// - Authentic Top Arcade HUD (`CHU_UI_playing_00_v11.dds` + `A000/frame` + `chu_count_score.afb`)
/// - Zero Material widgets and zero dark `#070A14` SaaS dashboard panels.
class GameplayStageView extends StatefulWidget {
  const GameplayStageView({
    super.key,
    required this.chart,
    required this.snapshot,
    required this.inputState,
    required this.settings,
    required this.currentTimeMs,
    this.song,
    this.wallTimeSec = 0.0,
    this.shaderHost,
    this.textureAtlas,
    this.engineBridge,
    this.stageBackgroundPath,
    this.stageNotesFieldAfbPath,
    this.stageBaseAfbPath,
    this.stageLineColor,
    this.framePath,
    this.songJacketImage,
    this.forceCanvasFallback = false,
    this.showBuiltInPracticeBar = false,
    this.practiceOverlay,
    this.airOverlay,
    this.sliderOverlay,
    this.onPausePressed,
    this.onRestartPressed,
    this.onExitPressed,
    this.onPlaybackRateChanged,
    this.onSetLoopA,
    this.onSetLoopB,
    this.onClearLoop,
    this.onJumpToLoopA,
    this.onToggleAutoPlay,
  });

  final CompiledChart chart;
  final SessionSnapshot snapshot;
  final InputFrameState inputState;
  final GameplaySettings settings;
  final double currentTimeMs;
  final SongEntry? song;
  final double wallTimeSec;

  final HighwayShaderHost? shaderHost;
  final NoteTextureAtlas? textureAtlas;
  final ChuniEngineBridge? engineBridge;
  final String? stageBackgroundPath;
  final String? stageNotesFieldAfbPath;
  final String? stageBaseAfbPath;
  final String? stageLineColor;
  final String? framePath;
  final ui.Image? songJacketImage;
  final bool forceCanvasFallback;
  final bool showBuiltInPracticeBar;

  final Widget? practiceOverlay;
  final Widget? airOverlay;
  final Widget? sliderOverlay;

  final VoidCallback? onPausePressed;
  final VoidCallback? onRestartPressed;
  final VoidCallback? onExitPressed;
  final ValueChanged<double>? onPlaybackRateChanged;
  final VoidCallback? onSetLoopA;
  final VoidCallback? onSetLoopB;
  final VoidCallback? onClearLoop;
  final VoidCallback? onJumpToLoopA;
  final VoidCallback? onToggleAutoPlay;

  static String formatScore7(int score) {
    final clamped = score.clamp(0, 9999999);
    final raw = clamped.toString().padLeft(7, '0');
    return '${raw.substring(0, 1)},${raw.substring(1, 4)},${raw.substring(4, 7)}';
  }

  static String formatSssPlusDelta(int delta) {
    return delta >= 0 ? '+$delta' : '$delta';
  }

  @override
  State<GameplayStageView> createState() => _GameplayStageViewState();
}

class _GameplayStageViewState extends State<GameplayStageView> {
  HighwayShaderHost? _ownedShaderHost;
  NoteTextureAtlas? _ownedTextureAtlas;
  ui.Image? _loadedJacket;
  int _jacketLoadToken = 0;
  final HighwayRenderScratch _scratch = HighwayRenderScratch();

  HighwayShaderHost get _effectiveShaderHost =>
      widget.shaderHost ?? _ownedShaderHost!;

  NoteTextureAtlas? get _effectiveTextureAtlas =>
      widget.textureAtlas ?? _ownedTextureAtlas;

  @override
  void initState() {
    super.initState();
    if (widget.shaderHost == null) {
      _ownedShaderHost = HighwayShaderHost(
        forceCanvasFallback: widget.forceCanvasFallback,
      );
      if (!widget.forceCanvasFallback) {
        _ownedShaderHost!.ensureLoaded();
      }
    }
    _initOwnedAtlasIfNeeded();
    _loadJacketIfNeeded();
  }

  void _initOwnedAtlasIfNeeded() {
    if (widget.textureAtlas != null) return;
    _ownedTextureAtlas?.dispose();
    _ownedTextureAtlas = NoteTextureAtlas();
    // Skip filesystem auto-load only when forceCanvasFallback is explicitly
    // requested with no bridge (headless widget tests with zero disk I/O),
    // otherwise warm all authentic SVO/DDS/AFB/Stage/Frame arcade textures!
    if (!widget.forceCanvasFallback || widget.engineBridge != null) {
      final isAndroidMobile =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      _ownedTextureAtlas!.loadAuthenticArcadeAssets(
        bridge: widget.engineBridge,
        stageBackgroundPath: widget.stageBackgroundPath,
        stageNotesFieldAfbPath: widget.stageNotesFieldAfbPath,
        stageBaseAfbPath: widget.stageBaseAfbPath,
        stageLineColor: widget.stageLineColor,
        framePath: widget.framePath,
        includeHighResReactionFlipbooks:
            !widget.forceCanvasFallback && !isAndroidMobile,
      );
    }
  }

  void _loadJacketIfNeeded() {
    if (widget.songJacketImage != null) {
      _loadedJacket = widget.songJacketImage;
      return;
    }
    final rel = widget.song?.jacketRelPath ?? '';
    if (rel.isEmpty) return;
    final token = ++_jacketLoadToken;
    final cached = ArcadeTextureAtlas.instance.getCached(rel);
    if (cached != null) {
      _loadedJacket = cached;
      return;
    }
    ArcadeTextureAtlas.instance.loadTexture(rel).then((img) {
      if (!mounted || token != _jacketLoadToken) return;
      if (img != null && img != _loadedJacket) {
        setState(() => _loadedJacket = img);
      }
    });
  }

  @override
  void didUpdateWidget(covariant GameplayStageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shaderHost != widget.shaderHost) {
      if (widget.shaderHost != null) {
        _ownedShaderHost?.dispose();
        _ownedShaderHost = null;
      } else if (_ownedShaderHost == null) {
        _ownedShaderHost = HighwayShaderHost(
          forceCanvasFallback: widget.forceCanvasFallback,
        );
        if (!widget.forceCanvasFallback) {
          _ownedShaderHost!.ensureLoaded();
        }
      }
    }
    if (oldWidget.textureAtlas != widget.textureAtlas ||
        oldWidget.engineBridge != widget.engineBridge ||
        oldWidget.stageBackgroundPath != widget.stageBackgroundPath ||
        oldWidget.framePath != widget.framePath) {
      if (widget.textureAtlas != null) {
        _ownedTextureAtlas?.dispose();
        _ownedTextureAtlas = null;
      } else {
        _initOwnedAtlasIfNeeded();
      }
    }
    if (oldWidget.song?.jacketRelPath != widget.song?.jacketRelPath ||
        oldWidget.songJacketImage != widget.songJacketImage) {
      _loadJacketIfNeeded();
    }
  }

  @override
  void dispose() {
    _ownedShaderHost?.dispose();
    _ownedTextureAtlas?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final diff = Difficulty.fromIndex(widget.chart.diffIdx);
    final displayTitle = (widget.song?.translatedTitle?.isNotEmpty ?? false)
        ? widget.song!.translatedTitle!
        : (widget.chart.title.isNotEmpty
            ? widget.chart.title
            : (widget.song?.title ?? 'UNKNOWN TRACK'));
    final displayArtist = widget.song?.artist.isNotEmpty == true
        ? widget.song!.artist
        : widget.chart.artist;
    final constantValue = widget.chart.constant > 0
        ? widget.chart.constant
        : (widget.song?.fumenFor(widget.chart.diffIdx)?.constant ?? 0.0);
    final fumenMeta = widget.song?.fumenFor(widget.chart.diffIdx);
    final levelBadge = (fumenMeta != null && fumenMeta.level > 0)
        ? fumenMeta.levelBadge
        : (constantValue > 0
            ? (constantValue - constantValue.floor() >= 0.5
                ? '${constantValue.floor()}+'
                : '${constantValue.floor()}')
            : '--');

    final showPracticeStrip = widget.practiceOverlay == null &&
        (widget.showBuiltInPracticeBar ||
            widget.settings.abLoopEnabled ||
            (widget.settings.playbackRate - 1.0).abs() > 0.01);

    return ColoredBox(
      color: const Color(0xFF10203E),
      child: AnimatedBuilder(
        animation: Listenable.merge(<Listenable?>[
          _effectiveShaderHost,
          _effectiveTextureAtlas,
        ]),
        builder: (context, _) {
          final atlas = _effectiveTextureAtlas;
          final hasBitmapCombo = atlas?.comboDigits != null;

          return Stack(
            fit: StackFit.expand,
            children: [
              // 1. 120fps 16-Track Authentic 3D Highway, Stage, Textured Notes,
              //    In-Lane Bitmap COMBO, KeyBeams, Starbursts & Judge Art
              RepaintBoundary(
                child: CustomPaint(
                  isComplex: true,
                  willChange: true,
                  painter: Highway3DPainter(
                    chart: widget.chart,
                    snapshot: widget.snapshot,
                    inputState: widget.inputState,
                    settings: widget.settings,
                    currentTimeMs: widget.currentTimeMs,
                    shaderHost: _effectiveShaderHost,
                    textureAtlas: atlas,
                    scratch: _scratch,
                    wallTimeSec: widget.wallTimeSec,
                  ),
                ),
              ),

              // 2. Semantic accessibility / headless-only combo mirror when
              //    `chu_count_combo.afb` is not loaded (never draws system font
              //    over authentic bitmap combo when `comboDigits != null`!).
              if (widget.settings.fieldInfoDisplayMode ==
                      FieldInfoDisplayMode.combo &&
                  widget.snapshot.combo > 0 &&
                  !hasBitmapCombo)
                Positioned(
                  top: 110,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: _HeadlessComboFallback(snapshot: widget.snapshot),
                  ),
                )
              else if (widget.settings.fieldInfoDisplayMode ==
                      FieldInfoDisplayMode.combo &&
                  widget.snapshot.combo >= 2)
                Semantics(
                  label: '${widget.snapshot.combo} COMBO',
                  child: const SizedBox.shrink(),
                ),

              // 2.5. Authentic CHUNITHM Live Judge Breakdown HUD (JC / J / A / M + F/L)
              //      Seated cleanly on the upper-left stage wing margin so players can
              //      ALWAYS read live judgement counts without obstructing the 3D highway!
              if (widget.settings.showJudgeStatsHud)
                Positioned(
                  top: 102,
                  left: 10,
                  child: SafeArea(
                    bottom: false,
                    child: IgnorePointer(
                      child: _LiveJudgeStatsHud(
                        snapshot: widget.snapshot,
                        showFastLate: widget.settings
                                .effectiveFastLateDisplayMode !=
                            FastLateDisplayMode.off,
                      ),
                    ),
                  ),
                ),

              // 3. Optional Upper-Screen Air Touch Zone Overlay
              if (widget.airOverlay != null)
                Positioned.fill(child: widget.airOverlay!),

              // 4. Authentic CHUNITHM X-VERSE Top Gameplay HUD
              //    (`CHU_UI_playing_00_v11.dds` + `A000/frame` + `chu_count_score.afb`)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: _AuthenticTopArcadeHud(
                    title: displayTitle,
                    artist: displayArtist,
                    difficulty: diff,
                    constant: constantValue,
                    levelBadge: levelBadge,
                    snapshot: widget.snapshot,
                    settings: widget.settings,
                    durationMs: widget.chart.durationMs,
                    currentTimeMs: widget.currentTimeMs,
                    atlas: atlas,
                    jacketImage: widget.songJacketImage ?? _loadedJacket,
                    onPausePressed: widget.onPausePressed,
                  ),
                ),
              ),

              // 5. Practice Overlay Slot (custom or compact slanted arcade bar)
              if (widget.practiceOverlay != null)
                Positioned(
                  top: 108,
                  right: 12,
                  child: widget.practiceOverlay!,
                )
              else if (showPracticeStrip)
                Positioned(
                  top: 108,
                  right: 12,
                  child: _CompactArcadePracticeStrip(
                    settings: widget.settings,
                    onPlaybackRateChanged: widget.onPlaybackRateChanged,
                    onSetLoopA: widget.onSetLoopA,
                    onSetLoopB: widget.onSetLoopB,
                    onClearLoop: widget.onClearLoop,
                    onJumpToLoopA: widget.onJumpToLoopA,
                    onToggleAutoPlay: widget.onToggleAutoPlay,
                    onRestartPressed: widget.onRestartPressed,
                    onExitPressed: widget.onExitPressed,
                  ),
                ),

              // 6. Optional Bottom Ground Slider Slot
              if (widget.sliderOverlay != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: widget.sliderOverlay!,
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Pure `CustomPaint` + `ArcadeSprite` CHUNITHM X-VERSE Top Gameplay HUD
/// matching Screen 5 of `specs/authentic_ui_blueprint.md` & `specs/authentic_stage_fx.md`.
/// ZERO Material widgets, ZERO `#070A14` dark dashboard cards!
class _AuthenticTopArcadeHud extends StatelessWidget {
  const _AuthenticTopArcadeHud({
    required this.title,
    required this.artist,
    required this.difficulty,
    required this.constant,
    required this.levelBadge,
    required this.snapshot,
    required this.settings,
    required this.durationMs,
    required this.currentTimeMs,
    required this.atlas,
    required this.jacketImage,
    this.onPausePressed,
  });

  final String title;
  final String artist;
  final Difficulty difficulty;
  final double constant;
  final String levelBadge;
  final SessionSnapshot snapshot;
  final GameplaySettings settings;
  final double durationMs;
  final double currentTimeMs;
  final NoteTextureAtlas? atlas;
  final ui.Image? jacketImage;
  final VoidCallback? onPausePressed;

  @override
  Widget build(BuildContext context) {
    final formattedScore = GameplayStageView.formatScore7(snapshot.score);
    final rank = ChuniRatingMath.rankForScore(snapshot.score);
    final sssDelta = snapshot.sssPlusPaceDelta;
    final progress =
        durationMs > 0 ? (currentTimeMs / durationMs).clamp(0.0, 1.0) : 0.0;
    final diffColor = ChuniColors.forDifficulty(difficulty);
    final constText = (settings.showDecimalConstant && constant > 0)
        ? ' ${constant.toStringAsFixed(1)}'
        : '';
    final diffLabel = '${difficulty.shortLabel}$constText';

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final isCompact = w < 780;
        final isDesktopHd = w >= 1600;
        final hudHeight = isCompact ? 76.0 : (isDesktopHd ? 116.0 : 94.0);
        final jacketSize = isCompact ? 46.0 : (isDesktopHd ? 74.0 : 58.0);
        final scoreDigitH = isCompact ? 22.0 : (isDesktopHd ? 36.0 : 28.0);

        return SizedBox(
          width: w,
          height: hudHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // 1. Authentic CHUNITHM X-VERSE Top HUD Artwork Backdrop:
              //    Left/Right Difficulty Mecha Wings (`CHU_UI_playing_00_v11.dds`)
              //    + Center Decorative Frame (`A000/frame/frame00000004`)
              //    + Live Clear Gauge Bar (`playingHudGaugeEmpty` / `Filled`)
              //    + Song Progress Line
              Positioned.fill(
                child: CustomPaint(
                  painter: _TopHudChromePainter(
                    difficulty: difficulty,
                    diffColor: diffColor,
                    gaugeRatio: snapshot.gaugeRatio,
                    progress: progress,
                    isAllJustice: snapshot.isAllJustice,
                    isFullCombo: snapshot.isFullCombo,
                    playingHudSheet: atlas?.playingHudSheet,
                    decorativeFrame: atlas?.decorativeFrame,
                  ),
                ),
              ),

              // 1.5. Exact fractional TRACK counter (`1 / 3`) seated cleanly
              //      to the right of baked "TRACK" inside the right wing purple
              //      band, strictly ABOVE "MASTER" (zero overlap at any width!).
              if (atlas?.playingHudSheet != null)
                Positioned(
                  left: w - (w * 0.305) + (w * 0.305) * 0.31,
                  top: hudHeight * 0.96 * 0.23,
                  height: hudHeight * 0.96 * 0.14,
                  child: IgnorePointer(
                    child: FittedBox(
                      fit: BoxFit.contain,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '1 / 3',
                        style: TextStyle(
                          color: const Color(0xFFFFF8D6),
                          fontSize: isCompact ? 10.0 : (isDesktopHd ? 15.0 : 12.0),
                          height: 1.0,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                          shadows: const <Shadow>[
                            Shadow(
                              color: Color(0xCC0A1428),
                              blurRadius: 3,
                              offset: Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              // 2. Foreground Content Row (Left: Jacket + Title + Diff/Const;
              //    Center: Live Rank + Clear/FC/AJ Lamp + Bitmap SCORE;
              //    Right: Fast/Late + SSS+ Delta + AUTO + Discreet Pause)
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 8.0 : 18.0,
                    vertical: isCompact ? 4.0 : 8.0,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // --- LEFT WING: Jacket + Difficulty/Constant + Song Title ---
                      Expanded(
                        flex: 4,
                        child: Row(
                          children: [
                            // Song Jacket Thumbnail with X-VERSE metallic rim
                            _ArcadeJacketFrame(
                              size: jacketSize,
                              jacketImage: jacketImage,
                              borderColor: diffColor,
                            ),
                            SizedBox(width: isCompact ? 6 : 10),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _SlantedArcadeTag(
                                          label: diffLabel,
                                          background: diffColor,
                                          foreground: const Color(0xFFFFFFFF),
                                          fontSize: isCompact ? 9.5 : 11.5,
                                        ),
                                        if (settings.autoPlay) ...[
                                          const SizedBox(width: 5),
                                          _SlantedArcadeTag(
                                            label: 'AUTO',
                                            background: const Color(0xFFFFE100),
                                            foreground: const Color(0xFF0F1B33),
                                            fontSize: isCompact ? 9.0 : 10.5,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  SizedBox(height: isCompact ? 2 : 4),
                                  Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: const Color(0xFFFFFFFF),
                                      fontSize: isCompact ? 12.0 : 15.0,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.3,
                                      shadows: const <Shadow>[
                                        Shadow(
                                          color: Color(0xCC0A1428),
                                          blurRadius: 4,
                                          offset: Offset(0, 1.5),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (!isCompact && artist.isNotEmpty)
                                    Text(
                                      artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xD8E2EEFF),
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        shadows: <Shadow>[
                                          Shadow(
                                            color: Color(0xBB0A1428),
                                            blurRadius: 3,
                                            offset: Offset(0, 1),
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

                      // --- CENTER FRAME: Zero-collision dark-navy contrast data well
                      //     below baked MAX COMBO / SCORE headers, above Clear Gauge! ---
                      Expanded(
                        flex: 5,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Top spacer clears CHU_UI_Frame_00000004's baked
                            // "MAX COMBO :" & "SCORE" header strip cleanly!
                            SizedBox(
                              height: isCompact
                                  ? 6.0
                                  : (isDesktopHd ? 18.0 : 10.0),
                            ),
                            // High-contrast chamfered data well (zero white-on-white!)
                            Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: isCompact ? 8 : 14,
                                vertical: isCompact ? 2 : 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xEC0D1C38),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: const Color(0xCC00E5FF),
                                  width: 1.4,
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    // MAX COMBO value (aligned directly under "MAX COMBO :")
                                    Text(
                                      atlas?.decorativeFrame == null
                                          ? 'MAX ${snapshot.maxCombo}'
                                          : '${snapshot.maxCombo}',
                                      style: TextStyle(
                                        color: const Color(0xFFFFE885),
                                        fontSize: isCompact ? 13 : 21,
                                        height: 1.0,
                                        fontWeight: FontWeight.w900,
                                        fontFeatures: const <ui.FontFeature>[
                                          ui.FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    Container(
                                      width: 1.5,
                                      height: isCompact ? 16 : 24,
                                      margin: EdgeInsets.symmetric(
                                        horizontal: isCompact ? 7 : 12,
                                      ),
                                      color: const Color(0x5500E5FF),
                                    ),
                                    // Authentic 7-Digit Comma-Formatted Bitmap Score
                                    Semantics(
                                      container: true,
                                      label: formattedScore,
                                      child: SizedBox(
                                        height: scoreDigitH,
                                        width: scoreDigitH * 10.6,
                                        child: CustomPaint(
                                          painter: _HudBitmapScorePainter(
                                            formattedScore: formattedScore,
                                            digitsImage: atlas?.scoreDigits,
                                            commaImage: atlas?.scoreComma,
                                            digitHeight: scoreDigitH,
                                          ),
                                        ),
                                      ),
                                    ),
                                    SizedBox(width: isCompact ? 6 : 10),
                                    // Rank + AJ/FC lamps neatly separated from digits
                                    _SlantedArcadeTag(
                                      label: rank,
                                      background: const Color(0xFFFFE100),
                                      foreground: const Color(0xFF0F1B33),
                                      fontSize: isCompact ? 9.5 : 12.0,
                                    ),
                                    if (snapshot.isAllJustice ||
                                        snapshot.isFullCombo) ...[
                                      const SizedBox(width: 4),
                                      _SlantedArcadeTag(
                                        label:
                                            snapshot.isAllJustice ? 'AJ' : 'FC',
                                        background: snapshot.isAllJustice
                                            ? const Color(0xFFFFB800)
                                            : const Color(0xFF00C8FF),
                                        foreground: const Color(0xFF0F1B33),
                                        fontSize: isCompact ? 9.0 : 11.0,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            // Bottom clearance spacer for the Clear Gauge bar
                            SizedBox(
                              height: isCompact
                                  ? 10.0
                                  : (isDesktopHd ? 18.0 : 12.0),
                            ),
                          ],
                        ),
                      ),

                      // --- RIGHT WING: Aligned TRACK 1/3 + LEVEL well number + lower Fast/Late & SSS+ strip ---
                      Expanded(
                        flex: 4,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            // Upper row: TRACK number (beside baked TRACK) + bold LEVEL value
                            // seated cleanly inside the dark LEVEL well below baked "LEVEL"
                            Padding(
                              padding: EdgeInsets.only(
                                top: atlas?.playingHudSheet != null
                                    ? (isCompact ? 12 : (isDesktopHd ? 24 : 16))
                                    : (isCompact ? 2 : (isDesktopHd ? 10 : 4)),
                                right: isCompact ? 4 : (isDesktopHd ? 46 : 16),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    // Bold chart level seated squarely inside the dark LEVEL well
                                    Semantics(
                                      container: true,
                                      label: 'LV $levelBadge',
                                      child: Container(
                                        constraints: BoxConstraints(
                                          minWidth: isCompact ? 44 : (isDesktopHd ? 124 : 70),
                                        ),
                                        alignment: Alignment.center,
                                        padding: EdgeInsets.symmetric(
                                          horizontal: isCompact ? 7 : 12,
                                          vertical: isCompact ? 2 : (isDesktopHd ? 6 : 4),
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xF20D1B36),
                                          borderRadius: BorderRadius.circular(5),
                                          border: Border.all(
                                            color: const Color(0xCCFFE100),
                                            width: 1.4,
                                          ),
                                        ),
                                        child: Text(
                                          atlas?.playingHudSheet != null
                                              ? levelBadge
                                              : 'LV $levelBadge',
                                          style: TextStyle(
                                            color: const Color(0xFFFFFFFF),
                                            fontSize: isCompact ? 12 : (isDesktopHd ? 24 : 18),
                                            height: 1.0,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 0.6,
                                            fontFeatures: const <ui.FontFeature>[
                                              ui.FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (onPausePressed != null) ...[
                                      const SizedBox(width: 8),
                                      _ArcadePauseTrigger(
                                        onPressed: onPausePressed!,
                                        size: isCompact ? 28.0 : 34.0,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            // Lower row: Fast/Late + SSS+ Pace Delta cleanly below "TRACK MASTER"
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (settings.effectiveFastLateDisplayMode !=
                                      FastLateDisplayMode.off)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _SlantedArcadeTag(
                                            label: 'F:${snapshot.fastCount}',
                                            background: const Color(0xE80E3A66),
                                            foreground: const Color(0xFF56D4FF),
                                            fontSize: isCompact ? 9.0 : 11.0,
                                          ),
                                          const SizedBox(width: 4),
                                          _SlantedArcadeTag(
                                            label: 'L:${snapshot.lateCount}',
                                            background: const Color(0xE8591628),
                                            foreground: const Color(0xFFFF7A90),
                                            fontSize: isCompact ? 9.0 : 11.0,
                                          ),
                                        ],
                                      ),
                                    ),
                                  if (settings.showSssPlusPace)
                                    _SlantedArcadeTag(
                                      label:
                                          'SSS+ ${GameplayStageView.formatSssPlusDelta(sssDelta)}',
                                      background: sssDelta >= 0
                                          ? const Color(0xF0FFE100)
                                          : const Color(0xF0D93855),
                                      foreground: sssDelta >= 0
                                          ? const Color(0xFF0F1B33)
                                          : const Color(0xFFFFFFFF),
                                      fontSize: isCompact ? 9.0 : 11.0,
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
        );
      },
    );
  }
}

/// Paints the authentic CHUNITHM X-VERSE Top HUD wings (`CHU_UI_playing_00_v11.dds`),
/// decorative frame (`A000/frame`), live Clear Gauge bar, and timeline bar.
class _TopHudChromePainter extends CustomPainter {
  const _TopHudChromePainter({
    required this.difficulty,
    required this.diffColor,
    required this.gaugeRatio,
    required this.progress,
    required this.isAllJustice,
    required this.isFullCombo,
    required this.playingHudSheet,
    required this.decorativeFrame,
  });

  final Difficulty difficulty;
  final Color diffColor;
  final double gaugeRatio;
  final double progress;
  final bool isAllJustice;
  final bool isFullCombo;
  final ui.Image? playingHudSheet;
  final ui.Image? decorativeFrame;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final paint = Paint()
      ..isAntiAlias = true
      ..filterQuality = FilterQuality.medium;

    final sheet = playingHudSheet;
    final frame = decorativeFrame;

    if (sheet != null) {
      // Left Difficulty Mecha Wing (`598x182`)
      final leftWingSrc =
          AuthenticStageSpriteSpecs.playingHudLeftWing(difficulty);
      final leftWingW = size.width * 0.34;
      canvas.drawImageRect(
        sheet,
        leftWingSrc,
        Rect.fromLTWH(0, 0, leftWingW, size.height * 0.96),
        paint,
      );

      // Right Difficulty Mecha Wing — skip Sega's left 88px white connector
      // margin (`598..686`) and back seamlessly with a difficulty-colored
      // metallic mecha ribbon so there is ZERO jarring white box next to MASTER!
      final rawRightSrc =
          AuthenticStageSpriteSpecs.playingHudRightWing(difficulty);
      final rightWingSrc = Rect.fromLTWH(
        rawRightSrc.left + 88.0,
        rawRightSrc.top,
        rawRightSrc.width - 88.0,
        rawRightSrc.height,
      );
      final rightWingW = size.width * 0.305;
      final rightBackRect = Rect.fromLTWH(
        size.width * 0.66,
        0,
        size.width * 0.34,
        size.height * 0.96,
      );
      canvas.drawRect(
        rightBackRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              Color.lerp(diffColor, const Color(0xFF141E3A), 0.18)!,
              Color.lerp(diffColor, const Color(0xFF0E162B), 0.38)!,
            ],
          ).createShader(rightBackRect),
      );
      canvas.drawImageRect(
        sheet,
        rightWingSrc,
        Rect.fromLTWH(
          size.width - rightWingW,
          0,
          rightWingW,
          size.height * 0.96,
        ),
        paint,
      );

      // Center top header strip
      canvas.drawImageRect(
        sheet,
        AuthenticStageSpriteSpecs.playingHudCenterTopBar,
        Rect.fromLTWH(
          size.width * 0.30,
          0,
          size.width * 0.40,
          size.height * 0.22,
        ),
        paint,
      );
    } else {
      // Clean X-VERSE slanted mecha header fallback (bright metallic silver/cyan, ZERO #070A14!)
      final bgPath = Path()
        ..moveTo(0, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width, size.height * 0.78)
        ..lineTo(size.width * 0.72, size.height * 0.96)
        ..lineTo(size.width * 0.28, size.height * 0.96)
        ..lineTo(0, size.height * 0.78)
        ..close();
      final bgPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color.lerp(const Color(0xE81C335E), diffColor, 0.28)!,
            const Color(0xDC122548),
          ],
        ).createShader(Offset.zero & size);
      canvas.drawPath(bgPath, bgPaint);

      final trimPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = const Color(0xCCFFE100);
      canvas.drawPath(bgPath, trimPaint);
    }

    // Center Decorative Frame (`A000/frame/frame00000004/CHU_UI_Frame_00000004.dds`, `764x140`)
    final centerPlateW = size.width * 0.42;
    final centerPlateRect = Rect.fromLTWH(
      (size.width - centerPlateW) * 0.5,
      2.0,
      centerPlateW,
      size.height * 0.94,
    );
    if (frame != null) {
      canvas.drawImageRect(
        frame,
        Rect.fromLTWH(0, 0, frame.width.toDouble(), frame.height.toDouble()),
        centerPlateRect,
        paint,
      );
    }

    // Live Clear Gauge Bar inside bottom of center decorative frame
    final gaugeW = centerPlateW * 0.74;
    final gaugeH = math.max(11.0, size.height * 0.20);
    final gaugeRect = Rect.fromLTWH(
      (size.width - gaugeW) * 0.5,
      size.height - gaugeH - 6.0,
      gaugeW,
      gaugeH,
    );
    final clampedGauge = gaugeRatio.clamp(0.0, 1.0);

    if (sheet != null) {
      // Empty gauge track
      canvas.drawImageRect(
        sheet,
        AuthenticStageSpriteSpecs.playingHudGaugeEmpty,
        gaugeRect,
        paint,
      );
      // Filled gauge clipped to ratio
      if (clampedGauge > 0.005) {
        final fillSrc = AuthenticStageSpriteSpecs.playingHudGaugeFilled;
        final srcPart = Rect.fromLTWH(
          fillSrc.left,
          fillSrc.top,
          fillSrc.width * clampedGauge,
          fillSrc.height,
        );
        final dstPart = Rect.fromLTWH(
          gaugeRect.left,
          gaugeRect.top,
          gaugeRect.width * clampedGauge,
          gaugeRect.height,
        );
        canvas.drawImageRect(sheet, srcPart, dstPart, paint);
      }
    } else {
      final trackPaint = Paint()..color = const Color(0x660A152C);
      canvas.drawRRect(
        RRect.fromRectAndRadius(gaugeRect, const Radius.circular(4)),
        trackPaint,
      );
      if (clampedGauge > 0.005) {
        final fillRect = Rect.fromLTWH(
          gaugeRect.left,
          gaugeRect.top,
          gaugeRect.width * clampedGauge,
          gaugeRect.height,
        );
        final fillPaint = Paint()
          ..shader = LinearGradient(
            colors: clampedGauge >= 0.70
                ? const <Color>[Color(0xFF00E5FF), Color(0xFFFFE100)]
                : const <Color>[Color(0xFFA855F7), Color(0xFF00C8FF)],
          ).createShader(gaugeRect);
        canvas.drawRRect(
          RRect.fromRectAndRadius(fillRect, const Radius.circular(4)),
          fillPaint,
        );
      }
    }

    // 70% Clear threshold golden marker
    final threshX = gaugeRect.left + gaugeRect.width * 0.70;
    canvas.drawLine(
      Offset(threshX, gaugeRect.top - 1),
      Offset(threshX, gaugeRect.bottom + 1),
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..strokeWidth = 2.0,
    );

    // Subtle song timeline progress strip along bottom edge
    final progRect = Rect.fromLTWH(0, size.height - 2.5, size.width, 2.5);
    canvas.drawRect(progRect, Paint()..color = const Color(0x33FFFFFF));
    if (progress > 0.0) {
      canvas.drawRect(
        Rect.fromLTWH(0, size.height - 2.5, size.width * progress, 2.5),
        Paint()
          ..color = isAllJustice
              ? const Color(0xFFFFE100)
              : isFullCombo
                  ? const Color(0xFF00E5FF)
                  : const Color(0xFFFFFFFF),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TopHudChromePainter oldDelegate) {
    return oldDelegate.difficulty != difficulty ||
        oldDelegate.gaugeRatio != gaugeRatio ||
        oldDelegate.progress != progress ||
        oldDelegate.isAllJustice != isAllJustice ||
        oldDelegate.isFullCombo != isFullCombo ||
        oldDelegate.playingHudSheet != playingHudSheet ||
        oldDelegate.decorativeFrame != decorativeFrame;
  }
}

/// Renders the 7-digit comma-formatted Top HUD score directly from
/// `chu_count_score.afb` (`[1]` tabular digits `1024x64` + `[2]` comma `64x64`)
/// with leading-zero dimming (`alpha = 0.35`) per `specs/authentic_stage_fx.md` 3.2!
class _HudBitmapScorePainter extends CustomPainter {
  const _HudBitmapScorePainter({
    required this.formattedScore,
    required this.digitsImage,
    required this.commaImage,
    required this.digitHeight,
  });

  final String formattedScore;
  final ui.Image? digitsImage;
  final ui.Image? commaImage;
  final double digitHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final digits = digitsImage;
    if (digits == null) {
      // Headless unit-test fallback ONLY when `chu_count_score.afb` is unavailable
      final tp = TextPainter(
        text: TextSpan(
          text: formattedScore,
          style: TextStyle(
            color: const Color(0xFFFFFFFF),
            fontSize: digitHeight * 0.88,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.0,
            fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
            shadows: const <Shadow>[
              Shadow(color: Color(0xCC0A1428), blurRadius: 5, offset: Offset(0, 2)),
            ],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset((size.width - tp.width) * 0.5, (size.height - tp.height) * 0.5),
      );
      return;
    }

    // Tabular fixed advance matched to actual tight ink aspect (`72..76 x 59`,
    // ratio `1.22..1.29` -> `1.32x` digitHeight) so adjacent bitmap digits and
    // commas NEVER collide or double-layer!
    final digitAdv = digitHeight * 1.32;
    final commaAdv = digitHeight * 0.62;
    double totalW = 0.0;
    for (int i = 0; i < formattedScore.length; i++) {
      totalW += formattedScore[i] == ',' ? commaAdv : digitAdv;
    }

    double cursorX = (size.width - totalW) * 0.5;
    final topY = (size.height - digitHeight) * 0.5;
    bool seenNonZero = false;

    final paint = Paint()
      ..isAntiAlias = true
      ..filterQuality = FilterQuality.medium;

    for (int i = 0; i < formattedScore.length; i++) {
      final ch = formattedScore[i];
      if (ch == ',') {
        final alpha = seenNonZero ? 1.0 : 0.35;
        paint.color = Color.fromRGBO(255, 255, 255, alpha);
        if (commaImage != null) {
          const src = AuthenticStageSpriteSpecs.scoreCommaCrop;
          final commaH = digitHeight * 0.78;
          final w = commaH * (src.width / src.height);
          final dst = Rect.fromLTWH(
            cursorX + (commaAdv - w) * 0.5,
            topY + (digitHeight - commaH) + digitHeight * 0.06,
            w,
            commaH,
          );
          canvas.drawImageRect(commaImage!, src, dst, paint);
        }
        cursorX += commaAdv;
        continue;
      }

      final d = ch.codeUnitAt(0) - 48;
      if (d < 0 || d > 9) {
        cursorX += digitAdv;
        continue;
      }
      if (d != 0 || i == formattedScore.length - 1) {
        seenNonZero = true;
      }
      final alpha = seenNonZero ? 1.0 : 0.35;
      paint.color = Color.fromRGBO(255, 255, 255, alpha);

      final tight = AuthenticStageSpriteSpecs.scoreDigitTightRects[d];
      final w = math.min(digitAdv * 0.94, digitHeight * (tight.width / tight.height));
      final dst = Rect.fromLTWH(
        cursorX + (digitAdv - w) * 0.5,
        topY,
        w,
        digitHeight,
      );
      canvas.drawImageRect(digits, tight, dst, paint);
      cursorX += digitAdv;
    }
  }

  @override
  bool shouldRepaint(covariant _HudBitmapScorePainter oldDelegate) {
    return oldDelegate.formattedScore != formattedScore ||
        oldDelegate.digitsImage != digitsImage ||
        oldDelegate.commaImage != commaImage ||
        oldDelegate.digitHeight != digitHeight;
  }
}

class _ArcadeJacketFrame extends StatelessWidget {
  const _ArcadeJacketFrame({
    required this.size,
    required this.jacketImage,
    required this.borderColor,
  });

  final double size;
  final ui.Image? jacketImage;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _JacketFramePainter(
          image: jacketImage,
          borderColor: borderColor,
        ),
      ),
    );
  }
}

class _JacketFramePainter extends CustomPainter {
  const _JacketFramePainter({required this.image, required this.borderColor});
  final ui.Image? image;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(5));
    canvas.save();
    canvas.clipRRect(rrect);
    if (image != null) {
      final src = Rect.fromLTWH(
        0,
        0,
        image!.width.toDouble(),
        image!.height.toDouble(),
      );
      canvas.drawImageRect(
        image!,
        src,
        rect,
        Paint()
          ..isAntiAlias = true
          ..filterQuality = FilterQuality.medium,
      );
    } else {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              borderColor.withValues(alpha: 0.90),
              const Color(0xFF1A3A6E),
            ],
          ).createShader(rect),
      );
    }
    canvas.restore();
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = const Color(0xE6FFFFFF),
    );
  }

  @override
  bool shouldRepaint(covariant _JacketFramePainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.borderColor != borderColor;
}

class _SlantedArcadeTag extends StatelessWidget {
  const _SlantedArcadeTag({
    required this.label,
    required this.background,
    required this.foreground,
    this.fontSize = 11.0,
  });

  final String label;
  final Color background;
  final Color foreground;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SlantedTagBgPainter(color: background),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          label,
          style: TextStyle(
            color: foreground,
            fontSize: fontSize,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.5,
            fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _SlantedTagBgPainter extends CustomPainter {
  const _SlantedTagBgPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(6.0, size.width * 0.18);
    final path = Path()
      ..moveTo(s, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width - s, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = const Color(0x80FFFFFF),
    );
  }

  @override
  bool shouldRepaint(covariant _SlantedTagBgPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Custom-painted arcade pause button (ZERO Material `IconButton` / `Icons.*`).
class _ArcadePauseTrigger extends StatelessWidget {
  const _ArcadePauseTrigger({required this.onPressed, required this.size});

  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Pause',
      button: true,
      child: GestureDetector(
        key: const Key('stage_btn_pause'),
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: const _PauseGlyphPainter(),
          ),
        ),
      ),
    );
  }
}

class _PauseGlyphPainter extends CustomPainter {
  const _PauseGlyphPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = 5.0;
    final frame = Path()
      ..moveTo(s, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width - s, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(frame, Paint()..color = const Color(0xCC13264D));
    canvas.drawPath(
      frame,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = const Color(0xFFFFE100),
    );
    final barW = size.width * 0.13;
    final barH = size.height * 0.44;
    final top = (size.height - barH) * 0.5;
    final p = Paint()..color = const Color(0xFFFFFFFF);
    canvas.drawRect(
      Rect.fromLTWH(size.width * 0.34 - barW * 0.5, top, barW, barH),
      p,
    );
    canvas.drawRect(
      Rect.fromLTWH(size.width * 0.66 - barW * 0.5, top, barW, barH),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Headless-only combo display when `chu_count_combo.afb` is not mounted
/// (never rendered when authentic bitmap combo textures are loaded).
class _HeadlessComboFallback extends StatelessWidget {
  const _HeadlessComboFallback({required this.snapshot});

  final SessionSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final comboColor = snapshot.isAllJustice
        ? const Color(0xFFFFE885)
        : snapshot.isFullCombo
            ? const Color(0xFFE0F7FA)
            : const Color(0xFFFFFFFF);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${snapshot.combo}',
          style: TextStyle(
            color: comboColor.withValues(alpha: 0.72),
            fontSize: 44,
            height: 1.0,
            fontWeight: FontWeight.w900,
            fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
          ),
        ),
        Text(
          snapshot.isAllJustice
              ? 'ALL JUSTICE COMBO'
              : snapshot.isFullCombo
                  ? 'FULL COMBO'
                  : 'COMBO',
          style: TextStyle(
            color: comboColor.withValues(alpha: 0.68),
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 2.2,
          ),
        ),
      ],
    );
  }
}

/// Compact slanted arcade practice bar (zero Material widgets).
class _CompactArcadePracticeStrip extends StatelessWidget {
  const _CompactArcadePracticeStrip({
    required this.settings,
    this.onPlaybackRateChanged,
    this.onSetLoopA,
    this.onSetLoopB,
    this.onClearLoop,
    this.onJumpToLoopA,
    this.onToggleAutoPlay,
    this.onRestartPressed,
    this.onExitPressed,
  });

  final GameplaySettings settings;
  final ValueChanged<double>? onPlaybackRateChanged;
  final VoidCallback? onSetLoopA;
  final VoidCallback? onSetLoopB;
  final VoidCallback? onClearLoop;
  final VoidCallback? onJumpToLoopA;
  final VoidCallback? onToggleAutoPlay;
  final VoidCallback? onRestartPressed;
  final VoidCallback? onExitPressed;

  @override
  Widget build(BuildContext context) {
    return ArcadeSlantedPlate(
      backgroundColor: const Color(0xE8F4F8FF),
      borderColor: const Color(0xFF00C8FF),
      accentColor: const Color(0xFFFFE100),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PracticeArcadeBtn(
            label: '${settings.playbackRate.toStringAsFixed(2)}x',
            active: (settings.playbackRate - 1.0).abs() > 0.01,
            onTap: onPlaybackRateChanged == null
                ? null
                : () {
                    const rates = <double>[0.5, 0.75, 1.0, 1.25, 1.5];
                    final idx = rates.indexWhere(
                      (r) => (r - settings.playbackRate).abs() < 0.06,
                    );
                    final next = rates[(idx + 1) % rates.length];
                    onPlaybackRateChanged!(next);
                  },
          ),
          const SizedBox(width: 4),
          _PracticeArcadeBtn(
            label: 'SET A',
            active: settings.abLoopEnabled,
            onTap: onSetLoopA,
          ),
          const SizedBox(width: 4),
          _PracticeArcadeBtn(
            label: 'SET B',
            active: settings.abLoopEnabled,
            onTap: onSetLoopB,
          ),
          if (settings.abLoopEnabled) ...[
            const SizedBox(width: 4),
            _PracticeArcadeBtn(label: 'JUMP A', onTap: onJumpToLoopA),
            const SizedBox(width: 4),
            _PracticeArcadeBtn(label: 'CLR', onTap: onClearLoop),
          ],
          if (onToggleAutoPlay != null) ...[
            const SizedBox(width: 4),
            _PracticeArcadeBtn(
              label: 'AUTO',
              active: settings.autoPlay,
              onTap: onToggleAutoPlay,
            ),
          ],
          if (onRestartPressed != null) ...[
            const SizedBox(width: 4),
            _PracticeArcadeBtn(label: 'RETRY', onTap: onRestartPressed),
          ],
          if (onExitPressed != null) ...[
            const SizedBox(width: 4),
            _PracticeArcadeBtn(label: 'EXIT', onTap: onExitPressed),
          ],
        ],
      ),
    );
  }
}

class _PracticeArcadeBtn extends StatelessWidget {
  const _PracticeArcadeBtn({
    required this.label,
    this.active = false,
    this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: _SlantedArcadeTag(
        label: label,
        background: active ? const Color(0xFFFFE100) : const Color(0xFF13264D),
        foreground: active ? const Color(0xFF0F1B33) : const Color(0xFFFFFFFF),
        fontSize: 10.5,
      ),
    );
  }
}

/// Compact authentic CHUNITHM X-VERSE live judge status breakdown (`判定詳細`)
/// rendered on the upper-left stage margin so players can always monitor live
/// `JUSTICE CRITICAL / JUSTICE / ATTACK / MISS` & `FAST / LATE` counts.
class _LiveJudgeStatsHud extends StatelessWidget {
  const _LiveJudgeStatsHud({
    required this.snapshot,
    required this.showFastLate,
  });

  final SessionSnapshot snapshot;
  final bool showFastLate;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label:
          'JC ${snapshot.justiceCritical} J ${snapshot.justice} A ${snapshot.attack} M ${snapshot.miss}',
      child: Container(
        key: const Key('gameplay_judge_stats_hud'),
        width: 124,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xCC0D1C38),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: const Color(0xAA00E5FF),
            width: 1.2,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _JudgeStatRow(
              label: 'JC',
              count: snapshot.justiceCritical,
              color: const Color(0xFFFFE885),
            ),
            const SizedBox(height: 2),
            _JudgeStatRow(
              label: 'J',
              count: snapshot.justice,
              color: const Color(0xFFFFB347),
            ),
            const SizedBox(height: 2),
            _JudgeStatRow(
              label: 'A',
              count: snapshot.attack,
              color: const Color(0xFF4ADE80),
            ),
            const SizedBox(height: 2),
            _JudgeStatRow(
              label: 'M',
              count: snapshot.miss,
              color: const Color(0xFFF87171),
            ),
            if (showFastLate) ...[
              Container(
                height: 1,
                margin: const EdgeInsets.symmetric(vertical: 3),
                color: const Color(0x4400E5FF),
              ),
              _JudgeStatRow(
                label: 'FAST',
                count: snapshot.fastCount,
                color: const Color(0xFF56D4FF),
              ),
              const SizedBox(height: 2),
              _JudgeStatRow(
                label: 'LATE',
                count: snapshot.lateCount,
                color: const Color(0xFFFF7A90),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _JudgeStatRow extends StatelessWidget {
  const _JudgeStatRow({
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 10.0,
              height: 1.05,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.5,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          '$count',
          maxLines: 1,
          style: TextStyle(
            color: color,
            fontSize: 11.0,
            height: 1.05,
            fontWeight: FontWeight.w900,
            fontFeatures: const <ui.FontFeature>[
              ui.FontFeature.tabularFigures(),
            ],
          ),
        ),
      ],
    );
  }
}
