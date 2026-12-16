//! End-to-end integration test:
//! Launches `chuni-sync-server`, exercises `chuni-ffi` (`chuni_net_load_segatools` + `chuni_net_request`)
//! across online sync -> server shutdown & offline SQLite queueing -> server restart & automatic resync.

use chuni_core::{
    chuni_last_error, chuni_net_load_segatools, chuni_net_request, chuni_string_free,
};
use chuni_sync_server::{start_sync_server, SyncServerConfig};
use serde_json::{json, Value};
use std::ffi::{c_char, CStr, CString};

unsafe fn take_ffi_json(ptr: *mut c_char, op: &str) -> Value {
    if ptr.is_null() {
        let err = CStr::from_ptr(chuni_last_error()).to_string_lossy().into_owned();
        panic!("FFI `{op}` returned NULL; last_error={err}");
    }
    let s = CStr::from_ptr(ptr).to_str().unwrap().to_owned();
    chuni_string_free(ptr);
    serde_json::from_str(&s).unwrap_or_else(|e| panic!("invalid JSON from `{op}`: {e}\nraw={s}"))
}

fn ffi_net_req(profile_json: &str, action: &str, payload: &Value) -> Value {
    let p_cstr = CString::new(profile_json).unwrap();
    let a_cstr = CString::new(action).unwrap();
    let body_cstr = CString::new(payload.to_string()).unwrap();
    unsafe {
        let ptr = chuni_net_request(p_cstr.as_ptr(), a_cstr.as_ptr(), body_cstr.as_ptr());
        take_ffi_json(ptr, action)
    }
}

#[test]
fn ffi_e2e_online_offline_queue_and_reconnect_resync() {
    let tmp = tempfile::tempdir().unwrap();
    let server_db = tmp.path().join("server_sync.db");
    let offline_db = tmp.path().join("client_offline.db");

    // 1. Start chuni-sync-server on an ephemeral port
    let server1 = start_sync_server(SyncServerConfig {
        bind: "127.0.0.1:0".to_string(),
        port: Some(0),
        db_path: server_db.clone(),
    })
    .unwrap();
    let server_addr = server1.addr();
    let base_url = server1.base_url();

    // 2. Write plaintext segatools.ini + DEVICE/felica.txt
    let bin_dir = tmp.path().join("game_bin");
    let device_dir = bin_dir.join("DEVICE");
    std::fs::create_dir_all(&device_dir).unwrap();
    std::fs::write(device_dir.join("felica.txt"), "12345678901234567890\n").unwrap();

    let ini_path = bin_dir.join("segatools.ini");
    let ini_content = format!(
        "[dns]\ndefault={base_url}\n[aime]\nhost=127.0.0.1\nport={}\n[keychip]\nid=A63E-01A88888888\nsubnet=127.0.0.1\n",
        server_addr.port()
    );
    std::fs::write(&ini_path, ini_content).unwrap();

    // 3. Load segatools.ini via C-ABI FFI `chuni_net_load_segatools`
    let ini_cstr = CString::new(ini_path.to_str().unwrap()).unwrap();
    let mut profile: Value =
        unsafe { take_ffi_json(chuni_net_load_segatools(ini_cstr.as_ptr()), "load_segatools") };
    assert_eq!(profile["felica_access_code"], "12345678901234567890");
    assert_eq!(profile["default_server"], base_url);
    profile["offline_db_path"] = json!(offline_db.to_str().unwrap());
    let profile_json = profile.to_string();

    // 4. Online sync: ping, auth_login, upsert_playlog
    let ping = ffi_net_req(&profile_json, "ping", &json!({}));
    assert_eq!(ping["ok"], true);

    let login = ffi_net_req(
        &profile_json,
        "auth_login",
        &json!({"user_name": "FFI_E2E_PLAYER"}),
    );
    assert_eq!(login["ok"], true);

    let online_log = ffi_net_req(
        &profile_json,
        "upsert_playlog",
        &json!({
            "client_tx_id": "ffi-e2e-tx-1",
            "music_id": 18,
            "diff_idx": 3,
            "score": 1007800,
            "max_combo": 900,
            "is_cleared": true,
            "is_full_combo": true,
            "single_rating": 15.80
        }),
    );
    assert_eq!(online_log["ok"], true);
    assert_ne!(online_log["offline_queued"], true);
    assert_eq!(server1.playlog_count().unwrap(), 1);

    // 5. Shut down sync server to simulate network outage
    server1.shutdown();

    let off1 = ffi_net_req(
        &profile_json,
        "upsert_playlog",
        &json!({
            "client_tx_id": "ffi-e2e-tx-2",
            "music_id": 37,
            "diff_idx": 3,
            "score": 1009200,
            "max_combo": 1100,
            "is_cleared": true,
            "is_full_combo": true,
            "is_all_justice": true,
            "single_rating": 16.45
        }),
    );
    assert_eq!(off1["offline_queued"], true);

    let off2 = ffi_net_req(
        &profile_json,
        "upsert_playlog",
        &json!({
            "client_tx_id": "ffi-e2e-tx-3",
            "music_id": 18,
            "diff_idx": 3,
            "score": 1009500,
            "max_combo": 950,
            "is_cleared": true,
            "is_full_combo": true,
            "is_all_justice": true,
            "single_rating": 16.10
        }),
    );
    assert_eq!(off2["offline_queued"], true);

    let status_offline = ffi_net_req(&profile_json, "get_offline_status", &json!({}));
    assert_eq!(status_offline["pending"], 2);

    // 6. Restart sync server on the SAME port & SAME SQLite database
    let server2 = start_sync_server(SyncServerConfig {
        bind: server_addr.to_string(),
        port: None,
        db_path: server_db.clone(),
    })
    .unwrap();

    // Flush offline queue via FFI
    let flush = ffi_net_req(&profile_json, "flush_offline_queue", &json!({}));
    assert_eq!(flush["ok"], true);
    assert_eq!(server2.playlog_count().unwrap(), 3);

    // Verify offline queue is now completely drained
    let status_after = ffi_net_req(&profile_json, "get_offline_status", &json!({}));
    assert_eq!(status_after["pending"], 0);

    // Verify server best scores reflect both online and re-synced offline playlogs
    let music = ffi_net_req(&profile_json, "get_user_music", &json!({}));
    assert_eq!(music["ok"], true);
    let music_arr = music["music"]
        .as_array()
        .or_else(|| music["server"]["music"].as_array())
        .or_else(|| music["records"].as_array())
        .expect("music array in get_user_music response");
    assert!(music_arr.len() >= 2, "expected at least 2 synced music records, got {music}");

    server2.shutdown();
}
