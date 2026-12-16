//! Real-time 16-track touch & 6-zone air judgement state machine,
//! `JudgeTiming.ini` parser, and CHUNITHM Rating calculator.
//! Owned by neon-session.

pub mod ini;
pub mod rating;
pub mod session;

pub use chuni_types::*;
pub use ini::{
    frames_to_ms, parse_judge_timing_ini, parse_judge_timing_ini_detailed, ParsedJudgeTimingIni,
    FRAME_MS,
};
pub use rating::{calc_best30_new20_rating, calc_rank, calc_score, calc_single_rating, trunc2};
pub use session::{interpolate_path, lane_mask32, JudgeSession};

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

        // Expert+ difficulty still uses [TAP.EASY] by default (P0-2)
        let expert_cfg = detailed.to_judge_config_for_difficulty(3);
        assert!((expert_cfg.tap.attack - 6.0 * FRAME_MS).abs() < 1e-6);
        assert!((expert_cfg.ex_tap.justice_critical - 6.0 * FRAME_MS).abs() < 1e-6);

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

        // Hit Flick at 2000ms via authentic 2-frame cross-frame centroid displacement >= 1.0 lane
        let o3_touch = sess.step(1995.0, 1u32 << (8 * 2), 0, 0);
        assert!(o3_touch.events.is_empty(), "single-frame touch must not instant-clear Flick");
        let o3 = sess.step(2005.0, 1u32 << (9 * 2), 0, 0);
        assert_eq!(o3.events.len(), 1);
        assert_eq!(o3.events[0].grade, JudgeGrade::JusticeCritical);

        // Release and avoid Mine at 2500ms -> passes mine at 2600ms
        let o4 = sess.step(2600.0, 0, 0, 0);
        assert_eq!(o4.events.len(), 1);
        assert_eq!(o4.events[0].note_id, 4);
        assert_eq!(o4.events[0].grade, JudgeGrade::JusticeCritical);

        // Wave AirUp at 3000ms
        let o5 = sess.step(3000.0, 0, 0b00_0111, 1);
        assert_eq!(o5.events.len(), 1);
        assert_eq!(o5.events[0].note_id, 5);
        assert_eq!(o5.events[0].grade, JudgeGrade::JusticeCritical);

        // Finish chart at 3200ms
        let o6 = sess.step(3200.0, 0, 0, 0);
        assert!(o6.is_finished);
        assert_eq!(o6.score, 1_010_000);
        assert_eq!(o6.combo, 5);

        let res = sess.result();
        assert_eq!(res.score, 1_010_000);
        assert_eq!(res.justice_critical, 5);
        assert_eq!(res.justice, 0);
        assert_eq!(res.attack, 0);
        assert_eq!(res.miss, 0);
        assert!(res.is_full_combo);
        assert!(res.is_all_justice);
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
            },
            PathControlPoint {
                abs_tick: 384,
                time_ms: 2000.0,
                lane: 12.0,
                width: 4.0,
                is_curve: false,
                height: 0.0,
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
        // Slide: 3; ExHold: 3; AirHold(1 interior tick): 1; AirAction(tail): 1; AirCrush(1 tick): 1; visual ALD(0): 0 => 9
        assert_eq!(sess.total_notes(), 9);

        // Slide head at lane 0..4, t=1000
        let s1 = sess.step(1000.0, lane_mask32(0.0, 4.0, 0), 0, 0);
        assert_eq!(s1.events.len(), 1);
        assert_eq!(s1.events[0].grade, JudgeGrade::JusticeCritical);

        // Midpoint at t=1500 -> interpolated lane is 6..10
        let s2 = sess.step(1500.0, lane_mask32(6.0, 4.0, 0), 0, 0);
        assert_eq!(s2.events.len(), 1);
        assert_eq!(s2.events[0].lane, 6);
        assert_eq!(s2.events[0].grade, JudgeGrade::JusticeCritical);

        // End at t=2000 -> interpolated lane is 12..16
        let s3 = sess.step(2000.0, lane_mask32(12.0, 4.0, 0), 0, 0);
        assert_eq!(s3.events.len(), 1);
        assert_eq!(s3.events[0].lane, 12);
        assert_eq!(s3.events[0].grade, JudgeGrade::JusticeCritical);

        sess.step(2200.0, 0, 0, 0);

        // ExHold head hit 50ms late -> promoted to JusticeCritical with zero FAST/LATE!
        let hold_mask = lane_mask32(2.0, 4.0, 0);
        let h1 = sess.step(2550.0, hold_mask, 0, 0);
        assert_eq!(h1.events.len(), 1);
        assert_eq!(h1.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(!h1.events[0].is_fast && !h1.events[0].is_late);
        assert_eq!(sess.step(2750.0, hold_mask, 0, 0).events.len(), 1);
        assert_eq!(sess.step(3000.0, hold_mask, 0, 0).events.len(), 1);

        sess.step(3200.0, 0, 0, 0);

        // Raise hand at AirHold start 3500ms (no judge unit at start_tick per P1-8)
        let a0 = sess.step(3500.0, 0, 0b00_1111, 0);
        assert!(a0.events.is_empty());

        // Interior AirHold tick at 3750ms while hand held steadily
        let a1 = sess.step(3750.0, 0, 0b00_1111, 0);
        assert_eq!(a1.events.len(), 1);
        assert_eq!(a1.events[0].grade, JudgeGrade::JusticeCritical);

        // AirAction tail at 4000ms with wave down
        let a2 = sess.step(4000.0, 0, 0b00_0011, -1);
        assert_eq!(a2.events.len(), 1);
        assert_eq!(a2.events[0].note_id, 13);
        assert_eq!(a2.events[0].grade, JudgeGrade::JusticeCritical);

        // AirCrush at 4300ms
        let a4 = sess.step(4300.0, 0, 0b00_0100, 0);
        assert_eq!(a4.events.len(), 1);
        assert_eq!(a4.events[0].grade, JudgeGrade::JusticeCritical);

        let res = sess.result();
        assert_eq!(res.score, 1_010_000);
        assert_eq!(res.justice_critical, 9);
        assert_eq!(res.fast_count, 0);
        assert_eq!(res.late_count, 0);
        assert!(res.is_all_justice);
    }

    #[test]
    fn spatial_tolerance_and_mine_hit_behavior() {
        let notes = vec![
            make_note(1, NoteKind::Tap, 1000.0, 1000.0, 4, 2, vec![], vec![]),
            make_note(2, NoteKind::Mine, 2000.0, 2000.0, 4, 2, vec![], vec![]),
        ];
        let chart = make_chart(12.0, 2200.0, notes);
        let cfg = JudgeConfig {
            lane_tolerance_half_units: 1,
            ..JudgeConfig::default()
        };
        let mut sess = JudgeSession::new(chart, cfg).unwrap();

        // Tap at lane 4..6 covers half-units 8..12; with tol=1 covers 7..13.
        // Touching bit 7 (neighbor right half of lane 3) hits Tap!
        let o1 = sess.step(1000.0, 1u32 << 7, 0, 0);
        assert_eq!(o1.events.len(), 1);
        assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);

        sess.step(1200.0, 0, 0, 0);

        // Mine at lane 4..6 has NO neighbor tolerance: bit 7 does NOT trigger mine!
        let o2 = sess.step(2000.0, 1u32 << 7, 0, 0);
        assert!(o2.events.is_empty());

        // Touching bit 8 (exact mine lane 4) triggers Miss!
        let o3 = sess.step(2010.0, 1u32 << 8, 0, 0);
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
        // GV-7: C = 14.90 (<level>14</level><levelDecimal>90</levelDecimal>)
        assert_eq!(calc_single_rating(14.90, 1_009_000), 17.05);
        assert_eq!(calc_single_rating(14.90, 1_010_000), 17.05);
        assert_eq!(calc_single_rating(14.90, 1_008_229), 16.97); // floor(16.9729), NOT 16.98
        assert_eq!(calc_single_rating(14.90, 1_006_250), 16.65);
        assert_eq!(calc_single_rating(14.90, 1_003_450), 16.24); // floor(16.245), NOT 16.25
        assert_eq!(calc_single_rating(14.90, 987_500), 15.40);
        assert_eq!(calc_single_rating(14.90, 950_000), 13.40);
        assert_eq!(calc_single_rating(14.90, 912_500), 10.90);
        assert_eq!(calc_single_rating(14.90, 850_000), 7.42); // floor(7.425), NOT 7.43
        assert_eq!(calc_single_rating(14.90, 499_999), 0.00);
        assert_eq!(calc_single_rating(3.00, 900_000), 0.00);

        // Additional C = 14.50 breakpoint verification
        assert_eq!(calc_single_rating(14.50, 1_009_000), 16.65);
        assert_eq!(calc_single_rating(14.50, 1_007_500), 16.50);
        assert_eq!(calc_single_rating(14.50, 1_005_000), 16.00);
        assert_eq!(calc_single_rating(14.50, 1_000_000), 15.50);
        assert_eq!(calc_single_rating(14.50, 975_000), 14.50);
        assert_eq!(calc_single_rating(14.50, 925_000), 11.50);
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
        // Part A: Authentic [MINE] window [-35.0ms, +16.667ms] (P0-9)
        {
            let notes = vec![
                make_note(1, NoteKind::Mine, 1000.0, 1000.0, 4, 2, vec![], vec![]),
                make_note(2, NoteKind::Mine, 2000.0, 2000.0, 4, 2, vec![], vec![]),
            ];
            let chart = make_chart(13.0, 2500.0, notes);
            let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();

            // Touched at -100ms -> NO MISS
            assert!(sess.step(900.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            // Touched at -40ms (outside -35.0ms!) -> NO MISS
            assert!(sess.step(960.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            // Touched at -25ms (inside [-35.0, +16.667]) -> MISS!
            let o = sess.step(975.0, 1u32 << (4 * 2), 0, 0);
            assert_eq!(o.events.len(), 1);
            assert_eq!(o.events[0].note_id, 1);
            assert_eq!(o.events[0].grade, JudgeGrade::Miss);
            assert!(!o.events[0].is_fast && !o.events[0].is_late);

            // Mine 2 untouched past +16.667ms (at +20ms) -> avoided JusticeCritical!
            let o2 = sess.step(2020.0, 0, 0, 0);
            assert_eq!(o2.events.len(), 1);
            assert_eq!(o2.events[0].note_id, 2);
            assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(!o2.events[0].is_fast && !o2.events[0].is_late);
        }

        // Part B: 50ms post-Hold release immunity prevents unfair Mine blow-up
        {
            let notes = vec![
                make_note(
                    1,
                    NoteKind::Hold,
                    500.0,
                    980.0,
                    4,
                    2,
                    vec![500.0, 980.0],
                    vec![],
                ),
                make_note(2, NoteKind::Mine, 1000.0, 1000.0, 4, 2, vec![], vec![]),
            ];
            let chart = make_chart(14.0, 1500.0, notes);
            let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();

            sess.step(500.0, 1u32 << (4 * 2), 0, 0);
            sess.step(980.0, 1u32 << (4 * 2), 0, 0);
            // Residual finger still touching lane 4 at t=1000ms (20ms <= 50ms after Hold end!) -> IMMUNE!
            let o_immune = sess.step(1000.0, 1u32 << (4 * 2), 0, 0);
            assert!(
                o_immune.events.iter().all(|e| e.note_id != 2),
                "mine must not trigger during 50ms post-Hold release immunity"
            );
            // Release before mine late bound passes -> avoids mine safely (JC)!
            let o_clear = sess.step(1050.0, 0, 0, 0);
            assert!(o_clear
                .events
                .iter()
                .any(|e| e.note_id == 2 && e.grade == JudgeGrade::JusticeCritical));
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
        }

        // Optional explicit mobile tolerance (`tol = 1`): upper row of lane 3 AND lower row of lane 8 hit lane 4..8.
        {
            let notes = vec![
                make_note(1, NoteKind::Tap, 1000.0, 1000.0, 4, 4, vec![], vec![]),
                make_note(2, NoteKind::Tap, 2000.0, 2000.0, 4, 4, vec![], vec![]),
            ];
            let cfg = JudgeConfig {
                lane_tolerance_half_units: 1,
                ..JudgeConfig::default()
            };
            let mut sess = JudgeSession::new(make_chart(12.0, 2500.0, notes), cfg).unwrap();

            let o1 = sess.step(1000.0, 1u32 << (3 * 2), 0, 0);
            assert_eq!(o1.events.len(), 1);
            assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);
            sess.step(1200.0, 0, 0, 0);

            let o2 = sess.step(2000.0, 1u32 << (8 * 2 + 1), 0, 0);
            assert_eq!(o2.events.len(), 1);
            assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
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
        // 1. Stationary single-lane tap on Flick -> NEVER JCR; resolves at > +166.67ms to LATE ATTACK.
        {
            let notes = vec![make_note(1, NoteKind::Flick, 1000.0, 1000.0, 6, 4, vec![], vec![])];
            let mut sess = JudgeSession::new(make_chart(13.0, 1500.0, notes), JudgeConfig::default()).unwrap();
            let o1 = sess.step(1000.0, 1u32 << (7 * 2), 0, 0);
            assert!(o1.events.is_empty(), "stationary 1-lane tap must not award JCR");
            let o2 = sess.step(1050.0, 1u32 << (7 * 2), 0, 0);
            assert!(o2.events.is_empty(), "holding same single lane must not award JCR");
            let o3 = sess.step(1100.0, 0, 0, 0);
            assert!(o3.events.is_empty());
            let o4 = sess.step(1180.0, 0, 0, 0);
            assert_eq!(o4.events.len(), 1);
            assert_eq!(o4.events[0].grade, JudgeGrade::Attack);
            assert!(o4.events[0].is_late && !o4.events[0].is_fast);
            assert_eq!(sess.result().late_count, 1);
            assert_eq!(sess.result().fast_count, 0);
        }

        // 1b. Stationary 2-lane simultaneous press on Flick -> MUST NOT instant-clear (`max_cx - min_cx == 0`);
        //     resolves at timeout to LATE ATTACK!
        {
            let notes = vec![make_note(1, NoteKind::Flick, 1000.0, 1000.0, 6, 4, vec![], vec![])];
            let mut sess = JudgeSession::new(make_chart(13.0, 1500.0, notes), JudgeConfig::default()).unwrap();
            let two_lanes = lane_mask32(6.0, 2.0, 0);
            assert!(sess.step(1000.0, two_lanes, 0, 0).events.is_empty(), "single-frame 2-lane press must not instant-clear Flick");
            assert!(sess.step(1020.0, two_lanes, 0, 0).events.is_empty(), "stationary 2-lane hold has 0 centroid displacement");
            assert!(sess.step(1080.0, 0, 0, 0).events.is_empty());
            let o = sess.step(1180.0, 0, 0, 0);
            assert_eq!(o.events.len(), 1);
            assert_eq!(o.events[0].grade, JudgeGrade::Attack);
            assert!(o.events[0].is_late);
        }

        // 2. Early cross-frame swipe at -125ms -> -120ms held into [-83.33, +83.33] -> JCR with zero FAST/LATE;
        //    Early cross-frame swipe lifted at -100ms -> FAST JUSTICE (never FAST ATTACK);
        //    Late swipe at +120ms -> LATE JUSTICE; Untouched -> MISS.
        {
            let notes = vec![
                make_note(1, NoteKind::Flick, 1000.0, 1000.0, 4, 4, vec![], vec![]),
                make_note(2, NoteKind::Flick, 2000.0, 2000.0, 4, 4, vec![], vec![]),
                make_note(3, NoteKind::Flick, 3000.0, 3000.0, 4, 4, vec![], vec![]),
                make_note(4, NoteKind::Flick, 4000.0, 4000.0, 4, 4, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(13.0, 4500.0, notes), JudgeConfig::default()).unwrap();

            // Flick 1: early cross-frame swipe (`lane 4` -> `lane 5`, disp=1.0) held into -50ms -> JCR (zero FAST/LATE)
            assert!(sess.step(875.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            assert!(sess.step(885.0, 1u32 << (5 * 2), 0, 0).events.is_empty());
            let o1 = sess.step(950.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(o1.events.len(), 1);
            assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);
            assert!(!o1.events[0].is_fast && !o1.events[0].is_late);
            sess.step(1100.0, 0, 0, 0);

            // Flick 2: early cross-frame swipe (`lane 4` -> `lane 5`), lifted completely at -100ms -> FAST JUSTICE
            assert!(sess.step(1875.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            assert!(sess.step(1885.0, 1u32 << (5 * 2), 0, 0).events.is_empty());
            let o2 = sess.step(1900.0, 0, 0, 0);
            assert_eq!(o2.events.len(), 1);
            assert_eq!(o2.events[0].grade, JudgeGrade::Justice);
            assert!(o2.events[0].is_fast && !o2.events[0].is_late);

            // Flick 3: touch at +100ms (`lane 5`), slide to `lane 6` at +120ms (disp=1.0) -> LATE JUSTICE
            assert!(sess.step(3100.0, 1u32 << (5 * 2), 0, 0).events.is_empty());
            let o3 = sess.step(3120.0, 1u32 << (6 * 2), 0, 0);
            assert_eq!(o3.events.len(), 1);
            assert_eq!(o3.events[0].grade, JudgeGrade::Justice);
            assert!(o3.events[0].is_late && !o3.events[0].is_fast);
            sess.step(3200.0, 0, 0, 0);

            // Flick 4: untouched past +166.67ms -> MISS
            let o4 = sess.step(4200.0, 0, 0, 0);
            assert_eq!(o4.events.len(), 1);
            assert_eq!(o4.events[0].grade, JudgeGrade::Miss);
        }

        // 3. Outer-edge escape (`0x00c448db..0x00c44943`): lane 0 -> -0.5 and lane 15 -> 16.5!
        {
            let notes = vec![
                make_note(1, NoteKind::Flick, 1000.0, 1000.0, 0, 1, vec![], vec![]),
                make_note(2, NoteKind::Flick, 2000.0, 2000.0, 15, 1, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(13.0, 2500.0, notes), JudgeConfig::default()).unwrap();
            // Left outer edge: touch lane 0 (cx=0.5), slide off left edge (active=0 -> cx=-0.5, disp=1.0) -> JC!
            assert!(sess.step(1000.0, 1u32 << 0, 0, 0).events.is_empty());
            let ol = sess.step(1010.0, 0, 0, 0);
            assert_eq!(ol.events.len(), 1);
            assert_eq!(ol.events[0].note_id, 1);
            assert_eq!(ol.events[0].grade, JudgeGrade::JusticeCritical);

            // Right outer edge: touch lane 15 (cx=15.5), slide off right edge (active=0 -> cx=16.5, disp=1.0) -> JC!
            assert!(sess.step(2000.0, 1u32 << (15 * 2), 0, 0).events.is_empty());
            let or = sess.step(2010.0, 0, 0, 0);
            assert_eq!(or.events.len(), 1);
            assert_eq!(or.events[0].note_id, 2);
            assert_eq!(or.events[0].grade, JudgeGrade::JusticeCritical);
        }

        // 4. Overlapping Tap + Flick chord (CUT=0 on Flick must NEVER steal rising bits from Tap!)
        {
            let notes = vec![
                make_note(1, NoteKind::Flick, 1000.0, 1000.0, 4, 4, vec![], vec![]),
                make_note(2, NoteKind::Tap, 1000.0, 1000.0, 4, 4, vec![], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(13.0, 1500.0, notes), JudgeConfig::default()).unwrap();
            // Frame 1: touch lane 4 -> hits Tap immediately (JC) & arms Flick Stage 1
            let o1 = sess.step(1000.0, 1u32 << (4 * 2), 0, 0);
            assert_eq!(o1.events.len(), 1);
            assert_eq!(o1.events[0].note_id, 2);
            assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);
            // Frame 2: slide to lane 5 -> completes Flick Stage 2 (JC)
            let o2 = sess.step(1010.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(o2.events.len(), 1);
            assert_eq!(o2.events[0].note_id, 1);
            assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
        }
    }

    #[test]
    fn p0_4_keep_and_airhold_four_tier_grading_and_late_recatch() {
        // Ground Hold [KEEP]: 50ms JCR / 100ms JUS / 150ms ATK / >150ms MIS, OFFSET=-8.333ms
        {
            // Release 30ms before eff_tick (1991.67) -> JCR (no 0ms instant-MISS!)
            // Release 75ms before eff_tick (2991.67) -> JUS at timeout
            // Release 125ms before eff_tick (3991.67) -> ATK at timeout
            // Release 180ms before eff_tick (4991.67) -> MIS at timeout
            let notes = vec![
                make_note(1, NoteKind::Hold, 1500.0, 2000.0, 0, 4, vec![1500.0, 2000.0], vec![]),
                make_note(2, NoteKind::Hold, 2500.0, 3000.0, 0, 4, vec![2500.0, 3000.0], vec![]),
                make_note(3, NoteKind::Hold, 3500.0, 4000.0, 0, 4, vec![3500.0, 4000.0], vec![]),
                make_note(4, NoteKind::Hold, 4500.0, 5000.0, 0, 4, vec![4500.0, 5000.0], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(13.0, 5500.0, notes), JudgeConfig::default()).unwrap();
            let mask = lane_mask32(0.0, 4.0, 0);

            // Hold 1: hit head at 1500, hold to 1965 (~26.7ms before eff_tick 1991.67), lift -> JCR!
            sess.step(1500.0, mask, 0, 0);
            sess.step(1965.0, mask, 0, 0);
            let o1 = sess.step(1995.0, 0, 0, 0);
            assert_eq!(o1.events.len(), 1);
            assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);

            // Hold 2: hit head at 2500, hold to 2915 (~76.7ms before eff_tick 2991.67), lift -> JUS at timeout!
            sess.step(2500.0, mask, 0, 0);
            sess.step(2915.0, mask, 0, 0);
            assert!(sess.step(3000.0, 0, 0, 0).events.is_empty());
            let o2 = sess.step(3150.0, 0, 0, 0);
            assert_eq!(o2.events.len(), 1);
            assert_eq!(o2.events[0].grade, JudgeGrade::Justice);

            // Hold 3: hit head at 3500, hold to 3865 (~126.7ms before eff_tick 3991.67), lift -> ATK at timeout!
            sess.step(3500.0, mask, 0, 0);
            sess.step(3865.0, mask, 0, 0);
            let o3 = sess.step(4150.0, 0, 0, 0);
            assert_eq!(o3.events.len(), 1);
            assert_eq!(o3.events[0].grade, JudgeGrade::Attack);

            // Hold 4: hit head at 4500, hold to 4800 (~191.7ms before eff_tick 4991.67), lift -> MIS at timeout!
            sess.step(4500.0, mask, 0, 0);
            sess.step(4800.0, mask, 0, 0);
            let o4 = sess.step(5150.0, 0, 0, 0);
            assert_eq!(o4.events.len(), 1);
            assert_eq!(o4.events[0].grade, JudgeGrade::Miss);

            // Sustain ticks MUST NEVER increment fast_count or late_count!
            let res = sess.result();
            assert_eq!(res.fast_count, 0);
            assert_eq!(res.late_count, 0);
        }

        // Ground Hold late re-catch (+75ms -> JUS, +125ms -> ATK) & AirHold [AIRHOLD] (200/400/600ms)
        {
            let notes = vec![
                make_note(1, NoteKind::Hold, 1000.0, 2000.0, 0, 4, vec![1000.0, 1500.0, 2000.0], vec![]),
                make_note(2, NoteKind::AirHold, 3000.0, 5000.0, 0, 16, vec![3500.0, 4500.0], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(13.0, 5500.0, notes), JudgeConfig::default()).unwrap();
            let mask = lane_mask32(0.0, 4.0, 0);

            // Miss Hold head (1000ms) -> timeout at 1110ms
            let m = sess.step(1110.0, 0, 0, 0);
            assert_eq!(m.events[0].grade, JudgeGrade::Miss);
            // Late re-catch tick 1 (1500, eff=1491.67) at 1565 (+73.3ms -> JUS)
            let rc1 = sess.step(1565.0, mask, 0, 0);
            assert_eq!(rc1.events.len(), 1);
            assert_eq!(rc1.events[0].grade, JudgeGrade::Justice);
            // Lift and late re-catch tick 2 (2000, eff=1991.67) at 2115 (+123.3ms -> ATK)
            sess.step(1700.0, 0, 0, 0);
            let rc2 = sess.step(2115.0, mask, 0, 0);
            assert_eq!(rc2.events.len(), 1);
            assert_eq!(rc2.events[0].grade, JudgeGrade::Attack);

            // AirHold tick 1 (3500, eff=3491.67): hand held at 3200 (~291.7ms before -> JUS at timeout 4100)
            sess.step(3200.0, 0, 0b00_1111, 0);
            let ah1 = sess.step(4100.0, 0, 0, 0);
            assert_eq!(ah1.events.len(), 1);
            assert_eq!(ah1.events[0].grade, JudgeGrade::Justice);

            // AirHold tick 2 (4500, eff=4491.67): late re-catch at 4950 (+458.3ms -> ATK)
            let ah2 = sess.step(4950.0, 0, 0b00_1111, 0);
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
        let playable_ald = make_note(2, NoteKind::AirCrush, 2000.0, 3000.0, 0, 4, vec![2000.0, 3000.0], vec![]);
        let mut sess = JudgeSession::new(make_chart(13.0, 3500.0, vec![deco_ald, playable_ald]), JudgeConfig::default()).unwrap();
        // Decorative ALD = 0 units; playable ALD = 2 units.
        assert_eq!(sess.total_notes(), 2);

        // Early catch at -240ms (inside [-266.667, +266.667]!) -> JCR!
        let o1 = sess.step(1760.0, 0, 0b00_0100, 0);
        assert_eq!(o1.events.len(), 1);
        assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(!o1.events[0].is_fast && !o1.events[0].is_late);

        // Late catch at +240ms -> JCR!
        sess.step(2500.0, 0, 0, 0);
        let o2 = sess.step(3240.0, 0, 0b00_0100, 0);
        assert_eq!(o2.events.len(), 1);
        assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
        assert_eq!(sess.result().score, 1_010_000);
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

        // 4. Authentic `[SLIDE.01..03]` (`+0.9` / `±0.45`) vs `[SLIDE.04..16]` (`+0.0` exact) body width:
        {
            let notes = vec![
                make_note(1, NoteKind::Slide, 1000.0, 1500.0, 4, 2, vec![1000.0, 1500.0], vec![]),
                make_note(2, NoteKind::Slide, 2000.0, 2500.0, 4, 4, vec![2000.0, 2500.0], vec![]),
            ];
            let mut sess = JudgeSession::new(make_chart(14.0, 3000.0, notes), JudgeConfig::default()).unwrap();
            // Slide 1 (width=2 <= 3): head requires exact lane 4..5, body tick at 1500ms accepts lane 3 (`4 - 0.45 = 3.55`)!
            assert_eq!(sess.step(1000.0, 1u32 << (4 * 2), 0, 0).events[0].grade, JudgeGrade::JusticeCritical);
            let s1_tick = sess.step(1500.0, 1u32 << (3 * 2), 0, 0);
            assert_eq!(s1_tick.events.len(), 1);
            assert_eq!(s1_tick.events[0].grade, JudgeGrade::JusticeCritical);

            sess.step(1700.0, 0, 0, 0);
            // Slide 2 (width=4 >= 4): head on lane 4..7, body tick at 2500ms MUST NOT accept neighbor lane 3!
            assert_eq!(sess.step(2000.0, 1u32 << (4 * 2), 0, 0).events[0].grade, JudgeGrade::JusticeCritical);
            sess.step(2200.0, 1u32 << (3 * 2), 0, 0);
            assert!(sess.step(2500.0, 1u32 << (3 * 2), 0, 0).events.is_empty());
            let s2_miss = sess.step(2700.0, 1u32 << (3 * 2), 0, 0);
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
}
