//! Dual-view `.c2s` timeline compiler:
//! - Judge view: exact audio timestamps `time_ms`, `end_time_ms`, `judge_ticks_ms` (via
//!   `PROGJUDGE_BPM` & `PROGJUDGE_AER`), `total_judge_count`, `duration_ms`.
//! - Render view: chained Slide / Air-Slide geometry `path: Vec<PathControlPoint>` with smooth
//!   Catmull-Rom curve subdivision for `SLC` / `SXC` / `ASC` segments, plus `speed_events`.

use crate::parser::{RawChart, RawNote, RawNoteOp};
use crate::timeline::Timeline;
use chuni_types::{ChartMeta, CompiledChart, NoteEvent, NoteKind, PathControlPoint};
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
    /// Number of subdivision samples per curved slide/air-slide segment (`SLC`/`SXC`/`ASC`).
    #[serde(default = "default_curve_subdivisions")]
    pub curve_subdivisions: usize,
    /// Optional override for `PROGJUDGE_BPM` (> 0).
    #[serde(default)]
    pub override_progjudge_bpm: Option<f64>,
    /// Optional override for `PROGJUDGE_AER` (> 0).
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

/// Raw segment attached to a chain (Slide or Air-Slide).
#[derive(Debug, Clone)]
struct ChainSegment {
    start_tick: i64,
    end_tick: i64,
    start_lane: f64,
    start_width: f64,
    start_height: f64,
    end_lane: f64,
    end_width: f64,
    end_height: f64,
    is_curve: bool,
}

#[derive(Debug, Clone)]
struct PendingChain {
    kind: NoteKind,
    raw_opcode: String,
    measure: i32,
    tick: i32,
    start_tick: i64,
    end_tick: i64,
    start_lane: i32,
    start_width: i32,
    end_lane: i32,
    end_width: i32,
    start_height: f64,
    end_height: f64,
    parent_type: Option<String>,
    segments: Vec<ChainSegment>,
    extended: bool,
}

/// Computes the CHUNITHM `PROGJUDGE` sampling step in ticks at a given BPM.
///
/// Starting from 1 quarter-note (`resolution / 4`), halves the step while the effective
/// tick rate (`bpm * quarter / step`) is below `progjudge_bpm * progjudge_aer`, and doubles
/// the step if `bpm >= progjudge_bpm * progjudge_aer * 2`.
pub fn compute_progjudge_step_ticks(
    bpm: f64,
    progjudge_bpm: f64,
    progjudge_aer: f64,
    resolution: i64,
) -> i64 {
    let quarter = (resolution.max(4) / 4).max(1) as f64;
    let threshold = (progjudge_bpm.max(1.0) * progjudge_aer.max(0.01)).max(1.0);
    let safe_bpm = bpm.max(1.0);

    let mut step = quarter;
    // Subdivide when BPM is slower than threshold (e.g. 170 < 239.76 -> step = 48 = 1/8 note).
    while safe_bpm * (quarter / step) < threshold && step > 6.0 {
        step *= 0.5;
    }
    // Coarsen when BPM is >= 2x threshold (e.g. 500 >= 479.52 -> step = 192 = 1/2 note).
    while safe_bpm * (quarter / step) >= threshold * 2.0 && step < (resolution as f64) * 2.0 {
        step *= 2.0;
    }

    (step.round() as i64).max(1)
}

/// Generates internal judge tick timestamps (in ms) for Hold / Slide / AirHold notes.
///
/// - `include_end`: `true` for Slides (tail is judged), `false` for Holds and AirHolds
///   (internal ticks strictly before `end_tick`, matching official `.c2s` `T_JUDGE_*`).
fn generate_progressive_judge_ticks(
    timeline: &Timeline,
    start_tick: i64,
    end_tick: i64,
    progjudge_bpm: f64,
    progjudge_aer: f64,
    include_end: bool,
    offset_ms: f64,
) -> Vec<f64> {
    let mut ticks_ms = Vec::new();
    // Always include head judge at start_tick.
    ticks_ms.push(timeline.abs_tick_to_time_ms(start_tick) + offset_ms);

    if end_tick <= start_tick {
        return ticks_ms;
    }

    let mut cur = start_tick;
    let mut guard = 0usize;
    const MAX_TICKS_PER_NOTE: usize = 65_536;

    while guard < MAX_TICKS_PER_NOTE {
        guard += 1;
        let bpm = timeline.bpm_at_tick(cur);
        let step = compute_progjudge_step_ticks(bpm, progjudge_bpm, progjudge_aer, timeline.resolution);
        let next = cur.saturating_add(step);
        if include_end {
            if next > end_tick {
                break;
            }
        } else if next >= end_tick {
            break;
        }
        ticks_ms.push(timeline.abs_tick_to_time_ms(next) + offset_ms);
        cur = next;
    }

    ticks_ms
}

/// Generates strictly interior `[AIRHOLD]` presence judge ticks in `(start_tick, end_tick)`
/// (no judge unit at `start_tick` where the player's hand is on the ground slider hitting
/// the parent note, and excluding segment endpoint ticks where an `AirAction` joint/tail sits).
fn generate_air_hold_interior_ticks(
    timeline: &Timeline,
    start_tick: i64,
    end_tick: i64,
    progjudge_bpm: f64,
    progjudge_aer: f64,
    excluded_ticks: &[i64],
    offset_ms: f64,
) -> Vec<f64> {
    let mut ticks_ms = Vec::new();
    if end_tick <= start_tick {
        return ticks_ms;
    }

    let mut cur = start_tick;
    let mut guard = 0usize;
    const MAX_TICKS_PER_NOTE: usize = 65_536;

    while guard < MAX_TICKS_PER_NOTE {
        guard += 1;
        let bpm = timeline.bpm_at_tick(cur);
        let step =
            compute_progjudge_step_ticks(bpm, progjudge_bpm, progjudge_aer, timeline.resolution);
        let next = cur.saturating_add(step);
        if next >= end_tick {
            break;
        }
        if !excluded_ticks.contains(&next) {
            ticks_ms.push(timeline.abs_tick_to_time_ms(next) + offset_ms);
        }
        cur = next;
    }

    ticks_ms
}

/// Generates Air-Crush (`ALD`) judge ticks based on its `density` interval.
/// `density == 0` is decorative / visual-only in CHUNITHM (0 judge ticks).
fn generate_air_crush_judge_ticks(
    timeline: &Timeline,
    start_tick: i64,
    end_tick: i64,
    density: i64,
    offset_ms: f64,
) -> Vec<f64> {
    if density <= 0 {
        return Vec::new();
    }
    let mut ticks_ms = Vec::new();
    let mut cur = start_tick;
    let mut guard = 0usize;
    const MAX_TICKS: usize = 65_536;

    while cur <= end_tick && guard < MAX_TICKS {
        guard += 1;
        ticks_ms.push(timeline.abs_tick_to_time_ms(cur) + offset_ms);
        if density >= end_tick.saturating_sub(start_tick).saturating_add(1) {
            break;
        }
        cur = cur.saturating_add(density);
    }
    ticks_ms
}

/// Evaluates a 1D Catmull-Rom spline at `t in [0, 1]` through knots `(p0, p1, p2, p3)`.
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

/// Builds render path control points for a chained Slide or Air-Slide, subdividing curved
/// segments (`SLC`/`SXC`/`ASC`) using Catmull-Rom interpolation across chain knots.
fn build_chain_path(
    timeline: &Timeline,
    segments: &[ChainSegment],
    subdivisions: usize,
    offset_ms: f64,
) -> Vec<PathControlPoint> {
    if segments.is_empty() {
        return Vec::new();
    }

    // Collect knots: K[0] is start of seg 0, K[i+1] is end of seg i.
    let mut knots: Vec<(i64, f64, f64, f64, bool)> = Vec::with_capacity(segments.len() + 1);
    let s0 = &segments[0];
    knots.push((
        s0.start_tick,
        s0.start_lane,
        s0.start_width,
        s0.start_height,
        s0.is_curve,
    ));
    for seg in segments {
        knots.push((
            seg.end_tick,
            seg.end_lane,
            seg.end_width,
            seg.end_height,
            seg.is_curve,
        ));
    }

    let subdiv = subdivisions.max(1);
    let mut path = Vec::with_capacity(segments.len() * subdiv + 1);

    // Emit initial knot.
    let k0 = knots[0];
    path.push(PathControlPoint {
        abs_tick: k0.0,
        time_ms: timeline.abs_tick_to_time_ms(k0.0) + offset_ms,
        lane: k0.1,
        width: k0.2,
        is_curve: k0.4,
        height: k0.3,
    });

    for (seg_idx, seg) in segments.iter().enumerate() {
        if !seg.is_curve || subdiv <= 1 || seg.end_tick <= seg.start_tick {
            path.push(PathControlPoint {
                abs_tick: seg.end_tick,
                time_ms: timeline.abs_tick_to_time_ms(seg.end_tick) + offset_ms,
                lane: seg.end_lane,
                width: seg.end_width,
                is_curve: seg.is_curve,
                height: seg.end_height,
            });
            continue;
        }

        let p1 = knots[seg_idx];
        let p2 = knots[seg_idx + 1];
        let p0 = if seg_idx > 0 { knots[seg_idx - 1] } else { p1 };
        let p3 = if seg_idx + 2 < knots.len() {
            knots[seg_idx + 2]
        } else {
            p2
        };

        for step in 1..=subdiv {
            let t = (step as f64) / (subdiv as f64);
            let tick_f = (p1.0 as f64) + ((p2.0 - p1.0) as f64) * t;
            let abs_tick = tick_f.round() as i64;
            let time_ms = timeline.abs_tick_f64_to_time_ms(tick_f) + offset_ms;

            let (lane, width, height) = if step == subdiv {
                (p2.1, p2.2, p2.3)
            } else {
                let l = catmull_rom(p0.1, p1.1, p2.1, p3.1, t).clamp(0.0, 16.0);
                let w = catmull_rom(p0.2, p1.2, p2.2, p3.2, t).clamp(1.0, 16.0);
                let h = catmull_rom(p0.3, p1.3, p2.3, p3.3, t).max(0.0);
                (l, w, h)
            };

            path.push(PathControlPoint {
                abs_tick,
                time_ms,
                lane,
                width,
                is_curve: true,
                height,
            });
        }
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

fn is_slide_continuation_parent(parent_type: &Option<String>) -> bool {
    match parent_type.as_deref() {
        Some("SLD" | "SLC" | "SXD" | "SXC") => true,
        None => true,
        _ => false,
    }
}

fn is_air_slide_continuation_parent(parent_type: &Option<String>) -> bool {
    matches!(parent_type.as_deref(), Some("ASC" | "ASD" | "AHD" | "AHX"))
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

    let progjudge_bpm = opts
        .override_progjudge_bpm
        .filter(|v| *v > 0.0 && v.is_finite())
        .unwrap_or(raw.header.progjudge_bpm);
    let progjudge_aer = opts
        .override_progjudge_aer
        .filter(|v| *v > 0.0 && v.is_finite())
        .unwrap_or(raw.header.progjudge_aer);

    // Resolve abs_tick for every raw note and sort stably by (abs_tick, line_no).
    let mut resolved_notes: Vec<(i64, &RawNote)> = raw
        .notes
        .iter()
        .map(|n| (timeline.measure_tick_to_abs_tick(n.measure, n.tick), n))
        .collect();
    resolved_notes.sort_by_key(|(t, n)| (*t, n.line_no));

    // Collect `(abs_tick, lane, width)` of Air* and Flick children that can attach to a Slide tail
    // (per specs/c2s_judge_math.md §2.2: Slide suppresses its tail tick if an AIR* or FLK attaches
    // at `t == end_tick` on overlapping lanes).
    // Also collect `(abs_tick, lane, width)` of explicit AIR*, explicit AAC, and playable ALD
    // (`density > 0`) that suppress an AirHold (`AHD`/`AHX`/`ASD`/`ASC`) segment tail `AirAction`
    // (per P1-8 verified on 0003_00.c2s, 0428_04.c2s, 8206_05.c2s).
    let mut slide_tail_children: HashMap<i64, Vec<(i32, i32)>> = HashMap::new();
    let mut air_hold_tail_suppressors: HashMap<i64, Vec<(i32, i32)>> = HashMap::new();
    for (abs_tick, n) in &resolved_notes {
        let is_air_or_flick = matches!(
            n.op,
            RawNoteOp::Flick
                | RawNoteOp::AirUp
                | RawNoteOp::AirDown
                | RawNoteOp::AirUpLeft
                | RawNoteOp::AirUpRight
                | RawNoteOp::AirDownLeft
                | RawNoteOp::AirDownRight
                | RawNoteOp::AirHold
                | RawNoteOp::AirHoldEx
                | RawNoteOp::AirSlideStraight
                | RawNoteOp::AirSlideCurve
        );
        if is_air_or_flick {
            slide_tail_children
                .entry(*abs_tick)
                .or_default()
                .push((n.lane, n.width));
        }

        let suppresses_air_hold_tail = matches!(
            n.op,
            RawNoteOp::AirUp
                | RawNoteOp::AirDown
                | RawNoteOp::AirUpLeft
                | RawNoteOp::AirUpRight
                | RawNoteOp::AirDownLeft
                | RawNoteOp::AirDownRight
                | RawNoteOp::AirAction
        ) || (matches!(n.op, RawNoteOp::AirCrush)
            && n.air_crush_density.unwrap_or(0) > 0);
        if suppresses_air_hold_tail {
            air_hold_tail_suppressors
                .entry(*abs_tick)
                .or_default()
                .push((n.lane, n.width));
        }
    }

    // Separate notes into:
    // 1. Ground point/hold notes (non-chain)
    // 2. Chained Slide notes (`SLD`/`SLC`/`SXD`/`SXC`)
    // 3. Chained Air-Slide notes (`ASC`/`ASD`)
    // 4. Air / AirHold / AirCrush / AirAction notes
    let mut ground_notes: Vec<NoteEvent> = Vec::new();
    let mut slide_chains: Vec<PendingChain> = Vec::new();
    let mut air_slide_chains: Vec<PendingChain> = Vec::new();
    let mut air_attachments: Vec<(i64, &RawNote)> = Vec::new();

    for (abs_tick, n) in resolved_notes {
        match n.op {
            RawNoteOp::Tap | RawNoteOp::ExTap | RawNoteOp::Flick | RawNoteOp::Mine => {
                let kind = match n.op {
                    RawNoteOp::Tap => NoteKind::Tap,
                    RawNoteOp::ExTap => NoteKind::ExTap,
                    RawNoteOp::Flick => NoteKind::Flick,
                    RawNoteOp::Mine => NoteKind::Mine,
                    _ => unreachable!(),
                };
                let time_ms = timeline.abs_tick_to_time_ms(abs_tick) + opts.offset_ms;
                ground_notes.push(NoteEvent {
                    id: 0,
                    kind,
                    measure: n.measure,
                    tick: n.tick,
                    abs_tick,
                    time_ms,
                    end_abs_tick: abs_tick,
                    end_time_ms: time_ms,
                    lane: n.lane,
                    width: n.width,
                    height: 0.0,
                    raw_opcode: n.raw_opcode.clone(),
                    judge_ticks_ms: vec![time_ms],
                    path: Vec::new(),
                    parent_id: None,
                });
            }
            RawNoteOp::Hold | RawNoteOp::ExHold => {
                let end_tick = abs_tick.saturating_add(n.duration_ticks);
                let time_ms = timeline.abs_tick_to_time_ms(abs_tick) + opts.offset_ms;
                let end_time_ms = timeline.abs_tick_to_time_ms(end_tick) + opts.offset_ms;
                // Per specs/c2s_judge_math.md §2.2 & GV-3: Hold uses include_end = false (strictly interior ticks).
                let judge_ticks_ms = generate_progressive_judge_ticks(
                    &timeline,
                    abs_tick,
                    end_tick,
                    progjudge_bpm,
                    progjudge_aer,
                    false,
                    opts.offset_ms,
                );
                let path = vec![
                    PathControlPoint {
                        abs_tick,
                        time_ms,
                        lane: n.lane as f64,
                        width: n.width as f64,
                        is_curve: false,
                        height: 0.0,
                    },
                    PathControlPoint {
                        abs_tick: end_tick,
                        time_ms: end_time_ms,
                        lane: n.lane as f64,
                        width: n.width as f64,
                        is_curve: false,
                        height: 0.0,
                    },
                ];
                ground_notes.push(NoteEvent {
                    id: 0,
                    kind: NoteKind::Hold,
                    measure: n.measure,
                    tick: n.tick,
                    abs_tick,
                    time_ms,
                    end_abs_tick: end_tick,
                    end_time_ms,
                    lane: n.lane,
                    width: n.width,
                    height: 0.0,
                    raw_opcode: n.raw_opcode.clone(),
                    judge_ticks_ms,
                    path,
                    parent_id: None,
                });
            }
            RawNoteOp::SlideStraight
            | RawNoteOp::SlideCurve
            | RawNoteOp::ExSlideStraight
            | RawNoteOp::ExSlideCurve => {
                let end_tick = abs_tick.saturating_add(n.duration_ticks);
                let is_curve = matches!(n.op, RawNoteOp::SlideCurve | RawNoteOp::ExSlideCurve);
                let seg = ChainSegment {
                    start_tick: abs_tick,
                    end_tick,
                    start_lane: n.lane as f64,
                    start_width: n.width as f64,
                    start_height: 0.0,
                    end_lane: n.end_lane as f64,
                    end_width: n.end_width as f64,
                    end_height: 0.0,
                    is_curve,
                };

                // Try extending an existing open slide chain ending at (abs_tick, lane, width) (FIFO pairing).
                let attached = if is_slide_continuation_parent(&n.parent_type) {
                    slide_chains
                        .iter_mut()
                        .find(|c| {
                            !c.extended
                                && c.end_tick == abs_tick
                                && c.end_lane == n.lane
                                && c.end_width == n.width
                        })
                } else {
                    None
                };

                if let Some(chain) = attached {
                    chain.end_tick = end_tick;
                    chain.end_lane = n.end_lane;
                    chain.end_width = n.end_width;
                    chain.segments.push(seg);
                } else {
                    slide_chains.push(PendingChain {
                        kind: NoteKind::Slide,
                        raw_opcode: n.raw_opcode.clone(),
                        measure: n.measure,
                        tick: n.tick,
                        start_tick: abs_tick,
                        end_tick,
                        start_lane: n.lane,
                        start_width: n.width,
                        end_lane: n.end_lane,
                        end_width: n.end_width,
                        start_height: 0.0,
                        end_height: 0.0,
                        parent_type: n.parent_type.clone(),
                        segments: vec![seg],
                        extended: false,
                    });
                }
            }
            RawNoteOp::AirHold
            | RawNoteOp::AirHoldEx
            | RawNoteOp::AirSlideStraight
            | RawNoteOp::AirSlideCurve => {
                let end_tick = abs_tick.saturating_add(n.duration_ticks);
                let is_curve = matches!(n.op, RawNoteOp::AirSlideCurve);
                let is_ahd = matches!(n.op, RawNoteOp::AirHold | RawNoteOp::AirHoldEx);
                let mut seg = ChainSegment {
                    start_tick: abs_tick,
                    end_tick,
                    start_lane: n.lane as f64,
                    start_width: n.width as f64,
                    start_height: n.start_height,
                    end_lane: n.end_lane as f64,
                    end_width: n.end_width as f64,
                    end_height: n.end_height,
                    is_curve,
                };

                let attached = if is_air_slide_continuation_parent(&n.parent_type) {
                    air_slide_chains.iter_mut().find(|c| {
                        !c.extended
                            && c.end_tick == abs_tick
                            && c.end_lane == n.lane
                            && c.end_width == n.width
                            && (is_ahd || (c.end_height - n.start_height).abs() < 0.05)
                    })
                } else {
                    None
                };

                if let Some(chain) = attached {
                    if is_ahd {
                        seg.start_height = chain.end_height;
                        seg.end_height = chain.end_height;
                    }
                    chain.end_tick = end_tick;
                    chain.end_lane = n.end_lane;
                    chain.end_width = n.end_width;
                    chain.end_height = seg.end_height;
                    chain.segments.push(seg);
                } else {
                    air_slide_chains.push(PendingChain {
                        kind: NoteKind::AirHold,
                        raw_opcode: n.raw_opcode.clone(),
                        measure: n.measure,
                        tick: n.tick,
                        start_tick: abs_tick,
                        end_tick,
                        start_lane: n.lane,
                        start_width: n.width,
                        end_lane: n.end_lane,
                        end_width: n.end_width,
                        start_height: n.start_height,
                        end_height: n.end_height,
                        parent_type: n.parent_type.clone(),
                        segments: vec![seg],
                        extended: false,
                    });
                }
            }
            RawNoteOp::AirUp
            | RawNoteOp::AirDown
            | RawNoteOp::AirUpLeft
            | RawNoteOp::AirUpRight
            | RawNoteOp::AirDownLeft
            | RawNoteOp::AirDownRight
            | RawNoteOp::AirCrush
            | RawNoteOp::AirAction => {
                air_attachments.push((abs_tick, n));
            }
        }
    }

    // Materialize chained slides into ground_notes.
    for chain in slide_chains {
        let time_ms = timeline.abs_tick_to_time_ms(chain.start_tick) + opts.offset_ms;
        let end_time_ms = timeline.abs_tick_to_time_ms(chain.end_tick) + opts.offset_ms;
        let has_tail_child = slide_tail_children
            .get(&chain.end_tick)
            .map(|children| {
                let s0 = chain.end_lane;
                let s1 = chain.end_lane + chain.end_width;
                children.iter().any(|&(cl, cw)| {
                    let c0 = cl;
                    let c1 = cl + cw;
                    c0 < s1 && s0 < c1
                })
            })
            .unwrap_or(false);
        let judge_ticks_ms = generate_progressive_judge_ticks(
            &timeline,
            chain.start_tick,
            chain.end_tick,
            progjudge_bpm,
            progjudge_aer,
            !has_tail_child,
            opts.offset_ms,
        );
        let path = build_chain_path(&timeline, &chain.segments, opts.curve_subdivisions, opts.offset_ms);
        ground_notes.push(NoteEvent {
            id: 0,
            kind: chain.kind,
            measure: chain.measure,
            tick: chain.tick,
            abs_tick: chain.start_tick,
            time_ms,
            end_abs_tick: chain.end_tick,
            end_time_ms,
            lane: chain.start_lane,
            width: chain.start_width,
            height: 0.0,
            raw_opcode: chain.raw_opcode,
            judge_ticks_ms,
            path,
            parent_id: None,
        });
    }

    // Sort ground notes deterministically and assign temporary IDs so air notes can link parent_id.
    ground_notes.sort_by(|a, b| {
        a.abs_tick
            .cmp(&b.abs_tick)
            .then_with(|| a.lane.cmp(&b.lane))
            .then_with(|| a.width.cmp(&b.width))
    });

    // Build lookup index for parent ground notes by (end_abs_tick, lane, width) and (abs_tick, lane, width).
    let mut parent_index_start: HashMap<(i64, i32, i32), usize> = HashMap::new();
    let mut parent_index_end: HashMap<(i64, i32, i32), usize> = HashMap::new();
    for (idx, gn) in ground_notes.iter().enumerate() {
        parent_index_start.insert((gn.abs_tick, gn.lane, gn.width), idx);
        let (end_l, end_w) = gn
            .path
            .last()
            .map(|p| (p.lane.round() as i32, p.width.round() as i32))
            .unwrap_or((gn.lane, gn.width));
        parent_index_end.insert((gn.end_abs_tick, end_l, end_w), idx);
    }

    let find_parent_idx = |abs_tick: i64, lane: i32, width: i32, parent_type: &Option<String>| -> Option<usize> {
        // Hold/Slide tail airs match parent end_abs_tick; Tap/ExTap/Flick airs match start abs_tick.
        if matches!(
            parent_type.as_deref(),
            Some("HLD" | "HXD" | "SLD" | "SLC" | "SXD" | "SXC")
        ) {
            parent_index_end
                .get(&(abs_tick, lane, width))
                .or_else(|| parent_index_start.get(&(abs_tick, lane, width)))
                .copied()
        } else {
            parent_index_start
                .get(&(abs_tick, lane, width))
                .or_else(|| parent_index_end.get(&(abs_tick, lane, width)))
                .copied()
        }
    };

    // Materialize chained Air-Hold / Air-Slide chains (`AHD`/`AHX`/`ASD`/`ASC`).
    // Per P1-8: no judge unit at `start_tick`; interior `[AIRHOLD]` presence ticks strictly in
    // `(start_tick, end_tick)` excluding segment endpoints, plus a purple `AirAction` (`AAC`)
    // check at every segment's `end_tick` (unless suppressed by an explicit `AIR*`, explicit
    // `AAC`, or playable `ALD` overlapping at that endpoint).
    let mut air_notes: Vec<(Option<usize>, NoteEvent)> = Vec::new();
    let res_i64 = timeline.resolution.max(1);
    for chain in air_slide_chains {
        let time_ms = timeline.abs_tick_to_time_ms(chain.start_tick) + opts.offset_ms;
        let end_time_ms = timeline.abs_tick_to_time_ms(chain.end_tick) + opts.offset_ms;
        let seg_end_ticks: Vec<i64> = chain.segments.iter().map(|s| s.end_tick).collect();
        let judge_ticks_ms = generate_air_hold_interior_ticks(
            &timeline,
            chain.start_tick,
            chain.end_tick,
            progjudge_bpm,
            progjudge_aer,
            &seg_end_ticks,
            opts.offset_ms,
        );
        let path = build_chain_path(&timeline, &chain.segments, opts.curve_subdivisions, opts.offset_ms);
        let parent_idx = find_parent_idx(
            chain.start_tick,
            chain.start_lane,
            chain.start_width,
            &chain.parent_type,
        );
        air_notes.push((
            parent_idx,
            NoteEvent {
                id: 0,
                kind: NoteKind::AirHold,
                measure: chain.measure,
                tick: chain.tick,
                abs_tick: chain.start_tick,
                time_ms,
                end_abs_tick: chain.end_tick,
                end_time_ms,
                lane: chain.start_lane,
                width: chain.start_width,
                height: chain.start_height,
                raw_opcode: chain.raw_opcode,
                judge_ticks_ms,
                path,
                parent_id: None,
            },
        ));

        for seg in &chain.segments {
            if seg.end_tick <= seg.start_tick {
                continue;
            }
            let seg_lane = seg.end_lane.round() as i32;
            let seg_width = seg.end_width.round().max(1.0) as i32;
            let is_suppressed = air_hold_tail_suppressors
                .get(&seg.end_tick)
                .map(|children| {
                    let s0 = seg_lane;
                    let s1 = seg_lane + seg_width;
                    children.iter().any(|&(cl, cw)| {
                        let c0 = cl;
                        let c1 = cl + cw;
                        c0 < s1 && s0 < c1
                    })
                })
                .unwrap_or(false);
            if !is_suppressed {
                let seg_end_ms = timeline.abs_tick_to_time_ms(seg.end_tick) + opts.offset_ms;
                air_notes.push((
                    None,
                    NoteEvent {
                        id: 0,
                        kind: NoteKind::AirAction,
                        measure: (seg.end_tick / res_i64) as i32,
                        tick: (seg.end_tick % res_i64) as i32,
                        abs_tick: seg.end_tick,
                        time_ms: seg_end_ms,
                        end_abs_tick: seg.end_tick,
                        end_time_ms: seg_end_ms,
                        lane: seg_lane,
                        width: seg_width,
                        height: seg.end_height,
                        raw_opcode: "AAC".to_string(),
                        judge_ticks_ms: vec![seg_end_ms],
                        path: Vec::new(),
                        parent_id: None,
                    },
                ));
            }
        }
    }

    // Materialize standalone Air / AirHold / AirCrush / AirAction notes.
    for (abs_tick, n) in air_attachments {
        let time_ms = timeline.abs_tick_to_time_ms(abs_tick) + opts.offset_ms;
        match n.op {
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
                let parent_idx = find_parent_idx(abs_tick, n.lane, n.width, &n.parent_type);
                air_notes.push((
                    parent_idx,
                    NoteEvent {
                        id: 0,
                        kind,
                        measure: n.measure,
                        tick: n.tick,
                        abs_tick,
                        time_ms,
                        end_abs_tick: abs_tick,
                        end_time_ms: time_ms,
                        lane: n.lane,
                        width: n.width,
                        height: 0.0,
                        raw_opcode: n.raw_opcode.clone(),
                        judge_ticks_ms: vec![time_ms],
                        path: Vec::new(),
                        parent_id: None,
                    },
                ));
            }
            RawNoteOp::AirCrush => {
                let end_tick = abs_tick.saturating_add(n.duration_ticks);
                let end_time_ms = timeline.abs_tick_to_time_ms(end_tick) + opts.offset_ms;
                let density = n.air_crush_density.unwrap_or(0);
                let judge_ticks_ms =
                    generate_air_crush_judge_ticks(&timeline, abs_tick, end_tick, density, opts.offset_ms);
                let path = vec![
                    PathControlPoint {
                        abs_tick,
                        time_ms,
                        lane: n.lane as f64,
                        width: n.width as f64,
                        is_curve: false,
                        height: n.start_height,
                    },
                    PathControlPoint {
                        abs_tick: end_tick,
                        time_ms: end_time_ms,
                        lane: n.end_lane as f64,
                        width: n.end_width as f64,
                        is_curve: false,
                        height: n.end_height,
                    },
                ];
                air_notes.push((
                    None,
                    NoteEvent {
                        id: 0,
                        kind: NoteKind::AirCrush,
                        measure: n.measure,
                        tick: n.tick,
                        abs_tick,
                        time_ms,
                        end_abs_tick: end_tick,
                        end_time_ms,
                        lane: n.lane,
                        width: n.width,
                        height: n.start_height,
                        raw_opcode: n.raw_opcode.clone(),
                        judge_ticks_ms,
                        path,
                        parent_id: None,
                    },
                ));
            }
            RawNoteOp::AirAction => {
                air_notes.push((
                    None,
                    NoteEvent {
                        id: 0,
                        kind: NoteKind::AirAction,
                        measure: n.measure,
                        tick: n.tick,
                        abs_tick,
                        time_ms,
                        end_abs_tick: abs_tick,
                        end_time_ms: time_ms,
                        lane: n.lane,
                        width: n.width,
                        height: n.start_height,
                        raw_opcode: n.raw_opcode.clone(),
                        judge_ticks_ms: vec![time_ms],
                        path: Vec::new(),
                        parent_id: None,
                    },
                ));
            }
            _ => {}
        }
    }

    // Merge ground and air notes, assign final stable 1-based IDs, and resolve parent_id.
    let mut tagged: Vec<(bool, Option<usize>, usize, NoteEvent)> =
        Vec::with_capacity(ground_notes.len() + air_notes.len());
    for (g_idx, gn) in ground_notes.into_iter().enumerate() {
        tagged.push((true, None, g_idx, gn));
    }
    for (p_idx, an) in air_notes {
        tagged.push((false, p_idx, usize::MAX, an));
    }

    // Sort all notes by (abs_tick, is_air, lane, width) so ground notes precede attached air notes.
    tagged.sort_by(|a, b| {
        a.3.abs_tick
            .cmp(&b.3.abs_tick)
            .then_with(|| (!a.0).cmp(&(!b.0)))
            .then_with(|| a.3.lane.cmp(&b.3.lane))
            .then_with(|| a.3.width.cmp(&b.3.width))
    });

    // Map old ground index -> final 1-based NoteEvent::id.
    let mut ground_idx_to_id: HashMap<usize, u32> = HashMap::new();
    for (final_idx, (is_ground, _, g_idx, note)) in tagged.iter_mut().enumerate() {
        let id = (final_idx + 1) as u32;
        note.id = id;
        if *is_ground {
            ground_idx_to_id.insert(*g_idx, id);
        }
    }

    let mut notes: Vec<NoteEvent> = Vec::with_capacity(tagged.len());
    for (_, parent_g_idx, _, mut note) in tagged {
        if let Some(pg) = parent_g_idx {
            note.parent_id = ground_idx_to_id.get(&pg).copied();
        }
        if opts.mirror {
            note.lane = mirror_lane_i32(note.lane, note.width);
            note.kind = mirror_kind(note.kind);
            for pt in &mut note.path {
                pt.lane = mirror_lane_f64(pt.lane, pt.width);
            }
        }
        notes.push(note);
    }

    // Compute total_judge_count (per specs/c2s_judge_math.md §1.1 & §2.2: includes Mine = +1 unit,
    // matching official T_JUDGE_ALL and JudgeSession::total_notes()) and duration_ms.
    // Decorative visual-only AirCrush notes (empty judge_ticks_ms) contribute 0 units and do not
    // extend playable duration_ms.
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

    // Apply offset_ms to timeline segments as well so all timestamps share the same clock.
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
        tutorial: raw.header.tutorial,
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
    }
}
