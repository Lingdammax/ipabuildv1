import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'package:chuniport_mobile/audio/audio.dart';

import 'arcade_attract_uv_presets.dart';

/// Lifecycle phase of the global CHUNITHM X-VERSE mechanical shutter.
enum ArcadeShutterPhase {
  idle,
  closing,
  holding,
  opening,
}

/// Immutable frame snapshot describing the mechanical shutter geometry and FX.
class ArcadeShutterSnapshot {
  const ArcadeShutterSnapshot({
    required this.phase,
    required this.doorClosure,
    required this.timelineProgress,
    this.recoilPx = 0.0,
    this.emblemScale = 1.0,
    this.emblemOpacity = 0.0,
    this.flashIntensity = 0.0,
    this.sheenProgress = 0.0,
  });

  static const ArcadeShutterSnapshot idle = ArcadeShutterSnapshot(
    phase: ArcadeShutterPhase.idle,
    doorClosure: 0.0,
    timelineProgress: 0.0,
  );

  final ArcadeShutterPhase phase;

  /// `0.0` = doors completely off-screen, `1.0` = doors 100% slammed & locked.
  final double doorClosure;

  /// Normalized progress across the canonical 780ms cycle (`0.0 .. 1.0`).
  final double timelineProgress;

  /// Crisp pneumatic micro-recoil (in 1080p logical px) on door slam impact.
  final double recoilPx;

  final double emblemScale;
  final double emblemOpacity;

  /// `X-VERSE` additive flash burst intensity (`0.0 .. 1.0`) when locked.
  final double flashIntensity;

  /// Horizontal/diagonal specular sheen sweep across the center emblem (`0..1`).
  final double sheenProgress;

  bool get isVisible =>
      phase != ArcadeShutterPhase.idle &&
      doorClosure > 0.001 &&
      timelineProgress > 0.0 &&
      timelineProgress < 1.0;
  bool get isLocked => phase == ArcadeShutterPhase.holding;

  /// Deterministic snapshot evaluator for `pinnedProgress` (`0.0 .. 1.0`).
  ///
  /// - `0.0` / `1.0`: fully open (`idle`).
  /// - `0.38`: interlocking `-16°` mechanical jaws dramatically mid-slam
  ///   (`doorClosure ≈ 0.844`) with glowing bevel seams and emerging clasp.
  /// - `0.50`: doors 100% closed & locked (`holding`, `doorClosure == 1.0`)
  ///   with center `CHU_UI_Transition_v250.dds` emblem glowing and full
  ///   `X-VERSE` flash burst.
  factory ArcadeShutterSnapshot.fromPinnedProgress(double pinnedProgress) {
    final p = pinnedProgress.clamp(0.0, 1.0);
    if (p <= 0.0 || p >= 1.0) return ArcadeShutterSnapshot.idle;

    const double lockStart = 0.45;
    const double lockEnd = 0.55;

    if (p < lockStart) {
      final t = (p / lockStart).clamp(0.0, 1.0);
      final emblemT = ((t - 0.65) / 0.35).clamp(0.0, 1.0);
      return ArcadeShutterSnapshot(
        phase: ArcadeShutterPhase.closing,
        doorClosure: t,
        timelineProgress: p,
        recoilPx: t > 0.90 ? math.sin(((t - 0.90) / 0.10) * math.pi) * 3.0 : 0.0,
        emblemScale: 1.18 - 0.18 * emblemT,
        emblemOpacity: emblemT,
        flashIntensity: emblemT * 0.35,
        sheenProgress: emblemT * 0.25,
      );
    }

    if (p <= lockEnd) {
      final holdT = ((p - lockStart) / (lockEnd - lockStart)).clamp(0.0, 1.0);
      final rawDist = (holdT - 0.5).abs() * 2.0; // 0 at p=0.50
      final distFromMid = rawDist < 1e-6 ? 0.0 : rawDist;
      return ArcadeShutterSnapshot(
        phase: ArcadeShutterPhase.holding,
        doorClosure: 1.0,
        timelineProgress: p,
        recoilPx: 0.0,
        emblemScale: 1.0 + 0.04 * (1.0 - distFromMid),
        emblemOpacity: 1.0,
        flashIntensity: (1.0 - distFromMid * 0.55).clamp(0.35, 1.0),
        sheenProgress: holdT,
      );
    }

    final openT = ((p - lockEnd) / (1.0 - lockEnd)).clamp(0.0, 1.0);
    final closure = (1.0 - openT).clamp(0.0, 1.0);
    final emblemFade = (1.0 - (openT / 0.30)).clamp(0.0, 1.0);
    return ArcadeShutterSnapshot(
      phase: ArcadeShutterPhase.opening,
      doorClosure: closure,
      timelineProgress: p,
      recoilPx: 0.0,
      emblemScale: 0.85 + 0.15 * emblemFade,
      emblemOpacity: emblemFade,
      flashIntensity: 0.0,
      sheenProgress: 1.0,
    );
  }
}

typedef _ShutterRunner = Future<void> Function({
  required FutureOr<void> Function() onMidpointSwap,
  String? subtitle,
  ChuniAudioEngine? audioEngine,
  Duration? minHoldDuration,
});

/// Global controller driving [ArcadeShutterTransition] across screen transitions
/// (`Attract/Entry -> Song Select -> Gameplay -> Result -> Song Select`).
class ArcadeShutterController extends ChangeNotifier {
  static const Duration closeDuration = Duration(milliseconds: 280);
  static const Duration holdDuration = Duration(milliseconds: 180);
  static const Duration openDuration = Duration(milliseconds: 320);
  static const Duration totalDuration = Duration(milliseconds: 780);

  ArcadeShutterSnapshot _snapshot = ArcadeShutterSnapshot.idle;
  String? _subtitle;
  _ShutterRunner? _attachedRunner;
  bool _running = false;

  ArcadeShutterSnapshot get snapshot => _snapshot;
  ArcadeShutterPhase get phase => _snapshot.phase;
  double get progress => _snapshot.timelineProgress;
  double get doorClosure => _snapshot.doorClosure;
  bool get isActive => _running || _snapshot.phase != ArcadeShutterPhase.idle;
  bool get isLocked => _snapshot.isLocked;
  String? get transitionSubtitle => _subtitle;

  void _attach(_ShutterRunner runner) {
    _attachedRunner = runner;
  }

  void _detach(_ShutterRunner runner) {
    if (_attachedRunner == runner) {
      _attachedRunner = null;
    }
  }

  void _updateSnapshot(ArcadeShutterSnapshot next, {String? subtitle}) {
    _snapshot = next;
    if (subtitle != null) _subtitle = subtitle;
    notifyListeners();
  }

  void _setRunning(bool value, {String? subtitle}) {
    _running = value;
    if (!value) {
      _subtitle = null;
      _snapshot = ArcadeShutterSnapshot.idle;
    } else {
      _subtitle = subtitle;
    }
    notifyListeners();
  }

  /// Executes the canonical 780ms mechanical shutter transition:
  /// `Close (280ms)` -> `Hold (180ms min, invokes onMidpointSwap while 100% occluded)` -> `Open (320ms)`.
  ///
  /// Plays [SfxKind.shutterClose] on close and [SfxKind.shutterOpen] on open
  /// when [audioEngine] (or the widget's fallback `audioEngine`) is provided.
  Future<void> runTransition({
    required FutureOr<void> Function() onMidpointSwap,
    String? subtitle,
    ChuniAudioEngine? audioEngine,
    Duration? minHoldDuration,
  }) async {
    final runner = _attachedRunner;
    if (runner == null) {
      // Safe fallback when invoked without a mounted overlay (e.g. headless logic tests).
      audioEngine?.triggerShutterClose();
      await onMidpointSwap();
      audioEngine?.triggerShutterOpen();
      return;
    }
    if (_running) {
      // Avoid deadlocking if triggered while already mid-shutter; swap immediately.
      await onMidpointSwap();
      return;
    }
    await runner(
      onMidpointSwap: onMidpointSwap,
      subtitle: subtitle,
      audioEngine: audioEngine,
      minHoldDuration: minHoldDuration,
    );
  }

  /// Immediately resets the shutter to idle open state.
  void reset() {
    _running = false;
    _subtitle = null;
    _snapshot = ArcadeShutterSnapshot.idle;
    notifyListeners();
  }
}

/// Global CHUNITHM X-VERSE `-16°` interlocking mechanical shutter transition
/// overlay (`Close 280ms` -> `Hold 180ms` -> `Open 320ms`).
///
/// Composites real DDS textures from [ArcadeTextureAtlas]:
/// - `CHU_UI_Common_BK_00_Mate.dds` (bright sunlit door skin)
/// - `CHU_UI_UnlockChallenge_shutter.dds` (heavy mechanical ribbing)
/// - `CHU_UI_Common_BK_02_Mate_a.dds` (geometric scatter decals)
/// - `CHU_UI_Common_BK_03_Mate_a.dds` + `CHU_UI_Common_BK_03_Mate_a_looptext.dds`
///   (top/bottom pneumatic clamps)
/// - `CHU_UI_Transition_v250.dds` (`(0,58,399,44)` & `(0,0,268,44)` center lock emblem)
///
/// Pass [pinnedProgress] (`0.0..1.0`, e.g. `0.5` for fully closed & locked with
/// glowing emblem, or `0.38` for interlocking mechanical jaws mid-slam) to
/// freeze the shutter deterministically for screenshot capture harnesses.
class ArcadeShutterTransition extends StatefulWidget {
  const ArcadeShutterTransition({
    super.key,
    required this.child,
    this.controller,
    this.atlas,
    this.audioEngine,
    this.pinnedProgress,
    this.pinnedSubtitle,
  });

  final Widget child;
  final ArcadeShutterController? controller;
  final ArcadeTextureAtlas? atlas;
  final ChuniAudioEngine? audioEngine;

  /// Optional deterministic normalized shutter progress (`0.0 .. 1.0`).
  /// When non-null, overrides animated controller state for showcase captures.
  final double? pinnedProgress;

  /// Optional subtitle rendered below the `CHU_UI_Transition_v250.dds` lock emblem
  /// when [pinnedProgress] is active.
  final String? pinnedSubtitle;

  @override
  State<ArcadeShutterTransition> createState() =>
      _ArcadeShutterTransitionState();
}

class _ArcadeShutterTransitionState extends State<ArcadeShutterTransition>
    with TickerProviderStateMixin {
  static const Cubic _closeCurve = Cubic(0.22, 1.0, 0.36, 1.0);
  static const Cubic _openCurve = Cubic(0.64, 0.0, 0.78, 0.0);

  late final AnimationController _closeCtrl;
  late final AnimationController _holdCtrl;
  late final AnimationController _openCtrl;

  ArcadeShutterController? _boundController;

  // Cached DDS images
  ui.Image? _mateSkyImg;
  ui.Image? _shutterRibImg;
  ui.Image? _loopTextImg;
  ui.Image? _transitionEmblemImg;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _closeCtrl = AnimationController(
      vsync: this,
      duration: ArcadeShutterController.closeDuration,
    )..addListener(_onCloseTick);
    _holdCtrl = AnimationController(
      vsync: this,
      duration: ArcadeShutterController.holdDuration,
    )..addListener(_onHoldTick);
    _openCtrl = AnimationController(
      vsync: this,
      duration: ArcadeShutterController.openDuration,
    )..addListener(_onOpenTick);

    _bindController(widget.controller);
    _bindTextures();
  }

  @override
  void didUpdateWidget(covariant ArcadeShutterTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _unbindController(oldWidget.controller);
      _bindController(widget.controller);
    }
    if (oldWidget.atlas != widget.atlas) {
      _bindTextures();
    }
  }

  @override
  void dispose() {
    _unbindController(_boundController);
    _closeCtrl.dispose();
    _holdCtrl.dispose();
    _openCtrl.dispose();
    super.dispose();
  }

  void _bindController(ArcadeShutterController? ctrl) {
    _boundController = ctrl;
    ctrl?._attach(_executeTransition);
    ctrl?.addListener(_onControllerChanged);
  }

  void _unbindController(ArcadeShutterController? ctrl) {
    ctrl?.removeListener(_onControllerChanged);
    ctrl?._detach(_executeTransition);
    if (_boundController == ctrl) {
      _boundController = null;
    }
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  void _bindTextures() {
    final atlas = widget.atlas ?? ArcadeTextureAtlas.instance;
    final token = ++_loadToken;

    _mateSkyImg = atlas.getCached(ArcadeAttractUvPresets.texCommonBkMate);
    _shutterRibImg = atlas.getCached(ArcadeAttractUvPresets.texShutterRibbing);
    _loopTextImg = atlas.getCached(ArcadeAttractUvPresets.texCommonBkLoopText);
    _transitionEmblemImg =
        atlas.getCached(ArcadeAttractUvPresets.texTransitionEmblem);

    void load(String key, void Function(ui.Image?) assign) {
      if (atlas.getCached(key) != null) return;
      atlas.loadTexture(key).then((img) {
        if (!mounted || token != _loadToken || img == null) return;
        assign(img);
        final activeSnap = widget.pinnedProgress != null
            ? ArcadeShutterSnapshot.fromPinnedProgress(widget.pinnedProgress!)
            : (_boundController?.snapshot ?? ArcadeShutterSnapshot.idle);
        if (activeSnap.isVisible) {
          setState(() {});
        }
      });
    }

    load(ArcadeAttractUvPresets.texCommonBkMate, (i) => _mateSkyImg = i);
    load(ArcadeAttractUvPresets.texShutterRibbing, (i) => _shutterRibImg = i);
    load(ArcadeAttractUvPresets.texCommonBkLoopText, (i) => _loopTextImg = i);
    load(ArcadeAttractUvPresets.texTransitionEmblem,
        (i) => _transitionEmblemImg = i);
  }

  void _onCloseTick() {
    final ctrl = _boundController;
    if (ctrl == null || !mounted || !_closeCtrl.isAnimating && _closeCtrl.value == 0) {
      return;
    }
    final raw = _closeCtrl.value;
    final curved = _closeCurve.transform(raw);
    // Crisp 3px mechanical micro-recoil during the final 30ms of the 280ms close slam
    const recoilStart = 250.0 / 280.0;
    final recoilPx = raw >= recoilStart
        ? math.sin(((raw - recoilStart) / (1.0 - recoilStart)) * math.pi) * 3.0
        : 0.0;
    final emblemT = ((raw - 0.60) / 0.40).clamp(0.0, 1.0);
    final timeline = raw * (280.0 / 780.0);

    ctrl._updateSnapshot(
      ArcadeShutterSnapshot(
        phase: ArcadeShutterPhase.closing,
        doorClosure: curved.clamp(0.0, 1.0),
        timelineProgress: timeline,
        recoilPx: recoilPx,
        emblemScale: 1.18 - 0.18 * emblemT,
        emblemOpacity: emblemT,
        flashIntensity: raw >= recoilStart
            ? ((raw - recoilStart) / (1.0 - recoilStart)) * 0.95
            : 0.0,
        sheenProgress: 0.0,
      ),
    );
  }

  void _onHoldTick() {
    final ctrl = _boundController;
    if (ctrl == null || !mounted) return;
    final t = _holdCtrl.value;
    final timeline = (280.0 + t * 180.0) / 780.0;
    // Additive flash burst peaks at lock impact and decays smoothly across Hold
    final flash = (1.0 - t * 0.82).clamp(0.18, 1.0);

    ctrl._updateSnapshot(
      ArcadeShutterSnapshot(
        phase: ArcadeShutterPhase.holding,
        doorClosure: 1.0,
        timelineProgress: timeline,
        recoilPx: 0.0,
        emblemScale: 1.0,
        emblemOpacity: 1.0,
        flashIntensity: flash,
        sheenProgress: t,
      ),
    );
  }

  void _onOpenTick() {
    final ctrl = _boundController;
    if (ctrl == null || !mounted) return;
    final raw = _openCtrl.value;
    final curved = _openCurve.transform(raw);
    final closure = (1.0 - curved).clamp(0.0, 1.0);
    // Emblem scales 1.0 -> 0.85 and fades out over the first 90ms of the 320ms open
    const emblemFadeSpan = 90.0 / 320.0;
    final emblemFade = (1.0 - (raw / emblemFadeSpan)).clamp(0.0, 1.0);
    final timeline = (460.0 + raw * 320.0) / 780.0;

    ctrl._updateSnapshot(
      ArcadeShutterSnapshot(
        phase: ArcadeShutterPhase.opening,
        doorClosure: closure,
        timelineProgress: timeline,
        recoilPx: 0.0,
        emblemScale: 0.85 + 0.15 * emblemFade,
        emblemOpacity: emblemFade,
        flashIntensity: 0.0,
        sheenProgress: 1.0,
      ),
    );
  }

  Future<void> _executeTransition({
    required FutureOr<void> Function() onMidpointSwap,
    String? subtitle,
    ChuniAudioEngine? audioEngine,
    Duration? minHoldDuration,
  }) async {
    final ctrl = _boundController;
    if (ctrl == null || !mounted) {
      await onMidpointSwap();
      return;
    }

    final effectiveAudio = audioEngine ?? widget.audioEngine;
    final effectiveHold =
        minHoldDuration ?? ArcadeShutterController.holdDuration;
    _holdCtrl.duration = effectiveHold;

    ctrl._setRunning(true, subtitle: subtitle);

    try {
      // Phase A — CLOSE (280ms)
      effectiveAudio?.triggerShutterClose();
      _closeCtrl.value = 0.0;
      await _closeCtrl.forward();
      if (!mounted) return;

      // Phase B — HOLD (180ms minimum while 100% occluded + route/chart swap)
      _holdCtrl.value = 0.0;
      ctrl._updateSnapshot(
        const ArcadeShutterSnapshot(
          phase: ArcadeShutterPhase.holding,
          doorClosure: 1.0,
          timelineProgress: 280.0 / 780.0,
          emblemScale: 1.0,
          emblemOpacity: 1.0,
          flashIntensity: 1.0,
          sheenProgress: 0.0,
        ),
      );

      final holdAnimFuture = _holdCtrl.forward();
      final swapFuture = Future<void>.sync(onMidpointSwap);
      await Future.wait<void>(<Future<void>>[holdAnimFuture, swapFuture]);
      if (!mounted) return;

      // Phase C — OPEN (320ms)
      effectiveAudio?.triggerShutterOpen();
      _openCtrl.value = 0.0;
      await _openCtrl.forward();
    } finally {
      if (mounted) {
        _closeCtrl.stop();
        _holdCtrl.stop();
        _openCtrl.stop();
        ctrl._setRunning(false);
      }
    }
  }

  Widget _buildShutterOverlay(ArcadeShutterSnapshot snap, String? subtitle) {
    // iOS-R8: Short-circuit directly to SizedBox.shrink() whenever the shutter
    // is hidden / idle / progress <= 0.0 so the CustomPaint subtree and its 3
    // MaskFilter.blur offscreen passes never mount or paint during gameplay.
    if (!snap.isVisible ||
        snap.timelineProgress <= 0.0 ||
        snap.timelineProgress >= 1.0 ||
        snap.doorClosure <= 0.001) {
      return const SizedBox.shrink();
    }
    return Positioned.fill(
      child: AbsorbPointer(
        absorbing: true,
        child: RepaintBoundary(
          key: const Key('arcade_shutter_overlay'),
          child: CustomPaint(
            painter: _ArcadeMechanicalShutterPainter(
              snapshot: snap,
              subtitle: subtitle,
              mateSkyImg: _mateSkyImg,
              shutterRibImg: _shutterRibImg,
              loopTextImg: _loopTextImg,
              transitionEmblemImg: _transitionEmblemImg,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ArcadeShutterSnapshot snap = widget.pinnedProgress != null
        ? ArcadeShutterSnapshot.fromPinnedProgress(widget.pinnedProgress!)
        : (_boundController?.snapshot ?? ArcadeShutterSnapshot.idle);

    final subtitle = widget.pinnedProgress != null
        ? widget.pinnedSubtitle
        : _boundController?.transitionSubtitle;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        widget.child,
        _buildShutterOverlay(snap, subtitle),
      ],
    );
  }
}

class _ArcadeMechanicalShutterPainter extends CustomPainter {
  const _ArcadeMechanicalShutterPainter({
    required this.snapshot,
    required this.subtitle,
    required this.mateSkyImg,
    required this.shutterRibImg,
    required this.loopTextImg,
    required this.transitionEmblemImg,
  });

  final ArcadeShutterSnapshot snapshot;
  final String? subtitle;
  final ui.Image? mateSkyImg;
  final ui.Image? shutterRibImg;
  final ui.Image? loopTextImg;
  final ui.Image? transitionEmblemImg;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty ||
        !snapshot.isVisible ||
        snapshot.timelineProgress <= 0.0 ||
        snapshot.timelineProgress >= 1.0 ||
        snapshot.doorClosure <= 0.001) {
      return;
    }

    final sx = size.width / 1920.0;
    final sy = size.height / 1080.0;
    final uScale = math.min(sx, sy);

    final closure = snapshot.doorClosure.clamp(0.0, 1.0);
    final travelX = (1.0 - closure) * (1060.0 * sx) + snapshot.recoilPx * sx;

    // Canonical -16° interlocking chevron/diagonal seam coordinates:
    // Top seam x = 1045, mid interlocking tooth around y = 540, bottom seam x = 875.
    final seamTopX = 1045.0 * sx;
    final seamBotX = 875.0 * sx;
    final seamMidY = 540.0 * sy;
    final seamMidX = (seamTopX + seamBotX) * 0.5;
    final toothW = 24.0 * sx;
    final toothH = 88.0 * sy;

    final leftDoorPath = Path()
      ..moveTo(-40.0 * sx, 0)
      ..lineTo(seamTopX, 0)
      ..lineTo(seamMidX + toothW * 0.35, seamMidY - toothH)
      ..lineTo(seamMidX + toothW, seamMidY - toothH * 0.45)
      ..lineTo(seamMidX + toothW * 0.65, seamMidY + toothH * 0.45)
      ..lineTo(seamMidX - toothW * 0.35, seamMidY + toothH)
      ..lineTo(seamBotX, size.height)
      ..lineTo(-40.0 * sx, size.height)
      ..close();

    final rightDoorPath = Path()
      ..moveTo(seamTopX, 0)
      ..lineTo(size.width + 40.0 * sx, 0)
      ..lineTo(size.width + 40.0 * sx, size.height)
      ..lineTo(seamBotX, size.height)
      ..lineTo(seamMidX - toothW * 0.35, seamMidY + toothH)
      ..lineTo(seamMidX + toothW * 0.65, seamMidY + toothH * 0.45)
      ..lineTo(seamMidX + toothW, seamMidY - toothH * 0.45)
      ..lineTo(seamMidX + toothW * 0.35, seamMidY - toothH)
      ..close();

    // Seam edge line path for hazard bevels & glowing lock line
    final seamEdgePath = Path()
      ..moveTo(seamTopX, 0)
      ..lineTo(seamMidX + toothW * 0.35, seamMidY - toothH)
      ..lineTo(seamMidX + toothW, seamMidY - toothH * 0.45)
      ..lineTo(seamMidX + toothW * 0.65, seamMidY + toothH * 0.45)
      ..lineTo(seamMidX - toothW * 0.35, seamMidY + toothH)
      ..lineTo(seamBotX, size.height);

    // 1. Paint Left Mechanical Door
    canvas.save();
    canvas.translate(-travelX, 0);
    _paintDoorSurface(
      canvas,
      size,
      doorPath: leftDoorPath,
      seamPath: seamEdgePath,
      isLeftDoor: true,
      sx: sx,
      sy: sy,
      uScale: uScale,
    );
    canvas.restore();

    // 2. Paint Right Mechanical Door
    canvas.save();
    canvas.translate(travelX, 0);
    _paintDoorSurface(
      canvas,
      size,
      doorPath: rightDoorPath,
      seamPath: seamEdgePath,
      isLeftDoor: false,
      sx: sx,
      sy: sy,
      uScale: uScale,
    );
    canvas.restore();

    // 3. Top & Bottom Pneumatic Hazard Clamps (slide 110px inward as closure -> 1)
    _paintClamps(canvas, size, closure: closure, sx: sx, sy: sy, uScale: uScale);

    // 4. Center Seam Lock Flash Burst (additive X-VERSE light burst when locked)
    if (snapshot.flashIntensity > 0.01) {
      _paintLockFlashBurst(
        canvas,
        size,
        seamPath: seamEdgePath,
        intensity: snapshot.flashIntensity,
        uScale: uScale,
      );
    }

    // 5. Center Locking Emblem Clasp (`CHU_UI_Transition_v250.dds`)
    if (snapshot.emblemOpacity > 0.01) {
      _paintCenterLockEmblem(
        canvas,
        size,
        uScale: uScale,
      );
    }
  }

  void _paintDoorSurface(
    Canvas canvas,
    Size size, {
    required Path doorPath,
    required Path seamPath,
    required bool isLeftDoor,
    required double sx,
    required double sy,
    required double uScale,
  }) {
    // Drop shadow cast into the gap between jaws
    canvas.save();
    canvas.translate(isLeftDoor ? 10.0 * uScale : -10.0 * uScale, 0);
    canvas.drawPath(
      doorPath,
      Paint()
        ..color = const Color(0x550F1B33)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 12.0 * uScale),
    );
    canvas.restore();

    canvas.save();
    canvas.clipPath(doorPath);

    // Bright sunlit X-VERSE door base gradient
    final fullRect = Offset.zero & size;
    canvas.drawRect(
      fullRect,
      Paint()
        ..shader = LinearGradient(
          begin: isLeftDoor ? Alignment.topLeft : Alignment.topRight,
          end: isLeftDoor ? Alignment.bottomRight : Alignment.bottomLeft,
          colors: const <Color>[
            Color(0xFFFFE53B),
            Color(0xFFFFF8D6),
            Color(0xFFF0F9FF),
          ],
          stops: const <double>[0.0, 0.52, 1.0],
        ).createShader(fullRect),
    );

    // Real CHU_UI_Common_BK_00_Mate.dds texture
    if (mateSkyImg != null) {
      final src = Rect.fromLTWH(
        0,
        0,
        mateSkyImg!.width.toDouble(),
        mateSkyImg!.height.toDouble(),
      );
      canvas.drawImageRect(
        mateSkyImg!,
        src,
        fullRect,
        Paint()..filterQuality = FilterQuality.medium,
      );
    }

    // Real CHU_UI_UnlockChallenge_shutter.dds heavy mechanical door ribbing
    if (shutterRibImg != null) {
      final src = Rect.fromLTWH(
        0,
        0,
        shutterRibImg!.width.toDouble(),
        shutterRibImg!.height.toDouble(),
      );
      canvas.drawImageRect(
        shutterRibImg!,
        src,
        fullRect,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = const Color(0x3DFFFFFF)
          ..blendMode = BlendMode.multiply,
      );
    }

    // Etched brushed-steel mechanical panel ribs & armor plating grooves
    final ribPaint = Paint()
      ..color = const Color(0x20182030)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.5, 2.5 * uScale);
    final highlightRibPaint = Paint()
      ..color = const Color(0x45FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, 1.8 * uScale);
    for (int i = -1; i <= 7; i++) {
      final yBase = (i * 150.0) * sy;
      canvas.drawLine(
        Offset(0, yBase),
        Offset(size.width, yBase + 72.0 * sy),
        ribPaint,
      );
      canvas.drawLine(
        Offset(0, yBase + 3.0 * sy),
        Offset(size.width, yBase + 75.0 * sy),
        highlightRibPaint,
      );
    }

    // Crisp angled X-VERSE mechanical armor wing accents (replaces un-cropped decal sheet!)
    final wingColor = isLeftDoor
        ? const Color(0x2A00C8FF)
        : const Color(0x2AFFE100);
    final wingBaseX = isLeftDoor ? 160.0 * sx : size.width - 420.0 * sx;
    for (int i = 0; i < 3; i++) {
      final bx = wingBaseX + i * 74.0 * sx;
      final chevron = Path()
        ..moveTo(bx + 90.0 * sx, 160.0 * sy)
        ..lineTo(bx + 132.0 * sx, 160.0 * sy)
        ..lineTo(bx + 18.0 * sx, 920.0 * sy)
        ..lineTo(bx - 24.0 * sx, 920.0 * sy)
        ..close();
      canvas.drawPath(chevron, Paint()..color = wingColor);
    }

    // Precision corner mechanical bolt plates
    final boltPaint = Paint()..color = const Color(0x40182030);
    final boltX = isLeftDoor ? 64.0 * sx : size.width - 64.0 * sx;
    for (final by in <double>[150.0 * sy, 540.0 * sy, 910.0 * sy]) {
      canvas.drawCircle(Offset(boltX, by), 9.0 * uScale, boltPaint);
      canvas.drawCircle(
        Offset(boltX, by),
        4.5 * uScale,
        Paint()..color = const Color(0x88FFFFFF),
      );
    }

    // Diagonal industrial hazard / mecha bevel stripe band along the interlocking jaw edge
    final stripeOffset = isLeftDoor ? -22.0 * sx : 22.0 * sx;
    canvas.save();
    canvas.translate(stripeOffset, 0);
    canvas.drawPath(
      seamPath,
      Paint()
        ..color = ArcadeXversePalette.xverseYellow
        ..style = PaintingStyle.stroke
        ..strokeWidth = 34.0 * uScale
        ..strokeJoin = StrokeJoin.miter,
    );
    // Crisp white inner mecha trim
    canvas.drawPath(
      seamPath,
      Paint()
        ..color = ArcadeXversePalette.xverseWhite
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10.0 * uScale
        ..strokeJoin = StrokeJoin.miter,
    );
    canvas.restore();

    canvas.restore();

    // Hard outer cyan & charcoal mechanical interlocking tooth seam
    canvas.drawPath(
      seamPath,
      Paint()
        ..color = ArcadeXversePalette.xverseNavyOutline
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(3.0, 7.0 * uScale)
        ..strokeJoin = StrokeJoin.miter,
    );
    canvas.drawPath(
      seamPath,
      Paint()
        ..color = ArcadeXversePalette.xverseCyan
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.5, 3.0 * uScale)
        ..strokeJoin = StrokeJoin.miter,
    );
  }

  void _paintClamps(
    Canvas canvas,
    Size size, {
    required double closure,
    required double sx,
    required double sy,
    required double uScale,
  }) {
    final slideY = (1.0 - closure) * 110.0 * sy;
    final topH = 90.0 * sy;
    final botH = 106.0 * sy;

    // Top Hazard Clamp
    canvas.save();
    canvas.translate(0, -slideY);
    final topRect = Rect.fromLTWH(0, 0, size.width, topH);
    canvas.drawRect(topRect, Paint()..color = ArcadeXversePalette.xverseYellow);
    _paintHazardStripes(canvas, topRect, uScale: uScale);
    final topCyanTab = Path()
      ..moveTo(size.width * 0.72, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, topH - 6.0 * sy)
      ..lineTo(size.width * 0.72 - 26.0 * sx, topH - 6.0 * sy)
      ..close();
    canvas.drawPath(topCyanTab, Paint()..color = ArcadeXversePalette.xverseCyan);
    canvas.drawRect(
      Rect.fromLTWH(0, topH - 6.0 * sy, size.width, 6.0 * sy),
      Paint()..color = ArcadeXversePalette.xverseNavyOutline,
    );
    if (loopTextImg != null) {
      _paintLoopStrip(
        canvas,
        loopTextImg!,
        y: topH - 22.0 * sy,
        height: 14.0 * sy,
        width: size.width,
        scrollPx: snapshot.timelineProgress * 260.0 * sx,
      );
    }
    canvas.restore();

    // Bottom Hazard Clamp (crisp -16° yellow/cyan/white mecha chrome — zero clipped pink pill!)
    canvas.save();
    canvas.translate(0, slideY);
    final botRect = Rect.fromLTWH(0, size.height - botH, size.width, botH);
    canvas.drawRect(botRect, Paint()..color = ArcadeXversePalette.xverseWhite);
    final botYellowTab = Path()
      ..moveTo(0, size.height - botH)
      ..lineTo(size.width * 0.28 + 30.0 * sx, size.height - botH)
      ..lineTo(size.width * 0.28, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(botYellowTab, Paint()..color = ArcadeXversePalette.xverseYellow);
    final botCyanAccent = Path()
      ..moveTo(size.width * 0.28 + 38.0 * sx, size.height - botH)
      ..lineTo(size.width * 0.34 + 38.0 * sx, size.height - botH)
      ..lineTo(size.width * 0.34 + 8.0 * sx, size.height)
      ..lineTo(size.width * 0.28 + 8.0 * sx, size.height)
      ..close();
    canvas.drawPath(botCyanAccent, Paint()..color = ArcadeXversePalette.xverseCyan);
    _paintHazardStripes(
      canvas,
      Rect.fromLTWH(0, size.height - botH, size.width, 28.0 * sy),
      uScale: uScale,
    );
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - botH, size.width, 5.0 * sy),
      Paint()..color = ArcadeXversePalette.xverseNavyOutline,
    );
    if (loopTextImg != null) {
      _paintLoopStrip(
        canvas,
        loopTextImg!,
        y: size.height - botH + 34.0 * sy,
        height: 15.0 * sy,
        width: size.width,
        scrollPx: -snapshot.timelineProgress * 260.0 * sx,
      );
    }
    canvas.restore();
  }

  void _paintHazardStripes(
    Canvas canvas,
    Rect rect, {
    required double uScale,
  }) {
    canvas.save();
    canvas.clipRect(rect);
    final paint = Paint()..color = const Color(0x28182030);
    final step = 44.0 * uScale;
    final stripeW = 16.0 * uScale;
    final slant = rect.height * 0.42;
    for (double x = rect.left - rect.height; x < rect.right + rect.height; x += step) {
      final p = Path()
        ..moveTo(x + slant, rect.top)
        ..lineTo(x + slant + stripeW, rect.top)
        ..lineTo(x + stripeW, rect.bottom)
        ..lineTo(x, rect.bottom)
        ..close();
      canvas.drawPath(p, paint);
    }
    canvas.restore();
  }

  void _paintLoopStrip(
    Canvas canvas,
    ui.Image strip, {
    required double y,
    required double height,
    required double width,
    required double scrollPx,
  }) {
    final tileW = (strip.width / math.max(1, strip.height)) * height;
    if (tileW <= 1.0) return;
    final offset = scrollPx % tileW;
    final src = Rect.fromLTWH(0, 0, strip.width.toDouble(), strip.height.toDouble());
    // Tint white-alpha micro-text to crisp translucent charcoal so it flows
    // continuously across yellow, cyan, and white clamp segments.
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..colorFilter = const ColorFilter.mode(
        Color(0x66182030),
        BlendMode.srcIn,
      );
    for (double x = -tileW + offset; x < width + tileW; x += tileW) {
      canvas.drawImageRect(strip, src, Rect.fromLTWH(x, y, tileW, height), paint);
    }
  }

  void _paintLockFlashBurst(
    Canvas canvas,
    Size size, {
    required Path seamPath,
    required double intensity,
    required double uScale,
  }) {
    final a = intensity.clamp(0.0, 1.0);
    final center = Offset(size.width * 0.5, size.height * 0.5);

    // Blazing seam energy along the interlocking -16° lock line
    canvas.drawPath(
      seamPath,
      Paint()
        ..blendMode = BlendMode.plus
        ..color = Color.fromRGBO(0, 200, 255, a * 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 22.0 * uScale
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 14.0 * uScale),
    );
    canvas.drawPath(
      seamPath,
      Paint()
        ..blendMode = BlendMode.plus
        ..color = Color.fromRGBO(255, 255, 255, a * 0.90)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.0 * uScale,
    );

    // X-VERSE center radial burst flare + crossed prism rays
    final burstR = 390.0 * uScale * (0.85 + 0.25 * a);
    canvas.drawCircle(
      center,
      burstR,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = RadialGradient(
          colors: <Color>[
            Color.fromRGBO(255, 255, 255, a * 0.85),
            Color.fromRGBO(255, 225, 0, a * 0.48),
            Color.fromRGBO(0, 200, 255, a * 0.26),
            const Color(0x00FFFFFF),
          ],
          stops: const <double>[0.0, 0.28, 0.62, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: burstR)),
    );

    // Crossed X-VERSE light beams
    canvas.save();
    canvas.translate(center.dx, center.dy);
    final rayPaint = Paint()
      ..blendMode = BlendMode.plus
      ..color = Color.fromRGBO(255, 255, 255, a * 0.55);
    for (final angle in const <double>[-0.36, 0.36]) {
      canvas.save();
      canvas.rotate(angle);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: 780.0 * uScale,
          height: 22.0 * uScale,
        ),
        rayPaint,
      );
      canvas.restore();
    }
    canvas.restore();
  }

  void _paintCenterLockEmblem(
    Canvas canvas,
    Size size, {
    required double uScale,
  }) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final opacity = snapshot.emblemOpacity.clamp(0.0, 1.0);
    final plateW = 540.0 * uScale;
    final plateH = 136.0 * uScale;
    final slant = plateH * 0.2867; // 16° parallelogram

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(snapshot.emblemScale);

    final halfW = plateW * 0.5;
    final halfH = plateH * 0.5;
    final claspPath = Path()
      ..moveTo(-halfW + slant, -halfH)
      ..lineTo(halfW, -halfH)
      ..lineTo(halfW - slant, halfH)
      ..lineTo(-halfW, halfH)
      ..close();

    // Clasp drop shadow
    canvas.save();
    canvas.translate(5.0 * uScale, 7.0 * uScale);
    canvas.drawPath(
      claspPath,
      Paint()..color = Color.fromRGBO(15, 27, 51, 0.42 * opacity),
    );
    canvas.restore();

    // High-contrast X-VERSE Mecha Navy locking clasp backing plate so the
    // pure-white official `CHU_UI_Transition_v250.dds` glyphs pop with razor clarity!
    canvas.drawPath(
      claspPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color.fromRGBO(19, 38, 77, 0.98 * opacity),
            Color.fromRGBO(28, 62, 122, 0.98 * opacity),
            Color.fromRGBO(15, 27, 51, 0.98 * opacity),
          ],
          stops: const <double>[0.0, 0.5, 1.0],
        ).createShader(
          Rect.fromCenter(center: Offset.zero, width: plateW, height: plateH),
        ),
    );

    // Subtle metallic gloss band on upper half of navy lock clasp
    canvas.save();
    canvas.clipPath(claspPath);
    canvas.drawRect(
      Rect.fromLTWH(-halfW, -halfH, plateW, plateH * 0.44),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color.fromRGBO(255, 255, 255, 0.16 * opacity),
            const Color(0x00FFFFFF),
          ],
        ).createShader(Rect.fromLTWH(-halfW, -halfH, plateW, plateH * 0.44)),
    );
    final leftTab = Path()
      ..moveTo(-halfW + slant, -halfH)
      ..lineTo(-halfW + slant + 26.0 * uScale, -halfH)
      ..lineTo(-halfW + 26.0 * uScale, halfH)
      ..lineTo(-halfW, halfH)
      ..close();
    canvas.drawPath(
      leftTab,
      Paint()..color = ArcadeXversePalette.xverseYellow.withValues(alpha: opacity),
    );
    final rightTab = Path()
      ..moveTo(halfW - 22.0 * uScale, -halfH)
      ..lineTo(halfW, -halfH)
      ..lineTo(halfW - slant, halfH)
      ..lineTo(halfW - slant - 22.0 * uScale, halfH)
      ..close();
    canvas.drawPath(
      rightTab,
      Paint()..color = ArcadeXversePalette.xverseCyan.withValues(alpha: opacity),
    );

    // Center `CHU_UI_Transition_v250.dds` official main logo (`(0,58,399,44)`)
    // cleanly separated from optional subtitle — zero duplicate overlapping text!
    final hasSubtitle = subtitle != null && subtitle!.trim().isNotEmpty;
    if (transitionEmblemImg != null) {
      final img = transitionEmblemImg!;
      final mainSrc =
          ArcadeAttractUvPresets.transitionMainEmblem.resolveForImage(img);

      final mainCenterY = hasSubtitle ? -14.0 * uScale : 0.0;
      final mainDst = Rect.fromCenter(
        center: Offset(0, mainCenterY),
        width: 408.0 * uScale,
        height: 45.0 * uScale,
      );

      // Subtle cyan halo pass behind the crisp white official glyphs
      final glowPaint = Paint()
        ..filterQuality = FilterQuality.medium
        ..colorFilter = ColorFilter.mode(
          ArcadeXversePalette.xverseCyan.withValues(alpha: 0.65 * opacity),
          BlendMode.srcIn,
        )
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4.0 * uScale);
      canvas.drawImageRect(img, mainSrc, mainDst, glowPaint);

      final emblemPaint = Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(255, 255, 255, opacity);
      canvas.drawImageRect(img, mainSrc, mainDst, emblemPaint);

      // Clean gold-trimmed version / transition subtitle cleanly below main logo
      final labelText =
          hasSubtitle ? subtitle!.trim().toUpperCase() : 'v2.50  X-VERSE';
      final subTp = TextPainter(
        text: TextSpan(
          text: labelText,
          style: TextStyle(
            fontSize: 16.0 * uScale,
            fontWeight: FontWeight.w900,
            letterSpacing: 3.4 * uScale,
            color: ArcadeXversePalette.xverseYellow.withValues(alpha: opacity),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      subTp.paint(
        canvas,
        Offset(-subTp.width * 0.5, 22.0 * uScale),
      );
    } else {
      // Crisp vector fallback when DDS not mounted in headless test
      final titleTp = TextPainter(
        text: TextSpan(
          text: 'CHUNITHM X-VERSE',
          style: TextStyle(
            fontSize: 32.0 * uScale,
            fontWeight: FontWeight.w900,
            letterSpacing: 3.0 * uScale,
            color: ArcadeXversePalette.xverseWhite.withValues(alpha: opacity),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      titleTp.paint(
        canvas,
        Offset(-titleTp.width * 0.5, -titleTp.height * 0.5 - 12.0 * uScale),
      );

      final subTp = TextPainter(
        text: TextSpan(
          text: hasSubtitle ? subtitle!.trim().toUpperCase() : 'v2.50  LOADING',
          style: TextStyle(
            fontSize: 15.0 * uScale,
            fontWeight: FontWeight.w900,
            letterSpacing: 2.6 * uScale,
            color: ArcadeXversePalette.xverseYellow.withValues(alpha: opacity),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      subTp.paint(
        canvas,
        Offset(-subTp.width * 0.5, 20.0 * uScale),
      );
    }

    // Soft feathered additive sheen sweep across clasp (never washes out logo!)
    if (snapshot.sheenProgress > 0.01 && snapshot.sheenProgress < 0.99) {
      final sxSweep = -halfW - 60.0 * uScale +
          snapshot.sheenProgress * (plateW + 120.0 * uScale);
      final sheenW = 90.0 * uScale;
      final sheenPath = Path()
        ..moveTo(sxSweep + slant, -halfH)
        ..lineTo(sxSweep + slant + sheenW, -halfH)
        ..lineTo(sxSweep + sheenW, halfH)
        ..lineTo(sxSweep, halfH)
        ..close();
      canvas.drawPath(
        sheenPath,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: <Color>[
              const Color(0x00FFFFFF),
              Color.fromRGBO(255, 255, 255, 0.24 * opacity),
              const Color(0x00FFFFFF),
            ],
          ).createShader(Rect.fromLTWH(sxSweep, -halfH, sheenW + slant, plateH)),
      );
    }
    canvas.restore();

    // Outer double border (#182030 + #FFE100)
    canvas.drawPath(
      claspPath,
      Paint()
        ..color = ArcadeXversePalette.xverseNavyOutline.withValues(alpha: opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(2.5, 5.0 * uScale),
    );
    canvas.drawPath(
      claspPath,
      Paint()
        ..color = ArcadeXversePalette.xverseYellow.withValues(alpha: opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, 2.2 * uScale),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ArcadeMechanicalShutterPainter oldDelegate) {
    return oldDelegate.snapshot.phase != snapshot.phase ||
        oldDelegate.snapshot.doorClosure != snapshot.doorClosure ||
        oldDelegate.snapshot.recoilPx != snapshot.recoilPx ||
        oldDelegate.snapshot.emblemScale != snapshot.emblemScale ||
        oldDelegate.snapshot.emblemOpacity != snapshot.emblemOpacity ||
        oldDelegate.snapshot.flashIntensity != snapshot.flashIntensity ||
        oldDelegate.snapshot.sheenProgress != snapshot.sheenProgress ||
        oldDelegate.subtitle != subtitle ||
        oldDelegate.mateSkyImg != mateSkyImg ||
        oldDelegate.shutterRibImg != shutterRibImg ||
        oldDelegate.loopTextImg != loopTextImg ||
        oldDelegate.transitionEmblemImg != transitionEmblemImg;
  }
}
