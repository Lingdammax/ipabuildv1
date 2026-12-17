import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core_types/core_types.dart';

/// Read-only source directories that must never be modified by the client.
bool isProtectedReadOnlyGamePath(String targetPath) {
  final normalized = p.normalize(targetPath).replaceAll('\\', '/').toLowerCase();
  return normalized == 'e:/game/mate' || normalized.startsWith('e:/game/mate/');
}

/// Guards against writing into read-only game asset folders such as E:/Game/mate.
void assertSafeWritablePath(String targetPath) {
  if (isProtectedReadOnlyGamePath(targetPath)) {
    throw FileSystemException(
      'Refusing to write inside read-only game directory E:/Game/mate',
      targetPath,
    );
  }
}

/// Persisted VFS mount configuration for base A000, incremental packs, and extra layers.
class VfsMountConfig {
  const VfsMountConfig({
    this.mateRoot = '',
    this.packDir = '',
    this.extraLayers = const [],
  });

  final String mateRoot;
  final String packDir;
  final List<String> extraLayers;

  VfsMountConfig copyWith({
    String? mateRoot,
    String? packDir,
    List<String>? extraLayers,
  }) =>
      VfsMountConfig(
        mateRoot: mateRoot ?? this.mateRoot,
        packDir: packDir ?? this.packDir,
        extraLayers: extraLayers ?? this.extraLayers,
      );

  Map<String, dynamic> toJson() => {
        'mateRoot': mateRoot,
        'packDir': packDir,
        'extraLayers': extraLayers,
      };

  factory VfsMountConfig.fromJson(Map<String, dynamic> json) => VfsMountConfig(
        mateRoot: (json['mateRoot'] ?? '') as String,
        packDir: (json['packDir'] ?? '') as String,
        extraLayers: ((json['extraLayers'] ?? const []) as List)
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList(),
      );
}

/// An offline play result waiting to be uploaded to a custom server.
class PendingSyncRecord {
  const PendingSyncRecord({
    required this.id,
    required this.profileId,
    required this.result,
    required this.enqueuedAtIso,
    this.retryCount = 0,
    this.lastError,
  });

  final String id;
  final String profileId;
  final PlayResult result;
  final String enqueuedAtIso;
  final int retryCount;
  final String? lastError;

  PendingSyncRecord copyWith({
    int? retryCount,
    String? lastError,
    bool clearError = false,
  }) =>
      PendingSyncRecord(
        id: id,
        profileId: profileId,
        result: result,
        enqueuedAtIso: enqueuedAtIso,
        retryCount: retryCount ?? this.retryCount,
        lastError: clearError ? null : (lastError ?? this.lastError),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'profileId': profileId,
        'result': result.toJson(),
        'enqueuedAtIso': enqueuedAtIso,
        'retryCount': retryCount,
        'lastError': lastError,
      };

  factory PendingSyncRecord.fromJson(Map<String, dynamic> json) => PendingSyncRecord(
        id: (json['id'] ?? '') as String,
        profileId: (json['profileId'] ?? 'local-1') as String,
        result: PlayResult.fromJson(
          (json['result'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{},
        ),
        enqueuedAtIso: (json['enqueuedAtIso'] ?? DateTime.now().toIso8601String()) as String,
        retryCount: (json['retryCount'] ?? 0) as int,
        lastError: json['lastError'] as String?,
      );
}

/// Pure JSON local storage service & global PlayMode controller.
///
/// Persists [GameplaySettings], [SegatoolsConfig], multiple [PlayerProfile]s,
/// [PlayResult] history, pending offline sync queue, and [VfsMountConfig] inside
/// an app-writable directory (never modifying read-only E:/Game/mate).
class LocalStorageService extends ChangeNotifier {
  LocalStorageService({
    this.storageRootOverride,
    this.documentsDirOverride,
    this.inMemoryOnly = false,
    this.isIosOverride,
    this.isAndroidOverride,
    this.androidExternalPacksDirOverride,
  });

  /// Sentinel readme dropped into iOS `Documents/` on first launch so iPadOS /
  /// iOS Files app immediately surfaces `On My iPad -> ChuniMate`.
  static const String iosFilesReadmeFileName = 'Put_Chupack_Here.txt';

  static const String iosFilesReadmeContent =
      'ChuniMate 曲库包目录 / ChuniMate Content Pack Folder\n'
      '==================================================\n'
      '\n'
      '[中文]\n'
      '将 .chupack 曲库包放到此目录（我的 iPad → ChuniMate），\n'
      '重新打开 ChuniMate 即可自动零拷贝直挂全部曲目。\n'
      '也可在游戏内 SYSTEM TEST MENU → 2. CONTENT PACK 中点击\n'
      '「PICK .CHUPACK FROM iOS FILES」直接从文件 App 选取。\n'
      '\n'
      '[English]\n'
      'Place your .chupack archive into this folder (On My iPad -> ChuniMate),\n'
      'then relaunch ChuniMate to auto-mount all songs with zero-copy playback.\n'
      'You can also pick a .chupack from the Files app inside SYSTEM TEST MENU -> 2. CONTENT PACK.\n';

  /// Visible external pack directory name under Android app-specific external
  /// storage (`Android/data/com.chuniport.chuniport_mobile/files/ChuniMatePacks`).
  static const String androidExternalPacksDirName = 'ChuniMatePacks';

  /// Sentinel readme dropped into Android `ChuniMatePacks/` on first launch
  /// so USB MTP and Android file managers immediately show where to drop packs.
  static const String androidFilesReadmeFileName = 'Put_Chupack_Here.txt';

  static const String androidFilesReadmeContent =
      'ChuniMate 安卓曲库包目录 / ChuniMate Android Content Pack Folder\n'
      '==============================================================\n'
      '\n'
      '[中文]\n'
      '将 .chupack 曲库包放到此目录（Android/data/com.chuniport.chuniport_mobile/files/ChuniMatePacks），\n'
      '或在 SYSTEM TEST MENU 里点击从系统文件选取 .chupack，\n'
      '重开即自动零拷贝直挂全部曲目。\n'
      '\n'
      '[English]\n'
      'Place your .chupack archive into this folder (Android/data/com.chuniport.chuniport_mobile/files/ChuniMatePacks),\n'
      'or tap PICK .CHUPACK FROM ANDROID FILES inside SYSTEM TEST MENU -> 2. CONTENT PACK,\n'
      'then relaunch ChuniMate to auto-mount all songs with zero-copy playback.\n';

  final Directory? storageRootOverride;
  final Directory? documentsDirOverride;
  final bool inMemoryOnly;
  final bool? isIosOverride;
  final bool? isAndroidOverride;
  final Directory? androidExternalPacksDirOverride;

  Directory? _rootDir;
  String? _documentsDirPath;
  String? _androidExternalPacksDirPath;
  bool _initialized = false;

  GameplaySettings _settings = const GameplaySettings();
  SegatoolsConfig _segatoolsConfig = const SegatoolsConfig();
  VfsMountConfig _vfsMountConfig = const VfsMountConfig();
  List<PlayerProfile> _profiles = [
    const PlayerProfile(
      id: 'local-1',
      displayName: 'CHUNIMATE',
      accessCode20: '00001234567890123456',
      felicaIdm: '0077B0F971829381',
      playMode: PlayMode.freePlayAllSongs,
    ),
  ];
  String _activeProfileId = 'local-1';
  final Set<int> _careerUnlockedSongIds = <int>{};
  List<PlayResult> _playHistory = <PlayResult>[];
  List<PendingSyncRecord> _pendingSyncQueue = <PendingSyncRecord>[];

  bool get isInitialized => _initialized;
  Directory get rootDirectory {
    final dir = _rootDir;
    if (dir == null) {
      throw StateError('LocalStorageService has not been initialized. Call initialize() first.');
    }
    return dir;
  }

  String get defaultPacksDirectoryPath => p.join(rootDirectory.path, 'packs');
  String get defaultExportsDirectoryPath => p.join(rootDirectory.path, 'exports');
  String get defaultStarterPackDirectoryPath =>
      p.join(rootDirectory.path, 'starter_pack');

  /// App Documents directory path (exposed in iOS Files App under
  /// `On My iPhone -> ChuniMate` when `UIFileSharingEnabled = true`), or `null`
  /// when unavailable or running in-memory.
  String? get documentsDirectoryPath =>
      documentsDirOverride?.path ?? _documentsDirPath;

  /// Visible Android external pack directory path
  /// (`Android/data/com.chuniport.chuniport_mobile/files/ChuniMatePacks`),
  /// or `null` when unavailable or running in-memory.
  String? get androidExternalPacksDirPath =>
      androidExternalPacksDirOverride?.path ?? _androidExternalPacksDirPath;

  GameplaySettings get settings => _settings;
  SegatoolsConfig get segatoolsConfig => _segatoolsConfig;
  VfsMountConfig get vfsMountConfig => _vfsMountConfig;
  List<PlayerProfile> get profiles => List<PlayerProfile>.unmodifiable(_profiles);
  String get activeProfileId => _activeProfileId;
  Set<int> get careerUnlockedSongIds => Set<int>.unmodifiable(_careerUnlockedSongIds);
  List<PlayResult> get playHistory => List<PlayResult>.unmodifiable(_playHistory);
  List<PendingSyncRecord> get pendingSyncQueue =>
      List<PendingSyncRecord>.unmodifiable(_pendingSyncQueue);

  PlayerProfile get activeProfile {
    for (final profile in _profiles) {
      if (profile.id == _activeProfileId) return profile;
    }
    return _profiles.first;
  }

  /// Global play mode controller: freePlayAllSongs vs careerProgression.
  PlayMode get playMode => activeProfile.playMode;
  bool get isFreePlayAllSongs => playMode == PlayMode.freePlayAllSongs;
  bool get isCareerProgression => playMode == PlayMode.careerProgression;

  /// Returns true if a song is playable under the active [PlayMode].
  bool isSongUnlocked(SongEntry song) {
    if (isFreePlayAllSongs) return true;
    if (!song.firstLock) return true;
    return _careerUnlockedSongIds.contains(song.musicId);
  }

  /// Minimum rating in the active profile's Best30 (0.0 if fewer than 30 entries).
  double get best30FloorRating {
    final b30 = [...activeProfile.best30]..sort((a, b) => b.rating.compareTo(a.rating));
    if (b30.length < 30) return 0.0;
    return b30[29].rating;
  }

  /// Lookup map of `'musicId:diffIdx' -> RatingRecord` for quick SongSelect rendering.
  Map<String, RatingRecord> get bestRecordsByChart {
    final map = <String, RatingRecord>{};
    for (final rec in [...activeProfile.best30, ...activeProfile.new20]) {
      final key = '${rec.musicId}:${rec.diffIdx}';
      final existing = map[key];
      if (existing == null || rec.bestScore > existing.bestScore) {
        map[key] = rec;
      }
    }
    return map;
  }

  RatingRecord? bestRecordFor(int musicId, int diffIdx) {
    return bestRecordsByChart['$musicId:$diffIdx'];
  }

  Future<void> initialize() async {
    if (_initialized) return;
    if (inMemoryOnly) {
      _rootDir = storageRootOverride ?? Directory(p.join(Directory.systemTemp.path, 'chunimate_mem'));
      _vfsMountConfig = VfsMountConfig(
        mateRoot: '',
        packDir: defaultPacksDirectoryPath,
        extraLayers: const [],
      );
      _initialized = true;
      notifyListeners();
      return;
    }
    _rootDir = await _resolveWritableRoot();
    if (documentsDirOverride != null) {
      _documentsDirPath = documentsDirOverride!.path;
    } else if (storageRootOverride == null) {
      try {
        final docsDir = await getApplicationDocumentsDirectory();
        _documentsDirPath = docsDir.path;
      } catch (_) {}
    }
    if (!_rootDir!.existsSync()) {
      await _rootDir!.create(recursive: true);
    }
    await Directory(defaultPacksDirectoryPath).create(recursive: true);
    await Directory(defaultExportsDirectoryPath).create(recursive: true);

    final isIos = isIosOverride ?? (!kIsWeb && Platform.isIOS);
    final docsPath = _documentsDirPath?.trim();
    if (isIos && docsPath != null && docsPath.isNotEmpty) {
      await _ensureIosFilesReadme(docsPath);
    }

    final isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    if (isAndroid) {
      String? androidPacksPath;
      if (androidExternalPacksDirOverride != null) {
        androidPacksPath = androidExternalPacksDirOverride!.path;
      } else {
        try {
          final extDir = await getExternalStorageDirectory();
          if (extDir != null && extDir.path.trim().isNotEmpty) {
            androidPacksPath = p.join(extDir.path, androidExternalPacksDirName);
          }
        } catch (_) {}
        if ((androidPacksPath == null || androidPacksPath.trim().isEmpty) &&
            docsPath != null &&
            docsPath.isNotEmpty) {
          androidPacksPath = p.join(docsPath, androidExternalPacksDirName);
        }
      }
      if (androidPacksPath != null && androidPacksPath.trim().isNotEmpty) {
        _androidExternalPacksDirPath = androidPacksPath;
        await _ensureAndroidFilesReadme(androidPacksPath);
      }
    }

    await _loadAllFromDisk();
    _initialized = true;
    notifyListeners();
  }

  /// Ensures `Documents/Put_Chupack_Here.txt` exists on iOS so iPadOS/iOS Files
  /// app exposes `On My iPad -> ChuniMate` immediately on first launch.
  /// Never overwrites an existing file.
  Future<void> _ensureIosFilesReadme(String docsPath) async {
    try {
      final docsDir = Directory(docsPath);
      assertSafeWritablePath(docsDir.path);
      if (!docsDir.existsSync()) {
        await docsDir.create(recursive: true);
      }
      final readmeFile = File(p.join(docsDir.path, iosFilesReadmeFileName));
      assertSafeWritablePath(readmeFile.path);
      if (!readmeFile.existsSync()) {
        await readmeFile.writeAsString(iosFilesReadmeContent, flush: true);
      }
    } catch (_) {
      // Never block app boot if Documents is temporarily unavailable.
    }
  }

  /// Ensures `ChuniMatePacks/Put_Chupack_Here.txt` exists on Android so USB MTP
  /// and Android file managers surface the drop folder immediately on first
  /// launch. Never overwrites an existing file.
  Future<void> _ensureAndroidFilesReadme(String packsPath) async {
    try {
      final packsDir = Directory(packsPath);
      assertSafeWritablePath(packsDir.path);
      if (!packsDir.existsSync()) {
        await packsDir.create(recursive: true);
      }
      final readmeFile = File(p.join(packsDir.path, androidFilesReadmeFileName));
      assertSafeWritablePath(readmeFile.path);
      if (!readmeFile.existsSync()) {
        await readmeFile.writeAsString(androidFilesReadmeContent, flush: true);
      }
    } catch (_) {
      // Never block app boot if external storage is temporarily unavailable.
    }
  }

  Future<Directory> _resolveWritableRoot() async {
    if (storageRootOverride != null) {
      assertSafeWritablePath(storageRootOverride!.path);
      return storageRootOverride!;
    }
    try {
      final supportDir = await getApplicationSupportDirectory();
      final appDir = Directory(p.join(supportDir.path, 'chunimate_data'));
      assertSafeWritablePath(appDir.path);
      return appDir;
    } catch (_) {
      final fallback = Directory(p.join(Directory.systemTemp.path, 'chunimate_data'));
      return fallback;
    }
  }

  File _fileFor(String name) => File(p.join(rootDirectory.path, name));

  Future<void> _loadAllFromDisk() async {
    final settingsJson = await _readJsonMap('gameplay_settings.json');
    if (settingsJson != null) {
      _settings = GameplaySettings.fromJson(settingsJson);
    }

    final segatoolsJson = await _readJsonMap('segatools_config.json');
    if (segatoolsJson != null) {
      _segatoolsConfig = SegatoolsConfig.fromJson(segatoolsJson);
    }

    final vfsJson = await _readJsonMap('vfs_mount_config.json');
    if (vfsJson != null) {
      var loaded = VfsMountConfig.fromJson(vfsJson);
      // Heal stale sandbox `packDir` after iOS IPA reinstall/resign UUID rotation.
      if (loaded.packDir.trim().isNotEmpty &&
          !Directory(loaded.packDir.trim()).existsSync()) {
        loaded = loaded.copyWith(packDir: defaultPacksDirectoryPath);
      }
      _vfsMountConfig = loaded;
    } else {
      final hasDefaultWindowsMate =
          !kIsWeb && Platform.isWindows && Directory('E:/Game/mate').existsSync();
      _vfsMountConfig = VfsMountConfig(
        mateRoot: hasDefaultWindowsMate ? 'E:/Game/mate' : '',
        packDir: defaultPacksDirectoryPath,
        extraLayers: const [],
      );
    }

    final profilesJson = await _readJsonMap('profiles.json');
    if (profilesJson != null) {
      final rawProfiles = (profilesJson['profiles'] as List?) ?? const [];
      final parsed = rawProfiles
          .whereType<Map>()
          .map((m) => PlayerProfile.fromJson(m.cast<String, dynamic>()))
          .toList();
      if (parsed.isNotEmpty) {
        _profiles = parsed;
      }
      final savedActive = profilesJson['activeProfileId'] as String?;
      if (savedActive != null && _profiles.any((e) => e.id == savedActive)) {
        _activeProfileId = savedActive;
      } else {
        _activeProfileId = _profiles.first.id;
      }
      final rawUnlocked = (profilesJson['careerUnlockedSongIds'] as List?) ?? const [];
      _careerUnlockedSongIds
        ..clear()
        ..addAll(rawUnlocked.whereType<num>().map((e) => e.toInt()));
    }

    final historyList = await _readJsonList('play_history.json');
    if (historyList != null) {
      _playHistory = historyList
          .whereType<Map>()
          .map((m) => PlayResult.fromJson(m.cast<String, dynamic>()))
          .toList();
    }

    final pendingList = await _readJsonList('pending_sync_queue.json');
    if (pendingList != null) {
      _pendingSyncQueue = pendingList
          .whereType<Map>()
          .map((m) => PendingSyncRecord.fromJson(m.cast<String, dynamic>()))
          .toList();
    }
  }

  Future<Map<String, dynamic>?> _readJsonMap(String filename) async {
    final file = _fileFor(filename);
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        return decoded.cast<String, dynamic>();
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<List<dynamic>?> _readJsonList(String filename) async {
    final file = _fileFor(filename);
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is List) return decoded;
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<void> _writeJsonAtomic(String filename, Object data) async {
    if (inMemoryOnly) return;
    if (_rootDir == null) {
      await initialize();
    }
    final target = _fileFor(filename);
    assertSafeWritablePath(target.path);
    final encoded = const JsonEncoder.withIndent('  ').convert(data);
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(encoded, flush: true);
    try {
      if (target.existsSync()) {
        await target.delete();
      }
      await tmp.rename(target.path);
    } catch (_) {
      await target.writeAsString(encoded, flush: true);
      if (tmp.existsSync()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> updateSettings(GameplaySettings next) async {
    _settings = next;
    await _writeJsonAtomic('gameplay_settings.json', _settings.toJson());
    notifyListeners();
  }

  Future<void> updateSegatoolsConfig(SegatoolsConfig next) async {
    _segatoolsConfig = next;
    await _writeJsonAtomic('segatools_config.json', _segatoolsConfig.toJson());
    notifyListeners();
  }

  Future<void> updateVfsMountConfig(VfsMountConfig next) async {
    _vfsMountConfig = next;
    await _writeJsonAtomic('vfs_mount_config.json', _vfsMountConfig.toJson());
    notifyListeners();
  }

  Future<void> _persistProfiles() async {
    await _writeJsonAtomic('profiles.json', {
      'activeProfileId': _activeProfileId,
      'profiles': _profiles.map((p) => p.toJson()).toList(),
      'careerUnlockedSongIds': _careerUnlockedSongIds.toList()..sort(),
    });
  }

  Future<void> _persistHistory() async {
    await _writeJsonAtomic(
      'play_history.json',
      _playHistory.map((r) => r.toJson()).toList(),
    );
  }

  Future<void> _persistPendingSyncQueue() async {
    await _writeJsonAtomic(
      'pending_sync_queue.json',
      _pendingSyncQueue.map((item) => item.toJson()).toList(),
    );
  }

  /// Switches global play mode on the active profile.
  Future<void> setPlayMode(PlayMode mode) async {
    final current = activeProfile;
    if (current.playMode == mode) return;
    await updateProfile(current.copyWith(playMode: mode));
  }

  /// Toggles between [PlayMode.freePlayAllSongs] and [PlayMode.careerProgression].
  Future<PlayMode> togglePlayMode() async {
    final next = isFreePlayAllSongs
        ? PlayMode.careerProgression
        : PlayMode.freePlayAllSongs;
    await setPlayMode(next);
    return next;
  }

  Future<void> unlockCareerSong(int musicId) async {
    if (_careerUnlockedSongIds.add(musicId)) {
      await _persistProfiles();
      notifyListeners();
    }
  }

  Future<PlayerProfile> createProfile({
    required String displayName,
    required String accessCode20,
    required String felicaIdm,
    PlayMode playMode = PlayMode.freePlayAllSongs,
    bool selectImmediately = true,
  }) async {
    final id = 'profile-${DateTime.now().microsecondsSinceEpoch}';
    final profile = PlayerProfile(
      id: id,
      displayName: displayName.trim().isEmpty ? 'CHUNIMATE' : displayName.trim(),
      accessCode20: accessCode20,
      felicaIdm: felicaIdm.toUpperCase(),
      playMode: playMode,
    );
    _profiles = [..._profiles, profile];
    if (selectImmediately) {
      _activeProfileId = profile.id;
    }
    await _persistProfiles();
    notifyListeners();
    return profile;
  }

  Future<void> selectProfile(String profileId) async {
    if (!_profiles.any((p) => p.id == profileId)) return;
    _activeProfileId = profileId;
    await _persistProfiles();
    notifyListeners();
  }

  Future<void> updateProfile(PlayerProfile updated) async {
    final idx = _profiles.indexWhere((p) => p.id == updated.id);
    if (idx < 0) {
      _profiles = [..._profiles, updated];
    } else {
      final copy = [..._profiles];
      copy[idx] = updated;
      _profiles = copy;
    }
    await _persistProfiles();
    notifyListeners();
  }

  Future<bool> deleteProfile(String profileId) async {
    if (_profiles.length <= 1) return false;
    final next = _profiles.where((p) => p.id != profileId).toList();
    if (next.length == _profiles.length) return false;
    _profiles = next;
    if (_activeProfileId == profileId) {
      _activeProfileId = _profiles.first.id;
    }
    await _persistProfiles();
    notifyListeners();
    return true;
  }

  /// Records a completed play result locally, updates Best30/New20 & Rating,
  /// and enqueues into the offline pending sync queue when unsynced.
  Future<PlayResult> recordPlayResult(
    PlayResult result, {
    bool isNewVersion = false,
    bool enqueueIfUnsynced = true,
  }) async {
    _playHistory = [result, ..._playHistory];
    await _persistHistory();

    if (!result.practiceMode) {
      final current = activeProfile;
      final singleRating = result.singleRating > 0
          ? result.singleRating
          : ChuniRatingMath.singleSongRating(result.constant, result.score);
      final record = RatingRecord(
        musicId: result.musicId,
        diffIdx: result.diffIdx,
        songTitle: result.songTitle,
        constant: result.constant,
        bestScore: result.score,
        rating: singleRating,
        rank: result.rank,
        isNewVersion: isNewVersion,
        isFullCombo: result.isFullCombo,
        isAllJustice: result.isAllJustice,
        updatedAtIso: result.playedAtIso,
      );

      final updatedBest30 = isNewVersion
          ? [...current.best30]
          : _upsertRatingBucket(current.best30, record, maxEntries: 30);
      final updatedNew20 = isNewVersion
          ? _upsertRatingBucket(current.new20, record, maxEntries: 20)
          : [...current.new20];

      final nextTotalRating =
          ChuniRatingMath.calculateTotalRating(updatedBest30, updatedNew20);

      final updatedProfile = current.copyWith(
        best30: updatedBest30,
        new20: updatedNew20,
        totalRating: nextTotalRating,
        playCount: current.playCount + 1,
      );
      await updateProfile(updatedProfile);

      if (enqueueIfUnsynced && !result.syncedOnline) {
        final pending = PendingSyncRecord(
          id: 'sync-${DateTime.now().microsecondsSinceEpoch}-${result.musicId}-${result.diffIdx}',
          profileId: current.id,
          result: result,
          enqueuedAtIso: DateTime.now().toIso8601String(),
        );
        _pendingSyncQueue = [..._pendingSyncQueue, pending];
        await _persistPendingSyncQueue();
      }
    }

    notifyListeners();
    return result;
  }

  List<RatingRecord> _upsertRatingBucket(
    List<RatingRecord> existing,
    RatingRecord incoming, {
    required int maxEntries,
  }) {
    final map = <String, RatingRecord>{};
    for (final rec in existing) {
      map['${rec.musicId}:${rec.diffIdx}'] = rec;
    }
    final key = '${incoming.musicId}:${incoming.diffIdx}';
    final prev = map[key];
    if (prev == null) {
      map[key] = incoming;
    } else {
      final keepIncomingScore = incoming.bestScore >= prev.bestScore;
      map[key] = RatingRecord(
        musicId: incoming.musicId,
        diffIdx: incoming.diffIdx,
        songTitle: incoming.songTitle,
        constant: incoming.constant,
        bestScore: keepIncomingScore ? incoming.bestScore : prev.bestScore,
        rating: incoming.rating > prev.rating ? incoming.rating : prev.rating,
        rank: keepIncomingScore ? incoming.rank : prev.rank,
        isNewVersion: incoming.isNewVersion,
        isFullCombo: prev.isFullCombo || incoming.isFullCombo,
        isAllJustice: prev.isAllJustice || incoming.isAllJustice,
        updatedAtIso: incoming.updatedAtIso,
      );
    }
    final sorted = map.values.toList()
      ..sort((a, b) {
        final cmp = b.rating.compareTo(a.rating);
        if (cmp != 0) return cmp;
        return b.bestScore.compareTo(a.bestScore);
      });
    return sorted.take(maxEntries).toList();
  }

  /// Marks a pending sync record as successfully uploaded and removes it from queue.
  Future<void> markPendingSyncSucceeded(String pendingId) async {
    final targetIdx = _pendingSyncQueue.indexWhere((e) => e.id == pendingId);
    if (targetIdx < 0) return;
    final target = _pendingSyncQueue[targetIdx];
    _pendingSyncQueue = _pendingSyncQueue.where((e) => e.id != pendingId).toList();

    // Also update matching history record to syncedOnline = true.
    final nextHistory = <PlayResult>[];
    var markedHistory = false;
    for (final item in _playHistory) {
      if (!markedHistory &&
          !item.syncedOnline &&
          item.musicId == target.result.musicId &&
          item.diffIdx == target.result.diffIdx &&
          item.score == target.result.score &&
          item.playedAtIso == target.result.playedAtIso) {
        nextHistory.add(
          PlayResult(
            musicId: item.musicId,
            diffIdx: item.diffIdx,
            songTitle: item.songTitle,
            constant: item.constant,
            score: item.score,
            rank: item.rank,
            singleRating: item.singleRating,
            maxCombo: item.maxCombo,
            totalNotes: item.totalNotes,
            justiceCritical: item.justiceCritical,
            justice: item.justice,
            attack: item.attack,
            miss: item.miss,
            fastCount: item.fastCount,
            lateCount: item.lateCount,
            isFullCombo: item.isFullCombo,
            isAllJustice: item.isAllJustice,
            deltaHistoryMs: item.deltaHistoryMs,
            playedAtIso: item.playedAtIso,
            syncedOnline: true,
            practiceMode: item.practiceMode,
          ),
        );
        markedHistory = true;
      } else {
        nextHistory.add(item);
      }
    }
    _playHistory = nextHistory;
    await _persistPendingSyncQueue();
    await _persistHistory();
    notifyListeners();
  }

  /// Updates retry metadata when a pending sync record fails to upload.
  Future<void> markPendingSyncFailed(String pendingId, String errorMessage) async {
    final idx = _pendingSyncQueue.indexWhere((e) => e.id == pendingId);
    if (idx < 0) return;
    final next = [..._pendingSyncQueue];
    final current = next[idx];
    next[idx] = current.copyWith(
      retryCount: current.retryCount + 1,
      lastError: errorMessage,
    );
    _pendingSyncQueue = next;
    await _persistPendingSyncQueue();
    notifyListeners();
  }

  Future<void> clearPendingSyncQueue() async {
    _pendingSyncQueue = <PendingSyncRecord>[];
    await _persistPendingSyncQueue();
    notifyListeners();
  }
}
