import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core_types/core_types.dart';
import '../engine_bridge/dart_fallback_engine.dart';
import '../engine_bridge/hybrid_engine_bridge.dart';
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
    this.updatedSongIds = const <int>[],
    this.removedSongIds = const <int>[],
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
  final List<int> updatedSongIds;
  final List<int> removedSongIds;
  final List<VfsLayerInfo> newLayers;
  final bool validationPassed;
  final String validationMessage;
  final String completedAtIso;

  int get songDelta => afterSongCount - beforeSongCount;
  int get addedSongCount => addedSongIds.length;
  int get updatedSongCount => updatedSongIds.length;
  int get removedSongCount => removedSongIds.length;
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

  /// Legacy size threshold retained for API compatibility.
  ///
  /// All valid external `.chupack` archives now default to zero-copy Band 3
  /// (`pack_paths`) on Android, iOS, and Windows regardless of file size to
  /// prevent Band 2 / Band 3 priority inversion; only explicit
  /// `preferZeroCopy: false` (e.g. bundled 6-song APK starter) extracts to disk.
  static const int zeroCopyAutoThresholdBytes = 128 * 1024 * 1024;
  static const int _lightMountStateSchemaVersion = 2;

  final Map<String, ChupackPackMeta> _mountedPackMetaByPath =
      <String, ChupackPackMeta>{};

  /// Cached [ChupackPackMeta] map (`normalizedLowerPath -> ChupackPackMeta`)
  /// populated during discovery, mount, and refresh so UI layers can render
  /// role badges (`BASE` / `DELTA` / `STARTER` / `CUSTOM`), version, size, and
  /// song count synchronously.
  Map<String, ChupackPackMeta> get mountedPackMetaByPath =>
      Map<String, ChupackPackMeta>.unmodifiable(_mountedPackMetaByPath);

  /// Synchronous lookup of cached [ChupackPackMeta] for a layer or archive path.
  ChupackPackMeta? packMetaForPath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return null;
    final norm = p.normalize(trimmed).toLowerCase();
    final direct = _mountedPackMetaByPath[norm];
    if (direct != null) return direct;
    final base = p.basename(trimmed).toLowerCase();
    for (final meta in _mountedPackMetaByPath.values) {
      if (meta.fileName.toLowerCase() == base) {
        return meta;
      }
    }
    return null;
  }

  Directory? _metaCacheDirOrNull() {
    if (storage.inMemoryOnly) return null;
    try {
      return Directory(_effectivePackDir());
    } catch (_) {
      return null;
    }
  }

  /// Probes metadata for [file] using `packs/.pack_meta_cache.json` and stores
  /// the result in [mountedPackMetaByPath].
  Future<ChupackPackMeta> probePackMeta(File file) async {
    final meta = await readPackMeta(file, cacheDir: _metaCacheDirOrNull());
    _mountedPackMetaByPath[p.normalize(file.path).toLowerCase()] = meta;
    return meta;
  }

  /// Refreshes cached [ChupackPackMeta] for every currently active `.chupack`
  /// layer (fast cache hit in <1 ms) and notifies listeners if updated.
  Future<Map<String, ChupackPackMeta>> refreshMountedPackMetadata() async {
    final paths = activeMountedChupackPaths;
    final cacheDir = _metaCacheDirOrNull();
    bool changed = false;
    for (final path in paths) {
      final norm = p.normalize(path).toLowerCase();
      final meta = await readPackMeta(File(path), cacheDir: cacheDir);
      final prev = _mountedPackMetaByPath[norm];
      if (prev == null ||
          prev.fileSize != meta.fileSize ||
          prev.mtimeMs != meta.mtimeMs ||
          prev.role != meta.role ||
          prev.effectiveVersion != meta.effectiveVersion) {
        _mountedPackMetaByPath[norm] = meta;
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
    }
    return mountedPackMetaByPath;
  }

  /// Returns `true` when the active stack contains at least one delta pack
  /// (`requiresBase == true`) and NO base layer (`baseA000` / `mateRoot` /
  /// `full` / `mobile_authentic` / non-delta base `.chupack`).
  bool hasMissingBaseWarning([VfsMountConfig? config]) {
    final cfg = config ?? mountConfig;

    // 1. Check mateRoot / baseA000 directory.
    final mateRoot = cfg.mateRoot.trim();
    if (mateRoot.isNotEmpty && Directory(mateRoot).existsSync()) {
      return false;
    }

    // 2. Check live mounted layers for an explicit baseA000 layer (only when
    //    evaluating current active config).
    if (config == null) {
      for (final layer in versionInfo?.layers ?? const <VfsLayerInfo>[]) {
        if (layer.kind == 'baseA000') {
          return false;
        }
      }
    }

    // 3. Check unpacked base music directory inside packDir (e.g. legacy unpacked base).
    final packDir = cfg.packDir.trim();
    if (packDir.isNotEmpty) {
      final unpackedMusic = Directory(p.join(packDir, 'music'));
      if (unpackedMusic.existsSync()) {
        try {
          if (unpackedMusic
              .listSync(followLinks: false)
              .whereType<Directory>()
              .isNotEmpty) {
            return false;
          }
        } catch (_) {}
      }
    }

    // 4. Inspect `.chupack` layers in extraLayers (+ live layers if config == null).
    final chupackPaths = <String>[];
    final seen = <String>{};
    void collect(String raw) {
      final t = raw.trim();
      if (t.isEmpty || !t.toLowerCase().endsWith('.chupack')) return;
      final norm = p.normalize(t).toLowerCase();
      if (seen.add(norm)) {
        chupackPaths.add(t);
      }
    }

    for (final extra in cfg.extraLayers) {
      collect(extra);
    }
    if (config == null) {
      for (final layer in versionInfo?.layers ?? const <VfsLayerInfo>[]) {
        collect(layer.path);
      }
    }

    bool hasRequiresBaseDelta = false;
    bool hasBasePack = false;

    for (final path in chupackPaths) {
      final meta = packMetaForPath(path);
      if (meta != null) {
        if (meta.isBase) {
          hasBasePack = true;
        }
        if (meta.requiresBase || meta.isDelta) {
          hasRequiresBaseDelta = true;
        }
      } else {
        final inferred = inferChupackRole(
          packKind: 'unknown',
          fileName: p.basename(path),
        );
        if (inferred == ChupackRole.base) {
          hasBasePack = true;
        } else if (inferred == ChupackRole.delta) {
          hasRequiresBaseDelta = true;
        }
      }
    }

    return hasRequiresBaseDelta && !hasBasePack;
  }

  /// Async variant of [hasMissingBaseWarning] that ensures all `.chupack`
  /// layers in [config] have been probed via [readPackMeta] before checking.
  Future<bool> checkMissingBaseWarning([VfsMountConfig? config]) async {
    final cfg = config ?? mountConfig;
    final cacheDir = _metaCacheDirOrNull();
    for (final raw in cfg.extraLayers) {
      final t = raw.trim();
      if (t.toLowerCase().endsWith('.chupack') && File(t).existsSync()) {
        final meta = await readPackMeta(File(t), cacheDir: cacheDir);
        _mountedPackMetaByPath[p.normalize(t).toLowerCase()] = meta;
      }
    }
    return hasMissingBaseWarning(cfg);
  }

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

  /// Scans [searchDirs] (non-recursively) for `.chupack` files, deduplicating
  /// by normalized lowercased basename so earlier directories in [searchDirs]
  /// (e.g. writable Documents / ChuniMatePacks) win over read-only fallback
  /// directories (e.g. BundledPack).
  static List<File> discoverExternalChupackFiles({
    required List<String> searchDirs,
  }) {
    final found = <File>[];
    final seenBasenames = <String>{};
    for (final rawDir in searchDirs) {
      final trimmed = rawDir.trim();
      if (trimmed.isEmpty) continue;
      final dir = Directory(trimmed);
      if (!dir.existsSync()) continue;
      try {
        final dirPacks = <File>[];
        for (final entity in dir.listSync(followLinks: false)) {
          if (entity is File &&
              entity.path.toLowerCase().endsWith('.chupack') &&
              !entity.path.toLowerCase().endsWith('.tmp')) {
            dirPacks.add(entity);
          }
        }
        dirPacks.sort(
          (a, b) => compareNaturalFileName(p.basename(a.path), p.basename(b.path)),
        );
        for (final pack in dirPacks) {
          final lowerBase = p.basename(pack.path).toLowerCase();
          if (seenBasenames.add(lowerBase)) {
            found.add(pack);
          }
        }
      } catch (_) {}
    }
    return found;
  }

  /// Unified multi-pack discovery, deduplication, deterministic sorting,
  /// v2 per-pack light-asset sync, and single-shot `bridge.mount(...)` engine
  /// shared across Android, iOS, and Windows.
  ///
  /// - [candidates]: ordered candidate `.chupack` files (earlier entries win on
  ///   normalized basename collision, e.g. writable Documents / ChuniMatePacks
  ///   ahead of read-only BundledPack).
  /// - Automatically drops Tier 0 `starter` (and 40Songs trial subset) when a
  ///   full base library pack exists alongside it.
  /// - Extracts light assets per pack via `.light_mount_state.json` v2 (0 MB
  ///   writes for unchanged packs; never wipes Base UI/audio kits for Delta
  ///   packs; synthesizes `packs/data.conf` from the highest effective version
  ///   across the mounted stack).
  /// - Returns `null` when the exact sorted stack is already actively mounted
  ///   with matching `(path, size)` and no sync work is needed.
  Future<PackUpgradeDiff?> syncDiscoveredChupacks(
    List<File> candidates, {
    String? customDstPackDir,
    bool forceLightExtract = false,
    bool forceRemount = false,
    String sourceLabel = 'PACKS',
    void Function(String statusMessage)? onStatus,
  }) async {
    final dstPackDir = _effectivePackDir(overridePackDir: customDstPackDir);
    assertSafeWritablePath(dstPackDir);
    if (!Directory(dstPackDir).existsSync()) {
      await Directory(dstPackDir).create(recursive: true);
    }

    // 0. Prune stale / rotated-UUID `.chupack` paths persisted in extraLayers
    //    while preserving any valid non-`.chupack` directory layers.
    final preservedDirLayers = <String>[];
    final existingMountedPacks = <File>[];
    final existingMountedBasenames = <String>{};
    bool prunedAny = false;
    for (final raw in mountConfig.extraLayers) {
      final t = raw.trim();
      if (t.isEmpty) {
        prunedAny = true;
        continue;
      }
      if (t.toLowerCase().endsWith('.chupack')) {
        final f = File(t);
        if (!f.existsSync()) {
          prunedAny = true;
          continue;
        }
        existingMountedPacks.add(f);
        existingMountedBasenames.add(p.basename(t).toLowerCase());
      } else {
        preservedDirLayers.add(t);
      }
    }

    final stateFile = File(p.join(dstPackDir, _lightMountStateFileName));
    final v2State = _readLightMountStateV2(stateFile, dstPackDir);
    final disabledPacks = v2State.disabledPacks;

    // 1. Deduplicate discovered candidates by normalized lowercased basename
    //    (earlier candidates win, e.g. writable Documents > read-only BundledPack).
    final dedupedFiles = <File>[];
    final seenBasenames = <String>{};

    void addCandidateFile(File f) {
      final trimmed = f.path.trim();
      if (trimmed.isEmpty ||
          !trimmed.toLowerCase().endsWith('.chupack') ||
          trimmed.toLowerCase().endsWith('.tmp')) {
        return;
      }
      if (!f.existsSync()) return;
      final lowerBase = p.basename(trimmed).toLowerCase();
      if (disabledPacks.contains(lowerBase)) return;
      if (seenBasenames.add(lowerBase)) {
        dedupedFiles.add(f);
      }
    }

    for (final cand in candidates) {
      addCandidateFile(cand);
    }
    // Preserve any other still-valid mounted `.chupack` (e.g. picked from a
    // custom path) not already present in candidates.
    for (final existing in existingMountedPacks) {
      addCandidateFile(existing);
    }

    if (dedupedFiles.isEmpty) {
      if (prunedAny) {
        await storage.updateVfsMountConfig(
          mountConfig.copyWith(
            packDir: dstPackDir,
            extraLayers: preservedDirLayers,
          ),
        );
      }
      return null;
    }

    // 2. Probe metadata & sort deterministically (Starter < Base < Delta1 < Delta2 < Custom).
    final cacheDir = Directory(dstPackDir);
    final probed = await probeAndSortChupacks(dedupedFiles, cacheDir: cacheDir);

    // 3. Auto-drop Starter / 40Songs trial subset when a FullLibrary base exists.
    final hasFullBase = probed.any((m) => m.isFullLibraryBase);
    final hasVerifiedBase = probed.any((m) => m.isVerifiedSubstantialBase);
    final activeMetas = hasFullBase
        ? probed.where((m) {
            if (m.isTrialSubset) return false;
            if (m.isStarter) {
              final wasAlreadyMounted =
                  existingMountedBasenames.contains(m.fileName.toLowerCase());
              if (hasVerifiedBase || !wasAlreadyMounted) {
                return false;
              }
            }
            return true;
          }).toList()
        : probed;

    if (activeMetas.isEmpty) {
      return null;
    }

    for (final meta in activeMetas) {
      _mountedPackMetaByPath[p.normalize(meta.archivePath).toLowerCase()] = meta;
    }

    final desiredExtraLayers = <String>[
      ...preservedDirLayers,
      ...activeMetas.map((m) => m.archivePath),
    ];

    // 4. Fast already-mounted no-op check (0 writes, 0 remounts on cold restart!).
    final markerFile = File(p.join(dstPackDir, _externalPackMarkerFileName));
    final importedSignatures = _readExternalPackSignatures(markerFile);

    if (!forceLightExtract && !forceRemount && !prunedAny && hasRealMountedCharts) {
      final currentNorm = mountConfig.extraLayers
          .map((e) => p.normalize(e.trim()).toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
      final desiredNorm = desiredExtraLayers
          .map((e) => p.normalize(e.trim()).toLowerCase())
          .toList();
      final sameOrder = currentNorm.length == desiredNorm.length &&
          List<int>.generate(currentNorm.length, (i) => i)
              .every((i) => currentNorm[i] == desiredNorm[i]);

      if (sameOrder) {
        final liveLayers = versionInfo?.layers ?? const <VfsLayerInfo>[];
        final livePaths = liveLayers
            .map((l) => p.normalize(l.path).toLowerCase())
            .toSet();
        bool allSignaturesAndLiveMatch = true;
        for (final meta in activeMetas) {
          final lowerBase = meta.fileName.toLowerCase();
          final prevSize = importedSignatures[lowerBase];
          if (prevSize == null || prevSize != meta.fileSize) {
            allSignaturesAndLiveMatch = false;
            break;
          }
          if (livePaths.isNotEmpty &&
              !livePaths.contains(p.normalize(meta.archivePath).toLowerCase())) {
            allSignaturesAndLiveMatch = false;
            break;
          }
        }
        if (allSignaturesAndLiveMatch) {
          return null;
        }
      }
    }

    // 5. Execute v2 light-asset sync + ONE `bridge.mount(...)` across the whole stack.
    final diff = await _mountSortedPackStack(
      sortedMetas: activeMetas,
      preservedDirLayers: preservedDirLayers,
      dstPackDir: dstPackDir,
      sourcePath: activeMetas.last.archivePath,
      sourceLabel: sourceLabel,
      forceLightExtract: forceLightExtract,
      allowVersionRollback: false,
      onStatus: onStatus,
    );

    if (diff.validationPassed && diff.afterSongCount > 0) {
      for (final meta in activeMetas) {
        importedSignatures[meta.fileName.toLowerCase()] = meta.fileSize;
      }
      await _writeExternalPackSignatures(markerFile, importedSignatures);
    }
    return diff;
  }

  /// Windows (or desktop) multi-pack auto-discovery for `packs/`.
  Future<PackUpgradeDiff?> maybeSyncWindowsPacksDir({
    String? packsDirOverride,
    bool? isWindowsOverride,
    void Function(String statusMessage)? onStatus,
  }) async {
    final isWindows = isWindowsOverride ?? (!kIsWeb && Platform.isWindows);
    if (!isWindows || storage.inMemoryOnly) {
      return null;
    }
    final packsDir = (packsDirOverride != null && packsDirOverride.trim().isNotEmpty)
        ? packsDirOverride.trim()
        : _effectivePackDir();
    final discovered = discoverExternalChupackFiles(searchDirs: <String>[packsDir]);
    if (discovered.isEmpty) {
      return null;
    }
    return syncDiscoveredChupacks(
      discovered,
      customDstPackDir: packsDir,
      sourceLabel: 'WINDOWS PACKS',
      onStatus: onStatus,
    );
  }

  /// Zero-copy mounts a `.chupack` archive in place (without copying or
  /// decompressing multi-GB `cueFile/`, `ddsImage/`, `surfboard/`, `music/`,
  /// `avatarAccessory/`, `namePlate/`, `trophy/`, or `chara/` to flash!):
  ///
  /// 1. Merges [archivePath] with any other active `.chupack` layers in
  ///    `mountConfig.extraLayers` and sorts the stack deterministically
  ///    (`Starter < Base < Delta1 < Delta2 < Custom`).
  /// 2. Syncs light core assets per pack via `.light_mount_state.json` v2
  ///    (0 MB writes for unchanged packs; never wipes Base UI/audio kits when
  ///    adding a Delta pack; synthesizes `packs/data.conf` from the highest
  ///    effective version across the entire mounted stack).
  /// 3. Hot-reloads the layered VFS via a single [bridge.mount] call.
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

    // Explicitly mounting a pack clears any previous uninstalled/disabled mark.
    final stateFile = File(p.join(dstPackDir, _lightMountStateFileName));
    final v2State = _readLightMountStateV2(stateFile, dstPackDir);
    final targetLowerBase = p.basename(trimmedSrc).toLowerCase();
    if (v2State.disabledPacks.remove(targetLowerBase)) {
      await _writeLightMountStateV2(stateFile, v2State);
    }

    // Merge with existing valid layers, replacing any stale/same-basename entry
    // with [archiveFile], and sort deterministically!
    final preservedDirLayers = <String>[];
    final stackFiles = <File>[archiveFile];
    final seenBasenames = <String>{targetLowerBase};
    for (final existing in mountConfig.extraLayers) {
      final t = existing.trim();
      if (t.isEmpty) continue;
      if (t.toLowerCase().endsWith('.chupack')) {
        final f = File(t);
        if (!f.existsSync()) continue; // Prune stale rotated iOS UUID path.
        final base = p.basename(t).toLowerCase();
        if (seenBasenames.add(base)) {
          stackFiles.add(f);
        }
      } else {
        preservedDirLayers.add(t);
      }
    }

    final sortedMetas = await probeAndSortChupacks(
      stackFiles,
      cacheDir: Directory(dstPackDir),
    );
    for (final meta in sortedMetas) {
      _mountedPackMetaByPath[p.normalize(meta.archivePath).toLowerCase()] = meta;
    }

    final diff = await _mountSortedPackStack(
      sortedMetas: sortedMetas,
      preservedDirLayers: preservedDirLayers,
      dstPackDir: dstPackDir,
      sourcePath: trimmedSrc,
      sourceLabel: 'ZERO-COPY',
      forceLightExtract: forceLightExtract,
      allowVersionRollback: false,
      onStatus: onStatus,
    );

    if (diff.validationPassed && diff.afterSongCount > 0) {
      final markerFile = File(p.join(dstPackDir, _externalPackMarkerFileName));
      final importedSignatures = _readExternalPackSignatures(markerFile);
      for (final meta in sortedMetas) {
        importedSignatures[meta.fileName.toLowerCase()] = meta.fileSize;
      }
      await _writeExternalPackSignatures(markerFile, importedSignatures);
    }
    return diff;
  }

  /// Removes a mounted delta `.chupack` layer from `mountConfig.extraLayers`,
  /// updates `.light_mount_state.json`, re-synthesizes `packs/data.conf` from
  /// the remaining Base stack (clean rollback!), optionally deletes the
  /// `.chupack` archive file on disk when [deleteArchiveFile] is `true`, and
  /// hot-reloads VFS back to Base.
  ///
  /// NEVER touches `user_data/` or player save files.
  Future<PackUpgradeDiff> uninstallDeltaLayer(
    String deltaArchivePath, {
    bool deleteArchiveFile = false,
    String? customDstPackDir,
    void Function(String statusMessage)? onStatus,
  }) async {
    final trimmed = deltaArchivePath.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Delta archive path must not be empty');
    }

    final dstPackDir = _effectivePackDir(overridePackDir: customDstPackDir);
    assertSafeWritablePath(dstPackDir);
    if (!Directory(dstPackDir).existsSync()) {
      await Directory(dstPackDir).create(recursive: true);
    }

    final targetNorm = p.normalize(trimmed).toLowerCase();
    final targetLowerBase = p.basename(trimmed).toLowerCase();

    // Remove target delta from extraLayers while preserving Base & other layers.
    final preservedDirLayers = <String>[];
    final remainingPackFiles = <File>[];
    final seenBasenames = <String>{};
    for (final raw in mountConfig.extraLayers) {
      final t = raw.trim();
      if (t.isEmpty) continue;
      if (t.toLowerCase().endsWith('.chupack')) {
        final norm = p.normalize(t).toLowerCase();
        final base = p.basename(t).toLowerCase();
        if (norm == targetNorm || base == targetLowerBase) {
          continue;
        }
        final f = File(t);
        if (f.existsSync() && seenBasenames.add(base)) {
          remainingPackFiles.add(f);
        }
      } else {
        preservedDirLayers.add(t);
      }
    }

    // Update v2 light-mount state & signatures (removing delta record).
    final stateFile = File(p.join(dstPackDir, _lightMountStateFileName));
    final v2State = _readLightMountStateV2(stateFile, dstPackDir);
    v2State.packs.remove(targetLowerBase);
    if (deleteArchiveFile) {
      v2State.disabledPacks.remove(targetLowerBase);
      _safeDeleteDeltaArchiveFile(trimmed);
    } else {
      v2State.disabledPacks.add(targetLowerBase);
    }
    await _writeLightMountStateV2(stateFile, v2State);

    final markerFile = File(p.join(dstPackDir, _externalPackMarkerFileName));
    final importedSignatures = _readExternalPackSignatures(markerFile);
    if (importedSignatures.remove(targetLowerBase) != null) {
      await _writeExternalPackSignatures(markerFile, importedSignatures);
    }

    _mountedPackMetaByPath.removeWhere(
      (k, v) => k == targetNorm || v.fileName.toLowerCase() == targetLowerBase,
    );

    final remainingMetas = await probeAndSortChupacks(
      remainingPackFiles,
      cacheDir: Directory(dstPackDir),
    );
    for (final meta in remainingMetas) {
      _mountedPackMetaByPath[p.normalize(meta.archivePath).toLowerCase()] = meta;
    }

    onStatus?.call('ROLLING BACK ${p.basename(trimmed)}...');
    return _mountSortedPackStack(
      sortedMetas: remainingMetas,
      preservedDirLayers: preservedDirLayers,
      dstPackDir: dstPackDir,
      sourcePath: trimmed,
      sourceLabel: 'UNINSTALL DELTA',
      forceLightExtract: false,
      allowVersionRollback: true,
      onStatus: onStatus,
    );
  }

  static void _safeDeleteDeltaArchiveFile(String archivePath) {
    final trimmed = archivePath.trim();
    if (!trimmed.toLowerCase().endsWith('.chupack')) return;
    final slashNorm = p.normalize(trimmed).replaceAll('\\', '/').toLowerCase();
    // Hard guardrail: NEVER touch user_data/ or read-only game directories.
    if (slashNorm.contains('/user_data/') || slashNorm.endsWith('/user_data')) {
      throw FileSystemException(
        'Refusing to delete inside protected user_data directory',
        trimmed,
      );
    }
    assertSafeWritablePath(trimmed);
    final f = File(trimmed);
    if (f.existsSync()) {
      f.deleteSync();
    }
  }

  Future<PackUpgradeDiff> _mountSortedPackStack({
    required List<ChupackPackMeta> sortedMetas,
    required List<String> preservedDirLayers,
    required String dstPackDir,
    required String sourcePath,
    required String sourceLabel,
    required bool forceLightExtract,
    required bool allowVersionRollback,
    void Function(String statusMessage)? onStatus,
  }) async {
    final displayName = sortedMetas.length == 1
        ? sortedMetas.first.fileName
        : '${sortedMetas.length} packs (${sortedMetas.map((m) => m.fileName).join(', ')})';

    _isBusy = true;
    _lastError = null;
    _progress = PackImportProgress(
      stage: 'indexing',
      percent: 0.1,
      message: 'Indexing $displayName (zero-copy)...',
    );
    notifyListeners();

    final beforeInfo = versionInfo;
    final beforeFingerprints = await _safeQuerySongFingerprints();
    final beforeSongIds = beforeFingerprints.keys.toSet();
    final beforeLayerKeys = (beforeInfo?.layers ?? const <VfsLayerInfo>[])
        .map((l) => '${l.id}|${l.path}')
        .toSet();

    try {
      final lightResult = await _syncLightAssetsForStack(
        sortedMetas: sortedMetas,
        dstPackDir: dstPackDir,
        forceLightExtract: forceLightExtract,
        allowVersionRollback: allowVersionRollback,
        onStatus: onStatus,
      );

      final nextExtraLayers = <String>[
        ...preservedDirLayers,
        ...sortedMetas.map((m) => m.archivePath),
      ];

      await storage.updateVfsMountConfig(
        mountConfig.copyWith(
          packDir: dstPackDir,
          extraLayers: nextExtraLayers,
        ),
      );

      onStatus?.call('MOUNTING $displayName ($sourceLabel)...');
      _progress = PackImportProgress(
        stage: 'reloading_vfs',
        percent: 0.75,
        message: 'Mounting $displayName zero-copy VFS...',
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
      final afterFingerprints = await _safeQuerySongFingerprints();
      final afterSongIds = afterFingerprints.keys.toSet();

      final addedIds = afterSongIds.difference(beforeSongIds).toList()..sort();
      final removedIds = beforeSongIds.difference(afterSongIds).toList()..sort();
      final updatedIds = <int>[];
      for (final id in afterSongIds.intersection(beforeSongIds)) {
        if (afterFingerprints[id] != beforeFingerprints[id]) {
          updatedIds.add(id);
        }
      }
      updatedIds.sort();

      final newLayers = afterInfo.layers
          .where((l) => !beforeLayerKeys.contains('${l.id}|${l.path}'))
          .toList();

      final ok = allowVersionRollback
          ? true
          : (afterInfo.totalSongs > 0 && hasRealMountedCharts);
      final extractSummary = lightResult.allReused
          ? 'reused cached light assets (0 MB written)'
          : 'extracted ${lightResult.extractedFiles} light files '
              '(${(lightResult.bytesWritten / (1024 * 1024)).toStringAsFixed(1)} MB)';
      final changeSummary = updatedIds.isNotEmpty
          ? '+${addedIds.length} new / ${updatedIds.length} updated'
          : (addedIds.isNotEmpty
              ? '+${addedIds.length} new'
              : (removedIds.isNotEmpty ? '-${removedIds.length} removed' : 'synced'));
      final validationMsg = allowVersionRollback
          ? 'Uninstalled ${p.basename(sourcePath)} -> ${afterInfo.versionDisplay} (${afterInfo.totalSongs} songs)'
          : (ok
              ? 'Zero-copy mounted $displayName (${afterInfo.totalSongs} songs, $changeSummary, $extractSummary)'
              : 'Zero-copy mount of $displayName yielded no real charts');

      final diff = PackUpgradeDiff(
        sourcePath: sourcePath,
        beforeVersion: beforeInfo?.versionDisplay ?? 'Unmounted',
        afterVersion: afterInfo.versionDisplay,
        beforeSongCount: beforeInfo?.totalSongs ?? beforeSongIds.length,
        afterSongCount: afterInfo.totalSongs,
        beforeLayerCount: beforeInfo?.layers.length ?? 0,
        afterLayerCount: afterInfo.layers.length,
        addedSongIds: addedIds,
        updatedSongIds: updatedIds,
        removedSongIds: removedIds,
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

  /// Syncs light assets across [sortedMetas] (`Starter < Base < Delta1 < Delta2`)
  /// using `.light_mount_state.json` v2:
  /// - Skips already-extracted unchanged packs with 0 MB written.
  /// - Never wipes Base `extracted_ui_kit/` or `extracted_audio_kit/` when
  ///   extracting a Delta pack.
  /// - Synthesizes `packs/data.conf` once from the highest `effective_version`
  ///   across the mounted stack (guarded monotonically unless rolling back).
  Future<({bool allReused, int extractedFiles, int bytesWritten})>
      _syncLightAssetsForStack({
    required List<ChupackPackMeta> sortedMetas,
    required String dstPackDir,
    required bool forceLightExtract,
    required bool allowVersionRollback,
    void Function(String statusMessage)? onStatus,
  }) async {
    final stateFile = File(p.join(dstPackDir, _lightMountStateFileName));
    final v2State = _readLightMountStateV2(stateFile, dstPackDir);
    bool stateModified = v2State.migratedFromV1;
    bool allReused = true;
    int totalExtractedFiles = 0;
    int totalBytesWritten = 0;

    final hasAlreadyExtractedDelta = v2State.packs.values.any((entry) {
      final kind = (entry['packKind'] ?? '').toString().toLowerCase();
      final role = (entry['role'] ?? '').toString().toLowerCase();
      return role == 'delta' || kind == 'delta' || kind == 'mobile_delta';
    });

    for (int idx = 0; idx < sortedMetas.length; idx++) {
      final meta = sortedMetas[idx];
      final lowerName = meta.fileName.toLowerCase();
      final prevEntry = v2State.packs[lowerName];
      final prevMatches = !forceLightExtract &&
          prevEntry != null &&
          (prevEntry['size'] as num?)?.toInt() == meta.fileSize;

      bool lightIntact = false;
      if (prevMatches) {
        final expectUi = prevEntry['hasUiKit'] == true;
        final expectAudio = prevEntry['hasAudioKit'] == true;
        final expectConf = prevEntry['hasDataConf'] == true;
        lightIntact = (!expectUi ||
                Directory(p.join(dstPackDir, 'extracted_ui_kit'))
                    .existsSync()) &&
            (!expectAudio ||
                Directory(p.join(dstPackDir, 'extracted_audio_kit'))
                    .existsSync()) &&
            (!expectConf || File(p.join(dstPackDir, 'data.conf')).existsSync());
      }

      if (lightIntact && prevEntry != null) {
        onStatus?.call('REBINDING ${meta.fileName} (ZERO-COPY)...');
        if (prevEntry['archivePath'] != meta.archivePath) {
          prevEntry['archivePath'] = meta.archivePath;
          stateModified = true;
        }
        continue;
      }

      allReused = false;
      onStatus?.call('EXTRACTING LIGHT ASSETS (${meta.fileName})...');
      final reader = await ChupackZipReader.open(meta.archivePath);
      try {
        final hasUiKit =
            reader.listEntriesWithPrefix('extracted_ui_kit').isNotEmpty;
        final hasAudioKit =
            reader.listEntriesWithPrefix('extracted_audio_kit').isNotEmpty;
        final hasDataConf = reader.containsEntry('data.conf');

        // Delta/Custom packs overwrite only the specific light files they carry
        // (e.g. updated chusan_trans.txt / new stage DDS) without ever deleting
        // Base's extracted_ui_kit/ or extracted_audio_kit/. Base packs never
        // overwrite newer Delta light files if a Delta was already extracted.
        final bool overwriteExisting = (meta.isDelta || meta.isCustom)
            ? true
            : (!hasAlreadyExtractedDelta && !prevMatches);

        final report = await reader.extractLightAssetsTo(
          dstPackDir,
          overwriteExisting: overwriteExisting,
          excludeDataConf: true,
          onProgress: (done, total, currentPath) {
            final packSpan = 0.45 / sortedMetas.length;
            final ratio = total <= 0 ? 1.0 : (done / total).clamp(0.0, 1.0);
            _progress = PackImportProgress(
              stage: 'extracting_light',
              percent: 0.15 + idx * packSpan + ratio * packSpan,
              message:
                  'Extracting light assets (${meta.fileName} $done/$total): $currentPath',
              processedFiles: done,
              totalFiles: total,
            );
            notifyListeners();
          },
        );

        totalExtractedFiles += report.extractedFiles;
        totalBytesWritten += report.bytesWritten;

        v2State.packs[lowerName] = <String, dynamic>{
          'size': meta.fileSize,
          'mtimeMs': meta.mtimeMs,
          'packKind': meta.packKind,
          'role': meta.role.name,
          'version': meta.effectiveVersion.versionString,
          'archivePath': meta.archivePath,
          'hasUiKit': hasUiKit,
          'hasAudioKit': hasAudioKit,
          'hasDataConf': hasDataConf,
          'matchedEntries': report.matchedEntries,
          'bytesWritten': report.bytesWritten,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        };
        stateModified = true;
      } finally {
        await reader.close();
      }
    }

    // Synthesize `packs/data.conf` from the highest effective_version across
    // the entire mounted stack with monotonic non-regression protection!
    ChupackVersion? stackHighest;
    for (final meta in sortedMetas) {
      if (!meta.effectiveVersion.isNonZero) continue;
      if (stackHighest == null ||
          meta.effectiveVersion.compareTo(stackHighest) > 0) {
        stackHighest = meta.effectiveVersion;
      }
    }

    ChupackVersion? targetVersion = stackHighest;
    if (!allowVersionRollback &&
        v2State.highestDataConfVersion != null &&
        v2State.highestDataConfVersion!.isNonZero) {
      if (targetVersion == null ||
          v2State.highestDataConfVersion!.compareTo(targetVersion) > 0) {
        targetVersion = v2State.highestDataConfVersion;
      }
    }

    final dataConfFile = File(p.join(dstPackDir, 'data.conf'));
    if (targetVersion != null && targetVersion.isNonZero) {
      ChupackVersion? currentDiskConf;
      if (dataConfFile.existsSync()) {
        try {
          currentDiskConf =
              ChupackVersion.parseDataConf(dataConfFile.readAsStringSync());
        } catch (_) {}
      }
      final needsConfWrite = currentDiskConf == null ||
          currentDiskConf.compareTo(targetVersion) != 0 ||
          (currentDiskConf.name != targetVersion.name &&
              targetVersion.name.trim().isNotEmpty);
      if (needsConfWrite) {
        assertSafeWritablePath(dataConfFile.path);
        await dataConfFile.writeAsString(
          targetVersion.toDataConfString(),
          flush: true,
        );
      }
      if (v2State.highestDataConfVersion != targetVersion) {
        v2State.highestDataConfVersion = targetVersion;
        stateModified = true;
      }
    } else if (allowVersionRollback && sortedMetas.isEmpty) {
      if (v2State.highestDataConfVersion != null) {
        v2State.highestDataConfVersion = null;
        stateModified = true;
      }
      if (dataConfFile.existsSync()) {
        try {
          assertSafeWritablePath(dataConfFile.path);
          await dataConfFile.delete();
        } catch (_) {}
      }
    }

    if (stateModified) {
      await _writeLightMountStateV2(stateFile, v2State);
    }

    return (
      allReused: allReused,
      extractedFiles: totalExtractedFiles,
      bytesWritten: totalBytesWritten,
    );
  }

  /// On iOS, automatically discovers and zero-copy mounts ALL `.chupack`
  /// archives from BOTH:
  ///   (a) iOS Documents root (`On My iPhone/iPad -> ChuniMate`, Files App)
  ///   (b) App bundle `Payload/Runner.app/BundledPack/*.chupack`
  ///
  /// Deduplicates by normalized filename (`Documents/` wins over `BundledPack/`),
  /// keeps `BundledPack/` base available even when `Documents/` only contains a
  /// delta pack, auto-drops Starter when FullLibrary exists, sorts
  /// deterministically (`Base < Delta1 < Delta2`), heals rotated container
  /// UUIDs with 0 MB light-asset re-extraction, and triggers ONE `bridge.mount`.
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

    final docsDir = documentsDirOverride ?? storage.documentsDirectoryPath;
    final bundledDir =
        bundledPackDirOverride ?? defaultIosBundledPackDirPath();
    final searchDirs = <String>[
      if (docsDir != null && docsDir.trim().isNotEmpty) docsDir.trim(),
      if (bundledDir.trim().isNotEmpty) bundledDir.trim(),
    ];
    if (searchDirs.isEmpty) {
      return null;
    }

    final discovered = discoverExternalChupackFiles(searchDirs: searchDirs);
    if (discovered.isEmpty) {
      return null;
    }

    return syncDiscoveredChupacks(
      discovered,
      sourceLabel: 'iOS FILES',
      onStatus: onStatus,
    );
  }

  /// On Android, automatically discovers and zero-copy mounts ALL `.chupack`
  /// archives from:
  ///   (a) App-specific external packs directory
  ///       (`Android/data/com.chuniport.chuniport_mobile/files/ChuniMatePacks`)
  ///   (b) App documents directory (`storage.documentsDirectoryPath`).
  ///
  /// Deduplicates by normalized filename (`ChuniMatePacks/` > `Documents/`),
  /// auto-drops Starter when FullLibrary exists, sorts deterministically
  /// (`Base < Delta1 < Delta2`), and triggers ONE `bridge.mount`.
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

    return syncDiscoveredChupacks(
      discovered,
      sourceLabel: 'ANDROID FILES',
      onStatus: onStatus,
    );
  }

  static _LightMountStateV2 _readLightMountStateV2(
    File stateFile,
    String dstPackDir,
  ) {
    final state = _LightMountStateV2();
    if (!stateFile.existsSync()) {
      // Seed highestDataConfVersion from any existing packs/data.conf.
      final conf = File(p.join(dstPackDir, 'data.conf'));
      if (conf.existsSync()) {
        try {
          state.highestDataConfVersion =
              ChupackVersion.parseDataConf(conf.readAsStringSync());
        } catch (_) {}
      }
      return state;
    }
    try {
      final decoded = jsonDecode(stateFile.readAsStringSync());
      if (decoded is! Map) return state;
      final map = decoded.cast<String, dynamic>();
      final schemaVer = (map['schemaVersion'] as num?)?.toInt() ?? 1;
      if (schemaVer >= 2 && map['packs'] is Map) {
        final rawPacks = (map['packs'] as Map).cast<String, dynamic>();
        rawPacks.forEach((k, v) {
          if (v is Map) {
            state.packs[k.toString().toLowerCase()] =
                Map<String, dynamic>.from(v.cast<String, dynamic>());
          }
        });
        final parsedVer =
            ChupackVersion.tryParse(map['highestDataConfVersion']);
        final savedName = map['highestDataConfName']?.toString().trim();
        if (parsedVer != null) {
          state.highestDataConfVersion = (savedName != null && savedName.isNotEmpty)
              ? ChupackVersion(
                  name: savedName,
                  major: parsedVer.major,
                  minor: parsedVer.minor,
                  release: parsedVer.release,
                )
              : parsedVer;
        }
        if (map['disabledPacks'] is List) {
          for (final item in map['disabledPacks'] as List) {
            final lower = item.toString().trim().toLowerCase();
            if (lower.isNotEmpty) state.disabledPacks.add(lower);
          }
        }
      } else if (map['fileName'] is String) {
        // Migrate legacy v1 single-pack state without forcing re-extraction.
        final lowerName = map['fileName'].toString().trim().toLowerCase();
        if (lowerName.isNotEmpty) {
          state.packs[lowerName] = Map<String, dynamic>.from(map);
          state.migratedFromV1 = true;
        }
        final conf = File(p.join(dstPackDir, 'data.conf'));
        if (conf.existsSync()) {
          try {
            state.highestDataConfVersion =
                ChupackVersion.parseDataConf(conf.readAsStringSync());
          } catch (_) {}
        }
      }
    } catch (_) {}
    return state;
  }

  static Future<void> _writeLightMountStateV2(
    File stateFile,
    _LightMountStateV2 state,
  ) async {
    try {
      assertSafeWritablePath(stateFile.path);
      final payload = <String, dynamic>{
        'schemaVersion': _lightMountStateSchemaVersion,
        if (state.highestDataConfVersion != null &&
            state.highestDataConfVersion!.isNonZero) ...<String, dynamic>{
          'highestDataConfVersion':
              state.highestDataConfVersion!.toTupleList(),
          'highestDataConfName': state.highestDataConfVersion!.name,
        },
        'disabledPacks': state.disabledPacks.toList()..sort(),
        'packs': state.packs,
      };
      await stateFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(payload),
        flush: true,
      );
    } catch (_) {}
  }

  static bool _looksLikeZipArchive(File file) {
    try {
      if (file.lengthSync() < 22) return false;
      final raf = file.openSync(mode: FileMode.read);
      try {
        final magic = raf.readSync(4);
        return magic.length >= 2 && magic[0] == 0x50 && magic[1] == 0x4B;
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return false;
    }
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
      // Warm metadata cache for any mounted `.chupack` layers so UI role badges
      // and `hasMissingBaseWarning` have immediate accurate data.
      final cacheDir = _metaCacheDirOrNull();
      for (final path in activeMountedChupackPaths) {
        try {
          final meta = await readPackMeta(File(path), cacheDir: cacheDir);
          _mountedPackMetaByPath[p.normalize(path).toLowerCase()] = meta;
        } catch (_) {}
      }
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
  /// All valid external `.chupack` archives default to zero-copy Band 3
  /// (`pack_paths`) on Android, iOS, and Windows regardless of file size
  /// (eliminating the legacy `<128 MiB` Band 2 / Band 3 priority inversion bug).
  /// Only explicit `preferZeroCopy: false` (e.g. built-in 6-song APK starter)
  /// or legacy test mocks without Band 3 support extract to disk.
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
        final supportsBand3ZeroCopy =
            bridge is HybridChuniEngineBridge || bridge is DartFallbackEngine;
        useZeroCopy = supportsBand3ZeroCopy && _looksLikeZipArchive(srcFile);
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
    final beforeFingerprints = await _safeQuerySongFingerprints();
    final beforeSongIds = beforeFingerprints.keys.toSet();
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
      final afterFingerprints = await _safeQuerySongFingerprints();
      final afterSongIds = afterFingerprints.keys.toSet();

      final addedIds = afterSongIds.difference(beforeSongIds).toList()..sort();
      final removedIds = beforeSongIds.difference(afterSongIds).toList()..sort();
      final updatedIds = <int>[];
      for (final id in afterSongIds.intersection(beforeSongIds)) {
        if (afterFingerprints[id] != beforeFingerprints[id]) {
          updatedIds.add(id);
        }
      }
      updatedIds.sort();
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
        updatedSongIds: updatedIds,
        removedSongIds: removedIds,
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
    final beforeFingerprints = await _safeQuerySongFingerprints();
    final beforeSongIds = beforeFingerprints.keys.toSet();
    final beforeLayerKeys =
        (beforeInfo?.layers ?? const <VfsLayerInfo>[]).map((l) => '${l.id}|${l.path}').toSet();

    await storage.updateVfsMountConfig(nextConfig);
    final afterInfo = await mountCurrent();
    final afterFingerprints = await _safeQuerySongFingerprints();
    final afterSongIds = afterFingerprints.keys.toSet();

    final addedIds = afterSongIds.difference(beforeSongIds).toList()..sort();
    final removedIds = beforeSongIds.difference(afterSongIds).toList()..sort();
    final updatedIds = <int>[];
    for (final id in afterSongIds.intersection(beforeSongIds)) {
      if (afterFingerprints[id] != beforeFingerprints[id]) {
        updatedIds.add(id);
      }
    }
    updatedIds.sort();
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
      updatedSongIds: updatedIds,
      removedSongIds: removedIds,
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

  Future<Map<int, String>> _safeQuerySongFingerprints() async {
    if (versionInfo == null) return <int, String>{};
    try {
      final songs = await bridge.queryCatalog(includeLocked: true);
      final out = <int, String>{};
      for (final s in songs) {
        final fumenKeys = s.fumens.keys.toList()..sort();
        final fumenBuf = StringBuffer();
        for (final k in fumenKeys) {
          final f = s.fumens[k]!;
          fumenBuf.write(
            '$k:${f.enabled ? 1 : 0}:${f.level}.${f.levelDecimal}:${f.c2sRelPath};',
          );
        }
        out[s.musicId] =
            '${s.title}|${s.artist}|${s.enableUltima}|${s.jacketRelPath}|${s.cueId}|${s.layerSource}|$fumenBuf';
      }
      return out;
    } catch (_) {
      return <int, String>{};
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

class _LightMountStateV2 {
  ChupackVersion? highestDataConfVersion;
  final Set<String> disabledPacks = <String>{};
  final Map<String, Map<String, dynamic>> packs =
      <String, Map<String, dynamic>>{};
  bool migratedFromV1 = false;
}
