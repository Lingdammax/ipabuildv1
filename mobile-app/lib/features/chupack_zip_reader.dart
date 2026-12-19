import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'local_storage_service.dart';

/// Semantic overlay role & priority tier for a `.chupack` archive.
///
/// Ascending [tier] means lower priority -> higher priority (later layers
/// override earlier ones):
/// - Tier 0: [starter] (`starter` trial packs)
/// - Tier 1: [base] (`full` / `mobile_authentic` base libraries)
/// - Tier 2: [delta] (`delta` / `mobile_delta` incremental update packs)
/// - Tier 3: [custom] (user-pinned custom override packs)
enum ChupackRole {
  starter(0, 'STARTER'),
  base(1, 'BASE'),
  delta(2, 'DELTA'),
  custom(3, 'CUSTOM');

  const ChupackRole(this.tier, this.badgeLabel);

  final int tier;
  final String badgeLabel;

  static ChupackRole? tryParse(String? raw) {
    if (raw == null) return null;
    switch (raw.trim().toLowerCase()) {
      case 'starter':
        return ChupackRole.starter;
      case 'base':
        return ChupackRole.base;
      case 'delta':
        return ChupackRole.delta;
      case 'custom':
        return ChupackRole.custom;
      default:
        return null;
    }
  }
}

/// Parsed CHUNITHM semantic version tuple (`major.minor.release`).
class ChupackVersion implements Comparable<ChupackVersion> {
  const ChupackVersion({
    this.name = 'CHUNITHM',
    required this.major,
    required this.minor,
    required this.release,
  });

  final String name;
  final int major;
  final int minor;
  final int release;

  static const ChupackVersion zero = ChupackVersion(
    name: 'CHUNITHM',
    major: 0,
    minor: 0,
    release: 0,
  );

  bool get isNonZero => major > 0 || minor > 0 || release > 0;

  String get versionString =>
      '$major.${minor.toString().padLeft(2, '0')}.$release';

  String get displayTitle => '$name v$versionString';

  List<int> toTupleList() => <int>[major, minor, release];

  /// Formats as canonical CHUNITHM `data.conf` text.
  String toDataConfString() {
    final safeName = name.trim().isEmpty ? 'CHUNITHM' : name.trim();
    return '[Version]\n'
        'Name = $safeName\n'
        'VerMajor = $major\n'
        'VerMinor = $minor\n'
        'VerRelease = $release\n';
  }

  @override
  int compareTo(ChupackVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return release.compareTo(other.release);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChupackVersion &&
          major == other.major &&
          minor == other.minor &&
          release == other.release;

  @override
  int get hashCode => Object.hash(major, minor, release);

  @override
  String toString() => versionString;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'major': major,
        'minor': minor,
        'release': release,
      };

  static ChupackVersion? tryParse(Object? raw) {
    if (raw == null) return null;
    if (raw is ChupackVersion) return raw;
    if (raw is Map) {
      final maj = (raw['major'] ?? raw['verMajor'] ?? raw['ver_major']) as num?;
      final min = (raw['minor'] ?? raw['verMinor'] ?? raw['ver_minor']) as num?;
      final rel =
          (raw['release'] ?? raw['verRelease'] ?? raw['ver_release']) as num?;
      if (maj == null && min == null && rel == null) return null;
      final nameStr = (raw['name'] ?? 'CHUNITHM').toString().trim();
      return ChupackVersion(
        name: nameStr.isEmpty ? 'CHUNITHM' : nameStr,
        major: maj?.toInt() ?? 0,
        minor: min?.toInt() ?? 0,
        release: rel?.toInt() ?? 0,
      );
    }
    if (raw is List && raw.length >= 3) {
      final maj = raw[0] is num ? (raw[0] as num).toInt() : int.tryParse('${raw[0]}');
      final min = raw[1] is num ? (raw[1] as num).toInt() : int.tryParse('${raw[1]}');
      final rel = raw[2] is num ? (raw[2] as num).toInt() : int.tryParse('${raw[2]}');
      if (maj != null && min != null && rel != null) {
        return ChupackVersion(major: maj, minor: min, release: rel);
      }
    }
    if (raw is String) {
      final s = raw.trim();
      if (s.isEmpty) return null;
      final match = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(s);
      if (match != null) {
        final prefix = s.substring(0, match.start).replaceFirst(RegExp(r'[vV]\s*$'), '').trim();
        return ChupackVersion(
          name: prefix.isEmpty ? 'CHUNITHM' : prefix,
          major: int.parse(match.group(1)!),
          minor: int.parse(match.group(2)!),
          release: int.parse(match.group(3)!),
        );
      }
    }
    return null;
  }

  /// Parses plaintext `data.conf` (`[Version]` section).
  static ChupackVersion? parseDataConf(String content) {
    final trimmedBom = content.startsWith('\uFEFF') ? content.substring(1) : content;
    String name = 'CHUNITHM';
    int? major;
    int? minor;
    int? release;
    bool inVersion = false;
    bool seenAnySection = false;

    for (final rawLine in trimmedBom.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) continue;
      if (line.startsWith('[') && line.endsWith(']')) {
        seenAnySection = true;
        final sec = line.substring(1, line.length - 1).trim().toLowerCase();
        inVersion = sec == 'version';
        continue;
      }
      if (seenAnySection && !inVersion) continue;
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final key = line.substring(0, eq).trim().toLowerCase();
      final valRaw = line.substring(eq + 1).split('#').first.split(';').first.trim();
      final val = valRaw.replaceAll(RegExp(r'''^["']|["']$'''), '').trim();
      switch (key) {
        case 'name':
          if (val.isNotEmpty) name = val;
          break;
        case 'vermajor':
          major = int.tryParse(val) ?? major;
          break;
        case 'verminor':
          minor = int.tryParse(val) ?? minor;
          break;
        case 'verrelease':
          release = int.tryParse(val) ?? release;
          break;
      }
    }
    if (major == null && minor == null && release == null) return null;
    return ChupackVersion(
      name: name,
      major: major ?? 0,
      minor: minor ?? 0,
      release: release ?? 0,
    );
  }
}

/// Lightweight probed metadata for a `.chupack` archive used for deterministic
/// multi-pack sorting, missing-base detection, and pack-manager UI badges.
class ChupackPackMeta {
  const ChupackPackMeta({
    required this.archivePath,
    required this.fileName,
    required this.packKind,
    required this.effectiveVersion,
    this.previousVersion,
    required this.requiresBase,
    required this.generatedAtMs,
    required this.musicCount,
    this.addedSongs,
    this.updatedSongs,
    required this.fileSize,
    required this.mtimeMs,
    required this.role,
    this.customOrder,
  });

  final String archivePath;
  final String fileName;
  final String packKind;
  final ChupackVersion effectiveVersion;
  final ChupackVersion? previousVersion;
  final bool requiresBase;
  final int generatedAtMs;
  final int musicCount;
  final int? addedSongs;
  final int? updatedSongs;
  final int fileSize;
  final int mtimeMs;
  final ChupackRole role;
  final int? customOrder;

  int get tier => role.tier;
  bool get isStarter => role == ChupackRole.starter;
  bool get isBase => role == ChupackRole.base;
  bool get isDelta => role == ChupackRole.delta;
  bool get isCustom => role == ChupackRole.custom;

  /// True when filename indicates a curated trial subset (e.g. `40Songs`).
  bool get isTrialSubset {
    final lower = fileName.toLowerCase();
    return lower.contains('40songs') ||
        lower.contains('40_songs') ||
        lower.contains('40-songs');
  }

  /// True when this pack represents a full-library base pack (not starter or 40Songs subset).
  bool get isFullLibraryBase {
    if (role != ChupackRole.base || isTrialSubset) return false;
    final lower = fileName.toLowerCase();
    final kindLower = packKind.toLowerCase();
    return musicCount >= 500 ||
        lower.contains('fulllibrary') ||
        lower.contains('full_library') ||
        lower.contains('full-library') ||
        kindLower == 'mobile_authentic' ||
        kindLower == 'full';
  }

  /// True when this pack is verified (via manifest or large song count) to be
  /// a substantial full base library capable of replacing an already-mounted starter.
  bool get isVerifiedSubstantialBase {
    if (role != ChupackRole.base || isTrialSubset) return false;
    final kindLower = packKind.toLowerCase();
    return musicCount >= 500 ||
        kindLower == 'mobile_authentic' ||
        kindLower == 'full';
  }

  ChupackPackMeta copyWith({
    String? archivePath,
    ChupackRole? role,
    int? customOrder,
  }) {
    return ChupackPackMeta(
      archivePath: archivePath ?? this.archivePath,
      fileName: fileName,
      packKind: packKind,
      effectiveVersion: effectiveVersion,
      previousVersion: previousVersion,
      requiresBase: requiresBase,
      generatedAtMs: generatedAtMs,
      musicCount: musicCount,
      addedSongs: addedSongs,
      updatedSongs: updatedSongs,
      fileSize: fileSize,
      mtimeMs: mtimeMs,
      role: role ?? this.role,
      customOrder: customOrder ?? this.customOrder,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'archivePath': archivePath,
        'fileName': fileName,
        'packKind': packKind,
        'effectiveVersion': effectiveVersion.toJson(),
        if (previousVersion != null)
          'previousVersion': previousVersion!.toJson(),
        'requiresBase': requiresBase,
        'generatedAtMs': generatedAtMs,
        'musicCount': musicCount,
        if (addedSongs != null) 'addedSongs': addedSongs,
        if (updatedSongs != null) 'updatedSongs': updatedSongs,
        'fileSize': fileSize,
        'mtimeMs': mtimeMs,
        'role': role.name,
        if (customOrder != null) 'customOrder': customOrder,
      };

  factory ChupackPackMeta.fromJson(
    Map<String, dynamic> json, {
    String? archivePath,
  }) {
    final resolvedPath = archivePath ?? (json['archivePath'] ?? '').toString();
    final fileName = (json['fileName'] ?? p.basename(resolvedPath)).toString();
    final packKind = (json['packKind'] ?? 'unknown').toString();
    final effVer =
        ChupackVersion.tryParse(json['effectiveVersion']) ?? ChupackVersion.zero;
    final prevVer = ChupackVersion.tryParse(json['previousVersion']);
    final requiresBase = json['requiresBase'] == true;
    final role = ChupackRole.tryParse(json['role']?.toString()) ??
        inferChupackRole(
          packKind: packKind,
          fileName: fileName,
          requiresBase: requiresBase,
        );
    return ChupackPackMeta(
      archivePath: resolvedPath,
      fileName: fileName,
      packKind: packKind,
      effectiveVersion: effVer,
      previousVersion: prevVer,
      requiresBase: requiresBase,
      generatedAtMs: (json['generatedAtMs'] as num?)?.toInt() ?? 0,
      musicCount: (json['musicCount'] as num?)?.toInt() ?? 0,
      addedSongs: (json['addedSongs'] as num?)?.toInt(),
      updatedSongs: (json['updatedSongs'] as num?)?.toInt(),
      fileSize: (json['fileSize'] as num?)?.toInt() ?? 0,
      mtimeMs: (json['mtimeMs'] as num?)?.toInt() ?? 0,
      role: role,
      customOrder: (json['customOrder'] as num?)?.toInt(),
    );
  }
}

/// Infers semantic [ChupackRole] from `pack_kind`, `requires_base`, and filename.
ChupackRole inferChupackRole({
  required String packKind,
  required String fileName,
  bool requiresBase = false,
}) {
  final kind = packKind.trim().toLowerCase();
  final lowerName = fileName.trim().toLowerCase();

  if (kind == 'custom' || kind == 'override' || kind == 'user_custom') {
    return ChupackRole.custom;
  }
  if (kind == 'delta' || kind == 'mobile_delta' || kind == 'incremental') {
    return ChupackRole.delta;
  }
  if (kind == 'starter' || kind == 'mobile_starter') {
    return ChupackRole.starter;
  }
  if (requiresBase) {
    return ChupackRole.delta;
  }
  if (lowerName.contains('starter')) {
    return ChupackRole.starter;
  }
  if (kind == 'full' || kind == 'mobile_authentic' || kind == 'base') {
    return ChupackRole.base;
  }
  if (lowerName.contains('custom') || lowerName.contains('override')) {
    return ChupackRole.custom;
  }
  if (lowerName.contains('delta')) {
    return ChupackRole.delta;
  }
  return ChupackRole.base;
}

const String _packMetaCacheFileName = '.pack_meta_cache.json';
const int _packMetaCacheSchemaVersion = 1;
const int _maxPackMetaCacheEntries = 256;

final Map<String, ChupackPackMeta> _memPackMetaCache =
    <String, ChupackPackMeta>{};

/// Clears the in-process memory cache used by [readPackMeta] (mainly for tests).
void clearPackMetaMemoryCache() {
  _memPackMetaCache.clear();
}

String _packMetaCacheKey(String fileName, int fileSize, int mtimeMs) =>
    '${fileName.toLowerCase()}|$fileSize|$mtimeMs';

Map<String, dynamic> _readDiskPackMetaCacheEntries(File cacheFile) {
  if (!cacheFile.existsSync()) return <String, dynamic>{};
  try {
    final decoded = jsonDecode(cacheFile.readAsStringSync());
    if (decoded is Map) {
      final entries = decoded['entries'];
      if (entries is Map) {
        return entries.cast<String, dynamic>();
      }
    }
  } catch (_) {}
  return <String, dynamic>{};
}

Future<void> _writeDiskPackMetaCacheEntry(
  File cacheFile,
  String cacheKey,
  ChupackPackMeta meta,
) async {
  try {
    assertSafeWritablePath(cacheFile.path);
    if (!cacheFile.parent.existsSync()) {
      await cacheFile.parent.create(recursive: true);
    }
    final entries = _readDiskPackMetaCacheEntries(cacheFile);
    entries[cacheKey] = meta.toJson();
    if (entries.length > _maxPackMetaCacheEntries) {
      final keysToRemove =
          entries.keys.take(entries.length - _maxPackMetaCacheEntries).toList();
      for (final k in keysToRemove) {
        entries.remove(k);
      }
    }
    final payload = <String, dynamic>{
      'schemaVersion': _packMetaCacheSchemaVersion,
      'entries': entries,
    };
    await cacheFile.writeAsString(jsonEncode(payload), flush: true);
  } catch (_) {
    // Non-fatal: cache write failure must never break probing/mounting.
  }
}

/// Fast metadata probe for a `.chupack` archive.
///
/// 1. Checks in-memory cache and `<cacheDir>/.pack_meta_cache.json` keyed by
///    `(fileName, size, mtimeMs)` (surviving iOS container UUID path rotation!).
/// 2. On cache miss, opens the ZIP Central Directory and reads `<1 KB`
///    `pack_header.json` first.
/// 3. Falls back to `data.conf` + lightweight header extraction from
///    `pack_manifest.json` (stopping before the large `"files"` map so an
///    11.5 MB manifest never triggers full decompression or 45k-entry parsing).
Future<ChupackPackMeta> readPackMeta(
  File file, {
  Directory? cacheDir,
}) async {
  final archivePath = file.path;
  final fileName = p.basename(archivePath);
  int fileSize = 0;
  int mtimeMs = 0;
  try {
    final stat = await file.stat();
    fileSize = stat.size;
    mtimeMs = stat.modified.millisecondsSinceEpoch;
  } catch (_) {}

  final cacheKey = _packMetaCacheKey(fileName, fileSize, mtimeMs);

  // 1a. In-memory cache hit.
  final memHit = _memPackMetaCache[cacheKey];
  if (memHit != null) {
    return memHit.archivePath == archivePath
        ? memHit
        : memHit.copyWith(archivePath: archivePath);
  }

  // 1b. Disk cache hit (`packs/.pack_meta_cache.json`).
  final File? diskCacheFile = cacheDir != null
      ? File(p.join(cacheDir.path, _packMetaCacheFileName))
      : null;
  if (diskCacheFile != null && diskCacheFile.existsSync()) {
    final entries = _readDiskPackMetaCacheEntries(diskCacheFile);
    final rawEntry = entries[cacheKey];
    if (rawEntry is Map) {
      try {
        final cached = ChupackPackMeta.fromJson(
          rawEntry.cast<String, dynamic>(),
          archivePath: archivePath,
        );
        _memPackMetaCache[cacheKey] = cached;
        return cached;
      } catch (_) {}
    }
  }

  // 2. Cold probe via ChupackZipReader (Central Directory + lightweight header).
  String packKind = 'unknown';
  ChupackVersion? effectiveVersion;
  ChupackVersion? previousVersion;
  bool? explicitRequiresBase;
  int generatedAtMs = 0;
  int musicCount = 0;
  int? addedSongs;
  int? updatedSongs;

  ChupackZipReader? reader;
  try {
    reader = await ChupackZipReader.open(archivePath);
    await reader.withOpenSession(() async {
      Map<String, dynamic>? headerJson;

      // Fast path A: `<1-2 KB` `pack_header.json`.
      final headerEntry = reader!.lookupEntry('pack_header.json');
      if (headerEntry != null && headerEntry.uncompressedSize <= 256 * 1024) {
        try {
          final text = await reader.readEntryText('pack_header.json');
          if (text != null && text.trim().isNotEmpty) {
            final decoded = jsonDecode(text);
            if (decoded is Map) {
              headerJson = decoded.cast<String, dynamic>();
            }
          }
        } catch (_) {}
      }

      // Fallback path B: `data.conf` + lightweight header slice of `pack_manifest.json`.
      if (headerJson == null) {
        final manifestEntry = reader.lookupEntry('pack_manifest.json');
        if (manifestEntry != null) {
          try {
            if (manifestEntry.uncompressedSize <= 256 * 1024) {
              final text = await reader.readEntryText('pack_manifest.json');
              if (text != null && text.trim().isNotEmpty) {
                final decoded = jsonDecode(text);
                if (decoded is Map) {
                  headerJson = decoded.cast<String, dynamic>();
                }
              }
            } else {
              // Huge manifest (e.g. 11.5 MB FullLibrary): inflate only prefix
              // up to top-level `"files"` key and decode header object only.
              final prefixBytes = await reader.readEntryPrefixBytes(
                manifestEntry,
                maxUncompressedBytes: 196 * 1024,
                stopBeforeKey: '"files"',
              );
              if (prefixBytes != null && prefixBytes.isNotEmpty) {
                final prefixText = utf8.decode(prefixBytes, allowMalformed: true);
                headerJson = _decodeManifestHeaderPrefix(prefixText);
              }
            }
          } catch (_) {}
        }
      }

      if (headerJson != null) {
        final header = headerJson;
        final rawKind =
            (header['pack_kind'] ?? header['packKind'])?.toString().trim();
        if (rawKind != null && rawKind.isNotEmpty) {
          packKind = rawKind;
        }
        effectiveVersion = ChupackVersion.tryParse(
          header['effective_version'] ?? header['effectiveVersion'],
        );
        previousVersion = ChupackVersion.tryParse(
          header['previous_version'] ?? header['previousVersion'],
        );
        final rawReqBase = header['requires_base'] ?? header['requiresBase'];
        if (rawReqBase is bool) {
          explicitRequiresBase = rawReqBase;
        }
        generatedAtMs = ((header['generated_at_ms'] ??
                    header['generatedAtMs'] ??
                    0) as num)
            .toInt();
        musicCount = ((header['music_count'] ??
                    header['musicCount'] ??
                    0) as num)
            .toInt();
        final counts = header['asset_counts'] ?? header['assetCounts'];
        if (counts is Map) {
          final added = counts['added_songs'] ?? counts['addedSongs'];
          final updated = counts['updated_songs'] ?? counts['updatedSongs'];
          if (added is num) addedSongs = added.toInt();
          if (updated is num) updatedSongs = updated.toInt();
          if (musicCount <= 0 && counts['songs'] is num) {
            musicCount = (counts['songs'] as num).toInt();
          }
        }
      }

      // Always fall back to `data.conf` when effectiveVersion is missing or zero.
      if (effectiveVersion == null || !effectiveVersion!.isNonZero) {
        final confText = await reader.readEntryText('data.conf');
        if (confText != null) {
          effectiveVersion = ChupackVersion.parseDataConf(confText);
        }
      }

      // Fall back to Central Directory Music.xml count (0 extra disk I/O).
      if (musicCount <= 0) {
        musicCount = reader
            .listEntriesWithPrefix('music', suffix: '/music.xml')
            .length;
      }
    });
  } catch (_) {
    // Gracefully infer from filename if file is unreadable or a test stub.
  } finally {
    await reader?.close();
  }

  final role = inferChupackRole(
    packKind: packKind,
    fileName: fileName,
    requiresBase: explicitRequiresBase ?? false,
  );
  final requiresBase = explicitRequiresBase ?? (role == ChupackRole.delta);

  final meta = ChupackPackMeta(
    archivePath: archivePath,
    fileName: fileName,
    packKind: packKind,
    effectiveVersion: effectiveVersion ?? ChupackVersion.zero,
    previousVersion: previousVersion,
    requiresBase: requiresBase,
    generatedAtMs: generatedAtMs,
    musicCount: musicCount,
    addedSongs: addedSongs,
    updatedSongs: updatedSongs,
    fileSize: fileSize,
    mtimeMs: mtimeMs,
    role: role,
  );

  _memPackMetaCache[cacheKey] = meta;
  if (diskCacheFile != null && fileSize > 0) {
    await _writeDiskPackMetaCacheEntry(diskCacheFile, cacheKey, meta);
  }
  return meta;
}

/// Extracts top-level JSON header fields from a truncated `pack_manifest.json`
/// prefix by slicing immediately before the depth-1 `"files"` key and closing
/// the JSON object cleanly without parsing tens of thousands of file entries.
Map<String, dynamic>? _decodeManifestHeaderPrefix(String prefixText) {
  final trimmed = prefixText.trimLeft();
  if (!trimmed.startsWith('{')) return null;

  int depth = 0;
  bool inString = false;
  bool escaped = false;
  int? filesKeyIndex;

  for (int i = 0; i < trimmed.length; i++) {
    final code = trimmed.codeUnitAt(i);
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (code == 0x5C) {
        // '\'
        escaped = true;
      } else if (code == 0x22) {
        // '"'
        inString = false;
      }
      continue;
    }

    if (code == 0x22) {
      // Check if we are at root object depth (1) and starting `"files"` key.
      if (depth == 1 &&
          i + 7 <= trimmed.length &&
          trimmed.startsWith('"files"', i)) {
        // Verify next non-whitespace char is ':'.
        int j = i + 7;
        while (j < trimmed.length &&
            (trimmed.codeUnitAt(j) == 0x20 ||
                trimmed.codeUnitAt(j) == 0x09 ||
                trimmed.codeUnitAt(j) == 0x0A ||
                trimmed.codeUnitAt(j) == 0x0D)) {
          j++;
        }
        if (j < trimmed.length && trimmed.codeUnitAt(j) == 0x3A) {
          filesKeyIndex = i;
          break;
        }
      }
      inString = true;
    } else if (code == 0x7B) {
      // '{'
      depth++;
    } else if (code == 0x7D) {
      // '}'
      depth--;
      if (depth == 0) {
        // Entire JSON object already fit in prefix!
        try {
          final decoded = jsonDecode(trimmed.substring(0, i + 1));
          if (decoded is Map) return decoded.cast<String, dynamic>();
        } catch (_) {}
        return null;
      }
    }
  }

  if (filesKeyIndex != null) {
    var head = trimmed.substring(0, filesKeyIndex).trimRight();
    if (head.endsWith(',')) {
      head = head.substring(0, head.length - 1).trimRight();
    }
    try {
      final decoded = jsonDecode('$head}');
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {}
  }

  // Secondary regex fallback if `"files"` was not reached inside the prefix.
  final fallback = <String, dynamic>{};
  final kindMatch =
      RegExp(r'"pack_kind"\s*:\s*"([^"]+)"').firstMatch(trimmed);
  if (kindMatch != null) fallback['pack_kind'] = kindMatch.group(1);
  final reqBaseMatch =
      RegExp(r'"requires_base"\s*:\s*(true|false)').firstMatch(trimmed);
  if (reqBaseMatch != null) {
    fallback['requires_base'] = reqBaseMatch.group(1) == 'true';
  }
  final genMatch =
      RegExp(r'"generated_at_ms"\s*:\s*(\d+)').firstMatch(trimmed);
  if (genMatch != null) {
    fallback['generated_at_ms'] = int.tryParse(genMatch.group(1)!) ?? 0;
  }
  final musicMatch =
      RegExp(r'"music_count"\s*:\s*(\d+)').firstMatch(trimmed);
  if (musicMatch != null) {
    fallback['music_count'] = int.tryParse(musicMatch.group(1)!) ?? 0;
  }
  final effMatch = RegExp(
    r'"effective_version"\s*:\s*\{([^}]*)\}',
    dotAll: true,
  ).firstMatch(trimmed);
  if (effMatch != null) {
    try {
      fallback['effective_version'] = jsonDecode('{${effMatch.group(1)}}');
    } catch (_) {}
  }
  final prevMatch = RegExp(
    r'"previous_version"\s*:\s*\{([^}]*)\}',
    dotAll: true,
  ).firstMatch(trimmed);
  if (prevMatch != null) {
    try {
      fallback['previous_version'] = jsonDecode('{${prevMatch.group(1)}}');
    } catch (_) {}
  }
  return fallback.isEmpty ? null : fallback;
}

/// Case-insensitive natural filename comparator (numeric runs compared as integers,
/// so `A70` < `A112` and `delta-2` < `delta-10`).
int compareNaturalFileName(String a, String b) {
  final la = a.toLowerCase();
  final lb = b.toLowerCase();
  int ia = 0;
  int ib = 0;

  bool isDigit(int code) => code >= 0x30 && code <= 0x39;

  while (ia < la.length && ib < lb.length) {
    final ca = la.codeUnitAt(ia);
    final cb = lb.codeUnitAt(ib);
    if (isDigit(ca) && isDigit(cb)) {
      int ja = ia;
      while (ja < la.length && isDigit(la.codeUnitAt(ja))) {
        ja++;
      }
      int jb = ib;
      while (jb < lb.length && isDigit(lb.codeUnitAt(jb))) {
        jb++;
      }
      final numA = BigInt.parse(la.substring(ia, ja));
      final numB = BigInt.parse(lb.substring(ib, jb));
      final numCmp = numA.compareTo(numB);
      if (numCmp != 0) return numCmp;
      // Tie-break different zero-padding deterministically (`01` vs `1`).
      final lenCmp = (ja - ia).compareTo(jb - ib);
      if (lenCmp != 0) return lenCmp;
      ia = ja;
      ib = jb;
    } else {
      if (ca != cb) return ca.compareTo(cb);
      ia++;
      ib++;
    }
  }
  return la.length.compareTo(lb.length);
}

/// Global deterministic multi-pack comparator (ascending = lowest priority ->
/// highest priority; later layers override earlier ones):
/// - Tier 0: `starter`
/// - Tier 1: `base` (`full` / `mobile_authentic`) — `effectiveVersion` asc,
///   `musicCount` asc, `fileSize` asc, `generatedAtMs` asc, natural `fileName` asc
/// - Tier 2: `delta` (`delta` / `mobile_delta`) — `effectiveVersion` asc,
///   `previousVersion` asc, `generatedAtMs` asc, natural `fileName` asc
/// - Tier 3: `custom` — preserves manual `customOrder` when provided, else
///   natural `fileName` asc
int compareChupackMeta(ChupackPackMeta a, ChupackPackMeta b) {
  final tierCmp = a.tier.compareTo(b.tier);
  if (tierCmp != 0) return tierCmp;

  switch (a.role) {
    case ChupackRole.starter:
      final verCmp = a.effectiveVersion.compareTo(b.effectiveVersion);
      if (verCmp != 0) return verCmp;
      final cntCmp = a.musicCount.compareTo(b.musicCount);
      if (cntCmp != 0) return cntCmp;
      final sizeCmp = a.fileSize.compareTo(b.fileSize);
      if (sizeCmp != 0) return sizeCmp;
      return compareNaturalFileName(a.fileName, b.fileName);

    case ChupackRole.base:
      final verCmp = a.effectiveVersion.compareTo(b.effectiveVersion);
      if (verCmp != 0) return verCmp;
      final cntCmp = a.musicCount.compareTo(b.musicCount);
      if (cntCmp != 0) return cntCmp;
      final sizeCmp = a.fileSize.compareTo(b.fileSize);
      if (sizeCmp != 0) return sizeCmp;
      final genCmp = a.generatedAtMs.compareTo(b.generatedAtMs);
      if (genCmp != 0) return genCmp;
      return compareNaturalFileName(a.fileName, b.fileName);

    case ChupackRole.delta:
      final verCmp = a.effectiveVersion.compareTo(b.effectiveVersion);
      if (verCmp != 0) return verCmp;
      final prevA = a.previousVersion ?? ChupackVersion.zero;
      final prevB = b.previousVersion ?? ChupackVersion.zero;
      final prevCmp = prevA.compareTo(prevB);
      if (prevCmp != 0) return prevCmp;
      final genCmp = a.generatedAtMs.compareTo(b.generatedAtMs);
      if (genCmp != 0) return genCmp;
      return compareNaturalFileName(a.fileName, b.fileName);

    case ChupackRole.custom:
      if (a.customOrder != null && b.customOrder != null) {
        final ordCmp = a.customOrder!.compareTo(b.customOrder!);
        if (ordCmp != 0) return ordCmp;
      }
      return compareNaturalFileName(a.fileName, b.fileName);
  }
}

/// Probes and sorts [files] into ascending deterministic overlay priority
/// (`Starter < Base < Delta1 < Delta2 < Custom`), returning their [ChupackPackMeta].
Future<List<ChupackPackMeta>> probeAndSortChupacks(
  List<File> files, {
  Directory? cacheDir,
}) async {
  if (files.isEmpty) return const <ChupackPackMeta>[];
  final probed = <ChupackPackMeta>[];
  for (int i = 0; i < files.length; i++) {
    final meta = await readPackMeta(files[i], cacheDir: cacheDir);
    probed.add(
      meta.role == ChupackRole.custom ? meta.copyWith(customOrder: i) : meta,
    );
  }
  probed.sort(compareChupackMeta);
  return probed;
}

/// Probes and returns [files] sorted in ascending deterministic overlay priority
/// (`Starter < Base < Delta1 < Delta2 < Custom`).
Future<List<File>> sortChupackFiles(
  List<File> files, {
  Directory? cacheDir,
}) async {
  if (files.length <= 1) return List<File>.from(files);
  final sortedMeta = await probeAndSortChupacks(files, cacheDir: cacheDir);
  return sortedMeta.map((m) => File(m.archivePath)).toList();
}

/// Deduplicates (by normalized lowercased path) and sorts `.chupack` file paths
/// in ascending deterministic overlay priority (`Base < Delta1 < Delta2`).
Future<List<String>> sortChupackPaths(
  List<String> paths, {
  Directory? cacheDir,
}) async {
  final uniqueFiles = <File>[];
  final seen = <String>{};
  for (final raw in paths) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    final norm = p.normalize(trimmed).toLowerCase();
    if (seen.add(norm)) {
      uniqueFiles.add(File(trimmed));
    }
  }
  if (uniqueFiles.length <= 1) {
    return uniqueFiles.map((f) => f.path).toList();
  }
  final sortedMeta = await probeAndSortChupacks(uniqueFiles, cacheDir: cacheDir);
  return sortedMeta.map((m) => m.archivePath).toList();
}

/// Reads lowercased `.chupack` basenames marked uninstalled (without deleting
/// the archive file) in `<packDir>/.light_mount_state.json` so directory scans
/// do not silently re-mount an explicitly uninstalled delta pack.
Set<String> readDisabledPackFileNames(String? packDir) {
  if (packDir == null || packDir.trim().isEmpty) return const <String>{};
  final stateFile = File(p.join(packDir.trim(), '.light_mount_state.json'));
  if (!stateFile.existsSync()) return const <String>{};
  try {
    final decoded = jsonDecode(stateFile.readAsStringSync());
    if (decoded is Map && decoded['disabledPacks'] is List) {
      return (decoded['disabledPacks'] as List)
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toSet();
    }
  } catch (_) {}
  return const <String>{};
}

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
        lower == 'pack_header.json' ||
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

  /// Streams only the leading uncompressed bytes (up to [maxUncompressedBytes],
  /// optionally stopping early once UTF-8 [stopBeforeKey] is seen) of [entry]
  /// so giant `pack_manifest.json` files (11.5 MB+) never require full decode.
  Future<Uint8List?> readEntryPrefixBytes(
    ChupackZipEntry entry, {
    int maxUncompressedBytes = 196 * 1024,
    String? stopBeforeKey,
  }) async {
    if (_closed) return null;
    if (entry.uncompressedSize <= maxUncompressedBytes) {
      return readZipEntryBytes(entry);
    }

    if (entry.compressionMethod == _methodStore) {
      final toRead = entry.compressedSize < maxUncompressedBytes
          ? entry.compressedSize
          : maxUncompressedBytes;
      return _synchronizedIo<Uint8List?>(() async {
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
          await raf.setPosition(dataOffset);
          return _readFully(raf, toRead);
        } finally {
          if (localRaf != null) {
            try {
              await localRaf.close();
            } catch (_) {}
          }
        }
      });
    }

    if (entry.compressionMethod != _methodDeflate) {
      return readZipEntryBytes(entry);
    }

    return _synchronizedIo<Uint8List?>(() async {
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
        await raf.setPosition(dataOffset);

        final builder = BytesBuilder(copy: false);
        final chunkSink = _BoundedBytesSink(
          builder: builder,
          maxBytes: maxUncompressedBytes,
        );
        final inflateSink =
            ZLibDecoder(raw: true).startChunkedConversion(chunkSink);

        int remaining = entry.compressedSize;
        const int chunkSize = 32 * 1024;
        final keyBytes =
            stopBeforeKey != null ? utf8.encode(stopBeforeKey) : null;
        bool reachedLimit = false;

        try {
          while (remaining > 0 && !reachedLimit) {
            final n = remaining < chunkSize ? remaining : chunkSize;
            final compressedChunk = await _readFully(raf, n);
            remaining -= n;
            inflateSink.add(compressedChunk);
            if (builder.length >= maxUncompressedBytes) {
              reachedLimit = true;
              break;
            }
            if (keyBytes != null && builder.length >= keyBytes.length) {
              final current = builder.toBytes();
              if (_containsSubsequence(current, keyBytes)) {
                return current;
              }
            }
          }
          if (!reachedLimit) {
            try {
              inflateSink.close();
            } catch (_) {}
          }
        } catch (_) {
          // Return whatever decoded prefix was already produced before any
          // early termination error.
        }
        return builder.takeBytes();
      } finally {
        if (localRaf != null) {
          try {
            await localRaf.close();
          } catch (_) {}
        }
      }
    });
  }

  static bool _containsSubsequence(Uint8List haystack, List<int> needle) {
    if (needle.isEmpty || haystack.length < needle.length) return false;
    final limit = haystack.length - needle.length;
    final first = needle[0];
    for (int i = 0; i <= limit; i++) {
      if (haystack[i] != first) continue;
      bool match = true;
      for (int j = 1; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (match) return true;
    }
    return false;
  }

  /// Streams ONLY the light core assets (~45–55 MB, ~700 files) from this
  /// `.chupack` into [dstPackDir], sorting by archive offset for sequential I/O
  /// and skipping files already extracted with matching byte length.
  ///
  /// When [excludeDataConf] is `true`, `data.conf` is skipped so callers
  /// mounting a multi-pack stack can synthesize `packs/data.conf` once from
  /// the highest effective version across all mounted packs.
  Future<LightAssetExtractReport> extractLightAssetsTo(
    String dstPackDir, {
    bool overwriteExisting = false,
    bool excludeDataConf = false,
    void Function(int done, int total, String currentPath)? onProgress,
  }) async {
    final sw = Stopwatch()..start();
    assertSafeWritablePath(dstPackDir);
    final dstDir = Directory(dstPackDir);
    if (!await dstDir.exists()) {
      await dstDir.create(recursive: true);
    }

    final targets = _entries
        .where(
          (e) =>
              isLightAssetRelPath(e.relPath) &&
              (!excludeDataConf || e.relPath.toLowerCase() != 'data.conf'),
        )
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

class _BoundedBytesSink implements Sink<List<int>> {
  _BoundedBytesSink({
    required this.builder,
    required this.maxBytes,
  });

  final BytesBuilder builder;
  final int maxBytes;

  @override
  void add(List<int> data) {
    final remaining = maxBytes - builder.length;
    if (remaining <= 0 || data.isEmpty) return;
    if (data.length <= remaining) {
      builder.add(data);
    } else {
      builder.add(data.sublist(0, remaining));
    }
  }

  @override
  void close() {}
}
