import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'flow_models.dart';

enum PracticeHudDock {
  top,
  side,
}

/// Collapsible floating practice HUD overlay for the gameplay screen.
///
/// Provides live timeline progress with A-B loop segment highlight, one-tap
/// Set A / Set B / Clear A-B / Jump to A controls, `0.5x ~ 1.5x` real-time
/// playback speed control, Auto-Play toggle, and Pause / Restart / Exit buttons.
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
    final isSide = widget.dock == PracticeHudDock.side;

    final alignment =
        isSide ? Alignment.centerRight : Alignment.topCenter;

    return Align(
      alignment: alignment,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: AnimatedSize(
            alignment: alignment,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: _expanded
                ? _buildExpandedConsole(clampedNow, safeTotal, isSide)
                : _buildCollapsedPill(clampedNow, safeTotal),
          ),
        ),
      ),
    );
  }

  Widget _buildCollapsedPill(double currentMs, double totalMs) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('practice_hud_toggle'),
        onTap: () => setState(() => _expanded = true),
        borderRadius: BorderRadius.circular(24),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: ChuniColors.bgPanel.withValues(alpha: 0.90),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: ChuniColors.magentaAccent.withValues(alpha: 0.75),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 12,
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.school_rounded,
                size: 16,
                color: ChuniColors.magentaAccent,
              ),
              const SizedBox(width: 6),
              Text(
                '练习 ${widget.playbackRate.toStringAsFixed(2)}x',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (widget.abLoopEnabled &&
                  widget.abStartMs != null &&
                  widget.abEndMs != null) ...[
                const SizedBox(width: 8),
                const Text(
                  'A-B',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: ChuniColors.goldAccent,
                  ),
                ),
              ],
              if (widget.autoPlay) ...[
                const SizedBox(width: 8),
                const Text(
                  'AUTO',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: ChuniColors.cyanAccent,
                  ),
                ),
              ],
              const SizedBox(width: 6),
              Text(
                ChuniFlowUtils.formatTimeMs(currentMs),
                style: const TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: Colors.white70,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.expand_more_rounded, size: 18),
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
        maxWidth: isSide ? 320 : 760,
      ),
      child: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          decoration: BoxDecoration(
            color: ChuniColors.bgPanel.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: ChuniColors.cyanAccent.withValues(alpha: 0.7),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.5),
                blurRadius: 18,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header row: Title + Pause/Restart/Exit + Collapse
              Row(
                children: [
                  const Icon(
                    Icons.school_rounded,
                    size: 16,
                    color: ChuniColors.magentaAccent,
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    '练习控制台',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${ChuniFlowUtils.formatTimeMs(currentMs)} / ${ChuniFlowUtils.formatTimeMs(totalMs)}',
                    key: const Key('practice_time_display'),
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: ChuniColors.cyanAccent,
                    ),
                  ),
                  const Spacer(),
                  _MiniIconButton(
                    buttonKey: const Key('practice_btn_pause'),
                    tooltip: widget.isPaused ? '继续' : '暂停',
                    icon: widget.isPaused
                        ? Icons.play_arrow_rounded
                        : Icons.pause_rounded,
                    color: ChuniColors.cyanAccent,
                    onPressed: widget.onTogglePause,
                  ),
                  _MiniIconButton(
                    buttonKey: const Key('practice_btn_restart'),
                    tooltip: '重开',
                    icon: Icons.replay_rounded,
                    color: ChuniColors.goldAccent,
                    onPressed: widget.onRestart,
                  ),
                  _MiniIconButton(
                    buttonKey: const Key('practice_btn_exit'),
                    tooltip: '退出练习',
                    icon: Icons.exit_to_app_rounded,
                    color: ChuniColors.lateColor,
                    onPressed: widget.onExit,
                  ),
                  _MiniIconButton(
                    buttonKey: const Key('practice_hud_toggle'),
                    tooltip: '折叠浮条',
                    icon: Icons.expand_less_rounded,
                    color: Colors.white70,
                    onPressed: () => setState(() => _expanded = false),
                  ),
                ],
              ),
              const SizedBox(height: 6),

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
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _ActionPillButton(
                    buttonKey: const Key('practice_btn_set_a'),
                    label: hasA
                        ? '设 A (${ChuniFlowUtils.formatTimeMs(widget.abStartMs!)})'
                        : '设 A 点',
                    accent: ChuniColors.goldAccent,
                    active: hasA,
                    onPressed: widget.onSetPointA,
                  ),
                  _ActionPillButton(
                    buttonKey: const Key('practice_btn_set_b'),
                    label: hasB
                        ? '设 B (${ChuniFlowUtils.formatTimeMs(widget.abEndMs!)})'
                        : '设 B 点',
                    accent: ChuniColors.goldAccent,
                    active: hasB,
                    onPressed: widget.onSetPointB,
                  ),
                  _ActionPillButton(
                    buttonKey: const Key('practice_btn_jump_a'),
                    icon: Icons.skip_previous_rounded,
                    label: '跳回 A 点',
                    accent: ChuniColors.cyanAccent,
                    onPressed: hasA ? widget.onJumpToA : null,
                  ),
                  _ActionPillButton(
                    buttonKey: const Key('practice_btn_clear_ab'),
                    icon: Icons.clear_rounded,
                    label: '清除 A-B',
                    accent: ChuniColors.lateColor,
                    onPressed: (hasA || hasB) ? widget.onClearAbLoop : null,
                  ),
                  FilterChip(
                    key: const Key('practice_autoplay_chip'),
                    selected: widget.autoPlay,
                    avatar: Icon(
                      Icons.smart_toy_rounded,
                      size: 16,
                      color: widget.autoPlay
                          ? ChuniColors.bgDeep
                          : ChuniColors.magentaAccent,
                    ),
                    label: const Text(
                      'Auto-Play',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    selectedColor: ChuniColors.magentaAccent,
                    checkmarkColor: ChuniColors.bgDeep,
                    labelStyle: TextStyle(
                      color: widget.autoPlay
                          ? ChuniColors.bgDeep
                          : Colors.white,
                    ),
                    onSelected: (v) => widget.onToggleAutoPlay?.call(v),
                  ),
                ],
              ),
              const SizedBox(height: 6),

              // Real-time 0.5x ~ 1.5x Playback Rate control
              Row(
                children: [
                  const Text(
                    '变速',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: ChuniColors.magentaAccent,
                    ),
                  ),
                  const SizedBox(width: 6),
                  _MiniIconButton(
                    buttonKey: const Key('practice_speed_dec'),
                    tooltip: '-0.1x',
                    icon: Icons.remove_circle_outline_rounded,
                    color: Colors.white70,
                    onPressed: widget.onPlaybackRateChanged != null
                        ? () {
                            final next = (((widget.playbackRate - 0.1) * 10)
                                        .round() /
                                    10.0)
                                .clamp(0.5, 1.5);
                            widget.onPlaybackRateChanged!(next);
                          }
                        : null,
                  ),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 7,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 14,
                        ),
                      ),
                      child: Slider(
                        key: const Key('practice_speed_slider'),
                        value: widget.playbackRate.clamp(0.5, 1.5),
                        min: 0.5,
                        max: 1.5,
                        divisions: 20,
                        activeColor: ChuniColors.magentaAccent,
                        onChanged: (v) {
                          final snapped = (v * 20).round() / 20.0;
                          widget.onPlaybackRateChanged?.call(snapped);
                        },
                      ),
                    ),
                  ),
                  _MiniIconButton(
                    buttonKey: const Key('practice_speed_inc'),
                    tooltip: '+0.1x',
                    icon: Icons.add_circle_outline_rounded,
                    color: Colors.white70,
                    onPressed: widget.onPlaybackRateChanged != null
                        ? () {
                            final next = (((widget.playbackRate + 0.1) * 10)
                                        .round() /
                                    10.0)
                                .clamp(0.5, 1.5);
                            widget.onPlaybackRateChanged!(next);
                          }
                        : null,
                  ),
                  SizedBox(
                    width: 44,
                    child: Text(
                      '${widget.playbackRate.toStringAsFixed(2)}x',
                      key: const Key('practice_speed_label'),
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        fontFamily: 'monospace',
                        color: ChuniColors.goldAccent,
                      ),
                    ),
                  ),
                ],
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
            height: 22,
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
      Rect.fromLTWH(0, cy - 3.5, size.width, 7),
      const Radius.circular(4),
    );
    canvas.drawRRect(
      trackRect,
      Paint()..color = Colors.white.withValues(alpha: 0.14),
    );

    // Played portion
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, cy - 3.5, size.width * progress, 7),
        const Radius.circular(4),
      ),
      Paint()..color = ChuniColors.cyanAccent.withValues(alpha: 0.75),
    );

    // Highlighted A-B segment
    if (aRatio != null && bRatio != null) {
      final startX = math.min(aRatio!, bRatio!) * size.width;
      final endX = math.max(aRatio!, bRatio!) * size.width;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(startX, cy - 5, math.max(2, endX - startX), 10),
          const Radius.circular(4),
        ),
        Paint()
          ..color = (abLoopEnabled
                  ? ChuniColors.goldAccent
                  : ChuniColors.goldAccent.withValues(alpha: 0.45))
              .withValues(alpha: 0.6),
      );
    }

    // A & B markers
    if (aRatio != null) {
      final ax = aRatio! * size.width;
      canvas.drawLine(
        Offset(ax, 2),
        Offset(ax, size.height - 2),
        Paint()
          ..color = ChuniColors.goldAccent
          ..strokeWidth = 2.4,
      );
    }
    if (bRatio != null) {
      final bx = bRatio! * size.width;
      canvas.drawLine(
        Offset(bx, 2),
        Offset(bx, size.height - 2),
        Paint()
          ..color = ChuniColors.magentaAccent
          ..strokeWidth = 2.4,
      );
    }

    // Playhead thumb
    final px = progress * size.width;
    canvas.drawCircle(
      Offset(px, cy),
      6.5,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      Offset(px, cy),
      3.5,
      Paint()..color = ChuniColors.cyanAccent,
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

class _ActionPillButton extends StatelessWidget {
  const _ActionPillButton({
    required this.buttonKey,
    required this.label,
    required this.accent,
    required this.onPressed,
    this.icon,
    this.active = false,
  });

  final Key buttonKey;
  final String label;
  final Color accent;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return OutlinedButton(
      key: buttonKey,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: active ? accent.withValues(alpha: 0.20) : null,
        side: BorderSide(
          color: enabled ? accent.withValues(alpha: 0.75) : Colors.white24,
        ),
        foregroundColor: enabled ? accent : Colors.white38,
      ),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 15),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class _MiniIconButton extends StatelessWidget {
  const _MiniIconButton({
    required this.buttonKey,
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  final Key buttonKey;
  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: buttonKey,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(4),
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      color: color,
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
    );
  }
}
