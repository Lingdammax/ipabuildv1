#!/usr/bin/env python3
"""Build a compact, verified 6-song authentic starter .chupack for Android APK embedding.

Reads `E:/ChuniPort/RELEASE/ChuniMate-Authentic-40Songs.chupack` (and read-only
authentic gameplay assets from `E:/Game/mate/data/` without ever modifying `E:/Game/mate/`:
official VERSE stage `stage000011`, 3D deck floor/rails `nf_99999.afb`, core gameplay
judge/border/FX `.afb` containers in `data/acroarts/`, and fast-bucket 3D note/track
`.svo` capsules in `data/svo/`), prunes ALL yellow `DUMMY` placeholder stages
(MD5 `898f43ead6229dd2aecd9637d9c94851`), trims 34 songs and unused cabinet-only
surfboard textures/cosmetics to keep the archive compact (~56 MB compressed, <= 65 MB),
regenerates `pack_manifest.json` with exact SHA-256 checksums, byte sizes,
`music_count: 6`, and `asset_counts`, and verifies the resulting archive with
`chuni-packer.exe verify`.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Set, Tuple

DEFAULT_SOURCE_PACK = Path(r"E:/ChuniPort/RELEASE/ChuniMate-Authentic-40Songs.chupack")
DEFAULT_OUTPUT_PACK = Path(r"E:/ChuniPort/RELEASE/ChuniMate-Starter-6Songs.chupack")
DEFAULT_PACKER_EXE = Path(r"E:/ChuniPort/RELEASE/chuni-packer.exe")
DEFAULT_MATE_A000_DIR = Path(r"E:/Game/mate/data/A000")
DEFAULT_AUDIO_KIT_DIR = Path(r"E:/ChuniPort/dist/extracted_audio_kit")

MAX_ALLOWED_BYTES = 65 * 1024 * 1024  # 65 MB hard ceiling

# Known MD5 of Sega's 960x450 bright-yellow `DUMMY / CHU_UI_Stage` placeholder DDS
# (used by stage000000, stage000001, and 11+ legacy stages). NEVER pack any stage
# whose backdrop DDS matches this digest!
DUMMY_STAGE_DDS_MD5 = "898f43ead6229dd2aecd9637d9c94851"
EXPECTED_STAGE11_MD5_PREFIX = "ff9258f66d"

# 6 iconic, genre-diverse, high-quality playable songs from ChuniMate-Authentic-40Songs.chupack:
# - Covers all 6 major CHUNITHM genres (VARIETY, niconico, 東方Project, ORIGINAL, ゲキマイ, POPS & ANIME)
# - Difficulty spread from BASIC 1.0 to MASTER 15.3 + 3 ULTIMA charts (13.7, 13.7, 15.0)
# - Heavy representation of TAP, ExTAP, HOLD, SLIDE, FLICK, AIR, and AIR-HOLD notes
SELECTED_MUSIC_IDS: Tuple[int, ...] = (
    3,     # B.B.K.K.B.K.K. - nora2r [VARIETY] (BAS 4 / ADV 6 / EXP 10 / MAS 12.5 / ULT 13.7)
    18,    # 千本桜 - 黒うさP [niconico] (BAS 3 / ADV 5 / EXP 8 / MAS 12.6 / ULT 13.7)
    46,    # Bad Apple!! feat.nomico - Masayoshi Minoshima [東方Project] (BAS 1 / ADV 5 / EXP 8 / MAS 11.5)
    258,   # TiamaT:F minor - Team Grimoire [ORIGINAL] (BAS 4 / ADV 9.5 / EXP 13.7 / MAS 15.3)
    333,   # Oshama Scramble! - t+pazolite [ゲキマイ] (BAS 4 / ADV 8 / EXP 11.3 / MAS 14.0 / ULT 15.0)
    2494,  # アイドル - YOASOBI [POPS & ANIME] (BAS 3 / ADV 5 / EXP 9.5 / MAS 12.7)
)

# Compact curated cosmetic subsets (always keeping official defaults used by ArcadeTextureAtlas)
SELECTED_NAMEPLATES: Set[str] = {
    "namePlate00000001",  # ノーマル (defaultNamePlate)
    "namePlate00000030",  # 言ノ葉Project 【01】
    "namePlate00000084",  # スターダストメモリーズ
    "namePlate00000168",  # 天獄と魔縁
}

SELECTED_CHARAS: Set[str] = {
    "chara000000",  # チュウニペンギン -> ddsImage000000 (defaultCharacterPortrait)
    "chara000810",  # 千石 撫子 -> ddsImage000810
    "chara001640",  # 藤白 おとね -> ddsImage001640
    "chara002420",  # 明坂 芹菜／学園MVP編 -> ddsImage002420
}

SELECTED_AVATAR_ACCESSORIES: Set[str] = {
    "avatarAccessory01100001",  # wear (cat 1)
    "avatarAccessory02200010",  # head (cat 2)
    "avatarAccessory02300019",  # face (cat 3)
    "avatarAccessory02500018",  # item (cat 5)
    "avatarAccessory02700001",  # back (cat 7)
}

# Official non-DUMMY VERSE default stage (Stage.xml + CHU_UI_Stage_00011.dds, ~26 KB compressed)
# read-only from E:/Game/mate/data/A000 if not already present in the source pack.
# NOTE: stage000001 is intentionally EXCLUDED (its DDS is Sega's yellow DUMMY placeholder).
OPTIONAL_EXTRA_STAGES: Tuple[Tuple[str, str], ...] = (
    ("stage000011", "CHU_UI_Stage_00011.dds"),  # Official CHUNITHM VERSE default stage (MD5 ff9258f66d...)
)

# Core gameplay Acroarts `.afb` bundles, 3D notes-field deck/rails `nf_99999.afb`, and
# fieldwall DDS read-only from `E:/Game/mate/data/` so standalone Android renders 100%
# authentic Sega judge text, rank border HUD, combo/score digits, hit VFX, and 3D deck.
# Tuple entries are (pack_rel_path, mate_data_rel_path, source_layer).
# NOTE: `nf_99999.afb` is placed at `data/A000/stage/stage099999/nf_99999.afb` (NOT top-level
# `stage/`) so ArcadeTextureAtlas resolves it immediately without ArcadeA000Catalog listing
# `stage099999` as a selectable stage in UserBox!
OPTIONAL_EXTRA_DATA_FILES: Tuple[Tuple[str, str, str], ...] = (
    # 3D Notes-Field deck floor & brushed metallic side rails (~69 KB deflated)
    ("data/A000/stage/stage099999/nf_99999.afb", "A000/stage/stage099999/nf_99999.afb", "A000"),
    # Fallback field wall backdrop (~147 KB deflated)
    (
        "ddsFieldWall/ddsFieldWall0003/CHU_UI_Fieldwall_0003.dds",
        "A000/ddsFieldWall/ddsFieldWall0003/CHU_UI_Fieldwall_0003.dds",
        "A000",
    ),
    # Judge text, AIR-ACTION arched judge text, rank border HUD, combo & score bitmap fonts
    ("data/acroarts/CHU_EF_Tap_text_v10.afb", "acroarts/CHU_EF_Tap_text_v10.afb", "DATA"),
    (
        "data/acroarts/CHU_EF_Tap_textAirAction_v10.afb",
        "acroarts/CHU_EF_Tap_textAirAction_v10.afb",
        "DATA",
    ),
    ("data/acroarts/chu_count_border.afb", "acroarts/chu_count_border.afb", "DATA"),
    ("data/acroarts/chu_count_combo.afb", "acroarts/chu_count_combo.afb", "DATA"),
    ("data/acroarts/chu_count_score.afb", "acroarts/chu_count_score.afb", "DATA"),
    # Core gameplay key-beams, hit bombs, tap/flick/slide/air/extap reactions
    ("data/acroarts/CHU_EF_Tap_KeyBeam_v10.afb", "acroarts/CHU_EF_Tap_KeyBeam_v10.afb", "DATA"),
    (
        "data/acroarts/CHU_EF_AirBounce_KeyBeam_v10.afb",
        "acroarts/CHU_EF_AirBounce_KeyBeam_v10.afb",
        "DATA",
    ),
    ("data/acroarts/CHU_EF_Tap_bomb_v10.afb", "acroarts/CHU_EF_Tap_bomb_v10.afb", "DATA"),
    ("data/acroarts/CHU_EF_Tap_reaction_v10.afb", "acroarts/CHU_EF_Tap_reaction_v10.afb", "DATA"),
    (
        "data/acroarts/CHU_EF_Flick_reaction_v10.afb",
        "acroarts/CHU_EF_Flick_reaction_v10.afb",
        "DATA",
    ),
    ("data/acroarts/CHU_EF_Flick_bomb_v10.afb", "acroarts/CHU_EF_Flick_bomb_v10.afb", "DATA"),
    ("data/acroarts/CHU_EF_Slide_Keep_v10.afb", "acroarts/CHU_EF_Slide_Keep_v10.afb", "DATA"),
    ("data/acroarts/chu_ef_air_bomb_01.afb", "acroarts/chu_ef_air_bomb_01.afb", "DATA"),
    ("data/acroarts/chu_ef_airdown_bomb_01.afb", "acroarts/chu_ef_airdown_bomb_01.afb", "DATA"),
    ("data/acroarts/chu_ef_exnt_nml.afb", "acroarts/chu_ef_exnt_nml.afb", "DATA"),
)


def build_essential_svo_filenames() -> Tuple[str, ...]:
    """Fast-bucket 3D note capsules & track lines loaded by NoteTextureAtlas (~2.4 MB deflated)."""
    names: List[str] = [
        "chu_goalline_v10.svo",
        "chu_barline_white_v10.svo",
        "ntt_ahsdw_04.svo",
        # Notes-field guide lines for all 4 real stages (SkyBlue, Orange, White)
        "chu_notesfield_line_skyblue_04_v10.svo",
        "chu_notesfield_line_skyblue_08_v10.svo",
        "chu_notesfield_line_orange_04_v10.svo",
        "chu_notesfield_line_orange_08_v10.svo",
        "chu_notesfield_line_white_04_v10.svo",
        "chu_notesfield_line_white_08_v10.svo",
    ]
    pot5 = (1, 2, 4, 8, 16)
    pot3 = (2, 4, 8)
    families: Tuple[Tuple[str, Tuple[int, ...]], ...] = (
        ("tap", pot5),
        ("extap", (1, 2, 4, 5, 8, 16)),
        ("hold", pot5),
        ("holdend", pot3),
        ("slide", pot5),
        ("slideend", pot3),
        ("flick", pot5),
        ("ahtap", pot3),
        ("ahact", pot3),
        ("dmg", (2, 4, 5, 8)),
        ("airup", pot3),
        ("airuptilt", pot3),
        ("airdw", pot3),
        ("airdwtilt", pot3),
    )
    for fam, widths in families:
        for w in widths:
            names.append(f"ntt_{fam}_{w:02d}.svo")
    return tuple(names)


REQUIRED_AUDIO_KIT_SFX_OGGS: Tuple[str, ...] = (
    "se_tap",
    "se_extap",
    "se_flick",
    "se_air",
    "se_air_down",
    "se_air_action",
    "se_slide",
    "se_hold",
    "se_click",
    "se_damage",
    "se_scroll",
    "se_cursor",
    "se_diff_change",
    "se_confirm",
    "se_cancel",
    "se_gate_close",
    "se_gate_open",
    "se_start",
    "se_result_fanfare",
    "se_result_rank_up",
)

REQUIRED_AUDIO_KIT_BGM_OGGS: Tuple[str, ...] = (
    "bgm_advertise",
    "bgm_select_loop",
    "bgm_result",
    "bgm_select_loop_nomelody",
)

# Essential SurfRide UI textures referenced by mobile-app Dart code, core-sdk Rust code,
# ui_atlas_manifest.json presets, and extracted_ui_kit manifests.
ESSENTIAL_SURFBOARD_TEXTURES: Set[str] = {
    "CHU_Result_chara_mask_00_v10.dds",
    "CHU_UI_Advertise_00_eff_00.dds",
    "CHU_UI_Advertise_00_v250.dds",
    "CHU_UI_Advertise_Allnetlogo.dds",
    "CHU_UI_Advertise_chunilogo_BG.dds",
    "CHU_UI_Advertise_segalogo.dds",
    "CHU_UI_Common_00_v10.dds",
    "CHU_UI_Common_01_v11.dds",
    "CHU_UI_Common_AvatarBox_00.dds",
    "CHU_UI_Common_Avatar_Position_00.dds",
    "CHU_UI_Common_Avatar_body_00.dds",
    "CHU_UI_Common_Avatar_face_00.dds",
    "CHU_UI_Common_BK_00_Mate.dds",
    "CHU_UI_Common_BK_00_Mate_cloud.dds",
    "CHU_UI_Common_BK_00_verse.dds",
    "CHU_UI_Common_BK_00_x_verse_x.dds",
    "CHU_UI_Common_BK_01_Mate.dds",
    "CHU_UI_Common_BK_01_x_verse_x.dds",
    "CHU_UI_Common_BK_02_Mate_a.dds",
    "CHU_UI_Common_BK_02_sun.dds",
    "CHU_UI_Common_BK_02_x_verse_x.dds",
    "CHU_UI_Common_BK_03_Mate_a.dds",
    "CHU_UI_Common_BK_03_Mate_a_looptext.dds",
    "CHU_UI_Common_BK_cover_00.dds",
    "CHU_UI_Common_Select_genre_00_v10.dds",
    "CHU_UI_Common_Transition_CropMask_01.dds",
    "CHU_UI_Common_rating_00_v13.dds",
    "CHU_UI_Common_select_box_00.dds",
    "CHU_UI_Common_select_box_01.dds",
    "CHU_UI_DMY_AvatarFront.dds",
    "CHU_UI_Entry_00_aime_v11.dds",
    "CHU_UI_Entry_00_v11.dds",
    "CHU_UI_Entry_01_v10.dds",
    "CHU_UI_MateGarden_Transition_00.dds",
    "CHU_UI_Playing_02_v11.dds",
    "CHU_UI_Playing_MatchingPlayerData_00.dds",
    "CHU_UI_Result_00_v16.dds",
    "CHU_UI_Result_01_v16.dds",
    "CHU_UI_Result_05.dds",
    "CHU_UI_Result_Rank_00.dds",
    "CHU_UI_Result_score_00.dds",
    "CHU_UI_Result_score_NUM_00.dds",
    "CHU_UI_Result_score_NUM_01.dds",
    "CHU_UI_Result_score_NUM_01_v250.dds",
    "CHU_UI_Result_score_batch.dds",
    "CHU_UI_Select_musicbox_00.dds",
    "CHU_UI_Select_optionbox_00.dds",
    "CHU_UI_SkillData_00.dds",
    "CHU_UI_Sort_00_v12.dds",
    "CHU_UI_TeamEmblem_00_v14.dds",
    "CHU_UI_Time_00_v10.dds",
    "CHU_UI_Time_title_00_v11.dds",
    "CHU_UI_Transition_v250.dds",
    "CHU_UI_UnlockChallenge_shutter.dds",
    "CHU_UI_Userbox_00_v11.dds",
    "CHU_UI_Userbox_TabBox_00.dds",
    "CHU_UI_effect_04_v16.dds",
    "CHU_UI_playing_00_v11.dds",
    "CHU_UI_select_00.dds",
    "CHU_UI_select_genre_00.dds",
    "CHU_UI_select_genre_badge_00.dds",
    "CHU_UI_select_tag_base_v11.dds",
    "CHU_UI_title_rank_00_v10.dds",
}

FORBIDDEN_EXTENSIONS: Set[str] = {
    ".exe",
    ".dll",
    ".asi",
    ".so",
    ".dylib",
    ".bat",
    ".cmd",
    ".ps1",
    ".sh",
    ".msi",
    ".pdb",
    ".bak",
}

STORED_EXTENSIONS: Set[str] = {
    ".ogg",
    ".png",
    ".jpg",
    ".jpeg",
    ".webp",
    ".mp3",
    ".m4a",
}


def normalize_rel_path(raw: str) -> str:
    rel = raw.replace("\\", "/")
    while "//" in rel:
        rel = rel.replace("//", "/")
    while rel.startswith("./"):
        rel = rel[2:]
    while rel.startswith("/"):
        rel = rel[1:]
    if not rel or "\0" in rel:
        raise ValueError(f"Invalid relative path: {raw!r}")
    parts = rel.split("/")
    if any(p == ".." for p in parts):
        raise ValueError(f"Unsafe zip-slip path detected: {raw!r}")
    return rel


def is_forbidden_path(rel_path: str) -> bool:
    ext = Path(rel_path).suffix.lower()
    return ext in FORBIDDEN_EXTENSIONS


def zip_compression_for(rel_path: str) -> Tuple[int, Optional[int]]:
    ext = Path(rel_path).suffix.lower()
    if ext in STORED_EXTENSIONS:
        return zipfile.ZIP_STORED, None
    return zipfile.ZIP_DEFLATED, 6


def discover_dynamic_surfboard_textures(src_zip: zipfile.ZipFile) -> Set[str]:
    """Also include any surfboard texture stems listed in ui_atlas_manifest.json presets."""
    stems_lower: Set[str] = {Path(name).stem.lower() for name in ESSENTIAL_SURFBOARD_TEXTURES}
    if "ui_atlas_manifest.json" in src_zip.namelist():
        try:
            atlas = json.loads(src_zip.read("ui_atlas_manifest.json").decode("utf-8"))
            for pdata in atlas.get("presets", {}).values():
                for kt in pdata.get("key_textures", []):
                    stems_lower.add(str(kt).lower())
                for sp in pdata.get("sprites", []):
                    stem = sp.get("texture_stem")
                    if stem:
                        stems_lower.add(str(stem).lower())
        except Exception:
            pass
    return stems_lower


def collect_selected_song_dirs_and_cues(
    src_zip: zipfile.ZipFile, selected_ids: Iterable[int]
) -> Tuple[Set[str], Set[str], List[Dict[str, object]]]:
    wanted_ids = set(selected_ids)
    music_dirs: Set[str] = set()
    cue_dirs: Set[str] = set()
    song_summaries: List[Dict[str, object]] = []
    found_ids: Set[int] = set()

    for name in sorted(src_zip.namelist()):
        if not name.startswith("music/") or not name.endswith("/Music.xml"):
            continue
        root = ET.fromstring(src_zip.read(name))
        mid_text = root.findtext("./name/id")
        if mid_text is None:
            continue
        mid = int(mid_text)
        if mid not in wanted_ids:
            continue
        found_ids.add(mid)
        mdir = name.split("/")[1]
        music_dirs.add(mdir)

        cue_id_text = root.findtext("./cueFileName/id")
        cue_id = int(cue_id_text) if cue_id_text is not None else mid
        cue_dir = f"cueFile{cue_id:06d}"
        cue_dirs.add(cue_dir)

        title = root.findtext("./name/str") or f"Music {mid}"
        artist = root.findtext("./artistName/str") or ""
        genre = root.findtext("./genreNames/list/StringID/str") or ""
        charts = []
        for f in root.findall("./fumens/MusicFumenData"):
            if f.findtext("enable") == "true" and f.findtext("./file/path"):
                tstr = f.findtext("./type/str") or "?"
                lv = f.findtext("level") or "0"
                lvdec = f.findtext("levelDecimal") or "0"
                charts.append(f"{tstr} {lv}.{lvdec}")
        song_summaries.append(
            {
                "music_id": mid,
                "cue_id": cue_id,
                "title": title,
                "artist": artist,
                "genre": genre,
                "charts": charts,
            }
        )

    missing = sorted(wanted_ids - found_ids)
    if missing:
        raise RuntimeError(f"Requested music IDs not found in source pack: {missing}")

    return music_dirs, cue_dirs, song_summaries


def collect_matching_dds_images(src_zip: zipfile.ZipFile, chara_dirs: Set[str]) -> Set[str]:
    dds_image_dirs: Set[str] = set()
    for cdir in sorted(chara_dirs):
        xml_path = f"chara/{cdir}/Chara.xml"
        if xml_path not in src_zip.namelist():
            raise RuntimeError(f"Missing {xml_path} in source pack")
        root = ET.fromstring(src_zip.read(xml_path))
        img_id_text = root.findtext("./defaultImages/id")
        if img_id_text is None:
            raise RuntimeError(f"Missing defaultImages/id in {xml_path}")
        img_id = int(img_id_text)
        dds_image_dirs.add(f"ddsImage{img_id:06d}")
    return dds_image_dirs


def collect_dummy_stage_dirs(src_zip: zipfile.ZipFile) -> Set[str]:
    """Identify every `stage/<dir>` whose backdrop DDS matches Sega's yellow DUMMY MD5."""
    dummy_dirs: Set[str] = {"stage000000", "stage000001", "stage099999"}
    for name in src_zip.namelist():
        rel = normalize_rel_path(name)
        parts = rel.split("/")
        if len(parts) >= 3 and parts[0] == "stage" and parts[-1].lower().endswith(".dds"):
            md5 = hashlib.md5(src_zip.read(name)).hexdigest()
            if md5 == DUMMY_STAGE_DDS_MD5:
                dummy_dirs.add(parts[1])
    return dummy_dirs


def should_keep_entry(
    rel_path: str,
    music_dirs: Set[str],
    cue_dirs: Set[str],
    dds_image_dirs: Set[str],
    surfboard_texture_stems_lower: Set[str],
    dummy_stage_dirs: Set[str],
) -> bool:
    if rel_path == "pack_manifest.json":
        return False  # Regenerated cleanly with updated hashes & counts

    parts = rel_path.split("/")
    top = parts[0]

    # Root metadata & manifests
    if len(parts) == 1:
        return top in {"data.conf", "chusan_trans.txt", "ui_atlas_manifest.json"}

    # Selected songs & audio cues
    if top == "music":
        return len(parts) >= 2 and parts[1] in music_dirs
    if top == "cueFile":
        return len(parts) >= 2 and parts[1] in cue_dirs

    # Authentic shared UI, notes, VFX, and SFX kits
    if top in {"extracted_ui_kit", "extracted_audio_kit", "dds", "uvc", "releaseTag"}:
        return True

    # SurfRide UI: keep all SRD/layout/manifest files + essential textures
    if top == "surfboard":
        if len(parts) >= 2 and parts[1] == "texture":
            fname = parts[-1]
            return (
                fname in ESSENTIAL_SURFBOARD_TEXTURES
                or Path(fname).stem.lower() in surfboard_texture_stems_lower
            )
        return True

    # Cosmetics: keep all frames, keep ONLY verified non-DUMMY stages, plus curated cosmetics
    if top == "frame":
        return True
    if top == "stage":
        return len(parts) >= 2 and parts[1] not in dummy_stage_dirs
    if top == "namePlate":
        return len(parts) >= 2 and parts[1] in SELECTED_NAMEPLATES
    if top == "chara":
        return len(parts) >= 2 and parts[1] in SELECTED_CHARAS
    if top == "ddsImage":
        return len(parts) >= 2 and parts[1] in dds_image_dirs
    if top == "avatarAccessory":
        return len(parts) >= 2 and parts[1] in SELECTED_AVATAR_ACCESSORIES

    return False


def compute_asset_counts(file_paths: Iterable[str]) -> Dict[str, int]:
    paths = list(file_paths)
    songs = sum(1 for p in paths if p.startswith("music/") and p.endswith("/Music.xml"))
    cue_files = sum(1 for p in paths if p.startswith("cueFile/") and p.endswith("/CueFile.xml"))
    preview_oggs = sum(
        1 for p in paths if p.startswith("cueFile/") and p.lower().endswith("_preview.ogg")
    )
    main_oggs = sum(
        1
        for p in paths
        if p.startswith("cueFile/")
        and p.lower().endswith(".ogg")
        and not p.lower().endswith("_preview.ogg")
    )
    surfboard_textures = sum(
        1 for p in paths if p.startswith("surfboard/texture/") and p.lower().endswith(".dds")
    )
    surfboard_srd_files = sum(
        1 for p in paths if p.startswith("surfboard/") and p.lower().endswith(".srd")
    )
    ui_kit_files = sum(1 for p in paths if p.startswith("extracted_ui_kit/"))
    dds_files = sum(1 for p in paths if p.startswith("dds/"))
    uvc_files = sum(1 for p in paths if p.startswith("uvc/"))
    audio_kit_files = sum(1 for p in paths if p.startswith("extracted_audio_kit/"))
    frames = sum(1 for p in paths if p.startswith("frame/") and p.endswith("/Frame.xml"))
    nameplates = sum(
        1 for p in paths if p.startswith("namePlate/") and p.endswith("/NamePlate.xml")
    )
    characters = sum(1 for p in paths if p.startswith("chara/") and p.endswith("/Chara.xml"))
    dds_images = sum(
        1 for p in paths if p.startswith("ddsImage/") and p.endswith("/DDSImage.xml")
    )
    avatar_accessories = sum(
        1
        for p in paths
        if p.startswith("avatarAccessory/") and p.endswith("/AvatarAccessory.xml")
    )
    stages = sum(1 for p in paths if p.startswith("stage/") and p.endswith("/Stage.xml"))
    release_tags = sum(
        1 for p in paths if p.startswith("releaseTag/") and p.endswith("/ReleaseTag.xml")
    )
    acroarts_afb_files = sum(
        1 for p in paths if p.startswith("data/acroarts/") and p.lower().endswith(".afb")
    )
    svo_files = sum(
        1 for p in paths if p.startswith("data/svo/") and p.lower().endswith(".svo")
    )

    return {
        "songs": songs,
        "cue_files": cue_files,
        "transcoded_ogg_count": main_oggs,
        "cached_ogg_hits": main_oggs,
        "preview_ogg_count": preview_oggs,
        "raw_awb_omitted_count": main_oggs * 2,
        "surfboard_textures": surfboard_textures,
        "surfboard_srd_files": surfboard_srd_files,
        "ui_kit_files": ui_kit_files,
        "dds_files": dds_files,
        "uvc_files": uvc_files,
        "audio_kit_files": audio_kit_files,
        "acroarts_afb_files": acroarts_afb_files,
        "svo_files": svo_files,
        "frames": frames,
        "nameplates": nameplates,
        "characters": characters,
        "dds_images": dds_images,
        "avatar_accessories": avatar_accessories,
        "stages": stages,
        "release_tags": release_tags,
    }


def build_starter_pack(
    source_pack: Path,
    output_pack: Path,
    mate_a000_dir: Optional[Path] = DEFAULT_MATE_A000_DIR,
    audio_kit_dir: Optional[Path] = DEFAULT_AUDIO_KIT_DIR,
    packer_exe: Optional[Path] = DEFAULT_PACKER_EXE,
    run_verify: bool = True,
) -> Dict[str, object]:
    if not source_pack.is_file():
        raise FileNotFoundError(f"Source pack not found: {source_pack}")

    output_pack.parent.mkdir(parents=True, exist_ok=True)
    tmp_output = output_pack.with_suffix(output_pack.suffix + f".tmp.{os.getpid()}")

    with zipfile.ZipFile(source_pack, "r") as src_zip:
        src_manifest = json.loads(src_zip.read("pack_manifest.json").decode("utf-8"))
        src_files_meta: Dict[str, Dict[str, object]] = src_manifest.get("files", {})

        music_dirs, cue_dirs, song_summaries = collect_selected_song_dirs_and_cues(
            src_zip, SELECTED_MUSIC_IDS
        )
        dds_image_dirs = collect_matching_dds_images(src_zip, SELECTED_CHARAS)
        surfboard_stems_lower = discover_dynamic_surfboard_textures(src_zip)
        dummy_stage_dirs = collect_dummy_stage_dirs(src_zip)

        # Collect payload bytes keyed by normalized rel_path -> (bytes, source_layer)
        staged: Dict[str, Tuple[bytes, str]] = {}

        for info in src_zip.infolist():
            if info.is_dir():
                continue
            rel = normalize_rel_path(info.filename)
            if is_forbidden_path(rel):
                continue
            if not should_keep_entry(
                rel,
                music_dirs,
                cue_dirs,
                dds_image_dirs,
                surfboard_stems_lower,
                dummy_stage_dirs,
            ):
                continue
            data = src_zip.read(info.filename)
            meta = src_files_meta.get(rel, {})
            source_layer = str(meta.get("source_layer") or "A000")
            staged[rel] = (data, source_layer)

    # Pull official VERSE default stage (stage000011) strictly read-only from
    # E:/Game/mate/data/A000 when available (NEVER stage000001 DUMMY!).
    extra_stages_added: List[str] = []
    if mate_a000_dir and mate_a000_dir.is_dir():
        for stage_dir, dds_name in OPTIONAL_EXTRA_STAGES:
            stage_fs = mate_a000_dir / "stage" / stage_dir
            xml_fs = stage_fs / "Stage.xml"
            dds_fs = stage_fs / dds_name
            rel_xml = f"stage/{stage_dir}/Stage.xml"
            rel_dds = f"stage/{stage_dir}/{dds_name}"
            if rel_xml not in staged and xml_fs.is_file() and dds_fs.is_file():
                dds_bytes = dds_fs.read_bytes()
                if hashlib.md5(dds_bytes).hexdigest() == DUMMY_STAGE_DDS_MD5:
                    raise RuntimeError(f"Refusing to add DUMMY stage texture: {dds_fs}")
                staged[rel_xml] = (xml_fs.read_bytes(), "A000")
                staged[rel_dds] = (dds_bytes, "A000")
                extra_stages_added.append(stage_dir)

    # Pull authentic gameplay AFBs (nf_99999.afb, judge/border/combo/score/FX acroarts)
    # and fast-bucket 3D note/track SVOs strictly read-only from E:/Game/mate/data/.
    extra_data_files_added: List[str] = []
    extra_svos_added: List[str] = []
    mate_data_dir = mate_a000_dir.parent if mate_a000_dir else None
    if mate_data_dir and mate_data_dir.is_dir():
        for pack_rel, mate_rel, layer in OPTIONAL_EXTRA_DATA_FILES:
            src_fs = mate_data_dir / mate_rel
            if pack_rel not in staged and src_fs.is_file():
                staged[pack_rel] = (src_fs.read_bytes(), layer)
                extra_data_files_added.append(pack_rel)

        svo_dir = mate_data_dir / "svo"
        if svo_dir.is_dir():
            for svo_name in build_essential_svo_filenames():
                src_fs = svo_dir / svo_name
                pack_rel = f"data/svo/{svo_name}"
                if pack_rel not in staged and src_fs.is_file():
                    staged[pack_rel] = (src_fs.read_bytes(), "DATA")
                    extra_svos_added.append(pack_rel)

    # Refresh extracted_audio_kit (manifest + OGGs) from E:/ChuniPort/dist/extracted_audio_kit
    # so starter packs always carry the latest authentic SEGA chu.acb SFX extractions
    # (e.g. se_extap = CRI_CHU_SE_TOUCH_CHARA_LASER cue 46, se_tap = Default cue 54,
    # se_air_down cue 306, se_air_action cue 88, se_damage cue 303).
    audio_kit_refreshed: List[str] = []
    if audio_kit_dir and audio_kit_dir.is_dir():
        kit_manifest_fs = audio_kit_dir / "audio_kit_manifest.json"
        if kit_manifest_fs.is_file():
            manifest_bytes = kit_manifest_fs.read_bytes()
            staged["extracted_audio_kit/audio_kit_manifest.json"] = (manifest_bytes, "AUDIO_KIT")
            audio_kit_refreshed.append("extracted_audio_kit/audio_kit_manifest.json")
            kit_index_fs = audio_kit_dir / "chu_h_941_index.json"
            if kit_index_fs.is_file():
                staged["extracted_audio_kit/chu_h_941_index.json"] = (
                    kit_index_fs.read_bytes(),
                    "AUDIO_KIT",
                )
        kit_ogg_dir = audio_kit_dir / "ogg"
        if kit_ogg_dir.is_dir():
            for ogg_fs in sorted(kit_ogg_dir.glob("*.ogg")):
                rel = f"extracted_audio_kit/ogg/{ogg_fs.name}"
                staged[rel] = (ogg_fs.read_bytes(), "AUDIO_KIT")
                audio_kit_refreshed.append(rel)

    # Hard authenticity sanity assertions before writing archive
    stage11_rel = "stage/stage000011/CHU_UI_Stage_00011.dds"
    if stage11_rel not in staged:
        raise RuntimeError(f"Missing required VERSE stage texture: {stage11_rel}")
    stage11_md5 = hashlib.md5(staged[stage11_rel][0]).hexdigest()
    if not stage11_md5.startswith(EXPECTED_STAGE11_MD5_PREFIX):
        raise RuntimeError(
            f"Unexpected stage000011 MD5 {stage11_md5} (expected prefix {EXPECTED_STAGE11_MD5_PREFIX})"
        )
    for rel, (blob, _) in staged.items():
        if rel.startswith("stage/") and rel.lower().endswith(".dds"):
            if hashlib.md5(blob).hexdigest() == DUMMY_STAGE_DDS_MD5:
                raise RuntimeError(f"DUMMY stage leaked into starter pack: {rel}")
    for required_rel in (
        "frame/frame00000004/CHU_UI_Frame_00000004.dds",
        "data/A000/stage/stage099999/nf_99999.afb",
        "data/acroarts/CHU_EF_Tap_text_v10.afb",
        "data/acroarts/CHU_EF_Tap_textAirAction_v10.afb",
        "data/acroarts/chu_count_border.afb",
        "data/acroarts/chu_count_combo.afb",
        "data/acroarts/chu_count_score.afb",
        "extracted_audio_kit/audio_kit_manifest.json",
    ):
        if required_rel not in staged:
            raise RuntimeError(f"Missing required standalone authenticity asset: {required_rel}")
    for sfx_stem in REQUIRED_AUDIO_KIT_SFX_OGGS:
        rel = f"extracted_audio_kit/ogg/{sfx_stem}.ogg"
        if rel not in staged:
            raise RuntimeError(f"Missing required authentic SFX audio slot: {rel}")
    for bgm_stem in REQUIRED_AUDIO_KIT_BGM_OGGS:
        rel = f"extracted_audio_kit/ogg/{bgm_stem}.ogg"
        if rel not in staged:
            raise RuntimeError(f"Missing required authentic BGM audio slot: {rel}")

    # Verify se_extap & se_tap in manifest are authentic SEGA chu.acb waves (never maimai/woodblock).
    kit_manifest_json = json.loads(
        staged["extracted_audio_kit/audio_kit_manifest.json"][0].decode("utf-8")
    )
    kit_slots_by_name = {s.get("slot"): s for s in kit_manifest_json.get("slots", [])}
    extap_slot = kit_slots_by_name.get("se_extap") or {}
    if extap_slot.get("cue_id") != 46 or extap_slot.get("subsong_index") != 277:
        raise RuntimeError(
            f"Refusing to pack stale/wrong se_extap manifest entry: {extap_slot}"
        )
    tap_slot = kit_slots_by_name.get("se_tap") or {}
    if tap_slot.get("cue_id") != 54 or tap_slot.get("subsong_index") != 287:
        raise RuntimeError(
            f"Refusing to pack stale/wrong se_tap manifest entry: {tap_slot}"
        )

    # Build manifest file entries & write ZIP atomically
    manifest_files: Dict[str, Dict[str, object]] = {}
    total_uncompressed = 0

    try:
        with zipfile.ZipFile(tmp_output, "w", allowZip64=True) as dst_zip:
            for rel in sorted(staged.keys()):
                if is_forbidden_path(rel):
                    raise RuntimeError(f"Refusing to pack forbidden file: {rel}")
                data, source_layer = staged[rel]
                sha256 = hashlib.sha256(data).hexdigest()
                size = len(data)
                total_uncompressed += size
                manifest_files[rel] = {
                    "rel_path": rel,
                    "sha256": sha256,
                    "size": size,
                    "source_layer": source_layer,
                }
                comp_type, comp_level = zip_compression_for(rel)
                zinfo = zipfile.ZipInfo(filename=rel, date_time=(2026, 1, 1, 0, 0, 0))
                zinfo.compress_type = comp_type
                if comp_type == zipfile.ZIP_DEFLATED:
                    dst_zip.writestr(zinfo, data, compress_type=comp_type, compresslevel=comp_level)
                else:
                    dst_zip.writestr(zinfo, data, compress_type=comp_type)

            asset_counts = compute_asset_counts(manifest_files.keys())
            if asset_counts["songs"] != len(SELECTED_MUSIC_IDS):
                raise RuntimeError(
                    f"Expected {len(SELECTED_MUSIC_IDS)} songs, found {asset_counts['songs']}"
                )

            new_manifest = {
                "format_version": src_manifest.get("format_version", 1),
                "pack_kind": src_manifest.get("pack_kind", "mobile_authentic"),
                "mobile_authentic": True,
                "audio_codec": src_manifest.get("audio_codec", "vorbis_ogg_192kbps"),
                "asset_counts": asset_counts,
                "previous_version": None,
                "effective_version": src_manifest["effective_version"],
                "layer_versions": src_manifest.get("layer_versions", {}),
                "data_conf_snapshots": src_manifest.get("data_conf_snapshots", {}),
                "generated_at_ms": int(time.time() * 1000),
                "music_count": asset_counts["songs"],
                "files": manifest_files,
            }

            manifest_bytes = (
                json.dumps(new_manifest, ensure_ascii=False, indent=2) + "\n"
            ).encode("utf-8")
            minfo = zipfile.ZipInfo(
                filename="pack_manifest.json", date_time=(2026, 1, 1, 0, 0, 0)
            )
            minfo.compress_type = zipfile.ZIP_DEFLATED
            dst_zip.writestr(
                minfo, manifest_bytes, compress_type=zipfile.ZIP_DEFLATED, compresslevel=6
            )

        os.replace(tmp_output, output_pack)
    except Exception:
        if tmp_output.exists():
            tmp_output.unlink()
        raise

    archive_size = output_pack.stat().st_size
    if archive_size > MAX_ALLOWED_BYTES:
        raise RuntimeError(
            f"Archive size {archive_size / (1024 * 1024):.2f} MB exceeds limit "
            f"{MAX_ALLOWED_BYTES / (1024 * 1024):.2f} MB"
        )

    verify_report: Optional[Dict[str, object]] = None
    if run_verify:
        if not packer_exe or not packer_exe.is_file():
            raise FileNotFoundError(f"chuni-packer.exe not found: {packer_exe}")
        proc = subprocess.run(
            [str(packer_exe), "verify", "--pack", str(output_pack)],
            capture_output=True,
            text=True,
            encoding="utf-8",
            check=False,
        )
        if proc.returncode != 0:
            raise RuntimeError(
                f"chuni-packer verify failed (exit {proc.returncode}):\n"
                f"{proc.stdout}\n{proc.stderr}"
            )
        verify_report = json.loads(proc.stdout)
        if not verify_report.get("ok"):
            raise RuntimeError(f"chuni-packer verify reported ok=false: {verify_report}")
        if verify_report.get("errors"):
            raise RuntimeError(f"chuni-packer verify reported errors: {verify_report['errors']}")
        if verify_report.get("music_count") != len(SELECTED_MUSIC_IDS):
            raise RuntimeError(
                f"chuni-packer verify music_count mismatch: {verify_report.get('music_count')}"
            )
        if verify_report.get("verified_files") != verify_report.get("manifest_file_count"):
            raise RuntimeError(
                f"Verified file count mismatch: {verify_report.get('verified_files')} "
                f"!= {verify_report.get('manifest_file_count')}"
            )

    archive_sha256 = hashlib.sha256(output_pack.read_bytes()).hexdigest()
    return {
        "output_pack": str(output_pack),
        "archive_size_bytes": archive_size,
        "archive_size_mb": round(archive_size / (1024 * 1024), 2),
        "archive_sha256": archive_sha256,
        "uncompressed_bytes": total_uncompressed,
        "uncompressed_mb": round(total_uncompressed / (1024 * 1024), 2),
        "manifest_file_count": len(manifest_files),
        "asset_counts": asset_counts,
        "dummy_stages_pruned": sorted(dummy_stage_dirs),
        "extra_stages_added": extra_stages_added,
        "extra_data_files_added": extra_data_files_added,
        "extra_svos_added_count": len(extra_svos_added),
        "audio_kit_refreshed_count": len(audio_kit_refreshed),
        "songs": song_summaries,
        "verify_report": verify_report,
    }


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Build and verify the compact 6-song starter .chupack for Android APK embedding."
    )
    parser.add_argument(
        "--source",
        type=Path,
        default=DEFAULT_SOURCE_PACK,
        help=f"Source full authentic .chupack (default: {DEFAULT_SOURCE_PACK})",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=DEFAULT_OUTPUT_PACK,
        help=f"Output starter .chupack path (default: {DEFAULT_OUTPUT_PACK})",
    )
    parser.add_argument(
        "--mate-a000",
        type=Path,
        default=DEFAULT_MATE_A000_DIR,
        help=f"Optional read-only A000 dir for stage000011/stage000001 (default: {DEFAULT_MATE_A000_DIR})",
    )
    parser.add_argument(
        "--audio-kit-dir",
        type=Path,
        default=DEFAULT_AUDIO_KIT_DIR,
        help=f"Fresh extracted_audio_kit dir to overlay OGG SFX/BGM & manifest (default: {DEFAULT_AUDIO_KIT_DIR})",
    )
    parser.add_argument(
        "--packer",
        type=Path,
        default=DEFAULT_PACKER_EXE,
        help=f"Path to chuni-packer.exe for verification (default: {DEFAULT_PACKER_EXE})",
    )
    parser.add_argument(
        "--no-verify",
        action="store_true",
        help="Skip invoking chuni-packer.exe verify after building",
    )
    args = parser.parse_args()

    result = build_starter_pack(
        source_pack=args.source,
        output_pack=args.output,
        mate_a000_dir=args.mate_a000,
        audio_kit_dir=args.audio_kit_dir,
        packer_exe=args.packer,
        run_verify=not args.no_verify,
    )
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
