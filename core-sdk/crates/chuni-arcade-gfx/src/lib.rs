//! Clean-room pure Rust parsers, 3D AIR mesh software rasterizer, virtual `sprite://` URI
//! resolver, and gameplay UI kit exporter for CHUNITHM arcade graphics containers
//! (`.svo` / `AVTS`, `.afb` / `FILS`+`AFRC`, `.uvc` / `CVU\0`).

#![forbid(unsafe_code)]

pub mod afb;
pub mod dds_util;
pub mod exporter;
pub mod resolver;
pub mod svo;
pub mod uvc;

pub use afb::{AfbArchive, AfbResourceKind, AfbResourceMeta, AfbTextureRef};
pub use chuni_media_img::DecodedRgba;
pub use chuni_types::{ChuniError, ChuniResult};
pub use dds_util::{calc_dds_byte_len, detect_dds_pixel_format};
pub use exporter::{export_arcade_ui_kit, sweep_and_verify_corpus};
pub use resolver::{
    canonical_export_catalog, resolve_and_decode_arcade_sprite, resolve_semantic_route,
    ArcadeGfxIndex, CanonicalSpriteRoute, TRACK_LINE_COLORS,
};
pub use svo::{SvoArchive, SvoEntryKind, SvoEntryMeta, SvoMeshRenderOpts, SvoVertex, VboFormat};
pub use uvc::{UvcAnimChannel, UvcSliceRect, UvcTable};

use serde::{Deserialize, Serialize};

/// Pixel or normalized UV sub-rectangle & post-processing specification.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum SpriteCropSpec {
    /// Full texture without cropping.
    Full,
    /// Pixel sub-rectangle `(x, y, width, height)` clamped safely to texture bounds.
    PixelRect { x: u32, y: u32, w: u32, h: u32 },
    /// Normalized UV rectangle `[u0, v0, u1, v1]` in `0.0..=1.0`.
    UvRect { u0: f32, v0: f32, u1: f32, v1: f32 },
    /// Uniform grid flipbook tile (`cols x rows`, 0-based row-major `frame_idx`).
    GridTile { cols: u32, rows: u32, frame_idx: u32 },
    /// UVC glyph/frame index (`0..frame_count`) evaluated from a `UvcTable`.
    UvcGlyph { channel_idx: usize, frame_idx: u32 },
}

/// Apply a `SpriteCropSpec` to a `DecodedRgba` image.
pub fn crop_decoded_rgba(
    img: &DecodedRgba,
    crop: &SpriteCropSpec,
    uvc: Option<&UvcTable>,
) -> ChuniResult<DecodedRgba> {
    img.validate()?;
    match *crop {
        SpriteCropSpec::Full => Ok(img.clone()),
        SpriteCropSpec::PixelRect { x, y, w, h } => crop_pixel_rect(img, x, y, w, h),
        SpriteCropSpec::UvRect { u0, v0, u1, v1 } => {
            let wf = img.width as f32;
            let hf = img.height as f32;
            let x0 = (u0.clamp(0.0, 1.0) * wf).round() as u32;
            let y0 = (v0.clamp(0.0, 1.0) * hf).round() as u32;
            let x1 = (u1.clamp(0.0, 1.0) * wf).round() as u32;
            let y1 = (v1.clamp(0.0, 1.0) * hf).round() as u32;
            let w = x1.saturating_sub(x0);
            let h = y1.saturating_sub(y0);
            crop_pixel_rect(img, x0, y0, w, h)
        }
        SpriteCropSpec::GridTile {
            cols,
            rows,
            frame_idx,
        } => {
            if cols == 0 || rows == 0 {
                return Err(ChuniError::InvalidArg(format!(
                    "invalid grid tile dimensions {cols}x{rows}"
                )));
            }
            let total = cols.saturating_mul(rows);
            if frame_idx >= total {
                return Err(ChuniError::InvalidArg(format!(
                    "grid tile frame_idx {frame_idx} out of range ({cols}x{rows} = {total})"
                )));
            }
            let col = frame_idx % cols;
            let row = frame_idx / cols;
            let x0 = (col * img.width) / cols;
            let x1 = ((col + 1) * img.width) / cols;
            let y0 = (row * img.height) / rows;
            let y1 = ((row + 1) * img.height) / rows;
            crop_pixel_rect(img, x0, y0, x1.saturating_sub(x0), y1.saturating_sub(y0))
        }
        SpriteCropSpec::UvcGlyph {
            channel_idx,
            frame_idx,
        } => {
            let table = uvc.ok_or_else(|| {
                ChuniError::InvalidArg(
                    "SpriteCropSpec::UvcGlyph requires a UvcTable reference".to_string(),
                )
            })?;
            let rect = table.slice_rect(channel_idx, frame_idx)?;
            crop_decoded_rgba(
                img,
                &SpriteCropSpec::UvRect {
                    u0: rect.u0,
                    v0: rect.v0,
                    u1: rect.u1,
                    v1: rect.v1,
                },
                None,
            )
        }
    }
}

fn crop_pixel_rect(img: &DecodedRgba, x: u32, y: u32, w: u32, h: u32) -> ChuniResult<DecodedRgba> {
    let x0 = x.min(img.width);
    let y0 = y.min(img.height);
    let x1 = x0.saturating_add(w).min(img.width);
    let y1 = y0.saturating_add(h).min(img.height);
    let cw = x1.saturating_sub(x0);
    let ch = y1.saturating_sub(y0);
    if cw == 0 || ch == 0 {
        return Err(ChuniError::InvalidArg(format!(
            "empty crop rect ({x}, {y}, {w}, {h}) on {}x{} image",
            img.width, img.height
        )));
    }
    let src_stride = (img.width as usize) * 4;
    let dst_stride = (cw as usize) * 4;
    let mut out = vec![0u8; dst_stride * (ch as usize)];
    for row in 0..(ch as usize) {
        let src_off = ((y0 as usize) + row) * src_stride + (x0 as usize) * 4;
        let dst_off = row * dst_stride;
        out[dst_off..dst_off + dst_stride].copy_from_slice(&img.rgba[src_off..src_off + dst_stride]);
    }
    Ok(DecodedRgba {
        width: cw,
        height: ch,
        rgba: out,
    })
}

/// Convert black-background additive VFX sprites (`DXT1`/`R8G8B8`) to alpha using `a = max(r, g, b)`.
pub fn apply_luma_to_alpha(img: &mut DecodedRgba) {
    for px in img.rgba.chunks_exact_mut(4) {
        let luma_max = px[0].max(px[1]).max(px[2]);
        px[3] = luma_max.min(px[3]);
    }
}

/// Compute tight non-transparent pixel bounding box `[x, y, w, h]` inside a `DecodedRgba`.
/// Returns `[0, 0, 0, 0]` if all pixels have `alpha == 0`.
pub fn compute_tight_alpha_rect(img: &DecodedRgba) -> [u32; 4] {
    let mut min_x = img.width;
    let mut min_y = img.height;
    let mut max_x = 0u32;
    let mut max_y = 0u32;
    let mut any = false;

    for y in 0..img.height {
        let row_off = (y as usize) * (img.width as usize) * 4;
        for x in 0..img.width {
            let a = img.rgba[row_off + (x as usize) * 4 + 3];
            if a > 0 {
                any = true;
                if x < min_x {
                    min_x = x;
                }
                if y < min_y {
                    min_y = y;
                }
                if x > max_x {
                    max_x = x;
                }
                if y > max_y {
                    max_y = y;
                }
            }
        }
    }

    if !any {
        [0, 0, 0, 0]
    } else {
        [min_x, min_y, max_x - min_x + 1, max_y - min_y + 1]
    }
}

// ==================== Manifest Schema (Section 6.2) ====================

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ArcadeGfxManifest {
    pub schema_version: u32,
    pub generator: String,
    pub corpus_stats: ArcadeCorpusVerificationStats,
    pub sprites: Vec<ExportedArcadeSpriteEntry>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ArcadeCorpusVerificationStats {
    pub svo_files_verified: usize,
    pub svo_embedded_dds_verified: usize,
    pub afb_files_verified: usize,
    pub afb_total_dds_verified: usize,
    pub uvc_files_verified: usize,
    pub standalone_dds_files_verified: usize,
    pub exported_png_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ExportedArcadeSpriteEntry {
    /// Semantic shortcut key, e.g. "note/tap", "note/air_up", "judge/justice_critical", "digit/combo/0".
    pub semantic_key: String,
    /// Full virtual URI accepted by `chuni_media_decode_image`, e.g. "sprite://arcade/judge/justice_critical".
    pub uri: String,
    /// Live container fallback URI, e.g. "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,60,247,75".
    pub source_uri: String,
    /// Kit category: "notes" | "track" | "judge" | "digits" | "vfx".
    pub kit: String,
    /// Relative path inside `extracted_ui_kit/`, e.g. "judge/justice_critical.png".
    pub png_rel_path: String,
    pub width: u32,
    pub height: u32,
    /// Original source DDS pixel format ("A8R8G8B8", "R8G8B8", "DXT1", "DXT5").
    pub source_pixel_format: String,
    /// Tight non-transparent pixel bounding box `[x, y, w, h]` inside the exported PNG.
    pub tight_alpha_rect: [u32; 4],
    pub png_size_bytes: u64,
    pub sha256: String,
}

#[cfg(test)]
mod tests {
    use super::*;
    use sha2::{Digest, Sha256};
    use std::path::PathBuf;

    fn read_game_data(rel: &str) -> ChuniResult<Vec<u8>> {
        let p = PathBuf::from("E:/Game/mate/data").join(rel);
        std::fs::read(&p).map_err(|e| {
            if e.kind() == std::io::ErrorKind::NotFound {
                ChuniError::NotFound(format!("{}", p.display()))
            } else {
                ChuniError::Io(e.to_string())
            }
        })
    }

    #[test]
    fn reject_malformed_containers_without_panic() {
        assert!(SvoArchive::parse(&[]).is_err());
        assert!(SvoArchive::parse(b"NOT_SVO").is_err());
        assert!(AfbArchive::parse(&[]).is_err());
        assert!(AfbArchive::parse(b"NOT_AFB").is_err());
        assert!(UvcTable::parse(&[]).is_err());
        assert!(UvcTable::parse(b"NOT_UVC").is_err());
        assert!(calc_dds_byte_len(b"DDS ", 0).is_err());
    }

    #[test]
    fn real_corpus_full_sweep_457_svo_293_afb_146_uvc_16_dds() {
        let data_dir = PathBuf::from("E:/Game/mate/data");
        if !data_dir.exists() {
            return;
        }
        let stats = sweep_and_verify_corpus(&data_dir).expect("full corpus sweep");
        assert_eq!(stats.svo_files_verified, 457);
        assert_eq!(stats.svo_embedded_dds_verified, 760);
        assert_eq!(stats.afb_files_verified, 293);
        assert_eq!(stats.afb_total_dds_verified, 1925);
        assert_eq!(stats.uvc_files_verified, 8);
        assert_eq!(stats.standalone_dds_files_verified, 16);

        // Also explicitly verify all 138 embedded UVCs across all 293 AFBs + 8 standalone = 146
        let mut embedded_uvc_count = 0usize;
        for dir in [data_dir.join("acroarts"), data_dir.join("A000/stage")] {
            for entry in walkdir::WalkDir::new(dir).into_iter().flatten() {
                let p = entry.path();
                if p.extension()
                    .and_then(|s| s.to_str())
                    .is_some_and(|s| s.eq_ignore_ascii_case("afb"))
                {
                    let bytes = std::fs::read(p).expect("read afb");
                    let afb = AfbArchive::parse(&bytes).expect("parse afb");
                    let uvcs = afb.parse_embedded_uvcs().expect("parse embedded uvcs");
                    embedded_uvc_count += uvcs.len();
                }
            }
        }
        assert_eq!(embedded_uvc_count, 138);
        assert_eq!(stats.uvc_files_verified + embedded_uvc_count, 146);
    }

    #[test]
    fn real_corpus_uvc_digit_and_dmg_tables() {
        let data_dir = PathBuf::from("E:/Game/mate/data");
        if !data_dir.exists() {
            return;
        }

        // chu_mark_number_v10.uvc: 10 equal 0.1-wide digit cells
        let num_bytes = std::fs::read(data_dir.join("uvc/chu_mark_number_v10.uvc")).unwrap();
        let num_uvc = UvcTable::parse(&num_bytes).expect("parse chu_mark_number_v10.uvc");
        assert_eq!(num_uvc.frame_count, 10);
        assert_eq!(num_uvc.channels.len(), 1);
        for d in 0u32..10 {
            let rect = num_uvc.slice_rect(0, d).expect("digit slice rect");
            let expected_u0 = d as f32 * 0.1;
            let expected_u1 = ((d + 1) as f32 * 0.1).min(1.0);
            assert!(
                (rect.u0 - expected_u0).abs() < 0.002,
                "digit {d}: u0={} expected {expected_u0}",
                rect.u0
            );
            assert!(
                (rect.u1 - expected_u1).abs() < 0.002,
                "digit {d}: u1={} expected {expected_u1}",
                rect.u1
            );
        }

        // ntt_dmg.uvc: 8-frame lightning flipbook on channel 4
        let dmg_bytes = std::fs::read(data_dir.join("uvc/ntt_dmg.uvc")).unwrap();
        let dmg_uvc = UvcTable::parse(&dmg_bytes).expect("parse ntt_dmg.uvc");
        assert_eq!(dmg_uvc.frame_count, 50);
        assert!(dmg_uvc.channels.len() >= 5);
        let dmg_r0 = dmg_uvc.slice_rect_by_name_or_idx("4:0").expect("ntt_dmg 4:0");
        assert!((dmg_r0.u0 - 0.0).abs() < 0.002);
        assert!((dmg_r0.u1 - 0.125).abs() < 0.002);
    }

    #[test]
    fn real_corpus_3d_air_mesh_rasterization_6_directions() {
        let data_dir = PathBuf::from("E:/Game/mate/data");
        if !data_dir.exists() {
            return;
        }

        let keys = [
            "sprite://arcade/note/air_up",
            "sprite://arcade/note/air_up_left",
            "sprite://arcade/note/air_up_right",
            "sprite://arcade/note/air_down",
            "sprite://arcade/note/air_down_left",
            "sprite://arcade/note/air_down_right",
        ];

        let mut imgs = Vec::new();
        for uri in keys {
            let img = resolve_and_decode_arcade_sprite(uri, read_game_data)
                .unwrap_or_else(|e| panic!("failed decoding {uri}: {e}"));
            assert_eq!((img.width, img.height), (256, 256));
            let tight = compute_tight_alpha_rect(&img);
            assert!(
                tight[2] >= 64 && tight[3] >= 64,
                "{uri} tight alpha rect too small: {tight:?}"
            );
            imgs.push(img);
        }

        // Verify left vs right tilt are actually mirrored (distinct pixel buffers!)
        assert_ne!(imgs[1].rgba, imgs[2].rgba, "air_up_left must differ from air_up_right");
        assert_ne!(imgs[4].rgba, imgs[5].rgba, "air_down_left must differ from air_down_right");
        // Verify #mesh=1 explicit fragment on sprite://svo/ works
        let via_frag =
            resolve_and_decode_arcade_sprite("sprite://svo/ntt_airup_04/0#mesh=1", read_game_data)
                .expect("svo #mesh=1");
        assert_eq!(via_frag, imgs[0]);
    }

    #[test]
    fn real_corpus_all_4_uri_schemes_and_dual_path_parity() {
        let data_dir = PathBuf::from("E:/Game/mate/data");
        if !data_dir.exists() {
            return;
        }

        // 1. sprite://svo/...
        let tap = resolve_and_decode_arcade_sprite("sprite://svo/ntt_tap_04/0", read_game_data)
            .expect("svo tap");
        assert_eq!((tap.width, tap.height), (256, 128));

        // 2. sprite://afb/... (direct + crop + tile + luma_alpha + nested SVO inside stage AFB)
        let jc = resolve_and_decode_arcade_sprite(
            "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,60,247,75",
            read_game_data,
        )
        .expect("afb judge jc");
        assert_eq!((jc.width, jc.height), (247, 75));

        let burst = resolve_and_decode_arcade_sprite(
            "sprite://afb/CHU_EF_Tap_reaction_v20/Tap_Reaction_JusticeCritical_v10#tile=8x8:4&luma_alpha",
            read_game_data,
        )
        .expect("afb burst tile");
        assert_eq!((burst.width, burst.height), (512, 512));

        // Nested SVO inside a stage AFB
        let stage_afb_path = data_dir.join("A000/stage/stage000000");
        if stage_afb_path.exists() {
            if let Some(first_afb) = std::fs::read_dir(&stage_afb_path)
                .ok()
                .and_then(|mut it| {
                    it.find_map(|e| {
                        let p = e.ok()?.path();
                        p.extension()
                            .and_then(|s| s.to_str())
                            .is_some_and(|s| s.eq_ignore_ascii_case("afb"))
                            .then_some(p)
                    })
                })
            {
                let stem = first_afb.file_stem().unwrap().to_string_lossy();
                let uri = format!("sprite://afb/stage/stage000000/{stem}/0");
                let stage_tex = resolve_and_decode_arcade_sprite(&uri, read_game_data)
                    .unwrap_or_else(|e| panic!("nested stage AFB decode failed for {uri}: {e}"));
                assert!(stage_tex.width > 0 && stage_tex.height > 0);
            }
        }

        // 3. sprite://uvc/...
        let digit3 = resolve_and_decode_arcade_sprite(
            "sprite://uvc/chu_mark_number_v10/3",
            read_game_data,
        )
        .expect("uvc digit 3");
        assert_eq!((digit3.width, digit3.height), (205, 128));

        let dmg_spark =
            resolve_and_decode_arcade_sprite("sprite://uvc/ntt_dmg/4:0", read_game_data)
                .expect("uvc ntt_dmg 4:0");
        assert_eq!((dmg_spark.width, dmg_spark.height), (256, 128));

        // 4. sprite://arcade/... dual-path parity against pre-baked extracted_ui_kit/
        let kit_dir = PathBuf::from("E:/ChuniPort/dist/extracted_ui_kit");
        let manifest_path = kit_dir.join("arcade_gfx_manifest.json");
        if manifest_path.exists() {
            let manifest_bytes = std::fs::read(&manifest_path).expect("read manifest");
            let manifest: ArcadeGfxManifest =
                serde_json::from_slice(&manifest_bytes).expect("parse manifest");
            assert_eq!(manifest.schema_version, 1);
            assert!(manifest.sprites.len() >= 100);

            let read_prebaked_only = |rel: &str| -> ChuniResult<Vec<u8>> {
                let p = PathBuf::from("E:/ChuniPort/dist").join(rel);
                std::fs::read(&p).map_err(|_| ChuniError::NotFound(rel.to_string()))
            };

            let prebaked_idx = ArcadeGfxIndex::from_vfs_reader(read_prebaked_only);
            assert!(prebaked_idx.manifest.is_some());

            for entry in &manifest.sprites {
                let png_path = kit_dir.join(&entry.png_rel_path);
                assert!(
                    png_path.exists(),
                    "missing exported PNG: {}",
                    png_path.display()
                );
                let png_bytes = std::fs::read(&png_path).expect("read png");
                assert_eq!(png_bytes.len() as u64, entry.png_size_bytes);
                let mut hasher = Sha256::new();
                hasher.update(&png_bytes);
                assert_eq!(hex::encode(hasher.finalize()), entry.sha256);

                let from_prebaked = prebaked_idx
                    .resolve_and_decode(&entry.uri, read_prebaked_only)
                    .unwrap_or_else(|e| panic!("prebaked resolve failed for {}: {e}", entry.uri));
                assert_eq!(from_prebaked.width, entry.width);
                assert_eq!(from_prebaked.height, entry.height);
                assert!(
                    entry.tight_alpha_rect[2] > 0 && entry.tight_alpha_rect[3] > 0,
                    "zero alpha pixels in {}",
                    entry.uri
                );

                // For non-composite entries, assert pixel-for-pixel equality with live container path!
                if entry.semantic_key != "vfx/tap_burst_jc_strip8" {
                    let from_live = resolve_and_decode_arcade_sprite(&entry.uri, read_game_data)
                        .unwrap_or_else(|e| panic!("live resolve failed for {}: {e}", entry.uri));
                    assert_eq!(
                        from_prebaked, from_live,
                        "prebaked vs live pixel mismatch for {}",
                        entry.uri
                    );
                }
            }
        }
    }
}
