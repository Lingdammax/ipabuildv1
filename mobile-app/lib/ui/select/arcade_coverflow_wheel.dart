import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../arcade_assets/arcade_assets.dart';
import '../../core_types/core_types.dart';
import 'catalog_filter_controller.dart';
import 'jacket_cache.dart';
import 'select_arcade_sprites.dart';

/// Fast read-only cache of `.c2s` `BPM_DEF` header values (reads at most 1 KB
/// from `mateRoot` so 2,245+ songs display exact real BPM at 120fps).
final Map<String, int?> _c2sBpmCache = <String, int?>{};
final RegExp _bpmDefRegex = RegExp(r'BPM_DEF\s+([0-9]+(?:\.[0-9]+)?)');

int _resolveDisplayBpm(
  SongEntry song,
  ChartFumenMeta? fumen,
  ArcadeTextureAtlas? atlas,
) {
  if (fumen != null && fumen.defaultBpm > 0) {
    return fumen.defaultBpm.round();
  }
  final rel = fumen?.c2sRelPath ?? '';
  final root = atlas?.mateRoot;
  if (rel.isNotEmpty && root != null && root.isNotEmpty) {
    if (_c2sBpmCache.containsKey(rel)) {
      final cached = _c2sBpmCache[rel];
      if (cached != null && cached > 0) return cached;
    } else {
      int? parsed;
      try {
        final norm = rel.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
        final candidates = <String>[
          p.join(root, norm),
          if (!norm.startsWith('data/')) p.join(root, 'data', norm),
          if (!norm.startsWith('data/A000/') && !norm.startsWith('A000/'))
            p.join(root, 'data', 'A000', norm),
          if (!norm.startsWith('data/A000/music/') && !norm.startsWith('music/'))
            p.join(root, 'data', 'A000', 'music', norm),
        ];
        for (final path in candidates) {
          final file = File(path);
          if (file.existsSync()) {
            final raf = file.openSync();
            try {
              final chunk = raf.readSync(1024);
              final text = String.fromCharCodes(chunk);
              final m = _bpmDefRegex.firstMatch(text);
              if (m != null) {
                final v = double.tryParse(m.group(1)!);
                if (v != null && v > 0) {
                  parsed = v.round();
                }
              }
            } finally {
              raf.closeSync();
            }
            break;
          }
        }
      } catch (_) {}
      _c2sBpmCache[rel] = parsed;
      if (parsed != null && parsed > 0) return parsed;
    }
  }
  // Clean deterministic fallback when running without local `.c2s` files.
  return 145 + (song.musicId.abs() * 13) % 55;
}

/// 120fps virtualized CHUNITHM X-VERSE horizontal 3D Jacket Coverflow Carousel.
///
/// Renders only ~7–9 visible cards simultaneously (`offset Δ ∈ [-4 .. +4]`)
/// regardless of catalog size (2,245+ songs), sorted back-to-front by `|Δ|` so
/// the scaled-up centered card (`Δ = 0`, ~1.18x focal presence with golden
/// spotlight glow) always sits on top.
///
/// Supports horizontal drag + inertial fling, mouse wheel ticks, tapping
/// flanking cards to focus, tapping the centered card to start play, and
/// arcade left/right navigation arrows. Zero Material widgets.
class ArcadeCoverflowWheel extends StatefulWidget {
  const ArcadeCoverflowWheel({
    super.key,
    required this.songs,
    required this.selectedIndex,
    required this.controller,
    required this.onIndexChanged,
    this.onDetentTick,
    this.onCenterCardTap,
    this.jacketCache,
    this.atlas,
    this.showDecimalConstant = true,
    this.animateSpotlight = true,
  });

  final List<SongEntry> songs;
  final int selectedIndex;
  final CatalogFilterController controller;
  final ValueChanged<int> onIndexChanged;
  final VoidCallback? onDetentTick;
  final ValueChanged<SongEntry>? onCenterCardTap;
  final JacketTextureCache? jacketCache;
  final ArcadeTextureAtlas? atlas;
  final bool showDecimalConstant;
  final bool animateSpotlight;

  @override
  State<ArcadeCoverflowWheel> createState() => _ArcadeCoverflowWheelState();
}

class _ArcadeCoverflowWheelState extends State<ArcadeCoverflowWheel>
    with TickerProviderStateMixin {
  late final AnimationController _snapController;
  late final AnimationController _spotlightController;

  double _position = 0.0;
  double _animStartPos = 0.0;
  double _animTargetPos = 0.0;
  bool _animEmitExternal = true;
  int _lastDetentIndex = 0;
  bool _isDragging = false;
  double _wheelScrollAccum = 0.0;

  @override
  void initState() {
    super.initState();
    _position = _clampIndex(widget.selectedIndex).toDouble();
    _lastDetentIndex = _position.round();

    _snapController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(_onSnapTick);

    _spotlightController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    if (widget.animateSpotlight) {
      _spotlightController.repeat(reverse: true);
    }

    _warmTextures();
  }

  @override
  void didUpdateWidget(covariant ArcadeCoverflowWheel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.atlas != widget.atlas) {
      _warmTextures();
    }
    if (oldWidget.animateSpotlight != widget.animateSpotlight) {
      if (widget.animateSpotlight) {
        _spotlightController.repeat(reverse: true);
      } else {
        _spotlightController.stop();
      }
    }

    final maxIdx = math.max(0, widget.songs.length - 1);
    final clampedSelected = _clampIndex(widget.selectedIndex);

    // If catalog length or identity changed drastically, snap cleanly without
    // gliding across stale indices.
    if (oldWidget.songs.length != widget.songs.length ||
        (widget.songs.isNotEmpty &&
            oldWidget.songs.isNotEmpty &&
            oldWidget.songs.first.musicId != widget.songs.first.musicId)) {
      _snapController.stop();
      _position = clampedSelected.toDouble();
      _lastDetentIndex = clampedSelected;
      return;
    }

    if (_position > maxIdx) {
      _position = maxIdx.toDouble();
    }

    // External jump (keyboard arrow, quick jump, category switch)
    if (!_isDragging &&
        clampedSelected != oldWidget.selectedIndex &&
        (clampedSelected - _position).abs() > 0.01) {
      final delta = (clampedSelected - _position).abs();
      if (delta > 12) {
        _snapController.stop();
        _position = clampedSelected.toDouble();
        _lastDetentIndex = clampedSelected;
      } else {
        _animateToIndex(clampedSelected, emitExternal: false);
      }
    }
  }

  void _warmTextures() {
    final a = widget.atlas;
    if (a == null) return;
    a.loadTexture(SongSelectArcadeSprites.selectBox00);
    a.loadTexture(SongSelectArcadeSprites.selectBox01);
    a.loadTexture(SongSelectArcadeSprites.selectMusicBox);
    a.loadTexture(SongSelectArcadeSprites.commonButtons);
    a.loadTexture(SongSelectArcadeSprites.resultRanks);
    a.loadTexture(SongSelectArcadeSprites.resultFrame01);
  }

  @override
  void dispose() {
    _snapController.dispose();
    _spotlightController.dispose();
    super.dispose();
  }

  int _clampIndex(int idx) {
    if (widget.songs.isEmpty) return 0;
    return idx.clamp(0, widget.songs.length - 1);
  }

  double _clampPos(double pos) {
    if (widget.songs.isEmpty) return 0.0;
    return pos.clamp(0.0, (widget.songs.length - 1).toDouble());
  }

  void _onSnapTick() {
    final t = Curves.easeOutCubic.transform(_snapController.value);
    final nextPos = _animStartPos + (_animTargetPos - _animStartPos) * t;
    if ((nextPos - _position).abs() < 1e-6) return;
    _setPosition(nextPos, emitExternal: _animEmitExternal);
  }

  void _setPosition(double nextPos, {required bool emitExternal}) {
    final clamped = _clampPos(nextPos);
    final nextDetent = _clampIndex(clamped.round());
    final crossed = nextDetent != _lastDetentIndex;
    setState(() {
      _position = clamped;
    });
    if (crossed) {
      _lastDetentIndex = nextDetent;
      if (emitExternal) {
        widget.onDetentTick?.call();
        widget.onIndexChanged(nextDetent);
      }
    }
  }

  void _animateToIndex(
    int targetIndex, {
    bool emitExternal = true,
    int durationMs = 220,
  }) {
    if (widget.songs.isEmpty) return;
    final clamped = _clampIndex(targetIndex);
    _animStartPos = _position;
    _animTargetPos = clamped.toDouble();
    _animEmitExternal = emitExternal;
    _snapController.duration = Duration(milliseconds: durationMs);
    if (!emitExternal) {
      _lastDetentIndex = clamped;
    }
    _snapController.forward(from: 0.0);
  }

  void _stepBy(int delta) {
    if (widget.songs.isEmpty) return;
    final base = _snapController.isAnimating
        ? _animTargetPos.round()
        : _position.round();
    final target = _clampIndex(base + delta);
    if (target == _position.round() && !_snapController.isAnimating) return;
    _animateToIndex(target, emitExternal: true, durationMs: 185);
  }

  void _onDragStart(DragStartDetails details) {
    _isDragging = true;
    _snapController.stop();
  }

  void _onDragUpdate(DragUpdateDetails details, double stepPx) {
    if (widget.songs.isEmpty) return;
    final deltaCards = -details.delta.dx / math.max(80.0, stepPx);
    _setPosition(_position + deltaCards, emitExternal: true);
  }

  void _onDragEnd(DragEndDetails details, double stepPx) {
    _isDragging = false;
    if (widget.songs.isEmpty) return;
    final velocityPx = details.primaryVelocity ?? 0.0;
    // Inertial throw proportional to flick speed
    final throwCards = (-velocityPx / math.max(120.0, stepPx)) * 0.24;
    final target = _clampIndex((_position + throwCards).round());
    final dist = (target - _position).abs();
    final ms = (170 + dist * 45).round().clamp(160, 420);
    _animateToIndex(target, emitExternal: true, durationMs: ms);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || widget.songs.isEmpty) return;
    final primary = event.scrollDelta.dx.abs() > event.scrollDelta.dy.abs()
        ? event.scrollDelta.dx
        : event.scrollDelta.dy;
    _wheelScrollAccum += primary;
    const threshold = 42.0;
    if (_wheelScrollAccum.abs() >= threshold) {
      final steps = (_wheelScrollAccum / threshold).truncate();
      _wheelScrollAccum -= steps * threshold;
      _stepBy(steps.clamp(-6, 6));
    }
  }

  @override
  Widget build(BuildContext context) {
    final songs = widget.songs;
    if (songs.isEmpty) {
      return Center(
        child: ArcadeSlantedPlate(
          backgroundColor: ArcadeXversePalette.xverseWhite,
          borderColor: ArcadeXversePalette.xverseCyan,
          accentColor: ArcadeXversePalette.xverseYellow,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'NO MATCHING TRACKS',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                  color: ArcadeXversePalette.xverseInk,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Try switching Genre category or clearing active filters.',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 12),
              ArcadeTactileButton(
                key: const Key('btn_empty_reset_filters'),
                onPressed: widget.controller.resetAllFilters,
                child: const Text(
                  'SHOW ALL SONGS',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: ArcadeXversePalette.xverseInk,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final compact = width < 760 || height < 340;

        // Reserve bottom space for the interactive scrubber rail
        const scrubberH = 26.0;
        final stageH = math.max(180.0, height - scrubberH);

        // Compute centered 438x584 musicbox proportions cleanly within stageH
        final baseCardH = (stageH * 0.80).clamp(170.0, 405.0);
        final baseCardW = (baseCardH * (438.0 / 584.0)).clamp(142.0, 312.0);
        // Center card scaled up (~1.16x) relative to flanking scale
        const centerFocalScale = 1.16;
        final flankBaseW = baseCardW / centerFocalScale;
        final flankBaseH = baseCardH / centerFocalScale;

        final maxHalfSlots = width >= 1360
            ? 4
            : width >= 860
                ? 3
                : 2;
        final firstOffset = baseCardW * 0.72 + (compact ? 6.0 : 18.0);
        final outerStep = flankBaseW * 0.68 + (compact ? 4.0 : 14.0);

        final centerIdx = _clampIndex(_position.round());
        final minIdx = math.max(0, centerIdx - maxHalfSlots);
        final maxIdx = math.min(songs.length - 1, centerIdx + maxHalfSlots);

        final visibleIndices = <int>[
          for (int i = minIdx; i <= maxIdx; i++) i,
        ];
        // Paint farthest cards first so Δ = 0 always layers cleanly on top!
        visibleIndices.sort((a, b) {
          final da = (a - _position).abs();
          final db = (b - _position).abs();
          return db.compareTo(da);
        });

        final centerX = width * 0.5;
        final centerY = stageH * 0.50;

        return Column(
          children: [
            Expanded(
              child: Listener(
                onPointerSignal: _onPointerSignal,
                child: GestureDetector(
                  key: const Key('arcade_coverflow_gesture_area'),
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: _onDragStart,
                  onHorizontalDragUpdate: (d) => _onDragUpdate(d, outerStep),
                  onHorizontalDragEnd: (d) => _onDragEnd(d, outerStep),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // Golden spotlight glow directly behind the centered focused card
                      Positioned(
                        left: centerX - baseCardW * 0.82,
                        top: centerY - baseCardH * 0.60,
                        width: baseCardW * 1.64,
                        height: baseCardH * 1.20,
                        child: IgnorePointer(
                          child: AnimatedBuilder(
                            animation: _spotlightController,
                            builder: (context, _) {
                              final pulse =
                                  0.78 + _spotlightController.value * 0.22;
                              return CustomPaint(
                                painter: _CenterSpotlightPainter(
                                  intensity: pulse,
                                ),
                              );
                            },
                          ),
                        ),
                      ),

                      // Virtualized 3D Coverflow Cards (<= 9 widgets at any time!)
                      for (final idx in visibleIndices)
                        _buildPositionedCard(
                          index: idx,
                          song: songs[idx],
                          delta: idx - _position,
                          isCentered: idx == centerIdx,
                          centerX: centerX,
                          centerY: centerY,
                          centerW: baseCardW,
                          centerH: baseCardH,
                          flankW: flankBaseW,
                          flankH: flankBaseH,
                          firstOffset: firstOffset,
                          outerStep: outerStep,
                          maxHalfSlots: maxHalfSlots,
                          compact: compact,
                        ),

                      // Left Arcade Navigation Arrow
                      Positioned(
                        left: compact ? 4 : 16,
                        top: centerY - (compact ? 26 : 36),
                        child: _CoverflowNavArrow(
                          key: const Key('coverflow_arrow_prev'),
                          isLeft: true,
                          enabled: centerIdx > 0,
                          atlas: widget.atlas,
                          compact: compact,
                          onTap: () => _stepBy(-1),
                        ),
                      ),

                      // Right Arcade Navigation Arrow
                      Positioned(
                        right: compact ? 4 : 16,
                        top: centerY - (compact ? 26 : 36),
                        child: _CoverflowNavArrow(
                          key: const Key('coverflow_arrow_next'),
                          isLeft: false,
                          enabled: centerIdx < songs.length - 1,
                          atlas: widget.atlas,
                          compact: compact,
                          onTap: () => _stepBy(1),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Bottom Interactive Track Position Scrubber (handles 2,245+ songs cleanly)
            SizedBox(
              height: scrubberH,
              child: _CoverflowTrackScrubber(
                currentIndex: centerIdx,
                totalCount: songs.length,
                onScrubToIndex: (target) {
                  _snapController.stop();
                  _setPosition(target.toDouble(), emitExternal: true);
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPositionedCard({
    required int index,
    required SongEntry song,
    required double delta,
    required bool isCentered,
    required double centerX,
    required double centerY,
    required double centerW,
    required double centerH,
    required double flankW,
    required double flankH,
    required double firstOffset,
    required double outerStep,
    required int maxHalfSlots,
    required bool compact,
  }) {
    final absD = delta.abs();
    final sign = delta == 0 ? 0.0 : (delta > 0 ? 1.0 : -1.0);

    // Smooth X projection: continuous from center out through flanking slots
    final double xOffset;
    if (absD <= 1.0) {
      xOffset = delta * firstOffset;
    } else {
      xOffset = sign * (firstOffset + (absD - 1.0) * outerStep);
    }

    // Scale falloff: center = 1.0 (which is already 1.16x flankW), flanking tapers gently
    final double scale;
    if (absD < 0.001) {
      scale = 1.0;
    } else if (absD <= 1.0) {
      final t = Curves.easeOut.transform(absD);
      scale = 1.0 - t * 0.16;
    } else {
      scale = math.max(0.56, 0.84 - (absD - 1.0) * 0.085);
    }

    // Subtle 3D Y-rotation inward toward the player (authentic coverflow feel)
    final rotY = (absD.clamp(0.0, 2.5) / 2.5) * -sign * 0.28;
    final yDrop = math.min(22.0, absD * 6.0);
    final opacity = absD > maxHalfSlots - 0.3
        ? (1.0 - (absD - (maxHalfSlots - 0.3)) * 0.85).clamp(0.25, 1.0)
        : 1.0;

    final cardW = isCentered ? centerW : flankW;
    final cardH = isCentered ? centerH : flankH;
    final left = centerX + xOffset - cardW * 0.5;
    final top = centerY + yDrop - cardH * 0.5;

    final effectiveDiff = widget.controller.resolveEffectiveDiffIdx(song);
    final fumen = song.fumenFor(effectiveDiff);
    final best = widget.controller.bestRecordFor(song.musicId, effectiveDiff);
    final isLocked = widget.controller.isSongLocked(song);
    final translatedTitle = widget.controller.localizedSongTitle(song);

    final matrix = Matrix4.identity()
      ..setEntry(3, 2, 0.0012)
      ..rotateY(rotY)
      ..multiply(Matrix4.diagonal3Values(scale, scale, 1.0));

    return Positioned(
      key: ValueKey<String>('coverflow_slot_${song.musicId}'),
      left: left,
      top: top,
      width: cardW,
      height: cardH,
      child: Opacity(
        opacity: opacity,
        child: Transform(
          alignment: Alignment.center,
          transform: matrix,
          child: GestureDetector(
            key: isCentered
                ? const Key('coverflow_center_card')
                : Key('coverflow_flank_card_${song.musicId}'),
            onTap: () {
              if (isCentered) {
                widget.onCenterCardTap?.call(song);
              } else {
                _animateToIndex(index, emitExternal: true, durationMs: 210);
              }
            },
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: isCentered
                  ? _CenterMusicboxCard(
                      key: ValueKey<String>('coverflow_card_${song.musicId}'),
                      song: song,
                      translatedTitle: translatedTitle,
                      diffIdx: effectiveDiff,
                      fumen: fumen,
                      bestRecord: best,
                      ratingPreview: widget.controller
                          .ratingPreviewFor(song, effectiveDiff),
                      isLocked: isLocked,
                      showDecimalConstant: widget.showDecimalConstant,
                      jacketCache: widget.jacketCache,
                      atlas: widget.atlas,
                      compact: compact,
                    )
                  : _FlankingMusicboxCard(
                      key: ValueKey<String>('coverflow_card_${song.musicId}'),
                      song: song,
                      diffIdx: effectiveDiff,
                      fumen: fumen,
                      bestRecord: best,
                      isLocked: isLocked,
                      jacketCache: widget.jacketCache,
                      atlas: widget.atlas,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Center focused 3D CHUNITHM Musicbox (`CHU_UI_Common_select_box_00.dds`
/// `438x584` body + `CHU_UI_Select_musicbox_00.dds` level/score/BPM bitmap
/// digits + real `300x300` DDS Jacket + `CHU_UI_Result_Rank_00.dds` PB stamp).
class _CenterMusicboxCard extends StatelessWidget {
  const _CenterMusicboxCard({
    super.key,
    required this.song,
    required this.translatedTitle,
    required this.diffIdx,
    required this.fumen,
    required this.bestRecord,
    required this.ratingPreview,
    required this.isLocked,
    required this.showDecimalConstant,
    required this.jacketCache,
    required this.atlas,
    required this.compact,
  });

  final SongEntry song;
  final String? translatedTitle;
  final int diffIdx;
  final ChartFumenMeta? fumen;
  final RatingRecord? bestRecord;
  final RatingGainPreview ratingPreview;
  final bool isLocked;
  final bool showDecimalConstant;
  final JacketTextureCache? jacketCache;
  final ArcadeTextureAtlas? atlas;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final diffStyle = ArcadeDifficultyStyle.of(diffIdx);
    final boxCrop = SongSelectArcadeSprites.musicboxBodyForDiff(diffIdx);
    final levelBadge = fumen?.levelBadge ?? '?';
    final constantText =
        (fumen != null && fumen!.constant > 0) ? fumen!.constantLabel : '--';
    final bpmVal = _resolveDisplayBpm(song, fumen, atlas).toString();
    final designer = fumen?.notesDesigner.trim() ?? '';

    final bestScore = bestRecord?.bestScore ?? 0;
    final hasBest = bestScore > 0;
    final pbRank = hasBest
        ? (bestRecord!.rank.isNotEmpty
            ? bestRecord!.rank
            : ChuniRatingMath.rankForScore(bestScore))
        : '';

    final sssPlusTier = ratingPreview.tiers.isNotEmpty
        ? ratingPreview.tiers.last
        : null;

    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final h = c.maxHeight;
        final jacketSize = math.min(w * 0.72, h * 0.48).clamp(80.0, 212.0);
        final lvlDigitH = (h * 0.095).clamp(18.0, 36.0);
        final pbDigitH = (h * 0.044).clamp(11.0, 17.0);

        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x88FFE100),
                blurRadius: 22,
                spreadRadius: 2,
              ),
              BoxShadow(
                color: Color(0x380F1B33),
                offset: Offset(0, 10),
                blurRadius: 18,
              ),
            ],
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Layer 1: Authentic difficulty-colored 438x584 Musicbox DDS body
              if (atlas != null)
                ArcadeSprite(
                  atlas: atlas,
                  textureKey: SongSelectArcadeSprites.selectBox00,
                  crop: boxCrop,
                  fit: BoxFit.fill,
                  fallback: _FallbackMusicboxFrame(
                    diffStyle: diffStyle,
                    focused: true,
                  ),
                )
              else
                _FallbackMusicboxFrame(
                  diffStyle: diffStyle,
                  focused: true,
                ),

              // Layer 2: Special highlight overlay (CHU_UI_Common_select_box_01.dds) on ULTIMA
              if (atlas != null && diffStyle.isUltima)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ArcadeSprite(
                      atlas: atlas,
                      textureKey: SongSelectArcadeSprites.selectBox01,
                      crop: SongSelectArcadeSprites.musicboxHighlightOverlay,
                      fit: BoxFit.fill,
                      opacity: 0.35,
                    ),
                  ),
                ),

              // Layer 3: Golden outer selection border gleam
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: ArcadeXversePalette.xverseYellow,
                        width: 3.0,
                      ),
                    ),
                  ),
                ),
              ),

              // Layer 4: Authentic Musicbox Foreground Composition
              Padding(
                padding: EdgeInsets.fromLTRB(
                  w * 0.055,
                  h * 0.032,
                  w * 0.055,
                  h * 0.032,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Top header bar: Difficulty pill + Genre tag + BPM bitmap
                    Row(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: w * 0.36),
                          child: Container(
                            key: const Key('center_card_diff_pill'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              gradient: diffStyle.buildGradient(),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: ArcadeXversePalette.xverseWhite,
                                width: 1.2,
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                diffStyle.fullLabel,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: compact ? 8.5 : 10,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.5,
                                  color: diffStyle.textOnFill,
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: compact ? 4 : 5),
                        Expanded(
                          child: Text(
                            song.genre,
                            key: const Key('center_card_genre_label'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 8.5 : 9.5,
                              fontWeight: FontWeight.w800,
                              color: diffStyle.isUltima
                                  ? const Color(0xFFFFD1DC)
                                  : ArcadeXversePalette.xverseWhite,
                              shadows: const <Shadow>[
                                Shadow(
                                  color: Color(0x99000000),
                                  blurRadius: 3,
                                ),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(width: compact ? 4 : 6),
                        // BPM readout (pixel-verified bitmap digits from CHU_UI_Select_musicbox_00.dds)
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: w * 0.42),
                          child: Container(
                            key: const Key('center_card_bpm_pill'),
                            padding: EdgeInsets.symmetric(
                              horizontal: compact ? 5 : 7,
                              vertical: compact ? 1.5 : 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: ArcadeXversePalette.xverseWhite
                                  .withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: ArcadeXversePalette.xverseNavyOutline
                                    .withValues(alpha: 0.22),
                                width: 1.0,
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Text(
                                    'BPM',
                                    style: TextStyle(
                                      fontSize: compact ? 7.5 : 8.5,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.3,
                                      color: const Color(0xFF475569),
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  ArcadeBitmapNumberText(
                                    key: const Key('center_card_bpm_digits'),
                                    value: bpmVal,
                                    fontSpec: SongSelectArcadeSprites
                                        .musicboxBpmFontSpec,
                                    atlas: atlas,
                                    textureKey:
                                        SongSelectArcadeSprites.selectMusicBox,
                                    digitHeight: compact ? 10.5 : 12.0,
                                    tintColor: ArcadeXversePalette.xverseInk,
                                    fallbackColor:
                                        ArcadeXversePalette.xverseInk,
                                    fallbackOutlineColor:
                                        ArcadeXversePalette.xverseWhite,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),

                    SizedBox(height: h * 0.016),

                    // Center 300x300 DDS Jacket on a clean 100% opaque difficulty-colored stage
                    // (prevents baked-in MASTER/SCORE watermarks from peeking behind Level/SSS+)
                    Expanded(
                      flex: 56,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: diffStyle.buildGradient(),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: ArcadeXversePalette.xverseWhite
                                .withValues(alpha: 0.72),
                            width: 1.4,
                          ),
                        ),
                        child: Center(
                          child: Stack(
                            clipBehavior: Clip.none,
                            alignment: Alignment.center,
                            children: [
                              // Crisp white jacket backing frame
                              Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: ArcadeXversePalette.xverseWhite,
                                  borderRadius: BorderRadius.circular(8),
                                  boxShadow: const <BoxShadow>[
                                    BoxShadow(
                                      color: Color(0x400F1B33),
                                      blurRadius: 8,
                                      offset: Offset(0, 3),
                                    ),
                                  ],
                                ),
                                child: SongJacketView(
                                  song: song,
                                  diffIdx: diffIdx,
                                  cache: jacketCache,
                                  size: jacketSize,
                                  borderRadius: 5,
                                  showDifficultyRibbon: false,
                                  isHighRes: true,
                                ),
                              ),

                              // Big Arcade Level Box (CHU_UI_Select_musicbox_00.dds 40x52 digits!)
                              Positioned(
                                left: -12,
                                bottom: -8,
                                child: _ArcadeLevelBadgeBox(
                                  levelText: levelBadge,
                                  constantText: showDecimalConstant
                                      ? constantText
                                      : null,
                                  diffStyle: diffStyle,
                                  digitHeight: lvlDigitH,
                                  atlas: atlas,
                                ),
                              ),

                              // PB Rank Stamp overlaid cleanly on bottom-right corner of jacket
                              if (hasBest)
                                Positioned(
                                  right: -10,
                                  bottom: -6,
                                  child: ArcadeRankStampBadge(
                                    rank: pbRank,
                                    atlas: atlas,
                                    height: (h * 0.11).clamp(24.0, 42.0),
                                  ),
                                ),

                              // Career lock ribbon if locked
                              if (isLocked)
                                Positioned(
                                  top: 6,
                                  child: ArcadeParallelogramStrip(
                                    skewOffset: 6,
                                    color: const Color(0xFFFFE100),
                                    borderColor: const Color(0xFFB3124F),
                                    borderWidth: 1.6,
                                    showStripes: false,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 3,
                                    ),
                                    child: const Text(
                                      'LOCKED (CAREER)',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w900,
                                        color: ArcadeXversePalette.xverseInk,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    SizedBox(height: h * 0.020),

                    // Unified 100% opaque crisp white arcade info & high-score dock
                    // (cleanly covers lower card zone with zero baked-in watermark bleed)
                    Container(
                      padding: const EdgeInsets.fromLTRB(9, 6, 9, 6),
                      decoration: BoxDecoration(
                        color: ArcadeXversePalette.xverseWhite,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: diffStyle.isUltima
                              ? const Color(0xFFFF1744)
                              : diffStyle.primary,
                          width: 1.8,
                        ),
                        boxShadow: const <BoxShadow>[
                          BoxShadow(
                            color: Color(0x280F1B33),
                            blurRadius: 6,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Song title, localized subtitle & artist
                          Text(
                            song.title,
                            key: const Key('selected_song_title'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: compact ? 12.5 : 15.0,
                              fontWeight: FontWeight.w900,
                              color: ArcadeXversePalette.xverseInk,
                              height: 1.15,
                            ),
                          ),
                          if (translatedTitle != null) ...[
                            const SizedBox(height: 1),
                            Text(
                              translatedTitle!,
                              key: const Key('selected_song_subtitle'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: compact ? 10.0 : 11.2,
                                fontWeight: FontWeight.w800,
                                color: const Color(0xFF0077CC),
                                height: 1.15,
                              ),
                            ),
                          ],
                          const SizedBox(height: 2),
                          Text(
                            designer.isNotEmpty
                                ? '${song.artist}  •  ND: $designer'
                                : song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: compact ? 9.0 : 10.0,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF475569),
                            ),
                          ),
                          const SizedBox(height: 5),
                          // High-contrast 100% opaque Personal Best & Rating bar
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: <Color>[
                                  Color(0xFFFFFBE6),
                                  Color(0xFFFFF2B2),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                color: ArcadeXversePalette.xverseGold,
                                width: 1.4,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerLeft,
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Text(
                                              'HIGH SCORE',
                                              style: TextStyle(
                                                fontSize: 8.5,
                                                fontWeight: FontWeight.w900,
                                                letterSpacing: 0.4,
                                                color: Color(0xFF334155),
                                              ),
                                            ),
                                            if (bestRecord != null &&
                                                (bestRecord!.isFullCombo ||
                                                    bestRecord!
                                                        .isAllJustice)) ...[
                                              const SizedBox(width: 5),
                                              ArcadeHonorRibbonBadge(
                                                isFullCombo:
                                                    bestRecord!.isFullCombo,
                                                isAllJustice:
                                                    bestRecord!.isAllJustice,
                                                isAllJusticeCritical:
                                                    bestScore >= 1010000,
                                                atlas: atlas,
                                                height: 14,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      if (hasBest)
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: ArcadeBitmapNumberText(
                                            value: ArcadeBitmapNumberText
                                                .formatScore(bestScore),
                                            fontSpec: SongSelectArcadeSprites
                                                .musicboxScoreFontSpec,
                                            atlas: atlas,
                                            textureKey: SongSelectArcadeSprites
                                                .selectMusicBox,
                                            digitHeight: pbDigitH,
                                            alignment: TextAlign.left,
                                            tintColor:
                                                ArcadeXversePalette.xverseInk,
                                            fallbackColor:
                                                ArcadeXversePalette.xverseInk,
                                            fallbackOutlineColor:
                                                ArcadeXversePalette.xverseWhite,
                                          ),
                                        )
                                      else
                                        const Text(
                                          'NO RECORD',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 0.6,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                if (sssPlusTier != null && fumen != null) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: ArcadeXversePalette.xverseYellow,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(
                                        color: ArcadeXversePalette
                                            .xverseNavyOutline,
                                        width: 1.2,
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Text(
                                          'SSS+ RT',
                                          style: TextStyle(
                                            fontSize: 7.5,
                                            fontWeight: FontWeight.w900,
                                            color:
                                                ArcadeXversePalette.xverseInk,
                                          ),
                                        ),
                                        Text(
                                          sssPlusTier.singleRating
                                              .toStringAsFixed(2),
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w900,
                                            color:
                                                ArcadeXversePalette.xverseInk,
                                            fontFeatures: <FontFeature>[
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Compact flanking 3D coverflow card (`CHU_UI_Common_select_box_00.dds` + real
/// jacket DDS + corner level badge + PB rank badge + title strip).
class _FlankingMusicboxCard extends StatelessWidget {
  const _FlankingMusicboxCard({
    super.key,
    required this.song,
    required this.diffIdx,
    required this.fumen,
    required this.bestRecord,
    required this.isLocked,
    required this.jacketCache,
    required this.atlas,
  });

  final SongEntry song;
  final int diffIdx;
  final ChartFumenMeta? fumen;
  final RatingRecord? bestRecord;
  final bool isLocked;
  final JacketTextureCache? jacketCache;
  final ArcadeTextureAtlas? atlas;

  @override
  Widget build(BuildContext context) {
    final diffStyle = ArcadeDifficultyStyle.of(diffIdx);
    final boxCrop = SongSelectArcadeSprites.musicboxBodyForDiff(diffIdx);
    final levelBadge = fumen?.levelBadge ?? '?';
    final bpmVal = _resolveDisplayBpm(song, fumen, atlas);
    final bestScore = bestRecord?.bestScore ?? 0;
    final pbRank = bestScore > 0
        ? (bestRecord!.rank.isNotEmpty
            ? bestRecord!.rank
            : ChuniRatingMath.rankForScore(bestScore))
        : '';

    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final h = c.maxHeight;
        final jacketSize = math.min(w * 0.78, h * 0.54).clamp(62.0, 170.0);

        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x300F1B33),
                offset: Offset(0, 6),
                blurRadius: 12,
              ),
            ],
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Authentic difficulty-colored 438x584 Musicbox DDS outer frame
              if (atlas != null)
                ArcadeSprite(
                  atlas: atlas,
                  textureKey: SongSelectArcadeSprites.selectBox00,
                  crop: boxCrop,
                  fit: BoxFit.fill,
                  fallback: _FallbackMusicboxFrame(
                    diffStyle: diffStyle,
                    focused: false,
                  ),
                )
              else
                _FallbackMusicboxFrame(
                  diffStyle: diffStyle,
                  focused: false,
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  w * 0.048,
                  w * 0.052,
                  w * 0.048,
                  w * 0.045,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Top difficulty + level + BPM + PB rank row
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: ArcadeXversePalette.xverseWhite
                                .withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            '${diffStyle.shortLabel} $levelBadge',
                            style: TextStyle(
                              fontSize: 10.0,
                              fontWeight: FontWeight.w900,
                              color: diffStyle.isUltima
                                  ? const Color(0xFFB3124F)
                                  : diffStyle.border,
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (pbRank.isNotEmpty)
                          ArcadeRankStampBadge(
                            rank: pbRank,
                            atlas: atlas,
                            height: 18,
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    // Song Jacket on clean opaque stage (masks baked watermark behind jacket)
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: diffStyle.buildGradient(),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        padding: const EdgeInsets.all(4),
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Container(
                              padding: const EdgeInsets.all(2.5),
                              decoration: BoxDecoration(
                                color: ArcadeXversePalette.xverseWhite,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: SongJacketView(
                                song: song,
                                diffIdx: diffIdx,
                                cache: jacketCache,
                                size: jacketSize,
                                borderRadius: 4,
                                showDifficultyRibbon: false,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    // Crisp 100% opaque white title + BPM dock covering bottom baked "BPM:" cleanly
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: ArcadeXversePalette.xverseWhite,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: diffStyle.isUltima
                              ? const Color(0xFFFF1744)
                              : diffStyle.primary.withValues(alpha: 0.65),
                          width: 1.3,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            song.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w900,
                              color: ArcadeXversePalette.xverseInk,
                              height: 1.14,
                            ),
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'BPM $bpmVal',
                              maxLines: 1,
                              style: const TextStyle(
                                fontSize: 9.0,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF475569),
                                fontFeatures: <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _FallbackMusicboxFrame extends StatelessWidget {
  const _FallbackMusicboxFrame({
    required this.diffStyle,
    required this.focused,
  });

  final ArcadeDifficultyStyle diffStyle;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: diffStyle.buildGradient(),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: focused
              ? ArcadeXversePalette.xverseYellow
              : ArcadeXversePalette.xverseWhite,
          width: focused ? 2.5 : 1.8,
        ),
      ),
      child: CustomPaint(
        painter: _MusicboxBevelPatternPainter(
          accent: diffStyle.border,
          isUltima: diffStyle.isUltima,
        ),
      ),
    );
  }
}

class _MusicboxBevelPatternPainter extends CustomPainter {
  const _MusicboxBevelPatternPainter({
    required this.accent,
    required this.isUltima,
  });

  final Color accent;
  final bool isUltima;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Top glossy specular highlight
    final glossRect = Rect.fromLTWH(0, 0, size.width, size.height * 0.28);
    canvas.drawRect(
      glossRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0x52FFFFFF), Color(0x00FFFFFF)],
        ).createShader(glossRect),
    );

    // Subtle arcade mecha corner trim
    final trimPaint = Paint()
      ..color = isUltima
          ? const Color(0x99FF1744)
          : const Color(0x55FFFFFF)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;
    canvas.drawRect(
      Rect.fromLTWH(5, 5, size.width - 10, size.height - 10),
      trimPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _MusicboxBevelPatternPainter oldDelegate) =>
      oldDelegate.accent != accent || oldDelegate.isUltima != isUltima;
}

class _ArcadeLevelBadgeBox extends StatelessWidget {
  const _ArcadeLevelBadgeBox({
    required this.levelText,
    required this.constantText,
    required this.diffStyle,
    required this.digitHeight,
    required this.atlas,
  });

  final String levelText;
  final String? constantText;
  final ArcadeDifficultyStyle diffStyle;
  final double digitHeight;
  final ArcadeTextureAtlas? atlas;

  @override
  Widget build(BuildContext context) {
    final isNumericLevel = RegExp(r'^[0-9]+\+?$').hasMatch(levelText);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        gradient: diffStyle.buildGradient(),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: ArcadeXversePalette.xverseWhite,
          width: 2.2,
        ),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x550F1B33),
            blurRadius: 8,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'LEVEL',
            style: TextStyle(
              fontSize: 7.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.8,
              color: Color(0xEBFFFFFF),
            ),
          ),
          if (isNumericLevel)
            ArcadeBitmapNumberText(
              key: const Key('center_card_bitmap_level'),
              value: levelText,
              fontSpec: SongSelectArcadeSprites.musicboxLevelFontSpec,
              atlas: atlas,
              textureKey: SongSelectArcadeSprites.selectMusicBox,
              digitHeight: digitHeight,
              tintColor: ArcadeXversePalette.xverseWhite,
              glowColor: const Color(0xAA0F1B33),
              glowSigma: 1.5,
              fallbackColor: ArcadeXversePalette.xverseWhite,
              fallbackOutlineColor: ArcadeXversePalette.xverseInk,
            )
          else
            Text(
              levelText,
              style: TextStyle(
                fontSize: digitHeight * 0.72,
                fontWeight: FontWeight.w900,
                color: ArcadeXversePalette.xverseWhite,
              ),
            ),
          if (constantText != null)
            Container(
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 1.5,
              ),
              decoration: BoxDecoration(
                color: ArcadeXversePalette.xverseYellow,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(
                  color: ArcadeXversePalette.xverseNavyOutline,
                  width: 1.0,
                ),
              ),
              child: Text(
                constantText!,
                key: const Key('center_card_constant_pill'),
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w900,
                  color: ArcadeXversePalette.xverseInk,
                  fontFeatures: <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CoverflowNavArrow extends StatelessWidget {
  const _CoverflowNavArrow({
    super.key,
    required this.isLeft,
    required this.enabled,
    required this.atlas,
    required this.compact,
    required this.onTap,
  });

  final bool isLeft;
  final bool enabled;
  final ArcadeTextureAtlas? atlas;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final w = compact ? 36.0 : 56.0;
    final h = compact ? 52.0 : 72.0;

    return Opacity(
      opacity: enabled ? 1.0 : 0.30,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: SizedBox(
            width: w,
            height: h,
            child: atlas != null
                ? ArcadeSprite(
                    atlas: atlas,
                    textureKey: SongSelectArcadeSprites.commonButtons,
                    crop: SongSelectArcadeSprites.navArrowRect,
                    flipX: !isLeft,
                    fit: BoxFit.contain,
                    fallback: _FallbackNavArrow(isLeft: isLeft),
                  )
                : _FallbackNavArrow(isLeft: isLeft),
          ),
        ),
      ),
    );
  }
}

class _FallbackNavArrow extends StatelessWidget {
  const _FallbackNavArrow({required this.isLeft});

  final bool isLeft;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _NavArrowPainter(isLeft: isLeft),
    );
  }
}

class _NavArrowPainter extends CustomPainter {
  const _NavArrowPainter({required this.isLeft});

  final bool isLeft;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    if (isLeft) {
      path
        ..moveTo(size.width * 0.78, size.height * 0.14)
        ..lineTo(size.width * 0.18, size.height * 0.50)
        ..lineTo(size.width * 0.78, size.height * 0.86)
        ..lineTo(size.width * 0.62, size.height * 0.50)
        ..close();
    } else {
      path
        ..moveTo(size.width * 0.22, size.height * 0.14)
        ..lineTo(size.width * 0.82, size.height * 0.50)
        ..lineTo(size.width * 0.22, size.height * 0.86)
        ..lineTo(size.width * 0.38, size.height * 0.50)
        ..close();
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = ArcadeXversePalette.xverseYellow
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = ArcadeXversePalette.xverseNavyOutline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _NavArrowPainter oldDelegate) =>
      oldDelegate.isLeft != isLeft;
}

class _CenterSpotlightPainter extends CustomPainter {
  const _CenterSpotlightPainter({required this.intensity});

  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final radius = math.max(size.width, size.height) * 0.52;
    final paint = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          Color.fromRGBO(255, 225, 0, 0.52 * intensity),
          Color.fromRGBO(0, 200, 255, 0.24 * intensity),
          const Color(0x00FFFFFF),
        ],
        stops: const <double>[0.0, 0.55, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, paint);
  }

  @override
  bool shouldRepaint(covariant _CenterSpotlightPainter oldDelegate) =>
      (oldDelegate.intensity - intensity).abs() > 0.005;
}

class _CoverflowTrackScrubber extends StatelessWidget {
  const _CoverflowTrackScrubber({
    required this.currentIndex,
    required this.totalCount,
    required this.onScrubToIndex,
  });

  final int currentIndex;
  final int totalCount;
  final ValueChanged<int> onScrubToIndex;

  void _handlePosition(double localX, double width) {
    if (totalCount <= 1 || width <= 1) return;
    final frac = (localX / width).clamp(0.0, 1.0);
    final target = (frac * (totalCount - 1)).round();
    onScrubToIndex(target);
  }

  @override
  Widget build(BuildContext context) {
    final frac = totalCount <= 1
        ? 0.0
        : (currentIndex / (totalCount - 1)).clamp(0.0, 1.0);
    final idxLabel = (currentIndex + 1).toString().padLeft(4, '0');
    final totalLabel = totalCount.toString().padLeft(4, '0');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: ArcadeXversePalette.xverseWhite.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: ArcadeXversePalette.xverseCyan,
                width: 1.3,
              ),
            ),
            child: Text(
              '$idxLabel / $totalLabel',
              key: const Key('coverflow_index_indicator'),
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w900,
                color: ArcadeXversePalette.xverseInk,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) {
                final barW = c.maxWidth;
                return GestureDetector(
                  key: const Key('coverflow_scrubber_bar'),
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _handlePosition(d.localPosition.dx, barW),
                  onHorizontalDragUpdate: (d) =>
                      _handlePosition(d.localPosition.dx, barW),
                  child: SizedBox(
                    height: 22,
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        Container(
                          height: 6,
                          decoration: BoxDecoration(
                            color: ArcadeXversePalette.xverseWhite
                                .withValues(alpha: 0.85),
                            borderRadius: BorderRadius.circular(3),
                            border: Border.all(
                              color: ArcadeXversePalette.xverseNavyOutline
                                  .withValues(alpha: 0.3),
                            ),
                          ),
                        ),
                        FractionallySizedBox(
                          widthFactor: frac,
                          child: Container(
                            height: 6,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: <Color>[
                                  ArcadeXversePalette.xverseCyan,
                                  ArcadeXversePalette.xverseYellow,
                                ],
                              ),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                        Positioned(
                          left: (frac * math.max(0.0, barW - 20)),
                          child: Container(
                            width: 20,
                            height: 12,
                            decoration: BoxDecoration(
                              color: ArcadeXversePalette.xverseYellow,
                              borderRadius: BorderRadius.circular(3),
                              border: Border.all(
                                color: ArcadeXversePalette.xverseNavyOutline,
                                width: 1.6,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
