import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../core_types/core_types.dart';
import 'air_input_controller.dart';
import 'ground_slider_engine.dart';

/// Authentic SEGA CHUNITHM X-VERSE brushed-metal 32-cell (16 lanes x 2 rows)
/// arcade cabinet Ground Slider widget.
///
/// Features:
/// - Top 16-lane anodized brushed-aluminum bezel + golden LED sensor strip
///   (`#FFE100` / `#FFF5A0`) aligned 1:1 with Highway Theorem 1.1 (`u = k / 16`).
/// - Brushed dark titanium & smoked-acrylic 32-cell capacitive touch deck with
///   specular metallic bevel dividers (bright golden octave pipes every 2 lanes).
/// - Real-time illumination reacting to BOTH multi-touch fingers AND AutoPlay
///   note hits ([autoHighlightLaneMask16]) or external cabinet LED arrays.
/// - Left & right 6-segment infrared Air sensor indicator strips on the side bezels.
/// - Raw [Listener] multi-touch tracking (`PointerDown/Move/Up/Cancel`) with zero
///   gesture-arena latency for 10+ simultaneous fingers.
class GroundSliderWidget extends StatefulWidget {
  const GroundSliderWidget({
    super.key,
    required this.coordinator,
    this.height,
    this.heightRatio = ChuniLayoutMath.defaultSliderHeightRatio,
    this.widthRatio = ChuniLayoutMath.defaultSliderWidthRatio,
    this.showKeyHints = false,
    this.showLaneNumbers = false,
    this.externalLedRgb96,
    this.autoHighlightLaneMask16 = 0,
    this.autoAirMask6 = 0,
    this.autoAirMotion = 0,
    this.onInputChanged,
  });

  /// Horizontal width (px) reserved on each outer side of the slider for the
  /// 6-segment Air IR sensor indicator bezel. Shared identically with
  /// [HighwayProjection] via [ChuniLayoutMath] for pixel-exact 1:1 alignment.
  static const double kAirBezelWidth = ChuniLayoutMath.airBezelWidthPx;

  /// Computes the exact active 16-lane touch track [Rect] in viewport coordinates.
  static Rect computeActiveTrackRect(
    Size viewportSize, {
    double sliderHeightRatio = ChuniLayoutMath.defaultSliderHeightRatio,
    double sliderWidthRatio = ChuniLayoutMath.defaultSliderWidthRatio,
    Offset viewportOrigin = Offset.zero,
  }) {
    final sliderH =
        ChuniLayoutMath.resolveSliderHeight(viewportSize.height, sliderHeightRatio);
    final bounds = ChuniLayoutMath.resolveHorizontalTrackBounds(
      viewportWidth: viewportSize.width,
      widthRatio: sliderWidthRatio.clamp(
        ChuniLayoutMath.minSliderWidthRatio,
        ChuniLayoutMath.maxSliderWidthRatio,
      ),
      originX: viewportOrigin.dx,
    );
    return Rect.fromLTWH(
      bounds.trackLeft,
      viewportOrigin.dy + viewportSize.height - sliderH,
      bounds.trackWidth,
      sliderH,
    );
  }

  /// Exact viewport X coordinate of lane divider [laneIndex] (`0..16`).
  static double laneDividerX(
    Size viewportSize,
    int laneIndex, {
    double sliderHeightRatio = ChuniLayoutMath.defaultSliderHeightRatio,
    double sliderWidthRatio = ChuniLayoutMath.defaultSliderWidthRatio,
    Offset viewportOrigin = Offset.zero,
  }) {
    final rect = computeActiveTrackRect(
      viewportSize,
      sliderHeightRatio: sliderHeightRatio,
      sliderWidthRatio: sliderWidthRatio,
      viewportOrigin: viewportOrigin,
    );
    return rect.left + (laneIndex / GroundSliderEngine.laneCount) * rect.width;
  }

  final ChuniInputCoordinator coordinator;

  /// Explicit fixed height in logical pixels. If null, uses parent constraints
  /// multiplied by [heightRatio] (clamped to `0.16..0.44`).
  final double? height;

  /// Height ratio (`settings.sliderHeightRatio`, 0.16..0.44) when [height] is null.
  final double heightRatio;

  /// Width ratio (`settings.sliderWidthRatio`, 0.65..1.00), horizontally centered.
  final double widthRatio;

  /// Displays subtle `A..K` / `Z..,` desktop keycap overlays on the 8 lane pairs.
  final bool showKeyHints;

  /// Displays subtle `1..16` lane indices along the top bezel.
  final bool showLaneNumbers;

  /// Optional override 32x3 RGB LED array (96 bytes). When null, falls back to
  /// `coordinator.slider.externalLedRgb96` if present, else authentic golden LEDs.
  final Uint8List? externalLedRgb96;

  /// 16-bit lane mask driven by AutoPlay / recent note hits so the golden LED
  /// sensor strip and capacitive pads react live during AutoPlay & showcase mode.
  final int autoHighlightLaneMask16;

  /// Optional Air IR mask overlay for AutoPlay / showcase visual feedback.
  final int autoAirMask6;

  /// Optional Air motion overlay (`+1` up / `-1` down) for AutoPlay / showcase.
  final int autoAirMotion;

  /// Optional callback fired whenever a touch event mutates slider state.
  final ValueChanged<InputFrameState>? onInputChanged;

  @override
  State<GroundSliderWidget> createState() => _GroundSliderWidgetState();
}

class _GroundSliderWidgetState extends State<GroundSliderWidget> {
  final GlobalKey _boxKey = GlobalKey();

  Size _resolveSize(BuildContext context) {
    final renderObj = _boxKey.currentContext?.findRenderObject();
    if (renderObj is RenderBox && renderObj.hasSize) {
      return renderObj.size;
    }
    return const Size(1, 1);
  }

  void _emitCallback() {
    final cb = widget.onInputChanged;
    if (cb != null) {
      cb(widget.coordinator.step());
    }
  }

  double _deckNormY(double localDy, double height, {required bool clamp}) {
    if (height <= 0.0) return 0.0;
    final bezelH = (height * 0.11).clamp(14.0, 20.0);
    final deckH = math.max(1.0, height - bezelH);
    final raw = (localDy - bezelH) / deckH;
    return clamp ? raw.clamp(0.0, 1.0) : raw;
  }

  void _onPointerDown(PointerDownEvent e) {
    final size = _resolveSize(context);
    final bezelW = ChuniLayoutMath.resolveAirBezelWidth(size.width);
    final trackW = math.max(1.0, size.width - bezelW * 2.0);
    final nx = ((e.localPosition.dx - bezelW) / trackW).clamp(0.0, 1.0);
    final ny = _deckNormY(e.localPosition.dy, size.height, clamp: true);
    final laneW = trackW / GroundSliderEngine.laneCount;
    final radiusLaneUnits = laneW > 0 ? e.radiusMajor / laneW : 0.0;
    final pressure = e.pressureMax > e.pressureMin
        ? (e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin)
        : 1.0;
    widget.coordinator.onSliderPointerDown(
      pointerId: e.pointer,
      normX: nx,
      normY: ny,
      pressure: pressure,
      radiusMajorLaneUnits: radiusLaneUnits,
    );
    _emitCallback();
  }

  void _onPointerMove(PointerMoveEvent e) {
    final size = _resolveSize(context);
    final bezelW = ChuniLayoutMath.resolveAirBezelWidth(size.width);
    final trackW = math.max(1.0, size.width - bezelW * 2.0);
    final nx = ((e.localPosition.dx - bezelW) / trackW).clamp(0.0, 1.0);
    final ny = _deckNormY(e.localPosition.dy, size.height, clamp: false);
    final laneW = trackW / GroundSliderEngine.laneCount;
    final radiusLaneUnits = laneW > 0 ? e.radiusMajor / laneW : 0.0;
    final aspect = size.height > 0 ? (trackW / size.height) : 3.5;
    final pressure = e.pressureMax > e.pressureMin
        ? (e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin)
        : 1.0;
    widget.coordinator.onSliderPointerMove(
      pointerId: e.pointer,
      normX: nx,
      normY: ny,
      pressure: pressure,
      radiusMajorLaneUnits: radiusLaneUnits,
      aspectRatioWidthOverHeight: aspect,
    );
    _emitCallback();
  }

  void _onPointerUp(PointerUpEvent e) {
    widget.coordinator.onSliderPointerUp(pointerId: e.pointer);
    _emitCallback();
  }

  void _onPointerCancel(PointerCancelEvent e) {
    widget.coordinator.onSliderPointerUp(
      pointerId: e.pointer,
      immediate: true,
    );
    _emitCallback();
  }

  @override
  Widget build(BuildContext context) {
    final clampedRatio = widget.heightRatio.clamp(
      ChuniLayoutMath.minSliderHeightRatio,
      ChuniLayoutMath.maxSliderHeightRatio,
    );
    final clampedWidthRatio = widget.widthRatio.clamp(
      ChuniLayoutMath.minSliderWidthRatio,
      ChuniLayoutMath.maxSliderWidthRatio,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final double resolvedHeight;
        if (widget.height != null) {
          resolvedHeight = widget.height!;
        } else if (constraints.hasBoundedHeight && constraints.maxHeight.isFinite) {
          resolvedHeight = constraints.maxHeight * clampedRatio;
        } else {
          resolvedHeight = MediaQuery.sizeOf(context).height * clampedRatio;
        }
        final finalHeight = resolvedHeight.clamp(64.0, 560.0).toDouble();
        final double availWidth =
            constraints.hasBoundedWidth && constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
        final double sliderWidth =
            math.max(64.0, availWidth * clampedWidthRatio);

        final interactiveDeck = SizedBox(
          key: _boxKey,
          width: sliderWidth,
          height: finalHeight,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerCancel,
            child: ListenableBuilder(
              listenable: widget.coordinator,
              builder: (context, _) {
                final slider = widget.coordinator.slider;
                final airMask =
                    widget.coordinator.air.currentAirMask6() | widget.autoAirMask6;
                final rawAirMotion = widget.coordinator.air.currentAirMotion();
                final airMotion =
                    rawAirMotion != 0 ? rawAirMotion : widget.autoAirMotion;
                final ledBytes = widget.externalLedRgb96 ??
                    (slider.hasExternalLedRgb ? slider.externalLedRgb96 : null);

                return RepaintBoundary(
                  child: CustomPaint(
                    painter: _BrushedMetalSliderPainter(
                      sliderMask32: slider.currentSliderMask32(),
                      autoHighlightLaneMask16: widget.autoHighlightLaneMask16,
                      cellIntensities: slider.cellIntensities,
                      activePointers: slider.activePointers.toList(growable: false),
                      airMask6: airMask,
                      airMotion: airMotion,
                      ledRgb96: ledBytes,
                      showKeyHints: widget.showKeyHints,
                      showLaneNumbers: widget.showLaneNumbers,
                    ),
                    size: Size.infinite,
                  ),
                );
              },
            ),
          ),
        );

        if (clampedWidthRatio >= 0.999) {
          return SizedBox(
            width: availWidth,
            height: finalHeight,
            child: interactiveDeck,
          );
        }

        return Container(
          width: availWidth,
          height: finalHeight,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                Color(0xFF141821),
                Color(0xFF0A0D13),
              ],
            ),
            border: Border(
              top: BorderSide(color: Color(0x44FFE100), width: 1.2),
            ),
          ),
          alignment: Alignment.center,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              border: Border.symmetric(
                vertical: BorderSide(color: Color(0x88FFE100), width: 1.5),
              ),
            ),
            child: interactiveDeck,
          ),
        );
      },
    );
  }
}

class _BrushedMetalSliderPainter extends CustomPainter {
  _BrushedMetalSliderPainter({
    required this.sliderMask32,
    required this.autoHighlightLaneMask16,
    required this.cellIntensities,
    required this.activePointers,
    required this.airMask6,
    required this.airMotion,
    required this.ledRgb96,
    required this.showKeyHints,
    required this.showLaneNumbers,
  });

  final int sliderMask32;
  final int autoHighlightLaneMask16;
  final List<int> cellIntensities;
  final List<SliderPointerTrack> activePointers;
  final int airMask6;
  final int airMotion;
  final Uint8List? ledRgb96;
  final bool showKeyHints;
  final bool showLaneNumbers;

  static const _upperKeyLabels = ['A', 'S', 'D', 'F', 'G', 'H', 'J', 'K'];
  static const _lowerKeyLabels = ['Z', 'X', 'C', 'V', 'B', 'N', 'M', ','];

  bool _isLaneLit(int lane) {
    return GroundSliderEngine.isLaneActive(sliderMask32, lane) ||
        ((autoHighlightLaneMask16 & (1 << lane)) != 0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final rect = Offset.zero & size;
    final bezelW = ChuniLayoutMath.resolveAirBezelWidth(size.width);
    final trackLeft = bezelW;
    final trackW = math.max(16.0, size.width - bezelW * 2.0);
    final laneW = trackW / GroundSliderEngine.laneCount;
    final bezelH = (size.height * 0.11).clamp(14.0, 20.0);
    final deckTop = bezelH;
    final deckH = math.max(1.0, size.height - deckTop);
    final rowH = deckH / GroundSliderEngine.rowCount;

    // 1. Anodized brushed-aluminum & dark titanium chassis backdrop
    final chassisPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Color(0xFF2B303A),
          Color(0xFF1A1F28),
          Color(0xFF10131A),
        ],
      ).createShader(rect);
    canvas.drawRect(rect, chassisPaint);

    // Subtle horizontal brushed-metal hairline sheen across the chassis
    final brushPaint = Paint()
      ..color = const Color(0x12FFFFFF)
      ..strokeWidth = 0.8;
    for (double y = 1.5; y < size.height; y += 3.5) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), brushPaint);
    }

    // 2. Top 16-Lane Golden LED Sensor & Bezel Bar (`specs/authentic_stage_fx.md` 4.3)
    final bezelRect = Rect.fromLTWH(0, 0, size.width, bezelH);
    final bezelBg = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Color(0xFF343A46),
          Color(0xFF1B1F28),
          Color(0xFF0D0F14),
        ],
      ).createShader(bezelRect);
    canvas.drawRect(bezelRect, bezelBg);

    // Top metallic highlight lip at v=1.0 highway seam
    canvas.drawLine(
      const Offset(0, 0.7),
      Offset(size.width, 0.7),
      Paint()
        ..color = const Color(0x55FFF5C0)
        ..strokeWidth = 1.4,
    );

    final ledTop = bezelH * 0.24;
    final ledH = math.max(5.0, bezelH * 0.50);
    for (int lane = 0; lane < GroundSliderEngine.laneCount; lane++) {
      final lit = _isLaneLit(lane);
      final segRect = Rect.fromLTWH(
        trackLeft + lane * laneW + 2.2,
        ledTop,
        math.max(2.0, laneW - 4.4),
        ledH,
      );

      // Check optional external cabinet LED RGB
      Color? extColor;
      if (ledRgb96 != null && (lane * 6 + 2) < ledRgb96!.length) {
        final r = ledRgb96![lane * 6];
        final g = ledRgb96![lane * 6 + 1];
        final b = ledRgb96![lane * 6 + 2];
        if ((r | g | b) != 0) extColor = Color.fromARGB(255, r, g, b);
      }

      if (lit) {
        final coreCol = extColor ?? const Color(0xFFFFFDF0);
        final haloCol = extColor ?? const Color(0xFFFFE100);
        // Additive golden bloom halo
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            segRect.inflate(3.5),
            const Radius.circular(4),
          ),
          Paint()
            ..blendMode = BlendMode.plus
            ..color = haloCol.withValues(alpha: 0.78)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6.0),
        );
        // Blazing white-gold sensor core
        canvas.drawRRect(
          RRect.fromRectAndRadius(segRect, const Radius.circular(2.5)),
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[coreCol, haloCol],
            ).createShader(segRect),
        );
      } else {
        // Subtle smoked dark-amber idle sensor segment so active golden LEDs pop!
        final idleTop = extColor ?? const Color(0x668C7026);
        final idleBot = extColor ?? const Color(0x524A3A14);
        canvas.drawRRect(
          RRect.fromRectAndRadius(segRect, const Radius.circular(2)),
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[idleTop, idleBot],
            ).createShader(segRect),
        );
        // Subtle metallic specular lip
        canvas.drawLine(
          Offset(segRect.left + 2, segRect.top + 1.2),
          Offset(segRect.right - 2, segRect.top + 1.2),
          Paint()
            ..color = const Color(0x38FFF8E1)
            ..strokeWidth = 1.0,
        );
      }
    }

    // Bezel bottom shadow seam
    canvas.drawLine(
      Offset(0, bezelH),
      Offset(size.width, bezelH),
      Paint()
        ..color = const Color(0xCC06070A)
        ..strokeWidth = 1.6,
    );

    // 3. Brushed Titanium & Smoked-Acrylic 32-Cell Deck (16 Columns x 2 Rows)
    final cellPaint = Paint();
    for (int lane = 0; lane < GroundSliderEngine.laneCount; lane++) {
      final left = trackLeft + lane * laneW;
      final autoLit = (autoHighlightLaneMask16 & (1 << lane)) != 0;

      for (int row = 0; row < GroundSliderEngine.rowCount; row++) {
        final top = deckTop + row * rowH;
        final cellIdx = lane * 2 + row;
        final cellRect = Rect.fromLTWH(
          left + 1.6,
          top + 1.4,
          math.max(2.0, laneW - 3.2),
          math.max(2.0, rowH - 2.8),
        );

        final isPressed = (sliderMask32 & (1 << cellIdx)) != 0;
        final rawIntensity = cellIdx < cellIntensities.length
            ? (cellIntensities[cellIdx] / 255.0).clamp(0.0, 1.0)
            : 0.0;
        final intensity = autoLit ? math.max(rawIntensity, 0.82) : rawIntensity;

        // Recessed brushed dark-titanium & smoked-acrylic tile base
        cellPaint
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: lane.isEven
                ? const <Color>[
                    Color(0xFF1D222D),
                    Color(0xFF252C3A),
                    Color(0xFF131720),
                  ]
                : const <Color>[
                    Color(0xFF181D27),
                    Color(0xFF202633),
                    Color(0xFF10141C),
                  ],
          ).createShader(cellRect)
          ..blendMode = BlendMode.srcOver;
        canvas.drawRRect(
          RRect.fromRectAndRadius(cellRect, const Radius.circular(3)),
          cellPaint,
        );
        // Crisp brushed-aluminum top inner edge specular line
        canvas.drawLine(
          Offset(cellRect.left + 2, cellRect.top + 1),
          Offset(cellRect.right - 2, cellRect.top + 1),
          Paint()
            ..color = const Color(0x1EFFFFFF)
            ..strokeWidth = 1.0,
        );

        // External LED color override (Brokenithm / cabinet RGB)
        Color? extLedColor;
        if (ledRgb96 != null && (cellIdx * 3 + 2) < ledRgb96!.length) {
          final r = ledRgb96![cellIdx * 3];
          final g = ledRgb96![cellIdx * 3 + 1];
          final b = ledRgb96![cellIdx * 3 + 2];
          if ((r | g | b) != 0) {
            extLedColor = Color.fromARGB(255, r, g, b);
            cellPaint
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  extLedColor.withValues(alpha: 0.72),
                  extLedColor.withValues(alpha: 0.34),
                ],
              ).createShader(cellRect)
              ..blendMode = BlendMode.plus;
            canvas.drawRRect(
              RRect.fromRectAndRadius(cellRect, const Radius.circular(3)),
              cellPaint,
            );
          }
        }

        // Warm golden-white -> amber capacitive backlight on touch or AutoPlay hit
        if (intensity > 0.02) {
          final hiCol = extLedColor != null
              ? Color.lerp(extLedColor, const Color(0xFFFFFFFF), 0.45)!
              : const Color(0xFFFFF5A0);
          final midCol = extLedColor ?? const Color(0xFFFFE100);
          final lowCol = extLedColor ?? const Color(0xFFFF7A00);
          final alpha = (0.24 + 0.70 * intensity).clamp(0.0, 0.94);

          cellPaint
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                hiCol.withValues(alpha: alpha),
                midCol.withValues(alpha: alpha * 0.72),
                lowCol.withValues(alpha: alpha * 0.42),
              ],
            ).createShader(cellRect)
            ..blendMode = BlendMode.plus;
          canvas.drawRRect(
            RRect.fromRectAndRadius(cellRect, const Radius.circular(3)),
            cellPaint,
          );

          if (isPressed || autoLit) {
            canvas.drawRRect(
              RRect.fromRectAndRadius(cellRect, const Radius.circular(3)),
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.5
                ..color = const Color(0xCCFFFDE7),
            );
          }
        }
      }
    }

    // 4. Horizontal subtle brushed-metal row split bar between upper & lower row
    final midY = deckTop + rowH;
    canvas.drawLine(
      Offset(trackLeft, midY - 0.8),
      Offset(trackLeft + trackW, midY - 0.8),
      Paint()
        ..color = const Color(0x38000000)
        ..strokeWidth = 1.2,
    );
    canvas.drawLine(
      Offset(trackLeft, midY + 0.5),
      Offset(trackLeft + trackW, midY + 0.5),
      Paint()
        ..color = const Color(0x2EFFD54F)
        ..strokeWidth = 1.0,
    );

    // 5. 15 Internal Metallic Bevel & Golden LED Divider Bars + Outer Rails
    for (int i = 0; i <= GroundSliderEngine.laneCount; i++) {
      final x = trackLeft + i * laneW;
      final isOctave = (i % 2) == 0;
      final leftLit = i > 0 && _isLaneLit(i - 1);
      final rightLit = i < GroundSliderEngine.laneCount && _isLaneLit(i);
      final lit = leftLit || rightLit;

      // Brushed aluminum metallic bevel channel flanking each divider
      final bevelW = isOctave ? 5.2 : 3.2;
      canvas.drawLine(
        Offset(x, deckTop),
        Offset(x, size.height),
        Paint()
          ..color = const Color(0xCC0D1016)
          ..strokeWidth = bevelW,
      );
      canvas.drawLine(
        Offset(x - bevelW * 0.42, deckTop),
        Offset(x - bevelW * 0.42, size.height),
        Paint()
          ..color = const Color(0x30FFFFFF)
          ..strokeWidth = 0.8,
      );

      // Recessed golden-amber LED light pipe (thick 2.6px on even octave dividers!)
      final Color pipeColor = lit
          ? const Color(0xFFFFF8E1)
          : (isOctave ? const Color(0xFFFFD54F) : const Color(0xFFFFB300));
      final double pipeAlpha = lit ? 0.98 : (isOctave ? 0.82 : 0.40);
      final double pipeW = lit ? 2.8 : (isOctave ? 2.5 : 1.4);

      if (lit || isOctave) {
        canvas.drawLine(
          Offset(x, deckTop + 1),
          Offset(x, size.height - 1),
          Paint()
            ..blendMode = BlendMode.plus
            ..color = const Color(0xFFFFD600).withValues(alpha: lit ? 0.48 : 0.16)
            ..strokeWidth = lit ? 9.5 : 5.5,
        );
      }

      canvas.drawLine(
        Offset(x, deckTop),
        Offset(x, size.height),
        Paint()
          ..color = pipeColor.withValues(alpha: pipeAlpha)
          ..strokeWidth = pipeW,
      );
    }

    // 6. Diagonal Smoked-Acrylic Specular Glass Sheen across the deck
    final deckRect = Rect.fromLTWH(trackLeft, deckTop, trackW, deckH);
    canvas.drawRect(
      deckRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0x1AFFFFFF),
            Color(0x05FFFFFF),
            Color(0x00FFFFFF),
            Color(0x0AFFFFFF),
          ],
          stops: <double>[0.0, 0.35, 0.65, 1.0],
        ).createShader(deckRect),
    );

    // 7. Left & Right 6-Segment Air IR Sensor Indicator Strips cleanly inside side bezels
    final stripW = math.max(4.0, bezelW - 4.0);
    _paintAirBezelStrip(
      canvas,
      Rect.fromLTWH(2.0, deckTop + 6.0, stripW, deckH - 12.0),
    );
    _paintAirBezelStrip(
      canvas,
      Rect.fromLTWH(size.width - stripW - 2.0, deckTop + 6.0, stripW, deckH - 12.0),
    );

    // 8. Real-time multi-finger touch halos (warm arcade gold-white flare)
    for (final p in activePointers) {
      final center = Offset(trackLeft + p.normX * trackW, p.normY * size.height);
      final radius = math.max(laneW * 0.92, 28.0);
      final haloPaint = Paint()
        ..blendMode = BlendMode.plus
        ..shader = const RadialGradient(
          colors: <Color>[
            Color(0xE8FFFFFF),
            Color(0x90FFE100),
            Color(0x28FF8F00),
            Color(0x00000000),
          ],
          stops: <double>[0.0, 0.32, 0.68, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, haloPaint);

      canvas.drawCircle(
        center,
        10.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = const Color(0xE0FFFDF0),
      );
    }

    // 9. Optional desktop keyboard hints & lane numbers
    if (showKeyHints) {
      for (int pair = 0; pair < 8; pair++) {
        final pairCenterX = trackLeft + (pair * 2 + 1) * laneW;
        _drawCenteredLabel(
          canvas,
          _upperKeyLabels[pair],
          Offset(pairCenterX, deckTop + rowH * 0.5),
          color: const Color(0x48FFF8E1),
          fontSize: 11.5,
        );
        _drawCenteredLabel(
          canvas,
          _lowerKeyLabels[pair],
          Offset(pairCenterX, deckTop + rowH * 1.5),
          color: const Color(0x3BFFF8E1),
          fontSize: 11.5,
        );
      }
    }

    if (showLaneNumbers) {
      for (int lane = 0; lane < GroundSliderEngine.laneCount; lane++) {
        _drawCenteredLabel(
          canvas,
          '${lane + 1}',
          Offset(trackLeft + (lane + 0.5) * laneW, bezelH * 0.5),
          color: const Color(0xB80B0D11),
          fontSize: 8.5,
        );
      }
    }
  }

  void _paintAirBezelStrip(Canvas canvas, Rect stripRect) {
    if (stripRect.height < 18.0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(stripRect, const Radius.circular(3)),
      Paint()..color = const Color(0xCC0A0D12),
    );
    const segments = 6;
    final segGap = 2.0;
    final segH = (stripRect.height - segGap * (segments + 1)) / segments;
    final activeCol = airMotion < 0
        ? const Color(0xFFFF4081)
        : const Color(0xFF76FF03);

    for (int i = 0; i < segments; i++) {
      final sensorIdx = segments - 1 - i; // top = IR 5, bottom = IR 0
      final on = (airMask6 & (1 << sensorIdx)) != 0;
      final segRect = Rect.fromLTWH(
        stripRect.left + 1.4,
        stripRect.top + segGap + i * (segH + segGap),
        math.max(2.0, stripRect.width - 2.8),
        math.max(2.0, segH),
      );
      if (on) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(segRect.inflate(1.5), const Radius.circular(2)),
          Paint()
            ..blendMode = BlendMode.plus
            ..color = activeCol.withValues(alpha: 0.65),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(segRect, const Radius.circular(1.5)),
          Paint()..color = activeCol,
        );
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(segRect, const Radius.circular(1.5)),
          Paint()..color = const Color(0x45FFB300),
        );
      }
    }
  }

  void _drawCenteredLabel(
    Canvas canvas,
    String text,
    Offset center, {
    required Color color,
    required double fontSize,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _BrushedMetalSliderPainter oldDelegate) {
    if (oldDelegate.sliderMask32 != sliderMask32 ||
        oldDelegate.autoHighlightLaneMask16 != autoHighlightLaneMask16 ||
        oldDelegate.airMask6 != airMask6 ||
        oldDelegate.airMotion != airMotion ||
        oldDelegate.activePointers.length != activePointers.length ||
        oldDelegate.showKeyHints != showKeyHints ||
        oldDelegate.showLaneNumbers != showLaneNumbers ||
        oldDelegate.ledRgb96 != ledRgb96) {
      return true;
    }
    if (activePointers.isNotEmpty) return true;
    for (int i = 0; i < cellIntensities.length; i++) {
      if (cellIntensities[i] != oldDelegate.cellIntensities[i]) return true;
    }
    return false;
  }
}

/// Upper-screen 6-band infrared Air sensor touch zone (`AirInputMode.topZone`).
class AirTopZoneWidget extends StatefulWidget {
  const AirTopZoneWidget({
    super.key,
    required this.airController,
    this.transparentOverlay = true,
    this.showLabels = true,
  });

  final AirInputController airController;
  final bool transparentOverlay;
  final bool showLabels;

  @override
  State<AirTopZoneWidget> createState() => _AirTopZoneWidgetState();
}

class _AirTopZoneWidgetState extends State<AirTopZoneWidget> {
  final GlobalKey _key = GlobalKey();

  double _normY(Offset localPos, {bool clamp = true}) {
    final ro = _key.currentContext?.findRenderObject();
    if (ro is RenderBox && ro.hasSize && ro.size.height > 0) {
      final raw = localPos.dy / ro.size.height;
      return clamp ? raw.clamp(0.0, 1.0) : raw;
    }
    return 0.5;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      key: _key,
      behavior: widget.transparentOverlay
          ? HitTestBehavior.translucent
          : HitTestBehavior.opaque,
      onPointerDown: (e) => widget.airController.handleTopZonePointerDown(
        pointerId: e.pointer,
        normY: _normY(e.localPosition, clamp: true),
      ),
      onPointerMove: (e) => widget.airController.handleTopZonePointerMove(
        pointerId: e.pointer,
        normY: _normY(e.localPosition, clamp: false),
      ),
      onPointerUp: (e) => widget.airController.handleTopZonePointerUp(
        pointerId: e.pointer,
      ),
      onPointerCancel: (e) => widget.airController.handleTopZonePointerUp(
        pointerId: e.pointer,
      ),
      child: ListenableBuilder(
        listenable: widget.airController,
        builder: (context, _) {
          final airMask = widget.airController.currentAirMask6();
          final airMotion = widget.airController.currentAirMotion();
          return CustomPaint(
            painter: _AirTopZonePainter(
              airMask6: airMask,
              airMotion: airMotion,
              transparentOverlay: widget.transparentOverlay,
              showLabels: widget.showLabels,
            ),
            size: Size.infinite,
          );
        },
      ),
    );
  }
}

class _AirTopZonePainter extends CustomPainter {
  _AirTopZonePainter({
    required this.airMask6,
    required this.airMotion,
    required this.transparentOverlay,
    required this.showLabels,
  });

  final int airMask6;
  final int airMotion;
  final bool transparentOverlay;
  final bool showLabels;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    if (!transparentOverlay) {
      final bg = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF151922), Color(0xFF202735)],
        ).createShader(Offset.zero & size);
      canvas.drawRect(Offset.zero & size, bg);
    }

    final bandH = size.height / AirInputController.airSensorCount;
    for (int i = 0; i < AirInputController.airSensorCount; i++) {
      final sensorIdx = AirInputController.airSensorCount - 1 - i;
      final active = (airMask6 & (1 << sensorIdx)) != 0;
      final bandRect = Rect.fromLTWH(0, i * bandH, size.width, bandH);

      final beamColor =
          airMotion < 0 ? ChuniColors.noteAirDown : ChuniColors.noteAirUp;

      if (active) {
        final fill = Paint()
          ..shader = LinearGradient(
            colors: <Color>[
              beamColor.withValues(alpha: transparentOverlay ? 0.30 : 0.42),
              beamColor.withValues(alpha: transparentOverlay ? 0.08 : 0.18),
              beamColor.withValues(alpha: transparentOverlay ? 0.30 : 0.42),
            ],
          ).createShader(bandRect);
        canvas.drawRect(bandRect, fill);

        canvas.drawLine(
          Offset(0, bandRect.center.dy),
          Offset(size.width, bandRect.center.dy),
          Paint()
            ..color = beamColor.withValues(alpha: 0.85)
            ..strokeWidth = 2.0,
        );
      } else {
        canvas.drawLine(
          Offset(0, bandRect.bottom),
          Offset(size.width, bandRect.bottom),
          Paint()
            ..color = const Color(0xFFFFD54F)
                .withValues(alpha: transparentOverlay ? 0.08 : 0.18)
            ..strokeWidth = 1.0,
        );
      }

      if (showLabels) {
        final tp = TextPainter(
          text: TextSpan(
            text: 'IR ${sensorIdx + 1}',
            style: TextStyle(
              color: active
                  ? beamColor
                  : const Color(0xFFFFFFFF)
                      .withValues(alpha: transparentOverlay ? 0.25 : 0.48),
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(10, bandRect.center.dy - tp.height / 2));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AirTopZonePainter oldDelegate) =>
      oldDelegate.airMask6 != airMask6 ||
      oldDelegate.airMotion != airMotion ||
      oldDelegate.transparentOverlay != transparentOverlay ||
      oldDelegate.showLabels != showLabels;
}

/// Transparent, zero-space-overhead multi-touch sensing overlay for
/// `GameplaySettings.hiddenTouchpadMode`.
///
/// Maps the configurable centered sensing rectangle (`widthRatio`,
/// `heightRatio`, `bottomOffsetRatio`, clipped below [topSafeClearance])
/// directly onto the canonical `16 lanes × 2 rows = 32 cells`
/// (`cell = 2 * lane + row`) fed into [ChuniInputCoordinator] with zero
/// per-event heap allocations on the pointer hot path.
class HiddenImmersiveTouchpad extends StatefulWidget {
  const HiddenImmersiveTouchpad({
    super.key,
    required this.coordinator,
    this.widthRatio = ChuniLayoutMath.defaultHiddenTouchpadWidthRatio,
    this.heightRatio = ChuniLayoutMath.defaultHiddenTouchpadHeightRatio,
    this.bottomOffsetRatio =
        ChuniLayoutMath.defaultHiddenTouchpadBottomOffsetRatio,
    this.topSafeClearance = 0.0,
    this.onInputChanged,
  });

  /// Computes the exact active multi-touch sensing [Rect] in viewport coordinates.
  static Rect computeTouchRect(
    Size viewportSize, {
    double widthRatio = ChuniLayoutMath.defaultHiddenTouchpadWidthRatio,
    double heightRatio = ChuniLayoutMath.defaultHiddenTouchpadHeightRatio,
    double bottomOffsetRatio =
        ChuniLayoutMath.defaultHiddenTouchpadBottomOffsetRatio,
    double topSafeClearance = 0.0,
    Offset viewportOrigin = Offset.zero,
  }) {
    final bounds = ChuniLayoutMath.resolveHiddenTouchpadBounds(
      viewportWidth: viewportSize.width,
      viewportHeight: viewportSize.height,
      widthRatio: widthRatio,
      heightRatio: heightRatio,
      bottomOffsetRatio: bottomOffsetRatio,
      topSafeClearance: topSafeClearance,
      originX: viewportOrigin.dx,
      originY: viewportOrigin.dy,
    );
    return Rect.fromLTWH(bounds.left, bounds.top, bounds.width, bounds.height);
  }

  final ChuniInputCoordinator coordinator;
  final double widthRatio;
  final double heightRatio;
  final double bottomOffsetRatio;
  final double topSafeClearance;
  final ValueChanged<InputFrameState>? onInputChanged;

  @override
  State<HiddenImmersiveTouchpad> createState() =>
      _HiddenImmersiveTouchpadState();
}

class _HiddenImmersiveTouchpadState extends State<HiddenImmersiveTouchpad> {
  final GlobalKey _zoneKey = GlobalKey();
  double _cachedWidth = 1.0;
  double _cachedHeight = 1.0;

  void _emitCallback() {
    final cb = widget.onInputChanged;
    if (cb != null) {
      cb(widget.coordinator.step());
    }
  }

  void _resolveZoneDims() {
    final ro = _zoneKey.currentContext?.findRenderObject();
    if (ro is RenderBox && ro.hasSize) {
      _cachedWidth = math.max(1.0, ro.size.width);
      _cachedHeight = math.max(1.0, ro.size.height);
    }
  }

  void _onPointerDown(PointerDownEvent e) {
    _resolveZoneDims();
    final w = _cachedWidth;
    final h = _cachedHeight;
    final dx = e.localPosition.dx;
    final dy = e.localPosition.dy;
    if (dx < 0.0 || dx > w || dy < 0.0 || dy > h) return;

    final nx = (dx / w).clamp(0.0, 1.0);
    final ny = (dy / h).clamp(0.0, 1.0);
    final laneW = w / GroundSliderEngine.laneCount;
    final radiusLaneUnits = laneW > 0 ? e.radiusMajor / laneW : 0.0;
    final pressure = e.pressureMax > e.pressureMin
        ? (e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin)
        : 1.0;
    widget.coordinator.onSliderPointerDown(
      pointerId: e.pointer,
      normX: nx,
      normY: ny,
      pressure: pressure,
      radiusMajorLaneUnits: radiusLaneUnits,
    );
    _emitCallback();
  }

  void _onPointerMove(PointerMoveEvent e) {
    final w = _cachedWidth;
    final h = _cachedHeight;
    final nx = (e.localPosition.dx / w).clamp(0.0, 1.0);
    // Keep unclamped negative normY on move so upward swipes out of the
    // sensing zone seamlessly trigger `AirInputMode.sliderSwipeUp`.
    final ny = h > 0 ? (e.localPosition.dy / h) : 0.0;
    final laneW = w / GroundSliderEngine.laneCount;
    final radiusLaneUnits = laneW > 0 ? e.radiusMajor / laneW : 0.0;
    final aspect = h > 0 ? (w / h) : 3.5;
    final pressure = e.pressureMax > e.pressureMin
        ? (e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin)
        : 1.0;
    widget.coordinator.onSliderPointerMove(
      pointerId: e.pointer,
      normX: nx,
      normY: ny,
      pressure: pressure,
      radiusMajorLaneUnits: radiusLaneUnits,
      aspectRatioWidthOverHeight: aspect,
    );
    _emitCallback();
  }

  void _onPointerUp(PointerUpEvent e) {
    widget.coordinator.onSliderPointerUp(pointerId: e.pointer);
    _emitCallback();
  }

  void _onPointerCancel(PointerCancelEvent e) {
    widget.coordinator.onSliderPointerUp(
      pointerId: e.pointer,
      immediate: true,
    );
    _emitCallback();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.hasBoundedWidth && constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final availH =
            constraints.hasBoundedHeight && constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : MediaQuery.sizeOf(context).height;
        final rect = HiddenImmersiveTouchpad.computeTouchRect(
          Size(availW, availH),
          widthRatio: widget.widthRatio,
          heightRatio: widget.heightRatio,
          bottomOffsetRatio: widget.bottomOffsetRatio,
          topSafeClearance: widget.topSafeClearance,
        );
        _cachedWidth = math.max(1.0, rect.width);
        _cachedHeight = math.max(1.0, rect.height);

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: rect.left,
              top: rect.top,
              width: rect.width,
              height: rect.height,
              child: Listener(
                key: _zoneKey,
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onPointerDown,
                onPointerMove: _onPointerMove,
                onPointerUp: _onPointerUp,
                onPointerCancel: _onPointerCancel,
                child: const SizedBox.expand(
                  key: Key('hidden_immersive_touchpad_zone'),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Non-interactive visual guide & live pause-menu preview overlay for
/// [HiddenImmersiveTouchpad].
///
/// - When [interactivePreview] is `false` (live gameplay with
///   `showHiddenTouchpadGuide == true`), paints ultra-faint 15% opacity corner
///   brackets and subtle 16-lane boundary hairlines.
/// - When [interactivePreview] is `true` (Pause Console open while in hidden
///   touchpad mode), paints a clear translucent cyan sensing frame, 16-lane
///   vertical grid, horizontal `JUDGE LINE` height marker, and live `W / H / BTM / LINE`
///   percentage badge so players see exact touch bounds while tuning parameters.
class HiddenTouchpadPreviewOverlay extends StatelessWidget {
  const HiddenTouchpadPreviewOverlay({
    super.key,
    required this.settings,
    this.topSafeClearance = 0.0,
    this.interactivePreview = false,
  });

  final GameplaySettings settings;
  final double topSafeClearance;
  final bool interactivePreview;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          key: const Key('hidden_touchpad_preview_overlay'),
          painter: _HiddenTouchpadPreviewPainter(
            widthRatio: settings.hiddenTouchpadWidthRatio,
            heightRatio: settings.hiddenTouchpadHeightRatio,
            bottomOffsetRatio: settings.hiddenTouchpadBottomOffsetRatio,
            judgeLineBottomRatio: settings.hiddenTouchpadJudgeLineBottomRatio,
            topSafeClearance: topSafeClearance,
            interactivePreview: interactivePreview,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _HiddenTouchpadPreviewPainter extends CustomPainter {
  _HiddenTouchpadPreviewPainter({
    required this.widthRatio,
    required this.heightRatio,
    required this.bottomOffsetRatio,
    required this.judgeLineBottomRatio,
    required this.topSafeClearance,
    required this.interactivePreview,
  });

  final double widthRatio;
  final double heightRatio;
  final double bottomOffsetRatio;
  final double judgeLineBottomRatio;
  final double topSafeClearance;
  final bool interactivePreview;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 1.0 || size.height <= 1.0) return;

    final rect = HiddenImmersiveTouchpad.computeTouchRect(
      size,
      widthRatio: widthRatio,
      heightRatio: heightRatio,
      bottomOffsetRatio: bottomOffsetRatio,
      topSafeClearance: topSafeClearance,
    );

    if (!interactivePreview) {
      // Gameplay subtle guide: 15% opacity corner brackets + faint 16-lane ticks
      final borderPaint = Paint()
        ..color = const Color(0x2600E5FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;
      canvas.drawRect(rect, borderPaint);

      final cornerLen = math.min(20.0, math.min(rect.width, rect.height) * 0.16);
      final cornerPaint = Paint()
        ..color = const Color(0x40FFE100)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.square;

      // Top-left
      canvas.drawLine(rect.topLeft, rect.topLeft + Offset(cornerLen, 0), cornerPaint);
      canvas.drawLine(rect.topLeft, rect.topLeft + Offset(0, cornerLen), cornerPaint);
      // Top-right
      canvas.drawLine(rect.topRight, rect.topRight + Offset(-cornerLen, 0), cornerPaint);
      canvas.drawLine(rect.topRight, rect.topRight + Offset(0, cornerLen), cornerPaint);
      // Bottom-left
      canvas.drawLine(rect.bottomLeft, rect.bottomLeft + Offset(cornerLen, 0), cornerPaint);
      canvas.drawLine(rect.bottomLeft, rect.bottomLeft + Offset(0, -cornerLen), cornerPaint);
      // Bottom-right
      canvas.drawLine(rect.bottomRight, rect.bottomRight + Offset(-cornerLen, 0), cornerPaint);
      canvas.drawLine(rect.bottomRight, rect.bottomRight + Offset(0, -cornerLen), cornerPaint);

      final laneW = rect.width / GroundSliderEngine.laneCount;
      final tickPaint = Paint()
        ..color = const Color(0x2200E5FF)
        ..strokeWidth = 0.8;
      final majorTickPaint = Paint()
        ..color = const Color(0x30FFE100)
        ..strokeWidth = 1.1;
      for (int i = 1; i < GroundSliderEngine.laneCount; i++) {
        final x = rect.left + i * laneW;
        canvas.drawLine(
          Offset(x, rect.top),
          Offset(x, rect.bottom),
          (i % 4 == 0) ? majorTickPaint : tickPaint,
        );
      }
      // Faint horizontal upper/lower row divider
      canvas.drawLine(
        Offset(rect.left, rect.center.dy),
        Offset(rect.right, rect.center.dy),
        tickPaint,
      );
      return;
    }

    // Interactive Pause-Console Live Preview: clear translucent cyan touch frame
    final fillPaint = Paint()
      ..color = const Color(0x2B00E5FF)
      ..style = PaintingStyle.fill;
    canvas.drawRect(rect, fillPaint);

    // 16-lane vertical dividers + upper/lower row midline
    final laneW = rect.width / GroundSliderEngine.laneCount;
    final minorLinePaint = Paint()
      ..color = const Color(0x4500E5FF)
      ..strokeWidth = 0.9;
    final majorLinePaint = Paint()
      ..color = const Color(0x88FFE100)
      ..strokeWidth = 1.4;
    for (int i = 1; i < GroundSliderEngine.laneCount; i++) {
      final x = rect.left + i * laneW;
      canvas.drawLine(
        Offset(x, rect.top),
        Offset(x, rect.bottom),
        (i % 4 == 0) ? majorLinePaint : minorLinePaint,
      );
    }
    canvas.drawLine(
      Offset(rect.left, rect.center.dy),
      Offset(rect.right, rect.center.dy),
      Paint()
        ..color = const Color(0x55FFFFFF)
        ..strokeWidth = 1.0,
    );

    // Crisp outer neon cyan border + yellow arcade corner brackets
    canvas.drawRect(
      rect,
      Paint()
        ..color = const Color(0xE000E5FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );
    final cornerLen = math.min(26.0, math.min(rect.width, rect.height) * 0.18);
    final bracketPaint = Paint()
      ..color = const Color(0xFFFFE100)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.square;
    canvas.drawLine(rect.topLeft, rect.topLeft + Offset(cornerLen, 0), bracketPaint);
    canvas.drawLine(rect.topLeft, rect.topLeft + Offset(0, cornerLen), bracketPaint);
    canvas.drawLine(rect.topRight, rect.topRight + Offset(-cornerLen, 0), bracketPaint);
    canvas.drawLine(rect.topRight, rect.topRight + Offset(0, cornerLen), bracketPaint);
    canvas.drawLine(rect.bottomLeft, rect.bottomLeft + Offset(cornerLen, 0), bracketPaint);
    canvas.drawLine(rect.bottomLeft, rect.bottomLeft + Offset(0, -cornerLen), bracketPaint);
    canvas.drawLine(rect.bottomRight, rect.bottomRight + Offset(-cornerLen, 0), bracketPaint);
    canvas.drawLine(rect.bottomRight, rect.bottomRight + Offset(0, -cornerLen), bracketPaint);

    // Horizontal JUDGE LINE height indicator matching HighwayProjection.judgeY
    final clampedLineRatio =
        ChuniLayoutMath.clampHiddenTouchpadJudgeLineBottomRatio(
      judgeLineBottomRatio,
    );
    final hudClearance = (size.height * 0.135).clamp(44.0, 128.0);
    final minAllowedJudgeY = math.min(
      size.height - 4.0,
      math.min(hudClearance + 48.0, size.height * 0.50),
    );
    final judgeY = (size.height * (1.0 - clampedLineRatio))
        .clamp(minAllowedJudgeY, size.height - 4.0)
        .toDouble();

    canvas.drawLine(
      Offset(0, judgeY),
      Offset(size.width, judgeY),
      Paint()
        ..color = const Color(0xCCFFE100)
        ..strokeWidth = 2.2,
    );

    final judgeTag = 'JUDGE LINE ${(clampedLineRatio * 100).round()}%';
    _paintTagPill(
      canvas,
      text: judgeTag,
      anchor: Offset(12, math.max(8.0, judgeY - 22.0)),
      bgColor: const Color(0xE60F1B33),
      borderColor: const Color(0xFFFFE100),
      textColor: const Color(0xFFFFE885),
    );

    // Live percentage dimension readout pill: W / H / BTM / LINE
    final dimsText =
        'HIDDEN TOUCHPAD  W ${(widthRatio * 100).round()}% · H ${(heightRatio * 100).round()}% · BTM ${(bottomOffsetRatio * 100).round()}% · LINE ${(clampedLineRatio * 100).round()}%';
    final pillY = rect.top >= 30.0 ? rect.top - 24.0 : rect.top + 8.0;
    _paintTagPill(
      canvas,
      text: dimsText,
      anchor: Offset(math.max(12.0, rect.left + 8.0), pillY),
      bgColor: const Color(0xE6082038),
      borderColor: const Color(0xFF00E5FF),
      textColor: const Color(0xFFE0F9FF),
    );
  }

  static void _paintTagPill(
    Canvas canvas, {
    required String text,
    required Offset anchor,
    required Color bgColor,
    required Color borderColor,
    required Color textColor,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: textColor,
          fontSize: 10.5,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.6,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final pillRect = Rect.fromLTWH(
      anchor.dx,
      anchor.dy,
      tp.width + 14.0,
      tp.height + 6.0,
    );
    final rrect = RRect.fromRectAndRadius(pillRect, const Radius.circular(4));
    canvas.drawRRect(rrect, Paint()..color = bgColor);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    tp.paint(canvas, Offset(pillRect.left + 7.0, pillRect.top + 3.0));
  }

  @override
  bool shouldRepaint(covariant _HiddenTouchpadPreviewPainter oldDelegate) =>
      oldDelegate.widthRatio != widthRatio ||
      oldDelegate.heightRatio != heightRatio ||
      oldDelegate.bottomOffsetRatio != bottomOffsetRatio ||
      oldDelegate.judgeLineBottomRatio != judgeLineBottomRatio ||
      oldDelegate.topSafeClearance != topSafeClearance ||
      oldDelegate.interactivePreview != interactivePreview;
}

/// Composite interactive surface combining desktop keyboard capture,
/// optional top-zone 6-band Air sensors, and either the classic bottom
/// brushed-metal 32-cell Ground Slider or the zero-space [HiddenImmersiveTouchpad].
class ChuniInputSurface extends StatelessWidget {
  const ChuniInputSurface({
    super.key,
    required this.coordinator,
    required this.settings,
    required this.child,
    this.autofocus = true,
    this.showKeyHints = false,
    this.showLaneNumbers = false,
    this.autoHighlightLaneMask16 = 0,
    this.autoAirMask6 = 0,
    this.autoAirMotion = 0,
    this.topSafeClearance = 0.0,
    this.showHiddenTouchpadPreview = false,
    this.suppressHiddenTouchpadGuide = false,
  });

  final ChuniInputCoordinator coordinator;
  final GameplaySettings settings;
  final Widget child;
  final bool autofocus;
  final bool showKeyHints;
  final bool showLaneNumbers;
  final int autoHighlightLaneMask16;
  final int autoAirMask6;
  final int autoAirMotion;
  final double topSafeClearance;
  final bool showHiddenTouchpadPreview;
  final bool suppressHiddenTouchpadGuide;

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: autofocus,
      onKeyEvent: (_, event) {
        final handled = coordinator.handleKeyEvent(event);
        return handled ? KeyEventResult.handled : KeyEventResult.ignored;
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final totalW = constraints.maxWidth;
          final totalH = constraints.maxHeight;

          if (settings.hiddenTouchpadMode) {
            final touchRect = HiddenImmersiveTouchpad.computeTouchRect(
              Size(totalW, totalH),
              widthRatio: settings.hiddenTouchpadWidthRatio,
              heightRatio: settings.hiddenTouchpadHeightRatio,
              bottomOffsetRatio: settings.hiddenTouchpadBottomOffsetRatio,
              topSafeClearance: topSafeClearance,
            );
            final airTopH = math.max(0.0, touchRect.top - topSafeClearance);
            final showOverlay = showHiddenTouchpadPreview ||
                (settings.showHiddenTouchpadGuide &&
                    !suppressHiddenTouchpadGuide);

            return Stack(
              fit: StackFit.expand,
              children: [
                // Main 100%-height 3D highway / stage visual layer (0px slider space).
                child,
                // Upper-screen 6-band infrared Air zone above the hidden touchpad.
                if (!settings.autoAir &&
                    settings.airInputMode == AirInputMode.topZone &&
                    airTopH > 8.0)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: topSafeClearance,
                    height: airTopH,
                    child: AirTopZoneWidget(
                      airController: coordinator.air,
                      transparentOverlay: true,
                      showLabels: true,
                    ),
                  ),
                // Zero-space transparent 16x2 multi-touch sensing layer.
                HiddenImmersiveTouchpad(
                  coordinator: coordinator,
                  widthRatio: settings.hiddenTouchpadWidthRatio,
                  heightRatio: settings.hiddenTouchpadHeightRatio,
                  bottomOffsetRatio: settings.hiddenTouchpadBottomOffsetRatio,
                  topSafeClearance: topSafeClearance,
                ),
                // Optional subtle guide or live interactive preview box.
                if (showOverlay)
                  HiddenTouchpadPreviewOverlay(
                    settings: settings,
                    topSafeClearance: topSafeClearance,
                    interactivePreview: showHiddenTouchpadPreview,
                  ),
              ],
            );
          }

          final sliderH = ChuniLayoutMath.resolveSliderHeight(
            totalH,
            settings.sliderHeightRatio,
          );
          final topZoneH = math.max(0.0, totalH - sliderH);

          return Stack(
            fit: StackFit.expand,
            children: [
              // Main 3D highway / stage visual layer.
              child,
              // Optional upper-screen 6-band infrared touch zone.
              if (settings.airInputMode == AirInputMode.topZone)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: topZoneH,
                  child: AirTopZoneWidget(
                    airController: coordinator.air,
                    transparentOverlay: true,
                    showLabels: true,
                  ),
                ),
              // Bottom brushed-metal 32-cell Ground Slider deck.
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: sliderH,
                child: GroundSliderWidget(
                  coordinator: coordinator,
                  height: sliderH,
                  heightRatio: settings.sliderHeightRatio,
                  widthRatio: settings.sliderWidthRatio,
                  showKeyHints: showKeyHints,
                  showLaneNumbers: showLaneNumbers,
                  autoHighlightLaneMask16: autoHighlightLaneMask16,
                  autoAirMask6: autoAirMask6,
                  autoAirMotion: autoAirMotion,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
