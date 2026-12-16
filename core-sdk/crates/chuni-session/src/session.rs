use crate::rating::{calc_rank, calc_single_rating};
use chuni_types::{
    ChartMeta, ChuniError, ChuniResult, CompiledChart, JudgeConfig, JudgeEvent, JudgeGrade,
    JudgeWindowMs, NoteEvent, NoteKind, PathControlPoint, SessionResult, SessionStepOutput,
};

/// Authentic CHUNITHM arcade post-hit same/neighbor-lane early-Attack lockout (~4 frames @ 60fps).
const POST_HIT_EARLY_ATTACK_LOCKOUT_MS: f64 = 66.67;
/// Authentic CHUNITHM arcade Damage/Mine active hit window: [-16.67ms, +33.33ms] (-1f .. +2f).
const MINE_EARLY_WINDOW_MS: f64 = 16.667;
const MINE_LATE_WINDOW_MS: f64 = 33.333;
/// Post-Hold/Slide tail release immunity window against Damage/Mine notes (50ms).
const MINE_POST_HOLD_IMMUNITY_MS: f64 = 50.0;

#[derive(Debug, Clone)]
struct GroundLongSpan {
    note_id: u32,
    start_ms: f64,
    end_ms: f64,
    base_lane: f64,
    base_width: f64,
    path: Vec<PathControlPoint>,
    tail_exact_mask32: u32,
    head_judged: bool,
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
    AirHoldHead,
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
    prev_lane_mask16: u16,
    prev_air_mask6: u8,
    has_stepped: bool,
    last_now_ms: f64,

    // Authentic arcade judge protection state
    last_judged_time_by_lane: [f64; 16],
    last_judged_note_time_by_lane: [f64; 16],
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

        let mut units = expand_chart_to_units(&chart.notes);
        units.sort_by(|a, b| {
            a.target_ms
                .total_cmp(&b.target_ms)
                .then_with(|| a.note_id.cmp(&b.note_id))
        });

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
                    start_ms: n.time_ms,
                    end_ms: n.end_time_ms,
                    base_lane: n.lane as f64,
                    base_width: n.width.max(1) as f64,
                    path: n.path.clone(),
                    tail_exact_mask32,
                    head_judged: false,
                }
            })
            .collect();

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
            prev_lane_mask16: 0,
            prev_air_mask6: 0,
            has_stepped: false,
            last_now_ms: f64::NEG_INFINITY,
            last_judged_time_by_lane: [f64::NEG_INFINITY; 16],
            last_judged_note_time_by_lane: [f64::NEG_INFINITY; 16],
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
        let prev_lane_mask16 = if self.has_stepped {
            self.prev_lane_mask16
        } else {
            0
        };
        let prev_air = if self.has_stepped {
            self.prev_air_mask6
        } else {
            0
        };

        let current_lane_mask16 = slider_mask32_to_lane_mask16(slider_mask32);
        let prev_adj_lane_mask16 = (prev_lane_mask16 << 1) | (prev_lane_mask16 >> 1);
        let rising_slider = slider_mask32 & !prev_slider;
        let changed_slider = slider_mask32 ^ prev_slider;

        // Precompute active ground Hold/Slide neighbor edges (Protection 2A) and
        // 50ms post-Hold/Slide tail release immunity mask for Mines (Protection 4).
        let mut active_hold_neighbor_mask16: u16 = 0;
        let mut mine_immune_mask32: u32 = 0;
        for span in &self.hold_slide_spans {
            if span.head_judged && eff_now_ms >= span.start_ms && eff_now_ms <= span.end_ms {
                let (cur_lane, cur_width) = span.sample_lane_width(eff_now_ms);
                active_hold_neighbor_mask16 |= lane_range_mask16(cur_lane, cur_width, 1);
            }
            if eff_now_ms >= span.end_ms - 1.0
                && eff_now_ms <= span.end_ms + MINE_POST_HOLD_IMMUNITY_MS
            {
                mine_immune_mask32 |= span.tail_exact_mask32;
            }
        }

        let air_up_triggered = air_motion > 0
            || (air_motion == 0 && air6 != 0 && highest_air_layer(air6) > highest_air_layer(prev_air));
        let air_down_triggered = air_motion < 0
            || (air_motion == 0
                && prev_air != 0
                && (air6 == 0 || highest_air_layer(air6) < highest_air_layer(prev_air)));
        let air_action_triggered = air_motion != 0 || (air6 != prev_air && (air6 | prev_air) != 0);
        let air_present = air6 != 0 || air_motion != 0;

        let mut events = Vec::new();
        let tol = self.config.lane_tolerance_half_units.max(0);

        // Track rising slider edges already claimed by non-simultaneous earlier notes
        // so a single press cannot double-hit consecutive notes on the same lane.
        let mut consumed_rising_by_lane: [(u32, f64); 32] = [(0, f64::NEG_INFINITY); 32];
        let mut consumed_rising_len: usize = 0;
        let mut pass1_claimed_bits: u32 = 0;

        let mut air_up_consumed_time: Option<f64> = None;
        let mut air_down_consumed_time: Option<f64> = None;
        let mut air_action_consumed_time: Option<f64> = None;

        // 1. Timeout auto-miss & passive mine avoidance first for notes strictly past their late bound.
        for idx in 0..self.units.len() {
            if self.units[idx].judged {
                continue;
            }
            let unit_kind = self.units[idx].unit_kind;
            let target_ms = self.units[idx].target_ms;
            let delta_ms = eff_now_ms - target_ms;
            let win = self.window_for(unit_kind);

            let late_timeout = if unit_kind == JudgeUnitKind::Mine {
                win.miss.min(MINE_LATE_WINDOW_MS)
            } else {
                win.miss
            };

            if delta_ms > late_timeout {
                if unit_kind == JudgeUnitKind::Mine {
                    // Passed the tight mine window without touching it -> Justice Critical!
                    let ev =
                        self.commit_judgement(idx, JudgeGrade::JusticeCritical, 0.0, eff_now_ms);
                    events.push(ev);
                } else {
                    let ev = self.commit_judgement(idx, JudgeGrade::Miss, delta_ms, eff_now_ms);
                    events.push(ev);
                }
            }
        }

        // 2a. Pass 1 (Exact-Lane Priority, tol = 0): match candidate ground rising-edge notes
        // whose EXACT lane span hits `rising_slider` before any `±1` neighbor fallback runs!
        // Also enforces Protection 1 (no early FAST MISS in (-miss, -attack)) and
        // Protection 2 (anti-roll-in / 66.67ms post-hit early-Attack lockout on Red Tap).
        if rising_slider != 0 {
            for idx in 0..self.units.len() {
                if self.units[idx].judged {
                    continue;
                }
                let unit_kind = self.units[idx].unit_kind;
                if !matches!(
                    unit_kind,
                    JudgeUnitKind::TapHead
                        | JudgeUnitKind::ExTapHead
                        | JudgeUnitKind::HoldHead
                        | JudgeUnitKind::SlideHead
                        | JudgeUnitKind::ExSlideHead
                ) {
                    continue;
                }

                let target_ms = self.units[idx].target_ms;
                let lane = self.units[idx].lane;
                let width = self.units[idx].width;
                let delta_ms = eff_now_ms - target_ms;
                let win = self.window_for(unit_kind);

                // Protection 1: NEVER consume a rising edge earlier than -attack (zero FAST MISS!).
                // Only late timeout (> win.miss) emits MISS on Tap/Hold/Slide.
                let hit_bound = match unit_kind {
                    JudgeUnitKind::ExTapHead | JudgeUnitKind::ExSlideHead => {
                        win.attack.max(win.justice_critical)
                    }
                    _ => win.attack,
                };
                if delta_ms < -hit_bound || delta_ms > hit_bound {
                    continue;
                }

                let exact_mask = lane_mask32(lane, width, 0);
                let available = available_rising_bits(
                    rising_slider,
                    exact_mask,
                    target_ms,
                    &consumed_rising_by_lane[..consumed_rising_len],
                );
                let mut hit_bits = available & exact_mask;
                if hit_bits == 0 {
                    continue;
                }

                // Protection 2: Anti-Roll-In (2A) + 66.67ms Post-Hit Early-Attack Lockout (2B)
                // suppresses FAST ATTACK (delta_ms < -win.justice) on Red Tap.
                if unit_kind == JudgeUnitKind::TapHead && delta_ms < -win.justice {
                    hit_bits = self.filter_fast_attack_protected_bits(
                        hit_bits,
                        eff_now_ms,
                        target_ms,
                        prev_adj_lane_mask16,
                        active_hold_neighbor_mask16,
                    );
                    if hit_bits == 0 {
                        continue;
                    }
                }

                let is_ex = matches!(
                    unit_kind,
                    JudgeUnitKind::ExTapHead | JudgeUnitKind::ExSlideHead
                );
                let grade = classify_delta(delta_ms, &win, is_ex);
                pass1_claimed_bits |= hit_bits;
                if consumed_rising_len < consumed_rising_by_lane.len() {
                    consumed_rising_by_lane[consumed_rising_len] = (hit_bits, target_ms);
                    consumed_rising_len += 1;
                }
                let ev = self.commit_judgement(idx, grade, delta_ms, eff_now_ms);
                events.push(ev);
            }
        }

        // 2b. Pass 2 (Neighbor-Tolerance Fallback + Sustain Ticks / Slide-Held / Flick / Mine / Air).
        // Only unclaimed rising bits (`rising_slider & !pass1_claimed_bits`) may use `tol` fallback!
        let pass2_rising = rising_slider & !pass1_claimed_bits;

        for idx in 0..self.units.len() {
            if self.units[idx].judged {
                continue;
            }
            let unit_kind = self.units[idx].unit_kind;
            let target_ms = self.units[idx].target_ms;
            let lane = self.units[idx].lane;
            let width = self.units[idx].width;
            let delta_ms = eff_now_ms - target_ms;
            let win = self.window_for(unit_kind);

            // Not yet inside the earliest judgement window.
            if delta_ms < -win.miss {
                // Units are sorted by target_ms; cannot strictly break because
                // different note kinds have different window sizes, so continue.
                continue;
            }

            match unit_kind {
                JudgeUnitKind::TapHead | JudgeUnitKind::ExTapHead | JudgeUnitKind::HoldHead => {
                    if tol == 0 || pass2_rising == 0 {
                        continue;
                    }
                    let is_ex = unit_kind == JudgeUnitKind::ExTapHead;
                    let hit_bound = if is_ex {
                        win.attack.max(win.justice_critical)
                    } else {
                        win.attack
                    };
                    if delta_ms < -hit_bound || delta_ms > hit_bound {
                        continue;
                    }
                    let mask = lane_mask32(lane, width, tol);
                    let available = available_rising_bits(
                        pass2_rising,
                        mask,
                        target_ms,
                        &consumed_rising_by_lane[..consumed_rising_len],
                    );
                    let mut hit_bits = available & mask;
                    if hit_bits == 0 {
                        continue;
                    }
                    if unit_kind == JudgeUnitKind::TapHead && delta_ms < -win.justice {
                        hit_bits = self.filter_fast_attack_protected_bits(
                            hit_bits,
                            eff_now_ms,
                            target_ms,
                            prev_adj_lane_mask16,
                            active_hold_neighbor_mask16,
                        );
                        if hit_bits == 0 {
                            continue;
                        }
                    }
                    let grade = classify_delta(delta_ms, &win, is_ex);
                    if consumed_rising_len < consumed_rising_by_lane.len() {
                        consumed_rising_by_lane[consumed_rising_len] = (hit_bits, target_ms);
                        consumed_rising_len += 1;
                    }
                    let ev = self.commit_judgement(idx, grade, delta_ms, eff_now_ms);
                    events.push(ev);
                }
                JudgeUnitKind::FlickHead => {
                    let flick_tol = tol.max(1);
                    let mask = lane_mask32(lane, width, flick_tol);
                    let widen_mask = lane_mask32(lane, width, flick_tol + 2);
                    let available = available_rising_bits(
                        pass2_rising,
                        mask,
                        target_ms,
                        &consumed_rising_by_lane[..consumed_rising_len],
                    );
                    let slash_hit = (slider_mask32 & mask) != 0 && (changed_slider & widen_mask) != 0;
                    if (available & mask) != 0 || slash_hit {
                        let grade = classify_delta(delta_ms, &win, false);
                        if (available & mask) != 0 && consumed_rising_len < consumed_rising_by_lane.len() {
                            consumed_rising_by_lane[consumed_rising_len] = (available & mask, target_ms);
                            consumed_rising_len += 1;
                        }
                        let ev = self.commit_judgement(idx, grade, delta_ms, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::SlideHead | JudgeUnitKind::ExSlideHead => {
                    // Slide head can be caught by pressing (within [-attack, +attack]) or
                    // continuously sliding across its lane at or after target_ms.
                    // ExSlide (`SXD`/`SXC`) promotes any non-Miss hit inside its window to JCR.
                    let is_ex = unit_kind == JudgeUnitKind::ExSlideHead;
                    let hit_bound = if is_ex {
                        win.attack.max(win.justice_critical)
                    } else {
                        win.attack
                    };
                    if delta_ms < -hit_bound || delta_ms > hit_bound {
                        continue;
                    }
                    let mask = lane_mask32(lane, width, tol);
                    let available = available_rising_bits(
                        pass2_rising,
                        mask,
                        target_ms,
                        &consumed_rising_by_lane[..consumed_rising_len],
                    );
                    let active_on_time = delta_ms >= 0.0 && (slider_mask32 & mask) != 0;
                    if (available & mask) != 0 || active_on_time {
                        let grade = if active_on_time && delta_ms <= win.justice_critical {
                            JudgeGrade::JusticeCritical
                        } else {
                            classify_delta(delta_ms, &win, is_ex)
                        };
                        if (available & mask) != 0 && consumed_rising_len < consumed_rising_by_lane.len() {
                            consumed_rising_by_lane[consumed_rising_len] = (available & mask, target_ms);
                            consumed_rising_len += 1;
                        }
                        let ev = self.commit_judgement(idx, grade, delta_ms, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::HoldTick | JudgeUnitKind::SlideTick => {
                    // Sustain ticks are judged at or after `target_ms` (within grace window).
                    if delta_ms >= 0.0 {
                        let mask = lane_mask32(lane, width, tol);
                        if (slider_mask32 & mask) != 0 {
                            let grade = classify_delta(delta_ms, &win, false);
                            let report_delta = if delta_ms <= win.justice_critical {
                                0.0
                            } else {
                                delta_ms
                            };
                            let ev = self.commit_judgement(idx, grade, report_delta, eff_now_ms);
                            events.push(ev);
                        }
                    }
                }
                JudgeUnitKind::Mine => {
                    // Protection 4: Authentic tight Damage/Mine active hit window [-16.67ms, +33.33ms],
                    // exact lane only (tol = 0), plus 50ms post-Hold/Slide release immunity!
                    let early_bound = win.miss.min(MINE_EARLY_WINDOW_MS);
                    let late_bound = win.miss.min(MINE_LATE_WINDOW_MS);
                    let exact_mask = lane_mask32(lane, width, 0);
                    let effective_touched = (slider_mask32 & exact_mask) & !mine_immune_mask32;
                    if delta_ms >= -early_bound
                        && delta_ms <= late_bound
                        && effective_touched != 0
                    {
                        let ev = self.commit_judgement(idx, JudgeGrade::Miss, delta_ms, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirUp => {
                    let high_beam_held = air_motion >= 0
                        && (air6 & 0b11_0000) != 0
                        && delta_ms >= 0.0
                        && delta_ms <= win.justice_critical;
                    let can_use = (air_up_triggered || high_beam_held)
                        && air_up_consumed_time
                            .map(|t| (target_ms - t).abs() <= 1.0)
                            .unwrap_or(true);
                    if can_use {
                        let grade = classify_delta(delta_ms, &win, false);
                        air_up_consumed_time = Some(target_ms);
                        let ev = self.commit_judgement(idx, grade, delta_ms, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirDown => {
                    let can_use = air_down_triggered
                        && air_down_consumed_time
                            .map(|t| (target_ms - t).abs() <= 1.0)
                            .unwrap_or(true);
                    if can_use {
                        let grade = classify_delta(delta_ms, &win, false);
                        air_down_consumed_time = Some(target_ms);
                        let ev = self.commit_judgement(idx, grade, delta_ms, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirHoldHead | JudgeUnitKind::AirHoldTick => {
                    if delta_ms >= 0.0 && air_present {
                        let grade = classify_delta(delta_ms, &win, false);
                        let report_delta = if delta_ms <= win.justice_critical {
                            0.0
                        } else {
                            delta_ms
                        };
                        let ev = self.commit_judgement(idx, grade, report_delta, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirAction => {
                    let can_use = air_action_triggered
                        && air_action_consumed_time
                            .map(|t| (target_ms - t).abs() <= 1.0)
                            .unwrap_or(true);
                    if can_use {
                        let grade = classify_delta(delta_ms, &win, false);
                        air_action_consumed_time = Some(target_ms);
                        let ev = self.commit_judgement(idx, grade, delta_ms, eff_now_ms);
                        events.push(ev);
                    }
                }
                JudgeUnitKind::AirCrush => {
                    if delta_ms >= 0.0 && air_present {
                        // Air-Crush awards JusticeCritical across its full active window.
                        let ev =
                            self.commit_judgement(idx, JudgeGrade::JusticeCritical, 0.0, eff_now_ms);
                        events.push(ev);
                    }
                }
            }
        }

        self.prev_slider_mask32 = slider_mask32;
        self.prev_lane_mask16 = current_lane_mask16;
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
            JudgeUnitKind::TapHead => self.config.tap.clone(),
            JudgeUnitKind::ExTapHead => self.config.ex_tap.clone(),
            JudgeUnitKind::FlickHead => self.config.flick.clone(),
            JudgeUnitKind::Mine => self.config.mine.clone(),
            JudgeUnitKind::HoldHead => self.config.tap.clone(),
            JudgeUnitKind::HoldTick => self.config.hold.clone(),
            JudgeUnitKind::SlideHead | JudgeUnitKind::SlideTick => self.config.slide.clone(),
            JudgeUnitKind::ExSlideHead => self.config.ex_tap.clone(),
            JudgeUnitKind::AirUp
            | JudgeUnitKind::AirDown
            | JudgeUnitKind::AirHoldHead
            | JudgeUnitKind::AirHoldTick
            | JudgeUnitKind::AirCrush => self.config.air.clone(),
            JudgeUnitKind::AirAction => self.config.air_action.clone(),
        }
    }

    fn filter_fast_attack_protected_bits(
        &self,
        bits: u32,
        eff_now_ms: f64,
        note_target_ms: f64,
        prev_adj_lane_mask16: u16,
        active_hold_neighbor_mask16: u16,
    ) -> u32 {
        let mut allowed = 0u32;
        for lane in 0..16usize {
            let lane_cells = bits & (3u32 << (lane * 2));
            if lane_cells == 0 {
                continue;
            }
            let lane_bit = 1u16 << lane;
            // Layer 2A: Lateral slide-in from adjacent held lane OR active Hold/Slide neighbor edge.
            if (lane_bit & (prev_adj_lane_mask16 | active_hold_neighbor_mask16)) != 0 {
                continue;
            }
            // Layer 2B: Post-hit same/neighbor-lane early-Attack lockout (66.67ms / 4 frames)
            // for non-simultaneous notes (note_target_ms > last_judged_note_time + 1.0).
            let lo = lane.saturating_sub(1);
            let hi = (lane + 1).min(15);
            let mut locked_out = false;
            for adj in lo..=hi {
                let last_t = self.last_judged_time_by_lane[adj];
                let last_note_t = self.last_judged_note_time_by_lane[adj];
                let elapsed = eff_now_ms - last_t;
                if elapsed >= 0.0
                    && elapsed <= POST_HIT_EARLY_ATTACK_LOCKOUT_MS
                    && note_target_ms > last_note_t + 1.0
                {
                    locked_out = true;
                    break;
                }
            }
            if locked_out {
                continue;
            }
            allowed |= lane_cells;
        }
        allowed
    }

    fn commit_judgement(
        &mut self,
        idx: usize,
        grade: JudgeGrade,
        delta_ms: f64,
        eff_now_ms: f64,
    ) -> JudgeEvent {
        let unit = &mut self.units[idx];
        unit.judged = true;

        let note_id = unit.note_id;
        let kind = unit.note_kind;
        let unit_kind = unit.unit_kind;
        let target_ms = unit.target_ms;
        let raw_lane = unit.lane;
        let raw_width = unit.width;
        let lane = raw_lane.round() as i32;
        let width = raw_width.round().max(1.0) as i32;
        let weight_x100 = unit.weight_x100 as u128;

        // Track post-hit lane timestamps (Protection 2B) and active Hold/Slide heads (Protection 2A).
        let is_ground_hit = grade != JudgeGrade::Miss
            && matches!(
                unit_kind,
                JudgeUnitKind::TapHead
                    | JudgeUnitKind::ExTapHead
                    | JudgeUnitKind::FlickHead
                    | JudgeUnitKind::HoldHead
                    | JudgeUnitKind::HoldTick
                    | JudgeUnitKind::SlideHead
                    | JudgeUnitKind::ExSlideHead
                    | JudgeUnitKind::SlideTick
            );
        if is_ground_hit {
            let hit_lanes16 = lane_range_mask16(raw_lane, raw_width, 0);
            for l in 0..16usize {
                if (hit_lanes16 & (1u16 << l)) != 0 {
                    self.last_judged_time_by_lane[l] = eff_now_ms;
                    self.last_judged_note_time_by_lane[l] = target_ms;
                }
            }
            if matches!(
                unit_kind,
                JudgeUnitKind::HoldHead
                    | JudgeUnitKind::SlideHead
                    | JudgeUnitKind::ExSlideHead
                    | JudgeUnitKind::ExTapHead
            ) {
                for span in &mut self.hold_slide_spans {
                    if span.note_id == note_id {
                        span.head_judged = true;
                        break;
                    }
                }
            }
        }

        let eps = 1e-6;
        let is_fast = delta_ms < -eps;
        let is_late = delta_ms > eps;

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

/// Map `[lane, lane + width)` on the 16-lane slider (with `tol_half_units`
/// tolerance in 32-cell half-lane units) to a 32-bit `slider_mask32` bitmask.
pub fn lane_mask32(lane: f64, width: f64, tol_half_units: i32) -> u32 {
    let start = ((lane * 2.0).floor() as i32 - tol_half_units).clamp(0, 32) as u32;
    let end = (((lane + width.max(0.0)) * 2.0).ceil() as i32 + tol_half_units).clamp(0, 32) as u32;
    if start >= end {
        return 0;
    }
    let span = end - start;
    if span >= 32 {
        u32::MAX
    } else {
        ((1u32 << span) - 1) << start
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

fn available_rising_bits(
    rising: u32,
    _mask: u32,
    target_ms: f64,
    consumed: &[(u32, f64)],
) -> u32 {
    let mut avail = rising;
    for &(bits, claimed_time) in consumed {
        // Simultaneous chord notes (within 1ms) may share rising touch cells.
        if (target_ms - claimed_time).abs() > 1.0 {
            avail &= !bits;
        }
    }
    avail
}

fn expand_chart_to_units(notes: &[NoteEvent]) -> Vec<JudgeUnit> {
    let mut out = Vec::with_capacity(notes.len() * 2);

    for note in notes {
        let base_lane = note.lane as f64;
        let base_width = note.width.max(1) as f64;
        let weight_x100 = note_weight_x100(note.kind);

        match note.kind {
            NoteKind::Tap => out.push(JudgeUnit {
                note_id: note.id,
                note_kind: note.kind,
                unit_kind: JudgeUnitKind::TapHead,
                target_ms: note.time_ms,
                lane: base_lane,
                width: base_width,
                weight_x100,
                judged: false,
            }),
            NoteKind::ExTap => out.push(JudgeUnit {
                note_id: note.id,
                note_kind: note.kind,
                unit_kind: JudgeUnitKind::ExTapHead,
                target_ms: note.time_ms,
                lane: base_lane,
                width: base_width,
                weight_x100,
                judged: false,
            }),
            NoteKind::Flick => out.push(JudgeUnit {
                note_id: note.id,
                note_kind: note.kind,
                unit_kind: JudgeUnitKind::FlickHead,
                target_ms: note.time_ms,
                lane: base_lane,
                width: base_width,
                weight_x100,
                judged: false,
            }),
            NoteKind::Mine => out.push(JudgeUnit {
                note_id: note.id,
                note_kind: note.kind,
                unit_kind: JudgeUnitKind::Mine,
                target_ms: note.time_ms,
                lane: base_lane,
                width: base_width,
                weight_x100,
                judged: false,
            }),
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
                    &mut out,
                );
            }
            NoteKind::AirUp | NoteKind::AirUpLeft | NoteKind::AirUpRight => out.push(JudgeUnit {
                note_id: note.id,
                note_kind: note.kind,
                unit_kind: JudgeUnitKind::AirUp,
                target_ms: note.time_ms,
                lane: base_lane,
                width: base_width,
                weight_x100,
                judged: false,
            }),
            NoteKind::AirDown | NoteKind::AirDownLeft | NoteKind::AirDownRight => {
                out.push(JudgeUnit {
                    note_id: note.id,
                    note_kind: note.kind,
                    unit_kind: JudgeUnitKind::AirDown,
                    target_ms: note.time_ms,
                    lane: base_lane,
                    width: base_width,
                    weight_x100,
                    judged: false,
                })
            }
            NoteKind::AirHold => {
                expand_long_note(
                    note,
                    JudgeUnitKind::AirHoldHead,
                    JudgeUnitKind::AirHoldTick,
                    weight_x100,
                    &mut out,
                );
            }
            NoteKind::AirAction => out.push(JudgeUnit {
                note_id: note.id,
                note_kind: note.kind,
                unit_kind: JudgeUnitKind::AirAction,
                target_ms: note.time_ms,
                lane: base_lane,
                width: base_width,
                weight_x100,
                judged: false,
            }),
            NoteKind::AirCrush => {
                if note.judge_ticks_ms.is_empty() {
                    // Decorative visual-only `ALD` (density == 0) emits 0 judge units (`specs/c2s_judge_math.md` §2.2).
                    let is_visual_only_ald = note.raw_opcode.eq_ignore_ascii_case("ALD")
                        || note.end_time_ms > note.time_ms + 0.5;
                    if !is_visual_only_ald {
                        out.push(JudgeUnit {
                            note_id: note.id,
                            note_kind: note.kind,
                            unit_kind: JudgeUnitKind::AirCrush,
                            target_ms: note.time_ms,
                            lane: base_lane,
                            width: base_width,
                            weight_x100,
                            judged: false,
                        });
                    }
                } else {
                    for &t in &note.judge_ticks_ms {
                        let (l, w) = interpolate_path(note, t);
                        out.push(JudgeUnit {
                            note_id: note.id,
                            note_kind: note.kind,
                            unit_kind: JudgeUnitKind::AirCrush,
                            target_ms: t,
                            lane: l,
                            width: w.max(1.0),
                            weight_x100,
                            judged: false,
                        });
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
    out: &mut Vec<JudgeUnit>,
) {
    let (head_lane, head_width) = interpolate_path(note, note.time_ms);
    out.push(JudgeUnit {
        note_id: note.id,
        note_kind: note.kind,
        unit_kind: head_kind,
        target_ms: note.time_ms,
        lane: head_lane,
        width: head_width.max(1.0),
        weight_x100,
        judged: false,
    });

    if note.judge_ticks_ms.is_empty() {
        if note.end_time_ms > note.time_ms + 0.5 {
            let (end_lane, end_width) = interpolate_path(note, note.end_time_ms);
            out.push(JudgeUnit {
                note_id: note.id,
                note_kind: note.kind,
                unit_kind: tick_kind,
                target_ms: note.end_time_ms,
                lane: end_lane,
                width: end_width.max(1.0),
                weight_x100,
                judged: false,
            });
        }
    } else {
        for &t in &note.judge_ticks_ms {
            // Skip duplicate head timestamp if compiler included time_ms in judge_ticks_ms.
            if (t - note.time_ms).abs() <= 0.5 {
                continue;
            }
            let (l, w) = interpolate_path(note, t);
            out.push(JudgeUnit {
                note_id: note.id,
                note_kind: note.kind,
                unit_kind: tick_kind,
                target_ms: t,
                lane: l,
                width: w.max(1.0),
                weight_x100,
                judged: false,
            });
        }
    }
}

#[inline]
fn note_weight_x100(_kind: NoteKind) -> u64 {
    // Standard uniform weight = 1.00 per judgement unit (scaled x100).
    // Easily customizable if per-kind weighting is specified in specs/c2s_judge_math.md.
    100
}
