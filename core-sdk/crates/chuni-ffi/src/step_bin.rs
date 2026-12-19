//! Optional incremental binary FFI step fast-path (`chuni_session_step_bin` /
//! `chuni_session_take_overflow_json`) eliminating per-substep JSON serialization
//! and heap allocation while maintaining 100% bit-exact parity with `chuni_session_step`.
//!
//! ABI v1 layout is explicitly padded with zero compiler-inserted hidden padding:
//! - `ChuniBinJudgeEvent`: size = 32 bytes, align = 8 bytes
//! - `ChuniStepBinBuffer`: size = 1680 bytes, align = 8 bytes

use chuni_session::SessionScoreSnapshot;
use chuni_types::{JudgeEvent, JudgeGrade, NoteKind, SessionStepOutput};
use std::ptr;

pub const CHUNI_BIN_ABI_VERSION: u32 = 1;
pub const CHUNI_BIN_MAX_EVENTS: usize = 32;
pub const CHUNI_BIN_MAX_COMPLETED: usize = 64;
pub const CHUNI_BIN_MAX_LIT_SUSTAIN: usize = 32;
pub const CHUNI_BIN_MAX_ACTIVE: usize = 32;

// `ChuniStepBinBuffer::flags` bitmasks
pub const CHUNI_STEP_FLAG_CLEARED: u32 = 1 << 0;
pub const CHUNI_STEP_FLAG_FULL_COMBO: u32 = 1 << 1;
pub const CHUNI_STEP_FLAG_ALL_JUSTICE: u32 = 1 << 2;
pub const CHUNI_STEP_FLAG_ALL_JUSTICE_CRITICAL: u32 = 1 << 3;
pub const CHUNI_STEP_FLAG_FINISHED: u32 = 1 << 4;
pub const CHUNI_STEP_FLAG_OVERFLOW: u32 = 1 << 5;

// `ChuniStepBinBuffer::overflow_flag` bitmasks
pub const CHUNI_BIN_OVERFLOW_EVENTS: u32 = 1 << 0;
pub const CHUNI_BIN_OVERFLOW_COMPLETED: u32 = 1 << 1;
pub const CHUNI_BIN_OVERFLOW_LIT_SUSTAIN: u32 = 1 << 2;
pub const CHUNI_BIN_OVERFLOW_ACTIVE: u32 = 1 << 3;

// `ChuniBinJudgeEvent::event_flags` bitmasks
pub const CHUNI_EV_FLAG_IS_HEAVEN: u8 = 1 << 0;
pub const CHUNI_EV_FLAG_IS_FAST: u8 = 1 << 1;
pub const CHUNI_EV_FLAG_IS_LATE: u8 = 1 << 2;
pub const CHUNI_EV_FLAG_IS_AIR: u8 = 1 << 3;

// `ChuniBinJudgeEvent::grade` encodings
pub const CHUNI_GRADE_MISS: u8 = 0;
pub const CHUNI_GRADE_ATTACK: u8 = 1;
pub const CHUNI_GRADE_JUSTICE: u8 = 2;
pub const CHUNI_GRADE_JUSTICE_CRITICAL: u8 = 3;

/// Compact C-ABI judge event record (32 bytes, 8-byte aligned, zero hidden padding).
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct ChuniBinJudgeEvent {
    pub delta_ms: f64,      // offset 0
    pub note_id: u32,       // offset 8
    pub lane: i32,          // offset 12
    pub width: i32,         // offset 16
    pub tick_seq: u32,      // offset 20
    pub note_kind: u8,      // offset 24
    pub grade: u8,          // offset 25
    pub score_category: u8, // offset 26
    pub sfx_stage: u8,      // offset 27
    pub event_flags: u8,    // offset 28
    pub pad0: u8,           // offset 29
    pub pad1: u8,           // offset 30
    pub pad2: u8,           // offset 31
}

/// Compact C-ABI step snapshot buffer (1680 bytes, 8-byte aligned, zero hidden padding).
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct ChuniStepBinBuffer {
    pub now_ms: f64,                                             // offset 0
    pub gauge_value: f64,                                        // offset 8
    pub gauge_ratio: f64,                                        // offset 16
    pub abi_version: u32,                                        // offset 24
    pub flags: u32,                                              // offset 28
    pub overflow_flag: u32,                                      // offset 32
    pub score: u32,                                              // offset 36
    pub max_possible_score: u32,                                 // offset 40
    pub combo: u32,                                              // offset 44
    pub max_combo: u32,                                          // offset 48
    pub jc: u32,                                                 // offset 52
    pub jhv: u32,                                                // offset 56
    pub j: u32,                                                  // offset 60
    pub a: u32,                                                  // offset 64
    pub m: u32,                                                  // offset 68
    pub heaven_combo: u32,                                       // offset 72
    pub max_heaven_combo: u32,                                   // offset 76
    pub fast_count: u32,                                         // offset 80
    pub late_count: u32,                                         // offset 84
    pub total_notes: u32,                                        // offset 88
    pub judged_count: u32,                                       // offset 92
    pub cat0_judge_detail: [u32; 7],                             // offset 96..124
    pub event_count: u32,                                        // offset 124
    pub completed_delta_count: u32,                              // offset 128
    pub lit_sustain_count: u32,                                  // offset 132
    pub active_count: u32,                                       // offset 136
    pub total_events_emitted: u32,                               // offset 140
    pub events: [ChuniBinJudgeEvent; CHUNI_BIN_MAX_EVENTS],      // offset 144..1168
    pub completed_delta_ids: [u32; CHUNI_BIN_MAX_COMPLETED],     // offset 1168..1424
    pub lit_sustain_ids: [u32; CHUNI_BIN_MAX_LIT_SUSTAIN],       // offset 1424..1552
    pub active_ids: [u32; CHUNI_BIN_MAX_ACTIVE],                 // offset 1552..1680
}

impl Default for ChuniStepBinBuffer {
    fn default() -> Self {
        Self {
            now_ms: 0.0,
            gauge_value: 0.0,
            gauge_ratio: 0.0,
            abi_version: CHUNI_BIN_ABI_VERSION,
            flags: 0,
            overflow_flag: 0,
            score: 0,
            max_possible_score: 0,
            combo: 0,
            max_combo: 0,
            jc: 0,
            jhv: 0,
            j: 0,
            a: 0,
            m: 0,
            heaven_combo: 0,
            max_heaven_combo: 0,
            fast_count: 0,
            late_count: 0,
            total_notes: 0,
            judged_count: 0,
            cat0_judge_detail: [0; 7],
            event_count: 0,
            completed_delta_count: 0,
            lit_sustain_count: 0,
            active_count: 0,
            total_events_emitted: 0,
            events: [ChuniBinJudgeEvent::default(); CHUNI_BIN_MAX_EVENTS],
            completed_delta_ids: [0; CHUNI_BIN_MAX_COMPLETED],
            lit_sustain_ids: [0; CHUNI_BIN_MAX_LIT_SUSTAIN],
            active_ids: [0; CHUNI_BIN_MAX_ACTIVE],
        }
    }
}

#[inline]
pub fn encode_note_kind(kind: NoteKind) -> (u8, bool) {
    match kind {
        NoteKind::Tap => (0, false),
        NoteKind::ExTap => (1, false),
        NoteKind::Flick => (2, false),
        NoteKind::Mine => (3, false),
        NoteKind::Hold => (4, false),
        NoteKind::Slide => (5, false),
        NoteKind::AirUp => (6, true),
        NoteKind::AirDown => (7, true),
        NoteKind::AirUpLeft => (8, true),
        NoteKind::AirUpRight => (9, true),
        NoteKind::AirDownLeft => (10, true),
        NoteKind::AirDownRight => (11, true),
        NoteKind::AirHold => (12, true),
        NoteKind::AirAction => (13, true),
        NoteKind::AirCrush => (14, true),
    }
}

#[inline]
pub fn encode_judge_grade(grade: JudgeGrade) -> u8 {
    match grade {
        JudgeGrade::Miss => CHUNI_GRADE_MISS,
        JudgeGrade::Attack => CHUNI_GRADE_ATTACK,
        JudgeGrade::Justice => CHUNI_GRADE_JUSTICE,
        JudgeGrade::JusticeCritical => CHUNI_GRADE_JUSTICE_CRITICAL,
    }
}

#[inline]
pub fn encode_judge_event(ev: &JudgeEvent) -> ChuniBinJudgeEvent {
    let (note_kind, is_air) = encode_note_kind(ev.kind);
    let mut event_flags: u8 = 0;
    if ev.is_heaven {
        event_flags |= CHUNI_EV_FLAG_IS_HEAVEN;
    }
    if ev.is_fast {
        event_flags |= CHUNI_EV_FLAG_IS_FAST;
    }
    if ev.is_late {
        event_flags |= CHUNI_EV_FLAG_IS_LATE;
    }
    if is_air {
        event_flags |= CHUNI_EV_FLAG_IS_AIR;
    }
    ChuniBinJudgeEvent {
        delta_ms: ev.delta_ms,
        note_id: ev.note_id,
        lane: ev.lane,
        width: ev.width,
        tick_seq: ev.tick_seq,
        note_kind,
        grade: encode_judge_grade(ev.grade),
        score_category: ev.score_category,
        sfx_stage: ev.sfx_stage,
        event_flags,
        pad0: 0,
        pad1: 0,
        pad2: 0,
    }
}

/// Zero-initializes and writes `output` + `snap` into the caller-owned `out_buf`.
/// Returns `overflow_flag` (`0` when all arrays fit losslessly, non-zero bitmask otherwise).
///
/// # Safety
/// `out_buf` must be a valid, non-null, properly aligned writable pointer to `ChuniStepBinBuffer`.
pub unsafe fn write_step_bin_buffer(
    output: &SessionStepOutput,
    snap: &SessionScoreSnapshot,
    out_buf: *mut ChuniStepBinBuffer,
) -> u32 {
    // Zero entire 1680-byte buffer first (~30ns) so uninitialized malloc buffers are UB-free
    // and unused tail slots never retain stale IDs from previous substeps.
    ptr::write_bytes(out_buf, 0, 1);
    let buf = &mut *out_buf;

    let mut overflow_flag: u32 = 0;
    if output.events.len() > CHUNI_BIN_MAX_EVENTS {
        overflow_flag |= CHUNI_BIN_OVERFLOW_EVENTS;
    }
    if output.completed_note_ids.len() > CHUNI_BIN_MAX_COMPLETED {
        overflow_flag |= CHUNI_BIN_OVERFLOW_COMPLETED;
    }
    if output.lit_sustain_note_ids.len() > CHUNI_BIN_MAX_LIT_SUSTAIN {
        overflow_flag |= CHUNI_BIN_OVERFLOW_LIT_SUSTAIN;
    }
    if output.lit_sustain_note_ids.len() > CHUNI_BIN_MAX_ACTIVE {
        overflow_flag |= CHUNI_BIN_OVERFLOW_ACTIVE;
    }

    let mut flags: u32 = 0;
    if output.is_cleared {
        flags |= CHUNI_STEP_FLAG_CLEARED;
    }
    if snap.is_full_combo {
        flags |= CHUNI_STEP_FLAG_FULL_COMBO;
    }
    if snap.is_all_justice {
        flags |= CHUNI_STEP_FLAG_ALL_JUSTICE;
    }
    if snap.is_all_justice_critical {
        flags |= CHUNI_STEP_FLAG_ALL_JUSTICE_CRITICAL;
    }
    if output.is_finished {
        flags |= CHUNI_STEP_FLAG_FINISHED;
    }
    if overflow_flag != 0 {
        flags |= CHUNI_STEP_FLAG_OVERFLOW;
    }

    buf.now_ms = output.now_ms;
    buf.gauge_value = output.gauge_value;
    buf.gauge_ratio = (output.gauge_value / 100.0).clamp(0.0, 1.0);
    buf.abi_version = CHUNI_BIN_ABI_VERSION;
    buf.flags = flags;
    buf.overflow_flag = overflow_flag;
    buf.score = output.score;
    buf.max_possible_score = snap.max_possible_score;
    buf.combo = output.combo;
    buf.max_combo = output.max_combo;
    buf.jc = snap.justice_critical;
    buf.jhv = snap.justice_heaven;
    buf.j = snap.justice;
    buf.a = snap.attack;
    buf.m = snap.miss;
    buf.heaven_combo = output.heaven_combo;
    buf.max_heaven_combo = snap.max_heaven_combo;
    buf.fast_count = snap.fast_count;
    buf.late_count = snap.late_count;
    buf.total_notes = snap.total_notes;
    buf.judged_count = snap.judged_count;
    buf.cat0_judge_detail = snap.cat0_judge_detail;

    let ev_n = output.events.len().min(CHUNI_BIN_MAX_EVENTS);
    buf.event_count = ev_n as u32;
    buf.total_events_emitted = output.events.len().min(u32::MAX as usize) as u32;
    for (dst, src) in buf.events[..ev_n].iter_mut().zip(&output.events[..ev_n]) {
        *dst = encode_judge_event(src);
    }

    let comp_n = output.completed_note_ids.len().min(CHUNI_BIN_MAX_COMPLETED);
    buf.completed_delta_count = comp_n as u32;
    buf.completed_delta_ids[..comp_n].copy_from_slice(&output.completed_note_ids[..comp_n]);

    let lit_n = output.lit_sustain_note_ids.len().min(CHUNI_BIN_MAX_LIT_SUSTAIN);
    buf.lit_sustain_count = lit_n as u32;
    buf.lit_sustain_ids[..lit_n].copy_from_slice(&output.lit_sustain_note_ids[..lit_n]);

    let act_n = output.lit_sustain_note_ids.len().min(CHUNI_BIN_MAX_ACTIVE);
    buf.active_count = act_n as u32;
    buf.active_ids[..act_n].copy_from_slice(&output.lit_sustain_note_ids[..act_n]);

    overflow_flag
}
