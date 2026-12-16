//! Tolerant, complete plaintext `.c2s` (v1.00 ~ v1.15+) parser.
//!
//! Handles all opcodes observed across the full 8,205-chart corpus plus legacy aliases:
//! - Headers: `VERSION`, `MUSIC`, `MUSICID`, `SEQUENCEID`, `DIFFICULT`, `LEVEL`, `CREATOR`,
//!   `BPM_DEF`, `MET_DEF`, `RESOLUTION`, `CLK_DEF`, `PROGJUDGE_BPM`, `PROGJUDGE_AER`, `TUTORIAL`.
//! - Timeline: `BPM`, `MET`, `SFL`, `SLP`, `SLA`, `DCM`, `DCS`, `STP`, `CLK`.
//! - Notes: `TAP`, `CHR`/`XTP`/`XTR`, `FLK`, `MNE`, `HLD`, `HXD`, `SLD`, `SLC`, `SXD`, `SXC`,
//!   `AIR`/`AUP`, `ADW`, `AUL`, `AUR`, `ADL`, `ADR`, `AHD`, `AHX`, `ASC`, `ASD`, `ALD`/`ACR`,
//!   `AAC`/`AACT`.
//! - Footer stats: `T_REC_*`, `T_NOTE_*`, `T_NUM_*`, `T_LEN_*`, `T_JUDGE_*`, `T_FIRST_*`,
//!   `T_FINAL_*`, `T_PROG_*`, `T_CHRTYPE_*`.

use std::collections::BTreeMap;

/// Parsed header metadata from a `.c2s` file.
#[derive(Debug, Clone)]
pub struct RawHeader {
    pub version: String,
    pub music_id: Option<i32>,
    pub sequence_id: Option<i32>,
    pub difficult: Option<String>,
    pub level: Option<f64>,
    pub creator: String,
    pub bpm_def: [f64; 4],
    pub met_def: [u32; 2],
    pub resolution: i32,
    pub click_def: i32,
    pub progjudge_bpm: f64,
    pub progjudge_aer: f64,
    pub tutorial: bool,
}

impl Default for RawHeader {
    fn default() -> Self {
        Self {
            version: String::new(),
            music_id: None,
            sequence_id: None,
            difficult: None,
            level: None,
            creator: String::new(),
            bpm_def: [120.0, 120.0, 120.0, 120.0],
            met_def: [4, 4],
            resolution: 384,
            click_def: 384,
            progjudge_bpm: 240.0,
            progjudge_aer: 0.999,
            tutorial: false,
        }
    }
}

/// Raw BPM change directive: `BPM <measure> <tick> <bpm>`.
#[derive(Debug, Clone)]
pub struct RawBpmEvent {
    pub measure: i32,
    pub tick: i32,
    pub bpm: f64,
    pub line_no: usize,
}

/// Raw time signature directive: `MET <measure> <tick> <numerator> <denominator>`.
#[derive(Debug, Clone)]
pub struct RawMetEvent {
    pub measure: i32,
    pub tick: i32,
    pub numerator: u32,
    pub denominator: u32,
    pub line_no: usize,
}

/// Visual scroll speed / stop / deceleration modifier.
/// Does NOT affect audio/judge timestamps; affects render scroll coordinates only.
#[derive(Debug, Clone)]
pub struct RawSpeedEvent {
    pub opcode: String,
    pub measure: i32,
    pub tick: i32,
    pub duration_ticks: i64,
    pub speed: f64,
    /// Optional speed-layer group id (for `SLP`).
    pub group: Option<i32>,
    pub line_no: usize,
}

/// Speed layer area (`SLA <meas> <tick> <lane> <width> <dur> <group>`).
#[derive(Debug, Clone)]
pub struct RawSpeedArea {
    pub measure: i32,
    pub tick: i32,
    pub lane: i32,
    pub width: i32,
    pub duration_ticks: i64,
    pub group: i32,
    pub line_no: usize,
}

/// Metronome click marker (`CLK <meas> <tick>`).
#[derive(Debug, Clone)]
pub struct RawClickEvent {
    pub measure: i32,
    pub tick: i32,
    pub line_no: usize,
}

/// Normalized opcode category for parsed raw notes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RawNoteOp {
    Tap,
    ExTap,
    Flick,
    Mine,
    Hold,
    ExHold,
    SlideStraight,
    SlideCurve,
    ExSlideStraight,
    ExSlideCurve,
    AirUp,
    AirDown,
    AirUpLeft,
    AirUpRight,
    AirDownLeft,
    AirDownRight,
    AirHold,
    AirHoldEx,
    AirSlideStraight,
    AirSlideCurve,
    AirCrush,
    AirAction,
}

/// Parsed raw note record directly from a `.c2s` line.
#[derive(Debug, Clone)]
pub struct RawNote {
    pub op: RawNoteOp,
    pub raw_opcode: String,
    pub measure: i32,
    pub tick: i32,
    pub lane: i32,
    pub width: i32,
    pub duration_ticks: i64,
    pub end_lane: i32,
    pub end_width: i32,
    pub start_height: f64,
    pub end_height: f64,
    /// Parent opcode string (e.g., `"SLD"`, `"HLD"`, `"TAP"`, `"CHR"`, `"ASC"`, `"ASD"`).
    pub parent_type: Option<String>,
    /// Optional directional/effect/color tag (e.g., `"UP"`, `"DW"`, `"L"`, `"R"`, `"DEF"`, `"CYN"`).
    pub modifier: Option<String>,
    /// Air-Crush (`ALD`) density interval in ticks (0 = visual-only / non-judgeable).
    pub air_crush_density: Option<i64>,
    pub line_no: usize,
}

/// Complete parsed AST of a `.c2s` file.
#[derive(Debug, Clone, Default)]
pub struct RawChart {
    pub header: RawHeader,
    pub bpm_events: Vec<RawBpmEvent>,
    pub met_events: Vec<RawMetEvent>,
    pub speed_events: Vec<RawSpeedEvent>,
    pub speed_areas: Vec<RawSpeedArea>,
    pub click_events: Vec<RawClickEvent>,
    pub notes: Vec<RawNote>,
    /// Recorded footer statistics (`T_JUDGE_ALL`, `T_FIRST_MSEC`, `T_FINAL_MSEC`, etc.).
    pub footer_stats: BTreeMap<String, i64>,
    pub warnings: Vec<String>,
}

/// Split a `.c2s` line into fields. Standard `.c2s` uses TAB (`\t`) separators;
/// falls back to ASCII whitespace if no tabs are present so hand-written test charts work seamlessly.
fn split_fields(line: &str) -> Vec<&str> {
    if line.contains('\t') {
        line.split('\t').map(|s| s.trim()).collect()
    } else {
        line.split_whitespace().collect()
    }
}

fn parse_i32(field: Option<&&str>, default: i32, warn: &mut Vec<String>, line_no: usize, name: &str) -> i32 {
    match field {
        Some(s) if !s.is_empty() => match s.parse::<i32>() {
            Ok(v) => v,
            Err(_) => {
                // Tolerate float-formatted integers if any appear in custom charts.
                if let Ok(fv) = s.parse::<f64>() {
                    fv.round() as i32
                } else {
                    warn.push(format!("line {}: invalid i32 for {}: '{}'", line_no, name, s));
                    default
                }
            }
        },
        _ => default,
    }
}

fn parse_i64(field: Option<&&str>, default: i64, warn: &mut Vec<String>, line_no: usize, name: &str) -> i64 {
    match field {
        Some(s) if !s.is_empty() => match s.parse::<i64>() {
            Ok(v) => v,
            Err(_) => {
                if let Ok(fv) = s.parse::<f64>() {
                    fv.round() as i64
                } else {
                    warn.push(format!("line {}: invalid i64 for {}: '{}'", line_no, name, s));
                    default
                }
            }
        },
        _ => default,
    }
}

fn parse_u32(field: Option<&&str>, default: u32, warn: &mut Vec<String>, line_no: usize, name: &str) -> u32 {
    match field {
        Some(s) if !s.is_empty() => match s.parse::<u32>() {
            Ok(v) => v,
            Err(_) => {
                warn.push(format!("line {}: invalid u32 for {}: '{}'", line_no, name, s));
                default
            }
        },
        _ => default,
    }
}

fn parse_f64(field: Option<&&str>, default: f64, warn: &mut Vec<String>, line_no: usize, name: &str) -> f64 {
    match field {
        Some(s) if !s.is_empty() => match s.parse::<f64>() {
            Ok(v) if v.is_finite() => v,
            _ => {
                warn.push(format!("line {}: invalid f64 for {}: '{}'", line_no, name, s));
                default
            }
        },
        _ => default,
    }
}

/// Parses a plaintext `.c2s` chart string into a [`RawChart`].
/// Never panics on malformed or unknown lines; records diagnostics into `RawChart::warnings`.
pub fn parse_c2s(raw: &str) -> RawChart {
    let mut chart = RawChart::default();

    for (idx, raw_line) in raw.lines().enumerate() {
        let line_no = idx + 1;
        let trimmed = raw_line.trim_matches(|c| c == '\r' || c == '\n').trim();
        if trimmed.is_empty()
            || trimmed.starts_with('#')
            || trimmed.starts_with("//")
            || trimmed.starts_with(';')
        {
            continue;
        }

        let fields = split_fields(trimmed);
        if fields.is_empty() || fields[0].is_empty() {
            continue;
        }
        let op = fields[0];

        // Footer/statistics directives (`T_REC_*`, `T_NOTE_*`, `T_NUM_*`, `T_LEN_*`,
        // `T_JUDGE_*`, `T_FIRST_*`, `T_FINAL_*`, `T_PROG_*`, `T_CHRTYPE_*`).
        if op.starts_with("T_") {
            if let Some(val_str) = fields.get(1) {
                if let Ok(v) = val_str.parse::<i64>() {
                    chart.footer_stats.insert(op.to_string(), v);
                }
            }
            continue;
        }

        match op {
            // ---------------- Header Directives ----------------
            "VERSION" => {
                if fields.len() >= 3 {
                    chart.header.version = format!("{} {}", fields[1], fields[2]);
                } else if fields.len() == 2 {
                    chart.header.version = fields[1].to_string();
                }
            }
            "MUSIC" | "MUSICID" => {
                chart.header.music_id = Some(parse_i32(
                    fields.get(1),
                    0,
                    &mut chart.warnings,
                    line_no,
                    op,
                ));
            }
            "SEQUENCEID" => {
                chart.header.sequence_id = Some(parse_i32(
                    fields.get(1),
                    0,
                    &mut chart.warnings,
                    line_no,
                    op,
                ));
            }
            "DIFFICULT" => {
                if let Some(v) = fields.get(1) {
                    chart.header.difficult = Some((*v).to_string());
                }
            }
            "LEVEL" => {
                chart.header.level = Some(parse_f64(
                    fields.get(1),
                    0.0,
                    &mut chart.warnings,
                    line_no,
                    op,
                ));
            }
            "CREATOR" => {
                // Preserve creator names that might contain spaces or tabs.
                if let Some(rest) = raw_line.trim_end_matches(&['\r', '\n'][..]).strip_prefix("CREATOR") {
                    chart.header.creator = rest.trim().to_string();
                }
            }
            "BPM_DEF" => {
                let b0 = parse_f64(fields.get(1), 120.0, &mut chart.warnings, line_no, "BPM_DEF[0]");
                let b1 = parse_f64(fields.get(2), b0, &mut chart.warnings, line_no, "BPM_DEF[1]");
                let b2 = parse_f64(fields.get(3), b0, &mut chart.warnings, line_no, "BPM_DEF[2]");
                let b3 = parse_f64(fields.get(4), b0, &mut chart.warnings, line_no, "BPM_DEF[3]");
                chart.header.bpm_def = [b0, b1, b2, b3];
            }
            "MET_DEF" => {
                // In .c2s: MET_DEF <beat_type_den> <beats_per_bar_num> (e.g. `4 4`, `8 6`, `4 6`).
                let den = parse_u32(fields.get(1), 4, &mut chart.warnings, line_no, "MET_DEF.den");
                let num = parse_u32(fields.get(2), 4, &mut chart.warnings, line_no, "MET_DEF.num");
                chart.header.met_def = [num, den];
            }
            "RESOLUTION" => {
                let r = parse_i32(fields.get(1), 384, &mut chart.warnings, line_no, "RESOLUTION");
                chart.header.resolution = if r > 0 { r } else { 384 };
            }
            "CLK_DEF" => {
                let c = parse_i32(fields.get(1), 384, &mut chart.warnings, line_no, "CLK_DEF");
                chart.header.click_def = if c > 0 { c } else { 384 };
            }
            "PROGJUDGE_BPM" => {
                let v = parse_f64(fields.get(1), 240.0, &mut chart.warnings, line_no, "PROGJUDGE_BPM");
                chart.header.progjudge_bpm = if v > 0.0 { v } else { 240.0 };
            }
            "PROGJUDGE_AER" => {
                let v = parse_f64(fields.get(1), 0.999, &mut chart.warnings, line_no, "PROGJUDGE_AER");
                chart.header.progjudge_aer = if v > 0.0 { v } else { 0.999 };
            }
            "TUTORIAL" => {
                let v = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "TUTORIAL");
                chart.header.tutorial = v != 0;
            }

            // ---------------- Timeline Control Directives ----------------
            "BPM" => {
                if fields.len() < 4 {
                    chart.warnings.push(format!("line {}: BPM requires 4 cols, got {}", line_no, fields.len()));
                    continue;
                }
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "BPM.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "BPM.tick");
                let bpm = parse_f64(fields.get(3), 120.0, &mut chart.warnings, line_no, "BPM.bpm");
                if bpm > 0.0 {
                    chart.bpm_events.push(RawBpmEvent { measure, tick, bpm, line_no });
                } else {
                    chart.warnings.push(format!("line {}: non-positive BPM {}", line_no, bpm));
                }
            }
            "MET" => {
                // In .c2s: MET <measure> <tick> <beat_type_den> <beats_per_bar_num>
                // Both den and num may be 0 to suppress visual barlines (e.g. `MET 91 0 0 0`).
                if fields.len() < 5 {
                    chart.warnings.push(format!("line {}: MET requires 5 cols, got {}", line_no, fields.len()));
                    continue;
                }
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "MET.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "MET.tick");
                let denominator = parse_u32(fields.get(3), 4, &mut chart.warnings, line_no, "MET.den");
                let numerator = parse_u32(fields.get(4), 4, &mut chart.warnings, line_no, "MET.num");
                chart.met_events.push(RawMetEvent { measure, tick, numerator, denominator, line_no });
            }
            "SFL" | "DCM" | "DCS" => {
                if fields.len() < 5 {
                    chart.warnings.push(format!("line {}: {} requires 5 cols, got {}", line_no, op, fields.len()));
                    continue;
                }
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "SFL.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "SFL.tick");
                let duration_ticks = parse_i64(fields.get(3), 0, &mut chart.warnings, line_no, "SFL.dur").max(0);
                let speed = parse_f64(fields.get(4), 1.0, &mut chart.warnings, line_no, "SFL.speed");
                chart.speed_events.push(RawSpeedEvent {
                    opcode: op.to_string(),
                    measure,
                    tick,
                    duration_ticks,
                    speed,
                    group: None,
                    line_no,
                });
            }
            "SLP" => {
                // SLP <meas> <tick> <dur_ticks> <speed> <group>
                if fields.len() < 5 {
                    chart.warnings.push(format!("line {}: SLP requires >=5 cols, got {}", line_no, fields.len()));
                    continue;
                }
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "SLP.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "SLP.tick");
                let duration_ticks = parse_i64(fields.get(3), 0, &mut chart.warnings, line_no, "SLP.dur").max(0);
                let speed = parse_f64(fields.get(4), 1.0, &mut chart.warnings, line_no, "SLP.speed");
                let group = fields.get(5).and_then(|s| s.parse::<i32>().ok());
                chart.speed_events.push(RawSpeedEvent {
                    opcode: op.to_string(),
                    measure,
                    tick,
                    duration_ticks,
                    speed,
                    group,
                    line_no,
                });
            }
            "STP" => {
                // STP <meas> <tick> <dur_ticks> -> visual scroll stop (speed = 0.0)
                if fields.len() < 4 {
                    chart.warnings.push(format!("line {}: STP requires 4 cols, got {}", line_no, fields.len()));
                    continue;
                }
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "STP.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "STP.tick");
                let duration_ticks = parse_i64(fields.get(3), 0, &mut chart.warnings, line_no, "STP.dur").max(0);
                chart.speed_events.push(RawSpeedEvent {
                    opcode: op.to_string(),
                    measure,
                    tick,
                    duration_ticks,
                    speed: 0.0,
                    group: None,
                    line_no,
                });
            }
            "SLA" => {
                // SLA <meas> <tick> <lane> <width> <dur_ticks> <group>
                if fields.len() < 7 {
                    chart.warnings.push(format!("line {}: SLA requires 7 cols, got {}", line_no, fields.len()));
                    continue;
                }
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "SLA.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "SLA.tick");
                let lane = parse_i32(fields.get(3), 0, &mut chart.warnings, line_no, "SLA.lane");
                let width = parse_i32(fields.get(4), 1, &mut chart.warnings, line_no, "SLA.width");
                let duration_ticks = parse_i64(fields.get(5), 0, &mut chart.warnings, line_no, "SLA.dur").max(0);
                let group = parse_i32(fields.get(6), 0, &mut chart.warnings, line_no, "SLA.group");
                chart.speed_areas.push(RawSpeedArea {
                    measure,
                    tick,
                    lane,
                    width,
                    duration_ticks,
                    group,
                    line_no,
                });
            }
            "CLK" => {
                if fields.len() >= 3 {
                    let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "CLK.measure");
                    let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "CLK.tick");
                    chart.click_events.push(RawClickEvent { measure, tick, line_no });
                }
            }

            // ---------------- Point Ground Notes ----------------
            "TAP" | "CHR" | "XTP" | "XTR" | "FLK" | "MNE" => {
                if fields.len() < 5 {
                    chart.warnings.push(format!("line {}: {} requires >=5 cols, got {}", line_no, op, fields.len()));
                    continue;
                }
                let note_op = match op {
                    "TAP" => RawNoteOp::Tap,
                    "CHR" | "XTP" | "XTR" => RawNoteOp::ExTap,
                    "FLK" => RawNoteOp::Flick,
                    "MNE" => RawNoteOp::Mine,
                    _ => unreachable!(),
                };
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "note.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "note.tick");
                let lane = parse_i32(fields.get(3), 0, &mut chart.warnings, line_no, "note.lane");
                let width = parse_i32(fields.get(4), 1, &mut chart.warnings, line_no, "note.width");
                let modifier = fields.get(5).filter(|s| !s.is_empty()).map(|s| (*s).to_string());
                chart.notes.push(RawNote {
                    op: note_op,
                    raw_opcode: op.to_string(),
                    measure,
                    tick,
                    lane,
                    width,
                    duration_ticks: 0,
                    end_lane: lane,
                    end_width: width,
                    start_height: 0.0,
                    end_height: 0.0,
                    parent_type: None,
                    modifier,
                    air_crush_density: None,
                    line_no,
                });
            }

            // ---------------- Hold Notes ----------------
            "HLD" | "HXD" => {
                if fields.len() < 6 {
                    chart.warnings.push(format!("line {}: {} requires >=6 cols, got {}", line_no, op, fields.len()));
                    continue;
                }
                let note_op = if op == "HXD" { RawNoteOp::ExHold } else { RawNoteOp::Hold };
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "HLD.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "HLD.tick");
                let lane = parse_i32(fields.get(3), 0, &mut chart.warnings, line_no, "HLD.lane");
                let width = parse_i32(fields.get(4), 1, &mut chart.warnings, line_no, "HLD.width");
                let duration_ticks = parse_i64(fields.get(5), 0, &mut chart.warnings, line_no, "HLD.dur").max(0);
                let modifier = fields.get(6).filter(|s| !s.is_empty()).map(|s| (*s).to_string());
                chart.notes.push(RawNote {
                    op: note_op,
                    raw_opcode: op.to_string(),
                    measure,
                    tick,
                    lane,
                    width,
                    duration_ticks,
                    end_lane: lane,
                    end_width: width,
                    start_height: 0.0,
                    end_height: 0.0,
                    parent_type: None,
                    modifier,
                    air_crush_density: None,
                    line_no,
                });
            }

            // ---------------- Slide Notes (Straight / Curve / Ex) ----------------
            "SLD" | "SLC" | "SXD" | "SXC" => {
                // 7 cols:  OP meas tick lane width dur end_lane
                // 8 cols:  OP meas tick lane width dur end_lane end_width
                // 9 cols:  OP meas tick lane width dur end_lane end_width parent_type
                // 10 cols: OP meas tick lane width dur end_lane end_width parent_type effect_dir
                if fields.len() < 7 {
                    chart.warnings.push(format!("line {}: {} requires >=7 cols, got {}", line_no, op, fields.len()));
                    continue;
                }
                let note_op = match op {
                    "SLD" => RawNoteOp::SlideStraight,
                    "SLC" => RawNoteOp::SlideCurve,
                    "SXD" => RawNoteOp::ExSlideStraight,
                    "SXC" => RawNoteOp::ExSlideCurve,
                    _ => unreachable!(),
                };
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "SLD.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "SLD.tick");
                let lane = parse_i32(fields.get(3), 0, &mut chart.warnings, line_no, "SLD.lane");
                let width = parse_i32(fields.get(4), 1, &mut chart.warnings, line_no, "SLD.width");
                let duration_ticks = parse_i64(fields.get(5), 0, &mut chart.warnings, line_no, "SLD.dur").max(0);
                let end_lane = parse_i32(fields.get(6), lane, &mut chart.warnings, line_no, "SLD.end_lane");
                let end_width = if fields.len() >= 8 {
                    parse_i32(fields.get(7), width, &mut chart.warnings, line_no, "SLD.end_width")
                } else {
                    width
                };
                let parent_type = fields.get(8).filter(|s| !s.is_empty()).map(|s| (*s).to_string());
                let modifier = fields.get(9).filter(|s| !s.is_empty()).map(|s| (*s).to_string());
                chart.notes.push(RawNote {
                    op: note_op,
                    raw_opcode: op.to_string(),
                    measure,
                    tick,
                    lane,
                    width,
                    duration_ticks,
                    end_lane,
                    end_width,
                    start_height: 0.0,
                    end_height: 0.0,
                    parent_type,
                    modifier,
                    air_crush_density: None,
                    line_no,
                });
            }

            // ---------------- 6-Direction Air Notes ----------------
            "AIR" | "AUP" | "ADW" | "AUL" | "AUR" | "ADL" | "ADR" => {
                if fields.len() < 5 {
                    chart.warnings.push(format!("line {}: {} requires >=5 cols, got {}", line_no, op, fields.len()));
                    continue;
                }
                let note_op = match op {
                    "AIR" | "AUP" => RawNoteOp::AirUp,
                    "ADW" => RawNoteOp::AirDown,
                    "AUL" => RawNoteOp::AirUpLeft,
                    "AUR" => RawNoteOp::AirUpRight,
                    "ADL" => RawNoteOp::AirDownLeft,
                    "ADR" => RawNoteOp::AirDownRight,
                    _ => unreachable!(),
                };
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "AIR.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "AIR.tick");
                let lane = parse_i32(fields.get(3), 0, &mut chart.warnings, line_no, "AIR.lane");
                let width = parse_i32(fields.get(4), 1, &mut chart.warnings, line_no, "AIR.width");
                let parent_type = fields.get(5).filter(|s| !s.is_empty()).map(|s| (*s).to_string());
                let modifier = fields.get(6).filter(|s| !s.is_empty()).map(|s| (*s).to_string());
                chart.notes.push(RawNote {
                    op: note_op,
                    raw_opcode: op.to_string(),
                    measure,
                    tick,
                    lane,
                    width,
                    duration_ticks: 0,
                    end_lane: lane,
                    end_width: width,
                    start_height: 0.0,
                    end_height: 0.0,
                    parent_type,
                    modifier,
                    air_crush_density: None,
                    line_no,
                });
            }

            // ---------------- Air-Hold (AHD / AHX) ----------------
            "AHD" | "AHX" => {
                // Standard (7~8 cols): AHD <meas> <tick> <lane> <width> <parent_type> <dur_ticks> [color]
                // Legacy (6 cols):     AHD <meas> <tick> <lane> <width> <dur_ticks>
                if fields.len() < 6 {
                    chart.warnings.push(format!("line {}: {} requires >=6 cols, got {}", line_no, op, fields.len()));
                    continue;
                }
                let note_op = if op == "AHX" { RawNoteOp::AirHoldEx } else { RawNoteOp::AirHold };
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "AHD.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "AHD.tick");
                let lane = parse_i32(fields.get(3), 0, &mut chart.warnings, line_no, "AHD.lane");
                let width = parse_i32(fields.get(4), 1, &mut chart.warnings, line_no, "AHD.width");
                let (parent_type, duration_ticks, modifier) = if fields.len() == 6 {
                    let dur = parse_i64(fields.get(5), 0, &mut chart.warnings, line_no, "AHD.dur").max(0);
                    (None, dur, None)
                } else {
                    let parent = fields.get(5).filter(|s| !s.is_empty()).map(|s| (*s).to_string());
                    let dur = parse_i64(fields.get(6), 0, &mut chart.warnings, line_no, "AHD.dur").max(0);
                    let col = fields.get(7).filter(|s| !s.is_empty()).map(|s| (*s).to_string());
                    (parent, dur, col)
                };
                chart.notes.push(RawNote {
                    op: note_op,
                    raw_opcode: op.to_string(),
                    measure,
                    tick,
                    lane,
                    width,
                    duration_ticks,
                    end_lane: lane,
                    end_width: width,
                    start_height: 5.0,
                    end_height: 5.0,
                    parent_type,
                    modifier,
                    air_crush_density: None,
                    line_no,
                });
            }

            // ---------------- Air-Slide (ASC / ASD) ----------------
            "ASC" | "ASD" => {
                // ASC/ASD <meas> <tick> <lane> <width> <parent_type> <start_h> <dur> <end_lane> <end_width> <end_h> [color]
                if fields.len() < 11 {
                    chart.warnings.push(format!("line {}: {} requires >=11 cols, got {}", line_no, op, fields.len()));
                    continue;
                }
                let note_op = if op == "ASC" { RawNoteOp::AirSlideCurve } else { RawNoteOp::AirSlideStraight };
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "AS.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "AS.tick");
                let lane = parse_i32(fields.get(3), 0, &mut chart.warnings, line_no, "AS.lane");
                let width = parse_i32(fields.get(4), 1, &mut chart.warnings, line_no, "AS.width");
                let parent_type = fields.get(5).filter(|s| !s.is_empty()).map(|s| (*s).to_string());
                let start_height = parse_f64(fields.get(6), 5.0, &mut chart.warnings, line_no, "AS.start_h");
                let duration_ticks = parse_i64(fields.get(7), 0, &mut chart.warnings, line_no, "AS.dur").max(0);
                let end_lane = parse_i32(fields.get(8), lane, &mut chart.warnings, line_no, "AS.end_lane");
                let end_width = parse_i32(fields.get(9), width, &mut chart.warnings, line_no, "AS.end_width");
                let end_height = parse_f64(fields.get(10), start_height, &mut chart.warnings, line_no, "AS.end_h");
                let modifier = fields.get(11).filter(|s| !s.is_empty()).map(|s| (*s).to_string());
                chart.notes.push(RawNote {
                    op: note_op,
                    raw_opcode: op.to_string(),
                    measure,
                    tick,
                    lane,
                    width,
                    duration_ticks,
                    end_lane,
                    end_width,
                    start_height,
                    end_height,
                    parent_type,
                    modifier,
                    air_crush_density: None,
                    line_no,
                });
            }

            // ---------------- Air-Crush (ALD / ACR) ----------------
            "ALD" | "ACR" => {
                // ALD <meas> <tick> <lane> <width> <density> <start_h> <dur> <end_lane> <end_width> <end_h> [color] [flag]
                if fields.len() < 11 {
                    chart.warnings.push(format!("line {}: {} requires >=11 cols, got {}", line_no, op, fields.len()));
                    continue;
                }
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "ALD.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "ALD.tick");
                let lane = parse_i32(fields.get(3), 0, &mut chart.warnings, line_no, "ALD.lane");
                let width = parse_i32(fields.get(4), 1, &mut chart.warnings, line_no, "ALD.width");
                let density = parse_i64(fields.get(5), 0, &mut chart.warnings, line_no, "ALD.density").max(0);
                let start_height = parse_f64(fields.get(6), 1.0, &mut chart.warnings, line_no, "ALD.start_h");
                let duration_ticks = parse_i64(fields.get(7), 0, &mut chart.warnings, line_no, "ALD.dur").max(0);
                let end_lane = parse_i32(fields.get(8), lane, &mut chart.warnings, line_no, "ALD.end_lane");
                let end_width = parse_i32(fields.get(9), width, &mut chart.warnings, line_no, "ALD.end_width");
                let end_height = parse_f64(fields.get(10), start_height, &mut chart.warnings, line_no, "ALD.end_h");
                let modifier = fields.get(11).filter(|s| !s.is_empty()).map(|s| (*s).to_string());
                chart.notes.push(RawNote {
                    op: RawNoteOp::AirCrush,
                    raw_opcode: op.to_string(),
                    measure,
                    tick,
                    lane,
                    width,
                    duration_ticks,
                    end_lane,
                    end_width,
                    start_height,
                    end_height,
                    parent_type: None,
                    modifier,
                    air_crush_density: Some(density),
                    line_no,
                });
            }

            // ---------------- Explicit Air-Action (AAC / AACT) ----------------
            "AAC" | "AACT" => {
                if fields.len() < 5 {
                    chart.warnings.push(format!("line {}: {} requires >=5 cols, got {}", line_no, op, fields.len()));
                    continue;
                }
                let measure = parse_i32(fields.get(1), 0, &mut chart.warnings, line_no, "AAC.measure");
                let tick = parse_i32(fields.get(2), 0, &mut chart.warnings, line_no, "AAC.tick");
                let lane = parse_i32(fields.get(3), 0, &mut chart.warnings, line_no, "AAC.lane");
                let width = parse_i32(fields.get(4), 1, &mut chart.warnings, line_no, "AAC.width");
                let height = fields.get(5).and_then(|s| s.parse::<f64>().ok()).unwrap_or(5.0);
                chart.notes.push(RawNote {
                    op: RawNoteOp::AirAction,
                    raw_opcode: op.to_string(),
                    measure,
                    tick,
                    lane,
                    width,
                    duration_ticks: 0,
                    end_lane: lane,
                    end_width: width,
                    start_height: height,
                    end_height: height,
                    parent_type: None,
                    modifier: None,
                    air_crush_density: None,
                    line_no,
                });
            }

            // ---------------- Unknown Opcode (tolerant, no panic) ----------------
            _ => {
                chart.warnings.push(format!("line {}: unknown opcode '{}'", line_no, op));
            }
        }
    }

    chart
}
