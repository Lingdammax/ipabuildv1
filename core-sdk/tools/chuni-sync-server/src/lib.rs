//! Clean-room lightweight HTTP/JSON/zlib/gzip + SQLite sync server for ChuniPort Core SDK.
//! Supports idempotent playlog deduplication via `client_tx_id` and batch offline queue flushes.

use flate2::read::{DeflateDecoder, GzDecoder, ZlibDecoder};
use flate2::write::{GzEncoder, ZlibEncoder};
use flate2::Compression;
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::io::{Read, Write};
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tiny_http::{Header, Method, Request, Response, Server, StatusCode};

#[derive(Debug, Clone)]
pub struct SyncServerConfig {
    pub bind: String,
    pub port: Option<u16>,
    pub db_path: PathBuf,
}

impl Default for SyncServerConfig {
    fn default() -> Self {
        Self {
            bind: "127.0.0.1:18080".to_string(),
            port: None,
            db_path: PathBuf::from(":memory:"),
        }
    }
}

impl SyncServerConfig {
    pub fn resolved_bind_addr(&self) -> String {
        if let Some(port) = self.port {
            let host = match self.bind.rsplit_once(':') {
                Some((h, _)) if !h.is_empty() => h,
                _ => "127.0.0.1",
            };
            format!("{host}:{port}")
        } else {
            self.bind.clone()
        }
    }
}

/// Running server handle. Stops cleanly on `shutdown()` or `Drop`.
pub struct SyncServerHandle {
    addr: SocketAddr,
    stop_flag: Arc<AtomicBool>,
    server: Arc<Server>,
    thread: Option<JoinHandle<()>>,
    db: Arc<Mutex<Connection>>,
}

impl SyncServerHandle {
    pub fn addr(&self) -> SocketAddr {
        self.addr
    }

    pub fn base_url(&self) -> String {
        format!("http://{}", self.addr)
    }

    pub fn playlog_count(&self) -> rusqlite::Result<i64> {
        let conn = self.db.lock().unwrap();
        conn.query_row("SELECT COUNT(*) FROM play_logs", [], |row| row.get(0))
    }

    pub fn shutdown(mut self) {
        self.stop_inner();
    }

    fn stop_inner(&mut self) {
        self.stop_flag.store(true, Ordering::SeqCst);
        self.server.unblock();
        if let Some(handle) = self.thread.take() {
            let _ = handle.join();
        }
    }
}

impl Drop for SyncServerHandle {
    fn drop(&mut self) {
        self.stop_inner();
    }
}

pub fn start_sync_server(cfg: SyncServerConfig) -> Result<SyncServerHandle, String> {
    let conn = open_and_init_db(&cfg.db_path).map_err(|e| format!("sqlite init failed: {e}"))?;
    let db = Arc::new(Mutex::new(conn));

    let bind_str = cfg.resolved_bind_addr();
    let server =
        Server::http(&bind_str).map_err(|e| format!("failed to bind {bind_str}: {e}"))?;
    let addr = server
        .server_addr()
        .to_ip()
        .ok_or_else(|| "server did not bind to IP socket".to_string())?;
    let server = Arc::new(server);
    let stop_flag = Arc::new(AtomicBool::new(false));

    let thread_server = Arc::clone(&server);
    let thread_stop = Arc::clone(&stop_flag);
    let thread_db = Arc::clone(&db);

    let thread = thread::spawn(move || {
        while !thread_stop.load(Ordering::SeqCst) {
            match thread_server.recv_timeout(Duration::from_millis(100)) {
                Ok(Some(req)) => handle_request(req, &thread_db),
                Ok(None) => continue,
                Err(_) => break,
            }
        }
    });

    Ok(SyncServerHandle {
        addr,
        stop_flag,
        server,
        thread: Some(thread),
        db,
    })
}

pub fn run_sync_server_blocking(cfg: SyncServerConfig) -> Result<(), String> {
    let conn = open_and_init_db(&cfg.db_path).map_err(|e| format!("sqlite init failed: {e}"))?;
    let db = Arc::new(Mutex::new(conn));
    let bind_str = cfg.resolved_bind_addr();
    let server =
        Server::http(&bind_str).map_err(|e| format!("failed to bind {bind_str}: {e}"))?;
    if let Some(addr) = server.server_addr().to_ip() {
        println!(
            "chuni-sync-server listening on http://{addr} (db={})",
            cfg.db_path.display()
        );
    }
    for req in server.incoming_requests() {
        handle_request(req, &db);
    }
    Ok(())
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

fn open_and_init_db(db_path: &PathBuf) -> rusqlite::Result<Connection> {
    let conn = if db_path.as_os_str() == ":memory:" {
        Connection::open_in_memory()?
    } else {
        if let Some(parent) = db_path.parent() {
            if !parent.as_os_str().is_empty() {
                let _ = std::fs::create_dir_all(parent);
            }
        }
        Connection::open(db_path)?
    };

    conn.execute_batch(
        r#"
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;

        CREATE TABLE IF NOT EXISTS users (
            user_id INTEGER PRIMARY KEY AUTOINCREMENT,
            card_id TEXT NOT NULL UNIQUE,
            user_name TEXT NOT NULL DEFAULT 'CHUNITHM PLAYER',
            rating REAL NOT NULL DEFAULT 0.0,
            play_count INTEGER NOT NULL DEFAULT 0,
            created_at_ms INTEGER NOT NULL,
            last_login_ms INTEGER NOT NULL
        );

        CREATE TABLE IF NOT EXISTS user_music_best (
            card_id TEXT NOT NULL,
            music_id INTEGER NOT NULL,
            diff_idx INTEGER NOT NULL,
            best_score INTEGER NOT NULL DEFAULT 0,
            max_combo INTEGER NOT NULL DEFAULT 0,
            is_cleared INTEGER NOT NULL DEFAULT 0,
            is_full_combo INTEGER NOT NULL DEFAULT 0,
            is_all_justice INTEGER NOT NULL DEFAULT 0,
            rank TEXT NOT NULL DEFAULT 'D',
            single_rating REAL NOT NULL DEFAULT 0.0,
            play_count INTEGER NOT NULL DEFAULT 0,
            updated_at_ms INTEGER NOT NULL,
            PRIMARY KEY (card_id, music_id, diff_idx)
        );

        CREATE TABLE IF NOT EXISTS play_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            client_tx_id TEXT NOT NULL UNIQUE,
            card_id TEXT NOT NULL,
            music_id INTEGER NOT NULL,
            diff_idx INTEGER NOT NULL,
            score INTEGER NOT NULL,
            max_combo INTEGER NOT NULL DEFAULT 0,
            justice_critical INTEGER NOT NULL DEFAULT 0,
            justice INTEGER NOT NULL DEFAULT 0,
            attack INTEGER NOT NULL DEFAULT 0,
            miss INTEGER NOT NULL DEFAULT 0,
            is_cleared INTEGER NOT NULL DEFAULT 0,
            is_full_combo INTEGER NOT NULL DEFAULT 0,
            is_all_justice INTEGER NOT NULL DEFAULT 0,
            rank TEXT NOT NULL DEFAULT 'D',
            single_rating REAL NOT NULL DEFAULT 0.0,
            played_at_ms INTEGER NOT NULL
        );
        "#,
    )?;
    Ok(conn)
}

#[derive(Debug, Deserialize)]
struct PlaylogInput {
    #[serde(default)]
    client_tx_id: Option<String>,
    #[serde(default, alias = "access_code", alias = "felica_access_code")]
    card_id: Option<String>,
    music_id: i32,
    #[serde(default, alias = "difficulty", alias = "level")]
    diff_idx: i32,
    score: u32,
    #[serde(default)]
    max_combo: u32,
    #[serde(default)]
    justice_critical: u32,
    #[serde(default)]
    justice: u32,
    #[serde(default)]
    attack: u32,
    #[serde(default)]
    miss: u32,
    #[serde(default)]
    is_cleared: bool,
    #[serde(default)]
    is_full_combo: bool,
    #[serde(default)]
    is_all_justice: bool,
    #[serde(default)]
    rank: Option<String>,
    #[serde(default, alias = "rating")]
    single_rating: f64,
    #[serde(default)]
    played_at_ms: Option<i64>,
}

#[derive(Debug, Serialize)]
struct MusicBestRow {
    card_id: String,
    music_id: i32,
    diff_idx: i32,
    best_score: u32,
    max_combo: u32,
    is_cleared: bool,
    is_full_combo: bool,
    is_all_justice: bool,
    rank: String,
    single_rating: f64,
    play_count: i64,
    updated_at_ms: i64,
}

fn handle_request(mut req: Request, db: &Arc<Mutex<Connection>>) {
    let url = req.url().to_string();
    let (path, query) = match url.split_once('?') {
        Some((p, q)) => (p, Some(q)),
        None => (url.as_str(), None),
    };
    let method = req.method().clone();

    let content_encoding = req
        .headers()
        .iter()
        .find(|h| h.field.equiv("Content-Encoding"))
        .map(|h| h.value.as_str().to_ascii_lowercase());
    let resp_encoding = req
        .headers()
        .iter()
        .find(|h| h.field.equiv("X-Chuni-Response-Encoding"))
        .map(|h| h.value.as_str().to_ascii_lowercase());

    let mut raw_body = Vec::new();
    if let Err(e) = req.as_reader().read_to_end(&mut raw_body) {
        send_json(
            req,
            400,
            &json!({"ok": false, "error": format!("failed to read body: {e}")}),
            resp_encoding.as_deref(),
        );
        return;
    }

    let body_bytes = match decompress_body(&raw_body, content_encoding.as_deref()) {
        Ok(b) => b,
        Err(e) => {
            send_json(
                req,
                400,
                &json!({"ok": false, "error": format!("body decompress failed: {e}")}),
                resp_encoding.as_deref(),
            );
            return;
        }
    };

    let body_json: Value = if body_bytes.is_empty() {
        json!({})
    } else {
        match serde_json::from_slice(&body_bytes) {
            Ok(v) => v,
            Err(e) => {
                send_json(
                    req,
                    400,
                    &json!({"ok": false, "error": format!("invalid JSON body: {e}")}),
                    resp_encoding.as_deref(),
                );
                return;
            }
        }
    };

    let (status, payload) = match (method, path) {
        (Method::Get | Method::Post, "/api/ping") => (
            200,
            json!({
                "ok": true,
                "status": "ok",
                "service": "chuni-sync-server",
                "version": env!("CARGO_PKG_VERSION"),
                "server_time_ms": now_ms(),
            }),
        ),
        (Method::Post, "/api/auth/login") => handle_auth_login(&body_json, db),
        (Method::Get | Method::Post, "/api/user/data") => {
            handle_user_data(&body_json, query, db)
        }
        (Method::Get | Method::Post, "/api/user/music") => {
            handle_user_music(&body_json, query, db)
        }
        (Method::Post, "/api/user/playlog") => handle_playlog(&body_json, db),
        (Method::Post, "/api/user/sync_batch") => handle_sync_batch(&body_json, db),
        _ => (
            404,
            json!({"ok": false, "error": format!("unknown endpoint: {path}")}),
        ),
    };

    send_json(req, status, &payload, resp_encoding.as_deref());
}

fn decompress_body(raw: &[u8], content_encoding: Option<&str>) -> Result<Vec<u8>, String> {
    if raw.is_empty() {
        return Ok(Vec::new());
    }
    let enc = content_encoding.unwrap_or("").trim();
    let is_gzip_magic = raw.len() >= 2 && raw[0] == 0x1f && raw[1] == 0x8b;
    let is_zlib_magic = raw.len() >= 2
        && raw[0] == 0x78
        && matches!(raw[1], 0x01 | 0x5e | 0x9c | 0xda);

    if enc.contains("gzip") || (enc.is_empty() && is_gzip_magic) {
        let mut dec = GzDecoder::new(raw);
        let mut out = Vec::new();
        dec.read_to_end(&mut out)
            .map_err(|e| format!("gzip decode error: {e}"))?;
        return Ok(out);
    }

    if enc.contains("zlib") || enc.contains("deflate") || (enc.is_empty() && is_zlib_magic) {
        let mut zdec = ZlibDecoder::new(raw);
        let mut out = Vec::new();
        if zdec.read_to_end(&mut out).is_ok() {
            return Ok(out);
        }
        let mut ddec = DeflateDecoder::new(raw);
        let mut raw_out = Vec::new();
        ddec.read_to_end(&mut raw_out)
            .map_err(|e| format!("zlib/deflate decode error: {e}"))?;
        return Ok(raw_out);
    }

    Ok(raw.to_vec())
}

fn send_json(req: Request, status: u16, payload: &Value, resp_encoding: Option<&str>) {
    let json_bytes = serde_json::to_vec(payload).unwrap_or_else(|_| b"{}".to_vec());
    let mut headers = vec![
        Header::from_bytes("Content-Type", "application/json; charset=utf-8").unwrap(),
    ];

    let body = match resp_encoding {
        Some("gzip") => {
            let mut enc = GzEncoder::new(Vec::new(), Compression::default());
            if enc.write_all(&json_bytes).is_ok() {
                if let Ok(compressed) = enc.finish() {
                    headers.push(Header::from_bytes("Content-Encoding", "gzip").unwrap());
                    compressed
                } else {
                    json_bytes
                }
            } else {
                json_bytes
            }
        }
        Some("zlib") | Some("deflate") => {
            let mut enc = ZlibEncoder::new(Vec::new(), Compression::default());
            if enc.write_all(&json_bytes).is_ok() {
                if let Ok(compressed) = enc.finish() {
                    headers.push(Header::from_bytes("Content-Encoding", "deflate").unwrap());
                    compressed
                } else {
                    json_bytes
                }
            } else {
                json_bytes
            }
        }
        _ => json_bytes,
    };

    let mut resp = Response::from_data(body).with_status_code(StatusCode(status));
    for h in headers {
        resp.add_header(h);
    }
    let _ = req.respond(resp);
}

fn extract_card_id(body: &Value, query: Option<&str>) -> String {
    for key in ["card_id", "access_code", "felica_access_code"] {
        if let Some(s) = body.get(key).and_then(|v| v.as_str()) {
            let trimmed = s.trim();
            if !trimmed.is_empty() {
                return trimmed.to_string();
            }
        }
    }
    if let Some(q) = query {
        for pair in q.split('&') {
            if let Some((k, v)) = pair.split_once('=') {
                if matches!(k, "card_id" | "access_code" | "felica_access_code") && !v.is_empty() {
                    return v.to_string();
                }
            }
        }
    }
    "00000000000000000000".to_string()
}

fn ensure_user(conn: &Connection, card_id: &str, user_name: Option<&str>) -> rusqlite::Result<i64> {
    let ts = now_ms();
    let default_name = user_name.unwrap_or("CHUNITHM PLAYER");
    conn.execute(
        "INSERT INTO users (card_id, user_name, created_at_ms, last_login_ms)
         VALUES (?1, ?2, ?3, ?3)
         ON CONFLICT(card_id) DO UPDATE SET
            last_login_ms = excluded.last_login_ms,
            user_name = COALESCE(?4, users.user_name)",
        params![card_id, default_name, ts, user_name],
    )?;
    conn.query_row(
        "SELECT user_id FROM users WHERE card_id = ?1",
        params![card_id],
        |row| row.get(0),
    )
}

fn handle_auth_login(body: &Value, db: &Arc<Mutex<Connection>>) -> (u16, Value) {
    let card_id = extract_card_id(body, None);
    let user_name = body
        .get("user_name")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty());

    let conn = db.lock().unwrap();
    let user_id = match ensure_user(&conn, &card_id, user_name) {
        Ok(id) => id,
        Err(e) => return (500, json!({"ok": false, "error": e.to_string()})),
    };
    let row = conn.query_row(
        "SELECT user_name, rating, play_count, last_login_ms FROM users WHERE user_id = ?1",
        params![user_id],
        |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, f64>(1)?,
                r.get::<_, i64>(2)?,
                r.get::<_, i64>(3)?,
            ))
        },
    );
    match row {
        Ok((name, rating, play_count, last_login_ms)) => (
            200,
            json!({
                "ok": true,
                "user_id": user_id,
                "card_id": card_id,
                "user_name": name,
                "rating": rating,
                "play_count": play_count,
                "last_login_ms": last_login_ms,
                "token": format!("chuni-session-{user_id}-{last_login_ms}")
            }),
        ),
        Err(e) => (500, json!({"ok": false, "error": e.to_string()})),
    }
}

fn handle_user_data(body: &Value, query: Option<&str>, db: &Arc<Mutex<Connection>>) -> (u16, Value) {
    let card_id = extract_card_id(body, query);
    let conn = db.lock().unwrap();
    if let Err(e) = ensure_user(&conn, &card_id, None) {
        return (500, json!({"ok": false, "error": e.to_string()}));
    }

    let user = conn.query_row(
        "SELECT user_id, user_name, rating, play_count, created_at_ms, last_login_ms
         FROM users WHERE card_id = ?1",
        params![card_id],
        |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, f64>(2)?,
                r.get::<_, i64>(3)?,
                r.get::<_, i64>(4)?,
                r.get::<_, i64>(5)?,
            ))
        },
    );
    let music_entries: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM user_music_best WHERE card_id = ?1",
            params![card_id],
            |r| r.get(0),
        )
        .unwrap_or(0);
    let total_logs: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM play_logs WHERE card_id = ?1",
            params![card_id],
            |r| r.get(0),
        )
        .unwrap_or(0);

    match user {
        Ok((user_id, user_name, rating, play_count, created_at_ms, last_login_ms)) => (
            200,
            json!({
                "ok": true,
                "user_id": user_id,
                "card_id": card_id,
                "user_name": user_name,
                "rating": rating,
                "play_count": play_count,
                "music_count": music_entries,
                "playlog_count": total_logs,
                "created_at_ms": created_at_ms,
                "last_login_ms": last_login_ms,
            }),
        ),
        Err(e) => (500, json!({"ok": false, "error": e.to_string()})),
    }
}

fn handle_user_music(
    body: &Value,
    query: Option<&str>,
    db: &Arc<Mutex<Connection>>,
) -> (u16, Value) {
    let card_id = extract_card_id(body, query);
    let conn = db.lock().unwrap();
    let mut stmt = match conn.prepare(
        "SELECT card_id, music_id, diff_idx, best_score, max_combo, is_cleared, is_full_combo,
                is_all_justice, rank, single_rating, play_count, updated_at_ms
         FROM user_music_best
         WHERE card_id = ?1
         ORDER BY music_id ASC, diff_idx ASC",
    ) {
        Ok(s) => s,
        Err(e) => return (500, json!({"ok": false, "error": e.to_string()})),
    };

    let rows = stmt
        .query_map(params![card_id], |r| {
            Ok(MusicBestRow {
                card_id: r.get(0)?,
                music_id: r.get(1)?,
                diff_idx: r.get(2)?,
                best_score: r.get(3)?,
                max_combo: r.get(4)?,
                is_cleared: r.get::<_, i64>(5)? != 0,
                is_full_combo: r.get::<_, i64>(6)? != 0,
                is_all_justice: r.get::<_, i64>(7)? != 0,
                rank: r.get(8)?,
                single_rating: r.get(9)?,
                play_count: r.get(10)?,
                updated_at_ms: r.get(11)?,
            })
        })
        .and_then(|iter| iter.collect::<rusqlite::Result<Vec<_>>>());

    match rows {
        Ok(music) => (
            200,
            json!({
                "ok": true,
                "card_id": card_id,
                "count": music.len(),
                "music": music,
            }),
        ),
        Err(e) => (500, json!({"ok": false, "error": e.to_string()})),
    }
}

fn derive_rank(score: u32) -> &'static str {
    match score {
        1_009_000.. => "SSS+",
        1_007_500.. => "SSS",
        1_005_000.. => "SS+",
        1_000_000.. => "SS",
        990_000.. => "S+",
        975_000.. => "S",
        950_000.. => "AAA",
        925_000.. => "AA",
        900_000.. => "A",
        800_000.. => "BBB",
        700_000.. => "BB",
        600_000.. => "B",
        500_000.. => "C",
        _ => "D",
    }
}

fn apply_playlog(
    conn: &Connection,
    input: &PlaylogInput,
    fallback_card_id: Option<&str>,
) -> rusqlite::Result<Value> {
    let card_id = input
        .card_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or(fallback_card_id)
        .unwrap_or("00000000000000000000");

    let ts = input.played_at_ms.unwrap_or_else(now_ms);
    let tx_id = input
        .client_tx_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .unwrap_or_else(|| format!("auto-{card_id}-{}-{}-{ts}", input.music_id, input.diff_idx));

    // Idempotent check by client_tx_id
    let existing: Option<i64> = conn
        .query_row(
            "SELECT id FROM play_logs WHERE client_tx_id = ?1",
            params![tx_id],
            |r| r.get(0),
        )
        .optional()?;

    if let Some(existing_id) = existing {
        let best_score: u32 = conn
            .query_row(
                "SELECT best_score FROM user_music_best
                 WHERE card_id = ?1 AND music_id = ?2 AND diff_idx = ?3",
                params![card_id, input.music_id, input.diff_idx],
                |r| r.get(0),
            )
            .unwrap_or(input.score);
        return Ok(json!({
            "ok": true,
            "deduplicated": true,
            "playlog_id": existing_id,
            "client_tx_id": tx_id,
            "card_id": card_id,
            "music_id": input.music_id,
            "diff_idx": input.diff_idx,
            "best_score": best_score,
        }));
    }

    ensure_user(conn, card_id, None)?;

    let rank = input
        .rank
        .as_deref()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| derive_rank(input.score));

    conn.execute(
        "INSERT INTO play_logs (
            client_tx_id, card_id, music_id, diff_idx, score, max_combo,
            justice_critical, justice, attack, miss,
            is_cleared, is_full_combo, is_all_justice, rank, single_rating, played_at_ms
         ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16)",
        params![
            tx_id,
            card_id,
            input.music_id,
            input.diff_idx,
            input.score,
            input.max_combo,
            input.justice_critical,
            input.justice,
            input.attack,
            input.miss,
            input.is_cleared as i64,
            input.is_full_combo as i64,
            input.is_all_justice as i64,
            rank,
            input.single_rating,
            ts,
        ],
    )?;
    let playlog_id = conn.last_insert_rowid();

    conn.execute(
        "INSERT INTO user_music_best (
            card_id, music_id, diff_idx, best_score, max_combo,
            is_cleared, is_full_combo, is_all_justice, rank, single_rating, play_count, updated_at_ms
         ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, 1, ?11)
         ON CONFLICT(card_id, music_id, diff_idx) DO UPDATE SET
            rank = CASE WHEN excluded.best_score >= user_music_best.best_score
                        THEN excluded.rank ELSE user_music_best.rank END,
            best_score = MAX(user_music_best.best_score, excluded.best_score),
            max_combo = MAX(user_music_best.max_combo, excluded.max_combo),
            is_cleared = MAX(user_music_best.is_cleared, excluded.is_cleared),
            is_full_combo = MAX(user_music_best.is_full_combo, excluded.is_full_combo),
            is_all_justice = MAX(user_music_best.is_all_justice, excluded.is_all_justice),
            single_rating = MAX(user_music_best.single_rating, excluded.single_rating),
            play_count = user_music_best.play_count + 1,
            updated_at_ms = excluded.updated_at_ms",
        params![
            card_id,
            input.music_id,
            input.diff_idx,
            input.score,
            input.max_combo,
            input.is_cleared as i64,
            input.is_full_combo as i64,
            input.is_all_justice as i64,
            rank,
            input.single_rating,
            ts,
        ],
    )?;

    // Update user play_count and top-30 average rating snapshot
    conn.execute(
        "UPDATE users
         SET play_count = play_count + 1,
             rating = COALESCE((
                 SELECT AVG(single_rating) FROM (
                     SELECT single_rating FROM user_music_best
                     WHERE card_id = ?1
                     ORDER BY single_rating DESC
                     LIMIT 30
                 )
             ), 0.0)
         WHERE card_id = ?1",
        params![card_id],
    )?;

    let best_score: u32 = conn.query_row(
        "SELECT best_score FROM user_music_best
         WHERE card_id = ?1 AND music_id = ?2 AND diff_idx = ?3",
        params![card_id, input.music_id, input.diff_idx],
        |r| r.get(0),
    )?;

    Ok(json!({
        "ok": true,
        "deduplicated": false,
        "playlog_id": playlog_id,
        "client_tx_id": tx_id,
        "card_id": card_id,
        "music_id": input.music_id,
        "diff_idx": input.diff_idx,
        "best_score": best_score,
    }))
}

fn handle_playlog(body: &Value, db: &Arc<Mutex<Connection>>) -> (u16, Value) {
    let input: PlaylogInput = match serde_json::from_value(body.clone()) {
        Ok(v) => v,
        Err(e) => return (400, json!({"ok": false, "error": format!("invalid playlog: {e}")})),
    };
    let mut conn = db.lock().unwrap();
    let tx = match conn.transaction() {
        Ok(t) => t,
        Err(e) => return (500, json!({"ok": false, "error": e.to_string()})),
    };
    let res = match apply_playlog(&tx, &input, None) {
        Ok(v) => v,
        Err(e) => return (500, json!({"ok": false, "error": e.to_string()})),
    };
    if let Err(e) = tx.commit() {
        return (500, json!({"ok": false, "error": e.to_string()}));
    }
    (200, res)
}

fn handle_sync_batch(body: &Value, db: &Arc<Mutex<Connection>>) -> (u16, Value) {
    let fallback_card = body
        .get("card_id")
        .or_else(|| body.get("access_code"))
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty());

    let raw_items: Vec<Value> = if let Some(arr) = body.as_array() {
        arr.clone()
    } else if let Some(arr) = body
        .get("items")
        .or_else(|| body.get("playlogs"))
        .and_then(|v| v.as_array())
    {
        arr.clone()
    } else {
        return (
            400,
            json!({"ok": false, "error": "expected array or object with `items`/`playlogs` array"}),
        );
    };

    let mut parsed = Vec::with_capacity(raw_items.len());
    for (idx, item) in raw_items.into_iter().enumerate() {
        // Allow wrapped items like `{ "action": "upsert_playlog", "payload": { ... }, "client_tx_id": "..." }`
        let effective = if let Some(inner) = item.get("payload").filter(|v| v.is_object()) {
            let mut merged = inner.clone();
            if let Some(obj) = merged.as_object_mut() {
                if !obj.contains_key("client_tx_id") {
                    if let Some(tx_id) = item.get("client_tx_id") {
                        obj.insert("client_tx_id".to_string(), tx_id.clone());
                    }
                }
                if !obj.contains_key("card_id") {
                    if let Some(cid) = item.get("card_id") {
                        obj.insert("card_id".to_string(), cid.clone());
                    }
                }
            }
            merged
        } else {
            item
        };

        match serde_json::from_value::<PlaylogInput>(effective) {
            Ok(p) => parsed.push(p),
            Err(e) => {
                return (
                    400,
                    json!({"ok": false, "error": format!("invalid item at index {idx}: {e}")}),
                );
            }
        }
    }

    let mut conn = db.lock().unwrap();
    let tx = match conn.transaction() {
        Ok(t) => t,
        Err(e) => return (500, json!({"ok": false, "error": e.to_string()})),
    };

    let mut results = Vec::with_capacity(parsed.len());
    let mut accepted = 0usize;
    let mut deduplicated = 0usize;

    for item in &parsed {
        match apply_playlog(&tx, item, fallback_card) {
            Ok(v) => {
                if v.get("deduplicated").and_then(|b| b.as_bool()) == Some(true) {
                    deduplicated += 1;
                } else {
                    accepted += 1;
                }
                results.push(v);
            }
            Err(e) => return (500, json!({"ok": false, "error": e.to_string()})),
        }
    }

    if let Err(e) = tx.commit() {
        return (500, json!({"ok": false, "error": e.to_string()}));
    }

    (
        200,
        json!({
            "ok": true,
            "accepted": accepted,
            "deduplicated": deduplicated,
            "total": results.len(),
            "results": results,
        }),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use flate2::write::{GzEncoder, ZlibEncoder};

    #[test]
    fn sync_server_endpoints_compression_and_idempotency() {
        let dir = tempfile::tempdir().unwrap();
        let db_path = dir.path().join("sync.db");
        let server = start_sync_server(SyncServerConfig {
            bind: "127.0.0.1:0".to_string(),
            port: Some(0),
            db_path,
        })
        .unwrap();
        let base = server.base_url();

        // 1. /api/ping
        let ping: Value = ureq::get(&format!("{base}/api/ping"))
            .call()
            .unwrap()
            .into_json()
            .unwrap();
        assert_eq!(ping["ok"], true);

        // 2. /api/auth/login
        let login: Value = ureq::post(&format!("{base}/api/auth/login"))
            .send_json(json!({"card_id": "12345678901234567890", "user_name": "Tester"}))
            .unwrap()
            .into_json()
            .unwrap();
        assert_eq!(login["ok"], true);
        assert_eq!(login["user_name"], "Tester");

        // 3. /api/user/playlog with zlib-compressed body
        let playlog_payload = serde_json::to_vec(&json!({
            "client_tx_id": "tx-001",
            "card_id": "12345678901234567890",
            "music_id": 47,
            "diff_idx": 3,
            "score": 1008500,
            "max_combo": 1200,
            "is_cleared": true,
            "is_full_combo": true,
            "single_rating": 16.50
        }))
        .unwrap();
        let mut zenc = ZlibEncoder::new(Vec::new(), Compression::default());
        zenc.write_all(&playlog_payload).unwrap();
        let zbytes = zenc.finish().unwrap();

        let p1: Value = ureq::post(&format!("{base}/api/user/playlog"))
            .set("Content-Type", "application/json")
            .set("Content-Encoding", "deflate")
            .send_bytes(&zbytes)
            .unwrap()
            .into_json()
            .unwrap();
        assert_eq!(p1["ok"], true);
        assert_eq!(p1["deduplicated"], false);
        assert_eq!(p1["best_score"], 1008500);

        // 4. Replay exact same client_tx_id with gzip body -> deduplicated!
        let mut genc = GzEncoder::new(Vec::new(), Compression::default());
        genc.write_all(&playlog_payload).unwrap();
        let gbytes = genc.finish().unwrap();

        let p2: Value = ureq::post(&format!("{base}/api/user/playlog"))
            .set("Content-Type", "application/json")
            .set("Content-Encoding", "gzip")
            .send_bytes(&gbytes)
            .unwrap()
            .into_json()
            .unwrap();
        assert_eq!(p2["ok"], true);
        assert_eq!(p2["deduplicated"], true);
        assert_eq!(server.playlog_count().unwrap(), 1);

        // 5. /api/user/sync_batch with one duplicate + one new higher score
        let batch: Value = ureq::post(&format!("{base}/api/user/sync_batch"))
            .send_json(json!({
                "card_id": "12345678901234567890",
                "items": [
                    {
                        "client_tx_id": "tx-001",
                        "music_id": 47,
                        "diff_idx": 3,
                        "score": 900000
                    },
                    {
                        "client_tx_id": "tx-002",
                        "music_id": 47,
                        "diff_idx": 3,
                        "score": 1009500,
                        "is_cleared": true,
                        "is_full_combo": true,
                        "is_all_justice": true,
                        "single_rating": 16.95
                    }
                ]
            }))
            .unwrap()
            .into_json()
            .unwrap();
        assert_eq!(batch["accepted"], 1);
        assert_eq!(batch["deduplicated"], 1);
        assert_eq!(server.playlog_count().unwrap(), 2);

        // 6. /api/user/music & /api/user/data
        let music: Value = ureq::get(&format!(
            "{base}/api/user/music?card_id=12345678901234567890"
        ))
        .call()
        .unwrap()
        .into_json()
        .unwrap();
        assert_eq!(music["count"], 1);
        assert_eq!(music["music"][0]["best_score"], 1009500);
        assert_eq!(music["music"][0]["is_all_justice"], true);

        let user_data: Value = ureq::get(&format!(
            "{base}/api/user/data?card_id=12345678901234567890"
        ))
        .call()
        .unwrap()
        .into_json()
        .unwrap();
        assert_eq!(user_data["play_count"], 2);
        assert_eq!(user_data["playlog_count"], 2);

        server.shutdown();
    }
}
