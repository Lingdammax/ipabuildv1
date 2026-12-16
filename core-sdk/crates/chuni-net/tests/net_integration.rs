use chuni_net::{
    execute_net_request_json, load_segatools_profile, normalize_and_validate_card_id,
    CompressionMode, NetSyncClient, NetworkCodecConfig, OfflineStore, PlayLogInput,
    SegatoolsProfile,
};
use flate2::read::{GzDecoder, ZlibDecoder};
use flate2::write::ZlibEncoder;
use flate2::Compression;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::{Read, Write};
use std::net::TcpListener;
use std::path::Path;
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc, Mutex,
};
use std::thread;
use std::time::Duration;
use tempfile::TempDir;

#[derive(Default)]
struct MockServerState {
    received_tx_ids: Vec<String>,
    dedup_tx_ids: HashSet<String>,
    best_scores: HashMap<(String, i32, i32), u32>,
    seen_custom_headers: Vec<String>,
    seen_encodings: Vec<String>,
}

struct MockSyncServer {
    base_url: String,
    state: Arc<Mutex<MockServerState>>,
    stop: Arc<AtomicBool>,
    handle: Option<thread::JoinHandle<()>>,
}

impl MockSyncServer {
    fn start(bind_addr: &str, respond_zlib: bool) -> Self {
        let server = tiny_http::Server::http(bind_addr).expect("start tiny_http mock server");
        let addr = server.server_addr().to_ip().expect("ip addr");
        let base_url = format!("http://{addr}");
        let state = Arc::new(Mutex::new(MockServerState::default()));
        let stop = Arc::new(AtomicBool::new(false));

        let state_bg = Arc::clone(&state);
        let stop_bg = Arc::clone(&stop);

        let handle = thread::spawn(move || {
            while !stop_bg.load(Ordering::Relaxed) {
                match server.recv_timeout(Duration::from_millis(50)) {
                    Ok(Some(mut req)) => {
                        let url = req.url().to_string();
                        let content_encoding = req
                            .headers()
                            .iter()
                            .find(|h| h.field.equiv("Content-Encoding"))
                            .map(|h| h.value.as_str().to_string());
                        let custom_hdr = req
                            .headers()
                            .iter()
                            .find(|h| h.field.equiv("X-Chuni-Test"))
                            .map(|h| h.value.as_str().to_string());

                        let mut raw_body = Vec::new();
                        let _ = req.as_reader().read_to_end(&mut raw_body);

                        let body_bytes = match content_encoding.as_deref() {
                            Some("gzip") => {
                                let mut dec = GzDecoder::new(&raw_body[..]);
                                let mut out = Vec::new();
                                dec.read_to_end(&mut out).expect("gzip decode on server");
                                out
                            }
                            Some("deflate") | Some("zlib") => {
                                let mut dec = ZlibDecoder::new(&raw_body[..]);
                                let mut out = Vec::new();
                                dec.read_to_end(&mut out).expect("zlib decode on server");
                                out
                            }
                            _ => raw_body,
                        };

                        let json_req: Value = if body_bytes.is_empty() {
                            json!({})
                        } else {
                            serde_json::from_slice(&body_bytes).expect("parse server JSON body")
                        };

                        let mut st = state_bg.lock().unwrap();
                        if let Some(h) = custom_hdr {
                            st.seen_custom_headers.push(h);
                        }
                        if let Some(enc) = content_encoding {
                            st.seen_encodings.push(enc);
                        }

                        let resp_val = match url.as_str() {
                            "/api/ping" | "/v2/ping" => {
                                json!({ "ok": true, "server": "mock-chuni-sync", "version": "1.0" })
                            }
                            "/api/auth/login" => {
                                let cid = json_req["card_id"].as_str().unwrap_or("guest");
                                json!({
                                    "ok": true,
                                    "profile": {
                                        "card_id": cid,
                                        "user_name": "SYNC_PLAYER",
                                        "player_rating": 15.25,
                                        "highest_rating": 15.50,
                                        "play_count": 10
                                    }
                                })
                            }
                            "/api/user/data" => {
                                let cid = json_req["card_id"].as_str().unwrap_or("guest");
                                json!({
                                    "ok": true,
                                    "profile": {
                                        "card_id": cid,
                                        "user_name": "SYNC_PLAYER",
                                        "player_rating": 15.25,
                                        "highest_rating": 15.50,
                                        "play_count": 10
                                    }
                                })
                            }
                            "/api/user/music" => {
                                let cid = json_req["card_id"].as_str().unwrap_or("guest");
                                let mut records = Vec::new();
                                for ((c, mid, diff), sc) in &st.best_scores {
                                    if c == cid {
                                        records.push(json!({
                                            "card_id": c,
                                            "music_id": mid,
                                            "diff_idx": diff,
                                            "high_score": sc,
                                            "max_combo": 500,
                                            "is_cleared": true,
                                            "is_full_combo": false,
                                            "is_all_justice": false,
                                            "single_rating": 14.5
                                        }));
                                    }
                                }
                                json!({ "ok": true, "records": records })
                            }
                            "/api/user/playlog" | "/v2/playlog" => {
                                let tx_id = json_req["client_tx_id"]
                                    .as_str()
                                    .unwrap_or("")
                                    .to_string();
                                let cid = json_req["card_id"]
                                    .as_str()
                                    .unwrap_or("guest")
                                    .to_string();
                                let mid = json_req["music_id"].as_i64().unwrap_or(0) as i32;
                                let diff = json_req["diff_idx"].as_i64().unwrap_or(0) as i32;
                                let score = json_req["score"].as_u64().unwrap_or(0) as u32;

                                st.received_tx_ids.push(tx_id.clone());
                                let inserted = st.dedup_tx_ids.insert(tx_id.clone());
                                if inserted {
                                    let entry =
                                        st.best_scores.entry((cid, mid, diff)).or_insert(0);
                                    if score > *entry {
                                        *entry = score;
                                    }
                                }
                                json!({
                                    "ok": true,
                                    "client_tx_id": tx_id,
                                    "duplicate": !inserted,
                                })
                            }
                            "/api/user/sync_batch" => {
                                let items = json_req["items"]
                                    .as_array()
                                    .cloned()
                                    .unwrap_or_default();
                                let mut accepted = 0usize;
                                let mut duplicates = 0usize;
                                for item in items {
                                    let tx_id = item["client_tx_id"]
                                        .as_str()
                                        .unwrap_or("")
                                        .to_string();
                                    let p = &item["payload"];
                                    let cid = item["card_id"]
                                        .as_str()
                                        .unwrap_or("guest")
                                        .to_string();
                                    let mid = p["music_id"].as_i64().unwrap_or(0) as i32;
                                    let diff = p["diff_idx"].as_i64().unwrap_or(0) as i32;
                                    let score = p["score"].as_u64().unwrap_or(0) as u32;
                                    st.received_tx_ids.push(tx_id.clone());
                                    if st.dedup_tx_ids.insert(tx_id) {
                                        accepted += 1;
                                        let entry =
                                            st.best_scores.entry((cid, mid, diff)).or_insert(0);
                                        if score > *entry {
                                            *entry = score;
                                        }
                                    } else {
                                        duplicates += 1;
                                    }
                                }
                                json!({
                                    "ok": true,
                                    "accepted": accepted,
                                    "duplicates": duplicates
                                })
                            }
                            _ => json!({ "ok": false, "error": "not found" }),
                        };

                        let resp_json_bytes = serde_json::to_vec(&resp_val).unwrap();
                        if respond_zlib {
                            let mut enc = ZlibEncoder::new(Vec::new(), Compression::default());
                            enc.write_all(&resp_json_bytes).unwrap();
                            let compressed = enc.finish().unwrap();
                            let response = tiny_http::Response::from_data(compressed)
                                .with_header(
                                    tiny_http::Header::from_bytes(
                                        &b"Content-Type"[..],
                                        &b"application/json"[..],
                                    )
                                    .unwrap(),
                                )
                                .with_header(
                                    tiny_http::Header::from_bytes(
                                        &b"Content-Encoding"[..],
                                        &b"deflate"[..],
                                    )
                                    .unwrap(),
                                )
                                .with_header(
                                    tiny_http::Header::from_bytes(
                                        &b"X-Chuni-Encoding"[..],
                                        &b"zlib"[..],
                                    )
                                    .unwrap(),
                                );
                            let _ = req.respond(response);
                        } else {
                            let response = tiny_http::Response::from_data(resp_json_bytes)
                                .with_header(
                                    tiny_http::Header::from_bytes(
                                        &b"Content-Type"[..],
                                        &b"application/json"[..],
                                    )
                                    .unwrap(),
                                );
                            let _ = req.respond(response);
                        }
                    }
                    Ok(None) => {}
                    Err(_) => break,
                }
            }
        });

        Self {
            base_url,
            state,
            stop,
            handle: Some(handle),
        }
    }
}

impl Drop for MockSyncServer {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(h) = self.handle.take() {
            let _ = h.join();
        }
    }
}

fn reserve_unused_port() -> u16 {
    let listener = TcpListener::bind("127.0.0.1:0").expect("bind ephemeral port");
    let port = listener.local_addr().unwrap().port();
    drop(listener);
    port
}

#[test]
fn test_parse_real_segatools_ini_and_felica_txt() {
    let ini_path = Path::new("E:/Game/mate/bin/segatools.ini");
    if !ini_path.is_file() {
        // Guard for environments without local game folder
        return;
    }

    let profile = load_segatools_profile(ini_path).expect("parse real segatools.ini");
    assert_eq!(profile.default_server, "play.mumur.net");
    assert_eq!(profile.aime_host, "aime.mumur.net");
    assert_eq!(profile.aime_port, 22345);
    assert_eq!(profile.keychip_id, "A624-49778303437");
    assert_eq!(profile.subnet, "192.168.1.0");
    assert_eq!(
        profile.felica_access_code.as_deref(),
        Some("0077B0F971829381")
    );

    // Check key sections were parsed into raw_sections
    assert!(profile.raw_sections.contains_key("vfs"));
    assert!(profile.raw_sections.contains_key("dns"));
    assert!(profile.raw_sections.contains_key("netenv"));
    assert!(profile.raw_sections.contains_key("keychip"));
    assert!(profile.raw_sections.contains_key("aime"));
    assert_eq!(
        profile.raw_sections["vfs"].get("option").map(String::as_str),
        Some("option")
    );
    // Redline guard: offline_db_path MUST stay None and NetSyncClient MUST NOT write into E:/Game/mate/
    assert!(profile.offline_db_path.is_none());
    let client = NetSyncClient::from_profile(profile).expect("init client with temp_dir fallback");
    let resolved_db = client.store().db_path().to_string_lossy().replace('\\', "/");
    assert!(
        !resolved_db.to_ascii_lowercase().starts_with("e:/game/mate"),
        "offline DB must NEVER be created inside read-only E:/Game/mate: {resolved_db}"
    );
}

#[test]
fn test_segatools_20_digit_virtual_card_and_validation() {
    let tmp = TempDir::new().unwrap();
    let device_dir = tmp.path().join("DEVICE");
    fs::create_dir_all(&device_dir).unwrap();

    fs::write(
        tmp.path().join("segatools.ini"),
        "\
[vfs]
amfs=amfs
option=option
[dns]
default=127.0.0.1:18080
AimeDB=127.0.0.1:22345
[keychip]
id=A63E-01A00000001
subnet=192.168.1.0
[aime]
enable=1
",
    )
    .unwrap();

    // 20-digit virtual card with BOM, spaces, and CRLF
    fs::write(
        device_dir.join("felica.txt"),
        "\u{feff}  1234 5678 9012 3456 7890 \r\n",
    )
    .unwrap();

    let profile = load_segatools_profile(&tmp.path().join("segatools.ini")).unwrap();
    assert_eq!(profile.default_server, "127.0.0.1:18080");
    assert_eq!(profile.aime_host, "127.0.0.1");
    assert_eq!(profile.aime_port, 22345);
    assert_eq!(
        profile.felica_access_code.as_deref(),
        Some("12345678901234567890")
    );

    // Validation unit checks
    assert_eq!(
        normalize_and_validate_card_id("0077b0f971829381\r\n").unwrap(),
        "0077B0F971829381"
    );
    assert_eq!(
        normalize_and_validate_card_id("98765432109876543210").unwrap(),
        "98765432109876543210"
    );
    assert!(normalize_and_validate_card_id("   ").is_err());
    assert!(normalize_and_validate_card_id("NOT_A_CARD_ID").is_err());
    assert!(normalize_and_validate_card_id("12345").is_err());
}

#[test]
fn test_pure_offline_sqlite_best_score_preservation_and_reopen() {
    let tmp = TempDir::new().unwrap();
    let db_path = tmp.path().join("user_data").join("chuni_offline.db");
    let card_id = "12345678901234567890";

    {
        let store = OfflineStore::open(&db_path).unwrap();

        // Play 1: 995,000 S+, cleared, no FC
        let o1 = store
            .record_playlog_outbox(
                &PlayLogInput {
                    client_tx_id: "tx-001".to_string(),
                    card_id: card_id.to_string(),
                    user_name: Some("CHUNI_TEST".to_string()),
                    music_id: 1001,
                    diff_idx: 3,
                    score: 995_000,
                    max_combo: 850,
                    justice_critical: 700,
                    justice: 200,
                    attack: 10,
                    miss: 2,
                    is_cleared: true,
                    is_full_combo: false,
                    is_all_justice: false,
                    rank: String::new(),
                    single_rating: 14.80,
                    played_at: Some(1_700_000_001),
                    data_version: Some("2.50.00".to_string()),
                },
                true,
            )
            .unwrap();
        assert!(!o1.duplicate);
        assert_eq!(o1.best.high_score, 995_000);
        assert_eq!(o1.best.rank, "S+");
        assert_eq!(o1.best.play_count, 1);

        // Play 2: Higher score 1,008,200 SSS + FC!
        let o2 = store
            .record_playlog_outbox(
                &PlayLogInput {
                    client_tx_id: "tx-002".to_string(),
                    card_id: card_id.to_string(),
                    music_id: 1001,
                    diff_idx: 3,
                    score: 1_008_200,
                    max_combo: 1024,
                    justice_critical: 950,
                    justice: 70,
                    attack: 4,
                    miss: 0,
                    is_cleared: true,
                    is_full_combo: true,
                    is_all_justice: false,
                    single_rating: 16.05,
                    played_at: Some(1_700_000_002),
                    ..Default::default()
                },
                true,
            )
            .unwrap();
        assert_eq!(o2.best.high_score, 1_008_200);
        assert_eq!(o2.best.max_combo, 1024);
        assert!(o2.best.is_full_combo);
        assert!(!o2.best.is_all_justice);
        assert_eq!(o2.best.rank, "SSS");
        assert!((o2.best.single_rating - 16.05).abs() < 1e-6);
        assert_eq!(o2.best.play_count, 2);

        // Play 3: Lower score 960,000 AAA — MUST NOT downgrade best score/combo/FC/rating!
        let o3 = store
            .record_playlog_outbox(
                &PlayLogInput {
                    client_tx_id: "tx-003".to_string(),
                    card_id: card_id.to_string(),
                    music_id: 1001,
                    diff_idx: 3,
                    score: 960_000,
                    max_combo: 400,
                    is_cleared: true,
                    is_full_combo: false,
                    is_all_justice: false,
                    single_rating: 13.00,
                    played_at: Some(1_700_000_003),
                    data_version: Some("2.60.00".to_string()),
                    ..Default::default()
                },
                true,
            )
            .unwrap();
        assert_eq!(o3.best.high_score, 1_008_200);
        assert_eq!(o3.best.max_combo, 1024);
        assert!(o3.best.is_full_combo);
        assert_eq!(o3.best.rank, "SSS");
        assert!((o3.best.single_rating - 16.05).abs() < 1e-6);
        assert_eq!(o3.best.play_count, 3);
        assert_eq!(o3.profile.play_count, 3);

        // Play 4: Duplicate client_tx_id ("tx-002") — MUST be idempotent!
        let dup = store
            .record_playlog_outbox(
                &PlayLogInput {
                    client_tx_id: "tx-002".to_string(),
                    card_id: card_id.to_string(),
                    music_id: 1001,
                    diff_idx: 3,
                    score: 1_008_200,
                    ..Default::default()
                },
                true,
            )
            .unwrap();
        assert!(dup.duplicate);
        assert_eq!(dup.best.play_count, 3);
        assert_eq!(dup.profile.play_count, 3);
    }

    // Reopen SQLite DB from disk (simulating app restart / v2.60 pack upgrade)
    let reopened = OfflineStore::open(&db_path).unwrap();
    let best = reopened
        .get_user_music_best(card_id, 1001, 3)
        .unwrap()
        .expect("best record preserved");
    assert_eq!(best.high_score, 1_008_200);
    assert_eq!(best.max_combo, 1024);
    assert!(best.is_full_combo);
    assert_eq!(best.play_count, 3);

    let profile = reopened.get_user_profile(card_id).unwrap().unwrap();
    assert_eq!(profile.user_name, "CHUNI_TEST");
    assert_eq!(profile.play_count, 3);
    assert_eq!(profile.last_data_version, "2.60.00");
    assert_eq!(reopened.count_preserved_records().unwrap(), 4); // 1 best + 3 play logs
}

#[test]
fn test_offline_queue_then_server_recovery_and_idempotent_resync() {
    let tmp = TempDir::new().unwrap();
    let db_path = tmp.path().join("user_data").join("chuni_offline.db");
    let port = reserve_unused_port();
    let bind_addr = format!("127.0.0.1:{port}");

    let profile = SegatoolsProfile {
        ini_path: tmp.path().join("segatools.ini").to_string_lossy().into_owned(),
        default_server: format!("http://{bind_addr}"),
        aime_host: "127.0.0.1".to_string(),
        aime_port: 22345,
        keychip_id: "A624-49778303437".to_string(),
        subnet: "192.168.1.0".to_string(),
        felica_access_code: Some("0077B0F971829381".to_string()),
        offline_db_path: Some(db_path.to_string_lossy().into_owned()),
        network_codec_path: None,
        raw_sections: Default::default(),
    };

    let codec = NetworkCodecConfig {
        timeout_ms: 800,
        ..NetworkCodecConfig::default()
    };

    let client = NetSyncClient::with_codec(profile.clone(), codec.clone()).unwrap();

    // 1. While server is offline, ping reports offline=true cleanly
    let ping_off = client.request("ping", json!({})).unwrap();
    assert_eq!(ping_off["online"], json!(false));
    assert_eq!(ping_off["offline"], json!(true));

    // 2. Submit 3 playlogs while offline -> all saved locally & queued!
    for (idx, (mid, score, tx)) in [
        (100, 990_000u32, "offline-tx-1"),
        (100, 1_005_500u32, "offline-tx-2"),
        (205, 1_009_100u32, "offline-tx-3"),
    ]
    .into_iter()
    .enumerate()
    {
        let res = client
            .request(
                "upsert_playlog",
                json!({
                    "client_tx_id": tx,
                    "music_id": mid,
                    "diff_idx": 3,
                    "score": score,
                    "max_combo": 500 + idx * 100,
                    "is_cleared": true,
                    "is_full_combo": score >= 1_005_500,
                    "is_all_justice": score >= 1_009_100,
                    "single_rating": 14.0 + idx as f64
                }),
            )
            .unwrap();
        assert_eq!(res["ok"], json!(true));
        assert_eq!(res["online"], json!(false));
        assert_eq!(res["offline_queued"], json!(true));
        assert_eq!(res["client_tx_id"], json!(tx));
    }

    let status_before = client
        .request("get_offline_status", json!({ "include_items": true }))
        .unwrap();
    assert_eq!(status_before["pending"], json!(3));
    assert_eq!(status_before["synced"], json!(0));
    assert_eq!(status_before["total_play_logs"], json!(3));
    assert_eq!(status_before["total_music_best"], json!(2));

    // 3. Bring up local sync server on the exact port -> flush offline queue!
    let server = MockSyncServer::start(&bind_addr, false);
    assert_eq!(server.base_url, format!("http://{bind_addr}"));

    let flush_res = client.request("flush_offline_queue", json!({})).unwrap();
    assert_eq!(flush_res["ok"], json!(true));
    assert_eq!(flush_res["attempted"], json!(3));
    assert_eq!(flush_res["synced"], json!(3));
    assert_eq!(flush_res["failed"], json!(0));
    assert_eq!(flush_res["remaining_pending"], json!(0));

    let status_after = client.request("get_offline_status", json!({})).unwrap();
    assert_eq!(status_after["pending"], json!(0));
    assert_eq!(status_after["synced"], json!(3));

    // Verify FIFO order & exact server state
    {
        let st = server.state.lock().unwrap();
        assert_eq!(
            st.received_tx_ids,
            vec!["offline-tx-1", "offline-tx-2", "offline-tx-3"]
        );
        assert_eq!(st.dedup_tx_ids.len(), 3);
        assert_eq!(
            st.best_scores.get(&("0077B0F971829381".to_string(), 100, 3)),
            Some(&1_005_500)
        );
        assert_eq!(
            st.best_scores.get(&("0077B0F971829381".to_string(), 205, 3)),
            Some(&1_009_100)
        );
    }

    // 4. Re-sending duplicate client_tx_id online -> idempotent both locally and remotely!
    let dup_res = client
        .request(
            "upsert_playlog",
            json!({
                "client_tx_id": "offline-tx-3",
                "music_id": 205,
                "diff_idx": 3,
                "score": 1_009_100,
                "max_combo": 700,
                "is_cleared": true,
                "is_full_combo": true,
                "is_all_justice": true,
                "single_rating": 16.0
            }),
        )
        .unwrap();
    assert_eq!(dup_res["ok"], json!(true));
    assert_eq!(dup_res["online"], json!(true));
    assert_eq!(dup_res["duplicate"], json!(true));
    assert_eq!(dup_res["remote"]["duplicate"], json!(true));

    // Local DB still has exactly 3 play logs (no dirty duplicate row!)
    let status_dup = client.request("get_offline_status", json!({})).unwrap();
    assert_eq!(status_dup["total_play_logs"], json!(3));
    assert_eq!(status_dup["pending"], json!(0));

    // 5. Verify auto-flush on online action (get_user_data) + FFI helper execute_net_request_json
    let profile_json = serde_json::to_string(&profile).unwrap();
    let user_music_str =
        execute_net_request_json(&profile_json, "get_user_music", Some("{}")).unwrap();
    let user_music: Value = serde_json::from_str(&user_music_str).unwrap();
    assert_eq!(user_music["ok"], json!(true));
    assert_eq!(user_music["online"], json!(true));
    assert_eq!(user_music["count"], json!(2));
}

#[test]
fn test_network_codec_zlib_gzip_custom_headers_and_auto_flush() {
    let tmp = TempDir::new().unwrap();
    let db_path = tmp.path().join("chuni_offline.db");
    let codec_path = tmp.path().join("network_codec.json");

    // Start mock server that responds with zlib-compressed JSON!
    let server = MockSyncServer::start("127.0.0.1:0", true);

    // Write network_codec.json with zlib compression, custom headers, and custom endpoint override
    fs::write(
        &codec_path,
        serde_json::to_string_pretty(&json!({
            "base_url": server.base_url,
            "compression": "zlib",
            "accept_compression": "zlib",
            "timeout_ms": 3000,
            "headers": {
                "X-Chuni-Test": "codec-zlib-ok"
            },
            "endpoints": {
                "ping": "/v2/ping",
                "upsert_playlog": "/v2/playlog"
            },
            "auto_flush_on_online": true
        }))
        .unwrap(),
    )
    .unwrap();

    // First pre-populate an offline queued playlog directly in SQLite
    {
        let store = OfflineStore::open(&db_path).unwrap();
        store
            .record_playlog_outbox(
                &PlayLogInput {
                    client_tx_id: "prequeued-zlib-1".to_string(),
                    card_id: "12345678901234567890".to_string(),
                    music_id: 777,
                    diff_idx: 4,
                    score: 1_007_800,
                    max_combo: 1200,
                    is_cleared: true,
                    is_full_combo: true,
                    single_rating: 16.5,
                    ..Default::default()
                },
                true,
            )
            .unwrap();
    }

    let profile = SegatoolsProfile {
        default_server: "http://127.0.0.1:1".to_string(), // overridden by network_codec.json base_url!
        felica_access_code: Some("12345678901234567890".to_string()),
        offline_db_path: Some(db_path.to_string_lossy().into_owned()),
        network_codec_path: Some(codec_path.to_string_lossy().into_owned()),
        ..Default::default()
    };

    let client = NetSyncClient::from_profile(profile.clone()).unwrap();
    assert_eq!(client.codec().compression, CompressionMode::Zlib);

    // Calling ping when online should talk over zlib + custom header AND auto-flush prequeued item!
    let ping_res = client.request("ping", json!({})).unwrap();
    assert_eq!(ping_res["ok"], json!(true));
    assert_eq!(ping_res["online"], json!(true));
    assert_eq!(ping_res["remote"]["server"], json!("mock-chuni-sync"));
    assert_eq!(ping_res["auto_flushed"]["synced"], json!(1));
    assert_eq!(ping_res["offline_status"]["pending"], json!(0));
    assert_eq!(ping_res["offline_status"]["synced"], json!(1));

    // Also test gzip mode
    let mut gzip_codec = client.codec().clone();
    gzip_codec.compression = CompressionMode::Gzip;
    let gzip_client = NetSyncClient::with_codec(profile, gzip_codec).unwrap();
    let login_res = gzip_client
        .request("auth_login", json!({ "user_name": "GZIP_USER" }))
        .unwrap();
    assert_eq!(login_res["ok"], json!(true));
    assert_eq!(login_res["online"], json!(true));
    assert_eq!(login_res["profile"]["user_name"], json!("SYNC_PLAYER"));

    {
        let st = server.state.lock().unwrap();
        assert!(st.dedup_tx_ids.contains("prequeued-zlib-1"));
        assert!(st.seen_custom_headers.iter().any(|h| h == "codec-zlib-ok"));
        assert!(st.seen_encodings.iter().any(|e| e == "deflate"));
        assert!(st.seen_encodings.iter().any(|e| e == "gzip"));
    }
}

#[test]
fn test_flush_offline_queue_batch_mode_and_retry_failure() {
    let tmp = TempDir::new().unwrap();
    let db_path = tmp.path().join("batch_offline.db");
    let port = reserve_unused_port();
    let bind_addr = format!("127.0.0.1:{port}");

    let profile = SegatoolsProfile {
        default_server: format!("http://{bind_addr}"),
        felica_access_code: Some("12345678901234567890".to_string()),
        offline_db_path: Some(db_path.to_string_lossy().into_owned()),
        ..Default::default()
    };
    let codec = NetworkCodecConfig {
        timeout_ms: 600,
        max_retries: 2,
        ..NetworkCodecConfig::default()
    };

    let client = NetSyncClient::with_codec(profile, codec).unwrap();

    // Enqueue 2 items while offline
    for i in 1..=2 {
        let r = client
            .request(
                "upsert_playlog",
                json!({
                    "client_tx_id": format!("batch-tx-{i}"),
                    "music_id": 500 + i,
                    "diff_idx": 3,
                    "score": 1_000_000 + i * 1000,
                    "max_combo": 600,
                    "is_cleared": true,
                    "single_rating": 15.0
                }),
            )
            .unwrap();
        assert_eq!(r["offline_queued"], json!(true));
    }

    // Attempt flush while still offline -> increments retry_count without crashing
    let failed_flush = client.request("flush_offline_queue", json!({})).unwrap();
    assert_eq!(failed_flush["ok"], json!(false));
    assert_eq!(failed_flush["remaining_pending"], json!(2));

    // Start server and flush in batch mode via /api/user/sync_batch
    let server = MockSyncServer::start(&bind_addr, false);
    let batch_res = client
        .request("flush_offline_queue", json!({ "use_batch": true }))
        .unwrap();
    assert_eq!(batch_res["ok"], json!(true));
    assert_eq!(batch_res["mode"], json!("batch"));
    assert_eq!(batch_res["synced"], json!(2));
    assert_eq!(batch_res["remaining_pending"], json!(0));

    let st = server.state.lock().unwrap();
    assert!(st.dedup_tx_ids.contains("batch-tx-1"));
    assert!(st.dedup_tx_ids.contains("batch-tx-2"));
}

#[test]
fn test_plaintext_http_zlib_json_custom_private_server_compat() {
    let tmp = TempDir::new().unwrap();
    let device_dir = tmp.path().join("DEVICE");
    fs::create_dir_all(&device_dir).unwrap();
    let db_path = tmp.path().join("private_offline.db");

    // Start a custom plaintext HTTP + raw-zlib/JSON mock private server (ChuniServlet-style routes)
    let server = tiny_http::Server::http("127.0.0.1:0").expect("start private mock server");
    let addr = server.server_addr().to_ip().unwrap();
    let stop = Arc::new(AtomicBool::new(false));
    let seen_requests = Arc::new(Mutex::new(Vec::<(String, String, String, String, bool)>::new()));

    let stop_bg = Arc::clone(&stop);
    let seen_bg = Arc::clone(&seen_requests);
    let handle = thread::spawn(move || {
        while !stop_bg.load(Ordering::Relaxed) {
            match server.recv_timeout(Duration::from_millis(50)) {
                Ok(Some(mut req)) => {
                    let url = req.url().to_string();
                    let ua = req
                        .headers()
                        .iter()
                        .find(|h| h.field.equiv("User-Agent"))
                        .map(|h| h.value.as_str().to_string())
                        .unwrap_or_default();
                    let keychip = req
                        .headers()
                        .iter()
                        .find(|h| h.field.equiv("X-Keychip-Id"))
                        .map(|h| h.value.as_str().to_string())
                        .unwrap_or_default();
                    let aime = req
                        .headers()
                        .iter()
                        .find(|h| h.field.equiv("X-Aime-Id"))
                        .map(|h| h.value.as_str().to_string())
                        .unwrap_or_default();

                    let mut raw_body = Vec::new();
                    let _ = req.as_reader().read_to_end(&mut raw_body);

                    let was_zlib = chuni_net::is_likely_zlib_header(&raw_body);
                    let decoded = if was_zlib {
                        let mut dec = ZlibDecoder::new(&raw_body[..]);
                        let mut out = Vec::new();
                        dec.read_to_end(&mut out).expect("decompress zlib request");
                        out
                    } else {
                        raw_body
                    };
                    let body_json: Value = serde_json::from_slice(&decoded).expect("valid JSON");

                    seen_bg
                        .lock()
                        .unwrap()
                        .push((url.clone(), ua, keychip, aime, was_zlib));

                    match url.as_str() {
                        // Return raw RFC 1950 zlib JSON WITHOUT Content-Encoding header!
                        "/ChuniServlet/GetGameSettingApi" => {
                            let resp_bytes = serde_json::to_vec(&json!({
                                "ok": true,
                                "gameVersion": "2.50.00",
                                "mode": "plaintext_zlib"
                            }))
                            .unwrap();
                            let mut enc = ZlibEncoder::new(Vec::new(), Compression::default());
                            enc.write_all(&resp_bytes).unwrap();
                            let zbytes = enc.finish().unwrap();
                            let resp = tiny_http::Response::from_data(zbytes).with_header(
                                tiny_http::Header::from_bytes(
                                    &b"Content-Type"[..],
                                    &b"application/octet-stream"[..],
                                )
                                .unwrap(),
                            );
                            let _ = req.respond(resp);
                        }
                        // Return plain uncompressed JSON (testing adaptive decoder fallback!)
                        "/ChuniServlet/GetUserDataApi" => {
                            let cid = body_json["card_id"].as_str().unwrap_or("");
                            let resp_bytes = serde_json::to_vec(&json!({
                                "ok": true,
                                "card_id": cid,
                                "user_name": "AQUA_PLAIN",
                                "player_rating": 15.88,
                                "highest_rating": 16.02,
                                "play_count": 42
                            }))
                            .unwrap();
                            let resp = tiny_http::Response::from_data(resp_bytes).with_header(
                                tiny_http::Header::from_bytes(
                                    &b"Content-Type"[..],
                                    &b"application/json"[..],
                                )
                                .unwrap(),
                            );
                            let _ = req.respond(resp);
                        }
                        // Return raw RFC 1950 zlib JSON with explicit deflate header
                        "/ChuniServlet/UpsertUserAllApi" => {
                            let tx = body_json["client_tx_id"].as_str().unwrap_or("");
                            let resp_bytes = serde_json::to_vec(&json!({
                                "ok": true,
                                "returnCode": 1,
                                "client_tx_id": tx
                            }))
                            .unwrap();
                            let mut enc = ZlibEncoder::new(Vec::new(), Compression::default());
                            enc.write_all(&resp_bytes).unwrap();
                            let zbytes = enc.finish().unwrap();
                            let resp = tiny_http::Response::from_data(zbytes)
                                .with_header(
                                    tiny_http::Header::from_bytes(
                                        &b"Content-Type"[..],
                                        &b"application/json"[..],
                                    )
                                    .unwrap(),
                                )
                                .with_header(
                                    tiny_http::Header::from_bytes(
                                        &b"Content-Encoding"[..],
                                        &b"deflate"[..],
                                    )
                                    .unwrap(),
                                );
                            let _ = req.respond(resp);
                        }
                        _ => {
                            let _ = req.respond(
                                tiny_http::Response::from_string("{\"ok\":false}")
                                    .with_status_code(404),
                            );
                        }
                    }
                }
                Ok(None) => {}
                Err(_) => break,
            }
        }
    });

    // Write custom segatools.ini pointing directly at the local custom server domain:port
    fs::write(
        tmp.path().join("segatools.ini"),
        format!(
            "\
[dns]
default={addr}
AimeDB={addr}
[keychip]
id=A63E-01A99887766
subnet=192.168.1.0
[aime]
enable=1
[chuniport]
offline_db_path={}
",
            db_path.to_string_lossy().replace('\\', "/")
        ),
    )
    .unwrap();
    fs::write(device_dir.join("felica.txt"), "11223344556677889900\r\n").unwrap();

    // Auto-discovered sibling network_codec.json configuring plaintext_zlib_json mode + ChuniServlet routes
    fs::write(
        tmp.path().join("network_codec.json"),
        serde_json::to_string_pretty(&json!({
            "transport_mode": "plaintext_zlib_json",
            "path_prefix": "/ChuniServlet",
            "timeout_ms": 3000,
            "headers": {
                "User-Agent": "ChuniPort-Plaintext/1.0",
                "Content-Encoding": "deflate"
            },
            "endpoints": {
                "ping": "/GetGameSettingApi",
                "get_user_data": "/GetUserDataApi",
                "upsert_playlog": "/UpsertUserAllApi"
            }
        }))
        .unwrap(),
    )
    .unwrap();

    let profile = load_segatools_profile(&tmp.path().join("segatools.ini")).unwrap();
    assert_eq!(profile.default_server, addr.to_string());
    assert!(profile.network_codec_path.is_some());

    let client = NetSyncClient::from_profile(profile.clone()).unwrap();
    assert_eq!(
        client.codec().transport_mode,
        chuni_net::TransportMode::PlaintextZlibJson
    );
    assert_eq!(client.codec().effective_compression(), CompressionMode::Zlib);
    assert_eq!(
        client.effective_base_url().as_deref(),
        Some(format!("http://{addr}").as_str())
    );

    // 1. Bidirectional zlib JSON (server responds with raw zlib WITHOUT Content-Encoding header)
    let ping_res = client.request("ping", json!({})).unwrap();
    assert_eq!(ping_res["ok"], json!(true));
    assert_eq!(ping_res["online"], json!(true));
    assert_eq!(ping_res["remote"]["mode"], json!("plaintext_zlib"));
    assert_eq!(ping_res["remote"]["gameVersion"], json!("2.50.00"));

    // 2. Zlib request -> plain uncompressed JSON response (adaptive decoding!)
    let user_res = client.request("get_user_data", json!({})).unwrap();
    assert_eq!(user_res["ok"], json!(true));
    assert_eq!(user_res["online"], json!(true));
    assert_eq!(user_res["profile"]["user_name"], json!("AQUA_PLAIN"));
    assert_eq!(user_res["profile"]["play_count"], json!(42));

    // 3. Upsert playlog over zlib JSON
    let play_res = client
        .request(
            "upsert_playlog",
            json!({
                "client_tx_id": "chuni-servlet-tx-1",
                "music_id": 2501,
                "diff_idx": 3,
                "score": 1_009_500,
                "max_combo": 1500,
                "is_cleared": true,
                "is_full_combo": true,
                "is_all_justice": true,
                "single_rating": 16.95
            }),
        )
        .unwrap();
    assert_eq!(play_res["ok"], json!(true));
    assert_eq!(play_res["online"], json!(true));
    assert_eq!(play_res["offline_queued"], json!(false));
    assert_eq!(play_res["remote"]["returnCode"], json!(1));

    // 4. Plaintext mode with compress_request=false sends uncompressed JSON cleanly
    let mut plain_codec = client.codec().clone();
    plain_codec.compress_request = Some(false);
    plain_codec.base_url = Some(format!("https://{addr}")); // verifies plaintext http:// downgrade
    let plain_client = NetSyncClient::with_codec(profile, plain_codec).unwrap();
    assert_eq!(
        plain_client.effective_base_url().as_deref(),
        Some(format!("http://{addr}").as_str())
    );
    let plain_user = plain_client.request("get_user_data", json!({})).unwrap();
    assert_eq!(plain_user["online"], json!(true));
    assert_eq!(plain_user["profile"]["user_name"], json!("AQUA_PLAIN"));

    stop.store(true, Ordering::Relaxed);
    let _ = handle.join();

    let seen = seen_requests.lock().unwrap();
    assert_eq!(seen.len(), 4);
    assert_eq!(seen[0].0, "/ChuniServlet/GetGameSettingApi");
    assert_eq!(seen[0].1, "ChuniPort-Plaintext/1.0");
    assert_eq!(seen[0].2, "A63E-01A99887766");
    assert_eq!(seen[0].3, "11223344556677889900");
    assert!(seen[0].4, "expected zlib request body in plaintext_zlib_json mode");
    assert!(seen[1].4, "expected zlib request body on GetUserDataApi");
    assert!(seen[2].4, "expected zlib request body on UpsertUserAllApi");
    assert!(!seen[3].4, "expected plain JSON request when compress_request=false");
}
