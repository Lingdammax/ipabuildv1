import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import '../../core_types/models.dart';
import 'result_atlas_specs.dart';

/// Panel 1 (Lower-Left Telemetry): Authentic Judge Breakdown Window
/// (`C_judge_window_v250` `(623,776,314,233)` + 4-color `20x26` bitmap digits
/// from `CHU_UI_Result_score_NUM_00.dds` rows `y=32,60,88,116` + Max Combo).
///
/// Pure `widgets.dart` — zero Material widgets.
class ArcadeJudgeBreakdownPanel extends StatelessWidget {
  const ArcadeJudgeBreakdownPanel({
    super.key,
    required this.result,
    this.result01Image,
    this.smallNumImage,
    this.width = 406,
    this.height = 398,
  });

  final PlayResult result;
  final ui.Image? result01Image;
  final ui.Image? smallNumImage;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final smallSpec = ResultAtlasSpecs.smallDeltaFontSpec();

    return ArcadeSlantedPlate(
      key: const Key('arcade_result_judge_panel'),
      width: width,
      height: height,
      skewOffset: 12,
      chamfer: 10,
      backgroundColor: const Color(0xF6FFFFFF),
      borderColor: ArcadeXversePalette.xverseCyan,
      accentColor: ArcadeXversePalette.xverseYellow,
      accentWidth: 7,
      borderWidth: 2.5,
      padding: const EdgeInsets.fromLTRB(20, 14, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Max Combo Header Bar (authentic combo_base_v250 backdrop)
          SizedBox(
            height: 58,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                if (result01Image != null)
                  ArcadeSprite(
                    image: result01Image,
                    crop: ResultAtlasSpecs.comboBaseCrop,
                    fit: BoxFit.fill,
                    opacity: 0.92,
                  )
                else
                  ArcadeParallelogramStrip(
                    color: const Color(0xFFFFF4B8),
                    borderColor: ArcadeXversePalette.xverseGold,
                    borderWidth: 2,
                    skewOffset: 10,
                    padding: EdgeInsets.zero,
                    child: const SizedBox.expand(),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'MAX COMBO',
                            style: TextStyle(
                              color: ArcadeXversePalette.xverseInk,
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.2,
                            ),
                          ),
                          Text(
                            'CHAIN PEAK',
                            style: TextStyle(
                              color: Color(0xFF475569),
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: <Widget>[
                          ArcadeBitmapNumberText(
                            key: const Key('arcade_result_max_combo_digits'),
                            value: result.maxCombo.toString(),
                            fontSpec: smallSpec,
                            image: smallNumImage,
                            digitHeight: 30,
                            alignment: TextAlign.right,
                            tintColor: ArcadeXversePalette.xverseInk,
                            fallbackColor: ArcadeXversePalette.xverseInk,
                            fallbackOutlineColor:
                                ArcadeXversePalette.xverseWhite,
                          ),
                          const SizedBox(width: 6),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              '/ ${result.totalNotes}',
                              style: const TextStyle(
                                color: Color(0xFF475569),
                                fontSize: 13,
                                fontWeight: FontWeight.w900,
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

          const SizedBox(height: 10),

          // Main 4-Row Judge Breakdown Window (clean high-contrast arcade bars,
          // zero ghosted watermark bleed, dark-navy digit wells so MISS/JC/J/A
          // metallic bitmap digits all pop crisply)
          Expanded(
            child: Column(
              key: const Key('arcade_result_judge_rows'),
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: <Widget>[
                _JudgeCountRow(
                  rowKey: const Key('arcade_judge_row_jc'),
                  label: 'JUSTICE CRITICAL',
                  count: result.justiceCritical,
                  kind: JudgeKind.justiceCritical,
                  accentColor: const Color(0xFFFFB300),
                  badgeBg: const Color(0xFFFFF8D6),
                  smallNumImage: smallNumImage,
                ),
                _JudgeCountRow(
                  rowKey: const Key('arcade_judge_row_j'),
                  label: 'JUSTICE',
                  count: result.justice,
                  kind: JudgeKind.justice,
                  accentColor: const Color(0xFFFF7A00),
                  badgeBg: const Color(0xFFFFEFE0),
                  smallNumImage: smallNumImage,
                ),
                _JudgeCountRow(
                  rowKey: const Key('arcade_judge_row_a'),
                  label: 'ATTACK',
                  count: result.attack,
                  kind: JudgeKind.attack,
                  accentColor: const Color(0xFF16A34A),
                  badgeBg: const Color(0xFFE6FAEC),
                  smallNumImage: smallNumImage,
                ),
                _JudgeCountRow(
                  rowKey: const Key('arcade_judge_row_m'),
                  label: 'MISS',
                  count: result.miss,
                  kind: JudgeKind.miss,
                  accentColor: const Color(0xFF475569),
                  badgeBg: const Color(0xFFE2E8F0),
                  smallNumImage: smallNumImage,
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Compact FAST / LATE bitmap counter strip
          Row(
            children: <Widget>[
              Expanded(
                child: _FastLateMiniChip(
                  label: 'FAST',
                  count: result.fastCount,
                  color: ArcadeXversePalette.xverseCyan,
                  bgColor: const Color(0xFFE6F8FF),
                  smallSpec: smallSpec,
                  smallNumImage: smallNumImage,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _FastLateMiniChip(
                  label: 'LATE',
                  count: result.lateCount,
                  color: const Color(0xFFFF4081),
                  bgColor: const Color(0xFFFFEBF2),
                  smallSpec: smallSpec,
                  smallNumImage: smallNumImage,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _JudgeCountRow extends StatelessWidget {
  const _JudgeCountRow({
    required this.rowKey,
    required this.label,
    required this.count,
    required this.kind,
    required this.accentColor,
    required this.badgeBg,
    required this.smallNumImage,
  });

  final Key rowKey;
  final String label;
  final int count;
  final JudgeKind kind;
  final Color accentColor;
  final Color badgeBg;
  final ui.Image? smallNumImage;

  @override
  Widget build(BuildContext context) {
    final spec = ResultAtlasSpecs.judgeCountFontSpec(kind);
    return Container(
      key: rowKey,
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: badgeBg,
        border: Border(
          left: BorderSide(color: accentColor, width: 6),
          bottom: BorderSide(color: accentColor.withValues(alpha: 0.35), width: 1.5),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                style: TextStyle(
                  color: kind == JudgeKind.justiceCritical
                      ? const Color(0xFF9A5400)
                      : (kind == JudgeKind.miss
                          ? const Color(0xFF334155)
                          : accentColor),
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.8,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          // High-contrast deep mecha-navy digit capsule (matches real arcade
          // C_judge_window dark count wells so gold/orange/green/silver-white
          // bitmap digits all pop crisply with zero washed-out white-on-grey).
          Container(
            constraints: const BoxConstraints(minWidth: 108),
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.centerRight,
            decoration: BoxDecoration(
              color: const Color(0xFF18223A),
              border: Border.all(
                color: accentColor.withValues(alpha: 0.85),
                width: 1.6,
              ),
            ),
            child: ArcadeBitmapNumberText(
              value: count.toString(),
              fontSpec: spec,
              image: smallNumImage,
              digitHeight: 26,
              alignment: TextAlign.right,
              fallbackColor: kind == JudgeKind.miss
                  ? const Color(0xFFE2E8F0)
                  : accentColor,
              fallbackOutlineColor: ArcadeXversePalette.xverseNavyOutline,
            ),
          ),
        ],
      ),
    );
  }
}

class _FastLateMiniChip extends StatelessWidget {
  const _FastLateMiniChip({
    required this.label,
    required this.count,
    required this.color,
    required this.bgColor,
    required this.smallSpec,
    required this.smallNumImage,
  });

  final String label;
  final int count;
  final Color color;
  final Color bgColor;
  final ArcadeBitmapFontSpec smallSpec;
  final ui.Image? smallNumImage;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: bgColor,
        border: Border.all(color: color, width: 1.8),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.0,
            ),
          ),
          ArcadeBitmapNumberText(
            value: count.toString(),
            fontSpec: smallSpec,
            image: smallNumImage,
            digitHeight: 22,
            tintColor: color,
            fallbackColor: color,
            fallbackOutlineColor: ArcadeXversePalette.xverseWhite,
          ),
        ],
      ),
    );
  }
}

/// Panel 2 (Lower-Center Telemetry): Embedded Fast/Late Timing Bias Graph
/// (`CHU_UI_Result_01_v16.dds` `graph_s` `(623,0,442,318)` + 7-column Fast cyan
/// `#00C8FF` / Center gold `#FFE100` / Late magenta `#FF4081` histogram +
/// horizontal Fast/Late skew bias gauge + mean offset readout + one-tap auto-apply).
class ArcadeFastLateBiasPanel extends StatelessWidget {
  const ArcadeFastLateBiasPanel({
    super.key,
    required this.analysis,
    required this.currentJudgeOffsetMs,
    this.offsetApplied = false,
    this.result01Image,
    this.onApplyJudgeOffset,
    this.width = 456,
    this.height = 398,
  });

  final ResultTimingAnalysis analysis;
  final double currentJudgeOffsetMs;
  final bool offsetApplied;
  final ui.Image? result01Image;
  final ValueChanged<double>? onApplyJudgeOffset;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final suggestedTotal =
        ((currentJudgeOffsetMs + analysis.suggestedOffsetDeltaMs) * 10).round() /
            10.0;
    final canSuggest =
        !offsetApplied &&
        onApplyJudgeOffset != null &&
        analysis.suggestedOffsetDeltaMs.abs() >= 0.5;

    return ArcadeSlantedPlate(
      key: const Key('arcade_result_fast_late_panel'),
      width: width,
      height: height,
      skewOffset: 12,
      chamfer: 10,
      backgroundColor: const Color(0xF6FFFFFF),
      borderColor: ArcadeXversePalette.xverseCyan,
      accentColor: ArcadeXversePalette.xverseCyan,
      accentWidth: 7,
      borderWidth: 2.5,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Header strip with authentic NOTES sprite or crisp X-VERSE label
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      ArcadeParallelogramStrip(
                        color: const Color(0xFF0284C7),
                        borderColor: ArcadeXversePalette.xverseNavyOutline,
                        borderWidth: 1.8,
                        skewOffset: 8,
                        showStripes: false,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 2,
                        ),
                        child: result01Image != null
                            ? ArcadeSprite(
                                image: result01Image,
                                crop: ResultAtlasSpecs.notesLabelHeaderCrop,
                                width: 84,
                                height: 24,
                                fit: BoxFit.contain,
                              )
                            : const Text(
                                'NOTES',
                                style: TextStyle(
                                  color: ArcadeXversePalette.xverseWhite,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.2,
                                ),
                              ),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'FAST / LATE',
                        style: TextStyle(
                          color: Color(0xFF0284C7),
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Mean offset pill readout (e.g. "-3.2 ms")
              FittedBox(
                fit: BoxFit.scaleDown,
                child: ArcadeParallelogramStrip(
                  key: const Key('arcade_result_mean_offset_readout'),
                  color: const Color(0xFFFFF4B8),
                  borderColor: ArcadeXversePalette.xverseNavyOutline,
                  borderWidth: 1.5,
                  skewOffset: 8,
                  showStripes: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  child: Text(
                    'MEAN ${analysis.formattedMeanMs}',
                    style: const TextStyle(
                      color: ArcadeXversePalette.xverseInk,
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),

          // Clean 7-Column Fast/Late Histogram (zero ghosted watermark bleed)
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFFF4F9FF),
                border: Border.all(
                  color: const Color(0xFF7DD3FC),
                  width: 1.8,
                ),
              ),
              padding: const EdgeInsets.fromLTRB(10, 12, 10, 8),
              child: CustomPaint(
                key: const Key('arcade_result_fast_late_histogram'),
                painter: _SevenColumnTimingHistogramPainter(
                  counts: analysis.sevenColumnCounts,
                ),
              ),
            ),
          ),

          const SizedBox(height: 10),

          // Horizontal Fast (cyan #00C8FF) vs Late (magenta #FF4081) Skew Gauge Bar
          _FastLateSkewGaugeBar(analysis: analysis),

          const SizedBox(height: 10),

          // Bottom telemetry + one-tap Judge Offset auto-apply arcade button
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'STD DEV ±${analysis.stdDevMs.toStringAsFixed(1)} ms',
                        style: const TextStyle(
                          color: Color(0xFF475569),
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'OFFSET ${currentJudgeOffsetMs >= 0 ? '+' : ''}${currentJudgeOffsetMs.toStringAsFixed(1)} ms',
                        style: const TextStyle(
                          color: ArcadeXversePalette.xverseInk,
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 2,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: ArcadeTactileButton(
                    key: const Key('arcade_result_apply_offset_btn'),
                    enabled: canSuggest,
                    onPressed: canSuggest
                        ? () => onApplyJudgeOffset!(suggestedTotal)
                        : null,
                    primaryColor: offsetApplied
                        ? ArcadeXversePalette.xverseLime
                        : ArcadeXversePalette.xverseCyan,
                    secondaryColor: offsetApplied
                        ? const Color(0xFF16A34A)
                        : const Color(0xFF0284C7),
                    borderColor: ArcadeXversePalette.xverseNavyOutline,
                    skewOffset: 8,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    child: Text(
                      offsetApplied
                          ? 'OFFSET APPLIED'
                          : 'AUTO OFFSET (${suggestedTotal >= 0 ? '+' : ''}${suggestedTotal.toStringAsFixed(1)}ms)',
                      style: TextStyle(
                        color: canSuggest || offsetApplied
                            ? ArcadeXversePalette.xverseWhite
                            : const Color(0xFF475569),
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SevenColumnTimingHistogramPainter extends CustomPainter {
  const _SevenColumnTimingHistogramPainter({required this.counts});

  final List<int> counts;

  static const List<Color> _barColors = <Color>[
    Color(0xFF0091EA), // FAST Attack
    Color(0xFF00B8FF), // FAST Justice
    Color(0xFF00E5FF), // FAST JC
    Color(0xFFFFC400), // CENTER ±0ms JC
    Color(0xFFFF80AB), // LATE JC
    Color(0xFFFF4081), // LATE Justice
    Color(0xFFD5004F), // LATE Attack
  ];

  static const List<String> _barLabels = <String>[
    'F-ATK',
    'F-J',
    'F-JC',
    '±0ms',
    'L-JC',
    'L-J',
    'L-ATK',
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    const labelH = 22.0;
    const topPad = 18.0;
    final chartH = math.max(12.0, size.height - labelH - topPad);
    final baseY = topPad + chartH;

    // Horizontal subtle reference lines
    final gridPaint = Paint()
      ..color = const Color(0x330F1B33)
      ..strokeWidth = 1.0;
    for (int i = 0; i <= 3; i++) {
      final y = topPad + chartH * (i / 3.0);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Center ±0ms reference axis
    final centerX = size.width * 0.5;
    canvas.drawLine(
      Offset(centerX, 0),
      Offset(centerX, baseY),
      Paint()
        ..color = const Color(0x99FFB800)
        ..strokeWidth = 2.0,
    );

    final maxVal = counts.fold<int>(1, (a, b) => math.max(a, b));
    final nonCenterMax = math.max(
      1,
      <int>[
        if (counts.isNotEmpty) counts[0],
        if (counts.length > 1) counts[1],
        if (counts.length > 2) counts[2],
        if (counts.length > 4) counts[4],
        if (counts.length > 5) counts[5],
        if (counts.length > 6) counts[6],
      ].fold<int>(0, math.max),
    );
    final useCompressedScale = maxVal > nonCenterMax * 4;
    final slotW = size.width / 7.0;
    final barW = slotW * 0.62;

    for (int i = 0; i < 7 && i < counts.length; i++) {
      final v = counts[i];
      final linear = (v / maxVal).clamp(0.0, 1.0);
      final ratio = useCompressedScale && v > 0
          ? (0.20 * linear + 0.80 * math.pow(linear, 0.42).toDouble())
              .clamp(0.0, 1.0)
          : linear;
      final h = v > 0 ? math.max(10.0, chartH * ratio) : 3.0;
      final left = i * slotW + (slotW - barW) * 0.5;
      final rect = Rect.fromLTWH(left, baseY - h, barW, h);

      // Slanted arcade top bar
      final color = _barColors[i];
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              color,
              color.withValues(alpha: 0.72),
            ],
          ).createShader(rect),
      );
      canvas.drawRect(
        rect,
        Paint()
          ..color = const Color(0x440F1B33)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );

      // Count number above bar when > 0
      if (v > 0) {
        final cntTp = TextPainter(
          text: TextSpan(
            text: '$v',
            style: const TextStyle(
              color: ArcadeXversePalette.xverseInk,
              fontSize: 11,
              fontWeight: FontWeight.w900,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        cntTp.paint(
          canvas,
          Offset(left + (barW - cntTp.width) * 0.5, baseY - h - 15),
        );
      }

      // Column label
      final lblTp = TextPainter(
        text: TextSpan(
          text: _barLabels[i],
          style: TextStyle(
            color: i == 3
                ? const Color(0xFFB46900)
                : (i < 3 ? const Color(0xFF0284C7) : const Color(0xFFD81B60)),
            fontSize: 10,
            fontWeight: FontWeight.w900,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      lblTp.paint(
        canvas,
        Offset(left + (barW - lblTp.width) * 0.5, baseY + 5),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SevenColumnTimingHistogramPainter oldDelegate) {
    if (oldDelegate.counts.length != counts.length) return true;
    for (int i = 0; i < counts.length; i++) {
      if (oldDelegate.counts[i] != counts[i]) return true;
    }
    return false;
  }
}

class _FastLateSkewGaugeBar extends StatelessWidget {
  const _FastLateSkewGaugeBar({required this.analysis});

  final ResultTimingAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final fastPct = (analysis.fastRatio * 100).round();
    final latePct = 100 - fastPct;

    return Column(
      key: const Key('arcade_result_fast_late_skew_bar'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  'FAST ${analysis.fastCount} ($fastPct%)',
                  style: const TextStyle(
                    color: Color(0xFF0091EA),
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                'SKEW',
                style: TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  'LATE ${analysis.lateCount} ($latePct%)',
                  style: const TextStyle(
                    color: Color(0xFFFF4081),
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 16,
          child: CustomPaint(
            painter: _SkewGaugePainter(
              fastRatio: analysis.fastRatio,
              skewNormalized: analysis.skewNormalized,
            ),
          ),
        ),
      ],
    );
  }
}

class _SkewGaugePainter extends CustomPainter {
  const _SkewGaugePainter({
    required this.fastRatio,
    required this.skewNormalized,
  });

  final double fastRatio;
  final double skewNormalized;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Offset.zero & size;
    final splitX = size.width * fastRatio.clamp(0.05, 0.95);

    // Fast cyan fill (#00C8FF)
    canvas.drawRect(
      Rect.fromLTWH(0, 2, splitX, size.height - 4),
      Paint()..color = const Color(0xFF00C8FF),
    );
    // Late magenta fill (#FF4081)
    canvas.drawRect(
      Rect.fromLTWH(splitX, 2, size.width - splitX, size.height - 4),
      Paint()..color = const Color(0xFFFF4081),
    );
    // Crisp dark border
    canvas.drawRect(
      Rect.fromLTWH(0, 2, size.width, size.height - 4),
      Paint()
        ..color = ArcadeXversePalette.xverseNavyOutline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    // Center tick
    canvas.drawLine(
      Offset(size.width * 0.5, 0),
      Offset(size.width * 0.5, size.height),
      Paint()
        ..color = ArcadeXversePalette.xverseWhite
        ..strokeWidth = 2.0,
    );
    // Mean bias diamond pointer
    final markerX =
        (size.width * 0.5 + skewNormalized * (size.width * 0.44))
            .clamp(6.0, size.width - 6.0);
    final diamond = Path()
      ..moveTo(markerX, 0)
      ..lineTo(markerX + 6, size.height * 0.5)
      ..lineTo(markerX, size.height)
      ..lineTo(markerX - 6, size.height * 0.5)
      ..close();
    canvas.drawPath(diamond, Paint()..color = ArcadeXversePalette.xverseYellow);
    canvas.drawPath(
      diamond,
      Paint()
        ..color = ArcadeXversePalette.xverseNavyOutline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    // Avoid unused warning on full
    if (full.isEmpty) return;
  }

  @override
  bool shouldRepaint(covariant _SkewGaugePainter oldDelegate) {
    return oldDelegate.fastRatio != fastRatio ||
        oldDelegate.skewNormalized != skewNormalized;
  }
}

/// Panel 3 (Lower-Right Telemetry): Rating Delta Panel powered by the 10-tier
/// Result Rating bitmap digits (`CHU_UI_Result_score_NUM_00.dds` `46x62` rows
/// `y=144..702`) + 6-tier `CHU_UI_Common_rating_00_v13.dds` backing plate +
/// expandable Best 30 / New 20 custom arcade drawer trigger!
class ArcadeRatingDeltaPanel extends StatelessWidget {
  const ArcadeRatingDeltaPanel({
    super.key,
    required this.singleSongRating,
    required this.currentProfileRating,
    this.previousProfileRating,
    required this.animationProgress,
    this.best30Count = 0,
    this.new20Count = 0,
    this.result01Image,
    this.ratingPlatesImage,
    this.smallNumImage,
    this.onToggleRatingDrawer,
    this.width = 438,
    this.height = 398,
  });

  final double singleSongRating;
  final double currentProfileRating;
  final double? previousProfileRating;

  /// `0.0 -> 1.0` rating count-up & delta reveal progress (`1.0` when skipped).
  final double animationProgress;
  final int best30Count;
  final int new20Count;
  final ui.Image? result01Image;
  final ui.Image? ratingPlatesImage;
  final ui.Image? smallNumImage;
  final VoidCallback? onToggleRatingDrawer;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final eased =
        Curves.easeOutCubic.transform(animationProgress.clamp(0.0, 1.0));
    final prevRating = previousProfileRating ?? currentProfileRating;
    final displayProfileRating =
        prevRating + (currentProfileRating - prevRating) * eased;
    final delta = currentProfileRating - prevRating;
    final isUp = delta > 0.004;
    final isDown = delta < -0.004;

    final profileTheme = ResultAtlasSpecs.ratingTierTheme(displayProfileRating);
    final profileFontSpec =
        ResultAtlasSpecs.resultRatingFontSpec(displayProfileRating);
    final singleFontSpec =
        ResultAtlasSpecs.resultRatingFontSpec(singleSongRating);
    final smallSpec = ResultAtlasSpecs.smallDeltaFontSpec();
    final plateCrop =
        ResultAtlasSpecs.ratingBackingPlateFor(displayProfileRating);

    final formattedProfile = displayProfileRating.toStringAsFixed(2);
    final formattedPrev = prevRating.toStringAsFixed(2);
    final formattedSingle = singleSongRating.toStringAsFixed(2);
    final deltaSign = isUp ? '+' : (isDown ? '-' : '+');
    final formattedDelta = '$deltaSign${delta.abs().toStringAsFixed(2)}';

    return ArcadeSlantedPlate(
      key: const Key('arcade_result_rating_panel'),
      width: width,
      height: height,
      skewOffset: 12,
      chamfer: 10,
      backgroundColor: const Color(0xF6FFFFFF),
      borderColor: isUp
          ? ArcadeXversePalette.xverseGold
          : ArcadeXversePalette.xverseCyan,
      accentColor: profileTheme.primary,
      accentWidth: 7,
      borderWidth: 2.5,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Header: high-contrast RATING slanted tab + tier label
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              ArcadeParallelogramStrip(
                color: const Color(0xFFFF6D00),
                borderColor: ArcadeXversePalette.xverseNavyOutline,
                borderWidth: 1.8,
                skewOffset: 8,
                showStripes: false,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 2,
                ),
                child: result01Image != null
                    ? ArcadeSprite(
                        image: result01Image,
                        crop: ResultAtlasSpecs.ratingLabelHeaderCrop,
                        width: 96,
                        height: 24,
                        fit: BoxFit.contain,
                      )
                    : const Text(
                        'RATING',
                        style: TextStyle(
                          color: ArcadeXversePalette.xverseWhite,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.4,
                        ),
                      ),
              ),
              ArcadeParallelogramStrip(
                color: profileTheme.primary,
                borderColor: ArcadeXversePalette.xverseNavyOutline,
                borderWidth: 1.5,
                skewOffset: 8,
                showStripes: false,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                child: Text(
                  profileTheme.label,
                  style: const TextStyle(
                    color: ArcadeXversePalette.xverseInk,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),

          // Main Profile Rating Plate with 10-tier 46x62 bitmap digits
          SizedBox(
            height: 112,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                if (ratingPlatesImage != null)
                  ArcadeSprite(
                    key: const Key('arcade_result_rating_plate_dds'),
                    image: ratingPlatesImage,
                    crop: plateCrop,
                    width: width - 44,
                    height: 104,
                    fit: BoxFit.fill,
                  )
                else
                  Container(
                    width: width - 44,
                    height: 104,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: <Color>[
                          profileTheme.primary.withValues(alpha: 0.30),
                          const Color(0xFFF8FAFC),
                          profileTheme.secondary.withValues(alpha: 0.28),
                        ],
                      ),
                      border: Border.all(
                        color: profileTheme.primary,
                        width: 2.5,
                      ),
                    ),
                  ),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    const Text(
                      'PLAYER RATING',
                      style: TextStyle(
                        color: ArcadeXversePalette.xverseInk,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.6,
                      ),
                    ),
                    const SizedBox(height: 2),
                    ArcadeBitmapNumberText(
                      key: const Key('arcade_result_profile_rating_digits'),
                      value: formattedProfile,
                      fontSpec: profileFontSpec,
                      image: smallNumImage,
                      digitHeight: 58,
                      alignment: TextAlign.center,
                      fallbackColor: profileTheme.primary,
                      fallbackOutlineColor:
                          ArcadeXversePalette.xverseNavyOutline,
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // Animated Profile Rating Delta Row (e.g. "16.72 -> 16.85  ▲+0.13")
          Container(
            key: const Key('arcade_result_rating_delta_row'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: isUp ? const Color(0xFFFFF8D6) : const Color(0xFFF1F5F9),
              border: Border.all(
                color: isUp
                    ? ArcadeXversePalette.xverseGold
                    : const Color(0xFFCBD5E1),
                width: 1.8,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      previousProfileRating != null
                          ? '$formattedPrev → $formattedProfile'
                          : 'CURRENT $formattedProfile',
                      style: const TextStyle(
                        color: ArcadeXversePalette.xverseInk,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  key: const Key('arcade_result_rating_delta_badge'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: isUp
                        ? const Color(0xFF047857)
                        : (isDown
                            ? const Color(0xFFBE123C)
                            : const Color(0xFF334155)),
                    border: Border.all(
                      color: ArcadeXversePalette.xverseNavyOutline,
                      width: 1.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        isUp ? '▲ ' : (isDown ? '▼ ' : '▶ '),
                        style: TextStyle(
                          color: isUp
                              ? ArcadeXversePalette.xverseYellow
                              : ArcadeXversePalette.xverseWhite,
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      ArcadeBitmapNumberText(
                        key: const Key('arcade_result_rating_delta_digits'),
                        value: formattedDelta,
                        fontSpec: smallSpec,
                        image: smallNumImage,
                        digitHeight: 22,
                        tintColor: isUp
                            ? ArcadeXversePalette.xverseYellow
                            : ArcadeXversePalette.xverseWhite,
                        fallbackColor: isUp
                            ? ArcadeXversePalette.xverseYellow
                            : ArcadeXversePalette.xverseWhite,
                        fallbackOutlineColor:
                            ArcadeXversePalette.xverseNavyOutline,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Single-Song Rating Readout (10-tier bitmap digits)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF8FF),
              border: Border.all(
                color: const Color(0xFF7DD3FC),
                width: 1.6,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'SINGLE SONG',
                      style: TextStyle(
                        color: Color(0xFF0369A1),
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.0,
                      ),
                    ),
                    Text(
                      'TRACK RATING',
                      style: TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                ArcadeBitmapNumberText(
                  key: const Key('arcade_result_single_rating_digits'),
                  value: formattedSingle,
                  fontSpec: singleFontSpec,
                  image: smallNumImage,
                  digitHeight: 38,
                  alignment: TextAlign.right,
                  fallbackColor:
                      ResultAtlasSpecs.ratingTierTheme(singleSongRating).primary,
                  fallbackOutlineColor: ArcadeXversePalette.xverseNavyOutline,
                ),
              ],
            ),
          ),

          const Spacer(),

          // Expandable Best 30 / New 20 Custom Arcade Drawer Trigger
          ArcadeTactileButton(
            key: const Key('arcade_result_open_rating_drawer_btn'),
            onPressed: onToggleRatingDrawer,
            primaryColor: ArcadeXversePalette.xverseWhite,
            secondaryColor: const Color(0xFFE0F2FE),
            borderColor: ArcadeXversePalette.xverseCyan,
            skewOffset: 10,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'BEST 30 ($best30Count) / NEW 20 ($new20Count)',
                      style: const TextStyle(
                        color: ArcadeXversePalette.xverseInk,
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'DETAILS ▶',
                  style: TextStyle(
                    color: Color(0xFF0284C7),
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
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

/// Custom Bright X-VERSE Best 30 / New 20 Rating Drawer Overlay —
/// 100% pure `widgets.dart` bright sunlit arcade console.
class ArcadeRatingDrawerOverlay extends StatelessWidget {
  const ArcadeRatingDrawerOverlay({
    super.key,
    required this.selectedTab,
    required this.best30,
    required this.new20,
    required this.highlightMusicId,
    required this.highlightDiffIdx,
    required this.onSelectTab,
    required this.onClose,
  });

  /// `0` = Best 30, `1` = New 20.
  final int selectedTab;
  final List<RatingRecord> best30;
  final List<RatingRecord> new20;
  final int highlightMusicId;
  final int highlightDiffIdx;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final records = selectedTab == 0 ? best30 : new20;

    return Positioned.fill(
      key: const Key('arcade_result_rating_drawer'),
      child: Stack(
        children: <Widget>[
          // Bright translucent sunlit scrim (tap outside to close)
          GestureDetector(
            onTap: onClose,
            child: Container(
              color: const Color(0x78E0F2FE),
            ),
          ),
          // Right-docked bright X-VERSE arcade rating console drawer
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 120, 44, 96),
              child: ArcadeSlantedPlate(
                width: 820,
                height: 860,
                skewOffset: 16,
                chamfer: 12,
                backgroundColor: const Color(0xFAFFFFFF),
                borderColor: ArcadeXversePalette.xverseCyan,
                accentColor: ArcadeXversePalette.xverseYellow,
                accentWidth: 10,
                borderWidth: 3.0,
                padding: const EdgeInsets.fromLTRB(28, 22, 24, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    // Drawer header + close button
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'RATING BREAKDOWN',
                              style: TextStyle(
                                color: ArcadeXversePalette.xverseInk,
                                fontSize: 24,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.6,
                              ),
                            ),
                            Text(
                              'CHUNITHM X-VERSE BEST 30 & NEW 20 REGISTRY',
                              style: TextStyle(
                                color: Color(0xFF0284C7),
                                fontSize: 12,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ],
                        ),
                        ArcadeTactileButton(
                          key: const Key('arcade_result_close_rating_drawer_btn'),
                          onPressed: onClose,
                          primaryColor: ArcadeXversePalette.xverseYellow,
                          secondaryColor: ArcadeXversePalette.xverseGold,
                          borderColor: ArcadeXversePalette.xverseNavyOutline,
                          skewOffset: 10,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                          child: const Text(
                            'CLOSE ✕',
                            style: TextStyle(
                              color: ArcadeXversePalette.xverseInk,
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    // Slanted Best 30 / New 20 tab buttons
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: ArcadeTactileButton(
                            key: const Key('arcade_result_drawer_tab_b30'),
                            onPressed: () => onSelectTab(0),
                            primaryColor: selectedTab == 0
                                ? ArcadeXversePalette.xverseYellow
                                : const Color(0xFFF1F5F9),
                            secondaryColor: selectedTab == 0
                                ? ArcadeXversePalette.xverseGold
                                : const Color(0xFFE2E8F0),
                            borderColor: selectedTab == 0
                                ? ArcadeXversePalette.xverseNavyOutline
                                : const Color(0xFF94A3B8),
                            skewOffset: 10,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Center(
                              child: Text(
                                'BEST 30 (${best30.length})',
                                style: const TextStyle(
                                  color: ArcadeXversePalette.xverseInk,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.0,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: ArcadeTactileButton(
                            key: const Key('arcade_result_drawer_tab_n20'),
                            onPressed: () => onSelectTab(1),
                            primaryColor: selectedTab == 1
                                ? ArcadeXversePalette.xverseCyan
                                : const Color(0xFFF1F5F9),
                            secondaryColor: selectedTab == 1
                                ? const Color(0xFF0284C7)
                                : const Color(0xFFE2E8F0),
                            borderColor: selectedTab == 1
                                ? ArcadeXversePalette.xverseNavyOutline
                                : const Color(0xFF94A3B8),
                            skewOffset: 10,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Center(
                              child: Text(
                                'NEW 20 (${new20.length})',
                                style: TextStyle(
                                  color: selectedTab == 1
                                      ? ArcadeXversePalette.xverseWhite
                                      : ArcadeXversePalette.xverseInk,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.0,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),

                    // Records list (pure widgets.dart ListView.builder inside the drawer only)
                    Expanded(
                      child: records.isEmpty
                          ? const Center(
                              child: Text(
                                'NO RATING RECORDS YET',
                                style: TextStyle(
                                  color: Color(0xFF64748B),
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.2,
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: records.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, idx) {
                                final rec = records[idx];
                                final diff = Difficulty.fromIndex(rec.diffIdx);
                                final diffPalette =
                                    ResultAtlasSpecs.difficultyColors(diff);
                                final isCurrent =
                                    rec.musicId == highlightMusicId &&
                                        rec.diffIdx == highlightDiffIdx;
                                return Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isCurrent
                                        ? const Color(0xFFFFF8CC)
                                        : const Color(0xFFF8FBFF),
                                    border: Border.all(
                                      color: isCurrent
                                          ? ArcadeXversePalette.xverseGold
                                          : const Color(0xFFCBD5E1),
                                      width: isCurrent ? 2.2 : 1.2,
                                    ),
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      SizedBox(
                                        width: 38,
                                        child: Text(
                                          '#${idx + 1}',
                                          style: const TextStyle(
                                            color: Color(0xFF64748B),
                                            fontSize: 14,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: diffPalette.primary,
                                          border: Border.all(
                                            color: diffPalette.border,
                                            width: 1.5,
                                          ),
                                        ),
                                        child: Text(
                                          '${diff.shortLabel} ${rec.constant.toStringAsFixed(1)}',
                                          style: const TextStyle(
                                            color: ArcadeXversePalette.xverseWhite,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          rec.songTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: ArcadeXversePalette.xverseInk,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        ArcadeBitmapNumberText.formatScore(
                                          rec.bestScore,
                                        ),
                                        style: const TextStyle(
                                          color: Color(0xFF334155),
                                          fontSize: 14,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      SizedBox(
                                        width: 58,
                                        child: Text(
                                          rec.rank,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            color: Color(0xFFD97706),
                                            fontSize: 14,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      SizedBox(
                                        width: 66,
                                        child: Text(
                                          rec.rating.toStringAsFixed(2),
                                          textAlign: TextAlign.right,
                                          style: const TextStyle(
                                            color: Color(0xFF0284C7),
                                            fontSize: 17,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
