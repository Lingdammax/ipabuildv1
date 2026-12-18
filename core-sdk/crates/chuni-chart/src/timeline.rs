//! Exact `.c2s` timeline engine:
//! - In CHUNITHM `.c2s`, `(measure, tick)` always maps linearly to
//!   `abs_tick = measure * RESOLUTION + tick` (verified against `T_FIRST_RES`/`T_FINAL_RES`
//!   across multi-MET charts such as Aleph-0 Ultima with 38 `MET` and 155 `BPM` changes).
//! - `MET` segments specify barline/beatline intervals (`bar_ticks = resolution * numerator / denominator`)
//!   for visual barline rendering without shifting `abs_tick`.
//! - Continuous multi-segment `BPM` integral (`abs_tick <-> time_ms`) uses Neumaier compensated
//!   `f64` summation for zero cumulative drift.
//! - Visual scroll speed modifiers (`SFL`/`SLP`/`DCM`/`DCS`/`STP`) are compiled into
//!   `speed_events` without affecting audio/judgment timestamps.

use crate::parser::{RawChart, RawMetEvent};
use chuni_types::{BpmSegment, MeterSegment, SpeedEvent};

/// Per-note / per-vertex Donkama (`DCM` / `DCS`) visual scroll-speed override over
/// half-open tick interval `[start_tick, end_tick)`. Does NOT warp the global timeline.
#[derive(Debug, Clone)]
pub struct DcmEvent {
    pub start_tick: i64,
    pub end_tick: i64,
    pub speed: f64,
}

/// Compiled timeline providing exact conversions between `(measure, tick)`, `abs_tick`,
/// and `time_ms`, plus BPM lookup, meter/barline segments, visual speed events (`SFL`/`SLP`/`STP`),
/// and Donkama per-note/vertex overrides (`DCM`/`DCS`).
#[derive(Debug, Clone)]
pub struct Timeline {
    pub resolution: i64,
    pub ticks_per_beat: f64,
    pub meter_segments: Vec<MeterSegment>,
    pub bpm_segments: Vec<BpmSegment>,
    pub speed_events: Vec<SpeedEvent>,
    pub dcm_events: Vec<DcmEvent>,
}

impl Timeline {
    /// Builds an exact timeline from a parsed [`RawChart`].
    pub fn build(raw: &RawChart) -> Self {
        let resolution = (raw.header.resolution.max(1)) as i64;
        let ticks_per_beat = resolution as f64 / 4.0;

        // 1. Normalize MET events (sort stably by abs_tick, line_no; dedupe same abs_tick).
        let def_num = raw.header.met_def[0];
        let def_den = raw.header.met_def[1];

        let mut sorted_mets: Vec<(i64, RawMetEvent)> = raw
            .met_events
            .iter()
            .cloned()
            .map(|m| (Self::calc_abs_tick(resolution, m.measure, m.tick), m))
            .collect();
        sorted_mets.sort_by_key(|(abs_tick, m)| (*abs_tick, m.line_no));

        let mut dedup_mets: Vec<(i64, RawMetEvent)> = Vec::with_capacity(sorted_mets.len() + 1);
        for item in sorted_mets {
            if let Some(last) = dedup_mets.last_mut() {
                if last.0 == item.0 {
                    *last = item;
                    continue;
                }
            }
            dedup_mets.push(item);
        }

        if dedup_mets.is_empty() || dedup_mets[0].0 > 0 {
            dedup_mets.insert(
                0,
                (
                    0,
                    RawMetEvent {
                        measure: 0,
                        tick: 0,
                        numerator: def_num,
                        denominator: def_den,
                        line_no: 0,
                    },
                ),
            );
        }

        let mut meter_segments: Vec<MeterSegment> = dedup_mets
            .into_iter()
            .map(|(abs_tick, m)| MeterSegment {
                measure: m.measure,
                tick: m.tick,
                abs_tick,
                time_ms: 0.0,
                numerator: m.numerator,
                denominator: m.denominator,
            })
            .collect();

        // 2. Build BPM segments with Neumaier compensated f64 integration (zero drift).
        let def_bpm = if raw.header.bpm_def[0] > 0.0 && raw.header.bpm_def[0].is_finite() {
            raw.header.bpm_def[0]
        } else {
            120.0
        };

        let mut bpm_raw_with_tick: Vec<(i64, usize, i32, i32, f64)> = raw
            .bpm_events
            .iter()
            .filter(|b| b.bpm > 0.0 && b.bpm.is_finite())
            .map(|b| {
                let abs_tick = Self::calc_abs_tick(resolution, b.measure, b.tick);
                (abs_tick, b.line_no, b.measure, b.tick, b.bpm)
            })
            .collect();

        bpm_raw_with_tick.sort_by_key(|x| (x.0, x.1));

        let mut dedup_bpms: Vec<(i64, i32, i32, f64)> = Vec::with_capacity(bpm_raw_with_tick.len() + 1);
        for (abs_tick, _line, measure, tick, bpm) in bpm_raw_with_tick {
            if let Some(last) = dedup_bpms.last_mut() {
                if last.0 == abs_tick {
                    *last = (abs_tick, measure, tick, bpm);
                    continue;
                }
            }
            dedup_bpms.push((abs_tick, measure, tick, bpm));
        }

        if dedup_bpms.is_empty() || dedup_bpms[0].0 > 0 {
            dedup_bpms.insert(0, (0, 0, 0, def_bpm));
        }

        let mut bpm_segments: Vec<BpmSegment> = Vec::with_capacity(dedup_bpms.len());
        let mut acc_time_ms: f64 = 0.0;
        let mut compensation: f64 = 0.0;

        for (i, &(abs_tick, measure, tick, bpm)) in dedup_bpms.iter().enumerate() {
            if i == 0 {
                let t0 = if abs_tick == 0 {
                    0.0
                } else {
                    (abs_tick as f64) * (60_000.0 / (bpm * ticks_per_beat))
                };
                acc_time_ms = t0;
                bpm_segments.push(BpmSegment {
                    measure,
                    tick,
                    abs_tick,
                    time_ms: t0,
                    bpm,
                });
            } else {
                let prev = &bpm_segments[i - 1];
                let delta_ticks = (abs_tick - prev.abs_tick) as f64;
                let delta_ms = delta_ticks * (60_000.0 / (prev.bpm * ticks_per_beat));
                let t = acc_time_ms + delta_ms;
                if acc_time_ms.abs() >= delta_ms.abs() {
                    compensation += (acc_time_ms - t) + delta_ms;
                } else {
                    compensation += (delta_ms - t) + acc_time_ms;
                }
                acc_time_ms = t;
                bpm_segments.push(BpmSegment {
                    measure,
                    tick,
                    abs_tick,
                    time_ms: acc_time_ms + compensation,
                    bpm,
                });
            }
        }

        let mut timeline = Self {
            resolution,
            ticks_per_beat,
            meter_segments: Vec::new(),
            bpm_segments,
            speed_events: Vec::new(),
            dcm_events: Vec::new(),
        };

        // Backfill exact time_ms on every MeterSegment.
        for seg in &mut meter_segments {
            seg.time_ms = timeline.abs_tick_to_time_ms(seg.abs_tick);
        }
        timeline.meter_segments = meter_segments;

        // 3. Compile visual speed events:
        //    - Timeline scroll modifiers (`SFL` / `SLP` / `STP` / `TIL`) -> `speed_events`
        //      with exact `hi_speed_group` preserved (`0` for global, `>=1` for `SLA` layers).
        //    - Donkama per-note / per-vertex scroll overrides (`DCM` / `DCS`) -> `dcm_events`
        //      (must NEVER be folded into timeline `speed_events`, otherwise high/low `DCM`
        //      multipliers warp or freeze all subsequent notes on the main highway!).
        let mut speed_events: Vec<SpeedEvent> = Vec::new();
        let mut dcm_events: Vec<DcmEvent> = Vec::new();
        for s in &raw.speed_events {
            let abs_tick = timeline.measure_tick_to_abs_tick(s.measure, s.tick);
            if s.opcode.eq_ignore_ascii_case("DCM") || s.opcode.eq_ignore_ascii_case("DCS") {
                if s.duration_ticks > 0 {
                    dcm_events.push(DcmEvent {
                        start_tick: abs_tick,
                        end_tick: abs_tick.saturating_add(s.duration_ticks),
                        speed: s.speed,
                    });
                }
                continue;
            }
            let time_ms = timeline.abs_tick_to_time_ms(abs_tick);
            let end_time_ms =
                timeline.abs_tick_to_time_ms(abs_tick.saturating_add(s.duration_ticks));
            speed_events.push(SpeedEvent {
                measure: s.measure,
                tick: s.tick,
                abs_tick,
                time_ms,
                duration_ticks: s.duration_ticks,
                duration_ms: (end_time_ms - time_ms).max(0.0),
                speed: s.speed,
                hi_speed_group: s.group.unwrap_or(0),
            });
        }
        speed_events.sort_by_key(|s| s.abs_tick);
        timeline.speed_events = speed_events;
        timeline.dcm_events = dcm_events;

        timeline
    }

    #[inline]
    fn calc_abs_tick(resolution: i64, measure: i32, tick: i32) -> i64 {
        (measure as i64)
            .saturating_mul(resolution)
            .saturating_add(tick as i64)
    }

    /// Computes barline spacing in ticks for a `MET` segment (`None` if barlines suppressed via 0).
    #[inline]
    pub fn bar_length_ticks(&self, numerator: u32, denominator: u32) -> Option<i64> {
        if numerator == 0 || denominator == 0 {
            return None;
        }
        let prod = self.resolution.saturating_mul(numerator as i64);
        let den = denominator as i64;
        if prod % den == 0 {
            Some(prod / den)
        } else {
            Some(((self.resolution as f64) * (numerator as f64) / (denominator as f64)).round() as i64)
        }
    }

    /// Converts `(measure, tick)` into exact `.c2s` absolute tick (`measure * RESOLUTION + tick`).
    #[inline]
    pub fn measure_tick_to_abs_tick(&self, measure: i32, tick: i32) -> i64 {
        Self::calc_abs_tick(self.resolution, measure, tick)
    }

    /// Converts an absolute tick into exact audio/judgment time in milliseconds (`f64`).
    #[inline]
    pub fn abs_tick_to_time_ms(&self, abs_tick: i64) -> f64 {
        let idx = self
            .bpm_segments
            .partition_point(|seg| seg.abs_tick <= abs_tick)
            .saturating_sub(1);
        let seg = &self.bpm_segments[idx];
        let delta_ticks = (abs_tick - seg.abs_tick) as f64;
        seg.time_ms + delta_ticks * (60_000.0 / (seg.bpm * self.ticks_per_beat))
    }

    /// Converts a fractional absolute tick into exact milliseconds (`f64`).
    #[inline]
    pub fn abs_tick_f64_to_time_ms(&self, abs_tick: f64) -> f64 {
        let floor_tick = abs_tick.floor() as i64;
        let idx = self
            .bpm_segments
            .partition_point(|seg| seg.abs_tick <= floor_tick)
            .saturating_sub(1);
        let seg = &self.bpm_segments[idx];
        let delta_ticks = abs_tick - (seg.abs_tick as f64);
        seg.time_ms + delta_ticks * (60_000.0 / (seg.bpm * self.ticks_per_beat))
    }

    /// Returns the active BPM at `abs_tick`.
    #[inline]
    pub fn bpm_at_tick(&self, abs_tick: i64) -> f64 {
        let idx = self
            .bpm_segments
            .partition_point(|seg| seg.abs_tick <= abs_tick)
            .saturating_sub(1);
        self.bpm_segments[idx].bpm
    }

    /// Inverse mapping from `time_ms` to fractional `abs_tick`.
    pub fn time_ms_to_abs_tick(&self, time_ms: f64) -> f64 {
        let idx = self
            .bpm_segments
            .partition_point(|seg| seg.time_ms <= time_ms)
            .saturating_sub(1);
        let seg = &self.bpm_segments[idx];
        let delta_ms = time_ms - seg.time_ms;
        (seg.abs_tick as f64) + delta_ms * (seg.bpm * self.ticks_per_beat) / 60_000.0
    }

    /// Resolves the Donkama (`DCM`/`DCS`) per-note/vertex visual scroll speed at `abs_tick`
    /// (`1.0` if no `DCM`/`DCS` half-open interval `[start_tick, end_tick)` covers `abs_tick`).
    #[inline]
    pub fn dcm_speed_at_tick(&self, abs_tick: i64) -> f64 {
        let mut speed = 1.0;
        for d in &self.dcm_events {
            if d.start_tick <= abs_tick && abs_tick < d.end_tick {
                speed = d.speed;
            }
        }
        speed
    }

    /// Evaluates the piecewise visual scroll tick integral `Y_0(t)` (main highway group `0`,
    /// render view only; never affects judge timestamps) over `[0, abs_tick]` applying
    /// group-0 `speed_events` (`SFL` / `SLP ... 0` / `STP` / `TIL`, default speed `1.0`).
    pub fn visual_scroll_tick(&self, abs_tick: i64) -> f64 {
        self.visual_scroll_tick_for_group(abs_tick, 0)
    }

    /// Evaluates the piecewise visual scroll tick integral `Y_g(t)` for a specific
    /// `hi_speed_group` (`0` = main highway, `>= 1` = `SLA` layer). Unlisted groups
    /// integrate at constant `1.0x` (never falling back to group `0`).
    pub fn visual_scroll_tick_for_group(&self, abs_tick: i64, hi_speed_group: i32) -> f64 {
        if abs_tick <= 0 {
            return abs_tick as f64;
        }
        // Collect all breakpoint ticks in [0, abs_tick] for this hi_speed_group.
        let mut breaks: Vec<i64> = Vec::with_capacity(self.speed_events.len() * 2 + 2);
        breaks.push(0);
        breaks.push(abs_tick);
        for ev in &self.speed_events {
            if ev.hi_speed_group != hi_speed_group {
                continue;
            }
            let s = ev.abs_tick.clamp(0, abs_tick);
            if ev.duration_ticks > 0 {
                let e = ev.abs_tick.saturating_add(ev.duration_ticks).clamp(0, abs_tick);
                if s < e {
                    breaks.push(s);
                    breaks.push(e);
                }
            } else if s > 0 && s < abs_tick {
                breaks.push(s);
            }
        }
        breaks.sort_unstable();
        breaks.dedup();

        let mut acc = 0.0;
        for win in breaks.windows(2) {
            let a = win[0];
            let b = win[1];
            if b <= a {
                continue;
            }
            // Persistent baseline from duration_ticks == 0 (TIL), overridden by active
            // windowed events (SFL / SLP / STP) covering a.
            let mut base_speed = 1.0;
            let mut win_speed = None;
            for ev in &self.speed_events {
                if ev.hi_speed_group != hi_speed_group {
                    continue;
                }
                if ev.duration_ticks <= 0 {
                    if ev.abs_tick <= a {
                        base_speed = ev.speed;
                    }
                } else if ev.abs_tick <= a && a < ev.abs_tick.saturating_add(ev.duration_ticks) {
                    win_speed = Some(ev.speed);
                }
            }
            let speed = win_speed.unwrap_or(base_speed);
            acc += ((b - a) as f64) * speed;
        }
        acc
    }
}
