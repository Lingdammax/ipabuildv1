import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../features/chupack_zip_reader.dart';

/// Rarity tiers matching CHUNITHM `Trophy.xml` `<rareType>` values.
enum ArcadeTrophyRarity {
  normal(0, 'NORMAL', 0xFFCBD5E1),
  bronze(1, 'BRONZE', 0xFFCD7F32),
  silver(2, 'SILVER', 0xFFE2E8F0),
  gold(3, 'GOLD', 0xFFFFD700),
  platinum(4, 'PLATINUM', 0xFF7DD3FC),
  rainbow(5, 'RAINBOW', 0xFFFF66CC),
  kop(6, 'KOP', 0xFFFF4D4D),
  linked(7, 'LINKED', 0xFF38BDF8);

  const ArcadeTrophyRarity(this.rawType, this.label, this.accentColorValue);
  final int rawType;
  final String label;
  final int accentColorValue;

  static ArcadeTrophyRarity fromRaw(int raw) {
    for (final r in values) {
      if (r.rawType == raw) return r;
    }
    if (raw >= 5) return ArcadeTrophyRarity.rainbow;
    return ArcadeTrophyRarity.normal;
  }
}

/// Avatar accessory slots matching CHUNITHM `AvatarAccessory.xml` `<category>`.
enum ArcadeAvatarCategory {
  wear(1, 'WEAR'),
  head(2, 'HEAD'),
  face(3, 'FACE'),
  skin(4, 'SKIN'),
  item(5, 'ITEM'),
  front(6, 'FRONT'),
  back(7, 'BACK'),
  unknown(0, 'UNKNOWN');

  const ArcadeAvatarCategory(this.categoryId, this.label);
  final int categoryId;
  final String label;

  static ArcadeAvatarCategory fromId(int id) {
    for (final c in values) {
      if (c.categoryId == id) return c;
    }
    return ArcadeAvatarCategory.unknown;
  }
}

class ArcadeNamePlateEntry {
  const ArcadeNamePlateEntry({
    required this.id,
    required this.folderName,
    required this.name,
    required this.ddsRelPath,
    this.explainText = '',
    this.defaultHave = false,
  });

  final int id;
  final String folderName;
  final String name;
  final String ddsRelPath;
  final String explainText;
  final bool defaultHave;
}

class ArcadeCharacterPortraitEntry {
  const ArcadeCharacterPortraitEntry({
    required this.id,
    required this.folderName,
    required this.name,
    required this.fullDdsRelPath,
    this.bustDdsRelPath,
    this.iconDdsRelPath,
  });

  final int id;
  final String folderName;
  final String name;
  final String fullDdsRelPath;
  final String? bustDdsRelPath;
  final String? iconDdsRelPath;
}

class ArcadeTrophyEntry {
  const ArcadeTrophyEntry({
    required this.id,
    required this.folderName,
    required this.name,
    required this.rareType,
    this.explainText = '',
    this.defaultHave = false,
  });

  final int id;
  final String folderName;
  final String name;
  final int rareType;
  final String explainText;
  final bool defaultHave;

  ArcadeTrophyRarity get rarity => ArcadeTrophyRarity.fromRaw(rareType);
}

class ArcadeAvatarAccessoryEntry {
  const ArcadeAvatarAccessoryEntry({
    required this.id,
    required this.folderName,
    required this.name,
    required this.categoryId,
    required this.iconDdsRelPath,
    required this.textureDdsRelPath,
    this.defaultHave = false,
  });

  final int id;
  final String folderName;
  final String name;
  final int categoryId;
  final String iconDdsRelPath;
  final String textureDdsRelPath;
  final bool defaultHave;

  ArcadeAvatarCategory get category => ArcadeAvatarCategory.fromId(categoryId);
}

class ArcadeStageEntry {
  const ArcadeStageEntry({
    required this.id,
    required this.folderName,
    required this.name,
    required this.imageDdsRelPath,
    this.notesFieldAfbRelPath,
    this.baseAfbRelPath,
    this.notesFieldLineColor = 'Orange',
  });

  final int id;
  final String folderName;
  final String name;
  final String imageDdsRelPath;
  final String? notesFieldAfbRelPath;
  final String? baseAfbRelPath;
  final String notesFieldLineColor;
}

class ArcadeFrameEntry {
  const ArcadeFrameEntry({
    required this.id,
    required this.folderName,
    required this.name,
    required this.imageDdsRelPath,
    this.defaultHave = false,
  });

  final int id;
  final String folderName;
  final String name;
  final String imageDdsRelPath;
  final bool defaultHave;
}

/// Fast, read-only authentic `A000` content catalog scanner for CHUNITHM
/// namePlates, character portraits (`ddsImage`), trophies, penguin avatar
/// accessories, stages, and frames.
///
/// Works directly against `E:/Game/mate/data/A000` (plus optional `option/A*`
/// override folders) and degrades cleanly to deterministic fallback entries
/// when running on a minimal `.chupack` or offline test environment.
class ArcadeA000Catalog {
  ArcadeA000Catalog({
    String? mateRoot,
    String? a000Root,
    List<String> extraA000Dirs = const <String>[],
    List<ChupackZipReader> archiveReaders = const <ChupackZipReader>[],
    bool autoDetectDefaultDirs = true,
  })  : _mateRoot = mateRoot ??
            (autoDetectDefaultDirs ? _detectDefaultMateRoot() : null),
        _a000Root = (a000Root != null && a000Root.isNotEmpty) ? a000Root : null,
        _extraA000Dirs = List<String>.from(extraA000Dirs),
        _archiveReaders = List<ChupackZipReader>.from(archiveReaders);

  static ArcadeA000Catalog? _instance;
  static ArcadeA000Catalog get instance => _instance ??= ArcadeA000Catalog();

  static const String defaultMateRoot = 'E:/Game/mate';

  String? _mateRoot;
  String? _a000Root;
  final List<String> _extraA000Dirs;
  final List<ChupackZipReader> _archiveReaders;
  final Map<int, String> _charaNameCache = <int, String>{};

  List<ArcadeNamePlateEntry>? _namePlates;
  List<ArcadeCharacterPortraitEntry>? _characters;
  List<ArcadeTrophyEntry>? _trophies;
  List<ArcadeAvatarAccessoryEntry>? _avatarAccessories;
  List<ArcadeStageEntry>? _stages;
  List<ArcadeFrameEntry>? _frames;

  String? get mateRoot => _mateRoot;
  List<ArcadeNamePlateEntry> get namePlates =>
      _namePlates ?? const <ArcadeNamePlateEntry>[];
  List<ArcadeCharacterPortraitEntry> get characters =>
      _characters ?? const <ArcadeCharacterPortraitEntry>[];
  List<ArcadeTrophyEntry> get trophies =>
      _trophies ?? const <ArcadeTrophyEntry>[];
  List<ArcadeAvatarAccessoryEntry> get avatarAccessories =>
      _avatarAccessories ?? const <ArcadeAvatarAccessoryEntry>[];
  List<ArcadeStageEntry> get stages => _stages ?? const <ArcadeStageEntry>[];
  List<ArcadeFrameEntry> get frames => _frames ?? const <ArcadeFrameEntry>[];

  void configure({
    String? mateRoot,
    String? a000Root,
    List<String>? extraA000Dirs,
    List<ChupackZipReader>? archiveReaders,
    bool clearCache = true,
  }) {
    if (mateRoot != null) _mateRoot = mateRoot;
    if (a000Root != null) _a000Root = a000Root;
    if (extraA000Dirs != null) {
      _extraA000Dirs
        ..clear()
        ..addAll(extraA000Dirs);
    }
    if (archiveReaders != null) {
      _archiveReaders
        ..clear()
        ..addAll(archiveReaders);
      _charaNameCache.clear();
    }
    if (clearCache) {
      clear();
    }
  }

  void clear() {
    _namePlates = null;
    _characters = null;
    _trophies = null;
    _avatarAccessories = null;
    _stages = null;
    _frames = null;
    _charaNameCache.clear();
  }

  /// Resolves a character's display name from `chara/charaXXXXXX/Chara.xml`
  /// inside any mounted zero-copy `.chupack` archive reader.
  Future<String?> lookupCharacterNameFromArchives(int charaId) async {
    final cached = _charaNameCache[charaId];
    if (cached != null) return cached;
    final padded = charaId.toString().padLeft(6, '0');
    final rel = 'chara/chara$padded/Chara.xml';
    for (int i = _archiveReaders.length - 1; i >= 0; i--) {
      final reader = _archiveReaders[i];
      if (reader.isClosed) continue;
      final xml = await reader.readEntryText(rel);
      if (xml != null) {
        final name = _extractNameStr(xml);
        if (name != null && name.isNotEmpty) {
          _charaNameCache[charaId] = name;
          return name;
        }
      }
    }
    return null;
  }

  List<({String folder, ChupackZipEntry entry})> _listArchiveXmlEntries(
    ChupackZipReader reader,
    String categoryPrefix,
    String xmlFileName, {
    int? maxItems,
  }) {
    if (reader.isClosed) return const [];
    final suffix = '/${xmlFileName.toLowerCase()}';
    final matched = reader.listEntriesWithPrefix(categoryPrefix, suffix: suffix);
    final items = <({String folder, ChupackZipEntry entry})>[];
    for (final e in matched) {
      final parts = e.relPath.split('/');
      if (parts.length < 3) continue;
      final folder = parts[parts.length - 2];
      items.add((folder: folder, entry: e));
    }
    items.sort((a, b) => a.folder.compareTo(b.folder));
    if (maxItems != null && maxItems > 0 && items.length > maxItems) {
      return items.sublist(0, maxItems);
    }
    return items;
  }

  static String? _detectDefaultMateRoot() {
    if (kIsWeb || !Platform.isWindows) return null;
    try {
      if (Directory(p.join(defaultMateRoot, 'data', 'A000')).existsSync()) {
        return defaultMateRoot;
      }
    } catch (_) {}
    return null;
  }

  List<({Directory dir, String vfsPrefix})> _resolveA000Roots() {
    final roots = <({Directory dir, String vfsPrefix})>[];
    final seen = <String>{};

    void addIfExists(String pathStr, String vfsPrefix) {
      final norm = p.normalize(pathStr);
      if (!seen.add(norm.toLowerCase())) return;
      final d = Directory(norm);
      if (d.existsSync()) {
        roots.add((dir: d, vfsPrefix: vfsPrefix));
      }
    }

    if (_a000Root != null && _a000Root!.isNotEmpty) {
      addIfExists(_a000Root!, 'data/A000');
    }
    if (_mateRoot != null && _mateRoot!.isNotEmpty) {
      final a000Sub = p.join(_mateRoot!, 'data', 'A000');
      if (Directory(a000Sub).existsSync()) {
        addIfExists(a000Sub, 'data/A000');
      } else if (Directory(p.join(_mateRoot!, 'stage')).existsSync() ||
          Directory(p.join(_mateRoot!, 'namePlate')).existsSync() ||
          Directory(p.join(_mateRoot!, 'ddsImage')).existsSync() ||
          Directory(p.join(_mateRoot!, 'frame')).existsSync() ||
          Directory(p.join(_mateRoot!, 'avatarAccessory')).existsSync()) {
        // Support extracted .chupack roots whose A000 folders live at top level.
        addIfExists(_mateRoot!, 'data/A000');
      }
      final optDir = Directory(p.join(_mateRoot!, 'bin', 'option'));
      if (optDir.existsSync()) {
        try {
          final subs = optDir
              .listSync(followLinks: false)
              .whereType<Directory>()
              .toList()
            ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
          for (final sub in subs) {
            final name = p.basename(sub.path);
            addIfExists(sub.path, 'bin/option/$name');
          }
        } catch (_) {}
      }
    }
    for (final extra in _extraA000Dirs) {
      addIfExists(extra, 'data/A000');
    }
    return roots;
  }

  /// Scans all 6 A000 categories in parallel. Use [maxTrophies] if you only
  /// need a bounded initial subset for rapid UI previewing.
  Future<void> scanAll({
    bool parseXmlMetadata = true,
    int? maxTrophies,
  }) async {
    await Future.wait<void>(<Future<void>>[
      loadNamePlates(parseXmlMetadata: parseXmlMetadata),
      loadCharacters(parseXmlMetadata: parseXmlMetadata),
      loadTrophies(
        parseXmlMetadata: parseXmlMetadata,
        maxItems: maxTrophies,
      ),
      loadAvatarAccessories(parseXmlMetadata: parseXmlMetadata),
      loadStages(parseXmlMetadata: parseXmlMetadata),
      loadFrames(parseXmlMetadata: parseXmlMetadata),
    ]);
  }

  /// Scans `A000/namePlate/`.
  Future<List<ArcadeNamePlateEntry>> loadNamePlates({
    bool parseXmlMetadata = true,
    int? maxItems,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _namePlates != null && maxItems == null) {
      return _namePlates!;
    }
    final byId = <int, ArcadeNamePlateEntry>{};
    for (final root in _resolveA000Roots()) {
      final base = Directory(p.join(root.dir.path, 'namePlate'));
      if (!await base.exists()) continue;
      final dirs = await _listSubdirs(base, maxItems: maxItems);
      await _forEachBatched(dirs, 32, (sub) async {
        final folder = p.basename(sub.path);
        final fallbackId = _extractTrailingInt(folder) ?? 0;
        String name = folder;
        String explain = '';
        String imageFile = 'CHU_UI_NamePlate_${fallbackId.toString().padLeft(8, '0')}.dds';
        bool defaultHave = false;
        int id = fallbackId;

        if (parseXmlMetadata) {
          final xml = await _readTextIfExists(p.join(sub.path, 'NamePlate.xml'));
          if (xml != null) {
            id = _extractNameId(xml) ?? fallbackId;
            name = _extractNameStr(xml) ?? folder;
            explain = _extractSimpleTag(xml, 'explainText') ?? '';
            defaultHave = _extractSimpleTag(xml, 'defaultHave') == 'true';
            final pathTag = _extractNestedPath(xml, 'image');
            if (pathTag != null && pathTag.isNotEmpty) {
              imageFile = pathTag;
            }
          }
        }
        final rel = '${root.vfsPrefix}/namePlate/$folder/$imageFile';
        byId[id] = ArcadeNamePlateEntry(
          id: id,
          folderName: folder,
          name: name,
          ddsRelPath: rel,
          explainText: explain,
          defaultHave: defaultHave,
        );
      });
    }

    for (final reader in _archiveReaders) {
      if (reader.isClosed) continue;
      final items = _listArchiveXmlEntries(
        reader,
        'namePlate',
        'NamePlate.xml',
        maxItems: maxItems,
      );
      if (items.isEmpty) continue;
      await reader.withOpenSession(() async {
        for (final item in items) {
          final folder = item.folder;
          final fallbackId = _extractTrailingInt(folder) ?? 0;
          String name = folder;
          String explain = '';
          String imageFile =
              'CHU_UI_NamePlate_${fallbackId.toString().padLeft(8, '0')}.dds';
          bool defaultHave = false;
          int id = fallbackId;

          if (parseXmlMetadata) {
            final xml = await reader.readEntryText(item.entry.relPath);
            if (xml != null) {
              id = _extractNameId(xml) ?? fallbackId;
              name = _extractNameStr(xml) ?? folder;
              explain = _extractSimpleTag(xml, 'explainText') ?? '';
              defaultHave = _extractSimpleTag(xml, 'defaultHave') == 'true';
              final pathTag = _extractNestedPath(xml, 'image');
              if (pathTag != null && pathTag.isNotEmpty) {
                imageFile = pathTag;
              }
            }
          }
          byId[id] = ArcadeNamePlateEntry(
            id: id,
            folderName: folder,
            name: name,
            ddsRelPath: 'data/A000/namePlate/$folder/$imageFile',
            explainText: explain,
            defaultHave: defaultHave,
          );
        }
      });
    }

    var list = byId.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    if (maxItems != null && maxItems > 0 && list.length > maxItems) {
      list = list.sublist(0, maxItems);
    }
    if (list.isEmpty) {
      list.add(
        const ArcadeNamePlateEntry(
          id: 1,
          folderName: 'namePlate00000001',
          name: 'ノーマル',
          ddsRelPath:
              'data/A000/namePlate/namePlate00000001/CHU_UI_NamePlate_00000001.dds',
          defaultHave: true,
        ),
      );
    }
    if (maxItems == null) _namePlates = list;
    return list;
  }

  /// Scans `A000/ddsImage/` character portraits.
  Future<List<ArcadeCharacterPortraitEntry>> loadCharacters({
    bool parseXmlMetadata = true,
    int? maxItems,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _characters != null && maxItems == null) {
      return _characters!;
    }
    final byId = <int, ArcadeCharacterPortraitEntry>{};
    for (final root in _resolveA000Roots()) {
      final base = Directory(p.join(root.dir.path, 'ddsImage'));
      if (!await base.exists()) continue;
      final dirs = await _listSubdirs(base, maxItems: maxItems);
      await _forEachBatched(dirs, 32, (sub) async {
        final folder = p.basename(sub.path);
        final fallbackId = _extractTrailingInt(folder) ?? 0;
        int id = fallbackId;
        String name = folder;
        String? f0;
        String? f1;
        String? f2;

        if (parseXmlMetadata) {
          final xml = await _readTextIfExists(p.join(sub.path, 'DDSImage.xml'));
          if (xml != null) {
            id = _extractNameId(xml) ?? fallbackId;
            name = _extractNameStr(xml) ?? folder;
            f0 = _extractNestedPath(xml, 'ddsFile0');
            f1 = _extractNestedPath(xml, 'ddsFile1');
            f2 = _extractNestedPath(xml, 'ddsFile2');
          }
        }
        if (f0 == null || f0.isEmpty) {
          // Fast naming convention fallback: ddsImage000000 -> CHU_UI_Character_0000_00_00.dds
          final charNum = (fallbackId ~/ 10).toString().padLeft(4, '0');
          final varNum = (fallbackId % 10).toString().padLeft(2, '0');
          f0 = 'CHU_UI_Character_${charNum}_${varNum}_00.dds';
          f1 ??= 'CHU_UI_Character_${charNum}_${varNum}_01.dds';
          f2 ??= 'CHU_UI_Character_${charNum}_${varNum}_02.dds';
        }
        final prefix = '${root.vfsPrefix}/ddsImage/$folder';
        byId[id] = ArcadeCharacterPortraitEntry(
          id: id,
          folderName: folder,
          name: name,
          fullDdsRelPath: '$prefix/$f0',
          bustDdsRelPath: (f1 != null && f1.isNotEmpty) ? '$prefix/$f1' : null,
          iconDdsRelPath: (f2 != null && f2.isNotEmpty) ? '$prefix/$f2' : null,
        );
      });
    }

    for (final reader in _archiveReaders) {
      if (reader.isClosed) continue;
      final items = _listArchiveXmlEntries(
        reader,
        'ddsImage',
        'DDSImage.xml',
        maxItems: maxItems,
      );
      if (items.isEmpty) continue;
      await reader.withOpenSession(() async {
        for (final item in items) {
          final folder = item.folder;
          final fallbackId = _extractTrailingInt(folder) ?? 0;
          int id = fallbackId;
          String name = folder;
          String? f0;
          String? f1;
          String? f2;

          if (parseXmlMetadata) {
            final xml = await reader.readEntryText(item.entry.relPath);
            if (xml != null) {
              id = _extractNameId(xml) ?? fallbackId;
              name = _extractNameStr(xml) ?? folder;
              f0 = _extractNestedPath(xml, 'ddsFile0');
              f1 = _extractNestedPath(xml, 'ddsFile1');
              f2 = _extractNestedPath(xml, 'ddsFile2');
            }
          }
          if (f0 == null || f0.isEmpty) {
            final charNum = (fallbackId ~/ 10).toString().padLeft(4, '0');
            final varNum = (fallbackId % 10).toString().padLeft(2, '0');
            f0 = 'CHU_UI_Character_${charNum}_${varNum}_00.dds';
            f1 ??= 'CHU_UI_Character_${charNum}_${varNum}_01.dds';
            f2 ??= 'CHU_UI_Character_${charNum}_${varNum}_02.dds';
          }
          final prefix = 'data/A000/ddsImage/$folder';
          byId[id] = ArcadeCharacterPortraitEntry(
            id: id,
            folderName: folder,
            name: name,
            fullDdsRelPath: '$prefix/$f0',
            bustDdsRelPath:
                (f1 != null && f1.isNotEmpty) ? '$prefix/$f1' : null,
            iconDdsRelPath:
                (f2 != null && f2.isNotEmpty) ? '$prefix/$f2' : null,
          );
        }
      });
    }

    var list = byId.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    if (maxItems != null && maxItems > 0 && list.length > maxItems) {
      list = list.sublist(0, maxItems);
    }
    if (list.isEmpty) {
      list.add(
        const ArcadeCharacterPortraitEntry(
          id: 0,
          folderName: 'ddsImage000000',
          name: 'chara0000_00',
          fullDdsRelPath:
              'data/A000/ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds',
          bustDdsRelPath:
              'data/A000/ddsImage/ddsImage000000/CHU_UI_Character_0000_00_01.dds',
          iconDdsRelPath:
              'data/A000/ddsImage/ddsImage000000/CHU_UI_Character_0000_00_02.dds',
        ),
      );
    }
    if (maxItems == null) _characters = list;
    return list;
  }

  /// Scans `A000/trophy/` titles & rarities.
  Future<List<ArcadeTrophyEntry>> loadTrophies({
    bool parseXmlMetadata = true,
    int? maxItems,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _trophies != null && maxItems == null) {
      return _trophies!;
    }
    final byId = <int, ArcadeTrophyEntry>{};
    for (final root in _resolveA000Roots()) {
      final base = Directory(p.join(root.dir.path, 'trophy'));
      if (!await base.exists()) continue;
      final dirs = await _listSubdirs(base, maxItems: maxItems);
      await _forEachBatched(dirs, 64, (sub) async {
        final folder = p.basename(sub.path);
        final fallbackId = _extractTrailingInt(folder) ?? 0;
        int id = fallbackId;
        String name = folder;
        int rareType = 0;
        String explain = '';
        bool defaultHave = false;

        if (parseXmlMetadata) {
          final xml = await _readTextIfExists(p.join(sub.path, 'Trophy.xml'));
          if (xml != null) {
            id = _extractNameId(xml) ?? fallbackId;
            name = _extractNameStr(xml) ?? folder;
            rareType = int.tryParse(_extractSimpleTag(xml, 'rareType') ?? '') ?? 0;
            explain = _extractSimpleTag(xml, 'explainText') ?? '';
            defaultHave = _extractSimpleTag(xml, 'defaultHave') == 'true';
          }
        }
        byId[id] = ArcadeTrophyEntry(
          id: id,
          folderName: folder,
          name: name,
          rareType: rareType,
          explainText: explain,
          defaultHave: defaultHave,
        );
      });
    }

    for (final reader in _archiveReaders) {
      if (reader.isClosed) continue;
      final items = _listArchiveXmlEntries(
        reader,
        'trophy',
        'Trophy.xml',
        maxItems: maxItems,
      );
      if (items.isEmpty) continue;
      await reader.withOpenSession(() async {
        for (final item in items) {
          final folder = item.folder;
          final fallbackId = _extractTrailingInt(folder) ?? 0;
          int id = fallbackId;
          String name = folder;
          int rareType = 0;
          String explain = '';
          bool defaultHave = false;

          if (parseXmlMetadata) {
            final xml = await reader.readEntryText(item.entry.relPath);
            if (xml != null) {
              id = _extractNameId(xml) ?? fallbackId;
              name = _extractNameStr(xml) ?? folder;
              rareType =
                  int.tryParse(_extractSimpleTag(xml, 'rareType') ?? '') ?? 0;
              explain = _extractSimpleTag(xml, 'explainText') ?? '';
              defaultHave = _extractSimpleTag(xml, 'defaultHave') == 'true';
            }
          }
          byId[id] = ArcadeTrophyEntry(
            id: id,
            folderName: folder,
            name: name,
            rareType: rareType,
            explainText: explain,
            defaultHave: defaultHave,
          );
        }
      });
    }

    var list = byId.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    if (maxItems != null && maxItems > 0 && list.length > maxItems) {
      list = list.sublist(0, maxItems);
    }
    if (list.isEmpty) {
      list.add(
        const ArcadeTrophyEntry(
          id: 0,
          folderName: 'trophy000000',
          name: 'NEW COMER',
          rareType: 0,
          defaultHave: true,
        ),
      );
    }
    if (maxItems == null) _trophies = list;
    return list;
  }

  /// Scans `A000/avatarAccessory/` penguin dress-up parts.
  Future<List<ArcadeAvatarAccessoryEntry>> loadAvatarAccessories({
    bool parseXmlMetadata = true,
    int? maxItems,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _avatarAccessories != null && maxItems == null) {
      return _avatarAccessories!;
    }
    final byId = <int, ArcadeAvatarAccessoryEntry>{};
    for (final root in _resolveA000Roots()) {
      final base = Directory(p.join(root.dir.path, 'avatarAccessory'));
      if (!await base.exists()) continue;
      final dirs = await _listSubdirs(base, maxItems: maxItems);
      await _forEachBatched(dirs, 32, (sub) async {
        final folder = p.basename(sub.path);
        final fallbackId = _extractTrailingInt(folder) ?? 0;
        int id = fallbackId;
        String name = folder;
        int categoryId = (fallbackId ~/ 100000) % 10;
        String iconFile = 'CHU_UI_Avatar_Icon_${fallbackId.toString().padLeft(8, '0')}.dds';
        String texFile = 'CHU_UI_Avatar_Tex_${fallbackId.toString().padLeft(8, '0')}.dds';
        bool defaultHave = false;

        if (parseXmlMetadata) {
          final xml =
              await _readTextIfExists(p.join(sub.path, 'AvatarAccessory.xml'));
          if (xml != null) {
            id = _extractNameId(xml) ?? fallbackId;
            name = _extractNameStr(xml) ?? folder;
            categoryId =
                int.tryParse(_extractSimpleTag(xml, 'category') ?? '') ??
                    categoryId;
            defaultHave = _extractSimpleTag(xml, 'defaultHave') == 'true';
            final iconTag = _extractNestedPath(xml, 'image');
            final texTag = _extractNestedPath(xml, 'texture');
            if (iconTag != null && iconTag.isNotEmpty) iconFile = iconTag;
            if (texTag != null && texTag.isNotEmpty) texFile = texTag;
          }
        }
        final prefix = '${root.vfsPrefix}/avatarAccessory/$folder';
        byId[id] = ArcadeAvatarAccessoryEntry(
          id: id,
          folderName: folder,
          name: name,
          categoryId: categoryId,
          iconDdsRelPath: '$prefix/$iconFile',
          textureDdsRelPath: '$prefix/$texFile',
          defaultHave: defaultHave,
        );
      });
    }

    for (final reader in _archiveReaders) {
      if (reader.isClosed) continue;
      final items = _listArchiveXmlEntries(
        reader,
        'avatarAccessory',
        'AvatarAccessory.xml',
        maxItems: maxItems,
      );
      if (items.isEmpty) continue;
      await reader.withOpenSession(() async {
        for (final item in items) {
          final folder = item.folder;
          final fallbackId = _extractTrailingInt(folder) ?? 0;
          int id = fallbackId;
          String name = folder;
          int categoryId = (fallbackId ~/ 100000) % 10;
          String iconFile =
              'CHU_UI_Avatar_Icon_${fallbackId.toString().padLeft(8, '0')}.dds';
          String texFile =
              'CHU_UI_Avatar_Tex_${fallbackId.toString().padLeft(8, '0')}.dds';
          bool defaultHave = false;

          if (parseXmlMetadata) {
            final xml = await reader.readEntryText(item.entry.relPath);
            if (xml != null) {
              id = _extractNameId(xml) ?? fallbackId;
              name = _extractNameStr(xml) ?? folder;
              categoryId =
                  int.tryParse(_extractSimpleTag(xml, 'category') ?? '') ??
                      categoryId;
              defaultHave = _extractSimpleTag(xml, 'defaultHave') == 'true';
              final iconTag = _extractNestedPath(xml, 'image');
              final texTag = _extractNestedPath(xml, 'texture');
              if (iconTag != null && iconTag.isNotEmpty) iconFile = iconTag;
              if (texTag != null && texTag.isNotEmpty) texFile = texTag;
            }
          }
          final prefix = 'data/A000/avatarAccessory/$folder';
          byId[id] = ArcadeAvatarAccessoryEntry(
            id: id,
            folderName: folder,
            name: name,
            categoryId: categoryId,
            iconDdsRelPath: '$prefix/$iconFile',
            textureDdsRelPath: '$prefix/$texFile',
            defaultHave: defaultHave,
          );
        }
      });
    }

    var list = byId.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    if (maxItems != null && maxItems > 0 && list.length > maxItems) {
      list = list.sublist(0, maxItems);
    }
    if (list.isEmpty) {
      list.add(
        const ArcadeAvatarAccessoryEntry(
          id: 1100001,
          folderName: 'avatarAccessory01100001',
          name: 'ノーマル',
          categoryId: 1,
          iconDdsRelPath:
              'data/A000/avatarAccessory/avatarAccessory01100001/CHU_UI_Avatar_Icon_01100001.dds',
          textureDdsRelPath:
              'data/A000/avatarAccessory/avatarAccessory01100001/CHU_UI_Avatar_Tex_01100001.dds',
          defaultHave: true,
        ),
      );
    }
    if (maxItems == null) _avatarAccessories = list;
    return list;
  }

  /// Scans `A000/stage/` backdrops & notesField `.afb` bundles.
  Future<List<ArcadeStageEntry>> loadStages({
    bool parseXmlMetadata = true,
    int? maxItems,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _stages != null && maxItems == null) {
      return _stages!;
    }
    final byId = <int, ArcadeStageEntry>{};
    for (final root in _resolveA000Roots()) {
      final base = Directory(p.join(root.dir.path, 'stage'));
      if (!await base.exists()) continue;
      final dirs = await _listSubdirs(base, maxItems: maxItems);
      await _forEachBatched(dirs, 32, (sub) async {
        final folder = p.basename(sub.path);
        final fallbackId = _extractTrailingInt(folder) ?? 0;
        int id = fallbackId;
        String name = folder;
        String imageFile =
            'CHU_UI_Stage_${fallbackId.toString().padLeft(5, '0')}.dds';
        String? nfFile;
        String? baseFile;
        String lineColor = 'Orange';

        if (parseXmlMetadata) {
          final xml = await _readTextIfExists(p.join(sub.path, 'Stage.xml'));
          if (xml != null) {
            id = _extractNameId(xml) ?? fallbackId;
            name = _extractNameStr(xml) ?? folder;
            final imgTag = _extractNestedPath(xml, 'image');
            if (imgTag != null && imgTag.isNotEmpty) imageFile = imgTag;
            nfFile = _extractNestedPath(xml, 'notesFieldFile');
            baseFile = _extractNestedPath(xml, 'baseFile');
            final lc = _extractNestedStr(xml, 'notesFieldLine');
            if (lc != null && lc.isNotEmpty) lineColor = lc;
          }
        }
        final prefix = '${root.vfsPrefix}/stage/$folder';
        byId[id] = ArcadeStageEntry(
          id: id,
          folderName: folder,
          name: name,
          imageDdsRelPath: '$prefix/$imageFile',
          notesFieldAfbRelPath:
              (nfFile != null && nfFile.isNotEmpty) ? '$prefix/$nfFile' : null,
          baseAfbRelPath: (baseFile != null && baseFile.isNotEmpty)
              ? '$prefix/$baseFile'
              : null,
          notesFieldLineColor: lineColor,
        );
      });
    }

    for (final reader in _archiveReaders) {
      final items = _listArchiveXmlEntries(
        reader,
        'stage',
        'Stage.xml',
        maxItems: maxItems,
      );
      for (final item in items) {
        final folder = item.folder;
        final fallbackId = _extractTrailingInt(folder) ?? 0;
        int id = fallbackId;
        String name = folder;
        String imageFile =
            'CHU_UI_Stage_${fallbackId.toString().padLeft(5, '0')}.dds';
        String? nfFile;
        String? baseFile;
        String lineColor = 'Orange';

        if (parseXmlMetadata) {
          final xml = await reader.readEntryText(item.entry.relPath);
          if (xml != null) {
            id = _extractNameId(xml) ?? fallbackId;
            name = _extractNameStr(xml) ?? folder;
            final imgTag = _extractNestedPath(xml, 'image');
            if (imgTag != null && imgTag.isNotEmpty) imageFile = imgTag;
            nfFile = _extractNestedPath(xml, 'notesFieldFile');
            baseFile = _extractNestedPath(xml, 'baseFile');
            final lc = _extractNestedStr(xml, 'notesFieldLine');
            if (lc != null && lc.isNotEmpty) lineColor = lc;
          }
        }
        final prefix = 'data/A000/stage/$folder';
        byId[id] = ArcadeStageEntry(
          id: id,
          folderName: folder,
          name: name,
          imageDdsRelPath: '$prefix/$imageFile',
          notesFieldAfbRelPath:
              (nfFile != null && nfFile.isNotEmpty) ? '$prefix/$nfFile' : null,
          baseAfbRelPath: (baseFile != null && baseFile.isNotEmpty)
              ? '$prefix/$baseFile'
              : null,
          notesFieldLineColor: lineColor,
        );
      }
    }

    var list = byId.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    if (maxItems != null && maxItems > 0 && list.length > maxItems) {
      list = list.sublist(0, maxItems);
    }
    if (list.isEmpty) {
      list.add(
        const ArcadeStageEntry(
          id: 11,
          folderName: 'stage000011',
          name: 'CHUNITHM VERSE',
          imageDdsRelPath: 'data/A000/stage/stage000011/CHU_UI_Stage_00011.dds',
        ),
      );
    }
    if (maxItems == null) _stages = list;
    return list;
  }

  /// Scans `A000/frame/` decorative gameplay frames.
  Future<List<ArcadeFrameEntry>> loadFrames({
    bool parseXmlMetadata = true,
    int? maxItems,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _frames != null && maxItems == null) {
      return _frames!;
    }
    final byId = <int, ArcadeFrameEntry>{};
    for (final root in _resolveA000Roots()) {
      final base = Directory(p.join(root.dir.path, 'frame'));
      if (!await base.exists()) continue;
      final dirs = await _listSubdirs(base, maxItems: maxItems);
      await _forEachBatched(dirs, 16, (sub) async {
        final folder = p.basename(sub.path);
        final fallbackId = _extractTrailingInt(folder) ?? 0;
        int id = fallbackId;
        String name = folder;
        String imageFile =
            'CHU_UI_Frame_${fallbackId.toString().padLeft(8, '0')}.dds';
        bool defaultHave = false;

        if (parseXmlMetadata) {
          final xml = await _readTextIfExists(p.join(sub.path, 'Frame.xml'));
          if (xml != null) {
            id = _extractNameId(xml) ?? fallbackId;
            name = _extractNameStr(xml) ?? folder;
            final imgTag = _extractNestedPath(xml, 'image');
            if (imgTag != null && imgTag.isNotEmpty) imageFile = imgTag;
            defaultHave = _extractSimpleTag(xml, 'defaultHave') == 'true';
          }
        }
        byId[id] = ArcadeFrameEntry(
          id: id,
          folderName: folder,
          name: name,
          imageDdsRelPath: '${root.vfsPrefix}/frame/$folder/$imageFile',
          defaultHave: defaultHave,
        );
      });
    }

    for (final reader in _archiveReaders) {
      final items = _listArchiveXmlEntries(
        reader,
        'frame',
        'Frame.xml',
        maxItems: maxItems,
      );
      for (final item in items) {
        final folder = item.folder;
        final fallbackId = _extractTrailingInt(folder) ?? 0;
        int id = fallbackId;
        String name = folder;
        String imageFile =
            'CHU_UI_Frame_${fallbackId.toString().padLeft(8, '0')}.dds';
        bool defaultHave = false;

        if (parseXmlMetadata) {
          final xml = await reader.readEntryText(item.entry.relPath);
          if (xml != null) {
            id = _extractNameId(xml) ?? fallbackId;
            name = _extractNameStr(xml) ?? folder;
            final imgTag = _extractNestedPath(xml, 'image');
            if (imgTag != null && imgTag.isNotEmpty) imageFile = imgTag;
            defaultHave = _extractSimpleTag(xml, 'defaultHave') == 'true';
          }
        }
        byId[id] = ArcadeFrameEntry(
          id: id,
          folderName: folder,
          name: name,
          imageDdsRelPath: 'data/A000/frame/$folder/$imageFile',
          defaultHave: defaultHave,
        );
      }
    }

    var list = byId.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    if (maxItems != null && maxItems > 0 && list.length > maxItems) {
      list = list.sublist(0, maxItems);
    }
    if (list.isEmpty) {
      list.add(
        const ArcadeFrameEntry(
          id: 1,
          folderName: 'frame00000001',
          name: 'NEW',
          imageDdsRelPath:
              'data/A000/frame/frame00000001/CHU_UI_Frame_00000001.dds',
          defaultHave: true,
        ),
      );
    }
    if (maxItems == null) _frames = list;
    return list;
  }

  ArcadeNamePlateEntry? findNamePlate(int id) {
    for (final item in namePlates) {
      if (item.id == id) return item;
    }
    return null;
  }

  ArcadeCharacterPortraitEntry? findCharacter(int id) {
    for (final item in characters) {
      if (item.id == id) return item;
    }
    return null;
  }

  ArcadeTrophyEntry? findTrophy(int id) {
    for (final item in trophies) {
      if (item.id == id) return item;
    }
    return null;
  }

  ArcadeStageEntry? findStage(int id) {
    for (final item in stages) {
      if (item.id == id) return item;
    }
    return null;
  }

  ArcadeFrameEntry? findFrame(int id) {
    for (final item in frames) {
      if (item.id == id) return item;
    }
    return null;
  }

  List<ArcadeAvatarAccessoryEntry> accessoriesByCategory(
    ArcadeAvatarCategory category,
  ) {
    return avatarAccessories
        .where((e) => e.category == category)
        .toList(growable: false);
  }

  // --- Lightweight XML helpers (fast enough for ~8,000 Trophy.xml files) ---

  static final RegExp _nameBlockRe = RegExp(
    r'<name>\s*<id>(\d+)</id>\s*<str>([^<]*)</str>',
    dotAll: true,
  );

  static int? _extractNameId(String xml) {
    final m = _nameBlockRe.firstMatch(xml);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  static String? _extractNameStr(String xml) {
    final m = _nameBlockRe.firstMatch(xml);
    return m == null ? null : _unescapeXml(m.group(2)!.trim());
  }

  static String? _extractSimpleTag(String xml, String tag) {
    final startTag = '<$tag>';
    final endTag = '</$tag>';
    final start = xml.indexOf(startTag);
    if (start < 0) return null;
    final contentStart = start + startTag.length;
    final end = xml.indexOf(endTag, contentStart);
    if (end < 0) return null;
    return _unescapeXml(xml.substring(contentStart, end).trim());
  }

  static String? _extractNestedPath(String xml, String parentTag) {
    final block = _extractSimpleTag(xml, parentTag);
    if (block == null || block.isEmpty) return null;
    return _extractSimpleTag(block, 'path');
  }

  static String? _extractNestedStr(String xml, String parentTag) {
    final block = _extractSimpleTag(xml, parentTag);
    if (block == null || block.isEmpty) return null;
    return _extractSimpleTag(block, 'str');
  }

  static String _unescapeXml(String s) {
    if (!s.contains('&')) return s;
    return s
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'");
  }

  static int? _extractTrailingInt(String folderName) {
    final m = RegExp(r'(\d+)$').firstMatch(folderName);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  static Future<String?> _readTextIfExists(String pathStr) async {
    final f = File(pathStr);
    if (!await f.exists()) return null;
    try {
      return await f.readAsString();
    } catch (_) {
      return null;
    }
  }

  static Future<List<Directory>> _listSubdirs(
    Directory base, {
    int? maxItems,
  }) async {
    final dirs = <Directory>[];
    await for (final entity in base.list(followLinks: false)) {
      if (entity is Directory) {
        dirs.add(entity);
      }
    }
    dirs.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
    if (maxItems != null && maxItems > 0 && dirs.length > maxItems) {
      return dirs.sublist(0, maxItems);
    }
    return dirs;
  }

  static Future<void> _forEachBatched<T>(
    List<T> items,
    int batchSize,
    Future<void> Function(T item) fn,
  ) async {
    for (int i = 0; i < items.length; i += batchSize) {
      final end = (i + batchSize > items.length) ? items.length : i + batchSize;
      await Future.wait<void>(
        items.sublist(i, end).map(fn),
      );
    }
  }
}
