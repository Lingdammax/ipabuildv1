import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import 'jacket_cache.dart';

/// Standard VFS-relative `.dds` artwork path resolvers for optional native
/// stage backdrops and character portraits (with graceful fallback when absent).
class ChuniArtworkPaths {
  const ChuniArtworkPaths._();

  static const String defaultStageRelPath =
      'data/A000/stage/stage027901/CHU_UI_Stage_27901.dds';

  static const String defaultFieldWallRelPath =
      'data/A000/ddsFieldWall/ddsFieldWall0003/CHU_UI_Fieldwall_0003.dds';

  static const String defaultCharacterRelPath =
      'data/A000/ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds';

  static List<String> stageCandidates({
    int stageId = 27901,
    String? customPath,
  }) {
    final out = <String>[];
    void addUnique(String path) {
      if (path.isNotEmpty && !out.contains(path)) out.add(path);
    }

    if (customPath != null && customPath.trim().isNotEmpty) {
      addUnique(customPath.trim());
    }
    final safeId = stageId <= 1 ? 27901 : stageId;
    final id6 = safeId.toString().padLeft(6, '0');
    final id5 = safeId.toString().padLeft(5, '0');
    addUnique('data/A000/stage/stage$id6/CHU_UI_Stage_$id5.dds');
    addUnique('A000/stage/stage$id6/CHU_UI_Stage_$id5.dds');
    addUnique(defaultStageRelPath);
    addUnique('A000/stage/stage027901/CHU_UI_Stage_27901.dds');
    addUnique(defaultFieldWallRelPath);
    addUnique('A000/ddsFieldWall/ddsFieldWall0003/CHU_UI_Fieldwall_0003.dds');
    return out;
  }

  static List<String> characterPortraitCandidates({
    int characterId = 0,
    String? customPath,
  }) {
    final out = <String>[];
    if (customPath != null && customPath.trim().isNotEmpty) {
      out.add(customPath.trim());
    }
    final safeId = characterId < 0 ? 0 : characterId;
    final id6 = safeId.toString().padLeft(6, '0');
    final id4 = safeId.toString().padLeft(4, '0');
    final primary =
        'data/A000/ddsImage/ddsImage$id6/CHU_UI_Character_${id4}_00_00.dds';
    final altNoData =
        'A000/ddsImage/ddsImage$id6/CHU_UI_Character_${id4}_00_00.dds';
    if (!out.contains(primary)) out.add(primary);
    if (!out.contains(altNoData)) out.add(altNoData);
    if (!out.contains(defaultCharacterRelPath)) {
      out.add(defaultCharacterRelPath);
    }
    return out;
  }
}

/// Asynchronously attempts to load the first available `.dds`/`.png` artwork
/// from [candidatePaths] through [cache], seamlessly rendering [fallback] when
/// still loading or when no texture is available.
class ChuniAsyncDdsArtwork extends StatefulWidget {
  const ChuniAsyncDdsArtwork({
    super.key,
    required this.candidatePaths,
    required this.fallback,
    this.cache,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.opacity = 1.0,
    this.filterQuality = FilterQuality.medium,
  });

  final List<String> candidatePaths;
  final Widget fallback;
  final JacketTextureCache? cache;
  final BoxFit fit;
  final Alignment alignment;
  final double opacity;
  final FilterQuality filterQuality;

  @override
  State<ChuniAsyncDdsArtwork> createState() => _ChuniAsyncDdsArtworkState();
}

class _ChuniAsyncDdsArtworkState extends State<ChuniAsyncDdsArtwork> {
  ui.Image? _ownedHandle;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _startLoad();
  }

  @override
  void didUpdateWidget(covariant ChuniAsyncDdsArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cache != widget.cache ||
        !_samePathList(oldWidget.candidatePaths, widget.candidatePaths)) {
      _startLoad();
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    _releaseHandle();
    super.dispose();
  }

  bool _samePathList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _releaseHandle() {
    _ownedHandle?.dispose();
    _ownedHandle = null;
  }

  void _startLoad() {
    final gen = ++_loadGeneration;
    _releaseHandle();

    final cache = widget.cache;
    if (cache == null || widget.candidatePaths.isEmpty) {
      return;
    }

    // Fast synchronous hit check first.
    for (final path in widget.candidatePaths) {
      if (path.isEmpty) continue;
      final cached = cache.getCached(path);
      if (cached != null) {
        try {
          _ownedHandle = cached.clone();
          return;
        } catch (_) {
          // Continue probing if handle was disposed concurrently.
        }
      }
    }

    unawaited(_probeCandidates(cache, widget.candidatePaths, gen));
  }

  Future<void> _probeCandidates(
    JacketTextureCache cache,
    List<String> paths,
    int gen,
  ) async {
    for (final path in paths) {
      if (path.isEmpty || gen != _loadGeneration || !mounted) return;
      final decoded = await cache.request(path);
      if (gen != _loadGeneration || !mounted) return;
      if (decoded != null) {
        try {
          final cloned = decoded.clone();
          setState(() {
            _releaseHandle();
            _ownedHandle = cloned;
          });
          return;
        } catch (_) {
          // Try next candidate if disposed.
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final handle = _ownedHandle;
    if (handle == null) {
      return widget.fallback;
    }

    Widget imageWidget = RawImage(
      image: handle,
      fit: widget.fit,
      alignment: widget.alignment,
      filterQuality: widget.filterQuality,
    );
    if (widget.opacity < 0.999) {
      imageWidget = Opacity(opacity: widget.opacity, child: imageWidget);
    }
    return imageWidget;
  }
}

/// Optional `.dds` stage backdrop overlaid over the bright CHUNITHM X-VERSE
/// sunlit sky gradient (pure `widgets.dart`, zero Material).
class ChuniStageBackdropLayer extends StatelessWidget {
  const ChuniStageBackdropLayer({
    super.key,
    required this.child,
    this.cache,
    this.stageId = 27901,
    this.customStagePath,
  });

  final Widget child;
  final JacketTextureCache? cache;
  final int stageId;
  final String? customStagePath;

  @override
  Widget build(BuildContext context) {
    const skyFallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0xFFFFDE39),
            Color(0xFFFFF6C2),
            Color(0xFFEAF7FF),
          ],
        ),
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        skyFallback,
        if (cache != null)
          Positioned.fill(
            child: ChuniAsyncDdsArtwork(
              key: const Key('stage_backdrop_artwork'),
              cache: cache,
              candidatePaths: ChuniArtworkPaths.stageCandidates(
                stageId: stageId,
                customPath: customStagePath,
              ),
              fit: BoxFit.cover,
              opacity: 0.24,
              fallback: const SizedBox.shrink(),
            ),
          ),
        if (cache != null)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      const Color(0xFFFFF8D6).withValues(alpha: 0.36),
                      const Color(0xFFE0F4FF).withValues(alpha: 0.44),
                    ],
                  ),
                ),
              ),
            ),
          ),
        child,
      ],
    );
  }
}

/// Compact player character portrait avatar that prefers native `.dds` character
/// art via [JacketTextureCache] and falls back to a crisp geometric arcade emblem.
class ChuniCharacterBadgeAvatar extends StatelessWidget {
  const ChuniCharacterBadgeAvatar({
    super.key,
    required this.characterId,
    this.cache,
    this.customPortraitPath,
    this.size = 24,
  });

  final int characterId;
  final JacketTextureCache? cache;
  final String? customPortraitPath;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            ArcadeXversePalette.xverseYellow,
            ArcadeXversePalette.xverseCyan,
          ],
        ),
        border: Border.all(
          color: ArcadeXversePalette.xverseWhite,
          width: 1.2,
        ),
      ),
      child: CustomPaint(
        painter: _ArcadeAvatarGlyphPainter(
          inkColor: ArcadeXversePalette.xverseInk,
        ),
      ),
    );

    if (cache == null) return fallback;

    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: ChuniAsyncDdsArtwork(
          key: const Key('character_portrait_artwork'),
          cache: cache,
          candidatePaths: ChuniArtworkPaths.characterPortraitCandidates(
            characterId: characterId,
            customPath: customPortraitPath,
          ),
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          fallback: fallback,
        ),
      ),
    );
  }
}

class _ArcadeAvatarGlyphPainter extends CustomPainter {
  const _ArcadeAvatarGlyphPainter({required this.inkColor});

  final Color inkColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = inkColor
      ..style = PaintingStyle.fill;
    final cx = size.width * 0.5;
    final headR = math.max(2.0, size.width * 0.17);
    canvas.drawCircle(Offset(cx, size.height * 0.36), headR, paint);

    final bodyPath = Path()
      ..moveTo(cx - size.width * 0.28, size.height * 0.80)
      ..quadraticBezierTo(
        cx,
        size.height * 0.52,
        cx + size.width * 0.28,
        size.height * 0.80,
      )
      ..close();
    canvas.drawPath(bodyPath, paint);
  }

  @override
  bool shouldRepaint(covariant _ArcadeAvatarGlyphPainter oldDelegate) =>
      oldDelegate.inkColor != inkColor;
}
