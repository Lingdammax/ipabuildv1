use crate::cli;
use chuni_types::{ChuniError, ChuniResult};
use hound::{SampleFormat, WavSpec, WavWriter};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};
use std::f64::consts::TAU;
use std::ffi::OsString;
use std::fs::File;
use std::io::BufWriter;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SfxCategory {
    Tap,
    ExTap,
    Flick,
    Air,
    Slide,
    Hold,
    SystemUi,
    Voice,
    Bgm,
    Other,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SfxFallbackKind {
    Tap,
    ExTap,
    Flick,
    Air,
    Slide,
    Hold,
    Ui,
    Answer,
    Miss,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SfxCueEntry {
    pub cue_id: i32,
    pub macro_name: String,
    pub stream_name: String,
    pub category: SfxCategory,
    pub comment: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct SfxCueMap {
    pub declared_cue_num: Option<usize>,
    pub name_to_id: BTreeMap<String, i32>,
    pub id_to_name: BTreeMap<i32, String>,
    pub id_to_entry: BTreeMap<i32, SfxCueEntry>,
    pub categories: BTreeMap<SfxCategory, Vec<SfxCueEntry>>,
    pub acf_categories: BTreeMap<String, i32>,
    pub acf_aisac_controls: BTreeMap<String, i32>,
    pub acf_selectors: BTreeMap<String, Vec<String>>,
}

impl SfxCueMap {
    /// Parse plaintext CRI Atom C headers (`chu.h` and optional `chu_acf.h`).
    pub fn parse_headers(chu_h: &str, chu_acf_h: Option<&str>) -> ChuniResult<Self> {
        let mut map = Self::default();
        let content = chu_h.trim_start_matches('\u{feff}');

        for raw_line in content.lines() {
            let line = raw_line.trim();
            if !line.starts_with("#define ") {
                continue;
            }
            let Some((macro_name, value_str, comment)) = parse_c_define_line(line) else {
                continue;
            };
            if !macro_name.starts_with("CRI_") {
                continue;
            }

            if macro_name.ends_with("_CUENUM") {
                if let Ok(n) = parse_c_int(&value_str) {
                    if n >= 0 {
                        map.declared_cue_num = Some(n as usize);
                    }
                }
                continue;
            }

            if let Ok(cue_id) = parse_c_int(&value_str) {
                let stream_name = macro_to_stream_name(&macro_name);
                let category = classify_cue_macro(&macro_name);
                let entry = SfxCueEntry {
                    cue_id,
                    macro_name: macro_name.clone(),
                    stream_name,
                    category,
                    comment,
                };
                map.name_to_id.insert(macro_name.clone(), cue_id);
                map.id_to_name.insert(cue_id, macro_name);
                map.id_to_entry.insert(cue_id, entry.clone());
                map.categories.entry(category).or_default().push(entry);
            }
        }

        if let Some(acf_text) = chu_acf_h {
            map.parse_acf_header(acf_text);
        }

        if map.id_to_name.is_empty() {
            return Err(ChuniError::Parse(
                "no CRI_* cue defines found in chu.h header".to_string(),
            ));
        }

        Ok(map)
    }

    /// Load `chu.h` (and optional `chu_acf.h`) directly from a sound directory (e.g. `data/sound`).
    pub fn from_sound_dir(sound_dir: &Path) -> ChuniResult<Self> {
        let chu_h_path = sound_dir.join("chu.h");
        let chu_h_bytes = std::fs::read(&chu_h_path).map_err(|e| {
            ChuniError::Io(format!("read {}: {e}", chu_h_path.display()))
        })?;
        let chu_h_text = decode_header_text(&chu_h_bytes);

        let acf_path = sound_dir.join("chu_acf.h");
        let acf_text = std::fs::read(&acf_path).ok().map(|b| decode_header_text(&b));

        Self::parse_headers(&chu_h_text, acf_text.as_deref())
    }

    fn parse_acf_header(&mut self, acf_text: &str) {
        let content = acf_text.trim_start_matches('\u{feff}');
        let mut current_selector: Option<String> = None;

        for raw_line in content.lines() {
            let line = raw_line.trim();
            if !line.starts_with("#define ") {
                continue;
            }
            let Some((macro_name, value_str, _comment)) = parse_c_define_line(line) else {
                continue;
            };
            if macro_name.contains("_CATEGORY_") {
                if let Ok(id) = parse_c_int(&value_str) {
                    self.acf_categories.insert(macro_name, id);
                }
            } else if macro_name.contains("_AISACCONTROL_") {
                if let Ok(id) = parse_c_int(&value_str) {
                    self.acf_aisac_controls.insert(macro_name, id);
                }
            } else if macro_name.contains("_SELECTOR_") {
                let label = unquote_c_str(&value_str);
                if !label.is_empty() {
                    self.acf_selectors.entry(label.clone()).or_default();
                    current_selector = Some(label);
                }
            } else if macro_name.contains("_SELECTORLABEL_") {
                let label = unquote_c_str(&value_str);
                if let (Some(sel), false) = (&current_selector, label.is_empty()) {
                    self.acf_selectors.entry(sel.clone()).or_default().push(label);
                }
            }
        }
    }

    pub fn total_cues(&self) -> usize {
        self.id_to_name.len()
    }

    /// Lookup CueID by either full `#define` macro name (`CRI_CHU_SE_TOUCH_TAP_JCRITICAL`)
    /// or lowercase stream name (`se_touch_tap_jcritical`).
    pub fn id_by_name(&self, name: &str) -> Option<i32> {
        if let Some(&id) = self.name_to_id.get(name) {
            return Some(id);
        }
        let upper = name.trim().to_ascii_uppercase();
        if let Some(&id) = self.name_to_id.get(&upper) {
            return Some(id);
        }
        let prefixed = if upper.starts_with("CRI_CHU_") {
            upper
        } else {
            format!("CRI_CHU_{upper}")
        };
        self.name_to_id.get(&prefixed).copied()
    }

    pub fn name_by_id(&self, cue_id: i32) -> Option<&str> {
        self.id_to_name.get(&cue_id).map(|s| s.as_str())
    }

    pub fn entry_by_id(&self, cue_id: i32) -> Option<&SfxCueEntry> {
        self.id_to_entry.get(&cue_id)
    }

    pub fn stream_name_by_id(&self, cue_id: i32) -> Option<&str> {
        self.id_to_entry
            .get(&cue_id)
            .map(|e| e.stream_name.as_str())
    }

    pub fn entries_by_category(&self, category: SfxCategory) -> &[SfxCueEntry] {
        self.categories
            .get(&category)
            .map(|v| v.as_slice())
            .unwrap_or(&[])
    }

    /// Resolve a canonical primary CueID for each core gameplay / UI SFX kind.
    pub fn canonical_cue_id(&self, kind: SfxFallbackKind) -> Option<i32> {
        let candidates: &[&str] = match kind {
            SfxFallbackKind::Tap => &[
                "CRI_CHU_SE_TOUCH_TAP_JCRITICAL1",
                "CRI_CHU_SE_TOUCH_TAP_JCRITICAL",
                "CRI_CHU_SE_TOUCH_TAP_CRITICAL1",
                "CRI_CHU_SE_TOUCH_TAP_CRITICAL",
            ],
            SfxFallbackKind::ExTap => &[
                "CRI_CHU_SE_TOUCH_TAP_JCRITICAL_ACTION",
                "CRI_CHU_SE_TOUCH_TAP_CRITICAL_ACTION",
                "CRI_CHU_SE_TOUCH_TAP_ATTACK_ACTION",
            ],
            SfxFallbackKind::Flick => &[
                "CRI_CHU_SE_TOUCH_FLICK_JCRITICAL",
                "CRI_CHU_SE_TOUCH_FLICK_JUSTICE",
                "CRI_CHU_SE_TOUCH_FLICK_ATTACK",
            ],
            SfxFallbackKind::Air => &[
                "CRI_CHU_SE_AIR_CUT_UP",
                "CRI_CHU_SE_AIR_CUT_DOWN",
                "CRI_CHU_SE_AIR_HOLD_JCRITICAL",
                "CRI_CHU_SE_AIR_CUT_BREAK",
            ],
            SfxFallbackKind::Slide => &[
                "CRI_CHU_SE_TOUCH_SLIDE_JCRITICAL",
                "CRI_CHU_SE_TOUCH_SLIDE_CRITICAL",
                "CRI_CHU_SE_TOUCH_SLIDE_LOOP",
            ],
            SfxFallbackKind::Hold => &[
                "CRI_CHU_SE_TOUCH_HOLD_JCRITICAL",
                "CRI_CHU_SE_TOUCH_HOLD_CRITICAL",
                "CRI_CHU_SE_TOUCH_HOLD_LOOP",
            ],
            SfxFallbackKind::Ui => &[
                "CRI_CHU_SE_SELECT_PANEL_OK",
                "CRI_CHU_SE_SYSTEM_ENTER",
                "CRI_CHU_SE_SELECT_PANEL_CURSOR",
            ],
            SfxFallbackKind::Answer => &["CRI_CHU_SE_TOUCH_ANSWER"],
            SfxFallbackKind::Miss => &[
                "CRI_CHU_SE_TOUCH_TAP_MISS",
                "CRI_CHU_SE_TOUCH_NONTAP_MISS",
            ],
        };

        for name in candidates {
            if let Some(&id) = self.name_to_id.get(*name) {
                return Some(id);
            }
        }
        None
    }
}

fn decode_header_text(bytes: &[u8]) -> String {
    match std::str::from_utf8(bytes) {
        Ok(s) => s.to_string(),
        Err(_) => {
            // Fall back cleanly if a header contains non-UTF-8 Shift-JIS comments.
            String::from_utf8_lossy(bytes).into_owned()
        }
    }
}

fn parse_c_define_line(line: &str) -> Option<(String, String, String)> {
    let rest = line.strip_prefix("#define ")?.trim();
    let mut split_idx = None;
    for (idx, ch) in rest.char_indices() {
        if ch.is_whitespace() {
            split_idx = Some(idx);
            break;
        }
    }
    let idx = split_idx?;
    let macro_name = rest[..idx].trim().to_string();
    if macro_name.is_empty() {
        return None;
    }

    let after_name = rest[idx..].trim();
    let (val_part, comment_part) = if let Some(c_start) = after_name.find("/*") {
        let val = after_name[..c_start].trim();
        let tail = &after_name[c_start + 2..];
        let comment = tail
            .find("*/")
            .map(|end| &tail[..end])
            .unwrap_or(tail)
            .trim();
        (val, comment)
    } else if let Some(c_start) = after_name.find("//") {
        (after_name[..c_start].trim(), after_name[c_start + 2..].trim())
    } else {
        (after_name, "")
    };

    Some((macro_name, val_part.to_string(), comment_part.to_string()))
}

fn parse_c_int(raw: &str) -> Result<i32, std::num::ParseIntError> {
    let trimmed = raw
        .trim()
        .trim_start_matches('(')
        .trim_end_matches(')')
        .trim();
    if let Some(hex) = trimmed
        .strip_prefix("0x")
        .or_else(|| trimmed.strip_prefix("0X"))
    {
        i32::from_str_radix(hex, 16)
    } else {
        trimmed.parse::<i32>()
    }
}

fn unquote_c_str(raw: &str) -> String {
    raw.trim().trim_matches('"').trim().to_string()
}

pub fn macro_to_stream_name(macro_name: &str) -> String {
    let stripped = macro_name
        .strip_prefix("CRI_CHU_")
        .or_else(|| macro_name.strip_prefix("CRI_"))
        .unwrap_or(macro_name);
    stripped.to_ascii_lowercase()
}

pub fn classify_cue_macro(macro_name: &str) -> SfxCategory {
    let upper = macro_name.to_ascii_uppercase();
    if upper.contains("_VO_") {
        return SfxCategory::Voice;
    }
    if upper.contains("_BGM_") {
        return SfxCategory::Bgm;
    }
    if upper.contains("_SE_TOUCH_FLICK_") {
        return SfxCategory::Flick;
    }
    if upper.contains("_SE_AIR_") {
        return SfxCategory::Air;
    }
    if upper.contains("_SE_TOUCH_SLIDE_") {
        return SfxCategory::Slide;
    }
    if upper.contains("_SE_TOUCH_HOLD_") {
        return SfxCategory::Hold;
    }
    if upper.contains("_SE_TOUCH_TAP_") && upper.contains("_ACTION") {
        return SfxCategory::ExTap;
    }
    if upper.contains("_SE_TOUCH_TAP_")
        || upper.contains("_SE_TOUCH_NONTAP_")
        || upper.contains("_SE_TOUCH_ANSWER")
        || upper.contains("_SE_TOUCH_BLANK")
    {
        return SfxCategory::Tap;
    }
    if upper.contains("_SE_") {
        return SfxCategory::SystemUi;
    }
    SfxCategory::Other
}

/// Metadata for a single subsong inside a `.acb` or `.awb` archive parsed from `vgmstream-cli -m`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ArchiveSubsongEntry {
    pub subsong: usize,
    pub is_prefetch: bool,
    pub duration_samples: Option<u64>,
    pub sample_rate: Option<u32>,
    pub alias_count: usize,
}

impl ArchiveSubsongEntry {
    pub fn duration_ms(&self) -> Option<f64> {
        let samples = self.duration_samples?;
        let sr = self.sample_rate.unwrap_or(48_000).max(1);
        Some((samples as f64 / sr as f64) * 1000.0)
    }
}

/// Cached `vgmstream-cli -m -s 1 -S 0` subsong index for a single `.acb` or `.awb` archive.
#[derive(Debug, Clone, Default)]
pub struct ArchiveSubsongIndex {
    pub stream_count: usize,
    /// Lowercased stream alias -> list of 1-based subsong indices.
    pub name_to_subsongs: HashMap<String, Vec<usize>>,
    /// Lowercased stream alias -> detailed subsong entries (including `[pre]` prefetch & duration info).
    pub name_to_entries: HashMap<String, Vec<ArchiveSubsongEntry>>,
}

impl ArchiveSubsongIndex {
    pub fn parse_vgmstream_metadata(stdout: &str) -> Self {
        let mut index = Self::default();
        let mut current_subsong: Option<usize> = None;
        let mut current_sample_rate: Option<u32> = None;
        let mut current_samples: Option<u64> = None;
        let mut current_aliases: Vec<(String, bool)> = Vec::new();

        let flush_current = |index: &mut Self,
                             subsong: Option<usize>,
                             sr: Option<u32>,
                             samples: Option<u64>,
                             aliases: &mut Vec<(String, bool)>| {
            if let Some(idx) = subsong {
                let alias_count = aliases.len().max(1);
                for (cleaned, is_prefetch) in aliases.drain(..) {
                    index
                        .name_to_subsongs
                        .entry(cleaned.clone())
                        .or_default()
                        .push(idx);
                    index
                        .name_to_entries
                        .entry(cleaned)
                        .or_default()
                        .push(ArchiveSubsongEntry {
                            subsong: idx,
                            is_prefetch,
                            duration_samples: samples,
                            sample_rate: sr,
                            alias_count,
                        });
                }
            } else {
                aliases.clear();
            }
        };

        for raw_line in stdout.lines() {
            let line = raw_line.trim();
            if line.starts_with("metadata for ") {
                flush_current(
                    &mut index,
                    current_subsong,
                    current_sample_rate,
                    current_samples,
                    &mut current_aliases,
                );
                current_subsong = None;
                current_sample_rate = None;
                current_samples = None;
            } else if let Some(rest) = line.strip_prefix("sample rate:") {
                if let Some(num) = rest.trim().split_whitespace().next() {
                    if let Ok(sr) = num.parse::<u32>() {
                        current_sample_rate = Some(sr);
                    }
                }
            } else if let Some(rest) = line
                .strip_prefix("stream total samples:")
                .or_else(|| line.strip_prefix("play duration:"))
            {
                if let Some(num) = rest.trim().split_whitespace().next() {
                    if let Ok(s) = num.parse::<u64>() {
                        current_samples = Some(s);
                    }
                }
            } else if let Some(rest) = line.strip_prefix("stream count:") {
                if let Ok(n) = rest.trim().parse::<usize>() {
                    index.stream_count = index.stream_count.max(n);
                }
            } else if let Some(rest) = line.strip_prefix("stream index:") {
                if let Ok(idx) = rest.trim().parse::<usize>() {
                    if current_subsong.is_some() && current_subsong != Some(idx) {
                        flush_current(
                            &mut index,
                            current_subsong,
                            current_sample_rate,
                            current_samples,
                            &mut current_aliases,
                        );
                        current_sample_rate = None;
                        current_samples = None;
                    }
                    current_subsong = Some(idx);
                    index.stream_count = index.stream_count.max(idx);
                }
            } else if let Some(rest) = line.strip_prefix("stream name:") {
                for alias in rest.split(';') {
                    let trimmed = alias.trim();
                    let lower_full = trimmed.to_ascii_lowercase();
                    let is_prefetch = lower_full.contains("[pre]");
                    let cleaned = trimmed
                        .split(" [")
                        .next()
                        .unwrap_or("")
                        .trim()
                        .to_ascii_lowercase();
                    if !cleaned.is_empty() {
                        current_aliases.push((cleaned, is_prefetch));
                    }
                }
            }
        }

        flush_current(
            &mut index,
            current_subsong,
            current_sample_rate,
            current_samples,
            &mut current_aliases,
        );

        index
    }

    fn pick_best_entry(key: &str, entries: &[ArchiveSubsongEntry]) -> Option<ArchiveSubsongEntry> {
        if entries.is_empty() {
            return None;
        }
        let is_loop_or_bgm = key.contains("loop") || key.starts_with("bgm_");
        entries
            .iter()
            .copied()
            .min_by_key(|e| {
                let prefetch_rank: u8 = if e.is_prefetch { 1 } else { 0 };
                // Avoid selecting a >6s shared loop track when looking up a one-shot SFX cue.
                let long_loop_penalty: u8 = if !is_loop_or_bgm {
                    if e.duration_ms().unwrap_or(0.0) >= 6_000.0 {
                        1
                    } else {
                        0
                    }
                } else {
                    0
                };
                // Prefer dedicated waves (fewer aliases) over multi-cue shared tracks, then shorter
                // duration for one-shot SFX or longer duration for BGM/loops, then lowest index.
                let dur_key = e.duration_samples.unwrap_or(0);
                let dur_rank = if is_loop_or_bgm {
                    u64::MAX.saturating_sub(dur_key)
                } else {
                    dur_key
                };
                (
                    prefetch_rank,
                    long_loop_penalty,
                    e.alias_count,
                    dur_rank,
                    e.subsong,
                )
            })
    }

    /// Resolve a lowercased stream name to its best subsong entry (including prefetch & duration info).
    pub fn resolve_subsong_entry(&self, stream_name: &str) -> Option<ArchiveSubsongEntry> {
        let key = stream_name.trim().to_ascii_lowercase();
        if key.is_empty() {
            return None;
        }
        if let Some(list) = self.name_to_entries.get(&key) {
            return Self::pick_best_entry(&key, list);
        }
        // CRI Atom selector cues (e.g. `se_touch_tap_jcritical`) frequently resolve to variant
        // wave names like `se_touch_tap_jcritical1` or `se_touch_tap_jcritical_0`.
        for suffix in ["1", "_0", "_1", "_action"] {
            let variant = format!("{key}{suffix}");
            if let Some(list) = self.name_to_entries.get(&variant) {
                return Self::pick_best_entry(&variant, list);
            }
        }
        // Prefix fallback (prefer non-prefetch, shortest matching key for determinism).
        let mut best: Option<(&str, ArchiveSubsongEntry)> = None;
        for (k, list) in &self.name_to_entries {
            if k.starts_with(&key) {
                if let Some(entry) = Self::pick_best_entry(k, list) {
                    let take = match best {
                        None => true,
                        Some((best_k, best_e)) => {
                            (entry.is_prefetch, k.len(), entry.subsong)
                                < (best_e.is_prefetch, best_k.len(), best_e.subsong)
                        }
                    };
                    if take {
                        best = Some((k.as_str(), entry));
                    }
                }
            }
        }
        best.map(|(_, entry)| entry)
    }

    /// Resolve a lowercased stream name (e.g. `se_touch_tap_jcritical`) to its best 1-based subsong index.
    pub fn resolve_subsong(&self, stream_name: &str) -> Option<usize> {
        self.resolve_subsong_entry(stream_name).map(|e| e.subsong)
    }
}

static CUE_MAP_CACHE: OnceLock<Mutex<HashMap<PathBuf, Arc<SfxCueMap>>>> = OnceLock::new();
static ARCHIVE_INDEX_CACHE: OnceLock<Mutex<HashMap<PathBuf, Arc<ArchiveSubsongIndex>>>> =
    OnceLock::new();

pub fn cached_sfx_cue_map(sound_dir: &Path) -> Option<Arc<SfxCueMap>> {
    let key = sound_dir.to_path_buf();
    let cache = CUE_MAP_CACHE.get_or_init(|| Mutex::new(HashMap::new()));
    if let Ok(guard) = cache.lock() {
        if let Some(hit) = guard.get(&key) {
            return Some(Arc::clone(hit));
        }
    }
    let parsed = Arc::new(SfxCueMap::from_sound_dir(sound_dir).ok()?);
    if let Ok(mut guard) = cache.lock() {
        guard.insert(key, Arc::clone(&parsed));
    }
    Some(parsed)
}

pub fn cached_archive_subsong_index(
    vgmstream_exe: &Path,
    archive_path: &Path,
    timeout: Duration,
) -> Option<Arc<ArchiveSubsongIndex>> {
    if !archive_path.is_file() {
        return None;
    }
    let key = archive_path.to_path_buf();
    let cache = ARCHIVE_INDEX_CACHE.get_or_init(|| Mutex::new(HashMap::new()));
    if let Ok(guard) = cache.lock() {
        if let Some(hit) = guard.get(&key) {
            return Some(Arc::clone(hit));
        }
    }

    let args = vec![
        OsString::from("-m"),
        OsString::from("-s"),
        OsString::from("1"),
        OsString::from("-S"),
        OsString::from("0"),
        archive_path.as_os_str().to_os_string(),
    ];
    let stdout = cli::run_cli_capture_stdout_with_timeout(
        vgmstream_exe,
        &args,
        timeout,
        4 * 1024 * 1024,
    )
    .ok()?;

    let index = Arc::new(ArchiveSubsongIndex::parse_vgmstream_metadata(&stdout));
    if index.stream_count == 0 {
        return None;
    }
    if let Ok(mut guard) = cache.lock() {
        guard.insert(key, Arc::clone(&index));
    }
    Some(index)
}

/// Synthesize a short, punchy, clean 48kHz 16-bit stereo PCM WAV gameplay/UI hit SFX
/// tailored to `SfxFallbackKind` when external CLI extraction is unavailable or fails.
pub fn synthesize_sfx_fallback_wav(
    out_tmp_path: &Path,
    kind: SfxFallbackKind,
    sample_rate: u32,
    channels: u16,
) -> ChuniResult<u64> {
    let sr = sample_rate.max(8_000);
    let ch = channels.max(1);
    let sr_f = sr as f64;

    let duration_sec = match kind {
        SfxFallbackKind::Answer => 0.055,
        SfxFallbackKind::Tap => 0.085,
        SfxFallbackKind::ExTap => 0.145,
        SfxFallbackKind::Flick => 0.120,
        SfxFallbackKind::Air => 0.165,
        SfxFallbackKind::Slide => 0.105,
        SfxFallbackKind::Hold => 0.120,
        SfxFallbackKind::Ui => 0.100,
        SfxFallbackKind::Miss => 0.110,
    };
    let total_frames = (duration_sec * sr_f).round().max(64.0) as u64;

    let out_file = File::create(out_tmp_path)
        .map_err(|e| ChuniError::Io(format!("create sfx wav {}: {e}", out_tmp_path.display())))?;
    let spec = WavSpec {
        channels: ch,
        sample_rate: sr,
        bits_per_sample: 16,
        sample_format: SampleFormat::Int,
    };
    let mut writer = WavWriter::new(BufWriter::new(out_file), spec)
        .map_err(|e| ChuniError::Media(format!("sfx wav writer init failed: {e}")))?;

    // Deterministic LCG for crisp transient/whoosh shimmer (no external RNG needed).
    let mut noise_state: u64 = 0x5EED_CAFE_1234_5678;
    let mut next_noise = || -> f64 {
        noise_state = noise_state
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        let bits = ((noise_state >> 33) as u32) as f64 / (u32::MAX as f64);
        bits * 2.0 - 1.0
    };

    let fade_out_frames = (sr_f * 0.012).round() as u64;

    for i in 0..total_frames {
        let t = i as f64 / sr_f;
        let progress = t / duration_sec;
        let attack = (t / 0.0012).min(1.0);
        let tail_env = if total_frames.saturating_sub(i) < fade_out_frames {
            total_frames.saturating_sub(i) as f64 / fade_out_frames.max(1) as f64
        } else {
            1.0
        };
        let n = next_noise();

        let (l, r) = match kind {
            SfxFallbackKind::Tap => {
                // Crisp percussive wood/arcade tap with fast pitch drop + transient click
                let freq = 340.0 + 980.0 * (-t * 70.0).exp();
                let body = (TAU * freq * t).sin() * (-t * 48.0).exp();
                let click = (TAU * 2400.0 * t).sin() * (-t * 160.0).exp() + 0.18 * n * (-t * 220.0).exp();
                let s = 0.62 * (0.72 * body + 0.35 * click);
                (s, s)
            }
            SfxFallbackKind::ExTap => {
                // Golden ExTap: punchy core + sparkling stereo triad chime
                let punch = (TAU * (260.0 + 700.0 * (-t * 60.0).exp()) * t).sin() * (-t * 36.0).exp();
                let chime_l = (TAU * 1760.0 * t).sin() + 0.65 * (TAU * 2637.0 * t).sin() + 0.45 * (TAU * 3520.0 * t).sin();
                let chime_r = (TAU * 1766.0 * t).sin() + 0.65 * (TAU * 2645.0 * t).sin() + 0.45 * (TAU * 3508.0 * t).sin();
                let shimmer_env = (-t * 20.0).exp();
                let l = 0.55 * punch + 0.24 * shimmer_env * chime_l;
                let r = 0.55 * punch + 0.24 * shimmer_env * chime_r;
                (l, r)
            }
            SfxFallbackKind::Flick => {
                // Rapid upward chirp + bright swish
                let freq = 780.0 + 2100.0 * progress;
                let env = (-t * 26.0).exp();
                let chirp = (TAU * freq * t).sin() * env;
                let swish = 0.22 * n * (progress * std::f64::consts::PI).sin() * (-t * 22.0).exp();
                (0.55 * chirp + swish, 0.55 * chirp - 0.5 * swish)
            }
            SfxFallbackKind::Air => {
                // Ascending airy swoosh + high stereo bell
                let env = (-t * 16.0).exp();
                let sweep = (TAU * (520.0 + 1800.0 * progress) * t).sin() * env;
                let bell_l = (TAU * 1318.5 * t).sin() * (-t * 18.0).exp();
                let bell_r = (TAU * 1975.5 * t).sin() * (-t * 18.0).exp();
                let air_noise = 0.16 * n * (progress * std::f64::consts::PI).sin();
                (
                    0.35 * sweep + 0.32 * bell_l + air_noise,
                    0.35 * sweep + 0.32 * bell_r - 0.5 * air_noise,
                )
            }
            SfxFallbackKind::Slide => {
                // Crystalline slide tick
                let env = (-t * 32.0).exp();
                let l = 0.48 * env * ((TAU * 1046.5 * t).sin() + 0.5 * (TAU * 2093.0 * t).sin());
                let r = 0.48 * env * ((TAU * 1050.0 * t).sin() + 0.5 * (TAU * 1568.0 * t).sin());
                (l, r)
            }
            SfxFallbackKind::Hold => {
                // Warm resonant hold accent
                let env = (-t * 24.0).exp();
                let s = 0.50 * env * ((TAU * 523.25 * t).sin() + 0.45 * (TAU * 1046.5 * t).sin());
                (s, s)
            }
            SfxFallbackKind::Ui => {
                // Clean two-step arcade confirmation chime (880Hz -> 1320Hz)
                let freq = if t < 0.038 { 880.0 } else { 1318.5 };
                let env = (-t * 26.0).exp();
                let s = 0.52 * env * ((TAU * freq * t).sin() + 0.25 * (TAU * freq * 2.0 * t).sin());
                (s, s)
            }
            SfxFallbackKind::Answer => {
                // Crisp high answer woodblock click
                let env = (-t * 85.0).exp();
                let s = 0.60 * env * ((TAU * 1480.0 * t).sin() + 0.3 * (TAU * 2960.0 * t).sin());
                (s, s)
            }
            SfxFallbackKind::Miss => {
                // Soft muted low thud
                let freq = 110.0 + 90.0 * (-t * 35.0).exp();
                let env = (-t * 30.0).exp();
                let s = 0.48 * env * (TAU * freq * t).sin();
                (s, s)
            }
        };

        let left_i16 = ((l * attack * tail_env).clamp(-0.95, 0.95) * 32767.0).round() as i16;
        let right_i16 = ((r * attack * tail_env).clamp(-0.95, 0.95) * 32767.0).round() as i16;

        match ch {
            1 => {
                let mono = ((left_i16 as i32 + right_i16 as i32) / 2) as i16;
                writer
                    .write_sample(mono)
                    .map_err(|e| ChuniError::Media(format!("sfx wav write failed: {e}")))?;
            }
            2 => {
                writer
                    .write_sample(left_i16)
                    .map_err(|e| ChuniError::Media(format!("sfx wav write failed: {e}")))?;
                writer
                    .write_sample(right_i16)
                    .map_err(|e| ChuniError::Media(format!("sfx wav write failed: {e}")))?;
            }
            n_ch => {
                for c in 0..n_ch {
                    let s = if c % 2 == 0 { left_i16 } else { right_i16 };
                    writer
                        .write_sample(s)
                        .map_err(|e| ChuniError::Media(format!("sfx wav write failed: {e}")))?;
                }
            }
        }
    }

    writer
        .finalize()
        .map_err(|e| ChuniError::Media(format!("sfx wav finalize failed: {e}")))?;
    Ok(total_frames)
}
