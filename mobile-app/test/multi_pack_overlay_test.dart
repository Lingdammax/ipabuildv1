import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _SongSpec {
  const _SongSpec({
    required this.musicId,
    required this.title,
    this.enableUltima = false,
    this.includeMasterC2s = true,
    this.includeUltimaC2s = false,
    this.disabled = false,
  });

  final int musicId;
  final String title;
  final bool enableUltima;
  final bool includeMasterC2s;
  final bool includeUltimaC2s;
  final bool disabled;
}

class _CountingDartFallbackEngine extends DartFallbackEngine {
  int mountCalls = 0;

  @override
  Future<VfsVersionInfo> mount({
    String? mateRoot,
    String? packDir,
    List<String>? extraLayers,
  }) {
    mountCalls++;
    return super.mount(
      mateRoot: mateRoot,
      packDir: packDir,
      extraLayers: extraLayers,
    );
  }
}

void _writeTestPack(
  File outFile, {
  required String packKind,
  required int major,
  required int minor,
  required int release,
  ChupackVersion? previousVersion,
  bool? requiresBase,
  int generatedAtMs = 1797776400000,
  int? declaredMusicCount,
  int? addedSongs,
  int? updatedSongs,
  bool writePackHeader = true,
  bool writePackManifest = false,
  int hugeManifestExtraFileEntries = 0,
  bool includeUiKit = false,
  bool includeAudioKit = false,
  String? chusanTransContent,
  Map<String, String> extraLightFiles = const <String, String>{},
  List<_SongSpec> songs = const <_SongSpec>[],
  int extraPadBytes = 0,
}) {
  final archive = Archive();

  void addStr(String rel, String text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(rel, bytes.length, bytes));
  }

  addStr(
    'data.conf',
    '[Version]\nName = CHUNITHM\nVerMajor = $major\nVerMinor = $minor\nVerRelease = $release\n',
  );

  if (includeUiKit) {
    addStr('extracted_ui_kit/ui_marker.txt', 'base-ui-kit-$major.$minor.$release');
  }
  if (includeAudioKit) {
    addStr('extracted_audio_kit/audio_marker.txt', 'base-audio-kit-$major.$minor.$release');
  }
  if (chusanTransContent != null) {
    addStr('chusan_trans.txt', chusanTransContent);
  }
  extraLightFiles.forEach((rel, content) => addStr(rel, content));

  for (final song in songs) {
    final padded = song.musicId.toString().padLeft(4, '0');
    final cuePadded = song.musicId.toString().padLeft(6, '0');
    final ultimaBlock = song.enableUltima
        ? '''
    <MusicFumenData>
      <type><id>4</id><str>ULTIMA</str></type>
      <enable>true</enable>
      <file><path>${padded}_04.c2s</path></file>
      <level>15</level>
      <levelDecimal>10</levelDecimal>
    </MusicFumenData>'''
        : '';
    addStr('music/music$padded/Music.xml', '''
<?xml version="1.0" encoding="utf-8"?>
<MusicData>
  <disableFlag>${song.disabled ? 'true' : 'false'}</disableFlag>
  <name><id>${song.musicId}</id><str>${song.title}</str></name>
  <artistName><id>1</id><str>Test Artist</str></artistName>
  <genreNames><list><StringID><id>0</id><str>ORIGINAL</str></StringID></list></genreNames>
  <cueFileName><id>${song.musicId}</id><str>cueFile$cuePadded</str></cueFileName>
  <jaketFile><path>CHU_UI_Jacket_$padded.dds</path></jaketFile>
  <enableUltima>${song.enableUltima ? 'true' : 'false'}</enableUltima>
  <firstLock>false</firstLock>
  <fumens>
    <MusicFumenData>
      <type><id>3</id><str>MASTER</str></type>
      <enable>true</enable>
      <file><path>${padded}_03.c2s</path></file>
      <level>14</level>
      <levelDecimal>50</levelDecimal>
    </MusicFumenData>
    $ultimaBlock
  </fumens>
</MusicData>
''');

    if (!song.disabled && song.includeMasterC2s) {
      addStr(
        'music/music$padded/${padded}_03.c2s',
        'VERSION\t1.13.00\t1.13.00\nBPM_DEF\t180.0\t180.0\t180.0\t180.0\nTAP\t0\t0\t0\t4\n',
      );
    }
    if (!song.disabled && song.includeUltimaC2s) {
      addStr(
        'music/music$padded/${padded}_04.c2s',
        'VERSION\t1.13.00\t1.13.00\nBPM_DEF\t200.0\t200.0\t200.0\t200.0\nTAP\t0\t0\t0\t4\nTAP\t0\t96\t4\t4\n',
      );
    }
    if (!song.disabled) {
      final dummyOgg = List<int>.filled(2048 + extraPadBytes, 0x4F);
      final cueFile = ArchiveFile.noCompress(
        'cueFile/cueFile$cuePadded/music$padded.ogg',
        dummyOgg.length,
        dummyOgg,
      );
      archive.addFile(cueFile);
    }
  }

  final headerMap = <String, dynamic>{
    'format_version': 1,
    'pack_kind': packKind,
    'mobile_authentic': packKind == 'mobile_authentic' || packKind == 'mobile_delta',
    'requires_base': ?requiresBase,
    if (previousVersion != null)
      'previous_version': previousVersion.toJson(),
    'effective_version': <String, dynamic>{
      'name': 'CHUNITHM',
      'major': major,
      'minor': minor,
      'release': release,
    },
    'generated_at_ms': generatedAtMs,
    'music_count': declaredMusicCount ?? songs.where((s) => !s.disabled).length,
    if (addedSongs != null || updatedSongs != null)
      'asset_counts': <String, dynamic>{
        'songs': declaredMusicCount ?? songs.where((s) => !s.disabled).length,
        'added_songs': ?addedSongs,
        'updated_songs': ?updatedSongs,
      },
  };

  if (writePackHeader) {
    addStr('pack_header.json', jsonEncode(headerMap));
  }

  if (writePackManifest) {
    final filesMap = <String, dynamic>{
      'data.conf': <String, dynamic>{
        'rel_path': 'data.conf',
        'sha256': '0' * 64,
        'size': 69,
        'source_layer': 'root',
      },
    };
    for (int i = 0; i < hugeManifestExtraFileEntries; i++) {
      final key = 'ddsImage/ddsImage${i.toString().padLeft(6, '0')}/img_$i.dds';
      filesMap[key] = <String, dynamic>{
        'rel_path': key,
        'sha256': 'a' * 64,
        'size': 4096,
        'source_layer': 'A000',
      };
    }
    final manifestMap = <String, dynamic>{
      ...headerMap,
      'files': filesMap,
    };
    addStr('pack_manifest.json', jsonEncode(manifestMap));
  }

  final zipBytes = ZipEncoder().encode(archive);
  outFile.parent.createSync(recursive: true);
  outFile.writeAsBytesSync(zipBytes, flush: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpRoot;

  setUp(() {
    clearPackMetaMemoryCache();
    tmpRoot = Directory.systemTemp.createTempSync('chunimate_multi_pack_');
  });

  tearDown(() {
    clearPackMetaMemoryCache();
    if (tmpRoot.existsSync()) {
      try {
        tmpRoot.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  group('ChupackPackMeta fast probe, cache, and deterministic sorting', () {
    test('reads pack_header.json fast path, slices huge legacy pack_manifest.json, and caches by (fileName, size, mtimeMs)', () async {
      final cacheDir = Directory(p.join(tmpRoot.path, 'packs'))..createSync();

      // 1. Pack with `<1KB` pack_header.json.
      final deltaFile = File(p.join(tmpRoot.path, 'delta_v25014.chupack'));
      _writeTestPack(
        deltaFile,
        packKind: 'mobile_delta',
        major: 2,
        minor: 50,
        release: 14,
        previousVersion: const ChupackVersion(major: 2, minor: 50, release: 1),
        requiresBase: true,
        generatedAtMs: 1797776400000,
        declaredMusicCount: 63,
        addedSongs: 59,
        updatedSongs: 4,
        writePackHeader: true,
        songs: const [_SongSpec(musicId: 2601, title: 'Delta New Song')],
      );

      final deltaMeta = await readPackMeta(deltaFile, cacheDir: cacheDir);
      expect(deltaMeta.packKind, 'mobile_delta');
      expect(deltaMeta.role, ChupackRole.delta);
      expect(deltaMeta.tier, 2);
      expect(deltaMeta.requiresBase, isTrue);
      expect(deltaMeta.effectiveVersion, const ChupackVersion(major: 2, minor: 50, release: 14));
      expect(deltaMeta.previousVersion, const ChupackVersion(major: 2, minor: 50, release: 1));
      expect(deltaMeta.musicCount, 63);
      expect(deltaMeta.addedSongs, 59);
      expect(deltaMeta.updatedSongs, 4);

      // 2. Legacy pack WITHOUT pack_header.json, WITH large >300KB pack_manifest.json!
      final legacyBaseFile = File(p.join(tmpRoot.path, 'legacy_full.chupack'));
      _writeTestPack(
        legacyBaseFile,
        packKind: 'mobile_authentic',
        major: 2,
        minor: 50,
        release: 1,
        generatedAtMs: 1790000000000,
        declaredMusicCount: 2245,
        writePackHeader: false,
        writePackManifest: true,
        hugeManifestExtraFileEntries: 2500, // >350 KB uncompressed manifest
        songs: const [_SongSpec(musicId: 1001, title: 'Legacy Base Song')],
      );

      final legacyMeta = await readPackMeta(legacyBaseFile, cacheDir: cacheDir);
      expect(legacyMeta.packKind, 'mobile_authentic');
      expect(legacyMeta.role, ChupackRole.base);
      expect(legacyMeta.tier, 1);
      expect(legacyMeta.requiresBase, isFalse);
      expect(legacyMeta.effectiveVersion, const ChupackVersion(major: 2, minor: 50, release: 1));
      expect(legacyMeta.musicCount, 2245);

      // 3. Disk cache hit survives memory cache clear & path move (iOS UUID rotation!).
      final cacheFile = File(p.join(cacheDir.path, '.pack_meta_cache.json'));
      expect(cacheFile.existsSync(), isTrue);
      clearPackMetaMemoryCache();

      final movedDir = Directory(p.join(tmpRoot.path, 'NEW_UUID'))..createSync();
      final movedDelta = deltaFile.copySync(p.join(movedDir.path, p.basename(deltaFile.path)));
      movedDelta.setLastModifiedSync(deltaFile.lastModifiedSync());

      final cachedHit = await readPackMeta(movedDelta, cacheDir: cacheDir);
      expect(cachedHit.archivePath, movedDelta.path);
      expect(cachedHit.effectiveVersion, deltaMeta.effectiveVersion);
      expect(cachedHit.musicCount, 63);
    });

    test('compareChupackMeta & sortChupackFiles enforce Tier 0 < Tier 1 < Tier 2 < Tier 3 even with adversarial names', () async {
      final starter = File(p.join(tmpRoot.path, 'zzz_starter_pack.chupack'));
      final base = File(p.join(tmpRoot.path, 'yyy_full_library.chupack'));
      final delta2 = File(p.join(tmpRoot.path, 'aaa_delta_newest.chupack'));
      final delta1 = File(p.join(tmpRoot.path, 'mmm_delta_earlier.chupack'));
      final customA = File(p.join(tmpRoot.path, '000_custom_b.chupack'));
      final customB = File(p.join(tmpRoot.path, '000_custom_a.chupack'));

      _writeTestPack(starter, packKind: 'starter', major: 2, minor: 50, release: 0, declaredMusicCount: 6);
      _writeTestPack(base, packKind: 'mobile_authentic', major: 2, minor: 50, release: 1, declaredMusicCount: 2245);
      _writeTestPack(
        delta1,
        packKind: 'mobile_delta',
        major: 2,
        minor: 50,
        release: 14,
        previousVersion: const ChupackVersion(major: 2, minor: 50, release: 1),
        requiresBase: true,
        generatedAtMs: 1000,
      );
      _writeTestPack(
        delta2,
        packKind: 'mobile_delta',
        major: 2,
        minor: 50,
        release: 20,
        previousVersion: const ChupackVersion(major: 2, minor: 50, release: 14),
        requiresBase: true,
        generatedAtMs: 2000,
      );
      _writeTestPack(customA, packKind: 'custom', major: 2, minor: 50, release: 1);
      _writeTestPack(customB, packKind: 'custom', major: 2, minor: 50, release: 1);

      // Deliberately shuffled order!
      final sorted = await sortChupackFiles(
        [delta2, customA, base, customB, starter, delta1],
        cacheDir: tmpRoot,
      );

      expect(
        sorted.map((f) => p.basename(f.path)).toList(),
        equals([
          'zzz_starter_pack.chupack',
          'yyy_full_library.chupack',
          'mmm_delta_earlier.chupack',
          'aaa_delta_newest.chupack',
          '000_custom_b.chupack', // preserves manual order for Tier 3!
          '000_custom_a.chupack',
        ]),
      );
    });
  });

  group('T4: Multi-pack auto-discovery, deduplication, Starter auto-drop, and single-shot mount', () {
    test('Android discovers ALL Base + Delta1 + Delta2 across ChuniMatePacks & Documents, drops Starter, and mounts ONCE in Base < Delta1 < Delta2 order', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'android_support'));
      final extPacksDir = Directory(p.join(tmpRoot.path, 'ChuniMatePacks'))..createSync();
      final docsDir = Directory(p.join(tmpRoot.path, 'Documents'))..createSync();

      // Adversarial names that would sort WRONG alphabetically!
      final basePack = File(p.join(extPacksDir.path, 'zzz_ChuniMate-Authentic-FullLibrary.chupack'));
      final delta2Pack = File(p.join(extPacksDir.path, 'aaa_Update2.chupack'));
      final delta1Pack = File(p.join(docsDir.path, 'mmm_Update1.chupack'));
      final starterPack = File(p.join(extPacksDir.path, 'ChuniMate-Starter-6Songs.chupack'));
      // Duplicate filename in Documents (lower priority dir) must lose to ChuniMatePacks!
      final dupBaseInDocs = File(p.join(docsDir.path, 'zzz_ChuniMate-Authentic-FullLibrary.chupack'));

      _writeTestPack(
        starterPack,
        packKind: 'starter',
        major: 2,
        minor: 50,
        release: 0,
        declaredMusicCount: 6,
        songs: const [_SongSpec(musicId: 99, title: 'Starter Only')],
      );
      _writeTestPack(
        basePack,
        packKind: 'mobile_authentic',
        major: 2,
        minor: 50,
        release: 1,
        declaredMusicCount: 2245,
        includeUiKit: true,
        includeAudioKit: true,
        songs: const [
          _SongSpec(musicId: 24, title: 'Donut Hole Base'),
          _SongSpec(musicId: 100, title: 'Base Shared Song'),
        ],
      );
      _writeTestPack(
        dupBaseInDocs,
        packKind: 'mobile_authentic',
        major: 2,
        minor: 50,
        release: 1,
        declaredMusicCount: 2245,
        songs: const [_SongSpec(musicId: 100, title: 'Stale Docs Duplicate')],
      );
      _writeTestPack(
        delta1Pack,
        packKind: 'mobile_delta',
        major: 2,
        minor: 50,
        release: 14,
        previousVersion: const ChupackVersion(major: 2, minor: 50, release: 1),
        requiresBase: true,
        songs: const [
          _SongSpec(
            musicId: 24,
            title: 'Donut Hole Delta1',
            enableUltima: true,
            includeMasterC2s: false,
            includeUltimaC2s: true,
          ),
          _SongSpec(musicId: 2601, title: 'Delta1 Track'),
        ],
      );
      _writeTestPack(
        delta2Pack,
        packKind: 'mobile_delta',
        major: 2,
        minor: 50,
        release: 20,
        previousVersion: const ChupackVersion(major: 2, minor: 50, release: 14),
        requiresBase: true,
        songs: const [
          _SongSpec(musicId: 2601, title: 'Delta2 Overridden Track'),
          _SongSpec(musicId: 2700, title: 'Delta2 Brand New Track'),
        ],
      );

      final storage = LocalStorageService(
        storageRootOverride: storageDir,
        documentsDirOverride: docsDir,
        androidExternalPacksDirOverride: extPacksDir,
        isAndroidOverride: true,
        isIosOverride: false,
      );
      await storage.initialize();
      await storage.updateVfsMountConfig(storage.vfsMountConfig.copyWith(mateRoot: ''));

      final bridge = _CountingDartFallbackEngine();
      addTearDown(bridge.dispose);
      final mgr = PackUpgradeManager(bridge: bridge, storage: storage);

      final diff = await mgr.maybeInstallAndroidExternalPacks(isAndroidOverride: true);
      expect(diff, isNotNull);
      expect(diff!.validationPassed, isTrue);
      // Must perform EXACTLY ONE bridge.mount across all 3 packs!
      expect(bridge.mountCalls, equals(1));
      expect(diff.afterVersion, equals('CHUNITHM v2.50.20'));

      // Starter auto-dropped; exact deterministic order Base < Delta1 < Delta2;
      // ChuniMatePacks won duplicate basename over Documents!
      expect(
        storage.vfsMountConfig.extraLayers,
        equals([basePack.path, delta1Pack.path, delta2Pack.path]),
      );

      final songs = await bridge.queryCatalog();
      expect(songs.map((s) => s.musicId).toList(), equals([24, 100, 2601, 2700]));
      expect(songs.firstWhere((s) => s.musicId == 100).title, equals('Base Shared Song'));
      expect(songs.firstWhere((s) => s.musicId == 24).enableUltima, isTrue);
      expect(songs.firstWhere((s) => s.musicId == 2601).title, equals('Delta2 Overridden Track'));

      // Subsequent call is a fast no-op (0 additional mounts).
      final noop = await mgr.maybeInstallAndroidExternalPacks(isAndroidOverride: true);
      expect(noop, isNull);
      expect(bridge.mountCalls, equals(1));
    });

    test('iOS combines writable Documents Delta + read-only BundledPack Base in ONE mount without skipping BundledPack fallback', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'ios_support'));
      final docsDir = Directory(p.join(tmpRoot.path, 'Documents'))..createSync();
      final bundledDir = Directory(p.join(tmpRoot.path, 'BundledPack'))..createSync();

      final baseInBundle = File(p.join(bundledDir.path, 'ChuniMate-Authentic-FullLibrary.chupack'));
      final deltaInDocs = File(p.join(docsDir.path, 'ChuniMate-Delta-v2.50.14-A070-A112.chupack'));

      _writeTestPack(
        baseInBundle,
        packKind: 'mobile_authentic',
        major: 2,
        minor: 50,
        release: 1,
        declaredMusicCount: 2245,
        includeUiKit: true,
        includeAudioKit: true,
        songs: const [_SongSpec(musicId: 1001, title: 'Bundled Base Track')],
      );
      _writeTestPack(
        deltaInDocs,
        packKind: 'mobile_delta',
        major: 2,
        minor: 50,
        release: 14,
        previousVersion: const ChupackVersion(major: 2, minor: 50, release: 1),
        requiresBase: true,
        songs: const [_SongSpec(musicId: 2601, title: 'Documents Delta Track')],
      );

      final storage = LocalStorageService(
        storageRootOverride: storageDir,
        documentsDirOverride: docsDir,
        isIosOverride: true,
        isAndroidOverride: false,
      );
      await storage.initialize();
      await storage.updateVfsMountConfig(storage.vfsMountConfig.copyWith(mateRoot: ''));

      final bridge = _CountingDartFallbackEngine();
      addTearDown(bridge.dispose);
      final mgr = PackUpgradeManager(bridge: bridge, storage: storage);

      final diff = await mgr.maybeInstallIosExternalPacks(
        bundledPackDirOverride: bundledDir.path,
        documentsDirOverride: docsDir.path,
        isIosOverride: true,
      );
      expect(diff, isNotNull);
      expect(diff!.validationPassed, isTrue);
      expect(bridge.mountCalls, equals(1));
      expect(storage.vfsMountConfig.extraLayers, equals([baseInBundle.path, deltaInDocs.path]));
      expect(diff.afterVersion, equals('CHUNITHM v2.50.14'));
      expect((await bridge.queryCatalog()).map((s) => s.musicId), equals([1001, 2601]));
      expect(mgr.hasMissingBaseWarning(), isFalse);
    });

    test('Windows maybeSyncWindowsPacksDir discovers & sorts packs/ and hasMissingBaseWarning flags Delta-only stack', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'win_support'));
      final storage = LocalStorageService(storageRootOverride: storageDir);
      await storage.initialize();
      await storage.updateVfsMountConfig(storage.vfsMountConfig.copyWith(mateRoot: ''));

      final packsDir = Directory(storage.defaultPacksDirectoryPath);
      final deltaOnly = File(p.join(packsDir.path, 'ChuniMate-Delta-v2.50.14-A070-A112.chupack'));
      _writeTestPack(
        deltaOnly,
        packKind: 'mobile_delta',
        major: 2,
        minor: 50,
        release: 14,
        requiresBase: true,
        songs: const [_SongSpec(musicId: 2601, title: 'Orphan Delta Track')],
      );

      final bridge = _CountingDartFallbackEngine();
      addTearDown(bridge.dispose);
      final mgr = PackUpgradeManager(bridge: bridge, storage: storage);

      final diff1 = await mgr.maybeSyncWindowsPacksDir(isWindowsOverride: true);
      expect(diff1, isNotNull);
      expect(diff1!.validationPassed, isTrue);
      expect(mgr.hasMissingBaseWarning(storage.vfsMountConfig), isTrue);

      // Adding Base resolves the missing-base warning cleanly!
      final baseInPacks = File(p.join(packsDir.path, 'ChuniMate-Authentic-FullLibrary.chupack'));
      _writeTestPack(
        baseInPacks,
        packKind: 'mobile_authentic',
        major: 2,
        minor: 50,
        release: 1,
        declaredMusicCount: 2245,
        songs: const [_SongSpec(musicId: 1001, title: 'Windows Base Track')],
      );

      final diff2 = await mgr.maybeSyncWindowsPacksDir(isWindowsOverride: true);
      expect(diff2, isNotNull);
      expect(storage.vfsMountConfig.extraLayers, equals([baseInPacks.path, deltaOnly.path]));
      expect(mgr.hasMissingBaseWarning(storage.vfsMountConfig), isFalse);
    });
  });

  group('T6: iOS container UUID rotation, v2 light-mount 0-write reuse, and monotonic data.conf', () {
    test('preserves Base UI/audio kits alongside Delta light assets, rebinds rotated UUID with 0 light writes, and never regresses data.conf', () async {
      final storageRoot = Directory(p.join(tmpRoot.path, 'app_support'))..createSync();
      final docsV1 = Directory(p.join(tmpRoot.path, 'UUID_V1', 'Documents'))..createSync(recursive: true);
      final docsV2 = Directory(p.join(tmpRoot.path, 'UUID_V2', 'Documents'))..createSync(recursive: true);

      final baseV1 = File(p.join(docsV1.path, 'ChuniMate-Authentic-FullLibrary.chupack'));
      final deltaV1 = File(p.join(docsV1.path, 'ChuniMate-Delta-v2.50.14-A070-A112.chupack'));

      _writeTestPack(
        baseV1,
        packKind: 'mobile_authentic',
        major: 2,
        minor: 50,
        release: 1,
        declaredMusicCount: 2245,
        includeUiKit: true,
        includeAudioKit: true,
        chusanTransContent: 'BaseTrans\tBase\n',
        songs: const [_SongSpec(musicId: 1001, title: 'Base Track')],
      );
      _writeTestPack(
        deltaV1,
        packKind: 'mobile_delta',
        major: 2,
        minor: 50,
        release: 14,
        previousVersion: const ChupackVersion(major: 2, minor: 50, release: 1),
        requiresBase: true,
        includeUiKit: false,
        includeAudioKit: false,
        chusanTransContent: 'DeltaTrans\tDeltaUpdated\n',
        extraLightFiles: const {'stage/stage000099/Stage.xml': '<StageData/>'},
        songs: const [_SongSpec(musicId: 2601, title: 'Delta Track')],
      );

      // Boot 1 on UUID_V1.
      final storage1 = LocalStorageService(
        storageRootOverride: storageRoot,
        documentsDirOverride: docsV1,
        isIosOverride: true,
      );
      await storage1.initialize();
      await storage1.updateVfsMountConfig(storage1.vfsMountConfig.copyWith(mateRoot: ''));
      final bridge1 = DartFallbackEngine();
      addTearDown(bridge1.dispose);
      final mgr1 = PackUpgradeManager(bridge: bridge1, storage: storage1);

      final diff1 = await mgr1.maybeInstallIosExternalPacks(
        bundledPackDirOverride: p.join(tmpRoot.path, 'empty_bundle'),
        documentsDirOverride: docsV1.path,
        isIosOverride: true,
      );
      expect(diff1, isNotNull);
      expect(diff1!.afterVersion, equals('CHUNITHM v2.50.14'));

      final packsDir = storage1.defaultPacksDirectoryPath;
      final uiMarker = File(p.join(packsDir, 'extracted_ui_kit', 'ui_marker.txt'));
      final audioMarker = File(p.join(packsDir, 'extracted_audio_kit', 'audio_marker.txt'));
      final stageXml = File(p.join(packsDir, 'stage', 'stage000099', 'Stage.xml'));
      final transFile = File(p.join(packsDir, 'chusan_trans.txt'));
      final dataConfFile = File(p.join(packsDir, 'data.conf'));
      final stateFile = File(p.join(packsDir, '.light_mount_state.json'));

      // Base kits preserved AND Delta light assets extracted AND data.conf == 2.50.14!
      expect(uiMarker.existsSync(), isTrue);
      expect(audioMarker.existsSync(), isTrue);
      expect(stageXml.existsSync(), isTrue);
      expect(transFile.readAsStringSync(), contains('DeltaUpdated'));
      expect(
        ChupackVersion.parseDataConf(dataConfFile.readAsStringSync()),
        equals(const ChupackVersion(major: 2, minor: 50, release: 14)),
      );

      final stateJson = jsonDecode(stateFile.readAsStringSync()) as Map<String, dynamic>;
      expect(stateJson['schemaVersion'], equals(2));
      expect(stateJson['highestDataConfVersion'], equals([2, 50, 14]));
      expect((stateJson['packs'] as Map).keys, containsAll([
        'chunimate-authentic-fulllibrary.chupack',
        'chunimate-delta-v2.50.14-a070-a112.chupack',
      ]));

      // Stamp sentinel mtime in the past on light asset files to prove 0-byte re-write!
      final sentinelTime = DateTime.utc(2025, 1, 1, 0, 0, 0);
      uiMarker.setLastModifiedSync(sentinelTime);
      audioMarker.setLastModifiedSync(sentinelTime);
      stageXml.setLastModifiedSync(sentinelTime);
      dataConfFile.setLastModifiedSync(sentinelTime);

      // Simulate iOS IPA reinstall: copy packs to UUID_V2 & remove UUID_V1!
      final baseV2 = baseV1.copySync(p.join(docsV2.path, p.basename(baseV1.path)));
      final deltaV2 = deltaV1.copySync(p.join(docsV2.path, p.basename(deltaV1.path)));
      docsV1.deleteSync(recursive: true);

      // Boot 2 on UUID_V2 (stale UUID_V1 persisted in vfs_mount_config.json).
      final storage2 = LocalStorageService(
        storageRootOverride: storageRoot,
        documentsDirOverride: docsV2,
        isIosOverride: true,
      );
      await storage2.initialize();
      final bridge2 = DartFallbackEngine();
      addTearDown(bridge2.dispose);
      final mgr2 = PackUpgradeManager(bridge: bridge2, storage: storage2);
      await mgr2.mountCurrent();

      final diff2 = await mgr2.maybeInstallIosExternalPacks(
        bundledPackDirOverride: p.join(tmpRoot.path, 'empty_bundle'),
        documentsDirOverride: docsV2.path,
        isIosOverride: true,
      );
      expect(diff2, isNotNull);
      expect(diff2!.validationPassed, isTrue);
      expect(diff2.validationMessage, contains('reused cached light assets'));
      expect(diff2.afterVersion, equals('CHUNITHM v2.50.14'));
      expect(storage2.vfsMountConfig.extraLayers, equals([baseV2.path, deltaV2.path]));

      // Verify ZERO writes to light assets and packs/data.conf!
      expect(uiMarker.lastModifiedSync().toUtc(), equals(sentinelTime));
      expect(audioMarker.lastModifiedSync().toUtc(), equals(sentinelTime));
      expect(stageXml.lastModifiedSync().toUtc(), equals(sentinelTime));
      expect(dataConfFile.lastModifiedSync().toUtc(), equals(sentinelTime));

      // Even explicitly rebinding Base alone must NEVER regress packs/data.conf below 2.50.14!
      await mgr2.mountChupackZeroCopy(baseV2.path);
      expect(
        ChupackVersion.parseDataConf(dataConfFile.readAsStringSync()),
        equals(const ChupackVersion(major: 2, minor: 50, release: 14)),
      );
      expect(dataConfFile.lastModifiedSync().toUtc(), equals(sentinelTime));
    });
  });

  group('T7: Windows <128 MiB small delta overlays Base without extraction or priority inversion', () {
    test('importing a tiny (<10 KB) Delta .chupack defaults to zero-copy Band 3 and overrides Base cleanly', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 'win_t7'));
      final storage = LocalStorageService(storageRootOverride: storageDir);
      await storage.initialize();
      await storage.updateVfsMountConfig(storage.vfsMountConfig.copyWith(mateRoot: ''));

      final externalDir = Directory(p.join(tmpRoot.path, 'downloads'))..createSync();
      final baseFile = File(p.join(externalDir.path, 'ChuniMate-Authentic-FullLibrary.chupack'));
      final smallDeltaFile = File(p.join(externalDir.path, 'ChuniMate-Delta-v2.50.14-A070-A112.chupack'));

      _writeTestPack(
        baseFile,
        packKind: 'mobile_authentic',
        major: 2,
        minor: 50,
        release: 1,
        declaredMusicCount: 2245,
        includeUiKit: true,
        includeAudioKit: true,
        songs: const [
          _SongSpec(musicId: 24, title: 'Donut Hole', enableUltima: false),
          _SongSpec(musicId: 100, title: 'Base Classic'),
        ],
      );
      _writeTestPack(
        smallDeltaFile,
        packKind: 'mobile_delta',
        major: 2,
        minor: 50,
        release: 14,
        previousVersion: const ChupackVersion(major: 2, minor: 50, release: 1),
        requiresBase: true,
        songs: const [
          // Updates existing song 24 adding ULTIMA without duplicating MASTER .c2s!
          _SongSpec(
            musicId: 24,
            title: 'Donut Hole',
            enableUltima: true,
            includeMasterC2s: false,
            includeUltimaC2s: true,
          ),
          _SongSpec(musicId: 2601, title: 'New Delta Anthem'),
        ],
      );

      // Confirm delta is tiny (<< 128 MiB).
      expect(smallDeltaFile.lengthSync(), lessThan(128 * 1024 * 1024));

      final bridge = DartFallbackEngine();
      addTearDown(bridge.dispose);
      final mgr = PackUpgradeManager(bridge: bridge, storage: storage);

      // Import Base, then import tiny Delta WITHOUT setting preferZeroCopy!
      final baseDiff = await mgr.importOrUpgradePack(baseFile.path);
      expect(baseDiff.validationPassed, isTrue);
      expect(baseDiff.afterVersion, equals('CHUNITHM v2.50.1'));
      expect(baseDiff.afterSongCount, equals(2));

      final deltaDiff = await mgr.importOrUpgradePack(smallDeltaFile.path);
      expect(deltaDiff.validationPassed, isTrue);
      expect(deltaDiff.beforeVersion, equals('CHUNITHM v2.50.1'));
      expect(deltaDiff.afterVersion, equals('CHUNITHM v2.50.14'));
      expect(deltaDiff.beforeSongCount, equals(2));
      expect(deltaDiff.afterSongCount, equals(3));
      expect(deltaDiff.addedSongIds, equals([2601]));
      expect(deltaDiff.updatedSongIds, equals([24]));

      // NO full extraction to packs/music/ or packs/cueFile/!
      expect(Directory(p.join(storage.defaultPacksDirectoryPath, 'music')).existsSync(), isFalse);
      expect(Directory(p.join(storage.defaultPacksDirectoryPath, 'cueFile')).existsSync(), isFalse);

      // Both sit in Band 3 (extraLayers) with Base < Delta priority!
      expect(storage.vfsMountConfig.extraLayers, equals([baseFile.path, smallDeltaFile.path]));
      final chupackLayers = bridge.versionInfo!.layers.where((l) => l.kind == 'chupack').toList();
      expect(chupackLayers.length, equals(2));
      expect(chupackLayers[0].path, equals(baseFile.path));
      expect(chupackLayers[1].path, equals(smallDeltaFile.path));
      expect(chupackLayers[1].priority, greaterThan(chupackLayers[0].priority));

      // Cross-layer chart loading: ULTIMA from Delta, MASTER still readable from Base!
      final ultChart = await bridge.loadChart(24, 4);
      final masChart = await bridge.loadChart(24, 3);
      expect(ultChart.notes.length, equals(2));
      expect(masChart.notes.length, equals(1));
    });
  });

  group('T8: disableFlag=true song removal and uninstallDeltaLayer rollback preserving user_data/', () {
    test('hides disabled songs in DartFallbackEngine and cleanly rolls back Delta without touching user_data/', () async {
      final storageDir = Directory(p.join(tmpRoot.path, 't8_support'));
      final storage = LocalStorageService(storageRootOverride: storageDir);
      await storage.initialize();
      await storage.updateVfsMountConfig(storage.vfsMountConfig.copyWith(mateRoot: ''));

      // Create protected user_data save files that MUST remain 100% untouched.
      final userDataFile1 = File(p.join(storageDir.path, 'user_data', 'scores.json'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{"bestScore":1009900,"player":"CHUNI"}', flush: true);
      final userDataFile2 = File(p.join(storage.defaultPacksDirectoryPath, 'user_data', 'save.db'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('SQLITE_USER_DATA_GUARD', flush: true);

      final packsDir = Directory(storage.defaultPacksDirectoryPath);
      final basePack = File(p.join(packsDir.path, 'ChuniMate-Authentic-FullLibrary.chupack'));
      final deltaPack = File(p.join(packsDir.path, 'ChuniMate-Delta-v2.50.14-A070-A112.chupack'));

      _writeTestPack(
        basePack,
        packKind: 'mobile_authentic',
        major: 2,
        minor: 50,
        release: 1,
        declaredMusicCount: 2,
        includeUiKit: true,
        includeAudioKit: true,
        songs: const [
          _SongSpec(musicId: 1001, title: 'Active Base Track'),
          _SongSpec(musicId: 1002, title: 'Removed By Official Update'),
        ],
      );
      _writeTestPack(
        deltaPack,
        packKind: 'mobile_delta',
        major: 2,
        minor: 50,
        release: 14,
        previousVersion: const ChupackVersion(major: 2, minor: 50, release: 1),
        requiresBase: true,
        songs: const [
          _SongSpec(musicId: 1002, title: 'Removed By Official Update', disabled: true),
          _SongSpec(musicId: 2001, title: 'Delta Exclusive Track'),
        ],
      );

      final bridge = DartFallbackEngine();
      addTearDown(bridge.dispose);
      final mgr = PackUpgradeManager(bridge: bridge, storage: storage);

      // 1. Mount Base + Delta -> song 1002 MUST be removed by disableFlag=true!
      final mountDiff = await mgr.syncDiscoveredChupacks([deltaPack, basePack]);
      expect(mountDiff, isNotNull);
      expect(mountDiff!.afterVersion, equals('CHUNITHM v2.50.14'));
      final overlaySongs = await bridge.queryCatalog();
      expect(overlaySongs.map((s) => s.musicId).toList(), equals([1001, 2001]));
      expect(overlaySongs.any((s) => s.musicId == 1002), isFalse);

      // 2. Uninstall Delta WITHOUT deleting file -> rolls back to v2.50.1 & restores song 1002!
      final rollbackDiff = await mgr.uninstallDeltaLayer(
        deltaPack.path,
        deleteArchiveFile: false,
      );
      expect(rollbackDiff.validationPassed, isTrue);
      expect(rollbackDiff.beforeVersion, equals('CHUNITHM v2.50.14'));
      expect(rollbackDiff.afterVersion, equals('CHUNITHM v2.50.1'));
      expect(rollbackDiff.removedSongIds, equals([2001]));
      expect(rollbackDiff.addedSongIds, equals([1002]));
      expect(deltaPack.existsSync(), isTrue);

      final rolledBackSongs = await bridge.queryCatalog();
      expect(rolledBackSongs.map((s) => s.musicId).toList(), equals([1001, 1002]));
      expect(
        ChupackVersion.parseDataConf(
          File(p.join(storage.defaultPacksDirectoryPath, 'data.conf')).readAsStringSync(),
        ),
        equals(const ChupackVersion(major: 2, minor: 50, release: 1)),
      );

      // Subsequent auto-discovery does NOT silently re-mount the disabled delta.
      final resync = await mgr.maybeSyncWindowsPacksDir(isWindowsOverride: true);
      expect(resync, isNull);
      expect((await bridge.queryCatalog()).map((s) => s.musicId).toList(), equals([1001, 1002]));

      // 3. Re-mount Delta explicitly, then uninstall WITH deleteArchiveFile: true.
      await mgr.mountChupackZeroCopy(deltaPack.path);
      expect((await bridge.queryCatalog()).map((s) => s.musicId).toList(), equals([1001, 2001]));

      final deleteDiff = await mgr.uninstallDeltaLayer(
        deltaPack.path,
        deleteArchiveFile: true,
      );
      expect(deleteDiff.validationPassed, isTrue);
      expect(deleteDiff.afterVersion, equals('CHUNITHM v2.50.1'));
      expect(deltaPack.existsSync(), isFalse);
      expect((await bridge.queryCatalog()).map((s) => s.musicId).toList(), equals([1001, 1002]));

      // Protected user_data/ files are 100% untouched throughout!
      expect(userDataFile1.existsSync(), isTrue);
      expect(userDataFile1.readAsStringSync(), equals('{"bestScore":1009900,"player":"CHUNI"}'));
      expect(userDataFile2.existsSync(), isTrue);
      expect(userDataFile2.readAsStringSync(), equals('SQLITE_USER_DATA_GUARD'));
    });
  });

  group('T5 Real E2E: 7.2GB FullLibrary.chupack + Delta-v2.50.14-A070-A112.chupack', () {
    const realBasePath = r'E:\ChuniPort\RELEASE\ChuniMate-Authentic-FullLibrary.chupack';
    const realDeltaPath = r'E:\ChuniPort\RELEASE\ChuniMate-Delta-v2.50.14-A070-A112.chupack';
    final bothExist = File(realBasePath).existsSync() && File(realDeltaPath).existsSync();

    test(
      'mounts real Base + Delta to v2.50.14 (2,304 songs), verifies 4 ULTIMA updates + new song chart/jacket/ogg, and cleanly rolls back to v2.50.1 (2,245 songs)',
      () async {
        final storageDir = Directory(p.join(tmpRoot.path, 'real_t5_support'));
        final storage = LocalStorageService(storageRootOverride: storageDir);
        await storage.initialize();
        await storage.updateVfsMountConfig(storage.vfsMountConfig.copyWith(mateRoot: ''));

        final userDataFile = File(p.join(storageDir.path, 'user_data', 'profile.json'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('{"rating":16.50}', flush: true);

        final cacheDir = Directory(storage.defaultPacksDirectoryPath);

        // 1. Fast metadata probe on BOTH real archives (7.2GB Base slices 11.5MB manifest; Delta uses <1KB pack_header.json).
        final probeSw = Stopwatch()..start();
        final baseMeta = await readPackMeta(File(realBasePath), cacheDir: cacheDir);
        final deltaMeta = await readPackMeta(File(realDeltaPath), cacheDir: cacheDir);
        probeSw.stop();

        expect(baseMeta.role, ChupackRole.base);
        expect(baseMeta.effectiveVersion, const ChupackVersion(major: 2, minor: 50, release: 1));
        expect(baseMeta.musicCount, equals(2245));
        expect(deltaMeta.role, ChupackRole.delta);
        expect(deltaMeta.requiresBase, isTrue);
        expect(deltaMeta.effectiveVersion, const ChupackVersion(major: 2, minor: 50, release: 14));
        expect(compareChupackMeta(baseMeta, deltaMeta), lessThan(0));

        // 2. Mount in intentionally reversed input order -> must sort Base < Delta!
        final bridge = HybridChuniEngineBridge();
        addTearDown(bridge.dispose);
        final mgr = PackUpgradeManager(bridge: bridge, storage: storage);

        final diff = await mgr.syncDiscoveredChupacks([
          File(realDeltaPath),
          File(realBasePath),
        ]);
        expect(diff, isNotNull);
        expect(diff!.validationPassed, isTrue);
        expect(diff.afterVersion, equals('CHUNITHM v2.50.14'));
        expect(diff.afterSongCount, equals(2304));
        expect(mgr.hasMissingBaseWarning(), isFalse);
        expect(
          storage.vfsMountConfig.extraLayers,
          equals([realBasePath, realDeltaPath]),
        );

        final songs = await bridge.queryCatalog(includeLocked: true);
        expect(songs.length, equals(2304));
        final byId = {for (final s in songs) s.musicId: s};

        // 3. Verify all 4 updated ULTIMA songs (24, 575, 2175, 2317):
        //    ULTIMA chart loads from Delta AND MASTER chart + jacket still load from Base!
        for (final id in const [24, 575, 2175, 2317]) {
          final song = byId[id];
          expect(song, isNotNull, reason: 'Updated song $id must exist');
          expect(song!.enableUltima, isTrue, reason: 'Song $id must enable ULTIMA');
          expect(song.fumenFor(4)?.enabled, isTrue, reason: 'Song $id must have diff 4 ULTIMA enabled');
          final ultChart = await bridge.loadChart(id, 4);
          expect(ultChart.notes.length, greaterThan(50), reason: 'Song $id ULTIMA chart must load');
          final masChart = await bridge.loadChart(id, 3);
          expect(masChart.notes.length, greaterThan(50), reason: 'Song $id MASTER chart must load cross-layer from Base');
          final jacket = await bridge.decodeImage(song.jacketRelPath);
          expect(jacket, isNotNull, reason: 'Song $id jacket DDS must load cross-layer from Base');
        }

        // 4. Verify a new Delta song's chart, jacket, and .ogg audio in Delta archive!
        final deltaReader = await ChupackZipReader.open(realDeltaPath);
        addTearDown(deltaReader.close);
        final deltaOggEntries = deltaReader.listEntriesWithPrefix('cueFile', suffix: '.ogg');
        expect(deltaOggEntries.length, greaterThanOrEqualTo(56));

        final deltaOnlySong = songs.firstWhere(
          (s) => s.musicId >= 2600 && (s.fumenFor(3)?.enabled ?? false) && s.jacketRelPath.isNotEmpty,
        );
        final newChart = await bridge.loadChart(deltaOnlySong.musicId, 3);
        expect(newChart.notes.length, greaterThan(50));
        final newJacket = await bridge.decodeImage(deltaOnlySong.jacketRelPath);
        expect(newJacket, isNotNull);

        // 5. Roll back Delta without deleting the release artifact -> v2.50.1 (2,245 songs), user_data untouched!
        final rollback = await mgr.uninstallDeltaLayer(
          realDeltaPath,
          deleteArchiveFile: false,
        );
        expect(rollback.validationPassed, isTrue);
        expect(rollback.afterVersion, equals('CHUNITHM v2.50.1'));
        expect(rollback.afterSongCount, equals(2245));
        expect(File(realDeltaPath).existsSync(), isTrue);
        expect(userDataFile.readAsStringSync(), equals('{"rating":16.50}'));
      },
      skip: !bothExist
          ? 'Real FullLibrary.chupack + Delta-v2.50.14-A070-A112.chupack not both present'
          : false,
    );
  });
}
