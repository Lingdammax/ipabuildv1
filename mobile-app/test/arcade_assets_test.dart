import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' as material_check;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';

/// Builds a synthetic 4x4 uncompressed BGRA8 DDS.
Uint8List _makeBgra8Dds(int width, int height, int r, int g, int b, int a) {
  final buf = Uint8List(128 + width * height * 4);
  final bd = ByteData.sublistView(buf);
  bd.setUint32(0, 0x20534444, Endian.little); // 'DDS '
  bd.setUint32(4, 124, Endian.little);
  bd.setUint32(8, 0x00001007, Endian.little);
  bd.setUint32(12, height, Endian.little);
  bd.setUint32(16, width, Endian.little);
  bd.setUint32(76, 32, Endian.little);
  bd.setUint32(80, 0x00000041, Endian.little); // RGB + ALPHAPIXELS
  bd.setUint32(88, 32, Endian.little);
  bd.setUint32(92, 0x00FF0000, Endian.little); // R
  bd.setUint32(96, 0x0000FF00, Endian.little); // G
  bd.setUint32(100, 0x000000FF, Endian.little); // B
  bd.setUint32(104, 0xFF000000, Endian.little); // A
  for (int i = 128; i < buf.length; i += 4) {
    buf[i] = b;
    buf[i + 1] = g;
    buf[i + 2] = r;
    buf[i + 3] = a;
  }
  return buf;
}

/// Builds a synthetic 24-bit BGR8 DDS.
Uint8List _makeBgr8Dds(int width, int height, int r, int g, int b) {
  final buf = Uint8List(128 + width * height * 3);
  final bd = ByteData.sublistView(buf);
  bd.setUint32(0, 0x20534444, Endian.little);
  bd.setUint32(4, 124, Endian.little);
  bd.setUint32(8, 0x00001007, Endian.little);
  bd.setUint32(12, height, Endian.little);
  bd.setUint32(16, width, Endian.little);
  bd.setUint32(76, 32, Endian.little);
  bd.setUint32(80, 0x00000040, Endian.little); // RGB
  bd.setUint32(88, 24, Endian.little);
  bd.setUint32(92, 0x00FF0000, Endian.little);
  bd.setUint32(96, 0x0000FF00, Endian.little);
  bd.setUint32(100, 0x000000FF, Endian.little);
  for (int i = 128; i < buf.length; i += 3) {
    buf[i] = b;
    buf[i + 1] = g;
    buf[i + 2] = r;
  }
  return buf;
}

/// Builds a synthetic DX10 DDS header + payload.
Uint8List _makeDx10Dds(int width, int height, int dxgiFormat, Uint8List payload) {
  final buf = Uint8List(148 + payload.length);
  final bd = ByteData.sublistView(buf);
  bd.setUint32(0, 0x20534444, Endian.little);
  bd.setUint32(4, 124, Endian.little);
  bd.setUint32(8, 0x00001007, Endian.little);
  bd.setUint32(12, height, Endian.little);
  bd.setUint32(16, width, Endian.little);
  bd.setUint32(76, 32, Endian.little);
  bd.setUint32(80, 0x00000004, Endian.little); // FOURCC
  bd.setUint32(84, 0x30315844, Endian.little); // 'DX10'
  bd.setUint32(128, dxgiFormat, Endian.little);
  bd.setUint32(132, 3, Endian.little); // TEXTURE2D
  bd.setUint32(140, 1, Endian.little); // arraySize
  buf.setRange(148, 148 + payload.length, payload);
  return buf;
}

/// Builds a synthetic 4x4 BC7 Mode 6 block with constant RGBA (ep0 == ep1).
Uint8List _makeBc7Mode6SolidBlock(int r7, int g7, int b7, int a7, int pBit) {
  final block = Uint8List(16);
  int bitPos = 0;
  void writeBits(int val, int count) {
    for (int i = 0; i < count; i++) {
      if (((val >> i) & 1) != 0) {
        block[bitPos >> 3] |= 1 << (bitPos & 7);
      }
      bitPos++;
    }
  }

  // Mode 6: 6 zeros followed by 1 (7 bits)
  writeBits(0x40, 7);
  // Endpoints: R0, R1, G0, G1, B0, B1, A0, A1 (7 bits each)
  writeBits(r7, 7);
  writeBits(r7, 7);
  writeBits(g7, 7);
  writeBits(g7, 7);
  writeBits(b7, 7);
  writeBits(b7, 7);
  writeBits(a7, 7);
  writeBits(a7, 7);
  // P-bits: P0, P1 (1 bit each)
  writeBits(pBit, 1);
  writeBits(pBit, 1);
  // Remaining 63 index bits = 0 (selects endpoint 0 for all 16 pixels)
  return block;
}

/// Builds a synthetic 4x4 DXT1 block with solid RGB565 color.
Uint8List _makeDxt1SolidBlock(int rgb565) {
  final block = Uint8List(8);
  block[0] = rgb565 & 0xFF;
  block[1] = (rgb565 >> 8) & 0xFF;
  block[2] = rgb565 & 0xFF;
  block[3] = (rgb565 >> 8) & 0xFF;
  // All 16 2-bit indices = 0 -> color0
  return block;
}

class _FakeBridge implements ChuniEngineBridge {
  _FakeBridge(this.images);
  final Map<String, DecodedRgbaImage> images;

  @override
  VfsVersionInfo? get versionInfo => null;

  @override
  bool get isUsingNativeFfi => false;

  @override
  Future<DecodedRgbaImage?> decodeImage(String vfsRelPath) async =>
      images[vfsRelPath];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ArcadeDdsExtractor — synthetic DDS / DX10 / BC7 / SVO / AFB', () {
    test('decodes BGRA8 and BGR8 DDS accurately', () {
      final bgra = _makeBgra8Dds(4, 4, 255, 225, 0, 200);
      final decoded = ArcadeDdsExtractor.decodeDds(bgra);
      expect(decoded, isNotNull);
      expect(decoded!.width, 4);
      expect(decoded.height, 4);
      expect(decoded.pixels[0], 255); // R
      expect(decoded.pixels[1], 225); // G
      expect(decoded.pixels[2], 0); // B
      expect(decoded.pixels[3], 200); // A

      final bgr = _makeBgr8Dds(4, 4, 0, 200, 255);
      final decodedBgr = ArcadeDdsExtractor.decodeDds(bgr);
      expect(decodedBgr, isNotNull);
      expect(decodedBgr!.pixels[0], 0);
      expect(decodedBgr.pixels[1], 200);
      expect(decodedBgr.pixels[2], 255);
      expect(decodedBgr.pixels[3], 255);
    });

    test('decodes DX10 RGBA8, BGRA8, BC1, and BC7 blocks accurately', () {
      // DX10 RGBA8
      final rgbaPayload = Uint8List(4 * 4 * 4);
      for (int i = 0; i < rgbaPayload.length; i += 4) {
        rgbaPayload[i] = 12;
        rgbaPayload[i + 1] = 180;
        rgbaPayload[i + 2] = 240;
        rgbaPayload[i + 3] = 250;
      }
      final dx10Rgba = _makeDx10Dds(
        4,
        4,
        ArcadeDdsExtractor.dxgiFormatR8G8B8A8Unorm,
        rgbaPayload,
      );
      final dRgba = ArcadeDdsExtractor.decodeDds(dx10Rgba);
      expect(dRgba, isNotNull);
      expect(dRgba!.pixels.sublist(0, 4), <int>[12, 180, 240, 250]);

      // DX10 BC1 (solid red RGB565 = 0xF800)
      final dx10Bc1 = _makeDx10Dds(
        4,
        4,
        ArcadeDdsExtractor.dxgiFormatBc1Unorm,
        _makeDxt1SolidBlock(0xF800),
      );
      final dBc1 = ArcadeDdsExtractor.decodeDds(dx10Bc1);
      expect(dBc1, isNotNull);
      expect(dBc1!.pixels[0], 255);
      expect(dBc1.pixels[1], 0);
      expect(dBc1.pixels[2], 0);
      expect(dBc1.pixels[3], 255);

      // DX10 BC7 (mode 6 solid: R=(120<<1)|1=241, G=(64<<1)|1=129, B=(10<<1)|1=21, A=(127<<1)|1=255)
      final dx10Bc7 = _makeDx10Dds(
        4,
        4,
        ArcadeDdsExtractor.dxgiFormatBc7Unorm,
        _makeBc7Mode6SolidBlock(120, 64, 10, 127, 1),
      );
      final dBc7 = ArcadeDdsExtractor.decodeDds(dx10Bc7);
      expect(dBc7, isNotNull);
      expect(dBc7!.width, 4);
      expect(dBc7.height, 4);
      expect(dBc7.pixels[0], 241);
      expect(dBc7.pixels[1], 129);
      expect(dBc7.pixels[2], 21);
      expect(dBc7.pixels[3], 255);
    });

    test('premultiplyRgba converts straight (255,255,255,0) to (0,0,0,0) for Flutter ui.Image',
        () async {
      final straight = Uint8List.fromList(<int>[
        255, 255, 255, 0, // transparent white (CHUNITHM DXT5 background)
        255, 128, 0, 128, // 50% translucent orange
        10, 20, 30, 255, // opaque
        0, 200, 255, 0, // transparent cyan
      ]);
      final premul = ArcadeDdsExtractor.premultiplyRgba(straight);
      expect(premul.sublist(0, 4), <int>[0, 0, 0, 0]);
      expect(premul.sublist(4, 8), <int>[128, 64, 0, 128]);
      expect(premul.sublist(8, 12), <int>[10, 20, 30, 255]);
      expect(premul.sublist(12, 16), <int>[0, 0, 0, 0]);

      final img = await ArcadeDdsExtractor.rgbaToUiImage(
        DecodedRgbaImage(pixels: straight, width: 2, height: 2),
      );
      addTearDown(img.dispose);
      final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      expect(bd, isNotNull);
      final bytes = bd!.buffer.asUint8List();
      expect(bytes.sublist(0, 4), <int>[0, 0, 0, 0]);
      expect(bytes.sublist(8, 12), <int>[10, 20, 30, 255]);
    });

    test('scans and extracts multi-DDS synthetic AFB & SVO containers', () async {
      final dds0 = _makeBgra8Dds(8, 4, 255, 0, 0, 255);
      final dds1 = _makeBgra8Dds(4, 4, 0, 255, 0, 255);

      // Synthetic AFB with ordered .dds name table before first DDS chunk.
      final afbBuilder = BytesBuilder();
      afbBuilder.add(utf8.encode('AFBHDR\x00chu_count_number_combo.dds\x00chu_count_number_combo.dds\x00chu_count_text_combo.dds\x00chu_count_text_combo.dds\x00\x00\x00\x00'));
      afbBuilder.add(dds0);
      afbBuilder.add(Uint8List(32));
      afbBuilder.add(dds1);
      final afbBytes = afbBuilder.toBytes();

      final chunks = ArcadeDdsExtractor.scanEmbeddedDds(afbBytes);
      expect(chunks.length, 2);
      expect(chunks[0].name, 'chu_count_number_combo.dds');
      expect(chunks[0].header.width, 8);
      expect(chunks[0].header.height, 4);
      expect(chunks[1].name, 'chu_count_text_combo.dds');
      expect(chunks[1].header.width, 4);

      final entries = await ArcadeDdsExtractor.extractEmbeddedImages(afbBytes);
      expect(entries.length, 2);
      expect(entries[0].image.width, 8);
      expect(entries[1].image.width, 4);

      final byName = await ArcadeDdsExtractor.extractEmbeddedImage(
        afbBytes,
        nameContains: 'text_combo',
      );
      expect(byName, isNotNull);
      expect(byName!.width, 4);

      for (final e in entries) {
        e.dispose();
      }
      byName.dispose();

      // Synthetic SVO with nearby ASCII material tag before DDS.
      final svoBuilder = BytesBuilder();
      svoBuilder.add(Uint8List(40));
      svoBuilder.add(utf8.encode('chu_notes_tap_04_v110\x00\x00\x00'));
      svoBuilder.add(dds0);
      final svoChunks = ArcadeDdsExtractor.scanEmbeddedDds(svoBuilder.toBytes());
      expect(svoChunks.length, 1);
      expect(svoChunks[0].name, contains('chu_notes_tap_04_v110'));
    });
  });

  group('Real E:/Game/mate/data/ verification (when mounted)', () {
    final hasMate = Directory('E:/Game/mate/data').existsSync();

    test('decodes real surfboard DDS, SVO, AFB, and SRD files', () async {
      if (!hasMate) return;

      final atlas = ArcadeTextureAtlas(
        mateRoot: 'E:/Game/mate',
        autoDetectDefaultDirs: false,
      );
      addTearDown(atlas.dispose);

      // 1. Standalone surfboard DDS
      final scoreNumImg =
          await atlas.loadTexture(ArcadeAtlasPresets.resultScoreNumbers);
      expect(scoreNumImg, isNotNull);
      expect(scoreNumImg!.width, 1024);
      expect(scoreNumImg.height, 640);
      expect(atlas.getCached(ArcadeAtlasPresets.resultScoreNumbers), isNotNull);

      final timerImg = await atlas.loadTexture(ArcadeAtlasPresets.timerSheet);
      expect(timerImg, isNotNull);
      expect(timerImg!.width, 512);
      expect(timerImg.height, 512);

      // 2. Real SVO embedded DDS
      final tapEntries =
          await atlas.loadEmbeddedTextures(ArcadeAtlasPresets.svoTapNote04);
      expect(tapEntries, isNotEmpty);
      expect(tapEntries.first.width, 256);
      expect(tapEntries.first.height, 128);
      expect(atlas.getCached('${ArcadeAtlasPresets.svoTapNote04}#0'), isNotNull);

      // 3. Real AFB embedded DDS
      final comboEntries =
          await atlas.loadEmbeddedTextures(ArcadeAtlasPresets.afbComboCount);
      expect(comboEntries.length, 2);
      expect(comboEntries[0].name.toLowerCase(), contains('number_combo'));
      expect(comboEntries[1].name.toLowerCase(), contains('text_combo'));

      final scoreEntries =
          await atlas.loadEmbeddedTextures(ArcadeAtlasPresets.afbScoreCount);
      expect(scoreEntries.length, 3);
      expect(scoreEntries[1].name.toLowerCase(), contains('number_white'));
      expect(scoreEntries[2].name.toLowerCase(), contains('comma'));

      final keyBeam = await atlas.loadEmbeddedTexture(
        ArcadeAtlasPresets.afbTapKeyBeam,
        index: 0,
      );
      expect(keyBeam, isNotNull);
      expect(keyBeam!.width, 16);
      expect(keyBeam.height, 128);

      // 4. Real Surfride SRD crop table
      final timeCrops = await atlas.loadSrdCrops(ArcadeAtlasPresets.srdTime);
      expect(timeCrops['CHU_UI_Time_00_v10'], isNotNull);
      expect(timeCrops['CHU_UI_Time_00_v10']!.crops.length, greaterThanOrEqualTo(10));

      // 5. Verified SVO index traps (ntt_extap_05 [1] & ntt_dmg_05 [2]) + BGR888 ntt_ahact_04
      final exTap5Spec = ArcadeAtlasPresets.svoNoteSpec(ArcadeSvoNoteFamily.exTap, 5);
      expect(exTap5Spec.bodyDdsIndex, 1);
      expect(exTap5Spec.effectDdsIndex, 0);
      expect(exTap5Spec.activeCrop.x, 66);
      final exTap5Body = await atlas.loadSvoNoteBody(ArcadeSvoNoteFamily.exTap, 5);
      expect(exTap5Body, isNotNull);
      expect(exTap5Body!.width, 512);
      expect(exTap5Body.height, 128);
      final exTap5Eff = await atlas.loadSvoNoteEffect(ArcadeSvoNoteFamily.exTap, 5);
      expect(exTap5Eff, isNotNull);
      expect(exTap5Eff!.width, 8);
      expect(exTap5Eff.height, 64);

      final dmg5Spec = ArcadeAtlasPresets.svoNoteSpec(ArcadeSvoNoteFamily.damage, 5);
      expect(dmg5Spec.bodyDdsIndex, 2);
      final dmg5Body = await atlas.loadSvoNoteBody(ArcadeSvoNoteFamily.damage, 5);
      expect(dmg5Body, isNotNull);
      expect(dmg5Body!.width, 512);
      expect(dmg5Body.height, 128);

      final ahAct4 = await atlas.loadSvoNoteBody(ArcadeSvoNoteFamily.airAction, 4);
      expect(ahAct4, isNotNull);
      expect(ahAct4!.width, 256);
      expect(ahAct4.height, 64);

      // 6. Real Judge Text, Tap Bomb, Slide Keep AFB extraction & preset rect checks
      final judgeEntries =
          await atlas.loadEmbeddedTextures(ArcadeAtlasPresets.afbTapText);
      expect(judgeEntries.length, 2);
      expect(judgeEntries[0].width, 512);
      expect(judgeEntries[1].width, 268);
      expect(ArcadeAtlasPresets.tapJudgeRects.length, 12);
      expect(ArcadeAtlasPresets.judgeJCritHeaven.width, 249);

      final slideKeep =
          await atlas.loadEmbeddedTextures(ArcadeAtlasPresets.afbSlideKeep);
      expect(slideKeep.length, 3);
      expect(slideKeep[1].width, 128); // BGR888 lightball!

      // 7. Verify key Screen 1-6 UI DDS paths exist in coreUiTexturePaths & decode
      expect(ArcadeAtlasPresets.coreUiTexturePaths.length, greaterThanOrEqualTo(33));
      final cloudBg = await atlas.loadTexture(ArcadeAtlasPresets.commonBgMateCloud);
      expect(cloudBg, isNotNull);
      expect(cloudBg!.width, 1920);
      expect(cloudBg.height, 1080);

      // 8. Verify real CHUNITHM DXT5 Sega logo uploads with clean premultiplied (0,0,0,0) transparent corner
      final segaLogo = await atlas.loadTexture(ArcadeAtlasPresets.advertiseSegaLogo);
      expect(segaLogo, isNotNull);
      final segaBytes =
          (await segaLogo!.toByteData(format: ui.ImageByteFormat.rawRgba))!
              .buffer
              .asUint8List();
      expect(segaBytes.sublist(0, 4), <int>[0, 0, 0, 0]);

      // 9. Verify real Account 1 extracted_ui_kit + ui_atlas_manifest.json binding (when present)
      if (Directory(ArcadeTextureAtlas.defaultExtractedUiKitDir).existsSync()) {
        final kitAtlas = ArcadeTextureAtlas(
          mateRoot: 'E:/Game/mate',
          extractedUiKitDir: ArcadeTextureAtlas.defaultExtractedUiKitDir,
          autoDetectDefaultDirs: false,
        );
        addTearDown(kitAtlas.dispose);
        final manifest = await kitAtlas.ensureManifestLoaded();
        expect(manifest.entriesByKey.length, greaterThan(200));

        final noteTap = await kitAtlas.loadKitSprite('note/tap');
        expect(noteTap, isNotNull);
        expect(noteTap!.width, 256);

        final rankS = await kitAtlas.loadKitSprite('rank_s');
        expect(rankS, isNotNull);
        expect(rankS!.width, 146);
        expect(rankS.height, 176);

        final titleWord = await kitAtlas.loadKitSprite('title_wordmark_chunithm');
        expect(titleWord, isNotNull);
        expect(titleWord!.width, 489);

        // Full DDS atlas lookup must still decode full 1024x1024 Rank sheet (not hijacked by rank_s crop!)
        final fullRankAtlas = await kitAtlas.loadTexture(ArcadeAtlasPresets.resultRanks);
        expect(fullRankAtlas, isNotNull);
        expect(fullRankAtlas!.width, 1024);
        expect(fullRankAtlas.height, 1024);
      }
    });

    test('ArcadeA000Catalog scans real A000 folders cleanly', () async {
      if (!hasMate) return;

      final catalog = ArcadeA000Catalog(
        mateRoot: 'E:/Game/mate',
        autoDetectDefaultDirs: false,
      );

      final plates = await catalog.loadNamePlates(maxItems: 8);
      expect(plates.length, 8);
      expect(plates.first.id, greaterThan(0));
      expect(plates.first.ddsRelPath, endsWith('.dds'));

      final chars = await catalog.loadCharacters(maxItems: 6);
      expect(chars.length, 6);
      expect(chars.first.fullDdsRelPath, contains('CHU_UI_Character_'));

      final trophies = await catalog.loadTrophies(maxItems: 12);
      expect(trophies.length, 12);
      expect(trophies.first.name, isNotEmpty);

      final accessories = await catalog.loadAvatarAccessories(maxItems: 10);
      expect(accessories.length, 10);
      expect(accessories.first.category, isNot(ArcadeAvatarCategory.unknown));

      final stages = await catalog.loadStages(maxItems: 10);
      expect(stages.length, 10);
      expect(stages.first.imageDdsRelPath, endsWith('.dds'));

      final frames = await catalog.loadFrames();
      expect(frames.length, greaterThanOrEqualTo(1));
    });
  });

  group('ArcadeTextureAtlas — extracted_ui_kit manifest, VFS & bridge fallback', () {
    late Directory scratchDir;

    setUp(() async {
      scratchDir = Directory(
        p.join(
          'E:/ChuniPort/toolchain/tmp_test_arcade_assets',
          'run_${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
      await scratchDir.create(recursive: true);
    });

    tearDown(() async {
      if (await scratchDir.exists()) {
        await scratchDir.delete(recursive: true);
      }
    });

    test('loads manifest PNG override, vfsByteReader, and bridge fallback', () async {
      // Write a tiny valid DDS into manifest target (decodeToUiImage handles both PNG & DDS!)
      final overrideFile = File(p.join(scratchDir.path, 'custom_banner.dds'));
      await overrideFile.writeAsBytes(_makeBgra8Dds(16, 8, 255, 225, 0, 255));

      final manifestFile = File(p.join(scratchDir.path, 'ui_atlas_manifest.json'));
      await manifestFile.writeAsString(
        jsonEncode(<String, dynamic>{
          'textures': <String, dynamic>{
            'title_banner': <String, dynamic>{
              'png': 'custom_banner.dds',
              'source': 'data/surfboard/texture/CHU_UI_Transition_v250.dds',
              'width': 16,
              'height': 8,
              'crops': <String, dynamic>{
                'logo': <String, dynamic>{'x': 2, 'y': 1, 'w': 12, 'h': 6},
              },
            },
          },
        }),
      );

      final fakeBridge = _FakeBridge(<String, DecodedRgbaImage>{
        'data/dds/bridge_only.dds': DecodedRgbaImage(
          pixels: Uint8List.fromList(List<int>.filled(4 * 4 * 4, 255)),
          width: 4,
          height: 4,
        ),
      });

      final vfsBytes = _makeBgra8Dds(8, 8, 0, 200, 255, 255);
      final atlas = ArcadeTextureAtlas(
        extractedUiKitDir: scratchDir.path,
        bridge: fakeBridge,
        vfsByteReader: (rel) async =>
            rel == 'data/dds/vfs_only.dds' ? vfsBytes : null,
        autoDetectDefaultDirs: false,
      );
      addTearDown(atlas.dispose);

      final manifestImg = await atlas.loadTexture('title_banner');
      expect(manifestImg, isNotNull);
      expect(manifestImg!.width, 16);
      expect(manifestImg.height, 8);
      final crop = atlas.getManifestCrop('title_banner', 'logo');
      expect(crop, isNotNull);
      expect(crop!.width, 12);

      final vfsImg = await atlas.loadTexture('data/dds/vfs_only.dds');
      expect(vfsImg, isNotNull);
      expect(vfsImg!.width, 8);

      final bridgeImg = await atlas.loadTexture('data/dds/bridge_only.dds');
      expect(bridgeImg, isNotNull);
      expect(bridgeImg!.width, 4);

      // Verify eviction counts unique standalone GPU handles (not alias keys)
      // and removes all aliases cleanly on eviction so no disposed handle leaks.
      final smallAtlas = ArcadeTextureAtlas(
        maxCachedTextures: 2,
        vfsByteReader: (rel) async => _makeBgra8Dds(4, 4, 10, 20, 30, 255),
        autoDetectDefaultDirs: false,
      );
      addTearDown(smallAtlas.dispose);
      final a = await smallAtlas.loadTexture('data/dds/tex_a.dds');
      final b = await smallAtlas.loadTexture('data/dds/tex_b.dds');
      expect(a, isNotNull);
      expect(b, isNotNull);
      expect(smallAtlas.cachedTextureCount, 2);
      expect(smallAtlas.getCached('tex_a.dds'), same(a));

      // Loading a 3rd texture evicts tex_a AND its basename alias cleanly.
      final c = await smallAtlas.loadTexture('data/dds/tex_c.dds');
      expect(c, isNotNull);
      expect(smallAtlas.cachedTextureCount, 2);
      expect(smallAtlas.getCached('data/dds/tex_a.dds'), isNull);
      expect(smallAtlas.getCached('tex_a.dds'), isNull);
      expect(smallAtlas.getCached('data/dds/tex_b.dds'), same(b));
      expect(smallAtlas.getCached('data/dds/tex_c.dds'), same(c));
    });

    test('ArcadeA000Catalog falls back cleanly when directory is absent', () async {
      final catalog = ArcadeA000Catalog(
        mateRoot: p.join(scratchDir.path, 'nonexistent'),
        autoDetectDefaultDirs: false,
      );
      await catalog.scanAll();
      expect(catalog.namePlates, isNotEmpty);
      expect(catalog.characters, isNotEmpty);
      expect(catalog.trophies, isNotEmpty);
      expect(catalog.avatarAccessories, isNotEmpty);
      expect(catalog.stages, isNotEmpty);
      expect(catalog.frames, isNotEmpty);
    });
  });

  group('Bitmap numbers & authentic X-VERSE widgets (zero Material)', () {
    testWidgets('renders bitmap numbers and arcade primitives without Material widgets',
        (tester) async {
      final sheet = await tester.runAsync(
        () => ArcadeDdsExtractor.decodeToUiImage(
          _makeBgra8Dds(100, 16, 255, 225, 0, 255),
        ),
      );
      expect(sheet, isNotNull);
      addTearDown(sheet!.dispose);

      int presses = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 800,
            height: 600,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                ArcadeParallelogramStrip(
                  child: const ArcadeOutlinedText(
                    'CHUNITHM X-VERSE',
                    fontSize: 22,
                  ),
                ),
                ArcadeBitmapNumberText(
                  value: ArcadeBitmapNumberText.formatScore(1009850),
                  fontSpec: ArcadeBitmapFontSpec.grid(columns: 10),
                  image: sheet,
                  digitHeight: 40,
                ),
                ArcadeBitmapNumberText(
                  value: '16.85',
                  fontSpec: ArcadeBitmapFontSpec.grid(columns: 10),
                  image: null, // Exercises clean vector fallback
                  digitHeight: 28,
                ),
                ArcadeSprite(
                  image: sheet,
                  crop: ArcadeSpriteRect.gridCell(
                    column: 3,
                    row: 0,
                    columns: 10,
                    rows: 1,
                  ),
                  width: 48,
                  height: 32,
                  flipX: true,
                  skewX: -0.1,
                ),
                ArcadeNineSlice(
                  image: sheet,
                  centerSlice: const EdgeInsets.all(4),
                  width: 160,
                  height: 44,
                  child: const Center(child: Text('9-SLICE')),
                ),
                ArcadeSlantedPlate(
                  child: ArcadeTactileButton(
                    onPressed: () => presses++,
                    child: const Text('GAME START'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(ArcadeBitmapNumberText.formatScore(1009850), '1,009,850');
      expect(find.text('GAME START'), findsOneWidget);
      await tester.tap(find.text('GAME START'));
      await tester.pumpAndSettle();
      expect(presses, 1);

      // Strict anti-Material-slop assertion
      expect(find.byType(material_check.Card), findsNothing);
      expect(find.byType(material_check.AppBar), findsNothing);
      expect(find.byType(material_check.Chip), findsNothing);
      expect(find.byType(material_check.ElevatedButton), findsNothing);
      expect(find.byType(material_check.Icon), findsNothing);
    });
  });
}
