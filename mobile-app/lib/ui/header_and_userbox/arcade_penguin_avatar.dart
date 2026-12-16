import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import 'arcade_loadout_models.dart';

/// Texture source slot for each of the 16 Z-ordered layers in
/// `CHU_UI_Common_Avatar_Position_00.srd :: L_Common_Avatar_00`.
enum PenguinAvatarLayerSource {
  bodySheet,
  faceSheet,
  wearAccessory,
  headAccessory,
  faceAccessory,
  skinAccessory,
  itemAccessory,
  frontAccessory,
  backAccessory,
}

/// Pixel-exact Surfride layer specification for one piece of the 16-layer
/// CHUNITHM Penguin paper-doll rig.
class PenguinAvatarLayerSpec {
  const PenguinAvatarLayerSpec({
    required this.zIndex,
    required this.castName,
    required this.source,
    required this.offsetX,
    required this.offsetY,
    required this.pivotX,
    required this.pivotY,
    required this.width,
    required this.height,
    this.crop,
    this.mirrorX = false,
    this.bounceWeight = 1.0,
    this.swayRadians = 0.0,
  });

  final int zIndex;
  final String castName;
  final PenguinAvatarLayerSource source;
  final double offsetX;
  final double offsetY;
  final double pivotX;
  final double pivotY;
  final double width;
  final double height;
  final ArcadeSpriteRect? crop;
  final bool mirrorX;
  final double bounceWeight;
  final double swayRadians;
}

/// Authentic 16-layer Z-ordered CHUNITHM Penguin paper-doll renderer following
/// `CHU_UI_Common_Avatar_Position_00.srd` pivots and `specs/authentic_ui_blueprint.md`.
///
/// Composites live DDS textures from [ArcadeTextureAtlas] + [ArcadeA000Catalog]:
/// Back (`C=7`), Body (`CHU_UI_Common_Avatar_body_00.dds`), Skin (`C=4`),
/// Wear (`C=1`), Face base (`CHU_UI_Common_Avatar_face_00.dds` `224x140` cell),
/// Face accessory (`C=3`), Head (`C=2`), Item (`C=5`), and Front (`C=6`),
/// complete with a gentle idle bounce animation and crisp vector fallback.
class ArcadePenguinAvatar extends StatefulWidget {
  const ArcadePenguinAvatar({
    super.key,
    this.loadout = ArcadeAvatarLoadout.standard,
    this.atlas,
    this.catalog,
    this.width = 160.0,
    this.height = 180.0,
    this.animate = true,
    this.showPedestal = false,
    this.semanticLabel = 'CHUNITHM Penguin Avatar',
  });

  /// Canonical virtual rig canvas width (fits all 16 layers including Back & Items).
  static const double virtualRigWidth = 580.0;

  /// Canonical virtual rig canvas height.
  static const double virtualRigHeight = 630.0;

  /// Canonical rig origin `(0, 0)` inside the virtual rig canvas.
  static const Offset virtualRigOrigin = Offset(290.0, 330.0);

  /// Exact 16-layer Surfride Z-order from `CHU_UI_Common_Avatar_Position_00.srd`.
  static const List<PenguinAvatarLayerSpec> layerSpecs =
      <PenguinAvatarLayerSpec>[
    // 1. PAT_back (C=7, 544x588)
    PenguinAvatarLayerSpec(
      zIndex: 0,
      castName: 'PAT_back',
      source: PenguinAvatarLayerSource.backAccessory,
      offsetX: -3.0,
      offsetY: -29.0,
      pivotX: 272.0,
      pivotY: 294.0,
      width: 544.0,
      height: 588.0,
      bounceWeight: 0.35,
    ),
    // 2. PAT_Skin_Foot_00 (C=4 crop (0, 408, 84, 104))
    PenguinAvatarLayerSpec(
      zIndex: 1,
      castName: 'PAT_Skin_Foot_00',
      source: PenguinAvatarLayerSource.skinAccessory,
      offsetX: -48.0,
      offsetY: 205.0,
      pivotX: 56.0,
      pivotY: 20.0,
      width: 84.0,
      height: 104.0,
      crop: ArcadeSpriteRect(
        x: 0,
        y: 408,
        width: 84,
        height: 104,
        textureWidth: 256,
        textureHeight: 512,
        name: 'skin_foot_left',
      ),
      bounceWeight: 0.15,
    ),
    // 3. PAT_Skin_Foot_01 (C=4 crop (84, 408, 84, 104))
    PenguinAvatarLayerSpec(
      zIndex: 2,
      castName: 'PAT_Skin_Foot_01',
      source: PenguinAvatarLayerSource.skinAccessory,
      offsetX: 48.0,
      offsetY: 205.0,
      pivotX: 28.0,
      pivotY: 20.0,
      width: 84.0,
      height: 104.0,
      crop: ArcadeSpriteRect(
        x: 84,
        y: 408,
        width: 84,
        height: 104,
        textureWidth: 256,
        textureHeight: 512,
        name: 'skin_foot_right',
      ),
      bounceWeight: 0.15,
    ),
    // 4. DIS_Hair (CHU_UI_Common_Avatar_body_00 (2, 156, 96, 164))
    PenguinAvatarLayerSpec(
      zIndex: 3,
      castName: 'DIS_Hair',
      source: PenguinAvatarLayerSource.bodySheet,
      offsetX: 0.0,
      offsetY: -152.0,
      pivotX: 59.0,
      pivotY: 164.0,
      width: 96.0,
      height: 164.0,
      crop: ArcadeSpriteRect(
        x: 2,
        y: 156,
        width: 96,
        height: 164,
        textureWidth: 512,
        textureHeight: 512,
        name: 'body_hair',
      ),
      bounceWeight: 1.15,
      swayRadians: 0.04,
    ),
    // 5. PAT_Skin (C=4 crop (0, 0, 256, 408))
    PenguinAvatarLayerSpec(
      zIndex: 4,
      castName: 'PAT_Skin',
      source: PenguinAvatarLayerSource.skinAccessory,
      offsetX: -2.0,
      offsetY: 16.0,
      pivotX: 128.0,
      pivotY: 204.0,
      width: 256.0,
      height: 408.0,
      crop: ArcadeSpriteRect(
        x: 0,
        y: 0,
        width: 256,
        height: 408,
        textureWidth: 256,
        textureHeight: 512,
        name: 'skin_body',
      ),
      bounceWeight: 1.0,
    ),
    // 6. Mouth (CHU_UI_Common_Avatar_body_00 (84, 100, 100, 48))
    PenguinAvatarLayerSpec(
      zIndex: 5,
      castName: 'Mouth',
      source: PenguinAvatarLayerSource.bodySheet,
      offsetX: -2.0,
      offsetY: -70.0,
      pivotX: 50.0,
      pivotY: 24.0,
      width: 100.0,
      height: 48.0,
      crop: ArcadeSpriteRect(
        x: 84,
        y: 100,
        width: 100,
        height: 48,
        textureWidth: 512,
        textureHeight: 512,
        name: 'body_mouth',
      ),
      bounceWeight: 1.0,
    ),
    // 7. PAT_Face (CHU_UI_Common_Avatar_face_00 224x140 cell)
    PenguinAvatarLayerSpec(
      zIndex: 6,
      castName: 'PAT_Face',
      source: PenguinAvatarLayerSource.faceSheet,
      offsetX: -1.0,
      offsetY: -105.0,
      pivotX: 112.0,
      pivotY: 70.0,
      width: 224.0,
      height: 140.0,
      bounceWeight: 1.0,
    ),
    // 8. Forehead (CHU_UI_Common_Avatar_body_00 (101, 150, 64, 64))
    PenguinAvatarLayerSpec(
      zIndex: 7,
      castName: 'Forehead',
      source: PenguinAvatarLayerSource.bodySheet,
      offsetX: -1.0,
      offsetY: -142.0,
      pivotX: 32.0,
      pivotY: 32.0,
      width: 64.0,
      height: 64.0,
      crop: ArcadeSpriteRect(
        x: 101,
        y: 150,
        width: 64,
        height: 64,
        textureWidth: 512,
        textureHeight: 512,
        name: 'body_forehead',
      ),
      bounceWeight: 1.0,
    ),
    // 9. PAT_Wear (C=1, 516x436)
    PenguinAvatarLayerSpec(
      zIndex: 8,
      castName: 'PAT_Wear',
      source: PenguinAvatarLayerSource.wearAccessory,
      offsetX: -2.5,
      offsetY: 56.0,
      pivotX: 258.0,
      pivotY: 218.0,
      width: 516.0,
      height: 436.0,
      bounceWeight: 1.0,
    ),
    // 10. PAT_FaceCover (C=3, 232x208)
    PenguinAvatarLayerSpec(
      zIndex: 9,
      castName: 'PAT_FaceCover',
      source: PenguinAvatarLayerSource.faceAccessory,
      offsetX: -3.0,
      offsetY: -78.0,
      pivotX: 116.0,
      pivotY: 104.0,
      width: 232.0,
      height: 208.0,
      bounceWeight: 1.02,
    ),
    // 11. PAT_Head (C=2, 400x300)
    PenguinAvatarLayerSpec(
      zIndex: 10,
      castName: 'PAT_Head',
      source: PenguinAvatarLayerSource.headAccessory,
      offsetX: 0.5,
      offsetY: -167.0,
      pivotX: 200.0,
      pivotY: 150.0,
      width: 400.0,
      height: 300.0,
      bounceWeight: 1.08,
    ),
    // 12. Right_hand (CHU_UI_Common_Avatar_body_00 (2, 2, 80, 152))
    PenguinAvatarLayerSpec(
      zIndex: 11,
      castName: 'Right_hand',
      source: PenguinAvatarLayerSource.bodySheet,
      offsetX: -105.0,
      offsetY: -12.0,
      pivotX: 68.0,
      pivotY: 10.0,
      width: 80.0,
      height: 152.0,
      crop: ArcadeSpriteRect(
        x: 2,
        y: 2,
        width: 80,
        height: 152,
        textureWidth: 512,
        textureHeight: 512,
        name: 'body_right_hand',
      ),
      bounceWeight: 1.0,
      swayRadians: 0.065,
    ),
    // 13. PAT_item00 (C=5 left crop (0, 0, 200, 544))
    PenguinAvatarLayerSpec(
      zIndex: 12,
      castName: 'PAT_item00',
      source: PenguinAvatarLayerSource.itemAccessory,
      offsetX: -147.0,
      offsetY: -2.0,
      pivotX: 100.0,
      pivotY: 272.0,
      width: 200.0,
      height: 544.0,
      crop: ArcadeSpriteRect(
        x: 0,
        y: 0,
        width: 200,
        height: 544,
        textureWidth: 400,
        textureHeight: 544,
        name: 'item_left',
      ),
      bounceWeight: 1.05,
      swayRadians: 0.045,
    ),
    // 14. left_hand (CHU_UI_Common_Avatar_body_00 (2, 2, 80, 152) mirrored)
    PenguinAvatarLayerSpec(
      zIndex: 13,
      castName: 'left_hand',
      source: PenguinAvatarLayerSource.bodySheet,
      offsetX: 99.0,
      offsetY: -12.0,
      pivotX: 12.0,
      pivotY: 10.0,
      width: 80.0,
      height: 152.0,
      crop: ArcadeSpriteRect(
        x: 2,
        y: 2,
        width: 80,
        height: 152,
        textureWidth: 512,
        textureHeight: 512,
        name: 'body_left_hand',
      ),
      mirrorX: true,
      bounceWeight: 1.0,
      swayRadians: -0.065,
    ),
    // 15. PAT_item01 (C=5 right crop (200, 0, 200, 544))
    PenguinAvatarLayerSpec(
      zIndex: 14,
      castName: 'PAT_item01',
      source: PenguinAvatarLayerSource.itemAccessory,
      offsetX: 141.0,
      offsetY: -2.0,
      pivotX: 100.0,
      pivotY: 272.0,
      width: 200.0,
      height: 544.0,
      crop: ArcadeSpriteRect(
        x: 200,
        y: 0,
        width: 200,
        height: 544,
        textureWidth: 400,
        textureHeight: 544,
        name: 'item_right',
      ),
      bounceWeight: 1.05,
      swayRadians: -0.045,
    ),
    // 16. PAT_Front (C=6, 520x400)
    PenguinAvatarLayerSpec(
      zIndex: 15,
      castName: 'PAT_Front',
      source: PenguinAvatarLayerSource.frontAccessory,
      offsetX: -3.0,
      offsetY: -19.0,
      pivotX: 260.0,
      pivotY: 200.0,
      width: 520.0,
      height: 400.0,
      bounceWeight: 0.75,
    ),
  ];

  /// Computes the `224x140` expression cell crop inside
  /// `CHU_UI_Common_Avatar_face_00.dds` (`1024x1024`, 4 columns x 6 rows).
  static ArcadeSpriteRect faceExpressionCrop(int expressionIndex) {
    final idx = expressionIndex.clamp(0, 23);
    final col = idx % 4;
    final row = idx ~/ 4;
    return ArcadeSpriteRect(
      x: col * 224.0,
      y: row * 140.0,
      width: 224.0,
      height: 140.0,
      textureWidth: 1024,
      textureHeight: 1024,
      name: 'avatar_face_$idx',
    );
  }

  final ArcadeAvatarLoadout loadout;
  final ArcadeTextureAtlas? atlas;
  final ArcadeA000Catalog? catalog;
  final double width;
  final double height;
  final bool animate;
  final bool showPedestal;
  final String semanticLabel;

  @override
  State<ArcadePenguinAvatar> createState() => _ArcadePenguinAvatarState();
}

class _ArcadePenguinAvatarState extends State<ArcadePenguinAvatar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bounceController;
  final Map<PenguinAvatarLayerSource, ui.Image?> _images =
      <PenguinAvatarLayerSource, ui.Image?>{};
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _bounceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    if (widget.animate) {
      _bounceController.repeat();
    }
    _resolveTextures();
  }

  @override
  void didUpdateWidget(covariant ArcadePenguinAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      if (widget.animate) {
        _bounceController.repeat();
      } else {
        _bounceController.stop();
        _bounceController.value = 0.0;
      }
    }
    if (oldWidget.loadout != widget.loadout ||
        oldWidget.atlas != widget.atlas ||
        oldWidget.catalog != widget.catalog) {
      _resolveTextures();
    }
  }

  @override
  void dispose() {
    _bounceController.dispose();
    super.dispose();
  }

  String? _resolveAccessoryPath(int? accessoryId) {
    if (accessoryId == null || accessoryId <= 0) return null;
    final catalog = widget.catalog ?? ArcadeA000Catalog.instance;
    for (final entry in catalog.avatarAccessories) {
      if (entry.id == accessoryId) {
        return entry.textureDdsRelPath;
      }
    }
    return ArcadeHeaderPresets.avatarAccessoryTexRelPath(accessoryId);
  }

  void _resolveTextures() {
    final atlas = widget.atlas ?? ArcadeTextureAtlas.instance;
    final token = ++_loadToken;
    final l = widget.loadout;

    final wanted = <PenguinAvatarLayerSource, String?>{
      PenguinAvatarLayerSource.bodySheet: ArcadeAtlasPresets.avatarBody,
      PenguinAvatarLayerSource.faceSheet: ArcadeAtlasPresets.avatarFace,
      PenguinAvatarLayerSource.wearAccessory: _resolveAccessoryPath(l.wearId),
      PenguinAvatarLayerSource.headAccessory: _resolveAccessoryPath(l.headId),
      PenguinAvatarLayerSource.faceAccessory: _resolveAccessoryPath(l.faceId),
      PenguinAvatarLayerSource.skinAccessory:
          _resolveAccessoryPath(l.skinId ?? ArcadeAvatarLoadout.defaultSkinId),
      PenguinAvatarLayerSource.itemAccessory: _resolveAccessoryPath(l.itemId),
      PenguinAvatarLayerSource.frontAccessory: _resolveAccessoryPath(l.frontId),
      PenguinAvatarLayerSource.backAccessory: _resolveAccessoryPath(l.backId),
    };

    for (final entry in wanted.entries) {
      final src = entry.key;
      final path = entry.value;
      if (path == null || path.isEmpty) {
        _images[src] = null;
        continue;
      }
      final cached = atlas.getCached(path);
      if (cached != null) {
        _images[src] = cached;
        continue;
      }
      atlas.loadTexture(path).then((img) {
        if (!mounted || token != _loadToken) return;
        if (_images[src] != img) {
          setState(() => _images[src] = img);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: widget.semanticLabel,
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: AnimatedBuilder(
          animation: _bounceController,
          builder: (context, _) {
            return CustomPaint(
              painter: ArcadePenguinAvatarPainter(
                images: Map<PenguinAvatarLayerSource, ui.Image?>.of(_images),
                expressionIndex: widget.loadout.expressionIndex,
                loadout: widget.loadout,
                phase: widget.animate ? _bounceController.value : 0.0,
                showPedestal: widget.showPedestal,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 16-layer Z-ordered `CustomPainter` for [ArcadePenguinAvatar].
class ArcadePenguinAvatarPainter extends CustomPainter {
  const ArcadePenguinAvatarPainter({
    required this.images,
    required this.expressionIndex,
    required this.loadout,
    required this.phase,
    this.showPedestal = false,
  });

  final Map<PenguinAvatarLayerSource, ui.Image?> images;
  final int expressionIndex;
  final ArcadeAvatarLoadout loadout;
  final double phase;
  final bool showPedestal;

  bool get _hasBaseRigTextures =>
      images[PenguinAvatarLayerSource.bodySheet] != null ||
      images[PenguinAvatarLayerSource.skinAccessory] != null ||
      images[PenguinAvatarLayerSource.faceSheet] != null;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final scale = math.min(
      size.width / ArcadePenguinAvatar.virtualRigWidth,
      size.height / ArcadePenguinAvatar.virtualRigHeight,
    );
    final offsetX =
        (size.width - ArcadePenguinAvatar.virtualRigWidth * scale) * 0.5;
    final offsetY =
        (size.height - ArcadePenguinAvatar.virtualRigHeight * scale) * 0.5;

    final sinWave = math.sin(phase * math.pi * 2.0);
    final bounceDy = -sinWave.abs() * 10.0;
    final swaySin = math.sin(phase * math.pi * 2.0);

    canvas.save();
    canvas.translate(offsetX, offsetY);
    canvas.scale(scale, scale);

    if (showPedestal) {
      _paintPedestal(canvas, sinWave.abs());
    }

    canvas.translate(
      ArcadePenguinAvatar.virtualRigOrigin.dx,
      ArcadePenguinAvatar.virtualRigOrigin.dy,
    );

    if (!_hasBaseRigTextures) {
      _paintVectorFallbackPenguin(canvas, bounceDy, swaySin);
      canvas.restore();
      return;
    }

    final paint = Paint()..filterQuality = FilterQuality.medium;
    final faceCrop = ArcadePenguinAvatar.faceExpressionCrop(expressionIndex);

    for (final layer in ArcadePenguinAvatar.layerSpecs) {
      final img = images[layer.source];
      if (img == null) continue;

      final crop = layer.source == PenguinAvatarLayerSource.faceSheet
          ? faceCrop
          : layer.crop;
      final srcRect = crop != null
          ? crop.resolveForImage(img)
          : Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
      if (srcRect.isEmpty) continue;

      final dy = bounceDy * layer.bounceWeight;
      final rot = layer.swayRadians * swaySin;

      canvas.save();
      canvas.translate(layer.offsetX, layer.offsetY + dy);
      if (rot.abs() > 0.0001) {
        canvas.rotate(rot);
      }
      if (layer.mirrorX) {
        // Flip around the vertical axis passing through the shoulder pivot.
        canvas.scale(-1.0, 1.0);
        final unflippedPivotX = layer.width - layer.pivotX;
        final dst = Rect.fromLTWH(
          -unflippedPivotX,
          -layer.pivotY,
          layer.width,
          layer.height,
        );
        canvas.drawImageRect(img, srcRect, dst, paint);
      } else {
        final dst = Rect.fromLTWH(
          -layer.pivotX,
          -layer.pivotY,
          layer.width,
          layer.height,
        );
        canvas.drawImageRect(img, srcRect, dst, paint);
      }
      canvas.restore();
    }

    canvas.restore();
  }

  void _paintPedestal(Canvas canvas, double lift) {
    final center = Offset(
      ArcadePenguinAvatar.virtualRigOrigin.dx,
      ArcadePenguinAvatar.virtualRigOrigin.dy + 265.0,
    );
    final shadowScale = 1.0 - lift * 0.06;
    canvas.drawOval(
      Rect.fromCenter(
        center: center,
        width: 260.0 * shadowScale,
        height: 46.0 * shadowScale,
      ),
      Paint()..color = const Color(0x280F1B33),
    );
    canvas.drawOval(
      Rect.fromCenter(center: center, width: 310.0, height: 60.0),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..color = ArcadeXversePalette.xverseCyan.withValues(alpha: 0.7),
    );
  }

  /// Bright CHUNITHM Penguin vector fallback used only when no DDS textures
  /// are available (e.g. headless widget tests without `E:/Game/mate/`).
  void _paintVectorFallbackPenguin(
    Canvas canvas,
    double bounceDy,
    double swaySin,
  ) {
    final outlinePaint = Paint()
      ..color = ArcadeXversePalette.xverseNavyOutline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9.0
      ..strokeJoin = StrokeJoin.round;

    // Back aura badge (reflects backId customization)
    if (loadout.backId != null) {
      final backTint = _accentForId(loadout.backId!, const Color(0x4400C8FF));
      canvas.drawCircle(
        Offset(0, -10 + bounceDy * 0.35),
        195.0,
        Paint()..color = backTint,
      );
    }

    // Feet
    final footPaint = Paint()..color = const Color(0xFFFFB800);
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(-52, 224), width: 76, height: 42),
      footPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(52, 224), width: 76, height: 42),
      footPaint,
    );

    canvas.save();
    canvas.translate(0, bounceDy);

    // Body silhouette (bright iconic CHUNITHM golden-yellow penguin)
    final skinTint = loadout.skinId == ArcadeAvatarLoadout.defaultSkinId
        ? const Color(0xFFFFE135)
        : _accentForId(loadout.skinId ?? 1, const Color(0xFFFFE135))
            .withValues(alpha: 1.0);
    final bodyRect = Rect.fromCenter(
      center: const Offset(0, 12),
      width: 248,
      height: 356,
    );
    canvas.drawOval(bodyRect, Paint()..color = skinTint);
    canvas.drawOval(bodyRect, outlinePaint);

    // White belly patch
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(0, 56), width: 176, height: 220),
      Paint()..color = ArcadeXversePalette.xverseWhite,
    );

    // Wear scarf / sash if equipped
    if (loadout.wearId != null &&
        loadout.wearId != ArcadeAvatarLoadout.defaultWearId) {
      final wearColor = _accentForId(loadout.wearId!, ArcadeXversePalette.xverseCyan)
          .withValues(alpha: 0.92);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: const Offset(0, 68), width: 230, height: 96),
          const Radius.circular(36),
        ),
        Paint()..color = wearColor,
      );
    }

    // Wings / hands with gentle sway
    for (final isLeft in const <bool>[false, true]) {
      canvas.save();
      canvas.translate(isLeft ? 108.0 : -108.0, -4.0);
      canvas.rotate((isLeft ? -1.0 : 1.0) * (0.22 + swaySin * 0.08));
      final wingRect = Rect.fromLTWH(isLeft ? -12 : -52, 0, 64, 134);
      canvas.drawOval(wingRect, Paint()..color = skinTint);
      canvas.drawOval(wingRect, outlinePaint);
      canvas.restore();
    }

    // Forehead tuft
    final tuft = Path()
      ..moveTo(-18, -162)
      ..quadraticBezierTo(4, -225, 22, -166)
      ..quadraticBezierTo(40, -210, 38, -154)
      ..close();
    canvas.drawPath(tuft, Paint()..color = skinTint);
    canvas.drawPath(tuft, outlinePaint);

    // Head accessory crown/cap indicator if non-default
    if (loadout.headId != null &&
        loadout.headId != ArcadeAvatarLoadout.defaultHeadId) {
      final hatColor =
          _accentForId(loadout.headId!, ArcadeXversePalette.xverseMagenta)
              .withValues(alpha: 1.0);
      final crown = Path()
        ..moveTo(-78, -155)
        ..lineTo(-55, -218)
        ..lineTo(-15, -178)
        ..lineTo(0, -228)
        ..lineTo(15, -178)
        ..lineTo(55, -218)
        ..lineTo(78, -155)
        ..close();
      canvas.drawPath(crown, Paint()..color = hatColor);
      canvas.drawPath(crown, outlinePaint);
    }

    // Eyes (changes subtly with expressionIndex)
    final eyePaint = Paint()..color = ArcadeXversePalette.xverseInk;
    final happyEyes = expressionIndex % 3 == 1;
    if (happyEyes) {
      final arcPaint = Paint()
        ..color = ArcadeXversePalette.xverseInk
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9.0
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCenter(center: const Offset(-46, -98), width: 36, height: 28),
        math.pi,
        math.pi,
        false,
        arcPaint,
      );
      canvas.drawArc(
        Rect.fromCenter(center: const Offset(46, -98), width: 36, height: 28),
        math.pi,
        math.pi,
        false,
        arcPaint,
      );
    } else {
      canvas.drawCircle(const Offset(-46, -102), 16, eyePaint);
      canvas.drawCircle(const Offset(46, -102), 16, eyePaint);
      canvas.drawCircle(
        const Offset(-51, -108),
        5.5,
        Paint()..color = ArcadeXversePalette.xverseWhite,
      );
      canvas.drawCircle(
        const Offset(41, -108),
        5.5,
        Paint()..color = ArcadeXversePalette.xverseWhite,
      );
    }

    // Cheeks
    final cheekPaint = Paint()..color = const Color(0x66FF5CA8);
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(-72, -74), width: 34, height: 18),
      cheekPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(72, -74), width: 34, height: 18),
      cheekPaint,
    );

    // Beak
    final beak = Path()
      ..moveTo(-28, -72)
      ..quadraticBezierTo(0, -90, 28, -72)
      ..quadraticBezierTo(0, -34, -28, -72)
      ..close();
    canvas.drawPath(beak, Paint()..color = const Color(0xFFFF8C1A));
    canvas.drawPath(beak, outlinePaint);

    canvas.restore();
  }

  static Color _accentForId(int id, Color fallback) {
    const swatches = <Color>[
      Color(0xFF00C8FF),
      Color(0xFFFF2E88),
      Color(0xFF22E58B),
      Color(0xFFFFB800),
      Color(0xFFA855F7),
      Color(0xFF38BDF8),
    ];
    if (id <= 0) return fallback;
    return swatches[id.abs() % swatches.length].withValues(alpha: 0.32);
  }

  @override
  bool shouldRepaint(covariant ArcadePenguinAvatarPainter oldDelegate) {
    return oldDelegate.phase != phase ||
        oldDelegate.expressionIndex != expressionIndex ||
        oldDelegate.loadout != loadout ||
        oldDelegate.showPedestal != showPedestal ||
        !_mapEquals(oldDelegate.images, images);
  }

  static bool _mapEquals(
    Map<PenguinAvatarLayerSource, ui.Image?> a,
    Map<PenguinAvatarLayerSource, ui.Image?> b,
  ) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (a[k] != b[k]) return false;
    }
    return true;
  }
}
