//! Cross-version incremental `.chupack` builder, upgrader & lossless score migration.
//! Aligned with `specs/vfs_ffi_arch.md` Section 5 and `chuni-net` SQLite offline store.
//! Owned by `neon-packer`.

pub mod manifest;
pub mod mobile;
pub mod scanner;
pub mod user_data;

pub use chuni_types::*;
pub use manifest::{
    format_data_conf, load_pack_manifest, md5_bytes, parse_data_conf, BasePackSummary,
    DeltaPackReport, MobilePackAssetCounts, PackFileEntry, PackHeader, PackManifest,
    PackMusicSummary, PackProgress, PackVerifyReport, UserDataFileHash, UserDataSnapshot,
    DELTA_MANIFEST_FILENAME, PACK_FORMAT_VERSION, PACK_HEADER_FILENAME, PACK_HEADER_MAX_BYTES,
    PACK_MANIFEST_FILENAME, USER_DATA_DIRNAME,
};
pub use mobile::{
    build_mobile_authentic_pack, build_mobile_delta_pack, discover_base_chupacks,
    MobileDeltaConfig, MobileDeltaReport, MobilePackConfig, MobilePackReport, DEFAULT_DIST_DIR,
    DEFAULT_OGG_CACHE_DIR, DUMMY_STAGE_DDS_MD5,
};
pub use scanner::{resolve_source_tree, scan_pack_music_catalog, ResolvedSourceTree};
pub use user_data::{inspect_user_data, validate_user_data_integrity, verify_user_data_preserved};

use manifest::{
    atomic_stream_copy, atomic_write_bytes, atomic_write_json, is_forbidden_binary_path,
    is_version_nonzero, max_version, normalize_rel_path, now_unix_ms, sha256_bytes, sha256_file,
    sha256_reader, validate_safe_rel_path, write_progress,
};
use scanner::{ResolvedSourceFile, SourceContent};
use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, File};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use walkdir::WalkDir;
use zip::write::SimpleFileOptions;
use zip::{CompressionMethod, ZipArchive, ZipWriter};

/// Incrementally import or upgrade an installed `.chupack` directory from `src_path`.
///
/// - Flattens multi-layer game sources (`data/A000` < `option/A001..A999` / `bin/option/A001..A999` < root),
///   single version patch directories (e.g. `v2.60` `data.conf` + `option/A999`), or `.chupack`/`.zip` archives
///   into a directly `LayeredVfs`-mountable pack directory.
/// - Performs streaming SHA-256 three-way incremental sync (`added` / `updated` / `unchanged`),
///   retaining untouched files from previous base versions.
/// - Explicitly excludes `.exe`/`.dll`/`.asi`/`.pdb`/`.bak`/`.tmp` and never touches `user_data/`.
/// - Atomically writes `progress_json_path`, `data.conf`, and `pack_manifest.json` via `.tmp` -> rename.
/// - Verifies 100% lossless byte-for-byte & record-count preservation of `dst_pack_dir/user_data/`.
pub fn import_or_upgrade(
    src_path: &Path,
    dst_pack_dir: &Path,
    progress_json_path: Option<&Path>,
) -> ChuniResult<PackUpgradeReport> {
    let res = import_or_upgrade_inner(src_path, dst_pack_dir, progress_json_path);
    if let Err(ref err) = res {
        let _ = write_progress(
            progress_json_path,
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

fn import_or_upgrade_inner(
    src_path: &Path,
    dst_pack_dir: &Path,
    progress_json_path: Option<&Path>,
) -> ChuniResult<PackUpgradeReport> {
    if !src_path.exists() {
        return Err(ChuniError::NotFound(format!(
            "source path does not exist: {}",
            src_path.display()
        )));
    }
    fs::create_dir_all(dst_pack_dir)?;

    // 1. Pre-upgrade user_data protection snapshot.
    let user_before = inspect_user_data(dst_pack_dir)?;

    // 2. Load existing pack manifest (or fallback to existing data.conf) for incremental diffing.
    let existing_manifest = load_pack_manifest(dst_pack_dir)?;
    let previous_version = existing_manifest
        .as_ref()
        .map(|m| m.effective_version.clone())
        .filter(is_version_nonzero)
        .or_else(|| {
            fs::read_to_string(dst_pack_dir.join("data.conf"))
                .ok()
                .and_then(|s| parse_data_conf(&s))
        });

    let existing_files: BTreeMap<String, PackFileEntry> = existing_manifest
        .as_ref()
        .map(|m| m.files.clone())
        .unwrap_or_default();

    let mut layer_versions = existing_manifest
        .as_ref()
        .map(|m| m.layer_versions.clone())
        .unwrap_or_default();
    let mut data_conf_snapshots = existing_manifest
        .as_ref()
        .map(|m| m.data_conf_snapshots.clone())
        .unwrap_or_default();

    write_progress(
        progress_json_path,
        "scanning",
        0,
        0,
        0,
        0,
        0,
        None,
        None,
    )?;

    // 3. Discover and flatten source layers in priority order.
    let src_tree = resolve_source_tree(src_path)?;
    for (k, v) in src_tree.layer_versions {
        layer_versions.insert(k, v);
    }
    for (k, v) in src_tree.data_conf_snapshots {
        data_conf_snapshots.insert(k, v);
    }

    let mut version_candidates: Vec<&DataVersion> = Vec::new();
    if let Some(ref pv) = previous_version {
        version_candidates.push(pv);
    }
    if let Some(ref sv) = src_tree.effective_version {
        version_candidates.push(sv);
    }
    for lv in layer_versions.values() {
        version_candidates.push(lv);
    }
    let new_version = max_version(version_candidates);

    let total_files = src_tree.files.len();
    write_progress(
        progress_json_path,
        "copying",
        0,
        total_files,
        0,
        0,
        0,
        None,
        None,
    )?;

    // Retain all pre-existing files still present on disk (incremental retention rule).
    let mut merged_files: BTreeMap<String, PackFileEntry> = BTreeMap::new();
    let mut norm_to_canonical: BTreeMap<String, String> = BTreeMap::new();
    for (rel, entry) in &existing_files {
        if !is_forbidden_binary_path(rel) && dst_pack_dir.join(rel).is_file() {
            merged_files.insert(rel.clone(), entry.clone());
            norm_to_canonical.insert(rel.to_ascii_lowercase(), rel.clone());
        }
    }

    let mut seen_norm_keys: BTreeSet<String> = BTreeSet::new();
    let mut added_files = 0usize;
    let mut updated_files = 0usize;
    let mut unchanged_files = 0usize;

    let mut zip_archive = if src_path.is_file() {
        Some(
            ZipArchive::new(File::open(src_path)?)
                .map_err(|e| ChuniError::Parse(format!("failed to open archive: {e}")))?,
        )
    } else {
        None
    };

    let report_stride = if total_files <= 64 { 1 } else { 32 };

    // 4. Three-way streaming incremental apply.
    for (idx, item) in src_tree.files.iter().enumerate() {
        let norm_key = item.rel_path.to_ascii_lowercase();
        seen_norm_keys.insert(norm_key.clone());

        // Resolve canonical key case-insensitively to prevent duplicate entries across OSes.
        let prev_key = norm_to_canonical.get(&norm_key).cloned();
        let prev_entry = prev_key.as_ref().and_then(|k| merged_files.get(k)).cloned();
        let dst_file = dst_pack_dir.join(&item.rel_path);

        match &item.content {
            SourceContent::DiskPath(src_file) => {
                let (src_sha, src_size) = sha256_file(src_file)?;
                let unchanged = prev_entry.as_ref().is_some_and(|e| {
                    e.sha256 == src_sha
                        && e.size == src_size
                        && dst_file
                            .metadata()
                            .map(|m| m.is_file() && m.len() == src_size)
                            .unwrap_or(false)
                });

                if unchanged {
                    unchanged_files += 1;
                } else {
                    if let Some(ref old_k) = prev_key {
                        if old_k != &item.rel_path {
                            merged_files.remove(old_k);
                        }
                        updated_files += 1;
                    } else {
                        added_files += 1;
                    }
                    let mut reader = File::open(src_file)?;
                    let (written_sha, written_size) = atomic_stream_copy(&mut reader, &dst_file)?;
                    merged_files.insert(
                        item.rel_path.clone(),
                        PackFileEntry {
                            rel_path: item.rel_path.clone(),
                            sha256: written_sha,
                            size: written_size,
                            source_layer: item.source_layer.clone(),
                        },
                    );
                    norm_to_canonical.insert(norm_key, item.rel_path.clone());
                }
            }
            SourceContent::ZipEntry { entry_name, .. } => {
                let archive = zip_archive
                    .as_mut()
                    .ok_or_else(|| ChuniError::Internal("zip archive handle missing".to_string()))?;
                let mut entry = archive
                    .by_name(entry_name)
                    .map_err(|e| ChuniError::NotFound(format!("zip entry {entry_name}: {e}")))?;
                let mut data = Vec::with_capacity(entry.size() as usize);
                entry.read_to_end(&mut data)?;

                let src_sha = sha256_bytes(&data);
                let src_size = data.len() as u64;
                let unchanged = prev_entry.as_ref().is_some_and(|e| {
                    e.sha256 == src_sha
                        && e.size == src_size
                        && dst_file
                            .metadata()
                            .map(|m| m.is_file() && m.len() == src_size)
                            .unwrap_or(false)
                });

                if unchanged {
                    unchanged_files += 1;
                } else {
                    if let Some(ref old_k) = prev_key {
                        if old_k != &item.rel_path {
                            merged_files.remove(old_k);
                        }
                        updated_files += 1;
                    } else {
                        added_files += 1;
                    }
                    atomic_write_bytes(&dst_file, &data)?;
                    merged_files.insert(
                        item.rel_path.clone(),
                        PackFileEntry {
                            rel_path: item.rel_path.clone(),
                            sha256: src_sha,
                            size: src_size,
                            source_layer: item.source_layer.clone(),
                        },
                    );
                    norm_to_canonical.insert(norm_key, item.rel_path.clone());
                }
            }
        }

        let processed = idx + 1;
        if processed % report_stride == 0 || processed == total_files {
            write_progress(
                progress_json_path,
                "copying",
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

    // 5. Synthesize/update canonical `data.conf` at pack root reflecting `new_version`.
    if is_version_nonzero(&new_version) {
        seen_norm_keys.insert("data.conf".to_string());
        let data_conf_text = format_data_conf(&new_version);
        let data_conf_bytes = data_conf_text.as_bytes();
        let data_conf_sha = sha256_bytes(data_conf_bytes);
        let data_conf_size = data_conf_bytes.len() as u64;
        let data_conf_path = dst_pack_dir.join("data.conf");

        let prev_conf = merged_files.get("data.conf");
        let conf_unchanged = prev_conf.is_some_and(|e| {
            e.sha256 == data_conf_sha
                && e.size == data_conf_size
                && data_conf_path.is_file()
        });

        if conf_unchanged {
            unchanged_files += 1;
        } else {
            if prev_conf.is_some() {
                updated_files += 1;
            } else {
                added_files += 1;
            }
            atomic_write_bytes(&data_conf_path, data_conf_bytes)?;
            let source_layer = layer_versions
                .iter()
                .rev()
                .find(|(_, v)| *v == &new_version)
                .map(|(k, _)| k.clone())
                .unwrap_or_else(|| "root".to_string());
            merged_files.insert(
                "data.conf".to_string(),
                PackFileEntry {
                    rel_path: "data.conf".to_string(),
                    sha256: data_conf_sha,
                    size: data_conf_size,
                    source_layer,
                },
            );
        }
    }

    // Count untouched files retained from previous base layers.
    for rel in merged_files.keys() {
        if !seen_norm_keys.contains(&rel.to_ascii_lowercase()) {
            unchanged_files += 1;
        }
    }

    write_progress(
        progress_json_path,
        "verifying",
        total_files,
        total_files,
        added_files,
        updated_files,
        unchanged_files,
        None,
        None,
    )?;

    // 6. Verify real LayeredVfs mountability & compute active song count.
    let vfs_cfg = VfsMountConfig {
        pack_paths: vec![dst_pack_dir.to_string_lossy().to_string()],
        ..Default::default()
    };
    let music_count = match chuni_vfs::LayeredVfs::mount(vfs_cfg) {
        Ok(vfs) => vfs.version_info().music_count,
        Err(_) => {
            let catalog = scan_pack_music_catalog(dst_pack_dir, &merged_files)?;
            catalog.values().filter(|m| !m.disabled).count()
        }
    };

    let manifest = PackManifest {
        format_version: PACK_FORMAT_VERSION,
        pack_kind: "full".to_string(),
        mobile_authentic: false,
        requires_base: Some(false),
        audio_codec: None,
        asset_counts: None,
        previous_version: previous_version.clone(),
        effective_version: new_version.clone(),
        base_packs: None,
        layer_versions,
        data_conf_snapshots,
        audio_source_hashes: None,
        generated_at_ms: now_unix_ms(),
        music_count,
        files: merged_files,
    };

    let manifest_path = dst_pack_dir.join(PACK_MANIFEST_FILENAME);
    atomic_write_json(&manifest_path, &manifest)?;

    // 7. Post-upgrade user_data integrity verification (100% lossless guarantee).
    let user_after = verify_user_data_preserved(dst_pack_dir, &user_before)?;

    write_progress(
        progress_json_path,
        "completed",
        total_files,
        total_files,
        added_files,
        updated_files,
        unchanged_files,
        None,
        None,
    )?;

    Ok(PackUpgradeReport {
        src_path: src_path.to_string_lossy().to_string(),
        dst_pack_dir: dst_pack_dir.to_string_lossy().to_string(),
        previous_version,
        new_version,
        added_files,
        updated_files,
        unchanged_files,
        music_count,
        preserved_user_records: user_after.total_records,
        pack_manifest_path: manifest_path.to_string_lossy().to_string(),
    })
}

/// Build an incremental `.chupack` zip archive containing ONLY files added or modified
/// in `src_path` relative to `base_path` (`pack_manifest.json`, unpacked dir, or `.chupack` archive).
pub fn build_delta_pack(
    base_path: &Path,
    src_path: &Path,
    out_archive: &Path,
    progress_json_path: Option<&Path>,
) -> ChuniResult<DeltaPackReport> {
    if !base_path.exists() {
        return Err(ChuniError::NotFound(format!(
            "base path does not exist: {}",
            base_path.display()
        )));
    }
    if !src_path.exists() {
        return Err(ChuniError::NotFound(format!(
            "source path does not exist: {}",
            src_path.display()
        )));
    }

    write_progress(
        progress_json_path,
        "scanning",
        0,
        0,
        0,
        0,
        0,
        None,
        None,
    )?;
    let (base_version, base_files) = load_base_index(base_path)?;
    let base_by_norm: BTreeMap<String, &PackFileEntry> = base_files
        .values()
        .map(|e| (e.rel_path.to_ascii_lowercase(), e))
        .collect();

    let src_tree = resolve_source_tree(src_path)?;
    let total_files = src_tree.files.len();

    let mut ver_candidates: Vec<&DataVersion> = Vec::new();
    if let Some(ref bv) = base_version {
        ver_candidates.push(bv);
    }
    if let Some(ref sv) = src_tree.effective_version {
        ver_candidates.push(sv);
    }
    let new_version = max_version(ver_candidates);

    let mut src_zip = if src_path.is_file() {
        Some(
            ZipArchive::new(File::open(src_path)?)
                .map_err(|e| ChuniError::Parse(format!("failed to open src zip: {e}")))?,
        )
    } else {
        None
    };

    let tmp_out = make_archive_temp_path(out_archive)?;
    let mut added_files = 0usize;
    let mut updated_files = 0usize;
    let mut unchanged_files = 0usize;
    let mut delta_entries: BTreeMap<String, PackFileEntry> = BTreeMap::new();

    let zip_result = (|| -> ChuniResult<()> {
        let out_file = File::create(&tmp_out)?;
        let mut writer = ZipWriter::new(out_file);
        let stride = if total_files <= 64 { 1 } else { 32 };

        for (idx, item) in src_tree.files.iter().enumerate() {
            let bytes = read_resolved_bytes(item, src_zip.as_mut())?;
            let sha = sha256_bytes(&bytes);
            let size = bytes.len() as u64;
            let norm_key = item.rel_path.to_ascii_lowercase();

            let unchanged = base_by_norm
                .get(&norm_key)
                .is_some_and(|e| e.sha256 == sha && e.size == size);

            if unchanged {
                unchanged_files += 1;
            } else {
                if base_by_norm.contains_key(&norm_key) {
                    updated_files += 1;
                } else {
                    added_files += 1;
                }
                let opts = zip_options_for_path(&item.rel_path);
                writer
                    .start_file(&item.rel_path, opts)
                    .map_err(|e| ChuniError::Io(format!("zip start_file failed: {e}")))?;
                writer.write_all(&bytes)?;
                delta_entries.insert(
                    item.rel_path.clone(),
                    PackFileEntry {
                        rel_path: item.rel_path.clone(),
                        sha256: sha,
                        size,
                        source_layer: item.source_layer.clone(),
                    },
                );
            }

            let processed = idx + 1;
            if processed % stride == 0 || processed == total_files {
                write_progress(
                    progress_json_path,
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

        // Include canonical `data.conf` in delta zip if version changed or differs from base.
        if is_version_nonzero(&new_version) {
            let conf_text = format_data_conf(&new_version);
            let conf_bytes = conf_text.as_bytes();
            let conf_sha = sha256_bytes(conf_bytes);
            let conf_size = conf_bytes.len() as u64;
            let conf_unchanged = base_by_norm
                .get("data.conf")
                .is_some_and(|e| e.sha256 == conf_sha && e.size == conf_size);
            if conf_unchanged {
                unchanged_files += 1;
            } else {
                if base_by_norm.contains_key("data.conf") {
                    updated_files += 1;
                } else {
                    added_files += 1;
                }
                let opts = zip_options_for_path("data.conf");
                writer
                    .start_file("data.conf", opts)
                    .map_err(|e| ChuniError::Io(format!("zip start_file data.conf failed: {e}")))?;
                writer.write_all(conf_bytes)?;
                delta_entries.insert(
                    "data.conf".to_string(),
                    PackFileEntry {
                        rel_path: "data.conf".to_string(),
                        sha256: conf_sha,
                        size: conf_size,
                        source_layer: "root".to_string(),
                    },
                );
            }
        }

        let delta_manifest = PackManifest {
            format_version: PACK_FORMAT_VERSION,
            pack_kind: "delta".to_string(),
            mobile_authentic: false,
            requires_base: Some(true),
            audio_codec: None,
            asset_counts: None,
            previous_version: base_version.clone(),
            effective_version: new_version.clone(),
            base_packs: None,
            layer_versions: src_tree.layer_versions.clone(),
            data_conf_snapshots: src_tree.data_conf_snapshots.clone(),
            audio_source_hashes: None,
            generated_at_ms: now_unix_ms(),
            music_count: 0,
            files: delta_entries.clone(),
        };
        let header_bytes = PackHeader::from_manifest(&delta_manifest).to_compact_json_bytes()?;
        writer
            .start_file(
                PACK_HEADER_FILENAME,
                zip_options_for_path(PACK_HEADER_FILENAME),
            )
            .map_err(|e| ChuniError::Io(format!("zip start_file pack_header failed: {e}")))?;
        writer.write_all(&header_bytes)?;
        let manifest_bytes = serde_json::to_vec_pretty(&delta_manifest)
            .map_err(|e| ChuniError::Internal(format!("manifest serialize failed: {e}")))?;
        let opts = zip_options_for_path(PACK_MANIFEST_FILENAME);
        writer
            .start_file(PACK_MANIFEST_FILENAME, opts)
            .map_err(|e| ChuniError::Io(format!("zip start_file manifest failed: {e}")))?;
        writer.write_all(&manifest_bytes)?;
        let mut file = writer
            .finish()
            .map_err(|e| ChuniError::Io(format!("zip finish failed: {e}")))?;
        file.flush()?;
        Ok(())
    })();

    if let Err(e) = zip_result {
        let _ = fs::remove_file(&tmp_out);
        return Err(e);
    }

    if let Err(e) = rename_replace_archive(&tmp_out, out_archive) {
        let _ = fs::remove_file(&tmp_out);
        return Err(ChuniError::Io(e.to_string()));
    }

    let archive_size_bytes = fs::metadata(out_archive).map(|m| m.len()).unwrap_or(0);
    write_progress(
        progress_json_path,
        "completed",
        total_files,
        total_files,
        added_files,
        updated_files,
        unchanged_files,
        None,
        None,
    )?;

    Ok(DeltaPackReport {
        base_path: base_path.to_string_lossy().to_string(),
        src_path: src_path.to_string_lossy().to_string(),
        out_archive_path: out_archive.to_string_lossy().to_string(),
        base_version,
        new_version,
        added_files,
        updated_files,
        unchanged_files,
        archived_files: delta_entries.len(),
        archive_size_bytes,
    })
}

/// Export an entire unpacked `pack_dir` (excluding `user_data/`) as a portable `.chupack` zip archive.
pub fn export_pack_archive(
    pack_dir: &Path,
    out_archive: &Path,
    progress_json_path: Option<&Path>,
) -> ChuniResult<DeltaPackReport> {
    if !pack_dir.is_dir() {
        return Err(ChuniError::NotFound(format!(
            "pack directory does not exist: {}",
            pack_dir.display()
        )));
    }
    let src_tree = resolve_source_tree(pack_dir)?;
    let new_version = src_tree.effective_version.clone().unwrap_or_default();
    let total_files = src_tree.files.len();

    write_progress(
        progress_json_path,
        "packing",
        0,
        total_files,
        0,
        0,
        0,
        None,
        None,
    )?;

    let tmp_out = make_archive_temp_path(out_archive)?;
    let mut archived_entries: BTreeMap<String, PackFileEntry> = BTreeMap::new();

    let zip_result = (|| -> ChuniResult<()> {
        let out_file = File::create(&tmp_out)?;
        let mut writer = ZipWriter::new(out_file);

        for (idx, item) in src_tree.files.iter().enumerate() {
            let bytes = item.read_bytes()?;
            let sha = sha256_bytes(&bytes);
            let size = bytes.len() as u64;
            let opts = zip_options_for_path(&item.rel_path);
            writer
                .start_file(&item.rel_path, opts)
                .map_err(|e| ChuniError::Io(format!("zip start_file failed: {e}")))?;
            writer.write_all(&bytes)?;
            archived_entries.insert(
                item.rel_path.clone(),
                PackFileEntry {
                    rel_path: item.rel_path.clone(),
                    sha256: sha,
                    size,
                    source_layer: item.source_layer.clone(),
                },
            );
            write_progress(
                progress_json_path,
                "packing",
                idx + 1,
                total_files,
                archived_entries.len(),
                0,
                0,
                Some(item.rel_path.clone()),
                None,
            )?;
        }

        if is_version_nonzero(&new_version) {
            let conf_text = format_data_conf(&new_version);
            let conf_bytes = conf_text.as_bytes();
            let conf_sha = sha256_bytes(conf_bytes);
            let conf_size = conf_bytes.len() as u64;
            writer
                .start_file("data.conf", zip_options_for_path("data.conf"))
                .map_err(|e| ChuniError::Io(format!("zip start_file data.conf failed: {e}")))?;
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

        let manifest = PackManifest {
            format_version: PACK_FORMAT_VERSION,
            pack_kind: "full".to_string(),
            mobile_authentic: false,
            requires_base: Some(false),
            audio_codec: None,
            asset_counts: None,
            previous_version: None,
            effective_version: new_version.clone(),
            base_packs: None,
            layer_versions: src_tree.layer_versions.clone(),
            data_conf_snapshots: src_tree.data_conf_snapshots.clone(),
            audio_source_hashes: None,
            generated_at_ms: now_unix_ms(),
            music_count: 0,
            files: archived_entries.clone(),
        };
        let header_bytes = PackHeader::from_manifest(&manifest).to_compact_json_bytes()?;
        writer
            .start_file(
                PACK_HEADER_FILENAME,
                zip_options_for_path(PACK_HEADER_FILENAME),
            )
            .map_err(|e| ChuniError::Io(format!("zip start_file pack_header failed: {e}")))?;
        writer.write_all(&header_bytes)?;
        let manifest_bytes = serde_json::to_vec_pretty(&manifest)
            .map_err(|e| ChuniError::Internal(format!("manifest serialize failed: {e}")))?;
        writer
            .start_file(
                PACK_MANIFEST_FILENAME,
                zip_options_for_path(PACK_MANIFEST_FILENAME),
            )
            .map_err(|e| ChuniError::Io(format!("zip start_file failed: {e}")))?;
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
    if let Err(e) = rename_replace_archive(&tmp_out, out_archive) {
        let _ = fs::remove_file(&tmp_out);
        return Err(ChuniError::Io(e.to_string()));
    }

    let archive_size_bytes = fs::metadata(out_archive).map(|m| m.len()).unwrap_or(0);
    write_progress(
        progress_json_path,
        "completed",
        total_files,
        total_files,
        archived_entries.len(),
        0,
        0,
        None,
        None,
    )?;

    Ok(DeltaPackReport {
        base_path: String::new(),
        src_path: pack_dir.to_string_lossy().to_string(),
        out_archive_path: out_archive.to_string_lossy().to_string(),
        base_version: None,
        new_version,
        added_files: archived_entries.len(),
        updated_files: 0,
        unchanged_files: 0,
        archived_files: archived_entries.len(),
        archive_size_bytes,
    })
}

/// Verify SHA-256 integrity, forbidden binary absence, `data.conf` / `Music.xml` loadability,
/// and `user_data/` integrity for an unpacked `pack_dir` or `.chupack` archive.
pub fn verify_pack(pack_path: &Path) -> ChuniResult<PackVerifyReport> {
    verify_pack_with_bases(pack_path, &[])
}

/// Verify SHA-256 integrity of `pack_path` AND (when `base_paths` is non-empty) jointly mount
/// `[...base_paths, pack_path]` via `LayeredVfs::mount` to validate version bump, effective
/// song count, chart readability, and audio readability across the merged stack.
pub fn verify_pack_with_bases(
    pack_path: &Path,
    base_paths: &[PathBuf],
) -> ChuniResult<PackVerifyReport> {
    if !pack_path.exists() {
        return Err(ChuniError::NotFound(format!(
            "pack path does not exist: {}",
            pack_path.display()
        )));
    }
    if pack_path.is_file() {
        return verify_archive_pack(pack_path, base_paths);
    }
    verify_dir_pack(pack_path, base_paths)
}

fn verify_dir_pack(pack_dir: &Path, base_paths: &[PathBuf]) -> ChuniResult<PackVerifyReport> {
    let mut errors = Vec::new();
    let mut warnings = Vec::new();
    let mut missing_files = Vec::new();
    let mut corrupted_files = Vec::new();
    let mut forbidden_files = Vec::new();
    let base_path_strings: Vec<String> = base_paths
        .iter()
        .map(|p| p.to_string_lossy().to_string())
        .collect();

    let manifest = match load_pack_manifest(pack_dir)? {
        Some(m) => m,
        None => {
            return Ok(PackVerifyReport {
                pack_path: pack_dir.to_string_lossy().to_string(),
                base_paths: base_path_strings,
                ok: false,
                effective_version: DataVersion::default(),
                manifest_file_count: 0,
                verified_files: 0,
                missing_files: vec![PACK_MANIFEST_FILENAME.to_string()],
                corrupted_files,
                forbidden_files,
                music_count: 0,
                verified_delta_songs: None,
                verified_delta_charts: None,
                verified_delta_audio: None,
                preserved_user_records: 0,
                user_data_ok: true,
                errors: vec![format!(
                    "missing {} in {}",
                    PACK_MANIFEST_FILENAME,
                    pack_dir.display()
                )],
                warnings,
            });
        }
    };

    let mut verified_files = 0usize;
    for (rel, entry) in &manifest.files {
        if is_forbidden_binary_path(rel) {
            forbidden_files.push(rel.clone());
            errors.push(format!("forbidden binary listed in manifest: {rel}"));
            continue;
        }
        let abs = pack_dir.join(rel);
        if !abs.is_file() {
            missing_files.push(rel.clone());
            errors.push(format!("missing file: {rel}"));
            continue;
        }
        match sha256_file(&abs) {
            Ok((sha, size)) => {
                if sha != entry.sha256 || size != entry.size {
                    corrupted_files.push(rel.clone());
                    errors.push(format!(
                        "checksum mismatch for {rel}: expected {} ({} B), got {} ({} B)",
                        entry.sha256, entry.size, sha, size
                    ));
                } else {
                    verified_files += 1;
                }
            }
            Err(e) => {
                corrupted_files.push(rel.clone());
                errors.push(format!("failed to read {rel}: {e}"));
            }
        }
    }

    // Check disk for any stray forbidden binaries.
    for entry in WalkDir::new(pack_dir).follow_links(false) {
        let Ok(entry) = entry else { continue };
        if !entry.file_type().is_file() {
            continue;
        }
        let Ok(rel) = entry.path().strip_prefix(pack_dir) else {
            continue;
        };
        let norm = normalize_rel_path(&rel.to_string_lossy());
        if is_forbidden_binary_path(&norm) && !forbidden_files.contains(&norm) {
            forbidden_files.push(norm.clone());
            errors.push(format!("forbidden binary present on disk: {norm}"));
        }
    }

    // Verify canonical `data.conf` matches manifest `effective_version`.
    let root_conf = pack_dir.join("data.conf");
    if root_conf.is_file() {
        if let Ok(raw) = fs::read_to_string(&root_conf) {
            match parse_data_conf(&raw) {
                Some(ver) if ver != manifest.effective_version => {
                    warnings.push(format!(
                        "data.conf version {} differs from manifest effective_version {}",
                        ver.as_semver_string(),
                        manifest.effective_version.as_semver_string()
                    ));
                }
                None => errors.push("data.conf exists but failed to parse".to_string()),
                _ => {}
            }
        }
    }

    // Verify Music.xml loadability, chart presence, and real LayeredVfs::mount compatibility.
    let mut music_count = match scan_pack_music_catalog(pack_dir, &manifest.files) {
        Ok(catalog) => {
            for song in catalog.values() {
                if song.disabled {
                    continue;
                }
                for chart_rel in &song.chart_rel_paths {
                    if !pack_dir.join(chart_rel).is_file() {
                        warnings.push(format!(
                            "music {} references missing chart: {}",
                            song.id, chart_rel
                        ));
                    }
                }
            }
            catalog.values().filter(|m| !m.disabled).count()
        }
        Err(e) => {
            errors.push(format!("Music.xml loadability check failed: {e}"));
            0
        }
    };

    let mut verified_delta_songs = None;
    let mut verified_delta_charts = None;
    let mut verified_delta_audio = None;

    if !base_paths.is_empty() {
        let joint = run_joint_vfs_verification(
            pack_dir,
            base_paths,
            &manifest,
            &mut errors,
            &mut warnings,
        );
        if let Some((mc, vs, vc, va)) = joint {
            music_count = mc;
            verified_delta_songs = Some(vs);
            verified_delta_charts = Some(vc);
            verified_delta_audio = Some(va);
        }
    } else {
        let vfs_cfg = VfsMountConfig {
            pack_paths: vec![pack_dir.to_string_lossy().to_string()],
            ..Default::default()
        };
        match chuni_vfs::LayeredVfs::mount(vfs_cfg) {
            Ok(vfs) => {
                let info = vfs.version_info();
                music_count = info.music_count;
                if is_version_nonzero(&manifest.effective_version)
                    && info.effective_version != manifest.effective_version
                {
                    warnings.push(format!(
                        "LayeredVfs effective_version {} differs from manifest {}",
                        info.effective_version.as_semver_string(),
                        manifest.effective_version.as_semver_string()
                    ));
                }
            }
            Err(e) => {
                errors.push(format!("LayeredVfs mount verification failed: {e}"));
            }
        }
    }

    // Verify user_data integrity (SQLite PRAGMA integrity_check + JSON parse).
    let (user_snap, user_errs) = validate_user_data_integrity(pack_dir)?;
    let user_data_ok = user_errs.is_empty();
    for ue in user_errs {
        errors.push(ue);
    }

    let ok = errors.is_empty();
    Ok(PackVerifyReport {
        pack_path: pack_dir.to_string_lossy().to_string(),
        base_paths: base_path_strings,
        ok,
        effective_version: manifest.effective_version,
        manifest_file_count: manifest.files.len(),
        verified_files,
        missing_files,
        corrupted_files,
        forbidden_files,
        music_count,
        verified_delta_songs,
        verified_delta_charts,
        verified_delta_audio,
        preserved_user_records: user_snap.total_records,
        user_data_ok,
        errors,
        warnings,
    })
}

fn verify_archive_pack(archive_path: &Path, base_paths: &[PathBuf]) -> ChuniResult<PackVerifyReport> {
    let f = File::open(archive_path)?;
    let mut archive = ZipArchive::new(f)
        .map_err(|e| ChuniError::Parse(format!("failed to open zip archive: {e}")))?;

    let mut errors = Vec::new();
    let mut warnings = Vec::new();
    let mut missing_files = Vec::new();
    let mut corrupted_files = Vec::new();
    let mut forbidden_files = Vec::new();
    let base_path_strings: Vec<String> = base_paths
        .iter()
        .map(|p| p.to_string_lossy().to_string())
        .collect();

    let mut entry_hashes: BTreeMap<String, (String, u64)> = BTreeMap::new();
    let mut pack_manifest: Option<PackManifest> = None;
    let mut pack_header: Option<(PackHeader, usize)> = None;

    for i in 0..archive.len() {
        let mut entry = archive
            .by_index(i)
            .map_err(|e| ChuniError::Parse(format!("zip read error: {e}")))?;
        if entry.is_dir() {
            continue;
        }
        let safe = validate_safe_rel_path(entry.name())?;
        if is_forbidden_binary_path(&safe) {
            forbidden_files.push(safe.clone());
            errors.push(format!("forbidden binary in archive: {safe}"));
        }
        if safe == PACK_MANIFEST_FILENAME || safe == DELTA_MANIFEST_FILENAME {
            let mut buf = Vec::with_capacity(entry.size() as usize);
            entry.read_to_end(&mut buf)?;
            pack_manifest = serde_json::from_slice(&buf).ok();
        } else if safe == PACK_HEADER_FILENAME {
            let mut buf = Vec::with_capacity(entry.size() as usize);
            entry.read_to_end(&mut buf)?;
            match serde_json::from_slice::<PackHeader>(&buf) {
                Ok(hdr) => pack_header = Some((hdr, buf.len())),
                Err(e) => errors.push(format!("invalid {PACK_HEADER_FILENAME}: {e}")),
            }
        } else {
            let (sha, size) = sha256_reader(&mut entry)?;
            entry_hashes.insert(safe, (sha, size));
        }
    }

    drop(archive);

    let (effective_version, expected_files, pack_kind, manifest_music_count, manifest_opt) =
        match pack_manifest {
            Some(pm) => {
                let ev = pm.effective_version.clone();
                let ef = pm.files.clone();
                let pk = pm.pack_kind.clone();
                let mc = pm.music_count;
                (ev, ef, pk, mc, Some(pm))
            }
            None => {
                errors.push("archive missing pack_manifest.json".to_string());
                (
                    DataVersion::default(),
                    BTreeMap::new(),
                    "unknown".to_string(),
                    0,
                    None,
                )
            }
        };

    if let Some((ref hdr, hdr_len)) = pack_header {
        if hdr_len >= PACK_HEADER_MAX_BYTES {
            errors.push(format!(
                "{PACK_HEADER_FILENAME} size ({hdr_len} bytes) exceeds limit ({PACK_HEADER_MAX_BYTES} bytes)"
            ));
        }
        if hdr.effective_version != effective_version {
            errors.push(format!(
                "{PACK_HEADER_FILENAME} effective_version {} differs from manifest {}",
                hdr.effective_version.as_semver_string(),
                effective_version.as_semver_string()
            ));
        }
        if hdr.pack_kind != pack_kind {
            errors.push(format!(
                "{PACK_HEADER_FILENAME} pack_kind '{}' differs from manifest '{}'",
                hdr.pack_kind, pack_kind
            ));
        }
    } else if pack_kind == "mobile_delta" {
        errors.push(format!("mobile_delta archive missing {PACK_HEADER_FILENAME}"));
    }

    let mut verified_files = 0usize;
    for (rel, expected) in &expected_files {
        match entry_hashes.get(rel) {
            None => {
                missing_files.push(rel.clone());
                errors.push(format!("archive missing listed file: {rel}"));
            }
            Some((sha, size)) => {
                if sha != &expected.sha256 || *size != expected.size {
                    corrupted_files.push(rel.clone());
                    errors.push(format!("archive checksum mismatch: {rel}"));
                } else {
                    verified_files += 1;
                }
            }
        }
    }

    let mut music_count = manifest_music_count;
    let mut verified_delta_songs = None;
    let mut verified_delta_charts = None;
    let mut verified_delta_audio = None;

    if errors.is_empty() {
        if !base_paths.is_empty() {
            if let Some(ref pm) = manifest_opt {
                if let Some((mc, vs, vc, va)) = run_joint_vfs_verification(
                    archive_path,
                    base_paths,
                    pm,
                    &mut errors,
                    &mut warnings,
                ) {
                    music_count = mc;
                    verified_delta_songs = Some(vs);
                    verified_delta_charts = Some(vc);
                    verified_delta_audio = Some(va);
                }
            }
        } else if pack_kind != "delta" && pack_kind != "mobile_delta" {
            let vfs_cfg = VfsMountConfig {
                pack_paths: vec![archive_path.to_string_lossy().to_string()],
                ..Default::default()
            };
            match chuni_vfs::LayeredVfs::mount(vfs_cfg) {
                Ok(vfs) => {
                    let info = vfs.version_info();
                    music_count = info.music_count;
                    if is_version_nonzero(&effective_version)
                        && info.effective_version != effective_version
                    {
                        warnings.push(format!(
                            "LayeredVfs effective_version {} differs from archive manifest {}",
                            info.effective_version.as_semver_string(),
                            effective_version.as_semver_string()
                        ));
                    }
                }
                Err(e) => {
                    errors.push(format!("LayeredVfs archive mount verification failed: {e}"));
                }
            }
        }
    }

    let ok = errors.is_empty();
    Ok(PackVerifyReport {
        pack_path: archive_path.to_string_lossy().to_string(),
        base_paths: base_path_strings,
        ok,
        effective_version,
        manifest_file_count: expected_files.len(),
        verified_files,
        missing_files,
        corrupted_files,
        forbidden_files,
        music_count,
        verified_delta_songs,
        verified_delta_charts,
        verified_delta_audio,
        preserved_user_records: 0,
        user_data_ok: true,
        errors,
        warnings,
    })
}

fn run_joint_vfs_verification(
    pack_path: &Path,
    base_paths: &[PathBuf],
    manifest: &PackManifest,
    errors: &mut Vec<String>,
    warnings: &mut Vec<String>,
) -> Option<(usize, usize, usize, usize)> {
    for bp in base_paths {
        if !bp.exists() {
            errors.push(format!("base pack path does not exist: {}", bp.display()));
            return None;
        }
    }

    let mut all_pack_paths: Vec<String> = base_paths
        .iter()
        .map(|p| p.to_string_lossy().to_string())
        .collect();
    all_pack_paths.push(pack_path.to_string_lossy().to_string());

    let vfs_cfg = VfsMountConfig {
        pack_paths: all_pack_paths,
        ..Default::default()
    };

    let vfs = match chuni_vfs::LayeredVfs::mount(vfs_cfg) {
        Ok(v) => v,
        Err(e) => {
            errors.push(format!("joint LayeredVfs mount verification failed: {e}"));
            return None;
        }
    };

    let info = vfs.version_info();
    if is_version_nonzero(&manifest.effective_version)
        && info.effective_version != manifest.effective_version
    {
        errors.push(format!(
            "joint LayeredVfs effective_version {} differs from delta manifest {}",
            info.effective_version.as_semver_string(),
            manifest.effective_version.as_semver_string()
        ));
    }
    if let Some(ref prev) = manifest.previous_version {
        if is_version_nonzero(prev)
            && manifest::version_tuple(&info.effective_version) < manifest::version_tuple(prev)
        {
            errors.push(format!(
                "joint LayeredVfs effective_version {} regressed below previous_version {}",
                info.effective_version.as_semver_string(),
                prev.as_semver_string()
            ));
        }
    }

    let mut verified_songs = 0usize;
    let mut verified_charts = 0usize;
    let mut verified_audio = 0usize;
    let mut checked_cue_ids: BTreeSet<i32> = BTreeSet::new();

    // 1. Validate every Music.xml touched by the delta pack (new songs, updated ULTIMA, or disabled songs)
    for rel in manifest.files.keys() {
        let lower = rel.to_ascii_lowercase();
        if !lower.starts_with("music/") || !lower.ends_with("/music.xml") {
            continue;
        }
        let xml_bytes = match vfs.read_bytes(rel) {
            Ok(b) => b,
            Err(e) => {
                errors.push(format!("failed to read delta Music.xml '{rel}' from joint VFS: {e}"));
                continue;
            }
        };
        let xml_text = String::from_utf8_lossy(&xml_bytes);
        let summary = match scanner::parse_music_xml_summary(&xml_text, "delta", rel) {
            Ok(s) => s,
            Err(e) => {
                errors.push(format!("failed to parse delta Music.xml '{rel}': {e}"));
                continue;
            }
        };

        if summary.disabled {
            if vfs.get_music(summary.id).is_some() {
                errors.push(format!(
                    "disabled delta song music_id={} ({rel}) is still active in joint VFS",
                    summary.id
                ));
            } else {
                verified_songs += 1;
            }
            continue;
        }

        let Some(song) = vfs.get_music(summary.id) else {
            errors.push(format!(
                "delta song music_id={} ({rel}) missing from joint VFS catalog",
                summary.id
            ));
            continue;
        };

        // Verify ALL enabled charts for this song (both new delta charts and unchanged Base charts!)
        for chart in &song.charts {
            if !chart.enabled || chart.chart_rel_path.is_empty() {
                continue;
            }
            match vfs.read_bytes(&chart.chart_rel_path) {
                Ok(bytes) if !bytes.is_empty() => {
                    verified_charts += 1;
                }
                Ok(_) => {
                    errors.push(format!(
                        "song music_id={} chart '{}' is empty in joint VFS",
                        song.id, chart.chart_rel_path
                    ));
                }
                Err(e) => {
                    errors.push(format!(
                        "song music_id={} chart '{}' unreadable in joint VFS: {e}",
                        song.id, chart.chart_rel_path
                    ));
                }
            }
        }

        // Verify jacket presence if declared
        if !song.jaket_rel_path.is_empty() && !vfs.exists(&song.jaket_rel_path) {
            if manifest.pack_kind == "mobile_delta" {
                errors.push(format!(
                    "song music_id={} jacket '{}' missing in joint VFS",
                    song.id, song.jaket_rel_path
                ));
            } else {
                warnings.push(format!(
                    "song music_id={} jacket '{}' missing in joint VFS",
                    song.id, song.jaket_rel_path
                ));
            }
        }

        // Verify cue & playable audio readability across Base + Delta
        if checked_cue_ids.insert(song.cue_id) {
            if let Some(cue) = vfs.get_cue(song.cue_id) {
                let candidate_audio = derive_cue_audio_candidates(&cue);
                let found_audio = candidate_audio.iter().any(|p| vfs.exists(p));
                if !found_audio && manifest.pack_kind == "mobile_delta" {
                    errors.push(format!(
                        "song music_id={} cue_id={} has no readable audio file in joint VFS (checked {:?})",
                        song.id, song.cue_id, candidate_audio
                    ));
                }
            } else if manifest.pack_kind == "mobile_delta" {
                errors.push(format!(
                    "song music_id={} references cue_id={} missing from joint VFS",
                    song.id, song.cue_id
                ));
            }
        }

        verified_songs += 1;
    }

    // 2. Validate every `.ogg` audio file introduced by the delta pack via symphonia header probe
    let tmp_ogg_path = std::env::temp_dir().join(format!(
        "chuni_verify_ogg_{}_{}.ogg",
        std::process::id(),
        now_unix_ms()
    ));
    for rel in manifest.files.keys() {
        let lower = rel.to_ascii_lowercase();
        if !lower.starts_with("cuefile/") || !lower.ends_with(".ogg") {
            continue;
        }
        match vfs.read_bytes(rel) {
            Ok(bytes) => {
                if bytes.len() < 64 || &bytes[..4] != b"OggS" {
                    errors.push(format!("delta audio '{rel}' is not a valid Ogg container"));
                    continue;
                }
                if fs::write(&tmp_ogg_path, &bytes).is_ok() {
                    if chuni_media_audio::validate_ogg_file(&tmp_ogg_path).is_none() {
                        errors.push(format!(
                            "delta audio '{rel}' failed symphonia Vorbis validation"
                        ));
                        continue;
                    }
                }
                verified_audio += 1;
            }
            Err(e) => {
                errors.push(format!("failed to read delta audio '{rel}' from joint VFS: {e}"));
            }
        }
    }
    let _ = fs::remove_file(&tmp_ogg_path);

    Some((info.music_count, verified_songs, verified_charts, verified_audio))
}

fn derive_cue_audio_candidates(cue: &CueFileEntry) -> Vec<String> {
    let mut out = Vec::new();
    for raw in [&cue.awb_rel_path, &cue.acb_rel_path] {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            continue;
        }
        let norm = normalize_rel_path(trimmed);
        if let Some((stem, _)) = norm.rsplit_once('.') {
            for ext in ["ogg", "oga", "wav", "flac", "mp3"] {
                let cand = format!("{stem}.{ext}");
                if !out.contains(&cand) {
                    out.push(cand);
                }
            }
        }
        if !out.contains(&norm) {
            out.push(norm);
        }
    }
    out
}

/// Convenience helper: load the merged music catalog from an unpacked `.chupack` directory.
pub fn load_pack_music_catalog(pack_dir: &Path) -> ChuniResult<BTreeMap<i32, PackMusicSummary>> {
    let manifest = load_pack_manifest(pack_dir)?.ok_or_else(|| {
        ChuniError::NotFound(format!(
            "pack_manifest.json not found in {}",
            pack_dir.display()
        ))
    })?;
    scan_pack_music_catalog(pack_dir, &manifest.files)
}

fn load_base_index(
    base_path: &Path,
) -> ChuniResult<(Option<DataVersion>, BTreeMap<String, PackFileEntry>)> {
    if base_path.is_file() {
        let lower = base_path.to_string_lossy().to_ascii_lowercase();
        if lower.ends_with(".json") {
            let raw = fs::read_to_string(base_path)?;
            let pm: PackManifest = serde_json::from_str(&raw).map_err(|e| {
                ChuniError::Parse(format!(
                    "failed to parse base manifest {}: {e}",
                    base_path.display()
                ))
            })?;
            return Ok((Some(pm.effective_version), pm.files));
        }
        // `.chupack` / `.zip` archive base
        let mut archive = ZipArchive::new(File::open(base_path)?)
            .map_err(|e| ChuniError::Parse(format!("base zip open failed: {e}")))?;
        if let Ok(mut entry) = archive.by_name(PACK_MANIFEST_FILENAME) {
            let mut s = String::new();
            entry.read_to_string(&mut s)?;
            let pm: PackManifest = serde_json::from_str(&s)
                .map_err(|e| ChuniError::Parse(format!("base pack_manifest parse: {e}")))?;
            return Ok((Some(pm.effective_version), pm.files));
        }
        drop(archive);
        let tree = resolve_source_tree(base_path)?;
        return hash_resolved_tree(base_path, &tree);
    }

    if let Some(pm) = load_pack_manifest(base_path)? {
        return Ok((Some(pm.effective_version), pm.files));
    }
    let tree = resolve_source_tree(base_path)?;
    hash_resolved_tree(base_path, &tree)
}

fn hash_resolved_tree(
    src_path: &Path,
    tree: &ResolvedSourceTree,
) -> ChuniResult<(Option<DataVersion>, BTreeMap<String, PackFileEntry>)> {
    let mut zip = if src_path.is_file() {
        Some(
            ZipArchive::new(File::open(src_path)?)
                .map_err(|e| ChuniError::Parse(format!("zip open failed: {e}")))?,
        )
    } else {
        None
    };

    let mut files = BTreeMap::new();
    for item in &tree.files {
        let bytes = read_resolved_bytes(item, zip.as_mut())?;
        let sha = sha256_bytes(&bytes);
        let size = bytes.len() as u64;
        files.insert(
            item.rel_path.clone(),
            PackFileEntry {
                rel_path: item.rel_path.clone(),
                sha256: sha,
                size,
                source_layer: item.source_layer.clone(),
            },
        );
    }
    if let Some(ref ver) = tree.effective_version {
        let conf_text = format_data_conf(ver);
        let conf_bytes = conf_text.as_bytes();
        files.insert(
            "data.conf".to_string(),
            PackFileEntry {
                rel_path: "data.conf".to_string(),
                sha256: sha256_bytes(conf_bytes),
                size: conf_bytes.len() as u64,
                source_layer: "root".to_string(),
            },
        );
    }
    Ok((tree.effective_version.clone(), files))
}

fn read_resolved_bytes(
    item: &ResolvedSourceFile,
    zip: Option<&mut ZipArchive<File>>,
) -> ChuniResult<Vec<u8>> {
    match &item.content {
        SourceContent::DiskPath(p) => Ok(fs::read(p)?),
        SourceContent::ZipEntry { entry_name, .. } => {
            if let Some(archive) = zip {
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

pub(crate) fn zip_options_for_path(rel_path: &str) -> SimpleFileOptions {
    let lower = rel_path.to_ascii_lowercase();
    let is_stored = lower.ends_with(".ogg")
        || lower.ends_with(".oga")
        || lower.ends_with(".mp3")
        || lower.ends_with(".flac")
        || lower.ends_with(".m4a")
        || lower.ends_with(".awb")
        || lower.ends_with(".acb")
        || lower.ends_with(".png")
        || lower.ends_with(".webp")
        || lower.ends_with(".jpg")
        || lower.ends_with(".jpeg");
    let opts = SimpleFileOptions::default()
        .large_file(true)
        .unix_permissions(0o644);
    if is_stored {
        opts.compression_method(CompressionMethod::Stored)
    } else {
        opts.compression_method(CompressionMethod::Deflated)
            .compression_level(Some(6))
    }
}

pub(crate) fn make_archive_temp_path(out_archive: &Path) -> ChuniResult<PathBuf> {
    let parent = out_archive
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent)?;
    let fname = out_archive
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("pack.chupack");
    Ok(parent.join(format!(".{fname}.{}.tmp", std::process::id())))
}

pub(crate) fn rename_replace_archive(tmp: &Path, dst: &Path) -> std::io::Result<()> {
    match fs::rename(tmp, dst) {
        Ok(()) => Ok(()),
        Err(first_err) => {
            if dst.exists() {
                let _ = fs::remove_file(dst);
                fs::rename(tmp, dst).or(Err(first_err))
            } else {
                Err(first_err)
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use rusqlite::Connection;
    use tempfile::tempdir;

    fn make_data_conf(major: u32, minor: u32, release: u32) -> String {
        format!(
            "# data.conf\n[Version]\nName = CHUNITHM\nVerMajor = {major}\nVerMinor = {minor}\nVerRelease = {release}\n"
        )
    }

    fn make_music_xml(
        id: i32,
        title: &str,
        artist: &str,
        master_lv: u32,
        master_dec: u32,
    ) -> String {
        format!(
            r#"<?xml version="1.0" encoding="utf-8"?>
<MusicData>
  <dataName>music{id:04}</dataName>
  <disableFlag>false</disableFlag>
  <name>
    <id>{id}</id>
    <str>{title}</str>
    <data />
  </name>
  <artistName>
    <id>{id}</id>
    <str>{artist}</str>
    <data />
  </artistName>
  <jaketFile>
    <path>CHU_UI_Jacket_{id:04}.dds</path>
  </jaketFile>
  <fumens>
    <MusicFumenData>
      <type><id>3</id><str>Master</str><data>MASTER</data></type>
      <enable>true</enable>
      <file><path>{id:04}_03.c2s</path></file>
      <level>{master_lv}</level>
      <levelDecimal>{master_dec}</levelDecimal>
    </MusicFumenData>
  </fumens>
  <futureV260ExperimentalTag>tolerated_zero_panic</futureV260ExperimentalTag>
</MusicData>
"#
        )
    }

    fn write_test_file(root: &Path, rel: &str, content: &[u8]) {
        let p = root.join(rel);
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(p, content).unwrap();
    }

    /// Critical acceptance test:
    /// Construct v2.50 initial pack + write user scores (`chuni_offline.db` using `chuni-net`'s `user_music_best` schema + `scores.json`)
    /// -> construct simulated v2.60 major version `data.conf` + incremental `option/A999` (new song + overridden song)
    /// -> call `import_or_upgrade`
    /// -> verify:
    ///    1. Zero-code-change automatic version upgrade detection from `2.50.00` to `2.60.00`
    ///    2. Canonical `<dst_pack>/data.conf` upgraded to `2.60.00` (directly mountable by `LayeredVfs`)
    ///    3. New song in `option/A999` takes effect at canonical `music/music9001/Music.xml`
    ///    4. Layered override of existing song in `option/A999` takes effect (`music/music0003/Music.xml` updated, `source_layer == "A999"`)
    ///    5. Untouched v2.50 song (`music/music0018/Music.xml`) retained without rewrite (`unchanged_files`)
    ///    6. Pre-existing user scores in `user_data/` (SQLite + JSON) are 100% losslessly preserved!
    ///    7. Progress JSON written atomically and reaches 100% completed
    ///    8. `verify_pack` passes with `ok == true`
    #[test]
    fn test_v250_to_v260_upgrade_with_layer_override_and_lossless_user_scores() {
        let tmp = tempdir().unwrap();
        let src_v250 = tmp.path().join("src_v250");
        let src_v260 = tmp.path().join("src_v260");
        let dst_pack = tmp.path().join("pack_dir");
        let progress_v250 = tmp.path().join("progress_v250.json");
        let progress_v260 = tmp.path().join("progress_v260.json");

        // --- 1. Build v2.50 source (data/A000 + forbidden binaries to ignore) ---
        write_test_file(
            &src_v250,
            "data/A000/data.conf",
            make_data_conf(2, 50, 0).as_bytes(),
        );
        write_test_file(
            &src_v250,
            "data/A000/music/music0003/Music.xml",
            make_music_xml(3, "B.B.K.K.B.K.K.", "nora2r", 12, 50).as_bytes(),
        );
        write_test_file(
            &src_v250,
            "data/A000/music/music0003/0003_03.c2s",
            b"VERSION\t1.13.00\n",
        );
        write_test_file(
            &src_v250,
            "data/A000/music/music0018/Music.xml",
            make_music_xml(18, "Senbonzakura", "KurousaP", 11, 80).as_bytes(),
        );
        write_test_file(
            &src_v250,
            "data/A000/music/music0018/0018_03.c2s",
            b"VERSION\t1.13.00\n",
        );
        // Forbidden binaries inside source MUST be ignored!
        write_test_file(&src_v250, "bin/chusanApp.exe", b"MZ_FAKE_EXE");
        write_test_file(&src_v250, "bin/segatools.dll", b"MZ_FAKE_DLL");
        write_test_file(&src_v250, "data/A000/hack.asi", b"FAKE_ASI");
        write_test_file(&src_v250, "data/A000/debug.pdb", b"FAKE_PDB");
        write_test_file(&src_v250, "data/A000/old.bak", b"FAKE_BAK");

        let report_v250 = import_or_upgrade(&src_v250, &dst_pack, Some(&progress_v250)).unwrap();
        assert_eq!(report_v250.previous_version, None);
        assert_eq!(report_v250.new_version.as_semver_string(), "2.50.00");
        assert_eq!(report_v250.music_count, 2);
        assert_eq!(report_v250.added_files, 5); // 4 music files + canonical data.conf
        assert_eq!(report_v250.updated_files, 0);
        // Canonical flattened paths directly mountable by LayeredVfs
        assert!(dst_pack.join("data.conf").is_file());
        assert!(dst_pack.join("music/music0003/Music.xml").is_file());
        assert!(!dst_pack.join("bin/chusanApp.exe").exists());
        assert!(!dst_pack.join("hack.asi").exists());
        assert!(!dst_pack.join("debug.pdb").exists());
        assert!(!dst_pack.join("old.bak").exists());

        // Re-running import on identical v2.50 skips 100% of files
        let report_idem = import_or_upgrade(&src_v250, &dst_pack, None).unwrap();
        assert_eq!(report_idem.added_files, 0);
        assert_eq!(report_idem.updated_files, 0);
        assert_eq!(report_idem.unchanged_files, 5);

        // --- 2. Write local user score archives (chuni-net SQLite schema + JSON) ---
        let user_dir = dst_pack.join("user_data");
        fs::create_dir_all(&user_dir).unwrap();
        let db_path = user_dir.join("chuni_offline.db");
        {
            let conn = Connection::open(&db_path).unwrap();
            conn.execute_batch(
                "CREATE TABLE user_music_best (
                    card_id TEXT NOT NULL,
                    music_id INTEGER NOT NULL,
                    diff_idx INTEGER NOT NULL,
                    high_score INTEGER NOT NULL,
                    max_combo INTEGER NOT NULL,
                    is_cleared INTEGER NOT NULL,
                    is_full_combo INTEGER NOT NULL,
                    is_all_justice INTEGER NOT NULL,
                    PRIMARY KEY (card_id, music_id, diff_idx)
                 );
                 INSERT INTO user_music_best VALUES ('0077B0F971829381', 3, 3, 1008500, 1200, 1, 1, 0);
                 INSERT INTO user_music_best VALUES ('0077B0F971829381', 18, 3, 1009900, 1500, 1, 1, 1);",
            )
            .unwrap();
        }
        let scores_json_path = user_dir.join("scores.json");
        let scores_json_content = serde_json::json!({
            "scores": [
                { "music_id": 3, "diff_idx": 3, "score": 1008500, "rank": "SSS" }
            ]
        });
        fs::write(
            &scores_json_path,
            serde_json::to_vec_pretty(&scores_json_content).unwrap(),
        )
        .unwrap();

        let (db_sha_before, _) = sha256_file(&db_path).unwrap();
        let (json_sha_before, _) = sha256_file(&scores_json_path).unwrap();

        // --- 3. Construct simulated v2.60 major upgrade (root data.conf + option/A999) ---
        write_test_file(&src_v260, "data.conf", make_data_conf(2, 60, 0).as_bytes());
        // New song music9001 in option/A999
        write_test_file(
            &src_v260,
            "option/A999/music/music9001/Music.xml",
            make_music_xml(9001, "V260 Future Anthem", "ChuniPort", 15, 40).as_bytes(),
        );
        write_test_file(
            &src_v260,
            "option/A999/music/music9001/9001_03.c2s",
            b"VERSION\t1.15.00\n",
        );
        // Layered override of existing song music0003 (re-charted constant 12.50 -> 13.10!)
        write_test_file(
            &src_v260,
            "option/A999/music/music0003/Music.xml",
            make_music_xml(3, "B.B.K.K.B.K.K. [v2.60]", "nora2r", 13, 10).as_bytes(),
        );
        write_test_file(
            &src_v260,
            "option/A999/music/music0003/0003_03.c2s",
            b"VERSION\t1.15.00\n# v2.60 override chart\n",
        );

        // --- 4. Execute zero-code-change cross-version upgrade ---
        let report_v260 = import_or_upgrade(&src_v260, &dst_pack, Some(&progress_v260)).unwrap();

        assert_eq!(
            report_v260
                .previous_version
                .as_ref()
                .unwrap()
                .as_semver_string(),
            "2.50.00"
        );
        assert_eq!(report_v260.new_version.as_semver_string(), "2.60.00");
        assert_eq!(report_v260.added_files, 2); // music9001 XML + c2s
        assert_eq!(report_v260.updated_files, 3); // music0003 XML + c2s + canonical data.conf
        assert_eq!(report_v260.unchanged_files, 2); // music0018 XML + c2s untouched!
        assert_eq!(report_v260.music_count, 3);
        assert_eq!(report_v260.preserved_user_records, 3); // 2 SQLite rows + 1 JSON record

        // Verify canonical data.conf updated on disk
        let conf_ver = parse_data_conf(&fs::read_to_string(dst_pack.join("data.conf")).unwrap())
            .expect("canonical data.conf missing");
        assert_eq!(conf_ver.as_semver_string(), "2.60.00");

        // Verify layered catalog merge: new song active + overridden song updated!
        let catalog = load_pack_music_catalog(&dst_pack).unwrap();
        assert_eq!(catalog.len(), 3);
        let song_9001 = catalog.get(&9001).expect("new v2.60 song missing");
        assert_eq!(song_9001.name, "V260 Future Anthem");
        assert_eq!(song_9001.source_layer, "A999");
        assert_eq!(song_9001.master_constant, Some(15.4));

        let song_3 = catalog.get(&3).expect("overridden song 3 missing");
        assert_eq!(song_3.name, "B.B.K.K.B.K.K. [v2.60]");
        assert_eq!(song_3.source_layer, "A999");
        assert_eq!(song_3.master_constant, Some(13.1));

        let song_18 = catalog.get(&18).expect("original song 18 missing");
        assert_eq!(song_18.source_layer, "A000");

        // Verify 100% lossless byte-for-byte preservation of SQLite & JSON user scores!
        let (db_sha_after, _) = sha256_file(&db_path).unwrap();
        let (json_sha_after, _) = sha256_file(&scores_json_path).unwrap();
        assert_eq!(db_sha_before, db_sha_after);
        assert_eq!(json_sha_before, json_sha_after);

        let conn = Connection::open(&db_path).unwrap();
        let score_18: i64 = conn
            .query_row(
                "SELECT high_score FROM user_music_best WHERE music_id = 18 AND diff_idx = 3",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(score_18, 1009900);

        // Verify progress JSON reached 100% with Section 5.5 fields
        let prog: PackProgress =
            serde_json::from_str(&fs::read_to_string(&progress_v260).unwrap()).unwrap();
        assert_eq!(prog.stage, "completed");
        assert_eq!(prog.percent, 100.0);
        assert_eq!(prog.processed_files, prog.total_files);
        assert_eq!(prog.added_files, 2);
        assert_eq!(prog.updated_files, 3);
        assert_eq!(prog.unchanged_files, 2);
        assert_eq!(prog.error, None);

        // Verify pack passes full SHA-256, LayeredVfs::mount, & SQLite integrity verification
        let verify = verify_pack(&dst_pack).unwrap();
        assert!(verify.ok, "verify errors: {:?}", verify.errors);
        assert_eq!(verify.effective_version.as_semver_string(), "2.60.00");
        assert_eq!(verify.verified_files, 7);
        assert_eq!(verify.music_count, 3);
        assert_eq!(verify.preserved_user_records, 3);
        assert!(verify.user_data_ok);

        // Mount upgraded pack directly with real chuni_vfs::LayeredVfs!
        let vfs = chuni_vfs::LayeredVfs::mount(VfsMountConfig {
            pack_paths: vec![dst_pack.to_string_lossy().to_string()],
            ..Default::default()
        })
        .expect("upgraded v2.60 pack must mount cleanly via LayeredVfs");
        let vinfo = vfs.version_info();
        assert_eq!(vinfo.effective_version.as_semver_string(), "2.60.00");
        assert_eq!(vinfo.music_count, 3);
        let vfs_9001 = vfs.get_music(9001).expect("new v2.60 song in VFS");
        assert_eq!(vfs_9001.name, "V260 Future Anthem");
        let vfs_3 = vfs.get_music(3).expect("overridden song 3 in VFS");
        assert_eq!(vfs_3.name, "B.B.K.K.B.K.K. [v2.60]");
        assert_eq!(vfs_3.charts.iter().find(|c| c.diff_idx == 3).unwrap().constant, 13.1);
    }

    #[test]
    fn test_delta_chupack_zip_roundtrip_and_corruption_detection() {
        let tmp = tempdir().unwrap();
        let src_v250 = tmp.path().join("v250");
        let src_v260_full = tmp.path().join("v260_full");
        let mobile_pack = tmp.path().join("mobile_pack");
        let delta_zip = tmp.path().join("v250_to_v260.chupack");

        // v2.50 full tree (A000 + A900 without data.conf, testing two-pass layer priority!)
        write_test_file(
            &src_v250,
            "data/A000/data.conf",
            make_data_conf(2, 50, 0).as_bytes(),
        );
        write_test_file(
            &src_v250,
            "data/A000/music/music0003/Music.xml",
            make_music_xml(3, "Track 3 Base", "Artist", 12, 0).as_bytes(),
        );
        write_test_file(
            &src_v250,
            "data/A000/music/music0003/0003_03.c2s",
            b"OLD_CHART\n",
        );
        write_test_file(
            &src_v250,
            "bin/option/A900/music/music0003/Music.xml",
            make_music_xml(3, "Track 3 A900", "Artist", 12, 60).as_bytes(),
        );

        let r0 = import_or_upgrade(&src_v250, &mobile_pack, None).unwrap();
        assert_eq!(r0.music_count, 1);
        assert_eq!(
            load_pack_music_catalog(&mobile_pack)
                .unwrap()
                .get(&3)
                .unwrap()
                .name,
            "Track 3 A900"
        );

        // v2.60 full tree (unchanged A000/A900 + new option/A999)
        write_test_file(
            &src_v260_full,
            "data/A000/data.conf",
            make_data_conf(2, 50, 0).as_bytes(),
        );
        write_test_file(
            &src_v260_full,
            "data/A000/music/music0003/Music.xml",
            make_music_xml(3, "Track 3 Base", "Artist", 12, 0).as_bytes(),
        );
        write_test_file(
            &src_v260_full,
            "data/A000/music/music0003/0003_03.c2s",
            b"OLD_CHART\n",
        );
        write_test_file(
            &src_v260_full,
            "bin/option/A900/music/music0003/Music.xml",
            make_music_xml(3, "Track 3 A900", "Artist", 12, 60).as_bytes(),
        );
        write_test_file(
            &src_v260_full,
            "option/A999/data.conf",
            make_data_conf(2, 60, 0).as_bytes(),
        );
        write_test_file(
            &src_v260_full,
            "option/A999/music/music9999/Music.xml",
            make_music_xml(9999, "Delta Song", "Tester", 14, 90).as_bytes(),
        );
        write_test_file(
            &src_v260_full,
            "option/A999/music/music9999/9999_03.c2s",
            b"NEW_CHART\n",
        );

        // Diff pack against mobile_pack's manifest -> archives ONLY the 2 new music9999 files + updated data.conf!
        let delta_report = build_delta_pack(
            &mobile_pack.join(PACK_MANIFEST_FILENAME),
            &src_v260_full,
            &delta_zip,
            None,
        )
        .unwrap();
        assert_eq!(delta_report.added_files, 2);
        assert_eq!(delta_report.updated_files, 1); // data.conf updated 2.50.00 -> 2.60.00
        assert_eq!(delta_report.unchanged_files, 2); // music0003 XML + c2s skipped!
        assert_eq!(delta_report.archived_files, 3);
        assert_eq!(delta_report.new_version.as_semver_string(), "2.60.00");

        let zip_verify = verify_pack(&delta_zip).unwrap();
        assert!(zip_verify.ok, "zip verify errors: {:?}", zip_verify.errors);
        assert_eq!(zip_verify.verified_files, 3);

        // Import the delta .chupack zip onto mobile_pack!
        let upgrade_report = import_or_upgrade(&delta_zip, &mobile_pack, None).unwrap();
        assert_eq!(upgrade_report.new_version.as_semver_string(), "2.60.00");
        assert_eq!(upgrade_report.added_files, 2);
        assert_eq!(upgrade_report.updated_files, 1);
        assert_eq!(upgrade_report.unchanged_files, 2);
        assert_eq!(upgrade_report.music_count, 2);

        // Tamper with one file on disk -> verify_pack MUST detect checksum corruption!
        fs::write(
            mobile_pack.join("music/music9999/9999_03.c2s"),
            b"CORRUPTED_BYTES",
        )
        .unwrap();
        let bad_verify = verify_pack(&mobile_pack).unwrap();
        assert!(!bad_verify.ok);
        assert_eq!(
            bad_verify.corrupted_files,
            vec!["music/music9999/9999_03.c2s"]
        );
    }

    #[test]
    fn test_data_conf_parsing_edge_cases() {
        let bom_crlf = "\u{feff}# header\r\n[Version]\r\nName = CHUNITHM\r\nVerMajor   = 3\r\nVerMinor   = 10\r\nVerRelease = 5 # comment\r\n";
        let v = parse_data_conf(bom_crlf).unwrap();
        assert_eq!(v.name, "CHUNITHM");
        assert_eq!(v.as_semver_string(), "3.10.05");

        assert!(parse_data_conf("# empty conf\n[Other]\nFoo=1\n").is_none());
    }

    #[test]
    fn test_zip_security_protects_user_data_and_blocks_traversal() {
        let tmp = tempdir().unwrap();
        let dst_pack = tmp.path().join("pack");
        let user_scores = dst_pack.join("user_data/scores.json");
        fs::create_dir_all(user_scores.parent().unwrap()).unwrap();
        fs::write(&user_scores, r#"{"scores":[{"music_id":3,"score":1009000}]}"#).unwrap();
        let (orig_sha, _) = sha256_file(&user_scores).unwrap();

        let archive_path = tmp.path().join("update.chupack");
        {
            let f = File::create(&archive_path).unwrap();
            let mut zw = ZipWriter::new(f);
            let opts = SimpleFileOptions::default();
            zw.start_file("data.conf", opts).unwrap();
            zw.write_all(make_data_conf(2, 60, 0).as_bytes()).unwrap();
            zw.start_file("user_data/scores.json", opts).unwrap();
            zw.write_all(b"{\"scores\":[]}").unwrap();
            zw.start_file("bin/evil.exe", opts).unwrap();
            zw.write_all(b"MZ").unwrap();
            zw.start_file("plugin.asi", opts).unwrap();
            zw.write_all(b"ASI").unwrap();
            zw.finish().unwrap();
        }

        let rep = import_or_upgrade(&archive_path, &dst_pack, None).unwrap();
        assert_eq!(rep.added_files, 1); // canonical data.conf
        assert_eq!(rep.preserved_user_records, 1);
        let (after_sha, _) = sha256_file(&user_scores).unwrap();
        assert_eq!(orig_sha, after_sha);
        assert!(!dst_pack.join("bin/evil.exe").exists());
        assert!(!dst_pack.join("plugin.asi").exists());

        let bad_zip = tmp.path().join("traversal.chupack");
        {
            let f = File::create(&bad_zip).unwrap();
            let mut zw = ZipWriter::new(f);
            let opts = SimpleFileOptions::default();
            zw.start_file("../escape.txt", opts).unwrap();
            zw.write_all(b"pwn").unwrap();
            zw.finish().unwrap();
        }
        let err = import_or_upgrade(&bad_zip, &dst_pack, None).unwrap_err();
        assert!(matches!(err, ChuniError::InvalidArg(_)));
    }

    #[test]
    fn test_real_sample_pack_import_upgrade_and_verify() {
        let sample_pack = Path::new("E:/ChuniPort/contracts/sample_pack");
        if !sample_pack.is_dir() {
            return;
        }
        let tmp = tempdir().unwrap();
        let dst_pack = tmp.path().join("real_pack");
        let prog = tmp.path().join("progress.json");

        let rep = import_or_upgrade(sample_pack, &dst_pack, Some(&prog)).unwrap();
        assert_eq!(rep.new_version.as_semver_string(), "2.50.00");
        assert_eq!(rep.music_count, 5);
        assert!(rep.added_files >= 40);
        assert!(dst_pack.join("data.conf").is_file());
        assert!(dst_pack.join("music/music0003/Music.xml").is_file());

        let verify = verify_pack(&dst_pack).unwrap();
        assert!(
            verify.ok,
            "real sample_pack verify errors: {:?}",
            verify.errors
        );
        assert_eq!(verify.music_count, 5);

        // Diff against identical sample_pack -> 0 changed files!
        let empty_delta = tmp.path().join("empty_delta.chupack");
        let drep = build_delta_pack(&dst_pack, sample_pack, &empty_delta, None).unwrap();
        assert_eq!(drep.archived_files, 0);
        assert_eq!(drep.unchanged_files, rep.added_files);
    }
}
