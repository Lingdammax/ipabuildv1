// ChuniPort Core SDK — Frozen C-ABI Dart FFI Bindings (v1)
//
// Strictly aligned with `contracts/ffi_contract.h` (10 groups, 17 exported symbols).
// Pure `dart:ffi` + `package:ffi/ffi.dart` — zero codegen required at runtime.

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Exception thrown when a `chuni_*` native FFI call fails.
class ChuniFfiException implements Exception {
  final String operation;
  final String message;
  final int? code;

  const ChuniFfiException(this.operation, this.message, {this.code});

  @override
  String toString() {
    final codeSuffix = code != null ? ' (code=$code)' : '';
    return 'ChuniFfiException[$operation]$codeSuffix: $message';
  }
}

/// Decoded RGBA8888 image copied safely into Dart-managed memory after freeing native buffer.
class ChuniDecodedImage {
  final int width;
  final int height;
  final Uint8List rgba;

  const ChuniDecodedImage({
    required this.width,
    required this.height,
    required this.rgba,
  });
}

// ============================================================================
// Native & Dart FFI Function Signatures (10 Groups / 17 Symbols)
// ============================================================================

// 1. Error & Memory Management
typedef _LastErrorNative = Pointer<Utf8> Function();
typedef _LastErrorDart = Pointer<Utf8> Function();

typedef _StringFreeNative = Void Function(Pointer<Utf8> ptr);
typedef _StringFreeDart = void Function(Pointer<Utf8> ptr);

typedef _BufferFreeNative = Void Function(Pointer<Uint8> ptr, Size len);
typedef _BufferFreeDart = void Function(Pointer<Uint8> ptr, int len);

// 2. Layered VFS Mount
typedef _VfsMountNative = Int64 Function(Pointer<Utf8> configJson);
typedef _VfsMountDart = int Function(Pointer<Utf8> configJson);

typedef _VfsUnmountNative = Void Function(Int64 handle);
typedef _VfsUnmountDart = void Function(int handle);

// 3. VFS Version Info
typedef _VfsVersionInfoNative = Pointer<Utf8> Function(Int64 handle);
typedef _VfsVersionInfoDart = Pointer<Utf8> Function(int handle);

// 4. Catalog Query
typedef _CatalogQueryNative = Pointer<Utf8> Function(
    Int64 handle, Pointer<Utf8> filterJson);
typedef _CatalogQueryDart = Pointer<Utf8> Function(
    int handle, Pointer<Utf8> filterJson);

// 5. Chart Load
typedef _ChartLoadNative = Pointer<Utf8> Function(
  Int64 handle,
  Int32 musicId,
  Int32 diffIdx,
  Pointer<Utf8> optsJson,
);
typedef _ChartLoadDart = Pointer<Utf8> Function(
  int handle,
  int musicId,
  int diffIdx,
  Pointer<Utf8> optsJson,
);

// 6. Real-Time Judgement Session
typedef _SessionCreateNative = Int64 Function(
    Pointer<Utf8> chartJson, Pointer<Utf8> judgeCfgJson);
typedef _SessionCreateDart = int Function(
    Pointer<Utf8> chartJson, Pointer<Utf8> judgeCfgJson);

typedef _SessionStepNative = Pointer<Utf8> Function(
  Int64 sess,
  Double nowMs,
  Uint32 sliderMask32,
  Uint8 airMask6,
  Int8 airMotion,
);
typedef _SessionStepDart = Pointer<Utf8> Function(
  int sess,
  double nowMs,
  int sliderMask32,
  int airMask6,
  int airMotion,
);

typedef _SessionResultNative = Pointer<Utf8> Function(Int64 sess);
typedef _SessionResultDart = Pointer<Utf8> Function(int sess);

typedef _SessionDestroyNative = Void Function(Int64 sess);
typedef _SessionDestroyDart = void Function(int sess);

// 7. Image Decode
typedef _MediaDecodeImageNative = Pointer<Uint8> Function(
  Int64 handle,
  Pointer<Utf8> vfsRelPath,
  Pointer<Uint32> outW,
  Pointer<Uint32> outH,
  Pointer<Size> outLen,
);
typedef _MediaDecodeImageDart = Pointer<Uint8> Function(
  int handle,
  Pointer<Utf8> vfsRelPath,
  Pointer<Uint32> outW,
  Pointer<Uint32> outH,
  Pointer<Size> outLen,
);

// 8. Audio Transcode
typedef _MediaTranscodeAudioNative = Int32 Function(
  Int64 handle,
  Int32 cueId,
  Pointer<Utf8> outWavPath,
);
typedef _MediaTranscodeAudioDart = int Function(
  int handle,
  int cueId,
  Pointer<Utf8> outWavPath,
);

// 9. Network Profile & Sync Client
typedef _NetLoadSegatoolsNative = Pointer<Utf8> Function(Pointer<Utf8> iniPath);
typedef _NetLoadSegatoolsDart = Pointer<Utf8> Function(Pointer<Utf8> iniPath);

typedef _NetRequestNative = Pointer<Utf8> Function(
  Pointer<Utf8> profileJson,
  Pointer<Utf8> action,
  Pointer<Utf8> payloadJson,
);
typedef _NetRequestDart = Pointer<Utf8> Function(
  Pointer<Utf8> profileJson,
  Pointer<Utf8> action,
  Pointer<Utf8> payloadJson,
);

// 10. Cross-Version Pack Importer / Upgrader
typedef _PackImportOrUpgradeNative = Pointer<Utf8> Function(
  Pointer<Utf8> srcPath,
  Pointer<Utf8> dstPackDir,
  Pointer<Utf8> progressJsonPath,
);
typedef _PackImportOrUpgradeDart = Pointer<Utf8> Function(
  Pointer<Utf8> srcPath,
  Pointer<Utf8> dstPackDir,
  Pointer<Utf8> progressJsonPath,
);

/// High-level safe wrapper around `libchuni_core` / `chuni_core.dll`.
///
/// Automatically frees every returned native `char*` (via `chuni_string_free`)
/// and raw RGBA buffer (via `chuni_buffer_free`) with zero memory leaks.
class ChuniCoreBindings {
  final DynamicLibrary library;

  late final _LastErrorDart _lastError;
  late final _StringFreeDart _stringFree;
  late final _BufferFreeDart _bufferFree;
  late final _VfsMountDart _vfsMount;
  late final _VfsUnmountDart _vfsUnmount;
  late final _VfsVersionInfoDart _vfsVersionInfo;
  late final _CatalogQueryDart _catalogQuery;
  late final _ChartLoadDart _chartLoad;
  late final _SessionCreateDart _sessionCreate;
  late final _SessionStepDart _sessionStep;
  late final _SessionResultDart _sessionResult;
  late final _SessionDestroyDart _sessionDestroy;
  late final _MediaDecodeImageDart _mediaDecodeImage;
  late final _MediaTranscodeAudioDart _mediaTranscodeAudio;
  late final _NetLoadSegatoolsDart _netLoadSegatools;
  late final _NetRequestDart _netRequest;
  late final _PackImportOrUpgradeDart _packImportOrUpgrade;

  ChuniCoreBindings(this.library) {
    _lastError = library
        .lookup<NativeFunction<_LastErrorNative>>('chuni_last_error')
        .asFunction();
    _stringFree = library
        .lookup<NativeFunction<_StringFreeNative>>('chuni_string_free')
        .asFunction();
    _bufferFree = library
        .lookup<NativeFunction<_BufferFreeNative>>('chuni_buffer_free')
        .asFunction();

    _vfsMount = library
        .lookup<NativeFunction<_VfsMountNative>>('chuni_vfs_mount')
        .asFunction();
    _vfsUnmount = library
        .lookup<NativeFunction<_VfsUnmountNative>>('chuni_vfs_unmount')
        .asFunction();
    _vfsVersionInfo = library
        .lookup<NativeFunction<_VfsVersionInfoNative>>('chuni_vfs_version_info')
        .asFunction();

    _catalogQuery = library
        .lookup<NativeFunction<_CatalogQueryNative>>('chuni_catalog_query')
        .asFunction();
    _chartLoad = library
        .lookup<NativeFunction<_ChartLoadNative>>('chuni_chart_load')
        .asFunction();

    _sessionCreate = library
        .lookup<NativeFunction<_SessionCreateNative>>('chuni_session_create')
        .asFunction();
    _sessionStep = library
        .lookup<NativeFunction<_SessionStepNative>>('chuni_session_step')
        .asFunction();
    _sessionResult = library
        .lookup<NativeFunction<_SessionResultNative>>('chuni_session_result')
        .asFunction();
    _sessionDestroy = library
        .lookup<NativeFunction<_SessionDestroyNative>>('chuni_session_destroy')
        .asFunction();

    _mediaDecodeImage = library
        .lookup<NativeFunction<_MediaDecodeImageNative>>(
            'chuni_media_decode_image')
        .asFunction();
    _mediaTranscodeAudio = library
        .lookup<NativeFunction<_MediaTranscodeAudioNative>>(
            'chuni_media_transcode_audio_to_path')
        .asFunction();

    _netLoadSegatools = library
        .lookup<NativeFunction<_NetLoadSegatoolsNative>>(
            'chuni_net_load_segatools')
        .asFunction();
    _netRequest = library
        .lookup<NativeFunction<_NetRequestNative>>('chuni_net_request')
        .asFunction();

    _packImportOrUpgrade = library
        .lookup<NativeFunction<_PackImportOrUpgradeNative>>(
            'chuni_pack_import_or_upgrade')
        .asFunction();
  }

  /// Opens the platform-appropriate `chuni_core` dynamic library.
  /// Pass [overridePath] to load a DLL/SO from an explicit filesystem path.
  factory ChuniCoreBindings.open({String? overridePath}) {
    if (overridePath != null && overridePath.isNotEmpty) {
      return ChuniCoreBindings(DynamicLibrary.open(overridePath));
    }
    if (Platform.isWindows) {
      return ChuniCoreBindings(DynamicLibrary.open('chuni_core.dll'));
    }
    if (Platform.isAndroid || Platform.isLinux) {
      return ChuniCoreBindings(DynamicLibrary.open('libchuni_core.so'));
    }
    if (Platform.isIOS) {
      return ChuniCoreBindings(DynamicLibrary.process());
    }
    if (Platform.isMacOS) {
      return ChuniCoreBindings(DynamicLibrary.open('libchuni_core.dylib'));
    }
    throw UnsupportedError(
        'Unsupported platform for chuni_core: ${Platform.operatingSystem}');
  }

  // ==========================================================================
  // 1. Error & Memory Helpers
  // ==========================================================================

  /// Reads the thread-local error message from the last native FFI call.
  String lastError() {
    final ptr = _lastError();
    if (ptr == nullptr) return '';
    return ptr.toDartString();
  }

  /// Raw free helpers exposed for advanced callers.
  void freeString(Pointer<Utf8> ptr) => _stringFree(ptr);
  void freeBuffer(Pointer<Uint8> ptr, int len) => _bufferFree(ptr, len);

  String _takeStringOrThrow(Pointer<Utf8> ptr, String operation) {
    if (ptr == nullptr) {
      throw ChuniFfiException(operation, lastError());
    }
    try {
      return ptr.toDartString();
    } finally {
      _stringFree(ptr);
    }
  }

  // ==========================================================================
  // 2. Layered VFS Mount
  // ==========================================================================

  int vfsMount(Map<String, dynamic> config) =>
      vfsMountRaw(jsonEncode(config));

  int vfsMountRaw(String? configJson) {
    final cfgPtr =
        configJson != null ? configJson.toNativeUtf8() : nullptr.cast<Utf8>();
    try {
      final handle = _vfsMount(cfgPtr);
      if (handle <= 0) {
        throw ChuniFfiException('chuni_vfs_mount', lastError(), code: handle);
      }
      return handle;
    } finally {
      if (cfgPtr != nullptr) calloc.free(cfgPtr);
    }
  }

  void vfsUnmount(int handle) => _vfsUnmount(handle);

  // ==========================================================================
  // 3. VFS Version & Layer Metadata
  // ==========================================================================

  String vfsVersionInfoJson(int handle) =>
      _takeStringOrThrow(_vfsVersionInfo(handle), 'chuni_vfs_version_info');

  Map<String, dynamic> vfsVersionInfo(int handle) =>
      jsonDecode(vfsVersionInfoJson(handle)) as Map<String, dynamic>;

  // ==========================================================================
  // 4. Catalog Query
  // ==========================================================================

  String catalogQueryJson(int handle, {String? filterJson}) {
    final filterPtr =
        filterJson != null ? filterJson.toNativeUtf8() : nullptr.cast<Utf8>();
    try {
      return _takeStringOrThrow(
          _catalogQuery(handle, filterPtr), 'chuni_catalog_query');
    } finally {
      if (filterPtr != nullptr) calloc.free(filterPtr);
    }
  }

  List<dynamic> catalogQuery(int handle, {Map<String, dynamic>? filter}) =>
      jsonDecode(catalogQueryJson(
        handle,
        filterJson: filter != null ? jsonEncode(filter) : null,
      )) as List<dynamic>;

  /// Queries any authentic VFS asset catalog via the frozen `chuni_catalog_query`
  /// C-ABI symbol without altering its signature.
  ///
  /// Supported [assetKind] values:
  /// - `'songs'` (default when omitted) -> `MusicEntry[]`
  /// - `'characters'` / `'dds_images'` -> `DdsImageAssetEntry[]`
  /// - `'chara_roster'` -> `CharacterAssetEntry[]`
  /// - `'nameplates'` -> `NamePlateAssetEntry[]`
  /// - `'frames'` -> `FrameAssetEntry[]`
  /// - `'trophies'` -> `TrophyAssetEntry[]` (filterable by [rarity])
  /// - `'avatars'` -> `AvatarAccessoryAssetEntry[]` (filterable by [category])
  /// - `'stages'` -> `StageAssetEntry[]`
  /// - `'ui_scenes'` -> `UiSceneAssetEntry[]`
  List<dynamic> queryCatalogAssets(
    int handle, {
    String? assetKind,
    String? query,
    String? category,
    String? rarity,
    int? offset,
    int? limit,
  }) {
    final filter = <String, dynamic>{};
    if (assetKind != null && assetKind.isNotEmpty) {
      filter['asset_kind'] = assetKind;
    }
    if (query != null && query.isNotEmpty) {
      filter['query'] = query;
    }
    if (category != null && category.isNotEmpty) {
      filter['category'] = category;
    }
    if (rarity != null && rarity.isNotEmpty) {
      filter['rarity'] = rarity;
    }
    if (offset != null) {
      filter['offset'] = offset;
    }
    if (limit != null) {
      filter['limit'] = limit;
    }
    return catalogQuery(handle, filter: filter.isEmpty ? null : filter);
  }

  // ==========================================================================
  // 5. Chart Load
  // ==========================================================================

  String chartLoadJson(
    int handle,
    int musicId,
    int diffIdx, {
    String? optsJson,
  }) {
    final optsPtr =
        optsJson != null ? optsJson.toNativeUtf8() : nullptr.cast<Utf8>();
    try {
      return _takeStringOrThrow(
        _chartLoad(handle, musicId, diffIdx, optsPtr),
        'chuni_chart_load',
      );
    } finally {
      if (optsPtr != nullptr) calloc.free(optsPtr);
    }
  }

  Map<String, dynamic> chartLoad(
    int handle,
    int musicId,
    int diffIdx, {
    Map<String, dynamic>? opts,
  }) =>
      jsonDecode(chartLoadJson(
        handle,
        musicId,
        diffIdx,
        optsJson: opts != null ? jsonEncode(opts) : null,
      )) as Map<String, dynamic>;

  // ==========================================================================
  // 6. Real-Time Judgement Session
  // ==========================================================================

  int sessionCreate(String chartJson, {String? judgeCfgJson}) {
    final chartPtr = chartJson.toNativeUtf8();
    final cfgPtr = judgeCfgJson != null
        ? judgeCfgJson.toNativeUtf8()
        : nullptr.cast<Utf8>();
    try {
      final sess = _sessionCreate(chartPtr, cfgPtr);
      if (sess <= 0) {
        throw ChuniFfiException('chuni_session_create', lastError(),
            code: sess);
      }
      return sess;
    } finally {
      calloc.free(chartPtr);
      if (cfgPtr != nullptr) calloc.free(cfgPtr);
    }
  }

  String sessionStepJson(
    int sess, {
    required double nowMs,
    required int sliderMask32,
    required int airMask6,
    required int airMotion,
  }) =>
      _takeStringOrThrow(
        _sessionStep(sess, nowMs, sliderMask32, airMask6, airMotion),
        'chuni_session_step',
      );

  Map<String, dynamic> sessionStep(
    int sess, {
    required double nowMs,
    required int sliderMask32,
    required int airMask6,
    required int airMotion,
  }) =>
      jsonDecode(sessionStepJson(
        sess,
        nowMs: nowMs,
        sliderMask32: sliderMask32,
        airMask6: airMask6,
        airMotion: airMotion,
      )) as Map<String, dynamic>;

  String sessionResultJson(int sess) =>
      _takeStringOrThrow(_sessionResult(sess), 'chuni_session_result');

  Map<String, dynamic> sessionResult(int sess) =>
      jsonDecode(sessionResultJson(sess)) as Map<String, dynamic>;

  void sessionDestroy(int sess) => _sessionDestroy(sess);

  // ==========================================================================
  // 7. Image Decode (RGBA8888)
  // ==========================================================================

  ChuniDecodedImage mediaDecodeImage(int handle, String vfsRelPath) {
    final pathPtr = vfsRelPath.toNativeUtf8();
    final outW = calloc<Uint32>();
    final outH = calloc<Uint32>();
    final outLen = calloc<Size>();
    try {
      final bufPtr = _mediaDecodeImage(handle, pathPtr, outW, outH, outLen);
      if (bufPtr == nullptr) {
        throw ChuniFfiException('chuni_media_decode_image', lastError());
      }
      final len = outLen.value;
      try {
        final rgba = Uint8List.fromList(bufPtr.asTypedList(len));
        return ChuniDecodedImage(
          width: outW.value,
          height: outH.value,
          rgba: rgba,
        );
      } finally {
        _bufferFree(bufPtr, len);
      }
    } finally {
      calloc.free(pathPtr);
      calloc.free(outW);
      calloc.free(outH);
      calloc.free(outLen);
    }
  }

  /// Decodes a virtual sprite URI (such as `sprite://srd/<scene_or_tex>/<crop>`
  /// or `sprite://{svo,afb,uvc,arcade}/...`) or direct VFS image asset path
  /// (`extracted_ui_kit/...`, `surfboard/texture/...`, `namePlate/...`,
  /// `ddsImage/...`, `frame/...`, `avatarAccessory/...`, `stage/...`, `dds/...`)
  /// into a Dart-owned RGBA8888 [ChuniDecodedImage] via the frozen
  /// `chuni_media_decode_image` C-ABI symbol.
  ChuniDecodedImage decodeVirtualSprite(int handle, String spriteUri) =>
      mediaDecodeImage(handle, spriteUri);

  // ==========================================================================
  // 8. Audio Transcode / Cache Pipeline
  // ==========================================================================

  /// Encodes a `data/sound/chu.h` SFX/system-voice `sfxCueId` (`>= 0`) into
  /// the negative `cueId` convention (`-(sfxCueId + 1)`) accepted by the frozen
  /// `chuni_media_transcode_audio_to_path` C-ABI symbol.
  static int encodeSfxCueId(int sfxCueId) {
    if (sfxCueId < 0) {
      throw ArgumentError.value(sfxCueId, 'sfxCueId', 'must be >= 0');
    }
    return -(sfxCueId + 1);
  }

  /// Common `chu.h` SFX CueID constants (pass to [transcodeSfxAudioToPath]).
  static const int sfxCueTapAnswer = 0;
  static const int sfxCueTapDefault = 1;
  static const int sfxCueExTap = 2;
  static const int sfxCueFlick = 3;
  static const int sfxCueAir = 4;
  static const int sfxCueSlide = 5;
  static const int sfxCueHold = 6;

  void mediaTranscodeAudioToPath(int handle, int cueId, String outWavPath) {
    final outPtr = outWavPath.toNativeUtf8();
    try {
      final code = _mediaTranscodeAudio(handle, cueId, outPtr);
      if (code != 0) {
        throw ChuniFfiException(
          'chuni_media_transcode_audio_to_path',
          lastError(),
          code: code,
        );
      }
    } finally {
      calloc.free(outPtr);
    }
  }

  /// Offset added to a non-negative `cueId` to request a smooth-faded chorus
  /// preview clip via the frozen `chuni_media_transcode_audio_to_path` C-ABI
  /// symbol (`cue_id = previewCueIdOffset + realCueId`).
  ///
  /// Passing an output filename containing `.preview.` (e.g. `song.preview.wav`)
  /// with a normal non-negative `cueId` also triggers preview clip extraction.
  static const int previewCueIdOffset = 100000000;

  /// Encodes a non-negative song `cueId` (`>= 0`) into the preview-clip `cueId`
  /// convention (`previewCueIdOffset + cueId`) accepted by the frozen
  /// `chuni_media_transcode_audio_to_path` C-ABI symbol.
  static int encodePreviewCueId(int cueId) {
    if (cueId < 0) {
      throw ArgumentError.value(cueId, 'cueId', 'must be >= 0');
    }
    return previewCueIdOffset + cueId;
  }

  /// Convenience helper for exporting an original SFX / BGM / system-voice cue
  /// via the frozen `chuni_media_transcode_audio_to_path` symbol using
  /// `cue_id = -(sfxCueId + 1)`.
  ///
  /// Resolves `extracted_audio_kit/` `.ogg`/`.wav` assets natively on mobile
  /// `.chupack` bundles (via pure-Rust `NativeSymphonia`) and falls back to
  /// desktop `data/sound/` (`chu.acb` + `chu.awb`) or clean-room synth fallback.
  void transcodeSfxAudioToPath(int handle, int sfxCueId, String outWavPath) {
    mediaTranscodeAudioToPath(handle, encodeSfxCueId(sfxCueId), outWavPath);
  }

  /// Extracts a smooth-faded song chorus preview clip (48kHz 16-bit stereo PCM
  /// WAV, or pre-baked `.ogg`) via the frozen `chuni_media_transcode_audio_to_path`
  /// symbol using `cue_id = previewCueIdOffset + cueId`.
  ///
  /// Automatically uses pre-baked `<stem>_preview.ogg` clips when present inside
  /// a mobile `.chupack` archive, or extracts a raised-cosine faded chorus window
  /// from the full song audio.
  void transcodePreviewAudio(int handle, int cueId, String outWavPath) {
    mediaTranscodeAudioToPath(handle, encodePreviewCueId(cueId), outWavPath);
  }

  // ==========================================================================
  // 9. Network Profile & Pluggable Sync Client
  // ==========================================================================

  String netLoadSegatoolsJson(String iniPath) {
    final pathPtr = iniPath.toNativeUtf8();
    try {
      return _takeStringOrThrow(
          _netLoadSegatools(pathPtr), 'chuni_net_load_segatools');
    } finally {
      calloc.free(pathPtr);
    }
  }

  Map<String, dynamic> netLoadSegatools(String iniPath) =>
      jsonDecode(netLoadSegatoolsJson(iniPath)) as Map<String, dynamic>;

  String netRequestJson(
    String profileJson,
    String action, {
    String? payloadJson,
  }) {
    final profilePtr = profileJson.toNativeUtf8();
    final actionPtr = action.toNativeUtf8();
    final payloadPtr = payloadJson != null
        ? payloadJson.toNativeUtf8()
        : nullptr.cast<Utf8>();
    try {
      return _takeStringOrThrow(
        _netRequest(profilePtr, actionPtr, payloadPtr),
        'chuni_net_request',
      );
    } finally {
      calloc.free(profilePtr);
      calloc.free(actionPtr);
      if (payloadPtr != nullptr) calloc.free(payloadPtr);
    }
  }

  Map<String, dynamic> netRequest(
    Map<String, dynamic> profile,
    String action, {
    Map<String, dynamic>? payload,
  }) =>
      jsonDecode(netRequestJson(
        jsonEncode(profile),
        action,
        payloadJson: payload != null ? jsonEncode(payload) : null,
      )) as Map<String, dynamic>;

  // ==========================================================================
  // 10. Cross-Version Incremental Pack Importer / Upgrader
  // ==========================================================================

  String packImportOrUpgradeJson(
    String srcPath,
    String dstPackDir, {
    String? progressJsonPath,
  }) {
    final srcPtr = srcPath.toNativeUtf8();
    final dstPtr = dstPackDir.toNativeUtf8();
    final progPtr = progressJsonPath != null
        ? progressJsonPath.toNativeUtf8()
        : nullptr.cast<Utf8>();
    try {
      return _takeStringOrThrow(
        _packImportOrUpgrade(srcPtr, dstPtr, progPtr),
        'chuni_pack_import_or_upgrade',
      );
    } finally {
      calloc.free(srcPtr);
      calloc.free(dstPtr);
      if (progPtr != nullptr) calloc.free(progPtr);
    }
  }

  Map<String, dynamic> packImportOrUpgrade(
    String srcPath,
    String dstPackDir, {
    String? progressJsonPath,
  }) =>
      jsonDecode(packImportOrUpgradeJson(
        srcPath,
        dstPackDir,
        progressJsonPath: progressJsonPath,
      )) as Map<String, dynamic>;
}
