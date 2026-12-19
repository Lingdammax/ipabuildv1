import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../core_types/core_types.dart';
import 'air_input_controller.dart';
import 'ground_slider_engine.dart';

/// Coalesces high-frequency [Listenable] bursts (e.g. 240Hz-480Hz unbuffered
/// touch streams on non-gameplay screens or widget tests) into at most ONE
/// visual repaint notification per VSync frame.
class _VsyncCoalescedListenable extends ChangeNotifier {
  _VsyncCoalescedListenable(this._source) {
    _source.addListener(_onSourceChanged);
  }

  final Listenable _source;
  int? _frameCallbackId;
  bool _disposed = false;

  void _onSourceChanged() {
    if (_disposed || _frameCallbackId != null) return;
    _frameCallbackId = SchedulerBinding.instance.scheduleFrameCallback(_onFrame);
  }

  void _onFrame(Duration _) {
    _frameCallbackId = null;
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _source.removeListener(_onSourceChanged);
    final cbId = _frameCallbackId;
    if (cbId != null) {
      _frameCallbackId = null;
      SchedulerBinding.instance.cancelFrameCallbackWithId(cbId);
    }
    super.dispose();
  }
}

/// State-gated VSync repaint proxy for [GroundSliderWidget] when driven by an
/// external gameplay VSync [Listenable] (e.g. `GameplayFrameNotifier`).
///
/// Forwards VSync ticks to [CustomPainter] ONLY when active touches, decaying
/// afterglow intensities, AutoPlay/hit LEDs, external LEDs, or Air bezels are
/// active or transitioning, avoiding redundant GPU rasterization on idle frames.
class _SliderVsyncRepaintProxy extends ChangeNotifier {
  _SliderVsyncRepaintProxy({
    required this.externalTick,
    required this.coordinator,
    required this.autoHighlightLaneMask16,
    required this.autoHighlightLaneMask16Provider,
    required this.autoAirMask6,
    required this.autoAirMask6Provider,
    required this.autoAirMotion,
    required this.autoAirMotionProvider,
    required this.externalLedRgb96,
  }) {
    externalTick.addListener(_onTick);
  }

  final Listenable externalTick;
  ChuniInputCoordinator coordinator;
  int autoHighlightLaneMask16;
  int Function()? autoHighlightLaneMask16Provider;
  int autoAirMask6;
  int Function()? autoAirMask6Provider;
  int autoAirMotion;
  int Function()? autoAirMotionProvider;
  Uint8List? externalLedRgb96;

  bool _synced = false;
  int _lastSliderMask32 = 0;
  int _lastAutoMask16 = 0;
  int _lastAirMask6 = 0;
  int _lastAirMotion = 0;
  int _lastPointerCount = 0;
  bool _lastHadCellIntensity = false;
  bool _lastHadLedRgb = false;
  bool _disposed = false;

  void updateConfig({
    required ChuniInputCoordinator coordinator,
    required int autoHighlightLaneMask16,
    required int Function()? autoHighlightLaneMask16Provider,
    required int autoAirMask6,
    required int Function()? autoAirMask6Provider,
    required int autoAirMotion,
    required int Function()? autoAirMotionProvider,
    required Uint8List? externalLedRgb96,
  }) {
    this.coordinator = coordinator;
    this.autoHighlightLaneMask16 = autoHighlightLaneMask16;
    this.autoHighlightLaneMask16Provider = autoHighlightLaneMask16Provider;
    this.autoAirMask6 = autoAirMask6;
    this.autoAirMask6Provider = autoAirMask6Provider;
    this.autoAirMotion = autoAirMotion;
    this.autoAirMotionProvider = autoAirMotionProvider;
    this.externalLedRgb96 = externalLedRgb96;
    _synced = false;
  }

  void _onTick() {
    if (_disposed) return;
    final slider = coordinator.slider;
    final sliderMask32 = slider.currentSliderMask32();
    final autoMask16 =
        autoHighlightLaneMask16Provider?.call() ?? autoHighlightLaneMask16;
    final autoAir = autoAirMask6Provider?.call() ?? autoAirMask6;
    final autoMotion = autoAirMotionProvider?.call() ?? autoAirMotion;
    final airMask6 = coordinator.air.currentAirMask6() | autoAir;
    final rawAirMotion = coordinator.air.currentAirMotion();
    final airMotion = rawAirMotion != 0 ? rawAirMotion : autoMotion;
    final pointerCount = slider.activePointerCount;
    final hasLedRgb = externalLedRgb96 != null || slider.hasExternalLedRgb;

    bool hasCellIntensity = false;
    final intensities = slider.cellIntensities;
    for (int i = 0; i < intensities.length; i++) {
      if (intensities[i] > 0) {
        hasCellIntensity = true;
        break;
      }
    }

    final needsRepaint = !_synced ||
        pointerCount > 0 ||
        _lastPointerCount > 0 ||
        hasCellIntensity ||
        _lastHadCellIntensity ||
        hasLedRgb ||
        _lastHadLedRgb ||
        sliderMask32 != _lastSliderMask32 ||
        autoMask16 != _lastAutoMask16 ||
        airMask6 != _lastAirMask6 ||
        airMotion != _lastAirMotion;

    _synced = true;
    _lastSliderMask32 = sliderMask32;
    _lastAutoMask16 = autoMask16;
    _lastAirMask6 = airMask6;
    _lastAirMotion = airMotion;
    _lastPointerCount = pointerCount;
    _lastHadCellIntensity = hasCellIntensity;
    _lastHadLedRgb = hasLedRgb;

    if (needsRepaint) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    externalTick.removeListener(_onTick);
    super.dispose();
  }
}

/// State-gated VSync repaint proxy for [AirTopZoneWidget] when driven by an
/// external gameplay VSync [Listenable]. Prevents re-rasterizing the full-width
/// top Air [RepaintBoundary] when `(airMask6, airMotion)` have not changed.
class _AirTopZoneVsyncRepaintProxy extends ChangeNotifier {
  _AirTopZoneVsyncRepaintProxy({
    required this.externalTick,
    required this.airController,
  }) {
    externalTick.addListener(_onTick);
  }

  final Listenable externalTick;
  AirInputController airController;

  bool _synced = false;
  int _lastAirMask6 = -1;
  int _lastAirMotion = 0;
  bool _disposed = false;

  void updateController(AirInputController controller) {
    if (airController == controller) return;
    airController = controller;
    _synced = false;
  }

  void _onTick() {
    if (_disposed) return;
    final mask6 = airController.currentAirMask6();
    final motion = airController.currentAirMotion();
    if (!_synced || mask6 != _lastAirMask6 || motion != _lastAirMotion) {
      _synced = true;
      _lastAirMask6 = mask6;
      _lastAirMotion = motion;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    externalTick.removeListener(_onTick);
    super.dispose();
  }
}

/// Pre-baked static slider deck image, reusable vertical cell-glow shaders, and
/// pre-baked radial touch halo sprite owned by [_GroundSliderWidgetState] so
/// GPU textures are deterministically disposed on unmount or resize.
class _GroundSliderDeckCache {
  static const _upperKeyLabels = ['A', 'S', 'D', 'F', 'G', 'H', 'J', 'K'];
  static const _lowerKeyLabels = ['Z', 'X', 'C', 'V', 'B', 'N', 'M', ','];
  static const int _touchHaloTexSize = 96;
  static const Rect touchHaloSrcRect = Rect.fromLTWH(
    0,
    0,
    _touchHaloTexSize * 1.0,
    _touchHaloTexSize * 1.0,
  );

  static final List<TextPainter> laneNumberPainters = List<TextPainter>.generate(
    GroundSliderEngine.laneCount,
    (lane) => TextPainter(
      text: TextSpan(
        text: '${lane + 1}',
        style: const TextStyle(
          color: Color(0xB80B0D11),
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(),
    growable: false,
  );

  ui.Image? _staticDeckImage;
  Size _cachedSize = Size.zero;
  double _cachedDpr = 0.0;
  bool _cachedShowKeyHints = false;
  bool _cachedShowLaneNumbers = false;

  ui.Shader? _row0GlowShader;
  ui.Shader? _row1GlowShader;
  Size _shaderSize = Size.zero;

  ui.Image? _touchHaloImage;
  bool _disposed = false;

  ui.Image? ensureStaticDeck({
    required Size size,
    required double dpr,
    required bool showKeyHints,
    required bool showLaneNumbers,
  }) {
    if (_disposed || size.width <= 0 || size.height <= 0) return null;
    final effectiveDpr = dpr.clamp(1.0, 2.0);
    if (_staticDeckImage != null &&
        _cachedSize == size &&
        _cachedDpr == effectiveDpr &&
        _cachedShowKeyHints == showKeyHints &&
        _cachedShowLaneNumbers == showLaneNumbers) {
      return _staticDeckImage;
    }

    final physW = math.max(1, (size.width * effectiveDpr).round());
    final physH = math.max(1, (size.height * effectiveDpr).round());
    final recorder = ui.PictureRecorder();
    final recordCanvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, physW.toDouble(), physH.toDouble()),
    );
    recordCanvas.scale(effectiveDpr, effectiveDpr);
    paintStaticDeck(
      recordCanvas,
      size,
      showKeyHints: showKeyHints,
      showLaneNumbers: showLaneNumbers,
    );
    final picture = recorder.endRecording();
    try {
      final baked = picture.toImageSync(physW, physH);
      final prev = _staticDeckImage;
      _staticDeckImage = baked;
      _cachedSize = size;
      _cachedDpr = effectiveDpr;
      _cachedShowKeyHints = showKeyHints;
      _cachedShowLaneNumbers = showLaneNumbers;
      prev?.dispose();
      return baked;
    } catch (_) {
      return null;
    } finally {
      picture.dispose();
    }
  }

  void ensureRowGlowShaders(Size size, double deckTop, double rowH) {
    if (_shaderSize == size &&
        _row0GlowShader != null &&
        _row1GlowShader != null) {
      return;
    }
    const glowGrad = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[
        Color(0xFFFFF5A0),
        Color(0xB8FFE100),
        Color(0x6BFF7A00),
      ],
    );
    final row0Rect = Rect.fromLTWH(0, deckTop + 1.4, 1.0, math.max(2.0, rowH - 2.8));
    final row1Rect =
        Rect.fromLTWH(0, deckTop + rowH + 1.4, 1.0, math.max(2.0, rowH - 2.8));
    _row0GlowShader = glowGrad.createShader(row0Rect);
    _row1GlowShader = glowGrad.createShader(row1Rect);
    _shaderSize = size;
  }

  ui.Shader? rowGlowShaderFor(int row) =>
      row == 0 ? _row0GlowShader : _row1GlowShader;

  ui.Image? ensureTouchHaloImage() {
    if (_disposed) return null;
    if (_touchHaloImage != null) return _touchHaloImage;
    const double sz = _touchHaloTexSize * 1.0;
    const double half = sz * 0.5;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, sz, sz));
    final paint = Paint()
      ..shader = const RadialGradient(
        colors: <Color>[
          Color(0xE8FFFFFF),
          Color(0x90FFE100),
          Color(0x28FF8F00),
          Color(0x00000000),
        ],
        stops: <double>[0.0, 0.32, 0.68, 1.0],
      ).createShader(const Rect.fromLTWH(0, 0, sz, sz));
    canvas.drawCircle(const Offset(half, half), half, paint);
    final picture = recorder.endRecording();
    try {
      _touchHaloImage = picture.toImageSync(_touchHaloTexSize, _touchHaloTexSize);
      return _touchHaloImage;
    } catch (_) {
      return null;
    } finally {
      picture.dispose();
    }
  }

  /// Renders all static slider deck elements (brushed titanium chassis, idle
  /// LED trough, 32 unlit capacitive tiles, row split bar, 17 idle metallic
  /// dividers, acrylic glass sheen, idle Air bezel strips, and optional labels).
  static void paintStaticDeck(
    Canvas canvas,
    Size size, {
    required bool showKeyHints,
    required bool showLaneNumbers,
  }) {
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

    // 2. Top 16-Lane Bezel Bar + Idle Smoked Dark-Amber LED Trough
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
    final idleLedPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0x668C7026), Color(0x524A3A14)],
      ).createShader(Rect.fromLTWH(0, ledTop, 1.0, ledH));
    final idleLedSpecPaint = Paint()
      ..color = const Color(0x38FFF8E1)
      ..strokeWidth = 1.0;

    for (int lane = 0; lane < GroundSliderEngine.laneCount; lane++) {
      final segRect = Rect.fromLTWH(
        trackLeft + lane * laneW + 2.2,
        ledTop,
        math.max(2.0, laneW - 4.4),
        ledH,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(segRect, const Radius.circular(2)),
        idleLedPaint,
      );
      canvas.drawLine(
        Offset(segRect.left + 2, segRect.top + 1.2),
        Offset(segRect.right - 2, segRect.top + 1.2),
        idleLedSpecPaint,
      );
    }

    // Bezel bottom shadow seam
    canvas.drawLine(
      Offset(0, bezelH),
      Offset(size.width, bezelH),
      Paint()
        ..color = const Color(0xCC06070A)
        ..strokeWidth = 1.6,
    );

    // 3. 32 Unlit Recessed Brushed Dark-Titanium & Smoked-Acrylic Tiles
    final cellPaint = Paint();
    final cellSpecPaint = Paint()
      ..color = const Color(0x1EFFFFFF)
      ..strokeWidth = 1.0;
    for (int row = 0; row < GroundSliderEngine.rowCount; row++) {
      final top = deckTop + row * rowH;
      final sampleRect =
          Rect.fromLTWH(0, top + 1.4, 1.0, math.max(2.0, rowH - 2.8));
      final evenShader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Color(0xFF1D222D),
          Color(0xFF252C3A),
          Color(0xFF131720),
        ],
      ).createShader(sampleRect);
      final oddShader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Color(0xFF181D27),
          Color(0xFF202633),
          Color(0xFF10141C),
        ],
      ).createShader(sampleRect);

      for (int lane = 0; lane < GroundSliderEngine.laneCount; lane++) {
        final left = trackLeft + lane * laneW;
        final cellRect = Rect.fromLTWH(
          left + 1.6,
          top + 1.4,
          math.max(2.0, laneW - 3.2),
          math.max(2.0, rowH - 2.8),
        );
        cellPaint.shader = lane.isEven ? evenShader : oddShader;
        canvas.drawRRect(
          RRect.fromRectAndRadius(cellRect, const Radius.circular(3)),
          cellPaint,
        );
        canvas.drawLine(
          Offset(cellRect.left + 2, cellRect.top + 1),
          Offset(cellRect.right - 2, cellRect.top + 1),
          cellSpecPaint,
        );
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

    // 5. 17 Idle Metallic Bevel & Golden LED Divider Bars
    final bevelDarkPaint = Paint()..color = const Color(0xCC0D1016);
    final bevelSpecPaint = Paint()
      ..color = const Color(0x30FFFFFF)
      ..strokeWidth = 0.8;
    final octaveGlowPaint = Paint()
      ..blendMode = BlendMode.plus
      ..color = const Color(0xFFFFD600).withValues(alpha: 0.16)
      ..strokeWidth = 5.5;
    final idlePipePaint = Paint();

    for (int i = 0; i <= GroundSliderEngine.laneCount; i++) {
      final x = trackLeft + i * laneW;
      final isOctave = (i % 2) == 0;
      final bevelW = isOctave ? 5.2 : 3.2;

      bevelDarkPaint.strokeWidth = bevelW;
      canvas.drawLine(Offset(x, deckTop), Offset(x, size.height), bevelDarkPaint);
      canvas.drawLine(
        Offset(x - bevelW * 0.42, deckTop),
        Offset(x - bevelW * 0.42, size.height),
        bevelSpecPaint,
      );

      if (isOctave) {
        canvas.drawLine(
          Offset(x, deckTop + 1),
          Offset(x, size.height - 1),
          octaveGlowPaint,
        );
      }

      idlePipePaint
        ..color = (isOctave ? const Color(0xFFFFD54F) : const Color(0xFFFFB300))
            .withValues(alpha: isOctave ? 0.82 : 0.40)
        ..strokeWidth = isOctave ? 2.5 : 1.4;
      canvas.drawLine(Offset(x, deckTop), Offset(x, size.height), idlePipePaint);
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

    // 7. Idle Left & Right 6-Segment Air IR Sensor Indicator Strips
    final stripW = math.max(4.0, bezelW - 4.0);
    _paintIdleAirBezelStrip(
      canvas,
      Rect.fromLTWH(2.0, deckTop + 6.0, stripW, deckH - 12.0),
    );
    _paintIdleAirBezelStrip(
      canvas,
      Rect.fromLTWH(size.width - stripW - 2.0, deckTop + 6.0, stripW, deckH - 12.0),
    );

    // 8. Optional desktop keyboard hints & idle lane numbers baked once!
    if (showKeyHints) {
      for (int pair = 0; pair < 8; pair++) {
        final pairCenterX = trackLeft + (pair * 2 + 1) * laneW;
        _drawStaticCenteredLabel(
          canvas,
          _upperKeyLabels[pair],
          Offset(pairCenterX, deckTop + rowH * 0.5),
          color: const Color(0x48FFF8E1),
          fontSize: 11.5,
        );
        _drawStaticCenteredLabel(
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
        final tp = laneNumberPainters[lane];
        final center = Offset(trackLeft + (lane + 0.5) * laneW, bezelH * 0.5);
        tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
      }
    }
  }

  static void _paintIdleAirBezelStrip(Canvas canvas, Rect stripRect) {
    if (stripRect.height < 18.0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(stripRect, const Radius.circular(3)),
      Paint()..color = const Color(0xCC0A0D12),
    );
    const segments = 6;
    const segGap = 2.0;
    final segH = (stripRect.height - segGap * (segments + 1)) / segments;
    final idleSegPaint = Paint()..color = const Color(0x45FFB300);

    for (int i = 0; i < segments; i++) {
      final segRect = Rect.fromLTWH(
        stripRect.left + 1.4,
        stripRect.top + segGap + i * (segH + segGap),
        math.max(2.0, stripRect.width - 2.8),
        math.max(2.0, segH),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(segRect, const Radius.circular(1.5)),
        idleSegPaint,
      );
    }
  }

  static void _drawStaticCenteredLabel(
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

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _staticDeckImage?.dispose();
    _staticDeckImage = null;
    _touchHaloImage?.dispose();
    _touchHaloImage = null;
    _row0GlowShader = null;
    _row1GlowShader = null;
    _cachedSize = Size.zero;
    _shaderSize = Size.zero;
  }
}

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
    this.autoHighlightLaneMask16Provider,
    this.autoAirMask6 = 0,
    this.autoAirMask6Provider,
    this.autoAirMotion = 0,
    this.autoAirMotionProvider,
    this.repaintListenable,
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

  /// Optional zero-allocation live getter for [autoHighlightLaneMask16] read on
  /// each VSync repaint without rebuilding [GroundSliderWidget].
  final int Function()? autoHighlightLaneMask16Provider;

  /// Optional Air IR mask overlay for AutoPlay / showcase visual feedback.
  final int autoAirMask6;

  /// Optional zero-allocation live getter for [autoAirMask6].
  final int Function()? autoAirMask6Provider;

  /// Optional Air motion overlay (`+1` up / `-1` down) for AutoPlay / showcase.
  final int autoAirMotion;

  /// Optional zero-allocation live getter for [autoAirMotion].
  final int Function()? autoAirMotionProvider;

  /// Optional external VSync repaint driver (e.g. gameplay `frameNotifier`).
  /// When null, defaults to an internal VSync-coalesced listenable subscribed
  /// to [coordinator] (`<= 1` repaint per VSync frame, zero widget rebuilds).
  final Listenable? repaintListenable;

  /// Optional callback fired whenever a touch event mutates slider state.
  final ValueChanged<InputFrameState>? onInputChanged;

  @override
  State<GroundSliderWidget> createState() => _GroundSliderWidgetState();
}

class _GroundSliderWidgetState extends State<GroundSliderWidget> {
  final GlobalKey _boxKey = GlobalKey();
  final _GroundSliderDeckCache _deckCache = _GroundSliderDeckCache();

  _VsyncCoalescedListenable? _ownedCoalescedRepaint;
  _SliderVsyncRepaintProxy? _externalRepaintProxy;

  @override
  void initState() {
    super.initState();
    _syncRepaintDriver();
  }

  @override
  void didUpdateWidget(covariant GroundSliderWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repaintListenable != widget.repaintListenable ||
        (widget.repaintListenable == null &&
            oldWidget.coordinator != widget.coordinator)) {
      _disposeRepaintDrivers();
      _syncRepaintDriver();
    } else {
      _externalRepaintProxy?.updateConfig(
        coordinator: widget.coordinator,
        autoHighlightLaneMask16: widget.autoHighlightLaneMask16,
        autoHighlightLaneMask16Provider: widget.autoHighlightLaneMask16Provider,
        autoAirMask6: widget.autoAirMask6,
        autoAirMask6Provider: widget.autoAirMask6Provider,
        autoAirMotion: widget.autoAirMotion,
        autoAirMotionProvider: widget.autoAirMotionProvider,
        externalLedRgb96: widget.externalLedRgb96,
      );
    }
  }

  void _syncRepaintDriver() {
    final external = widget.repaintListenable;
    if (external != null) {
      _externalRepaintProxy = _SliderVsyncRepaintProxy(
        externalTick: external,
        coordinator: widget.coordinator,
        autoHighlightLaneMask16: widget.autoHighlightLaneMask16,
        autoHighlightLaneMask16Provider: widget.autoHighlightLaneMask16Provider,
        autoAirMask6: widget.autoAirMask6,
        autoAirMask6Provider: widget.autoAirMask6Provider,
        autoAirMotion: widget.autoAirMotion,
        autoAirMotionProvider: widget.autoAirMotionProvider,
        externalLedRgb96: widget.externalLedRgb96,
      );
    } else {
      _ownedCoalescedRepaint = _VsyncCoalescedListenable(widget.coordinator);
    }
  }

  void _disposeRepaintDrivers() {
    _ownedCoalescedRepaint?.dispose();
    _ownedCoalescedRepaint = null;
    _externalRepaintProxy?.dispose();
    _externalRepaintProxy = null;
  }

  Listenable get _effectiveRepaintListenable =>
      _externalRepaintProxy ?? _ownedCoalescedRepaint!;

  @override
  void dispose() {
    _disposeRepaintDrivers();
    _deckCache.dispose();
    super.dispose();
  }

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

        final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;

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
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _BrushedMetalSliderPainter(
                  coordinator: widget.coordinator,
                  deckCache: _deckCache,
                  devicePixelRatio: dpr,
                  autoHighlightLaneMask16: widget.autoHighlightLaneMask16,
                  autoHighlightLaneMask16Provider:
                      widget.autoHighlightLaneMask16Provider,
                  autoAirMask6: widget.autoAirMask6,
                  autoAirMask6Provider: widget.autoAirMask6Provider,
                  autoAirMotion: widget.autoAirMotion,
                  autoAirMotionProvider: widget.autoAirMotionProvider,
                  externalLedRgb96: widget.externalLedRgb96,
                  showKeyHints: widget.showKeyHints,
                  showLaneNumbers: widget.showLaneNumbers,
                  repaint: _effectiveRepaintListenable,
                ),
                size: Size.infinite,
              ),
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
    required this.coordinator,
    required this.deckCache,
    required this.devicePixelRatio,
    required this.autoHighlightLaneMask16,
    required this.autoHighlightLaneMask16Provider,
    required this.autoAirMask6,
    required this.autoAirMask6Provider,
    required this.autoAirMotion,
    required this.autoAirMotionProvider,
    required this.externalLedRgb96,
    required this.showKeyHints,
    required this.showLaneNumbers,
    super.repaint,
  });

  final ChuniInputCoordinator coordinator;
  final _GroundSliderDeckCache deckCache;
  final double devicePixelRatio;
  final int autoHighlightLaneMask16;
  final int Function()? autoHighlightLaneMask16Provider;
  final int autoAirMask6;
  final int Function()? autoAirMask6Provider;
  final int autoAirMotion;
  final int Function()? autoAirMotionProvider;
  final Uint8List? externalLedRgb96;
  final bool showKeyHints;
  final bool showLaneNumbers;

  // Reusable Paint instances (zero Paint allocations in paint()).
  final Paint _blitPaint = Paint()..filterQuality = FilterQuality.low;
  final Paint _haloBlitPaint = Paint()
    ..blendMode = BlendMode.plus
    ..filterQuality = FilterQuality.low;
  final Paint _ledOuterGlowPaint = Paint()..blendMode = BlendMode.plus;
  final Paint _ledInnerGlowPaint = Paint()..blendMode = BlendMode.plus;
  final Paint _ledCorePaint = Paint();
  final Paint _ledCoreHighlightPaint = Paint();
  final Paint _ledExtIdlePaint = Paint();
  final Paint _cellGlowPaint = Paint()..blendMode = BlendMode.plus;
  final Paint _cellExtOverlayPaint = Paint()..blendMode = BlendMode.plus;
  final Paint _cellStrokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..color = const Color(0xCCFFFDE7);
  final Paint _dividerGlowPaint = Paint()
    ..blendMode = BlendMode.plus
    ..color = const Color(0x7AFFD600)
    ..strokeWidth = 9.5;
  final Paint _dividerPipePaint = Paint()
    ..color = const Color(0xFAFFF8E1)
    ..strokeWidth = 2.8;
  final Paint _airSegGlowPaint = Paint()..blendMode = BlendMode.plus;
  final Paint _airSegCorePaint = Paint();
  final Paint _touchRingPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.6
    ..color = const Color(0xE0FFFDF0);
  final Paint _touchHaloFallbackPaint = Paint()..blendMode = BlendMode.plus;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final slider = coordinator.slider;
    final sliderMask32 = slider.currentSliderMask32();
    final cellIntensities = slider.cellIntensities;
    final autoMask16 =
        autoHighlightLaneMask16Provider?.call() ?? autoHighlightLaneMask16;
    final autoAir = autoAirMask6Provider?.call() ?? autoAirMask6;
    final autoMotion = autoAirMotionProvider?.call() ?? autoAirMotion;
    final airMask6 = coordinator.air.currentAirMask6() | autoAir;
    final rawAirMotion = coordinator.air.currentAirMotion();
    final airMotion = rawAirMotion != 0 ? rawAirMotion : autoMotion;
    final ledRgb96 = externalLedRgb96 ??
        (slider.hasExternalLedRgb ? slider.externalLedRgb96 : null);

    final bezelW = ChuniLayoutMath.resolveAirBezelWidth(size.width);
    final trackLeft = bezelW;
    final trackW = math.max(16.0, size.width - bezelW * 2.0);
    final laneW = trackW / GroundSliderEngine.laneCount;
    final bezelH = (size.height * 0.11).clamp(14.0, 20.0);
    final deckTop = bezelH;
    final deckH = math.max(1.0, size.height - deckTop);
    final rowH = deckH / GroundSliderEngine.rowCount;

    // 1. Blit pre-baked static slider deck in 1 draw call (brushed chassis,
    //    idle LED trough, 32 unlit cells, row split, 17 idle dividers,
    //    acrylic glass sheen, idle Air bezel strips, and static labels).
    final staticDeck = deckCache.ensureStaticDeck(
      size: size,
      dpr: devicePixelRatio,
      showKeyHints: showKeyHints,
      showLaneNumbers: showLaneNumbers,
    );
    if (staticDeck != null) {
      canvas.drawImageRect(
        staticDeck,
        Rect.fromLTWH(
          0,
          0,
          staticDeck.width.toDouble(),
          staticDeck.height.toDouble(),
        ),
        Offset.zero & size,
        _blitPaint,
      );
    } else {
      _GroundSliderDeckCache.paintStaticDeck(
        canvas,
        size,
        showKeyHints: showKeyHints,
        showLaneNumbers: showLaneNumbers,
      );
    }

    final litLaneMask16 =
        GroundSliderEngine.toLaneMask16(sliderMask32) | (autoMask16 & 0xFFFF);

    // 2. Dynamic Lit Top LEDs (2-layer soft additive bloom, zero offscreen blur passes!)
    if (litLaneMask16 != 0 || ledRgb96 != null) {
      final ledTop = bezelH * 0.24;
      final ledH = math.max(5.0, bezelH * 0.50);
      final ledW = math.max(2.0, laneW - 4.4);

      for (int lane = 0; lane < GroundSliderEngine.laneCount; lane++) {
        final lit = (litLaneMask16 & (1 << lane)) != 0;
        Color? extColor;
        if (ledRgb96 != null && (lane * 6 + 2) < ledRgb96.length) {
          final r = ledRgb96[lane * 6];
          final g = ledRgb96[lane * 6 + 1];
          final b = ledRgb96[lane * 6 + 2];
          if ((r | g | b) != 0) extColor = Color.fromARGB(255, r, g, b);
        }

        if (!lit && extColor == null) continue;

        final segRect = Rect.fromLTWH(
          trackLeft + lane * laneW + 2.2,
          ledTop,
          ledW,
          ledH,
        );

        if (lit) {
          final coreCol = extColor ?? const Color(0xFFFFFDF0);
          final haloCol = extColor ?? const Color(0xFFFFE100);
          // 2-layer soft translucent expanded additive glow (0 offscreen blur passes)
          _ledOuterGlowPaint.color = haloCol.withValues(alpha: 0.22);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              segRect.inflate(5.5),
              const Radius.circular(6.5),
            ),
            _ledOuterGlowPaint,
          );
          _ledInnerGlowPaint.color = haloCol.withValues(alpha: 0.46);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              segRect.inflate(2.5),
              const Radius.circular(4.0),
            ),
            _ledInnerGlowPaint,
          );
          // Blazing golden-white LED core
          _ledCorePaint.color = haloCol;
          canvas.drawRRect(
            RRect.fromRectAndRadius(segRect, const Radius.circular(2.5)),
            _ledCorePaint,
          );
          _ledCoreHighlightPaint.color = coreCol.withValues(alpha: 0.90);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(
                segRect.left + 1.0,
                segRect.top + 0.6,
                math.max(1.0, segRect.width - 2.0),
                math.max(1.5, segRect.height * 0.56),
              ),
              const Radius.circular(1.6),
            ),
            _ledCoreHighlightPaint,
          );
          if (showLaneNumbers) {
            final tp = _GroundSliderDeckCache.laneNumberPainters[lane];
            final cx = trackLeft + (lane + 0.5) * laneW;
            tp.paint(canvas, Offset(cx - tp.width / 2, bezelH * 0.5 - tp.height / 2));
          }
        } else if (extColor != null) {
          _ledExtIdlePaint.color = extColor;
          canvas.drawRRect(
            RRect.fromRectAndRadius(segRect, const Radius.circular(2)),
            _ledExtIdlePaint,
          );
          if (showLaneNumbers) {
            final tp = _GroundSliderDeckCache.laneNumberPainters[lane];
            final cx = trackLeft + (lane + 0.5) * laneW;
            tp.paint(canvas, Offset(cx - tp.width / 2, bezelH * 0.5 - tp.height / 2));
          }
        }
      }
    }

    // 3. Dynamic Lit 32-Cell Capacitive Backlights & External RGB Overlays
    bool anyCellActive = litLaneMask16 != 0 || ledRgb96 != null;
    if (!anyCellActive) {
      for (int c = 0; c < cellIntensities.length; c++) {
        if (cellIntensities[c] > 5) {
          anyCellActive = true;
          break;
        }
      }
    }

    if (anyCellActive) {
      deckCache.ensureRowGlowShaders(size, deckTop, rowH);
      final cellW = math.max(2.0, laneW - 3.2);
      final cellH = math.max(2.0, rowH - 2.8);

      for (int lane = 0; lane < GroundSliderEngine.laneCount; lane++) {
        final autoLit = (autoMask16 & (1 << lane)) != 0;
        final left = trackLeft + lane * laneW;

        for (int row = 0; row < GroundSliderEngine.rowCount; row++) {
          final cellIdx = lane * 2 + row;
          final rawIntensity = cellIdx < cellIntensities.length
              ? (cellIntensities[cellIdx] / 255.0).clamp(0.0, 1.0)
              : 0.0;
          final intensity = autoLit ? math.max(rawIntensity, 0.82) : rawIntensity;

          Color? extLedColor;
          if (ledRgb96 != null && (cellIdx * 3 + 2) < ledRgb96.length) {
            final r = ledRgb96[cellIdx * 3];
            final g = ledRgb96[cellIdx * 3 + 1];
            final b = ledRgb96[cellIdx * 3 + 2];
            if ((r | g | b) != 0) {
              extLedColor = Color.fromARGB(255, r, g, b);
            }
          }

          if (intensity <= 0.02 && extLedColor == null) continue;

          final top = deckTop + row * rowH;
          final cellRect = Rect.fromLTWH(left + 1.6, top + 1.4, cellW, cellH);
          final cellRRect =
              RRect.fromRectAndRadius(cellRect, const Radius.circular(3));

          if (extLedColor != null) {
            _cellExtOverlayPaint.color = extLedColor.withValues(alpha: 0.56);
            canvas.drawRRect(cellRRect, _cellExtOverlayPaint);
          }

          if (intensity > 0.02) {
            final alpha = (0.24 + 0.70 * intensity).clamp(0.0, 0.94);
            if (extLedColor == null) {
              _cellGlowPaint
                ..shader = deckCache.rowGlowShaderFor(row)
                ..color = Color.fromARGB(
                  (alpha * 255).round().clamp(0, 255),
                  255,
                  255,
                  255,
                );
              canvas.drawRRect(cellRRect, _cellGlowPaint);
            } else {
              _cellExtOverlayPaint.color =
                  extLedColor.withValues(alpha: alpha * 0.76);
              canvas.drawRRect(cellRRect, _cellExtOverlayPaint);
            }

            final isPressed = (sliderMask32 & (1 << cellIdx)) != 0;
            if (isPressed || autoLit) {
              canvas.drawRRect(cellRRect, _cellStrokePaint);
            }
          }
        }
      }
    }

    // 4. Dynamic Lit Divider Bars (only dividers adjacent to a lit lane)
    if (litLaneMask16 != 0) {
      for (int i = 0; i <= GroundSliderEngine.laneCount; i++) {
        final leftLit = i > 0 && ((litLaneMask16 & (1 << (i - 1))) != 0);
        final rightLit = i < GroundSliderEngine.laneCount &&
            ((litLaneMask16 & (1 << i)) != 0);
        if (!leftLit && !rightLit) continue;

        final x = trackLeft + i * laneW;
        canvas.drawLine(
          Offset(x, deckTop + 1),
          Offset(x, size.height - 1),
          _dividerGlowPaint,
        );
        canvas.drawLine(
          Offset(x, deckTop),
          Offset(x, size.height),
          _dividerPipePaint,
        );
      }
    }

    // 5. Dynamic Lit Left & Right 6-Segment Air IR Bezel Segments
    if (airMask6 != 0) {
      final stripW = math.max(4.0, bezelW - 4.0);
      final stripH = deckH - 12.0;
      if (stripH >= 18.0) {
        _paintLitAirBezelSegments(
          canvas,
          Rect.fromLTWH(2.0, deckTop + 6.0, stripW, stripH),
          airMask6,
          airMotion,
        );
        _paintLitAirBezelSegments(
          canvas,
          Rect.fromLTWH(size.width - stripW - 2.0, deckTop + 6.0, stripW, stripH),
          airMask6,
          airMotion,
        );
      }
    }

    // 6. Real-time multi-finger touch halos (read slider.activePointers directly,
    //    ZERO .toList() allocation and ZERO per-pointer RadialGradient shader!)
    if (slider.activePointerCount > 0) {
      final haloImg = deckCache.ensureTouchHaloImage();
      final radius = math.max(laneW * 0.92, 28.0);

      for (final p in slider.activePointers) {
        final center = Offset(trackLeft + p.normX * trackW, p.normY * size.height);
        if (haloImg != null) {
          canvas.drawImageRect(
            haloImg,
            _GroundSliderDeckCache.touchHaloSrcRect,
            Rect.fromCircle(center: center, radius: radius),
            _haloBlitPaint,
          );
        } else {
          _touchHaloFallbackPaint.color = const Color(0x55FFE100);
          canvas.drawCircle(center, radius * 0.85, _touchHaloFallbackPaint);
          _touchHaloFallbackPaint.color = const Color(0x99FFFDF0);
          canvas.drawCircle(center, radius * 0.42, _touchHaloFallbackPaint);
        }
        canvas.drawCircle(center, 10.5, _touchRingPaint);
      }
    }
  }

  void _paintLitAirBezelSegments(
    Canvas canvas,
    Rect stripRect,
    int airMask6,
    int airMotion,
  ) {
    const segments = 6;
    const segGap = 2.0;
    final segH = (stripRect.height - segGap * (segments + 1)) / segments;
    final activeCol = airMotion < 0
        ? const Color(0xFFFF4081)
        : const Color(0xFF76FF03);
    _airSegGlowPaint.color = activeCol.withValues(alpha: 0.65);
    _airSegCorePaint.color = activeCol;

    final segW = math.max(2.0, stripRect.width - 2.8);
    final clampedSegH = math.max(2.0, segH);

    for (int i = 0; i < segments; i++) {
      final sensorIdx = segments - 1 - i; // top = IR 5, bottom = IR 0
      if ((airMask6 & (1 << sensorIdx)) == 0) continue;
      final segRect = Rect.fromLTWH(
        stripRect.left + 1.4,
        stripRect.top + segGap + i * (segH + segGap),
        segW,
        clampedSegH,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(segRect.inflate(1.5), const Radius.circular(2)),
        _airSegGlowPaint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(segRect, const Radius.circular(1.5)),
        _airSegCorePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BrushedMetalSliderPainter oldDelegate) {
    return oldDelegate.coordinator != coordinator ||
        oldDelegate.deckCache != deckCache ||
        oldDelegate.devicePixelRatio != devicePixelRatio ||
        oldDelegate.autoHighlightLaneMask16 != autoHighlightLaneMask16 ||
        oldDelegate.autoHighlightLaneMask16Provider !=
            autoHighlightLaneMask16Provider ||
        oldDelegate.autoAirMask6 != autoAirMask6 ||
        oldDelegate.autoAirMask6Provider != autoAirMask6Provider ||
        oldDelegate.autoAirMotion != autoAirMotion ||
        oldDelegate.autoAirMotionProvider != autoAirMotionProvider ||
        oldDelegate.externalLedRgb96 != externalLedRgb96 ||
        oldDelegate.showKeyHints != showKeyHints ||
        oldDelegate.showLaneNumbers != showLaneNumbers;
  }
}

/// Upper-screen 6-band infrared Air sensor touch zone (`AirInputMode.topZone`).
class AirTopZoneWidget extends StatefulWidget {
  const AirTopZoneWidget({
    super.key,
    required this.airController,
    this.transparentOverlay = true,
    this.showLabels = true,
    this.repaintListenable,
  });

  final AirInputController airController;
  final bool transparentOverlay;
  final bool showLabels;

  /// Optional external VSync repaint driver (e.g. gameplay `frameNotifier`).
  /// When null, defaults to an internal VSync-coalesced listenable subscribed
  /// to [airController] (`<= 1` repaint per VSync frame, zero widget rebuilds).
  final Listenable? repaintListenable;

  @override
  State<AirTopZoneWidget> createState() => _AirTopZoneWidgetState();
}

class _AirTopZoneWidgetState extends State<AirTopZoneWidget> {
  final GlobalKey _key = GlobalKey();
  _VsyncCoalescedListenable? _ownedCoalescedRepaint;
  _AirTopZoneVsyncRepaintProxy? _externalRepaintProxy;

  @override
  void initState() {
    super.initState();
    _syncRepaintDriver();
  }

  @override
  void didUpdateWidget(covariant AirTopZoneWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repaintListenable != widget.repaintListenable ||
        (widget.repaintListenable == null &&
            oldWidget.airController != widget.airController)) {
      _disposeRepaintDrivers();
      _syncRepaintDriver();
    } else {
      _externalRepaintProxy?.updateController(widget.airController);
    }
  }

  void _syncRepaintDriver() {
    final external = widget.repaintListenable;
    if (external != null) {
      _externalRepaintProxy = _AirTopZoneVsyncRepaintProxy(
        externalTick: external,
        airController: widget.airController,
      );
    } else {
      _ownedCoalescedRepaint = _VsyncCoalescedListenable(widget.airController);
    }
  }

  void _disposeRepaintDrivers() {
    _ownedCoalescedRepaint?.dispose();
    _ownedCoalescedRepaint = null;
    _externalRepaintProxy?.dispose();
    _externalRepaintProxy = null;
  }

  Listenable get _effectiveRepaintListenable =>
      _externalRepaintProxy ?? _ownedCoalescedRepaint!;

  @override
  void dispose() {
    _disposeRepaintDrivers();
    super.dispose();
  }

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
    return RepaintBoundary(
      child: Listener(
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
        child: CustomPaint(
          painter: _AirTopZonePainter(
            airController: widget.airController,
            transparentOverlay: widget.transparentOverlay,
            showLabels: widget.showLabels,
            repaint: _effectiveRepaintListenable,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _AirTopZonePainter extends CustomPainter {
  _AirTopZonePainter({
    required this.airController,
    required this.transparentOverlay,
    required this.showLabels,
    super.repaint,
  });

  final AirInputController airController;
  final bool transparentOverlay;
  final bool showLabels;

  // Statically cached pre-laid-out 'IR 1'..'IR 6' TextPainters for active
  // (up/down) and idle (transparent/opaque) states: ZERO TextPainter.layout()
  // calls per frame (iOS-R3)!
  static List<TextPainter> _buildLabelCache(Color color) =>
      List<TextPainter>.generate(
        AirInputController.airSensorCount,
        (sensorIdx) => TextPainter(
          text: TextSpan(
            text: 'IR ${sensorIdx + 1}',
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout(),
        growable: false,
      );

  static final List<TextPainter> _activeUpLabels =
      _buildLabelCache(ChuniColors.noteAirUp);
  static final List<TextPainter> _activeDownLabels =
      _buildLabelCache(ChuniColors.noteAirDown);
  static final List<TextPainter> _idleTransparentLabels =
      _buildLabelCache(const Color(0xFFFFFFFF).withValues(alpha: 0.25));
  static final List<TextPainter> _idleOpaqueLabels =
      _buildLabelCache(const Color(0xFFFFFFFF).withValues(alpha: 0.48));

  // Reusable Paint & cached Shader fields (zero allocations during paint()).
  final Paint _bgPaint = Paint();
  final Paint _activeFillPaint = Paint();
  final Paint _activeLinePaint = Paint()..strokeWidth = 2.0;
  final Paint _idleLinePaint = Paint()..strokeWidth = 1.0;

  Size _cachedBgSize = Size.zero;
  double _cachedBandWidth = -1.0;
  bool _cachedBandDown = false;
  bool _cachedBandTransparent = true;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final airMask6 = airController.currentAirMask6();
    final airMotion = airController.currentAirMotion();

    if (!transparentOverlay) {
      if (_cachedBgSize != size || _bgPaint.shader == null) {
        _cachedBgSize = size;
        _bgPaint.shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF151922), Color(0xFF202735)],
        ).createShader(Offset.zero & size);
      }
      canvas.drawRect(Offset.zero & size, _bgPaint);
    }

    final isDown = airMotion < 0;
    final beamColor = isDown ? ChuniColors.noteAirDown : ChuniColors.noteAirUp;
    _idleLinePaint.color = const Color(0xFFFFD54F)
        .withValues(alpha: transparentOverlay ? 0.08 : 0.18);

    if (airMask6 != 0) {
      if (_cachedBandWidth != size.width ||
          _cachedBandDown != isDown ||
          _cachedBandTransparent != transparentOverlay ||
          _activeFillPaint.shader == null) {
        _cachedBandWidth = size.width;
        _cachedBandDown = isDown;
        _cachedBandTransparent = transparentOverlay;
        _activeFillPaint.shader = LinearGradient(
          colors: <Color>[
            beamColor.withValues(alpha: transparentOverlay ? 0.30 : 0.42),
            beamColor.withValues(alpha: transparentOverlay ? 0.08 : 0.18),
            beamColor.withValues(alpha: transparentOverlay ? 0.30 : 0.42),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, 1.0));
      }
      _activeLinePaint.color = beamColor.withValues(alpha: 0.85);
    }

    final activeLabels = isDown ? _activeDownLabels : _activeUpLabels;
    final idleLabels =
        transparentOverlay ? _idleTransparentLabels : _idleOpaqueLabels;

    final bandH = size.height / AirInputController.airSensorCount;
    for (int i = 0; i < AirInputController.airSensorCount; i++) {
      final sensorIdx = AirInputController.airSensorCount - 1 - i;
      final active = (airMask6 & (1 << sensorIdx)) != 0;
      final bandTop = i * bandH;
      final bandBottom = bandTop + bandH;
      final bandCenterY = bandTop + bandH * 0.5;

      if (active) {
        canvas.drawRect(
          Rect.fromLTWH(0, bandTop, size.width, bandH),
          _activeFillPaint,
        );
        canvas.drawLine(
          Offset(0, bandCenterY),
          Offset(size.width, bandCenterY),
          _activeLinePaint,
        );
      } else {
        canvas.drawLine(
          Offset(0, bandBottom),
          Offset(size.width, bandBottom),
          _idleLinePaint,
        );
      }

      if (showLabels) {
        final tp = active ? activeLabels[sensorIdx] : idleLabels[sensorIdx];
        tp.paint(canvas, Offset(10, bandCenterY - tp.height / 2));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AirTopZonePainter oldDelegate) =>
      oldDelegate.airController != airController ||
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
    this.autoHighlightLaneMask16Provider,
    this.autoAirMask6 = 0,
    this.autoAirMask6Provider,
    this.autoAirMotion = 0,
    this.autoAirMotionProvider,
    this.repaintListenable,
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
  final int Function()? autoHighlightLaneMask16Provider;
  final int autoAirMask6;
  final int Function()? autoAirMask6Provider;
  final int autoAirMotion;
  final int Function()? autoAirMotionProvider;
  final Listenable? repaintListenable;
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
                      repaintListenable: repaintListenable,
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
                    repaintListenable: repaintListenable,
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
                  autoHighlightLaneMask16Provider:
                      autoHighlightLaneMask16Provider,
                  autoAirMask6: autoAirMask6,
                  autoAirMask6Provider: autoAirMask6Provider,
                  autoAirMotion: autoAirMotion,
                  autoAirMotionProvider: autoAirMotionProvider,
                  repaintListenable: repaintListenable,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
