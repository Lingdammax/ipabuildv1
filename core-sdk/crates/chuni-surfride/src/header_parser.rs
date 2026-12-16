//! Shift-JIS (`cp932`) `SurfrideExporter` companion `*.h` enum and `SrSlotDataBase` parser.

use crate::types::{SrdHeaderEnums, SrdSlotField};
use chuni_types::{ChuniError, ChuniResult};
use std::collections::HashMap;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ActiveBlock {
    None,
    Scenes,
    Layers,
    Animations,
    Casts,
    ReferenceCasts,
    AnimationSets,
    SlotPublic,
    SlotOther,
}

impl SrdHeaderEnums {
    /// Decode Shift-JIS (or UTF-8) `SurfrideExporter` `.h` bytes and extract all 6 enum blocks + slots.
    pub fn from_shift_jis_bytes(bytes: &[u8]) -> ChuniResult<Self> {
        let text = if let Ok(s) = std::str::from_utf8(bytes) {
            s.to_string()
        } else {
            let (cow, _, _) = encoding_rs::SHIFT_JIS.decode(bytes);
            cow.into_owned()
        };

        let mut out = SrdHeaderEnums::default();
        let mut block = ActiveBlock::None;

        // Track scene_ident -> (scene_name, 1-based scene_idx)
        let mut scene_ident_map: HashMap<String, (String, u32)> = HashMap::new();
        // Track layer_ident -> (scene_name, layer_name, 1-based scene_idx, 1-based layer_idx)
        let mut layer_ident_map: HashMap<String, (String, String, u32, u32)> = HashMap::new();

        for raw_line in text.lines() {
            let line = strip_line_comment(raw_line).trim();
            if line.is_empty() {
                continue;
            }

            if line.starts_with("enum ") {
                let enum_name = line
                    .trim_start_matches("enum ")
                    .trim_end_matches('{')
                    .trim();
                if let Some(proj) = enum_name.strip_suffix("_Scenes") {
                    if out.project_name.is_empty() {
                        out.project_name = proj.to_string();
                    }
                    block = ActiveBlock::Scenes;
                } else if let Some(proj) = enum_name.strip_suffix("_Layers") {
                    if out.project_name.is_empty() {
                        out.project_name = proj.to_string();
                    }
                    block = ActiveBlock::Layers;
                } else if let Some(proj) = enum_name.strip_suffix("_Animations") {
                    if out.project_name.is_empty() {
                        out.project_name = proj.to_string();
                    }
                    block = ActiveBlock::Animations;
                } else if let Some(proj) = enum_name.strip_suffix("_Reference_Casts") {
                    if out.project_name.is_empty() {
                        out.project_name = proj.to_string();
                    }
                    block = ActiveBlock::ReferenceCasts;
                } else if let Some(proj) = enum_name.strip_suffix("_Casts") {
                    if out.project_name.is_empty() {
                        out.project_name = proj.to_string();
                    }
                    block = ActiveBlock::Casts;
                } else if let Some(proj) = enum_name.strip_suffix("_AnimationSets") {
                    if out.project_name.is_empty() {
                        out.project_name = proj.to_string();
                    }
                    block = ActiveBlock::AnimationSets;
                } else {
                    block = ActiveBlock::None;
                }
                continue;
            }

            if line.starts_with("struct ") && line.contains("SrSlotDataBase") {
                block = ActiveBlock::SlotOther;
                continue;
            }

            if line.starts_with("};") {
                block = ActiveBlock::None;
                continue;
            }

            if matches!(block, ActiveBlock::SlotPublic | ActiveBlock::SlotOther) {
                if line == "public:" {
                    block = ActiveBlock::SlotPublic;
                    continue;
                }
                if line == "protected:" || line == "private:" {
                    block = ActiveBlock::SlotOther;
                    continue;
                }
                if block == ActiveBlock::SlotPublic {
                    if let Some((cpp_type, field_name)) = parse_slot_member(line) {
                        let idx = out.slots.len();
                        out.slots.push(SrdSlotField {
                            index: idx,
                            cpp_type,
                            name: field_name,
                        });
                    }
                }
                continue;
            }

            if line == "{" {
                continue;
            }

            let Some((lhs, rhs)) = split_enum_assignment(line) else {
                continue;
            };

            match block {
                ActiveBlock::Scenes => {
                    let scn_idx = extract_factor(rhs, "sr_scn_ofs").ok_or_else(|| {
                        ChuniError::Parse(format!(
                            "missing sr_scn_ofs factor in scene enum line: {line}"
                        ))
                    })?;
                    let scene_name = strip_prefix_ident(lhs, "Scene_", &out.project_name);
                    scene_ident_map.insert(lhs.to_string(), (scene_name, scn_idx));
                    out.scenes.push((lhs.to_string(), scn_idx));
                }
                ActiveBlock::Layers => {
                    let lyr_idx = extract_factor(rhs, "sr_lyr_ofs").ok_or_else(|| {
                        ChuniError::Parse(format!(
                            "missing sr_lyr_ofs factor in layer enum line: {line}"
                        ))
                    })?;
                    let scene_ref = first_pipe_ident(rhs).unwrap_or("");
                    let (scene_name, scn_idx) = scene_ident_map
                        .get(scene_ref)
                        .cloned()
                        .unwrap_or_else(|| (String::new(), 0));
                    let layer_name = extract_layer_name(lhs, &out.project_name, &scene_name);
                    layer_ident_map
                        .insert(lhs.to_string(), (scene_name, layer_name, scn_idx, lyr_idx));
                    out.layers.push((lhs.to_string(), scn_idx, lyr_idx));
                }
                ActiveBlock::Animations => {
                    let anm_idx = extract_factor(rhs, "sr_anm_ofs").ok_or_else(|| {
                        ChuniError::Parse(format!(
                            "missing sr_anm_ofs factor in animation enum line: {line}"
                        ))
                    })?;
                    out.animations.push((lhs.to_string(), anm_idx));
                }
                ActiveBlock::Casts => {
                    let cst_idx = extract_factor(rhs, "sr_cst_ofs").ok_or_else(|| {
                        ChuniError::Parse(format!(
                            "missing sr_cst_ofs factor in cast enum line: {line}"
                        ))
                    })?;
                    let layer_ref = first_pipe_ident(rhs).unwrap_or("");
                    let (scene_name, layer_name) = layer_ident_map
                        .get(layer_ref)
                        .map(|(s, l, _, _)| (s.clone(), l.clone()))
                        .unwrap_or_else(|| (String::new(), String::new()));
                    out.casts
                        .push((lhs.to_string(), scene_name, layer_name, cst_idx));
                }
                ActiveBlock::ReferenceCasts => {
                    out.reference_casts.push(lhs.to_string());
                }
                ActiveBlock::AnimationSets => {
                    let set_idx = extract_factor(rhs, "sr_set_ofs").ok_or_else(|| {
                        ChuniError::Parse(format!(
                            "missing sr_set_ofs factor in animset enum line: {line}"
                        ))
                    })?;
                    let scn_idx = extract_factor(rhs, "sr_sol_ofs").unwrap_or_else(|| {
                        rhs.split('|')
                            .map(str::trim)
                            .find_map(|tok| scene_ident_map.get(tok).map(|(_, idx)| *idx))
                            .unwrap_or(0)
                    });
                    out.animation_sets.push((lhs.to_string(), scn_idx, set_idx));
                }
                ActiveBlock::None | ActiveBlock::SlotPublic | ActiveBlock::SlotOther => {}
            }
        }

        if out.project_name.is_empty() && out.total_enum_count() == 0 {
            return Err(ChuniError::Parse(
                "header file did not contain any recognizable SurfRide enum blocks".to_string(),
            ));
        }

        Ok(out)
    }
}

fn strip_line_comment(line: &str) -> &str {
    match line.find("//") {
        Some(idx) => &line[..idx],
        None => line,
    }
}

fn split_enum_assignment(line: &str) -> Option<(&str, &str)> {
    let eq = line.find('=')?;
    let lhs = line[..eq].trim();
    let rhs = line[eq + 1..].trim().trim_end_matches(',').trim();
    if lhs.is_empty() || rhs.is_empty() {
        return None;
    }
    Some((lhs, rhs))
}

fn first_pipe_ident(rhs: &str) -> Option<&str> {
    rhs.split('|')
        .map(str::trim)
        .find(|part| !part.is_empty() && !part.starts_with("sr_"))
}

fn extract_factor(rhs: &str, prefix: &str) -> Option<u32> {
    for part in rhs.split('|') {
        let p = part.trim();
        if let Some(rest) = p.strip_prefix(prefix) {
            let rest = rest.trim();
            if let Some(num_str) = rest.strip_prefix('*') {
                if let Ok(v) = num_str.trim().parse::<u32>() {
                    return Some(v);
                }
            }
        }
    }
    None
}

fn strip_prefix_ident(ident: &str, kind_prefix: &str, project_name: &str) -> String {
    let rest = ident.strip_prefix(kind_prefix).unwrap_or(ident);
    if !project_name.is_empty() {
        let proj_prefix = format!("{project_name}_");
        if let Some(stripped) = rest.strip_prefix(&proj_prefix) {
            return stripped.to_string();
        }
    }
    rest.to_string()
}

fn extract_layer_name(ident: &str, project_name: &str, scene_name: &str) -> String {
    let after_proj = strip_prefix_ident(ident, "Layer_", project_name);
    if !scene_name.is_empty() {
        let scn_prefix = format!("{scene_name}_");
        if let Some(stripped) = after_proj.strip_prefix(&scn_prefix) {
            return stripped.to_string();
        }
    }
    after_proj
}

fn parse_slot_member(line: &str) -> Option<(String, String)> {
    let trimmed = line.trim().trim_end_matches(';').trim();
    if trimmed.is_empty() || trimmed.contains('(') || trimmed.contains(')') {
        return None;
    }
    let mut parts: Vec<&str> = trimmed.split_whitespace().collect();
    if parts.len() < 2 {
        return None;
    }
    let name = parts.pop()?.to_string();
    let cpp_type = parts.join(" ");
    Some((cpp_type, name))
}
