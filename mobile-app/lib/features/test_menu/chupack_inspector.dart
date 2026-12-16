import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../pack_upgrade_manager.dart';

/// Parsed & validated manifest summary for a `.chupack` archive or unpacked pack dir.
class ChupackManifestSummary {
  const ChupackManifestSummary({
    required this.sourcePath,
    required this.isArchive,
    required this.isValid,
    required this.fileSizeBytes,
    required this.entryCount,
    required this.musicCount,
    required this.versionDisplay,
    required this.packKind,
    required this.hasPackManifest,
    required this.hasDataConf,
    required this.layerNames,
    required this.manifestFileCount,
    required this.missingManifestFiles,
    required this.sizeMismatchFiles,
    required this.forbiddenBinaries,
    required this.hasZipSlip,
    required this.errors,
    required this.warnings,
    this.manifestFormatVersion,
    this.generatedAtMs,
  });

  final String sourcePath;
  final bool isArchive;
  final bool isValid;
  final int fileSizeBytes;
  final int entryCount;
  final int musicCount;
  final String versionDisplay;
  final String packKind;
  final bool hasPackManifest;
  final bool hasDataConf;
  final List<String> layerNames;
  final int manifestFileCount;
  final List<String> missingManifestFiles;
  final List<String> sizeMismatchFiles;
  final List<String> forbiddenBinaries;
  final bool hasZipSlip;
  final List<String> errors;
  final List<String> warnings;
  final int? manifestFormatVersion;
  final int? generatedAtMs;

  String get fileName => p.basename(sourcePath);

  String get statusLabel => isValid ? 'VALID' : 'INVALID';
}

/// Pure-Dart `.chupack` archive & directory manifest inspector compatible with
/// both Account 1's Rust `chuni-packer` (`pack_manifest.json`) and clean-room
/// `data.conf` / `Music.xml` pack layouts.
class ChupackInspector {
  static const List<String> defaultSearchDirs = <String>[
    'E:/ChuniPort/dist',
    'E:/ChuniPort/RELEASE',
  ];

  static const Set<String> _forbiddenExtensions = <String>{
    '.exe',
    '.dll',
    '.asi',
    '.so',
    '.dylib',
    '.bat',
    '.cmd',
    '.ps1',
    '.sh',
    '.msi',
  };

  /// Scans candidate directories for `.chupack` files (non-recursive + 1 level).
  static List<String> discoverChupackCandidates({
    List<String>? searchDirs,
  }) {
    final dirs = searchDirs ?? defaultSearchDirs;
    final found = <String>[];
    final seen = <String>{};

    for (final dirPath in dirs) {
      if (dirPath.trim().isEmpty) continue;
      final dir = Directory(dirPath);
      if (!dir.existsSync()) continue;
      try {
        for (final entity in dir.listSync(followLinks: false)) {
          if (entity is File && entity.path.toLowerCase().endsWith('.chupack')) {
            final norm = p.normalize(entity.path);
            if (seen.add(norm.toLowerCase())) {
              found.add(norm);
            }
          }
        }
      } catch (_) {}
    }

    // Prioritize ChuniMate-Authentic-40Songs.chupack at the top if present.
    found.sort((a, b) {
      final aAuth = p.basename(a).toLowerCase().contains('authentic');
      final bAuth = p.basename(b).toLowerCase().contains('authentic');
      if (aAuth != bAuth) return aAuth ? -1 : 1;
      return a.compareTo(b);
    });
    return found;
  }

  /// Inspects a `.chupack` zip archive or unpacked pack directory for validity,
  /// manifest integrity, song count, zip-slip safety, and forbidden binaries.
  static Future<ChupackManifestSummary> inspect(String targetPath) async {
    final trimmed = targetPath.trim();
    if (trimmed.isEmpty) {
      return _errorSummary('', false, 'Pack path is empty');
    }

    final file = File(trimmed);
    final dir = Directory(trimmed);
    if (file.existsSync()) {
      return _inspectArchiveFile(file);
    }
    if (dir.existsSync()) {
      return _inspectUnpackedDirectory(dir);
    }
    return _errorSummary(trimmed, false, 'Pack path does not exist: $trimmed');
  }

  static Future<ChupackManifestSummary> _inspectArchiveFile(File file) async {
    final errors = <String>[];
    final warnings = <String>[];
    final forbidden = <String>[];
    bool hasZipSlip = false;

    final stat = await file.stat();
    InputFileStream? inputStream;
    final Archive archive;
    try {
      inputStream = InputFileStream(file.path);
      archive = ZipDecoder().decodeStream(inputStream);
    } catch (e) {
      await inputStream?.close();
      return ChupackManifestSummary(
        sourcePath: file.path,
        isArchive: true,
        isValid: false,
        fileSizeBytes: stat.size,
        entryCount: 0,
        musicCount: 0,
        versionDisplay: 'UNKNOWN',
        packKind: 'unknown',
        hasPackManifest: false,
        hasDataConf: false,
        layerNames: const [],
        manifestFileCount: 0,
        missingManifestFiles: const [],
        sizeMismatchFiles: const [],
        forbiddenBinaries: const [],
        hasZipSlip: false,
        errors: ['Failed to decode .chupack ZIP archive: $e'],
        warnings: const [],
      );
    }

    final fileSizesByRel = <String, int>{};
    Map<String, dynamic>? manifestJson;
    DataConfInfo? dataConfInfo;
    int detectedMusicXmlCount = 0;

    try {
      for (final entry in archive.files) {
        final rawName = entry.name.replaceAll('\\', '/');
        if (rawName.isEmpty) continue;
        if (rawName.startsWith('/') ||
            rawName.contains('../') ||
            rawName.endsWith('/..') ||
            rawName == '..') {
          hasZipSlip = true;
          errors.add('Unsafe zip-slip path detected: $rawName');
          continue;
        }
        if (!entry.isFile) continue;

        final cleanRel = rawName.startsWith('./') ? rawName.substring(2) : rawName;
        final lowerRel = cleanRel.toLowerCase();
        final baseName = p.basename(lowerRel);
        final ext = p.extension(lowerRel);

        // Streamed central-directory size avoids decompressing large media files into RAM.
        fileSizesByRel[cleanRel] = entry.size;

        if (_forbiddenExtensions.contains(ext)) {
          forbidden.add(cleanRel);
        }

        if (baseName == 'music.xml') {
          detectedMusicXmlCount++;
        } else if (baseName == 'pack_manifest.json' || baseName == 'manifest.json') {
          if (manifestJson == null || baseName == 'pack_manifest.json') {
            try {
              final contentBytes = entry.content as List<int>;
              fileSizesByRel[cleanRel] = contentBytes.length;
              final decoded = jsonDecode(utf8.decode(contentBytes));
              if (decoded is Map) {
                manifestJson = decoded.cast<String, dynamic>();
              } else {
                errors.add('$cleanRel root is not a JSON object');
              }
            } catch (e) {
              errors.add('Malformed $cleanRel: $e');
            }
          }
        } else if (baseName == 'data.conf' && dataConfInfo == null) {
          try {
            final contentBytes = entry.content as List<int>;
            fileSizesByRel[cleanRel] = contentBytes.length;
            dataConfInfo = DataConfParser.parse(
              utf8.decode(contentBytes, allowMalformed: true),
              sourcePath: cleanRel,
            );
          } catch (_) {}
        }
      }
    } finally {
      await inputStream.close();
    }

    return _finalizeSummary(
      sourcePath: file.path,
      isArchive: true,
      fileSizeBytes: stat.size,
      fileSizesByRel: fileSizesByRel,
      manifestJson: manifestJson,
      dataConfInfo: dataConfInfo,
      detectedMusicXmlCount: detectedMusicXmlCount,
      forbidden: forbidden,
      hasZipSlip: hasZipSlip,
      errors: errors,
      warnings: warnings,
    );
  }

  static Future<ChupackManifestSummary> _inspectUnpackedDirectory(
    Directory dir,
  ) async {
    final errors = <String>[];
    final warnings = <String>[];
    final forbidden = <String>[];
    final fileSizesByRel = <String, int>{};

    Map<String, dynamic>? manifestJson;
    DataConfInfo? dataConfInfo;
    int detectedMusicXmlCount = 0;
    int totalBytes = 0;

    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = p.relative(entity.path, from: dir.path).replaceAll('\\', '/');
      final lowerRel = rel.toLowerCase();
      final baseName = p.basename(lowerRel);
      final ext = p.extension(lowerRel);

      final len = await entity.length();
      totalBytes += len;
      fileSizesByRel[rel] = len;

      if (_forbiddenExtensions.contains(ext)) {
        forbidden.add(rel);
      }
      if (baseName == 'music.xml') {
        detectedMusicXmlCount++;
      } else if (baseName == 'pack_manifest.json' || baseName == 'manifest.json') {
        if (manifestJson == null || baseName == 'pack_manifest.json') {
          try {
            final decoded = jsonDecode(await entity.readAsString());
            if (decoded is Map) {
              manifestJson = decoded.cast<String, dynamic>();
            } else {
              errors.add('$rel root is not a JSON object');
            }
          } catch (e) {
            errors.add('Malformed $rel: $e');
          }
        }
      } else if (baseName == 'data.conf' && dataConfInfo == null) {
        try {
          dataConfInfo = DataConfParser.parse(
            await entity.readAsString(),
            sourcePath: rel,
          );
        } catch (_) {}
      }
    }

    return _finalizeSummary(
      sourcePath: dir.path,
      isArchive: false,
      fileSizeBytes: totalBytes,
      fileSizesByRel: fileSizesByRel,
      manifestJson: manifestJson,
      dataConfInfo: dataConfInfo,
      detectedMusicXmlCount: detectedMusicXmlCount,
      forbidden: forbidden,
      hasZipSlip: false,
      errors: errors,
      warnings: warnings,
    );
  }

  static ChupackManifestSummary _finalizeSummary({
    required String sourcePath,
    required bool isArchive,
    required int fileSizeBytes,
    required Map<String, int> fileSizesByRel,
    required Map<String, dynamic>? manifestJson,
    required DataConfInfo? dataConfInfo,
    required int detectedMusicXmlCount,
    required List<String> forbidden,
    required bool hasZipSlip,
    required List<String> errors,
    required List<String> warnings,
  }) {
    if (forbidden.isNotEmpty) {
      errors.add('Forbidden executable/native binary found: ${forbidden.join(', ')}');
    }

    String versionDisplay = dataConfInfo?.displayTitle ?? 'UNKNOWN';
    String packKind = 'content_pack';
    int? formatVersion;
    int? generatedAtMs;
    final layerNames = <String>[];
    int manifestFileCount = 0;
    final missingFiles = <String>[];
    final sizeMismatches = <String>[];
    int musicCount = detectedMusicXmlCount;

    if (manifestJson != null) {
      formatVersion = (manifestJson['format_version'] ?? manifestJson['formatVersion']) is num
          ? ((manifestJson['format_version'] ?? manifestJson['formatVersion']) as num).toInt()
          : null;
      generatedAtMs = (manifestJson['generated_at_ms'] ?? manifestJson['generatedAtMs']) is num
          ? ((manifestJson['generated_at_ms'] ?? manifestJson['generatedAtMs']) as num).toInt()
          : null;
      packKind = (manifestJson['pack_kind'] ?? manifestJson['packKind'] ?? 'full').toString();

      final effVer = manifestJson['effective_version'] ?? manifestJson['effectiveVersion'];
      if (effVer is Map) {
        final name = (effVer['name'] ?? 'CHUNITHM').toString();
        final maj = (effVer['major'] as num?)?.toInt() ?? 2;
        final min = (effVer['minor'] as num?)?.toInt() ?? 50;
        final rel = (effVer['release'] as num?)?.toInt() ?? 0;
        versionDisplay = '$name v$maj.${min.toString().padLeft(2, '0')}.$rel';
      } else if (manifestJson['version'] is String &&
          (manifestJson['version'] as String).trim().isNotEmpty) {
        versionDisplay = (manifestJson['version'] as String).trim();
      }

      final manifestSongs = manifestJson['music_count'] ?? manifestJson['songCount'];
      if (manifestSongs is num && manifestSongs.toInt() > musicCount) {
        musicCount = manifestSongs.toInt();
      }

      final rawLayers = manifestJson['layer_versions'] ?? manifestJson['layers'];
      if (rawLayers is Map) {
        layerNames.addAll(rawLayers.keys.map((k) => k.toString()));
      } else if (rawLayers is List) {
        layerNames.addAll(rawLayers.map((e) => e.toString()));
      }

      final rawFiles = manifestJson['files'];
      if (rawFiles is Map) {
        manifestFileCount = rawFiles.length;
        // Build case-insensitive lookup map for resilient path matching.
        final lowerLookup = <String, int>{
          for (final kv in fileSizesByRel.entries) kv.key.toLowerCase(): kv.value,
        };
        rawFiles.forEach((key, val) {
          final relPath = (val is Map && val['rel_path'] != null)
              ? val['rel_path'].toString().replaceAll('\\', '/')
              : key.toString().replaceAll('\\', '/');
          final actualSize =
              fileSizesByRel[relPath] ?? lowerLookup[relPath.toLowerCase()];
          if (actualSize == null) {
            missingFiles.add(relPath);
          } else if (val is Map && val['size'] is num) {
            final expectedSize = (val['size'] as num).toInt();
            if (expectedSize >= 0 && actualSize != expectedSize) {
              sizeMismatches.add('$relPath ($actualSize != $expectedSize)');
            }
          }
        });
      }
    } else if (dataConfInfo == null && detectedMusicXmlCount == 0) {
      errors.add('No pack_manifest.json, data.conf, or Music.xml found inside pack');
    } else {
      warnings.add('No pack_manifest.json present (legacy folder/archive layout)');
    }

    if (missingFiles.isNotEmpty) {
      errors.add('${missingFiles.length} file(s) listed in manifest are missing');
    }
    if (sizeMismatches.isNotEmpty) {
      errors.add('${sizeMismatches.length} file(s) failed manifest byte-size check');
    }

    if (fileSizesByRel.isEmpty) {
      errors.add('Pack contains zero files');
    }

    return ChupackManifestSummary(
      sourcePath: sourcePath,
      isArchive: isArchive,
      isValid: errors.isEmpty && !hasZipSlip && forbidden.isEmpty,
      fileSizeBytes: fileSizeBytes,
      entryCount: fileSizesByRel.length,
      musicCount: musicCount,
      versionDisplay: versionDisplay,
      packKind: packKind,
      hasPackManifest: manifestJson != null,
      hasDataConf: dataConfInfo != null,
      layerNames: layerNames,
      manifestFileCount: manifestFileCount,
      missingManifestFiles: missingFiles,
      sizeMismatchFiles: sizeMismatches,
      forbiddenBinaries: forbidden,
      hasZipSlip: hasZipSlip,
      errors: errors,
      warnings: warnings,
      manifestFormatVersion: formatVersion,
      generatedAtMs: generatedAtMs,
    );
  }

  static ChupackManifestSummary _errorSummary(
    String path,
    bool isArchive,
    String message,
  ) {
    return ChupackManifestSummary(
      sourcePath: path,
      isArchive: isArchive,
      isValid: false,
      fileSizeBytes: 0,
      entryCount: 0,
      musicCount: 0,
      versionDisplay: 'UNKNOWN',
      packKind: 'unknown',
      hasPackManifest: false,
      hasDataConf: false,
      layerNames: const [],
      manifestFileCount: 0,
      missingManifestFiles: const [],
      sizeMismatchFiles: const [],
      forbiddenBinaries: const [],
      hasZipSlip: false,
      errors: [message],
      warnings: const [],
    );
  }
}
