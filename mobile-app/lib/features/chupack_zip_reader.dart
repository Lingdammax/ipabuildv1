import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'local_storage_service.dart';

/// Metadata for a single file inside a `.chupack` (ZIP / ZIP64) archive.
class ChupackZipEntry {
  const ChupackZipEntry({
    required this.relPath,
    required this.rawName,
    required this.compressionMethod,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
  });

  final String relPath;
  final String rawName;
  final int compressionMethod;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
}

/// Summary of selective light-asset extraction from a `.chupack` archive.
class LightAssetExtractReport {
  const LightAssetExtractReport({
    required this.archivePath,
    required this.dstPackDir,
    required this.matchedEntries,
    required this.extractedFiles,
    required this.skippedExistingFiles,
    required this.bytesWritten,
    required this.elapsedMs,
  });

  final String archivePath;
  final String dstPackDir;
  final int matchedEntries;
  final int extractedFiles;
  final int skippedExistingFiles;
  final int bytesWritten;
  final int elapsedMs;
}

/// Pure-Dart streaming ZIP & ZIP64 random-access reader backed by
/// [RandomAccessFile].
///
/// Designed for multi-gigabyte `.chupack` archives (e.g. the 7.2 GiB / 45,829-
/// file `ChuniMate-Authentic-FullLibrary.chupack`) on memory-constrained iOS /
/// Android devices:
/// - **Zero full-file buffering**: reads only the trailing EOCD + Central
///   Directory (~4.5 MB for 45k entries), keeping RAM overhead minimal.
/// - **Full ZIP64 support**: handles archives `> 4 GiB`, `> 65,535` entries,
///   and 64-bit offsets/sizes via ZIP64 EOCD Locator (`0x07064b50`), ZIP64
///   EOCD (`0x06064b50`), and Central Directory ZIP64 Extra Field (`0x0001`).
/// - **Thread-safe serialized async I/O**: concurrent [readEntryBytes] calls
///   from `ArcadeTextureAtlas` and `ArcadeA000Catalog` serialize safely over
///   the shared [RandomAccessFile].
/// - **Selective light-asset extraction**: extracts only ~45–55 MB of core UI,
///   audio kit, stage, frame, and gameplay assets to the writable `packs/`
///   directory while leaving multi-GB `cueFile/`, `ddsImage/`, `surfboard/`,
///   `music/`, `avatarAccessory/`, `namePlate/`, `trophy/`, and `chara/`
///   zero-copy inside the `.chupack` archive.
class ChupackZipReader {
  ChupackZipReader._(
    this._entries,
    this._byExact,
    this._byLower, {
    required this.archivePath,
    required this.fileLength,
  });

  static const int _sigEocd = 0x06054b50;
  static const int _sigZip64EocdLocator = 0x07064b50;
  static const int _sigZip64Eocd = 0x06064b50;
  static const int _sigCentralDir = 0x02014b50;
  static const int _sigLocalHeader = 0x04034b50;

  static const int _methodStore = 0;
  static const int _methodDeflate = 8;

  static const Set<String> _lightExactFiles = <String>{
    'data.conf',
    'chusan_trans.txt',
    'ui_atlas_manifest.json',
  };

  static const List<String> _lightPrefixes = <String>[
    'extracted_audio_kit/',
    'extracted_ui_kit/',
    'dds/',
    'stage/',
    'frame/',
    'svo/',
    'acroarts/',
    'uvc/',
    'ddsfieldwall/',
    'data/svo/',
    'data/acroarts/',
    'data/dds/',
    'data/a000/stage/',
    'data/a000/frame/',
  ];

  final String archivePath;
  final int fileLength;
  final List<ChupackZipEntry> _entries;
  final Map<String, ChupackZipEntry> _byExact;
  final Map<String, ChupackZipEntry> _byLower;

  RandomAccessFile? _sessionRaf;
  int _sessionDepth = 0;
  Future<void> _ioChain = Future<void>.value();
  bool _closed = false;

  int get entryCount => _entries.length;
  bool get isClosed => _closed;
  List<ChupackZipEntry> get entries => List<ChupackZipEntry>.unmodifiable(_entries);
  Iterable<String> get entryPaths => _entries.map((e) => e.relPath);

  /// Returns `true` when [relPath] belongs to the ~45–55 MB core light-asset
  /// set extracted to writable `packs/` (UI kit, audio kit, stages, frames,
  /// gameplay SVO/AFB/DDS, `data.conf`, translations, and `ui_atlas_manifest`).
  ///
  /// Explicitly excludes multi-GB `cueFile/`, `ddsImage/`, `surfboard/`,
  /// `music/`, `avatarAccessory/`, `namePlate/`, `trophy/`, `chara/`, and
  /// `pack_manifest.json` so zero-copy mount never blows up mobile flash.
  static bool isLightAssetRelPath(String relPath) {
    final lower = normalizeRelPath(relPath).toLowerCase();
    if (lower.isEmpty) return false;
    if (_lightExactFiles.contains(lower)) return true;
    for (final prefix in _lightPrefixes) {
      if (lower.startsWith(prefix)) return true;
    }
    return false;
  }

  /// Opens [archivePath] and parses its ZIP/ZIP64 Central Directory without
  /// loading file payloads into memory.
  static Future<ChupackZipReader> open(String archivePath) async {
    final file = File(archivePath);
    if (!await file.exists()) {
      throw FileSystemException('chupack archive not found', archivePath);
    }

    final raf = await file.open(mode: FileMode.read);
    try {
      final fileLen = await raf.length();
      if (fileLen < 22) {
        throw FormatException('File too small to be a ZIP archive: $archivePath');
      }

      // 1. Scan tail window for End of Central Directory (EOCD).
      const maxTail = 65557; // 22-byte EOCD + max 65535-byte comment
      final tailSize = fileLen < maxTail ? fileLen : maxTail;
      final tailStart = fileLen - tailSize;
      await raf.setPosition(tailStart);
      final tail = await _readFully(raf, tailSize);
      final tailData = ByteData.sublistView(tail);

      int eocdRelOffset = -1;
      for (int i = tail.length - 22; i >= 0; i--) {
        if (tailData.getUint32(i, Endian.little) == _sigEocd) {
          final commentLen = tailData.getUint16(i + 20, Endian.little);
          if (i + 22 + commentLen == tail.length) {
            eocdRelOffset = i;
            break;
          }
        }
      }
      if (eocdRelOffset < 0) {
        throw FormatException('ZIP EOCD signature not found: $archivePath');
      }

      final eocdFileOffset = tailStart + eocdRelOffset;
      int totalEntries = tailData.getUint16(eocdRelOffset + 10, Endian.little);
      int cdSize = tailData.getUint32(eocdRelOffset + 12, Endian.little);
      int cdOffset = tailData.getUint32(eocdRelOffset + 16, Endian.little);

      // 2. Check for ZIP64 EOCD Locator immediately preceding EOCD.
      if (eocdFileOffset >= 20) {
        final locatorFileOffset = eocdFileOffset - 20;
        Uint8List locatorBytes;
        if (locatorFileOffset >= tailStart) {
          final rel = locatorFileOffset - tailStart;
          locatorBytes = Uint8List.sublistView(tail, rel, rel + 20);
        } else {
          await raf.setPosition(locatorFileOffset);
          locatorBytes = await _readFully(raf, 20);
        }
        final locData = ByteData.sublistView(locatorBytes);
        if (locData.getUint32(0, Endian.little) == _sigZip64EocdLocator) {
          final zip64EocdOffset = locData.getUint64(8, Endian.little);
          if (zip64EocdOffset >= 0 && zip64EocdOffset + 56 <= fileLen) {
            await raf.setPosition(zip64EocdOffset);
            final z64Bytes = await _readFully(raf, 56);
            final z64Data = ByteData.sublistView(z64Bytes);
            if (z64Data.getUint32(0, Endian.little) == _sigZip64Eocd) {
              final z64Entries = z64Data.getUint64(32, Endian.little);
              final z64CdSize = z64Data.getUint64(40, Endian.little);
              final z64CdOffset = z64Data.getUint64(48, Endian.little);
              if (totalEntries == 0xFFFF || z64Entries > 0) {
                totalEntries = z64Entries;
              }
              if (cdSize == 0xFFFFFFFF || z64CdSize > 0) {
                cdSize = z64CdSize;
              }
              if (cdOffset == 0xFFFFFFFF || z64CdOffset > 0) {
                cdOffset = z64CdOffset;
              }
            }
          }
        }
      }

      if (cdOffset < 0 || cdSize < 0 || cdOffset + cdSize > fileLen) {
        throw FormatException(
          'ZIP Central Directory out of bounds (offset=$cdOffset, size=$cdSize, fileLen=$fileLen)',
        );
      }

      // 3. Read Central Directory sequentially in a single contiguous read.
      await raf.setPosition(cdOffset);
      final cdBytes = await _readFully(raf, cdSize);
      final cdData = ByteData.sublistView(cdBytes);

      final rawRecords = <({
        String normPath,
        String rawName,
        int method,
        int compSize,
        int uncompSize,
        int localOffset,
      })>[];

      int pos = 0;
      int parsedCount = 0;
      while (pos + 46 <= cdBytes.length &&
          (totalEntries == 0 || parsedCount < totalEntries)) {
        final sig = cdData.getUint32(pos, Endian.little);
        if (sig != _sigCentralDir) break;
        parsedCount++;

        final method = cdData.getUint16(pos + 10, Endian.little);
        int compSize = cdData.getUint32(pos + 20, Endian.little);
        int uncompSize = cdData.getUint32(pos + 24, Endian.little);
        final nameLen = cdData.getUint16(pos + 28, Endian.little);
        final extraLen = cdData.getUint16(pos + 30, Endian.little);
        final commentLen = cdData.getUint16(pos + 32, Endian.little);
        int localOffset = cdData.getUint32(pos + 42, Endian.little);

        final nameStart = pos + 46;
        final extraStart = nameStart + nameLen;
        final nextPos = extraStart + extraLen + commentLen;
        if (nextPos > cdBytes.length) break;

        final rawName = utf8.decode(
          Uint8List.sublistView(cdBytes, nameStart, extraStart),
          allowMalformed: true,
        );

        // Parse ZIP64 Extended Information Extra Field (Header ID 0x0001).
        if (extraLen >= 4 &&
            (uncompSize == 0xFFFFFFFF ||
                compSize == 0xFFFFFFFF ||
                localOffset == 0xFFFFFFFF)) {
          int ePos = extraStart;
          final eEnd = extraStart + extraLen;
          while (ePos + 4 <= eEnd) {
            final headerId = cdData.getUint16(ePos, Endian.little);
            final dataSize = cdData.getUint16(ePos + 2, Endian.little);
            final fieldStart = ePos + 4;
            final fieldEnd = fieldStart + dataSize;
            if (fieldEnd > eEnd) break;
            if (headerId == 0x0001) {
              int cursor = fieldStart;
              if (uncompSize == 0xFFFFFFFF && cursor + 8 <= fieldEnd) {
                uncompSize = cdData.getUint64(cursor, Endian.little);
                cursor += 8;
              }
              if (compSize == 0xFFFFFFFF && cursor + 8 <= fieldEnd) {
                compSize = cdData.getUint64(cursor, Endian.little);
                cursor += 8;
              }
              if (localOffset == 0xFFFFFFFF && cursor + 8 <= fieldEnd) {
                localOffset = cdData.getUint64(cursor, Endian.little);
                cursor += 8;
              }
              break;
            }
            ePos = fieldEnd;
          }
        }

        pos = nextPos;

        if (rawName.endsWith('/') || rawName.endsWith('\\')) {
          continue;
        }
        final norm = normalizeRelPath(rawName);
        if (norm.isEmpty || _isHygieneExcluded(norm)) {
          continue;
        }
        rawRecords.add((
          normPath: norm,
          rawName: rawName,
          method: method,
          compSize: compSize,
          uncompSize: uncompSize,
          localOffset: localOffset,
        ));
      }

      // 4. Auto-detect single wrapper root folder (matches Rust scan_zip_layer).
      final stripPrefix = _detectWrapperPrefix(
        rawRecords.map((r) => r.normPath),
      );

      final entries = <ChupackZipEntry>[];
      final byExact = <String, ChupackZipEntry>{};
      final byLower = <String, ChupackZipEntry>{};

      for (final rec in rawRecords) {
        final rel = (stripPrefix != null && rec.normPath.startsWith(stripPrefix))
            ? rec.normPath.substring(stripPrefix.length)
            : rec.normPath;
        if (rel.isEmpty || _isHygieneExcluded(rel)) continue;
        final entry = ChupackZipEntry(
          relPath: rel,
          rawName: rec.rawName,
          compressionMethod: rec.method,
          compressedSize: rec.compSize,
          uncompressedSize: rec.uncompSize,
          localHeaderOffset: rec.localOffset,
        );
        entries.add(entry);
        byExact[rel] = entry;
        byLower[rel.toLowerCase()] = entry;
      }

      return ChupackZipReader._(
        entries,
        byExact,
        byLower,
        archivePath: archivePath,
        fileLength: fileLen,
      );
    } finally {
      try {
        await raf.close();
      } catch (_) {}
    }
  }

  static String normalizeRelPath(String raw) {
    var s = raw.replaceAll('\\', '/').trim();
    while (s.startsWith('./')) {
      s = s.substring(2);
    }
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    return s;
  }

  static bool _isHygieneExcluded(String relPath) {
    final lower = relPath.toLowerCase();
    if (lower.startsWith('__macosx/') ||
        lower.endsWith('/.ds_store') ||
        lower == '.ds_store' ||
        lower.endsWith('/thumbs.db') ||
        lower == 'thumbs.db') {
      return true;
    }
    for (final seg in relPath.split('/')) {
      if (seg == '..') return true;
    }
    return false;
  }

  static bool _isLayerRootMarker(String rel) {
    final lower = rel.toLowerCase();
    return lower == 'data.conf' ||
        lower == 'pack_manifest.json' ||
        lower == 'ui_atlas_manifest.json' ||
        lower.startsWith('music/') ||
        lower.startsWith('cuefile/') ||
        lower.startsWith('ddsimage/') ||
        lower.startsWith('chara/') ||
        lower.startsWith('nameplate/') ||
        lower.startsWith('frame/') ||
        lower.startsWith('trophy/') ||
        lower.startsWith('avataraccessory/') ||
        lower.startsWith('stage/') ||
        lower.startsWith('surfboard/') ||
        lower.startsWith('svo/') ||
        lower.startsWith('acroarts/') ||
        lower.startsWith('uvc/') ||
        lower.startsWith('dds/') ||
        lower.startsWith('sound/') ||
        lower.startsWith('extracted_ui_kit/') ||
        lower.startsWith('extracted_audio_kit/');
  }

  static String? _detectWrapperPrefix(Iterable<String> normPaths) {
    final list = normPaths.toList(growable: false);
    if (list.any(_isLayerRootMarker)) return null;
    String? singleFirst;
    for (final pth in list) {
      final slash = pth.indexOf('/');
      if (slash <= 0) return null;
      final first = pth.substring(0, slash);
      if (singleFirst == null) {
        singleFirst = first;
      } else if (singleFirst != first) {
        return null;
      }
    }
    if (singleFirst == null) return null;
    final prefix = '$singleFirst/';
    final hasInner = list.any(
      (pth) => pth.startsWith(prefix) && _isLayerRootMarker(pth.substring(prefix.length)),
    );
    return hasInner ? prefix : null;
  }

  /// Resolves [relPath] against the Central Directory index, automatically
  /// tolerating `data/A000/`, `data/Axxx/`, `data/` prefixes and case
  /// differences used across `ArcadeTextureAtlas` / `ArcadeA000Catalog`.
  ChupackZipEntry? lookupEntry(String relPath) {
    final norm = normalizeRelPath(relPath);
    if (norm.isEmpty) return null;

    final exact = _byExact[norm];
    if (exact != null) return exact;

    final lower = norm.toLowerCase();
    final ci = _byLower[lower];
    if (ci != null) return ci;

    // Strip `data/Axxx/` prefix (e.g. `data/A000/ddsImage/...` -> `ddsImage/...`)
    final aMatch = RegExp(r'^data/a[^/]+/(.+)$').firstMatch(lower);
    if (aMatch != null) {
      final stripped = aMatch.group(1)!;
      final hit = _byLower[stripped];
      if (hit != null) return hit;
    }

    // Strip `data/` prefix (e.g. `data/surfboard/texture/...` -> `surfboard/texture/...`)
    if (lower.startsWith('data/')) {
      final stripped = lower.substring('data/'.length);
      final hit = _byLower[stripped];
      if (hit != null) return hit;
    } else {
      // Or try with `data/` prefix (e.g. Starter pack's `data/svo/...`, `data/acroarts/...`)
      final withData = _byLower['data/$lower'];
      if (withData != null) return withData;
    }

    return null;
  }

  bool containsEntry(String relPath) => lookupEntry(relPath) != null;

  /// Lists all archive entries whose normalized relative path starts with
  /// [prefix] (case-insensitive) and optionally ends with [suffix].
  List<ChupackZipEntry> listEntriesWithPrefix(
    String prefix, {
    String? suffix,
  }) {
    final normPrefix = normalizeRelPath(prefix).toLowerCase();
    final normSuffix = suffix?.toLowerCase();
    final out = <ChupackZipEntry>[];
    for (final entry in _entries) {
      final lower = entry.relPath.toLowerCase();
      if (normPrefix.isNotEmpty) {
        final match = normPrefix.endsWith('/')
            ? lower.startsWith(normPrefix)
            : (lower == normPrefix || lower.startsWith('$normPrefix/'));
        if (!match) continue;
      }
      if (normSuffix != null && normSuffix.isNotEmpty && !lower.endsWith(normSuffix)) {
        continue;
      }
      out.add(entry);
    }
    return out;
  }

  /// Reads and decompresses a single file's raw bytes on demand using random
  /// access (returns `null` if [relPath] is not in the archive or closed).
  Future<Uint8List?> readEntryBytes(String relPath) async {
    if (_closed) return null;
    final entry = lookupEntry(relPath);
    if (entry == null) return null;
    return readZipEntryBytes(entry);
  }

  /// Keeps a single underlying [RandomAccessFile] open across a batch of
  /// reads (e.g. light-asset extraction or A000 XML scanning), closing it
  /// deterministically when the outermost session finishes.
  Future<T> withOpenSession<T>(Future<T> Function() action) async {
    if (_closed) {
      throw StateError('ChupackZipReader is closed: $archivePath');
    }
    _sessionDepth++;
    try {
      return await action();
    } finally {
      _sessionDepth--;
      if (_sessionDepth == 0) {
        await _closeSessionRaf();
      }
    }
  }

  Future<void> _closeSessionRaf() async {
    await _synchronizedIo<void>(() async {
      final raf = _sessionRaf;
      _sessionRaf = null;
      if (raf != null) {
        try {
          await raf.close();
        } catch (_) {}
      }
    });
  }

  /// Reads a known [ChupackZipEntry]'s uncompressed bytes on demand.
  Future<Uint8List?> readZipEntryBytes(ChupackZipEntry entry) async {
    if (_closed) return null;
    final Uint8List? compressed;
    try {
      compressed = await _synchronizedIo<Uint8List?>(() async {
        if (_closed) return null;
        RandomAccessFile? localRaf;
        final RandomAccessFile raf;
        if (_sessionDepth > 0) {
          _sessionRaf ??= await File(archivePath).open(mode: FileMode.read);
          raf = _sessionRaf!;
        } else {
          localRaf = await File(archivePath).open(mode: FileMode.read);
          raf = localRaf;
        }
        try {
          await raf.setPosition(entry.localHeaderOffset);
          final lfh = await _readFully(raf, 30);
          final lfhData = ByteData.sublistView(lfh);
          if (lfhData.getUint32(0, Endian.little) != _sigLocalHeader) {
            throw FormatException(
              'Invalid ZIP local file header for ${entry.rawName} at offset ${entry.localHeaderOffset}',
            );
          }
          final nameLen = lfhData.getUint16(26, Endian.little);
          final extraLen = lfhData.getUint16(28, Endian.little);
          final dataOffset = entry.localHeaderOffset + 30 + nameLen + extraLen;
          if (entry.compressedSize == 0) {
            return Uint8List(0);
          }
          await raf.setPosition(dataOffset);
          return _readFully(raf, entry.compressedSize);
        } finally {
          if (localRaf != null) {
            try {
              await localRaf.close();
            } catch (_) {}
          }
        }
      });
    } on FileSystemException {
      if (_closed) return null;
      rethrow;
    }

    if (compressed == null) return null;
    return _decompress(compressed, entry.compressionMethod, entry.rawName);
  }

  /// Convenience helper that decodes a UTF-8 text entry (e.g. XML / JSON / INI).
  Future<String?> readEntryText(String relPath) async {
    final bytes = await readEntryBytes(relPath);
    if (bytes == null) return null;
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// Streams ONLY the light core assets (~45–55 MB, ~700 files) from this
  /// `.chupack` into [dstPackDir], sorting by archive offset for sequential I/O
  /// and skipping files already extracted with matching byte length.
  Future<LightAssetExtractReport> extractLightAssetsTo(
    String dstPackDir, {
    bool overwriteExisting = false,
    void Function(int done, int total, String currentPath)? onProgress,
  }) async {
    final sw = Stopwatch()..start();
    assertSafeWritablePath(dstPackDir);
    final dstDir = Directory(dstPackDir);
    if (!await dstDir.exists()) {
      await dstDir.create(recursive: true);
    }

    final targets = _entries
        .where((e) => isLightAssetRelPath(e.relPath))
        .toList()
      ..sort((a, b) => a.localHeaderOffset.compareTo(b.localHeaderOffset));

    final createdDirs = <String>{p.normalize(dstDir.path)};
    int extracted = 0;
    int skipped = 0;
    int bytesWritten = 0;

    await withOpenSession(() async {
      for (int i = 0; i < targets.length; i++) {
        final entry = targets[i];
        final outPath = p.join(dstDir.path, p.joinAll(entry.relPath.split('/')));
        assertSafeWritablePath(outPath);

        final outFile = File(outPath);
        if (!overwriteExisting && await outFile.exists()) {
          try {
            if (await outFile.length() == entry.uncompressedSize) {
              skipped++;
              if (onProgress != null && (i % 32 == 0 || i == targets.length - 1)) {
                onProgress(i + 1, targets.length, entry.relPath);
              }
              continue;
            }
          } catch (_) {}
        }

        final bytes = await readZipEntryBytes(entry);
        if (bytes == null) continue;

        final parentPath = p.normalize(outFile.parent.path);
        if (createdDirs.add(parentPath)) {
          await outFile.parent.create(recursive: true);
        }
        await outFile.writeAsBytes(bytes, flush: false);
        extracted++;
        bytesWritten += bytes.length;

        if (onProgress != null && (i % 16 == 0 || i == targets.length - 1)) {
          onProgress(i + 1, targets.length, entry.relPath);
        }
      }
    });

    sw.stop();
    return LightAssetExtractReport(
      archivePath: archivePath,
      dstPackDir: dstPackDir,
      matchedEntries: targets.length,
      extractedFiles: extracted,
      skippedExistingFiles: skipped,
      bytesWritten: bytesWritten,
      elapsedMs: sw.elapsedMilliseconds,
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _closeSessionRaf();
  }

  Future<T> _synchronizedIo<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _ioChain = _ioChain.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  static Future<Uint8List> _readFully(RandomAccessFile raf, int length) async {
    if (length <= 0) return Uint8List(0);
    final out = Uint8List(length);
    int offset = 0;
    while (offset < length) {
      final n = await raf.readInto(out, offset, length);
      if (n <= 0) {
        throw FileSystemException(
          'Unexpected EOF reading ZIP archive (expected $length bytes, got $offset)',
        );
      }
      offset += n;
    }
    return out;
  }

  static Uint8List _decompress(Uint8List compressed, int method, String rawName) {
    if (method == _methodStore) {
      return compressed;
    }
    if (method == _methodDeflate) {
      final inflated = ZLibDecoder(raw: true).convert(compressed);
      return inflated is Uint8List ? inflated : Uint8List.fromList(inflated);
    }
    throw UnsupportedError(
      'Unsupported ZIP compression method $method for $rawName',
    );
  }
}
