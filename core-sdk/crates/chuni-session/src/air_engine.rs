#![allow(dead_code)]
//! Air sensor & Air note engine: 6-beam IR `AirInputState` (`DIS_LOG/DIS_LIMIT`, `handHeight 65..215`,
//! `|delta| <= 50`, `LOG` sliding window `sumAbs >= 25`, `block_auto_disable`), `JudgeAirChecker`
//! (`0x00c3be50` deferred best latch), `AirNoteState`, `AirHoldSlideState`, `AirLadderState`.
//!
//! Wave 0 frozen cross-module contract. Wave 1 owner: `rust-sustain-air`.

use crate::keep_slide::KeepChecker;
use crate::{
    FastLateDir, JudgeTier, RawJudgeOutcome, ScoreCategory, SubstepInputCtx, FRAME_60_TO_MS,
    MS_TO_FRAME_60,
};
use chuni_types::{NativeJudgeTiming, NoteEvent, NoteKind, ProgJudgeTick};
use std::collections::HashMap;

/// Authentic `chusanApp.exe` 12-state `JudgeDetail` priority LUT (`0x01c1e550`):
/// `JHV(6)=11 > FAST_JCR(5)=10 > LATE_JCR(7)=9 > FAST_JUS(4)=8 > LATE_JUS(8)=7 >
///  FAST_ATK(3)=6 > LATE_ATK(9)=5 > FAST_MIS(2)=4 > LATE_MIS(10)=3 > THROUGH_MIS(11)=2 >
///  WAITING(1)=1 > NONE(0)=0`.
const DETAIL_PRIO: [i32; 12] = [0, 1, 4, 6, 8, 10, 11, 9, 7, 5, 3, 2];

/// Maximum history length retained in `InputManager` (`0x00c52d9f`: cap 300/301 frames).
const AIR_HISTORY_CAP: usize = 301;

/// Authentic 6-beam IR `InputManager` air pipeline state (`0x00c51e10`, `0x00c52527..0x00c52da0`).
#[derive(Debug, Clone)]
pub(crate) struct AirInputState {
    pub is_120hz: bool,
    /// `DIS_LOG` scaled for cadence (`15` at 60Hz, `30` at 120Hz).
    pub dis_log: usize,
    /// `DIS_LIMIT` scaled for cadence (`14` at 60Hz, `raw * 2 + 1 = 29` at 120Hz).
    pub dis_limit: usize,
    /// Per-mode `LOG` frame counts (`[0..7]` scaled by `1` or `2`; `[7]` = `1 + is_120hz`).
    pub mode_logs: [usize; 8],
    pub raw_history: Vec<u8>,
    pub delta_history: Vec<i32>,
    pub disabled_mask6: u8,
    pub prev_block_auto_disable: bool,
    pub cur_block_auto_disable: bool,
    /// Mapped hand height in `[65, 215]` (`215` = above top beam -> breaks `AirHold` `75..=205`!).
    pub hand_height: i32,
    /// `[0..6]`: read-only non-consuming motion triggers (`sumAbs >= 25`); `[7]`: `75 <= hand_height <= 205`.
    pub air_trig: [bool; 8],
}

impl AirInputState {
    pub(crate) fn new(timing: &NativeJudgeTiming, is_120hz: bool) -> Self {
        let scale = if is_120hz { 2usize } else { 1usize };
        let dis_log = (timing.air.dis_log as usize).max(1) * scale;
        let dis_limit = if is_120hz {
            (timing.air.dis_limit as usize) * 2 + 1
        } else {
            timing.air.dis_limit as usize
        };
        let mut mode_logs = [6 * scale; 8];
        for i in 0..7 {
            mode_logs[i] = (timing.air_categories[i].log as usize).max(1) * scale;
        }
        mode_logs[7] = if is_120hz { 2 } else { 1 };
        Self {
            is_120hz,
            dis_log,
            dis_limit,
            mode_logs,
            raw_history: Vec::with_capacity(dis_log.max(32)),
            delta_history: Vec::with_capacity(32),
            disabled_mask6: 0,
            prev_block_auto_disable: false,
            cur_block_auto_disable: false,
            hand_height: 65,
            air_trig: [false; 8],
        }
    }

    /// Marks `block_auto_disable = true` for the current frame (`0x00c53420`).
    #[inline]
    pub(crate) fn set_block_auto_disable(&mut self) {
        self.cur_block_auto_disable = true;
    }
}

/// Authentic `JudgeAirChecker` (`0x00c3c6c0`, `0x00c3d080`, `0x00c3c510`, `0x00c3be50`).
#[derive(Debug, Clone, Copy)]
pub(crate) struct JudgeAirChecker {
    /// Category index `0..=7`: `0=KEEPUP, 1=KEEPDOWN, 2=TAPUP, 3=TAPDOWN, 4=FLICKUP, 5=FLICKDOWN, 6=ACTION, 7=LADDER`.
    pub air_cat: usize,
    /// `InputManager` trigger mode `0..=6` (`0x01914cdc`: `type 7 LADDER -> mode 6`).
    pub air_mode: usize,
    pub center_off: f64,
    pub fast_mis: f64,
    pub fast_atk: f64,
    pub fast_jus: f64,
    pub fast_jcr: f64,
    pub fast_jhv: f64,
    pub late_jhv: f64,
    pub late_jcr: f64,
    pub late_jus: f64,
    pub late_atk: f64,
    pub late_mis: f64,
    pub best_detail: u8,
    pub final_detail: u8,
    pub decided: bool,
}

impl JudgeAirChecker {
    /// Authentic parent-note to `air_cat` mapping (`0x00c3d080`):
    /// - `Hold`/`HeavenHold`/`Slide` -> `AIR.KEEPUP(0)` / `AIR.KEEPDOWN(1)` *(Slide is KEEP, NEVER FLICK!)*
    /// - `Tap`/`ExTap`/`Mine`/`None` -> `AIR.TAPUP(2)` / `AIR.TAPDOWN(3)`
    /// - `Flick` -> `AIR.FLICKUP(4)` / `AIR.FLICKDOWN(5)`
    #[inline]
    pub(crate) fn resolve_air_category(is_up: bool, parent_kind: Option<NoteKind>) -> usize {
        match (parent_kind, is_up) {
            (Some(NoteKind::Hold | NoteKind::Slide), true) => 0,
            (Some(NoteKind::Hold | NoteKind::Slide), false) => 1,
            (Some(NoteKind::Flick), true) => 4,
            (Some(NoteKind::Flick), false) => 5,
            (_, true) => 2,
            (_, false) => 3,
        }
    }

    pub(crate) fn init(air_cat: usize, timing: &NativeJudgeTiming, timing_b_frame: f64) -> Self {
        let cat = air_cat.min(7);
        let p = timing.air_category(cat);
        // `0x01914cdc`: `{0, 1, 2, 3, 4, 5, 6, 6}` — `AIR.LADDER (7)` uses `mode 6` motion detection!
        let air_mode = if cat == 7 { 6 } else { cat };
        let center_off = timing_b_frame + timing.air.offset + p.offset;
        Self {
            air_cat: cat,
            air_mode,
            center_off,
            fast_mis: p.fast_mis + center_off,
            fast_atk: p.fast_atk + center_off,
            fast_jus: p.fast_jus + center_off,
            fast_jcr: p.fast_jcr + center_off,
            fast_jhv: p.fast_jhv + center_off,
            late_jhv: p.late_jhv + center_off,
            late_jcr: p.late_jcr + center_off,
            late_jus: p.late_jus + center_off,
            late_atk: p.late_atk + center_off,
            late_mis: p.late_mis + center_off,
            best_detail: 0,
            final_detail: 0,
            decided: false,
        }
    }

    #[inline]
    fn detail_prio(detail: u8) -> i32 {
        DETAIL_PRIO[(detail as usize).min(11)]
    }

    /// Half-open `[fast, late)` window classifier (`TimingWindow::judge` `0x00c3c510`).
    #[inline]
    fn classify_window(&self, dt: f64) -> u8 {
        let is_fast = dt < self.center_off;
        if dt >= self.fast_jhv && dt < self.late_jhv {
            return 6; // JHV (fl = 0)
        }
        if dt >= self.fast_jcr && dt < self.late_jcr {
            return if is_fast { 5 } else { 7 }; // FAST/LATE_JCR
        }
        if dt >= self.fast_jus && dt < self.late_jus {
            return if is_fast { 4 } else { 8 }; // FAST/LATE_JUS
        }
        if dt >= self.fast_atk && dt < self.late_atk {
            return if is_fast { 3 } else { 9 }; // FAST/LATE_ATK
        }
        if dt >= self.fast_mis && dt < self.late_mis {
            return if is_fast { 2 } else { 10 }; // FAST/LATE_MIS
        }
        if dt < self.fast_mis { 0 } else { 11 }
    }

    /// Authentic deferred best-latch evaluator (`JudgeAirChecker::checkJudge` `0x00c3be50`, V-03).
    ///
    /// - Returns `0 (NONE)` before `fast_mis`.
    /// - Never commits early when `dt_frame < center_off`: returns `1 (WAITING)` so early waves
    ///   carried by the `LOG` sliding window naturally upgrade to `6 (JHV)` at `dt_frame >= center_off`.
    /// - Once `dt_frame >= center_off`:
    ///   - `best_detail == 6` commits `6 (JHV)` immediately.
    ///   - `dt_frame >= late_mis` unconditionally commits `11 (THROUGH_MIS)` (`0x00c3bee3`, V-03).
    ///   - `prio[best] > prio[raw]` commits `best` (deferred early grade).
    ///   - `triggered` commits `raw` immediately.
    ///   - Otherwise returns `1 (WAITING)`.
    pub(crate) fn check_judge(&mut self, dt_frame: f64, triggered: bool) -> u8 {
        if self.decided {
            return self.final_detail;
        }

        let raw = self.classify_window(dt_frame);
        let prev_best = self.best_detail;
        let mut chosen = raw;
        let mut can_commit = false;

        if Self::detail_prio(prev_best) > Self::detail_prio(raw) {
            chosen = prev_best;
            can_commit = true;
        } else if triggered {
            self.best_detail = raw;
            chosen = raw;
            can_commit = true;
        }

        if dt_frame < self.fast_mis {
            return 0;
        }
        if dt_frame < self.center_off {
            return 1;
        }
        if self.best_detail == 6 {
            self.final_detail = 6;
            self.decided = true;
            return 6;
        }
        if dt_frame >= self.late_mis {
            self.final_detail = 11;
            self.decided = true;
            return 11;
        }
        if can_commit {
            self.final_detail = chosen;
            self.decided = true;
            chosen
        } else {
            1
        }
    }

    #[inline]
    pub(crate) fn detail_to_tier_fl(detail: u8) -> (JudgeTier, FastLateDir) {
        match detail {
            6 => (JudgeTier::JusticeHeaven, FastLateDir::None),
            5 => (JudgeTier::JusticeCritical, FastLateDir::Fast),
            7 => (JudgeTier::JusticeCritical, FastLateDir::Late),
            4 => (JudgeTier::Justice, FastLateDir::Fast),
            8 => (JudgeTier::Justice, FastLateDir::Late),
            3 => (JudgeTier::Attack, FastLateDir::Fast),
            9 => (JudgeTier::Attack, FastLateDir::Late),
            2 => (JudgeTier::Miss, FastLateDir::Fast),
            10 | 11 => (JudgeTier::Miss, FastLateDir::Late),
            _ => (JudgeTier::Miss, FastLateDir::None),
        }
    }
}

/// Standalone `AirNote` (`AIR`/`AUR`/`AUL`/`ADW`/`ADR`/`ADL`) state.
#[derive(Debug, Clone)]
pub(crate) struct AirNoteState {
    pub note_id: u32,
    pub note_kind: NoteKind,
    pub target_frame: f64,
    pub lane: i32,
    pub width: i32,
    pub checker: JudgeAirChecker,
    pub finished: bool,
}

/// Individual `AirAction` entry (`AHD`/`ASD` generated or standalone `AAC`), using `air_cat = 6 -> mode 6`.
#[derive(Debug, Clone)]
pub(crate) struct AirActionEntry {
    pub note_id: u32,
    pub target_frame: f64,
    pub lane: i32,
    pub width: i32,
    pub checker: JudgeAirChecker,
    pub tick_seq: u32,
    pub finished: bool,
}

/// Unified `AirHoldNote` (`AHD`/`AHX`) & `AirSlideNote` (`ASD`/`ASC`) state.
#[derive(Debug, Clone)]
pub(crate) struct AirHoldSlideState {
    pub note_id: u32,
    pub is_air_slide: bool,
    pub has_end_action: bool,
    pub start_frame: f64,
    pub end_frame: f64,
    pub lane: i32,
    pub width: i32,
    pub head_checker: JudgeAirChecker,
    pub head_finished: bool,
    pub keep_checker: KeepChecker,
    /// `armed` anti-idle-block latch (`armed |= !in_zone; if mode6 { armed = true }; keeping = armed && in_zone`).
    pub armed: bool,
    pub prog_ticks: Vec<ProgJudgeTick>,
    pub next_tick_idx: usize,
    pub actions: Vec<AirActionEntry>,
    pub is_lit: bool,
    pub is_completed: bool,
}

/// Per-tick state inside an `AirLadderNote` (`ALD`, `air_cat = 7 -> mode 6` motion detection).
#[derive(Debug, Clone)]
pub(crate) struct AirLadderTickState {
    pub target_frame: f64,
    pub tick_seq: u32,
    pub checker: JudgeAirChecker,
    pub finished: bool,
}

/// `AirLadderNote` (`ALD` / playable `AirCrush`; `ASO` `is_air_solid == true` has 0 ticks).
#[derive(Debug, Clone)]
pub(crate) struct AirLadderState {
    pub note_id: u32,
    pub lane: i32,
    pub width: i32,
    pub ticks: Vec<AirLadderTickState>,
    pub finished: bool,
}

/// Collection of all air-family note states owned by a session and stepped by [`step_air_notes`].
#[derive(Debug, Clone, Default)]
pub(crate) struct AirNoteBank {
    pub air_notes: Vec<AirNoteState>,
    pub air_holds: Vec<AirHoldSlideState>,
    pub standalone_actions: Vec<AirActionEntry>,
    pub air_ladders: Vec<AirLadderState>,
}

impl AirNoteBank {
    /// Build all air note states from `CompiledChart::notes` and return `(bank, total_air_judge_units)`.
    ///
    /// - `AirNote` (`AIR`/`AUR`/`AUL`/`ADW`/`ADR`/`ADL`): 1 unit, parent-resolved to `AIR.KEEP*`/`TAP*`/`FLICK*`.
    /// - `AirHold` / `AirSlide` (`AHD`/`AHX`/`ASD`/`ASC`): 1 Head unit + judged `prog_judge_ticks`;
    ///   retains all `is_judge == false` control ticks for `KeepChecker::reset_max_release()`.
    /// - `AirAction` (`AHD`/`ASD` segment endpoints or standalone `AAC`): 1 unit each;
    ///   actions with `parent_id == Some(air_hold_id)` are grouped onto the owning `AirHoldSlideState.actions`
    ///   in chronological order for authentic sequential queue evaluation without double-counting `has_end_action`.
    /// - `AirCrush`: `is_air_solid == true` (`ASO`) and `density == 0` decorative `ALD` yield 0 units;
    ///   playable `ALD` allocates 1 independent `JudgeAirChecker(7 -> mode 6)` per tick.
    pub(crate) fn from_chart(
        notes: &[NoteEvent],
        timing: &NativeJudgeTiming,
        timing_b_frame: f64,
    ) -> (Self, u32) {
        let mut bank = Self::default();
        let mut total_units = 0u32;

        // Index note_id -> NoteKind for fallback parent resolution when `air_parent_kind` is None.
        let id_to_kind: HashMap<u32, NoteKind> = notes.iter().map(|n| (n.id, n.kind)).collect();
        let mut air_hold_index_by_id: HashMap<u32, usize> = HashMap::new();

        // Pass 1: AirNotes, AirHolds/AirSlides, AirLadders (skip AirSolid).
        for n in notes {
            let resolved_parent = n
                .air_parent_kind
                .or_else(|| n.parent_id.and_then(|pid| id_to_kind.get(&pid).copied()));

            match n.kind {
                NoteKind::AirUp
                | NoteKind::AirDown
                | NoteKind::AirUpLeft
                | NoteKind::AirUpRight
                | NoteKind::AirDownLeft
                | NoteKind::AirDownRight => {
                    let is_up = matches!(
                        n.kind,
                        NoteKind::AirUp | NoteKind::AirUpLeft | NoteKind::AirUpRight
                    );
                    let cat = JudgeAirChecker::resolve_air_category(is_up, resolved_parent);
                    bank.air_notes.push(AirNoteState {
                        note_id: n.id,
                        note_kind: n.kind,
                        target_frame: n.time_ms * MS_TO_FRAME_60,
                        lane: n.lane,
                        width: n.width.max(1),
                        checker: JudgeAirChecker::init(cat, timing, timing_b_frame),
                        finished: false,
                    });
                    total_units += 1;
                }
                NoteKind::AirHold => {
                    let cat = JudgeAirChecker::resolve_air_category(true, resolved_parent);
                    let head_checker = JudgeAirChecker::init(cat, timing, timing_b_frame);
                    let start_frame = n.time_ms * MS_TO_FRAME_60;
                    let end_frame = n.end_time_ms.max(n.time_ms) * MS_TO_FRAME_60;
                    let keep_checker = KeepChecker::init_air(
                        &timing.air_hold,
                        head_checker.fast_mis,
                        (end_frame - start_frame).max(0.0),
                    );
                    let prog_ticks = if !n.prog_judge_ticks.is_empty() {
                        n.prog_judge_ticks.clone()
                    } else {
                        n.judge_ticks_ms
                            .iter()
                            .copied()
                            .filter(|&ms| ms > n.time_ms + 0.5)
                            .map(|ms| ProgJudgeTick {
                                abs_tick: 0,
                                time_ms: ms,
                                kind: 5,
                                is_judge: true,
                            })
                            .collect()
                    };
                    let body_judge_cnt = prog_ticks.iter().filter(|t| t.is_judge).count() as u32;
                    total_units += 1 + body_judge_cnt;

                    let idx = bank.air_holds.len();
                    air_hold_index_by_id.insert(n.id, idx);
                    bank.air_holds.push(AirHoldSlideState {
                        note_id: n.id,
                        is_air_slide: n.is_air_slide,
                        has_end_action: n.has_end_action,
                        start_frame,
                        end_frame,
                        lane: n.lane,
                        width: n.width.max(1),
                        head_checker,
                        head_finished: false,
                        keep_checker,
                        armed: false,
                        prog_ticks,
                        next_tick_idx: 0,
                        actions: Vec::new(),
                        is_lit: false,
                        is_completed: false,
                    });
                }
                NoteKind::AirCrush if !n.is_air_solid => {
                    let tick_times: Vec<f64> = if !n.prog_judge_ticks.is_empty() {
                        n.prog_judge_ticks
                            .iter()
                            .filter(|t| t.is_judge)
                            .map(|t| t.time_ms)
                            .collect()
                    } else {
                        n.judge_ticks_ms.clone()
                    };
                    if !tick_times.is_empty() {
                        let ticks: Vec<AirLadderTickState> = tick_times
                            .into_iter()
                            .enumerate()
                            .map(|(idx, ms)| AirLadderTickState {
                                target_frame: ms * MS_TO_FRAME_60,
                                tick_seq: idx as u32,
                                checker: JudgeAirChecker::init(7, timing, timing_b_frame),
                                finished: false,
                            })
                            .collect();
                        total_units += ticks.len() as u32;
                        bank.air_ladders.push(AirLadderState {
                            note_id: n.id,
                            lane: n.lane,
                            width: n.width.max(1),
                            ticks,
                            finished: false,
                        });
                    }
                }
                _ => {}
            }
        }

        // Pass 2: Attach `NoteKind::AirAction` notes to owning `AirHoldSlideState` (if `parent_id` matches)
        // or place in `standalone_actions`.
        for n in notes {
            if n.kind != NoteKind::AirAction {
                continue;
            }
            let entry = AirActionEntry {
                note_id: n.id,
                target_frame: n.time_ms * MS_TO_FRAME_60,
                lane: n.lane,
                width: n.width.max(1),
                checker: JudgeAirChecker::init(6, timing, timing_b_frame),
                tick_seq: 0,
                finished: false,
            };
            if let Some(&ah_idx) = n.parent_id.and_then(|pid| air_hold_index_by_id.get(&pid)) {
                bank.air_holds[ah_idx].actions.push(entry);
            } else {
                bank.standalone_actions.push(entry);
            }
            total_units += 1;
        }

        for ah in &mut bank.air_holds {
            ah.actions.sort_by(|a, b| {
                a.target_frame
                    .total_cmp(&b.target_frame)
                    .then_with(|| a.note_id.cmp(&b.note_id))
            });
        }

        (bank, total_units)
    }
}

/// Summary output returned by [`step_air_notes`] to `session.rs`.
#[derive(Debug, Clone, Default)]
pub(crate) struct AirStepResult {
    pub lit_sustain_note_ids: Vec<u32>,
    pub completed_note_ids: Vec<u32>,
    pub block_auto_disable: bool,
}

/// Map 6-bit valid IR beam mask (`bit 0..5` bottom-to-top) to exact `hand_height` in `[65, 215]`
/// (`InputManager::update` `0x00c5280a..0x00c52a01`).
#[inline]
fn map_valid_beams_to_height(valid_mask6: u8, prev_height: i32) -> i32 {
    match valid_mask6 & 0x3F {
        0b00_0000 => {
            if prev_height >= 140 {
                215
            } else {
                65
            }
        }
        0b00_0001 => 75,
        0b00_0011 => 95,
        0b11_0000 => 185,
        0b10_0000 => 205,
        mask => {
            let mut sum_idx = 0u32;
            let mut popcnt = 0u32;
            for i in 0..6u32 {
                if ((mask >> i) & 1) != 0 {
                    sum_idx += i;
                    popcnt += 1;
                }
            }
            if popcnt > 0 {
                (((sum_idx as f32) / (popcnt as f32)) * 20.0f32).floor() as i32 + 90
            } else {
                140
            }
        }
    }
}

/// Step the 6-beam IR `AirInputState` for one substep and return `(air_trig[8], hand_height)`
/// (`0x00c52527..0x00c52da0`).
///
/// - Stuck-beam auto-disable uses cadence-scaled `dis_log` (`15`/`30`) and `dis_limit` (`14`/`29`).
///   Per V-04 (`0x00c526d2..0x00c52757`), `prev_block_auto_disable` ONLY prevents newly setting
///   `bts`; unblocking (`btr`) when `count[i] < dis_limit` ALWAYS executes unconditionally.
/// - `hand_height` follows exact `65..215` mapping (rising above top beam yields `215 > 205` and
///   breaks `AirHold`).
/// - Single-step spike clamping zeroes `|delta| > 50` on the real 6-beam IR path.
/// - `air_trig[7]` (`KEEP`) is `height_down <= h <= height_up` (`75..=205`).
/// - `air_trig[0..7]` integrate `sum_abs / sum_up / sum_down` over `mode_logs[m]` substeps (`6`/`12`,
///   always 100ms), direction-agnostic (`sum_abs >= 25`), strictly read-only, non-consuming, zero cooldown.
/// - Supports fallback `air_motion != 0` input for touch/legacy callers while prioritizing the authentic
///   6-beam bitmap pipeline whenever `air_motion == 0`.
pub(crate) fn step_air_input(
    air_input: &mut AirInputState,
    raw_air_mask6: u8,
    air_motion: i8,
    timing: &NativeJudgeTiming,
) -> ([bool; 8], i32) {
    // Rotate active-air auto-disable block flag from previous substep.
    air_input.prev_block_auto_disable = air_input.cur_block_auto_disable;
    air_input.cur_block_auto_disable = false;

    let raw6 = raw_air_mask6 & 0x3F;
    air_input.raw_history.push(raw6);
    let max_raw_hist = air_input.dis_log.max(AIR_HISTORY_CAP);
    if air_input.raw_history.len() > max_raw_hist {
        let excess = air_input.raw_history.len() - max_raw_hist;
        air_input.raw_history.drain(0..excess);
    }

    // 1. Stuck-beam auto-disable (`DIS_LOG` / `DIS_LIMIT`, V-04).
    let window = air_input.raw_history.len().min(air_input.dis_log.max(1));
    let mut count = [0usize; 6];
    let raw_start = air_input.raw_history.len() - window;
    for &sample in &air_input.raw_history[raw_start..] {
        for (i, c) in count.iter_mut().enumerate() {
            if ((sample >> i) & 1) != 0 {
                *c += 1;
            }
        }
    }

    let mut cur_disabled = air_input.disabled_mask6;
    let mut valid_mask6 = 0u8;
    for (i, &cnt) in count.iter().enumerate() {
        let bit = 1u8 << i;
        if !air_input.prev_block_auto_disable && cnt >= air_input.dis_limit {
            cur_disabled |= bit;
        }
        // Unconditional recovery (`btr`), even during active air windows!
        if cnt < air_input.dis_limit {
            cur_disabled &= !bit;
        }
        if (raw6 & bit) != 0 && (cur_disabled & bit) == 0 {
            valid_mask6 |= bit;
        }
    }
    air_input.disabled_mask6 = cur_disabled;

    // 2. Exact 6-beam -> `hand_height` (`65..215`) & `|delta| > 50` spike clamping.
    let prev_height = air_input.hand_height;
    let hand_height = map_valid_beams_to_height(valid_mask6, prev_height);
    let mut delta = hand_height - prev_height;
    if delta > 50 || delta < -50 {
        delta = 0;
    }

    // Fallback compatibility for synthetic `air_motion != 0` hints (prioritizes authentic 6-beam delta
    // when `air_motion == 0` or when 6-beam movement already meets `HEIGHT_ABS`).
    if air_motion != 0 {
        let fallback_mag = timing
            .air_categories
            .iter()
            .take(7)
            .map(|c| c.height_abs)
            .max()
            .unwrap_or(25)
            .clamp(1, 50);
        if delta.abs() < fallback_mag {
            delta = (air_motion.signum() as i32) * fallback_mag;
        }
    }

    air_input.hand_height = hand_height;
    air_input.delta_history.push(delta);
    if air_input.delta_history.len() > AIR_HISTORY_CAP {
        let excess = air_input.delta_history.len() - AIR_HISTORY_CAP;
        air_input.delta_history.drain(0..excess);
    }

    // 3. `air_trig[7]` (`AIRHOLD KEEP`): `75 <= hand_height <= 205` (`0x00c52a1e..0x00c52a39`).
    air_input.air_trig[7] = hand_height >= timing.air_hold.height_down
        && hand_height <= timing.air_hold.height_up;

    // 4. `air_trig[0..7]` (`UP`/`DOWN`/`ACTION`/`LADDER`): `LOG`-substep sliding motion sum.
    let hist_len = air_input.delta_history.len();
    for m in 0..7usize {
        let log_len = air_input.mode_logs[m].max(1);
        let n = hist_len.min(log_len);
        let start = hist_len - n;
        let mut sum_abs = 0i32;
        let mut sum_up = 0i32;
        let mut sum_down = 0i32;
        for &d in &air_input.delta_history[start..] {
            sum_abs += d.abs();
            if d > 0 {
                sum_up += d;
            } else if d < 0 {
                sum_down += -d;
            }
        }
        let cat = timing.air_category(m);
        air_input.air_trig[m] =
            sum_abs >= cat.height_abs || sum_up >= cat.height_up || sum_down >= cat.height_down;
    }

    (air_input.air_trig, air_input.hand_height)
}

/// Wrapper mirroring `NotesBase::judgeAirChecker` (`0x00c3ee60`):
/// - Marks `block_auto_disable` while inside `[fast_mis, late_mis)`.
/// - Handles authentic AutoPlay (`dt >= timing_b + OFFSET.AUTOPLAY`, committed as `JHV` once `dt >= center_off`).
/// - Feeds read-only `ctx.air_trig[checker.air_mode]` to `JudgeAirChecker::check_judge`.
fn eval_air_checker(
    checker: &mut JudgeAirChecker,
    cur_frame: f64,
    target_frame: f64,
    ctx: &SubstepInputCtx,
    timing: &NativeJudgeTiming,
    air_input: &mut AirInputState,
    block_auto_disable: &mut bool,
) -> Option<u8> {
    if checker.decided {
        return None;
    }
    let dt = cur_frame - target_frame;
    if dt < checker.fast_mis {
        return None;
    }
    if dt < checker.late_mis {
        *block_auto_disable = true;
        air_input.set_block_auto_disable();
    }

    if ctx.auto_play {
        let ap_threshold = ctx.timing_b_frame + timing.offset.autoplay;
        let ap_trig = dt >= ap_threshold;
        let detail = checker.check_judge(dt, ap_trig);
        if detail >= 2 || (dt >= checker.center_off && ap_trig) {
            checker.final_detail = 6;
            checker.decided = true;
            return Some(6);
        }
        return None;
    }

    let triggered = ctx.air_trig[checker.air_mode.min(7)];
    let detail = checker.check_judge(dt, triggered);
    if detail >= 2 {
        Some(detail)
    } else {
        None
    }
}

/// Step all air-family notes (`AirNote`, `AirHold`/`AirSlide`, `AirAction`, `AirLadder`) for one substep.
pub(crate) fn step_air_notes(
    bank: &mut AirNoteBank,
    air_input: &mut AirInputState,
    ctx: &SubstepInputCtx,
    timing: &NativeJudgeTiming,
    out_events: &mut Vec<RawJudgeOutcome>,
) -> AirStepResult {
    let mut res = AirStepResult::default();
    let mut block_auto_disable = false;

    // 1. Standalone `AirNote` (`AIR`/`AUR`/`AUL`/`ADW`/`ADR`/`ADL`).
    for an in &mut bank.air_notes {
        if an.finished {
            continue;
        }
        if let Some(detail) = eval_air_checker(
            &mut an.checker,
            ctx.cur_frame,
            an.target_frame,
            ctx,
            timing,
            air_input,
            &mut block_auto_disable,
        ) {
            let (tier, fl_dir) = JudgeAirChecker::detail_to_tier_fl(detail);
            let delta_ms = (ctx.cur_frame - an.target_frame - an.checker.center_off) * FRAME_60_TO_MS;
            out_events.push(RawJudgeOutcome {
                note_id: an.note_id,
                kind: an.note_kind,
                tier,
                fl_dir,
                delta_ms,
                lane: an.lane,
                width: an.width,
                score_category: ScoreCategory::Air,
                sfx_stage: 0,
                tick_seq: 0,
                counts_for_score: true,
            });
            an.finished = true;
            res.completed_note_ids.push(an.note_id);
        }
    }

    // 2. `AirHoldNote` (`AHD`/`AHX`) & `AirSlideNote` (`ASD`/`ASC`).
    for ah in &mut bank.air_holds {
        if ah.is_completed {
            continue;
        }

        // Stage A: Head Air judgement (`0x00c46260` / `0x00c4a1d0`, Cat 3, `tick_seq = 0`).
        if !ah.head_finished {
            if let Some(detail) = eval_air_checker(
                &mut ah.head_checker,
                ctx.cur_frame,
                ah.start_frame,
                ctx,
                timing,
                air_input,
                &mut block_auto_disable,
            ) {
                let (tier, fl_dir) = JudgeAirChecker::detail_to_tier_fl(detail);
                let delta_ms =
                    (ctx.cur_frame - ah.start_frame - ah.head_checker.center_off) * FRAME_60_TO_MS;
                out_events.push(RawJudgeOutcome {
                    note_id: ah.note_id,
                    kind: NoteKind::AirHold,
                    tier,
                    fl_dir,
                    delta_ms,
                    lane: ah.lane,
                    width: ah.width,
                    score_category: ScoreCategory::Air,
                    sfx_stage: 0,
                    tick_seq: 0,
                    counts_for_score: true,
                });
                ah.head_finished = true;
            }
        }

        // Stage B: Body `KeepChecker` + `ProgJudgeTick` + sequential `AirAction` queue
        // (`0x00c46320` / `0x00c4a340`).
        let body_already_done =
            ah.next_tick_idx >= ah.prog_ticks.len() && ah.actions.iter().all(|a| a.finished);
        if !body_already_done {
            // V-01 authentic air double `-0.5F`: caller explicitly computes `t_adj = cur_frame - AIRHOLD.OFFSET`
            // (`cur_frame + 0.5F`) before feeding `KeepChecker` and settling ticks!
            let t_adj = ctx.cur_frame - timing.air_hold.offset;
            // Native quirk (`0x00c4832c` vs `0x00c4a4b0`): `AirHold` includes `+ timing_b`, `AirSlide` omits it.
            let start_ref = if ah.is_air_slide {
                ah.start_frame
            } else {
                ah.start_frame + ctx.timing_b_frame
            };

            if t_adj < start_ref + ah.head_checker.fast_mis {
                ah.is_lit = false;
            } else {
                let body_active = t_adj >= start_ref;
                let in_zone = ctx.air_trig[7];
                let has_motion = ctx.air_trig[6];
                // Anti-idle-block latch (`AirHold+0x164` / `AirSlide+0x155`).
                ah.armed |= !in_zone;
                if has_motion {
                    ah.armed = true;
                }
                let keeping = if body_active {
                    (ah.armed && in_zone) || ctx.auto_play
                } else {
                    ctx.auto_play
                };

                let vis_tier = ah.keep_checker.update(t_adj - start_ref, keeping);
                let is_lit = vis_tier == 0;

                if !body_active {
                    ah.is_lit = false;
                } else {
                    block_auto_disable = true;
                    air_input.set_block_auto_disable();

                    // Pop due `ProgJudgeTick`s immediately at `t_adj >= tick_frame + timing_b`
                    // (i.e. `cur_frame >= tick_frame + timing_b - 0.5F`), zero late rescue!
                    while ah.next_tick_idx < ah.prog_ticks.len() {
                        let tk = ah.prog_ticks[ah.next_tick_idx];
                        let tick_due = tk.time_ms * MS_TO_FRAME_60 + ctx.timing_b_frame;
                        if t_adj < tick_due {
                            break;
                        }
                        let tier = if ctx.auto_play {
                            JudgeTier::JusticeHeaven
                        } else {
                            KeepChecker::level_to_tier(ah.keep_checker.get_worst_level())
                        };
                        // MUST call reset_max_release() even when `tk.is_judge == false`!
                        ah.keep_checker.reset_max_release();
                        let seq = (ah.next_tick_idx + 1) as u32;
                        ah.next_tick_idx += 1;

                        if tk.is_judge {
                            out_events.push(RawJudgeOutcome {
                                note_id: ah.note_id,
                                kind: NoteKind::AirHold,
                                tier,
                                fl_dir: FastLateDir::None,
                                delta_ms: 0.0,
                                lane: ah.lane,
                                width: ah.width,
                                score_category: ScoreCategory::Air,
                                sfx_stage: 0,
                                tick_seq: seq,
                                counts_for_score: true,
                            });
                        }
                    }

                    // Sequential `AirAction` queue: evaluate ONLY the front unfinished action this substep
                    // using raw `ctx.cur_frame` (`0x00c3ee87`, NOT `t_adj`) and non-consuming `mode 6`.
                    if let Some(act) = ah.actions.iter_mut().find(|a| !a.finished) {
                        if let Some(detail) = eval_air_checker(
                            &mut act.checker,
                            ctx.cur_frame,
                            act.target_frame,
                            ctx,
                            timing,
                            air_input,
                            &mut block_auto_disable,
                        ) {
                            let (tier, fl_dir) = JudgeAirChecker::detail_to_tier_fl(detail);
                            let delta_ms = (ctx.cur_frame - act.target_frame - act.checker.center_off)
                                * FRAME_60_TO_MS;
                            out_events.push(RawJudgeOutcome {
                                note_id: act.note_id,
                                kind: NoteKind::AirAction,
                                tier,
                                fl_dir,
                                delta_ms,
                                lane: act.lane,
                                width: act.width,
                                score_category: ScoreCategory::Air,
                                sfx_stage: 0,
                                tick_seq: act.tick_seq,
                                counts_for_score: true,
                            });
                            act.finished = true;
                            res.completed_note_ids.push(act.note_id);
                        }
                    }

                    let body_now_done = ah.next_tick_idx >= ah.prog_ticks.len()
                        && ah.actions.iter().all(|a| a.finished);
                    ah.is_lit = if body_now_done { false } else { is_lit };
                }
            }
        }

        let body_done =
            ah.next_tick_idx >= ah.prog_ticks.len() && ah.actions.iter().all(|a| a.finished);
        if ah.head_finished && body_done {
            ah.is_completed = true;
            ah.is_lit = false;
            res.completed_note_ids.push(ah.note_id);
        } else if ah.is_lit {
            res.lit_sustain_note_ids.push(ah.note_id);
        }
    }

    // 3. Standalone `AirAction` (`AAC` / unparented `AirAction`, `type = 6 -> mode 6`).
    for act in &mut bank.standalone_actions {
        if act.finished {
            continue;
        }
        if let Some(detail) = eval_air_checker(
            &mut act.checker,
            ctx.cur_frame,
            act.target_frame,
            ctx,
            timing,
            air_input,
            &mut block_auto_disable,
        ) {
            let (tier, fl_dir) = JudgeAirChecker::detail_to_tier_fl(detail);
            let delta_ms =
                (ctx.cur_frame - act.target_frame - act.checker.center_off) * FRAME_60_TO_MS;
            out_events.push(RawJudgeOutcome {
                note_id: act.note_id,
                kind: NoteKind::AirAction,
                tier,
                fl_dir,
                delta_ms,
                lane: act.lane,
                width: act.width,
                score_category: ScoreCategory::Air,
                sfx_stage: 0,
                tick_seq: act.tick_seq,
                counts_for_score: true,
            });
            act.finished = true;
            res.completed_note_ids.push(act.note_id);
        }
    }

    // 4. `AirLadderNote` (`ALD` / playable `AirCrush`, `type = 7 -> mode 6` waving motion required).
    // Evaluates ALL unfinished ticks in parallel every substep (`0x00c35f10..0x00c3604e`).
    for lad in &mut bank.air_ladders {
        if lad.finished {
            continue;
        }
        let mut all_done = true;
        for tick in &mut lad.ticks {
            if tick.finished {
                continue;
            }
            if let Some(detail) = eval_air_checker(
                &mut tick.checker,
                ctx.cur_frame,
                tick.target_frame,
                ctx,
                timing,
                air_input,
                &mut block_auto_disable,
            ) {
                let (tier, _) = JudgeAirChecker::detail_to_tier_fl(detail);
                out_events.push(RawJudgeOutcome {
                    note_id: lad.note_id,
                    kind: NoteKind::AirCrush,
                    tier,
                    fl_dir: FastLateDir::None, // AirLadder NEVER has FAST/LATE!
                    delta_ms: 0.0,
                    lane: lad.lane,
                    width: lad.width,
                    score_category: ScoreCategory::Air,
                    sfx_stage: 0,
                    tick_seq: tick.tick_seq,
                    counts_for_score: true,
                });
                tick.finished = true;
            } else {
                all_done = false;
            }
        }
        if all_done {
            lad.finished = true;
            res.completed_note_ids.push(lad.note_id);
        }
    }

    res.block_auto_disable = block_auto_disable;
    res
}

#[cfg(test)]
mod tests {
    use super::*;

    fn make_air_ctx(
        cur_frame: f64,
        air_trig: [bool; 8],
        air_hand_height: i32,
        timing_b_frame: f64,
    ) -> SubstepInputCtx {
        SubstepInputCtx {
            is_120hz: false,
            step_frame: 1.0,
            cur_frame,
            prev_frame: cur_frame - 1.0,
            timing_b_frame,
            cell_on32: 0,
            cell_trig32: 0,
            lane_on16: 0,
            lane_trig16: 0,
            keep_claimed_prev32: 0,
            keep_claimed_next32: 0,
            raw_air_mask6: 0,
            air_motion: 0,
            air_trig,
            air_hand_height,
            auto_play: false,
            lane_tolerance_half_units: 0,
        }
    }

    #[test]
    fn ir_height_mapping_spike_clamp_overtop_215_and_stuck_beam_v04() {
        let timing = NativeJudgeTiming::default();

        // Verify exact 6-beam -> hand_height mapping (`65..215`) & over-top `215` breaking AirHold.
        assert_eq!(map_valid_beams_to_height(0b00_0000, 65), 65);
        assert_eq!(map_valid_beams_to_height(0b00_0001, 65), 75);
        assert_eq!(map_valid_beams_to_height(0b00_0011, 75), 95);
        assert_eq!(map_valid_beams_to_height(0b00_0010, 95), 110);
        assert_eq!(map_valid_beams_to_height(0b00_0100, 110), 130);
        assert_eq!(map_valid_beams_to_height(0b00_1100, 130), 140);
        assert_eq!(map_valid_beams_to_height(0b11_1111, 130), 140);
        assert_eq!(map_valid_beams_to_height(0b00_1000, 140), 150);
        assert_eq!(map_valid_beams_to_height(0b01_0000, 150), 170);
        assert_eq!(map_valid_beams_to_height(0b11_0000, 170), 185);
        assert_eq!(map_valid_beams_to_height(0b10_0000, 185), 205);
        assert_eq!(map_valid_beams_to_height(0b00_0000, 140), 215); // >= 140 -> 215!
        assert_eq!(map_valid_beams_to_height(0b00_0000, 205), 215);
        assert_eq!(map_valid_beams_to_height(0b00_0000, 130), 65);  // < 140 -> 65!

        // Single-step spike |delta| > 50 clamped to 0 (65 -> 130 = +65 > 50 -> 0 -> NO motion trigger!)
        let mut inp60 = AirInputState::new(&timing, false);
        assert_eq!(inp60.dis_log, 15);
        assert_eq!(inp60.dis_limit, 14);
        assert_eq!(inp60.mode_logs[2], 6);
        let (trig_spike, h_spike) = step_air_input(&mut inp60, 0b00_0100, 0, &timing);
        assert_eq!(h_spike, 130);
        assert!(!trig_spike[2], "single-step +65 spike must clamp to 0");
        assert!(trig_spike[7], "130 is inside [75, 205]");

        // Valid step 130 -> 150 (+20) then 150 -> 170 (+20) => sum_abs = 40 >= 25 => direction-agnostic trigger!
        let (t1, h1) = step_air_input(&mut inp60, 0b00_1000, 0, &timing);
        assert_eq!(h1, 150);
        assert!(!t1[2]); // sum_abs = 20 < 25
        let (t2, h2) = step_air_input(&mut inp60, 0b01_0000, 0, &timing);
        assert_eq!(h2, 170);
        assert!(t2[0] && t2[1] && t2[2] && t2[3] && t2[4] && t2[5] && t2[6]);
        // Rise above top beam -> 215 breaks air_trig[7]!
        let (t_over, h_over) = step_air_input(&mut inp60, 0b00_0000, 0, &timing);
        assert_eq!(h_over, 215);
        assert!(!t_over[7], "height 215 > 205 must break AirHold KEEP");

        // 120Hz cadence scaling (`DIS_LOG = 30`, `DIS_LIMIT = 29`, `LOG = 12`) + V-04 unblock during active air!
        let mut inp120 = AirInputState::new(&timing, true);
        assert_eq!(inp120.dis_log, 30);
        assert_eq!(inp120.dis_limit, 29);
        assert_eq!(inp120.mode_logs[2], 12);

        // Hold beam 0 for 28 frames -> not disabled yet; frame 29 with block_auto_disable -> STILL not disabled!
        for _ in 0..28 {
            step_air_input(&mut inp120, 0b00_0001, 0, &timing);
        }
        assert_eq!(inp120.disabled_mask6, 0);
        inp120.set_block_auto_disable();
        step_air_input(&mut inp120, 0b00_0001, 0, &timing);
        assert_eq!(inp120.disabled_mask6, 0, "block_auto_disable must prevent new bts");

        // Next frame WITHOUT block_auto_disable -> beam 0 gets disabled (`count == 30 >= 29`).
        step_air_input(&mut inp120, 0b00_0001, 0, &timing);
        assert_eq!(inp120.disabled_mask6, 0b00_0001);

        // V-04: Unblocking (`btr`) MUST still work even while `block_auto_disable` is active!
        inp120.set_block_auto_disable();
        step_air_input(&mut inp120, 0, 0, &timing); // 29 ones, 1 zero -> still >= 29
        inp120.set_block_auto_disable();
        step_air_input(&mut inp120, 0, 0, &timing); // 28 ones, 2 zeros -> < 29 -> unblocked!
        assert_eq!(inp120.disabled_mask6, 0, "V-04: count < dis_limit must unblock even when block_auto_disable is true");
    }

    #[test]
    fn judge_air_checker_parent_map_deferred_upgrade_and_v03_timeout() {
        let timing = NativeJudgeTiming::default();

        // Parent mapping: Slide -> KEEP (0/1), NOT FLICK (4/5)!
        assert_eq!(JudgeAirChecker::resolve_air_category(true, Some(NoteKind::Hold)), 0);
        assert_eq!(JudgeAirChecker::resolve_air_category(false, Some(NoteKind::Slide)), 1);
        assert_eq!(JudgeAirChecker::resolve_air_category(true, Some(NoteKind::Tap)), 2);
        assert_eq!(JudgeAirChecker::resolve_air_category(false, Some(NoteKind::Mine)), 3);
        assert_eq!(JudgeAirChecker::resolve_air_category(true, Some(NoteKind::Flick)), 4);
        assert_eq!(JudgeAirChecker::resolve_air_category(false, Some(NoteKind::Flick)), 5);

        // Early wave at -5F on AIR.TAPUP carried by LOG=6F to dt=0F upgrades cleanly to JHV (6)!
        let mut c1 = JudgeAirChecker::init(2, &timing, 0.0);
        for f in -5..0 {
            assert_eq!(c1.check_judge(f as f64, true), 1, "must wait while dt < center_off");
        }
        assert_eq!(c1.check_judge(0.0, true), 6);
        assert_eq!(JudgeAirChecker::detail_to_tier_fl(6), (JudgeTier::JusticeHeaven, FastLateDir::None));

        // Early wave at -7F expiring at -2F (best=4 FAST_JUS) commits FAST_JUS at +9F (LATE_JUS prio 7 < 8)!
        let mut c2 = JudgeAirChecker::init(2, &timing, 0.0);
        assert_eq!(c2.check_judge(-7.0, true), 1);  // best = 3 (FAST_ATK)
        assert_eq!(c2.check_judge(-5.0, true), 1);  // best = 4 (FAST_JUS)
        assert_eq!(c2.check_judge(0.0, false), 1);  // still waiting in LATE_JHV (prio 11 > 8)
        assert_eq!(c2.check_judge(8.5, false), 1);  // still in [0, 9)
        assert_eq!(c2.check_judge(9.0, false), 4);  // half-open: +9.0 enters LATE_JUS (prio 7 < 8) -> commits FAST_JUS!
        assert_eq!(JudgeAirChecker::detail_to_tier_fl(4), (JudgeTier::Justice, FastLateDir::Fast));

        // V-03: Huge lag jump across entire late window (dt >= late_mis) unconditionally returns 11 (THROUGH_MIS)!
        let mut c3 = JudgeAirChecker::init(2, &timing, 0.0);
        assert_eq!(c3.check_judge(-5.0, true), 1);
        assert_eq!(c3.check_judge(25.0, false), 11);
    }

    #[test]
    fn air_hold_armed_gate_double_half_frame_and_air_ladder_motion_only() {
        let timing = NativeJudgeTiming::default();

        // AirHold (start 60F=1000ms, end 120F=2000ms) with 1 body tick at 90F (1500ms),
        // 1 attached AirAction at 120F (2000ms), 1 AirSolid (0 units), and 1 AirLadder (2 ticks).
        let notes = vec![
            NoteEvent {
                id: 100,
                kind: NoteKind::AirHold,
                time_ms: 1000.0,
                end_time_ms: 2000.0,
                lane: 4,
                width: 4,
                has_end_action: true,
                air_parent_kind: Some(NoteKind::Tap),
                prog_judge_ticks: vec![
                    ProgJudgeTick { abs_tick: 192, time_ms: 1500.0, kind: 5, is_judge: true },
                    ProgJudgeTick { abs_tick: 384, time_ms: 2000.0, kind: 7, is_judge: false },
                ],
                ..NoteEvent::default()
            },
            NoteEvent {
                id: 101,
                kind: NoteKind::AirAction,
                time_ms: 2000.0,
                end_time_ms: 2000.0,
                lane: 4,
                width: 4,
                parent_id: Some(100),
                ..NoteEvent::default()
            },
            NoteEvent {
                id: 102,
                kind: NoteKind::AirCrush,
                time_ms: 2500.0,
                end_time_ms: 3000.0,
                lane: 0,
                width: 4,
                is_air_solid: true, // ASO: 0 units!
                ..NoteEvent::default()
            },
            NoteEvent {
                id: 103,
                kind: NoteKind::AirCrush,
                time_ms: 3000.0,
                end_time_ms: 3500.0,
                lane: 0,
                width: 4,
                prog_judge_ticks: vec![
                    ProgJudgeTick { abs_tick: 0, time_ms: 3000.0, kind: 8, is_judge: true },
                    ProgJudgeTick { abs_tick: 192, time_ms: 3500.0, kind: 8, is_judge: true },
                ],
                ..NoteEvent::default()
            },
        ];

        let (mut bank, total_units) = AirNoteBank::from_chart(&notes, &timing, 0.0);
        // 1 (AirHold head) + 1 (AirHold judged body tick) + 1 (attached AirAction) + 0 (AirSolid) + 2 (AirLadder) = 5
        assert_eq!(total_units, 5);
        assert_eq!(bank.air_holds.len(), 1);
        assert_eq!(bank.air_holds[0].actions.len(), 1);
        assert!(bank.standalone_actions.is_empty());
        assert_eq!(bank.air_ladders.len(), 1);

        let mut air_input = AirInputState::new(&timing, false);
        let mut events = Vec::new();

        // Stationary hand in zone (`air_trig[7] = true`, NO `mode 6` motion, NEVER left zone):
        // `armed` stays false -> AirHold body stays unlit & MISSes at 89.5F (`90F - 0.5F` V-01)!
        let stationary_in_zone = [false, false, false, false, false, false, false, true];
        for step in 118..=178 {
            let f = step as f64 * 0.5;
            step_air_notes(
                &mut bank,
                &mut air_input,
                &make_air_ctx(f, stationary_in_zone, 130, 0.0),
                &timing,
                &mut events,
            );
        }
        // At 79.0F (60 + 19), head times out as MISS; at 89.0F body tick hasn't settled yet (due 89.5F).
        assert!(events.iter().any(|e| e.note_id == 100 && e.tick_seq == 0 && e.tier == JudgeTier::Miss));
        assert!(!events.iter().any(|e| e.note_id == 100 && e.tick_seq == 1));

        // Step to 89.5F (`90F - 0.5F` double air offset!): body tick settles immediately as MISS because `!armed`!
        step_air_notes(
            &mut bank,
            &mut air_input,
            &make_air_ctx(89.5, stationary_in_zone, 130, 0.0),
            &timing,
            &mut events,
        );
        assert!(events.iter().any(|e| e.note_id == 100 && e.tick_seq == 1 && e.tier == JudgeTier::Miss));

        // Wave at 120F (2000ms) hits attached AirAction (101) for JHV!
        let waving = [true, true, true, true, true, true, true, true];
        let r_act = step_air_notes(
            &mut bank,
            &mut air_input,
            &make_air_ctx(120.0, waving, 130, 0.0),
            &timing,
            &mut events,
        );
        assert!(events.iter().any(|e| e.note_id == 101 && e.tier == JudgeTier::JusticeHeaven));
        assert!(r_act.completed_note_ids.contains(&101));
        assert!(r_act.completed_note_ids.contains(&100));

        // AirLadder (103): stationary hand at 180F..196F MUST NOT hit tick 0 (180F=3000ms) -> MISS at 196F!
        for f in 170..=196 {
            step_air_notes(
                &mut bank,
                &mut air_input,
                &make_air_ctx(f as f64, stationary_in_zone, 130, 0.0),
                &timing,
                &mut events,
            );
        }
        assert!(events.iter().any(|e| e.note_id == 103 && e.tick_seq == 0 && e.tier == JudgeTier::Miss));

        // AirLadder tick 1 (210F=3500ms): early wave at 200F (-10F) latches JHV and commits at 210F!
        step_air_notes(
            &mut bank,
            &mut air_input,
            &make_air_ctx(200.0, waving, 130, 0.0),
            &timing,
            &mut events,
        );
        assert!(!events.iter().any(|e| e.note_id == 103 && e.tick_seq == 1), "early ALD wave must defer until dt >= 0");
        let r_lad = step_air_notes(
            &mut bank,
            &mut air_input,
            &make_air_ctx(210.0, stationary_in_zone, 130, 0.0),
            &timing,
            &mut events,
        );
        assert!(events.iter().any(|e| e.note_id == 103 && e.tick_seq == 1 && e.tier == JudgeTier::JusticeHeaven));
        assert!(r_lad.completed_note_ids.contains(&103));
    }

    #[test]
    fn air_hold_vs_air_slide_tail_freeze_13f_and_timing_b_start_ref() {
        let timing = NativeJudgeTiming::default();
        // AirHold (60F..120F, duration = 60F) with timing_b = 0.0:
        // Double -0.5F freezes KeepChecker at elapsed_real = duration - 1.0F = 59.0F (cur_frame = 119.0F).
        // Dropping hand at cur_frame = 107.0F (13.0F before nominal 120.0F) =>
        //   last_held = 107.0 + 0.5 - 60.0 = 47.5F, clamped = 59.5F, gap = 12.0F <= 12.0F => JHV!
        // Dropping hand at cur_frame = 106.5F (13.5F before nominal 120.0F) => gap = 12.5F > 12.0F => JUS!
        let make_ah = |id: u32, is_air_slide: bool| NoteEvent {
            id,
            kind: NoteKind::AirHold,
            is_air_slide,
            time_ms: 1000.0,
            end_time_ms: 2000.0,
            lane: 4,
            width: 4,
            air_parent_kind: Some(NoteKind::Tap),
            prog_judge_ticks: vec![
                ProgJudgeTick { abs_tick: 384, time_ms: 2000.0, kind: 5, is_judge: true },
            ],
            ..NoteEvent::default()
        };

        let (mut bank, _) = AirNoteBank::from_chart(&[make_ah(200, false), make_ah(201, true)], &timing, 2.0);
        let mut air_input = AirInputState::new(&timing, true);
        let mut events = Vec::new();
        let waving = [true, true, true, true, true, true, true, true];
        let held_still = [false, false, false, false, false, false, false, true];
        let dropped = [false; 8];

        // Arm & hold at start (timing_b = +2.0F):
        // AirSlide (`start_ref = 60.0`) activates body at `t_adj = 60.0` (`cur_frame = 59.5`),
        // whereas AirHold (`start_ref = 62.0`) activates body at `t_adj = 62.0` (`cur_frame = 61.5`)!
        step_air_notes(&mut bank, &mut air_input, &make_air_ctx(60.0, waving, 130, 2.0), &timing, &mut events);
        assert!(!bank.air_holds[0].is_lit, "AirHold start_ref includes +timing_b (62.0)");
        assert!(bank.air_holds[1].is_lit, "AirSlide start_ref omits +timing_b (60.0)");

        // Hold AirHold (200) through 109.0F (13.0F before `120 + 2.0 = 122.0F`), then drop until tick at 121.5F!
        for step in 123..=218 {
            let f = step as f64 * 0.5;
            let trig = if f <= 62.5 { waving } else { held_still };
            step_air_notes(&mut bank, &mut air_input, &make_air_ctx(f, trig, 130, 2.0), &timing, &mut events);
        }
        for step in 219..=243 {
            let f = step as f64 * 0.5;
            step_air_notes(&mut bank, &mut air_input, &make_air_ctx(f, dropped, 65, 2.0), &timing, &mut events);
        }
        let body_ev = events
            .iter()
            .find(|e| e.note_id == 200 && e.tick_seq == 1)
            .expect("AirHold body tick settled at cur_frame == 121.5F");
        assert_eq!(body_ev.tier, JudgeTier::JusticeHeaven, "13.0F early drop on AirHold tail stays JHV via double -0.5F");
    }

    #[test]
    fn air_note_oblique_slide_vs_flick_parent_and_motion_fallback() {
        let timing = NativeJudgeTiming::default();
        // Slide-parented AirUpLeft -> AIR.KEEPUP (late_jhv = +9F), Flick-parented AirUpRight -> AIR.FLICKUP (late_jhv = +12F)!
        let notes = vec![
            NoteEvent {
                id: 300,
                kind: NoteKind::AirUpLeft,
                time_ms: 1000.0, // 60.0F
                end_time_ms: 1000.0,
                lane: 0,
                width: 4,
                air_parent_kind: Some(NoteKind::Slide),
                ..NoteEvent::default()
            },
            NoteEvent {
                id: 301,
                kind: NoteKind::AirUpRight,
                time_ms: 1000.0, // 60.0F
                end_time_ms: 1000.0,
                lane: 4,
                width: 4,
                air_parent_kind: Some(NoteKind::Flick),
                ..NoteEvent::default()
            },
        ];
        let (mut bank, units) = AirNoteBank::from_chart(&notes, &timing, 0.0);
        assert_eq!(units, 2);
        assert_eq!(bank.air_notes[0].checker.air_cat, 0); // AIR.KEEPUP
        assert_eq!(bank.air_notes[1].checker.air_cat, 4); // AIR.FLICKUP

        // Wave via air_motion fallback at +10F (70.0F):
        // - Slide-parented AirUpLeft (+10F in [9, 14)) -> LATE JUSTICE (HUD fl_dir = Late, Cat 3)!
        // - Flick-parented AirUpRight (+10F in [0, 12)) -> JHV (fl_dir = None, Cat 3)!
        // Also confirms non-consuming read-only trigger hits BOTH simultaneous AirNotes in one substep!
        let mut air_input = AirInputState::new(&timing, false);
        let (trig, h) = step_air_input(&mut air_input, 0, 1, &timing);
        assert!(trig[0] && trig[4], "air_motion != 0 fallback must trigger air_trig[0..7]");
        assert!(!trig[7], "air_mask6 == 0 keeps hand_height=65, so air_trig[7] remains false");
        let mut events = Vec::new();
        step_air_notes(
            &mut bank,
            &mut air_input,
            &make_air_ctx(70.0, trig, h, 0.0),
            &timing,
            &mut events,
        );
        assert_eq!(events.len(), 2, "read-only trigger must hit both simultaneous AirNotes");
        assert_eq!(events[0].note_id, 300);
        assert_eq!(events[0].tier, JudgeTier::Justice);
        assert_eq!(events[0].fl_dir, FastLateDir::Late);
        assert_eq!(events[0].score_category, ScoreCategory::Air);
        assert_eq!(events[1].note_id, 301);
        assert_eq!(events[1].tier, JudgeTier::JusticeHeaven);
        assert_eq!(events[1].fl_dir, FastLateDir::None);
        assert_eq!(events[1].score_category, ScoreCategory::Air);
    }
}
