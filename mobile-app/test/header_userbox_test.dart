import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuniport_mobile/arcade_assets/arcade_assets.dart';
import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/core_types/models.dart';
import 'package:chuniport_mobile/ui/header_and_userbox/header_and_userbox.dart';

Widget _pureWidgetsHost(Widget child, {Size size = const Size(1280, 720)}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: MediaQuery(
      data: MediaQueryData(size: size),
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: child,
      ),
    ),
  );
}

PlayerProfile _sampleProfile({double rating = 16.85}) {
  return PlayerProfile(
    id: 'aime-001',
    displayName: 'X-VERSE PLAYER',
    accessCode20: '00001234567890123456',
    felicaIdm: '0077B0F971829381',
    characterId: 0,
    characterName: 'CHUNI PENGUIN',
    skillId: 1,
    skillName: 'Gauge Boost +',
    totalRating: rating,
    playCount: 42,
    playMode: PlayMode.freePlayAllSongs,
  );
}

void main() {
  late ArcadeTextureAtlas offlineAtlas;
  late ArcadeA000Catalog offlineCatalog;

  setUp(() {
    offlineAtlas = ArcadeTextureAtlas(autoDetectDefaultDirs: false);
    offlineCatalog = ArcadeA000Catalog(autoDetectDefaultDirs: false);
  });

  tearDown(() {
    offlineAtlas.dispose();
  });

  test('Zero Material imports and zero #070A14 dark backend colors in header_and_userbox', () {
    final dir = Directory('lib/ui/header_and_userbox');
    expect(dir.existsSync(), isTrue);
    final dartFiles = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    expect(dartFiles.length, greaterThanOrEqualTo(5));

    for (final file in dartFiles) {
      final src = file.readAsStringSync();
      expect(
        src.contains('package:flutter/material.dart'),
        isFalse,
        reason: '${file.path} must NOT import package:flutter/material.dart',
      );
      expect(
        src.toUpperCase().contains('070A14'),
        isFalse,
        reason: '${file.path} must NOT use #070A14 dark backend color',
      );
    }
  });

  test('ArcadeRatingTier maps all 7 header bitmap rows and 6 backing plates accurately', () {
    expect(ArcadeRatingTier.forRating(3.50), ArcadeRatingTier.colorGreen);
    expect(ArcadeRatingTier.forRating(5.20), ArcadeRatingTier.colorOrange);
    expect(ArcadeRatingTier.forRating(8.75), ArcadeRatingTier.colorRed);
    expect(ArcadeRatingTier.forRating(11.40), ArcadeRatingTier.colorPurple);
    expect(ArcadeRatingTier.forRating(12.50), ArcadeRatingTier.bronze);
    expect(ArcadeRatingTier.forRating(13.80), ArcadeRatingTier.silver);
    expect(ArcadeRatingTier.forRating(14.90), ArcadeRatingTier.gold);
    expect(ArcadeRatingTier.forRating(15.60), ArcadeRatingTier.platinum);
    expect(ArcadeRatingTier.forRating(16.85), ArcadeRatingTier.rainbow);
    expect(ArcadeRatingTier.forRating(17.25), ArcadeRatingTier.rainbowKiwami);

    expect(ArcadeRatingTier.platinum.digitRowY, 0.0);
    expect(ArcadeRatingTier.gold.digitRowY, 28.0);
    expect(ArcadeRatingTier.silver.digitRowY, 56.0);
    expect(ArcadeRatingTier.bronze.digitRowY, 84.0);
    expect(ArcadeRatingTier.colorPurple.digitRowY, 112.0);
    expect(ArcadeRatingTier.rainbow.digitRowY, 140.0);
    expect(ArcadeRatingTier.rainbowKiwami.digitRowY, 168.0);
    expect(ArcadeRatingTier.rainbowKiwami.plateIndex, 5);

    final kiwamiSpec =
        ArcadeHeaderPresets.headerRatingFontSpec(ArcadeRatingTier.rainbowKiwami);
    expect(kiwamiSpec.glyphs['0']?.x, 551.0);
    expect(kiwamiSpec.glyphs['0']?.y, 168.0);
    expect(kiwamiSpec.glyphs['9']?.x, 767.0);
    expect(kiwamiSpec.glyphs['.']?.x, 792.0);
  });

  testWidgets('ArcadePenguinAvatar enforces exact 16-layer Z-order and animates cleanly', (tester) async {
    expect(ArcadePenguinAvatar.layerSpecs.length, 16);
    expect(ArcadePenguinAvatar.layerSpecs.first.castName, 'PAT_back');
    expect(ArcadePenguinAvatar.layerSpecs.last.castName, 'PAT_Front');
    expect(ArcadePenguinAvatar.layerSpecs[8].castName, 'PAT_Wear');
    expect(ArcadePenguinAvatar.layerSpecs[13].castName, 'left_hand');
    expect(ArcadePenguinAvatar.layerSpecs[13].mirrorX, isTrue);
    expect(ArcadePenguinAvatar.layerSpecs[13].pivotX, 12.0);

    final face5 = ArcadePenguinAvatar.faceExpressionCrop(5);
    expect(face5.x, 224.0);
    expect(face5.y, 140.0);
    expect(face5.width, 224.0);
    expect(face5.height, 140.0);

    await tester.pumpWidget(
      _pureWidgetsHost(
        Center(
          child: ArcadePenguinAvatar(
            loadout: ArcadeAvatarLoadout.standard.copyWith(
              headId: 2200005,
              wearId: 2100003,
              expressionIndex: 4,
            ),
            atlas: offlineAtlas,
            catalog: offlineCatalog,
            width: 180,
            height: 200,
            showPedestal: true,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.byType(ArcadePenguinAvatar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ArcadePlayerHeaderBar renders cleanly without MaterialApp and triggers UserBox', (tester) async {
    bool openedUserBox = false;
    final loadout = const ArcadeLoadoutSelection(
      characterId: 0,
      characterName: 'CHUNI PENGUIN',
      namePlateId: 1,
      trophyId: 10,
      trophyName: 'RAINBOW MASTER',
      trophyRareType: 4,
      playerLevel: 25,
    );

    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _pureWidgetsHost(
        Align(
          alignment: Alignment.topCenter,
          child: ArcadePlayerHeaderBar(
            profile: _sampleProfile(rating: 17.15),
            loadout: loadout,
            screenKind: ArcadeHeaderScreenKind.musicSelect,
            currentTrack: 2,
            maxTracks: 3,
            remainingSeconds: 8,
            onOpenUserBox: () => openedUserBox = true,
            atlas: offlineAtlas,
            catalog: offlineCatalog,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('X-VERSE PLAYER'), findsAtLeastNWidgets(1));
    expect(find.text('RAINBOW MASTER'), findsAtLeastNWidgets(1));
    expect(find.text('USER BOX'), findsOneWidget);
    expect(find.byType(ArcadePenguinAvatar), findsNothing);
    expect(tester.takeException(), isNull);

    // USER BOX button must sit cleanly anchored near the right edge with no penguin gap.
    final headerRect = tester.getRect(find.byType(ArcadePlayerHeaderBar));
    final userBoxRect =
        tester.getRect(find.byKey(const Key('header_userbox_button')));
    expect(
      headerRect.right - userBoxRect.right,
      lessThanOrEqualTo(36.0),
      reason: 'USER BOX should anchor cleanly to the right edge of HeaderBar',
    );

    await tester.tap(find.text('USER BOX'));
    await tester.pump();
    expect(openedUserBox, isTrue);

    // Verify Free Play infinity symbol mode renders cleanly too.
    await tester.pumpWidget(
      _pureWidgetsHost(
        Align(
          alignment: Alignment.topCenter,
          child: ArcadePlayerHeaderBar(
            profile: _sampleProfile(rating: 15.80),
            loadout: loadout,
            screenKind: ArcadeHeaderScreenKind.result,
            isFreePlayInfinite: true,
            atlas: offlineAtlas,
            catalog: offlineCatalog,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('∞'), findsAtLeastNWidgets(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('ArcadeUserBoxOverlay switches all 4 tabs, equips A000 items, and adjusts mechanical options', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var currentSettings = const GameplaySettings(
      noteSpeed: 7.5,
      trackCoverRatio: 0.10,
      mirrorChart: false,
      autoPlay: false,
      showFastLate: true,
      airInputMode: AirInputMode.sliderSwipeUp,
      bgmVolume: 0.85,
      sfxVolume: 0.90,
    );
    var currentProfile = _sampleProfile(rating: 16.50);
    var currentLoadout = const ArcadeLoadoutSelection();
    bool started = false;
    bool closed = false;
    final playedSfx = <SfxKind>[];

    final mockChars = <ArcadeCharacterPortraitEntry>[
      const ArcadeCharacterPortraitEntry(
        id: 0,
        folderName: 'ddsImage000000',
        name: 'CHUNI PENGUIN',
        fullDdsRelPath: 'mock/char_0_00.dds',
        iconDdsRelPath: 'mock/char_0_02.dds',
      ),
      const ArcadeCharacterPortraitEntry(
        id: 20,
        folderName: 'ddsImage000020',
        name: 'AURORA WING',
        fullDdsRelPath: 'mock/char_20_00.dds',
        iconDdsRelPath: 'mock/char_20_02.dds',
      ),
    ];

    final mockPlates = List<ArcadeNamePlateEntry>.generate(
      14,
      (i) => ArcadeNamePlateEntry(
        id: i + 1,
        folderName: 'namePlate${i + 1}',
        name: 'PLATE ${i + 1}',
        ddsRelPath: 'mock/np_${i + 1}.dds',
      ),
    );

    final mockTrophies = const <ArcadeTrophyEntry>[
      ArcadeTrophyEntry(
        id: 0,
        folderName: 'trophy000000',
        name: 'NEW COMER',
        rareType: 0,
      ),
      ArcadeTrophyEntry(
        id: 77,
        folderName: 'trophy000077',
        name: 'X-VERSE LEGEND',
        rareType: 5,
      ),
    ];

    final mockAccessories = const <ArcadeAvatarAccessoryEntry>[
      ArcadeAvatarAccessoryEntry(
        id: 1100001,
        folderName: 'avatarAccessory01100001',
        name: 'DEFAULT WEAR',
        categoryId: 1,
        iconDdsRelPath: 'mock/w1.dds',
        textureDdsRelPath: 'mock/wt1.dds',
      ),
      ArcadeAvatarAccessoryEntry(
        id: 2200099,
        folderName: 'avatarAccessory02200099',
        name: 'CYBER CROWN',
        categoryId: 2,
        iconDdsRelPath: 'mock/h99.dds',
        textureDdsRelPath: 'mock/ht99.dds',
      ),
    ];

    final mockStages = const <ArcadeStageEntry>[
      ArcadeStageEntry(
        id: 11,
        folderName: 'stage000011',
        name: 'CHUNITHM VERSE',
        imageDdsRelPath: 'mock/stg_11.dds',
      ),
      ArcadeStageEntry(
        id: 500,
        folderName: 'stage000500',
        name: 'NEON ARENA',
        imageDdsRelPath: 'mock/stg_500.dds',
      ),
    ];

    final mockFrames = const <ArcadeFrameEntry>[
      ArcadeFrameEntry(
        id: 4,
        folderName: 'frame00000004',
        name: 'VERSE',
        imageDdsRelPath: 'mock/fr_4.dds',
      ),
      ArcadeFrameEntry(
        id: 5,
        folderName: 'frame00000005',
        name: 'GOLD CROWN',
        imageDdsRelPath: 'mock/fr_5.dds',
      ),
    ];

    await tester.pumpWidget(
      _pureWidgetsHost(
        ArcadeUserBoxOverlay(
          settings: currentSettings,
          profile: currentProfile,
          loadout: currentLoadout,
          atlas: offlineAtlas,
          catalog: offlineCatalog,
          autoScanCatalog: false,
          animate: false,
          charactersOverride: mockChars,
          namePlatesOverride: mockPlates,
          trophiesOverride: mockTrophies,
          avatarAccessoriesOverride: mockAccessories,
          stagesOverride: mockStages,
          framesOverride: mockFrames,
          onSettingsChanged: (s) => currentSettings = s,
          onProfileChanged: (p) => currentProfile = p,
          onLoadoutChanged: (l) => currentLoadout = l,
          onPlaySfx: playedSfx.add,
          onStartPlay: () => started = true,
          onClose: () => closed = true,
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(ArcadePenguinAvatar), findsNothing);
    expect(tester.takeException(), isNull);

    // 1. CHARACTER tab: select AURORA WING
    await tester.tap(find.text('AURORA WING'));
    await tester.pump();
    expect(currentProfile.characterId, 20);
    expect(currentProfile.characterName, 'AURORA WING');
    expect(currentLoadout.characterId, 20);

    // 2. NAMEPLATE tab: paginate to page 2 and select PLATE 12
    await tester.tap(find.text('NAMEPLATE'));
    await tester.pump();
    expect(find.text('PLATE 1'), findsOneWidget);
    await tester.tap(find.text('▶'));
    await tester.pump();
    expect(find.text('PLATE 12'), findsOneWidget);
    await tester.tap(find.text('PLATE 12'));
    await tester.pump();
    expect(currentLoadout.namePlateId, 12);

    // 3. TROPHY tab (Penguin Avatar dresser completely removed): equip X-VERSE LEGEND
    await tester.tap(find.text('TROPHY'));
    await tester.pump();
    expect(find.text('PENGUIN AVATAR'), findsNothing);
    expect(find.byType(ArcadePenguinAvatar), findsNothing);
    await tester.tap(find.text('X-VERSE LEGEND').last);
    await tester.pump();
    expect(currentLoadout.trophyId, 77);
    expect(currentLoadout.trophyName, 'X-VERSE LEGEND');

    // 4. STAGE & OPTIONS tab: select stage, verify HUD FRAME removed, adjust audio volumes & mechanical options
    await tester.tap(find.text('STAGE & OPTIONS'));
    await tester.pump();
    expect(find.textContaining('HUD FRAME'), findsNothing);
    expect(find.text('GOLD CROWN'), findsNothing);
    expect(find.byKey(const Key('userbox_preview_frame')), findsNothing);
    expect(find.text('FRAME '), findsNothing);
    expect(find.byKey(const Key('userbox_preview_stage_badge')), findsOneWidget);
    expect(find.text('PLAY OPTIONS'), findsOneWidget);
    expect(find.text('BGM VOLUME'), findsOneWidget);
    expect(find.text('SFX VOLUME'), findsOneWidget);

    await tester.tap(find.text('NEON ARENA'));
    await tester.pump();
    expect(currentLoadout.stageId, 500);
    expect(
      find.descendant(
        of: find.byKey(const Key('userbox_preview_stage_badge')),
        matching: find.text('NEON ARENA'),
      ),
      findsOneWidget,
    );

    // Adjust BGM Volume (-5% -> 80%, +5% -> 85%)
    await tester.ensureVisible(find.byKey(const Key('userbox_bgm_vol_dec')));
    await tester.tap(find.byKey(const Key('userbox_bgm_vol_dec')));
    await tester.pump();
    expect(currentSettings.bgmVolume, closeTo(0.80, 0.001));
    expect(find.text('80%'), findsOneWidget);

    await tester.tap(find.byKey(const Key('userbox_bgm_vol_inc')));
    await tester.pump();
    expect(currentSettings.bgmVolume, closeTo(0.85, 0.001));

    // Adjust SFX Volume (-5% -> 85%, fires tap preview chime)
    playedSfx.clear();
    await tester.ensureVisible(find.byKey(const Key('userbox_sfx_vol_dec')));
    await tester.tap(find.byKey(const Key('userbox_sfx_vol_dec')));
    await tester.pump();
    expect(currentSettings.sfxVolume, closeTo(0.85, 0.001));
    expect(playedSfx, contains(SfxKind.tap));

    await tester.tap(find.byKey(const Key('userbox_sfx_vol_inc')));
    await tester.pump();
    expect(currentSettings.sfxVolume, closeTo(0.90, 0.001));

    // Increment Note Speed (+0.25 -> 7.75)
    await tester.ensureVisible(find.byKey(const Key('userbox_note_speed_inc')));
    await tester.tap(find.byKey(const Key('userbox_note_speed_inc')));
    await tester.pump();
    expect(currentSettings.noteSpeed, closeTo(7.75, 0.001));

    // Toggle Mirror & AutoPlay
    await tester.ensureVisible(find.text('MIRROR'));
    await tester.tap(find.text('MIRROR'));
    await tester.pump();
    expect(currentSettings.mirrorChart, isTrue);

    await tester.ensureVisible(find.text('AUTOPLAY'));
    await tester.tap(find.text('AUTOPLAY'));
    await tester.pump();
    expect(currentSettings.autoPlay, isTrue);

    // Toggle AutoPlay off, then toggle Auto Air & Windows Exclusive Fullscreen
    await tester.tap(find.text('AUTOPLAY'));
    await tester.pump();
    expect(currentSettings.autoPlay, isFalse);

    await tester.ensureVisible(find.byKey(const Key('userbox_toggle_auto_air')));
    await tester.tap(find.byKey(const Key('userbox_toggle_auto_air')));
    await tester.pump();
    expect(currentSettings.autoAir, isTrue);

    await tester
        .ensureVisible(find.byKey(const Key('userbox_toggle_win_fullscreen')));
    await tester.tap(find.byKey(const Key('userbox_toggle_win_fullscreen')));
    await tester.pump();
    expect(currentSettings.windowsExclusiveFullscreen, isTrue);

    // Switch Air Input Mode to USB HID
    await tester.ensureVisible(find.text('USB HID'));
    await tester.tap(find.text('USB HID'));
    await tester.pump();
    expect(currentSettings.airInputMode, AirInputMode.usbHid);

    // Bottom dock PLAY / START and CLOSE buttons
    await tester.tap(find.text('PLAY / START ▶'));
    await tester.pump();
    expect(started, isTrue);

    await tester.tap(find.text('CLOSE'));
    await tester.pump();
    expect(closed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Header bar and UserBox render with zero overflow on compact 800x600 viewport', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _pureWidgetsHost(
        Column(
          children: <Widget>[
            ArcadePlayerHeaderBar(
              profile: _sampleProfile(rating: 16.20),
              loadout: const ArcadeLoadoutSelection(),
              remainingSeconds: 60,
              atlas: offlineAtlas,
              catalog: offlineCatalog,
              animate: false,
            ),
            Expanded(
              child: ArcadeUserBoxOverlay(
                settings: const GameplaySettings(),
                profile: _sampleProfile(rating: 16.20),
                loadout: const ArcadeLoadoutSelection(),
                atlas: offlineAtlas,
                catalog: offlineCatalog,
                autoScanCatalog: false,
                animate: false,
                onSettingsChanged: (_) {},
              ),
            ),
          ],
        ),
        size: const Size(800, 600),
      ),
    );
    await tester.pump();
    expect(find.byType(ArcadePenguinAvatar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('UserBox AUDIO volume steppers propagate live BGM & SFX volumes to ChuniAudioEngine', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final audioEngine = ChuniAudioEngine(enableHardwareAudio: false);
    addTearDown(audioEngine.dispose);

    var currentSettings = const GameplaySettings(
      bgmVolume: 0.70,
      sfxVolume: 0.60,
    );

    await tester.pumpWidget(
      _pureWidgetsHost(
        ArcadeUserBoxOverlay(
          settings: currentSettings,
          profile: _sampleProfile(),
          initialTab: ArcadeUserBoxTab.stageAndOptions,
          audioEngine: audioEngine,
          atlas: offlineAtlas,
          catalog: offlineCatalog,
          autoScanCatalog: false,
          animate: false,
          onSettingsChanged: (next) => currentSettings = next,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('AUDIO · 音量設定'), findsOneWidget);
    expect(find.text('BGM VOLUME'), findsOneWidget);
    expect(find.text('SFX VOLUME'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('userbox_bgm_vol_inc')));
    await tester.tap(find.byKey(const Key('userbox_bgm_vol_inc')));
    await tester.pump();
    expect(currentSettings.bgmVolume, closeTo(0.75, 0.001));
    expect(audioEngine.bgmVolume, closeTo(0.75, 0.001));

    await tester.ensureVisible(find.byKey(const Key('userbox_sfx_vol_dec')));
    await tester.tap(find.byKey(const Key('userbox_sfx_vol_dec')));
    await tester.pump();
    expect(currentSettings.sfxVolume, closeTo(0.55, 0.001));
    expect(audioEngine.sfxVolume, closeTo(0.55, 0.001));
    expect(audioEngine.lastTriggeredSfx, SfxKind.tap);
    expect(tester.takeException(), isNull);
  });

  test('ArcadeCharacterNameResolver resolves raw charaXXXX_YY IDs cleanly', () {
    expect(ArcadeCharacterNameResolver.isRawCharacterId('chara0001_00'), isTrue);
    expect(ArcadeCharacterNameResolver.isRawCharacterId('ddsImage000010'), isTrue);
    expect(ArcadeCharacterNameResolver.isRawCharacterId('CHUNI PENGUIN'), isFalse);

    // Offline fallback never leaks raw `chara0001_00`
    final offlineName = ArcadeCharacterNameResolver.resolveDisplayName(
      characterId: 10,
      rawName: 'chara0001_00',
      mateRoot: '',
    );
    expect(offlineName.startsWith('chara0001'), isFalse);
    expect(offlineName, isNotEmpty);

    // Live A000/chara check when E:/Game/mate is present
    if (Directory('E:/Game/mate/data/A000/chara/chara000010').existsSync()) {
      final liveName = ArcadeCharacterNameResolver.resolveDisplayName(
        characterId: 10,
        rawName: 'chara0001_00',
        mateRoot: 'E:/Game/mate',
      );
      expect(liveName, 'シズマ・クロサキ');
    }
  });

  testWidgets('ArcadeUserBoxOverlay never displays stage099999 placeholder as default stage', (tester) async {
    expect(ArcadeLoadoutSelection.defaultStageId, 11);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _pureWidgetsHost(
        ArcadeUserBoxOverlay(
          settings: const GameplaySettings(),
          profile: _sampleProfile(),
          // Even if caller passes legacy 99999, preview resolves to real stage 11!
          loadout: const ArcadeLoadoutSelection(stageId: 99999),
          atlas: offlineAtlas,
          catalog: offlineCatalog,
          autoScanCatalog: false,
          animate: false,
          stagesOverride: const <ArcadeStageEntry>[
            ArcadeStageEntry(
              id: 99999,
              folderName: 'stage099999',
              name: '設定なし',
              imageDdsRelPath: 'mock/stage_99999.dds',
            ),
            ArcadeStageEntry(
              id: 11,
              folderName: 'stage000011',
              name: 'CHUNITHM VERSE',
              imageDdsRelPath: 'mock/stage_00011.dds',
            ),
          ],
          onSettingsChanged: (_) {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text('CHUNITHM VERSE'), findsOneWidget);
    expect(find.text('設定なし'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Round 3 polish: center header title displays MUSIC SELECT / RESULT and NP #1 has styled artwork', (tester) async {
    expect(ArcadeHeaderScreenKind.userBox.titlePlateCrop?.x, 716.0);
    expect(ArcadeHeaderScreenKind.userBox.titlePlateCrop?.y, 204.0);
    expect(ArcadeHeaderScreenKind.courseSelect.titlePlateCrop?.y, 306.0);

    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _pureWidgetsHost(
        Column(
          children: <Widget>[
            ArcadePlayerHeaderBar(
              profile: _sampleProfile(),
              screenKind: ArcadeHeaderScreenKind.musicSelect,
              atlas: offlineAtlas,
              catalog: offlineCatalog,
              animate: false,
            ),
            ArcadePlayerHeaderBar(
              profile: _sampleProfile(),
              screenKind: ArcadeHeaderScreenKind.result,
              atlas: offlineAtlas,
              catalog: offlineCatalog,
              animate: false,
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(find.text('MUSIC SELECT'), findsAtLeastNWidgets(1));
    expect(find.text('RESULT'), findsAtLeastNWidgets(1));
    expect(tester.takeException(), isNull);

    // Verify NP #1 displays styled CHUNITHM X-VERSE STANDARD EDITION plate
    await tester.pumpWidget(
      _pureWidgetsHost(
        ArcadeUserBoxOverlay(
          settings: const GameplaySettings(),
          profile: _sampleProfile(),
          initialTab: ArcadeUserBoxTab.nameplate,
          atlas: offlineAtlas,
          catalog: offlineCatalog,
          autoScanCatalog: false,
          animate: false,
          onSettingsChanged: (_) {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text('STANDARD EDITION'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('STAGE & PLAY OPTIONS tab adjusts slider/highway layout sizes, syncs 1:1, and rejects DUMMY stages', (tester) async {
    // Legacy DUMMY stage IDs (stage000001, stage000010, stage099999) auto-upgrade to verified real stage 11.
    expect(
      ArcadeLoadoutSelection.fromJson(const <String, dynamic>{'stageId': 1}).stageId,
      11,
    );
    expect(
      ArcadeLoadoutSelection.fromJson(const <String, dynamic>{'stageId': 10}).stageId,
      11,
    );
    expect(
      ArcadeLoadoutSelection.fromJson(const <String, dynamic>{'stageId': 99999}).stageId,
      11,
    );
    expect(
      ArcadeLoadoutSelection.fromJson(const <String, dynamic>{'stageId': 24201}).stageId,
      24201,
    );

    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var currentSettings = const GameplaySettings(hiddenTouchpadMode: false);

    await tester.pumpWidget(
      _pureWidgetsHost(
        ArcadeUserBoxOverlay(
          settings: currentSettings,
          profile: _sampleProfile(),
          initialTab: ArcadeUserBoxTab.stageAndOptions,
          atlas: offlineAtlas,
          catalog: offlineCatalog,
          autoScanCatalog: false,
          animate: false,
          onSettingsChanged: (s) => currentSettings = s,
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Ensure all 4 layout steppers + SYNC 1:1 button are present and scrollable cleanly
    await tester.ensureVisible(find.byKey(const Key('userbox_slider_height_inc')));
    await tester.tap(find.byKey(const Key('userbox_slider_height_inc')));
    await tester.pump();
    expect(currentSettings.sliderHeightRatio, closeTo(0.30, 0.001));

    await tester.ensureVisible(find.byKey(const Key('userbox_slider_width_dec')));
    await tester.tap(find.byKey(const Key('userbox_slider_width_dec')));
    await tester.pump();
    expect(currentSettings.sliderWidthRatio, closeTo(0.95, 0.001));

    await tester.ensureVisible(find.byKey(const Key('userbox_highway_width_dec')));
    await tester.tap(find.byKey(const Key('userbox_highway_width_dec')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('userbox_highway_width_dec')));
    await tester.pump();
    expect(currentSettings.highwayWidthRatio, closeTo(0.90, 0.001));

    // Tap SYNC 1:1 -> highwayWidthRatio matches sliderWidthRatio (0.95)!
    await tester.ensureVisible(find.byKey(const Key('userbox_btn_sync_track_slider')));
    await tester.tap(find.byKey(const Key('userbox_btn_sync_track_slider')));
    await tester.pump();
    expect(currentSettings.highwayWidthRatio, closeTo(0.95, 0.001));

    await tester.ensureVisible(find.byKey(const Key('userbox_highway_height_inc')));
    await tester.tap(find.byKey(const Key('userbox_highway_height_inc')));
    await tester.pump();
    expect(currentSettings.highwayHeightRatio, closeTo(1.05, 0.001));

    // Authentic CHUNITHM Judge Display selectors (判定位置 / 判定表示 / FAST-LATE / 轨道信息 / 实时判定统计)
    await tester.ensureVisible(find.byKey(const Key('userbox_judge_pos_top')));
    await tester.tap(find.byKey(const Key('userbox_judge_pos_top')));
    await tester.pump();
    expect(currentSettings.judgePosition, JudgePosition.top);

    await tester.ensureVisible(find.byKey(const Key('userbox_judge_pos_bottom')));
    await tester.tap(find.byKey(const Key('userbox_judge_pos_bottom')));
    await tester.pump();
    expect(currentSettings.judgePosition, JudgePosition.bottom);

    await tester.ensureVisible(
      find.byKey(const Key('userbox_judge_disp_justiceAndBelow')),
    );
    await tester.tap(
      find.byKey(const Key('userbox_judge_disp_justiceAndBelow')),
    );
    await tester.pump();
    expect(
      currentSettings.judgeDisplayMode,
      JudgeDisplayMode.justiceAndBelow,
    );

    await tester.ensureVisible(find.byKey(const Key('userbox_fastlate_all')));
    await tester.tap(find.byKey(const Key('userbox_fastlate_all')));
    await tester.pump();
    expect(currentSettings.fastLateDisplayMode, FastLateDisplayMode.all);
    expect(currentSettings.showFastLate, isTrue);

    await tester.ensureVisible(
      find.byKey(const Key('userbox_field_info_judgeCount')),
    );
    await tester.tap(find.byKey(const Key('userbox_field_info_judgeCount')));
    await tester.pump();
    expect(
      currentSettings.fieldInfoDisplayMode,
      FieldInfoDisplayMode.judgeCount,
    );

    await tester.ensureVisible(
      find.byKey(const Key('userbox_toggle_judge_stats_hud')),
    );
    await tester.tap(find.byKey(const Key('userbox_toggle_judge_stats_hud')));
    await tester.pump();
    expect(currentSettings.showJudgeStatsHud, isFalse);

    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'UserBox left preview NamePlate (576:228), Stage (960:450) without HUD Frame overlay, and tabs maintain authentic aspect ratios with zero overflow across 1920x1080, 1280x720, and 800x600',
      (tester) async {
    const viewports = <Size>[
      Size(1920, 1080),
      Size(1280, 720),
      Size(800, 600),
    ];

    addTearDown(() => tester.binding.setSurfaceSize(null));

    for (final vp in viewports) {
      await tester.binding.setSurfaceSize(vp);

      for (final tab in ArcadeUserBoxTab.values) {
        await tester.pumpWidget(
          _pureWidgetsHost(
            ArcadeUserBoxOverlay(
              settings: const GameplaySettings(),
              profile: _sampleProfile(rating: 16.50),
              loadout: const ArcadeLoadoutSelection(),
              initialTab: tab,
              atlas: offlineAtlas,
              catalog: offlineCatalog,
              autoScanCatalog: false,
              animate: false,
              onSettingsChanged: (_) {},
            ),
            size: vp,
          ),
        );
        await tester.pump();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Zero overflow expected at ${vp.width}x${vp.height} on $tab',
        );

        // 0. Zero Penguin Paper-Doll in UserBox and zero `...` tab title truncation
        expect(find.byType(ArcadePenguinAvatar), findsNothing);
        for (final t in ArcadeUserBoxTab.values) {
          final tabTextFinder = find.descendant(
            of: find.byKey(Key('userbox_tab_${t.name}')),
            matching: find.text(t.title),
          );
          expect(tabTextFinder, findsOneWidget);
          final textWidget = tester.widget<Text>(tabTextFinder);
          expect(
            textWidget.overflow,
            isNot(TextOverflow.ellipsis),
            reason:
                'Tab "${t.title}" must never truncate with ellipsis at ${vp.width}x${vp.height}',
          );
        }

        // 1. Live NamePlate preview must preserve authentic 576:228 (~2.526:1) ratio
        final npFinder = find.byKey(const Key('userbox_preview_nameplate'));
        expect(npFinder, findsOneWidget);
        final npSize = tester.getSize(npFinder);
        final npRatio = npSize.width / npSize.height;
        expect(
          npRatio,
          inInclusiveRange(2.2, 2.8),
          reason:
              'NamePlate aspect ratio at ${vp.width}x${vp.height} was $npRatio ($npSize)',
        );
        expect(
          npRatio,
          closeTo(ArcadeNamePlateCard.canonicalAspectRatio, 0.05),
        );

        // 2. Live Stage preview must preserve authentic 960:450 (~2.133:1) ratio
        final stageFinder = find.byKey(const Key('userbox_preview_stage'));
        expect(stageFinder, findsOneWidget);
        final stageSize = tester.getSize(stageFinder);
        final stageRatio = stageSize.width / stageSize.height;
        expect(
          stageRatio,
          inInclusiveRange(1.95, 2.30),
          reason:
              'Stage preview ratio at ${vp.width}x${vp.height} was $stageRatio ($stageSize)',
        );

        // 3. HUD Frame overlay & FRAME label bar must be completely removed; single STAGE badge stays
        expect(find.byKey(const Key('userbox_preview_frame')), findsNothing);
        expect(find.text('FRAME '), findsNothing);
        expect(find.textContaining('HUD FRAME'), findsNothing);
        expect(
          find.byKey(const Key('userbox_preview_stage_badge')),
          findsOneWidget,
        );

        // 4. Bottom dock must remain crisp and un-squished
        final dockSize =
            tester.getSize(find.byKey(const Key('userbox_bottom_dock')));
        expect(dockSize.height, greaterThanOrEqualTo(40.0));
      }
    }

    // 5. ArcadePlayerHeaderBar maintains 576:228 NamePlate & zero penguin across all viewports
    for (final vp in viewports) {
      await tester.binding.setSurfaceSize(vp);
      await tester.pumpWidget(
        _pureWidgetsHost(
          Align(
            alignment: Alignment.topCenter,
            child: ArcadePlayerHeaderBar(
              profile: _sampleProfile(rating: 16.50),
              loadout: const ArcadeLoadoutSelection(),
              atlas: offlineAtlas,
              catalog: offlineCatalog,
              animate: false,
            ),
          ),
          size: vp,
        ),
      );
      await tester.pump();
      expect(find.byType(ArcadePenguinAvatar), findsNothing);
      final headerNpSize = tester.getSize(find.byType(ArcadeNamePlateCard));
      expect(
        headerNpSize.width / headerNpSize.height,
        inInclusiveRange(2.2, 2.8),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('UserBox STAGE & OPTIONS toggles TOUCHPAD MODE between DECK and HIDDEN and reveals 5 hidden touchpad controls', (tester) async {
    GameplaySettings currentSettings = const GameplaySettings();

    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _pureWidgetsHost(
        StatefulBuilder(
          builder: (context, setState) => ArcadeUserBoxOverlay(
            settings: currentSettings,
            profile: _sampleProfile(rating: 16.20),
            loadout: const ArcadeLoadoutSelection(),
            initialTab: ArcadeUserBoxTab.stageAndOptions,
            atlas: offlineAtlas,
            catalog: offlineCatalog,
            autoScanCatalog: false,
            animate: false,
            onSettingsChanged: (s) => setState(() => currentSettings = s),
          ),
        ),
      ),
    );
    await tester.pump();

    // Hidden immersive mode active by default: 5 hidden controls shown, classic slider steppers hidden.
    expect(currentSettings.hiddenTouchpadMode, isTrue);
    expect(find.byKey(const Key('userbox_stepper_slider_height')), findsNothing);
    expect(find.byKey(const Key('userbox_stepper_slider_width')), findsNothing);
    expect(find.byKey(const Key('userbox_stepper_hidden_judge_line')), findsOneWidget);
    expect(find.byKey(const Key('userbox_stepper_hidden_touch_height')), findsOneWidget);
    expect(find.byKey(const Key('userbox_stepper_hidden_touch_width')), findsOneWidget);
    expect(find.byKey(const Key('userbox_stepper_hidden_touch_bottom')), findsOneWidget);
    expect(find.byKey(const Key('userbox_toggle_hidden_touch_guide')), findsOneWidget);

    // Adjust all 5 hidden touchpad parameters & verify settings mutation
    await tester.ensureVisible(find.byKey(const Key('userbox_hidden_judge_line_inc')));
    await tester.tap(find.byKey(const Key('userbox_hidden_judge_line_inc')));
    await tester.pump();
    expect(currentSettings.hiddenTouchpadJudgeLineBottomRatio, closeTo(0.14, 0.001));

    await tester.ensureVisible(find.byKey(const Key('userbox_hidden_touch_height_inc')));
    await tester.tap(find.byKey(const Key('userbox_hidden_touch_height_inc')));
    await tester.pump();
    expect(currentSettings.hiddenTouchpadHeightRatio, closeTo(0.43, 0.001));

    await tester.ensureVisible(find.byKey(const Key('userbox_hidden_touch_width_dec')));
    await tester.tap(find.byKey(const Key('userbox_hidden_touch_width_dec')));
    await tester.pump();
    expect(currentSettings.hiddenTouchpadWidthRatio, closeTo(0.95, 0.001));

    await tester.ensureVisible(find.byKey(const Key('userbox_hidden_touch_bottom_inc')));
    await tester.tap(find.byKey(const Key('userbox_hidden_touch_bottom_inc')));
    await tester.pump();
    expect(currentSettings.hiddenTouchpadBottomOffsetRatio, closeTo(0.02, 0.001));

    await tester.ensureVisible(find.byKey(const Key('userbox_toggle_hidden_touch_guide')));
    await tester.tap(find.byKey(const Key('userbox_toggle_hidden_touch_guide')));
    await tester.pump();
    expect(currentSettings.showHiddenTouchpadGuide, isTrue);

    // Switch to classic DECK mode -> classic slider height/width appear, hidden controls hide.
    await tester.ensureVisible(find.byKey(const Key('userbox_touchpad_mode_deck')));
    await tester.tap(find.byKey(const Key('userbox_touchpad_mode_deck')));
    await tester.pump();
    expect(currentSettings.hiddenTouchpadMode, isFalse);
    expect(find.byKey(const Key('userbox_stepper_slider_height')), findsOneWidget);
    expect(find.byKey(const Key('userbox_stepper_slider_width')), findsOneWidget);
    expect(find.byKey(const Key('userbox_stepper_hidden_judge_line')), findsNothing);

    // Switch back to HIDDEN mode
    await tester.ensureVisible(find.byKey(const Key('userbox_touchpad_mode_hidden')));
    await tester.tap(find.byKey(const Key('userbox_touchpad_mode_hidden')));
    await tester.pump();
    expect(currentSettings.hiddenTouchpadMode, isTrue);
    expect(find.byKey(const Key('userbox_stepper_hidden_judge_line')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('UserBox STAGE & OPTIONS exposes HIGHWAY TILT stepper (0.5° step), 20.5° default & 15.8° arcade presets', (tester) async {
    GameplaySettings currentSettings = const GameplaySettings();

    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _pureWidgetsHost(
        StatefulBuilder(
          builder: (context, setState) => ArcadeUserBoxOverlay(
            settings: currentSettings,
            profile: _sampleProfile(rating: 16.20),
            loadout: const ArcadeLoadoutSelection(),
            initialTab: ArcadeUserBoxTab.stageAndOptions,
            atlas: offlineAtlas,
            catalog: offlineCatalog,
            autoScanCatalog: false,
            animate: false,
            onSettingsChanged: (s) => setState(() => currentSettings = s),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(currentSettings.highwayTiltAngle, closeTo(20.5, 0.001));
    expect(find.byKey(const Key('userbox_stepper_highway_tilt')), findsOneWidget);
    expect(find.text('20.5° 默认'), findsOneWidget);
    expect(find.text('15.8° 街机'), findsOneWidget);

    // Step +0.5° -> 21.0°
    await tester.ensureVisible(find.byKey(const Key('userbox_highway_tilt_inc')));
    await tester.tap(find.byKey(const Key('userbox_highway_tilt_inc')));
    await tester.pump();
    expect(currentSettings.highwayTiltAngle, closeTo(21.0, 0.001));

    // Step -0.5° -> 20.5°
    await tester.ensureVisible(find.byKey(const Key('userbox_highway_tilt_dec')));
    await tester.tap(find.byKey(const Key('userbox_highway_tilt_dec')));
    await tester.pump();
    expect(currentSettings.highwayTiltAngle, closeTo(20.5, 0.001));

    // Quick preset 26.0° steep -> 15.8° arcade -> one-tap reset to 20.5° default
    await tester.ensureVisible(find.byKey(const Key('userbox_highway_tilt_preset_steep')));
    await tester.tap(find.byKey(const Key('userbox_highway_tilt_preset_steep')));
    await tester.pump();
    expect(currentSettings.highwayTiltAngle, closeTo(26.0, 0.001));

    await tester.ensureVisible(find.byKey(const Key('userbox_highway_tilt_reset_arcade')));
    await tester.tap(find.byKey(const Key('userbox_highway_tilt_reset_arcade')));
    await tester.pump();
    expect(currentSettings.highwayTiltAngle, closeTo(15.8, 0.001));

    await tester.ensureVisible(find.byKey(const Key('userbox_highway_tilt_reset_default')));
    await tester.tap(find.byKey(const Key('userbox_highway_tilt_reset_default')));
    await tester.pump();
    expect(currentSettings.highwayTiltAngle, closeTo(20.5, 0.001));
    expect(tester.takeException(), isNull);
  });
}
