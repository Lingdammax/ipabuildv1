import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'arcade_dds_extractor.dart';
import 'arcade_texture_atlas.dart';

/// Describes how characters (`0`..`9`, `,`, `.`, `+`, `-`, `:`, `%`) map to
/// source rectangles inside a CHUNITHM bitmap number sprite sheet.
class ArcadeBitmapFontSpec {
  const ArcadeBitmapFontSpec({
    required this.glyphs,
    this.commaSourceRect,
    this.tabularDigits = false,
    this.tabularAdvanceRatio = 54.0 / 64.0,
    this.defaultAspectRatio = 0.74,
    this.commaAspectRatio = 24.0 / 64.0,
    this.dotAspectRatio = 0.34,
    this.commaVerticalOffsetRatio = 0.35,
    this.dotVerticalOffsetRatio = 0.65,
    this.defaultKerning = -0.04,
  });

  /// Builds a uniform grid font spec (e.g. horizontal strip `'0123456789'`).
  factory ArcadeBitmapFontSpec.grid({
    String glyphOrder = '0123456789',
    required int columns,
    int rows = 1,
    double insetX = 0.0,
    double insetY = 0.0,
    double defaultAspectRatio = 0.74,
    double defaultKerning = -0.04,
  }) {
    final map = <String, ArcadeSpriteRect>{};
    for (int i = 0; i < glyphOrder.length; i++) {
      final col = i % columns;
      final row = i ~/ columns;
      if (row >= rows) break;
      map[glyphOrder[i]] = ArcadeSpriteRect.gridCell(
        column: col,
        row: row,
        columns: columns,
        rows: rows,
        insetX: insetX,
        insetY: insetY,
        name: 'glyph_${glyphOrder[i]}',
      );
    }
    return ArcadeBitmapFontSpec(
      glyphs: map,
      defaultAspectRatio: defaultAspectRatio,
      defaultKerning: defaultKerning,
    );
  }

  /// Preset for `CHU_UI_Result_score_NUM_01_v250.dds` (1024x640, 5 color rows).
  factory ArcadeBitmapFontSpec.resultScore({int colorRow = 0}) {
    return ArcadeBitmapFontSpec(
      glyphs: ArcadeAtlasPresets.resultScoreGlyphs(colorRow: colorRow),
      defaultAspectRatio: 78.0 / 106.0,
      commaAspectRatio: 42.0 / 106.0,
      dotAspectRatio: 32.0 / 106.0,
      commaVerticalOffsetRatio: 0.34,
      dotVerticalOffsetRatio: 0.70,
      defaultKerning: -0.05,
    );
  }

  /// Preset for `CHU_UI_Time_00_v10.dds` (512x512).
  factory ArcadeBitmapFontSpec.timer() {
    return ArcadeBitmapFontSpec(
      glyphs: ArcadeAtlasPresets.timerGlyphs,
      defaultAspectRatio: 72.0 / 94.0,
      defaultKerning: -18.0 / 94.0,
    );
  }

  /// Preset for 7-tier header Rating digits in `CHU_UI_Common_01_v11.dds` (1024x600).
  factory ArcadeBitmapFontSpec.headerRating({int tierRow = 5}) {
    return ArcadeBitmapFontSpec(
      glyphs: ArcadeAtlasPresets.headerRatingGlyphs(tierRow: tierRow),
      defaultAspectRatio: 18.0 / 26.0,
      dotAspectRatio: 10.0 / 26.0,
      dotVerticalOffsetRatio: 5.0 / 26.0,
      defaultKerning: -0.02,
    );
  }

  /// Preset for `chu_count_combo.afb` embedded[0] (`chu_count_number_combo_v110.dds`, 2048x128).
  factory ArcadeBitmapFontSpec.gameplayCombo({
    bool tightInk = true,
  }) {
    return ArcadeBitmapFontSpec(
      glyphs: ArcadeAtlasPresets.comboCountGlyphs(tightInk: tightInk),
      defaultAspectRatio: tightInk ? (145.0 / 116.0) : (204.8 / 128.0),
      defaultKerning: tightInk ? (10.0 / 116.0) : -0.18,
    );
  }

  /// Preset for `chu_count_score.afb` embedded[1] (`chu_count_number_white_v110.dds`, 1024x64)
  /// paired with embedded[2] comma (`(13,3,38,58)` in `64x64`).
  factory ArcadeBitmapFontSpec.gameplayScore({
    bool tightInk = true,
    bool tabularDigits = true,
  }) {
    return ArcadeBitmapFontSpec(
      glyphs: ArcadeAtlasPresets.scoreCountGlyphs(tightInk: tightInk),
      commaSourceRect: ArcadeAtlasPresets.scoreCommaRect,
      tabularDigits: tabularDigits,
      tabularAdvanceRatio: 54.0 / 64.0,
      defaultAspectRatio: tightInk ? (73.0 / 59.0) : (102.4 / 64.0),
      commaAspectRatio: 24.0 / 64.0,
      commaVerticalOffsetRatio: 0.0,
      defaultKerning: tabularDigits ? 0.02 : 0.05,
    );
  }

  final Map<String, ArcadeSpriteRect> glyphs;
  final ArcadeSpriteRect? commaSourceRect;
  final bool tabularDigits;
  final double tabularAdvanceRatio;
  final double defaultAspectRatio;
  final double commaAspectRatio;
  final double dotAspectRatio;
  final double commaVerticalOffsetRatio;
  final double dotVerticalOffsetRatio;
  final double defaultKerning;
}

/// High-performance `CustomPainter` and static `Canvas` helper for rendering
/// authentic CHUNITHM bitmap numbers (score, combo, countdown timer, rating) at
/// 120fps with zero widget tree overhead.
class ArcadeBitmapNumberPainter extends CustomPainter {
  const ArcadeBitmapNumberPainter({
    required this.text,
    required this.fontSpec,
    this.image,
    this.commaImage,
    this.digitHeight = 48.0,
    this.kerning,
    this.alignment = TextAlign.center,
    this.tintColor,
    this.gradient,
    this.glowColor,
    this.glowSigma = 0.0,
    this.opacity = 1.0,
    this.skewX = 0.0,
    this.fallbackColor = const Color(0xFFFFFFFF),
    this.fallbackOutlineColor = const Color(0xFF0F172A),
  });

  final String text;
  final ArcadeBitmapFontSpec fontSpec;
  final ui.Image? image;
  final ui.Image? commaImage;
  final double digitHeight;
  final double? kerning;
  final TextAlign alignment;
  final Color? tintColor;
  final Gradient? gradient;
  final Color? glowColor;
  final double glowSigma;
  final double opacity;
  final double skewX;
  final Color fallbackColor;
  final Color fallbackOutlineColor;

  /// Measures the rendered pixel width of [text] at [digitHeight].
  static double measureWidth({
    required String text,
    required ArcadeBitmapFontSpec fontSpec,
    required double digitHeight,
    double? kerning,
  }) {
    if (text.isEmpty) return 0.0;
    final k = (kerning ?? fontSpec.defaultKerning) * digitHeight;
    double total = 0.0;
    for (int i = 0; i < text.length; i++) {
      final ch = text[i];
      total += _glyphAdvanceWidth(ch, fontSpec, digitHeight);
      if (i + 1 < text.length) total += k;
    }
    return math.max(0.0, total);
  }

  static double _glyphAdvanceWidth(
    String ch,
    ArcadeBitmapFontSpec spec,
    double digitHeight,
  ) {
    if (ch == ',') return digitHeight * spec.commaAspectRatio;
    if (ch == '.') return digitHeight * spec.dotAspectRatio;
    if (ch == ' ') return digitHeight * 0.35;
    if (spec.tabularDigits && ch.length == 1 && ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57) {
      return digitHeight * spec.tabularAdvanceRatio;
    }
    final rect = spec.glyphs[ch];
    if (rect != null && rect.height > 0 && rect.width > 0 && !rect.normalized) {
      return digitHeight * (rect.width / rect.height);
    }
    return digitHeight * spec.defaultAspectRatio;
  }

  /// Directly paints bitmap numbers onto a [Canvas] (callable from gameplay
  /// `CustomPainter`s like `Highway3DPainter` at 120fps).
  static void paintText(
    Canvas canvas,
    Rect bounds, {
    required String text,
    required ArcadeBitmapFontSpec fontSpec,
    ui.Image? image,
    ui.Image? commaImage,
    double? digitHeight,
    double? kerning,
    TextAlign alignment = TextAlign.center,
    Color? tintColor,
    Gradient? gradient,
    Color? glowColor,
    double glowSigma = 0.0,
    double opacity = 1.0,
    double skewX = 0.0,
    Color fallbackColor = const Color(0xFFFFFFFF),
    Color fallbackOutlineColor = const Color(0xFF0F172A),
  }) {
    if (text.isEmpty || opacity <= 0.001) return;
    final h = digitHeight ?? bounds.height;
    if (h <= 0) return;

    if (image == null) {
      _paintVectorFallback(
        canvas,
        bounds,
        text: text,
        digitHeight: h,
        alignment: alignment,
        tintColor: tintColor ?? fallbackColor,
        outlineColor: fallbackOutlineColor,
        glowColor: glowColor,
        glowSigma: glowSigma,
        opacity: opacity,
        skewX: skewX,
      );
      return;
    }

    final totalW = measureWidth(
      text: text,
      fontSpec: fontSpec,
      digitHeight: h,
      kerning: kerning,
    );
    final k = (kerning ?? fontSpec.defaultKerning) * h;

    double startX = bounds.left;
    if (alignment == TextAlign.center) {
      startX = bounds.left + (bounds.width - totalW) * 0.5;
    } else if (alignment == TextAlign.right || alignment == TextAlign.end) {
      startX = bounds.right - totalW;
    }
    final topY = bounds.top + (bounds.height - h) * 0.5;

    canvas.save();
    if (skewX.abs() > 0.0001) {
      final cx = bounds.center.dx;
      final cy = bounds.center.dy;
      canvas.translate(cx, cy);
      canvas.skew(skewX, 0.0);
      canvas.translate(-cx, -cy);
    }

    final needLayer = gradient != null || opacity < 0.999;
    final layerBounds = Rect.fromLTWH(
      startX - glowSigma * 3 - 8,
      topY - glowSigma * 3 - 8,
      totalW + glowSigma * 6 + 16,
      h + glowSigma * 6 + 16,
    );
    if (needLayer) {
      canvas.saveLayer(
        layerBounds,
        Paint()..color = Color.fromRGBO(255, 255, 255, opacity.clamp(0.0, 1.0)),
      );
    }

    final basePaint = Paint()..filterQuality = FilterQuality.medium;
    if (tintColor != null) {
      basePaint.colorFilter = ColorFilter.mode(tintColor, BlendMode.modulate);
    }

    Paint? glowPaint;
    if (glowColor != null && glowSigma > 0.0) {
      glowPaint = Paint()
        ..filterQuality = FilterQuality.medium
        ..colorFilter = ColorFilter.mode(glowColor, BlendMode.srcATop)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, glowSigma);
    }

    void drawPass(Paint paint) {
      double cursorX = startX;
      for (int i = 0; i < text.length; i++) {
        final ch = text[i];
        final adv = _glyphAdvanceWidth(ch, fontSpec, h);

        if (ch == ' ') {
          cursorX += adv + k;
          continue;
        }

        if (ch == ',' && commaImage != null && !fontSpec.glyphs.containsKey(',')) {
          final src = fontSpec.commaSourceRect != null
              ? fontSpec.commaSourceRect!.resolveForImage(commaImage)
              : Rect.fromLTWH(
                  0,
                  0,
                  commaImage.width.toDouble(),
                  commaImage.height.toDouble(),
                );
          final dstH = h * (1.0 - fontSpec.commaVerticalOffsetRatio);
          final dst = Rect.fromLTWH(
            cursorX,
            topY + h - dstH,
            adv,
            dstH,
          );
          canvas.drawImageRect(commaImage, src, dst, paint);
          cursorX += adv + k;
          continue;
        }

        final spriteRect = fontSpec.glyphs[ch];
        if (spriteRect != null) {
          final src = spriteRect.resolveForImage(image);
          double glyphTop = topY;
          double glyphH = h;
          double glyphW = adv;
          double glyphLeft = cursorX;
          if (ch == ',') {
            glyphH = h * (1.0 - fontSpec.commaVerticalOffsetRatio);
            glyphTop = topY + h - glyphH;
          } else if (ch == '.') {
            glyphH = h * (1.0 - fontSpec.dotVerticalOffsetRatio);
            glyphTop = topY + h - glyphH;
          } else if (fontSpec.tabularDigits && src.height > 0) {
            final naturalW = h * (src.width / src.height);
            glyphW = math.min(adv, naturalW);
            glyphLeft = cursorX + (adv - glyphW) * 0.5;
          }
          final dst = Rect.fromLTWH(glyphLeft, glyphTop, glyphW, glyphH);
          canvas.drawImageRect(image, src, dst, paint);
        } else if (ch == ',' || ch == '.') {
          // Clean synthesized punctuation glyph matching the bitmap scale.
          final pPaint = Paint()
            ..color = tintColor ?? fallbackColor
            ..style = PaintingStyle.fill;
          final r = h * (ch == '.' ? 0.09 : 0.10);
          final cx = cursorX + adv * 0.5;
          final cy = topY + h * 0.84;
          canvas.drawCircle(Offset(cx, cy), r, pPaint);
          if (ch == ',') {
            final tail = Path()
              ..moveTo(cx + r * 0.5, cy)
              ..lineTo(cx - r * 0.6, cy + r * 1.9)
              ..lineTo(cx - r * 0.9, cy + r * 1.2)
              ..close();
            canvas.drawPath(tail, pPaint);
          }
        }

        cursorX += adv + k;
      }
    }

    if (glowPaint != null) {
      drawPass(glowPaint);
    }
    drawPass(basePaint);

    if (gradient != null) {
      final gradRect = Rect.fromLTWH(startX, topY, math.max(1.0, totalW), h);
      final gradPaint = Paint()
        ..blendMode = BlendMode.srcATop
        ..shader = gradient.createShader(gradRect);
      canvas.drawRect(gradRect, gradPaint);
    }

    if (needLayer) {
      canvas.restore();
    }
    canvas.restore();
  }

  static void _paintVectorFallback(
    Canvas canvas,
    Rect bounds, {
    required String text,
    required double digitHeight,
    required TextAlign alignment,
    required Color tintColor,
    required Color outlineColor,
    Color? glowColor,
    double glowSigma = 0.0,
    double opacity = 1.0,
    double skewX = 0.0,
  }) {
    final strokeStyle = TextStyle(
      fontSize: digitHeight * 0.88,
      fontWeight: FontWeight.w900,
      letterSpacing: -digitHeight * 0.03,
      fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(2.0, digitHeight * 0.11)
        ..strokeJoin = StrokeJoin.round
        ..color = outlineColor.withValues(alpha: opacity.clamp(0.0, 1.0)),
    );
    final fillStyle = TextStyle(
      fontSize: digitHeight * 0.88,
      fontWeight: FontWeight.w900,
      letterSpacing: -digitHeight * 0.03,
      fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
      color: tintColor.withValues(alpha: opacity.clamp(0.0, 1.0)),
      shadows: (glowColor != null && glowSigma > 0)
          ? <Shadow>[
              Shadow(color: glowColor, blurRadius: glowSigma * 2.0),
            ]
          : null,
    );

    final strokeTp = TextPainter(
      text: TextSpan(text: text, style: strokeStyle),
      textDirection: TextDirection.ltr,
      textAlign: alignment,
    )..layout(minWidth: 0, maxWidth: math.max(1.0, bounds.width));

    final fillTp = TextPainter(
      text: TextSpan(text: text, style: fillStyle),
      textDirection: TextDirection.ltr,
      textAlign: alignment,
    )..layout(minWidth: 0, maxWidth: math.max(1.0, bounds.width));

    double dx = bounds.left;
    if (alignment == TextAlign.center) {
      dx = bounds.left + (bounds.width - fillTp.width) * 0.5;
    } else if (alignment == TextAlign.right || alignment == TextAlign.end) {
      dx = bounds.right - fillTp.width;
    }
    final dy = bounds.top + (bounds.height - fillTp.height) * 0.5;

    canvas.save();
    if (skewX.abs() > 0.0001) {
      canvas.translate(bounds.center.dx, bounds.center.dy);
      canvas.skew(skewX, 0.0);
      canvas.translate(-bounds.center.dx, -bounds.center.dy);
    }
    strokeTp.paint(canvas, Offset(dx, dy));
    fillTp.paint(canvas, Offset(dx, dy));
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    paintText(
      canvas,
      Offset.zero & size,
      text: text,
      fontSpec: fontSpec,
      image: image,
      commaImage: commaImage,
      digitHeight: digitHeight,
      kerning: kerning,
      alignment: alignment,
      tintColor: tintColor,
      gradient: gradient,
      glowColor: glowColor,
      glowSigma: glowSigma,
      opacity: opacity,
      skewX: skewX,
      fallbackColor: fallbackColor,
      fallbackOutlineColor: fallbackOutlineColor,
    );
  }

  @override
  bool shouldRepaint(covariant ArcadeBitmapNumberPainter oldDelegate) {
    return oldDelegate.text != text ||
        oldDelegate.image != image ||
        oldDelegate.commaImage != commaImage ||
        oldDelegate.digitHeight != digitHeight ||
        oldDelegate.kerning != kerning ||
        oldDelegate.alignment != alignment ||
        oldDelegate.tintColor != tintColor ||
        oldDelegate.gradient != gradient ||
        oldDelegate.glowColor != glowColor ||
        oldDelegate.glowSigma != glowSigma ||
        oldDelegate.opacity != opacity ||
        oldDelegate.skewX != skewX ||
        oldDelegate.fontSpec != fontSpec;
  }
}

/// Renders formatted numbers (`1,009,850`, `1245`, `99`, `16.85`) directly from
/// authentic CHUNITHM sprite-sheet `ui.Image` strips (or asynchronously resolved
/// via [ArcadeTextureAtlas]), with zero Material widgets.
class ArcadeBitmapNumberText extends StatefulWidget {
  const ArcadeBitmapNumberText({
    super.key,
    required this.value,
    required this.fontSpec,
    this.image,
    this.commaImage,
    this.atlas,
    this.textureKey,
    this.embeddedContainerPath,
    this.embeddedIndex = 0,
    this.embeddedNameContains,
    this.commaEmbeddedIndex,
    this.digitHeight = 48.0,
    this.kerning,
    this.alignment = TextAlign.center,
    this.tintColor,
    this.gradient,
    this.glowColor,
    this.glowSigma = 0.0,
    this.opacity = 1.0,
    this.skewX = 0.0,
    this.fallbackColor = const Color(0xFFFFFFFF),
    this.fallbackOutlineColor = const Color(0xFF0F172A),
  });

  /// Formats an integer score with thousands separators (e.g. `1,009,850`).
  static String formatScore(int score) {
    final neg = score < 0;
    final digits = score.abs().toString();
    final buf = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        buf.write(',');
      }
      buf.write(digits[i]);
    }
    return neg ? '-${buf.toString()}' : buf.toString();
  }

  /// Convenience factory for `CHU_UI_Result_score_NUM_01_v250.dds`.
  factory ArcadeBitmapNumberText.resultScore({
    Key? key,
    required int score,
    ArcadeTextureAtlas? atlas,
    ui.Image? image,
    int colorRow = 0,
    double digitHeight = 64.0,
    TextAlign alignment = TextAlign.right,
    Color? tintColor,
    Gradient? gradient,
    Color? glowColor,
    double glowSigma = 0.0,
    double skewX = -0.06,
  }) {
    return ArcadeBitmapNumberText(
      key: key,
      value: formatScore(score),
      fontSpec: ArcadeBitmapFontSpec.resultScore(colorRow: colorRow),
      atlas: atlas,
      image: image,
      textureKey: image == null ? ArcadeAtlasPresets.resultScoreNumbers : null,
      digitHeight: digitHeight,
      alignment: alignment,
      tintColor: tintColor,
      gradient: gradient,
      glowColor: glowColor,
      glowSigma: glowSigma,
      skewX: skewX,
    );
  }

  /// Convenience factory for `CHU_UI_Time_00_v10.dds` countdown timer.
  factory ArcadeBitmapNumberText.timer({
    Key? key,
    required int seconds,
    ArcadeTextureAtlas? atlas,
    ui.Image? image,
    double digitHeight = 44.0,
    Color? tintColor,
    Color? glowColor,
    double glowSigma = 0.0,
  }) {
    final clamped = seconds.clamp(0, 99);
    return ArcadeBitmapNumberText(
      key: key,
      value: clamped.toString().padLeft(2, '0'),
      fontSpec: ArcadeBitmapFontSpec.timer(),
      atlas: atlas,
      image: image,
      textureKey: image == null ? ArcadeAtlasPresets.timerSheet : null,
      digitHeight: digitHeight,
      alignment: TextAlign.center,
      tintColor: tintColor,
      glowColor: glowColor,
      glowSigma: glowSigma,
    );
  }

  /// Convenience factory for `chu_count_combo.afb` gameplay combo counter.
  factory ArcadeBitmapNumberText.combo({
    Key? key,
    required int combo,
    ArcadeTextureAtlas? atlas,
    ui.Image? image,
    double digitHeight = 72.0,
    Color? tintColor,
    Gradient? gradient,
    Color? glowColor,
    double glowSigma = 0.0,
    double opacity = 0.85,
  }) {
    return ArcadeBitmapNumberText(
      key: key,
      value: combo.toString(),
      fontSpec: ArcadeBitmapFontSpec.gameplayCombo(),
      atlas: atlas,
      image: image,
      embeddedContainerPath:
          image == null ? ArcadeAtlasPresets.afbComboCount : null,
      embeddedIndex: 0,
      embeddedNameContains: 'number_combo',
      digitHeight: digitHeight,
      alignment: TextAlign.center,
      tintColor: tintColor,
      gradient: gradient,
      glowColor: glowColor,
      glowSigma: glowSigma,
      opacity: opacity,
    );
  }

  /// Convenience factory for `chu_count_score.afb` top-HUD gameplay score.
  factory ArcadeBitmapNumberText.hudScore({
    Key? key,
    required int score,
    ArcadeTextureAtlas? atlas,
    ui.Image? image,
    ui.Image? commaImage,
    double digitHeight = 36.0,
    TextAlign alignment = TextAlign.right,
    Color? tintColor,
    Gradient? gradient,
  }) {
    return ArcadeBitmapNumberText(
      key: key,
      value: formatScore(score),
      fontSpec: ArcadeBitmapFontSpec.gameplayScore(),
      atlas: atlas,
      image: image,
      commaImage: commaImage,
      embeddedContainerPath:
          image == null ? ArcadeAtlasPresets.afbScoreCount : null,
      embeddedIndex: 1,
      embeddedNameContains: 'number_white',
      commaEmbeddedIndex: 2,
      digitHeight: digitHeight,
      alignment: alignment,
      tintColor: tintColor,
      gradient: gradient,
    );
  }

  final String value;
  final ArcadeBitmapFontSpec fontSpec;
  final ui.Image? image;
  final ui.Image? commaImage;
  final ArcadeTextureAtlas? atlas;
  final String? textureKey;
  final String? embeddedContainerPath;
  final int embeddedIndex;
  final String? embeddedNameContains;
  final int? commaEmbeddedIndex;
  final double digitHeight;
  final double? kerning;
  final TextAlign alignment;
  final Color? tintColor;
  final Gradient? gradient;
  final Color? glowColor;
  final double glowSigma;
  final double opacity;
  final double skewX;
  final Color fallbackColor;
  final Color fallbackOutlineColor;

  @override
  State<ArcadeBitmapNumberText> createState() => _ArcadeBitmapNumberTextState();
}

class _ArcadeBitmapNumberTextState extends State<ArcadeBitmapNumberText> {
  ui.Image? _loadedImage;
  ui.Image? _loadedComma;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _resolveAssets();
  }

  @override
  void didUpdateWidget(covariant ArcadeBitmapNumberText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image ||
        oldWidget.commaImage != widget.commaImage ||
        oldWidget.textureKey != widget.textureKey ||
        oldWidget.embeddedContainerPath != widget.embeddedContainerPath ||
        oldWidget.embeddedIndex != widget.embeddedIndex ||
        oldWidget.atlas != widget.atlas) {
      _resolveAssets();
    }
  }

  void _resolveAssets() {
    if (widget.image != null) {
      _loadedImage = widget.image;
      _loadedComma = widget.commaImage;
      return;
    }

    final atlas = widget.atlas ?? ArcadeTextureAtlas.instance;
    final token = ++_loadToken;

    if (widget.textureKey != null && widget.textureKey!.isNotEmpty) {
      final cached = atlas.getCached(widget.textureKey!);
      if (cached != null) {
        _loadedImage = cached;
        return;
      }
      atlas.loadTexture(widget.textureKey!).then((img) {
        if (!mounted || token != _loadToken) return;
        if (img != null && img != _loadedImage) {
          setState(() => _loadedImage = img);
        }
      });
    } else if (widget.embeddedContainerPath != null &&
        widget.embeddedContainerPath!.isNotEmpty) {
      final container = widget.embeddedContainerPath!;
      final cached = atlas.getCached('$container#${widget.embeddedIndex}');
      if (cached != null) {
        _loadedImage = cached;
      } else {
        atlas
            .loadEmbeddedTexture(
          container,
          index: widget.embeddedIndex,
          nameContains: widget.embeddedNameContains,
        )
            .then((img) {
          if (!mounted || token != _loadToken) return;
          if (img != null && img != _loadedImage) {
            setState(() => _loadedImage = img);
          }
        });
      }

      if (widget.commaImage != null) {
        _loadedComma = widget.commaImage;
      } else if (widget.commaEmbeddedIndex != null) {
        final cachedComma =
            atlas.getCached('$container#${widget.commaEmbeddedIndex}');
        if (cachedComma != null) {
          _loadedComma = cachedComma;
        } else {
          atlas
              .loadEmbeddedTexture(
            container,
            index: widget.commaEmbeddedIndex!,
            nameContains: 'comma',
          )
              .then((img) {
            if (!mounted || token != _loadToken) return;
            if (img != null && img != _loadedComma) {
              setState(() => _loadedComma = img);
            }
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final effectiveImage = widget.image ?? _loadedImage;
    final effectiveComma = widget.commaImage ?? _loadedComma;
    final measuredW = math.max(
      1.0,
      ArcadeBitmapNumberPainter.measureWidth(
        text: widget.value,
        fontSpec: widget.fontSpec,
        digitHeight: widget.digitHeight,
        kerning: widget.kerning,
      ),
    );
    return Semantics(
      label: widget.value,
      child: SizedBox(
        width: measuredW,
        height: widget.digitHeight,
        child: CustomPaint(
          painter: ArcadeBitmapNumberPainter(
            text: widget.value,
            fontSpec: widget.fontSpec,
            image: effectiveImage,
            commaImage: effectiveComma,
            digitHeight: widget.digitHeight,
            kerning: widget.kerning,
            alignment: widget.alignment,
            tintColor: widget.tintColor,
            gradient: widget.gradient,
            glowColor: widget.glowColor,
            glowSigma: widget.glowSigma,
            opacity: widget.opacity,
            skewX: widget.skewX,
            fallbackColor: widget.fallbackColor,
            fallbackOutlineColor: widget.fallbackOutlineColor,
          ),
        ),
      ),
    );
  }
}
