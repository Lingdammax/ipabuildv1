#![allow(dead_code)]
//! Ground sustain engine: `KeepChecker` (shared by Ground & Air), `SlidePreCalc` (`0x00b3e1a0`),
//! and `HoldSlideBodyState` (`HoldNote`, `HeavenHoldNote`, `SlideNote`) with 32-cell `can_keep_cell`
//! and `keep_claimed32` handover.
//!
//! Wave 0 frozen cross-module contract. Wave 1 owner: `rust-sustain-air`.

use crate::{FastLateDir, JudgeTier, RawJudgeOutcome, ScoreCategory, SubstepInputCtx, MS_TO_FRAME_60};
use chuni_types::{
    AirHoldTimingParam, KeepTimingParam, NativeJudgeTiming, NoteEvent, NoteKind, ProgJudgeTick,
};

/// Authentic `chusanApp.exe` `KeepChecker` (`0x00c3ced0`, `0x00c3d160`, `0x00c3d940`, `0x00c3c660`, `0x00c3d6f0`).
///
/// Tracks the peak continuous release span (`max_release_span`) between `ProgJudge` ticks.
/// - Ground sustains (`Hold`/`HeavenHold`/`Slide`) call `update(cur_frame - head_time, is_held)`
///   and settle ticks strictly at `cur_frame >= tick_frame + timing_b` (NO `-0.5F` mid-tick shift;
///   only `end_frame = duration - 0.5F` freezes the clock for 3.5F tail tolerance).
/// - Air sustains (`AirHold`/`AirSlide`) explicitly pre-shift `t_adj = cur_frame - AIRHOLD.OFFSET`
///   (`cur_frame + 0.5F`) before calling `KeepChecker` and checking ticks, applying `-0.5F` twice
///   (V-01 authentic ground/air asymmetry).
#[derive(Debug, Clone, Copy)]
pub(crate) struct KeepChecker {
    pub start_offset_frame: f64,
    pub keep_offset_frame: f64,
    pub end_frame: f64,
    /// `[KEEP_JHV, KEEP_JCR, KEEP_JUS, KEEP_ATK]` in 60Hz float frames.
    pub thresholds: [f64; 4],
    pub ever_held: bool,
    pub last_held_frame: f64,
    pub last_update_frame: f64,
    pub max_release_span: f64,
}

impl KeepChecker {
    /// Ground sustain init (`0x00c3ced0`): `startOffset = KEEP.OFFSET + head_min_fast_mis`,
    /// `endFrame = duration_frame + KEEP.OFFSET` (`duration - 0.5F`).
    pub(crate) fn init_ground(
        keep: &KeepTimingParam,
        head_min_fast_mis: f64,
        duration_frame: f64,
    ) -> Self {
        Self {
            start_offset_frame: keep.offset + head_min_fast_mis,
            keep_offset_frame: keep.offset,
            end_frame: (duration_frame + keep.offset).max(keep.offset),
            thresholds: [keep.keep_jhv, keep.keep_jcr, keep.keep_jus, keep.keep_atk],
            ever_held: false,
            last_held_frame: 0.0,
            last_update_frame: 0.0,
            max_release_span: 0.0,
        }
    }

    /// Air sustain init (`0x00c3d160`): `startOffset = AIRHOLD.OFFSET + head_fast_mis`,
    /// `endFrame = duration_frame + AIRHOLD.OFFSET` (`duration - 0.5F`).
    pub(crate) fn init_air(
        air_hold: &AirHoldTimingParam,
        head_fast_mis: f64,
        duration_frame: f64,
    ) -> Self {
        Self {
            start_offset_frame: air_hold.offset + head_fast_mis,
            keep_offset_frame: air_hold.offset,
            end_frame: (duration_frame + air_hold.offset).max(air_hold.offset),
            thresholds: [
                air_hold.keep_jhv,
                air_hold.keep_jcr,
                air_hold.keep_jus,
                air_hold.keep_atk,
            ],
            ever_held: false,
            last_held_frame: 0.0,
            last_update_frame: 0.0,
            max_release_span: 0.0,
        }
    }

    /// Per-step update (`0x00c3d940`): returns instantaneous level (`-1`=not entered, `0`=JHV lit, `1..=4`=decayed).
    ///
    /// Visual lit/dim state depends strictly on instantaneous `cur_release <= thresholds[0]` (`KEEP_JHV`),
    /// so re-catching immediately returns `0` (lit) while `max_release_span` remembers the peak gap until
    /// the next `ProgJudgeTick` settles and calls [`reset_max_release`].
    pub(crate) fn update(&mut self, elapsed_frame: f64, is_held: bool) -> i32 {
        if elapsed_frame < self.start_offset_frame {
            return -1;
        }
        let clamped = elapsed_frame.min(self.end_frame);
        self.ever_held |= is_held;
        self.last_update_frame = clamped;
        if is_held {
            self.last_held_frame = clamped;
        }
        let cur_rel = clamped - self.last_held_frame.max(self.keep_offset_frame);
        if cur_rel > self.max_release_span {
            self.max_release_span = cur_rel;
        }
        if !self.ever_held {
            return 4;
        }
        for (i, &thr) in self.thresholds.iter().enumerate() {
            if cur_rel <= thr {
                return i as i32;
            }
        }
        4
    }

    /// Immediate tick settlement query (`0x00c3c660`): evaluates `max_release_span`, zero late rescue.
    pub(crate) fn get_worst_level(&self) -> i32 {
        if self.last_update_frame < self.keep_offset_frame {
            return -1;
        }
        if !self.ever_held {
            return 4;
        }
        for (i, &thr) in self.thresholds.iter().enumerate() {
            if self.max_release_span <= thr {
                return i as i32;
            }
        }
        4
    }

    /// Reset peak release span after EVERY `ProgJudge` tick (including `is_judge == false`, `0x00c3d6f0`).
    pub(crate) fn reset_max_release(&mut self) {
        self.max_release_span =
            self.last_update_frame - self.last_held_frame.max(self.keep_offset_frame);
    }

    #[inline]
    pub(crate) fn level_to_tier(level: i32) -> JudgeTier {
        match level {
            0 => JudgeTier::JusticeHeaven,
            1 => JudgeTier::JusticeCritical,
            2 => JudgeTier::Justice,
            3 => JudgeTier::Attack,
            _ => JudgeTier::Miss,
        }
    }
}

/// Pre-calculated per-lane temporal band for one linear Slide segment (`0x00b3e1a0`).
#[derive(Debug, Clone, Copy, Default)]
pub(crate) struct SlideLaneTiming {
    pub enabled: bool,
    pub trig_start_frame: f64,
    pub area_start_frame: f64,
    pub area_end_frame: f64,
    pub trig_end_frame: f64,
}

/// Pre-calculated 16-lane temporal bands for a single linear Slide segment.
#[derive(Debug, Clone, Default)]
pub(crate) struct SlideSegmentPreCalc {
    pub start_frame: f64,
    pub end_frame: f64,
    pub lanes: [SlideLaneTiming; 16],
}

/// Authentic `SlidePreCalc` (`0x00b3e1a0`): pure piecewise-linear segments, strict axis-aligned
/// bounding-box culling (straight 1..3-lane slides NEVER widen!), `AREA ±3F`, `TRIG ±9F`.
#[derive(Debug, Clone, Default)]
pub(crate) struct SlidePreCalc {
    pub segments: Vec<SlideSegmentPreCalc>,
}

impl SlidePreCalc {
    /// Build segment-by-segment `SlidePreCalc` from a `NoteEvent` (`0x00b3e1a0`).
    ///
    /// - Strictly piecewise-linear across vertices (ZERO Catmull-Rom / Bezier spline).
    /// - Strict axis-aligned bounding-box culling: `(c < L0 && c < L1) || (c >= R0 && c >= R1)`
    ///   disables lane `c` so straight 1..3-lane slides NEVER widen to adjacent lanes.
    /// - Moving segments interpolate `tEnter`/`tExit` using `extra = (SLIDE[w].WIDTH - w) * 0.5`
    ///   (`0.45` for `w = 1..=3`, `0.0` for `w >= 4`) and emit `[tEnter - 9F, tEnter - 3F, tExit + 3F, tExit + 9F]`
    ///   shifted by `+ timing_b_frame`.
    pub(crate) fn build(
        note: &NoteEvent,
        timing: &NativeJudgeTiming,
        timing_b_frame: f64,
    ) -> Self {
        let mut nodes: Vec<(i32, i32, f64)> = Vec::new();
        if note.path.len() >= 2 {
            nodes.reserve(note.path.len());
            for pt in &note.path {
                let w = (pt.width.round() as i32).clamp(1, 16);
                let l = pt.lane.round() as i32;
                let t = pt.time_ms * MS_TO_FRAME_60;
                nodes.push((l, w, t));
            }
        } else {
            let w = note.width.clamp(1, 16);
            let l = note.lane;
            let t0 = note.time_ms * MS_TO_FRAME_60;
            let t1 = note.end_time_ms.max(note.time_ms) * MS_TO_FRAME_60;
            nodes.push((l, w, t0));
            nodes.push((l, w, t1));
        }

        // Precompute per-node extra width expansion & timing_b-shifted offsets (`0x00b3e320..0x00b3e4b9`).
        let mut extras: Vec<f64> = Vec::with_capacity(nodes.len());
        let mut offs: Vec<[f64; 4]> = Vec::with_capacity(nodes.len());
        for &(_, w, _) in &nodes {
            let tbl = timing.slide_for_width(w);
            extras.push((tbl.width - w as f64) * 0.5);
            offs.push([
                tbl.trig_fast + timing_b_frame,
                tbl.area_fast + timing_b_frame,
                tbl.area_late + timing_b_frame,
                tbl.trig_late + timing_b_frame,
            ]);
        }

        let mut segments = Vec::with_capacity(nodes.len().saturating_sub(1));
        for k in 0..nodes.len().saturating_sub(1) {
            let (l0, w0, t0) = nodes[k];
            let (l1, w1, t1) = nodes[k + 1];
            let r0 = l0 + w0;
            let r1 = l1 + w1;
            let extra0 = extras[k];
            let extra1 = extras[k + 1];
            let [tf0, af0, al0, tl0] = offs[k];
            let [tf1, af1, al1, tl1] = offs[k + 1];

            let mut lanes = [SlideLaneTiming::default(); 16];
            for c_idx in 0..16usize {
                let c = c_idx as i32;
                // Rule 1 (`0x00b3e808..0x00b3e847`): strict axis-aligned bounding-box culling.
                if (c < l0 && c < l1) || (c >= r0 && c >= r1) {
                    lanes[c_idx].enabled = false;
                    continue;
                }

                let mut lt = SlideLaneTiming {
                    enabled: true,
                    trig_start_frame: t0 + tf0,
                    area_start_frame: t0 + af0,
                    area_end_frame: t1 + al1,
                    trig_end_frame: t1 + tl1,
                };
                let cx = c as f64 + 0.5;

                // Rule 2 (`0x00b3e873..0x00b3e9b7`): enter-edge interpolation when start doesn't cover lane `c`.
                if c < l0 || c >= r0 {
                    let (e0, e1) = if c >= r0 {
                        (r0 as f64 + extra0, r1 as f64 + extra1)
                    } else {
                        (l0 as f64 - extra0, l1 as f64 - extra1)
                    };
                    let d0 = (cx - e0).abs();
                    let d1 = (cx - e1).abs();
                    let denom = d0 + d1;
                    let (wt0, wt1) = if denom > 1e-9 {
                        let inv = 1.0 / denom;
                        (d1 * inv, d0 * inv)
                    } else {
                        (0.5, 0.5)
                    };
                    let t_enter = wt0 * t0 + wt1 * t1;
                    lt.trig_start_frame = t_enter + (wt0 * tf0 + wt1 * tf1);
                    lt.area_start_frame = t_enter + (wt0 * af0 + wt1 * af1);
                }

                // Rule 3 (`0x00b3e9cf..0x00b3eaf4`): exit-edge interpolation when end doesn't cover lane `c`.
                if c < l1 || c >= r1 {
                    let (e0, e1) = if c < l1 {
                        (l0 as f64 - extra0, l1 as f64 - extra1)
                    } else {
                        (r0 as f64 + extra0, r1 as f64 + extra1)
                    };
                    let d0 = (cx - e0).abs();
                    let d1 = (cx - e1).abs();
                    let denom = d0 + d1;
                    let (wt0, wt1) = if denom > 1e-9 {
                        let inv = 1.0 / denom;
                        (d1 * inv, d0 * inv)
                    } else {
                        (0.5, 0.5)
                    };
                    let t_exit = wt0 * t0 + wt1 * t1;
                    lt.area_end_frame = t_exit + (wt0 * al0 + wt1 * al1);
                    lt.trig_end_frame = t_exit + (wt0 * tl0 + wt1 * tl1);
                }

                lanes[c_idx] = lt;
            }

            segments.push(SlideSegmentPreCalc {
                start_frame: t0,
                end_frame: t1,
                lanes,
            });
        }

        Self { segments }
    }

    /// Minimum `trig_start_frame` across the slide (`SlidePreCalc + 0x60` pre-activation gate).
    fn min_trig_fast_frame(&self) -> f64 {
        let mut min_tf = f64::INFINITY;
        for seg in &self.segments {
            for lt in &seg.lanes {
                if lt.enabled && lt.trig_start_frame < min_tf {
                    min_tf = lt.trig_start_frame;
                }
            }
        }
        min_tf
    }

    /// Evaluate per-lane state across active segments (`0x00c32059..0x00c32255`):
    /// - `0` = disabled / outside active segments
    /// - `1` = `cur_frame < trig_start`
    /// - `3` = `trig_start <= cur_frame < area_start` (`TRIG [-9F, -3F)`)
    /// - `5` = `area_start <= cur_frame <= area_end` (`AREA [-3F, +3F]`, valid hold!)
    /// - `4` = `area_end < cur_frame <= trig_end` (`TRIG (+3F, +9F]`)
    /// - `2` = `cur_frame > trig_end`
    pub(crate) fn eval_lane_states(&self, cur_frame: f64) -> [u8; 16] {
        let mut states = [0u8; 16];
        for seg in &self.segments {
            let mut seg_trig_min = f64::INFINITY;
            let mut seg_trig_max = f64::NEG_INFINITY;
            for lt in &seg.lanes {
                if lt.enabled {
                    if lt.trig_start_frame < seg_trig_min {
                        seg_trig_min = lt.trig_start_frame;
                    }
                    if lt.trig_end_frame > seg_trig_max {
                        seg_trig_max = lt.trig_end_frame;
                    }
                }
            }
            // Coarse segment envelope filter: keep only segments in `{3, 4, 5}` (`[trig_min, trig_max]`).
            if cur_frame < seg_trig_min || cur_frame > seg_trig_max {
                continue;
            }
            for (c, lt) in seg.lanes.iter().enumerate() {
                if states[c] == 5 || !lt.enabled {
                    continue;
                }
                let st = if cur_frame < lt.trig_start_frame {
                    1
                } else if cur_frame < lt.area_start_frame {
                    3
                } else if cur_frame <= lt.area_end_frame {
                    5
                } else if cur_frame <= lt.trig_end_frame {
                    4
                } else {
                    2
                };
                if st > states[c] {
                    states[c] = st;
                }
            }
        }
        states
    }
}

/// Return value of [`HoldSlideBodyState::update_ground_sustain`] consumed by `session.rs`.
#[derive(Debug, Clone, Copy, Default)]
pub(crate) struct GroundSustainStepResult {
    /// `true` when `KeepChecker::update() == 0` (sustain ribbon lit).
    pub is_lit: bool,
    /// `true` when the sustain body has settled its final tick and finished.
    pub is_completed: bool,
    /// 32-cell bitmap (`bit = 2 * lane + row`) claimed by this sustain on the current substep.
    pub keep_claimed32: u32,
}

/// Unified ground sustain state for `HoldNote` (`HLD/HXD`), `HeavenHoldNote` (`HHD/HHX`),
/// and `SlideNote` (`SLD/SLC/SXD/SXC`).
#[derive(Debug, Clone)]
pub(crate) struct HoldSlideBodyState {
    pub note_id: u32,
    pub note_kind: NoteKind,
    pub is_heaven_hold: bool,
    pub start_frame: f64,
    pub end_frame: f64,
    pub lane: i32,
    pub width: i32,
    pub head_min_fast_mis: f64,
    pub keep_checker: KeepChecker,
    pub slide_pre_calc: Option<SlidePreCalc>,
    /// 32-cell anti-pre-hold latch matrix `[lane 0..16][row 0..2]`.
    pub can_keep_cell: [[bool; 2]; 16],
    pub prog_ticks: Vec<ProgJudgeTick>,
    pub next_tick_idx: usize,
    pub is_lit: bool,
    pub is_completed: bool,
    /// Piecewise-linear `(time_ms, lane, width)` vertices for authentic Slide tick lane reporting.
    slide_path_nodes: Vec<(f64, f64, f64)>,
}

impl HoldSlideBodyState {
    /// Construct ground sustain body state from a compiled `NoteEvent`.
    pub(crate) fn from_note(
        note: &NoteEvent,
        timing: &NativeJudgeTiming,
        timing_b_frame: f64,
        head_min_fast_mis: f64,
    ) -> Self {
        let start_frame = note.time_ms * MS_TO_FRAME_60;
        let end_frame = note.end_time_ms.max(note.time_ms) * MS_TO_FRAME_60;
        let duration_frame = (end_frame - start_frame).max(0.0);
        let keep_checker =
            KeepChecker::init_ground(&timing.keep, head_min_fast_mis, duration_frame);
        let is_slide = note.kind == NoteKind::Slide;
        let slide_pre_calc = if is_slide {
            Some(SlidePreCalc::build(note, timing, timing_b_frame))
        } else {
            None
        };
        let slide_path_nodes = if is_slide && note.path.len() >= 2 {
            note.path
                .iter()
                .map(|p| (p.time_ms, p.lane, p.width.max(1.0)))
                .collect()
        } else {
            Vec::new()
        };

        let prog_ticks = if !note.prog_judge_ticks.is_empty() {
            note.prog_judge_ticks.clone()
        } else {
            let mut ticks: Vec<ProgJudgeTick> = note
                .judge_ticks_ms
                .iter()
                .copied()
                .filter(|&ms| ms > note.time_ms + 0.5)
                .map(|ms| {
                    let is_end = (ms - note.end_time_ms).abs() <= 0.5;
                    let kind = if is_slide {
                        if is_end { 4 } else { 2 }
                    } else if is_end {
                        1
                    } else {
                        0
                    };
                    ProgJudgeTick {
                        abs_tick: 0,
                        time_ms: ms,
                        kind,
                        is_judge: true,
                    }
                })
                .collect();
            if ticks.is_empty() && note.end_time_ms > note.time_ms + 0.5 {
                ticks.push(ProgJudgeTick {
                    abs_tick: note.end_abs_tick,
                    time_ms: note.end_time_ms,
                    kind: if is_slide { 4 } else { 1 },
                    is_judge: true,
                });
            }
            ticks
        };

        Self {
            note_id: note.id,
            note_kind: note.kind,
            is_heaven_hold: note.is_heaven_hold,
            start_frame,
            end_frame,
            lane: note.lane,
            width: note.width.max(1),
            head_min_fast_mis,
            keep_checker,
            slide_pre_calc,
            can_keep_cell: [[false; 2]; 16],
            prog_ticks,
            next_tick_idx: 0,
            is_lit: false,
            is_completed: false,
            slide_path_nodes,
        }
    }

    /// Piecewise-linear lane & width lookup for Slide tick reporting (`Hold`/`HeavenHold` always fixed).
    fn report_lane_width_at_ms(&self, time_ms: f64) -> (i32, i32) {
        if self.note_kind != NoteKind::Slide || self.slide_path_nodes.len() < 2 {
            return (self.lane, self.width);
        }
        let nodes = &self.slide_path_nodes;
        if time_ms <= nodes[0].0 {
            return (
                (nodes[0].1.round() as i32).clamp(0, 15),
                (nodes[0].2.round() as i32).clamp(1, 16),
            );
        }
        for w in nodes.windows(2) {
            let (t0, l0, w0) = w[0];
            let (t1, l1, w1) = w[1];
            if time_ms <= t1 {
                let dt = t1 - t0;
                let frac = if dt > 1e-6 {
                    ((time_ms - t0) / dt).clamp(0.0, 1.0)
                } else {
                    1.0
                };
                let lane = (l0 + (l1 - l0) * frac).round() as i32;
                let width = (w0 + (w1 - w0) * frac).round() as i32;
                return (lane.clamp(0, 15), width.clamp(1, 16));
            }
        }
        let last = nodes[nodes.len() - 1];
        (
            (last.1.round() as i32).clamp(0, 15),
            (last.2.round() as i32).clamp(1, 16),
        )
    }

    /// Advance ground sustain for one substep (`HoldNote::updateBody` `0x00c4ddd0`,
    /// `HeavenHoldNote::updateBody` `0x00c38060`, `SlideNote::updateBody` `0x00c31f90`),
    /// pushing settled `RawJudgeOutcome` events into `out_events` and returning
    /// `(is_lit, is_completed, keep_claimed32)`.
    ///
    /// Head and body are 100% decoupled (zero coupling to head judgement).
    pub(crate) fn update_ground_sustain(
        &mut self,
        ctx: &SubstepInputCtx,
        _timing: &NativeJudgeTiming,
        out_events: &mut Vec<RawJudgeOutcome>,
    ) -> GroundSustainStepResult {
        if self.is_completed {
            self.is_lit = false;
            return GroundSustainStepResult {
                is_lit: false,
                is_completed: true,
                keep_claimed32: 0,
            };
        }

        let cur_frame = ctx.cur_frame;
        let head_time = self.start_frame + ctx.timing_b_frame;
        let mut keep_claimed32 = 0u32;
        let mut is_held = ctx.auto_play;

        if let Some(ref pre_calc) = self.slide_pre_calc {
            // === SlideNote::updateBody (`0x00c31f90`) ===
            if cur_frame < pre_calc.min_trig_fast_frame() {
                self.is_lit = false;
                return GroundSustainStepResult {
                    is_lit: false,
                    is_completed: false,
                    keep_claimed32: 0,
                };
            }

            let lane_states = pre_calc.eval_lane_states(cur_frame);
            for (col, &st) in lane_states.iter().enumerate() {
                let p0 = ctx.is_cell_on(col, 0);
                let p1 = ctx.is_cell_on(col, 1);
                let inherited = (p0 && ctx.was_keep_claimed(col, 0))
                    || (p1 && ctx.was_keep_claimed(col, 1));

                if st == 3 || st == 4 || st == 5 {
                    // Inside TRIG [-9F, +9F]: arm via keepClaimed32 handover, observing an unpressed
                    // cell (`!p`), or a fresh rising edge (`is_cell_trig`, proving `!p` on prior substep).
                    if inherited {
                        self.can_keep_cell[col][0] |= p0;
                        self.can_keep_cell[col][1] |= p1;
                    } else {
                        self.can_keep_cell[col][0] |= !p0 || ctx.is_cell_trig(col, 0);
                        self.can_keep_cell[col][1] |= !p1 || ctx.is_cell_trig(col, 1);
                    }
                } else {
                    // `0x00c322ed`: outside TRIG [-9F, +9F], force-clear every frame to defeat >150ms pre-hold.
                    self.can_keep_cell[col][0] = false;
                    self.can_keep_cell[col][1] = false;
                }

                if st == 5 {
                    // Inside AREA [-3F, +3F]: valid hold!
                    for (r, p) in [(0usize, p0), (1usize, p1)] {
                        if self.can_keep_cell[col][r] && p {
                            keep_claimed32 |= 1u32 << (col * 2 + r);
                            is_held = true;
                        }
                    }
                }
            }
        } else {
            // === HoldNote (`0x00c4ddd0`) & HeavenHoldNote (`0x00c38060`) ===
            // Authentic SEGA quirk (`0x00c4de13` / `0x00c380a3`): compare relative `head_min_fast_mis`
            // directly against absolute `cur_frame` so `can_keep_cell` latches immediately after spawn.
            if cur_frame < self.head_min_fast_mis {
                self.is_lit = false;
                return GroundSustainStepResult {
                    is_lit: false,
                    is_completed: false,
                    keep_claimed32: 0,
                };
            }

            let body_active = cur_frame >= head_time;
            let start_col = self.lane.clamp(0, 15) as usize;
            let end_col = (self.lane + self.width.max(1)).clamp(0, 16) as usize;

            // Fixed start lanes `[start_lane, start_lane + width)` with tol = 0
            // (`HeavenHold` 3D visual drift NEVER affects judgement lanes).
            for col in start_col..end_col {
                let p0 = ctx.is_cell_on(col, 0);
                let p1 = ctx.is_cell_on(col, 1);
                let inherited = (p0 && ctx.was_keep_claimed(col, 0))
                    || (p1 && ctx.was_keep_claimed(col, 1));
                if inherited {
                    self.can_keep_cell[col][0] |= p0;
                    self.can_keep_cell[col][1] |= p1;
                } else {
                    self.can_keep_cell[col][0] |= !p0 || ctx.is_cell_trig(col, 0);
                    self.can_keep_cell[col][1] |= !p1 || ctx.is_cell_trig(col, 1);
                }
                if body_active {
                    for (r, p) in [(0usize, p0), (1usize, p1)] {
                        if self.can_keep_cell[col][r] && p {
                            keep_claimed32 |= 1u32 << (col * 2 + r);
                            is_held = true;
                        }
                    }
                }
            }
        }

        // Advance `KeepChecker` with `elapsed = cur_frame - head_time` (NO `-0.5F` shift on ground!).
        let cur_level = self.keep_checker.update(cur_frame - head_time, is_held);
        let is_lit = cur_level == 0;

        if cur_frame < head_time {
            self.is_lit = false;
            return GroundSustainStepResult {
                is_lit: false,
                is_completed: false,
                keep_claimed32,
            };
        }

        // Immediate ProgJudgeTick settlement at `cur_frame >= tick_frame + timing_b` (ZERO late rescue!).
        let score_category = if self.note_kind == NoteKind::Slide {
            ScoreCategory::Slide
        } else {
            ScoreCategory::Hold
        };
        while self.next_tick_idx < self.prog_ticks.len() {
            let tk = self.prog_ticks[self.next_tick_idx];
            let tick_due_frame = tk.time_ms * MS_TO_FRAME_60 + ctx.timing_b_frame;
            if cur_frame < tick_due_frame {
                break;
            }
            let tier = if ctx.auto_play {
                JudgeTier::JusticeHeaven
            } else {
                KeepChecker::level_to_tier(self.keep_checker.get_worst_level())
            };
            // Always reset `max_release_span` on EVERY tick (including `is_judge == false`!).
            self.keep_checker.reset_max_release();
            let tick_seq = (self.next_tick_idx + 1) as u32;
            self.next_tick_idx += 1;

            if tk.is_judge {
                let (report_lane, report_width) = self.report_lane_width_at_ms(tk.time_ms);
                out_events.push(RawJudgeOutcome {
                    note_id: self.note_id,
                    kind: self.note_kind,
                    tier,
                    fl_dir: FastLateDir::None,
                    delta_ms: 0.0,
                    lane: report_lane,
                    width: report_width,
                    score_category,
                    sfx_stage: 0,
                    tick_seq,
                    counts_for_score: true,
                });
            }
        }

        if self.next_tick_idx >= self.prog_ticks.len() {
            self.is_completed = true;
            self.is_lit = false;
        } else {
            self.is_lit = is_lit;
        }

        GroundSustainStepResult {
            is_lit: self.is_lit,
            is_completed: self.is_completed,
            keep_claimed32,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chuni_types::PathControlPoint;

    fn make_ctx(cur_frame: f64, cell_on32: u32, keep_claimed_prev32: u32) -> SubstepInputCtx {
        let mut lane_on16 = 0u16;
        for l in 0..16usize {
            if (cell_on32 & (0b11u32 << (l * 2))) != 0 {
                lane_on16 |= 1u16 << l;
            }
        }
        SubstepInputCtx {
            is_120hz: true,
            step_frame: 0.5,
            cur_frame,
            prev_frame: cur_frame - 0.5,
            timing_b_frame: 0.0,
            cell_on32,
            cell_trig32: 0,
            lane_on16,
            lane_trig16: 0,
            keep_claimed_prev32,
            keep_claimed_next32: 0,
            raw_air_mask6: 0,
            air_motion: 0,
            air_trig: [false; 8],
            air_hand_height: 65,
            auto_play: false,
            lane_tolerance_half_units: 0,
        }
    }

    #[test]
    fn keep_checker_peak_release_recatch_and_non_cumulative_gaps() {
        let timing = NativeJudgeTiming::default();
        // Duration 60F (1000ms) -> end_frame = 59.5F
        let mut kc = KeepChecker::init_ground(&timing.keep, -6.0, 60.0);

        // Hold at elapsed = 0..10F
        assert_eq!(kc.update(0.0, true), 0);
        assert_eq!(kc.update(10.0, true), 0);

        // Release for 7.2F (120ms): dims after 3.0F (50ms)
        assert_eq!(kc.update(13.0, false), 0); // 3.0F <= 3.0F -> still lit
        assert_eq!(kc.update(13.5, false), 2); // 3.5F -> dimmed (JUS)
        assert_eq!(kc.update(17.2, false), 3); // 7.2F -> dimmed (ATK)

        // Re-catch at 18.0F: immediately re-lights (level 0), but peak stays 7.2F!
        assert_eq!(kc.update(18.0, true), 0);
        assert_eq!(kc.update(30.0, true), 0);
        assert_eq!(kc.get_worst_level(), 3); // ATK!

        // Reset at tick 30F -> peak resets to cur_rel = 0.0F
        kc.reset_max_release();
        assert_eq!(kc.get_worst_level(), 0);

        // Two separate non-contiguous 2.4F (40ms) releases do NOT accumulate to 4.8F -> JHV!
        assert_eq!(kc.update(32.4, false), 0);
        assert_eq!(kc.update(33.0, true), 0);
        assert_eq!(kc.update(35.4, false), 0);
        assert_eq!(kc.update(36.0, true), 0);
        assert_eq!(kc.get_worst_level(), 0);
    }

    #[test]
    fn ground_asymmetry_mid_tick_exact_tail_tick_3_5f_tolerance() {
        let timing = NativeJudgeTiming::default();
        let make_hold = |id: u32| NoteEvent {
            id,
            kind: NoteKind::Hold,
            time_ms: 1000.0,
            end_time_ms: 2000.0,
            lane: 4,
            width: 2,
            prog_judge_ticks: vec![
                ProgJudgeTick { abs_tick: 192, time_ms: 1500.0, kind: 0, is_judge: true },
                ProgJudgeTick { abs_tick: 384, time_ms: 2000.0, kind: 1, is_judge: true },
            ],
            ..NoteEvent::default()
        };
        let mask = 1u32 << (4 * 2);

        // Hold A: release 3.5F BEFORE mid tick 90.0F (last held at 86.5F) -> JUS (no -0.5F shift on mid tick!).
        // Also verifies authentic `reset_max_release()` carries ongoing release span if still unheld at tick.
        {
            let mut body = HoldSlideBodyState::from_note(&make_hold(1), &timing, 0.0, -6.0);
            let mut events = Vec::new();
            body.update_ground_sustain(&make_ctx(50.0, 0, 0), &timing, &mut events);
            for step in 120..=173 {
                body.update_ground_sustain(&make_ctx(step as f64 * 0.5, mask, 0), &timing, &mut events);
            }
            for step in 174..=180 {
                body.update_ground_sustain(&make_ctx(step as f64 * 0.5, 0, 0), &timing, &mut events);
            }
            assert_eq!(events.len(), 1, "mid tick settles immediately at cur_frame == 90.0F");
            assert_eq!(events[0].tier, JudgeTier::Justice);
            assert_eq!(events[0].fl_dir, FastLateDir::None);
            assert_eq!(events[0].tick_seq, 1);
        }

        // Hold B: hold through mid tick 90.0F (JHV), then release 3.5F BEFORE end tick 120.0F (last held 116.5F)
        // -> end tick MUST still be JHV because `end_frame = duration - 0.5F` freezes at 119.5F (`119.5 - 116.5 = 3.0F`)!
        {
            let mut body = HoldSlideBodyState::from_note(&make_hold(2), &timing, 0.0, -6.0);
            let mut events = Vec::new();
            body.update_ground_sustain(&make_ctx(50.0, 0, 0), &timing, &mut events);
            for step in 120..=233 {
                body.update_ground_sustain(&make_ctx(step as f64 * 0.5, mask, 0), &timing, &mut events);
            }
            let mut final_res = GroundSustainStepResult::default();
            for step in 234..=240 {
                final_res = body.update_ground_sustain(&make_ctx(step as f64 * 0.5, 0, 0), &timing, &mut events);
            }
            assert!(final_res.is_completed);
            assert_eq!(events.len(), 2);
            assert_eq!(events[0].tier, JudgeTier::JusticeHeaven);
            assert_eq!(events[1].tier, JudgeTier::JusticeHeaven);
            assert_eq!(events[1].tick_seq, 2);
        }

        // Hold C: release 4.0F BEFORE end tick 120.0F (last held 116.0F -> `119.5 - 116.0 = 3.5F > 3.0F`) -> JUS!
        {
            let mut body = HoldSlideBodyState::from_note(&make_hold(3), &timing, 0.0, -6.0);
            let mut events = Vec::new();
            body.update_ground_sustain(&make_ctx(50.0, 0, 0), &timing, &mut events);
            for step in 120..=232 {
                body.update_ground_sustain(&make_ctx(step as f64 * 0.5, mask, 0), &timing, &mut events);
            }
            for step in 233..=240 {
                body.update_ground_sustain(&make_ctx(step as f64 * 0.5, 0, 0), &timing, &mut events);
            }
            assert_eq!(events.len(), 2);
            assert_eq!(events[1].tier, JudgeTier::Justice);
        }
    }

    #[test]
    fn non_judge_reset_tick_resets_max_release_without_emitting_event() {
        let timing = NativeJudgeTiming::default();
        let note = NoteEvent {
            id: 7,
            kind: NoteKind::Hold,
            time_ms: 1000.0,
            end_time_ms: 2000.0,
            lane: 2,
            width: 2,
            prog_judge_ticks: vec![
                ProgJudgeTick { abs_tick: 192, time_ms: 1500.0, kind: 0, is_judge: false },
                ProgJudgeTick { abs_tick: 384, time_ms: 2000.0, kind: 1, is_judge: true },
            ],
            ..NoteEvent::default()
        };
        let mut body = HoldSlideBodyState::from_note(&note, &timing, 0.0, -6.0);
        let mask = 1u32 << (2 * 2);
        let mut events = Vec::new();

        body.update_ground_sustain(&make_ctx(50.0, 0, 0), &timing, &mut events);
        // Hold at 60F, release 10F (MISS-worthy gap), re-catch at 75F before the non-judge reset tick at 90F
        body.update_ground_sustain(&make_ctx(60.0, mask, 0), &timing, &mut events);
        body.update_ground_sustain(&make_ctx(72.0, 0, 0), &timing, &mut events);
        body.update_ground_sustain(&make_ctx(75.0, mask, 0), &timing, &mut events);
        // Pass non-judge reset tick at 90F -> emits NO event, but resets max_release_span to 0!
        body.update_ground_sustain(&make_ctx(90.0, mask, 0), &timing, &mut events);
        assert!(events.is_empty());
        // Hold to end tick at 120F -> JHV!
        body.update_ground_sustain(&make_ctx(120.0, mask, 0), &timing, &mut events);
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].tier, JudgeTier::JusticeHeaven);
    }

    #[test]
    fn slide_precalc_bbox_culling_straight_no_widen_and_moving_0_45_interp() {
        let timing = NativeJudgeTiming::default();

        // A: Straight 1-lane slide (L=5, W=1 -> L=5, W=1) MUST disable lanes 4 and 6!
        let straight = NoteEvent {
            id: 10,
            kind: NoteKind::Slide,
            time_ms: 1000.0,
            end_time_ms: 2000.0,
            lane: 5,
            width: 1,
            path: vec![
                PathControlPoint { abs_tick: 0, time_ms: 1000.0, lane: 5.0, width: 1.0, is_curve: false, height: 0.0, hi_speed_group: 0, scroll_speed: 1.0 },
                PathControlPoint { abs_tick: 384, time_ms: 2000.0, lane: 5.0, width: 1.0, is_curve: false, height: 0.0, hi_speed_group: 0, scroll_speed: 1.0 },
            ],
            ..NoteEvent::default()
        };
        let pre_straight = SlidePreCalc::build(&straight, &timing, 0.0);
        assert_eq!(pre_straight.segments.len(), 1);
        assert!(!pre_straight.segments[0].lanes[4].enabled, "straight 1-lane slide must NEVER widen left");
        assert!(pre_straight.segments[0].lanes[5].enabled);
        assert!(!pre_straight.segments[0].lanes[6].enabled, "straight 1-lane slide must NEVER widen right");

        // B: Moving 1-lane slide (L=5, W=1, T0=60F -> L=6, W=1, T1=120F), extra = 0.45
        let moving = NoteEvent {
            id: 11,
            kind: NoteKind::Slide,
            time_ms: 1000.0,
            end_time_ms: 2000.0,
            lane: 5,
            width: 1,
            path: vec![
                PathControlPoint { abs_tick: 0, time_ms: 1000.0, lane: 5.0, width: 1.0, is_curve: false, height: 0.0, hi_speed_group: 0, scroll_speed: 1.0 },
                PathControlPoint { abs_tick: 384, time_ms: 2000.0, lane: 6.0, width: 1.0, is_curve: false, height: 0.0, hi_speed_group: 0, scroll_speed: 1.0 },
            ],
            ..NoteEvent::default()
        };
        let pre_moving = SlidePreCalc::build(&moving, &timing, 0.0);
        let seg = &pre_moving.segments[0];
        assert!(!seg.lanes[4].enabled);
        assert!(seg.lanes[5].enabled);
        assert!(seg.lanes[6].enabled);
        assert!(!seg.lanes[7].enabled);

        // Lane 6: tEnter = 0.95*60 + 0.05*120 = 63.0F -> trig_start = 54.0F, area_start = 60.0F
        assert!((seg.lanes[6].trig_start_frame - 54.0).abs() < 1e-6);
        assert!((seg.lanes[6].area_start_frame - 60.0).abs() < 1e-6);
        // Lane 5: tExit = 0.05*60 + 0.95*120 = 117.0F -> area_end = 120.0F, trig_end = 126.0F
        assert!((seg.lanes[5].area_end_frame - 120.0).abs() < 1e-6);
        assert!((seg.lanes[5].trig_end_frame - 126.0).abs() < 1e-6);
    }

    #[test]
    fn slide_trig_anti_pre_hold_and_keep_claimed32_handover() {
        let timing = NativeJudgeTiming::default();
        // Slide from lane 0 (60F) -> lane 4 (120F), width 1
        let slide = NoteEvent {
            id: 20,
            kind: NoteKind::Slide,
            time_ms: 1000.0,
            end_time_ms: 2000.0,
            lane: 0,
            width: 1,
            path: vec![
                PathControlPoint { abs_tick: 0, time_ms: 1000.0, lane: 0.0, width: 1.0, is_curve: false, height: 0.0, hi_speed_group: 0, scroll_speed: 1.0 },
                PathControlPoint { abs_tick: 384, time_ms: 2000.0, lane: 4.0, width: 1.0, is_curve: false, height: 0.0, hi_speed_group: 0, scroll_speed: 1.0 },
            ],
            prog_judge_ticks: vec![
                ProgJudgeTick { abs_tick: 384, time_ms: 2000.0, kind: 4, is_judge: true },
            ],
            ..NoteEvent::default()
        };

        // Case 1: Dead stationary pre-hold on lane 4 (>9F before lane 4 enters TRIG) MUST fail!
        let mut body1 = HoldSlideBodyState::from_note(&slide, &timing, 0.0, -6.0);
        let lane4_mask = 1u32 << (4 * 2);
        let mut events1 = Vec::new();
        for step in 100..=240 {
            let f = step as f64 * 0.5;
            body1.update_ground_sustain(&make_ctx(f, lane4_mask, 0), &timing, &mut events1);
        }
        assert_eq!(events1.len(), 1);
        assert_eq!(events1[0].tier, JudgeTier::Miss, "stationary pre-hold >150ms on future slide lane must MISS");

        // Case 2: Seamless handover via `keep_claimed_prev32` on a consecutive Hold!
        let hold2 = NoteEvent {
            id: 21,
            kind: NoteKind::Hold,
            time_ms: 1000.0,
            end_time_ms: 1500.0,
            lane: 4,
            width: 1,
            prog_judge_ticks: vec![
                ProgJudgeTick { abs_tick: 192, time_ms: 1500.0, kind: 1, is_judge: true },
            ],
            ..NoteEvent::default()
        };
        let mut body2 = HoldSlideBodyState::from_note(&hold2, &timing, 0.0, -6.0);
        let mut events2 = Vec::new();
        // Finger held continuously since spawn, NEVER lifted, but claimed by a previous sustain!
        let r0 = body2.update_ground_sustain(&make_ctx(60.0, lane4_mask, lane4_mask), &timing, &mut events2);
        assert!(r0.is_lit);
        assert_eq!(r0.keep_claimed32, lane4_mask);
        body2.update_ground_sustain(&make_ctx(90.0, lane4_mask, r0.keep_claimed32), &timing, &mut events2);
        assert_eq!(events2.len(), 1);
        assert_eq!(events2[0].tier, JudgeTier::JusticeHeaven);
    }

    #[test]
    fn heaven_hold_ignores_visual_path_drift_and_judges_fixed_start_lanes() {
        let timing = NativeJudgeTiming::default();
        // HeavenHold starts at lane 2..4 (fixed), even though visual path drifts to lane 10..12!
        let hhd = NoteEvent {
            id: 30,
            kind: NoteKind::Hold,
            is_heaven_hold: true,
            time_ms: 1000.0,
            end_time_ms: 2500.0,
            lane: 2,
            width: 2,
            path: vec![
                PathControlPoint { abs_tick: 0, time_ms: 1000.0, lane: 2.0, width: 2.0, is_curve: false, height: 0.0, hi_speed_group: 0, scroll_speed: 1.0 },
                PathControlPoint { abs_tick: 576, time_ms: 2500.0, lane: 10.0, width: 2.0, is_curve: false, height: 1.0, hi_speed_group: 0, scroll_speed: 1.0 },
            ],
            prog_judge_ticks: vec![
                ProgJudgeTick { abs_tick: 192, time_ms: 1500.0, kind: 0, is_judge: true },
                ProgJudgeTick { abs_tick: 384, time_ms: 2000.0, kind: 0, is_judge: true },
                ProgJudgeTick { abs_tick: 576, time_ms: 2500.0, kind: 1, is_judge: true },
            ],
            ..NoteEvent::default()
        };
        let mut body = HoldSlideBodyState::from_note(&hhd, &timing, 0.0, -6.0);
        assert!(body.slide_pre_calc.is_none());
        let start_lane_mask = 1u32 << (2 * 2);
        let drifted_lane_mask = 1u32 << (10 * 2);
        let mut events = Vec::new();

        // Arm unpressed, then hold drifted lane 10 -> MUST NOT count as held!
        body.update_ground_sustain(&make_ctx(50.0, 0, 0), &timing, &mut events);
        for step in 120..=180 {
            let f = step as f64 * 0.5;
            let res = body.update_ground_sustain(&make_ctx(f, drifted_lane_mask, 0), &timing, &mut events);
            assert!(!res.is_lit, "drifted visual lane 10 must not light HeavenHold");
        }
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].tier, JudgeTier::Miss);

        // Switch to fixed start lane 2 at 90.5F -> immediately re-lights!
        // Tick 2 (120F) inherits the ongoing 30F gap from 90.0F (`reset_max_release`), then resets to 0.0F;
        // Tick 3 (150F) recovers cleanly to JHV on fixed lane 2!
        let r_lit = body.update_ground_sustain(&make_ctx(90.5, start_lane_mask, 0), &timing, &mut events);
        assert!(r_lit.is_lit, "fixed start lane 2 must immediately re-light HeavenHold");
        for step in 182..=300 {
            let f = step as f64 * 0.5;
            body.update_ground_sustain(&make_ctx(f, start_lane_mask, 0), &timing, &mut events);
        }
        assert_eq!(events.len(), 3);
        assert_eq!(events[1].tier, JudgeTier::Miss);
        assert_eq!(events[2].tier, JudgeTier::JusticeHeaven);
        assert_eq!(events[2].lane, 2);
    }
}
