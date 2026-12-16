#!/usr/bin/env python3
"""
End-to-end M1 FFI stress test against E:/ChuniPort/dist/win-x64/chuni_core.dll.
Clean-room read-only against E:/Game/mate; writes outputs only to temp dir and
E:/ChuniPort/core-sdk/specs/corpus_ffi_m1_report.json.
"""

import ctypes
import json
import os
import tempfile
import time
from ctypes import c_char_p, c_double, c_int8, c_int32, c_int64, c_size_t, c_uint8, c_uint32, c_void_p, byref
from pathlib import Path

DLL_PATH = Path(r"E:\ChuniPort\dist\win-x64\chuni_core.dll")
REPORT_PATH = Path(r"E:\ChuniPort\core-sdk\specs\corpus_ffi_m3_report.json")


def load_dll():
    dll = ctypes.CDLL(str(DLL_PATH))

    dll.chuni_last_error.argtypes = []
    dll.chuni_last_error.restype = c_char_p

    dll.chuni_string_free.argtypes = [c_void_p]
    dll.chuni_string_free.restype = None

    dll.chuni_buffer_free.argtypes = [c_void_p, c_size_t]
    dll.chuni_buffer_free.restype = None

    dll.chuni_vfs_mount.argtypes = [c_char_p]
    dll.chuni_vfs_mount.restype = c_int64

    dll.chuni_vfs_unmount.argtypes = [c_int64]
    dll.chuni_vfs_unmount.restype = None

    dll.chuni_vfs_version_info.argtypes = [c_int64]
    dll.chuni_vfs_version_info.restype = c_void_p

    dll.chuni_catalog_query.argtypes = [c_int64, c_char_p]
    dll.chuni_catalog_query.restype = c_void_p

    dll.chuni_chart_load.argtypes = [c_int64, c_int32, c_int32, c_char_p]
    dll.chuni_chart_load.restype = c_void_p

    dll.chuni_media_decode_image.argtypes = [
        c_int64,
        c_char_p,
        ctypes.POINTER(c_uint32),
        ctypes.POINTER(c_uint32),
        ctypes.POINTER(c_size_t),
    ]
    dll.chuni_media_decode_image.restype = c_void_p

    dll.chuni_media_transcode_audio_to_path.argtypes = [c_int64, c_int32, c_char_p]
    dll.chuni_media_transcode_audio_to_path.restype = c_int32

    dll.chuni_session_create.argtypes = [c_char_p, c_char_p]
    dll.chuni_session_create.restype = c_int64

    dll.chuni_session_step.argtypes = [c_int64, c_double, c_uint32, c_uint8, c_int8]
    dll.chuni_session_step.restype = c_void_p

    dll.chuni_session_result.argtypes = [c_int64]
    dll.chuni_session_result.restype = c_void_p

    dll.chuni_session_destroy.argtypes = [c_int64]
    dll.chuni_session_destroy.restype = None

    return dll


def take_json(dll, ptr):
    if not ptr:
        err = dll.chuni_last_error()
        return None, err.decode("utf-8", errors="replace") if err else "NULL pointer"
    try:
        raw = ctypes.cast(ptr, c_char_p).value
        return json.loads(raw.decode("utf-8")), None
    finally:
        dll.chuni_string_free(ptr)


def main():
    t0 = time.perf_counter()
    dll = load_dll()
    temp_dir = Path(tempfile.mkdtemp(prefix="chuni_ffi_m1_"))

    # 1. Quick A000-only mount check (1,699 songs)
    a000_cfg = {
        "base_data_dir": r"E:/Game/mate/data/A000",
        "extra_layers": [],
        "pack_paths": [],
        "cache_dir": str(temp_dir / "cache_a000"),
        "catalog_mode": "free_practice_all",
    }
    h_a000 = dll.chuni_vfs_mount(json.dumps(a000_cfg).encode("utf-8"))
    if h_a000 <= 0:
        raise RuntimeError(f"A000 mount failed: {dll.chuni_last_error()}")
    a000_ver, err = take_json(dll, dll.chuni_vfs_version_info(h_a000))
    if err:
        raise RuntimeError(f"A000 version_info failed: {err}")
    dll.chuni_vfs_unmount(h_a000)

    # 2. Full layered mount (A000 + option + trans + JudgeTiming.ini)
    full_cfg = {
        "base_data_dir": r"E:/Game/mate/data/A000",
        "option_dir": r"E:/Game/mate/bin/option",
        "extra_layers": [],
        "pack_paths": [],
        "trans_file": r"E:/Game/mate/bin/chusan_trans.txt",
        "judge_timing_ini": r"E:/Game/mate/bin/JudgeTiming.ini",
        "cache_dir": str(temp_dir / "cache_full"),
        "audio_decoder_config": r"E:/ChuniPort/contracts/audio_decoder.json",
        "catalog_mode": "free_practice_all",
    }
    t_mount0 = time.perf_counter()
    h_vfs = dll.chuni_vfs_mount(json.dumps(full_cfg).encode("utf-8"))
    mount_sec = round(time.perf_counter() - t_mount0, 3)
    if h_vfs <= 0:
        raise RuntimeError(f"Full mount failed: {dll.chuni_last_error()}")

    try:
        ver_info, err = take_json(dll, dll.chuni_vfs_version_info(h_vfs))
        if err:
            raise RuntimeError(f"version_info failed: {err}")

        # 3. Query full catalog
        catalog_filter = {"include_worlds_end": True, "limit": 10000}
        catalog, err = take_json(
            dll,
            dll.chuni_catalog_query(h_vfs, json.dumps(catalog_filter).encode("utf-8")),
        )
        if err:
            raise RuntimeError(f"catalog_query failed: {err}")

        # Verify decimal constants & translations
        decimal_non_zero = 0
        translated_genres_or_titles = 0
        enabled_charts = []
        for m in catalog:
            if m.get("translated_name") or m.get("translated_artist"):
                translated_genres_or_titles += 1
            for c in m.get("charts", []):
                if c.get("enabled"):
                    if c.get("level_decimal", 0) > 0:
                        decimal_non_zero += 1
                    enabled_charts.append((m["id"], c["diff_idx"], m.get("name", "")))

        # 4. Stress test chuni_chart_load across ALL enabled charts
        t_chart0 = time.perf_counter()
        chart_passed = 0
        chart_failures = []
        opts_bytes = b"{}"
        for mid, diff_idx, mname in enabled_charts:
            c_json, c_err = take_json(
                dll, dll.chuni_chart_load(h_vfs, mid, diff_idx, opts_bytes)
            )
            if c_err or not c_json:
                chart_failures.append({"music_id": mid, "diff_idx": diff_idx, "name": mname, "error": c_err})
            else:
                chart_passed += 1
        chart_sec = round(time.perf_counter() - t_chart0, 3)

        # 5. Image decode test: 60 jackets + dds/chu_notes_holdjoint_v10.dds + ddsImage/ + stage/
        img_paths = []
        for m in catalog[:60]:
            if m.get("jaket_rel_path"):
                img_paths.append(m["jaket_rel_path"])
        img_paths.append("dds/chu_notes_holdjoint_v10.dds")

        # Find one ddsImage and one stage file from disk paths under A000
        a000_root = Path(r"E:\Game\mate\data\A000")
        dds_img_sample = next((a000_root / "ddsImage").rglob("*.dds"), None)
        if dds_img_sample:
            img_paths.append(dds_img_sample.relative_to(a000_root).as_posix())
        stage_sample = next((a000_root / "stage").rglob("*.dds"), None)
        if stage_sample:
            img_paths.append(stage_sample.relative_to(a000_root).as_posix())

        img_passed = 0
        img_failures = []
        for rel in img_paths:
            w = c_uint32(0)
            h = c_uint32(0)
            blen = c_size_t(0)
            ptr = dll.chuni_media_decode_image(
                h_vfs, rel.encode("utf-8"), byref(w), byref(h), byref(blen)
            )
            if not ptr:
                err_s = dll.chuni_last_error()
                img_failures.append({"path": rel, "error": err_s.decode("utf-8", errors="replace") if err_s else "NULL"})
                continue
            try:
                buf = ctypes.string_at(ptr, blen.value)
                expected_len = w.value * h.value * 4
                if w.value == 0 or h.value == 0 or blen.value != expected_len or not any(buf[:min(4096, len(buf))]):
                    img_failures.append({"path": rel, "error": f"invalid rgba w={w.value} h={h.value} len={blen.value}"})
                else:
                    img_passed += 1
            finally:
                dll.chuni_buffer_free(ptr, blen.value)

        # 6. Audio transcode test on 5 CueFiles
        cue_ids = []
        seen_cues = set()
        for m in catalog:
            cid = m.get("cue_id", -1)
            if cid > 0 and cid not in seen_cues:
                seen_cues.add(cid)
                cue_ids.append(cid)
                if len(cue_ids) >= 5:
                    break

        audio_passed = 0
        audio_failures = []
        audio_details = []
        for cid in cue_ids:
            out_wav = temp_dir / f"cue_{cid}.wav"
            rc = dll.chuni_media_transcode_audio_to_path(
                h_vfs, cid, str(out_wav).encode("utf-8")
            )
            if rc != 0 or not out_wav.exists() or out_wav.stat().st_size <= 44:
                err_s = dll.chuni_last_error()
                audio_failures.append({"cue_id": cid, "rc": rc, "error": err_s.decode("utf-8", errors="replace") if err_s else "failed"})
            else:
                head = out_wav.read_bytes()[:12]
                if head[:4] != b"RIFF" or head[8:12] != b"WAVE":
                    audio_failures.append({"cue_id": cid, "error": f"invalid wav header {head!r}"})
                else:
                    audio_passed += 1
                    audio_details.append({"cue_id": cid, "wav_bytes": out_wav.stat().st_size})

        # 7. Negative cue_id SFX WAV export verification
        sfx_cues = [-1, -2, -3]
        sfx_passed = 0
        sfx_failures = []
        sfx_details = []
        for scid in sfx_cues:
            out_wav = temp_dir / f"sfx_{scid}.wav"
            rc = dll.chuni_media_transcode_audio_to_path(
                h_vfs, scid, str(out_wav).encode("utf-8")
            )
            if rc != 0 or not out_wav.exists() or out_wav.stat().st_size <= 44:
                err_s = dll.chuni_last_error()
                sfx_failures.append({"cue_id": scid, "rc": rc, "error": err_s.decode("utf-8", errors="replace") if err_s else "failed"})
            else:
                head = out_wav.read_bytes()[:12]
                if head[:4] != b"RIFF" or head[8:12] != b"WAVE":
                    sfx_failures.append({"cue_id": scid, "error": f"invalid wav header {head!r}"})
                else:
                    sfx_passed += 1
                    sfx_details.append({"cue_id": scid, "wav_bytes": out_wav.stat().st_size})

        # 8. Real chart session replay (music_id=3, diff_idx=0) using real JudgeTiming.ini
        ini_text = Path(r"E:\Game\mate\bin\JudgeTiming.ini").read_text(encoding="utf-8", errors="replace")
        # Parse TAP.EASY / EXT.EASY / MINE 60fps frames -> ms (1000/60)
        FRAME_MS = 1000.0 / 60.0
        ini_sections = {}
        cur_sec = None
        for line in ini_text.splitlines():
            s = line.strip()
            if not s or s.startswith(";") or s.startswith("#"):
                continue
            if s.startswith("[") and s.endswith("]"):
                cur_sec = s[1:-1].strip()
                ini_sections.setdefault(cur_sec, {})
            elif "=" in s and cur_sec:
                k, v = s.split("=", 1)
                try:
                    ini_sections[cur_sec][k.strip()] = float(v.strip())
                except ValueError:
                    pass

        tap_sec = ini_sections.get("TAP.EASY", {})
        ext_sec = ini_sections.get("EXT.EASY", {})
        mine_sec = ini_sections.get("MINE", {})
        tap_win = {
            "justice_critical": abs(tap_sec.get("LATE_JCR", 2.0)) * FRAME_MS,
            "justice": abs(tap_sec.get("LATE_JUS", 4.0)) * FRAME_MS,
            "attack": abs(tap_sec.get("LATE_ATK", 6.0)) * FRAME_MS,
            "miss": abs(tap_sec.get("LATE_MIS", 6.0)) * FRAME_MS,
        }
        ext_win = {
            "justice_critical": abs(ext_sec.get("LATE_JCR", 6.0)) * FRAME_MS,
            "justice": abs(ext_sec.get("LATE_JUS", 6.0)) * FRAME_MS,
            "attack": abs(ext_sec.get("LATE_ATK", 6.0)) * FRAME_MS,
            "miss": abs(ext_sec.get("LATE_MIS", 6.0)) * FRAME_MS,
        }
        mine_win = {
            "justice_critical": abs(mine_sec.get("NG", 2.1)) * FRAME_MS,
            "justice": abs(mine_sec.get("NG", 2.1)) * FRAME_MS,
            "attack": abs(mine_sec.get("NG", 2.1)) * FRAME_MS,
            "miss": abs(mine_sec.get("NG", 2.1)) * FRAME_MS,
        }
        judge_cfg = {
            "tap": tap_win,
            "ex_tap": ext_win,
            "flick": {"justice_critical": 50.0, "justice": 83.333, "attack": 116.667, "miss": 150.0},
            "hold": tap_win,
            "slide": tap_win,
            "air": {"justice_critical": 66.667, "justice": 100.0, "attack": 133.333, "miss": 166.667},
            "air_action": {"justice_critical": 66.667, "justice": 100.0, "attack": 133.333, "miss": 166.667},
            "mine": mine_win,
            "audio_offset_ms": 0.0,
            "judge_offset_ms": 0.0,
            "lane_tolerance_half_units": 1,
            "skill_gauge_mode": "normal",
        }

        chart3, c3_err = take_json(dll, dll.chuni_chart_load(h_vfs, 3, 0, b"{}"))
        if c3_err or not chart3:
            raise RuntimeError(f"chart_load(3, 0) failed: {c3_err}")
        h_sess = dll.chuni_session_create(
            json.dumps(chart3).encode("utf-8"),
            json.dumps(judge_cfg).encode("utf-8"),
        )
        if h_sess <= 0:
            raise RuntimeError(f"session_create failed: {dll.chuni_last_error()}")
        try:
            # Step through chart holding all 32 slider zones & air
            dur_ms = float(chart3.get("duration_ms", 60000.0))
            t_cur = 0.0
            while t_cur <= dur_ms + 500.0:
                step_out, s_err = take_json(dll, dll.chuni_session_step(h_sess, t_cur, 0xFFFFFFFF, 0x3F, 1))
                if s_err:
                    raise RuntimeError(f"session_step failed: {s_err}")
                t_cur += 16.6667
            sess_res, r_err = take_json(dll, dll.chuni_session_result(h_sess))
            if r_err or not sess_res:
                raise RuntimeError(f"session_result failed: {r_err}")
        finally:
            dll.chuni_session_destroy(h_sess)

    finally:
        dll.chuni_vfs_unmount(h_vfs)

    total_sec = round(time.perf_counter() - t0, 3)
    report = {
        "dll_path": str(DLL_PATH),
        "a000_only_music_count": a000_ver.get("music_count"),
        "full_mount_sec": mount_sec,
        "full_version_info": ver_info,
        "catalog_count": len(catalog),
        "decimal_non_zero_charts": decimal_non_zero,
        "translated_music_entries": translated_genres_or_titles,
        "charts": {
            "total_enabled": len(enabled_charts),
            "passed": chart_passed,
            "failed": len(chart_failures),
            "pass_rate_pct": round(100.0 * chart_passed / len(enabled_charts), 4) if enabled_charts else 0.0,
            "elapsed_sec": chart_sec,
            "failures_sample": chart_failures[:20],
        },
        "images": {
            "total_tested": len(img_paths),
            "passed": img_passed,
            "failed": len(img_failures),
            "failures": img_failures,
        },
        "audio": {
            "total_tested": len(cue_ids),
            "passed": audio_passed,
            "failed": len(audio_failures),
            "details": audio_details,
            "failures": audio_failures,
        },
        "sfx_audio": {
            "total_tested": len(sfx_cues),
            "passed": sfx_passed,
            "failed": len(sfx_failures),
            "details": sfx_details,
            "failures": sfx_failures,
        },
        "session_replay": {
            "music_id": 3,
            "diff_idx": 0,
            "total_notes": sess_res.get("total_notes"),
            "score": sess_res.get("score"),
            "rank": sess_res.get("rank"),
            "single_rating": sess_res.get("single_rating"),
        },
        "total_elapsed_sec": total_sec,
    }

    tmp_report = REPORT_PATH.with_suffix(".json.tmp")
    tmp_report.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    os.replace(tmp_report, REPORT_PATH)
    print(json.dumps({
        "a000_music_count": report["a000_only_music_count"],
        "catalog_count": report["catalog_count"],
        "charts": f"{chart_passed}/{len(enabled_charts)} ({report['charts']['pass_rate_pct']}%)",
        "images": f"{img_passed}/{len(img_paths)}",
        "audio": f"{audio_passed}/{len(cue_ids)}",
        "sfx": f"{sfx_passed}/{len(sfx_cues)}",
        "session_score": sess_res.get("score"),
        "elapsed_sec": total_sec,
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()
