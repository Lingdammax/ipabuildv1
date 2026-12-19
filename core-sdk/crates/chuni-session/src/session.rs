use crate::air_engine::{step_air_input, step_air_notes, AirInputState, AirNoteBank};
use crate::ini::JudgeTimingManager;
use crate::keep_slide::HoldSlideBodyState;
use crate::score_calc::ScoreCalc;
use crate::tap_flick_mine::{
    calc_note_overlaps, FlickState, JudgeTapChecker, MineState, OverlapNoteInput,
};
use crate::{
    JudgeTier, RawJudgeOutcome, ScoreCategory, SubstepInputCtx, FRAME_60_TO_MS, MS_TO_FRAME_60,
};
use chuni_types::{
    ChartMeta, ChuniError, ChuniResult, CompiledChart, JudgeConfig, JudgeEvent, NativeJudgeTiming,
    NoteEvent, NoteKind, PathControlPoint, SessionResult, SessionStepOutput,
};
use std::collections::HashMap;

/// Safety cap on discrete catch-up substeps per single `JudgeSession::step` call
/// to prevent pathological stalls on huge timestamp jumps.
const MAX_CATCHUP_SUBSTEPS: usize = 600;

/// Unified active ground note enum mixed in chart/spawn order (matching `chusanApp.exe`
/// `NotesManager::activeNotes +0x2e8`, never regrouped by note type).
#[derive(Debug, Clone)]
enum ActiveGroundNote {
    Tap {
        note_id: u32,
        kind: NoteKind,
        checker: JudgeTapChecker,
        finished: bool,
    },
    Mine(MineState),
    Flick(FlickState),
    Sustain {
        note_id: u32,
        kind: NoteKind,
        head_checker: JudgeTapChecker,
        head_finished: bool,
        body: HoldSlideBodyState,
        completed_emitted: bool,
    },
}

/// Real-time 16-track touch (`slider_mask32`) and 6-zone IR air (`air_mask6`,
/// `air_motion`) judgement state machine for CHUNITHM charts.
#[derive(Debug, Clone)]
pub struct JudgeSession {
    chart_meta: ChartMeta,
    config: JudgeConfig,
    timing: NativeJudgeTiming,
    /// Timing A (`PlayTimingOffset`) in 60Hz float frames:
    /// `cur_frame = now_ms * 0.06 + timing.offset.music - timing_a_frame`.
    timing_a_frame: f64,
    /// Timing B (`JudgeTimingOffset`) in 60Hz float frames (baked into checker bounds).
    timing_b_frame: f64,

    // Active notes (ground in chart/spawn order + air bank)
    ground_notes: Vec<ActiveGroundNote>,
    air_bank: AirNoteBank,
    air_input: AirInputState,

    // Fixed-step clock & input state
    has_stepped: bool,
    last_cur_frame: f64,
    last_now_ms: f64,
    prev_slider_mask32: u32,
    prev_air_mask6: u8,
    keep_claimed_prev32: u32,
    last_lit_sustain_note_ids: Vec<u32>,

    // Unified 5-tier score / combo / dual-aperture FAST-LATE calculator
    score_calc: ScoreCalc,
}

impl JudgeSession {
    /// Construct a new real-time judgement session from a compiled chart and judge config.
    pub fn new(mut chart: CompiledChart, mut config: JudgeConfig) -> ChuniResult<Self> {
        validate_config(&config)?;

        // Resolve full 351-field native timing table (+ optional course INI hot-override).
        let mut timing_mgr = JudgeTimingManager::from_native(config.native_timing.clone());
        if let Some(ref raw_override) = config.ini_override_text {
            if !raw_override.trim().is_empty() {
                timing_mgr.apply_override_ini(raw_override)?;
            }
        }
        let timing = timing_mgr.into_timing();
        config.native_timing = timing.clone();

        let timing_a_frame = config.effective_play_timing_offset_ms() * MS_TO_FRAME_60;
        let timing_b_frame = config.effective_judge_timing_offset_ms() * MS_TO_FRAME_60;

        // Backfill `air_parent_kind` for legacy charts/tests that only populate `parent_id`,
        // and normalize `is_heaven_hold` from `raw_opcode` when omitted.
        let parent_kind_map: HashMap<u32, NoteKind> =
            chart.notes.iter().map(|n| (n.id, n.kind)).collect();
        for note in &mut chart.notes {
            if note.air_parent_kind.is_none() {
                if let Some(pid) = note.parent_id {
                    note.air_parent_kind = parent_kind_map.get(&pid).copied();
                }
            }
            if note.kind == NoteKind::Hold
                && !note.is_heaven_hold
                && (note.raw_opcode.eq_ignore_ascii_case("HHD")
                    || note.raw_opcode.eq_ignore_ascii_case("HHX"))
            {
                note.is_heaven_hold = true;
            }
        }

        // Authentic difficulty split (`0x00b703f0`, `0x00b43596`, `0x00c3ca6a`):
        // `diff_idx < 2 || is_custom` -> EASY (±6F); `EXP/MAS/ULT/WE` -> HARD (±5F).
        let tap_param = *timing.tap_window(config.diff_idx, config.is_custom);
        let ext_param = *timing.ext_window(config.diff_idx, config.is_custom);

        // Collect all ground notes in chart/spawn order (`activeNotes +0x2e8`).
        let mut ground_src: Vec<&NoteEvent> = chart
            .notes
            .iter()
            .filter(|n| {
                matches!(
                    n.kind,
                    NoteKind::Tap
                        | NoteKind::ExTap
                        | NoteKind::Mine
                        | NoteKind::Flick
                        | NoteKind::Hold
                        | NoteKind::Slide
                )
            })
            .collect();
        ground_src.sort_by(|a, b| {
            a.time_ms
                .total_cmp(&b.time_ms)
                .then_with(|| a.abs_tick.cmp(&b.abs_tick))
                .then_with(|| a.id.cmp(&b.id))
        });

        // Load-time `FumenData::calcNoteOverlaps` (`0x011f0cd0`):
        // Participating types: Tap, ExTap (MIN=0, FIX=±2F), Hold/HeavenHold/Slide heads (Ex -> EXT),
        // and Flick (`[FLICK.TAP]`, CUT=1, MIN=1, ±5F, FIX=±2F). Mine (`CUT=0`) is skipped.
        let mut overlap_inputs: Vec<OverlapNoteInput> = Vec::with_capacity(ground_src.len());
        let mut overlap_slot: Vec<Option<usize>> = Vec::with_capacity(ground_src.len());
        for (idx, note) in ground_src.iter().enumerate() {
            let param_opt = match note.kind {
                NoteKind::Tap => Some(tap_param),
                NoteKind::ExTap => Some(ext_param),
                NoteKind::Flick => Some(timing.flick_tap),
                NoteKind::Hold => Some(if is_ex_hold_opcode(&note.raw_opcode) {
                    ext_param
                } else {
                    tap_param
                }),
                NoteKind::Slide => Some(if is_ex_slide_opcode(&note.raw_opcode) {
                    ext_param
                } else {
                    tap_param
                }),
                NoteKind::Mine => None, // `CUT=0`
                _ => None,
            };
            if let Some(param) = param_opt {
                let slot = overlap_inputs.len();
                overlap_inputs.push(OverlapNoteInput {
                    note_idx: idx,
                    abs_tick: note.abs_tick,
                    target_frame: note.time_ms * MS_TO_FRAME_60,
                    lane: note.lane,
                    width: note.width.max(1),
                    param,
                });
                overlap_slot.push(Some(slot));
            } else {
                overlap_slot.push(None);
            }
        }
        let overlap_cuts = calc_note_overlaps(&overlap_inputs);

        // Instantiate active ground notes and tally authentic judge units.
        let mut ground_notes: Vec<ActiveGroundNote> = Vec::with_capacity(ground_src.len());
        let mut ground_total_units: u32 = 0;

        for (idx, note) in ground_src.iter().enumerate() {
            let target_frame = note.time_ms * MS_TO_FRAME_60;
            let width = note.width.max(1);
            let cut = overlap_slot[idx].map(|s| &overlap_cuts[s]);

            match note.kind {
                NoteKind::Tap => {
                    let checker = JudgeTapChecker::init(
                        &tap_param,
                        note.lane,
                        width,
                        target_frame,
                        timing_b_frame,
                        cut,
                    );
                    ground_notes.push(ActiveGroundNote::Tap {
                        note_id: note.id,
                        kind: NoteKind::Tap,
                        checker,
                        finished: false,
                    });
                    ground_total_units += 1;
                }
                NoteKind::ExTap => {
                    let checker = JudgeTapChecker::init(
                        &ext_param,
                        note.lane,
                        width,
                        target_frame,
                        timing_b_frame,
                        cut,
                    );
                    ground_notes.push(ActiveGroundNote::Tap {
                        note_id: note.id,
                        kind: NoteKind::ExTap,
                        checker,
                        finished: false,
                    });
                    ground_total_units += 1;
                }
                NoteKind::Mine => {
                    ground_notes.push(ActiveGroundNote::Mine(MineState::new(
                        note.id,
                        target_frame,
                        note.lane,
                        width,
                    )));
                    ground_total_units += 1;
                }
                NoteKind::Flick => {
                    ground_notes.push(ActiveGroundNote::Flick(FlickState::new(
                        note.id,
                        target_frame,
                        note.lane,
                        width,
                        &timing,
                        timing_b_frame,
                        cut,
                    )));
                    ground_total_units += 1;
                }
                NoteKind::Hold => {
                    let head_param = if is_ex_hold_opcode(&note.raw_opcode) {
                        &ext_param
                    } else {
                        &tap_param
                    };
                    let head_checker = JudgeTapChecker::init(
                        head_param,
                        note.lane,
                        width,
                        target_frame,
                        timing_b_frame,
                        cut,
                    );
                    let body = HoldSlideBodyState::from_note(
                        note,
                        &timing,
                        timing_b_frame,
                        head_checker.min_fast_mis,
                    );
                    let body_units = body.prog_ticks.iter().filter(|t| t.is_judge).count() as u32;
                    ground_notes.push(ActiveGroundNote::Sustain {
                        note_id: note.id,
                        kind: NoteKind::Hold,
                        head_checker,
                        head_finished: false,
                        body,
                        completed_emitted: false,
                    });
                    ground_total_units += 1 + body_units;
                }
                NoteKind::Slide => {
                    let head_param = if is_ex_slide_opcode(&note.raw_opcode) {
                        &ext_param
                    } else {
                        &tap_param
                    };
                    let head_checker = JudgeTapChecker::init(
                        head_param,
                        note.lane,
                        width,
                        target_frame,
                        timing_b_frame,
                        cut,
                    );
                    let body = HoldSlideBodyState::from_note(
                        note,
                        &timing,
                        timing_b_frame,
                        head_checker.min_fast_mis,
                    );
                    let body_units = body.prog_ticks.iter().filter(|t| t.is_judge).count() as u32;
                    ground_notes.push(ActiveGroundNote::Sustain {
                        note_id: note.id,
                        kind: NoteKind::Slide,
                        head_checker,
                        head_finished: false,
                        body,
                        completed_emitted: false,
                    });
                    ground_total_units += 1 + body_units;
                }
                _ => {}
            }
        }

        // Air sensor pipeline & Air note bank.
        let air_input = AirInputState::new(&timing, config.is_120hz);
        let (air_bank, air_total_units) =
            AirNoteBank::from_chart(&chart.notes, &timing, timing_b_frame);

        let total_notes = ground_total_units + air_total_units;
        let score_calc = ScoreCalc::new(total_notes, &config.skill_gauge_mode);

        Ok(Self {
            chart_meta: chart.meta,
            config,
            timing,
            timing_a_frame,
            timing_b_frame,
            ground_notes,
            air_bank,
            air_input,
            has_stepped: false,
            last_cur_frame: 0.0,
            last_now_ms: f64::NEG_INFINITY,
            prev_slider_mask32: 0,
            prev_air_mask6: 0,
            keep_claimed_prev32: 0,
            last_lit_sustain_note_ids: Vec::new(),
            score_calc,
        })
    }

    pub fn total_notes(&self) -> u32 {
        self.score_calc.total_notes()
    }

    pub fn config(&self) -> &JudgeConfig {
        &self.config
    }

    pub fn chart_meta(&self) -> &ChartMeta {
        &self.chart_meta
    }

    /// Advance the judgement state machine to timestamp `now_ms` with the current
    /// 32-cell ground touch bitmask (`bit = 2 * lane + row`), 6-layer air IR bitmask,
    /// and air motion (`+1` wave up, `-1` wave down, `0` still).
    pub fn step(
        &mut self,
        now_ms: f64,
        slider_mask32: u32,
        air_mask6: u8,
        air_motion: i8,
    ) -> SessionStepOutput {
        let now_ms = if now_ms.is_finite() { now_ms } else { 0.0 };
        let target_cur_frame =
            now_ms * MS_TO_FRAME_60 + self.timing.offset.music - self.timing_a_frame;
        let air6 = air_mask6 & 0x3F;
        let step_f = if self.config.is_120hz { 0.5 } else { 1.0 };

        let mut events: Vec<JudgeEvent> = Vec::new();
        let mut completed_note_ids: Vec<u32> = Vec::new();

        if !self.has_stepped {
            // Very first step of the session: execute directly at `target_cur_frame`
            // with `prev_frame = target_cur_frame - step_f` and prior masks = 0.
            self.run_single_substep(
                target_cur_frame - step_f,
                target_cur_frame,
                slider_mask32,
                air6,
                air_motion,
                &mut events,
                &mut completed_note_ids,
            );
            self.has_stepped = true;
            self.last_cur_frame = target_cur_frame;
            self.last_now_ms = now_ms;
        } else if target_cur_frame <= self.last_cur_frame {
            // Same timestamp or slight backward jitter: clamp clock monotonically,
            // still execute 1 substep so new input edges are processed immediately.
            let cur_f = self.last_cur_frame;
            self.run_single_substep(
                cur_f,
                cur_f,
                slider_mask32,
                air6,
                air_motion,
                &mut events,
                &mut completed_note_ids,
            );
            self.last_now_ms = self.last_now_ms.max(now_ms);
        } else {
            let delta_f = target_cur_frame - self.last_cur_frame;
            if delta_f <= 1.5 * step_f {
                // `0 < ΔF <= 1.5 * stepF`: advance in 1 substep directly to `target_cur_frame`
                // so small intervals NEVER drop/stall a beat.
                self.run_single_substep(
                    self.last_cur_frame,
                    target_cur_frame,
                    slider_mask32,
                    air6,
                    air_motion,
                    &mut events,
                    &mut completed_note_ids,
                );
            } else {
                // Multi-substep catch-up: intermediate substeps preserve `prev_slider_mask32`
                // and `prev_air_mask6` (zero spurious rising edges); ONLY the terminal substep
                // arriving at `target_cur_frame` feeds the new input to trigger rising edges!
                let held_slider = self.prev_slider_mask32;
                let held_air6 = self.prev_air_mask6;
                let est_steps = ((delta_f - 0.5 * step_f) / step_f).ceil().max(2.0) as usize;

                if est_steps <= MAX_CATCHUP_SUBSTEPS {
                    let mut cur = self.last_cur_frame;
                    while target_cur_frame - cur > 1.5 * step_f {
                        let next = cur + step_f;
                        self.run_single_substep(
                            cur,
                            next,
                            held_slider,
                            held_air6,
                            0,
                            &mut events,
                            &mut completed_note_ids,
                        );
                        cur = next;
                    }
                    self.run_single_substep(
                        cur,
                        target_cur_frame,
                        slider_mask32,
                        air6,
                        air_motion,
                        &mut events,
                        &mut completed_note_ids,
                    );
                } else {
                    let sub_dt = delta_f / (MAX_CATCHUP_SUBSTEPS as f64);
                    let start_f = self.last_cur_frame;
                    let mut cur = start_f;
                    for i in 1..MAX_CATCHUP_SUBSTEPS {
                        let next = start_f + (i as f64) * sub_dt;
                        self.run_single_substep(
                            cur,
                            next,
                            held_slider,
                            held_air6,
                            0,
                            &mut events,
                            &mut completed_note_ids,
                        );
                        cur = next;
                    }
                    self.run_single_substep(
                        cur,
                        target_cur_frame,
                        slider_mask32,
                        air6,
                        air_motion,
                        &mut events,
                        &mut completed_note_ids,
                    );
                }
            }
            self.last_cur_frame = target_cur_frame;
            self.last_now_ms = now_ms;
        }

        // Deduplicate `completed_note_ids` while preserving order.
        if completed_note_ids.len() > 1 {
            let mut deduped = Vec::with_capacity(completed_note_ids.len());
            for id in completed_note_ids {
                if !deduped.contains(&id) {
                    deduped.push(id);
                }
            }
            completed_note_ids = deduped;
        }

        SessionStepOutput {
            now_ms,
            score: self.score_calc.live_score(),
            combo: self.score_calc.combo(),
            max_combo: self.score_calc.max_combo(),
            gauge_value: self.score_calc.gauge_value(),
            is_cleared: self.score_calc.is_cleared(),
            is_finished: self.is_finished(now_ms),
            events,
            lit_sustain_note_ids: self.last_lit_sustain_note_ids.clone(),
            completed_note_ids,
            heaven_combo: self.score_calc.heaven_combo(),
        }
    }

    /// Snapshot the current/final play result, rank, FC/AJ/AJC flags, single-chart rating,
    /// `Cat 0` FAST/LATE counters, and 7-bar distribution.
    pub fn result(&self) -> SessionResult {
        self.score_calc.to_session_result(&self.chart_meta)
    }

    /// Pure read-only zero-allocation snapshot of current live score/judge counters.
    #[inline]
    pub fn score_snapshot(&self) -> crate::SessionScoreSnapshot {
        self.score_calc.score_snapshot()
    }

    /// Execute one authentic `chusanApp.exe` `NotesManager::update` (`0x00b442c0`) substep:
    /// Input -> Pass 1 (lane competition + `collapse_jhv`) -> Pass 2 (mixed active notes:
    /// trigger-first then timeout MISS, zero pre-pass timeout loop) -> rotate `keep_claimed32` -> ScoreCalc commit.
    #[allow(clippy::too_many_arguments)]
    fn run_single_substep(
        &mut self,
        prev_frame: f64,
        cur_frame: f64,
        step_slider_mask32: u32,
        step_air6: u8,
        step_air_motion: i8,
        out_events: &mut Vec<JudgeEvent>,
        completed_note_ids: &mut Vec<u32>,
    ) {
        let step_frame = if self.config.is_120hz { 0.5 } else { 1.0 };

        // 1. 32-cell independent rising edge (`bit = 2 * lane + row`) -> OR vertical rows into 16 lanes.
        //    `lane_trig16` is strictly read-only and NEVER consumed during Pass 2.
        let cell_on32 = step_slider_mask32;
        let cell_trig32 = cell_on32 & !self.prev_slider_mask32;
        let lane_on16 = cell_mask32_to_lane_mask16(cell_on32);
        let lane_trig16 = cell_mask32_to_lane_mask16(cell_trig32);

        // Advance 6-beam IR `AirInputState` pipeline before Pass 2.
        let (air_trig, air_hand_height) =
            step_air_input(&mut self.air_input, step_air6, step_air_motion, &self.timing);

        let mut ctx = SubstepInputCtx {
            is_120hz: self.config.is_120hz,
            step_frame,
            cur_frame,
            prev_frame,
            timing_b_frame: self.timing_b_frame,
            cell_on32,
            cell_trig32,
            lane_on16,
            lane_trig16,
            keep_claimed_prev32: self.keep_claimed_prev32,
            keep_claimed_next32: 0,
            raw_air_mask6: step_air6,
            air_motion: step_air_motion,
            air_trig,
            air_hand_height,
            auto_play: self.config.auto_play,
            lane_tolerance_half_units: 0,
        };

        // 2. Pass 1 (`0x00b444a1..0x00b44564`):
        //    Freeze `earliest_target_per_lane[0..15]` across all 6 active ground head types
        //    (Tap, ExTap, HoldHead, HeavenHoldHead, SlideHead, Flick `state == 0`) using
        //    `cvttss2si` truncated integer 60Hz frames, and run `collapse_jhv` (`0x00c3c2a0`).
        let mut earliest_target_per_lane: [i32; 16] = [-1; 16];
        for note in &mut self.ground_notes {
            match note {
                ActiveGroundNote::Tap {
                    checker, finished, ..
                } => {
                    if !*finished {
                        let cand = checker.pre_judge_lane_candidate(cur_frame);
                        checker.collapse_jhv();
                        reduce_earliest_per_lane(&mut earliest_target_per_lane, &cand);
                    }
                }
                ActiveGroundNote::Flick(flick) => {
                    if !flick.is_finished() {
                        let cand = flick.pre_judge_lane_candidate(cur_frame);
                        flick.collapse_jhv();
                        reduce_earliest_per_lane(&mut earliest_target_per_lane, &cand);
                    }
                }
                ActiveGroundNote::Sustain {
                    head_checker,
                    head_finished,
                    ..
                } => {
                    if !*head_finished {
                        let cand = head_checker.pre_judge_lane_candidate(cur_frame);
                        head_checker.collapse_jhv();
                        reduce_earliest_per_lane(&mut earliest_target_per_lane, &cand);
                    }
                }
                ActiveGroundNote::Mine(_) => {
                    // `MineNote::slot[12]` (`0x00c42f60`) writes `-1`; never claims lanes.
                }
            }
        }

        // 3. Pass 2 (`0x00b44580`):
        //    Traverse active notes in mixed chart/spawn order (NO separate pre-pass timeout loop!).
        let mut raw_outcomes: Vec<RawJudgeOutcome> = Vec::new();
        let mut substep_lit: Vec<u32> = Vec::new();
        let autoplay_off = self.timing.offset.autoplay;

        for note in &mut self.ground_notes {
            match note {
                ActiveGroundNote::Tap {
                    note_id,
                    kind,
                    checker,
                    finished,
                } => {
                    if *finished {
                        continue;
                    }
                    if let Some(detail) =
                        checker.judge_tap(&ctx, &earliest_target_per_lane, autoplay_off)
                    {
                        *finished = true;
                        let delta_ms = if ctx.auto_play && detail.tier == JudgeTier::JusticeHeaven {
                            0.0
                        } else {
                            (cur_frame - checker.target_frame - self.timing_b_frame)
                                * FRAME_60_TO_MS
                        };
                        raw_outcomes.push(RawJudgeOutcome {
                            note_id: *note_id,
                            kind: *kind,
                            tier: detail.tier,
                            fl_dir: detail.fl_dir,
                            delta_ms,
                            lane: checker.raw_lane,
                            width: checker.raw_width.max(1),
                            score_category: ScoreCategory::Tap,
                            sfx_stage: 0,
                            tick_seq: 0,
                            counts_for_score: true,
                        });
                        completed_note_ids.push(*note_id);
                    }
                }
                ActiveGroundNote::Mine(mine) => {
                    if mine.is_finished() {
                        continue;
                    }
                    if let Some(outcome) = mine.step_mine(&ctx, &self.timing) {
                        raw_outcomes.push(outcome);
                        completed_note_ids.push(mine.note_id);
                    }
                }
                ActiveGroundNote::Flick(flick) => {
                    if flick.is_finished() {
                        continue;
                    }
                    flick.step_flick(&ctx, &self.timing, &mut raw_outcomes);
                    if flick.is_finished() {
                        completed_note_ids.push(flick.note_id);
                    }
                }
                ActiveGroundNote::Sustain {
                    note_id,
                    kind,
                    head_checker,
                    head_finished,
                    body,
                    completed_emitted,
                } => {
                    // Head judgement (`Cat 0`, `tick_seq = 0`)
                    if !*head_finished {
                        if let Some(detail) =
                            head_checker.judge_tap(&ctx, &earliest_target_per_lane, autoplay_off)
                        {
                            *head_finished = true;
                            let delta_ms =
                                if ctx.auto_play && detail.tier == JudgeTier::JusticeHeaven {
                                    0.0
                                } else {
                                    (cur_frame - head_checker.target_frame - self.timing_b_frame)
                                        * FRAME_60_TO_MS
                                };
                            raw_outcomes.push(RawJudgeOutcome {
                                note_id: *note_id,
                                kind: *kind,
                                tier: detail.tier,
                                fl_dir: detail.fl_dir,
                                delta_ms,
                                lane: head_checker.raw_lane,
                                width: head_checker.raw_width.max(1),
                                score_category: ScoreCategory::Tap,
                                sfx_stage: 0,
                                tick_seq: 0,
                                counts_for_score: true,
                            });
                        }
                    }

                    // Body judgement (100% decoupled from `head_finished`!)
                    if !body.is_completed {
                        let res = body.update_ground_sustain(&ctx, &self.timing, &mut raw_outcomes);
                        ctx.keep_claimed_next32 |= res.keep_claimed32;
                        if res.is_lit {
                            substep_lit.push(*note_id);
                        }
                    }

                    if !*completed_emitted && *head_finished && body.is_completed {
                        *completed_emitted = true;
                        completed_note_ids.push(*note_id);
                    }
                }
            }
        }

        // Step all Air-family notes (`AirNote`, `AirHold`/`AirSlide`, `AirAction`, `AirLadder`).
        let air_res = step_air_notes(
            &mut self.air_bank,
            &mut self.air_input,
            &ctx,
            &self.timing,
            &mut raw_outcomes,
        );
        if air_res.block_auto_disable {
            self.air_input.set_block_auto_disable();
        }
        substep_lit.extend(air_res.lit_sustain_note_ids);
        completed_note_ids.extend(air_res.completed_note_ids);

        // 4. Rotate inter-frame state (`keep_claimed32` handover + 32-cell / 6-beam previous masks).
        self.keep_claimed_prev32 = ctx.keep_claimed_next32;
        self.prev_slider_mask32 = step_slider_mask32;
        self.prev_air_mask6 = step_air6;
        self.last_lit_sustain_note_ids = substep_lit;

        // 5. Commit all raw outcomes through unified `ScoreCalc`.
        for outcome in raw_outcomes {
            out_events.push(self.score_calc.commit(outcome));
        }
    }

    fn is_finished(&self, now_ms: f64) -> bool {
        let total = self.score_calc.total_notes();
        if total == 0 {
            return now_ms >= self.chart_meta.duration_ms;
        }
        self.score_calc.judged_count() >= total
            && (self.chart_meta.duration_ms <= 0.0 || now_ms >= self.chart_meta.duration_ms)
    }
}

#[inline]
fn is_ex_hold_opcode(raw_opcode: &str) -> bool {
    raw_opcode.eq_ignore_ascii_case("HXD") || raw_opcode.eq_ignore_ascii_case("HHX")
}

#[inline]
fn is_ex_slide_opcode(raw_opcode: &str) -> bool {
    raw_opcode.eq_ignore_ascii_case("SXD") || raw_opcode.eq_ignore_ascii_case("SXC")
}

#[inline]
fn reduce_earliest_per_lane(earliest: &mut [i32; 16], cand: &[i32; 16]) {
    for l in 0..16 {
        let t = cand[l];
        if t >= 0 && (earliest[l] < 0 || t < earliest[l]) {
            earliest[l] = t;
        }
    }
}

/// Fold a 32-cell bitmap (`bit = 2 * lane + row`) into a 16-lane bitmap (`bit = lane`).
#[inline]
fn cell_mask32_to_lane_mask16(cell_mask32: u32) -> u16 {
    let mut lanes: u16 = 0;
    for lane in 0..16usize {
        if (cell_mask32 & (0b11u32 << (lane * 2))) != 0 {
            lanes |= 1u16 << lane;
        }
    }
    lanes
}

fn validate_config(cfg: &JudgeConfig) -> ChuniResult<()> {
    for (name, w) in [
        ("tap", &cfg.tap),
        ("ex_tap", &cfg.ex_tap),
        ("flick", &cfg.flick),
        ("hold", &cfg.hold),
        ("slide", &cfg.slide),
        ("air", &cfg.air),
        ("air_action", &cfg.air_action),
        ("air_hold", &cfg.air_hold),
        ("air_crush", &cfg.air_crush),
        ("mine", &cfg.mine),
    ] {
        if !w.justice_critical.is_finite()
            || !w.justice.is_finite()
            || !w.attack.is_finite()
            || !w.miss.is_finite()
            || w.justice_critical < 0.0
            || w.justice < 0.0
            || w.attack < 0.0
            || w.miss < 0.0
        {
            return Err(ChuniError::InvalidArg(format!(
                "judge window '{}' contains negative or non-finite values",
                name
            )));
        }
    }
    if !cfg.audio_offset_ms.is_finite()
        || !cfg.judge_offset_ms.is_finite()
        || !cfg.play_timing_offset_ms.is_finite()
        || !cfg.judge_timing_offset_ms.is_finite()
    {
        return Err(ChuniError::InvalidArg(
            "timing offsets must be finite".to_string(),
        ));
    }
    Ok(())
}

/// Map `[lane - pad, lane + width + pad)` onto a 32-bit `slider_mask32` (`0b11 << (2 * l)`).
fn lane_mask32_with_pad(lane: f64, width: f64, pad: f64) -> u32 {
    let p = pad.max(0.0);
    let start_lane = ((lane - p).floor() as i32).clamp(0, 16);
    let end_lane = ((lane + width.max(0.0) + p).ceil() as i32).clamp(0, 16);
    if start_lane >= end_lane {
        return 0;
    }
    let mut mask = 0u32;
    for l in start_lane..end_lane {
        mask |= 0b11u32 << (l * 2);
    }
    mask
}

/// Map `[lane, lane + width)` on the 16-lane × 2-vertical-row slider (`cell = 2 * lane + row`,
/// `row 0` = upper half, `row 1` = lower half) to a 32-bit `slider_mask32` bitmask.
///
/// Horizontal expansion `pad = tol_half_units * 0.5` is applied in 16-lane coordinates first,
/// and **both** vertical row bits (`0b11 << (2 * l)`) are activated for every covered lane.
pub fn lane_mask32(lane: f64, width: f64, tol_half_units: i32) -> u32 {
    let pad = (tol_half_units.max(0) as f64) * 0.5;
    lane_mask32_with_pad(lane, width, pad)
}

/// Interpolate `(lane, width)` along a piecewise-linear path slice at `time_ms`.
fn interpolate_path_slice(
    path: &[PathControlPoint],
    base_lane: f64,
    base_width: f64,
    time_ms: f64,
) -> (f64, f64) {
    if path.is_empty() {
        return (base_lane, base_width);
    }
    if time_ms <= path[0].time_ms {
        return (path[0].lane, path[0].width);
    }
    let last = &path[path.len() - 1];
    if time_ms >= last.time_ms {
        return (last.lane, last.width);
    }

    let idx = path.partition_point(|p| p.time_ms <= time_ms);
    if idx == 0 {
        return (path[0].lane, path[0].width);
    }
    let p0 = &path[idx - 1];
    let p1 = &path[idx];
    let dt = p1.time_ms - p0.time_ms;
    if dt.abs() < 1e-9 {
        return (p1.lane, p1.width);
    }
    let u = ((time_ms - p0.time_ms) / dt).clamp(0.0, 1.0);
    let lane = p0.lane + (p1.lane - p0.lane) * u;
    let width = p0.width + (p1.width - p0.width) * u;
    (lane, width)
}

/// Interpolate `(lane, width)` along a Slide/Hold path at `time_ms`.
pub fn interpolate_path(note: &NoteEvent, time_ms: f64) -> (f64, f64) {
    interpolate_path_slice(&note.path, note.lane as f64, note.width as f64, time_ms)
}

#[cfg(test)]
mod tests {
    use super::*;
    use chuni_types::JudgeGrade;

    fn mk_note(id: u32, kind: NoteKind, time_ms: f64, lane: i32, width: i32) -> NoteEvent {
        NoteEvent {
            id,
            kind,
            time_ms,
            end_time_ms: time_ms,
            lane,
            width,
            ..NoteEvent::default()
        }
    }

    fn mk_chart(notes: Vec<NoteEvent>, duration_ms: f64) -> CompiledChart {
        CompiledChart {
            meta: ChartMeta {
                music_id: 99,
                diff_idx: 3,
                constant: 14.0,
                duration_ms,
                ..ChartMeta::default()
            },
            notes,
            ..CompiledChart::default()
        }
    }

    #[test]
    fn catchup_holds_prev_mask_and_triggers_only_on_final_substep() {
        let notes = vec![
            mk_note(1, NoteKind::Mine, 250.0, 4, 2),
            mk_note(2, NoteKind::Tap, 500.0, 4, 2),
        ];
        // Case A: prev_mask = 0 from t=0 -> t=500 with press on lane 4:
        // Mine at 250ms stays untouched (JHV) and Tap at 500ms hits JHV on final substep!
        {
            let mut sess = JudgeSession::new(mk_chart(notes.clone(), 600.0), JudgeConfig::default()).unwrap();
            assert!(sess.step(0.0, 0, 0, 0).events.is_empty());
            let out = sess.step(500.0, lane_mask32(4.0, 2.0, 0), 0, 0);
            assert_eq!(out.events.len(), 2);
            assert_eq!(out.events[0].note_id, 1);
            assert_eq!(out.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(out.events[0].is_heaven);
            assert_eq!(out.events[1].note_id, 2);
            assert_eq!(out.events[1].grade, JudgeGrade::JusticeCritical);
            assert!(out.events[1].is_heaven);
            assert_eq!(out.completed_note_ids, vec![1, 2]);
        }

        // Case B: prev_mask = lane 4 held from t=0 -> t=500 released:
        // Intermediate catch-up substeps hold lane 4 across Mine at 250ms -> explodes MISS!
        {
            let mut sess = JudgeSession::new(mk_chart(notes, 600.0), JudgeConfig::default()).unwrap();
            sess.step(0.0, lane_mask32(4.0, 2.0, 0), 0, 0);
            let out = sess.step(500.0, 0, 0, 0);
            assert!(
                out.events
                    .iter()
                    .any(|e| e.note_id == 1 && e.grade == JudgeGrade::Miss),
                "Mine must integrate held prev_mask across catch-up substeps and explode"
            );
        }
    }

    #[test]
    fn timing_a_b_difficulty_hard_and_autoplay_native() {
        // 1. DIFF=3 (MASTER) uses TAP.HARD (±5F = ±83.33ms): -90ms is outside window!
        {
            let notes = vec![mk_note(1, NoteKind::Tap, 1000.0, 0, 4)];
            let mut cfg = JudgeConfig::default();
            cfg.diff_idx = 3;
            let mut sess = JudgeSession::new(mk_chart(notes, 1500.0), cfg).unwrap();
            assert!(sess.step(910.0, lane_mask32(0.0, 4.0, 0), 0, 0).events.is_empty());
            sess.step(920.0, 0, 0, 0);
            let o = sess.step(925.0, lane_mask32(0.0, 4.0, 0), 0, 0); // -75ms inside -83.33ms
            assert_eq!(o.events.len(), 1);
            assert_eq!(o.events[0].grade, JudgeGrade::Attack);
            assert!(o.events[0].is_fast);
        }

        // 2. Timing A (+16.667ms) & Timing B (+16.667ms) shift judgement center to +33.333ms
        {
            let notes = vec![mk_note(1, NoteKind::Tap, 1000.0, 0, 4)];
            let mut cfg = JudgeConfig::default();
            cfg.play_timing_offset_ms = 1000.0 / 60.0;
            cfg.judge_timing_offset_ms = 1000.0 / 60.0;
            let mut sess = JudgeSession::new(mk_chart(notes, 1500.0), cfg).unwrap();
            let o = sess.step(1000.0 + 2000.0 / 60.0, lane_mask32(0.0, 4.0, 0), 0, 0);
            assert_eq!(o.events.len(), 1);
            assert!(o.events[0].is_heaven);
            assert!(o.events[0].delta_ms.abs() < 1e-6);
        }

        // 3. Built-in AutoPlay commits JHV at -0.5F + TimingB -> 1,010,000 AJC
        {
            let notes = vec![
                mk_note(1, NoteKind::Tap, 1000.0, 0, 4),
                mk_note(2, NoteKind::ExTap, 1200.0, 4, 4),
                mk_note(3, NoteKind::Flick, 1400.0, 8, 4),
                mk_note(4, NoteKind::Mine, 1600.0, 12, 4),
            ];
            let mut cfg = JudgeConfig::default();
            cfg.auto_play = true;
            let mut sess = JudgeSession::new(mk_chart(notes, 1800.0), cfg).unwrap();
            sess.step(0.0, 0, 0, 0);
            let out = sess.step(1800.0, 0, 0, 0);
            assert!(out.is_finished);
            let res = sess.result();
            assert_eq!(res.score, 1_010_000);
            assert_eq!(res.justice_heaven, 4);
            assert_eq!(res.heaven_combo, 4);
            assert!(res.is_all_justice_critical);
            assert_eq!(res.fast_count, 0);
            assert_eq!(res.late_count, 0);
        }
    }

    #[test]
    fn flick_pass1_blocks_later_overlapping_tap() {
        // Flick at 1000ms (lane 4..6) followed by Tap at 1050ms (lane 4..6):
        // At 1020ms, both are in CUT window (±2F); single tap on lane 4 MUST hit Flick Stage 1 and NOT steal Tap!
        let notes = vec![
            mk_note(1, NoteKind::Flick, 1000.0, 4, 2),
            mk_note(2, NoteKind::Tap, 1050.0, 4, 2),
        ];
        let mut sess = JudgeSession::new(mk_chart(notes, 1500.0), JudgeConfig::default()).unwrap();
        let m4 = 1u32 << (4 * 2);
        let o1 = sess.step(1020.0, m4, 0, 0);
        assert_eq!(o1.events.len(), 1);
        assert_eq!(o1.events[0].note_id, 1);
        assert_eq!(o1.events[0].sfx_stage, 1);
        assert_eq!(o1.combo, 0, "Stage 1 must not score or trigger Tap 2");
        assert_eq!(sess.result().max_combo, 0, "Stage 1 must not increment max_combo");

        // Next substep at 1030ms: Flick is state==1 (no longer blocks Pass 1), moving to lane 5 completes Flick AND hits Tap 2!
        let m5 = 1u32 << (5 * 2);
        let o2 = sess.step(1030.0, m5, 0, 0);
        assert!(o2.events.iter().any(|e| e.note_id == 1 && e.sfx_stage == 2 && e.is_heaven));
        assert!(o2.events.iter().any(|e| e.note_id == 2 && e.is_heaven));
        assert_eq!(sess.result().score, 1_010_000);
    }
}
