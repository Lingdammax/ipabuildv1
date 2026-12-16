use chuni_types::{ChuniError, ChuniResult};
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

static TX_COUNTER: AtomicU64 = AtomicU64::new(1);

pub fn current_unix_secs() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

pub fn generate_client_tx_id(card_id: &str, music_id: i32, diff_idx: i32) -> String {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let seq = TX_COUNTER.fetch_add(1, Ordering::Relaxed);
    format!("tx-{nanos:x}-{seq:x}-{card_id}-{music_id}-{diff_idx}")
}

/// Compute Chunithm rank label from a 1,010,000-scale score.
pub fn compute_rank(score: u32) -> &'static str {
    match score {
        1_009_000.. => "SSS+",
        1_007_500..=1_008_999 => "SSS",
        1_005_000..=1_007_499 => "SS+",
        1_000_000..=1_004_999 => "SS",
        990_000..=999_999 => "S+",
        975_000..=989_999 => "S",
        950_000..=974_999 => "AAA",
        925_000..=949_999 => "AA",
        900_000..=924_999 => "A",
        800_000..=899_999 => "BBB",
        700_000..=799_999 => "BB",
        600_000..=699_999 => "B",
        500_000..=599_999 => "C",
        _ => "D",
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct UserProfileRecord {
    pub card_id: String,
    pub user_name: String,
    pub player_rating: f64,
    pub highest_rating: f64,
    pub play_count: i64,
    pub last_data_version: String,
    #[serde(default)]
    pub extra_json: String,
    pub updated_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct UserMusicBestRecord {
    pub card_id: String,
    pub music_id: i32,
    pub diff_idx: i32,
    pub high_score: u32,
    pub max_combo: u32,
    pub is_cleared: bool,
    pub is_full_combo: bool,
    pub is_all_justice: bool,
    pub rank: String,
    pub single_rating: f64,
    pub play_count: i64,
    pub last_played_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct PlayLogInput {
    #[serde(default)]
    pub client_tx_id: String,
    #[serde(default, alias = "access_code", alias = "felica_access_code")]
    pub card_id: String,
    #[serde(default)]
    pub user_name: Option<String>,
    pub music_id: i32,
    #[serde(default, alias = "difficulty")]
    pub diff_idx: i32,
    pub score: u32,
    #[serde(default)]
    pub max_combo: u32,
    #[serde(default)]
    pub justice_critical: u32,
    #[serde(default)]
    pub justice: u32,
    #[serde(default)]
    pub attack: u32,
    #[serde(default)]
    pub miss: u32,
    #[serde(default)]
    pub is_cleared: bool,
    #[serde(default)]
    pub is_full_combo: bool,
    #[serde(default)]
    pub is_all_justice: bool,
    #[serde(default)]
    pub rank: String,
    #[serde(default, alias = "rating")]
    pub single_rating: f64,
    #[serde(default, alias = "played_at_ms")]
    pub played_at: Option<i64>,
    #[serde(default)]
    pub data_version: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct PlayLogRecord {
    pub id: i64,
    pub client_tx_id: String,
    pub card_id: String,
    pub music_id: i32,
    pub diff_idx: i32,
    pub score: u32,
    pub max_combo: u32,
    pub justice_critical: u32,
    pub justice: u32,
    pub attack: u32,
    pub miss: u32,
    pub is_cleared: bool,
    pub is_full_combo: bool,
    pub is_all_justice: bool,
    pub rank: String,
    pub single_rating: f64,
    pub played_at: i64,
    pub synced: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SyncQueueItem {
    pub id: i64,
    pub client_tx_id: String,
    pub card_id: String,
    pub action: String,
    pub payload_json: String,
    pub status: String,
    pub retry_count: i32,
    pub last_error: Option<String>,
    pub created_at: i64,
    pub updated_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct OfflineQueueStatus {
    pub db_path: String,
    pub pending: usize,
    pub synced: usize,
    pub failed: usize,
    pub total_play_logs: usize,
    pub total_music_best: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RecordPlayLogOutcome {
    pub client_tx_id: String,
    pub duplicate: bool,
    pub queue_id: Option<i64>,
    pub best: UserMusicBestRecord,
    pub profile: UserProfileRecord,
}

fn db_err(context: &str, e: rusqlite::Error) -> ChuniError {
    ChuniError::Internal(format!("sqlite {context}: {e}"))
}

/// Local SQLite archive + transactional outbox sync queue (`chuni_offline.db`).
pub struct OfflineStore {
    conn: Connection,
    db_path: PathBuf,
}

impl OfflineStore {
    /// Open or create an on-disk SQLite offline store (automatically creating parent dirs).
    pub fn open(path: &Path) -> ChuniResult<Self> {
        if let Some(parent) = path.parent() {
            if !parent.as_os_str().is_empty() {
                fs::create_dir_all(parent).map_err(|e| {
                    ChuniError::Io(format!(
                        "failed to create offline db dir '{}': {e}",
                        parent.display()
                    ))
                })?;
            }
        }
        let conn = Connection::open(path).map_err(|e| db_err("open", e))?;
        let store = Self {
            conn,
            db_path: path.to_path_buf(),
        };
        store.init_schema()?;
        Ok(store)
    }

    /// Open an in-memory SQLite offline store (useful for ephemeral sessions & unit tests).
    pub fn open_in_memory() -> ChuniResult<Self> {
        let conn = Connection::open_in_memory().map_err(|e| db_err("open_in_memory", e))?;
        let store = Self {
            conn,
            db_path: PathBuf::from(":memory:"),
        };
        store.init_schema()?;
        Ok(store)
    }

    pub fn db_path(&self) -> &Path {
        &self.db_path
    }

    fn init_schema(&self) -> ChuniResult<()> {
        self.conn
            .execute_batch(
                "
                PRAGMA journal_mode = WAL;
                PRAGMA synchronous = NORMAL;
                PRAGMA foreign_keys = ON;
                PRAGMA busy_timeout = 5000;

                CREATE TABLE IF NOT EXISTS schema_meta (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );

                CREATE TABLE IF NOT EXISTS user_profile (
                    card_id TEXT PRIMARY KEY,
                    user_name TEXT NOT NULL DEFAULT 'PLAYER',
                    player_rating REAL NOT NULL DEFAULT 0.0,
                    highest_rating REAL NOT NULL DEFAULT 0.0,
                    play_count INTEGER NOT NULL DEFAULT 0,
                    last_data_version TEXT NOT NULL DEFAULT '',
                    extra_json TEXT NOT NULL DEFAULT '{}',
                    updated_at INTEGER NOT NULL
                );

                CREATE TABLE IF NOT EXISTS user_music_best (
                    card_id TEXT NOT NULL,
                    music_id INTEGER NOT NULL,
                    diff_idx INTEGER NOT NULL,
                    high_score INTEGER NOT NULL DEFAULT 0,
                    max_combo INTEGER NOT NULL DEFAULT 0,
                    is_cleared INTEGER NOT NULL DEFAULT 0,
                    is_full_combo INTEGER NOT NULL DEFAULT 0,
                    is_all_justice INTEGER NOT NULL DEFAULT 0,
                    rank TEXT NOT NULL DEFAULT 'D',
                    single_rating REAL NOT NULL DEFAULT 0.0,
                    play_count INTEGER NOT NULL DEFAULT 0,
                    last_played_at INTEGER NOT NULL,
                    PRIMARY KEY (card_id, music_id, diff_idx)
                );

                CREATE TABLE IF NOT EXISTS play_logs (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    client_tx_id TEXT NOT NULL UNIQUE,
                    card_id TEXT NOT NULL,
                    music_id INTEGER NOT NULL,
                    diff_idx INTEGER NOT NULL,
                    score INTEGER NOT NULL,
                    max_combo INTEGER NOT NULL,
                    justice_critical INTEGER NOT NULL DEFAULT 0,
                    justice INTEGER NOT NULL DEFAULT 0,
                    attack INTEGER NOT NULL DEFAULT 0,
                    miss INTEGER NOT NULL DEFAULT 0,
                    is_cleared INTEGER NOT NULL DEFAULT 0,
                    is_full_combo INTEGER NOT NULL DEFAULT 0,
                    is_all_justice INTEGER NOT NULL DEFAULT 0,
                    rank TEXT NOT NULL DEFAULT '',
                    single_rating REAL NOT NULL DEFAULT 0.0,
                    played_at INTEGER NOT NULL,
                    payload_json TEXT NOT NULL,
                    synced INTEGER NOT NULL DEFAULT 0
                );

                CREATE INDEX IF NOT EXISTS idx_play_logs_card_time
                    ON play_logs (card_id, played_at DESC);

                CREATE TABLE IF NOT EXISTS sync_queue (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    client_tx_id TEXT NOT NULL UNIQUE,
                    card_id TEXT NOT NULL,
                    action TEXT NOT NULL,
                    payload_json TEXT NOT NULL,
                    status TEXT NOT NULL DEFAULT 'pending',
                    retry_count INTEGER NOT NULL DEFAULT 0,
                    last_error TEXT,
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_sync_queue_status
                    ON sync_queue (status, id ASC);
                ",
            )
            .map_err(|e| db_err("init_schema", e))?;

        self.conn
            .execute(
                "INSERT OR IGNORE INTO schema_meta (key, value) VALUES ('schema_version', '1')",
                [],
            )
            .map_err(|e| db_err("schema_meta version", e))?;
        self.conn
            .execute(
                "INSERT OR IGNORE INTO schema_meta (key, value) VALUES ('app', 'ChuniPort')",
                [],
            )
            .map_err(|e| db_err("schema_meta app", e))?;

        Ok(())
    }

    /// Ensure a `user_profile` row exists for `card_id` and return it.
    pub fn ensure_user_profile(
        &self,
        card_id: &str,
        default_name: Option<&str>,
    ) -> ChuniResult<UserProfileRecord> {
        let now = current_unix_secs();
        let name = default_name
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("PLAYER");
        self.conn
            .execute(
                "INSERT OR IGNORE INTO user_profile
                    (card_id, user_name, player_rating, highest_rating, play_count, last_data_version, extra_json, updated_at)
                 VALUES (?1, ?2, 0.0, 0.0, 0, '', '{}', ?3)",
                params![card_id, name, now],
            )
            .map_err(|e| db_err("ensure_user_profile", e))?;

        if let Some(explicit_name) = default_name.map(str::trim).filter(|s| !s.is_empty()) {
            self.conn
                .execute(
                    "UPDATE user_profile SET user_name = ?2, updated_at = ?3 WHERE card_id = ?1 AND user_name = 'PLAYER'",
                    params![card_id, explicit_name, now],
                )
                .map_err(|e| db_err("update default name", e))?;
        }

        self.get_user_profile(card_id)?
            .ok_or_else(|| ChuniError::Internal("user_profile missing right after insert".to_string()))
    }

    pub fn get_user_profile(&self, card_id: &str) -> ChuniResult<Option<UserProfileRecord>> {
        self.conn
            .query_row(
                "SELECT card_id, user_name, player_rating, highest_rating, play_count, last_data_version, extra_json, updated_at
                 FROM user_profile WHERE card_id = ?1",
                params![card_id],
                |row| {
                    Ok(UserProfileRecord {
                        card_id: row.get(0)?,
                        user_name: row.get(1)?,
                        player_rating: row.get(2)?,
                        highest_rating: row.get(3)?,
                        play_count: row.get(4)?,
                        last_data_version: row.get(5)?,
                        extra_json: row.get(6)?,
                        updated_at: row.get(7)?,
                    })
                },
            )
            .optional()
            .map_err(|e| db_err("get_user_profile", e))
    }

    /// Merge remote profile fields monotonically so local offline progress is never downgraded.
    pub fn merge_remote_profile(
        &self,
        card_id: &str,
        remote_name: Option<&str>,
        remote_rating: Option<f64>,
        remote_highest_rating: Option<f64>,
        remote_play_count: Option<i64>,
        remote_data_version: Option<&str>,
    ) -> ChuniResult<UserProfileRecord> {
        let local = self.ensure_user_profile(card_id, remote_name)?;
        let now = current_unix_secs();

        let new_name = remote_name
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(&local.user_name);
        let new_rating = remote_rating
            .map(|r| r.max(local.player_rating))
            .unwrap_or(local.player_rating);
        let new_highest = remote_highest_rating
            .map(|r| r.max(local.highest_rating))
            .unwrap_or(local.highest_rating)
            .max(new_rating);
        let new_play_count = remote_play_count
            .map(|c| c.max(local.play_count))
            .unwrap_or(local.play_count);
        let new_ver = remote_data_version
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(&local.last_data_version);

        self.conn
            .execute(
                "UPDATE user_profile
                 SET user_name = ?2,
                     player_rating = ?3,
                     highest_rating = ?4,
                     play_count = ?5,
                     last_data_version = ?6,
                     updated_at = ?7
                 WHERE card_id = ?1",
                params![
                    card_id,
                    new_name,
                    new_rating,
                    new_highest,
                    new_play_count,
                    new_ver,
                    now
                ],
            )
            .map_err(|e| db_err("merge_remote_profile", e))?;

        self.get_user_profile(card_id)?
            .ok_or_else(|| ChuniError::Internal("user_profile missing after merge".to_string()))
    }

    fn compute_best30_rating(tx: &Connection, card_id: &str) -> ChuniResult<f64> {
        let mut stmt = tx
            .prepare(
                "SELECT single_rating FROM user_music_best
                 WHERE card_id = ?1 AND single_rating > 0.0
                 ORDER BY single_rating DESC
                 LIMIT 30",
            )
            .map_err(|e| db_err("prepare best30", e))?;

        let ratings: Vec<f64> = stmt
            .query_map(params![card_id], |row| row.get::<_, f64>(0))
            .map_err(|e| db_err("query best30", e))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| db_err("collect best30", e))?;

        if ratings.is_empty() {
            return Ok(0.0);
        }
        let sum: f64 = ratings.iter().sum();
        let avg = sum / 30.0;
        Ok((avg * 100.0).floor() / 100.0)
    }

    /// Atomically persist a playlog into `play_logs`, update `user_music_best` preserving historical bests,
    /// update `user_profile`, and optionally enqueue into `sync_queue` (transactional outbox pattern).
    ///
    /// Idempotent on `client_tx_id`: repeating the same `client_tx_id` will never double-count plays or corrupt bests.
    pub fn record_playlog_outbox(
        &self,
        input: &PlayLogInput,
        enqueue_for_sync: bool,
    ) -> ChuniResult<RecordPlayLogOutcome> {
        let card_id = if input.card_id.trim().is_empty() {
            "00000000000000000000".to_string()
        } else {
            input.card_id.trim().to_string()
        };

        let client_tx_id = if input.client_tx_id.trim().is_empty() {
            generate_client_tx_id(&card_id, input.music_id, input.diff_idx)
        } else {
            input.client_tx_id.trim().to_string()
        };

        let played_at = input.played_at.unwrap_or_else(current_unix_secs);
        let rank = if input.rank.trim().is_empty() {
            compute_rank(input.score).to_string()
        } else {
            input.rank.trim().to_string()
        };

        let mut normalized = input.clone();
        normalized.card_id = card_id.clone();
        normalized.client_tx_id = client_tx_id.clone();
        normalized.played_at = Some(played_at);
        normalized.rank = rank.clone();

        let payload_json = serde_json::to_string(&normalized)
            .map_err(|e| ChuniError::Parse(format!("serialize playlog payload: {e}")))?;

        let tx = self
            .conn
            .unchecked_transaction()
            .map_err(|e| db_err("begin tx", e))?;

        // Ensure profile exists
        let default_name = normalized
            .user_name
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("PLAYER");
        tx.execute(
            "INSERT OR IGNORE INTO user_profile
                (card_id, user_name, player_rating, highest_rating, play_count, last_data_version, extra_json, updated_at)
             VALUES (?1, ?2, 0.0, 0.0, 0, '', '{}', ?3)",
            params![&card_id, default_name, played_at],
        )
        .map_err(|e| db_err("tx ensure profile", e))?;

        // Idempotency check on play_logs.client_tx_id
        let already_exists: Option<i64> = tx
            .query_row(
                "SELECT id FROM play_logs WHERE client_tx_id = ?1",
                params![&client_tx_id],
                |row| row.get(0),
            )
            .optional()
            .map_err(|e| db_err("check playlog duplicate", e))?;

        let duplicate = already_exists.is_some();

        if !duplicate {
            tx.execute(
                "INSERT INTO play_logs (
                    client_tx_id, card_id, music_id, diff_idx, score, max_combo,
                    justice_critical, justice, attack, miss,
                    is_cleared, is_full_combo, is_all_justice, rank, single_rating,
                    played_at, payload_json, synced
                ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, 0)",
                params![
                    &client_tx_id,
                    &card_id,
                    normalized.music_id,
                    normalized.diff_idx,
                    normalized.score as i64,
                    normalized.max_combo as i64,
                    normalized.justice_critical as i64,
                    normalized.justice as i64,
                    normalized.attack as i64,
                    normalized.miss as i64,
                    if normalized.is_cleared { 1 } else { 0 },
                    if normalized.is_full_combo { 1 } else { 0 },
                    if normalized.is_all_justice { 1 } else { 0 },
                    &rank,
                    normalized.single_rating,
                    played_at,
                    &payload_json,
                ],
            )
            .map_err(|e| db_err("insert play_logs", e))?;

            // Upsert user_music_best preserving all historical maximums
            let existing_best: Option<(u32, u32, i32, i32, i32, String, f64, i64)> = tx
                .query_row(
                    "SELECT high_score, max_combo, is_cleared, is_full_combo, is_all_justice, rank, single_rating, play_count
                     FROM user_music_best
                     WHERE card_id = ?1 AND music_id = ?2 AND diff_idx = ?3",
                    params![&card_id, normalized.music_id, normalized.diff_idx],
                    |row| {
                        Ok((
                            row.get::<_, i64>(0)? as u32,
                            row.get::<_, i64>(1)? as u32,
                            row.get(2)?,
                            row.get(3)?,
                            row.get(4)?,
                            row.get(5)?,
                            row.get(6)?,
                            row.get(7)?,
                        ))
                    },
                )
                .optional()
                .map_err(|e| db_err("select existing best", e))?;

            match existing_best {
                Some((
                    prev_score,
                    prev_combo,
                    prev_clear,
                    prev_fc,
                    prev_aj,
                    prev_rank,
                    prev_rating,
                    prev_plays,
                )) => {
                    let best_score = prev_score.max(normalized.score);
                    let best_combo = prev_combo.max(normalized.max_combo);
                    let best_clear = prev_clear.max(if normalized.is_cleared { 1 } else { 0 });
                    let best_fc = prev_fc.max(if normalized.is_full_combo { 1 } else { 0 });
                    let best_aj = prev_aj.max(if normalized.is_all_justice { 1 } else { 0 });
                    let best_rating = prev_rating.max(normalized.single_rating);
                    let best_rank = if normalized.score >= prev_score {
                        rank.clone()
                    } else {
                        prev_rank
                    };

                    tx.execute(
                        "UPDATE user_music_best
                         SET high_score = ?4,
                             max_combo = ?5,
                             is_cleared = ?6,
                             is_full_combo = ?7,
                             is_all_justice = ?8,
                             rank = ?9,
                             single_rating = ?10,
                             play_count = ?11,
                             last_played_at = ?12
                         WHERE card_id = ?1 AND music_id = ?2 AND diff_idx = ?3",
                        params![
                            &card_id,
                            normalized.music_id,
                            normalized.diff_idx,
                            best_score as i64,
                            best_combo as i64,
                            best_clear,
                            best_fc,
                            best_aj,
                            best_rank,
                            best_rating,
                            prev_plays + 1,
                            played_at,
                        ],
                    )
                    .map_err(|e| db_err("update user_music_best", e))?;
                }
                None => {
                    tx.execute(
                        "INSERT INTO user_music_best (
                            card_id, music_id, diff_idx, high_score, max_combo,
                            is_cleared, is_full_combo, is_all_justice, rank,
                            single_rating, play_count, last_played_at
                        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, 1, ?11)",
                        params![
                            &card_id,
                            normalized.music_id,
                            normalized.diff_idx,
                            normalized.score as i64,
                            normalized.max_combo as i64,
                            if normalized.is_cleared { 1 } else { 0 },
                            if normalized.is_full_combo { 1 } else { 0 },
                            if normalized.is_all_justice { 1 } else { 0 },
                            &rank,
                            normalized.single_rating,
                            played_at,
                        ],
                    )
                    .map_err(|e| db_err("insert user_music_best", e))?;
                }
            }

            let new_rating = Self::compute_best30_rating(&tx, &card_id)?;
            let data_ver = normalized.data_version.as_deref().unwrap_or("");
            tx.execute(
                "UPDATE user_profile
                 SET play_count = play_count + 1,
                     player_rating = CASE WHEN ?2 > 0.0 THEN ?2 ELSE player_rating END,
                     highest_rating = MAX(highest_rating, ?2),
                     last_data_version = CASE WHEN ?3 != '' THEN ?3 ELSE last_data_version END,
                     updated_at = ?4
                 WHERE card_id = ?1",
                params![&card_id, new_rating, data_ver, played_at],
            )
            .map_err(|e| db_err("update user_profile stats", e))?;
        }

        let queue_id = if enqueue_for_sync {
            tx.execute(
                "INSERT OR IGNORE INTO sync_queue (
                    client_tx_id, card_id, action, payload_json, status, retry_count, last_error, created_at, updated_at
                ) VALUES (?1, ?2, 'upsert_playlog', ?3, 'pending', 0, NULL, ?4, ?4)",
                params![&client_tx_id, &card_id, &payload_json, played_at],
            )
            .map_err(|e| db_err("insert sync_queue", e))?;

            tx.query_row(
                "SELECT id FROM sync_queue WHERE client_tx_id = ?1",
                params![&client_tx_id],
                |row| row.get::<_, i64>(0),
            )
            .optional()
            .map_err(|e| db_err("select queue id", e))?
        } else {
            None
        };

        tx.commit().map_err(|e| db_err("commit tx", e))?;

        let best = self
            .get_user_music_best(&card_id, normalized.music_id, normalized.diff_idx)?
            .ok_or_else(|| ChuniError::Internal("user_music_best missing after upsert".to_string()))?;
        let profile = self
            .get_user_profile(&card_id)?
            .ok_or_else(|| ChuniError::Internal("user_profile missing after upsert".to_string()))?;

        Ok(RecordPlayLogOutcome {
            client_tx_id,
            duplicate,
            queue_id,
            best,
            profile,
        })
    }

    pub fn get_user_music_best(
        &self,
        card_id: &str,
        music_id: i32,
        diff_idx: i32,
    ) -> ChuniResult<Option<UserMusicBestRecord>> {
        self.conn
            .query_row(
                "SELECT card_id, music_id, diff_idx, high_score, max_combo,
                        is_cleared, is_full_combo, is_all_justice, rank,
                        single_rating, play_count, last_played_at
                 FROM user_music_best
                 WHERE card_id = ?1 AND music_id = ?2 AND diff_idx = ?3",
                params![card_id, music_id, diff_idx],
                |row| {
                    Ok(UserMusicBestRecord {
                        card_id: row.get(0)?,
                        music_id: row.get(1)?,
                        diff_idx: row.get(2)?,
                        high_score: row.get::<_, i64>(3)? as u32,
                        max_combo: row.get::<_, i64>(4)? as u32,
                        is_cleared: row.get::<_, i32>(5)? != 0,
                        is_full_combo: row.get::<_, i32>(6)? != 0,
                        is_all_justice: row.get::<_, i32>(7)? != 0,
                        rank: row.get(8)?,
                        single_rating: row.get(9)?,
                        play_count: row.get(10)?,
                        last_played_at: row.get(11)?,
                    })
                },
            )
            .optional()
            .map_err(|e| db_err("get_user_music_best", e))
    }

    pub fn list_user_music_best(
        &self,
        card_id: &str,
        music_id: Option<i32>,
    ) -> ChuniResult<Vec<UserMusicBestRecord>> {
        let mut results = Vec::new();
        if let Some(mid) = music_id {
            let mut stmt = self
                .conn
                .prepare(
                    "SELECT card_id, music_id, diff_idx, high_score, max_combo,
                            is_cleared, is_full_combo, is_all_justice, rank,
                            single_rating, play_count, last_played_at
                     FROM user_music_best
                     WHERE card_id = ?1 AND music_id = ?2
                     ORDER BY music_id ASC, diff_idx ASC",
                )
                .map_err(|e| db_err("prepare list_user_music_best filtered", e))?;
            let rows = stmt
                .query_map(params![card_id, mid], Self::map_music_best_row)
                .map_err(|e| db_err("query list_user_music_best filtered", e))?;
            for r in rows {
                results.push(r.map_err(|e| db_err("row music best", e))?);
            }
        } else {
            let mut stmt = self
                .conn
                .prepare(
                    "SELECT card_id, music_id, diff_idx, high_score, max_combo,
                            is_cleared, is_full_combo, is_all_justice, rank,
                            single_rating, play_count, last_played_at
                     FROM user_music_best
                     WHERE card_id = ?1
                     ORDER BY music_id ASC, diff_idx ASC",
                )
                .map_err(|e| db_err("prepare list_user_music_best", e))?;
            let rows = stmt
                .query_map(params![card_id], Self::map_music_best_row)
                .map_err(|e| db_err("query list_user_music_best", e))?;
            for r in rows {
                results.push(r.map_err(|e| db_err("row music best", e))?);
            }
        }
        Ok(results)
    }

    fn map_music_best_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<UserMusicBestRecord> {
        Ok(UserMusicBestRecord {
            card_id: row.get(0)?,
            music_id: row.get(1)?,
            diff_idx: row.get(2)?,
            high_score: row.get::<_, i64>(3)? as u32,
            max_combo: row.get::<_, i64>(4)? as u32,
            is_cleared: row.get::<_, i32>(5)? != 0,
            is_full_combo: row.get::<_, i32>(6)? != 0,
            is_all_justice: row.get::<_, i32>(7)? != 0,
            rank: row.get(8)?,
            single_rating: row.get(9)?,
            play_count: row.get(10)?,
            last_played_at: row.get(11)?,
        })
    }

    /// Monotonically merge remote `user_music_best` records into local SQLite without ever downgrading local bests.
    pub fn merge_remote_music_records(
        &self,
        card_id: &str,
        records: &[UserMusicBestRecord],
    ) -> ChuniResult<usize> {
        let tx = self
            .conn
            .unchecked_transaction()
            .map_err(|e| db_err("begin merge music tx", e))?;

        let now = current_unix_secs();
        let mut merged = 0usize;

        for rec in records {
            let cid = if rec.card_id.is_empty() {
                card_id
            } else {
                rec.card_id.as_str()
            };
            let rank = if rec.rank.is_empty() {
                compute_rank(rec.high_score).to_string()
            } else {
                rec.rank.clone()
            };
            let played_at = if rec.last_played_at > 0 {
                rec.last_played_at
            } else {
                now
            };

            tx.execute(
                "INSERT INTO user_music_best (
                    card_id, music_id, diff_idx, high_score, max_combo,
                    is_cleared, is_full_combo, is_all_justice, rank,
                    single_rating, play_count, last_played_at
                ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)
                ON CONFLICT(card_id, music_id, diff_idx) DO UPDATE SET
                    rank = CASE WHEN excluded.high_score > user_music_best.high_score THEN excluded.rank ELSE user_music_best.rank END,
                    high_score = MAX(user_music_best.high_score, excluded.high_score),
                    max_combo = MAX(user_music_best.max_combo, excluded.max_combo),
                    is_cleared = MAX(user_music_best.is_cleared, excluded.is_cleared),
                    is_full_combo = MAX(user_music_best.is_full_combo, excluded.is_full_combo),
                    is_all_justice = MAX(user_music_best.is_all_justice, excluded.is_all_justice),
                    single_rating = MAX(user_music_best.single_rating, excluded.single_rating),
                    play_count = MAX(user_music_best.play_count, excluded.play_count),
                    last_played_at = MAX(user_music_best.last_played_at, excluded.last_played_at)",
                params![
                    cid,
                    rec.music_id,
                    rec.diff_idx,
                    rec.high_score as i64,
                    rec.max_combo as i64,
                    if rec.is_cleared { 1 } else { 0 },
                    if rec.is_full_combo { 1 } else { 0 },
                    if rec.is_all_justice { 1 } else { 0 },
                    rank,
                    rec.single_rating,
                    rec.play_count.max(1),
                    played_at,
                ],
            )
            .map_err(|e| db_err("merge_remote_music_records upsert", e))?;
            merged += 1;
        }

        tx.commit().map_err(|e| db_err("commit merge music tx", e))?;
        Ok(merged)
    }

    pub fn list_play_logs(&self, card_id: &str, limit: usize) -> ChuniResult<Vec<PlayLogRecord>> {
        let mut stmt = self
            .conn
            .prepare(
                "SELECT id, client_tx_id, card_id, music_id, diff_idx, score, max_combo,
                        justice_critical, justice, attack, miss,
                        is_cleared, is_full_combo, is_all_justice, rank, single_rating,
                        played_at, synced
                 FROM play_logs
                 WHERE card_id = ?1
                 ORDER BY id DESC
                 LIMIT ?2",
            )
            .map_err(|e| db_err("prepare list_play_logs", e))?;

        let rows = stmt
            .query_map(params![card_id, limit as i64], |row| {
                Ok(PlayLogRecord {
                    id: row.get(0)?,
                    client_tx_id: row.get(1)?,
                    card_id: row.get(2)?,
                    music_id: row.get(3)?,
                    diff_idx: row.get(4)?,
                    score: row.get::<_, i64>(5)? as u32,
                    max_combo: row.get::<_, i64>(6)? as u32,
                    justice_critical: row.get::<_, i64>(7)? as u32,
                    justice: row.get::<_, i64>(8)? as u32,
                    attack: row.get::<_, i64>(9)? as u32,
                    miss: row.get::<_, i64>(10)? as u32,
                    is_cleared: row.get::<_, i32>(11)? != 0,
                    is_full_combo: row.get::<_, i32>(12)? != 0,
                    is_all_justice: row.get::<_, i32>(13)? != 0,
                    rank: row.get(14)?,
                    single_rating: row.get(15)?,
                    played_at: row.get(16)?,
                    synced: row.get::<_, i32>(17)? != 0,
                })
            })
            .map_err(|e| db_err("query list_play_logs", e))?;

        let mut out = Vec::new();
        for r in rows {
            out.push(r.map_err(|e| db_err("row play_logs", e))?);
        }
        Ok(out)
    }

    pub fn list_pending_queue(
        &self,
        include_failed: bool,
        limit: Option<usize>,
    ) -> ChuniResult<Vec<SyncQueueItem>> {
        let sql = match (include_failed, limit) {
            (true, Some(_)) => {
                "SELECT id, client_tx_id, card_id, action, payload_json, status, retry_count, last_error, created_at, updated_at
                 FROM sync_queue
                 WHERE status IN ('pending', 'failed')
                 ORDER BY id ASC
                 LIMIT ?1"
            }
            (true, None) => {
                "SELECT id, client_tx_id, card_id, action, payload_json, status, retry_count, last_error, created_at, updated_at
                 FROM sync_queue
                 WHERE status IN ('pending', 'failed')
                 ORDER BY id ASC"
            }
            (false, Some(_)) => {
                "SELECT id, client_tx_id, card_id, action, payload_json, status, retry_count, last_error, created_at, updated_at
                 FROM sync_queue
                 WHERE status = 'pending'
                 ORDER BY id ASC
                 LIMIT ?1"
            }
            (false, None) => {
                "SELECT id, client_tx_id, card_id, action, payload_json, status, retry_count, last_error, created_at, updated_at
                 FROM sync_queue
                 WHERE status = 'pending'
                 ORDER BY id ASC"
            }
        };

        let mut stmt = self
            .conn
            .prepare(sql)
            .map_err(|e| db_err("prepare list_pending_queue", e))?;

        let mapper = |row: &rusqlite::Row<'_>| {
            Ok(SyncQueueItem {
                id: row.get(0)?,
                client_tx_id: row.get(1)?,
                card_id: row.get(2)?,
                action: row.get(3)?,
                payload_json: row.get(4)?,
                status: row.get(5)?,
                retry_count: row.get(6)?,
                last_error: row.get(7)?,
                created_at: row.get(8)?,
                updated_at: row.get(9)?,
            })
        };

        let mut out = Vec::new();
        if let Some(lim) = limit {
            let rows = stmt
                .query_map(params![lim as i64], mapper)
                .map_err(|e| db_err("query pending queue limited", e))?;
            for r in rows {
                out.push(r.map_err(|e| db_err("row pending queue", e))?);
            }
        } else {
            let rows = stmt
                .query_map([], mapper)
                .map_err(|e| db_err("query pending queue", e))?;
            for r in rows {
                out.push(r.map_err(|e| db_err("row pending queue", e))?);
            }
        }

        Ok(out)
    }

    pub fn mark_queue_synced(&self, client_tx_id: &str) -> ChuniResult<()> {
        let now = current_unix_secs();
        let tx = self
            .conn
            .unchecked_transaction()
            .map_err(|e| db_err("begin mark_queue_synced", e))?;

        tx.execute(
            "UPDATE sync_queue SET status = 'synced', last_error = NULL, updated_at = ?2 WHERE client_tx_id = ?1",
            params![client_tx_id, now],
        )
        .map_err(|e| db_err("update sync_queue synced", e))?;

        tx.execute(
            "UPDATE play_logs SET synced = 1 WHERE client_tx_id = ?1",
            params![client_tx_id],
        )
        .map_err(|e| db_err("update play_logs synced", e))?;

        tx.commit()
            .map_err(|e| db_err("commit mark_queue_synced", e))?;
        Ok(())
    }

    /// Record the initial offline reason on a newly queued entry without burning a retry count.
    pub fn record_initial_offline_error(&self, client_tx_id: &str, error: &str) -> ChuniResult<()> {
        let now = current_unix_secs();
        self.conn
            .execute(
                "UPDATE sync_queue SET last_error = ?2, updated_at = ?3 WHERE client_tx_id = ?1",
                params![client_tx_id, error, now],
            )
            .map_err(|e| db_err("record_initial_offline_error", e))?;
        Ok(())
    }

    /// Increment `retry_count` and mark `failed` if `retry_count >= max_retries`.
    pub fn mark_queue_attempt_failed(
        &self,
        client_tx_id: &str,
        error: &str,
        max_retries: i32,
    ) -> ChuniResult<()> {
        let now = current_unix_secs();
        self.conn
            .execute(
                "UPDATE sync_queue
                 SET retry_count = retry_count + 1,
                     status = CASE WHEN retry_count + 1 >= ?3 THEN 'failed' ELSE 'pending' END,
                     last_error = ?2,
                     updated_at = ?4
                 WHERE client_tx_id = ?1",
                params![client_tx_id, error, max_retries, now],
            )
            .map_err(|e| db_err("mark_queue_attempt_failed", e))?;
        Ok(())
    }

    pub fn get_offline_status(&self) -> ChuniResult<OfflineQueueStatus> {
        let count_status = |st: &str| -> ChuniResult<usize> {
            let n: i64 = self
                .conn
                .query_row(
                    "SELECT COUNT(*) FROM sync_queue WHERE status = ?1",
                    params![st],
                    |row| row.get(0),
                )
                .map_err(|e| db_err("count sync_queue", e))?;
            Ok(n as usize)
        };

        let total_play_logs: i64 = self
            .conn
            .query_row("SELECT COUNT(*) FROM play_logs", [], |row| row.get(0))
            .map_err(|e| db_err("count play_logs", e))?;
        let total_music_best: i64 = self
            .conn
            .query_row("SELECT COUNT(*) FROM user_music_best", [], |row| row.get(0))
            .map_err(|e| db_err("count user_music_best", e))?;

        Ok(OfflineQueueStatus {
            db_path: self.db_path.to_string_lossy().replace('\\', "/"),
            pending: count_status("pending")?,
            synced: count_status("synced")?,
            failed: count_status("failed")?,
            total_play_logs: total_play_logs as usize,
            total_music_best: total_music_best as usize,
        })
    }

    /// Total number of preserved user records (`user_music_best` + `play_logs`), useful for cross-version upgrade verification.
    pub fn count_preserved_records(&self) -> ChuniResult<usize> {
        let st = self.get_offline_status()?;
        Ok(st.total_music_best + st.total_play_logs)
    }
}
