import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'flow_models.dart';

enum PracticeHudDock {
  top,
  side,
  left,
}

/// Collapsible floating CHUNITHM X-VERSE practice HUD overlay for gameplay.
///
/// Pure `package:flutter/widgets.dart` (zero Material chrome) with dark
/// translucent mecha-navy (`#E6101B30`) and `#00C8FF` / `#FFE100` arcade
/// accents. Supports side-docked vertical compact mode (`left` / `side`)
/// strictly outside the 3D highway as well as standalone `top` mode.
class PracticeHudOverlay extends StatefulWidget {
  const PracticeHudOverlay({
    super.key,
    required this.currentMs,
    required this.totalDurationMs,
    required this.playbackRate,
    required this.autoPlay,
    required this.isPaused,
    this.abLoopEnabled = false,
    this.abStartMs,
    this.abEndMs,
    this.dock = PracticeHudDock.top,
    this.initiallyExpanded = true,
    this.applySafeArea = true,
    this.onSeekMs,
    this.onSetPointA,
    this.onSetPointB,
    this.onClearAbLoop,
    this.onJumpToA,
    this.onPlaybackRateChanged,
    this.onToggleAutoPlay,
    this.onTogglePause,
    this.onRestart,
    this.onExit,
  });

  final double currentMs;
  final double totalDurationMs;
  final double playbackRate;
  final bool autoPlay;
  final bool isPaused;
  final bool abLoopEnabled;
  final double? abStartMs;
  final double? abEndMs;
  final PracticeHudDock dock;
  final bool initiallyExpanded;
  final bool applySafeArea;

  final ValueChanged<double>? onSeekMs;
  final VoidCallback? onSetPointA;
  final VoidCallback? onSetPointB;
  final VoidCallback? onClearAbLoop;
  final VoidCallback? onJumpToA;
  final ValueChanged<double>? onPlaybackRateChanged;
  final ValueChanged<bool>? onToggleAutoPlay;
  final VoidCallback? onTogglePause;
  final VoidCallback? onRestart;
  final VoidCallback? onExit;

  @override
  State<PracticeHudOverlay> createState() => _PracticeHudOverlayState();
}

class _PracticeHudOverlayState extends State<PracticeHudOverlay> {
  static const Color _panelBg = Color(0xE6101B30);
  static const Color _panelBgExpanded = Color(0xF2101B30);
  static const Color _cyanBorder = Color(0xFF00C8FF);
  static const Color _yellowAccent = Color(0xFFFFE100);
  static const Color _goldText = Color(0xFFFFE885);
  static const Color _cyanTime = Color(0xFF7DE8FF);
  static const Color _inkWhite = Color(0xFFFFFFFF);
  static const Color _inkDark = Color(0xFF0F1B33);
  static const Color _magentaAccent = Color(0xFFFF2E88);
  static const Color _dangerRed = Color(0xFFFF5277);

  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    final safeTotal = math.max(1.0, widget.totalDurationMs);
    final clampedNow = widget.currentMs.clamp(0.0, safeTotal);
    final isLeft = widget.dock == PracticeHudDock.left;
    final isRightSide = widget.dock == PracticeHudDock.side;
    final isSide = isLeft || isRightSide;

    final alignment = isLeft
        ? Alignment.topLeft
        : isRightSide
            ? Alignment.topRight
            : Alignment.topCenter;

    Widget content = AnimatedSize(
      alignment: alignment,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      child: _expanded
          ? _buildExpandedConsole(clampedNow, safeTotal, isSide)
          : _buildCollapsedDock(clampedNow, isSide),
    );

    if (widget.applySafeArea) {
      content = SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: content,
        ),
      );
    }

    if (isSide && !widget.applySafeArea) {
      return content;
    }

    return Align(
      alignment: alignment,
      child: content,
    );
  }

  Widget _buildCollapsedDock(double currentMs, bool isSide) {
    final hasLoop = widget.abLoopEnabled &&
        widget.abStartMs != null &&
        widget.abEndMs != null;

    if (isSide) {
      // Compact vertical CHUNITHM X-VERSE side-dock module (width: 124px,
      // flush-aligned with `_LiveJudgeStatsHud`, 100% outside the 3D highway!)
      return Semantics(
        button: true,
        label: '展开练习控制台',
        child: GestureDetector(
          key: const Key('practice_hud_toggle'),
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _expanded = true),
          child: Container(
            width: 124,
            decoration: BoxDecoration(
              color: _panelBg,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: _cyanBorder, width: 1.3),
              boxShadow: const <BoxShadow>[
                BoxShadow(
                  color: Color(0x88050A18),
                  blurRadius: 10,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3.8),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Signature X-VERSE yellow left accent rail
                    const ColoredBox(
                      color: _yellowAccent,
                      child: SizedBox(width: 3.5),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(7, 5, 6, 5),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Text(
                                  '练习',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    height: 1.05,
                                    fontWeight: FontWeight.w900,
                                    color: _inkWhite,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    '${widget.playbackRate.toStringAsFixed(2)}x',
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      height: 1.05,
                                      fontWeight: FontWeight.w900,
                                      color: _goldText,
                                      fontFeatures: <ui.FontFeature>[
                                        ui.FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const SizedBox(
                                  width: 10,
                                  height: 10,
                                  child: CustomPaint(
                                    painter: _PracticeGlyphPainter(
                                      glyph: _PracticeGlyph.chevronDown,
                                      color: _cyanBorder,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Text(
                                  ChuniFlowUtils.formatTimeMs(currentMs),
                                  style: const TextStyle(
                                    fontSize: 10.0,
                                    height: 1.05,
                                    fontWeight: FontWeight.w800,
                                    color: _cyanTime,
                                    fontFeatures: <ui.FontFeature>[
                                      ui.FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const Spacer(),
                                if (hasLoop)
                                  Container(
                                    margin: const EdgeInsets.only(left: 3),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 3.5,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _yellowAccent,
                                      borderRadius: BorderRadius.circular(2.5),
                                    ),
                                    child: const Text(
                                      'A-B',
                                      style: TextStyle(
                                        fontSize: 8.0,
                                        height: 1.0,
                                        fontWeight: FontWeight.w900,
                                        color: _inkDark,
                                      ),
                                    ),
                                  ),
                                if (widget.autoPlay)
                                  Container(
                                    margin: const EdgeInsets.only(left: 3),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 3.5,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _cyanBorder,
                                      borderRadius: BorderRadius.circular(2.5),
                                    ),
                                    child: const Text(
                                      'AUTO',
                                      style: TextStyle(
                                        fontSize: 8.0,
                                        height: 1.0,
                                        fontWeight: FontWeight.w900,
                                        color: _inkDark,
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
      );
    }

    // Standalone horizontal mecha-navy pill (for `dock == PracticeHudDock.top`)
    return Semantics(
      button: true,
      label: '展开练习控制台',
      child: GestureDetector(
        key: const Key('practice_hud_toggle'),
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _expanded = true),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: _panelBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: _cyanBorder, width: 1.4),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x88050A18),
                blurRadius: 12,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const DecoratedBox(
                decoration: BoxDecoration(color: _yellowAccent),
                child: SizedBox(width: 4, height: 14),
              ),
              const SizedBox(width: 7),
              Text(
                '练习 ${widget.playbackRate.toStringAsFixed(2)}x',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: _inkWhite,
                  fontFeatures: <ui.FontFeature>[
                    ui.FontFeature.tabularFigures(),
                  ],
                ),
              ),
              if (hasLoop) ...[
                const SizedBox(width: 7),
                const Text(
                  'A-B',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    color: _yellowAccent,
                  ),
                ),
              ],
              if (widget.autoPlay) ...[
                const SizedBox(width: 7),
                const Text(
                  'AUTO',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    color: _cyanBorder,
                  ),
                ),
              ],
              const SizedBox(width: 7),
              Text(
                ChuniFlowUtils.formatTimeMs(currentMs),
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: _cyanTime,
                  fontFeatures: <ui.FontFeature>[
                    ui.FontFeature.tabularFigures(),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              const SizedBox(
                width: 12,
                height: 12,
                child: CustomPaint(
                  painter: _PracticeGlyphPainter(
                    glyph: _PracticeGlyph.chevronDown,
                    color: _yellowAccent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedConsole(
    double currentMs,
    double totalMs,
    bool isSide,
  ) {
    final hasA = widget.abStartMs != null;
    final hasB = widget.abEndMs != null;
    final hasLoop = widget.abLoopEnabled && hasA && hasB;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: isSide ? 290 : 620,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: _panelBgExpanded,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _cyanBorder, width: 1.5),
          boxShadow: const <BoxShadow>[
            BoxShadow(
              color: Color(0x99040814),
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6.5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Signature X-VERSE gold top trim stripe
              const ColoredBox(
                color: _yellowAccent,
                child: SizedBox(height: 3),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header row: Title + Time + Pause/Restart/Exit/Collapse
                    Row(
                      children: [
                        const DecoratedBox(
                          decoration: BoxDecoration(color: _cyanBorder),
                          child: SizedBox(width: 4, height: 14),
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          '练习控制台',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w900,
                            color: _inkWhite,
                            letterSpacing: 0.4,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${ChuniFlowUtils.formatTimeMs(currentMs)} / ${ChuniFlowUtils.formatTimeMs(totalMs)}',
                            key: const Key('practice_time_display'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: _cyanTime,
                              fontFeatures: <ui.FontFeature>[
                                ui.FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        _ArcadeMiniGlyphButton(
                          buttonKey: const Key('practice_btn_pause'),
                          semanticLabel: widget.isPaused ? '继续' : '暂停',
                          glyph: widget.isPaused
                              ? _PracticeGlyph.play
                              : _PracticeGlyph.pause,
                          color: _cyanBorder,
                          onPressed: widget.onTogglePause,
                        ),
                        const SizedBox(width: 4),
                        _ArcadeMiniGlyphButton(
                          buttonKey: const Key('practice_btn_restart'),
                          semanticLabel: '重开',
                          glyph: _PracticeGlyph.replay,
                          color: _yellowAccent,
                          onPressed: widget.onRestart,
                        ),
                        const SizedBox(width: 4),
                        _ArcadeMiniGlyphButton(
                          buttonKey: const Key('practice_btn_exit'),
                          semanticLabel: '退出练习',
                          glyph: _PracticeGlyph.exit,
                          color: _dangerRed,
                          onPressed: widget.onExit,
                        ),
                        const SizedBox(width: 4),
                        _ArcadeMiniGlyphButton(
                          buttonKey: const Key('practice_hud_toggle'),
                          semanticLabel: '折叠浮条',
                          glyph: _PracticeGlyph.chevronUp,
                          color: _inkWhite,
                          onPressed: () => setState(() => _expanded = false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),

                    // Progress bar with A-B loop segment highlight
                    _AbProgressBar(
                      key: const Key('practice_progress_bar'),
                      currentMs: currentMs,
                      totalMs: totalMs,
                      abStartMs: widget.abStartMs,
                      abEndMs: widget.abEndMs,
                      abLoopEnabled: hasLoop,
                      onSeekMs: widget.onSeekMs,
                    ),
                    const SizedBox(height: 8),

                    // A-B loop buttons + Auto-Play switch
                    Wrap(
                      spacing: 5,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _ArcadeActionButton(
                          buttonKey: const Key('practice_btn_set_a'),
                          label: hasA
                              ? '设 A (${ChuniFlowUtils.formatTimeMs(widget.abStartMs!)})'
                              : '设 A 点',
                          accent: _yellowAccent,
                          active: hasA,
                          onPressed: widget.onSetPointA,
                        ),
                        _ArcadeActionButton(
                          buttonKey: const Key('practice_btn_set_b'),
                          label: hasB
                              ? '设 B (${ChuniFlowUtils.formatTimeMs(widget.abEndMs!)})'
                              : '设 B 点',
                          accent: _yellowAccent,
                          active: hasB,
                          onPressed: widget.onSetPointB,
                        ),
                        _ArcadeActionButton(
                          buttonKey: const Key('practice_btn_jump_a'),
                          label: '跳回 A 点',
                          accent: _cyanBorder,
                          onPressed: hasA ? widget.onJumpToA : null,
                        ),
                        _ArcadeActionButton(
                          buttonKey: const Key('practice_btn_clear_ab'),
                          label: '清除 A-B',
                          accent: _dangerRed,
                          onPressed:
                              (hasA || hasB) ? widget.onClearAbLoop : null,
                        ),
                        _ArcadeActionButton(
                          buttonKey: const Key('practice_autoplay_chip'),
                          label: 'Auto-Play',
                          accent: _magentaAccent,
                          active: widget.autoPlay,
                          filledWhenActive: true,
                          onPressed: () =>
                              widget.onToggleAutoPlay?.call(!widget.autoPlay),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),

                    // Real-time 0.5x ~ 1.5x Playback Rate control
                    Row(
                      children: [
                        const Text(
                          '变速',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                            color: _goldText,
                          ),
                        ),
                        const SizedBox(width: 6),
                        _ArcadeMiniGlyphButton(
                          buttonKey: const Key('practice_speed_dec'),
                          semanticLabel: '-0.1x',
                          glyph: _PracticeGlyph.minus,
                          color: _inkWhite,
                          onPressed: widget.onPlaybackRateChanged != null
                              ? () {
                                  final next =
                                      (((widget.playbackRate - 0.1) * 10)
                                                  .round() /
                                              10.0)
                                          .clamp(0.5, 1.5);
                                  widget.onPlaybackRateChanged!(next);
                                }
                              : null,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _ArcadeSpeedSlider(
                            key: const Key('practice_speed_slider'),
                            value: widget.playbackRate.clamp(0.5, 1.5),
                            onChanged: widget.onPlaybackRateChanged == null
                                ? null
                                : (v) {
                                    final snapped = (v * 20).round() / 20.0;
                                    widget.onPlaybackRateChanged!(snapped);
                                  },
                          ),
                        ),
                        const SizedBox(width: 6),
                        _ArcadeMiniGlyphButton(
                          buttonKey: const Key('practice_speed_inc'),
                          semanticLabel: '+0.1x',
                          glyph: _PracticeGlyph.plus,
                          color: _inkWhite,
                          onPressed: widget.onPlaybackRateChanged != null
                              ? () {
                                  final next =
                                      (((widget.playbackRate + 0.1) * 10)
                                                  .round() /
                                              10.0)
                                          .clamp(0.5, 1.5);
                                  widget.onPlaybackRateChanged!(next);
                                }
                              : null,
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 40,
                          child: Text(
                            '${widget.playbackRate.toStringAsFixed(2)}x',
                            key: const Key('practice_speed_label'),
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w900,
                              color: _goldText,
                              fontFeatures: <ui.FontFeature>[
                                ui.FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AbProgressBar extends StatelessWidget {
  const _AbProgressBar({
    super.key,
    required this.currentMs,
    required this.totalMs,
    required this.abStartMs,
    required this.abEndMs,
    required this.abLoopEnabled,
    this.onSeekMs,
  });

  final double currentMs;
  final double totalMs;
  final double? abStartMs;
  final double? abEndMs;
  final bool abLoopEnabled;
  final ValueChanged<double>? onSeekMs;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(1.0, constraints.maxWidth);
        void handleSeek(Offset localPosition) {
          if (onSeekMs == null) return;
          final ratio = (localPosition.dx / width).clamp(0.0, 1.0);
          onSeekMs!(ratio * totalMs);
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => handleSeek(d.localPosition),
          onHorizontalDragUpdate: (d) => handleSeek(d.localPosition),
          child: SizedBox(
            height: 20,
            child: CustomPaint(
              painter: _AbProgressPainter(
                progress: (currentMs / totalMs).clamp(0.0, 1.0),
                aRatio: abStartMs != null
                    ? (abStartMs! / totalMs).clamp(0.0, 1.0)
                    : null,
                bRatio: abEndMs != null
                    ? (abEndMs! / totalMs).clamp(0.0, 1.0)
                    : null,
                abLoopEnabled: abLoopEnabled,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        );
      },
    );
  }
}

class _AbProgressPainter extends CustomPainter {
  _AbProgressPainter({
    required this.progress,
    required this.aRatio,
    required this.bRatio,
    required this.abLoopEnabled,
  });

  final double progress;
  final double? aRatio;
  final double? bRatio;
  final bool abLoopEnabled;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.5;
    final trackRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, cy - 3.0, size.width, 6),
      const Radius.circular(3),
    );
    canvas.drawRRect(
      trackRect,
      Paint()..color = const Color(0x30FFFFFF),
    );

    // Played portion
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, cy - 3.0, size.width * progress, 6),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xCC00C8FF),
    );

    // Highlighted A-B segment
    if (aRatio != null && bRatio != null) {
      final startX = math.min(aRatio!, bRatio!) * size.width;
      final endX = math.max(aRatio!, bRatio!) * size.width;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(startX, cy - 4.5, math.max(2, endX - startX), 9),
          const Radius.circular(3),
        ),
        Paint()
          ..color = abLoopEnabled
              ? const Color(0xAAFFE100)
              : const Color(0x55FFE100),
      );
    }

    // A & B markers
    if (aRatio != null) {
      final ax = aRatio! * size.width;
      canvas.drawLine(
        Offset(ax, 2),
        Offset(ax, size.height - 2),
        Paint()
          ..color = const Color(0xFFFFE100)
          ..strokeWidth = 2.2,
      );
    }
    if (bRatio != null) {
      final bx = bRatio! * size.width;
      canvas.drawLine(
        Offset(bx, 2),
        Offset(bx, size.height - 2),
        Paint()
          ..color = const Color(0xFFFF2E88)
          ..strokeWidth = 2.2,
      );
    }

    // Playhead thumb
    final px = progress * size.width;
    canvas.drawCircle(
      Offset(px, cy),
      5.8,
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.drawCircle(
      Offset(px, cy),
      3.0,
      Paint()..color = const Color(0xFF00C8FF),
    );
  }

  @override
  bool shouldRepaint(covariant _AbProgressPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.aRatio != aRatio ||
        oldDelegate.bRatio != bRatio ||
        oldDelegate.abLoopEnabled != abLoopEnabled;
  }
}

class _ArcadeSpeedSlider extends StatelessWidget {
  const _ArcadeSpeedSlider({
    super.key,
    required this.value,
    this.onChanged,
  });

  final double value;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    final norm = ((value - 0.5) / 1.0).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = math.max(1.0, constraints.maxWidth);
        void updateFromLocal(Offset pos) {
          if (onChanged == null) return;
          final ratio = (pos.dx / w).clamp(0.0, 1.0);
          onChanged!((0.5 + ratio * 1.0).clamp(0.5, 1.5));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => updateFromLocal(d.localPosition),
          onHorizontalDragUpdate: (d) => updateFromLocal(d.localPosition),
          child: SizedBox(
            height: 22,
            child: CustomPaint(
              painter: _SpeedSliderPainter(norm: norm),
              child: const SizedBox.expand(),
            ),
          ),
        );
      },
    );
  }
}

class _SpeedSliderPainter extends CustomPainter {
  const _SpeedSliderPainter({required this.norm});
  final double norm;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.5;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, cy - 2.5, size.width, 5),
        const Radius.circular(2.5),
      ),
      Paint()..color = const Color(0x38FFFFFF),
    );
    // 1.00x center detent tick
    final midX = size.width * 0.5;
    canvas.drawLine(
      Offset(midX, cy - 5.5),
      Offset(midX, cy + 5.5),
      Paint()
        ..color = const Color(0x88FFE100)
        ..strokeWidth = 1.4,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, cy - 2.5, size.width * norm, 5),
        const Radius.circular(2.5),
      ),
      Paint()..color = const Color(0xFFFF2E88),
    );
    final tx = size.width * norm;
    canvas.drawCircle(
      Offset(tx, cy),
      6.0,
      Paint()..color = const Color(0xFFFFE100),
    );
    canvas.drawCircle(
      Offset(tx, cy),
      3.0,
      Paint()..color = const Color(0xFF0F1B33),
    );
  }

  @override
  bool shouldRepaint(covariant _SpeedSliderPainter oldDelegate) =>
      oldDelegate.norm != norm;
}

class _ArcadeActionButton extends StatelessWidget {
  const _ArcadeActionButton({
    required this.buttonKey,
    required this.label,
    required this.accent,
    required this.onPressed,
    this.active = false,
    this.filledWhenActive = false,
  });

  final Key buttonKey;
  final String label;
  final Color accent;
  final VoidCallback? onPressed;
  final bool active;
  final bool filledWhenActive;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final fillColor = active
        ? (filledWhenActive ? accent : accent.withValues(alpha: 0.24))
        : const Color(0xAA162848);
    final borderColor = enabled ? accent : const Color(0x40FFFFFF);
    final textColor = !enabled
        ? const Color(0x55FFFFFF)
        : (active && filledWhenActive ? const Color(0xFF0F1B33) : accent);

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: GestureDetector(
        key: buttonKey,
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: fillColor,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: borderColor, width: 1.2),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              height: 1.05,
              fontWeight: FontWeight.w900,
              color: textColor,
            ),
          ),
        ),
      ),
    );
  }
}

enum _PracticeGlyph {
  play,
  pause,
  replay,
  exit,
  chevronUp,
  chevronDown,
  minus,
  plus,
}

class _ArcadeMiniGlyphButton extends StatelessWidget {
  const _ArcadeMiniGlyphButton({
    required this.buttonKey,
    required this.semanticLabel,
    required this.glyph,
    required this.color,
    required this.onPressed,
  });

  final Key buttonKey;
  final String semanticLabel;
  final _PracticeGlyph glyph;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final effectiveColor = enabled ? color : const Color(0x44FFFFFF);
    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel,
      child: GestureDetector(
        key: buttonKey,
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xB8162848),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: effectiveColor.withValues(alpha: 0.72),
              width: 1.1,
            ),
          ),
          child: SizedBox(
            width: 12,
            height: 12,
            child: CustomPaint(
              painter: _PracticeGlyphPainter(
                glyph: glyph,
                color: effectiveColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PracticeGlyphPainter extends CustomPainter {
  const _PracticeGlyphPainter({
    required this.glyph,
    required this.color,
  });

  final _PracticeGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final fill = Paint()
      ..color = color
      ..isAntiAlias = true;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    switch (glyph) {
      case _PracticeGlyph.play:
        final p = Path()
          ..moveTo(w * 0.25, h * 0.15)
          ..lineTo(w * 0.85, h * 0.50)
          ..lineTo(w * 0.25, h * 0.85)
          ..close();
        canvas.drawPath(p, fill);
      case _PracticeGlyph.pause:
        canvas.drawRect(Rect.fromLTWH(w * 0.22, h * 0.18, w * 0.2, h * 0.64), fill);
        canvas.drawRect(Rect.fromLTWH(w * 0.58, h * 0.18, w * 0.2, h * 0.64), fill);
      case _PracticeGlyph.replay:
        canvas.drawArc(
          Rect.fromLTWH(w * 0.16, h * 0.16, w * 0.68, h * 0.68),
          -math.pi * 0.75,
          math.pi * 1.45,
          false,
          stroke,
        );
        final head = Path()
          ..moveTo(w * 0.16, h * 0.12)
          ..lineTo(w * 0.16, h * 0.42)
          ..lineTo(w * 0.46, h * 0.42);
        canvas.drawPath(head, stroke);
      case _PracticeGlyph.exit:
        canvas.drawLine(Offset(w * 0.2, h * 0.2), Offset(w * 0.8, h * 0.8), stroke);
        canvas.drawLine(Offset(w * 0.8, h * 0.2), Offset(w * 0.2, h * 0.8), stroke);
      case _PracticeGlyph.chevronUp:
        final p = Path()
          ..moveTo(w * 0.16, h * 0.68)
          ..lineTo(w * 0.50, h * 0.30)
          ..lineTo(w * 0.84, h * 0.68);
        canvas.drawPath(p, stroke);
      case _PracticeGlyph.chevronDown:
        final p = Path()
          ..moveTo(w * 0.16, h * 0.32)
          ..lineTo(w * 0.50, h * 0.70)
          ..lineTo(w * 0.84, h * 0.32);
        canvas.drawPath(p, stroke);
      case _PracticeGlyph.minus:
        canvas.drawLine(Offset(w * 0.18, h * 0.5), Offset(w * 0.82, h * 0.5), stroke);
      case _PracticeGlyph.plus:
        canvas.drawLine(Offset(w * 0.18, h * 0.5), Offset(w * 0.82, h * 0.5), stroke);
        canvas.drawLine(Offset(w * 0.5, h * 0.18), Offset(w * 0.5, h * 0.82), stroke);
    }
  }

  @override
  bool shouldRepaint(covariant _PracticeGlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph || oldDelegate.color != color;
}
