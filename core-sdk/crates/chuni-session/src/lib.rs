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
        // GV-5: [TAP.HARD] JCR=33.333333, JUS=66.666667, ATK=83.333333, MIS=83.333333
        assert!((cfg.tap.justice_critical - 2.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.tap.justice - 4.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.tap.attack - 5.0 * FRAME_MS).abs() < 1e-6);
        assert!((cfg.tap.miss - 5.0 * FRAME_MS).abs() < 1e-6);
        // [EXT.HARD]: JCR=5f (83.333333ms)
        assert!((cfg.ex_tap.justice_critical - 5.0 * FRAME_MS).abs() < 1e-6);
        // GV-5: [KEEP] JCR=50.0, JUS=100.0, ATK=150.0
        assert!((cfg.hold.justice_critical - 50.0).abs() < 1e-6);
        assert!((cfg.hold.justice - 100.0).abs() < 1e-6);
        assert!((cfg.hold.attack - 150.0).abs() < 1e-6);
        // [MINE]: 2.1 frames = 35.0ms
        assert!((cfg.mine.miss - 35.0).abs() < 1e-6);
        // [AIR.ACTION]: JCR=6f (100ms), JUS=11f (183.333ms), ATK=16f (266.667ms)
        assert!((cfg.air_action.justice_critical - 100.0).abs() < 1e-6);
        assert!((cfg.air_action.attack - 16.0 * FRAME_MS).abs() < 1e-6);

        // Easy profile check
        let easy_cfg = detailed.to_judge_config_for_difficulty(0);
        assert!((easy_cfg.tap.attack - 6.0 * FRAME_MS).abs() < 1e-6);
        assert!((easy_cfg.ex_tap.justice_critical - 6.0 * FRAME_MS).abs() < 1e-6);

        // GV-5: lane_mask32 spatial bitmask golden vectors
        assert_eq!(lane_mask32(4.0, 4.0, 0), 0x0000_FF00);
        assert_eq!(lane_mask32(4.0, 4.0, 1), 0x0001_FF80);
        assert_eq!(lane_mask32(0.0, 2.0, 2), 0x0000_003F);
        assert_eq!(lane_mask32(14.0, 2.0, 1), 0xF800_0000);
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

        // Hit ExTap 50ms late -> still JusticeCritical!
        let o2 = sess.step(1550.0, lane_mask32(4.0, 4.0, 0), 0, 0);
        assert_eq!(o2.events.len(), 1);
        assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
        assert!(o2.events[0].is_late);

        // Release
        sess.step(1700.0, 0, 0, 0);

        // Hit Flick at 2000ms
        let o3 = sess.step(2000.0, lane_mask32(8.0, 4.0, 0), 0, 0);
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
                vec![3500.0, 3750.0, 4000.0],
                vec![],
            ),
            make_note(13, NoteKind::AirAction, 3750.0, 3750.0, 0, 16, vec![], vec![]),
            make_note(14, NoteKind::AirCrush, 4200.0, 4200.0, 0, 16, vec![4200.0], vec![]),
            visual_ald,
        ];

        let chart = make_chart(14.0, 5000.0, notes);
        let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();
        // Slide: 3; ExHold: 3; AirHold: 3; AirAction: 1; AirCrush(1 tick): 1; visual ALD(0): 0 => 11
        assert_eq!(sess.total_notes(), 11);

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

        // ExHold head hit 50ms late -> promoted to JusticeCritical!
        let hold_mask = lane_mask32(2.0, 4.0, 0);
        let h1 = sess.step(2550.0, hold_mask, 0, 0);
        assert_eq!(h1.events.len(), 1);
        assert_eq!(h1.events[0].grade, JudgeGrade::JusticeCritical);
        assert_eq!(sess.step(2750.0, hold_mask, 0, 0).events.len(), 1);
        assert_eq!(sess.step(3000.0, hold_mask, 0, 0).events.len(), 1);

        sess.step(3200.0, 0, 0, 0);

        // AirHold head at 3500
        let a1 = sess.step(3500.0, 0, 0b00_1111, 0);
        assert_eq!(a1.events.len(), 1);
        assert_eq!(a1.events[0].grade, JudgeGrade::JusticeCritical);

        // AirHold tick + AirAction at 3750 with wave down
        let a2 = sess.step(3750.0, 0, 0b00_0011, -1);
        assert_eq!(a2.events.len(), 2);
        assert!(a2.events.iter().all(|e| e.grade == JudgeGrade::JusticeCritical));

        // AirHold end tick at 4000
        let a3 = sess.step(4000.0, 0, 0b00_0011, 0);
        assert_eq!(a3.events.len(), 1);

        // AirCrush at 4200
        let a4 = sess.step(4200.0, 0, 0b00_0100, 0);
        assert_eq!(a4.events.len(), 1);
        assert_eq!(a4.events[0].grade, JudgeGrade::JusticeCritical);

        let res = sess.result();
        assert_eq!(res.score, 1_010_000);
        assert_eq!(res.justice_critical, 11);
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
    fn protection2_anti_roll_in_and_post_hit_early_attack_lockout() {
        // Layer 2A: Lateral slide-in from lane 4 -> lane 5 at -85ms does NOT trigger FAST ATTACK!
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

            // Hold lane 4 first
            sess.step(850.0, 1u32 << (4 * 2), 0, 0);
            // Slide laterally onto lane 5 at t=915ms (-85ms, FAST ATTACK band)
            let o1 = sess.step(915.0, (1u32 << (4 * 2)) | (1u32 << (5 * 2)), 0, 0);
            assert!(o1.events.is_empty(), "lateral slide-in must not trigger FAST ATTACK");
            // Lift and tap cleanly at t=1000ms -> JC!
            sess.step(950.0, 0, 0, 0);
            let o2 = sess.step(1000.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(o2.events.len(), 1);
            assert_eq!(o2.events[0].grade, JudgeGrade::JusticeCritical);
        }

        // Layer 2B: Post-hit 66.67ms early-Attack lockout on same/neighbor lane
        {
            let notes = vec![
                make_note(1, NoteKind::Tap, 500.0, 500.0, 5, 1, vec![], vec![]),
                make_note(2, NoteKind::Tap, 625.0, 625.0, 5, 1, vec![], vec![]),
            ];
            let chart = make_chart(14.0, 1000.0, notes);
            let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();

            // Hit note 1 at t=500ms -> JC
            let o1 = sess.step(500.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(o1.events.len(), 1);
            assert_eq!(o1.events[0].grade, JudgeGrade::JusticeCritical);
            // Release at 520ms
            sess.step(520.0, 0, 0, 0);
            // Finger bounce at t=540ms (40ms <= 66.67ms after note 1, -85ms early for note 2)
            let o2 = sess.step(540.0, 1u32 << (5 * 2), 0, 0);
            assert!(o2.events.is_empty(), "post-hit finger bounce must not trigger FAST ATTACK");
            // Release at 560ms, then tap cleanly at 625ms -> JC!
            sess.step(560.0, 0, 0, 0);
            let o3 = sess.step(625.0, 1u32 << (5 * 2), 0, 0);
            assert_eq!(o3.events.len(), 1);
            assert_eq!(o3.events[0].note_id, 2);
            assert_eq!(o3.events[0].grade, JudgeGrade::JusticeCritical);
        }

        // Simultaneous chord (|dt| <= 1ms) MUST NOT be blocked by Layer 2B even at -85ms!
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
        // Part A: Tight Mine window [-16.67ms, +33.33ms]
        {
            let notes = vec![make_note(
                1,
                NoteKind::Mine,
                1000.0,
                1000.0,
                4,
                2,
                vec![],
                vec![],
            )];
            let chart = make_chart(13.0, 1500.0, notes);
            let mut sess = JudgeSession::new(chart, JudgeConfig::default()).unwrap();

            // Touched at -100ms -> NO MISS
            assert!(sess.step(900.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            // Touched at -25ms (outside -16.67ms!) -> NO MISS
            assert!(sess.step(975.0, 1u32 << (4 * 2), 0, 0).events.is_empty());
            // Touched at 0ms (inside [-16.67, +33.33]) -> MISS!
            let o = sess.step(1000.0, 1u32 << (4 * 2), 0, 0);
            assert_eq!(o.events.len(), 1);
            assert_eq!(o.events[0].note_id, 1);
            assert_eq!(o.events[0].grade, JudgeGrade::Miss);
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
}
