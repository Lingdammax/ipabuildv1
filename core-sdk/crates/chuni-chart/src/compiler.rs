//! Dual-view `.c2s` timeline compiler matching `chusanApp.exe` (`0x011fb9b0`, `0x011f1a70`,
//! `0x011faac0`, `0x011f5cf0`):
//! - Judge view: exact audio timestamps `time_ms`, `end_time_ms`, `prog_judge_ticks` (including
//!   `is_judge = false` `KeepChecker::resetMaxRelease()` control points), backward-compatible
//!   `judge_ticks_ms`, `total_judge_count`, `duration_ms`, and `is_tutorial`.
//! - Render view: strictly piecewise-linear chained Slide / HeavenHold / AirHold / AirSlide /
//!   AirCrush / AirSolid geometry (`path: Vec<PathControlPoint>`, zero Catmull-Rom bulge) plus
//!   `speed_events`, `SLA` `hi_speed_group`, and `DCM`/`DCS` `scroll_speed`.

use crate::parser::{RawChart, RawNoteOp};
use crate::timeline::Timeline;
use chuni_types::{
    ChartMeta, CompiledChart, NoteEvent, NoteKind, PathControlPoint, ProgJudgeTick,
};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

fn default_curve_subdivisions() -> usize {
    8
}

/// Compilation options for `.c2s` charts.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ChartCompileOpts {
    /// Global timing offset in milliseconds added to all compiled timestamps (default `0.0`).
    #[serde(default)]
    pub offset_ms: f64,
    /// Horizontally mirror the 16-lane playfield (`lane' = 16 - lane - width`).
    #[serde(default)]
    pub mirror: bool,
    /// Legacy option retained for serde/API compatibility. `SLC`/`SXC`/`ASC` paths are compiled
    /// as authentic piecewise-linear polylines (zero Catmull-Rom subdivision).
    #[serde(default = "default_curve_subdivisions")]
    pub curve_subdivisions: usize,
    /// Optional override for `PROGJUDGE_BPM` (> 0).
    #[serde(default)]
    pub override_progjudge_bpm: Option<f64>,
    /// Optional override for `PROGJUDGE_AER` (any finite value: `>= 0.0` active, `< 0.0` disabled).
    #[serde(default)]
    pub override_progjudge_aer: Option<f64>,
}

impl Default for ChartCompileOpts {
    fn default() -> Self {
        Self {
            offset_ms: 0.0,
            mirror: false,
            curve_subdivisions: default_curve_subdivisions(),
            override_progjudge_bpm: None,
            override_progjudge_aer: None,
        }
    }
}

/// Authentic `chusanApp.exe` `fold_step` (`0x011fa3f0`).
///
/// Starts at `step = 384` (fixed regardless of `RESOLUTION`) and halves `step` while
/// `bpm < progjudge_bpm * 4.0`. Never multiplies by `PROGJUDGE_AER`.
#[inline]
pub fn fold_step(bpm: f64, progjudge_bpm: f64) -> i64 {
    let mut step: i64 = 384;
    let limit = progjudge_bpm * 4.0;
    let mut b = bpm;
    if !b.is_finite() || b <= 0.0 || !limit.is_finite() || limit <= 0.0 {
        return step;
    }
    while b < limit && step > 1 {
        b += b;
        step /= 2;
    }
    step.max(1)
}

/// Computes the CHUNITHM `PROGJUDGE` sampling step in ticks at a given BPM.
///
/// Retains the 4-argument public signature for crate compatibility and delegates directly
/// to authentic [`fold_step`] (`0x011fa3f0`), ignoring `_progjudge_aer` and `_resolution`.
#[inline]
pub fn compute_progjudge_step_ticks(
    bpm: f64,
    progjudge_bpm: f64,
    _progjudge_aer: f64,
    _resolution: i64,
) -> i64 {
    fold_step(bpm, progjudge_bpm)
}

/// Evaluates a 1D Catmull-Rom spline at `t in [0, 1]` through knots `(p0, p1, p2, p3)`.
///
/// Retained as a standalone math export for crate API compatibility; NOT used for Slide/AirSlide
/// compilation (authentic `chusanApp.exe` `SlidePreCalc` is strictly piecewise-linear).
#[inline]
pub fn catmull_rom(p0: f64, p1: f64, p2: f64, p3: f64, t: f64) -> f64 {
    let t2 = t * t;
    let t3 = t2 * t;
    0.5 * ((2.0 * p1)
        + (-p0 + p2) * t
        + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
        + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)
}

/// Runtime spatial lookup on a compiled `path` at `time_ms` (binary search + linear interpolation
/// between adjacent `PathControlPoint`s, returning `(lane, width, height)`).
pub fn interpolate_path(path: &[PathControlPoint], time_ms: f64) -> Option<(f64, f64, f64)> {
    if path.is_empty() {
        return None;
    }
    if time_ms <= path[0].time_ms {
        let p = &path[0];
        return Some((p.lane, p.width, p.height));
    }
    let last = path.last().unwrap();
    if time_ms >= last.time_ms {
        return Some((last.lane, last.width, last.height));
    }
    let idx = path.partition_point(|p| p.time_ms <= time_ms);
    let a = &path[idx.saturating_sub(1)];
    let b = &path[idx];
    let span = b.time_ms - a.time_ms;
    let alpha = if span > 1e-9 {
        ((time_ms - a.time_ms) / span).clamp(0.0, 1.0)
    } else {
        0.0
    };
    Some((
        a.lane + alpha * (b.lane - a.lane),
        a.width + alpha * (b.width - a.width),
        a.height + alpha * (b.height - a.height),
    ))
}

/// Pre-mirror resolved `SLA` speed layer area `[start_tick, end_tick)` covering lanes
/// `[lane, lane + width)` for `hi_speed_group = group`.
#[derive(Debug, Clone, Copy)]
struct SlaArea {
    start_tick: i64,
    end_tick: i64,
    lane: i32,
    width: i32,
    group: i32,
}

#[inline]
fn resolve_hi_speed_group(sla_areas: &[SlaArea], abs_tick: i64, lane: i32, width: i32) -> i32 {
    let mut group = 0;
    let note_end = lane + width;
    for sla in sla_areas {
        if sla.start_tick <= abs_tick
            && abs_tick < sla.end_tick
            && sla.lane <= lane
            && note_end <= sla.lane + sla.width
        {
            group = sla.group;
        }
    }
    group
}

#[inline]
fn resolve_visual_speed_attrs(
    sla_areas: &[SlaArea],
    timeline: &Timeline,
    abs_tick: i64,
    lane: i32,
    width: i32,
) -> (i32, f64) {
    (
        resolve_hi_speed_group(sla_areas, abs_tick, lane, width),
        timeline.dcm_speed_at_tick(abs_tick),
    )
}

/// Authentic `MeasureBeat::neq` (`0x011e8e90`): `1/192 beat = 0.5 tick` tolerance.
/// On integer ticks this enforces exact zero-tick gap (`|a - b| <= 0.5`).
#[inline]
fn ticks_match_chusan(a: i64, b: i64) -> bool {
    ((a - b) as f64).abs() <= 0.5
}

/// Authentic `cvttss2si(h * 10.0f + 0.5f)` height quantization used for chaining matches.
#[inline]
fn quantize_height_x10(h: f64) -> i32 {
    (h * 10.0 + 0.5).floor() as i32
}

/// Maps `.c2s` parent opcode strings to `chusanApp.exe` internal `NoteType` IDs (`0..=13`).
fn parent_type_code(s: Option<&str>) -> i32 {
    match s.map(|v| v.trim()) {
        Some(v) if v.eq_ignore_ascii_case("TAP") => 0,
        Some(v) if v.eq_ignore_ascii_case("HLD") || v.eq_ignore_ascii_case("HXD") => 1,
        Some(v)
            if v.eq_ignore_ascii_case("SLD")
                || v.eq_ignore_ascii_case("SLC")
                || v.eq_ignore_ascii_case("SXD")
                || v.eq_ignore_ascii_case("SXC") =>
        {
            2
        }
        Some(v)
            if v.eq_ignore_ascii_case("AIR")
                || v.eq_ignore_ascii_case("AUP")
                || v.eq_ignore_ascii_case("AUR")
                || v.eq_ignore_ascii_case("AUL")
                || v.eq_ignore_ascii_case("ADW")
                || v.eq_ignore_ascii_case("ADR")
                || v.eq_ignore_ascii_case("ADL") =>
        {
            3
        }
        Some(v)
            if v.eq_ignore_ascii_case("CHR")
                || v.eq_ignore_ascii_case("XTP")
                || v.eq_ignore_ascii_case("XTR") =>
        {
            4
        }
        Some(v) if v.eq_ignore_ascii_case("AHD") || v.eq_ignore_ascii_case("AHX") => 5,
        Some(v) if v.eq_ignore_ascii_case("FLK") => 6,
        Some(v) if v.eq_ignore_ascii_case("ASD") || v.eq_ignore_ascii_case("ASC") => 8,
        Some(v) if v.eq_ignore_ascii_case("ALD") || v.eq_ignore_ascii_case("ACR") => 9,
        Some(v) if v.eq_ignore_ascii_case("ASO") => 10,
        Some(v) if v.eq_ignore_ascii_case("MNE") || v.eq_ignore_ascii_case("DMG") => 11,
        Some(v) if v.eq_ignore_ascii_case("SLA") => 12,
        Some(v) if v.eq_ignore_ascii_case("HHD") || v.eq_ignore_ascii_case("HHX") => 13,
        _ => -1,
    }
}

/// Maps `chusanApp.exe` internal ground `NoteType` ID to `chuni_types::NoteKind` for `air_parent_kind`.
fn ground_code_to_note_kind(code: i32) -> Option<NoteKind> {
    match code {
        0 => Some(NoteKind::Tap),
        1 | 13 => Some(NoteKind::Hold),
        2 => Some(NoteKind::Slide),
        4 => Some(NoteKind::ExTap),
        6 => Some(NoteKind::Flick),
        11 => Some(NoteKind::Mine),
        _ => None,
    }
}

/// One piecewise-linear segment inside a ground chain (`SLD/SLC/SXD/SXC`, `HHD/HHX`, `ALD`, `ASO`).
#[derive(Debug, Clone)]
struct GroundSeg {
    start_tick: i64,
    end_tick: i64,
    start_lane: i32,
    start_width: i32,
    start_height: f64,
    end_lane: i32,
    end_width: i32,
    end_height: f64,
    end_height_x10: i32,
    end_height2_x10: i32,
    /// `true` for `SLD`/`SXD` (emits `kind=3` joint and resets step grid); `false` for `SLC`/`SXC`.
    is_joint: bool,
    /// `true` for `SLC`/`SXC` visual relay-hiding flag (geometry remains strictly piecewise-linear).
    is_curve: bool,
}

/// One piecewise-linear segment inside an `AHD`/`AHX`/`ASD`/`ASC` chain.
#[derive(Debug, Clone)]
struct AirSeg {
    start_tick: i64,
    end_tick: i64,
    start_lane: i32,
    start_width: i32,
    start_height: f64,
    end_lane: i32,
    end_width: i32,
    end_height: f64,
    end_height_x10: i32,
    /// `true` for `AHD`/`ASD` (emits `AirAction` at segment end); `false` for `AHX`/`ASC`.
    is_action: bool,
    is_curve: bool,
}

#[derive(Debug, Clone)]
struct AttachedAirImpulse {
    kind: NoteKind,
    raw_opcode: String,
    measure: i32,
    tick: i32,
    abs_tick: i64,
    lane: i32,
    width: i32,
}

#[derive(Debug, Clone)]
struct AttachedAirSustain {
    /// `5` = `AHD`/`AHX`, `8` = `ASD`/`ASC`.
    air_type: i32,
    raw_opcode: String,
    measure: i32,
    tick: i32,
    start_tick: i64,
    end_tick: i64,
    lane: i32,
    width: i32,
    start_height: f64,
    /// For `air_type == 5`, tracks whether the latest appended segment is `AHD` (`true`) vs `AHX` (`false`).
    /// For `air_type == 8`, mirrors `segs.last().is_action`.
    has_end_action: bool,
    segs: Vec<AirSeg>,
    /// Ground parent kind (for orphan fallback or attached ground note).
    air_parent_kind: Option<NoteKind>,
}

/// Mutable draft note matching `chusanApp.exe` `NoteData` during `parseNotePass` (`0x011fc8a0`).
#[derive(Debug, Clone)]
struct DraftNote {
    /// Authentic `chusanApp.exe` `NoteType` (`0,1,2,4,6,7,9,10,11,13`).
    note_type: i32,
    raw_opcode: String,
    is_ex: bool,
    is_heaven_hold: bool,
    modifier: Option<String>,
    measure: i32,
    tick: i32,
    start_tick: i64,
    end_tick: i64,
    lane: i32,
    width: i32,
    end_lane: i32,
    end_width: i32,
    start_height: f64,
    slide_group: i32,
    ground_segs: Vec<GroundSeg>,
    ald_density: i64,
    ald_color: String,
    /// `-1` = none, `3` = `AIR*`, `5` = `AHD/AHX`, `8` = `ASD/ASC` (strictly mutually exclusive).
    air_type: i32,
    attached_impulse: Option<AttachedAirImpulse>,
    attached_sustain: Option<AttachedAirSustain>,
}

#[derive(Debug, Clone, Copy)]
enum ParentLink {
    None,
    Ground(usize),
    AirHold(usize),
}

/// Builds a strictly piecewise-linear render/judge polyline from ground segments (zero Catmull-Rom).
fn build_ground_linear_path(
    timeline: &Timeline,
    sla_areas: &[SlaArea],
    segments: &[GroundSeg],
    offset_ms: f64,
) -> Vec<PathControlPoint> {
    if segments.is_empty() {
        return Vec::new();
    }
    let mut path = Vec::with_capacity(segments.len() + 1);
    let s0 = &segments[0];
    let (g0, d0) = resolve_visual_speed_attrs(
        sla_areas,
        timeline,
        s0.start_tick,
        s0.start_lane,
        s0.start_width,
    );
    path.push(PathControlPoint {
        abs_tick: s0.start_tick,
        time_ms: timeline.abs_tick_to_time_ms(s0.start_tick) + offset_ms,
        lane: s0.start_lane as f64,
        width: s0.start_width as f64,
        is_curve: s0.is_curve,
        height: s0.start_height,
        hi_speed_group: g0,
        scroll_speed: d0,
    });
    for seg in segments {
        let (ge, de) = resolve_visual_speed_attrs(
            sla_areas,
            timeline,
            seg.end_tick,
            seg.end_lane,
            seg.end_width,
        );
        path.push(PathControlPoint {
            abs_tick: seg.end_tick,
            time_ms: timeline.abs_tick_to_time_ms(seg.end_tick) + offset_ms,
            lane: seg.end_lane as f64,
            width: seg.end_width as f64,
            is_curve: seg.is_curve,
            height: seg.end_height,
            hi_speed_group: ge,
            scroll_speed: de,
        });
    }
    path
}

/// Builds a strictly piecewise-linear render polyline from AirHold/AirSlide segments (zero Catmull-Rom).
fn build_air_linear_path(
    timeline: &Timeline,
    sla_areas: &[SlaArea],
    segments: &[AirSeg],
    offset_ms: f64,
) -> Vec<PathControlPoint> {
    if segments.is_empty() {
        return Vec::new();
    }
    let mut path = Vec::with_capacity(segments.len() + 1);
    let s0 = &segments[0];
    let (g0, d0) = resolve_visual_speed_attrs(
        sla_areas,
        timeline,
        s0.start_tick,
        s0.start_lane,
        s0.start_width,
    );
    path.push(PathControlPoint {
        abs_tick: s0.start_tick,
        time_ms: timeline.abs_tick_to_time_ms(s0.start_tick) + offset_ms,
        lane: s0.start_lane as f64,
        width: s0.start_width as f64,
        is_curve: s0.is_curve,
        height: s0.start_height,
        hi_speed_group: g0,
        scroll_speed: d0,
    });
    for seg in segments {
        let (ge, de) = resolve_visual_speed_attrs(
            sla_areas,
            timeline,
            seg.end_tick,
            seg.end_lane,
            seg.end_width,
        );
        path.push(PathControlPoint {
            abs_tick: seg.end_tick,
            time_ms: timeline.abs_tick_to_time_ms(seg.end_tick) + offset_ms,
            lane: seg.end_lane as f64,
            width: seg.end_width as f64,
            is_curve: seg.is_curve,
            height: seg.end_height,
            hi_speed_group: ge,
            scroll_speed: de,
        });
    }
    path
}

fn mirror_lane_i32(lane: i32, width: i32) -> i32 {
    (16 - lane - width).clamp(0, 15)
}

fn mirror_lane_f64(lane: f64, width: f64) -> f64 {
    (16.0 - lane - width).clamp(0.0, 16.0)
}

fn mirror_kind(kind: NoteKind) -> NoteKind {
    match kind {
        NoteKind::AirUpLeft => NoteKind::AirUpRight,
        NoteKind::AirUpRight => NoteKind::AirUpLeft,
        NoteKind::AirDownLeft => NoteKind::AirDownRight,
        NoteKind::AirDownRight => NoteKind::AirDownLeft,
        other => other,
    }
}

/// Generates `prog_air` ticks for an `AHD`/`AHX`/`ASD`/`ASC` sustain chain (`0x011f1b08..0x011f3780`),
/// applying air-tail `PROGJUDGE_AER` exclusion (only when `!has_end_action`) and `TUTORIAL SFL==0`
/// open-interval suppression.
fn build_air_prog_ticks(
    timeline: &Timeline,
    sustain: &AttachedAirSustain,
    progjudge_bpm: f64,
    progjudge_aer: f64,
    is_tutorial: bool,
    sfl_zero_ms: &[(f64, f64)],
    offset_ms: f64,
) -> Vec<ProgJudgeTick> {
    let mut prog_air = Vec::new();
    let segs = &sustain.segs;
    if segs.is_empty() {
        return prog_air;
    }

    const MAX_TICKS: usize = 65_536;
    let mut guard = 0usize;

    let mut skip_first = true;
    let mut cur = segs[0]
        .start_tick
        .saturating_add(fold_step(timeline.bpm_at_tick(segs[0].start_tick), progjudge_bpm));

    for (si, seg) in segs.iter().enumerate() {
        if si > 0 && segs[si - 1].is_action {
            // Intermediate AirAction joint (`kind=6, is_judge=false`): resets `KeepChecker`
            // and step grid, and skips the first body tick after the AirAction (`0x011f36a6`).
            prog_air.push(ProgJudgeTick {
                abs_tick: seg.start_tick,
                time_ms: timeline.abs_tick_to_time_ms(seg.start_tick) + offset_ms,
                kind: 6,
                is_judge: false,
            });
            skip_first = true;
            cur = seg
                .start_tick
                .saturating_add(fold_step(timeline.bpm_at_tick(seg.start_tick), progjudge_bpm));
        }
        while cur < seg.end_tick && guard < MAX_TICKS {
            guard += 1;
            prog_air.push(ProgJudgeTick {
                abs_tick: cur,
                time_ms: timeline.abs_tick_to_time_ms(cur) + offset_ms,
                kind: 5,
                is_judge: !skip_first,
            });
            skip_first = false;
            let step = fold_step(timeline.bpm_at_tick(cur), progjudge_bpm);
            cur = cur.saturating_add(step);
        }
    }

    let final_end = segs.last().unwrap().end_tick;
    prog_air.push(ProgJudgeTick {
        abs_tick: final_end,
        time_ms: timeline.abs_tick_to_time_ms(final_end) + offset_ms,
        kind: 7,
        is_judge: false,
    });

    // Air `PROGJUDGE_AER` tail exclusion (`0x011f3a7a..0x011f3c7b`):
    // ONLY when ending segment has NO tail AirAction (`AHX` or final `ASC`).
    let no_end_action = (sustain.air_type == 5 && !sustain.has_end_action)
        || (sustain.air_type == 8 && !segs.last().unwrap().is_action);
    if no_end_action && progjudge_aer >= 0.0 {
        for p in &mut prog_air {
            let step = fold_step(timeline.bpm_at_tick(p.abs_tick), progjudge_bpm);
            let aer_margin = ((step as f64) * progjudge_aer).floor() as i64;
            if p.abs_tick.saturating_add(aer_margin) >= sustain.end_tick {
                p.is_judge = false;
            }
        }
    }

    if is_tutorial && !sfl_zero_ms.is_empty() {
        for p in &mut prog_air {
            let raw_ms = p.time_ms - offset_ms;
            if sfl_zero_ms.iter().any(|&(s0, s1)| s0 < raw_ms && raw_ms < s1) {
                p.is_judge = false;
            }
        }
    }

    prog_air
}

/// Emits one `NoteKind::AirHold` (`AHD`/`AHX`/`ASD`/`ASC`) and any `is_action` `NoteKind::AirAction`s.
#[allow(clippy::too_many_arguments)]
fn materialize_air_sustain(
    sustain: &AttachedAirSustain,
    parent_link: ParentLink,
    air_hold_slot: usize,
    timeline: &Timeline,
    sla_areas: &[SlaArea],
    progjudge_bpm: f64,
    progjudge_aer: f64,
    is_tutorial: bool,
    sfl_zero_ms: &[(f64, f64)],
    offset_ms: f64,
    out: &mut Vec<(u8, ParentLink, Option<usize>, Option<usize>, usize, NoteEvent)>,
    order_counter: &mut usize,
) {
    let time_ms = timeline.abs_tick_to_time_ms(sustain.start_tick) + offset_ms;
    let end_time_ms = timeline.abs_tick_to_time_ms(sustain.end_tick) + offset_ms;
    let prog_air = build_air_prog_ticks(
        timeline,
        sustain,
        progjudge_bpm,
        progjudge_aer,
        is_tutorial,
        sfl_zero_ms,
        offset_ms,
    );

    // Authentic `AHD/AHX/ASD/ASC`: retains `+1` initial AirUp head judge at `start_tick`
    // (`time_ms`), followed by all `prog_air` body ticks with `is_judge == true`.
    let mut judge_ticks_ms = Vec::with_capacity(prog_air.len() + 1);
    judge_ticks_ms.push(time_ms);
    for p in &prog_air {
        if p.is_judge {
            judge_ticks_ms.push(p.time_ms);
        }
    }

    let path = build_air_linear_path(timeline, sla_areas, &sustain.segs, offset_ms);
    let (hi_speed_group, scroll_speed) = path
        .first()
        .map(|p| (p.hi_speed_group, p.scroll_speed))
        .unwrap_or_else(|| {
            resolve_visual_speed_attrs(
                sla_areas,
                timeline,
                sustain.start_tick,
                sustain.lane,
                sustain.width,
            )
        });

    let has_end_action = if sustain.air_type == 8 {
        sustain.segs.last().map(|s| s.is_action).unwrap_or(false)
    } else {
        sustain.has_end_action
    };

    let ord = *order_counter;
    *order_counter += 1;
    out.push((
        1,
        parent_link,
        None,
        Some(air_hold_slot),
        ord,
        NoteEvent {
            id: 0,
            kind: NoteKind::AirHold,
            measure: sustain.measure,
            tick: sustain.tick,
            abs_tick: sustain.start_tick,
            time_ms,
            end_abs_tick: sustain.end_tick,
            end_time_ms,
            lane: sustain.lane,
            width: sustain.width,
            height: sustain.start_height,
            raw_opcode: sustain.raw_opcode.clone(),
            judge_ticks_ms,
            path,
            parent_id: None,
            hi_speed_group,
            scroll_speed,
            is_air_slide: sustain.air_type == 8,
            prog_judge_ticks: prog_air,
            has_end_action,
            air_parent_kind: sustain.air_parent_kind,
            ..NoteEvent::default()
        },
    ));

    // Emit one `AirAction` for EVERY segment with `is_action == true` (i.e. `AHD` and `ASD` ONLY;
    // `AHX` and `ASC` NEVER emit ghost `AirAction`s). No fictitious `air_hold_tail_suppressors`.
    const RES: i64 = 384;
    for seg in &sustain.segs {
        if !seg.is_action {
            continue;
        }
        let seg_end_ms = timeline.abs_tick_to_time_ms(seg.end_tick) + offset_ms;
        let (aac_group, aac_speed) = resolve_visual_speed_attrs(
            sla_areas,
            timeline,
            seg.end_tick,
            seg.end_lane,
            seg.end_width,
        );
        let a_ord = *order_counter;
        *order_counter += 1;
        out.push((
            2,
            ParentLink::AirHold(air_hold_slot),
            None,
            None,
            a_ord,
            NoteEvent {
                id: 0,
                kind: NoteKind::AirAction,
                measure: (seg.end_tick / RES) as i32,
                tick: (seg.end_tick % RES) as i32,
                abs_tick: seg.end_tick,
                time_ms: seg_end_ms,
                end_abs_tick: seg.end_tick,
                end_time_ms: seg_end_ms,
                lane: seg.end_lane,
                width: seg.end_width,
                height: seg.end_height,
                raw_opcode: "AAC".to_string(),
                judge_ticks_ms: vec![seg_end_ms],
                path: Vec::new(),
                parent_id: None,
                hi_speed_group: aac_group,
                scroll_speed: aac_speed,
                ..NoteEvent::default()
            },
        ));
    }
}

/// Compiles a parsed [`RawChart`] into a [`CompiledChart`] with both judge and render views.
pub fn compile_raw_chart(
    raw: &RawChart,
    music_id: i32,
    diff_idx: i32,
    constant: f64,
    opts: &ChartCompileOpts,
) -> CompiledChart {
    let timeline = Timeline::build(raw);

    // Pre-mirror SLA areas resolved in chart-native lane coordinates before `opts.mirror`.
    let sla_areas: Vec<SlaArea> = raw
        .speed_areas
        .iter()
        .filter(|s| s.duration_ticks > 0)
        .map(|s| {
            let start_tick = timeline.measure_tick_to_abs_tick(s.measure, s.tick);
            SlaArea {
                start_tick,
                end_tick: start_tick.saturating_add(s.duration_ticks),
                lane: s.lane,
                width: s.width,
                group: s.group,
            }
        })
        .collect();

    let progjudge_bpm = opts
        .override_progjudge_bpm
        .filter(|v| *v > 0.0 && v.is_finite())
        .unwrap_or(raw.header.progjudge_bpm);
    let progjudge_aer = opts
        .override_progjudge_aer
        .filter(|v| v.is_finite())
        .unwrap_or(raw.header.progjudge_aer);
    let is_tutorial = raw.header.tutorial;

    // Precompute `SFL == 0` raw-ms intervals for `TUTORIAL != 0` strict open-interval suppression
    // (`0x011fb740`: `sfl.start_ms < p.time_ms && p.time_ms < sfl.end_ms && sfl.speed == 0.0`).
    let sfl_zero_ms: Vec<(f64, f64)> = if is_tutorial {
        raw.speed_events
            .iter()
            .filter(|s| {
                s.opcode.eq_ignore_ascii_case("SFL")
                    && s.duration_ticks > 0
                    && s.speed.abs() < 1e-6
            })
            .map(|s| {
                let st = timeline.measure_tick_to_abs_tick(s.measure, s.tick);
                let en = st.saturating_add(s.duration_ticks);
                (
                    timeline.abs_tick_to_time_ms(st),
                    timeline.abs_tick_to_time_ms(en),
                )
            })
            .collect()
    } else {
        Vec::new()
    };

    // Pass 1: Authentic `FumenData::parseNotePass` (`0x011fc8a0`):
    // Process raw notes strictly in file appearance order (`line_no`) with forward-scan chaining
    // and attachment, enforcing `0.5 tick` (`1/192 beat`) tolerance, `slide_group`, `parent_type`,
    // and `air_type == -1` mutual exclusion.
    let mut drafts: Vec<DraftNote> = Vec::with_capacity(raw.notes.len());
    // Synthetic-test fallbacks for orphan AIR/AHD/ASD lines with no preceding ground parent
    // (0 occurrences across the entire official corpus).
    let mut orphan_impulses: Vec<(AttachedAirImpulse, Option<NoteKind>)> = Vec::new();
    let mut orphan_sustains: Vec<AttachedAirSustain> = Vec::new();

    for n in &raw.notes {
        let st = timeline.measure_tick_to_abs_tick(n.measure, n.tick);
        match n.op {
            RawNoteOp::Tap | RawNoteOp::ExTap | RawNoteOp::Flick | RawNoteOp::Mine => {
                let nt = match n.op {
                    RawNoteOp::Tap => 0,
                    RawNoteOp::ExTap => 4,
                    RawNoteOp::Flick => 6,
                    RawNoteOp::Mine => 11,
                    _ => unreachable!(),
                };
                drafts.push(DraftNote {
                    note_type: nt,
                    raw_opcode: n.raw_opcode.clone(),
                    is_ex: matches!(n.op, RawNoteOp::ExTap),
                    is_heaven_hold: false,
                    modifier: n.modifier.clone(),
                    measure: n.measure,
                    tick: n.tick,
                    start_tick: st,
                    end_tick: st,
                    lane: n.lane,
                    width: n.width,
                    end_lane: n.lane,
                    end_width: n.width,
                    start_height: 0.0,
                    slide_group: 0,
                    ground_segs: Vec::new(),
                    ald_density: 0,
                    ald_color: String::new(),
                    air_type: -1,
                    attached_impulse: None,
                    attached_sustain: None,
                });
            }
            RawNoteOp::Hold | RawNoteOp::ExHold => {
                let en = st.saturating_add(n.duration_ticks);
                drafts.push(DraftNote {
                    note_type: 1,
                    raw_opcode: n.raw_opcode.clone(),
                    is_ex: matches!(n.op, RawNoteOp::ExHold),
                    is_heaven_hold: false,
                    modifier: n.modifier.clone(),
                    measure: n.measure,
                    tick: n.tick,
                    start_tick: st,
                    end_tick: en,
                    lane: n.lane,
                    width: n.width,
                    end_lane: n.lane,
                    end_width: n.width,
                    start_height: 0.0,
                    slide_group: 0,
                    ground_segs: Vec::new(),
                    ald_density: 0,
                    ald_color: String::new(),
                    air_type: -1,
                    attached_impulse: None,
                    attached_sustain: None,
                });
            }
            RawNoteOp::HeavenHold | RawNoteOp::ExHeavenHold => {
                let en = st.saturating_add(n.duration_ticks);
                let is_ex = matches!(n.op, RawNoteOp::ExHeavenHold);
                let sh_x10 = quantize_height_x10(n.start_height);
                let eh_x10 = quantize_height_x10(n.end_height);
                let seg = GroundSeg {
                    start_tick: st,
                    end_tick: en,
                    start_lane: n.lane,
                    start_width: n.width,
                    start_height: n.start_height,
                    end_lane: n.end_lane,
                    end_width: n.end_width,
                    end_height: n.end_height,
                    end_height_x10: eh_x10,
                    end_height2_x10: 0,
                    is_joint: true,
                    is_curve: false,
                };
                // Forward scan `0x011fd5a0..0x011fd67a` for HHD/HHX visual segment chaining.
                let matched = drafts.iter_mut().find(|d| {
                    if d.note_type != 13
                        || d.is_ex != is_ex
                        || d.slide_group != n.slide_group
                        || d.ground_segs.is_empty()
                    {
                        return false;
                    }
                    if is_ex && d.modifier != n.modifier {
                        return false;
                    }
                    let last = d.ground_segs.last().unwrap();
                    last.end_lane == n.lane
                        && last.end_width == n.width
                        && ticks_match_chusan(last.end_tick, st)
                        && last.end_height_x10 == sh_x10
                });
                if let Some(parent) = matched {
                    parent.ground_segs.push(seg);
                    parent.end_tick = en;
                    parent.end_lane = n.end_lane;
                    parent.end_width = n.end_width;
                } else {
                    drafts.push(DraftNote {
                        note_type: 13,
                        raw_opcode: n.raw_opcode.clone(),
                        is_ex,
                        is_heaven_hold: true,
                        modifier: n.modifier.clone(),
                        measure: n.measure,
                        tick: n.tick,
                        start_tick: st,
                        end_tick: en,
                        lane: n.lane,
                        width: n.width,
                        end_lane: n.end_lane,
                        end_width: n.end_width,
                        start_height: n.start_height,
                        slide_group: n.slide_group,
                        ground_segs: vec![seg],
                        ald_density: 0,
                        ald_color: String::new(),
                        air_type: -1,
                        attached_impulse: None,
                        attached_sustain: None,
                    });
                }
            }
            RawNoteOp::SlideStraight
            | RawNoteOp::SlideCurve
            | RawNoteOp::ExSlideStraight
            | RawNoteOp::ExSlideCurve => {
                let en = st.saturating_add(n.duration_ticks);
                let is_joint = matches!(n.op, RawNoteOp::SlideStraight | RawNoteOp::ExSlideStraight);
                let is_curve = matches!(n.op, RawNoteOp::SlideCurve | RawNoteOp::ExSlideCurve);
                let seg = GroundSeg {
                    start_tick: st,
                    end_tick: en,
                    start_lane: n.lane,
                    start_width: n.width,
                    start_height: 0.0,
                    end_lane: n.end_lane,
                    end_width: n.end_width,
                    end_height: 0.0,
                    end_height_x10: 0,
                    end_height2_x10: 0,
                    is_joint,
                    is_curve,
                };
                // Authentic `0x011fcd59..0x011fcdba`: forward scan matching `type==2`,
                // `slide_group`, `last.end_lane == lane`, `last.end_width == width`,
                // `MeasureBeat::neq(last.end, st) == false` (does NOT check `is_ex`).
                let matched = drafts.iter_mut().find(|d| {
                    if d.note_type != 2 || d.slide_group != n.slide_group || d.ground_segs.is_empty()
                    {
                        return false;
                    }
                    let last = d.ground_segs.last().unwrap();
                    last.end_lane == n.lane
                        && last.end_width == n.width
                        && ticks_match_chusan(last.end_tick, st)
                });
                if let Some(parent) = matched {
                    parent.ground_segs.push(seg);
                    parent.end_tick = en;
                    parent.end_lane = n.end_lane;
                    parent.end_width = n.end_width;
                } else {
                    drafts.push(DraftNote {
                        note_type: 2,
                        raw_opcode: n.raw_opcode.clone(),
                        is_ex: matches!(n.op, RawNoteOp::ExSlideStraight | RawNoteOp::ExSlideCurve),
                        is_heaven_hold: false,
                        modifier: n.modifier.clone(),
                        measure: n.measure,
                        tick: n.tick,
                        start_tick: st,
                        end_tick: en,
                        lane: n.lane,
                        width: n.width,
                        end_lane: n.end_lane,
                        end_width: n.end_width,
                        start_height: 0.0,
                        slide_group: n.slide_group,
                        ground_segs: vec![seg],
                        ald_density: 0,
                        ald_color: String::new(),
                        air_type: -1,
                        attached_impulse: None,
                        attached_sustain: None,
                    });
                }
            }
            RawNoteOp::AirUp
            | RawNoteOp::AirDown
            | RawNoteOp::AirUpLeft
            | RawNoteOp::AirUpRight
            | RawNoteOp::AirDownLeft
            | RawNoteOp::AirDownRight => {
                let kind = match n.op {
                    RawNoteOp::AirUp => NoteKind::AirUp,
                    RawNoteOp::AirDown => NoteKind::AirDown,
                    RawNoteOp::AirUpLeft => NoteKind::AirUpLeft,
                    RawNoteOp::AirUpRight => NoteKind::AirUpRight,
                    RawNoteOp::AirDownLeft => NoteKind::AirDownLeft,
                    RawNoteOp::AirDownRight => NoteKind::AirDownRight,
                    _ => unreachable!(),
                };
                let ptype = parent_type_code(n.parent_type.as_deref());
                let impulse = AttachedAirImpulse {
                    kind,
                    raw_opcode: n.raw_opcode.clone(),
                    measure: n.measure,
                    tick: n.tick,
                    abs_tick: st,
                    lane: n.lane,
                    width: n.width,
                };
                // Authentic `0x011fd6f0..0x011fd73b`: forward scan with `air_type == -1`
                // mutual exclusion and exact `parent_type` match.
                let matched = drafts.iter_mut().find(|d| {
                    d.air_type == -1
                        && (ptype < 0 || d.note_type == ptype)
                        && d.end_lane == n.lane
                        && d.end_width == n.width
                        && ticks_match_chusan(d.end_tick, st)
                });
                if let Some(parent) = matched {
                    parent.air_type = 3;
                    parent.attached_impulse = Some(impulse);
                } else {
                    orphan_impulses.push((impulse, ground_code_to_note_kind(ptype)));
                }
            }
            RawNoteOp::AirHold | RawNoteOp::AirHoldEx => {
                let en = st.saturating_add(n.duration_ticks);
                let has_end = matches!(n.op, RawNoteOp::AirHold);
                let ptype = parent_type_code(n.parent_type.as_deref());
                let seg = AirSeg {
                    start_tick: st,
                    end_tick: en,
                    start_lane: n.lane,
                    start_width: n.width,
                    start_height: n.start_height,
                    end_lane: n.lane,
                    end_width: n.width,
                    end_height: n.end_height,
                    end_height_x10: quantize_height_x10(n.end_height),
                    is_action: has_end,
                    is_curve: false,
                };

                // Authentic `0x011fd910..0x011fd9d9` single forward scan.
                let mut attached = false;
                for d in &mut drafts {
                    if d.end_lane != n.lane || d.end_width != n.width {
                        continue;
                    }
                    if d.air_type == 5 && ptype == 5 {
                        if let Some(ref mut sus) = d.attached_sustain {
                            if ticks_match_chusan(sus.end_tick, st) {
                                // `0x011fd95b`: push intermediate split ONLY if previous segment
                                // had `has_end_action == true` (`AHD`); `AHX` merely extends `end`.
                                if sus.has_end_action {
                                    sus.segs.push(seg.clone());
                                } else if let Some(last) = sus.segs.last_mut() {
                                    last.end_tick = en;
                                    last.is_action = has_end;
                                }
                                sus.end_tick = en;
                                sus.has_end_action = has_end;
                                attached = true;
                                break;
                            }
                        }
                    } else if (ptype < 0 || d.note_type == ptype)
                        && ticks_match_chusan(d.end_tick, st)
                        && d.air_type == -1
                    {
                        d.air_type = 5;
                        d.attached_sustain = Some(AttachedAirSustain {
                            air_type: 5,
                            raw_opcode: n.raw_opcode.clone(),
                            measure: n.measure,
                            tick: n.tick,
                            start_tick: st,
                            end_tick: en,
                            lane: n.lane,
                            width: n.width,
                            start_height: n.start_height,
                            has_end_action: has_end,
                            segs: vec![seg.clone()],
                            air_parent_kind: ground_code_to_note_kind(d.note_type),
                        });
                        attached = true;
                        break;
                    }
                }
                if !attached {
                    // Synthetic-test orphan fallback.
                    let mut extended_orphan = false;
                    if ptype == 5 {
                        for sus in &mut orphan_sustains {
                            if sus.air_type == 5
                                && sus.lane == n.lane
                                && sus.width == n.width
                                && ticks_match_chusan(sus.end_tick, st)
                            {
                                if sus.has_end_action {
                                    sus.segs.push(seg.clone());
                                } else if let Some(last) = sus.segs.last_mut() {
                                    last.end_tick = en;
                                    last.is_action = has_end;
                                }
                                sus.end_tick = en;
                                sus.has_end_action = has_end;
                                extended_orphan = true;
                                break;
                            }
                        }
                    }
                    if !extended_orphan {
                        orphan_sustains.push(AttachedAirSustain {
                            air_type: 5,
                            raw_opcode: n.raw_opcode.clone(),
                            measure: n.measure,
                            tick: n.tick,
                            start_tick: st,
                            end_tick: en,
                            lane: n.lane,
                            width: n.width,
                            start_height: n.start_height,
                            has_end_action: has_end,
                            segs: vec![seg],
                            air_parent_kind: ground_code_to_note_kind(ptype),
                        });
                    }
                }
            }
            RawNoteOp::AirSlideStraight | RawNoteOp::AirSlideCurve => {
                let en = st.saturating_add(n.duration_ticks);
                let is_action = matches!(n.op, RawNoteOp::AirSlideStraight);
                let is_curve = matches!(n.op, RawNoteOp::AirSlideCurve);
                let sh_x10 = quantize_height_x10(n.start_height);
                let eh_x10 = quantize_height_x10(n.end_height);
                let seg = AirSeg {
                    start_tick: st,
                    end_tick: en,
                    start_lane: n.lane,
                    start_width: n.width,
                    start_height: n.start_height,
                    end_lane: n.end_lane,
                    end_width: n.end_width,
                    end_height: n.end_height,
                    end_height_x10: eh_x10,
                    is_action,
                    is_curve,
                };
                let pstr = n.parent_type.as_deref().map(|s| s.trim());
                let is_cont = matches!(pstr, Some(v) if v.eq_ignore_ascii_case("ASD") || v.eq_ignore_ascii_case("ASC"));
                if is_cont {
                    let want_act = matches!(pstr, Some(v) if v.eq_ignore_ascii_case("ASD"));
                    // Authentic `0x011fdcf2..0x011fdd8d`: forward scan matching `air_type == 8`,
                    // `end_tick`, `end_lane`, `end_width`, `end_height_x10`, and `is_action == want_act`.
                    let mut attached = false;
                    for d in &mut drafts {
                        if d.air_type != 8 {
                            continue;
                        }
                        if let Some(ref mut sus) = d.attached_sustain {
                            if let Some(last) = sus.segs.last() {
                                if ticks_match_chusan(last.end_tick, st)
                                    && last.end_lane == n.lane
                                    && last.end_width == n.width
                                    && last.end_height_x10 == sh_x10
                                    && last.is_action == want_act
                                {
                                    sus.segs.push(seg.clone());
                                    sus.end_tick = en;
                                    sus.has_end_action = is_action;
                                    attached = true;
                                    break;
                                }
                            }
                        }
                    }
                    if !attached {
                        for sus in &mut orphan_sustains {
                            if sus.air_type != 8 {
                                continue;
                            }
                            if let Some(last) = sus.segs.last() {
                                if ticks_match_chusan(last.end_tick, st)
                                    && last.end_lane == n.lane
                                    && last.end_width == n.width
                                    && last.end_height_x10 == sh_x10
                                    && last.is_action == want_act
                                {
                                    sus.segs.push(seg.clone());
                                    sus.end_tick = en;
                                    sus.has_end_action = is_action;
                                    attached = true;
                                    break;
                                }
                            }
                        }
                    }
                    if !attached {
                        orphan_sustains.push(AttachedAirSustain {
                            air_type: 8,
                            raw_opcode: n.raw_opcode.clone(),
                            measure: n.measure,
                            tick: n.tick,
                            start_tick: st,
                            end_tick: en,
                            lane: n.lane,
                            width: n.width,
                            start_height: n.start_height,
                            has_end_action: is_action,
                            segs: vec![seg],
                            air_parent_kind: None,
                        });
                    }
                } else {
                    let ptype = parent_type_code(pstr);
                    // Authentic `0x011fdbc0..0x011fdcd0`: forward scan matching ground parent
                    // with `air_type == -1`.
                    let matched = drafts.iter_mut().find(|d| {
                        d.air_type == -1
                            && (ptype < 0 || d.note_type == ptype)
                            && ticks_match_chusan(d.end_tick, st)
                            && d.end_lane == n.lane
                            && d.end_width == n.width
                    });
                    if let Some(parent) = matched {
                        parent.air_type = 8;
                        parent.attached_sustain = Some(AttachedAirSustain {
                            air_type: 8,
                            raw_opcode: n.raw_opcode.clone(),
                            measure: n.measure,
                            tick: n.tick,
                            start_tick: st,
                            end_tick: en,
                            lane: n.lane,
                            width: n.width,
                            start_height: n.start_height,
                            has_end_action: is_action,
                            segs: vec![seg],
                            air_parent_kind: ground_code_to_note_kind(parent.note_type),
                        });
                    } else {
                        orphan_sustains.push(AttachedAirSustain {
                            air_type: 8,
                            raw_opcode: n.raw_opcode.clone(),
                            measure: n.measure,
                            tick: n.tick,
                            start_tick: st,
                            end_tick: en,
                            lane: n.lane,
                            width: n.width,
                            start_height: n.start_height,
                            has_end_action: is_action,
                            segs: vec![seg],
                            air_parent_kind: ground_code_to_note_kind(ptype),
                        });
                    }
                }
            }
            RawNoteOp::AirCrush => {
                let en = st.saturating_add(n.duration_ticks);
                let density = n.air_crush_density.unwrap_or(0);
                let color = n.modifier.as_deref().unwrap_or("DEF");
                let sh_x10 = quantize_height_x10(n.start_height);
                let eh_x10 = quantize_height_x10(n.end_height);
                let seg = GroundSeg {
                    start_tick: st,
                    end_tick: en,
                    start_lane: n.lane,
                    start_width: n.width,
                    start_height: n.start_height,
                    end_lane: n.end_lane,
                    end_width: n.end_width,
                    end_height: n.end_height,
                    end_height_x10: eh_x10,
                    end_height2_x10: 0,
                    is_joint: false,
                    is_curve: false,
                };
                // Authentic `0x011fcf70..0x011fcfde`: forward chain merge on identical
                // `(density, color, end_lane, end_width, end_tick, end_height_x10)`.
                let matched = drafts.iter_mut().find(|d| {
                    if d.note_type != 9
                        || d.ald_density != density
                        || d.ald_color != color
                        || d.ground_segs.is_empty()
                    {
                        return false;
                    }
                    let last = d.ground_segs.last().unwrap();
                    last.end_lane == n.lane
                        && last.end_width == n.width
                        && ticks_match_chusan(last.end_tick, st)
                        && last.end_height_x10 == sh_x10
                });
                if let Some(parent) = matched {
                    parent.ground_segs.push(seg);
                    parent.end_tick = en;
                    parent.end_lane = n.end_lane;
                    parent.end_width = n.end_width;
                } else {
                    drafts.push(DraftNote {
                        note_type: 9,
                        raw_opcode: n.raw_opcode.clone(),
                        is_ex: false,
                        is_heaven_hold: false,
                        modifier: n.modifier.clone(),
                        measure: n.measure,
                        tick: n.tick,
                        start_tick: st,
                        end_tick: en,
                        lane: n.lane,
                        width: n.width,
                        end_lane: n.end_lane,
                        end_width: n.end_width,
                        start_height: n.start_height,
                        slide_group: 0,
                        ground_segs: vec![seg],
                        ald_density: density,
                        ald_color: color.to_string(),
                        air_type: -1,
                        attached_impulse: None,
                        attached_sustain: None,
                    });
                }
            }
            RawNoteOp::AirSolid => {
                let en = st.saturating_add(n.duration_ticks);
                let color = n.modifier.as_deref().unwrap_or("DEF");
                let sh_x10 = quantize_height_x10(n.start_height);
                let sh2_x10 = quantize_height_x10(n.start_height2);
                let eh_x10 = quantize_height_x10(n.end_height);
                let eh2_x10 = quantize_height_x10(n.end_height2);
                let seg = GroundSeg {
                    start_tick: st,
                    end_tick: en,
                    start_lane: n.lane,
                    start_width: n.width,
                    start_height: n.start_height,
                    end_lane: n.end_lane,
                    end_width: n.end_width,
                    end_height: n.end_height,
                    end_height_x10: eh_x10,
                    end_height2_x10: eh2_x10,
                    is_joint: false,
                    is_curve: false,
                };
                // Authentic `0x011fd25e..0x011fd345`: forward chain merge for decorative AirSolid.
                let matched = drafts.iter_mut().find(|d| {
                    if d.note_type != 10 || d.ald_color != color || d.ground_segs.is_empty() {
                        return false;
                    }
                    let last = d.ground_segs.last().unwrap();
                    last.end_lane == n.lane
                        && last.end_width == n.width
                        && ticks_match_chusan(last.end_tick, st)
                        && last.end_height_x10 == sh_x10
                        && last.end_height2_x10 == sh2_x10
                });
                if let Some(parent) = matched {
                    parent.ground_segs.push(seg);
                    parent.end_tick = en;
                    parent.end_lane = n.end_lane;
                    parent.end_width = n.end_width;
                } else {
                    drafts.push(DraftNote {
                        note_type: 10,
                        raw_opcode: n.raw_opcode.clone(),
                        is_ex: false,
                        is_heaven_hold: false,
                        modifier: n.modifier.clone(),
                        measure: n.measure,
                        tick: n.tick,
                        start_tick: st,
                        end_tick: en,
                        lane: n.lane,
                        width: n.width,
                        end_lane: n.end_lane,
                        end_width: n.end_width,
                        start_height: n.start_height,
                        slide_group: 0,
                        ground_segs: vec![seg],
                        ald_density: 0,
                        ald_color: color.to_string(),
                        air_type: -1,
                        attached_impulse: None,
                        attached_sustain: None,
                    });
                }
            }
            RawNoteOp::AirAction => {
                drafts.push(DraftNote {
                    note_type: 7,
                    raw_opcode: n.raw_opcode.clone(),
                    is_ex: false,
                    is_heaven_hold: false,
                    modifier: None,
                    measure: n.measure,
                    tick: n.tick,
                    start_tick: st,
                    end_tick: st,
                    lane: n.lane,
                    width: n.width,
                    end_lane: n.lane,
                    end_width: n.width,
                    start_height: n.start_height,
                    slide_group: 0,
                    ground_segs: Vec::new(),
                    ald_density: 0,
                    ald_color: String::new(),
                    air_type: -1,
                    attached_impulse: None,
                    attached_sustain: None,
                });
            }
        }
    }

    // Pass 2: Build `ProgJudge` ticks (`0x011f1a70`), `AirLadder` ticks (`0x011faac0`),
    // `PROGJUDGE_AER` two-stage tail exclusion (`0x011f3802..0x011f3c7b`), `TUTORIAL SFL==0`
    // open-interval suppression (`0x011fb740`), and materialize all `NoteEvent`s.
    // Tuple layout: `(layer, parent_link, ground_slot, air_hold_slot, order, NoteEvent)`
    // where `layer`: `0` = ground, `1` = AirImpulse/AirHold/AirCrush/AirSolid, `2` = AirAction.
    let mut staged: Vec<(u8, ParentLink, Option<usize>, Option<usize>, usize, NoteEvent)> =
        Vec::with_capacity(drafts.len() * 2);
    let mut next_ground_slot: usize = 0;
    let mut next_air_hold_slot: usize = 0;
    let mut order_counter: usize = 0;

    const MAX_TICKS: usize = 65_536;

    for d in &drafts {
        let time_ms = timeline.abs_tick_to_time_ms(d.start_tick) + opts.offset_ms;
        let end_time_ms = timeline.abs_tick_to_time_ms(d.end_tick) + opts.offset_ms;
        let mut ground_slot_for_children: Option<usize> = None;

        match d.note_type {
            0 | 4 | 6 | 11 => {
                let kind = match d.note_type {
                    0 => NoteKind::Tap,
                    4 => NoteKind::ExTap,
                    6 => NoteKind::Flick,
                    11 => NoteKind::Mine,
                    _ => unreachable!(),
                };
                let (hi_speed_group, scroll_speed) = resolve_visual_speed_attrs(
                    &sla_areas,
                    &timeline,
                    d.start_tick,
                    d.lane,
                    d.width,
                );
                let g_slot = next_ground_slot;
                next_ground_slot += 1;
                ground_slot_for_children = Some(g_slot);
                let ord = order_counter;
                order_counter += 1;
                staged.push((
                    0,
                    ParentLink::None,
                    Some(g_slot),
                    None,
                    ord,
                    NoteEvent {
                        id: 0,
                        kind,
                        measure: d.measure,
                        tick: d.tick,
                        abs_tick: d.start_tick,
                        time_ms,
                        end_abs_tick: d.start_tick,
                        end_time_ms: time_ms,
                        lane: d.lane,
                        width: d.width,
                        height: 0.0,
                        raw_opcode: d.raw_opcode.clone(),
                        judge_ticks_ms: vec![time_ms],
                        path: Vec::new(),
                        parent_id: None,
                        hi_speed_group,
                        scroll_speed,
                        ..NoteEvent::default()
                    },
                ));
            }
            1 | 13 => {
                // Hold (`HLD`/`HXD`) & HeavenHold (`HHD`/`HHX`) (`0x011f2593..0x011f2c6f`):
                // Head is `+1` (`T_JUDGE_TAP`); body ticks `kind=0` step from `start + step < end`;
                // tail `kind=1, is_judge=true` is ALWAYS pushed before AER filtering.
                let mut prog_ground = Vec::new();
                let dur = d.end_tick.saturating_sub(d.start_tick);
                let mut offset = fold_step(timeline.bpm_at_tick(d.start_tick), progjudge_bpm);
                let mut guard = 0usize;
                while offset < dur && guard < MAX_TICKS {
                    guard += 1;
                    let t = d.start_tick.saturating_add(offset);
                    prog_ground.push(ProgJudgeTick {
                        abs_tick: t,
                        time_ms: timeline.abs_tick_to_time_ms(t) + opts.offset_ms,
                        kind: 0,
                        is_judge: true,
                    });
                    offset = offset.saturating_add(fold_step(timeline.bpm_at_tick(t), progjudge_bpm));
                }
                prog_ground.push(ProgJudgeTick {
                    abs_tick: d.end_tick,
                    time_ms: end_time_ms,
                    kind: 1,
                    is_judge: true,
                });

                // Ground `PROGJUDGE_AER` exclusion (`0x011f3822..0x011f3a47`):
                // ONLY when `air_type ∈ {3, 5, 8}` (`FLK` NEVER triggers this!).
                if matches!(d.air_type, 3 | 5 | 8) {
                    if is_tutorial {
                        for p in &mut prog_ground {
                            p.is_judge = false;
                        }
                    } else if progjudge_aer >= 0.0 {
                        for p in &mut prog_ground {
                            let step = fold_step(timeline.bpm_at_tick(p.abs_tick), progjudge_bpm);
                            let aer_margin = ((step as f64) * progjudge_aer).floor() as i64;
                            if p.abs_tick.saturating_add(aer_margin) >= d.end_tick {
                                p.is_judge = false;
                            }
                        }
                    }
                }
                if is_tutorial && !sfl_zero_ms.is_empty() {
                    for p in &mut prog_ground {
                        let raw_ms = p.time_ms - opts.offset_ms;
                        if sfl_zero_ms.iter().any(|&(s0, s1)| s0 < raw_ms && raw_ms < s1) {
                            p.is_judge = false;
                        }
                    }
                }

                let mut judge_ticks_ms = Vec::with_capacity(prog_ground.len() + 1);
                judge_ticks_ms.push(time_ms);
                for p in &prog_ground {
                    if p.is_judge {
                        judge_ticks_ms.push(p.time_ms);
                    }
                }

                let (head_group, head_speed) = resolve_visual_speed_attrs(
                    &sla_areas,
                    &timeline,
                    d.start_tick,
                    d.lane,
                    d.width,
                );
                let path = if !d.ground_segs.is_empty() {
                    build_ground_linear_path(&timeline, &sla_areas, &d.ground_segs, opts.offset_ms)
                } else {
                    let (tail_group, tail_speed) = resolve_visual_speed_attrs(
                        &sla_areas,
                        &timeline,
                        d.end_tick,
                        d.lane,
                        d.width,
                    );
                    vec![
                        PathControlPoint {
                            abs_tick: d.start_tick,
                            time_ms,
                            lane: d.lane as f64,
                            width: d.width as f64,
                            is_curve: false,
                            height: d.start_height,
                            hi_speed_group: head_group,
                            scroll_speed: head_speed,
                        },
                        PathControlPoint {
                            abs_tick: d.end_tick,
                            time_ms: end_time_ms,
                            lane: d.end_lane as f64,
                            width: d.end_width as f64,
                            is_curve: false,
                            height: d.start_height,
                            hi_speed_group: tail_group,
                            scroll_speed: tail_speed,
                        },
                    ]
                };

                let g_slot = next_ground_slot;
                next_ground_slot += 1;
                ground_slot_for_children = Some(g_slot);
                let ord = order_counter;
                order_counter += 1;
                staged.push((
                    0,
                    ParentLink::None,
                    Some(g_slot),
                    None,
                    ord,
                    NoteEvent {
                        id: 0,
                        kind: NoteKind::Hold,
                        measure: d.measure,
                        tick: d.tick,
                        abs_tick: d.start_tick,
                        time_ms,
                        end_abs_tick: d.end_tick,
                        end_time_ms,
                        lane: d.lane,
                        width: d.width,
                        height: d.start_height,
                        raw_opcode: d.raw_opcode.clone(),
                        judge_ticks_ms,
                        path,
                        parent_id: None,
                        hi_speed_group: head_group,
                        scroll_speed: head_speed,
                        is_heaven_hold: d.is_heaven_hold,
                        prog_judge_ticks: prog_ground,
                        slide_group: d.slide_group,
                        ..NoteEvent::default()
                    },
                ));
            }
            2 => {
                // Slide (`SLD`/`SLC`/`SXD`/`SXC`) (`0x011f1b53..0x011f258e`):
                // Head is `+1` (`T_JUDGE_TAP`); `SLD`/`SXD` (`is_joint == true`) emits `kind=3`
                // and resets grid; `SLC`/`SXC` (`is_joint == false`) steps continuously across
                // segment boundaries; tail `kind=4, is_judge=true` is ALWAYS pushed before AER.
                let mut prog_ground = Vec::new();
                if !d.ground_segs.is_empty() {
                    let segs = &d.ground_segs;
                    let mut cur = segs[0].start_tick.saturating_add(fold_step(
                        timeline.bpm_at_tick(segs[0].start_tick),
                        progjudge_bpm,
                    ));
                    let mut guard = 0usize;
                    for (si, seg) in segs.iter().enumerate() {
                        if si > 0 && segs[si - 1].is_joint {
                            prog_ground.push(ProgJudgeTick {
                                abs_tick: seg.start_tick,
                                time_ms: timeline.abs_tick_to_time_ms(seg.start_tick)
                                    + opts.offset_ms,
                                kind: 3,
                                is_judge: true,
                            });
                            cur = seg.start_tick.saturating_add(fold_step(
                                timeline.bpm_at_tick(seg.start_tick),
                                progjudge_bpm,
                            ));
                        }
                        while cur < seg.end_tick && guard < MAX_TICKS {
                            guard += 1;
                            prog_ground.push(ProgJudgeTick {
                                abs_tick: cur,
                                time_ms: timeline.abs_tick_to_time_ms(cur) + opts.offset_ms,
                                kind: 2,
                                is_judge: true,
                            });
                            cur = cur.saturating_add(fold_step(
                                timeline.bpm_at_tick(cur),
                                progjudge_bpm,
                            ));
                        }
                    }
                    let last_end = segs.last().unwrap().end_tick;
                    prog_ground.push(ProgJudgeTick {
                        abs_tick: last_end,
                        time_ms: timeline.abs_tick_to_time_ms(last_end) + opts.offset_ms,
                        kind: 4,
                        is_judge: true,
                    });
                }

                // Ground `PROGJUDGE_AER` exclusion (`0x011f3822..0x011f3a47`).
                if matches!(d.air_type, 3 | 5 | 8) {
                    if is_tutorial {
                        for p in &mut prog_ground {
                            p.is_judge = false;
                        }
                    } else if progjudge_aer >= 0.0 {
                        for p in &mut prog_ground {
                            let step = fold_step(timeline.bpm_at_tick(p.abs_tick), progjudge_bpm);
                            let aer_margin = ((step as f64) * progjudge_aer).floor() as i64;
                            if p.abs_tick.saturating_add(aer_margin) >= d.end_tick {
                                p.is_judge = false;
                            }
                        }
                    }
                }
                if is_tutorial && !sfl_zero_ms.is_empty() {
                    for p in &mut prog_ground {
                        let raw_ms = p.time_ms - opts.offset_ms;
                        if sfl_zero_ms.iter().any(|&(s0, s1)| s0 < raw_ms && raw_ms < s1) {
                            p.is_judge = false;
                        }
                    }
                }

                let mut judge_ticks_ms = Vec::with_capacity(prog_ground.len() + 1);
                judge_ticks_ms.push(time_ms);
                for p in &prog_ground {
                    if p.is_judge {
                        judge_ticks_ms.push(p.time_ms);
                    }
                }

                let path =
                    build_ground_linear_path(&timeline, &sla_areas, &d.ground_segs, opts.offset_ms);
                let (hi_speed_group, scroll_speed) = path
                    .first()
                    .map(|p| (p.hi_speed_group, p.scroll_speed))
                    .unwrap_or_else(|| {
                        resolve_visual_speed_attrs(
                            &sla_areas,
                            &timeline,
                            d.start_tick,
                            d.lane,
                            d.width,
                        )
                    });

                let g_slot = next_ground_slot;
                next_ground_slot += 1;
                ground_slot_for_children = Some(g_slot);
                let ord = order_counter;
                order_counter += 1;
                staged.push((
                    0,
                    ParentLink::None,
                    Some(g_slot),
                    None,
                    ord,
                    NoteEvent {
                        id: 0,
                        kind: NoteKind::Slide,
                        measure: d.measure,
                        tick: d.tick,
                        abs_tick: d.start_tick,
                        time_ms,
                        end_abs_tick: d.end_tick,
                        end_time_ms,
                        lane: d.lane,
                        width: d.width,
                        height: 0.0,
                        raw_opcode: d.raw_opcode.clone(),
                        judge_ticks_ms,
                        path,
                        parent_id: None,
                        hi_speed_group,
                        scroll_speed,
                        prog_judge_ticks: prog_ground,
                        slide_group: d.slide_group,
                        ..NoteEvent::default()
                    },
                ));
            }
            9 => {
                // AirLadder / AirCrush (`ALD`/`ACR`, `0x011faac0`):
                // Built across the merged chain; `density <= 0 || end <= start` emits 0 ticks;
                // otherwise `for (t = start; t < end; t += density) emit(t); if (t == end) emit(end);`.
                let mut prog_ticks = Vec::new();
                let mut judge_ticks_ms = Vec::new();
                if d.ald_density > 0 && d.end_tick > d.start_tick {
                    let mut t = d.start_tick;
                    let mut guard = 0usize;
                    while t < d.end_tick && guard < MAX_TICKS {
                        guard += 1;
                        let t_ms = timeline.abs_tick_to_time_ms(t) + opts.offset_ms;
                        prog_ticks.push(ProgJudgeTick {
                            abs_tick: t,
                            time_ms: t_ms,
                            kind: 8,
                            is_judge: true,
                        });
                        judge_ticks_ms.push(t_ms);
                        t = t.saturating_add(d.ald_density);
                    }
                    if t == d.end_tick {
                        let t_ms = timeline.abs_tick_to_time_ms(d.end_tick) + opts.offset_ms;
                        prog_ticks.push(ProgJudgeTick {
                            abs_tick: d.end_tick,
                            time_ms: t_ms,
                            kind: 8,
                            is_judge: true,
                        });
                        judge_ticks_ms.push(t_ms);
                    }
                }
                let path =
                    build_ground_linear_path(&timeline, &sla_areas, &d.ground_segs, opts.offset_ms);
                let (hi_speed_group, scroll_speed) = path
                    .first()
                    .map(|p| (p.hi_speed_group, p.scroll_speed))
                    .unwrap_or_else(|| {
                        resolve_visual_speed_attrs(
                            &sla_areas,
                            &timeline,
                            d.start_tick,
                            d.lane,
                            d.width,
                        )
                    });
                let ord = order_counter;
                order_counter += 1;
                staged.push((
                    1,
                    ParentLink::None,
                    None,
                    None,
                    ord,
                    NoteEvent {
                        id: 0,
                        kind: NoteKind::AirCrush,
                        measure: d.measure,
                        tick: d.tick,
                        abs_tick: d.start_tick,
                        time_ms,
                        end_abs_tick: d.end_tick,
                        end_time_ms,
                        lane: d.lane,
                        width: d.width,
                        height: d.start_height,
                        raw_opcode: d.raw_opcode.clone(),
                        judge_ticks_ms,
                        path,
                        parent_id: None,
                        hi_speed_group,
                        scroll_speed,
                        prog_judge_ticks: prog_ticks,
                        ..NoteEvent::default()
                    },
                ));
            }
            10 => {
                // AirSolid (`ASO`, `0x011fd0aa`): pure decorative 3D prism, 0 judge units.
                let path =
                    build_ground_linear_path(&timeline, &sla_areas, &d.ground_segs, opts.offset_ms);
                let (hi_speed_group, scroll_speed) = path
                    .first()
                    .map(|p| (p.hi_speed_group, p.scroll_speed))
                    .unwrap_or_else(|| {
                        resolve_visual_speed_attrs(
                            &sla_areas,
                            &timeline,
                            d.start_tick,
                            d.lane,
                            d.width,
                        )
                    });
                let ord = order_counter;
                order_counter += 1;
                staged.push((
                    1,
                    ParentLink::None,
                    None,
                    None,
                    ord,
                    NoteEvent {
                        id: 0,
                        kind: NoteKind::AirCrush,
                        measure: d.measure,
                        tick: d.tick,
                        abs_tick: d.start_tick,
                        time_ms,
                        end_abs_tick: d.end_tick,
                        end_time_ms,
                        lane: d.lane,
                        width: d.width,
                        height: d.start_height,
                        raw_opcode: d.raw_opcode.clone(),
                        judge_ticks_ms: Vec::new(),
                        path,
                        parent_id: None,
                        hi_speed_group,
                        scroll_speed,
                        is_air_solid: true,
                        prog_judge_ticks: Vec::new(),
                        ..NoteEvent::default()
                    },
                ));
            }
            7 => {
                // Explicit standalone `AAC` / `AACT`.
                let (hi_speed_group, scroll_speed) = resolve_visual_speed_attrs(
                    &sla_areas,
                    &timeline,
                    d.start_tick,
                    d.lane,
                    d.width,
                );
                let ord = order_counter;
                order_counter += 1;
                staged.push((
                    2,
                    ParentLink::None,
                    None,
                    None,
                    ord,
                    NoteEvent {
                        id: 0,
                        kind: NoteKind::AirAction,
                        measure: d.measure,
                        tick: d.tick,
                        abs_tick: d.start_tick,
                        time_ms,
                        end_abs_tick: d.start_tick,
                        end_time_ms: time_ms,
                        lane: d.lane,
                        width: d.width,
                        height: d.start_height,
                        raw_opcode: d.raw_opcode.clone(),
                        judge_ticks_ms: vec![time_ms],
                        path: Vec::new(),
                        parent_id: None,
                        hi_speed_group,
                        scroll_speed,
                        ..NoteEvent::default()
                    },
                ));
            }
            _ => {}
        }

        // Materialize attached Air impulse (`air_type == 3`) or AirHold/AirSlide (`air_type == 5|8`).
        if let Some(ref imp) = d.attached_impulse {
            let imp_ms = timeline.abs_tick_to_time_ms(imp.abs_tick) + opts.offset_ms;
            let (hi_speed_group, scroll_speed) =
                resolve_visual_speed_attrs(&sla_areas, &timeline, imp.abs_tick, imp.lane, imp.width);
            let p_link = ground_slot_for_children
                .map(ParentLink::Ground)
                .unwrap_or(ParentLink::None);
            let ord = order_counter;
            order_counter += 1;
            staged.push((
                1,
                p_link,
                None,
                None,
                ord,
                NoteEvent {
                    id: 0,
                    kind: imp.kind,
                    measure: imp.measure,
                    tick: imp.tick,
                    abs_tick: imp.abs_tick,
                    time_ms: imp_ms,
                    end_abs_tick: imp.abs_tick,
                    end_time_ms: imp_ms,
                    lane: imp.lane,
                    width: imp.width,
                    height: 0.0,
                    raw_opcode: imp.raw_opcode.clone(),
                    judge_ticks_ms: vec![imp_ms],
                    path: Vec::new(),
                    parent_id: None,
                    hi_speed_group,
                    scroll_speed,
                    air_parent_kind: ground_code_to_note_kind(d.note_type),
                    ..NoteEvent::default()
                },
            ));
        }

        if let Some(ref sus) = d.attached_sustain {
            let p_link = ground_slot_for_children
                .map(ParentLink::Ground)
                .unwrap_or(ParentLink::None);
            let ah_slot = next_air_hold_slot;
            next_air_hold_slot += 1;
            materialize_air_sustain(
                sus,
                p_link,
                ah_slot,
                &timeline,
                &sla_areas,
                progjudge_bpm,
                progjudge_aer,
                is_tutorial,
                &sfl_zero_ms,
                opts.offset_ms,
                &mut staged,
                &mut order_counter,
            );
        }
    }

    // Materialize any synthetic-test orphan Air impulses & AirHold/AirSlide chains.
    for (imp, parent_kind) in &orphan_impulses {
        let imp_ms = timeline.abs_tick_to_time_ms(imp.abs_tick) + opts.offset_ms;
        let (hi_speed_group, scroll_speed) =
            resolve_visual_speed_attrs(&sla_areas, &timeline, imp.abs_tick, imp.lane, imp.width);
        let ord = order_counter;
        order_counter += 1;
        staged.push((
            1,
            ParentLink::None,
            None,
            None,
            ord,
            NoteEvent {
                id: 0,
                kind: imp.kind,
                measure: imp.measure,
                tick: imp.tick,
                abs_tick: imp.abs_tick,
                time_ms: imp_ms,
                end_abs_tick: imp.abs_tick,
                end_time_ms: imp_ms,
                lane: imp.lane,
                width: imp.width,
                height: 0.0,
                raw_opcode: imp.raw_opcode.clone(),
                judge_ticks_ms: vec![imp_ms],
                path: Vec::new(),
                parent_id: None,
                hi_speed_group,
                scroll_speed,
                air_parent_kind: *parent_kind,
                ..NoteEvent::default()
            },
        ));
    }

    for sus in &orphan_sustains {
        let ah_slot = next_air_hold_slot;
        next_air_hold_slot += 1;
        materialize_air_sustain(
            sus,
            ParentLink::None,
            ah_slot,
            &timeline,
            &sla_areas,
            progjudge_bpm,
            progjudge_aer,
            is_tutorial,
            &sfl_zero_ms,
            opts.offset_ms,
            &mut staged,
            &mut order_counter,
        );
    }

    // Sort deterministically: (abs_tick, layer [ground < air < action], lane, width, order).
    staged.sort_by(|a, b| {
        a.5.abs_tick
            .cmp(&b.5.abs_tick)
            .then_with(|| a.0.cmp(&b.0))
            .then_with(|| a.5.lane.cmp(&b.5.lane))
            .then_with(|| a.5.width.cmp(&b.5.width))
            .then_with(|| a.4.cmp(&b.4))
    });

    // Assign final stable 1-based IDs and build slot -> id lookup tables.
    let mut ground_slot_to_id: HashMap<usize, u32> = HashMap::with_capacity(next_ground_slot);
    let mut air_hold_slot_to_id: HashMap<usize, u32> = HashMap::with_capacity(next_air_hold_slot);
    for (final_idx, (_, _, g_slot, ah_slot, _, note)) in staged.iter_mut().enumerate() {
        let id = (final_idx + 1) as u32;
        note.id = id;
        if let Some(g) = *g_slot {
            ground_slot_to_id.insert(g, id);
        }
        if let Some(ah) = *ah_slot {
            air_hold_slot_to_id.insert(ah, id);
        }
    }

    let mut notes: Vec<NoteEvent> = Vec::with_capacity(staged.len());
    for (_, parent_link, _, _, _, mut note) in staged {
        note.parent_id = match parent_link {
            ParentLink::None => None,
            ParentLink::Ground(g) => ground_slot_to_id.get(&g).copied(),
            ParentLink::AirHold(ah) => air_hold_slot_to_id.get(&ah).copied(),
        };
        if opts.mirror {
            note.lane = mirror_lane_i32(note.lane, note.width);
            note.kind = mirror_kind(note.kind);
            for pt in &mut note.path {
                pt.lane = mirror_lane_f64(pt.lane, pt.width);
            }
        }
        notes.push(note);
    }

    // Compute exact `total_judge_count` (`T_JUDGE_ALL`) and `duration_ms`.
    // Decorative visual-only `ALD (density <= 0 || end <= start)` and `ASO` have empty
    // `judge_ticks_ms` (0 judge units) and do not extend playable `duration_ms`.
    let mut total_judge_count: u32 = 0;
    let mut duration_ms: f64 = 0.0;
    let mut max_any_end_ms: f64 = 0.0;
    for n in &notes {
        if n.end_time_ms > max_any_end_ms {
            max_any_end_ms = n.end_time_ms;
        }
        total_judge_count = total_judge_count.saturating_add(n.judge_ticks_ms.len() as u32);
        if !n.judge_ticks_ms.is_empty() && n.end_time_ms > duration_ms {
            duration_ms = n.end_time_ms;
        }
    }
    if duration_ms == 0.0 {
        duration_ms = max_any_end_ms;
    }
    if duration_ms == 0.0 {
        if let Some(&final_ms) = raw.footer_stats.get("T_FINAL_MSEC") {
            duration_ms = (final_ms as f64 + opts.offset_ms).max(0.0);
        }
    }

    // Apply `offset_ms` to timeline segments so all timestamps share the same clock.
    let mut bpm_segments = timeline.bpm_segments;
    let mut meter_segments = timeline.meter_segments;
    let mut speed_events = timeline.speed_events;
    if opts.offset_ms != 0.0 {
        for b in &mut bpm_segments {
            b.time_ms += opts.offset_ms;
        }
        for m in &mut meter_segments {
            m.time_ms += opts.offset_ms;
        }
        for s in &mut speed_events {
            s.time_ms += opts.offset_ms;
        }
    }

    let resolved_music_id = if music_id != 0 {
        music_id
    } else {
        raw.header.music_id.unwrap_or(0)
    };

    let meta = ChartMeta {
        music_id: resolved_music_id,
        diff_idx,
        version: raw.header.version.clone(),
        creator: raw.header.creator.clone(),
        bpm_def: raw.header.bpm_def,
        met_def: raw.header.met_def,
        resolution: raw.header.resolution,
        click_def: raw.header.click_def,
        progjudge_bpm,
        progjudge_aer,
        tutorial: is_tutorial,
        total_judge_count,
        duration_ms,
        constant,
    };

    CompiledChart {
        meta,
        bpm_segments,
        meter_segments,
        speed_events,
        notes,
        warnings: raw.warnings.clone(),
        is_tutorial,
    }
}
