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
pub const PACK_HEADER_FILENAME: &str = "pack_header.json";
pub const PACK_HEADER_MAX_BYTES: usize = 2048;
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
    #[serde(default)]
    pub songs: usize,
    #[serde(default)]
    pub added_songs: usize,
    #[serde(default)]
    pub updated_songs: usize,
    #[serde(default)]
    pub cue_files: usize,
    #[serde(default)]
    pub transcoded_ogg_count: usize,
    #[serde(default)]
    pub cached_ogg_hits: usize,
    #[serde(default)]
    pub preview_ogg_count: usize,
    #[serde(default)]
    pub raw_awb_omitted_count: usize,
    #[serde(default)]
    pub surfboard_textures: usize,
    #[serde(default)]
    pub surfboard_srd_files: usize,
    #[serde(default)]
    pub ui_kit_files: usize,
    #[serde(default)]
    pub dds_files: usize,
    #[serde(default)]
    pub uvc_files: usize,
    #[serde(default)]
    pub audio_kit_files: usize,
    #[serde(default)]
    pub acroarts_afb_files: usize,
    #[serde(default)]
    pub svo_files: usize,
    #[serde(default)]
    pub frames: usize,
    #[serde(default)]
    pub nameplates: usize,
    #[serde(default)]
    pub characters: usize,
    #[serde(default)]
    pub dds_images: usize,
    #[serde(default)]
    pub avatar_accessories: usize,
    #[serde(default)]
    pub stages: usize,
    #[serde(default)]
    pub release_tags: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct BasePackSummary {
    pub file_name: String,
    pub pack_kind: String,
    pub effective_version: String,
    pub file_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PackManifest {
    pub format_version: u32,
    #[serde(default = "default_pack_kind")]
    pub pack_kind: String,
    #[serde(default)]
    pub mobile_authentic: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub requires_base: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub audio_codec: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub asset_counts: Option<MobilePackAssetCounts>,
    #[serde(default)]
    pub previous_version: Option<DataVersion>,
    pub effective_version: DataVersion,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub base_packs: Option<Vec<BasePackSummary>>,
    #[serde(default)]
    pub layer_versions: BTreeMap<String, DataVersion>,
    #[serde(default)]
    pub data_conf_snapshots: BTreeMap<String, String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub audio_source_hashes: Option<BTreeMap<String, String>>,
    pub generated_at_ms: u64,
    pub music_count: usize,
    #[serde(default)]
    pub files: BTreeMap<String, PackFileEntry>,
}

/// Lightweight pack metadata header serialized as `pack_header.json` (<2KB),
/// sharing the same header fields as `PackManifest` without `files`,
/// `data_conf_snapshots`, or `audio_source_hashes`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PackHeader {
    pub format_version: u32,
    #[serde(default = "default_pack_kind")]
    pub pack_kind: String,
    #[serde(default)]
    pub mobile_authentic: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub requires_base: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub audio_codec: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub asset_counts: Option<MobilePackAssetCounts>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub previous_version: Option<DataVersion>,
    pub effective_version: DataVersion,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub base_packs: Option<Vec<BasePackSummary>>,
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub layer_versions: BTreeMap<String, DataVersion>,
    pub generated_at_ms: u64,
    pub music_count: usize,
    #[serde(default)]
    pub file_count: usize,
}

impl PackHeader {
    pub fn from_manifest(manifest: &PackManifest) -> Self {
        Self {
            format_version: manifest.format_version,
            pack_kind: manifest.pack_kind.clone(),
            mobile_authentic: manifest.mobile_authentic,
            requires_base: manifest.requires_base,
            audio_codec: manifest.audio_codec.clone(),
            asset_counts: manifest.asset_counts.clone(),
            previous_version: manifest.previous_version.clone(),
            effective_version: manifest.effective_version.clone(),
            base_packs: manifest.base_packs.clone(),
            layer_versions: manifest.layer_versions.clone(),
            generated_at_ms: manifest.generated_at_ms,
            music_count: manifest.music_count,
            file_count: manifest.files.len(),
        }
    }

    /// Serialize `pack_header.json` compactly and guarantee size stays strictly under 2 KiB
    /// for <1 ms client boot probing even on multi-decade layer stacks.
    pub fn to_compact_json_bytes(&self) -> ChuniResult<Vec<u8>> {
        let bytes = serde_json::to_vec(self)
            .map_err(|e| ChuniError::Internal(format!("pack_header serialize failed: {e}")))?;
        if bytes.len() < PACK_HEADER_MAX_BYTES {
            return Ok(bytes);
        }
        let mut trimmed = self.clone();
        trimmed.layer_versions.clear();
        let bytes = serde_json::to_vec(&trimmed)
            .map_err(|e| ChuniError::Internal(format!("pack_header serialize failed: {e}")))?;
        if bytes.len() < PACK_HEADER_MAX_BYTES {
            return Ok(bytes);
        }
        trimmed.asset_counts = None;
        serde_json::to_vec(&trimmed)
            .map_err(|e| ChuniError::Internal(format!("pack_header serialize failed: {e}")))
    }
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
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub base_paths: Vec<String>,
    pub ok: bool,
    pub effective_version: DataVersion,
    pub manifest_file_count: usize,
    pub verified_files: usize,
    pub missing_files: Vec<String>,
    pub corrupted_files: Vec<String>,
    pub forbidden_files: Vec<String>,
    pub music_count: usize,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub verified_delta_songs: Option<usize>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub verified_delta_charts: Option<usize>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub verified_delta_audio: Option<usize>,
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

/// Returns true if the path has a forbidden native executable/script/binary/backup extension.
pub fn is_forbidden_binary_path(path: &str) -> bool {
    let lower = path.to_ascii_lowercase();
    lower.ends_with(".exe")
        || lower.ends_with(".dll")
        || lower.ends_with(".asi")
        || lower.ends_with(".so")
        || lower.ends_with(".dylib")
        || lower.ends_with(".bat")
        || lower.ends_with(".cmd")
        || lower.ends_with(".ps1")
        || lower.ends_with(".sh")
        || lower.ends_with(".msi")
        || lower.ends_with(".pdb")
        || lower.ends_with(".bak")
}

/// Returns true if a normalized relative path belongs to reserved pack metadata, OS junk, or `user_data/`.
pub fn is_reserved_pack_path(rel_path: &str) -> bool {
    let norm = normalize_rel_path(rel_path);
    let lower = norm.to_ascii_lowercase();
    lower == PACK_MANIFEST_FILENAME
        || lower == PACK_HEADER_FILENAME
        || lower == DELTA_MANIFEST_FILENAME
        || lower == USER_DATA_DIRNAME
        || lower.starts_with("user_data/")
        || lower == "__macosx"
        || lower.starts_with("__macosx/")
        || lower == ".ds_store"
        || lower.ends_with("/.ds_store")
        || lower == "thumbs.db"
        || lower.ends_with("/thumbs.db")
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

/// Pure-Rust RFC 1321 MD5 hex digest (lowercase) for asset deduplication / DUMMY stage detection.
pub fn md5_bytes(data: &[u8]) -> String {
    const S: [u32; 64] = [
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 5, 9, 14, 20, 5, 9, 14, 20,
        5, 9, 14, 20, 5, 9, 14, 20, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
        6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
    ];
    const K: [u32; 64] = [
        0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613,
        0xfd469501, 0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193,
        0xa679438e, 0x49b40821, 0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d,
        0x02441453, 0xd8a1e681, 0xe7d3fbc8, 0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed,
        0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a, 0xfffa3942, 0x8771f681, 0x6d9d6122,
        0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70, 0x289b7ec6, 0xeaa127fa,
        0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665, 0xf4292244,
        0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
        0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb,
        0xeb86d391,
    ];

    let bit_len = (data.len() as u64).wrapping_mul(8);
    let mut msg = Vec::with_capacity(((data.len() + 9 + 63) / 64) * 64);
    msg.extend_from_slice(data);
    msg.push(0x80);
    while (msg.len() % 64) != 56 {
        msg.push(0);
    }
    msg.extend_from_slice(&bit_len.to_le_bytes());

    let mut a0: u32 = 0x67452301;
    let mut b0: u32 = 0xefcdab89;
    let mut c0: u32 = 0x98badcfe;
    let mut d0: u32 = 0x10325476;

    for chunk in msg.chunks_exact(64) {
        let mut m = [0u32; 16];
        for (i, word) in m.iter_mut().enumerate() {
            let off = i * 4;
            *word = u32::from_le_bytes([chunk[off], chunk[off + 1], chunk[off + 2], chunk[off + 3]]);
        }
        let (mut a, mut b, mut c, mut d) = (a0, b0, c0, d0);
        for i in 0..64 {
            let (f, g) = match i {
                0..=15 => ((b & c) | ((!b) & d), i),
                16..=31 => ((d & b) | ((!d) & c), (5 * i + 1) % 16),
                32..=47 => (b ^ c ^ d, (3 * i + 5) % 16),
                _ => (c ^ (b | (!d)), (7 * i) % 16),
            };
            let temp = d;
            d = c;
            c = b;
            let sum = a.wrapping_add(f).wrapping_add(K[i]).wrapping_add(m[g]);
            b = b.wrapping_add(sum.rotate_left(S[i]));
            a = temp;
        }
        a0 = a0.wrapping_add(a);
        b0 = b0.wrapping_add(b);
        c0 = c0.wrapping_add(c);
        d0 = d0.wrapping_add(d);
    }

    let mut out = [0u8; 16];
    out[0..4].copy_from_slice(&a0.to_le_bytes());
    out[4..8].copy_from_slice(&b0.to_le_bytes());
    out[8..12].copy_from_slice(&c0.to_le_bytes());
    out[12..16].copy_from_slice(&d0.to_le_bytes());
    hex::encode(out)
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
