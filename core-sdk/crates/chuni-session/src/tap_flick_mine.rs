#![allow(dead_code)]
//! Ground instant-judgement module: `TapNote`, `CharaTapNote` (`ExTap`), `MineNote`, `FlickNote`,
//! `CUT`/`MINIMALIZE` pre-clipping (`0x011f0cd0`), and Pass 1 / Pass 2 `JudgeTapChecker`.
//!
//! Wave 0 frozen cross-module contract. Wave 1 owner: `rust-ground-core`.

use crate::{FastLateDir, JudgeTier, RawJudgeOutcome, ScoreCategory, SubstepInputCtx, FRAME_60_TO_MS};
use chuni_types::{NativeJudgeTiming, NoteKind, TapWindowParam};

/// Per-lane clipped signed 60Hz-frame window (`chusanApp.exe` `JudgeTapChecker::LaneWindow`).
#[derive(Debug, Clone, Copy, Default)]
pub(crate) struct TapWindow {
    pub fast_mis: f64,
    pub fast_atk: f64,
    pub fast_jus: f64,
    pub fast_jcr: f64,
    pub fast_jhv: f64,
    pub fast_fix: f64,
    pub late_fix: f64,
    pub late_jhv: f64,
    pub late_jcr: f64,
    pub late_jus: f64,
    pub late_atk: f64,
    pub late_mis: f64,
}

/// Decoded output of `JudgeTapChecker::judge_lane` (`0x00c3c510`, detail codes `0..=11`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct TapJudgeDetail {
    /// Raw `chusanApp.exe` detail code (`0=NOT_YET, 2..10=HIT, 11=TIMEOUT_MIS`).
    pub code: u8,
    pub is_hit: bool,
    pub tier: JudgeTier,
    pub fl_dir: FastLateDir,
}

impl TapJudgeDetail {
    pub(crate) const NOT_YET: Self = Self {
        code: 0,
        is_hit: false,
        tier: JudgeTier::Miss,
        fl_dir: FastLateDir::None,
    };

    pub(crate) const TIMEOUT_MISS: Self = Self {
        code: 11,
        is_hit: true,
        tier: JudgeTier::Miss,
        fl_dir: FastLateDir::Late,
    };
}

/// Input descriptor for load-time `CUT`/`MINIMALIZE` overlap pre-computation (`0x011f0cd0`).
#[derive(Debug, Clone, Copy)]
pub(crate) struct OverlapNoteInput {
    pub note_idx: usize,
    /// Absolute `.c2s` tick (`384` ticks = 1 measure; simultaneous chord threshold `|dtick| <= 2` / `1/192` beat).
    pub abs_tick: i64,
    /// Note nominal timing in 60Hz frames (`time_ms * 0.06`).
    pub target_frame: f64,
    pub lane: i32,
    pub width: i32,
    pub param: TapWindowParam,
}

/// Per-lane pre-computed `CUT` / `MINIMALIZE` clip magnitudes (positive 60Hz-frame distances).
#[derive(Debug, Clone, Copy)]
pub(crate) struct OverlapCut {
    pub has_prev: [bool; 16],
    pub prev_cut: [f64; 16],
    pub has_next: [bool; 16],
    pub next_cut: [f64; 16],
}

impl Default for OverlapCut {
    fn default() -> Self {
        Self {
            has_prev: [false; 16],
            prev_cut: [f64::INFINITY; 16],
            has_next: [false; 16],
            next_cut: [f64::INFINITY; 16],
        }
    }
}

#[inline]
fn clamped_lane_range(raw_lane: i32, raw_width: i32) -> (usize, usize) {
    let l0 = raw_lane.clamp(0, 16);
    let r0 = (raw_lane + raw_width.max(0)).clamp(l0, 16);
    (l0 as usize, r0 as usize)
}

/// Authentic `FumenData::calcNoteOverlaps` (`0x011f0cd0..0x011f11eb`):
/// Pass A exact-lane midpoint cut + Pass B `MINIMALIZE=1` full-16-lane broadcast.
///
/// Participating types: `Tap`, `ExTap`, `HoldHead`, `HeavenHoldHead`, `SlideHead`, `Flick (FLICK.TAP)`.
/// `Mine` (`CUT=0`) is skipped.
pub(crate) fn calc_note_overlaps(notes: &[OverlapNoteInput]) -> Vec<OverlapCut> {
    let n = notes.len();
    let mut cuts = vec![OverlapCut::default(); n];

    // Pass A: Pairwise exact-lane midpoint cut (`0x011f0de0..0x011f0fcd` + `0x011ff460`/`0x011ff510`).
    for i in 0..n {
        if !notes[i].param.cut {
            continue;
        }
        for j in (i + 1)..n {
            if !notes[j].param.cut {
                continue;
            }
            // Simultaneous chord check (`0x011f0e3a`):
            // Real `.c2s` charts populate `abs_tick` (`|beat_j - beat_i| <= 1/192` beat == `<= 0.5` tick -> same tick).
            // For synthetic unit tests where `abs_tick == 0` on all notes, fall back to `<= 0.03F` (`0.5 ms`).
            let is_simultaneous = if notes[i].abs_tick != 0 || notes[j].abs_tick != 0 {
                notes[j].abs_tick == notes[i].abs_tick
            } else {
                (notes[j].target_frame - notes[i].target_frame).abs() <= 0.03
            };
            if is_simultaneous {
                continue;
            }
            let (early_idx, late_idx) = if notes[i].target_frame <= notes[j].target_frame {
                (i, j)
            } else {
                (j, i)
            };
            let early = &notes[early_idx];
            let late = &notes[late_idx];
            let gap = late.target_frame - early.target_frame;
            if gap <= 0.0 || gap >= early.param.late_mis + late.param.fast_mis.abs() {
                continue;
            }
            let (le, re) = clamped_lane_range(early.lane, early.width);
            let (ll, rl) = clamped_lane_range(late.lane, late.width);
            let ov_l = le.max(ll);
            let ov_r = re.min(rl);
            if ov_l >= ov_r {
                continue;
            }
            let half = 0.5 * gap;
            let e_cut = half.max(early.param.late_fix.abs());
            let l_cut = half.max(late.param.fast_fix.abs());
            for l in ov_l..ov_r {
                let cur_e = if cuts[early_idx].has_next[l] {
                    cuts[early_idx].next_cut[l]
                } else {
                    early.param.late_mis.abs()
                };
                if e_cut <= cur_e {
                    cuts[early_idx].has_next[l] = true;
                    cuts[early_idx].next_cut[l] = e_cut;
                }

                let cur_l = if cuts[late_idx].has_prev[l] {
                    cuts[late_idx].prev_cut[l]
                } else {
                    late.param.fast_mis.abs()
                };
                if l_cut <= cur_l {
                    cuts[late_idx].has_prev[l] = true;
                    cuts[late_idx].prev_cut[l] = l_cut;
                }
            }
        }
    }

    // Pass B: `MINIMALIZE=1` full-16-lane broadcast (`0x011f0fe0..0x011f1163`).
    // Skipped for `EXT.*` (`minimalize == false`).
    for i in 0..n {
        if !notes[i].param.cut || !notes[i].param.minimalize {
            continue;
        }
        let (l0, r0) = clamped_lane_range(notes[i].lane, notes[i].width);
        let mut any_prev = false;
        let mut min_prev = f64::INFINITY;
        let mut any_next = false;
        let mut min_next = f64::INFINITY;
        for l in l0..r0 {
            if cuts[i].has_prev[l] {
                any_prev = true;
                min_prev = min_prev.min(cuts[i].prev_cut[l]);
            }
            if cuts[i].has_next[l] {
                any_next = true;
                min_next = min_next.min(cuts[i].next_cut[l]);
            }
        }
        if any_prev {
            let prop = min_prev.max(notes[i].param.fast_fix.abs());
            let base_fast = notes[i].param.fast_mis.abs();
            for l in 0..16 {
                let cur = if cuts[i].has_prev[l] {
                    cuts[i].prev_cut[l]
                } else {
                    base_fast
                };
                if prop <= cur {
                    cuts[i].has_prev[l] = true;
                    cuts[i].prev_cut[l] = prop;
                }
            }
        }
        if any_next {
            let prop = min_next.max(notes[i].param.late_fix.abs());
            let base_late = notes[i].param.late_mis.abs();
            for l in 0..16 {
                let cur = if cuts[i].has_next[l] {
                    cuts[i].next_cut[l]
                } else {
                    base_late
                };
                if prop <= cur {
                    cuts[i].has_next[l] = true;
                    cuts[i].next_cut[l] = prop;
                }
            }
        }
    }

    cuts
}

/// Authentic `JudgeTapChecker` (`0x00c3c970`, `0x00c3c2a0`, `0x00c3c510`, `0x00c3ec00`, `0x00c3f0a0`).
#[derive(Debug, Clone)]
pub(crate) struct JudgeTapChecker {
    pub lanes: [TapWindow; 16],
    pub raw_lane: i32,
    pub raw_width: i32,
    pub target_frame: f64,
    pub timing_b_frame: f64,
    pub min_fast_mis: f64,
    pub max_late_mis: f64,
    pub lane_target_cand: [i32; 16],
}

impl JudgeTapChecker {
    /// Initialize 16 per-lane clipped windows with Timing B shift (`0x00c3cbc3..0x00c3cd56`).
    pub(crate) fn init(
        param: &TapWindowParam,
        raw_lane: i32,
        raw_width: i32,
        target_frame: f64,
        timing_b_frame: f64,
        cut: Option<&OverlapCut>,
    ) -> Self {
        let mut lanes = [TapWindow::default(); 16];
        let mut min_fast_mis = f64::INFINITY;
        let mut max_late_mis = f64::NEG_INFINITY;
        let (l0, r0) = clamped_lane_range(raw_lane, raw_width);

        for l in 0..16 {
            let mut w = TapWindow {
                fast_mis: param.fast_mis + timing_b_frame,
                fast_atk: param.fast_atk + timing_b_frame,
                fast_jus: param.fast_jus + timing_b_frame,
                fast_jcr: param.fast_jcr + timing_b_frame,
                fast_jhv: param.fast_jhv + timing_b_frame,
                fast_fix: param.fast_fix + timing_b_frame,
                late_fix: param.late_fix + timing_b_frame,
                late_jhv: param.late_jhv + timing_b_frame,
                late_jcr: param.late_jcr + timing_b_frame,
                late_jus: param.late_jus + timing_b_frame,
                late_atk: param.late_atk + timing_b_frame,
                late_mis: param.late_mis + timing_b_frame,
            };
            if let Some(c) = cut {
                if c.has_prev[l] {
                    let cut_f = (timing_b_frame - c.prev_cut[l])
                        .min(w.fast_fix)
                        .min(timing_b_frame);
                    w.fast_jhv = w.fast_jhv.max(cut_f);
                    w.fast_jcr = w.fast_jcr.max(cut_f);
                    w.fast_jus = w.fast_jus.max(cut_f);
                    w.fast_atk = w.fast_atk.max(cut_f);
                    w.fast_mis = w.fast_mis.max(cut_f);
                }
                if c.has_next[l] {
                    let cut_l = (timing_b_frame + c.next_cut[l])
                        .max(w.late_fix)
                        .max(timing_b_frame);
                    w.late_jhv = w.late_jhv.min(cut_l);
                    w.late_jcr = w.late_jcr.min(cut_l);
                    w.late_jus = w.late_jus.min(cut_l);
                    w.late_atk = w.late_atk.min(cut_l);
                    w.late_mis = w.late_mis.min(cut_l);
                }
            }
            if l >= l0 && l < r0 {
                min_fast_mis = min_fast_mis.min(w.fast_mis);
                max_late_mis = max_late_mis.max(w.late_mis);
            }
            lanes[l] = w;
        }

        if !min_fast_mis.is_finite() {
            min_fast_mis = param.fast_mis + timing_b_frame;
        }
        if !max_late_mis.is_finite() {
            max_late_mis = param.late_mis + timing_b_frame;
        }

        Self {
            lanes,
            raw_lane,
            raw_width,
            target_frame,
            timing_b_frame,
            min_fast_mis,
            max_late_mis,
            lane_target_cand: [-1; 16],
        }
    }

    /// Half-open `[fast, late)` window classifier (`0x00c3c510`).
    pub(crate) fn judge_lane(&self, lane: usize, dt_frame: f64) -> TapJudgeDetail {
        let w = &self.lanes[lane.min(15)];
        if dt_frame >= w.fast_jhv && dt_frame < w.late_jhv {
            return TapJudgeDetail {
                code: 6,
                is_hit: true,
                tier: JudgeTier::JusticeHeaven,
                fl_dir: FastLateDir::None,
            };
        }
        let is_fast = dt_frame < self.timing_b_frame;
        let fl = if is_fast {
            FastLateDir::Fast
        } else {
            FastLateDir::Late
        };
        if dt_frame >= w.fast_jcr && dt_frame < w.late_jcr {
            TapJudgeDetail {
                code: if is_fast { 5 } else { 7 },
                is_hit: true,
                tier: JudgeTier::JusticeCritical,
                fl_dir: fl,
            }
        } else if dt_frame >= w.fast_jus && dt_frame < w.late_jus {
            TapJudgeDetail {
                code: if is_fast { 4 } else { 8 },
                is_hit: true,
                tier: JudgeTier::Justice,
                fl_dir: fl,
            }
        } else if dt_frame >= w.fast_atk && dt_frame < w.late_atk {
            TapJudgeDetail {
                code: if is_fast { 3 } else { 9 },
                is_hit: true,
                tier: JudgeTier::Attack,
                fl_dir: fl,
            }
        } else if dt_frame >= w.fast_mis && dt_frame < w.late_mis {
            TapJudgeDetail {
                code: if is_fast { 2 } else { 10 },
                is_hit: true,
                tier: JudgeTier::Miss,
                fl_dir: fl,
            }
        } else if is_fast {
            TapJudgeDetail::NOT_YET
        } else {
            TapJudgeDetail::TIMEOUT_MISS
        }
    }

    /// Pass 1A (`vf[12]`, `0x00c3ec00`): register `(target_frame as i32)` (`cvttss2si`) on lanes
    /// where `dt ∈ [lane.fast_mis, lane.late_mis)`.
    pub(crate) fn pre_judge_lane_candidate(&mut self, cur_frame: f64) -> [i32; 16] {
        self.lane_target_cand = [-1; 16];
        let dt = cur_frame - self.target_frame;
        let cand_frame = (self.target_frame as i32).max(0); // truncate toward zero (`cvttss2si`)
        let (l0, r0) = clamped_lane_range(self.raw_lane, self.raw_width);
        for l in l0..r0 {
            let w = &self.lanes[l];
            if dt >= w.fast_mis && dt < w.late_mis {
                self.lane_target_cand[l] = cand_frame;
            }
        }
        self.lane_target_cand
    }

    /// Pass 1B (`vf[13]`, `0x00c3c2a0`): collapse `fast_jhv = fast_jcr` when `|fast_jcr - fast_jus| < 1e-5`
    /// (and symmetrically on the late side).
    pub(crate) fn collapse_jhv(&mut self) {
        let (l0, r0) = clamped_lane_range(self.raw_lane, self.raw_width);
        for l in l0..r0 {
            let w = &mut self.lanes[l];
            if (w.fast_jcr - w.fast_jus).abs() < 1e-5 {
                w.fast_jhv = w.fast_jcr;
            }
            if (w.late_jcr - w.late_jus).abs() < 1e-5 {
                w.late_jhv = w.late_jcr;
            }
        }
    }

    /// Pass 2 (`NotesBase::judgeTap`, `0x00c3f0a0`): scan exact covered lanes `[L..L+W)` leftmost-first
    /// (`break` on first hit), then check timeout MISS (`dt >= max_late_mis`).
    /// Strictly zero `±1` tolerance, zero Layer 2A/2B shielding, and NEVER consumes `ctx.lane_trig16`.
    pub(crate) fn judge_tap(
        &self,
        ctx: &SubstepInputCtx,
        earliest_target_per_lane: &[i32; 16],
        autoplay_offset_frame: f64,
    ) -> Option<TapJudgeDetail> {
        let dt = ctx.cur_frame - self.target_frame;
        if ctx.auto_play && dt >= autoplay_offset_frame + self.timing_b_frame {
            return Some(TapJudgeDetail {
                code: 6,
                is_hit: true,
                tier: JudgeTier::JusticeHeaven,
                fl_dir: FastLateDir::None,
            });
        }
        if dt < self.min_fast_mis {
            return None;
        }
        let (l0, r0) = clamped_lane_range(self.raw_lane, self.raw_width);
        for l in l0..r0 {
            if ctx.is_lane_trig(l)
                && earliest_target_per_lane[l] >= 0
                && earliest_target_per_lane[l] == self.lane_target_cand[l]
            {
                let res = self.judge_lane(l, dt);
                if res.is_hit {
                    return Some(res);
                }
            }
        }
        if dt >= self.max_late_mis {
            return Some(TapJudgeDetail::TIMEOUT_MISS);
        }
        None
    }
}

/// Authentic `MineNote` (`0x00c42f70`) `NG=2.1F` contact integrator state (`[IN=-2.1F, OUT=+1.0F]`, `t_now >= 0` gate).
#[derive(Debug, Clone)]
pub(crate) struct MineState {
    pub note_id: u32,
    pub target_frame: f64,
    pub lane: i32,
    pub width: i32,
    /// `0` = pending, `1` = exploded (`MISS`), `2` = safe (`JHV`).
    pub state: u8,
    pub touch_accum: f64,
}

impl MineState {
    pub(crate) fn new(note_id: u32, target_frame: f64, lane: i32, width: i32) -> Self {
        Self {
            note_id,
            target_frame,
            lane,
            width,
            state: 0,
            touch_accum: 0.0,
        }
    }

    #[inline]
    pub(crate) fn is_finished(&self) -> bool {
        self.state != 0
    }

    /// Authentic `MineNote::updateJudge` (`0x00c42f70..0x00c433e6`):
    /// - Integrates `dt = min(t_now, OUT) - max(t_prev, IN)` while any exact covered lane has `is_lane_on(l)`.
    /// - Zero fabricated 50ms post-Hold/Slide release immunity.
    /// - Strict settlement gate `t_now >= 0.0`:
    ///   - `touch_accum + max(0.0, OUT - t_now) < NG` -> immediate SAFE (`JHV`, `fl = None`)
    ///   - `else if touch_accum >= NG` -> immediate EXPLODED (`MISS`, `fl = None`)
    pub(crate) fn step_mine(
        &mut self,
        ctx: &SubstepInputCtx,
        timing: &NativeJudgeTiming,
    ) -> Option<RawJudgeOutcome> {
        if self.state != 0 {
            return None;
        }
        let t_now = ctx.cur_frame - self.target_frame - timing.mine.offset - ctx.timing_b_frame;
        let t_prev = ctx.prev_frame - self.target_frame - timing.mine.offset - ctx.timing_b_frame;

        if ctx.auto_play {
            if t_now >= timing.offset.autoplay {
                self.state = 2;
                return Some(RawJudgeOutcome {
                    note_id: self.note_id,
                    kind: NoteKind::Mine,
                    tier: JudgeTier::JusticeHeaven,
                    fl_dir: FastLateDir::None,
                    delta_ms: 0.0,
                    lane: self.lane,
                    width: self.width,
                    score_category: ScoreCategory::Tap,
                    sfx_stage: 0,
                    tick_seq: 0,
                    counts_for_score: true,
                });
            }
            return None;
        }

        let mine_in = timing.mine.in_frame;
        let mine_out = timing.mine.out_frame;
        let mine_ng = timing.mine.ng_frame;

        if t_now >= mine_in {
            let (l0, r0) = clamped_lane_range(self.lane, self.width);
            let mut any_touched = false;
            for l in l0..r0 {
                if ctx.is_lane_on(l) {
                    any_touched = true;
                    break;
                }
            }
            if any_touched {
                let seg_start = t_prev.max(mine_in);
                let seg_end = t_now.min(mine_out);
                let dt = seg_end - seg_start;
                if dt > 0.0 {
                    self.touch_accum += dt;
                }
            }

            // Strict settlement gate (`0x00c43287`): NEVER settle while `t_now < 0.0`.
            if t_now >= 0.0 {
                let remaining = (mine_out - t_now).max(0.0);
                if self.touch_accum + remaining < mine_ng {
                    self.state = 2; // SAFE (JHV)
                } else if self.touch_accum >= mine_ng {
                    self.state = 1; // EXPLODED (MISS)
                }
            }
        }

        if self.state != 0 {
            let tier = if self.state == 2 {
                JudgeTier::JusticeHeaven
            } else {
                JudgeTier::Miss
            };
            return Some(RawJudgeOutcome {
                note_id: self.note_id,
                kind: NoteKind::Mine,
                tier,
                fl_dir: FastLateDir::None,
                delta_ms: 0.0,
                lane: self.lane,
                width: self.width,
                score_category: ScoreCategory::Tap,
                sfx_stage: 0,
                tick_seq: 0,
                counts_for_score: true,
            });
        }
        None
    }
}

/// Authentic `FlickNote` (`0x00c444b0`) two-stage dual-checker + 3-stream centroid state.
#[derive(Debug, Clone)]
pub(crate) struct FlickState {
    pub note_id: u32,
    pub target_frame: f64,
    pub lane: i32,
    pub width: i32,
    /// `0=wait_tap, 1=wait_slash, 2=miss, 3=late_atk, 4=slash_left, 5=slash_right`.
    pub state: u8,
    pub tap_checker: JudgeTapChecker,
    pub slash_checker: JudgeTapChecker,
    pub tap_result: Option<TapJudgeDetail>,
    /// 3 centroid streams: `[0]=row0||row1`, `[1]=row0`, `[2]=row1`.
    pub has_init_pos: [bool; 3],
    pub min_pos: [f64; 3],
    pub max_pos: [f64; 3],
    pub cur_pos: [f64; 3],
    /// Edge escape flags: `0=none, 1=left_edge(lane 0), 2=right_edge(lane 15)`.
    pub edge_flag: [u8; 3],
    pub slash_delta_frame: f64,
    pub finished: bool,
}

impl FlickState {
    pub(crate) fn new(
        note_id: u32,
        target_frame: f64,
        lane: i32,
        width: i32,
        timing: &NativeJudgeTiming,
        timing_b_frame: f64,
        tap_cut: Option<&OverlapCut>,
    ) -> Self {
        let tap_checker = JudgeTapChecker::init(
            &timing.flick_tap,
            lane,
            width,
            target_frame,
            timing_b_frame,
            tap_cut,
        );
        let slash_checker = JudgeTapChecker::init(
            &timing.flick_slash,
            lane,
            width,
            target_frame,
            timing_b_frame,
            None,
        );
        let (l0, r0) = clamped_lane_range(lane, width);
        let init_center = (l0 as f64) + ((r0.saturating_sub(l0)) as f64) * 0.5;
        Self {
            note_id,
            target_frame,
            lane,
            width,
            state: 0,
            tap_checker,
            slash_checker,
            tap_result: None,
            has_init_pos: [false; 3],
            min_pos: [0.0; 3],
            max_pos: [0.0; 3],
            cur_pos: [init_center; 3],
            edge_flag: [0; 3],
            slash_delta_frame: 0.0,
            finished: false,
        }
    }

    #[inline]
    pub(crate) fn is_finished(&self) -> bool {
        self.finished
    }

    /// Pass 1A (`0x00c43ef0`): registers candidate only while `state == 0`.
    pub(crate) fn pre_judge_lane_candidate(&mut self, cur_frame: f64) -> [i32; 16] {
        if self.state == 0 && !self.finished {
            self.tap_checker.pre_judge_lane_candidate(cur_frame)
        } else {
            self.tap_checker.lane_target_cand = [-1; 16];
            [-1; 16]
        }
    }

    /// Pass 1B (`0x00c43f20`): collapses `JHV` on `tap_checker` while `state == 0`.
    pub(crate) fn collapse_jhv(&mut self) {
        if self.state == 0 && !self.finished {
            self.tap_checker.collapse_jhv();
        }
    }

    /// Authentic `FlickNote::updateJudge` (`0x00c444b0..0x00c44c63`):
    /// - Stage 1 (`state == 0`): Gate 0 (`dt < slash.min_fast_mis`), timeout at `tap.max_late_mis` -> `MISS`,
    ///   exact-lane `is_lane_trig` (does NOT check `earliest_target_per_lane`, never consumes trigger),
    ///   saves `tap_result`, emits non-scoring `sfx_stage = 1` (Tap SE `0`), sets `state = 1` and
    ///   falls through into Stage 2 on the SAME substep (zero early-slash cache).
    /// - Stage 2 (`state == 1`): timeout at `slash.max_late_mis` -> `LATE ATTACK`, expanded scan `[L-pad..=R-1+pad]`
    ///   tracking 3 independent centroid streams (`row0||row1`, `row0`, `row1`) with persistent `has_init_pos`
    ///   (never reset on lift) and outer-edge escape (`-0.5` / `16.5`), completing when any stream's
    ///   `max - min >= WIDTH_MOVE[w]`.
    /// - Settlement LUT `0x01c1ee08 = [0, 1, 1, 2, 2, 4, 4, 4, 4, 4, 0]` on `sum = tapGrade + slashGrade`
    ///   (clamped `sum < 3 => sum = 3, tapFL = Late`), `finalFL = (finalGrade == 4) ? None : tapFL`.
    pub(crate) fn step_flick(
        &mut self,
        ctx: &SubstepInputCtx,
        timing: &NativeJudgeTiming,
        out_events: &mut Vec<RawJudgeOutcome>,
    ) {
        if self.finished || self.state >= 2 {
            self.finished = true;
            return;
        }

        let delta = ctx.cur_frame - self.target_frame;

        // AutoPlay branch (`0x00c44504..0x00c44615`)
        if ctx.auto_play {
            if delta < timing.offset.autoplay + ctx.timing_b_frame {
                return;
            }
            self.state = 4;
            self.finished = true;
            // Stage 1 Tap SE (non-scoring, no popup)
            out_events.push(RawJudgeOutcome {
                note_id: self.note_id,
                kind: NoteKind::Flick,
                tier: JudgeTier::JusticeHeaven,
                fl_dir: FastLateDir::None,
                delta_ms: 0.0,
                lane: self.lane,
                width: self.width,
                score_category: ScoreCategory::Flick,
                sfx_stage: 1,
                tick_seq: 0,
                counts_for_score: false,
            });
            // Stage 2 Slash SE + JHV score commit
            out_events.push(RawJudgeOutcome {
                note_id: self.note_id,
                kind: NoteKind::Flick,
                tier: JudgeTier::JusticeHeaven,
                fl_dir: FastLateDir::None,
                delta_ms: 0.0,
                lane: self.lane,
                width: self.width,
                score_category: ScoreCategory::Flick,
                sfx_stage: 2,
                tick_seq: 1,
                counts_for_score: true,
            });
            return;
        }

        // Gate 0 (`0x00c4461a`): skip before `FLICK.SLASH.FAST_MIS` (`-10.0F + TimingB`)
        if delta < self.slash_checker.min_fast_mis {
            return;
        }

        let (clamped_l, clamped_r) = clamped_lane_range(self.lane, self.width);
        let clamped_w = clamped_r.saturating_sub(clamped_l);

        // ==================== Stage 1 (`state == 0`, `0x00c4462d..0x00c44739`) ====================
        if self.state == 0 {
            if delta >= self.tap_checker.max_late_mis {
                self.state = 2; // MISS (timeout before press)
            } else if clamped_w > 0 {
                for l in clamped_l..clamped_r {
                    // Authentic `0x00c446a2`: does NOT check `earliest_target_per_lane`, never consumes trigger.
                    if !ctx.is_lane_trig(l) {
                        continue;
                    }
                    let res = self.tap_checker.judge_lane(l, delta);
                    if res.is_hit {
                        self.tap_result = Some(res);
                        self.state = 1; // Fall through into Stage 2 on the SAME substep!
                        out_events.push(RawJudgeOutcome {
                            note_id: self.note_id,
                            kind: NoteKind::Flick,
                            tier: res.tier,
                            fl_dir: FastLateDir::None,
                            delta_ms: (delta - ctx.timing_b_frame) * FRAME_60_TO_MS,
                            lane: self.lane,
                            width: self.width,
                            score_category: ScoreCategory::Flick,
                            sfx_stage: 1, // Tap SE 0 only; no score/popup
                            tick_seq: 0,
                            counts_for_score: false,
                        });
                        break;
                    }
                }
            }
        }

        // ==================== Stage 2 (`state == 1`, `0x00c4473f..0x00c44a86`) ====================
        if self.state == 1 {
            if delta >= self.slash_checker.max_late_mis {
                self.state = 3; // LATE ATTACK (pressed but never slashed)
            } else if clamped_w > 0 {
                let flick_param = timing.flick_for_width(clamped_w as i32);
                let pad = ((flick_param.width - (clamped_w as i32) + 1) / 2).max(0);
                let s_start = ((clamped_l as i32) - pad).clamp(0, 15) as usize;
                let s_end = ((clamped_r as i32) - 1 + pad).clamp(0, 15) as usize;

                // 3 independent streams: [0] = row0||row1, [1] = row0, [2] = row1
                let mut count = [0u32; 3];
                let mut sum = [0.0f64; 3];
                for l in s_start..=s_end {
                    let r0 = ctx.is_cell_on(l, 0);
                    let r1 = ctx.is_cell_on(l, 1);
                    let lf = l as f64;
                    if r0 || r1 {
                        count[0] += 1;
                        sum[0] += lf;
                    }
                    if r0 {
                        count[1] += 1;
                        sum[1] += lf;
                    }
                    if r1 {
                        count[2] += 1;
                        sum[2] += lf;
                    }
                }

                let at_left_edge = clamped_l == 0;
                let at_right_edge = clamped_r == 16;
                let lane0_on = ctx.is_lane_on(0);
                let lane15_on = ctx.is_lane_on(15);

                for i in 0..3 {
                    if count[i] != 0 {
                        self.cur_pos[i] = sum[i] / (count[i] as f64) + 0.5;
                        if at_left_edge && lane0_on {
                            self.edge_flag[i] = 1;
                        } else if at_right_edge && lane15_on {
                            self.edge_flag[i] = 2;
                        } else {
                            self.edge_flag[i] = 0;
                        }
                    } else {
                        if self.edge_flag[i] == 1 {
                            self.cur_pos[i] = -0.5;
                        } else if self.edge_flag[i] == 2 {
                            self.cur_pos[i] = 16.5;
                        }
                        // If edge_flag == 0, cur_pos stays unchanged
                        self.edge_flag[i] = 0;
                    }
                }

                // First contact initializes min/max; NEVER reset on lift! (`0x00c44960..0x00c449ec`)
                for i in 0..3 {
                    if !self.has_init_pos[i] && count[i] != 0 {
                        self.has_init_pos[i] = true;
                        self.min_pos[i] = self.cur_pos[i];
                        self.max_pos[i] = self.cur_pos[i];
                    }
                }

                // Cumulative peak-to-peak displacement check (`0x00c449ed..0x00c44a86`)
                let threshold = flick_param.width_move;
                for i in 0..3 {
                    if !self.has_init_pos[i] {
                        continue;
                    }
                    let cur = self.cur_pos[i];
                    if cur < self.min_pos[i] {
                        self.min_pos[i] = cur;
                        if (self.max_pos[i] - cur).abs() >= threshold - 1e-9 {
                            self.state = 4; // SLASH_LEFT
                            self.slash_delta_frame = delta;
                            break;
                        }
                    }
                    if cur > self.max_pos[i] {
                        self.max_pos[i] = cur;
                        if (cur - self.min_pos[i]).abs() >= threshold - 1e-9 {
                            self.state = 5; // SLASH_RIGHT
                            self.slash_delta_frame = delta;
                            break;
                        }
                    }
                }
            }
        }

        // ==================== Settlement (`state >= 2`, `0x00c44a87..0x00c44c5f`) ====================
        if self.state < 2 {
            return;
        }
        self.finished = true;

        // Authentic `chusanApp.exe` `0x01c1ee08`: combined `tapGrade + slashGrade` LUT.
        const K_FLICK_SUM_GRADE: [u8; 11] = [0, 1, 1, 2, 2, 4, 4, 4, 4, 4, 0];

        let (final_tier, final_fl, sfx_stage, report_delta_frame, tick_seq) = match self.state {
            2 => (
                JudgeTier::Miss,
                FastLateDir::Late,
                0u8,
                delta - ctx.timing_b_frame,
                0u32,
            ),
            3 => (
                JudgeTier::Attack,
                FastLateDir::Late,
                0u8,
                delta - ctx.timing_b_frame,
                1u32,
            ),
            4 | 5 => {
                let tap_detail = self.tap_result.unwrap_or(TapJudgeDetail {
                    code: 3,
                    is_hit: true,
                    tier: JudgeTier::Attack,
                    fl_dir: FastLateDir::Late,
                });
                let tap_grade = tap_detail.tier as u8;
                let mut tap_fl = tap_detail.fl_dir;
                let slash_detail = self
                    .slash_checker
                    .judge_lane(clamped_l.min(15), self.slash_delta_frame);
                let slash_grade = slash_detail.tier as u8; // slash_fl is strictly ignored!
                let mut sum = tap_grade.saturating_add(slash_grade);
                if sum < 3 {
                    sum = 3;
                    tap_fl = FastLateDir::Late;
                }
                let mapped = K_FLICK_SUM_GRADE[(sum as usize).min(10)];
                let final_tier = match mapped {
                    4 => JudgeTier::JusticeHeaven,
                    3 => JudgeTier::JusticeCritical,
                    2 => JudgeTier::Justice,
                    1 => JudgeTier::Attack,
                    _ => JudgeTier::Miss,
                };
                let final_fl = if final_tier == JudgeTier::JusticeHeaven {
                    FastLateDir::None
                } else {
                    tap_fl
                };
                let sfx = if final_tier != JudgeTier::Miss {
                    2u8
                } else {
                    0u8
                };
                (
                    final_tier,
                    final_fl,
                    sfx,
                    self.slash_delta_frame - ctx.timing_b_frame,
                    1u32,
                )
            }
            _ => (
                JudgeTier::Miss,
                FastLateDir::Late,
                0u8,
                delta - ctx.timing_b_frame,
                0u32,
            ),
        };

        out_events.push(RawJudgeOutcome {
            note_id: self.note_id,
            kind: NoteKind::Flick,
            tier: final_tier,
            fl_dir: final_fl,
            delta_ms: report_delta_frame * FRAME_60_TO_MS,
            lane: self.lane,
            width: self.width,
            score_category: ScoreCategory::Flick,
            sfx_stage,
            tick_seq,
            counts_for_score: true,
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mk_ctx(cur_frame: f64, prev_frame: f64, cell_on32: u32, prev_cell_on32: u32) -> SubstepInputCtx {
        let cell_trig32 = cell_on32 & !prev_cell_on32;
        let mut lane_on16 = 0u16;
        let mut lane_trig16 = 0u16;
        for l in 0..16 {
            if (cell_on32 & (0b11u32 << (l * 2))) != 0 {
                lane_on16 |= 1u16 << l;
            }
            if (cell_trig32 & (0b11u32 << (l * 2))) != 0 {
                lane_trig16 |= 1u16 << l;
            }
        }
        SubstepInputCtx {
            is_120hz: true,
            step_frame: 0.5,
            cur_frame,
            prev_frame,
            timing_b_frame: 0.0,
            cell_on32,
            cell_trig32,
            lane_on16,
            lane_trig16,
            ..SubstepInputCtx::default()
        }
    }

    #[test]
    fn cut_minimalize_collapse_jhv_and_half_open_bounds() {
        let timing = NativeJudgeTiming::default();
        // High-speed jack (gap = 3.0F <= 4.0F) on lane 4: clips to FIX = ±2.0F and collapses JHV -> JCR!
        let inputs = vec![
            OverlapNoteInput {
                note_idx: 0,
                abs_tick: 100,
                target_frame: 60.0,
                lane: 4,
                width: 2,
                param: timing.tap_hard,
            },
            OverlapNoteInput {
                note_idx: 1,
                abs_tick: 124,
                target_frame: 63.0,
                lane: 4,
                width: 2,
                param: timing.tap_hard,
            },
        ];
        let cuts = calc_note_overlaps(&inputs);
        let mut c2 = JudgeTapChecker::init(&timing.tap_hard, 4, 2, 63.0, 0.0, Some(&cuts[1]));
        assert!((c2.lanes[4].fast_mis - (-2.0)).abs() < 1e-9);
        assert!((c2.lanes[4].fast_jus - (-2.0)).abs() < 1e-9);
        assert!((c2.lanes[4].fast_jhv - (-1.0)).abs() < 1e-9);
        c2.collapse_jhv();
        assert!((c2.lanes[4].fast_jhv - (-2.0)).abs() < 1e-9, "collapse_jhv must expand fast_jhv to -2F");

        // Half-open [fast, late) boundary checks on unclipped TAP.HARD (±5F):
        let unclipped = JudgeTapChecker::init(&timing.tap_hard, 0, 2, 60.0, 0.0, None);
        assert_eq!(unclipped.judge_lane(0, -1.0).tier, JudgeTier::JusticeHeaven);
        assert_eq!(unclipped.judge_lane(0, 1.0).tier, JudgeTier::JusticeCritical); // right-open!
        assert_eq!(unclipped.judge_lane(0, 1.0).fl_dir, FastLateDir::Late);
        assert_eq!(unclipped.judge_lane(0, 2.0).tier, JudgeTier::Justice);
        assert_eq!(unclipped.judge_lane(0, 5.0), TapJudgeDetail::TIMEOUT_MISS);
    }

    #[test]
    fn mine_ng_integrator_and_t0_settlement_gate() {
        let timing = NativeJudgeTiming::default();

        // 1. Untouched mine settles SAFE (JHV) immediately at t_now >= 0.0 (after mine.offset = 0.00001)
        let mut m_safe = MineState::new(1, 60.0, 4, 2);
        assert!(m_safe.step_mine(&mk_ctx(59.5, 59.0, 0, 0), &timing).is_none());
        let res = m_safe
            .step_mine(&mk_ctx(60.01, 59.5, 0, 0), &timing)
            .expect("untouched mine must settle at t_now >= 0");
        assert_eq!(res.tier, JudgeTier::JusticeHeaven);
        assert_eq!(res.fl_dir, FastLateDir::None);

        // 2. Short brush (1.5F < 2.1F NG): in critical band [1.1F, 2.1F) at t=0.01 -> still pending,
        //    then settles SAFE (JHV) as soon as `1.5 + (1.0 - 0.5) = 2.0 < 2.1` at t=+0.5F (before OUT=+1.0F)!
        let mut m_brush = MineState::new(2, 60.0, 4, 2);
        let mask = 1u32 << (4 * 2);
        assert!(m_brush.step_mine(&mk_ctx(58.5, 58.0, mask, 0), &timing).is_none());
        assert!(m_brush.step_mine(&mk_ctx(59.0, 58.5, mask, mask), &timing).is_none());
        assert!(m_brush.step_mine(&mk_ctx(59.5, 59.0, mask, mask), &timing).is_none());
        assert!(
            m_brush.step_mine(&mk_ctx(60.01, 59.5, 0, mask), &timing).is_none(),
            "1.5F + 0.99F >= 2.1F must stay pending at t=0.01"
        );
        let res = m_brush
            .step_mine(&mk_ctx(60.5, 60.01, 0, 0), &timing)
            .expect("1.5F + 0.5F < 2.1F settles SAFE at t=+0.5F before OUT");
        assert_eq!(res.tier, JudgeTier::JusticeHeaven);

        // 3. Continuous hold >= 2.1F never explodes while t_now < 0, explodes at t_now >= 0
        let mut m_boom = MineState::new(3, 60.0, 4, 2);
        for k in 0..=4 {
            let f = 57.5 + (k as f64) * 0.5; // up to 59.5 (< 60.0)
            assert!(
                m_boom.step_mine(&mk_ctx(f, f - 0.5, mask, mask), &timing).is_none(),
                "must not settle while t_now < 0 (f={})",
                f
            );
        }
        let boom = m_boom
            .step_mine(&mk_ctx(60.01, 59.5, mask, mask), &timing)
            .expect("continuous hold >= 2.1F explodes at t_now >= 0");
        assert_eq!(boom.tier, JudgeTier::Miss);
        assert_eq!(boom.fl_dir, FastLateDir::None);
    }

    #[test]
    fn flick_dual_checker_lut_3stream_and_edge_escape() {
        let timing = NativeJudgeTiming::default();

        // 1. On-time press (0F -> JHV=4) + slow slash (+7F -> JUS=2) => sum=6 => LUT[6]=JHV (no FL)!
        let mut f1 = FlickState::new(1, 60.0, 4, 4, &timing, 0.0, None);
        let mut ev = Vec::new();
        let m4 = 1u32 << (4 * 2);
        let m5 = 1u32 << (5 * 2);
        f1.step_flick(&mk_ctx(60.0, 59.5, m4, 0), &timing, &mut ev);
        assert_eq!(ev.len(), 1);
        assert_eq!(ev[0].sfx_stage, 1);
        assert!(!ev[0].counts_for_score);
        ev.clear();
        f1.step_flick(&mk_ctx(67.0, 66.5, m5, m4), &timing, &mut ev);
        assert_eq!(ev.len(), 1);
        assert_eq!(ev[0].tier, JudgeTier::JusticeHeaven);
        assert_eq!(ev[0].fl_dir, FastLateDir::None);
        assert_eq!(ev[0].sfx_stage, 2);

        // 2. Early press (-3F -> FAST JUS=2) + slow slash (+7F -> JUS=2) => sum=4 => FAST JUSTICE (from tapFL!)
        let mut f2 = FlickState::new(2, 60.0, 4, 4, &timing, 0.0, None);
        ev.clear();
        f2.step_flick(&mk_ctx(57.0, 56.5, m4, 0), &timing, &mut ev);
        assert_eq!(f2.state, 1);
        ev.clear();
        f2.step_flick(&mk_ctx(67.0, 66.5, m5, m4), &timing, &mut ev);
        assert_eq!(ev.len(), 1);
        assert_eq!(ev[0].tier, JudgeTier::Justice);
        assert_eq!(ev[0].fl_dir, FastLateDir::Fast);

        // 3. 3-stream centroid: lower row holds lanes 4..8 steady while upper row slides 4 -> 5!
        let mut f3 = FlickState::new(3, 60.0, 4, 4, &timing, 0.0, None);
        let lower_hold = (1u32 << (4 * 2 + 1))
            | (1u32 << (5 * 2 + 1))
            | (1u32 << (6 * 2 + 1))
            | (1u32 << (7 * 2 + 1));
        ev.clear();
        f3.step_flick(&mk_ctx(60.0, 59.5, lower_hold | m4, lower_hold), &timing, &mut ev);
        assert_eq!(f3.state, 1);
        ev.clear();
        f3.step_flick(&mk_ctx(60.5, 60.0, lower_hold | m5, lower_hold | m4), &timing, &mut ev);
        assert_eq!(ev.len(), 1);
        assert_eq!(ev[0].tier, JudgeTier::JusticeHeaven);

        // 4. Outer-edge escape even when holding lane 0 + lane 1 together, then releasing
        let mut f4 = FlickState::new(4, 60.0, 0, 2, &timing, 0.0, None);
        let m01 = (1u32 << 0) | (1u32 << 2);
        ev.clear();
        f4.step_flick(&mk_ctx(60.0, 59.5, m01, 0), &timing, &mut ev);
        assert_eq!(f4.state, 1);
        ev.clear();
        f4.step_flick(&mk_ctx(60.5, 60.0, 0, m01), &timing, &mut ev);
        assert_eq!(ev.len(), 1);
        assert_eq!(ev[0].tier, JudgeTier::JusticeHeaven);

        // 5. Untouched Flick times out MISS at +5F (+83.33ms), NOT +10F!
        let mut f5 = FlickState::new(5, 60.0, 4, 4, &timing, 0.0, None);
        ev.clear();
        f5.step_flick(&mk_ctx(65.0, 64.5, 0, 0), &timing, &mut ev);
        assert_eq!(ev.len(), 1);
        assert_eq!(ev[0].tier, JudgeTier::Miss);
        assert_eq!(ev[0].fl_dir, FastLateDir::Late);
        assert_eq!(ev[0].sfx_stage, 0);

        // 6. Pressed without slash times out LATE ATTACK at +10F
        let mut f6 = FlickState::new(6, 60.0, 4, 4, &timing, 0.0, None);
        ev.clear();
        f6.step_flick(&mk_ctx(60.0, 59.5, m4, 0), &timing, &mut ev);
        ev.clear();
        f6.step_flick(&mk_ctx(70.0, 69.5, m4, m4), &timing, &mut ev);
        assert_eq!(ev.len(), 1);
        assert_eq!(ev[0].tier, JudgeTier::Attack);
        assert_eq!(ev[0].fl_dir, FastLateDir::Late);
        assert_eq!(ev[0].sfx_stage, 0);
    }
}
