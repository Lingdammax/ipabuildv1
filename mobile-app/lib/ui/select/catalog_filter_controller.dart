import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core_types/core_types.dart';

/// Sort fields supported by the song wheel catalog engine.
enum CatalogSortField {
  defaultId,
  constant,
  title,
  bestScore,
  singleRating,
}

/// Preview calculation for a single rank threshold (S / SS / SSS / SSS+).
class RatingPreviewTier {
  const RatingPreviewTier({
    required this.rankLabel,
    required this.targetScore,
    required this.singleRating,
    required this.deltaVsB30Floor,
    required this.estimatedTotalDelta,
    required this.isImproved,
    required this.alreadyAchieved,
  });

  final String rankLabel;
  final int targetScore;
  final double singleRating;

  /// Improvement relative to B30 floor (or existing B30 entry if already in B30).
  final double deltaVsB30Floor;

  /// Estimated total Rating gain (`max(0, deltaVsB30Floor) / 50.0`).
  final double estimatedTotalDelta;

  /// True when reaching this target strictly improves the player's B30 pool.
  final bool isImproved;

  /// True when the player's current personal best already meets or beats [targetScore].
  final bool alreadyAchieved;
}

/// Real-time single-song Rating gain preview relative to a player's current B30 floor.
class RatingGainPreview {
  const RatingGainPreview({
    required this.constant,
    required this.b30Floor,
    required this.b30Count,
    required this.isAlreadyInB30,
    required this.existingRating,
    required this.tiers,
  });

  final double constant;
  final double b30Floor;
  final int b30Count;
  final bool isAlreadyInB30;
  final double existingRating;
  final List<RatingPreviewTier> tiers;

  static const List<(String, int)> defaultTargets = [
    ('S', 975000),
    ('SS', 1000000),
    ('SSS', 1007500),
    ('SSS+', 1009000),
  ];

  /// Computes exact S / SS / SSS / SSS+ single-song Rating and `+ΔRating` preview.
  factory RatingGainPreview.compute({
    required double constant,
    required int musicId,
    required int diffIdx,
    PlayerProfile? profile,
    RatingRecord? currentBest,
  }) {
    final sortedB30 = List<RatingRecord>.from(profile?.best30 ?? const [])
      ..sort((a, b) => b.rating.compareTo(a.rating));
    final top30 = sortedB30.take(30).toList(growable: false);
    final b30Count = top30.length;
    final b30Floor = b30Count >= 30 ? top30.last.rating : 0.0;

    RatingRecord? existingInB30;
    for (final rec in top30) {
      if (rec.musicId == musicId && rec.diffIdx == diffIdx) {
        existingInB30 = rec;
        break;
      }
    }

    final isInB30 = existingInB30 != null;
    final existingRating = existingInB30?.rating ?? currentBest?.rating ?? 0.0;
    final currentBestScore = currentBest?.bestScore ?? existingInB30?.bestScore ?? 0;

    final baseline = isInB30 ? existingInB30.rating : b30Floor;
    final tiers = <RatingPreviewTier>[];

    for (final (label, targetScore) in defaultTargets) {
      final singleRt = ChuniRatingMath.singleSongRating(constant, targetScore);
      final deltaVsFloor = singleRt - baseline;
      final positiveDelta = math.max(0.0, deltaVsFloor);
      final estTotalDelta = positiveDelta / 50.0;
      tiers.add(
        RatingPreviewTier(
          rankLabel: label,
          targetScore: targetScore,
          singleRating: singleRt,
          deltaVsB30Floor: deltaVsFloor,
          estimatedTotalDelta: estTotalDelta,
          isImproved: deltaVsFloor > 0.0001 && constant > 0,
          alreadyAchieved: currentBestScore >= targetScore && currentBestScore > 0,
        ),
      );
    }

    return RatingGainPreview(
      constant: constant,
      b30Floor: b30Floor,
      b30Count: b30Count,
      isAlreadyInB30: isInB30,
      existingRating: existingRating,
      tiers: tiers,
    );
  }
}

class _IndexedSong {
  _IndexedSong({
    required this.song,
    required this.titleLower,
    required this.translatedTitleLower,
    required this.artistLower,
    required this.sortNameLower,
    required this.genreLower,
    required this.translatedGenreLower,
    required this.versionLower,
    required this.musicIdStr,
    required this.resolvedTranslatedTitle,
  });

  final SongEntry song;
  final String titleLower;
  final String translatedTitleLower;
  final String artistLower;
  final String sortNameLower;
  final String genreLower;
  final String translatedGenreLower;
  final String versionLower;
  final String musicIdStr;
  final String? resolvedTranslatedTitle;
}

/// High-speed in-memory catalog filtering and sorting engine optimized for
/// 1,699+ ~ 2,000+ songs with pre-normalized search indices.
class CatalogFilterController extends ChangeNotifier {
  CatalogFilterController({
    List<SongEntry> songs = const [],
    ChuniTranslationService? translationService,
    PlayerProfile? profile,
    Map<String, RatingRecord> bestRecords = const {},
    PlayMode playMode = PlayMode.freePlayAllSongs,
    Set<int> unlockedMusicIds = const {},
    int selectedDiffIdx = 3,
    CatalogSortField sortField = CatalogSortField.defaultId,
    bool sortAscending = true,
  })  : _profile = profile,
        _unlockedMusicIds = Set<int>.from(unlockedMusicIds),
        _selectedDiffIdx = selectedDiffIdx.clamp(0, 5) {
    _translationService = translationService;
    _playMode = playMode;
    _sortField = sortField;
    _sortAscending = sortAscending;
    _mergeBestRecords(bestRecords, profile);
    setSongs(songs, notify: false);
  }

  static const String allToken = 'ALL';
  static const String worldsEndToken = "WORLD'S END";
  static const String ultimaToken = 'ULTIMA';
  static const double absoluteMinConstant = 0.0;
  static const double absoluteMaxConstant = 16.0;

  static const List<String> canonicalGenres = [
    allToken,
    'POPS & ANIME',
    'niconico',
    '東方Project',
    'VARIETY',
    'イロドリミドリ',
    'ゲキマイ',
    'ORIGINAL',
  ];

  /// Complete authentic CHUNITHM X-VERSE top genre ribbon categories including
  /// `WORLD'S END` and `ULTIMA` special filter tabs.
  static const List<String> arcadeRibbonCategories = [
    allToken,
    'POPS & ANIME',
    'niconico',
    '東方Project',
    'VARIETY',
    'イロドリミドリ',
    'ゲキマイ',
    'ORIGINAL',
    worldsEndToken,
    ultimaToken,
  ];

  static const Map<String, String> _builtinZhGenres = {
    allToken: '全部流派',
    'POPS & ANIME': '流行与动画',
    'niconico': 'niconico / V家',
    '東方Project': '东方Project',
    'VARIETY': '综合曲库',
    'イロドリミドリ': '彩绿乐队',
    'ゲキマイ': '音击/舞萌联动',
    'ORIGINAL': '中二原创',
    "WORLD'S END": '终焉谱面',
    'ULTIMA': '黑谱',
  };

  ChuniTranslationService? _translationService;
  PlayerProfile? _profile;
  late PlayMode _playMode;
  Set<int> _unlockedMusicIds;
  final Map<String, RatingRecord> _bestRecords = <String, RatingRecord>{};
  final Set<int> _playedMusicIds = <int>{};

  List<SongEntry> _allSongs = const [];
  List<_IndexedSong> _indexedSongs = const [];
  List<SongEntry> _filteredSongs = const [];
  List<String> _availableGenres = const [allToken];
  List<String> _availableVersions = const [allToken];

  String _searchQuery = '';
  String _selectedGenre = allToken;
  String _selectedVersionTag = allToken;
  int _selectedDiffIdx;
  double _minConstant = absoluteMinConstant;
  double _maxConstant = absoluteMaxConstant;
  bool _filterAnyDifficulty = false;
  bool _onlyWithSelectedDifficulty = false;
  bool _hideLockedInCareer = false;
  late CatalogSortField _sortField;
  late bool _sortAscending;
  int _lastFilterDurationUs = 0;

  // --- Public getters ---
  List<SongEntry> get allSongs => _allSongs;
  List<SongEntry> get filteredSongs => _filteredSongs;
  List<String> get availableGenres => _availableGenres;
  List<String> get availableVersions => _availableVersions;
  String get searchQuery => _searchQuery;
  String get selectedGenre => _selectedGenre;
  String get selectedVersionTag => _selectedVersionTag;
  int get selectedDiffIdx => _selectedDiffIdx;
  Difficulty get selectedDifficulty => Difficulty.fromIndex(_selectedDiffIdx);
  double get minConstant => _minConstant;
  double get maxConstant => _maxConstant;
  bool get isConstantFilterActive =>
      _minConstant > absoluteMinConstant + 0.001 ||
      _maxConstant < absoluteMaxConstant - 0.001;
  bool get filterAnyDifficulty => _filterAnyDifficulty;
  bool get onlyWithSelectedDifficulty => _onlyWithSelectedDifficulty;
  bool get hideLockedInCareer => _hideLockedInCareer;
  CatalogSortField get sortField => _sortField;
  bool get sortAscending => _sortAscending;
  PlayMode get playMode => _playMode;
  PlayerProfile? get profile => _profile;
  ChuniTranslationService? get translationService => _translationService;
  int get lastFilterDurationUs => _lastFilterDurationUs;

  int get totalSongCount => _allSongs.length;
  int get filteredSongCount => _filteredSongs.length;

  /// Canonical lookup key for `(musicId, diffIdx)` best score records.
  static String recordKey(int musicId, int diffIdx) => '${musicId}_$diffIdx';

  /// Replaces the full song catalog and rebuilds search indices.
  void setSongs(List<SongEntry> songs, {bool notify = true}) {
    _allSongs = List<SongEntry>.unmodifiable(songs);
    _rebuildIndex();
    _rebuildFacets();
    _rebuildFiltered();
    if (notify) notifyListeners();
  }

  /// Updates external dependencies (translation service, profile, best records,
  /// play mode, career unlock set) efficiently in a single batch.
  void updateContext({
    ChuniTranslationService? translationService,
    PlayerProfile? profile,
    Map<String, RatingRecord>? bestRecords,
    PlayMode? playMode,
    Set<int>? unlockedMusicIds,
    bool rebuildTranslations = false,
  }) {
    bool changed = false;
    bool needReindex = rebuildTranslations;

    if (!identical(translationService, _translationService) &&
        translationService != null) {
      _translationService = translationService;
      needReindex = true;
      changed = true;
    }
    if (profile != null && !identical(profile, _profile)) {
      _profile = profile;
      _mergeBestRecords(bestRecords ?? const {}, profile);
      changed = true;
    } else if (bestRecords != null) {
      _mergeBestRecords(bestRecords, _profile);
      changed = true;
    }
    if (playMode != null && playMode != _playMode) {
      _playMode = playMode;
      changed = true;
    }
    if (unlockedMusicIds != null) {
      _unlockedMusicIds = Set<int>.from(unlockedMusicIds);
      changed = true;
    }

    if (needReindex) {
      _rebuildIndex();
    }
    if (changed || needReindex) {
      _rebuildFiltered();
      notifyListeners();
    }
  }

  /// Re-indexes translated titles and genres (e.g. after switching language).
  void refreshTranslations() {
    _rebuildIndex();
    _rebuildFiltered();
    notifyListeners();
  }

  void setSearchQuery(String query) {
    if (_searchQuery == query) return;
    _searchQuery = query;
    _rebuildFiltered();
    notifyListeners();
  }

  void setGenre(String genre) {
    final normalized = genre.isEmpty ? allToken : genre;
    if (_selectedGenre == normalized) return;
    _selectedGenre = normalized;
    _rebuildFiltered();
    notifyListeners();
  }

  void setVersionTag(String versionTag) {
    final normalized = versionTag.isEmpty ? allToken : versionTag;
    if (_selectedVersionTag == normalized) return;
    _selectedVersionTag = normalized;
    _rebuildFiltered();
    notifyListeners();
  }

  void setSelectedDifficulty(int diffIdx) {
    final clamped = diffIdx.clamp(0, 5);
    if (_selectedDiffIdx == clamped) return;
    _selectedDiffIdx = clamped;
    _rebuildFiltered();
    notifyListeners();
  }

  void setConstantRange(
    double minConst,
    double maxConst, {
    bool? anyDifficulty,
  }) {
    final lo = minConst.clamp(absoluteMinConstant, absoluteMaxConstant);
    final hi = maxConst.clamp(lo, absoluteMaxConstant);
    final nextAny = anyDifficulty ?? _filterAnyDifficulty;
    if ((lo - _minConstant).abs() < 1e-6 &&
        (hi - _maxConstant).abs() < 1e-6 &&
        nextAny == _filterAnyDifficulty) {
      return;
    }
    _minConstant = lo;
    _maxConstant = hi;
    _filterAnyDifficulty = nextAny;
    _rebuildFiltered();
    notifyListeners();
  }

  void resetConstantRange() {
    setConstantRange(
      absoluteMinConstant,
      absoluteMaxConstant,
      anyDifficulty: false,
    );
  }

  void setOnlyWithSelectedDifficulty(bool value) {
    if (_onlyWithSelectedDifficulty == value) return;
    _onlyWithSelectedDifficulty = value;
    _rebuildFiltered();
    notifyListeners();
  }

  void setPlayMode(PlayMode mode) {
    if (_playMode == mode) return;
    _playMode = mode;
    _rebuildFiltered();
    notifyListeners();
  }

  void setHideLockedInCareer(bool hide) {
    if (_hideLockedInCareer == hide) return;
    _hideLockedInCareer = hide;
    _rebuildFiltered();
    notifyListeners();
  }

  void setSort(CatalogSortField field, {bool? ascending}) {
    final nextAsc = ascending ??
        (field == _sortField
            ? !_sortAscending
            : (field == CatalogSortField.defaultId ||
                field == CatalogSortField.title));
    if (field == _sortField && nextAsc == _sortAscending) return;
    _sortField = field;
    _sortAscending = nextAsc;
    _rebuildFiltered();
    notifyListeners();
  }

  void resetAllFilters() {
    _searchQuery = '';
    _selectedGenre = allToken;
    _selectedVersionTag = allToken;
    _minConstant = absoluteMinConstant;
    _maxConstant = absoluteMaxConstant;
    _filterAnyDifficulty = false;
    _onlyWithSelectedDifficulty = false;
    _hideLockedInCareer = false;
    _rebuildFiltered();
    notifyListeners();
  }

  /// Returns whether [song] is currently locked under the active [PlayMode].
  /// Free play mode unlocks all songs; career mode locks `firstLock` songs
  /// unless unlocked or already played.
  bool isSongLocked(SongEntry song) {
    if (_playMode == PlayMode.freePlayAllSongs) return false;
    if (!song.firstLock) return false;
    if (_unlockedMusicIds.contains(song.musicId)) return false;
    if (_playedMusicIds.contains(song.musicId)) return false;
    return true;
  }

  /// Returns true if [song] has an enabled chart at [diffIdx].
  bool isDiffAvailable(SongEntry song, int diffIdx) {
    final f = song.fumens[diffIdx];
    return f != null && f.enabled;
  }

  /// Returns the preferred difficulty if enabled on [song], otherwise falls
  /// back to the highest standard enabled difficulty.
  int resolveEffectiveDiffIdx(SongEntry song, [int? preferred]) {
    final target = preferred ?? _selectedDiffIdx;
    if (isDiffAvailable(song, target)) return target;
    const fallbackOrder = [3, 2, 1, 0, 4, 5];
    for (final idx in fallbackOrder) {
      if (isDiffAvailable(song, idx)) return idx;
    }
    return target;
  }

  /// Ordered list of categories shown on the authentic top slanted arcade ribbon.
  List<String> get arcadeCategories {
    final out = <String>[...arcadeRibbonCategories];
    for (final g in _availableGenres) {
      if (!out.contains(g)) {
        out.add(g);
      }
    }
    return List<String>.unmodifiable(out);
  }

  /// Returns whether [song] belongs to [category] (supporting `ALL`, standard
  /// genres, `WORLD'S END`, and `ULTIMA`).
  bool matchesCategory(SongEntry song, String category) {
    if (category == allToken || category.isEmpty) return true;
    if (category == ultimaToken) {
      return song.enableUltima || isDiffAvailable(song, 4);
    }
    if (category == worldsEndToken) {
      return song.isWorldsEnd ||
          song.genre.toLowerCase() == "world's end" ||
          isDiffAvailable(song, 5);
    }
    return song.genre.toLowerCase() == category.toLowerCase();
  }

  /// Counts total songs in the catalog belonging to [category].
  int countForCategory(String category) {
    if (category == allToken || category.isEmpty) return _allSongs.length;
    int count = 0;
    for (final s in _allSongs) {
      if (matchesCategory(s, category)) count++;
    }
    return count;
  }

  /// Returns completion badge state (any clear, full combo, all justice) across
  /// [category] for the selected difficulty.
  ({bool hasClear, bool hasFullCombo, bool hasAllJustice})
      categoryCompletionFor(String category) {
    bool hasClear = false;
    bool hasFc = false;
    bool hasAj = false;
    for (final s in _allSongs) {
      if (!matchesCategory(s, category)) continue;
      final rec = bestRecordFor(s.musicId, _selectedDiffIdx);
      if (rec == null || rec.bestScore <= 0) continue;
      if (rec.bestScore >= 800000) hasClear = true;
      if (rec.isFullCombo) hasFc = true;
      if (rec.isAllJustice) hasAj = true;
      if (hasClear && hasFc && hasAj) break;
    }
    return (hasClear: hasClear, hasFullCombo: hasFc, hasAllJustice: hasAj);
  }

  /// Finds the first index in [filteredSongs] matching an A–Z or `#` initial
  /// quick-jump bucket (checks both `sortName` and `title`).
  int? findFirstIndexForInitial(String bucket) {
    final target = bucket.trim().toUpperCase();
    if (target.isEmpty || _filteredSongs.isEmpty) return null;
    for (int i = 0; i < _filteredSongs.length; i++) {
      final s = _filteredSongs[i];
      final key = (s.sortName.trim().isNotEmpty ? s.sortName : s.title)
          .trim()
          .toUpperCase();
      if (key.isEmpty) continue;
      final ch = key.codeUnitAt(0);
      if (target == '#') {
        if (ch < 65 || ch > 90) return i;
      } else if (key.startsWith(target)) {
        return i;
      }
    }
    return null;
  }

  /// Finds the first index in [filteredSongs] whose chart level badge matches
  /// [levelLabel] (e.g. `'12'`, `'13+'`, `'14'`, `'14+'`, `'15'`, `'15+'`).
  int? findFirstIndexForLevel(String levelLabel) {
    final target = levelLabel.trim().toUpperCase();
    if (target.isEmpty || _filteredSongs.isEmpty) return null;
    for (int i = 0; i < _filteredSongs.length; i++) {
      final s = _filteredSongs[i];
      final diff = resolveEffectiveDiffIdx(s);
      final f = s.fumenFor(diff);
      if (f != null && f.enabled && f.levelBadge.toUpperCase() == target) {
        return i;
      }
    }
    return null;
  }

  /// Returns the local best [RatingRecord] for `(musicId, diffIdx)`, if any.
  RatingRecord? bestRecordFor(int musicId, int diffIdx) =>
      _bestRecords[recordKey(musicId, diffIdx)];

  /// Computes the live Rating gain preview for `(song, diffIdx)`.
  RatingGainPreview ratingPreviewFor(SongEntry song, int diffIdx) {
    final fumen = song.fumenFor(diffIdx);
    final constant = (fumen != null && fumen.enabled) ? fumen.constant : 0.0;
    return RatingGainPreview.compute(
      constant: constant,
      musicId: song.musicId,
      diffIdx: diffIdx,
      profile: _profile,
      currentBest: bestRecordFor(song.musicId, diffIdx),
    );
  }

  /// Resolves the localized subtitle for [song], returning `null` if identical
  /// to the original title or unavailable.
  String? localizedSongTitle(SongEntry song) {
    final explicit = song.translatedTitle?.trim();
    if (explicit != null && explicit.isNotEmpty && explicit != song.title) {
      return explicit;
    }
    final svc = _translationService;
    if (svc != null) {
      final translated = svc.translate(song.title).trim();
      if (translated.isNotEmpty && translated != song.title) {
        return translated;
      }
    }
    return null;
  }

  /// Localizes a genre label via [ChuniTranslationService] with clean fallback.
  String localizedGenreLabel(String genre) {
    final svc = _translationService;
    if (svc != null) {
      final translated = svc.translate(genre).trim();
      if (translated.isNotEmpty && translated != genre) {
        return translated;
      }
      if (svc.languageCode.startsWith('zh')) {
        return _builtinZhGenres[genre] ?? genre;
      }
      return genre;
    }
    return _builtinZhGenres[genre] ?? genre;
  }

  /// Localizes UI strings through [ChuniTranslationService] if attached.
  String uiText(String original, {String? zhFallback}) {
    final svc = _translationService;
    if (svc != null) {
      final translated = svc.translate(original).trim();
      if (translated.isNotEmpty && translated != original) {
        return translated;
      }
      if (!svc.languageCode.startsWith('zh')) {
        return original;
      }
    }
    return zhFallback ?? original;
  }

  void _mergeBestRecords(
    Map<String, RatingRecord> explicit,
    PlayerProfile? profile,
  ) {
    _bestRecords.clear();
    _playedMusicIds.clear();

    void ingest(RatingRecord rec) {
      final key = recordKey(rec.musicId, rec.diffIdx);
      final prev = _bestRecords[key];
      if (prev == null || rec.bestScore >= prev.bestScore) {
        _bestRecords[key] = rec;
      }
      if (rec.bestScore > 0) {
        _playedMusicIds.add(rec.musicId);
      }
    }

    if (profile != null) {
      for (final r in profile.best30) {
        ingest(r);
      }
      for (final r in profile.new20) {
        ingest(r);
      }
    }
    for (final r in explicit.values) {
      ingest(r);
    }
  }

  void _rebuildIndex() {
    final indexed = <_IndexedSong>[];
    for (final song in _allSongs) {
      final resolvedTrans = localizedSongTitle(song);
      final transGenre = (song.translatedGenre?.trim().isNotEmpty == true)
          ? song.translatedGenre!.trim()
          : localizedGenreLabel(song.genre);
      indexed.add(
        _IndexedSong(
          song: song,
          titleLower: song.title.toLowerCase(),
          translatedTitleLower: (resolvedTrans ?? '').toLowerCase(),
          artistLower: song.artist.toLowerCase(),
          sortNameLower: song.sortName.toLowerCase(),
          genreLower: song.genre.toLowerCase(),
          translatedGenreLower: transGenre.toLowerCase(),
          versionLower: song.versionTag.toLowerCase(),
          musicIdStr: song.musicId.toString(),
          resolvedTranslatedTitle: resolvedTrans,
        ),
      );
    }
    _indexedSongs = indexed;
  }

  void _rebuildFacets() {
    final genreSet = <String>{};
    final versionSet = <String>{};
    for (final song in _allSongs) {
      if (song.genre.isNotEmpty) genreSet.add(song.genre);
      if (song.versionTag.isNotEmpty) versionSet.add(song.versionTag);
    }

    final orderedGenres = <String>[allToken];
    for (final canonical in canonicalGenres.skip(1)) {
      if (genreSet.remove(canonical)) {
        orderedGenres.add(canonical);
      }
    }
    final remainingGenres = genreSet.toList()..sort();
    orderedGenres.addAll(remainingGenres);
    _availableGenres = List<String>.unmodifiable(orderedGenres);

    final versions = versionSet.toList()..sort((a, b) => b.compareTo(a));
    _availableVersions = List<String>.unmodifiable([allToken, ...versions]);

    if (!_availableGenres.contains(_selectedGenre) &&
        _selectedGenre != ultimaToken &&
        _selectedGenre != worldsEndToken) {
      _selectedGenre = allToken;
    }
    if (!_availableVersions.contains(_selectedVersionTag)) {
      _selectedVersionTag = allToken;
    }
  }

  void _rebuildFiltered() {
    final sw = Stopwatch()..start();

    final queryTrimmed = _searchQuery.trim().toLowerCase();
    final tokens = queryTrimmed.isEmpty
        ? const <String>[]
        : queryTrimmed.split(RegExp(r'\s+'));
    final checkGenre = _selectedGenre != allToken;
    final targetGenreLower = _selectedGenre.toLowerCase();
    final checkVersion = _selectedVersionTag != allToken;
    final targetVersionLower = _selectedVersionTag.toLowerCase();
    final checkConst = isConstantFilterActive;
    final lo = _minConstant - 1e-6;
    final hi = _maxConstant + 1e-6;

    final matches = <SongEntry>[];
    for (final item in _indexedSongs) {
      final song = item.song;

      if (_hideLockedInCareer && isSongLocked(song)) {
        continue;
      }

      if (checkGenre) {
        if (_selectedGenre == ultimaToken) {
          if (!song.enableUltima && !isDiffAvailable(song, 4)) continue;
        } else if (_selectedGenre == worldsEndToken) {
          if (!song.isWorldsEnd &&
              item.genreLower != "world's end" &&
              !isDiffAvailable(song, 5)) {
            continue;
          }
        } else if (item.genreLower != targetGenreLower) {
          continue;
        }
      }

      if (checkVersion && item.versionLower != targetVersionLower) {
        continue;
      }

      if (_onlyWithSelectedDifficulty && !isDiffAvailable(song, _selectedDiffIdx)) {
        continue;
      }

      if (checkConst) {
        if (_filterAnyDifficulty) {
          bool anyInRange = false;
          for (final f in song.fumens.values) {
            if (f.enabled && f.constant >= lo && f.constant <= hi) {
              anyInRange = true;
              break;
            }
          }
          if (!anyInRange) continue;
        } else {
          final f = song.fumens[_selectedDiffIdx];
          if (f == null || !f.enabled || f.constant < lo || f.constant > hi) {
            continue;
          }
        }
      }

      if (tokens.isNotEmpty) {
        bool allMatch = true;
        for (final tok in tokens) {
          if (!item.titleLower.contains(tok) &&
              !item.translatedTitleLower.contains(tok) &&
              !item.artistLower.contains(tok) &&
              !item.sortNameLower.contains(tok) &&
              !item.genreLower.contains(tok) &&
              !item.translatedGenreLower.contains(tok) &&
              item.musicIdStr != tok) {
            allMatch = false;
            break;
          }
        }
        if (!allMatch) continue;
      }

      matches.add(song);
    }

    _sortMatches(matches);
    _filteredSongs = List<SongEntry>.unmodifiable(matches);

    sw.stop();
    _lastFilterDurationUs = sw.elapsedMicroseconds;
  }

  void _sortMatches(List<SongEntry> list) {
    final dir = _sortAscending ? 1 : -1;
    final diffIdx = _selectedDiffIdx;

    double effectiveConst(SongEntry s) {
      final f = s.fumens[diffIdx];
      if (f != null && f.enabled) return f.constant;
      return -1.0;
    }

    String effectiveSortTitle(SongEntry s) {
      if (s.sortName.isNotEmpty) return s.sortName.toLowerCase();
      return s.title.toLowerCase();
    }

    list.sort((a, b) {
      int cmp = 0;
      switch (_sortField) {
        case CatalogSortField.defaultId:
          cmp = a.musicId.compareTo(b.musicId);
        case CatalogSortField.constant:
          cmp = effectiveConst(a).compareTo(effectiveConst(b));
        case CatalogSortField.title:
          cmp = effectiveSortTitle(a).compareTo(effectiveSortTitle(b));
        case CatalogSortField.bestScore:
          final sa = bestRecordFor(a.musicId, diffIdx)?.bestScore ?? -1;
          final sb = bestRecordFor(b.musicId, diffIdx)?.bestScore ?? -1;
          cmp = sa.compareTo(sb);
        case CatalogSortField.singleRating:
          final ra = bestRecordFor(a.musicId, diffIdx)?.rating ?? -1.0;
          final rb = bestRecordFor(b.musicId, diffIdx)?.rating ?? -1.0;
          cmp = ra.compareTo(rb);
      }
      if (cmp != 0) return cmp * dir;
      return a.musicId.compareTo(b.musicId);
    });
  }
}
