import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'sfx_synthesizer.dart';

/// System BGM channels for authentic CHUNITHM arcade screen soundscapes.
enum ArcadeBgmKind {
  /// Title / attract loop (`CRI_CHU_BGM_ADV`).
  titleAttract,

  /// Song select / entry loop (`CRI_CHU_BGM_ENTRY_11_MATE` / `CRI_CHU_BGM_ENTRY`).
  songSelect,

  /// Result screen clear loop (`CRI_CHU_BGM_RESULT_10_VERSE` / `CRI_CHU_BGM_RESULT`).
  resultClear,

  /// Result screen fail / subdued loop (`CRI_CHU_BGM_MATE_GENERAL_NOMELODY`).
  resultFail,

  /// System Test Menu: strictly silent, halting BGM and song previews.
  testMenuSilent,
}

/// Parsed structural and duration metrics for a RIFF/WAVE buffer.
class WavBufferMetrics {
  const WavBufferMetrics({
    required this.numChannels,
    required this.sampleRate,
    required this.bitsPerSample,
    required this.dataSize,
    required this.totalBytes,
    required this.durationSec,
  });

  final int numChannels;
  final int sampleRate;
  final int bitsPerSample;
  final int dataSize;
  final int totalBytes;
  final double durationSec;
}

/// Result of scanning an external extracted audio kit directory
/// (such as `E:/ChuniPort/dist/extracted_audio_kit/`).
class ExtractedAudioKitIndex {
  const ExtractedAudioKitIndex({
    required this.kitDir,
    required this.kitDirectoryExists,
    required this.totalAudioFilesScanned,
    required this.sfxPaths,
    required this.bgmPaths,
    required this.voicePaths,
    required this.songPreviewPaths,
    this.slotPaths = const {},
    this.pathToNativeCueId = const {},
    this.manifestPath,
  });

  const ExtractedAudioKitIndex.empty(this.kitDir)
      : kitDirectoryExists = false,
        totalAudioFilesScanned = 0,
        sfxPaths = const {},
        bgmPaths = const {},
        voicePaths = const {},
        songPreviewPaths = const {},
        slotPaths = const {},
        pathToNativeCueId = const {},
        manifestPath = null;

  final String kitDir;
  final bool kitDirectoryExists;
  final int totalAudioFilesScanned;
  final Map<SfxKind, String> sfxPaths;
  final Map<ArcadeBgmKind, String> bgmPaths;
  final Map<ArcadeVoiceKind, String> voicePaths;
  final Map<int, String> songPreviewPaths;

  /// All raw semantic slot names (e.g. `bgm_title`, `se_gate_open`,
  /// `voice_countdown_3`, `voice_see_you`) mapped to their resolved file path.
  final Map<String, String> slotPaths;

  /// Maps resolved extracted audio file paths to their negative `chuni_core`
  /// FFI `cue_id` (`-(chu_cue_id + 1) < 0`) parsed from `audio_kit_manifest.json`.
  /// Used on iOS (`AVFoundation` cannot decode `.ogg`) to transcode `.ogg` kit
  /// cues into cached `.wav` files via `bridge.transcodeAudioToWav(...)`.
  final Map<String, int> pathToNativeCueId;
  final String? manifestPath;

  bool get hasAnyAssets =>
      sfxPaths.isNotEmpty ||
      bgmPaths.isNotEmpty ||
      voicePaths.isNotEmpty ||
      songPreviewPaths.isNotEmpty ||
      slotPaths.isNotEmpty;
}

/// Resolves gameplay/UI [SfxKind], system [ArcadeBgmKind], and
/// [ArcadeVoiceKind] cues to native `chu.h` sound-bank cue IDs, cache file
/// names, and hot-discovered `extracted_audio_kit/` files.
///
/// **CRITICAL M3 Native Core Encoding Rule**:
/// In `chuni_core` (`chuni_media_transcode_audio_to_path`), non-negative
/// `cue_id >= 0` selects a **full-length BGM song** (`A000/cueFile/musicXXXX`),
/// whereas **negative** `-(chuCueId + 1)` selects a cue from `data/sound/chu.acb`
/// / `chu.awb` (SFX, UI, System BGM, and System Voices).
/// Always use [nativeSfxCueIdFor], [nativeBgmCueIdFor], [nativeVoiceCueIdFor],
/// or [encodeNativeSfxCueId] when transcoding cues from `chu.awb`!
class ChuSfxResolver {
  ChuSfxResolver({
    Map<SfxKind, int>? cueIds,
    Map<ArcadeBgmKind, int>? bgmCueIds,
    Map<ArcadeVoiceKind, int>? voiceCueIds,
    Map<String, int>? allMacroCueIds,
  })  : _cueIds = Map<SfxKind, int>.unmodifiable({
          ...defaultCueIds,
          ...?cueIds,
        }),
        _bgmCueIds = Map<ArcadeBgmKind, int>.unmodifiable({
          ...defaultBgmCueIds,
          ...?bgmCueIds,
        }),
        _voiceCueIds = Map<ArcadeVoiceKind, int>.unmodifiable({
          ...defaultVoiceCueIds,
          ...?voiceCueIds,
        }),
        allMacroCueIds =
            Map<String, int>.unmodifiable(allMacroCueIds ?? const {});

  /// Default hot-discovery directory for pre-extracted authentic audio assets.
  static const String defaultExtractedAudioKitDir =
      'E:/ChuniPort/dist/extracted_audio_kit';

  /// Default read-only path to plaintext `chu.h` when full arcade data is present.
  static const String defaultChuHeaderPath = 'E:/Game/mate/data/sound/chu.h';

  /// Maximum allowed duration for a short gameplay/UI SFX WAV (2.5 s).
  /// Any longer clip (such as a full BGM song) is rejected.
  static const double defaultMaxSfxDurationSec = 2.5;

  /// Maximum allowed byte length for a short gameplay/UI SFX WAV from bridge cache (600 KB).
  static const int defaultMaxSfxBytes = 600 * 1024;

  /// Maximum allowed duration for a verified pre-extracted SFX WAV from
  /// `extracted_audio_kit/` (10.0 s — accommodates long shutter gates & rank fanfares
  /// like `se_gate_close.wav` 5.9s and `se_result_rank_up.wav` 7.5s while still
  /// rejecting full-length songs).
  static const double defaultMaxExtractedSfxDurationSec = 10.0;

  /// Maximum allowed byte length for a verified pre-extracted SFX WAV (2.5 MB).
  static const int defaultMaxExtractedSfxBytes = 2560 * 1024;

  /// Maximum allowed duration for a system voice WAV (12.0 s).
  static const double defaultMaxVoiceDurationSec = 12.0;

  /// Maximum allowed byte length for a system voice WAV (4 MB).
  static const int defaultMaxVoiceBytes = 4 * 1024 * 1024;

  /// Built-in default `chu.h` positive Cue IDs verified against `data/sound/chu.h`
  /// and M3 `chuni_core.dll`.
  static const Map<SfxKind, int> defaultCueIds = {
    // Gameplay hits
    SfxKind.tap: 44, // CRI_CHU_SE_TOUCH_ANSWER (crisp 0.264s)
    SfxKind.exTap: 46, // CRI_CHU_SE_TOUCH_CHARA_LASER (Category 15 VOLUMEOPTIONS_EXTAP, memAwb=276)
    SfxKind.flick: 98, // CRI_CHU_SE_TOUCH_FLICK_JUSTICE
    SfxKind.air: 58, // CRI_CHU_SE_AIR_CUT_UP
    SfxKind.airUp: 58, // CRI_CHU_SE_AIR_CUT_UP
    SfxKind.airDown: 306, // CRI_CHU_SE_AIR_CUT_DOWN
    SfxKind.airAction: 88, // CRI_CHU_SE_AIR_HOLD_JCRITICAL
    SfxKind.slide: 72, // CRI_CHU_SE_TOUCH_SLIDE_JCRITICAL
    SfxKind.hold: 71, // CRI_CHU_SE_TOUCH_HOLD_JCRITICAL
    SfxKind.holdTick: 47, // CRI_CHU_SE_TOUCH_HOLD_LOOP
    SfxKind.damage: 303, // CRI_CHU_SE_TOUCH_NONTAP_MISS (Category 14 Damage note hit, memAwb=282)
    // UI & transitions
    SfxKind.wheelTick: 66, // CRI_CHU_SE_SELECT_PANEL_CURSOR
    SfxKind.genreSwitch: 475, // CRI_CHU_SE_SELECT_SORT_IN
    SfxKind.diffSwitch: 63, // CRI_CHU_SE_SELECT_LEVEL_UP
    SfxKind.confirm: 143, // CRI_CHU_SE_SYSTEM_ENTER
    SfxKind.cancel: 144, // CRI_CHU_SE_SYSTEM_CANCEL
    SfxKind.shutterClose: 292, // CRI_CHU_SE_SYSTEM_TRANSITION
    SfxKind.shutterOpen: 69, // CRI_CHU_SE_SELECT_PANEL_START
    SfxKind.cardScan: 146, // CRI_CHU_SE_ADV_AIME
    SfxKind.rankStamp: 588, // CRI_CHU_SE_RESULT_RANK_S
    SfxKind.ratingUp: 164, // CRI_CHU_SE_RESULT_RATING_UP
  };

  /// Built-in default `chu.h` positive Cue IDs for [ArcadeBgmKind].
  /// (`ArcadeBgmKind.testMenuSilent` is intentionally omitted -> always silent.)
  static const Map<ArcadeBgmKind, int> defaultBgmCueIds = {
    ArcadeBgmKind.titleAttract: 186, // CRI_CHU_BGM_ADV
    ArcadeBgmKind.songSelect: 1057, // CRI_CHU_BGM_ENTRY_11_MATE
    ArcadeBgmKind.resultClear: 841, // CRI_CHU_BGM_RESULT_10_VERSE
    ArcadeBgmKind.resultFail: 1067, // CRI_CHU_BGM_MATE_GENERAL_NOMELODY
  };

  /// Built-in default `chu.h` positive Cue IDs for [ArcadeVoiceKind].
  static const Map<ArcadeVoiceKind, int> defaultVoiceCueIds = {
    ArcadeVoiceKind.titleCall: 73, // CRI_CHU_SE_ADV_TITLE
    ArcadeVoiceKind.songStart: 102, // CRI_CHU_SE_COUNT
    ArcadeVoiceKind.fullCombo: 161, // CRI_CHU_SE_RESULT_FULLCOMBO
    ArcadeVoiceKind.allJustice: 163, // CRI_CHU_SE_RESULT_PERFECT
    ArcadeVoiceKind.trackClear: 101, // CRI_CHU_SE_RESULT_SUCCESS
    ArcadeVoiceKind.trackFail: 159, // CRI_CHU_SE_RESULT_FAILED
    ArcadeVoiceKind.newRecord: 166, // CRI_CHU_SE_RESULT_RANK_UP
  };

  /// Preferred `chu.h` macro names (in priority order) mapped to each [SfxKind].
  static const Map<SfxKind, List<String>> macroCandidatesByKind = {
    SfxKind.tap: [
      'CRI_CHU_SE_TOUCH_ANSWER',
      'CRI_CHU_SE_TOUCH_TAP_JCRITICAL',
    ],
    SfxKind.exTap: [
      'CRI_CHU_SE_TOUCH_CHARA_LASER',
      'CRI_CHU_SE_TOUCH_CHARA_FIRE',
    ],
    SfxKind.flick: [
      'CRI_CHU_SE_TOUCH_FLICK_JUSTICE',
      'CRI_CHU_SE_TOUCH_FLICK_JCRITICAL',
    ],
    SfxKind.air: ['CRI_CHU_SE_AIR_CUT_UP'],
    SfxKind.airUp: ['CRI_CHU_SE_AIR_CUT_UP'],
    SfxKind.airDown: ['CRI_CHU_SE_AIR_CUT_DOWN'],
    SfxKind.airAction: [
      'CRI_CHU_SE_AIR_HOLD_JCRITICAL',
      'CRI_CHU_SE_AIR_HOLD_BEAT',
    ],
    SfxKind.slide: ['CRI_CHU_SE_TOUCH_SLIDE_JCRITICAL'],
    SfxKind.hold: ['CRI_CHU_SE_TOUCH_HOLD_JCRITICAL'],
    SfxKind.holdTick: [
      'CRI_CHU_SE_TOUCH_HOLD_LOOP',
      'CRI_CHU_SE_TOUCH_HOLD_JCRITICAL_LOOP',
    ],
    SfxKind.damage: [
      'CRI_CHU_SE_TOUCH_NONTAP_MISS',
      'CRI_CHU_SE_TOUCH_TAP_MISS',
      'CRI_CHU_SE_DUEL_DAMAGE',
      'CRI_CHU_SE_SKILL_PENALTY',
    ],
    SfxKind.wheelTick: [
      'CRI_CHU_SE_SELECT_PANEL_CURSOR',
      'CRI_CHU_SE_SYSTEM_CURSOR',
    ],
    SfxKind.genreSwitch: [
      'CRI_CHU_SE_SELECT_SORT_IN',
      'CRI_CHU_SE_SELECT_PANEL_IN',
    ],
    SfxKind.diffSwitch: [
      'CRI_CHU_SE_SELECT_LEVEL_UP',
      'CRI_CHU_SE_SELECT_LEVEL_DOWN',
    ],
    SfxKind.confirm: [
      'CRI_CHU_SE_SYSTEM_ENTER',
      'CRI_CHU_SE_SELECT_PANEL_OK',
    ],
    SfxKind.cancel: [
      'CRI_CHU_SE_SYSTEM_CANCEL',
      'CRI_CHU_SE_SELECT_PANEL_OUT',
    ],
    SfxKind.shutterClose: [
      'CRI_CHU_SE_SYSTEM_TRANSITION',
      'CRI_CHU_SE_MAP_TRANSITION',
    ],
    SfxKind.shutterOpen: [
      'CRI_CHU_SE_SELECT_PANEL_START',
      'CRI_CHU_SE_LVRS_GATE_OPEN',
      'CRI_CHU_SE_SYSTEM_TRANSITION',
    ],
    SfxKind.cardScan: [
      'CRI_CHU_SE_ADV_AIME',
      'CRI_CHU_SE_SYSTEM_CREDIT',
    ],
    SfxKind.rankStamp: [
      'CRI_CHU_SE_RESULT_RANK_S',
      'CRI_CHU_SE_RESULT_RANK_UP',
      'CRI_CHU_SE_RESULT_SCORE',
    ],
    SfxKind.ratingUp: [
      'CRI_CHU_SE_RESULT_RATING_UP',
      'CRI_CHU_SE_RESULT_RATING_EFFECT',
    ],
  };

  /// Preferred `chu.h` macro names (in priority order) for [ArcadeBgmKind].
  static const Map<ArcadeBgmKind, List<String>> bgmMacroCandidatesByKind = {
    ArcadeBgmKind.titleAttract: [
      'CRI_CHU_BGM_ADV',
      'CRI_CHU_BGM_ENTRY_11_MATE',
      'CRI_CHU_BGM_ENTRY_10_VERSE',
      'CRI_CHU_BGM_ENTRY',
    ],
    ArcadeBgmKind.songSelect: [
      'CRI_CHU_BGM_ENTRY_11_MATE',
      'CRI_CHU_BGM_ENTRY_10_VERSE',
      'CRI_CHU_BGM_ENTRY',
      'CRI_CHU_BGM_LVRS_SELECT',
      'CRI_CHU_BGM_MATE_GENERAL',
    ],
    ArcadeBgmKind.resultClear: [
      'CRI_CHU_BGM_RESULT_10_VERSE',
      'CRI_CHU_BGM_RESULT',
      'CRI_CHU_BGM_TOTALRESULT_10_VERSE',
      'CRI_CHU_BGM_TOTALRESULT',
    ],
    ArcadeBgmKind.resultFail: [
      'CRI_CHU_BGM_MATE_GENERAL_NOMELODY',
      'CRI_CHU_BGM_RESULT',
      'CRI_CHU_BGM_RESULT_10_VERSE',
    ],
  };

  /// Preferred `chu.h` macro names (in priority order) for [ArcadeVoiceKind].
  static const Map<ArcadeVoiceKind, List<String>> voiceMacroCandidatesByKind = {
    ArcadeVoiceKind.titleCall: [
      'CRI_CHU_SE_ADV_TITLE',
      'CRI_CHU_VO_SYSTEM_000',
    ],
    ArcadeVoiceKind.songStart: [
      'CRI_CHU_SE_COUNT',
      'CRI_CHU_SE_ADV_START',
      'CRI_CHU_SE_LVRS_START',
    ],
    ArcadeVoiceKind.fullCombo: [
      'CRI_CHU_SE_RESULT_FULLCOMBO',
      'CRI_CHU_SE_RESULT_FULLCHAIN',
    ],
    ArcadeVoiceKind.allJustice: [
      'CRI_CHU_SE_RESULT_PERFECT',
      'CRI_CHU_SE_RESULT_FULLCHAIN_GOLD',
    ],
    ArcadeVoiceKind.trackClear: [
      'CRI_CHU_SE_RESULT_SUCCESS',
      'CRI_CHU_SE_COURSE_RESULT_CLEAR',
      'CRI_CHU_SE_LVRS_CLEAR',
    ],
    ArcadeVoiceKind.trackFail: [
      'CRI_CHU_SE_RESULT_FAILED',
      'CRI_CHU_SE_COURSE_RESULT_FAIL',
      'CRI_CHU_SE_LVRS_FAILED',
    ],
    ArcadeVoiceKind.newRecord: [
      'CRI_CHU_SE_RESULT_RANK_UP',
      'CRI_CHU_SE_MAP_CONGRATULATIONS',
      'CRI_CHU_SE_RESULT_BONUS',
    ],
  };

  /// Canonical primary `chu.h` macro name per [SfxKind].
  static const Map<SfxKind, String> macroNamesByKind = {
    SfxKind.tap: 'CRI_CHU_SE_TOUCH_ANSWER',
    SfxKind.exTap: 'CRI_CHU_SE_TOUCH_CHARA_LASER',
    SfxKind.flick: 'CRI_CHU_SE_TOUCH_FLICK_JUSTICE',
    SfxKind.air: 'CRI_CHU_SE_AIR_CUT_UP',
    SfxKind.airUp: 'CRI_CHU_SE_AIR_CUT_UP',
    SfxKind.airDown: 'CRI_CHU_SE_AIR_CUT_DOWN',
    SfxKind.airAction: 'CRI_CHU_SE_AIR_HOLD_JCRITICAL',
    SfxKind.slide: 'CRI_CHU_SE_TOUCH_SLIDE_JCRITICAL',
    SfxKind.hold: 'CRI_CHU_SE_TOUCH_HOLD_JCRITICAL',
    SfxKind.holdTick: 'CRI_CHU_SE_TOUCH_HOLD_LOOP',
    SfxKind.damage: 'CRI_CHU_SE_TOUCH_NONTAP_MISS',
    SfxKind.wheelTick: 'CRI_CHU_SE_SELECT_PANEL_CURSOR',
    SfxKind.genreSwitch: 'CRI_CHU_SE_SELECT_SORT_IN',
    SfxKind.diffSwitch: 'CRI_CHU_SE_SELECT_LEVEL_UP',
    SfxKind.confirm: 'CRI_CHU_SE_SYSTEM_ENTER',
    SfxKind.cancel: 'CRI_CHU_SE_SYSTEM_CANCEL',
    SfxKind.shutterClose: 'CRI_CHU_SE_SYSTEM_TRANSITION',
    SfxKind.shutterOpen: 'CRI_CHU_SE_SELECT_PANEL_START',
    SfxKind.cardScan: 'CRI_CHU_SE_ADV_AIME',
    SfxKind.rankStamp: 'CRI_CHU_SE_RESULT_RANK_S',
    SfxKind.ratingUp: 'CRI_CHU_SE_RESULT_RATING_UP',
  };

  /// Transcoded WAV cache filenames inside the local audio cache directory.
  static const Map<SfxKind, String> cacheFileNamesByKind = {
    SfxKind.tap: 'sfx_tap.wav',
    SfxKind.exTap: 'sfx_extap.wav',
    SfxKind.flick: 'sfx_flick.wav',
    SfxKind.air: 'sfx_air.wav',
    SfxKind.airUp: 'sfx_air_up.wav',
    SfxKind.airDown: 'sfx_air_down.wav',
    SfxKind.airAction: 'sfx_air_action.wav',
    SfxKind.slide: 'sfx_slide.wav',
    SfxKind.hold: 'sfx_hold.wav',
    SfxKind.holdTick: 'sfx_hold_tick.wav',
    SfxKind.damage: 'sfx_damage.wav',
    SfxKind.wheelTick: 'sfx_wheel_tick.wav',
    SfxKind.genreSwitch: 'sfx_genre_switch.wav',
    SfxKind.diffSwitch: 'sfx_diff_switch.wav',
    SfxKind.confirm: 'sfx_confirm.wav',
    SfxKind.cancel: 'sfx_cancel.wav',
    SfxKind.shutterClose: 'sfx_shutter_close.wav',
    SfxKind.shutterOpen: 'sfx_shutter_open.wav',
    SfxKind.cardScan: 'sfx_card_scan.wav',
    SfxKind.rankStamp: 'sfx_rank_stamp.wav',
    SfxKind.ratingUp: 'sfx_rating_up.wav',
  };

  /// Transcoded WAV cache filenames for [ArcadeBgmKind].
  static const Map<ArcadeBgmKind, String> bgmCacheFileNamesByKind = {
    ArcadeBgmKind.titleAttract: 'bgm_title_attract.wav',
    ArcadeBgmKind.songSelect: 'bgm_song_select.wav',
    ArcadeBgmKind.resultClear: 'bgm_result_clear.wav',
    ArcadeBgmKind.resultFail: 'bgm_result_fail.wav',
  };

  /// Transcoded WAV cache filenames for [ArcadeVoiceKind].
  static const Map<ArcadeVoiceKind, String> voiceCacheFileNamesByKind = {
    ArcadeVoiceKind.titleCall: 'voice_title_call.wav',
    ArcadeVoiceKind.songStart: 'voice_song_start.wav',
    ArcadeVoiceKind.fullCombo: 'voice_full_combo.wav',
    ArcadeVoiceKind.allJustice: 'voice_all_justice.wav',
    ArcadeVoiceKind.trackClear: 'voice_track_clear.wav',
    ArcadeVoiceKind.trackFail: 'voice_track_fail.wav',
    ArcadeVoiceKind.newRecord: 'voice_new_record.wav',
  };

  /// Ordered gameplay hit SFX kinds eligible for native cue loading.
  static const List<SfxKind> gameplaySfxKinds = [
    SfxKind.tap,
    SfxKind.exTap,
    SfxKind.flick,
    SfxKind.air,
    SfxKind.airUp,
    SfxKind.airDown,
    SfxKind.airAction,
    SfxKind.slide,
    SfxKind.hold,
    SfxKind.holdTick,
    SfxKind.damage,
  ];

  /// Ordered UI & transition SFX kinds eligible for native cue loading.
  static const List<SfxKind> uiSfxKinds = [
    SfxKind.wheelTick,
    SfxKind.genreSwitch,
    SfxKind.diffSwitch,
    SfxKind.confirm,
    SfxKind.cancel,
    SfxKind.shutterClose,
    SfxKind.shutterOpen,
    SfxKind.cardScan,
    SfxKind.rankStamp,
    SfxKind.ratingUp,
  ];

  /// All gameplay + UI SFX kinds mapped to `chu.h` / `extracted_audio_kit/`.
  static const List<SfxKind> allNativeSfxKinds = [
    ...gameplaySfxKinds,
    ...uiSfxKinds,
  ];

  /// Non-silent [ArcadeBgmKind] channels backed by audio tracks.
  static const List<ArcadeBgmKind> playableBgmKinds = [
    ArcadeBgmKind.titleAttract,
    ArcadeBgmKind.songSelect,
    ArcadeBgmKind.resultClear,
    ArcadeBgmKind.resultFail,
  ];

  static const Set<String> _supportedAudioExtensions = {
    '.wav',
    '.ogg',
    '.mp3',
    '.flac',
    '.m4a',
  };

  static final RegExp _definePattern = RegExp(
    r'^\s*#define\s+(CRI_CHU_[A-Za-z0-9_]+)\s+\(?\s*(\d+)\s*\)?',
    multiLine: true,
  );

  static final RegExp _previewMusicIdPattern = RegExp(
    r'(?:preview|music|cuefile|cue)[_\-]?0*(\d{1,6})',
    caseSensitive: false,
  );

  final Map<SfxKind, int> _cueIds;
  final Map<ArcadeBgmKind, int> _bgmCueIds;
  final Map<ArcadeVoiceKind, int> _voiceCueIds;

  /// All parsed `CRI_CHU_*` macros from `chu.h` (empty when using defaults only).
  final Map<String, int> allMacroCueIds;

  /// Creates a resolver using only the built-in cue ID table.
  factory ChuSfxResolver.defaults() => ChuSfxResolver();

  /// Encodes a non-negative `chu.h` cue index into the strictly negative
  /// `chuni_core` FFI cue ID (`-(chuCueId + 1)`), guaranteeing it can never
  /// collide with positive song BGM cue IDs (`>= 0`).
  static int encodeNativeSfxCueId(int chuCueId) {
    final nonNegative = chuCueId < 0 ? (-chuCueId - 1) : chuCueId;
    return -(nonNegative + 1);
  }

  /// Parses plaintext C header content (`data/sound/chu.h`) for SFX, BGM, and
  /// Voice cue macro IDs, falling back to built-in defaults for missing entries.
  factory ChuSfxResolver.fromHeaderContent(String content) {
    final macros = <String, int>{};
    for (final match in _definePattern.allMatches(content)) {
      final name = match.group(1);
      final idStr = match.group(2);
      if (name != null && idStr != null) {
        final id = int.tryParse(idStr);
        if (id != null) {
          macros[name] = id;
        }
      }
    }

    final resolvedSfx = <SfxKind, int>{...defaultCueIds};
    for (final entry in macroCandidatesByKind.entries) {
      for (final candidateName in entry.value) {
        final parsedId = macros[candidateName];
        if (parsedId != null) {
          resolvedSfx[entry.key] = parsedId;
          break;
        }
      }
    }

    final resolvedBgm = <ArcadeBgmKind, int>{...defaultBgmCueIds};
    for (final entry in bgmMacroCandidatesByKind.entries) {
      for (final candidateName in entry.value) {
        final parsedId = macros[candidateName];
        if (parsedId != null) {
          resolvedBgm[entry.key] = parsedId;
          break;
        }
      }
    }

    final resolvedVoices = <ArcadeVoiceKind, int>{...defaultVoiceCueIds};
    for (final entry in voiceMacroCandidatesByKind.entries) {
      for (final candidateName in entry.value) {
        final parsedId = macros[candidateName];
        if (parsedId != null) {
          resolvedVoices[entry.key] = parsedId;
          break;
        }
      }
    }

    return ChuSfxResolver(
      cueIds: resolvedSfx,
      bgmCueIds: resolvedBgm,
      voiceCueIds: resolvedVoices,
      allMacroCueIds: macros,
    );
  }

  /// Loads and parses a plaintext `chu.h` file from disk, gracefully falling
  /// back to [ChuSfxResolver.defaults] if the file does not exist or cannot be read.
  static Future<ChuSfxResolver> fromHeaderFile(String filePath) async {
    if (filePath.isEmpty) return ChuSfxResolver.defaults();
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        return ChuSfxResolver.defaults();
      }
      final content = await file.readAsString();
      return ChuSfxResolver.fromHeaderContent(content);
    } catch (_) {
      return ChuSfxResolver.defaults();
    }
  }

  /// Returns the raw non-negative `chu.h` cue ID for [kind], or `null` for
  /// procedural-only tones (e.g. metronome).
  int? cueIdFor(SfxKind kind) => _cueIds[kind];

  /// Returns the strictly negative M3 native FFI cue ID (`-(chuCueId + 1) < 0`)
  /// for [kind], or `null` for procedural-only tones.
  int? nativeSfxCueIdFor(SfxKind kind) {
    final raw = _cueIds[kind];
    if (raw == null) return null;
    return encodeNativeSfxCueId(raw);
  }

  /// Returns the expected cache filename (e.g. `sfx_tap.wav`) for [kind].
  String? cacheFileNameFor(SfxKind kind) => cacheFileNamesByKind[kind];

  /// Returns the raw non-negative `chu.h` cue ID for [kind], or `null` for
  /// [ArcadeBgmKind.testMenuSilent].
  int? bgmCueIdFor(ArcadeBgmKind kind) {
    if (kind == ArcadeBgmKind.testMenuSilent) return null;
    return _bgmCueIds[kind];
  }

  /// Returns the strictly negative M3 native FFI cue ID (`-(chuCueId + 1) < 0`)
  /// for [kind] inside `chu.awb`, or `null` for [ArcadeBgmKind.testMenuSilent].
  int? nativeBgmCueIdFor(ArcadeBgmKind kind) {
    final raw = bgmCueIdFor(kind);
    if (raw == null) return null;
    return encodeNativeSfxCueId(raw);
  }

  /// Returns the expected cache filename (e.g. `bgm_song_select.wav`) for [kind].
  String? bgmCacheFileNameFor(ArcadeBgmKind kind) =>
      bgmCacheFileNamesByKind[kind];

  /// Returns the raw non-negative `chu.h` cue ID for [kind].
  int? voiceCueIdFor(ArcadeVoiceKind kind) => _voiceCueIds[kind];

  /// Returns the strictly negative M3 native FFI cue ID (`-(chuCueId + 1) < 0`)
  /// for [kind] inside `chu.awb`.
  int? nativeVoiceCueIdFor(ArcadeVoiceKind kind) {
    final raw = _voiceCueIds[kind];
    if (raw == null) return null;
    return encodeNativeSfxCueId(raw);
  }

  /// Returns the expected cache filename (e.g. `voice_full_combo.wav`) for [kind].
  String? voiceCacheFileNameFor(ArcadeVoiceKind kind) =>
      voiceCacheFileNamesByKind[kind];

  /// Returns an unmodifiable snapshot of the resolved positive `chu.h` SFX cue map.
  Map<SfxKind, int> get cueIdMap => _cueIds;

  /// Returns an unmodifiable snapshot of the resolved positive `chu.h` BGM cue map.
  Map<ArcadeBgmKind, int> get bgmCueIdMap => _bgmCueIds;

  /// Returns an unmodifiable snapshot of the resolved positive `chu.h` voice cue map.
  Map<ArcadeVoiceKind, int> get voiceCueIdMap => _voiceCueIds;

  /// Scans an external `extracted_audio_kit/` directory (e.g.
  /// `E:/ChuniPort/dist/extracted_audio_kit/`) for `.wav`/`.ogg`/`.mp3` files
  /// matching enum names, `chu.h` macro names, numeric cue IDs, or optional
  /// JSON manifests (`audio_kit_manifest.json` / `audio_manifest.json` / `manifest.json`).
  ///
  /// Mismatched entry/finish system voices are excluded by default
  /// ([includeVoices] = `false`) so only verified real game SFX, BGM, and song
  /// previews are automatically bound.
  Future<ExtractedAudioKitIndex> scanExtractedAudioKit(
    String kitDir, {
    int maxDepth = 4,
    bool includeVoices = false,
  }) async {
    if (kitDir.isEmpty) {
      return ExtractedAudioKitIndex.empty(kitDir);
    }

    final root = Directory(kitDir);
    if (!await root.exists()) {
      return ExtractedAudioKitIndex.empty(kitDir);
    }

    final sfxPaths = <SfxKind, String>{};
    final bgmPaths = <ArcadeBgmKind, String>{};
    final voicePaths = <ArcadeVoiceKind, String>{};
    final songPreviewPaths = <int, String>{};
    final slotPaths = <String, String>{};
    final pathToNativeCueId = <String, int>{};
    String? manifestPath;

    // 1. Parse optional manifest JSON first (highest priority, supports both
    //    schema_version 2 `slots` array and map-style manifests).
    for (final name in const [
      'audio_kit_manifest.json',
      'audio_manifest.json',
      'manifest.json',
    ]) {
      final candidate = File(p.join(kitDir, name));
      if (await candidate.exists()) {
        manifestPath = candidate.path;
        try {
          final raw = jsonDecode(await candidate.readAsString());
          if (raw is Map<String, dynamic>) {
            await _ingestManifest(
              raw,
              kitDir: kitDir,
              sfxPaths: sfxPaths,
              bgmPaths: bgmPaths,
              voicePaths: voicePaths,
              songPreviewPaths: songPreviewPaths,
              slotPaths: slotPaths,
              pathToNativeCueId: pathToNativeCueId,
              includeVoices: includeVoices,
            );
          }
        } catch (_) {
          // Ignore malformed manifest and fall back to filename scanning.
        }
        break;
      }
    }

    // 2. Recursively collect audio files (bounded depth for speed).
    final audioFiles = <File>[];
    Future<void> walk(Directory dir, int depth) async {
      if (depth > maxDepth) return;
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is File) {
            final ext = p.extension(entity.path).toLowerCase();
            if (_supportedAudioExtensions.contains(ext)) {
              audioFiles.add(entity);
            }
          } else if (entity is Directory) {
            await walk(entity, depth + 1);
          }
        }
      } catch (_) {}
    }

    await walk(root, 0);

    // Prefer `.wav` over `.ogg` over `.mp3` when multiple formats share a stem.
    audioFiles.sort((a, b) {
      final pa = _extensionPriority(p.extension(a.path).toLowerCase());
      final pb = _extensionPriority(p.extension(b.path).toLowerCase());
      if (pa != pb) return pa.compareTo(pb);
      return a.path.compareTo(b.path);
    });

    // Build lookup tables of normalized keys -> enum kinds.
    final sfxKeyMap = _buildSfxAliasLookup();
    final bgmKeyMap = _buildBgmAliasLookup();
    final voiceKeyMap = _buildVoiceAliasLookup();

    for (final file in audioFiles) {
      final relPath = p.relative(file.path, from: kitDir).replaceAll('\\', '/');
      final lowerRel = relPath.toLowerCase();
      final stem = p.basenameWithoutExtension(file.path);
      slotPaths.putIfAbsent(stem.toLowerCase(), () => file.path);
      final tokens = _candidateTokensForStem(stem);

      // Detect directory hints to disambiguate numeric filenames (e.g. bgm/186.wav).
      final isInBgmDir = lowerRel.startsWith('bgm/') || lowerRel.contains('/bgm/');
      final isInVoiceDir =
          lowerRel.startsWith('voice/') ||
          lowerRel.contains('/voice/') ||
          lowerRel.startsWith('vo/') ||
          lowerRel.contains('/vo/');
      final isInPreviewDir =
          lowerRel.startsWith('preview/') ||
          lowerRel.contains('/preview/') ||
          lowerRel.startsWith('music/') ||
          lowerRel.contains('/music/');

      var matched = false;

      // Try BGM matching first when in bgm/ or prefixed with bgm_.
      if (isInBgmDir || stem.toLowerCase().startsWith('bgm')) {
        final bgmKind = _matchFromLookup(tokens, bgmKeyMap);
        if (bgmKind != null) {
          bgmPaths.putIfAbsent(bgmKind, () => file.path);
          matched = true;
        }
      }

      // Try Voice matching when in voice/ or prefixed with vo_/voice_.
      if (!matched &&
          (isInVoiceDir ||
              stem.toLowerCase().startsWith('voice') ||
              stem.toLowerCase().startsWith('vo_'))) {
        final voiceKind = _matchFromLookup(tokens, voiceKeyMap);
        if (voiceKind != null) {
          if (includeVoices) {
            voicePaths.putIfAbsent(voiceKind, () => file.path);
          }
          matched = true;
        }
      }

      // General matching across BGM, Voice, and SFX.
      if (!matched) {
        final bgmKind = _matchFromLookup(tokens, bgmKeyMap);
        if (bgmKind != null) {
          bgmPaths.putIfAbsent(bgmKind, () => file.path);
          matched = true;
        }
      }
      if (!matched) {
        final voiceKind = _matchFromLookup(tokens, voiceKeyMap);
        if (voiceKind != null) {
          if (includeVoices) {
            voicePaths.putIfAbsent(voiceKind, () => file.path);
          }
          matched = true;
        }
      }
      if (!matched) {
        final sfxKind = _matchFromLookup(tokens, sfxKeyMap);
        if (sfxKind != null) {
          sfxPaths.putIfAbsent(sfxKind, () => file.path);
          // Mirror `air` <-> `airUp` so either filename covers both cues.
          if (sfxKind == SfxKind.air) {
            sfxPaths.putIfAbsent(SfxKind.airUp, () => file.path);
          } else if (sfxKind == SfxKind.airUp) {
            sfxPaths.putIfAbsent(SfxKind.air, () => file.path);
          }
          matched = true;
        }
      }

      // Check song preview patterns (e.g. `preview_0003.wav`, `music0003.ogg`).
      if (!matched || isInPreviewDir) {
        final m = _previewMusicIdPattern.firstMatch(stem);
        if (m != null) {
          final id = int.tryParse(m.group(1)!);
          if (id != null && id > 0) {
            songPreviewPaths.putIfAbsent(id, () => file.path);
          }
        }
      }
    }

    // Apply deterministic authentic fallbacks across real game assets in the kit
    // so all 21 gameplay/UI SFX kinds + calibration metronome bind to real game
    // audio files (ZERO synthetic fallback) while preserving any explicit cue.
    final airPath = sfxPaths[SfxKind.air] ?? sfxPaths[SfxKind.airUp];
    if (airPath != null) {
      sfxPaths.putIfAbsent(SfxKind.air, () => airPath);
      sfxPaths.putIfAbsent(SfxKind.airUp, () => airPath);
      sfxPaths.putIfAbsent(SfxKind.airDown, () => airPath);
    }
    final airActionFallback = sfxPaths[SfxKind.exTap] ?? airPath;
    if (airActionFallback != null) {
      sfxPaths.putIfAbsent(SfxKind.airAction, () => airActionFallback);
    }
    final cardScanFallback =
        slotPaths['se_start'] ?? sfxPaths[SfxKind.confirm];
    if (cardScanFallback != null) {
      sfxPaths.putIfAbsent(SfxKind.cardScan, () => cardScanFallback);
    }
    final metronomeFallback = slotPaths['se_click'] ??
        sfxPaths[SfxKind.holdTick] ??
        sfxPaths[SfxKind.tap];
    if (metronomeFallback != null) {
      sfxPaths.putIfAbsent(SfxKind.metronome, () => metronomeFallback);
    }
    final metronomeAccentFallback =
        sfxPaths[SfxKind.tap] ?? metronomeFallback ?? sfxPaths[SfxKind.exTap];
    if (metronomeAccentFallback != null) {
      sfxPaths.putIfAbsent(
        SfxKind.metronomeAccent,
        () => metronomeAccentFallback,
      );
    }

    return ExtractedAudioKitIndex(
      kitDir: kitDir,
      kitDirectoryExists: true,
      totalAudioFilesScanned: audioFiles.length,
      sfxPaths: Map<SfxKind, String>.unmodifiable(sfxPaths),
      bgmPaths: Map<ArcadeBgmKind, String>.unmodifiable(bgmPaths),
      voicePaths: Map<ArcadeVoiceKind, String>.unmodifiable(voicePaths),
      songPreviewPaths: Map<int, String>.unmodifiable(songPreviewPaths),
      slotPaths: Map<String, String>.unmodifiable(slotPaths),
      pathToNativeCueId: Map<String, int>.unmodifiable(pathToNativeCueId),
      manifestPath: manifestPath,
    );
  }

  Future<void> _ingestManifest(
    Map<String, dynamic> raw, {
    required String kitDir,
    required Map<SfxKind, String> sfxPaths,
    required Map<ArcadeBgmKind, String> bgmPaths,
    required Map<ArcadeVoiceKind, String> voicePaths,
    required Map<int, String> songPreviewPaths,
    required Map<String, String> slotPaths,
    required Map<String, int> pathToNativeCueId,
    required bool includeVoices,
  }) async {
    Future<String?> resolveRel(dynamic val) async {
      if (val is! String || val.isEmpty) return null;
      final full = p.isAbsolute(val) ? val : p.join(kitDir, val);
      if (await File(full).exists()) return full;
      return null;
    }

    final sfxLookup = _buildSfxAliasLookup();
    final bgmLookup = _buildBgmAliasLookup();
    final voiceLookup = _buildVoiceAliasLookup();

    // Schema v2 (`audio_kit_manifest.json` from Account 1): `slots` list.
    final slotsList = raw['slots'];
    if (slotsList is List) {
      for (final item in slotsList) {
        if (item is! Map) continue;
        final slotName = (item['slot'] ?? '').toString().trim();
        if (slotName.isEmpty) continue;
        final category = (item['category'] ?? '').toString().toLowerCase();
        final chuDefine = (item['chu_h_define'] ?? '').toString();

        // Prefer kit-local relative paths first (WAV -> OGG) so Android/OGG-only
        // .chupack kits stay self-contained even when manifest carries absolute
        // desktop build paths, then fall back to explicit paths.
        final path = await resolveRel(item['wav_rel_path']) ??
            await resolveRel(item['ogg_rel_path']) ??
            await resolveRel(item['wav_path']) ??
            await resolveRel(item['ogg_path']) ??
            await resolveRel(item['path']);
        if (path == null) continue;

        final lowerSlot = slotName.toLowerCase();
        slotPaths[lowerSlot] = path;

        final rawNegCueId = item['neg_cue_id'];
        final rawCueId = item['cue_id'];
        if (rawNegCueId is num && rawNegCueId.toInt() < 0) {
          pathToNativeCueId[path] = rawNegCueId.toInt();
        } else if (rawCueId is num && rawCueId.toInt() >= 0) {
          pathToNativeCueId[path] = encodeNativeSfxCueId(rawCueId.toInt());
        }

        // Explicit semantic bindings for Account 1's 38-slot authentic kit.
        final bound = _bindKnownV2Slot(
          lowerSlot,
          path,
          sfxPaths: sfxPaths,
          bgmPaths: bgmPaths,
          voicePaths: voicePaths,
          includeVoices: includeVoices,
        );
        if (bound) continue;

        final tokens = <String>[
          ..._candidateTokensForStem(slotName),
          if (chuDefine.isNotEmpty) ..._candidateTokensForStem(chuDefine),
        ];

        if (category == 'bgm') {
          final kind = _matchFromLookup(tokens, bgmLookup);
          if (kind != null && kind != ArcadeBgmKind.testMenuSilent) {
            bgmPaths.putIfAbsent(kind, () => path);
          }
        } else if (category == 'voice') {
          if (includeVoices) {
            final kind = _matchFromLookup(tokens, voiceLookup);
            if (kind != null) {
              voicePaths.putIfAbsent(kind, () => path);
            }
          }
        } else {
          final kind = _matchFromLookup(tokens, sfxLookup);
          if (kind != null) {
            sfxPaths.putIfAbsent(kind, () => path);
            if (kind == SfxKind.air) {
              sfxPaths.putIfAbsent(SfxKind.airUp, () => path);
            } else if (kind == SfxKind.airUp) {
              sfxPaths.putIfAbsent(SfxKind.air, () => path);
            }
          }
        }
      }
    }

    final sfxSection = raw['sfx'];
    if (sfxSection is Map) {
      for (final entry in sfxSection.entries) {
        final path = await resolveRel(entry.value);
        if (path == null) continue;
        final kind = _matchFromLookup(
          _candidateTokensForStem(entry.key.toString()),
          sfxLookup,
        );
        if (kind != null) {
          sfxPaths[kind] = path;
        }
      }
    }

    final bgmSection = raw['bgm'];
    if (bgmSection is Map) {
      for (final entry in bgmSection.entries) {
        final path = await resolveRel(entry.value);
        if (path == null) continue;
        final kind = _matchFromLookup(
          _candidateTokensForStem(entry.key.toString()),
          bgmLookup,
        );
        if (kind != null && kind != ArcadeBgmKind.testMenuSilent) {
          bgmPaths[kind] = path;
        }
      }
    }

    final voiceSection = raw['voice'] ?? raw['voices'];
    if (includeVoices && voiceSection is Map) {
      for (final entry in voiceSection.entries) {
        final path = await resolveRel(entry.value);
        if (path == null) continue;
        final kind = _matchFromLookup(
          _candidateTokensForStem(entry.key.toString()),
          voiceLookup,
        );
        if (kind != null) {
          voicePaths[kind] = path;
        }
      }
    }

    final previewSection = raw['previews'] ?? raw['preview'];
    if (previewSection is Map) {
      for (final entry in previewSection.entries) {
        final path = await resolveRel(entry.value);
        if (path == null) continue;
        final id = int.tryParse(entry.key.toString().replaceAll(RegExp(r'[^0-9]'), ''));
        if (id != null && id > 0) {
          songPreviewPaths[id] = path;
        }
      }
    }
  }

  /// Explicit deterministic bindings for Account 1's v2 `extracted_audio_kit`
  /// semantic slot names so every BGM, UI SFX, and Gameplay SFX cue binds to
  /// its optimal authentic recording without ambiguity.
  ///
  /// Mismatched entry/song-finish voice slots are intentionally skipped unless
  /// [includeVoices] is `true`.
  static bool _bindKnownV2Slot(
    String lowerSlot,
    String path, {
    required Map<SfxKind, String> sfxPaths,
    required Map<ArcadeBgmKind, String> bgmPaths,
    required Map<ArcadeVoiceKind, String> voicePaths,
    bool includeVoices = false,
  }) {
    switch (lowerSlot) {
      // System BGM channels
      case 'bgm_advertise':
        bgmPaths[ArcadeBgmKind.titleAttract] = path;
        return true;
      case 'bgm_title':
        bgmPaths.putIfAbsent(ArcadeBgmKind.titleAttract, () => path);
        return true;
      case 'bgm_select_loop':
        bgmPaths[ArcadeBgmKind.songSelect] = path;
        return true;
      case 'bgm_select_loop_nomelody':
        bgmPaths[ArcadeBgmKind.resultFail] = path;
        return true;
      case 'bgm_result':
        bgmPaths[ArcadeBgmKind.resultClear] = path;
        return true;
      case 'bgm_total_result':
        bgmPaths.putIfAbsent(ArcadeBgmKind.resultClear, () => path);
        return true;

      // Gameplay hit SFX
      case 'se_tap':
        sfxPaths[SfxKind.tap] = path;
        sfxPaths.putIfAbsent(SfxKind.metronomeAccent, () => path);
        return true;
      case 'se_extap':
        sfxPaths[SfxKind.exTap] = path;
        return true;
      case 'se_flick':
        sfxPaths[SfxKind.flick] = path;
        return true;
      case 'se_air':
        sfxPaths[SfxKind.air] = path;
        sfxPaths[SfxKind.airUp] = path;
        return true;
      case 'se_air_down':
        sfxPaths[SfxKind.airDown] = path;
        return true;
      case 'se_air_action':
        sfxPaths[SfxKind.airAction] = path;
        return true;
      case 'se_slide':
        sfxPaths[SfxKind.slide] = path;
        return true;
      case 'se_hold':
        sfxPaths[SfxKind.hold] = path;
        return true;
      case 'se_click':
        sfxPaths[SfxKind.holdTick] = path;
        sfxPaths[SfxKind.metronome] = path;
        return true;
      case 'se_damage':
        sfxPaths[SfxKind.damage] = path;
        return true;

      // UI & transition SFX
      case 'se_scroll':
        sfxPaths[SfxKind.wheelTick] = path;
        return true;
      case 'se_cursor':
        sfxPaths[SfxKind.genreSwitch] = path;
        sfxPaths.putIfAbsent(SfxKind.wheelTick, () => path);
        return true;
      case 'se_diff_change':
        sfxPaths[SfxKind.diffSwitch] = path;
        return true;
      case 'se_confirm':
        sfxPaths[SfxKind.confirm] = path;
        return true;
      case 'se_cancel':
        sfxPaths[SfxKind.cancel] = path;
        return true;
      case 'se_gate_close':
        sfxPaths[SfxKind.shutterClose] = path;
        return true;
      case 'se_transition':
        sfxPaths.putIfAbsent(SfxKind.shutterClose, () => path);
        return true;
      case 'se_gate_open':
        sfxPaths[SfxKind.shutterOpen] = path;
        return true;
      case 'se_card_scan':
      case 'se_aime':
        sfxPaths[SfxKind.cardScan] = path;
        return true;
      case 'se_start':
        // Preserved in `slotPaths['se_start']` and used as the authentic fallback
        // for `SfxKind.cardScan` in the post-pass if no dedicated `se_card_scan` exists.
        return true;
      case 'se_result_fanfare':
        sfxPaths[SfxKind.rankStamp] = path;
        return true;
      case 'se_result_rank_up':
        sfxPaths[SfxKind.ratingUp] = path;
        return true;

      // System Voices (mismatched entry & song-finish voices disabled by default)
      case 'voice_title_call':
        if (includeVoices) voicePaths[ArcadeVoiceKind.titleCall] = path;
        return true;
      case 'voice_countdown_go':
        if (includeVoices) voicePaths[ArcadeVoiceKind.songStart] = path;
        return true;
      case 'voice_full_combo':
        if (includeVoices) voicePaths[ArcadeVoiceKind.fullCombo] = path;
        return true;
      case 'voice_all_justice':
        if (includeVoices) voicePaths[ArcadeVoiceKind.allJustice] = path;
        return true;
      case 'voice_clear':
        if (includeVoices) voicePaths[ArcadeVoiceKind.trackClear] = path;
        return true;
      case 'voice_new_record':
        if (includeVoices) voicePaths[ArcadeVoiceKind.newRecord] = path;
        return true;
      case 'voice_countdown_3':
      case 'voice_countdown_2':
      case 'voice_countdown_1':
      case 'voice_see_you':
        return true;

      default:
        return false;
    }
  }

  Map<String, SfxKind> _buildSfxAliasLookup() {
    final map = <String, SfxKind>{};
    void add(SfxKind kind, Iterable<String> aliases) {
      for (final a in aliases) {
        map.putIfAbsent(_normalizeKey(a), () => kind);
      }
    }

    for (final kind in allNativeSfxKinds) {
      add(kind, [
        kind.name,
        _camelToSnake(kind.name),
        'sfx_${kind.name}',
        'sfx_${_camelToSnake(kind.name)}',
      ]);
      final cacheFile = cacheFileNamesByKind[kind];
      if (cacheFile != null) {
        add(kind, [p.basenameWithoutExtension(cacheFile)]);
      }
      final candidates = macroCandidatesByKind[kind] ?? const [];
      for (final macro in candidates) {
        add(kind, [
          macro,
          macro.replaceFirst('CRI_CHU_', ''),
          macro.replaceFirst('CRI_CHU_SE_', ''),
        ]);
      }
      final id = _cueIds[kind];
      if (id != null) {
        add(kind, [
          '$id',
          id.toString().padLeft(4, '0'),
          'cue_$id',
          'cue${id.toString().padLeft(4, '0')}',
          'sfx_$id',
        ]);
      }
    }

    // Common human-readable aliases for UI/transition audio kits (including v2 extracted_audio_kit).
    add(SfxKind.holdTick, ['se_click', 'click', 'hold_loop']);
    add(SfxKind.wheelTick, ['wheel', 'scroll', 'se_scroll', 'select_cursor', 'songwheel_tick']);
    add(SfxKind.genreSwitch, ['genre', 'category', 'folder_switch', 'sort_in', 'se_cursor', 'cursor']);
    add(SfxKind.diffSwitch, ['diff', 'difficulty', 'se_diff_change', 'diff_change', 'level_up', 'level_switch']);
    add(SfxKind.confirm, ['decide', 'enter', 'ok', 'select_ok', 'se_confirm']);
    add(SfxKind.cancel, ['back', 'return', 'select_cancel', 'se_cancel']);
    add(SfxKind.shutterClose, ['shutter_in', 'transition_close', 'door_close', 'se_gate_close', 'gate_close', 'se_transition', 'transition']);
    add(SfxKind.shutterOpen, ['shutter_out', 'transition_open', 'door_open', 'se_gate_open', 'gate_open']);
    add(SfxKind.cardScan, ['aime', 'aime_scan', 'felica', 'card_read']);
    add(SfxKind.rankStamp, ['rank', 'rank_slam', 'result_rank', 'se_result_fanfare', 'result_fanfare']);
    add(SfxKind.ratingUp, ['rating', 'rate_up', 'result_rating_up', 'se_result_rank_up', 'result_rank_up']);
    return map;
  }

  Map<String, ArcadeBgmKind> _buildBgmAliasLookup() {
    final map = <String, ArcadeBgmKind>{};
    void add(ArcadeBgmKind kind, Iterable<String> aliases) {
      for (final a in aliases) {
        map.putIfAbsent(_normalizeKey(a), () => kind);
      }
    }

    for (final kind in playableBgmKinds) {
      add(kind, [
        kind.name,
        _camelToSnake(kind.name),
        'bgm_${kind.name}',
        'bgm_${_camelToSnake(kind.name)}',
      ]);
      final cacheFile = bgmCacheFileNamesByKind[kind];
      if (cacheFile != null) {
        add(kind, [p.basenameWithoutExtension(cacheFile)]);
      }
      final candidates = bgmMacroCandidatesByKind[kind] ?? const [];
      for (final macro in candidates) {
        add(kind, [
          macro,
          macro.replaceFirst('CRI_CHU_', ''),
        ]);
      }
      final id = _bgmCueIds[kind];
      if (id != null) {
        add(kind, [
          '$id',
          id.toString().padLeft(4, '0'),
          'cue_$id',
          'bgm_$id',
        ]);
      }
    }

    add(ArcadeBgmKind.titleAttract, ['title', 'attract', 'bgm_title', 'bgm_advertise', 'advertise', 'bgm_adv', 'adv']);
    add(ArcadeBgmKind.songSelect, ['select', 'bgm_select', 'bgm_select_loop', 'select_loop', 'entry', 'bgm_entry', 'music_select']);
    add(ArcadeBgmKind.resultClear, ['result', 'bgm_result', 'bgm_total_result', 'total_result', 'clear', 'bgm_clear']);
    add(ArcadeBgmKind.resultFail, ['fail', 'failed', 'bgm_fail', 'result_failed', 'bgm_select_loop_nomelody', 'select_loop_nomelody']);
    return map;
  }

  Map<String, ArcadeVoiceKind> _buildVoiceAliasLookup() {
    final map = <String, ArcadeVoiceKind>{};
    void add(ArcadeVoiceKind kind, Iterable<String> aliases) {
      for (final a in aliases) {
        map.putIfAbsent(_normalizeKey(a), () => kind);
      }
    }

    for (final kind in ArcadeVoiceKind.values) {
      add(kind, [
        kind.name,
        _camelToSnake(kind.name),
        'voice_${kind.name}',
        'voice_${_camelToSnake(kind.name)}',
        'vo_${_camelToSnake(kind.name)}',
      ]);
      final cacheFile = voiceCacheFileNamesByKind[kind];
      if (cacheFile != null) {
        add(kind, [p.basenameWithoutExtension(cacheFile)]);
      }
      final candidates = voiceMacroCandidatesByKind[kind] ?? const [];
      for (final macro in candidates) {
        add(kind, [
          macro,
          macro.replaceFirst('CRI_CHU_', ''),
        ]);
      }
      final id = _voiceCueIds[kind];
      if (id != null) {
        add(kind, [
          '$id',
          id.toString().padLeft(4, '0'),
          'cue_$id',
          'voice_$id',
          'vo_$id',
        ]);
      }
    }

    add(ArcadeVoiceKind.titleCall, ['chunithm', 'title_voice', 'adv_title', 'voice_title_call']);
    add(ArcadeVoiceKind.songStart, ['ready', 'count_in', 'start_voice', 'music_start', 'voice_countdown_go', 'countdown_go']);
    add(ArcadeVoiceKind.fullCombo, ['fc', 'fullcombo', 'vo_fullcombo', 'voice_full_combo']);
    add(ArcadeVoiceKind.allJustice, ['aj', 'alljustice', 'perfect', 'vo_alljustice', 'voice_all_justice']);
    add(ArcadeVoiceKind.trackClear, ['clear', 'track_clear', 'stage_clear', 'voice_clear']);
    add(ArcadeVoiceKind.trackFail, ['fail', 'track_fail', 'stage_fail', 'failed']);
    add(ArcadeVoiceKind.newRecord, ['new_record', 'high_score', 'best_record', 'voice_new_record']);
    return map;
  }

  static T? _matchFromLookup<T>(List<String> tokens, Map<String, T> lookup) {
    for (final t in tokens) {
      final hit = lookup[t];
      if (hit != null) return hit;
    }
    return null;
  }

  static List<String> _candidateTokensForStem(String stem) {
    final norm = _normalizeKey(stem);
    final tokens = <String>[norm];
    for (final prefix in const ['crichu', 'chu', 'sfx', 'se', 'bgm', 'voice', 'vo']) {
      if (norm.startsWith(prefix) && norm.length > prefix.length + 1) {
        tokens.add(norm.substring(prefix.length));
      }
    }
    return tokens;
  }

  static String _normalizeKey(String raw) =>
      raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static String _camelToSnake(String input) =>
      input.replaceAllMapped(RegExp(r'([A-Z])'), (m) => '_${m.group(1)!.toLowerCase()}');

  static int _extensionPriority(String ext) {
    switch (ext) {
      case '.wav':
        return 0;
      case '.ogg':
        return 1;
      case '.mp3':
        return 2;
      case '.flac':
        return 3;
      default:
        return 4;
    }
  }

  /// Inspects a RIFF/WAVE buffer (tolerating optional metadata chunks like
  /// `JUNK` or `LIST`) and extracts format + exact PCM duration metrics.
  /// Returns `null` if the buffer is malformed or has zero audio data.
  static WavBufferMetrics? inspectWavBytes(Uint8List bytes) {
    if (bytes.length <= 44) return null;
    // Check "RIFF" and "WAVE" magic tags.
    if (bytes[0] != 0x52 ||
        bytes[1] != 0x49 ||
        bytes[2] != 0x46 ||
        bytes[3] != 0x46 ||
        bytes[8] != 0x57 ||
        bytes[9] != 0x41 ||
        bytes[10] != 0x56 ||
        bytes[11] != 0x45) {
      return null;
    }

    final bd = ByteData.sublistView(bytes);
    var offset = 12;
    int numChannels = 0;
    int sampleRate = 0;
    int bitsPerSample = 0;
    int dataSize = 0;
    var hasFmt = false;
    var hasData = false;

    while (offset + 8 <= bytes.length) {
      final tag = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final chunkSize = bd.getUint32(offset + 4, Endian.little);
      final dataStart = offset + 8;

      if (tag == 'fmt ' && chunkSize >= 16 && dataStart + 16 <= bytes.length) {
        numChannels = bd.getUint16(dataStart + 2, Endian.little);
        sampleRate = bd.getUint32(dataStart + 4, Endian.little);
        bitsPerSample = bd.getUint16(dataStart + 14, Endian.little);
        hasFmt = numChannels > 0 && sampleRate > 0 && bitsPerSample >= 8;
      } else if (tag == 'data' && chunkSize > 0) {
        final remaining = bytes.length - dataStart;
        if (remaining > 0) {
          dataSize = chunkSize <= remaining ? chunkSize : remaining;
          hasData = dataSize > 0;
        }
      }

      if (hasFmt && hasData) break;

      // Advance to next chunk (RIFF chunks are word-aligned to 2 bytes).
      final paddedSize = chunkSize + (chunkSize.isOdd ? 1 : 0);
      final nextOffset = dataStart + paddedSize;
      if (nextOffset <= offset) break;
      offset = nextOffset;
    }

    if (!hasFmt || !hasData) return null;
    final bytesPerSample = bitsPerSample ~/ 8;
    final byteRate = sampleRate * numChannels * bytesPerSample;
    if (byteRate <= 0) return null;

    final durationSec = dataSize / byteRate;
    if (durationSec <= 0.0 || !durationSec.isFinite) return null;

    return WavBufferMetrics(
      numChannels: numChannels,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      dataSize: dataSize,
      totalBytes: bytes.length,
      durationSec: durationSec,
    );
  }

  /// Validates that [bytes] is a structurally valid non-empty RIFF/WAVE file.
  static bool isValidWavBytes(Uint8List bytes) => inspectWavBytes(bytes) != null;

  /// Strictly validates that [bytes] is a short, clean gameplay/UI SFX WAV file:
  /// rejects empty/corrupt buffers AND any clip exceeding [maxDurationSec]
  /// (default 2.5 s) or [maxBytes] (default 600 KB) so a full-length BGM song
  /// can NEVER contaminate the low-latency SFX pool.
  static bool isValidSfxWavBytes(
    Uint8List bytes, {
    double maxDurationSec = defaultMaxSfxDurationSec,
    int maxBytes = defaultMaxSfxBytes,
  }) {
    if (bytes.length <= 44 || bytes.length > maxBytes) return false;
    final metrics = inspectWavBytes(bytes);
    if (metrics == null) return false;
    return metrics.durationSec > 0.0 && metrics.durationSec <= maxDurationSec;
  }

  /// Validates a system voice WAV clip (allows up to [maxDurationSec] = 12 s
  /// and [maxBytes] = 4 MB, rejecting empty/corrupt files and full-length songs).
  static bool isValidVoiceWavBytes(
    Uint8List bytes, {
    double maxDurationSec = defaultMaxVoiceDurationSec,
    int maxBytes = defaultMaxVoiceBytes,
  }) {
    return isValidSfxWavBytes(
      bytes,
      maxDurationSec: maxDurationSec,
      maxBytes: maxBytes,
    );
  }

  /// Validates audio file bytes for `.wav`, `.ogg`, `.mp3`, `.flac`, or `.m4a`.
  /// For `.wav`, enforces strict RIFF header + duration bounds; for compressed
  /// formats, checks container magic header and byte-size cap.
  static bool isValidAudioBytesForPath(
    Uint8List bytes,
    String filePath, {
    double maxDurationSec = defaultMaxSfxDurationSec,
    int maxBytes = defaultMaxSfxBytes,
    bool enforceShortClipBounds = true,
  }) {
    if (bytes.length < 16) return false;
    if (enforceShortClipBounds && bytes.length > maxBytes) return false;
    final ext = p.extension(filePath).toLowerCase();
    if (ext == '.wav') {
      if (enforceShortClipBounds) {
        return isValidSfxWavBytes(
          bytes,
          maxDurationSec: maxDurationSec,
          maxBytes: maxBytes,
        );
      }
      return isValidWavBytes(bytes);
    }
    if (ext == '.ogg') {
      // "OggS"
      return bytes[0] == 0x4F &&
          bytes[1] == 0x67 &&
          bytes[2] == 0x67 &&
          bytes[3] == 0x53;
    }
    if (ext == '.mp3') {
      // "ID3" tag or MPEG frame sync 0xFF 0xE0..0xFF
      final isId3 = bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33;
      final isFrameSync = bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0;
      return isId3 || isFrameSync;
    }
    if (ext == '.flac') {
      // "fLaC"
      return bytes[0] == 0x66 &&
          bytes[1] == 0x4C &&
          bytes[2] == 0x61 &&
          bytes[3] == 0x43;
    }
    if (ext == '.m4a') {
      // ISO BMFF "ftyp" box at offset 4
      return bytes[4] == 0x66 &&
          bytes[5] == 0x74 &&
          bytes[6] == 0x79 &&
          bytes[7] == 0x70;
    }
    return false;
  }
}

/// Summary report returned by `ChuniAudioEngine.loadNativeSfxFromBridge`.
class NativeSfxLoadReport {
  const NativeSfxLoadReport({
    required this.loadedNativeKinds,
    required this.fallbackSynthKinds,
    required this.resolvedPaths,
    this.purgedContaminatedPaths = const [],
  });

  final Set<SfxKind> loadedNativeKinds;

  /// SFX kinds that could not be loaded from real game assets and therefore
  /// remain cleanly **SILENT** (zero synthetic/AI fallback audio).
  final Set<SfxKind> fallbackSynthKinds;
  final Map<SfxKind, String> resolvedPaths;

  /// Alias for [fallbackSynthKinds]: kinds with no real game audio file yet.
  Set<SfxKind> get missingKinds => fallbackSynthKinds;

  /// Disk cache paths that were automatically deleted because they were
  /// corrupted or contaminated by oversized (> 2.5 s / > 600 KB) audio.
  final List<String> purgedContaminatedPaths;

  bool get anyNativeLoaded => loadedNativeKinds.isNotEmpty;
  bool get allNativeLoaded => fallbackSynthKinds.isEmpty;
}

/// Comprehensive summary returned by `ChuniAudioEngine.discoverAudioKit`.
class AudioKitDiscoveryReport {
  const AudioKitDiscoveryReport({
    required this.extractedKitIndex,
    required this.loadedSfxKinds,
    required this.fallbackSfxKinds,
    required this.resolvedBgmPaths,
    required this.loadedVoiceKinds,
    required this.fallbackVoiceKinds,
    required this.discoveredPreviewCount,
    this.purgedContaminatedPaths = const [],
  });

  final ExtractedAudioKitIndex extractedKitIndex;
  final Set<SfxKind> loadedSfxKinds;
  final Set<SfxKind> fallbackSfxKinds;
  final Map<ArcadeBgmKind, String> resolvedBgmPaths;
  final Set<ArcadeVoiceKind> loadedVoiceKinds;
  final Set<ArcadeVoiceKind> fallbackVoiceKinds;
  final int discoveredPreviewCount;
  final List<String> purgedContaminatedPaths;

  bool get hasExtractedKit => extractedKitIndex.kitDirectoryExists;
  bool get anyAuthenticAssetsLoaded =>
      loadedSfxKinds.isNotEmpty ||
      resolvedBgmPaths.isNotEmpty ||
      loadedVoiceKinds.isNotEmpty ||
      discoveredPreviewCount > 0;
}
