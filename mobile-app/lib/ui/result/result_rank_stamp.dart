import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import 'result_atlas_specs.dart';

/// Authentic CHUNITHM X-VERSE Slam-In Rank Stamp powered by exact crops from
/// `CHU_UI_Result_Rank_00.dds` (`SSS+`, `SSS`, `SS+`, `SS`, `S+`, `S`, `AAA`..`D`)
/// with dramatic `2.4x -> 0.94x -> 1.0x` arcade scale-slam and radial flash ring.
///
/// Pure `widgets.dart` — zero Material widgets.
class ArcadeRankStamp extends StatelessWidget {
  const ArcadeRankStamp({
    super.key,
    required this.rank,
    this.rankAtlasImage,
    required this.slamProgress,
    this.width = 410,
    this.height = 240,
  });

  final String rank;
  final ui.Image? rankAtlasImage;

  /// `0.0` = not yet slammed, `0.0..1.0` = active slam animation,
  /// `1.0` = fully settled (used immediately when `skipEntryAnimations` is true).
  final double slamProgress;
  final double width;
  final double height;

  /// Computes dramatic arcade slam scale (`2.4x -> 0.94x -> 1.0x`) for [t].
  static double slamScaleFor(double t) {
    final p = t.clamp(0.0, 1.0);
    if (p <= 0.0) return 2.4;
    if (p < 0.72) {
      final k = Curves.easeInCubic.transform(p / 0.72);
      return 2.4 + (0.94 - 2.4) * k;
    }
    final k = Curves.easeOutBack.transform(((p - 0.72) / 0.28).clamp(0.0, 1.0));
    return 0.94 + (1.0 - 0.94) * k;
  }

  /// Computes expanding shockwave ring progress (`0.0` before impact, `0..1` after).
  static double impactFlashFor(double t) {
    final p = t.clamp(0.0, 1.0);
    if (p < 0.65 || p >= 0.999) return 0.0;
    return ((p - 0.65) / 0.35).clamp(0.0, 1.0);
  }

  static List<Color> fallbackGradientFor(String rank) {
    final r = rank.toUpperCase();
    if (r == 'SSS+') {
      return const <Color>[
        Color(0xFFFFF8B8),
        Color(0xFFFFE100),
        Color(0xFF00E5FF),
        Color(0xFFFF4DA6),
      ];
    }
    if (r.startsWith('SSS') || r.startsWith('SS')) {
      return const <Color>[
        Color(0xFFFFF59D),
        Color(0xFFFFD600),
        Color(0xFFFF9100),
      ];
    }
    if (r.startsWith('S')) {
      return const <Color>[
        Color(0xFFFFE082),
        Color(0xFFFFB300),
        Color(0xFFFF6D00),
      ];
    }
    if (r.startsWith('A')) {
      return const <Color>[Color(0xFFFF8A80), Color(0xFFFF1744)];
    }
    if (r.startsWith('B')) {
      return const <Color>[Color(0xFF80D8FF), Color(0xFF0091EA)];
    }
    return const <Color>[Color(0xFFE2E8F0), Color(0xFF94A3B8)];
  }

  @override
  Widget build(BuildContext context) {
    final normalized = rank.trim().toUpperCase();
    final t = slamProgress.clamp(0.0, 1.0);
    final opacity = t <= 0.01 ? 0.0 : (t / 0.18).clamp(0.0, 1.0);
    final scale = slamScaleFor(t);
    final flash = impactFlashFor(t);

    return Semantics(
      label: 'Rank $normalized',
      child: SizedBox(
        key: const Key('arcade_result_rank_stamp'),
        width: width,
        height: height,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: <Widget>[
            // Ambient radial burst behind settled high ranks (S and above)
            if (t > 0.65 && (normalized.startsWith('S') || normalized == 'AAA'))
              CustomPaint(
                size: Size(width, height),
                painter: _RankAmbientBurstPainter(
                  rankAtlasImage: rankAtlasImage,
                  isSssPlus: normalized == 'SSS+',
                  alpha: ((t - 0.65) / 0.35).clamp(0.0, 1.0),
                ),
              ),

            // Impact flash ring during the slam moment
            if (flash > 0.0)
              CustomPaint(
                size: Size(width, height),
                painter: _RankSlamFlashRingPainter(
                  progress: flash,
                  color: normalized == 'SSS+'
                      ? ArcadeXversePalette.xverseCyan
                      : ArcadeXversePalette.xverseYellow,
                ),
              ),

            // Main slam-in rank stamp artwork (real DDS crops or crisp fallback)
            Opacity(
              opacity: opacity,
              child: Transform.scale(
                scale: scale,
                child: rankAtlasImage != null
                    ? CustomPaint(
                        key: const Key('arcade_result_rank_dds_painter'),
                        size: Size(width, height),
                        painter: _RankDdsComposerPainter(
                          rank: normalized,
                          image: rankAtlasImage!,
                        ),
                      )
                    : _RankVectorFallback(
                        rank: normalized,
                        width: width,
                        height: height,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RankAmbientBurstPainter extends CustomPainter {
  const _RankAmbientBurstPainter({
    required this.rankAtlasImage,
    required this.isSssPlus,
    required this.alpha,
  });

  final ui.Image? rankAtlasImage;
  final bool isSssPlus;
  final double alpha;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final radius = math.min(size.width, size.height) * 0.62;

    // Bright additive sunlit burst glow
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: isSssPlus
              ? <Color>[
                  Color.fromRGBO(255, 225, 0, 0.50 * alpha),
                  Color.fromRGBO(0, 200, 255, 0.32 * alpha),
                  const Color(0x00FFFFFF),
                ]
              : <Color>[
                  Color.fromRGBO(255, 225, 0, 0.44 * alpha),
                  Color.fromRGBO(255, 184, 0, 0.22 * alpha),
                  const Color(0x00FFFFFF),
                ],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );

    if (rankAtlasImage != null) {
      final burstSrc =
          ResultAtlasSpecs.rankBurstRadialCrop.resolveForImage(rankAtlasImage!);
      final burstDst = Rect.fromCenter(
        center: center,
        width: radius * 1.9,
        height: radius * 1.9,
      );
      canvas.drawImageRect(
        rankAtlasImage!,
        burstSrc,
        burstDst,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..blendMode = BlendMode.plus
          ..color = Color.fromRGBO(255, 255, 255, 0.42 * alpha),
      );

      if (isSssPlus) {
        final boltSrc =
            ResultAtlasSpecs.rankLightningCrop.resolveForImage(rankAtlasImage!);
        final boltPaint = Paint()
          ..filterQuality = FilterQuality.medium
          ..blendMode = BlendMode.plus
          ..color = Color.fromRGBO(255, 255, 255, 0.55 * alpha);
        canvas.drawImageRect(
          rankAtlasImage!,
          boltSrc,
          Rect.fromCenter(
            center: Offset(center.dx - radius * 0.72, center.dy - 14),
            width: 58,
            height: 96,
          ),
          boltPaint,
        );
        canvas.drawImageRect(
          rankAtlasImage!,
          boltSrc,
          Rect.fromCenter(
            center: Offset(center.dx + radius * 0.72, center.dy + 12),
            width: 58,
            height: 96,
          ),
          boltPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RankAmbientBurstPainter oldDelegate) {
    return oldDelegate.rankAtlasImage != rankAtlasImage ||
        oldDelegate.isSssPlus != isSssPlus ||
        oldDelegate.alpha != alpha;
  }
}

class _RankSlamFlashRingPainter extends CustomPainter {
  const _RankSlamFlashRingPainter({
    required this.progress,
    required this.color,
  });

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final maxR = math.max(size.width, size.height) * 0.78;
    final r = maxR * (0.28 + 0.72 * Curves.easeOutCubic.transform(progress));
    final a = (1.0 - progress).clamp(0.0, 1.0);

    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = color.withValues(alpha: a * 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.0 - progress) * 18.0 + 2.0,
    );
    canvas.drawCircle(
      center,
      r * 0.82,
      Paint()
        ..color = Color.fromRGBO(255, 255, 255, a * 0.70)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.0 - progress) * 10.0 + 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _RankSlamFlashRingPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}

/// Composes exact pixel crops from `CHU_UI_Result_Rank_00.dds` for every rank
/// (`SSS+`, `SSS`, `SS+`, `SS`, `S+`, `S`, `AAA`, `AA`, `A`, `BBB`, `BB`, `B`,
/// `C`, `D`).
class _RankDdsComposerPainter extends CustomPainter {
  const _RankDdsComposerPainter({
    required this.rank,
    required this.image,
  });

  final String rank;
  final ui.Image image;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..filterQuality = FilterQuality.high;
    final hasPlus = rank.endsWith('+');
    final baseRank = hasPlus ? rank.substring(0, rank.length - 1) : rank;

    // Compose every rank from its verified full-color glyph crop inside
    // CHU_UI_Result_Rank_00.dds:
    // - SSS / SS / S: iridescent rainbow 'S' crop[25]=(276,502,146,176) x 3/2/1
    // - AAA / AA / A: gold 'A' crop[26]=(276,679,168,174) x 3/2/1
    // - BBB / BB / B: cyan 'B' crop[33]=(461,830,145,166) x 3/2/1
    // - C: orange 'C' crop[27], D: silver 'D' crop[34]
    // - '+' suffix: iridescent rainbow '+' crop[36]=(808,228,85,86)
    final ArcadeSpriteRect glyphCrop;
    int repeatCount = 1;
    if (baseRank == 'SSS') {
      glyphCrop = ResultAtlasSpecs.rankSCrop;
      repeatCount = 3;
    } else if (baseRank == 'SS') {
      glyphCrop = ResultAtlasSpecs.rankSCrop;
      repeatCount = 2;
    } else if (baseRank == 'S') {
      glyphCrop = ResultAtlasSpecs.rankSCrop;
      repeatCount = 1;
    } else if (baseRank.startsWith('A')) {
      glyphCrop = ResultAtlasSpecs.rankACrop;
      repeatCount = baseRank.length.clamp(1, 3);
    } else if (baseRank.startsWith('B')) {
      glyphCrop = ResultAtlasSpecs.rankBCrop;
      repeatCount = baseRank.length.clamp(1, 3);
    } else if (baseRank == 'C') {
      glyphCrop = ResultAtlasSpecs.rankCCrop;
    } else {
      glyphCrop = ResultAtlasSpecs.rankDCrop;
    }

    final src = glyphCrop.resolveForImage(image);
    final glyphH = size.height * 0.80;
    final glyphW = glyphH * (src.width / src.height);
    final overlap = glyphW * (repeatCount >= 3 ? 0.22 : 0.16);
    final plusSize = hasPlus ? glyphH * 0.46 : 0.0;
    final totalW = glyphW * repeatCount -
        overlap * (repeatCount - 1) +
        (hasPlus ? plusSize * 0.72 : 0.0);

    final scaleFit = totalW > size.width * 0.94
        ? (size.width * 0.94) / totalW
        : 1.0;
    final effH = glyphH * scaleFit;
    final effW = glyphW * scaleFit;
    final effOverlap = overlap * scaleFit;
    final effPlus = plusSize * scaleFit;
    final effTotalW = totalW * scaleFit;

    final startX = (size.width - effTotalW) * 0.5;
    final topY = (size.height - effH) * 0.5;

    for (int i = 0; i < repeatCount; i++) {
      final dx = startX + i * (effW - effOverlap);
      final staggerY = repeatCount >= 3 ? (i - 1) * -3.5 : 0.0;
      canvas.drawImageRect(
        image,
        src,
        Rect.fromLTWH(dx, topY + staggerY, effW, effH),
        paint,
      );
    }

    if (hasPlus) {
      final plusSrc = ResultAtlasSpecs.rankPlusCrop.resolveForImage(image);
      final plusX = startX +
          repeatCount * effW -
          (repeatCount - 1) * effOverlap -
          effPlus * 0.24;
      canvas.drawImageRect(
        image,
        plusSrc,
        Rect.fromLTWH(plusX, topY - effH * 0.04, effPlus, effPlus),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RankDdsComposerPainter oldDelegate) {
    return oldDelegate.rank != rank || oldDelegate.image != image;
  }
}

class _RankVectorFallback extends StatelessWidget {
  const _RankVectorFallback({
    required this.rank,
    required this.width,
    required this.height,
  });

  final String rank;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = ArcadeRankStamp.fallbackGradientFor(rank);
    final fontSize = rank.length >= 4
        ? height * 0.52
        : (rank.length == 3 ? height * 0.58 : height * 0.68);
    return Center(
      child: Transform(
        alignment: Alignment.center,
        transform: Matrix4.skewX(-0.14),
        child: ArcadeOutlinedText(
          rank,
          fontSize: fontSize,
          fontWeight: FontWeight.w900,
          letterSpacing: -2.0,
          outlineColor: ArcadeXversePalette.xverseNavyOutline,
          outlineWidth: 10.0,
          fillGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
          shadows: const <Shadow>[
            Shadow(
              color: Color(0x550F1B33),
              offset: Offset(4, 6),
              blurRadius: 8,
            ),
          ],
        ),
      ),
    );
  }
}

/// Renders authentic Clear Type ribbon (`CHU_UI_Result_score_batch.dds`) and
/// Combo Honor ribbon (`FULL COMBO` / `ALL JUSTICE` / `AJC` from
/// `CHU_UI_Result_01_v16.dds` + additive halo).
class ArcadeClearHonorRibbons extends StatelessWidget {
  const ArcadeClearHonorRibbons({
    super.key,
    required this.clearStamp,
    required this.comboHonor,
    this.scoreBatchImage,
    this.result01Image,
  });

  final ArcadeResultClearStamp clearStamp;
  final ArcadeComboHonorKind comboHonor;
  final ui.Image? scoreBatchImage;
  final ui.Image? result01Image;

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const Key('arcade_result_honor_ribbons'),
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _buildClearRibbon(),
        if (comboHonor != ArcadeComboHonorKind.none) ...<Widget>[
          const SizedBox(width: 14),
          _buildComboHonorRibbon(),
        ],
      ],
    );
  }

  Widget _buildClearRibbon() {
    if (scoreBatchImage != null && clearStamp.hasBatchSprite) {
      return Semantics(
        label: clearStamp.label,
        child: ArcadeSprite(
          key: Key('arcade_result_clear_stamp_${clearStamp.label}'),
          image: scoreBatchImage,
          crop: clearStamp.spriteRect,
          width: 244,
          height: 40,
          fit: BoxFit.contain,
        ),
      );
    }

    return ArcadeParallelogramStrip(
      key: Key('arcade_result_clear_stamp_${clearStamp.label}'),
      width: 224,
      height: 40,
      skewOffset: 16,
      gradient: LinearGradient(
        colors: <Color>[clearStamp.primaryColor, clearStamp.secondaryColor],
      ),
      borderColor: ArcadeXversePalette.xverseWhite,
      borderWidth: 2.0,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
      child: Center(
        child: ArcadeOutlinedText(
          clearStamp.label,
          fontSize: 20,
          letterSpacing: 2.0,
          fillColor: ArcadeXversePalette.xverseWhite,
          outlineColor: ArcadeXversePalette.xverseNavyOutline,
          outlineWidth: 3.5,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  Widget _buildComboHonorRibbon() {
    final ({String label, ArcadeSpriteRect crop, List<Color> gradient}) meta =
        switch (comboHonor) {
      ArcadeComboHonorKind.allJusticeCritical => (
          label: 'ALL JUSTICE CRITICAL',
          crop: ResultAtlasSpecs.allJusticeCriticalRibbonCrop,
          gradient: const <Color>[
            Color(0xFFFFF8B8),
            Color(0xFFFFE100),
            Color(0xFF00E5FF),
            Color(0xFFFF4DA6),
          ],
        ),
      ArcadeComboHonorKind.allJustice => (
          label: 'ALL JUSTICE',
          crop: ResultAtlasSpecs.allJusticeRibbonCrop,
          gradient: const <Color>[
            Color(0xFFFFF59D),
            Color(0xFFFFD600),
            Color(0xFFFF8F00),
          ],
        ),
      ArcadeComboHonorKind.fullCombo => (
          label: 'FULL COMBO',
          crop: ResultAtlasSpecs.fullComboRibbonCrop,
          gradient: const <Color>[
            Color(0xFF00E5FF),
            Color(0xFF2979FF),
            Color(0xFF7C4DFF),
          ],
        ),
      ArcadeComboHonorKind.none => (
          label: '',
          crop: ResultAtlasSpecs.fullComboRibbonCrop,
          gradient: const <Color>[Color(0xFFFFFFFF), Color(0xFFFFFFFF)],
        ),
    };

    if (result01Image != null) {
      return Semantics(
        label: meta.label,
        child: SizedBox(
          key: Key('arcade_result_combo_honor_${comboHonor.name}'),
          width: 268,
          height: 48,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: <Widget>[
              ArcadeSprite(
                image: result01Image,
                crop: ResultAtlasSpecs.honorRibbonHaloCrop,
                width: 290,
                height: 82,
                blendMode: BlendMode.plus,
                opacity: 0.45,
                fit: BoxFit.contain,
              ),
              ArcadeSprite(
                image: result01Image,
                crop: meta.crop,
                width: 264,
                height: 46,
                fit: BoxFit.contain,
              ),
            ],
          ),
        ),
      );
    }

    return ArcadeParallelogramStrip(
      key: Key('arcade_result_combo_honor_${comboHonor.name}'),
      width: comboHonor == ArcadeComboHonorKind.allJusticeCritical ? 290 : 254,
      height: 40,
      skewOffset: 16,
      gradient: LinearGradient(colors: meta.gradient),
      borderColor: ArcadeXversePalette.xverseWhite,
      borderWidth: 2.0,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Center(
        child: ArcadeOutlinedText(
          meta.label,
          fontSize:
              comboHonor == ArcadeComboHonorKind.allJusticeCritical ? 16 : 19,
          letterSpacing: 1.4,
          fillColor: ArcadeXversePalette.xverseWhite,
          outlineColor: ArcadeXversePalette.xverseNavyOutline,
          outlineWidth: 3.5,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
