use chuni_types::{ChuniError, ChuniResult, DataVersion};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::fs::{self, File};
use std::io::{self, Read, Write};
use std::path::{Component, Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

pub const PACK_MANIFEST_FILENAME: &str = "pack_manifest.json";
pub const DELTA_MANIFEST_FILENAME: &str = "delta_manifest.json";
pub const USER_DATA_DIRNAME: &str = "user_data";
pub const PACK_FORMAT_VERSION: u32 = 1;

static TMP_COUNTER: AtomicU64 = AtomicU64::new(1);

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PackFileEntry {
    pub rel_path: String,
    pub sha256: String,
    pub size: u64,
    pub source_layer: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
pub struct MobilePackAssetCounts {
    pub songs: usize,
    pub cue_files: usize,
    pub transcoded_ogg_count: usize,
    pub cached_ogg_hits: usize,
    pub preview_ogg_count: usize,
    pub raw_awb_omitted_count: usize,
    pub surfboard_textures: usize,
    pub surfboard_srd_files: usize,
    pub ui_kit_files: usize,
    pub dds_files: usize,
    pub uvc_files: usize,
    pub audio_kit_files: usize,
    pub frames: usize,
    pub nameplates: usize,
    pub characters: usize,
    pub dds_images: usize,
    pub avatar_accessories: usize,
    pub stages: usize,
    pub release_tags: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PackManifest {
    pub format_version: u32,
    #[serde(default = "default_pack_kind")]
    pub pack_kind: String,
    #[serde(default)]
    pub mobile_authentic: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub audio_codec: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub asset_counts: Option<MobilePackAssetCounts>,
    #[serde(default)]
    pub previous_version: Option<DataVersion>,
    pub effective_version: DataVersion,
    #[serde(default)]
    pub layer_versions: BTreeMap<String, DataVersion>,
    #[serde(default)]
    pub data_conf_snapshots: BTreeMap<String, String>,
    pub generated_at_ms: u64,
    pub music_count: usize,
    #[serde(default)]
    pub files: BTreeMap<String, PackFileEntry>,
}

fn default_pack_kind() -> String {
    "full".to_string()
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeltaPackReport {
    pub base_path: String,
    pub src_path: String,
    pub out_archive_path: String,
    pub base_version: Option<DataVersion>,
    pub new_version: DataVersion,
    pub added_files: usize,
    pub updated_files: usize,
    pub unchanged_files: usize,
    pub archived_files: usize,
    pub archive_size_bytes: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PackProgress {
    pub stage: String,
    pub current_file: Option<String>,
    pub processed_files: usize,
    pub total_files: usize,
    pub percent: f64,
    pub added_files: usize,
    pub updated_files: usize,
    pub unchanged_files: usize,
    pub error: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PackMusicSummary {
    pub id: i32,
    pub name: String,
    pub artist: String,
    pub disabled: bool,
    pub source_layer: String,
    pub music_xml_rel_path: String,
    pub jaket_rel_path: Option<String>,
    pub chart_rel_paths: Vec<String>,
    pub master_constant: Option<f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PackVerifyReport {
    pub pack_path: String,
    pub ok: bool,
    pub effective_version: DataVersion,
    pub manifest_file_count: usize,
    pub verified_files: usize,
    pub missing_files: Vec<String>,
    pub corrupted_files: Vec<String>,
    pub forbidden_files: Vec<String>,
    pub music_count: usize,
    pub preserved_user_records: usize,
    pub user_data_ok: bool,
    pub errors: Vec<String>,
    pub warnings: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct UserDataFileHash {
    pub rel_path: String,
    pub sha256: String,
    pub size: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct UserDataSnapshot {
    pub exists: bool,
    pub files: BTreeMap<String, UserDataFileHash>,
    pub sqlite_records: usize,
    pub json_records: usize,
    pub total_records: usize,
}

pub fn now_unix_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

pub fn version_tuple(v: &DataVersion) -> (u32, u32, u32) {
    (v.major, v.minor, v.release)
}

pub fn is_version_nonzero(v: &DataVersion) -> bool {
    v.major > 0 || v.minor > 0 || v.release > 0 || !v.name.is_empty()
}

pub fn max_version<'a>(versions: impl IntoIterator<Item = &'a DataVersion>) -> DataVersion {
    let mut best: Option<&DataVersion> = None;
    for v in versions {
        match best {
            None => best = Some(v),
            Some(cur) => {
                if version_tuple(v) > version_tuple(cur) {
                    best = Some(v);
                }
            }
        }
    }
    best.cloned().unwrap_or_default()
}

/// Format a `DataVersion` as a canonical CHUNITHM `data.conf`.
pub fn format_data_conf(v: &DataVersion) -> String {
    let name = if v.name.trim().is_empty() {
        "CHUNITHM"
    } else {
        v.name.trim()
    };
    format!(
        "[Version]\nName = {name}\nVerMajor = {}\nVerMinor = {}\nVerRelease = {}\n",
        v.major, v.minor, v.release
    )
}

/// Parse a CHUNITHM `data.conf` file into a `DataVersion`.
pub fn parse_data_conf(content: &str) -> Option<DataVersion> {
    let trimmed_bom = content.trim_start_matches('\u{feff}');
    let mut in_version_section = false;
    let mut seen_any_section = false;
    let mut name = String::new();
    let mut major: Option<u32> = None;
    let mut minor: Option<u32> = None;
    let mut release: Option<u32> = None;

    for raw_line in trimmed_bom.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') || line.starts_with(';') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') {
            seen_any_section = true;
            let section = line[1..line.len() - 1].trim();
            in_version_section = section.eq_ignore_ascii_case("version");
            continue;
        }
        if seen_any_section && !in_version_section {
            continue;
        }
        if let Some((k, v)) = line.split_once('=') {
            let key = k.trim().to_ascii_lowercase();
            let val_raw = v.split('#').next().unwrap_or(v).split(';').next().unwrap_or(v);
            let val = val_raw.trim().trim_matches('"').trim_matches('\'');
            match key.as_str() {
                "name" => name = val.to_string(),
                "vermajor" => {
                    if let Ok(n) = val.parse::<u32>() {
                        major = Some(n);
                    }
                }
                "verminor" => {
                    if let Ok(n) = val.parse::<u32>() {
                        minor = Some(n);
                    }
                }
                "verrelease" => {
                    if let Ok(n) = val.parse::<u32>() {
                        release = Some(n);
                    }
                }
                _ => {}
            }
        }
    }

    if major.is_none() && minor.is_none() && release.is_none() {
        return None;
    }

    Some(DataVersion {
        name: if name.is_empty() {
            "CHUNITHM".to_string()
        } else {
            name
        },
        major: major.unwrap_or(0),
        minor: minor.unwrap_or(0),
        release: release.unwrap_or(0),
    })
}

/// Returns true if the path has a forbidden native executable/binary/backup extension.
pub fn is_forbidden_binary_path(path: &str) -> bool {
    let lower = path.to_ascii_lowercase();
    lower.ends_with(".exe")
        || lower.ends_with(".dll")
        || lower.ends_with(".asi")
        || lower.ends_with(".pdb")
        || lower.ends_with(".bak")
}

/// Returns true if a normalized relative path belongs to reserved pack metadata or `user_data/`.
pub fn is_reserved_pack_path(rel_path: &str) -> bool {
    let norm = normalize_rel_path(rel_path);
    let lower = norm.to_ascii_lowercase();
    lower == PACK_MANIFEST_FILENAME
        || lower == DELTA_MANIFEST_FILENAME
        || lower == USER_DATA_DIRNAME
        || lower.starts_with("user_data/")
        || lower.ends_with(".tmp")
}

/// Normalize path separators to `/`, collapse `//`, and strip leading `./` or `/`.
pub fn normalize_rel_path(raw: &str) -> String {
    let mut s = raw.replace('\\', "/");
    while s.contains("//") {
        s = s.replace("//", "/");
    }
    while let Some(rest) = s.strip_prefix("./") {
        s = rest.to_string();
    }
    while let Some(rest) = s.strip_prefix('/') {
        s = rest.to_string();
    }
    s
}

/// Validate that a relative path has no traversal components (`..`, root, prefix, NUL).
pub fn validate_safe_rel_path(rel: &str) -> ChuniResult<String> {
    if rel.contains('\0') {
        return Err(ChuniError::InvalidArg(
            "relative path contains NUL byte".to_string(),
        ));
    }
    let norm = normalize_rel_path(rel);
    if norm.is_empty() {
        return Err(ChuniError::InvalidArg("empty relative path".to_string()));
    }
    for comp in Path::new(&norm).components() {
        match comp {
            Component::Normal(_) | Component::CurDir => {}
            Component::ParentDir | Component::RootDir | Component::Prefix(_) => {
                return Err(ChuniError::InvalidArg(format!(
                    "unsafe path traversal detected: {rel}"
                )));
            }
        }
    }
    Ok(norm)
}

pub fn sha256_bytes(data: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(data);
    hex::encode(hasher.finalize())
}

pub fn sha256_file(path: &Path) -> ChuniResult<(String, u64)> {
    let mut file = File::open(path)?;
    sha256_reader(&mut file)
}

pub fn sha256_reader<R: Read>(reader: &mut R) -> ChuniResult<(String, u64)> {
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 64 * 1024];
    let mut total: u64 = 0;
    loop {
        let n = reader.read(&mut buf)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
        total += n as u64;
    }
    Ok((hex::encode(hasher.finalize()), total))
}

fn make_temp_path(target: &Path) -> ChuniResult<PathBuf> {
    let parent = target
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent)?;
    let fname = target
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("file");
    let seq = TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
    let pid = std::process::id();
    Ok(parent.join(format!(".{fname}.{pid}.{seq}.tmp")))
}

fn rename_replace(tmp_path: &Path, target: &Path) -> io::Result<()> {
    match fs::rename(tmp_path, target) {
        Ok(()) => Ok(()),
        Err(first_err) => {
            if target.exists() {
                let _ = fs::remove_file(target);
                fs::rename(tmp_path, target).or(Err(first_err))
            } else {
                Err(first_err)
            }
        }
    }
}

/// Atomically write bytes to `target` via temp file + rename.
pub fn atomic_write_bytes(target: &Path, data: &[u8]) -> ChuniResult<()> {
    let tmp_path = make_temp_path(target)?;
    let write_res = (|| -> io::Result<()> {
        let mut f = File::create(&tmp_path)?;
        f.write_all(data)?;
        f.flush()?;
        Ok(())
    })();
    if let Err(e) = write_res {
        let _ = fs::remove_file(&tmp_path);
        return Err(ChuniError::Io(e.to_string()));
    }
    if let Err(e) = rename_replace(&tmp_path, target) {
        let _ = fs::remove_file(&tmp_path);
        return Err(ChuniError::Io(e.to_string()));
    }
    Ok(())
}

/// Atomically serialize JSON to `target` via temp file + rename.
pub fn atomic_write_json<T: Serialize>(target: &Path, value: &T) -> ChuniResult<()> {
    let bytes = serde_json::to_vec_pretty(value)
        .map_err(|e| ChuniError::Internal(format!("json serialize failed: {e}")))?;
    atomic_write_bytes(target, &bytes)
}

/// Stream from `reader` into `target` atomically, returning `(sha256, bytes_written)`.
pub fn atomic_stream_copy<R: Read>(reader: &mut R, target: &Path) -> ChuniResult<(String, u64)> {
    let tmp_path = make_temp_path(target)?;
    let mut hasher = Sha256::new();
    let mut total: u64 = 0;

    let write_res = (|| -> io::Result<()> {
        let mut out = File::create(&tmp_path)?;
        let mut buf = [0u8; 64 * 1024];
        loop {
            let n = reader.read(&mut buf)?;
            if n == 0 {
                break;
            }
            hasher.update(&buf[..n]);
            out.write_all(&buf[..n])?;
            total += n as u64;
        }
        out.flush()?;
        Ok(())
    })();

    if let Err(e) = write_res {
        let _ = fs::remove_file(&tmp_path);
        return Err(ChuniError::Io(e.to_string()));
    }
    if let Err(e) = rename_replace(&tmp_path, target) {
        let _ = fs::remove_file(&tmp_path);
        return Err(ChuniError::Io(e.to_string()));
    }
    Ok((hex::encode(hasher.finalize()), total))
}

#[allow(clippy::too_many_arguments)]
pub fn write_progress(
    progress_path: Option<&Path>,
    stage: &str,
    processed_files: usize,
    total_files: usize,
    added_files: usize,
    updated_files: usize,
    unchanged_files: usize,
    current_file: Option<String>,
    error: Option<String>,
) -> ChuniResult<()> {
    let Some(path) = progress_path else {
        return Ok(());
    };
    let percent = if total_files == 0 {
        if stage == "completed" {
            100.0
        } else {
            0.0
        }
    } else {
        ((processed_files as f64 / total_files as f64) * 100.0).clamp(0.0, 100.0)
    };
    let payload = PackProgress {
        stage: stage.to_string(),
        current_file,
        processed_files,
        total_files,
        percent: (percent * 100.0).round() / 100.0,
        added_files,
        updated_files,
        unchanged_files,
        error,
    };
    atomic_write_json(path, &payload)
}

pub fn load_pack_manifest(pack_dir: &Path) -> ChuniResult<Option<PackManifest>> {
    let manifest_path = pack_dir.join(PACK_MANIFEST_FILENAME);
    if !manifest_path.exists() {
        return Ok(None);
    }
    let raw = fs::read_to_string(&manifest_path)?;
    let parsed: PackManifest = serde_json::from_str(&raw)
        .map_err(|e| ChuniError::Parse(format!("failed to parse {}: {e}", manifest_path.display())))?;
    Ok(Some(parsed))
}
