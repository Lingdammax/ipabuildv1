use crate::codec::{decode_json_body, CompressionMode, NetworkCodecConfig, TransportMode};
use crate::store::{
    OfflineStore, PlayLogInput, UserMusicBestRecord,
};
use chuni_types::{ChuniError, ChuniResult, SegatoolsProfile};
use serde_json::{json, Value};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::time::Duration;

const DEFAULT_OFFLINE_CARD_ID: &str = "00000000000000000000";

enum HttpCallError {
    NoServerConfigured,
    Transport(String),
    HttpStatus { status: u16, body: String },
    Decode(String),
}

impl HttpCallError {
    fn is_transport(&self) -> bool {
        matches!(self, Self::Transport(_) | Self::NoServerConfigured)
    }

    fn message(&self) -> String {
        match self {
            Self::NoServerConfigured => "no remote sync server configured (offline-only mode)".to_string(),
            Self::Transport(s) => format!("transport error: {s}"),
            Self::HttpStatus { status, body } => {
                if body.is_empty() {
                    format!("http status {status}")
                } else {
                    format!("http status {status}: {body}")
                }
            }
            Self::Decode(s) => format!("decode error: {s}"),
        }
    }
}

/// Pluggable clean-room HTTP/JSON/zlib sync client backed by local SQLite offline storage & sync queue.
pub struct NetSyncClient {
    profile: SegatoolsProfile,
    codec: NetworkCodecConfig,
    store: OfflineStore,
    agent: ureq::Agent,
}

impl NetSyncClient {
    /// Construct a `NetSyncClient` from a `SegatoolsProfile`.
    /// Automatically loads `network_codec.json` if `profile.network_codec_path` is set,
    /// and opens SQLite offline DB at `profile.offline_db_path` (or sibling `user_data/chuni_offline.db`).
    pub fn from_profile(profile: SegatoolsProfile) -> ChuniResult<Self> {
        let mut codec = match profile.network_codec_path.as_deref() {
            Some(path) if !path.trim().is_empty() => {
                NetworkCodecConfig::load_from_file(Path::new(path))?
            }
            _ => NetworkCodecConfig::default(),
        };
        // Optional segatools.ini [chuniport] transport_mode / path_prefix hint when no explicit codec file overrides it
        if profile.network_codec_path.is_none() {
            if let Some(sec) = profile
                .raw_sections
                .iter()
                .find(|(k, _)| k.eq_ignore_ascii_case("chuniport"))
                .map(|(_, v)| v)
            {
                if let Some(mode) = sec
                    .iter()
                    .find(|(k, _)| k.eq_ignore_ascii_case("transport_mode"))
                    .map(|(_, v)| v.trim().to_ascii_lowercase())
                {
                    if mode == "plaintext_zlib_json" {
                        codec.transport_mode = TransportMode::PlaintextZlibJson;
                    }
                }
                if let Some(prefix) = sec
                    .iter()
                    .find(|(k, _)| k.eq_ignore_ascii_case("path_prefix"))
                    .map(|(_, v)| v.trim())
                    .filter(|s| !s.is_empty())
                {
                    codec.path_prefix = Some(prefix.to_string());
                }
            }
        }
        Self::with_codec(profile, codec)
    }

    /// Construct a `NetSyncClient` with an explicit `NetworkCodecConfig`.
    pub fn with_codec(profile: SegatoolsProfile, codec: NetworkCodecConfig) -> ChuniResult<Self> {
        let db_path = resolve_offline_db_path(&profile);
        let store = if db_path == Path::new(":memory:") {
            OfflineStore::open_in_memory()?
        } else {
            OfflineStore::open(&db_path)?
        };
        let timeout = Duration::from_millis(codec.timeout_ms.max(100));
        let agent = ureq::AgentBuilder::new()
            .timeout_connect(timeout)
            .timeout_read(timeout)
            .timeout_write(timeout)
            .build();

        Ok(Self {
            profile,
            codec,
            store,
            agent,
        })
    }

    pub fn profile(&self) -> &SegatoolsProfile {
        &self.profile
    }

    pub fn codec(&self) -> &NetworkCodecConfig {
        &self.codec
    }

    pub fn store(&self) -> &OfflineStore {
        &self.store
    }

    /// Resolve effective HTTP base URL (`codec.base_url` overrides `profile.default_server`).
    /// In `TransportMode::PlaintextZlibJson`, always forces plaintext `http://` (no TLS).
    pub fn effective_base_url(&self) -> Option<String> {
        let raw = self
            .codec
            .base_url
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .or_else(|| {
                let s = self.profile.default_server.trim();
                if s.is_empty() {
                    None
                } else {
                    Some(s)
                }
            })?;

        let normalized = if let Some(rest) = raw.strip_prefix("https://") {
            if self.codec.transport_mode == TransportMode::PlaintextZlibJson {
                format!("http://{rest}")
            } else {
                raw.to_string()
            }
        } else if raw.starts_with("http://") {
            raw.to_string()
        } else {
            format!("http://{raw}")
        };
        Some(normalized.trim_end_matches('/').to_string())
    }

    fn resolve_card_id(&self, payload: &Value) -> String {
        payload
            .get("card_id")
            .or_else(|| payload.get("access_code"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToOwned::to_owned)
            .or_else(|| {
                self.profile
                    .felica_access_code
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(ToOwned::to_owned)
            })
            .unwrap_or_else(|| DEFAULT_OFFLINE_CARD_ID.to_string())
    }

    /// Dispatch a high-level action (`ping`, `auth_login`, `get_user_data`, `get_user_music`,
    /// `upsert_playlog`, `flush_offline_queue`, `get_offline_status`).
    pub fn request(&self, action: &str, payload: Value) -> ChuniResult<Value> {
        let normalized_action = action.trim();
        match normalized_action {
            "ping" => self.action_ping(payload),
            "auth_login" => self.action_auth_login(payload),
            "get_user_data" => self.action_get_user_data(payload),
            "get_user_music" => self.action_get_user_music(payload),
            "upsert_playlog" => self.action_upsert_playlog(payload),
            "flush_offline_queue" => self.action_flush_offline_queue(payload),
            "get_offline_status" => self.action_get_offline_status(payload),
            other => Err(ChuniError::InvalidArg(format!(
                "unsupported chuni-net action '{other}'; expected one of: ping, auth_login, get_user_data, get_user_music, upsert_playlog, flush_offline_queue, get_offline_status"
            ))),
        }
    }

    fn build_url(&self, action: &str, card_id_hint: Option<&str>) -> Result<String, HttpCallError> {
        let base = self
            .effective_base_url()
            .ok_or(HttpCallError::NoServerConfigured)?;
        let raw_path = self
            .codec
            .endpoint_for(action)
            .ok_or_else(|| HttpCallError::Decode(format!("missing endpoint for action '{action}'")))?;

        let mut expanded = raw_path
            .replace("{action}", action)
            .replace("{keychip_id}", &self.profile.keychip_id);
        if let Some(cid) = card_id_hint.or(self.profile.felica_access_code.as_deref()) {
            expanded = expanded.replace("{card_id}", cid);
        }

        if expanded.starts_with("http://") || expanded.starts_with("https://") {
            return Ok(expanded);
        }

        let norm_path = if expanded.starts_with('/') {
            expanded
        } else {
            format!("/{expanded}")
        };

        if let Some(prefix) = self
            .codec
            .path_prefix
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            let norm_prefix = format!("/{}", prefix.trim_matches('/'));
            if norm_path.starts_with(&norm_prefix) {
                Ok(format!("{base}{norm_path}"))
            } else {
                Ok(format!("{base}{norm_prefix}{norm_path}"))
            }
        } else {
            Ok(format!("{base}{norm_path}"))
        }
    }

    fn has_custom_header(&self, name: &str) -> bool {
        self.codec
            .headers
            .keys()
            .any(|k| k.eq_ignore_ascii_case(name))
    }

    fn send_json_post(&self, action: &str, body: &Value) -> Result<Value, HttpCallError> {
        let card_hint = body
            .get("card_id")
            .and_then(Value::as_str)
            .or(self.profile.felica_access_code.as_deref());
        let url = self.build_url(action, card_hint)?;
        let (encoded, content_encoding) = self
            .codec
            .encode_json_body(body)
            .map_err(|e| HttpCallError::Decode(e.to_string()))?;

        let mut req = self.agent.post(&url);
        if !self.has_custom_header("Content-Type") {
            req = req.set("Content-Type", "application/json");
        }
        if !self.has_custom_header("Content-Encoding") {
            if let Some(enc) = content_encoding.as_deref() {
                req = req.set("Content-Encoding", enc);
            }
        }
        if self.codec.effective_compression() == CompressionMode::Zlib
            && !self.has_custom_header("X-Chuni-Encoding")
        {
            req = req.set("X-Chuni-Encoding", "zlib");
        }
        if let Some(accept_enc) = self.codec.accept_encoding_header() {
            if !self.has_custom_header("Accept-Encoding") {
                req = req.set("Accept-Encoding", accept_enc);
            }
            if !self.has_custom_header("X-Chuni-Response-Encoding") {
                req = req.set("X-Chuni-Response-Encoding", accept_enc);
            }
        }
        if !self.profile.keychip_id.is_empty() {
            if !self.has_custom_header("X-Chuni-Keychip") {
                req = req.set("X-Chuni-Keychip", &self.profile.keychip_id);
            }
            if !self.has_custom_header("X-Keychip-Id") {
                req = req.set("X-Keychip-Id", &self.profile.keychip_id);
            }
        }
        if let Some(cid) = card_hint.filter(|s| !s.trim().is_empty()) {
            if !self.has_custom_header("X-Aime-Id") {
                req = req.set("X-Aime-Id", cid);
            }
        }
        for (k, v) in &self.codec.headers {
            req = req.set(k, v);
        }

        match req.send_bytes(&encoded) {
            Ok(resp) => Self::read_response_json(resp),
            Err(ureq::Error::Status(status, resp)) => {
                let body_str = resp.into_string().unwrap_or_default();
                Err(HttpCallError::HttpStatus {
                    status,
                    body: body_str,
                })
            }
            Err(ureq::Error::Transport(t)) => Err(HttpCallError::Transport(t.to_string())),
        }
    }

    fn send_get(&self, action: &str) -> Result<Value, HttpCallError> {
        let url = self.build_url(action, None)?;
        let mut req = self.agent.get(&url);
        if let Some(accept_enc) = self.codec.accept_encoding_header() {
            if !self.has_custom_header("Accept-Encoding") {
                req = req.set("Accept-Encoding", accept_enc);
            }
            if !self.has_custom_header("X-Chuni-Response-Encoding") {
                req = req.set("X-Chuni-Response-Encoding", accept_enc);
            }
        }
        for (k, v) in &self.codec.headers {
            req = req.set(k, v);
        }
        match req.call() {
            Ok(resp) => Self::read_response_json(resp),
            Err(ureq::Error::Status(status, resp)) => {
                let body_str = resp.into_string().unwrap_or_default();
                Err(HttpCallError::HttpStatus {
                    status,
                    body: body_str,
                })
            }
            Err(ureq::Error::Transport(t)) => Err(HttpCallError::Transport(t.to_string())),
        }
    }

    fn read_response_json(resp: ureq::Response) -> Result<Value, HttpCallError> {
        let content_encoding = resp
            .header("X-Chuni-Encoding")
            .or_else(|| resp.header("Content-Encoding"))
            .map(ToOwned::to_owned);
        let mut buf = Vec::new();
        resp.into_reader()
            .read_to_end(&mut buf)
            .map_err(|e| HttpCallError::Transport(format!("failed reading response body: {e}")))?;
        decode_json_body(&buf, content_encoding.as_deref())
            .map_err(|e| HttpCallError::Decode(e.to_string()))
    }

    fn maybe_auto_flush(&self) -> Option<Value> {
        if !self.codec.auto_flush_on_online {
            return None;
        }
        let status = self.store.get_offline_status().ok()?;
        if status.pending == 0 {
            return None;
        }
        self.action_flush_offline_queue(json!({})).ok()
    }

    fn action_ping(&self, payload: Value) -> ChuniResult<Value> {
        let body = if payload.is_object() {
            payload
        } else {
            json!({})
        };

        let remote_res = match self.send_json_post("ping", &body) {
            Err(HttpCallError::HttpStatus { status: 405, .. }) => self.send_get("ping"),
            other => other,
        };

        match remote_res {
            Ok(remote) => {
                let auto_flushed = self.maybe_auto_flush();
                let offline_status = self.store.get_offline_status()?;
                Ok(json!({
                    "ok": true,
                    "online": true,
                    "offline": false,
                    "server": self.effective_base_url(),
                    "remote": remote,
                    "offline_status": offline_status,
                    "auto_flushed": auto_flushed,
                }))
            }
            Err(err) => {
                let offline_status = self.store.get_offline_status()?;
                Ok(json!({
                    "ok": false,
                    "online": false,
                    "offline": true,
                    "server": self.effective_base_url(),
                    "error": err.message(),
                    "offline_status": offline_status,
                }))
            }
        }
    }

    fn action_auth_login(&self, payload: Value) -> ChuniResult<Value> {
        let card_id = self.resolve_card_id(&payload);
        let req_user_name = payload
            .get("user_name")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty());

        let local_profile = self.store.ensure_user_profile(&card_id, req_user_name)?;

        let req_body = json!({
            "card_id": card_id,
            "keychip_id": self.profile.keychip_id,
            "user_name": req_user_name.unwrap_or(&local_profile.user_name),
        });

        match self.send_json_post("auth_login", &req_body) {
            Ok(remote) => {
                let merged_profile = self.merge_profile_from_remote(&card_id, &remote)?;
                let auto_flushed = self.maybe_auto_flush();
                let offline_status = self.store.get_offline_status()?;
                Ok(json!({
                    "ok": true,
                    "online": true,
                    "offline": false,
                    "profile": merged_profile,
                    "remote": remote,
                    "offline_status": offline_status,
                    "auto_flushed": auto_flushed,
                }))
            }
            Err(err) => {
                let offline_status = self.store.get_offline_status()?;
                Ok(json!({
                    "ok": true,
                    "online": false,
                    "offline": true,
                    "profile": local_profile,
                    "offline_status": offline_status,
                    "warning": err.message(),
                }))
            }
        }
    }

    fn action_get_user_data(&self, payload: Value) -> ChuniResult<Value> {
        let card_id = self.resolve_card_id(&payload);
        let local_profile = self.store.ensure_user_profile(&card_id, None)?;

        let req_body = json!({
            "card_id": card_id,
        });

        match self.send_json_post("get_user_data", &req_body) {
            Ok(remote) => {
                let auto_flushed = self.maybe_auto_flush();
                let merged_profile = self.merge_profile_from_remote(&card_id, &remote)?;
                let offline_status = self.store.get_offline_status()?;
                Ok(json!({
                    "ok": true,
                    "online": true,
                    "offline": false,
                    "profile": merged_profile,
                    "remote": remote,
                    "offline_status": offline_status,
                    "auto_flushed": auto_flushed,
                }))
            }
            Err(err) => {
                let offline_status = self.store.get_offline_status()?;
                Ok(json!({
                    "ok": true,
                    "online": false,
                    "offline": true,
                    "profile": local_profile,
                    "offline_status": offline_status,
                    "warning": err.message(),
                }))
            }
        }
    }

    fn action_get_user_music(&self, payload: Value) -> ChuniResult<Value> {
        let card_id = self.resolve_card_id(&payload);
        let music_id_filter = payload
            .get("music_id")
            .and_then(Value::as_i64)
            .map(|v| v as i32);

        self.store.ensure_user_profile(&card_id, None)?;

        let mut req_body = json!({ "card_id": card_id });
        if let Some(mid) = music_id_filter {
            req_body["music_id"] = json!(mid);
        }

        match self.send_json_post("get_user_music", &req_body) {
            Ok(remote) => {
                let auto_flushed = self.maybe_auto_flush();
                if let Some(records) = extract_remote_music_records(&card_id, &remote) {
                    self.store.merge_remote_music_records(&card_id, &records)?;
                }
                let local_records = self.store.list_user_music_best(&card_id, music_id_filter)?;
                let offline_status = self.store.get_offline_status()?;
                Ok(json!({
                    "ok": true,
                    "online": true,
                    "offline": false,
                    "card_id": card_id,
                    "count": local_records.len(),
                    "records": local_records,
                    "offline_status": offline_status,
                    "auto_flushed": auto_flushed,
                }))
            }
            Err(err) => {
                let local_records = self.store.list_user_music_best(&card_id, music_id_filter)?;
                let offline_status = self.store.get_offline_status()?;
                Ok(json!({
                    "ok": true,
                    "online": false,
                    "offline": true,
                    "card_id": card_id,
                    "count": local_records.len(),
                    "records": local_records,
                    "offline_status": offline_status,
                    "warning": err.message(),
                }))
            }
        }
    }

    fn action_upsert_playlog(&self, payload: Value) -> ChuniResult<Value> {
        let card_id = self.resolve_card_id(&payload);
        let mut input: PlayLogInput = serde_json::from_value(payload).map_err(|e| {
            ChuniError::InvalidArg(format!("invalid upsert_playlog payload: {e}"))
        })?;
        if input.card_id.trim().is_empty() {
            input.card_id = card_id;
        }

        // Step 1: Atomic local write + transactional outbox enqueue
        let outcome = self.store.record_playlog_outbox(&input, true)?;

        // Prepare exact payload (with generated/normalized client_tx_id & card_id)
        let mut upload_payload = input;
        upload_payload.client_tx_id = outcome.client_tx_id.clone();
        upload_payload.card_id = outcome.profile.card_id.clone();
        if upload_payload.rank.trim().is_empty() {
            upload_payload.rank = crate::store::compute_rank(upload_payload.score).to_string();
        }
        let upload_val = serde_json::to_value(&upload_payload)
            .map_err(|e| ChuniError::Internal(format!("serialize upload payload: {e}")))?;

        // Step 2: Attempt immediate online upload
        match self.send_json_post("upsert_playlog", &upload_val) {
            Ok(remote) => {
                self.store.mark_queue_synced(&outcome.client_tx_id)?;
                let auto_flushed = self.maybe_auto_flush();
                let offline_status = self.store.get_offline_status()?;
                Ok(json!({
                    "ok": true,
                    "online": true,
                    "offline_queued": false,
                    "client_tx_id": outcome.client_tx_id,
                    "duplicate": outcome.duplicate,
                    "best": outcome.best,
                    "profile": outcome.profile,
                    "remote": remote,
                    "offline_status": offline_status,
                    "auto_flushed": auto_flushed,
                }))
            }
            Err(err) => {
                let err_msg = err.message();
                self.store
                    .record_initial_offline_error(&outcome.client_tx_id, &err_msg)?;
                let offline_status = self.store.get_offline_status()?;
                Ok(json!({
                    "ok": true,
                    "online": false,
                    "offline_queued": true,
                    "client_tx_id": outcome.client_tx_id,
                    "queue_id": outcome.queue_id,
                    "duplicate": outcome.duplicate,
                    "best": outcome.best,
                    "profile": outcome.profile,
                    "offline_status": offline_status,
                    "warning": err_msg,
                }))
            }
        }
    }

    fn action_flush_offline_queue(&self, payload: Value) -> ChuniResult<Value> {
        let include_failed = payload
            .get("include_failed")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let use_batch = payload
            .get("use_batch")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let limit = payload
            .get("limit")
            .and_then(Value::as_u64)
            .map(|v| v as usize);

        let items = self.store.list_pending_queue(include_failed, limit)?;
        if items.is_empty() {
            let offline_status = self.store.get_offline_status()?;
            return Ok(json!({
                "ok": true,
                "attempted": 0,
                "synced": 0,
                "failed": 0,
                "remaining_pending": offline_status.pending,
                "offline_status": offline_status,
            }));
        }

        // Optional batch mode via /api/user/sync_batch, falling back to per-item if 404/405
        if use_batch {
            let mut batch_items = Vec::with_capacity(items.len());
            for item in &items {
                let parsed: Value = serde_json::from_str(&item.payload_json)
                    .unwrap_or_else(|_| json!({ "client_tx_id": item.client_tx_id }));
                batch_items.push(json!({
                    "client_tx_id": item.client_tx_id,
                    "card_id": item.card_id,
                    "action": item.action,
                    "payload": parsed,
                }));
            }
            let batch_body = json!({
                "card_id": self.resolve_card_id(&payload),
                "items": batch_items,
            });
            let batch_action = if self.codec.endpoint_for("sync_batch").is_some() {
                "sync_batch"
            } else {
                "flush_offline_queue"
            };
            match self.send_json_post(batch_action, &batch_body) {
                Ok(remote) => {
                    for item in &items {
                        self.store.mark_queue_synced(&item.client_tx_id)?;
                    }
                    let offline_status = self.store.get_offline_status()?;
                    return Ok(json!({
                        "ok": true,
                        "mode": "batch",
                        "attempted": items.len(),
                        "synced": items.len(),
                        "failed": 0,
                        "remaining_pending": offline_status.pending,
                        "remote": remote,
                        "offline_status": offline_status,
                    }));
                }
                Err(HttpCallError::HttpStatus { status: 404 | 405, .. }) => {
                    // Fall through to per-item upload
                }
                Err(err) => {
                    let msg = err.message();
                    if let Some(first) = items.first() {
                        self.store.mark_queue_attempt_failed(
                            &first.client_tx_id,
                            &msg,
                            self.codec.max_retries,
                        )?;
                    }
                    let offline_status = self.store.get_offline_status()?;
                    return Ok(json!({
                        "ok": false,
                        "mode": "batch",
                        "attempted": items.len(),
                        "synced": 0,
                        "failed": items.len(),
                        "remaining_pending": offline_status.pending,
                        "error": msg,
                        "offline_status": offline_status,
                    }));
                }
            }
        }

        let mut attempted = 0usize;
        let mut synced = 0usize;
        let mut failed = 0usize;
        let mut last_error: Option<String> = None;

        for item in &items {
            attempted += 1;
            let body: Value = serde_json::from_str(&item.payload_json).map_err(|e| {
                ChuniError::Parse(format!(
                    "corrupt sync_queue payload for '{}': {e}",
                    item.client_tx_id
                ))
            })?;

            match self.send_json_post(&item.action, &body) {
                Ok(_) => {
                    self.store.mark_queue_synced(&item.client_tx_id)?;
                    synced += 1;
                }
                Err(err) => {
                    let msg = err.message();
                    self.store.mark_queue_attempt_failed(
                        &item.client_tx_id,
                        &msg,
                        self.codec.max_retries,
                    )?;
                    failed += 1;
                    last_error = Some(msg);
                    // Stop early on transport error so we don't timeout on every queued row while offline
                    if err.is_transport() {
                        break;
                    }
                }
            }
        }

        let offline_status = self.store.get_offline_status()?;
        Ok(json!({
            "ok": failed == 0,
            "mode": "sequential",
            "attempted": attempted,
            "synced": synced,
            "failed": failed,
            "remaining_pending": offline_status.pending,
            "last_error": last_error,
            "offline_status": offline_status,
        }))
    }

    fn action_get_offline_status(&self, payload: Value) -> ChuniResult<Value> {
        let include_items = payload
            .get("include_items")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let status = self.store.get_offline_status()?;
        if include_items {
            let pending_items = self.store.list_pending_queue(true, Some(100))?;
            Ok(json!({
                "ok": true,
                "db_path": status.db_path,
                "pending": status.pending,
                "synced": status.synced,
                "failed": status.failed,
                "total_play_logs": status.total_play_logs,
                "total_music_best": status.total_music_best,
                "items": pending_items,
            }))
        } else {
            Ok(json!({
                "ok": true,
                "db_path": status.db_path,
                "pending": status.pending,
                "synced": status.synced,
                "failed": status.failed,
                "total_play_logs": status.total_play_logs,
                "total_music_best": status.total_music_best,
            }))
        }
    }

    fn merge_profile_from_remote(
        &self,
        card_id: &str,
        remote: &Value,
    ) -> ChuniResult<crate::store::UserProfileRecord> {
        let obj = remote.get("profile").unwrap_or(remote);
        let name = obj.get("user_name").and_then(Value::as_str);
        let rating = obj
            .get("player_rating")
            .or_else(|| obj.get("rating"))
            .and_then(Value::as_f64);
        let highest = obj
            .get("highest_rating")
            .or_else(|| obj.get("rating"))
            .and_then(Value::as_f64);
        let play_count = obj.get("play_count").and_then(Value::as_i64);
        let data_ver = obj.get("last_data_version").and_then(Value::as_str);
        self.store
            .merge_remote_profile(card_id, name, rating, highest, play_count, data_ver)
    }
}

fn extract_remote_music_records(card_id: &str, remote: &Value) -> Option<Vec<UserMusicBestRecord>> {
    let arr = remote
        .get("records")
        .or_else(|| remote.get("music"))
        .or_else(|| remote.get("music_list"))
        .or_else(|| remote.get("data"))
        .and_then(Value::as_array)
        .or_else(|| remote.as_array())?;

    let mut out = Vec::with_capacity(arr.len());
    for item in arr {
        let Some(music_id) = item.get("music_id").and_then(Value::as_i64).map(|v| v as i32) else {
            continue;
        };
        let diff_idx = item
            .get("diff_idx")
            .and_then(Value::as_i64)
            .unwrap_or(0) as i32;
        let high_score = item
            .get("high_score")
            .or_else(|| item.get("best_score"))
            .or_else(|| item.get("score"))
            .and_then(Value::as_u64)
            .unwrap_or(0) as u32;
        let max_combo = item
            .get("max_combo")
            .and_then(Value::as_u64)
            .unwrap_or(0) as u32;
        let is_cleared = item
            .get("is_cleared")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let is_full_combo = item
            .get("is_full_combo")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let is_all_justice = item
            .get("is_all_justice")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let rank = item
            .get("rank")
            .and_then(Value::as_str)
            .map(ToOwned::to_owned)
            .unwrap_or_else(|| crate::store::compute_rank(high_score).to_string());
        let single_rating = item
            .get("single_rating")
            .or_else(|| item.get("rating"))
            .and_then(Value::as_f64)
            .unwrap_or(0.0);
        let play_count = item
            .get("play_count")
            .and_then(Value::as_i64)
            .unwrap_or(1);
        let last_played_at = item
            .get("last_played_at")
            .or_else(|| item.get("updated_at_ms"))
            .and_then(Value::as_i64)
            .unwrap_or(0);

        out.push(UserMusicBestRecord {
            card_id: item
                .get("card_id")
                .and_then(Value::as_str)
                .unwrap_or(card_id)
                .to_string(),
            music_id,
            diff_idx,
            high_score,
            max_combo,
            is_cleared,
            is_full_combo,
            is_all_justice,
            rank,
            single_rating,
            play_count,
            last_played_at,
        });
    }
    Some(out)
}

fn resolve_offline_db_path(profile: &SegatoolsProfile) -> PathBuf {
    if let Some(p) = profile
        .offline_db_path
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        return PathBuf::from(p);
    }
    // Redline guard: NEVER write a SQLite database inside `ini_path.parent()` (which may be a
    // read-only game directory such as `E:/Game/mate/bin/`). Always fall back to `temp_dir`.
    std::env::temp_dir().join("chuniport_offline.db")
}
