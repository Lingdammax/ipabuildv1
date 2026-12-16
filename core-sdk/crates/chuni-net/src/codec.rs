use chuni_types::{ChuniError, ChuniResult};
use flate2::read::{DeflateDecoder, GzDecoder, ZlibDecoder};
use flate2::write::{GzEncoder, ZlibEncoder};
use flate2::Compression;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs;
use std::io::{Read, Write};
use std::path::Path;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum TransportMode {
    /// Standard HTTP + JSON transport (default, 100% compatible with `tools/chuni-sync-server`).
    #[default]
    JsonHttp,
    /// Clean-room plaintext HTTP (no TLS/no encryption) + RFC 1950 zlib/JSON compatible mode
    /// for custom private servers (e.g. Aqua / Artemis compatible plaintext endpoints).
    PlaintextZlibJson,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum CompressionMode {
    #[default]
    None,
    Zlib,
    Gzip,
}

fn default_timeout_ms() -> u64 {
    5000
}

fn default_true() -> bool {
    true
}

fn default_max_retries() -> i32 {
    10
}

pub fn default_endpoints() -> BTreeMap<String, String> {
    let mut map = BTreeMap::new();
    map.insert("ping".to_string(), "/api/ping".to_string());
    map.insert("auth_login".to_string(), "/api/auth/login".to_string());
    map.insert("get_user_data".to_string(), "/api/user/data".to_string());
    map.insert("get_user_music".to_string(), "/api/user/music".to_string());
    map.insert("upsert_playlog".to_string(), "/api/user/playlog".to_string());
    map.insert("sync_batch".to_string(), "/api/user/sync_batch".to_string());
    map
}

/// Optional pluggable transport configuration loaded from `network_codec.json`.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NetworkCodecConfig {
    /// Transport profile: `"json_http"` (default) or `"plaintext_zlib_json"`.
    #[serde(default)]
    pub transport_mode: TransportMode,
    /// Optional explicit base URL (e.g. `http://127.0.0.1:18080`). Overrides `segatools.ini` `[dns] default`.
    #[serde(default)]
    pub base_url: Option<String>,
    /// Optional URL path prefix prepended to relative endpoint paths (e.g. `"/ChuniServlet"` or `"/allnet"`).
    #[serde(default)]
    pub path_prefix: Option<String>,
    /// Request body compression mode (`none` | `zlib` | `gzip`).
    /// When `transport_mode` is `plaintext_zlib_json` and `compression` is `none`,
    /// `effective_compression()` defaults to `zlib` unless `compress_request` is explicitly `Some(false)`.
    #[serde(default)]
    pub compression: CompressionMode,
    /// Explicit switch to enable/disable request compression (`Some(false)` forces plain JSON even in `plaintext_zlib_json` mode).
    #[serde(default)]
    pub compress_request: Option<bool>,
    /// Preferred `Accept-Encoding` header hint (`none` | `zlib` | `gzip`).
    #[serde(default)]
    pub accept_compression: CompressionMode,
    /// Optional explicit override for the outbound `Content-Encoding` header when compressed
    /// (e.g. `"deflate"` or `"zlib"`; empty string omits the header for raw-zlib-body endpoints).
    #[serde(default)]
    pub content_encoding_header: Option<String>,
    /// Per-request HTTP timeout in milliseconds.
    #[serde(default = "default_timeout_ms")]
    pub timeout_ms: u64,
    /// Custom HTTP headers attached to every outbound request (e.g. `User-Agent`, `X-Keychip-Id`, `X-Aime-Id`).
    #[serde(default)]
    pub headers: BTreeMap<String, String>,
    /// Action -> relative HTTP path (or template supporting `{action}`, `{card_id}`, `{keychip_id}`).
    #[serde(default = "default_endpoints")]
    pub endpoints: BTreeMap<String, String>,
    /// Automatically opportunistically flush pending offline queue items when online actions succeed.
    #[serde(default = "default_true")]
    pub auto_flush_on_online: bool,
    /// Max retry attempts before marking a queue item `failed`.
    #[serde(default = "default_max_retries")]
    pub max_retries: i32,
}

impl Default for NetworkCodecConfig {
    fn default() -> Self {
        Self {
            transport_mode: TransportMode::JsonHttp,
            base_url: None,
            path_prefix: None,
            compression: CompressionMode::None,
            compress_request: None,
            accept_compression: CompressionMode::None,
            content_encoding_header: None,
            timeout_ms: default_timeout_ms(),
            headers: BTreeMap::new(),
            endpoints: default_endpoints(),
            auto_flush_on_online: true,
            max_retries: default_max_retries(),
        }
    }
}

impl NetworkCodecConfig {
    /// Preset for plaintext HTTP + RFC 1950 zlib/JSON compatible custom servers (no TLS, no encryption).
    pub fn plaintext_zlib_json() -> Self {
        Self {
            transport_mode: TransportMode::PlaintextZlibJson,
            compression: CompressionMode::Zlib,
            accept_compression: CompressionMode::Zlib,
            ..Self::default()
        }
    }

    pub fn load_from_file(path: &Path) -> ChuniResult<Self> {
        let raw = fs::read_to_string(path).map_err(|e| {
            ChuniError::Io(format!(
                "failed to read network_codec.json '{}': {e}",
                path.display()
            ))
        })?;
        let mut cfg: Self = serde_json::from_str(&raw).map_err(|e| {
            ChuniError::Parse(format!(
                "failed to parse network_codec.json '{}': {e}",
                path.display()
            ))
        })?;
        // Fill in any omitted default endpoints so partial overrides work smoothly.
        for (k, v) in default_endpoints() {
            cfg.endpoints.entry(k).or_insert(v);
        }
        if cfg.timeout_ms == 0 {
            cfg.timeout_ms = default_timeout_ms();
        }
        if cfg.max_retries <= 0 {
            cfg.max_retries = default_max_retries();
        }
        Ok(cfg)
    }

    pub fn endpoint_for(&self, action: &str) -> Option<&str> {
        self.endpoints.get(action).map(String::as_str)
    }

    /// Resolve the effective request compression taking `transport_mode` and `compress_request` into account.
    pub fn effective_compression(&self) -> CompressionMode {
        if self.compress_request == Some(false) {
            return CompressionMode::None;
        }
        match self.compression {
            CompressionMode::None => match self.transport_mode {
                TransportMode::PlaintextZlibJson => CompressionMode::Zlib,
                TransportMode::JsonHttp => CompressionMode::None,
            },
            explicit => explicit,
        }
    }

    /// Resolve effective `Accept-Encoding` hint (`PlaintextZlibJson` defaults to `deflate`).
    pub fn accept_encoding_header(&self) -> Option<&'static str> {
        match self.accept_compression {
            CompressionMode::None => match self.transport_mode {
                TransportMode::PlaintextZlibJson => Some("deflate"),
                TransportMode::JsonHttp => None,
            },
            CompressionMode::Zlib => Some("deflate"),
            CompressionMode::Gzip => Some("gzip"),
        }
    }

    pub fn encode_json_body(
        &self,
        value: &serde_json::Value,
    ) -> ChuniResult<(Vec<u8>, Option<String>)> {
        let raw = serde_json::to_vec(value)
            .map_err(|e| ChuniError::Parse(format!("failed to serialize request JSON: {e}")))?;

        match self.effective_compression() {
            CompressionMode::None => Ok((raw, None)),
            CompressionMode::Zlib => {
                let mut encoder = ZlibEncoder::new(Vec::new(), Compression::default());
                encoder
                    .write_all(&raw)
                    .map_err(|e| ChuniError::Network(format!("zlib compress failed: {e}")))?;
                let compressed = encoder
                    .finish()
                    .map_err(|e| ChuniError::Network(format!("zlib finish failed: {e}")))?;
                let hdr = match self.content_encoding_header.as_deref() {
                    Some("") => None,
                    Some(custom) => Some(custom.to_string()),
                    None => Some("deflate".to_string()),
                };
                Ok((compressed, hdr))
            }
            CompressionMode::Gzip => {
                let mut encoder = GzEncoder::new(Vec::new(), Compression::default());
                encoder
                    .write_all(&raw)
                    .map_err(|e| ChuniError::Network(format!("gzip compress failed: {e}")))?;
                let compressed = encoder
                    .finish()
                    .map_err(|e| ChuniError::Network(format!("gzip finish failed: {e}")))?;
                let hdr = match self.content_encoding_header.as_deref() {
                    Some("") => None,
                    Some(custom) => Some(custom.to_string()),
                    None => Some("gzip".to_string()),
                };
                Ok((compressed, hdr))
            }
        }
    }
}

/// Decode a JSON HTTP response body, transparently handling plain JSON, gzip, or RFC 1950 zlib/deflate
/// (including raw zlib streams sent without a `Content-Encoding` header).
pub fn decode_json_body(
    bytes: &[u8],
    content_encoding: Option<&str>,
) -> ChuniResult<serde_json::Value> {
    if bytes.is_empty() {
        return Ok(serde_json::json!({}));
    }

    let enc_lower = content_encoding.map(|s| s.trim().to_ascii_lowercase());

    // 1. Gzip magic bytes (handles both explicit gzip and avoids double-decoding if ureq already decoded)
    let decoded_bytes: Vec<u8> = if bytes.len() >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B {
        let mut decoder = GzDecoder::new(bytes);
        let mut out = Vec::new();
        decoder
            .read_to_end(&mut out)
            .map_err(|e| ChuniError::Network(format!("gzip decode failed: {e}")))?;
        out
    }
    // 2. RFC 1950 zlib stream or explicit deflate/zlib header (auto-detects raw zlib even without header!)
    else if is_likely_zlib_header(bytes)
        || matches!(enc_lower.as_deref(), Some("deflate") | Some("zlib"))
    {
        if let Ok(out) = try_zlib_decompress(bytes) {
            out
        } else if let Ok(out) = try_raw_deflate_decompress(bytes) {
            out
        } else {
            // Fall back to plain JSON in case server sent uncompressed JSON with a nominal header
            bytes.to_vec()
        }
    }
    // 3. Plain UTF-8 JSON
    else {
        bytes.to_vec()
    };

    serde_json::from_slice(&decoded_bytes)
        .map_err(|e| ChuniError::Parse(format!("failed to parse response JSON: {e}")))
}

/// Detect a valid RFC 1950 zlib header (`CMF`/`FLG` checksum mod 31 == 0, CM=8 deflate, CINFO<=7).
/// Note: UTF-8 JSON starts with `{` (0x7B), `[` (0x5B), whitespace, quotes, or digits — none of
/// which have `CMF & 0x0F == 8`, so this check never misclassifies plain JSON as zlib.
pub fn is_likely_zlib_header(bytes: &[u8]) -> bool {
    if bytes.len() < 2 {
        return false;
    }
    let cmf = bytes[0];
    let flg = bytes[1];
    (cmf & 0x0F) == 8 && (cmf >> 4) <= 7 && (((cmf as u16) << 8) | (flg as u16)) % 31 == 0
}

fn try_zlib_decompress(bytes: &[u8]) -> std::io::Result<Vec<u8>> {
    let mut decoder = ZlibDecoder::new(bytes);
    let mut out = Vec::new();
    decoder.read_to_end(&mut out)?;
    Ok(out)
}

fn try_raw_deflate_decompress(bytes: &[u8]) -> std::io::Result<Vec<u8>> {
    let mut decoder = DeflateDecoder::new(bytes);
    let mut out = Vec::new();
    decoder.read_to_end(&mut out)?;
    Ok(out)
}
