use crate::manifest::{
    normalize_rel_path, sha256_file, UserDataFileHash, UserDataSnapshot, USER_DATA_DIRNAME,
};
use chuni_types::{ChuniError, ChuniResult};
use rusqlite::{Connection, OpenFlags};
use std::collections::BTreeMap;
use std::fs;
use std::path::Path;
use walkdir::WalkDir;

/// Inspect `pack_dir/user_data/` read-only, computing SHA-256 of every file
/// and counting user score records in SQLite (`chuni_offline.db`, etc.) and JSON (`scores.json`, etc.).
pub fn inspect_user_data(pack_dir: &Path) -> ChuniResult<UserDataSnapshot> {
    let user_dir = pack_dir.join(USER_DATA_DIRNAME);
    if !user_dir.exists() {
        return Ok(UserDataSnapshot::default());
    }

    let mut files = BTreeMap::new();
    let mut sqlite_records = 0usize;
    let mut json_records = 0usize;

    for entry in WalkDir::new(&user_dir).follow_links(false) {
        let entry = entry.map_err(|e| ChuniError::Io(e.to_string()))?;
        if !entry.file_type().is_file() {
            continue;
        }
        let path = entry.path();
        let rel = path
            .strip_prefix(&user_dir)
            .map_err(|e| ChuniError::Io(e.to_string()))?;
        let rel_norm = normalize_rel_path(&rel.to_string_lossy());
        let (sha256, size) = sha256_file(path)?;
        files.insert(
            rel_norm.clone(),
            UserDataFileHash {
                rel_path: rel_norm.clone(),
                sha256,
                size,
            },
        );

        let lower = rel_norm.to_ascii_lowercase();
        if lower.ends_with(".db") || lower.ends_with(".sqlite") || lower.ends_with(".sqlite3") {
            sqlite_records += count_sqlite_user_records(path)?;
        } else if lower.ends_with(".json") {
            json_records += count_json_user_records(path)?;
        }
    }

    Ok(UserDataSnapshot {
        exists: true,
        files,
        sqlite_records,
        json_records,
        total_records: sqlite_records + json_records,
    })
}

/// Verify that every `user_data/` file present before upgrade still exists with identical SHA-256 & size
/// and that `total_records` was never reduced.
pub fn verify_user_data_preserved(
    pack_dir: &Path,
    before: &UserDataSnapshot,
) -> ChuniResult<UserDataSnapshot> {
    let after = inspect_user_data(pack_dir)?;
    if !before.exists {
        return Ok(after);
    }
    if !after.exists {
        return Err(ChuniError::Internal(
            "user_data directory disappeared during pack upgrade!".to_string(),
        ));
    }
    for (rel_path, before_hash) in &before.files {
        let Some(after_hash) = after.files.get(rel_path) else {
            return Err(ChuniError::Internal(format!(
                "user_data file lost during pack upgrade: {rel_path}"
            )));
        };
        if after_hash.sha256 != before_hash.sha256 || after_hash.size != before_hash.size {
            return Err(ChuniError::Internal(format!(
                "user_data file modified during pack upgrade: {rel_path} (expected {}, got {})",
                before_hash.sha256, after_hash.sha256
            )));
        }
    }
    if after.total_records != before.total_records {
        return Err(ChuniError::Internal(format!(
            "user_data record count changed during pack upgrade: before={}, after={}",
            before.total_records, after.total_records
        )));
    }
    Ok(after)
}

/// Run integrity checks on `user_data/` files (SQLite `PRAGMA integrity_check` + JSON parse).
pub fn validate_user_data_integrity(pack_dir: &Path) -> ChuniResult<(UserDataSnapshot, Vec<String>)> {
    let user_dir = pack_dir.join(USER_DATA_DIRNAME);
    if !user_dir.exists() {
        return Ok((UserDataSnapshot::default(), Vec::new()));
    }

    let mut errors = Vec::new();
    let snapshot = inspect_user_data(pack_dir)?;

    for rel_path in snapshot.files.keys() {
        let abs = user_dir.join(rel_path);
        let lower = rel_path.to_ascii_lowercase();
        if lower.ends_with(".db") || lower.ends_with(".sqlite") || lower.ends_with(".sqlite3") {
            match Connection::open_with_flags(&abs, OpenFlags::SQLITE_OPEN_READ_ONLY) {
                Ok(conn) => {
                    let check: Result<String, _> =
                        conn.query_row("PRAGMA integrity_check", [], |r| r.get(0));
                    match check {
                        Ok(s) if s.eq_ignore_ascii_case("ok") => {}
                        Ok(other) => errors.push(format!(
                            "user_data/{rel_path}: SQLite integrity_check failed: {other}"
                        )),
                        Err(e) => errors.push(format!(
                            "user_data/{rel_path}: SQLite integrity_check error: {e}"
                        )),
                    }
                }
                Err(e) => errors.push(format!(
                    "user_data/{rel_path}: failed to open SQLite database: {e}"
                )),
            }
        } else if lower.ends_with(".json") {
            match fs::read_to_string(&abs) {
                Ok(raw) => {
                    if let Err(e) = serde_json::from_str::<serde_json::Value>(&raw) {
                        errors.push(format!("user_data/{rel_path}: invalid JSON: {e}"));
                    }
                }
                Err(e) => errors.push(format!("user_data/{rel_path}: read failed: {e}")),
            }
        }
    }

    Ok((snapshot, errors))
}

fn count_sqlite_user_records(db_path: &Path) -> ChuniResult<usize> {
    let conn = Connection::open_with_flags(db_path, OpenFlags::SQLITE_OPEN_READ_ONLY)
        .map_err(|e| ChuniError::Io(format!("failed to open sqlite {}: {e}", db_path.display())))?;

    let mut stmt = conn
        .prepare("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")
        .map_err(|e| ChuniError::Io(format!("sqlite query failed: {e}")))?;

    let tables: Vec<String> = stmt
        .query_map([], |row| row.get::<_, String>(0))
        .map_err(|e| ChuniError::Io(format!("sqlite table list failed: {e}")))?
        .filter_map(|r| r.ok())
        .collect();

    // Align with chuni-net schema (`user_music_best` primary, fallback `play_logs`),
    // while also supporting custom score tables (`user_scores`, `scores`, `records`, etc.).
    let has_table = |target: &str| tables.iter().any(|t| t.eq_ignore_ascii_case(target));
    if has_table("user_music_best") {
        let best_cnt = count_table(&conn, "user_music_best");
        if best_cnt > 0 || !has_table("play_logs") {
            return Ok(best_cnt);
        }
        return Ok(count_table(&conn, "play_logs"));
    }
    if has_table("play_logs") {
        return Ok(count_table(&conn, "play_logs"));
    }

    let score_tables: Vec<&String> = tables
        .iter()
        .filter(|name| {
            let l = name.to_ascii_lowercase();
            l.contains("score")
                || l.contains("music")
                || l.contains("playlog")
                || l.contains("play_log")
                || l.contains("record")
                || l.contains("result")
        })
        .collect();

    let target_tables: Vec<&String> = if !score_tables.is_empty() {
        score_tables
    } else {
        tables.iter().collect()
    };

    let mut total = 0usize;
    for table in target_tables {
        total += count_table(&conn, table);
    }
    Ok(total)
}

fn count_table(conn: &Connection, table: &str) -> usize {
    let escaped = table.replace('"', "\"\"");
    let sql = format!("SELECT COUNT(*) FROM \"{escaped}\"");
    conn.query_row(&sql, [], |r| r.get::<_, i64>(0))
        .ok()
        .filter(|&c| c > 0)
        .map(|c| c as usize)
        .unwrap_or(0)
}

fn count_json_user_records(json_path: &Path) -> ChuniResult<usize> {
    let raw = fs::read_to_string(json_path)?;
    let val: serde_json::Value = serde_json::from_str(&raw)
        .map_err(|e| ChuniError::Parse(format!("invalid json {}: {e}", json_path.display())))?;

    let count = match &val {
        serde_json::Value::Array(arr) => arr.len(),
        serde_json::Value::Object(map) => {
            let mut sum = 0usize;
            let mut found_known_collection = false;
            for key in ["scores", "records", "playlogs", "play_logs", "music", "entries"] {
                if let Some(v) = map.get(key) {
                    found_known_collection = true;
                    match v {
                        serde_json::Value::Array(arr) => sum += arr.len(),
                        serde_json::Value::Object(inner) => sum += inner.len(),
                        _ => {}
                    }
                }
            }
            if found_known_collection {
                sum
            } else {
                map.len()
            }
        }
        _ => 0,
    };
    Ok(count)
}
