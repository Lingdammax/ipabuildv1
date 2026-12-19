//! Authentic mobile `.chupack` builder with parallel 192kbps `.ogg` audio transcoding,
//! SurfRide UI atlases, extracted UI/VFX/audio kits, and curated/full cosmetics.

use crate::manifest::{
    format_data_conf, is_forbidden_binary_path, is_reserved_pack_path, is_version_nonzero,
    max_version, md5_bytes, normalize_rel_path, now_unix_ms, sha256_bytes, sha256_file,
    validate_safe_rel_path, version_tuple, write_progress, BasePackSummary,
    MobilePackAssetCounts, PackFileEntry, PackHeader, PackManifest, PACK_FORMAT_VERSION,
    PACK_HEADER_FILENAME, PACK_MANIFEST_FILENAME,
};
use crate::scanner::{
    is_layer_dir_name, normalize_layer_id, resolve_source_tree, ResolvedSourceFile, SourceContent,
};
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
/// Known yellow DUMMY placeholder stage `.dds` MD5 hash excluded from delta packs.
pub const DUMMY_STAGE_DDS_MD5: &str = "898f43ead6229dd2aecd9637d9c94851";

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

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MobileDeltaConfig {
    /// New option zip, `option/` directory, single `Axxx/` layer, or full game tree.
    pub src_path: PathBuf,
    /// Optional directory to auto-scan for existing `*.chupack` base/delta packs.
    /// When `None` and `base_packs` is empty, falls back to:
    /// `src parent -> tool executable dir -> src_parent/RELEASE/`.
    pub scan_dir: Option<PathBuf>,
    /// Explicit base `.chupack` archives (or unpacked pack dirs). When non-empty and
    /// `scan_dir` is `None`, only these base packs are used.
    pub base_packs: Vec<PathBuf>,
    /// Optional explicit output `.chupack` path. When `None`, auto-named
    /// `ChuniMate-Delta-vX.XX.XX-Axxx-Ayyy.chupack` (or `-Axxx.chupack` for a single layer).
    pub out_archive: Option<PathBuf>,
    /// Optional directory for auto-named output `.chupack` (defaults to resolved `scan_dir`,
    /// else `src_path` parent).
    pub out_dir: Option<PathBuf>,
    /// When `false` (default), excludes starter/40songs subset packs if a full/mobile_authentic
    /// base pack exists in `scan_dir`.
    pub include_all_packs: bool,
    /// When `false` (default), excludes static UI/VFX/audio kits (`extracted_ui_kit/`,
    /// `extracted_audio_kit/`, `surfboard/`, `ui_atlas_manifest.json`, `dds/`, `uvc/`, `data/`,
    /// `ddsFieldWall/`).
    pub include_authentic_kit: bool,
    /// Optional dist dir (only consulted when `include_authentic_kit == true`).
    pub dist_dir: Option<PathBuf>,
    /// Target Ogg Vorbis bitrate in kbps (default: 192).
    pub ogg_bitrate_kbps: u32,
    /// Parallel worker thread count for audio transcoding (`None` or `Some(0)` uses rayon default).
    pub jobs: Option<usize>,
    /// Whether to also transcode & bundle chorus preview `.ogg` clips (`<stem>_preview.ogg`).
    pub include_preview: bool,
    /// Persistent cache directory for transcoded `.ogg` files (default: `E:/ChuniPort/toolchain/tmp/ogg_cache`).
    pub audio_cache_dir: Option<PathBuf>,
    /// When `true` (default), omit raw `.awb`/`.acb` files (only emit 192kbps `.ogg`).
    pub skip_raw_awb: bool,
    /// Whether to transcode cue audio into 192kbps `.ogg` (default: `true`).
    pub transcode_ogg: bool,
    /// Optional explicit path to `audio_decoder.json` config.
    pub audio_decoder_config: Option<PathBuf>,
    /// Optional path for atomic real-time progress JSON.
    pub progress_json_path: Option<PathBuf>,
}

impl Default for MobileDeltaConfig {
    fn default() -> Self {
        Self {
            src_path: PathBuf::new(),
            scan_dir: None,
            base_packs: Vec::new(),
            out_archive: None,
            out_dir: None,
            include_all_packs: false,
            include_authentic_kit: false,
            dist_dir: Some(PathBuf::from(DEFAULT_DIST_DIR)),
            ogg_bitrate_kbps: DEFAULT_OGG_BITRATE_KBPS,
            jobs: None,
            include_preview: false,
            audio_cache_dir: Some(PathBuf::from(DEFAULT_OGG_CACHE_DIR)),
            skip_raw_awb: true,
            transcode_ogg: true,
            audio_decoder_config: None,
            progress_json_path: None,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MobileDeltaReport {
    pub src_path: String,
    pub scan_dir: Option<String>,
    pub base_packs: Vec<BasePackSummary>,
    pub base_pack_paths: Vec<String>,
    pub out_archive_path: Option<String>,
    pub skipped_empty: bool,
    pub previous_version: Option<DataVersion>,
    pub effective_version: DataVersion,
    pub layer_range: Option<String>,
    pub added_files: usize,
    pub updated_files: usize,
    pub unchanged_files: usize,
    pub archived_files: usize,
    pub archive_size_bytes: u64,
    pub audio_skipped_covered_layer: usize,
    pub audio_skipped_source_hash: usize,
    pub audio_skipped_unchanged_ogg: usize,
    pub dummy_stages_skipped: usize,
    pub asset_counts: MobilePackAssetCounts,
    pub warnings: Vec<String>,
}

#[derive(Debug, Clone, Copy)]
struct AudioTranscodeSettings {
    bitrate_kbps: u32,
    include_preview: bool,
    skip_raw_awb: bool,
    transcode_ogg: bool,
    /// When true (delta mode), transcoding failure is a hard error rather than falling back to raw `.awb`/`.acb`.
    strict_no_raw_fallback: bool,
}

#[derive(Debug)]
struct LoadedBasePack {
    path: PathBuf,
    file_name: String,
    manifest: PackManifest,
}

#[derive(Debug, Default)]
struct MergedBaseIndex {
    files_by_lower: HashMap<String, PackFileEntry>,
    covered_layers: HashSet<String>,
    existing_cue_oggs: HashMap<String, PackFileEntry>,
    audio_source_hashes: HashMap<String, String>,
    base_music_ids: HashSet<i32>,
    base_music_dirs: HashSet<String>,
    effective_version: Option<DataVersion>,
    base_summaries: Vec<BasePackSummary>,
    base_paths: Vec<PathBuf>,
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
    /// Pre-staged physical inputs when source files came from a zip archive (avoids reopening zip per worker).
    prestaged_inputs: Option<Vec<PathBuf>>,
    /// Original primary audio source (`.awb` preferred) SHA-256 for `audio_source_hashes` recording.
    primary_source_sha256: Option<String>,
}

#[derive(Debug)]
struct CueTranscodeOutcome {
    cue_id: i32,
    ogg_entry: Option<PlannedArchiveFile>,
    preview_entry: Option<PlannedArchiveFile>,
    fallback_entries: Vec<PlannedArchiveFile>,
    primary_source_sha256: Option<String>,
    cache_hit: bool,
    omitted_raw_count: usize,
    warnings: Vec<String>,
    hard_error: Option<String>,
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
                if is_music_asset_path(&f.rel_path.to_ascii_lowercase()) {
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
            prestaged_inputs: None,
            primary_source_sha256: None,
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

    let audio_settings = AudioTranscodeSettings {
        bitrate_kbps,
        include_preview: config.include_preview,
        skip_raw_awb: config.skip_raw_awb,
        transcode_ogg: config.transcode_ogg,
        strict_no_raw_fallback: false,
    };
    let mut outcomes = run_cue_transcode_jobs(
        &cue_jobs,
        audio_settings,
        config.jobs,
        config.audio_decoder_config.as_deref(),
        config.audio_cache_dir.as_deref(),
        src_tree
            .files
            .iter()
            .any(|f| matches!(f.content, SourceContent::ZipEntry { .. })),
    )?;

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
            requires_base: Some(false),
            audio_codec,
            asset_counts: Some(counts.clone()),
            previous_version: None,
            effective_version: effective_version.clone(),
            base_packs: None,
            layer_versions: src_tree.layer_versions.clone(),
            data_conf_snapshots: src_tree.data_conf_snapshots.clone(),
            audio_source_hashes: None,
            generated_at_ms: now_unix_ms(),
            music_count: counts.songs,
            files: archived_entries.clone(),
        };
        let header = PackHeader::from_manifest(&manifest);
        let header_bytes = header.to_compact_json_bytes()?;
        writer
            .start_file(
                PACK_HEADER_FILENAME,
                zip_options_for_path(PACK_HEADER_FILENAME),
            )
            .map_err(|e| ChuniError::Io(format!("zip start_file pack_header: {e}")))?;
        writer.write_all(&header_bytes)?;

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

/// Build an incremental mobile `.chupack` delta archive against an auto-discovered
/// (or explicit) sorted stack of existing `.chupack` base/delta packs.
///
/// - Auto-discovers `*.chupack` in `scan_dir` (fallback: `src parent -> tool dir -> src_parent/RELEASE/`),
///   excluding `*.tmp`, `src_path`, and `out_archive`.
/// - Smart subset filter: when a full/mobile_authentic pack (`music_count >= 500` or not
///   starter/40songs) exists in `scan_dir`, excludes starter/40songs unless `include_all_packs`.
/// - 3-tier audio incremental diff:
///   (1) layer in `covered_layers` AND base has cue `.ogg` -> skip;
///   (2) primary `.awb` SHA-256 matches base `audio_source_hashes` -> skip;
///   (3) transcode 192kbps `.ogg` (cache-first via `vgmstream` + `ffmpeg` + `symphonia`),
///       include only if missing or `.ogg` SHA-256 differs, recording `.awb` SHA-256 in
///       `audio_source_hashes`.
/// - Strict whitelist filter aligned with `ChuniMate-Authentic-FullLibrary.chupack`: keeps
///   `music/` (including `disableFlag=true`), `cueFile/`, `ddsImage/`, `chara/`, `namePlate/`,
///   `trophy/`, `avatarAccessory/`, `frame/`, `stage/` (excluding `.afb` and DUMMY stage MD5
///   `898f43ead6229dd2aecd9637d9c94851`), `releaseTag/`, `chusan_trans.txt`; excludes `Movie/`,
///   arcade event/map/reward tables, `.acb`/`.awb`, executables, `user_data/`, and static UI/audio
///   kits unless `include_authentic_kit == true`.
/// - Auto-names `ChuniMate-Delta-vX.XX.XX-Axxx-Ayyy.chupack` (single layer -> `-Axxx.chupack`).
/// - Skips writing an empty archive cleanly (`skipped_empty = true`) when 0 files differ.
pub fn build_mobile_delta_pack(config: &MobileDeltaConfig) -> ChuniResult<MobileDeltaReport> {
    let progress = config.progress_json_path.as_deref();
    let res = build_mobile_delta_pack_inner(config);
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

fn build_mobile_delta_pack_inner(config: &MobileDeltaConfig) -> ChuniResult<MobileDeltaReport> {
    if !config.src_path.exists() {
        return Err(ChuniError::NotFound(format!(
            "delta source path does not exist: {}",
            config.src_path.display()
        )));
    }

    let progress = config.progress_json_path.as_deref();
    let bitrate_kbps = if config.ogg_bitrate_kbps == 0 {
        DEFAULT_OGG_BITRATE_KBPS
    } else {
        config.ogg_bitrate_kbps
    };

    write_progress(progress, "scanning_bases", 0, 0, 0, 0, 0, None, None)?;

    // 1. Discover, filter, sort, and merge existing `.chupack` base stack
    let (resolved_scan_dir, base_index, mut warnings) = load_merged_base_index(config)?;

    eprintln!(
        "[auto-delta] Base stack ({} pack(s), effective v{}, {} indexed files, {} covered layers):",
        base_index.base_summaries.len(),
        base_index
            .effective_version
            .as_ref()
            .map(|v| v.as_semver_string())
            .unwrap_or_else(|| "0.0.00".to_string()),
        base_index.files_by_lower.len(),
        base_index.covered_layers.len()
    );
    for bp in &base_index.base_summaries {
        eprintln!(
            "  - {} [{} v{}, {} files]",
            bp.file_name, bp.pack_kind, bp.effective_version, bp.file_count
        );
    }

    // 2. Flatten source option zip / directory in CHUNITHM layer priority order
    write_progress(progress, "scanning_source", 0, 0, 0, 0, 0, None, None)?;
    let src_tree = resolve_source_tree(&config.src_path)?;
    eprintln!(
        "[auto-delta] Resolved source: {} folded files, {} layer data.conf(s)",
        src_tree.files.len(),
        src_tree.layer_versions.len()
    );

    // Index source files by parent dir & lower rel_path; open one shared ZipArchive if zip-backed.
    let mut files_by_dir: HashMap<String, Vec<ResolvedSourceFile>> = HashMap::new();
    let mut cue_xml_files: Vec<ResolvedSourceFile> = Vec::new();
    let mut non_audio_candidates: Vec<ResolvedSourceFile> = Vec::new();

    for item in &src_tree.files {
        let lower = item.rel_path.to_ascii_lowercase();
        if is_forbidden_binary_path(&lower) || is_reserved_pack_path(&lower) {
            continue;
        }
        let dir_lower = parent_dir_lower(&lower);
        files_by_dir.entry(dir_lower).or_default().push(item.clone());

        if lower.starts_with("cuefile/") {
            if lower.ends_with("/cuefile.xml") || lower == "cuefile.xml" {
                cue_xml_files.push(item.clone());
                non_audio_candidates.push(item.clone());
            }
            // Audio payloads (`.awb`/`.acb`/`.ogg`/etc.) are processed exclusively by 3-tier audio diff.
            continue;
        }

        if is_delta_whitelisted_non_audio_path(&lower, config.include_authentic_kit) {
            non_audio_candidates.push(item.clone());
        }
    }

    let mut src_zip = if config.src_path.is_file() {
        Some(
            ZipArchive::new(File::open(&config.src_path)?)
                .map_err(|e| ChuniError::Parse(format!("failed to open src zip: {e}")))?,
        )
    } else {
        None
    };

    // 3. Non-audio semantic SHA-256 diff + DUMMY stage MD5 filter
    write_progress(
        progress,
        "diffing_assets",
        0,
        non_audio_candidates.len(),
        0,
        0,
        0,
        None,
        None,
    )?;

    let mut planned: BTreeMap<String, PlannedArchiveFile> = BTreeMap::new();
    let mut added_files = 0usize;
    let mut updated_files = 0usize;
    let mut unchanged_files = 0usize;
    let mut dummy_stages_skipped = 0usize;

    let mut counts = MobilePackAssetCounts::default();
    let mut added_music_dirs: HashSet<String> = HashSet::new();
    let mut updated_music_dirs: HashSet<String> = HashSet::new();
    let mut delta_cue_dirs: HashSet<String> = HashSet::new();
    let mut delta_frame_dirs: HashSet<String> = HashSet::new();
    let mut delta_nameplate_dirs: HashSet<String> = HashSet::new();
    let mut delta_chara_dirs: HashSet<String> = HashSet::new();
    let mut delta_dds_image_dirs: HashSet<String> = HashSet::new();
    let mut delta_avatar_dirs: HashSet<String> = HashSet::new();
    let mut delta_stage_dirs: HashSet<String> = HashSet::new();
    let mut delta_release_tag_dirs: HashSet<String> = HashSet::new();
    let mut cue_titles: HashMap<i32, String> = HashMap::new();

    for item in &non_audio_candidates {
        let lower = item.rel_path.to_ascii_lowercase();
        let bytes = read_source_bytes_cached(item, src_zip.as_mut())?;

        // Extract cue titles from Music.xml regardless of diff outcome (helpful for preview/logs)
        if lower.starts_with("music/") && (lower.ends_with("/music.xml") || lower == "music.xml") {
            let xml = String::from_utf8_lossy(&bytes);
            if let Some(m) = parse_music_xml_for_pack(&xml, &item.rel_path) {
                cue_titles.entry(m.cue_id).or_insert(m.title);
            }
        }

        // Strict DUMMY stage MD5 filter
        if lower.starts_with("stage/") && md5_bytes(&bytes) == DUMMY_STAGE_DDS_MD5 {
            dummy_stages_skipped += 1;
            continue;
        }

        let sha = sha256_bytes(&bytes);
        let size = bytes.len() as u64;
        if let Some(base_entry) = base_index.files_by_lower.get(&lower) {
            if base_entry.sha256 == sha && base_entry.size == size {
                unchanged_files += 1;
                continue;
            }
            updated_files += 1;
        } else {
            added_files += 1;
        }

        let dir_lower = parent_dir_lower(&lower);
        if lower.starts_with("music/") {
            if let Some(music_dir) = top_two_segments(&lower) {
                let id_opt = parse_trailing_digits(&music_dir);
                let exists_in_base = base_index.base_music_dirs.contains(&music_dir)
                    || id_opt.is_some_and(|id| base_index.base_music_ids.contains(&id));
                if exists_in_base {
                    updated_music_dirs.insert(music_dir);
                } else {
                    added_music_dirs.insert(music_dir);
                }
            }
        } else if lower.starts_with("cuefile/") && lower.ends_with("/cuefile.xml") {
            delta_cue_dirs.insert(dir_lower);
        } else if lower.starts_with("frame/") && lower.ends_with("/frame.xml") {
            delta_frame_dirs.insert(dir_lower);
        } else if lower.starts_with("nameplate/") && lower.ends_with("/nameplate.xml") {
            delta_nameplate_dirs.insert(dir_lower);
        } else if lower.starts_with("chara/") && lower.ends_with("/chara.xml") {
            delta_chara_dirs.insert(dir_lower);
        } else if lower.starts_with("ddsimage/") && lower.ends_with("/ddsimage.xml") {
            delta_dds_image_dirs.insert(dir_lower);
        } else if lower.starts_with("avataraccessory/") && lower.ends_with("/avataraccessory.xml") {
            delta_avatar_dirs.insert(dir_lower);
        } else if lower.starts_with("stage/") && lower.ends_with("/stage.xml") {
            delta_stage_dirs.insert(dir_lower);
        } else if lower.starts_with("releasetag/") && lower.ends_with("/releasetag.xml") {
            delta_release_tag_dirs.insert(dir_lower);
        } else if lower.starts_with("surfboard/") {
            if lower.ends_with(".dds") {
                counts.surfboard_textures += 1;
            } else if lower.ends_with(".srd") {
                counts.surfboard_srd_files += 1;
            }
        } else if lower.starts_with("dds/") && lower.ends_with(".dds") {
            counts.dds_files += 1;
        } else if lower.starts_with("uvc/") && lower.ends_with(".uvc") {
            counts.uvc_files += 1;
        } else if lower.starts_with("extracted_ui_kit/") {
            counts.ui_kit_files += 1;
        } else if lower.starts_with("extracted_audio_kit/") {
            counts.audio_kit_files += 1;
        } else if lower.starts_with("data/acroarts/") && lower.ends_with(".afb") {
            counts.acroarts_afb_files += 1;
        } else if lower.starts_with("data/svo/") && lower.ends_with(".svo") {
            counts.svo_files += 1;
        }

        insert_resolved(&mut planned, item);
    }

    // Optional authentic kit diff from `dist_dir` ONLY when explicitly requested via `--include-authentic-kit`
    if config.include_authentic_kit {
        let dist_dir = config
            .dist_dir
            .clone()
            .unwrap_or_else(|| PathBuf::from(DEFAULT_DIST_DIR));
        let mut kit_candidates: BTreeMap<String, PlannedArchiveFile> = BTreeMap::new();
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
                insert_planned(
                    &mut kit_candidates,
                    PlannedArchiveFile {
                        rel_path: archive_rel,
                        source_layer: "dist_ui_kit".to_string(),
                        payload: ArchivePayload::DiskFile(entry.path().to_path_buf()),
                    },
                );
            }
        }
        let _ = collect_extracted_audio_kit(&[], &dist_dir, &mut kit_candidates)?;
        for (lower, kit_item) in kit_candidates {
            if planned.contains_key(&lower) {
                continue;
            }
            if let ArchivePayload::DiskFile(ref p) = kit_item.payload {
                let (sha, size) = sha256_file(p)?;
                if let Some(base_entry) = base_index.files_by_lower.get(&lower) {
                    if base_entry.sha256 == sha && base_entry.size == size {
                        unchanged_files += 1;
                        continue;
                    }
                    updated_files += 1;
                } else {
                    added_files += 1;
                }
                if lower.starts_with("extracted_ui_kit/") {
                    counts.ui_kit_files += 1;
                } else if lower.starts_with("extracted_audio_kit/") {
                    counts.audio_kit_files += 1;
                }
                planned.insert(lower, kit_item);
            }
        }
    }

    // 4. 3-tier audio incremental diff across all CueFile entries in `src_tree`
    let mut parsed_cues: Vec<(ParsedCueRef, String)> = Vec::new();
    for xml_item in &cue_xml_files {
        let bytes = read_source_bytes_cached(xml_item, src_zip.as_mut())?;
        let xml = String::from_utf8_lossy(&bytes);
        if let Some(parsed) = parse_cue_file_xml_for_pack(&xml, &xml_item.rel_path) {
            parsed_cues.push((parsed, xml_item.source_layer.clone()));
        }
    }
    parsed_cues.sort_by_key(|(c, _)| c.cue_id);

    let cache_root = config
        .audio_cache_dir
        .clone()
        .unwrap_or_else(|| PathBuf::from(DEFAULT_OGG_CACHE_DIR));
    let mut audio_skipped_covered_layer = 0usize;
    let mut audio_skipped_source_hash = 0usize;
    let mut audio_skipped_unchanged_ogg = 0usize;
    let mut delta_cue_jobs: Vec<CueTranscodeJob> = Vec::new();
    let mut delta_staging_dir: Option<PathBuf> = None;

    for (cue, xml_source_layer) in &parsed_cues {
        let mut source_files: Vec<ResolvedSourceFile> = Vec::new();
        if let Some(dir_files) = files_by_dir.get(&cue.dir_lower) {
            for f in dir_files {
                if is_cue_audio_source_path(&f.rel_path) {
                    source_files.push(f.clone());
                }
            }
        }
        if source_files.is_empty() {
            continue;
        }

        let target_ogg_rel = if cue.dir_canonical.is_empty() {
            format!("{}.ogg", cue.audio_stem)
        } else {
            format!("{}/{}.ogg", cue.dir_canonical, cue.audio_stem)
        };
        let target_ogg_lower = target_ogg_rel.to_ascii_lowercase();
        let base_has_ogg = base_index.files_by_lower.contains_key(&target_ogg_lower)
            || base_index.existing_cue_oggs.contains_key(&cue.dir_lower);

        let primary_audio = select_primary_audio_source(&source_files);
        let cue_source_layer = primary_audio
            .map(|f| f.source_layer.as_str())
            .unwrap_or(xml_source_layer.as_str())
            .to_ascii_uppercase();

        // Tier 1: Layer already covered in base stack AND base already has this cue's `.ogg` -> skip!
        if base_has_ogg && base_index.covered_layers.contains(&cue_source_layer) {
            audio_skipped_covered_layer += 1;
            unchanged_files += 1;
            continue;
        }

        // Tier 2: Primary source (`.awb` preferred) SHA-256 already recorded in base `audio_source_hashes` -> skip!
        let primary_sha = if let Some(primary) = primary_audio {
            let bytes = read_source_bytes_cached(primary, src_zip.as_mut())?;
            Some(sha256_bytes(&bytes))
        } else {
            None
        };
        if base_has_ogg {
            if let Some(ref psha) = primary_sha {
                let hash_matched = base_index
                    .audio_source_hashes
                    .get(&target_ogg_lower)
                    .is_some_and(|h| h == psha);
                if hash_matched {
                    audio_skipped_source_hash += 1;
                    unchanged_files += 1;
                    continue;
                }
            }
        }

        // Tier 3: Queue for parallel 192kbps OGG transcode (pre-stage zip entries once sequentially!)
        let mut prestaged: Vec<PathBuf> = Vec::with_capacity(source_files.len());
        let needs_zip_stage = source_files
            .iter()
            .any(|f| matches!(f.content, SourceContent::ZipEntry { .. }));
        if needs_zip_stage {
            if delta_staging_dir.is_none() {
                let sdir = cache_root.join(format!(
                    ".delta_zip_stage_{}_{}",
                    std::process::id(),
                    now_unix_ms()
                ));
                fs::create_dir_all(&sdir)?;
                delta_staging_dir = Some(sdir);
            }
            let cue_stage = delta_staging_dir
                .as_ref()
                .unwrap()
                .join(format!("cue_{:06}", cue.cue_id));
            fs::create_dir_all(&cue_stage)?;
            for f in &source_files {
                match &f.content {
                    SourceContent::DiskPath(p) => prestaged.push(p.clone()),
                    SourceContent::ZipEntry { .. } => {
                        let fname = f.rel_path.rsplit('/').next().unwrap_or("audio.bin");
                        let target = cue_stage.join(fname);
                        let bytes = read_source_bytes_cached(f, src_zip.as_mut())?;
                        fs::write(&target, bytes)?;
                        prestaged.push(target);
                    }
                }
            }
        }

        delta_cue_jobs.push(CueTranscodeJob {
            cue_id: cue.cue_id,
            title: cue_titles
                .get(&cue.cue_id)
                .cloned()
                .unwrap_or_else(|| format!("cue_{:06}", cue.cue_id)),
            dir_canonical: cue.dir_canonical.clone(),
            audio_stem: cue.audio_stem.clone(),
            source_files,
            prestaged_inputs: if needs_zip_stage { Some(prestaged) } else { None },
            primary_source_sha256: primary_sha,
        });
    }

    // Drop shared zip reader before spawning parallel transcoding threads
    drop(src_zip);

    eprintln!(
        "[auto-delta] Audio diff: {} cue(s) to transcode, {} skipped (covered layer), {} skipped (source hash)",
        delta_cue_jobs.len(),
        audio_skipped_covered_layer,
        audio_skipped_source_hash
    );

    write_progress(
        progress,
        "transcoding_audio",
        0,
        delta_cue_jobs.len(),
        added_files,
        updated_files,
        unchanged_files,
        None,
        None,
    )?;

    let audio_settings = AudioTranscodeSettings {
        bitrate_kbps,
        include_preview: config.include_preview,
        skip_raw_awb: config.skip_raw_awb,
        transcode_ogg: config.transcode_ogg,
        strict_no_raw_fallback: config.transcode_ogg && config.skip_raw_awb,
    };

    let transcode_res = run_cue_transcode_jobs(
        &delta_cue_jobs,
        audio_settings,
        config.jobs,
        config.audio_decoder_config.as_deref(),
        config.audio_cache_dir.as_deref(),
        false,
    );

    if let Some(ref sdir) = delta_staging_dir {
        let _ = fs::remove_dir_all(sdir);
    }

    let mut outcomes = transcode_res?;
    outcomes.sort_by_key(|o| o.cue_id);

    let mut audio_source_hashes: BTreeMap<String, String> = BTreeMap::new();
    for outcome in outcomes {
        warnings.extend(outcome.warnings);
        if let Some(err_msg) = outcome.hard_error {
            return Err(ChuniError::Media(err_msg));
        }
        if let Some(ogg) = outcome.ogg_entry {
            let ogg_lower = ogg.rel_path.to_ascii_lowercase();
            let ogg_unchanged = match (&ogg.payload, base_index.files_by_lower.get(&ogg_lower)) {
                (ArchivePayload::DiskFile(path), Some(base_entry)) => {
                    let (sha, size) = sha256_file(path)?;
                    base_entry.sha256 == sha && base_entry.size == size
                }
                _ => false,
            };

            if ogg_unchanged {
                audio_skipped_unchanged_ogg += 1;
                unchanged_files += 1;
                continue;
            }

            if base_index.files_by_lower.contains_key(&ogg_lower) {
                updated_files += 1;
            } else {
                added_files += 1;
            }
            delta_cue_dirs.insert(parent_dir_lower(&ogg_lower));
            counts.transcoded_ogg_count += 1;
            if outcome.cache_hit {
                counts.cached_ogg_hits += 1;
            }
            counts.raw_awb_omitted_count += outcome.omitted_raw_count;
            if let Some(src_sha) = outcome.primary_source_sha256 {
                audio_source_hashes.insert(ogg.rel_path.clone(), src_sha);
            }
            insert_planned(&mut planned, ogg);

            if let Some(prev) = outcome.preview_entry {
                let prev_lower = prev.rel_path.to_ascii_lowercase();
                if base_index.files_by_lower.contains_key(&prev_lower) {
                    updated_files += 1;
                } else {
                    added_files += 1;
                }
                counts.preview_ogg_count += 1;
                insert_planned(&mut planned, prev);
            }
        }
        for fb in outcome.fallback_entries {
            if config.skip_raw_awb && is_raw_cri_audio_path(&fb.rel_path) {
                counts.raw_awb_omitted_count += 1;
                continue;
            }
            let fb_lower = fb.rel_path.to_ascii_lowercase();
            if base_index.files_by_lower.contains_key(&fb_lower) {
                updated_files += 1;
            } else {
                added_files += 1;
            }
            delta_cue_dirs.insert(parent_dir_lower(&fb_lower));
            insert_planned(&mut planned, fb);
        }
    }

    counts.added_songs = added_music_dirs.len();
    counts.updated_songs = updated_music_dirs.len();
    counts.songs = counts.added_songs + counts.updated_songs;
    counts.cue_files = delta_cue_dirs.len();
    counts.frames = delta_frame_dirs.len();
    counts.nameplates = delta_nameplate_dirs.len();
    counts.characters = delta_chara_dirs.len();
    counts.dds_images = delta_dds_image_dirs.len();
    counts.avatar_accessories = delta_avatar_dirs.len();
    counts.stages = delta_stage_dirs.len();
    counts.release_tags = delta_release_tag_dirs.len();

    // 5. Effective version, empty-delta check, layer range & auto-naming
    let mut ver_candidates: Vec<&DataVersion> = Vec::new();
    if let Some(ref bv) = base_index.effective_version {
        ver_candidates.push(bv);
    }
    if let Some(ref sv) = src_tree.effective_version {
        ver_candidates.push(sv);
    }
    for lv in src_tree.layer_versions.values() {
        ver_candidates.push(lv);
    }
    let effective_version = max_version(ver_candidates);

    let data_conf_changed = if is_version_nonzero(&effective_version) {
        let conf_text = format_data_conf(&effective_version);
        let conf_bytes = conf_text.as_bytes();
        let conf_sha = sha256_bytes(conf_bytes);
        let conf_size = conf_bytes.len() as u64;
        !base_index
            .files_by_lower
            .get("data.conf")
            .is_some_and(|e| e.sha256 == conf_sha && e.size == conf_size)
    } else {
        false
    };

    if planned.is_empty() && !data_conf_changed {
        eprintln!(
            "[auto-delta] 0 changed files relative to base stack (v{}). Skipping empty pack.",
            effective_version.as_semver_string()
        );
        write_progress(
            progress,
            "completed",
            0,
            0,
            0,
            0,
            unchanged_files,
            None,
            None,
        )?;
        return Ok(MobileDeltaReport {
            src_path: config.src_path.to_string_lossy().to_string(),
            scan_dir: resolved_scan_dir.map(|p| p.to_string_lossy().to_string()),
            base_packs: base_index.base_summaries,
            base_pack_paths: base_index
                .base_paths
                .iter()
                .map(|p| p.to_string_lossy().to_string())
                .collect(),
            out_archive_path: None,
            skipped_empty: true,
            previous_version: base_index.effective_version,
            effective_version,
            layer_range: None,
            added_files: 0,
            updated_files: 0,
            unchanged_files,
            archived_files: 0,
            archive_size_bytes: 0,
            audio_skipped_covered_layer,
            audio_skipped_source_hash,
            audio_skipped_unchanged_ogg,
            dummy_stages_skipped,
            asset_counts: counts,
            warnings,
        });
    }

    // Determine newly contributed layer IDs (uncovered Axxx layers from source; fallback to contributing Axxx layers)
    let mut uncovered_layers: BTreeSet<String> = BTreeSet::new();
    for lid in src_tree.layer_versions.keys() {
        if is_layer_dir_name(lid) {
            let norm = normalize_layer_id(lid);
            if !base_index.covered_layers.contains(&norm) {
                uncovered_layers.insert(norm);
            }
        }
    }
    for item in planned.values() {
        if is_layer_dir_name(&item.source_layer) {
            let norm = normalize_layer_id(&item.source_layer);
            if !base_index.covered_layers.contains(&norm) {
                uncovered_layers.insert(norm);
            }
        }
    }
    if uncovered_layers.is_empty() {
        for item in planned.values() {
            if is_layer_dir_name(&item.source_layer) {
                uncovered_layers.insert(normalize_layer_id(&item.source_layer));
            }
        }
    }

    let mut sorted_layers: Vec<String> = uncovered_layers.into_iter().collect();
    sorted_layers.sort_by_key(|id| layer_numeric_sort_key(id));
    let layer_range = match sorted_layers.as_slice() {
        [] => None,
        [only] => Some(only.clone()),
        [first, .., last] => Some(format!("{first}-{last}")),
    };

    let mut delta_layer_versions: BTreeMap<String, DataVersion> = BTreeMap::new();
    let mut delta_data_conf_snapshots: BTreeMap<String, String> = BTreeMap::new();
    for lid in &sorted_layers {
        if let Some(v) = src_tree.layer_versions.get(lid) {
            delta_layer_versions.insert(lid.clone(), v.clone());
        } else if is_version_nonzero(&effective_version) {
            delta_layer_versions.insert(lid.clone(), effective_version.clone());
        }
        if let Some(snap) = src_tree.data_conf_snapshots.get(lid) {
            delta_data_conf_snapshots.insert(lid.clone(), snap.clone());
        }
    }

    let out_archive = match &config.out_archive {
        Some(p) if !p.as_os_str().is_empty() => p.clone(),
        _ => {
            let ver_str = effective_version.as_semver_string();
            let auto_name = match &layer_range {
                Some(lr) => format!("ChuniMate-Delta-v{ver_str}-{lr}.chupack"),
                None => format!("ChuniMate-Delta-v{ver_str}.chupack"),
            };
            let out_dir = config
                .out_dir
                .clone()
                .or_else(|| resolved_scan_dir.clone())
                .or_else(|| {
                    config
                        .src_path
                        .parent()
                        .filter(|p| !p.as_os_str().is_empty())
                        .map(Path::to_path_buf)
                })
                .unwrap_or_else(|| PathBuf::from("."));
            out_dir.join(auto_name)
        }
    };

    // 6. Stream ZIP64 Archive Atomically (sorted by rel_path; data.conf + pack_header.json + pack_manifest.json last)
    let mut ordered_files: Vec<PlannedArchiveFile> = planned.into_values().collect();
    ordered_files.sort_by(|a, b| a.rel_path.cmp(&b.rel_path));
    let total_files = ordered_files.len();

    eprintln!(
        "[auto-delta] Writing {} file(s) -> {}",
        total_files,
        out_archive.display()
    );
    write_progress(
        progress,
        "packing",
        0,
        total_files,
        added_files,
        updated_files,
        unchanged_files,
        None,
        None,
    )?;

    let tmp_out = make_archive_temp_path(&out_archive)?;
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
                    added_files,
                    updated_files,
                    unchanged_files,
                    Some(item.rel_path.clone()),
                    None,
                )?;
            }
        }

        // Always include canonical `data.conf` with highest effective version
        if is_version_nonzero(&effective_version) {
            let conf_text = format_data_conf(&effective_version);
            let conf_bytes = conf_text.as_bytes();
            let conf_sha = sha256_bytes(conf_bytes);
            let conf_size = conf_bytes.len() as u64;
            if data_conf_changed {
                if base_index.files_by_lower.contains_key("data.conf") {
                    updated_files += 1;
                } else {
                    added_files += 1;
                }
            }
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
            pack_kind: "mobile_delta".to_string(),
            mobile_authentic: true,
            requires_base: Some(true),
            audio_codec,
            asset_counts: Some(counts.clone()),
            previous_version: base_index.effective_version.clone(),
            effective_version: effective_version.clone(),
            base_packs: Some(base_index.base_summaries.clone()),
            layer_versions: delta_layer_versions,
            data_conf_snapshots: delta_data_conf_snapshots,
            audio_source_hashes: if audio_source_hashes.is_empty() {
                None
            } else {
                Some(audio_source_hashes)
            },
            generated_at_ms: now_unix_ms(),
            music_count: counts.songs,
            files: archived_entries.clone(),
        };

        // Write lightweight `pack_header.json` (<2KB) before `pack_manifest.json`
        let header = PackHeader::from_manifest(&manifest);
        let header_bytes = header.to_compact_json_bytes()?;
        writer
            .start_file(
                PACK_HEADER_FILENAME,
                zip_options_for_path(PACK_HEADER_FILENAME),
            )
            .map_err(|e| ChuniError::Io(format!("zip start_file pack_header: {e}")))?;
        writer.write_all(&header_bytes)?;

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
    if let Err(e) = rename_replace_archive(&tmp_out, &out_archive) {
        let _ = fs::remove_file(&tmp_out);
        return Err(ChuniError::Io(e.to_string()));
    }

    let archive_size_bytes = fs::metadata(&out_archive).map(|m| m.len()).unwrap_or(0);
    write_progress(
        progress,
        "completed",
        total_files,
        total_files,
        added_files,
        updated_files,
        unchanged_files,
        None,
        None,
    )?;

    Ok(MobileDeltaReport {
        src_path: config.src_path.to_string_lossy().to_string(),
        scan_dir: resolved_scan_dir.map(|p| p.to_string_lossy().to_string()),
        base_packs: base_index.base_summaries,
        base_pack_paths: base_index
            .base_paths
            .iter()
            .map(|p| p.to_string_lossy().to_string())
            .collect(),
        out_archive_path: Some(out_archive.to_string_lossy().to_string()),
        skipped_empty: false,
        previous_version: base_index.effective_version,
        effective_version,
        layer_range,
        added_files,
        updated_files,
        unchanged_files,
        archived_files: archived_entries.len(),
        archive_size_bytes,
        audio_skipped_covered_layer,
        audio_skipped_source_hash,
        audio_skipped_unchanged_ogg,
        dummy_stages_skipped,
        asset_counts: counts,
        warnings,
    })
}

fn run_cue_transcode_jobs(
    cue_jobs: &[CueTranscodeJob],
    settings: AudioTranscodeSettings,
    jobs: Option<usize>,
    audio_decoder_config: Option<&Path>,
    audio_cache_dir: Option<&Path>,
    needs_worker_zip_staging: bool,
) -> ChuniResult<Vec<CueTranscodeOutcome>> {
    if cue_jobs.is_empty() {
        return Ok(Vec::new());
    }

    let audio_pipeline = match audio_decoder_config {
        Some(p) => AudioPipeline::from_config_path(Some(p)),
        None => AudioPipeline::default(),
    };
    let cache_root = audio_cache_dir
        .map(Path::to_path_buf)
        .unwrap_or_else(|| PathBuf::from(DEFAULT_OGG_CACHE_DIR));
    let ogg_cache_dir = cache_root.join("ogg");
    let preview_cache_dir = cache_root.join("preview");
    if settings.transcode_ogg {
        fs::create_dir_all(&ogg_cache_dir)?;
        if settings.include_preview {
            fs::create_dir_all(&preview_cache_dir)?;
        }
    }

    let staging_dir = if needs_worker_zip_staging {
        let dir = cache_root.join(format!(".zip_stage_{}_{}", std::process::id(), now_unix_ms()));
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
                    settings,
                    &audio_pipeline,
                    &ogg_cache_dir,
                    &preview_cache_dir,
                    staging_dir.as_deref(),
                )
            })
            .collect()
    };

    let outcomes = if let Some(n) = jobs.filter(|&n| n > 0) {
        let pool = rayon::ThreadPoolBuilder::new()
            .num_threads(n)
            .build()
            .map_err(|e| ChuniError::Internal(format!("failed to build rayon thread pool: {e}")))?;
        pool.install(run_transcode)
    } else {
        run_transcode()
    };

    if let Some(ref stage) = staging_dir {
        let _ = fs::remove_dir_all(stage);
    }

    Ok(outcomes)
}

/// Discover `*.chupack` files in `scan_dir` (or auto-fallback directories), apply smart subset
/// filtering, sort deterministically (Tier 1 full/mobile_authentic -> Tier 2 delta/mobile_delta),
/// and fold into a `MergedBaseIndex`.
pub fn discover_base_chupacks(
    src_path: &Path,
    scan_dir: Option<&Path>,
    out_archive: Option<&Path>,
) -> ChuniResult<(PathBuf, Vec<PathBuf>)> {
    let exclude_paths: Vec<PathBuf> = [Some(src_path), out_archive]
        .into_iter()
        .flatten()
        .map(|p| canonical_or_normalized(p))
        .collect();

    if let Some(explicit_dir) = scan_dir {
        if !explicit_dir.is_dir() {
            return Err(ChuniError::NotFound(format!(
                "scan directory does not exist: {}",
                explicit_dir.display()
            )));
        }
        let found = enumerate_chupacks_in_dir(explicit_dir, &exclude_paths)?;
        return Ok((explicit_dir.to_path_buf(), found));
    }

    let abs_src = canonical_or_normalized(src_path);
    let src_parent = abs_src
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .map(Path::to_path_buf);

    let mut search_dirs: Vec<PathBuf> = Vec::new();
    if let Some(ref sp) = src_parent {
        search_dirs.push(sp.clone());
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(tool_dir) = exe.parent() {
            let td = tool_dir.to_path_buf();
            if !search_dirs.iter().any(|d| same_path_ci(d, &td)) {
                search_dirs.push(td);
            }
        }
    }
    if let Some(ref sp) = src_parent {
        let rel = sp.join("RELEASE");
        if !search_dirs.iter().any(|d| same_path_ci(d, &rel)) {
            search_dirs.push(rel);
        }
    }

    for dir in &search_dirs {
        if dir.is_dir() {
            let found = enumerate_chupacks_in_dir(dir, &exclude_paths)?;
            if !found.is_empty() {
                return Ok((dir.clone(), found));
            }
        }
    }

    let searched_str: Vec<String> = search_dirs
        .iter()
        .map(|d| d.to_string_lossy().to_string())
        .collect();
    Err(ChuniError::NotFound(format!(
        "no base .chupack files found in any candidate directory: [{}]",
        searched_str.join(", ")
    )))
}

fn enumerate_chupacks_in_dir(dir: &Path, exclude_paths: &[PathBuf]) -> ChuniResult<Vec<PathBuf>> {
    let mut out = Vec::new();
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        let Some(fname) = path.file_name().and_then(|s| s.to_str()) else {
            continue;
        };
        let lower = fname.to_ascii_lowercase();
        if !lower.ends_with(".chupack") || lower.ends_with(".tmp") || fname.starts_with('.') {
            continue;
        }
        let norm = canonical_or_normalized(&path);
        if exclude_paths.iter().any(|ex| same_path_ci(ex, &norm)) {
            continue;
        }
        out.push(path);
    }
    out.sort();
    Ok(out)
}

fn load_merged_base_index(
    config: &MobileDeltaConfig,
) -> ChuniResult<(Option<PathBuf>, MergedBaseIndex, Vec<String>)> {
    let mut warnings = Vec::new();
    let mut loaded: Vec<LoadedBasePack> = Vec::new();
    let mut seen_paths: Vec<PathBuf> = Vec::new();
    let mut resolved_scan_dir: Option<PathBuf> = None;

    // Explicit `--base` paths (if provided)
    for bp in &config.base_packs {
        let norm = canonical_or_normalized(bp);
        if seen_paths.iter().any(|p| same_path_ci(p, &norm)) {
            continue;
        }
        let manifest = load_pack_manifest_from_any(bp)?;
        let file_name = bp
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("base.chupack")
            .to_string();
        loaded.push(LoadedBasePack {
            path: bp.clone(),
            file_name,
            manifest,
        });
        seen_paths.push(norm);
    }

    // Auto-scan when no explicit `--base` was provided OR when `--scan-dir` was explicitly provided
    let should_scan = config.base_packs.is_empty() || config.scan_dir.is_some();
    if should_scan {
        let (scan_dir, discovered) = discover_base_chupacks(
            &config.src_path,
            config.scan_dir.as_deref(),
            config.out_archive.as_deref(),
        )?;
        resolved_scan_dir = Some(scan_dir);

        let mut scanned: Vec<LoadedBasePack> = Vec::new();
        for p in discovered {
            let norm = canonical_or_normalized(&p);
            if seen_paths.iter().any(|s| same_path_ci(s, &norm)) {
                continue;
            }
            match load_pack_manifest_from_any(&p) {
                Ok(manifest) => {
                    let file_name = p
                        .file_name()
                        .and_then(|s| s.to_str())
                        .unwrap_or("pack.chupack")
                        .to_string();
                    scanned.push(LoadedBasePack {
                        path: p,
                        file_name,
                        manifest,
                    });
                    seen_paths.push(norm);
                }
                Err(e) => {
                    warnings.push(format!(
                        "skipping unreadable base candidate {}: {e}",
                        p.display()
                    ));
                }
            }
        }

        // Smart subset filter on auto-scanned packs:
        // If a full/mobile_authentic base pack exists (music_count >= 500 or not starter/40songs),
        // exclude starter/40songs subset packs unless `--include-all-packs`.
        if !config.include_all_packs {
            let has_full_base = scanned
                .iter()
                .chain(loaded.iter())
                .any(|c| is_full_base_pack(&c.file_name, &c.manifest));
            if has_full_base {
                scanned.retain(|c| {
                    let keep = is_delta_pack_kind(&c.manifest.pack_kind)
                        || is_full_base_pack(&c.file_name, &c.manifest);
                    if !keep {
                        eprintln!(
                            "[auto-delta] Excluding subset pack {} ({} songs) because full base exists",
                            c.file_name, c.manifest.music_count
                        );
                    }
                    keep
                });
            }
        }

        loaded.extend(scanned);
    }

    if loaded.is_empty() {
        return Err(ChuniError::NotFound(
            "no valid base .chupack manifests found for incremental diff".to_string(),
        ));
    }

    // Deterministic base stack sort:
    // Tier 0: starter/subset -> Tier 1: full/mobile_authentic -> Tier 2: delta/mobile_delta
    loaded.sort_by(|a, b| base_pack_sort_key(a).cmp(&base_pack_sort_key(b)));

    let mut index = MergedBaseIndex::default();
    let mut version_candidates: Vec<DataVersion> = Vec::new();

    for bp in loaded {
        if is_version_nonzero(&bp.manifest.effective_version) {
            version_candidates.push(bp.manifest.effective_version.clone());
        }
        for lid in bp.manifest.layer_versions.keys() {
            index.covered_layers.insert(lid.to_ascii_uppercase());
        }
        if !is_delta_pack_kind(&bp.manifest.pack_kind)
            && bp
                .manifest
                .files
                .values()
                .any(|e| e.source_layer.eq_ignore_ascii_case("A000"))
        {
            index.covered_layers.insert("A000".to_string());
        }
        for (rel, entry) in &bp.manifest.files {
            let lower = normalize_rel_path(rel).to_ascii_lowercase();
            if lower.starts_with("cuefile/")
                && lower.ends_with(".ogg")
                && !lower.ends_with("_preview.ogg")
            {
                index
                    .existing_cue_oggs
                    .insert(parent_dir_lower(&lower), entry.clone());
            }
            if lower.starts_with("music/") && lower.ends_with("/music.xml") {
                if let Some(mdir) = top_two_segments(&lower) {
                    if let Some(id) = parse_trailing_digits(&mdir) {
                        index.base_music_ids.insert(id);
                    }
                    index.base_music_dirs.insert(mdir);
                }
            }
            index.files_by_lower.insert(lower, entry.clone());
        }
        if let Some(ref src_hashes) = bp.manifest.audio_source_hashes {
            for (rel, sha) in src_hashes {
                let lower = normalize_rel_path(rel).to_ascii_lowercase();
                index.audio_source_hashes.insert(lower, sha.clone());
            }
        }
        index.base_summaries.push(BasePackSummary {
            file_name: bp.file_name,
            pack_kind: bp.manifest.pack_kind,
            effective_version: bp.manifest.effective_version.as_semver_string(),
            file_count: bp.manifest.files.len(),
        });
        index.base_paths.push(bp.path);
    }

    if !version_candidates.is_empty() {
        index.effective_version = Some(max_version(version_candidates.iter()));
    }

    Ok((resolved_scan_dir, index, warnings))
}

fn load_pack_manifest_from_any(path: &Path) -> ChuniResult<PackManifest> {
    if !path.exists() {
        return Err(ChuniError::NotFound(format!(
            "base pack path does not exist: {}",
            path.display()
        )));
    }
    if path.is_dir() {
        let mp = path.join(PACK_MANIFEST_FILENAME);
        let raw = fs::read_to_string(&mp).map_err(|e| {
            ChuniError::NotFound(format!("failed to read {}: {e}", mp.display()))
        })?;
        return serde_json::from_str(&raw).map_err(|e| {
            ChuniError::Parse(format!("failed to parse {}: {e}", mp.display()))
        });
    }
    let lower = path.to_string_lossy().to_ascii_lowercase();
    if lower.ends_with(".json") {
        let raw = fs::read_to_string(path)?;
        return serde_json::from_str(&raw).map_err(|e| {
            ChuniError::Parse(format!("failed to parse {}: {e}", path.display()))
        });
    }
    let mut archive = ZipArchive::new(File::open(path)?)
        .map_err(|e| ChuniError::Parse(format!("failed to open {}: {e}", path.display())))?;
    let mut entry = archive.by_name(PACK_MANIFEST_FILENAME).map_err(|e| {
        ChuniError::NotFound(format!(
            "{} missing {} ({e})",
            path.display(),
            PACK_MANIFEST_FILENAME
        ))
    })?;
    let mut buf = Vec::with_capacity(entry.size() as usize);
    entry.read_to_end(&mut buf)?;
    serde_json::from_slice(&buf).map_err(|e| {
        ChuniError::Parse(format!(
            "failed to parse {} in {}: {e}",
            PACK_MANIFEST_FILENAME,
            path.display()
        ))
    })
}

fn is_delta_pack_kind(kind: &str) -> bool {
    let k = kind.to_ascii_lowercase();
    k == "delta" || k == "mobile_delta"
}

fn is_subset_pack_name(file_name: &str) -> bool {
    let lower = file_name.to_ascii_lowercase();
    lower.contains("starter") || lower.contains("40songs") || lower.contains("6songs")
}

fn is_full_base_pack(file_name: &str, manifest: &PackManifest) -> bool {
    let kind = manifest.pack_kind.to_ascii_lowercase();
    let is_base_kind = kind == "full" || kind == "mobile_authentic";
    is_base_kind && (manifest.music_count >= 500 || !is_subset_pack_name(file_name))
}

fn base_pack_sort_key(
    bp: &LoadedBasePack,
) -> (u8, (u32, u32, u32), (u32, u32, u32), usize, u64, String) {
    let kind = bp.manifest.pack_kind.to_ascii_lowercase();
    let tier = if is_delta_pack_kind(&kind) {
        2u8
    } else if kind == "starter" || (bp.manifest.music_count < 500 && is_subset_pack_name(&bp.file_name))
    {
        0u8
    } else {
        1u8
    };
    let eff = version_tuple(&bp.manifest.effective_version);
    let prev = bp
        .manifest
        .previous_version
        .as_ref()
        .map(version_tuple)
        .unwrap_or((0, 0, 0));
    (
        tier,
        eff,
        prev,
        bp.manifest.music_count,
        bp.manifest.generated_at_ms,
        bp.file_name.to_ascii_lowercase(),
    )
}

fn is_music_asset_path(lower: &str) -> bool {
    lower.ends_with("/music.xml")
        || lower == "music.xml"
        || lower.ends_with(".c2s")
        || lower.ends_with(".dds")
        || lower.ends_with(".png")
        || lower.ends_with(".webp")
        || lower.ends_with(".jpg")
        || lower.ends_with(".jpeg")
}

fn is_authentic_kit_path(lower: &str) -> bool {
    lower.starts_with("extracted_ui_kit/")
        || lower.starts_with("extracted_audio_kit/")
        || lower.starts_with("surfboard/")
        || lower == "ui_atlas_manifest.json"
        || lower.starts_with("dds/")
        || lower.starts_with("uvc/")
        || lower.starts_with("data/")
        || lower.starts_with("ddsfieldwall/")
}

fn is_delta_whitelisted_non_audio_path(lower: &str, include_authentic_kit: bool) -> bool {
    if lower == "chusan_trans.txt" {
        return true;
    }
    if lower.starts_with("music/") {
        return is_music_asset_path(lower);
    }
    if lower.starts_with("stage/") {
        return !lower.ends_with(".afb");
    }
    if lower.starts_with("ddsimage/")
        || lower.starts_with("chara/")
        || lower.starts_with("nameplate/")
        || lower.starts_with("trophy/")
        || lower.starts_with("avataraccessory/")
        || lower.starts_with("frame/")
        || lower.starts_with("releasetag/")
    {
        return !is_raw_cri_audio_path(lower);
    }
    if include_authentic_kit && is_authentic_kit_path(lower) {
        return true;
    }
    false
}

fn select_primary_audio_source(files: &[ResolvedSourceFile]) -> Option<&ResolvedSourceFile> {
    files
        .iter()
        .find(|f| f.rel_path.to_ascii_lowercase().ends_with(".awb"))
        .or_else(|| {
            files
                .iter()
                .find(|f| f.rel_path.to_ascii_lowercase().ends_with(".ogg"))
        })
        .or_else(|| {
            files
                .iter()
                .find(|f| f.rel_path.to_ascii_lowercase().ends_with(".wav"))
        })
        .or_else(|| {
            files
                .iter()
                .find(|f| f.rel_path.to_ascii_lowercase().ends_with(".flac"))
        })
        .or_else(|| {
            files
                .iter()
                .find(|f| f.rel_path.to_ascii_lowercase().ends_with(".mp3"))
        })
        .or_else(|| files.first())
}

fn read_source_bytes_cached(
    item: &ResolvedSourceFile,
    src_zip: Option<&mut ZipArchive<File>>,
) -> ChuniResult<Vec<u8>> {
    match &item.content {
        SourceContent::DiskPath(p) => Ok(fs::read(p)?),
        SourceContent::ZipEntry { entry_name, .. } => {
            if let Some(archive) = src_zip {
                let mut entry = archive
                    .by_name(entry_name)
                    .map_err(|e| ChuniError::NotFound(format!("zip entry {entry_name}: {e}")))?;
                let mut buf = Vec::with_capacity(entry.size() as usize);
                entry.read_to_end(&mut buf)?;
                Ok(buf)
            } else {
                item.read_bytes()
            }
        }
    }
}

fn top_two_segments(lower: &str) -> Option<String> {
    let mut it = lower.split('/');
    let a = it.next()?;
    let b = it.next()?;
    if a.is_empty() || b.is_empty() {
        return None;
    }
    Some(format!("{a}/{b}"))
}

fn parse_trailing_digits(s: &str) -> Option<i32> {
    let seg = s.rsplit('/').next().unwrap_or(s);
    let digits: String = seg.chars().filter(|c| c.is_ascii_digit()).collect();
    if digits.is_empty() {
        return None;
    }
    digits.parse::<i32>().ok()
}

fn layer_numeric_sort_key(id: &str) -> (u32, String) {
    let num = id
        .strip_prefix('A')
        .or_else(|| id.strip_prefix('a'))
        .and_then(|s| s.parse::<u32>().ok())
        .unwrap_or(u32::MAX);
    (num, id.to_ascii_uppercase())
}

fn canonical_or_normalized(p: &Path) -> PathBuf {
    fs::canonicalize(p).unwrap_or_else(|_| p.to_path_buf())
}

fn same_path_ci(a: &Path, b: &Path) -> bool {
    let sa = a.to_string_lossy().replace('\\', "/").to_ascii_lowercase();
    let sb = b.to_string_lossy().replace('\\', "/").to_ascii_lowercase();
    let sa = sa.strip_prefix("//?/").unwrap_or(&sa);
    let sb = sb.strip_prefix("//?/").unwrap_or(&sb);
    sa.trim_end_matches('/') == sb.trim_end_matches('/')
}

fn process_cue_job(
    job: &CueTranscodeJob,
    settings: AudioTranscodeSettings,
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
        primary_source_sha256: job.primary_source_sha256.clone(),
        cache_hit: false,
        omitted_raw_count: 0,
        warnings: Vec::new(),
        hard_error: None,
    };

    if job.source_files.is_empty() {
        outcome.warnings.push(format!(
            "cue_id={} ({}) has no audio source files",
            job.cue_id, job.dir_canonical
        ));
        return outcome;
    }

    if !settings.transcode_ogg {
        let has_existing_ogg = job
            .source_files
            .iter()
            .any(|f| f.rel_path.to_ascii_lowercase().ends_with(".ogg"));
        for f in &job.source_files {
            if settings.skip_raw_awb && has_existing_ogg && is_raw_cri_audio_path(&f.rel_path) {
                outcome.omitted_raw_count += 1;
                continue;
            }
            outcome.fallback_entries.push(resolved_to_planned(f));
        }
        return outcome;
    }

    // Resolve physical paths on disk (prefer pre-staged paths, else stage zip entries on demand).
    let mut physical_inputs: Vec<PathBuf> = if let Some(ref pre) = job.prestaged_inputs {
        pre.clone()
    } else {
        let mut inputs = Vec::with_capacity(job.source_files.len());
        for f in &job.source_files {
            match &f.content {
                SourceContent::DiskPath(p) => inputs.push(p.clone()),
                SourceContent::ZipEntry { .. } => {
                    if let Some(stage_root) = zip_staging_dir {
                        let cue_stage = stage_root.join(format!("cue_{:06}", job.cue_id));
                        let fname = f.rel_path.rsplit('/').next().unwrap_or("audio.bin");
                        let target = cue_stage.join(fname);
                        if let Ok(bytes) = f.read_bytes() {
                            if fs::create_dir_all(&cue_stage).is_ok()
                                && fs::write(&target, bytes).is_ok()
                            {
                                inputs.push(target);
                            }
                        }
                    }
                }
            }
        }
        inputs
    };

    if physical_inputs.is_empty() {
        let msg = format!(
            "cue_id={} failed to resolve audio input paths on disk",
            job.cue_id
        );
        if settings.strict_no_raw_fallback {
            outcome.hard_error = Some(msg);
        } else {
            outcome.warnings.push(msg);
            for f in &job.source_files {
                outcome.fallback_entries.push(resolved_to_planned(f));
            }
        }
        return outcome;
    }

    // Sort physical inputs deterministically so cache_key is stable across runs
    physical_inputs.sort();
    let bitrate_kbps = settings.bitrate_kbps;
    let cache_key = compute_cache_key(job.cue_id, &physical_inputs);
    let cached_ogg = ogg_cache_dir.join(format!("{cache_key}_{bitrate_kbps}k.ogg"));
    let target_ogg_rel = if job.dir_canonical.is_empty() {
        format!("{}.ogg", job.audio_stem)
    } else {
        format!("{}/{}.ogg", job.dir_canonical, job.audio_stem)
    };

    let mut transcode_err: Option<String> = None;
    let ogg_ok = if validate_ogg_file(&cached_ogg).is_some() {
        outcome.cache_hit = true;
        true
    } else {
        match audio_pipeline.transcode_to_ogg(&physical_inputs, &cached_ogg, bitrate_kbps) {
            Ok(()) => {
                if validate_ogg_file(&cached_ogg).is_some() {
                    true
                } else {
                    transcode_err = Some(format!(
                        "cue_id={} transcoded ogg failed symphonia validation",
                        job.cue_id
                    ));
                    false
                }
            }
            Err(e) => {
                transcode_err = Some(format!("cue_id={} ogg transcode failed ({e})", job.cue_id));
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
        if settings.include_preview {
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
                if settings.skip_raw_awb {
                    outcome.omitted_raw_count += 1;
                } else {
                    outcome.fallback_entries.push(resolved_to_planned(f));
                }
            }
        }
    } else if settings.strict_no_raw_fallback {
        outcome.hard_error = Some(transcode_err.unwrap_or_else(|| {
            format!("cue_id={} failed 192kbps OGG transcode", job.cue_id)
        }));
    } else {
        if let Some(msg) = transcode_err {
            outcome
                .warnings
                .push(format!("{msg}; keeping original cue audio"));
        }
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

    #[test]
    fn test_md5_rfc1321_vectors_and_pack_header_compact_limit() {
        assert_eq!(md5_bytes(b""), "d41d8cd98f00b204e9800998ecf8427e");
        assert_eq!(md5_bytes(b"a"), "0cc175b9c0f1b6a831c399e269772661");
        assert_eq!(md5_bytes(b"abc"), "900150983cd24fb0d6963f7d28e17f72");
        assert_eq!(
            md5_bytes(b"message digest"),
            "f96b697d7cb7938d525a2f31aaf161d0"
        );
        assert_eq!(
            md5_bytes(b"abcdefghijklmnopqrstuvwxyz"),
            "c3fcd3d76192e4007dfb496cca67e13b"
        );

        // Build a synthetic manifest with 60 layers -> PackHeader must stay strictly < 2KB!
        let mut layer_versions = BTreeMap::new();
        for i in 1..=60u32 {
            layer_versions.insert(
                format!("A{i:03}"),
                DataVersion {
                    name: "CHUNITHM".to_string(),
                    major: 2,
                    minor: 50,
                    release: i,
                },
            );
        }
        let manifest = PackManifest {
            format_version: PACK_FORMAT_VERSION,
            pack_kind: "mobile_delta".to_string(),
            mobile_authentic: true,
            requires_base: Some(true),
            audio_codec: Some("vorbis_ogg_192kbps".to_string()),
            asset_counts: Some(MobilePackAssetCounts::default()),
            previous_version: Some(DataVersion {
                name: "CHUNITHM".to_string(),
                major: 2,
                minor: 50,
                release: 1,
            }),
            effective_version: DataVersion {
                name: "CHUNITHM".to_string(),
                major: 2,
                minor: 50,
                release: 60,
            },
            base_packs: Some(vec![BasePackSummary {
                file_name: "ChuniMate-Authentic-FullLibrary.chupack".to_string(),
                pack_kind: "mobile_authentic".to_string(),
                effective_version: "2.50.01".to_string(),
                file_count: 45909,
            }]),
            layer_versions,
            data_conf_snapshots: BTreeMap::new(),
            audio_source_hashes: None,
            generated_at_ms: 1_797_776_400_000,
            music_count: 63,
            files: BTreeMap::new(),
        };
        let hdr = PackHeader::from_manifest(&manifest);
        let bytes = hdr.to_compact_json_bytes().unwrap();
        assert!(
            bytes.len() < crate::manifest::PACK_HEADER_MAX_BYTES,
            "pack_header.json must be < 2KB, got {} bytes",
            bytes.len()
        );
        // Must also round-trip as both PackHeader and PackManifest (backward compatible)!
        let parsed_hdr: PackHeader = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(parsed_hdr.pack_kind, "mobile_delta");
        assert_eq!(parsed_hdr.requires_base, Some(true));
        let parsed_manifest: PackManifest = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(parsed_manifest.effective_version.release, 60);
    }

    fn make_music_xml_with_ultima(id: i32, title: &str, disabled: bool, with_ultima: bool) -> String {
        let ultima_block = if with_ultima {
            format!(
                r#"    <MusicFumenData>
      <type><id>4</id><str>Ultima</str><data>ULTIMA</data></type>
      <enable>true</enable>
      <file><path>{id:04}_04.c2s</path></file>
      <level>15</level><levelDecimal>10</levelDecimal>
      <notesDesigner>UltTester</notesDesigner>
    </MusicFumenData>"#
            )
        } else {
            String::new()
        };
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
{ultima_block}
  </fumens>
</MusicData>"#
        )
    }

    fn zip_directory(src_dir: &Path, out_zip: &Path) {
        let f = File::create(out_zip).unwrap();
        let mut zw = ZipWriter::new(f);
        let opts = zip::write::SimpleFileOptions::default();
        for entry in WalkDir::new(src_dir).into_iter().filter_map(Result::ok) {
            if !entry.file_type().is_file() {
                continue;
            }
            let rel = entry
                .path()
                .strip_prefix(src_dir)
                .unwrap()
                .to_string_lossy()
                .replace('\\', "/");
            zw.start_file(rel, opts).unwrap();
            zw.write_all(&fs::read(entry.path()).unwrap()).unwrap();
        }
        zw.finish().unwrap();
    }

    /// Integration tests covering:
    /// - Smart subset filter (Starter + 40Songs excluded when full base pack exists)
    /// - Strict whitelist (Movie/, event/, stage/*.afb, extracted_ui_kit/ excluded; disableFlag=true kept)
    /// - 3-tier audio incremental diff (Tier 1 covered layer, Tier 2 audio_source_hashes, Tier 3 transcode)
    /// - Auto-naming (`ChuniMate-Delta-v2.50.14-A070-A112.chupack` & single-layer `...-A113.chupack`)
    /// - T2: Idempotent re-pack against `[Base, Delta1]` -> 0 diff, cleanly skips writing empty pack!
    /// - T3: Chained A113 delta against `[Base, Delta1]` -> contains ONLY A113 diff, no A070..A112 repeats!
    /// - Joint `verify_pack_with_bases` across `[Base, Delta1]` and `[Base, Delta1, Delta2]`!
    #[test]
    fn test_mobile_delta_t2_idempotent_and_t3_chained_a113_with_verify() {
        let tmp = tempdir().unwrap();
        let game_root = tmp.path().join("base_game");
        let dist_dir = tmp.path().join("dist");
        let cache_dir = tmp.path().join("ogg_cache");
        let scan_dir = tmp.path().join("release_dir");
        fs::create_dir_all(&scan_dir).unwrap();

        let pipeline = AudioPipeline::default();
        let has_ffmpeg = pipeline.config().resolved_ffmpeg_path().is_some();

        // --- 1. Build Base FullLibrary (A000 v2.50.00 + A001 v2.50.01) + Starter subset pack ---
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
        write_file(&game_root, "bin/chusan_trans.txt", "Song24\t旧翻译\n".as_bytes());
        write_file(
            &dist_dir,
            "extracted_ui_kit/arcade_gfx_manifest.json",
            br#"{"sprites":[]}"#,
        );
        write_file(
            &dist_dir,
            "extracted_audio_kit/audio_kit_manifest.json",
            br#"{"slots":[]}"#,
        );
        write_file(
            &dist_dir,
            "ui_atlas_manifest.json",
            br#"{"scenes":[]}"#,
        );

        // Base songs: 24 (A000), 100 (A001), 500 (A000, will be disabled in A113!)
        for (layer, id, title) in [
            ("data/A000", 24, "Donut Hole"),
            ("bin/option/A001", 100, "A001 Repeated Track"),
            ("data/A000", 500, "Soon Disabled Track"),
        ] {
            write_file(
                &game_root,
                &format!("{layer}/music/music{id:04}/Music.xml"),
                make_music_xml_with_ultima(id, title, false, false).as_bytes(),
            );
            write_file(
                &game_root,
                &format!("{layer}/music/music{id:04}/{id:04}_03.c2s"),
                b"VERSION\t1.15.00\nBPM_DEF\t0\t180.000\t180.000\t180.000\n",
            );
            write_file(
                &game_root,
                &format!("{layer}/music/music{id:04}/CHU_UI_Jacket_{id:04}.dds"),
                format!("DDS JACKET {id}").as_bytes(),
            );
            write_file(
                &game_root,
                &format!("{layer}/cueFile/cueFile{id:06}/CueFile.xml"),
                make_cue_xml(id).as_bytes(),
            );
            write_test_wav(
                &game_root.join(format!("{layer}/cueFile/cueFile{id:06}/music{id:04}.wav")),
                0.6,
            );
        }

        let base_pack_path = scan_dir.join("ChuniMate-Authentic-FullLibrary.chupack");
        let base_cfg = MobilePackConfig {
            game_root: game_root.clone(),
            out_archive: base_pack_path.clone(),
            song_list_path: None,
            dist_dir: Some(dist_dir.clone()),
            ogg_bitrate_kbps: 192,
            jobs: Some(2),
            include_preview: false,
            audio_cache_dir: Some(cache_dir.clone()),
            skip_raw_awb: true,
            include_authentic_kit: true,
            transcode_ogg: has_ffmpeg,
            audio_decoder_config: None,
            progress_json_path: None,
        };
        let base_rep = build_mobile_authentic_pack(&base_cfg).unwrap();
        assert_eq!(base_rep.asset_counts.songs, 3);

        // Also place Starter & 40Songs subset packs in scan_dir to test smart subset filter!
        let starter_path = scan_dir.join("ChuniMate-Starter-6Songs.chupack");
        let curated40_path = scan_dir.join("ChuniMate-Authentic-40Songs.chupack");
        fs::copy(&base_pack_path, &starter_path).unwrap();
        fs::copy(&base_pack_path, &curated40_path).unwrap();
        // Also place a stray .tmp file that must be ignored
        fs::write(scan_dir.join("stray.chupack.tmp"), b"TEMP").unwrap();

        // --- 2. Build option(A001 + A070..A112) zip with junk, repeated A001, updated song 24 ULTIMA, and new song 2601 ---
        let opt1_dir = tmp.path().join("opt1_tree");
        // Repeated A001 (should be skipped completely!)
        write_file(
            &opt1_dir,
            "option/A001/data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 1\n",
        );
        write_file(
            &opt1_dir,
            "option/A001/music/music0100/Music.xml",
            make_music_xml_with_ultima(100, "A001 Repeated Track", false, false).as_bytes(),
        );
        write_file(
            &opt1_dir,
            "option/A001/music/music0100/0100_03.c2s",
            b"VERSION\t1.15.00\nBPM_DEF\t0\t180.000\t180.000\t180.000\n",
        );
        write_file(
            &opt1_dir,
            "option/A001/music/music0100/CHU_UI_Jacket_0100.dds",
            b"DDS JACKET 100",
        );
        write_file(
            &opt1_dir,
            "option/A001/cueFile/cueFile000100/CueFile.xml",
            make_cue_xml(100).as_bytes(),
        );
        write_test_wav(
            &opt1_dir.join("option/A001/cueFile/cueFile000100/music0100.wav"),
            0.6,
        );

        // A070: Movie junk (must be excluded, yet A070 is an uncovered version layer!)
        write_file(
            &opt1_dir,
            "option/A070/data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 1\n",
        );
        write_file(
            &opt1_dir,
            "option/A070/Movie/movie005011/5011.enc",
            b"HUGE_VIDEO_EXCLUDED",
        );
        write_file(
            &opt1_dir,
            "option/A070/event/event001/Event.xml",
            b"<EventData/>",
        );
        write_file(
            &opt1_dir,
            "option/A070/extracted_ui_kit/should_not_appear.png",
            b"\x89PNG",
        );

        // A074: Updated existing song 24 adding ULTIMA chart (keeping unchanged 0024_03.c2s + jacket -> must skip unchanged files!)
        write_file(
            &opt1_dir,
            "option/A074/data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 4\n",
        );
        write_file(
            &opt1_dir,
            "option/A074/music/music0024/Music.xml",
            make_music_xml_with_ultima(24, "Donut Hole", false, true).as_bytes(),
        );
        write_file(
            &opt1_dir,
            "option/A074/music/music0024/0024_03.c2s",
            b"VERSION\t1.15.00\nBPM_DEF\t0\t180.000\t180.000\t180.000\n",
        );
        write_file(
            &opt1_dir,
            "option/A074/music/music0024/0024_04.c2s",
            b"VERSION\t1.15.00\nBPM_DEF\t0\t252.000\t252.000\t252.000\n# ULTIMA\n",
        );
        write_file(
            &opt1_dir,
            "option/A074/music/music0024/CHU_UI_Jacket_0024.dds",
            b"DDS JACKET 24",
        );
        // Stage with .afb (must exclude .afb, keep Stage.xml + .dds)
        write_file(
            &opt1_dir,
            "option/A074/stage/stage028201/Stage.xml",
            br#"<StageData><dataName>stage028201</dataName><name><id>28201</id><str>NewStage</str></name><image><path>CHU_UI_Stage_28201.dds</path></image></StageData>"#,
        );
        write_file(
            &opt1_dir,
            "option/A074/stage/stage028201/CHU_UI_Stage_28201.dds",
            b"DDS REAL STAGE",
        );
        write_file(
            &opt1_dir,
            "option/A074/stage/stage028201/st_28201.afb",
            b"AFB_EXCLUDED",
        );

        // A112: Brand new song 2601 + audio cue + version bump to 2.50.14
        write_file(
            &opt1_dir,
            "option/A112/data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 14\n",
        );
        write_file(
            &opt1_dir,
            "option/A112/music/music2601/Music.xml",
            make_music_xml_with_ultima(2601, "Delta New Song", false, false).as_bytes(),
        );
        write_file(
            &opt1_dir,
            "option/A112/music/music2601/2601_03.c2s",
            b"VERSION\t1.15.00\nBPM_DEF\t0\t190.000\t190.000\t190.000\n",
        );
        write_file(
            &opt1_dir,
            "option/A112/music/music2601/CHU_UI_Jacket_2601.dds",
            b"DDS JACKET 2601",
        );
        write_file(
            &opt1_dir,
            "option/A112/cueFile/cueFile002601/CueFile.xml",
            make_cue_xml(2601).as_bytes(),
        );
        write_test_wav(
            &opt1_dir.join("option/A112/cueFile/cueFile002601/music2601.wav"),
            0.7,
        );
        write_file(&opt1_dir, "option/A112/evil.exe", b"MZ_FORBIDDEN");
        write_file(&opt1_dir, "option/A112/user_data/scores.json", b"{}");

        let opt1_zip = tmp.path().join("option(A001-A112_sim).zip");
        zip_directory(&opt1_dir, &opt1_zip);

        // --- 3. Run Delta #1 (auto-discover scan_dir -> smart subset filter picks ONLY FullLibrary!) ---
        let delta1_cfg = MobileDeltaConfig {
            src_path: opt1_zip.clone(),
            scan_dir: Some(scan_dir.clone()),
            base_packs: Vec::new(),
            out_archive: None, // auto-name!
            out_dir: None,
            include_all_packs: false,
            include_authentic_kit: false,
            dist_dir: Some(dist_dir.clone()),
            ogg_bitrate_kbps: 192,
            jobs: Some(2),
            include_preview: false,
            audio_cache_dir: Some(cache_dir.clone()),
            skip_raw_awb: true,
            transcode_ogg: has_ffmpeg,
            audio_decoder_config: None,
            progress_json_path: None,
        };
        let d1_rep = build_mobile_delta_pack(&delta1_cfg).expect("delta1 should succeed");
        assert!(!d1_rep.skipped_empty);
        assert_eq!(d1_rep.base_packs.len(), 1, "Starter & 40Songs must be excluded by smart subset filter");
        assert_eq!(d1_rep.base_packs[0].file_name, "ChuniMate-Authentic-FullLibrary.chupack");
        assert_eq!(d1_rep.effective_version.as_semver_string(), "2.50.14");
        assert_eq!(d1_rep.layer_range.as_deref(), Some("A070-A112"));
        assert_eq!(d1_rep.asset_counts.added_songs, 1);
        assert_eq!(d1_rep.asset_counts.updated_songs, 1);
        assert_eq!(d1_rep.asset_counts.songs, 2);
        assert_eq!(d1_rep.asset_counts.stages, 1);
        if has_ffmpeg {
            assert_eq!(d1_rep.audio_skipped_covered_layer, 1, "A001 cue 100 skipped via Tier 1");
            assert_eq!(d1_rep.asset_counts.transcoded_ogg_count, 1);
        }

        let delta1_path = PathBuf::from(d1_rep.out_archive_path.as_ref().unwrap());
        assert_eq!(
            delta1_path.file_name().unwrap().to_str().unwrap(),
            "ChuniMate-Delta-v2.50.14-A070-A112.chupack"
        );
        assert!(delta1_path.is_file());

        // Inspect Delta1 ZIP layout & compression methods
        {
            let mut z = ZipArchive::new(File::open(&delta1_path).unwrap()).unwrap();
            let hdr_entry = z.by_name(PACK_HEADER_FILENAME).unwrap();
            assert!((hdr_entry.size() as usize) < crate::manifest::PACK_HEADER_MAX_BYTES);
            drop(hdr_entry);
            assert!(z.by_name(PACK_MANIFEST_FILENAME).is_ok());
            assert!(z.by_name("data.conf").is_ok());
            // Unchanged Base files of updated song 24 MUST be skipped!
            assert!(z.by_name("music/music0024/0024_03.c2s").is_err());
            assert!(z.by_name("music/music0024/CHU_UI_Jacket_0024.dds").is_err());
            assert!(z.by_name("music/music0024/0024_04.c2s").is_ok());
            // Repeated A001 song MUST be absent!
            assert!(z.by_name("music/music0100/Music.xml").is_err());
            // Excluded junk MUST be absent!
            assert!(z.by_name("Movie/movie005011/5011.enc").is_err());
            assert!(z.by_name("event/event001/Event.xml").is_err());
            assert!(z.by_name("stage/stage028201/st_28201.afb").is_err());
            assert!(z.by_name("extracted_ui_kit/should_not_appear.png").is_err());
            assert!(z.by_name("evil.exe").is_err());
            assert!(z.by_name("user_data/scores.json").is_err());
            if has_ffmpeg {
                let ogg_e = z.by_name("cueFile/cueFile002601/music2601.ogg").unwrap();
                assert_eq!(ogg_e.compression(), CompressionMethod::Stored);
                drop(ogg_e);
            }
            let xml_e = z.by_name("music/music2601/Music.xml").unwrap();
            assert_eq!(xml_e.compression(), CompressionMethod::Deflated);
            drop(xml_e);
        }

        // Joint verification of `[Base, Delta1]`
        let v1 = crate::verify_pack_with_bases(&delta1_path, &[base_pack_path.clone()]).unwrap();
        assert!(v1.ok, "delta1 joint verify errors: {:?}", v1.errors);
        assert_eq!(v1.effective_version.as_semver_string(), "2.50.14");
        assert_eq!(v1.music_count, 4); // 3 base + 1 new (2601)
        assert_eq!(v1.verified_delta_songs, Some(2));
        assert_eq!(v1.verified_delta_charts, Some(3)); // song 24 (Master from Base + Ultima from Delta) + song 2601 (Master)
        if has_ffmpeg {
            assert_eq!(v1.verified_delta_audio, Some(1));
        }

        // --- 4. T2: Idempotent re-pack of identical opt1_zip against `[Base, Delta1]` -> 0 diff! ---
        let t2_rep = build_mobile_delta_pack(&delta1_cfg).expect("T2 idempotent repack should succeed");
        assert!(t2_rep.skipped_empty, "T2 must detect 0 diff and skip empty pack");
        assert!(t2_rep.out_archive_path.is_none());
        assert_eq!(t2_rep.archived_files, 0);
        assert_eq!(t2_rep.base_packs.len(), 2, "Base stack now includes FullLibrary + Delta1");

        // --- 5. T3: Chained A113 delta (includes old A112 + new A113 song 2701 + disableFlag=true on song 500) ---
        let opt2_dir = tmp.path().join("opt2_tree");
        // Include A112 again (must be 100% skipped because Delta1 already covers A112!)
        write_file(
            &opt2_dir,
            "option/A112/data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 14\n",
        );
        write_file(
            &opt2_dir,
            "option/A112/music/music2601/Music.xml",
            make_music_xml_with_ultima(2601, "Delta New Song", false, false).as_bytes(),
        );
        write_file(
            &opt2_dir,
            "option/A112/music/music2601/2601_03.c2s",
            b"VERSION\t1.15.00\nBPM_DEF\t0\t190.000\t190.000\t190.000\n",
        );
        write_file(
            &opt2_dir,
            "option/A112/music/music2601/CHU_UI_Jacket_2601.dds",
            b"DDS JACKET 2601",
        );
        write_file(
            &opt2_dir,
            "option/A112/cueFile/cueFile002601/CueFile.xml",
            make_cue_xml(2601).as_bytes(),
        );
        write_test_wav(
            &opt2_dir.join("option/A112/cueFile/cueFile002601/music2601.wav"),
            0.7,
        );

        // New layer A113 (v2.50.15): new song 2701 + disable existing song 500!
        write_file(
            &opt2_dir,
            "option/A113/data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 15\n",
        );
        write_file(
            &opt2_dir,
            "option/A113/music/music2701/Music.xml",
            make_music_xml_with_ultima(2701, "Chained A113 Anthem", false, false).as_bytes(),
        );
        write_file(
            &opt2_dir,
            "option/A113/music/music2701/2701_03.c2s",
            b"VERSION\t1.15.00\nBPM_DEF\t0\t200.000\t200.000\t200.000\n",
        );
        write_file(
            &opt2_dir,
            "option/A113/music/music2701/CHU_UI_Jacket_2701.dds",
            b"DDS JACKET 2701",
        );
        write_file(
            &opt2_dir,
            "option/A113/cueFile/cueFile002701/CueFile.xml",
            make_cue_xml(2701).as_bytes(),
        );
        write_test_wav(
            &opt2_dir.join("option/A113/cueFile/cueFile002701/music2701.wav"),
            0.8,
        );
        // Disable song 500 via disableFlag=true
        write_file(
            &opt2_dir,
            "option/A113/music/music0500/Music.xml",
            make_music_xml_with_ultima(500, "Soon Disabled Track", true, false).as_bytes(),
        );

        let delta2_cfg = MobileDeltaConfig {
            src_path: opt2_dir.clone(),
            scan_dir: Some(scan_dir.clone()),
            ..delta1_cfg.clone()
        };
        let d2_rep = build_mobile_delta_pack(&delta2_cfg).expect("T3 chained A113 delta should succeed");
        assert!(!d2_rep.skipped_empty);
        assert_eq!(d2_rep.base_packs.len(), 2);
        assert_eq!(d2_rep.effective_version.as_semver_string(), "2.50.15");
        assert_eq!(d2_rep.layer_range.as_deref(), Some("A113"));
        assert_eq!(d2_rep.asset_counts.added_songs, 1);
        assert_eq!(d2_rep.asset_counts.updated_songs, 1); // song 500 disabled update

        let delta2_path = PathBuf::from(d2_rep.out_archive_path.as_ref().unwrap());
        assert_eq!(
            delta2_path.file_name().unwrap().to_str().unwrap(),
            "ChuniMate-Delta-v2.50.15-A113.chupack"
        );
        {
            let mut z = ZipArchive::new(File::open(&delta2_path).unwrap()).unwrap();
            // A112 song 2601 MUST NOT be duplicated in Delta2!
            assert!(z.by_name("music/music2601/Music.xml").is_err());
            assert!(z.by_name("cueFile/cueFile002601/music2601.ogg").is_err());
            // A113 song 2701 & disabled song 500 MUST be present!
            assert!(z.by_name("music/music2701/Music.xml").is_ok());
            assert!(z.by_name("music/music0500/Music.xml").is_ok());
        }

        // Joint verification across full 3-layer stack `[Base, Delta1, Delta2]`!
        let v2 = crate::verify_pack_with_bases(
            &delta2_path,
            &[base_pack_path.clone(), delta1_path.clone()],
        )
        .unwrap();
        assert!(v2.ok, "delta2 joint verify errors: {:?}", v2.errors);
        assert_eq!(v2.effective_version.as_semver_string(), "2.50.15");
        // 3 base + 1 (2601 in Delta1) + 1 (2701 in Delta2) - 1 (500 disabled in Delta2) = 4 active songs!
        assert_eq!(v2.music_count, 4);

        // --- 6. Tier 2 audio_source_hashes skip test + src_parent/RELEASE/ fallback test ---
        // Re-submit cue 2601's exact same audio under a brand new uncovered layer A114!
        // Tier 1 cannot skip (A114 not in covered_layers), so Tier 2 MUST skip via audio_source_hashes!
        if has_ffmpeg {
            let fallback_root = tmp.path().join("fallback_case");
            let fallback_release = fallback_root.join("RELEASE");
            fs::create_dir_all(&fallback_release).unwrap();
            fs::copy(
                &base_pack_path,
                fallback_release.join("ChuniMate-Authentic-FullLibrary.chupack"),
            )
            .unwrap();
            fs::copy(
                &delta1_path,
                fallback_release.join("ChuniMate-Delta-v2.50.14-A070-A112.chupack"),
            )
            .unwrap();

            let opt3_dir = fallback_root.join("opt_a114");
            write_file(
                &opt3_dir,
                "option/A114/data.conf",
                b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 16\n",
            );
            write_file(
                &opt3_dir,
                "option/A114/cueFile/cueFile002601/CueFile.xml",
                make_cue_xml(2601).as_bytes(),
            );
            write_test_wav(
                &opt3_dir.join("option/A114/cueFile/cueFile002601/music2601.wav"),
                0.7,
            );
            let opt3_zip = fallback_root.join("option_a114.zip");
            zip_directory(&opt3_dir, &opt3_zip);

            let (discovered_dir, discovered_packs) =
                discover_base_chupacks(&opt3_zip, None, None).unwrap();
            assert_eq!(
                canonical_or_normalized(&discovered_dir),
                canonical_or_normalized(&fallback_release)
            );
            assert_eq!(discovered_packs.len(), 2);

            let tier2_cfg = MobileDeltaConfig {
                src_path: opt3_zip,
                scan_dir: None, // exercise automatic fallback to src_parent/RELEASE/!
                ..delta1_cfg
            };
            let t_tier2 = build_mobile_delta_pack(&tier2_cfg).unwrap();
            assert_eq!(
                t_tier2.audio_skipped_source_hash, 1,
                "Tier 2 audio_source_hashes must skip identical audio under new layer A114"
            );
            assert_eq!(t_tier2.asset_counts.transcoded_ogg_count, 0);
        }
    }
}
