#![allow(dead_code)]
//! Authentic `chusanApp.exe` `ScoreCalc` (`0x00bb2d40`, `0x00bb0fa5`, `0x00bb1ac0`, `0x00bb2520`,
//! `0x00bb1ad0`): 5-tier `MIS/ATK/JUS/JCR/JHV`, `99,999` combo cap, exact 1,010,000 integer floor,
//! dual-aperture FAST/LATE (HUD unrestricted vs result-screen strictly `Cat 0` + 7-bar detail),
//! and `all_judged`-gated `FC`/`AJ`/`AJC`.
//!
//! Wave 0 frozen cross-module contract. Wave 1 owner: `rust-ground-core`.

use crate::rating::{calc_rank, calc_single_rating};
use crate::{FastLateDir, JudgeTier, RawJudgeOutcome};
use chuni_types::{ChartMeta, JudgeEvent, JudgeGrade, SessionResult};

/// Authentic `chusanApp.exe` (`0x00bb0fa5`) maximum combo display/storage cap.
pub(crate) const MAX_COMBO_CAP: u32 = 99_999;

/// Pure read-only zero-allocation snapshot of live score/judge counters used by
/// the optional binary FFI step fast-path (`chuni_session_step_bin`).
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct SessionScoreSnapshot {
    pub score: u32,
    pub max_possible_score: u32,
    pub total_notes: u32,
    pub judged_count: u32,
    pub combo: u32,
    pub max_combo: u32,
    pub justice_critical: u32,
    pub justice_heaven: u32,
    pub justice: u32,
    pub attack: u32,
    pub miss: u32,
    pub heaven_combo: u32,
    pub max_heaven_combo: u32,
    pub fast_count: u32,
    pub late_count: u32,
    pub gauge_value: f64,
    pub is_cleared: bool,
    pub is_full_combo: bool,
    pub is_all_justice: bool,
    pub is_all_justice_critical: bool,
    pub cat0_judge_detail: [u32; 7],
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum GaugeMode {
    Normal,
    Guard,
    Hard,
    Absolute,
}

impl GaugeMode {
    fn parse(raw: &str) -> Self {
        match raw.trim().to_ascii_lowercase().as_str() {
            "guard" | "easy" | "recovery" => Self::Guard,
            "hard" | "danger" | "limit" => Self::Hard,
            "absolute" | "catastrophy" | "catastrophe" | "sudden_death" => Self::Absolute,
            _ => Self::Normal,
        }
    }

    fn initial_value(self) -> f64 {
        match self {
            Self::Normal | Self::Guard => 0.0,
            Self::Hard | Self::Absolute => 100.0,
        }
    }
}

/// Authentic 5-tier score, combo, gauge, and 5×5×3 `ScoreCategory × JudgeTier × FastLateDir` tracker.
#[derive(Debug, Clone)]
pub(crate) struct ScoreCalc {
    total_notes: u32,
    judged_count: u32,
    /// `matrix[cat 0..5][tier 0..5][dir 0..3]` mirroring `ScoreCalc + 0x5c + cat * 0x94 + tier * 0x0c + dir * 4`.
    matrix: [[[u32; 3]; 5]; 5],
    tier_counts: [u32; 5],
    combo: u32,
    max_combo: u32,
    heaven_combo: u32,
    max_heaven_combo: u32,
    gauge_mode: GaugeMode,
    gauge_value: f64,
    hard_failed: bool,
}

impl ScoreCalc {
    pub(crate) fn new(total_notes: u32, skill_gauge_mode: &str) -> Self {
        let gauge_mode = GaugeMode::parse(skill_gauge_mode);
        Self {
            total_notes,
            judged_count: 0,
            matrix: [[[0; 3]; 5]; 5],
            tier_counts: [0; 5],
            combo: 0,
            max_combo: 0,
            heaven_combo: 0,
            max_heaven_combo: 0,
            gauge_mode,
            gauge_value: gauge_mode.initial_value(),
            hard_failed: false,
        }
    }

    /// Commit one `RawJudgeOutcome` and return the HUD `JudgeEvent`.
    ///
    /// - Non-scoring audio-only events (`counts_for_score == false`, e.g., Flick Stage 1 `sfx_stage == 1`)
    ///   pass through without modifying counts, score, combo, or gauge.
    /// - `JHV` (`JudgeTier::JusticeHeaven`) always forces `is_fast = false, is_late = false`.
    /// - HUD `JudgeEvent` does NOT filter by `ScoreCategory` (Flick/Air `JUS`/`ATK` show F/L on HUD),
    ///   while [`cat0_fast_total`], [`cat0_late_total`], and [`cat0_judge_detail`] strictly count `Cat 0` only.
    pub(crate) fn commit(&mut self, outcome: RawJudgeOutcome) -> JudgeEvent {
        let (grade, is_heaven) = outcome.tier.to_grade_and_heaven();
        let eff_dir = if is_heaven {
            FastLateDir::None
        } else {
            outcome.fl_dir
        };
        let hud_fast = outcome.counts_for_score
            && !is_heaven
            && grade != JudgeGrade::Miss
            && eff_dir == FastLateDir::Fast;
        let hud_late = outcome.counts_for_score
            && !is_heaven
            && grade != JudgeGrade::Miss
            && eff_dir == FastLateDir::Late;

        if outcome.counts_for_score {
            let cat = (outcome.score_category as usize).min(4);
            let tier = (outcome.tier as usize).min(4);
            let dir = (eff_dir as usize).min(2);
            self.matrix[cat][tier][dir] = self.matrix[cat][tier][dir].saturating_add(1);
            self.tier_counts[tier] = self.tier_counts[tier].saturating_add(1);
            self.judged_count = self.judged_count.saturating_add(1);

            if outcome.tier == JudgeTier::Miss {
                self.combo = 0;
                self.heaven_combo = 0;
            } else {
                self.combo = (self.combo + 1).min(MAX_COMBO_CAP);
                if self.combo > self.max_combo {
                    self.max_combo = self.combo;
                }
                if outcome.tier == JudgeTier::JusticeHeaven {
                    self.heaven_combo = (self.heaven_combo + 1).min(MAX_COMBO_CAP);
                    if self.heaven_combo > self.max_heaven_combo {
                        self.max_heaven_combo = self.heaven_combo;
                    }
                } else {
                    self.heaven_combo = 0;
                }
            }
            self.apply_gauge(grade);
        }

        JudgeEvent {
            note_id: outcome.note_id,
            kind: outcome.kind,
            grade,
            delta_ms: outcome.delta_ms,
            is_fast: hud_fast,
            is_late: hud_late,
            lane: outcome.lane,
            width: outcome.width,
            is_heaven,
            score_category: outcome.score_category as u8,
            sfx_stage: outcome.sfx_stage,
            tick_seq: outcome.tick_seq,
        }
    }

    /// Exact 64-bit unsigned integer floor 1,010,000 formula (`0x00bb2d40`).
    #[inline]
    pub(crate) fn live_score(&self) -> u32 {
        if self.total_notes == 0 {
            return 0;
        }
        let jcr_total = (self.tier_counts[JudgeTier::JusticeCritical as usize] as u128)
            + (self.tier_counts[JudgeTier::JusticeHeaven as usize] as u128);
        let jus = self.tier_counts[JudgeTier::Justice as usize] as u128;
        let atk = self.tier_counts[JudgeTier::Attack as usize] as u128;
        let weighted = jcr_total * 101 + jus * 100 + atk * 50;
        let scaled = (weighted * 10_000) / (self.total_notes as u128);
        (scaled as u32).min(1_010_000)
    }

    /// Deduction-mode remaining maximum possible score (`ceil` deduction, `1_010_000 - deduction == live_score` at end).
    #[inline]
    pub(crate) fn max_possible_score(&self) -> u32 {
        if self.total_notes == 0 {
            return 1_010_000;
        }
        let lost_weight = (self.tier_counts[JudgeTier::Justice as usize] as u128)
            + (self.tier_counts[JudgeTier::Attack as usize] as u128) * 51
            + (self.tier_counts[JudgeTier::Miss as usize] as u128) * 101;
        let total = self.total_notes as u128;
        let num = lost_weight * 10_000;
        let deduction = (num + total - 1) / total; // exact integer ceil
        1_010_000u32.saturating_sub(deduction as u32)
    }

    #[inline]
    pub(crate) fn total_notes(&self) -> u32 {
        self.total_notes
    }

    #[inline]
    pub(crate) fn judged_count(&self) -> u32 {
        self.judged_count
    }

    #[inline]
    pub(crate) fn combo(&self) -> u32 {
        self.combo
    }

    #[inline]
    pub(crate) fn max_combo(&self) -> u32 {
        self.max_combo
    }

    #[inline]
    pub(crate) fn heaven_combo(&self) -> u32 {
        self.heaven_combo
    }

    #[inline]
    pub(crate) fn max_heaven_combo(&self) -> u32 {
        self.max_heaven_combo
    }

    #[inline]
    pub(crate) fn gauge_value(&self) -> f64 {
        self.gauge_value
    }

    #[inline]
    pub(crate) fn is_cleared(&self) -> bool {
        match self.gauge_mode {
            GaugeMode::Normal | GaugeMode::Guard => self.gauge_value >= 70.0,
            GaugeMode::Hard | GaugeMode::Absolute => !self.hard_failed && self.gauge_value > 0.0,
        }
    }

    /// Result-screen FAST count (`0x00bb1ac0`, `cat_mask = 0x01`): strictly `Cat 0` `{ATK, JUS, outer-JCR}`.
    #[inline]
    pub(crate) fn cat0_fast_total(&self) -> u32 {
        let m = &self.matrix[0];
        let d = FastLateDir::Fast as usize;
        m[JudgeTier::Attack as usize][d]
            + m[JudgeTier::Justice as usize][d]
            + m[JudgeTier::JusticeCritical as usize][d]
    }

    /// Result-screen LATE count (`0x00bb2520`, `cat_mask = 0x01`): strictly `Cat 0` `{ATK, JUS, outer-JCR}`.
    #[inline]
    pub(crate) fn cat0_late_total(&self) -> u32 {
        let m = &self.matrix[0];
        let d = FastLateDir::Late as usize;
        m[JudgeTier::Attack as usize][d]
            + m[JudgeTier::Justice as usize][d]
            + m[JudgeTier::JusticeCritical as usize][d]
    }

    /// Authentic 7-bar distribution (`0x00bb1ad0`, `ScoreCalc + 0x5c`) strictly for `Cat 0`:
    /// `[fast_atk, fast_jus, fast_jcr, jhv, late_jcr, late_jus, late_atk]`.
    #[inline]
    pub(crate) fn cat0_judge_detail(&self) -> [u32; 7] {
        let m = &self.matrix[0];
        let f = FastLateDir::Fast as usize;
        let l = FastLateDir::Late as usize;
        let jhv = m[JudgeTier::JusticeHeaven as usize][0]
            + m[JudgeTier::JusticeHeaven as usize][1]
            + m[JudgeTier::JusticeHeaven as usize][2];
        [
            m[JudgeTier::Attack as usize][f],
            m[JudgeTier::Justice as usize][f],
            m[JudgeTier::JusticeCritical as usize][f],
            jhv,
            m[JudgeTier::JusticeCritical as usize][l],
            m[JudgeTier::Justice as usize][l],
            m[JudgeTier::Attack as usize][l],
        ]
    }

    /// Pure read-only zero-allocation snapshot of all live score/judge counters.
    #[inline]
    pub(crate) fn score_snapshot(&self) -> SessionScoreSnapshot {
        let miss = self.tier_counts[JudgeTier::Miss as usize];
        let attack = self.tier_counts[JudgeTier::Attack as usize];
        let justice = self.tier_counts[JudgeTier::Justice as usize];
        let jcr_outer = self.tier_counts[JudgeTier::JusticeCritical as usize];
        let jhv = self.tier_counts[JudgeTier::JusticeHeaven as usize];
        let all_judged = self.total_notes > 0 && self.judged_count >= self.total_notes;
        let is_full_combo = all_judged && miss == 0;
        let is_all_justice = is_full_combo && attack == 0;
        let is_all_justice_critical = is_all_justice && justice == 0;

        SessionScoreSnapshot {
            score: self.live_score(),
            max_possible_score: self.max_possible_score(),
            total_notes: self.total_notes,
            judged_count: self.judged_count,
            combo: self.combo,
            max_combo: self.max_combo,
            justice_critical: jcr_outer + jhv,
            justice_heaven: jhv,
            justice,
            attack,
            miss,
            heaven_combo: self.heaven_combo,
            max_heaven_combo: self.max_heaven_combo,
            fast_count: self.cat0_fast_total(),
            late_count: self.cat0_late_total(),
            gauge_value: self.gauge_value,
            is_cleared: self.is_cleared(),
            is_full_combo,
            is_all_justice,
            is_all_justice_critical,
            cat0_judge_detail: self.cat0_judge_detail(),
        }
    }

    /// Materialize the final `SessionResult` with strict `all_judged` gating on `FC`/`AJ`/`AJC`.
    pub(crate) fn to_session_result(&self, chart_meta: &ChartMeta) -> SessionResult {
        let score = self.live_score();
        let miss = self.tier_counts[JudgeTier::Miss as usize];
        let attack = self.tier_counts[JudgeTier::Attack as usize];
        let justice = self.tier_counts[JudgeTier::Justice as usize];
        let jcr_outer = self.tier_counts[JudgeTier::JusticeCritical as usize];
        let jhv = self.tier_counts[JudgeTier::JusticeHeaven as usize];
        let all_judged = self.total_notes > 0 && self.judged_count >= self.total_notes;
        let is_full_combo = all_judged && miss == 0;
        let is_all_justice = is_full_combo && attack == 0;
        let is_all_justice_critical = is_all_justice && justice == 0;

        SessionResult {
            music_id: chart_meta.music_id,
            diff_idx: chart_meta.diff_idx,
            constant: chart_meta.constant,
            score,
            max_combo: self.max_combo,
            total_notes: self.total_notes,
            justice_critical: jcr_outer + jhv,
            justice,
            attack,
            miss,
            fast_count: self.cat0_fast_total(),
            late_count: self.cat0_late_total(),
            gauge_value: self.gauge_value,
            is_cleared: self.is_cleared(),
            is_full_combo,
            is_all_justice,
            rank: calc_rank(score).to_string(),
            single_rating: calc_single_rating(chart_meta.constant, score),
            justice_heaven: jhv,
            heaven_combo: self.max_heaven_combo,
            is_all_justice_critical,
            cat0_judge_detail: self.cat0_judge_detail(),
        }
    }

    fn apply_gauge(&mut self, grade: JudgeGrade) {
        let n = self.total_notes.max(1) as f64;
        let base_gain = 120.0 / n;
        match self.gauge_mode {
            GaugeMode::Normal => {
                let delta = match grade {
                    JudgeGrade::JusticeCritical => base_gain * 1.1,
                    JudgeGrade::Justice => base_gain,
                    JudgeGrade::Attack => base_gain * 0.25,
                    JudgeGrade::Miss => -(base_gain * 2.0).max(2.0),
                };
                self.gauge_value = (self.gauge_value + delta).clamp(0.0, 100.0);
            }
            GaugeMode::Guard => {
                let delta = match grade {
                    JudgeGrade::JusticeCritical => base_gain * 1.35,
                    JudgeGrade::Justice => base_gain * 1.2,
                    JudgeGrade::Attack => base_gain * 0.5,
                    JudgeGrade::Miss => -(base_gain * 0.75).max(0.75),
                };
                self.gauge_value = (self.gauge_value + delta).clamp(0.0, 100.0);
            }
            GaugeMode::Hard => {
                if self.hard_failed {
                    return;
                }
                let delta = match grade {
                    JudgeGrade::JusticeCritical => base_gain * 0.35,
                    JudgeGrade::Justice => base_gain * 0.25,
                    JudgeGrade::Attack => -4.0,
                    JudgeGrade::Miss => -10.0,
                };
                self.gauge_value = (self.gauge_value + delta).clamp(0.0, 100.0);
                if self.gauge_value <= 0.0 {
                    self.hard_failed = true;
                    self.gauge_value = 0.0;
                }
            }
            GaugeMode::Absolute => {
                if self.hard_failed {
                    return;
                }
                match grade {
                    JudgeGrade::JusticeCritical | JudgeGrade::Justice => {}
                    JudgeGrade::Attack => {
                        self.gauge_value = (self.gauge_value - 25.0).max(0.0);
                    }
                    JudgeGrade::Miss => {
                        self.gauge_value = 0.0;
                    }
                }
                if self.gauge_value <= 0.0 {
                    self.hard_failed = true;
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ScoreCategory;
    use chuni_types::NoteKind;

    #[test]
    fn dual_aperture_fast_late_and_ajc_combo_cap() {
        let mut sc = ScoreCalc::new(5, "normal");
        let meta = ChartMeta {
            music_id: 1,
            diff_idx: 3,
            constant: 14.5,
            ..ChartMeta::default()
        };

        // 1. Cat 0 Tap JHV -> HUD no FL, result no FL, cat0_judge_detail[3] += 1
        let e1 = sc.commit(RawJudgeOutcome {
            note_id: 1,
            kind: NoteKind::Tap,
            tier: JudgeTier::JusticeHeaven,
            fl_dir: FastLateDir::Late, // must be forced None for JHV!
            delta_ms: 5.0,
            lane: 0,
            width: 4,
            score_category: ScoreCategory::Tap,
            sfx_stage: 0,
            tick_seq: 0,
            counts_for_score: true,
        });
        assert!(e1.is_heaven && !e1.is_fast && !e1.is_late);

        // 2. Cat 0 Tap outer-JCR FAST -> HUD is_fast=true, result fast_count += 1, detail[2] += 1
        let e2 = sc.commit(RawJudgeOutcome {
            note_id: 2,
            kind: NoteKind::Tap,
            tier: JudgeTier::JusticeCritical,
            fl_dir: FastLateDir::Fast,
            delta_ms: -20.0,
            lane: 0,
            width: 4,
            score_category: ScoreCategory::Tap,
            sfx_stage: 0,
            tick_seq: 0,
            counts_for_score: true,
        });
        assert!(!e2.is_heaven && e2.is_fast && !e2.is_late);

        // 3. Cat 4 Flick LATE JUSTICE -> HUD is_late=true, result late_count MUST STAY 0!
        let e3 = sc.commit(RawJudgeOutcome {
            note_id: 3,
            kind: NoteKind::Flick,
            tier: JudgeTier::Justice,
            fl_dir: FastLateDir::Late,
            delta_ms: 0.1, // zero ±1.0ms deadband!
            lane: 4,
            width: 4,
            score_category: ScoreCategory::Flick,
            sfx_stage: 2,
            tick_seq: 1,
            counts_for_score: true,
        });
        assert!(e3.is_late && !e3.is_fast);

        // 4. Cat 3 AirUp FAST ATTACK -> HUD is_fast=true, result fast_count MUST NOT increment!
        let e4 = sc.commit(RawJudgeOutcome {
            note_id: 4,
            kind: NoteKind::AirUp,
            tier: JudgeTier::Attack,
            fl_dir: FastLateDir::Fast,
            delta_ms: -120.0,
            lane: 0,
            width: 16,
            score_category: ScoreCategory::Air,
            sfx_stage: 0,
            tick_seq: 0,
            counts_for_score: true,
        });
        assert!(e4.is_fast && !e4.is_late);

        // 5. Cat 0 HoldHead LATE JUS -> HUD is_late=true, result late_count += 1, detail[5] += 1
        let e5 = sc.commit(RawJudgeOutcome {
            note_id: 5,
            kind: NoteKind::Hold,
            tier: JudgeTier::Justice,
            fl_dir: FastLateDir::Late,
            delta_ms: 45.0,
            lane: 8,
            width: 4,
            score_category: ScoreCategory::Tap,
            sfx_stage: 0,
            tick_seq: 0,
            counts_for_score: true,
        });
        assert!(e5.is_late);

        let res = sc.to_session_result(&meta);
        assert_eq!(res.fast_count, 1, "only Cat 0 counts in result fast_count");
        assert_eq!(res.late_count, 1, "Flick and Air MUST be excluded from result late_count");
        assert_eq!(res.cat0_judge_detail, [0, 0, 1, 1, 0, 1, 0]);
        assert_eq!(res.justice_heaven, 1);
        assert_eq!(res.justice_critical, 2);
        assert!(res.is_full_combo);
        assert!(!res.is_all_justice);
        assert!(!res.is_all_justice_critical);
    }
}
