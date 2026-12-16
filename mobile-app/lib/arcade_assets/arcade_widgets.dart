import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'arcade_dds_extractor.dart';
import 'arcade_texture_atlas.dart';

/// CHUNITHM X-VERSE bright arcade palette constants (zero dark `#070A14` SaaS panels).
class ArcadeXversePalette {
  ArcadeXversePalette._();

  static const Color xverseYellow = Color(0xFFFFE100);
  static const Color xverseGold = Color(0xFFFFB800);
  static const Color xverseCyan = Color(0xFF00C8FF);
  static const Color xverseSky = Color(0xFF38BDF8);
  static const Color xverseWhite = Color(0xFFFFFFFF);
  static const Color xverseOffWhite = Color(0xFFF4F8FF);
  static const Color xverseSilver = Color(0xFFDCE6F5);
  static const Color xverseInk = Color(0xFF0F1B33);
  static const Color xverseNavyOutline = Color(0xFF13264D);
  static const Color xverseMagenta = Color(0xFFFF2E88);
  static const Color xverseLime = Color(0xFF22E58B);
}

/// Draws a GPU [ui.Image] (or sub-rect UV crop [ArcadeSpriteRect]) with
/// [BoxFit], optional tint + [BlendMode], opacity, flip, and slant/skew.
///
/// Can receive an already-loaded [image] OR resolve asynchronously from
/// [ArcadeTextureAtlas] via [textureKey] / [embeddedContainerPath].
class ArcadeSprite extends StatefulWidget {
  const ArcadeSprite({
    super.key,
    this.image,
    this.atlas,
    this.textureKey,
    this.embeddedContainerPath,
    this.embeddedIndex = 0,
    this.embeddedNameContains,
    this.crop,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.tint,
    this.tintBlendMode = BlendMode.modulate,
    this.blendMode = BlendMode.srcOver,
    this.opacity = 1.0,
    this.flipX = false,
    this.flipY = false,
    this.skewX = 0.0,
    this.skewY = 0.0,
    this.filterQuality = FilterQuality.medium,
    this.fallback,
  });

  final ui.Image? image;
  final ArcadeTextureAtlas? atlas;
  final String? textureKey;
  final String? embeddedContainerPath;
  final int embeddedIndex;
  final String? embeddedNameContains;
  final ArcadeSpriteRect? crop;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Alignment alignment;
  final Color? tint;
  final BlendMode tintBlendMode;
  final BlendMode blendMode;
  final double opacity;
  final bool flipX;
  final bool flipY;
  final double skewX;
  final double skewY;
  final FilterQuality filterQuality;
  final Widget? fallback;

  @override
  State<ArcadeSprite> createState() => _ArcadeSpriteState();
}

class _ArcadeSpriteState extends State<ArcadeSprite> {
  ui.Image? _resolved;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _loadIfNeeded();
  }

  @override
  void didUpdateWidget(covariant ArcadeSprite oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image ||
        oldWidget.textureKey != widget.textureKey ||
        oldWidget.embeddedContainerPath != widget.embeddedContainerPath ||
        oldWidget.embeddedIndex != widget.embeddedIndex ||
        oldWidget.embeddedNameContains != widget.embeddedNameContains ||
        oldWidget.atlas != widget.atlas) {
      _loadIfNeeded();
    }
  }

  void _loadIfNeeded() {
    if (widget.image != null) {
      _resolved = widget.image;
      return;
    }
    final atlas = widget.atlas ?? ArcadeTextureAtlas.instance;
    final token = ++_token;

    if (widget.textureKey != null && widget.textureKey!.isNotEmpty) {
      final cached = atlas.getCached(widget.textureKey!);
      if (cached != null) {
        _resolved = cached;
        return;
      }
      atlas.loadTexture(widget.textureKey!).then((img) {
        if (!mounted || token != _token) return;
        if (img != _resolved) setState(() => _resolved = img);
      });
    } else if (widget.embeddedContainerPath != null &&
        widget.embeddedContainerPath!.isNotEmpty) {
      final path = widget.embeddedContainerPath!;
      final cached = atlas.getCached('$path#${widget.embeddedIndex}');
      if (cached != null) {
        _resolved = cached;
        return;
      }
      atlas
          .loadEmbeddedTexture(
        path,
        index: widget.embeddedIndex,
        nameContains: widget.embeddedNameContains,
      )
          .then((img) {
        if (!mounted || token != _token) return;
        if (img != _resolved) setState(() => _resolved = img);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final img = widget.image ?? _resolved;
    if (img == null) {
      if (widget.fallback != null) {
        return SizedBox(
          width: widget.width,
          height: widget.height,
          child: widget.fallback,
        );
      }
      return SizedBox(width: widget.width, height: widget.height);
    }

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: CustomPaint(
        painter: _ArcadeSpritePainter(
          image: img,
          crop: widget.crop,
          fit: widget.fit,
          alignment: widget.alignment,
          tint: widget.tint,
          tintBlendMode: widget.tintBlendMode,
          blendMode: widget.blendMode,
          opacity: widget.opacity,
          flipX: widget.flipX,
          flipY: widget.flipY,
          skewX: widget.skewX,
          skewY: widget.skewY,
          filterQuality: widget.filterQuality,
        ),
      ),
    );
  }
}

class _ArcadeSpritePainter extends CustomPainter {
  const _ArcadeSpritePainter({
    required this.image,
    required this.crop,
    required this.fit,
    required this.alignment,
    required this.tint,
    required this.tintBlendMode,
    required this.blendMode,
    required this.opacity,
    required this.flipX,
    required this.flipY,
    required this.skewX,
    required this.skewY,
    required this.filterQuality,
  });

  final ui.Image image;
  final ArcadeSpriteRect? crop;
  final BoxFit fit;
  final Alignment alignment;
  final Color? tint;
  final BlendMode tintBlendMode;
  final BlendMode blendMode;
  final double opacity;
  final bool flipX;
  final bool flipY;
  final double skewX;
  final double skewY;
  final FilterQuality filterQuality;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || opacity <= 0.001) return;

    final src = crop != null
        ? crop!.resolveForImage(image)
        : Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    if (src.isEmpty) return;

    final fitted = applyBoxFit(fit, src.size, size);
    final inputSubrect = alignment.inscribe(fitted.source, src);
    final outputSubrect = alignment.inscribe(fitted.destination, Offset.zero & size);

    canvas.save();
    if (flipX || flipY || skewX.abs() > 0.0001 || skewY.abs() > 0.0001) {
      final cx = size.width * 0.5;
      final cy = size.height * 0.5;
      canvas.translate(cx, cy);
      if (skewX.abs() > 0.0001 || skewY.abs() > 0.0001) {
        canvas.skew(skewX, skewY);
      }
      if (flipX || flipY) {
        canvas.scale(flipX ? -1.0 : 1.0, flipY ? -1.0 : 1.0);
      }
      canvas.translate(-cx, -cy);
    }

    final paint = Paint()
      ..filterQuality = filterQuality
      ..blendMode = blendMode
      ..color = Color.fromRGBO(255, 255, 255, opacity.clamp(0.0, 1.0));
    if (tint != null) {
      paint.colorFilter = ColorFilter.mode(tint!, tintBlendMode);
    }

    canvas.drawImageRect(image, inputSubrect, outputSubrect, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ArcadeSpritePainter oldDelegate) {
    return oldDelegate.image != image ||
        oldDelegate.crop != crop ||
        oldDelegate.fit != fit ||
        oldDelegate.alignment != alignment ||
        oldDelegate.tint != tint ||
        oldDelegate.tintBlendMode != tintBlendMode ||
        oldDelegate.blendMode != blendMode ||
        oldDelegate.opacity != opacity ||
        oldDelegate.flipX != flipX ||
        oldDelegate.flipY != flipY ||
        oldDelegate.skewX != skewX ||
        oldDelegate.skewY != skewY ||
        oldDelegate.filterQuality != filterQuality;
  }
}

/// Renders a 9-slice stretched arcade UI frame from a GPU [ui.Image] + optional
/// [sourceRect] crop + [centerSlice] insets.
class ArcadeNineSlice extends StatelessWidget {
  const ArcadeNineSlice({
    super.key,
    required this.image,
    required this.centerSlice,
    this.sourceRect,
    this.width,
    this.height,
    this.padding,
    this.tint,
    this.opacity = 1.0,
    this.filterQuality = FilterQuality.medium,
    this.child,
  });

  final ui.Image? image;
  final Rect? sourceRect;
  final EdgeInsets centerSlice;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final Color? tint;
  final double opacity;
  final FilterQuality filterQuality;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final content = padding != null && child != null
        ? Padding(padding: padding!, child: child)
        : child;
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _ArcadeNineSlicePainter(
          image: image,
          sourceRect: sourceRect,
          centerSlice: centerSlice,
          tint: tint,
          opacity: opacity,
          filterQuality: filterQuality,
        ),
        child: content,
      ),
    );
  }
}

class _ArcadeNineSlicePainter extends CustomPainter {
  const _ArcadeNineSlicePainter({
    required this.image,
    required this.sourceRect,
    required this.centerSlice,
    required this.tint,
    required this.opacity,
    required this.filterQuality,
  });

  final ui.Image? image;
  final Rect? sourceRect;
  final EdgeInsets centerSlice;
  final Color? tint;
  final double opacity;
  final FilterQuality filterQuality;

  @override
  void paint(Canvas canvas, Size size) {
    final img = image;
    if (img == null || size.isEmpty || opacity <= 0.001) return;

    final src = sourceRect ??
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
    if (src.isEmpty) return;

    final sl = centerSlice.left.clamp(0.0, src.width * 0.49);
    final sr = centerSlice.right.clamp(0.0, src.width * 0.49);
    final st = centerSlice.top.clamp(0.0, src.height * 0.49);
    final sb = centerSlice.bottom.clamp(0.0, src.height * 0.49);

    final dl = math.min(sl, size.width * 0.5);
    final dr = math.min(sr, size.width * 0.5);
    final dt = math.min(st, size.height * 0.5);
    final db = math.min(sb, size.height * 0.5);

    final sx = <double>[src.left, src.left + sl, src.right - sr, src.right];
    final sy = <double>[src.top, src.top + st, src.bottom - sb, src.bottom];
    final dx = <double>[0.0, dl, size.width - dr, size.width];
    final dy = <double>[0.0, dt, size.height - db, size.height];

    final paint = Paint()
      ..filterQuality = filterQuality
      ..color = Color.fromRGBO(255, 255, 255, opacity.clamp(0.0, 1.0));
    if (tint != null) {
      paint.colorFilter = ColorFilter.mode(tint!, BlendMode.modulate);
    }

    for (int row = 0; row < 3; row++) {
      for (int col = 0; col < 3; col++) {
        final sRect = Rect.fromLTRB(sx[col], sy[row], sx[col + 1], sy[row + 1]);
        final dRect = Rect.fromLTRB(dx[col], dy[row], dx[col + 1], dy[row + 1]);
        if (!sRect.isEmpty && !dRect.isEmpty) {
          canvas.drawImageRect(img, sRect, dRect, paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ArcadeNineSlicePainter oldDelegate) {
    return oldDelegate.image != image ||
        oldDelegate.sourceRect != sourceRect ||
        oldDelegate.centerSlice != centerSlice ||
        oldDelegate.tint != tint ||
        oldDelegate.opacity != opacity ||
        oldDelegate.filterQuality != filterQuality;
  }
}

/// Bright CHUNITHM X-VERSE slanted mecha plate with chamfered corners,
/// crisp glossy highlight, metallic border, and optional side accent bar.
/// Zero Material widgets.
class ArcadeSlantedPlate extends StatelessWidget {
  const ArcadeSlantedPlate({
    super.key,
    required this.child,
    this.skewOffset = 14.0,
    this.chamfer = 8.0,
    this.backgroundColor = ArcadeXversePalette.xverseWhite,
    this.gradient,
    this.borderColor = ArcadeXversePalette.xverseCyan,
    this.accentColor = ArcadeXversePalette.xverseYellow,
    this.accentWidth = 6.0,
    this.borderWidth = 2.5,
    this.showGloss = true,
    this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
    this.width,
    this.height,
    this.shadowColor = const Color(0x380F1B33),
  });

  final Widget child;
  final double skewOffset;
  final double chamfer;
  final Color backgroundColor;
  final Gradient? gradient;
  final Color borderColor;
  final Color? accentColor;
  final double accentWidth;
  final double borderWidth;
  final bool showGloss;
  final EdgeInsetsGeometry padding;
  final double? width;
  final double? height;
  final Color shadowColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _ArcadeSlantedPlatePainter(
          skewOffset: skewOffset,
          chamfer: chamfer,
          backgroundColor: backgroundColor,
          gradient: gradient,
          borderColor: borderColor,
          accentColor: accentColor,
          accentWidth: accentWidth,
          borderWidth: borderWidth,
          showGloss: showGloss,
          shadowColor: shadowColor,
        ),
        child: Padding(
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

class _ArcadeSlantedPlatePainter extends CustomPainter {
  const _ArcadeSlantedPlatePainter({
    required this.skewOffset,
    required this.chamfer,
    required this.backgroundColor,
    required this.gradient,
    required this.borderColor,
    required this.accentColor,
    required this.accentWidth,
    required this.borderWidth,
    required this.showGloss,
    required this.shadowColor,
  });

  final double skewOffset;
  final double chamfer;
  final Color backgroundColor;
  final Gradient? gradient;
  final Color borderColor;
  final Color? accentColor;
  final double accentWidth;
  final double borderWidth;
  final bool showGloss;
  final Color shadowColor;

  Path _buildPath(Size size) {
    final s = skewOffset.clamp(0.0, size.width * 0.25).toDouble();
    final c = chamfer.clamp(0.0, math.min(size.height * 0.35, size.width * 0.2)).toDouble();
    return Path()
      ..moveTo(s + c, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width - s, size.height - c)
      ..lineTo(size.width - s - c, size.height)
      ..lineTo(0, size.height)
      ..lineTo(s, c)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final path = _buildPath(size);

    // Subtle crisp arcade offset shadow
    if (shadowColor.a > 0) {
      canvas.save();
      canvas.translate(3.0, 4.0);
      canvas.drawPath(
        path,
        Paint()
          ..color = shadowColor
          ..style = PaintingStyle.fill,
      );
      canvas.restore();
    }

    // Main fill
    final fillPaint = Paint()..style = PaintingStyle.fill;
    if (gradient != null) {
      fillPaint.shader = gradient!.createShader(Offset.zero & size);
    } else {
      fillPaint.color = backgroundColor;
    }
    canvas.drawPath(path, fillPaint);

    // Clip inner details (gloss & left mecha accent stripe)
    canvas.save();
    canvas.clipPath(path);

    if (showGloss) {
      final glossRect = Rect.fromLTWH(0, 0, size.width, size.height * 0.44);
      final glossPaint = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0x55FFFFFF), Color(0x00FFFFFF)],
        ).createShader(glossRect);
      canvas.drawRect(glossRect, glossPaint);
    }

    if (accentColor != null && accentWidth > 0) {
      final s = skewOffset.clamp(0.0, size.width * 0.25);
      final stripe = Path()
        ..moveTo(s, 0)
        ..lineTo(s + accentWidth, 0)
        ..lineTo(accentWidth, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(
        stripe,
        Paint()
          ..color = accentColor!
          ..style = PaintingStyle.fill,
      );
    }
    canvas.restore();

    // Outer mecha border
    if (borderWidth > 0) {
      canvas.drawPath(
        path,
        Paint()
          ..color = borderColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = borderWidth
          ..strokeJoin = StrokeJoin.miter,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ArcadeSlantedPlatePainter oldDelegate) {
    return oldDelegate.skewOffset != skewOffset ||
        oldDelegate.chamfer != chamfer ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.gradient != gradient ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.accentWidth != accentWidth ||
        oldDelegate.borderWidth != borderWidth ||
        oldDelegate.showGloss != showGloss ||
        oldDelegate.shadowColor != shadowColor;
  }
}

/// Slanted CHUNITHM X-VERSE parallelogram ribbon / header bar with optional
/// diagonal hazard/chevron stripes.
class ArcadeParallelogramStrip extends StatelessWidget {
  const ArcadeParallelogramStrip({
    super.key,
    required this.child,
    this.skewOffset = 18.0,
    this.color = ArcadeXversePalette.xverseYellow,
    this.gradient,
    this.stripeColor = const Color(0x28FFFFFF),
    this.borderColor = ArcadeXversePalette.xverseNavyOutline,
    this.borderWidth = 2.0,
    this.showStripes = true,
    this.padding = const EdgeInsets.symmetric(horizontal: 22, vertical: 6),
    this.height,
    this.width,
  });

  final Widget child;
  final double skewOffset;
  final Color color;
  final Gradient? gradient;
  final Color stripeColor;
  final Color? borderColor;
  final double borderWidth;
  final bool showStripes;
  final EdgeInsetsGeometry padding;
  final double? height;
  final double? width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _ArcadeParallelogramStripPainter(
          skewOffset: skewOffset,
          color: color,
          gradient: gradient,
          stripeColor: stripeColor,
          borderColor: borderColor,
          borderWidth: borderWidth,
          showStripes: showStripes,
        ),
        child: Padding(
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

class _ArcadeParallelogramStripPainter extends CustomPainter {
  const _ArcadeParallelogramStripPainter({
    required this.skewOffset,
    required this.color,
    required this.gradient,
    required this.stripeColor,
    required this.borderColor,
    required this.borderWidth,
    required this.showStripes,
  });

  final double skewOffset;
  final Color color;
  final Gradient? gradient;
  final Color stripeColor;
  final Color? borderColor;
  final double borderWidth;
  final bool showStripes;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final s = skewOffset.clamp(0.0, size.width * 0.35);
    final path = Path()
      ..moveTo(s, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width - s, size.height)
      ..lineTo(0, size.height)
      ..close();

    final fillPaint = Paint()..style = PaintingStyle.fill;
    if (gradient != null) {
      fillPaint.shader = gradient!.createShader(Offset.zero & size);
    } else {
      fillPaint.color = color;
    }
    canvas.drawPath(path, fillPaint);

    if (showStripes && stripeColor.a > 0) {
      canvas.save();
      canvas.clipPath(path);
      final stripePaint = Paint()
        ..color = stripeColor
        ..style = PaintingStyle.fill;
      const spacing = 26.0;
      const stripeW = 10.0;
      for (double x = -size.height; x < size.width + size.height; x += spacing) {
        final sp = Path()
          ..moveTo(x + s, 0)
          ..lineTo(x + s + stripeW, 0)
          ..lineTo(x + stripeW, size.height)
          ..lineTo(x, size.height)
          ..close();
        canvas.drawPath(sp, stripePaint);
      }
      canvas.restore();
    }

    if (borderColor != null && borderWidth > 0) {
      canvas.drawPath(
        path,
        Paint()
          ..color = borderColor!
          ..style = PaintingStyle.stroke
          ..strokeWidth = borderWidth,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ArcadeParallelogramStripPainter oldDelegate) {
    return oldDelegate.skewOffset != skewOffset ||
        oldDelegate.color != color ||
        oldDelegate.gradient != gradient ||
        oldDelegate.stripeColor != stripeColor ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.borderWidth != borderWidth ||
        oldDelegate.showStripes != showStripes;
  }
}

/// Tactile CHUNITHM arcade button with spring-down compression, bright X-VERSE
/// bevel geometry, hover highlight, and keyboard/tap support — zero Material
/// `ElevatedButton` / `InkWell`.
class ArcadeTactileButton extends StatefulWidget {
  const ArcadeTactileButton({
    super.key,
    required this.child,
    this.onPressed,
    this.primaryColor = ArcadeXversePalette.xverseYellow,
    this.secondaryColor = ArcadeXversePalette.xverseGold,
    this.borderColor = ArcadeXversePalette.xverseNavyOutline,
    this.glowColor = ArcadeXversePalette.xverseCyan,
    this.skewOffset = 12.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
    this.width,
    this.height,
    this.enabled = true,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final Color primaryColor;
  final Color secondaryColor;
  final Color borderColor;
  final Color glowColor;
  final double skewOffset;
  final EdgeInsetsGeometry padding;
  final double? width;
  final double? height;
  final bool enabled;
  final String? semanticLabel;

  @override
  State<ArcadeTactileButton> createState() => _ArcadeTactileButtonState();
}

class _ArcadeTactileButtonState extends State<ArcadeTactileButton> {
  bool _pressed = false;
  bool _hovered = false;

  bool get _interactive => widget.enabled && widget.onPressed != null;

  @override
  Widget build(BuildContext context) {
    final scale = _pressed ? 0.95 : (_hovered ? 1.02 : 1.0);
    final bgGradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: _interactive
          ? <Color>[
              _hovered
                  ? Color.lerp(widget.primaryColor, ArcadeXversePalette.xverseWhite, 0.18)!
                  : widget.primaryColor,
              widget.secondaryColor,
            ]
          : const <Color>[Color(0xFFCBD5E1), Color(0xFF94A3B8)],
    );

    return Semantics(
      button: true,
      enabled: _interactive,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        enabled: _interactive,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPressed?.call();
              return null;
            },
          ),
        },
        onShowHoverHighlight: (h) {
          if (_hovered != h) setState(() => _hovered = h);
        },
        child: MouseRegion(
          cursor: _interactive
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: _interactive ? (_) => setState(() => _pressed = true) : null,
            onTapUp: _interactive
                ? (_) {
                    setState(() => _pressed = false);
                    widget.onPressed?.call();
                  }
                : null,
            onTapCancel:
                _interactive ? () => setState(() => _pressed = false) : null,
            child: AnimatedScale(
              scale: scale,
              duration: const Duration(milliseconds: 70),
              curve: Curves.easeOutCubic,
              child: ArcadeSlantedPlate(
                width: widget.width,
                height: widget.height,
                skewOffset: widget.skewOffset,
                gradient: bgGradient,
                borderColor: _hovered && _interactive
                    ? widget.glowColor
                    : widget.borderColor,
                accentColor: _interactive ? ArcadeXversePalette.xverseWhite : null,
                accentWidth: 5.0,
                borderWidth: 2.5,
                padding: widget.padding,
                shadowColor: _pressed
                    ? const Color(0x180F1B33)
                    : const Color(0x440F1B33),
                child: DefaultTextStyle.merge(
                  style: const TextStyle(
                    color: ArcadeXversePalette.xverseInk,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
                  ),
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Crisp arcade heavy-outline text (thick stroke underneath + solid or gradient
/// foreground fill + optional drop shadow). Zero Material widgets.
class ArcadeOutlinedText extends StatelessWidget {
  const ArcadeOutlinedText(
    this.text, {
    super.key,
    this.fontSize = 20.0,
    this.fontWeight = FontWeight.w900,
    this.fillColor = ArcadeXversePalette.xverseWhite,
    this.fillGradient,
    this.outlineColor = ArcadeXversePalette.xverseNavyOutline,
    this.outlineWidth = 4.0,
    this.letterSpacing = 0.4,
    this.fontStyle = FontStyle.normal,
    this.textAlign = TextAlign.left,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.shadows,
    this.fontFamily,
  });

  final String text;
  final double fontSize;
  final FontWeight fontWeight;
  final Color fillColor;
  final Gradient? fillGradient;
  final Color outlineColor;
  final double outlineWidth;
  final double letterSpacing;
  final FontStyle fontStyle;
  final TextAlign textAlign;
  final int? maxLines;
  final TextOverflow overflow;
  final List<Shadow>? shadows;
  final String? fontFamily;

  @override
  Widget build(BuildContext context) {
    final baseStyle = TextStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
      fontStyle: fontStyle,
      fontFamily: fontFamily,
      height: 1.12,
    );

    final fillText = Text(
      text,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      style: baseStyle.copyWith(
        color: fillGradient == null ? fillColor : ArcadeXversePalette.xverseWhite,
        shadows: shadows,
      ),
    );

    return Stack(
      alignment: switch (textAlign) {
        TextAlign.center => Alignment.center,
        TextAlign.right || TextAlign.end => Alignment.centerRight,
        _ => Alignment.centerLeft,
      },
      children: <Widget>[
        if (outlineWidth > 0)
          Text(
            text,
            textAlign: textAlign,
            maxLines: maxLines,
            overflow: overflow,
            style: baseStyle.copyWith(
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = outlineWidth
                ..strokeJoin = StrokeJoin.round
                ..color = outlineColor,
            ),
          ),
        if (fillGradient != null)
          ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (bounds) => fillGradient!.createShader(bounds),
            child: fillText,
          )
        else
          fillText,
      ],
    );
  }
}
