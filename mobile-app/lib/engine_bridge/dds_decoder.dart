import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core_types/interfaces.dart';

/// Clean-room pure Dart image decoder for `.dds` (Uncompressed RGBA/BGRA/RGB,
/// DXT1/BC1, DXT3/BC2, DXT5/BC3) and standard `.png` -> RGBA8888 [DecodedRgbaImage].
class DdsDecoder {
  static const int _ddsMagic = 0x20534444; // 'DDS '
  static const int _ddpfFourCC = 0x00000004;
  static const int _ddpfRgb = 0x00000040;
  static const int _ddpfAlphaPixels = 0x00000001;

  static const int _fourCcDxt1 = 0x31545844; // 'DXT1'
  static const int _fourCcDxt3 = 0x33545844; // 'DXT3'
  static const int _fourCcDxt5 = 0x35545844; // 'DXT5'

  /// Auto-detects `.dds` or `.png` from file magic bytes and decodes to RGBA8888.
  static DecodedRgbaImage? decodeBytes(Uint8List bytes) {
    if (bytes.length < 8) return null;
    if (isDds(bytes)) return decodeDds(bytes);
    if (isPng(bytes)) return decodePng(bytes);
    return null;
  }

  static bool isDds(Uint8List bytes) {
    return bytes.length >= 128 &&
        bytes[0] == 0x44 &&
        bytes[1] == 0x44 &&
        bytes[2] == 0x53 &&
        bytes[3] == 0x20;
  }

  static bool isPng(Uint8List bytes) {
    return bytes.length >= 24 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A;
  }

  /// Decodes a standard DirectDraw Surface (`.dds`) buffer into RGBA8888.
  static DecodedRgbaImage? decodeDds(Uint8List bytes) {
    if (bytes.length < 128) return null;
    final bd = ByteData.sublistView(bytes);
    final magic = bd.getUint32(0, Endian.little);
    if (magic != _ddsMagic) return null;

    final headerSize = bd.getUint32(4, Endian.little);
    if (headerSize != 124) return null;

    final height = bd.getUint32(12, Endian.little);
    final width = bd.getUint32(16, Endian.little);
    if (width == 0 || height == 0 || width > 16384 || height > 16384) {
      return null;
    }

    // DDS_PIXELFORMAT starts at byte offset 76 (4 + 72).
    final pfFlags = bd.getUint32(80, Endian.little);
    final fourCC = bd.getUint32(84, Endian.little);
    final rgbBitCount = bd.getUint32(88, Endian.little);
    final rMask = bd.getUint32(92, Endian.little);
    final gMask = bd.getUint32(96, Endian.little);
    final bMask = bd.getUint32(100, Endian.little);
    final aMask = bd.getUint32(104, Endian.little);

    const dataOffset = 128;

    if ((pfFlags & _ddpfFourCC) != 0) {
      switch (fourCC) {
        case _fourCcDxt1:
          return _decodeBc1(bytes, dataOffset, width, height);
        case _fourCcDxt3:
          return _decodeBc2(bytes, dataOffset, width, height);
        case _fourCcDxt5:
          return _decodeBc3(bytes, dataOffset, width, height);
        default:
          return null;
      }
    }

    if ((pfFlags & _ddpfRgb) != 0) {
      final hasAlpha = (pfFlags & _ddpfAlphaPixels) != 0 && aMask != 0;
      return _decodeUncompressed(
        bytes,
        dataOffset,
        width,
        height,
        rgbBitCount,
        rMask,
        gMask,
        bMask,
        hasAlpha ? aMask : 0,
      );
    }

    return null;
  }

  static DecodedRgbaImage? _decodeUncompressed(
    Uint8List bytes,
    int offset,
    int width,
    int height,
    int bpp,
    int rMask,
    int gMask,
    int bMask,
    int aMask,
  ) {
    final bytesPerPixel = bpp ~/ 8;
    if (bytesPerPixel < 2 || bytesPerPixel > 4) return null;
    final required = offset + width * height * bytesPerPixel;
    if (bytes.length < required) return null;

    final out = Uint8List(width * height * 4);

    // Fast paths for standard 32-bit RGBA8 and BGRA8
    if (bytesPerPixel == 4 &&
        rMask == 0x000000FF &&
        gMask == 0x0000FF00 &&
        bMask == 0x00FF0000 &&
        aMask == 0xFF000000) {
      out.setRange(0, out.length, bytes, offset);
      return DecodedRgbaImage(pixels: out, width: width, height: height);
    }
    if (bytesPerPixel == 4 &&
        bMask == 0x000000FF &&
        gMask == 0x0000FF00 &&
        rMask == 0x00FF0000) {
      final hasAlpha = aMask == 0xFF000000;
      int src = offset;
      for (int dst = 0; dst < out.length; dst += 4) {
        out[dst] = bytes[src + 2];
        out[dst + 1] = bytes[src + 1];
        out[dst + 2] = bytes[src];
        out[dst + 3] = hasAlpha ? bytes[src + 3] : 255;
        src += 4;
      }
      return DecodedRgbaImage(pixels: out, width: width, height: height);
    }

    final rShift = _maskShift(rMask);
    final gShift = _maskShift(gMask);
    final bShift = _maskShift(bMask);
    final aShift = _maskShift(aMask);
    final rMax = rMask == 0 ? 1 : (rMask >>> rShift);
    final gMax = gMask == 0 ? 1 : (gMask >>> gShift);
    final bMax = bMask == 0 ? 1 : (bMask >>> bShift);
    final aMax = aMask == 0 ? 1 : (aMask >>> aShift);

    int src = offset;
    for (int dst = 0; dst < out.length; dst += 4) {
      int px = 0;
      for (int k = 0; k < bytesPerPixel; k++) {
        px |= bytes[src + k] << (8 * k);
      }
      src += bytesPerPixel;
      out[dst] = rMask == 0 ? 0 : (((px & rMask) >>> rShift) * 255 ~/ rMax);
      out[dst + 1] = gMask == 0 ? 0 : (((px & gMask) >>> gShift) * 255 ~/ gMax);
      out[dst + 2] = bMask == 0 ? 0 : (((px & bMask) >>> bShift) * 255 ~/ bMax);
      out[dst + 3] = aMask == 0 ? 255 : (((px & aMask) >>> aShift) * 255 ~/ aMax);
    }
    return DecodedRgbaImage(pixels: out, width: width, height: height);
  }

  static int _maskShift(int mask) {
    if (mask == 0) return 0;
    int s = 0;
    int m = mask;
    while ((m & 1) == 0 && s < 32) {
      m >>>= 1;
      s++;
    }
    return s;
  }

  static DecodedRgbaImage? _decodeBc1(
    Uint8List bytes,
    int offset,
    int width,
    int height,
  ) {
    final blocksX = (width + 3) >> 2;
    final blocksY = (height + 3) >> 2;
    if (bytes.length < offset + blocksX * blocksY * 8) return null;

    final out = Uint8List(width * height * 4);
    final colors = Uint8List(16); // 4 RGBA colors
    int src = offset;

    for (int by = 0; by < blocksY; by++) {
      for (int bx = 0; bx < blocksX; bx++) {
        final c0 = bytes[src] | (bytes[src + 1] << 8);
        final c1 = bytes[src + 2] | (bytes[src + 3] << 8);
        final bits = bytes[src + 4] |
            (bytes[src + 5] << 8) |
            (bytes[src + 6] << 16) |
            (bytes[src + 7] << 24);
        src += 8;

        _expandRgb565Palette(c0, c1, colors, allowTransparent: true);

        for (int py = 0; py < 4; py++) {
          final y = (by << 2) + py;
          if (y >= height) continue;
          final rowBase = y * width * 4;
          for (int px = 0; px < 4; px++) {
            final x = (bx << 2) + px;
            if (x >= width) continue;
            final code = (bits >>> (((py << 2) + px) << 1)) & 0x03;
            final cIdx = code << 2;
            final dst = rowBase + (x << 2);
            out[dst] = colors[cIdx];
            out[dst + 1] = colors[cIdx + 1];
            out[dst + 2] = colors[cIdx + 2];
            out[dst + 3] = colors[cIdx + 3];
          }
        }
      }
    }

    return DecodedRgbaImage(pixels: out, width: width, height: height);
  }

  static DecodedRgbaImage? _decodeBc2(
    Uint8List bytes,
    int offset,
    int width,
    int height,
  ) {
    final blocksX = (width + 3) >> 2;
    final blocksY = (height + 3) >> 2;
    if (bytes.length < offset + blocksX * blocksY * 16) return null;

    final out = Uint8List(width * height * 4);
    final colors = Uint8List(16);
    int src = offset;

    for (int by = 0; by < blocksY; by++) {
      for (int bx = 0; bx < blocksX; bx++) {
        final alphaOffset = src;
        final colorOffset = src + 8;
        src += 16;

        final c0 = bytes[colorOffset] | (bytes[colorOffset + 1] << 8);
        final c1 = bytes[colorOffset + 2] | (bytes[colorOffset + 3] << 8);
        final bits = bytes[colorOffset + 4] |
            (bytes[colorOffset + 5] << 8) |
            (bytes[colorOffset + 6] << 16) |
            (bytes[colorOffset + 7] << 24);

        _expandRgb565Palette(c0, c1, colors, allowTransparent: false);

        for (int py = 0; py < 4; py++) {
          final y = (by << 2) + py;
          if (y >= height) continue;
          final rowBase = y * width * 4;
          final alphaRow = bytes[alphaOffset + py * 2] |
              (bytes[alphaOffset + py * 2 + 1] << 8);
          for (int px = 0; px < 4; px++) {
            final x = (bx << 2) + px;
            if (x >= width) continue;
            final code = (bits >>> (((py << 2) + px) << 1)) & 0x03;
            final cIdx = code << 2;
            final a4 = (alphaRow >>> (px * 4)) & 0x0F;
            final dst = rowBase + (x << 2);
            out[dst] = colors[cIdx];
            out[dst + 1] = colors[cIdx + 1];
            out[dst + 2] = colors[cIdx + 2];
            out[dst + 3] = (a4 << 4) | a4;
          }
        }
      }
    }

    return DecodedRgbaImage(pixels: out, width: width, height: height);
  }

  static DecodedRgbaImage? _decodeBc3(
    Uint8List bytes,
    int offset,
    int width,
    int height,
  ) {
    final blocksX = (width + 3) >> 2;
    final blocksY = (height + 3) >> 2;
    if (bytes.length < offset + blocksX * blocksY * 16) return null;

    final out = Uint8List(width * height * 4);
    final colors = Uint8List(16);
    final alphas = Uint8List(8);
    int src = offset;

    for (int by = 0; by < blocksY; by++) {
      for (int bx = 0; bx < blocksX; bx++) {
        final a0 = bytes[src];
        final a1 = bytes[src + 1];
        alphas[0] = a0;
        alphas[1] = a1;
        if (a0 > a1) {
          alphas[2] = (6 * a0 + 1 * a1) ~/ 7;
          alphas[3] = (5 * a0 + 2 * a1) ~/ 7;
          alphas[4] = (4 * a0 + 3 * a1) ~/ 7;
          alphas[5] = (3 * a0 + 4 * a1) ~/ 7;
          alphas[6] = (2 * a0 + 5 * a1) ~/ 7;
          alphas[7] = (1 * a0 + 6 * a1) ~/ 7;
        } else {
          alphas[2] = (4 * a0 + 1 * a1) ~/ 5;
          alphas[3] = (3 * a0 + 2 * a1) ~/ 5;
          alphas[4] = (2 * a0 + 3 * a1) ~/ 5;
          alphas[5] = (1 * a0 + 4 * a1) ~/ 5;
          alphas[6] = 0;
          alphas[7] = 255;
        }

        // 48-bit alpha lookup indices (16 pixels * 3 bits)
        final aBitsLo = bytes[src + 2] |
            (bytes[src + 3] << 8) |
            (bytes[src + 4] << 16);
        final aBitsHi = bytes[src + 5] |
            (bytes[src + 6] << 8) |
            (bytes[src + 7] << 16);

        final colorOffset = src + 8;
        src += 16;

        final c0 = bytes[colorOffset] | (bytes[colorOffset + 1] << 8);
        final c1 = bytes[colorOffset + 2] | (bytes[colorOffset + 3] << 8);
        final bits = bytes[colorOffset + 4] |
            (bytes[colorOffset + 5] << 8) |
            (bytes[colorOffset + 6] << 16) |
            (bytes[colorOffset + 7] << 24);

        _expandRgb565Palette(c0, c1, colors, allowTransparent: false);

        for (int py = 0; py < 4; py++) {
          final y = (by << 2) + py;
          if (y >= height) continue;
          final rowBase = y * width * 4;
          for (int px = 0; px < 4; px++) {
            final x = (bx << 2) + px;
            if (x >= width) continue;
            final pIdx = (py << 2) + px;
            final code = (bits >>> (pIdx << 1)) & 0x03;
            final cIdx = code << 2;
            final aCode = pIdx < 8
                ? ((aBitsLo >>> (pIdx * 3)) & 0x07)
                : ((aBitsHi >>> ((pIdx - 8) * 3)) & 0x07);
            final dst = rowBase + (x << 2);
            out[dst] = colors[cIdx];
            out[dst + 1] = colors[cIdx + 1];
            out[dst + 2] = colors[cIdx + 2];
            out[dst + 3] = alphas[aCode];
          }
        }
      }
    }

    return DecodedRgbaImage(pixels: out, width: width, height: height);
  }

  static void _expandRgb565Palette(
    int c0,
    int c1,
    Uint8List palette, {
    required bool allowTransparent,
  }) {
    final r0 = ((c0 >> 11) & 0x1F) * 255 ~/ 31;
    final g0 = ((c0 >> 5) & 0x3F) * 255 ~/ 63;
    final b0 = (c0 & 0x1F) * 255 ~/ 31;

    final r1 = ((c1 >> 11) & 0x1F) * 255 ~/ 31;
    final g1 = ((c1 >> 5) & 0x3F) * 255 ~/ 63;
    final b1 = (c1 & 0x1F) * 255 ~/ 31;

    palette[0] = r0;
    palette[1] = g0;
    palette[2] = b0;
    palette[3] = 255;

    palette[4] = r1;
    palette[5] = g1;
    palette[6] = b1;
    palette[7] = 255;

    if (!allowTransparent || c0 > c1) {
      palette[8] = (2 * r0 + r1) ~/ 3;
      palette[9] = (2 * g0 + g1) ~/ 3;
      palette[10] = (2 * b0 + b1) ~/ 3;
      palette[11] = 255;

      palette[12] = (r0 + 2 * r1) ~/ 3;
      palette[13] = (g0 + 2 * g1) ~/ 3;
      palette[14] = (b0 + 2 * b1) ~/ 3;
      palette[15] = 255;
    } else {
      palette[8] = (r0 + r1) >> 1;
      palette[9] = (g0 + g1) >> 1;
      palette[10] = (b0 + b1) >> 1;
      palette[11] = 255;

      palette[12] = 0;
      palette[13] = 0;
      palette[14] = 0;
      palette[15] = 0;
    }
  }

  /// Pure Dart non-interlaced PNG decoder supporting 8-bit/16-bit Grayscale,
  /// RGB, Indexed (PLTE+tRNS), Grayscale+Alpha, and RGBA.
  static DecodedRgbaImage? decodePng(Uint8List bytes) {
    if (!isPng(bytes)) return null;
    final bd = ByteData.sublistView(bytes);

    int width = 0;
    int height = 0;
    int bitDepth = 8;
    int colorType = 6;
    int interlace = 0;
    Uint8List? palette;
    Uint8List? trns;
    final idatBuilder = BytesBuilder(copy: false);

    int pos = 8;
    while (pos + 12 <= bytes.length) {
      final length = bd.getUint32(pos, Endian.big);
      final type = String.fromCharCodes(bytes.sublist(pos + 4, pos + 8));
      final dataStart = pos + 8;
      final dataEnd = dataStart + length;
      if (dataEnd + 4 > bytes.length) break;

      if (type == 'IHDR' && length >= 13) {
        width = bd.getUint32(dataStart, Endian.big);
        height = bd.getUint32(dataStart + 4, Endian.big);
        bitDepth = bytes[dataStart + 8];
        colorType = bytes[dataStart + 9];
        interlace = bytes[dataStart + 12];
      } else if (type == 'PLTE') {
        palette = Uint8List.sublistView(bytes, dataStart, dataEnd);
      } else if (type == 'tRNS') {
        trns = Uint8List.sublistView(bytes, dataStart, dataEnd);
      } else if (type == 'IDAT') {
        idatBuilder.add(Uint8List.sublistView(bytes, dataStart, dataEnd));
      } else if (type == 'IEND') {
        break;
      }
      pos = dataEnd + 4;
    }

    if (width <= 0 || height <= 0 || interlace != 0) return null;
    if (bitDepth != 8 && bitDepth != 16) return null;

    final int channels = switch (colorType) {
      0 => 1, // Grayscale
      2 => 3, // RGB
      3 => 1, // Indexed
      4 => 2, // Grayscale + Alpha
      6 => 4, // RGBA
      _ => 0,
    };
    if (channels == 0) return null;

    final List<int> raw;
    try {
      raw = zlib.decode(idatBuilder.takeBytes());
    } catch (_) {
      return null;
    }

    final bytesPerSample = bitDepth == 16 ? 2 : 1;
    final bpp = channels * bytesPerSample;
    final stride = width * bpp;
    if (raw.length < height * (stride + 1)) return null;

    final recon = Uint8List(height * stride);
    int src = 0;
    for (int y = 0; y < height; y++) {
      final filter = raw[src++];
      final rowStart = y * stride;
      final prevRowStart = (y - 1) * stride;
      for (int x = 0; x < stride; x++) {
        final rawByte = raw[src++];
        final a = x >= bpp ? recon[rowStart + x - bpp] : 0;
        final b = y > 0 ? recon[prevRowStart + x] : 0;
        final c = (x >= bpp && y > 0) ? recon[prevRowStart + x - bpp] : 0;
        final val = switch (filter) {
          0 => rawByte,
          1 => (rawByte + a) & 0xFF,
          2 => (rawByte + b) & 0xFF,
          3 => (rawByte + ((a + b) >> 1)) & 0xFF,
          4 => (rawByte + _paeth(a, b, c)) & 0xFF,
          _ => rawByte,
        };
        recon[rowStart + x] = val;
      }
    }

    final out = Uint8List(width * height * 4);
    for (int y = 0; y < height; y++) {
      final rowStart = y * stride;
      for (int x = 0; x < width; x++) {
        final p = rowStart + x * bpp;
        final dst = (y * width + x) * 4;
        switch (colorType) {
          case 0: // Grayscale
            final g = recon[p];
            out[dst] = g;
            out[dst + 1] = g;
            out[dst + 2] = g;
            out[dst + 3] = 255;
            break;
          case 2: // RGB
            out[dst] = recon[p];
            out[dst + 1] = recon[p + bytesPerSample];
            out[dst + 2] = recon[p + bytesPerSample * 2];
            out[dst + 3] = 255;
            break;
          case 3: // Indexed
            final idx = recon[p];
            if (palette != null && idx * 3 + 2 < palette.length) {
              out[dst] = palette[idx * 3];
              out[dst + 1] = palette[idx * 3 + 1];
              out[dst + 2] = palette[idx * 3 + 2];
            }
            out[dst + 3] = (trns != null && idx < trns.length) ? trns[idx] : 255;
            break;
          case 4: // Grayscale + Alpha
            final g = recon[p];
            out[dst] = g;
            out[dst + 1] = g;
            out[dst + 2] = g;
            out[dst + 3] = recon[p + bytesPerSample];
            break;
          case 6: // RGBA
            out[dst] = recon[p];
            out[dst + 1] = recon[p + bytesPerSample];
            out[dst + 2] = recon[p + bytesPerSample * 2];
            out[dst + 3] = recon[p + bytesPerSample * 3];
            break;
        }
      }
    }

    return DecodedRgbaImage(pixels: out, width: width, height: height);
  }

  static int _paeth(int a, int b, int c) {
    final p = a + b - c;
    final pa = (p - a).abs();
    final pb = (p - b).abs();
    final pc = (p - c).abs();
    if (pa <= pb && pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
  }

  /// Generates a deterministic cyber-neon gradient cover image for demo songs
  /// or fallback placeholders.
  static DecodedRgbaImage generateDemoCover(int seed, {int size = 128}) {
    final out = Uint8List(size * size * 4);
    final hueBase = (seed * 67) % 360;
    for (int y = 0; y < size; y++) {
      final ny = y / math.max(1, size - 1);
      for (int x = 0; x < size; x++) {
        final nx = x / math.max(1, size - 1);
        final diag = (nx + ny) * 0.5;
        final r = ((math.sin((hueBase * 0.01745) + diag * 3.14) * 0.5 + 0.5) * 210 + 30).round().clamp(0, 255);
        final g = ((math.sin((hueBase * 0.01745) + diag * 3.14 + 2.09) * 0.5 + 0.5) * 190 + 25).round().clamp(0, 255);
        final b = ((math.sin((hueBase * 0.01745) + diag * 3.14 + 4.18) * 0.5 + 0.5) * 220 + 35).round().clamp(0, 255);
        final dst = (y * size + x) * 4;
        out[dst] = r;
        out[dst + 1] = g;
        out[dst + 2] = b;
        out[dst + 3] = 255;
      }
    }
    return DecodedRgbaImage(pixels: out, width: size, height: size);
  }
}
