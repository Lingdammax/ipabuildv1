import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'arcade_attract_uv_presets.dart';

/// Reusable bright CHUNITHM X-VERSE (`v2.50 / Mate`) animated sunlit sky &
/// geometric prism backdrop shared across Attract Title, Aime Entry, Song
/// Select, and Result screens.
///
/// Layers real DDS textures from [ArcadeTextureAtlas]:
/// - `CHU_UI_Common_BK_00_Mate.dds` (warm yellow-white sunlit sky)
/// - `CHU_UI_Common_BK_00_Mate_cloud.dds` (seamless scrolling parallax clouds)
/// - `CHU_UI_Common_BK_00_x_verse_x.dds` (subtle rotating/floating prism watermark)
/// - `CHU_UI_Common_BK_01_Mate.dds` (floating architectural prism shards)
/// - `CHU_UI_Common_BK_02_sun.dds` (additive sun lens flare)
/// - `CHU_UI_Common_BK_03_Mate_a.dds` + `CHU_UI_Common_BK_03_Mate_a_looptext.dds`
///   (angled `-16°` X-VERSE mecha accent belts in `#FFE100` / `#00C8FF` / `#FFFFFF`)
///
/// Renders zero dark `#070A14` fallback panels and zero Material widgets.
class ArcadeBrightSkyBackdrop extends StatefulWidget {
  const ArcadeBrightSkyBackdrop({
    super.key,
    this.atlas,
    this.animate = true,
    this.staticPhase = 0.0,
    this.showMechaBelts = true,
    this.showPrismWatermark = true,
    this.showSunFlare = true,
    this.cloudOpacity = 0.92,
    this.sunFlareOpacity = 0.36,
    this.child,
  });

  final ArcadeTextureAtlas? atlas;
  final bool animate;
  final double staticPhase;
  final bool showMechaBelts;
  final bool showPrismWatermark;
  final bool showSunFlare;
  final double cloudOpacity;
  final double sunFlareOpacity;
  final Widget? child;

  @override
  State<ArcadeBrightSkyBackdrop> createState() =>
      _ArcadeBrightSkyBackdropState();
}

class _ArcadeBrightSkyBackdropState extends State<ArcadeBrightSkyBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  ui.Image? _skyImg;
  ui.Image? _cloudImg;
  ui.Image? _prismImg;
  ui.Image? _sunImg;
  ui.Image? _loopTextImg;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 40),
    );
    if (widget.animate) {
      _controller.repeat();
    }
    _bindTextures();
  }

  @override
  void didUpdateWidget(covariant ArcadeBrightSkyBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.animate && _controller.isAnimating) {
      _controller.stop();
    }
    if (oldWidget.atlas != widget.atlas) {
      _bindTextures();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _bindTextures() {
    final atlas = widget.atlas ?? ArcadeTextureAtlas.instance;
    final token = ++_loadToken;

    _skyImg = atlas.getCached(ArcadeAttractUvPresets.texCommonBkMate);
    _cloudImg = atlas.getCached(ArcadeAttractUvPresets.texCommonBkCloud);
    _prismImg = atlas.getCached(ArcadeAttractUvPresets.texCommonBkXverseX);
    _sunImg = atlas.getCached(ArcadeAttractUvPresets.texCommonBkSun);
    _loopTextImg = atlas.getCached(ArcadeAttractUvPresets.texCommonBkLoopText);

    void load(String key, void Function(ui.Image?) assign) {
      if (atlas.getCached(key) != null) return;
      atlas.loadTexture(key).then((img) {
        if (!mounted || token != _loadToken || img == null) return;
        setState(() => assign(img));
      });
    }

    load(ArcadeAttractUvPresets.texCommonBkMate, (i) => _skyImg = i);
    load(ArcadeAttractUvPresets.texCommonBkCloud, (i) => _cloudImg = i);
    load(ArcadeAttractUvPresets.texCommonBkXverseX, (i) => _prismImg = i);
    load(ArcadeAttractUvPresets.texCommonBkSun, (i) => _sunImg = i);
    load(ArcadeAttractUvPresets.texCommonBkLoopText, (i) => _loopTextImg = i);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        RepaintBoundary(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final phase = widget.animate
                  ? _controller.value
                  : widget.staticPhase;
              return CustomPaint(
                painter: _BrightSkyBackdropPainter(
                  phase: phase,
                  skyImg: _skyImg,
                  cloudImg: _cloudImg,
                  prismImg: _prismImg,
                  sunImg: _sunImg,
                  loopTextImg: _loopTextImg,
                  showMechaBelts: widget.showMechaBelts,
                  showPrismWatermark: widget.showPrismWatermark,
                  showSunFlare: widget.showSunFlare,
                  cloudOpacity: widget.cloudOpacity,
                  sunFlareOpacity: widget.sunFlareOpacity,
                ),
                child: const SizedBox.expand(),
              );
            },
          ),
        ),
        if (widget.child != null) widget.child!,
      ],
    );
  }
}

class _BrightSkyBackdropPainter extends CustomPainter {
  const _BrightSkyBackdropPainter({
    required this.phase,
    required this.skyImg,
    required this.cloudImg,
    required this.prismImg,
    required this.sunImg,
    required this.loopTextImg,
    required this.showMechaBelts,
    required this.showPrismWatermark,
    required this.showSunFlare,
    required this.cloudOpacity,
    required this.sunFlareOpacity,
  });

  final double phase;
  final ui.Image? skyImg;
  final ui.Image? cloudImg;
  final ui.Image? prismImg;
  final ui.Image? sunImg;
  final ui.Image? loopTextImg;
  final bool showMechaBelts;
  final bool showPrismWatermark;
  final bool showSunFlare;
  final double cloudOpacity;
  final double sunFlareOpacity;

  static const double _slantTan = 0.2867453857588079; // tan(16°)

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final elapsedSec = phase * 40.0;
    final fullRect = Offset.zero & size;

    // 1. Instant bright warm X-VERSE sunlit sky base gradient (never dark!)
    final basePaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Color(0xFFFFDE39),
          Color(0xFFFFF3A8),
          Color(0xFFFFFAE6),
          Color(0xFFFFFFFF),
        ],
        stops: <double>[0.0, 0.34, 0.70, 1.0],
      ).createShader(fullRect);
    canvas.drawRect(fullRect, basePaint);

    // 2. Real CHU_UI_Common_BK_00_Mate.dds (BoxFit.cover edge-to-edge)
    if (skyImg != null) {
      _drawCover(canvas, skyImg!, size, Paint()..filterQuality = FilterQuality.medium);
    }

    // 3. Subtle geometric diagonal prism rays in background sky
    _paintSkyPrismRays(canvas, size, elapsedSec);

    // 4. Scrolling parallax clouds (CHU_UI_Common_BK_00_Mate_cloud.dds)
    if (cloudImg != null && cloudOpacity > 0.001) {
      _paintScrollingClouds(canvas, cloudImg!, size, elapsedSec);
    } else if (cloudOpacity > 0.001) {
      _paintFallbackClouds(canvas, size, elapsedSec);
    }

    // 5. Floating prism watermark (CHU_UI_Common_BK_00_x_verse_x.dds + shards)
    if (showPrismWatermark) {
      _paintPrismWatermark(canvas, size, elapsedSec);
    }

    // 6. Additive sun lens flare (CHU_UI_Common_BK_02_sun.dds)
    if (showSunFlare && sunFlareOpacity > 0.001) {
      _paintSunFlare(canvas, size, elapsedSec);
    }

    // 7. Angled -16° X-VERSE Mecha Accent Belts + scrolling looptext
    if (showMechaBelts) {
      _paintMechaBelts(canvas, size, elapsedSec);
    }
  }

  void _drawCover(Canvas canvas, ui.Image image, Size size, Paint paint) {
    final src = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    final fitted = applyBoxFit(BoxFit.cover, src.size, size);
    final input = Alignment.center.inscribe(fitted.source, src);
    final output = Alignment.center.inscribe(fitted.destination, Offset.zero & size);
    canvas.drawImageRect(image, input, output, paint);
  }

  void _paintSkyPrismRays(Canvas canvas, Size size, double sec) {
    canvas.save();
    final rayPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Color(0x38FFFFFF),
          Color(0x1600C8FF),
          Color(0x00FFFFFF),
        ],
      ).createShader(Offset.zero & size);

    final drift = math.sin(sec * 0.25) * size.width * 0.025;
    final slantDx = size.height * _slantTan;
    for (int i = 0; i < 4; i++) {
      final baseX = size.width * (0.14 + i * 0.24) + drift;
      final bandW = size.width * (i.isEven ? 0.075 : 0.042);
      final p = Path()
        ..moveTo(baseX, 0)
        ..lineTo(baseX + bandW, 0)
        ..lineTo(baseX + bandW - slantDx, size.height)
        ..lineTo(baseX - slantDx, size.height)
        ..close();
      canvas.drawPath(p, rayPaint);
    }
    canvas.restore();
  }

  void _paintScrollingClouds(
    Canvas canvas,
    ui.Image cloud,
    Size size,
    double sec,
  ) {
    final scaleY = size.height / cloud.height;
    final tileW = math.max(size.width, cloud.width * scaleY);
    final speedPx = (28.0 / 1920.0) * size.width;
    final offset = (sec * speedPx) % tileW;

    final src = Rect.fromLTWH(0, 0, cloud.width.toDouble(), cloud.height.toDouble());
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Color.fromRGBO(255, 255, 255, cloudOpacity.clamp(0.0, 1.0));

    final dst1 = Rect.fromLTWH(-offset, 0, tileW, size.height);
    final dst2 = Rect.fromLTWH(tileW - offset, 0, tileW, size.height);
    canvas.drawImageRect(cloud, src, dst1, paint);
    canvas.drawImageRect(cloud, src, dst2, paint);
  }

  void _paintFallbackClouds(Canvas canvas, Size size, double sec) {
    final paint = Paint()
      ..color = Color.fromRGBO(255, 255, 255, (cloudOpacity * 0.55).clamp(0.0, 1.0));
    final drift = (sec * 24.0) % (size.width + 320.0);
    for (int i = 0; i < 5; i++) {
      final cx = ((size.width * (0.18 * i + 0.1) - drift) % (size.width + 320.0)) - 120.0;
      final cy = size.height * (0.24 + (i % 3) * 0.22);
      final rx = size.width * (0.12 + (i % 2) * 0.06);
      final ry = size.height * 0.055;
      canvas.drawOval(Rect.fromCenter(center: Offset(cx, cy), width: rx * 2, height: ry * 2), paint);
    }
  }

  void _paintPrismWatermark(Canvas canvas, Size size, double sec) {
    final scale = math.min(size.width / 1920.0, size.height / 1080.0);
    final floatY = math.sin(sec * (2 * math.pi / 5.0)) * 8.0 * scale;
    final rotAngle = math.sin(sec * (2 * math.pi / 16.0)) * 0.022;
    final center = Offset(size.width * 0.5, size.height * 0.48 + floatY);

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(rotAngle);

    if (prismImg != null) {
      // Scale cleanly to span full viewport width without hard rectangular cutoff
      final targetW = math.max(size.width * 1.06, 1920.0 * scale);
      final aspect = prismImg!.height / math.max(1, prismImg!.width);
      final targetH = targetW * aspect;
      final src = Rect.fromLTWH(
        0,
        0,
        prismImg!.width.toDouble(),
        prismImg!.height.toDouble(),
      );
      final dst =
          Rect.fromCenter(center: Offset.zero, width: targetW, height: targetH);
      canvas.drawImageRect(
        prismImg!,
        src,
        dst,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = const Color(0xB8FFFFFF),
      );
    } else {
      // Crisp geometric X-VERSE diamond prism watermark fallback
      final r = 260.0 * scale;
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.5, 3.0 * scale)
        ..color = const Color(0x55FFFFFF);
      final diamond = Path()
        ..moveTo(0, -r)
        ..lineTo(r * 1.45, 0)
        ..lineTo(0, r)
        ..lineTo(-r * 1.45, 0)
        ..close();
      canvas.drawPath(diamond, stroke);
      canvas.drawLine(Offset(-r * 1.2, -r * 0.8), Offset(r * 1.2, r * 0.8), stroke);
      canvas.drawLine(Offset(r * 1.2, -r * 0.8), Offset(-r * 1.2, r * 0.8), stroke);
    }

    canvas.restore();
  }

  void _paintSunFlare(Canvas canvas, Size size, double sec) {
    final scale = math.min(size.width / 1920.0, size.height / 1080.0);
    final pulse = 0.90 + 0.10 * math.sin(sec * 1.1);
    final alpha = (sunFlareOpacity * pulse).clamp(0.0, 1.0);
    final sunCenter = Offset(size.width * 0.5, -60.0 * scale);

    if (sunImg != null) {
      final dim = 1080.0 * scale;
      final src = Rect.fromLTWH(0, 0, sunImg!.width.toDouble(), sunImg!.height.toDouble());
      final dst = Rect.fromCenter(center: sunCenter, width: dim, height: dim);
      canvas.drawImageRect(
        sunImg!,
        src,
        dst,
        Paint()
          ..blendMode = BlendMode.plus
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(255, 255, 255, alpha),
      );
    } else {
      final radius = 480.0 * scale;
      final rect = Rect.fromCircle(center: sunCenter, radius: radius);
      canvas.drawCircle(
        sunCenter,
        radius,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = RadialGradient(
            colors: <Color>[
              Color.fromRGBO(255, 255, 230, alpha),
              Color.fromRGBO(255, 225, 0, alpha * 0.45),
              const Color(0x00FFFFFF),
            ],
          ).createShader(rect),
      );
    }
  }

  void _paintMechaBelts(Canvas canvas, Size size, double sec) {
    final scale = math.min(size.width / 1920.0, size.height / 1080.0);
    final topH = (76.0 * scale).clamp(32.0, 96.0);
    final botH = (86.0 * scale).clamp(36.0, 110.0);
    final slantTop = topH * _slantTan;
    final slantBot = botH * _slantTan;

    // --- Top -16° Mecha Accent Belt (#FFE100 / #00C8FF / #FFFFFF) ---
    final topYellowPath = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * 0.62, 0)
      ..lineTo(size.width * 0.62 - slantTop, topH * 0.72)
      ..lineTo(0, topH * 0.72)
      ..close();
    canvas.drawPath(
      topYellowPath,
      Paint()..color = ArcadeXversePalette.xverseYellow,
    );

    final topCyanPath = Path()
      ..moveTo(size.width * 0.62 + 8.0 * scale, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, topH * 0.54)
      ..lineTo(size.width * 0.62 + 8.0 * scale - slantTop * 0.75, topH * 0.54)
      ..close();
    canvas.drawPath(
      topCyanPath,
      Paint()..color = ArcadeXversePalette.xverseCyan,
    );

    // Crisp white highlight bevel under top belt
    canvas.drawRect(
      Rect.fromLTWH(0, topH * 0.72, size.width, math.max(2.0, 4.0 * scale)),
      Paint()..color = ArcadeXversePalette.xverseWhite,
    );

    // --- Bottom -16° Inverse Mecha Accent Belt (#FFFFFF / #FFE100 / #00C8FF) ---
    final botTop = size.height - botH;
    final botWhitePath = Path()
      ..moveTo(0, botTop + botH * 0.24)
      ..lineTo(size.width, botTop + botH * 0.24)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      botWhitePath,
      Paint()..color = const Color(0xF0FFFFFF),
    );

    final botYellowPlate = Path()
      ..moveTo(slantBot, botTop + botH * 0.24)
      ..lineTo(size.width * 0.36 + slantBot, botTop + botH * 0.24)
      ..lineTo(size.width * 0.36, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      botYellowPlate,
      Paint()..color = ArcadeXversePalette.xverseYellow,
    );

    final botCyanAccent = Path()
      ..moveTo(size.width * 0.36 + slantBot + 8.0 * scale, botTop + botH * 0.24)
      ..lineTo(size.width * 0.44 + slantBot + 8.0 * scale, botTop + botH * 0.24)
      ..lineTo(size.width * 0.44 + 8.0 * scale, size.height)
      ..lineTo(size.width * 0.36 + 8.0 * scale, size.height)
      ..close();
    canvas.drawPath(
      botCyanAccent,
      Paint()..color = ArcadeXversePalette.xverseCyan,
    );

    // Horizontally tiled scrolling micro-tech looptext strip
    if (loopTextImg != null) {
      _paintTiledLoopText(
        canvas,
        loopTextImg!,
        y: topH * 0.72 - 15.0 * scale,
        height: (16.0 * scale).clamp(8.0, 22.0),
        canvasWidth: size.width,
        scrollPx: sec * 45.0 * scale,
      );
      _paintTiledLoopText(
        canvas,
        loopTextImg!,
        y: botTop + botH * 0.24 + 3.0 * scale,
        height: (16.0 * scale).clamp(8.0, 22.0),
        canvasWidth: size.width,
        scrollPx: -sec * 45.0 * scale,
      );
    }
  }

  void _paintTiledLoopText(
    Canvas canvas,
    ui.Image strip, {
    required double y,
    required double height,
    required double canvasWidth,
    required double scrollPx,
  }) {
    final tileW = (strip.width / math.max(1, strip.height)) * height;
    if (tileW <= 1.0) return;
    final offset = scrollPx % tileW;
    final src = Rect.fromLTWH(0, 0, strip.width.toDouble(), strip.height.toDouble());
    // Tint white-alpha micro-text to crisp translucent charcoal so it flows
    // seamlessly across yellow, cyan, and white belt zones without clipping.
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..colorFilter = const ColorFilter.mode(
        Color(0x66182030),
        BlendMode.srcIn,
      );

    for (double x = -tileW + offset; x < canvasWidth + tileW; x += tileW) {
      canvas.drawImageRect(strip, src, Rect.fromLTWH(x, y, tileW, height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BrightSkyBackdropPainter oldDelegate) {
    return oldDelegate.phase != phase ||
        oldDelegate.skyImg != skyImg ||
        oldDelegate.cloudImg != cloudImg ||
        oldDelegate.prismImg != prismImg ||
        oldDelegate.sunImg != sunImg ||
        oldDelegate.loopTextImg != loopTextImg ||
        oldDelegate.showMechaBelts != showMechaBelts ||
        oldDelegate.showPrismWatermark != showPrismWatermark ||
        oldDelegate.showSunFlare != showSunFlare ||
        oldDelegate.cloudOpacity != cloudOpacity ||
        oldDelegate.sunFlareOpacity != sunFlareOpacity;
  }
}

/// Scales a canonical `1920x1080` arcade layout uniformly into any viewport
/// (`16:9`, `19.5:9`, `4:3`, or compact test windows) without scrolling or clipping.
class Arcade1080pCanvas extends StatelessWidget {
  const Arcade1080pCanvas({
    super.key,
    required this.child,
    this.designWidth = 1920.0,
    this.designHeight = 1080.0,
    this.alignment = Alignment.center,
  });

  final Widget child;
  final double designWidth;
  final double designHeight;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
          return SizedBox(width: designWidth, height: designHeight, child: child);
        }
        return FittedBox(
          fit: BoxFit.contain,
          alignment: alignment,
          child: SizedBox(
            width: designWidth,
            height: designHeight,
            child: child,
          ),
        );
      },
    );
  }
}
