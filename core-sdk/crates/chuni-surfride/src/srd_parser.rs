//! High-level SEGA SurfRide `.srd` parser mapping all 30 `vtc0` chunk tags into `SrdProject`.

use crate::types::{
    bam_to_deg, CropWrapMode, SrdAnimSet, SrdAnimation, SrdCamera, SrdCast, SrdCastData, SrdColor,
    SrdCrop, SrdFont, SrdHeaderEnums, SrdLayer, SrdParseStats, SrdProject, SrdScene, SrdSliceCell,
    SrdTextData, SrdTexture, SrdTextureList, SrdTransform,
};
use crate::vtbf::{parse_vtbf_tree, split_struct_records, RawChunk, VtbfField, VtbfValue};
use chuni_types::{ChuniError, ChuniResult};
use std::collections::BTreeMap;

impl SrdProject {
    /// Parse a raw `.srd` (`VTBF`/`SRFF`/`vtc0`) binary buffer with zero-error tree & TLV validation.
    pub fn from_bytes(bytes: &[u8], srd_rel_path: impl Into<String>) -> ChuniResult<Self> {
        let srd_rel_path = srd_rel_path.into();
        let (root, chunk_count, field_count) = parse_vtbf_tree(bytes)?;

        let mut stats = SrdParseStats {
            file_size_bytes: bytes.len(),
            chunk_count,
            field_count,
            ..Default::default()
        };

        let proj_chunk = root
            .children
            .iter()
            .find(|c| &c.tag == b"PROJ")
            .ok_or_else(|| ChuniError::Parse("SRCK chunk missing child PROJ".to_string()))?;

        let mut project = parse_proj_chunk(proj_chunk, srd_rel_path, &mut stats)?;
        validate_crop_refs_and_populate_aliases(&mut project)?;
        project.stats = stats;
        Ok(project)
    }

    /// Enrich casts with symbolic enum paths from companion Shift-JIS `*.h` headers.
    pub fn attach_header_enums(&mut self, enums: &SrdHeaderEnums) {
        for (enum_ident, scene_name, layer_name, cast_idx_1based) in &enums.casts {
            if *cast_idx_1based == 0 {
                continue;
            }
            let cast_idx = (*cast_idx_1based as usize) - 1;
            if let Some(scene) = self
                .scenes
                .iter_mut()
                .find(|s| s.name.eq_ignore_ascii_case(scene_name))
            {
                if let Some(layer) = scene
                    .layers
                    .iter_mut()
                    .find(|l| l.name.eq_ignore_ascii_case(layer_name))
                {
                    if let Some(cast) = layer.casts.get_mut(cast_idx) {
                        cast.header_enum_name = Some(enum_ident.clone());
                    }
                }
            }
        }
    }
}

fn parse_proj_chunk(
    chunk: &RawChunk,
    srd_rel_path: String,
    stats: &mut SrdParseStats,
) -> ChuniResult<SrdProject> {
    let mut name = String::new();
    let mut format_rev = 1i32;
    let mut start_frame = 0i32;
    let mut end_frame = 0i32;
    let mut expected_scenes: Option<usize> = None;

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x03, VtbfValue::Str(s)) => name = s.clone(),
            (0x06, VtbfValue::I32(v)) => format_rev = *v,
            (0x00, VtbfValue::U16(v)) => expected_scenes = Some(*v as usize),
            (0x55, VtbfValue::I32(v)) => start_frame = *v,
            (0x56, VtbfValue::I32(v)) => end_frame = *v,
            _ => {}
        }
    }

    let mut scenes = Vec::new();
    let mut texture_list: Option<SrdTextureList> = None;
    let mut fonts = Vec::new();
    let mut font_entries = Vec::new();
    let mut cameras = Vec::new();
    let mut custom_attrs = BTreeMap::new();

    for child in &chunk.children {
        match &child.tag {
            b"SCN " => {
                stats.scene_count += 1;
                scenes.push(parse_scn_chunk(child, stats)?);
            }
            b"TEXL" => {
                stats.texl_count += 1;
                texture_list = Some(parse_texl_chunk(child, stats)?);
            }
            b"FONT" => {
                stats.font_count += 1;
                let font = parse_font_chunk(child);
                fonts.push(font.font_file.clone());
                font_entries.push(font);
            }
            b"CAM " => {
                stats.cam_count += 1;
                cameras.push(parse_cam_chunk(child));
            }
            b"CATR" => {
                stats.catr_count += 1;
                let (_, attrs) = parse_catr_chunk(child);
                custom_attrs.extend(attrs);
            }
            other => {
                return Err(ChuniError::Parse(format!(
                    "unexpected child '{}' under PROJ",
                    std::str::from_utf8(other).unwrap_or("????")
                )));
            }
        }
    }

    if let Some(exp) = expected_scenes {
        if scenes.len() != exp {
            return Err(ChuniError::Parse(format!(
                "PROJ '{name}' expected {exp} SCN chunks, found {}",
                scenes.len()
            )));
        }
    }

    Ok(SrdProject {
        name,
        srd_rel_path,
        format_rev,
        start_frame,
        end_frame,
        scenes,
        texture_list,
        fonts,
        font_entries,
        cameras,
        custom_attrs,
        stats: SrdParseStats::default(),
    })
}

fn parse_cam_chunk(chunk: &RawChunk) -> SrdCamera {
    let mut cam = SrdCamera::default();
    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x12, VtbfValue::VecF32(v)) if v.len() == 3 => cam.eye = [v[0], v[1], v[2]],
            (0x13, VtbfValue::VecF32(v)) if v.len() == 3 => cam.target = [v[0], v[1], v[2]],
            (0x14, VtbfValue::Bam(v)) => {
                cam.fov_bam = *v;
                cam.fov_deg = bam_to_deg(*v);
            }
            (0x15, VtbfValue::F32(v)) => cam.near_z = *v,
            (0x16, VtbfValue::F32(v)) => cam.far_z = *v,
            _ => {}
        }
    }
    cam
}

fn parse_font_chunk(chunk: &RawChunk) -> SrdFont {
    let mut font_file = String::new();
    let mut font_kind = 0u32;
    let mut font_flags = 0u16;
    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x03, VtbfValue::Str(s)) => font_file = s.clone(),
            (0x70, VtbfValue::U32(v)) => font_kind = *v,
            (0x71, VtbfValue::U16(v)) => font_flags = *v,
            _ => {}
        }
    }
    SrdFont {
        font_file,
        font_kind,
        font_flags,
    }
}

fn parse_texl_chunk(chunk: &RawChunk, stats: &mut SrdParseStats) -> ChuniResult<SrdTextureList> {
    let mut name = String::new();
    let mut expected_tex_count: Option<usize> = None;

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x03, VtbfValue::Str(s)) => name = s.clone(),
            (0x60, VtbfValue::U16(v)) => expected_tex_count = Some(*v as usize),
            _ => {}
        }
    }

    let mut textures = Vec::with_capacity(chunk.children.len());
    for (idx, child) in chunk.children.iter().enumerate() {
        if &child.tag != b"TEX " {
            return Err(ChuniError::Parse(format!(
                "expected 'TEX ' under TEXL, got '{}'",
                child.tag_str()
            )));
        }
        stats.tex_count += 1;
        textures.push(parse_tex_chunk(child, idx, stats)?);
    }

    if let Some(exp) = expected_tex_count {
        if textures.len() != exp {
            return Err(ChuniError::Parse(format!(
                "TEXL '{name}' expected {exp} TEX chunks, found {}",
                textures.len()
            )));
        }
    }

    Ok(SrdTextureList { name, textures })
}

fn parse_tex_chunk(
    chunk: &RawChunk,
    index: usize,
    stats: &mut SrdParseStats,
) -> ChuniResult<SrdTexture> {
    let mut flags = 0u32;
    let mut texture_stem = String::new();
    let mut width = 0u16;
    let mut height = 0u16;
    let mut expected_crop_count = 0usize; // Optional (Edge Case E2: omitted when subchunk_count == 0)

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x62, VtbfValue::U32(v)) => flags = *v,
            (0x61, VtbfValue::Str(s)) => texture_stem = s.clone(),
            (0x40, VtbfValue::U16(v)) => width = *v,
            (0x41, VtbfValue::U16(v)) => height = *v,
            (0x63, VtbfValue::U16(v)) => expected_crop_count = *v as usize,
            _ => {}
        }
    }

    let wrap_mode = if (flags & 0x001) != 0 {
        CropWrapMode::Repeat
    } else {
        CropWrapMode::Clamp
    };

    let inv_w = if width > 0 { 1.0 / (width as f32) } else { 0.0 };
    let inv_h = if height > 0 {
        1.0 / (height as f32)
    } else {
        0.0
    };

    let mut crops = Vec::with_capacity(expected_crop_count);
    for child in &chunk.children {
        if &child.tag != b"CROP" {
            return Err(ChuniError::Parse(format!(
                "expected 'CROP' under TEX '{texture_stem}', got '{}'",
                child.tag_str()
            )));
        }
        stats.crop_chunk_count += 1;
        for f in &child.fields {
            if f.field_id == 0x65 {
                if let VtbfValue::VecI16(ref v) = f.value {
                    if v.len() == 4 {
                        let [left, top, right, bottom] = [v[0], v[1], v[2], v[3]];
                        let crop_idx = crops.len();
                        crops.push(SrdCrop {
                            index: crop_idx,
                            left,
                            top,
                            right,
                            bottom,
                            uv: [
                                (left as f32) * inv_w,
                                (top as f32) * inv_h,
                                (right as f32) * inv_w,
                                (bottom as f32) * inv_h,
                            ],
                            aliases: Vec::new(),
                        });
                        stats.crop_count += 1;
                    } else {
                        return Err(ChuniError::Parse(format!(
                            "CROP field 0x65 expected 4 i16 values, got {}",
                            v.len()
                        )));
                    }
                }
            }
        }
    }

    if expected_crop_count != crops.len() {
        return Err(ChuniError::Parse(format!(
            "TEX '{texture_stem}' expected {expected_crop_count} crops, parsed {}",
            crops.len()
        )));
    }

    Ok(SrdTexture {
        index,
        texture_stem,
        width,
        height,
        flags,
        wrap_mode,
        crops,
    })
}

fn parse_scn_chunk(chunk: &RawChunk, stats: &mut SrdParseStats) -> ChuniResult<SrdScene> {
    let mut name = String::new();
    let mut expected_layers: Option<usize> = None;
    let mut expected_anim_sets: Option<usize> = None;
    let mut bg_color = SrdColor::default();
    let mut width = 1920u16;
    let mut height = 1080u16;

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x03, VtbfValue::Str(s)) => name = s.clone(),
            (0x10, VtbfValue::U16(v)) => expected_layers = Some(*v as usize),
            (0x17, VtbfValue::U16(v)) => expected_anim_sets = Some(*v as usize),
            (0x04, VtbfValue::Color(c)) => bg_color = *c,
            (0x40, VtbfValue::U16(v)) => width = *v,
            (0x41, VtbfValue::U16(v)) => height = *v,
            _ => {}
        }
    }

    let mut layers = Vec::new();
    let mut cameras = Vec::new();
    let mut anim_sets = Vec::new();

    for child in &chunk.children {
        match &child.tag {
            b"LAYR" => {
                stats.layer_count += 1;
                layers.push(parse_layr_chunk(child, stats)?);
            }
            b"CAM " => {
                stats.cam_count += 1;
                cameras.push(parse_cam_chunk(child));
            }
            b"ANMS" => {
                stats.anms_count += 1;
                anim_sets.push(parse_anms_chunk(child, stats)?);
            }
            other => {
                return Err(ChuniError::Parse(format!(
                    "unexpected child '{}' under SCN '{name}'",
                    std::str::from_utf8(other).unwrap_or("????")
                )));
            }
        }
    }

    if let Some(exp) = expected_layers {
        if layers.len() != exp {
            return Err(ChuniError::Parse(format!(
                "SCN '{name}' expected {exp} LAYR chunks, found {}",
                layers.len()
            )));
        }
    }
    if let Some(exp) = expected_anim_sets {
        if anim_sets.len() != exp {
            return Err(ChuniError::Parse(format!(
                "SCN '{name}' expected {exp} ANMS chunks, found {}",
                anim_sets.len()
            )));
        }
    }

    Ok(SrdScene {
        name,
        width,
        height,
        bg_color,
        cameras,
        layers,
        anim_sets,
    })
}

fn parse_layr_chunk(chunk: &RawChunk, stats: &mut SrdParseStats) -> ChuniResult<SrdLayer> {
    let mut name = String::new();
    let mut flags = 0u32;
    let mut expected_casts: Option<usize> = None;
    let mut expected_anims: Option<usize> = None;
    let mut layer_mask = Vec::new();

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x03, VtbfValue::Str(s)) => name = s.clone(),
            (0x20, VtbfValue::U32(v)) => flags = *v,
            (0x21, VtbfValue::U16(v)) => expected_casts = Some(*v as usize),
            (0x22, VtbfValue::U16(v)) => expected_anims = Some(*v as usize),
            (0x23, VtbfValue::Bytes(b)) => layer_mask = b.clone(),
            _ => {}
        }
    }

    let mut casts = Vec::new();
    let mut animations = Vec::new();

    for child in &chunk.children {
        match &child.tag {
            b"CAST" => {
                casts = parse_cast_chunk(child, expected_casts, stats)?;
            }
            b"ANIM" => {
                stats.anim_count += 1;
                animations.push(parse_anim_chunk(child, stats)?);
            }
            other => {
                return Err(ChuniError::Parse(format!(
                    "unexpected child '{}' under LAYR '{name}'",
                    std::str::from_utf8(other).unwrap_or("????")
                )));
            }
        }
    }

    if let Some(exp) = expected_casts {
        if casts.len() != exp {
            return Err(ChuniError::Parse(format!(
                "LAYR '{name}' expected {exp} casts, found {}",
                casts.len()
            )));
        }
    }
    if let Some(exp) = expected_anims {
        if animations.len() != exp {
            return Err(ChuniError::Parse(format!(
                "LAYR '{name}' expected {exp} ANIM chunks, found {}",
                animations.len()
            )));
        }
    }

    Ok(SrdLayer {
        name,
        flags,
        layer_mask,
        casts,
        animations,
    })
}

fn parse_cast_chunk(
    chunk: &RawChunk,
    expected_casts: Option<usize>,
    stats: &mut SrdParseStats,
) -> ChuniResult<Vec<SrdCast>> {
    let mut node_chunk: Option<&RawChunk> = None;
    let mut trs_chunk: Option<&RawChunk> = None;
    let mut data_chunk: Option<&RawChunk> = None;
    let mut catl_chunk: Option<&RawChunk> = None;

    for child in &chunk.children {
        match &child.tag {
            b"NODE" => node_chunk = Some(child),
            b"TRS2" => {
                stats.trs2_count += 1;
                trs_chunk = Some(child);
            }
            b"TRS3" => {
                stats.trs3_count += 1;
                trs_chunk = Some(child);
            }
            b"DATA" => data_chunk = Some(child),
            b"CATL" => {
                stats.catl_count += 1;
                catl_chunk = Some(child);
            }
            other => {
                return Err(ChuniError::Parse(format!(
                    "unexpected child '{}' under CAST",
                    std::str::from_utf8(other).unwrap_or("????")
                )));
            }
        }
    }

    let node_chunk =
        node_chunk.ok_or_else(|| ChuniError::Parse("CAST missing NODE child".to_string()))?;
    let trs_chunk =
        trs_chunk.ok_or_else(|| ChuniError::Parse("CAST missing TRS2/TRS3 child".to_string()))?;

    let node_records = split_struct_records(&node_chunk.fields);
    let trs_records = split_struct_records(&trs_chunk.fields);

    if node_records.len() != trs_records.len() {
        return Err(ChuniError::Parse(format!(
            "CAST NODE count ({}) != {} count ({})",
            node_records.len(),
            trs_chunk.tag_str(),
            trs_records.len()
        )));
    }
    if let Some(exp) = expected_casts {
        if node_records.len() != exp {
            return Err(ChuniError::Parse(format!(
                "CAST NODE count ({}) != LAYR cast_count ({exp})",
                node_records.len()
            )));
        }
    }

    let is_trs3 = &trs_chunk.tag == b"TRS3";
    let mut casts = Vec::with_capacity(node_records.len());

    for (idx, (nrec, trec)) in node_records.iter().zip(trs_records.iter()).enumerate() {
        let mut name = String::new();
        let mut node_flags = 0u32;
        let mut first_child_idx: Option<u16> = None;
        let mut next_sibling_idx: Option<u16> = None;

        for f in *nrec {
            match (f.field_id, &f.value) {
                (0x03, VtbfValue::Str(s)) => name = s.clone(),
                (0x30, VtbfValue::U32(v)) => node_flags = *v,
                (0x3C, VtbfValue::I16(v)) if *v >= 0 => first_child_idx = Some(*v as u16),
                (0x3D, VtbfValue::I16(v)) if *v >= 0 => next_sibling_idx = Some(*v as u16),
                _ => {}
            }
        }

        let transform = if is_trs3 {
            parse_trs3_record(trec)
        } else {
            parse_trs2_record(trec)
        };

        casts.push(SrdCast {
            index: idx,
            name,
            header_enum_name: None,
            node_flags,
            first_child_idx,
            next_sibling_idx,
            transform,
            data: SrdCastData::Null,
            slot_index: None,
            custom_attrs: BTreeMap::new(),
        });
    }
    stats.cast_count += casts.len();

    if let Some(data) = data_chunk {
        for item in &data.children {
            let (cast_idx, cast_data) = match &item.tag {
                b"CIMG" => {
                    stats.cimg_count += 1;
                    parse_cimg_chunk(item, stats)?
                }
                b"CSLI" => {
                    stats.csli_count += 1;
                    parse_csli_chunk(item, stats)?
                }
                b"CNUM" => {
                    stats.cnum_count += 1;
                    parse_cnum_chunk(item, stats)?
                }
                b"CRFD" => {
                    stats.crfd_count += 1;
                    parse_crfd_chunk(item)?
                }
                other => {
                    return Err(ChuniError::Parse(format!(
                        "unexpected child '{}' under DATA",
                        std::str::from_utf8(other).unwrap_or("????")
                    )));
                }
            };
            let cast_count = casts.len();
            let target = casts.get_mut(cast_idx).ok_or_else(|| {
                ChuniError::Parse(format!(
                    "DATA '{}' cast_index {cast_idx} out of bounds (cast_count={cast_count})",
                    item.tag_str(),
                ))
            })?;
            target.data = cast_data;
        }
    }

    if let Some(catl) = catl_chunk {
        for catr in &catl.children {
            if &catr.tag != b"CATR" {
                return Err(ChuniError::Parse(format!(
                    "expected CATR under CATL, got '{}'",
                    catr.tag_str()
                )));
            }
            stats.catr_count += 1;
            let (maybe_idx, attrs) = parse_catr_chunk(catr);
            if let Some(cast_idx) = maybe_idx {
                let cast_count = casts.len();
                let target = casts.get_mut(cast_idx).ok_or_else(|| {
                    ChuniError::Parse(format!(
                        "CATR cast_index {cast_idx} out of bounds (cast_count={cast_count})",
                    ))
                })?;
                if let Some(slot_str) = attrs.get("SurfSlotData") {
                    if let Some(num_str) = slot_str.strip_prefix("slot#") {
                        if let Ok(slot_num) = num_str.trim().parse::<i32>() {
                            target.slot_index = Some(slot_num);
                        }
                    }
                }
                target.custom_attrs.extend(attrs);
            }
        }
    }

    Ok(casts)
}

fn parse_trs2_record(fields: &[VtbfField]) -> SrdTransform {
    let mut translation = [0.0f32; 2];
    let mut rotation_deg = 0.0f32;
    let mut scale = [1.0f32; 2];
    let mut visible = true;
    let mut material_color = SrdColor::WHITE;
    let mut illumination_color = SrdColor::BLACK_OPAQUE;

    for f in fields {
        match (f.field_id, &f.value) {
            (0x34, VtbfValue::VecF32(v)) if v.len() == 2 => translation = [v[0], v[1]],
            (0x35, VtbfValue::Bam(v)) => rotation_deg = bam_to_deg(*v),
            (0x36, VtbfValue::VecF32(v)) if v.len() == 2 => scale = [v[0], v[1]],
            (0x3B, VtbfValue::Bool(v)) => visible = *v,
            (0x3A, VtbfValue::Color(c)) => material_color = *c,
            (0x33, VtbfValue::Color(c)) => illumination_color = *c,
            _ => {}
        }
    }

    SrdTransform::Trs2 {
        translation,
        rotation_deg,
        scale,
        visible,
        material_color,
        illumination_color,
    }
}

fn parse_trs3_record(fields: &[VtbfField]) -> SrdTransform {
    let mut translation = [0.0f32; 3];
    let mut rotation_deg = [0.0f32; 3];
    let mut scale = [1.0f32; 3];
    let mut visible = true;
    let mut material_color = SrdColor::WHITE;
    let mut illumination_color = SrdColor::BLACK_OPAQUE;

    for f in fields {
        match (f.field_id, &f.value) {
            (0x37, VtbfValue::VecF32(v)) if v.len() == 3 => translation = [v[0], v[1], v[2]],
            (0x38, VtbfValue::VecBam(v)) if v.len() == 3 => {
                rotation_deg = [bam_to_deg(v[0]), bam_to_deg(v[1]), bam_to_deg(v[2])];
            }
            (0x39, VtbfValue::VecF32(v)) if v.len() == 3 => scale = [v[0], v[1], v[2]],
            (0x3B, VtbfValue::Bool(v)) => visible = *v,
            (0x3A, VtbfValue::Color(c)) => material_color = *c,
            (0x33, VtbfValue::Color(c)) => illumination_color = *c,
            _ => {}
        }
    }

    SrdTransform::Trs3 {
        translation,
        rotation_deg,
        scale,
        visible,
        material_color,
        illumination_color,
    }
}

fn parse_cref_pairs(chunk: &RawChunk) -> Vec<(i16, i16)> {
    let mut pairs = Vec::with_capacity(chunk.fields.len());
    for f in &chunk.fields {
        if f.field_id == 0x4A {
            if let VtbfValue::VecI16(ref v) = f.value {
                if v.len() == 2 {
                    pairs.push((v[0], v[1]));
                }
            }
        }
    }
    pairs
}

fn parse_text_chunk(chunk: &RawChunk) -> SrdTextData {
    let mut font_index = 0i16;
    let mut default_text = String::new();
    let mut font_scale = [1.0f32; 2];
    let mut padding = [0i16; 4];
    let mut char_spacing = 0i16;
    let mut line_spacing = 0i16;

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x79, VtbfValue::I16(v)) => font_index = *v,
            (0x7A, VtbfValue::Str(s)) => default_text = s.clone(),
            (0x36, VtbfValue::VecF32(v)) if v.len() == 2 => font_scale = [v[0], v[1]],
            (0x7B, VtbfValue::VecI16(v)) if v.len() == 4 => padding = [v[0], v[1], v[2], v[3]],
            (0x7C, VtbfValue::I16(v)) => char_spacing = *v,
            (0x41, VtbfValue::I16(v)) => line_spacing = *v,
            _ => {}
        }
    }

    SrdTextData {
        font_index,
        default_text,
        font_scale,
        padding,
        char_spacing,
        line_spacing,
    }
}

fn parse_cimg_chunk(
    chunk: &RawChunk,
    stats: &mut SrdParseStats,
) -> ChuniResult<(usize, SrdCastData)> {
    let mut cast_index: Option<usize> = None;
    let mut width = 0.0f32;
    let mut height = 0.0f32;
    let mut pivot = [0.0f32; 2];
    let mut blend_mode = 0u8;
    let mut active_crop_pat = 0i16;
    let mut vertex_colors = [SrdColor::WHITE; 4];
    let mut vc_idx = 0usize;

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x51, VtbfValue::U16(v)) => cast_index = Some(*v as usize),
            (0x40, VtbfValue::F32(v)) => width = *v,
            (0x41, VtbfValue::F32(v)) => height = *v,
            (0x42, VtbfValue::F32(v)) => pivot[0] = *v,
            (0x43, VtbfValue::F32(v)) => pivot[1] = *v,
            (0x4B, VtbfValue::U8(v)) => blend_mode = *v,
            (0x46, VtbfValue::I16(v)) => active_crop_pat = *v,
            (0x44, VtbfValue::Color(c)) => {
                if vc_idx < 4 {
                    vertex_colors[vc_idx] = *c;
                    vc_idx += 1;
                }
            }
            _ => {}
        }
    }

    let mut crop_refs = Vec::new();
    let mut mask_crop_refs = Vec::new();
    let mut text = None;

    for child in &chunk.children {
        match &child.tag {
            b"CREF" => {
                stats.cref_count += 1;
                crop_refs = parse_cref_pairs(child);
            }
            b"CRE1" => {
                stats.cre1_count += 1;
                mask_crop_refs = parse_cref_pairs(child);
            }
            b"TEXT" => {
                stats.text_count += 1;
                text = Some(parse_text_chunk(child));
            }
            other => {
                return Err(ChuniError::Parse(format!(
                    "unexpected child '{}' under CIMG",
                    std::str::from_utf8(other).unwrap_or("????")
                )));
            }
        }
    }

    let cast_index =
        cast_index.ok_or_else(|| ChuniError::Parse("CIMG missing cast_index (0x51)".into()))?;
    Ok((
        cast_index,
        SrdCastData::Image {
            width,
            height,
            pivot,
            blend_mode,
            active_crop_pat,
            crop_refs,
            mask_crop_refs,
            vertex_colors,
            text,
        },
    ))
}

fn parse_csli_chunk(
    chunk: &RawChunk,
    stats: &mut SrdParseStats,
) -> ChuniResult<(usize, SrdCastData)> {
    let mut cast_index: Option<usize> = None;
    let mut width = 0.0f32;
    let mut height = 0.0f32;
    let mut pivot = [0.0f32; 2];
    let mut blend_mode = 0u8;

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x51, VtbfValue::U16(v)) => cast_index = Some(*v as usize),
            (0x40, VtbfValue::F32(v)) => width = *v,
            (0x41, VtbfValue::F32(v)) => height = *v,
            (0x42, VtbfValue::F32(v)) => pivot[0] = *v,
            (0x43, VtbfValue::F32(v)) => pivot[1] = *v,
            (0x4B, VtbfValue::U8(v)) => blend_mode = *v,
            _ => {}
        }
    }

    let mut crop_refs = Vec::new();
    let mut slices = Vec::new();

    for child in &chunk.children {
        match &child.tag {
            b"SLIC" => {
                stats.slic_count += 1;
                // Edge Case E4: SLIC omits leading 0xFC; split_struct_records handles this cleanly.
                for rec in split_struct_records(&child.fields) {
                    let mut flags = 0u32;
                    let mut w = 0u16;
                    let mut h = 0u16;
                    let mut pat = 0i16;
                    let mut mat = SrdColor::WHITE;
                    let mut vc = [SrdColor::WHITE; 4];
                    let mut vc_idx = 0usize;
                    for f in rec {
                        match (f.field_id, &f.value) {
                            (0x83, VtbfValue::U32(v)) => flags = *v,
                            (0x40, VtbfValue::U16(v)) => w = *v,
                            (0x41, VtbfValue::U16(v)) => h = *v,
                            (0x46, VtbfValue::I16(v)) => pat = *v,
                            (0x3A, VtbfValue::Color(c)) => mat = *c,
                            (0x44, VtbfValue::Color(c)) => {
                                if vc_idx < 4 {
                                    vc[vc_idx] = *c;
                                    vc_idx += 1;
                                }
                            }
                            _ => {}
                        }
                    }
                    slices.push(SrdSliceCell {
                        flags,
                        width: w,
                        height: h,
                        pattern_index: pat,
                        material_color: mat,
                        vertex_colors: vc,
                    });
                }
            }
            b"CREF" => {
                stats.cref_count += 1;
                crop_refs = parse_cref_pairs(child);
            }
            other => {
                return Err(ChuniError::Parse(format!(
                    "unexpected child '{}' under CSLI",
                    std::str::from_utf8(other).unwrap_or("????")
                )));
            }
        }
    }

    let cast_index =
        cast_index.ok_or_else(|| ChuniError::Parse("CSLI missing cast_index (0x51)".into()))?;
    let slice_count = slices.len();
    Ok((
        cast_index,
        SrdCastData::Slice {
            width,
            height,
            pivot,
            blend_mode,
            crop_refs,
            slice_count,
            slices,
        },
    ))
}

fn parse_cnum_chunk(
    chunk: &RawChunk,
    stats: &mut SrdParseStats,
) -> ChuniResult<(usize, SrdCastData)> {
    let mut cast_index: Option<usize> = None;
    let mut width = 0.0f32;
    let mut height = 0.0f32;
    let mut pivot = [0.0f32; 2];
    let mut blend_mode = 0u8;
    let mut max_digits = 0i32;

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x51, VtbfValue::U16(v)) => cast_index = Some(*v as usize),
            (0x40, VtbfValue::F32(v)) => width = *v,
            (0x41, VtbfValue::F32(v)) => height = *v,
            (0x42, VtbfValue::F32(v)) => pivot[0] = *v,
            (0x43, VtbfValue::F32(v)) => pivot[1] = *v,
            (0x4B, VtbfValue::U8(v)) => blend_mode = *v,
            (0x81, VtbfValue::I32(v)) => max_digits = *v,
            _ => {}
        }
    }

    let mut crop_refs = Vec::new();
    let mut mask_crop_refs = Vec::new();

    for child in &chunk.children {
        match &child.tag {
            b"CREF" => {
                stats.cref_count += 1;
                crop_refs = parse_cref_pairs(child);
            }
            b"CRE1" => {
                stats.cre1_count += 1;
                mask_crop_refs = parse_cref_pairs(child);
            }
            other => {
                return Err(ChuniError::Parse(format!(
                    "unexpected child '{}' under CNUM",
                    std::str::from_utf8(other).unwrap_or("????")
                )));
            }
        }
    }

    let cast_index =
        cast_index.ok_or_else(|| ChuniError::Parse("CNUM missing cast_index (0x51)".into()))?;
    Ok((
        cast_index,
        SrdCastData::Number {
            width,
            height,
            pivot,
            blend_mode,
            max_digits,
            crop_refs,
            mask_crop_refs,
        },
    ))
}

fn parse_crfd_chunk(chunk: &RawChunk) -> ChuniResult<(usize, SrdCastData)> {
    let mut cast_index: Option<usize> = None;
    let mut ref_scene_name = String::new();
    let mut ref_layer_name = String::new();
    let mut initial_anim_name = String::new();
    let mut initial_frame = 0.0f32;

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x51, VtbfValue::U16(v)) => cast_index = Some(*v as usize),
            (0x80, VtbfValue::Str(s)) => ref_scene_name = s.clone(),
            (0x81, VtbfValue::Str(s)) => ref_layer_name = s.clone(),
            (0x83, VtbfValue::Str(s)) => initial_anim_name = s.clone(),
            (0x84, VtbfValue::F32(v)) => initial_frame = *v,
            _ => {}
        }
    }

    let cast_index =
        cast_index.ok_or_else(|| ChuniError::Parse("CRFD missing cast_index (0x51)".into()))?;
    Ok((
        cast_index,
        SrdCastData::Reference {
            ref_scene_name,
            ref_layer_name,
            initial_anim_name,
            initial_frame,
        },
    ))
}

fn parse_catr_chunk(chunk: &RawChunk) -> (Option<usize>, BTreeMap<String, String>) {
    let mut cast_index: Option<usize> = None;
    let mut attrs = BTreeMap::new();
    let mut current_key: Option<String> = None;

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x51, VtbfValue::U16(v)) => cast_index = Some(*v as usize),
            (0x03, VtbfValue::Str(s)) => current_key = Some(s.clone()),
            (0x0F, VtbfValue::Str(s)) => {
                if let Some(k) = current_key.take() {
                    attrs.insert(k, s.clone());
                }
            }
            (0x0F, VtbfValue::I32(v)) => {
                if let Some(k) = current_key.take() {
                    attrs.insert(k, v.to_string());
                }
            }
            _ => {}
        }
    }

    (cast_index, attrs)
}

fn parse_anim_chunk(chunk: &RawChunk, stats: &mut SrdParseStats) -> ChuniResult<SrdAnimation> {
    let mut name = String::new();
    let mut end_frame = 0i16;
    let mut is_loop = false;
    let mut motion_count = 0usize;
    let mut track_count = 0usize;
    let mut keyframe_count = 0usize;
    let mut custom_attrs = BTreeMap::new();

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x03, VtbfValue::Str(s)) => name = s.clone(),
            (0x56, VtbfValue::I16(v)) => end_frame = *v,
            (0x5F, VtbfValue::U32(v)) => is_loop = (*v & 1) != 0,
            _ => {}
        }
    }

    for child in &chunk.children {
        match &child.tag {
            b"MOT " => {
                stats.mot_count += 1;
                motion_count += 1;
                for trk in &child.children {
                    if &trk.tag != b"TRK " {
                        return Err(ChuniError::Parse(format!(
                            "expected TRK under MOT, got '{}'",
                            trk.tag_str()
                        )));
                    }
                    stats.trk_count += 1;
                    track_count += 1;
                    let mut expected_keys: Option<usize> = None;
                    for f in &trk.fields {
                        if f.field_id == 0x57 {
                            if let VtbfValue::U16(v) = f.value {
                                expected_keys = Some(v as usize);
                            }
                        }
                    }
                    for key_chunk in &trk.children {
                        if &key_chunk.tag != b"KEY " {
                            return Err(ChuniError::Parse(format!(
                                "expected KEY under TRK, got '{}'",
                                key_chunk.tag_str()
                            )));
                        }
                        stats.key_chunk_count += 1;
                        let parsed_keys = parse_key_chunk_count(key_chunk)?;
                        if let Some(exp) = expected_keys {
                            if parsed_keys != exp {
                                return Err(ChuniError::Parse(format!(
                                    "TRK expected {exp} keyframes in KEY chunk, parsed {parsed_keys}"
                                )));
                            }
                        }
                        stats.keyframe_count += parsed_keys;
                        keyframe_count += parsed_keys;
                    }
                }
            }
            b"CATR" => {
                stats.catr_count += 1;
                let (_, attrs) = parse_catr_chunk(child);
                custom_attrs.extend(attrs);
            }
            other => {
                return Err(ChuniError::Parse(format!(
                    "unexpected child '{}' under ANIM '{name}'",
                    std::str::from_utf8(other).unwrap_or("????")
                )));
            }
        }
    }

    Ok(SrdAnimation {
        name,
        end_frame,
        is_loop,
        motion_count,
        track_count,
        keyframe_count,
        custom_attrs,
    })
}

/// Validate polymorphic `KEY ` chunk records (2-field `SrdColor` vs 5-field scalar entries) and
/// return the exact number of keyframes in the chunk.
fn parse_key_chunk_count(chunk: &RawChunk) -> ChuniResult<usize> {
    let fields = &chunk.fields;
    let mut i = 0usize;
    let mut count = 0usize;

    while i < fields.len() {
        let f = &fields[i];
        if f.type_desc == 0x00 {
            i += 1;
            continue;
        }
        if f.field_id != 0x5A {
            return Err(ChuniError::Parse(format!(
                "KEY expected frame field 0x5A at index {i}, got 0x{:02X}",
                f.field_id
            )));
        }
        i += 1;
        let val_field = fields.get(i).ok_or_else(|| {
            ChuniError::Parse("KEY truncated after frame field 0x5A".to_string())
        })?;
        if val_field.field_id != 0x5B {
            return Err(ChuniError::Parse(format!(
                "KEY expected value field 0x5B after 0x5A, got 0x{:02X}",
                val_field.field_id
            )));
        }
        i += 1;

        // Polymorphic rule: color keyframes (type_desc == 0x0C) omit 0x5C/0x5D/0x5E!
        if val_field.type_desc != 0x0C {
            if let Some(c_field) = fields.get(i) {
                if c_field.field_id == 0x5C {
                    i += 1;
                }
            }
            if let Some(in_field) = fields.get(i) {
                if in_field.field_id == 0x5D {
                    i += 1;
                }
            }
            if let Some(out_field) = fields.get(i) {
                if out_field.field_id == 0x5E {
                    i += 1;
                }
            }
        }
        count += 1;
    }

    Ok(count)
}

fn parse_anms_chunk(chunk: &RawChunk, stats: &mut SrdParseStats) -> ChuniResult<SrdAnimSet> {
    let mut name = String::new();
    let mut start_frame = 0i32;
    let mut end_frame = 0i32;
    let mut layer_bindings = Vec::with_capacity(chunk.children.len());

    for f in &chunk.fields {
        match (f.field_id, &f.value) {
            (0x03, VtbfValue::Str(s)) => name = s.clone(),
            (0x18, VtbfValue::I32(v)) => start_frame = *v,
            (0x19, VtbfValue::I32(v)) => end_frame = *v,
            _ => {}
        }
    }

    for child in &chunk.children {
        if &child.tag != b"SANM" {
            return Err(ChuniError::Parse(format!(
                "expected SANM under ANMS '{name}', got '{}'",
                child.tag_str()
            )));
        }
        stats.sanm_count += 1;
        let mut layer_anim_name = String::new();
        let mut enabled = false;
        for f in &child.fields {
            match (f.field_id, &f.value) {
                (0x03, VtbfValue::Str(s)) => layer_anim_name = s.clone(),
                (0x0F, VtbfValue::Bool(b)) => enabled = *b,
                _ => {}
            }
        }
        layer_bindings.push((layer_anim_name, enabled));
    }

    Ok(SrdAnimSet {
        name,
        start_frame,
        end_frame,
        layer_bindings,
    })
}

fn push_unique_alias(aliases: &mut Vec<String>, candidate: String) {
    if candidate.is_empty() {
        return;
    }
    if !aliases.iter().any(|a| a.eq_ignore_ascii_case(&candidate)) {
        aliases.push(candidate);
    }
}

/// Validate all non-sentinel `CREF`/`CRE1` `(tex_idx, crop_idx)` bounds and derive deterministic
/// semantic crop aliases from referencing `NODE` cast names (Section 3.2).
fn validate_crop_refs_and_populate_aliases(project: &mut SrdProject) -> ChuniResult<()> {
    let Some(ref mut tex_list) = project.texture_list else {
        return Ok(());
    };

    for scene in &project.scenes {
        for layer in &scene.layers {
            for cast in &layer.casts {
                let (primary_refs, mask_refs): (&[(i16, i16)], &[(i16, i16)]) = match &cast.data {
                    SrdCastData::Image {
                        crop_refs,
                        mask_crop_refs,
                        ..
                    } => (crop_refs, mask_crop_refs),
                    SrdCastData::Slice { crop_refs, .. } => (crop_refs, &[]),
                    SrdCastData::Number {
                        crop_refs,
                        mask_crop_refs,
                        ..
                    } => (crop_refs, mask_crop_refs),
                    SrdCastData::Null | SrdCastData::Reference { .. } => continue,
                };

                let total_primary = primary_refs.len();
                for (pat_idx, &(ti, ci)) in primary_refs.iter().enumerate() {
                    if ti == -1 && ci == -1 {
                        continue;
                    }
                    if ti < 0 || ci < 0 {
                        return Err(ChuniError::Parse(format!(
                            "negative CREF pair ({ti}, {ci}) in cast '{}'",
                            cast.name
                        )));
                    }
                    let tex_count = tex_list.textures.len();
                    let tex = tex_list.textures.get_mut(ti as usize).ok_or_else(|| {
                        ChuniError::Parse(format!(
                            "CREF tex_index {ti} out of bounds (textures={tex_count}) in cast '{}'",
                            cast.name
                        ))
                    })?;
                    let crop_count = tex.crops.len();
                    let tex_stem = tex.texture_stem.clone();
                    let crop = tex.crops.get_mut(ci as usize).ok_or_else(|| {
                        ChuniError::Parse(format!(
                            "CREF crop_index {ci} out of bounds (crops={crop_count}) on texture '{tex_stem}' in cast '{}'",
                            cast.name
                        ))
                    })?;

                    if total_primary == 1 {
                        push_unique_alias(&mut crop.aliases, cast.name.clone());
                        push_unique_alias(
                            &mut crop.aliases,
                            format!("{}/{}", layer.name, cast.name),
                        );
                    } else {
                        push_unique_alias(&mut crop.aliases, format!("{}_{:02}", cast.name, pat_idx));
                        push_unique_alias(&mut crop.aliases, format!("{}_{}", cast.name, pat_idx));
                        push_unique_alias(
                            &mut crop.aliases,
                            format!("{}/{}_{:02}", layer.name, cast.name, pat_idx),
                        );
                    }
                }

                // Validate mask_crop_refs bounds as well
                for &(ti, ci) in mask_refs {
                    if ti == -1 && ci == -1 {
                        continue;
                    }
                    if ti < 0 || ci < 0 {
                        return Err(ChuniError::Parse(format!(
                            "negative CRE1 pair ({ti}, {ci}) in cast '{}'",
                            cast.name
                        )));
                    }
                    let tex = tex_list.textures.get(ti as usize).ok_or_else(|| {
                        ChuniError::Parse(format!(
                            "CRE1 tex_index {ti} out of bounds (textures={}) in cast '{}'",
                            tex_list.textures.len(),
                            cast.name
                        ))
                    })?;
                    if (ci as usize) >= tex.crops.len() {
                        return Err(ChuniError::Parse(format!(
                            "CRE1 crop_index {ci} out of bounds (crops={}) on texture '{}' in cast '{}'",
                            tex.crops.len(),
                            tex.texture_stem,
                            cast.name
                        )));
                    }
                }
            }
        }
    }

    Ok(())
}
