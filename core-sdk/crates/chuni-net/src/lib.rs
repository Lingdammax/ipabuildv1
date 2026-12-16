//! Clean-room `segatools.ini` / `DEVICE/felica.txt` parser, pluggable HTTP/JSON/zlib sync client,
//! and local SQLite offline archive + auto-resync queue (`chuni-net`).
//! Owned by neon-net.

pub mod client;
pub mod codec;
pub mod segatools;
pub mod store;

pub use chuni_types::*;
pub use client::NetSyncClient;
pub use codec::{
    decode_json_body, default_endpoints, is_likely_zlib_header, CompressionMode,
    NetworkCodecConfig, TransportMode,
};
pub use segatools::{
    decode_text_lossless, load_segatools_profile, normalize_and_validate_card_id,
    parse_segatools_ini,
};
pub use store::{
    compute_rank, current_unix_secs, generate_client_tx_id, OfflineQueueStatus, OfflineStore,
    PlayLogInput, PlayLogRecord, RecordPlayLogOutcome, SyncQueueItem, UserMusicBestRecord,
    UserProfileRecord,
};

/// Execute a network/offline action directly from a `SegatoolsProfile` and JSON payload.
pub fn execute_net_request(
    profile: &SegatoolsProfile,
    action: &str,
    payload: serde_json::Value,
) -> ChuniResult<serde_json::Value> {
    let client = NetSyncClient::from_profile(profile.clone())?;
    client.request(action, payload)
}

/// FFI-friendly helper matching `chuni_net_request(profile_json, action, payload_json)`.
pub fn execute_net_request_json(
    profile_json: &str,
    action: &str,
    payload_json: Option<&str>,
) -> ChuniResult<String> {
    let profile: SegatoolsProfile = if profile_json.trim().is_empty() {
        SegatoolsProfile::default()
    } else {
        serde_json::from_str(profile_json)
            .map_err(|e| ChuniError::InvalidArg(format!("invalid profile_json: {e}")))?
    };

    let payload: serde_json::Value = match payload_json.map(str::trim) {
        Some(s) if !s.is_empty() => serde_json::from_str(s)
            .map_err(|e| ChuniError::InvalidArg(format!("invalid payload_json: {e}")))?,
        _ => serde_json::json!({}),
    };

    let resp = execute_net_request(&profile, action, payload)?;
    serde_json::to_string(&resp)
        .map_err(|e| ChuniError::Internal(format!("failed to serialize response JSON: {e}")))
}
