//! Builds `E:/ChuniPort/dist/ui_atlas_manifest.json`, verifies 100% of `.srd`, `.h`, and `.dds`
//! corpus decodability, and pre-exports a curated high-frequency SurfRide UI sprite kit to
//! `E:/ChuniPort/dist/extracted_ui_kit/ui/`.

use chuni_media_img::{decode_dds_bytes, DecodedRgba};
use chuni_surfride::{extract_cropped_rgba, SrdHeaderEnums, SurfRideAtlasIndex};
use rayon::prelude::*;
use serde::Serialize;
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Instant;

#[derive(Debug, Serialize)]
struct ExportedUiSpriteEntry {
    key: String,
    category: String,
    rel_path: String,
    source_texture: String,
    crop_index: usize,
    rect_px: [i16; 4],
    width: u32,
    height: u32,
    sprite_uri: String,
    aliases: Vec<String>,
    png_bytes: usize,
    non_transparent_pixels: usize,
}

#[derive(Debug, Serialize)]
struct SurfrideUiKitManifest {
    schema_version: String,
    generator: String,
    sprite_count: usize,
    total_png_bytes: usize,
    categories: Vec<String>,
    sprites: Vec<ExportedUiSpriteEntry>,
}

fn atomic_write(path: &Path, data: &[u8]) -> Result<(), Box<dyn std::error::Error>> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let tmp = path.with_extension(format!(
        "{}.tmp",
        path.extension().and_then(|e| e.to_str()).unwrap_or("bin")
    ));
    fs::write(&tmp, data)?;
    if path.exists() {
        let _ = fs::remove_file(path);
    }
    fs::rename(&tmp, path)?;
    Ok(())
}

struct ExportSpec {
    category: &'static str,
    key: String,
    texture: &'static str,
    selector: String,
}

fn build_curated_export_specs() -> Vec<ExportSpec> {
    let mut specs = Vec::new();
    let mut add = |category: &'static str, key: &str, texture: &'static str, selector: &str| {
        specs.push(ExportSpec {
            category,
            key: key.to_string(),
            texture,
            selector: selector.to_string(),
        });
    };

    // 1) Advertise / Title (CHU_UI_Advertise_00_v250 + SEGA / ALL.Net logos)
    add("advertise", "title_wordmark_chunithm", "CHU_UI_Advertise_00_v250", "48");
    add("advertise", "title_sub_emblem_mate", "CHU_UI_Advertise_00_v250", "26");
    add("advertise", "title_jp_catchphrase", "CHU_UI_Advertise_00_v250", "37");
    add("advertise", "title_copyright_sega", "CHU_UI_Advertise_00_v250", "11");
    add("advertise", "title_copyright_font", "CHU_UI_Advertise_00_v250", "71");
    add("advertise", "logo_sega", "CHU_UI_Advertise_segalogo", "full");
    add("advertise", "logo_allnet", "CHU_UI_Advertise_Allnetlogo", "full");

    // 2) Theme Backgrounds (CHU_UI_Common_BK_00_x_verse_x + BK_01/02)
    add("background", "common_bk_00_x_verse_x", "CHU_UI_Common_BK_00_x_verse_x", "full");
    add("background", "common_bk_01_x_verse_x_full", "CHU_UI_Common_BK_01_x_verse_x", "full");
    add("background", "common_bk_02_x_verse_x_full", "CHU_UI_Common_BK_02_x_verse_x", "full");

    // 3) Transition Shutters (CHU_UI_Transition_v250)
    add("transition", "transition_ver_name", "CHU_UI_Transition_v250", "0");
    add("transition", "transition_sub_logo", "CHU_UI_Transition_v250", "1");

    // 4) Select MusicBox & Genre Tabs (CHU_UI_Select_musicbox_00, CHU_UI_select_genre_00)
    add("select", "musicbox_base_00", "CHU_UI_Select_musicbox_00", "0");
    add("select", "musicbox_level_base", "CHU_UI_Select_musicbox_00", "5");
    for d in 0..10 {
        add(
            "select",
            &format!("musicbox_level_digit_{d}"),
            "CHU_UI_Select_musicbox_00",
            &format!("{}", 9 + d),
        );
    }
    add("select", "genre_frame_metal", "CHU_UI_select_genre_00", "11");
    add("select", "genre_frame_gold", "CHU_UI_select_genre_00", "12");

    // 5) Player Rating Plates (CHU_UI_Common_rating_00_v13)
    add("rating", "rating_plate_base", "CHU_UI_Common_rating_00_v13", "0");
    for (tier, crop_idx) in [(0, 1), (1, 2), (2, 3), (3, 6), (4, 25)] {
        add(
            "rating",
            &format!("rating_plate_tier_{tier}"),
            "CHU_UI_Common_rating_00_v13",
            &crop_idx.to_string(),
        );
    }

    // 6) Result Banners & Award Badges (CHU_UI_Result_00_v16, CHU_UI_Result_01_v16)
    for i in 0..5 {
        add(
            "result",
            &format!("result_clear_banner_{i}"),
            "CHU_UI_Result_00_v16",
            &i.to_string(),
        );
    }
    add("result", "result_award_full_combo", "CHU_UI_Result_01_v16", "2");
    add("result", "result_award_all_justice", "CHU_UI_Result_01_v16", "3");
    add("result", "result_award_full_chain_0", "CHU_UI_Result_01_v16", "4");
    add("result", "result_award_full_chain_1", "CHU_UI_Result_01_v16", "5");

    // 7) Result Rank Glyphs (CHU_UI_Result_Rank_00)
    for (name, idx) in [
        ("rank_s", 25),
        ("rank_a", 26),
        ("rank_c", 27),
        ("rank_b", 28),
        ("rank_d", 34),
        ("rank_plus", 36),
        ("rank_new_record", 50),
    ] {
        add("rank", name, "CHU_UI_Result_Rank_00", &idx.to_string());
    }

    // 8) Result Score Digits (CHU_UI_Result_score_NUM_01_v250: 5 tiers x 11 glyphs = 55)
    let tiers = [
        ("normal", 0),
        ("bronze", 11),
        ("silver", 22),
        ("gold", 33),
        ("platinum", 44),
    ];
    for (tier_name, base) in tiers {
        for d in 0..10 {
            add(
                "score_digits",
                &format!("score_{tier_name}_{d}"),
                "CHU_UI_Result_score_NUM_01_v250",
                &(base + d).to_string(),
            );
        }
        add(
            "score_digits",
            &format!("score_{tier_name}_comma"),
            "CHU_UI_Result_score_NUM_01_v250",
            &(base + 10).to_string(),
        );
    }

    // 9) Timer & Track HUD (CHU_UI_Time_00_v10)
    for d in 0..10 {
        add(
            "time",
            &format!("time_digit_{d}"),
            "CHU_UI_Time_00_v10",
            &d.to_string(),
        );
    }
    add("time", "time_infinity", "CHU_UI_Time_00_v10", "10");
    add("time", "time_track_badge", "CHU_UI_Time_00_v10", "11");
    for d in 0..10 {
        add(
            "time",
            &format!("track_digit_{d}"),
            "CHU_UI_Time_00_v10",
            &(12 + d).to_string(),
        );
    }

    // 10) Playing HUD (CHU_UI_playing_00_v11)
    let diffs = [
        "basic",
        "advanced",
        "expert",
        "master",
        "ultima",
        "worldsend",
    ];
    for (i, diff) in diffs.iter().enumerate() {
        add(
            "playing",
            &format!("playing_hud_base_{diff}"),
            "CHU_UI_playing_00_v11",
            &i.to_string(),
        );
    }
    add("playing", "playing_judge_live_base", "CHU_UI_playing_00_v11", "6");
    add("playing", "playing_clear_gauge_0", "CHU_UI_playing_00_v11", "7");
    add("playing", "playing_clear_gauge_1", "CHU_UI_playing_00_v11", "8");
    for d in 0..10 {
        add(
            "playing",
            &format!("playing_judge_digit_{d}"),
            "CHU_UI_playing_00_v11",
            &(12 + d).to_string(),
        );
    }

    specs
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let t0 = Instant::now();
    let data_root = PathBuf::from("E:/Game/mate/data");
    let surfboard_dir = data_root.join("surfboard");
    let manifest_out = PathBuf::from("E:/ChuniPort/dist/ui_atlas_manifest.json");
    let ui_kit_root = PathBuf::from("E:/ChuniPort/dist/extracted_ui_kit/ui");

    println!("[1/4] Indexing SurfRide corpus from {} ...", surfboard_dir.display());
    let index = SurfRideAtlasIndex::from_surfboard_dir(&surfboard_dir)?;
    let sum = index.summary();
    let total_h_enums: usize = index
        .header_enums()
        .values()
        .map(SrdHeaderEnums::total_enum_count)
        .sum();
    println!(
        "      Indexed {} .srd, {} .h ({} enums), {} scenes, {} layers, {} casts, {} texture/*.dds (+{} extra), {} crops in {:.2}s",
        sum.srd_project_count,
        sum.header_file_count,
        total_h_enums,
        sum.scene_count,
        sum.layer_count,
        sum.cast_count,
        sum.dds_texture_count,
        index.extra_dds_files().len(),
        sum.total_srd_crop_entries,
        t0.elapsed().as_secs_f64()
    );

    // 2) Verify decodability of ALL 359 surfboard/texture/*.dds + 1 testMode/*.dds via chuni-media-img
    let t_dds = Instant::now();
    let mut all_dds_paths: Vec<String> = index
        .textures()
        .iter()
        .filter_map(|t| t.dds_rel_path.clone())
        .collect();
    for extra in index.extra_dds_files().keys() {
        if !all_dds_paths.contains(extra) {
            all_dds_paths.push(extra.clone());
        }
    }
    all_dds_paths.sort();

    println!(
        "[2/4] Verifying RGBA8888 decodability of all {} .dds UI textures in parallel ...",
        all_dds_paths.len()
    );
    let dds_verify_results: Result<Vec<(String, u32, u32)>, String> = all_dds_paths
        .par_iter()
        .map(|rel| {
            let full = data_root.join(rel);
            let bytes = fs::read(&full).map_err(|e| format!("read {rel}: {e}"))?;
            let decoded =
                decode_dds_bytes(&bytes).map_err(|e| format!("decode {rel}: {e}"))?;
            decoded
                .validate()
                .map_err(|e| format!("validate {rel}: {e}"))?;
            Ok((rel.clone(), decoded.width, decoded.height))
        })
        .collect();
    let verified_dds = dds_verify_results.map_err(|e| format!("DDS verify failed: {e}"))?;
    println!(
        "      Verified {}/{} .dds textures decoded cleanly in {:.2}s",
        verified_dds.len(),
        all_dds_paths.len(),
        t_dds.elapsed().as_secs_f64()
    );

    // 3) Atomically write E:/ChuniPort/dist/ui_atlas_manifest.json
    println!("[3/4] Writing {} ...", manifest_out.display());
    let manifest_json = index.to_manifest_json_pretty()?;
    atomic_write(&manifest_out, manifest_json.as_bytes())?;
    println!(
        "      Wrote ui_atlas_manifest.json ({} bytes) and verified round-trip load...",
        manifest_json.len()
    );
    let reloaded = SurfRideAtlasIndex::from_manifest_json(manifest_json.as_bytes())?;
    assert_eq!(reloaded.summary().srd_project_count, sum.srd_project_count);
    assert_eq!(reloaded.summary().dds_texture_count, sum.dds_texture_count);

    // 4) Pre-export curated high-frequency SurfRide UI sprite pack to extracted_ui_kit/ui/
    let t_exp = Instant::now();
    let specs = build_curated_export_specs();
    println!(
        "[4/4] Exporting {} curated SurfRide UI PNG sprites into {} ...",
        specs.len(),
        ui_kit_root.display()
    );

    // Decode each referenced atlas texture once
    let mut atlas_cache: HashMap<String, DecodedRgba> = HashMap::new();
    let mut exported_entries = Vec::with_capacity(specs.len());
    let mut categories = Vec::new();
    let mut total_png_bytes = 0usize;

    for spec in &specs {
        let uri = format!("sprite://srd/{}/{}", spec.texture, spec.selector);
        let resolved = index.resolve_sprite_uri(&uri)?;
        let atlas = if let Some(cached) = atlas_cache.get(&resolved.dds_vfs_rel_path) {
            cached
        } else {
            let full = data_root.join(&resolved.dds_vfs_rel_path);
            let bytes = fs::read(&full)?;
            let decoded = decode_dds_bytes(&bytes)?;
            atlas_cache.insert(resolved.dds_vfs_rel_path.clone(), decoded);
            atlas_cache.get(&resolved.dds_vfs_rel_path).unwrap()
        };

        let cropped = extract_cropped_rgba(atlas, &resolved)?;
        cropped.validate()?;

        let non_transparent_pixels = cropped
            .rgba
            .chunks_exact(4)
            .filter(|px| px[3] > 0)
            .count();
        if non_transparent_pixels == 0 {
            return Err(format!(
                "exported sprite '{}' ({uri}) had 0 non-transparent pixels",
                spec.key
            )
            .into());
        }

        let png_bytes = cropped.to_png_bytes()?;
        let rel_path = format!("{}/{}.png", spec.category, spec.key);
        let out_path = ui_kit_root.join(&rel_path);
        atomic_write(&out_path, &png_bytes)?;

        if !categories.iter().any(|c: &String| c == spec.category) {
            categories.push(spec.category.to_string());
        }
        total_png_bytes += png_bytes.len();

        let canonical_selector = resolved
            .crop
            .aliases
            .first()
            .cloned()
            .unwrap_or_else(|| spec.selector.clone());

        exported_entries.push(ExportedUiSpriteEntry {
            key: spec.key.clone(),
            category: spec.category.to_string(),
            rel_path,
            source_texture: resolved.texture_stem.clone(),
            crop_index: resolved.crop.index,
            rect_px: [
                resolved.crop.left,
                resolved.crop.top,
                resolved.crop.right,
                resolved.crop.bottom,
            ],
            width: cropped.width,
            height: cropped.height,
            sprite_uri: format!(
                "sprite://srd/{}/{}",
                resolved.texture_stem, canonical_selector
            ),
            aliases: resolved.crop.aliases.clone(),
            png_bytes: png_bytes.len(),
            non_transparent_pixels,
        });
    }

    let kit_manifest = SurfrideUiKitManifest {
        schema_version: "1.0".to_string(),
        generator: "chuni-surfride".to_string(),
        sprite_count: exported_entries.len(),
        total_png_bytes,
        categories,
        sprites: exported_entries,
    };
    let kit_manifest_path = ui_kit_root.join("surfride_ui_kit_manifest.json");
    let kit_json = serde_json::to_string_pretty(&kit_manifest)?;
    atomic_write(&kit_manifest_path, kit_json.as_bytes())?;

    println!(
        "      Exported {} verified RGBA8888 PNG sprites ({} bytes total) + surfride_ui_kit_manifest.json in {:.2}s",
        kit_manifest.sprite_count,
        kit_manifest.total_png_bytes,
        t_exp.elapsed().as_secs_f64()
    );
    println!("DONE in {:.2}s!", t0.elapsed().as_secs_f64());
    Ok(())
}
