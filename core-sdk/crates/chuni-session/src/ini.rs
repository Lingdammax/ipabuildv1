use chuni_types::{
    AirCategoryParam, AirHoldTimingParam, AirSensorParam, ChuniError, ChuniResult, FlickWidthParam,
    JudgeConfig, JudgeWindowMs, KeepTimingParam, MineTimingParam, NativeJudgeTiming,
    OffsetTimingParam, SlideWidthParam, TapWindowParam,
};
use std::collections::BTreeMap;

/// Arcade timing tables in `JudgeTiming.ini` are authored in 60fps frames (`1F = 16.666667 ms`).
pub const FRAME_MS: f64 = 1000.0 / 60.0;

/// Full parsed representation of a plaintext `JudgeTiming.ini` file.
///
/// Duplicate section headers (specifically the two `[MINE]` blocks in stock
/// `JudgeTiming.ini`) are merged into one section map so keys from both blocks
/// (`OFFSET/IN/OUT/NG` + `CUT/MINIMALIZE/FAST_*/LATE_*`) are preserved.
#[derive(Debug, Clone, Default)]
pub struct ParsedJudgeTimingIni {
    pub sections: BTreeMap<String, BTreeMap<String, f64>>,
}

impl ParsedJudgeTimingIni {
    /// Parse plaintext `JudgeTiming.ini` content into merged numeric sections.
    pub fn parse(raw: &str) -> ChuniResult<Self> {
        let content = raw.strip_prefix('\u{FEFF}').unwrap_or(raw);
        let mut sections: BTreeMap<String, BTreeMap<String, f64>> = BTreeMap::new();
        let mut current_section: Option<String> = None;
        let mut parsed_pairs = 0usize;

        for (line_idx, raw_line) in content.lines().enumerate() {
            let line = strip_comment(raw_line).trim();
            if line.is_empty() {
                continue;
            }
            if line.starts_with('[') && line.ends_with(']') {
                let name = line[1..line.len() - 1].trim().to_ascii_uppercase();
                if name.is_empty() {
                    return Err(ChuniError::Parse(format!(
                        "empty section header at line {}",
                        line_idx + 1
                    )));
                }
                sections.entry(name.clone()).or_default();
                current_section = Some(name);
                continue;
            }
            let Some((raw_k, raw_v)) = line.split_once('=') else {
                return Err(ChuniError::Parse(format!(
                    "expected key = value at line {}: {:?}",
                    line_idx + 1,
                    line
                )));
            };
            let Some(sec_name) = current_section.as_ref() else {
                return Err(ChuniError::Parse(format!(
                    "key-value pair before any section header at line {}",
                    line_idx + 1
                )));
            };
            let key = raw_k.trim().to_ascii_uppercase();
            let val_str = raw_v.trim();
            if key.is_empty() {
                return Err(ChuniError::Parse(format!(
                    "empty key at line {}",
                    line_idx + 1
                )));
            }
            let val: f64 = val_str.parse().map_err(|e| {
                ChuniError::Parse(format!(
                    "invalid numeric value for [{}].{} at line {}: {:?} ({})",
                    sec_name,
                    key,
                    line_idx + 1,
                    val_str,
                    e
                ))
            })?;
            if !val.is_finite() {
                return Err(ChuniError::Parse(format!(
                    "non-finite numeric value for [{}].{} at line {}: {:?}",
                    sec_name,
                    key,
                    line_idx + 1,
                    val_str
                )));
            }
            sections
                .entry(sec_name.clone())
                .or_default()
                .insert(key, val);
            parsed_pairs += 1;
        }

        if sections.is_empty() || parsed_pairs == 0 {
            return Err(ChuniError::Parse(
                "JudgeTiming.ini contains no valid sections or key-value pairs".to_string(),
            ));
        }

        Ok(Self { sections })
    }

    pub fn get(&self, section: &str, key: &str) -> Option<f64> {
        let sec = section.to_ascii_uppercase();
        let k = key.to_ascii_uppercase();
        self.sections.get(&sec).and_then(|m| m.get(&k)).copied()
    }

    pub fn section(&self, section: &str) -> Option<&BTreeMap<String, f64>> {
        self.sections.get(&section.to_ascii_uppercase())
    }

    /// Number of merged INI sections (stock `JudgeTiming.ini` has 51 unique merged sections from 52 raw headers).
    pub fn section_count(&self) -> usize {
        self.sections.len()
    }

    /// Total key-value pairs across all merged sections (stock `JudgeTiming.ini` has 351 fields).
    pub fn total_field_count(&self) -> usize {
        self.sections.values().map(|m| m.len()).sum()
    }

    /// Signed millisecond conversion of `[section].key` (60fps frames -> ms).
    pub fn get_signed_ms(&self, section: &str, key: &str) -> Option<f64> {
        self.get(section, key).map(|frames| frames * FRAME_MS)
    }

    /// `[MINE]` merged `IN` / `OUT` / `NG` bounds in signed milliseconds.
    pub fn mine_bounds_ms(&self) -> Option<(f64, f64, f64)> {
        let sec = self.section("MINE")?;
        let in_ms = sec.get("IN").copied()? * FRAME_MS;
        let out_ms = sec.get("OUT").copied()? * FRAME_MS;
        let ng_ms = sec.get("NG").copied()? * FRAME_MS;
        Some((in_ms, out_ms, ng_ms))
    }

    /// Build the full 351-field `JudgeTimingManager` overlaid on stock arcade defaults.
    pub fn to_timing_manager(&self) -> JudgeTimingManager {
        let mut mgr = JudgeTimingManager::default();
        mgr.apply_parsed(self);
        mgr
    }

    /// Convert parsed INI into a default `JudgeConfig` (`diff_idx = 0`, `EASY` profile).
    ///
    /// Both `EASY` and `HARD` tables are always embedded inside `cfg.native_timing`.
    pub fn to_judge_config(&self) -> JudgeConfig {
        self.to_timing_manager().to_judge_config(0, false)
    }

    /// Convert parsed INI into a `JudgeConfig` for `diff_idx` following authentic `chusanApp.exe`
    /// (`0x00b703f0`, `0x00b43596`, `0x00c3ca6a`):
    /// - `diff_idx < 2` (`BASIC=0, ADVANCED=1`) -> `[TAP.EASY]` / `[EXT.EASY]` (`±6.0F = ±100.0 ms`)
    /// - `diff_idx >= 2` (`EXPERT=2, MASTER=3, ULTIMA=4, WORLD'S END=5`) -> `[TAP.HARD]` / `[EXT.HARD]` (`±5.0F = ±83.333 ms`)
    pub fn to_judge_config_for_difficulty(&self, diff_idx: i32) -> JudgeConfig {
        self.to_judge_config_for_difficulty_and_custom(diff_idx, false)
    }

    /// Convert parsed INI into a `JudgeConfig` for `(diff_idx, is_custom)`:
    /// `diff_idx < 2 || is_custom` -> `EASY (±6F)`; `diff_idx >= 2 && !is_custom` -> `HARD (±5F)`.
    pub fn to_judge_config_for_difficulty_and_custom(
        &self,
        diff_idx: i32,
        is_custom: bool,
    ) -> JudgeConfig {
        let clamped_diff = diff_idx.clamp(0, 5) as u8;
        self.to_timing_manager()
            .to_judge_config(clamped_diff, is_custom)
    }

    /// Convert parsed INI into a `JudgeConfig`, explicitly selecting `[TAP.HARD]` / `[EXT.HARD]`
    /// (`±5.0F`) when `use_hard_profile` is `true`, or `[TAP.EASY]` / `[EXT.EASY]` (`±6.0F`) when `false`.
    pub fn to_judge_config_with_hard_profile(&self, use_hard_profile: bool) -> JudgeConfig {
        let diff_idx = if use_hard_profile { 2 } else { 0 };
        self.to_timing_manager().to_judge_config(diff_idx, false)
    }
}

/// Complete 351-field authentic `chusanApp.exe` `JudgeTimingManager` (`*(0x01cb9ed4)`, `sizeof=0xb0c`).
///
/// Covers all 51 merged INI sections (from 52 raw headers, including dual `[MINE]` blocks,
/// 16 `[SLIDE.16..01]`, 16 `[FLICK.16..01]`, 8 `[AIR.*]` categories, `[KEEP]`, `[AIR]`,
/// `[AIRHOLD]`, and active `[OFFSET].{MUSIC,DRAW,ANSWER,AUTOPLAY}`).
///
/// Strictly **never** reads the dead field `[OFFSET].JUDGE (+0xb08)`.
#[derive(Debug, Clone, PartialEq)]
pub struct JudgeTimingManager {
    timing: NativeJudgeTiming,
}

impl Default for JudgeTimingManager {
    fn default() -> Self {
        Self {
            timing: NativeJudgeTiming::default(),
        }
    }
}

impl JudgeTimingManager {
    /// Construct from an existing `NativeJudgeTiming` snapshot.
    pub fn from_native(timing: NativeJudgeTiming) -> Self {
        Self { timing }
    }

    /// Parse plaintext `JudgeTiming.ini` overlaid on authentic stock defaults.
    pub fn from_ini_str(raw: &str) -> ChuniResult<Self> {
        let parsed = ParsedJudgeTimingIni::parse(raw)?;
        let mut mgr = Self::default();
        mgr.apply_parsed(&parsed);
        Ok(mgr)
    }

    /// Apply a partial or full course INI hot-override (e.g. `JudgeTimingLv1..3.ini` / `JudgeTimingAir.ini`).
    pub fn apply_override_ini(&mut self, raw: &str) -> ChuniResult<()> {
        let parsed = ParsedJudgeTimingIni::parse(raw)?;
        self.apply_parsed(&parsed);
        Ok(())
    }

    /// Overlay all recognized sections from `parsed` onto this manager.
    pub fn apply_parsed(&mut self, parsed: &ParsedJudgeTimingIni) {
        // 1. Tap / ExTap / Flick / Mine-2nd-block 7 groups (`JTM +0x580..+0x707`)
        if let Some(sec) = parsed.section("TAP") {
            apply_tap_window(&mut self.timing.tap_easy, sec);
            apply_tap_window(&mut self.timing.tap_hard, sec);
        }
        if let Some(sec) = parsed.section("TAP.EASY") {
            apply_tap_window(&mut self.timing.tap_easy, sec);
        }
        if let Some(sec) = parsed.section("TAP.HARD") {
            apply_tap_window(&mut self.timing.tap_hard, sec);
        }

        if let Some(sec) = parsed.section("EXT") {
            apply_tap_window(&mut self.timing.ext_easy, sec);
            apply_tap_window(&mut self.timing.ext_hard, sec);
        }
        if let Some(sec) = parsed.section("EXT.EASY") {
            apply_tap_window(&mut self.timing.ext_easy, sec);
        }
        if let Some(sec) = parsed.section("EXT.HARD") {
            apply_tap_window(&mut self.timing.ext_hard, sec);
        }

        if let Some(sec) = parsed.section("FLICK") {
            apply_tap_window(&mut self.timing.flick_slash, sec);
        }
        if let Some(sec) = parsed.section("FLICK.TAP") {
            apply_tap_window(&mut self.timing.flick_tap, sec);
        }
        if let Some(sec) = parsed.section("FLICK.SLASH") {
            apply_tap_window(&mut self.timing.flick_slash, sec);
        }

        // 2. `[KEEP]` (`JTM +0x708..+0x71c`)
        if let Some(sec) = parsed.section("KEEP") {
            apply_keep(&mut self.timing.keep, sec);
        }

        // 3. Merged dual `[MINE]` sections:
        //    - Block 1 (`JTM +0x720..+0x72c`): OFFSET, IN, OUT, NG
        //    - Block 2 (`JTM +0x6d0..+0x707`): CUT, MINIMALIZE, FAST_*, LATE_*
        if let Some(sec) = parsed.section("MINE") {
            apply_mine_integrator(&mut self.timing.mine, sec);
            apply_tap_window(&mut self.timing.mine_tap, sec);
        }

        // 4. `[SLIDE.01]` .. `[SLIDE.16]` (`JTM +0x730..+0x86f`, stored at index `width - 1`)
        for w in 1..=16usize {
            let sec_name = format!("SLIDE.{:02}", w);
            if let Some(sec) = parsed.section(&sec_name) {
                apply_slide_width(&mut self.timing.slide_widths[w - 1], sec);
            }
        }

        // 5. `[AIR]` (`JTM +0x870..+0x878`)
        if let Some(sec) = parsed.section("AIR") {
            apply_air_sensor(&mut self.timing.air, sec);
        }

        // 6. `[AIRHOLD]` (`JTM +0x87c..+0x894`)
        if let Some(sec) = parsed.section("AIRHOLD") {
            apply_air_hold(&mut self.timing.air_hold, sec);
        }

        // 7. 8 `[AIR.*]` groups (`JTM +0x898..+0xa77`):
        //    `AIR.TAPUP.FAST_JCR = 0.0F` and `LOG = 6` (frame count, NOT timing window!)
        const AIR_SECTIONS: [&str; 8] = [
            "AIR.KEEPUP",
            "AIR.KEEPDOWN",
            "AIR.TAPUP",
            "AIR.TAPDOWN",
            "AIR.FLICKUP",
            "AIR.FLICKDOWN",
            "AIR.ACTION",
            "AIR.LADDER",
        ];
        for (idx, sec_name) in AIR_SECTIONS.iter().enumerate() {
            if let Some(sec) = parsed.section(sec_name) {
                apply_air_category(&mut self.timing.air_categories[idx], sec);
            }
        }

        // 8. `[FLICK.01]` .. `[FLICK.16]` (`JTM +0xa78..+0xaf7`, stored at index `width - 1`)
        for w in 1..=16usize {
            let sec_name = format!("FLICK.{:02}", w);
            if let Some(sec) = parsed.section(&sec_name) {
                apply_flick_width(&mut self.timing.flick_widths[w - 1], sec);
            }
        }

        // 9. `[OFFSET]` (`JTM +0xaf8..+0xb04`): MUSIC, DRAW, ANSWER, AUTOPLAY only.
        //    DEAD FIELD `[OFFSET].JUDGE (+0xb08)` IS INTENTIONALLY NEVER READ.
        if let Some(sec) = parsed.section("OFFSET") {
            apply_offsets_without_dead_judge(&mut self.timing.offset, sec);
        }
    }

    #[inline]
    pub fn timing(&self) -> &NativeJudgeTiming {
        &self.timing
    }

    #[inline]
    pub fn into_timing(self) -> NativeJudgeTiming {
        self.timing
    }

    #[inline]
    pub fn tap_window(&self, diff_idx: u8, is_custom: bool) -> &TapWindowParam {
        self.timing.tap_window(diff_idx, is_custom)
    }

    #[inline]
    pub fn ext_window(&self, diff_idx: u8, is_custom: bool) -> &TapWindowParam {
        self.timing.ext_window(diff_idx, is_custom)
    }

    /// Materialize a `JudgeConfig` for `(diff_idx, is_custom)` with both legacy ms windows
    /// and the full 351-field `native_timing` attached.
    ///
    /// - `diff_idx < 2 || is_custom` -> `[TAP.EASY]` / `[EXT.EASY]` (`±6.0F = ±100.0 ms`)
    /// - `diff_idx >= 2 && !is_custom` (`EXP/MAS/ULT/WE`) -> `[TAP.HARD]` / `[EXT.HARD]` (`±5.0F = ±83.333 ms`)
    pub fn to_judge_config(&self, diff_idx: u8, is_custom: bool) -> JudgeConfig {
        let mut cfg = JudgeConfig::default();
        cfg.diff_idx = diff_idx.min(5);
        cfg.is_custom = is_custom;
        cfg.is_120hz = true;
        cfg.native_timing = self.timing.clone();

        // Populate legacy ms convenience windows consistently from `native_timing`.
        let tap_p = self.timing.tap_window(cfg.diff_idx, cfg.is_custom);
        cfg.tap = tap_param_to_legacy_window_ms(tap_p);

        let ext_p = self.timing.ext_window(cfg.diff_idx, cfg.is_custom);
        cfg.ex_tap = tap_param_to_legacy_window_ms(ext_p);

        cfg.flick = tap_param_to_legacy_window_ms(&self.timing.flick_slash);

        let keep_win = JudgeWindowMs {
            justice_critical: frames_to_ms(self.timing.keep.keep_jcr),
            justice: frames_to_ms(self.timing.keep.keep_jus),
            attack: frames_to_ms(self.timing.keep.keep_atk),
            miss: frames_to_ms(self.timing.keep.keep_atk),
        };
        cfg.hold = keep_win.clone();
        cfg.slide = keep_win;

        // Symmetric reference for legacy `cfg.air` (`AIR.TAPDOWN`), `cfg.air_action` (`AIR.ACTION`),
        // `cfg.air_crush` (`AIR.LADDER`), and `cfg.air_hold` (`AIRHOLD`).
        cfg.air = air_cat_to_legacy_window_ms(&self.timing.air_categories[3]);
        cfg.air_action = air_cat_to_legacy_window_ms(&self.timing.air_categories[6]);
        cfg.air_crush = air_cat_to_legacy_window_ms(&self.timing.air_categories[7]);
        cfg.air_hold = JudgeWindowMs {
            justice_critical: frames_to_ms(self.timing.air_hold.keep_jcr),
            justice: frames_to_ms(self.timing.air_hold.keep_jus),
            attack: frames_to_ms(self.timing.air_hold.keep_atk),
            miss: frames_to_ms(self.timing.air_hold.keep_atk),
        };

        let early_in_ms = frames_to_ms(self.timing.mine.in_frame);
        let late_out_ms = frames_to_ms(self.timing.mine.out_frame);
        cfg.mine = JudgeWindowMs {
            justice_critical: early_in_ms,
            justice: early_in_ms,
            attack: early_in_ms,
            miss: late_out_ms,
        };

        // `[OFFSET].MUSIC` lives natively in `cfg.native_timing.offset.music`;
        // `[OFFSET].JUDGE` is a dead field and MUST NEVER populate `judge_offset_ms` / `judge_timing_offset_ms`.
        cfg.audio_offset_ms = 0.0;
        cfg.judge_offset_ms = 0.0;
        cfg.play_timing_offset_ms = 0.0;
        cfg.judge_timing_offset_ms = 0.0;

        cfg
    }
}

/// Parse plaintext `JudgeTiming.ini` into a `JudgeConfig` (defaults to `diff_idx = 0`, with full
/// 351-field `native_timing` embedded for dynamic difficulty selection).
pub fn parse_judge_timing_ini(raw: &str) -> ChuniResult<JudgeConfig> {
    let parsed = ParsedJudgeTimingIni::parse(raw)?;
    Ok(parsed.to_judge_config())
}

/// Parse plaintext `JudgeTiming.ini` into the detailed merged section table.
pub fn parse_judge_timing_ini_detailed(raw: &str) -> ChuniResult<ParsedJudgeTimingIni> {
    ParsedJudgeTimingIni::parse(raw)
}

#[inline]
pub fn frames_to_ms(frames: f64) -> f64 {
    frames.abs() * FRAME_MS
}

fn strip_comment(line: &str) -> &str {
    let mut end = line.len();
    for marker in [';', '#'] {
        if let Some(idx) = line.find(marker) {
            if idx < end {
                end = idx;
            }
        }
    }
    &line[..end]
}

fn apply_tap_window(dst: &mut TapWindowParam, sec: &BTreeMap<String, f64>) {
    if let Some(&v) = sec.get("CUT") {
        dst.cut = v != 0.0;
    }
    if let Some(&v) = sec.get("MINIMALIZE") {
        dst.minimalize = v != 0.0;
    }
    if let Some(&v) = sec.get("FAST_MIS") {
        dst.fast_mis = v;
    }
    if let Some(&v) = sec.get("FAST_ATK") {
        dst.fast_atk = v;
    }
    if let Some(&v) = sec.get("FAST_JUS") {
        dst.fast_jus = v;
    }
    if let Some(&v) = sec.get("FAST_JCR") {
        dst.fast_jcr = v;
    }
    if let Some(&v) = sec.get("FAST_JHV") {
        dst.fast_jhv = v;
    }
    if let Some(&v) = sec.get("FAST_FIX") {
        dst.fast_fix = v;
    }
    if let Some(&v) = sec.get("LATE_FIX") {
        dst.late_fix = v;
    }
    if let Some(&v) = sec.get("LATE_JHV") {
        dst.late_jhv = v;
    }
    if let Some(&v) = sec.get("LATE_JCR") {
        dst.late_jcr = v;
    }
    if let Some(&v) = sec.get("LATE_JUS") {
        dst.late_jus = v;
    }
    if let Some(&v) = sec.get("LATE_ATK") {
        dst.late_atk = v;
    }
    if let Some(&v) = sec.get("LATE_MIS") {
        dst.late_mis = v;
    }
}

fn apply_keep(dst: &mut KeepTimingParam, sec: &BTreeMap<String, f64>) {
    if let Some(&v) = sec.get("OFFSET") {
        dst.offset = v;
    }
    if let Some(&v) = sec.get("SEOFFSET") {
        dst.se_offset = v;
    }
    if let Some(&v) = sec.get("KEEP_JHV") {
        dst.keep_jhv = v;
    }
    if let Some(&v) = sec.get("KEEP_JCR") {
        dst.keep_jcr = v;
    }
    if let Some(&v) = sec.get("KEEP_JUS") {
        dst.keep_jus = v;
    }
    if let Some(&v) = sec.get("KEEP_ATK") {
        dst.keep_atk = v;
    }
}

fn apply_mine_integrator(dst: &mut MineTimingParam, sec: &BTreeMap<String, f64>) {
    if let Some(&v) = sec.get("OFFSET") {
        dst.offset = v;
    }
    if let Some(&v) = sec.get("IN") {
        dst.in_frame = v;
    }
    if let Some(&v) = sec.get("OUT") {
        dst.out_frame = v;
    }
    if let Some(&v) = sec.get("NG") {
        dst.ng_frame = v;
    }
}

fn apply_slide_width(dst: &mut SlideWidthParam, sec: &BTreeMap<String, f64>) {
    if let Some(&v) = sec.get("WIDTH") {
        dst.width = v;
    }
    if let Some(&v) = sec.get("TRIG_FAST") {
        dst.trig_fast = v;
    }
    if let Some(&v) = sec.get("AREA_FAST") {
        dst.area_fast = v;
    }
    if let Some(&v) = sec.get("AREA_LATE") {
        dst.area_late = v;
    }
    if let Some(&v) = sec.get("TRIG_LATE") {
        dst.trig_late = v;
    }
}

fn apply_flick_width(dst: &mut FlickWidthParam, sec: &BTreeMap<String, f64>) {
    if let Some(&v) = sec.get("WIDTH") {
        dst.width = v.round() as i32;
    }
    if let Some(&v) = sec.get("WIDTH_MOVE") {
        dst.width_move = v;
    }
}

fn apply_air_sensor(dst: &mut AirSensorParam, sec: &BTreeMap<String, f64>) {
    if let Some(&v) = sec.get("OFFSET") {
        dst.offset = v;
    }
    if let Some(&v) = sec.get("DIS_LOG") {
        dst.dis_log = v.max(0.0).round() as u32;
    }
    if let Some(&v) = sec.get("DIS_LIMIT") {
        dst.dis_limit = v.max(0.0).round() as u32;
    }
}

fn apply_air_hold(dst: &mut AirHoldTimingParam, sec: &BTreeMap<String, f64>) {
    if let Some(&v) = sec.get("OFFSET") {
        dst.offset = v;
    }
    if let Some(&v) = sec.get("HEIGHT_UP") {
        dst.height_up = v.round() as i32;
    }
    if let Some(&v) = sec.get("HEIGHT_DOWN") {
        dst.height_down = v.round() as i32;
    }
    if let Some(&v) = sec.get("KEEP_JHV") {
        dst.keep_jhv = v;
    }
    if let Some(&v) = sec.get("KEEP_JCR") {
        dst.keep_jcr = v;
    }
    if let Some(&v) = sec.get("KEEP_JUS") {
        dst.keep_jus = v;
    }
    if let Some(&v) = sec.get("KEEP_ATK") {
        dst.keep_atk = v;
    }
}

fn apply_air_category(dst: &mut AirCategoryParam, sec: &BTreeMap<String, f64>) {
    if let Some(&v) = sec.get("OFFSET") {
        dst.offset = v;
    }
    if let Some(&v) = sec.get("LOG") {
        dst.log = v.max(1.0).round() as u32;
    }
    if let Some(&v) = sec.get("HEIGHT_ABS") {
        dst.height_abs = v.round() as i32;
    }
    if let Some(&v) = sec.get("HEIGHT_UP") {
        dst.height_up = v.round() as i32;
    }
    if let Some(&v) = sec.get("HEIGHT_DOWN") {
        dst.height_down = v.round() as i32;
    }
    if let Some(&v) = sec.get("FAST_MIS") {
        dst.fast_mis = v;
    }
    if let Some(&v) = sec.get("FAST_ATK") {
        dst.fast_atk = v;
    }
    if let Some(&v) = sec.get("FAST_JUS") {
        dst.fast_jus = v;
    }
    if let Some(&v) = sec.get("FAST_JCR") {
        dst.fast_jcr = v;
    }
    if let Some(&v) = sec.get("FAST_JHV") {
        dst.fast_jhv = v;
    }
    if let Some(&v) = sec.get("LATE_JHV") {
        dst.late_jhv = v;
    }
    if let Some(&v) = sec.get("LATE_JCR") {
        dst.late_jcr = v;
    }
    if let Some(&v) = sec.get("LATE_JUS") {
        dst.late_jus = v;
    }
    if let Some(&v) = sec.get("LATE_ATK") {
        dst.late_atk = v;
    }
    if let Some(&v) = sec.get("LATE_MIS") {
        dst.late_mis = v;
    }
}

fn apply_offsets_without_dead_judge(dst: &mut OffsetTimingParam, sec: &BTreeMap<String, f64>) {
    if let Some(&v) = sec.get("MUSIC") {
        dst.music = v;
    }
    if let Some(&v) = sec.get("DRAW") {
        dst.draw = v;
    }
    if let Some(&v) = sec.get("ANSWER") {
        dst.answer = v;
    }
    if let Some(&v) = sec.get("AUTOPLAY") {
        dst.autoplay = v;
    }
    // Deliberately ignore dead key `JUDGE` (`JTM +0xb08`, 0 runtime reads in `chusanApp.exe`).
}

fn tap_param_to_legacy_window_ms(p: &TapWindowParam) -> JudgeWindowMs {
    let jcr = frames_to_ms(p.fast_jcr.abs().max(p.late_jcr.abs()));
    let jus = frames_to_ms(p.fast_jus.abs().max(p.late_jus.abs())).max(jcr);
    let atk = frames_to_ms(p.fast_atk.abs().max(p.late_atk.abs())).max(jus);
    let mis = frames_to_ms(p.fast_mis.abs().max(p.late_mis.abs())).max(atk);
    JudgeWindowMs {
        justice_critical: jcr,
        justice: jus,
        attack: atk,
        miss: mis,
    }
}

fn air_cat_to_legacy_window_ms(p: &AirCategoryParam) -> JudgeWindowMs {
    let jcr = frames_to_ms(p.fast_jcr.abs().max(p.late_jcr.abs()));
    let jus = frames_to_ms(p.fast_jus.abs().max(p.late_jus.abs())).max(jcr);
    let atk = frames_to_ms(p.fast_atk.abs().max(p.late_atk.abs())).max(jus);
    let mis = frames_to_ms(p.fast_mis.abs().max(p.late_mis.abs())).max(atk);
    JudgeWindowMs {
        justice_critical: jcr,
        justice: jus,
        attack: atk,
        miss: mis,
    }
}
