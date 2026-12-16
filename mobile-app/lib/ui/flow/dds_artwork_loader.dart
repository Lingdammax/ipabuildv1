import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';

/// Standard VFS relative paths for optional original `.dds` artwork assets.
///
/// All paths are optional: when the underlying VFS layer does not contain the
/// asset or [ChuniEngineBridge.decodeImage] returns `null`, UI widgets fall back
/// seamlessly to their clean-room cyber shaders and vector gradients.
class ChuniFlowArtPaths {
  static const String defaultStageBackdrop =
      'data/A000/stage/stage027901/CHU_UI_Stage_27901.dds';

  static const String fallbackStageBackdrop =
      'data/A000/ddsFieldWall/ddsFieldWall0003/CHU_UI_Fieldwall_0003.dds';

  static const String defaultCharacterPortrait =
      'data/A000/ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds';

  static String stageBackdropPath(int stageId) {
    final safeId = stageId < 1 ? 1 : stageId;
    final dirId = safeId.toString().padLeft(6, '0');
    final fileId = safeId.toString().padLeft(5, '0');
    return 'data/A000/stage/stage$dirId/CHU_UI_Stage_$fileId.dds';
  }

  static String characterPortraitPath(int characterId) {
    final zeroBased = characterId <= 1 ? 0 : characterId - 1;
    final dirId = zeroBased.toString().padLeft(6, '0');
    final fileId = zeroBased.toString().padLeft(4, '0');
    return 'data/A000/ddsImage/ddsImage$dirId/CHU_UI_Character_${fileId}_00_00.dds';
  }
}

/// Asynchronous RGBA8888 -> [ui.Image] loader with in-memory caching for
/// optional `.dds` textures decoded through [ChuniEngineBridge.decodeImage].
class DdsArtworkCache {
  DdsArtworkCache._();

  static final DdsArtworkCache instance = DdsArtworkCache._();

  final Map<String, Future<ui.Image?>> _inFlight = {};
  final Map<String, ui.Image?> _resolved = {};
  static const int _maxEntries = 48;

  String _cacheKey(ChuniEngineBridge bridge, String vfsRelPath) {
    return '${identityHashCode(bridge)}::$vfsRelPath';
  }

  /// Synchronously returns an already-decoded [ui.Image] if cached.
  ui.Image? peek(ChuniEngineBridge bridge, String vfsRelPath) {
    return _resolved[_cacheKey(bridge, vfsRelPath)];
  }

  /// Asynchronously decodes [vfsRelPath] (and optional [fallbackPaths]) via
  /// [bridge.decodeImage]. Never throws; returns `null` when unavailable.
  Future<ui.Image?> load(
    ChuniEngineBridge bridge,
    String vfsRelPath, {
    List<String> fallbackPaths = const [],
  }) {
    final key = _cacheKey(bridge, vfsRelPath);
    if (_resolved.containsKey(key)) {
      return Future<ui.Image?>.value(_resolved[key]);
    }
    return _inFlight.putIfAbsent(key, () async {
      try {
        final candidates = <String>[
          vfsRelPath,
          ...fallbackPaths.where((p) => p.isNotEmpty && p != vfsRelPath),
        ];
        for (final path in candidates) {
          final decoded = await _tryDecodeOne(bridge, path);
          if (decoded != null) {
            _store(key, decoded);
            return decoded;
          }
        }
        _store(key, null);
        return null;
      } catch (_) {
        _store(key, null);
        return null;
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  Future<ui.Image?> _tryDecodeOne(
    ChuniEngineBridge bridge,
    String vfsRelPath,
  ) async {
    if (vfsRelPath.isEmpty) return null;
    DecodedRgbaImage? rgba;
    try {
      rgba = await bridge.decodeImage(vfsRelPath);
    } catch (_) {
      return null;
    }
    if (rgba == null || rgba.width <= 0 || rgba.height <= 0) {
      return null;
    }
    final expectedBytes = rgba.width * rgba.height * 4;
    if (rgba.pixels.length < expectedBytes) {
      return null;
    }

    final completer = Completer<ui.Image?>();
    try {
      ui.decodeImageFromPixels(
        rgba.pixels,
        rgba.width,
        rgba.height,
        ui.PixelFormat.rgba8888,
        (ui.Image img) {
          if (!completer.isCompleted) {
            completer.complete(img);
          }
        },
      );
    } catch (_) {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    }
    return completer.future;
  }

  void _store(String key, ui.Image? image) {
    if (_resolved.length >= _maxEntries && !_resolved.containsKey(key)) {
      final oldestKey = _resolved.keys.first;
      final evicted = _resolved.remove(oldestKey);
      evicted?.dispose();
    }
    _resolved[key] = image;
  }

  /// Clears all cached decoded images (useful in tests or VFS hot-reload).
  void clear() {
    for (final img in _resolved.values) {
      img?.dispose();
    }
    _resolved.clear();
    _inFlight.clear();
  }
}

/// Widget that asynchronously renders an optional `.dds` texture via
/// [ChuniEngineBridge.decodeImage], falling back cleanly to [fallbackBuilder]
/// whenever [bridge] is null or the asset is missing.
class DdsArtworkImage extends StatefulWidget {
  const DdsArtworkImage({
    super.key,
    required this.bridge,
    required this.vfsRelPath,
    required this.fallbackBuilder,
    this.fallbackPaths = const [],
    this.fit = BoxFit.cover,
    this.opacity = 1.0,
    this.filterQuality = FilterQuality.medium,
    this.imageKey,
  });

  final ChuniEngineBridge? bridge;
  final String vfsRelPath;
  final List<String> fallbackPaths;
  final BoxFit fit;
  final double opacity;
  final FilterQuality filterQuality;
  final Key? imageKey;
  final WidgetBuilder fallbackBuilder;

  @override
  State<DdsArtworkImage> createState() => _DdsArtworkImageState();
}

class _DdsArtworkImageState extends State<DdsArtworkImage> {
  ui.Image? _image;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _startLoad();
  }

  @override
  void didUpdateWidget(covariant DdsArtworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bridge != widget.bridge ||
        oldWidget.vfsRelPath != widget.vfsRelPath) {
      _startLoad();
    }
  }

  void _startLoad() {
    final bridge = widget.bridge;
    if (bridge == null || widget.vfsRelPath.isEmpty) {
      _image = null;
      return;
    }

    final cached = DdsArtworkCache.instance.peek(bridge, widget.vfsRelPath);
    if (cached != null) {
      _image = cached;
      return;
    }

    final token = ++_loadToken;
    DdsArtworkCache.instance
        .load(bridge, widget.vfsRelPath, fallbackPaths: widget.fallbackPaths)
        .then((img) {
      if (!mounted || token != _loadToken) return;
      if (_image != img) {
        setState(() => _image = img);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final img = _image;
    if (img == null) {
      return widget.fallbackBuilder(context);
    }
    final raw = RawImage(
      key: widget.imageKey,
      image: img,
      fit: widget.fit,
      filterQuality: widget.filterQuality,
      width: double.infinity,
      height: double.infinity,
    );
    if (widget.opacity >= 0.999) {
      return raw;
    }
    return Opacity(opacity: widget.opacity.clamp(0.0, 1.0), child: raw);
  }
}

/// Optional dimmed stage `.dds` backdrop overlay that softly blends over the
/// underlying cyber background when present, or stays completely transparent
/// when unavailable.
class DdsStageBackdropOverlay extends StatelessWidget {
  const DdsStageBackdropOverlay({
    super.key,
    required this.bridge,
    this.stageBackdropRelPath = ChuniFlowArtPaths.defaultStageBackdrop,
    this.opacity = 0.28,
    this.imageKey,
  });

  final ChuniEngineBridge? bridge;
  final String stageBackdropRelPath;
  final double opacity;
  final Key? imageKey;

  @override
  Widget build(BuildContext context) {
    if (bridge == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: DdsArtworkImage(
        bridge: bridge,
        vfsRelPath: stageBackdropRelPath,
        fallbackPaths: const [
          ChuniFlowArtPaths.defaultStageBackdrop,
          ChuniFlowArtPaths.fallbackStageBackdrop,
        ],
        fit: BoxFit.cover,
        opacity: opacity,
        imageKey: imageKey,
        fallbackBuilder: (_) => const SizedBox.shrink(),
      ),
    );
  }
}
