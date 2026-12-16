#!/usr/bin/env python3
"""
Clean-room read-only corpus audit script for CHUNITHM plaintext assets.
Strictly reads only plaintext (.xml, .c2s, .ini, .conf, .txt), DDS 148-byte headers,
and CueFile audio 4-byte magic headers across A000, A001, and A900.
"""

import json
import os
import struct
import xml.etree.ElementTree as ET
from collections import Counter, defaultdict
from pathlib import Path

LAYERS = [
    ("A000", Path(r"E:\Game\mate\data\A000")),
    ("A001", Path(r"E:\Game\mate\bin\option\A001")),
    ("A900", Path(r"E:\Game\mate\bin\option\A900")),
]

BIN_DIR = Path(r"E:\Game\mate\bin")
OUTPUT_PATH = Path(r"E:\ChuniPort\core-sdk\specs\corpus_audit.json")

DXGI_FORMAT_NAMES = {
    0: "UNKNOWN",
    28: "R8G8B8A8_UNORM",
    29: "R8G8B8A8_UNORM_SRGB",
    71: "BC1_UNORM",
    72: "BC1_UNORM_SRGB",
    74: "BC2_UNORM",
    75: "BC2_UNORM_SRGB",
    77: "BC3_UNORM",
    78: "BC3_UNORM_SRGB",
    87: "B8G8R8A8_UNORM",
    91: "B8G8R8A8_UNORM_SRGB",
    98: "BC7_UNORM",
    99: "BC7_UNORM_SRGB",
}

KNOWN_C2S_HEADERS = {
    "VERSION", "MUSIC", "SEQUENCEID", "DIFFICULT", "LEVEL", "CREATOR",
    "BPM_DEF", "MET_DEF", "RESOLUTION", "CLK_DEF", "PROGJUDGE_BPM",
    "PROGJUDGE_AER", "TUTORIAL",
}


def detect_encoding_and_read_text(path: Path):
    raw = path.read_bytes()
    enc = "utf-8"
    if raw.startswith(b"\xef\xbb\xbf"):
        enc = "utf-8-sig"
    elif b"encoding=" in raw[:120].lower():
        head = raw[:120].decode("ascii", errors="ignore").lower()
        if "shift_jis" in head or "shift-jis" in head:
            enc = "cp932"
    try:
        return raw.decode(enc), enc, None
    except UnicodeDecodeError:
        try:
            return raw.decode("cp932"), "cp932-fallback", None
        except UnicodeDecodeError as e:
            return raw.decode("utf-8", errors="replace"), "utf-8-replace", str(e)


def parse_data_conf(layer_name: str, layer_path: Path):
    conf_path = layer_path / "data.conf"
    if not conf_path.exists():
        return {"exists": False, "path": str(conf_path)}
    text, enc, err = detect_encoding_and_read_text(conf_path)
    info = {"exists": True, "path": str(conf_path), "encoding": enc, "fields": {}}
    section = None
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("#") or s.startswith(";"):
            continue
        if s.startswith("[") and s.endswith("]"):
            section = s[1:-1].strip()
        elif "=" in s:
            k, v = s.split("=", 1)
            info["fields"][f"{section}.{k.strip()}" if section else k.strip()] = v.strip()
    return info


def scan_release_tags():
    tags_by_id = {}
    per_layer = {}
    for layer_name, layer_path in LAYERS:
        rt_dir = layer_path / "releaseTag"
        if not rt_dir.exists():
            per_layer[layer_name] = 0
            continue
        count = 0
        for xml_path in rt_dir.rglob("*.xml"):
            count += 1
            text, enc, err = detect_encoding_and_read_text(xml_path)
            try:
                root = ET.fromstring(text)
                tid = root.findtext("./name/id")
                tstr = root.findtext("./name/str")
                dname = root.findtext("./dataName")
                if tid is not None:
                    tags_by_id[int(tid)] = {
                        "id": int(tid),
                        "str": tstr,
                        "dataName": dname,
                        "layer": layer_name,
                    }
            except Exception:
                pass
        per_layer[layer_name] = count
    return {
        "per_layer_count": per_layer,
        "unique_count": len(tags_by_id),
        "tags_sample": sorted(tags_by_id.values(), key=lambda x: x["id"])[:20],
        "latest_tags": sorted(tags_by_id.values(), key=lambda x: x["id"])[-10:],
    }


def scan_music_xml():
    per_layer_counts = Counter()
    xml_encodings = Counter()
    xml_errors = []
    missing_fields = Counter()
    merged_music = {}
    overridden_ids = defaultdict(list)

    for layer_name, layer_path in LAYERS:
        music_dir = layer_path / "music"
        if not music_dir.exists():
            continue
        for xml_path in sorted(music_dir.glob("*/Music.xml")):
            per_layer_counts[layer_name] += 1
            text, enc, dec_err = detect_encoding_and_read_text(xml_path)
            xml_encodings[enc] += 1
            if dec_err:
                xml_errors.append({"path": str(xml_path), "error": f"decode: {dec_err}"})
            try:
                root = ET.fromstring(text)
            except Exception as e:
                xml_errors.append({"path": str(xml_path), "error": f"xml: {e}"})
                continue

            mid_text = root.findtext("./name/id")
            if mid_text is None:
                missing_fields["name/id"] += 1
                continue
            mid = int(mid_text)
            title = root.findtext("./name/str") or ""
            artist = root.findtext("./artistName/str") or ""
            disable_flag = (root.findtext("./disableFlag") or "false").lower() == "true"
            release_tag_id = root.findtext("./releaseTagName/id")
            release_tag_str = root.findtext("./releaseTagName/str")
            jacket_rel = root.findtext("./jaketFile/path")
            if not jacket_rel:
                missing_fields["jaketFile/path"] += 1
            cue_id = root.findtext("./cueFileName/id")
            we_tag_id = root.findtext("./worldsEndTagName/id")
            we_tag_str = root.findtext("./worldsEndTagName/str")
            star_dif = root.findtext("./starDifType")
            enable_ultima = (root.findtext("./enableUltima") or "false").lower() == "true"

            fumens = []
            for f in root.findall("./fumens/MusicFumenData"):
                ftype_id = f.findtext("./type/id")
                ftype_str = f.findtext("./type/str")
                ftype_data = f.findtext("./type/data")
                fenable = (f.findtext("./enable") or "false").lower() == "true"
                fpath = f.findtext("./file/path") or ""
                flevel = f.findtext("./level")
                fdec = f.findtext("./levelDecimal")
                if flevel is None:
                    missing_fields["fumen/level"] += 1
                if fdec is None:
                    missing_fields["fumen/levelDecimal"] += 1
                fumens.append({
                    "type_id": int(ftype_id) if ftype_id is not None else None,
                    "type_str": ftype_str,
                    "type_data": ftype_data,
                    "enable": fenable,
                    "file": fpath,
                    "level": int(flevel) if flevel is not None else 0,
                    "levelDecimal": int(fdec) if fdec is not None else 0,
                })

            record = {
                "id": mid,
                "layer": layer_name,
                "dir": str(xml_path.parent),
                "xml_path": str(xml_path),
                "dataName": root.findtext("./dataName") or "",
                "title": title,
                "artist": artist,
                "disableFlag": disable_flag,
                "releaseTagId": int(release_tag_id) if release_tag_id is not None else None,
                "releaseTagStr": release_tag_str,
                "jacketFile": jacket_rel,
                "cueFileId": int(cue_id) if cue_id is not None else None,
                "worldsEndTagId": int(we_tag_id) if we_tag_id is not None else -1,
                "worldsEndTagStr": we_tag_str,
                "starDifType": int(star_dif) if star_dif is not None else 0,
                "enableUltima": enable_ultima,
                "fumens": fumens,
            }
            if mid in merged_music:
                overridden_ids[mid].append(merged_music[mid]["layer"])
            merged_music[mid] = record

    # Compute distributions on merged_music
    disabled_count = sum(1 for m in merged_music.values() if m["disableFlag"])
    enabled_count = len(merged_music) - disabled_count
    we_musics = [
        {
            "id": m["id"],
            "title": m["title"],
            "worldsEndTagId": m["worldsEndTagId"],
            "worldsEndTagStr": m["worldsEndTagStr"],
            "starDifType": m["starDifType"],
            "disableFlag": m["disableFlag"],
            "layer": m["layer"],
        }
        for m in merged_music.values()
        if m["worldsEndTagId"] != -1 or m["starDifType"] != 0 or any(f["type_id"] == 5 for f in m["fumens"] if f["enable"])
    ]

    level_dist = defaultdict(Counter)
    constant_min = None
    constant_max = None
    enabled_charts_total = 0
    for m in merged_music.values():
        if m["disableFlag"]:
            continue
        for f in m["fumens"]:
            if not f["enable"]:
                continue
            enabled_charts_total += 1
            tid = f["type_id"]
            const = round(f["level"] + f["levelDecimal"] / 100.0, 2)
            level_dist[str(tid)][f"{const:.2f}"] += 1
            if f["level"] > 0:
                if constant_min is None or const < constant_min:
                    constant_min = const
                if constant_max is None or const > constant_max:
                    constant_max = const

    return merged_music, {
        "per_layer_xml_count": dict(per_layer_counts),
        "total_xml_scanned": sum(per_layer_counts.values()),
        "merged_unique_music_count": len(merged_music),
        "merged_enabled_music_count": enabled_count,
        "merged_disabled_music_count": disabled_count,
        "overridden_music_count": len(overridden_ids),
        "overridden_sample": {str(k): v for k, v in list(overridden_ids.items())[:15]},
        "enabled_charts_in_enabled_music": enabled_charts_total,
        "worlds_end_count": len(we_musics),
        "worlds_end_sample": we_musics[:10],
        "level_constant_range": {"min": constant_min, "max": constant_max},
        "level_dist_by_type_id": {k: dict(sorted(v.items())) for k, v in sorted(level_dist.items())},
        "xml_encodings": dict(xml_encodings),
        "missing_fields": dict(missing_fields),
        "xml_errors": xml_errors[:20],
    }


def scan_c2s_files(merged_music):
    versions = Counter()
    header_directives = Counter()
    opcodes = Counter()
    opcode_col_counts = defaultdict(set)
    opcode_samples = {}
    resolutions = Counter()
    encodings = Counter()

    anomalies = {
        "empty_lines_files": 0,
        "trailing_whitespace_lines": 0,
        "unexpected_lines": [],
        "decode_errors": [],
    }

    complexity_list = []
    total_c2s_scanned = 0

    # Map active c2s paths for reference
    active_c2s_map = {}
    for m in merged_music.values():
        mdir = Path(m["dir"])
        for f in m["fumens"]:
            if f["enable"] and f["file"]:
                active_c2s_map[str((mdir / f["file"]).resolve())] = (m["id"], m["title"], f["type_str"])

    for layer_name, layer_path in LAYERS:
        music_dir = layer_path / "music"
        if not music_dir.exists():
            continue
        for c2s_path in music_dir.glob("*/*.c2s"):
            total_c2s_scanned += 1
            text, enc, dec_err = detect_encoding_and_read_text(c2s_path)
            encodings[enc] += 1
            if dec_err:
                anomalies["decode_errors"].append({"path": str(c2s_path), "error": dec_err})

            has_empty = False
            bpm_cnt = 0
            met_cnt = 0
            sfl_cnt = 0
            dcm_cnt = 0
            dcs_cnt = 0
            note_cnt = 0

            for lineno, raw_line in enumerate(text.splitlines(), 1):
                if raw_line != raw_line.rstrip(" \t\r"):
                    anomalies["trailing_whitespace_lines"] += 1
                line = raw_line.strip()
                if not line:
                    has_empty = True
                    continue

                parts = line.split("\t")
                cmd = parts[0].strip()

                if cmd in KNOWN_C2S_HEADERS:
                    header_directives[cmd] += 1
                    if cmd == "VERSION":
                        versions["\t".join(parts[1:])] += 1
                    elif cmd == "RESOLUTION" and len(parts) >= 2:
                        try:
                            resolutions[int(parts[1])] += 1
                        except ValueError:
                            anomalies["unexpected_lines"].append(f"{c2s_path}:{lineno}: {line[:80]}")
                else:
                    opcodes[cmd] += 1
                    opcode_col_counts[cmd].add(len(parts))
                    if cmd not in opcode_samples:
                        opcode_samples[cmd] = line[:160]
                    if cmd == "BPM":
                        bpm_cnt += 1
                    elif cmd == "MET":
                        met_cnt += 1
                    elif cmd == "SFL":
                        sfl_cnt += 1
                    elif cmd == "DCM":
                        dcm_cnt += 1
                    elif cmd == "DCS":
                        dcs_cnt += 1
                    elif not cmd.startswith("T_"):
                        note_cnt += 1

            if has_empty:
                anomalies["empty_lines_files"] += 1

            tempo_score = bpm_cnt + met_cnt * 2 + sfl_cnt * 2 + dcm_cnt * 2 + dcs_cnt * 2
            if tempo_score > 0:
                resolved = str(c2s_path.resolve())
                meta = active_c2s_map.get(resolved)
                complexity_list.append({
                    "path": str(c2s_path),
                    "active_in_merged": meta is not None,
                    "music_id": meta[0] if meta else None,
                    "title": meta[1] if meta else None,
                    "diff": meta[2] if meta else None,
                    "score": tempo_score,
                    "BPM": bpm_cnt,
                    "MET": met_cnt,
                    "SFL": sfl_cnt,
                    "DCM": dcm_cnt,
                    "DCS": dcs_cnt,
                    "notes": note_cnt,
                })

    complexity_list.sort(key=lambda x: x["score"], reverse=True)
    # Prefer active charts in top 15, or overall top 15
    top_complex = complexity_list[:15]

    return {
        "total_c2s_scanned": total_c2s_scanned,
        "encodings": dict(encodings),
        "versions": dict(versions.most_common()),
        "resolutions": {str(k): v for k, v in sorted(resolutions.items())},
        "header_directives": dict(header_directives.most_common()),
        "opcodes": {
            k: {
                "count": v,
                "col_counts": sorted(opcode_col_counts[k]),
                "sample": opcode_samples[k],
            }
            for k, v in opcodes.most_common()
        },
        "complex_tempo_top15": top_complex,
        "anomalies": {
            "empty_lines_files": anomalies["empty_lines_files"],
            "trailing_whitespace_lines": anomalies["trailing_whitespace_lines"],
            "unexpected_lines_count": len(anomalies["unexpected_lines"]),
            "unexpected_lines_sample": anomalies["unexpected_lines"][:10],
            "decode_errors_count": len(anomalies["decode_errors"]),
        },
    }


def read_dds_header(path: Path):
    try:
        with path.open("rb") as f:
            data = f.read(148)
    except Exception as e:
        return {"error": str(e)}

    if len(data) < 128 or data[:4] != b"DDS ":
        return {"error": f"invalid_magic_or_short(len={len(data)})"}

    # DDS_HEADER starts at offset 4 (124 bytes)
    dwSize, dwFlags, dwHeight, dwWidth, dwPitchOrLinearSize, dwDepth, dwMipMapCount = struct.unpack_from("<7I", data, 4)
    # DDS_PIXELFORMAT starts at offset 4 + 72 = 76 (32 bytes)
    pf_size, pf_flags, pf_fourcc, pf_rgb_bits, pf_r, pf_g, pf_b, pf_a = struct.unpack_from("<2I4s5I", data, 76)

    fourcc_str = pf_fourcc.decode("ascii", errors="replace").rstrip("\x00")
    fmt_label = "UNKNOWN"
    dxgi_fmt = None

    if pf_flags & 0x4:  # DDPF_FOURCC
        if pf_fourcc == b"DX10" and len(data) >= 148:
            dxgi_fmt, res_dim, misc_flag, array_size, misc_flags2 = struct.unpack_from("<5I", data, 128)
            dxgi_name = DXGI_FORMAT_NAMES.get(dxgi_fmt, f"DXGI_{dxgi_fmt}")
            fmt_label = f"DX10:{dxgi_name}"
        else:
            fmt_label = fourcc_str or "FOURCC_EMPTY"
    elif pf_flags & 0x40:  # DDPF_RGB
        has_alpha = bool(pf_flags & 0x1)
        fmt_label = f"UNCOMPRESSED_{'RGBA' if has_alpha else 'RGB'}_{pf_rgb_bits}bit"
    else:
        fmt_label = f"OTHER_PF_FLAGS_0x{pf_flags:x}_{pf_rgb_bits}bit"

    return {
        "format": fmt_label,
        "width": dwWidth,
        "height": dwHeight,
        "mipMapCount": dwMipMapCount,
        "dxgiFormat": dxgi_fmt,
    }


def scan_dds_headers(merged_music):
    jacket_formats = Counter()
    jacket_dims = Counter()
    jacket_mips = Counter()
    jacket_missing = []
    jacket_errors = []

    for m in merged_music.values():
        jrel = m["jacketFile"]
        if not jrel:
            continue
        jpath = Path(m["dir"]) / jrel
        if not jpath.exists():
            # Fallback search in lower layers if overridden Music.xml points to base jacket
            found = None
            music_dirname = Path(m["dir"]).name
            for _, lpath in reversed(LAYERS):
                cand = lpath / "music" / music_dirname / jrel
                if cand.exists():
                    found = cand
                    break
            if found is None:
                jacket_missing.append({"id": m["id"], "jacket": jrel, "dir": m["dir"]})
                continue
            jpath = found

        info = read_dds_header(jpath)
        if "error" in info:
            jacket_errors.append({"path": str(jpath), "error": info["error"]})
        else:
            jacket_formats[info["format"]] += 1
            jacket_dims[f"{info['width']}x{info['height']}"] += 1
            jacket_mips[str(info["mipMapCount"])] += 1

    # Sample ddsImage across layers (up to 300 files)
    dds_img_formats = Counter()
    dds_img_dims = Counter()
    dds_img_sampled = 0
    for layer_name, layer_path in LAYERS:
        dimg_dir = layer_path / "ddsImage"
        if not dimg_dir.exists():
            continue
        for dds_path in dimg_dir.rglob("*.dds"):
            if dds_img_sampled >= 300:
                break
            info = read_dds_header(dds_path)
            dds_img_sampled += 1
            if "error" not in info:
                dds_img_formats[info["format"]] += 1
                dds_img_dims[f"{info['width']}x{info['height']}"] += 1

    return {
        "jackets_checked": sum(jacket_formats.values()),
        "jackets_missing_count": len(jacket_missing),
        "jackets_missing_sample": jacket_missing[:10],
        "jackets_errors": jacket_errors[:10],
        "jacket_formats": dict(jacket_formats.most_common()),
        "jacket_dimensions": dict(jacket_dims.most_common()),
        "jacket_mipmap_counts": dict(jacket_mips.most_common()),
        "ddsImage_sampled_count": dds_img_sampled,
        "ddsImage_formats": dict(dds_img_formats.most_common()),
        "ddsImage_dimensions_top15": dict(dds_img_dims.most_common(15)),
    }


def scan_cue_files():
    per_layer = Counter()
    merged_cues = {}
    ext_counts = Counter()
    magic_counts = Counter()
    missing_audio = 0

    for layer_name, layer_path in LAYERS:
        cue_dir = layer_path / "cueFile"
        if not cue_dir.exists():
            continue
        for xml_path in cue_dir.glob("*/CueFile.xml"):
            per_layer[layer_name] += 1
            text, _, _ = detect_encoding_and_read_text(xml_path)
            try:
                root = ET.fromstring(text)
            except Exception:
                continue
            cid_text = root.findtext("./name/id")
            if cid_text is None:
                continue
            cid = int(cid_text)
            acb_rel = root.findtext("./acbFile/path") or ""
            awb_rel = root.findtext("./awbFile/path") or ""
            merged_cues[cid] = {
                "id": cid,
                "layer": layer_name,
                "dir": xml_path.parent,
                "acb": acb_rel,
                "awb": awb_rel,
            }

    for c in merged_cues.values():
        for key in ("acb", "awb"):
            rel = c[key]
            if not rel:
                continue
            fpath = c["dir"] / rel
            ext_counts[fpath.suffix.lower()] += 1
            if not fpath.exists():
                missing_audio += 1
                continue
            try:
                with fpath.open("rb") as f:
                    magic = f.read(4)
                magic_hex = magic.hex()
                if magic == b"@UTF":
                    label = "@UTF (CRI ACB)"
                elif magic == b"AFS2":
                    label = "AFS2 (CRI AWB)"
                elif magic == b"RIFF":
                    label = "RIFF (WAV)"
                elif magic == b"OggS":
                    label = "OggS (OGG)"
                else:
                    label = f"0x{magic_hex}"
                magic_counts[label] += 1
            except Exception:
                magic_counts["READ_ERROR"] += 1

    return {
        "per_layer_xml_count": dict(per_layer),
        "merged_unique_cue_count": len(merged_cues),
        "audio_extensions": dict(ext_counts.most_common()),
        "audio_magic_headers": dict(magic_counts.most_common()),
        "missing_audio_files": missing_audio,
    }


def summarize_ini(path: Path, redact_values=True):
    if not path.exists():
        return {"exists": False}
    text, enc, _ = detect_encoding_and_read_text(path)
    sections = defaultdict(list)
    cur = "ROOT"
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith(";") or s.startswith("#"):
            continue
        if s.startswith("[") and s.endswith("]"):
            cur = s[1:-1].strip()
        elif "=" in s:
            k, _ = s.split("=", 1)
            sections[cur].append(k.strip())
    return {
        "exists": True,
        "encoding": enc,
        "section_count": len(sections),
        "sections": {k: v for k, v in sections.items()},
    }


def summarize_configs():
    trans_path = BIN_DIR / "chusan_trans.txt"
    trans_summary = {"exists": trans_path.exists()}
    if trans_path.exists():
        text, enc, _ = detect_encoding_and_read_text(trans_path)
        lines = [l for l in text.splitlines() if l.strip()]
        trans_summary.update({
            "encoding": enc,
            "non_empty_lines": len(lines),
            "delimiter": "|" if any("|" in l for l in lines) else "unknown",
        })

    felica_path = BIN_DIR / "DEVICE" / "felica.txt"
    felica_summary = {"exists": felica_path.exists()}
    if felica_path.exists():
        text, enc, _ = detect_encoding_and_read_text(felica_path)
        lines = [l.strip() for l in text.splitlines() if l.strip()]
        felica_summary.update({
            "encoding": enc,
            "line_count": len(lines),
            "line_lengths": [len(l) for l in lines],
            "format": "hex_access_code_redacted" if lines and all(c in "0123456789abcdefABCDEF" for c in lines[0]) else "text_redacted",
        })

    return {
        "chusan_trans": trans_summary,
        "JudgeTiming_ini": summarize_ini(BIN_DIR / "JudgeTiming.ini"),
        "segatools_ini": summarize_ini(BIN_DIR / "segatools.ini"),
        "felica_txt": felica_summary,
    }


def main():
    layers_info = {name: parse_data_conf(name, path) for name, path in LAYERS}
    release_tags = scan_release_tags()
    merged_music, music_summary = scan_music_xml()
    c2s_summary = scan_c2s_files(merged_music)
    dds_summary = scan_dds_headers(merged_music)
    cue_summary = scan_cue_files()
    configs_summary = summarize_configs()

    result = {
        "layers": layers_info,
        "release_tags": release_tags,
        "music_xml": music_summary,
        "c2s": c2s_summary,
        "dds": dds_summary,
        "cue_files": cue_summary,
        "configs": configs_summary,
    }

    OUTPUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = OUTPUT_PATH.with_suffix(".json.tmp")
    tmp_path.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    os.replace(tmp_path, OUTPUT_PATH)
    print(f"Wrote {OUTPUT_PATH} ({OUTPUT_PATH.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
