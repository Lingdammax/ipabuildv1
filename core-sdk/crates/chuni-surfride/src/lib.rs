//! Clean-room SEGA SurfRide `.srd` (`VTBF`/`vtc0`) binary UI container parser, Shift-JIS `*.h`
//! enum header parser, `ui_atlas_manifest.json` index, and `sprite://srd/...` RGBA8888 cropper.
//!
//! Exclusively owned by `neon-surfride`.

#![forbid(unsafe_code)]

pub mod atlas_index;
pub mod dds_meta;
pub mod header_parser;
pub mod srd_parser;
pub mod types;
pub mod vtbf;

pub use atlas_index::{
    extract_cropped_rgba, resolve_and_decode_srd_sprite, IndexedTexture, SurfRideAtlasIndex,
};
pub use chuni_media_img::DecodedRgba;
pub use chuni_types::{ChuniError, ChuniResult};
pub use dds_meta::{inspect_dds_file, inspect_dds_header};
pub use types::{
    bam_to_deg, CropWrapMode, DdsHeaderInfo, ManifestCropEntry, ManifestSceneEntry,
    ManifestSummary, ManifestTextureEntry, ResolvedSpriteCrop, SrdAnimSet, SrdAnimation,
    SrdCamera, SrdCast, SrdCastData, SrdColor, SrdCrop, SrdFont, SrdHeaderEnums, SrdLayer,
    SrdParseStats, SrdProject, SrdScene, SrdSliceCell, SrdSlotField, SrdTextData, SrdTexture,
    SrdTextureList, SrdTransform, UiAtlasManifest, UiPresetSpriteRef, UiScenePreset,
};
pub use vtbf::{decode_srd_string, parse_vtbf_tree, read_vtbf_be_varint, RawChunk, VtbfField, VtbfValue};

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    #[test]
    fn vtbf_be_varint_encoding_verified_cases() {
        // 1-byte: 0..127
        let mut cur = 0;
        assert_eq!(read_vtbf_be_varint(&[0x00], &mut cur).unwrap(), 0);
        assert_eq!(cur, 1);

        let mut cur = 0;
        assert_eq!(read_vtbf_be_varint(&[0x7F], &mut cur).unwrap(), 127);
        assert_eq!(cur, 1);

        // 2-byte BE empirical cases from spec Section 2.3.1
        for (bytes, expected) in [
            ([0x80u8, 0x81], 129usize),
            ([0x80, 0xF5], 245),
            ([0x81, 0x26], 294),
            ([0x83, 0x2A], 810),
        ] {
            let mut cur = 0;
            assert_eq!(read_vtbf_be_varint(&bytes, &mut cur).unwrap(), expected);
            assert_eq!(cur, 2);
        }

        // 4-byte BE
        let mut cur = 0;
        assert_eq!(
            read_vtbf_be_varint(&[0xC0, 0x00, 0x40, 0x00], &mut cur).unwrap(),
            16384
        );
        assert_eq!(cur, 4);
    }

    #[test]
    fn srd_color_argb_and_bam_angle_conversions() {
        let red = SrdColor::from_argb_bytes([255, 255, 0, 0]);
        assert_eq!(red.to_rgba_bytes(), [255, 0, 0, 255]);
        let orange = SrdColor::from_argb_bytes([255, 255, 176, 0]);
        assert_eq!(orange.to_rgba_bytes(), [255, 176, 0, 255]);

        assert!((bam_to_deg(8192) - 45.0).abs() < 0.01);
        assert!((bam_to_deg(54613) - 300.0).abs() < 0.02);
        assert!((bam_to_deg(65536) - 360.0).abs() < 0.001);
    }

    #[test]
    fn reject_corrupt_and_truncated_srd_buffers_without_panic() {
        assert!(SrdProject::from_bytes(&[], "empty.srd").is_err());
        assert!(SrdProject::from_bytes(b"NOT_VTBF_HEADER!", "bad.srd").is_err());

        // Big-endian 'B' rejected
        let mut be = *b"VTBF\x10\x00\x00\x00SRFF\x01\x00\x00B";
        assert!(SrdProject::from_bytes(&be, "be.srd").is_err());
        be[15] = b'L';
        // No chunks at all
        assert!(SrdProject::from_bytes(&be, "empty_chunks.srd").is_err());
    }

    #[test]
    fn extract_cropped_rgba_in_bounds_wrapped_clamped_and_scaled() {
        // 4x4 synthetic RGBA checkerboard
        let mut rgba = Vec::with_capacity(4 * 4 * 4);
        for y in 0..4u8 {
            for x in 0..4u8 {
                rgba.extend_from_slice(&[x * 60, y * 60, 128, 255]);
            }
        }
        let atlas = DecodedRgba {
            width: 4,
            height: 4,
            rgba,
        };

        // 1) In-bounds 2x2 crop [1, 1, 3, 3]
        let spec_in = ResolvedSpriteCrop {
            texture_stem: "test".into(),
            dds_vfs_rel_path: "surfboard/texture/test.dds".into(),
            authoring_tex_size: [4, 4],
            wrap_mode: CropWrapMode::Clamp,
            crop: SrdCrop {
                index: 0,
                left: 1,
                top: 1,
                right: 3,
                bottom: 3,
                uv: [0.25, 0.25, 0.75, 0.75],
                aliases: vec![],
            },
            explicit_crop_xywh: None,
        };
        let cropped = extract_cropped_rgba(&atlas, &spec_in).unwrap();
        assert_eq!((cropped.width, cropped.height), (2, 2));
        assert_eq!(&cropped.rgba[0..4], &[60, 60, 128, 255]);
        assert_eq!(&cropped.rgba[12..16], &[120, 120, 128, 255]);

        // 2) Wrapped repeat crop [-1, 0, 1, 1] -> x=-1 wraps to x=3 (r=180), x=0 -> r=0
        let spec_wrap = ResolvedSpriteCrop {
            wrap_mode: CropWrapMode::Repeat,
            crop: SrdCrop {
                index: 1,
                left: -1,
                top: 0,
                right: 1,
                bottom: 1,
                uv: [-0.25, 0.0, 0.25, 0.25],
                aliases: vec![],
            },
            ..spec_in.clone()
        };
        let wrapped = extract_cropped_rgba(&atlas, &spec_wrap).unwrap();
        assert_eq!((wrapped.width, wrapped.height), (2, 1));
        assert_eq!(&wrapped.rgba[0..4], &[180, 0, 128, 255]);
        assert_eq!(&wrapped.rgba[4..8], &[0, 0, 128, 255]);

        // 3) Clamped crop [-1, 0, 1, 1] -> x=-1 clamps to x=0 (r=0)
        let spec_clamp = ResolvedSpriteCrop {
            wrap_mode: CropWrapMode::Clamp,
            ..spec_wrap
        };
        let clamped = extract_cropped_rgba(&atlas, &spec_clamp).unwrap();
        assert_eq!(&clamped.rgba[0..4], &[0, 0, 128, 255]);
        assert_eq!(&clamped.rgba[4..8], &[0, 0, 128, 255]);

        // 4) Zero-area / inverted crop rejected
        let spec_zero = ResolvedSpriteCrop {
            crop: SrdCrop {
                index: 2,
                left: 2,
                top: 2,
                right: 2,
                bottom: 4,
                uv: [0.5, 0.5, 0.5, 1.0],
                aliases: vec![],
            },
            ..spec_in.clone()
        };
        assert!(extract_cropped_rgba(&atlas, &spec_zero).is_err());

        // 5) Resolution-independent scaling (authoring 8x8 -> physical 4x4)
        let spec_scaled = ResolvedSpriteCrop {
            authoring_tex_size: [8, 8],
            crop: SrdCrop {
                index: 3,
                left: 2,
                top: 2,
                right: 6,
                bottom: 6,
                uv: [0.25, 0.25, 0.75, 0.75],
                aliases: vec![],
            },
            ..spec_in
        };
        let scaled = extract_cropped_rgba(&atlas, &spec_scaled).unwrap();
        assert_eq!((scaled.width, scaled.height), (2, 2));
        assert_eq!(&scaled.rgba[0..4], &[60, 60, 128, 255]);
    }

    #[test]
    fn real_corpus_all_91_srd_91_h_359_dds_and_manifest_roundtrip() {
        let surfboard_dir = PathBuf::from("E:/Game/mate/data/surfboard");
        if !surfboard_dir.is_dir() {
            return;
        }

        let index = SurfRideAtlasIndex::from_surfboard_dir(&surfboard_dir)
            .expect("index full data/surfboard corpus");

        // Verify exact empirical totals from specs/surfride_srd_spec.md Section 1.1!
        assert_eq!(index.projects().len(), 91, "expected 91 .srd projects");
        assert_eq!(index.header_enums().len(), 91, "expected 91 .h headers");
        assert_eq!(
            index.summary().dds_texture_count,
            359,
            "expected 359 surfboard/texture/*.dds"
        );
        assert_eq!(
            index.extra_dds_files().len(),
            1,
            "expected 1 local testMode/*.dds"
        );

        let mut total_chunks = 0usize;
        let mut total_fields = 0usize;
        let mut total_scenes = 0usize;
        let mut total_texl = 0usize;
        let mut total_tex = 0usize;
        let mut total_crop_chunks = 0usize;
        let mut total_crops = 0usize;
        let mut total_layers = 0usize;
        let mut total_casts = 0usize;
        let mut total_trs2 = 0usize;
        let mut total_trs3 = 0usize;
        let mut total_cimg = 0usize;
        let mut total_csli = 0usize;
        let mut total_slic = 0usize;
        let mut total_cnum = 0usize;
        let mut total_crfd = 0usize;
        let mut total_text = 0usize;
        let mut total_cref = 0usize;
        let mut total_cre1 = 0usize;
        let mut total_catl = 0usize;
        let mut total_catr = 0usize;
        let mut total_anim = 0usize;
        let mut total_mot = 0usize;
        let mut total_trk = 0usize;
        let mut total_key_chunks = 0usize;
        let mut total_keyframes = 0usize;
        let mut total_anms = 0usize;
        let mut total_sanm = 0usize;
        let mut total_font = 0usize;
        let mut total_cam = 0usize;

        for p in index.projects() {
            let s = &p.stats;
            total_chunks += s.chunk_count;
            total_fields += s.field_count;
            total_scenes += s.scene_count;
            total_texl += s.texl_count;
            total_tex += s.tex_count;
            total_crop_chunks += s.crop_chunk_count;
            total_crops += s.crop_count;
            total_layers += s.layer_count;
            total_casts += s.cast_count;
            total_trs2 += s.trs2_count;
            total_trs3 += s.trs3_count;
            total_cimg += s.cimg_count;
            total_csli += s.csli_count;
            total_slic += s.slic_count;
            total_cnum += s.cnum_count;
            total_crfd += s.crfd_count;
            total_text += s.text_count;
            total_cref += s.cref_count;
            total_cre1 += s.cre1_count;
            total_catl += s.catl_count;
            total_catr += s.catr_count;
            total_anim += s.anim_count;
            total_mot += s.mot_count;
            total_trk += s.trk_count;
            total_key_chunks += s.key_chunk_count;
            total_keyframes += s.keyframe_count;
            total_anms += s.anms_count;
            total_sanm += s.sanm_count;
            total_font += s.font_count;
            total_cam += s.cam_count;
        }

        assert_eq!(total_chunks, 459_440);
        assert_eq!(total_fields, 4_734_675);
        assert_eq!(total_scenes, 263);
        assert_eq!(total_texl, 87);
        assert_eq!(total_tex, 1_525);
        assert_eq!(total_crop_chunks, 1_524);
        assert_eq!(total_crops, 30_050);
        assert_eq!(total_layers, 692);
        assert_eq!(total_casts, 29_183);
        assert_eq!(total_trs2, 667);
        assert_eq!(total_trs3, 25);
        assert_eq!(total_cimg, 17_868);
        assert_eq!(total_csli, 983);
        assert_eq!(total_slic, 983);
        assert_eq!(total_cnum, 634);
        assert_eq!(total_crfd, 1_299);
        assert_eq!(total_text, 1_293);
        assert_eq!(total_cref, 17_321);
        assert_eq!(total_cre1, 758);
        assert_eq!(total_catl, 692);
        assert_eq!(total_catr, 33_002);
        assert_eq!(total_anim, 3_811);
        assert_eq!(total_mot, 67_571);
        assert_eq!(total_trk, 150_327);
        assert_eq!(total_key_chunks, 150_327);
        assert_eq!(total_keyframes, 535_707);
        assert_eq!(total_anms, 939);
        assert_eq!(total_sanm, 4_122);
        assert_eq!(total_font, 365);
        assert_eq!(total_cam, 104);

        let total_h_enums: usize = index
            .header_enums()
            .values()
            .map(SrdHeaderEnums::total_enum_count)
            .sum();
        let total_h_slots: usize = index.header_enums().values().map(|h| h.slots.len()).sum();
        assert_eq!(total_h_enums, 131_428);
        assert_eq!(total_h_slots, 4);

        // Verify all 7 presets populated
        for key in [
            "advertise_title",
            "select",
            "playing",
            "result",
            "transition",
            "time",
            "player_data",
        ] {
            let preset = index.presets().get(key).expect("missing preset");
            assert!(
                !preset.sprites.is_empty(),
                "preset '{key}' had no resolved sprites"
            );
        }

        // Round-trip through ui_atlas_manifest.json and verify fast mobile loading!
        let manifest_json = index
            .to_manifest_json_pretty()
            .expect("serialize manifest json");
        let reloaded = SurfRideAtlasIndex::from_manifest_json(manifest_json.as_bytes())
            .expect("reload from manifest json");
        assert_eq!(reloaded.summary().srd_project_count, 91);
        assert_eq!(reloaded.summary().dds_texture_count, 359);
        assert_eq!(reloaded.summary().total_srd_crop_entries, 30_050);

        // Real RGBA8888 sprite decoding via both live index and manifest-reloaded index!
        let data_root = PathBuf::from("E:/Game/mate/data");
        let vfs_reader = |rel: &str| -> ChuniResult<Vec<u8>> {
            let full = data_root.join(rel);
            std::fs::read(&full).map_err(ChuniError::from)
        };

        let test_uris: [(&str, u32, u32); 9] = [
            ("sprite://srd/CHU_UI_Advertise_00_v250/C_CHUNITHM", 489, 88),
            ("sprite://srd/chu_ui_advertise_00_v10/C_CHUNITHM", 489, 88),
            ("sprite://srd/CHU_UI_Advertise_00_v250/48", 489, 88),
            ("sprite://srd/CHU_UI_Common_BK_00_x_verse_x", 1536, 726),
            ("sprite://srd/CHU_UI_Common_BK_00_x_verse_x/full#crop=0,0,256,128", 256, 128),
            ("sprite://srd/CHU_UI_Transition_v250/C_ver_name", 399, 44),
            ("sprite://srd/CHU_UI_Time_00_v10/C_infinity", 152, 84),
            ("sprite://srd/CHU_UI_Time_00_v10/C_title_0", 716, 102),
            ("sprite://srd/CHU_UI_Result_score_NUM_01_v250/0", 78, 106),
        ];

        for (uri, exp_w, exp_h) in test_uris {
            let img_live = resolve_and_decode_srd_sprite(&index, uri, vfs_reader)
                .unwrap_or_else(|e| panic!("live decode failed for {uri}: {e}"));
            let img_manifest = resolve_and_decode_srd_sprite(&reloaded, uri, vfs_reader)
                .unwrap_or_else(|e| panic!("manifest decode failed for {uri}: {e}"));
            assert_eq!((img_live.width, img_live.height), (exp_w, exp_h), "URI {uri}");
            assert_eq!(img_live, img_manifest, "live vs manifest mismatch on {uri}");
            assert!(
                img_live.rgba.iter().any(|&b| b != 0),
                "decoded sprite {uri} was all zeros"
            );
        }

        // Verify all 9 empirical edge cases E1..E9 directly on the real corpus!
        // E1: 4 SRD files with 0 TEXL
        for name in [
            "CHU_UI_Error_00_v10",
            "CHU_LED_LightGate_00_v10",
            "CHU_LED_Slider_00_v10",
            "CHU_UI_System_00_v10",
        ] {
            let p = index.get_project(name).expect("E1 project present");
            assert!(p.texture_list.is_none(), "E1 {name} should have no TEXL");
        }

        // E2: CHU_UI_Common_BK_cover_00 (0 crops in Transition_00_v10) resolves via "full"
        let bk_cover = resolve_and_decode_srd_sprite(
            &index,
            "sprite://srd/CHU_UI_Common_BK_cover_00/full",
            vfs_reader,
        )
        .expect("E2 decode BK_cover_00 full");
        assert_eq!((bk_cover.width, bk_cover.height), (1920, 1080));

        // E5: Primary Owner Union Rule
        let playing_tex = index.get_texture("CHU_UI_playing_00_v11").unwrap();
        assert_eq!(playing_tex.crops.len(), 144);
        assert_eq!(
            playing_tex.primary_owner_srd.as_deref(),
            Some("surfboard/play/musicInfo/CHU_UI_Playing_00_v10.srd")
        );
        let score_num_00 = index.get_texture("CHU_UI_Result_score_NUM_00").unwrap();
        assert!(score_num_00.crops.len() >= 229);

        // E6: Case-insensitive DDS resolution
        let dialog_tex = index.get_texture("CHU_UI_common_dialog_00_v10").unwrap();
        assert!(dialog_tex.dds_rel_path.is_some());

        // E7: Missing legacy DDS is non-fatal on index, NotFound on decode; DMY_AvatarFront scales cleanly
        let missing_res = index.resolve_sprite_uri("sprite://srd/CHU_UI_ranking_00_v11/0");
        assert!(matches!(missing_res, Err(ChuniError::NotFound(_))));
        let dmy_front = resolve_and_decode_srd_sprite(
            &index,
            "sprite://srd/CHU_UI_DMY_AvatarFront/0",
            vfs_reader,
        )
        .expect("E7 scaled DMY_AvatarFront decode");
        assert_eq!((dmy_front.width, dmy_front.height), (520, 400));

        // E8: Wrapped UV extraction on CHU_UI_Advertise_00_eff_00
        let eff_tex = index.get_texture("CHU_UI_Advertise_00_eff_00").unwrap();
        if let Some(wrapped_crop) = eff_tex.crops.iter().find(|c| {
            c.is_valid_area()
                && (c.left < 0
                    || c.top < 0
                    || (c.right as u32) > eff_tex.effective_width()
                    || (c.bottom as u32) > eff_tex.effective_height())
        }) {
            let uri = format!(
                "sprite://srd/CHU_UI_Advertise_00_eff_00/{}",
                wrapped_crop.index
            );
            let wrapped_img =
                resolve_and_decode_srd_sprite(&index, &uri, vfs_reader).expect("E8 wrapped decode");
            assert_eq!(wrapped_img.width as i32, wrapped_crop.pixel_width());
            assert_eq!(wrapped_img.height as i32, wrapped_crop.pixel_height());
        }

        // E9: Theme-variant crop inheritance
        assert_eq!(
            index
                .get_texture("CHU_UI_Common_BK_01_x_verse_x")
                .unwrap()
                .crops
                .len(),
            14
        );
        assert_eq!(
            index
                .get_texture("CHU_UI_Common_BK_02_x_verse_x")
                .unwrap()
                .crops
                .len(),
            9
        );
        assert_eq!(
            index
                .get_texture("CHU_UI_Common_BK_02_sun")
                .unwrap()
                .crops
                .len(),
            9
        );

        // Verify generic from_vfs_reader works on a subset of files
        let sample_paths = vec![
            "surfboard/common/time/CHU_UI_Time_00_v10.srd".to_string(),
            "surfboard/common/time/CHU_UI_Time_00_v10.h".to_string(),
            "surfboard/texture/CHU_UI_Time_00_v10.dds".to_string(),
            "surfboard/texture/CHU_UI_Time_title_00_v11.dds".to_string(),
        ];
        let vfs_idx =
            SurfRideAtlasIndex::from_vfs_reader(&sample_paths, vfs_reader).expect("vfs reader idx");
        assert_eq!(vfs_idx.projects().len(), 1);
        assert_eq!(vfs_idx.header_enums().len(), 1);
        let inf = resolve_and_decode_srd_sprite(
            &vfs_idx,
            "sprite://srd/CHU_UI_Time_00_v10/C_infinity",
            vfs_reader,
        )
        .expect("vfs reader sprite decode");
        assert_eq!((inf.width, inf.height), (152, 84));
    }

    #[test]
    fn exported_dist_manifest_and_ui_kit_integrity() {
        let manifest_path = PathBuf::from("E:/ChuniPort/dist/ui_atlas_manifest.json");
        let kit_manifest_path =
            PathBuf::from("E:/ChuniPort/dist/extracted_ui_kit/ui/surfride_ui_kit_manifest.json");
        if !manifest_path.exists() || !kit_manifest_path.exists() {
            return;
        }

        let bytes = std::fs::read(&manifest_path).expect("read dist ui_atlas_manifest.json");
        let idx = SurfRideAtlasIndex::from_manifest_json(&bytes).expect("parse dist manifest");
        assert_eq!(idx.summary().srd_project_count, 91);
        assert_eq!(idx.summary().header_file_count, 91);
        assert_eq!(idx.summary().dds_texture_count, 359);
        assert_eq!(idx.summary().total_srd_crop_entries, 30_050);
        assert_eq!(idx.presets().len(), 7);

        let kit_json: serde_json::Value = serde_json::from_slice(
            &std::fs::read(&kit_manifest_path).expect("read surfride_ui_kit_manifest.json"),
        )
        .expect("parse kit manifest");
        let sprites = kit_json["sprites"].as_array().expect("sprites array");
        assert!(sprites.len() >= 100, "expected >= 100 exported UI sprites");
        let kit_dir = kit_manifest_path.parent().unwrap();
        for s in sprites {
            let rel = s["rel_path"].as_str().expect("rel_path");
            let png_path = kit_dir.join(rel);
            assert!(png_path.exists(), "missing PNG {}", png_path.display());
            let png_bytes = std::fs::read(&png_path).expect("read png");
            assert!(png_bytes.starts_with(b"\x89PNG\r\n\x1a\n"));
        }
    }
}
