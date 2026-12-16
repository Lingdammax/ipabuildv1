//! `SurfRideAtlasIndex`, Primary-Owner Union Rule, `ui_atlas_manifest.json` serialization,
//! and `sprite://srd/...` virtual URI resolution & RGBA8888 sub-image cropping.

use crate::dds_meta::{inspect_dds_file, inspect_dds_header};
use crate::types::{
    CropWrapMode, DdsHeaderInfo, ManifestCropEntry, ManifestSceneEntry, ManifestSummary,
    ManifestTextureEntry, ResolvedSpriteCrop, SrdCrop, SrdHeaderEnums, SrdProject, UiAtlasManifest,
    UiPresetSpriteRef, UiScenePreset,
};
use chuni_media_img::{decode_dds_bytes, DecodedRgba};
use chuni_types::{ChuniError, ChuniResult};
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::path::{Path, PathBuf};
use walkdir::WalkDir;

const MAX_CROP_DIM: u32 = 4096;

/// Internal merged texture record stored inside `SurfRideAtlasIndex`.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct IndexedTexture {
    pub texture_stem: String,
    pub dds_rel_path: Option<String>,
    pub dds_info: Option<DdsHeaderInfo>,
    pub authoring_width: u16,
    pub authoring_height: u16,
    pub wrap_mode: CropWrapMode,
    pub primary_owner_srd: Option<String>,
    pub referencing_srds: Vec<String>,
    pub crops: Vec<SrdCrop>,
    /// Case-insensitive alias -> crop index within `self.crops`.
    #[serde(skip)]
    pub alias_to_crop_idx: HashMap<String, usize>,
}

impl IndexedTexture {
    fn rebuild_alias_map(&mut self) {
        self.alias_to_crop_idx.clear();
        for (idx, crop) in self.crops.iter().enumerate() {
            for alias in &crop.aliases {
                self.alias_to_crop_idx
                    .entry(alias.to_ascii_lowercase())
                    .or_insert(idx);
            }
        }
    }

    pub fn effective_width(&self) -> u32 {
        self.dds_info
            .as_ref()
            .map(|d| d.width)
            .unwrap_or(self.authoring_width as u32)
    }

    pub fn effective_height(&self) -> u32 {
        self.dds_info
            .as_ref()
            .map(|d| d.height)
            .unwrap_or(self.authoring_height as u32)
    }
}

/// Master index of all SurfRide `.srd` projects, `.h` enums, and `.dds` textures.
///
/// Can be built either from a live `data/surfboard/` directory, a generic VFS reader callback,
/// or loaded instantaneously from a pre-generated `ui_atlas_manifest.json`.
#[derive(Debug, Clone)]
pub struct SurfRideAtlasIndex {
    projects: Vec<SrdProject>,
    header_enums: BTreeMap<String, SrdHeaderEnums>,
    scenes: Vec<ManifestSceneEntry>,
    textures: Vec<IndexedTexture>,
    extra_dds_files: BTreeMap<String, DdsHeaderInfo>,
    textures_by_lower: HashMap<String, usize>,
    projects_by_lower: HashMap<String, usize>,
    scenes_by_lower: HashMap<String, usize>,
    summary: ManifestSummary,
    presets: BTreeMap<String, UiScenePreset>,
}

impl SurfRideAtlasIndex {
    /// Scan and index all `surfboard/**/*.srd`, `*.h`, and `*.dds` directly from a filesystem directory.
    pub fn from_surfboard_dir(surfboard_dir: &Path) -> ChuniResult<Self> {
        if !surfboard_dir.is_dir() {
            return Err(ChuniError::NotFound(format!(
                "surfboard directory does not exist: {}",
                surfboard_dir.display()
            )));
        }

        let mut srd_files: Vec<(String, PathBuf)> = Vec::new();
        let mut h_files: Vec<(String, PathBuf)> = Vec::new();
        let mut dds_files: Vec<(String, PathBuf)> = Vec::new();

        for entry in WalkDir::new(surfboard_dir).into_iter().filter_map(Result::ok) {
            if !entry.file_type().is_file() {
                continue;
            }
            let path = entry.path().to_path_buf();
            let rel = path
                .strip_prefix(surfboard_dir)
                .map_err(|e| ChuniError::Io(e.to_string()))?;
            let rel_norm = format!(
                "surfboard/{}",
                rel.to_string_lossy().replace('\\', "/")
            );
            let ext = path
                .extension()
                .and_then(|e| e.to_str())
                .unwrap_or("")
                .to_ascii_lowercase();
            match ext.as_str() {
                "srd" => srd_files.push((rel_norm, path)),
                "h" => h_files.push((rel_norm, path)),
                "dds" => dds_files.push((rel_norm, path)),
                _ => {}
            }
        }

        srd_files.sort_by(|a, b| a.0.cmp(&b.0));
        h_files.sort_by(|a, b| a.0.cmp(&b.0));
        dds_files.sort_by(|a, b| a.0.cmp(&b.0));

        let parsed_srds: ChuniResult<Vec<SrdProject>> = srd_files
            .par_iter()
            .map(|(rel, path)| {
                let bytes = std::fs::read(path)?;
                SrdProject::from_bytes(&bytes, rel.clone())
            })
            .collect();
        let mut projects = parsed_srds?;

        let parsed_headers: ChuniResult<Vec<(String, SrdHeaderEnums)>> = h_files
            .par_iter()
            .map(|(rel, path)| {
                let bytes = std::fs::read(path)?;
                let enums = SrdHeaderEnums::from_shift_jis_bytes(&bytes)?;
                Ok((rel.clone(), enums))
            })
            .collect();
        let headers = parsed_headers?;

        let inspected_dds: ChuniResult<Vec<(String, DdsHeaderInfo)>> = dds_files
            .par_iter()
            .map(|(rel, path)| {
                let info = inspect_dds_file(path)?;
                Ok((rel.clone(), info))
            })
            .collect();
        let dds_infos = inspected_dds?;

        Self::assemble_from_parsed(&mut projects, headers, dds_infos)
    }

    /// Scan and index all `surfboard/**/*.srd`, `*.h`, and `*.dds` through a VFS file-list + reader callback.
    pub fn from_vfs_reader<F>(rel_paths: &[String], read_bytes: F) -> ChuniResult<Self>
    where
        F: Fn(&str) -> ChuniResult<Vec<u8>> + Sync,
    {
        let mut srd_paths = Vec::new();
        let mut h_paths = Vec::new();
        let mut dds_paths = Vec::new();

        for raw in rel_paths {
            let norm = raw.replace('\\', "/");
            let lower = norm.to_ascii_lowercase();
            if !(lower.starts_with("surfboard/") || lower.contains("/surfboard/")) {
                continue;
            }
            if lower.ends_with(".srd") {
                srd_paths.push(norm);
            } else if lower.ends_with(".h") {
                h_paths.push(norm);
            } else if lower.ends_with(".dds") {
                dds_paths.push(norm);
            }
        }

        srd_paths.sort();
        h_paths.sort();
        dds_paths.sort();

        let parsed_srds: ChuniResult<Vec<SrdProject>> = srd_paths
            .par_iter()
            .map(|rel| {
                let bytes = read_bytes(rel)?;
                SrdProject::from_bytes(&bytes, rel.clone())
            })
            .collect();
        let mut projects = parsed_srds?;

        let parsed_headers: ChuniResult<Vec<(String, SrdHeaderEnums)>> = h_paths
            .par_iter()
            .map(|rel| {
                let bytes = read_bytes(rel)?;
                let enums = SrdHeaderEnums::from_shift_jis_bytes(&bytes)?;
                Ok((rel.clone(), enums))
            })
            .collect();
        let headers = parsed_headers?;

        let inspected_dds: ChuniResult<Vec<(String, DdsHeaderInfo)>> = dds_paths
            .par_iter()
            .map(|rel| {
                let bytes = read_bytes(rel)?;
                let info = inspect_dds_header(&bytes, bytes.len() as u64)?;
                Ok((rel.clone(), info))
            })
            .collect();
        let dds_infos = inspected_dds?;

        Self::assemble_from_parsed(&mut projects, headers, dds_infos)
    }

    fn assemble_from_parsed(
        projects: &mut Vec<SrdProject>,
        headers: Vec<(String, SrdHeaderEnums)>,
        dds_infos: Vec<(String, DdsHeaderInfo)>,
    ) -> ChuniResult<Self> {
        // Map header rel path stem (without extension) -> (header_rel_path, SrdHeaderEnums)
        let mut header_by_stem_lower: HashMap<String, (String, SrdHeaderEnums)> = HashMap::new();
        let mut header_enums = BTreeMap::new();
        let mut header_paths_by_project = BTreeMap::new();

        for (rel, enums) in headers {
            let key = rel
                .strip_suffix(".h")
                .or_else(|| rel.strip_suffix(".H"))
                .unwrap_or(&rel)
                .to_ascii_lowercase();
            header_enums.insert(rel.clone(), enums.clone());
            header_by_stem_lower.insert(key, (rel, enums));
        }

        for proj in projects.iter_mut() {
            let stem_key = proj
                .srd_rel_path
                .strip_suffix(".srd")
                .or_else(|| proj.srd_rel_path.strip_suffix(".SRD"))
                .unwrap_or(&proj.srd_rel_path)
                .to_ascii_lowercase();
            if let Some((h_rel, enums)) = header_by_stem_lower.get(&stem_key) {
                proj.attach_header_enums(enums);
                header_paths_by_project.insert(proj.srd_rel_path.clone(), h_rel.clone());
            }
        }

        // Partition DDS files into surfboard/texture/*.dds (primary) vs local sibling DDS (e.g. testMode/)
        let mut texture_dds_by_lower: BTreeMap<String, (String, String, DdsHeaderInfo)> =
            BTreeMap::new();
        let mut extra_dds_files: BTreeMap<String, DdsHeaderInfo> = BTreeMap::new();

        for (rel, info) in dds_infos {
            let lower = rel.to_ascii_lowercase();
            let file_name = rel.rsplit('/').next().unwrap_or(&rel);
            let stem = strip_ext_ci(file_name, ".dds").to_string();
            let stem_lower = stem.to_ascii_lowercase();

            if lower.contains("surfboard/texture/") {
                texture_dds_by_lower.insert(stem_lower, (stem, rel, info));
            } else {
                extra_dds_files.insert(rel.clone(), info.clone());
                // Only use sibling DDS as fallback if texture/ doesn't have the stem
                texture_dds_by_lower
                    .entry(stem_lower)
                    .or_insert((stem, rel, info));
            }
        }

        // Collect all SRD TEX occurrences grouped by lowercase texture_stem
        struct TexOcc {
            proj_idx: usize,
            tex_idx: usize,
            stem_affinity: bool,
            crop_count: usize,
            srd_rel_path: String,
        }

        let mut occ_by_stem_lower: BTreeMap<String, Vec<TexOcc>> = BTreeMap::new();
        let mut total_srd_tex_refs = 0usize;
        let mut total_srd_crop_entries = 0usize;

        for (proj_idx, proj) in projects.iter().enumerate() {
            if let Some(ref texl) = proj.texture_list {
                let proj_base = strip_version(&proj.name);
                for (tex_idx, tex) in texl.textures.iter().enumerate() {
                    total_srd_tex_refs += 1;
                    total_srd_crop_entries += tex.crops.len();
                    let stem_lower = tex.texture_stem.to_ascii_lowercase();
                    let tex_base = strip_version(&tex.texture_stem);
                    let stem_affinity =
                        !proj_base.is_empty() && proj_base.eq_ignore_ascii_case(&tex_base);
                    occ_by_stem_lower.entry(stem_lower).or_default().push(TexOcc {
                        proj_idx,
                        tex_idx,
                        stem_affinity,
                        crop_count: tex.crops.len(),
                        srd_rel_path: proj.srd_rel_path.clone(),
                    });
                }
            }
        }

        // Build canonical union of all texture stems (both referenced by SRDs and standalone DDS in texture/)
        let mut all_stems_lower: BTreeSet<String> = BTreeSet::new();
        for k in texture_dds_by_lower.keys() {
            all_stems_lower.insert(k.clone());
        }
        for k in occ_by_stem_lower.keys() {
            all_stems_lower.insert(k.clone());
        }

        let mut textures: Vec<IndexedTexture> = Vec::with_capacity(all_stems_lower.len());

        for stem_lower in &all_stems_lower {
            let dds_entry = texture_dds_by_lower.get(stem_lower);
            let mut occs = occ_by_stem_lower.remove(stem_lower).unwrap_or_default();

            // Primary Owner Union Rule (Section 4.3):
            // 1) Stem Affinity desc, 2) Crop Count desc, 3) (srd_rel_path, tex_idx) asc
            occs.sort_by(|a, b| {
                b.stem_affinity
                    .cmp(&a.stem_affinity)
                    .then_with(|| b.crop_count.cmp(&a.crop_count))
                    .then_with(|| a.srd_rel_path.cmp(&b.srd_rel_path))
                    .then_with(|| a.tex_idx.cmp(&b.tex_idx))
            });

            let canonical_stem = dds_entry
                .map(|(s, _, _)| s.clone())
                .or_else(|| {
                    occs.first().map(|o| {
                        projects[o.proj_idx]
                            .texture_list
                            .as_ref()
                            .unwrap()
                            .textures[o.tex_idx]
                            .texture_stem
                            .clone()
                    })
                })
                .unwrap_or_else(|| stem_lower.clone());

            let mut merged_crops: Vec<SrdCrop> = Vec::new();
            let mut rect_to_merged_idx: HashMap<(i16, i16, i16, i16), usize> = HashMap::new();
            let mut primary_owner_srd: Option<String> = None;
            let mut referencing_set: BTreeSet<String> = BTreeSet::new();
            let mut authoring_width = dds_entry.map(|(_, _, i)| i.width as u16).unwrap_or(0);
            let mut authoring_height = dds_entry.map(|(_, _, i)| i.height as u16).unwrap_or(0);
            let mut wrap_mode = CropWrapMode::Clamp;

            for (rank, occ) in occs.iter().enumerate() {
                let tex = &projects[occ.proj_idx]
                    .texture_list
                    .as_ref()
                    .unwrap()
                    .textures[occ.tex_idx];
                referencing_set.insert(occ.srd_rel_path.clone());

                if rank == 0 {
                    primary_owner_srd = Some(occ.srd_rel_path.clone());
                    authoring_width = tex.width;
                    authoring_height = tex.height;
                    wrap_mode = tex.wrap_mode;

                    // Seed 0..K identically to Primary Owner
                    for (ci, crop) in tex.crops.iter().enumerate() {
                        let key = (crop.left, crop.top, crop.right, crop.bottom);
                        let mut cloned = crop.clone();
                        cloned.index = ci;
                        rect_to_merged_idx.entry(key).or_insert(ci);
                        merged_crops.push(cloned);
                    }
                } else {
                    // Fold secondary occurrences: merge aliases on identical rect, else append
                    if tex.wrap_mode == CropWrapMode::Repeat {
                        wrap_mode = CropWrapMode::Repeat;
                    }
                    for crop in &tex.crops {
                        let key = (crop.left, crop.top, crop.right, crop.bottom);
                        if let Some(&existing_idx) = rect_to_merged_idx.get(&key) {
                            let target = &mut merged_crops[existing_idx];
                            for alias in &crop.aliases {
                                if !target.aliases.iter().any(|a| a.eq_ignore_ascii_case(alias)) {
                                    target.aliases.push(alias.clone());
                                }
                            }
                        } else {
                            let new_idx = merged_crops.len();
                            let mut cloned = crop.clone();
                            cloned.index = new_idx;
                            rect_to_merged_idx.insert(key, new_idx);
                            merged_crops.push(cloned);
                        }
                    }
                }
            }

            let mut entry = IndexedTexture {
                texture_stem: canonical_stem,
                dds_rel_path: dds_entry.map(|(_, rel, _)| rel.clone()),
                dds_info: dds_entry.map(|(_, _, info)| info.clone()),
                authoring_width,
                authoring_height,
                wrap_mode,
                primary_owner_srd,
                referencing_srds: referencing_set.into_iter().collect(),
                crops: merged_crops,
                alias_to_crop_idx: HashMap::new(),
            };
            entry.rebuild_alias_map();
            textures.push(entry);
        }

        // Sort deterministically by texture_stem (case-insensitive, then exact)
        textures.sort_by(|a, b| {
            a.texture_stem
                .to_ascii_lowercase()
                .cmp(&b.texture_stem.to_ascii_lowercase())
                .then_with(|| a.texture_stem.cmp(&b.texture_stem))
        });

        let mut textures_by_lower = HashMap::with_capacity(textures.len());
        for (i, t) in textures.iter().enumerate() {
            textures_by_lower.insert(t.texture_stem.to_ascii_lowercase(), i);
        }

        // Edge Case E9: Theme-Variant Crop Inheritance (Exact-Dimension Match Rule, Section 4.3)
        let inheritance_rules: [(&str, &str); 3] = [
            ("chu_ui_common_bk_01_x_verse_x", "chu_ui_common_bk_01_verse"),
            ("chu_ui_common_bk_02_x_verse_x", "chu_ui_common_bk_02_verse"),
            ("chu_ui_common_bk_02_sun", "chu_ui_common_bk_02_verse"),
        ];
        for (dst_lower, src_lower) in inheritance_rules {
            if let (Some(&dst_idx), Some(&src_idx)) = (
                textures_by_lower.get(dst_lower),
                textures_by_lower.get(src_lower),
            ) {
                let dst_dim = (
                    textures[dst_idx].effective_width(),
                    textures[dst_idx].effective_height(),
                );
                let src_dim = (
                    textures[src_idx].authoring_width as u32,
                    textures[src_idx].authoring_height as u32,
                );
                if textures[dst_idx].crops.is_empty() && dst_dim == src_dim && dst_dim != (0, 0) {
                    let inherited_crops = textures[src_idx].crops.clone();
                    let inherited_wrap = textures[src_idx].wrap_mode;
                    textures[dst_idx].crops = inherited_crops;
                    textures[dst_idx].wrap_mode = inherited_wrap;
                    textures[dst_idx].authoring_width = dst_dim.0 as u16;
                    textures[dst_idx].authoring_height = dst_dim.1 as u16;
                    textures[dst_idx].rebuild_alias_map();
                }
            }
        }

        // Build ManifestSceneEntry records and project/scene lookup maps
        let mut scenes = Vec::with_capacity(projects.len());
        let mut projects_by_lower = HashMap::new();
        let mut scenes_by_lower = HashMap::new();

        let mut total_scenes = 0usize;
        let mut total_layers = 0usize;
        let mut total_casts = 0usize;

        for (pidx, proj) in projects.iter().enumerate() {
            projects_by_lower.insert(proj.name.to_ascii_lowercase(), pidx);
            scenes_by_lower.insert(proj.name.to_ascii_lowercase(), pidx);

            let canvas_size = proj
                .scenes
                .first()
                .map(|s| [s.width, s.height])
                .unwrap_or([1920, 1080]);
            let mut sub_scenes = Vec::new();
            let mut layers = Vec::new();
            let mut cast_count = 0usize;
            let mut animation_count = 0usize;
            let mut anim_set_count = 0usize;

            for scn in &proj.scenes {
                total_scenes += 1;
                sub_scenes.push(scn.name.clone());
                scenes_by_lower
                    .entry(scn.name.to_ascii_lowercase())
                    .or_insert(pidx);
                anim_set_count += scn.anim_sets.len();
                for lyr in &scn.layers {
                    total_layers += 1;
                    layers.push(lyr.name.clone());
                    cast_count += lyr.casts.len();
                    total_casts += lyr.casts.len();
                    animation_count += lyr.animations.len();
                }
            }

            let mut tex_names = Vec::new();
            let mut crop_count = 0usize;
            if let Some(ref texl) = proj.texture_list {
                for t in &texl.textures {
                    crop_count += t.crops.len();
                    if !tex_names
                        .iter()
                        .any(|x: &String| x.eq_ignore_ascii_case(&t.texture_stem))
                    {
                        tex_names.push(t.texture_stem.clone());
                    }
                }
            }

            scenes.push(ManifestSceneEntry {
                project_name: proj.name.clone(),
                srd_rel_path: proj.srd_rel_path.clone(),
                header_rel_path: header_paths_by_project.get(&proj.srd_rel_path).cloned(),
                canvas_size,
                sub_scenes,
                layers,
                textures: tex_names,
                cast_count,
                crop_count,
                animation_count,
                anim_set_count,
            });
        }

        let dds_texture_count = textures
            .iter()
            .filter(|t| {
                t.dds_rel_path
                    .as_deref()
                    .map(|p| p.to_ascii_lowercase().contains("surfboard/texture/"))
                    .unwrap_or(false)
            })
            .count();

        let summary = ManifestSummary {
            srd_project_count: projects.len(),
            header_file_count: header_enums.len(),
            scene_count: total_scenes,
            layer_count: total_layers,
            cast_count: total_casts,
            dds_texture_count,
            total_srd_tex_refs,
            total_srd_crop_entries,
        };

        let mut index = Self {
            projects: std::mem::take(projects),
            header_enums,
            scenes,
            textures,
            extra_dds_files,
            textures_by_lower,
            projects_by_lower,
            scenes_by_lower,
            summary,
            presets: BTreeMap::new(),
        };

        index.presets = index.build_default_presets();
        Ok(index)
    }

    /// Load lightweight pre-indexed metadata directly from `ui_atlas_manifest.json`
    /// without re-parsing any `.srd` or `.h` files.
    pub fn from_manifest_json(json_bytes: &[u8]) -> ChuniResult<Self> {
        let manifest: UiAtlasManifest = serde_json::from_slice(json_bytes)
            .map_err(|e| ChuniError::Parse(format!("invalid ui_atlas_manifest.json: {e}")))?;

        let mut textures = Vec::with_capacity(manifest.textures.len());
        let mut textures_by_lower = HashMap::with_capacity(manifest.textures.len());

        for (i, t) in manifest.textures.into_iter().enumerate() {
            let crops: Vec<SrdCrop> = t
                .crops
                .into_iter()
                .map(|c| SrdCrop {
                    index: c.index,
                    left: c.rect_px[0],
                    top: c.rect_px[1],
                    right: c.rect_px[2],
                    bottom: c.rect_px[3],
                    uv: c.uv,
                    aliases: c.aliases,
                })
                .collect();

            let auth_w = if t.authoring_width > 0 {
                t.authoring_width
            } else {
                t.width.min(u16::MAX as u32) as u16
            };
            let auth_h = if t.authoring_height > 0 {
                t.authoring_height
            } else {
                t.height.min(u16::MAX as u32) as u16
            };

            let dds_info = if t.dds_rel_path.is_some() && t.width > 0 && t.height > 0 {
                Some(DdsHeaderInfo {
                    width: t.width,
                    height: t.height,
                    pixel_format: t.pixel_format,
                    mip_count: t.mip_count,
                    file_size_bytes: t.file_size_bytes,
                })
            } else {
                None
            };

            let mut entry = IndexedTexture {
                texture_stem: t.texture_stem,
                dds_rel_path: t.dds_rel_path,
                dds_info,
                authoring_width: auth_w,
                authoring_height: auth_h,
                wrap_mode: t.wrap_mode,
                primary_owner_srd: t.primary_owner_srd,
                referencing_srds: t.referencing_srds,
                crops,
                alias_to_crop_idx: HashMap::new(),
            };
            entry.rebuild_alias_map();
            textures_by_lower.insert(entry.texture_stem.to_ascii_lowercase(), i);
            textures.push(entry);
        }

        let mut scenes_by_lower = HashMap::new();
        for (i, s) in manifest.scenes.iter().enumerate() {
            scenes_by_lower.insert(s.project_name.to_ascii_lowercase(), i);
            for sub in &s.sub_scenes {
                scenes_by_lower
                    .entry(sub.to_ascii_lowercase())
                    .or_insert(i);
            }
        }

        Ok(Self {
            projects: Vec::new(),
            header_enums: BTreeMap::new(),
            scenes: manifest.scenes,
            textures,
            extra_dds_files: BTreeMap::new(),
            textures_by_lower,
            projects_by_lower: HashMap::new(),
            scenes_by_lower,
            summary: manifest.summary,
            presets: manifest.presets,
        })
    }

    /// Build the structured `UiAtlasManifest` representation (Section 5.1 schema).
    pub fn build_manifest(&self) -> UiAtlasManifest {
        let textures: Vec<ManifestTextureEntry> = self
            .textures
            .iter()
            .map(|t| {
                let crops: Vec<ManifestCropEntry> = t
                    .crops
                    .iter()
                    .map(|c| {
                        let selector = c
                            .aliases
                            .first()
                            .cloned()
                            .unwrap_or_else(|| c.index.to_string());
                        ManifestCropEntry {
                            index: c.index,
                            rect_px: [c.left, c.top, c.right, c.bottom],
                            size_px: [c.pixel_width(), c.pixel_height()],
                            uv: [
                                round6(c.uv[0]),
                                round6(c.uv[1]),
                                round6(c.uv[2]),
                                round6(c.uv[3]),
                            ],
                            valid_area: c.is_valid_area(),
                            aliases: c.aliases.clone(),
                            sprite_uri: format!("sprite://srd/{}/{}", t.texture_stem, selector),
                        }
                    })
                    .collect();

                ManifestTextureEntry {
                    texture_stem: t.texture_stem.clone(),
                    dds_rel_path: t.dds_rel_path.clone(),
                    width: t.effective_width(),
                    height: t.effective_height(),
                    authoring_width: t.authoring_width,
                    authoring_height: t.authoring_height,
                    pixel_format: t
                        .dds_info
                        .as_ref()
                        .map(|d| d.pixel_format.clone())
                        .unwrap_or_else(|| "MISSING".to_string()),
                    mip_count: t.dds_info.as_ref().map(|d| d.mip_count).unwrap_or(0),
                    file_size_bytes: t.dds_info.as_ref().map(|d| d.file_size_bytes).unwrap_or(0),
                    wrap_mode: t.wrap_mode,
                    primary_owner_srd: t.primary_owner_srd.clone(),
                    referencing_srds: t.referencing_srds.clone(),
                    crops,
                }
            })
            .collect();

        UiAtlasManifest {
            schema_version: "1.0".to_string(),
            generator: "chuni-surfride".to_string(),
            summary: self.summary.clone(),
            textures,
            scenes: self.scenes.clone(),
            presets: self.presets.clone(),
        }
    }

    /// Export complete `ui_atlas_manifest.json` pretty-printed UTF-8 payload.
    pub fn to_manifest_json_pretty(&self) -> ChuniResult<String> {
        let manifest = self.build_manifest();
        serde_json::to_string_pretty(&manifest)
            .map_err(|e| ChuniError::Internal(format!("manifest serialize failed: {e}")))
    }

    pub fn projects(&self) -> &[SrdProject] {
        &self.projects
    }

    pub fn header_enums(&self) -> &BTreeMap<String, SrdHeaderEnums> {
        &self.header_enums
    }

    pub fn scenes(&self) -> &[ManifestSceneEntry] {
        &self.scenes
    }

    pub fn textures(&self) -> &[IndexedTexture] {
        &self.textures
    }

    pub fn extra_dds_files(&self) -> &BTreeMap<String, DdsHeaderInfo> {
        &self.extra_dds_files
    }

    pub fn summary(&self) -> &ManifestSummary {
        &self.summary
    }

    pub fn presets(&self) -> &BTreeMap<String, UiScenePreset> {
        &self.presets
    }

    pub fn get_texture(&self, stem: &str) -> Option<&IndexedTexture> {
        let key = strip_ext_ci(stem, ".dds").to_ascii_lowercase();
        self.textures_by_lower.get(&key).map(|&i| &self.textures[i])
    }

    pub fn get_project(&self, name: &str) -> Option<&SrdProject> {
        let key = strip_ext_ci(name, ".srd").to_ascii_lowercase();
        self.projects_by_lower.get(&key).map(|&i| &self.projects[i])
    }

    /// Resolve a virtual `sprite://srd/...` URI into a concrete `ResolvedSpriteCrop`.
    ///
    /// Supported forms:
    /// - `sprite://srd/<scene_or_tex>/<crop_name_or_idx>`
    /// - `sprite://srd/<tex_stem>` (defaults to full texture)
    /// - Optional `#crop=x,y,w,h` pixel override fragment on either form.
    pub fn resolve_sprite_uri(&self, uri: &str) -> ChuniResult<ResolvedSpriteCrop> {
        if uri.bytes().any(|b| b == 0) {
            return Err(ChuniError::InvalidArg(
                "sprite URI contains NUL byte".to_string(),
            ));
        }
        let trimmed = uri.trim();
        let (base_uri, fragment_opt) = match trimmed.split_once('#') {
            Some((left, frag)) => (left, Some(frag)),
            None => (trimmed, None),
        };

        let prefix = "sprite://srd/";
        if base_uri.len() <= prefix.len()
            || !base_uri[..prefix.len()].eq_ignore_ascii_case(prefix)
        {
            return Err(ChuniError::InvalidArg(format!(
                "invalid SurfRide sprite URI (expected 'sprite://srd/...'): {uri}"
            )));
        }
        let rest = &base_uri[prefix.len()..];
        if rest.is_empty()
            || rest.split('/').any(|seg| seg == "..")
            || rest.starts_with('/')
            || rest.ends_with('/')
        {
            return Err(ChuniError::InvalidArg(format!(
                "invalid path segments in sprite URI: {uri}"
            )));
        }

        let (raw_target, crop_token) = match rest.split_once('/') {
            Some((t, c)) => {
                if t.is_empty() || c.is_empty() {
                    return Err(ChuniError::InvalidArg(format!(
                        "empty segment in sprite URI: {uri}"
                    )));
                }
                (t, c)
            }
            None => (rest, "full"),
        };

        let explicit_crop_xywh = if let Some(frag) = fragment_opt {
            parse_crop_fragment(frag)?
        } else {
            None
        };

        let target_clean = strip_ext_ci(strip_ext_ci(raw_target, ".srd"), ".dds");
        let target_lower = target_clean.to_ascii_lowercase();

        let tex_match = self.textures_by_lower.get(&target_lower).copied();
        let scene_match = self.scenes_by_lower.get(&target_lower).copied();

        if tex_match.is_none() && scene_match.is_none() {
            return Err(ChuniError::NotFound(format!(
                "unknown SurfRide texture or scene '{raw_target}' in URI '{uri}'"
            )));
        }

        let mut resolved = self.resolve_crop_on_target(tex_match, scene_match, crop_token, uri)?;

        if let Some([x, y, w, h]) = explicit_crop_xywh {
            let auth_w = resolved.authoring_tex_size[0] as f32;
            let auth_h = resolved.authoring_tex_size[1] as f32;
            let uv = if auth_w > 0.0 && auth_h > 0.0 {
                [
                    (x as f32) / auth_w,
                    (y as f32) / auth_h,
                    ((x + w) as f32) / auth_w,
                    ((y + h) as f32) / auth_h,
                ]
            } else {
                [0.0, 0.0, 1.0, 1.0]
            };
            resolved.crop = SrdCrop {
                index: resolved.crop.index,
                left: x.clamp(i16::MIN as i32, i16::MAX as i32) as i16,
                top: y.clamp(i16::MIN as i32, i16::MAX as i32) as i16,
                right: (x + w).clamp(i16::MIN as i32, i16::MAX as i32) as i16,
                bottom: (y + h).clamp(i16::MIN as i32, i16::MAX as i32) as i16,
                uv,
                aliases: vec![format!("crop={x},{y},{w},{h}")],
            };
            resolved.explicit_crop_xywh = Some([x, y, w, h]);
        }

        Ok(resolved)
    }

    fn resolve_crop_on_target(
        &self,
        tex_idx_opt: Option<usize>,
        scene_idx_opt: Option<usize>,
        crop_token: &str,
        orig_uri: &str,
    ) -> ChuniResult<ResolvedSpriteCrop> {
        // 1) "full" shortcut
        if crop_token.eq_ignore_ascii_case("full") {
            let tex = if let Some(ti) = tex_idx_opt {
                &self.textures[ti]
            } else if let Some(si) = scene_idx_opt {
                self.primary_texture_for_scene(si).ok_or_else(|| {
                    ChuniError::NotFound(format!("scene has no textures in URI '{orig_uri}'"))
                })?
            } else {
                unreachable!();
            };
            return build_full_resolved(tex);
        }

        // 2) Qualified "<tex_idx_or_stem>:<crop_idx>"
        if let Some((tex_spec, crop_idx_str)) = crop_token.split_once(':') {
            let crop_idx = crop_idx_str.parse::<usize>().map_err(|_| {
                ChuniError::InvalidArg(format!(
                    "invalid crop index '{crop_idx_str}' in qualified selector '{crop_token}'"
                ))
            })?;

            // If tex_spec is a numeric index and we have a full SrdProject loaded, index project.texture_list directly
            if let Ok(local_ti) = tex_spec.parse::<usize>() {
                if let Some(si) = scene_idx_opt {
                    if let Some(proj) = self.projects.get(si) {
                        if let Some(ref texl) = proj.texture_list {
                            let srd_tex = texl.textures.get(local_ti).ok_or_else(|| {
                                ChuniError::NotFound(format!(
                                    "texture index {local_ti} out of bounds in project '{}'",
                                    proj.name
                                ))
                            })?;
                            let global_tex = self.get_texture(&srd_tex.texture_stem).ok_or_else(|| {
                                ChuniError::NotFound(format!(
                                    "backing DDS not found for '{}'",
                                    srd_tex.texture_stem
                                ))
                            })?;
                            let crop = srd_tex.crops.get(crop_idx).ok_or_else(|| {
                                ChuniError::NotFound(format!(
                                    "crop index {crop_idx} out of bounds on '{}:{}'",
                                    proj.name, local_ti
                                ))
                            })?;
                            return build_resolved_from_srd_crop(
                                global_tex,
                                [srd_tex.width, srd_tex.height],
                                srd_tex.wrap_mode,
                                crop.clone(),
                            );
                        }
                    } else if let Some(scene) = self.scenes.get(si) {
                        if let Some(stem) = scene.textures.get(local_ti) {
                            if let Some(tex) = self.get_texture(stem) {
                                return build_indexed_resolved(tex, crop_idx);
                            }
                        }
                    }
                }
            }

            // Otherwise resolve tex_spec as texture stem
            if let Some(tex) = self.get_texture(tex_spec) {
                return build_indexed_resolved(tex, crop_idx);
            }
            return Err(ChuniError::NotFound(format!(
                "qualified texture '{tex_spec}' not found in URI '{orig_uri}'"
            )));
        }

        // 3) Flattened project crop index "flat_<idx>"
        if let Some(flat_str) = crop_token
            .strip_prefix("flat_")
            .or_else(|| crop_token.strip_prefix("FLAT_"))
        {
            if let Ok(mut flat_idx) = flat_str.parse::<usize>() {
                if let Some(si) = scene_idx_opt {
                    if let Some(proj) = self.projects.get(si) {
                        if let Some(ref texl) = proj.texture_list {
                            for srd_tex in &texl.textures {
                                if flat_idx < srd_tex.crops.len() {
                                    let global_tex = self
                                        .get_texture(&srd_tex.texture_stem)
                                        .ok_or_else(|| {
                                            ChuniError::NotFound(format!(
                                                "backing texture '{}' missing",
                                                srd_tex.texture_stem
                                            ))
                                        })?;
                                    return build_resolved_from_srd_crop(
                                        global_tex,
                                        [srd_tex.width, srd_tex.height],
                                        srd_tex.wrap_mode,
                                        srd_tex.crops[flat_idx].clone(),
                                    );
                                }
                                flat_idx -= srd_tex.crops.len();
                            }
                        }
                    } else if let Some(scene) = self.scenes.get(si) {
                        for stem in &scene.textures {
                            if let Some(tex) = self.get_texture(stem) {
                                if flat_idx < tex.crops.len() {
                                    return build_indexed_resolved(tex, flat_idx);
                                }
                                flat_idx -= tex.crops.len();
                            }
                        }
                    }
                }
                return Err(ChuniError::NotFound(format!(
                    "flattened crop index '{crop_token}' out of range in URI '{orig_uri}'"
                )));
            }
        }

        // 4) Pure numeric index or "crop_<N>"
        let numeric_idx = crop_token.parse::<usize>().ok().or_else(|| {
            let lower = crop_token.to_ascii_lowercase();
            lower.strip_prefix("crop_").and_then(|n| n.parse::<usize>().ok())
        });
        if let Some(idx) = numeric_idx {
            if let Some(ti) = tex_idx_opt {
                return build_indexed_resolved(&self.textures[ti], idx);
            }
            if let Some(si) = scene_idx_opt {
                if let Some(tex) = self.primary_texture_for_scene(si) {
                    return build_indexed_resolved(tex, idx);
                }
            }
            return Err(ChuniError::NotFound(format!(
                "numeric crop {idx} could not be resolved in URI '{orig_uri}'"
            )));
        }

        // 5) Semantic alias lookup (case-insensitive)
        let alias_lower = crop_token.to_ascii_lowercase();

        // Priority A: Direct texture alias table
        if let Some(ti) = tex_idx_opt {
            let tex = &self.textures[ti];
            if let Some(&ci) = tex.alias_to_crop_idx.get(&alias_lower) {
                return build_indexed_resolved(tex, ci);
            }
        }

        // Priority B (or fallback when .srd & .dds share stem, e.g. CHU_UI_Time_00_v10):
        // Search all textures belonging to the matching scene/project.
        if let Some(si) = scene_idx_opt {
            // If full SrdProject is in memory, search its exact per-project crops first
            if let Some(proj) = self.projects.get(si) {
                if let Some(ref texl) = proj.texture_list {
                    for srd_tex in &texl.textures {
                        for crop in &srd_tex.crops {
                            if crop
                                .aliases
                                .iter()
                                .any(|a| a.eq_ignore_ascii_case(crop_token))
                            {
                                let global_tex = self
                                    .get_texture(&srd_tex.texture_stem)
                                    .ok_or_else(|| {
                                        ChuniError::NotFound(format!(
                                            "backing DDS missing for '{}'",
                                            srd_tex.texture_stem
                                        ))
                                    })?;
                                return build_resolved_from_srd_crop(
                                    global_tex,
                                    [srd_tex.width, srd_tex.height],
                                    srd_tex.wrap_mode,
                                    crop.clone(),
                                );
                            }
                        }
                    }
                }
            }

            // Manifest-loaded mode (or merged alias fallback across scene's textures)
            if let Some(scene) = self.scenes.get(si) {
                for stem in &scene.textures {
                    if let Some(tex) = self.get_texture(stem) {
                        if let Some(&ci) = tex.alias_to_crop_idx.get(&alias_lower) {
                            return build_indexed_resolved(tex, ci);
                        }
                    }
                }
            }
        }

        Err(ChuniError::NotFound(format!(
            "crop alias '{crop_token}' not found for URI '{orig_uri}'"
        )))
    }

    fn primary_texture_for_scene(&self, scene_idx: usize) -> Option<&IndexedTexture> {
        let scene = self.scenes.get(scene_idx)?;
        let first_stem = scene.textures.first()?;
        self.get_texture(first_stem)
    }

    /// Resolve a `sprite://srd/...` URI, load its `.dds` via `read_vfs_bytes`, decode via
    /// `chuni-media-img`, and return the exact cropped RGBA8888 sub-image.
    pub fn resolve_and_decode_srd_sprite(
        &self,
        uri: &str,
        read_vfs_bytes: impl Fn(&str) -> ChuniResult<Vec<u8>>,
    ) -> ChuniResult<DecodedRgba> {
        let spec = self.resolve_sprite_uri(uri)?;
        let dds_bytes = read_vfs_bytes(&spec.dds_vfs_rel_path)?;
        let atlas = decode_dds_bytes(&dds_bytes)?;
        extract_cropped_rgba(&atlas, &spec)
    }

    fn build_default_presets(&self) -> BTreeMap<String, UiScenePreset> {
        let mut presets = BTreeMap::new();

        let defs: Vec<(&str, &str, Vec<&str>, Vec<&str>, Vec<(&str, &str, &str)>)> = vec![
            (
                "advertise_title",
                "Advertise & Title Screen",
                vec![
                    "surfboard/advertise/CHU_UI_Advertise_00_v10.srd",
                    "surfboard/advertiseInfo/CHU_UI_Advertise_common_00_v10.srd",
                    "surfboard/common/commonBackGround/CHU_UI_Common_BK_00_v11.srd",
                ],
                vec![
                    "CHU_UI_Advertise_00_v250",
                    "CHU_UI_Common_BK_00_x_verse_x",
                    "CHU_UI_Common_BK_00_verse",
                    "CHU_UI_Advertise_segalogo",
                    "CHU_UI_Advertise_Allnetlogo",
                ],
                vec![
                    ("title_wordmark", "CHU_UI_Advertise_00_v250", "48"),
                    ("sub_logo_emblem", "CHU_UI_Advertise_00_v250", "26"),
                    ("jp_catchphrase", "CHU_UI_Advertise_00_v250", "37"),
                    ("copyright_sega", "CHU_UI_Advertise_00_v250", "11"),
                    ("copyright_font", "CHU_UI_Advertise_00_v250", "71"),
                    ("x_verse_bg_plate", "CHU_UI_Common_BK_00_x_verse_x", "full"),
                    ("sega_logo", "CHU_UI_Advertise_segalogo", "full"),
                    ("allnet_logo", "CHU_UI_Advertise_Allnetlogo", "full"),
                ],
            ),
            (
                "select",
                "Music Select & Genre Tabs",
                vec![
                    "surfboard/play/select/CHU_UI_Select_00_v10.srd",
                    "surfboard/play/musicSort/CHU_UI_Sort_00_v12.srd",
                ],
                vec![
                    "CHU_UI_Select_musicbox_00",
                    "CHU_UI_select_genre_00",
                    "CHU_UI_Common_Select_genre_00_v10",
                    "CHU_UI_select_00",
                ],
                vec![
                    ("musicbox_base", "CHU_UI_Select_musicbox_00", "0"),
                    ("level_base", "CHU_UI_Select_musicbox_00", "5"),
                    ("level_digit_0", "CHU_UI_Select_musicbox_00", "9"),
                    ("level_digit_1", "CHU_UI_Select_musicbox_00", "10"),
                    ("genre_frame_metal", "CHU_UI_select_genre_00", "11"),
                    ("genre_frame_gold", "CHU_UI_select_genre_00", "12"),
                ],
            ),
            (
                "playing",
                "Gameplay HUD Overlay",
                vec![
                    "surfboard/play/musicInfo/CHU_UI_Playing_00_v10.srd",
                    "surfboard/play/musicInfoChara/CHU_UI_Playing_01_v10.srd",
                ],
                vec!["CHU_UI_playing_00_v11", "CHU_UI_Playing_02_v11"],
                vec![
                    ("hud_base_basic", "CHU_UI_playing_00_v11", "0"),
                    ("hud_base_advanced", "CHU_UI_playing_00_v11", "1"),
                    ("hud_base_expert", "CHU_UI_playing_00_v11", "2"),
                    ("hud_base_master", "CHU_UI_playing_00_v11", "3"),
                    ("hud_base_ultima", "CHU_UI_playing_00_v11", "4"),
                    ("hud_base_worldsend", "CHU_UI_playing_00_v11", "5"),
                    ("judge_live_base", "CHU_UI_playing_00_v11", "6"),
                    ("clear_gauge_body_0", "CHU_UI_playing_00_v11", "7"),
                    ("clear_gauge_body_1", "CHU_UI_playing_00_v11", "8"),
                ],
            ),
            (
                "result",
                "Result Screen, Ranks & Score Digits",
                vec![
                    "surfboard/play/result/CHU_UI_Result_00_v10.srd",
                    "surfboard/play/result/CHU_UI_Result_01_v10.srd",
                    "surfboard/play/result/CHU_UI_Result_02_v10.srd",
                    "surfboard/play/result/CHU_UI_Result_05_v10.srd",
                    "surfboard/play/totalResult/CHU_UI_TotalResult_00_v10.srd",
                ],
                vec![
                    "CHU_UI_Result_00_v16",
                    "CHU_UI_Result_01_v16",
                    "CHU_UI_Result_Rank_00",
                    "CHU_UI_Result_score_NUM_01_v250",
                ],
                vec![
                    ("clear_banner_0", "CHU_UI_Result_00_v16", "0"),
                    ("award_full_combo", "CHU_UI_Result_01_v16", "2"),
                    ("award_all_justice", "CHU_UI_Result_01_v16", "3"),
                    ("rank_s", "CHU_UI_Result_Rank_00", "25"),
                    ("rank_a", "CHU_UI_Result_Rank_00", "26"),
                    ("rank_b", "CHU_UI_Result_Rank_00", "28"),
                    ("rank_c", "CHU_UI_Result_Rank_00", "27"),
                    ("rank_d", "CHU_UI_Result_Rank_00", "34"),
                    ("rank_plus", "CHU_UI_Result_Rank_00", "36"),
                    ("new_record_badge", "CHU_UI_Result_Rank_00", "50"),
                    ("score_digit_normal_0", "CHU_UI_Result_score_NUM_01_v250", "0"),
                    ("score_digit_platinum_0", "CHU_UI_Result_score_NUM_01_v250", "44"),
                ],
            ),
            (
                "transition",
                "Scene Transition Shutters",
                vec![
                    "surfboard/common/transition/CHU_UI_Transition_00_v10.srd",
                    "surfboard/common/transition/CHU_UI_LinkedVERSE_Transition_00.srd",
                    "surfboard/common/transition/CHU_UI_MateGarden_Transition_00.srd",
                ],
                vec![
                    "CHU_UI_Transition_v250",
                    "CHU_UI_Common_BK_00_Mate",
                    "CHU_UI_Common_BK_01_Mate",
                ],
                vec![
                    ("version_shutter_logo", "CHU_UI_Transition_v250", "0"),
                    ("version_shutter_sub", "CHU_UI_Transition_v250", "1"),
                    ("shutter_bk_base", "CHU_UI_Common_BK_00_Mate", "0"),
                ],
            ),
            (
                "time",
                "Countdown Timer & Screen Header Titles",
                vec!["surfboard/common/time/CHU_UI_Time_00_v10.srd"],
                vec!["CHU_UI_Time_00_v10", "CHU_UI_Time_title_00_v11"],
                vec![
                    ("time_digit_0", "CHU_UI_Time_00_v10", "0"),
                    ("time_digit_9", "CHU_UI_Time_00_v10", "9"),
                    ("time_infinity", "CHU_UI_Time_00_v10", "10"),
                    ("track_badge", "CHU_UI_Time_00_v10", "11"),
                    ("header_title_0", "CHU_UI_Time_title_00_v11", "0"),
                ],
            ),
            (
                "player_data",
                "Player Rating Plates & Level Counters",
                vec!["surfboard/common/playerData/CHU_UI_PlayerData_00_v10.srd"],
                vec!["CHU_UI_Common_rating_00_v13", "CHU_UI_Common_01_v11"],
                vec![
                    ("rating_plate_base", "CHU_UI_Common_rating_00_v13", "0"),
                    ("rating_plate_tier_0", "CHU_UI_Common_rating_00_v13", "1"),
                    ("rating_plate_tier_1", "CHU_UI_Common_rating_00_v13", "2"),
                    ("rating_plate_tier_2", "CHU_UI_Common_rating_00_v13", "3"),
                    ("rating_plate_tier_3", "CHU_UI_Common_rating_00_v13", "6"),
                    ("rating_plate_tier_4", "CHU_UI_Common_rating_00_v13", "25"),
                    ("player_level_digit_0", "CHU_UI_Common_01_v11", "0"),
                ],
            ),
        ];

        for (id, title, srds, key_texs, sprite_specs) in defs {
            let mut sprites = Vec::new();
            for (key, tex_stem, selector) in sprite_specs {
                let uri = format!("sprite://srd/{tex_stem}/{selector}");
                if let Ok(resolved) = self.resolve_sprite_uri(&uri) {
                    let canonical_selector = resolved
                        .crop
                        .aliases
                        .first()
                        .cloned()
                        .unwrap_or_else(|| selector.to_string());
                    sprites.push(UiPresetSpriteRef {
                        key: key.to_string(),
                        texture_stem: resolved.texture_stem.clone(),
                        crop_selector: canonical_selector.clone(),
                        sprite_uri: format!(
                            "sprite://srd/{}/{}",
                            resolved.texture_stem, canonical_selector
                        ),
                        rect_px: [
                            resolved.crop.left,
                            resolved.crop.top,
                            resolved.crop.right,
                            resolved.crop.bottom,
                        ],
                        size_px: [resolved.crop.pixel_width(), resolved.crop.pixel_height()],
                    });
                }
            }
            presets.insert(
                id.to_string(),
                UiScenePreset {
                    id: id.to_string(),
                    title: title.to_string(),
                    srd_files: srds.into_iter().map(String::from).collect(),
                    key_textures: key_texs.into_iter().map(String::from).collect(),
                    sprites,
                },
            );
        }

        presets
    }
}

/// Standalone helper resolving a `sprite://srd/...` URI against `index` and decoding its RGBA8888 crop.
pub fn resolve_and_decode_srd_sprite(
    index: &SurfRideAtlasIndex,
    uri: &str,
    read_vfs_bytes: impl Fn(&str) -> ChuniResult<Vec<u8>>,
) -> ChuniResult<DecodedRgba> {
    index.resolve_and_decode_srd_sprite(uri, read_vfs_bytes)
}

/// Pure function extracting a cropped `DecodedRgba` sub-image with UV scaling and `Clamp`/`Repeat` wrapping.
pub fn extract_cropped_rgba(
    atlas: &DecodedRgba,
    spec: &ResolvedSpriteCrop,
) -> ChuniResult<DecodedRgba> {
    atlas.validate()?;

    let (x0, y0, x1, y1) = if let Some([x, y, w, h]) = spec.explicit_crop_xywh {
        if w <= 0 || h <= 0 {
            return Err(ChuniError::InvalidArg(format!(
                "invalid #crop dimensions: {w}x{h}"
            )));
        }
        (x, y, x + w, y + h)
    } else {
        if !spec.crop.is_valid_area() {
            return Err(ChuniError::InvalidArg(format!(
                "crop rect [{}, {}, {}, {}] on '{}' has non-positive area",
                spec.crop.left,
                spec.crop.top,
                spec.crop.right,
                spec.crop.bottom,
                spec.texture_stem
            )));
        }
        let auth_w = spec.authoring_tex_size[0] as u32;
        let auth_h = spec.authoring_tex_size[1] as u32;
        if auth_w == 0 || auth_h == 0 || (atlas.width == auth_w && atlas.height == auth_h) {
            (
                spec.crop.left as i32,
                spec.crop.top as i32,
                spec.crop.right as i32,
                spec.crop.bottom as i32,
            )
        } else {
            let sx0 = (spec.crop.uv[0] * (atlas.width as f32)).round() as i32;
            let sy0 = (spec.crop.uv[1] * (atlas.height as f32)).round() as i32;
            let sx1 = ((spec.crop.uv[2] * (atlas.width as f32)).round() as i32).max(sx0 + 1);
            let sy1 = ((spec.crop.uv[3] * (atlas.height as f32)).round() as i32).max(sy0 + 1);
            (sx0, sy0, sx1, sy1)
        }
    };

    let out_w = (x1 - x0) as u32;
    let out_h = (y1 - y0) as u32;
    if out_w == 0 || out_h == 0 || out_w > MAX_CROP_DIM || out_h > MAX_CROP_DIM {
        return Err(ChuniError::InvalidArg(format!(
            "crop output size {out_w}x{out_h} exceeds safety limit {MAX_CROP_DIM}x{MAX_CROP_DIM}"
        )));
    }

    let atlas_w = atlas.width as i32;
    let atlas_h = atlas.height as i32;
    let mut out_rgba = vec![0u8; (out_w as usize) * (out_h as usize) * 4];

    if x0 >= 0 && y0 >= 0 && x1 <= atlas_w && y1 <= atlas_h {
        // Fast in-bounds row-slice copy
        let row_bytes = (out_w as usize) * 4;
        let atlas_stride = (atlas.width as usize) * 4;
        for dy in 0..(out_h as usize) {
            let src_y = (y0 as usize) + dy;
            let src_off = src_y * atlas_stride + (x0 as usize) * 4;
            let dst_off = dy * row_bytes;
            out_rgba[dst_off..dst_off + row_bytes]
                .copy_from_slice(&atlas.rgba[src_off..src_off + row_bytes]);
        }
    } else {
        // Wrapped (Repeat) or Clamped (Clamp) out-of-bounds UV extraction (Edge Case E8)
        let atlas_stride = (atlas.width as usize) * 4;
        for dy in 0..(out_h as i32) {
            let sy = match spec.wrap_mode {
                CropWrapMode::Repeat => (y0 + dy).rem_euclid(atlas_h) as usize,
                CropWrapMode::Clamp => (y0 + dy).clamp(0, atlas_h - 1) as usize,
            };
            let dst_row = (dy as usize) * (out_w as usize) * 4;
            let src_row = sy * atlas_stride;
            for dx in 0..(out_w as i32) {
                let sx = match spec.wrap_mode {
                    CropWrapMode::Repeat => (x0 + dx).rem_euclid(atlas_w) as usize,
                    CropWrapMode::Clamp => (x0 + dx).clamp(0, atlas_w - 1) as usize,
                };
                let src_off = src_row + sx * 4;
                let dst_off = dst_row + (dx as usize) * 4;
                out_rgba[dst_off..dst_off + 4].copy_from_slice(&atlas.rgba[src_off..src_off + 4]);
            }
        }
    }

    let out = DecodedRgba {
        width: out_w,
        height: out_h,
        rgba: out_rgba,
    };
    out.validate()?;
    Ok(out)
}

fn build_full_resolved(tex: &IndexedTexture) -> ChuniResult<ResolvedSpriteCrop> {
    let dds_rel_path = tex.dds_rel_path.clone().ok_or_else(|| {
        ChuniError::NotFound(format!(
            "no backing .dds file on disk for SurfRide texture '{}'",
            tex.texture_stem
        ))
    })?;
    let w = tex.effective_width().min(u16::MAX as u32) as u16;
    let h = tex.effective_height().min(u16::MAX as u32) as u16;
    Ok(ResolvedSpriteCrop {
        texture_stem: tex.texture_stem.clone(),
        dds_vfs_rel_path: dds_rel_path,
        authoring_tex_size: [w, h],
        wrap_mode: tex.wrap_mode,
        crop: SrdCrop::full_sheet(w, h),
        explicit_crop_xywh: None,
    })
}

fn build_indexed_resolved(tex: &IndexedTexture, idx: usize) -> ChuniResult<ResolvedSpriteCrop> {
    if tex.crops.is_empty() && idx == 0 {
        return build_full_resolved(tex);
    }
    let crop = tex.crops.get(idx).cloned().ok_or_else(|| {
        ChuniError::NotFound(format!(
            "crop index {idx} out of bounds for texture '{}' (count={})",
            tex.texture_stem,
            tex.crops.len()
        ))
    })?;
    let auth_w = if tex.authoring_width > 0 {
        tex.authoring_width
    } else {
        tex.effective_width().min(u16::MAX as u32) as u16
    };
    let auth_h = if tex.authoring_height > 0 {
        tex.authoring_height
    } else {
        tex.effective_height().min(u16::MAX as u32) as u16
    };
    build_resolved_from_srd_crop(tex, [auth_w, auth_h], tex.wrap_mode, crop)
}

fn build_resolved_from_srd_crop(
    tex: &IndexedTexture,
    authoring_tex_size: [u16; 2],
    wrap_mode: CropWrapMode,
    crop: SrdCrop,
) -> ChuniResult<ResolvedSpriteCrop> {
    let dds_rel_path = tex.dds_rel_path.clone().ok_or_else(|| {
        ChuniError::NotFound(format!(
            "no backing .dds file on disk for SurfRide texture '{}'",
            tex.texture_stem
        ))
    })?;
    Ok(ResolvedSpriteCrop {
        texture_stem: tex.texture_stem.clone(),
        dds_vfs_rel_path: dds_rel_path,
        authoring_tex_size,
        wrap_mode,
        crop,
        explicit_crop_xywh: None,
    })
}

fn parse_crop_fragment(frag: &str) -> ChuniResult<Option<[i32; 4]>> {
    if frag.is_empty() {
        return Ok(None);
    }
    for part in frag.split('&') {
        if let Some(rest) = part
            .strip_prefix("crop=")
            .or_else(|| part.strip_prefix("CROP="))
        {
            let nums: Vec<i32> = rest
                .split(',')
                .map(|s| {
                    s.trim().parse::<i32>().map_err(|_| {
                        ChuniError::InvalidArg(format!("invalid #crop integer in '{frag}'"))
                    })
                })
                .collect::<ChuniResult<_>>()?;
            if nums.len() != 4 || nums[2] <= 0 || nums[3] <= 0 {
                return Err(ChuniError::InvalidArg(format!(
                    "expected #crop=x,y,w,h with positive w,h; got '{frag}'"
                )));
            }
            return Ok(Some([nums[0], nums[1], nums[2], nums[3]]));
        }
    }
    Err(ChuniError::InvalidArg(format!(
        "unsupported sprite URI fragment '#{frag}'"
    )))
}

fn strip_ext_ci<'a>(s: &'a str, ext: &str) -> &'a str {
    if s.len() > ext.len() && s[s.len() - ext.len()..].eq_ignore_ascii_case(ext) {
        &s[..s.len() - ext.len()]
    } else {
        s
    }
}

/// Strip trailing version/index tokens (`_v\d+`, `_\d+`) for Primary-Owner Stem Affinity matching.
pub fn strip_version(stem: &str) -> String {
    let mut cur = stem;
    loop {
        let Some(pos) = cur.rfind('_') else {
            break;
        };
        let suffix = &cur[pos + 1..];
        let is_ver = if let Some(digits) = suffix
            .strip_prefix('v')
            .or_else(|| suffix.strip_prefix('V'))
        {
            !digits.is_empty() && digits.bytes().all(|b| b.is_ascii_digit())
        } else {
            !suffix.is_empty() && suffix.bytes().all(|b| b.is_ascii_digit())
        };
        if is_ver && pos > 0 {
            cur = &cur[..pos];
        } else {
            break;
        }
    }
    cur.to_string()
}

#[inline]
fn round6(v: f32) -> f32 {
    (v * 1_000_000.0).round() / 1_000_000.0
}
