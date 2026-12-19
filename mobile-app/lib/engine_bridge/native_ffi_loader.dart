import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../core_types/interfaces.dart';
import '../core_types/models.dart';

// ============================================================================
// Frozen C-ABI Native & Dart Function Typedefs (matches contracts/ffi_contract.h)
// ============================================================================

typedef _ChuniLastErrorNative = Pointer<Utf8> Function();
typedef _ChuniLastErrorDart = Pointer<Utf8> Function();

typedef _ChuniStringFreeNative = Void Function(Pointer<Utf8> ptr);
typedef _ChuniStringFreeDart = void Function(Pointer<Utf8> ptr);

typedef _ChuniBufferFreeNative = Void Function(Pointer<Uint8> ptr, Size len);
typedef _ChuniBufferFreeDart = void Function(Pointer<Uint8> ptr, int len);

typedef _ChuniVfsMountNative = Int64 Function(Pointer<Utf8> configJson);
typedef _ChuniVfsMountDart = int Function(Pointer<Utf8> configJson);

typedef _ChuniVfsUnmountNative = Void Function(Int64 handle);
typedef _ChuniVfsUnmountDart = void Function(int handle);

typedef _ChuniVfsVersionInfoNative = Pointer<Utf8> Function(Int64 handle);
typedef _ChuniVfsVersionInfoDart = Pointer<Utf8> Function(int handle);

typedef _ChuniCatalogQueryNative = Pointer<Utf8> Function(
    Int64 handle, Pointer<Utf8> filterJson);
typedef _ChuniCatalogQueryDart = Pointer<Utf8> Function(
    int handle, Pointer<Utf8> filterJson);

typedef _ChuniChartLoadNative = Pointer<Utf8> Function(
    Int64 handle, Int32 musicId, Int32 diffIdx, Pointer<Utf8> optsJson);
typedef _ChuniChartLoadDart = Pointer<Utf8> Function(
    int handle, int musicId, int diffIdx, Pointer<Utf8> optsJson);

typedef _ChuniSessionCreateNative = Int64 Function(
    Pointer<Utf8> chartJson, Pointer<Utf8> judgeCfgJson);
typedef _ChuniSessionCreateDart = int Function(
    Pointer<Utf8> chartJson, Pointer<Utf8> judgeCfgJson);

typedef _ChuniSessionStepNative = Pointer<Utf8> Function(
    Int64 sess, Double nowMs, Uint32 sliderMask32, Uint8 airMask6, Int8 airMotion);
typedef _ChuniSessionStepDart = Pointer<Utf8> Function(
    int sess, double nowMs, int sliderMask32, int airMask6, int airMotion);

typedef _ChuniSessionResultNative = Pointer<Utf8> Function(Int64 sess);
typedef _ChuniSessionResultDart = Pointer<Utf8> Function(int sess);

typedef _ChuniSessionDestroyNative = Void Function(Int64 sess);
typedef _ChuniSessionDestroyDart = void Function(int sess);

typedef _ChuniMediaDecodeImageNative = Pointer<Uint8> Function(
  Int64 handle,
  Pointer<Utf8> vfsRelPath,
  Pointer<Uint32> outW,
  Pointer<Uint32> outH,
  Pointer<Size> outLen,
);
typedef _ChuniMediaDecodeImageDart = Pointer<Uint8> Function(
  int handle,
  Pointer<Utf8> vfsRelPath,
  Pointer<Uint32> outW,
  Pointer<Uint32> outH,
  Pointer<Size> outLen,
);

typedef _ChuniMediaTranscodeAudioNative = Int32 Function(
    Int64 handle, Int32 cueId, Pointer<Utf8> outWavPath);
typedef _ChuniMediaTranscodeAudioDart = int Function(
    int handle, int cueId, Pointer<Utf8> outWavPath);

typedef _ChuniNetLoadSegatoolsNative = Pointer<Utf8> Function(
    Pointer<Utf8> iniPath);
typedef _ChuniNetLoadSegatoolsDart = Pointer<Utf8> Function(
    Pointer<Utf8> iniPath);

typedef _ChuniNetRequestNative = Pointer<Utf8> Function(
    Pointer<Utf8> profileJson, Pointer<Utf8> action, Pointer<Utf8> payloadJson);
typedef _ChuniNetRequestDart = Pointer<Utf8> Function(
    Pointer<Utf8> profileJson, Pointer<Utf8> action, Pointer<Utf8> payloadJson);

typedef _ChuniPackImportNative = Pointer<Utf8> Function(
  Pointer<Utf8> srcPath,
  Pointer<Utf8> dstPackDir,
  Pointer<Utf8> progressJsonPath,
);
typedef _ChuniPackImportDart = Pointer<Utf8> Function(
  Pointer<Utf8> srcPath,
  Pointer<Utf8> dstPackDir,
  Pointer<Utf8> progressJsonPath,
);

// ============================================================================
// Optional Incremental Binary Step C-ABI (v1, OPT-9 / AND-1b)
// ============================================================================
// Strictly optional (`providesSymbol`); all 17 frozen `chuni_*` symbols above
// remain 100% unchanged and serve as the automatic fallback when absent.

/// Binary judge event record (`#[repr(C)]`, size = 32 bytes, align = 8).
final class ChuniBinJudgeEvent extends Struct {
  @Double()
  external double deltaMs;

  @Uint32()
  external int noteId;

  @Int32()
  external int lane;

  @Int32()
  external int width;

  @Uint32()
  external int tickSeq;

  @Uint8()
  external int noteKind;

  @Uint8()
  external int grade;

  @Uint8()
  external int scoreCategory;

  @Uint8()
  external int sfxStage;

  @Uint8()
  external int eventFlags;

  @Uint8()
  external int pad0;

  @Uint8()
  external int pad1;

  @Uint8()
  external int pad2;
}

/// Constants for the optional incremental binary FFI step ABI (v1).
abstract final class ChuniStepBinConst {
  static const int abiVersionV1 = 1;
  static const int maxEvents = 32;
  static const int maxCompleted = 64;
  static const int maxLitSustain = 32;
  static const int maxActive = 32;

  static const int flagCleared = 1 << 0;
  static const int flagFullCombo = 1 << 1;
  static const int flagAllJustice = 1 << 2;
  static const int flagAllJusticeCritical = 1 << 3;
  static const int flagFinished = 1 << 4;
  static const int flagOverflow = 1 << 5;

  static const int overflowEvents = 1 << 0;
  static const int overflowCompleted = 1 << 1;
  static const int overflowLitSustain = 1 << 2;
  static const int overflowActive = 1 << 3;

  static const int eventFlagIsHeaven = 1 << 0;
  static const int eventFlagIsFast = 1 << 1;
  static const int eventFlagIsLate = 1 << 2;
  static const int eventFlagIsAir = 1 << 3;

  static const int gradeMiss = 0;
  static const int gradeAttack = 1;
  static const int gradeJustice = 2;
  static const int gradeJusticeCritical = 3;
}

/// Binary step snapshot buffer (`#[repr(C)]`, size = 1680 bytes, align = 8).
final class ChuniStepBinBuffer extends Struct {
  @Double()
  external double nowMs;

  @Double()
  external double gaugeValue;

  @Double()
  external double gaugeRatio;

  @Uint32()
  external int abiVersion;

  @Uint32()
  external int flags;

  @Uint32()
  external int overflowFlag;

  @Uint32()
  external int score;

  @Uint32()
  external int maxPossibleScore;

  @Uint32()
  external int combo;

  @Uint32()
  external int maxCombo;

  @Uint32()
  external int jc;

  @Uint32()
  external int jhv;

  @Uint32()
  external int j;

  @Uint32()
  external int a;

  @Uint32()
  external int m;

  @Uint32()
  external int heavenCombo;

  @Uint32()
  external int maxHeavenCombo;

  @Uint32()
  external int fastCount;

  @Uint32()
  external int lateCount;

  @Uint32()
  external int totalNotes;

  @Uint32()
  external int judgedCount;

  @Array(7)
  external Array<Uint32> cat0JudgeDetail;

  @Uint32()
  external int eventCount;

  @Uint32()
  external int completedDeltaCount;

  @Uint32()
  external int litSustainCount;

  @Uint32()
  external int activeCount;

  @Uint32()
  external int totalEventsEmitted;

  @Array(32)
  external Array<ChuniBinJudgeEvent> events;

  @Array(64)
  external Array<Uint32> completedDeltaIds;

  @Array(32)
  external Array<Uint32> litSustainIds;

  @Array(32)
  external Array<Uint32> activeIds;
}

typedef _ChuniSessionStepBinNative = Int32 Function(
  Int64 sess,
  Double nowMs,
  Uint32 sliderMask32,
  Uint8 airMask6,
  Int8 airMotion,
  Pointer<ChuniStepBinBuffer> outBuf,
);
typedef _ChuniSessionStepBinDart = int Function(
  int sess,
  double nowMs,
  int sliderMask32,
  int airMask6,
  int airMotion,
  Pointer<ChuniStepBinBuffer> outBuf,
);

typedef _ChuniSessionTakeOverflowJsonNative = Pointer<Utf8> Function(
  Int64 sess,
);
typedef _ChuniSessionTakeOverflowJsonDart = Pointer<Utf8> Function(
  int sess,
);

/// Dynamic FFI loader supporting per-symbol hot-switching across progressive
/// Rust core SDK milestones (M1 -> M2 -> M3) and runtime hot-reload.
///
/// Always frees returned UTF-8 strings via `chuni_string_free` and raw RGBA
/// buffers via `chuni_buffer_free` to prevent native memory leaks.
class NativeFfiLoader {
  NativeFfiLoader({
    String? overrideLibraryPath,
    bool autoLoad = true,
  }) : _overrideLibraryPath = overrideLibraryPath {
    if (autoLoad) {
      reloadLibrary(overridePath: overrideLibraryPath);
    }
  }

  String? _overrideLibraryPath;
  DynamicLibrary? _lib;
  String? _loadedLibraryPath;
  final List<String> _loadedSymbols = <String>[];
  final List<String> _loadedOptionalSymbols = <String>[];

  // Bound symbols (null when not yet exported by the loaded library)
  _ChuniLastErrorDart? _lastError;
  _ChuniStringFreeDart? _stringFree;
  _ChuniBufferFreeDart? _bufferFree;
  _ChuniVfsMountDart? _vfsMount;
  _ChuniVfsUnmountDart? _vfsUnmount;
  _ChuniVfsVersionInfoDart? _vfsVersionInfo;
  _ChuniCatalogQueryDart? _catalogQuery;
  _ChuniChartLoadDart? _chartLoad;
  _ChuniSessionCreateDart? _sessionCreate;
  _ChuniSessionStepDart? _sessionStep;
  _ChuniSessionResultDart? _sessionResult;
  _ChuniSessionDestroyDart? _sessionDestroy;
  _ChuniMediaDecodeImageDart? _mediaDecodeImage;
  _ChuniMediaTranscodeAudioDart? _mediaTranscodeAudio;
  _ChuniNetLoadSegatoolsDart? _netLoadSegatools;
  _ChuniNetRequestDart? _netRequest;
  _ChuniPackImportDart? _packImport;
  // Optional incremental binary step fast-path symbols (null on older binaries).
  _ChuniSessionStepBinDart? _sessionStepBin;
  _ChuniSessionTakeOverflowJsonDart? _sessionTakeOverflowJson;

  bool get isLibraryLoaded => _lib != null;
  String? get loadedLibraryPath => _loadedLibraryPath;
  /// Frozen v1 C-ABI symbols loaded from the library (up to 17).
  List<String> get loadedSymbols => List<String>.unmodifiable(_loadedSymbols);
  /// Optional incremental extension symbols loaded via `providesSymbol`.
  List<String> get loadedOptionalSymbols =>
      List<String>.unmodifiable(_loadedOptionalSymbols);

  // Per-capability granular checks (require matching free fn so we never leak!)
  bool get hasVfsMount => _vfsMount != null && _vfsUnmount != null;
  bool get hasVfsVersionInfo => _vfsVersionInfo != null && _stringFree != null;
  bool get hasCatalogQuery => _catalogQuery != null && _stringFree != null;
  bool get hasChartLoad => _chartLoad != null && _stringFree != null;
  bool get hasJudgeSession =>
      _sessionCreate != null &&
      _sessionStep != null &&
      _sessionResult != null &&
      _sessionDestroy != null &&
      _stringFree != null;
  bool get hasJudgeSessionStepBin =>
      _sessionStepBin != null &&
      _sessionTakeOverflowJson != null &&
      _stringFree != null;
  bool get hasMediaDecodeImage =>
      _mediaDecodeImage != null && _bufferFree != null;
  bool get hasMediaTranscodeAudio => _mediaTranscodeAudio != null;
  bool get hasNetLoadSegatools =>
      _netLoadSegatools != null && _stringFree != null;
  bool get hasNetRequest => _netRequest != null && _stringFree != null;
  bool get hasPackImport => _packImport != null && _stringFree != null;

  bool get hasAnyOperationalSymbol =>
      hasVfsMount ||
      hasVfsVersionInfo ||
      hasCatalogQuery ||
      hasChartLoad ||
      hasJudgeSession ||
      hasMediaDecodeImage ||
      hasMediaTranscodeAudio ||
      hasNetLoadSegatools ||
      hasNetRequest ||
      hasPackImport;

  /// Returns the ordered list of candidate native library paths for the current platform.
  static List<String> candidateLibraryPaths({String? overridePath}) {
    final paths = <String>[];
    if (overridePath != null && overridePath.isNotEmpty) {
      paths.add(overridePath);
    }

    final envPath = Platform.environment['CHUNI_CORE_LIB_PATH'];
    if (envPath != null && envPath.isNotEmpty) {
      paths.add(envPath);
    }

    final exeDir = p.dirname(Platform.resolvedExecutable);

    if (Platform.isWindows) {
      paths.addAll([
        p.join(exeDir, 'chuni_core.dll'),
        p.join(Directory.current.path, 'windows', 'native', 'chuni_core.dll'),
        r'E:\ChuniPort\dist\win-x64\chuni_core.dll',
        r'E:\ChuniPort\dist\chuni_core.dll',
        r'E:\ChuniPort\dist\windows\chuni_core.dll',
        r'E:\ChuniPort\dist\windows\x86_64\chuni_core.dll',
        r'E:\ChuniPort\dist\release\chuni_core.dll',
        'chuni_core.dll',
      ]);
    } else if (Platform.isAndroid) {
      paths.addAll([
        'libchuni_core.so',
        '/data/local/tmp/libchuni_core.so',
      ]);
    } else if (Platform.isLinux) {
      paths.addAll([
        p.join(exeDir, 'libchuni_core.so'),
        p.join(exeDir, 'lib', 'libchuni_core.so'),
        'libchuni_core.so',
      ]);
    } else if (Platform.isMacOS) {
      paths.addAll([
        p.join(exeDir, 'libchuni_core.dylib'),
        p.join(exeDir, '..', 'Frameworks', 'libchuni_core.dylib'),
        'libchuni_core.dylib',
      ]);
    }
    return paths;
  }

  /// Scans candidate paths and binds every available C-ABI symbol.
  /// Safe to call repeatedly at runtime for hot-reloading upgraded binaries.
  bool reloadLibrary({String? overridePath}) {
    if (overridePath != null) {
      _overrideLibraryPath = overridePath;
    }
    _clearBindings();

    DynamicLibrary? opened;
    String? sourcePath;

    if (Platform.isIOS) {
      try {
        final proc = DynamicLibrary.process();
        // Verify at least one chuni_* symbol exists in the process image.
        if (proc.providesSymbol('chuni_vfs_mount') ||
            proc.providesSymbol('chuni_last_error') ||
            proc.providesSymbol('chuni_session_create')) {
          opened = proc;
          sourcePath = 'DynamicLibrary.process()';
        }
      } catch (_) {}
    }

    if (opened == null) {
      for (final candidate in candidateLibraryPaths(overridePath: _overrideLibraryPath)) {
        // Avoid invoking DynamicLibrary.open on obviously missing absolute paths.
        if (p.isAbsolute(candidate) && !File(candidate).existsSync()) {
          continue;
        }
        try {
          opened = DynamicLibrary.open(candidate);
          sourcePath = candidate;
          break;
        } catch (_) {
          // Try next candidate.
        }
      }
    }

    if (opened == null) {
      return false;
    }

    _lib = opened;
    _loadedLibraryPath = sourcePath;
    _bindSymbols(opened);
    return _loadedSymbols.isNotEmpty;
  }

  void _clearBindings() {
    _lib = null;
    _loadedLibraryPath = null;
    _loadedSymbols.clear();
    _loadedOptionalSymbols.clear();
    _lastError = null;
    _stringFree = null;
    _bufferFree = null;
    _vfsMount = null;
    _vfsUnmount = null;
    _vfsVersionInfo = null;
    _catalogQuery = null;
    _chartLoad = null;
    _sessionCreate = null;
    _sessionStep = null;
    _sessionResult = null;
    _sessionDestroy = null;
    _mediaDecodeImage = null;
    _mediaTranscodeAudio = null;
    _netLoadSegatools = null;
    _netRequest = null;
    _packImport = null;
    _sessionStepBin = null;
    _sessionTakeOverflowJson = null;
  }

  void _bindSymbols(DynamicLibrary lib) {
    T? bind<T>(String symbol, T Function() lookup) {
      try {
        if (!lib.providesSymbol(symbol)) return null;
        final fn = lookup();
        _loadedSymbols.add(symbol);
        return fn;
      } catch (_) {
        return null;
      }
    }

    _lastError = bind(
      'chuni_last_error',
      () => lib.lookupFunction<_ChuniLastErrorNative, _ChuniLastErrorDart>('chuni_last_error'),
    );
    _stringFree = bind(
      'chuni_string_free',
      () => lib.lookupFunction<_ChuniStringFreeNative, _ChuniStringFreeDart>('chuni_string_free'),
    );
    _bufferFree = bind(
      'chuni_buffer_free',
      () => lib.lookupFunction<_ChuniBufferFreeNative, _ChuniBufferFreeDart>('chuni_buffer_free'),
    );

    _vfsMount = bind(
      'chuni_vfs_mount',
      () => lib.lookupFunction<_ChuniVfsMountNative, _ChuniVfsMountDart>('chuni_vfs_mount'),
    );
    _vfsUnmount = bind(
      'chuni_vfs_unmount',
      () => lib.lookupFunction<_ChuniVfsUnmountNative, _ChuniVfsUnmountDart>('chuni_vfs_unmount'),
    );
    _vfsVersionInfo = bind(
      'chuni_vfs_version_info',
      () => lib.lookupFunction<_ChuniVfsVersionInfoNative, _ChuniVfsVersionInfoDart>('chuni_vfs_version_info'),
    );

    _catalogQuery = bind(
      'chuni_catalog_query',
      () => lib.lookupFunction<_ChuniCatalogQueryNative, _ChuniCatalogQueryDart>('chuni_catalog_query'),
    );
    _chartLoad = bind(
      'chuni_chart_load',
      () => lib.lookupFunction<_ChuniChartLoadNative, _ChuniChartLoadDart>('chuni_chart_load'),
    );

    _sessionCreate = bind(
      'chuni_session_create',
      () => lib.lookupFunction<_ChuniSessionCreateNative, _ChuniSessionCreateDart>('chuni_session_create'),
    );
    _sessionStep = bind(
      'chuni_session_step',
      () => lib.lookupFunction<_ChuniSessionStepNative, _ChuniSessionStepDart>('chuni_session_step'),
    );
    _sessionResult = bind(
      'chuni_session_result',
      () => lib.lookupFunction<_ChuniSessionResultNative, _ChuniSessionResultDart>('chuni_session_result'),
    );
    _sessionDestroy = bind(
      'chuni_session_destroy',
      () => lib.lookupFunction<_ChuniSessionDestroyNative, _ChuniSessionDestroyDart>('chuni_session_destroy'),
    );

    _mediaDecodeImage = bind(
      'chuni_media_decode_image',
      () => lib.lookupFunction<_ChuniMediaDecodeImageNative, _ChuniMediaDecodeImageDart>('chuni_media_decode_image'),
    );
    _mediaTranscodeAudio = bind(
      'chuni_media_transcode_audio_to_path',
      () => lib.lookupFunction<_ChuniMediaTranscodeAudioNative, _ChuniMediaTranscodeAudioDart>('chuni_media_transcode_audio_to_path'),
    );

    _netLoadSegatools = bind(
      'chuni_net_load_segatools',
      () => lib.lookupFunction<_ChuniNetLoadSegatoolsNative, _ChuniNetLoadSegatoolsDart>('chuni_net_load_segatools'),
    );
    _netRequest = bind(
      'chuni_net_request',
      () => lib.lookupFunction<_ChuniNetRequestNative, _ChuniNetRequestDart>('chuni_net_request'),
    );

    _packImport = bind(
      'chuni_pack_import_or_upgrade',
      () => lib.lookupFunction<_ChuniPackImportNative, _ChuniPackImportDart>('chuni_pack_import_or_upgrade'),
    );

    T? bindOptional<T>(String symbol, T Function() lookup) {
      try {
        if (!lib.providesSymbol(symbol)) return null;
        final fn = lookup();
        _loadedOptionalSymbols.add(symbol);
        return fn;
      } catch (_) {
        return null;
      }
    }

    // Optional incremental binary step fast-path symbols (OPT-9 / AND-1b).
    // Tracked in `_loadedOptionalSymbols` so `loadedSymbols` preserves the
    // frozen 17-symbol v1 C-ABI contract.
    _sessionStepBin = bindOptional(
      'chuni_session_step_bin',
      () => lib.lookupFunction<_ChuniSessionStepBinNative, _ChuniSessionStepBinDart>(
        'chuni_session_step_bin',
      ),
    );
    _sessionTakeOverflowJson = bindOptional(
      'chuni_session_take_overflow_json',
      () => lib.lookupFunction<_ChuniSessionTakeOverflowJsonNative,
          _ChuniSessionTakeOverflowJsonDart>('chuni_session_take_overflow_json'),
    );
  }

  /// Reads the borrowed thread-local diagnostic message from `chuni_last_error()`.
  String? getLastError() {
    final fn = _lastError;
    if (fn == null) return null;
    final ptr = fn();
    if (ptr == nullptr) return null;
    try {
      return ptr.toDartString();
    } catch (_) {
      return null;
    }
  }

  String? _consumeNativeString(Pointer<Utf8> ptr) {
    if (ptr == nullptr) return null;
    try {
      return ptr.toDartString();
    } finally {
      _stringFree?.call(ptr);
    }
  }

  // --------------------------------------------------------------------------
  // Safe C-ABI Wrappers (null/<=0 signals unavailable or error -> caller falls back)
  // --------------------------------------------------------------------------

  int vfsMount(Map<String, dynamic> config) {
    final fn = _vfsMount;
    if (fn == null) return -1;
    final cJson = jsonEncode(config).toNativeUtf8();
    try {
      return fn(cJson);
    } finally {
      malloc.free(cJson);
    }
  }

  void vfsUnmount(int handle) {
    if (handle <= 0) return;
    _vfsUnmount?.call(handle);
  }

  String? vfsVersionInfoJson(int handle) {
    final fn = _vfsVersionInfo;
    if (fn == null || _stringFree == null || handle <= 0) return null;
    return _consumeNativeString(fn(handle));
  }

  String? catalogQueryJson(int handle, Map<String, dynamic> filter) {
    final fn = _catalogQuery;
    if (fn == null || _stringFree == null || handle <= 0) return null;
    final cFilter = jsonEncode(filter).toNativeUtf8();
    try {
      return _consumeNativeString(fn(handle, cFilter));
    } finally {
      malloc.free(cFilter);
    }
  }

  String? chartLoadJson(
    int handle,
    int musicId,
    int diffIdx,
    Map<String, dynamic> opts,
  ) {
    final fn = _chartLoad;
    if (fn == null || _stringFree == null || handle <= 0) return null;
    final cOpts = jsonEncode(opts).toNativeUtf8();
    try {
      return _consumeNativeString(fn(handle, musicId, diffIdx, cOpts));
    } finally {
      malloc.free(cOpts);
    }
  }

  int sessionCreate(String chartJson, Map<String, dynamic>? judgeCfg) {
    final fn = _sessionCreate;
    if (fn == null) return -1;
    final cChart = chartJson.toNativeUtf8();
    final Pointer<Utf8> cCfg = (judgeCfg != null && judgeCfg.isNotEmpty)
        ? jsonEncode(judgeCfg).toNativeUtf8()
        : nullptr.cast<Utf8>();
    try {
      return fn(cChart, cCfg);
    } finally {
      malloc.free(cChart);
      if (cCfg != nullptr) malloc.free(cCfg);
    }
  }

  String? sessionStepJson(
    int sessHandle,
    double nowMs,
    int sliderMask32,
    int airMask6,
    int airMotion,
  ) {
    final fn = _sessionStep;
    if (fn == null || _stringFree == null || sessHandle <= 0) return null;
    return _consumeNativeString(
      fn(
        sessHandle,
        nowMs,
        sliderMask32 & 0xFFFFFFFF,
        airMask6 & 0x3F,
        airMotion.clamp(-1, 1),
      ),
    );
  }

  /// Optional zero-JSON binary fast path (`chuni_session_step_bin`).
  /// Returns `0` on success (`outBuf` populated), or `< 0` on error (session not stepped).
  int sessionStepBin(
    int sessHandle,
    double nowMs,
    int sliderMask32,
    int airMask6,
    int airMotion,
    Pointer<ChuniStepBinBuffer> outBuf,
  ) {
    final fn = _sessionStepBin;
    if (fn == null || sessHandle <= 0 || outBuf == nullptr) return -1;
    return fn(
      sessHandle,
      nowMs,
      sliderMask32 & 0xFFFFFFFF,
      airMask6 & 0x3F,
      airMotion.clamp(-1, 1),
      outBuf,
    );
  }

  /// Consumes the exact lossless `SessionStepOutput` JSON cached by Rust when
  /// [sessionStepBin] returns `outBuf.ref.overflowFlag != 0`.
  String? sessionTakeOverflowJson(int sessHandle) {
    final fn = _sessionTakeOverflowJson;
    if (fn == null || _stringFree == null || sessHandle <= 0) return null;
    return _consumeNativeString(fn(sessHandle));
  }

  String? sessionResultJson(int sessHandle) {
    final fn = _sessionResult;
    if (fn == null || _stringFree == null || sessHandle <= 0) return null;
    return _consumeNativeString(fn(sessHandle));
  }

  void sessionDestroy(int sessHandle) {
    if (sessHandle <= 0) return;
    _sessionDestroy?.call(sessHandle);
  }

  DecodedRgbaImage? mediaDecodeImage(int handle, String vfsRelPath) {
    final fn = _mediaDecodeImage;
    final freeBuf = _bufferFree;
    if (fn == null || freeBuf == null || handle <= 0) return null;

    final cPath = vfsRelPath.toNativeUtf8();
    final outW = malloc<Uint32>();
    final outH = malloc<Uint32>();
    final outLen = malloc<Size>();
    outW.value = 0;
    outH.value = 0;
    outLen.value = 0;

    Pointer<Uint8> bufPtr = nullptr;
    int bufLen = 0;
    try {
      bufPtr = fn(handle, cPath, outW, outH, outLen);
      if (bufPtr == nullptr) return null;
      final w = outW.value;
      final h = outH.value;
      bufLen = outLen.value;
      if (w == 0 || h == 0 || bufLen <= 0) return null;
      // Copy RGBA pixels into Dart-owned Uint8List before freeing native memory.
      final pixels = Uint8List.fromList(bufPtr.asTypedList(bufLen));
      return DecodedRgbaImage(pixels: pixels, width: w, height: h);
    } finally {
      if (bufPtr != nullptr) {
        freeBuf(bufPtr, bufLen);
      }
      malloc.free(cPath);
      malloc.free(outW);
      malloc.free(outH);
      malloc.free(outLen);
    }
  }

  /// Encodes a `data/sound/chu.h` SFX/system-voice `sfxCueId` (`>= 0`) into
  /// the negative `cueId` convention (`-(sfxCueId + 1)`) accepted by the frozen
  /// `chuni_media_transcode_audio_to_path` C-ABI symbol in M3+.
  static int encodeSfxCueId(int sfxCueId) {
    if (sfxCueId < 0) {
      throw ArgumentError.value(sfxCueId, 'sfxCueId', 'must be >= 0');
    }
    return -(sfxCueId + 1);
  }

  /// Common `chu.h` SFX CueID constants (pass to [encodeSfxCueId]).
  static const int sfxCueTapAnswer = 0;
  static const int sfxCueTapDefault = 1;
  static const int sfxCueExTap = 2;
  static const int sfxCueFlick = 3;
  static const int sfxCueAir = 4;
  static const int sfxCueSlide = 5;
  static const int sfxCueHold = 6;

  int mediaTranscodeAudioToPath(int handle, int cueId, String outWavPath) {
    final fn = _mediaTranscodeAudio;
    if (fn == null || handle <= 0) return -1;
    final cOut = outWavPath.toNativeUtf8();
    try {
      return fn(handle, cueId, cOut);
    } finally {
      malloc.free(cOut);
    }
  }

  String? netLoadSegatoolsJson(String iniPath) {
    final fn = _netLoadSegatools;
    if (fn == null || _stringFree == null) return null;
    final cIni = iniPath.toNativeUtf8();
    try {
      return _consumeNativeString(fn(cIni));
    } finally {
      malloc.free(cIni);
    }
  }

  String? netRequestJson(
    Map<String, dynamic> profile,
    String action,
    Map<String, dynamic> payload,
  ) {
    final fn = _netRequest;
    if (fn == null || _stringFree == null) return null;
    final cProf = jsonEncode(profile).toNativeUtf8();
    final cAct = action.toNativeUtf8();
    final cPay = jsonEncode(payload).toNativeUtf8();
    try {
      return _consumeNativeString(fn(cProf, cAct, cPay));
    } finally {
      malloc.free(cProf);
      malloc.free(cAct);
      malloc.free(cPay);
    }
  }

  String? packImportOrUpgradeJson(
    String srcPath,
    String dstPackDir,
    String? progressJsonPath,
  ) {
    final fn = _packImport;
    if (fn == null || _stringFree == null) return null;
    final cSrc = srcPath.toNativeUtf8();
    final cDst = dstPackDir.toNativeUtf8();
    final cProg = (progressJsonPath ?? '').toNativeUtf8();
    try {
      return _consumeNativeString(fn(cSrc, cDst, cProg));
    } finally {
      malloc.free(cSrc);
      malloc.free(cDst);
      malloc.free(cProg);
    }
  }
}

/// [ChuniJudgeSession] backed by native Rust FFI `chuni_session_*` symbols.
class NativeChuniJudgeSession implements ChuniJudgeSession {
  NativeChuniJudgeSession({
    required this.loader,
    required int sessionHandle,
    int totalUnits = 1,
  })  : _handle = sessionHandle,
        _totalUnits = totalUnits > 0 ? totalUnits : 1;

  final NativeFfiLoader loader;
  final int _totalUnits;
  int _handle;
  bool _disposed = false;
  SessionSnapshot _lastSnapshot = SessionSnapshot.empty;

  int _judgedUnits = 0;
  int _earnedWeightX100 = 0;
  int _jc = 0;
  int _j = 0;
  int _a = 0;
  int _m = 0;
  int _fastCount = 0;
  int _lateCount = 0;
  bool _isFullCombo = true;
  bool _isAllJustice = true;
  final Set<int> _completedNoteIds = <int>{};
  late final Set<int> _completedNoteIdsView =
      UnmodifiableSetView<int>(_completedNoteIds);
  final Set<int> _completedOverrideSetA = <int>{};
  final Set<int> _completedOverrideSetB = <int>{};
  late final Set<int> _completedOverrideViewA =
      UnmodifiableSetView<int>(_completedOverrideSetA);
  late final Set<int> _completedOverrideViewB =
      UnmodifiableSetView<int>(_completedOverrideSetB);
  final Set<int> _activeSetA = <int>{};
  final Set<int> _activeSetB = <int>{};
  late final Set<int> _activeViewA = UnmodifiableSetView<int>(_activeSetA);
  late final Set<int> _activeViewB = UnmodifiableSetView<int>(_activeSetB);
  bool _usePingPongA = true;
  final List<double> _deltaHistoryMs = <double>[];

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

  static bool _isAirKindName(String raw) {
    final s = raw.toLowerCase();
    return s.startsWith('air');
  }

  @override
  SessionSnapshot step({
    required double nowMs,
    required int sliderMask32,
    required int airMask6,
    required int airMotion,
  }) {
    if (_disposed || _handle <= 0) return _lastSnapshot;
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
        _lastSnapshot = _parseSnapshot(map, nowMs);
      }
    } catch (_) {}
    return _lastSnapshot;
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
            return _parsePlayResult(
              map,
              song: song,
              chart: chart,
              practiceMode: practiceMode,
              fallbackDeltas: _deltaHistoryMs,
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
      deltaHistoryMs: List<double>.unmodifiable(_deltaHistoryMs),
      playedAtIso: DateTime.now().toUtc().toIso8601String(),
      practiceMode: practiceMode,
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_handle > 0) {
      loader.sessionDestroy(_handle);
      _handle = 0;
    }
    _activeSetA.clear();
    _activeSetB.clear();
    _completedOverrideSetA.clear();
    _completedOverrideSetB.clear();
  }

  SessionSnapshot _parseSnapshot(Map<String, dynamic> j, double nowMs) {
    final eventsRaw =
        (j['events'] ?? j['recentEvents'] ?? j['recent_events']) as List?;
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
        final isAir =
            (item['is_air'] ?? item['isAir'] ?? _isAirKindName(noteKind)) as bool;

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

        _judgedUnits++;
        _completedNoteIds.add(noteId);
        switch (kind) {
          case JudgeKind.justiceCritical:
            _jc++;
            _earnedWeightX100 += 101;
            break;
          case JudgeKind.justice:
            _j++;
            _earnedWeightX100 += 100;
            break;
          case JudgeKind.attack:
            _a++;
            _earnedWeightX100 += 50;
            _isAllJustice = false;
            break;
          case JudgeKind.miss:
            _m++;
            _isFullCombo = false;
            _isAllJustice = false;
            break;
        }
        if (kind != JudgeKind.miss) {
          _deltaHistoryMs.add(deltaMs);
          final isFast = kind == JudgeKind.justiceCritical
              ? deltaMs < -JudgeEvent.jhvDeadbandMs
              : (item['is_fast'] == true || deltaMs < -1.0);
          final isLate = kind == JudgeKind.justiceCritical
              ? deltaMs > JudgeEvent.jhvDeadbandMs
              : (item['is_late'] == true || deltaMs > 1.0);
          if (isFast) _fastCount++;
          if (isLate) _lateCount++;
        }
      }
    }

    final remaining = _totalUnits > _judgedUnits ? (_totalUnits - _judgedUnits) : 0;
    final computedMaxPossible = _totalUnits <= 0
        ? 0
        : (((_earnedWeightX100 + remaining * 101) * 10000) ~/ _totalUnits)
            .clamp(0, 1010000);

    _usePingPongA = !_usePingPongA;
    final activeRaw = (j['activeNoteIds'] ?? j['active_note_ids']) as List?;
    final Set<int> activeView;
    if (activeRaw == null || activeRaw.isEmpty) {
      activeView = const <int>{};
    } else {
      final activeSet = _usePingPongA ? _activeSetA : _activeSetB;
      activeSet.clear();
      for (int i = 0; i < activeRaw.length; i++) {
        final item = activeRaw[i];
        if (item is num) activeSet.add(item.toInt());
      }
      activeView = activeSet.isEmpty
          ? const <int>{}
          : (_usePingPongA ? _activeViewA : _activeViewB);
    }

    final completedRaw =
        (j['completedNoteIds'] ?? j['completed_note_ids']) as List?;
    final Set<int> completedView;
    if (completedRaw != null) {
      if (completedRaw.isEmpty) {
        completedView = const <int>{};
      } else {
        final completedSet =
            _usePingPongA ? _completedOverrideSetA : _completedOverrideSetB;
        completedSet.clear();
        for (int i = 0; i < completedRaw.length; i++) {
          final item = completedRaw[i];
          if (item is num) completedSet.add(item.toInt());
        }
        completedView = completedSet.isEmpty
            ? const <int>{}
            : (_usePingPongA ? _completedOverrideViewA : _completedOverrideViewB);
      }
    } else {
      completedView = _completedNoteIdsView;
    }

    return SessionSnapshot(
      nowMs: ((j['nowMs'] ?? j['now_ms'] ?? nowMs) as num).toDouble(),
      score: (j['score'] ?? 0) as int,
      maxPossibleScore:
          (j['maxPossibleScore'] ?? j['max_possible_score'] ?? computedMaxPossible) as int,
      combo: (j['combo'] ?? 0) as int,
      maxCombo: (j['maxCombo'] ?? j['max_combo'] ?? 0) as int,
      justiceCritical: (j['justiceCritical'] ?? j['justice_critical'] ?? _jc) as int,
      justice: (j['justice'] ?? _j) as int,
      attack: (j['attack'] ?? _a) as int,
      miss: (j['miss'] ?? _m) as int,
      fastCount: (j['fastCount'] ?? j['fast_count'] ?? _fastCount) as int,
      lateCount: (j['lateCount'] ?? j['late_count'] ?? _lateCount) as int,
      gaugeRatio: ((j['gaugeRatio'] ?? j['gauge_ratio'] ?? j['gauge_value'] ?? 0.0) as num)
          .toDouble()
          .clamp(0.0, 1.0),
      isFullCombo: (j['isFullCombo'] ?? j['is_full_combo'] ?? _isFullCombo) as bool,
      isAllJustice: (j['isAllJustice'] ?? j['is_all_justice'] ?? _isAllJustice) as bool,
      recentEvents: (frameEvents == null || frameEvents.isEmpty)
          ? const <JudgeEvent>[]
          : List<JudgeEvent>.unmodifiable(frameEvents),
      activeNoteIds: activeView,
      completedNoteIds: completedView,
      deltaHistoryMs: const <double>[],
    );
  }

  static PlayResult _parsePlayResult(
    Map<String, dynamic> j, {
    required SongEntry? song,
    required CompiledChart chart,
    required bool practiceMode,
    required List<double> fallbackDeltas,
  }) {
    final score = (j['score'] ?? 0) as int;
    final constant = ((j['constant'] ??
            song?.fumenFor(chart.diffIdx)?.constant ??
            chart.constant) as num)
        .toDouble();
    final rank = (j['rank'] ?? ChuniRatingMath.rankForScore(score)) as String;
    final singleRating = ((j['singleRating'] ??
            j['single_rating'] ??
            ChuniRatingMath.singleSongRating(constant, score)) as num)
        .toDouble();
    final deltasRaw = (j['deltaHistoryMs'] ?? j['delta_history_ms']) as List?;

    return PlayResult(
      musicId: (j['musicId'] ?? j['music_id'] ?? song?.musicId ?? chart.musicId) as int,
      diffIdx: (j['diffIdx'] ?? j['diff_idx'] ?? chart.diffIdx) as int,
      songTitle: (j['songTitle'] ?? j['song_title'] ?? song?.title ?? chart.title) as String,
      constant: constant,
      score: score,
      rank: rank,
      singleRating: singleRating,
      maxCombo: (j['maxCombo'] ?? j['max_combo'] ?? 0) as int,
      totalNotes: (j['totalNotes'] ?? j['total_notes'] ?? chart.totalComboWeight) as int,
      justiceCritical: (j['justiceCritical'] ?? j['justice_critical'] ?? 0) as int,
      justice: (j['justice'] ?? 0) as int,
      attack: (j['attack'] ?? 0) as int,
      miss: (j['miss'] ?? 0) as int,
      fastCount: (j['fastCount'] ?? j['fast_count'] ?? 0) as int,
      lateCount: (j['lateCount'] ?? j['late_count'] ?? 0) as int,
      isFullCombo: (j['isFullCombo'] ?? j['is_full_combo'] ?? false) as bool,
      isAllJustice: (j['isAllJustice'] ?? j['is_all_justice'] ?? false) as bool,
      deltaHistoryMs: deltasRaw != null
          ? deltasRaw.whereType<num>().map((e) => e.toDouble()).toList()
          : List<double>.unmodifiable(fallbackDeltas),
      playedAtIso: (j['playedAtIso'] ??
          j['played_at_iso'] ??
          DateTime.now().toUtc().toIso8601String()) as String,
      syncedOnline: (j['syncedOnline'] ?? j['synced_online'] ?? false) as bool,
      practiceMode: practiceMode,
    );
  }
}
