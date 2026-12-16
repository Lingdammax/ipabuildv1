import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/engine_bridge/engine_bridge.dart';
import 'package:chuniport_mobile/features/features.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Generates a minimal valid 48 kHz 16-bit stereo PCM WAV buffer (~0.1 s).
Uint8List _makeValidWavBytes({int sampleCount = 4800}) {
  final dataLen = sampleCount * 4;
  final totalLen = 44 + dataLen;
  final bytes = Uint8List(totalLen);
  final bd = ByteData.sublistView(bytes);

  void writeAscii(int offset, String s) {
    for (int i = 0; i < s.length; i++) {
      bytes[offset + i] = s.codeUnitAt(i);
    }
  }

  writeAscii(0, 'RIFF');
  bd.setUint32(4, totalLen - 8, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little); // PCM
  bd.setUint16(22, 2, Endian.little); // stereo
  bd.setUint32(24, 48000, Endian.little);
  bd.setUint32(28, 48000 * 4, Endian.little);
  bd.setUint16(32, 4, Endian.little);
  bd.setUint16(34, 16, Endian.little);
  writeAscii(36, 'data');
  bd.setUint32(40, dataLen, Endian.little);
  return bytes;
}

/// Minimal OggS header payload accepted by `ChuSfxResolver.isValidAudioBytesForPath`.
Uint8List _makeFakeOggBytes({int len = 512}) {
  final bytes = Uint8List(len);
  bytes[0] = 0x4F; // 'O'
  bytes[1] = 0x67; // 'g'
  bytes[2] = 0x67; // 'g'
  bytes[3] = 0x53; // 'S'
  return bytes;
}

class _FakeTranscodeBridge extends DartFallbackEngine {
  final List<int> transcodedCueIds = <int>[];

  @override
  Future<String?> transcodeAudioToWav(int cueId, String outWavPath) async {
    transcodedCueIds.add(cueId);
    final file = File(outWavPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(_makeValidWavBytes(), flush: true);
    return outWavPath;
  }
}

void _writeMinimalChupack(File outFile, {required int musicId, required String title}) {
  final archive = Archive();
  final dataConf = utf8.encode('[Version]\nName=CHUNITHM TEST\nVerMajor=2\nVerMinor=50\nVerRelease=0\n');
  archive.addFile(ArchiveFile('data.conf', dataConf.length, dataConf));

  final padded = musicId.toString().padLeft(4, '0');
  final musicXml = utf8.encode('''
<?xml version="1.0" encoding="utf-8"?>
<MusicData>
  <name><id>$musicId</id><str>$title</str></name>
  <artistName><id>1</id><str>Test Artist</str></artistName>
  <genreNames><list><StringID><id>0</id><str>ORIGINAL</str></StringID></list></genreNames>
  <cueFileName><id>$musicId</id><str>cueFile${musicId.toString().padLeft(6, '0')}</str></cueFileName>
  <jaketFile><path>CHU_UI_Jacket_$padded.dds</path></jaketFile>
  <firstLock>false</firstLock>
  <fumens>
    <MusicFumenData>
      <type><id>3</id><str>MASTER</str></type>
      <enable>true</enable>
      <file><path>${padded}_03.c2s</path></file>
      <level>14</level>
      <levelDecimal>50</levelDecimal>
    </MusicFumenData>
  </fumens>
</MusicData>
''');
  archive.addFile(ArchiveFile('music/music$padded/Music.xml', musicXml.length, musicXml));

  final c2s = utf8.encode('VERSION\t1.13.00\t1.13.00\nBPM_DEF\t180.0\t180.0\t180.0\t180.0\nTAP\t0\t0\t0\t4\n');
  archive.addFile(ArchiveFile('music/music$padded/${padded}_03.c2s', c2s.length, c2s));

  final zipBytes = ZipEncoder().encode(archive);
  outFile.parent.createSync(recursive: true);
  outFile.writeAsBytesSync(zipBytes, flush: true);
}

void main() {
  group('iOS audio .ogg -> .wav auto-transcode', () {
    late Directory tmpRoot;

    setUp(() {
      tmpRoot = Directory.systemTemp.createTempSync('chunimate_ios_audio_');
    });

    tearDown(() {
      if (tmpRoot.existsSync()) {
        tmpRoot.deleteSync(recursive: true);
      }
    });

    test('transcodes extracted_audio_kit .ogg SFX & BGM once via manifest neg_cue_id on iOS', () async {
      final kitDir = Directory(p.join(tmpRoot.path, 'extracted_audio_kit'))
        ..createSync(recursive: true);
      final oggDir = Directory(p.join(kitDir.path, 'ogg'))..createSync(recursive: true);
      final cacheDir = Directory(p.join(tmpRoot.path, 'sfx_cache'));

      File(p.join(oggDir.path, 'se_tap.ogg')).writeAsBytesSync(_makeFakeOggBytes());
      File(p.join(oggDir.path, 'bgm_advertise.ogg')).writeAsBytesSync(_makeFakeOggBytes());

      File(p.join(kitDir.path, 'audio_kit_manifest.json')).writeAsStringSync(
        jsonEncode({
          'schema_version': 2,
          'slots': [
            {
              'slot': 'se_tap',
              'category': 'tap',
              'cue_id': 224,
              'neg_cue_id': -225,
              'ogg_rel_path': 'ogg/se_tap.ogg',
            },
            {
              'slot': 'bgm_advertise',
              'category': 'bgm',
              'cue_id': 186,
              'neg_cue_id': -187,
              'ogg_rel_path': 'ogg/bgm_advertise.ogg',
            },
          ],
        }),
      );

      final bridge = _FakeTranscodeBridge();
      final engine = ChuniAudioEngine(enableHardwareAudio: false);
      addTearDown(engine.dispose);

      final report = await engine.discoverAudioKit(
        extractedAudioKitDir: kitDir.path,
        bridge: bridge,
        cacheDir: cacheDir.path,
        transcodeOggToWav: true,
      );

      expect(report.loadedSfxKinds, contains(SfxKind.tap));
      expect(
        engine.resolvedSystemBgmPaths[ArcadeBgmKind.titleAttract],
        endsWith('.wav'),
      );
      expect(bridge.transcodedCueIds, contains(-225));
      expect(bridge.transcodedCueIds, contains(-187));

      // Second discovery must reuse cached WAVs without re-transcoding those cues.
      final callsBeforeSecondRun = bridge.transcodedCueIds.length;
      final engine2 = ChuniAudioEngine(enableHardwareAudio: false);
      addTearDown(engine2.dispose);
      await engine2.discoverAudioKit(
        extractedAudioKitDir: kitDir.path,
        bridge: bridge,
        cacheDir: cacheDir.path,
        transcodeOggToWav: true,
      );
      expect(
        bridge.transcodedCueIds.sublist(callsBeforeSecondRun),
        isNot(contains(-225)),
      );
      expect(
        bridge.transcodedCueIds.sublist(callsBeforeSecondRun),
        isNot(contains(-187)),
      );
    });
  });

  group('iOS .chupack auto-discovery (BundledPack + Documents)', () {
    late Directory tmpRoot;

    setUp(() {
      tmpRoot = Directory.systemTemp.createTempSync('chunimate_ios_pack_');
    });

    tearDown(() {
      if (tmpRoot.existsSync()) {
        tmpRoot.deleteSync(recursive: true);
      }
    });

    test('imports BundledPack on first launch and auto-upgrades from Documents later', () async {
      final storageRoot = Directory(p.join(tmpRoot.path, 'app_support'));
      final docsDir = Directory(p.join(tmpRoot.path, 'Documents'))..createSync();
      final bundledDir = Directory(p.join(tmpRoot.path, 'Runner.app', 'BundledPack'))
        ..createSync(recursive: true);

      final bundledPack = File(p.join(bundledDir.path, 'ChuniMate-Starter-6Songs.chupack'));
      _writeMinimalChupack(bundledPack, musicId: 1001, title: 'Bundled Track');

      final storage = LocalStorageService(
        storageRootOverride: storageRoot,
        documentsDirOverride: docsDir,
      );
      await storage.initialize();
      // Simulate clean iOS install (no Windows E:/Game/mate mounted).
      await storage.updateVfsMountConfig(
        storage.vfsMountConfig.copyWith(mateRoot: ''),
      );
      final bridge = DartFallbackEngine();
      final manager = PackUpgradeManager(bridge: bridge, storage: storage);
      await manager.mountCurrent();

      // 1. First launch imports from BundledPack and keeps the read-only bundle file intact.
      final bundledDiff = await manager.maybeInstallIosExternalPacks(
        bundledPackDirOverride: bundledDir.path,
        documentsDirOverride: docsDir.path,
        isIosOverride: true,
      );
      expect(bundledDiff, isNotNull);
      expect(bundledDiff!.validationPassed, isTrue);
      expect(bundledDiff.afterSongCount, greaterThanOrEqualTo(1));
      expect(bundledPack.existsSync(), isTrue);

      // 2. Subsequent launch with no new Documents pack is a clean no-op.
      final noopDiff = await manager.maybeInstallIosExternalPacks(
        bundledPackDirOverride: bundledDir.path,
        documentsDirOverride: docsDir.path,
        isIosOverride: true,
      );
      expect(noopDiff, isNull);

      // 3. User drops FullLibrary pack into iOS Files App (Documents) -> auto-upgrades!
      final docPack = File(p.join(docsDir.path, 'ChuniMate-Authentic-FullLibrary.chupack'));
      _writeMinimalChupack(docPack, musicId: 2002, title: 'Documents Upgrade Track');

      final docDiff = await manager.maybeInstallIosExternalPacks(
        bundledPackDirOverride: bundledDir.path,
        documentsDirOverride: docsDir.path,
        isIosOverride: true,
      );
      expect(docDiff, isNotNull);
      expect(docDiff!.validationPassed, isTrue);
      expect(docDiff.afterSongCount, greaterThanOrEqualTo(2));
      expect(docPack.existsSync(), isTrue);

      // 4. Subsequent launch does not re-import the same Documents pack.
      final noopAfterDoc = await manager.maybeInstallIosExternalPacks(
        bundledPackDirOverride: bundledDir.path,
        documentsDirOverride: docsDir.path,
        isIosOverride: true,
      );
      expect(noopAfterDoc, isNull);
    });
  });
}
