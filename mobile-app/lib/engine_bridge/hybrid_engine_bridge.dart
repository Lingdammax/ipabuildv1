import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../core_types/interfaces.dart';
import '../core_types/models.dart';
import '../features/chupack_zip_reader.dart';
import 'dart_fallback_engine.dart';
import 'judge_session_dart.dart';
import 'native_ffi_loader.dart';

/// Zero-wait dual-mode hot-switching engine bridge implementing [ChuniEngineBridge].
///
/// Routes each capability at per-symbol granularity to the native Rust FFI SDK
/// (`chuni_core.dll` / `libchuni_core.so` / `DynamicLibrary.process()`) whenever
/// that symbol is loaded, and seamlessly degrades to [DartFallbackEngine] for
/// any missing symbol or runtime error without crashing.
///
/// Supports progressive M1 -> M2 -> M3 integration, live [reloadNativeLibrary]
/// hot-reloading, and full bidirectional schema translation with Rust Core SDK v1.
class HybridChuniEngineBridge implements ChuniEngineBridge {
  HybridChuniEngineBridge({
    NativeFfiLoader? nativeLoader,
    DartFallbackEngine? fallbackEngine,
    String? overrideNativeLibraryPath,
  })  : _native = nativeLoader ??
            NativeFfiLoader(overrideLibraryPath: overrideNativeLibraryPath),
        _fallback = fallbackEngine ?? DartFallbackEngine();

  final NativeFfiLoader _native;
  final DartFallbackEngine _fallback;

  int _nativeVfsHandle = 0;
  VfsVersionInfo? _versionInfo;

  String? _lastMateRoot;
  String? _lastPackDir;
  List<String>? _lastExtraLayers;
  bool _hasMounted = false;

  /// Caches raw Rust chart JSON returned by `chuni_chart_load` keyed by
  /// `(musicId, diffIdx)` so `chuni_session_create` receives Rust's native schema.
  final Map<String, String> _rawNativeChartJson = <String, String>{};
  final Map<int, SongEntry> _nativeSongCache = <int, SongEntry>{};
  JudgeTimingConfig _loadedJudgeTiming = const JudgeTimingConfig();
  String? _loadedJudgeTimingIniText;

  NativeFfiLoader get nativeLoader => _native;
  DartFallbackEngine get fallbackEngine => _fallback;
  JudgeTimingConfig get loadedJudgeTiming => _loadedJudgeTiming;
  String? get loadedJudgeTimingIniText => _loadedJudgeTimingIniText;
  List<String> get loadedNativeSymbols => _native.loadedSymbols;
  bool get hasNativeVfsHandle => _nativeVfsHandle > 0;

  /// Strips the 100% dead `[OFFSET].JUDGE (+0xb08)` INI key so neither Dart
  /// fallback nor legacy helpers ever read it (`chusanApp.exe` zero-read invariant).
  static String _stripDeadOffsetJudgeFromIni(String iniText) {
    final out = StringBuffer();
    bool inOffsetSection = false;
    for (final rawLine in iniText.split(RegExp(r'\r?\n'))) {
      final trimmed = rawLine.trim();
      if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
        final sec =
            trimmed.substring(1, trimmed.length - 1).trim().toUpperCase();
        inOffsetSection = sec == 'OFFSET';
        out.writeln(rawLine);
        continue;
      }
      if (inOffsetSection) {
        final eq = trimmed.indexOf('=');
        if (eq > 0 && trimmed.substring(0, eq).trim().toUpperCase() == 'JUDGE') {
          continue;
        }
      }
      out.writeln(rawLine);
    }
    return out.toString();
  }

  @override
  VfsVersionInfo? get versionInfo => _versionInfo;

  @override
  bool get isUsingNativeFfi => _native.hasAnyOperationalSymbol;

  /// Hot-reloads the native FFI shared library at runtime (e.g., after M1->M2->M3
  /// binary drop-in or hot-patch). Re-mounts native VFS automatically if already mounted.
  Future<bool> reloadNativeLibrary({String? overridePath}) async {
    if (_nativeVfsHandle > 0) {
      _native.vfsUnmount(_nativeVfsHandle);
      _nativeVfsHandle = 0;
    }
    _rawNativeChartJson.clear();
    _nativeSongCache.clear();

    final loaded = _native.reloadLibrary(overridePath: overridePath);
    if (_hasMounted) {
      await mount(
        mateRoot: _lastMateRoot,
        packDir: _lastPackDir,
        extraLayers: _lastExtraLayers,
      );
    }
    return loaded;
  }

  Future<void> _ensureFallbackMounted() async {
    if (!_fallback.isMounted) {
      await _fallback.mount(
        mateRoot: _lastMateRoot,
        packDir: _lastPackDir,
        extraLayers: _lastExtraLayers,
      );
    }
  }

  /// Builds the exact `VfsMountConfig` JSON required by Rust `chuni_vfs_mount`.
  Future<Map<String, dynamic>> _buildNativeMountConfig({
    String? mateRoot,
    String? packDir,
    List<String>? extraLayers,
  }) async {
    String? baseDataDir;
    String? optionDir;
    final resolvedExtras = <String>[];
    final resolvedPacks = <String>[];
    final seenExtras = <String>{};
    final seenPacks = <String>{};

    void addExtraDir(String dirPath) {
      final key = p.normalize(dirPath).toLowerCase();
      if (seenExtras.add(key)) {
        resolvedExtras.add(dirPath);
      }
    }

    void addPackFile(String filePath) {
      final key = p.normalize(filePath).toLowerCase();
      if (seenPacks.add(key)) {
        resolvedPacks.add(filePath);
      }
    }

    if (mateRoot != null && mateRoot.isNotEmpty) {
      final a000 = Directory(p.join(mateRoot, 'data', 'A000'));
      if (await a000.exists()) {
        baseDataDir = a000.path;
      } else if (await Directory(p.join(mateRoot, 'music')).exists()) {
        baseDataDir = mateRoot;
      }
      final opt = Directory(p.join(mateRoot, 'bin', 'option'));
      if (await opt.exists()) {
        optionDir = opt.path;
      }
    }

    // Add packDir light-asset / previously extracted layers BEFORE explicit
    // extraLayers / `.chupack` archives so directly mounted `.chupack` archives
    // always take higher priority than stale or partial leftovers in packDir.
    final disabledPacks = readDisabledPackFileNames(packDir);
    if (packDir != null && packDir.isNotEmpty) {
      final pd = Directory(packDir);
      if (await pd.exists()) {
        if (await Directory(p.join(pd.path, 'music')).exists() ||
            await File(p.join(pd.path, 'data.conf')).exists() ||
            await Directory(p.join(pd.path, 'extracted_audio_kit')).exists() ||
            await Directory(p.join(pd.path, 'extracted_ui_kit')).exists()) {
          addExtraDir(pd.path);
        }
        final subDirs = <Directory>[];
        await for (final entity in pd.list(followLinks: false)) {
          if (entity is Directory) {
            final name = p.basename(entity.path);
            if (name == 'music' ||
                name == 'cueFile' ||
                name == '.vfs_cache' ||
                name.startsWith('.')) {
              continue;
            }
            if (await Directory(p.join(entity.path, 'music')).exists() ||
                await File(p.join(entity.path, 'data.conf')).exists()) {
              subDirs.add(entity);
            }
          } else if (entity is File &&
              entity.path.toLowerCase().endsWith('.chupack')) {
            final lowerName = p.basename(entity.path).toLowerCase();
            if (!disabledPacks.contains(lowerName)) {
              addPackFile(entity.path);
            }
          }
        }
        subDirs.sort((a, b) => compareNaturalFileName(
              p.basename(a.path),
              p.basename(b.path),
            ));
        for (final dir in subDirs) {
          addExtraDir(dir.path);
        }
      }
    }

    // Explicit extraLayers: route `.chupack` files to `pack_paths` (Band 3)
    // and directories to `extra_layers` (Band 2), silently skipping stale/
    // missing paths (e.g. rotated iOS container UUIDs) so mount never fails.
    if (extraLayers != null) {
      for (final raw in extraLayers) {
        final trimmed = raw.trim();
        if (trimmed.isEmpty) continue;
        final lower = trimmed.toLowerCase();
        if (lower.endsWith('.chupack')) {
          if (await File(trimmed).exists()) {
            addPackFile(trimmed);
          }
        } else if (await Directory(trimmed).exists()) {
          addExtraDir(trimmed);
        } else if (await File(trimmed).exists()) {
          addExtraDir(trimmed);
        }
      }
    }

    // Deterministic multi-pack overlay order (Track A §4.2 Point 2):
    // Tier 0 starter < Tier 1 base < Tier 2 delta (effectiveVersion asc) < Tier 3 custom.
    final Directory? metaCacheDir =
        (packDir != null && packDir.isNotEmpty) ? Directory(packDir) : null;
    final sortedPacks = resolvedPacks.length > 1
        ? await sortChupackPaths(resolvedPacks, cacheDir: metaCacheDir)
        : resolvedPacks;

    return <String, dynamic>{
      'base_data_dir': ?baseDataDir,
      'option_dir': ?optionDir,
      'extra_layers': resolvedExtras,
      'pack_paths': sortedPacks,
      // Also preserve camelCase aliases for mocks / custom loaders.
      'mateRoot': ?mateRoot,
      'packDir': ?packDir,
    };
  }

  @override
  Future<VfsVersionInfo> mount({
    String? mateRoot,
    String? packDir,
    List<String>? extraLayers,
  }) async {
    _lastMateRoot = mateRoot;
    _lastPackDir = packDir;
    _lastExtraLayers = extraLayers == null ? null : List<String>.from(extraLayers);
    _hasMounted = true;
    _rawNativeChartJson.clear();
    _nativeSongCache.clear();
    _loadedJudgeTiming = const JudgeTimingConfig();
    _loadedJudgeTimingIniText = null;

    // Load `<mateRoot>/bin/JudgeTiming.ini` read-only once on mount, stripping
    // the dead `[OFFSET].JUDGE` key and keeping the raw INI text so each session
    // resolves authentic `EASY`/`HARD` profiles and course overrides cleanly.
    if (mateRoot != null && mateRoot.isNotEmpty) {
      final timingFile = File(p.join(mateRoot, 'bin', 'JudgeTiming.ini'));
      if (await timingFile.exists()) {
        try {
          final rawIni = await timingFile.readAsString();
          final sanitizedIni = _stripDeadOffsetJudgeFromIni(rawIni);
          _loadedJudgeTimingIniText = sanitizedIni;
          _loadedJudgeTiming = JudgeTimingConfig.fromIni(sanitizedIni);
        } catch (_) {
          // Keep authentic 60Hz-derived defaults if unreadable.
        }
      }
    }

    if (_nativeVfsHandle > 0) {
      _native.vfsUnmount(_nativeVfsHandle);
      _nativeVfsHandle = 0;
    }

    VfsVersionInfo? nativeInfo;
    if (_native.hasVfsMount) {
      try {
        final cfg = await _buildNativeMountConfig(
          mateRoot: mateRoot,
          packDir: packDir,
          extraLayers: extraLayers,
        );
        final libPath = _native.loadedLibraryPath;
        final int handle;
        if (_native.runtimeType == NativeFfiLoader &&
            libPath != null &&
            libPath.isNotEmpty) {
          final isolateOverride =
              libPath == 'DynamicLibrary.process()' ? null : libPath;
          // Execute multi-GB ZIP64 Central Directory & XML indexing on a
          // worker isolate so the Flutter UI thread / splash progress bar
          // stays 100% responsive on iOS/Android.
          handle = await Isolate.run<int>(() {
            final workerLoader = NativeFfiLoader(
              overrideLibraryPath: isolateOverride,
            );
            return workerLoader.vfsMount(cfg);
          });
        } else {
          handle = _native.vfsMount(cfg);
        }
        if (handle > 0) {
          _nativeVfsHandle = handle;
          if (_native.hasVfsVersionInfo) {
            final raw = _native.vfsVersionInfoJson(handle);
            if (raw != null && raw.isNotEmpty) {
              final parsed = _parseNativeVersionInfo(raw);
              if (parsed != null && parsed.totalSongs > 0) {
                nativeInfo = parsed;
              }
            }
          }
        }
      } catch (_) {
        _nativeVfsHandle = 0;
      }
    }

    if (nativeInfo != null) {
      _versionInfo = nativeInfo;
      return nativeInfo;
    }

    // Mount pure Dart fallback when native VFS mount/version_info is unavailable
    // or when no local assets exist (so demo catalog is served gracefully).
    final fallbackInfo = await _fallback.mount(
      mateRoot: mateRoot,
      packDir: packDir,
      extraLayers: extraLayers,
    );

    _versionInfo = VfsVersionInfo(
      gameName: fallbackInfo.gameName,
      verMajor: fallbackInfo.verMajor,
      verMinor: fallbackInfo.verMinor,
      verRelease: fallbackInfo.verRelease,
      totalSongs: fallbackInfo.totalSongs,
      engineBackend: isUsingNativeFfi
          ? EngineBackendKind.nativeFfi
          : EngineBackendKind.dartFallback,
      loadedNativeSymbols: _native.loadedSymbols,
      layers: fallbackInfo.layers,
    );
    return _versionInfo!;
  }

  @override
  Future<List<SongEntry>> queryCatalog({
    String? search,
    String? genre,
    String? versionTag,
    double? minConst,
    double? maxConst,
    bool includeLocked = true,
  }) async {
    if (_nativeVfsHandle > 0 && _native.hasCatalogQuery) {
      try {
        final raw = _native.catalogQueryJson(_nativeVfsHandle, <String, dynamic>{
          // Rust M1 schema keys
          'query': ?search,
          'min_constant': ?minConst,
          'max_constant': ?maxConst,
          'include_locked': includeLocked,
          // Compatibility aliases
          'search': ?search,
          'genre': ?genre,
          'version_tag': ?versionTag,
        });
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          final list = decoded is List
              ? decoded
              : (decoded is Map<String, dynamic>
                  ? (decoded['songs'] ?? decoded['items'] ?? const []) as List
                  : const []);
          final parsedSongs = list
              .whereType<Map<String, dynamic>>()
              .map(_parseNativeSongEntry)
              .toList();

          for (final s in parsedSongs) {
            _nativeSongCache[s.musicId] = s;
          }

          // Apply client-side filters for fields Rust filter may not filter yet
          // (e.g. genre, versionTag, includeLocked) so query semantics are exact.
          final g = genre?.trim().toLowerCase() ?? '';
          final v = versionTag?.trim().toLowerCase() ?? '';
          final filtered = parsedSongs.where((song) {
            if (!includeLocked && song.firstLock) return false;
            if (g.isNotEmpty && g != 'all') {
              final sg = song.genre.toLowerCase();
              final tg = song.translatedGenre?.toLowerCase() ?? '';
              if (sg != g && tg != g) return false;
            }
            if (v.isNotEmpty && v != 'all') {
              if (!song.versionTag.toLowerCase().contains(v)) return false;
            }
            return true;
          }).toList();
          return filtered;
        }
      } catch (_) {
        // Fall through to pure Dart fallback seamlessly.
      }
    }

    await _ensureFallbackMounted();
    return _fallback.queryCatalog(
      search: search,
      genre: genre,
      versionTag: versionTag,
      minConst: minConst,
      maxConst: maxConst,
      includeLocked: includeLocked,
    );
  }

  @override
  Future<CompiledChart> loadChart(
    int musicId,
    int diffIdx, {
    bool mirror = false,
  }) async {
    if (_nativeVfsHandle > 0 && _native.hasChartLoad) {
      try {
        final raw = _native.chartLoadJson(_nativeVfsHandle, musicId, diffIdx, {
          'mirror': mirror,
        });
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            _rawNativeChartJson['$musicId:$diffIdx'] = raw;
            return _parseNativeCompiledChart(
              decoded,
              fallbackSong: _nativeSongCache[musicId],
            );
          }
        }
      } catch (_) {
        // Fall through to pure Dart parser seamlessly.
      }
    }

    await _ensureFallbackMounted();
    return _fallback.loadChart(musicId, diffIdx, mirror: mirror);
  }

  @override
  Future<ChuniJudgeSession> createSession(
    CompiledChart chart, {
    Map<String, dynamic>? judgeConfig,
  }) async {
    double readNum(String k1, String k2, [double fallback = 0.0]) {
      final v = judgeConfig?[k1] ?? judgeConfig?[k2];
      return v is num ? v.toDouble() : fallback;
    }

    final rawDiff = judgeConfig?['diff_idx'] ?? judgeConfig?['diffIdx'] ?? chart.diffIdx;
    final diffIdx = (rawDiff is num ? rawDiff.toInt() : chart.diffIdx).clamp(0, 5);
    final isCustom =
        (judgeConfig?['is_custom'] ?? judgeConfig?['isCustom'] ?? false) == true;
    final is120Hz =
        (judgeConfig?['is_120hz'] ?? judgeConfig?['is120Hz'] ?? true) == true;
    final autoPlayRequested =
        (judgeConfig?['auto_play'] ?? judgeConfig?['autoPlay'] ?? false) == true;

    // Timing A (`play_timing_offset_ms`): shifts visual + judge + Answer Sound.
    final rawPlayTiming =
        readNum('play_timing_offset_ms', 'playTimingOffsetMs', 0.0);
    final rawAudioOffset = readNum('audio_offset_ms', 'audioOffsetMs', 0.0);
    final playTimingOffsetMs =
        rawPlayTiming != 0.0 ? rawPlayTiming : rawAudioOffset;

    // Timing B (`judge_timing_offset_ms`): shifts judgement windows & AutoPlay only.
    final rawJudgeTiming =
        readNum('judge_timing_offset_ms', 'judgeTimingOffsetMs', 0.0);
    final rawJudgeOffset = readNum('judge_offset_ms', 'judgeOffsetMs', 0.0);
    final judgeTimingOffsetMs =
        rawJudgeTiming != 0.0 ? rawJudgeTiming : rawJudgeOffset;

    // Combine base `<mateRoot>/bin/JudgeTiming.ini` + optional course INI override
    // (either plaintext `ini_override_text` or file `judgeTimingIniPath`),
    // strictly stripping the dead `[OFFSET].JUDGE` field.
    final iniChunks = <String>[];
    if (_loadedJudgeTimingIniText != null &&
        _loadedJudgeTimingIniText!.trim().isNotEmpty) {
      iniChunks.add(_loadedJudgeTimingIniText!.trim());
    }
    final iniPath = (judgeConfig?['judge_timing_ini_path'] ??
        judgeConfig?['judgeTimingIniPath']) as String?;
    if (iniPath != null && iniPath.trim().isNotEmpty) {
      final iniFile = File(iniPath.trim());
      if (await iniFile.exists()) {
        try {
          final fileText = _stripDeadOffsetJudgeFromIni(
            await iniFile.readAsString(),
          ).trim();
          if (fileText.isNotEmpty) iniChunks.add(fileText);
        } catch (_) {}
      }
    }
    final inlineIni = (judgeConfig?['ini_override_text'] ??
        judgeConfig?['iniOverrideText']) as String?;
    if (inlineIni != null && inlineIni.trim().isNotEmpty) {
      final cleaned = _stripDeadOffsetJudgeFromIni(inlineIni).trim();
      if (cleaned.isNotEmpty) iniChunks.add(cleaned);
    }
    final String? combinedIniOverrideText =
        iniChunks.isNotEmpty ? iniChunks.join('\n') : null;

    // Authentic `chusanApp.exe` difficulty split (`0x00b703f0`, `0x00b43596`):
    // `diff_idx < 2 || is_custom` -> EASY (±6F), `EXP/MAS/ULT/WE` -> HARD (±5F).
    final useHardProfile = diffIdx >= 2 && !isCustom;
    JudgeTimingConfig baseTiming;
    if (combinedIniOverrideText != null) {
      baseTiming = JudgeTimingConfig.fromIni(
        combinedIniOverrideText,
        hardMode: useHardProfile,
        judgeOffsetMs: judgeTimingOffsetMs,
        autoPlay: autoPlayRequested,
      );
    } else if (useHardProfile) {
      const hard5FMs = 500.0 / 6.0; // 83.333333 ms (±5.0F @ 60Hz)
      baseTiming = JudgeTimingConfig(
        aMs: hard5FMs,
        mMs: hard5FMs,
        exTapMs: hard5FMs,
        judgeOffsetMs: judgeTimingOffsetMs,
        autoPlay: autoPlayRequested,
      );
    } else {
      baseTiming = JudgeTimingConfig(
        judgeOffsetMs: judgeTimingOffsetMs,
        autoPlay: autoPlayRequested,
      );
    }
    final timingCfg = JudgeTimingConfig.fromMap(
      judgeConfig == null
          ? null
          : <String, dynamic>{
              ...judgeConfig,
              'judgeOffsetMs': judgeTimingOffsetMs,
              'autoPlay': autoPlayRequested,
            },
      base: baseTiming,
    );

    // Pass ALL sessions (including `auto_play: true`) straight through to native
    // Rust `chuni_session_create` — never silently downgrade AutoPlay to Dart!
    if (_native.hasJudgeSession) {
      try {
        final rawNativeChart =
            _rawNativeChartJson['${chart.musicId}:${chart.diffIdx}'];
        final chartJsonToSend =
            rawNativeChart ?? encodeChartForNativeSession(chart);
        final skillGaugeMode = (judgeConfig?['skill_gauge_mode'] ??
                judgeConfig?['skillGaugeMode'] ??
                'normal')
            .toString();
        final laneTolHalfUnits = ((judgeConfig?['lane_tolerance_half_units'] ??
                judgeConfig?['laneToleranceHalfUnits'] ??
                0) as num)
            .toInt();
        final Map<String, dynamic> nativeJudgeCfg =
            (judgeConfig != null && judgeConfig.containsKey('tap'))
                ? Map<String, dynamic>.from(judgeConfig)
                : Map<String, dynamic>.from(
                    timingCfg.toNativeJudgeConfigJson(
                      skillGaugeMode: skillGaugeMode,
                      audioOffsetMs: playTimingOffsetMs,
                      laneToleranceHalfUnits: laneTolHalfUnits,
                    ),
                  );
        nativeJudgeCfg['diff_idx'] = diffIdx;
        nativeJudgeCfg['is_custom'] = isCustom;
        nativeJudgeCfg['is_120hz'] = is120Hz;
        nativeJudgeCfg['play_timing_offset_ms'] = playTimingOffsetMs;
        nativeJudgeCfg['judge_timing_offset_ms'] = judgeTimingOffsetMs;
        nativeJudgeCfg['audio_offset_ms'] = playTimingOffsetMs;
        nativeJudgeCfg['judge_offset_ms'] = judgeTimingOffsetMs;
        nativeJudgeCfg['auto_play'] = autoPlayRequested;
        if (combinedIniOverrideText != null) {
          nativeJudgeCfg['ini_override_text'] = combinedIniOverrideText;
        }

        final handle = _native.sessionCreate(chartJsonToSend, nativeJudgeCfg);
        if (handle > 0) {
          final preferBinaryStep = (judgeConfig?['prefer_binary_step'] ??
                  judgeConfig?['preferBinaryStep'] ??
                  true) !=
              false;
          return ChartAwareNativeJudgeSession(
            loader: _native,
            sessionHandle: handle,
            chart: chart,
            holdGraceMs: timingCfg.holdGraceMs,
            timingConfig: timingCfg,
            preferBinaryStep: preferBinaryStep,
          );
        }
      } catch (_) {
        // Fall through to pure Dart session.
      }
    }

    final fallbackConfig = <String, dynamic>{
      ...?judgeConfig,
      'diffIdx': diffIdx,
      'diff_idx': diffIdx,
      'isCustom': isCustom,
      'is_custom': isCustom,
      'is120Hz': is120Hz,
      'is_120hz': is120Hz,
      'playTimingOffsetMs': playTimingOffsetMs,
      'play_timing_offset_ms': playTimingOffsetMs,
      'audioOffsetMs': playTimingOffsetMs,
      'audio_offset_ms': playTimingOffsetMs,
      'judgeTimingOffsetMs': judgeTimingOffsetMs,
      'judge_timing_offset_ms': judgeTimingOffsetMs,
      'judgeOffsetMs': judgeTimingOffsetMs,
      'judge_offset_ms': judgeTimingOffsetMs,
      'autoPlay': autoPlayRequested,
      'auto_play': autoPlayRequested,
      if (combinedIniOverrideText != null) ...<String, dynamic>{
        'iniOverrideText': combinedIniOverrideText,
        'ini_override_text': combinedIniOverrideText,
      },
    };
    return _fallback.createSession(chart, judgeConfig: fallbackConfig);
  }

  /// Serializes a Dart [CompiledChart] into Rust `chuni_types::CompiledChart`
  /// JSON so synthetic or Dart-parsed charts can instantiate native Rust
  /// `chuni_session_create` sessions directly.
  static String encodeChartForNativeSession(CompiledChart chart) {
    String nativeKind(NoteType t) => switch (t) {
          NoteType.tap => 'tap',
          NoteType.exTap => 'ex_tap',
          NoteType.flick => 'flick',
          NoteType.damage => 'mine',
          NoteType.hold => 'hold',
          NoteType.slide || NoteType.slideCurve => 'slide',
          NoteType.airUp => 'air_up',
          NoteType.airDown => 'air_down',
          NoteType.airUpLeft => 'air_up_left',
          NoteType.airUpRight => 'air_up_right',
          NoteType.airDownLeft => 'air_down_left',
          NoteType.airDownRight => 'air_down_right',
          NoteType.airHold => 'air_hold',
          NoteType.airAction => 'air_action',
        };

    final bpm = chart.baseBpm > 0 ? chart.baseBpm : 150.0;
    final notesJson = chart.notes.map((n) {
      final path = n.slidePoints
          .map((pt) => <String, dynamic>{
                'abs_tick': pt.timeMs.round(),
                'time_ms': pt.timeMs,
                'lane': pt.lane,
                'width': pt.width,
                'is_curve': pt.isCurve,
                'height': 0.0,
                'hi_speed_group': pt.hiSpeedGroup,
                'scroll_speed': pt.scrollSpeed,
              })
          .toList();
      final isAirSolid = n.isAirCrush && n.isDecorativeAirCrush;
      final kindStr = n.isAirCrush ? 'air_crush' : nativeKind(n.type);
      final rawOpcode = n.isAirCrush
          ? (isAirSolid ? 'ASO' : 'ALD')
          : switch (n.type) {
              NoteType.exTap => 'CHR',
              NoteType.hold => n.isHeavenHold
                  ? (n.isEx ? 'HHX' : 'HHD')
                  : (n.isEx ? 'HXD' : 'HLD'),
              NoteType.slide => n.isEx ? 'SXD' : 'SLD',
              NoteType.slideCurve => n.isEx ? 'SXC' : 'SLC',
              NoteType.airHold => n.isAirSlide
                  ? (n.hasEndAction ? 'ASD' : 'ASC')
                  : (n.hasEndAction ? 'AHD' : 'AHX'),
              _ => nativeKind(n.type).toUpperCase(),
            };
      final progTicksJson = n.progJudgeTicks
          .map((pt) => <String, dynamic>{
                'abs_tick': pt.absTick,
                'time_ms': pt.timeMs,
                'kind': pt.kind,
                'is_judge': pt.isJudge,
              })
          .toList();
      return <String, dynamic>{
        'id': n.id,
        'kind': kindStr,
        'measure': 0,
        'tick': 0,
        'abs_tick': n.timeMs.round(),
        'time_ms': n.timeMs,
        'end_abs_tick': n.effectiveEndMs.round(),
        'end_time_ms': n.effectiveEndMs,
        'lane': n.lane,
        'width': n.width,
        'height': 0.0,
        'raw_opcode': rawOpcode,
        'judge_ticks_ms': n.tickTimesMs,
        'path': path,
        'parent_id': n.parentNoteId,
        'hi_speed_group': n.hiSpeedGroup,
        'scroll_speed': n.scrollSpeed,
        'is_heaven_hold': n.isHeavenHold,
        'is_air_slide': n.isAirSlide,
        'is_air_solid': isAirSolid,
        'prog_judge_ticks': progTicksJson,
        'has_end_action': n.hasEndAction,
        'air_parent_kind':
            n.airParentType != null ? nativeKind(n.airParentType!) : null,
        'slide_group': n.slideGroup,
      };
    }).toList();

    final speedEventsJson = chart.speedEvents
        .map((e) => <String, dynamic>{
              'measure': 0,
              'tick': 0,
              'abs_tick': e.timeMs.round(),
              'time_ms': e.timeMs,
              'duration_ticks': e.durationMs.round(),
              'duration_ms': e.durationMs,
              'speed': e.speedMultiplier,
              'hi_speed_group': e.hiSpeedGroup,
            })
        .toList();

    return jsonEncode(<String, dynamic>{
      'meta': <String, dynamic>{
        'music_id': chart.musicId,
        'diff_idx': chart.diffIdx,
        'version': '1.08.00',
        'creator': chart.creator,
        'bpm_def': <double>[bpm, bpm, bpm, bpm],
        'met_def': const <int>[4, 4],
        'resolution': chart.resolution,
        'click_def': chart.resolution,
        'progjudge_bpm': 240.0,
        'progjudge_aer': 0.999,
        'tutorial': chart.isTutorial,
        'total_judge_count': chart.totalComboWeight,
        'duration_ms': chart.durationMs,
        'constant': chart.constant,
      },
      'bpm_segments': const <dynamic>[],
      'meter_segments': const <dynamic>[],
      'speed_events': speedEventsJson,
      'notes': notesJson,
      'warnings': const <String>[],
      'is_tutorial': chart.isTutorial,
    });
  }

  @override
  Future<DecodedRgbaImage?> decodeImage(String vfsRelPath) async {
    if (_nativeVfsHandle > 0 && _native.hasMediaDecodeImage) {
      try {
        final normalized =
            vfsRelPath.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
        final img = _native.mediaDecodeImage(_nativeVfsHandle, normalized);
        if (img != null) return img;

        // If caller passed `data/A000/...` (e.g. stage/ddsImage), strip the
        // `data/Axxx/` prefix so native VFS decodes it at Rust speed.
        final match = RegExp(r'^data/[Aa][^/]+/(.+)$').firstMatch(normalized);
        if (match != null) {
          final strippedImg =
              _native.mediaDecodeImage(_nativeVfsHandle, match.group(1)!);
          if (strippedImg != null) return strippedImg;
        }
      } catch (_) {
        // Fall through to pure Dart DDS/PNG decoder (also handles mateRoot/data/dds/...).
      }
    }

    await _ensureFallbackMounted();
    return _fallback.decodeImage(vfsRelPath);
  }

  /// Convenience wrapper for M3+ negative-cueId SFX transcode (`-(sfxCueId + 1)`).
  Future<String?> transcodeSfxAudioToWav(int sfxCueId, String outWavPath) {
    return transcodeAudioToWav(
      NativeFfiLoader.encodeSfxCueId(sfxCueId),
      outWavPath,
    );
  }

  @override
  Future<String?> transcodeAudioToWav(int cueId, String outWavPath) async {
    if (_nativeVfsHandle > 0 && _native.hasMediaTranscodeAudio) {
      try {
        final handle = _nativeVfsHandle;
        final libPath = _native.loadedLibraryPath;
        final int rc;
        if (_native.runtimeType == NativeFfiLoader &&
            libPath != null &&
            libPath.isNotEmpty) {
          final isolateOverride =
              libPath == 'DynamicLibrary.process()' ? null : libPath;
          // Execute Symphonia/vgmstream transcoding on a worker isolate so
          // multi-megabyte audio decodes never stall the Flutter UI thread or
          // trigger Android ANRs on song entry.
          rc = await Isolate.run<int>(() {
            final workerLoader = NativeFfiLoader(
              overrideLibraryPath: isolateOverride,
            );
            return workerLoader.mediaTranscodeAudioToPath(
              handle,
              cueId,
              outWavPath,
            );
          });
        } else {
          rc = _native.mediaTranscodeAudioToPath(
            handle,
            cueId,
            outWavPath,
          );
        }
        if (rc == 0) return outWavPath;
      } catch (_) {
        // Fall through to pure Dart fallback.
      }
    }

    await _ensureFallbackMounted();
    return _fallback.transcodeAudioToWav(cueId, outWavPath);
  }

  @override
  Future<SegatoolsConfig> loadSegatools(String iniPath) async {
    if (_native.hasNetLoadSegatools) {
      try {
        final raw = _native.netLoadSegatoolsJson(iniPath);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            return _parseNativeSegatoolsConfig(decoded, iniPath);
          }
        }
      } catch (_) {
        // Fall through to pure Dart INI parser.
      }
    }

    return _fallback.loadSegatools(iniPath);
  }

  @override
  Future<Map<String, dynamic>> netRequest(
    SegatoolsConfig profile,
    String action,
    Map<String, dynamic> payload,
  ) async {
    final isLocalDbAction = action == 'get_offline_status' ||
        action == 'flush_offline_queue';
    if ((profile.networkSyncMode != NetworkSyncMode.offlineLocalOnly ||
            isLocalDbAction) &&
        _native.hasNetRequest) {
      try {
        final nativeProfile = _toNativeSegatoolsProfile(profile, payload);
        final raw = _native.netRequestJson(nativeProfile, action, payload);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) return decoded;
        }
      } catch (_) {
        // Fall through to pure Dart network handler.
      }
    }

    return _fallback.netRequest(profile, action, payload);
  }

  Map<String, dynamic> _toNativeSegatoolsProfile(
    SegatoolsConfig profile,
    Map<String, dynamic> payload,
  ) {
    final defaultServer = profile.dnsDefault.isNotEmpty &&
            profile.customServerPort != 80 &&
            !profile.dnsDefault.contains(':')
        ? '${profile.dnsDefault}:${profile.customServerPort}'
        : profile.dnsDefault;
    return <String, dynamic>{
      'ini_path': profile.rawIniPath,
      'default_server': defaultServer,
      'aime_host': profile.aimeDbHost,
      'aime_port': 22345,
      'keychip_id': profile.keychipId,
      'subnet': profile.subnet,
      'felica_access_code': profile.felicaIdm.isNotEmpty
          ? profile.felicaIdm
          : profile.accessCode20,
      'offline_db_path': payload['offline_db_path'] ?? payload['offlineDbPath'],
      'network_codec_path': profile.networkCodecJsonPath.isNotEmpty
          ? profile.networkCodecJsonPath
          : null,
      'raw_sections': <String, Map<String, String>>{
        'vfs': {
          'amfs': profile.amfsPath,
          'option': profile.optionPath,
          'appdata': profile.appdataPath,
        },
        'dns': {
          'default': defaultServer,
          'AimeDB': profile.aimeDbHost,
        },
        'netenv': {'enable': profile.netenvEnabled ? '1' : '0'},
        'gpio': {'dipsw2': profile.monitor120fps ? '0' : '1'},
      },
    };
  }

  @override
  Future<Map<String, dynamic>> importOrUpgradePack(
    String srcPath,
    String dstPackDir, {
    String? progressJsonPath,
  }) async {
    if (_native.hasPackImport) {
      try {
        final String? raw;
        final libPath = _native.loadedLibraryPath;
        if (_native.runtimeType == NativeFfiLoader &&
            libPath != null &&
            libPath.isNotEmpty) {
          final isolateOverride =
              libPath == 'DynamicLibrary.process()' ? null : libPath;
          // Run heavy ZIP SHA-256 verification & extraction on a worker isolate
          // so the UI thread stays responsive and never triggers Android ANR.
          raw = await Isolate.run<String?>(() {
            final workerLoader = NativeFfiLoader(
              overrideLibraryPath: isolateOverride,
            );
            return workerLoader.packImportOrUpgradeJson(
              srcPath,
              dstPackDir,
              progressJsonPath,
            );
          });
        } else {
          raw = _native.packImportOrUpgradeJson(
            srcPath,
            dstPackDir,
            progressJsonPath,
          );
        }
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) return decoded;
        }
      } catch (_) {
        // Fall through to pure Dart ZIP importer.
      }
    }

    return _fallback.importOrUpgradePack(
      srcPath,
      dstPackDir,
      progressJsonPath: progressJsonPath,
    );
  }

  @override
  void dispose() {
    if (_nativeVfsHandle > 0) {
      _native.vfsUnmount(_nativeVfsHandle);
      _nativeVfsHandle = 0;
    }
    _rawNativeChartJson.clear();
    _nativeSongCache.clear();
    _fallback.dispose();
    _versionInfo = null;
  }

  // ==========================================================================
  // Exact Rust Core SDK v1 JSON Parsers (accepts both Rust snake_case & Dart camelCase)
  // ==========================================================================

  VfsVersionInfo? _parseNativeVersionInfo(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) return null;

    final eff = decoded['effective_version'];
    final effMap = eff is Map<String, dynamic> ? eff : const <String, dynamic>{};

    final gameName = (effMap['name'] ??
            decoded['gameName'] ??
            decoded['game_name'] ??
            'CHUNITHM')
        .toString();
    final verMajor =
        (effMap['major'] ?? decoded['verMajor'] ?? decoded['ver_major'] ?? 2) as int;
    final verMinor =
        (effMap['minor'] ?? decoded['verMinor'] ?? decoded['ver_minor'] ?? 50) as int;
    final verRelease = (effMap['release'] ??
            decoded['verRelease'] ??
            decoded['ver_release'] ??
            0) as int;
    final totalSongs = (decoded['music_count'] ??
            decoded['totalSongs'] ??
            decoded['total_songs'] ??
            0) as int;

    final rawLayers = (decoded['layers'] ?? const []) as List;
    final layers = <VfsLayerInfo>[];
    for (final item in rawLayers) {
      if (item is! Map<String, dynamic>) continue;
      String verStr = '$verMajor.${verMinor.toString().padLeft(2, '0')}.$verRelease';
      final lv = item['version'];
      if (lv is String && lv.isNotEmpty) {
        verStr = lv;
      } else if (lv is Map<String, dynamic>) {
        final maj = (lv['major'] ?? verMajor) as int;
        final min = (lv['minor'] ?? verMinor) as int;
        final rel = (lv['release'] ?? verRelease) as int;
        verStr = '$maj.${min.toString().padLeft(2, '0')}.$rel';
      } else if (item['versionString'] is String) {
        verStr = item['versionString'] as String;
      }
      layers.add(VfsLayerInfo(
        id: (item['id'] ?? 'A000').toString(),
        path: (item['root_path'] ?? item['path'] ?? '').toString(),
        kind: (item['source_kind'] ?? item['kind'] ?? 'base').toString(),
        versionString: verStr,
        songCount: (item['songCount'] ?? item['song_count'] ?? item['file_count'] ?? 0) as int,
        priority: (item['priority'] ?? 0) as int,
      ));
    }

    return VfsVersionInfo(
      gameName: gameName,
      verMajor: verMajor,
      verMinor: verMinor,
      verRelease: verRelease,
      totalSongs: totalSongs,
      engineBackend: EngineBackendKind.nativeFfi,
      loadedNativeSymbols: _native.loadedSymbols,
      layers: layers,
    );
  }

  SongEntry _parseNativeSongEntry(Map<String, dynamic> j) {
    final fMap = <int, ChartFumenMeta>{};
    final rawCharts = j['charts'] ?? j['fumens'];
    if (rawCharts is List) {
      for (final item in rawCharts) {
        if (item is! Map<String, dynamic>) continue;
        final diffIdx = (item['diff_idx'] ?? item['diffIdx'] ?? 0) as int;
        fMap[diffIdx] = ChartFumenMeta(
          diffIdx: diffIdx,
          enabled: (item['enabled'] ?? false) as bool,
          c2sRelPath: (item['chart_rel_path'] ??
                  item['c2sRelPath'] ??
                  item['c2s_rel_path'] ??
                  '')
              .toString(),
          level: (item['level'] ?? 0) as int,
          levelDecimal: (item['level_decimal'] ?? item['levelDecimal'] ?? 0) as int,
          notesDesigner: (item['designer'] ??
                  item['notesDesigner'] ??
                  item['notes_designer'] ??
                  '')
              .toString(),
          defaultBpm: ((item['default_bpm'] ?? item['defaultBpm'] ?? 0) as num).toDouble(),
        );
      }
    } else if (rawCharts is Map) {
      rawCharts.forEach((k, v) {
        if (v is Map<String, dynamic>) {
          final meta = ChartFumenMeta.fromJson(v);
          fMap[int.tryParse(k.toString()) ?? meta.diffIdx] = meta;
        }
      });
    }

    final weTagRaw = j['worlds_end_tag'] ?? j['worldsEndTag'];
    final weTag = (weTagRaw == null || weTagRaw == 'Invalid') ? '' : weTagRaw.toString();
    final enableUlt = (j['enableUltima'] ??
            j['enable_ultima'] ??
            (fMap[4]?.enabled ?? false)) as bool;

    return SongEntry(
      musicId: (j['id'] ?? j['musicId'] ?? j['music_id'] ?? 0) as int,
      title: (j['name'] ?? j['title'] ?? '').toString(),
      translatedTitle: (j['translated_name'] ?? j['translatedTitle'] ?? j['translated_title']) as String?,
      sortName: (j['sort_name'] ?? j['sortName'] ?? '').toString(),
      artist: (j['artist'] ?? '').toString(),
      genre: (j['genre_name'] ?? j['genre'] ?? 'ORIGINAL').toString(),
      translatedGenre: (j['translated_genre'] ?? j['translatedGenre']) as String?,
      versionTag: (j['release_tag_name'] ?? j['versionTag'] ?? j['version_tag'] ?? 'v2_50').toString(),
      releaseDate: (j['release_date'] ?? j['releaseDate'] ?? '').toString(),
      jacketRelPath: (j['jaket_rel_path'] ??
              j['jacket_rel_path'] ??
              j['jacketRelPath'] ??
              '')
          .toString(),
      cueId: (j['cue_id'] ?? j['cueId'] ?? 0) as int,
      enableUltima: enableUlt,
      isWorldsEnd: (j['isWorldsEnd'] ?? j['is_worlds_end'] ?? weTag.isNotEmpty) as bool,
      worldsEndTag: weTag,
      starDifficulty: (j['worlds_end_star'] ?? j['starDifficulty'] ?? j['star_difficulty'] ?? 0) as int,
      firstLock: (j['is_locked_by_default'] ?? j['firstLock'] ?? j['first_lock'] ?? false) as bool,
      fumens: fMap,
      layerSource: (j['source_layer'] ?? j['layerSource'] ?? j['layer_source'] ?? 'A000').toString(),
    );
  }

  CompiledChart _parseNativeCompiledChart(
    Map<String, dynamic> j, {
    SongEntry? fallbackSong,
  }) {
    // If the payload is already flat camelCase/snake_case (e.g. mock / Dart toJson)
    if (j['meta'] is! Map<String, dynamic>) {
      return CompiledChart.fromJson(j);
    }

    final meta = j['meta'] as Map<String, dynamic>;
    final musicId = (meta['music_id'] ?? 0) as int;
    final diffIdx = (meta['diff_idx'] ?? 0) as int;
    final resolution = (meta['resolution'] ?? 384) as int;
    final bpmDef = meta['bpm_def'];
    final baseBpm = (bpmDef is List && bpmDef.isNotEmpty && bpmDef.first is num)
        ? (bpmDef.first as num).toDouble()
        : 150.0;
    final durationMs = ((meta['duration_ms'] ?? 0) as num).toDouble();
    final totalCombo = (meta['total_judge_count'] ?? 1) as int;
    final isTutorial =
        (j['is_tutorial'] ?? j['isTutorial'] ?? meta['tutorial'] ?? false) as bool;
    final constant = ((meta['constant'] ??
            fallbackSong?.fumenFor(diffIdx)?.constant ??
            0.0) as num)
        .toDouble();

    NoteType? parseOptionalParentKind(Object? raw) {
      if (raw == null) return null;
      return switch (raw.toString().toLowerCase().replaceAll('_', '')) {
        'tap' => NoteType.tap,
        'extap' => NoteType.exTap,
        'flick' => NoteType.flick,
        'mine' || 'damage' => NoteType.damage,
        'hold' => NoteType.hold,
        'slide' => NoteType.slide,
        'slidecurve' => NoteType.slideCurve,
        'airup' => NoteType.airUp,
        'airdown' => NoteType.airDown,
        'airupleft' => NoteType.airUpLeft,
        'airupright' => NoteType.airUpRight,
        'airdownleft' => NoteType.airDownLeft,
        'airdownright' => NoteType.airDownRight,
        'airhold' || 'airslide' => NoteType.airHold,
        'airaction' || 'aircrush' => NoteType.airAction,
        _ => null,
      };
    }

    final bpmEvents = ((j['bpm_segments'] ?? const []) as List)
        .whereType<Map<String, dynamic>>()
        .map(BpmEvent.fromJson)
        .toList();

    final speedEvents = ((j['speed_events'] ?? const []) as List)
        .whereType<Map<String, dynamic>>()
        .map((e) => SpeedEvent(
              timeMs: ((e['time_ms'] ?? 0) as num).toDouble(),
              durationMs: ((e['duration_ms'] ?? 0) as num).toDouble(),
              speedMultiplier: ((e['speed'] ?? e['speed_multiplier'] ?? 1.0) as num).toDouble(),
              hiSpeedGroup: (e['hi_speed_group'] ?? 0) as int,
            ))
        .toList();

    final notes = <ChartNote>[];
    for (final item in ((j['notes'] ?? const []) as List)) {
      if (item is! Map<String, dynamic>) continue;
      final kindStr = (item['kind'] ?? 'tap').toString().toLowerCase();
      final rawOpcode = (item['raw_opcode'] ?? '').toString().toUpperCase();
      final rawPath = (item['path'] ?? const []) as List;
      final slidePoints = rawPath
          .whereType<Map<String, dynamic>>()
          .map((pt) => SlideControlPoint(
                timeMs: ((pt['time_ms'] ?? 0) as num).toDouble(),
                lane: ((pt['lane'] ?? 0) as num).toDouble(),
                width: ((pt['width'] ?? 4) as num).toDouble(),
                isCurve: (pt['is_curve'] ?? false) as bool,
                isVisible: true,
                hiSpeedGroup: (pt['hi_speed_group'] ?? pt['hiSpeedGroup'] ?? 0) as int,
                scrollSpeed: ((pt['scroll_speed'] ?? pt['scrollSpeed'] ?? 1.0) as num).toDouble(),
              ))
          .toList();
      final hasCurve = slidePoints.any((pt) => pt.isCurve);

      final (NoteType noteType, AirDirection airDir) = switch (kindStr) {
        'tap' => (NoteType.tap, AirDirection.none),
        'ex_tap' || 'extap' => (NoteType.exTap, AirDirection.none),
        'flick' => (NoteType.flick, AirDirection.none),
        'hold' => (NoteType.hold, AirDirection.none),
        'slide' => (hasCurve ? NoteType.slideCurve : NoteType.slide, AirDirection.none),
        'slide_curve' => (NoteType.slideCurve, AirDirection.none),
        'air_up' => (NoteType.airUp, AirDirection.up),
        'air_down' => (NoteType.airDown, AirDirection.down),
        'air_up_left' => (NoteType.airUpLeft, AirDirection.upLeft),
        'air_up_right' => (NoteType.airUpRight, AirDirection.upRight),
        'air_down_left' => (NoteType.airDownLeft, AirDirection.downLeft),
        'air_down_right' => (NoteType.airDownRight, AirDirection.downRight),
        'air_hold' || 'air_slide' => (NoteType.airHold, AirDirection.up),
        'air_action' || 'air_crush' => (NoteType.airAction, AirDirection.up),
        'damage' || 'mine' => (NoteType.damage, AirDirection.none),
        _ => (NoteType.tap, AirDirection.none),
      };

      final isAirCrush = kindStr == 'air_crush';
      final isHeavenHold = (item['is_heaven_hold'] ??
          item['isHeavenHold'] ??
          (rawOpcode == 'HHD' || rawOpcode == 'HHX')) as bool;
      final isAirSlide = (item['is_air_slide'] ??
          item['isAirSlide'] ??
          (kindStr == 'air_slide' || rawOpcode == 'ASD' || rawOpcode == 'ASC')) as bool;
      final rawAirSolid = item['is_air_solid'] ??
          item['isAirSolid'] ??
          item['is_decorative_air_crush'] ??
          item['isDecorativeAirCrush'];
      final bool? isDecorativeAirCrush =
          rawAirSolid is bool ? rawAirSolid : (rawOpcode == 'ASO' ? true : null);
      final hasEndAction = (item['has_end_action'] ??
          item['hasEndAction'] ??
          (rawOpcode == 'AHD' || rawOpcode == 'ASD')) as bool;
      final airParentType = parseOptionalParentKind(
        item['air_parent_kind'] ??
            item['airParentType'] ??
            item['air_parent_type'],
      );
      final slideGroup = (item['slide_group'] ?? item['slideGroup'] ?? 0) as int;
      final progJudgeTicks =
          ((item['prog_judge_ticks'] ?? item['progJudgeTicks'] ?? const []) as List)
              .whereType<Map<String, dynamic>>()
              .map(ProgJudgeTick.fromJson)
              .toList();

      final rawTicks = (item['judge_ticks_ms'] ?? const []) as List;
      final timeMs = ((item['time_ms'] ?? 0) as num).toDouble();
      final isSustained = DartJudgeSession.isSustainedNoteType(noteType);
      final allRawTicks =
          rawTicks.whereType<num>().map((e) => e.toDouble()).toList();
      final parsedTicks = isAirCrush
          ? allRawTicks
          : allRawTicks.where((t) => !isSustained || t > timeMs + 0.5).toList();
      final omitHeadJudge = noteType == NoteType.airHold &&
          progJudgeTicks.isEmpty &&
          allRawTicks.isNotEmpty &&
          !allRawTicks.any((t) => (t - timeMs).abs() <= 0.5);
      double? endTimeMs = item['end_time_ms'] != null
          ? (item['end_time_ms'] as num).toDouble()
          : null;
      if (isSustained && (endTimeMs == null || endTimeMs <= timeMs + 0.5)) {
        if (slidePoints.isNotEmpty && slidePoints.last.timeMs > timeMs + 0.5) {
          endTimeMs = slidePoints.last.timeMs;
        } else if (parsedTicks.isNotEmpty && parsedTicks.last > timeMs + 0.5) {
          endTimeMs = parsedTicks.last;
        }
      }
      final isEx = noteType == NoteType.exTap ||
          rawOpcode == 'HXD' ||
          rawOpcode == 'HHX' ||
          rawOpcode == 'SXD' ||
          rawOpcode == 'SXC';
      notes.add(ChartNote(
        id: (item['id'] ?? 0) as int,
        type: noteType,
        lane: (item['lane'] ?? 0) as int,
        width: (item['width'] ?? 4) as int,
        timeMs: timeMs,
        endTimeMs: endTimeMs,
        isEx: isEx,
        isFlick: noteType == NoteType.flick,
        isAirCrush: isAirCrush,
        omitHeadJudge: omitHeadJudge,
        airDirection: airDir,
        parentNoteId: item['parent_id'] as int?,
        slidePoints: slidePoints,
        tickTimesMs: parsedTicks,
        hiSpeedGroup: (item['hi_speed_group'] ?? item['hiSpeedGroup'] ?? 0) as int,
        scrollSpeed: ((item['scroll_speed'] ?? item['scrollSpeed'] ?? 1.0) as num).toDouble(),
        isHeavenHold: isHeavenHold,
        isAirSlide: isAirSlide,
        isDecorativeAirCrush: isDecorativeAirCrush,
        hasEndAction: hasEndAction,
        airParentType: airParentType,
        slideGroup: slideGroup,
        progJudgeTicks: progJudgeTicks,
      ));
    }

    return CompiledChart(
      musicId: musicId,
      diffIdx: diffIdx,
      title: fallbackSong?.title ?? 'Track #$musicId',
      artist: fallbackSong?.artist ?? '',
      constant: constant,
      creator: (meta['creator'] ?? '').toString(),
      resolution: resolution,
      baseBpm: baseBpm,
      durationMs: durationMs,
      totalComboWeight: totalCombo > 0 ? totalCombo : 1,
      bpmEvents: bpmEvents,
      speedEvents: speedEvents,
      notes: notes,
      isTutorial: isTutorial,
    );
  }

  SegatoolsConfig _parseNativeSegatoolsConfig(
    Map<String, dynamic> j,
    String iniPath,
  ) {
    // Support both flat Dart SegatoolsConfig JSON and Rust SegatoolsProfile JSON.
    if (j.containsKey('dnsDefault') || j.containsKey('amfsPath')) {
      return SegatoolsConfig.fromJson(j);
    }

    final rawSections = j['raw_sections'];
    final secMap = rawSections is Map<String, dynamic>
        ? rawSections
        : const <String, dynamic>{};
    Map<String, dynamic> sec(String name) =>
        (secMap[name] is Map<String, dynamic>) ? secMap[name] as Map<String, dynamic> : const {};

    final vfsSec = sec('vfs');
    final netenvSec = sec('netenv');
    final gpioSec = sec('gpio');

    var dnsDefault = (j['default_server'] ?? j['dns_default'] ?? '').toString();
    int customPort = 80;
    if (dnsDefault.contains(':') && !dnsDefault.startsWith('[')) {
      final idx = dnsDefault.lastIndexOf(':');
      final pNum = int.tryParse(dnsDefault.substring(idx + 1));
      if (pNum != null) {
        customPort = pNum;
        dnsDefault = dnsDefault.substring(0, idx);
      }
    }

    final isLocalHost = dnsDefault.isEmpty ||
        dnsDefault == '127.0.0.1' ||
        dnsDefault.toLowerCase() == 'localhost';
    final felicaCode = (j['felica_access_code'] ?? '').toString();

    return SegatoolsConfig(
      amfsPath: (vfsSec['amfs'] ?? 'amfs').toString(),
      optionPath: (vfsSec['option'] ?? 'option').toString(),
      appdataPath: (vfsSec['appdata'] ?? 'appdata').toString(),
      dnsDefault: dnsDefault,
      aimeDbHost: (j['aime_host'] ?? '').toString(),
      keychipId: (j['keychip_id'] ?? 'A624-00000000000').toString(),
      subnet: (j['subnet'] ?? '192.168.1.0').toString(),
      netenvEnabled: (netenvSec['enable'] ?? '1').toString() != '0',
      monitor120fps: (gpioSec['dipsw2'] ?? '0').toString() == '0',
      rawIniPath: (j['ini_path'] ?? iniPath).toString(),
      networkSyncMode: isLocalHost
          ? NetworkSyncMode.offlineLocalOnly
          : NetworkSyncMode.onlineCustomServer,
      customServerPort: customPort,
      felicaIdm: felicaCode.length == 16 ? felicaCode : '0077B0F971829381',
      accessCode20: felicaCode.length == 20 ? felicaCode : '00001234567890123456',
    );
  }
}

/// Authentic chart-aware [NativeChuniJudgeSession] wrapping native Rust FFI
/// `chuni_session_*` handles with ZERO input-mask tampering, ZERO ghost rising
/// edges, ZERO Dart-side Flick/ExTap/Mine shadow overrides, and ZERO pseudo-bit
/// injection (`P0-05`).
///
/// Feeds raw, unmodified 32-cell `sliderMask32` (`bit = 2*lane + row`) and
/// 6-beam `airMask6`/`airMotion` directly into Rust `chuni_session_step`, and
/// consumes Rust's authoritative `lit_sustain_note_ids`, `completed_note_ids`,
/// `heaven_combo`, 5-tier `events` (`is_heaven`, `is_fast`, `is_late`,
/// `score_category`, `sfx_stage`, `tick_seq`), and `SessionResult`
/// (`justice_heaven`, `is_all_justice_critical`, `cat0_judge_detail`, and
/// strictly `Cat 0` `fast_count`/`late_count`).
class ChartAwareNativeJudgeSession extends NativeChuniJudgeSession {
  ChartAwareNativeJudgeSession({
    required super.loader,
    required super.sessionHandle,
    required this.chart,
    this.holdGraceMs = 150.0,
    this.timingConfig = const JudgeTimingConfig(),
    this.preferBinaryStep = true,
  })  : _handle = sessionHandle,
        _totalUnits = chart.totalComboWeight > 0 ? chart.totalComboWeight : 1,
        super(totalUnits: chart.totalComboWeight) {
    for (final note in chart.notes) {
      _noteById[note.id] = note;
      if (DartJudgeSession.hasSustainBody(note)) {
        _sustainNoteIds.add(note.id);
      }
    }
    if (preferBinaryStep && loader.hasJudgeSessionStepBin && _handle > 0) {
      _stepBinBuf = calloc<ChuniStepBinBuffer>();
    }
  }

  static const int _maxComboCap = 99999;

  final CompiledChart chart;

  /// Retained strictly for constructor API compatibility; never injects fake bits.
  final double holdGraceMs;
  final JudgeTimingConfig timingConfig;
  final bool preferBinaryStep;
  final int _totalUnits;

  int _handle;
  bool _disposed = false;
  Pointer<ChuniStepBinBuffer>? _stepBinBuf;
  int _binaryStepCount = 0;
  int _overflowFallbackCount = 0;
  SessionSnapshot _lastSnapshot = SessionSnapshot.empty;

  bool get isUsingBinaryStep => _stepBinBuf != null;
  int get binaryStepCount => _binaryStepCount;
  int get overflowFallbackCount => _overflowFallbackCount;

  final Map<int, ChartNote> _noteById = <int, ChartNote>{};
  final Set<int> _sustainNoteIds = <int>{};

  int _judgedUnits = 0;
  int _earnedWeightX100 = 0;
  int _combo = 0;
  int _maxCombo = 0;
  int _jc = 0;
  int _jhv = 0;
  int _j = 0;
  int _a = 0;
  int _m = 0;
  int _heavenCombo = 0;
  int _maxHeavenCombo = 0;
  int _cat0FastCount = 0;
  int _cat0LateCount = 0;
  final List<int> _cat0JudgeDetail = List<int>.filled(7, 0);
  late final List<int> _cat0JudgeDetailView =
      UnmodifiableListView<int>(_cat0JudgeDetail);
  final List<int> _cat0OverrideBuf = List<int>.filled(7, 0);
  late final List<int> _cat0OverrideView =
      UnmodifiableListView<int>(_cat0OverrideBuf);
  final Set<int> _completedNoteIds = <int>{};
  late final Set<int> _completedNoteIdsView =
      UnmodifiableSetView<int>(_completedNoteIds);
  final Set<int> _litSetA = <int>{};
  final Set<int> _litSetB = <int>{};
  late final Set<int> _litViewA = UnmodifiableSetView<int>(_litSetA);
  late final Set<int> _litViewB = UnmodifiableSetView<int>(_litSetB);
  final Set<int> _activeSetA = <int>{};
  final Set<int> _activeSetB = <int>{};
  late final Set<int> _activeViewA = UnmodifiableSetView<int>(_activeSetA);
  late final Set<int> _activeViewB = UnmodifiableSetView<int>(_activeSetB);
  bool _usePingPongA = true;
  final List<double> _deltaHistoryMs = <double>[];

  /// Pure 16-lane × 2-vertical-row (`bit = 2 * lane + row`) spatial geometry helper
  /// mirroring Rust `chuni_session::lane_mask32(lane, width, tol_half_units)`.
  static int laneMask32(double lane, double width, [int tolHalfUnits = 0]) {
    final double pad = (tolHalfUnits < 0 ? 0 : tolHalfUnits) * 0.5;
    final double w = width < 0.0 ? 0.0 : width;
    final int startLane = (lane - pad).floor().clamp(0, 16);
    final int endLane = (lane + w + pad).ceil().clamp(0, 16);
    if (startLane >= endLane) return 0;
    int mask = 0;
    for (int l = startLane; l < endLane; l++) {
      mask |= 0x3 << (l * 2);
    }
    return mask;
  }

  static JudgeKind _parseJudgeKind(String raw) {
    switch (raw.toLowerCase()) {
      case 'justice_critical':
      case 'justicecritical':
      case 'jc':
        return JudgeKind.justiceCritical;
      case 'justice':
      case 'j':
        return JudgeKind.justice;
      case 'attack':
      case 'a':
        return JudgeKind.attack;
      case 'miss':
      case 'm':
        return JudgeKind.miss;
      default:
        return JudgeKind.justice;
    }
  }

  static bool _isAirKindName(String raw) => raw.toLowerCase().startsWith('air');

  int _inferScoreCategory(int noteId, String noteKind, int tickSeq) {
    final norm = noteKind.toLowerCase();
    if (norm == 'flick') return 4;
    if (norm.startsWith('air')) return 3;
    if (norm == 'hold') return tickSeq > 0 ? 1 : 0;
    if (norm == 'slide' || norm == 'slide_curve') return tickSeq > 0 ? 2 : 0;
    final note = _noteById[noteId];
    if (note != null) {
      if (note.type == NoteType.flick) return 4;
      if (note.isAirNote) return 3;
      if (note.type == NoteType.hold) return tickSeq > 0 ? 1 : 0;
      if (note.type == NoteType.slide || note.type == NoteType.slideCurve) {
        return tickSeq > 0 ? 2 : 0;
      }
    }
    return 0;
  }

  static List<int>? _parseCat0Detail(Object? raw) {
    if (raw is! List || raw.length != 7) return null;
    final parsed = List<int>.filled(7, 0);
    for (int i = 0; i < 7; i++) {
      final item = raw[i];
      if (item is! num) return null;
      parsed[i] = item.toInt();
    }
    return List<int>.unmodifiable(parsed);
  }

  List<int> _resolveCat0DetailView(Object? raw) {
    if (raw is List && raw.length == 7) {
      bool valid = true;
      for (int i = 0; i < 7; i++) {
        final item = raw[i];
        if (item is! num) {
          valid = false;
          break;
        }
        _cat0OverrideBuf[i] = item.toInt();
      }
      if (valid) return _cat0OverrideView;
    }
    return _cat0JudgeDetailView;
  }

  static JudgeKind _decodeBinGrade(int grade) {
    switch (grade) {
      case ChuniStepBinConst.gradeMiss:
        return JudgeKind.miss;
      case ChuniStepBinConst.gradeAttack:
        return JudgeKind.attack;
      case ChuniStepBinConst.gradeJustice:
        return JudgeKind.justice;
      case ChuniStepBinConst.gradeJusticeCritical:
        return JudgeKind.justiceCritical;
      default:
        return JudgeKind.justice;
    }
  }

  @override
  SessionSnapshot step({
    required double nowMs,
    required int sliderMask32,
    required int airMask6,
    required int airMotion,
  }) {
    if (_disposed || _handle <= 0) return _lastSnapshot;

    final binBuf = _stepBinBuf;
    if (binBuf != null) {
      final rc = loader.sessionStepBin(
        _handle,
        nowMs,
        sliderMask32,
        airMask6,
        airMotion,
        binBuf,
      );
      if (rc == 0) {
        final ref = binBuf.ref;
        if (ref.abiVersion == ChuniStepBinConst.abiVersionV1) {
          if (ref.overflowFlag != 0) {
            _overflowFallbackCount++;
            final overflowRaw = loader.sessionTakeOverflowJson(_handle);
            if (overflowRaw != null && overflowRaw.isNotEmpty) {
              try {
                final map = jsonDecode(overflowRaw);
                if (map is Map<String, dynamic>) {
                  _lastSnapshot = _parseSnapshot(map, nowMs: nowMs);
                }
              } catch (_) {}
            }
            return _lastSnapshot;
          }
          _binaryStepCount++;
          _lastSnapshot = _parseBinarySnapshot(ref, nowMs: nowMs);
          return _lastSnapshot;
        }
        // Unexpected binary ABI version after stepping: permanently disable
        // binary fast path for subsequent steps without double-stepping now.
        _stepBinBuf = null;
        calloc.free(binBuf);
        return _lastSnapshot;
      }
      // rc < 0: session was NOT stepped on error -> seamless JSON fallback.
    }

    final raw = loader.sessionStepJson(
      _handle,
      nowMs,
      sliderMask32,
      airMask6,
      airMotion,
    );
    if (raw == null || raw.isEmpty) return _lastSnapshot;
    try {
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        _lastSnapshot = _parseSnapshot(map, nowMs: nowMs);
      }
    } catch (_) {}
    return _lastSnapshot;
  }

  SessionSnapshot _parseBinarySnapshot(
    ChuniStepBinBuffer buf, {
    required double nowMs,
  }) {
    final evCount = buf.eventCount.clamp(0, ChuniStepBinConst.maxEvents);
    List<JudgeEvent>? frameEvents;
    if (evCount > 0) {
      frameEvents = <JudgeEvent>[];
      for (int i = 0; i < evCount; i++) {
        final rawEv = buf.events[i];
        final kind = _decodeBinGrade(rawEv.grade);
        final evFlags = rawEv.eventFlags;
        final isHeaven = (evFlags & ChuniStepBinConst.eventFlagIsHeaven) != 0;
        final isFast = (isHeaven || kind == JudgeKind.miss)
            ? false
            : (evFlags & ChuniStepBinConst.eventFlagIsFast) != 0;
        final isLate = (isHeaven || kind == JudgeKind.miss)
            ? false
            : (evFlags & ChuniStepBinConst.eventFlagIsLate) != 0;
        final isAir = (evFlags & ChuniStepBinConst.eventFlagIsAir) != 0;

        final ev = JudgeEvent(
          noteId: rawEv.noteId,
          kind: kind,
          deltaMs: rawEv.deltaMs,
          lane: rawEv.lane,
          width: rawEv.width,
          isAir: isAir,
          timeMs: nowMs,
          isHeaven: isHeaven,
          isFast: isFast,
          isLate: isLate,
          scoreCategory: rawEv.scoreCategory,
          sfxStage: rawEv.sfxStage,
          tickSeq: rawEv.tickSeq,
        );
        frameEvents.add(ev);
        _commitEventStats(ev, hasExplicitCompleted: true);
      }
    }

    // Keep Dart-side shadow accumulators 100% synchronized with Rust so any
    // subsequent overflow JSON fallback or finish() fallback is bit-exact.
    _judgedUnits = buf.judgedCount;
    _jc = buf.jc;
    _jhv = buf.jhv;
    _j = buf.j;
    _a = buf.a;
    _m = buf.m;
    _earnedWeightX100 = _jc * 101 + _j * 100 + _a * 50;
    _combo = buf.combo.clamp(0, _maxComboCap);
    _maxCombo = buf.maxCombo.clamp(0, _maxComboCap);
    _heavenCombo = buf.heavenCombo.clamp(0, _maxComboCap);
    _maxHeavenCombo = buf.maxHeavenCombo.clamp(0, _maxComboCap);
    _cat0FastCount = buf.fastCount;
    _cat0LateCount = buf.lateCount;
    for (int i = 0; i < 7; i++) {
      _cat0JudgeDetail[i] = buf.cat0JudgeDetail[i];
    }

    final compCount =
        buf.completedDeltaCount.clamp(0, ChuniStepBinConst.maxCompleted);
    for (int i = 0; i < compCount; i++) {
      _completedNoteIds.add(buf.completedDeltaIds[i]);
    }

    _usePingPongA = !_usePingPongA;
    final currentLitSet = _usePingPongA ? _litSetA : _litSetB;
    currentLitSet.clear();
    final litCount =
        buf.litSustainCount.clamp(0, ChuniStepBinConst.maxLitSustain);
    for (int i = 0; i < litCount; i++) {
      currentLitSet.add(buf.litSustainIds[i]);
    }
    final litView = currentLitSet.isEmpty
        ? const <int>{}
        : (_usePingPongA ? _litViewA : _litViewB);

    final activeCount = buf.activeCount.clamp(0, ChuniStepBinConst.maxActive);
    final Set<int> activeView;
    if (activeCount == 0) {
      activeView = litView;
    } else {
      bool sameAsLit = activeCount == litCount;
      if (sameAsLit) {
        for (int i = 0; i < activeCount; i++) {
          if (buf.activeIds[i] != buf.litSustainIds[i]) {
            sameAsLit = false;
            break;
          }
        }
      }
      if (sameAsLit) {
        activeView = litView;
      } else {
        final currentActiveSet = _usePingPongA ? _activeSetA : _activeSetB;
        currentActiveSet.clear();
        if (currentLitSet.isNotEmpty) {
          currentActiveSet.addAll(currentLitSet);
        }
        for (int i = 0; i < activeCount; i++) {
          currentActiveSet.add(buf.activeIds[i]);
        }
        activeView = currentActiveSet.isEmpty
            ? const <int>{}
            : (_usePingPongA ? _activeViewA : _activeViewB);
      }
    }

    final flags = buf.flags;
    return SessionSnapshot(
      nowMs: buf.nowMs,
      score: buf.score,
      maxPossibleScore: buf.maxPossibleScore,
      combo: _combo,
      maxCombo: _maxCombo,
      justiceCritical: _jc,
      justice: _j,
      attack: _a,
      miss: _m,
      fastCount: _cat0FastCount,
      lateCount: _cat0LateCount,
      gaugeRatio: buf.gaugeRatio.clamp(0.0, 1.0),
      isFullCombo: (flags & ChuniStepBinConst.flagFullCombo) != 0,
      isAllJustice: (flags & ChuniStepBinConst.flagAllJustice) != 0,
      recentEvents: (frameEvents == null || frameEvents.isEmpty)
          ? const <JudgeEvent>[]
          : List<JudgeEvent>.unmodifiable(frameEvents),
      activeNoteIds: activeView,
      completedNoteIds: _completedNoteIdsView,
      deltaHistoryMs: const <double>[],
      litSustainNoteIds: litView,
      justiceHeaven: _jhv,
      heavenCombo: _heavenCombo,
      isAllJusticeCritical:
          (flags & ChuniStepBinConst.flagAllJusticeCritical) != 0,
      cat0JudgeDetail: _cat0JudgeDetailView,
    );
  }

  SessionSnapshot _parseSnapshot(
    Map<String, dynamic> j, {
    required double nowMs,
  }) {
    final double gaugeRatio;
    if (j['gaugeRatio'] != null || j['gauge_ratio'] != null) {
      gaugeRatio =
          ((j['gaugeRatio'] ?? j['gauge_ratio']) as num).toDouble().clamp(0.0, 1.0);
    } else if (j['gauge_value'] != null) {
      // Rust `SessionStepOutput.gauge_value` is on a 0..100 scale.
      gaugeRatio =
          ((j['gauge_value'] as num).toDouble() / 100.0).clamp(0.0, 1.0);
    } else {
      gaugeRatio = 0.0;
    }

    final eventsRaw =
        (j['events'] ?? j['recentEvents'] ?? j['recent_events']) as List?;
    final completedRaw =
        (j['completed_note_ids'] ?? j['completedNoteIds']) as List?;
    final hasExplicitCompleted = completedRaw != null;

    List<JudgeEvent>? frameEvents;
    if (eventsRaw != null && eventsRaw.isNotEmpty) {
      frameEvents = <JudgeEvent>[];
      for (int i = 0; i < eventsRaw.length; i++) {
        final item = eventsRaw[i];
        if (item is! Map<String, dynamic>) continue;
        final gradeRaw =
            (item['grade'] ?? item['kind'] ?? 'justice_critical').toString();
        final kind = _parseJudgeKind(gradeRaw);
        final noteKind = (item['kind'] ?? '').toString();
        final deltaMs =
            ((item['delta_ms'] ?? item['deltaMs'] ?? 0.0) as num).toDouble();
        final noteId = (item['note_id'] ?? item['noteId'] ?? 0) as int;
        final isAir = (item['is_air'] ??
            item['isAir'] ??
            _isAirKindName(noteKind)) as bool;
        final isHeaven =
            (item['is_heaven'] ?? item['isHeaven'] ?? false) as bool;
        final rawIsFast = item['is_fast'] ?? item['isFast'];
        final rawIsLate = item['is_late'] ?? item['isLate'];
        final sfxStage =
            ((item['sfx_stage'] ?? item['sfxStage'] ?? 0) as num).toInt();
        final tickSeq =
            ((item['tick_seq'] ?? item['tickSeq'] ?? 0) as num).toInt();
        final rawScoreCat = item['score_category'] ?? item['scoreCategory'];
        final scoreCategory = rawScoreCat is num
            ? rawScoreCat.toInt()
            : _inferScoreCategory(noteId, noteKind, tickSeq);

        final ev = JudgeEvent(
          noteId: noteId,
          kind: kind,
          deltaMs: deltaMs,
          lane: (item['lane'] ?? 0) as int,
          width: (item['width'] ?? 4) as int,
          isAir: isAir,
          timeMs:
              ((item['time_ms'] ?? item['timeMs'] ?? nowMs) as num).toDouble(),
          isHeaven: isHeaven,
          isFast: (isHeaven || kind == JudgeKind.miss)
              ? false
              : (rawIsFast is bool ? rawIsFast : null),
          isLate: (isHeaven || kind == JudgeKind.miss)
              ? false
              : (rawIsLate is bool ? rawIsLate : null),
          scoreCategory: scoreCategory,
          sfxStage: sfxStage,
          tickSeq: tickSeq,
        );
        frameEvents.add(ev);
        _commitEventStats(
          ev,
          hasExplicitCompleted: hasExplicitCompleted,
        );
      }
    }

    // Consume Rust's authoritative lit sustain IDs (`KeepChecker::update() == 0`)
    // directly with zero Dart-side `headJudged` gating, using ping-pong sets
    // to guarantee zero per-substep allocation and view isolation (iOS-R1 / AND-1a).
    _usePingPongA = !_usePingPongA;
    final currentLitSet = _usePingPongA ? _litSetA : _litSetB;
    currentLitSet.clear();
    final litRaw =
        (j['lit_sustain_note_ids'] ?? j['litSustainNoteIds']) as List?;
    if (litRaw != null && litRaw.isNotEmpty) {
      for (int i = 0; i < litRaw.length; i++) {
        final item = litRaw[i];
        if (item is num) currentLitSet.add(item.toInt());
      }
    }
    final litView = currentLitSet.isEmpty
        ? const <int>{}
        : (_usePingPongA ? _litViewA : _litViewB);

    final activeRaw = (j['active_note_ids'] ?? j['activeNoteIds']) as List?;
    final Set<int> activeView;
    if (activeRaw == null || activeRaw.isEmpty) {
      activeView = litView;
    } else {
      final currentActiveSet = _usePingPongA ? _activeSetA : _activeSetB;
      currentActiveSet.clear();
      if (currentLitSet.isNotEmpty) {
        currentActiveSet.addAll(currentLitSet);
      }
      for (int i = 0; i < activeRaw.length; i++) {
        final item = activeRaw[i];
        if (item is num) currentActiveSet.add(item.toInt());
      }
      activeView = currentActiveSet.isEmpty
          ? const <int>{}
          : (_usePingPongA ? _activeViewA : _activeViewB);
    }

    // Accumulate Rust's authoritative `completed_note_ids` delta list.
    if (completedRaw != null && completedRaw.isNotEmpty) {
      for (int i = 0; i < completedRaw.length; i++) {
        final item = completedRaw[i];
        if (item is num) _completedNoteIds.add(item.toInt());
      }
    }

    // Sync authoritative `heaven_combo` from Rust `SessionStepOutput` when present.
    final rawHeavenCombo = j['heaven_combo'] ?? j['heavenCombo'];
    if (rawHeavenCombo is num) {
      _heavenCombo = rawHeavenCombo.toInt().clamp(0, _maxComboCap);
      if (_heavenCombo > _maxHeavenCombo) {
        _maxHeavenCombo = _heavenCombo;
      }
    }

    final remaining =
        _totalUnits > _judgedUnits ? (_totalUnits - _judgedUnits) : 0;
    final computedScore = _totalUnits <= 0
        ? 0
        : ((_earnedWeightX100 * 10000) ~/ _totalUnits).clamp(0, 1010000);
    final computedMaxPossible = _totalUnits <= 0
        ? 0
        : (((_earnedWeightX100 + remaining * 101) * 10000) ~/ _totalUnits)
            .clamp(0, 1010000);

    // Authentic `FC`/`AJ`/`AJC` invariant: NEVER report true before `allJudged`!
    final allJudged = _totalUnits > 0 && _judgedUnits >= _totalUnits;
    final computedIsFullCombo = allJudged && _m == 0;
    final computedIsAllJustice = allJudged && _m == 0 && _a == 0;
    final computedIsAllJusticeCritical =
        allJudged && _m == 0 && _a == 0 && _j == 0;

    final parsedCat0Detail = _resolveCat0DetailView(
      j['cat0_judge_detail'] ?? j['cat0JudgeDetail'],
    );

    return SessionSnapshot(
      nowMs: ((j['nowMs'] ?? j['now_ms'] ?? nowMs) as num).toDouble(),
      score: ((j['score'] ?? computedScore) as num).toInt(),
      maxPossibleScore: ((j['maxPossibleScore'] ??
              j['max_possible_score'] ??
              computedMaxPossible) as num)
          .toInt(),
      combo: ((j['combo'] ?? _combo) as num).toInt().clamp(0, _maxComboCap),
      maxCombo: ((j['maxCombo'] ?? j['max_combo'] ?? _maxCombo) as num)
          .toInt()
          .clamp(0, _maxComboCap),
      justiceCritical:
          ((j['justiceCritical'] ?? j['justice_critical'] ?? _jc) as num).toInt(),
      justice: ((j['justice'] ?? _j) as num).toInt(),
      attack: ((j['attack'] ?? _a) as num).toInt(),
      miss: ((j['miss'] ?? _m) as num).toInt(),
      fastCount:
          ((j['fastCount'] ?? j['fast_count'] ?? _cat0FastCount) as num).toInt(),
      lateCount:
          ((j['lateCount'] ?? j['late_count'] ?? _cat0LateCount) as num).toInt(),
      gaugeRatio: gaugeRatio,
      isFullCombo:
          (j['isFullCombo'] ?? j['is_full_combo'] ?? computedIsFullCombo) as bool,
      isAllJustice: (j['isAllJustice'] ??
          j['is_all_justice'] ??
          computedIsAllJustice) as bool,
      recentEvents: (frameEvents == null || frameEvents.isEmpty)
          ? const <JudgeEvent>[]
          : List<JudgeEvent>.unmodifiable(frameEvents),
      activeNoteIds: activeView,
      completedNoteIds: _completedNoteIdsView,
      deltaHistoryMs: const <double>[],
      litSustainNoteIds: litView,
      justiceHeaven:
          ((j['justice_heaven'] ?? j['justiceHeaven'] ?? _jhv) as num).toInt(),
      heavenCombo: _heavenCombo,
      isAllJusticeCritical: (j['is_all_justice_critical'] ??
          j['isAllJusticeCritical'] ??
          computedIsAllJusticeCritical) as bool,
      cat0JudgeDetail: parsedCat0Detail,
    );
  }

  void _commitEventStats(
    JudgeEvent ev, {
    required bool hasExplicitCompleted,
  }) {
    // Flick Stage 1 (`sfxStage == 1`) is a touch-down Tap SE pre-play ONLY —
    // it NEVER commits score, combo, judged units, or completion!
    if (ev.sfxStage == 1) return;

    final kind = ev.kind;
    final isHeaven = ev.isHeaven;

    _judgedUnits++;
    switch (kind) {
      case JudgeKind.justiceCritical:
        _jc++;
        _earnedWeightX100 += 101;
        if (_combo < _maxComboCap) _combo++;
        if (isHeaven) {
          _jhv++;
          if (_heavenCombo < _maxComboCap) _heavenCombo++;
          if (_heavenCombo > _maxHeavenCombo) {
            _maxHeavenCombo = _heavenCombo;
          }
        } else {
          _heavenCombo = 0;
        }
        break;
      case JudgeKind.justice:
        _j++;
        _earnedWeightX100 += 100;
        if (_combo < _maxComboCap) _combo++;
        _heavenCombo = 0;
        break;
      case JudgeKind.attack:
        _a++;
        _earnedWeightX100 += 50;
        if (_combo < _maxComboCap) _combo++;
        _heavenCombo = 0;
        break;
      case JudgeKind.miss:
        _m++;
        _combo = 0;
        _heavenCombo = 0;
        break;
    }
    if (_combo > _maxCombo) _maxCombo = _combo;

    // Result-screen FAST/LATE and 7-bar distribution strictly count `Cat 0`
    // (`Tap`/`ExTap`/`Mine`/`HoldHead`/`SlideHead`/`HeavenHoldHead`) with
    // ZERO fabricated ±1.0ms deadzone!
    if (ev.scoreCategory == 0 && kind != JudgeKind.miss) {
      _deltaHistoryMs.add(ev.deltaMs);
      if (isHeaven) {
        _cat0JudgeDetail[3]++;
      } else if (kind == JudgeKind.justiceCritical) {
        if (ev.isFast) {
          _cat0FastCount++;
          _cat0JudgeDetail[2]++;
        } else if (ev.isLate) {
          _cat0LateCount++;
          _cat0JudgeDetail[4]++;
        } else {
          _cat0JudgeDetail[3]++;
        }
      } else if (kind == JudgeKind.justice) {
        if (ev.isFast) {
          _cat0FastCount++;
          _cat0JudgeDetail[1]++;
        } else if (ev.isLate) {
          _cat0LateCount++;
          _cat0JudgeDetail[5]++;
        }
      } else if (kind == JudgeKind.attack) {
        if (ev.isFast) {
          _cat0FastCount++;
          _cat0JudgeDetail[0]++;
        } else if (ev.isLate) {
          _cat0LateCount++;
          _cat0JudgeDetail[6]++;
        }
      }
    }

    // Only fall back to marking non-sustain point notes completed when a
    // legacy mock omits `completed_note_ids` entirely.
    if (!hasExplicitCompleted && !_sustainNoteIds.contains(ev.noteId)) {
      _completedNoteIds.add(ev.noteId);
    }
  }

  @override
  PlayResult finish({
    required SongEntry? song,
    required CompiledChart chart,
    bool practiceMode = false,
  }) {
    if (!_disposed && _handle > 0) {
      final raw = loader.sessionResultJson(_handle);
      if (raw != null && raw.isNotEmpty) {
        try {
          final map = jsonDecode(raw);
          if (map is Map<String, dynamic>) {
            final score = ((map['score'] ?? 0) as num).toInt();
            final constant = ((map['constant'] ??
                    song?.fumenFor(chart.diffIdx)?.constant ??
                    chart.constant) as num)
                .toDouble();
            final rank =
                (map['rank'] ?? ChuniRatingMath.rankForScore(score)) as String;
            final singleRating = ((map['singleRating'] ??
                    map['single_rating'] ??
                    ChuniRatingMath.singleSongRating(constant, score)) as num)
                .toDouble();
            final totalNotes = ((map['totalNotes'] ??
                    map['total_notes'] ??
                    chart.totalComboWeight) as num)
                .toInt();
            final jc = ((map['justiceCritical'] ??
                    map['justice_critical'] ??
                    0) as num)
                .toInt();
            final jCount = ((map['justice'] ?? 0) as num).toInt();
            final aCount = ((map['attack'] ?? 0) as num).toInt();
            final mCount = ((map['miss'] ?? 0) as num).toInt();
            final judged = jc + jCount + aCount + mCount;
            final allJudged = totalNotes > 0 && judged >= totalNotes;
            final deltasRaw =
                (map['deltaHistoryMs'] ?? map['delta_history_ms']) as List?;
            final cat0Detail = _parseCat0Detail(
                  map['cat0_judge_detail'] ?? map['cat0JudgeDetail'],
                ) ??
                List<int>.unmodifiable(_cat0JudgeDetail);
            return PlayResult(
              musicId: ((map['musicId'] ??
                      map['music_id'] ??
                      song?.musicId ??
                      chart.musicId) as num)
                  .toInt(),
              diffIdx:
                  ((map['diffIdx'] ?? map['diff_idx'] ?? chart.diffIdx) as num)
                      .toInt(),
              songTitle: (map['songTitle'] ??
                  map['song_title'] ??
                  song?.title ??
                  chart.title) as String,
              constant: constant,
              score: score,
              rank: rank,
              singleRating: singleRating,
              maxCombo: ((map['maxCombo'] ?? map['max_combo'] ?? 0) as num)
                  .toInt()
                  .clamp(0, _maxComboCap),
              totalNotes: totalNotes,
              justiceCritical: jc,
              justice: jCount,
              attack: aCount,
              miss: mCount,
              fastCount: ((map['fastCount'] ?? map['fast_count'] ?? 0) as num)
                  .toInt(),
              lateCount: ((map['lateCount'] ?? map['late_count'] ?? 0) as num)
                  .toInt(),
              isFullCombo: (map['isFullCombo'] ??
                  map['is_full_combo'] ??
                  (allJudged && mCount == 0)) as bool,
              isAllJustice: (map['isAllJustice'] ??
                  map['is_all_justice'] ??
                  (allJudged && mCount == 0 && aCount == 0)) as bool,
              deltaHistoryMs: deltasRaw != null
                  ? deltasRaw.whereType<num>().map((e) => e.toDouble()).toList()
                  : List<double>.unmodifiable(_deltaHistoryMs),
              playedAtIso: (map['playedAtIso'] ??
                  map['played_at_iso'] ??
                  DateTime.now().toUtc().toIso8601String()) as String,
              syncedOnline:
                  (map['syncedOnline'] ?? map['synced_online'] ?? false) as bool,
              practiceMode: practiceMode,
              justiceHeaven: ((map['justiceHeaven'] ??
                      map['justice_heaven'] ??
                      _jhv) as num)
                  .toInt(),
              heavenCombo: ((map['heavenCombo'] ??
                      map['heaven_combo'] ??
                      _maxHeavenCombo) as num)
                  .toInt()
                  .clamp(0, _maxComboCap),
              isAllJusticeCritical: (map['isAllJusticeCritical'] ??
                  map['is_all_justice_critical'] ??
                  (allJudged && mCount == 0 && aCount == 0 && jCount == 0)) as bool,
              cat0JudgeDetail: cat0Detail,
            );
          }
        } catch (_) {}
      }
    }

    final s = _lastSnapshot;
    final constant = song?.fumenFor(chart.diffIdx)?.constant ?? chart.constant;
    final allJudged = _totalUnits > 0 && _judgedUnits >= _totalUnits;
    return PlayResult(
      musicId: song?.musicId ?? chart.musicId,
      diffIdx: chart.diffIdx,
      songTitle: song?.title ?? chart.title,
      constant: constant,
      score: s.score,
      rank: ChuniRatingMath.rankForScore(s.score),
      singleRating: ChuniRatingMath.singleSongRating(constant, s.score),
      maxCombo: s.maxCombo.clamp(0, _maxComboCap),
      totalNotes: chart.totalComboWeight,
      justiceCritical: s.justiceCritical,
      justice: s.justice,
      attack: s.attack,
      miss: s.miss,
      fastCount: s.fastCount,
      lateCount: s.lateCount,
      isFullCombo: allJudged && _m == 0,
      isAllJustice: allJudged && _m == 0 && _a == 0,
      deltaHistoryMs: List<double>.unmodifiable(_deltaHistoryMs),
      playedAtIso: DateTime.now().toUtc().toIso8601String(),
      practiceMode: practiceMode,
      justiceHeaven: _jhv,
      heavenCombo: _maxHeavenCombo,
      isAllJusticeCritical: allJudged && _m == 0 && _a == 0 && _j == 0,
      cat0JudgeDetail: List<int>.unmodifiable(_cat0JudgeDetail),
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final binBuf = _stepBinBuf;
    _stepBinBuf = null;
    if (binBuf != null) {
      calloc.free(binBuf);
    }
    _handle = 0;
    _litSetA.clear();
    _litSetB.clear();
    _activeSetA.clear();
    _activeSetB.clear();
    super.dispose();
  }
}
