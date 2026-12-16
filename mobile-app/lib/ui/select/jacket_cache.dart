import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../core_types/core_types.dart';

/// Function signature for decoding a VFS-relative image path into RGBA pixels.
typedef JacketRgbaDecoder = Future<DecodedRgbaImage?> Function(String relPath);

/// Function signature for converting RGBA bytes into a GPU-backed [ui.Image].
typedef RgbaImageFactory = Future<ui.Image> Function(DecodedRgbaImage rgba);

/// Asynchronous `.dds`/`.png` jacket texture cache with:
/// - Concurrency throttling (default max 4 concurrent decode tasks)
/// - LIFO pending queue prioritization for smooth 120fps fast scrolling
/// - Strict LRU eviction (default max 120 textures) with deterministic [ui.Image.dispose]
/// - Per-key listener registration to avoid rebuilding unrelated list tiles
class JacketTextureCache {
  JacketTextureCache({
    ChuniEngineBridge? bridge,
    JacketRgbaDecoder? decoder,
    RgbaImageFactory? imageFactory,
    this.maxEntries = 120,
    this.maxConcurrent = 4,
    this.maxNegativeCacheEntries = 512,
  })  : assert(maxEntries > 0),
        assert(maxConcurrent > 0),
        _decoder = decoder ?? bridge?.decodeImage,
        _imageFactory = imageFactory ?? _defaultDecodeRgbaToUiImage;

  final JacketRgbaDecoder? _decoder;
  final RgbaImageFactory _imageFactory;

  /// Maximum number of decoded [ui.Image] textures kept in memory.
  final int maxEntries;

  /// Maximum number of concurrent decode tasks running simultaneously.
  final int maxConcurrent;

  /// Maximum number of missing/failed paths remembered to avoid repeated I/O.
  final int maxNegativeCacheEntries;

  final LinkedHashMap<String, ui.Image> _lru = LinkedHashMap<String, ui.Image>();
  final LinkedHashSet<String> _failedPaths = LinkedHashSet<String>();
  final List<String> _pendingOrder = <String>[];
  final Map<String, Completer<ui.Image?>> _inFlight =
      <String, Completer<ui.Image?>>{};
  final Map<String, Set<VoidCallback>> _keyListeners =
      <String, Set<VoidCallback>>{};

  int _activeDecodes = 0;
  int _peakConcurrentDecodes = 0;
  int _evictionCount = 0;
  int _hitCount = 0;
  int _missCount = 0;
  bool _disposed = false;

  int get length => _lru.length;
  int get activeDecodes => _activeDecodes;
  int get pendingCount => _pendingOrder.length;
  int get peakConcurrentDecodes => _peakConcurrentDecodes;
  int get evictionCount => _evictionCount;
  int get hitCount => _hitCount;
  int get missCount => _missCount;
  bool get isDisposed => _disposed;

  /// Returns the cached texture for [relPath] without starting a decode,
  /// refreshing its LRU recency when present.
  ui.Image? getCached(String relPath) {
    if (_disposed || relPath.isEmpty) return null;
    final img = _lru.remove(relPath);
    if (img != null) {
      _lru[relPath] = img;
      _hitCount++;
      return img;
    }
    return null;
  }

  /// Checks whether [relPath] is currently cached without mutating LRU order.
  bool containsKey(String relPath) => _lru.containsKey(relPath);

  /// Checks whether [relPath] previously failed to decode.
  bool isKnownFailed(String relPath) => _failedPaths.contains(relPath);

  /// Subscribes a lightweight per-key listener notified when [relPath] loads or evicts.
  void addKeyListener(String relPath, VoidCallback listener) {
    if (_disposed || relPath.isEmpty) return;
    _keyListeners.putIfAbsent(relPath, () => <VoidCallback>{}).add(listener);
  }

  /// Removes a per-key listener, cleaning up the bucket when empty.
  void removeKeyListener(String relPath, VoidCallback listener) {
    final listeners = _keyListeners[relPath];
    if (listeners == null) return;
    listeners.remove(listener);
    if (listeners.isEmpty) {
      _keyListeners.remove(relPath);
    }
  }

  /// Requests asynchronous decoding of [relPath].
  /// Returns immediately on cache hit; coalesces duplicate in-flight requests;
  /// enforces [maxConcurrent] limit; prioritizes most recently requested paths.
  Future<ui.Image?> request(String relPath) {
    if (_disposed || relPath.isEmpty) {
      return Future<ui.Image?>.value(null);
    }

    final cached = getCached(relPath);
    if (cached != null) {
      return Future<ui.Image?>.value(cached);
    }

    if (_failedPaths.contains(relPath) || _decoder == null) {
      return Future<ui.Image?>.value(null);
    }

    final existing = _inFlight[relPath];
    if (existing != null) {
      // Bump priority in pending queue if still waiting to start.
      final pendingIdx = _pendingOrder.indexOf(relPath);
      if (pendingIdx >= 0 && pendingIdx != _pendingOrder.length - 1) {
        _pendingOrder.removeAt(pendingIdx);
        _pendingOrder.add(relPath);
      }
      return existing.future;
    }

    _missCount++;
    final completer = Completer<ui.Image?>();
    _inFlight[relPath] = completer;
    _pendingOrder.add(relPath);
    _pumpQueue();
    return completer.future;
  }

  /// Directly inserts an already-decoded [ui.Image] (useful for tests or preloads),
  /// enforcing the LRU capacity limit and disposing evicted images.
  void put(String relPath, ui.Image image) {
    if (_disposed) {
      image.dispose();
      return;
    }
    _insertLru(relPath, image);
    _notifyKey(relPath);
  }

  /// Clears cached failure markers (e.g., after VFS pack upgrade or hot-reload).
  void clearFailures() {
    _failedPaths.clear();
  }

  /// Disposes all cached GPU textures and clears state.
  void clear() {
    final keys = _lru.keys.toList(growable: false);
    final images = _lru.values.toList(growable: false);
    _lru.clear();
    _failedPaths.clear();
    for (final k in keys) {
      _notifyKey(k);
    }
    for (final img in images) {
      img.dispose();
    }
  }

  /// Permanently disposes this cache and all cached GPU textures.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pendingOrder.clear();
    for (final completer in _inFlight.values) {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    }
    _inFlight.clear();
    _keyListeners.clear();
    final images = _lru.values.toList(growable: false);
    _lru.clear();
    _failedPaths.clear();
    for (final img in images) {
      img.dispose();
    }
  }

  void _pumpQueue() {
    while (!_disposed &&
        _activeDecodes < maxConcurrent &&
        _pendingOrder.isNotEmpty) {
      // LIFO: most recently requested (currently visible) jackets decode first.
      final relPath = _pendingOrder.removeLast();
      final completer = _inFlight[relPath];
      if (completer == null || completer.isCompleted) {
        _inFlight.remove(relPath);
        continue;
      }
      _activeDecodes++;
      if (_activeDecodes > _peakConcurrentDecodes) {
        _peakConcurrentDecodes = _activeDecodes;
      }
      unawaited(_runDecode(relPath, completer));
    }
  }

  Future<void> _runDecode(
    String relPath,
    Completer<ui.Image?> completer,
  ) async {
    ui.Image? decodedUiImage;
    try {
      final rgba = await _decoder!(relPath);
      if (_disposed) {
        if (!completer.isCompleted) completer.complete(null);
        return;
      }
      if (rgba == null ||
          rgba.width <= 0 ||
          rgba.height <= 0 ||
          rgba.pixels.length < rgba.width * rgba.height * 4) {
        _recordFailure(relPath);
        if (!completer.isCompleted) completer.complete(null);
        return;
      }

      decodedUiImage = await _imageFactory(rgba);
      if (_disposed) {
        decodedUiImage.dispose();
        if (!completer.isCompleted) completer.complete(null);
        return;
      }

      _insertLru(relPath, decodedUiImage);
      if (!completer.isCompleted) {
        completer.complete(decodedUiImage);
      }
      _notifyKey(relPath);
    } catch (_) {
      decodedUiImage?.dispose();
      _recordFailure(relPath);
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    } finally {
      _inFlight.remove(relPath);
      _activeDecodes = math.max(0, _activeDecodes - 1);
      if (!_disposed) {
        _pumpQueue();
      }
    }
  }

  void _insertLru(String relPath, ui.Image image) {
    final existing = _lru.remove(relPath);
    if (existing != null && !identical(existing, image)) {
      existing.dispose();
    }
    _failedPaths.remove(relPath);
    _lru[relPath] = image;

    while (_lru.length > maxEntries) {
      final oldestKey = _lru.keys.first;
      final evicted = _lru.remove(oldestKey);
      _evictionCount++;
      _notifyKey(oldestKey);
      evicted?.dispose();
    }
  }

  void _recordFailure(String relPath) {
    _failedPaths.remove(relPath);
    _failedPaths.add(relPath);
    while (_failedPaths.length > maxNegativeCacheEntries) {
      _failedPaths.remove(_failedPaths.first);
    }
  }

  void _notifyKey(String relPath) {
    final listeners = _keyListeners[relPath];
    if (listeners == null || listeners.isEmpty) return;
    final snapshot = listeners.toList(growable: false);
    for (final cb in snapshot) {
      cb();
    }
  }

  static Future<ui.Image> _defaultDecodeRgbaToUiImage(DecodedRgbaImage rgba) {
    // Premultiply RGB by alpha so transparent DDS pixels (e.g. straight-alpha
    // RGBA 255,255,255,0) never bleed white boxes under Skia/Impeller.
    final src = rgba.pixels;
    final premul = Uint8List(src.length);
    for (int i = 0; i + 3 < src.length; i += 4) {
      final a = src[i + 3];
      if (a == 255) {
        premul[i] = src[i];
        premul[i + 1] = src[i + 1];
        premul[i + 2] = src[i + 2];
        premul[i + 3] = 255;
      } else if (a == 0) {
        premul[i] = 0;
        premul[i + 1] = 0;
        premul[i + 2] = 0;
        premul[i + 3] = 0;
      } else {
        premul[i] = (src[i] * a + 127) ~/ 255;
        premul[i + 1] = (src[i + 1] * a + 127) ~/ 255;
        premul[i + 2] = (src[i + 2] * a + 127) ~/ 255;
        premul[i + 3] = a;
      }
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      premul,
      rgba.width,
      rgba.height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }
}

/// Renders a song jacket asynchronously from [JacketTextureCache], falling back
/// to a stylized cyber-neon gradient cover with title initial and difficulty ribbon.
class SongJacketView extends StatefulWidget {
  const SongJacketView({
    super.key,
    required this.song,
    required this.diffIdx,
    this.cache,
    this.size = 64,
    this.borderRadius = 10,
    this.showDifficultyRibbon = true,
    this.isHighRes = false,
  });

  final SongEntry song;
  final int diffIdx;
  final JacketTextureCache? cache;
  final double size;
  final double borderRadius;
  final bool showDifficultyRibbon;
  final bool isHighRes;

  @override
  State<SongJacketView> createState() => _SongJacketViewState();
}

class _SongJacketViewState extends State<SongJacketView> {
  ui.Image? _ownedHandle;
  String _subscribedPath = '';

  @override
  void initState() {
    super.initState();
    _bindCache();
  }

  @override
  void didUpdateWidget(covariant SongJacketView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cache != widget.cache ||
        oldWidget.song.jacketRelPath != widget.song.jacketRelPath) {
      _unbindCache(oldWidget.cache);
      _bindCache();
    }
  }

  @override
  void dispose() {
    _unbindCache(widget.cache);
    _releaseOwnedHandle();
    super.dispose();
  }

  void _bindCache() {
    _releaseOwnedHandle();
    final cache = widget.cache;
    final path = widget.song.jacketRelPath;
    _subscribedPath = path;
    if (cache == null || path.isEmpty) return;

    cache.addKeyListener(path, _onCacheKeyChanged);
    final cached = cache.getCached(path);
    if (cached != null) {
      _acquireHandle(cached);
    } else {
      unawaited(cache.request(path));
    }
  }

  void _unbindCache(JacketTextureCache? cache) {
    if (cache != null && _subscribedPath.isNotEmpty) {
      cache.removeKeyListener(_subscribedPath, _onCacheKeyChanged);
    }
    _subscribedPath = '';
  }

  void _onCacheKeyChanged() {
    if (!mounted) return;
    final cache = widget.cache;
    final path = widget.song.jacketRelPath;
    if (cache == null || path.isEmpty) return;
    final img = cache.getCached(path);
    setState(() {
      _releaseOwnedHandle();
      if (img != null) {
        _acquireHandle(img);
      }
    });
  }

  void _acquireHandle(ui.Image source) {
    try {
      _ownedHandle = source.clone();
    } catch (_) {
      _ownedHandle = null;
    }
  }

  void _releaseOwnedHandle() {
    _ownedHandle?.dispose();
    _ownedHandle = null;
  }

  @override
  Widget build(BuildContext context) {
    final difficulty = Difficulty.fromIndex(widget.diffIdx);
    final diffColor = ChuniColors.forDifficulty(difficulty);
    final hasImage = _ownedHandle != null;

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasImage)
                RawImage(
                  image: _ownedHandle,
                  fit: BoxFit.cover,
                  filterQuality:
                      widget.isHighRes ? FilterQuality.medium : FilterQuality.low,
                )
              else
                SongJacketPlaceholder(
                  song: widget.song,
                  diffIdx: widget.diffIdx,
                  size: widget.size,
                ),
              if (widget.showDifficultyRibbon)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: math.max(3.5, widget.size * 0.08),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          diffColor.withValues(alpha: 0.95),
                          diffColor.withValues(alpha: 0.55),
                        ],
                      ),
                    ),
                  ),
                ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(widget.borderRadius),
                    border: Border.all(
                      color: diffColor.withValues(alpha: hasImage ? 0.55 : 0.45),
                      width: widget.isHighRes ? 1.5 : 1.0,
                    ),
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

/// High-aesthetic gradient album cover placeholder rendered while decoding or
/// when no jacket asset exists for a song.
class SongJacketPlaceholder extends StatelessWidget {
  const SongJacketPlaceholder({
    super.key,
    required this.song,
    required this.diffIdx,
    required this.size,
  });

  final SongEntry song;
  final int diffIdx;
  final double size;

  static const List<List<Color>> _palettes = [
    [Color(0xFF172A4E), Color(0xFF3E1E68), Color(0xFF0B132B)],
    [Color(0xFF0D3B66), Color(0xFF14746F), Color(0xFF09182C)],
    [Color(0xFF3C1642), Color(0xFF8A1C7C), Color(0xFF121024)],
    [Color(0xFF1B1F3B), Color(0xFF454ADE), Color(0xFF0D1126)],
    [Color(0xFF2B193D), Color(0xFFC83E74), Color(0xFF110D22)],
    [Color(0xFF0F2942), Color(0xFF007EA7), Color(0xFF081421)],
  ];

  String _initialGlyph() {
    final source = (song.translatedTitle?.trim().isNotEmpty == true)
        ? song.translatedTitle!.trim()
        : song.title.trim();
    if (source.isEmpty) return '♪';
    final runes = source.runes.iterator;
    if (runes.moveNext()) {
      return String.fromCharCode(runes.current).toUpperCase();
    }
    return '♪';
  }

  @override
  Widget build(BuildContext context) {
    final palette = _palettes[song.musicId.abs() % _palettes.length];
    final diff = Difficulty.fromIndex(diffIdx);
    final diffColor = ChuniColors.forDifficulty(diff);
    final glyph = _initialGlyph();

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            palette[0],
            Color.lerp(palette[1], diffColor, 0.28) ?? palette[1],
            palette[2],
          ],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: _CyberJacketPatternPainter(accentColor: diffColor),
          ),
          Center(
            child: Text(
              glyph,
              maxLines: 1,
              style: TextStyle(
                fontSize: (size * 0.44).clamp(16.0, 68.0),
                fontWeight: FontWeight.w900,
                color: const Color(0xEBFFFFFF),
                shadows: [
                  Shadow(
                    color: diffColor.withValues(alpha: 0.85),
                    blurRadius: size * 0.16,
                  ),
                  const Shadow(
                    color: Color(0x8A000000),
                    offset: Offset(0, 2),
                    blurRadius: 4,
                  ),
                ],
              ),
            ),
          ),
          if (size >= 96)
            Positioned(
              top: 8,
              left: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0x73000000),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: diffColor.withValues(alpha: 0.6),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  diff.shortLabel,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: diffColor == const Color(0xFF1A1A2E)
                        ? ChuniColors.magentaAccent
                        : diffColor,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CyberJacketPatternPainter extends CustomPainter {
  const _CyberJacketPatternPainter({required this.accentColor});

  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = const Color(0x14FFFFFF)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    final accentPaint = Paint()
      ..color = accentColor.withValues(alpha: 0.22)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    // Subtle diagonal cyber stripes
    final step = math.max(12.0, size.width * 0.22);
    for (double x = -size.height; x < size.width + size.height; x += step) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height * 0.7, 0),
        linePaint,
      );
    }

    // Concentric subtle disc ring
    final center = Offset(size.width * 0.5, size.height * 0.5);
    canvas.drawCircle(center, size.width * 0.36, accentPaint);
  }

  @override
  bool shouldRepaint(covariant _CyberJacketPatternPainter oldDelegate) =>
      oldDelegate.accentColor != accentColor;
}
