import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core_types/core_types.dart';
import 'chupack_zip_reader.dart';
import 'local_storage_service.dart';

/// Parsed metadata from a plaintext `data.conf` file (`[Version]`).
class DataConfInfo {
  const DataConfInfo({
    required this.name,
    required this.verMajor,
    required this.verMinor,
    required this.verRelease,
    this.sourcePath = '',
  });

  final String name;
  final int verMajor;
  final int verMinor;
  final int verRelease;
  final String sourcePath;

  String get versionString =>
      '$verMajor.${verMinor.toString().padLeft(2, '0')}.$verRelease';

  String get displayTitle => '$name v$versionString';
}

/// Pure plaintext `data.conf` parser for previewing A000 / option/Axxx directories.
class DataConfParser {
  static DataConfInfo parse(String content, {String sourcePath = ''}) {
    String name = 'CHUNITHM';
    int major = 2;
    int minor = 0;
    int release = 0;

    String currentSection = '';
    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) continue;
      if (line.startsWith('[') && line.endsWith(']')) {
        currentSection = line.substring(1, line.length - 1).trim().toLowerCase();
        continue;
      }
      if (currentSection != 'version') continue;
      final eqIdx = line.indexOf('=');
      if (eqIdx <= 0) continue;
      final key = line.substring(0, eqIdx).trim().toLowerCase();
      final value = line.substring(eqIdx + 1).trim();
      if (key == 'name' && value.isNotEmpty) {
        name = value;
      } else if (key == 'vermajor') {
        major = int.tryParse(value) ?? major;
      } else if (key == 'verminor') {
        minor = int.tryParse(value) ?? minor;
      } else if (key == 'verrelease') {
        release = int.tryParse(value) ?? release;
      }
    }

    return DataConfInfo(
      name: name,
      verMajor: major,
      verMinor: minor,
      verRelease: release,
      sourcePath: sourcePath,
    );
  }

  /// Inspects a directory (or `data.conf` file directly) to extract version info.
  static Future<DataConfInfo?> inspectDirectory(String targetPath) async {
    final trimmed = targetPath.trim();
    if (trimmed.isEmpty) return null;

    final candidates = <String>[
      if (trimmed.toLowerCase().endsWith('data.conf')) trimmed,
      p.join(trimmed, 'data.conf'),
      p.join(trimmed, 'data', 'A000', 'data.conf'),
      p.join(trimmed, 'A000', 'data.conf'),
    ];

    for (final candidate in candidates) {
      final file = File(candidate);
      if (file.existsSync()) {
        try {
          final content = await file.readAsString();
          return parse(content, sourcePath: file.path);
        } catch (_) {
          return null;
        }
      }
    }
    return null;
  }
}

/// Real-time progress snapshot during `.chupack` import or VFS upgrade.
class PackImportProgress {
  const PackImportProgress({
    required this.stage,
    required this.percent,
    required this.message,
    this.processedFiles = 0,
    this.totalFiles = 0,
  });

  final String stage;
  final double percent;
  final String message;
  final int processedFiles;
  final int totalFiles;

  static const idle = PackImportProgress(
    stage: 'idle',
    percent: 0.0,
    message: '',
  );

  factory PackImportProgress.fromJson(Map<String, dynamic> j) {
    final rawPercent = ((j['percent'] ?? j['progress'] ?? 0.0) as num).toDouble();
    final normalized = rawPercent > 1.0 ? (rawPercent / 100.0) : rawPercent;
    final stage = (j['stage'] ?? 'importing').toString();
    final processed = ((j['processedFiles'] ??
                j['processed_files'] ??
                j['extractedFiles'] ??
                j['extracted_files'] ??
                0) as num)
        .toInt();
    final total = ((j['totalFiles'] ?? j['total_files'] ?? 0) as num).toInt();

    var message = (j['message'] ?? '').toString().trim();
    if (message.isEmpty) {
      final err = j['error']?.toString().trim();
      final currentFile = j['current_file']?.toString().trim();
      if (err != null && err.isNotEmpty) {
        message = err;
      } else if (currentFile != null && currentFile.isNotEmpty) {
        message = '$stage: $currentFile';
      } else if (total > 0) {
        message = '$stage ($processed/$total files)';
      } else {
        message = stage;
      }
    }

    return PackImportProgress(
      stage: stage,
      percent: normalized.clamp(0.0, 1.0),
      message: message,
      processedFiles: processed,
      totalFiles: total,
    );
  }
}

/// Before/after diff produced by a VFS mount update or `.chupack` incremental upgrade.
class PackUpgradeDiff {
  const PackUpgradeDiff({
    required this.sourcePath,
    required this.beforeVersion,
    required this.afterVersion,
    required this.beforeSongCount,
    required this.afterSongCount,
    required this.beforeLayerCount,
    required this.afterLayerCount,
    required this.addedSongIds,
    required this.newLayers,
    required this.validationPassed,
    required this.validationMessage,
    required this.completedAtIso,
  });

  final String sourcePath;
  final String beforeVersion;
  final String afterVersion;
  final int beforeSongCount;
  final int afterSongCount;
  final int beforeLayerCount;
  final int afterLayerCount;
  final List<int> addedSongIds;
  final List<VfsLayerInfo> newLayers;
  final bool validationPassed;
  final String validationMessage;
  final String completedAtIso;

  int get songDelta => afterSongCount - beforeSongCount;
  bool get versionChanged => beforeVersion != afterVersion;
}

/// Manages layered VFS directories (`A000`, `option/A001..A999`, `.chupack`),
/// displays `data.conf` major version & engine backend status, and performs
/// seamless `.chupack` incremental upgrades with live progress, validation,
/// before/after version+song diffs, and VFS hot-reload.
class PackUpgradeManager extends ChangeNotifier {
  PackUpgradeManager({
    required this.bridge,
    required this.storage,
  }) {
    _versionInfo = bridge.versionInfo;
  }

  static const String defaultBundledStarterPackAsset =
      'assets/starter_pack/ChuniMate-Starter-6Songs.chupack';
  static const String _starterPackMarkerFileName =
      '.starter_pack_installed.json';
  static const String _externalPackMarkerFileName =
      '.auto_imported_packs.json';
  static const String _lightMountStateFileName =
      '.light_mount_state.json';

  /// Archives at or above this size (128 MiB) automatically use zero-copy mount
  /// in [importOrUpgradePack] on all platforms to avoid multi-GB full extraction.
  static const int zeroCopyAutoThresholdBytes = 128 * 1024 * 1024;

  /// Returns all existing `.chupack` file paths currently registered in
  /// [mountConfig.extraLayers] or mounted in [versionInfo.layers], ordered
  /// from lowest to highest priority.
  List<String> get activeMountedChupackPaths {
    final out = <String>[];
    final seen = <String>{};

    void addIfExists(String rawPath) {
      final trimmed = rawPath.trim();
      if (trimmed.isEmpty || !trimmed.toLowerCase().endsWith('.chupack')) return;
      final norm = p.normalize(trimmed);
      if (!seen.add(norm.toLowerCase())) return;
      if (File(trimmed).existsSync()) {
        out.add(trimmed);
      }
    }

    for (final extra in mountConfig.extraLayers) {
      addIfExists(extra);
    }
    for (final layer in versionInfo?.layers ?? const <VfsLayerInfo>[]) {
      addIfExists(layer.path);
    }
    return out;
  }

  /// Default directory inside an iOS `.app` bundle where a user or build script
  /// can inject `.chupack` archives (`Payload/Runner.app/BundledPack/*.chupack`).
  static String defaultIosBundledPackDirPath() =>
      p.join(p.dirname(Platform.resolvedExecutable), 'BundledPack');

  /// Scans [searchDirs] (non-recursively) for `.chupack` files, prioritizing
  /// full-library / authentic packs and larger archives first.
  static List<File> discoverExternalChupackFiles({
    required List<String> searchDirs,
  }) {
    final found = <File>[];
    final seen = <String>{};
    for (final rawDir in searchDirs) {
      final trimmed = rawDir.trim();
      if (trimmed.isEmpty) continue;
      final dir = Directory(trimmed);
      if (!dir.existsSync()) continue;
      try {
        for (final entity in dir.listSync(followLinks: false)) {
          if (entity is File && entity.path.toLowerCase().endsWith('.chupack')) {
            final norm = p.normalize(entity.path);
            if (seen.add(norm.toLowerCase())) {
              found.add(entity);
            }
          }
        }
      } catch (_) {}
    }

    int scorePack(File f) {
      final lower = p.basename(f.path).toLowerCase();
      if (lower.contains('fulllibrary') || lower.contains('full_library') || lower.contains('full-library')) {
        return 3;
      }
      if (lower.contains('authentic')) return 2;
      if (lower.contains('starter')) return 1;
      return 0;
    }

    found.sort((a, b) {
      final sa = scorePack(a);
      final sb = scorePack(b);
      if (sa != sb) return sb.compareTo(sa);
      int lenA = 0;
      int lenB = 0;
      try {
        lenA = a.lengthSync();
      } catch (_) {}
      try {
        lenB = b.lengthSync();
      } catch (_) {}
      if (lenA != lenB) return lenB.compareTo(lenA);
      return a.path.compareTo(b.path);
    });
    return found;
  }

  /// Zero-copy mounts a `.chupack` archive in place (without copying or
  /// decompressing multi-GB `cueFile/`, `ddsImage/`, `surfboard/`, `music/`,
  /// `avatarAccessory/`, `namePlate/`, `trophy/`, or `chara/` to flash!):
  ///
  /// 1. Extracts ONLY ~45–55 MB of light core assets (`extracted_audio_kit/`,
  ///    `extracted_ui_kit/`, `ui_atlas_manifest.json`, `chusan_trans.txt`,
  ///    `data.conf`, `dds/`, `stage/`, `frame/`, `svo/`, `acroarts/`, `uvc/`)
  ///    to [customDstPackDir] (skipped in <5 ms when already intact for the
  ///    same `(fileName, size)`, e.g. after iOS container UUID rotation!).
  /// 2. Prunes stale/non-existent `.chupack` paths (rotated iOS UUIDs) and
  ///    registers [archivePath] directly in `mountConfig.extraLayers`.
  /// 3. Hot-reloads the layered VFS via [bridge.mount] so Rust `chuni-vfs`
  ///    (or `DartFallbackEngine`) reads all charts, jackets, and audio straight
  ///    from the `.chupack` archive with 0 redundant multi-GB disk writes.
  Future<PackUpgradeDiff> mountChupackZeroCopy(
    String archivePath, {
    String? customDstPackDir,
    bool forceLightExtract = false,
    void Function(String statusMessage)? onStatus,
  }) async {
    final trimmedSrc = archivePath.trim();
    if (trimmedSrc.isEmpty) {
      throw ArgumentError('Archive path must not be empty');
    }
    final archiveFile = File(trimmedSrc);
    if (!archiveFile.existsSync()) {
      throw FileSystemException('chupack archive not found', trimmedSrc);
    }

    final dstPackDir = _effectivePackDir(overridePackDir: customDstPackDir);
    assertSafeWritablePath(dstPackDir);
    if (!Directory(dstPackDir).existsSync()) {
      await Directory(dstPackDir).create(recursive: true);
    }

    final fileName = p.basename(trimmedSrc);
    final fileSize = archiveFile.lengthSync();

    _isBusy = true;
    _lastError = null;
    _progress = PackImportProgress(
      stage: 'indexing',
      percent: 0.1,
      message: 'Indexing $fileName (zero-copy)...',
    );
    notifyListeners();

    final beforeInfo = versionInfo;
    final beforeSongIds = await _safeQuerySongIds();
    final beforeLayerKeys =
        (beforeInfo?.layers ?? const <VfsLayerInfo>[])
            .map((l) => '${l.id}|${l.path}')
            .toSet();

    LightAssetExtractReport? extractReport;
    bool reusedLightAssets = false;

    try {
      final stateFile = File(p.join(dstPackDir, _lightMountStateFileName));
      final prevState = _readLightMountState(stateFile);
      final prevMatches = !forceLightExtract &&
          prevState != null &&
          (prevState['fileName']?.toString().toLowerCase() ==
              fileName.toLowerCase()) &&
          (prevState['size'] as num?)?.toInt() == fileSize;

      bool lightIntact = false;
      if (prevMatches) {
        final expectUi = prevState['hasUiKit'] == true;
        final expectAudio = prevState['hasAudioKit'] == true;
        final expectConf = prevState['hasDataConf'] == true;
        lightIntact =
            (!expectUi ||
                Directory(p.join(dstPackDir, 'extracted_ui_kit')).existsSync()) &&
            (!expectAudio ||
                Directory(p.join(dstPackDir, 'extracted_audio_kit')).existsSync()) &&
            (!expectConf || File(p.join(dstPackDir, 'data.conf')).existsSync());
      }

      if (lightIntact) {
        reusedLightAssets = true;
        onStatus?.call('REBINDING $fileName (ZERO-COPY)...');
      } else {
        onStatus?.call('EXTRACTING LIGHT ASSETS ($fileName)...');
        final reader = await ChupackZipReader.open(trimmedSrc);
        try {
          final hasUiKit =
              reader.listEntriesWithPrefix('extracted_ui_kit').isNotEmpty;
          final hasAudioKit =
              reader.listEntriesWithPrefix('extracted_audio_kit').isNotEmpty;
          final hasDataConf = reader.containsEntry('data.conf');

          extractReport = await reader.extractLightAssetsTo(
            dstPackDir,
            // Overwrite core light files when switching to a different pack
            // (e.g. Starter -> FullLibrary) so latest Cue 46 / UI kit wins.
            overwriteExisting: !prevMatches,
            onProgress: (done, total, currentPath) {
              final ratio = total <= 0 ? 1.0 : (done / total).clamp(0.0, 1.0);
              _progress = PackImportProgress(
                stage: 'extracting_light',
                percent: 0.15 + ratio * 0.45,
                message: 'Extracting light assets ($done/$total): $currentPath',
                processedFiles: done,
                totalFiles: total,
              );
              notifyListeners();
            },
          );

          await _writeLightMountState(stateFile, <String, dynamic>{
            'fileName': fileName.toLowerCase(),
            'size': fileSize,
            'archivePath': trimmedSrc,
            'hasUiKit': hasUiKit,
            'hasAudioKit': hasAudioKit,
            'hasDataConf': hasDataConf,
            'matchedEntries': extractReport.matchedEntries,
            'bytesWritten': extractReport.bytesWritten,
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          });
        } finally {
          await reader.close();
        }
      }

      // Prune stale / rotated-UUID `.chupack` paths and append the active
      // archive at highest priority.
      final targetNorm = p.normalize(trimmedSrc).toLowerCase();
      final targetBase = fileName.toLowerCase();
      final nextExtraLayers = <String>[];
      for (final existing in mountConfig.extraLayers) {
        final t = existing.trim();
        if (t.isEmpty) continue;
        final isChupack = t.toLowerCase().endsWith('.chupack');
        if (isChupack) {
          if (!File(t).existsSync()) {
            continue; // Prune stale rotated iOS container UUID path.
          }
          final norm = p.normalize(t).toLowerCase();
          final base = p.basename(t).toLowerCase();
          if (norm == targetNorm || base == targetBase) {
            continue; // Replaced by freshly prioritized path below.
          }
        }
        nextExtraLayers.add(t);
      }
      nextExtraLayers.add(trimmedSrc);

      await storage.updateVfsMountConfig(
        mountConfig.copyWith(
          packDir: dstPackDir,
          extraLayers: nextExtraLayers,
        ),
      );

      onStatus?.call('MOUNTING $fileName CATALOG...');
      _progress = PackImportProgress(
        stage: 'reloading_vfs',
        percent: 0.75,
        message: 'Mounting $fileName zero-copy VFS...',
      );
      notifyListeners();

      final afterInfo = await bridge.mount(
        mateRoot: mountConfig.mateRoot.trim().isEmpty
            ? null
            : mountConfig.mateRoot.trim(),
        packDir: dstPackDir,
        extraLayers: nextExtraLayers,
      );
      _versionInfo = afterInfo;
      final afterSongIds = await _safeQuerySongIds();

      final addedIds = afterSongIds.difference(beforeSongIds).toList()..sort();
      final newLayers = afterInfo.layers
          .where((l) => !beforeLayerKeys.contains('${l.id}|${l.path}'))
          .toList();

      final ok = afterInfo.totalSongs > 0 && hasRealMountedCharts;
      final extractSummary = reusedLightAssets
          ? 'reused cached light assets (0 MB written)'
          : 'extracted ${extractReport?.extractedFiles ?? 0} light files '
              '(${((extractReport?.bytesWritten ?? 0) / (1024 * 1024)).toStringAsFixed(1)} MB)';
      final validationMsg = ok
          ? 'Zero-copy mounted $fileName (${afterInfo.totalSongs} songs, $extractSummary)'
          : 'Zero-copy mount of $fileName yielded no real charts';

      final diff = PackUpgradeDiff(
        sourcePath: trimmedSrc,
        beforeVersion: beforeInfo?.versionDisplay ?? 'Unmounted',
        afterVersion: afterInfo.versionDisplay,
        beforeSongCount: beforeInfo?.totalSongs ?? beforeSongIds.length,
        afterSongCount: afterInfo.totalSongs,
        beforeLayerCount: beforeInfo?.layers.length ?? 0,
        afterLayerCount: afterInfo.layers.length,
        addedSongIds: addedIds,
        newLayers: newLayers,
        validationPassed: ok,
        validationMessage: validationMsg,
        completedAtIso: DateTime.now().toIso8601String(),
      );

      _lastUpgradeDiff = diff;
      _upgradeHistory.insert(0, diff);
      _progress = PackImportProgress(
        stage: ok ? 'completed' : 'error',
        percent: ok ? 1.0 : 0.0,
        message: validationMsg,
      );
      if (!ok) {
        _lastError = validationMsg;
      }
      return diff;
    } catch (e) {
      _lastError = e.toString();
      _progress = PackImportProgress(
        stage: 'error',
        percent: 0.0,
        message: 'Zero-copy mount failed: $e',
      );
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// On iOS, automatically discovers and zero-copy mounts `.chupack` archives
  /// from:
  ///   (a) iOS Documents root (`On My iPhone/iPad -> ChuniMate`, exposed via
  ///       Files App / Finder / iTunes File Sharing when `UIFileSharingEnabled`)
  ///       — ALWAYS prioritized first so users can keep a 7.2 GB `.chupack`
  ///       permanently in Files App while updating a 14 MB lean IPA!
  ///   (b) App bundle `Payload/Runner.app/BundledPack/*.chupack` — auto-mounted
  ///       on first launch or after container UUID rotation when no Documents
  ///       pack overrides it.
  ///
  /// Automatically heals rotated iOS container UUID paths in
  /// `mountConfig.extraLayers` without re-extracting ~45–55 MB light assets
  /// when `(fileName, size)` is unchanged, and recovers cleanly from any
  /// previously interrupted full-extraction leftovers.
  Future<PackUpgradeDiff?> maybeInstallIosExternalPacks({
    String? bundledPackDirOverride,
    String? documentsDirOverride,
    bool? isIosOverride,
    void Function(String statusMessage)? onStatus,
  }) async {
    final isIos = isIosOverride ?? (!kIsWeb && Platform.isIOS);
    if (!isIos || storage.inMemoryOnly) {
      return null;
    }

    final dstPackDir = _effectivePackDir();
    assertSafeWritablePath(dstPackDir);
    if (!Directory(dstPackDir).existsSync()) {
      await Directory(dstPackDir).create(recursive: true);
    }

    // 0. Heal any stale rotated-UUID `.chupack` paths persisted in extraLayers.
    final prunedLayers = <String>[];
    bool prunedAny = false;
    for (final raw in mountConfig.extraLayers) {
      final t = raw.trim();
      if (t.isEmpty) {
        prunedAny = true;
        continue;
      }
      if (t.toLowerCase().endsWith('.chupack') && !File(t).existsSync()) {
        prunedAny = true;
        continue;
      }
      prunedLayers.add(t);
    }
    if (prunedAny) {
      await storage.updateVfsMountConfig(
        mountConfig.copyWith(
          packDir: dstPackDir,
          extraLayers: prunedLayers,
        ),
      );
    }

    final markerFile = File(p.join(dstPackDir, _externalPackMarkerFileName));
    final importedSignatures = _readExternalPackSignatures(markerFile);

    bool isActivelyMounted(File packFile) {
      final norm = p.normalize(packFile.path).toLowerCase();
      final name = p.basename(packFile.path).toLowerCase();
      int size = 0;
      try {
        size = packFile.lengthSync();
      } catch (_) {
        return false;
      }
      final prevSize = importedSignatures[name];
      if (prevSize == null || prevSize != size) return false;
      if (!hasRealMountedCharts) return false;

      // Verify this exact (current-UUID) archive path is actively mounted in
      // BOTH mountConfig.extraLayers AND the live bridge versionInfo layers!
      final inExtraLayers = mountConfig.extraLayers.any(
        (e) => p.normalize(e).toLowerCase() == norm,
      );
      if (!inExtraLayers) return false;

      final liveLayers = versionInfo?.layers ?? const <VfsLayerInfo>[];
      if (liveLayers.isNotEmpty) {
        final inLiveLayers = liveLayers.any(
          (l) => p.normalize(l.path).toLowerCase() == norm,
        );
        if (!inLiveLayers) return false;
      }
      return true;
    }

    Future<PackUpgradeDiff?> mountPackAndRecord(
      File packFile, {
      required String sourceKind,
    }) async {
      final fileName = p.basename(packFile.path);
      int size = 0;
      try {
        size = packFile.lengthSync();
      } catch (_) {}

      onStatus?.call('MOUNTING $fileName ($sourceKind)...');
      final diff = await mountChupackZeroCopy(
        packFile.path,
        customDstPackDir: dstPackDir,
        onStatus: onStatus,
      );

      if (diff.validationPassed && diff.afterSongCount > 0) {
        importedSignatures[fileName.toLowerCase()] = size;
        await _writeExternalPackSignatures(markerFile, importedSignatures);
      }
      return diff;
    }

    // 1. Prioritize iOS Documents root (Files App -> "On My iPhone/iPad -> ChuniMate").
    //    Always checked first so dropping a 7.2 GB FullLibrary pack upgrades
    //    any starter pack, AND updating a 14 MB lean IPA instantly rebinds the
    //    permanent Documents `.chupack` at its new container UUID!
    final docsDir = documentsDirOverride ?? storage.documentsDirectoryPath;
    if (docsDir != null && docsDir.trim().isNotEmpty) {
      final docPacks = discoverExternalChupackFiles(searchDirs: [docsDir]);
      for (final packFile in docPacks) {
        if (!isActivelyMounted(packFile)) {
          return mountPackAndRecord(packFile, sourceKind: 'FILES APP');
        }
      }
      if (docPacks.isNotEmpty) {
        // Documents pack is already actively mounted at its current UUID path.
        return null;
      }
    }

    // 2. Check read-only Runner.app/BundledPack/*.chupack when no Documents pack
    //    is present (first boot, interrupted previous extraction, or rotated
    //    Bundle UUID after IPA reinstall/resign).
    final bundledDir =
        bundledPackDirOverride ?? defaultIosBundledPackDirPath();
    final bundledPacks = discoverExternalChupackFiles(
      searchDirs: [bundledDir],
    );
    if (bundledPacks.isNotEmpty) {
      final primary = bundledPacks.first;
      if (!isActivelyMounted(primary)) {
        return mountPackAndRecord(primary, sourceKind: 'BUNDLED PACK');
      }
    }

    return null;
  }

  /// On Android, automatically discovers and zero-copy mounts `.chupack`
  /// archives from:
  ///   (a) App-specific external packs directory
  ///       (`Android/data/com.chuniport.chuniport_mobile/files/ChuniMatePacks`),
  ///       accessible via USB MTP, Android file managers, and the SAF picker
  ///       with zero dangerous storage permissions.
  ///   (b) App documents directory (`storage.documentsDirectoryPath`).
  ///
  /// Prioritizes full-library / authentic packs and larger archives first so
  /// dropping a 7.2 GB `ChuniMate-Authentic-FullLibrary.chupack` overrides any
  /// 6-song starter pack with zero multi-GB extraction (~45–55 MB light assets
  /// only) and recognizes updated `(fileName, size)` automatically.
  Future<PackUpgradeDiff?> maybeInstallAndroidExternalPacks({
    String? externalPacksDirOverride,
    String? documentsDirOverride,
    bool? isAndroidOverride,
    void Function(String statusMessage)? onStatus,
  }) async {
    final isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    if (!isAndroid || storage.inMemoryOnly) {
      return null;
    }

    final dstPackDir = _effectivePackDir();
    assertSafeWritablePath(dstPackDir);
    if (!Directory(dstPackDir).existsSync()) {
      await Directory(dstPackDir).create(recursive: true);
    }

    // 0. Prune any stale / removed `.chupack` paths persisted in extraLayers.
    final prunedLayers = <String>[];
    bool prunedAny = false;
    for (final raw in mountConfig.extraLayers) {
      final t = raw.trim();
      if (t.isEmpty) {
        prunedAny = true;
        continue;
      }
      if (t.toLowerCase().endsWith('.chupack') && !File(t).existsSync()) {
        prunedAny = true;
        continue;
      }
      prunedLayers.add(t);
    }
    if (prunedAny) {
      await storage.updateVfsMountConfig(
        mountConfig.copyWith(
          packDir: dstPackDir,
          extraLayers: prunedLayers,
        ),
      );
    }

    final markerFile = File(p.join(dstPackDir, _externalPackMarkerFileName));
    final importedSignatures = _readExternalPackSignatures(markerFile);

    bool isActivelyMounted(File packFile) {
      final norm = p.normalize(packFile.path).toLowerCase();
      final name = p.basename(packFile.path).toLowerCase();
      int size = 0;
      try {
        size = packFile.lengthSync();
      } catch (_) {
        return false;
      }
      final prevSize = importedSignatures[name];
      if (prevSize == null || prevSize != size) return false;
      if (!hasRealMountedCharts) return false;

      final inExtraLayers = mountConfig.extraLayers.any(
        (e) => p.normalize(e).toLowerCase() == norm,
      );
      if (!inExtraLayers) return false;

      final liveLayers = versionInfo?.layers ?? const <VfsLayerInfo>[];
      if (liveLayers.isNotEmpty) {
        final inLiveLayers = liveLayers.any(
          (l) => p.normalize(l.path).toLowerCase() == norm,
        );
        if (!inLiveLayers) return false;
      }
      return true;
    }

    final extDir =
        externalPacksDirOverride ?? storage.androidExternalPacksDirPath;
    final docsDir = documentsDirOverride ?? storage.documentsDirectoryPath;
    final searchDirs = <String>[
      if (extDir != null && extDir.trim().isNotEmpty) extDir.trim(),
      if (docsDir != null && docsDir.trim().isNotEmpty) docsDir.trim(),
    ];
    if (searchDirs.isEmpty) {
      return null;
    }

    final discovered = discoverExternalChupackFiles(searchDirs: searchDirs);
    if (discovered.isEmpty) {
      return null;
    }

    final primary = discovered.first;
    if (isActivelyMounted(primary)) {
      return null;
    }

    final fileName = p.basename(primary.path);
    int size = 0;
    try {
      size = primary.lengthSync();
    } catch (_) {}

    onStatus?.call('MOUNTING $fileName (ANDROID FILES)...');
    final diff = await mountChupackZeroCopy(
      primary.path,
      customDstPackDir: dstPackDir,
      onStatus: onStatus,
    );

    if (diff.validationPassed && diff.afterSongCount > 0) {
      importedSignatures[fileName.toLowerCase()] = size;
      await _writeExternalPackSignatures(markerFile, importedSignatures);
    }
    return diff;
  }

  static Map<String, dynamic>? _readLightMountState(File stateFile) {
    if (!stateFile.existsSync()) return null;
    try {
      final decoded = jsonDecode(stateFile.readAsStringSync());
      if (decoded is Map) {
        return decoded.cast<String, dynamic>();
      }
    } catch (_) {}
    return null;
  }

  static Future<void> _writeLightMountState(
    File stateFile,
    Map<String, dynamic> state,
  ) async {
    try {
      assertSafeWritablePath(stateFile.path);
      await stateFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(state),
        flush: true,
      );
    } catch (_) {}
  }

  static Map<String, int> _readExternalPackSignatures(File markerFile) {
    final out = <String, int>{};
    if (!markerFile.existsSync()) return out;
    try {
      final decoded = jsonDecode(markerFile.readAsStringSync());
      if (decoded is Map) {
        decoded.forEach((k, v) {
          if (v is num) {
            out[k.toString().toLowerCase()] = v.toInt();
          } else if (v is Map && v['size'] is num) {
            out[k.toString().toLowerCase()] = (v['size'] as num).toInt();
          }
        });
      }
    } catch (_) {}
    return out;
  }

  static Future<void> _writeExternalPackSignatures(
    File markerFile,
    Map<String, int> signatures,
  ) async {
    try {
      assertSafeWritablePath(markerFile.path);
      await markerFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(signatures),
        flush: true,
      );
    } catch (_) {}
  }

  final ChuniEngineBridge bridge;
  final LocalStorageService storage;

  VfsVersionInfo? _versionInfo;
  PackImportProgress _progress = PackImportProgress.idle;
  bool _isBusy = false;
  PackUpgradeDiff? _lastUpgradeDiff;
  final List<PackUpgradeDiff> _upgradeHistory = <PackUpgradeDiff>[];
  String? _lastError;

  VfsVersionInfo? get versionInfo => _versionInfo ?? bridge.versionInfo;
  VfsMountConfig get mountConfig => storage.vfsMountConfig;
  PackImportProgress get progress => _progress;
  bool get isBusy => _isBusy;
  PackUpgradeDiff? get lastUpgradeDiff => _lastUpgradeDiff;
  List<PackUpgradeDiff> get upgradeHistory => List<PackUpgradeDiff>.unmodifiable(_upgradeHistory);
  String? get lastError => _lastError;

  bool get isUsingNativeFfi =>
      (versionInfo?.engineBackend == EngineBackendKind.nativeFfi) ||
      bridge.isUsingNativeFfi;

  /// True when at least one non-demo song layer (`A000`, `option`, `pack`, etc.)
  /// is currently mounted.
  bool get hasRealMountedCharts {
    final info = versionInfo;
    if (info == null || info.totalSongs <= 0) return false;
    if (info.layers.isEmpty) {
      return !info.gameName.toUpperCase().contains('DEMO');
    }
    return info.layers.any(
      (l) => l.kind != 'builtinDemo' && l.id.toUpperCase() != 'DEMO',
    );
  }

  /// Checks if an optional bundled starter `.chupack` is embedded inside the
  /// Flutter asset bundle and automatically extracts + mounts it once on first
  /// launch when no real (non-demo) charts are mounted yet.
  ///
  /// Clean zero-overhead no-op for lean APKs built without bundled charts.
  Future<PackUpgradeDiff?> maybeInstallBundledStarterPack({
    String assetPath = defaultBundledStarterPackAsset,
    AssetBundle? bundle,
    Future<bool> Function(String assetPath)? assetExistsChecker,
    Future<ByteData> Function(String assetPath)? assetLoader,
    void Function(String statusMessage)? onStatus,
  }) async {
    if (storage.inMemoryOnly || hasRealMountedCharts) {
      return null;
    }

    final dstPackDir = _effectivePackDir();
    final markerFile = File(p.join(dstPackDir, _starterPackMarkerFileName));
    if (markerFile.existsSync()) {
      // Previously extracted; check if extracted music files are still intact.
      final musicDir = Directory(p.join(dstPackDir, 'music'));
      if (musicDir.existsSync() &&
          musicDir.listSync(followLinks: false).whereType<Directory>().isNotEmpty) {
        await mountCurrent();
        return null;
      }
    }

    final activeBundle = bundle ?? rootBundle;
    bool hasBundledAsset = false;
    try {
      if (assetExistsChecker != null) {
        hasBundledAsset = await assetExistsChecker(assetPath);
      } else {
        final manifest = await AssetManifest.loadFromAssetBundle(activeBundle);
        hasBundledAsset = manifest.listAssets().contains(assetPath);
      }
    } catch (_) {
      hasBundledAsset = false;
    }
    if (!hasBundledAsset) {
      return null;
    }

    onStatus?.call('UNPACKING BUNDLED STARTER PACK (6 CHARTS)...');
    _progress = const PackImportProgress(
      stage: 'extracting',
      percent: 0.08,
      message: 'Unpacking bundled starter pack...',
    );
    notifyListeners();

    final starterDir = Directory(storage.defaultStarterPackDirectoryPath);
    assertSafeWritablePath(starterDir.path);
    if (!await starterDir.exists()) {
      await starterDir.create(recursive: true);
    }

    final stagedPath = p.join(starterDir.path, p.basename(assetPath));
    assertSafeWritablePath(stagedPath);
    final stagedFile = File(stagedPath);

    try {
      final ByteData data = assetLoader != null
          ? await assetLoader(assetPath)
          : await activeBundle.load(assetPath);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      await stagedFile.writeAsBytes(bytes, flush: true);

      onStatus?.call('IMPORTING BUNDLED CHARTS, AUDIO & ARCADE UI...');
      final diff = await importOrUpgradePack(
        stagedPath,
        customDstPackDir: dstPackDir,
        preferZeroCopy: false,
      );

      if (diff.validationPassed && diff.afterSongCount > 0) {
        try {
          await markerFile.writeAsString(
            jsonEncode(<String, dynamic>{
              'asset': assetPath,
              'songs': diff.afterSongCount,
              'version': diff.afterVersion,
              'installedAt': DateTime.now().toUtc().toIso8601String(),
            }),
            flush: true,
          );
        } catch (_) {}
      }
      return diff;
    } finally {
      // Remove staged temporary archive to avoid keeping a duplicate copy on flash.
      try {
        if (await stagedFile.exists()) {
          await stagedFile.delete();
        }
      } catch (_) {}
    }
  }

  /// Layers sorted from highest priority override down to base A000.
  List<VfsLayerInfo> get orderedLayers {
    final layers = [...(versionInfo?.layers ?? const <VfsLayerInfo>[])];
    layers.sort((a, b) => b.priority.compareTo(a.priority));
    return layers;
  }

  String _effectivePackDir({String? overridePackDir}) {
    if (overridePackDir != null && overridePackDir.trim().isNotEmpty) {
      return overridePackDir.trim();
    }
    final configured = mountConfig.packDir.trim();
    if (configured.isNotEmpty &&
        (Directory(configured).existsSync() || storage.inMemoryOnly)) {
      return configured;
    }
    return storage.defaultPacksDirectoryPath;
  }

  /// Mounts (or hot-reloads) the VFS using the persisted [VfsMountConfig].
  Future<VfsVersionInfo> mountCurrent() async {
    _isBusy = true;
    _lastError = null;
    _progress = const PackImportProgress(
      stage: 'reloading_vfs',
      percent: 0.5,
      message: 'Mounting layered VFS...',
    );
    notifyListeners();

    try {
      final cfg = mountConfig;
      final packDir = _effectivePackDir();
      final info = await bridge.mount(
        mateRoot: cfg.mateRoot.trim().isEmpty ? null : cfg.mateRoot.trim(),
        packDir: packDir,
        extraLayers: cfg.extraLayers,
      );
      _versionInfo = info;
      _progress = PackImportProgress(
        stage: 'completed',
        percent: 1.0,
        message: 'Mounted ${info.versionDisplay} (${info.totalSongs} songs)',
      );
      return info;
    } catch (e) {
      _lastError = e.toString();
      _progress = PackImportProgress(
        stage: 'error',
        percent: 0.0,
        message: 'Mount failed: $e',
      );
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Updates the base `A000` / Mate root directory and hot-reloads VFS with diff calculation.
  Future<PackUpgradeDiff> setBaseA000Root(String newRootPath) async {
    final trimmed = newRootPath.trim();
    if (trimmed.isEmpty || !Directory(trimmed).existsSync()) {
      throw FileSystemException('Base A000 / Mate root directory does not exist', trimmed);
    }
    return _applyVfsChangeWithDiff(
      sourcePath: trimmed,
      nextConfig: mountConfig.copyWith(mateRoot: trimmed),
      validationMessage: 'Base A000 root updated and VFS hot-reloaded',
    );
  }

  /// Adds an `option/Axxx` or custom version layer directory and hot-reloads VFS.
  Future<PackUpgradeDiff> addExtraLayer(String layerDirPath) async {
    final trimmed = layerDirPath.trim();
    if (trimmed.isEmpty || !Directory(trimmed).existsSync()) {
      throw FileSystemException('Layer directory does not exist', trimmed);
    }
    final normalized = p.normalize(trimmed);
    final existing = [...mountConfig.extraLayers];
    if (!existing.any((e) => p.normalize(e).toLowerCase() == normalized.toLowerCase())) {
      existing.add(trimmed);
    }
    final conf = await DataConfParser.inspectDirectory(trimmed);
    final msg = conf != null
        ? 'Added layer (${conf.displayTitle}) and hot-reloaded VFS'
        : 'Added layer directory and hot-reloaded VFS';
    return _applyVfsChangeWithDiff(
      sourcePath: trimmed,
      nextConfig: mountConfig.copyWith(extraLayers: existing),
      validationMessage: msg,
    );
  }

  /// Removes a previously added extra layer directory and hot-reloads VFS.
  Future<PackUpgradeDiff> removeExtraLayer(String layerDirPath) async {
    final normalized = p.normalize(layerDirPath.trim()).toLowerCase();
    final remaining = mountConfig.extraLayers
        .where((e) => p.normalize(e).toLowerCase() != normalized)
        .toList();
    return _applyVfsChangeWithDiff(
      sourcePath: layerDirPath,
      nextConfig: mountConfig.copyWith(extraLayers: remaining),
      validationMessage: 'Removed extra layer and hot-reloaded VFS',
    );
  }

  /// Imports a `.chupack` incremental upgrade package (or upgrade folder) via
  /// [ChuniEngineBridge.importOrUpgradePack], streams real-time progress, validates
  /// the result, triggers seamless VFS hot-reload, and computes before/after diff.
  ///
  /// When [srcPath] is a `.chupack` archive on mobile (Android/iOS) or exceeds
  /// [zeroCopyAutoThresholdBytes] (unless [preferZeroCopy] is explicitly `false`),
  /// delegates directly to [mountChupackZeroCopy] so multi-GB packs (e.g. 7.2 GB
  /// FullLibrary) mount smoothly without triggering an 11.8 GB full extraction.
  Future<PackUpgradeDiff> importOrUpgradePack(
    String srcPath, {
    String? customDstPackDir,
    bool? preferZeroCopy,
  }) async {
    final trimmedSrc = srcPath.trim();
    if (trimmedSrc.isEmpty) {
      throw ArgumentError('Source pack path must not be empty');
    }
    final srcFile = File(trimmedSrc);
    if (!srcFile.existsSync() && !Directory(trimmedSrc).existsSync()) {
      throw FileSystemException('Upgrade package not found', trimmedSrc);
    }

    if (srcFile.existsSync() && trimmedSrc.toLowerCase().endsWith('.chupack')) {
      final bool useZeroCopy;
      if (preferZeroCopy != null) {
        useZeroCopy = preferZeroCopy;
      } else {
        final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
        int fileSize = 0;
        try {
          fileSize = srcFile.lengthSync();
        } catch (_) {}
        useZeroCopy = isMobile || fileSize >= zeroCopyAutoThresholdBytes;
      }
      if (useZeroCopy) {
        return mountChupackZeroCopy(
          trimmedSrc,
          customDstPackDir: customDstPackDir,
        );
      }
    }

    final dstPackDir = _effectivePackDir(overridePackDir: customDstPackDir);
    assertSafeWritablePath(dstPackDir);
    if (!Directory(dstPackDir).existsSync()) {
      await Directory(dstPackDir).create(recursive: true);
    }

    _isBusy = true;
    _lastError = null;
    _progress = const PackImportProgress(
      stage: 'validating',
      percent: 0.05,
      message: 'Validating upgrade package...',
    );
    notifyListeners();

    final beforeInfo = versionInfo;
    final beforeSongIds = await _safeQuerySongIds();
    final beforeLayerKeys =
        (beforeInfo?.layers ?? const <VfsLayerInfo>[]).map((l) => '${l.id}|${l.path}').toSet();

    final progressPath = p.join(storage.rootDirectory.path, 'pack_import_progress.json');
    assertSafeWritablePath(progressPath);
    final progressFile = File(progressPath);
    if (progressFile.existsSync()) {
      try {
        await progressFile.delete();
      } catch (_) {}
    }

    Timer? pollTimer;
    pollTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      _readProgressFileSync(progressFile);
    });

    try {
      _progress = const PackImportProgress(
        stage: 'extracting',
        percent: 0.25,
        message: 'Importing & verifying incremental pack...',
      );
      notifyListeners();

      final importResult = await bridge.importOrUpgradePack(
        trimmedSrc,
        dstPackDir,
        progressJsonPath: progressPath,
      );

      pollTimer.cancel();
      _readProgressFileSync(progressFile);

      final bool ok = importResult['ok'] != false &&
          importResult['success'] != false &&
          importResult['verified'] != false &&
          importResult['error'] == null &&
          (importResult['status']?.toString().toLowerCase() != 'error');
      final String validationMsg = _formatImportValidationMessage(
        importResult,
        ok: ok,
      );

      if (!ok) {
        _lastError = validationMsg;
        _progress = PackImportProgress(
          stage: 'error',
          percent: 0.0,
          message: validationMsg,
        );
        final failedDiff = PackUpgradeDiff(
          sourcePath: trimmedSrc,
          beforeVersion: beforeInfo?.versionDisplay ?? 'Unknown',
          afterVersion: beforeInfo?.versionDisplay ?? 'Unknown',
          beforeSongCount: beforeInfo?.totalSongs ?? beforeSongIds.length,
          afterSongCount: beforeInfo?.totalSongs ?? beforeSongIds.length,
          beforeLayerCount: beforeInfo?.layers.length ?? 0,
          afterLayerCount: beforeInfo?.layers.length ?? 0,
          addedSongIds: const [],
          newLayers: const [],
          validationPassed: false,
          validationMessage: validationMsg,
          completedAtIso: DateTime.now().toIso8601String(),
        );
        _lastUpgradeDiff = failedDiff;
        notifyListeners();
        return failedDiff;
      }

      // Include extracted layer path if returned by the importer (camelCase or Rust snake_case)
      // and not already covered by packDir. Also discover nested data/A000 or option/A* roots.
      var nextExtraLayers = [...mountConfig.extraLayers];
      final extractedPath = (importResult['extractedPath'] ??
              importResult['extracted_path'] ??
              importResult['layerPath'] ??
              importResult['layer_path'] ??
              importResult['dst_pack_dir'] ??
              '')
          .toString()
          .trim();
      if (extractedPath.isNotEmpty &&
          Directory(extractedPath).existsSync() &&
          p.normalize(extractedPath).toLowerCase() !=
              p.normalize(dstPackDir).toLowerCase() &&
          !p.isWithin(dstPackDir, extractedPath) &&
          !nextExtraLayers.contains(extractedPath)) {
        nextExtraLayers.add(extractedPath);
      }

      // If a .chupack unpacked into nested `data/A000` or `option/Axxx`, register
      // those sub-layers so both Rust FFI and DartFallbackEngine mount every song.
      final nestedCandidates = <String>[
        p.join(dstPackDir, 'data', 'A000'),
      ];
      final nestedOptionDir = Directory(p.join(dstPackDir, 'option'));
      if (nestedOptionDir.existsSync()) {
        for (final entity in nestedOptionDir.listSync(followLinks: false)) {
          if (entity is Directory) {
            nestedCandidates.add(entity.path);
          }
        }
      }
      for (final cand in nestedCandidates) {
        final d = Directory(cand);
        if (!d.existsSync()) continue;
        final hasMusic = Directory(p.join(cand, 'music')).existsSync();
        final hasConf = File(p.join(cand, 'data.conf')).existsSync();
        if ((hasMusic || hasConf) &&
            !nextExtraLayers.any(
              (e) => p.normalize(e).toLowerCase() == p.normalize(cand).toLowerCase(),
            )) {
          nextExtraLayers.add(cand);
        }
      }

      await storage.updateVfsMountConfig(
        mountConfig.copyWith(
          packDir: dstPackDir,
          extraLayers: nextExtraLayers,
        ),
      );

      _progress = const PackImportProgress(
        stage: 'reloading_vfs',
        percent: 0.85,
        message: 'Hot-reloading layered VFS...',
      );
      notifyListeners();

      final afterInfo = await bridge.mount(
        mateRoot: mountConfig.mateRoot.trim().isEmpty ? null : mountConfig.mateRoot.trim(),
        packDir: dstPackDir,
        extraLayers: nextExtraLayers,
      );
      _versionInfo = afterInfo;
      final afterSongIds = await _safeQuerySongIds();

      final addedIds = afterSongIds.difference(beforeSongIds).toList()..sort();
      final newLayers = afterInfo.layers
          .where((l) => !beforeLayerKeys.contains('${l.id}|${l.path}'))
          .toList();

      final diff = PackUpgradeDiff(
        sourcePath: trimmedSrc,
        beforeVersion: beforeInfo?.versionDisplay ?? 'Unmounted',
        afterVersion: afterInfo.versionDisplay,
        beforeSongCount: beforeInfo?.totalSongs ?? beforeSongIds.length,
        afterSongCount: afterInfo.totalSongs,
        beforeLayerCount: beforeInfo?.layers.length ?? 0,
        afterLayerCount: afterInfo.layers.length,
        addedSongIds: addedIds,
        newLayers: newLayers,
        validationPassed: true,
        validationMessage: validationMsg,
        completedAtIso: DateTime.now().toIso8601String(),
      );

      _lastUpgradeDiff = diff;
      _upgradeHistory.insert(0, diff);
      _progress = PackImportProgress(
        stage: 'completed',
        percent: 1.0,
        message: 'Upgraded to ${afterInfo.versionDisplay} (${diff.songDelta >= 0 ? '+${diff.songDelta}' : '${diff.songDelta}'} songs)',
      );
      return diff;
    } catch (e) {
      pollTimer.cancel();
      _lastError = e.toString();
      _progress = PackImportProgress(
        stage: 'error',
        percent: 0.0,
        message: 'Upgrade failed: $e',
      );
      rethrow;
    } finally {
      pollTimer.cancel();
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<PackUpgradeDiff> _applyVfsChangeWithDiff({
    required String sourcePath,
    required VfsMountConfig nextConfig,
    required String validationMessage,
  }) async {
    final beforeInfo = versionInfo;
    final beforeSongIds = await _safeQuerySongIds();
    final beforeLayerKeys =
        (beforeInfo?.layers ?? const <VfsLayerInfo>[]).map((l) => '${l.id}|${l.path}').toSet();

    await storage.updateVfsMountConfig(nextConfig);
    final afterInfo = await mountCurrent();
    final afterSongIds = await _safeQuerySongIds();

    final addedIds = afterSongIds.difference(beforeSongIds).toList()..sort();
    final newLayers = afterInfo.layers
        .where((l) => !beforeLayerKeys.contains('${l.id}|${l.path}'))
        .toList();

    final diff = PackUpgradeDiff(
      sourcePath: sourcePath,
      beforeVersion: beforeInfo?.versionDisplay ?? 'Unmounted',
      afterVersion: afterInfo.versionDisplay,
      beforeSongCount: beforeInfo?.totalSongs ?? beforeSongIds.length,
      afterSongCount: afterInfo.totalSongs,
      beforeLayerCount: beforeInfo?.layers.length ?? 0,
      afterLayerCount: afterInfo.layers.length,
      addedSongIds: addedIds,
      newLayers: newLayers,
      validationPassed: true,
      validationMessage: validationMessage,
      completedAtIso: DateTime.now().toIso8601String(),
    );

    _lastUpgradeDiff = diff;
    _upgradeHistory.insert(0, diff);
    notifyListeners();
    return diff;
  }

  Future<Set<int>> _safeQuerySongIds() async {
    try {
      final songs = await bridge.queryCatalog(includeLocked: true);
      return songs.map((s) => s.musicId).toSet();
    } catch (_) {
      return <int>{};
    }
  }

  static String _formatImportValidationMessage(
    Map<String, dynamic> result, {
    required bool ok,
  }) {
    final explicit = result['message'] ??
        result['validationMessage'] ??
        result['validation_message'] ??
        result['error'];
    if (explicit != null && explicit.toString().trim().isNotEmpty) {
      return explicit.toString().trim();
    }
    if (!ok) {
      return 'Package validation failed';
    }

    // Synthesize descriptive message from Rust chuni_pack_import_or_upgrade schema.
    final parts = <String>[];
    final newVer = result['new_version'];
    if (newVer is Map) {
      final name = (newVer['name'] ?? 'CHUNITHM').toString();
      final maj = (newVer['major'] as num?)?.toInt() ?? 2;
      final min = (newVer['minor'] as num?)?.toInt() ?? 50;
      final rel = (newVer['release'] as num?)?.toInt() ?? 0;
      parts.add('$name v$maj.${min.toString().padLeft(2, '0')}.$rel');
    } else if (result['version'] != null && result['version'].toString().isNotEmpty) {
      parts.add(result['version'].toString());
    }
    final added = (result['added_files'] as num?)?.toInt();
    final updated = (result['updated_files'] as num?)?.toInt();
    final extracted = (result['extractedFiles'] as num?)?.toInt();
    if (added != null || updated != null) {
      parts.add('added=${added ?? 0}, updated=${updated ?? 0}');
    } else if (extracted != null) {
      parts.add('extracted=$extracted files');
    }
    final songs = (result['music_count'] ?? result['detectedSongs']) as num?;
    if (songs != null && songs.toInt() > 0) {
      parts.add('songs=${songs.toInt()}');
    }
    if (parts.isEmpty) {
      return 'Package checksum & manifest verified';
    }
    return 'Verified (${parts.join(' · ')})';
  }

  void _readProgressFileSync(File progressFile) {
    if (!progressFile.existsSync()) return;
    try {
      final raw = progressFile.readAsStringSync();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _progress = PackImportProgress.fromJson(decoded.cast<String, dynamic>());
        notifyListeners();
      }
    } catch (_) {
      // Ignore partial writes while polling
    }
  }
}
