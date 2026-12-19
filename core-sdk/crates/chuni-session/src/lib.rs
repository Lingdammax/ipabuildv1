//! Real-time 16-track touch & 6-zone air judgement state machine,
//! `JudgeTiming.ini` parser, and CHUNITHM Rating calculator.
//! Owned by neon-session.

pub mod ini;
pub mod rating;
pub mod session;

pub(crate) mod air_engine;
pub(crate) mod keep_slide;
pub(crate) mod score_calc;
pub(crate) mod tap_flick_mine;

pub use chuni_types::*;
pub use ini::{
    frames_to_ms, parse_judge_timing_ini, parse_judge_timing_ini_detailed, JudgeTimingManager,
    ParsedJudgeTimingIni, FRAME_MS,
};
pub use rating::{
    calc_best30_new20_rating, calc_rank, calc_score, calc_single_rating, trunc2,
    RATING_FLOOR_EPSILON, RATING_SCORE_ANCHORS,
};
pub use score_calc::SessionScoreSnapshot;
pub use session::{interpolate_path, lane_mask32, JudgeSession};

/// Milliseconds to 60Hz float frames (`0x018a22f8 = 0.06`).
#[allow(dead_code)]
pub(crate) const MS_TO_FRAME_60: f64 = 0.06;
/// 60Hz float frames to milliseconds (`16.666667 ms`).
#[allow(dead_code)]
pub(crate) const FRAME_60_TO_MS: f64 = 1000.0 / 60.0;

/// Authentic `chusanApp.exe` 5-tier judgement enum (`NotesJudgeResultTableRecord.bin`).
#[allow(dead_code)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub(crate) enum JudgeTier {
    Miss = 0,
    Attack = 1,
    Justice = 2,
    JusticeCritical = 3,
    JusticeHeaven = 4,
}

#[allow(dead_code)]
impl JudgeTier {
    /// Map authentic 5-tier result onto the frozen 4-variant FFI `JudgeGrade` + `is_heaven` flag.
    #[inline]
    pub(crate) fn to_grade_and_heaven(self) -> (JudgeGrade, bool) {
        match self {
            Self::Miss => (JudgeGrade::Miss, false),
            Self::Attack => (JudgeGrade::Attack, false),
            Self::Justice => (JudgeGrade::Justice, false),
            Self::JusticeCritical => (JudgeGrade::JusticeCritical, false),
            Self::JusticeHeaven => (JudgeGrade::JusticeCritical, true),
        }
    }
}

/// Authentic `chusanApp.exe` FAST/LATE direction (`0=NONE, 1=FAST, 2=LATE`).
#[allow(dead_code)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
#[repr(u8)]
pub(crate) enum FastLateDir {
    #[default]
    None = 0,
    Fast = 1,
    Late = 2,
}

/// Authentic `chusanApp.exe` `ScoreCategory` (`0x00dad6a0` + `0x01200130`):
/// - `0`: `Tap`, `ExTap`, `Mine`, `HoldHead`, `SlideHead`, `HeavenHoldHead` *(result FAST/LATE & 7-bar)*
/// - `1`: `Hold` / `HeavenHold` body & end ticks
/// - `2`: `Slide` body / joint / end ticks
/// - `3`: All `Air*` (`AirNote`, `AirHold`, `AirSlide`, `AirAction`, `AirLadder`)
/// - `4`: `Flick`
#[allow(dead_code)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
#[repr(u8)]
pub(crate) enum ScoreCategory {
    #[default]
    Tap = 0,
    Hold = 1,
    Slide = 2,
    Air = 3,
    Flick = 4,
}

/// Raw judgement emission returned by `tap_flick_mine`, `keep_slide`, and `air_engine` to `session.rs`
/// for unified commit into `ScoreCalc`.
#[allow(dead_code)]
#[derive(Debug, Clone, Copy)]
pub(crate) struct RawJudgeOutcome {
    pub note_id: u32,
    pub kind: NoteKind,
    pub tier: JudgeTier,
    pub fl_dir: FastLateDir,
    pub delta_ms: f64,
    pub lane: i32,
    pub width: i32,
    pub score_category: ScoreCategory,
    /// `0`=normal commit, `1`=Flick Stage 1 Tap SE only (`counts_for_score=false`), `2`=Flick Stage 2 Slash commit.
    pub sfx_stage: u8,
    pub tick_seq: u32,
    /// `true` for normal scored judge units; `false` for non-scoring SFX stage events (`sfx_stage == 1`).
    pub counts_for_score: bool,
}

/// Frozen per-substep input context shared across `session.rs`, `tap_flick_mine.rs`,
/// `keep_slide.rs`, and `air_engine.rs`.
///
/// Cell bit layout matches ChuniPort FFI ABI: `bit = 2 * lane + row` (`lane ∈ 0..16`, `row 0` = upper, `row 1` = lower).
#[allow(dead_code)]
#[derive(Debug, Clone, Copy, Default)]
pub(crate) struct SubstepInputCtx {
    /// `true` for 120Hz cadence (`step_frame = 0.5`), `false` for 60Hz (`step_frame = 1.0`).
    pub is_120hz: bool,
    /// Nominal frame delta in 60Hz frames (`0.5` at 120Hz, `1.0` at 60Hz).
    pub step_frame: f64,
    /// Current 60Hz musical frame (`raw_music_frame + [OFFSET].MUSIC - timing_a_frame`).
    pub cur_frame: f64,
    /// Previous substep 60Hz musical frame.
    pub prev_frame: f64,
    /// Timing B offset in 60Hz frames (`judge_timing_offset_ms * 0.06`).
    pub timing_b_frame: f64,
    /// Current 32-cell touch bitmap (`bit = 2 * lane + row`).
    pub cell_on32: u32,
    /// Current 32-cell rising edge bitmap (`cell_on32 & !prev_cell_on32`).
    pub cell_trig32: u32,
    /// Current 16-lane OR-folded touch bitmap (`lane l` = bit `l`).
    pub lane_on16: u16,
    /// Current 16-lane OR-folded rising edge bitmap (never consumed).
    pub lane_trig16: u16,
    /// Previous substep's 32-cell sustain-claimed bitmap (`InputManager` `frame+0x38` `hist=1`).
    pub keep_claimed_prev32: u32,
    /// Current substep's 32-cell sustain-claimed bitmap accumulated by ground sustains.
    pub keep_claimed_next32: u32,
    /// Raw 6-bit infrared air bitmap (`bit 0..5` bottom-to-top).
    pub raw_air_mask6: u8,
    /// Synthetic/mobile air motion hint (`+1` up, `-1` down, `0` still).
    pub air_motion: i8,
    /// Computed 8-slot `InputManager` air triggers (`[0..6]` motion `sumAbs>=25`, `[7]` `75<=h<=205`).
    pub air_trig: [bool; 8],
    /// Mapped IR hand height in `[65, 215]`.
    pub air_hand_height: i32,
    /// Built-in AutoPlay enabled flag.
    pub auto_play: bool,
    /// Optional legacy mobile tolerance in half-units (`0` = strict arcade exact lane).
    pub lane_tolerance_half_units: i32,
}

#[allow(dead_code)]
impl SubstepInputCtx {
    #[inline]
    pub(crate) fn is_cell_on(&self, lane: usize, row: usize) -> bool {
        lane < 16 && row < 2 && (self.cell_on32 & (1u32 << (lane * 2 + row))) != 0
    }

    #[inline]
    pub(crate) fn is_cell_trig(&self, lane: usize, row: usize) -> bool {
        lane < 16 && row < 2 && (self.cell_trig32 & (1u32 << (lane * 2 + row))) != 0
    }

    #[inline]
    pub(crate) fn is_lane_on(&self, lane: usize) -> bool {
        lane < 16 && (self.lane_on16 & (1u16 << lane)) != 0
    }

    #[inline]
    pub(crate) fn is_lane_trig(&self, lane: usize) -> bool {
        lane < 16 && (self.lane_trig16 & (1u16 << lane)) != 0
    }

    #[inline]
    pub(crate) fn was_keep_claimed(&self, lane: usize, row: usize) -> bool {
        lane < 16 && row < 2 && (self.keep_claimed_prev32 & (1u32 << (lane * 2 + row))) != 0
    }

    #[inline]
    pub(crate) fn mark_keep_claimed(&mut self, lane: usize, row: usize) {
        if lane < 16 && row < 2 {
            self.keep_claimed_next32 |= 1u32 << (lane * 2 + row);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    fn make_note(
        id: u32,
        kind: NoteKind,
        time_ms: f64,
        end_time_ms: f64,
        lane: i32,
        width: i32,
        judge_ticks_ms: Vec<f64>,
        path: Vec<PathControlPoint>,
    ) -> NoteEvent {
        NoteEvent {
            id,
            kind,
            measure: 0,
            tick: 0,
            abs_tick: 0,
            time_ms,
            end_abs_tick: 0,
            end_time_ms,
            lane,
            width,
            height: 0.0,
            raw_opcode: String::new(),
            judge_ticks_ms,
            path,
            parent_id: None,
            hi_speed_group: 0,
            scroll_speed: 1.0,
            ..NoteEvent::default()
        }
    }

    fn make_chart(constant: f64, duration_ms: f64, notes: Vec<NoteEvent>) -> CompiledChart {
        CompiledChart {
            meta: ChartMeta {
                music_id: 1001,
                diff_idx: 3,
                constant,
                duration_ms,
                total_judge_count: notes.len() as u32,
                ..ChartMeta::default()
            },
            notes,
            ..CompiledChart::default()
        }
    }

    #[test]
    fn parse_real_judge_timing_ini_and_gv5() {
        let ini_path = Path::new("E:/Game/mate/bin/JudgeTiming.ini");
        assert!(ini_path.exists(), "real JudgeTiming.ini must exist");
        let raw = std::fs::read_to_string(ini_path).expect("read JudgeTiming.ini");

        let detailed = parse_judge_timing_ini_detailed(&raw).expect("parse detailed");
        // GV-5: Verify duplicate [MINE] sections merged cleanly.
        assert_eq!(detailed.get("MINE", "IN"), Some(-2.1));
        assert_eq!(detailed.get("MINE", "OUT"), Some(1.0));
        assert_eq!(detailed.get("MINE", "NG"), Some(2.1));
        assert_eq!(detailed.get("MINE", "CUT"), Some(0.0));
        let (in_ms, out_ms, ng_ms) = detailed.mine_bounds_ms().expect("mine bounds");
        assert!((in_ms - (-35.0)).abs() < 1e-6);
        assert!((out_ms - (1000.0 / 60.0)).abs() < 1e-6);
        assert!((ng_ms - 35.0).abs() < 1e-6);
        assert_eq!(detailed.get("OFFSET", "ANSWER"), Some(-1.0));
        assert_eq!(detailed.get("OFFSET", "AUTOPLAY"), Some(-0.5));

        let cfg = parse_judge_timing_ini(&raw).expect("parse JudgeConfig");
        // P0-2: Authentic default profile across all difficulties is [TAP.EASY] (±33.33 / ±66.67 / ±100.0ms).
        assert!((cfg.tap.justice_critical - 2.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.tap.justice - 4.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.tap.attack - 6.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.tap.miss - 6.0 * FRAME_MS).abs() < 1e-6);
        // [EXT.EASY]: JCR=6f (100.0ms)
        assert!((cfg.ex_tap.justice_critical - 6.0 * FRAME_MS).abs() < 1e-6);
        // [FLICK.SLASH]: JCR=5f (83.333ms), JUS/MIS=10f (166.667ms)
        assert!((cfg.flick.justice_critical - 5.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.flick.justice - 10.0 * FRAME_MS).abs() < 1e-6);
        // GV-5: [KEEP] JCR=50.0, JUS=100.0, ATK=150.0 (both hold & slide)
        assert!((cfg.hold.justice_critical - 50.0).abs() < 1e-6);
        assert!((cfg.hold.justice - 100.0).abs() < 1e-6);
        assert!((cfg.hold.attack - 150.0).abs() < 1e-6);
        assert!((cfg.slide.justice_critical - 50.0).abs() < 1e-6);
        assert!((cfg.slide.attack - 150.0).abs() < 1e-6);
        // [AIRHOLD]: JCR=200.0, JUS=400.0, ATK=600.0
        assert!((cfg.air_hold.justice_critical - 200.0).abs() < 1e-6);
        assert!((cfg.air_hold.justice - 400.0).abs() < 1e-6);
        assert!((cfg.air_hold.attack - 600.0).abs() < 1e-6);
        // [AIR.LADDER]: ±16f (266.667ms)
        assert!((cfg.air_crush.justice_critical - 16.0 * FRAME_MS).abs() < 1e-6);
        // [MINE]: IN = -2.1f (35.0ms early), OUT = +1.0f (16.667ms late)
        assert!((cfg.mine.attack - 35.0).abs() < 1e-6);
        assert!((cfg.mine.miss - FRAME_MS).abs() < 1e-6);
        // [AIR.ACTION]: JCR=6f (100ms), JUS=11f (183.333ms), ATK=16f (266.667ms)
        assert!((cfg.air_action.justice_critical - 100.0).abs() < 1e-6);
        assert!((cfg.air_action.attack - 16.0 * FRAME_MS).abs() < 1e-6);

        // Authentic chusanApp.exe difficulty split:
        // BASIC(0)/ADV(1)/Custom -> [TAP.EASY]/[EXT.EASY] (±6F);
        // EXP(2)/MAS(3)/ULT(4)/WE(5) -> [TAP.HARD]/[EXT.HARD] (±5F).
        let basic_cfg = detailed.to_judge_config_for_difficulty(0);
        assert!((basic_cfg.tap.attack - 6.0 * FRAME_MS).abs() < 1e-6);
        assert!((basic_cfg.ex_tap.justice_critical - 6.0 * FRAME_MS).abs() < 1e-6);
        let adv_cfg = detailed.to_judge_config_for_difficulty(1);
        assert!((adv_cfg.tap.attack - 6.0 * FRAME_MS).abs() < 1e-6);
        for hard_diff in [2, 3, 4, 5] {
            let d_cfg = detailed.to_judge_config_for_difficulty(hard_diff);
            assert!(
                (d_cfg.tap.attack - 5.0 * FRAME_MS).abs() < 1e-6,
                "diff {} must use TAP.HARD (±5F)",
                hard_diff
            );
            assert!(
                (d_cfg.ex_tap.justice_critical - 5.0 * FRAME_MS).abs() < 1e-6,
                "diff {} must use EXT.HARD (±5F)",
                hard_diff
            );
        }
        let custom_cfg = detailed.to_judge_config_for_difficulty_and_custom(3, true);
        assert!((custom_cfg.tap.attack - 6.0 * FRAME_MS).abs() < 1e-6);
        assert!((custom_cfg.ex_tap.justice_critical - 6.0 * FRAME_MS).abs() < 1e-6);

        // Explicit Hard timing profile check ([TAP.HARD] ±83.333ms)
        let hard_cfg = detailed.to_judge_config_with_hard_profile(true);
        assert!((hard_cfg.tap.attack - 5.0 * FRAME_MS).abs() < 1e-6);
        assert!((hard_cfg.ex_tap.justice_critical - 5.0 * FRAME_MS).abs() < 1e-6);

        // P0-1 / GV-5: 16-lane × 2-vertical-row `lane_mask32` golden vectors (`0b11 << (2 * lane)`)
        assert_eq!(lane_mask32(4.0, 4.0, 0), 0x0000_FF00);
        assert_eq!(lane_mask32(4.0, 4.0, 1), 0x0003_FFC0);
        assert_eq!(lane_mask32(0.0, 2.0, 2), 0x0000_003F);
        assert_eq!(lane_mask32(14.0, 2.0, 1), 0xFC00_0000);
    }

    #[test]
    fn parse_invalid_ini_returns_error() {
        assert!(parse_judge_timing_ini("").is_err());
        assert!(parse_judge_timing_ini("NOT_A_SECTION = 1.0").is_err());
        assert!(parse_judge_timing_ini("[TAP]\nFAST_JCR = abc").is_err());
    }

    #[test]
    fn all_justice_critical_1010000_simulation() {
        let notes = vec![
            make_note(1, NoteKind::Tap, 1000.0, 1000.0, 0, 4, vec![], vec![]),
            make_note(2, NoteKind::ExTap, 1500.0, 1500.0, 4, 4, vec![], vec![]),
            make_note(3, NoteKind::Flick, 2000.0, 2000.0, 8, 4, vec![], vec![]),
            make_note(4, NoteKind::Mine, 2500.0, 2500.0, 12, 4, vec![], vec![]),
            make_note(5, NoteKind::AirUp, 3000.0, 3000.0, 0, 16, vec![], vec![]),
        ];
        let chart = make_chart(14.5, 3200.0, notes);
        let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();

        // Hit Tap at 1000ms
        let o1 = sess.step(1000.0, lane_mask32(0.0, 4.0, 0), 0, 0);
        assert_eq!(o1.events.len(), 1);
        assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(!o1.events[0].is_fast && !o1.events[0].is_late);

        // Release
        sess.step(1200.0, 0, 0, 0);

        // Hit ExTap 50ms late -> still JusticeCritical with ZERO FAST/LATE (P0-5)!
        let o2 = sess.step(1550.0, lane_mask32(4.0, 4.0, 0), 0, 0);
        assert_eq!(o2.events.len(), 1);
        assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(!o2.events[0].is_fast && !o2.events[0].is_late);

        // Release
        sess.step(1700.0, 0, 0, 0);

        // Hit Flick at 2000ms via authentic 2-stage flow:
        // Stage 1 press emits non-scoring Tap SE (`sfx_stage == 1`, combo unchanged),
        // Stage 2 cross-frame centroid displacement >= 1.0 lane commits JHV (`sfx_stage == 2`).
        let o3_touch = sess.step(1995.0, 1u32 << (8 * 2), 0, 0);
        assert_eq!(o3_touch.events.len(), 1);
        assert_eq!(o3_touch.events[0].note_id, 3);
        assert_eq!(o3_touch.events[0].sfx_stage, 1, "Stage 1 must emit non-scoring Tap SE pre-play");
        assert_eq!(o3_touch.combo, 2, "Stage 1 must not score or increment combo");
        let o3 = sess.step(2005.0, 1u32 << (9 * 2), 0, 0);
        assert_eq!(o3.events.len(), 1);
        assert_eq!(o3.events[0].sfx_stage, 2);
        assert_eq!(o3.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(o3.events[0].is_heaven);

        // Release and avoid Mine at 2500ms -> settles JHV immediately at t=0 during catch-up
        let o4 = sess.step(2600.0, 0, 0, 0);
        assert_eq!(o4.events.len(), 1);
        assert_eq!(o4.events[0].note_id, 4);
        assert_eq!(o4.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(o4.events[0].is_heaven);

        // Wave AirUp at 3000ms
        let o5 = sess.step(3000.0, 0, 0b00_0111, 1);
        assert_eq!(o5.events.len(), 1);
        assert_eq!(o5.events[0].note_id, 5);
        assert_eq!(o5.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(o5.events[0].is_heaven);

        // Finish chart at 3200ms
        let o6 = sess.step(3200.0, 0, 0, 0);
        assert!(o6.is_finished);
        assert_eq!(o6.score, 1_010_000);
        assert_eq!(o6.combo, 5);
        assert_eq!(o6.heaven_combo, 5);

        let res = sess.result();
        assert_eq!(res.score, 1_010_000);
        assert_eq!(res.justice_critical, 5);
        assert_eq!(res.justice_heaven, 5);
        assert_eq!(res.heaven_combo, 5);
        assert_eq!(res.justice, 0);
        assert_eq!(res.attack, 0);
        assert_eq!(res.miss, 0);
        assert!(res.is_full_combo);
        assert!(res.is_all_justice);
        assert!(res.is_all_justice_critical);
        assert!(res.is_cleared);
        assert_eq!(res.rank, "SSS+");
        assert!((res.single_rating - 16.65).abs() < 1e-9);
    }

    #[test]
    fn fast_late_boundaries_and_timeout_miss() {
        let notes = vec![
            make_note(1, NoteKind::Tap, 1000.0, 1000.0, 0, 4, vec![], vec![]),
            make_note(2, NoteKind::Tap, 2000.0, 2000.0, 4, 4, vec![], vec![]),
            make_note(3, NoteKind::Tap, 3000.0, 3000.0, 8, 4, vec![], vec![]),
            make_note(4, NoteKind::Tap, 4000.0, 4000.0, 12, 4, vec![], vec![]),
        ];
        let chart = make_chart(13.0, 4500.0, notes);
        let cfg = JudgeConfig::default(); // JCR=33.333, JUS=66.667, ATK=100.0, MIS=133.333
        let mut sess = JudgeSession::new(chart, cfg).unwrap();

        // Note 1: 50ms FAST -> Justice, is_fast=true
        let o1 = sess.step(950.0, lane_mask32(0.0, 4.0, 0), 0, 0);
        assert_eq!(o1.events[0].grade, JudgeGrade::Justice);
        assert!((o1.events[0].delta_ms - (-50.0)).abs() < 1e-6);
        assert!(o1.events[0].is_fast);
        assert!(!o1.events[0].is_late);

        sess.step(1100.0, 0, 0, 0);

        // Note 2: 80ms LATE -> Attack, is_late=true
        let o2 = sess.step(2080.0, lane_mask32(4.0, 4.0, 0), 0, 0);
        assert_eq!(o2.events[0].grade, JudgeGrade::Attack);
        assert!((o2.events[0].delta_ms - 80.0).abs() < 1e-6);
        assert!(!o2.events[0].is_fast);
        assert!(o2.events[0].is_late);
        assert_eq!(o2.combo, 2); // Attack preserves combo in CHUNITHM!

        sess.step(2200.0, 0, 0, 0);

        // Note 3: 110ms FAST -> Protection 1 ignores inputs in (-miss, -attack), zero FAST MISS!
        let o3 = sess.step(2890.0, lane_mask32(8.0, 4.0, 0), 0, 0);
        assert!(o3.events.is_empty());
        assert_eq!(o3.combo, 2);

        // Note 3 times out past 3133.333ms -> Miss
        let o3_timeout = sess.step(3200.0, 0, 0, 0);
        assert_eq!(o3_timeout.events.len(), 1);
        assert_eq!(o3_timeout.events[0].note_id, 3);
        assert_eq!(o3_timeout.events[0].grade, JudgeGrade::Miss);
        assert_eq!(o3_timeout.combo, 0);

        // Note 4: untouched -> auto-miss past 4133.333ms
        let o4 = sess.step(4200.0, 0, 0, 0);
        assert_eq!(o4.events.len(), 1);
        assert_eq!(o4.events[0].note_id, 4);
        assert_eq!(o4.events[0].grade, JudgeGrade::Miss);

        let res = sess.result();
        assert_eq!(res.justice, 1);
        assert_eq!(res.attack, 1);
        assert_eq!(res.miss, 2);
        assert_eq!(res.fast_count, 1);
        assert_eq!(res.late_count, 1);
        assert!(!res.is_full_combo);
        assert!(!res.is_all_justice);
    }

    #[test]
    fn hold_slide_path_interpolation_and_air_hold_action_crush() {
        let slide_path = vec![
            PathControlPoint {
                abs_tick: 0,
                time_ms: 1000.0,
                lane: 0.0,
                width: 4.0,
                is_curve: false,
                height: 0.0,
                hi_speed_group: 0,
                scroll_speed: 1.0,
            },
            PathControlPoint {
                abs_tick: 384,
                time_ms: 2000.0,
                lane: 12.0,
                width: 4.0,
                is_curve: false,
                height: 0.0,
                hi_speed_group: 0,
                scroll_speed: 1.0,
            },
        ];

        // Also include a visual-only decorative `ALD` (density = 0 -> empty judge_ticks_ms)
        let mut visual_ald = make_note(15, NoteKind::AirCrush, 4300.0, 5000.0, 8, 2, vec![], vec![]);
        visual_ald.raw_opcode = "ALD".to_string();

        // ExHold (`HXD`) promotes late head hit to JCR
        let mut ex_hold = make_note(
            11,
            NoteKind::Hold,
            2500.0,
            3000.0,
            2,
            4,
            vec![2500.0, 2750.0, 3000.0],
            vec![],
        );
        ex_hold.raw_opcode = "HXD".to_string();

        let notes = vec![
            make_note(
                10,
                NoteKind::Slide,
                1000.0,
                2000.0,
                0,
                4,
                vec![1000.0, 1500.0, 2000.0],
                slide_path,
            ),
            ex_hold,
            make_note(
                12,
                NoteKind::AirHold,
                3500.0,
                4000.0,
                0,
                16,
                vec![3750.0], // P1-8: interior [AIRHOLD] tick only; tail is AirAction at 4000ms
                vec![],
            ),
            make_note(13, NoteKind::AirAction, 4000.0, 4000.0, 0, 16, vec![], vec![]),
            make_note(14, NoteKind::AirCrush, 4300.0, 4300.0, 0, 16, vec![4300.0], vec![]),
            visual_ald,
        ];

        let chart = make_chart(14.0, 5000.0, notes);
        let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();
        // Slide: 3; ExHold: 3; AirHold(1 initial AirUp head + 1 interior tick): 2;
        // AirAction(tail): 1; AirCrush(1 tick): 1; visual ALD(0): 0 => 10 authentic units!
        assert_eq!(sess.total_notes(), 10);

        // Slide head at lane 0..4, t=1000; smoothly trace moving linear path to lane 12..16 at t=2000
        let mut slide_events = Vec::new();
        for step_idx in 0..=60 {
            let t = 1000.0 + (step_idx as f64) * (1000.0 / 60.0);
            let frac = ((t - 1000.0) / 1000.0).clamp(0.0, 1.0);
            let lane = (12.0 * frac).round();
            let out = sess.step(t, lane_mask32(lane, 4.0, 0), 0, 0);
            slide_events.extend(out.events);
        }
        assert_eq!(slide_events.len(), 3);
        assert_eq!(slide_events[0].lane, 0);
        assert_eq!(slide_events[1].lane, 6);
        assert_eq!(slide_events[2].lane, 12);
        assert!(slide_events.iter().all(|e| e.grade == JudgeGrade::JusticeCritical && e.is_heaven));

        sess.step(2200.0, 0, 0, 0);

        // ExHold head hit 50ms late -> promoted to JHV with zero FAST/LATE!
        let hold_mask = lane_mask32(2.0, 4.0, 0);
        let h1 = sess.step(2550.0, hold_mask, 0, 0);
        assert_eq!(h1.events.len(), 1);
        assert_eq!(h1.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(h1.events[0].is_heaven);
        assert!(!h1.events[0].is_fast && !h1.events[0].is_late);
        assert_eq!(sess.step(2750.0, hold_mask, 0, 0).events.len(), 1);
        assert_eq!(sess.step(3000.0, hold_mask, 0, 0).events.len(), 1);

        sess.step(3200.0, 0, 0, 0);

        // Wave hand up at AirHold start 3500ms -> commits initial AirUp head (JHV) and arms AirHold!
        let a0 = sess.step(3500.0, 0, 0b00_0011, 1);
        assert_eq!(a0.events.len(), 1);
        assert_eq!(a0.events[0].note_id, 12);
        assert_eq!(a0.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(a0.events[0].is_heaven);

        // Interior AirHold tick at 3750ms while hand held steadily in [75, 205] (air tick due at 3750 - 8.333ms)
        let a1 = sess.step(3750.0, 0, 0b00_0011, 0);
        assert_eq!(a1.events.len(), 1);
        assert_eq!(a1.events[0].note_id, 12);
        assert_eq!(a1.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(a1.events[0].is_heaven);

        // AirAction tail at 4000ms with wave motion
        let a2 = sess.step(4000.0, 0, 0b00_0110, -1);
        assert_eq!(a2.events.len(), 1);
        assert_eq!(a2.events[0].note_id, 13);
        assert_eq!(a2.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(a2.events[0].is_heaven);

        // AirCrush (`ALD`) at 4300ms requires waving motion (`mode 6`, `sumAbs >= 25`)
        let a4 = sess.step(4300.0, 0, 0b00_0001, 1);
        assert_eq!(a4.events.len(), 1);
        assert_eq!(a4.events[0].note_id, 14);
        assert_eq!(a4.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(a4.events[0].is_heaven);

        let res = sess.result();
        assert_eq!(res.score, 1_010_000);
        assert_eq!(res.justice_critical, 10);
        assert_eq!(res.justice_heaven, 10);
        assert_eq!(res.fast_count, 0);
        assert_eq!(res.late_count, 0);
        assert!(res.is_all_justice);
        assert!(res.is_all_justice_critical);
    }

    #[test]
    fn spatial_tolerance_and_mine_hit_behavior() {
        let notes = vec![
            make_note(1, NoteKind::Tap, 1000.0, 1000.0, 4, 2, vec![], vec![]),
            make_note(2, NoteKind::Mine, 2000.0, 2000.0, 4, 2, vec![], vec![]),
        ];
        let chart = make_chart(12.0, 2200.0, notes);
        // Authentic `chusanApp.exe` `JudgeTapChecker` strictly enforces `tol = 0` exact lane
        // even if a legacy config supplies `lane_tolerance_half_units = 1`.
        let cfg = JudgeConfig {
            lane_tolerance_half_units: 1,
            ..JudgeConfig::default()
        };
        let mut sess = JudgeSession::new(chart, cfg).unwrap();

        // Neighbor lane 3 (`bit 7`) MUST NOT hit Tap on lane 4..6 (`tol = 0`).
        assert!(sess.step(1000.0, 1u32 << 7, 0, 0).events.is_empty());
        // Exact lane 4 (`bit 8`) hits Tap for JHV!
        let o1 = sess.step(1008.0, 1u32 << 8, 0, 0);
        assert_eq!(o1.events.len(), 1);
        assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(o1.events[0].is_heaven);

        sess.step(1200.0, 0, 0, 0);

        // Mine at lane 4..6: neighbor lane 3 never accumulates; continuous exact-lane contact
        // across `[IN=-2.1F (-35ms), 0ms]` (`>= 2.1F = 35ms`) explodes as MISS strictly at `t_now >= 0`!
        assert!(sess.step(1960.0, 1u32 << 7, 0, 0).events.is_empty());
        // Hold exact lane 4 (`bit 8`) from 1965ms (-35ms) through 1995ms (-5ms) -> still < 0, no early settle!
        assert!(sess.step(1965.0, 1u32 << 8, 0, 0).events.is_empty());
        assert!(sess.step(1995.0, 1u32 << 8, 0, 0).events.is_empty());
        // Cross t_now >= 0 with >= 2.1F accumulated -> immediate MISS!
        let o3 = sess.step(2005.0, 1u32 << 8, 0, 0);
        assert_eq!(o3.events.len(), 1);
        assert_eq!(o3.events[0].note_id, 2);
        assert_eq!(o3.events[0].grade, JudgeGrade::Miss);
    }

    #[test]
    fn gv6_exact_1010000_integer_score_vectors() {
        // GV-6 direct pure helper checks
        assert_eq!(calc_score(1519, 0, 0, 1519), 1_010_000);
        assert_eq!(calc_rank(calc_score(1519, 0, 0, 1519)), "SSS+");

        assert_eq!(calc_score(1500, 15, 3, 1519), 1_008_229);
        assert_eq!(calc_rank(calc_score(1500, 15, 3, 1519)), "SSS");

        assert_eq!(calc_score(332, 1, 0, 333), 1_009_969);
        assert_eq!(calc_rank(calc_score(332, 1, 0, 333)), "SSS+");

        assert_eq!(calc_score(3950, 40, 10, 4001), 1_008_372);
        assert_eq!(calc_rank(calc_score(3950, 40, 10, 4001)), "SSS");

        // GV-6 live JudgeSession playback for N=333 (332 JCR + 1 JUS -> 1,009,969)
        let notes: Vec<NoteEvent> = (0..333)
            .map(|i| {
                let t = 1000.0 + i as f64 * 200.0;
                make_note(i + 1, NoteKind::Tap, t, t, 0, 4, vec![], vec![])
            })
            .collect();
        let chart = make_chart(14.90, 1000.0 + 333.0 * 200.0, notes);
        let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();
        let mask = lane_mask32(0.0, 4.0, 0);
        for i in 0..333 {
            let t = 1000.0 + i as f64 * 200.0;
            let hit_t = if i == 332 { t + 45.0 } else { t }; // Last note = Justice (+45ms)
            sess.step(hit_t, mask, 0, 0);
            sess.step(hit_t + 50.0, 0, 0, 0);
        }
        let res = sess.result();
        assert_eq!(res.justice_critical, 332);
        assert_eq!(res.justice, 1);
        assert_eq!(res.score, 1_009_969);
        assert_eq!(res.rank, "SSS+");
        assert!(res.is_all_justice);
        assert!(res.is_full_combo);
    }

    #[test]
    fn gv7_and_gv8_rating_trunc2_golden_vectors() {
        // GV-7: C = 14.90 (<level>14</level><levelDecimal>90</levelDecimal>), official 11-anchor DB
        assert_eq!(calc_single_rating(14.90, 1_009_000), 17.05);
        assert_eq!(calc_single_rating(14.90, 1_010_000), 17.05);
        assert_eq!(calc_single_rating(14.90, 1_008_999), 17.05); // C + 2.1501 slope + FLT_EPSILON -> 17.05
        assert_eq!(calc_single_rating(14.90, 1_008_998), 17.04);
        assert_eq!(calc_single_rating(14.90, 1_008_229), 16.97); // floor(16.9729486), NOT 16.98
        assert_eq!(calc_single_rating(14.90, 1_006_250), 16.65);
        assert_eq!(calc_single_rating(14.90, 1_003_450), 16.24); // floor(16.245), NOT 16.25
        assert_eq!(calc_single_rating(14.90, 990_000), 15.50);   // C + 0.6
        assert_eq!(calc_single_rating(14.90, 987_500), 15.40);
        assert_eq!(calc_single_rating(14.90, 950_000), 13.23);   // 900k..975k single line (NO 925k kink!)
        assert_eq!(calc_single_rating(14.90, 912_500), 10.73);   // 9.90 + 5.0/6 = 10.7333 -> 10.73
        assert_eq!(calc_single_rating(14.90, 850_000), 7.42);    // floor(7.425), NOT 7.43
        assert_eq!(calc_single_rating(14.90, 499_999), 0.00);
        assert_eq!(calc_single_rating(3.00, 900_000), 0.00);
        assert_eq!(calc_single_rating(3.00, 937_500), 1.50);     // C < 5 clamped at 0 on 900k anchor

        // Additional C = 14.50 breakpoint verification (official 11 anchors)
        assert_eq!(calc_single_rating(14.50, 1_009_000), 16.65);
        assert_eq!(calc_single_rating(14.50, 1_007_500), 16.50);
        assert_eq!(calc_single_rating(14.50, 1_005_000), 16.00);
        assert_eq!(calc_single_rating(14.50, 1_000_000), 15.50);
        assert_eq!(calc_single_rating(14.50, 990_000), 15.10);
        assert_eq!(calc_single_rating(14.50, 975_000), 14.50);
        assert_eq!(calc_single_rating(14.50, 925_000), 11.16);   // 9.50 + 5/3 = 11.1666 -> 11.16 (NO 925k kink!)
        assert_eq!(calc_single_rating(14.50, 900_000), 9.50);
        assert_eq!(calc_single_rating(14.50, 800_000), 4.75);
        assert_eq!(calc_single_rating(14.50, 500_000), 0.00);

        // GV-8: Best30 + New20 Full 50 Slots
        let mut best_full = vec![16.85; 30];
        best_full.push(10.00); // 31st entry ignored
        let mut new_full = vec![17.05; 20];
        new_full.push(5.00); // 21st entry ignored
        assert_eq!(calc_best30_new20_rating(&best_full, &new_full), 16.93);

        // GV-8: Partial Slots & Floor Boundary (254.95 / 50 = 5.099 -> 5.09, NOT 5.10)
        let best_partial = vec![16.97; 10];
        let new_partial = vec![17.05; 5];
        assert_eq!(calc_best30_new20_rating(&best_partial, &new_partial), 5.09);

        // Ranks
        assert_eq!(calc_rank(1_010_000), "SSS+");
        assert_eq!(calc_rank(1_009_000), "SSS+");
        assert_eq!(calc_rank(1_007_500), "SSS");
        assert_eq!(calc_rank(1_005_000), "SS+");
        assert_eq!(calc_rank(1_000_000), "SS");
        assert_eq!(calc_rank(990_000), "S+");
        assert_eq!(calc_rank(975_000), "S");
        assert_eq!(calc_rank(950_000), "AAA");
        assert_eq!(calc_rank(925_000), "AA");
        assert_eq!(calc_rank(900_000), "A");
        assert_eq!(calc_rank(800_000), "BBB");
        assert_eq!(calc_rank(700_000), "BB");
        assert_eq!(calc_rank(600_000), "B");
        assert_eq!(calc_rank(500_000), "C");
        assert_eq!(calc_rank(499_999), "D");
    }

    #[test]
    fn hard_gauge_mode_drains_and_fails() {
        let notes: Vec<NoteEvent> = (0..12)
            .map(|i| {
                make_note(
                    i + 1,
                    NoteKind::Tap,
                    1000.0 + i as f64 * 200.0,
                    1000.0 + i as f64 * 200.0,
                    0,
                    4,
                    vec![],
                    vec![],
                )
            })
            .collect();
        let chart = make_chart(14.0, 4000.0, notes);
        let cfg = JudgeConfig {
            skill_gauge_mode: "hard".to_string(),
            ..JudgeConfig::default()
        };
        let mut sess = JudgeSession::new(chart, cfg).unwrap();
        let out = sess.step(5000.0, 0, 0, 0);
        assert!(out.is_finished);
        assert_eq!(out.gauge_value, 0.0);
        assert!(!out.is_cleared);
    }

    #[test]
    fn protection1_no_early_fast_miss_on_tap_and_hold() {
        let notes = vec![
            make_note(1, NoteKind::Tap, 1000.0, 1000.0, 4, 2, vec![], vec![]),
            make_note(
                2,
                NoteKind::Hold,
                2000.0,
                2500.0,
                8,
                2,
                vec![2000.0, 2250.0, 2500.0],
                vec![],
            ),
        ];
        let chart = make_chart(13.0, 2700.0, notes);
        let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();

        // Tap at -115ms (inside (-133.33, -100.0)) -> completely ignored!
        let o1 = sess.step(885.0, lane_mask32(4.0, 1.0, 0), 0, 0);
        assert!(o1.events.is_empty());
        // Release, then tap at 0ms -> JusticeCritical!
        sess.step(920.0, 0, 0, 0);
        let o2 = sess.step(1000.0, lane_mask32(4.0, 1.0, 0), 0, 0);
        assert_eq!(o2.events.len(), 1);
        assert_eq!(o2.events[0].note_id, 1);
        assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);

        sess.step(1100.0, 0, 0, 0);

        // Hold head tapped at -115ms -> completely ignored!
        let o3 = sess.step(1885.0, lane_mask32(8.0, 1.0, 0), 0, 0);
        assert!(o3.events.is_empty());
        sess.step(1920.0, 0, 0, 0);
        let o4 = sess.step(2000.0, lane_mask32(8.0, 1.0, 0), 0, 0);
        assert_eq!(o4.events.len(), 1);
        assert_eq!(o4.events[0].note_id, 2);
        assert_eq!(o4.events[0].grade, JudgeGrade::JusticeCritical);
    }

    #[test]
    fn authentic_cut_minimalize_overlap_and_empty_lane_scrub_fast_attack() {
        // 1. Empty-lane lateral scrub from lane 4 -> lane 5 at -85ms MUST trigger FAST ATTACK!
        //    (Authentic `chusanApp.exe` has ZERO Layer 2A `prev_adj_lane_mask16` shield!)
        {
            let notes = vec![make_note(
                1,
                NoteKind::Tap,
                1000.0,
                1000.0,
                5,
                1,
                vec![],
                vec![],
            )];
            let chart = make_chart(13.0, 1500.0, notes);
            let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();

            sess.step(850.0, 1u32 << (4 * 2), 0, 0);
            let o1 = sess.step(915.0, (1u32 << (4 * 2)) | (1u32 << (5 * 2)), 0, 0);
            assert_eq!(o1.events.len(), 1, "empty-lane scrub at -85ms must hit note");
            assert_eq!(o1.events[0].grade, JudgeGrade::Attack);
            assert!(o1.events[0].is_fast && !o1.events[0].is_late);
        }

        // 2. Non-overlapping staircase (`lane 2..4` -> `lane 4..6`, dt=100ms < 200ms) has NO exact
        //    lane intersection -> NO CUT clipping -> scrubbing N2 at -85ms triggers FAST ATTACK!
        {
            let notes = vec![
                make_note(1, NoteKind::Tap, 500.0, 500.0, 2, 2, vec![], vec![]),
                make_note(2, NoteKind::Tap, 600.0, 600.0, 4, 2, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(14.0, 1000.0, notes), JudgeConfig::default()).unwrap();
            assert_eq!(sess.step(500.0, 1u32 << (3 * 2), 0, 0).events[0].grade, JudgeGrade::JusticeCritical);
            let o2 = sess.step(515.0, (1u32 << (3 * 2)) | (1u32 << (4 * 2)), 0, 0);
            assert_eq!(o2.events.len(), 1);
            assert_eq!(o2.events[0].note_id, 2);
            assert_eq!(o2.events[0].grade, JudgeGrade::Attack);
            assert!(o2.events[0].is_fast);
        }

        // 3. Authentic `0x011f0cd0` `CUT=1` exact-overlap midpoint clipping (N1=500ms, N2=625ms, same lane 5):
        //    dt=125ms < 200ms -> halfDt=62.5ms -> clampFast=-62.5ms -> bounce at 540ms (-85ms) is IGNORED,
        //    then clean tap at 625ms -> JC!
        {
            let notes = vec![
                make_note(1, NoteKind::Tap, 500.0, 500.0, 5, 1, vec![], vec![]),
                make_note(2, NoteKind::Tap, 625.0, 625.0, 5, 1, vec![], vec![]),
            ];
            let chart = make_chart(14.0, 1000.0, notes);
            let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();

            let o1 = sess.step(500.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(o1.events.len(), 1);
            assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);
            sess.step(520.0, 0, 0, 0);
            let o2 = sess.step(540.0, 1u32 << (5 * 2), 0, 0);
            assert!(o2.events.is_empty(), "CUT=1 halfDt=-62.5ms must suppress -85ms FAST ATTACK");
            sess.step(560.0, 0, 0, 0);
            let o3 = sess.step(625.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(o3.events.len(), 1);
            assert_eq!(o3.events[0].note_id, 2);
            assert_eq!(o3.events[0].grade, JudgeGrade::JusticeCritical);
        }

        // 4. `MINIMALIZE=1` full-width propagation + `FAST_FIX=-33.333ms` JCR floor preservation:
        //    N1 (`lane 2..5` @ 500ms) partially overlaps N2 (`lane 4..8` @ 550ms) on lane 4 (`dt=50ms`, `halfDt=25ms`).
        //    - Non-overlapping lane 7 of N2 ALSO gets clipped to `FAST_FIX=-33.333ms` (NOT -25ms!).
        //    - Tapping lane 7 at -40ms (`510ms`) is ignored; tapping at -30ms (`520ms`) awards JCR!
        {
            let notes = vec![
                make_note(1, NoteKind::Tap, 500.0, 500.0, 2, 3, vec![], vec![]),
                make_note(2, NoteKind::Tap, 550.0, 550.0, 4, 4, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(14.0, 1000.0, notes), JudgeConfig::default()).unwrap();
            assert_eq!(sess.step(500.0, 1u32 << (2 * 2), 0, 0).events[0].note_id, 1);
            sess.step(505.0, 0, 0, 0);
            // -40ms on non-overlapping lane 7 -> suppressed by MINIMALIZE=1 (-33.333ms)!
            assert!(sess.step(510.0, 1u32 << (7 * 2), 0, 0).events.is_empty());
            sess.step(515.0, 0, 0, 0);
            // -30ms on lane 7 -> inside FAST_FIX=-33.333ms JCR floor -> JusticeCritical!
            let o = sess.step(520.0, 1u32 << (7 * 2), 0, 0);
            assert_eq!(o.events.len(), 1);
            assert_eq!(o.events[0].note_id, 2);
            assert_eq!(o.events[0].grade, JudgeGrade::JusticeCritical);
        }

        // 5. `ExTap` (`MINIMALIZE=0`) clips overlapping lane (`lane 4`) to `-50ms` but preserves full
        //    `-100ms` JCR on non-overlapping lane (`lane 7`)!
        {
            let notes = vec![
                make_note(1, NoteKind::Tap, 500.0, 500.0, 4, 2, vec![], vec![]),
                make_note(2, NoteKind::ExTap, 600.0, 600.0, 4, 4, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(14.0, 1000.0, notes), JudgeConfig::default()).unwrap();
            assert_eq!(sess.step(500.0, 1u32 << (4 * 2), 0, 0).events[0].note_id, 1);
            sess.step(510.0, 0, 0, 0);
            // Overlapping lane 4 at -80ms (`520ms`, < -50ms) -> clipped!
            assert!(sess.step(520.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            sess.step(525.0, 0, 0, 0);
            // Non-overlapping lane 7 at -70ms (`530ms`) -> MINIMALIZE=0 preserves full -100ms -> JCR!
            let o = sess.step(530.0, 1u32 << (7 * 2), 0, 0);
            assert_eq!(o.events.len(), 1);
            assert_eq!(o.events[0].note_id, 2);
            assert_eq!(o.events[0].grade, JudgeGrade::JusticeCritical);
        }

        // 6. Simultaneous chord (`t1 == t2`) MUST NOT clip each other even at -85ms!
        {
            let notes = vec![
                make_note(1, NoteKind::Tap, 1000.0, 1000.0, 4, 1, vec![], vec![]),
                make_note(2, NoteKind::Tap, 1000.0, 1000.0, 5, 1, vec![], vec![]),
            ];
            let chart = make_chart(14.0, 1500.0, notes);
            let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();

            let o = sess.step(915.0, (1u32 << (4 * 2)) | (1u32 << (5 * 2)), 0, 0);
            assert_eq!(o.events.len(), 2, "simultaneous chord must remain 100% responsive");
        }
    }

    #[test]
    fn protection3_exact_lane_priority_over_neighbor_tolerance() {
        let notes = vec![
            make_note(1, NoteKind::Tap, 960.0, 960.0, 4, 1, vec![], vec![]),
            make_note(2, NoteKind::Tap, 1000.0, 1000.0, 5, 1, vec![], vec![]),
        ];
        let chart = make_chart(14.0, 1500.0, notes);
        let cfg = JudgeConfig {
            lane_tolerance_half_units: 1,
            ..JudgeConfig::default()
        };
        let mut sess = JudgeSession::new(chart, cfg).unwrap();

        // Tap exact Lane 5 (bit 10, which also falls inside Lane 4's tol=1 mask 7..11!) at t=1000ms.
        // Pass 1 MUST award Note 2 (exact Lane 5, JC) instead of Note 1 (Lane 4, +40ms) stealing it!
        let o = sess.step(1000.0, 1u32 << (5 * 2), 0, 0);
        assert_eq!(o.events.len(), 1);
        assert_eq!(o.events[0].note_id, 2);
        assert_eq!(o.events[0].grade, JudgeGrade::JusticeCritical);
    }

    #[test]
    fn protection4_tight_mine_window_and_post_hold_release_immunity() {
        // Part A: Authentic [MINE] NG=2.1F (35ms) contact integrator in [IN=-2.1F, OUT=+1.0F]
        // with strict `t_now >= 0` settlement gate (P0-03).
        {
            let notes = vec![
                make_note(1, NoteKind::Mine, 1000.0, 1000.0, 4, 2, vec![], vec![]),
                make_note(2, NoteKind::Mine, 2000.0, 2000.0, 4, 2, vec![], vec![]),
                make_note(3, NoteKind::Mine, 3000.0, 3000.0, 4, 2, vec![], vec![]),
            ];
            let chart = make_chart(13.0, 3500.0, notes);
            let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();

            // Mine 1: Touched before -35ms -> no accumulation; sustained contact >= 35ms across [-35ms, 0ms]
            // NEVER settles while t < 0, explodes MISS strictly once t_now >= 0!
            assert!(sess.step(900.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            assert!(sess.step(960.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            assert!(sess.step(975.0, 1u32 << (4 * 2), 0, 0).events.is_empty(), "Mine must not settle before t=0");
            assert!(sess.step(995.0, 1u32 << (4 * 2), 0, 0).events.is_empty(), "Mine must not settle at t=-5ms");
            let o1 = sess.step(1002.0, 1u32 << (4 * 2), 0, 0);
            assert_eq!(o1.events.len(), 1);
            assert_eq!(o1.events[0].note_id, 1);
            assert_eq!(o1.events[0].grade, JudgeGrade::Miss);
            assert!(!o1.events[0].is_fast && !o1.events[0].is_late);

            // Mine 2: Untouched -> settles SAFE (JHV) IMMEDIATELY at t_now = 0 (2000.0 + mine.offset), NOT +16.67ms!
            sess.step(1900.0, 0, 0, 0);
            let o2 = sess.step(2000.5, 0, 0, 0);
            assert_eq!(o2.events.len(), 1);
            assert_eq!(o2.events[0].note_id, 2);
            assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(o2.events[0].is_heaven);
            assert!(!o2.events[0].is_fast && !o2.events[0].is_late);

            // Mine 3: Brief graze (< 35ms = 2.1F, e.g. 15ms inside [-35ms, -20ms] then lifted) -> SAFE (JHV)!
            sess.step(2960.0, 0, 0, 0);
            assert!(sess.step(2965.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            assert!(sess.step(2980.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            assert!(sess.step(2985.0, 0, 0, 0).events.is_empty());
            let o3 = sess.step(3005.0, 0, 0, 0);
            assert_eq!(o3.events.len(), 1);
            assert_eq!(o3.events[0].note_id, 3);
            assert_eq!(o3.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(o3.events[0].is_heaven);
        }

        // Part B: ZERO fabricated 50ms post-Hold immunity (P0-03)!
        // Hold ends at 980ms, Mine is at 1000ms: holding continuously through [965ms..1005ms] (>= 35ms)
        // MUST explode as MISS; releasing promptly at 980ms (15ms < 35ms) naturally survives as JHV.
        {
            let notes = vec![
                make_note(1, NoteKind::Hold, 500.0, 980.0, 4, 2, vec![500.0, 980.0], vec![]),
                make_note(2, NoteKind::Mine, 1000.0, 1000.0, 4, 2, vec![], vec![]),
            ];
            let chart = make_chart(14.0, 1500.0, notes);
            let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();

            sess.step(500.0, 1u32 << (4 * 2), 0, 0);
            sess.step(980.0, 1u32 << (4 * 2), 0, 0);
            // Continuous contact from 965ms through 1005ms (>= 35ms) explodes with NO 50ms immunity!
            let o_boom = sess.step(1005.0, 1u32 << (4 * 2), 0, 0);
            assert!(
                o_boom.events.iter().any(|e| e.note_id == 2 && e.grade == JudgeGrade::Miss),
                "authentic Mine has ZERO 50ms post-Hold immunity and must explode once NG=2.1F is reached"
            );
        }
    }

    #[test]
    fn p0_1_lane_mask32_default_exact_tol0_and_vertical_row_parity() {
        // Authentic arcade default `lane_tolerance_half_units == 0` (`0x00c413b1`):
        // Tap at lane 4..8 MUST NOT accept neighbor lane 3 or lane 8!
        {
            let notes = vec![
                make_note(1, NoteKind::Tap, 1000.0, 1000.0, 4, 4, vec![], vec![]),
            ];
            let cfg = JudgeConfig::default();
            assert_eq!(cfg.lane_tolerance_half_units, 0);
            let mut sess = JudgeSession::new(make_chart(12.0, 1500.0, notes), cfg).unwrap();

            assert!(sess.step(1000.0, 1u32 << (3 * 2), 0, 0).events.is_empty(), "tol=0 must reject left neighbor lane 3");
            assert!(sess.step(1005.0, 1u32 << (8 * 2 + 1), 0, 0).events.is_empty(), "tol=0 must reject right neighbor lane 8");
            let o = sess.step(1010.0, 1u32 << (4 * 2 + 1), 0, 0);
            assert_eq!(o.events.len(), 1);
            assert_eq!(o.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(o.events[0].is_heaven);
        }

        // Legacy `lane_tolerance_half_units = 1` does NOT widen `JudgeTapChecker` (strict `tol = 0`),
        // while pure geometry helper `lane_mask32` still honors explicit `tol_half_units`.
        {
            let notes = vec![
                make_note(1, NoteKind::Tap, 1000.0, 1000.0, 4, 4, vec![], vec![]),
            ];
            let cfg = JudgeConfig {
                lane_tolerance_half_units: 1,
                ..JudgeConfig::default()
            };
            let mut sess = JudgeSession::new(make_chart(12.0, 1500.0, notes), cfg).unwrap();
            assert!(sess.step(1000.0, 1u32 << (3 * 2), 0, 0).events.is_empty());
            assert!(sess.step(1005.0, 1u32 << (8 * 2 + 1), 0, 0).events.is_empty());
            let o = sess.step(1008.0, 1u32 << (7 * 2 + 1), 0, 0);
            assert_eq!(o.events.len(), 1);
            assert_eq!(o.events[0].grade, JudgeGrade::JusticeCritical);
        }

        // Fractional slide lane=4.5, width=2.0 covers lanes 4, 5, 6 on BOTH rows!
        let frac = lane_mask32(4.5, 2.0, 0);
        assert_eq!(frac, (0b11u32 << 8) | (0b11u32 << 10) | (0b11u32 << 12));
    }

    #[test]
    fn p0_2_default_judge_config_and_serde_backward_compat() {
        let cfg = JudgeConfig::default();
        assert!((cfg.tap.justice_critical - 2.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.tap.justice - 4.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.tap.attack - 100.0).abs() < 1e-6);
        assert!((cfg.tap.miss - 100.0).abs() < 1e-6);
        assert!((cfg.ex_tap.justice_critical - 100.0).abs() < 1e-6);
        assert!((cfg.ex_tap.miss - 100.0).abs() < 1e-6);
        assert!((cfg.flick.justice_critical - 5.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.flick.justice - 10.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.hold.justice_critical - 50.0).abs() < 1e-6);
        assert!((cfg.hold.justice - 100.0).abs() < 1e-6);
        assert!((cfg.hold.attack - 150.0).abs() < 1e-6);
        assert!((cfg.air_hold.justice_critical - 200.0).abs() < 1e-6);
        assert!((cfg.air_hold.justice - 400.0).abs() < 1e-6);
        assert!((cfg.air_hold.attack - 600.0).abs() < 1e-6);
        assert!((cfg.air_crush.justice_critical - 16.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.mine.attack - 35.0).abs() < 1e-6);
        assert!((cfg.mine.miss - FRAME_MS).abs() < 1e-6);

        // Legacy JSON omitting `air_hold` and `air_crush` deserializes cleanly with defaults.
        let legacy_json = r#"{
            "tap": {"justice_critical": 33.333, "justice": 66.667, "attack": 100.0, "miss": 100.0},
            "ex_tap": {"justice_critical": 100.0, "justice": 100.0, "attack": 100.0, "miss": 100.0},
            "flick": {"justice_critical": 83.333, "justice": 166.667, "attack": 166.667, "miss": 166.667},
            "hold": {"justice_critical": 50.0, "justice": 100.0, "attack": 150.0, "miss": 150.0},
            "slide": {"justice_critical": 50.0, "justice": 100.0, "attack": 150.0, "miss": 150.0},
            "air": {"justice_critical": 100.0, "justice": 183.333, "attack": 266.667, "miss": 266.667},
            "air_action": {"justice_critical": 100.0, "justice": 183.333, "attack": 266.667, "miss": 266.667},
            "mine": {"justice_critical": 35.0, "justice": 35.0, "attack": 35.0, "miss": 16.667},
            "audio_offset_ms": 0.0,
            "judge_offset_ms": 0.0,
            "lane_tolerance_half_units": 1,
            "skill_gauge_mode": "normal"
        }"#;
        let parsed: JudgeConfig = serde_json::from_str(legacy_json).expect("legacy json");
        assert!((parsed.air_hold.attack - 600.0).abs() < 1e-6);
        assert!((parsed.air_crush.justice_critical - 16.0 * FRAME_MS).abs() < 1e-6);
    }

    #[test]
    fn p0_3_flick_stationary_tap_late_attack_early_slash_and_cut0_chord() {
        // 1. Stationary single-lane tap on Flick -> Stage 1 emits `sfx_stage == 1` only (0 score/combo);
        //    resolves at >= +10F (+166.67ms) to LATE ATTACK (`HUD is_late=true`, `Result late_count=0` Cat 0 only!).
        {
            let notes = vec![make_note(1, NoteKind::Flick, 1000.0, 1000.0, 6, 4, vec![], vec![])];
            let mut sess = JudgeSession::new(make_chart(13.0, 1500.0, notes), JudgeConfig::default()).unwrap();
            let o1 = sess.step(1000.0, 1u32 << (7 * 2), 0, 0);
            assert_eq!(o1.events.len(), 1);
            assert_eq!(o1.events[0].sfx_stage, 1, "Stage 1 must emit non-scoring Tap SE");
            assert_eq!(o1.combo, 0, "stationary 1-lane tap must not score or award JCR");
            let o2 = sess.step(1050.0, 1u32 << (7 * 2), 0, 0);
            assert!(o2.events.is_empty(), "holding same single lane must not award JCR");
            let o3 = sess.step(1100.0, 0, 0, 0);
            assert!(o3.events.is_empty());
            let o4 = sess.step(1180.0, 0, 0, 0);
            assert_eq!(o4.events.len(), 1);
            assert_eq!(o4.events[0].grade, JudgeGrade::Attack);
            assert!(o4.events[0].is_late && !o4.events[0].is_fast);
            assert_eq!(o4.events[0].score_category, 4);
            // P1-01: Result screen F/L strictly Cat 0 (excludes Flick Cat 4)!
            assert_eq!(sess.result().late_count, 0);
            assert_eq!(sess.result().fast_count, 0);
        }

        // 1b. Stationary 2-lane simultaneous press on Flick -> Stage 1 only, resolves at +10F to LATE ATTACK!
        {
            let notes = vec![make_note(1, NoteKind::Flick, 1000.0, 1000.0, 6, 4, vec![], vec![])];
            let mut sess = JudgeSession::new(make_chart(13.0, 1500.0, notes), JudgeConfig::default()).unwrap();
            let two_lanes = lane_mask32(6.0, 2.0, 0);
            let s1 = sess.step(1000.0, two_lanes, 0, 0);
            assert_eq!(s1.events.len(), 1);
            assert_eq!(s1.events[0].sfx_stage, 1);
            assert_eq!(s1.combo, 0);
            assert!(sess.step(1020.0, two_lanes, 0, 0).events.is_empty(), "stationary 2-lane hold has 0 centroid displacement");
            assert!(sess.step(1080.0, 0, 0, 0).events.is_empty());
            let o = sess.step(1180.0, 0, 0, 0);
            assert_eq!(o.events.len(), 1);
            assert_eq!(o.events[0].grade, JudgeGrade::Attack);
            assert!(o.events[0].is_late);
        }

        // 2. Authentic dual-checker `[FLICK.TAP] (±5F)` + `[FLICK.SLASH] (±10F)` LUT `0x01c1ee08`:
        //    - Flick 1: touch outside -5F (-100ms) ignored; accurate tap (0ms, JHV=4) + slow slash (+120ms, JUS=2)
        //      => 4 + 2 = 6 -> LUT[6] = 4 -> JHV (zero FAST/LATE)!
        //    - Flick 2: early tap (-60ms, FAST JUS=2) + slow slash (+120ms, JUS=2) => 2 + 2 = 4 -> LUT[4] = 2 -> FAST JUSTICE!
        //    - Flick 3: untouched past +5F (+83.33ms) -> immediate MISS (NOT +166.67ms)!
        {
            let notes = vec![
                make_note(1, NoteKind::Flick, 1000.0, 1000.0, 4, 4, vec![], vec![]),
                make_note(2, NoteKind::Flick, 2000.0, 2000.0, 4, 4, vec![], vec![]),
                make_note(3, NoteKind::Flick, 3000.0, 3000.0, 4, 4, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(13.0, 3500.0, notes), JudgeConfig::default()).unwrap();

            // Flick 1: -100ms outside [-5F, +5F) -> ignored!
            assert!(sess.step(900.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            sess.step(950.0, 0, 0, 0);
            // Accurate Stage 1 tap at 0ms -> sfx_stage=1
            let f1_s1 = sess.step(1000.0, 1u32 << (4 * 2), 0, 0);
            assert_eq!(f1_s1.events.len(), 1);
            assert_eq!(f1_s1.events[0].sfx_stage, 1);
            // Slow Stage 2 slash at +120ms (+7.2F, slash=JUS=2) -> 4+2=6 -> JHV!
            let f1_s2 = sess.step(1120.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(f1_s2.events.len(), 1);
            assert_eq!(f1_s2.events[0].sfx_stage, 2);
            assert_eq!(f1_s2.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(f1_s2.events[0].is_heaven);
            assert!(!f1_s2.events[0].is_fast && !f1_s2.events[0].is_late);
            sess.step(1200.0, 0, 0, 0);

            // Flick 2: early Stage 1 tap at -60ms (FAST JUS=2), slow slash at +120ms (JUS=2) -> 2+2=4 -> FAST JUSTICE!
            let f2_s1 = sess.step(1940.0, 1u32 << (4 * 2), 0, 0);
            assert_eq!(f2_s1.events[0].sfx_stage, 1);
            let f2_s2 = sess.step(2120.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(f2_s2.events.len(), 1);
            assert_eq!(f2_s2.events[0].sfx_stage, 2);
            assert_eq!(f2_s2.events[0].grade, JudgeGrade::Justice);
            assert!(f2_s2.events[0].is_fast && !f2_s2.events[0].is_late);
            sess.step(2200.0, 0, 0, 0);

            // Flick 3: untouched past +5F (+83.33ms, at +90ms) -> immediate Stage 1 MISS!
            let f3 = sess.step(3090.0, 0, 0, 0);
            assert_eq!(f3.events.len(), 1);
            assert_eq!(f3.events[0].note_id, 3);
            assert_eq!(f3.events[0].grade, JudgeGrade::Miss);
        }

        // 3. Outer-edge escape (`0x00c448db..0x00c44943`): lane 0 -> -0.5 and lane 15 -> 16.5!
        {
            let notes = vec![
                make_note(1, NoteKind::Flick, 1000.0, 1000.0, 0, 1, vec![], vec![]),
                make_note(2, NoteKind::Flick, 2000.0, 2000.0, 15, 1, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(13.0, 2500.0, notes), JudgeConfig::default()).unwrap();
            // Left outer edge: touch lane 0 (cx=0.5) -> Stage 1, slide off left edge (active=0 -> cx=-0.5, disp=1.0) -> JHV!
            let ol_s1 = sess.step(1000.0, 1u32 << 0, 0, 0);
            assert_eq!(ol_s1.events.len(), 1);
            assert_eq!(ol_s1.events[0].sfx_stage, 1);
            let ol = sess.step(1010.0, 0, 0, 0);
            assert_eq!(ol.events.len(), 1);
            assert_eq!(ol.events[0].note_id, 1);
            assert_eq!(ol.events[0].sfx_stage, 2);
            assert_eq!(ol.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(ol.events[0].is_heaven);

            // Right outer edge: touch lane 15 (cx=15.5) -> Stage 1, slide off right edge (active=0 -> cx=16.5, disp=1.0) -> JHV!
            let or_s1 = sess.step(2000.0, 1u32 << (15 * 2), 0, 0);
            assert_eq!(or_s1.events.len(), 1);
            assert_eq!(or_s1.events[0].sfx_stage, 1);
            let or = sess.step(2010.0, 0, 0, 0);
            assert_eq!(or.events.len(), 1);
            assert_eq!(or.events[0].note_id, 2);
            assert_eq!(or.events[0].sfx_stage, 2);
            assert_eq!(or.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(or.events[0].is_heaven);
        }

        // 4. Simultaneous overlapping Tap + Flick chord (read-only `lane_trig16` triggers both cleanly!)
        {
            let notes = vec![
                make_note(1, NoteKind::Flick, 1000.0, 1000.0, 4, 4, vec![], vec![]),
                make_note(2, NoteKind::Tap, 1000.0, 1000.0, 4, 4, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(13.0, 1500.0, notes), JudgeConfig::default()).unwrap();
            // Frame 1: touch lane 4 -> arms Flick Stage 1 (`sfx_stage=1`) AND hits Tap (`JHV`, `sfx_stage=0`)!
            let o1 = sess.step(1000.0, 1u32 << (4 * 2), 0, 0);
            assert_eq!(o1.events.len(), 2);
            assert!(o1.events.iter().any(|e| e.note_id == 1 && e.sfx_stage == 1));
            assert!(o1.events.iter().any(|e| e.note_id == 2 && e.sfx_stage == 0 && e.is_heaven));
            assert_eq!(o1.combo, 1);
            // Frame 2: slide to lane 5 -> completes Flick Stage 2 (`JHV`, `sfx_stage=2`)
            let o2 = sess.step(1010.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(o2.events.len(), 1);
            assert_eq!(o2.events[0].note_id, 1);
            assert_eq!(o2.events[0].sfx_stage, 2);
            assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(o2.events[0].is_heaven);
        }
    }

    #[test]
    fn p0_4_keep_and_airhold_four_tier_grading_and_late_recatch() {
        // Ground Hold [KEEP]: 3F (50ms) JHV / 6F (100ms) JUS / 9F (150ms) ATK / >9F MIS.
        // Ground ticks settle IMMEDIATELY at `tick_ms` (NO `-0.5F` mid shift, NO `+150ms` late rescue!),
        // while tail clock freezes at `duration - 0.5F` (giving 3.5F = 58.33ms tail release tolerance).
        {
            let notes = vec![
                make_note(1, NoteKind::Hold, 1500.0, 2000.0, 0, 4, vec![1500.0, 2000.0], vec![]),
                make_note(2, NoteKind::Hold, 2500.0, 3000.0, 0, 4, vec![2500.0, 3000.0], vec![]),
                make_note(3, NoteKind::Hold, 3500.0, 4000.0, 0, 4, vec![3500.0, 4000.0], vec![]),
                make_note(4, NoteKind::Hold, 4500.0, 5000.0, 0, 4, vec![4500.0, 5000.0], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(13.0, 5500.0, notes), JudgeConfig::default()).unwrap();
            let mask = lane_mask32(0.0, 4.0, 0);

            // Hold 1: release at 1945ms (clamped tail 1991.67 - 1945 = 46.67ms <= 50ms) -> still pending at 1995ms, settles JHV at 2000ms!
            sess.step(1500.0, mask, 0, 0);
            sess.step(1945.0, mask, 0, 0);
            sess.step(1950.0, 0, 0, 0); // release at 1950ms (41.67ms <= 50ms)
            assert!(sess.step(1995.0, 0, 0, 0).events.is_empty(), "ground tick must NOT settle early at -0.5F");
            let o1 = sess.step(2000.0, 0, 0, 0);
            assert_eq!(o1.events.len(), 1);
            assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(o1.events[0].is_heaven);

            // Hold 2: release at 2915ms (2991.67 - 2915 = 76.67ms -> JUS) -> settles IMMEDIATELY at 3000ms!
            sess.step(2500.0, mask, 0, 0);
            sess.step(2915.0, mask, 0, 0);
            sess.step(2920.0, 0, 0, 0);
            let o2 = sess.step(3000.0, 0, 0, 0);
            assert_eq!(o2.events.len(), 1);
            assert_eq!(o2.events[0].grade, JudgeGrade::Justice);

            // Hold 3: release at 3865ms (3991.67 - 3865 = 126.67ms -> ATK) -> settles IMMEDIATELY at 4000ms!
            sess.step(3500.0, mask, 0, 0);
            sess.step(3865.0, mask, 0, 0);
            sess.step(3870.0, 0, 0, 0);
            let o3 = sess.step(4000.0, 0, 0, 0);
            assert_eq!(o3.events.len(), 1);
            assert_eq!(o3.events[0].grade, JudgeGrade::Attack);

            // Hold 4: release at 4800ms (4991.67 - 4800 = 191.67ms -> MIS) -> settles IMMEDIATELY at 5000ms!
            sess.step(4500.0, mask, 0, 0);
            sess.step(4800.0, mask, 0, 0);
            sess.step(4805.0, 0, 0, 0);
            let o4 = sess.step(5000.0, 0, 0, 0);
            assert_eq!(o4.events.len(), 1);
            assert_eq!(o4.events[0].grade, JudgeGrade::Miss);

            // Sustain ticks MUST NEVER increment fast_count or late_count!
            let res = sess.result();
            assert_eq!(res.fast_count, 0);
            assert_eq!(res.late_count, 0);
        }

        // Peak release span (`maxReleaseSpan`) penalty (no re-catch whitewashing, no late rescue)
        // + AirHold double `-0.5F` asymmetry & [AIRHOLD] 200/400/600ms thresholds!
        {
            let notes = vec![
                make_note(1, NoteKind::Hold, 1000.0, 2000.0, 0, 4, vec![1000.0, 1500.0, 2000.0], vec![]),
                make_note(2, NoteKind::AirHold, 3000.0, 5000.0, 0, 16, vec![3500.0, 4500.0], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(13.0, 5500.0, notes), JudgeConfig::default()).unwrap();
            let mask = lane_mask32(0.0, 4.0, 0);

            // Hold 1: hit head at 1000ms; release at 1150ms -> 1270ms (120ms peak gap -> ATK), re-catch at 1275ms and hold through 1500ms!
            sess.step(1000.0, mask, 0, 0);
            sess.step(1150.0, mask, 0, 0);
            sess.step(1155.0, 0, 0, 0); // release here!
            sess.step(1265.0, 0, 0, 0);
            let relit = sess.step(1275.0, mask, 0, 0);
            assert!(relit.lit_sustain_note_ids.contains(&1), "re-catch must visually re-light ribbon immediately");
            // At 1500ms: peak release span 120ms (100..150ms) STILL grades Attack (no whitewashing!), then resets!
            let t1 = sess.step(1500.0, mask, 0, 0);
            assert_eq!(t1.events.len(), 1);
            assert_eq!(t1.events[0].grade, JudgeGrade::Attack);
            // Continuous hold from 1500ms..2000ms after reset -> JHV!
            let t2 = sess.step(2000.0, mask, 0, 0);
            assert_eq!(t2.events.len(), 1);
            assert_eq!(t2.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(t2.events[0].is_heaven);

            // AirHold 2: wave at 3000ms -> hits AirUp head (JHV) and arms AirHold; release at 3220ms
            // (3491.67 - 3220 = 271.67ms, 200 < 271.67 <= 400ms -> JUS) -> settles early at 3492ms (-0.5F air shift)!
            let ah_head = sess.step(3000.0, 0, 0b00_0011, 1);
            assert_eq!(ah_head.events.len(), 1);
            assert_eq!(ah_head.events[0].note_id, 2);
            assert!(ah_head.events[0].is_heaven);
            sess.step(3220.0, 0, 0b00_0011, 0);
            sess.step(3225.0, 0, 0, 0); // release hand at 3225ms -> gap ~267ms (200..400ms -> JUS)
            let ah1 = sess.step(3493.0, 0, 0, 0);
            assert_eq!(ah1.events.len(), 1, "AirHold mid tick settles at tick_ms - 0.5F (3491.67ms)");
            assert_eq!(ah1.events[0].grade, JudgeGrade::Justice);

            // Re-enter zone at 3800ms: continuous release from 3220ms..3800ms (~580ms in 400..600ms -> ATK)!
            sess.step(3800.0, 0, 0b00_0011, 0);
            let ah2 = sess.step(4495.0, 0, 0b00_0011, 0);
            assert_eq!(ah2.events.len(), 1);
            assert_eq!(ah2.events[0].grade, JudgeGrade::Attack);

            let res = sess.result();
            assert_eq!(res.fast_count, 0);
            assert_eq!(res.late_count, 0);
        }
    }

    #[test]
    fn p0_5_ex_tap_and_slide_head_require_rising_edge_and_support_scrub() {
        let mut ex_slide = make_note(2, NoteKind::Slide, 2000.0, 2500.0, 4, 4, vec![2000.0, 2500.0], vec![]);
        ex_slide.raw_opcode = "SXD".to_string();
        let notes = vec![
            make_note(1, NoteKind::ExTap, 1000.0, 1000.0, 0, 4, vec![], vec![]),
            ex_slide,
            make_note(3, NoteKind::Slide, 3000.0, 3500.0, 8, 4, vec![3000.0, 3500.0], vec![]),
            make_note(4, NoteKind::ExTap, 4000.0, 4000.0, 8, 4, vec![], vec![]),
        ];
        let mut sess = JudgeSession::new(make_chart(13.0, 4500.0, notes), JudgeConfig::default()).unwrap();

        // 1. Stationary pre-hold on ExTap 1 (NO rising edge in window) -> NEVER hits -> MISS!
        assert!(sess.step(850.0, lane_mask32(0.0, 4.0, 0), 0, 0).events.is_empty());
        assert!(sess.step(950.0, lane_mask32(0.0, 4.0, 0), 0, 0).events.is_empty());
        assert!(sess.step(1000.0, lane_mask32(0.0, 4.0, 0), 0, 0).events.is_empty());
        let o1 = sess.step(1105.0, lane_mask32(0.0, 4.0, 0), 0, 0);
        assert_eq!(o1.events.len(), 1);
        assert_eq!(o1.events[0].note_id, 1);
        assert_eq!(o1.events[0].grade, JudgeGrade::Miss);

        // 2. Authentic scrubbing (`こすり`): finger slides from lane 3 into lane 4 at -90ms ->
        //    generates `lane_trigger16` bit 4 -> hits ExSlideHead (`SXD`) for JCR with zero FAST/LATE!
        let o2 = sess.step(1910.0, lane_mask32(0.0, 5.0, 0), 0, 0);
        assert_eq!(o2.events.len(), 1);
        assert_eq!(o2.events[0].note_id, 2);
        assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(!o2.events[0].is_fast && !o2.events[0].is_late);
        sess.step(2500.0, lane_mask32(4.0, 4.0, 0), 0, 0);

        // 3. Stationary pre-hold on SlideHead 3 (NO rising edge in window) -> NEVER hits head -> MISS!
        sess.step(2850.0, lane_mask32(8.0, 4.0, 0), 0, 0);
        assert!(sess.step(3000.0, lane_mask32(8.0, 4.0, 0), 0, 0).events.is_empty());
        let o3 = sess.step(3105.0, lane_mask32(8.0, 4.0, 0), 0, 0);
        assert_eq!(o3.events.len(), 1);
        assert_eq!(o3.events[0].note_id, 3);
        assert_eq!(o3.events[0].grade, JudgeGrade::Miss);
        // Slide body tick at 3500ms still hits because finger is held on lane 8..12!
        let o3_tick = sess.step(3500.0, lane_mask32(8.0, 4.0, 0), 0, 0);
        assert_eq!(o3_tick.events.len(), 1);
        assert_eq!(o3_tick.events[0].grade, JudgeGrade::JusticeCritical);

        // 4. ExTap 4 untouched past +100.0ms -> MISS!
        let o4 = sess.step(4105.0, 0, 0, 0);
        assert_eq!(o4.events.len(), 1);
        assert_eq!(o4.events[0].note_id, 4);
        assert_eq!(o4.events[0].grade, JudgeGrade::Miss);

        let res = sess.result();
        assert_eq!(res.fast_count, 0);
        assert_eq!(res.late_count, 0);
    }

    #[test]
    fn p0_8_air_crush_symmetric_window_and_decorative_zero_units() {
        let mut deco_ald = make_note(1, NoteKind::AirCrush, 500.0, 1500.0, 0, 4, vec![], vec![]);
        deco_ald.raw_opcode = "ALD".to_string();
        let mut aso = make_note(2, NoteKind::AirCrush, 1500.0, 1800.0, 0, 4, vec![1600.0], vec![]);
        aso.raw_opcode = "ASO".to_string();
        aso.is_air_solid = true;
        let playable_ald = make_note(3, NoteKind::AirCrush, 2000.0, 3000.0, 0, 4, vec![2000.0, 3000.0], vec![]);
        let mut sess = JudgeSession::new(
            make_chart(13.0, 3500.0, vec![deco_ald, aso, playable_ald]),
            JudgeConfig::default(),
        )
        .unwrap();
        // Decorative ALD = 0 units; ASO (AirSolid) = 0 units; playable ALD = 2 units.
        assert_eq!(sess.total_notes(), 2);

        // Tick 1 (2000ms): Stationary raised hand (`sumAbs == 0`) MUST MISS past +16F (+266.67ms)!
        sess.step(1700.0, 0, 0b00_0100, 0);
        assert!(sess.step(2000.0, 0, 0b00_0100, 0).events.is_empty());
        let o1_miss = sess.step(2280.0, 0, 0b00_0100, 0);
        assert_eq!(o1_miss.events.len(), 1);
        assert_eq!(o1_miss.events[0].grade, JudgeGrade::Miss);

        // Tick 2 (3000ms): Early wave at -200ms (`2800ms`, `sumAbs >= 25`) latches but DEFERS until dt >= 0!
        sess.step(2750.0, 0, 0, 0);
        let early = sess.step(2800.0, 0, 0b00_0011, 1);
        assert!(early.events.is_empty(), "ALD must defer early wave commit until dt >= 0");
        let o2 = sess.step(3000.0, 0, 0b00_0011, 0);
        assert_eq!(o2.events.len(), 1);
        assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(o2.events[0].is_heaven);
        assert!(!o2.events[0].is_fast && !o2.events[0].is_late);
    }

    #[test]
    fn p0_10_incomplete_fc_aj_and_attack_keeps_combo_and_fc() {
        let notes = vec![
            make_note(1, NoteKind::Tap, 1000.0, 1000.0, 0, 4, vec![], vec![]),
            make_note(2, NoteKind::Tap, 2000.0, 2000.0, 4, 4, vec![], vec![]),
        ];
        let mut sess = JudgeSession::new(make_chart(13.0, 2500.0, notes), JudgeConfig::default()).unwrap();

        // Hit only note 1 -> incomplete play must NOT be FC or AJ!
        sess.step(1000.0, lane_mask32(0.0, 4.0, 0), 0, 0);
        let mid = sess.result();
        assert!(!mid.is_full_combo);
        assert!(!mid.is_all_justice);

        // Hit note 2 with ATTACK (+80ms) -> combo=2, FC=true, AJ=false!
        sess.step(1500.0, 0, 0, 0);
        let o2 = sess.step(2080.0, lane_mask32(4.0, 4.0, 0), 0, 0);
        assert_eq!(o2.events[0].grade, JudgeGrade::Attack);
        assert_eq!(o2.combo, 2);
        let fin = sess.result();
        assert!(fin.is_full_combo);
        assert!(!fin.is_all_justice);
    }

    #[test]
    fn authentic_frozen_earliest_arbitration_slide_body_width_and_vertical_split() {
        // 1. Frozen per-lane earliest arbitration (`0x00b44510`):
        //    N1 (`t=500ms`) and N2 (`t=550ms`) share lane 5 (`FAST_FIX=-33.33ms`, `LATE_FIX=+33.33ms`).
        //    At `t=520ms`, BOTH are in window (`N1: +20ms`, `N2: -30ms`).
        //    A single rising edge on lane 5 MUST hit ONLY N1 and NEVER double-hit N2!
        {
            let notes = vec![
                make_note(1, NoteKind::Tap, 500.0, 500.0, 5, 1, vec![], vec![]),
                make_note(2, NoteKind::Tap, 550.0, 550.0, 5, 1, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(14.0, 1000.0, notes), JudgeConfig::default()).unwrap();
            let o1 = sess.step(520.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(o1.events.len(), 1, "single lane trigger must never double-hit consecutive notes");
            assert_eq!(o1.events[0].note_id, 1);
            assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);

            sess.step(535.0, 0, 0, 0);
            let o2 = sess.step(550.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(o2.events.len(), 1);
            assert_eq!(o2.events[0].note_id, 2);
            assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
        }

        // 2. Active Hold on lane 4 does NOT shield adjacent lane 5 Tap from FAST ATTACK at -85ms!
        {
            let notes = vec![
                make_note(1, NoteKind::Hold, 1000.0, 2000.0, 4, 1, vec![1000.0, 1500.0], vec![]),
                make_note(2, NoteKind::Tap, 1800.0, 1800.0, 5, 1, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(14.0, 2500.0, notes), JudgeConfig::default()).unwrap();
            assert_eq!(sess.step(1000.0, 1u32 << (4 * 2), 0, 0).events[0].grade, JudgeGrade::JusticeCritical);
            assert_eq!(sess.step(1500.0, 1u32 << (4 * 2), 0, 0).events[0].grade, JudgeGrade::JusticeCritical);
            let o = sess.step(1715.0, (1u32 << (4 * 2)) | (1u32 << (5 * 2)), 0, 0);
            assert_eq!(o.events.len(), 1);
            assert_eq!(o.events[0].note_id, 2);
            assert_eq!(o.events[0].grade, JudgeGrade::Attack);
            assert!(o.events[0].is_fast);
        }

        // 3. Part B (`0x00c52440`): Same-lane upper/lower split (`上下分割`):
        //    Hold lower cell `(4, 1)` (`bit 9`) continuously while tapping/rubbing upper cell `(4, 0)`
        //    (`bit 8`) on the SAME lane 4 hits a Tap on lane 4 without breaking the Hold!
        {
            let notes = vec![
                make_note(1, NoteKind::Hold, 500.0, 2000.0, 4, 1, vec![500.0, 1500.0], vec![]),
                make_note(2, NoteKind::Tap, 1000.0, 1000.0, 4, 1, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(14.0, 2500.0, notes), JudgeConfig::default()).unwrap();
            let lower_cell = 1u32 << (4 * 2 + 1);
            let upper_cell = 1u32 << (4 * 2);
            assert_eq!(sess.step(500.0, lower_cell, 0, 0).events[0].note_id, 1);
            // Keep lower cell held and tap upper cell on the same lane 4 at 1000ms -> hits Tap 2!
            let o_split = sess.step(1000.0, lower_cell | upper_cell, 0, 0);
            assert_eq!(o_split.events.len(), 1);
            assert_eq!(o_split.events[0].note_id, 2);
            assert_eq!(o_split.events[0].grade, JudgeGrade::JusticeCritical);
            // Hold tick at 1500ms still JCR while lower cell stays held!
            let o_hold = sess.step(1500.0, lower_cell, 0, 0);
            assert_eq!(o_hold.events.len(), 1);
            assert_eq!(o_hold.events[0].note_id, 1);
            assert_eq!(o_hold.events[0].grade, JudgeGrade::JusticeCritical);
        }

        // 4. Authentic `SlidePreCalc` (`0x00b3e1a0`): strict AABB culling means STRAIGHT 1..3-lane
        //    slides NEVER widen to neighbor lanes, and ticks settle IMMEDIATELY at `tick_ms` (zero late rescue).
        {
            let notes = vec![
                make_note(1, NoteKind::Slide, 1000.0, 1500.0, 4, 2, vec![1000.0, 1500.0], vec![]),
                make_note(2, NoteKind::Slide, 2000.0, 2500.0, 4, 4, vec![2000.0, 2500.0], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(14.0, 3000.0, notes), JudgeConfig::default()).unwrap();
            // Slide 1 (straight width=2 on lane 4..6): moving off to neighbor lane 3 at 1100ms MUST MISS at 1500ms!
            assert_eq!(sess.step(1000.0, 1u32 << (4 * 2), 0, 0).events[0].grade, JudgeGrade::JusticeCritical);
            sess.step(1100.0, 1u32 << (3 * 2), 0, 0);
            let s1_tick = sess.step(1500.0, 1u32 << (3 * 2), 0, 0);
            assert_eq!(s1_tick.events.len(), 1);
            assert_eq!(s1_tick.events[0].grade, JudgeGrade::Miss, "straight width=2 slide must NEVER widen to lane 3");

            sess.step(1700.0, 0, 0, 0);
            // Slide 2 (straight width=4 on lane 4..8): neighbor lane 3 MUST MISS immediately at 2500ms!
            assert_eq!(sess.step(2000.0, 1u32 << (4 * 2), 0, 0).events[0].grade, JudgeGrade::JusticeCritical);
            sess.step(2200.0, 1u32 << (3 * 2), 0, 0);
            let s2_miss = sess.step(2500.0, 1u32 << (3 * 2), 0, 0);
            assert_eq!(s2_miss.events.len(), 1);
            assert_eq!(s2_miss.events[0].grade, JudgeGrade::Miss);
        }
    }

    #[test]
    fn p1_5_and_p1_6_asymmetric_air_and_jhv_deadband() {
        // Asymmetric AirUp: Tap parent (+150ms JCR) vs Flick parent (+200ms JCR)
        {
            let tap = make_note(1, NoteKind::Tap, 1000.0, 1000.0, 0, 4, vec![], vec![]);
            let mut air_on_tap = make_note(2, NoteKind::AirUp, 1000.0, 1000.0, 0, 4, vec![], vec![]);
            air_on_tap.parent_id = Some(1);

            let flick = make_note(3, NoteKind::Flick, 2000.0, 2000.0, 4, 4, vec![], vec![]);
            let mut air_on_flick = make_note(4, NoteKind::AirUp, 2000.0, 2000.0, 4, 4, vec![], vec![]);
            air_on_flick.parent_id = Some(3);

            let air_down = make_note(5, NoteKind::AirDown, 3000.0, 3000.0, 0, 4, vec![], vec![]);
            let air_action = make_note(6, NoteKind::AirAction, 4000.0, 4000.0, 0, 4, vec![], vec![]);

            let mut sess = JudgeSession::new(
                make_chart(14.0, 4500.0, vec![tap, air_on_tap, flick, air_on_flick, air_down, air_action]),
                JudgeConfig::default(),
            )
            .unwrap();

            // Tap at 1000ms (+12ms -> inside ±16.67ms JHV deadband => JCR with is_late=false!)
            let t1 = sess.step(1012.0, lane_mask32(0.0, 4.0, 0), 0, 0);
            assert_eq!(t1.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(!t1.events[0].is_late, "+12ms Tap must be inside ±16.67ms JHV deadband");

            // AirUp on Tap at +140ms (<= +150ms) -> JCR with zero FAST/LATE!
            let au1 = sess.step(1140.0, 0, 0b00_1111, 1);
            assert_eq!(au1.events[0].note_id, 2);
            assert_eq!(au1.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(!au1.events[0].is_late);

            // Flick at 2000ms (2-frame swipe), AirUp on Flick at +190ms (<= +200ms [AIR.FLICKUP]) -> JCR!
            sess.step(1995.0, 1u32 << (4 * 2), 0, 0);
            sess.step(2005.0, 1u32 << (5 * 2), 0, 0);
            let au2 = sess.step(2190.0, 0, 0b11_1111, 1);
            assert_eq!(au2.events[0].note_id, 4);
            assert_eq!(au2.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(!au2.events[0].is_late);

            // Motionless raised hand at 3000ms MUST NOT trigger AirDown!
            assert!(sess.step(3000.0, 0, 0b11_1111, 0).events.is_empty());
            // Downward motion at +150ms -> LATE JUSTICE!
            let ad = sess.step(3150.0, 0, 0b00_0011, -1);
            assert_eq!(ad.events[0].note_id, 5);
            assert_eq!(ad.events[0].grade, JudgeGrade::Justice);
            assert!(ad.events[0].is_late);

            // Motionless raised hand at 4000ms MUST NOT trigger AirAction!
            assert!(sess.step(4000.0, 0, 0b00_0011, 0).events.is_empty());
            // Wave at +90ms (<= 100ms JCR) -> JCR with zero FAST/LATE!
            let aa = sess.step(4090.0, 0, 0b00_1111, 1);
            assert_eq!(aa.events[0].note_id, 6);
            assert_eq!(aa.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(!aa.events[0].is_late);
        }

        // Tap JHV boundary: +25ms (16.667 < 25 <= 33.333) -> JCR with is_late=true!
        {
            let notes = vec![make_note(1, NoteKind::Tap, 1000.0, 1000.0, 0, 4, vec![], vec![])];
            let mut sess = JudgeSession::new(make_chart(13.0, 1500.0, notes), JudgeConfig::default()).unwrap();
            let o = sess.step(1025.0, lane_mask32(0.0, 4.0, 0), 0, 0);
            assert_eq!(o.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(o.events[0].is_late && !o.events[0].is_fast);
            assert_eq!(sess.result().late_count, 1);
        }
    }

    #[test]
    fn wave0_full_351_field_judge_timing_manager_and_dead_offset_judge() {
        let ini_path = Path::new("E:/Game/mate/bin/JudgeTiming.ini");
        assert!(ini_path.exists(), "real JudgeTiming.ini must exist");
        let raw = std::fs::read_to_string(ini_path).expect("read JudgeTiming.ini");

        let detailed = parse_judge_timing_ini_detailed(&raw).expect("parse detailed");
        assert_eq!(detailed.section_count(), 51, "52 raw headers merge into 51 unique sections (dual [MINE])");
        assert_eq!(detailed.total_field_count(), 351, "stock JudgeTiming.ini has exactly 351 fields");

        let mgr = JudgeTimingManager::from_ini_str(&raw).expect("JudgeTimingManager::from_ini_str");
        let t = mgr.timing();
        assert_eq!(t, &NativeJudgeTiming::default(), "parsed real INI must equal NativeJudgeTiming::default()");

        // Verify key authentic values
        assert_eq!(t.tap_easy.fast_atk, -6.0);
        assert_eq!(t.tap_hard.fast_atk, -5.0);
        assert_eq!(t.ext_easy.fast_jhv, -6.0);
        assert_eq!(t.ext_easy.fast_fix, -2.0);
        assert!(!t.ext_easy.minimalize);
        assert_eq!(t.ext_hard.fast_jhv, -5.0);
        assert_eq!(t.ext_hard.fast_fix, -2.0);
        assert!(t.flick_tap.cut && t.flick_tap.minimalize);
        assert_eq!(t.flick_tap.fast_mis, -5.0);
        assert_eq!(t.flick_slash.fast_mis, -10.0);
        assert!(!t.mine_tap.cut && !t.mine_tap.minimalize);
        assert!((t.mine.offset - 0.00001).abs() < 1e-9);
        assert_eq!(t.mine.in_frame, -2.1);
        assert_eq!(t.mine.out_frame, 1.0);
        assert_eq!(t.mine.ng_frame, 2.1);
        assert_eq!(t.slide_for_width(1).width, 1.9);
        assert_eq!(t.slide_for_width(3).width, 3.9);
        assert_eq!(t.slide_for_width(4).width, 4.0);
        assert_eq!(t.flick_for_width(1).width_move, 0.5);
        assert_eq!(t.flick_for_width(2).width_move, 0.625);
        assert_eq!(t.flick_for_width(3).width_move, 0.7);
        assert_eq!(t.flick_for_width(4).width_move, 1.0);
        assert_eq!(t.flick_for_width(8).width_move, 1.5);
        assert_eq!(t.flick_for_width(15).width, 17);
        assert_eq!(t.flick_for_width(16).width, 16);
        assert_eq!(t.air.dis_log, 15);
        assert_eq!(t.air.dis_limit, 14);
        assert_eq!(t.air_hold.keep_jhv, 12.0);
        assert_eq!(t.air_hold.height_down, 75);
        assert_eq!(t.air_hold.height_up, 205);
        assert_eq!(t.air_category(2).fast_jcr, 0.0, "AIR.TAPUP.FAST_JCR must be 0.0F");
        assert_eq!(t.air_category(2).log, 6, "AIR.TAPUP.LOG must be 6 frames");
        assert_eq!(t.offset.answer, -1.0);
        assert_eq!(t.offset.autoplay, -0.5);

        // Verify dead field [OFFSET].JUDGE is NEVER read/applied
        let poison = "[OFFSET]\nJUDGE = 99.0\nANSWER = -1.5\n[TAP.HARD]\nFAST_ATK = -4.5\nLATE_ATK = 4.5\n";
        let mut override_mgr = mgr.clone();
        override_mgr.apply_override_ini(poison).expect("course override");
        assert_eq!(override_mgr.timing().offset.answer, -1.5);
        assert_eq!(override_mgr.timing().tap_hard.fast_atk, -4.5);
        let cfg = override_mgr.to_judge_config(3, false);
        assert_eq!(cfg.judge_offset_ms, 0.0, "[OFFSET].JUDGE must never populate judge_offset_ms");
        assert_eq!(cfg.judge_timing_offset_ms, 0.0, "[OFFSET].JUDGE must never populate judge_timing_offset_ms");
        assert!(cfg.is_120hz, "JudgeConfig must default to is_120hz = true");

        // Verify legacy JudgeConfig JSON deserialization sets is_120hz = true
        let minimal_default = JudgeConfig::default();
        assert!(minimal_default.is_120hz);
    }

    #[test]
    fn wave2_p0_01_hard_vs_easy_and_custom_override() {
        // diff >= 2 (EXP/MAS/ULT/WE) -> HARD (±5F = ±83.33ms); diff < 2 or is_custom -> EASY (±6F = ±100ms).
        for (diff_idx, is_custom, expect_hard) in [
            (0u8, false, false),
            (1, false, false),
            (2, false, true),
            (3, false, true),
            (4, false, true),
            (5, false, true),
            (3, true, false),
            (4, true, false),
        ] {
            let notes = vec![
                make_note(1, NoteKind::Tap, 1000.0, 1000.0, 0, 4, vec![], vec![]),
                make_note(2, NoteKind::ExTap, 2000.0, 2000.0, 4, 4, vec![], vec![]),
            ];
            let mut cfg = JudgeConfig::default();
            cfg.diff_idx = diff_idx;
            cfg.is_custom = is_custom;
            assert_eq!(cfg.uses_hard_profile(), expect_hard);
            let mut sess = JudgeSession::new(make_chart(14.0, 2500.0, notes), cfg).unwrap();

            // At -90ms (-5.4F): HARD ignores, EASY triggers FAST ATTACK on Tap!
            let t_early = sess.step(910.0, lane_mask32(0.0, 4.0, 0), 0, 0);
            if expect_hard {
                assert!(t_early.events.is_empty(), "HARD diff={diff_idx} must ignore -90ms Tap");
            } else {
                assert_eq!(t_early.events.len(), 1, "EASY diff={diff_idx} custom={is_custom} must hit -90ms Tap");
                assert_eq!(t_early.events[0].grade, JudgeGrade::Attack);
                assert!(t_early.events[0].is_fast);
            }
            sess.step(1200.0, 0, 0, 0);

            // At -90ms on ExTap: HARD ignores, EASY awards JHV!
            let e_early = sess.step(1910.0, lane_mask32(4.0, 4.0, 0), 0, 0);
            if expect_hard {
                assert!(e_early.events.is_empty(), "HARD diff={diff_idx} must ignore -90ms ExTap");
            } else {
                assert_eq!(e_early.events.len(), 1);
                assert!(e_early.events[0].is_heaven);
            }
        }
    }

    #[test]
    fn wave2_variable_framerate_catchup_and_048f_jitter_edge_alignment() {
        // 1. Large catch-up `step(0) -> step(500, mask)`: intermediate 0.5F substeps hold prev_mask=0,
        //    rising edge lands strictly on terminal substep `500.0ms` (`delta_ms == 0.0`).
        {
            let notes = vec![
                make_note(1, NoteKind::Tap, 350.0, 350.0, 0, 4, vec![], vec![]),
                make_note(2, NoteKind::Tap, 500.0, 500.0, 0, 4, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(13.0, 700.0, notes), JudgeConfig::default()).unwrap();
            assert!(sess.step(0.0, 0, 0, 0).events.is_empty());
            let out = sess.step(500.0, lane_mask32(0.0, 4.0, 0), 0, 0);
            assert_eq!(out.events.len(), 2);
            // Note 1 timed out during catch-up (MISS), Note 2 hit at exact 500.0ms (JHV, delta_ms == 0.0)!
            assert_eq!(out.events[0].note_id, 1);
            assert_eq!(out.events[0].grade, JudgeGrade::Miss);
            assert_eq!(out.events[1].note_id, 2);
            assert!(out.events[1].is_heaven);
            assert!(out.events[1].delta_ms.abs() < 1e-6);
        }

        // 2. Micro-jitter `0.48F` (`8.0ms` step < `0.5F = 8.333ms`): advances directly in 1 substep per call,
        //    never dropping or deferring a rising edge!
        {
            let notes = vec![make_note(1, NoteKind::Tap, 1000.0, 1000.0, 4, 2, vec![], vec![])];
            let mut sess = JudgeSession::new(make_chart(13.0, 1200.0, notes), JudgeConfig::default()).unwrap();
            let mut t = 960.0;
            while t < 999.0 {
                assert!(sess.step(t, 0, 0, 0).events.is_empty());
                t += 8.0; // 0.48F micro-jitter
            }
            // Final step at 1000.0ms (delta = 0.0ms, ΔF = 0.48F <= 0.75F)
            let out = sess.step(1000.0, lane_mask32(4.0, 2.0, 0), 0, 0);
            assert_eq!(out.events.len(), 1);
            assert!(out.events[0].is_heaven);
            assert!(out.events[0].delta_ms.abs() < 1e-6);
        }
    }

    #[test]
    fn wave2_is_120hz_physical_duration_parity_log_and_dis_log() {
        // Compare 120Hz (`LOG=12, DIS_LOG=30, DIS_LIMIT=29`) vs 60Hz (`LOG=6, DIS_LOG=15, DIS_LIMIT=14`):
        // Both must yield identical physical duration (~100ms LOG window, ~250ms stuck-beam auto-disable)!
        for is_120hz in [true, false] {
            let mut cfg = JudgeConfig::default();
            cfg.is_120hz = is_120hz;
            let step_ms = if is_120hz { 1000.0 / 120.0 } else { 1000.0 / 60.0 };
            let notes = vec![make_note(1, NoteKind::AirUp, 2000.0, 2000.0, 0, 16, vec![], vec![])];
            let mut sess = JudgeSession::new(make_chart(13.0, 2500.0, notes), cfg).unwrap();

            // Wave at t = 1925ms (-4.5F = -75ms, strictly inside 100ms LOG window in both 60Hz & 120Hz):
            // 0b00_0001 (h=75) -> 0b00_0110 (h=120, delta=+45 >= 25).
            // Because LOG == 100ms in BOTH 60Hz (6 frames) and 120Hz (12 frames), `air_trig` stays
            // active across t = 2000ms so early wave upgrades to JHV at dt >= 0!
            sess.step(1925.0 - step_ms, 0, 0b00_0001, 0);
            sess.step(1925.0, 0, 0b00_0110, 0);
            let mut t = 1925.0 + step_ms;
            let mut hit_ev = None;
            while t <= 2015.0 {
                let out = sess.step(t, 0, 0b00_0110, 0);
                if let Some(ev) = out.events.into_iter().next() {
                    hit_ev = Some(ev);
                    break;
                }
                t += step_ms;
            }
            let ev = hit_ev.expect("AirUp must commit via 100ms LOG upgrade");
            assert!(ev.is_heaven, "is_120hz={is_120hz} must upgrade -75ms early wave to JHV via 100ms LOG");
        }

        // Physical duration of stuck-beam auto-disable (`DIS_LOG/DIS_LIMIT`) in `AirInputState`:
        let timing = NativeJudgeTiming::default();
        let st120 = crate::air_engine::AirInputState::new(&timing, true);
        let st60 = crate::air_engine::AirInputState::new(&timing, false);
        assert_eq!((st120.dis_log, st120.dis_limit, st120.mode_logs[2]), (30, 29, 12));
        assert_eq!((st60.dis_log, st60.dis_limit, st60.mode_logs[2]), (15, 14, 6));
    }

    #[test]
    fn wave2_p0_02_extap_cut_fix_2f_and_stationary_reject() {
        // Tap at 500ms + ExTap at 550ms on overlapping lane 4..6 (gap=50ms=3F, half=1.5F < FIX=2.0F):
        // ExTap lane 4..6 MUST clip to `FAST_FIX = -2.0F (-33.33ms)`!
        // Stationary pre-hold on ExTap MUST MISS!
        let notes = vec![
            make_note(1, NoteKind::Tap, 500.0, 500.0, 4, 2, vec![], vec![]),
            make_note(2, NoteKind::ExTap, 550.0, 550.0, 4, 4, vec![], vec![]),
            make_note(3, NoteKind::ExTap, 1000.0, 1000.0, 8, 2, vec![], vec![]),
        ];
        let mut sess = JudgeSession::new(make_chart(14.0, 1500.0, notes), JudgeConfig::default()).unwrap();
        assert_eq!(sess.step(500.0, 1u32 << (4 * 2), 0, 0).events[0].note_id, 1);
        sess.step(505.0, 0, 0, 0);
        // -40ms (`510ms`) on overlapped lane 4 is OUTSIDE `FAST_FIX = -33.33ms` -> clipped!
        assert!(sess.step(510.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
        sess.step(515.0, 0, 0, 0);
        // -30ms (`520ms`) on overlapped lane 4 is INSIDE `FAST_FIX = -33.33ms` -> JHV!
        let o2 = sess.step(520.0, 1u32 << (4 * 2), 0, 0);
        assert_eq!(o2.events.len(), 1);
        assert_eq!(o2.events[0].note_id, 2);
        assert!(o2.events[0].is_heaven);

        // ExTap 3 stationary pre-hold -> MISS!
        sess.step(850.0, lane_mask32(8.0, 2.0, 0), 0, 0);
        assert!(sess.step(1000.0, lane_mask32(8.0, 2.0, 0), 0, 0).events.is_empty());
        let o3 = sess.step(1110.0, lane_mask32(8.0, 2.0, 0), 0, 0);
        assert_eq!(o3.events.len(), 1);
        assert_eq!(o3.events[0].note_id, 3);
        assert_eq!(o3.events[0].grade, JudgeGrade::Miss);
    }

    #[test]
    fn wave2_p0_04_flick_3stream_centroid_and_narrow_width_move() {
        // 1. 3-stream centroid (`row0||row1`, `row0`, `row1`):
        //    Upper row (`row 0`) holds stationary on lane 4..7 while lower row (`row 1`) slashes lane 4 -> lane 5
        //    on a width-4 Flick (`WIDTH_MOVE = 1.0`). Combined stream moves < 1.0 (from 5.5 to 5.5),
        //    yet independent `row 1` stream moves 1.0 lane -> completes Flick Stage 2 JHV!
        {
            let notes = vec![make_note(1, NoteKind::Flick, 1000.0, 1000.0, 4, 4, vec![], vec![])];
            let mut sess = JudgeSession::new(make_chart(14.0, 1500.0, notes), JudgeConfig::default()).unwrap();
            let row0_hold = (1u32 << (4 * 2)) | (1u32 << (5 * 2)) | (1u32 << (6 * 2)) | (1u32 << (7 * 2));
            sess.step(900.0, row0_hold, 0, 0);
            // Tap lower row lane 4 at 1000ms -> Stage 1
            let s1 = sess.step(1000.0, row0_hold | (1u32 << (4 * 2 + 1)), 0, 0);
            assert_eq!(s1.events.len(), 1);
            assert_eq!(s1.events[0].sfx_stage, 1);
            // Slash lower row lane 4 -> lane 5 at 1010ms (row 0 still holds all 4 lanes -> combined centroid unchanged!)
            let s2 = sess.step(1010.0, row0_hold | (1u32 << (5 * 2 + 1)), 0, 0);
            assert_eq!(s2.events.len(), 1);
            assert_eq!(s2.events[0].sfx_stage, 2);
            assert!(s2.events[0].is_heaven, "independent row1 centroid stream must trigger Flick despite stationary row0 hold");
        }

        // 2. Narrow width-1 Flick (`[FLICK.01].WIDTH_MOVE = 0.5`):
        //    Touch lane 4 (centroid 4.5) -> expand to lanes 4+5 (centroid 5.0, disp = 0.5 >= 0.5) -> immediate Stage 2 JHV!
        {
            let notes = vec![make_note(1, NoteKind::Flick, 1000.0, 1000.0, 4, 1, vec![], vec![])];
            let mut sess = JudgeSession::new(make_chart(14.0, 1500.0, notes), JudgeConfig::default()).unwrap();
            assert_eq!(sess.step(1000.0, 1u32 << (4 * 2), 0, 0).events[0].sfx_stage, 1);
            let s2 = sess.step(1010.0, (1u32 << (4 * 2)) | (1u32 << (5 * 2)), 0, 0);
            assert_eq!(s2.events.len(), 1);
            assert_eq!(s2.events[0].sfx_stage, 2);
            assert!(s2.events[0].is_heaven);
        }
    }

    #[test]
    fn wave2_p0_09_slide_area_3f_trig_9f_anti_prehold_and_keep_handover() {
        // 1. Pre-holding Slide lane > 9F (>150ms) early without release is defeated by TRIG ±9F clearing `can_keep_cell`!
        {
            let notes = vec![make_note(1, NoteKind::Slide, 1000.0, 1500.0, 4, 2, vec![1000.0, 1500.0], vec![])];
            let mut sess = JudgeSession::new(make_chart(14.0, 1800.0, notes), JudgeConfig::default()).unwrap();
            let m = 1u32 << (4 * 2);
            // Hold continuously from 700ms (-18F, far outside TRIG -9F = 850ms!) straight through 1500ms:
            sess.step(700.0, m, 0, 0);
            sess.step(800.0, m, 0, 0);
            sess.step(1150.0, m, 0, 0); // head misses at +100ms
            let tail = sess.step(1500.0, m, 0, 0);
            assert_eq!(tail.events.len(), 1);
            assert_eq!(tail.events[0].grade, JudgeGrade::Miss, "stationary pre-hold outside TRIG -9F must NOT satisfy Slide body");
        }

        // 2. Seamless `keep_claimed32` handover from preceding Hold (500..1000ms) into Slide (1000..1500ms)
        //    on the same cell keeps Slide body JHV without lifting!
        {
            let notes = vec![
                make_note(1, NoteKind::Hold, 500.0, 1000.0, 4, 2, vec![500.0, 1000.0], vec![]),
                make_note(2, NoteKind::Slide, 1000.0, 1500.0, 4, 2, vec![1000.0, 1500.0], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(14.0, 1800.0, notes), JudgeConfig::default()).unwrap();
            let m = 1u32 << (4 * 2);
            sess.step(500.0, m, 0, 0);
            sess.step(1000.0, m, 0, 0);
            let tail = sess.step(1500.0, m, 0, 0);
            assert!(
                tail.events.iter().any(|e| e.note_id == 2 && e.is_heaven),
                "keep_claimed32 handover from Hold into Slide must allow continuous hold JHV"
            );
        }

        // 3. `AREA ±3F` (`±50ms`): on a moving Slide, touching destination lane 30ms before exact geometric crossing
        //    still counts as held (`state == 5`)!
        {
            let path = vec![
                PathControlPoint { abs_tick: 0, time_ms: 1000.0, lane: 2.0, width: 2.0, is_curve: false, height: 0.0, hi_speed_group: 0, scroll_speed: 1.0 },
                PathControlPoint { abs_tick: 384, time_ms: 1500.0, lane: 6.0, width: 2.0, is_curve: false, height: 0.0, hi_speed_group: 0, scroll_speed: 1.0 },
            ];
            let notes = vec![make_note(1, NoteKind::Slide, 1000.0, 1500.0, 2, 2, vec![1000.0, 1500.0], path)];
            let pre = crate::keep_slide::SlidePreCalc::build(&notes[0], &NativeJudgeTiming::default(), 0.0);
            // At t=1470ms (30ms = 1.8F before end, within AREA -3F), lane 7 is already state==5!
            let states = pre.eval_lane_states(1470.0 * 0.06);
            assert_eq!(states[7], 5);
        }
    }

    #[test]
    fn wave2_p0_11_air_ir_overtop_215_break_and_armed_gate() {
        // 1. Over-top 215 break: hand rises into upper beam `0b10_0000` (h=205) then clears all beams `0b00_0000`
        //    -> prev_h >= 140 => handHeight = 215 > 205 => disconnects AirHold (`is_lit == false` -> MISS)!
        {
            let notes = vec![make_note(1, NoteKind::AirHold, 1000.0, 2500.0, 0, 16, vec![2000.0], vec![])];
            let mut sess = JudgeSession::new(make_chart(14.0, 2800.0, notes), JudgeConfig::default()).unwrap();
            // Wave up into zone: 0b00_0001(75) -> 0b00_0110(120) -> 0b01_1000(160) -> 0b10_0000(205)
            sess.step(980.0, 0, 0b00_0001, 0);
            sess.step(990.0, 0, 0b00_0110, 0);
            let h = sess.step(1000.0, 0, 0b01_1000, 0);
            assert!(h.events.iter().any(|e| e.note_id == 1 && e.is_heaven), "head hits JHV");
            let lit_in = sess.step(1100.0, 0, 0b10_0000, 0);
            assert!(lit_in.lit_sustain_note_ids.contains(&1), "h=205 must keep AirHold lit");
            // Push above top beam -> 0b00_0000 while prev_h=205 >= 140 -> handHeight jumps to 215 > 205!
            sess.step(1110.0, 0, 0b00_0000, 0);
            // Hold above top beam past 600ms (36F) -> AirHold tick at 2000ms MUST MISS!
            let miss = sess.step(2000.0, 0, 0b00_0000, 0);
            assert!(miss.events.iter().any(|e| e.note_id == 1 && e.grade == JudgeGrade::Miss));
        }

        // 2. `armed` anti-idle-block gate: hand sits motionless at `0b00_0011` (h=95) from t=0 with zero motion
        //    -> `armed` stays false (never exited zone and never triggered mode 6) -> AirHold body MUST MISS!
        {
            let notes = vec![make_note(1, NoteKind::AirHold, 2000.0, 3500.0, 0, 16, vec![3000.0], vec![])];
            let mut sess = JudgeSession::new(make_chart(14.0, 3800.0, notes), JudgeConfig::default()).unwrap();
            // Step into zone at t=0 (far before AirHold spawns) and stay completely motionless.
            sess.step(0.0, 0, 0b00_0011, 0);
            sess.step(1000.0, 0, 0b00_0011, 0);
            sess.step(2500.0, 0, 0b00_0011, 0);
            let tick = sess.step(3000.0, 0, 0b00_0011, 0);
            assert!(
                tick.events.iter().any(|e| e.note_id == 1 && e.grade == JudgeGrade::Miss),
                "unarmed motionless hand sitting in zone must NOT satisfy AirHold"
            );
        }
    }

    #[test]
    fn wave2_p1_01_dual_aperture_hud_vs_cat0_result_fast_late() {
        // Tap (+25ms outer JCR -> Cat 0 LATE), Tap (-50ms JUS -> Cat 0 FAST),
        // Flick (-60ms tap + +120ms slash -> Cat 4 HUD FAST JUS, EXCLUDED from Result!),
        // AirUp (+180ms -> Cat 3 HUD LATE JUS, EXCLUDED from Result!).
        let notes = vec![
            make_note(1, NoteKind::Tap, 1000.0, 1000.0, 0, 4, vec![], vec![]),
            make_note(2, NoteKind::Tap, 2000.0, 2000.0, 4, 4, vec![], vec![]),
            make_note(3, NoteKind::Flick, 3000.0, 3000.0, 8, 4, vec![], vec![]),
            make_note(4, NoteKind::AirUp, 4000.0, 4000.0, 0, 16, vec![], vec![]),
        ];
        let mut sess = JudgeSession::new(make_chart(14.0, 4500.0, notes), JudgeConfig::default()).unwrap();

        let e1 = sess.step(1025.0, lane_mask32(0.0, 4.0, 0), 0, 0).events;
        assert_eq!(e1[0].grade, JudgeGrade::JusticeCritical);
        assert!(!e1[0].is_heaven && e1[0].is_late && e1[0].score_category == 0);
        sess.step(1100.0, 0, 0, 0);

        let e2 = sess.step(1950.0, lane_mask32(4.0, 4.0, 0), 0, 0).events;
        assert_eq!(e2[0].grade, JudgeGrade::Justice);
        assert!(e2[0].is_fast && e2[0].score_category == 0);
        sess.step(2100.0, 0, 0, 0);

        // Flick: -60ms tap (FAST JUS=2) + +120ms slash (JUS=2) => 4 -> HUD FAST JUSTICE (Cat 4)
        sess.step(2940.0, 1u32 << (8 * 2), 0, 0);
        let e3 = sess.step(3120.0, 1u32 << (9 * 2), 0, 0).events;
        assert_eq!(e3[0].grade, JudgeGrade::Justice);
        assert!(e3[0].is_fast, "HUD MUST display FAST on Flick Justice");
        assert_eq!(e3[0].score_category, 4);
        sess.step(3300.0, 0, 0, 0);

        // AirUp (Tap parent): +180ms (+10.8F in [9F, 12F)) => HUD LATE JUSTICE (Cat 3)
        let e4 = sess.step(4180.0, 0, 0b00_0011, 1).events;
        assert_eq!(e4[0].grade, JudgeGrade::Justice);
        assert!(e4[0].is_late, "HUD MUST display LATE on AirUp Justice");
        assert_eq!(e4[0].score_category, 3);

        // Result screen MUST strictly count Cat 0 ONLY (fast=1, late=1), excluding Flick & Air!
        let res = sess.result();
        assert_eq!(res.fast_count, 1, "Result fast_count must exclude Flick (Cat 4)");
        assert_eq!(res.late_count, 1, "Result late_count must exclude Air (Cat 3)");
        // cat0_judge_detail = [fast_atk, fast_jus, fast_jcr, jhv, late_jcr, late_jus, late_atk]
        assert_eq!(res.cat0_judge_detail, [0, 1, 0, 0, 1, 0, 0]);
    }
}
