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

  NativeFfiLoader get nativeLoader => _native;
  DartFallbackEngine get fallbackEngine => _fallback;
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
    final resolvedExtras = <String>[...?extraLayers];
    final resolvedPacks = <String>[];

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

    if (packDir != null && packDir.isNotEmpty) {
      final pd = Directory(packDir);
      if (await pd.exists()) {
        if (await Directory(p.join(pd.path, 'music')).exists() ||
            await File(p.join(pd.path, 'data.conf')).exists()) {
          resolvedExtras.add(pd.path);
        }
        await for (final entity in pd.list(followLinks: false)) {
          if (entity is Directory) {
            final name = p.basename(entity.path);
            if (name == 'music' || name == 'cueFile') continue;
            if (await Directory(p.join(entity.path, 'music')).exists() ||
                await File(p.join(entity.path, 'data.conf')).exists()) {
              resolvedExtras.add(entity.path);
            }
          } else if (entity is File && entity.path.toLowerCase().endsWith('.chupack')) {
            resolvedPacks.add(entity.path);
          }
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
        final handle = _native.vfsMount(cfg);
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
        // Pass null judgeCfg when no full Rust JudgeConfig map is supplied so
        // Rust uses its built-in JudgeTiming.ini defaults cleanly.
        final nativeJudgeCfg = (judgeConfig != null && judgeConfig.containsKey('tap'))
            ? judgeConfig
            : null;
        final handle = _native.sessionCreate(chartJsonToSend, nativeJudgeCfg);
        if (handle > 0) {
          final timingCfg = JudgeTimingConfig.fromMap(judgeConfig);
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
      return <String, dynamic>{
        'id': n.id,
        'kind': nativeKind(n.type),
        'measure': 0,
        'tick': 0,
        'abs_tick': n.timeMs.round(),
        'time_ms': n.timeMs,
        'end_abs_tick': n.effectiveEndMs.round(),
        'end_time_ms': n.effectiveEndMs,
        'lane': n.lane,
        'width': n.width,
        'height': 0.0,
        'raw_opcode': n.isEx ? 'CHR' : nativeKind(n.type).toUpperCase(),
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
          // Execute Symphonia/vgmstream transcoding on a worker isolate so
          // multi-megabyte audio decodes never stall the Flutter UI thread or
          // trigger Android ANRs on song entry.
          rc = await Isolate.run<int>(() {
            final workerLoader = NativeFfiLoader(overrideLibraryPath: libPath);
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
          // Run heavy ZIP SHA-256 verification & extraction on a worker isolate
          // so the UI thread stays responsive and never triggers Android ANR.
          raw = await Isolate.run<String?>(() {
            final workerLoader = NativeFfiLoader(overrideLibraryPath: libPath);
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

      final rawTicks = (item['judge_ticks_ms'] ?? const []) as List;
      final timeMs = ((item['time_ms'] ?? 0) as num).toDouble();
      final isSustained = DartJudgeSession.isSustainedNoteType(noteType);
      final parsedTicks = rawTicks
          .whereType<num>()
          .map((e) => e.toDouble())
          .where((t) => !isSustained || t > timeMs + 0.5)
          .toList();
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
  bool resolved = false;
  int initialLaneMask16 = 0;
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
    for (final note in chart.notes) {
      _noteById[note.id] = note;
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
  final Map<int, _NativeLongNoteState> _longStateById = <int, _NativeLongNoteState>{};
  final List<_NativeLongNoteState> _longNotes = <_NativeLongNoteState>[];
  final Map<int, _NativeFlickState> _flickStateById = <int, _NativeFlickState>{};
  final List<_NativeFlickState> _flickNotes = <_NativeFlickState>[];
  final Map<int, _NativeExTapState> _exTapStateById = <int, _NativeExTapState>{};
  final List<_NativeExTapState> _exTapNotes = <_NativeExTapState>[];
  final List<ChartNote> _mineNotes = <ChartNote>[];
  final List<ChartNote> _pointNotes = <ChartNote>[];

  int _judgedUnits = 0;
  double _earnedWeight = 0.0;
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

  // Authentic CHUNITHM arcade Judge Protection state (100% Dart + Rust parity).
  final List<double> _lastJudgedTimeByLane = List<double>.filled(16, -1e9);
  final List<double> _lastJudgedNoteTimeByLane = List<double>.filled(16, -1e9);
  final List<({double endMs, int exactLaneMask16})> _holdSlideTails =
      <({double endMs, int exactLaneMask16})>[];
  int _suppressedRawCells32 = 0;
  final List<int> _remappedLaneCell32 = List<int>.filled(16, 0);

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
        mask |= DartJudgeSession.cellSpanMask32(n.lane, n.width, expand: 1);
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

  /// Exact Dart mirror of Rust `chuni_session::lane_mask32(lane, width, tol_half_units)`.
  static int _rustLaneMask32(double lane, double width, int tolHalfUnits) {
    final start = ((lane * 2.0).floor() - tolHalfUnits).clamp(0, 32);
    final end = (((lane + math.max(0.0, width)) * 2.0).ceil() + tolHalfUnits)
        .clamp(0, 32);
    if (start >= end) return 0;
    final span = end - start;
    if (span >= 32) return 0xFFFFFFFF;
    return ((1 << span) - 1) << start;
  }

  void _recordLaneJudged(
    int lane,
    int width,
    double judgedAtMs,
    double noteTimeMs,
  ) {
    final span = DartJudgeSession.laneSpanMask16(lane, width);
    for (int l = 0; l < 16; l++) {
      if ((span & (1 << l)) != 0) {
        _lastJudgedTimeByLane[l] = judgedAtMs;
        _lastJudgedNoteTimeByLane[l] = noteTimeMs;
      }
    }
  }

  bool _isFastAttackProtectedLane({
    required int lane,
    required double t,
    required double noteTimeMs,
    required int prevAdjLaneMask16,
    required int activeHoldNeighborMask16,
  }) {
    final bit = 1 << lane;
    if ((bit & (prevAdjLaneMask16 | activeHoldNeighborMask16)) != 0) {
      return true;
    }
    final lo = lane > 0 ? lane - 1 : 0;
    final hi = lane < 15 ? lane + 1 : 15;
    for (int adj = lo; adj <= hi; adj++) {
      final elapsed = t - _lastJudgedTimeByLane[adj];
      if (elapsed >= 0.0 &&
          elapsed <= DartJudgeSession.postHitEarlyAttackLockoutMs &&
          noteTimeMs > _lastJudgedNoteTimeByLane[adj] + 1.0) {
        return true;
      }
    }
    return false;
  }

  bool _laneHasActiveNonMineGroundNote({
    required int lane,
    required double t,
    required bool allowFastAttackTap,
    required int prevAdjLaneMask16,
    required int activeHoldNeighborMask16,
  }) {
    final laneBit = 1 << lane;
    for (final st in _longNotes) {
      final note = st.note;
      if (note.type == NoteType.airHold) continue;
      if (st.headJudged && t >= note.timeMs && t < note.effectiveEndMs) {
        final (curLane, curWidth) =
            DartJudgeSession.sampleNoteLaneWidth(note, t);
        if ((DartJudgeSession.laneRangeMask16(curLane, curWidth, expand: 1) &
                laneBit) !=
            0) {
          return true;
        }
      } else if (!st.headJudged) {
        final delta = t - note.timeMs;
        final bound = note.isEx
            ? math.max(timingConfig.aMs, timingConfig.exTapMs)
            : timingConfig.aMs;
        if (delta >= -bound &&
            delta <= bound &&
            (DartJudgeSession.laneSpanMask16(note.lane, note.width, expand: 1) &
                    laneBit) !=
                0) {
          return true;
        }
      }
    }
    for (final n in _pointNotes) {
      if (_completedNoteIds.contains(n.id) || n.isAirNote) continue;
      final delta = t - n.timeMs;
      if (delta < -timingConfig.aMs || delta > timingConfig.aMs) continue;
      if ((DartJudgeSession.laneSpanMask16(n.lane, n.width, expand: 1) &
              laneBit) ==
          0) {
        continue;
      }
      if (n.type == NoteType.tap && delta < -timingConfig.jMs) {
        if (!allowFastAttackTap ||
            _isFastAttackProtectedLane(
              lane: lane,
              t: t,
              noteTimeMs: n.timeMs,
              prevAdjLaneMask16: prevAdjLaneMask16,
              activeHoldNeighborMask16: activeHoldNeighborMask16,
            )) {
          continue;
        }
      }
      return true;
    }
    return false;
  }

  static int _popCount16(int mask) {
    int m = mask & 0xFFFF;
    int count = 0;
    while (m != 0) {
      m &= (m - 1);
      count++;
    }
    return count;
  }

  bool _hasNonManagedGroundOverlap(int managedCellSpan32, double nowMs) {
    for (final n in _pointNotes) {
      if (_completedNoteIds.contains(n.id) || n.isAirNote) continue;
      if ((nowMs - n.timeMs).abs() <= 150.0 &&
          (DartJudgeSession.cellSpanMask32(n.lane, n.width, expand: 1) &
                  managedCellSpan32) !=
              0) {
        return true;
      }
    }
    for (final st in _longNotes) {
      final n = st.note;
      if (n.type == NoteType.airHold) continue;
      if (nowMs >= n.timeMs - 150.0 && nowMs <= n.effectiveEndMs + 50.0) {
        final (l, w) = DartJudgeSession.sampleNoteLaneWidth(n, nowMs);
        if ((_exactCellRangeMask32(l, w) & managedCellSpan32) != 0) {
          return true;
        }
      }
    }
    for (final mine in _mineNotes) {
      if (nowMs >= mine.timeMs - 60.0 &&
          nowMs <= mine.timeMs + 40.0 &&
          (DartJudgeSession.cellSpanMask32(mine.lane, mine.width) &
                  managedCellSpan32) !=
              0) {
        return true;
      }
    }
    return false;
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
        _earnedWeight += 1.01;
        _combo++;
        break;
      case JudgeKind.justice:
        _j++;
        _earnedWeight += 1.00;
        _combo++;
        break;
      case JudgeKind.attack:
        _a++;
        _earnedWeight += 0.50;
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
      final isFast = isFastOverride || deltaMs < -16.67;
      final isLate = isLateOverride || deltaMs > 16.67;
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

      // Window expired (`dt > flickAMs`):
      // - Tap-only without lateral slide -> `LATE ATTACK` (`deltaMs > 0`)!
      // - Untouched -> `MISS`!
      if (delta > timingConfig.flickAMs) {
        final JudgeKind kind;
        final double reportedDelta;
        final bool recordTiming;
        if (fSt.touched) {
          final verdict = DartJudgeSession.classifyAuthenticFlickTapOnlyTimeout(
            delta,
            timingConfig,
          );
          kind = verdict.kind;
          reportedDelta = verdict.deltaMs;
          recordTiming = true;
        } else {
          kind = JudgeKind.miss;
          reportedDelta = delta;
          recordTiming = false;
        }
        fSt.resolved = true;
        _completedNoteIds.add(note.id);
        if (kind != JudgeKind.miss) {
          _recordLaneJudged(note.lane, note.width, t, note.timeMs);
        }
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
        continue;
      }

      // Active asymmetric window `[-flickEarlyMs, +flickAMs]` — NEVER produces FAST!
      if (delta >= -timingConfig.flickEarlyMs &&
          delta <= timingConfig.flickAMs) {
        final span =
            DartJudgeSession.laneSpanMask16(note.lane, note.width, expand: 1);
        final activeInSpan = rawLaneMask16 & span;

        if (!fSt.touched && activeInSpan != 0) {
          fSt.touched = true;
          fSt.initialLaneMask16 = activeInSpan;
          fSt.touchDeltaMs = delta;

          // Single-frame multi-lane swipe (e.g. GroundSliderEngine supercover
          // crossing >= 2 lanes in one frame) satisfies BOTH Point 1 & Point 2!
          if (_popCount16(activeInSpan) >= 2 &&
              (rawLaneRisingMask16 & span) != 0) {
            final verdict = DartJudgeSession.classifyAuthenticFlickSlide(
              delta,
              timingConfig,
            );
            fSt.resolved = true;
            _completedNoteIds.add(note.id);
            _recordLaneJudged(note.lane, note.width, t, note.timeMs);
            _recordReconciledJudge(
              kind: verdict.kind,
              deltaMs: verdict.deltaMs,
              recordTiming: true,
            );
            _applyManagedGaugeDelta(_gaugeDeltaFor(verdict.kind), rawGaugeRatio);
            frameEvents.add(JudgeEvent(
              noteId: note.id,
              kind: verdict.kind,
              deltaMs: verdict.deltaMs,
              lane: note.lane,
              width: note.width,
              isAir: false,
              timeMs: t,
            ));
          }
          continue;
        }

        // Point 2: Lateral slide into any 2nd adjacent lane completes the Flick!
        if (fSt.touched && activeInSpan != 0) {
          final enteredNewLane = (activeInSpan & ~fSt.initialLaneMask16) != 0;
          if (enteredNewLane) {
            final verdict = DartJudgeSession.classifyAuthenticFlickSlide(
              delta,
              timingConfig,
            );
            fSt.resolved = true;
            _completedNoteIds.add(note.id);
            _recordLaneJudged(note.lane, note.width, t, note.timeMs);
            _recordReconciledJudge(
              kind: verdict.kind,
              deltaMs: verdict.deltaMs,
              recordTiming: true,
            );
            _applyManagedGaugeDelta(_gaugeDeltaFor(verdict.kind), rawGaugeRatio);
            frameEvents.add(JudgeEvent(
              noteId: note.id,
              kind: verdict.kind,
              deltaMs: verdict.deltaMs,
              lane: note.lane,
              width: note.width,
              isAir: false,
              timeMs: t,
            ));
          }
        }
      }
    }
  }

  void _stepAuthenticExTaps({
    required double t,
    required int rawLaneMask16,
    required int availableLaneRisingMask16,
    required double rawGaugeRatio,
    required List<JudgeEvent> frameEvents,
  }) {
    int remainingRising16 = availableLaneRisingMask16;
    for (final eSt in _exTapNotes) {
      if (eSt.resolved) continue;
      final note = eSt.note;
      final delta = t - note.timeMs;

      // Untouched past +exTapMs -> MISS (the ONLY non-JC verdict for ExTap).
      if (delta > timingConfig.exTapMs) {
        eSt.resolved = true;
        _completedNoteIds.add(note.id);
        _recordReconciledJudge(
          kind: JudgeKind.miss,
          deltaMs: delta,
          recordTiming: false,
        );
        _applyManagedGaugeDelta(_gaugeDeltaFor(JudgeKind.miss), rawGaugeRatio);
        frameEvents.add(JudgeEvent(
          noteId: note.id,
          kind: JudgeKind.miss,
          deltaMs: delta,
          lane: note.lane,
          width: note.width,
          isAir: false,
          timeMs: t,
        ));
        continue;
      }

      // Authentic CHUNITHM ExTap ("黄键碰到就 JC", ONLY JC or MISS):
      // - Anywhere inside [-exTapMs, +exTapMs], a fresh tap or lateral slide-in
      //   into any lane/cell of the ExTap triggers JUSTICE CRITICAL immediately.
      // - Once the ExTap reaches the judge line (dt >= -16.67ms && dt <= +exTapMs),
      //   any already-held / sliding-over finger on its lanes triggers JUSTICE
      //   CRITICAL immediately without requiring a lift or rising edge.
      // - NEVER drops to JUSTICE or ATTACK; NEVER emits FAST or LATE!
      if (delta >= -timingConfig.exTapMs && delta <= timingConfig.exTapMs) {
        final span = DartJudgeSession.laneSpanMask16(note.lane, note.width);
        final risingHit = remainingRising16 & span;
        final heldAtJudgeLine =
            delta >= -DartJudgeSession.exTapContactEarlyMs &&
            (rawLaneMask16 & span) != 0;
        if (risingHit != 0 || heldAtJudgeLine) {
          if (risingHit != 0) {
            remainingRising16 &= ~risingHit;
          }
          eSt.resolved = true;
          _completedNoteIds.add(note.id);
          _recordLaneJudged(note.lane, note.width, t, note.timeMs);
          _recordReconciledJudge(
            kind: JudgeKind.justiceCritical,
            deltaMs: 0.0,
            recordTiming: false,
          );
          _applyManagedGaugeDelta(
            _gaugeDeltaFor(JudgeKind.justiceCritical),
            rawGaugeRatio,
          );
          frameEvents.add(JudgeEvent(
            noteId: note.id,
            kind: JudgeKind.justiceCritical,
            deltaMs: 0.0,
            lane: note.lane,
            width: note.width,
            isAir: false,
            timeMs: t,
          ));
        }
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

    // Maintain suppression / cell-remap tracking while fingers stay held down
    // without lifting, so masked inputs never become fake delayed rising edges.
    _suppressedRawCells32 &= sliderMask32;
    for (int lane = 0; lane < 16; lane++) {
      if ((rawLaneMask16 & (1 << lane)) == 0) {
        _remappedLaneCell32[lane] = 0;
      }
    }

    final mineDangerMask32 = _computeMineDangerMask32(nowMs);
    final pointConflictMask32 = _computeUpcomingPointNoteMask32(nowMs);

    int effectiveSliderMask32 = sliderMask32 & ~_suppressedRawCells32;
    for (int lane = 0; lane < 16; lane++) {
      final remapped = _remappedLaneCell32[lane];
      final laneCellsMask = 3 << (lane * 2);
      if (remapped != 0 && (effectiveSliderMask32 & laneCellsMask) != 0) {
        effectiveSliderMask32 =
            (effectiveSliderMask32 & ~laneCellsMask) | remapped;
      }
    }
    int effectiveAirMask6 = airMask6;

    // 0a. Isolate Flick lanes from native Rust `chuni_session_step` whenever
    //     no non-managed ground note overlaps, so Rust never emits premature
    //     single-tap JC or FAST Flick events; authentic Flick judgement is
    //     evaluated in `_stepAuthenticFlicks` with 100% DartJudgeSession parity.
    final t = nowMs - timingConfig.judgeOffsetMs;
    final guardEarly = math.max(160.0, timingConfig.flickEarlyMs + 20.0);
    final guardLate = math.max(160.0, timingConfig.flickAMs + 20.0);
    for (final fSt in _flickNotes) {
      if (fSt.resolved) continue;
      final flick = fSt.note;
      final delta = t - flick.timeMs;
      if (delta < -guardEarly || delta > guardLate) continue;
      final cellSpan32 =
          DartJudgeSession.cellSpanMask32(flick.lane, flick.width, expand: 1);
      if (!_hasNonManagedGroundOverlap(cellSpan32, nowMs)) {
        effectiveSliderMask32 &= ~cellSpan32;
      }
    }

    // 0b. Isolate ExTap lanes from native Rust `chuni_session_step` whenever
    //     no non-managed ground note overlaps, so Rust never emits premature
    //     early/late MISS (at ±100..133ms) or bogus FAST/LATE counters;
    //     authentic ExTap judgement ("黄键碰到就 JC", JC or MISS only) is
    //     evaluated in `_stepAuthenticExTaps` with 100% DartJudgeSession parity.
    final exGuard = math.max(150.0, timingConfig.exTapMs + 40.0);
    for (final eSt in _exTapNotes) {
      if (eSt.resolved) continue;
      final exNote = eSt.note;
      final delta = t - exNote.timeMs;
      if (delta < -exGuard || delta > exGuard) continue;
      final cellSpan32 =
          DartJudgeSession.cellSpanMask32(exNote.lane, exNote.width);
      if (!_hasNonManagedGroundOverlap(cellSpan32, nowMs)) {
        effectiveSliderMask32 &= ~cellSpan32;
      }
    }

    // 0c. Enforce ALL 4 Authentic CHUNITHM Arcade Judge Protections on the
    //     Dart wrapper side so BOTH precompiled native libs (`chuni_core.dll` /
    //     `libchuni_core.so`) AND newly compiled Rust libs behave 100% identically!
    final prevAdjLaneMask16 =
        ((prevRawLaneMask16 << 1) | (prevRawLaneMask16 >> 1)) & 0xFFFF;
    int activeHoldNeighborMask16 = 0;
    for (final st in _longNotes) {
      final note = st.note;
      if (note.type == NoteType.airHold) continue;
      if (st.headJudged && t >= note.timeMs && t < note.effectiveEndMs) {
        final (curLane, curWidth) =
            DartJudgeSession.sampleNoteLaneWidth(note, t);
        activeHoldNeighborMask16 |=
            DartJudgeSession.laneRangeMask16(curLane, curWidth, expand: 1);
      }
    }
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

        // Protection 1: NO early FAST MISS on Tap/Hold/Slide in (-mMs, -aMs).
        bool inEarlyMissBand = false;
        for (final n in _pointNotes) {
          if (_completedNoteIds.contains(n.id) || n.isAirNote) continue;
          final delta = t - n.timeMs;
          if (delta >= -(timingConfig.mMs + 20.0) &&
              delta < -timingConfig.aMs &&
              (DartJudgeSession.laneSpanMask16(n.lane, n.width, expand: 1) &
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
                (DartJudgeSession.laneSpanMask16(n.lane, n.width, expand: 1) &
                        laneBit) !=
                    0) {
              inEarlyMissBand = true;
              break;
            }
          }
        }
        if (inEarlyMissBand &&
            !_laneHasActiveNonMineGroundNote(
              lane: lane,
              t: t,
              allowFastAttackTap: true,
              prevAdjLaneMask16: prevAdjLaneMask16,
              activeHoldNeighborMask16: activeHoldNeighborMask16,
            )) {
          _suppressedRawCells32 |= (sliderMask32 & laneCellsMask);
          effectiveSliderMask32 &= ~laneCellsMask;
          continue;
        }

        // Protection 2 (Layers 2A + 2B): Anti-Roll-In & 66.67ms Post-Hit
        // Early-Attack Lockout suppressing FAST ATTACK on Red Tap.
        bool protectedFastAttack = false;
        for (final n in _pointNotes) {
          if (_completedNoteIds.contains(n.id) || n.type != NoteType.tap) {
            continue;
          }
          final delta = t - n.timeMs;
          if (delta >= -timingConfig.aMs &&
              delta < -timingConfig.jMs &&
              (DartJudgeSession.laneSpanMask16(n.lane, n.width, expand: 1) &
                      laneBit) !=
                  0 &&
              _isFastAttackProtectedLane(
                lane: lane,
                t: t,
                noteTimeMs: n.timeMs,
                prevAdjLaneMask16: prevAdjLaneMask16,
                activeHoldNeighborMask16: activeHoldNeighborMask16,
              )) {
            protectedFastAttack = true;
            break;
          }
        }
        if (protectedFastAttack &&
            !_laneHasActiveNonMineGroundNote(
              lane: lane,
              t: t,
              allowFastAttackTap: false,
              prevAdjLaneMask16: prevAdjLaneMask16,
              activeHoldNeighborMask16: activeHoldNeighborMask16,
            )) {
          _suppressedRawCells32 |= (sliderMask32 & laneCellsMask);
          effectiveSliderMask32 &= ~laneCellsMask;
          continue;
        }

        // Protection 3: Exact-Lane Priority Over ±1 Neighbor Tolerance.
        // If this rising lane matches an exact-lane unjudged note, remap any
        // cell that collides with an earlier neighbor note's tol=1 mask to the
        // non-colliding cell within the same exact lane so precompiled native
        // Rust never lets an earlier neighbor steal an exact-lane tap!
        ChartNote? exactCandidate;
        for (final n in _pointNotes) {
          if (_completedNoteIds.contains(n.id) || n.isAirNote) continue;
          final delta = t - n.timeMs;
          if (delta < -timingConfig.aMs || delta > timingConfig.aMs) continue;
          if ((DartJudgeSession.laneSpanMask16(n.lane, n.width, expand: 0) &
                  laneBit) ==
              0) {
            continue;
          }
          if (n.type == NoteType.tap &&
              delta < -timingConfig.jMs &&
              _isFastAttackProtectedLane(
                lane: lane,
                t: t,
                noteTimeMs: n.timeMs,
                prevAdjLaneMask16: prevAdjLaneMask16,
                activeHoldNeighborMask16: activeHoldNeighborMask16,
              )) {
            continue;
          }
          if (exactCandidate == null || n.timeMs < exactCandidate.timeMs) {
            exactCandidate = n;
          }
        }
        for (final st in _longNotes) {
          if (st.headJudged || st.note.type == NoteType.airHold) continue;
          final n = st.note;
          final delta = t - n.timeMs;
          final bound = n.isEx
              ? math.max(timingConfig.aMs, timingConfig.exTapMs)
              : timingConfig.aMs;
          if (delta < -bound || delta > bound) continue;
          if ((DartJudgeSession.laneSpanMask16(n.lane, n.width, expand: 0) &
                  laneBit) ==
              0) {
            continue;
          }
          if (exactCandidate == null || n.timeMs < exactCandidate.timeMs) {
            exactCandidate = n;
          }
        }
        if (exactCandidate != null) {
          int earlierNeighborTolMask32 = 0;
          for (final other in _pointNotes) {
            if (other.id == exactCandidate.id ||
                _completedNoteIds.contains(other.id) ||
                other.isAirNote) {
              continue;
            }
            if (other.timeMs >= exactCandidate.timeMs - 1.0) continue;
            final delta = t - other.timeMs;
            if (delta < -timingConfig.mMs || delta > timingConfig.mMs) continue;
            if ((DartJudgeSession.laneSpanMask16(
                        other.lane, other.width, expand: 0) &
                    laneBit) !=
                0) {
              continue;
            }
            earlierNeighborTolMask32 |= _rustLaneMask32(
              other.lane.toDouble(),
              other.width.toDouble(),
              1,
            );
          }
          for (final st in _longNotes) {
            final other = st.note;
            if (st.headJudged ||
                other.id == exactCandidate.id ||
                other.type == NoteType.airHold) {
              continue;
            }
            if (other.timeMs >= exactCandidate.timeMs - 1.0) continue;
            final delta = t - other.timeMs;
            if (delta < -timingConfig.mMs || delta > timingConfig.mMs) continue;
            if ((DartJudgeSession.laneSpanMask16(
                        other.lane, other.width, expand: 0) &
                    laneBit) !=
                0) {
              continue;
            }
            earlierNeighborTolMask32 |= _rustLaneMask32(
              other.lane.toDouble(),
              other.width.toDouble(),
              1,
            );
          }
          final laneCells = effectiveSliderMask32 & laneCellsMask;
          if ((laneCells & earlierNeighborTolMask32) != 0) {
            final safeCells = (laneCellsMask & ~earlierNeighborTolMask32) &
                ~_prevEffectiveSliderMask32;
            if (safeCells != 0) {
              effectiveSliderMask32 =
                  (effectiveSliderMask32 & ~laneCellsMask) | safeCells;
              _remappedLaneCell32[lane] = safeCells;
            }
          }
        }
      }
    }

    // Protection 4: Tight Damage/Mine active hit window [-16.67ms, +33.33ms]
    // (exact lane only) + 50ms post-Hold/Slide release immunity!
    final mineBeforeMs = math.min(timingConfig.mineBeforeMs, 16.667);
    final mineAfterMs = math.min(timingConfig.mineAfterMs, 33.333);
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
        if (!_laneHasActiveNonMineGroundNote(
          lane: l,
          t: t,
          allowFastAttackTap: true,
          prevAdjLaneMask16: prevAdjLaneMask16,
          activeHoldNeighborMask16: activeHoldNeighborMask16,
        )) {
          effectiveSliderMask32 &= ~(3 << (l * 2));
        }
      }
    }

    // 1. Update touch timestamps and bridge brief release grace (<= holdGraceMs)
    //    plus ±1-lane curved slide forgiveness for already-active long notes.
    for (final st in _longNotes) {
      final note = st.note;
      if (nowMs < note.timeMs - 140.0 || nowMs >= note.effectiveEndMs) {
        continue;
      }

      if (note.type == NoteType.airHold) {
        final handInAir = airMask6 != 0 || airMotion != 0;
        if (handInAir && nowMs >= note.timeMs - 160.0) {
          st.lastHeldMs = nowMs;
        } else if (!handInAir &&
            st.headJudged &&
            nowMs >= note.timeMs &&
            (nowMs - st.lastHeldMs) <= holdGraceMs * 1.5) {
          effectiveAirMask6 |=
              (_prevEffectiveAirMask6 != 0 ? _prevEffectiveAirMask6 : 0x01);
        }
        continue;
      }

      final (curLane, curWidth) =
          DartJudgeSession.sampleNoteLaneWidth(note, nowMs);
      final exactLane16 =
          DartJudgeSession.laneRangeMask16(curLane, curWidth, expand: 0);
      final forgivenLane16 =
          DartJudgeSession.laneRangeMask16(curLane, curWidth, expand: 1);
      final isTouchingExact = (rawLaneMask16 & exactLane16) != 0;
      final isTouchingForgiven = (rawLaneMask16 & forgivenLane16) != 0;

      if (isTouchingForgiven) {
        st.lastHeldMs = nowMs;
        // Player is actively touching within ±1 lane edge forgiveness of the
        // moving Slide/Hold: bridge the current interpolated center lane so
        // native Rust ticks never drop due to strict ±0.5 lane bounds.
        if (st.headJudged && !isTouchingExact && nowMs >= note.timeMs) {
          final centerLane = (curLane + curWidth * 0.5).floor().clamp(0, 15);
          final bridgeBit = 1 << (centerLane * 2);
          if ((bridgeBit & mineDangerMask32) == 0 &&
              (bridgeBit & pointConflictMask32) == 0) {
            effectiveSliderMask32 |= bridgeBit;
          }
        }
      } else if (st.headJudged &&
          nowMs >= note.timeMs &&
          (nowMs - st.lastHeldMs) <= holdGraceMs) {
        // Brief touchscreen tremor / release grace window: preserve already-held
        // cell bits (never creating a fake rising edge for unhit Tap/ExTap!).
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
    int consumedGroundLanes16 = 0;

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
      if (!isAir &&
          kind != JudgeKind.miss &&
          parsedNote != null &&
          parsedNote.type != NoteType.damage) {
        final judgedLane = (item['lane'] as num?)?.toInt() ?? parsedNote.lane;
        final judgedWidth =
            (item['width'] as num?)?.toInt() ?? parsedNote.width;
        _recordLaneJudged(
          judgedLane,
          judgedWidth,
          nowMs - timingConfig.judgeOffsetMs,
          parsedNote.timeMs,
        );
        if (!wasAlreadyHeadJudged) {
          consumedGroundLanes16 |= DartJudgeSession.laneSpanMask16(
            parsedNote.lane,
            parsedNote.width,
          );
        }
      }

      _recordReconciledJudge(
        kind: kind,
        deltaMs: deltaMs,
        recordTiming: kind != JudgeKind.miss,
        isFastOverride: item['is_fast'] == true,
        isLateOverride: item['is_late'] == true,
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
    // (identical to DartJudgeSession: NO FAST ever, tap-only -> LATE ATTACK).
    if (_flickNotes.isNotEmpty) {
      _stepAuthenticFlicks(
        t: nowMs - timingConfig.judgeOffsetMs,
        rawLaneMask16: rawLaneMask16,
        rawLaneRisingMask16: rawLaneRisingMask16,
        rawGaugeRatio: rawGaugeRatio,
        frameEvents: frameEvents,
      );
    }

    // Evaluate all ExTap notes with 100% authentic CHUNITHM arcade rules
    // ("黄键碰到就 JC": ONLY JC or MISS, zero FAST/LATE, held/slide-over contact
    // at judge line [-16.67ms, +exTapMs] triggers JC without lifting).
    if (_exTapNotes.isNotEmpty) {
      _stepAuthenticExTaps(
        t: nowMs - timingConfig.judgeOffsetMs,
        rawLaneMask16: rawLaneMask16,
        availableLaneRisingMask16: rawLaneRisingMask16 & ~consumedGroundLanes16,
        rawGaugeRatio: rawGaugeRatio,
        frameEvents: frameEvents,
      );
    }

    // Recompute active-held vs released-dimmed vs completed state for every
    // sustained Hold/Slide/AirHold note in the chart.
    _activeNoteIds.clear();
    for (final st in _longNotes) {
      final note = st.note;
      if (nowMs >= note.effectiveEndMs) {
        _completedNoteIds.add(note.id);
        continue;
      }
      // Guard: ensure an in-flight long note is NEVER prematurely completed.
      _completedNoteIds.remove(note.id);

      if (nowMs < note.timeMs - 140.0) continue;

      if (note.type == NoteType.airHold) {
        final handInAir = airMask6 != 0 || airMotion != 0;
        final withinGrace = (nowMs - st.lastHeldMs) <= holdGraceMs * 1.5;
        if ((st.headJudged || handInAir) &&
            (handInAir || withinGrace) &&
            nowMs >= note.timeMs - 120.0) {
          _activeNoteIds.add(note.id);
        }
      } else {
        final (curLane, curWidth) =
            DartJudgeSession.sampleNoteLaneWidth(note, nowMs);
        final forgivenLane16 =
            DartJudgeSession.laneRangeMask16(curLane, curWidth, expand: 1);
        final isTouchingNow = (rawLaneMask16 & forgivenLane16) != 0;
        final withinGrace = (nowMs - st.lastHeldMs) <= holdGraceMs;
        final isHeldNow = (isTouchingNow &&
                (st.headJudged || nowMs >= note.timeMs - 100.0)) ||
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

    final remaining =
        _totalUnits > _judgedUnits ? (_totalUnits - _judgedUnits) : 0;
    final computedMaxPossible =
        (((_earnedWeight + remaining * 1.01) / _totalUnits) * 1000000.0)
            .round()
            .clamp(0, 1010000);

    final hasManagedNotes = _flickNotes.isNotEmpty || _exTapNotes.isNotEmpty;
    final reconciledScore =
        ((_earnedWeight / _totalUnits) * 1000000.0).round().clamp(0, 1010000);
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
      isFullCombo: s.isFullCombo,
      isAllJustice: s.isAllJustice,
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
