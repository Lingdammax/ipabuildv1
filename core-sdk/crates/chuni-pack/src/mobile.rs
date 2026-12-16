//! Authentic mobile `.chupack` builder with parallel 192kbps `.ogg` audio transcoding,
//! SurfRide UI atlases, extracted UI/VFX/audio kits, and curated/full cosmetics.

use crate::manifest::{
    format_data_conf, is_forbidden_binary_path, is_reserved_pack_path, is_version_nonzero,
    normalize_rel_path, now_unix_ms, sha256_bytes, validate_safe_rel_path, write_progress,
    MobilePackAssetCounts, PackFileEntry, PackManifest, PACK_FORMAT_VERSION,
    PACK_MANIFEST_FILENAME,
};
use crate::scanner::{resolve_source_tree, ResolvedSourceFile, SourceContent};
use crate::{make_archive_temp_path, rename_replace_archive, zip_options_for_path};
use chuni_media_audio::{
    compute_cache_key, validate_ogg_file, AudioFallbackMeta, AudioPipeline,
    DEFAULT_OGG_BITRATE_KBPS,
};
use chuni_types::{ChuniError, ChuniResult, DataVersion};
use quick_xml::events::Event;
use quick_xml::Reader;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::fs::{self, File};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use walkdir::WalkDir;
use zip::{ZipArchive, ZipWriter};

pub const DEFAULT_DIST_DIR: &str = "E:/ChuniPort/dist";
pub const DEFAULT_OGG_CACHE_DIR: &str = "E:/ChuniPort/toolchain/tmp/ogg_cache";

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MobilePackConfig {
    /// Path to CHUNITHM game root (e.g. `E:/Game/mate`) or unpacked pack/A000 directory.
    pub game_root: PathBuf,
    /// Output `.chupack` zip archive path.
    pub out_archive: PathBuf,
    /// Optional path to curated song & cosmetic list JSON (e.g. `specs/curated_40_songs.json`).
    /// When `None`, packs ALL enabled songs and ALL cosmetics discovered under `game_root`.
    pub song_list_path: Option<PathBuf>,
    /// Distribution directory containing `ui_atlas_manifest.json`, `extracted_ui_kit/`,
    /// and `extracted_audio_kit/` (default: `E:/ChuniPort/dist`).
    pub dist_dir: Option<PathBuf>,
    /// Target Ogg Vorbis bitrate in kbps (default: 192).
    pub ogg_bitrate_kbps: u32,
    /// Parallel worker thread count for audio transcoding (`None` or `Some(0)` uses rayon default).
    pub jobs: Option<usize>,
    /// Whether to also transcode & bundle chorus preview `.ogg` clips (`<stem>_preview.ogg`).
    pub include_preview: bool,
    /// Persistent cache directory for transcoded `.ogg` files (default: `E:/ChuniPort/toolchain/tmp/ogg_cache`).
    pub audio_cache_dir: Option<PathBuf>,
    /// When `true` (default for mobile packs), omit raw `.awb`/`.acb` once `<stem>.ogg` succeeds.
    pub skip_raw_awb: bool,
    /// Whether to bundle the authentic UI/VFX/Audio kit (`surfboard`, `dds`, `uvc`,
    /// `extracted_ui_kit`, `extracted_audio_kit`). Default: `true`.
    pub include_authentic_kit: bool,
    /// Whether to transcode song cues into 192kbps `.ogg` (default: `true`).
    pub transcode_ogg: bool,
    /// Optional explicit path to `audio_decoder.json` config.
    pub audio_decoder_config: Option<PathBuf>,
    /// Optional path for atomic real-time progress JSON.
    pub progress_json_path: Option<PathBuf>,
}

impl Default for MobilePackConfig {
    fn default() -> Self {
        Self {
            game_root: PathBuf::new(),
            out_archive: PathBuf::new(),
            song_list_path: None,
            dist_dir: Some(PathBuf::from(DEFAULT_DIST_DIR)),
            ogg_bitrate_kbps: DEFAULT_OGG_BITRATE_KBPS,
            jobs: None,
            include_preview: false,
            audio_cache_dir: Some(PathBuf::from(DEFAULT_OGG_CACHE_DIR)),
            skip_raw_awb: true,
            include_authentic_kit: true,
            transcode_ogg: true,
            audio_decoder_config: None,
            progress_json_path: None,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MobilePackReport {
    pub game_root: String,
    pub out_archive_path: String,
    pub effective_version: DataVersion,
    pub mobile_authentic: bool,
    pub song_list_path: Option<String>,
    pub ogg_bitrate_kbps: u32,
    pub skip_raw_awb: bool,
    pub archived_files: usize,
    pub archive_size_bytes: u64,
    pub asset_counts: MobilePackAssetCounts,
    pub warnings: Vec<String>,
}

#[derive(Debug, Default)]
struct CuratedSelection {
    music_ids: BTreeSet<i32>,
    explicit_cue_ids: BTreeSet<i32>,
    cosmetics: Option<CuratedCosmeticsFilter>,
}

#[derive(Debug, Default)]
struct CuratedCosmeticsFilter {
    frame_dirs: HashSet<String>,
    nameplate_dirs: HashSet<String>,
    chara_dirs: HashSet<String>,
    dds_image_dirs: HashSet<String>,
    avatar_dirs: HashSet<String>,
    stage_dirs: HashSet<String>,
}

#[derive(Debug, Clone)]
struct ParsedMusicRef {
    music_id: i32,
    cue_id: i32,
    title: String,
    disabled: bool,
    dir_lower: String,
}

#[derive(Debug, Clone)]
struct ParsedCueRef {
    cue_id: i32,
    dir_canonical: String,
    dir_lower: String,
    xml_rel_path: String,
    audio_stem: String,
}

#[derive(Debug, Clone)]
enum ArchivePayload {
    DiskFile(PathBuf),
    ZipEntry { zip_path: PathBuf, entry_name: String },
}

#[derive(Debug, Clone)]
struct PlannedArchiveFile {
    rel_path: String,
    source_layer: String,
    payload: ArchivePayload,
}

#[derive(Debug)]
struct CueTranscodeJob {
    cue_id: i32,
    title: String,
    dir_canonical: String,
    audio_stem: String,
    source_files: Vec<ResolvedSourceFile>,
}

#[derive(Debug)]
struct CueTranscodeOutcome {
    cue_id: i32,
    ogg_entry: Option<PlannedArchiveFile>,
    preview_entry: Option<PlannedArchiveFile>,
    fallback_entries: Vec<PlannedArchiveFile>,
    cache_hit: bool,
    omitted_raw_count: usize,
    warnings: Vec<String>,
}

/// Build an authentic mobile `.chupack` zip archive (ZIP64) with pre-transcoded 192kbps `.ogg`
/// audio, SurfRide UI atlases, extracted UI/VFX/Audio kits, and curated or full cosmetics.
pub fn build_mobile_authentic_pack(config: &MobilePackConfig) -> ChuniResult<MobilePackReport> {
    let progress = config.progress_json_path.as_deref();
    let res = build_mobile_authentic_pack_inner(config);
    if let Err(ref err) = res {
        let _ = write_progress(
            progress,
            "failed",
            0,
            0,
            0,
            0,
            0,
            None,
            Some(err.to_string()),
        );
    }
    res
}

fn build_mobile_authentic_pack_inner(config: &MobilePackConfig) -> ChuniResult<MobilePackReport> {
    if !config.game_root.exists() {
        return Err(ChuniError::NotFound(format!(
            "game root does not exist: {}",
            config.game_root.display()
        )));
    }
    if config.out_archive.as_os_str().is_empty() {
        return Err(ChuniError::InvalidArg(
            "out_archive path must not be empty".to_string(),
        ));
    }

    let progress = config.progress_json_path.as_deref();
    let bitrate_kbps = if config.ogg_bitrate_kbps == 0 {
        DEFAULT_OGG_BITRATE_KBPS
    } else {
        config.ogg_bitrate_kbps
    };

    write_progress(progress, "scanning", 0, 0, 0, 0, 0, None, None)?;

    let selection = match &config.song_list_path {
        Some(path) => Some(parse_song_list(path)?),
        None => None,
    };

    let src_tree = resolve_source_tree(&config.game_root)?;
    let effective_version = src_tree.effective_version.clone().unwrap_or_default();

    // Index all resolved source files by lowercased parent directory and by lowercased rel_path.
    let mut files_by_dir: HashMap<String, Vec<ResolvedSourceFile>> = HashMap::new();
    let mut file_by_lower: HashMap<String, ResolvedSourceFile> = HashMap::new();
    let mut music_xml_files: Vec<ResolvedSourceFile> = Vec::new();
    let mut cue_xml_files: Vec<ResolvedSourceFile> = Vec::new();

    for item in &src_tree.files {
        let lower = item.rel_path.to_ascii_lowercase();
        let dir_lower = parent_dir_lower(&lower);
        files_by_dir.entry(dir_lower).or_default().push(item.clone());
        file_by_lower.insert(lower.clone(), item.clone());

        if lower.ends_with("/music.xml") || lower == "music.xml" {
            music_xml_files.push(item.clone());
        } else if lower.ends_with("/cuefile.xml") || lower == "cuefile.xml" {
            cue_xml_files.push(item.clone());
        }
    }

    // Parse Music.xml and CueFile.xml in parallel using rayon.
    let parsed_music: Vec<ParsedMusicRef> = music_xml_files
        .par_iter()
        .filter_map(|item| {
            let bytes = item.read_bytes().ok()?;
            let xml = String::from_utf8_lossy(&bytes);
            parse_music_xml_for_pack(&xml, &item.rel_path)
        })
        .collect();

    let parsed_cues: Vec<ParsedCueRef> = cue_xml_files
        .par_iter()
        .filter_map(|item| {
            let bytes = item.read_bytes().ok()?;
            let xml = String::from_utf8_lossy(&bytes);
            parse_cue_file_xml_for_pack(&xml, &item.rel_path)
        })
        .collect();

    let mut music_by_id: BTreeMap<i32, ParsedMusicRef> = BTreeMap::new();
    for m in parsed_music {
        music_by_id.insert(m.music_id, m);
    }

    let mut cue_by_id: BTreeMap<i32, ParsedCueRef> = BTreeMap::new();
    for c in parsed_cues {
        cue_by_id.insert(c.cue_id, c);
    }

    let mut warnings: Vec<String> = Vec::new();
    let mut counts = MobilePackAssetCounts::default();
    let mut planned: BTreeMap<String, PlannedArchiveFile> = BTreeMap::new();

    // -------------------------------------------------------------------------
    // 1. Select Songs & Collect Song Files (`music/musicXXXXXX/{Music.xml, *.c2s, *.dds}`)
    // -------------------------------------------------------------------------
    let mut selected_songs: Vec<ParsedMusicRef> = Vec::new();
    let mut selected_cue_ids: BTreeSet<i32> = BTreeSet::new();
    let mut cue_titles: HashMap<i32, String> = HashMap::new();

    match &selection {
        Some(sel) => {
            for &mid in &sel.music_ids {
                if let Some(m) = music_by_id.get(&mid) {
                    selected_cue_ids.insert(m.cue_id);
                    cue_titles
                        .entry(m.cue_id)
                        .or_insert_with(|| m.title.clone());
                    selected_songs.push(m.clone());
                } else {
                    warnings.push(format!("requested music_id={mid} not found in game root"));
                }
            }
            for &cid in &sel.explicit_cue_ids {
                selected_cue_ids.insert(cid);
            }
        }
        None => {
            for m in music_by_id.values() {
                if m.disabled {
                    continue;
                }
                selected_cue_ids.insert(m.cue_id);
                cue_titles
                    .entry(m.cue_id)
                    .or_insert_with(|| m.title.clone());
                selected_songs.push(m.clone());
            }
        }
    }

    counts.songs = selected_songs.len();

    for song in &selected_songs {
        if let Some(dir_files) = files_by_dir.get(&song.dir_lower) {
            for f in dir_files {
                let lower = f.rel_path.to_ascii_lowercase();
                if lower.ends_with("/music.xml")
                    || lower == "music.xml"
                    || lower.ends_with(".c2s")
                    || lower.ends_with(".dds")
                    || lower.ends_with(".png")
                    || lower.ends_with(".webp")
                    || lower.ends_with(".jpg")
                    || lower.ends_with(".jpeg")
                {
                    insert_resolved(&mut planned, f);
                }
            }
        }
    }

    // -------------------------------------------------------------------------
    // 2. Cue Files & Multi-threaded 192kbps `.ogg` Audio Transcoding
    // -------------------------------------------------------------------------
    let mut cue_jobs: Vec<CueTranscodeJob> = Vec::new();
    for &cid in &selected_cue_ids {
        let Some(cue) = cue_by_id.get(&cid) else {
            warnings.push(format!("cue_id={cid} referenced by song not found in cueFile/"));
            continue;
        };
        counts.cue_files += 1;

        // Always keep CueFile.xml intact so LayeredVfs::get_cue(cue_id) resolves cue metadata.
        if let Some(xml_item) = file_by_lower.get(&cue.xml_rel_path.to_ascii_lowercase()) {
            insert_resolved(&mut planned, xml_item);
        }

        let mut source_files: Vec<ResolvedSourceFile> = Vec::new();
        if let Some(dir_files) = files_by_dir.get(&cue.dir_lower) {
            for f in dir_files {
                if is_cue_audio_source_path(&f.rel_path) {
                    source_files.push(f.clone());
                }
            }
        }

        cue_jobs.push(CueTranscodeJob {
            cue_id: cid,
            title: cue_titles
                .get(&cid)
                .cloned()
                .unwrap_or_else(|| format!("cue_{cid:06}")),
            dir_canonical: cue.dir_canonical.clone(),
            audio_stem: cue.audio_stem.clone(),
            source_files,
        });
    }

    write_progress(
        progress,
        "transcoding_audio",
        0,
        cue_jobs.len(),
        0,
        0,
        0,
        None,
        None,
    )?;

    let audio_pipeline = match &config.audio_decoder_config {
        Some(p) => AudioPipeline::from_config_path(Some(p)),
        None => AudioPipeline::default(),
    };
    let cache_root = config
        .audio_cache_dir
        .clone()
        .unwrap_or_else(|| PathBuf::from(DEFAULT_OGG_CACHE_DIR));
    let ogg_cache_dir = cache_root.join("ogg");
    let preview_cache_dir = cache_root.join("preview");
    if config.transcode_ogg {
        fs::create_dir_all(&ogg_cache_dir)?;
        if config.include_preview {
            fs::create_dir_all(&preview_cache_dir)?;
        }
    }

    // Temporary staging dir if source files originate from a zip archive rather than disk.
    let staging_dir = if src_tree
        .files
        .iter()
        .any(|f| matches!(f.content, SourceContent::ZipEntry { .. }))
    {
        let dir = cache_root.join(format!(".zip_stage_{}", std::process::id()));
        fs::create_dir_all(&dir)?;
        Some(dir)
    } else {
        None
    };

    let run_transcode = || -> Vec<CueTranscodeOutcome> {
        cue_jobs
            .par_iter()
            .map(|job| {
                process_cue_job(
                    job,
                    config,
                    bitrate_kbps,
                    &audio_pipeline,
                    &ogg_cache_dir,
                    &preview_cache_dir,
                    staging_dir.as_deref(),
                )
            })
            .collect()
    };

    let mut outcomes = if let Some(jobs) = config.jobs.filter(|&n| n > 0) {
        let pool = rayon::ThreadPoolBuilder::new()
            .num_threads(jobs)
            .build()
            .map_err(|e| ChuniError::Internal(format!("failed to build rayon thread pool: {e}")))?;
        pool.install(run_transcode)
    } else {
        run_transcode()
    };

    if let Some(ref stage) = staging_dir {
        let _ = fs::remove_dir_all(stage);
    }

    outcomes.sort_by_key(|o| o.cue_id);
    for outcome in outcomes {
        warnings.extend(outcome.warnings);
        counts.raw_awb_omitted_count += outcome.omitted_raw_count;
        if let Some(ogg) = outcome.ogg_entry {
            counts.transcoded_ogg_count += 1;
            if outcome.cache_hit {
                counts.cached_ogg_hits += 1;
            }
            insert_planned(&mut planned, ogg);
        }
        if let Some(prev) = outcome.preview_entry {
            counts.preview_ogg_count += 1;
            insert_planned(&mut planned, prev);
        }
        for fb in outcome.fallback_entries {
            insert_planned(&mut planned, fb);
        }
    }

    // -------------------------------------------------------------------------
    // 3. Release Tags & `chusan_trans.txt`
    // -------------------------------------------------------------------------
    let mut release_tag_dirs: HashSet<String> = HashSet::new();
    for item in &src_tree.files {
        let lower = item.rel_path.to_ascii_lowercase();
        if lower.starts_with("releasetag/") {
            if lower.ends_with("/releasetag.xml") || lower == "releasetag.xml" {
                release_tag_dirs.insert(parent_dir_lower(&lower));
            }
            insert_resolved(&mut planned, item);
        }
    }
    counts.release_tags = release_tag_dirs.len();

    let dist_dir = config
        .dist_dir
        .clone()
        .unwrap_or_else(|| PathBuf::from(DEFAULT_DIST_DIR));

    // Bundle `chusan_trans.txt` (prefer game_root/src_tree, fallback to dist_dir / E:/ChuniPort).
    if let Some(trans_item) = file_by_lower.get("chusan_trans.txt") {
        insert_resolved(&mut planned, trans_item);
    } else {
        let fallback_candidates = [
            dist_dir.join("chusan_trans.txt"),
            PathBuf::from("E:/ChuniPort/chusan_trans.txt"),
        ];
        for cand in fallback_candidates {
            if cand.is_file() {
                insert_planned(
                    &mut planned,
                    PlannedArchiveFile {
                        rel_path: "chusan_trans.txt".to_string(),
                        source_layer: "dist".to_string(),
                        payload: ArchivePayload::DiskFile(cand),
                    },
                );
                break;
            }
        }
    }

    // -------------------------------------------------------------------------
    // 4. Authentic UI Atlas, Extracted UI/VFX Kit, DDS/UVC, Extracted Audio Kit
    // -------------------------------------------------------------------------
    if config.include_authentic_kit {
        // 4A. SurfRide UI Atlases (`surfboard/texture/*.dds`, `surfboard/**/*.srd`, `surfboard/**/*.h`)
        for item in &src_tree.files {
            let lower = item.rel_path.to_ascii_lowercase();
            if lower.starts_with("surfboard/") {
                if lower.ends_with(".dds") {
                    counts.surfboard_textures += 1;
                    insert_resolved(&mut planned, item);
                } else if lower.ends_with(".srd") {
                    counts.surfboard_srd_files += 1;
                    insert_resolved(&mut planned, item);
                } else if lower.ends_with(".h")
                    || lower.ends_with("ui_atlas_manifest.json")
                {
                    insert_resolved(&mut planned, item);
                }
            } else if lower.starts_with("dds/") && lower.ends_with(".dds") {
                counts.dds_files += 1;
                insert_resolved(&mut planned, item);
            } else if lower.starts_with("uvc/") && lower.ends_with(".uvc") {
                counts.uvc_files += 1;
                insert_resolved(&mut planned, item);
            }
        }

        // 4B. `ui_atlas_manifest.json` (bundle at BOTH top-level AND `surfboard/ui_atlas_manifest.json`)
        let atlas_manifest_payload = find_ui_atlas_manifest(&dist_dir, &file_by_lower);
        if let Some((source_layer, payload)) = atlas_manifest_payload {
            insert_planned(
                &mut planned,
                PlannedArchiveFile {
                    rel_path: "ui_atlas_manifest.json".to_string(),
                    source_layer: source_layer.clone(),
                    payload: payload.clone(),
                },
            );
            insert_planned(
                &mut planned,
                PlannedArchiveFile {
                    rel_path: "surfboard/ui_atlas_manifest.json".to_string(),
                    source_layer,
                    payload,
                },
            );
        } else {
            warnings.push(format!(
                "ui_atlas_manifest.json not found in {} or game root",
                dist_dir.display()
            ));
        }

        // 4C. `extracted_ui_kit/**` (PNGs + `arcade_gfx_manifest.json`)
        let mut ui_kit_keys: HashSet<String> = HashSet::new();
        for item in &src_tree.files {
            let lower = item.rel_path.to_ascii_lowercase();
            if lower.starts_with("extracted_ui_kit/") {
                ui_kit_keys.insert(lower);
                insert_resolved(&mut planned, item);
            }
        }
        let dist_ui_kit = dist_dir.join("extracted_ui_kit");
        if dist_ui_kit.is_dir() {
            for entry in WalkDir::new(&dist_ui_kit).follow_links(false) {
                let entry = entry.map_err(|e| ChuniError::Io(e.to_string()))?;
                if !entry.file_type().is_file() {
                    continue;
                }
                let rel = entry
                    .path()
                    .strip_prefix(&dist_ui_kit)
                    .map_err(|e| ChuniError::Io(e.to_string()))?;
                let safe = validate_safe_rel_path(&rel.to_string_lossy())?;
                if is_forbidden_binary_path(&safe) || is_reserved_pack_path(&safe) {
                    continue;
                }
                let archive_rel = format!("extracted_ui_kit/{safe}");
                ui_kit_keys.insert(archive_rel.to_ascii_lowercase());
                insert_planned(
                    &mut planned,
                    PlannedArchiveFile {
                        rel_path: archive_rel,
                        source_layer: "dist_ui_kit".to_string(),
                        payload: ArchivePayload::DiskFile(entry.path().to_path_buf()),
                    },
                );
            }
        } else if ui_kit_keys.is_empty() {
            warnings.push(format!(
                "extracted_ui_kit directory not found at {}",
                dist_ui_kit.display()
            ));
        }
        counts.ui_kit_files = ui_kit_keys.len();

        // 4D. `extracted_audio_kit/**` (prefer `.ogg` + JSON manifests over bulky `.wav`)
        let audio_kit_added = collect_extracted_audio_kit(&src_tree.files, &dist_dir, &mut planned)?;
        if audio_kit_added == 0 {
            warnings.push(format!(
                "extracted_audio_kit directory not found at {}",
                dist_dir.join("extracted_audio_kit").display()
            ));
        }
        counts.audio_kit_files = audio_kit_added;
    }

    // -------------------------------------------------------------------------
    // 5. Curated (or Full) Cosmetics: frame, namePlate, chara, ddsImage, avatarAccessory, stage
    // -------------------------------------------------------------------------
    let cosmetics_filter = selection.as_ref().and_then(|s| s.cosmetics.as_ref());
    let mut frame_dirs = HashSet::new();
    let mut nameplate_dirs = HashSet::new();
    let mut chara_dirs = HashSet::new();
    let mut dds_image_dirs = HashSet::new();
    let mut avatar_dirs = HashSet::new();
    let mut stage_dirs = HashSet::new();

    for item in &src_tree.files {
        let lower = item.rel_path.to_ascii_lowercase();
        let dir_lower = parent_dir_lower(&lower);

        if lower.starts_with("frame/") {
            let include = match cosmetics_filter {
                Some(f) if !f.frame_dirs.is_empty() => dir_matches_set(&dir_lower, &f.frame_dirs),
                _ => true,
            };
            if include {
                if lower.ends_with("/frame.xml") {
                    frame_dirs.insert(dir_lower);
                }
                insert_resolved(&mut planned, item);
            }
        } else if lower.starts_with("nameplate/") {
            let include = match cosmetics_filter {
                Some(f) => dir_matches_set(&dir_lower, &f.nameplate_dirs),
                None => true,
            };
            if include {
                if lower.ends_with("/nameplate.xml") {
                    nameplate_dirs.insert(dir_lower);
                }
                insert_resolved(&mut planned, item);
            }
        } else if lower.starts_with("chara/") {
            let include = match cosmetics_filter {
                Some(f) => dir_matches_set(&dir_lower, &f.chara_dirs),
                None => true,
            };
            if include {
                if lower.ends_with("/chara.xml") {
                    chara_dirs.insert(dir_lower);
                }
                insert_resolved(&mut planned, item);
            }
        } else if lower.starts_with("ddsimage/") {
            let include = match cosmetics_filter {
                Some(f) => dir_matches_set(&dir_lower, &f.dds_image_dirs),
                None => true,
            };
            if include {
                if lower.ends_with("/ddsimage.xml") {
                    dds_image_dirs.insert(dir_lower);
                }
                insert_resolved(&mut planned, item);
            }
        } else if lower.starts_with("avataraccessory/") {
            let include = match cosmetics_filter {
                Some(f) => dir_matches_set(&dir_lower, &f.avatar_dirs),
                None => true,
            };
            if include {
                if lower.ends_with("/avataraccessory.xml") {
                    avatar_dirs.insert(dir_lower);
                }
                insert_resolved(&mut planned, item);
            }
        } else if lower.starts_with("stage/") {
            let include_dir = match cosmetics_filter {
                Some(f) => dir_matches_set(&dir_lower, &f.stage_dirs),
                None => true,
            };
            // Bundle Stage.xml + artwork (.dds/.png/.webp/.jpg); omit bulky 3D `.afb` meshes.
            let include_file = !lower.ends_with(".afb");
            if include_dir && include_file {
                if lower.ends_with("/stage.xml") {
                    stage_dirs.insert(dir_lower);
                }
                insert_resolved(&mut planned, item);
            }
        } else if lower.starts_with("trophy/") && cosmetics_filter.is_none() {
            // In full-library mode, also include lightweight trophy metadata.
            insert_resolved(&mut planned, item);
        }
    }

    counts.frames = frame_dirs.len();
    counts.nameplates = nameplate_dirs.len();
    counts.characters = chara_dirs.len();
    counts.dds_images = dds_image_dirs.len();
    counts.avatar_accessories = avatar_dirs.len();
    counts.stages = stage_dirs.len();

    // -------------------------------------------------------------------------
    // 6. Stream ZIP64 Archive Atomically with Full SHA-256 Manifest
    // -------------------------------------------------------------------------
    let mut ordered_files: Vec<PlannedArchiveFile> = planned.into_values().collect();
    ordered_files.sort_by(|a, b| a.rel_path.cmp(&b.rel_path));

    let total_files = ordered_files.len();
    write_progress(progress, "packing", 0, total_files, 0, 0, 0, None, None)?;

    let tmp_out = make_archive_temp_path(&config.out_archive)?;
    let mut archived_entries: BTreeMap<String, PackFileEntry> = BTreeMap::new();
    let mut zip_cache: HashMap<PathBuf, ZipArchive<File>> = HashMap::new();

    let zip_result = (|| -> ChuniResult<()> {
        let out_file = File::create(&tmp_out)?;
        let mut writer = ZipWriter::new(out_file);
        let stride = if total_files <= 64 { 1 } else { 32 };

        for (idx, item) in ordered_files.iter().enumerate() {
            if is_forbidden_binary_path(&item.rel_path) || is_reserved_pack_path(&item.rel_path) {
                continue;
            }
            let opts = zip_options_for_path(&item.rel_path);
            writer
                .start_file(&item.rel_path, opts)
                .map_err(|e| ChuniError::Io(format!("zip start_file {}: {e}", item.rel_path)))?;

            let (sha, size) = write_payload_streaming(&mut writer, &item.payload, &mut zip_cache)?;
            archived_entries.insert(
                item.rel_path.clone(),
                PackFileEntry {
                    rel_path: item.rel_path.clone(),
                    sha256: sha,
                    size,
                    source_layer: item.source_layer.clone(),
                },
            );

            let processed = idx + 1;
            if processed % stride == 0 || processed == total_files {
                write_progress(
                    progress,
                    "packing",
                    processed,
                    total_files,
                    archived_entries.len(),
                    0,
                    0,
                    Some(item.rel_path.clone()),
                    None,
                )?;
            }
        }

        // Synthesize canonical `data.conf` at root
        if is_version_nonzero(&effective_version) {
            let conf_text = format_data_conf(&effective_version);
            let conf_bytes = conf_text.as_bytes();
            let conf_sha = sha256_bytes(conf_bytes);
            let conf_size = conf_bytes.len() as u64;
            writer
                .start_file("data.conf", zip_options_for_path("data.conf"))
                .map_err(|e| ChuniError::Io(format!("zip start_file data.conf: {e}")))?;
            writer.write_all(conf_bytes)?;
            archived_entries.insert(
                "data.conf".to_string(),
                PackFileEntry {
                    rel_path: "data.conf".to_string(),
                    sha256: conf_sha,
                    size: conf_size,
                    source_layer: "root".to_string(),
                },
            );
        }

        let audio_codec = if config.transcode_ogg {
            Some(format!("vorbis_ogg_{bitrate_kbps}kbps"))
        } else {
            None
        };

        let manifest = PackManifest {
            format_version: PACK_FORMAT_VERSION,
            pack_kind: "mobile_authentic".to_string(),
            mobile_authentic: true,
            audio_codec,
            asset_counts: Some(counts.clone()),
            previous_version: None,
            effective_version: effective_version.clone(),
            layer_versions: src_tree.layer_versions.clone(),
            data_conf_snapshots: src_tree.data_conf_snapshots.clone(),
            generated_at_ms: now_unix_ms(),
            music_count: counts.songs,
            files: archived_entries.clone(),
        };
        let manifest_bytes = serde_json::to_vec_pretty(&manifest)
            .map_err(|e| ChuniError::Internal(format!("manifest serialize failed: {e}")))?;
        writer
            .start_file(
                PACK_MANIFEST_FILENAME,
                zip_options_for_path(PACK_MANIFEST_FILENAME),
            )
            .map_err(|e| ChuniError::Io(format!("zip start_file manifest: {e}")))?;
        writer.write_all(&manifest_bytes)?;

        let mut f = writer
            .finish()
            .map_err(|e| ChuniError::Io(format!("zip finish failed: {e}")))?;
        f.flush()?;
        Ok(())
    })();

    if let Err(e) = zip_result {
        let _ = fs::remove_file(&tmp_out);
        return Err(e);
    }
    if let Err(e) = rename_replace_archive(&tmp_out, &config.out_archive) {
        let _ = fs::remove_file(&tmp_out);
        return Err(ChuniError::Io(e.to_string()));
    }

    let archive_size_bytes = fs::metadata(&config.out_archive)
        .map(|m| m.len())
        .unwrap_or(0);

    write_progress(
        progress,
        "completed",
        total_files,
        total_files,
        archived_entries.len(),
        0,
        0,
        None,
        None,
    )?;

    Ok(MobilePackReport {
        game_root: config.game_root.to_string_lossy().to_string(),
        out_archive_path: config.out_archive.to_string_lossy().to_string(),
        effective_version,
        mobile_authentic: true,
        song_list_path: config
            .song_list_path
            .as_ref()
            .map(|p| p.to_string_lossy().to_string()),
        ogg_bitrate_kbps: bitrate_kbps,
        skip_raw_awb: config.skip_raw_awb,
        archived_files: archived_entries.len(),
        archive_size_bytes,
        asset_counts: counts,
        warnings,
    })
}

fn process_cue_job(
    job: &CueTranscodeJob,
    config: &MobilePackConfig,
    bitrate_kbps: u32,
    audio_pipeline: &AudioPipeline,
    ogg_cache_dir: &Path,
    preview_cache_dir: &Path,
    zip_staging_dir: Option<&Path>,
) -> CueTranscodeOutcome {
    let mut outcome = CueTranscodeOutcome {
        cue_id: job.cue_id,
        ogg_entry: None,
        preview_entry: None,
        fallback_entries: Vec::new(),
        cache_hit: false,
        omitted_raw_count: 0,
        warnings: Vec::new(),
    };

    if job.source_files.is_empty() {
        outcome.warnings.push(format!(
            "cue_id={} ({}) has no audio source files",
            job.cue_id, job.dir_canonical
        ));
        return outcome;
    }

    if !config.transcode_ogg {
        let has_existing_ogg = job
            .source_files
            .iter()
            .any(|f| f.rel_path.to_ascii_lowercase().ends_with(".ogg"));
        for f in &job.source_files {
            if config.skip_raw_awb && has_existing_ogg && is_raw_cri_audio_path(&f.rel_path) {
                outcome.omitted_raw_count += 1;
                continue;
            }
            outcome.fallback_entries.push(resolved_to_planned(f));
        }
        return outcome;
    }

    // Resolve physical paths on disk (staging zip entries only if source came from an archive).
    let mut physical_inputs: Vec<PathBuf> = Vec::with_capacity(job.source_files.len());
    for f in &job.source_files {
        match &f.content {
            SourceContent::DiskPath(p) => physical_inputs.push(p.clone()),
            SourceContent::ZipEntry { .. } => {
                if let Some(stage_root) = zip_staging_dir {
                    let cue_stage = stage_root.join(format!("cue_{:06}", job.cue_id));
                    let fname = f.rel_path.rsplit('/').next().unwrap_or("audio.bin");
                    let target = cue_stage.join(fname);
                    if let Ok(bytes) = f.read_bytes() {
                        if fs::create_dir_all(&cue_stage).is_ok() && fs::write(&target, bytes).is_ok()
                        {
                            physical_inputs.push(target);
                        }
                    }
                }
            }
        }
    }

    if physical_inputs.is_empty() {
        outcome.warnings.push(format!(
            "cue_id={} failed to resolve audio input paths on disk",
            job.cue_id
        ));
        for f in &job.source_files {
            outcome.fallback_entries.push(resolved_to_planned(f));
        }
        return outcome;
    }

    let cache_key = compute_cache_key(job.cue_id, &physical_inputs);
    let cached_ogg = ogg_cache_dir.join(format!("{cache_key}_{bitrate_kbps}k.ogg"));
    let target_ogg_rel = if job.dir_canonical.is_empty() {
        format!("{}.ogg", job.audio_stem)
    } else {
        format!("{}/{}.ogg", job.dir_canonical, job.audio_stem)
    };

    let ogg_ok = if validate_ogg_file(&cached_ogg).is_some() {
        outcome.cache_hit = true;
        true
    } else {
        match audio_pipeline.transcode_to_ogg(&physical_inputs, &cached_ogg, bitrate_kbps) {
            Ok(()) => {
                if validate_ogg_file(&cached_ogg).is_some() {
                    true
                } else {
                    outcome.warnings.push(format!(
                        "cue_id={} transcoded ogg failed symphonia validation",
                        job.cue_id
                    ));
                    false
                }
            }
            Err(e) => {
                outcome.warnings.push(format!(
                    "cue_id={} ogg transcode failed ({e}); keeping original cue audio",
                    job.cue_id
                ));
                false
            }
        }
    };

    if ogg_ok {
        outcome.ogg_entry = Some(PlannedArchiveFile {
            rel_path: target_ogg_rel,
            source_layer: "ogg_transcode".to_string(),
            payload: ArchivePayload::DiskFile(cached_ogg.clone()),
        });

        // Optional chorus preview clip (`<cue_dir>/<stem>_preview.ogg`)
        if config.include_preview {
            let cached_preview =
                preview_cache_dir.join(format!("{cache_key}_{bitrate_kbps}k_preview.ogg"));
            let preview_rel = if job.dir_canonical.is_empty() {
                format!("{}_preview.ogg", job.audio_stem)
            } else {
                format!("{}/{}_preview.ogg", job.dir_canonical, job.audio_stem)
            };

            let preview_ok = if validate_ogg_file(&cached_preview).is_some() {
                true
            } else {
                let mut preview_inputs = Vec::with_capacity(physical_inputs.len() + 1);
                preview_inputs.push(cached_ogg.clone());
                preview_inputs.extend(physical_inputs.iter().cloned());
                let meta = AudioFallbackMeta {
                    cue_id: job.cue_id,
                    title: job.title.clone(),
                    ..AudioFallbackMeta::default()
                };
                match audio_pipeline.transcode_preview_clip_to_path(
                    &preview_inputs,
                    &cached_preview,
                    None,
                    20_000.0,
                    None,
                    &meta,
                ) {
                    Ok(_) => validate_ogg_file(&cached_preview).is_some(),
                    Err(e) => {
                        outcome.warnings.push(format!(
                            "cue_id={} preview clip failed ({e})",
                            job.cue_id
                        ));
                        false
                    }
                }
            };

            if preview_ok {
                outcome.preview_entry = Some(PlannedArchiveFile {
                    rel_path: preview_rel,
                    source_layer: "ogg_preview".to_string(),
                    payload: ArchivePayload::DiskFile(cached_preview),
                });
            }
        }

        // Skip bulky raw `.awb`/`.acb` when `skip_raw_awb` is enabled.
        for f in &job.source_files {
            if is_raw_cri_audio_path(&f.rel_path) {
                if config.skip_raw_awb {
                    outcome.omitted_raw_count += 1;
                } else {
                    outcome.fallback_entries.push(resolved_to_planned(f));
                }
            }
        }
    } else {
        // Fallback: preserve original audio files so the cue remains playable.
        for f in &job.source_files {
            outcome.fallback_entries.push(resolved_to_planned(f));
        }
    }

    outcome
}

fn find_ui_atlas_manifest(
    dist_dir: &Path,
    file_by_lower: &HashMap<String, ResolvedSourceFile>,
) -> Option<(String, ArchivePayload)> {
    let disk_candidates = [
        dist_dir.join("ui_atlas_manifest.json"),
        dist_dir.join("surfboard").join("ui_atlas_manifest.json"),
        dist_dir
            .join("extracted_ui_kit")
            .join("ui_atlas_manifest.json"),
    ];
    for cand in disk_candidates {
        if cand.is_file() {
            return Some(("dist_ui_atlas".to_string(), ArchivePayload::DiskFile(cand)));
        }
    }
    for key in [
        "ui_atlas_manifest.json",
        "surfboard/ui_atlas_manifest.json",
        "extracted_ui_kit/ui_atlas_manifest.json",
    ] {
        if let Some(item) = file_by_lower.get(key) {
            return Some((item.source_layer.clone(), source_to_payload(&item.content)));
        }
    }
    None
}

fn collect_extracted_audio_kit(
    src_files: &[ResolvedSourceFile],
    dist_dir: &Path,
    planned: &mut BTreeMap<String, PlannedArchiveFile>,
) -> ChuniResult<usize> {
    let mut candidates: BTreeMap<String, PlannedArchiveFile> = BTreeMap::new();

    for item in src_files {
        let lower = item.rel_path.to_ascii_lowercase();
        if lower.starts_with("extracted_audio_kit/") {
            candidates.insert(lower, resolved_to_planned(item));
        }
    }

    let dist_audio_kit = dist_dir.join("extracted_audio_kit");
    if dist_audio_kit.is_dir() {
        for entry in WalkDir::new(&dist_audio_kit).follow_links(false) {
            let entry = entry.map_err(|e| ChuniError::Io(e.to_string()))?;
            if !entry.file_type().is_file() {
                continue;
            }
            let rel = entry
                .path()
                .strip_prefix(&dist_audio_kit)
                .map_err(|e| ChuniError::Io(e.to_string()))?;
            let safe = validate_safe_rel_path(&rel.to_string_lossy())?;
            if is_forbidden_binary_path(&safe) || is_reserved_pack_path(&safe) {
                continue;
            }
            let archive_rel = format!("extracted_audio_kit/{safe}");
            candidates.insert(
                archive_rel.to_ascii_lowercase(),
                PlannedArchiveFile {
                    rel_path: archive_rel,
                    source_layer: "dist_audio_kit".to_string(),
                    payload: ArchivePayload::DiskFile(entry.path().to_path_buf()),
                },
            );
        }
    }

    // Collect stems that already have `.ogg` files so we skip redundant bulky `.wav` files.
    let mut ogg_stems: HashSet<String> = HashSet::new();
    for lower in candidates.keys() {
        if lower.ends_with(".ogg") || lower.ends_with(".oga") {
            if let Some(stem) = Path::new(lower)
                .file_stem()
                .and_then(|s| s.to_str())
            {
                ogg_stems.insert(stem.to_ascii_lowercase());
            }
        }
    }

    let mut count = 0usize;
    for (lower, entry) in candidates {
        if lower.ends_with(".wav") {
            let stem = Path::new(&lower)
                .file_stem()
                .and_then(|s| s.to_str())
                .unwrap_or("");
            if ogg_stems.contains(stem) {
                continue;
            }
        }
        insert_planned(planned, entry);
        count += 1;
    }

    Ok(count)
}

fn parse_song_list(path: &Path) -> ChuniResult<CuratedSelection> {
    if !path.is_file() {
        return Err(ChuniError::NotFound(format!(
            "song list JSON does not exist: {}",
            path.display()
        )));
    }
    let raw = fs::read_to_string(path)?;
    let trimmed = raw.trim_start_matches('\u{feff}');
    let val: serde_json::Value = serde_json::from_str(trimmed).map_err(|e| {
        ChuniError::Parse(format!("failed to parse song list {}: {e}", path.display()))
    })?;

    let mut sel = CuratedSelection::default();

    if let Some(arr) = val.as_array() {
        for item in arr {
            if let Some(id) = item.as_i64() {
                sel.music_ids.insert(id as i32);
            } else if let Some(obj) = item.as_object() {
                extract_song_ids_from_obj(obj, &mut sel);
            }
        }
    } else if let Some(obj) = val.as_object() {
        if let Some(songs) = obj.get("songs").and_then(|v| v.as_array()) {
            for item in songs {
                if let Some(id) = item.as_i64() {
                    sel.music_ids.insert(id as i32);
                } else if let Some(sobj) = item.as_object() {
                    extract_song_ids_from_obj(sobj, &mut sel);
                }
            }
        }
        if let Some(ids) = obj.get("music_ids").and_then(|v| v.as_array()) {
            for id in ids.iter().filter_map(|v| v.as_i64()) {
                sel.music_ids.insert(id as i32);
            }
        }
        if let Some(cos_obj) = obj
            .get("curated_cosmetics")
            .or_else(|| obj.get("cosmetics"))
            .and_then(|v| v.as_object())
        {
            sel.cosmetics = Some(parse_curated_cosmetics(cos_obj));
        }
    }

    if sel.music_ids.is_empty() {
        return Err(ChuniError::Parse(format!(
            "song list {} contained zero song IDs",
            path.display()
        )));
    }

    Ok(sel)
}

fn extract_song_ids_from_obj(
    obj: &serde_json::Map<String, serde_json::Value>,
    sel: &mut CuratedSelection,
) {
    if let Some(mid) = obj
        .get("music_id")
        .or_else(|| obj.get("id"))
        .and_then(|v| v.as_i64())
    {
        sel.music_ids.insert(mid as i32);
    }
    if let Some(cid) = obj.get("cue_id").and_then(|v| v.as_i64()) {
        sel.explicit_cue_ids.insert(cid as i32);
    }
}

fn parse_curated_cosmetics(
    obj: &serde_json::Map<String, serde_json::Value>,
) -> CuratedCosmeticsFilter {
    let mut filter = CuratedCosmeticsFilter::default();

    if let Some(arr) = obj.get("frames").and_then(|v| v.as_array()) {
        for item in arr {
            collect_cosmetic_dir(item, "frame", &["image_rel_path"], &mut filter.frame_dirs);
        }
    }
    if let Some(arr) = obj.get("nameplates").and_then(|v| v.as_array()) {
        for item in arr {
            collect_cosmetic_dir(
                item,
                "nameplate",
                &["image_rel_path"],
                &mut filter.nameplate_dirs,
            );
        }
    }
    if let Some(arr) = obj
        .get("character_portraits")
        .or_else(|| obj.get("characters"))
        .and_then(|v| v.as_array())
    {
        for item in arr {
            collect_cosmetic_dir(item, "chara", &[], &mut filter.chara_dirs);
            if let Some(m) = item.as_object() {
                if let Some(dds_dir) = m.get("dds_dir").and_then(|v| v.as_str()) {
                    let norm = normalize_rel_path(dds_dir)
                        .trim_end_matches('/')
                        .to_ascii_lowercase();
                    if !norm.is_empty() {
                        filter.dds_image_dirs.insert(norm);
                    }
                }
                for key in ["dds0_rel_path", "dds1_rel_path", "dds2_rel_path"] {
                    if let Some(p) = m.get(key).and_then(|v| v.as_str()) {
                        let parent = parent_dir_lower(&normalize_rel_path(p).to_ascii_lowercase());
                        if !parent.is_empty() {
                            filter.dds_image_dirs.insert(parent);
                        }
                    }
                }
            }
        }
    }
    if let Some(arr) = obj.get("avatar_accessories").and_then(|v| v.as_array()) {
        for item in arr {
            collect_cosmetic_dir(
                item,
                "avataraccessory",
                &["icon_rel_path", "texture_rel_path"],
                &mut filter.avatar_dirs,
            );
        }
    }
    if let Some(arr) = obj.get("stages").and_then(|v| v.as_array()) {
        for item in arr {
            collect_cosmetic_dir(item, "stage", &["image_rel_path"], &mut filter.stage_dirs);
        }
    }

    filter
}

fn collect_cosmetic_dir(
    item: &serde_json::Value,
    root_prefix_lower: &str,
    rel_path_keys: &[&str],
    out: &mut HashSet<String>,
) {
    if let Some(s) = item.as_str() {
        let norm = normalize_rel_path(s).trim_end_matches('/').to_ascii_lowercase();
        if !norm.is_empty() {
            if norm.contains('/') {
                out.insert(norm);
            } else {
                out.insert(format!("{root_prefix_lower}/{norm}"));
            }
        }
        return;
    }
    let Some(m) = item.as_object() else {
        return;
    };
    if let Some(dn) = m.get("data_name").and_then(|v| v.as_str()) {
        let trimmed = dn.trim().to_ascii_lowercase();
        if !trimmed.is_empty() {
            out.insert(format!("{root_prefix_lower}/{trimmed}"));
        }
    }
    for key in rel_path_keys {
        if let Some(p) = m.get(*key).and_then(|v| v.as_str()) {
            let parent = parent_dir_lower(&normalize_rel_path(p).to_ascii_lowercase());
            if !parent.is_empty() {
                out.insert(parent);
            }
        }
    }
}

fn dir_matches_set(dir_lower: &str, allowed_dirs: &HashSet<String>) -> bool {
    if allowed_dirs.contains(dir_lower) {
        return true;
    }
    // Also allow nested subdirectories inside an allowed cosmetic directory.
    allowed_dirs
        .iter()
        .any(|d| dir_lower.starts_with(&format!("{d}/")))
}

fn parse_music_xml_for_pack(xml: &str, rel_path: &str) -> Option<ParsedMusicRef> {
    let mut reader = Reader::from_str(xml.trim_start_matches('\u{feff}'));
    reader.config_mut().trim_text(true);

    let mut stack: Vec<String> = Vec::new();
    let mut music_id: Option<i32> = None;
    let mut fallback_id: Option<i32> = None;
    let mut cue_id: Option<i32> = None;
    let mut title = String::new();
    let mut disabled = false;
    let mut buf = Vec::new();

    loop {
        match reader.read_event_into(&mut buf) {
            Ok(Event::Start(e)) => {
                stack.push(String::from_utf8_lossy(e.name().as_ref()).to_string());
            }
            Ok(Event::End(_)) => {
                stack.pop();
            }
            Ok(Event::Text(e)) => {
                if let Ok(raw) = e.unescape() {
                    let text = raw.trim();
                    if !text.is_empty() {
                        let joined = stack.join("/");
                        match joined.as_str() {
                            "MusicData/dataName" => {
                                let digits: String =
                                    text.chars().filter(|c| c.is_ascii_digit()).collect();
                                if let Ok(id) = digits.parse::<i32>() {
                                    fallback_id = Some(id);
                                }
                            }
                            "MusicData/name/id" => {
                                if let Ok(id) = text.parse::<i32>() {
                                    music_id = Some(id);
                                }
                            }
                            "MusicData/name/str" => title = text.to_string(),
                            "MusicData/cueFileName/id" => {
                                if let Ok(id) = text.parse::<i32>() {
                                    cue_id = Some(id);
                                }
                            }
                            "MusicData/disableFlag" => {
                                disabled = text.eq_ignore_ascii_case("true");
                            }
                            _ => {}
                        }
                    }
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => return None,
            _ => {}
        }
        buf.clear();
    }

    let id = music_id.or(fallback_id)?;
    let eff_cue = cue_id.filter(|&c| c >= 0).unwrap_or(id);
    let dir_lower = parent_dir_lower(&rel_path.to_ascii_lowercase());

    Some(ParsedMusicRef {
        music_id: id,
        cue_id: eff_cue,
        title,
        disabled,
        dir_lower,
    })
}

fn parse_cue_file_xml_for_pack(xml: &str, rel_path: &str) -> Option<ParsedCueRef> {
    let mut reader = Reader::from_str(xml.trim_start_matches('\u{feff}'));
    reader.config_mut().trim_text(true);

    let mut stack: Vec<String> = Vec::new();
    let mut cue_id: Option<i32> = None;
    let mut fallback_id: Option<i32> = None;
    let mut cue_name = String::new();
    let mut acb_path = String::new();
    let mut awb_path = String::new();
    let mut buf = Vec::new();

    loop {
        match reader.read_event_into(&mut buf) {
            Ok(Event::Start(e)) => {
                stack.push(String::from_utf8_lossy(e.name().as_ref()).to_string());
            }
            Ok(Event::End(_)) => {
                stack.pop();
            }
            Ok(Event::Text(e)) => {
                if let Ok(raw) = e.unescape() {
                    let text = raw.trim();
                    if !text.is_empty() {
                        let joined = stack.join("/");
                        match joined.as_str() {
                            "CueFileData/dataName" => {
                                let digits: String =
                                    text.chars().filter(|c| c.is_ascii_digit()).collect();
                                if let Ok(id) = digits.parse::<i32>() {
                                    fallback_id = Some(id);
                                }
                            }
                            "CueFileData/name/id" => {
                                if let Ok(id) = text.parse::<i32>() {
                                    cue_id = Some(id);
                                }
                            }
                            "CueFileData/name/str" => cue_name = text.to_string(),
                            "CueFileData/acbFile/path" => acb_path = text.to_string(),
                            "CueFileData/awbFile/path" => awb_path = text.to_string(),
                            _ => {}
                        }
                    }
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => return None,
            _ => {}
        }
        buf.clear();
    }

    let id = cue_id.or(fallback_id)?;
    let dir_canonical = Path::new(rel_path)
        .parent()
        .map(|p| normalize_rel_path(&p.to_string_lossy()))
        .unwrap_or_default();
    let dir_lower = dir_canonical.to_ascii_lowercase();

    let stem_from_file = |f: &str| -> Option<String> {
        let base = f.rsplit('/').next().unwrap_or(f).trim();
        if base.is_empty() {
            return None;
        }
        Some(
            base.rsplit_once('.')
                .map(|(s, _)| s)
                .unwrap_or(base)
                .to_string(),
        )
    };

    let audio_stem = stem_from_file(&awb_path)
        .or_else(|| stem_from_file(&acb_path))
        .or_else(|| {
            if cue_name.trim().is_empty() {
                None
            } else {
                Some(cue_name.trim().to_string())
            }
        })
        .unwrap_or_else(|| format!("music{id:04}"));

    Some(ParsedCueRef {
        cue_id: id,
        dir_canonical,
        dir_lower,
        xml_rel_path: rel_path.to_string(),
        audio_stem,
    })
}

fn is_raw_cri_audio_path(rel_path: &str) -> bool {
    let lower = rel_path.to_ascii_lowercase();
    lower.ends_with(".awb") || lower.ends_with(".acb")
}

fn is_cue_audio_source_path(rel_path: &str) -> bool {
    let lower = rel_path.to_ascii_lowercase();
    lower.ends_with(".ogg")
        || lower.ends_with(".oga")
        || lower.ends_with(".flac")
        || lower.ends_with(".mp3")
        || lower.ends_with(".wav")
        || lower.ends_with(".awb")
        || lower.ends_with(".acb")
}

fn parent_dir_lower(lower_rel: &str) -> String {
    match lower_rel.rsplit_once('/') {
        Some((dir, _)) => dir.to_string(),
        None => String::new(),
    }
}

fn source_to_payload(content: &SourceContent) -> ArchivePayload {
    match content {
        SourceContent::DiskPath(p) => ArchivePayload::DiskFile(p.clone()),
        SourceContent::ZipEntry {
            zip_path,
            entry_name,
        } => ArchivePayload::ZipEntry {
            zip_path: zip_path.clone(),
            entry_name: entry_name.clone(),
        },
    }
}

fn resolved_to_planned(item: &ResolvedSourceFile) -> PlannedArchiveFile {
    PlannedArchiveFile {
        rel_path: item.rel_path.clone(),
        source_layer: item.source_layer.clone(),
        payload: source_to_payload(&item.content),
    }
}

fn insert_resolved(
    planned: &mut BTreeMap<String, PlannedArchiveFile>,
    item: &ResolvedSourceFile,
) {
    insert_planned(planned, resolved_to_planned(item));
}

fn insert_planned(
    planned: &mut BTreeMap<String, PlannedArchiveFile>,
    item: PlannedArchiveFile,
) {
    let norm_key = item.rel_path.to_ascii_lowercase();
    planned.insert(norm_key, item);
}

fn write_payload_streaming<W: Write + std::io::Seek>(
    writer: &mut ZipWriter<W>,
    payload: &ArchivePayload,
    zip_cache: &mut HashMap<PathBuf, ZipArchive<File>>,
) -> ChuniResult<(String, u64)> {
    let mut hasher = Sha256::new();
    let mut total = 0u64;
    let mut buf = [0u8; 64 * 1024];

    match payload {
        ArchivePayload::DiskFile(path) => {
            let mut f = File::open(path)?;
            loop {
                let n = f.read(&mut buf)?;
                if n == 0 {
                    break;
                }
                hasher.update(&buf[..n]);
                writer.write_all(&buf[..n])?;
                total += n as u64;
            }
        }
        ArchivePayload::ZipEntry {
            zip_path,
            entry_name,
        } => {
            if !zip_cache.contains_key(zip_path) {
                let z = ZipArchive::new(File::open(zip_path)?)
                    .map_err(|e| ChuniError::Parse(format!("failed to open source zip: {e}")))?;
                zip_cache.insert(zip_path.clone(), z);
            }
            let archive = zip_cache.get_mut(zip_path).unwrap();
            let mut entry = archive
                .by_name(entry_name)
                .map_err(|e| ChuniError::NotFound(format!("zip entry {entry_name}: {e}")))?;
            loop {
                let n = entry.read(&mut buf)?;
                if n == 0 {
                    break;
                }
                hasher.update(&buf[..n]);
                writer.write_all(&buf[..n])?;
                total += n as u64;
            }
        }
    }

    Ok((hex::encode(hasher.finalize()), total))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::verify_pack;
    use chuni_types::VfsMountConfig;
    use hound::{SampleFormat, WavSpec, WavWriter};
    use std::f64::consts::TAU;
    use tempfile::tempdir;
    use zip::CompressionMethod;

    fn write_file(root: &Path, rel: &str, bytes: &[u8]) {
        let p = root.join(rel);
        if let Some(parent) = p.parent() {
            fs::create_dir_all(parent).unwrap();
        }
        fs::write(p, bytes).unwrap();
    }

    fn write_test_wav(path: &Path, seconds: f64) {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).unwrap();
        }
        let spec = WavSpec {
            channels: 2,
            sample_rate: 48_000,
            bits_per_sample: 16,
            sample_format: SampleFormat::Int,
        };
        let mut writer = WavWriter::create(path, spec).unwrap();
        let total_frames = (48_000.0 * seconds) as usize;
        for i in 0..total_frames {
            let t = i as f64 / 48_000.0;
            let sample = ((TAU * 440.0 * t).sin() * 0.4 * 32767.0).round() as i16;
            writer.write_sample(sample).unwrap();
            writer.write_sample(sample).unwrap();
        }
        writer.finalize().unwrap();
    }

    fn make_music_xml(id: i32, title: &str, disabled: bool) -> String {
        format!(
            r#"<?xml version="1.0" encoding="utf-8"?>
<MusicData>
  <dataName>music{id:04}</dataName>
  <releaseTagName><id>1</id><str>v2 2.50.00</str><data /></releaseTagName>
  <disableFlag>{disabled}</disableFlag>
  <name><id>{id}</id><str>{title}</str><data /></name>
  <sortName>{title}</sortName>
  <artistName><id>{id}</id><str>TestArtist</str><data /></artistName>
  <genreNames><list><StringID><id>5</id><str>ORIGINAL</str><data /></StringID></list></genreNames>
  <jaketFile><path>CHU_UI_Jacket_{id:04}.dds</path></jaketFile>
  <cueFileName><id>{id}</id><str>music{id:04}</str><data /></cueFileName>
  <stageName><id>0</id><str>WORLD'S END</str><data /></stageName>
  <fumens>
    <MusicFumenData>
      <type><id>3</id><str>Master</str><data>MASTER</data></type>
      <enable>true</enable>
      <file><path>{id:04}_03.c2s</path></file>
      <level>14</level><levelDecimal>80</levelDecimal>
      <notesDesigner>Tester</notesDesigner>
    </MusicFumenData>
  </fumens>
</MusicData>"#
        )
    }

    fn make_cue_xml(id: i32) -> String {
        format!(
            r#"<?xml version="1.0" encoding="utf-8"?>
<CueFileData>
  <dataName>cueFile{id:06}</dataName>
  <name><id>{id}</id><str>music{id:04}</str><data /></name>
  <acbFile><path>music{id:04}.acb</path></acbFile>
  <awbFile><path>music{id:04}.awb</path></awbFile>
</CueFileData>"#
        )
    }

    #[test]
    fn test_mobile_authentic_pack_curated_and_full_with_ogg_verify_and_vfs_mount() {
        let tmp = tempdir().unwrap();
        let game_root = tmp.path().join("mate");
        let dist_dir = tmp.path().join("dist");
        let cache_dir = tmp.path().join("ogg_cache");
        let curated_out = tmp.path().join("ChuniMate-Curated.chupack");
        let full_out = tmp.path().join("ChuniMate-Full.chupack");

        // 1. Version layers (A000 v2.50.00 + bin/option/A001 v2.50.01) + forbidden binaries
        write_file(
            &game_root,
            "data/A000/data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 0\n",
        );
        write_file(
            &game_root,
            "bin/option/A001/data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 1\n",
        );
        write_file(
            &game_root,
            "bin/chusan_trans.txt",
            "L'episode\t插曲\n".as_bytes(),
        );
        write_file(&game_root, "bin/chusanApp.exe", b"MZ_FORBIDDEN");
        write_file(&game_root, "bin/segatools.dll", b"MZ_FORBIDDEN");

        // ReleaseTag
        write_file(
            &game_root,
            "data/A000/releaseTag/releaseTag000001/ReleaseTag.xml",
            br#"<ReleaseTagData><name><id>1</id><str>v2 2.50.00</str></name></ReleaseTagData>"#,
        );

        // 2. Songs (90 enabled, 201 enabled, 999 disabled) + real WAV cues + dummy AWB/ACB
        for (id, title, disabled) in [
            (90, "L'episode", false),
            (201, "Contrapasso", false),
            (999, "DisabledTrack", true),
        ] {
            write_file(
                &game_root,
                &format!("data/A000/music/music{id:04}/Music.xml"),
                make_music_xml(id, title, disabled).as_bytes(),
            );
            write_file(
                &game_root,
                &format!("data/A000/music/music{id:04}/{id:04}_03.c2s"),
                b"VERSION\t1.15.00\nBPM_DEF\t0\t180.000\t180.000\t180.000\n",
            );
            write_file(
                &game_root,
                &format!("data/A000/music/music{id:04}/CHU_UI_Jacket_{id:04}.dds"),
                b"DDS FAKE_JACKET_BYTES",
            );
            write_file(
                &game_root,
                &format!("data/A000/cueFile/cueFile{id:06}/CueFile.xml"),
                make_cue_xml(id).as_bytes(),
            );
            write_test_wav(
                &game_root.join(format!("data/A000/cueFile/cueFile{id:06}/music{id:04}.wav")),
                1.2,
            );
            // Dummy raw AWB/ACB to verify skip_raw_awb omits them when OGG succeeds
            write_file(
                &game_root,
                &format!("data/A000/cueFile/cueFile{id:06}/music{id:04}.awb"),
                b"AFS2_DUMMY_RAW_AWB_BYTES",
            );
            write_file(
                &game_root,
                &format!("data/A000/cueFile/cueFile{id:06}/music{id:04}.acb"),
                b"@UTF_DUMMY_RAW_ACB_BYTES",
            );
        }

        // 3. Surfboard UI atlases + SRD/H + DDS + UVC
        write_file(
            &game_root,
            "data/surfboard/texture/CHU_UI_Common_00.dds",
            b"DDS FAKE_UI_ATLAS",
        );
        write_file(
            &game_root,
            "data/surfboard/play/play_scene.srd",
            b"SRD_FAKE_BINARY",
        );
        write_file(
            &game_root,
            "data/surfboard/play/play_scene.h",
            b"#define SCENE_PLAY 1\n",
        );
        write_file(&game_root, "data/dds/ntt_note.dds", b"DDS FAKE_NOTE");
        write_file(&game_root, "data/uvc/ntt_note.uvc", b"UVC_FAKE_DATA");

        // 4. Cosmetics (frame, 2 nameplates, chara+ddsImage, avatarAccessory, stage with .afb)
        write_file(
            &game_root,
            "data/A000/frame/frame00000001/Frame.xml",
            br#"<FrameData><dataName>frame00000001</dataName><name><id>1</id><str>NEW</str></name><image><path>CHU_UI_Frame_00000001.dds</path></image></FrameData>"#,
        );
        write_file(
            &game_root,
            "data/A000/frame/frame00000001/CHU_UI_Frame_00000001.dds",
            b"DDS FRAME1",
        );
        write_file(
            &game_root,
            "data/A000/namePlate/namePlate00000001/NamePlate.xml",
            br#"<NamePlateData><dataName>namePlate00000001</dataName><name><id>1</id><str>Normal</str></name><image><path>CHU_UI_NamePlate_00000001.dds</path></image></NamePlateData>"#,
        );
        write_file(
            &game_root,
            "data/A000/namePlate/namePlate00000001/CHU_UI_NamePlate_00000001.dds",
            b"DDS NP1",
        );
        write_file(
            &game_root,
            "data/A000/namePlate/namePlate00000099/NamePlate.xml",
            br#"<NamePlateData><dataName>namePlate00000099</dataName><name><id>99</id><str>ExtraNP</str></name><image><path>CHU_UI_NamePlate_00000099.dds</path></image></NamePlateData>"#,
        );
        write_file(
            &game_root,
            "data/A000/namePlate/namePlate00000099/CHU_UI_NamePlate_00000099.dds",
            b"DDS NP99",
        );
        write_file(
            &game_root,
            "data/A000/chara/chara000000/Chara.xml",
            br#"<CharaData><dataName>chara000000</dataName><name><id>0</id><str>Penguin</str></name><defaultImages><id>0</id><str>Penguin</str></defaultImages></CharaData>"#,
        );
        write_file(
            &game_root,
            "data/A000/ddsImage/ddsImage000000/DDSImage.xml",
            br#"<DDSImageData><dataName>ddsImage000000</dataName><name><id>0</id><str>Penguin</str></name><ddsFile0><path>CHU_UI_Character_0000_00_00.dds</path></ddsFile0></DDSImageData>"#,
        );
        write_file(
            &game_root,
            "data/A000/ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds",
            b"DDS CHARA0",
        );
        write_file(
            &game_root,
            "data/A000/avatarAccessory/avatarAccessory01100001/AvatarAccessory.xml",
            br#"<AvatarAccessoryData><dataName>avatarAccessory01100001</dataName><name><id>1100001</id><str>NormalWear</str></name><category>1</category><image><path>CHU_UI_Avatar_Icon_01100001.dds</path></image><texture><path>CHU_UI_Avatar_Tex_01100001.dds</path></texture></AvatarAccessoryData>"#,
        );
        write_file(
            &game_root,
            "data/A000/avatarAccessory/avatarAccessory01100001/CHU_UI_Avatar_Icon_01100001.dds",
            b"DDS AVATAR_ICON",
        );
        write_file(
            &game_root,
            "data/A000/avatarAccessory/avatarAccessory01100001/CHU_UI_Avatar_Tex_01100001.dds",
            b"DDS AVATAR_TEX",
        );
        write_file(
            &game_root,
            "data/A000/stage/stage000000/Stage.xml",
            br#"<StageData><dataName>stage000000</dataName><name><id>0</id><str>WORLD'S END</str></name><image><path>CHU_UI_Stage_00000.dds</path></image><baseFile><path>st_00000.afb</path></baseFile></StageData>"#,
        );
        write_file(
            &game_root,
            "data/A000/stage/stage000000/CHU_UI_Stage_00000.dds",
            b"DDS STAGE0",
        );
        write_file(
            &game_root,
            "data/A000/stage/stage000000/st_00000.afb",
            b"AFB_BULKY_3D_MESH_OMITTED",
        );

        // 5. Synthetic dist_dir (`ui_atlas_manifest.json`, `extracted_ui_kit/`, `extracted_audio_kit/`)
        write_file(
            &dist_dir,
            "ui_atlas_manifest.json",
            br#"{"scenes":[{"name":"play_scene","srd_rel_path":"surfboard/play/play_scene.srd","texture_count":1,"crop_count":4,"layer_count":2}]}"#,
        );
        write_file(
            &dist_dir,
            "extracted_ui_kit/arcade_gfx_manifest.json",
            br#"{"sprites":[{"name":"tap_note","path":"notes/tap.png"}]}"#,
        );
        write_file(
            &dist_dir,
            "extracted_ui_kit/notes/tap.png",
            b"\x89PNG\r\n\x1a\nFAKE_PNG_DATA",
        );
        write_file(
            &dist_dir,
            "extracted_audio_kit/audio_kit_manifest.json",
            br#"{"semantic_slots_total":1,"slots":[{"slot":"bgm_title","ogg_rel_path":"ogg/bgm_title.ogg"}]}"#,
        );
        write_file(
            &dist_dir,
            "extracted_audio_kit/chu_h_941_index.json",
            br#"{"total":941}"#,
        );
        // Generate a real OGG for extracted_audio_kit if ffmpeg is available, else fallback placeholder
        let audio_kit_wav = dist_dir.join("extracted_audio_kit/wav/bgm_title.wav");
        let audio_kit_ogg = dist_dir.join("extracted_audio_kit/ogg/bgm_title.ogg");
        write_test_wav(&audio_kit_wav, 0.5);
        let pipeline = AudioPipeline::default();
        let has_ffmpeg = pipeline.config().resolved_ffmpeg_path().is_some();
        if has_ffmpeg {
            pipeline
                .transcode_wav_to_ogg(&audio_kit_wav, &audio_kit_ogg, 192)
                .expect("ffmpeg should encode test wav to ogg");
        } else {
            write_file(&dist_dir, "extracted_audio_kit/ogg/bgm_title.ogg", b"OggS_TEST");
        }

        // 6. Curated song list JSON (song 90 only + curated cosmetics excluding namePlate00000099)
        let song_list_path = tmp.path().join("curated.json");
        fs::write(
            &song_list_path,
            r#"{
              "songs": [{ "music_id": 90, "cue_id": 90 }],
              "curated_cosmetics": {
                "frames": [{ "id": 1, "data_name": "frame00000001" }],
                "nameplates": [{ "id": 1, "data_name": "namePlate00000001" }],
                "character_portraits": [{ "id": 0, "data_name": "chara000000", "dds_dir": "ddsImage/ddsImage000000" }],
                "avatar_accessories": [{ "id": 1100001, "data_name": "avatarAccessory01100001" }],
                "stages": [{ "id": 0, "data_name": "stage000000" }]
              }
            }"#,
        )
        .unwrap();

        let cfg = MobilePackConfig {
            game_root: game_root.clone(),
            out_archive: curated_out.clone(),
            song_list_path: Some(song_list_path),
            dist_dir: Some(dist_dir.clone()),
            ogg_bitrate_kbps: 192,
            jobs: Some(2),
            include_preview: has_ffmpeg,
            audio_cache_dir: Some(cache_dir.clone()),
            skip_raw_awb: true,
            include_authentic_kit: true,
            transcode_ogg: has_ffmpeg,
            audio_decoder_config: None,
            progress_json_path: Some(tmp.path().join("mobile_prog.json")),
        };

        let report = build_mobile_authentic_pack(&cfg).expect("mobile pack build should succeed");
        assert!(report.mobile_authentic);
        assert_eq!(report.effective_version.as_semver_string(), "2.50.01");
        assert_eq!(report.asset_counts.songs, 1);
        assert_eq!(report.asset_counts.cue_files, 1);
        assert_eq!(report.asset_counts.frames, 1);
        assert_eq!(report.asset_counts.nameplates, 1);
        assert_eq!(report.asset_counts.characters, 1);
        assert_eq!(report.asset_counts.dds_images, 1);
        assert_eq!(report.asset_counts.avatar_accessories, 1);
        assert_eq!(report.asset_counts.stages, 1);
        assert_eq!(report.asset_counts.surfboard_textures, 1);
        assert_eq!(report.asset_counts.surfboard_srd_files, 1);
        assert_eq!(report.asset_counts.dds_files, 1);
        assert_eq!(report.asset_counts.uvc_files, 1);
        assert_eq!(report.asset_counts.ui_kit_files, 2);
        assert_eq!(report.asset_counts.audio_kit_files, 3); // 2 JSON + 1 OGG (WAV omitted!)

        if has_ffmpeg {
            assert_eq!(report.asset_counts.transcoded_ogg_count, 1);
            assert_eq!(report.asset_counts.cached_ogg_hits, 0);
            assert_eq!(report.asset_counts.preview_ogg_count, 1);
            assert_eq!(report.asset_counts.raw_awb_omitted_count, 2);
        }

        // Verify SHA-256 + LayeredVfs mount via verify_pack
        let vrep = verify_pack(&curated_out).expect("verify_pack should succeed");
        assert!(vrep.ok, "verify errors: {:?}", vrep.errors);
        assert_eq!(vrep.music_count, 1);
        assert!(vrep.forbidden_files.is_empty());

        // Inspect ZIP entries & compression methods directly
        {
            let mut zip = ZipArchive::new(File::open(&curated_out).unwrap()).unwrap();
            let png_entry = zip.by_name("extracted_ui_kit/notes/tap.png").unwrap();
            assert_eq!(png_entry.compression(), CompressionMethod::Stored);
            drop(png_entry);

            let ogg_kit_entry = zip.by_name("extracted_audio_kit/ogg/bgm_title.ogg").unwrap();
            assert_eq!(ogg_kit_entry.compression(), CompressionMethod::Stored);
            drop(ogg_kit_entry);

            let xml_entry = zip.by_name("music/music0090/Music.xml").unwrap();
            assert_eq!(xml_entry.compression(), CompressionMethod::Deflated);
            drop(xml_entry);

            // Redundant WAV, uncurated nameplate, stage .afb, and forbidden binaries MUST be absent
            assert!(zip.by_name("extracted_audio_kit/wav/bgm_title.wav").is_err());
            assert!(zip.by_name("namePlate/namePlate00000099/NamePlate.xml").is_err());
            assert!(zip.by_name("stage/stage000000/st_00000.afb").is_err());
            assert!(zip.by_name("bin/chusanApp.exe").is_err());
            assert!(zip.by_name("chusanApp.exe").is_err());

            if has_ffmpeg {
                let cue_ogg = zip.by_name("cueFile/cueFile000090/music0090.ogg").unwrap();
                assert_eq!(cue_ogg.compression(), CompressionMethod::Stored);
                drop(cue_ogg);
                assert!(zip.by_name("cueFile/cueFile000090/music0090_preview.ogg").is_ok());
                assert!(zip.by_name("cueFile/cueFile000090/music0090.awb").is_err());
                assert!(zip.by_name("cueFile/cueFile000090/music0090.acb").is_err());
            }
        }

        // Mount directly in real LayeredVfs
        let vfs = chuni_vfs::LayeredVfs::mount(VfsMountConfig {
            pack_paths: vec![curated_out.to_string_lossy().to_string()],
            ..Default::default()
        })
        .expect("mobile .chupack must mount cleanly via LayeredVfs");

        let info = vfs.version_info();
        assert_eq!(info.effective_version.as_semver_string(), "2.50.01");
        assert_eq!(info.music_count, 1);
        assert_eq!(info.cue_count, 1);
        assert_eq!(info.frame_count, 1);
        assert_eq!(info.nameplate_count, 1);
        assert_eq!(info.character_count, 1);
        assert_eq!(info.dds_image_count, 1);
        assert_eq!(info.avatar_accessory_count, 1);
        assert_eq!(info.stage_count, 1);
        assert!(info.ui_scene_count >= 1);

        let song90 = vfs.get_music(90).expect("song 90 present");
        assert_eq!(song90.translated_name.as_deref(), Some("插曲"));
        assert!(vfs.get_cue(90).is_some());
        assert!(vfs.exists("ui_atlas_manifest.json"));
        assert!(vfs.exists("surfboard/ui_atlas_manifest.json"));
        assert!(vfs.exists("extracted_ui_kit/arcade_gfx_manifest.json"));
        assert!(vfs.exists("extracted_audio_kit/audio_kit_manifest.json"));
        assert!(vfs.exists("extracted_audio_kit/ogg/bgm_title.ogg"));
        assert!(vfs.exists("dds/ntt_note.dds"));
        assert!(vfs.exists("uvc/ntt_note.uvc"));

        if has_ffmpeg {
            assert!(vfs.exists("cueFile/cueFile000090/music0090.ogg"));
            assert!(vfs.exists("cueFile/cueFile000090/music0090_preview.ogg"));
            let ogg_bytes = vfs.read_bytes("cueFile/cueFile000090/music0090.ogg").unwrap();
            let tmp_check = tmp.path().join("verify_stream.ogg");
            fs::write(&tmp_check, &ogg_bytes).unwrap();
            let ogg_summary =
                validate_ogg_file(&tmp_check).expect("bundled cue ogg must pass symphonia validation");
            assert_eq!(ogg_summary.sample_rate, 48_000);
            assert_eq!(ogg_summary.channels, 2);

            // Re-running with same cache_dir MUST hit persistent OGG cache!
            let report_cached = build_mobile_authentic_pack(&cfg).unwrap();
            assert_eq!(report_cached.asset_counts.cached_ogg_hits, 1);
        }

        // 7. Full-library mode (song_list_path = None): packs BOTH enabled songs (90 & 201),
        //    excludes disabled song 999, and includes ALL cosmetics (both nameplates).
        let full_cfg = MobilePackConfig {
            song_list_path: None,
            out_archive: full_out.clone(),
            ..cfg
        };
        let full_report = build_mobile_authentic_pack(&full_cfg).unwrap();
        assert_eq!(full_report.asset_counts.songs, 2);
        assert_eq!(full_report.asset_counts.nameplates, 2);
        let full_verify = verify_pack(&full_out).unwrap();
        assert!(full_verify.ok, "full verify errors: {:?}", full_verify.errors);
        assert_eq!(full_verify.music_count, 2);
    }

    #[test]
    fn test_parse_real_curated_40_songs_spec_if_present() {
        let spec_path = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../specs/curated_40_songs.json");
        if !spec_path.is_file() {
            return;
        }
        let sel = parse_song_list(&spec_path).expect("curated_40_songs.json must parse");
        assert_eq!(sel.music_ids.len(), 40);
        let cos = sel.cosmetics.expect("curated_cosmetics must be present");
        assert_eq!(cos.frame_dirs.len(), 7);
        assert_eq!(cos.nameplate_dirs.len(), 30);
        assert_eq!(cos.chara_dirs.len(), 30);
        assert_eq!(cos.dds_image_dirs.len(), 30);
        assert_eq!(cos.avatar_dirs.len(), 30);
        assert_eq!(cos.stage_dirs.len(), 15);
    }
}
