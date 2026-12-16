import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import 'result_atlas_specs.dart';

/// Bright sunlit CHUNITHM X-VERSE (`Mate`) sky backdrop for Screen 6:
/// - Base sunlit yellow-to-white sky (`CHU_UI_Common_BK_00_Mate.dds`)
/// - Seamlessly scrolling white clouds (`CHU_UI_Common_BK_00_Mate_cloud.dds`)
/// - Floating X-VERSE prism plate (`CHU_UI_Common_BK_00_x_verse_x.dds`)
/// - Additive sun flare (`CHU_UI_Common_BK_02_sun.dds`) & sunbeams
///   (`CHU_UI_effect_04_v16.dds`)
/// - Diagonal `#FFE100` / `#00C8FF` / `#FFFFFF` mecha light rays & prism accents
///
/// Pure `widgets.dart` — ZERO Material widgets, ZERO `#070A14` dark backdrops.
class ArcadeResultBackdrop extends StatelessWidget {
  const ArcadeResultBackdrop({
    super.key,
    required this.atlas,
    required this.loopPhase,
    this.isCleared = true,
  });

  final ArcadeTextureAtlas atlas;

  /// Continuous `[0.0 .. 1.0)` phase driving cloud parallax, prism breathing,
  /// and sunbeam shimmer (or fixed `0.25` when animations are paused/skipped).
  final double loopPhase;
  final bool isCleared;

  @override
  Widget build(BuildContext context) {
    final bgMate = atlas.getCached(ResultAtlasSpecs.commonBgMate);
    final bgCloud = atlas.getCached(ResultAtlasSpecs.commonBgMateCloud);
    final bgXverse = atlas.getCached(ResultAtlasSpecs.commonBgXverse);
    final bgSun = atlas.getCached(ResultAtlasSpecs.commonBgSun);
    final sunbeamImg = atlas.getCached(ResultAtlasSpecs.resultSunbeams);
    final result00Img = atlas.getCached(ResultAtlasSpecs.resultFrame00);

    return RepaintBoundary(
      child: CustomPaint(
        key: const Key('arcade_result_sky_backdrop'),
        painter: _ArcadeResultBackdropPainter(
          bgMate: bgMate,
          bgCloud: bgCloud,
          bgXverse: bgXverse,
          bgSun: bgSun,
          sunbeamImg: sunbeamImg,
          result00Img: result00Img,
          loopPhase: loopPhase,
          isCleared: isCleared,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _ArcadeResultBackdropPainter extends CustomPainter {
  const _ArcadeResultBackdropPainter({
    required this.bgMate,
    required this.bgCloud,
    required this.bgXverse,
    required this.bgSun,
    required this.sunbeamImg,
    required this.result00Img,
    required this.loopPhase,
    required this.isCleared,
  });

  final ui.Image? bgMate;
  final ui.Image? bgCloud;
  final ui.Image? bgXverse;
  final ui.Image? bgSun;
  final ui.Image? sunbeamImg;
  final ui.Image? result00Img;
  final double loopPhase;
  final bool isCleared;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final fullRect = Offset.zero & size;

    // 1. Radiant daytime sunlit X-VERSE yellow/cream/sky gradient base (always
    // bright even before DDS decodes, zero dark navy!).
    final skyGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: isCleared
          ? const <Color>[
              Color(0xFFFFE53B),
              Color(0xFFFFF6B8),
              Color(0xFFFFFFFF),
              Color(0xFFDDF5FF),
            ]
          : const <Color>[
              Color(0xFFD8ECFF),
              Color(0xFFF0F7FF),
              Color(0xFFFFFFFF),
              Color(0xFFE6EEFA),
            ],
      stops: const <double>[0.0, 0.36, 0.72, 1.0],
    );
    canvas.drawRect(
      fullRect,
      Paint()..shader = skyGradient.createShader(fullRect),
    );

    // 2. Authentic CHU_UI_Common_BK_00_Mate.dds cover backdrop.
    if (bgMate != null) {
      _drawCoverImage(
        canvas,
        bgMate!,
        fullRect,
        opacity: isCleared ? 0.96 : 0.68,
      );
    }

    // 3. Seamless horizontally scrolling white cloud layer
    // (CHU_UI_Common_BK_00_Mate_cloud.dds).
    if (bgCloud != null) {
      final src = Rect.fromLTWH(
        0,
        0,
        bgCloud!.width.toDouble(),
        bgCloud!.height.toDouble(),
      );
      final shift = -(loopPhase * size.width) % size.width;
      final cloudPaint = Paint()
        ..filterQuality = FilterQuality.medium
        ..color = const Color.fromRGBO(255, 255, 255, 0.90);
      canvas.drawImageRect(
        bgCloud!,
        src,
        Rect.fromLTWH(shift, 0, size.width, size.height),
        cloudPaint,
      );
      canvas.drawImageRect(
        bgCloud!,
        src,
        Rect.fromLTWH(shift + size.width, 0, size.width, size.height),
        cloudPaint,
      );
    }

    // 4. Diagonal X-VERSE mecha light rays (#FFE100 / #00C8FF / #FFFFFF).
    _paintMechaLightRays(canvas, size);

    // 5. Floating X-VERSE geometric sky prism plate (CHU_UI_Common_BK_00_x_verse_x.dds).
    if (bgXverse != null) {
      final floatDy = math.sin(loopPhase * math.pi * 2.0) * (size.height * 0.008);
      final targetW = size.width * 0.78;
      final targetH = targetW * (bgXverse!.height / bgXverse!.width);
      final dst = Rect.fromCenter(
        center: Offset(size.width * 0.54, size.height * 0.46 + floatDy),
        width: targetW,
        height: targetH,
      );
      canvas.drawImageRect(
        bgXverse!,
        Rect.fromLTWH(
          0,
          0,
          bgXverse!.width.toDouble(),
          bgXverse!.height.toDouble(),
        ),
        dst,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = const Color.fromRGBO(255, 255, 255, 0.48),
      );
    }

    // 6. Result prism burst backdrop accent (CHU_UI_Result_00_v16.dds).
    if (result00Img != null) {
      final src = ResultAtlasSpecs.resultPrismBackdropCrop
          .resolveForImage(result00Img!);
      final dst = Rect.fromLTWH(
        size.width * 0.28,
        size.height * 0.14,
        size.width * 0.66,
        size.height * 0.50,
      );
      canvas.drawImageRect(
        result00Img!,
        src,
        dst,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..blendMode = BlendMode.plus
          ..color = const Color.fromRGBO(255, 255, 255, 0.22),
      );
    }

    // 7. Vertical sunlit light shafts (CHU_UI_effect_04_v16.dds).
    if (sunbeamImg != null) {
      final src = ResultAtlasSpecs.sunbeamShaftCrop.resolveForImage(sunbeamImg!);
      final shaftPaint = Paint()
        ..filterQuality = FilterQuality.medium
        ..blendMode = BlendMode.plus
        ..color = const Color.fromRGBO(255, 255, 255, 0.28);
      final drift = math.sin(loopPhase * math.pi * 2.0) * (size.width * 0.02);
      for (int i = 0; i < 4; i++) {
        final x = size.width * (0.08 + i * 0.26) + drift * (i.isEven ? 1 : -1);
        final w = size.width * 0.18;
        canvas.save();
        canvas.translate(x, 0);
        canvas.skew(-0.22, 0.0);
        canvas.drawImageRect(
          sunbeamImg!,
          src,
          Rect.fromLTWH(0, -size.height * 0.05, w, size.height * 0.92),
          shaftPaint,
        );
        canvas.restore();
      }
    }

    // 8. Additive overhead sun lens flare (CHU_UI_Common_BK_02_sun.dds).
    if (bgSun != null) {
      final flareSize = math.min(size.width, size.height) * 0.85;
      final dst = Rect.fromCenter(
        center: Offset(size.width * 0.50, -size.height * 0.08),
        width: flareSize,
        height: flareSize,
      );
      canvas.drawImageRect(
        bgSun!,
        Rect.fromLTWH(0, 0, bgSun!.width.toDouble(), bgSun!.height.toDouble()),
        dst,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..blendMode = BlendMode.plus
          ..color = const Color.fromRGBO(255, 255, 255, 0.34),
      );
    }

    // 9. Crisp top & bottom slanted X-VERSE structural mecha trim bands.
    _paintStructuralBelts(canvas, size);
  }

  void _paintMechaLightRays(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final drift = (loopPhase * 0.08) * w;

    void drawRay({
      required double xTop,
      required double width,
      required Color color,
    }) {
      final slant = h * 0.30;
      final path = Path()
        ..moveTo(xTop, 0)
        ..lineTo(xTop + width, 0)
        ..lineTo(xTop + width - slant, h)
        ..lineTo(xTop - slant, h)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.fill
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              color,
              color.withValues(alpha: color.a * 0.25),
              color.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromLTWH(0, 0, w, h)),
      );
    }

    drawRay(
      xTop: w * 0.14 + drift * 0.3,
      width: w * 0.085,
      color: const Color(0x55FFFFFF),
    );
    drawRay(
      xTop: w * 0.31 - drift * 0.2,
      width: w * 0.055,
      color: const Color(0x44FFE100),
    );
    drawRay(
      xTop: w * 0.56 + drift * 0.25,
      width: w * 0.095,
      color: const Color(0x4000C8FF),
    );
    drawRay(
      xTop: w * 0.78 - drift * 0.25,
      width: w * 0.070,
      color: const Color(0x52FFFFFF),
    );
    drawRay(
      xTop: w * 0.94 + drift * 0.15,
      width: w * 0.065,
      color: const Color(0x44FFE100),
    );

    // Subtle geometric cyan prism diamond grid accents on the right telemetry field.
    final linePaint = Paint()
      ..color = const Color(0x2800C8FF)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final step = h * 0.11;
    for (double x = w * 0.32; x < w * 1.15; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x - h * 0.29, h), linePaint);
    }
  }

  void _paintStructuralBelts(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Top slanted yellow & cyan accent bar
    final topH = h * 0.016;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, topH),
      Paint()
        ..shader = const LinearGradient(
          colors: <Color>[
            Color(0xFFFFE100),
            Color(0xFFFFF176),
            Color(0xFF00C8FF),
          ],
        ).createShader(Rect.fromLTWH(0, 0, w, topH)),
    );

    // Bottom crisp white + yellow slanted structural apron
    final botTop = h * 0.915;
    final botPath = Path()
      ..moveTo(0, botTop + h * 0.022)
      ..lineTo(w * 0.44, botTop + h * 0.022)
      ..lineTo(w * 0.47, botTop)
      ..lineTo(w, botTop)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      botPath,
      Paint()..color = const Color(0xECFFFFFF),
    );

    final botTrim = Path()
      ..moveTo(0, botTop + h * 0.022)
      ..lineTo(w * 0.44, botTop + h * 0.022)
      ..lineTo(w * 0.47, botTop)
      ..lineTo(w, botTop);
    canvas.drawPath(
      botTrim,
      Paint()
        ..color = const Color(0xFF00C8FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0,
    );
  }

  void _drawCoverImage(
    Canvas canvas,
    ui.Image image,
    Rect dst, {
    double opacity = 1.0,
  }) {
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final fitted = applyBoxFit(BoxFit.cover, src.size, dst.size);
    final inSub = Alignment.center.inscribe(fitted.source, src);
    final outSub = Alignment.center.inscribe(fitted.destination, dst);
    canvas.drawImageRect(
      image,
      inSub,
      outSub,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(255, 255, 255, opacity.clamp(0.0, 1.0)),
    );
  }

  @override
  bool shouldRepaint(covariant _ArcadeResultBackdropPainter oldDelegate) {
    return oldDelegate.bgMate != bgMate ||
        oldDelegate.bgCloud != bgCloud ||
        oldDelegate.bgXverse != bgXverse ||
        oldDelegate.bgSun != bgSun ||
        oldDelegate.sunbeamImg != sunbeamImg ||
        oldDelegate.result00Img != result00Img ||
        oldDelegate.loopPhase != loopPhase ||
        oldDelegate.isCleared != isCleared;
  }
}

/// Left Stage — Giant Authentic Character Portrait (`A000/ddsImage/*_00.dds`,
/// `1080x1080`) with bright mecha backdrop halo, `CHU_Result_chara_mask_00_v10.dds`
/// edge feathering / clean alpha blend, gentle slide-in animation & idle float.
class ArcadeResultCharacterStage extends StatelessWidget {
  const ArcadeResultCharacterStage({
    super.key,
    required this.characterName,
    this.portraitImage,
    this.maskImage,
    required this.entryProgress,
    required this.loopPhase,
  });

  final String characterName;
  final ui.Image? portraitImage;
  final ui.Image? maskImage;

  /// `0.0 -> 1.0` slide-in animation progress (`1.0` immediately when skipped).
  final double entryProgress;

  /// Continuous `[0.0 .. 1.0)` phase for gentle breathing float and halo rotation.
  final double loopPhase;

  @override
  Widget build(BuildContext context) {
    final eased = Curves.easeOutCubic.transform(entryProgress.clamp(0.0, 1.0));
    final slideDx = (1.0 - eased) * -90.0;
    final idleDy = math.sin(loopPhase * math.pi * 2.0) * 5.0;

    return Semantics(
      label: 'Character Portrait: $characterName',
      child: Transform.translate(
        offset: Offset(slideDx, idleDy),
        child: Opacity(
          opacity: eased.clamp(0.0, 1.0),
          child: SizedBox(
            key: const Key('arcade_result_character_stage'),
            width: 720,
            height: 860,
            child: Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                // Bright X-VERSE mecha backdrop halo behind the character
                Positioned.fill(
                  child: CustomPaint(
                    painter: _CharacterMechaHaloPainter(
                      loopPhase: loopPhase,
                    ),
                  ),
                ),

                // Giant 1080x1080 authentic character portrait with edge feather mask
                Positioned.fill(
                  child: portraitImage != null
                      ? ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (bounds) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: <Color>[
                              Color(0xFFFFFFFF),
                              Color(0xFFFFFFFF),
                              Color(0xEEFFFFFF),
                              Color(0x00FFFFFF),
                            ],
                            stops: <double>[0.0, 0.78, 0.90, 1.0],
                          ).createShader(bounds),
                          child: CustomPaint(
                            key: const Key('arcade_result_character_dds_image'),
                            painter: _MaskedPortraitPainter(
                              portrait: portraitImage!,
                              mask: maskImage,
                            ),
                          ),
                        )
                      : _BrightMechaCharacterPlaceholder(
                          characterName: characterName,
                        ),
                ),

                // Crisp slanted character nameplate tag at bottom-left
                Positioned(
                  left: 36,
                  bottom: 30,
                  child: ArcadeSlantedPlate(
                    key: const Key('arcade_result_character_tag'),
                    backgroundColor: const Color(0xF5FFFFFF),
                    borderColor: ArcadeXversePalette.xverseCyan,
                    accentColor: ArcadeXversePalette.xverseYellow,
                    accentWidth: 8,
                    borderWidth: 2.5,
                    skewOffset: 14,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Text(
                          'PARTNER',
                          style: TextStyle(
                            color: Color(0xFF0088CC),
                            fontSize: 13,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.4,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          characterName,
                          style: const TextStyle(
                            color: ArcadeXversePalette.xverseInk,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.4,
                          ),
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
    );
  }
}

class _MaskedPortraitPainter extends CustomPainter {
  const _MaskedPortraitPainter({
    required this.portrait,
    this.mask,
  });

  final ui.Image portrait;
  final ui.Image? mask;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final src = Rect.fromLTWH(
      0,
      0,
      portrait.width.toDouble(),
      portrait.height.toDouble(),
    );
    final fitted = applyBoxFit(BoxFit.contain, src.size, size);
    final dst = Alignment.bottomCenter.inscribe(
      fitted.destination,
      Offset.zero & size,
    );

    if (mask != null) {
      canvas.saveLayer(dst, Paint());
      canvas.drawImageRect(
        portrait,
        src,
        dst,
        Paint()..filterQuality = FilterQuality.high,
      );
      // Apply CHU_Result_chara_mask_00_v10.dds (1080x4 horizontal feather strip)
      canvas.drawImageRect(
        mask!,
        Rect.fromLTWH(0, 0, mask!.width.toDouble(), mask!.height.toDouble()),
        dst,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..filterQuality = FilterQuality.medium,
      );
      canvas.restore();
    } else {
      canvas.drawImageRect(
        portrait,
        src,
        dst,
        Paint()..filterQuality = FilterQuality.high,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MaskedPortraitPainter oldDelegate) {
    return oldDelegate.portrait != portrait || oldDelegate.mask != mask;
  }
}

class _CharacterMechaHaloPainter extends CustomPainter {
  const _CharacterMechaHaloPainter({required this.loopPhase});

  final double loopPhase;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.46, size.height * 0.44);
    final radius = size.width * 0.40;

    // Bright sunlit radial aura behind character
    final haloRect = Rect.fromCircle(center: center, radius: radius * 1.15);
    canvas.drawCircle(
      center,
      radius * 1.15,
      Paint()
        ..shader = const RadialGradient(
          colors: <Color>[
            Color(0xD8FFFFFF),
            Color(0x66FFE100),
            Color(0x3300C8FF),
            Color(0x00FFFFFF),
          ],
          stops: <double>[0.0, 0.44, 0.72, 1.0],
        ).createShader(haloRect),
    );

    // Crisp rotating mecha geometric tech rings
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(loopPhase * math.pi * 2.0 * 0.25);

    final outerRing = Paint()
      ..color = const Color(0x8800C8FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;
    for (int i = 0; i < 6; i++) {
      final start = i * (math.pi / 3.0) + 0.14;
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: radius * 0.94),
        start,
        math.pi / 4.2,
        false,
        outerRing,
      );
    }

    canvas.rotate(-loopPhase * math.pi * 2.0 * 0.5);
    final innerRing = Paint()
      ..color = const Color(0xAAFFE100)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.5;
    for (int i = 0; i < 4; i++) {
      final start = i * (math.pi / 2.0) + 0.22;
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: radius * 0.78),
        start,
        math.pi / 3.4,
        false,
        innerRing,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CharacterMechaHaloPainter oldDelegate) {
    return oldDelegate.loopPhase != loopPhase;
  }
}

/// Crisp bright X-VERSE emblem fallback used only when no `A000/ddsImage`
/// texture is available in headless unit tests.
class _BrightMechaCharacterPlaceholder extends StatelessWidget {
  const _BrightMechaCharacterPlaceholder({required this.characterName});

  final String characterName;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: CustomPaint(
        size: const Size(380, 480),
        painter: _PlaceholderSilhouettePainter(),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ArcadeOutlinedText(
                characterName.isNotEmpty
                    ? characterName.characters.first.toUpperCase()
                    : 'C',
                fontSize: 124,
                fillColor: ArcadeXversePalette.xverseWhite,
                outlineColor: ArcadeXversePalette.xverseCyan,
                outlineWidth: 6,
              ),
              const SizedBox(height: 8),
              ArcadeParallelogramStrip(
                color: ArcadeXversePalette.xverseYellow,
                borderColor: ArcadeXversePalette.xverseNavyOutline,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 6,
                ),
                child: Text(
                  characterName.toUpperCase(),
                  style: const TextStyle(
                    color: ArcadeXversePalette.xverseInk,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaceholderSilhouettePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.5;
    final cy = size.height * 0.48;
    final diamond = Path()
      ..moveTo(cx, cy - 190)
      ..lineTo(cx + 150, cy)
      ..lineTo(cx, cy + 190)
      ..lineTo(cx - 150, cy)
      ..close();
    canvas.drawPath(
      diamond,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xEEFFFFFF), Color(0xCCE0F7FF)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      diamond,
      Paint()
        ..color = const Color(0xFF00C8FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.0,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
