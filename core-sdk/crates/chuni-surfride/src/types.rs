//! Strongly-typed SurfRide `.srd` container, `.h` enum, and `ui_atlas_manifest.json` data models.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// 4-channel SurfRide color (`tdesc = 0x0C`, wire order `[A, R, G, B]`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
pub struct SrdColor {
    pub a: u8,
    pub r: u8,
    pub g: u8,
    pub b: u8,
}

impl SrdColor {
    pub const WHITE: Self = Self {
        a: 255,
        r: 255,
        g: 255,
        b: 255,
    };

    pub const BLACK_OPAQUE: Self = Self {
        a: 255,
        r: 0,
        g: 0,
        b: 0,
    };

    #[inline]
    pub const fn from_argb_bytes(bytes: [u8; 4]) -> Self {
        Self {
            a: bytes[0],
            r: bytes[1],
            g: bytes[2],
            b: bytes[3],
        }
    }

    #[inline]
    pub const fn to_rgba_bytes(self) -> [u8; 4] {
        [self.r, self.g, self.b, self.a]
    }
}

/// Convert a SEGA BAM (`angle32`) value (`65536 == 360.0 deg`) into degrees.
#[inline]
pub fn bam_to_deg(bam: i32) -> f32 {
    (bam as f32) * (360.0 / 65536.0)
}

/// Empirical parsing statistics collected per `.srd` file.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SrdParseStats {
    pub file_size_bytes: usize,
    pub chunk_count: usize,
    pub field_count: usize,
    pub scene_count: usize,
    pub texl_count: usize,
    pub tex_count: usize,
    pub crop_chunk_count: usize,
    pub crop_count: usize,
    pub layer_count: usize,
    pub cast_count: usize,
    pub trs2_count: usize,
    pub trs3_count: usize,
    pub cimg_count: usize,
    pub csli_count: usize,
    pub slic_count: usize,
    pub cnum_count: usize,
    pub crfd_count: usize,
    pub text_count: usize,
    pub cref_count: usize,
    pub cre1_count: usize,
    pub catl_count: usize,
    pub catr_count: usize,
    pub anim_count: usize,
    pub mot_count: usize,
    pub trk_count: usize,
    pub key_chunk_count: usize,
    pub keyframe_count: usize,
    pub anms_count: usize,
    pub sanm_count: usize,
    pub font_count: usize,
    pub cam_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdCamera {
    pub eye: [f32; 3],
    pub target: [f32; 3],
    pub fov_bam: i32,
    pub fov_deg: f32,
    pub near_z: f32,
    pub far_z: f32,
}

impl Default for SrdCamera {
    fn default() -> Self {
        Self {
            eye: [0.0, 0.0, 1000.0],
            target: [0.0, 0.0, 0.0],
            fov_bam: 8191,
            fov_deg: bam_to_deg(8191),
            near_z: 10.0,
            far_z: 100000.0,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdFont {
    pub font_file: String,
    pub font_kind: u32,
    pub font_flags: u16,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdProject {
    pub name: String,
    pub srd_rel_path: String,
    pub format_rev: i32,
    pub start_frame: i32,
    pub end_frame: i32,
    pub scenes: Vec<SrdScene>,
    pub texture_list: Option<SrdTextureList>,
    pub fonts: Vec<String>,
    #[serde(default)]
    pub font_entries: Vec<SrdFont>,
    #[serde(default)]
    pub cameras: Vec<SrdCamera>,
    pub custom_attrs: BTreeMap<String, String>,
    #[serde(default)]
    pub stats: SrdParseStats,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdScene {
    pub name: String,
    pub width: u16,
    pub height: u16,
    pub bg_color: SrdColor,
    #[serde(default)]
    pub cameras: Vec<SrdCamera>,
    pub layers: Vec<SrdLayer>,
    pub anim_sets: Vec<SrdAnimSet>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SrdTextureList {
    pub name: String,
    pub textures: Vec<SrdTexture>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum CropWrapMode {
    #[default]
    Clamp,
    Repeat,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdTexture {
    pub index: usize,
    pub texture_stem: String,
    pub width: u16,
    pub height: u16,
    pub flags: u32,
    pub wrap_mode: CropWrapMode,
    pub crops: Vec<SrdCrop>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SrdCrop {
    pub index: usize,
    /// Exclusive right/bottom pixel coordinates `[left, top, right, bottom]` (`fid = 0x65`).
    pub left: i16,
    pub top: i16,
    pub right: i16,
    pub bottom: i16,
    /// Normalized UVs `[u0, v0, u1, v1]` relative to `SrdTexture.(width, height)`.
    pub uv: [f32; 4],
    /// Deterministic semantic aliases derived from referencing `NODE` casts (e.g. `C_CHUNITHM`).
    #[serde(default)]
    pub aliases: Vec<String>,
}

impl SrdCrop {
    #[inline]
    pub fn pixel_width(&self) -> i32 {
        (self.right as i32) - (self.left as i32)
    }

    #[inline]
    pub fn pixel_height(&self) -> i32 {
        (self.bottom as i32) - (self.top as i32)
    }

    #[inline]
    pub fn is_valid_area(&self) -> bool {
        self.right > self.left && self.bottom > self.top
    }

    /// Construct a full-sheet synthetic crop for a texture of dimensions `(width, height)`.
    pub fn full_sheet(width: u16, height: u16) -> Self {
        Self {
            index: 0,
            left: 0,
            top: 0,
            right: width.min(i16::MAX as u16) as i16,
            bottom: height.min(i16::MAX as u16) as i16,
            uv: [0.0, 0.0, 1.0, 1.0],
            aliases: vec!["full".to_string()],
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdLayer {
    pub name: String,
    pub flags: u32,
    pub layer_mask: Vec<u8>,
    pub casts: Vec<SrdCast>,
    pub animations: Vec<SrdAnimation>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdCast {
    pub index: usize,
    pub name: String,
    pub header_enum_name: Option<String>,
    pub node_flags: u32,
    pub first_child_idx: Option<u16>,
    pub next_sibling_idx: Option<u16>,
    pub transform: SrdTransform,
    pub data: SrdCastData,
    pub slot_index: Option<i32>,
    pub custom_attrs: BTreeMap<String, String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum SrdTransform {
    Trs2 {
        translation: [f32; 2],
        rotation_deg: f32,
        scale: [f32; 2],
        visible: bool,
        material_color: SrdColor,
        illumination_color: SrdColor,
    },
    Trs3 {
        translation: [f32; 3],
        rotation_deg: [f32; 3],
        scale: [f32; 3],
        visible: bool,
        material_color: SrdColor,
        illumination_color: SrdColor,
    },
}

impl Default for SrdTransform {
    fn default() -> Self {
        Self::Trs2 {
            translation: [0.0, 0.0],
            rotation_deg: 0.0,
            scale: [1.0, 1.0],
            visible: true,
            material_color: SrdColor::WHITE,
            illumination_color: SrdColor::BLACK_OPAQUE,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdSliceCell {
    pub flags: u32,
    pub width: u16,
    pub height: u16,
    pub pattern_index: i16,
    pub material_color: SrdColor,
    pub vertex_colors: [SrdColor; 4],
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum SrdCastData {
    Null,
    Image {
        width: f32,
        height: f32,
        pivot: [f32; 2],
        blend_mode: u8,
        active_crop_pat: i16,
        crop_refs: Vec<(i16, i16)>,
        mask_crop_refs: Vec<(i16, i16)>,
        vertex_colors: [SrdColor; 4],
        text: Option<SrdTextData>,
    },
    Slice {
        width: f32,
        height: f32,
        pivot: [f32; 2],
        blend_mode: u8,
        crop_refs: Vec<(i16, i16)>,
        slice_count: usize,
        #[serde(default)]
        slices: Vec<SrdSliceCell>,
    },
    Number {
        width: f32,
        height: f32,
        pivot: [f32; 2],
        blend_mode: u8,
        max_digits: i32,
        crop_refs: Vec<(i16, i16)>,
        #[serde(default)]
        mask_crop_refs: Vec<(i16, i16)>,
    },
    Reference {
        ref_scene_name: String,
        ref_layer_name: String,
        initial_anim_name: String,
        initial_frame: f32,
    },
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdTextData {
    pub font_index: i16,
    pub default_text: String,
    pub font_scale: [f32; 2],
    pub padding: [i16; 4],
    pub char_spacing: i16,
    pub line_spacing: i16,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdAnimation {
    pub name: String,
    pub end_frame: i16,
    pub is_loop: bool,
    pub motion_count: usize,
    pub track_count: usize,
    pub keyframe_count: usize,
    #[serde(default)]
    pub custom_attrs: BTreeMap<String, String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdAnimSet {
    pub name: String,
    pub start_frame: i32,
    pub end_frame: i32,
    pub layer_bindings: Vec<(String, bool)>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SrdHeaderEnums {
    pub project_name: String,
    pub scenes: Vec<(String, u32)>,
    pub layers: Vec<(String, u32, u32)>,
    pub animations: Vec<(String, u32)>,
    /// `(enum_ident, scene_name, layer_name, 1-based cast_idx)`
    pub casts: Vec<(String, String, String, u32)>,
    pub reference_casts: Vec<String>,
    pub animation_sets: Vec<(String, u32, u32)>,
    pub slots: Vec<SrdSlotField>,
}

impl SrdHeaderEnums {
    pub fn total_enum_count(&self) -> usize {
        self.scenes.len()
            + self.layers.len()
            + self.animations.len()
            + self.casts.len()
            + self.reference_casts.len()
            + self.animation_sets.len()
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct SrdSlotField {
    pub index: usize,
    pub cpp_type: String,
    pub name: String,
}

/// Physical `.dds` header metadata inspected without decoding full pixel buffers.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DdsHeaderInfo {
    pub width: u32,
    pub height: u32,
    pub pixel_format: String,
    pub mip_count: u32,
    pub file_size_bytes: u64,
}

/// Resolved crop specification ready for pixel extraction from a `.dds` texture.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ResolvedSpriteCrop {
    pub texture_stem: String,
    pub dds_vfs_rel_path: String,
    pub authoring_tex_size: [u16; 2],
    pub wrap_mode: CropWrapMode,
    pub crop: SrdCrop,
    /// Optional explicit pixel-space override `[x, y, w, h]` from `#crop=x,y,w,h`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub explicit_crop_xywh: Option<[i32; 4]>,
}

/// Top-level JSON schema for `E:/ChuniPort/dist/ui_atlas_manifest.json`.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UiAtlasManifest {
    pub schema_version: String,
    pub generator: String,
    pub summary: ManifestSummary,
    pub textures: Vec<ManifestTextureEntry>,
    pub scenes: Vec<ManifestSceneEntry>,
    pub presets: BTreeMap<String, UiScenePreset>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct ManifestSummary {
    pub srd_project_count: usize,
    pub header_file_count: usize,
    pub scene_count: usize,
    pub layer_count: usize,
    pub cast_count: usize,
    pub dds_texture_count: usize,
    pub total_srd_tex_refs: usize,
    pub total_srd_crop_entries: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ManifestTextureEntry {
    pub texture_stem: String,
    pub dds_rel_path: Option<String>,
    pub width: u32,
    pub height: u32,
    #[serde(default)]
    pub authoring_width: u16,
    #[serde(default)]
    pub authoring_height: u16,
    pub pixel_format: String,
    pub mip_count: u32,
    pub file_size_bytes: u64,
    pub wrap_mode: CropWrapMode,
    pub primary_owner_srd: Option<String>,
    pub referencing_srds: Vec<String>,
    pub crops: Vec<ManifestCropEntry>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ManifestCropEntry {
    pub index: usize,
    pub rect_px: [i16; 4],
    pub size_px: [i32; 2],
    pub uv: [f32; 4],
    pub valid_area: bool,
    pub aliases: Vec<String>,
    pub sprite_uri: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ManifestSceneEntry {
    pub project_name: String,
    pub srd_rel_path: String,
    pub header_rel_path: Option<String>,
    pub canvas_size: [u16; 2],
    pub sub_scenes: Vec<String>,
    pub layers: Vec<String>,
    pub textures: Vec<String>,
    pub cast_count: usize,
    pub crop_count: usize,
    pub animation_count: usize,
    pub anim_set_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UiScenePreset {
    pub id: String,
    pub title: String,
    pub srd_files: Vec<String>,
    pub key_textures: Vec<String>,
    pub sprites: Vec<UiPresetSpriteRef>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UiPresetSpriteRef {
    pub key: String,
    pub texture_stem: String,
    pub crop_selector: String,
    pub sprite_uri: String,
    pub rect_px: [i16; 4],
    pub size_px: [i32; 2],
}
