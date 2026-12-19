import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../core_types/interfaces.dart';
import '../core_types/models.dart';
import '../features/chupack_zip_reader.dart';
import 'c2s_parser.dart';
import 'dds_decoder.dart';
import 'judge_session_dart.dart';

class _MountedLayer {
  const _MountedLayer({
    required this.info,
    required this.dirPath,
    required this.verMajor,
    required this.verMinor,
    required this.verRelease,
    required this.gameName,
    this.zipReader,
  });

  final VfsLayerInfo info;
  final String dirPath;
  final int verMajor;
  final int verMinor;
  final int verRelease;
  final String gameName;
  final ChupackZipReader? zipReader;
}

/// Structured result from parsing a `Music.xml` entry, preserving
/// `<disableFlag>true</disableFlag>` tombstones so higher VFS layers can remove
/// songs defined in lower layers (matching Rust `LayeredVfs`).
class ParsedMusicXml {
  const ParsedMusicXml({
    required this.musicId,
    required this.disabled,
    this.song,
  });

  final int musicId;
  final bool disabled;
  final SongEntry? song;
}

/// Pure Dart clean-room engine fallback implementing [ChuniEngineBridge].
///
/// Strictly read-only on `E:/Game/mate` (plaintext UTF-8 XML, `.c2s`, `.ini`,
/// `.conf`, `.txt`, and standard `.dds`/`.png` textures only). Never touches
/// any `.exe`, `.dll`, or `.asi` binary.
class DartFallbackEngine implements ChuniEngineBridge {
  DartFallbackEngine({this.httpClient});

  final http.Client? httpClient;

  VfsVersionInfo? _versionInfo;
  String? _mountedMateRoot;
  final List<_MountedLayer> _layers = <_MountedLayer>[];
  final Map<int, SongEntry> _songsById = <int, SongEntry>{};
  JudgeTimingConfig _baseJudgeTiming = const JudgeTimingConfig();
  bool _usingDemoCatalog = false;

  @override
  VfsVersionInfo? get versionInfo => _versionInfo;

  @override
  bool get isUsingNativeFfi => false;

  bool get isMounted => _versionInfo != null;
  bool get isUsingDemoCatalog => _usingDemoCatalog;
  JudgeTimingConfig get baseJudgeTiming => _baseJudgeTiming;

  /// Parses plaintext `data.conf` (`[Version]` section).
  static ({String name, int major, int minor, int release}) parseDataConf(
    String content,
  ) {
    String name = 'CHUNITHM';
    int major = 2;
    int minor = 50;
    int release = 0;

    bool inVersion = false;
    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) {
        continue;
      }
      if (line.startsWith('[') && line.endsWith(']')) {
        inVersion = line.substring(1, line.length - 1).trim().toLowerCase() == 'version';
        continue;
      }
      if (!inVersion) continue;
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final key = line.substring(0, eq).trim().toLowerCase();
      final val = line.substring(eq + 1).trim();
      switch (key) {
        case 'name':
          if (val.isNotEmpty) name = val;
          break;
        case 'vermajor':
          major = int.tryParse(val) ?? major;
          break;
        case 'verminor':
          minor = int.tryParse(val) ?? minor;
          break;
        case 'verrelease':
          release = int.tryParse(val) ?? release;
          break;
      }
    }
    return (name: name, major: major, minor: minor, release: release);
  }

  /// Parses a single plaintext `Music.xml` into a [SongEntry] (returns `null`
  /// when `<disableFlag>true</disableFlag>` or malformed).
  static SongEntry? parseMusicXml(
    String xmlContent, {
    required String folderName,
    required String layerId,
  }) {
    final parsed = parseMusicXmlEntry(
      xmlContent,
      folderName: folderName,
      layerId: layerId,
    );
    if (parsed == null || parsed.disabled) return null;
    return parsed.song;
  }

  /// Parses a single plaintext `Music.xml` while retaining `disableFlag == true`
  /// markers so layered VFS merging can remove songs disabled by higher layers
  /// (strictly aligned with Rust `LayeredVfs`).
  static ParsedMusicXml? parseMusicXmlEntry(
    String xmlContent, {
    required String folderName,
    required String layerId,
  }) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(xmlContent);
    } catch (_) {
      return null;
    }

    final root = doc.rootElement;
    String childText(XmlElement parent, String tag) {
      final el = parent.getElement(tag);
      return el?.innerText.trim() ?? '';
    }

    String nestedStr(XmlElement parent, String tag) {
      final el = parent.getElement(tag);
      if (el == null) return '';
      return childText(el, 'str');
    }

    int nestedId(XmlElement parent, String tag) {
      final el = parent.getElement(tag);
      if (el == null) return -1;
      return int.tryParse(childText(el, 'id')) ?? -1;
    }

    int musicId = nestedId(root, 'name');
    if (musicId < 0) {
      final folderMatch = RegExp(r'(\d+)$').firstMatch(folderName.trim());
      if (folderMatch != null) {
        musicId = int.tryParse(folderMatch.group(1)!) ?? -1;
      }
    }

    final disableFlag = childText(root, 'disableFlag').toLowerCase() == 'true';
    if (disableFlag) {
      if (musicId < 0) return null;
      return ParsedMusicXml(
        musicId: musicId,
        disabled: true,
      );
    }

    final title = nestedStr(root, 'name');
    if (musicId < 0 || title.isEmpty) return null;

    final sortName = childText(root, 'sortName');
    final artist = nestedStr(root, 'artistName');
    final versionTag = nestedStr(root, 'releaseTagName');
    final releaseDate = childText(root, 'releaseDate');
    final firstLock = childText(root, 'firstLock').toLowerCase() == 'true';
    final enableUltima = childText(root, 'enableUltima').toLowerCase() == 'true';
    final cueId = nestedId(root, 'cueFileName');
    final worldsEndTag = nestedStr(root, 'worldsEndTagName');
    final isWorldsEnd = worldsEndTag.isNotEmpty && worldsEndTag != 'Invalid';
    final starDifficulty = int.tryParse(childText(root, 'starDifType')) ?? 0;

    // Extract genre from <genreNames><list><StringID><str>
    String genre = 'ORIGINAL';
    final genreNamesEl = root.getElement('genreNames');
    final listEl = genreNamesEl?.getElement('list');
    if (listEl != null) {
      for (final sid in listEl.findElements('StringID')) {
        final g = childText(sid, 'str');
        if (g.isNotEmpty && g != 'Invalid') {
          genre = g;
          break;
        }
      }
    }

    // Extract jacket file path
    final jaketPath = childText(root.getElement('jaketFile') ?? root, 'path');
    final jacketRelPath =
        jaketPath.isNotEmpty ? 'music/$folderName/$jaketPath' : '';

    // Extract fumens
    final fumens = <int, ChartFumenMeta>{};
    final fumensEl = root.getElement('fumens');
    if (fumensEl != null) {
      for (final fumenEl in fumensEl.findElements('MusicFumenData')) {
        final diffIdx = nestedId(fumenEl, 'type');
        if (diffIdx < 0) continue;
        final enabled = childText(fumenEl, 'enable').toLowerCase() == 'true';
        final filePath =
            childText(fumenEl.getElement('file') ?? fumenEl, 'path');
        final c2sRelPath =
            filePath.isNotEmpty ? 'music/$folderName/$filePath' : '';
        final level = int.tryParse(childText(fumenEl, 'level')) ?? 0;
        final levelDecimal =
            int.tryParse(childText(fumenEl, 'levelDecimal')) ?? 0;
        final notesDesigner = childText(fumenEl, 'notesDesigner');
        final defaultBpm =
            double.tryParse(childText(fumenEl, 'defaultBpm')) ?? 0.0;

        fumens[diffIdx] = ChartFumenMeta(
          diffIdx: diffIdx,
          enabled: enabled,
          c2sRelPath: c2sRelPath,
          level: level,
          levelDecimal: levelDecimal,
          notesDesigner: notesDesigner,
          defaultBpm: defaultBpm,
        );
      }
    }

    final entry = SongEntry(
      musicId: musicId,
      title: title,
      sortName: sortName,
      artist: artist,
      genre: genre,
      versionTag: versionTag.isNotEmpty ? versionTag : 'v2_50',
      releaseDate: releaseDate,
      jacketRelPath: jacketRelPath,
      cueId: cueId >= 0 ? cueId : musicId,
      enableUltima: enableUltima,
      isWorldsEnd: isWorldsEnd,
      worldsEndTag: isWorldsEnd ? worldsEndTag : '',
      starDifficulty: starDifficulty,
      firstLock: firstLock,
      fumens: fumens,
      layerSource: layerId,
    );
    return ParsedMusicXml(
      musicId: musicId,
      disabled: false,
      song: entry,
    );
  }

  /// Parses a plaintext `segatools.ini` string (+ optional FeliCa IDm).
  static SegatoolsConfig parseSegatoolsIni(
    String iniContent, {
    String rawIniPath = '',
    String? felicaIdm,
  }) {
    String amfs = 'amfs';
    String option = 'option';
    String appdata = 'appdata';
    String dnsDefault = '';
    String aimeDb = '';
    String keychipId = 'A624-00000000000';
    String subnet = '192.168.1.0';
    bool netenvEnabled = true;
    bool monitor120fps = true;
    int customPort = 80;

    String section = '';
    for (final rawLine in iniContent.split(RegExp(r'\r?\n'))) {
      // Strip leading/trailing whitespace and comment-only lines.
      var line = rawLine.trim();
      if (line.isEmpty || line.startsWith(';') || line.startsWith('#')) {
        continue;
      }
      if (line.startsWith('[') && line.endsWith(']')) {
        section = line.substring(1, line.length - 1).trim().toLowerCase();
        continue;
      }
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final key = line.substring(0, eq).trim().toLowerCase();
      var val = line.substring(eq + 1).trim();
      // Remove inline comment if prefixed by space + ';'
      final semi = val.indexOf(' ;');
      if (semi >= 0) val = val.substring(0, semi).trim();

      switch (section) {
        case 'vfs':
          if (key == 'amfs' && val.isNotEmpty) amfs = val;
          if (key == 'option' && val.isNotEmpty) option = val;
          if (key == 'appdata' && val.isNotEmpty) appdata = val;
          break;
        case 'dns':
          if (key == 'default') {
            if (val.contains(':') && !val.startsWith('[')) {
              final idx = val.lastIndexOf(':');
              final maybePort = int.tryParse(val.substring(idx + 1));
              if (maybePort != null) {
                dnsDefault = val.substring(0, idx);
                customPort = maybePort;
              } else {
                dnsDefault = val;
              }
            } else {
              dnsDefault = val;
            }
          } else if (key == 'aimedb') {
            aimeDb = val;
          } else if (key == 'port') {
            customPort = int.tryParse(val) ?? customPort;
          }
          break;
        case 'netenv':
          if (key == 'enable') {
            netenvEnabled = val == '1' || val.toLowerCase() == 'true';
          }
          break;
        case 'keychip':
          if (key == 'id' && val.isNotEmpty) keychipId = val;
          if (key == 'subnet' && val.isNotEmpty) subnet = val;
          break;
        case 'gpio':
          if (key == 'dipsw2') {
            // 0 = 120fps, 1 = 60fps
            monitor120fps = val == '0';
          }
          break;
      }
    }

    final isLocalHost = dnsDefault.isEmpty ||
        dnsDefault == '127.0.0.1' ||
        dnsDefault.toLowerCase() == 'localhost';

    return SegatoolsConfig(
      amfsPath: amfs,
      optionPath: option,
      appdataPath: appdata,
      dnsDefault: dnsDefault,
      aimeDbHost: aimeDb,
      keychipId: keychipId,
      subnet: subnet,
      netenvEnabled: netenvEnabled,
      monitor120fps: monitor120fps,
      rawIniPath: rawIniPath,
      networkSyncMode: isLocalHost
          ? NetworkSyncMode.offlineLocalOnly
          : NetworkSyncMode.onlineCustomServer,
      customServerPort: customPort,
      felicaIdm: (felicaIdm != null && felicaIdm.isNotEmpty)
          ? felicaIdm
          : '0077B0F971829381',
    );
  }

  @override
  Future<VfsVersionInfo> mount({
    String? mateRoot,
    String? packDir,
    List<String>? extraLayers,
  }) async {
    for (final prev in _layers) {
      await prev.zipReader?.close();
    }
    _layers.clear();
    _songsById.clear();
    _usingDemoCatalog = false;
    _baseJudgeTiming = const JudgeTimingConfig();
    _mountedMateRoot = mateRoot;

    final candidateLayers =
        <({String id, String dir, String kind, int priority, bool isZip})>[];

    // 1. Base A000 & option/A* under mateRoot
    final effectiveMateRoot = mateRoot;
    if (effectiveMateRoot != null && effectiveMateRoot.isNotEmpty) {
      final a000Dir = Directory(p.join(effectiveMateRoot, 'data', 'A000'));
      if (await a000Dir.exists()) {
        candidateLayers.add((
          id: 'A000',
          dir: a000Dir.path,
          kind: 'baseA000',
          priority: 0,
          isZip: false,
        ));
      } else {
        // Also support pointing mateRoot directly to an A000-like folder.
        final directMusic = Directory(p.join(effectiveMateRoot, 'music'));
        if (await directMusic.exists()) {
          candidateLayers.add((
            id: p.basename(effectiveMateRoot),
            dir: effectiveMateRoot,
            kind: 'baseA000',
            priority: 0,
            isZip: false,
          ));
        }
      }

      // Scan option/A* layers sorted lexicographically
      final optionRoot = Directory(p.join(effectiveMateRoot, 'bin', 'option'));
      if (await optionRoot.exists()) {
        final optionDirs = <Directory>[];
        await for (final entity in optionRoot.list(followLinks: false)) {
          if (entity is Directory) {
            final name = p.basename(entity.path);
            if (name.startsWith('A') || name.startsWith('a')) {
              optionDirs.add(entity);
            }
          }
        }
        optionDirs.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
        for (int i = 0; i < optionDirs.length; i++) {
          candidateLayers.add((
            id: p.basename(optionDirs[i].path),
            dir: optionDirs[i].path,
            kind: 'optionLayer',
            priority: 10 + i,
            isZip: false,
          ));
        }
      }

      // Load plaintext JudgeTiming.ini if available (never touches binaries!)
      final timingFile = File(p.join(effectiveMateRoot, 'bin', 'JudgeTiming.ini'));
      if (await timingFile.exists()) {
        try {
          final iniText = await timingFile.readAsString();
          _baseJudgeTiming = JudgeTimingConfig.fromIni(iniText);
        } catch (_) {
          // Keep defaults if unreadable.
        }
      }
    }

    // 2. Pack directory (physical subdirs stay in Band 2; `.chupack` archives
    //    are unified into Band 3 and deterministically sorted via ChupackPackMeta).
    final collectedPackPaths = <String>[];
    final seenPackNorms = <String>{};
    final disabledPacks = readDisabledPackFileNames(packDir);
    Directory? metaCacheDir;

    void collectPackPath(String rawPath) {
      final norm = p.normalize(rawPath).toLowerCase();
      if (seenPackNorms.add(norm)) {
        collectedPackPaths.add(rawPath);
      }
    }

    if (packDir != null && packDir.isNotEmpty) {
      final pd = Directory(packDir);
      if (await pd.exists()) {
        metaCacheDir = pd;
        final directMusic = Directory(p.join(pd.path, 'music'));
        final directConf = File(p.join(pd.path, 'data.conf'));
        if (await directMusic.exists() || await directConf.exists()) {
          candidateLayers.add((
            id: p.basename(pd.path),
            dir: pd.path,
            kind: 'packLayer',
            priority: 100,
            isZip: false,
          ));
        }
        final subDirs = <Directory>[];
        await for (final entity in pd.list(followLinks: false)) {
          if (entity is Directory) {
            final name = p.basename(entity.path);
            if (name == 'music' || name == 'cueFile' || name.startsWith('.')) {
              continue;
            }
            final hasMusic = await Directory(p.join(entity.path, 'music')).exists();
            final hasConf = await File(p.join(entity.path, 'data.conf')).exists();
            if (hasMusic || hasConf) {
              subDirs.add(entity);
            }
          } else if (entity is File &&
              entity.path.toLowerCase().endsWith('.chupack') &&
              !entity.path.toLowerCase().endsWith('.tmp')) {
            final lowerBase = p.basename(entity.path).toLowerCase();
            if (!disabledPacks.contains(lowerBase)) {
              collectPackPath(entity.path);
            }
          }
        }
        subDirs.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
        for (int i = 0; i < subDirs.length; i++) {
          candidateLayers.add((
            id: p.basename(subDirs[i].path),
            dir: subDirs[i].path,
            kind: 'packLayer',
            priority: 101 + i,
            isZip: false,
          ));
        }
      }
    }

    // 3. Explicit extraLayers: physical directories stay in Band 2; `.chupack`
    //    archives enter Band 3 (`pack_paths`) and are sorted deterministically
    //    with `ChupackPackMeta` (`Starter < Base < Delta1 < Delta2 < Custom`).
    if (extraLayers != null) {
      int extraDirIdx = 0;
      for (final rawLayer in extraLayers) {
        final raw = rawLayer.trim();
        if (raw.isEmpty) continue;
        if (raw.toLowerCase().endsWith('.chupack') && await File(raw).exists()) {
          collectPackPath(raw);
        } else {
          final layerDir = Directory(raw);
          if (await layerDir.exists()) {
            candidateLayers.add((
              id: p.basename(layerDir.path),
              dir: layerDir.path,
              kind: 'extraLayer',
              priority: 150 + extraDirIdx,
              isZip: false,
            ));
            extraDirIdx++;
          }
        }
      }
    }

    // 4. Band 3: Sort all `.chupack` archives deterministically using the global
    //    `ChupackPackMeta` comparator before mounting/merging.
    if (collectedPackPaths.isNotEmpty) {
      final sortedPackPaths = await sortChupackPaths(
        collectedPackPaths,
        cacheDir: metaCacheDir,
      );
      for (int i = 0; i < sortedPackPaths.length; i++) {
        candidateLayers.add((
          id: p.basename(sortedPackPaths[i]),
          dir: sortedPackPaths[i],
          kind: 'chupack',
          priority: 200 + i,
          isZip: true,
        ));
      }
    }

    String bestName = 'CHUNITHM';
    int bestMajor = 2;
    int bestMinor = 50;
    int bestRelease = 0;
    bool hasVersion = false;

    // Load each layer from lowest priority to highest so higher layers override lower ones.
    for (final cand in candidateLayers) {
      String layerName = 'CHUNITHM';
      int lMajor = 2;
      int lMinor = 50;
      int lRelease = 0;
      int layerSongs = 0;
      ChupackZipReader? zipReader;

      if (cand.isZip) {
        try {
          zipReader = await ChupackZipReader.open(cand.dir);
        } catch (_) {
          continue;
        }
        await zipReader.withOpenSession(() async {
          final confText = await zipReader!.readEntryText('data.conf');
          if (confText != null) {
            final parsed = parseDataConf(confText);
            layerName = parsed.name;
            lMajor = parsed.major;
            lMinor = parsed.minor;
            lRelease = parsed.release;
            if (!hasVersion ||
                _isNewerVersion(
                  lMajor,
                  lMinor,
                  lRelease,
                  bestMajor,
                  bestMinor,
                  bestRelease,
                )) {
              hasVersion = true;
              bestName = layerName;
              bestMajor = lMajor;
              bestMinor = lMinor;
              bestRelease = lRelease;
            }
          }
          final xmlEntries = zipReader.listEntriesWithPrefix(
            'music',
            suffix: '/music.xml',
          );
          for (final xmlEntry in xmlEntries) {
            final parts = xmlEntry.relPath.split('/');
            if (parts.length < 3) continue;
            final folderName = parts[parts.length - 2];
            final text = await zipReader.readEntryText(xmlEntry.relPath);
            if (text == null) continue;
            final parsedEntry = parseMusicXmlEntry(
              text,
              folderName: folderName,
              layerId: cand.id,
            );
            if (parsedEntry != null) {
              if (parsedEntry.disabled) {
                _songsById.remove(parsedEntry.musicId);
              } else if (parsedEntry.song != null) {
                _songsById[parsedEntry.musicId] = parsedEntry.song!;
                layerSongs++;
              }
            }
          }
        });
      } else {
        final confFile = File(p.join(cand.dir, 'data.conf'));
        if (await confFile.exists()) {
          try {
            final parsed = parseDataConf(await confFile.readAsString());
            layerName = parsed.name;
            lMajor = parsed.major;
            lMinor = parsed.minor;
            lRelease = parsed.release;
            if (!hasVersion ||
                _isNewerVersion(
                  lMajor,
                  lMinor,
                  lRelease,
                  bestMajor,
                  bestMinor,
                  bestRelease,
                )) {
              hasVersion = true;
              bestName = layerName;
              bestMajor = lMajor;
              bestMinor = lMinor;
              bestRelease = lRelease;
            }
          } catch (_) {}
        }

        final musicRoot = Directory(p.join(cand.dir, 'music'));
        if (await musicRoot.exists()) {
          final musicDirs = <Directory>[];
          await for (final entity in musicRoot.list(followLinks: false)) {
            if (entity is Directory) {
              musicDirs.add(entity);
            }
          }
          // Parse Music.xml files in bounded parallel batches for fast 1,700+ loading.
          const batchSize = 64;
          for (int i = 0; i < musicDirs.length; i += batchSize) {
            final end = (i + batchSize < musicDirs.length)
                ? i + batchSize
                : musicDirs.length;
            final batch = musicDirs.sublist(i, end);
            final entries = await Future.wait(batch.map((dir) async {
              final xmlFile = File(p.join(dir.path, 'Music.xml'));
              if (!await xmlFile.exists()) return null;
              try {
                final text = await xmlFile.readAsString();
                return parseMusicXmlEntry(
                  text,
                  folderName: p.basename(dir.path),
                  layerId: cand.id,
                );
              } catch (_) {
                return null;
              }
            }));
            for (final parsedEntry in entries) {
              if (parsedEntry == null) continue;
              if (parsedEntry.disabled) {
                _songsById.remove(parsedEntry.musicId);
              } else if (parsedEntry.song != null) {
                _songsById[parsedEntry.musicId] = parsedEntry.song!;
                layerSongs++;
              }
            }
          }
        }
      }

      final versionString = '$lMajor.${lMinor.toString().padLeft(2, '0')}.$lRelease';
      _layers.add(_MountedLayer(
        info: VfsLayerInfo(
          id: cand.id,
          path: cand.dir,
          kind: cand.kind,
          versionString: versionString,
          songCount: layerSongs,
          priority: cand.priority,
        ),
        dirPath: cand.dir,
        verMajor: lMajor,
        verMinor: lMinor,
        verRelease: lRelease,
        gameName: layerName,
        zipReader: zipReader,
      ));
    }

    // Built-in demo fallback if no local data exists.
    if (_songsById.isEmpty) {
      _loadDemoCatalog();
    }

    _versionInfo = VfsVersionInfo(
      gameName: _usingDemoCatalog ? 'CHUNIMATE DEMO' : bestName,
      verMajor: bestMajor,
      verMinor: bestMinor,
      verRelease: bestRelease,
      totalSongs: _songsById.length,
      engineBackend: EngineBackendKind.dartFallback,
      loadedNativeSymbols: const <String>[],
      layers: _layers.map((l) => l.info).toList(),
    );
    return _versionInfo!;
  }

  static bool _isNewerVersion(
    int aMaj,
    int aMin,
    int aRel,
    int bMaj,
    int bMin,
    int bRel,
  ) {
    if (aMaj != bMaj) return aMaj > bMaj;
    if (aMin != bMin) return aMin > bMin;
    return aRel > bRel;
  }

  void _loadDemoCatalog() {
    _usingDemoCatalog = true;
    for (final song in _demoSongs) {
      _songsById[song.musicId] = song;
    }
    _layers.add(const _MountedLayer(
      info: VfsLayerInfo(
        id: 'DEMO',
        path: 'builtin://demo',
        kind: 'builtinDemo',
        versionString: '2.50.0',
        songCount: 3,
        priority: 0,
      ),
      dirPath: 'builtin://demo',
      verMajor: 2,
      verMinor: 50,
      verRelease: 0,
      gameName: 'CHUNIMATE DEMO',
    ));
  }

  /// Resolves a VFS-relative path against mounted layers (highest priority first),
  /// plus `mateRoot/` and `mateRoot/data/` so callers can pass paths like
  /// `music/music0003/CHU_UI_Jacket_0003.dds`, `data/dds/chu_notes_fieldjoint_v10.dds`,
  /// `data/A000/stage/stage000001/CHU_UI_Stage_00001.dds`, or `dds/...`.
  Future<File?> resolveVfsFile(String vfsRelPath) async {
    if (vfsRelPath.isEmpty) return null;
    // Direct absolute path check
    if (p.isAbsolute(vfsRelPath)) {
      final f = File(vfsRelPath);
      if (await f.exists()) return f;
    }
    final normalized = vfsRelPath.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    final segments = normalized.split('/');

    // 1. Check mounted layers from highest priority to lowest priority.
    //    If caller prefixed `data/A000/`, also try stripping that prefix inside layers.
    List<String>? strippedLayerSegments;
    if (segments.length >= 3 &&
        segments[0].toLowerCase() == 'data' &&
        (segments[1].startsWith('A') || segments[1].startsWith('a'))) {
      strippedLayerSegments = segments.sublist(2);
    }

    for (int i = _layers.length - 1; i >= 0; i--) {
      if (_layers[i].zipReader != null) continue;
      final layerDir = _layers[i].dirPath;
      if (layerDir.startsWith('builtin://')) continue;
      final candidate = File(p.joinAll([layerDir, ...segments]));
      if (await candidate.exists()) {
        return candidate;
      }
      if (strippedLayerSegments != null) {
        final stripped = File(p.joinAll([layerDir, ...strippedLayerSegments]));
        if (await stripped.exists()) {
          return stripped;
        }
      }
    }

    // 2. Check relative to mateRoot (e.g. `data/dds/...`, `data/A000/ddsImage/...`, `data/A000/stage/...`)
    //    and relative to mateRoot/data (e.g. `dds/...`, `A000/stage/...`).
    final mateRoot = _mountedMateRoot;
    if (mateRoot != null && mateRoot.isNotEmpty) {
      final fromMateRoot = File(p.joinAll([mateRoot, ...segments]));
      if (await fromMateRoot.exists()) {
        return fromMateRoot;
      }
      final fromMateData = File(p.joinAll([mateRoot, 'data', ...segments]));
      if (await fromMateData.exists()) {
        return fromMateData;
      }
    }
    return null;
  }

  /// Resolves raw bytes for [vfsRelPath] across both physical directory layers
  /// and zero-copy `.chupack` ZIP layers (highest priority first).
  Future<Uint8List?> resolveVfsBytes(String vfsRelPath) async {
    if (vfsRelPath.isEmpty) return null;
    for (int i = _layers.length - 1; i >= 0; i--) {
      final reader = _layers[i].zipReader;
      if (reader != null && !reader.isClosed) {
        final bytes = await reader.readEntryBytes(vfsRelPath);
        if (bytes != null) return bytes;
      } else {
        final layerDir = _layers[i].dirPath;
        if (layerDir.startsWith('builtin://')) continue;
        final normalized =
            vfsRelPath.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
        final segments = normalized.split('/');
        final cand = File(p.joinAll([layerDir, ...segments]));
        if (await cand.exists()) {
          return cand.readAsBytes();
        }
        if (segments.length >= 3 &&
            segments[0].toLowerCase() == 'data' &&
            (segments[1].startsWith('A') || segments[1].startsWith('a'))) {
          final stripped = File(p.joinAll([layerDir, ...segments.sublist(2)]));
          if (await stripped.exists()) {
            return stripped.readAsBytes();
          }
        }
      }
    }
    final file = await resolveVfsFile(vfsRelPath);
    if (file != null) {
      return file.readAsBytes();
    }
    return null;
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
    if (_versionInfo == null) {
      await mount();
    }

    final q = search?.trim().toLowerCase() ?? '';
    final g = genre?.trim().toLowerCase() ?? '';
    final v = versionTag?.trim().toLowerCase() ?? '';

    final result = <SongEntry>[];
    for (final song in _songsById.values) {
      if (!includeLocked && song.firstLock) continue;

      if (q.isNotEmpty) {
        final match = song.title.toLowerCase().contains(q) ||
            (song.translatedTitle?.toLowerCase().contains(q) ?? false) ||
            song.artist.toLowerCase().contains(q) ||
            song.sortName.toLowerCase().contains(q) ||
            song.musicId.toString() == q;
        if (!match) continue;
      }

      if (g.isNotEmpty && g != 'all') {
        final songGenre = song.genre.toLowerCase();
        final transGenre = song.translatedGenre?.toLowerCase() ?? '';
        if (songGenre != g && transGenre != g) continue;
      }

      if (v.isNotEmpty && v != 'all') {
        if (!song.versionTag.toLowerCase().contains(v)) continue;
      }

      if (minConst != null || maxConst != null) {
        final lo = minConst ?? 0.0;
        final hi = maxConst ?? 99.0;
        final hasInRange = song.fumens.values.any(
          (f) => f.enabled && f.constant >= lo && f.constant <= hi,
        );
        if (!hasInRange) continue;
      }

      result.add(song);
    }

    result.sort((a, b) => a.musicId.compareTo(b.musicId));
    return result;
  }

  @override
  Future<CompiledChart> loadChart(
    int musicId,
    int diffIdx, {
    bool mirror = false,
  }) async {
    if (_versionInfo == null) {
      await mount();
    }

    final song = _songsById[musicId];
    final fumen = song?.fumenFor(diffIdx) ??
        song?.fumens.values.where((f) => f.enabled).firstOrNull;

    if (song != null && fumen != null) {
      if (fumen.c2sRelPath.startsWith('demo://')) {
        return C2sParser.parse(
          _buildDemoC2s(musicId, diffIdx),
          musicId: song.musicId,
          diffIdx: fumen.diffIdx,
          title: song.title,
          artist: song.artist,
          constant: fumen.constant,
          mirror: mirror,
        );
      }

      final bytes = await resolveVfsBytes(fumen.c2sRelPath);
      if (bytes != null) {
        final text = utf8.decode(bytes, allowMalformed: true);
        return C2sParser.parse(
          text,
          musicId: song.musicId,
          diffIdx: fumen.diffIdx,
          title: song.title,
          artist: song.artist,
          constant: fumen.constant,
          mirror: mirror,
        );
      }
    }

    // Safe fallback synthetic chart if chart file is missing.
    return C2sParser.parse(
      _buildDemoC2s(musicId, diffIdx),
      musicId: musicId,
      diffIdx: diffIdx,
      title: song?.title ?? 'Demo Chart #$musicId',
      artist: song?.artist ?? 'ChuniMate Clean-Room',
      constant: fumen?.constant ?? 12.0,
      mirror: mirror,
    );
  }

  @override
  Future<ChuniJudgeSession> createSession(
    CompiledChart chart, {
    Map<String, dynamic>? judgeConfig,
  }) async {
    JudgeTimingConfig base = _baseJudgeTiming;
    final iniPath = judgeConfig?['judgeTimingIniPath'] as String?;
    if (iniPath != null && iniPath.isNotEmpty) {
      final iniFile = File(iniPath);
      if (await iniFile.exists()) {
        try {
          base = JudgeTimingConfig.fromIni(await iniFile.readAsString());
        } catch (_) {}
      }
    }
    final cfg = JudgeTimingConfig.fromMap(judgeConfig, base: base);
    return DartJudgeSession(chart: chart, config: cfg);
  }

  @override
  Future<DecodedRgbaImage?> decodeImage(String vfsRelPath) async {
    if (vfsRelPath.isEmpty) return null;
    if (vfsRelPath.startsWith('demo://')) {
      final seed = int.tryParse(vfsRelPath.replaceAll(RegExp(r'[^0-9]'), '')) ?? 1;
      return DdsDecoder.generateDemoCover(seed);
    }

    final bytes = await resolveVfsBytes(vfsRelPath);
    if (bytes == null) return null;
    try {
      return DdsDecoder.decodeBytes(bytes);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> transcodeAudioToWav(int cueId, String outWavPath) async {
    // Pure Dart fallback checks if a pre-decoded standard WAV/OGG already exists
    // in the cueFile VFS layer or at outWavPath. Proprietary ACB/AWB transcoding
    // is handled automatically when the Rust native FFI symbol is loaded.
    final outFile = File(outWavPath);
    if (await outFile.exists() && await outFile.length() > 44) {
      return outFile.path;
    }

    final cueDirName = 'cueFile${cueId.toString().padLeft(6, '0')}';
    final musicName = 'music${cueId.toString().padLeft(4, '0')}';
    for (final ext in const ['wav', 'ogg', 'mp3']) {
      final rel = 'cueFile/$cueDirName/$musicName.$ext';
      final found = await resolveVfsFile(rel);
      if (found != null) {
        if (ext == 'wav') {
          await outFile.parent.create(recursive: true);
          await found.copy(outFile.path);
          return outFile.path;
        }
        return found.path;
      }
    }
    return null;
  }

  @override
  Future<SegatoolsConfig> loadSegatools(String iniPath) async {
    final file = File(iniPath);
    if (!await file.exists()) {
      return SegatoolsConfig(rawIniPath: iniPath);
    }
    final text = await file.readAsString();
    String? felicaIdm;
    final felicaFile = File(p.join(p.dirname(iniPath), 'DEVICE', 'felica.txt'));
    if (await felicaFile.exists()) {
      try {
        felicaIdm = (await felicaFile.readAsString()).trim();
      } catch (_) {}
    }
    return parseSegatoolsIni(text, rawIniPath: iniPath, felicaIdm: felicaIdm);
  }

  @override
  Future<Map<String, dynamic>> netRequest(
    SegatoolsConfig profile,
    String action,
    Map<String, dynamic> payload,
  ) async {
    if (profile.networkSyncMode == NetworkSyncMode.offlineLocalOnly ||
        profile.dnsDefault.trim().isEmpty) {
      return <String, dynamic>{
        'ok': true,
        'offline': true,
        'queued': true,
        'action': action,
        'message': 'Offline local-only mode: request handled locally without network traffic.',
      };
    }

    final client = httpClient ?? http.Client();
    final shouldClose = httpClient == null;
    try {
      final scheme = profile.customServerPort == 443 ? 'https' : 'http';
      final uri = Uri(
        scheme: scheme,
        host: profile.dnsDefault,
        port: profile.customServerPort,
        path: '/chuni/v1/$action',
      );
      final resp = await client
          .post(
            uri,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'X-ChuniMate-Keychip': profile.keychipId,
              'X-ChuniMate-AccessCode': profile.accessCode20,
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 5));

      Map<String, dynamic>? decoded;
      try {
        final raw = jsonDecode(resp.body);
        if (raw is Map<String, dynamic>) decoded = raw;
      } catch (_) {}

      return <String, dynamic>{
        'ok': resp.statusCode >= 200 && resp.statusCode < 300,
        'offline': false,
        'statusCode': resp.statusCode,
        'action': action,
        'data': decoded ?? resp.body,
      };
    } catch (e) {
      return <String, dynamic>{
        'ok': false,
        'offline': false,
        'action': action,
        'error': e.toString(),
      };
    } finally {
      if (shouldClose) client.close();
    }
  }

  @override
  Future<Map<String, dynamic>> importOrUpgradePack(
    String srcPath,
    String dstPackDir, {
    String? progressJsonPath,
  }) async {
    Future<void> writeProgress(String stage, double progress, int files) async {
      if (progressJsonPath == null || progressJsonPath.isEmpty) return;
      try {
        final pf = File(progressJsonPath);
        await pf.parent.create(recursive: true);
        await pf.writeAsString(jsonEncode({
          'stage': stage,
          'progress': progress,
          'extractedFiles': files,
          'srcPath': srcPath,
          'dstPackDir': dstPackDir,
        }));
      } catch (_) {}
    }

    await writeProgress('starting', 0.0, 0);
    final dstDir = Directory(dstPackDir);
    await dstDir.create(recursive: true);

    final srcFile = File(srcPath);
    final srcDir = Directory(srcPath);
    int extractedFiles = 0;

    if (await srcFile.exists()) {
      // Extract `.chupack` ZIP archive off the UI isolate so large packs
      // (50+ MB) never stall rendering or trigger Android ANR.
      extractedFiles = await Isolate.run<int>(
        () => _extractZipPackSync(
          srcPath: srcPath,
          dstPackDir: dstPackDir,
          progressJsonPath: progressJsonPath,
        ),
      );
    } else if (await srcDir.exists()) {
      // Directory copy into dstPackDir/<basename(srcDir)>
      final targetSub = Directory(p.join(dstDir.path, p.basename(srcDir.path)));
      await targetSub.create(recursive: true);
      await for (final entity in srcDir.list(recursive: true, followLinks: false)) {
        final rel = p.relative(entity.path, from: srcDir.path);
        final destPath = p.join(targetSub.path, rel);
        if (entity is Directory) {
          await Directory(destPath).create(recursive: true);
        } else if (entity is File) {
          await File(destPath).parent.create(recursive: true);
          await entity.copy(destPath);
          extractedFiles++;
        }
      }
      await writeProgress('copying', 0.9, extractedFiles);
    } else {
      await writeProgress('error', 0.0, 0);
      return <String, dynamic>{
        'ok': false,
        'error': 'Source pack not found: $srcPath',
      };
    }

    // Inspect resulting version & song count inside dstPackDir
    String versionStr = 'unknown';
    int detectedSongs = 0;
    await for (final entity in dstDir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        final base = p.basename(entity.path).toLowerCase();
        if (base == 'data.conf') {
          try {
            final parsed = parseDataConf(await entity.readAsString());
            versionStr =
                '${parsed.name} v${parsed.major}.${parsed.minor.toString().padLeft(2, '0')}.${parsed.release}';
          } catch (_) {}
        } else if (base == 'music.xml') {
          detectedSongs++;
        }
      }
    }

    await writeProgress('done', 1.0, extractedFiles);
    return <String, dynamic>{
      'ok': true,
      'extractedFiles': extractedFiles,
      'detectedSongs': detectedSongs,
      'version': versionStr,
      'dstPackDir': dstPackDir,
    };
  }

  static int _extractZipPackSync({
    required String srcPath,
    required String dstPackDir,
    String? progressJsonPath,
  }) {
    final dstDir = Directory(dstPackDir);
    if (!dstDir.existsSync()) {
      dstDir.createSync(recursive: true);
    }
    final bytes = File(srcPath).readAsBytesSync();
    final archive = ZipDecoder().decodeBytes(bytes);
    final canonicalDst = p.canonicalize(dstDir.path);
    final total = archive.files.length;
    int extractedFiles = 0;

    void writeProgressSync(double progress) {
      if (progressJsonPath == null || progressJsonPath.isEmpty) return;
      try {
        final pf = File(progressJsonPath);
        if (!pf.parent.existsSync()) {
          pf.parent.createSync(recursive: true);
        }
        pf.writeAsStringSync(jsonEncode({
          'stage': 'extracting',
          'progress': progress,
          'extractedFiles': extractedFiles,
          'totalFiles': total,
          'srcPath': srcPath,
          'dstPackDir': dstPackDir,
        }));
      } catch (_) {}
    }

    for (int i = 0; i < total; i++) {
      final entry = archive.files[i];
      final relName = entry.name.replaceAll('\\', '/');
      if (relName.isEmpty || relName.startsWith('/') || relName.contains('..')) {
        continue; // Zip Slip protection
      }
      final outPath = p.normalize(p.joinAll([dstDir.path, ...relName.split('/')]));
      final canonicalOut = p.canonicalize(outPath);
      if (!p.isWithin(canonicalDst, canonicalOut) && canonicalOut != canonicalDst) {
        continue; // Zip Slip protection
      }
      if (entry.isFile) {
        final outFile = File(outPath);
        if (!outFile.parent.existsSync()) {
          outFile.parent.createSync(recursive: true);
        }
        outFile.writeAsBytesSync(entry.content as List<int>);
        extractedFiles++;
      } else {
        Directory(outPath).createSync(recursive: true);
      }
      if (i % 16 == 0 || i == total - 1) {
        writeProgressSync(total == 0 ? 1.0 : (i + 1) / total);
      }
    }
    return extractedFiles;
  }

  @override
  void dispose() {
    for (final layer in _layers) {
      final reader = layer.zipReader;
      if (reader != null) {
        unawaited(reader.close());
      }
    }
    _layers.clear();
    _songsById.clear();
    _versionInfo = null;
  }

  static final List<SongEntry> _demoSongs = <SongEntry>[
    SongEntry(
      musicId: 90001,
      title: 'Neon Horizon (Demo)',
      translatedTitle: '霓虹地平线 (演示曲)',
      sortName: 'NEONHORIZON',
      artist: 'ChuniMate Sound Team',
      genre: 'ORIGINAL',
      versionTag: 'v2_50 Demo',
      releaseDate: '20260101',
      jacketRelPath: 'demo://cover_90001',
      cueId: 90001,
      enableUltima: true,
      layerSource: 'DEMO',
      fumens: {
        0: const ChartFumenMeta(diffIdx: 0, enabled: true, c2sRelPath: 'demo://90001_0', level: 5, levelDecimal: 0),
        1: const ChartFumenMeta(diffIdx: 1, enabled: true, c2sRelPath: 'demo://90001_1', level: 8, levelDecimal: 50),
        2: const ChartFumenMeta(diffIdx: 2, enabled: true, c2sRelPath: 'demo://90001_2', level: 11, levelDecimal: 40),
        3: const ChartFumenMeta(diffIdx: 3, enabled: true, c2sRelPath: 'demo://90001_3', level: 13, levelDecimal: 80, notesDesigner: 'CleanRoom'),
        4: const ChartFumenMeta(diffIdx: 4, enabled: true, c2sRelPath: 'demo://90001_4', level: 14, levelDecimal: 60, notesDesigner: 'CleanRoom'),
      },
    ),
    SongEntry(
      musicId: 90002,
      title: 'Hyper Slider Overdrive (Demo)',
      translatedTitle: '超频滑键过载 (演示曲)',
      sortName: 'HYPERSLIDER',
      artist: 'Prism Wave',
      genre: 'VARIETY',
      versionTag: 'v2_50 Demo',
      releaseDate: '20260102',
      jacketRelPath: 'demo://cover_90002',
      cueId: 90002,
      enableUltima: false,
      layerSource: 'DEMO',
      fumens: {
        0: const ChartFumenMeta(diffIdx: 0, enabled: true, c2sRelPath: 'demo://90002_0', level: 6, levelDecimal: 0),
        1: const ChartFumenMeta(diffIdx: 1, enabled: true, c2sRelPath: 'demo://90002_1', level: 9, levelDecimal: 20),
        2: const ChartFumenMeta(diffIdx: 2, enabled: true, c2sRelPath: 'demo://90002_2', level: 12, levelDecimal: 30),
        3: const ChartFumenMeta(diffIdx: 3, enabled: true, c2sRelPath: 'demo://90002_3', level: 14, levelDecimal: 90, notesDesigner: 'CleanRoom'),
      },
    ),
    SongEntry(
      musicId: 90003,
      title: 'Skyline Air Pulse (Demo)',
      translatedTitle: '天际抬手脉冲 (演示曲)',
      sortName: 'SKYLINEAIR',
      artist: 'Aether Lab',
      genre: 'POPS & ANIME',
      versionTag: 'v2_50 Demo',
      releaseDate: '20260103',
      jacketRelPath: 'demo://cover_90003',
      cueId: 90003,
      enableUltima: true,
      layerSource: 'DEMO',
      fumens: {
        0: const ChartFumenMeta(diffIdx: 0, enabled: true, c2sRelPath: 'demo://90003_0', level: 4, levelDecimal: 0),
        1: const ChartFumenMeta(diffIdx: 1, enabled: true, c2sRelPath: 'demo://90003_1', level: 7, levelDecimal: 50),
        2: const ChartFumenMeta(diffIdx: 2, enabled: true, c2sRelPath: 'demo://90003_2', level: 10, levelDecimal: 70),
        3: const ChartFumenMeta(diffIdx: 3, enabled: true, c2sRelPath: 'demo://90003_3', level: 13, levelDecimal: 20, notesDesigner: 'CleanRoom'),
        4: const ChartFumenMeta(diffIdx: 4, enabled: true, c2sRelPath: 'demo://90003_4', level: 14, levelDecimal: 40, notesDesigner: 'CleanRoom'),
      },
    ),
  ];

  static String _buildDemoC2s(int musicId, int diffIdx) {
    final bpm = 150.0 + (musicId % 3) * 15.0;
    final buf = StringBuffer()
      ..writeln('VERSION\t1.08.00\t1.08.00')
      ..writeln('MUSIC\t$musicId')
      ..writeln('DIFFICULT\t0$diffIdx')
      ..writeln('CREATOR\tChuniMate Clean-Room')
      ..writeln('BPM_DEF\t$bpm\t$bpm\t$bpm\t$bpm')
      ..writeln('MET_DEF\t4\t4')
      ..writeln('RESOLUTION\t384')
      ..writeln('BPM\t0\t0\t$bpm')
      ..writeln('MET\t0\t0\t4\t4')
      ..writeln('TAP\t1\t0\t0\t4')
      ..writeln('TAP\t1\t96\t4\t4')
      ..writeln('TAP\t1\t192\t8\t4')
      ..writeln('CHR\t1\t288\t12\t4\tUP')
      ..writeln('HLD\t2\t0\t0\t4\t192')
      ..writeln('FLK\t2\t192\t8\t4\tL')
      ..writeln('AIR\t2\t288\t12\t4\tTAP')
      ..writeln('SLC\t3\t0\t0\t4\t192\t6\t4')
      ..writeln('SLD\t3\t192\t6\t4\t192\t12\t4')
      ..writeln('AHD\t4\t0\t4\t8\tCHR\t192')
      ..writeln('AAC\t4\t96\t4\t8')
      ..writeln('MNE\t4\t288\t0\t4')
      ..writeln('SFL\t5\t0\t96\t0.5')
      ..writeln('CHR\t5\t192\t2\t12\tUP');
    return buf.toString();
  }
}
