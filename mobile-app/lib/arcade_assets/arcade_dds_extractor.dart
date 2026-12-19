import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;

import '../core_types/interfaces.dart';
import '../engine_bridge/dds_decoder.dart';

/// Supported DDS pixel formats in [ArcadeDdsExtractor].
enum ArcadeDdsPixelFormat {
  dxt1,
  dxt3,
  dxt5,
  bc7,
  rgba8,
  bgra8,
  bgr8,
  rgb8,
  rgb565,
  uncompressedMask,
  unknown,
}

/// Parsed DirectDraw Surface (`.dds`) header metadata, including optional DX10
/// extended header (`DXGI_FORMAT`).
class ArcadeDdsHeaderInfo {
  const ArcadeDdsHeaderInfo({
    required this.width,
    required this.height,
    required this.mipMapCount,
    required this.format,
    required this.fourCc,
    required this.dataOffset,
    required this.mip0ByteSize,
    this.dxgiFormat,
    this.rgbBitCount = 0,
    this.rMask = 0,
    this.gMask = 0,
    this.bMask = 0,
    this.aMask = 0,
    this.hasAlpha = true,
  });

  final int width;
  final int height;
  final int mipMapCount;
  final ArcadeDdsPixelFormat format;
  final String fourCc;
  final int? dxgiFormat;
  final int dataOffset;
  final int mip0ByteSize;
  final int rgbBitCount;
  final int rMask;
  final int gMask;
  final int bMask;
  final int aMask;
  final bool hasAlpha;

  /// Minimum total byte length of the DDS payload including header and mip 0.
  int get minTotalBytes => dataOffset + mip0ByteSize;
}

/// Represents a sprite crop rectangle inside a texture atlas (either in pixel
/// coordinates or normalized `0.0..1.0` UV coordinates).
class ArcadeSpriteRect {
  const ArcadeSpriteRect({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.textureWidth,
    this.textureHeight,
    this.normalized = false,
    this.name,
  });

  /// Creates a pixel-space crop rectangle from left, top, right, bottom edges.
  factory ArcadeSpriteRect.fromLTRB(
    double left,
    double top,
    double right,
    double bottom, {
    int? textureWidth,
    int? textureHeight,
    String? name,
  }) {
    final l = math.min(left, right);
    final t = math.min(top, bottom);
    final r = math.max(left, right);
    final b = math.max(top, bottom);
    return ArcadeSpriteRect(
      x: l,
      y: t,
      width: r - l,
      height: b - t,
      textureWidth: textureWidth,
      textureHeight: textureHeight,
      normalized: false,
      name: name,
    );
  }

  /// Creates a normalized `0.0..1.0` UV crop rectangle.
  const ArcadeSpriteRect.uv({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.textureWidth,
    this.textureHeight,
    this.name,
  }) : normalized = true;

  /// Creates a crop rectangle from a grid cell (`col`, `row`) in a uniform
  /// (`columns` x `rows`) sprite sheet.
  factory ArcadeSpriteRect.gridCell({
    required int column,
    required int row,
    required int columns,
    required int rows,
    double insetX = 0.0,
    double insetY = 0.0,
    String? name,
  }) {
    final cellW = 1.0 / math.max(1, columns);
    final cellH = 1.0 / math.max(1, rows);
    return ArcadeSpriteRect.uv(
      x: (column * cellW + insetX).clamp(0.0, 1.0),
      y: (row * cellH + insetY).clamp(0.0, 1.0),
      width: (cellW - insetX * 2).clamp(0.0, 1.0),
      height: (cellH - insetY * 2).clamp(0.0, 1.0),
      name: name,
    );
  }

  factory ArcadeSpriteRect.fromJson(
    Map<String, dynamic> json, {
    int? textureWidth,
    int? textureHeight,
    String? name,
  }) {
    final x = ((json['x'] ?? json['u'] ?? json['left'] ?? 0) as num).toDouble();
    final y = ((json['y'] ?? json['v'] ?? json['top'] ?? 0) as num).toDouble();
    final w = json.containsKey('w') || json.containsKey('width')
        ? ((json['w'] ?? json['width'] ?? 0) as num).toDouble()
        : (((json['right'] ?? x) as num).toDouble() - x).abs();
    final h = json.containsKey('h') || json.containsKey('height')
        ? ((json['h'] ?? json['height'] ?? 0) as num).toDouble()
        : (((json['bottom'] ?? y) as num).toDouble() - y).abs();
    final isNorm = (json['normalized'] as bool?) ??
        (json.containsKey('u') && json.containsKey('v') && w <= 1.0 && h <= 1.0);
    return ArcadeSpriteRect(
      x: x,
      y: y,
      width: w,
      height: h,
      textureWidth: (json['textureWidth'] as num?)?.toInt() ?? textureWidth,
      textureHeight: (json['textureHeight'] as num?)?.toInt() ?? textureHeight,
      normalized: isNorm,
      name: (json['name'] as String?) ?? name,
    );
  }

  final double x;
  final double y;
  final double width;
  final double height;
  final int? textureWidth;
  final int? textureHeight;
  final bool normalized;
  final String? name;

  /// Resolves this crop rect into pixel coordinates on a concrete [image].
  ui.Rect resolveForImage(ui.Image image) {
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    if (normalized) {
      return ui.Rect.fromLTWH(
        (x * iw).clamp(0.0, iw),
        (y * ih).clamp(0.0, ih),
        (width * iw).clamp(0.0, iw),
        (height * ih).clamp(0.0, ih),
      );
    }
    if (textureWidth != null &&
        textureHeight != null &&
        textureWidth! > 0 &&
        textureHeight! > 0 &&
        (textureWidth != image.width || textureHeight != image.height)) {
      final sx = iw / textureWidth!;
      final sy = ih / textureHeight!;
      return ui.Rect.fromLTWH(
        (x * sx).clamp(0.0, iw),
        (y * sy).clamp(0.0, ih),
        (width * sx).clamp(0.0, iw),
        (height * sy).clamp(0.0, ih),
      );
    }
    return ui.Rect.fromLTWH(
      x.clamp(0.0, iw),
      y.clamp(0.0, ih),
      width.clamp(0.0, iw - x.clamp(0.0, iw)),
      height.clamp(0.0, ih - y.clamp(0.0, ih)),
    );
  }

  ui.Rect toPixelRect() => ui.Rect.fromLTWH(x, y, width, height);

  ui.Rect toNormalizedUv() {
    if (normalized) return ui.Rect.fromLTWH(x, y, width, height);
    final tw = (textureWidth ?? 0).toDouble();
    final th = (textureHeight ?? 0).toDouble();
    if (tw <= 0 || th <= 0) return ui.Rect.fromLTWH(x, y, width, height);
    return ui.Rect.fromLTWH(x / tw, y / th, width / tw, height / th);
  }
}

/// Raw embedded DDS slice located inside an `.svo` or `.afb` binary container.
class EmbeddedDdsChunk {
  const EmbeddedDdsChunk({
    required this.index,
    required this.offset,
    required this.length,
    required this.name,
    required this.header,
    required this.bytes,
  });

  final int index;
  final int offset;
  final int length;
  final String name;
  final ArcadeDdsHeaderInfo header;
  final Uint8List bytes;
}

/// Decoded GPU [ui.Image] extracted from an embedded `.svo` or `.afb` DDS block.
class EmbeddedDdsEntry {
  const EmbeddedDdsEntry({
    required this.index,
    required this.offset,
    required this.name,
    required this.width,
    required this.height,
    required this.format,
    required this.image,
  });

  final int index;
  final int offset;
  final String name;
  final int width;
  final int height;
  final ArcadeDdsPixelFormat format;
  final ui.Image image;

  void dispose() => image.dispose();
}

/// Result of decoding raw image bytes (or CPU RGBA pixels) into a GPU [ui.Image]
/// along with CPU-side metadata such as yellow DUMMY stage detection and
/// downscaling status — avoiding any GPU->CPU `image.toByteData()` stall.
class DecodedUiImageResult {
  const DecodedUiImageResult({
    this.image,
    this.isYellowDummyStage = false,
    this.wasDownscaled = false,
  });

  final ui.Image? image;
  final bool isYellowDummyStage;
  final bool wasDownscaled;
}

/// Result of extracting all embedded DDS textures from an `.svo` or `.afb`
/// container, including whether any chunk was downscaled to `maxDimension`.
class ExtractedEmbeddedDdsResult {
  const ExtractedEmbeddedDdsResult({
    required this.entries,
    this.anyDownscaled = false,
  });

  final List<EmbeddedDdsEntry> entries;
  final bool anyDownscaled;
}

/// Texture crop table parsed from a Sega Surfride `.srd` file (`TEX ` + `CROP`).
class SrdTextureCrops {
  const SrdTextureCrops({
    required this.textureName,
    required this.width,
    required this.height,
    required this.crops,
  });

  final String textureName;
  final int width;
  final int height;
  final List<ArcadeSpriteRect> crops;
}

/// Entry from `ui_atlas_manifest.json` describing a pre-extracted PNG and any
/// named sprite UV crop rectangles.
class UiAtlasManifestEntry {
  const UiAtlasManifestEntry({
    required this.key,
    required this.pngRelPath,
    this.sourceRelPath,
    this.width,
    this.height,
    this.crops = const <String, ArcadeSpriteRect>{},
  });

  final String key;
  final String pngRelPath;
  final String? sourceRelPath;
  final int? width;
  final int? height;
  final Map<String, ArcadeSpriteRect> crops;
}

/// Parsed `ui_atlas_manifest.json` from `E:/ChuniPort/dist/extracted_ui_kit/`.
class UiAtlasManifest {
  const UiAtlasManifest({
    required this.entriesByKey,
    required this.entriesBySource,
  });

  final Map<String, UiAtlasManifestEntry> entriesByKey;
  final Map<String, UiAtlasManifestEntry> entriesBySource;

  static const UiAtlasManifest empty = UiAtlasManifest(
    entriesByKey: <String, UiAtlasManifestEntry>{},
    entriesBySource: <String, UiAtlasManifestEntry>{},
  );

  UiAtlasManifestEntry? lookup(String keyOrRelPath) {
    final normalized = _normKey(keyOrRelPath);
    final direct = entriesByKey[normalized] ?? entriesBySource[normalized];
    if (direct != null) return direct;
    final base = normalized.split('/').last;
    final stem = base.contains('.')
        ? base.substring(0, base.lastIndexOf('.'))
        : base;
    return entriesByKey[base] ??
        entriesByKey[stem] ??
        entriesBySource[base] ??
        entriesBySource[stem];
  }

  static String _normKey(String s) =>
      s.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '').toLowerCase();

  /// Parses flexible JSON manifest formats (map or list under `entries`,
  /// `textures`, `assets`, `atlases`, or top-level object).
  static UiAtlasManifest parseJsonString(String rawJson) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return empty;
    }
    if (decoded is! Map<String, dynamic>) return empty;

    final byKey = <String, UiAtlasManifestEntry>{};
    final bySource = <String, UiAtlasManifestEntry>{};

    void registerEntry(String key, Map<String, dynamic> obj) {
      final pngPath = (obj['png'] ??
              obj['png_path'] ??
              obj['pngPath'] ??
              obj['path'] ??
              obj['file'] ??
              '')
          .toString()
          .replaceAll('\\', '/');
      if (pngPath.isEmpty) return;

      final source = (obj['source'] ??
              obj['source_path'] ??
              obj['sourcePath'] ??
              obj['dds'] ??
              obj['original'] ??
              '')
          .toString()
          .replaceAll('\\', '/');
      final width = (obj['width'] as num?)?.toInt();
      final height = (obj['height'] as num?)?.toInt();

      final crops = <String, ArcadeSpriteRect>{};
      final rawCrops = obj['crops'] ?? obj['sprites'] ?? obj['rects'];
      if (rawCrops is Map<String, dynamic>) {
        rawCrops.forEach((cropKey, cropVal) {
          if (cropVal is Map<String, dynamic>) {
            crops[cropKey] = ArcadeSpriteRect.fromJson(
              cropVal,
              textureWidth: width,
              textureHeight: height,
              name: cropKey,
            );
          }
        });
      } else if (rawCrops is List) {
        for (int i = 0; i < rawCrops.length; i++) {
          final item = rawCrops[i];
          if (item is Map<String, dynamic>) {
            final cropName = (item['name'] ?? item['id'] ?? '$i').toString();
            crops[cropName] = ArcadeSpriteRect.fromJson(
              item,
              textureWidth: width,
              textureHeight: height,
              name: cropName,
            );
          }
        }
      }

      final entry = UiAtlasManifestEntry(
        key: key,
        pngRelPath: pngPath,
        sourceRelPath: source.isEmpty ? null : source,
        width: width,
        height: height,
        crops: crops,
      );

      byKey[_normKey(key)] = entry;
      final pngBase = _normKey(pngPath).split('/').last;
      final pngStem = pngBase.contains('.')
          ? pngBase.substring(0, pngBase.lastIndexOf('.'))
          : pngBase;
      byKey.putIfAbsent(pngStem, () => entry);

      if (source.isNotEmpty) {
        final normSrc = _normKey(source);
        bySource[normSrc] = entry;
        final srcBase = normSrc.split('/').last;
        bySource.putIfAbsent(srcBase, () => entry);
        final srcStem = srcBase.contains('.')
            ? srcBase.substring(0, srcBase.lastIndexOf('.'))
            : srcBase;
        bySource.putIfAbsent(srcStem, () => entry);
      }
    }

    // Support Account 1's `sprites` list in `arcade_gfx_manifest.json` and
    // `surfride_ui_kit_manifest.json`, plus `textures` list in `ui_atlas_manifest.json`.
    final container = decoded['entries'] ??
        decoded['sprites'] ??
        decoded['textures'] ??
        decoded['assets'] ??
        decoded['atlases'];

    if (container is Map<String, dynamic>) {
      container.forEach((k, v) {
        if (v is Map<String, dynamic>) {
          registerEntry(k, v);
        } else if (v is String) {
          registerEntry(k, <String, dynamic>{'png': v});
        }
      });
    } else if (container is List) {
      for (int i = 0; i < container.length; i++) {
        final item = container[i];
        if (item is Map<String, dynamic>) {
          // Account 1 `arcade_gfx_manifest.json` / `surfride_ui_kit_manifest.json`
          final pngPath = (item['png_rel_path'] ??
                  item['rel_path'] ??
                  item['png'] ??
                  item['png_path'] ??
                  item['pngPath'] ??
                  item['path'] ??
                  item['file'] ??
                  '')
              .toString()
              .replaceAll('\\', '/');
          final key = (item['semantic_key'] ??
                  item['key'] ??
                  item['texture_stem'] ??
                  item['name'] ??
                  item['id'] ??
                  item['source'] ??
                  'entry_$i')
              .toString();

          if (pngPath.isNotEmpty) {
            final normalizedItem = Map<String, dynamic>.from(item);
            // surfride_ui_kit_manifest.json uses rel_path relative to `ui/`
            final isSurfrideSubManifest =
                item.containsKey('rel_path') && !item.containsKey('png_rel_path');
            normalizedItem['png'] = isSurfrideSubManifest &&
                    !pngPath.startsWith('ui/')
                ? 'ui/$pngPath'
                : pngPath;
            // Do NOT map a single sub-crop PNG onto the whole source DDS atlas
            // path (otherwise loading full `CHU_UI_Result_Rank_00.dds` would
            // return a cropped single letter!). Keep `source` only when the
            // sprite is a full-texture PNG (`!item.containsKey('crop_index')`).
            if (item.containsKey('crop_index')) {
              normalizedItem.remove('source');
              normalizedItem.remove('source_texture');
            }
            registerEntry(key, normalizedItem);

            final uri = (item['uri'] ?? item['sprite_uri'])?.toString();
            if (uri != null && uri.isNotEmpty) {
              final entry = byKey[_normKey(key)];
              if (entry != null) {
                byKey[_normKey(uri)] = entry;
              }
            }
            final aliases = item['aliases'];
            if (aliases is List) {
              final entry = byKey[_normKey(key)];
              if (entry != null) {
                for (final a in aliases) {
                  if (a is String && a.isNotEmpty) {
                    byKey.putIfAbsent(_normKey(a), () => entry);
                  }
                }
              }
            }
          } else if (item.containsKey('texture_stem') &&
              item.containsKey('crops')) {
            // Account 1 `ui_atlas_manifest.json` full texture + crop metadata
            final stem = item['texture_stem'].toString();
            final ddsRel = (item['dds_rel_path'] ?? '').toString();
            final w = (item['width'] as num?)?.toInt();
            final h = (item['height'] as num?)?.toInt();
            final crops = <String, ArcadeSpriteRect>{};
            final rawCrops = item['crops'];
            if (rawCrops is List) {
              for (int ci = 0; ci < rawCrops.length; ci++) {
                final c = rawCrops[ci];
                if (c is Map<String, dynamic>) {
                  final rp = c['rect_px'];
                  if (rp is List && rp.length >= 4) {
                    final rect = ArcadeSpriteRect.fromLTRB(
                      (rp[0] as num).toDouble(),
                      (rp[1] as num).toDouble(),
                      (rp[2] as num).toDouble(),
                      (rp[3] as num).toDouble(),
                      textureWidth: w,
                      textureHeight: h,
                      name: (c['name'] ?? c['cast_name'] ?? 'crop_$ci').toString(),
                    );
                    crops['crop_${c['index'] ?? ci}'] = rect;
                    if (c['name'] is String && (c['name'] as String).isNotEmpty) {
                      crops[c['name'] as String] = rect;
                    }
                  }
                }
              }
            }
            final entry = UiAtlasManifestEntry(
              key: stem,
              pngRelPath: '',
              sourceRelPath: ddsRel.isEmpty ? null : ddsRel,
              width: w,
              height: h,
              crops: crops,
            );
            byKey.putIfAbsent(_normKey(stem), () => entry);
            if (ddsRel.isNotEmpty) {
              bySource.putIfAbsent(_normKey(ddsRel), () => entry);
              bySource.putIfAbsent(_normKey('data/$ddsRel'), () => entry);
            }
          }
        }
      }
    } else {
      decoded.forEach((k, v) {
        if (v is Map<String, dynamic> &&
            (v.containsKey('png') ||
                v.containsKey('png_path') ||
                v.containsKey('path') ||
                v.containsKey('file'))) {
          registerEntry(k, v);
        }
      });
    }

    return UiAtlasManifest(
      entriesByKey: byKey,
      entriesBySource: bySource,
    );
  }
}

/// High-performance pure-Dart binary DDS (BC1/BC2/BC3/BC7/DX10/BGRA8/RGBA8/BGR8),
/// `.svo`/`.afb` embedded DDS scanner, and Surfride `.srd` crop-rect parser.
class ArcadeDdsExtractor {
  ArcadeDdsExtractor._();

  static const int _ddsMagic = 0x20534444; // 'DDS '
  static const int _ddpfAlphaPixels = 0x00000001;
  static const int _ddpfFourCC = 0x00000004;
  static const int _ddpfRgb = 0x00000040;

  static const int _fourCcDxt1 = 0x31545844; // 'DXT1'
  static const int _fourCcDxt3 = 0x33545844; // 'DXT3'
  static const int _fourCcDxt5 = 0x35545844; // 'DXT5'
  static const int _fourCcDx10 = 0x30315844; // 'DX10'

  // Standard DXGI_FORMAT values used in DX10 DDS headers.
  static const int dxgiFormatR8G8B8A8Unorm = 28;
  static const int dxgiFormatR8G8B8A8UnormSrgb = 29;
  static const int dxgiFormatBc1Unorm = 71;
  static const int dxgiFormatBc1UnormSrgb = 72;
  static const int dxgiFormatBc2Unorm = 74;
  static const int dxgiFormatBc2UnormSrgb = 75;
  static const int dxgiFormatBc3Unorm = 77;
  static const int dxgiFormatBc3UnormSrgb = 78;
  static const int dxgiFormatB8G8R8A8Unorm = 87;
  static const int dxgiFormatB8G8R8X8Unorm = 88;
  static const int dxgiFormatB8G8R8A8UnormSrgb = 91;
  static const int dxgiFormatBc7Unorm = 98;
  static const int dxgiFormatBc7UnormSrgb = 99;

  static bool isDds(Uint8List bytes, [int offset = 0]) {
    return bytes.length >= offset + 128 &&
        bytes[offset] == 0x44 &&
        bytes[offset + 1] == 0x44 &&
        bytes[offset + 2] == 0x53 &&
        bytes[offset + 3] == 0x20;
  }

  static bool isPng(Uint8List bytes) => DdsDecoder.isPng(bytes);

  /// Parses the DDS header (and optional 20-byte DX10 extension header) at
  /// [offset]. Returns `null` if invalid.
  static ArcadeDdsHeaderInfo? parseDdsHeader(Uint8List bytes, [int offset = 0]) {
    if (!isDds(bytes, offset)) return null;
    final bd = ByteData.sublistView(bytes);
    if (bd.getUint32(offset, Endian.little) != _ddsMagic) return null;

    final dwSize = bd.getUint32(offset + 4, Endian.little);
    if (dwSize != 124) return null;

    final height = bd.getUint32(offset + 12, Endian.little);
    final width = bd.getUint32(offset + 16, Endian.little);
    if (width == 0 || height == 0 || width > 16384 || height > 16384) {
      return null;
    }

    final mipMapCount = math.max(1, bd.getUint32(offset + 28, Endian.little));
    final pfSize = bd.getUint32(offset + 76, Endian.little);
    if (pfSize != 32 && pfSize != 0) {
      // Tolerate 0 in some older tools, reject garbage header hits in binary scans.
      return null;
    }

    final pfFlags = bd.getUint32(offset + 80, Endian.little);
    final fourCcInt = bd.getUint32(offset + 84, Endian.little);
    final rgbBitCount = bd.getUint32(offset + 88, Endian.little);
    final rMask = bd.getUint32(offset + 92, Endian.little);
    final gMask = bd.getUint32(offset + 96, Endian.little);
    final bMask = bd.getUint32(offset + 100, Endian.little);
    final aMask = bd.getUint32(offset + 104, Endian.little);

    int dataOffset = 128;
    int? dxgiFormat;
    ArcadeDdsPixelFormat format = ArcadeDdsPixelFormat.unknown;
    String fourCc = '';
    bool hasAlpha = (pfFlags & _ddpfAlphaPixels) != 0 && aMask != 0;

    if ((pfFlags & _ddpfFourCC) != 0) {
      fourCc = String.fromCharCodes(<int>[
        fourCcInt & 0xFF,
        (fourCcInt >> 8) & 0xFF,
        (fourCcInt >> 16) & 0xFF,
        (fourCcInt >> 24) & 0xFF,
      ]);
      switch (fourCcInt) {
        case _fourCcDxt1:
          format = ArcadeDdsPixelFormat.dxt1;
          hasAlpha = true;
          break;
        case _fourCcDxt3:
          format = ArcadeDdsPixelFormat.dxt3;
          hasAlpha = true;
          break;
        case _fourCcDxt5:
          format = ArcadeDdsPixelFormat.dxt5;
          hasAlpha = true;
          break;
        case _fourCcDx10:
          if (bytes.length < offset + 148) return null;
          dataOffset = 148;
          dxgiFormat = bd.getUint32(offset + 128, Endian.little);
          switch (dxgiFormat) {
            case dxgiFormatBc1Unorm:
            case dxgiFormatBc1UnormSrgb:
              format = ArcadeDdsPixelFormat.dxt1;
              hasAlpha = true;
              break;
            case dxgiFormatBc2Unorm:
            case dxgiFormatBc2UnormSrgb:
              format = ArcadeDdsPixelFormat.dxt3;
              hasAlpha = true;
              break;
            case dxgiFormatBc3Unorm:
            case dxgiFormatBc3UnormSrgb:
              format = ArcadeDdsPixelFormat.dxt5;
              hasAlpha = true;
              break;
            case dxgiFormatBc7Unorm:
            case dxgiFormatBc7UnormSrgb:
              format = ArcadeDdsPixelFormat.bc7;
              hasAlpha = true;
              break;
            case dxgiFormatR8G8B8A8Unorm:
            case dxgiFormatR8G8B8A8UnormSrgb:
              format = ArcadeDdsPixelFormat.rgba8;
              hasAlpha = true;
              break;
            case dxgiFormatB8G8R8A8Unorm:
            case dxgiFormatB8G8R8A8UnormSrgb:
              format = ArcadeDdsPixelFormat.bgra8;
              hasAlpha = true;
              break;
            case dxgiFormatB8G8R8X8Unorm:
              format = ArcadeDdsPixelFormat.bgra8;
              hasAlpha = false;
              break;
            default:
              format = ArcadeDdsPixelFormat.unknown;
              break;
          }
          break;
        default:
          format = ArcadeDdsPixelFormat.unknown;
          break;
      }
    } else if ((pfFlags & _ddpfRgb) != 0) {
      fourCc = 'RGB$rgbBitCount';
      if (rgbBitCount == 32) {
        if (rMask == 0x000000FF &&
            gMask == 0x0000FF00 &&
            bMask == 0x00FF0000) {
          format = ArcadeDdsPixelFormat.rgba8;
        } else if (bMask == 0x000000FF &&
            gMask == 0x0000FF00 &&
            rMask == 0x00FF0000) {
          format = ArcadeDdsPixelFormat.bgra8;
        } else {
          format = ArcadeDdsPixelFormat.uncompressedMask;
        }
      } else if (rgbBitCount == 24) {
        if (bMask == 0x000000FF &&
            gMask == 0x0000FF00 &&
            rMask == 0x00FF0000) {
          format = ArcadeDdsPixelFormat.bgr8;
        } else if (rMask == 0x000000FF &&
            gMask == 0x0000FF00 &&
            bMask == 0x00FF0000) {
          format = ArcadeDdsPixelFormat.rgb8;
        } else {
          format = ArcadeDdsPixelFormat.uncompressedMask;
        }
      } else if (rgbBitCount == 16 &&
          rMask == 0xF800 &&
          gMask == 0x07E0 &&
          bMask == 0x001F &&
          aMask == 0) {
        format = ArcadeDdsPixelFormat.rgb565;
      } else if (rgbBitCount == 16 || rgbBitCount == 24 || rgbBitCount == 32) {
        format = ArcadeDdsPixelFormat.uncompressedMask;
      }
    }

    if (format == ArcadeDdsPixelFormat.unknown) return null;

    final mip0ByteSize = _calcMip0Size(width, height, format, rgbBitCount);
    if (mip0ByteSize <= 0) return null;

    return ArcadeDdsHeaderInfo(
      width: width,
      height: height,
      mipMapCount: mipMapCount,
      format: format,
      fourCc: fourCc,
      dxgiFormat: dxgiFormat,
      dataOffset: dataOffset,
      mip0ByteSize: mip0ByteSize,
      rgbBitCount: rgbBitCount,
      rMask: rMask,
      gMask: gMask,
      bMask: bMask,
      aMask: aMask,
      hasAlpha: hasAlpha,
    );
  }

  static int _calcMip0Size(
    int width,
    int height,
    ArcadeDdsPixelFormat format,
    int rgbBitCount,
  ) {
    final blocksX = (width + 3) >> 2;
    final blocksY = (height + 3) >> 2;
    return switch (format) {
      ArcadeDdsPixelFormat.dxt1 => blocksX * blocksY * 8,
      ArcadeDdsPixelFormat.dxt3 ||
      ArcadeDdsPixelFormat.dxt5 ||
      ArcadeDdsPixelFormat.bc7 =>
        blocksX * blocksY * 16,
      ArcadeDdsPixelFormat.rgba8 || ArcadeDdsPixelFormat.bgra8 => width * height * 4,
      ArcadeDdsPixelFormat.bgr8 || ArcadeDdsPixelFormat.rgb8 => width * height * 3,
      ArcadeDdsPixelFormat.rgb565 => width * height * 2,
      ArcadeDdsPixelFormat.uncompressedMask => width * height * (rgbBitCount ~/ 8),
      ArcadeDdsPixelFormat.unknown => 0,
    };
  }

  /// Decodes any supported `.dds` or `.png` buffer into RGBA8888 pixels.
  static DecodedRgbaImage? decodeImageBytes(Uint8List bytes) {
    if (bytes.length < 8) return null;
    if (isDds(bytes)) return decodeDds(bytes);
    if (isPng(bytes)) return DdsDecoder.decodePng(bytes);
    return null;
  }

  /// Decodes a `.dds` buffer starting at [offset] (supports DXT1/BC1, DXT3/BC2,
  /// DXT5/BC3, DX10 BC1/BC2/BC3/BC7/RGBA8/BGRA8, and uncompressed BGRA8/RGBA8/BGR8/RGB8/RGB565).
  static DecodedRgbaImage? decodeDds(Uint8List bytes, [int offset = 0]) {
    final hdr = parseDdsHeader(bytes, offset);
    if (hdr == null) return null;
    final dataStart = offset + hdr.dataOffset;
    if (bytes.length < dataStart + hdr.mip0ByteSize) return null;

    // For non-DX10 standard formats already supported by DdsDecoder, reuse its
    // battle-tested fast path when offset == 0 and format is DXT1/3/5/RGBA8/BGRA8.
    if (hdr.dxgiFormat == null &&
        hdr.format != ArcadeDdsPixelFormat.bc7 &&
        hdr.format != ArcadeDdsPixelFormat.bgr8 &&
        hdr.format != ArcadeDdsPixelFormat.rgb8) {
      final view = offset == 0
          ? bytes
          : Uint8List.sublistView(bytes, offset, dataStart + hdr.mip0ByteSize);
      final fast = DdsDecoder.decodeDds(view);
      if (fast != null) return fast;
    }

    switch (hdr.format) {
      case ArcadeDdsPixelFormat.dxt1:
        return _decodeViaSynthesizedHeader(
          bytes,
          dataStart,
          hdr.width,
          hdr.height,
          _fourCcDxt1,
          hdr.mip0ByteSize,
        );
      case ArcadeDdsPixelFormat.dxt3:
        return _decodeViaSynthesizedHeader(
          bytes,
          dataStart,
          hdr.width,
          hdr.height,
          _fourCcDxt3,
          hdr.mip0ByteSize,
        );
      case ArcadeDdsPixelFormat.dxt5:
        return _decodeViaSynthesizedHeader(
          bytes,
          dataStart,
          hdr.width,
          hdr.height,
          _fourCcDxt5,
          hdr.mip0ByteSize,
        );
      case ArcadeDdsPixelFormat.bc7:
        return _decodeBc7(bytes, dataStart, hdr.width, hdr.height);
      case ArcadeDdsPixelFormat.rgba8:
        final out = Uint8List(hdr.width * hdr.height * 4);
        out.setRange(0, out.length, bytes, dataStart);
        if (!hdr.hasAlpha) {
          for (int i = 3; i < out.length; i += 4) {
            out[i] = 255;
          }
        }
        return DecodedRgbaImage(
          pixels: out,
          width: hdr.width,
          height: hdr.height,
        );
      case ArcadeDdsPixelFormat.bgra8:
        final out = Uint8List(hdr.width * hdr.height * 4);
        int src = dataStart;
        for (int dst = 0; dst < out.length; dst += 4) {
          out[dst] = bytes[src + 2];
          out[dst + 1] = bytes[src + 1];
          out[dst + 2] = bytes[src];
          out[dst + 3] = hdr.hasAlpha ? bytes[src + 3] : 255;
          src += 4;
        }
        return DecodedRgbaImage(
          pixels: out,
          width: hdr.width,
          height: hdr.height,
        );
      case ArcadeDdsPixelFormat.bgr8:
        final out = Uint8List(hdr.width * hdr.height * 4);
        int src = dataStart;
        for (int dst = 0; dst < out.length; dst += 4) {
          out[dst] = bytes[src + 2];
          out[dst + 1] = bytes[src + 1];
          out[dst + 2] = bytes[src];
          out[dst + 3] = 255;
          src += 3;
        }
        return DecodedRgbaImage(
          pixels: out,
          width: hdr.width,
          height: hdr.height,
        );
      case ArcadeDdsPixelFormat.rgb8:
        final out = Uint8List(hdr.width * hdr.height * 4);
        int src = dataStart;
        for (int dst = 0; dst < out.length; dst += 4) {
          out[dst] = bytes[src];
          out[dst + 1] = bytes[src + 1];
          out[dst + 2] = bytes[src + 2];
          out[dst + 3] = 255;
          src += 3;
        }
        return DecodedRgbaImage(
          pixels: out,
          width: hdr.width,
          height: hdr.height,
        );
      case ArcadeDdsPixelFormat.rgb565:
        final out = Uint8List(hdr.width * hdr.height * 4);
        int src = dataStart;
        for (int dst = 0; dst < out.length; dst += 4) {
          final v = bytes[src] | (bytes[src + 1] << 8);
          src += 2;
          out[dst] = ((v >> 11) & 0x1F) * 255 ~/ 31;
          out[dst + 1] = ((v >> 5) & 0x3F) * 255 ~/ 63;
          out[dst + 2] = (v & 0x1F) * 255 ~/ 31;
          out[dst + 3] = 255;
        }
        return DecodedRgbaImage(
          pixels: out,
          width: hdr.width,
          height: hdr.height,
        );
      case ArcadeDdsPixelFormat.uncompressedMask:
        final view = offset == 0
            ? bytes
            : Uint8List.sublistView(bytes, offset, dataStart + hdr.mip0ByteSize);
        return DdsDecoder.decodeDds(view);
      case ArcadeDdsPixelFormat.unknown:
        return null;
    }
  }

  static DecodedRgbaImage? _decodeViaSynthesizedHeader(
    Uint8List bytes,
    int dataStart,
    int width,
    int height,
    int fourCc,
    int payloadLength,
  ) {
    final buf = Uint8List(128 + payloadLength);
    final bd = ByteData.sublistView(buf);
    bd.setUint32(0, _ddsMagic, Endian.little);
    bd.setUint32(4, 124, Endian.little);
    bd.setUint32(8, 0x00001007, Endian.little);
    bd.setUint32(12, height, Endian.little);
    bd.setUint32(16, width, Endian.little);
    bd.setUint32(76, 32, Endian.little);
    bd.setUint32(80, _ddpfFourCC, Endian.little);
    bd.setUint32(84, fourCc, Endian.little);
    buf.setRange(128, 128 + payloadLength, bytes, dataStart);
    return DdsDecoder.decodeDds(buf);
  }

  /// Enables offloading DDS scanning, decompression, alpha premultiplication,
  /// and downscaling to a reusable persistent background decoding [Isolate].
  /// Automatically falls back inline on web or if Isolate spawning fails.
  static bool useBackgroundIsolate = !kIsWeb;

  /// Shuts down the persistent background DDS decoding worker [Isolate], if running.
  static Future<void> shutdownBackgroundWorker() =>
      _DdsDecodeWorker.instance.shutdown();

  /// Pure-CPU 4-corner check that detects Sega's bright-yellow symmetric
  /// `DUMMY / CHU_UI_Stage 960 x 450 px` placeholder DDS directly on RGBA8888
  /// pixels BEFORE GPU upload, eliminating Vulkan/Metal `image.toByteData()`
  /// readback stalls.
  static bool isYellowDummyStageRgba(
    Uint8List rgbaBytes,
    int width,
    int height,
  ) {
    if (width != 960 || height != 450) return false;
    if (rgbaBytes.length < 960 * 450 * 4) return false;

    bool isTopYellow(int x, int y) {
      final o = (y * 960 + x) * 4;
      final r = rgbaBytes[o];
      final g = rgbaBytes[o + 1];
      final b = rgbaBytes[o + 2];
      return r >= 242 && g >= 192 && g <= 225 && b <= 45;
    }

    bool isBotAmber(int x, int y) {
      final o = (y * 960 + x) * 4;
      final r = rgbaBytes[o];
      final g = rgbaBytes[o + 1];
      final b = rgbaBytes[o + 2];
      return r >= 242 && g >= 138 && g <= 175 && b <= 48;
    }

    return isTopYellow(10, 10) &&
        isTopYellow(949, 10) &&
        isBotAmber(10, 439) &&
        isBotAmber(949, 439);
  }

  /// Decodes raw image bytes (`.dds` or `.png` or `.webp`/`.jpg`) into a GPU
  /// [ui.Image] using the persistent background decoding Isolate for DDS
  /// decompression & alpha premultiplication (with graceful inline fallback).
  static Future<ui.Image?> decodeToUiImage(
    Uint8List bytes, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) async {
    final res = await decodeToUiImageDetailed(
      bytes,
      maxDimension: maxDimension,
      rejectYellowDummyStage: rejectYellowDummyStage,
    );
    return res.image;
  }

  /// Decodes raw image bytes into a GPU [ui.Image] together with CPU-side
  /// DUMMY stage detection and downscale metadata.
  static Future<DecodedUiImageResult> decodeToUiImageDetailed(
    Uint8List bytes, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) async {
    if (bytes.length < 8) return const DecodedUiImageResult();

    if (isDds(bytes)) {
      final cpu = await _decodeSingleInBackgroundOrInline(
        bytes,
        maxDimension: maxDimension,
        rejectYellowDummyStage: rejectYellowDummyStage,
      );
      if (cpu == null) {
        return const DecodedUiImageResult();
      }
      if (cpu.rejectedAsDummy) {
        return const DecodedUiImageResult(isYellowDummyStage: true);
      }
      final img = await rgbaToUiImage(
        DecodedRgbaImage(
          pixels: cpu.pixels!,
          width: cpu.width,
          height: cpu.height,
        ),
        isPremultiplied: true,
      );
      return DecodedUiImageResult(
        image: img,
        isYellowDummyStage: cpu.isYellowDummy,
        wasDownscaled: cpu.wasDownscaled,
      );
    }

    // For PNGs that could match the 960x450 yellow DUMMY stage dimensions,
    // perform the 4-corner check on CPU pixels before any GPU upload.
    int? pngWidth;
    int? pngHeight;
    if (isPng(bytes)) {
      pngWidth = (bytes[16] << 24) |
          (bytes[17] << 16) |
          (bytes[18] << 8) |
          bytes[19];
      pngHeight = (bytes[20] << 24) |
          (bytes[21] << 16) |
          (bytes[22] << 8) |
          bytes[23];
      if (pngWidth == 960 && pngHeight == 450) {
        final cpu = await _decodeSingleInBackgroundOrInline(
          bytes,
          maxDimension: maxDimension,
          rejectYellowDummyStage: rejectYellowDummyStage,
        );
        if (cpu != null) {
          if (cpu.rejectedAsDummy) {
            return const DecodedUiImageResult(isYellowDummyStage: true);
          }
          if (cpu.pixels != null) {
            final img = await rgbaToUiImage(
              DecodedRgbaImage(
                pixels: cpu.pixels!,
                width: cpu.width,
                height: cpu.height,
              ),
              isPremultiplied: true,
            );
            return DecodedUiImageResult(
              image: img,
              isYellowDummyStage: cpu.isYellowDummy,
              wasDownscaled: cpu.wasDownscaled,
            );
          }
        }
      }
    }

    // Prefer Skia/Impeller native codec for PNG/JPEG/WEBP, falling back to pure Dart PNG.
    try {
      int? targetWidth;
      int? targetHeight;
      bool downscaled = false;
      if (maxDimension != null &&
          maxDimension > 0 &&
          pngWidth != null &&
          pngHeight != null &&
          (pngWidth > maxDimension || pngHeight > maxDimension)) {
        final scale = maxDimension / math.max(pngWidth, pngHeight);
        targetWidth = math.max(1, (pngWidth * scale).round());
        targetHeight = math.max(1, (pngHeight * scale).round());
        downscaled = true;
      }
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      return DecodedUiImageResult(
        image: frame.image,
        wasDownscaled: downscaled,
      );
    } catch (_) {
      final cpu = await _decodeSingleInBackgroundOrInline(
        bytes,
        maxDimension: maxDimension,
        rejectYellowDummyStage: rejectYellowDummyStage,
      );
      if (cpu == null) return const DecodedUiImageResult();
      if (cpu.rejectedAsDummy) {
        return const DecodedUiImageResult(isYellowDummyStage: true);
      }
      final img = await rgbaToUiImage(
        DecodedRgbaImage(
          pixels: cpu.pixels!,
          width: cpu.width,
          height: cpu.height,
        ),
        isPremultiplied: true,
      );
      return DecodedUiImageResult(
        image: img,
        isYellowDummyStage: cpu.isYellowDummy,
        wasDownscaled: cpu.wasDownscaled,
      );
    }
  }

  /// Premultiplies a straight-alpha [DecodedRgbaImage] (offloading large images
  /// to the background worker Isolate), checks for the 960x450 yellow DUMMY
  /// stage on CPU pixels, optionally downscales to [maxDimension], and uploads
  /// into a GPU [ui.Image].
  static Future<DecodedUiImageResult> premultiplyRgbaToUiImageDetailed(
    DecodedRgbaImage rgba, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) async {
    final isDummy = isYellowDummyStageRgba(rgba.pixels, rgba.width, rgba.height);
    if (rejectYellowDummyStage && isDummy) {
      return const DecodedUiImageResult(isYellowDummyStage: true);
    }

    final pixelCount = rgba.width * rgba.height;
    final needsDownscale = maxDimension != null &&
        maxDimension > 0 &&
        (rgba.width > maxDimension || rgba.height > maxDimension);

    if (useBackgroundIsolate &&
        !kIsWeb &&
        (pixelCount >= 16384 || needsDownscale)) {
      final workerRes = await _DdsDecodeWorker.instance.premultiplyRgba(
        rgba.pixels,
        rgba.width,
        rgba.height,
        maxDimension: maxDimension,
      );
      if (workerRes != null && workerRes.pixels != null) {
        final img = await rgbaToUiImage(
          DecodedRgbaImage(
            pixels: workerRes.pixels!,
            width: workerRes.width,
            height: workerRes.height,
          ),
          isPremultiplied: true,
        );
        return DecodedUiImageResult(
          image: img,
          isYellowDummyStage: isDummy,
          wasDownscaled: workerRes.wasDownscaled,
        );
      }
    }

    final premul = premultiplyRgba(rgba.pixels);
    final scaled = downscalePremultipliedRgba(
      premul,
      rgba.width,
      rgba.height,
      maxDimension,
    );
    final img = await rgbaToUiImage(
      DecodedRgbaImage(
        pixels: scaled.pixels,
        width: scaled.width,
        height: scaled.height,
      ),
      isPremultiplied: true,
    );
    return DecodedUiImageResult(
      image: img,
      isYellowDummyStage: isDummy,
      wasDownscaled: scaled.wasDownscaled,
    );
  }

  /// Converts straight-alpha RGBA8888 pixels into premultiplied-alpha RGBA8888
  /// pixels required by Flutter's `ui.decodeImageFromPixels(..., ui.PixelFormat.rgba8888)`.
  ///
  /// CHUNITHM Surfride DXT5 DDS sheets store straight alpha with `(255,255,255,0)`
  /// in transparent regions; without premultiplication, Skia/Impeller renders
  /// those transparent areas as opaque white boxes (`255 + dst * (1 - 0)`).
  static Uint8List premultiplyRgba(Uint8List straightRgba) {
    final len = straightRgba.length;
    final out = Uint8List(len);
    for (int i = 0; i + 3 < len; i += 4) {
      final a = straightRgba[i + 3];
      if (a == 0) {
        // Explicit zero RGB so SrcOver adds zero light on transparent pixels.
        out[i] = 0;
        out[i + 1] = 0;
        out[i + 2] = 0;
        out[i + 3] = 0;
      } else if (a == 255) {
        out[i] = straightRgba[i];
        out[i + 1] = straightRgba[i + 1];
        out[i + 2] = straightRgba[i + 2];
        out[i + 3] = 255;
      } else {
        out[i] = (straightRgba[i] * a + 127) ~/ 255;
        out[i + 1] = (straightRgba[i + 1] * a + 127) ~/ 255;
        out[i + 2] = (straightRgba[i + 2] * a + 127) ~/ 255;
        out[i + 3] = a;
      }
    }
    return out;
  }

  /// In-place premultiplication for freshly decoded buffers owned exclusively
  /// by the decoder/worker (bit-identical to [premultiplyRgba], halving peak RAM).
  static void premultiplyRgbaInPlace(Uint8List rgba) {
    final len = rgba.length;
    for (int i = 0; i + 3 < len; i += 4) {
      final a = rgba[i + 3];
      if (a == 0) {
        rgba[i] = 0;
        rgba[i + 1] = 0;
        rgba[i + 2] = 0;
      } else if (a != 255) {
        rgba[i] = (rgba[i] * a + 127) ~/ 255;
        rgba[i + 1] = (rgba[i + 1] * a + 127) ~/ 255;
        rgba[i + 2] = (rgba[i + 2] * a + 127) ~/ 255;
      }
    }
  }

  /// Downscales premultiplied RGBA8888 pixels proportionally so that
  /// `max(width, height) <= maxDimension`. No-op when already within bounds.
  static ({Uint8List pixels, int width, int height, bool wasDownscaled})
      downscalePremultipliedRgba(
    Uint8List pixels,
    int width,
    int height,
    int? maxDimension,
  ) {
    if (maxDimension == null ||
        maxDimension <= 0 ||
        (width <= maxDimension && height <= maxDimension)) {
      return (
        pixels: pixels,
        width: width,
        height: height,
        wasDownscaled: false,
      );
    }

    final scale = maxDimension / math.max(width, height);
    final dstW = math.max(1, (width * scale).round());
    final dstH = math.max(1, (height * scale).round());
    final out = Uint8List(dstW * dstH * 4);

    // Fast 2x2 box filter for exact 2x power-of-two downscales (e.g. 4096 -> 2048).
    if (width == dstW * 2 && height == dstH * 2) {
      final rowStride = width * 4;
      int dst = 0;
      for (int y = 0; y < dstH; y++) {
        final srcRow0 = (y * 2) * rowStride;
        final srcRow1 = srcRow0 + rowStride;
        for (int x = 0; x < dstW; x++) {
          final xOff = x * 8;
          final i00 = srcRow0 + xOff;
          final i10 = i00 + 4;
          final i01 = srcRow1 + xOff;
          final i11 = i01 + 4;
          out[dst] =
              (pixels[i00] + pixels[i10] + pixels[i01] + pixels[i11] + 2) >> 2;
          out[dst + 1] = (pixels[i00 + 1] +
                  pixels[i10 + 1] +
                  pixels[i01 + 1] +
                  pixels[i11 + 1] +
                  2) >>
              2;
          out[dst + 2] = (pixels[i00 + 2] +
                  pixels[i10 + 2] +
                  pixels[i01 + 2] +
                  pixels[i11 + 2] +
                  2) >>
              2;
          out[dst + 3] = (pixels[i00 + 3] +
                  pixels[i10 + 3] +
                  pixels[i01 + 3] +
                  pixels[i11 + 3] +
                  2) >>
              2;
          dst += 4;
        }
      }
      return (pixels: out, width: dstW, height: dstH, wasDownscaled: true);
    }

    // General area-average / bilinear downsample on premultiplied RGBA8888.
    final xRatio = width / dstW;
    final yRatio = height / dstH;
    int dst = 0;
    for (int y = 0; y < dstH; y++) {
      final sy0 = (y * yRatio).floor().clamp(0, height - 1);
      final sy1 = math.max(sy0 + 1, ((y + 1) * yRatio).ceil()).clamp(1, height);
      for (int x = 0; x < dstW; x++) {
        final sx0 = (x * xRatio).floor().clamp(0, width - 1);
        final sx1 = math.max(sx0 + 1, ((x + 1) * xRatio).ceil()).clamp(1, width);
        int sumR = 0;
        int sumG = 0;
        int sumB = 0;
        int sumA = 0;
        int count = 0;
        for (int sy = sy0; sy < sy1; sy++) {
          final rowBase = sy * width * 4;
          for (int sx = sx0; sx < sx1; sx++) {
            final off = rowBase + (sx << 2);
            sumR += pixels[off];
            sumG += pixels[off + 1];
            sumB += pixels[off + 2];
            sumA += pixels[off + 3];
            count++;
          }
        }
        if (count > 0) {
          final half = count >> 1;
          out[dst] = (sumR + half) ~/ count;
          out[dst + 1] = (sumG + half) ~/ count;
          out[dst + 2] = (sumB + half) ~/ count;
          out[dst + 3] = (sumA + half) ~/ count;
        }
        dst += 4;
      }
    }
    return (pixels: out, width: dstW, height: dstH, wasDownscaled: true);
  }

  static Future<_SingleCpuDecodeResult?> _decodeSingleInBackgroundOrInline(
    Uint8List bytes, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) async {
    if (useBackgroundIsolate && !kIsWeb) {
      final res = await _DdsDecodeWorker.instance.decodeSingle(
        bytes,
        maxDimension: maxDimension,
        rejectYellowDummyStage: rejectYellowDummyStage,
      );
      if (res != null) {
        return res.decodeFailed ? null : res;
      }
    }
    return _decodeSingleInline(
      bytes,
      maxDimension: maxDimension,
      rejectYellowDummyStage: rejectYellowDummyStage,
    );
  }

  static _SingleCpuDecodeResult? _decodeSingleInline(
    Uint8List bytes, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) {
    final decoded = decodeImageBytes(bytes);
    if (decoded == null) return null;
    final isDummy = isYellowDummyStageRgba(
      decoded.pixels,
      decoded.width,
      decoded.height,
    );
    if (rejectYellowDummyStage && isDummy) {
      return const _SingleCpuDecodeResult(
        pixels: null,
        width: 960,
        height: 450,
        isYellowDummy: true,
        rejectedAsDummy: true,
        wasDownscaled: false,
      );
    }
    premultiplyRgbaInPlace(decoded.pixels);
    final scaled = downscalePremultipliedRgba(
      decoded.pixels,
      decoded.width,
      decoded.height,
      maxDimension,
    );
    return _SingleCpuDecodeResult(
      pixels: scaled.pixels,
      width: scaled.width,
      height: scaled.height,
      isYellowDummy: isDummy,
      rejectedAsDummy: false,
      wasDownscaled: scaled.wasDownscaled,
    );
  }

  /// Uploads an RGBA8888 [DecodedRgbaImage] into a GPU [ui.Image].
  ///
  /// By default (`isPremultiplied: false`), straight-alpha RGBA bytes from DDS
  /// decoders or `ChuniEngineBridge.decodeImage` are premultiplied before
  /// calling Flutter's `ui.decodeImageFromPixels(..., ui.PixelFormat.rgba8888)`.
  static Future<ui.Image> rgbaToUiImage(
    DecodedRgbaImage rgba, {
    bool isPremultiplied = false,
  }) {
    final pixels = isPremultiplied ? rgba.pixels : premultiplyRgba(rgba.pixels);
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      rgba.width,
      rgba.height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  /// Scans an `.svo`, `.afb`, or arbitrary binary container for all embedded
  /// `0x44 0x44 0x53 0x20` (`"DDS "`) headers with `dwSize == 124`.
  ///
  /// Automatically associates nearby ASCII texture names (both `.afb` ordered
  /// header `.dds` name tables and `.svo` material/texture prefixes).
  static List<EmbeddedDdsChunk> scanEmbeddedDds(Uint8List containerBytes) {
    final len = containerBytes.length;
    if (len < 132) return const <EmbeddedDdsChunk>[];

    final foundOffsets = <int>[];
    final foundHeaders = <ArcadeDdsHeaderInfo>[];

    int pos = 0;
    while (pos <= len - 128) {
      if (containerBytes[pos] == 0x44 &&
          containerBytes[pos + 1] == 0x44 &&
          containerBytes[pos + 2] == 0x53 &&
          containerBytes[pos + 3] == 0x20) {
        final hdr = parseDdsHeader(containerBytes, pos);
        if (hdr != null && pos + hdr.minTotalBytes <= len) {
          foundOffsets.add(pos);
          foundHeaders.add(hdr);
          // Skip past mip0 payload so compressed pixel bytes never false-trigger.
          pos += hdr.minTotalBytes;
          continue;
        }
        pos += 4;
      } else {
        pos++;
      }
    }

    if (foundOffsets.isEmpty) return const <EmbeddedDdsChunk>[];

    // Extract ordered deduplicated `.dds` names from the container header before
    // the first DDS chunk (standard Acroarts `.afb` layout).
    final afbNames = _extractOrderedDdsNames(
      containerBytes,
      0,
      foundOffsets.first,
    );

    final chunks = <EmbeddedDdsChunk>[];
    for (int i = 0; i < foundOffsets.length; i++) {
      final start = foundOffsets[i];
      final hdr = foundHeaders[i];
      final nextStart = (i + 1 < foundOffsets.length) ? foundOffsets[i + 1] : len;
      final chunkLen = math.max(hdr.minTotalBytes, nextStart - start);
      final clampedEnd = math.min(len, start + chunkLen);

      String name;
      if (afbNames.length == foundOffsets.length) {
        name = afbNames[i];
      } else {
        final nearby = _extractNearbyTextureName(
          containerBytes,
          start,
          i == 0 ? 0 : foundOffsets[i - 1] + foundHeaders[i - 1].minTotalBytes,
        );
        if (nearby != null && nearby.isNotEmpty) {
          name = nearby;
        } else if (i < afbNames.length) {
          name = afbNames[i];
        } else {
          name = 'embedded_$i.dds';
        }
      }

      chunks.add(
        EmbeddedDdsChunk(
          index: i,
          offset: start,
          length: clampedEnd - start,
          name: name,
          header: hdr,
          bytes: Uint8List.sublistView(containerBytes, start, clampedEnd),
        ),
      );
    }

    return chunks;
  }

  static List<String> _extractOrderedDdsNames(
    Uint8List bytes,
    int start,
    int end,
  ) {
    final safeEnd = math.min(bytes.length, end);
    if (safeEnd <= start) return const <String>[];
    final names = <String>[];
    final seen = <String>{};
    final buf = StringBuffer();

    void flush() {
      if (buf.length < 5) {
        buf.clear();
        return;
      }
      final s = buf.toString();
      buf.clear();
      final lower = s.toLowerCase();
      final ddsIdx = lower.indexOf('.dds');
      if (ddsIdx > 0) {
        final candidate = s.substring(0, ddsIdx + 4);
        final slash = candidate.lastIndexOf('/');
        final bslash = candidate.lastIndexOf('\\');
        final cut = math.max(slash, bslash);
        final clean = cut >= 0 ? candidate.substring(cut + 1) : candidate;
        if (clean.length >= 5 && seen.add(clean.toLowerCase())) {
          names.add(clean);
        }
      }
    }

    for (int i = start; i < safeEnd; i++) {
      final c = bytes[i];
      final ok = (c >= 0x30 && c <= 0x39) ||
          (c >= 0x41 && c <= 0x5A) ||
          (c >= 0x61 && c <= 0x7A) ||
          c == 0x5F || // _
          c == 0x2D || // -
          c == 0x2E || // .
          c == 0x2F || // /
          c == 0x5C; // \
      if (ok) {
        buf.writeCharCode(c);
      } else {
        flush();
      }
    }
    flush();
    return names;
  }

  static String? _extractNearbyTextureName(
    Uint8List bytes,
    int ddsOffset,
    int minOffset,
  ) {
    final scanStart = math.max(minOffset, ddsOffset - 384);
    if (ddsOffset <= scanStart) return null;

    final tokens = <String>[];
    final buf = StringBuffer();
    void flush() {
      if (buf.length >= 4) {
        tokens.add(buf.toString());
      }
      buf.clear();
    }

    for (int i = scanStart; i < ddsOffset; i++) {
      final c = bytes[i];
      final ok = (c >= 0x30 && c <= 0x39) ||
          (c >= 0x41 && c <= 0x5A) ||
          (c >= 0x61 && c <= 0x7A) ||
          c == 0x5F ||
          c == 0x2D ||
          c == 0x2E;
      if (ok) {
        buf.writeCharCode(c);
      } else {
        flush();
      }
    }
    flush();

    // Prefer explicit `.dds` name, otherwise longest meaningful identifier near the end.
    for (int i = tokens.length - 1; i >= 0; i--) {
      if (tokens[i].toLowerCase().endsWith('.dds')) {
        return tokens[i];
      }
    }
    for (int i = tokens.length - 1; i >= 0; i--) {
      final t = tokens[i];
      if (t.length >= 5 &&
          (t.contains('_') || t.startsWith('chu') || t.startsWith('ntt'))) {
        return t;
      }
    }
    return tokens.isNotEmpty ? tokens.last : null;
  }

  /// Extracts and decodes all embedded DDS textures inside an `.svo`/`.afb`
  /// binary into GPU [ui.Image] entries, offloading `scanEmbeddedDds` +
  /// `decodeDds` + `premultiplyRgba` (and optional downscale to [maxDimension])
  /// to the reusable persistent background decoding Isolate.
  static Future<List<EmbeddedDdsEntry>> extractEmbeddedImages(
    Uint8List containerBytes, {
    int? maxDimension,
  }) async {
    final res = await extractEmbeddedImagesDetailed(
      containerBytes,
      maxDimension: maxDimension,
    );
    return res.entries;
  }

  /// Extracts and decodes all embedded DDS textures inside an `.svo`/`.afb`
  /// binary, also reporting whether any texture had to be downscaled to
  /// [maxDimension].
  static Future<ExtractedEmbeddedDdsResult> extractEmbeddedImagesDetailed(
    Uint8List containerBytes, {
    int? maxDimension,
  }) async {
    _EmbeddedCpuExtractResult? cpu;
    if (useBackgroundIsolate && !kIsWeb) {
      cpu = await _DdsDecodeWorker.instance.extractEmbeddedAll(
        containerBytes,
        maxDimension: maxDimension,
      );
    }
    cpu ??= _extractEmbeddedAllInline(
      containerBytes,
      maxDimension: maxDimension,
    );

    if (cpu.items.isEmpty) {
      return ExtractedEmbeddedDdsResult(
        entries: const <EmbeddedDdsEntry>[],
        anyDownscaled: cpu.anyDownscaled,
      );
    }

    final entries = <EmbeddedDdsEntry>[];
    for (final item in cpu.items) {
      final image = await rgbaToUiImage(
        DecodedRgbaImage(
          pixels: item.pixels,
          width: item.width,
          height: item.height,
        ),
        isPremultiplied: true,
      );
      entries.add(
        EmbeddedDdsEntry(
          index: item.index,
          offset: item.offset,
          name: item.name,
          width: item.width,
          height: item.height,
          format: item.format,
          image: image,
        ),
      );
    }
    return ExtractedEmbeddedDdsResult(
      entries: entries,
      anyDownscaled: cpu.anyDownscaled,
    );
  }

  static _EmbeddedCpuExtractResult _extractEmbeddedAllInline(
    Uint8List containerBytes, {
    int? maxDimension,
  }) {
    final chunks = scanEmbeddedDds(containerBytes);
    final items = <_EmbeddedCpuChunkItem>[];
    bool anyDownscaled = false;
    for (final chunk in chunks) {
      final rgba = decodeDds(chunk.bytes);
      if (rgba == null) continue;
      premultiplyRgbaInPlace(rgba.pixels);
      final scaled = downscalePremultipliedRgba(
        rgba.pixels,
        rgba.width,
        rgba.height,
        maxDimension,
      );
      if (scaled.wasDownscaled) anyDownscaled = true;
      items.add(
        _EmbeddedCpuChunkItem(
          index: chunk.index,
          offset: chunk.offset,
          name: chunk.name,
          width: scaled.width,
          height: scaled.height,
          format: chunk.header.format,
          pixels: scaled.pixels,
        ),
      );
    }
    return _EmbeddedCpuExtractResult(
      items: items,
      anyDownscaled: anyDownscaled,
    );
  }

  /// Extracts and decodes a single embedded DDS texture by [index] or
  /// case-insensitive [nameContains] match, avoiding unnecessary decoding of
  /// sibling textures in large `.afb` bundles.
  static Future<ui.Image?> extractEmbeddedImage(
    Uint8List containerBytes, {
    int index = 0,
    String? nameContains,
    int? maxDimension,
  }) async {
    _SingleCpuDecodeResult? cpu;
    if (useBackgroundIsolate && !kIsWeb) {
      cpu = await _DdsDecodeWorker.instance.extractEmbeddedSingle(
        containerBytes,
        index: index,
        nameContains: nameContains,
        maxDimension: maxDimension,
      );
      if (cpu != null && cpu.decodeFailed) return null;
    }
    cpu ??= _extractEmbeddedSingleInline(
      containerBytes,
      index: index,
      nameContains: nameContains,
      maxDimension: maxDimension,
    );
    if (cpu == null || cpu.pixels == null) return null;
    return rgbaToUiImage(
      DecodedRgbaImage(
        pixels: cpu.pixels!,
        width: cpu.width,
        height: cpu.height,
      ),
      isPremultiplied: true,
    );
  }

  static _SingleCpuDecodeResult? _extractEmbeddedSingleInline(
    Uint8List containerBytes, {
    int index = 0,
    String? nameContains,
    int? maxDimension,
  }) {
    final chunks = scanEmbeddedDds(containerBytes);
    if (chunks.isEmpty) return null;

    EmbeddedDdsChunk? selected;
    if (nameContains != null && nameContains.isNotEmpty) {
      final needle = nameContains.toLowerCase();
      for (final c in chunks) {
        if (c.name.toLowerCase().contains(needle)) {
          selected = c;
          break;
        }
      }
    }
    selected ??= (index >= 0 && index < chunks.length) ? chunks[index] : null;
    if (selected == null) return null;

    final rgba = decodeDds(selected.bytes);
    if (rgba == null) return null;
    premultiplyRgbaInPlace(rgba.pixels);
    final scaled = downscalePremultipliedRgba(
      rgba.pixels,
      rgba.width,
      rgba.height,
      maxDimension,
    );
    return _SingleCpuDecodeResult(
      pixels: scaled.pixels,
      width: scaled.width,
      height: scaled.height,
      isYellowDummy: false,
      rejectedAsDummy: false,
      wasDownscaled: scaled.wasDownscaled,
    );
  }

  /// Parses Sega Surfride `.srd` (VTBF `vtc0`) texture and `CROP` chunks into
  /// pixel-exact [SrdTextureCrops] keyed by texture stem name (e.g. `CHU_UI_Time_00_v10`).
  static Map<String, SrdTextureCrops> parseSrdCrops(Uint8List srdBytes) {
    final len = srdBytes.length;
    if (len < 24) return const <String, SrdTextureCrops>{};

    final bd = ByteData.sublistView(srdBytes);
    final result = <String, SrdTextureCrops>{};

    String? currentTexName;
    int currentTexW = 0;
    int currentTexH = 0;

    int pos = 0;
    while (pos + 12 <= len) {
      // Find next 'vtc0' block marker.
      if (srdBytes[pos] != 0x76 || // 'v'
          srdBytes[pos + 1] != 0x74 || // 't'
          srdBytes[pos + 2] != 0x63 || // 'c'
          srdBytes[pos + 3] != 0x30) {
        pos++;
        continue;
      }

      final blkLen = bd.getUint32(pos + 4, Endian.little);
      final tag0 = srdBytes[pos + 8];
      final tag1 = srdBytes[pos + 9];
      final tag2 = srdBytes[pos + 10];
      final tag3 = srdBytes[pos + 11];
      final bodyStart = pos + 12;
      final bodyEnd = math.min(len, pos + 8 + blkLen);

      // 'TEX ' = 0x54 0x45 0x58 0x20
      if (tag0 == 0x54 && tag1 == 0x45 && tag2 == 0x58 && tag3 == 0x20) {
        String? texName;
        int texW = 0;
        int texH = 0;
        int p = bodyStart + 4;
        while (p + 3 <= bodyEnd) {
          final k = srdBytes[p];
          final t = srdBytes[p + 1];
          if (t == 0x02) {
            final slen = srdBytes[p + 2];
            if (p + 3 + slen <= bodyEnd) {
              final s = String.fromCharCodes(
                srdBytes.sublist(p + 3, p + 3 + slen),
              );
              if (k == 0x61) texName = s;
              p += 3 + slen;
            } else {
              break;
            }
          } else if (t == 0x06) {
            if (p + 4 <= bodyEnd) {
              final v = bd.getUint16(p + 2, Endian.little);
              if (k == 0x40) texW = v;
              if (k == 0x41) texH = v;
              p += 4;
            } else {
              break;
            }
          } else if (t == 0x08 || t == 0x09) {
            p += 6;
          } else if (t == 0x04) {
            p += 3;
          } else {
            p++;
          }
        }
        currentTexName = texName;
        currentTexW = texW;
        currentTexH = texH;
        if (texName != null && texName.isNotEmpty) {
          result.putIfAbsent(
            texName,
            () => SrdTextureCrops(
              textureName: texName!,
              width: texW,
              height: texH,
              crops: const <ArcadeSpriteRect>[],
            ),
          );
        }
      } else if (tag0 == 0x43 && // 'CROP'
          tag1 == 0x52 &&
          tag2 == 0x4F &&
          tag3 == 0x50 &&
          currentTexName != null &&
          currentTexName.isNotEmpty) {
        final crops = <ArcadeSpriteRect>[];
        int p = bodyStart + 4;
        int cropIdx = 0;
        while (p + 11 <= bodyEnd) {
          if (srdBytes[p] == 0x65 &&
              srdBytes[p + 1] == 0x45 &&
              srdBytes[p + 2] == 0x02) {
            final l = bd.getInt16(p + 3, Endian.little).toDouble();
            final t = bd.getInt16(p + 5, Endian.little).toDouble();
            final r = bd.getInt16(p + 7, Endian.little).toDouble();
            final b = bd.getInt16(p + 9, Endian.little).toDouble();
            crops.add(
              ArcadeSpriteRect.fromLTRB(
                l,
                t,
                r,
                b,
                textureWidth: currentTexW > 0 ? currentTexW : null,
                textureHeight: currentTexH > 0 ? currentTexH : null,
                name: 'crop_$cropIdx',
              ),
            );
            cropIdx++;
            p += 11;
          } else {
            p++;
          }
        }
        result[currentTexName] = SrdTextureCrops(
          textureName: currentTexName,
          width: currentTexW,
          height: currentTexH,
          crops: crops,
        );
      }

      pos += 8 + math.max(4, blkLen);
    }

    return result;
  }

  // ---------------------------------------------------------------------------
  // Pure-Dart BC7 (BPTC) Decoder — Modes 0..7 per Khronos / D3D11 BC7 Spec
  // ---------------------------------------------------------------------------

  static DecodedRgbaImage? _decodeBc7(
    Uint8List bytes,
    int offset,
    int width,
    int height,
  ) {
    final blocksX = (width + 3) >> 2;
    final blocksY = (height + 3) >> 2;
    if (bytes.length < offset + blocksX * blocksY * 16) return null;

    final out = Uint8List(width * height * 4);
    final blockRgba = Uint8List(64);
    int src = offset;

    for (int by = 0; by < blocksY; by++) {
      for (int bx = 0; bx < blocksX; bx++) {
        _Bc7Decoder.decodeBlock(bytes, src, blockRgba);
        src += 16;

        for (int py = 0; py < 4; py++) {
          final y = (by << 2) + py;
          if (y >= height) continue;
          final rowBase = y * width * 4;
          for (int px = 0; px < 4; px++) {
            final x = (bx << 2) + px;
            if (x >= width) continue;
            final sIdx = ((py << 2) + px) << 2;
            final dst = rowBase + (x << 2);
            out[dst] = blockRgba[sIdx];
            out[dst + 1] = blockRgba[sIdx + 1];
            out[dst + 2] = blockRgba[sIdx + 2];
            out[dst + 3] = blockRgba[sIdx + 3];
          }
        }
      }
    }

    return DecodedRgbaImage(pixels: out, width: width, height: height);
  }
}

/// Spec-compliant pure-Dart BC7 (DXGI_FORMAT_BC7_UNORM) block decoder.
class _Bc7Decoder {
  static const List<int> _weights2 = <int>[0, 21, 43, 64];
  static const List<int> _weights3 = <int>[0, 9, 18, 27, 37, 46, 55, 64];
  static const List<int> _weights4 = <int>[
    0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64,
  ];

  static const List<int> _numSubsets = <int>[3, 2, 3, 2, 1, 1, 1, 2];
  static const List<int> _partitionBits = <int>[4, 6, 6, 6, 0, 0, 0, 6];
  static const List<int> _rotationBits = <int>[0, 0, 0, 0, 2, 2, 0, 0];
  static const List<int> _indexSelBits = <int>[0, 0, 0, 0, 1, 0, 0, 0];
  static const List<int> _colorBits = <int>[4, 6, 5, 7, 5, 7, 7, 5];
  static const List<int> _alphaBits = <int>[0, 0, 0, 0, 6, 8, 7, 5];
  static const List<int> _endpointPBits = <int>[1, 0, 0, 1, 0, 0, 1, 1];
  static const List<int> _sharedPBits = <int>[0, 1, 0, 0, 0, 0, 0, 0];
  static const List<int> _indexBits = <int>[3, 3, 2, 2, 2, 2, 4, 2];
  static const List<int> _indexBits2 = <int>[0, 0, 0, 0, 3, 2, 0, 0];

  // 2-subset anchor index for subset 1 (64 partitions).
  static const List<int> _anchor2 = <int>[
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
    15, 2, 8, 2, 2, 8, 8, 15, 2, 8, 2, 2, 8, 8, 2, 2,
    15, 15, 6, 8, 2, 8, 15, 15, 2, 8, 2, 2, 2, 15, 15, 6,
    6, 2, 6, 8, 15, 15, 2, 2, 15, 15, 15, 15, 15, 2, 2, 15,
  ];

  // 3-subset anchor indices for subsets 1 and 2 (64 partitions).
  static const List<int> _anchor3a = <int>[
    3, 3, 15, 15, 8, 3, 15, 15, 8, 8, 6, 6, 6, 5, 3, 3,
    3, 3, 8, 15, 3, 3, 6, 10, 5, 8, 8, 6, 8, 5, 15, 15,
    8, 15, 3, 5, 6, 10, 8, 15, 15, 3, 15, 5, 15, 15, 15, 15,
    3, 15, 5, 5, 5, 8, 5, 10, 5, 10, 8, 13, 15, 12, 3, 3,
  ];
  static const List<int> _anchor3b = <int>[
    15, 8, 8, 3, 15, 15, 3, 8, 15, 15, 15, 15, 15, 15, 15, 8,
    15, 8, 15, 3, 15, 8, 15, 8, 3, 15, 6, 10, 15, 15, 10, 8,
    15, 3, 15, 10, 10, 8, 9, 10, 6, 15, 8, 15, 3, 6, 6, 8,
    15, 3, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 3, 15, 15, 8,
  ];

  // 64x 2-subset partitions packed as 16-bit masks (bit i == subset of pixel i).
  static const List<int> _part2 = <int>[
    0xCCCC, 0x8888, 0xEEEE, 0xECC8, 0xC880, 0xFEEC, 0xFEC8, 0xEC80,
    0xC800, 0xFFEC, 0xFE80, 0xE800, 0xFFE8, 0xFF00, 0xFFF0, 0xF000,
    0xF710, 0x008E, 0x7100, 0x08CE, 0x008C, 0x7310, 0x3100, 0x8CCE,
    0x088C, 0x3110, 0x6666, 0x366C, 0x17E8, 0x0FF0, 0x718E, 0x399C,
    0xAAAA, 0xF0F0, 0x5A5A, 0x33CC, 0x3C3C, 0x55AA, 0x9696, 0xA55A,
    0x73CE, 0x13C8, 0x324C, 0x3BDC, 0x6996, 0xC33C, 0x9966, 0x0660,
    0x0272, 0x04E4, 0x4E40, 0x2720, 0xC936, 0x936C, 0x39C6, 0x639C,
    0x9336, 0x9CC6, 0x817E, 0xE718, 0xCCF0, 0x0FCC, 0x7744, 0xEE22,
  ];

  // 64x 3-subset partitions packed as 32-bit integers (2 bits per pixel).
  static const List<int> _part3 = <int>[
    0xAA685050, 0x6A5A5040, 0x5A5A4200, 0x5450A0A8,
    0xA5A50000, 0xA0A05050, 0x5555A0A0, 0x5A5A5050,
    0xAA550000, 0xAA555500, 0xAAAA5500, 0x90909090,
    0x94949494, 0xA4A4A4A4, 0xA9A59450, 0x2A0A4250,
    0xA5945040, 0x0A425054, 0xA5A5A500, 0x55A0A0A0,
    0xA8A85454, 0x6A6A4040, 0xA4A45000, 0x1A1A0500,
    0x0050A4A4, 0xAAA59090, 0x14696914, 0x69691400,
    0xA08585A0, 0xAA821414, 0x50A4A450, 0x6A5A0200,
    0xA9A58000, 0x5090A0A8, 0xA8A09050, 0x24242424,
    0x00AA5500, 0x24924924, 0x24499224, 0x50A50A50,
    0x500AA550, 0xAAAA4444, 0x66660000, 0xA5A0A5A0,
    0x50A050A0, 0x69286928, 0x44AAAA44, 0x66666600,
    0xAA444444, 0x54A854A8, 0x95809580, 0x96969600,
    0xA85454A8, 0x80959580, 0xAA141414, 0x96960000,
    0xAAAA1414, 0xA05050A0, 0xA0A5A5A0, 0x96000000,
    0x40804080, 0xA9A8A9A8, 0xAAAAAA44, 0x2A4A5254,
  ];

  static int _readBits(Uint8List src, int baseOff, int bitPos, int count) {
    if (count == 0) return 0;
    int val = 0;
    for (int i = 0; i < count; i++) {
      final bp = bitPos + i;
      final bit = (src[baseOff + (bp >> 3)] >> (bp & 7)) & 1;
      val |= bit << i;
    }
    return val;
  }

  static int _unquantize(int val, int bits) {
    if (bits >= 8) return val & 0xFF;
    final shifted = val << (8 - bits);
    return (shifted | (shifted >> bits)) & 0xFF;
  }

  static int _interp(int e0, int e1, int weight) =>
      ((64 - weight) * e0 + weight * e1 + 32) >> 6;

  static void decodeBlock(Uint8List src, int baseOff, Uint8List outRgba) {
    final firstByte = src[baseOff];
    if (firstByte == 0) {
      outRgba.fillRange(0, 64, 0);
      return;
    }

    int mode = 0;
    while (mode < 8 && ((firstByte >> mode) & 1) == 0) {
      mode++;
    }
    if (mode >= 8) {
      outRgba.fillRange(0, 64, 0);
      return;
    }

    int bitPos = mode + 1;
    final ns = _numSubsets[mode];
    final pBits = _partitionBits[mode];
    final rotBits = _rotationBits[mode];
    final idxSelBits = _indexSelBits[mode];
    final cBits = _colorBits[mode];
    final aBits = _alphaBits[mode];
    final epP = _endpointPBits[mode];
    final shP = _sharedPBits[mode];
    final iBits1 = _indexBits[mode];
    final iBits2 = _indexBits2[mode];

    final partition = _readBits(src, baseOff, bitPos, pBits);
    bitPos += pBits;
    final rotation = _readBits(src, baseOff, bitPos, rotBits);
    bitPos += rotBits;
    final idxSel = _readBits(src, baseOff, bitPos, idxSelBits);
    bitPos += idxSelBits;

    final numEndpoints = ns * 2;
    final epR = List<int>.filled(numEndpoints, 0);
    final epG = List<int>.filled(numEndpoints, 0);
    final epB = List<int>.filled(numEndpoints, 0);
    final epA = List<int>.filled(numEndpoints, 255);

    for (int i = 0; i < numEndpoints; i++) {
      epR[i] = _readBits(src, baseOff, bitPos, cBits);
      bitPos += cBits;
    }
    for (int i = 0; i < numEndpoints; i++) {
      epG[i] = _readBits(src, baseOff, bitPos, cBits);
      bitPos += cBits;
    }
    for (int i = 0; i < numEndpoints; i++) {
      epB[i] = _readBits(src, baseOff, bitPos, cBits);
      bitPos += cBits;
    }
    if (aBits > 0) {
      for (int i = 0; i < numEndpoints; i++) {
        epA[i] = _readBits(src, baseOff, bitPos, aBits);
        bitPos += aBits;
      }
    }

    final totalCBits = cBits + epP + shP;
    final totalABits = aBits > 0 ? aBits + epP + shP : 0;

    if (epP > 0) {
      for (int i = 0; i < numEndpoints; i++) {
        final pb = _readBits(src, baseOff, bitPos, 1);
        bitPos += 1;
        epR[i] = (epR[i] << 1) | pb;
        epG[i] = (epG[i] << 1) | pb;
        epB[i] = (epB[i] << 1) | pb;
        if (aBits > 0) epA[i] = (epA[i] << 1) | pb;
      }
    } else if (shP > 0) {
      for (int s = 0; s < ns; s++) {
        final pb = _readBits(src, baseOff, bitPos, 1);
        bitPos += 1;
        for (int e = 0; e < 2; e++) {
          final i = s * 2 + e;
          epR[i] = (epR[i] << 1) | pb;
          epG[i] = (epG[i] << 1) | pb;
          epB[i] = (epB[i] << 1) | pb;
          if (aBits > 0) epA[i] = (epA[i] << 1) | pb;
        }
      }
    }

    for (int i = 0; i < numEndpoints; i++) {
      epR[i] = _unquantize(epR[i], totalCBits);
      epG[i] = _unquantize(epG[i], totalCBits);
      epB[i] = _unquantize(epB[i], totalCBits);
      if (aBits > 0) {
        epA[i] = _unquantize(epA[i], totalABits);
      } else {
        epA[i] = 255;
      }
    }

    final subsets = List<int>.filled(16, 0);
    if (ns == 2) {
      final mask = _part2[partition & 63];
      for (int i = 0; i < 16; i++) {
        subsets[i] = (mask >> i) & 1;
      }
    } else if (ns == 3) {
      final mask = _part3[partition & 63];
      for (int i = 0; i < 16; i++) {
        subsets[i] = (mask >> (i * 2)) & 3;
      }
    }

    final idx1 = List<int>.filled(16, 0);
    for (int i = 0; i < 16; i++) {
      final isAnchor = i == 0 ||
          (ns == 2 && i == _anchor2[partition & 63]) ||
          (ns == 3 &&
              (i == _anchor3a[partition & 63] ||
                  i == _anchor3b[partition & 63]));
      final bits = isAnchor ? iBits1 - 1 : iBits1;
      idx1[i] = _readBits(src, baseOff, bitPos, bits);
      bitPos += bits;
    }

    final idx2 = List<int>.filled(16, 0);
    if (iBits2 > 0) {
      for (int i = 0; i < 16; i++) {
        final bits = i == 0 ? iBits2 - 1 : iBits2;
        idx2[i] = _readBits(src, baseOff, bitPos, bits);
        bitPos += bits;
      }
    }

    List<int> tableFor(int bits) => switch (bits) {
          2 => _weights2,
          3 => _weights3,
          _ => _weights4,
        };

    final wTable1 = tableFor(iBits1);
    final wTable2 = iBits2 > 0 ? tableFor(iBits2) : wTable1;

    for (int i = 0; i < 16; i++) {
      final s = subsets[i];
      final e0 = s * 2;
      final e1 = e0 + 1;

      final int cWeight;
      final int aWeight;
      if (iBits2 == 0) {
        cWeight = wTable1[idx1[i]];
        aWeight = cWeight;
      } else if (idxSel == 0) {
        cWeight = wTable1[idx1[i]];
        aWeight = wTable2[idx2[i]];
      } else {
        cWeight = wTable2[idx2[i]];
        aWeight = wTable1[idx1[i]];
      }

      int r = _interp(epR[e0], epR[e1], cWeight);
      int g = _interp(epG[e0], epG[e1], cWeight);
      int b = _interp(epB[e0], epB[e1], cWeight);
      int a = aBits > 0 ? _interp(epA[e0], epA[e1], aWeight) : 255;

      if (rotation == 1) {
        final tmp = a;
        a = r;
        r = tmp;
      } else if (rotation == 2) {
        final tmp = a;
        a = g;
        g = tmp;
      } else if (rotation == 3) {
        final tmp = a;
        a = b;
        b = tmp;
      }

      final dst = i << 2;
      outRgba[dst] = r;
      outRgba[dst + 1] = g;
      outRgba[dst + 2] = b;
      outRgba[dst + 3] = a;
    }
  }
}

// -----------------------------------------------------------------------------
// Reusable Persistent Background Isolate Worker for DDS Decode & Premultiply
// -----------------------------------------------------------------------------

class _SingleCpuDecodeResult {
  const _SingleCpuDecodeResult({
    required this.pixels,
    required this.width,
    required this.height,
    required this.isYellowDummy,
    required this.rejectedAsDummy,
    required this.wasDownscaled,
    this.decodeFailed = false,
  });

  static const _SingleCpuDecodeResult failed = _SingleCpuDecodeResult(
    pixels: null,
    width: 0,
    height: 0,
    isYellowDummy: false,
    rejectedAsDummy: false,
    wasDownscaled: false,
    decodeFailed: true,
  );

  final Uint8List? pixels;
  final int width;
  final int height;
  final bool isYellowDummy;
  final bool rejectedAsDummy;
  final bool wasDownscaled;
  final bool decodeFailed;
}

class _EmbeddedCpuChunkItem {
  const _EmbeddedCpuChunkItem({
    required this.index,
    required this.offset,
    required this.name,
    required this.width,
    required this.height,
    required this.format,
    required this.pixels,
  });

  final int index;
  final int offset;
  final String name;
  final int width;
  final int height;
  final ArcadeDdsPixelFormat format;
  final Uint8List pixels;
}

class _EmbeddedCpuExtractResult {
  const _EmbeddedCpuExtractResult({
    required this.items,
    required this.anyDownscaled,
  });

  final List<_EmbeddedCpuChunkItem> items;
  final bool anyDownscaled;
}

const int _kOpDecodeSingle = 1;
const int _kOpExtractEmbeddedAll = 2;
const int _kOpExtractEmbeddedSingle = 3;
const int _kOpPremultiplyRgba = 4;
const int _kOpShutdown = -1;
const Object _kWorkerExitedRetry = Object();

/// Reusable persistent background decoding [Isolate] that executes pure-CPU
/// DDS scanning, BC1/BC2/BC3/BC7/uncompressed decompression, alpha
/// premultiplication, CPU 4-corner DUMMY stage checks, and optional downscaling
/// off the Flutter UI thread.
///
/// SAFETY BOUNDARY: Only raw byte buffers wrapped in [TransferableTypedData]
/// and primitive arguments ever cross the Isolate boundary — `RandomAccessFile`
/// and `ChupackZipReader` stay strictly on the main Isolate.
class _DdsDecodeWorker {
  _DdsDecodeWorker._();

  static final _DdsDecodeWorker instance = _DdsDecodeWorker._();

  RawReceivePort? _receivePort;
  RawReceivePort? _exitPort;
  SendPort? _workerSendPort;
  Isolate? _isolate;
  Future<SendPort?>? _starting;
  Completer<SendPort?>? _handshakeCompleter;
  int _nextId = 1;
  bool _spawnFailed = false;
  final Map<int, Completer<Object?>> _pending = <int, Completer<Object?>>{};

  @visibleForTesting
  bool get isRunning => _workerSendPort != null;

  void _syncKeepAlive() {
    final active = _pending.isNotEmpty || _starting != null;
    _receivePort?.keepIsolateAlive = active;
  }

  Future<SendPort?> _ensureStarted() {
    if (kIsWeb || _spawnFailed || !ArcadeDdsExtractor.useBackgroundIsolate) {
      return Future<SendPort?>.value(null);
    }
    final existing = _workerSendPort;
    if (existing != null) return Future<SendPort?>.value(existing);
    final inFlight = _starting;
    if (inFlight != null) return inFlight;

    final startFuture = _spawnWorker();
    _starting = startFuture;
    _syncKeepAlive();
    startFuture.whenComplete(() {
      if (identical(_starting, startFuture)) {
        _starting = null;
      }
      _syncKeepAlive();
    });
    return startFuture;
  }

  Future<SendPort?> _spawnWorker() async {
    return Zone.root.run(() async {
      final receivePort = RawReceivePort();
      final exitPort = RawReceivePort();
      final handshake = Completer<SendPort?>();
      _receivePort = receivePort;
      _exitPort = exitPort;
      _handshakeCompleter = handshake;
      receivePort.keepIsolateAlive = true;
      exitPort.keepIsolateAlive = false;

      receivePort.handler = (Object? message) {
        if (message is! List<Object?> || message.isEmpty) return;
        final id = message[0] as int;
        if (id == 0) {
          final sp = message.length > 1 ? message[1] as SendPort? : null;
          _workerSendPort = sp;
          if (!handshake.isCompleted) {
            handshake.complete(sp);
          }
          _syncKeepAlive();
          return;
        }
        if (id == _kOpShutdown) {
          _handleWorkerExit(fromIdleNotice: true);
          return;
        }
        final completer = _pending.remove(id);
        _syncKeepAlive();
        if (completer != null && !completer.isCompleted) {
          completer.complete(message);
        }
      };

      exitPort.handler = (Object? _) {
        _handleWorkerExit(fromIdleNotice: false);
      };

      try {
        _isolate = await Isolate.spawn<SendPort>(
          _ddsDecodeWorkerEntry,
          receivePort.sendPort,
          onExit: exitPort.sendPort,
          debugName: 'chuni_dds_decode_worker',
        );
        return await handshake.future;
      } catch (_) {
        _spawnFailed = true;
        _handleWorkerExit(fromIdleNotice: false);
        return null;
      }
    });
  }

  void _handleWorkerExit({required bool fromIdleNotice}) {
    final handshake = _handshakeCompleter;
    if (handshake != null && !handshake.isCompleted) {
      handshake.complete(null);
    }
    _handshakeCompleter = null;
    _workerSendPort = null;
    _isolate = null;

    if (_pending.isNotEmpty) {
      final stale = Map<int, Completer<Object?>>.of(_pending);
      _pending.clear();
      for (final c in stale.values) {
        if (!c.isCompleted) {
          c.complete(_kWorkerExitedRetry);
        }
      }
    }

    if (!fromIdleNotice || _pending.isEmpty) {
      _receivePort?.close();
      _receivePort = null;
      _exitPort?.close();
      _exitPort = null;
    }
  }

  Future<void> shutdown() async {
    final sp = _workerSendPort;
    final iso = _isolate;
    _workerSendPort = null;
    _isolate = null;
    if (sp != null) {
      try {
        sp.send(const <Object?>[_kOpShutdown, _kOpShutdown]);
      } catch (_) {}
    }
    if (iso != null) {
      try {
        iso.kill(priority: Isolate.immediate);
      } catch (_) {}
    }
    _handleWorkerExit(fromIdleNotice: false);
  }

  Future<List<Object?>?> _sendRequest(
    List<Object?> Function(int id) buildPayload, {
    bool allowRetry = true,
  }) async {
    final sp = await _ensureStarted();
    if (sp == null) return null;

    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    _syncKeepAlive();

    try {
      sp.send(buildPayload(id));
    } catch (_) {
      _pending.remove(id);
      _syncKeepAlive();
      return null;
    }

    final response = await completer.future;
    if (identical(response, _kWorkerExitedRetry)) {
      if (allowRetry) {
        return _sendRequest(buildPayload, allowRetry: false);
      }
      return null;
    }
    return response is List<Object?> ? response : null;
  }

  Future<_SingleCpuDecodeResult?> decodeSingle(
    Uint8List bytes, {
    int? maxDimension,
    bool rejectYellowDummyStage = false,
  }) async {
    final resp = await _sendRequest((id) {
      final ttd = TransferableTypedData.fromList(<Uint8List>[bytes]);
      return <Object?>[
        id,
        _kOpDecodeSingle,
        ttd,
        maxDimension,
        rejectYellowDummyStage,
      ];
    });
    if (resp == null || resp.length < 2) return null;
    if (resp[1] != true) return _SingleCpuDecodeResult.failed;
    final width = resp[2] as int;
    final height = resp[3] as int;
    final isDummy = resp[4] as bool;
    final rejectedAsDummy = resp[5] as bool;
    final wasDownscaled = resp[6] as bool;
    final ttd = resp[7] as TransferableTypedData?;
    return _SingleCpuDecodeResult(
      pixels: ttd?.materialize().asUint8List(),
      width: width,
      height: height,
      isYellowDummy: isDummy,
      rejectedAsDummy: rejectedAsDummy,
      wasDownscaled: wasDownscaled,
    );
  }

  Future<_EmbeddedCpuExtractResult?> extractEmbeddedAll(
    Uint8List containerBytes, {
    int? maxDimension,
  }) async {
    final resp = await _sendRequest((id) {
      final ttd = TransferableTypedData.fromList(<Uint8List>[containerBytes]);
      return <Object?>[id, _kOpExtractEmbeddedAll, ttd, maxDimension];
    });
    if (resp == null || resp.length < 4 || resp[1] != true) return null;
    final anyDownscaled = resp[2] as bool;
    final rawItems = resp[3] as List<Object?>;
    final items = <_EmbeddedCpuChunkItem>[];
    for (final raw in rawItems) {
      if (raw is! List<Object?> || raw.length < 7) continue;
      final ttd = raw[6] as TransferableTypedData;
      items.add(
        _EmbeddedCpuChunkItem(
          index: raw[0] as int,
          offset: raw[1] as int,
          name: raw[2] as String,
          width: raw[3] as int,
          height: raw[4] as int,
          format: ArcadeDdsPixelFormat.values[raw[5] as int],
          pixels: ttd.materialize().asUint8List(),
        ),
      );
    }
    return _EmbeddedCpuExtractResult(
      items: items,
      anyDownscaled: anyDownscaled,
    );
  }

  Future<_SingleCpuDecodeResult?> extractEmbeddedSingle(
    Uint8List containerBytes, {
    required int index,
    String? nameContains,
    int? maxDimension,
  }) async {
    final resp = await _sendRequest((id) {
      final ttd = TransferableTypedData.fromList(<Uint8List>[containerBytes]);
      return <Object?>[
        id,
        _kOpExtractEmbeddedSingle,
        ttd,
        index,
        nameContains,
        maxDimension,
      ];
    });
    if (resp == null || resp.length < 2) return null;
    if (resp[1] != true || resp.length < 6) {
      return _SingleCpuDecodeResult.failed;
    }
    final width = resp[2] as int;
    final height = resp[3] as int;
    final wasDownscaled = resp[4] as bool;
    final ttd = resp[5] as TransferableTypedData;
    return _SingleCpuDecodeResult(
      pixels: ttd.materialize().asUint8List(),
      width: width,
      height: height,
      isYellowDummy: false,
      rejectedAsDummy: false,
      wasDownscaled: wasDownscaled,
    );
  }

  Future<_SingleCpuDecodeResult?> premultiplyRgba(
    Uint8List straightRgba,
    int width,
    int height, {
    int? maxDimension,
  }) async {
    final resp = await _sendRequest((id) {
      final ttd = TransferableTypedData.fromList(<Uint8List>[straightRgba]);
      return <Object?>[
        id,
        _kOpPremultiplyRgba,
        ttd,
        width,
        height,
        maxDimension,
      ];
    });
    if (resp == null || resp.length < 2) return null;
    if (resp[1] != true || resp.length < 6) {
      return _SingleCpuDecodeResult.failed;
    }
    final outW = resp[2] as int;
    final outH = resp[3] as int;
    final wasDownscaled = resp[4] as bool;
    final ttd = resp[5] as TransferableTypedData;
    return _SingleCpuDecodeResult(
      pixels: ttd.materialize().asUint8List(),
      width: outW,
      height: outH,
      isYellowDummy: false,
      rejectedAsDummy: false,
      wasDownscaled: wasDownscaled,
    );
  }
}

void _ddsDecodeWorkerEntry(SendPort mainPort) {
  final receivePort = ReceivePort();
  mainPort.send(<Object?>[0, receivePort.sendPort]);

  const idleDuration = Duration(seconds: 15);
  Timer? idleTimer;

  void resetIdleTimer() {
    idleTimer?.cancel();
    idleTimer = Timer(idleDuration, () {
      idleTimer = null;
      try {
        mainPort.send(const <Object?>[_kOpShutdown]);
      } catch (_) {}
      receivePort.close();
    });
  }

  resetIdleTimer();

  receivePort.listen((Object? message) {
    if (message is! List<Object?> || message.length < 2) return;
    final id = message[0] as int;
    final op = message[1] as int;
    if (op == _kOpShutdown) {
      idleTimer?.cancel();
      receivePort.close();
      return;
    }

    resetIdleTimer();

    try {
      switch (op) {
        case _kOpDecodeSingle:
          final ttd = message[2] as TransferableTypedData;
          final maxDim = message[3] as int?;
          final rejectDummy = message[4] as bool;
          final bytes = ttd.materialize().asUint8List();
          final res = ArcadeDdsExtractor._decodeSingleInline(
            bytes,
            maxDimension: maxDim,
            rejectYellowDummyStage: rejectDummy,
          );
          if (res == null) {
            mainPort.send(<Object?>[id, false]);
          } else {
            mainPort.send(<Object?>[
              id,
              true,
              res.width,
              res.height,
              res.isYellowDummy,
              res.rejectedAsDummy,
              res.wasDownscaled,
              res.pixels != null
                  ? TransferableTypedData.fromList(<Uint8List>[res.pixels!])
                  : null,
            ]);
          }
          break;

        case _kOpExtractEmbeddedAll:
          final ttd = message[2] as TransferableTypedData;
          final maxDim = message[3] as int?;
          final bytes = ttd.materialize().asUint8List();
          final res = ArcadeDdsExtractor._extractEmbeddedAllInline(
            bytes,
            maxDimension: maxDim,
          );
          final packed = <Object?>[
            for (final item in res.items)
              <Object?>[
                item.index,
                item.offset,
                item.name,
                item.width,
                item.height,
                item.format.index,
                TransferableTypedData.fromList(<Uint8List>[item.pixels]),
              ],
          ];
          mainPort.send(<Object?>[id, true, res.anyDownscaled, packed]);
          break;

        case _kOpExtractEmbeddedSingle:
          final ttd = message[2] as TransferableTypedData;
          final index = message[3] as int;
          final nameContains = message[4] as String?;
          final maxDim = message[5] as int?;
          final bytes = ttd.materialize().asUint8List();
          final res = ArcadeDdsExtractor._extractEmbeddedSingleInline(
            bytes,
            index: index,
            nameContains: nameContains,
            maxDimension: maxDim,
          );
          if (res == null || res.pixels == null) {
            mainPort.send(<Object?>[id, false]);
          } else {
            mainPort.send(<Object?>[
              id,
              true,
              res.width,
              res.height,
              res.wasDownscaled,
              TransferableTypedData.fromList(<Uint8List>[res.pixels!]),
            ]);
          }
          break;

        case _kOpPremultiplyRgba:
          final ttd = message[2] as TransferableTypedData;
          final width = message[3] as int;
          final height = message[4] as int;
          final maxDim = message[5] as int?;
          final pixels = ttd.materialize().asUint8List();
          ArcadeDdsExtractor.premultiplyRgbaInPlace(pixels);
          final scaled = ArcadeDdsExtractor.downscalePremultipliedRgba(
            pixels,
            width,
            height,
            maxDim,
          );
          mainPort.send(<Object?>[
            id,
            true,
            scaled.width,
            scaled.height,
            scaled.wasDownscaled,
            TransferableTypedData.fromList(<Uint8List>[scaled.pixels]),
          ]);
          break;

        default:
          mainPort.send(<Object?>[id, false]);
          break;
      }
    } catch (_) {
      mainPort.send(<Object?>[id, false]);
    }
  });
}
