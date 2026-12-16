use chuni_types::{ChuniError, ChuniResult, JudgeConfig, JudgeWindowMs};
use std::collections::BTreeMap;

/// Arcade timing tables in `JudgeTiming.ini` are authored in 60fps frames.
pub const FRAME_MS: f64 = 1000.0 / 60.0;

/// Full parsed representation of a plaintext `JudgeTiming.ini` file.
///
/// Duplicate section headers (such as the two `[MINE]` blocks in stock
/// `JudgeTiming.ini`) are merged so keys from earlier blocks are preserved.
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

    /// Convert parsed INI into the standard `JudgeConfig` (defaults to `HARD`
    /// profile for Expert/Master/Ultima, falling back to `EASY` if absent).
    pub fn to_judge_config(&self) -> JudgeConfig {
        self.to_judge_config_for_difficulty(3)
    }

    /// Convert parsed INI into a `JudgeConfig` tailored to `diff_idx`
    /// (`0..=1` Basic/Advanced -> `*.EASY`, `2..=5` Expert+ -> `*.HARD`).
    pub fn to_judge_config_for_difficulty(&self, diff_idx: i32) -> JudgeConfig {
        let mut cfg = JudgeConfig::default();
        let use_easy = (0..=1).contains(&diff_idx);

        // 1. TAP
        let tap_sec = if use_easy {
            self.first_section(&["TAP.EASY", "TAP.HARD", "TAP"])
        } else {
            self.first_section(&["TAP.HARD", "TAP.EASY", "TAP"])
        };
        if let Some(sec) = tap_sec {
            cfg.tap = extract_symmetric_window(sec, &cfg.tap);
        }

        // 2. EX TAP
        let ext_sec = if use_easy {
            self.first_section(&["EXT.EASY", "EXT.HARD", "EXT"])
        } else {
            self.first_section(&["EXT.HARD", "EXT.EASY", "EXT"])
        };
        if let Some(sec) = ext_sec {
            cfg.ex_tap = extract_symmetric_window(sec, &cfg.ex_tap);
        }

        // 3. FLICK (prefer FLICK.SLASH for slash tolerance, fallback to FLICK.TAP)
        if let Some(sec) = self.first_section(&["FLICK.SLASH", "FLICK.TAP", "FLICK"]) {
            cfg.flick = extract_symmetric_window(sec, &cfg.flick);
        }

        // 4. HOLD (KEEP)
        if let Some(sec) = self.section("KEEP") {
            let jcr = sec
                .get("KEEP_JCR")
                .or_else(|| sec.get("KEEP_JHV"))
                .map(|v| frames_to_ms(*v));
            let jus = sec.get("KEEP_JUS").map(|v| frames_to_ms(*v));
            let atk = sec.get("KEEP_ATK").map(|v| frames_to_ms(*v));
            let jcr_ms = jcr.unwrap_or(cfg.hold.justice_critical);
            let jus_ms = jus.unwrap_or(jcr_ms.max(cfg.hold.justice)).max(jcr_ms);
            let atk_ms = atk.unwrap_or(jus_ms.max(cfg.hold.attack)).max(jus_ms);
            cfg.hold = JudgeWindowMs {
                justice_critical: jcr_ms,
                justice: jus_ms,
                attack: atk_ms,
                miss: atk_ms,
            };
        }

        // 5. SLIDE (SLIDE.04 / SLIDE.16 .. SLIDE.01)
        let slide_sec = self.first_section(&[
            "SLIDE.04", "SLIDE.08", "SLIDE.16", "SLIDE.01", "SLIDE",
        ]);
        if let Some(sec) = slide_sec {
            let area = max_abs_opt(sec.get("AREA_FAST"), sec.get("AREA_LATE"))
                .map(frames_to_ms);
            let trig = max_abs_opt(sec.get("TRIG_FAST"), sec.get("TRIG_LATE"))
                .map(frames_to_ms);
            if let (Some(a), Some(t)) = (area, trig) {
                let jcr = a.min(t);
                let atk = a.max(t);
                let jus = ((jcr + atk) * 0.5).max(jcr);
                cfg.slide = JudgeWindowMs {
                    justice_critical: jcr,
                    justice: jus,
                    attack: atk,
                    miss: atk,
                };
            }
        }

        // 6. AIR (prefer symmetric AIR.TAPDOWN / AIR.KEEPDOWN, fallback to AIR.TAPUP)
        if let Some(sec) = self.first_section(&[
            "AIR.TAPDOWN",
            "AIR.KEEPDOWN",
            "AIR.TAPUP",
            "AIR.KEEPUP",
        ]) {
            cfg.air = extract_symmetric_window(sec, &cfg.air);
        }

        // 7. AIR ACTION
        if let Some(sec) = self.first_section(&["AIR.ACTION", "AIR.LADDER"]) {
            cfg.air_action = extract_symmetric_window(sec, &cfg.air_action);
        }

        // 8. MINE (merged from both [MINE] sections: IN/OUT/NG has real timing frames)
        if let Some(sec) = self.section("MINE") {
            let from_in_out_ng = [sec.get("IN"), sec.get("OUT"), sec.get("NG")]
                .into_iter()
                .flatten()
                .map(|v| v.abs())
                .fold(0.0_f64, f64::max);
            if from_in_out_ng > 0.0 {
                let w = frames_to_ms(from_in_out_ng);
                cfg.mine = JudgeWindowMs {
                    justice_critical: w,
                    justice: w,
                    attack: w,
                    miss: w,
                };
            } else {
                let from_fl = max_abs_opt(sec.get("FAST_MIS"), sec.get("LATE_MIS"))
                    .unwrap_or(0.0);
                if from_fl > 0.0 {
                    let w = frames_to_ms(from_fl);
                    cfg.mine = JudgeWindowMs {
                        justice_critical: w,
                        justice: w,
                        attack: w,
                        miss: w,
                    };
                }
            }
        }

        // 9. OFFSETS ([OFFSET] values are in 60fps frames)
        if let Some(sec) = self.section("OFFSET") {
            if let Some(&music_frames) = sec.get("MUSIC") {
                cfg.audio_offset_ms = music_frames * FRAME_MS;
            }
            if let Some(&judge_frames) = sec.get("JUDGE") {
                cfg.judge_offset_ms = judge_frames * FRAME_MS;
            }
        }

        cfg
    }

    fn first_section(&self, names: &[&str]) -> Option<&BTreeMap<String, f64>> {
        for &name in names {
            if let Some(sec) = self.section(name) {
                return Some(sec);
            }
        }
        None
    }
}

/// Parse plaintext `JudgeTiming.ini` into a `JudgeConfig`.
pub fn parse_judge_timing_ini(raw: &str) -> ChuniResult<JudgeConfig> {
    let parsed = ParsedJudgeTimingIni::parse(raw)?;
    Ok(parsed.to_judge_config())
}

/// Parse plaintext `JudgeTiming.ini` into the detailed section table.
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

fn max_abs_opt(a: Option<&f64>, b: Option<&f64>) -> Option<f64> {
    match (a, b) {
        (Some(&x), Some(&y)) => Some(x.abs().max(y.abs())),
        (Some(&x), None) => Some(x.abs()),
        (None, Some(&y)) => Some(y.abs()),
        (None, None) => None,
    }
}

fn extract_symmetric_window(
    sec: &BTreeMap<String, f64>,
    fallback: &JudgeWindowMs,
) -> JudgeWindowMs {
    let jcr = max_abs_opt(sec.get("FAST_JCR"), sec.get("LATE_JCR"))
        .map(frames_to_ms)
        .filter(|v| *v > 0.0)
        .unwrap_or(fallback.justice_critical);
    let jus = max_abs_opt(sec.get("FAST_JUS"), sec.get("LATE_JUS"))
        .map(frames_to_ms)
        .filter(|v| *v > 0.0)
        .unwrap_or(fallback.justice)
        .max(jcr);
    let atk = max_abs_opt(sec.get("FAST_ATK"), sec.get("LATE_ATK"))
        .map(frames_to_ms)
        .filter(|v| *v > 0.0)
        .unwrap_or(fallback.attack)
        .max(jus);
    let mis = max_abs_opt(sec.get("FAST_MIS"), sec.get("LATE_MIS"))
        .map(frames_to_ms)
        .filter(|v| *v > 0.0)
        .unwrap_or(fallback.miss)
        .max(atk);

    JudgeWindowMs {
        justice_critical: jcr,
        justice: jus,
        attack: atk,
        miss: mis,
    }
}
