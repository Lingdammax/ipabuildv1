//! Subsystem adapter bridge connecting the frozen 10-group C-ABI surface to
//! `chuni-vfs`, `chuni-chart`, `chuni-session`, `chuni-media-img`, `chuni-surfride`,
//! `chuni-arcade-gfx`, `chuni-media-audio`, `chuni-net`, and `chuni-pack`.

use chuni_arcade_gfx::ArcadeGfxIndex;
use chuni_chart::{parse_and_compile_c2s, ChartCompileOpts};
use chuni_media_audio::{
    probe_open_audio_candidates_for_stem, resolve_prioritized_audio_inputs, validate_ogg_file,
    AudioFallbackMeta, AudioPipeline, SfxCategory, SfxCueMap, SfxFallbackKind,
    OPEN_AUDIO_PRIORITY_EXTS,
};
use chuni_media_img::{decode_image_bytes, DecodedRgba, ImageCache};
use chuni_session::{JudgeSession, SessionScoreSnapshot};
use chuni_surfride::{extract_cropped_rgba, SurfRideAtlasIndex};
use chuni_types::{
    CatalogFilter, ChuniError, ChuniResult, CompiledChart, JudgeConfig, MusicEntry,
    PackUpgradeReport, SegatoolsProfile, SessionResult, SessionStepOutput, VfsMountConfig,
    VfsVersionInfo,
};
use chuni_vfs::LayeredVfs;
use once_cell::sync::OnceCell;
use std::collections::hash_map::DefaultHasher;
use std::collections::{HashMap, HashSet};
use std::hash::{Hash, Hasher};
use std::path::{Path, PathBuf};

pub type ChartLoadOpts = ChartCompileOpts;

/// Offset added to a non-negative `cue_id` to trigger chorus preview clip extraction
/// through the frozen `chuni_media_transcode_audio_to_path` C-ABI symbol without
/// altering its signature (`real_cue_id = cue_id - PREVIEW_CUE_ID_OFFSET`).
pub const PREVIEW_CUE_ID_OFFSET: i32 = 100_000_000;

/// Default song chorus preview clip duration (20 seconds).
pub const DEFAULT_PREVIEW_DURATION_MS: f64 = 20_000.0;

#[derive(Debug, Clone)]
struct AudioKitSlotEntry {
    slot: String,
    ogg_rel_path: Option<String>,
    wav_rel_path: Option<String>,
}

#[derive(Debug, Default)]
struct AudioKitIndex {
    kit_prefix: String,
    by_cue_id: HashMap<i32, AudioKitSlotEntry>,
    by_slot_lower: HashMap<String, AudioKitSlotEntry>,
}

impl AudioKitIndex {
    fn load_from_vfs(vfs: &LayeredVfs) -> Option<Self> {
        for (manifest_rel, prefix) in [
            ("extracted_audio_kit/audio_kit_manifest.json", "extracted_audio_kit"),
            ("audio_kit_manifest.json", ""),
        ] {
            let Ok(bytes) = vfs.read_bytes(manifest_rel) else {
                continue;
            };
            let text = String::from_utf8_lossy(&bytes);
            let trimmed = text.trim_start_matches('\u{feff}');
            let Ok(val) = serde_json::from_str::<serde_json::Value>(trimmed) else {
                continue;
            };
            let Some(slots) = val.get("slots").and_then(|v| v.as_array()) else {
                continue;
            };

            let mut index = Self {
                kit_prefix: prefix.to_string(),
                by_cue_id: HashMap::new(),
                by_slot_lower: HashMap::new(),
            };
            for item in slots {
                let Some(obj) = item.as_object() else {
                    continue;
                };
                let Some(slot) = obj
                    .get("slot")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                else {
                    continue;
                };
                let Some(cue_id) = obj.get("cue_id").and_then(|v| v.as_i64()) else {
                    continue;
                };
                let ogg_rel_path = obj
                    .get("ogg_rel_path")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(|s| s.replace('\\', "/"));
                let wav_rel_path = obj
                    .get("wav_rel_path")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(|s| s.replace('\\', "/"));

                let entry = AudioKitSlotEntry {
                    slot: slot.to_string(),
                    ogg_rel_path,
                    wav_rel_path,
                };
                index.by_cue_id.insert(cue_id as i32, entry.clone());
                index
                    .by_slot_lower
                    .insert(slot.to_ascii_lowercase(), entry);
            }
            if !index.by_cue_id.is_empty() || !index.by_slot_lower.is_empty() {
                return Some(index);
            }
        }
        None
    }

    fn candidate_vfs_paths(&self, entry: &AudioKitSlotEntry) -> Vec<String> {
        let mut out = Vec::new();
        let mut push_unique = |rel: String| {
            let clean = rel.trim_start_matches('/').to_string();
            if !clean.is_empty() && !out.iter().any(|x: &String| x.eq_ignore_ascii_case(&clean)) {
                out.push(clean);
            }
        };
        let join_kit = |sub: &str| -> String {
            let clean_sub = sub.trim_start_matches('/');
            if self.kit_prefix.is_empty() {
                clean_sub.to_string()
            } else {
                format!("{}/{clean_sub}", self.kit_prefix)
            }
        };

        // Strict open-audio priority: .ogg > .flac > .mp3 > .wav
        if let Some(ref ogg_rel) = entry.ogg_rel_path {
            push_unique(join_kit(ogg_rel));
        }
        push_unique(join_kit(&format!("ogg/{}.ogg", entry.slot)));
        push_unique(join_kit(&format!("{}.ogg", entry.slot)));

        for ext in ["flac", "mp3"] {
            push_unique(join_kit(&format!("{ext}/{}.{ext}", entry.slot)));
            push_unique(join_kit(&format!("{}.{ext}", entry.slot)));
        }

        if let Some(ref wav_rel) = entry.wav_rel_path {
            push_unique(join_kit(wav_rel));
        }
        push_unique(join_kit(&format!("wav/{}.wav", entry.slot)));
        push_unique(join_kit(&format!("{}.wav", entry.slot)));

        out
    }
}

/// Mounted VFS handle + media pipelines + lazy virtual atlas / audio kit indices.
pub struct VfsHandle {
    pub vfs: LayeredVfs,
    pub audio_pipeline: AudioPipeline,
    pub image_cache: Option<ImageCache>,
    surfride_index: OnceCell<SurfRideAtlasIndex>,
    arcade_gfx_index: OnceCell<ArcadeGfxIndex>,
    audio_kit_index: OnceCell<Option<AudioKitIndex>>,
    staging_namespace: String,
}

impl VfsHandle {
    pub fn mount(config: VfsMountConfig) -> ChuniResult<Self> {
        let audio_pipeline =
            AudioPipeline::from_config_path(config.audio_decoder_config.as_deref().map(Path::new));
        let image_cache = config
            .cache_dir
            .as_deref()
            .filter(|s| !s.trim().is_empty())
            .and_then(|d| ImageCache::new(PathBuf::from(d).join("img")).ok());
        let vfs = LayeredVfs::mount(config)?;
        let staging_namespace = compute_staging_namespace(&vfs);
        Ok(Self {
            vfs,
            audio_pipeline,
            image_cache,
            surfride_index: OnceCell::new(),
            arcade_gfx_index: OnceCell::new(),
            audio_kit_index: OnceCell::new(),
            staging_namespace,
        })
    }

    pub fn version_info(&self) -> VfsVersionInfo {
        self.vfs.version_info()
    }

    #[allow(dead_code)]
    pub fn query_catalog(&self, filter: &CatalogFilter) -> Vec<MusicEntry> {
        self.vfs.query_catalog(filter)
    }

    /// Unified catalog query supporting `songs` (default, 100% identical JSON array of
    /// `MusicEntry`) plus `characters` / `dds_images`, `chara_roster`, `nameplates`,
    /// `frames`, `trophies`, `avatars`, `stages`, and `ui_scenes`.
    pub fn query_catalog_json(&self, filter: &CatalogFilter) -> ChuniResult<serde_json::Value> {
        self.vfs.query_catalog_json(filter)
    }

    pub fn load_chart(
        &self,
        music_id: i32,
        diff_idx: i32,
        opts: &ChartLoadOpts,
    ) -> ChuniResult<CompiledChart> {
        let music = self
            .vfs
            .get_music(music_id)
            .ok_or_else(|| ChuniError::NotFound(format!("music_id={music_id} not found in VFS")))?;
        let slot = music
            .charts
            .iter()
            .find(|c| c.diff_idx == diff_idx && !c.chart_rel_path.is_empty())
            .ok_or_else(|| {
                ChuniError::NotFound(format!(
                    "chart (music_id={music_id}, diff_idx={diff_idx}) not found"
                ))
            })?;
        let bytes = self.vfs.read_bytes(&slot.chart_rel_path)?;
        parse_and_compile_c2s(&bytes, music_id, diff_idx, slot.constant, opts)
    }

    /// Lazily initialize the `SurfRideAtlasIndex`:
    /// 1. Instant mobile fast path: load `ui_atlas_manifest.json` or `surfboard/ui_atlas_manifest.json` from VFS.
    /// 2. Live desktop/VFS path: build from mounted `surfboard/**/*.srd` + `*.h` + `*.dds`.
    fn surfride_index(&self) -> ChuniResult<&SurfRideAtlasIndex> {
        self.surfride_index.get_or_try_init(|| {
            for manifest_rel in [
                "ui_atlas_manifest.json",
                "surfboard/ui_atlas_manifest.json",
                "extracted_ui_kit/ui_atlas_manifest.json",
            ] {
                if let Ok(bytes) = self.vfs.read_bytes(manifest_rel) {
                    if let Ok(idx) = SurfRideAtlasIndex::from_manifest_json(&bytes) {
                        return Ok(idx);
                    }
                }
            }

            let surfboard_files = self.vfs.list_files_with_prefix(Some("surfboard"), None);
            if surfboard_files.is_empty() {
                return Err(ChuniError::NotFound(
                    "no SurfRide ui_atlas_manifest.json or surfboard/ assets mounted in VFS"
                        .to_string(),
                ));
            }

            // Fast physical path when all mounted `surfboard/` files live inside one physical
            // directory (avoids reading full 304 MB DDS payloads just to inspect 128-byte headers).
            if let Some(phys_dir) = self.single_physical_surfboard_dir(&surfboard_files) {
                if let Ok(idx) = SurfRideAtlasIndex::from_surfboard_dir(&phys_dir) {
                    return Ok(idx);
                }
            }

            // General layer- and ZIP-aware VFS reader fallback.
            SurfRideAtlasIndex::from_vfs_reader(&surfboard_files, |rel| self.vfs.read_bytes(rel))
        })
    }

    fn single_physical_surfboard_dir(&self, surfboard_files: &[String]) -> Option<PathBuf> {
        let mut common_root: Option<PathBuf> = None;
        for rel in surfboard_files {
            let phys = self.vfs.resolve_physical_path(rel)?;
            let suffix = rel
                .strip_prefix("surfboard/")
                .or_else(|| rel.strip_prefix("SURFBOARD/"))?;
            let depth = suffix.split('/').count();
            let mut ancestor = phys.as_path();
            for _ in 0..depth {
                ancestor = ancestor.parent()?;
            }
            match &common_root {
                None => common_root = Some(ancestor.to_path_buf()),
                Some(existing) if existing == ancestor => {}
                Some(_) => return None,
            }
        }
        common_root.filter(|p| p.is_dir())
    }

    fn arcade_gfx_index(&self) -> &ArcadeGfxIndex {
        self.arcade_gfx_index
            .get_or_init(|| ArcadeGfxIndex::from_vfs_reader(|rel| self.vfs.read_bytes(rel)))
    }

    fn audio_kit_index(&self) -> Option<&AudioKitIndex> {
        self.audio_kit_index
            .get_or_init(|| AudioKitIndex::load_from_vfs(&self.vfs))
            .as_ref()
    }

    pub fn decode_image(&self, vfs_rel_path: &str) -> ChuniResult<DecodedRgba> {
        let trimmed = vfs_rel_path.trim();
        if trimmed.is_empty() {
            return Err(ChuniError::InvalidArg(
                "vfs_rel_path must not be empty".to_string(),
            ));
        }

        if let Some(after_scheme) = strip_prefix_ascii_ci(trimmed, "sprite://") {
            return self.decode_virtual_sprite(trimmed, after_scheme);
        }

        self.decode_vfs_image(trimmed)
    }

    fn decode_vfs_image(&self, vfs_rel_path: &str) -> ChuniResult<DecodedRgba> {
        let bytes = self.vfs.read_bytes(vfs_rel_path)?;
        if let Some(cache) = &self.image_cache {
            if let Ok(img) = cache.decode_or_get(&bytes, None) {
                return Ok(img);
            }
        }
        decode_image_bytes(&bytes)
    }

    fn decode_virtual_sprite(&self, full_uri: &str, after_scheme: &str) -> ChuniResult<DecodedRgba> {
        if strip_prefix_ascii_ci(after_scheme, "srd/").is_some() {
            let index = self.surfride_index()?;
            let spec = index.resolve_sprite_uri(full_uri)?;
            let atlas = self.decode_vfs_image(&spec.dds_vfs_rel_path)?;
            return extract_cropped_rgba(&atlas, &spec);
        }

        if let Some(rest) = strip_prefix_ascii_ci(after_scheme, "svo/") {
            return self.decode_arcade_gfx_sprite(&format!("sprite://svo/{rest}"));
        }
        if let Some(rest) = strip_prefix_ascii_ci(after_scheme, "afb/") {
            return self.decode_arcade_gfx_sprite(&format!("sprite://afb/{rest}"));
        }
        if let Some(rest) = strip_prefix_ascii_ci(after_scheme, "uvc/") {
            return self.decode_arcade_gfx_sprite(&format!("sprite://uvc/{rest}"));
        }
        if let Some(rest) = strip_prefix_ascii_ci(after_scheme, "arcade/") {
            return self.decode_arcade_gfx_sprite(&format!("sprite://arcade/{rest}"));
        }

        Err(ChuniError::InvalidArg(format!(
            "unsupported virtual sprite URI scheme: '{full_uri}'"
        )))
    }

    /// Resolve and decode `sprite://svo/`, `sprite://afb/`, `sprite://uvc/`, and
    /// `sprite://arcade/` virtual sprite URIs via lazy `ArcadeGfxIndex` + `ImageCache`.
    fn decode_arcade_gfx_sprite(&self, normalized_uri: &str) -> ChuniResult<DecodedRgba> {
        let cache_key = self.image_cache.as_ref().map(|_| {
            ImageCache::compute_key(
                format!("arcade_gfx:{}:{normalized_uri}", self.staging_namespace).as_bytes(),
                None,
            )
        });

        if let (Some(cache), Some(key)) = (&self.image_cache, &cache_key) {
            if let Ok(Some(hit)) = cache.get(key) {
                return Ok(hit);
            }
        }

        let index = self.arcade_gfx_index();
        let decoded = index.resolve_and_decode(normalized_uri, |rel| self.vfs.read_bytes(rel))?;

        if let (Some(cache), Some(key)) = (&self.image_cache, &cache_key) {
            let _ = cache.put(key, &decoded);
        }

        Ok(decoded)
    }

    pub fn transcode_audio_to_path(&self, cue_id: i32, out_wav_path: &Path) -> ChuniResult<()> {
        if cue_id < 0 {
            return self.transcode_sfx_cue_to_path(cue_id, out_wav_path);
        }

        let file_name_lower = out_wav_path
            .file_name()
            .and_then(|n| n.to_str())
            .map(|s| s.to_ascii_lowercase())
            .unwrap_or_default();

        let (real_cue_id, is_preview) = if cue_id >= PREVIEW_CUE_ID_OFFSET {
            (cue_id - PREVIEW_CUE_ID_OFFSET, true)
        } else if file_name_lower.contains(".preview.") {
            (cue_id, true)
        } else {
            (cue_id, false)
        };

        let cue = self
            .vfs
            .get_cue(real_cue_id)
            .ok_or_else(|| ChuniError::NotFound(format!("cue_id={real_cue_id} not found in VFS")))?;

        let cache_dir = self
            .vfs
            .config()
            .cache_dir
            .as_deref()
            .filter(|s| !s.trim().is_empty())
            .map(Path::new);

        let title = self
            .vfs
            .music_entries()
            .values()
            .find(|m| m.cue_id == real_cue_id)
            .map(|m| m.name.clone())
            .unwrap_or_else(|| cue.name.clone());

        let meta = AudioFallbackMeta {
            cue_id: real_cue_id,
            title,
            ..AudioFallbackMeta::default()
        };

        let stem_rel = if !cue.awb_rel_path.is_empty() {
            cue.awb_rel_path.as_str()
        } else {
            cue.acb_rel_path.as_str()
        };

        // Preview fast path: if a pre-baked `<stem>_preview.{ogg,flac,mp3,wav}` clip is bundled
        // inside a mobile `.chupack` or local cue folder, decode/copy it directly!
        if is_preview {
            if let Some((stem, _ext)) = stem_rel.rsplit_once('.') {
                let preview_stem = format!("{stem}_preview");
                let preview_inputs =
                    self.collect_open_audio_inputs(real_cue_id, &preview_stem, cache_dir);
                let prioritized_preview = resolve_prioritized_audio_inputs(&preview_inputs);
                if !prioritized_preview.is_empty() {
                    if is_ogg_path(out_wav_path) {
                        if let Some(src_ogg) = prioritized_preview
                            .iter()
                            .find(|p| is_ogg_path(p) && validate_ogg_file(p).is_some())
                        {
                            if let Some(parent) = out_wav_path.parent() {
                                if !parent.as_os_str().is_empty() {
                                    std::fs::create_dir_all(parent)?;
                                }
                            }
                            std::fs::copy(src_ogg, out_wav_path)?;
                            return Ok(());
                        }
                    }
                    let preview_meta = AudioFallbackMeta {
                        cue_id: real_cue_id.saturating_add(PREVIEW_CUE_ID_OFFSET),
                        ..meta.clone()
                    };
                    let _report = self.audio_pipeline.transcode_to_wav_with_cache(
                        &prioritized_preview,
                        out_wav_path,
                        cache_dir,
                        &preview_meta,
                    )?;
                    return Ok(());
                }
            }
        }

        let mut input_paths: Vec<PathBuf> = Vec::new();

        // 1. Probe open-format overrides sharing stem with awb/acb in strict priority:
        //    `.ogg > .flac > .mp3 > .wav` (supports BOTH physical paths AND `.chupack` ZIP entries!).
        if let Some((stem, _ext)) = stem_rel.rsplit_once('.') {
            input_paths.extend(self.collect_open_audio_inputs(real_cue_id, stem, cache_dir));
        }

        let has_open_audio = !input_paths.is_empty();

        // 2. Resolve physical paths for .awb / .acb (or stage zip-backed files when no open-audio found)
        if let Some(paths) = self.vfs.resolve_cue_audio_paths(real_cue_id) {
            if let Some(awb_phys) = paths.awb_physical_path {
                input_paths.push(awb_phys);
            } else if !has_open_audio {
                if let Some(awb_rel) = paths.awb_rel_path.as_deref() {
                    if self.vfs.exists(awb_rel) {
                        if let Ok(staged) = self.stage_vfs_file(real_cue_id, awb_rel, cache_dir) {
                            input_paths.push(staged);
                        }
                    }
                }
            }

            if let Some(acb_phys) = paths.acb_physical_path {
                input_paths.push(acb_phys);
            } else if !has_open_audio {
                if let Some(acb_rel) = paths.acb_rel_path.as_deref() {
                    if self.vfs.exists(acb_rel) {
                        if let Ok(staged) = self.stage_vfs_file(real_cue_id, acb_rel, cache_dir) {
                            input_paths.push(staged);
                        }
                    }
                }
            }
        }

        let prioritized = resolve_prioritized_audio_inputs(&input_paths);
        let eff_inputs: &[PathBuf] = if prioritized.is_empty() {
            &input_paths
        } else {
            &prioritized
        };

        if is_preview {
            let _report = self.audio_pipeline.transcode_preview_clip_to_path(
                eff_inputs,
                out_wav_path,
                None,
                DEFAULT_PREVIEW_DURATION_MS,
                cache_dir,
                &meta,
            )?;
        } else {
            let _report = self.audio_pipeline.transcode_to_wav_with_cache(
                eff_inputs,
                out_wav_path,
                cache_dir,
                &meta,
            )?;
        }
        Ok(())
    }

    fn collect_open_audio_inputs(
        &self,
        cue_id: i32,
        stem_rel: &str,
        cache_dir: Option<&Path>,
    ) -> Vec<PathBuf> {
        let mut found = Vec::new();
        let mut seen: HashSet<PathBuf> = HashSet::new();

        // Check both physical files and ZIP-backed `.chupack` entries in strict
        // `.ogg > .flac > .mp3 > .wav` priority order.
        for ext in OPEN_AUDIO_PRIORITY_EXTS {
            let candidate = format!("{stem_rel}.{ext}");
            if let Some(phys) = self.vfs.resolve_physical_path(&candidate) {
                if seen.insert(phys.clone()) {
                    found.push(phys);
                }
            } else if self.vfs.exists(&candidate) {
                if let Ok(staged) = self.stage_vfs_file(cue_id, &candidate, cache_dir) {
                    if seen.insert(staged.clone()) {
                        found.push(staged);
                    }
                }
            }
        }

        // Also probe the physical cue directory via `probe_open_audio_candidates_for_stem`
        // to pick up any local open-audio overrides dropped alongside `CueFile.xml`.
        if let Some((parent_rel, file_stem)) = stem_rel.rsplit_once('/') {
            let cue_xml_rel = format!("{parent_rel}/CueFile.xml");
            if let Some(xml_phys) = self.vfs.resolve_physical_path(&cue_xml_rel) {
                if let Some(parent_dir) = xml_phys.parent() {
                    for cand in probe_open_audio_candidates_for_stem(parent_dir, file_stem) {
                        if seen.insert(cand.clone()) {
                            found.push(cand);
                        }
                    }
                }
            }
        }

        found
    }

    /// Negative `cue_id` convention for SFX / BGM / system-voice cues without altering the
    /// frozen C-ABI: `cue_id < 0` maps bijectively to `sfx_cue_id = (-cue_id) - 1`
    /// (e.g. `-1 -> 0`, `-1058 -> 1057` `CRI_CHU_BGM_ENTRY_11_MATE`, `-225 -> 224` `se_tap`).
    ///
    /// Resolution order:
    /// 1. Mounted `extracted_audio_kit/` `.ogg`/`.flac`/`.mp3`/`.wav` (via `audio_kit_manifest.json`
    ///    or direct filename) — enables 100% authentic mobile `.chupack` BGM/Voice/SFX via pure-Rust
    ///    `NativeSymphonia` with zero external CLIs and without `data/sound/chu.awb`.
    /// 2. Desktop `data/sound/` (`chu.h` + `chu.acb`/`chu.awb`) -> crisp synthesized SFX fallback.
    fn transcode_sfx_cue_to_path(&self, neg_cue_id: i32, out_wav_path: &Path) -> ChuniResult<()> {
        let sfx_cue_id = (-neg_cue_id)
            .checked_sub(1)
            .ok_or_else(|| ChuniError::InvalidArg(format!("invalid negative cue_id={neg_cue_id}")))?;
        let sound_dir = self.resolve_sound_dir();
        let cue_map = SfxCueMap::from_sound_dir(&sound_dir).ok();
        let cache_dir = self
            .vfs
            .config()
            .cache_dir
            .as_deref()
            .filter(|s| !s.trim().is_empty())
            .map(Path::new);

        // Tier A: VFS-mounted `extracted_audio_kit/` (ZIP-backed `.chupack` or local folder)
        if let Some(kit_inputs) = self.resolve_extracted_audio_kit_inputs(
            sfx_cue_id,
            cue_map.as_ref(),
            &sound_dir,
            cache_dir,
        ) {
            let mut no_bpm_cfg = self.audio_pipeline.config().clone();
            no_bpm_cfg.fallback_synth_bpm_guide = false;
            let kit_pipeline = AudioPipeline::new(no_bpm_cfg);
            let meta = AudioFallbackMeta {
                cue_id: neg_cue_id,
                title: format!("sfx_{sfx_cue_id}"),
                ..AudioFallbackMeta::default()
            };
            if kit_pipeline
                .transcode_to_wav_with_cache(&kit_inputs, out_wav_path, cache_dir, &meta)
                .is_ok()
            {
                return Ok(());
            }
        }

        // Tier B: Desktop `data/sound/` (`chu.acb` / `chu.awb`) -> crisp synthesized SFX fallback
        let kind = cue_map
            .as_ref()
            .and_then(|m| m.entry_by_id(sfx_cue_id))
            .map(|e| match e.category {
                SfxCategory::Tap => SfxFallbackKind::Tap,
                SfxCategory::ExTap => SfxFallbackKind::ExTap,
                SfxCategory::Flick => SfxFallbackKind::Flick,
                SfxCategory::Air => SfxFallbackKind::Air,
                SfxCategory::Slide => SfxFallbackKind::Slide,
                SfxCategory::Hold => SfxFallbackKind::Hold,
                SfxCategory::SystemUi | SfxCategory::Voice => SfxFallbackKind::Ui,
                SfxCategory::Bgm | SfxCategory::Other => SfxFallbackKind::Tap,
            })
            .unwrap_or(SfxFallbackKind::Tap);

        let _report = self.audio_pipeline.transcode_sfx_cue_to_wav(
            &sound_dir,
            sfx_cue_id,
            out_wav_path,
            kind,
        )?;
        Ok(())
    }

    fn resolve_extracted_audio_kit_inputs(
        &self,
        sfx_cue_id: i32,
        cue_map: Option<&SfxCueMap>,
        sound_dir: &Path,
        cache_dir: Option<&Path>,
    ) -> Option<Vec<PathBuf>> {
        let mut candidate_rel_paths: Vec<String> = Vec::new();
        let mut push_cand = |rel: String| {
            if !candidate_rel_paths
                .iter()
                .any(|x| x.eq_ignore_ascii_case(&rel))
            {
                candidate_rel_paths.push(rel);
            }
        };

        // 1. Exact `cue_id` lookup in `extracted_audio_kit/audio_kit_manifest.json`
        if let Some(kit) = self.audio_kit_index() {
            if let Some(entry) = kit.by_cue_id.get(&sfx_cue_id) {
                for rel in kit.candidate_vfs_paths(entry) {
                    push_cand(rel);
                }
            } else if !sound_dir.join("chu.acb").is_file() {
                // Legacy Dart SFX slot mapping (0..=6) on mobile `.chupack` bundles without `chu.acb`
                let legacy_slot = match sfx_cue_id {
                    0 => Some("se_click"),
                    1 => Some("se_tap"),
                    2 => Some("se_extap"),
                    3 => Some("se_flick"),
                    4 => Some("se_air"),
                    5 => Some("se_slide"),
                    6 => Some("se_hold"),
                    _ => None,
                };
                if let Some(slot_name) = legacy_slot {
                    if let Some(entry) = kit.by_slot_lower.get(slot_name) {
                        for rel in kit.candidate_vfs_paths(entry) {
                            push_cand(rel);
                        }
                    }
                }
            }
        }

        // 2. Direct VFS `extracted_audio_kit/` and `sound/` open-audio filenames in strict priority
        let stream_name = cue_map
            .and_then(|m| m.entry_by_id(sfx_cue_id))
            .map(|e| e.stream_name.as_str());
        for ext in OPEN_AUDIO_PRIORITY_EXTS {
            if let Some(sname) = stream_name {
                push_cand(format!("extracted_audio_kit/{ext}/{sname}.{ext}"));
                push_cand(format!("extracted_audio_kit/{sname}.{ext}"));
                push_cand(format!("sound/{sname}.{ext}"));
            }
            push_cand(format!("extracted_audio_kit/{ext}/sfx_{sfx_cue_id}.{ext}"));
            push_cand(format!("extracted_audio_kit/sfx_{sfx_cue_id}.{ext}"));
            push_cand(format!("extracted_audio_kit/{ext}/cue_{sfx_cue_id}.{ext}"));
            push_cand(format!("extracted_audio_kit/cue_{sfx_cue_id}.{ext}"));
            push_cand(format!("sound/sfx_{sfx_cue_id}.{ext}"));
            push_cand(format!("sound/cue_{sfx_cue_id}.{ext}"));
        }

        let bucket = format!("sfx_{sfx_cue_id:06}");
        let mut resolved = Vec::new();
        for rel in candidate_rel_paths {
            if let Some(phys) = self.vfs.resolve_physical_path(&rel) {
                resolved.push(phys);
            } else if self.vfs.exists(&rel) {
                if let Ok(staged) = self.stage_vfs_file_in_bucket(&bucket, &rel, cache_dir) {
                    resolved.push(staged);
                }
            }
        }

        let prioritized = resolve_prioritized_audio_inputs(&resolved);
        if prioritized.is_empty() {
            None
        } else {
            Some(prioritized)
        }
    }

    fn resolve_sound_dir(&self) -> PathBuf {
        if let Some(p) = self.vfs.resolve_physical_path("sound/chu.h") {
            if let Some(parent) = p.parent() {
                return parent.to_path_buf();
            }
        }
        if let Some(base) = self.vfs.config().base_data_dir.as_deref() {
            let base_path = Path::new(base);
            let direct = base_path.join("sound");
            if direct.is_dir() {
                return direct;
            }
            if let Some(parent) = base_path.parent() {
                let sibling = parent.join("sound");
                if sibling.is_dir() {
                    return sibling;
                }
            }
        }
        std::env::temp_dir().join("chuniport_sound_fallback")
    }

    fn stage_vfs_file(
        &self,
        cue_id: i32,
        rel_path: &str,
        cache_dir: Option<&Path>,
    ) -> ChuniResult<PathBuf> {
        let bucket = format!("cue_{cue_id:06}");
        self.stage_vfs_file_in_bucket(&bucket, rel_path, cache_dir)
    }

    fn stage_vfs_file_in_bucket(
        &self,
        bucket: &str,
        rel_path: &str,
        cache_dir: Option<&Path>,
    ) -> ChuniResult<PathBuf> {
        let base_dir = cache_dir
            .map(Path::to_path_buf)
            .unwrap_or_else(|| std::env::temp_dir().join("chuniport_cache"));
        let staging_dir = base_dir
            .join("staging")
            .join(&self.staging_namespace)
            .join(bucket);
        std::fs::create_dir_all(&staging_dir)?;

        let file_name = rel_path.rsplit('/').next().unwrap_or("audio.bin");
        let target = staging_dir.join(file_name);
        if target.is_file() && std::fs::metadata(&target).map(|m| m.len() > 0).unwrap_or(false) {
            return Ok(target);
        }

        let bytes = self.vfs.read_bytes(rel_path)?;
        let tmp = staging_dir.join(format!(".{file_name}.{}.tmp", std::process::id()));
        std::fs::write(&tmp, &bytes)?;
        let _ = std::fs::rename(&tmp, &target).or_else(|_| {
            let _ = std::fs::remove_file(&target);
            std::fs::rename(&tmp, &target)
        });
        Ok(target)
    }
}

fn compute_staging_namespace(vfs: &LayeredVfs) -> String {
    let info = vfs.version_info();
    let mut hasher = DefaultHasher::new();
    info.effective_version.name.hash(&mut hasher);
    info.effective_version.major.hash(&mut hasher);
    info.effective_version.minor.hash(&mut hasher);
    info.effective_version.release.hash(&mut hasher);
    for layer in &info.layers {
        layer.id.hash(&mut hasher);
        layer.root_path.hash(&mut hasher);
        layer.file_count.hash(&mut hasher);
    }
    format!("vfs_{:016x}", hasher.finish())
}

fn strip_prefix_ascii_ci<'a>(s: &'a str, prefix: &str) -> Option<&'a str> {
    if s.len() >= prefix.len() && s[..prefix.len()].eq_ignore_ascii_case(prefix) {
        Some(&s[prefix.len()..])
    } else {
        None
    }
}

fn is_ogg_path(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .map(|ext| ext.eq_ignore_ascii_case("ogg") || ext.eq_ignore_ascii_case("oga"))
        .unwrap_or(false)
}

/// Real-time judgement session backed by `chuni_session::JudgeSession`.
pub struct SessionHandle {
    inner: JudgeSession,
    /// Lossless overflow cache for `chuni_session_step_bin` -> `chuni_session_take_overflow_json`.
    last_overflow_step: Option<SessionStepOutput>,
}

impl SessionHandle {
    pub fn create(chart: CompiledChart, config: JudgeConfig) -> ChuniResult<Self> {
        let inner = JudgeSession::new(chart, config)?;
        Ok(Self {
            inner,
            last_overflow_step: None,
        })
    }

    pub fn step(
        &mut self,
        now_ms: f64,
        slider_mask32: u32,
        air_mask6: u8,
        air_motion: i8,
    ) -> SessionStepOutput {
        self.last_overflow_step = None;
        self.inner.step(now_ms, slider_mask32, air_mask6, air_motion)
    }

    #[inline]
    pub fn score_snapshot(&self) -> SessionScoreSnapshot {
        self.inner.score_snapshot()
    }

    #[inline]
    pub fn set_last_overflow_step(&mut self, output: SessionStepOutput) {
        self.last_overflow_step = Some(output);
    }

    #[inline]
    pub fn take_last_overflow_step(&mut self) -> Option<SessionStepOutput> {
        self.last_overflow_step.take()
    }

    pub fn result(&self) -> SessionResult {
        self.inner.result()
    }
}

pub fn net_load_segatools(ini_path: &Path) -> ChuniResult<SegatoolsProfile> {
    chuni_net::load_segatools_profile(ini_path)
}

pub fn net_request(
    profile: &SegatoolsProfile,
    action: &str,
    payload_json: &str,
) -> ChuniResult<String> {
    let payload: serde_json::Value = if payload_json.trim().is_empty() {
        serde_json::json!({})
    } else {
        serde_json::from_str(payload_json)
            .map_err(|e| ChuniError::InvalidArg(format!("invalid payload_json: {e}")))?
    };
    let resp = chuni_net::execute_net_request(profile, action, payload)?;
    serde_json::to_string(&resp)
        .map_err(|e| ChuniError::Internal(format!("failed to serialize net response: {e}")))
}

pub fn pack_import_or_upgrade(
    src_path: &Path,
    dst_pack_dir: &Path,
    progress_json_path: Option<&Path>,
) -> ChuniResult<PackUpgradeReport> {
    chuni_pack::import_or_upgrade(src_path, dst_pack_dir, progress_json_path)
}
