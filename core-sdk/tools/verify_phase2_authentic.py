#!/usr/bin/env python3
"""Independent Phase 2 E2E Acceptance Verifier for ChuniPort Core SDK V2.

Tests all 5 hard acceptance gates against the actual published artifacts:
  - Gate 1: SurfRide UI Atlas & Pre-Cropped UI/VFX Kit
  - Gate 2: Live chuni_core.dll chuni_media_decode_image Virtual Paths
  - Gate 3: Authentic System BGM / Voice / SFX Kit
  - Gate 4: Upgraded chuni_catalog_query & Multi-Platform Symbol Check
  - Gate 5: Mobile .chupack Pure NativeSymphonia Verification (40/40 songs + previews + SFX)

Outputs JSON report to: e:/ChuniPort/core-sdk/specs/phase2_acceptance_metrics.json
"""

from __future__ import annotations

import ctypes
import datetime
import json
import os
import shutil
import struct
import subprocess
import sys
import wave
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image

DLL_PATH = Path("E:/ChuniPort/dist/win-x64/chuni_core.dll")
DESKTOP_A000 = Path("E:/Game/mate/data/A000")
CHUPACK_PATH = Path("E:/ChuniPort/RELEASE/ChuniMate-Authentic-40Songs.chupack")
PACKER_EXE = Path("E:/ChuniPort/RELEASE/chuni-packer.exe")
UI_ATLAS_MANIFEST = Path("E:/ChuniPort/dist/ui_atlas_manifest.json")
UI_KIT_DIR = Path("E:/ChuniPort/dist/extracted_ui_kit")
AUDIO_KIT_DIR = Path("E:/ChuniPort/dist/extracted_audio_kit")
CORE_READY_JSON = Path("E:/ChuniPort/dist/CORE_READY_V2_AUTHENTIC.json")
MOBILE_AUDIO_CFG = Path("E:/ChuniPort/toolchain/tmp/mobile_symphonia_only.json")
TMP_WAV_DIR = Path("E:/ChuniPort/toolchain/tmp/verify_40_wav")
REPORT_OUT = Path("e:/ChuniPort/core-sdk/specs/phase2_acceptance_metrics.json")


class ChuniCoreFFI:
    """ctypes wrapper matching E:/ChuniPort/dist/contracts/ffi_contract.h."""

    def __init__(self, dll_path: Path) -> None:
        self.lib = ctypes.CDLL(str(dll_path))

        # 1. Error & Memory Management
        self.lib.chuni_last_error.argtypes = []
        self.lib.chuni_last_error.restype = ctypes.c_char_p

        self.lib.chuni_string_free.argtypes = [ctypes.c_void_p]
        self.lib.chuni_string_free.restype = None

        self.lib.chuni_buffer_free.argtypes = [ctypes.c_void_p, ctypes.c_size_t]
        self.lib.chuni_buffer_free.restype = None

        # 2. Layered VFS Mount
        self.lib.chuni_vfs_mount.argtypes = [ctypes.c_char_p]
        self.lib.chuni_vfs_mount.restype = ctypes.c_int64

        self.lib.chuni_vfs_unmount.argtypes = [ctypes.c_int64]
        self.lib.chuni_vfs_unmount.restype = None

        # 3. VFS Version Info
        self.lib.chuni_vfs_version_info.argtypes = [ctypes.c_int64]
        self.lib.chuni_vfs_version_info.restype = ctypes.c_void_p

        # 4. Catalog Query
        self.lib.chuni_catalog_query.argtypes = [ctypes.c_int64, ctypes.c_char_p]
        self.lib.chuni_catalog_query.restype = ctypes.c_void_p

        # 7. Image Decode
        self.lib.chuni_media_decode_image.argtypes = [
            ctypes.c_int64,
            ctypes.c_char_p,
            ctypes.POINTER(ctypes.c_uint32),
            ctypes.POINTER(ctypes.c_uint32),
            ctypes.POINTER(ctypes.c_size_t),
        ]
        self.lib.chuni_media_decode_image.restype = ctypes.POINTER(ctypes.c_uint8)

        # 8. Audio Transcode
        self.lib.chuni_media_transcode_audio_to_path.argtypes = [
            ctypes.c_int64,
            ctypes.c_int32,
            ctypes.c_char_p,
        ]
        self.lib.chuni_media_transcode_audio_to_path.restype = ctypes.c_int32

    def last_error(self) -> str:
        raw = self.lib.chuni_last_error()
        return raw.decode("utf-8", errors="replace") if raw else ""

    def mount(self, config: dict[str, Any]) -> int:
        full_cfg = {
            "base_data_dir": None,
            "option_dir": None,
            "extra_layers": [],
            "pack_paths": [],
            "trans_file": None,
            "judge_timing_ini": None,
            "cache_dir": None,
            "audio_decoder_config": None,
            **config,
        }
        payload = json.dumps(full_cfg).encode("utf-8")
        handle = int(self.lib.chuni_vfs_mount(payload))
        if handle <= 0:
            raise RuntimeError(f"chuni_vfs_mount failed ({handle}): {self.last_error()}")
        return handle

    def unmount(self, handle: int) -> None:
        self.lib.chuni_vfs_unmount(handle)

    def catalog_query(self, handle: int, filt: dict[str, Any] | None) -> Any:
        payload = json.dumps(filt).encode("utf-8") if filt is not None else None
        ptr = self.lib.chuni_catalog_query(handle, payload)
        if not ptr:
            raise RuntimeError(f"chuni_catalog_query({filt}) returned NULL: {self.last_error()}")
        try:
            text = ctypes.cast(ptr, ctypes.c_char_p).value.decode("utf-8")
            return json.loads(text)
        finally:
            self.lib.chuni_string_free(ptr)

    def decode_image(self, handle: int, uri: str) -> tuple[int, int, bytes]:
        w = ctypes.c_uint32(0)
        h = ctypes.c_uint32(0)
        out_len = ctypes.c_size_t(0)
        ptr = self.lib.chuni_media_decode_image(
            handle,
            uri.encode("utf-8"),
            ctypes.byref(w),
            ctypes.byref(h),
            ctypes.byref(out_len),
        )
        if not ptr:
            raise RuntimeError(f"chuni_media_decode_image('{uri}') returned NULL: {self.last_error()}")
        try:
            length = int(out_len.value)
            width = int(w.value)
            height = int(h.value)
            if width <= 0 or height <= 0 or length != width * height * 4:
                raise AssertionError(
                    f"Invalid RGBA dimensions for '{uri}': w={width}, h={height}, len={length}"
                )
            buf = ctypes.string_at(ptr, length)
            return width, height, buf
        finally:
            self.lib.chuni_buffer_free(ptr, out_len)

    def transcode_audio_to_path(self, handle: int, cue_id: int, out_wav: Path) -> int:
        return int(
            self.lib.chuni_media_transcode_audio_to_path(
                handle,
                ctypes.c_int32(cue_id),
                str(out_wav).encode("utf-8"),
            )
        )


def verify_rgba_bytes(uri: str, w: int, h: int, buf: bytes) -> dict[str, Any]:
    arr = np.frombuffer(buf, dtype=np.uint8).reshape((h, w, 4))
    rgb = arr[:, :, :3]
    alpha = arr[:, :, 3]
    nonzero_alpha = int(np.count_nonzero(alpha))
    nonzero_rgb = int(np.count_nonzero(rgb))
    if nonzero_alpha == 0 or nonzero_rgb == 0:
        raise AssertionError(
            f"Blank/transparent RGBA for '{uri}': nonzero_alpha={nonzero_alpha}, nonzero_rgb={nonzero_rgb}"
        )
    return {
        "uri": uri,
        "w": w,
        "h": h,
        "bytes": len(buf),
        "nonzero_alpha_px": nonzero_alpha,
        "rgb_std": round(float(np.std(rgb)), 2),
    }


def verify_gate_1() -> dict[str, Any]:
    print("[Gate 1] Verifying SurfRide UI Atlas & Pre-Cropped UI/VFX Kit...")
    assert UI_ATLAS_MANIFEST.is_file(), f"Missing {UI_ATLAS_MANIFEST}"
    with UI_ATLAS_MANIFEST.open("r", encoding="utf-8") as f:
        atlas = json.load(f)

    summary = atlas["summary"]
    assert summary["srd_project_count"] == 91, f"Expected 91 srd, got {summary['srd_project_count']}"
    assert summary["header_file_count"] == 91, f"Expected 91 headers, got {summary['header_file_count']}"
    assert summary["dds_texture_count"] == 359, f"Expected 359 dds, got {summary['dds_texture_count']}"
    assert summary["total_srd_crop_entries"] == 30050, (
        f"Expected 30050 crops, got {summary['total_srd_crop_entries']}"
    )

    expected_presets = {
        "advertise_title",
        "player_data",
        "playing",
        "result",
        "select",
        "time",
        "transition",
    }
    actual_presets = set(atlas["presets"].keys())
    assert expected_presets == actual_presets, f"Presets mismatch: {actual_presets}"

    surfboard_tex = [t for t in atlas["textures"] if "surfboard/texture/" in (t.get("dds_rel_path") or "").replace("\\", "/")]
    testmode_tex = [t for t in atlas["textures"] if "testmode" in (t.get("dds_rel_path") or "").lower()]
    assert len(surfboard_tex) >= 359, f"Expected >=359 surfboard textures, got {len(surfboard_tex)}"
    assert len(testmode_tex) >= 1, "Expected at least 1 testMode texture"

    # Manifests inside extracted_ui_kit
    arcade_manifest_path = UI_KIT_DIR / "arcade_gfx_manifest.json"
    surfride_manifest_path = UI_KIT_DIR / "ui" / "surfride_ui_kit_manifest.json"
    assert arcade_manifest_path.is_file(), f"Missing {arcade_manifest_path}"
    assert surfride_manifest_path.is_file(), f"Missing {surfride_manifest_path}"

    arcade_manifest = json.loads(arcade_manifest_path.read_text(encoding="utf-8"))
    surfride_manifest = json.loads(surfride_manifest_path.read_text(encoding="utf-8"))

    # Verify manifest entries exist on disk
    arcade_manifest_files = set()
    for sp in arcade_manifest["sprites"]:
        rel = sp["png_rel_path"].replace("\\", "/")
        p = UI_KIT_DIR / rel
        assert p.is_file(), f"Missing arcade PNG from manifest: {p}"
        arcade_manifest_files.add(rel)

    ui_manifest_files = set()
    for sp in surfride_manifest["sprites"]:
        rel = f"ui/{sp['rel_path'].replace(chr(92), '/')}"
        p = UI_KIT_DIR / rel
        assert p.is_file(), f"Missing surfride UI PNG from manifest: {p}"
        ui_manifest_files.add(rel)

    # Recursively inspect EVERY SINGLE .png under extracted_ui_kit
    all_pngs = sorted(UI_KIT_DIR.rglob("*.png"))
    assert len(all_pngs) > 0, "No PNG files found under extracted_ui_kit"

    disk_rels = {p.relative_to(UI_KIT_DIR).as_posix() for p in all_pngs}
    manifest_union = arcade_manifest_files | ui_manifest_files
    unaccounted = disk_rels - manifest_union
    assert not unaccounted, f"Disk PNGs not in either manifest: {sorted(unaccounted)[:10]}"

    png_sig = b"\x89PNG\r\n\x1a\n"
    min_std = float("inf")
    total_png_bytes = 0
    for png_path in all_pngs:
        size = png_path.stat().st_size
        assert size > 0, f"Empty PNG: {png_path}"
        total_png_bytes += size
        raw_hdr = png_path.read_bytes()[:24]
        assert raw_hdr[:8] == png_sig, f"Invalid PNG signature: {png_path}"
        assert raw_hdr[12:16] == b"IHDR", f"Missing IHDR: {png_path}"
        ihdr_w, ihdr_h = struct.unpack(">II", raw_hdr[16:24])
        assert ihdr_w > 0 and ihdr_h > 0, f"Invalid IHDR dims ({ihdr_w}x{ihdr_h}): {png_path}"

        with Image.open(png_path) as im:
            rgba = im.convert("RGBA")
            arr = np.asarray(rgba, dtype=np.uint8)
            assert arr.shape == (ihdr_h, ihdr_w, 4), f"Shape mismatch for {png_path}"
            nz_alpha = int(np.count_nonzero(arr[:, :, 3]))
            assert nz_alpha > 0, f"All-transparent PNG: {png_path}"
            std_val = float(np.std(arr))
            assert std_val > 0.0, f"Zero-variance (blank/flat) PNG: {png_path}"
            if std_val < min_std:
                min_std = std_val

    res = {
        "passed": True,
        "srd_project_count": summary["srd_project_count"],
        "header_file_count": summary["header_file_count"],
        "dds_texture_count": summary["dds_texture_count"],
        "total_srd_crop_entries": summary["total_srd_crop_entries"],
        "presets_verified": sorted(actual_presets),
        "arcade_manifest_sprites": len(arcade_manifest["sprites"]),
        "surfride_manifest_sprites": len(surfride_manifest["sprites"]),
        "total_pngs_verified": len(all_pngs),
        "total_png_bytes": total_png_bytes,
        "min_pixel_std": round(min_std, 4),
    }
    print(f"  [PASS] Gate 1: {len(all_pngs)} PNGs verified (min_std={res['min_pixel_std']}), 91 SRDs, 30,050 crops, 7 presets.")
    return res


def verify_gate_2(ffi: ChuniCoreFFI) -> dict[str, Any]:
    print("[Gate 2] Verifying live chuni_core.dll chuni_media_decode_image across all 5 sprite:// schemes...")
    srd_uris = [
        "sprite://srd/CHU_UI_Advertise_00_v250/C_CHUNITHM",
        "sprite://srd/CHU_UI_Select_musicbox_00/0",
        "sprite://srd/CHU_UI_Result_Rank_00/25",
        "sprite://srd/CHU_UI_Result_score_NUM_01_v250/0",
        "sprite://srd/CHU_UI_Time_00_v10/C_infinity",
        "sprite://srd/CHU_UI_playing_00_v11/PAT_base_left_00",
    ]
    svo_uris = [
        "sprite://svo/ntt_tap_04/0",
        "sprite://svo/ntt_airup_04/mesh",
    ]
    afb_uris = [
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset",
        "sprite://afb/chu_count_combo/chu_count_number_combo_v110",
    ]
    uvc_uris = [
        "sprite://uvc/chu_mark_number_v10/7",
        "sprite://uvc/ntt_dmg/4:0",
    ]
    arcade_keys = [
        "note/tap",
        "note/extap",
        "note/flick",
        "note/air_up",
        "note/air_down",
        "note/air_up_left",
        "note/air_up_right",
        "note/air_down_left",
        "note/air_down_right",
        "note/damage",
        "track/goalline",
        "judge/justice_critical",
        "judge/justice",
        "judge/attack",
        "judge/miss",
        "judge/fast",
        "judge/late",
        *[f"digit/combo/{i}" for i in range(10)],
        *[f"digit/score/{i}" for i in range(10)],
        "vfx/tap_keybeam",
        "vfx/tap_burst_jc",
    ]
    arcade_uris = [f"sprite://arcade/{k}" for k in arcade_keys]

    # 2A: Desktop VFS mount
    desktop_handle = ffi.mount({"base_data_dir": str(DESKTOP_A000)})
    desktop_results: dict[str, list[dict[str, Any]]] = {
        "srd": [],
        "svo": [],
        "afb": [],
        "uvc": [],
        "arcade": [],
    }
    try:
        for scheme, uris in [
            ("srd", srd_uris),
            ("svo", svo_uris),
            ("afb", afb_uris),
            ("uvc", uvc_uris),
            ("arcade", arcade_uris),
        ]:
            for uri in uris:
                w, h, buf = ffi.decode_image(desktop_handle, uri)
                desktop_results[scheme].append(verify_rgba_bytes(uri, w, h, buf))
    finally:
        ffi.unmount(desktop_handle)

    # 2B: Mobile .chupack mount (zero raw .svo/.afb)
    mobile_handle = ffi.mount({"pack_paths": [str(CHUPACK_PATH)]})
    mobile_results: dict[str, list[dict[str, Any]]] = {"srd": [], "arcade": []}
    try:
        for uri in srd_uris:
            w, h, buf = ffi.decode_image(mobile_handle, uri)
            mobile_results["srd"].append(verify_rgba_bytes(uri, w, h, buf))
        for uri in arcade_uris:
            w, h, buf = ffi.decode_image(mobile_handle, uri)
            mobile_results["arcade"].append(verify_rgba_bytes(uri, w, h, buf))
    finally:
        ffi.unmount(mobile_handle)

    res = {
        "passed": True,
        "desktop_decoded_counts": {k: len(v) for k, v in desktop_results.items()},
        "mobile_chupack_decoded_counts": {k: len(v) for k, v in mobile_results.items()},
        "desktop_samples": {
            "srd": desktop_results["srd"][:2],
            "svo": desktop_results["svo"],
            "afb": desktop_results["afb"],
            "uvc": desktop_results["uvc"],
            "arcade": desktop_results["arcade"][:3],
        },
    }
    print(
        f"  [PASS] Gate 2: Desktop decoded srd={len(srd_uris)}, svo={len(svo_uris)}, "
        f"afb={len(afb_uris)}, uvc={len(uvc_uris)}, arcade={len(arcade_uris)}; "
        f"Mobile .chupack decoded srd={len(srd_uris)}, arcade={len(arcade_uris)}."
    )
    return res


def analyze_wav(wav_path: Path) -> dict[str, Any]:
    with wave.open(str(wav_path), "rb") as wf:
        ch = wf.getnchannels()
        sw = wf.getsampwidth()
        sr = wf.getframerate()
        nframes = wf.getnframes()
        assert sr == 48000, f"Expected 48000Hz, got {sr} in {wav_path}"
        assert sw == 2, f"Expected 16-bit PCM, got {sw * 8}-bit in {wav_path}"
        assert ch == 2, f"Expected stereo, got {ch}ch in {wav_path}"
        assert nframes > 0, f"Zero frames in {wav_path}"
        raw = wf.readframes(nframes)

    samples = np.frombuffer(raw, dtype=np.int16).astype(np.float64)
    peak = float(np.max(np.abs(samples)))
    rms = float(np.sqrt(np.mean(samples * samples)))
    dur = nframes / float(sr)

    # Dynamic variation across 1-second windows (proves real music/audio, not static tone)
    win_size = sr * ch
    n_wins = len(samples) // win_size
    if n_wins >= 4:
        trimmed = samples[: n_wins * win_size].reshape((n_wins, win_size))
        win_rms = np.sqrt(np.mean(trimmed * trimmed, axis=1))
        win_rms_std = float(np.std(win_rms))
        win_rms_mean = float(np.mean(win_rms))
        dynamic_cv = win_rms_std / max(win_rms_mean, 1e-6)
    else:
        dynamic_cv = 0.0

    return {
        "duration_sec": round(dur, 3),
        "peak": round(peak, 1),
        "rms": round(rms, 2),
        "dynamic_cv": round(dynamic_cv, 4),
    }


def verify_gate_3() -> dict[str, Any]:
    print("[Gate 3] Verifying Authentic System BGM / Voice / SFX Kit...")
    manifest_path = AUDIO_KIT_DIR / "audio_kit_manifest.json"
    chu_h_path = AUDIO_KIT_DIR / "chu_h_941_index.json"
    assert manifest_path.is_file(), f"Missing {manifest_path}"
    assert chu_h_path.is_file(), f"Missing {chu_h_path}"

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    chu_h = json.loads(chu_h_path.read_text(encoding="utf-8"))

    assert manifest["fallback_synth_count"] == 0, (
        f"Expected fallback_synth_count == 0, got {manifest['fallback_synth_count']}"
    )
    assert chu_h["declared_cue_num"] == 941, f"Expected 941, got {chu_h['declared_cue_num']}"
    assert len(chu_h["name_to_id"]) == 941, f"Expected 941 name_to_id, got {len(chu_h['name_to_id'])}"
    assert len(chu_h["id_to_entry"]) == 941, f"Expected 941 id_to_entry, got {len(chu_h['id_to_entry'])}"

    wav_files = sorted((AUDIO_KIT_DIR / "wav").rglob("*.wav"))
    ogg_files = sorted((AUDIO_KIT_DIR / "ogg").rglob("*.ogg"))
    assert len(wav_files) == manifest["semantic_slots_exported_wav"], (
        f"WAV count mismatch: disk={len(wav_files)} vs manifest={manifest['semantic_slots_exported_wav']}"
    )
    assert len(ogg_files) == manifest["semantic_slots_exported_ogg"], (
        f"OGG count mismatch: disk={len(ogg_files)} vs manifest={manifest['semantic_slots_exported_ogg']}"
    )

    min_peak = float("inf")
    min_rms = float("inf")
    for wf in wav_files:
        m = analyze_wav(wf)
        assert m["duration_sec"] > 0.0, f"Zero duration: {wf}"
        assert m["peak"] > 100.0, f"Silent peak ({m['peak']}): {wf}"
        assert m["rms"] > 5.0, f"Silent RMS ({m['rms']}): {wf}"
        min_peak = min(min_peak, m["peak"])
        min_rms = min(min_rms, m["rms"])

    for of in ogg_files:
        sz = of.stat().st_size
        assert sz > 1024, f"OGG too small ({sz}B): {of}"
        with of.open("rb") as f:
            hdr = f.read(4)
        assert hdr == b"OggS", f"Missing OggS magic in {of}"

    slot_names = {s["slot"] for s in manifest["slots"]}
    required_slots = {
        "bgm_title",
        "bgm_select_loop",
        "bgm_result",
        "se_gate_open",
        "se_gate_close",
        "se_scroll",
        "se_diff_change",
        "se_confirm",
        "se_cancel",
        "voice_countdown_3",
        "voice_title_call",
        "voice_full_combo",
        "voice_all_justice",
        "se_tap",
    }
    missing_slots = required_slots - slot_names
    assert not missing_slots, f"Missing required semantic audio slots: {sorted(missing_slots)}"

    res = {
        "passed": True,
        "chu_h_entries": len(chu_h["id_to_entry"]),
        "fallback_synth_count": manifest["fallback_synth_count"],
        "wav_count": len(wav_files),
        "ogg_count": len(ogg_files),
        "min_wav_peak": round(min_peak, 1),
        "min_wav_rms": round(min_rms, 2),
        "required_slots_present": sorted(required_slots),
    }
    print(
        f"  [PASS] Gate 3: {len(wav_files)} WAVs (min_peak={res['min_wav_peak']}, min_rms={res['min_wav_rms']}), "
        f"{len(ogg_files)} OGGs, 941 chu.h cues, fallback_synth_count=0."
    )
    return res


def verify_gate_4(ffi: ChuniCoreFFI) -> dict[str, Any]:
    print("[Gate 4] Verifying upgraded chuni_catalog_query (8 kinds) & 3x 17/17 binary symbols...")
    assert CORE_READY_JSON.is_file(), f"Missing {CORE_READY_JSON}"
    ready_doc = json.loads(CORE_READY_JSON.read_text(encoding="utf-8"))
    sym = ready_doc["symbol_verification"]
    for bin_key in ["win_x64", "android_arm64", "android_x86_64"]:
        entry = sym[bin_key]
        assert entry["verified"] is True, f"Symbol verification false for {bin_key}"
        assert entry["found_count"] == 17 and entry["expected_count"] == 17, (
            f"Expected 17/17 symbols for {bin_key}, got {entry['found_count']}/{entry['expected_count']}"
        )
        assert Path(entry["path"]).is_file(), f"Binary missing on disk: {entry['path']}"

    expected_counts = {
        "songs": 1699,
        "characters": 3170,
        "nameplates": 838,
        "frames": 7,
        "trophies": 7971,
        "avatars": 805,
        "stages": 115,
        "ui_scenes": 91,
    }
    actual_counts: dict[str, int] = {}
    desktop_handle = ffi.mount({"base_data_dir": str(DESKTOP_A000)})
    try:
        for kind, expected in expected_counts.items():
            items = ffi.catalog_query(desktop_handle, {"asset_kind": kind})
            assert isinstance(items, list), f"Expected list for {kind}"
            actual_counts[kind] = len(items)
            assert len(items) == expected, f"Catalog {kind}: expected {expected}, got {len(items)}"
            if kind == "characters":
                with_name = sum(1 for c in items if c.get("chara_name"))
                assert with_name == len(items), f"Some characters missing chara_name: {with_name}/{len(items)}"
    finally:
        ffi.unmount(desktop_handle)

    res = {
        "passed": True,
        "catalog_counts": actual_counts,
        "binaries_verified_17_of_17": ["win_x64", "android_arm64", "android_x86_64"],
    }
    print(f"  [PASS] Gate 4: All 8 catalog kinds matched ({actual_counts}), 3x binaries 17/17 symbols verified.")
    return res


def verify_gate_5(ffi: ChuniCoreFFI) -> dict[str, Any]:
    print("[Gate 5] Verifying Mobile .chupack Pure NativeSymphonia (40/40 songs + previews + system SFX)...")
    # 5A: chuni-packer.exe verify
    proc = subprocess.run(
        [str(PACKER_EXE), "verify", "--pack", str(CHUPACK_PATH)],
        capture_output=True,
        text=True,
        check=False,
    )
    assert proc.returncode == 0, f"chuni-packer verify failed ({proc.returncode}): {proc.stderr}\n{proc.stdout}"
    verify_out = json.loads(proc.stdout)
    assert verify_out.get("ok") is True, f"chuni-packer verify ok!=true: {verify_out}"

    # 5B: Strict mobile-only audio_decoder.json (zero vgmstream, zero ffmpeg, zero fallback synth)
    MOBILE_AUDIO_CFG.parent.mkdir(parents=True, exist_ok=True)
    MOBILE_AUDIO_CFG.write_text(
        json.dumps(
            {
                "vgmstream_cli": "NONEXISTENT_VGMSTREAM",
                "vgmstream_available": False,
                "ffmpeg": "NONEXISTENT_FFMPEG",
                "ffmpeg_available": False,
                "fallback_synth_bpm_guide": False,
                "sample_rate": 48000,
                "channels": 2,
            },
            indent=2,
        ),
        encoding="utf-8",
    )

    if TMP_WAV_DIR.exists():
        shutil.rmtree(TMP_WAV_DIR)
    TMP_WAV_DIR.mkdir(parents=True, exist_ok=True)

    handle = ffi.mount(
        {
            "pack_paths": [str(CHUPACK_PATH)],
            "audio_decoder_config": str(MOBILE_AUDIO_CFG),
        }
    )

    song_metrics: list[dict[str, Any]] = []
    preview_metrics: list[dict[str, Any]] = []
    sys_sfx_metrics: list[dict[str, Any]] = []

    try:
        songs = ffi.catalog_query(handle, {"asset_kind": "songs"})
        assert len(songs) == 40, f"Expected 40 songs in .chupack, got {len(songs)}"

        # 5C: Transcode ALL 40/40 songs
        for idx, song in enumerate(songs):
            cue_id = int(song["cue_id"])
            music_id = int(song["id"] if "id" in song else song["music_id"])
            wav_path = TMP_WAV_DIR / f"song_{idx:02d}_{music_id}_cue_{cue_id}.wav"
            rc = ffi.transcode_audio_to_path(handle, cue_id, wav_path)
            assert rc == 0, f"Transcode failed for song {music_id} (cue_id={cue_id}): rc={rc}, err={ffi.last_error()}"
            m = analyze_wav(wav_path)
            assert m["duration_sec"] >= 60.0, f"Song {music_id} too short ({m['duration_sec']}s)"
            assert m["peak"] > 100.0 and m["rms"] > 5.0, f"Song {music_id} silent: {m}"
            assert m["dynamic_cv"] > 0.02, f"Song {music_id} lacks dynamic variation (static tone?): {m}"
            m["music_id"] = music_id
            m["cue_id"] = cue_id
            song_metrics.append(m)
            wav_path.unlink(missing_ok=True)

        # 5D: Test 2 chorus preview clips (cue_id + 100_000_000)
        for song in songs[:2]:
            cue_id = int(song["cue_id"])
            prev_cue = cue_id + 100_000_000
            wav_path = TMP_WAV_DIR / f"preview_{prev_cue}.wav"
            rc = ffi.transcode_audio_to_path(handle, prev_cue, wav_path)
            assert rc == 0, f"Preview transcode failed ({prev_cue}): rc={rc}, err={ffi.last_error()}"
            m = analyze_wav(wav_path)
            assert m["duration_sec"] >= 5.0 and m["peak"] > 100.0 and m["rms"] > 5.0, f"Preview invalid: {m}"
            m["cue_id"] = prev_cue
            preview_metrics.append(m)
            wav_path.unlink(missing_ok=True)

        # 5E: Test 3 negative cue_id < 0 system BGM/SFX slots
        audio_manifest = json.loads((AUDIO_KIT_DIR / "audio_kit_manifest.json").read_text(encoding="utf-8"))
        neg_slots = [s for s in audio_manifest["slots"] if s.get("neg_cue_id") is not None]
        # Pick 1 BGM, 1 SystemUI/Tap SFX, 1 Voice
        chosen_neg = []
        for cat in ("bgm", "systemui", "voice"):
            match = next(s for s in neg_slots if s["category"] == cat)
            chosen_neg.append(match)

        for s in chosen_neg:
            neg_id = int(s["neg_cue_id"])
            assert neg_id < 0
            wav_path = TMP_WAV_DIR / f"sys_{s['slot']}_{neg_id}.wav"
            rc = ffi.transcode_audio_to_path(handle, neg_id, wav_path)
            assert rc == 0, f"System audio transcode failed ({s['slot']}, {neg_id}): rc={rc}, err={ffi.last_error()}"
            m = analyze_wav(wav_path)
            assert m["duration_sec"] > 0.05 and m["peak"] > 100.0 and m["rms"] > 5.0, (
                f"System audio silent ({s['slot']}): {m}"
            )
            m["slot"] = s["slot"]
            m["neg_cue_id"] = neg_id
            sys_sfx_metrics.append(m)
            wav_path.unlink(missing_ok=True)
    finally:
        ffi.unmount(handle)
        if TMP_WAV_DIR.exists():
            shutil.rmtree(TMP_WAV_DIR, ignore_errors=True)

    res = {
        "passed": True,
        "packer_verify_ok": True,
        "packer_verified_files": verify_out.get("verified_files"),
        "songs_transcoded": len(song_metrics),
        "min_song_duration_sec": min(m["duration_sec"] for m in song_metrics),
        "max_song_duration_sec": max(m["duration_sec"] for m in song_metrics),
        "min_song_peak": min(m["peak"] for m in song_metrics),
        "min_song_rms": min(m["rms"] for m in song_metrics),
        "min_song_dynamic_cv": min(m["dynamic_cv"] for m in song_metrics),
        "previews_verified": preview_metrics,
        "system_neg_cues_verified": sys_sfx_metrics,
    }
    print(
        f"  [PASS] Gate 5: 40/40 songs transcoded via Pure NativeSymphonia "
        f"(dur={res['min_song_duration_sec']}s..{res['max_song_duration_sec']}s, "
        f"min_rms={res['min_song_rms']}, min_cv={res['min_song_dynamic_cv']}), "
        f"2 previews + 3 negative system cues passed!"
    )
    return res


def main() -> int:
    ffi = ChuniCoreFFI(DLL_PATH)
    report: dict[str, Any] = {
        "timestamp_utc": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "dll_path": str(DLL_PATH),
        "chupack_path": str(CHUPACK_PATH),
        "all_gates_passed": False,
        "gates": {},
    }

    report["gates"]["gate_1_ui_atlas_and_kit"] = verify_gate_1()
    report["gates"]["gate_2_ffi_decode_image"] = verify_gate_2(ffi)
    report["gates"]["gate_3_audio_kit"] = verify_gate_3()
    report["gates"]["gate_4_catalog_and_symbols"] = verify_gate_4(ffi)
    report["gates"]["gate_5_mobile_symphonia_40songs"] = verify_gate_5(ffi)
    report["all_gates_passed"] = all(g.get("passed") is True for g in report["gates"].values())

    REPORT_OUT.parent.mkdir(parents=True, exist_ok=True)
    REPORT_OUT.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"\nALL 5 GATES PASSED! Report written to {REPORT_OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
