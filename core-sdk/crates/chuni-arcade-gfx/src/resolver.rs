use crate::afb::AfbArchive;
use crate::dds_util::detect_dds_pixel_format;
use crate::svo::{SvoArchive, SvoMeshRenderOpts};
use crate::uvc::UvcTable;
use crate::{apply_luma_to_alpha, crop_decoded_rgba, ArcadeGfxManifest, SpriteCropSpec};
use chuni_media_img::{decode_image_bytes, DecodedRgba};
use chuni_types::{ChuniError, ChuniResult};
use serde::{Deserialize, Serialize};

/// Canonical route definition for a `sprite://arcade/<semantic_key>` asset.
#[derive(Debug, Clone)]
pub struct CanonicalSpriteRoute {
    pub semantic_key: String,
    pub source_uri: String,
    pub kit: String,
    pub png_rel_path: String,
}

#[derive(Debug, Clone, Default)]
struct ParsedFragment {
    crop: Option<SpriteCropSpec>,
    uvc_override: Option<(Option<String>, String)>, // (optional uvc_stem, entry_name_or_idx)
    mesh: Option<bool>,                             // Some(mirror_x)
    luma_alpha: bool,
    tex_override: Option<String>,
}

fn parse_fragment(frag: &str) -> ChuniResult<ParsedFragment> {
    let mut out = ParsedFragment::default();
    if frag.trim().is_empty() {
        return Ok(out);
    }
    for part in frag.split('&') {
        let token = part.trim();
        if token.is_empty() {
            continue;
        }
        let (key, val) = match token.split_once('=') {
            Some((k, v)) => (k.trim().to_ascii_lowercase(), Some(v.trim())),
            None => (token.to_ascii_lowercase(), None),
        };
        match key.as_str() {
            "crop" => {
                let v = val.ok_or_else(|| {
                    ChuniError::InvalidArg("missing value for #crop=x,y,w,h".to_string())
                })?;
                let nums: Vec<u32> = v
                    .split(',')
                    .map(|s| {
                        s.trim().parse::<u32>().map_err(|_| {
                            ChuniError::InvalidArg(format!("invalid u32 in #crop={v}"))
                        })
                    })
                    .collect::<ChuniResult<_>>()?;
                if nums.len() != 4 {
                    return Err(ChuniError::InvalidArg(format!(
                        "#crop expects 4 values (x,y,w,h), got {}",
                        nums.len()
                    )));
                }
                out.crop = Some(SpriteCropSpec::PixelRect {
                    x: nums[0],
                    y: nums[1],
                    w: nums[2],
                    h: nums[3],
                });
            }
            "uv" => {
                let v = val.ok_or_else(|| {
                    ChuniError::InvalidArg("missing value for #uv=u0,v0,u1,v1".to_string())
                })?;
                let nums: Vec<f32> = v
                    .split(',')
                    .map(|s| {
                        s.trim().parse::<f32>().map_err(|_| {
                            ChuniError::InvalidArg(format!("invalid f32 in #uv={v}"))
                        })
                    })
                    .collect::<ChuniResult<_>>()?;
                if nums.len() != 4 {
                    return Err(ChuniError::InvalidArg(format!(
                        "#uv expects 4 values (u0,v0,u1,v1), got {}",
                        nums.len()
                    )));
                }
                out.crop = Some(SpriteCropSpec::UvRect {
                    u0: nums[0],
                    v0: nums[1],
                    u1: nums[2],
                    v1: nums[3],
                });
            }
            "tile" => {
                let v = val.ok_or_else(|| {
                    ChuniError::InvalidArg("missing value for #tile=COLSxROWS:FRAME".to_string())
                })?;
                let (grid_str, frame_str) = v.split_once(':').ok_or_else(|| {
                    ChuniError::InvalidArg(format!("#tile expects COLSxROWS:FRAME, got '{v}'"))
                })?;
                let (cols_str, rows_str) = grid_str
                    .split_once('x')
                    .or_else(|| grid_str.split_once('X'))
                    .ok_or_else(|| {
                        ChuniError::InvalidArg(format!("#tile expects COLSxROWS, got '{grid_str}'"))
                    })?;
                let cols = cols_str.trim().parse::<u32>().map_err(|_| {
                    ChuniError::InvalidArg(format!("invalid cols in #tile={v}"))
                })?;
                let rows = rows_str.trim().parse::<u32>().map_err(|_| {
                    ChuniError::InvalidArg(format!("invalid rows in #tile={v}"))
                })?;
                let frame_idx = frame_str.trim().parse::<u32>().map_err(|_| {
                    ChuniError::InvalidArg(format!("invalid frame in #tile={v}"))
                })?;
                out.crop = Some(SpriteCropSpec::GridTile {
                    cols,
                    rows,
                    frame_idx,
                });
            }
            "uvc" => {
                let v = val.ok_or_else(|| {
                    ChuniError::InvalidArg("missing value for #uvc=<glyph>".to_string())
                })?;
                if let Some((left, right)) = v.split_once(':') {
                    // Distinguish "<uvc_stem>:<glyph>" vs "<channel_idx>:<frame_idx>"
                    if left.trim().parse::<usize>().is_ok() {
                        out.uvc_override = Some((None, v.to_string()));
                    } else {
                        out.uvc_override = Some((Some(left.trim().to_string()), right.trim().to_string()));
                    }
                } else {
                    out.uvc_override = Some((None, v.to_string()));
                }
            }
            "mesh" => {
                let mirror_x = match val {
                    None | Some("1") | Some("true") => false,
                    Some("mirror_x") | Some("mirror") => true,
                    Some("0") | Some("false") => {
                        out.mesh = None;
                        continue;
                    }
                    Some(other) => {
                        return Err(ChuniError::InvalidArg(format!(
                            "unsupported #mesh value '{other}'"
                        )));
                    }
                };
                out.mesh = Some(mirror_x);
            }
            "luma_alpha" => {
                let enabled = match val {
                    None | Some("1") | Some("true") => true,
                    Some("0") | Some("false") => false,
                    Some(other) => {
                        return Err(ChuniError::InvalidArg(format!(
                            "unsupported #luma_alpha value '{other}'"
                        )));
                    }
                };
                out.luma_alpha = enabled;
            }
            "tex" => {
                let v = val.ok_or_else(|| {
                    ChuniError::InvalidArg("missing value for #tex=<path_or_uri>".to_string())
                })?;
                out.tex_override = Some(v.to_string());
            }
            other => {
                return Err(ChuniError::InvalidArg(format!(
                    "unsupported sprite URI fragment modifier '#{other}'"
                )));
            }
        }
    }
    Ok(out)
}

fn read_vfs_any<F>(read_vfs_bytes: &F, candidates: &[String]) -> ChuniResult<Vec<u8>>
where
    F: Fn(&str) -> ChuniResult<Vec<u8>>,
{
    let mut last_err: Option<ChuniError> = None;
    for path in candidates {
        match read_vfs_bytes(path) {
            Ok(bytes) => return Ok(bytes),
            Err(e) => last_err = Some(e),
        }
    }
    Err(last_err.unwrap_or_else(|| {
        ChuniError::NotFound(format!("none of VFS candidates found: {candidates:?}"))
    }))
}

fn read_svo_bytes<F>(stem: &str, read_vfs_bytes: &F) -> ChuniResult<Vec<u8>>
where
    F: Fn(&str) -> ChuniResult<Vec<u8>>,
{
    let clean = stem.trim().trim_start_matches('/');
    let with_ext = if clean.to_ascii_lowercase().ends_with(".svo") {
        clean.to_string()
    } else {
        format!("{clean}.svo")
    };
    let mut candidates = Vec::new();
    if with_ext.contains('/') {
        candidates.push(with_ext.clone());
    }
    candidates.push(format!("svo/{with_ext}"));
    if !with_ext.contains('/') {
        candidates.push(with_ext);
    }
    read_vfs_any(read_vfs_bytes, &candidates)
}

fn read_afb_bytes<F>(stem: &str, read_vfs_bytes: &F) -> ChuniResult<Vec<u8>>
where
    F: Fn(&str) -> ChuniResult<Vec<u8>>,
{
    let clean = stem.trim().trim_start_matches('/');
    let with_ext = if clean.to_ascii_lowercase().ends_with(".afb") {
        clean.to_string()
    } else {
        format!("{clean}.afb")
    };
    let mut candidates = Vec::new();
    if with_ext.contains('/') {
        candidates.push(with_ext.clone());
        if !with_ext.starts_with("A000/") {
            candidates.push(format!("A000/{with_ext}"));
        }
        candidates.push(format!("acroarts/{with_ext}"));
    } else {
        candidates.push(format!("acroarts/{with_ext}"));
        candidates.push(with_ext);
    }
    read_vfs_any(read_vfs_bytes, &candidates)
}

fn read_uvc_bytes<F>(stem: &str, read_vfs_bytes: &F) -> ChuniResult<Vec<u8>>
where
    F: Fn(&str) -> ChuniResult<Vec<u8>>,
{
    let clean = stem.trim().trim_start_matches('/');
    let with_ext = if clean.to_ascii_lowercase().ends_with(".uvc") {
        clean.to_string()
    } else {
        format!("{clean}.uvc")
    };
    let mut candidates = Vec::new();
    if with_ext.contains('/') {
        candidates.push(with_ext.clone());
    }
    candidates.push(format!("uvc/{with_ext}"));
    if !with_ext.contains('/') {
        candidates.push(with_ext);
    }
    read_vfs_any(read_vfs_bytes, &candidates)
}

/// Canonical paired base texture URI for standalone `data/uvc/*.uvc` files (Section 5.2.3).
fn canonical_uvc_base_texture_uri(uvc_stem: &str) -> Option<&'static str> {
    let lower = uvc_stem
        .trim()
        .trim_end_matches(".uvc")
        .trim_end_matches(".UVC")
        .to_ascii_lowercase();
    match lower.as_str() {
        "chu_mark_number_v10" | "chu_mark_number_countup_v10" => {
            Some("sprite://afb/chu_count_combo/chu_count_number_combo_v110")
        }
        "ntt_dmg" => Some("sprite://svo/ntt_dmg_04/chu_notes_dnt_birief01_v110"),
        "ntt_extap_nml" => Some("sprite://svo/ntt_extap_04/chu_notes_chara_effect_v110"),
        "ntt_ahact" => Some("sprite://svo/ntt_ahact_04/ntt_ahact_eff"),
        "ntt_ahsdw" => Some("sprite://svo/ntt_ahsdw_04/chu_notes_airhold_ring_wall_v110"),
        "ntt_airlad" => Some("sprite://svo/ntt_airlad_04/ntt_airlad_effEx"),
        "ntt_airup" => Some("sprite://svo/ntt_airup_04/ntt_airup_00"),
        _ => None,
    }
}

/// Supported track barline / notesfield line colors (10 colors in `data/svo/`).
pub const TRACK_LINE_COLORS: [&str; 10] = [
    "blue", "green", "navy", "olive", "orange", "purple", "red", "skyblue", "white", "yellow",
];

/// Exact 1px edge-trimmed uniform cell crops for `chu_count_number_red_v110.dds` (2048x128).
const CHAIN_DIGIT_CROPS: [(u32, u32, u32, u32); 10] = [
    (1, 0, 204, 128),
    (205, 0, 205, 128),
    (410, 0, 204, 128),
    (614, 0, 205, 128),
    (819, 0, 205, 128),
    (1024, 0, 205, 128),
    (1229, 0, 205, 128),
    (1434, 0, 204, 128),
    (1638, 0, 205, 128),
    (1843, 0, 204, 128),
];

/// Map a width suffix `01..=16` to the canonical ExTAP base texture name inside `ntt_extap_NN.svo`.
fn extap_base_tex_name(w: u32) -> &'static str {
    match w {
        1 => "chu_notes_chara_16_v110",
        2 => "chu_notes_chara_08_v110",
        3 => "chu_notes_chara_05_v110",
        4 => "chu_notes_chara_04_v110",
        5 | 6 => "ntt_extap_06",
        7 | 8 => "chu_notes_chara_02_v110",
        9..=16 => "chu_notes_chara_01_v110",
        _ => "0",
    }
}

/// Map a width suffix `01..=16` to the canonical Damage base texture name inside `ntt_dmg_NN.svo`.
fn dmg_base_tex_name(w: u32) -> &'static str {
    match w {
        1 => "chu_notes_dmg_16_v110",
        2 => "chu_notes_dmg_08_v110",
        3 => "chu_notes_dmg_05_v110",
        4 => "chu_notes_dmg_04_v110",
        5 | 6 => "ntt_dmg_06",
        7 | 8 => "chu_notes_dmg_02_v110",
        9..=16 => "chu_notes_dmg_01_v110",
        _ => "0",
    }
}

/// Return the full ordered list of canonical sprites exported into `E:/ChuniPort/dist/extracted_ui_kit/`.
pub fn canonical_export_catalog() -> Vec<CanonicalSpriteRoute> {
    let mut list = Vec::new();
    let mut add = |key: &str, src: &str, kit: &str, rel: &str| {
        list.push(CanonicalSpriteRoute {
            semantic_key: key.to_string(),
            source_uri: src.to_string(),
            kit: kit.to_string(),
            png_rel_path: rel.to_string(),
        });
    };

    // ==================== Kit A: Notes ====================
    add("note/tap", "sprite://svo/ntt_tap_04/0", "notes", "notes/note_tap_w04.png");
    for w in [1u32, 2, 8, 16] {
        add(
            &format!("note/tap/w{w:02}"),
            &format!("sprite://svo/ntt_tap_{w:02}/0"),
            "notes",
            &format!("notes/note_tap_w{w:02}.png"),
        );
    }

    add(
        "note/extap",
        "sprite://svo/ntt_extap_04/chu_notes_chara_04_v110",
        "notes",
        "notes/note_extap_w04.png",
    );
    for w in [1u32, 2, 8, 16] {
        add(
            &format!("note/extap/w{w:02}"),
            &format!("sprite://svo/ntt_extap_{w:02}/{}", extap_base_tex_name(w)),
            "notes",
            &format!("notes/note_extap_w{w:02}.png"),
        );
    }
    add(
        "note/extap_effect",
        "sprite://svo/ntt_extap_04/chu_notes_chara_effect_v110",
        "notes",
        "notes/note_extap_effect.png",
    );

    add(
        "note/flick",
        "sprite://svo/ntt_flick_04/0",
        "notes",
        "notes/note_flick_w04.png",
    );
    for w in [1u32, 2, 8, 16] {
        add(
            &format!("note/flick/w{w:02}"),
            &format!("sprite://svo/ntt_flick_{w:02}/0"),
            "notes",
            &format!("notes/note_flick_w{w:02}.png"),
        );
    }

    add("note/hold", "sprite://svo/ntt_hold_04/0", "notes", "notes/note_hold_w04.png");
    add(
        "note/hold_end",
        "sprite://svo/ntt_holdend_04/0",
        "notes",
        "notes/note_hold_end_w04.png",
    );
    add(
        "note/hold_ribbon",
        "dds/chu_notes_holdjoint_v10.dds",
        "notes",
        "notes/note_hold_ribbon.png",
    );

    add("note/slide", "sprite://svo/ntt_slide_04/0", "notes", "notes/note_slide_w04.png");
    add(
        "note/slide_end",
        "sprite://svo/ntt_slideend_04/0",
        "notes",
        "notes/note_slide_end_w04.png",
    );
    add(
        "note/slide_ribbon",
        "dds/chu_notes_slidejoint_v10.dds",
        "notes",
        "notes/note_slide_ribbon.png",
    );
    add(
        "note/slide_line",
        "dds/chu_notes_slide_line_v10.dds",
        "notes",
        "notes/note_slide_line.png",
    );

    add(
        "note/air_tap",
        "sprite://svo/ntt_ahtap_04/0",
        "notes",
        "notes/note_air_tap_w04.png",
    );
    add(
        "note/air_tap_end",
        "sprite://svo/ntt_ahtapend_04/0",
        "notes",
        "notes/note_air_tap_end_w04.png",
    );

    // 6-way 3D AIR arrows (rasterized from VBO + IBO + DDS + additive overlay)
    add(
        "note/air_up",
        "sprite://svo/ntt_airup_04/mesh",
        "notes",
        "notes/note_air_up.png",
    );
    add(
        "note/air_up_left",
        "sprite://svo/ntt_airuptilt_04/mesh_mirror_x",
        "notes",
        "notes/note_air_up_left.png",
    );
    add(
        "note/air_up_right",
        "sprite://svo/ntt_airuptilt_04/mesh",
        "notes",
        "notes/note_air_up_right.png",
    );
    add(
        "note/air_down",
        "sprite://svo/ntt_airdw_04/mesh",
        "notes",
        "notes/note_air_down.png",
    );
    add(
        "note/air_down_left",
        "sprite://svo/ntt_airdwtilt_04/mesh",
        "notes",
        "notes/note_air_down_left.png",
    );
    add(
        "note/air_down_right",
        "sprite://svo/ntt_airdwtilt_04/mesh_mirror_x",
        "notes",
        "notes/note_air_down_right.png",
    );

    add(
        "note/air_action",
        "sprite://svo/ntt_ahact_04/ntt_ahact_04",
        "notes",
        "notes/note_air_action_w04.png",
    );
    add(
        "note/air_hold_line",
        "dds/ntt_ahline.dds",
        "notes",
        "notes/note_air_hold_line.png",
    );
    add(
        "note/air_hold_line_pink",
        "dds/ntt_ahline_pink.dds",
        "notes",
        "notes/note_air_hold_line_pink.png",
    );
    add(
        "note/air_hold_line_sky",
        "dds/ntt_ahline_sky.dds",
        "notes",
        "notes/note_air_hold_line_sky.png",
    );
    add(
        "note/air_hold_ribbon",
        "dds/chu_notes_airhold_slidejoint_v10.dds",
        "notes",
        "notes/note_air_hold_ribbon.png",
    );
    add(
        "note/air_crush_bar",
        "sprite://svo/ntt_airlad_04/ntt_airlad_bar",
        "notes",
        "notes/note_air_crush_bar.png",
    );
    add(
        "note/air_crush_line",
        "dds/ntt_airlad_line.dds",
        "notes",
        "notes/note_air_crush_line.png",
    );

    // DAMAGE mine + UVC spark frame + 4 active frames + full sheet + aura
    add(
        "note/damage",
        "sprite://svo/ntt_dmg_04/chu_notes_dmg_04_v110",
        "notes",
        "notes/note_damage_w04.png",
    );
    add(
        "note/damage_aura",
        "sprite://svo/ntt_dmg_04/chu_notes_dnt_biri04_v110",
        "notes",
        "notes/note_damage_aura.png",
    );
    add(
        "note/damage_spark",
        "sprite://uvc/ntt_dmg/4:0",
        "notes",
        "notes/note_damage_spark.png",
    );
    add(
        "note/damage_spark_sheet",
        "sprite://svo/ntt_dmg_04/chu_notes_dnt_birief01_v110",
        "notes",
        "notes/note_damage_spark_sheet.png",
    );
    for f in 0u32..4 {
        add(
            &format!("note/damage_spark/f{f}"),
            &format!("sprite://svo/ntt_dmg_04/chu_notes_dnt_birief01_v110#tile=8x1:{f}"),
            "notes",
            &format!("notes/note_damage_spark_f{f}.png"),
        );
    }

    // ==================== Kit A2: Track ====================
    add(
        "track/goalline",
        "sprite://svo/chu_goalline_v10/0",
        "track",
        "track/goalline.png",
    );
    for color in TRACK_LINE_COLORS {
        add(
            &format!("track/barline/{color}"),
            &format!("sprite://svo/chu_barline_{color}_v10/0"),
            "track",
            &format!("track/barline_{color}.png"),
        );
    }
    for color in TRACK_LINE_COLORS {
        add(
            &format!("track/laneline/{color}"),
            &format!("sprite://svo/chu_notesfield_line_{color}_16_v10/0"),
            "track",
            &format!("track/laneline_{color}_16.png"),
        );
    }
    add(
        "track/fieldjoint",
        "dds/chu_notes_fieldjoint_v10.dds",
        "track",
        "track/fieldjoint.png",
    );

    // ==================== Kit B: Judge Text & Fast/Late ====================
    add(
        "judge/justice_critical",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,60,247,75",
        "judge",
        "judge/justice_critical.png",
    );
    add(
        "judge/justice_heaven",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset_v10_heaven#crop=10,4,251,77",
        "judge",
        "judge/justice_heaven.png",
    );
    add(
        "judge/justice",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,3,247,51",
        "judge",
        "judge/justice.png",
    );
    add(
        "judge/attack",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=9,60,225,51",
        "judge",
        "judge/attack.png",
    );
    add(
        "judge/miss",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=50,3,144,51",
        "judge",
        "judge/miss.png",
    );
    add(
        "judge/fast",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=129,309,110,37",
        "judge",
        "judge/fast.png",
    );
    add(
        "judge/late",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=6,309,111,36",
        "judge",
        "judge/late.png",
    );
    add(
        "judge/justice_critical_fast",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,412,247,98",
        "judge",
        "judge/justice_critical_fast.png",
    );
    add(
        "judge/justice_critical_late",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,309,247,97",
        "judge",
        "judge/justice_critical_late.png",
    );
    add(
        "judge/justice_fast",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,224,247,80",
        "judge",
        "judge/justice_fast.png",
    );
    add(
        "judge/justice_late",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,139,247,79",
        "judge",
        "judge/justice_late.png",
    );
    add(
        "judge/attack_fast",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=9,224,225,80",
        "judge",
        "judge/attack_fast.png",
    );
    add(
        "judge/attack_late",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=9,139,225,79",
        "judge",
        "judge/attack_late.png",
    );
    add(
        "judge/atlas_full",
        "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset",
        "judge",
        "judge/chu_ef_textset_full.png",
    );
    // Companion standalone Airhold / Normal_End / AirAction judge sprites
    add(
        "judge/airhold_jc",
        "sprite://afb/CHU_EF_Airhold_Bounce_v10/CHU_EF_Text_Justice_C_v10",
        "judge",
        "judge/airhold_jc.png",
    );
    add(
        "judge/airhold_justice",
        "sprite://afb/CHU_EF_Airhold_Bounce_v10/CHU_EF_Text_Justice_v10",
        "judge",
        "judge/airhold_justice.png",
    );
    add(
        "judge/airhold_attack",
        "sprite://afb/CHU_EF_Airhold_Bounce_v10/CHU_EF_Text_Attack_v10",
        "judge",
        "judge/airhold_attack.png",
    );
    add(
        "judge/airhold_miss",
        "sprite://afb/CHU_EF_Airhold_Bounce_v10/CHU_EF_Text_03_Miss_v10",
        "judge",
        "judge/airhold_miss.png",
    );
    add(
        "judge/normal_end_jc",
        "sprite://afb/CHU_EF_Airhold_Normal_End_v10/CHU_EF_Text_00_JCritical_v10",
        "judge",
        "judge/normal_end_jc.png",
    );
    add(
        "judge/airaction_fast",
        "sprite://afb/CHU_EF_Tap_textAirAction_v10/CHU_EF_Text_AirActionFL#crop=0,0,256,192",
        "judge",
        "judge/airaction_fast.png",
    );
    add(
        "judge/airaction_late",
        "sprite://afb/CHU_EF_Tap_textAirAction_v10/CHU_EF_Text_AirActionFL#crop=256,0,256,192",
        "judge",
        "judge/airaction_late.png",
    );

    // ==================== Kit C: Bitmap Digits ====================
    for d in 0u32..10 {
        add(
            &format!("digit/combo/{d}"),
            &format!("sprite://afb/chu_count_combo/chu_count_number_combo_v110#uvc={d}"),
            "digits",
            &format!("digits/combo/digit_{d}.png"),
        );
    }
    add(
        "digit/combo/sheet",
        "sprite://afb/chu_count_combo/chu_count_number_combo_v110",
        "digits",
        "digits/combo/sheet.png",
    );
    add(
        "digit/combo/label",
        "sprite://afb/chu_count_combo/chu_count_text_combo_v110",
        "digits",
        "digits/combo/label_combo.png",
    );

    for d in 0u32..10 {
        add(
            &format!("digit/score/{d}"),
            &format!("sprite://afb/chu_count_score/chu_count_number_white_v110#uvc={d}"),
            "digits",
            &format!("digits/score/digit_{d}.png"),
        );
    }
    add(
        "digit/score/comma",
        "sprite://afb/chu_count_score/chu_count_number_comma_v110",
        "digits",
        "digits/score/comma.png",
    );
    add(
        "digit/score/sheet",
        "sprite://afb/chu_count_score/chu_count_number_white_v110",
        "digits",
        "digits/score/sheet.png",
    );
    add(
        "digit/score/label",
        "sprite://afb/chu_count_score/chu_count_text_score_v110",
        "digits",
        "digits/score/label_score.png",
    );

    // High-res result/countdown white digits from chu_count_score_s.afb (2048x64)
    for d in 0u32..10 {
        add(
            &format!("digit/score_s/{d}"),
            &format!("sprite://afb/chu_count_score_s/chu_count_number_white_v110#uvc={d}"),
            "digits",
            &format!("digits/score_s/digit_{d}.png"),
        );
    }
    add(
        "digit/score_s/sheet",
        "sprite://afb/chu_count_score_s/chu_count_number_white_v110",
        "digits",
        "digits/score_s/sheet.png",
    );

    for (d, (x, y, w, h)) in CHAIN_DIGIT_CROPS.iter().enumerate() {
        add(
            &format!("digit/chain/{d}"),
            &format!("sprite://afb/chu_count_chain/chu_count_number_red_v110#crop={x},{y},{w},{h}"),
            "digits",
            &format!("digits/chain/digit_{d}.png"),
        );
    }
    add(
        "digit/chain/sheet",
        "sprite://afb/chu_count_chain/chu_count_number_red_v110",
        "digits",
        "digits/chain/sheet.png",
    );
    add(
        "digit/chain/label",
        "sprite://afb/chu_count_chain/chu_count_text_chain_v110",
        "digits",
        "digits/chain/label_chain.png",
    );
    add(
        "digit/border/label",
        "sprite://afb/chu_count_border/chu_count_border",
        "digits",
        "digits/border/border.png",
    );

    // ==================== Kit D: KeyBeams & Hit Particles ====================
    add(
        "vfx/tap_keybeam",
        "sprite://afb/CHU_EF_Tap_KeyBeam_v10/CHU_EF_Field_Line_v10",
        "vfx",
        "vfx/tap_keybeam.png",
    );
    add(
        "vfx/air_keybeam",
        "sprite://afb/CHU_EF_AirBounce_KeyBeam_v10/CHU_EF_Field_Line_03_v10",
        "vfx",
        "vfx/air_keybeam.png",
    );
    add(
        "vfx/tap_burst_jc",
        "sprite://afb/CHU_EF_Tap_reaction_v20/Tap_Reaction_JusticeCritical_v10#tile=8x8:4&luma_alpha",
        "vfx",
        "vfx/tap_burst_jc_f04.png",
    );
    add(
        "vfx/tap_burst_justice",
        "sprite://afb/CHU_EF_Tap_reaction_v20/Tap_Reaction_Justice_v10#tile=8x8:4&luma_alpha",
        "vfx",
        "vfx/tap_burst_justice_f04.png",
    );
    add(
        "vfx/tap_burst_attack",
        "sprite://afb/CHU_EF_Tap_reaction_v20/Tap_Reaction_Attack_v10#tile=8x8:4&luma_alpha",
        "vfx",
        "vfx/tap_burst_attack_f04.png",
    );
    add(
        "vfx/flick_burst_jc",
        "sprite://afb/CHU_EF_Flick_reaction_v20/Flick_Reaction_JusticeCritical_v10#tile=8x8:6&luma_alpha",
        "vfx",
        "vfx/flick_burst_jc_f06.png",
    );
    add(
        "vfx/flick_burst_justice",
        "sprite://afb/CHU_EF_Flick_reaction_v20/Flick_Reaction_Justice_v10#tile=8x8:6&luma_alpha",
        "vfx",
        "vfx/flick_burst_justice_f06.png",
    );
    add(
        "vfx/flick_burst_attack",
        "sprite://afb/CHU_EF_Flick_reaction_v20/Flick_Reaction_Attack_v10#tile=8x8:6&luma_alpha",
        "vfx",
        "vfx/flick_burst_attack_f06.png",
    );
    add(
        "vfx/cross_flare_yellow",
        "sprite://afb/CHU_EF_Tap_bomb_v10/CHU_EF_Cross_Flare_Yellow_00_v10",
        "vfx",
        "vfx/cross_flare_yellow.png",
    );
    add(
        "vfx/cross_flare_orange",
        "sprite://afb/CHU_EF_Tap_bomb_v10/CHU_EF_Cross_Flare_Orange_00_v10",
        "vfx",
        "vfx/cross_flare_orange.png",
    );
    add(
        "vfx/cross_flare_green",
        "sprite://afb/CHU_EF_Tap_bomb_v10/CHU_EF_Cross_Flare_Green_00_v10",
        "vfx",
        "vfx/cross_flare_green.png",
    );
    add(
        "vfx/slide_keep_ring",
        "sprite://afb/CHU_EF_Slide_Keep_v10/CHU_EF_Glow_Ring_01_v10#luma_alpha",
        "vfx",
        "vfx/slide_keep_ring.png",
    );
    add(
        "vfx/slide_keep_lightball",
        "sprite://afb/CHU_EF_Slide_Keep_v10/chu_ef_slidekeep_lightball#luma_alpha",
        "vfx",
        "vfx/slide_keep_lightball.png",
    );
    add(
        "vfx/slide_keep_spark",
        "sprite://afb/CHU_EF_Slide_Keep_v10/chu_ef_slidekeep_lightning#luma_alpha",
        "vfx",
        "vfx/slide_keep_spark.png",
    );
    add(
        "vfx/air_bomb_ring",
        "sprite://afb/chu_ef_air_bomb_04/CHU_EF_Normal_01_Horizontal_b_v10#luma_alpha",
        "vfx",
        "vfx/air_bomb_ring.png",
    );
    add(
        "vfx/air_bomb_belt",
        "sprite://afb/chu_ef_air_bomb_04/chu_ef_airbomb_belt#luma_alpha",
        "vfx",
        "vfx/air_bomb_belt.png",
    );
    add(
        "vfx/air_bomb_rainbow",
        "sprite://afb/CHU_EF_AirBounce_BombFin_v10/chu_ef_rainbow#luma_alpha",
        "vfx",
        "vfx/air_bomb_rainbow.png",
    );
    add(
        "vfx/damage_lightning",
        "sprite://afb/chu_ef_dmg_notes_lightning_v110/chu_ef_lightning_01_v110#luma_alpha",
        "vfx",
        "vfx/damage_lightning.png",
    );

    list
}

/// Resolve a semantic key (`sprite://arcade/<semantic_key>`) to `(png_rel_path, live_source_uri)`.
pub fn resolve_semantic_route(semantic_key: &str) -> Option<(Option<String>, String)> {
    let key = semantic_key.trim().trim_start_matches('/').to_ascii_lowercase();

    // Aliases first
    let normalized = match key.as_str() {
        "note/tap/w04" => "note/tap",
        "note/extap/w04" => "note/extap",
        "note/flick/w04" => "note/flick",
        "note/hold/w04" => "note/hold",
        "note/hold_end/w04" => "note/hold_end",
        "note/slide/w04" => "note/slide",
        "note/slide_end/w04" => "note/slide_end",
        "note/air_tap/w04" => "note/air_tap",
        "note/air_tap_end/w04" => "note/air_tap_end",
        "note/damage/w04" => "note/damage",
        "track/barline" => "track/barline/white",
        "track/laneline" => "track/laneline/white",
        _ => key.as_str(),
    };

    // Special pre-baked strip8 contact sheet
    if normalized == "vfx/tap_burst_jc_strip8" {
        return Some((
            Some("vfx/tap_burst_jc_strip8.png".to_string()),
            "sprite://afb/CHU_EF_Tap_reaction_v20/Tap_Reaction_JusticeCritical_v10#tile=8x8:4&luma_alpha".to_string(),
        ));
    }

    // Check exact catalog match
    for route in canonical_export_catalog() {
        if route.semantic_key.eq_ignore_ascii_case(normalized) {
            return Some((Some(route.png_rel_path), route.source_uri));
        }
    }

    // Dynamic width patterns: note/{tap,extap,flick,hold,hold_end,slide,slide_end,air_tap,air_tap_end,damage}/w01..w16
    if let Some(rest) = normalized.strip_prefix("note/") {
        if let Some((kind, w_str)) = rest.split_once("/w") {
            if let Ok(w) = w_str.parse::<u32>() {
                if (1..=16).contains(&w) {
                    let src = match kind {
                        "tap" => Some(format!("sprite://svo/ntt_tap_{w:02}/0")),
                        "extap" => Some(format!(
                            "sprite://svo/ntt_extap_{w:02}/{}",
                            extap_base_tex_name(w)
                        )),
                        "flick" => Some(format!("sprite://svo/ntt_flick_{w:02}/0")),
                        "hold" => Some(format!("sprite://svo/ntt_hold_{w:02}/0")),
                        "hold_end" => Some(format!("sprite://svo/ntt_holdend_{w:02}/0")),
                        "slide" => Some(format!("sprite://svo/ntt_slide_{w:02}/0")),
                        "slide_end" => Some(format!("sprite://svo/ntt_slideend_{w:02}/0")),
                        "air_tap" => Some(format!("sprite://svo/ntt_ahtap_{w:02}/0")),
                        "air_tap_end" => Some(format!("sprite://svo/ntt_ahtapend_{w:02}/0")),
                        "damage" => Some(format!(
                            "sprite://svo/ntt_dmg_{w:02}/{}",
                            dmg_base_tex_name(w)
                        )),
                        _ => None,
                    };
                    if let Some(live) = src {
                        return Some((None, live));
                    }
                }
            }
        }
    }

    // Dynamic track laneline divisions: track/laneline/<color>/<02|04|08|16>
    if let Some(rest) = normalized.strip_prefix("track/laneline/") {
        if let Some((color, div)) = rest.split_once('/') {
            if TRACK_LINE_COLORS.contains(&color) && matches!(div, "02" | "04" | "08" | "16") {
                return Some((
                    None,
                    format!("sprite://svo/chu_notesfield_line_{color}_{div}_v10/0"),
                ));
            }
        }
    }

    // Dynamic UVC digit shortcut: digit/uvc/<0..9>
    if let Some(d_str) = normalized.strip_prefix("digit/uvc/") {
        if let Ok(d) = d_str.parse::<u32>() {
            if d < 10 {
                return Some((
                    Some(format!("digits/combo/digit_{d}.png")),
                    format!("sprite://uvc/chu_mark_number_v10/{d}"),
                ));
            }
        }
    }

    None
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct ArcadeGfxIndex {
    pub manifest: Option<ArcadeGfxManifest>,
}

impl ArcadeGfxIndex {
    /// Construct index, opportunistically loading `extracted_ui_kit/arcade_gfx_manifest.json` from VFS if present.
    pub fn from_vfs_reader(read_vfs_bytes: impl Fn(&str) -> ChuniResult<Vec<u8>>) -> Self {
        let manifest = read_vfs_bytes("extracted_ui_kit/arcade_gfx_manifest.json")
            .ok()
            .and_then(|bytes| serde_json::from_slice::<ArcadeGfxManifest>(&bytes).ok());
        Self { manifest }
    }

    /// Resolve and decode `sprite://svo/...`, `sprite://afb/...`, `sprite://uvc/...`, or `sprite://arcade/...`.
    pub fn resolve_and_decode(
        &self,
        uri: &str,
        read_vfs_bytes: impl Fn(&str) -> ChuniResult<Vec<u8>>,
    ) -> ChuniResult<DecodedRgba> {
        let (img, _fmt) = self.resolve_and_decode_with_format(uri, &read_vfs_bytes)?;
        Ok(img)
    }

    /// Internal helper that also returns the original source DDS pixel format string (used by exporter).
    pub(crate) fn resolve_and_decode_with_format<F>(
        &self,
        uri: &str,
        read_vfs_bytes: &F,
    ) -> ChuniResult<(DecodedRgba, String)>
    where
        F: Fn(&str) -> ChuniResult<Vec<u8>>,
    {
        let trimmed = uri.trim();
        let (base_uri, frag_str) = match trimmed.split_once('#') {
            Some((b, f)) => (b.trim(), f.trim()),
            None => (trimmed, ""),
        };
        let frag = parse_fragment(frag_str)?;

        let (mut img, src_fmt) = if let Some(rest) = base_uri.strip_prefix("sprite://svo/") {
            decode_svo_uri(rest, &frag, read_vfs_bytes)?
        } else if let Some(rest) = base_uri.strip_prefix("sprite://afb/") {
            decode_afb_uri(rest, &frag, read_vfs_bytes)?
        } else if let Some(rest) = base_uri.strip_prefix("sprite://uvc/") {
            decode_uvc_uri(rest, &frag, self, read_vfs_bytes)?
        } else if let Some(rest) = base_uri.strip_prefix("sprite://arcade/") {
            decode_arcade_uri(rest, self, read_vfs_bytes)?
        } else if !base_uri.contains("://") {
            // Direct VFS image path (e.g. `dds/chu_notes_holdjoint_v10.dds`)
            let bytes = read_vfs_bytes(base_uri)?;
            let fmt = if bytes.len() >= 128 && &bytes[0..4] == b"DDS " {
                detect_dds_pixel_format(&bytes)
            } else {
                "PNG".to_string()
            };
            (decode_image_bytes(&bytes)?, fmt)
        } else {
            return Err(ChuniError::InvalidArg(format!(
                "unsupported sprite URI scheme: '{uri}'"
            )));
        };

        // Apply post-decode fragment modifiers (#uvc, #crop/#uv/#tile, #luma_alpha)
        if let Some((uvc_stem_opt, glyph_spec)) = &frag.uvc_override {
            let uvc_stem = uvc_stem_opt.as_deref().unwrap_or("chu_mark_number_v10");
            let uvc_bytes = read_uvc_bytes(uvc_stem, read_vfs_bytes)?;
            let uvc = UvcTable::parse(&uvc_bytes)?;
            let rect = uvc.slice_rect_by_name_or_idx(glyph_spec)?;
            img = crop_decoded_rgba(
                &img,
                &SpriteCropSpec::UvRect {
                    u0: rect.u0,
                    v0: rect.v0,
                    u1: rect.u1,
                    v1: rect.v1,
                },
                None,
            )?;
        }

        if let Some(ref crop_spec) = frag.crop {
            img = crop_decoded_rgba(&img, crop_spec, None)?;
        }

        if frag.luma_alpha {
            apply_luma_to_alpha(&mut img);
        }

        img.validate()?;
        Ok((img, src_fmt))
    }
}

/// Stateless convenience entrypoint for `crates/chuni-ffi` (`VfsHandle::decode_image`).
pub fn resolve_and_decode_arcade_sprite(
    uri: &str,
    read_vfs_bytes: impl Fn(&str) -> ChuniResult<Vec<u8>>,
) -> ChuniResult<DecodedRgba> {
    let idx = if uri.trim().starts_with("sprite://arcade/") {
        ArcadeGfxIndex::from_vfs_reader(&read_vfs_bytes)
    } else {
        ArcadeGfxIndex::default()
    };
    idx.resolve_and_decode(uri, read_vfs_bytes)
}

fn decode_svo_uri<F>(
    rest: &str,
    frag: &ParsedFragment,
    read_vfs_bytes: &F,
) -> ChuniResult<(DecodedRgba, String)>
where
    F: Fn(&str) -> ChuniResult<Vec<u8>>,
{
    let (svo_stem, tex_selector) = rest.rsplit_once('/').ok_or_else(|| {
        ChuniError::InvalidArg(format!(
            "invalid sprite://svo URI (expected sprite://svo/<stem>/<tex>): 'sprite://svo/{rest}'"
        ))
    })?;
    let svo_bytes = read_svo_bytes(svo_stem, read_vfs_bytes)?;
    let svo = SvoArchive::parse(&svo_bytes)?;

    let sel_lower = tex_selector.trim().to_ascii_lowercase();
    let mesh_mode: Option<bool> = if let Some(mirror) = frag.mesh {
        Some(mirror)
    } else if sel_lower == "mesh" {
        Some(false)
    } else if sel_lower == "mesh_mirror_x" {
        Some(true)
    } else {
        None
    };

    if let Some(mirror_x) = mesh_mode {
        let fmt = svo
            .find_dds_bytes("0")
            .map(|(_, dds)| detect_dds_pixel_format(dds))
            .unwrap_or_else(|_| "MESH_RGBA8".to_string());
        let opts = SvoMeshRenderOpts {
            mirror_x,
            ..SvoMeshRenderOpts::default()
        };
        let img = svo.rasterize_mesh_sprite(&opts)?;
        return Ok((img, fmt));
    }

    let (_meta, dds_slice) = svo.find_dds_bytes(tex_selector)?;
    let fmt = detect_dds_pixel_format(dds_slice);
    let img = chuni_media_img::decode_dds_bytes(dds_slice)?;
    Ok((img, fmt))
}

fn decode_afb_uri<F>(
    rest: &str,
    _frag: &ParsedFragment,
    read_vfs_bytes: &F,
) -> ChuniResult<(DecodedRgba, String)>
where
    F: Fn(&str) -> ChuniResult<Vec<u8>>,
{
    // Handle both:
    //   sprite://afb/<afb_stem>/<tex_name_or_idx>
    //   sprite://afb/<afb_stem>/<embedded_svo_stem>/<tex_stem>
    //   sprite://afb/stage/stage000000/<afb_stem>/<tex_name_or_idx>
    // Strategy: try splitting from the right; if that fails to find AFB, try one level further left
    // so `<embedded_svo>/<tex>` works seamlessly!
    let parts: Vec<&str> = rest.split('/').filter(|s| !s.is_empty()).collect();
    if parts.len() < 2 {
        return Err(ChuniError::InvalidArg(format!(
            "invalid sprite://afb URI (expected sprite://afb/<stem>/<tex>): 'sprite://afb/{rest}'"
        )));
    }

    // Attempt 1: split at last `/` -> afb_stem = parts[..n-1], tex = parts[n-1]
    let n = parts.len();
    let stem1 = parts[..n - 1].join("/");
    let tex1 = parts[n - 1];
    if let Ok(afb_bytes) = read_afb_bytes(&stem1, read_vfs_bytes) {
        let afb = AfbArchive::parse(&afb_bytes)?;
        let (_meta, dds_slice) = afb.find_dds_bytes(tex1)?;
        let fmt = detect_dds_pixel_format(dds_slice);
        let img = chuni_media_img::decode_dds_bytes(dds_slice)?;
        return Ok((img, fmt));
    }

    // Attempt 2: nested `<svo_stem>/<tex_stem>` selector -> afb_stem = parts[..n-2], tex = parts[n-2..n]
    if n >= 3 {
        let stem2 = parts[..n - 2].join("/");
        let tex2 = format!("{}/{}", parts[n - 2], parts[n - 1]);
        let afb_bytes = read_afb_bytes(&stem2, read_vfs_bytes)?;
        let afb = AfbArchive::parse(&afb_bytes)?;
        let (_meta, dds_slice) = afb.find_dds_bytes(&tex2)?;
        let fmt = detect_dds_pixel_format(dds_slice);
        let img = chuni_media_img::decode_dds_bytes(dds_slice)?;
        return Ok((img, fmt));
    }

    // Return the primary NotFound error cleanly
    let afb_bytes = read_afb_bytes(&stem1, read_vfs_bytes)?;
    let afb = AfbArchive::parse(&afb_bytes)?;
    let (_meta, dds_slice) = afb.find_dds_bytes(tex1)?;
    let fmt = detect_dds_pixel_format(dds_slice);
    let img = chuni_media_img::decode_dds_bytes(dds_slice)?;
    Ok((img, fmt))
}

fn decode_uvc_uri<F>(
    rest: &str,
    frag: &ParsedFragment,
    index: &ArcadeGfxIndex,
    read_vfs_bytes: &F,
) -> ChuniResult<(DecodedRgba, String)>
where
    F: Fn(&str) -> ChuniResult<Vec<u8>>,
{
    let (uvc_stem, entry_spec) = rest.rsplit_once('/').ok_or_else(|| {
        ChuniError::InvalidArg(format!(
            "invalid sprite://uvc URI (expected sprite://uvc/<stem>/<entry>): 'sprite://uvc/{rest}'"
        ))
    })?;
    let uvc_bytes = read_uvc_bytes(uvc_stem, read_vfs_bytes)?;
    let uvc = UvcTable::parse(&uvc_bytes)?;
    let rect = uvc.slice_rect_by_name_or_idx(entry_spec)?;

    let target_tex_uri = match &frag.tex_override {
        Some(t) => t.as_str(),
        None => canonical_uvc_base_texture_uri(uvc_stem).ok_or_else(|| {
            ChuniError::InvalidArg(format!(
                "no default paired texture for UVC '{uvc_stem}'; pass #tex=<uri_or_path>"
            ))
        })?,
    };

    let (base_img, src_fmt) = index.resolve_and_decode_with_format(target_tex_uri, read_vfs_bytes)?;
    let cropped = crop_decoded_rgba(
        &base_img,
        &SpriteCropSpec::UvRect {
            u0: rect.u0,
            v0: rect.v0,
            u1: rect.u1,
            v1: rect.v1,
        },
        None,
    )?;
    Ok((cropped, src_fmt))
}

fn decode_arcade_uri<F>(
    semantic_key: &str,
    index: &ArcadeGfxIndex,
    read_vfs_bytes: &F,
) -> ChuniResult<(DecodedRgba, String)>
where
    F: Fn(&str) -> ChuniResult<Vec<u8>>,
{
    let key = semantic_key.trim().trim_start_matches('/');

    // Fast Path 1a: check loaded manifest
    if let Some(ref manifest) = index.manifest {
        if let Some(entry) = manifest
            .sprites
            .iter()
            .find(|e| e.semantic_key.eq_ignore_ascii_case(key))
        {
            let vfs_png = format!("extracted_ui_kit/{}", entry.png_rel_path);
            if let Ok(png_bytes) = read_vfs_bytes(&vfs_png) {
                let img = decode_image_bytes(&png_bytes)?;
                return Ok((img, entry.source_pixel_format.clone()));
            }
        }
    }

    // Lookup canonical routing table
    let (png_rel_opt, live_uri) = resolve_semantic_route(key).ok_or_else(|| {
        ChuniError::NotFound(format!("unknown sprite://arcade semantic key '{key}'"))
    })?;

    // Fast Path 1b: deterministic pre-baked PNG path inside mounted VFS / .chupack
    if let Some(ref png_rel) = png_rel_opt {
        let vfs_png = format!("extracted_ui_kit/{png_rel}");
        if let Ok(png_bytes) = read_vfs_bytes(&vfs_png) {
            let img = decode_image_bytes(&png_bytes)?;
            return Ok((img, "PNG_PREBAKED".to_string()));
        }
    }

    // Live Fallback Path 2: decode directly from raw arcade containers (.svo / .afb / .uvc / data/dds)
    index.resolve_and_decode_with_format(&live_uri, read_vfs_bytes)
}
