import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../core_types/interfaces.dart';
import '../core_types/models.dart';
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

  NativeFfiLoader get nativeLoader => _native;
  DartFallbackEngine get fallbackEngine => _fallback;
  JudgeTimingConfig get loadedJudgeTiming => _loadedJudgeTiming;
  List<String> get loadedNativeSymbols => _native.loadedSymbols;
  bool get hasNativeVfsHandle => _nativeVfsHandle > 0;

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
    if (packDir != null && packDir.isNotEmpty) {
      final pd = Directory(packDir);
      if (await pd.exists()) {
        if (await Directory(p.join(pd.path, 'music')).exists() ||
            await File(p.join(pd.path, 'data.conf')).exists() ||
            await Directory(p.join(pd.path, 'extracted_audio_kit')).exists() ||
            await Directory(p.join(pd.path, 'extracted_ui_kit')).exists()) {
          addExtraDir(pd.path);
        }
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
              addExtraDir(entity.path);
            }
          } else if (entity is File &&
              entity.path.toLowerCase().endsWith('.chupack')) {
            addPackFile(entity.path);
          }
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

    return <String, dynamic>{
      'base_data_dir': ?baseDataDir,
      'option_dir': ?optionDir,
      'extra_layers': resolvedExtras,
      'pack_paths': resolvedPacks,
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

    // `P0-2`: Load `<mateRoot>/bin/JudgeTiming.ini` read-only once on mount so
    // native Rust `chuni_session_create` receives authentic timing windows!
    if (mateRoot != null && mateRoot.isNotEmpty) {
      final timingFile = File(p.join(mateRoot, 'bin', 'JudgeTiming.ini'));
      if (await timingFile.exists()) {
        try {
          final iniText = await timingFile.readAsString();
          _loadedJudgeTiming = JudgeTimingConfig.fromIni(iniText);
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
    final autoPlayRequested =
        (judgeConfig?['autoPlay'] ?? judgeConfig?['auto_play'] ?? false) == true;

    // AutoPlay is handled in pure Dart until Rust exposes auto_play mode.
    if (_native.hasJudgeSession && !autoPlayRequested) {
      try {
        final rawNativeChart =
            _rawNativeChartJson['${chart.musicId}:${chart.diffIdx}'];
        final chartJsonToSend =
            rawNativeChart ?? encodeChartForNativeSession(chart);
        // `P0-2`: Always serialize the loaded `JudgeTiming.ini` (or authentic
        // 60Hz-derived defaults + caller overrides) into Rust `JudgeConfig` JSON
        // instead of passing `null`!
        final timingCfg = JudgeTimingConfig.fromMap(
          judgeConfig,
          base: _loadedJudgeTiming,
        );
        final skillGaugeMode = (judgeConfig?['skill_gauge_mode'] ??
                judgeConfig?['skillGaugeMode'] ??
                'normal')
            .toString();
        final audioOffsetMs = ((judgeConfig?['audio_offset_ms'] ??
                judgeConfig?['audioOffsetMs'] ??
                0.0) as num)
            .toDouble();
        final laneTolHalfUnits = ((judgeConfig?['lane_tolerance_half_units'] ??
                judgeConfig?['laneToleranceHalfUnits'] ??
                0) as num)
            .toInt();
        final nativeJudgeCfg = (judgeConfig != null && judgeConfig.containsKey('tap'))
            ? judgeConfig
            : timingCfg.toNativeJudgeConfigJson(
                skillGaugeMode: skillGaugeMode,
                audioOffsetMs: audioOffsetMs,
                laneToleranceHalfUnits: laneTolHalfUnits,
              );
        final handle = _native.sessionCreate(chartJsonToSend, nativeJudgeCfg);
        if (handle > 0) {
          return ChartAwareNativeJudgeSession(
            loader: _native,
            sessionHandle: handle,
            chart: chart,
            holdGraceMs: timingCfg.holdGraceMs,
            timingConfig: timingCfg,
          );
        }
      } catch (_) {
        // Fall through to pure Dart session.
      }
    }

    return _fallback.createSession(chart, judgeConfig: judgeConfig);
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

    final bpm = chart.baseBpm > 0 ? chart.baseBpm : 120.0;
    final notesJson = chart.notes.map((n) {
      final path = n.slidePoints
          .map((pt) => <String, dynamic>{
                'abs_tick': pt.timeMs.round(),
                'time_ms': pt.timeMs,
                'lane': pt.lane,
                'width': pt.width,
                'is_curve': pt.isCurve,
                'height': 0.0,
              })
          .toList();
      // `P0-8` & `P1-2`: Preserve `air_crush` (`ALD`) and exact `HXD`/`SXD`/`SXC`
      // opcodes so native Rust `session.rs` distinguishes ExHold/ExSlide heads
      // and decorative `ALD (density==0)` (`judge_ticks_ms: []` -> 0 units).
      final kindStr = n.isAirCrush ? 'air_crush' : nativeKind(n.type);
      final rawOpcode = n.isAirCrush
          ? 'ALD'
          : switch (n.type) {
              NoteType.exTap => 'CHR',
              NoteType.hold => n.isEx ? 'HXD' : 'HLD',
              NoteType.slide => n.isEx ? 'SXD' : 'SLD',
              NoteType.slideCurve => n.isEx ? 'SXC' : 'SLC',
              _ => nativeKind(n.type).toUpperCase(),
            };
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
      };
    }).toList();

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
        'progjudge_bpm': bpm,
        'progjudge_aer': 0.0,
        'tutorial': false,
        'total_judge_count': chart.totalComboWeight,
        'duration_ms': chart.durationMs,
        'constant': chart.constant,
      },
      'bpm_segments': const <dynamic>[],
      'meter_segments': const <dynamic>[],
      'speed_events': const <dynamic>[],
      'notes': notesJson,
      'warnings': const <String>[],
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
        : 120.0;
    final durationMs = ((meta['duration_ms'] ?? 0) as num).toDouble();
    final totalCombo = (meta['total_judge_count'] ?? 1) as int;
    final constant = ((meta['constant'] ??
            fallbackSong?.fumenFor(diffIdx)?.constant ??
            0.0) as num)
        .toDouble();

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
      final rawPath = (item['path'] ?? const []) as List;
      final slidePoints = rawPath
          .whereType<Map<String, dynamic>>()
          .map((pt) => SlideControlPoint(
                timeMs: ((pt['time_ms'] ?? 0) as num).toDouble(),
                lane: ((pt['lane'] ?? 0) as num).toDouble(),
                width: ((pt['width'] ?? 4) as num).toDouble(),
                isCurve: (pt['is_curve'] ?? false) as bool,
                isVisible: true,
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
        'air_hold' => (NoteType.airHold, AirDirection.up),
        'air_action' || 'air_slide' || 'air_crush' => (NoteType.airAction, AirDirection.up),
        'damage' || 'mine' => (NoteType.damage, AirDirection.none),
        _ => (NoteType.tap, AirDirection.none),
      };

      final isAirCrush = kindStr == 'air_crush';
      final rawTicks = (item['judge_ticks_ms'] ?? const []) as List;
      final timeMs = ((item['time_ms'] ?? 0) as num).toDouble();
      final isSustained = DartJudgeSession.isSustainedNoteType(noteType);
      final allRawTicks =
          rawTicks.whereType<num>().map((e) => e.toDouble()).toList();
      final parsedTicks = isAirCrush
          // `P0-8`: Preserve exact AirCrush ticks (`[]` for decorative `density == 0` -> 0 units!).
          ? allRawTicks
          : allRawTicks.where((t) => !isSustained || t > timeMs + 0.5).toList();
      final omitHeadJudge = noteType == NoteType.airHold &&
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
      final rawOpcode = (item['raw_opcode'] ?? '').toString().toUpperCase();
      final isEx = noteType == NoteType.exTap ||
          rawOpcode == 'HXD' ||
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

class _NativeLongNoteState {
  _NativeLongNoteState(this.note);

  final ChartNote note;
  bool headJudged = false;
  bool headHit = false;
  double lastHeldMs = -1e9;
}

class _NativeFlickState {
  _NativeFlickState(this.note);

  final ChartNote note;
  bool touched = false;
  bool slashedEarly = false;
  bool resolved = false;
  double minCentroid = 0.0;
  double maxCentroid = 0.0;
  double lastCentroid = 0.0;
  int lastActiveLanes16 = 0;
  double touchDeltaMs = 0.0;
}

class _NativeExTapState {
  _NativeExTapState(this.note);

  final ChartNote note;
  bool resolved = false;
}

/// Chart-aware [NativeChuniJudgeSession] wrapping native Rust FFI
/// `chuni_session_*` handles.
///
/// Solves four critical FFI impedance mismatches with `SessionStepOutput`:
/// 1. Native `chuni_session_step` emits a `JudgeEvent` on the Hold/Slide/AirHold
///    head AND on every sustain tick, without returning `active_note_ids` or
///    `completed_note_ids`. A naive parser that adds every event's `note_id` to
///    `completedNoteIds` causes Hold (yellow), Slide (blue), & AirHold ribbons
///    to vanish instantly on head-hit! This session keeps sustained long notes
///    out of `completedNoteIds` until `nowMs >= note.effectiveEndMs` and tracks
///    exact per-frame `activeNoteIds` (bright held vs dimmed released/missed).
/// 2. Bridges brief touchscreen tremor release grace (`holdGraceMs`, default
///    150ms) and ±1-lane moving slide edge forgiveness into `sliderMask32`
///    without ever creating fake rising edges or triggering nearby mines.
/// 3. Enforces 100% authentic CHUNITHM arcade Flick (浅蓝键) mechanics with
///    exact [DartJudgeSession] parity: NO FAST ever (early contact/slide inside
///    `[-flickEarlyMs, +flickJcMs]` awards `JC` with `deltaMs >= 0.0`), late
///    slides award `LATE JUSTICE` / `LATE ATTACK`, tap-only without sliding
///    resolves to `LATE ATTACK` at timeout, and untouched Flicks resolve to
///    `MISS` — while keeping ALL `SessionSnapshot` and `PlayResult` counters
///    (`score`, `combo`, `maxCombo`, `jc/j/a/m`, `fastCount`, `lateCount`)
///    100% reconciled and desync-free.
/// 4. Enforces 100% authentic CHUNITHM arcade ExTap (黄键 / `NoteType.exTap`)
///    mechanics ("碰到就 JC", ONLY `JUSTICE CRITICAL` or `MISS` — NEVER
///    `JUSTICE`, NEVER `ATTACK`, NEVER `FAST`/`LATE`): fresh taps or lateral
///    slide-ins anywhere inside `[-exTapMs, +exTapMs]` and any held/sliding
///    contact at the judge line (`[-16.67ms, +exTapMs]`) resolve immediately to
///    `JUSTICE CRITICAL` (`deltaMs = 0.0`), while untouched notes past
///    `+exTapMs` resolve to `MISS`.
class ChartAwareNativeJudgeSession extends NativeChuniJudgeSession {
  ChartAwareNativeJudgeSession({
    required super.loader,
    required super.sessionHandle,
    required this.chart,
    this.holdGraceMs = 150.0,
    this.timingConfig = const JudgeTimingConfig(),
  })  : _handle = sessionHandle,
        _totalUnits = chart.totalComboWeight > 0 ? chart.totalComboWeight : 1,
        super(totalUnits: chart.totalComboWeight) {
    final cutWindowsList = DartJudgeSession.computeAuthenticCutWindows(
      chart.notes,
      timingConfig,
    );
    for (int i = 0; i < chart.notes.length; i++) {
      final note = chart.notes[i];
      _noteById[note.id] = note;
      final cw = cutWindowsList[i];
      if (cw != null) {
        _cutWindowsById[note.id] = cw;
      }
      if (DartJudgeSession.hasSustainBody(note)) {
        final state = _NativeLongNoteState(note);
        _longNotes.add(state);
        _longStateById[note.id] = state;
        if (note.type != NoteType.airHold) {
          final (tailLane, tailWidth) =
              DartJudgeSession.sampleNoteLaneWidth(note, note.effectiveEndMs);
          _holdSlideTails.add((
            endMs: note.effectiveEndMs,
            exactLaneMask16:
                DartJudgeSession.laneRangeMask16(tailLane, tailWidth, expand: 0),
          ));
        }
      } else if (note.type == NoteType.flick) {
        final fState = _NativeFlickState(note);
        _flickNotes.add(fState);
        _flickStateById[note.id] = fState;
      } else if (note.type == NoteType.exTap) {
        final eState = _NativeExTapState(note);
        _exTapNotes.add(eState);
        _exTapStateById[note.id] = eState;
      } else if (note.type == NoteType.damage) {
        _mineNotes.add(note);
      } else {
        _pointNotes.add(note);
      }
    }
  }

  final CompiledChart chart;
  final double holdGraceMs;
  final JudgeTimingConfig timingConfig;
  final int _totalUnits;

  int _handle;
  bool _disposed = false;
  SessionSnapshot _lastSnapshot = SessionSnapshot.empty;

  final Map<int, ChartNote> _noteById = <int, ChartNote>{};
  final Map<int, NoteLaneWindows> _cutWindowsById = <int, NoteLaneWindows>{};
  final Map<int, _NativeLongNoteState> _longStateById = <int, _NativeLongNoteState>{};
  final List<_NativeLongNoteState> _longNotes = <_NativeLongNoteState>[];
  final Map<int, _NativeFlickState> _flickStateById = <int, _NativeFlickState>{};
  final List<_NativeFlickState> _flickNotes = <_NativeFlickState>[];
  final Map<int, _NativeExTapState> _exTapStateById = <int, _NativeExTapState>{};
  final List<_NativeExTapState> _exTapNotes = <_NativeExTapState>[];
  final List<ChartNote> _mineNotes = <ChartNote>[];
  final List<ChartNote> _pointNotes = <ChartNote>[];

  int _judgedUnits = 0;
  int _earnedWeightX100 = 0;
  int _combo = 0;
  int _maxCombo = 0;
  int _jc = 0;
  int _j = 0;
  int _a = 0;
  int _m = 0;
  int _fastCount = 0;
  int _lateCount = 0;
  double _managedGaugeDelta = 0.0;
  double _prevRawGaugeRatio = 0.0;
  bool _isFullCombo = true;
  bool _isAllJustice = true;
  final Set<int> _activeNoteIds = <int>{};
  final Set<int> _completedNoteIds = <int>{};
  final List<double> _deltaHistoryMs = <double>[];

  int _prevRawSliderMask32 = 0;
  int _prevRawLaneMask16 = 0;
  int _prevEffectiveSliderMask32 = 0;
  int _prevEffectiveAirMask6 = 0;

  // Authentic CHUNITHM arcade post-Hold Mine immunity & early-miss suppression state.
  final List<({double endMs, int exactLaneMask16})> _holdSlideTails =
      <({double endMs, int exactLaneMask16})>[];
  int _suppressedRawCells32 = 0;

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

  int _computeMineDangerMask32(double nowMs) {
    int mask = 0;
    for (final mine in _mineNotes) {
      if (nowMs >= mine.timeMs - 60.0 && nowMs <= mine.timeMs + 40.0) {
        mask |= DartJudgeSession.cellSpanMask32(mine.lane, mine.width);
      }
    }
    return mask;
  }

  int _computeUpcomingPointNoteMask32(double nowMs) {
    int mask = 0;
    for (final n in _pointNotes) {
      if (_completedNoteIds.contains(n.id)) continue;
      if (n.isAirNote) continue;
      if (nowMs >= n.timeMs - 150.0 && nowMs <= n.timeMs + 150.0) {
        mask |= DartJudgeSession.cellSpanMask32(n.lane, n.width, expand: 0);
      }
    }
    return mask;
  }

  static int _exactCellRangeMask32(double lane, double width) {
    final start = lane.floor().clamp(0, 15);
    final end = (lane + math.max(1.0, width)).ceil().clamp(1, 16);
    int mask = 0;
    for (int i = start; i < end; i++) {
      mask |= (3 << (i * 2));
    }
    return mask;
  }

  /// `P0-1`: Exact 32-cell spatial geometry (`16 horizontal lanes × 2 vertical rows`,
  /// `cell = 2 * lane + row`). Every covered lane activates **both** vertical row bits
  /// (`0b11 << (2 * l)`), matching Rust `chuni_session::lane_mask32`.
  static int laneMask32(double lane, double width, int tolHalfUnits) {
    final pad = math.max(0, tolHalfUnits) * 0.5;
    final startLane = (lane - pad).floor().clamp(0, 16);
    final endLane = (lane + math.max(0.0, width) + pad).ceil().clamp(0, 16);
    if (startLane >= endLane) return 0;
    int mask = 0;
    for (int l = startLane; l < endLane; l++) {
      mask |= 0x3 << (l * 2);
    }
    return mask;
  }

  /// `P0-4`: Maximum touchscreen digitizer tremor bridge grace injected into native
  /// `sliderMask32` (capped at 1 frame @ 60Hz = `16.6667ms` so real `[KEEP]` 50/100/150ms
  /// drops are never masked into fake `JUSTICE CRITICAL`).
  static const double nativeTremorBridgeGraceMs = 1000.0 / 60.0;

  /// Computes the frame-frozen `earliestTargetMsPerLane[0..15]` (`0x00b44510`)
  /// across ALL pending `CUT = 1` ground head notes (`Tap`, `ExTap`, `HoldHead`,
  /// `SlideHead`) using exact `tol = 0` lanes and `CUT`-clamped bounds.
  List<double> _computeEarliestTargetMsPerLane(double t) {
    final earliest = List<double>.filled(16, double.infinity);

    void considerNote(ChartNote note) {
      final cw = _cutWindowsById[note.id];
      if (cw == null) return;
      final delta = t - note.timeMs;
      final lStart = note.lane.clamp(0, 15);
      final lEnd = (note.lane + note.width - 1).clamp(lStart, 15);
      for (int l = lStart; l <= lEnd; l++) {
        if (delta >= cw.laneFastMis[l] && delta <= cw.laneLateMis[l]) {
          if (note.timeMs < earliest[l]) {
            earliest[l] = note.timeMs;
          }
        }
      }
    }

    for (final n in _pointNotes) {
      if (_completedNoteIds.contains(n.id) || n.isAirNote) continue;
      considerNote(n);
    }
    for (final eSt in _exTapNotes) {
      if (eSt.resolved) continue;
      considerNote(eSt.note);
    }
    for (final st in _longNotes) {
      if (st.headJudged || st.note.type == NoteType.airHold) continue;
      considerNote(st.note);
    }
    return earliest;
  }

  bool _laneHasActiveNonMineGroundNote({
    required int lane,
    required double t,
  }) {
    final laneBit = 1 << lane;
    for (final st in _longNotes) {
      final note = st.note;
      if (note.type == NoteType.airHold) continue;
      if (st.headJudged && t >= note.timeMs && t < note.effectiveEndMs) {
        final (curLane, curWidth) =
            DartJudgeSession.sampleNoteLaneWidth(note, t);
        if ((DartJudgeSession.sustainBodyLaneMask16(note.type, curLane, curWidth) &
                laneBit) !=
            0) {
          return true;
        }
      } else if (!st.headJudged) {
        final cw = _cutWindowsById[note.id];
        final delta = t - note.timeMs;
        if (cw != null &&
            (DartJudgeSession.laneSpanMask16(note.lane, note.width, expand: 0) &
                    laneBit) !=
                0 &&
            delta >= cw.laneFastMis[lane] &&
            delta <= cw.laneLateMis[lane]) {
          return true;
        }
      }
    }
    for (final n in _pointNotes) {
      if (_completedNoteIds.contains(n.id) || n.isAirNote) continue;
      final cw = _cutWindowsById[n.id];
      final delta = t - n.timeMs;
      if (cw != null &&
          (DartJudgeSession.laneSpanMask16(n.lane, n.width, expand: 0) &
                  laneBit) !=
              0 &&
          delta >= cw.laneFastMis[lane] &&
          delta <= cw.laneLateMis[lane]) {
        return true;
      }
    }
    return false;
  }

  /// Computes the 32-cell mask of non-managed ground notes (`Tap`, `Hold`, `Slide`, `Mine`)
  /// that are genuinely active/hittable at offset-corrected time [t], so Flick/ExTap
  /// isolation masks out all unrelated cells without starving overlapping ground notes
  /// or leaking raw rising edges to Rust `FlickHead` (`P0-3`).
  int _computeNonManagedActiveGroundCells32(
    double t,
    List<double> earliestTargetMsPerLane,
  ) {
    int mask = 0;
    for (final n in _pointNotes) {
      if (_completedNoteIds.contains(n.id) || n.isAirNote) continue;
      final cw = _cutWindowsById[n.id];
      final delta = t - n.timeMs;
      final lStart = n.lane.clamp(0, 15);
      final lEnd = (n.lane + n.width - 1).clamp(lStart, 15);
      for (int l = lStart; l <= lEnd; l++) {
        final fastMin = cw?.laneFastMis[l] ?? -timingConfig.aMs;
        final lateMax = cw?.laneLateMis[l] ?? timingConfig.mMs;
        if (delta >= fastMin &&
            delta <= lateMax &&
            (n.timeMs - earliestTargetMsPerLane[l]).abs() <= 1.0) {
          mask |= (3 << (l * 2));
        }
      }
    }
    for (final st in _longNotes) {
      final n = st.note;
      if (n.type == NoteType.airHold) continue;
      if (!st.headJudged) {
        final cw = _cutWindowsById[n.id];
        final delta = t - n.timeMs;
        final lStart = n.lane.clamp(0, 15);
        final lEnd = (n.lane + n.width - 1).clamp(lStart, 15);
        for (int l = lStart; l <= lEnd; l++) {
          final fastMin = cw?.laneFastMis[l] ??
              -(n.isEx ? timingConfig.exTapMs : timingConfig.aMs);
          final lateMax = cw?.laneLateMis[l] ??
              (n.isEx ? timingConfig.exTapMs : timingConfig.mMs);
          if (delta >= fastMin &&
              delta <= lateMax &&
              (n.timeMs - earliestTargetMsPerLane[l]).abs() <= 1.0) {
            mask |= (3 << (l * 2));
          }
        }
      } else if (t >= n.timeMs && t <= n.effectiveEndMs + timingConfig.keepAMs) {
        final (l, w) = DartJudgeSession.sampleNoteLaneWidth(n, t);
        mask |= DartJudgeSession.sustainBodyCellMask32(n.type, l, w);
      }
    }
    for (final mine in _mineNotes) {
      if (_completedNoteIds.contains(mine.id)) continue;
      final delta = t - mine.timeMs;
      if (delta >= -timingConfig.mineBeforeMs &&
          delta <= timingConfig.mineAfterMs) {
        mask |= DartJudgeSession.cellSpanMask32(mine.lane, mine.width);
      }
    }
    return mask;
  }

  double _gaugeDeltaFor(JudgeKind kind) {
    final base = 1.2 / _totalUnits;
    switch (kind) {
      case JudgeKind.justiceCritical:
        return base * 1.1;
      case JudgeKind.justice:
        return base;
      case JudgeKind.attack:
        return base * 0.25;
      case JudgeKind.miss:
        return -math.max(base * 2.0, 0.02);
    }
  }

  void _applyManagedGaugeDelta(double delta, double rawGaugeRatio) {
    final current = (rawGaugeRatio + _managedGaugeDelta).clamp(0.0, 1.0);
    final next = (current + delta).clamp(0.0, 1.0);
    _managedGaugeDelta = next - rawGaugeRatio;
  }

  void _recordReconciledJudge({
    required JudgeKind kind,
    required double deltaMs,
    required bool recordTiming,
    bool isFastOverride = false,
    bool isLateOverride = false,
  }) {
    _judgedUnits++;
    switch (kind) {
      case JudgeKind.justiceCritical:
        _jc++;
        _earnedWeightX100 += 101;
        _combo++;
        break;
      case JudgeKind.justice:
        _j++;
        _earnedWeightX100 += 100;
        _combo++;
        break;
      case JudgeKind.attack:
        _a++;
        _earnedWeightX100 += 50;
        _combo++;
        _isAllJustice = false;
        break;
      case JudgeKind.miss:
        _m++;
        _combo = 0;
        _isFullCombo = false;
        _isAllJustice = false;
        break;
    }
    if (_combo > _maxCombo) _maxCombo = _combo;
    if (recordTiming && kind != JudgeKind.miss) {
      _deltaHistoryMs.add(deltaMs);
      // `P1-6`: Unified JHV deadband (`±16.666667ms` for Tap/Hold/Slide JC, `±1.0ms` for J/A).
      final isFast = kind == JudgeKind.justiceCritical
          ? deltaMs < -JudgeEvent.jhvDeadbandMs
          : (isFastOverride || deltaMs < -1.0);
      final isLate = kind == JudgeKind.justiceCritical
          ? deltaMs > JudgeEvent.jhvDeadbandMs
          : (isLateOverride || deltaMs > 1.0);
      if (isFast) {
        _fastCount++;
      } else if (isLate) {
        _lateCount++;
      }
    }
  }

  void _stepAuthenticFlicks({
    required double t,
    required int rawLaneMask16,
    required int rawLaneRisingMask16,
    required double rawGaugeRatio,
    required List<JudgeEvent> frameEvents,
  }) {
    for (final fSt in _flickNotes) {
      if (fSt.resolved) continue;
      final note = fSt.note;
      final delta = t - note.timeMs;

      void emitFlick(JudgeKind kind, double reportedDelta, bool recordTiming) {
        fSt.resolved = true;
        _completedNoteIds.add(note.id);
        _recordReconciledJudge(
          kind: kind,
          deltaMs: reportedDelta,
          recordTiming: recordTiming,
        );
        _applyManagedGaugeDelta(_gaugeDeltaFor(kind), rawGaugeRatio);
        frameEvents.add(JudgeEvent(
          noteId: note.id,
          kind: kind,
          deltaMs: reportedDelta,
          lane: note.lane,
          width: note.width,
          isAir: false,
          timeMs: t,
        ));
      }

      // Window expired (`dt > flickAMs`, default +166.667ms):
      if (delta > timingConfig.flickAMs) {
        if (fSt.slashedEarly) {
          emitFlick(JudgeKind.justiceCritical, 0.0, false);
        } else if (fSt.touched) {
          final verdict = DartJudgeSession.classifyAuthenticFlickTapOnlyTimeout(
            delta,
            timingConfig,
          );
          emitFlick(verdict.kind, verdict.deltaMs, true);
        } else {
          emitFlick(JudgeKind.miss, delta, false);
        }
        continue;
      }

      // Active `[FLICK.SLASH]` window: `[-flickEarlyMs, +flickAMs]` (`±166.667ms`, `CUT = 0`).
      if (delta >= -timingConfig.flickEarlyMs &&
          delta <= timingConfig.flickAMs) {
        final exactSpan =
            DartJudgeSession.laneSpanMask16(note.lane, note.width, expand: 0);
        final stage2Span =
            DartJudgeSession.laneSpanMask16(note.lane, note.width, expand: 1);
        final activeInStage2 = rawLaneMask16 & stage2Span;

        if (fSt.slashedEarly) {
          if (delta >= -timingConfig.flickJcMs) {
            emitFlick(JudgeKind.justiceCritical, 0.0, false);
          } else if (activeInStage2 == 0) {
            emitFlick(JudgeKind.justice, delta, true);
          }
          continue;
        }

        void commitSlash(double slashDelta) {
          if (slashDelta < -timingConfig.flickJcMs) {
            fSt.slashedEarly = true;
            return;
          }
          final verdict = DartJudgeSession.classifyAuthenticFlickSlide(
            slashDelta,
            timingConfig,
          );
          emitFlick(
            verdict.kind,
            verdict.deltaMs,
            verdict.kind != JudgeKind.justiceCritical,
          );
        }

        // Stage 1 (`0x00c446a9`): Requires `isLaneTrigger` rising edge on exact span (`tol = 0`).
        // Always waits for cross-frame centroid displacement (no single-frame `popCount >= 2` shortcut!).
        if (!fSt.touched) {
          final triggerInExact = rawLaneRisingMask16 & exactSpan;
          if (triggerInExact != 0) {
            final seedMask = activeInStage2 != 0 ? activeInStage2 : triggerInExact;
            final cx = DartJudgeSession.computeLaneCentroid16(seedMask)!;
            fSt.touched = true;
            fSt.minCentroid = cx;
            fSt.maxCentroid = cx;
            fSt.lastCentroid = cx;
            fSt.lastActiveLanes16 = activeInStage2;
            fSt.touchDeltaMs = delta;
          }
          continue;
        }

        // Stage 2 (`0x00c44800..0x00c44943`): Cross-frame centroid displacement >= 1.0 lane
        // inside `[lane-1..lane+w]` + outer-edge escape (`lane 0 -> -0.5`, `lane 15 -> 16.5`).
        if (activeInStage2 != 0) {
          final cx = DartJudgeSession.computeLaneCentroid16(activeInStage2)!;
          if (cx < fSt.minCentroid) fSt.minCentroid = cx;
          if (cx > fSt.maxCentroid) fSt.maxCentroid = cx;
          fSt.lastCentroid = cx;
          fSt.lastActiveLanes16 = activeInStage2;
          if (fSt.maxCentroid - fSt.minCentroid >= 1.0 - 1e-6) {
            commitSlash(delta);
          }
        } else if (fSt.lastActiveLanes16 != 0) {
          if (fSt.lastActiveLanes16 == (1 << 0)) {
            if (-0.5 < fSt.minCentroid) fSt.minCentroid = -0.5;
          } else if (fSt.lastActiveLanes16 == (1 << 15)) {
            if (16.5 > fSt.maxCentroid) fSt.maxCentroid = 16.5;
          }
          fSt.lastActiveLanes16 = 0;
          if (fSt.maxCentroid - fSt.minCentroid >= 1.0 - 1e-6) {
            commitSlash(delta);
          }
        }
      }
    }
  }

  void _stepAuthenticExTaps({
    required double t,
    required int rawLaneRisingMask16,
    required List<double> earliestTargetMsPerLane,
    required double rawGaugeRatio,
    required List<JudgeEvent> frameEvents,
  }) {
    void emitExTap(_NativeExTapState eSt, JudgeKind kind, double reportedDelta) {
      final note = eSt.note;
      eSt.resolved = true;
      _completedNoteIds.add(note.id);
      _recordReconciledJudge(
        kind: kind,
        deltaMs: reportedDelta,
        recordTiming: false,
      );
      _applyManagedGaugeDelta(_gaugeDeltaFor(kind), rawGaugeRatio);
      frameEvents.add(JudgeEvent(
        noteId: note.id,
        kind: kind,
        deltaMs: reportedDelta,
        lane: note.lane,
        width: note.width,
        isAir: false,
        timeMs: t,
      ));
    }

    // Authentic `CharaTapNote` (`vtable 0x01915310` -> `NotesBase::judgeTap` `0x00c3f0a0`):
    // strictly requires `isLaneTrigger` rising edge on exact chart lanes (`tol = 0`),
    // obeying `earliestTargetMsPerLane[0..15]` (zero motionless auto-hit, zero `expand: 1`).
    for (final eSt in _exTapNotes) {
      if (eSt.resolved) continue;
      final note = eSt.note;
      final cw = _cutWindowsById[note.id];
      final delta = t - note.timeMs;

      final missBound = cw?.maxLateMis ?? timingConfig.exTapMs;
      if (delta > missBound) {
        emitExTap(eSt, JudgeKind.miss, delta);
        continue;
      }

      if (rawLaneRisingMask16 == 0) continue;
      final lStart = note.lane.clamp(0, 15);
      final lEnd = (note.lane + note.width - 1).clamp(lStart, 15);
      bool matched = false;
      for (int l = lStart; l <= lEnd; l++) {
        if ((rawLaneRisingMask16 & (1 << l)) == 0) continue;
        final fastMin = cw?.laneFastMis[l] ?? -timingConfig.exTapMs;
        final lateMax = cw?.laneLateMis[l] ?? timingConfig.exTapMs;
        if (delta < fastMin || delta > lateMax) continue;
        if ((note.timeMs - earliestTargetMsPerLane[l]).abs() <= 1.0) {
          matched = true;
          break;
        }
      }
      if (matched) {
        emitExTap(eSt, JudgeKind.justiceCritical, 0.0);
      }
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

    final rawLaneMask16 = DartJudgeSession.sliderMask32ToLaneMask16(sliderMask32);
    final prevRawLaneMask16 = _prevRawLaneMask16;
    final rawCellRisingMask32 = sliderMask32 & (~_prevRawSliderMask32);
    int rawLaneRisingMask16 = rawLaneMask16 & (~prevRawLaneMask16);
    for (int lane = 0; lane < 16; lane++) {
      if ((rawCellRisingMask32 & (3 << (lane * 2))) != 0) {
        rawLaneRisingMask16 |= (1 << lane);
      }
    }
    _prevRawSliderMask32 = sliderMask32;
    _prevRawLaneMask16 = rawLaneMask16;

    // Maintain suppression tracking while fingers stay held down without
    // lifting, so masked inputs never become fake delayed rising edges.
    _suppressedRawCells32 &= sliderMask32;

    final mineDangerMask32 = _computeMineDangerMask32(nowMs);
    final pointConflictMask32 = _computeUpcomingPointNoteMask32(nowMs);

    int effectiveSliderMask32 = sliderMask32 & ~_suppressedRawCells32;
    int effectiveAirMask6 = airMask6;

    // 0a & 0b. Freeze per-lane `earliestTargetMsPerLane[0..15]` (`0x00b44510`)
    // and isolate Flick (Stage 2 `expand: 1`) & ExTap (exact `tol = 0`) spans
    // from native Rust `chuni_session_step` (`P0-3`), passing through any cell
    // genuinely needed by an active non-managed ground note at time `t`.
    final t = nowMs - timingConfig.judgeOffsetMs;
    final earliestTargetMsPerLane = _computeEarliestTargetMsPerLane(t);
    final nonManagedActiveCells32 =
        _computeNonManagedActiveGroundCells32(t, earliestTargetMsPerLane);
    final guardEarly = math.max(180.0, timingConfig.flickEarlyMs + 20.0);
    final guardLate = math.max(180.0, timingConfig.flickAMs + 20.0);
    for (final fSt in _flickNotes) {
      if (fSt.resolved) continue;
      final flick = fSt.note;
      final delta = t - flick.timeMs;
      if (delta < -guardEarly || delta > guardLate) continue;
      final cellSpan32 =
          DartJudgeSession.cellSpanMask32(flick.lane, flick.width, expand: 1);
      effectiveSliderMask32 &= ~(cellSpan32 & ~nonManagedActiveCells32);
    }

    final exGuard = math.max(150.0, timingConfig.exTapMs + 40.0);
    for (final eSt in _exTapNotes) {
      if (eSt.resolved) continue;
      final exNote = eSt.note;
      final delta = t - exNote.timeMs;
      if (delta < -exGuard || delta > exGuard) continue;
      final cellSpan32 =
          DartJudgeSession.cellSpanMask32(exNote.lane, exNote.width, expand: 0);
      effectiveSliderMask32 &= ~(cellSpan32 & ~nonManagedActiveCells32);
    }

    // 0c. Authentic Protection 1 (zero early FAST MISS `< -aMs`, `tol = 0`) and
    //     Protection 4 (`[MINE]` `[-35.0, +16.67]ms` + 50ms post-Hold immunity).
    //     Non-authentic Layer 2A (`prevAdjLaneMask16` / `activeHoldNeighborMask16`),
    //     Layer 2B (`66.67ms ±1` lockout), and `tol = 1` neighbor remapping are
    //     removed so native Rust `chuni_core.dll` executes authentic `CUT=1` /
    //     `MINIMALIZE=1` / `FAST_FIX=-33.333ms` overlap clamping & `巻き込み`!
    int mineImmuneLaneMask16 = 0;
    for (final tail in _holdSlideTails) {
      if (t >= tail.endMs - 1.0 &&
          t <= tail.endMs + DartJudgeSession.minePostHoldImmunityMs) {
        mineImmuneLaneMask16 |= tail.exactLaneMask16;
      }
    }

    if (rawLaneRisingMask16 != 0) {
      for (int lane = 0; lane < 16; lane++) {
        final laneBit = 1 << lane;
        if ((rawLaneRisingMask16 & laneBit) == 0) continue;
        final laneCellsMask = 3 << (lane * 2);
        if ((effectiveSliderMask32 & laneCellsMask) == 0) continue;

        // Protection 1: NO early FAST MISS on Tap/Hold/Slide in (-mMs - 20ms, -aMs).
        bool inEarlyMissBand = false;
        for (final n in _pointNotes) {
          if (_completedNoteIds.contains(n.id) || n.isAirNote) continue;
          final delta = t - n.timeMs;
          if (delta >= -(timingConfig.mMs + 20.0) &&
              delta < -timingConfig.aMs &&
              (DartJudgeSession.laneSpanMask16(n.lane, n.width, expand: 0) &
                      laneBit) !=
                  0) {
            inEarlyMissBand = true;
            break;
          }
        }
        if (!inEarlyMissBand) {
          for (final st in _longNotes) {
            if (st.headJudged || st.note.type == NoteType.airHold) continue;
            final n = st.note;
            final delta = t - n.timeMs;
            final bound = n.isEx
                ? math.max(timingConfig.aMs, timingConfig.exTapMs)
                : timingConfig.aMs;
            if (delta >= -(timingConfig.mMs + 20.0) &&
                delta < -bound &&
                (DartJudgeSession.laneSpanMask16(n.lane, n.width, expand: 0) &
                        laneBit) !=
                    0) {
              inEarlyMissBand = true;
              break;
            }
          }
        }
        if (inEarlyMissBand &&
            !_laneHasActiveNonMineGroundNote(lane: lane, t: t)) {
          _suppressedRawCells32 |= (sliderMask32 & laneCellsMask);
          effectiveSliderMask32 &= ~laneCellsMask;
          continue;
        }
      }
    }

    // Protection 4 (`P0-9`): Authentic `[MINE]` active hit window `[-35.0ms, +16.667ms]`
    // (`[-2.1F, +1.0F] @ 60Hz`, exact lane only) + 50ms post-Hold/Slide release immunity!
    final mineBeforeMs = timingConfig.mineBeforeMs;
    final mineAfterMs = timingConfig.mineAfterMs;
    for (final mine in _mineNotes) {
      if (_completedNoteIds.contains(mine.id)) continue;
      final delta = t - mine.timeMs;
      final outsideTightWindow = (delta >= -150.0 && delta < -mineBeforeMs) ||
          (delta > mineAfterMs && delta <= 150.0);
      final insideTightWindow =
          delta >= -mineBeforeMs && delta <= mineAfterMs;
      if (!outsideTightWindow && !insideTightWindow) continue;
      final startLane = mine.lane.clamp(0, 15);
      final endLane = (mine.lane + mine.width).clamp(1, 16);
      for (int l = startLane; l < endLane; l++) {
        final shouldShield = outsideTightWindow ||
            (insideTightWindow && (mineImmuneLaneMask16 & (1 << l)) != 0);
        if (!shouldShield) continue;
        if (!_laneHasActiveNonMineGroundNote(lane: l, t: t)) {
          effectiveSliderMask32 &= ~(3 << (l * 2));
        }
      }
    }

    // 1. Update touch timestamps and bridge brief digitizer tremor (`<= 16.67ms`, 1F@60Hz)
    //    plus authentic `[SLIDE.01..03]` (+0.45 lane each side for `width <= 3`) using
    //    offset-corrected `t` (`P0-4`). `Hold` and `Slide (width >= 4)` use exact `tol = 0`.
    final tremorBridgeMs = math.min(holdGraceMs, nativeTremorBridgeGraceMs);
    for (final st in _longNotes) {
      final note = st.note;
      if (t < note.timeMs - 140.0 || t >= note.effectiveEndMs) {
        continue;
      }

      if (note.type == NoteType.airHold) {
        final handInAir = airMask6 != 0 || airMotion != 0;
        if (handInAir && t >= note.timeMs - 160.0) {
          st.lastHeldMs = t;
        } else if (!handInAir &&
            st.headJudged &&
            t >= note.timeMs &&
            (t - st.lastHeldMs) <= tremorBridgeMs) {
          effectiveAirMask6 |=
              (_prevEffectiveAirMask6 != 0 ? _prevEffectiveAirMask6 : 0x01);
        }
        continue;
      }

      final (curLane, curWidth) =
          DartJudgeSession.sampleNoteLaneWidth(note, t);
      final exactLane16 =
          DartJudgeSession.laneRangeMask16(curLane, curWidth, expand: 0);
      final bodyLane16 =
          DartJudgeSession.sustainBodyLaneMask16(note.type, curLane, curWidth);
      final isTouchingExact = (rawLaneMask16 & exactLane16) != 0;
      final isTouchingBody = (rawLaneMask16 & bodyLane16) != 0;

      if (isTouchingBody) {
        st.lastHeldMs = t;
        // For narrow `[SLIDE.01..03]` (`width <= 3`, `+0.45` lane authentic margin),
        // bridge the interpolated center lane if touching the +0.45 outer margin.
        if (st.headJudged && !isTouchingExact && t >= note.timeMs) {
          final centerLane = (curLane + curWidth * 0.5).floor().clamp(0, 15);
          final bridgeBit = 1 << (centerLane * 2);
          if ((bridgeBit & mineDangerMask32) == 0 &&
              (bridgeBit & pointConflictMask32) == 0) {
            effectiveSliderMask32 |= bridgeBit;
          }
        }
      } else if (st.headJudged &&
          t >= note.timeMs &&
          (t - st.lastHeldMs) <= tremorBridgeMs) {
        // 1-frame digitizer tremor bridge only (<= 16.67ms): never masks 50..150ms drops!
        final exactCells32 = _exactCellRangeMask32(curLane, curWidth);
        final keptPrev =
            (_prevEffectiveSliderMask32 & exactCells32) & ~mineDangerMask32;
        if (keptPrev != 0) {
          effectiveSliderMask32 |= keptPrev;
        } else {
          final centerLane = (curLane + curWidth * 0.5).floor().clamp(0, 15);
          final bridgeBit = 1 << (centerLane * 2);
          if ((bridgeBit & mineDangerMask32) == 0 &&
              (bridgeBit & pointConflictMask32) == 0) {
            effectiveSliderMask32 |= bridgeBit;
          }
        }
      }
    }

    final raw = loader.sessionStepJson(
      _handle,
      nowMs,
      effectiveSliderMask32,
      effectiveAirMask6,
      airMotion,
    );
    _prevEffectiveSliderMask32 = effectiveSliderMask32;
    _prevEffectiveAirMask6 = effectiveAirMask6;

    if (raw == null || raw.isEmpty) return _lastSnapshot;
    try {
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        _lastSnapshot = _parseSnapshot(
          map,
          nowMs: nowMs,
          rawLaneMask16: rawLaneMask16,
          rawLaneRisingMask16: rawLaneRisingMask16,
          earliestTargetMsPerLane: earliestTargetMsPerLane,
          airMask6: airMask6,
          airMotion: airMotion,
        );
      }
    } catch (_) {}
    return _lastSnapshot;
  }

  SessionSnapshot _parseSnapshot(
    Map<String, dynamic> j, {
    required double nowMs,
    required int rawLaneMask16,
    required int rawLaneRisingMask16,
    required List<double> earliestTargetMsPerLane,
    required int airMask6,
    required int airMotion,
  }) {
    final double rawGaugeRatio;
    if (j['gaugeRatio'] != null || j['gauge_ratio'] != null) {
      rawGaugeRatio =
          ((j['gaugeRatio'] ?? j['gauge_ratio']) as num).toDouble().clamp(0.0, 1.0);
    } else if (j['gauge_value'] != null) {
      // Rust `SessionStepOutput.gauge_value` is on a 0..100 scale.
      rawGaugeRatio =
          ((j['gauge_value'] as num).toDouble() / 100.0).clamp(0.0, 1.0);
    } else {
      rawGaugeRatio = 0.0;
    }

    final eventsRaw =
        (j['events'] ?? j['recentEvents'] ?? j['recent_events'] ?? const [])
            as List;
    final frameEvents = <JudgeEvent>[];
    int suppressedCount = 0;
    int acceptedCount = 0;
    double suppressedExpectedGaugeDelta = 0.0;

    for (final item in eventsRaw) {
      if (item is! Map<String, dynamic>) continue;
      final gradeRaw =
          (item['grade'] ?? item['kind'] ?? 'justice_critical').toString();
      final kind = _parseJudgeKind(gradeRaw);
      final noteKind = (item['kind'] ?? '').toString();
      final deltaMs =
          ((item['delta_ms'] ?? item['deltaMs'] ?? 0.0) as num).toDouble();
      final noteId = (item['note_id'] ?? item['noteId'] ?? 0) as int;
      final isAir =
          (item['is_air'] ?? item['isAir'] ?? _isAirKindName(noteKind)) as bool;

      // Suppress ALL raw native Flick & ExTap events (e.g. premature single-tap
      // Flick, FAST Flick/ExTap, non-JC ExTap, or stale Rust timeout MISS) and
      // undo their native gauge change; authentic CHUNITHM Flick & ExTap
      // judgements are emitted by `_stepAuthenticFlicks` / `_stepAuthenticExTaps`.
      if (_flickStateById.containsKey(noteId) ||
          _exTapStateById.containsKey(noteId)) {
        suppressedCount++;
        suppressedExpectedGaugeDelta += _gaugeDeltaFor(kind);
        continue;
      }

      acceptedCount++;
      frameEvents.add(JudgeEvent(
        noteId: noteId,
        kind: kind,
        deltaMs: deltaMs,
        lane: (item['lane'] ?? 0) as int,
        width: (item['width'] ?? 4) as int,
        isAir: isAir,
        timeMs:
            ((item['time_ms'] ?? item['timeMs'] ?? nowMs) as num).toDouble(),
      ));

      // CRITICAL FIX: Never add sustained Hold/Slide/AirHold notes to
      // `_completedNoteIds` on head-hit or intermediate sustain tick events!
      final longState = _longStateById[noteId];
      final wasAlreadyHeadJudged = longState?.headJudged ?? false;
      if (longState != null) {
        longState.headJudged = true;
        if (kind != JudgeKind.miss && nowMs <= longState.note.timeMs + 160.0) {
          longState.headHit = true;
          if (nowMs > longState.lastHeldMs) {
            longState.lastHeldMs = nowMs;
          }
        }
      } else {
        _completedNoteIds.add(noteId);
      }

      final parsedNote = _noteById[noteId];
      final isSustainTickEvent = wasAlreadyHeadJudged;
      final isNeverFastLateNote = parsedNote != null &&
          (parsedNote.isEx ||
              parsedNote.type == NoteType.damage ||
              parsedNote.isAirCrush ||
              (parsedNote.isAirNote && kind == JudgeKind.justiceCritical));
      _recordReconciledJudge(
        kind: kind,
        deltaMs: (isSustainTickEvent || isNeverFastLateNote) ? 0.0 : deltaMs,
        recordTiming:
            kind != JudgeKind.miss && !isSustainTickEvent && !isNeverFastLateNote,
        isFastOverride: !isSustainTickEvent &&
            !isNeverFastLateNote &&
            item['is_fast'] == true,
        isLateOverride: !isSustainTickEvent &&
            !isNeverFastLateNote &&
            item['is_late'] == true,
      );
    }

    if (suppressedCount > 0) {
      if (acceptedCount == 0) {
        _managedGaugeDelta -= (rawGaugeRatio - _prevRawGaugeRatio);
      } else {
        _managedGaugeDelta -= suppressedExpectedGaugeDelta;
      }
    }
    _prevRawGaugeRatio = rawGaugeRatio;

    // Evaluate all Flick notes with 100% authentic CHUNITHM arcade rules
    // (identical to DartJudgeSession: `[FLICK.SLASH]` ±83.33ms JC w/ zero FAST/LATE,
    // cross-frame centroid >= 1.0 lane + -0.5/16.5 edge escape, tap-only -> LATE ATTACK).
    if (_flickNotes.isNotEmpty) {
      _stepAuthenticFlicks(
        t: nowMs - timingConfig.judgeOffsetMs,
        rawLaneMask16: rawLaneMask16,
        rawLaneRisingMask16: rawLaneRisingMask16,
        rawGaugeRatio: rawGaugeRatio,
        frameEvents: frameEvents,
      );
    }

    // Evaluate all ExTap notes with 100% authentic `CharaTapNote` rules
    // (ONLY JC or MISS, zero FAST/LATE, strictly `isLaneTrigger` rising edge on
    // exact lanes `tol = 0` obeying `earliestTargetMsPerLane[0..15]`).
    if (_exTapNotes.isNotEmpty) {
      _stepAuthenticExTaps(
        t: nowMs - timingConfig.judgeOffsetMs,
        rawLaneRisingMask16: rawLaneRisingMask16,
        earliestTargetMsPerLane: earliestTargetMsPerLane,
        rawGaugeRatio: rawGaugeRatio,
        frameEvents: frameEvents,
      );
    }

    // Recompute active-held vs released-dimmed vs completed state for every
    // sustained Hold/Slide/AirHold note in the chart.
    final tVis = nowMs - timingConfig.judgeOffsetMs;
    _activeNoteIds.clear();
    for (final st in _longNotes) {
      final note = st.note;
      if (tVis >= note.effectiveEndMs) {
        _completedNoteIds.add(note.id);
        continue;
      }
      // Guard: ensure an in-flight long note is NEVER prematurely completed.
      _completedNoteIds.remove(note.id);

      if (tVis < note.timeMs - 140.0) continue;

      if (note.type == NoteType.airHold) {
        final handInAir = airMask6 != 0 || airMotion != 0;
        final withinGrace = (tVis - st.lastHeldMs) <= timingConfig.airHoldJcMs;
        if ((st.headJudged || handInAir) &&
            (handInAir || withinGrace) &&
            tVis >= note.timeMs - 120.0) {
          _activeNoteIds.add(note.id);
        }
      } else {
        final (curLane, curWidth) =
            DartJudgeSession.sampleNoteLaneWidth(note, tVis);
        final bodyLane16 = DartJudgeSession.sustainBodyLaneMask16(
          note.type,
          curLane,
          curWidth,
        );
        final isTouchingNow = (rawLaneMask16 & bodyLane16) != 0;
        final withinGrace = (tVis - st.lastHeldMs) <= timingConfig.keepJcMs;
        final isHeldNow = (isTouchingNow &&
                (st.headJudged || tVis >= note.timeMs - 100.0)) ||
            (st.headJudged && withinGrace);
        if (isHeldNow) {
          _activeNoteIds.add(note.id);
        }
      }
    }

    // Merge any explicit active/completed IDs from a mock/future native SDK,
    // strictly enforcing the invariant that sustained notes never complete
    // before `effectiveEndMs`.
    final activeRaw =
        (j['activeNoteIds'] ?? j['active_note_ids'] ?? const []) as List;
    for (final id in activeRaw.whereType<num>().map((e) => e.toInt())) {
      final note = _noteById[id];
      if (note == null || nowMs < note.effectiveEndMs) {
        _activeNoteIds.add(id);
      }
    }
    final completedRaw =
        (j['completedNoteIds'] ?? j['completed_note_ids']) as List?;
    if (completedRaw != null) {
      for (final id in completedRaw.whereType<num>().map((e) => e.toInt())) {
        final st = _longStateById[id];
        if (st == null || nowMs >= st.note.effectiveEndMs) {
          _completedNoteIds.add(id);
        }
      }
    }

    // `P0-10`: Exact authentic CHUNITHM integer-floor 1,010,000 score formula.
    final remaining =
        _totalUnits > _judgedUnits ? (_totalUnits - _judgedUnits) : 0;
    final computedMaxPossible = _totalUnits <= 0
        ? 0
        : (((_earnedWeightX100 + remaining * 101) * 10000) ~/ _totalUnits)
            .clamp(0, 1010000);

    final hasManagedNotes = _flickNotes.isNotEmpty || _exTapNotes.isNotEmpty;
    final reconciledScore = _totalUnits <= 0
        ? 0
        : ((_earnedWeightX100 * 10000) ~/ _totalUnits).clamp(0, 1010000);
    final double gaugeRatio = hasManagedNotes
        ? (rawGaugeRatio + _managedGaugeDelta).clamp(0.0, 1.0)
        : rawGaugeRatio;

    final deltasRaw = (j['deltaHistoryMs'] ?? j['delta_history_ms']) as List?;

    return SessionSnapshot(
      nowMs: ((j['nowMs'] ?? j['now_ms'] ?? nowMs) as num).toDouble(),
      score: hasManagedNotes ? reconciledScore : (j['score'] ?? 0) as int,
      maxPossibleScore: hasManagedNotes
          ? computedMaxPossible
          : (j['maxPossibleScore'] ??
                  j['max_possible_score'] ??
                  computedMaxPossible)
              as int,
      combo: hasManagedNotes ? _combo : (j['combo'] ?? 0) as int,
      maxCombo: hasManagedNotes
          ? _maxCombo
          : (j['maxCombo'] ?? j['max_combo'] ?? 0) as int,
      justiceCritical: hasManagedNotes
          ? _jc
          : (j['justiceCritical'] ?? j['justice_critical'] ?? _jc) as int,
      justice: hasManagedNotes ? _j : (j['justice'] ?? _j) as int,
      attack: hasManagedNotes ? _a : (j['attack'] ?? _a) as int,
      miss: hasManagedNotes ? _m : (j['miss'] ?? _m) as int,
      fastCount: hasManagedNotes
          ? _fastCount
          : (j['fastCount'] ?? j['fast_count'] ?? _fastCount) as int,
      lateCount: hasManagedNotes
          ? _lateCount
          : (j['lateCount'] ?? j['late_count'] ?? _lateCount) as int,
      gaugeRatio: gaugeRatio,
      isFullCombo: hasManagedNotes
          ? _isFullCombo
          : (j['isFullCombo'] ?? j['is_full_combo'] ?? _isFullCombo) as bool,
      isAllJustice: hasManagedNotes
          ? _isAllJustice
          : (j['isAllJustice'] ?? j['is_all_justice'] ?? _isAllJustice) as bool,
      recentEvents: List<JudgeEvent>.unmodifiable(frameEvents),
      activeNoteIds: Set<int>.unmodifiable(_activeNoteIds),
      completedNoteIds: Set<int>.unmodifiable(_completedNoteIds),
      deltaHistoryMs: hasManagedNotes
          ? List<double>.unmodifiable(_deltaHistoryMs)
          : (deltasRaw != null
              ? deltasRaw.whereType<num>().map((e) => e.toDouble()).toList()
              : List<double>.unmodifiable(_deltaHistoryMs)),
    );
  }

  @override
  PlayResult finish({
    required SongEntry? song,
    required CompiledChart chart,
    bool practiceMode = false,
  }) {
    // When Flick or ExTap notes are managed by authentic Dart-side parity,
    // construct PlayResult directly from the reconciled counters so native
    // Rust's un-overridden counters never desync the final result!
    if (_flickNotes.isEmpty && _exTapNotes.isEmpty && !_disposed && _handle > 0) {
      final raw = loader.sessionResultJson(_handle);
      if (raw != null && raw.isNotEmpty) {
        try {
          final map = jsonDecode(raw);
          if (map is Map<String, dynamic>) {
            final score = (map['score'] ?? 0) as int;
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
            final deltasRaw =
                (map['deltaHistoryMs'] ?? map['delta_history_ms']) as List?;
            return PlayResult(
              musicId: (map['musicId'] ??
                  map['music_id'] ??
                  song?.musicId ??
                  chart.musicId) as int,
              diffIdx: (map['diffIdx'] ?? map['diff_idx'] ?? chart.diffIdx) as int,
              songTitle: (map['songTitle'] ??
                  map['song_title'] ??
                  song?.title ??
                  chart.title) as String,
              constant: constant,
              score: score,
              rank: rank,
              singleRating: singleRating,
              maxCombo: (map['maxCombo'] ?? map['max_combo'] ?? 0) as int,
              totalNotes: (map['totalNotes'] ??
                  map['total_notes'] ??
                  chart.totalComboWeight) as int,
              justiceCritical:
                  (map['justiceCritical'] ?? map['justice_critical'] ?? 0) as int,
              justice: (map['justice'] ?? 0) as int,
              attack: (map['attack'] ?? 0) as int,
              miss: (map['miss'] ?? 0) as int,
              fastCount: (map['fastCount'] ?? map['fast_count'] ?? 0) as int,
              lateCount: (map['lateCount'] ?? map['late_count'] ?? 0) as int,
              isFullCombo:
                  (map['isFullCombo'] ?? map['is_full_combo'] ?? false) as bool,
              isAllJustice:
                  (map['isAllJustice'] ?? map['is_all_justice'] ?? false) as bool,
              deltaHistoryMs: deltasRaw != null
                  ? deltasRaw.whereType<num>().map((e) => e.toDouble()).toList()
                  : List<double>.unmodifiable(_deltaHistoryMs),
              playedAtIso: (map['playedAtIso'] ??
                  map['played_at_iso'] ??
                  DateTime.now().toUtc().toIso8601String()) as String,
              syncedOnline:
                  (map['syncedOnline'] ?? map['synced_online'] ?? false) as bool,
              practiceMode: practiceMode,
            );
          }
        } catch (_) {}
      }
    }

    final s = _lastSnapshot;
    final constant = song?.fumenFor(chart.diffIdx)?.constant ?? chart.constant;
    // `P1-3`: Incomplete / early-aborted sessions NEVER award FC or AJ!
    final allJudged = _totalUnits > 0 && _judgedUnits >= _totalUnits;
    return PlayResult(
      musicId: song?.musicId ?? chart.musicId,
      diffIdx: chart.diffIdx,
      songTitle: song?.title ?? chart.title,
      constant: constant,
      score: s.score,
      rank: ChuniRatingMath.rankForScore(s.score),
      singleRating: ChuniRatingMath.singleSongRating(constant, s.score),
      maxCombo: s.maxCombo,
      totalNotes: chart.totalComboWeight,
      justiceCritical: s.justiceCritical,
      justice: s.justice,
      attack: s.attack,
      miss: s.miss,
      fastCount: s.fastCount,
      lateCount: s.lateCount,
      isFullCombo: allJudged && s.isFullCombo && _m == 0,
      isAllJustice: allJudged && s.isAllJustice && _a == 0 && _m == 0,
      deltaHistoryMs: s.deltaHistoryMs,
      playedAtIso: DateTime.now().toUtc().toIso8601String(),
      practiceMode: practiceMode,
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _handle = 0;
    super.dispose();
  }
}
