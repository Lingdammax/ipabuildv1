use crate::version::{
    compare_data_version, decode_text_bytes, is_hygiene_excluded, normalize_rel_path,
    option_nat_key, parse_data_conf,
};
use chuni_types::{ChuniError, ChuniResult, DataVersion, LayerInfo, VfsMountConfig};
use parking_lot::Mutex;
use std::collections::HashMap;
use std::fs::File;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use walkdir::WalkDir;
use zip::ZipArchive;

/// Thread-safe handle to an opened zip archive.
pub type SharedZipArchive = Arc<Mutex<ZipArchive<File>>>;

/// Physical or zip-backed source for a single virtual file.
#[derive(Clone)]
pub enum FileSource {
    Physical(PathBuf),
    Zip {
        archive: SharedZipArchive,
        entry_name: String,
    },
}

impl std::fmt::Debug for FileSource {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            FileSource::Physical(p) => f.debug_tuple("Physical").field(p).finish(),
            FileSource::Zip { entry_name, .. } => f.debug_tuple("Zip").field(entry_name).finish(),
        }
    }
}

/// Resolved location of a virtual relative path in the layered VFS.
#[derive(Debug, Clone)]
pub struct FileLocation {
    pub layer_id: String,
    pub priority: i32,
    pub rel_path: String,
    pub source: FileSource,
}

impl FileLocation {
    pub fn read_bytes(&self) -> ChuniResult<Vec<u8>> {
        match &self.source {
            FileSource::Physical(path) => std::fs::read(path).map_err(|e| {
                ChuniError::Io(format!("failed to read '{}': {}", path.display(), e))
            }),
            FileSource::Zip {
                archive,
                entry_name,
            } => {
                let mut guard = archive.lock();
                let mut entry = guard.by_name(entry_name).map_err(|e| {
                    ChuniError::Io(format!("failed to read zip entry '{}': {}", entry_name, e))
                })?;
                let mut buf = Vec::with_capacity(entry.size() as usize);
                entry.read_to_end(&mut buf).map_err(|e| {
                    ChuniError::Io(format!(
                        "failed to decompress zip entry '{}': {}",
                        entry_name, e
                    ))
                })?;
                Ok(buf)
            }
        }
    }

    pub fn physical_path(&self) -> Option<PathBuf> {
        match &self.source {
            FileSource::Physical(p) => Some(p.clone()),
            FileSource::Zip { .. } => None,
        }
    }
}

/// Discovered layer before merging into the final VFS index.
pub struct DiscoveredLayer {
    pub info: LayerInfo,
    pub files: Vec<(String, FileSource)>,
}

/// Sibling directories alongside `data/A000` (e.g. `E:/Game/mate/data/{dds,surfboard,svo,acroarts,uvc,sound}`)
/// that are auto-mounted read-only under their respective virtual prefixes.
const SIBLING_ASSET_DIRS: &[&str] = &["dds", "surfboard", "svo", "acroarts", "uvc", "sound"];

fn is_layer_root_marker(rel: &str) -> bool {
    rel.eq_ignore_ascii_case("data.conf")
        || rel.eq_ignore_ascii_case("pack_manifest.json")
        || rel.eq_ignore_ascii_case("ui_atlas_manifest.json")
        || rel.starts_with("music/")
        || rel.starts_with("cueFile/")
        || rel.starts_with("ddsImage/")
        || rel.starts_with("chara/")
        || rel.starts_with("namePlate/")
        || rel.starts_with("frame/")
        || rel.starts_with("trophy/")
        || rel.starts_with("avatarAccessory/")
        || rel.starts_with("stage/")
        || rel.starts_with("surfboard/")
        || rel.starts_with("svo/")
        || rel.starts_with("acroarts/")
        || rel.starts_with("uvc/")
        || rel.starts_with("dds/")
        || rel.starts_with("sound/")
        || rel.starts_with("extracted_ui_kit/")
        || rel.starts_with("extracted_audio_kit/")
}

fn dir_layer_id(path: &Path, fallback: &str) -> String {
    path.file_name()
        .and_then(|s| s.to_str())
        .map(|s| s.to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| fallback.to_string())
}

fn try_parse_version_from_manifest_json(bytes: &[u8]) -> Option<DataVersion> {
    let text = decode_text_bytes(bytes);
    let val: serde_json::Value = serde_json::from_str(&text).ok()?;
    for key in [
        "effective_version",
        "new_version",
        "data_version",
        "version",
    ] {
        if let Some(obj) = val.get(key).and_then(|v| v.as_object()) {
            let major = obj.get("major").and_then(|v| v.as_u64()).map(|n| n as u32);
            let minor = obj.get("minor").and_then(|v| v.as_u64()).map(|n| n as u32);
            let release = obj
                .get("release")
                .and_then(|v| v.as_u64())
                .map(|n| n as u32);
            if major.is_some() && minor.is_some() {
                let name = obj
                    .get("name")
                    .and_then(|v| v.as_str())
                    .unwrap_or("CHUNITHM")
                    .to_string();
                return Some(DataVersion {
                    name,
                    major: major.unwrap_or(0),
                    minor: minor.unwrap_or(0),
                    release: release.unwrap_or(0),
                });
            }
        }
    }
    None
}

fn scan_directory_layer(root: &Path, id: String, source_kind: &str) -> ChuniResult<DiscoveredLayer> {
    if !root.exists() {
        return Err(ChuniError::NotFound(format!(
            "layer directory not found: {}",
            root.display()
        )));
    }

    let mut version: Option<DataVersion> = None;
    let data_conf_path = root.join("data.conf");
    if data_conf_path.is_file() {
        if let Ok(bytes) = std::fs::read(&data_conf_path) {
            let text = decode_text_bytes(&bytes);
            version = parse_data_conf(&text);
        }
    }
    if version.is_none() {
        for manifest_name in ["pack_manifest.json", "manifest.json"] {
            let mp = root.join(manifest_name);
            if mp.is_file() {
                if let Ok(bytes) = std::fs::read(&mp) {
                    if let Some(v) = try_parse_version_from_manifest_json(&bytes) {
                        version = Some(v);
                        break;
                    }
                }
            }
        }
    }

    let mut files: Vec<(String, FileSource)> = Vec::new();
    for entry in WalkDir::new(root).follow_links(false).into_iter().flatten() {
        if !entry.file_type().is_file() {
            continue;
        }
        let abs = entry.path();
        let Ok(rel) = abs.strip_prefix(root) else {
            continue;
        };
        let rel_str = normalize_rel_path(&rel.to_string_lossy());
        if rel_str.is_empty() || is_hygiene_excluded(&rel_str) {
            continue;
        }
        files.push((rel_str, FileSource::Physical(abs.to_path_buf())));
    }

    let file_count = files.len();
    let info = LayerInfo {
        id,
        priority: 0,
        root_path: root.to_string_lossy().replace('\\', "/"),
        source_kind: source_kind.to_string(),
        version,
        file_count,
    };

    Ok(DiscoveredLayer { info, files })
}

fn scan_zip_layer(archive_path: &Path, id: String, source_kind: &str) -> ChuniResult<DiscoveredLayer> {
    let file = File::open(archive_path).map_err(|e| {
        ChuniError::Io(format!(
            "failed to open pack archive '{}': {}",
            archive_path.display(),
            e
        ))
    })?;
    let mut zip = ZipArchive::new(file).map_err(|e| {
        ChuniError::Parse(format!(
            "invalid zip/chupack archive '{}': {}",
            archive_path.display(),
            e
        ))
    })?;

    // Enumerate Central Directory metadata in RAM (zero local-header disk seeks;
    // critical for 7+ GB ZIP64 archives with 45k+ entries on mobile flash).
    let mut raw_entries: Vec<(String, String)> = Vec::with_capacity(zip.len());
    for i in 0..zip.len() {
        let Some(raw_name) = zip.name_for_index(i) else {
            continue;
        };
        if raw_name.ends_with('/') || raw_name.ends_with('\\') {
            continue;
        }
        let norm = normalize_rel_path(raw_name);
        if norm.is_empty() || is_hygiene_excluded(&norm) {
            continue;
        }
        raw_entries.push((norm, raw_name.to_string()));
    }

    // Detect if all entries sit under a single wrapper directory containing data.conf / music / cueFile / asset folders
    let strip_prefix: Option<String> = {
        let has_root_marker = raw_entries.iter().any(|(n, _)| is_layer_root_marker(n));
        if has_root_marker {
            None
        } else {
            let mut first_segments: Vec<&str> = raw_entries
                .iter()
                .filter_map(|(n, _)| n.split_once('/').map(|(first, _)| first))
                .collect();
            first_segments.sort_unstable();
            first_segments.dedup();
            if first_segments.len() == 1 {
                let candidate = first_segments[0];
                let prefix = format!("{}/", candidate);
                let has_inner_marker = raw_entries.iter().any(|(n, _)| {
                    if let Some(rest) = n.strip_prefix(&prefix) {
                        is_layer_root_marker(rest)
                    } else {
                        false
                    }
                });
                if has_inner_marker {
                    Some(prefix)
                } else {
                    None
                }
            } else {
                None
            }
        }
    };

    let mut version: Option<DataVersion> = None;
    let mut data_conf_raw: Option<String> = None;
    let mut pack_manifest_raw: Option<String> = None;
    let mut manifest_raw: Option<String> = None;

    let mut normalized_entries: Vec<(String, String)> = Vec::with_capacity(raw_entries.len());
    for (norm, raw_name) in raw_entries {
        let rel = match &strip_prefix {
            Some(pfx) => norm.strip_prefix(pfx).unwrap_or(&norm).to_string(),
            None => norm,
        };
        if rel.is_empty() || is_hygiene_excluded(&rel) {
            continue;
        }
        if rel.eq_ignore_ascii_case("data.conf") {
            data_conf_raw = Some(raw_name.clone());
        } else if rel.eq_ignore_ascii_case("pack_manifest.json") {
            pack_manifest_raw = Some(raw_name.clone());
        } else if rel.eq_ignore_ascii_case("manifest.json") {
            manifest_raw = Some(raw_name.clone());
        }
        normalized_entries.push((rel, raw_name));
    }

    if let Some(ref raw_name) = data_conf_raw {
        if let Ok(mut entry) = zip.by_name(raw_name) {
            let mut buf = Vec::new();
            if entry.read_to_end(&mut buf).is_ok() {
                let text = decode_text_bytes(&buf);
                version = parse_data_conf(&text);
            }
        }
    }
    if version.is_none() {
        for cand in [pack_manifest_raw.as_ref(), manifest_raw.as_ref()]
            .into_iter()
            .flatten()
        {
            if let Ok(mut entry) = zip.by_name(cand) {
                let mut buf = Vec::new();
                if entry.read_to_end(&mut buf).is_ok() {
                    if let Some(v) = try_parse_version_from_manifest_json(&buf) {
                        version = Some(v);
                        break;
                    }
                }
            }
        }
    }

    let shared_zip: SharedZipArchive = Arc::new(Mutex::new(zip));
    let files: Vec<(String, FileSource)> = normalized_entries
        .into_iter()
        .map(|(rel, raw_name)| {
            (
                rel,
                FileSource::Zip {
                    archive: Arc::clone(&shared_zip),
                    entry_name: raw_name,
                },
            )
        })
        .collect();

    let file_count = files.len();
    let info = LayerInfo {
        id,
        priority: 0,
        root_path: archive_path.to_string_lossy().replace('\\', "/"),
        source_kind: source_kind.to_string(),
        version,
        file_count,
    };

    Ok(DiscoveredLayer { info, files })
}

fn resolve_base_dir(path: &Path) -> PathBuf {
    if path.join("data.conf").is_file() || path.join("music").is_dir() {
        return path.to_path_buf();
    }
    let a000 = path.join("A000");
    if a000.is_dir() && (a000.join("data.conf").is_file() || a000.join("music").is_dir()) {
        return a000;
    }
    let data_a000 = path.join("data").join("A000");
    if data_a000.is_dir()
        && (data_a000.join("data.conf").is_file() || data_a000.join("music").is_dir())
    {
        return data_a000;
    }
    path.to_path_buf()
}

/// Two-pass option layer ordering per `vfs_ffi_arch.md` §1.2.2:
/// - Pass 1: Pre-sort by `option_nat_key(dir_name)` and inherit running official version anchor
///   for `data.conf`-less mods (such as `option/A900`).
/// - Pass 2: Authoritative sort by `(sort_ver, option_nat_key)`.
fn sort_option_layers(layers: Vec<DiscoveredLayer>, base_version: Option<&DataVersion>) -> Vec<DiscoveredLayer> {
    // Pass 1: Pre-sort by natural directory key
    let mut keyed: Vec<((u8, u8, u32, String), DiscoveredLayer)> = layers
        .into_iter()
        .map(|l| (option_nat_key(&l.info.id), l))
        .collect();
    keyed.sort_by(|a, b| a.0.cmp(&b.0));

    let mut running_ver = base_version
        .map(|v| (v.major, v.minor, v.release))
        .unwrap_or((0, 0, 0));

    let mut with_sort_key: Vec<((u32, u32, u32), (u8, u8, u32, String), DiscoveredLayer)> =
        Vec::with_capacity(keyed.len());
    for (nat, layer) in keyed {
        let sort_ver = match &layer.info.version {
            Some(v) => {
                let sv = (v.major, v.minor, v.release);
                if sv > running_ver {
                    running_ver = sv;
                }
                sv
            }
            None => running_ver,
        };
        with_sort_key.push((sort_ver, nat, layer));
    }

    // Pass 2: Authoritative sort by (sort_ver, nat_key)
    with_sort_key.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
    with_sort_key.into_iter().map(|(_, _, l)| l).collect()
}

/// Expand a directory that may be either a flat layer OR a nested multi-layer root
/// containing `data/A000`, `option/*`, or `layers/*`.
fn expand_directory_entry(
    path: &Path,
    default_id: String,
    source_kind: &str,
    base_version: Option<&DataVersion>,
) -> ChuniResult<Vec<DiscoveredLayer>> {
    // Direct flat layer if it contains data.conf or canonical CHUNITHM / ChuniPort asset roots
    if path.join("data.conf").is_file()
        || path.join("music").is_dir()
        || path.join("cueFile").is_dir()
        || path.join("ddsImage").is_dir()
        || path.join("surfboard").is_dir()
        || path.join("extracted_ui_kit").is_dir()
        || path.join("extracted_audio_kit").is_dir()
    {
        return Ok(vec![scan_directory_layer(path, default_id, source_kind)?]);
    }

    // Nested multi-layer root (`data/A000` + `option/*` or `bin/option/*`)
    let nested_a000 = path.join("data").join("A000");
    let nested_opt = if path.join("option").is_dir() {
        Some(path.join("option"))
    } else if path.join("bin").join("option").is_dir() {
        Some(path.join("bin").join("option"))
    } else {
        None
    };

    if nested_a000.is_dir() || nested_opt.is_some() {
        let mut out = Vec::new();
        let mut local_base_ver = base_version.cloned();
        if nested_a000.is_dir() {
            let l = scan_directory_layer(&nested_a000, dir_layer_id(&nested_a000, "A000"), source_kind)?;
            if l.info.version.is_some() {
                local_base_ver = l.info.version.clone();
            }
            out.push(l);
        }
        if let Some(opt_root) = nested_opt {
            let mut opts = Vec::new();
            if let Ok(rd) = std::fs::read_dir(&opt_root) {
                for entry in rd.flatten() {
                    let sub = entry.path();
                    if sub.is_dir() {
                        let sub_id = dir_layer_id(&sub, &default_id);
                        if let Ok(l) = scan_directory_layer(&sub, sub_id, source_kind) {
                            opts.push(l);
                        }
                    }
                }
            }
            out.extend(sort_option_layers(opts, local_base_ver.as_ref()));
        }
        if !out.is_empty() {
            return Ok(out);
        }
    }

    // `layers/*` multi-layer pack layout
    let layers_subdir = path.join("layers");
    if layers_subdir.is_dir() {
        let mut sub_layers = Vec::new();
        if let Ok(rd) = std::fs::read_dir(&layers_subdir) {
            for entry in rd.flatten() {
                let sub = entry.path();
                if sub.is_dir() {
                    let sub_id = dir_layer_id(&sub, &default_id);
                    if let Ok(l) = scan_directory_layer(&sub, sub_id, source_kind) {
                        sub_layers.push(l);
                    }
                }
            }
        }
        if !sub_layers.is_empty() {
            return Ok(sort_option_layers(sub_layers, base_version));
        }
    }

    // Fallback: mount directory as a flat layer
    Ok(vec![scan_directory_layer(path, default_id, source_kind)?])
}

/// Discover and order all layers from `VfsMountConfig`, assigning global priority bands:
/// - Band 0 (`"base"`): `0`
/// - Band 1 (`"option"`): `1000 + idx`
/// - Band 2 (`"extra"`): `10000 + idx`
/// - Band 3 (`"chupack"`): `20000 + idx`
pub fn discover_layers(cfg: &VfsMountConfig) -> ChuniResult<Vec<DiscoveredLayer>> {
    let mut ordered: Vec<DiscoveredLayer> = Vec::new();
    let mut base_version: Option<DataVersion> = None;

    // Band 0: Base data directory (priority 0)
    if let Some(ref base_str) = cfg.base_data_dir {
        let trimmed = base_str.trim();
        if !trimmed.is_empty() {
            let base_path = resolve_base_dir(Path::new(trimmed));
            let id = dir_layer_id(&base_path, "A000");
            let mut layer = scan_directory_layer(&base_path, id, "base")?;

            // Auto-include sibling `data/{dds,surfboard,svo,acroarts,uvc,sound}/` directories
            // alongside `data/A000/` under their virtual prefixes (`dds/...`, `surfboard/...`,
            // `svo/...`, `acroarts/...`, `uvc/...`, `sound/...`), placed before A000's own files
            // so A000 or higher option/extra/chupack layers can override any asset cleanly.
            if let Some(parent) = base_path.parent() {
                let mut sibling_files: Vec<(String, FileSource)> = Vec::new();
                for dir_name in SIBLING_ASSET_DIRS {
                    let sibling_dir = parent.join(dir_name);
                    if !sibling_dir.is_dir() || sibling_dir == base_path {
                        continue;
                    }
                    for entry in WalkDir::new(&sibling_dir)
                        .follow_links(false)
                        .into_iter()
                        .flatten()
                    {
                        if !entry.file_type().is_file() {
                            continue;
                        }
                        let abs = entry.path();
                        let Ok(rel) = abs.strip_prefix(&sibling_dir) else {
                            continue;
                        };
                        let rel_str = normalize_rel_path(&rel.to_string_lossy());
                        if rel_str.is_empty() {
                            continue;
                        }
                        let virtual_path = format!("{}/{}", dir_name, rel_str);
                        if is_hygiene_excluded(&virtual_path) {
                            continue;
                        }
                        sibling_files.push((virtual_path, FileSource::Physical(abs.to_path_buf())));
                    }
                }
                if !sibling_files.is_empty() {
                    sibling_files.extend(layer.files);
                    layer.files = sibling_files;
                    layer.info.file_count = layer.files.len();
                }
            }

            layer.info.priority = 0;
            base_version = layer.info.version.clone();
            ordered.push(layer);
        }
    }

    // Band 1: Option directory subdirectories (priority 1000 + idx)
    if let Some(ref opt_str) = cfg.option_dir {
        let trimmed = opt_str.trim();
        if !trimmed.is_empty() {
            let opt_root = Path::new(trimmed);
            if opt_root.is_dir() {
                let mut opt_layers: Vec<DiscoveredLayer> = Vec::new();
                let entries = std::fs::read_dir(opt_root).map_err(|e| {
                    ChuniError::Io(format!(
                        "failed to read option_dir '{}': {}",
                        opt_root.display(),
                        e
                    ))
                })?;
                for entry in entries.flatten() {
                    let path = entry.path();
                    if path.is_dir() {
                        let id = dir_layer_id(&path, "option");
                        if let Ok(layer) = scan_directory_layer(&path, id, "option") {
                            opt_layers.push(layer);
                        }
                    }
                }
                let sorted = sort_option_layers(opt_layers, base_version.as_ref());
                for (idx, mut layer) in sorted.into_iter().enumerate() {
                    layer.info.priority = 1000 + idx as i32;
                    ordered.push(layer);
                }
            } else {
                return Err(ChuniError::NotFound(format!(
                    "option_dir not found: {}",
                    opt_root.display()
                )));
            }
        }
    }

    // Band 2: Extra explicit layers (priority 10000 + idx)
    let mut extra_prio_idx: i32 = 0;
    for (idx, extra_str) in cfg.extra_layers.iter().enumerate() {
        let trimmed = extra_str.trim();
        if trimmed.is_empty() {
            continue;
        }
        let path = Path::new(trimmed);
        let fallback_id = format!("extra_{}", idx);
        let id = dir_layer_id(path, &fallback_id);
        let layers = if path.is_file() {
            vec![scan_zip_layer(path, id, "extra")?]
        } else {
            expand_directory_entry(path, id, "extra", base_version.as_ref())?
        };
        for mut layer in layers {
            layer.info.priority = 10000 + extra_prio_idx;
            extra_prio_idx += 1;
            ordered.push(layer);
        }
    }

    // Band 3: .chupack directories or zip archives (priority 20000 + idx)
    let mut pack_prio_idx: i32 = 0;
    for (idx, pack_str) in cfg.pack_paths.iter().enumerate() {
        let trimmed = pack_str.trim();
        if trimmed.is_empty() {
            continue;
        }
        let path = Path::new(trimmed);
        if !path.exists() {
            return Err(ChuniError::NotFound(format!(
                "pack path not found: {}",
                path.display()
            )));
        }
        let fallback_id = format!("pack_{}", idx);
        let id = dir_layer_id(path, &fallback_id);
        let layers = if path.is_file() {
            vec![scan_zip_layer(path, id, "chupack")?]
        } else {
            expand_directory_entry(path, id, "chupack", base_version.as_ref())?
        };
        for mut layer in layers {
            layer.info.priority = 20000 + pack_prio_idx;
            pack_prio_idx += 1;
            ordered.push(layer);
        }
    }

    if ordered.is_empty() {
        return Err(ChuniError::InvalidArg(
            "VfsMountConfig has no layers configured (set base_data_dir, option_dir, extra_layers, or pack_paths)".to_string(),
        ));
    }

    Ok(ordered)
}

/// Compute the highest `DataVersion` across all mounted layers.
pub fn compute_effective_version(layers: &[LayerInfo]) -> DataVersion {
    let mut best: Option<&DataVersion> = None;
    for layer in layers {
        if let Some(ref v) = layer.version {
            match best {
                None => best = Some(v),
                Some(cur) => {
                    if compare_data_version(v, cur).is_gt() {
                        best = Some(v);
                    }
                }
            }
        }
    }
    best.cloned().unwrap_or_default()
}

/// Build the merged virtual file index (exact + case-insensitive lookup).
pub fn build_file_index(
    layers: &[DiscoveredLayer],
) -> (HashMap<String, FileLocation>, HashMap<String, String>) {
    let total_files: usize = layers.iter().map(|l| l.files.len()).sum();
    let mut exact: HashMap<String, FileLocation> = HashMap::with_capacity(total_files);
    let mut lower: HashMap<String, String> = HashMap::with_capacity(total_files);

    for layer in layers {
        for (rel_path, source) in &layer.files {
            let lower_key = rel_path.to_ascii_lowercase();
            if let Some(prev_exact) = lower.insert(lower_key, rel_path.clone()) {
                if prev_exact != *rel_path {
                    exact.remove(&prev_exact);
                }
            }
            exact.insert(
                rel_path.clone(),
                FileLocation {
                    layer_id: layer.info.id.clone(),
                    priority: layer.info.priority,
                    rel_path: rel_path.clone(),
                    source: source.clone(),
                },
            );
        }
    }

    (exact, lower)
}
