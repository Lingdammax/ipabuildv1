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
/// - Unified slim single-tier X-VERSE industrial Top Arcade HUD (`54–62px`, `top: 0`,
///   `chu_count_score.afb` bitmap score, zero bulky `A000/frame` header, zero right-wing white split)
/// - Zero Material widgets and zero `#070A14` SaaS dashboard panels.
class GameplayHudDifficultyTheme {
  const GameplayHudDifficultyTheme({
    required this.primary,
    required this.glow,
    required this.badgeBg,
    required this.badgeFg,
    required this.badgeBorder,
    required this.gradientColors,
    this.isRainbow = false,
  });

  final Color primary;
  final Color glow;
  final Color badgeBg;
  final Color badgeFg;
  final Color badgeBorder;
  final List<Color> gradientColors;
  final bool isRainbow;
}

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

  static String formatWithCommas(int value) {
    final sign = value < 0 ? '-' : '';
    final digits = value.abs().toString();
    final buf = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        buf.write(',');
      }
      buf.write(digits[i]);
    }
    return '$sign${buf.toString()}';
  }

  static String formatSssPlusDelta(int delta) {
    final formatted = formatWithCommas(delta.abs());
    return delta >= 0 ? '+$formatted' : '-$formatted';
  }

  /// Responsive compact single-tier top arcade HUD height (`54–62px`) shared by
  /// stage overlays & side docks, reclaiming vertical headroom for the 3D highway.
  static double topHudHeightForWidth(double width) =>
      ChuniLayoutMath.resolveTopHudHeight(width);

  /// Bottom Y offset of the compact top arcade HUD including any top safe-area inset.
  static double topHudBottomForWidth(double width, {double topInset = 0.0}) =>
      topHudHeightForWidth(width) + math.max(0.0, topInset);

  /// Difficulty-specific X-VERSE industrial HUD accent palette:
  /// BAS green / ADV orange / EXP red / MAS purple / ULT black+crimson / WE rainbow.
  static GameplayHudDifficultyTheme difficultyHudTheme(Difficulty difficulty) {
    switch (difficulty) {
      case Difficulty.basic:
        return const GameplayHudDifficultyTheme(
          primary: Color(0xFF2ECC71),
          glow: Color(0xFF6EE7B7),
          badgeBg: Color(0xFF1F9D55),
          badgeFg: Color(0xFFFFFFFF),
          badgeBorder: Color(0xFF86EFAC),
          gradientColors: <Color>[Color(0xFF22C55E), Color(0xFF4ADE80)],
        );
      case Difficulty.advanced:
        return const GameplayHudDifficultyTheme(
          primary: Color(0xFFF39C12),
          glow: Color(0xFFFCD34D),
          badgeBg: Color(0xFFD97706),
          badgeFg: Color(0xFFFFFFFF),
          badgeBorder: Color(0xFFFDE68A),
          gradientColors: <Color>[Color(0xFFF59E0B), Color(0xFFFBBF24)],
        );
      case Difficulty.expert:
        return const GameplayHudDifficultyTheme(
          primary: Color(0xFFE74C3C),
          glow: Color(0xFFFCA5A5),
          badgeBg: Color(0xFFDC2626),
          badgeFg: Color(0xFFFFFFFF),
          badgeBorder: Color(0xFFFECACA),
          gradientColors: <Color>[Color(0xFFEF4444), Color(0xFFF87171)],
        );
      case Difficulty.master:
        return const GameplayHudDifficultyTheme(
          primary: Color(0xFF9B59B6),
          glow: Color(0xFFD8B4FE),
          badgeBg: Color(0xFF7E22CE),
          badgeFg: Color(0xFFFFFFFF),
          badgeBorder: Color(0xFFE9D5FF),
          gradientColors: <Color>[Color(0xFF9333EA), Color(0xFFC084FC)],
        );
      case Difficulty.ultima:
        return const GameplayHudDifficultyTheme(
          primary: Color(0xFFE11D48),
          glow: Color(0xFFFF3355),
          badgeBg: Color(0xFF140D16),
          badgeFg: Color(0xFFFF4D6D),
          badgeBorder: Color(0xFFFF2A4B),
          gradientColors: <Color>[
            Color(0xFF140D16),
            Color(0xFFE11D48),
            Color(0xFF140D16),
          ],
        );
      case Difficulty.worldsEnd:
        return const GameplayHudDifficultyTheme(
          primary: Color(0xFF00D2FF),
          glow: Color(0xFFFFE100),
          badgeBg: Color(0xFF162442),
          badgeFg: Color(0xFFFFFFFF),
          badgeBorder: Color(0xFFFFFFFF),
          gradientColors: <Color>[
            Color(0xFFFF3B6B),
            Color(0xFFFFB800),
            Color(0xFF22E58B),
            Color(0xFF00D2FF),
            Color(0xFFB366FF),
          ],
          isRainbow: true,
        );
    }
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

          return LayoutBuilder(
            builder: (context, stageConstraints) {
              final topInset = MediaQuery.paddingOf(context).top;
              final hudH = GameplayStageView.topHudHeightForWidth(
                stageConstraints.maxWidth,
              );
              final topHudBottom = hudH + topInset;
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
                      top: topHudBottom + 16,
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
                      top: hudH + 12,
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

                  // 4. Unified Slim Single-Tier CHUNITHM X-VERSE Top Gameplay HUD
                  //    (`54–62px`, flush `top: 0`, zero bulky `A000/frame`,
                  //     zero right-wing white split, zero duplicate telemetry)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      bottom: false,
                      child: _SlimTopArcadeHud(
                        title: displayTitle,
                        artist: displayArtist,
                        difficulty: diff,
                        constant: constantValue,
                        levelBadge: levelBadge,
                        totalNotes: widget.chart.totalComboWeight,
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
                      top: topHudBottom + 10,
                      right: 12,
                      child: widget.practiceOverlay!,
                    )
                  else if (showPracticeStrip)
                    Positioned(
                      top: topHudBottom + 10,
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

                  // 6. Optional Bottom Ground Slider Slot (hidden in hidden touchpad mode)
                  if (widget.sliderOverlay != null &&
                      !widget.settings.hiddenTouchpadMode)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: widget.sliderOverlay!,
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// Unified slim single-tier CHUNITHM X-VERSE industrial Top Gameplay HUD
/// (`54–62px`, flush `top: 0`, zero bulky `A000/frame`, zero right-wing white
/// crop split, zero duplicate difficulty/level/F-L telemetry).
/// ZERO Material widgets, ZERO `#070A14` dark dashboard cards!
class _SlimTopArcadeHud extends StatelessWidget {
  const _SlimTopArcadeHud({
    required this.title,
    required this.artist,
    required this.difficulty,
    required this.constant,
    required this.levelBadge,
    required this.totalNotes,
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
  final int totalNotes;
  final SessionSnapshot snapshot;
  final GameplaySettings settings;
  final double durationMs;
  final double currentTimeMs;
  final NoteTextureAtlas? atlas;
  final ui.Image? jacketImage;
  final VoidCallback? onPausePressed;

  ({String label, Color bg, Color fg}) _resolveStatusLamp() {
    if (snapshot.isAllJustice) {
      return (
        label: 'AJ',
        bg: const Color(0xFFFFB800),
        fg: const Color(0xFF0E1A33),
      );
    }
    if (snapshot.isFullCombo) {
      return (
        label: 'FC',
        bg: const Color(0xFF00C8FF),
        fg: const Color(0xFF0E1A33),
      );
    }
    if (snapshot.gaugeRatio >= 0.70) {
      return (
        label: 'CLR',
        bg: const Color(0xFF22C55E),
        fg: const Color(0xFF052E16),
      );
    }
    return (
      label: 'PLAY',
      bg: const Color(0xFF1D4ED8),
      fg: const Color(0xFFE0F2FE),
    );
  }

  String _resolveDifficultyBadgeLabel() {
    if (difficulty == Difficulty.worldsEnd) {
      return 'WE';
    }
    if (settings.showDecimalConstant && constant > 0) {
      return '${difficulty.shortLabel} ${constant.toStringAsFixed(1)}';
    }
    if (levelBadge.isNotEmpty && levelBadge != '--') {
      return '${difficulty.shortLabel} $levelBadge';
    }
    return difficulty.shortLabel;
  }

  @override
  Widget build(BuildContext context) {
    final formattedScore = GameplayStageView.formatScore7(snapshot.score);
    final rank = ChuniRatingMath.rankForScore(snapshot.score);
    final statusLamp = _resolveStatusLamp();
    final sssDelta = snapshot.sssPlusPaceDelta;
    final achievedSssPlus = snapshot.score >= 1009000;
    final progress =
        durationMs > 0 ? (currentTimeMs / durationMs).clamp(0.0, 1.0) : 0.0;
    final theme = GameplayStageView.difficultyHudTheme(difficulty);
    final diffLabel = _resolveDifficultyBadgeLabel();
    final maxComboText = (totalNotes > 0 && totalNotes >= snapshot.maxCombo)
        ? 'MAX ${snapshot.maxCombo} / $totalNotes'
        : 'MAX ${snapshot.maxCombo}';
    final sssChipText = achievedSssPlus
        ? (snapshot.score >= 1010000 ? 'SSS+ MAX' : 'SSS+ CLEAR')
        : 'SSS+ ${GameplayStageView.formatSssPlusDelta(sssDelta)}';

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final isCompact = w < 780;
        final isDesktopHd = w >= 1600;
        final hudHeight = GameplayStageView.topHudHeightForWidth(w);
        final jacketSize = isCompact ? 38.0 : (isDesktopHd ? 48.0 : 44.0);
        final scoreDigitH = isCompact ? 17.5 : (isDesktopHd ? 23.0 : 20.5);
        final gaugeHeight = isCompact ? 6.5 : (isDesktopHd ? 8.5 : 7.5);
        final pauseSize = isCompact ? 30.0 : (isDesktopHd ? 36.0 : 33.0);

        return SizedBox(
          key: const Key('gameplay_top_hud'),
          width: w,
          height: hudHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // 1. Unified continuous dark industrial chamfered HUD bar with
              //    difficulty-colored (or WE rainbow) accent trim & song timeline.
              Positioned.fill(
                child: CustomPaint(
                  painter: _TopHudChromePainter(
                    theme: theme,
                    progress: progress,
                    isAllJustice: snapshot.isAllJustice,
                    isFullCombo: snapshot.isFullCombo,
                  ),
                ),
              ),

              // 2. Three-zone unified content row (30% Left / 40% Center / 30% Right)
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.only(
                    left: isCompact ? 8.0 : 14.0,
                    right: isCompact ? 8.0 : 14.0,
                    top: 2.0,
                    bottom: 2.5,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // --- LEFT ZONE: Song Identity (Jacket + Title + Unique Diff Badge + Artist) ---
                      Expanded(
                        key: const Key('hud_left_zone'),
                        flex: 30,
                        child: Padding(
                          padding: EdgeInsets.only(right: isCompact ? 6.0 : 10.0),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              _ArcadeJacketFrame(
                                size: jacketSize,
                                jacketImage: jacketImage,
                                theme: theme,
                              ),
                              SizedBox(width: isCompact ? 6.0 : 9.0),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: const Color(0xFFFFFFFF),
                                        fontSize: isCompact
                                            ? 12.0
                                            : (isDesktopHd ? 15.0 : 13.5),
                                        height: 1.1,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.25,
                                        shadows: const <Shadow>[
                                          Shadow(
                                            color: Color(0xCC091326),
                                            blurRadius: 3,
                                            offset: Offset(0, 1),
                                          ),
                                        ],
                                      ),
                                    ),
                                    SizedBox(height: isCompact ? 2.5 : 3.5),
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        Flexible(
                                          flex: (artist.isNotEmpty &&
                                                  (!isCompact ||
                                                      !settings.autoPlay))
                                              ? 0
                                              : 1,
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.center,
                                              children: [
                                                _SlantedArcadeTag(
                                                  key: const Key(
                                                    'hud_difficulty_badge',
                                                  ),
                                                  label: diffLabel,
                                                  background: theme.badgeBg,
                                                  foreground: theme.badgeFg,
                                                  borderColor:
                                                      theme.badgeBorder,
                                                  gradientColors:
                                                      theme.isRainbow
                                                          ? theme.gradientColors
                                                          : null,
                                                  fontSize: isCompact
                                                      ? 9.0
                                                      : (isDesktopHd
                                                          ? 11.0
                                                          : 10.0),
                                                  horizontalPadding:
                                                      isCompact ? 5.5 : 7.5,
                                                  verticalPadding: 1.5,
                                                ),
                                                if (settings.autoPlay) ...[
                                                  const SizedBox(width: 4),
                                                  _SlantedArcadeTag(
                                                    label: 'AUTO',
                                                    background: const Color(
                                                      0xFFFFE100,
                                                    ),
                                                    foreground: const Color(
                                                      0xFF0E1A33,
                                                    ),
                                                    fontSize:
                                                        isCompact ? 8.5 : 9.5,
                                                    horizontalPadding: 5.0,
                                                    verticalPadding: 1.5,
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ),
                                        if (artist.isNotEmpty &&
                                            (!isCompact ||
                                                !settings.autoPlay)) ...[
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              artist,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: const Color(0xC8D8E6FF),
                                                fontSize: isCompact
                                                    ? 9.5
                                                    : (isDesktopHd
                                                        ? 11.5
                                                        : 10.5),
                                                height: 1.05,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // --- CENTER ZONE: Top-Docked Compact Black Score Core + Flush Clear Gauge ---
                      Expanded(
                        key: const Key('hud_center_zone'),
                        flex: 40,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 3.0 : 7.0,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: CustomPaint(
                                  painter: _ScoreCoreFramePainter(theme: theme),
                                  child: Container(
                                    key: const Key('hud_score_core'),
                                    padding: EdgeInsets.symmetric(
                                      horizontal: isCompact ? 7.0 : 12.0,
                                      vertical: 1.5,
                                    ),
                                    alignment: Alignment.center,
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.center,
                                        children: [
                                          // Live current COMBO
                                          Text.rich(
                                            TextSpan(
                                              children: <InlineSpan>[
                                                TextSpan(
                                                  text: 'COMBO\n',
                                                  style: TextStyle(
                                                    color: const Color(
                                                      0xCC7CE8FF,
                                                    ),
                                                    fontSize: isCompact
                                                        ? 6.0
                                                        : (isDesktopHd
                                                            ? 8.0
                                                            : 7.0),
                                                    height: 1.0,
                                                    fontWeight: FontWeight.w900,
                                                    letterSpacing: 0.7,
                                                  ),
                                                ),
                                                TextSpan(
                                                  text: '${snapshot.combo}',
                                                  style: TextStyle(
                                                    color: const Color(
                                                      0xFFFFE885,
                                                    ),
                                                    fontSize: isCompact
                                                        ? 12.0
                                                        : (isDesktopHd
                                                            ? 16.5
                                                            : 14.5),
                                                    height: 1.02,
                                                    fontWeight: FontWeight.w900,
                                                    fontFeatures: const <ui
                                                        .FontFeature>[
                                                      ui.FontFeature
                                                          .tabularFigures(),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                            key: const Key('hud_pill_combo'),
                                            textAlign: TextAlign.center,
                                          ),
                                          Container(
                                            width: 1.2,
                                            height: isCompact ? 16 : 21,
                                            margin: EdgeInsets.symmetric(
                                              horizontal: isCompact ? 6 : 10,
                                            ),
                                            color: theme.primary.withValues(
                                              alpha: 0.55,
                                            ),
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
                                                  formattedScore:
                                                      formattedScore,
                                                  digitsImage:
                                                      atlas?.scoreDigits,
                                                  commaImage: atlas?.scoreComma,
                                                  digitHeight: scoreDigitH,
                                                ),
                                              ),
                                            ),
                                          ),
                                          SizedBox(width: isCompact ? 5 : 8),
                                          // Rank badge (D..SSS+)
                                          _SlantedArcadeTag(
                                            key: const Key('hud_rank_badge'),
                                            label: rank,
                                            background: const Color(0xFFFFE100),
                                            foreground: const Color(0xFF0E1A33),
                                            fontSize: isCompact
                                                ? 9.0
                                                : (isDesktopHd ? 11.5 : 10.5),
                                            horizontalPadding:
                                                isCompact ? 5.5 : 7.0,
                                            verticalPadding: 1.5,
                                          ),
                                          const SizedBox(width: 3.5),
                                          // Status lamp (AJ / FC / CLR / PLAY)
                                          _SlantedArcadeTag(
                                            key: const Key('hud_status_lamp'),
                                            label: statusLamp.label,
                                            background: statusLamp.bg,
                                            foreground: statusLamp.fg,
                                            fontSize: isCompact
                                                ? 8.5
                                                : (isDesktopHd ? 10.5 : 9.5),
                                            horizontalPadding:
                                                isCompact ? 5.5 : 6.5,
                                            verticalPadding: 1.5,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 2.0),
                              // Flush Clear Gauge bar hugging the bottom of the score core
                              _CompactClearGauge(
                                key: const Key('hud_clear_gauge'),
                                gaugeRatio: snapshot.gaugeRatio,
                                height: gaugeHeight,
                                accentColor: theme.primary,
                              ),
                            ],
                          ),
                        ),
                      ),

                      // --- RIGHT ZONE: Non-Duplicate Telemetry (MAX COMBO + SSS+ Delta) + Pause ---
                      Expanded(
                        key: const Key('hud_right_zone'),
                        flex: 30,
                        child: Padding(
                          padding: EdgeInsets.only(left: isCompact ? 6.0 : 10.0),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _HudTelemetryChip(
                                          key: const Key('hud_max_combo'),
                                          text: maxComboText,
                                          background: const Color(0xDC0C1830),
                                          borderColor: theme.primary.withValues(
                                            alpha: 0.72,
                                          ),
                                          textColor: const Color(0xFFFFEE99),
                                          fontSize: isCompact
                                              ? 9.5
                                              : (isDesktopHd ? 12.0 : 10.5),
                                        ),
                                        if (settings.showSssPlusPace ||
                                            achievedSssPlus) ...[
                                          SizedBox(
                                            height: isCompact ? 2.5 : 3.5,
                                          ),
                                          _HudTelemetryChip(
                                            key: const Key(
                                              'hud_sss_plus_delta',
                                            ),
                                            text: sssChipText,
                                            background: achievedSssPlus
                                                ? const Color(0xFFFFE100)
                                                : const Color(0xDC0C1830),
                                            borderColor: achievedSssPlus
                                                ? const Color(0xFFFFF59D)
                                                : (sssDelta >= 0
                                                    ? const Color(0xCCFFE100)
                                                    : const Color(0xCCFF5C7A)),
                                            textColor: achievedSssPlus
                                                ? const Color(0xFF0E1A33)
                                                : (sssDelta >= 0
                                                    ? const Color(0xFFFFE885)
                                                    : const Color(0xFFFFDCE3)),
                                            fontSize: isCompact
                                                ? 9.5
                                                : (isDesktopHd ? 12.0 : 10.5),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              if (onPausePressed != null) ...[
                                SizedBox(width: isCompact ? 6.0 : 10.0),
                                _ArcadePauseTrigger(
                                  onPressed: onPausePressed!,
                                  size: pauseSize,
                                  accentColor: theme.primary,
                                  gradientColors: theme.isRainbow
                                      ? theme.gradientColors
                                      : null,
                                ),
                              ],
                            ],
                          ),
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

/// Paints the unified continuous dark industrial geometric chamfered Top HUD bar
/// with difficulty-themed bright edge trim, slanted section dividers, and bottom
/// song timeline bar (zero `A000/frame`, zero `CHU_UI_playing_00_v11.dds` white block!).
class _TopHudChromePainter extends CustomPainter {
  const _TopHudChromePainter({
    required this.theme,
    required this.progress,
    required this.isAllJustice,
    required this.isFullCombo,
  });

  final GameplayHudDifficultyTheme theme;
  final double progress;
  final bool isAllJustice;
  final bool isFullCombo;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final w = size.width;
    final h = size.height;
    const progH = 2.0;
    final chassisBottomY = h - progH;
    final wingBevelY = chassisBottomY - 3.5;
    final leftChamferX = w * 0.295;
    final leftCoreX = w * 0.308;
    final rightCoreX = w * 0.692;
    final rightChamferX = w * 0.705;

    // 1. Unified continuous dark industrial chassis (flush top: 0, bottom flush above progress line)
    final chassisRect = Rect.fromLTWH(0, 0, w, chassisBottomY);

    final topTint = theme.isRainbow
        ? const Color(0xF2172848)
        : Color.lerp(const Color(0xF214233F), theme.primary, 0.14)!;
    final chassisPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          topTint,
          const Color(0xF5101D36),
          const Color(0xFA0C172D),
        ],
        stops: const <double>[0.0, 0.55, 1.0],
      ).createShader(chassisRect);
    canvas.drawRect(chassisRect, chassisPaint);

    // 2. Subtle slanted outer shoulder accent bands (left & right mecha chevrons)
    final accentShader = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: theme.gradientColors,
    ).createShader(Offset.zero & size);

    final leftSlash = Path()
      ..moveTo(0, 0)
      ..lineTo(9.0, 0)
      ..lineTo(3.5, chassisBottomY)
      ..lineTo(0, chassisBottomY)
      ..close();
    canvas.drawPath(leftSlash, Paint()..shader = accentShader);

    final rightSlash = Path()
      ..moveTo(w - 9.0, 0)
      ..lineTo(w, 0)
      ..lineTo(w, chassisBottomY)
      ..lineTo(w - 3.5, chassisBottomY)
      ..close();
    canvas.drawPath(rightSlash, Paint()..shader = accentShader);

    // 3. Symmetric diagonal industrial seam dividers framing the center score zone
    final seamGlow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..shader = accentShader;
    final seamInner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = const Color(0x38FFFFFF);

    // Left divider (slants inward toward center bottom)
    canvas.drawLine(
      Offset(leftChamferX - 4.0, 2.5),
      Offset(leftCoreX - 2.0, chassisBottomY - 1.5),
      seamGlow,
    );
    canvas.drawLine(
      Offset(leftChamferX - 6.0, 2.5),
      Offset(leftCoreX - 4.0, chassisBottomY - 1.5),
      seamInner,
    );

    // Right divider (symmetric)
    canvas.drawLine(
      Offset(rightChamferX + 4.0, 2.5),
      Offset(rightCoreX + 2.0, chassisBottomY - 1.5),
      seamGlow,
    );
    canvas.drawLine(
      Offset(rightChamferX + 6.0, 2.5),
      Offset(rightCoreX + 4.0, chassisBottomY - 1.5),
      seamInner,
    );

    // 4. Crisp 2px top edge difficulty pinstripe (flush y = 0)
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, 2.0),
      Paint()..shader = accentShader,
    );

    // 5. Continuous chamfered bright accent trim hugging the lower edge
    final bottomBorderPath = Path()
      ..moveTo(0, wingBevelY)
      ..lineTo(leftChamferX, wingBevelY)
      ..lineTo(leftCoreX, chassisBottomY - 0.6)
      ..lineTo(rightCoreX, chassisBottomY - 0.6)
      ..lineTo(rightChamferX, wingBevelY)
      ..lineTo(w, wingBevelY);
    canvas.drawPath(
      bottomBorderPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..shader = accentShader,
    );

    // 6. Full-width song timeline progress bar flush against the very bottom edge
    //    of the compact top HUD (`y = h - 2.0 .. h`), strictly above judge stats HUD!
    final progY = h - progH;
    canvas.drawRect(
      Rect.fromLTWH(0, progY, w, progH),
      Paint()..color = const Color(0x2EFFFFFF),
    );
    if (progress > 0.0) {
      final fillColor = isAllJustice
          ? const Color(0xFFFFE100)
          : isFullCombo
              ? const Color(0xFF00E5FF)
              : theme.glow;
      canvas.drawRect(
        Rect.fromLTWH(0, progY, w * progress.clamp(0.0, 1.0), progH),
        Paint()..color = fillColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TopHudChromePainter oldDelegate) {
    return oldDelegate.theme.primary != theme.primary ||
        oldDelegate.theme.isRainbow != theme.isRainbow ||
        oldDelegate.progress != progress ||
        oldDelegate.isAllJustice != isAllJustice ||
        oldDelegate.isFullCombo != isFullCombo;
  }
}

/// Recessed jet-navy score core container border with optional rainbow gradient
/// trim for WORLD'S END and crisp difficulty glow for BAS/ADV/EXP/MAS/ULT.
class _ScoreCoreFramePainter extends CustomPainter {
  const _ScoreCoreFramePainter({required this.theme});

  final GameplayHudDifficultyTheme theme;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(5.0));

    canvas.drawRRect(
      rrect,
      Paint()..color = const Color(0xF5091224),
    );

    // Subtle top interior metallic sheen
    canvas.drawLine(
      Offset(6.0, 1.5),
      Offset(size.width - 6.0, 1.5),
      Paint()
        ..color = const Color(0x22FFFFFF)
        ..strokeWidth = 1.0,
    );

    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25;
    if (theme.isRainbow) {
      borderPaint.shader = LinearGradient(
        colors: theme.gradientColors,
      ).createShader(rect);
    } else {
      borderPaint.color = theme.glow.withValues(alpha: 0.78);
    }
    canvas.drawRRect(rrect, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _ScoreCoreFramePainter oldDelegate) =>
      oldDelegate.theme.primary != theme.primary ||
      oldDelegate.theme.isRainbow != theme.isRainbow;
}

/// Compact industrial Clear Gauge bar nestled directly beneath the score core,
/// showing live clear progress, subtle 10-step ticks, and the 70% CLEAR line.
class _CompactClearGauge extends StatelessWidget {
  const _CompactClearGauge({
    super.key,
    required this.gaugeRatio,
    required this.height,
    required this.accentColor,
  });

  final double gaugeRatio;
  final double height;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: CustomPaint(
        painter: _CompactClearGaugePainter(
          gaugeRatio: gaugeRatio,
          accentColor: accentColor,
        ),
      ),
    );
  }
}

class _CompactClearGaugePainter extends CustomPainter {
  const _CompactClearGaugePainter({
    required this.gaugeRatio,
    required this.accentColor,
  });

  final double gaugeRatio;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(3.0));
    final clamped = gaugeRatio.clamp(0.0, 1.0);

    // Dark recessed gauge trough
    canvas.drawRRect(rrect, Paint()..color = const Color(0xE6091224));

    // Active gauge fill
    if (clamped > 0.004) {
      final fillRect = Rect.fromLTWH(0, 0, size.width * clamped, size.height);
      final fillRRect = RRect.fromRectAndRadius(
        fillRect,
        const Radius.circular(3.0),
      );
      final fillPaint = Paint()
        ..shader = LinearGradient(
          colors: clamped >= 0.70
              ? const <Color>[Color(0xFF00E5FF), Color(0xFFFFE100)]
              : const <Color>[Color(0xFFA855F7), Color(0xFF00C8FF)],
        ).createShader(rect);
      canvas.drawRRect(fillRRect, fillPaint);

      // Crisp upper specular highlight along fill
      canvas.drawRect(
        Rect.fromLTWH(1.5, 1.0, math.max(0.0, fillRect.width - 3.0), 1.4),
        Paint()..color = const Color(0x55FFFFFF),
      );
    }

    // Subtle 10-segment arcade gauge tick marks
    final tickPaint = Paint()
      ..color = const Color(0x30091224)
      ..strokeWidth = 1.0;
    for (int i = 1; i < 10; i++) {
      final x = size.width * (i / 10.0);
      canvas.drawLine(Offset(x, 0.5), Offset(x, size.height - 0.5), tickPaint);
    }

    // Crisp rim
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = accentColor.withValues(alpha: 0.65),
    );

    // 70% CLEAR threshold marker
    final threshX = size.width * 0.70;
    canvas.drawLine(
      Offset(threshX, -0.5),
      Offset(threshX, size.height + 0.5),
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(covariant _CompactClearGaugePainter oldDelegate) =>
      oldDelegate.gaugeRatio != gaugeRatio ||
      oldDelegate.accentColor != accentColor;
}

/// Matching dark industrial right-wing telemetry micro-plate (MAX COMBO / SSS+).
class _HudTelemetryChip extends StatelessWidget {
  const _HudTelemetryChip({
    super.key,
    required this.text,
    required this.background,
    required this.borderColor,
    required this.textColor,
    required this.fontSize,
  });

  final String text;
  final Color background;
  final Color borderColor;
  final Color textColor;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7.0, vertical: 1.8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4.0),
        border: Border.all(color: borderColor, width: 1.1),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          color: textColor,
          fontSize: fontSize,
          height: 1.05,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.35,
          fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
        ),
      ),
    );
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
    required this.theme,
  });

  final double size;
  final ui.Image? jacketImage;
  final GameplayHudDifficultyTheme theme;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _JacketFramePainter(
          image: jacketImage,
          theme: theme,
        ),
      ),
    );
  }
}

class _JacketFramePainter extends CustomPainter {
  const _JacketFramePainter({required this.image, required this.theme});
  final ui.Image? image;
  final GameplayHudDifficultyTheme theme;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(4.5));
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
            colors: theme.isRainbow
                ? theme.gradientColors
                : <Color>[
                    theme.primary.withValues(alpha: 0.90),
                    const Color(0xFF1A3A6E),
                  ],
          ).createShader(rect),
      );
    }
    canvas.restore();
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    if (theme.isRainbow) {
      borderPaint.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: theme.gradientColors,
      ).createShader(rect);
    } else {
      borderPaint.color = theme.badgeBorder;
    }
    canvas.drawRRect(rrect, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _JacketFramePainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.theme.primary != theme.primary ||
      oldDelegate.theme.isRainbow != theme.isRainbow;
}

class _SlantedArcadeTag extends StatelessWidget {
  const _SlantedArcadeTag({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
    this.borderColor,
    this.gradientColors,
    this.fontSize = 11.0,
    this.horizontalPadding = 8.0,
    this.verticalPadding = 2.0,
  });

  final String label;
  final Color background;
  final Color foreground;
  final Color? borderColor;
  final List<Color>? gradientColors;
  final double fontSize;
  final double horizontalPadding;
  final double verticalPadding;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SlantedTagBgPainter(
        color: background,
        borderColor: borderColor ?? const Color(0x80FFFFFF),
        gradientColors: gradientColors,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: verticalPadding,
        ),
        child: Text(
          label,
          style: TextStyle(
            color: foreground,
            fontSize: fontSize,
            height: 1.05,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.45,
            fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
            shadows: gradientColors != null
                ? const <Shadow>[
                    Shadow(
                      color: Color(0xCC091326),
                      blurRadius: 2.5,
                      offset: Offset(0, 1),
                    ),
                  ]
                : null,
          ),
        ),
      ),
    );
  }
}

class _SlantedTagBgPainter extends CustomPainter {
  const _SlantedTagBgPainter({
    required this.color,
    required this.borderColor,
    this.gradientColors,
  });

  final Color color;
  final Color borderColor;
  final List<Color>? gradientColors;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(5.0, size.width * 0.16);
    final path = Path()
      ..moveTo(s, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width - s, size.height)
      ..lineTo(0, size.height)
      ..close();
    final fillPaint = Paint();
    if (gradientColors != null && gradientColors!.length >= 2) {
      fillPaint.shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: gradientColors!,
      ).createShader(Offset.zero & size);
    } else {
      fillPaint.color = color;
    }
    canvas.drawPath(path, fillPaint);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.05
        ..color = borderColor,
    );
  }

  @override
  bool shouldRepaint(covariant _SlantedTagBgPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.borderColor != borderColor ||
      !listEquals(oldDelegate.gradientColors, gradientColors);
}

/// Custom-painted arcade pause button (ZERO Material `IconButton` / `Icons.*`).
class _ArcadePauseTrigger extends StatelessWidget {
  const _ArcadePauseTrigger({
    required this.onPressed,
    required this.size,
    this.accentColor = const Color(0xFFFFE100),
    this.gradientColors,
  });

  final VoidCallback onPressed;
  final double size;
  final Color accentColor;
  final List<Color>? gradientColors;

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
            painter: _PauseGlyphPainter(
              accentColor: accentColor,
              gradientColors: gradientColors,
            ),
          ),
        ),
      ),
    );
  }
}

class _PauseGlyphPainter extends CustomPainter {
  const _PauseGlyphPainter({
    required this.accentColor,
    this.gradientColors,
  });

  final Color accentColor;
  final List<Color>? gradientColors;

  @override
  void paint(Canvas canvas, Size size) {
    final s = 4.5;
    final rect = Offset.zero & size;
    final frame = Path()
      ..moveTo(s, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width - s, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(frame, Paint()..color = const Color(0xE80E1C36));
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    if (gradientColors != null && gradientColors!.length >= 2) {
      borderPaint.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: gradientColors!,
      ).createShader(rect);
    } else {
      borderPaint.color = accentColor;
    }
    canvas.drawPath(frame, borderPaint);
    final barW = size.width * 0.13;
    final barH = size.height * 0.44;
    final top = (size.height - barH) * 0.5;
    final p = Paint()..color = const Color(0xFFFFFFFF);
    canvas.drawRect(
      Rect.fromLTWH(size.width * 0.36 - barW * 0.5, top, barW, barH),
      p,
    );
    canvas.drawRect(
      Rect.fromLTWH(size.width * 0.64 - barW * 0.5, top, barW, barH),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant _PauseGlyphPainter oldDelegate) =>
      oldDelegate.accentColor != accentColor ||
      !listEquals(oldDelegate.gradientColors, gradientColors);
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
