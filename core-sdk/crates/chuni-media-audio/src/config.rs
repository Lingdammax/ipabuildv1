use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

pub const DEFAULT_CONFIG_PATH: &str = "E:/ChuniPort/contracts/audio_decoder.json";
pub const DEFAULT_VGMSTREAM_PATH: &str = "E:/ChuniPort/toolchain/bin/vgmstream-cli.exe";
pub const TARGET_SAMPLE_RATE: u32 = 48_000;
pub const TARGET_CHANNELS: u16 = 2;
pub const TARGET_BITS_PER_SAMPLE: u16 = 16;

fn default_output_format() -> String {
    "wav".to_string()
}

fn default_sample_rate() -> u32 {
    TARGET_SAMPLE_RATE
}

fn default_channels() -> u16 {
    TARGET_CHANNELS
}

fn default_sample_fmt() -> String {
    "s16".to_string()
}

fn default_pcm_codec() -> String {
    "pcm_s16le".to_string()
}

fn default_ffmpeg_args() -> Vec<String> {
    vec![
        "-y".to_string(),
        "-ar".to_string(),
        "48000".to_string(),
        "-ac".to_string(),
        "2".to_string(),
        "-c:a".to_string(),
        "pcm_s16le".to_string(),
    ]
}

fn default_vgmstream_args() -> Vec<String> {
    vec![
        "-o".to_string(),
        "{out_wav}".to_string(),
        "{input}".to_string(),
    ]
}

fn default_fallback_synth() -> bool {
    true
}

fn default_cli_timeout_secs() -> u64 {
    45
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AudioDecoderConfig {
    #[serde(default)]
    pub vgmstream_cli: Option<String>,
    #[serde(default)]
    pub vgmstream_available: Option<bool>,
    #[serde(default)]
    pub ffmpeg: Option<String>,
    #[serde(default)]
    pub ffmpeg_available: Option<bool>,
    #[serde(default = "default_output_format")]
    pub output_format: String,
    #[serde(default = "default_sample_rate")]
    pub sample_rate: u32,
    #[serde(default = "default_channels")]
    pub channels: u16,
    #[serde(default = "default_sample_fmt")]
    pub sample_fmt: String,
    #[serde(default = "default_pcm_codec")]
    pub pcm_codec: String,
    #[serde(default = "default_ffmpeg_args")]
    pub ffmpeg_args: Vec<String>,
    #[serde(default = "default_vgmstream_args")]
    pub vgmstream_args: Vec<String>,
    #[serde(default = "default_fallback_synth")]
    pub fallback_synth_bpm_guide: bool,
    #[serde(default = "default_cli_timeout_secs")]
    pub cli_timeout_secs: u64,
    #[serde(default)]
    pub timeout_ms: Option<u64>,
}

impl Default for AudioDecoderConfig {
    fn default() -> Self {
        let mut cfg = Self {
            vgmstream_cli: None,
            vgmstream_available: None,
            ffmpeg: None,
            ffmpeg_available: None,
            output_format: default_output_format(),
            sample_rate: default_sample_rate(),
            channels: default_channels(),
            sample_fmt: default_sample_fmt(),
            pcm_codec: default_pcm_codec(),
            ffmpeg_args: default_ffmpeg_args(),
            vgmstream_args: default_vgmstream_args(),
            fallback_synth_bpm_guide: default_fallback_synth(),
            cli_timeout_secs: default_cli_timeout_secs(),
            timeout_ms: None,
        };
        cfg.auto_detect_missing_tools();
        cfg
    }
}

impl AudioDecoderConfig {
    /// Load configuration from an explicit path, or fallback to `CHUNI_AUDIO_DECODER_CONFIG`,
    /// or `E:/ChuniPort/contracts/audio_decoder.json`, or built-in auto-detection.
    pub fn load_or_probe(explicit_path: Option<&Path>) -> Self {
        let mut candidates: Vec<PathBuf> = Vec::new();
        if let Some(p) = explicit_path {
            candidates.push(p.to_path_buf());
        }
        if let Ok(env_path) = std::env::var("CHUNI_AUDIO_DECODER_CONFIG") {
            if !env_path.trim().is_empty() {
                candidates.push(PathBuf::from(env_path));
            }
        }
        candidates.push(PathBuf::from(DEFAULT_CONFIG_PATH));

        for candidate in candidates {
            if let Ok(raw) = std::fs::read_to_string(&candidate) {
                let trimmed = raw.trim_start_matches('\u{feff}');
                if let Ok(mut parsed) = serde_json::from_str::<Self>(trimmed) {
                    parsed.normalize();
                    parsed.auto_detect_missing_tools();
                    return parsed;
                }
            }
        }

        Self::default()
    }

    /// Parse directly from JSON text (useful for tests and FFI configs).
    pub fn from_json_str(json: &str) -> Result<Self, serde_json::Error> {
        let trimmed = json.trim_start_matches('\u{feff}');
        let mut parsed: Self = serde_json::from_str(trimmed)?;
        parsed.normalize();
        parsed.auto_detect_missing_tools();
        Ok(parsed)
    }

    fn normalize(&mut self) {
        if self.sample_rate == 0 {
            self.sample_rate = TARGET_SAMPLE_RATE;
        }
        if self.channels == 0 {
            self.channels = TARGET_CHANNELS;
        }
        if self.cli_timeout_secs == 0 {
            self.cli_timeout_secs = default_cli_timeout_secs();
        }
        if self.vgmstream_args.is_empty() {
            self.vgmstream_args = default_vgmstream_args();
        }
    }

    /// Fill in executable paths if they were not explicitly disabled or missing.
    pub fn auto_detect_missing_tools(&mut self) {
        if self.vgmstream_available != Some(false) {
            let resolved = self
                .vgmstream_cli
                .as_deref()
                .and_then(resolve_executable)
                .or_else(|| resolve_executable(DEFAULT_VGMSTREAM_PATH))
                .or_else(|| find_in_path(&["vgmstream-cli.exe", "vgmstream-cli"]));
            if let Some(p) = resolved {
                self.vgmstream_cli = Some(p.to_string_lossy().into_owned());
                self.vgmstream_available = Some(true);
            } else {
                self.vgmstream_available = Some(false);
            }
        }

        if self.ffmpeg_available != Some(false) {
            let resolved = self
                .ffmpeg
                .as_deref()
                .and_then(resolve_executable)
                .or_else(|| find_in_path(&["ffmpeg.exe", "ffmpeg"]));
            if let Some(p) = resolved {
                self.ffmpeg = Some(p.to_string_lossy().into_owned());
                self.ffmpeg_available = Some(true);
            } else {
                self.ffmpeg_available = Some(false);
            }
        }
    }

    pub fn resolved_vgmstream_path(&self) -> Option<PathBuf> {
        if self.vgmstream_available == Some(false) {
            return None;
        }
        self.vgmstream_cli.as_deref().and_then(resolve_executable)
    }

    pub fn resolved_ffmpeg_path(&self) -> Option<PathBuf> {
        if self.ffmpeg_available == Some(false) {
            return None;
        }
        self.ffmpeg.as_deref().and_then(resolve_executable)
    }
}

pub fn resolve_executable(candidate: &str) -> Option<PathBuf> {
    let trimmed = candidate.trim();
    if trimmed.is_empty() {
        return None;
    }
    let path = PathBuf::from(trimmed);
    if path.is_file() {
        return Some(path);
    }
    // If bare command name without path separator, search PATH.
    if !trimmed.contains('/') && !trimmed.contains('\\') {
        return find_in_path(&[trimmed]);
    }
    None
}

pub fn find_in_path(names: &[&str]) -> Option<PathBuf> {
    let path_var = std::env::var_os("PATH")?;
    for dir in std::env::split_paths(&path_var) {
        for name in names {
            let candidate = dir.join(name);
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}
