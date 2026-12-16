import 'dart:math' as math;

enum Difficulty {
  basic(0, 'BAS', 'BASIC', 0xFF2ECC71),
  advanced(1, 'ADV', 'ADVANCED', 0xFFF39C12),
  expert(2, 'EXP', 'EXPERT', 0xFFE74C3C),
  master(3, 'MAS', 'MASTER', 0xFF9B59B6),
  ultima(4, 'ULT', 'ULTIMA', 0xFF1A1A2E),
  worldsEnd(5, 'WE', "WORLD'S END", 0xFF00D2FF);

  const Difficulty(this.diffIdx, this.shortLabel, this.displayName, this.colorValue);
  final int diffIdx;
  final String shortLabel;
  final String displayName;
  final int colorValue;

  static Difficulty fromIndex(int idx) {
    for (final d in values) {
      if (d.diffIdx == idx) return d;
    }
    return Difficulty.master;
  }
}

enum NoteType {
  tap,
  exTap,
  flick,
  hold,
  slide,
  slideCurve,
  airUp,
  airDown,
  airUpLeft,
  airUpRight,
  airDownLeft,
  airDownRight,
  airHold,
  airAction,
  damage,
}

enum JudgeKind {
  justiceCritical,
  justice,
  attack,
  miss,
}

enum AirDirection {
  none,
  up,
  down,
  upLeft,
  upRight,
  downLeft,
  downRight,
}

enum AirInputMode {
  topZone,
  sliderSwipeUp,
  usbHid,
}

/// Authentic CHUNITHM highway judge popup vertical depth (`判定位置: 地/下/中/上/天`).
enum JudgePosition {
  bottom('地', 'BOTTOM', 0.08, 0.92),
  low('下', 'LOW', 0.18, 1.05),
  center('中', 'CENTER', 0.30, 1.20),
  high('上', 'HIGH', 0.44, 1.38),
  top('天', 'TOP', 0.58, 1.56);

  const JudgePosition(
    this.labelZh,
    this.labelEn,
    this.zNorm,
    this.airHeightUnits,
  );

  final String labelZh;
  final String labelEn;
  final double zNorm;
  final double airHeightUnits;
}

/// Authentic CHUNITHM highway judge text filter (`判定表示`).
enum JudgeDisplayMode {
  all('全部', 'ALL'),
  justiceAndBelow('J以下', 'J & BELOW'),
  attackAndBelow('A以下', 'A & BELOW'),
  off('OFF', 'OFF');

  const JudgeDisplayMode(this.labelZh, this.labelEn);

  final String labelZh;
  final String labelEn;

  bool shouldDisplay(JudgeKind kind) {
    switch (this) {
      case JudgeDisplayMode.all:
        return true;
      case JudgeDisplayMode.justiceAndBelow:
        return kind != JudgeKind.justiceCritical;
      case JudgeDisplayMode.attackAndBelow:
        return kind == JudgeKind.attack || kind == JudgeKind.miss;
      case JudgeDisplayMode.off:
        return false;
    }
  }
}

/// Authentic CHUNITHM FAST / LATE timing indicator mode (`FAST/LATE表示`).
enum FastLateDisplayMode {
  off('OFF', 'OFF'),
  justiceAndBelow('J以下', 'J & BELOW'),
  all('含JC', 'ALL (INCL. JC)'),
  attackAndBelow('A以下', 'A & BELOW');

  const FastLateDisplayMode(this.labelZh, this.labelEn);

  final String labelZh;
  final String labelEn;

  /// Authentic CHUNITHM `[TAP.*]` center JHV deadband (`±1.0 F@60 = ±16.666667 ms`).
  static const double jhvTapDeadbandMs = 1000.0 / 60.0;

  /// Returns `true` when [kind] with timing error [deltaMs] should show a
  /// `FAST` (blue) or `LATE` (red) sprite.
  ///
  /// Matches `JudgeTiming.ini` `FAST_JHV / LATE_JHV`:
  /// - `JUSTICE CRITICAL`: only outside `±16.666667 ms` (`±1.0 F@60`)
  /// - `JUSTICE` / `ATTACK`: only when signed timing error `|deltaMs| > 1.0 ms`
  ///   (sustain ticks emit `deltaMs == 0.0` so they never flash FAST/LATE).
  bool shouldDisplayFor(JudgeKind kind, double deltaMs) {
    if (this == FastLateDisplayMode.off || kind == JudgeKind.miss) {
      return false;
    }
    if (kind == JudgeKind.justiceCritical) {
      if (deltaMs.abs() <= jhvTapDeadbandMs) return false;
    } else if (deltaMs.abs() <= 1.0) {
      return false;
    }
    switch (this) {
      case FastLateDisplayMode.off:
        return false;
      case FastLateDisplayMode.all:
        return true;
      case FastLateDisplayMode.justiceAndBelow:
        return kind == JudgeKind.justice || kind == JudgeKind.attack;
      case FastLateDisplayMode.attackAndBelow:
        return kind == JudgeKind.attack;
    }
  }
}

/// Authentic CHUNITHM center-lane field information (`フィールド情報`).
enum FieldInfoDisplayMode {
  combo('COMBO', 'COMBO'),
  scoreBorderSssPlus('SSS+减算', 'SSS+ BORDER'),
  scoreBorderSss('SSS减算', 'SSS BORDER'),
  judgeCount('判定数', 'JUDGE COUNT'),
  off('OFF', 'OFF');

  const FieldInfoDisplayMode(this.labelZh, this.labelEn);

  final String labelZh;
  final String labelEn;
}

enum PlayMode {
  freePlayAllSongs,
  careerProgression,
}

enum NetworkSyncMode {
  onlineCustomServer,
  offlineLocalOnly,
}

enum EngineBackendKind {
  nativeFfi,
  dartFallback,
}

class ChartFumenMeta {
  const ChartFumenMeta({
    required this.diffIdx,
    required this.enabled,
    required this.c2sRelPath,
    required this.level,
    required this.levelDecimal,
    this.notesDesigner = '',
    this.defaultBpm = 0,
  });

  final int diffIdx;
  final bool enabled;
  final String c2sRelPath;
  final int level;
  final int levelDecimal;
  final String notesDesigner;
  final double defaultBpm;

  Difficulty get difficulty => Difficulty.fromIndex(diffIdx);

  /// Exact decimal constant, e.g., level=14, levelDecimal=80 => 14.80, levelDecimal=5 => 14.05.
  /// In SEGA `Music.xml`, `<levelDecimal>` is always in hundredths (`0..99`).
  double get constant {
    if (level <= 0 && levelDecimal <= 0) return 0.0;
    return level + (levelDecimal / 100.0);
  }

  String get constantLabel => constant.toStringAsFixed(1);

  String get levelBadge {
    if (diffIdx == 5) return 'WE';
    if (level <= 0) return '?';
    final frac = constant - constant.floor();
    return frac >= 0.5 ? '$level+' : '$level';
  }

  Map<String, dynamic> toJson() => {
        'diffIdx': diffIdx,
        'enabled': enabled,
        'c2sRelPath': c2sRelPath,
        'level': level,
        'levelDecimal': levelDecimal,
        'notesDesigner': notesDesigner,
        'defaultBpm': defaultBpm,
      };

  factory ChartFumenMeta.fromJson(Map<String, dynamic> j) => ChartFumenMeta(
        diffIdx: (j['diffIdx'] ?? j['diff_idx'] ?? 0) as int,
        enabled: (j['enabled'] ?? true) as bool,
        c2sRelPath: (j['c2sRelPath'] ?? j['c2s_rel_path'] ?? j['file'] ?? '') as String,
        level: (j['level'] ?? 0) as int,
        levelDecimal: (j['levelDecimal'] ?? j['level_decimal'] ?? 0) as int,
        notesDesigner: (j['notesDesigner'] ?? j['notes_designer'] ?? '') as String,
        defaultBpm: ((j['defaultBpm'] ?? j['default_bpm'] ?? 0) as num).toDouble(),
      );
}

class SongEntry {
  const SongEntry({
    required this.musicId,
    required this.title,
    this.translatedTitle,
    this.sortName = '',
    required this.artist,
    required this.genre,
    this.translatedGenre,
    this.versionTag = 'v2_50',
    this.releaseDate = '',
    this.jacketRelPath = '',
    this.cueId = 0,
    this.enableUltima = false,
    this.isWorldsEnd = false,
    this.worldsEndTag = '',
    this.starDifficulty = 0,
    this.firstLock = false,
    required this.fumens,
    this.layerSource = 'A000',
  });

  final int musicId;
  final String title;
  final String? translatedTitle;
  final String sortName;
  final String artist;
  final String genre;
  final String? translatedGenre;
  final String versionTag;
  final String releaseDate;
  final String jacketRelPath;
  final int cueId;
  final bool enableUltima;
  final bool isWorldsEnd;
  final String worldsEndTag;
  final int starDifficulty;
  final bool firstLock;
  final Map<int, ChartFumenMeta> fumens;
  final String layerSource;

  ChartFumenMeta? fumenFor(int diffIdx) => fumens[diffIdx];

  double get maxConstant {
    double best = 0.0;
    for (final f in fumens.values) {
      if (f.enabled && f.constant > best) best = f.constant;
    }
    return best;
  }

  SongEntry copyWith({
    String? translatedTitle,
    String? translatedGenre,
  }) =>
      SongEntry(
        musicId: musicId,
        title: title,
        translatedTitle: translatedTitle ?? this.translatedTitle,
        sortName: sortName,
        artist: artist,
        genre: genre,
        translatedGenre: translatedGenre ?? this.translatedGenre,
        versionTag: versionTag,
        releaseDate: releaseDate,
        jacketRelPath: jacketRelPath,
        cueId: cueId,
        enableUltima: enableUltima,
        isWorldsEnd: isWorldsEnd,
        worldsEndTag: worldsEndTag,
        starDifficulty: starDifficulty,
        firstLock: firstLock,
        fumens: fumens,
        layerSource: layerSource,
      );

  Map<String, dynamic> toJson() => {
        'musicId': musicId,
        'title': title,
        'translatedTitle': translatedTitle,
        'sortName': sortName,
        'artist': artist,
        'genre': genre,
        'translatedGenre': translatedGenre,
        'versionTag': versionTag,
        'releaseDate': releaseDate,
        'jacketRelPath': jacketRelPath,
        'cueId': cueId,
        'enableUltima': enableUltima,
        'isWorldsEnd': isWorldsEnd,
        'worldsEndTag': worldsEndTag,
        'starDifficulty': starDifficulty,
        'firstLock': firstLock,
        'layerSource': layerSource,
        'fumens': fumens.map((k, v) => MapEntry(k.toString(), v.toJson())),
      };

  factory SongEntry.fromJson(Map<String, dynamic> j) {
    final fMap = <int, ChartFumenMeta>{};
    final rawFumens = j['fumens'];
    if (rawFumens is Map) {
      rawFumens.forEach((k, v) {
        if (v is Map<String, dynamic>) {
          final meta = ChartFumenMeta.fromJson(v);
          fMap[int.tryParse(k.toString()) ?? meta.diffIdx] = meta;
        }
      });
    } else if (rawFumens is List) {
      for (final item in rawFumens) {
        if (item is Map<String, dynamic>) {
          final meta = ChartFumenMeta.fromJson(item);
          fMap[meta.diffIdx] = meta;
        }
      }
    }
    return SongEntry(
      musicId: (j['musicId'] ?? j['music_id'] ?? j['id'] ?? 0) as int,
      title: (j['title'] ?? j['name'] ?? '') as String,
      translatedTitle: (j['translatedTitle'] ?? j['translated_title']) as String?,
      sortName: (j['sortName'] ?? j['sort_name'] ?? '') as String,
      artist: (j['artist'] ?? '') as String,
      genre: (j['genre'] ?? 'ORIGINAL') as String,
      translatedGenre: (j['translatedGenre'] ?? j['translated_genre']) as String?,
      versionTag: (j['versionTag'] ?? j['version_tag'] ?? 'v2_50') as String,
      releaseDate: (j['releaseDate'] ?? j['release_date'] ?? '') as String,
      jacketRelPath: (j['jacketRelPath'] ?? j['jacket_rel_path'] ?? j['jacket'] ?? '') as String,
      cueId: (j['cueId'] ?? j['cue_id'] ?? 0) as int,
      enableUltima: (j['enableUltima'] ?? j['enable_ultima'] ?? false) as bool,
      isWorldsEnd: (j['isWorldsEnd'] ?? j['is_worlds_end'] ?? false) as bool,
      worldsEndTag: (j['worldsEndTag'] ?? j['worlds_end_tag'] ?? '') as String,
      starDifficulty: (j['starDifficulty'] ?? j['star_difficulty'] ?? 0) as int,
      firstLock: (j['firstLock'] ?? j['first_lock'] ?? false) as bool,
      fumens: fMap,
      layerSource: (j['layerSource'] ?? j['layer_source'] ?? 'A000') as String,
    );
  }
}

class VfsLayerInfo {
  const VfsLayerInfo({
    required this.id,
    required this.path,
    required this.kind,
    required this.versionString,
    required this.songCount,
    required this.priority,
  });

  final String id;
  final String path;
  final String kind;
  final String versionString;
  final int songCount;
  final int priority;

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'kind': kind,
        'versionString': versionString,
        'songCount': songCount,
        'priority': priority,
      };

  factory VfsLayerInfo.fromJson(Map<String, dynamic> j) => VfsLayerInfo(
        id: (j['id'] ?? 'A000') as String,
        path: (j['path'] ?? '') as String,
        kind: (j['kind'] ?? 'baseA000') as String,
        versionString: (j['versionString'] ?? j['version'] ?? '2.50.0') as String,
        songCount: (j['songCount'] ?? j['song_count'] ?? 0) as int,
        priority: (j['priority'] ?? 0) as int,
      );
}

class VfsVersionInfo {
  const VfsVersionInfo({
    required this.gameName,
    required this.verMajor,
    required this.verMinor,
    required this.verRelease,
    required this.totalSongs,
    required this.engineBackend,
    required this.loadedNativeSymbols,
    required this.layers,
  });

  final String gameName;
  final int verMajor;
  final int verMinor;
  final int verRelease;
  final int totalSongs;
  final EngineBackendKind engineBackend;
  final List<String> loadedNativeSymbols;
  final List<VfsLayerInfo> layers;

  String get versionDisplay => '$gameName v$verMajor.${verMinor.toString().padLeft(2, '0')}.$verRelease';

  Map<String, dynamic> toJson() => {
        'gameName': gameName,
        'verMajor': verMajor,
        'verMinor': verMinor,
        'verRelease': verRelease,
        'totalSongs': totalSongs,
        'engineBackend': engineBackend.name,
        'loadedNativeSymbols': loadedNativeSymbols,
        'layers': layers.map((e) => e.toJson()).toList(),
      };
}

class BpmEvent {
  const BpmEvent({
    required this.measure,
    required this.tick,
    required this.timeMs,
    required this.bpm,
  });

  final int measure;
  final int tick;
  final double timeMs;
  final double bpm;

  Map<String, dynamic> toJson() => {
        'measure': measure,
        'tick': tick,
        'timeMs': timeMs,
        'bpm': bpm,
      };

  factory BpmEvent.fromJson(Map<String, dynamic> j) => BpmEvent(
        measure: (j['measure'] ?? 0) as int,
        tick: (j['tick'] ?? 0) as int,
        timeMs: ((j['timeMs'] ?? j['time_ms'] ?? 0) as num).toDouble(),
        bpm: ((j['bpm'] ?? 120) as num).toDouble(),
      );
}

class SpeedEvent {
  const SpeedEvent({
    required this.timeMs,
    required this.durationMs,
    required this.speedMultiplier,
    this.hiSpeedGroup = 0,
  });

  final double timeMs;
  final double durationMs;
  final double speedMultiplier;
  final int hiSpeedGroup;

  Map<String, dynamic> toJson() => {
        'timeMs': timeMs,
        'durationMs': durationMs,
        'speedMultiplier': speedMultiplier,
        'hiSpeedGroup': hiSpeedGroup,
      };

  factory SpeedEvent.fromJson(Map<String, dynamic> j) => SpeedEvent(
        timeMs: ((j['timeMs'] ?? j['time_ms'] ?? 0) as num).toDouble(),
        durationMs: ((j['durationMs'] ?? j['duration_ms'] ?? 0) as num).toDouble(),
        speedMultiplier: ((j['speedMultiplier'] ?? j['speed_multiplier'] ?? j['scale'] ?? 1.0) as num).toDouble(),
        hiSpeedGroup: (j['hiSpeedGroup'] ?? j['hi_speed_group'] ?? 0) as int,
      );
}

class SlideControlPoint {
  const SlideControlPoint({
    required this.timeMs,
    required this.lane,
    required this.width,
    this.isCurve = false,
    this.isVisible = true,
  });

  final double timeMs;
  final double lane;
  final double width;
  final bool isCurve;
  final bool isVisible;

  Map<String, dynamic> toJson() => {
        'timeMs': timeMs,
        'lane': lane,
        'width': width,
        'isCurve': isCurve,
        'isVisible': isVisible,
      };

  factory SlideControlPoint.fromJson(Map<String, dynamic> j) => SlideControlPoint(
        timeMs: ((j['timeMs'] ?? j['time_ms'] ?? 0) as num).toDouble(),
        lane: ((j['lane'] ?? 0) as num).toDouble(),
        width: ((j['width'] ?? 4) as num).toDouble(),
        isCurve: (j['isCurve'] ?? j['is_curve'] ?? false) as bool,
        isVisible: (j['isVisible'] ?? j['is_visible'] ?? true) as bool,
      );
}

class ChartNote {
  const ChartNote({
    required this.id,
    required this.type,
    required this.lane,
    required this.width,
    required this.timeMs,
    this.endTimeMs,
    this.isEx = false,
    this.isFlick = false,
    this.isAirCrush = false,
    this.omitHeadJudge = false,
    this.airDirection = AirDirection.none,
    this.parentNoteId,
    this.slidePoints = const [],
    this.tickTimesMs = const [],
    this.hiSpeedGroup = 0,
  });

  final int id;
  final NoteType type;
  final int lane; // 0..15
  final int width; // 1..16
  final double timeMs;
  final double? endTimeMs;
  final bool isEx;
  final bool isFlick;
  /// `true` for `ALD`/`ACR` (Air-Crush) notes. When `tickTimesMs.isEmpty`
  /// (`density <= 0`), the note is purely decorative and contributes 0 judge units.
  final bool isAirCrush;
  /// `true` for authentic `.c2s` `AHD`/`AHX`/`ASD`/`ASC` AirHolds where
  /// `start_tick` has no judge unit (only interior `[AIRHOLD]` ticks + tail `AAC`).
  final bool omitHeadJudge;
  final AirDirection airDirection;
  final int? parentNoteId;
  final List<SlideControlPoint> slidePoints;
  final List<double> tickTimesMs;
  final int hiSpeedGroup;

  double get effectiveEndMs => endTimeMs ?? timeMs;

  bool get isDecorativeAirCrush => isAirCrush && tickTimesMs.isEmpty;

  bool get isAirNote =>
      type == NoteType.airUp ||
      type == NoteType.airDown ||
      type == NoteType.airUpLeft ||
      type == NoteType.airUpRight ||
      type == NoteType.airDownLeft ||
      type == NoteType.airDownRight ||
      type == NoteType.airHold ||
      type == NoteType.airAction;

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'lane': lane,
        'width': width,
        'timeMs': timeMs,
        'endTimeMs': endTimeMs,
        'isEx': isEx,
        'isFlick': isFlick,
        'isAirCrush': isAirCrush,
        'omitHeadJudge': omitHeadJudge,
        'airDirection': airDirection.name,
        'parentNoteId': parentNoteId,
        'slidePoints': slidePoints.map((e) => e.toJson()).toList(),
        'tickTimesMs': tickTimesMs,
        'hiSpeedGroup': hiSpeedGroup,
      };

  factory ChartNote.fromJson(Map<String, dynamic> j) {
    final typeName = (j['type'] ?? 'tap').toString();
    final type = NoteType.values.firstWhere(
      (e) => e.name.toLowerCase() == typeName.toLowerCase(),
      orElse: () => NoteType.tap,
    );
    final airName = (j['airDirection'] ?? j['air_direction'] ?? 'none').toString();
    final airDir = AirDirection.values.firstWhere(
      (e) => e.name.toLowerCase() == airName.toLowerCase(),
      orElse: () => AirDirection.none,
    );
    final pts = (j['slidePoints'] ?? j['slide_points'] ?? const []) as List;
    final ticks = (j['tickTimesMs'] ?? j['tick_times_ms'] ?? const []) as List;
    return ChartNote(
      id: (j['id'] ?? 0) as int,
      type: type,
      lane: (j['lane'] ?? 0) as int,
      width: (j['width'] ?? 4) as int,
      timeMs: ((j['timeMs'] ?? j['time_ms'] ?? 0) as num).toDouble(),
      endTimeMs: (j['endTimeMs'] ?? j['end_time_ms']) != null
          ? ((j['endTimeMs'] ?? j['end_time_ms']) as num).toDouble()
          : null,
      isEx: (j['isEx'] ?? j['is_ex'] ?? false) as bool,
      isFlick: (j['isFlick'] ?? j['is_flick'] ?? false) as bool,
      isAirCrush: (j['isAirCrush'] ?? j['is_air_crush'] ?? false) as bool,
      omitHeadJudge: (j['omitHeadJudge'] ?? j['omit_head_judge'] ?? false) as bool,
      airDirection: airDir,
      parentNoteId: (j['parentNoteId'] ?? j['parent_note_id']) as int?,
      slidePoints: pts.whereType<Map<String, dynamic>>().map(SlideControlPoint.fromJson).toList(),
      tickTimesMs: ticks.whereType<num>().map((e) => e.toDouble()).toList(),
      hiSpeedGroup: (j['hiSpeedGroup'] ?? j['hi_speed_group'] ?? 0) as int,
    );
  }
}

class CompiledChart {
  const CompiledChart({
    required this.musicId,
    required this.diffIdx,
    required this.title,
    required this.artist,
    required this.constant,
    this.creator = '',
    this.resolution = 384,
    this.baseBpm = 120.0,
    required this.durationMs,
    required this.totalComboWeight,
    required this.bpmEvents,
    required this.speedEvents,
    required this.notes,
  });

  final int musicId;
  final int diffIdx;
  final String title;
  final String artist;
  final double constant;
  final String creator;
  final int resolution;
  final double baseBpm;
  final double durationMs;
  final int totalComboWeight;
  final List<BpmEvent> bpmEvents;
  final List<SpeedEvent> speedEvents;
  final List<ChartNote> notes;

  Map<String, dynamic> toJson() => {
        'musicId': musicId,
        'diffIdx': diffIdx,
        'title': title,
        'artist': artist,
        'constant': constant,
        'creator': creator,
        'resolution': resolution,
        'baseBpm': baseBpm,
        'durationMs': durationMs,
        'totalComboWeight': totalComboWeight,
        'bpmEvents': bpmEvents.map((e) => e.toJson()).toList(),
        'speedEvents': speedEvents.map((e) => e.toJson()).toList(),
        'notes': notes.map((e) => e.toJson()).toList(),
      };

  factory CompiledChart.fromJson(Map<String, dynamic> j) => CompiledChart(
        musicId: (j['musicId'] ?? j['music_id'] ?? 0) as int,
        diffIdx: (j['diffIdx'] ?? j['diff_idx'] ?? 0) as int,
        title: (j['title'] ?? '') as String,
        artist: (j['artist'] ?? '') as String,
        constant: ((j['constant'] ?? 0) as num).toDouble(),
        creator: (j['creator'] ?? '') as String,
        resolution: (j['resolution'] ?? 384) as int,
        baseBpm: ((j['baseBpm'] ?? j['base_bpm'] ?? 120) as num).toDouble(),
        durationMs: ((j['durationMs'] ?? j['duration_ms'] ?? 0) as num).toDouble(),
        totalComboWeight: (j['totalComboWeight'] ?? j['total_combo_weight'] ?? 1) as int,
        bpmEvents: ((j['bpmEvents'] ?? j['bpm_events'] ?? const []) as List)
            .whereType<Map<String, dynamic>>()
            .map(BpmEvent.fromJson)
            .toList(),
        speedEvents: ((j['speedEvents'] ?? j['speed_events'] ?? const []) as List)
            .whereType<Map<String, dynamic>>()
            .map(SpeedEvent.fromJson)
            .toList(),
        notes: ((j['notes'] ?? const []) as List)
            .whereType<Map<String, dynamic>>()
            .map(ChartNote.fromJson)
            .toList(),
      );
}

class JudgeEvent {
  const JudgeEvent({
    required this.noteId,
    required this.kind,
    required this.deltaMs,
    required this.lane,
    required this.width,
    required this.isAir,
    required this.timeMs,
  });

  final int noteId;
  final JudgeKind kind;
  final double deltaMs;
  final int lane;
  final int width;
  final bool isAir;
  final double timeMs;

  static const double jhvDeadbandMs = 1000.0 / 60.0;

  bool get isFast =>
      kind != JudgeKind.miss &&
      (kind == JudgeKind.justiceCritical
          ? deltaMs < -jhvDeadbandMs
          : deltaMs < -1.0);
  bool get isLate =>
      kind != JudgeKind.miss &&
      (kind == JudgeKind.justiceCritical
          ? deltaMs > jhvDeadbandMs
          : deltaMs > 1.0);
  bool get isFastTiming => deltaMs < -1.0;
  bool get isLateTiming => deltaMs > 1.0;

  JudgeEvent copyWith({
    int? noteId,
    JudgeKind? kind,
    double? deltaMs,
    int? lane,
    int? width,
    bool? isAir,
    double? timeMs,
  }) =>
      JudgeEvent(
        noteId: noteId ?? this.noteId,
        kind: kind ?? this.kind,
        deltaMs: deltaMs ?? this.deltaMs,
        lane: lane ?? this.lane,
        width: width ?? this.width,
        isAir: isAir ?? this.isAir,
        timeMs: timeMs ?? this.timeMs,
      );

  factory JudgeEvent.fromJson(Map<String, dynamic> j) {
    final kName = (j['kind'] ?? 'justiceCritical').toString();
    final kind = JudgeKind.values.firstWhere(
      (e) => e.name.toLowerCase() == kName.toLowerCase(),
      orElse: () => JudgeKind.justice,
    );
    return JudgeEvent(
      noteId: (j['noteId'] ?? j['note_id'] ?? 0) as int,
      kind: kind,
      deltaMs: ((j['deltaMs'] ?? j['delta_ms'] ?? 0) as num).toDouble(),
      lane: (j['lane'] ?? 0) as int,
      width: (j['width'] ?? 4) as int,
      isAir: (j['isAir'] ?? j['is_air'] ?? false) as bool,
      timeMs: ((j['timeMs'] ?? j['time_ms'] ?? 0) as num).toDouble(),
    );
  }
}

class SessionSnapshot {
  const SessionSnapshot({
    required this.nowMs,
    required this.score,
    required this.maxPossibleScore,
    required this.combo,
    required this.maxCombo,
    required this.justiceCritical,
    required this.justice,
    required this.attack,
    required this.miss,
    required this.fastCount,
    required this.lateCount,
    required this.gaugeRatio,
    required this.isFullCombo,
    required this.isAllJustice,
    required this.recentEvents,
    required this.activeNoteIds,
    required this.completedNoteIds,
    this.deltaHistoryMs = const [],
  });

  final double nowMs;
  final int score;
  final int maxPossibleScore;
  final int combo;
  final int maxCombo;
  final int justiceCritical;
  final int justice;
  final int attack;
  final int miss;
  final int fastCount;
  final int lateCount;
  final double gaugeRatio;
  final bool isFullCombo;
  final bool isAllJustice;
  final List<JudgeEvent> recentEvents;
  final Set<int> activeNoteIds;
  final Set<int> completedNoteIds;
  final List<double> deltaHistoryMs;

  /// Delta relative to SSS+ (1,009,000) pace.
  int get sssPlusPaceDelta => maxPossibleScore - 1009000;

  /// Delta relative to SSS (1,007,500) pace.
  int get sssPaceDelta => maxPossibleScore - 1007500;

  SessionSnapshot copyWith({
    double? nowMs,
    int? score,
    int? maxPossibleScore,
    int? combo,
    int? maxCombo,
    int? justiceCritical,
    int? justice,
    int? attack,
    int? miss,
    int? fastCount,
    int? lateCount,
    double? gaugeRatio,
    bool? isFullCombo,
    bool? isAllJustice,
    List<JudgeEvent>? recentEvents,
    Set<int>? activeNoteIds,
    Set<int>? completedNoteIds,
    List<double>? deltaHistoryMs,
  }) =>
      SessionSnapshot(
        nowMs: nowMs ?? this.nowMs,
        score: score ?? this.score,
        maxPossibleScore: maxPossibleScore ?? this.maxPossibleScore,
        combo: combo ?? this.combo,
        maxCombo: maxCombo ?? this.maxCombo,
        justiceCritical: justiceCritical ?? this.justiceCritical,
        justice: justice ?? this.justice,
        attack: attack ?? this.attack,
        miss: miss ?? this.miss,
        fastCount: fastCount ?? this.fastCount,
        lateCount: lateCount ?? this.lateCount,
        gaugeRatio: gaugeRatio ?? this.gaugeRatio,
        isFullCombo: isFullCombo ?? this.isFullCombo,
        isAllJustice: isAllJustice ?? this.isAllJustice,
        recentEvents: recentEvents ?? this.recentEvents,
        activeNoteIds: activeNoteIds ?? this.activeNoteIds,
        completedNoteIds: completedNoteIds ?? this.completedNoteIds,
        deltaHistoryMs: deltaHistoryMs ?? this.deltaHistoryMs,
      );

  static const empty = SessionSnapshot(
    nowMs: 0,
    score: 0,
    maxPossibleScore: 1010000,
    combo: 0,
    maxCombo: 0,
    justiceCritical: 0,
    justice: 0,
    attack: 0,
    miss: 0,
    fastCount: 0,
    lateCount: 0,
    gaugeRatio: 0,
    isFullCombo: true,
    isAllJustice: true,
    recentEvents: [],
    activeNoteIds: {},
    completedNoteIds: {},
    deltaHistoryMs: [],
  );
}

class PlayResult {
  const PlayResult({
    required this.musicId,
    required this.diffIdx,
    required this.songTitle,
    required this.constant,
    required this.score,
    required this.rank,
    required this.singleRating,
    required this.maxCombo,
    required this.totalNotes,
    required this.justiceCritical,
    required this.justice,
    required this.attack,
    required this.miss,
    required this.fastCount,
    required this.lateCount,
    required this.isFullCombo,
    required this.isAllJustice,
    required this.deltaHistoryMs,
    required this.playedAtIso,
    this.syncedOnline = false,
    this.practiceMode = false,
  });

  final int musicId;
  final int diffIdx;
  final String songTitle;
  final double constant;
  final int score;
  final String rank;
  final double singleRating;
  final int maxCombo;
  final int totalNotes;
  final int justiceCritical;
  final int justice;
  final int attack;
  final int miss;
  final int fastCount;
  final int lateCount;
  final bool isFullCombo;
  final bool isAllJustice;
  final List<double> deltaHistoryMs;
  final String playedAtIso;
  final bool syncedOnline;
  final bool practiceMode;

  Map<String, dynamic> toJson() => {
        'musicId': musicId,
        'diffIdx': diffIdx,
        'songTitle': songTitle,
        'constant': constant,
        'score': score,
        'rank': rank,
        'singleRating': singleRating,
        'maxCombo': maxCombo,
        'totalNotes': totalNotes,
        'justiceCritical': justiceCritical,
        'justice': justice,
        'attack': attack,
        'miss': miss,
        'fastCount': fastCount,
        'lateCount': lateCount,
        'isFullCombo': isFullCombo,
        'isAllJustice': isAllJustice,
        'deltaHistoryMs': deltaHistoryMs,
        'playedAtIso': playedAtIso,
        'syncedOnline': syncedOnline,
        'practiceMode': practiceMode,
      };

  factory PlayResult.fromJson(Map<String, dynamic> j) => PlayResult(
        musicId: (j['musicId'] ?? 0) as int,
        diffIdx: (j['diffIdx'] ?? 0) as int,
        songTitle: (j['songTitle'] ?? '') as String,
        constant: ((j['constant'] ?? 0) as num).toDouble(),
        score: (j['score'] ?? 0) as int,
        rank: (j['rank'] ?? ChuniRatingMath.rankForScore((j['score'] ?? 0) as int)) as String,
        singleRating: ((j['singleRating'] ?? 0) as num).toDouble(),
        maxCombo: (j['maxCombo'] ?? 0) as int,
        totalNotes: (j['totalNotes'] ?? 0) as int,
        justiceCritical: (j['justiceCritical'] ?? 0) as int,
        justice: (j['justice'] ?? 0) as int,
        attack: (j['attack'] ?? 0) as int,
        miss: (j['miss'] ?? 0) as int,
        fastCount: (j['fastCount'] ?? 0) as int,
        lateCount: (j['lateCount'] ?? 0) as int,
        isFullCombo: (j['isFullCombo'] ?? false) as bool,
        isAllJustice: (j['isAllJustice'] ?? false) as bool,
        deltaHistoryMs: ((j['deltaHistoryMs'] ?? const []) as List).whereType<num>().map((e) => e.toDouble()).toList(),
        playedAtIso: (j['playedAtIso'] ?? DateTime.now().toIso8601String()) as String,
        syncedOnline: (j['syncedOnline'] ?? false) as bool,
        practiceMode: (j['practiceMode'] ?? false) as bool,
      );
}

class RatingRecord {
  const RatingRecord({
    required this.musicId,
    required this.diffIdx,
    required this.songTitle,
    required this.constant,
    required this.bestScore,
    required this.rating,
    required this.rank,
    this.isNewVersion = false,
    this.isFullCombo = false,
    this.isAllJustice = false,
    required this.updatedAtIso,
  });

  final int musicId;
  final int diffIdx;
  final String songTitle;
  final double constant;
  final int bestScore;
  final double rating;
  final String rank;
  final bool isNewVersion;
  final bool isFullCombo;
  final bool isAllJustice;
  final String updatedAtIso;

  Map<String, dynamic> toJson() => {
        'musicId': musicId,
        'diffIdx': diffIdx,
        'songTitle': songTitle,
        'constant': constant,
        'bestScore': bestScore,
        'rating': rating,
        'rank': rank,
        'isNewVersion': isNewVersion,
        'isFullCombo': isFullCombo,
        'isAllJustice': isAllJustice,
        'updatedAtIso': updatedAtIso,
      };

  factory RatingRecord.fromJson(Map<String, dynamic> j) => RatingRecord(
        musicId: (j['musicId'] ?? 0) as int,
        diffIdx: (j['diffIdx'] ?? 0) as int,
        songTitle: (j['songTitle'] ?? '') as String,
        constant: ((j['constant'] ?? 0) as num).toDouble(),
        bestScore: (j['bestScore'] ?? 0) as int,
        rating: ((j['rating'] ?? 0) as num).toDouble(),
        rank: (j['rank'] ?? 'D') as String,
        isNewVersion: (j['isNewVersion'] ?? false) as bool,
        isFullCombo: (j['isFullCombo'] ?? false) as bool,
        isAllJustice: (j['isAllJustice'] ?? false) as bool,
        updatedAtIso: (j['updatedAtIso'] ?? '') as String,
      );
}

class PlayerProfile {
  const PlayerProfile({
    required this.id,
    required this.displayName,
    required this.accessCode20,
    required this.felicaIdm,
    this.characterId = 1,
    this.characterName = 'Penguin',
    this.skillId = 1,
    this.skillName = 'Gauge Boost +',
    this.totalRating = 0.0,
    this.best30 = const [],
    this.new20 = const [],
    this.playCount = 0,
    this.playMode = PlayMode.freePlayAllSongs,
  });

  final String id;
  final String displayName;
  final String accessCode20;
  final String felicaIdm;
  final int characterId;
  final String characterName;
  final int skillId;
  final String skillName;
  final double totalRating;
  final List<RatingRecord> best30;
  final List<RatingRecord> new20;
  final int playCount;
  final PlayMode playMode;

  PlayerProfile copyWith({
    String? displayName,
    String? accessCode20,
    String? felicaIdm,
    int? characterId,
    String? characterName,
    int? skillId,
    String? skillName,
    double? totalRating,
    List<RatingRecord>? best30,
    List<RatingRecord>? new20,
    int? playCount,
    PlayMode? playMode,
  }) =>
      PlayerProfile(
        id: id,
        displayName: displayName ?? this.displayName,
        accessCode20: accessCode20 ?? this.accessCode20,
        felicaIdm: felicaIdm ?? this.felicaIdm,
        characterId: characterId ?? this.characterId,
        characterName: characterName ?? this.characterName,
        skillId: skillId ?? this.skillId,
        skillName: skillName ?? this.skillName,
        totalRating: totalRating ?? this.totalRating,
        best30: best30 ?? this.best30,
        new20: new20 ?? this.new20,
        playCount: playCount ?? this.playCount,
        playMode: playMode ?? this.playMode,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'displayName': displayName,
        'accessCode20': accessCode20,
        'felicaIdm': felicaIdm,
        'characterId': characterId,
        'characterName': characterName,
        'skillId': skillId,
        'skillName': skillName,
        'totalRating': totalRating,
        'best30': best30.map((e) => e.toJson()).toList(),
        'new20': new20.map((e) => e.toJson()).toList(),
        'playCount': playCount,
        'playMode': playMode.name,
      };

  factory PlayerProfile.fromJson(Map<String, dynamic> j) => PlayerProfile(
        id: (j['id'] ?? 'local-1') as String,
        displayName: (j['displayName'] ?? 'CHUNIMATE') as String,
        accessCode20: (j['accessCode20'] ?? '00001234567890123456') as String,
        felicaIdm: (j['felicaIdm'] ?? '0077B0F971829381') as String,
        characterId: (j['characterId'] ?? 1) as int,
        characterName: (j['characterName'] ?? 'Penguin') as String,
        skillId: (j['skillId'] ?? 1) as int,
        skillName: (j['skillName'] ?? 'Gauge Boost +') as String,
        totalRating: ((j['totalRating'] ?? 0) as num).toDouble(),
        best30: ((j['best30'] ?? const []) as List).whereType<Map<String, dynamic>>().map(RatingRecord.fromJson).toList(),
        new20: ((j['new20'] ?? const []) as List).whereType<Map<String, dynamic>>().map(RatingRecord.fromJson).toList(),
        playCount: (j['playCount'] ?? 0) as int,
        playMode: PlayMode.values.firstWhere(
          (e) => e.name == j['playMode'],
          orElse: () => PlayMode.freePlayAllSongs,
        ),
      );
}

/// Shared pure-Dart layout geometry math ensuring pixel-exact 1:1 horizontal
/// and vertical alignment between the upper 16-lane 3D highway
/// (`HighwayProjection`) and the bottom 32-cell `GroundSliderWidget`.
class ChuniLayoutMath {
  const ChuniLayoutMath._();

  static const double defaultSliderHeightRatio = 0.28;
  static const double minSliderHeightRatio = 0.16;
  static const double maxSliderHeightRatio = 0.44;

  static const double defaultSliderWidthRatio = 1.00;
  static const double minSliderWidthRatio = 0.65;
  static const double maxSliderWidthRatio = 1.00;

  static const double defaultHighwayWidthRatio = 1.00;
  static const double minHighwayWidthRatio = 0.60;
  static const double maxHighwayWidthRatio = 1.00;

  static const double defaultHighwayHeightRatio = 1.00;
  static const double minHighwayHeightRatio = 0.65;
  static const double maxHighwayHeightRatio = 1.15;

  /// Default 3D orbital camera pitch angle in degrees (`20.5°` comfortable
  /// wide-view default; authentic SEGA `nf_gamecamera.afb` `15.8°` is
  /// preserved via [authenticHighwayTiltAngle] = `15.826154°`).
  static const double defaultHighwayTiltAngle = 20.5;
  static const double authenticHighwayTiltAngle = 15.826154;
  static const double authenticHighwayTiltPreset = 15.8;
  static const double minHighwayTiltAngle = 13.0;
  static const double maxHighwayTiltAngle = 36.0;
  static const double highwayTiltAngleStep = 0.5;

  /// Hairline gap (px) between the compact Top HUD bottom border and the 3D
  /// highway far horizon (`z = 1.0`) when `highwayHeightRatio == 1.0` and
  /// `trackCoverRatio == 0.0`.
  static const double horizonTopHudGapPx = 2.0;

  /// Responsive compact single-tier top arcade HUD height (`54–62px`) shared by
  /// `GameplayStageView`, `GameplayScreen`, and `HighwayProjection`.
  static double resolveTopHudHeight(double viewportWidth) {
    if (viewportWidth < 780) return 54.0;
    if (viewportWidth >= 1600) return 62.0;
    return 58.0;
  }

  static const double defaultHiddenTouchpadJudgeLineBottomRatio = 0.12;
  static const double minHiddenTouchpadJudgeLineBottomRatio = 0.06;
  static const double maxHiddenTouchpadJudgeLineBottomRatio = 0.35;

  static const double defaultHiddenTouchpadHeightRatio = 0.38;
  static const double minHiddenTouchpadHeightRatio = 0.15;
  static const double maxHiddenTouchpadHeightRatio = 0.85;

  static const double defaultHiddenTouchpadWidthRatio = 1.00;
  static const double minHiddenTouchpadWidthRatio = 0.50;
  static const double maxHiddenTouchpadWidthRatio = 1.00;

  static const double defaultHiddenTouchpadBottomOffsetRatio = 0.00;
  static const double minHiddenTouchpadBottomOffsetRatio = 0.00;
  static const double maxHiddenTouchpadBottomOffsetRatio = 0.30;

  static double clampHighwayTiltAngle(double angle) {
    if (!angle.isFinite) return defaultHighwayTiltAngle;
    return angle.clamp(minHighwayTiltAngle, maxHighwayTiltAngle).toDouble();
  }

  static double clampHiddenTouchpadJudgeLineBottomRatio(double ratio) => ratio
      .clamp(
        minHiddenTouchpadJudgeLineBottomRatio,
        maxHiddenTouchpadJudgeLineBottomRatio,
      )
      .toDouble();

  static double clampHiddenTouchpadHeightRatio(double ratio) => ratio
      .clamp(
        minHiddenTouchpadHeightRatio,
        maxHiddenTouchpadHeightRatio,
      )
      .toDouble();

  static double clampHiddenTouchpadWidthRatio(double ratio) => ratio
      .clamp(
        minHiddenTouchpadWidthRatio,
        maxHiddenTouchpadWidthRatio,
      )
      .toDouble();

  static double clampHiddenTouchpadBottomOffsetRatio(double ratio) => ratio
      .clamp(
        minHiddenTouchpadBottomOffsetRatio,
        maxHiddenTouchpadBottomOffsetRatio,
      )
      .toDouble();

  /// Reserved vertical space (px) at the bottom of the viewport occupied by
  /// the physical Ground Slider deck. Always `0.0` in hidden touchpad mode.
  static double resolveSliderReservedHeight(
    double viewportHeight,
    GameplaySettings settings,
  ) {
    if (settings.hiddenTouchpadMode) return 0.0;
    return resolveSliderHeight(viewportHeight, settings.sliderHeightRatio);
  }

  /// Resolves the exact transparent multi-touch sensing box for
  /// `HiddenImmersiveTouchpad` in viewport coordinates, clipping cleanly below
  /// [topSafeClearance] so top arcade HUD / Pause controls are never blocked.
  static ({
    double left,
    double top,
    double width,
    double height,
    double bottomOffset,
  }) resolveHiddenTouchpadBounds({
    required double viewportWidth,
    required double viewportHeight,
    required double widthRatio,
    required double heightRatio,
    required double bottomOffsetRatio,
    double topSafeClearance = 0.0,
    double originX = 0.0,
    double originY = 0.0,
  }) {
    final safeW = math.max(16.0, viewportWidth);
    final safeH = math.max(16.0, viewportHeight);
    final wRatio = clampHiddenTouchpadWidthRatio(widthRatio);
    final hRatio = clampHiddenTouchpadHeightRatio(heightRatio);
    final bRatio = clampHiddenTouchpadBottomOffsetRatio(bottomOffsetRatio);

    final touchW = math.max(16.0, safeW * wRatio);
    final left = originX + (safeW - touchW) * 0.5;
    final clampedTopClearance =
        topSafeClearance.clamp(0.0, math.max(0.0, safeH - 16.0)).toDouble();
    final minTop = originY + clampedTopClearance;
    final maxBottomOffset = math.max(0.0, safeH - clampedTopClearance - 16.0);
    final bottomOffset =
        (safeH * bRatio).clamp(0.0, maxBottomOffset).toDouble();
    final bottomY = originY + safeH - bottomOffset;
    final rawHeight = safeH * hRatio;
    final top = math.max(minTop, bottomY - rawHeight);
    final height = math.max(1.0, bottomY - top);

    return (
      left: left,
      top: top,
      width: touchW,
      height: height,
      bottomOffset: bottomOffset,
    );
  }

  /// Width (px) of each side Air IR sensor bezel on `GroundSliderWidget`.
  /// Subtracted identically from both slider and highway horizontal spans so
  /// all 16 lanes (`0..16`) align 1:1 pixel-for-pixel when
  /// `highwayWidthRatio == sliderWidthRatio`.
  static const double airBezelWidthPx = 12.0;

  static double resolveAirBezelWidth(double outerWidth) {
    if (outerWidth <= 0) return 0.0;
    return math.min(airBezelWidthPx, outerWidth * 0.03);
  }

  static double resolveSliderHeight(
    double viewportHeight,
    double sliderHeightRatio,
  ) {
    if (viewportHeight <= 0) return 64.0;
    final ratio = sliderHeightRatio.clamp(
      minSliderHeightRatio,
      maxSliderHeightRatio,
    );
    final maxH = math.max(1.0, viewportHeight * 0.55);
    final minH = math.min(64.0, maxH);
    return (viewportHeight * ratio).clamp(minH, maxH).toDouble();
  }

  static ({
    double outerLeft,
    double outerWidth,
    double bezelWidth,
    double trackLeft,
    double trackRight,
    double trackWidth,
  }) resolveHorizontalTrackBounds({
    required double viewportWidth,
    required double widthRatio,
    double originX = 0.0,
  }) {
    final safeW = math.max(16.0, viewportWidth);
    final clampedRatio = widthRatio.clamp(0.50, 1.00).toDouble();
    final outerWidth = math.max(16.0, safeW * clampedRatio);
    final outerLeft = originX + (safeW - outerWidth) * 0.5;
    final bezelWidth = resolveAirBezelWidth(outerWidth);
    final trackWidth = math.max(16.0, outerWidth - bezelWidth * 2.0);
    final trackLeft = outerLeft + bezelWidth;
    final trackRight = trackLeft + trackWidth;
    return (
      outerLeft: outerLeft,
      outerWidth: outerWidth,
      bezelWidth: bezelWidth,
      trackLeft: trackLeft,
      trackRight: trackRight,
      trackWidth: trackWidth,
    );
  }
}

class GameplaySettings {
  const GameplaySettings({
    this.noteSpeed = 7.5,
    this.trackCoverRatio = 0.0,
    this.mirrorChart = false,
    this.audioOffsetMs = 0.0,
    this.judgeOffsetMs = 0.0,
    this.sliderHeightRatio = ChuniLayoutMath.defaultSliderHeightRatio,
    this.sliderWidthRatio = ChuniLayoutMath.defaultSliderWidthRatio,
    this.highwayWidthRatio = ChuniLayoutMath.defaultHighwayWidthRatio,
    this.highwayHeightRatio = ChuniLayoutMath.defaultHighwayHeightRatio,
    this.highwayTiltAngle = ChuniLayoutMath.defaultHighwayTiltAngle,
    this.hiddenTouchpadMode = true,
    this.hiddenTouchpadJudgeLineBottomRatio =
        ChuniLayoutMath.defaultHiddenTouchpadJudgeLineBottomRatio,
    this.hiddenTouchpadHeightRatio =
        ChuniLayoutMath.defaultHiddenTouchpadHeightRatio,
    this.hiddenTouchpadWidthRatio =
        ChuniLayoutMath.defaultHiddenTouchpadWidthRatio,
    this.hiddenTouchpadBottomOffsetRatio =
        ChuniLayoutMath.defaultHiddenTouchpadBottomOffsetRatio,
    this.showHiddenTouchpadGuide = false,
    this.airInputMode = AirInputMode.sliderSwipeUp,
    this.showFastLate = true,
    this.judgePosition = JudgePosition.center,
    this.judgeDisplayMode = JudgeDisplayMode.all,
    this.fastLateDisplayMode = FastLateDisplayMode.justiceAndBelow,
    this.fieldInfoDisplayMode = FieldInfoDisplayMode.combo,
    this.showJudgeStatsHud = true,
    this.showDecimalConstant = true,
    this.showSssPlusPace = true,
    this.autoPlay = false,
    this.autoAir = false,
    this.windowsExclusiveFullscreen = false,
    this.playbackRate = 1.0,
    this.abLoopEnabled = false,
    this.abStartMs = 0.0,
    this.abEndMs = 30000.0,
    this.bgmVolume = 0.85,
    this.sfxVolume = 0.90,
    this.languageCode = 'zh_CN',
    this.targetFps = 120,
  });

  final double noteSpeed;
  final double trackCoverRatio;
  final bool mirrorChart;
  final double audioOffsetMs;
  final double judgeOffsetMs;
  final double sliderHeightRatio;
  final double sliderWidthRatio;
  final double highwayWidthRatio;
  final double highwayHeightRatio;
  final double highwayTiltAngle;
  final bool hiddenTouchpadMode;
  final double hiddenTouchpadJudgeLineBottomRatio;
  final double hiddenTouchpadHeightRatio;
  final double hiddenTouchpadWidthRatio;
  final double hiddenTouchpadBottomOffsetRatio;
  final bool showHiddenTouchpadGuide;
  final AirInputMode airInputMode;
  final bool showFastLate;
  final JudgePosition judgePosition;
  final JudgeDisplayMode judgeDisplayMode;
  final FastLateDisplayMode fastLateDisplayMode;
  final FieldInfoDisplayMode fieldInfoDisplayMode;
  final bool showJudgeStatsHud;
  final bool showDecimalConstant;
  final bool showSssPlusPace;
  final bool autoPlay;
  final bool autoAir;
  final bool windowsExclusiveFullscreen;
  final double playbackRate;
  final bool abLoopEnabled;
  final double abStartMs;
  final double abEndMs;
  final double bgmVolume;
  final double sfxVolume;
  final String languageCode;
  final int targetFps;

  /// Effective Fast/Late display mode honoring legacy `showFastLate: false`.
  FastLateDisplayMode get effectiveFastLateDisplayMode =>
      showFastLate ? fastLateDisplayMode : FastLateDisplayMode.off;

  GameplaySettings copyWith({
    double? noteSpeed,
    double? trackCoverRatio,
    bool? mirrorChart,
    double? audioOffsetMs,
    double? judgeOffsetMs,
    double? sliderHeightRatio,
    double? sliderWidthRatio,
    double? highwayWidthRatio,
    double? highwayHeightRatio,
    double? highwayTiltAngle,
    bool? hiddenTouchpadMode,
    double? hiddenTouchpadJudgeLineBottomRatio,
    double? hiddenTouchpadHeightRatio,
    double? hiddenTouchpadWidthRatio,
    double? hiddenTouchpadBottomOffsetRatio,
    bool? showHiddenTouchpadGuide,
    AirInputMode? airInputMode,
    bool? showFastLate,
    JudgePosition? judgePosition,
    JudgeDisplayMode? judgeDisplayMode,
    FastLateDisplayMode? fastLateDisplayMode,
    FieldInfoDisplayMode? fieldInfoDisplayMode,
    bool? showJudgeStatsHud,
    bool? showDecimalConstant,
    bool? showSssPlusPace,
    bool? autoPlay,
    bool? autoAir,
    bool? windowsExclusiveFullscreen,
    double? playbackRate,
    bool? abLoopEnabled,
    double? abStartMs,
    double? abEndMs,
    double? bgmVolume,
    double? sfxVolume,
    String? languageCode,
    int? targetFps,
  }) {
    final FastLateDisplayMode resolvedFastLateMode;
    final bool resolvedShowFastLate;
    if (fastLateDisplayMode != null) {
      resolvedFastLateMode = fastLateDisplayMode;
      resolvedShowFastLate =
          showFastLate ?? (fastLateDisplayMode != FastLateDisplayMode.off);
    } else if (showFastLate != null) {
      resolvedShowFastLate = showFastLate;
      if (!showFastLate) {
        resolvedFastLateMode = FastLateDisplayMode.off;
      } else {
        resolvedFastLateMode =
            this.fastLateDisplayMode == FastLateDisplayMode.off
                ? FastLateDisplayMode.justiceAndBelow
                : this.fastLateDisplayMode;
      }
    } else {
      resolvedFastLateMode = this.fastLateDisplayMode;
      resolvedShowFastLate = this.showFastLate;
    }

    return GameplaySettings(
      noteSpeed: (noteSpeed ?? this.noteSpeed).clamp(1.0, 16.0),
      trackCoverRatio:
          (trackCoverRatio ?? this.trackCoverRatio).clamp(0.0, 0.65),
      mirrorChart: mirrorChart ?? this.mirrorChart,
      audioOffsetMs: (audioOffsetMs ?? this.audioOffsetMs).clamp(-200.0, 200.0),
      judgeOffsetMs: (judgeOffsetMs ?? this.judgeOffsetMs).clamp(-200.0, 200.0),
      sliderHeightRatio: (sliderHeightRatio ?? this.sliderHeightRatio).clamp(
        ChuniLayoutMath.minSliderHeightRatio,
        ChuniLayoutMath.maxSliderHeightRatio,
      ),
      sliderWidthRatio: (sliderWidthRatio ?? this.sliderWidthRatio).clamp(
        ChuniLayoutMath.minSliderWidthRatio,
        ChuniLayoutMath.maxSliderWidthRatio,
      ),
      highwayWidthRatio: (highwayWidthRatio ?? this.highwayWidthRatio).clamp(
        ChuniLayoutMath.minHighwayWidthRatio,
        ChuniLayoutMath.maxHighwayWidthRatio,
      ),
      highwayHeightRatio:
          (highwayHeightRatio ?? this.highwayHeightRatio).clamp(
        ChuniLayoutMath.minHighwayHeightRatio,
        ChuniLayoutMath.maxHighwayHeightRatio,
      ),
      highwayTiltAngle: ChuniLayoutMath.clampHighwayTiltAngle(
        highwayTiltAngle ?? this.highwayTiltAngle,
      ),
      hiddenTouchpadMode: hiddenTouchpadMode ?? this.hiddenTouchpadMode,
      hiddenTouchpadJudgeLineBottomRatio:
          ChuniLayoutMath.clampHiddenTouchpadJudgeLineBottomRatio(
        hiddenTouchpadJudgeLineBottomRatio ??
            this.hiddenTouchpadJudgeLineBottomRatio,
      ),
      hiddenTouchpadHeightRatio:
          ChuniLayoutMath.clampHiddenTouchpadHeightRatio(
        hiddenTouchpadHeightRatio ?? this.hiddenTouchpadHeightRatio,
      ),
      hiddenTouchpadWidthRatio: ChuniLayoutMath.clampHiddenTouchpadWidthRatio(
        hiddenTouchpadWidthRatio ?? this.hiddenTouchpadWidthRatio,
      ),
      hiddenTouchpadBottomOffsetRatio:
          ChuniLayoutMath.clampHiddenTouchpadBottomOffsetRatio(
        hiddenTouchpadBottomOffsetRatio ?? this.hiddenTouchpadBottomOffsetRatio,
      ),
      showHiddenTouchpadGuide:
          showHiddenTouchpadGuide ?? this.showHiddenTouchpadGuide,
      airInputMode: airInputMode ?? this.airInputMode,
      showFastLate: resolvedShowFastLate,
      judgePosition: judgePosition ?? this.judgePosition,
      judgeDisplayMode: judgeDisplayMode ?? this.judgeDisplayMode,
      fastLateDisplayMode: resolvedFastLateMode,
      fieldInfoDisplayMode: fieldInfoDisplayMode ?? this.fieldInfoDisplayMode,
      showJudgeStatsHud: showJudgeStatsHud ?? this.showJudgeStatsHud,
      showDecimalConstant: showDecimalConstant ?? this.showDecimalConstant,
      showSssPlusPace: showSssPlusPace ?? this.showSssPlusPace,
      autoPlay: autoPlay ?? this.autoPlay,
      autoAir: autoAir ?? this.autoAir,
      windowsExclusiveFullscreen:
          windowsExclusiveFullscreen ?? this.windowsExclusiveFullscreen,
      playbackRate: (playbackRate ?? this.playbackRate).clamp(0.5, 1.5),
      abLoopEnabled: abLoopEnabled ?? this.abLoopEnabled,
      abStartMs: abStartMs ?? this.abStartMs,
      abEndMs: abEndMs ?? this.abEndMs,
      bgmVolume: (bgmVolume ?? this.bgmVolume).clamp(0.0, 1.0),
      sfxVolume: (sfxVolume ?? this.sfxVolume).clamp(0.0, 1.0),
      languageCode: languageCode ?? this.languageCode,
      targetFps: targetFps ?? this.targetFps,
    );
  }

  Map<String, dynamic> toJson() => {
        'noteSpeed': noteSpeed,
        'trackCoverRatio': trackCoverRatio,
        'mirrorChart': mirrorChart,
        'audioOffsetMs': audioOffsetMs,
        'judgeOffsetMs': judgeOffsetMs,
        'sliderHeightRatio': sliderHeightRatio,
        'sliderWidthRatio': sliderWidthRatio,
        'highwayWidthRatio': highwayWidthRatio,
        'highwayHeightRatio': highwayHeightRatio,
        'highwayTiltAngle': highwayTiltAngle,
        'hiddenTouchpadMode': hiddenTouchpadMode,
        'hiddenTouchpadJudgeLineBottomRatio':
            hiddenTouchpadJudgeLineBottomRatio,
        'hiddenTouchpadHeightRatio': hiddenTouchpadHeightRatio,
        'hiddenTouchpadWidthRatio': hiddenTouchpadWidthRatio,
        'hiddenTouchpadBottomOffsetRatio': hiddenTouchpadBottomOffsetRatio,
        'showHiddenTouchpadGuide': showHiddenTouchpadGuide,
        'airInputMode': airInputMode.name,
        'showFastLate': effectiveFastLateDisplayMode != FastLateDisplayMode.off,
        'judgePosition': judgePosition.name,
        'judgeDisplayMode': judgeDisplayMode.name,
        'fastLateDisplayMode': effectiveFastLateDisplayMode.name,
        'fieldInfoDisplayMode': fieldInfoDisplayMode.name,
        'showJudgeStatsHud': showJudgeStatsHud,
        'showDecimalConstant': showDecimalConstant,
        'showSssPlusPace': showSssPlusPace,
        'autoPlay': autoPlay,
        'autoAir': autoAir,
        'windowsExclusiveFullscreen': windowsExclusiveFullscreen,
        'playbackRate': playbackRate,
        'abLoopEnabled': abLoopEnabled,
        'abStartMs': abStartMs,
        'abEndMs': abEndMs,
        'bgmVolume': bgmVolume,
        'sfxVolume': sfxVolume,
        'languageCode': languageCode,
        'targetFps': targetFps,
      };

  factory GameplaySettings.fromJson(Map<String, dynamic> j) {
    final legacyShowFastLate = (j['showFastLate'] ?? true) as bool;
    final rawFlMode = j['fastLateDisplayMode'];
    final FastLateDisplayMode flMode;
    if (rawFlMode is String && rawFlMode.isNotEmpty) {
      flMode = FastLateDisplayMode.values.firstWhere(
        (e) => e.name == rawFlMode,
        orElse: () => legacyShowFastLate
            ? FastLateDisplayMode.justiceAndBelow
            : FastLateDisplayMode.off,
      );
    } else {
      flMode = legacyShowFastLate
          ? FastLateDisplayMode.justiceAndBelow
          : FastLateDisplayMode.off;
    }
    final bool resolvedShowFl = j.containsKey('fastLateDisplayMode')
        ? flMode != FastLateDisplayMode.off
        : legacyShowFastLate;

    return GameplaySettings(
      noteSpeed: ((j['noteSpeed'] ?? 7.5) as num).toDouble().clamp(1.0, 16.0),
      trackCoverRatio:
          ((j['trackCoverRatio'] ?? 0.0) as num).toDouble().clamp(0.0, 0.65),
      mirrorChart: (j['mirrorChart'] ?? false) as bool,
      audioOffsetMs: ((j['audioOffsetMs'] ?? 0.0) as num)
          .toDouble()
          .clamp(-200.0, 200.0),
      judgeOffsetMs: ((j['judgeOffsetMs'] ?? 0.0) as num)
          .toDouble()
          .clamp(-200.0, 200.0),
      sliderHeightRatio:
          ((j['sliderHeightRatio'] ?? ChuniLayoutMath.defaultSliderHeightRatio)
                  as num)
              .toDouble()
              .clamp(
                ChuniLayoutMath.minSliderHeightRatio,
                ChuniLayoutMath.maxSliderHeightRatio,
              ),
      sliderWidthRatio:
          ((j['sliderWidthRatio'] ?? ChuniLayoutMath.defaultSliderWidthRatio)
                  as num)
              .toDouble()
              .clamp(
                ChuniLayoutMath.minSliderWidthRatio,
                ChuniLayoutMath.maxSliderWidthRatio,
              ),
      highwayWidthRatio: ((j['highwayWidthRatio'] ??
              ChuniLayoutMath.defaultHighwayWidthRatio) as num)
          .toDouble()
          .clamp(
            ChuniLayoutMath.minHighwayWidthRatio,
            ChuniLayoutMath.maxHighwayWidthRatio,
          ),
      highwayHeightRatio: ((j['highwayHeightRatio'] ??
              ChuniLayoutMath.defaultHighwayHeightRatio) as num)
          .toDouble()
          .clamp(
            ChuniLayoutMath.minHighwayHeightRatio,
            ChuniLayoutMath.maxHighwayHeightRatio,
          ),
      highwayTiltAngle: ChuniLayoutMath.clampHighwayTiltAngle(
        ((j['highwayTiltAngle'] ?? ChuniLayoutMath.defaultHighwayTiltAngle)
                as num)
            .toDouble(),
      ),
      hiddenTouchpadMode: (j['hiddenTouchpadMode'] ?? true) as bool,
      hiddenTouchpadJudgeLineBottomRatio:
          ChuniLayoutMath.clampHiddenTouchpadJudgeLineBottomRatio(
        ((j['hiddenTouchpadJudgeLineBottomRatio'] ??
                ChuniLayoutMath.defaultHiddenTouchpadJudgeLineBottomRatio)
            as num)
            .toDouble(),
      ),
      hiddenTouchpadHeightRatio:
          ChuniLayoutMath.clampHiddenTouchpadHeightRatio(
        ((j['hiddenTouchpadHeightRatio'] ??
                ChuniLayoutMath.defaultHiddenTouchpadHeightRatio) as num)
            .toDouble(),
      ),
      hiddenTouchpadWidthRatio: ChuniLayoutMath.clampHiddenTouchpadWidthRatio(
        ((j['hiddenTouchpadWidthRatio'] ??
                ChuniLayoutMath.defaultHiddenTouchpadWidthRatio) as num)
            .toDouble(),
      ),
      hiddenTouchpadBottomOffsetRatio:
          ChuniLayoutMath.clampHiddenTouchpadBottomOffsetRatio(
        ((j['hiddenTouchpadBottomOffsetRatio'] ??
                ChuniLayoutMath.defaultHiddenTouchpadBottomOffsetRatio) as num)
            .toDouble(),
      ),
      showHiddenTouchpadGuide:
          (j['showHiddenTouchpadGuide'] ?? false) as bool,
      airInputMode: AirInputMode.values.firstWhere(
        (e) => e.name == j['airInputMode'],
        orElse: () => AirInputMode.sliderSwipeUp,
      ),
      showFastLate: resolvedShowFl,
      judgePosition: JudgePosition.values.firstWhere(
        (e) => e.name == j['judgePosition'],
        orElse: () => JudgePosition.center,
      ),
      judgeDisplayMode: JudgeDisplayMode.values.firstWhere(
        (e) => e.name == j['judgeDisplayMode'],
        orElse: () => JudgeDisplayMode.all,
      ),
      fastLateDisplayMode: flMode,
      fieldInfoDisplayMode: FieldInfoDisplayMode.values.firstWhere(
        (e) => e.name == j['fieldInfoDisplayMode'],
        orElse: () => FieldInfoDisplayMode.combo,
      ),
      showJudgeStatsHud: (j['showJudgeStatsHud'] ?? true) as bool,
      showDecimalConstant: (j['showDecimalConstant'] ?? true) as bool,
      showSssPlusPace: (j['showSssPlusPace'] ?? true) as bool,
      autoPlay: (j['autoPlay'] ?? false) as bool,
      autoAir: (j['autoAir'] ?? false) as bool,
      windowsExclusiveFullscreen:
          (j['windowsExclusiveFullscreen'] ?? false) as bool,
      playbackRate: ((j['playbackRate'] ?? 1.0) as num).toDouble(),
      abLoopEnabled: (j['abLoopEnabled'] ?? false) as bool,
      abStartMs: ((j['abStartMs'] ?? 0.0) as num).toDouble(),
      abEndMs: ((j['abEndMs'] ?? 30000.0) as num).toDouble(),
      bgmVolume: ((j['bgmVolume'] ?? 0.85) as num).toDouble(),
      sfxVolume: ((j['sfxVolume'] ?? 0.90) as num).toDouble(),
      languageCode: (j['languageCode'] ?? 'zh_CN') as String,
      targetFps: (j['targetFps'] ?? 120) as int,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is GameplaySettings &&
        other.noteSpeed == noteSpeed &&
        other.trackCoverRatio == trackCoverRatio &&
        other.mirrorChart == mirrorChart &&
        other.audioOffsetMs == audioOffsetMs &&
        other.judgeOffsetMs == judgeOffsetMs &&
        other.sliderHeightRatio == sliderHeightRatio &&
        other.sliderWidthRatio == sliderWidthRatio &&
        other.highwayWidthRatio == highwayWidthRatio &&
        other.highwayHeightRatio == highwayHeightRatio &&
        other.highwayTiltAngle == highwayTiltAngle &&
        other.hiddenTouchpadMode == hiddenTouchpadMode &&
        other.hiddenTouchpadJudgeLineBottomRatio ==
            hiddenTouchpadJudgeLineBottomRatio &&
        other.hiddenTouchpadHeightRatio == hiddenTouchpadHeightRatio &&
        other.hiddenTouchpadWidthRatio == hiddenTouchpadWidthRatio &&
        other.hiddenTouchpadBottomOffsetRatio ==
            hiddenTouchpadBottomOffsetRatio &&
        other.showHiddenTouchpadGuide == showHiddenTouchpadGuide &&
        other.airInputMode == airInputMode &&
        other.showFastLate == showFastLate &&
        other.judgePosition == judgePosition &&
        other.judgeDisplayMode == judgeDisplayMode &&
        other.fastLateDisplayMode == fastLateDisplayMode &&
        other.fieldInfoDisplayMode == fieldInfoDisplayMode &&
        other.showJudgeStatsHud == showJudgeStatsHud &&
        other.showDecimalConstant == showDecimalConstant &&
        other.showSssPlusPace == showSssPlusPace &&
        other.autoPlay == autoPlay &&
        other.autoAir == autoAir &&
        other.windowsExclusiveFullscreen == windowsExclusiveFullscreen &&
        other.playbackRate == playbackRate &&
        other.abLoopEnabled == abLoopEnabled &&
        other.abStartMs == abStartMs &&
        other.abEndMs == abEndMs &&
        other.bgmVolume == bgmVolume &&
        other.sfxVolume == sfxVolume &&
        other.languageCode == languageCode &&
        other.targetFps == targetFps;
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        noteSpeed,
        trackCoverRatio,
        mirrorChart,
        audioOffsetMs,
        judgeOffsetMs,
        sliderHeightRatio,
        sliderWidthRatio,
        highwayWidthRatio,
        highwayHeightRatio,
        highwayTiltAngle,
        hiddenTouchpadMode,
        hiddenTouchpadJudgeLineBottomRatio,
        hiddenTouchpadHeightRatio,
        hiddenTouchpadWidthRatio,
        hiddenTouchpadBottomOffsetRatio,
        showHiddenTouchpadGuide,
        airInputMode,
        showFastLate,
        judgePosition,
        judgeDisplayMode,
        fastLateDisplayMode,
        fieldInfoDisplayMode,
        showJudgeStatsHud,
        showDecimalConstant,
        showSssPlusPace,
        autoPlay,
        autoAir,
        windowsExclusiveFullscreen,
        playbackRate,
        abLoopEnabled,
        abStartMs,
        abEndMs,
        bgmVolume,
        sfxVolume,
        languageCode,
        targetFps,
      ]);
}

class SegatoolsConfig {
  const SegatoolsConfig({
    this.amfsPath = 'amfs',
    this.optionPath = 'option',
    this.appdataPath = 'appdata',
    this.dnsDefault = '',
    this.aimeDbHost = '',
    this.keychipId = 'A624-00000000000',
    this.subnet = '192.168.1.0',
    this.netenvEnabled = true,
    this.monitor120fps = true,
    this.rawIniPath = '',
    this.networkSyncMode = NetworkSyncMode.offlineLocalOnly,
    this.customServerPort = 80,
    this.accessCode20 = '00001234567890123456',
    this.felicaIdm = '0077B0F971829381',
    this.plaintextHttpCompat = false,
    this.networkCodecJsonPath = '',
  });

  final String amfsPath;
  final String optionPath;
  final String appdataPath;
  final String dnsDefault;
  final String aimeDbHost;
  final String keychipId;
  final String subnet;
  final bool netenvEnabled;
  final bool monitor120fps;
  final String rawIniPath;
  final NetworkSyncMode networkSyncMode;
  final int customServerPort;
  final String accessCode20;
  final String felicaIdm;
  final bool plaintextHttpCompat;
  final String networkCodecJsonPath;

  SegatoolsConfig copyWith({
    String? amfsPath,
    String? optionPath,
    String? appdataPath,
    String? dnsDefault,
    String? aimeDbHost,
    String? keychipId,
    String? subnet,
    bool? netenvEnabled,
    bool? monitor120fps,
    String? rawIniPath,
    NetworkSyncMode? networkSyncMode,
    int? customServerPort,
    String? accessCode20,
    String? felicaIdm,
    bool? plaintextHttpCompat,
    String? networkCodecJsonPath,
  }) =>
      SegatoolsConfig(
        amfsPath: amfsPath ?? this.amfsPath,
        optionPath: optionPath ?? this.optionPath,
        appdataPath: appdataPath ?? this.appdataPath,
        dnsDefault: dnsDefault ?? this.dnsDefault,
        aimeDbHost: aimeDbHost ?? this.aimeDbHost,
        keychipId: keychipId ?? this.keychipId,
        subnet: subnet ?? this.subnet,
        netenvEnabled: netenvEnabled ?? this.netenvEnabled,
        monitor120fps: monitor120fps ?? this.monitor120fps,
        rawIniPath: rawIniPath ?? this.rawIniPath,
        networkSyncMode: networkSyncMode ?? this.networkSyncMode,
        customServerPort: customServerPort ?? this.customServerPort,
        accessCode20: accessCode20 ?? this.accessCode20,
        felicaIdm: felicaIdm ?? this.felicaIdm,
        plaintextHttpCompat: plaintextHttpCompat ?? this.plaintextHttpCompat,
        networkCodecJsonPath: networkCodecJsonPath ?? this.networkCodecJsonPath,
      );

  Map<String, dynamic> toJson() => {
        'amfsPath': amfsPath,
        'optionPath': optionPath,
        'appdataPath': appdataPath,
        'dnsDefault': dnsDefault,
        'aimeDbHost': aimeDbHost,
        'keychipId': keychipId,
        'subnet': subnet,
        'netenvEnabled': netenvEnabled,
        'monitor120fps': monitor120fps,
        'rawIniPath': rawIniPath,
        'networkSyncMode': networkSyncMode.name,
        'customServerPort': customServerPort,
        'accessCode20': accessCode20,
        'felicaIdm': felicaIdm,
        'plaintextHttpCompat': plaintextHttpCompat,
        'networkCodecJsonPath': networkCodecJsonPath,
      };

  factory SegatoolsConfig.fromJson(Map<String, dynamic> j) => SegatoolsConfig(
        amfsPath: (j['amfsPath'] ?? j['amfs'] ?? 'amfs') as String,
        optionPath: (j['optionPath'] ?? j['option'] ?? 'option') as String,
        appdataPath: (j['appdataPath'] ?? j['appdata'] ?? 'appdata') as String,
        dnsDefault: (j['dnsDefault'] ?? j['dns_default'] ?? j['default'] ?? '') as String,
        aimeDbHost: (j['aimeDbHost'] ?? j['aime_db'] ?? j['AimeDB'] ?? '') as String,
        keychipId: (j['keychipId'] ?? j['keychip_id'] ?? 'A624-00000000000') as String,
        subnet: (j['subnet'] ?? '192.168.1.0') as String,
        netenvEnabled: (j['netenvEnabled'] ?? j['netenv'] ?? true) as bool,
        monitor120fps: (j['monitor120fps'] ?? true) as bool,
        rawIniPath: (j['rawIniPath'] ?? '') as String,
        networkSyncMode: NetworkSyncMode.values.firstWhere(
          (e) => e.name == j['networkSyncMode'],
          orElse: () => NetworkSyncMode.offlineLocalOnly,
        ),
        customServerPort: (j['customServerPort'] ?? 80) as int,
        accessCode20: (j['accessCode20'] ?? '00001234567890123456') as String,
        felicaIdm: (j['felicaIdm'] ?? '0077B0F971829381') as String,
        plaintextHttpCompat: (j['plaintextHttpCompat'] ?? j['plaintext_http_compat'] ?? false) as bool,
        networkCodecJsonPath: (j['networkCodecJsonPath'] ?? j['network_codec_json_path'] ?? '') as String,
      );
}

class ChuniRatingMath {
  /// 2-decimal floor truncation operator (`trunc2`), adding `+1e-9` before floor
  /// to prevent IEEE-754 underflow (e.g. `14.90 + 2.15 = 17.049999999999997 -> 17.05`).
  static double trunc2(double x) {
    if (!x.isFinite || x <= 0.0) return 0.0;
    return (x * 100.0 + 1e-9).floorToDouble() / 100.0;
  }

  static double singleSongRating(double constant, int score) {
    if (!constant.isFinite || constant <= 0.0 || score < 500000) return 0.0;
    double raw;
    if (score >= 1009000) {
      raw = constant + 2.15;
    } else if (score >= 1007500) {
      raw = constant + 2.00 + (score - 1007500) / 10000.0;
    } else if (score >= 1005000) {
      raw = constant + 1.50 + (score - 1005000) / 5000.0;
    } else if (score >= 1000000) {
      raw = constant + 1.00 + (score - 1000000) / 10000.0;
    } else if (score >= 975000) {
      raw = constant + (score - 975000) / 25000.0;
    } else if (score >= 925000) {
      raw = constant - 3.0 + (score - 925000) * 3.0 / 50000.0;
    } else if (score >= 900000) {
      raw = constant - 5.0 + (score - 900000) * 2.0 / 25000.0;
    } else if (score >= 800000) {
      final aRating = math.max(0.0, constant - 5.0);
      final bbbRating = aRating * 0.5;
      raw = bbbRating + (aRating - bbbRating) * ((score - 800000) / 100000.0);
    } else {
      // 500,000 .. 799,999 (C .. BB): linear from 0.0 to (constant - 5.0) * 0.5
      final bbbRating = math.max(0.0, constant - 5.0) * 0.5;
      raw = bbbRating * ((score - 500000) / 300000.0);
    }
    return trunc2(raw);
  }

  static double calculateTotalRating(List<RatingRecord> best30, List<RatingRecord> new20) {
    final b30 = [...best30]..sort((a, b) => b.rating.compareTo(a.rating));
    final n20 = [...new20]..sort((a, b) => b.rating.compareTo(a.rating));
    double sum = 0.0;
    int count = 0;
    for (final r in b30.take(30)) {
      final v = trunc2(r.rating);
      if (v > 0.0) {
        sum += v;
        count++;
      }
    }
    for (final r in n20.take(20)) {
      final v = trunc2(r.rating);
      if (v > 0.0) {
        sum += v;
        count++;
      }
    }
    if (count == 0) return 0.0;
    return trunc2(sum / 50.0);
  }

  static String rankForScore(int score) {
    if (score >= 1009000) return 'SSS+';
    if (score >= 1007500) return 'SSS';
    if (score >= 1005000) return 'SS+';
    if (score >= 1000000) return 'SS';
    if (score >= 990000) return 'S+';
    if (score >= 975000) return 'S';
    if (score >= 950000) return 'AAA';
    if (score >= 925000) return 'AA';
    if (score >= 900000) return 'A';
    if (score >= 800000) return 'BBB';
    if (score >= 700000) return 'BB';
    if (score >= 600000) return 'B';
    if (score >= 500000) return 'C';
    return 'D';
  }
}
