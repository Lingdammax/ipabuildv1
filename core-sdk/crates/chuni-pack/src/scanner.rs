use crate::manifest::{
    is_forbidden_binary_path, is_reserved_pack_path, max_version, normalize_rel_path,
    parse_data_conf, validate_safe_rel_path, version_tuple, PackMusicSummary,
};
use chuni_types::{ChuniError, ChuniResult, DataVersion};
use quick_xml::events::Event;
use quick_xml::Reader;
use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, File};
use std::io::Read;
use std::path::{Path, PathBuf};
use walkdir::WalkDir;
use zip::ZipArchive;

#[derive(Debug, Clone)]
pub enum SourceContent {
    DiskPath(PathBuf),
    ZipEntry { zip_path: PathBuf, entry_name: String },
}

#[derive(Debug, Clone)]
pub struct ResolvedSourceFile {
    pub rel_path: String,
    pub source_layer: String,
    pub content: SourceContent,
}

#[derive(Debug, Clone)]
pub struct ResolvedSourceTree {
    /// Flattened overlay map keyed by canonical pack-relative path (case-insensitively deduplicated).
    pub files: Vec<ResolvedSourceFile>,
    /// Effective maximum DataVersion discovered from all `data.conf` files in the source.
    pub effective_version: Option<DataVersion>,
    /// Per-layer `DataVersion` parsed from `data.conf` files.
    pub layer_versions: BTreeMap<String, DataVersion>,
    /// Raw `data.conf` content snapshots keyed by layer ID.
    pub data_conf_snapshots: BTreeMap<String, String>,
}

impl ResolvedSourceFile {
    pub fn read_bytes(&self) -> ChuniResult<Vec<u8>> {
        match &self.content {
            SourceContent::DiskPath(p) => Ok(fs::read(p)?),
            SourceContent::ZipEntry {
                zip_path,
                entry_name,
            } => {
                let file = File::open(zip_path)?;
                let mut archive = ZipArchive::new(file)
                    .map_err(|e| ChuniError::Parse(format!("zip open failed: {e}")))?;
                let mut entry = archive
                    .by_name(entry_name)
                    .map_err(|e| ChuniError::NotFound(format!("zip entry {entry_name}: {e}")))?;
                let mut buf = Vec::with_capacity(entry.size() as usize);
                entry.read_to_end(&mut buf)?;
                Ok(buf)
            }
        }
    }
}

#[derive(Debug, Clone)]
struct SourceLayerSpec {
    id: String,
    tier: u8, // 0 = base (data/A000), 1 = option (option/A001..A999), 2 = root overlay
    explicit_version: Option<DataVersion>,
    effective_version: DataVersion,
    files: Vec<(String, SourceContent)>, // (canonical rel_path within pack, content)
}

/// Returns true if `name` looks like a CHUNITHM layer folder (`A000`, `A001`, `A900`, `A999`, etc.).
pub fn is_layer_dir_name(name: &str) -> bool {
    let bytes = name.as_bytes();
    bytes.len() >= 4
        && (bytes[0] == b'A' || bytes[0] == b'a')
        && bytes[1..].iter().all(|b| b.is_ascii_digit())
}

pub fn normalize_layer_id(name: &str) -> String {
    name.to_ascii_uppercase()
}

fn layer_numeric_key(id: &str) -> (u32, String) {
    let num = id
        .strip_prefix('A')
        .or_else(|| id.strip_prefix('a'))
        .and_then(|s| s.parse::<u32>().ok())
        .unwrap_or(u32::MAX);
    (num, id.to_ascii_uppercase())
}

/// Discover and flatten all eligible source files from `src_path` in strict CHUNITHM layer
/// priority order (`data/A000 < option/A001..A999 < root`), explicitly excluding
/// `.exe`/`.dll`/`.asi`/`.pdb`/`.bak`/`.tmp` and `user_data/**`.
///
/// Supports:
/// - Full game tree (`data/A000` + `bin/option/A001..A999` or `option/A001..A999`)
/// - Incremental version patch dir (e.g., `v2.60` `data.conf` + `option/A999/...`)
/// - Single layer directory (`A000` or `A999`)
/// - Flat pack directory (e.g., `contracts/sample_pack` or unpacked `.chupack`)
/// - Portable `.chupack` / `.zip` archive (both flat and layered zips)
pub fn resolve_source_tree(src_path: &Path) -> ChuniResult<ResolvedSourceTree> {
    if !src_path.exists() {
        return Err(ChuniError::NotFound(format!(
            "source path does not exist: {}",
            src_path.display()
        )));
    }

    let (mut layers, mut layer_versions, mut data_conf_snapshots) = if src_path.is_file() {
        collect_zip_layers(src_path)?
    } else {
        collect_dir_layers(src_path)?
    };

    // Pass 1: Sort by natural directory order to propagate version anchors to layers without data.conf
    // (e.g. A900 has no data.conf and inherits A001's 2.50.01 version anchor, sorting above A001 by ordinal).
    layers.sort_by(|a, b| {
        a.tier
            .cmp(&b.tier)
            .then_with(|| layer_numeric_key(&a.id).cmp(&layer_numeric_key(&b.id)))
    });

    let mut running_anchor = DataVersion::default();
    for layer in &mut layers {
        if let Some(ref explicit) = layer.explicit_version {
            layer.effective_version = explicit.clone();
            if version_tuple(explicit) >= version_tuple(&running_anchor) {
                running_anchor = explicit.clone();
            }
        } else {
            layer.effective_version = running_anchor.clone();
        }
    }

    // Pass 2: Total priority sort by (tier, (VerMajor, VerMinor, VerRelease), natural_dir_key).
    layers.sort_by(|a, b| {
        a.tier
            .cmp(&b.tier)
            .then_with(|| {
                version_tuple(&a.effective_version).cmp(&version_tuple(&b.effective_version))
            })
            .then_with(|| layer_numeric_key(&a.id).cmp(&layer_numeric_key(&b.id)))
    });

    // Fold layers in strictly ascending priority order with case-insensitive path deduplication.
    let mut folded: BTreeMap<String, ResolvedSourceFile> = BTreeMap::new();
    for layer in layers {
        for (rel_path, content) in layer.files {
            // Do not include raw `data.conf` directly in the file fold; canonical `data.conf`
            // is synthesized from the merged effective_version in `import_or_upgrade` / `build_delta_pack`.
            if rel_path.eq_ignore_ascii_case("data.conf") {
                continue;
            }
            let norm_key = rel_path.to_ascii_lowercase();
            folded.insert(
                norm_key,
                ResolvedSourceFile {
                    rel_path,
                    source_layer: layer.id.clone(),
                    content,
                },
            );
        }
    }

    // Ensure consistent version snapshot ordering and pick highest version across all layers.
    let effective_version = if layer_versions.is_empty() {
        None
    } else {
        Some(max_version(layer_versions.values()))
    };

    // Sort output deterministically by canonical `rel_path`.
    let mut files: Vec<ResolvedSourceFile> = folded.into_values().collect();
    files.sort_by(|a, b| a.rel_path.cmp(&b.rel_path));

    // Keep layer_versions/data_conf_snapshots clean.
    let _ = (&mut layer_versions, &mut data_conf_snapshots);

    Ok(ResolvedSourceTree {
        files,
        effective_version,
        layer_versions,
        data_conf_snapshots,
    })
}

fn collect_zip_layers(
    zip_path: &Path,
) -> ChuniResult<(
    Vec<SourceLayerSpec>,
    BTreeMap<String, DataVersion>,
    BTreeMap<String, String>,
)> {
    let file = File::open(zip_path)?;
    let mut archive = ZipArchive::new(file)
        .map_err(|e| ChuniError::Parse(format!("failed to open archive {}: {e}", zip_path.display())))?;

    let mut grouped: BTreeMap<(u8, String), Vec<(String, String)>> = BTreeMap::new();
    let mut layer_versions: BTreeMap<String, DataVersion> = BTreeMap::new();
    let mut data_conf_snapshots: BTreeMap<String, String> = BTreeMap::new();

    for i in 0..archive.len() {
        let mut entry = archive
            .by_index(i)
            .map_err(|e| ChuniError::Parse(format!("zip entry error: {e}")))?;
        if entry.is_dir() {
            continue;
        }
        let raw_name = entry.name().to_string();
        let safe = validate_safe_rel_path(&raw_name)?;
        if is_forbidden_binary_path(&safe) || is_reserved_pack_path(&safe) {
            continue;
        }
        if safe.eq_ignore_ascii_case("manifest.json") {
            continue;
        }

        let (tier, layer_id, canonical_rel) = classify_zip_entry_path(&safe);
        if canonical_rel.is_empty() {
            continue;
        }

        if canonical_rel.eq_ignore_ascii_case("data.conf") {
            let mut text = String::new();
            if entry.read_to_string(&mut text).is_ok() {
                if let Some(ver) = parse_data_conf(&text) {
                    layer_versions.insert(layer_id.clone(), ver);
                    data_conf_snapshots.insert(layer_id.clone(), text);
                }
            }
        }

        grouped
            .entry((tier, layer_id))
            .or_default()
            .push((canonical_rel, raw_name));
    }

    let mut specs = Vec::new();
    for ((tier, id), entries) in grouped {
        let explicit_version = layer_versions.get(&id).cloned();
        let files = entries
            .into_iter()
            .map(|(rel, entry_name)| {
                (
                    rel,
                    SourceContent::ZipEntry {
                        zip_path: zip_path.to_path_buf(),
                        entry_name,
                    },
                )
            })
            .collect();
        specs.push(SourceLayerSpec {
            id,
            tier,
            explicit_version,
            effective_version: DataVersion::default(),
            files,
        });
    }

    Ok((specs, layer_versions, data_conf_snapshots))
}

fn classify_zip_entry_path(safe: &str) -> (u8, String, String) {
    let parts: Vec<&str> = safe.split('/').collect();
    if parts.len() >= 4
        && parts[0].eq_ignore_ascii_case("bin")
        && parts[1].eq_ignore_ascii_case("option")
        && is_layer_dir_name(parts[2])
    {
        return (1, normalize_layer_id(parts[2]), parts[3..].join("/"));
    }
    if parts.len() >= 3
        && parts[0].eq_ignore_ascii_case("data")
        && is_layer_dir_name(parts[1])
    {
        return (0, normalize_layer_id(parts[1]), parts[2..].join("/"));
    }
    if parts.len() >= 3
        && parts[0].eq_ignore_ascii_case("option")
        && is_layer_dir_name(parts[1])
    {
        return (1, normalize_layer_id(parts[1]), parts[2..].join("/"));
    }
    if parts.len() >= 2 && is_layer_dir_name(parts[0]) {
        let lid = normalize_layer_id(parts[0]);
        let tier = if lid == "A000" { 0 } else { 1 };
        return (tier, lid, parts[1..].join("/"));
    }
    // Support single wrapper folder around `bin/option/Axxx`, `data/Axxx`, `option/Axxx`, or `Axxx`
    if parts.len() >= 5
        && parts[1].eq_ignore_ascii_case("bin")
        && parts[2].eq_ignore_ascii_case("option")
        && is_layer_dir_name(parts[3])
    {
        return (1, normalize_layer_id(parts[3]), parts[4..].join("/"));
    }
    if parts.len() >= 4
        && parts[1].eq_ignore_ascii_case("data")
        && is_layer_dir_name(parts[2])
    {
        return (0, normalize_layer_id(parts[2]), parts[3..].join("/"));
    }
    if parts.len() >= 4
        && parts[1].eq_ignore_ascii_case("option")
        && is_layer_dir_name(parts[2])
    {
        return (1, normalize_layer_id(parts[2]), parts[3..].join("/"));
    }
    if parts.len() >= 3 && is_layer_dir_name(parts[1]) {
        let lid = normalize_layer_id(parts[1]);
        let tier = if lid == "A000" { 0 } else { 1 };
        return (tier, lid, parts[2..].join("/"));
    }
    // Flat .chupack archive (canonical paths directly at zip root)
    (0, "pack".to_string(), safe.to_string())
}

fn collect_dir_layers(
    src_dir: &Path,
) -> ChuniResult<(
    Vec<SourceLayerSpec>,
    BTreeMap<String, DataVersion>,
    BTreeMap<String, String>,
)> {
    let data_dir = src_dir.join("data");
    let option_dir = src_dir.join("option");
    let bin_option_dir = src_dir.join("bin").join("option");

    let has_layered_layout =
        data_dir.is_dir() || option_dir.is_dir() || bin_option_dir.is_dir();

    let mut specs: Vec<SourceLayerSpec> = Vec::new();
    let mut layer_versions: BTreeMap<String, DataVersion> = BTreeMap::new();
    let mut data_conf_snapshots: BTreeMap<String, String> = BTreeMap::new();

    if has_layered_layout {
        if data_dir.is_dir() {
            collect_container_layers(
                &data_dir,
                0,
                &mut specs,
                &mut layer_versions,
                &mut data_conf_snapshots,
            )?;
        }
        if option_dir.is_dir() {
            collect_container_layers(
                &option_dir,
                1,
                &mut specs,
                &mut layer_versions,
                &mut data_conf_snapshots,
            )?;
        }
        // Clean-room: ONLY scan bin/option/, NEVER walk bin/ executables!
        if bin_option_dir.is_dir() {
            collect_container_layers(
                &bin_option_dir,
                1,
                &mut specs,
                &mut layer_versions,
                &mut data_conf_snapshots,
            )?;
        }

        // Collect allowed root files (e.g. simulated v2.60 root `data.conf`, `chusan_trans.txt`, `JudgeTiming.ini`).
        let mut root_files = Vec::new();
        for entry in fs::read_dir(src_dir)? {
            let entry = entry?;
            let path = entry.path();
            if !path.is_file() {
                continue;
            }
            let Some(name) = path.file_name().and_then(|s| s.to_str()) else {
                continue;
            };
            if is_forbidden_binary_path(name)
                || is_reserved_pack_path(name)
                || name.eq_ignore_ascii_case("manifest.json")
            {
                continue;
            }
            let safe = validate_safe_rel_path(name)?;
            if safe.eq_ignore_ascii_case("data.conf") {
                if let Ok(raw) = fs::read_to_string(&path) {
                    if let Some(ver) = parse_data_conf(&raw) {
                        layer_versions.insert("root".to_string(), ver);
                        data_conf_snapshots.insert("root".to_string(), raw);
                    }
                }
            }
            root_files.push((safe, SourceContent::DiskPath(path)));
        }

        // Explicit plaintext allow-list inside `bin/` (NEVER touches .exe/.dll/.asi!).
        let bin_dir = src_dir.join("bin");
        if bin_dir.is_dir() {
            for allowed in ["chusan_trans.txt", "JudgeTiming.ini"] {
                let candidate = bin_dir.join(allowed);
                if candidate.is_file()
                    && !root_files
                        .iter()
                        .any(|(r, _)| r.eq_ignore_ascii_case(allowed))
                {
                    root_files.push((allowed.to_string(), SourceContent::DiskPath(candidate)));
                }
            }
        }

        if !root_files.is_empty() {
            specs.push(SourceLayerSpec {
                id: "root".to_string(),
                tier: 2,
                explicit_version: layer_versions.get("root").cloned(),
                effective_version: DataVersion::default(),
                files: root_files,
            });
        }
        return Ok((specs, layer_versions, data_conf_snapshots));
    }

    // Check if src_dir directly contains layer subdirs (A000/, A999/).
    let mut direct_layers = Vec::new();
    for entry in fs::read_dir(src_dir)? {
        let entry = entry?;
        if entry.path().is_dir() {
            if let Some(name) = entry.file_name().to_str() {
                if is_layer_dir_name(name) {
                    direct_layers.push((normalize_layer_id(name), entry.path()));
                }
            }
        }
    }
    if !direct_layers.is_empty() {
        for (layer_id, path) in direct_layers {
            let tier = if layer_id == "A000" { 0 } else { 1 };
            let spec = scan_single_layer_dir(
                &path,
                &layer_id,
                tier,
                None,
                &mut layer_versions,
                &mut data_conf_snapshots,
            )?;
            specs.push(spec);
        }
        // Check for root data.conf alongside direct layer subdirs.
        let root_conf = src_dir.join("data.conf");
        if root_conf.is_file() {
            if let Ok(raw) = fs::read_to_string(&root_conf) {
                if let Some(ver) = parse_data_conf(&raw) {
                    layer_versions.insert("root".to_string(), ver);
                    data_conf_snapshots.insert("root".to_string(), raw);
                }
            }
        }
        return Ok((specs, layer_versions, data_conf_snapshots));
    }

    // Single layer directory (e.g., `.../A999` or flat pack like `contracts/sample_pack` or unpacked `.chupack`).
    let dir_name = src_dir.file_name().and_then(|s| s.to_str()).unwrap_or("A000");
    let layer_id = if is_layer_dir_name(dir_name) {
        normalize_layer_id(dir_name)
    } else {
        "A000".to_string()
    };
    let tier = if layer_id == "A000" { 0 } else { 1 };
    let spec = scan_single_layer_dir(
        src_dir,
        &layer_id,
        tier,
        None,
        &mut layer_versions,
        &mut data_conf_snapshots,
    )?;
    specs.push(spec);

    Ok((specs, layer_versions, data_conf_snapshots))
}

fn collect_container_layers(
    container_dir: &Path,
    tier: u8,
    specs: &mut Vec<SourceLayerSpec>,
    layer_versions: &mut BTreeMap<String, DataVersion>,
    data_conf_snapshots: &mut BTreeMap<String, String>,
) -> ChuniResult<()> {
    for entry in fs::read_dir(container_dir)? {
        let entry = entry?;
        let path = entry.path();
        if !path.is_dir() {
            continue;
        }
        let Some(name) = path.file_name().and_then(|s| s.to_str()) else {
            continue;
        };
        if is_layer_dir_name(name) {
            let layer_id = normalize_layer_id(name);
            let spec = scan_single_layer_dir(
                &path,
                &layer_id,
                tier,
                None,
                layer_versions,
                data_conf_snapshots,
            )?;
            specs.push(spec);
        } else if tier == 0 {
            // Preserve shared data subdirectories such as `data/dds/` -> `dds/...` and `data/sound/` -> `sound/...`.
            let prefix = normalize_rel_path(name);
            let spec = scan_single_layer_dir(
                &path,
                &format!("data_{prefix}"),
                tier,
                Some(&prefix),
                layer_versions,
                data_conf_snapshots,
            )?;
            specs.push(spec);
        } else {
            let spec = scan_single_layer_dir(
                &path,
                name,
                tier,
                None,
                layer_versions,
                data_conf_snapshots,
            )?;
            specs.push(spec);
        }
    }
    Ok(())
}

fn scan_single_layer_dir(
    layer_dir: &Path,
    layer_id: &str,
    tier: u8,
    rel_prefix: Option<&str>,
    layer_versions: &mut BTreeMap<String, DataVersion>,
    data_conf_snapshots: &mut BTreeMap<String, String>,
) -> ChuniResult<SourceLayerSpec> {
    let mut files = Vec::new();
    for entry in WalkDir::new(layer_dir).follow_links(false) {
        let entry = entry.map_err(|e| ChuniError::Io(e.to_string()))?;
        if !entry.file_type().is_file() {
            continue;
        }
        let path = entry.path();
        let rel = path
            .strip_prefix(layer_dir)
            .map_err(|e| ChuniError::Io(e.to_string()))?;
        let safe = validate_safe_rel_path(&rel.to_string_lossy())?;
        if is_forbidden_binary_path(&safe)
            || is_reserved_pack_path(&safe)
            || safe.eq_ignore_ascii_case("manifest.json")
        {
            continue;
        }
        if rel_prefix.is_none() && safe.eq_ignore_ascii_case("data.conf") {
            if let Ok(raw) = fs::read_to_string(path) {
                if let Some(ver) = parse_data_conf(&raw) {
                    layer_versions.insert(layer_id.to_string(), ver);
                    data_conf_snapshots.insert(layer_id.to_string(), raw);
                }
            }
        }
        let mapped_rel = match rel_prefix {
            Some(pfx) if !pfx.is_empty() => format!("{pfx}/{safe}"),
            _ => safe,
        };
        files.push((mapped_rel, SourceContent::DiskPath(path.to_path_buf())));
    }

    Ok(SourceLayerSpec {
        id: layer_id.to_string(),
        tier,
        explicit_version: layer_versions.get(layer_id).cloned(),
        effective_version: DataVersion::default(),
        files,
    })
}

/// Scan all `Music.xml` files present in an unpacked `.chupack` directory.
/// Excludes songs whose `<disableFlag>` is `true` from active `music_count`
/// (while returning all parsed summaries in the map so callers can inspect disabled entries too).
pub fn scan_pack_music_catalog(
    pack_dir: &Path,
    file_entries: &BTreeMap<String, crate::manifest::PackFileEntry>,
) -> ChuniResult<BTreeMap<i32, PackMusicSummary>> {
    let mut catalog: BTreeMap<i32, PackMusicSummary> = BTreeMap::new();
    let mut music_xml_keys: BTreeSet<&String> = BTreeSet::new();
    for rel in file_entries.keys() {
        let lower = rel.to_ascii_lowercase();
        if lower.ends_with("/music.xml") || lower == "music.xml" {
            music_xml_keys.insert(rel);
        }
    }

    for rel in music_xml_keys {
        let abs = pack_dir.join(rel);
        let raw = fs::read_to_string(&abs)?;
        let source_layer = file_entries
            .get(rel)
            .map(|e| e.source_layer.as_str())
            .unwrap_or("pack");
        let summary = parse_music_xml_summary(&raw, source_layer, rel)?;
        catalog.insert(summary.id, summary);
    }

    Ok(catalog)
}

/// Lenient, zero-panic streaming parser for `Music.xml` metadata (tolerates unknown future tags in v2.60/v3.00+).
pub fn parse_music_xml_summary(
    xml: &str,
    source_layer: &str,
    music_xml_rel_path: &str,
) -> ChuniResult<PackMusicSummary> {
    let mut reader = Reader::from_str(xml);
    reader.config_mut().trim_text(true);

    let mut path_stack: Vec<String> = Vec::new();
    let mut music_id: Option<i32> = None;
    let mut data_name_fallback_id: Option<i32> = None;
    let mut name = String::new();
    let mut artist = String::new();
    let mut disabled = false;
    let mut jaket_file: Option<String> = None;
    let mut chart_paths: Vec<String> = Vec::new();
    let mut master_constant: Option<f64> = None;

    let mut cur_fumen_type_id: Option<i32> = None;
    let mut cur_fumen_enable = false;
    let mut cur_fumen_file: Option<String> = None;
    let mut cur_fumen_level: u32 = 0;
    let mut cur_fumen_decimal: u32 = 0;

    let mut buf = Vec::new();
    let parent_dir = Path::new(music_xml_rel_path)
        .parent()
        .map(|p| normalize_rel_path(&p.to_string_lossy()))
        .unwrap_or_default();

    loop {
        match reader.read_event_into(&mut buf) {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.name().as_ref()).to_string();
                if tag == "MusicFumenData" {
                    cur_fumen_type_id = None;
                    cur_fumen_enable = false;
                    cur_fumen_file = None;
                    cur_fumen_level = 0;
                    cur_fumen_decimal = 0;
                }
                path_stack.push(tag);
            }
            Ok(Event::End(e)) => {
                let tag = String::from_utf8_lossy(e.name().as_ref()).to_string();
                if tag == "MusicFumenData" && cur_fumen_enable {
                    if let Some(ref fname) = cur_fumen_file {
                        if !fname.is_empty() {
                            let rel = if parent_dir.is_empty() {
                                fname.clone()
                            } else {
                                format!("{parent_dir}/{fname}")
                            };
                            chart_paths.push(rel);
                        }
                    }
                    if cur_fumen_type_id == Some(3) && cur_fumen_level > 0 {
                        master_constant =
                            Some(cur_fumen_level as f64 + (cur_fumen_decimal as f64 / 100.0));
                    }
                }
                path_stack.pop();
            }
            Ok(Event::Text(e)) => {
                let text = e
                    .unescape()
                    .map_err(|err| ChuniError::Parse(format!("xml unescape error: {err}")))?
                    .trim()
                    .to_string();
                if text.is_empty() {
                    buf.clear();
                    continue;
                }
                let joined = path_stack.join("/");
                match joined.as_str() {
                    "MusicData/dataName" => {
                        let digits: String = text.chars().filter(|c| c.is_ascii_digit()).collect();
                        if let Ok(id) = digits.parse::<i32>() {
                            data_name_fallback_id = Some(id);
                        }
                    }
                    "MusicData/name/id" => {
                        if let Ok(id) = text.parse::<i32>() {
                            music_id = Some(id);
                        }
                    }
                    "MusicData/name/str" => name = text,
                    "MusicData/artistName/str" => artist = text,
                    "MusicData/disableFlag" => disabled = text.eq_ignore_ascii_case("true"),
                    "MusicData/jaketFile/path" => {
                        let rel = if parent_dir.is_empty() {
                            text
                        } else {
                            format!("{parent_dir}/{text}")
                        };
                        jaket_file = Some(rel);
                    }
                    "MusicData/fumens/MusicFumenData/type/id" => {
                        cur_fumen_type_id = text.parse::<i32>().ok();
                    }
                    "MusicData/fumens/MusicFumenData/enable" => {
                        cur_fumen_enable = text.eq_ignore_ascii_case("true");
                    }
                    "MusicData/fumens/MusicFumenData/file/path" => {
                        cur_fumen_file = Some(text);
                    }
                    "MusicData/fumens/MusicFumenData/level" => {
                        cur_fumen_level = text.parse::<u32>().unwrap_or(0);
                    }
                    "MusicData/fumens/MusicFumenData/levelDecimal" => {
                        cur_fumen_decimal = text.parse::<u32>().unwrap_or(0);
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) => break,
            Err(e) => {
                return Err(ChuniError::Parse(format!(
                    "failed to parse Music.xml ({music_xml_rel_path}): {e}"
                )));
            }
            _ => {}
        }
        buf.clear();
    }

    let id = music_id.or(data_name_fallback_id).ok_or_else(|| {
        ChuniError::Parse(format!(
            "Music.xml missing <name><id>: {music_xml_rel_path}"
        ))
    })?;

    Ok(PackMusicSummary {
        id,
        name,
        artist,
        disabled,
        source_layer: source_layer.to_string(),
        music_xml_rel_path: music_xml_rel_path.to_string(),
        jaket_rel_path: jaket_file,
        chart_rel_paths: chart_paths,
        master_constant,
    })
}
