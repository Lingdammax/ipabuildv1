use crate::rating::{calc_rank, calc_single_rating};
use chuni_types::{
    ChartMeta, ChuniError, ChuniResult, CompiledChart, JudgeConfig, JudgeEvent, JudgeGrade,
    JudgeWindowMs, NoteEvent, NoteKind, PathControlPoint, SessionResult, SessionStepOutput,
};

/// Authentic CHUNITHM arcade `JudgeTiming.ini` frame unit (`1.0 F @ 60Hz = 2.0 F @ 120Hz = 16.666667 ms`).
const FRAME_MS_60: f64 = 1000.0 / 60.0;
/// `[TAP.*]` `FAST_JHV` / `LATE_JHV` center deadband (`±1.0 F @ 60Hz = ±2.0 F @ 120Hz = ±16.666667 ms`).
const JHV_TAP_MS: f64 = FRAME_MS_60;
/// `[KEEP]` / `[AIRHOLD]` evaluation offset (`-0.5 F @ 60Hz = -1.0 F @ 120Hz = -8.333333 ms`).
const KEEP_OFFSET_MS: f64 = -0.5 * FRAME_MS_60;
/// `[TAP.*]` / `[EXT.*]` `FAST_FIX = -2.0 F`, `LATE_FIX = +2.0 F` (`33.333333 ms`) — guarantees
/// `JUSTICE CRITICAL` is never compressed by `CUT=1` / `MINIMALIZE=1` overlap clipping (`0x00c3cc69`).
const FAST_LATE_FIX_MAG_MS: f64 = 2.0 * FRAME_MS_60;
/// `[FLICK]` Stage 1 tap-only fallback window (`±6.0 F @ 60Hz = ±100.0 ms`).
const FLICK_STAGE1_TAP_WINDOW_MS: f64 = 6.0 * FRAME_MS_60;
/// `[FLICK]` Stage 2 minimum cross-frame centroid displacement (`1.0` lane, `0x00c44800`).
const FLICK_MIN_CENTROID_DISP: f64 = 1.0;
/// Authentic CHUNITHM arcade `[MINE]` active hit window: `IN = -2.1 F @ 60Hz (-35.0 ms)`, `OUT = +1.0 F @ 60Hz (+16.666667 ms)`.
const MINE_EARLY_WINDOW_MS: f64 = 2.1 * FRAME_MS_60;
const MINE_LATE_WINDOW_MS: f64 = 1.0 * FRAME_MS_60;
/// Post-Hold/Slide tail release immunity window against Damage/Mine notes (`50.0 ms`).
const MINE_POST_HOLD_IMMUNITY_MS: f64 = 50.0;

/// Per-lane clipped tap timing window (signed ms relative to `target_ms`), matching
/// `chusanApp.exe` `JudgeTapChecker::LaneWindow[16]` (`0x00c3c970..0x00c3cd76`).
#[derive(Debug, Clone, Copy)]
struct LaneTapWindow {
    fast_mis: f64,
    fast_atk: f64,
    fast_jus: f64,
    fast_jcr: f64,
    late_jcr: f64,
    late_jus: f64,
    late_atk: f64,
    late_mis: f64,
}

#[derive(Debug, Clone)]
struct GroundLongSpan {
    note_id: u32,
    is_slide: bool,
    start_ms: f64,
    end_ms: f64,
    base_lane: f64,
    base_width: f64,
    path: Vec<PathControlPoint>,
    tail_exact_mask32: u32,
    last_held_ms: f64,
    prev_last_held_ms: f64,
}

impl GroundLongSpan {
    fn sample_lane_width(&self, time_ms: f64) -> (f64, f64) {
        interpolate_path_slice(&self.path, self.base_lane, self.base_width, time_ms)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum JudgeUnitKind {
    TapHead,
    ExTapHead,
    FlickHead,
    Mine,
    HoldHead,
    HoldTick,
    SlideHead,
    ExSlideHead,
    SlideTick,
    AirUp,
    AirDown,
    AirHoldTick,
    AirAction,
    AirCrush,
}

#[derive(Debug, Clone)]
struct JudgeUnit {
    note_id: u32,
    note_kind: NoteKind,
    unit_kind: JudgeUnitKind,
    target_ms: f64,
    lane: f64,
    width: f64,
    weight_x100: u64,
    judged: bool,
    parent_is_flick_or_slide: bool,
    span_index: Option<usize>,
    /// Authentic `0x011f0cd0` + `0x00c3cc69` per-lane clipped windows (`CUT=1` ground heads only).
    lane_windows: Option<Box<[LaneTapWindow; 16]>>,
    /// Maximum `late_mis` across this unit's exact covered lanes (for timeout auto-miss).
    max_late_mis: f64,
    /// Authentic `0x00c44650..0x00c44b90` 2-stage Flick cross-frame centroid tracking state.
    flick_touched: bool,
    flick_tap_fallback: bool,
    flick_min_centroid: f64,
    flick_max_centroid: f64,
    flick_last_active16: u16,
    flick_slashed_early: bool,
    flick_last_touch_delta_ms: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum SkillGaugeMode {
    Normal,
    Guard,
    Hard,
    Absolute,
}

impl SkillGaugeMode {
    fn parse(raw: &str) -> Self {
        match raw.trim().to_ascii_lowercase().as_str() {
            "guard" | "easy" | "recovery" => Self::Guard,
            "hard" | "danger" | "limit" => Self::Hard,
            "absolute" | "catastrophy" | "catastrophe" | "sudden_death" => Self::Absolute,
            _ => Self::Normal,
        }
    }

    fn initial_gauge(self) -> f64 {
        match self {
            Self::Normal | Self::Guard => 0.0,
            Self::Hard | Self::Absolute => 100.0,
        }
    }
}

/// Real-time 16-track touch (`slider_mask32`) and 6-zone IR air (`air_mask6`,
/// `air_motion`) judgement state machine for CHUNITHM charts.
#[derive(Debug, Clone)]
pub struct JudgeSession {
    chart_meta: ChartMeta,
    config: JudgeConfig,
    units: Vec<JudgeUnit>,
    total_notes: u32,
    total_weight_x100: u64,
    earned_score_x10000: u128,

    // Input state
    prev_slider_mask32: u32,
    prev_air_mask6: u8,
    last_air_present_ms: f64,
    has_stepped: bool,
    last_now_ms: f64,

    // Long note sustain spans (`[KEEP]` + post-tail Mine immunity)
    hold_slide_spans: Vec<GroundLongSpan>,

    // Counters
    judged_count: u32,
    justice_critical: u32,
    justice: u32,
    attack: u32,
    miss: u32,
    fast_count: u32,
    late_count: u32,
    combo: u32,
    max_combo: u32,

    // Gauge
    gauge_mode: SkillGaugeMode,
    gauge_value: f64,
    hard_failed: bool,
}

impl JudgeSession {
    /// Construct a new real-time judgement session from a compiled chart and judge config.
    pub fn new(chart: CompiledChart, config: JudgeConfig) -> ChuniResult<Self> {
        validate_config(&config)?;

        let hold_slide_spans: Vec<GroundLongSpan> = chart
            .notes
            .iter()
            .filter(|n| {
                matches!(n.kind, NoteKind::Hold | NoteKind::Slide)
                    && n.end_time_ms > n.time_ms + 0.5
            })
            .map(|n| {
                let (tail_lane, tail_width) = interpolate_path(n, n.end_time_ms);
                let tail_exact_mask32 = lane_mask32(tail_lane, tail_width.max(1.0), 0);
                GroundLongSpan {
                    note_id: n.id,
                    is_slide: n.kind == NoteKind::Slide,
                    start_ms: n.time_ms,
                    end_ms: n.end_time_ms,
                    base_lane: n.lane as f64,
                    base_width: n.width.max(1) as f64,
                    path: n.path.clone(),
                    tail_exact_mask32,
                    last_held_ms: f64::NEG_INFINITY,
                    prev_last_held_ms: f64::NEG_INFINITY,
                }
            })
            .collect();

        let mut units = expand_chart_to_units(&chart.notes, &hold_slide_spans);
        units.sort_by(|a, b| {
            a.target_ms
                .total_cmp(&b.target_ms)
                .then_with(|| a.note_id.cmp(&b.note_id))
        });

        // Authentic `chusanApp.exe` `0x011f0cd0..0x011f11eb` + `0x00c3cc69..0x00c3cd56`:
        // precompute static exact-overlap `CUT=1` midpoint clipping & `MINIMALIZE=1` propagation.
        precompute_cut_minimalize_windows(&mut units, &config);

        let total_notes = units.len() as u32;
        let total_weight_x100: u64 = units.iter().map(|u| u.weight_x100).sum();
        let gauge_mode = SkillGaugeMode::parse(&config.skill_gauge_mode);
        let gauge_value = gauge_mode.initial_gauge();

        Ok(Self {
            chart_meta: chart.meta,
            config,
            units,
            total_notes,
            total_weight_x100,
            earned_score_x10000: 0,
            prev_slider_mask32: 0,
            prev_air_mask6: 0,
            last_air_present_ms: f64::NEG_INFINITY,
            has_stepped: false,
            last_now_ms: f64::NEG_INFINITY,
            hold_slide_spans,
            judged_count: 0,
            justice_critical: 0,
            justice: 0,
            attack: 0,
            miss: 0,
            fast_count: 0,
            late_count: 0,
            combo: 0,
            max_combo: 0,
            gauge_mode,
            gauge_value,
            hard_failed: false,
        })
    }

    pub fn total_notes(&self) -> u32 {
        self.total_notes
    }

    pub fn config(&self) -> &JudgeConfig {
        &self.config
    }

    pub fn chart_meta(&self) -> &ChartMeta {
        &self.chart_meta
    }

    /// Advance the judgement state machine to timestamp `now_ms` with the current
    /// 32-cell ground touch bitmask, 6-layer air IR bitmask, and air motion
    /// (`+1` wave up, `-1` wave down, `0` still).
    pub fn step(
        &mut self,
        now_ms: f64,
        slider_mask32: u32,
        air_mask6: u8,
        air_motion: i8,
    ) -> SessionStepOutput {
        let now_ms = if now_ms.is_finite() { now_ms } else { 0.0 };
        let eff_now_ms = now_ms - self.config.judge_offset_ms;
        let air6 = air_mask6 & 0x3F;

        let prev_slider = if self.has_stepped {
            self.prev_slider_mask32
        } else {
            0
        };
        let prev_air = if self.has_stepped {
            self.prev_air_mask6
        } else {
            0
        };

        let current_lane_mask16 = slider_mask32_to_lane_mask16(slider_mask32);
        let rising_slider = slider_mask32 & !prev_slider;
        // Authentic `chusanApp.exe` `0x00c52440`:
        // `laneTrigger[x] = cellTrigger[x, 0] || cellTrigger[x, 1]`
        // (preserves authentic cross-cell scrubbing `こすり` and same-lane upper/lower split `上下分割`).
        let lane_trigger16 = slider_mask32_to_lane_mask16(rising_slider);
        let tol = self.config.lane_tolerance_half_units.max(0);

        let air_up_triggered = air_motion > 0
            || (air_motion == 0
                && air6 != 0
                && highest_air_layer(air6) > highest_air_layer(prev_air));
        let air_down_triggered = air_motion < 0
            || (air_motion == 0
                && prev_air != 0
                && (air6 == 0 || highest_air_layer(air6) < highest_air_layer(prev_air)));
        let air_action_triggered = air_motion != 0 || (air6 != prev_air && (air6 | prev_air) != 0);
        let air_present = air6 != 0 || air_motion != 0;

        let prev_air_present_ms = self.last_air_present_ms;
        if air_present {
            self.last_air_present_ms = eff_now_ms;
        }

        // Update `[KEEP]` continuous hold timestamps (`last_held_ms`) using authentic widths
        // (exact width for `Hold`, `[SLIDE.01..03] +0.9` / `[SLIDE.04..16] +0.0` for `Slide`)
        // and 50ms post-Hold/Slide tail release immunity mask for Mines.
        let keep_tail_pad = self
            .config
            .hold
            .attack
            .max(self.config.slide.attack)
            .max(150.0);
        let head_lead_pad = self.config.tap.attack.max(self.config.ex_tap.attack).max(100.0);
        let mut mine_immune_mask32: u32 = 0;
        for span in &mut self.hold_slide_spans {
            span.prev_last_held_ms = span.last_held_ms;
            if eff_now_ms >= span.start_ms - head_lead_pad - 10.0
                && eff_now_ms <= span.end_ms + keep_tail_pad + 10.0
            {
                let (cur_lane, cur_width) = span.sample_lane_width(eff_now_ms);
                let span_mask = if span.is_slide {
                    slide_body_mask32(cur_lane, cur_width, tol)
                } else {
                    lane_mask32(cur_lane, cur_width.max(1.0), tol)
                };
                if (slider_mask32 & span_mask) != 0 {
                    span.last_held_ms = eff_now_ms;
                }
            }
            if eff_now_ms >= span.end_ms - 1.0
                && eff_now_ms <= span.end_ms + MINE_POST_HOLD_IMMUNITY_MS
            {
                mine_immune_mask32 |= span.tail_exact_mask32;
            }
        }

        let mut events = Vec::new();

        let mut air_up_consumed_time: Option<f64> = None;
        let mut air_down_consumed_time: Option<f64> = None;
        let mut air_action_consumed_time: Option<f64> = None;

        // 1. Timeout auto-miss, sustain `[KEEP]`/`[AIRHOLD]` timeout resolution, Flick tap-only
        // fallback (`LATE ATTACK`), and passive mine avoidance for units strictly past late bound.
        for idx in 0..self.units.len() {
            if self.units[idx].judged {
                continue;
            }
            let unit_kind = self.units[idx].unit_kind;
            let target_ms = self.units[idx].target_ms;
            let parent_is_flick_or_slide = self.units[idx].parent_is_flick_or_slide;
            let span_index = self.units[idx].span_index;
            let delta_ms = eff_now_ms - target_ms;
            let win = self.window_for(unit_kind);

            match unit_kind {
                JudgeUnitKind::TapHead
                | JudgeUnitKind::ExTapHead
                | JudgeUnitKind::HoldHead
                | JudgeUnitKind::SlideHead
                | JudgeUnitKind::ExSlideHead => {
                    if delta_ms > self.units[idx].max_late_mis {
                        let ev = self.commit_judgement(idx, JudgeGrade::Miss, delta_ms, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::Mine => {
                    let (_, late_bound) = mine_bounds(&win);
                    if delta_ms > late_bound {
                        // Passed the tight `[MINE]` window untouched -> Justice Critical (+1 unit, 101%)!
                        let ev =
                            self.commit_judgement(idx, JudgeGrade::JusticeCritical, 0.0, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::FlickHead => {
                    let late_timeout = win.miss.max(win.justice);
                    if delta_ms > late_timeout {
                        let slashed_early = self.units[idx].flick_slashed_early;
                        let tap_fallback = self.units[idx].flick_tap_fallback;
                        let last_dt = self.units[idx].flick_last_touch_delta_ms;
                        let ev = if slashed_early {
                            self.commit_judgement(idx, JudgeGrade::Justice, last_dt, eff_now_ms)
                        } else if tap_fallback {
                            // `[FLICK.TAP]` tap-only fallback without lateral slash -> LATE ATTACK.
                            self.commit_judgement(idx, JudgeGrade::Attack, late_timeout, eff_now_ms)
                        } else {
                            self.commit_judgement(idx, JudgeGrade::Miss, delta_ms, eff_now_ms)
                        };
                        events.push(ev);
                    }
                }
                JudgeUnitKind::HoldTick | JudgeUnitKind::SlideTick => {
                    let eff_tick_ms = target_ms + KEEP_OFFSET_MS;
                    let keep_jcr = win.justice_critical;
                    let keep_jus = win.justice;
                    let keep_atk = win.attack.max(win.miss);
                    if eff_now_ms > eff_tick_ms + keep_atk {
                        let last_held = span_index
                            .and_then(|si| self.hold_slide_spans.get(si))
                            .map(|s| s.last_held_ms)
                            .unwrap_or(f64::NEG_INFINITY);
                        let grade = classify_keep_timeout(
                            eff_tick_ms,
                            last_held,
                            keep_jcr,
                            keep_jus,
                            keep_atk,
                        );
                        let ev = self.commit_judgement(idx, grade, 0.0, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirHoldTick => {
                    let eff_tick_ms = target_ms + KEEP_OFFSET_MS;
                    let keep_jcr = win.justice_critical;
                    let keep_jus = win.justice;
                    let keep_atk = win.attack.max(win.miss);
                    if eff_now_ms > eff_tick_ms + keep_atk {
                        let grade = classify_keep_timeout(
                            eff_tick_ms,
                            self.last_air_present_ms,
                            keep_jcr,
                            keep_jus,
                            keep_atk,
                        );
                        let ev = self.commit_judgement(idx, grade, 0.0, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirUp => {
                    let (_, _, _, _, late_atk) = self.air_up_bounds(parent_is_flick_or_slide);
                    if delta_ms > late_atk {
                        let ev = self.commit_judgement(idx, JudgeGrade::Miss, delta_ms, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirDown => {
                    let (_, _, _, _, _, late_atk) = self.air_down_bounds(parent_is_flick_or_slide);
                    if delta_ms > late_atk {
                        let ev = self.commit_judgement(idx, JudgeGrade::Miss, delta_ms, eff_now_ms);
                        events.push(ev);
                    }
                }
                _ => {
                    if delta_ms > win.miss {
                        let ev = self.commit_judgement(idx, JudgeGrade::Miss, delta_ms, eff_now_ms);
                        events.push(ev);
                    }
                }
            }
        }

        // 2a. Authentic `NotesManager::updateJudge` Pass 1 (`0x00b444d0..0x00b44564`):
        // freeze `earliest_target_ms_per_lane[0..15]` across all active `CUT=1` ground head notes
        // using exact lane bounds (`tol = 0`) and each note's clipped per-lane windows.
        // Strictly frozen for the entire frame so one lane trigger NEVER double-hits consecutive notes!
        let mut earliest_target_ms_per_lane: [f64; 16] = [f64::INFINITY; 16];
        for u in &self.units {
            if u.judged {
                continue;
            }
            let Some(ref lane_wins) = u.lane_windows else {
                continue;
            };
            let delta_ms = eff_now_ms - u.target_ms;
            let (start_lane, end_lane) = exact_lane_bounds(u.lane, u.width);
            for l in start_lane..=end_lane {
                let lw = &lane_wins[l];
                if delta_ms >= lw.fast_mis && delta_ms <= lw.late_mis {
                    if u.target_ms < earliest_target_ms_per_lane[l] {
                        earliest_target_ms_per_lane[l] = u.target_ms;
                    }
                }
            }
        }

        // 2b. Authentic `NotesBase::judgeTap` Pass 2 (`0x00b44580` -> `0x00c3f0a0`):
        // evaluate `TapHead`, `ExTapHead` (`CharaTapNote`), `HoldHead`, `SlideHead`, `ExSlideHead`
        // strictly via `lane_trigger16` rising edges on exact covered lanes (`tol = 0`) against
        // the frozen `earliest_target_ms_per_lane[0..15]`.
        let mut pass1_claimed_lanes16: u16 = 0;
        if lane_trigger16 != 0 {
            for idx in 0..self.units.len() {
                if self.units[idx].judged {
                    continue;
                }
                let unit_kind = self.units[idx].unit_kind;
                let Some(lane_wins) = self.units[idx].lane_windows.as_deref().copied() else {
                    continue;
                };
                let target_ms = self.units[idx].target_ms;
                let delta_ms = eff_now_ms - target_ms;
                let is_ex = matches!(
                    unit_kind,
                    JudgeUnitKind::ExTapHead | JudgeUnitKind::ExSlideHead
                );
                let (start_lane, end_lane) =
                    exact_lane_bounds(self.units[idx].lane, self.units[idx].width);

                let mut best_grade: Option<JudgeGrade> = None;
                let mut matched_lanes16: u16 = 0;
                for l in start_lane..=end_lane {
                    let lane_bit = 1u16 << l;
                    if (lane_trigger16 & lane_bit) == 0 {
                        continue;
                    }
                    // Frozen per-lane earliest target check (`0x00c3f1b0`, <= 1ms for chord sharing).
                    let earliest = earliest_target_ms_per_lane[l];
                    if !earliest.is_finite() || (target_ms - earliest).abs() > 1.0 {
                        continue;
                    }
                    if let Some(grade) = classify_lane_window(delta_ms, &lane_wins[l], is_ex) {
                        matched_lanes16 |= lane_bit;
                        best_grade = match best_grade {
                            None => Some(grade),
                            Some(prev) => {
                                if grade_rank(grade) > grade_rank(prev) {
                                    Some(grade)
                                } else {
                                    Some(prev)
                                }
                            }
                        };
                    }
                }

                if let Some(grade) = best_grade {
                    pass1_claimed_lanes16 |= matched_lanes16;
                    let report_delta = if is_ex { 0.0 } else { delta_ms };
                    let ev = self.commit_judgement(idx, grade, report_delta, eff_now_ms);
                    events.push(ev);
                }
            }
        }

        // 2c. Optional non-arcade neighbor-tolerance fallback (ONLY when caller explicitly
        // overrides `lane_tolerance_half_units > 0`; arcade default is `0`!)
        let pass2_trigger16 = lane_trigger16 & !pass1_claimed_lanes16;
        if tol > 0 && pass2_trigger16 != 0 {
            let mut pass2_earliest_per_lane: [f64; 16] = [f64::INFINITY; 16];
            for u in &self.units {
                if u.judged {
                    continue;
                }
                let Some(ref lane_wins) = u.lane_windows else {
                    continue;
                };
                let delta_ms = eff_now_ms - u.target_ms;
                let (exact_s, exact_e) = exact_lane_bounds(u.lane, u.width);
                let exp_mask16 = slider_mask32_to_lane_mask16(lane_mask32(u.lane, u.width, tol));
                for l in 0..16usize {
                    if (exp_mask16 & (1u16 << l)) == 0 {
                        continue;
                    }
                    let ref_l = l.clamp(exact_s, exact_e);
                    let lw = &lane_wins[ref_l];
                    if delta_ms >= lw.fast_mis && delta_ms <= lw.late_mis {
                        if u.target_ms < pass2_earliest_per_lane[l] {
                            pass2_earliest_per_lane[l] = u.target_ms;
                        }
                    }
                }
            }

            for idx in 0..self.units.len() {
                if self.units[idx].judged {
                    continue;
                }
                let unit_kind = self.units[idx].unit_kind;
                let Some(lane_wins) = self.units[idx].lane_windows.as_deref().copied() else {
                    continue;
                };
                let target_ms = self.units[idx].target_ms;
                let delta_ms = eff_now_ms - target_ms;
                let is_ex = matches!(
                    unit_kind,
                    JudgeUnitKind::ExTapHead | JudgeUnitKind::ExSlideHead
                );
                let (exact_s, exact_e) =
                    exact_lane_bounds(self.units[idx].lane, self.units[idx].width);
                let exp_mask16 = slider_mask32_to_lane_mask16(lane_mask32(
                    self.units[idx].lane,
                    self.units[idx].width,
                    tol,
                ));
                let hit_lanes16 = pass2_trigger16 & exp_mask16;
                if hit_lanes16 == 0 {
                    continue;
                }
                let mut best_grade: Option<JudgeGrade> = None;
                for l in 0..16usize {
                    if (hit_lanes16 & (1u16 << l)) == 0 {
                        continue;
                    }
                    let earliest = pass2_earliest_per_lane[l];
                    if !earliest.is_finite() || (target_ms - earliest).abs() > 1.0 {
                        continue;
                    }
                    let ref_l = l.clamp(exact_s, exact_e);
                    if let Some(grade) = classify_lane_window(delta_ms, &lane_wins[ref_l], is_ex) {
                        best_grade = match best_grade {
                            None => Some(grade),
                            Some(prev) => {
                                if grade_rank(grade) > grade_rank(prev) {
                                    Some(grade)
                                } else {
                                    Some(prev)
                                }
                            }
                        };
                    }
                }
                if let Some(grade) = best_grade {
                    let report_delta = if is_ex { 0.0 } else { delta_ms };
                    let ev = self.commit_judgement(idx, grade, report_delta, eff_now_ms);
                    events.push(ev);
                }
            }
        }

        // 2d. Non-CUT-1 ground & air notes: Flick (`CUT = 0`), HoldTick, SlideTick, Mine, Air*.
        for idx in 0..self.units.len() {
            if self.units[idx].judged {
                continue;
            }
            let unit_kind = self.units[idx].unit_kind;
            let target_ms = self.units[idx].target_ms;
            let lane = self.units[idx].lane;
            let width = self.units[idx].width;
            let parent_is_flick_or_slide = self.units[idx].parent_is_flick_or_slide;
            let span_index = self.units[idx].span_index;
            let delta_ms = eff_now_ms - target_ms;
            let win = self.window_for(unit_kind);

            match unit_kind {
                JudgeUnitKind::TapHead
                | JudgeUnitKind::ExTapHead
                | JudgeUnitKind::HoldHead
                | JudgeUnitKind::SlideHead
                | JudgeUnitKind::ExSlideHead => {
                    // Handled strictly via `lane_trigger16` in Pass 2b (and optional Pass 2c).
                    // Per `chusanApp.exe` `0x01915310` & `0x00c32c74`: zero stationary pre-held hit!
                }
                JudgeUnitKind::FlickHead => {
                    // Authentic 2-stage `FlickNote::judgeFlick` (`0x00c44650..0x00c44b90`):
                    // - `CUT = 0`: does NOT check `earliest_target_ms_per_lane` and does NOT steal Tap triggers;
                    // - Stage 1 (`0x00c4465f..0x00c446a9`): exact lane `[lane..lane+w-1]` `lane_trigger16`;
                    //   NEVER completes Stage 2 on the same single frame (`max_cx - min_cx == 0`);
                    // - Stage 2 (`0x00c44772..0x00c44a60`): cross-frame touch centroid displacement `>= 1.0`
                    //   lane across `[lane-1..lane+w]` (incl. outer-edge escape `lane 0 -> -0.5`, `lane 15 -> 16.5`);
                    // - Tap-only without lateral swipe resolves at timeout to `LATE ATTACK`.
                    let jcr_ms = win.justice_critical;
                    let jus_ms = win.justice.max(jcr_ms);
                    if delta_ms < -jus_ms || delta_ms > jus_ms {
                        continue;
                    }
                    let exact_span16 = lane_range_mask16(lane, width, 0);
                    let stage2_span16 = lane_range_mask16(lane, width, 1);
                    let active_stage2 = current_lane_mask16 & stage2_span16;
                    let trigger_exact = (lane_trigger16 & exact_span16) != 0;
                    let in_stage1_tap_window = delta_ms >= -FLICK_STAGE1_TAP_WINDOW_MS
                        && delta_ms <= FLICK_STAGE1_TAP_WINDOW_MS;

                    let slashed_now = {
                        let u = &mut self.units[idx];
                        if !u.flick_touched {
                            if trigger_exact && active_stage2 != 0 {
                                u.flick_touched = true;
                                if in_stage1_tap_window {
                                    u.flick_tap_fallback = true;
                                }
                                u.flick_last_touch_delta_ms = delta_ms;
                                let cx = compute_centroid_16(active_stage2).unwrap_or(lane + 0.5);
                                u.flick_min_centroid = cx;
                                u.flick_max_centroid = cx;
                                u.flick_last_active16 = active_stage2;
                            }
                            // Authentic `0x00c44800`: single-frame press has 0 cross-frame displacement.
                            false
                        } else if active_stage2 != 0 {
                            u.flick_last_touch_delta_ms = delta_ms;
                            if in_stage1_tap_window {
                                u.flick_tap_fallback = true;
                            }
                            let cx = compute_centroid_16(active_stage2).unwrap_or(lane + 0.5);
                            if u.flick_last_active16 == 0 {
                                // Re-touched after lifting: start tracking fresh continuous swipe.
                                u.flick_min_centroid = cx;
                                u.flick_max_centroid = cx;
                                u.flick_last_active16 = active_stage2;
                                false
                            } else {
                                if cx < u.flick_min_centroid {
                                    u.flick_min_centroid = cx;
                                }
                                if cx > u.flick_max_centroid {
                                    u.flick_max_centroid = cx;
                                }
                                u.flick_last_active16 = active_stage2;
                                (u.flick_max_centroid - u.flick_min_centroid)
                                    >= FLICK_MIN_CENTROID_DISP - 1e-6
                            }
                        } else {
                            // Finger left the Stage 2 region: check authentic outer-edge escape
                            // (`0x00c448db..0x00c44943`: lane 0 -> -0.5, lane 15 -> 16.5).
                            let mut escaped = false;
                            if lane <= 0.0 && u.flick_last_active16 == (1u16 << 0) {
                                if -0.5 < u.flick_min_centroid {
                                    u.flick_min_centroid = -0.5;
                                }
                                escaped = (u.flick_max_centroid - u.flick_min_centroid)
                                    >= FLICK_MIN_CENTROID_DISP - 1e-6;
                            } else if lane + width >= 16.0 && u.flick_last_active16 == (1u16 << 15) {
                                if 16.5 > u.flick_max_centroid {
                                    u.flick_max_centroid = 16.5;
                                }
                                escaped = (u.flick_max_centroid - u.flick_min_centroid)
                                    >= FLICK_MIN_CENTROID_DISP - 1e-6;
                            }
                            u.flick_last_active16 = 0;
                            escaped
                        }
                    };

                    if delta_ms < -jcr_ms {
                        if slashed_now {
                            self.units[idx].flick_slashed_early = true;
                        }
                        if self.units[idx].flick_slashed_early && active_stage2 == 0 {
                            // Early swipe lifted completely before `-5F (-83.33ms)` -> FAST JUSTICE.
                            let last_dt = self.units[idx].flick_last_touch_delta_ms;
                            let ev =
                                self.commit_judgement(idx, JudgeGrade::Justice, last_dt, eff_now_ms);
                            events.push(ev);
                        }
                    } else if slashed_now
                        || (self.units[idx].flick_slashed_early && active_stage2 != 0)
                    {
                        if delta_ms <= jcr_ms {
                            // Inside `[-5F, +5F]` (`JHV == JCR`) -> JCR with zero FAST/LATE!
                            let ev = self.commit_judgement(
                                idx,
                                JudgeGrade::JusticeCritical,
                                0.0,
                                eff_now_ms,
                            );
                            events.push(ev);
                        } else {
                            let ev = self.commit_judgement(
                                idx,
                                JudgeGrade::Justice,
                                delta_ms,
                                eff_now_ms,
                            );
                            events.push(ev);
                        }
                    } else if self.units[idx].flick_slashed_early && active_stage2 == 0 {
                        let last_dt = self.units[idx].flick_last_touch_delta_ms;
                        let ev =
                            self.commit_judgement(idx, JudgeGrade::Justice, last_dt, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::HoldTick | JudgeUnitKind::SlideTick => {
                    // Authentic `[KEEP]` 4-tier sustain tick (`OFFSET = -8.333ms`, `50/100/150ms`),
                    // supporting pre-tick release grace, late re-catch, and zero FAST/LATE.
                    // Authentic widths: exact for `HoldTick`, `[SLIDE.01..03] +0.9` / `[SLIDE.04..16] +0.0` for `SlideTick`.
                    let eff_tick_ms = target_ms + KEEP_OFFSET_MS;
                    if eff_now_ms < eff_tick_ms {
                        continue;
                    }
                    let keep_jcr = win.justice_critical;
                    let keep_jus = win.justice;
                    let keep_atk = win.attack.max(win.miss);
                    let mask = if unit_kind == JudgeUnitKind::SlideTick {
                        slide_body_mask32(lane, width, tol)
                    } else {
                        lane_mask32(lane, width, tol)
                    };
                    let is_touching_now = (slider_mask32 & mask) != 0;
                    let (last_held, prev_last_held) = span_index
                        .and_then(|si| self.hold_slide_spans.get(si))
                        .map(|s| (s.last_held_ms, s.prev_last_held_ms))
                        .unwrap_or((f64::NEG_INFINITY, f64::NEG_INFINITY));

                    if is_touching_now {
                        let late_dt = eff_now_ms - eff_tick_ms;
                        let pre_gap = if prev_last_held <= eff_tick_ms {
                            eff_tick_ms - prev_last_held
                        } else {
                            f64::INFINITY
                        };
                        let best_gap = late_dt.min(pre_gap);
                        let grade = classify_keep_gap(best_gap, keep_jcr, keep_jus, keep_atk);
                        let ev = self.commit_judgement(idx, grade, 0.0, eff_now_ms);
                        events.push(ev);
                    } else if last_held >= eff_tick_ms - keep_jcr {
                        // Released within `KEEP_JCR` (`50ms`) before `eff_tick_ms` -> immediate JCR!
                        let ev =
                            self.commit_judgement(idx, JudgeGrade::JusticeCritical, 0.0, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::Mine => {
                    // Authentic `[MINE]` active hit window `[-35.0ms, +16.667ms]` (`IN=-2.1F, OUT=+1.0F`),
                    // exact lane only (`tol = 0`), plus 50ms post-Hold/Slide release immunity!
                    let (early_bound, late_bound) = mine_bounds(&win);
                    let exact_mask = lane_mask32(lane, width, 0);
                    let effective_touched = (slider_mask32 & exact_mask) & !mine_immune_mask32;
                    if delta_ms >= -early_bound
                        && delta_ms <= late_bound
                        && effective_touched != 0
                    {
                        let ev = self.commit_judgement(idx, JudgeGrade::Miss, 0.0, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirUp => {
                    let (fast_jcr, fast_atk, late_jcr, late_jus, late_atk) =
                        self.air_up_bounds(parent_is_flick_or_slide);
                    if delta_ms < -fast_atk || delta_ms > late_atk {
                        continue;
                    }
                    let high_beam_held = air_motion >= 0
                        && (air6 & 0b11_0000) != 0
                        && delta_ms >= 0.0
                        && delta_ms <= late_jcr;
                    let can_use = (air_up_triggered || high_beam_held)
                        && air_up_consumed_time
                            .map(|t| (target_ms - t).abs() <= 1.0)
                            .unwrap_or(true);
                    if can_use {
                        let grade = if delta_ms >= -fast_jcr && delta_ms <= late_jcr {
                            JudgeGrade::JusticeCritical
                        } else if delta_ms < -fast_jcr {
                            JudgeGrade::Attack
                        } else if delta_ms <= late_jus {
                            JudgeGrade::Justice
                        } else {
                            JudgeGrade::Attack
                        };
                        let report_delta = if grade == JudgeGrade::JusticeCritical {
                            0.0
                        } else {
                            delta_ms
                        };
                        air_up_consumed_time = Some(target_ms);
                        let ev = self.commit_judgement(idx, grade, report_delta, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirDown => {
                    let (fast_jcr, fast_jus, fast_atk, late_jcr, late_jus, late_atk) =
                        self.air_down_bounds(parent_is_flick_or_slide);
                    if delta_ms < -fast_atk || delta_ms > late_atk {
                        continue;
                    }
                    let can_use = air_down_triggered
                        && air_down_consumed_time
                            .map(|t| (target_ms - t).abs() <= 1.0)
                            .unwrap_or(true);
                    if can_use {
                        let grade = if delta_ms >= -fast_jcr && delta_ms <= late_jcr {
                            JudgeGrade::JusticeCritical
                        } else if delta_ms >= -fast_jus && delta_ms <= late_jus {
                            JudgeGrade::Justice
                        } else {
                            JudgeGrade::Attack
                        };
                        let report_delta = if grade == JudgeGrade::JusticeCritical {
                            0.0
                        } else {
                            delta_ms
                        };
                        air_down_consumed_time = Some(target_ms);
                        let ev = self.commit_judgement(idx, grade, report_delta, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirHoldTick => {
                    // Authentic `[AIRHOLD]` 4-tier sustain tick (`OFFSET = -8.333ms`, `200/400/600ms`),
                    // supporting pre-tick grace, late re-catch, and zero FAST/LATE.
                    let eff_tick_ms = target_ms + KEEP_OFFSET_MS;
                    if eff_now_ms < eff_tick_ms {
                        continue;
                    }
                    let keep_jcr = win.justice_critical;
                    let keep_jus = win.justice;
                    let keep_atk = win.attack.max(win.miss);
                    if air_present {
                        let late_dt = eff_now_ms - eff_tick_ms;
                        let pre_gap = if prev_air_present_ms <= eff_tick_ms {
                            eff_tick_ms - prev_air_present_ms
                        } else {
                            f64::INFINITY
                        };
                        let best_gap = late_dt.min(pre_gap);
                        let grade = classify_keep_gap(best_gap, keep_jcr, keep_jus, keep_atk);
                        let ev = self.commit_judgement(idx, grade, 0.0, eff_now_ms);
                        events.push(ev);
                    } else if self.last_air_present_ms >= eff_tick_ms - keep_jcr {
                        let ev =
                            self.commit_judgement(idx, JudgeGrade::JusticeCritical, 0.0, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirAction => {
                    if delta_ms < -win.attack || delta_ms > win.attack {
                        continue;
                    }
                    let motion_taken_by_earlier_air = air_up_consumed_time
                        .map(|t| (target_ms - t).abs() > 1.0)
                        .unwrap_or(false)
                        || air_down_consumed_time
                            .map(|t| (target_ms - t).abs() > 1.0)
                            .unwrap_or(false);
                    let can_use = air_action_triggered
                        && !motion_taken_by_earlier_air
                        && air_action_consumed_time
                            .map(|t| (target_ms - t).abs() <= 1.0)
                            .unwrap_or(true);
                    if can_use {
                        let grade = classify_delta(delta_ms, &win, false);
                        let report_delta = if grade == JudgeGrade::JusticeCritical {
                            0.0
                        } else {
                            delta_ms
                        };
                        air_action_consumed_time = Some(target_ms);
                        let ev = self.commit_judgement(idx, grade, report_delta, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirCrush => {
                    // Authentic `[AIR.LADDER]` symmetric `±266.667ms` (`±16F @ 60Hz`), ONLY JCR or MISS.
                    let bound = win.justice_critical.max(win.attack);
                    if delta_ms >= -bound && delta_ms <= bound && air_present {
                        let ev =
                            self.commit_judgement(idx, JudgeGrade::JusticeCritical, 0.0, eff_now_ms);
                        events.push(ev);
                    }
                }
            }
        }

        self.prev_slider_mask32 = slider_mask32;
        self.prev_air_mask6 = air6;
        self.has_stepped = true;
        self.last_now_ms = now_ms;

        SessionStepOutput {
            now_ms,
            score: self.current_score(),
            combo: self.combo,
            max_combo: self.max_combo,
            gauge_value: self.gauge_value,
            is_cleared: self.is_cleared(),
            is_finished: self.is_finished(now_ms),
            events,
        }
    }

    /// Snapshot the current/final play result, rank, FC/AJ flags, and single-chart rating.
    pub fn result(&self) -> SessionResult {
        let score = self.current_score();
        let all_judged = self.total_notes > 0 && self.judged_count == self.total_notes;
        let is_full_combo = all_judged && self.miss == 0;
        let is_all_justice = all_judged && self.miss == 0 && self.attack == 0;
        let rank = calc_rank(score).to_string();
        let single_rating = calc_single_rating(self.chart_meta.constant, score);

        SessionResult {
            music_id: self.chart_meta.music_id,
            diff_idx: self.chart_meta.diff_idx,
            constant: self.chart_meta.constant,
            score,
            max_combo: self.max_combo,
            total_notes: self.total_notes,
            justice_critical: self.justice_critical,
            justice: self.justice,
            attack: self.attack,
            miss: self.miss,
            fast_count: self.fast_count,
            late_count: self.late_count,
            gauge_value: self.gauge_value,
            is_cleared: self.is_cleared(),
            is_full_combo,
            is_all_justice,
            rank,
            single_rating,
        }
    }

    fn current_score(&self) -> u32 {
        if self.total_weight_x100 == 0 {
            return 0;
        }
        // Fast-path exact 1,010,000 for All Justice Critical.
        if self.total_notes > 0
            && self.judged_count == self.total_notes
            && self.justice_critical == self.total_notes
        {
            return 1_010_000;
        }
        // earned_score_x10000 = sum(weight_x100 * multiplier_x100)
        // score = floor(earned_score_x10000 * 10_000 / total_weight_x100)
        let scaled = (self.earned_score_x10000 * 10_000) / (self.total_weight_x100 as u128);
        (scaled as u32).min(1_010_000)
    }

    fn is_cleared(&self) -> bool {
        match self.gauge_mode {
            SkillGaugeMode::Normal | SkillGaugeMode::Guard => self.gauge_value >= 70.0,
            SkillGaugeMode::Hard | SkillGaugeMode::Absolute => {
                !self.hard_failed && self.gauge_value > 0.0
            }
        }
    }

    fn is_finished(&self, now_ms: f64) -> bool {
        if self.total_notes == 0 {
            return now_ms >= self.chart_meta.duration_ms;
        }
        self.judged_count == self.total_notes
            && (self.chart_meta.duration_ms <= 0.0 || now_ms >= self.chart_meta.duration_ms)
    }

    fn window_for(&self, kind: JudgeUnitKind) -> JudgeWindowMs {
        match kind {
            JudgeUnitKind::TapHead | JudgeUnitKind::HoldHead | JudgeUnitKind::SlideHead => {
                self.config.tap.clone()
            }
            JudgeUnitKind::ExTapHead | JudgeUnitKind::ExSlideHead => self.config.ex_tap.clone(),
            JudgeUnitKind::FlickHead => self.config.flick.clone(),
            JudgeUnitKind::Mine => self.config.mine.clone(),
            JudgeUnitKind::HoldTick => self.config.hold.clone(),
            JudgeUnitKind::SlideTick => self.config.slide.clone(),
            JudgeUnitKind::AirUp | JudgeUnitKind::AirDown => self.config.air.clone(),
            JudgeUnitKind::AirAction => self.config.air_action.clone(),
            JudgeUnitKind::AirHoldTick => self.config.air_hold.clone(),
            JudgeUnitKind::AirCrush => self.config.air_crush.clone(),
        }
    }

    /// Asymmetric `[AIR.TAPUP]` / `[AIR.FLICKUP]` window bounds (`P1-5`):
    /// returns `(fast_jcr, fast_atk, late_jcr, late_jus, late_atk)` in positive ms magnitudes.
    fn air_up_bounds(&self, parent_is_flick_or_slide: bool) -> (f64, f64, f64, f64, f64) {
        let win = &self.config.air;
        let extra_late = if parent_is_flick_or_slide {
            6.0 * FRAME_MS_60 // +100.0ms -> +200 / +283.33 / +366.67 ms ([AIR.FLICKUP])
        } else {
            3.0 * FRAME_MS_60 // +50.0ms -> +150 / +233.33 / +316.67 ms ([AIR.TAPUP])
        };
        let fast_jcr = win.justice_critical; // 100.0ms via LOG=6F latch
        let fast_atk = (10.0 * FRAME_MS_60).min(win.attack).max(fast_jcr); // 166.667ms
        let late_jcr = win.justice_critical + extra_late;
        let late_jus = win.justice + extra_late;
        let late_atk = win.attack + extra_late;
        (fast_jcr, fast_atk, late_jcr, late_jus, late_atk)
    }

    /// Asymmetric `[AIR.TAPDOWN]` / `[AIR.FLICKDOWN]` window bounds (`P1-5`):
    /// returns `(fast_jcr, fast_jus, fast_atk, late_jcr, late_jus, late_atk)` in positive ms magnitudes.
    fn air_down_bounds(&self, parent_is_flick_or_slide: bool) -> (f64, f64, f64, f64, f64, f64) {
        let win = &self.config.air;
        let extra_late = if parent_is_flick_or_slide {
            3.0 * FRAME_MS_60 // +50.0ms -> +150 / +233.33 / +316.67 ms ([AIR.FLICKDOWN])
        } else {
            0.0 // symmetric ±100 / ±183.33 / ±266.67 ms ([AIR.TAPDOWN])
        };
        (
            win.justice_critical,
            win.justice,
            win.attack,
            win.justice_critical + extra_late,
            win.justice + extra_late,
            win.attack + extra_late,
        )
    }

    fn commit_judgement(
        &mut self,
        idx: usize,
        grade: JudgeGrade,
        delta_ms: f64,
        _eff_now_ms: f64,
    ) -> JudgeEvent {
        let unit = &mut self.units[idx];
        unit.judged = true;

        let note_id = unit.note_id;
        let kind = unit.note_kind;
        let unit_kind = unit.unit_kind;
        let raw_lane = unit.lane;
        let raw_width = unit.width;
        let lane = raw_lane.round() as i32;
        let width = raw_width.round().max(1.0) as i32;
        let weight_x100 = unit.weight_x100 as u128;

        // Authentic `FAST` / `LATE` `JHV` deadband classification (`P1-6`):
        // - Tap/HoldHead/SlideHead: `JHV = ±1.0 F@60 (±16.667ms)`
        // - Flick/AirUp/AirDown/AirAction: `JHV == JCR` (never FAST/LATE on JusticeCritical)
        // - ExTap/ExSlideHead/HoldTick/SlideTick/AirHoldTick/AirCrush/Mine: NEVER FAST/LATE
        let (is_fast, is_late) = if grade == JudgeGrade::Miss {
            (false, false)
        } else {
            match unit_kind {
                JudgeUnitKind::TapHead | JudgeUnitKind::HoldHead | JudgeUnitKind::SlideHead => {
                    (delta_ms < -JHV_TAP_MS, delta_ms > JHV_TAP_MS)
                }
                JudgeUnitKind::FlickHead
                | JudgeUnitKind::AirUp
                | JudgeUnitKind::AirDown
                | JudgeUnitKind::AirAction => {
                    if grade == JudgeGrade::JusticeCritical {
                        (false, false)
                    } else {
                        (delta_ms < -1e-6, delta_ms > 1e-6)
                    }
                }
                JudgeUnitKind::ExTapHead
                | JudgeUnitKind::ExSlideHead
                | JudgeUnitKind::HoldTick
                | JudgeUnitKind::SlideTick
                | JudgeUnitKind::AirHoldTick
                | JudgeUnitKind::AirCrush
                | JudgeUnitKind::Mine => (false, false),
            }
        };

        self.judged_count += 1;
        match grade {
            JudgeGrade::JusticeCritical => {
                self.justice_critical += 1;
                self.earned_score_x10000 += weight_x100 * 101;
                self.combo += 1;
            }
            JudgeGrade::Justice => {
                self.justice += 1;
                self.earned_score_x10000 += weight_x100 * 100;
                self.combo += 1;
            }
            JudgeGrade::Attack => {
                self.attack += 1;
                self.earned_score_x10000 += weight_x100 * 50;
                self.combo += 1;
            }
            JudgeGrade::Miss => {
                self.miss += 1;
                self.combo = 0;
            }
        }
        if self.combo > self.max_combo {
            self.max_combo = self.combo;
        }

        if grade != JudgeGrade::Miss {
            if is_fast {
                self.fast_count += 1;
            } else if is_late {
                self.late_count += 1;
            }
        }

        self.apply_gauge(grade);

        JudgeEvent {
            note_id,
            kind,
            grade,
            delta_ms,
            is_fast,
            is_late,
            lane,
            width,
        }
    }

    fn apply_gauge(&mut self, grade: JudgeGrade) {
        let n = (self.total_notes.max(1)) as f64;
        let base_gain = 120.0 / n;

        match self.gauge_mode {
            SkillGaugeMode::Normal => {
                let delta = match grade {
                    JudgeGrade::JusticeCritical => base_gain * 1.1,
                    JudgeGrade::Justice => base_gain,
                    JudgeGrade::Attack => base_gain * 0.25,
                    JudgeGrade::Miss => -(base_gain * 2.0).max(2.0),
                };
                self.gauge_value = (self.gauge_value + delta).clamp(0.0, 100.0);
            }
            SkillGaugeMode::Guard => {
                let delta = match grade {
                    JudgeGrade::JusticeCritical => base_gain * 1.25,
                    JudgeGrade::Justice => base_gain * 1.15,
                    JudgeGrade::Attack => base_gain * 0.4,
                    JudgeGrade::Miss => -(base_gain * 0.8).max(1.0),
                };
                self.gauge_value = (self.gauge_value + delta).clamp(0.0, 100.0);
            }
            SkillGaugeMode::Hard => {
                if self.hard_failed {
                    return;
                }
                let delta = match grade {
                    JudgeGrade::JusticeCritical => 0.5,
                    JudgeGrade::Justice => 0.2,
                    JudgeGrade::Attack => -4.0,
                    JudgeGrade::Miss => -10.0,
                };
                self.gauge_value = (self.gauge_value + delta).clamp(0.0, 100.0);
                if self.gauge_value <= 0.0 {
                    self.hard_failed = true;
                }
            }
            SkillGaugeMode::Absolute => {
                if self.hard_failed {
                    return;
                }
                let delta = match grade {
                    JudgeGrade::JusticeCritical => 0.2,
                    JudgeGrade::Justice => 0.0,
                    JudgeGrade::Attack => -8.0,
                    JudgeGrade::Miss => -20.0,
                };
                self.gauge_value = (self.gauge_value + delta).clamp(0.0, 100.0);
                if self.gauge_value <= 0.0 {
                    self.hard_failed = true;
                }
            }
        }
    }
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
    if !cfg.audio_offset_ms.is_finite() || !cfg.judge_offset_ms.is_finite() {
        return Err(ChuniError::InvalidArg(
            "audio_offset_ms and judge_offset_ms must be finite".to_string(),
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
/// `row 0` = upper half, `row 1` = lower half) to a 32-bit `slider_mask32` bitmask (`P0-1`).
///
/// Horizontal expansion `pad = tol_half_units * 0.5` is applied in 16-lane coordinates first,
/// and **both** vertical row bits (`0b11 << (2 * l)`) are activated for every covered lane.
pub fn lane_mask32(lane: f64, width: f64, tol_half_units: i32) -> u32 {
    let pad = (tol_half_units.max(0) as f64) * 0.5;
    lane_mask32_with_pad(lane, width, pad)
}

/// Authentic `JudgeTiming.ini` `[SLIDE.01..03]` (`+0.9` lanes -> `±0.45` each side) vs
/// `[SLIDE.04..16]` (`+0.0` exact width) sustain body mask.
fn slide_body_mask32(lane: f64, width: f64, tol_half_units: i32) -> u32 {
    let w = width.max(1.0);
    let arcade_pad: f64 = if w <= 3.0 + 1e-6 { 0.45 } else { 0.0 };
    let extra_pad = (tol_half_units.max(0) as f64) * 0.5;
    lane_mask32_with_pad(lane, w, arcade_pad.max(extra_pad))
}

/// Exact integer inclusive lane bounds `[start_lane ..= end_lane]` (`tol = 0`).
#[inline]
fn exact_lane_bounds(lane: f64, width: f64) -> (usize, usize) {
    let s = (lane.floor() as i32).clamp(0, 15);
    let e = ((lane + width.max(1.0)).ceil() as i32 - 1).clamp(s, 15);
    (s as usize, e as usize)
}

/// Compute touch centroid across active 16-lane bits, where lane `l` has center `l + 0.5`
/// (`0.5 ..= 15.5`, matching `chusanApp.exe` `0x00c448db..0x00c44943` outer-edge escape
/// values `-0.5` and `16.5` giving exact `1.0`-lane displacement from lane `0` / `15`).
#[inline]
fn compute_centroid_16(mask16: u16) -> Option<f64> {
    if mask16 == 0 {
        return None;
    }
    let mut sum = 0.0;
    let mut count = 0u32;
    for l in 0..16usize {
        if (mask16 & (1u16 << l)) != 0 {
            sum += (l as f64) + 0.5;
            count += 1;
        }
    }
    Some(sum / (count as f64))
}

#[inline]
fn grade_rank(g: JudgeGrade) -> u8 {
    match g {
        JudgeGrade::JusticeCritical => 3,
        JudgeGrade::Justice => 2,
        JudgeGrade::Attack => 1,
        JudgeGrade::Miss => 0,
    }
}

/// Classify `delta_ms` against a per-lane clipped `LaneTapWindow` (`0x00c3f0a0`).
#[inline]
fn classify_lane_window(delta_ms: f64, lw: &LaneTapWindow, is_ex: bool) -> Option<JudgeGrade> {
    if delta_ms < lw.fast_mis || delta_ms > lw.late_mis {
        return None;
    }
    if is_ex {
        return Some(JudgeGrade::JusticeCritical);
    }
    if delta_ms >= lw.fast_jcr && delta_ms <= lw.late_jcr {
        Some(JudgeGrade::JusticeCritical)
    } else if delta_ms >= lw.fast_jus && delta_ms <= lw.late_jus {
        Some(JudgeGrade::Justice)
    } else if delta_ms >= lw.fast_atk && delta_ms <= lw.late_atk {
        Some(JudgeGrade::Attack)
    } else {
        None
    }
}

/// Authentic `chusanApp.exe` `FumenData::calcNoteOverlaps` (`0x011f0cd0..0x011f11eb`)
/// + `JudgeTapChecker::init` (`0x00c3cc69..0x00c3cd56`):
/// 1. Collect all `CUT = 1` ground head units (`TapHead`, `ExTapHead`, `HoldHead`, `SlideHead`,
///    `ExSlideHead`; `FlickHead` has `CUT = 0` and is strictly excluded).
/// 2. For every strictly sequential pair (`t2 - t1 > 0.5ms`, chords `t1 == t2` never clipped)
///    with `dt < late_mis(N1) + |fast_mis(N2)|` (`< 200ms` under `[TAP.EASY]`) whose exact
///    lane spans (`tol = 0`) intersect (`ov_start <= ov_end`), record `half_dt = 0.5 * dt`
///    into `next_cut` (`N1`) and `prev_cut` (`N2`) on each overlapping lane.
/// 3. For `MINIMALIZE = 1` units (non-Ex: `TapHead`, `HoldHead`, `SlideHead`), propagate
///    `max(FAST_FIX_MAG = 33.333ms, min_cut)` across all 16 lanes whenever any covered lane
///    was clipped (`ExTapHead`/`ExSlideHead` have `MINIMALIZE = 0`, skipping propagation).
/// 4. Clamp each lane's `[fast_mis, fast_atk, fast_jus, fast_jcr]` up to `min(-prev_cut, -33.333ms)`
///    and `[late_jcr, late_jus, late_atk, late_mis]` down to `max(+next_cut, +33.333ms)`,
///    guaranteeing `JUSTICE CRITICAL` (`±33.333ms`) is never compressed.
fn precompute_cut_minimalize_windows(units: &mut [JudgeUnit], config: &JudgeConfig) {
    struct CutMeta {
        unit_idx: usize,
        is_ex: bool,
        start_lane: usize,
        end_lane: usize,
        base_fast_mis_mag: f64,
        base_late_mis_mag: f64,
        prev_cut: [f64; 16],
        next_cut: [f64; 16],
        has_prev: [bool; 16],
        has_next: [bool; 16],
    }

    let mut metas: Vec<CutMeta> = Vec::new();
    let mut max_possible_pair_dt: f64 = 0.0;

    for (idx, u) in units.iter().enumerate() {
        let (is_ex, win) = match u.unit_kind {
            JudgeUnitKind::TapHead | JudgeUnitKind::HoldHead | JudgeUnitKind::SlideHead => {
                (false, &config.tap)
            }
            JudgeUnitKind::ExTapHead | JudgeUnitKind::ExSlideHead => (true, &config.ex_tap),
            _ => continue,
        };
        let (start_lane, end_lane) = exact_lane_bounds(u.lane, u.width);
        let fast_mag = if is_ex {
            win.attack.max(win.justice_critical)
        } else {
            win.attack
        };
        let late_mag = if is_ex {
            win.miss.max(win.justice_critical)
        } else {
            win.miss.max(win.attack)
        };
        if fast_mag + late_mag > max_possible_pair_dt {
            max_possible_pair_dt = fast_mag + late_mag;
        }
        metas.push(CutMeta {
            unit_idx: idx,
            is_ex,
            start_lane,
            end_lane,
            base_fast_mis_mag: fast_mag,
            base_late_mis_mag: late_mag,
            prev_cut: [f64::INFINITY; 16],
            next_cut: [f64::INFINITY; 16],
            has_prev: [false; 16],
            has_next: [false; 16],
        });
    }

    // Step 1: Pairwise exact-lane overlap midpoint clipping (`0x011f0dc2..0x011f0fcd`).
    let count = metas.len();
    for a in 0..count {
        let t1 = units[metas[a].unit_idx].target_ms;
        let s1 = metas[a].start_lane;
        let e1 = metas[a].end_lane;
        let late1 = metas[a].base_late_mis_mag;

        for b in (a + 1)..count {
            let t2 = units[metas[b].unit_idx].target_ms;
            let dt = t2 - t1;
            // Simultaneous chords (`t1 == t2`) never clip each other.
            if dt <= 0.5 {
                continue;
            }
            if dt >= max_possible_pair_dt {
                break;
            }
            let pair_limit = late1 + metas[b].base_fast_mis_mag;
            if dt >= pair_limit {
                continue;
            }
            let ov_start = s1.max(metas[b].start_lane);
            let ov_end = e1.min(metas[b].end_lane);
            if ov_start > ov_end {
                continue;
            }
            let half_dt = 0.5 * dt;
            for l in ov_start..=ov_end {
                if half_dt < metas[a].next_cut[l] {
                    metas[a].next_cut[l] = half_dt;
                }
                metas[a].has_next[l] = true;
                if half_dt < metas[b].prev_cut[l] {
                    metas[b].prev_cut[l] = half_dt;
                }
                metas[b].has_prev[l] = true;
            }
        }
    }

    // Step 2 (`MINIMALIZE = 1`) + Step 3 (per-lane window clamping).
    for m in &mut metas {
        let u = &mut units[m.unit_idx];
        let win = if m.is_ex { &config.ex_tap } else { &config.tap };
        let fast_fix_mag = FAST_LATE_FIX_MAG_MS.min(m.base_fast_mis_mag);
        let late_fix_mag = FAST_LATE_FIX_MAG_MS.min(m.base_late_mis_mag);

        if !m.is_ex {
            let mut any_prev = false;
            let mut min_prev = f64::INFINITY;
            let mut any_next = false;
            let mut min_next = f64::INFINITY;
            for l in m.start_lane..=m.end_lane {
                if m.has_prev[l] {
                    any_prev = true;
                    if m.prev_cut[l] < min_prev {
                        min_prev = m.prev_cut[l];
                    }
                }
                if m.has_next[l] {
                    any_next = true;
                    if m.next_cut[l] < min_next {
                        min_next = m.next_cut[l];
                    }
                }
            }
            if any_prev {
                let prop = min_prev.max(fast_fix_mag);
                for l in 0..16 {
                    m.has_prev[l] = true;
                    m.prev_cut[l] = prop;
                }
            }
            if any_next {
                let prop = min_next.max(late_fix_mag);
                for l in 0..16 {
                    m.has_next[l] = true;
                    m.next_cut[l] = prop;
                }
            }
        }

        let base = if m.is_ex {
            let ex_bound = m.base_fast_mis_mag;
            let ex_late = m.base_late_mis_mag;
            LaneTapWindow {
                fast_mis: -ex_bound,
                fast_atk: -ex_bound,
                fast_jus: -ex_bound,
                fast_jcr: -ex_bound,
                late_jcr: ex_late,
                late_jus: ex_late,
                late_atk: ex_late,
                late_mis: ex_late,
            }
        } else {
            LaneTapWindow {
                fast_mis: -win.attack,
                fast_atk: -win.attack,
                fast_jus: -win.justice,
                fast_jcr: -win.justice_critical,
                late_jcr: win.justice_critical,
                late_jus: win.justice,
                late_atk: win.attack,
                late_mis: win.miss.max(win.attack),
            }
        };

        let mut windows = [base; 16];
        for l in 0..16 {
            if m.has_prev[l] {
                let clamp_fast = (-m.prev_cut[l]).min(-fast_fix_mag);
                windows[l].fast_mis = windows[l].fast_mis.max(clamp_fast);
                windows[l].fast_atk = windows[l].fast_atk.max(clamp_fast);
                windows[l].fast_jus = windows[l].fast_jus.max(clamp_fast);
                windows[l].fast_jcr = windows[l].fast_jcr.max(clamp_fast);
            }
            if m.has_next[l] {
                let clamp_late = m.next_cut[l].max(late_fix_mag);
                windows[l].late_mis = windows[l].late_mis.min(clamp_late);
                windows[l].late_atk = windows[l].late_atk.min(clamp_late);
                windows[l].late_jus = windows[l].late_jus.min(clamp_late);
                windows[l].late_jcr = windows[l].late_jcr.min(clamp_late);
            }
        }

        let mut max_late_mis = 0.0f64;
        for l in m.start_lane..=m.end_lane {
            if windows[l].late_mis > max_late_mis {
                max_late_mis = windows[l].late_mis;
            }
        }
        u.max_late_mis = max_late_mis;
        u.lane_windows = Some(Box::new(windows));
    }
}

/// Map 32-bit `slider_mask32` into a 16-bit lane bitmask.
fn slider_mask32_to_lane_mask16(slider_mask32: u32) -> u16 {
    let mut lanes: u16 = 0;
    for lane in 0..16 {
        if (slider_mask32 & (3u32 << (lane * 2))) != 0 {
            lanes |= 1u16 << lane;
        }
    }
    lanes
}

/// Map fractional `[lane, lane + width)` expanded by `expand` full lanes into a 16-bit lane mask.
fn lane_range_mask16(lane: f64, width: f64, expand: i32) -> u16 {
    let start = (lane.floor() as i32 - expand).clamp(0, 15);
    let end = ((lane + width.max(1.0)).ceil() as i32 + expand).clamp(1, 16);
    let mut mask: u16 = 0;
    for i in start..end {
        mask |= 1u16 << i;
    }
    mask
}

/// Interpolate `(lane, width)` along a path slice at `time_ms`.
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

fn classify_delta(delta_ms: f64, win: &JudgeWindowMs, always_jcr_on_hit: bool) -> JudgeGrade {
    let abs_d = delta_ms.abs();
    if always_jcr_on_hit && abs_d <= win.attack.max(win.justice_critical) {
        return JudgeGrade::JusticeCritical;
    }
    if abs_d <= win.justice_critical {
        JudgeGrade::JusticeCritical
    } else if abs_d <= win.justice {
        JudgeGrade::Justice
    } else if abs_d <= win.attack {
        JudgeGrade::Attack
    } else {
        JudgeGrade::Miss
    }
}

fn highest_air_layer(mask6: u8) -> u8 {
    let m = mask6 & 0x3F;
    if m == 0 {
        0
    } else {
        8 - m.leading_zeros() as u8
    }
}

#[inline]
fn mine_bounds(win: &JudgeWindowMs) -> (f64, f64) {
    let early = win.attack.max(win.justice_critical);
    let early_bound = if early > 0.0 {
        early
    } else {
        MINE_EARLY_WINDOW_MS
    };
    let late_bound = if win.miss > 0.0 && (win.miss - early_bound).abs() > 1e-6 {
        win.miss
    } else if win.miss > 0.0 {
        win.miss.min(MINE_LATE_WINDOW_MS)
    } else {
        MINE_LATE_WINDOW_MS
    };
    (early_bound, late_bound)
}

#[inline]
fn classify_keep_gap(gap_ms: f64, keep_jcr: f64, keep_jus: f64, keep_atk: f64) -> JudgeGrade {
    if gap_ms <= keep_jcr {
        JudgeGrade::JusticeCritical
    } else if gap_ms <= keep_jus {
        JudgeGrade::Justice
    } else if gap_ms <= keep_atk {
        JudgeGrade::Attack
    } else {
        JudgeGrade::Miss
    }
}

#[inline]
fn classify_keep_timeout(
    eff_tick_ms: f64,
    last_held_ms: f64,
    keep_jcr: f64,
    keep_jus: f64,
    keep_atk: f64,
) -> JudgeGrade {
    if last_held_ms >= eff_tick_ms - keep_jcr {
        JudgeGrade::JusticeCritical
    } else if last_held_ms >= eff_tick_ms - keep_jus {
        JudgeGrade::Justice
    } else if last_held_ms >= eff_tick_ms - keep_atk {
        JudgeGrade::Attack
    } else {
        JudgeGrade::Miss
    }
}

fn make_unit(
    note_id: u32,
    note_kind: NoteKind,
    unit_kind: JudgeUnitKind,
    target_ms: f64,
    lane: f64,
    width: f64,
    weight_x100: u64,
    parent_is_flick_or_slide: bool,
    span_index: Option<usize>,
) -> JudgeUnit {
    JudgeUnit {
        note_id,
        note_kind,
        unit_kind,
        target_ms,
        lane,
        width,
        weight_x100,
        judged: false,
        parent_is_flick_or_slide,
        span_index,
        lane_windows: None,
        max_late_mis: 0.0,
        flick_touched: false,
        flick_tap_fallback: false,
        flick_min_centroid: 0.0,
        flick_max_centroid: 0.0,
        flick_last_active16: 0,
        flick_slashed_early: false,
        flick_last_touch_delta_ms: 0.0,
    }
}

fn expand_chart_to_units(notes: &[NoteEvent], hold_slide_spans: &[GroundLongSpan]) -> Vec<JudgeUnit> {
    let mut out = Vec::with_capacity(notes.len() * 2);

    for note in notes {
        let base_lane = note.lane as f64;
        let base_width = note.width.max(1) as f64;
        let weight_x100 = note_weight_x100(note.kind);
        let span_index = hold_slide_spans.iter().position(|s| s.note_id == note.id);
        let parent_is_flick_or_slide = note
            .parent_id
            .and_then(|pid| notes.iter().find(|p| p.id == pid))
            .map(|p| matches!(p.kind, NoteKind::Flick | NoteKind::Slide))
            .unwrap_or(false);

        match note.kind {
            NoteKind::Tap => out.push(make_unit(
                note.id,
                note.kind,
                JudgeUnitKind::TapHead,
                note.time_ms,
                base_lane,
                base_width,
                weight_x100,
                false,
                None,
            )),
            NoteKind::ExTap => out.push(make_unit(
                note.id,
                note.kind,
                JudgeUnitKind::ExTapHead,
                note.time_ms,
                base_lane,
                base_width,
                weight_x100,
                false,
                None,
            )),
            NoteKind::Flick => out.push(make_unit(
                note.id,
                note.kind,
                JudgeUnitKind::FlickHead,
                note.time_ms,
                base_lane,
                base_width,
                weight_x100,
                false,
                None,
            )),
            NoteKind::Mine => out.push(make_unit(
                note.id,
                note.kind,
                JudgeUnitKind::Mine,
                note.time_ms,
                base_lane,
                base_width,
                weight_x100,
                false,
                None,
            )),
            NoteKind::Hold => {
                let head_kind = if note.raw_opcode.eq_ignore_ascii_case("HXD") {
                    JudgeUnitKind::ExTapHead
                } else {
                    JudgeUnitKind::HoldHead
                };
                expand_long_note(
                    note,
                    head_kind,
                    JudgeUnitKind::HoldTick,
                    weight_x100,
                    span_index,
                    &mut out,
                );
            }
            NoteKind::Slide => {
                let head_kind = if note.raw_opcode.eq_ignore_ascii_case("SXD")
                    || note.raw_opcode.eq_ignore_ascii_case("SXC")
                {
                    JudgeUnitKind::ExSlideHead
                } else {
                    JudgeUnitKind::SlideHead
                };
                expand_long_note(
                    note,
                    head_kind,
                    JudgeUnitKind::SlideTick,
                    weight_x100,
                    span_index,
                    &mut out,
                );
            }
            NoteKind::AirUp | NoteKind::AirUpLeft | NoteKind::AirUpRight => out.push(make_unit(
                note.id,
                note.kind,
                JudgeUnitKind::AirUp,
                note.time_ms,
                base_lane,
                base_width,
                weight_x100,
                parent_is_flick_or_slide,
                None,
            )),
            NoteKind::AirDown | NoteKind::AirDownLeft | NoteKind::AirDownRight => {
                out.push(make_unit(
                    note.id,
                    note.kind,
                    JudgeUnitKind::AirDown,
                    note.time_ms,
                    base_lane,
                    base_width,
                    weight_x100,
                    parent_is_flick_or_slide,
                    None,
                ))
            }
            NoteKind::AirHold => {
                // Per P1-8: AirHold (`AHD`/`AHX`/`ASD`/`ASC`) does NOT place a judge unit at
                // `start_tick`; `judge_ticks_ms` contains strictly interior `[AIRHOLD]` ticks
                // while segment endpoints are emitted as `NoteKind::AirAction` by `chuni-chart`.
                for &t in &note.judge_ticks_ms {
                    let (l, w) = interpolate_path(note, t);
                    out.push(make_unit(
                        note.id,
                        note.kind,
                        JudgeUnitKind::AirHoldTick,
                        t,
                        l,
                        w.max(1.0),
                        weight_x100,
                        false,
                        None,
                    ));
                }
            }
            NoteKind::AirAction => out.push(make_unit(
                note.id,
                note.kind,
                JudgeUnitKind::AirAction,
                note.time_ms,
                base_lane,
                base_width,
                weight_x100,
                false,
                None,
            )),
            NoteKind::AirCrush => {
                if note.judge_ticks_ms.is_empty() {
                    // Decorative visual-only `ALD` (density == 0) emits 0 judge units (`P0-8`).
                    let is_visual_only_ald = note.raw_opcode.eq_ignore_ascii_case("ALD")
                        || note.end_time_ms > note.time_ms + 0.5;
                    if !is_visual_only_ald {
                        out.push(make_unit(
                            note.id,
                            note.kind,
                            JudgeUnitKind::AirCrush,
                            note.time_ms,
                            base_lane,
                            base_width,
                            weight_x100,
                            false,
                            None,
                        ));
                    }
                } else {
                    for &t in &note.judge_ticks_ms {
                        let (l, w) = interpolate_path(note, t);
                        out.push(make_unit(
                            note.id,
                            note.kind,
                            JudgeUnitKind::AirCrush,
                            t,
                            l,
                            w.max(1.0),
                            weight_x100,
                            false,
                            None,
                        ));
                    }
                }
            }
        }
    }

    out
}

fn expand_long_note(
    note: &NoteEvent,
    head_kind: JudgeUnitKind,
    tick_kind: JudgeUnitKind,
    weight_x100: u64,
    span_index: Option<usize>,
    out: &mut Vec<JudgeUnit>,
) {
    let (head_lane, head_width) = interpolate_path(note, note.time_ms);
    out.push(make_unit(
        note.id,
        note.kind,
        head_kind,
        note.time_ms,
        head_lane,
        head_width.max(1.0),
        weight_x100,
        false,
        span_index,
    ));

    if note.judge_ticks_ms.is_empty() {
        if note.end_time_ms > note.time_ms + 0.5 {
            let (end_lane, end_width) = interpolate_path(note, note.end_time_ms);
            out.push(make_unit(
                note.id,
                note.kind,
                tick_kind,
                note.end_time_ms,
                end_lane,
                end_width.max(1.0),
                weight_x100,
                false,
                span_index,
            ));
        }
    } else {
        for &t in &note.judge_ticks_ms {
            // Skip duplicate head timestamp if compiler included time_ms in judge_ticks_ms.
            if (t - note.time_ms).abs() <= 0.5 {
                continue;
            }
            let (l, w) = interpolate_path(note, t);
            out.push(make_unit(
                note.id,
                note.kind,
                tick_kind,
                t,
                l,
                w.max(1.0),
                weight_x100,
                false,
                span_index,
            ));
        }
    }
}

#[inline]
fn note_weight_x100(_kind: NoteKind) -> u64 {
    // Standard uniform weight = 1.00 per judgement unit (scaled x100).
    // Easily customizable if per-kind weighting is specified in specs/c2s_judge_math.md.
    100
}
