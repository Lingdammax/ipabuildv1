use super::*;
use std::path::Path;

#[test]
fn test_decode_utf8_bom_and_shift_jis() {
    let utf8_bom = [
        &[0xEF, 0xBB, 0xBF][..],
        b"VERSION\t1.08.00\t1.08.00\nCREATOR\tTest\nBPM_DEF\t120\t120\t120\t120\nMET_DEF\t4\t4\nRESOLUTION\t384\nTAP\t1\t0\t0\t4\n",
    ]
    .concat();
    let chart = parse_and_compile_c2s(&utf8_bom, 100, 3, 13.5, &ChartCompileOpts::default())
        .expect("utf8-bom chart should compile");
    assert_eq!(chart.meta.music_id, 100);
    assert_eq!(chart.meta.diff_idx, 3);
    assert!((chart.meta.constant - 13.5).abs() < 1e-9);
    assert_eq!(chart.notes.len(), 1);
    assert_eq!(chart.meta.total_judge_count, 1);

    // Shift-JIS encoded creator name ("テスト" in Shift-JIS = 0x83 0x65 0x83 0x58 0x83 0x67)
    let mut sjis_bytes = Vec::new();
    sjis_bytes.extend_from_slice(b"VERSION\t1.01.00\t1.01.00\r\nCREATOR\t");
    sjis_bytes.extend_from_slice(&[0x83, 0x65, 0x83, 0x58, 0x83, 0x67]);
    sjis_bytes.extend_from_slice(b"\r\nBPM_DEF\t150\t150\t150\t150\r\nMET_DEF\t4\t4\r\nRESOLUTION\t384\r\nTAP\t1\t0\t4\t4\r\n");
    let chart_sjis = parse_and_compile_c2s(&sjis_bytes, 200, 0, 5.0, &ChartCompileOpts::default())
        .expect("shift-jis chart should compile");
    assert_eq!(chart_sjis.meta.creator, "テスト");
    assert_eq!(chart_sjis.notes.len(), 1);
}

#[test]
fn test_tolerant_parser_unknown_opcodes_and_comments() {
    let raw = r#"
# comment line
// another comment
VERSION	1.08.00	1.08.00
BPM_DEF	120.0	120.0	120.0	120.0
MET_DEF	4	4
RESOLUTION	384
FUTURE_OP	1	2	3	4
TAP	1	0	0	4
BAD_TAP_ONLY_TWO	1
"#;
    let chart = compile_c2s(raw, 1, 0, 1.0, &ChartCompileOpts::default()).unwrap();
    assert_eq!(chart.notes.len(), 1);
    assert!(chart.warnings.iter().any(|w| w.contains("FUTURE_OP")));
    assert!(chart.warnings.iter().any(|w| w.contains("BAD_TAP_ONLY_TWO")));
}

#[test]
fn test_multi_segment_met_and_bpm_integration() {
    // In CHUNITHM .c2s, abs_tick = measure * RESOLUTION + tick (384 per measure index),
    // while MET controls barline intervals (MET meas tick den num).
    // Measure 0..2 (ticks 0..768) at 120 BPM => 8 beats * 500 ms = 4000.0 ms
    //   tick 384 => 2000.0 ms
    //   tick 768 => 4000.0 ms (BPM changes to 240 here: 250 ms/beat)
    // Measure 2..3 (ticks 768..1152) at 240 BPM => 4 beats * 250 ms = +1000.0 ms => 5000.0 ms
    // Measure 3 tick 96 (tick 1248): +1 beat at 240 BPM = 5250.0 ms (BPM changes to 180 here)
    // Measure 3 tick 192 (tick 1344): +1 beat at 180 BPM = 5250.0 + 333.333333333 ms
    let raw = "\
VERSION\t1.08.00\t1.08.00
BPM_DEF\t120.0\t120.0\t240.0\t120.0
MET_DEF\t4\t4
RESOLUTION\t384
BPM\t0\t0\t120.0
MET\t0\t0\t4\t4
MET\t1\t0\t4\t3
MET\t2\t0\t8\t7
BPM\t2\t0\t240.0
MET\t3\t0\t4\t4
BPM\t3\t96\t180.0
SFL\t1\t0\t288\t0.0
STP\t2\t0\t96
SLP\t2\t96\t96\t2.0\t0
DCM\t3\t0\t1\t1.5
TAP\t1\t0\t0\t4
TAP\t2\t0\t4\t4
TAP\t3\t0\t8\t4
TAP\t3\t192\t12\t4
";
    let chart = compile_c2s(raw, 42, 3, 14.0, &ChartCompileOpts::default()).unwrap();
    assert_eq!(chart.warnings.len(), 0);
    assert_eq!(chart.meter_segments.len(), 4);
    assert_eq!(chart.meter_segments[1].denominator, 4);
    assert_eq!(chart.meter_segments[1].numerator, 3);
    assert_eq!(chart.meter_segments[2].denominator, 8);
    assert_eq!(chart.meter_segments[2].numerator, 7);
    // SFL + STP + SLP (DCM is per-note Donkama, NOT a timeline speed_event!)
    assert_eq!(chart.speed_events.len(), 3);
    assert_eq!(chart.notes.len(), 4);
    assert!((chart.notes[0].scroll_speed - 1.0).abs() < 1e-9);
    assert!((chart.notes[2].scroll_speed - 1.5).abs() < 1e-9);
    assert!((chart.notes[3].scroll_speed - 1.0).abs() < 1e-9);

    // Visual speed events (SFL/STP/DCM) MUST NOT alter audio/judge timestamps!
    assert_eq!(chart.notes[0].abs_tick, 384);
    assert!((chart.notes[0].time_ms - 2000.0).abs() < 1e-9);

    assert_eq!(chart.notes[1].abs_tick, 768);
    assert!((chart.notes[1].time_ms - 4000.0).abs() < 1e-9);

    assert_eq!(chart.notes[2].abs_tick, 1152);
    assert!((chart.notes[2].time_ms - 5000.0).abs() < 1e-9);

    assert_eq!(chart.notes[3].abs_tick, 1344);
    let expected_ms = 5000.0 + 250.0 + (60_000.0 / 180.0);
    assert!((chart.notes[3].time_ms - expected_ms).abs() < 1e-9);
}

#[test]
fn test_progjudge_step_density_across_bpms() {
    // Authentic `0x011fa3f0` `fold_step(bpm, PROGJUDGE_BPM)`:
    // base=384, halves while `bpm < progjudge_bpm * 4.0` (ignores PROGJUDGE_AER & RESOLUTION).
    assert_eq!(fold_step(110.0, 240.0), 24);
    assert_eq!(fold_step(120.0, 240.0), 48);
    assert_eq!(fold_step(170.0, 240.0), 48);
    assert_eq!(fold_step(239.9, 240.0), 48);
    assert_eq!(fold_step(240.0, 240.0), 96);
    assert_eq!(fold_step(300.0, 240.0), 96);
    assert_eq!(fold_step(500.0, 240.0), 192);
    assert_eq!(fold_step(960.0, 240.0), 384);
    assert_eq!(fold_step(2000.0, 240.0), 384);

    assert_eq!(compute_progjudge_step_ticks(110.0, 240.0, 0.999, 384), 24);
    assert_eq!(compute_progjudge_step_ticks(120.0, 240.0, 0.0, 192), 48);
    assert_eq!(compute_progjudge_step_ticks(170.0, 240.0, 0.999, 384), 48);
    assert_eq!(compute_progjudge_step_ticks(239.9, 240.0, 0.999, 384), 48);
    assert_eq!(compute_progjudge_step_ticks(240.0, 240.0, 0.999, 384), 96);
    assert_eq!(compute_progjudge_step_ticks(300.0, 240.0, 0.999, 384), 96);
    assert_eq!(compute_progjudge_step_ticks(500.0, 240.0, 0.999, 384), 192);
}

#[test]
fn test_slide_curve_chaining_and_air_parent_links() {
    let raw = "\
VERSION\t1.11.00\t1.11.00
BPM_DEF\t170.0\t170.0\t170.0\t170.0
MET_DEF\t4\t4
RESOLUTION\t384
PROGJUDGE_BPM\t240.0
PROGJUDGE_AER\t0.999
BPM\t0\t0\t170.0
MET\t0\t0\t4\t4
SLC\t1\t0\t0\t4\t96\t4\t4\tSLD
SLC\t1\t96\t4\t4\t96\t8\t4\tSLD
SLD\t1\t192\t8\t4\t96\t12\t4\tSLD
AUR\t1\t288\t12\t4\tSLD\tDEF
MNE\t2\t0\t6\t4
";
    let opts = ChartCompileOpts {
        curve_subdivisions: 4,
        ..Default::default()
    };
    let chart = compile_c2s(raw, 7, 3, 13.0, &opts).unwrap();
    assert_eq!(chart.warnings.len(), 0);

    // 3 slide segments chained into 1 Slide + 1 AUR + 1 MNE = 3 notes
    assert_eq!(chart.notes.len(), 3);
    let slide = chart.notes.iter().find(|n| n.kind == NoteKind::Slide).unwrap();
    assert_eq!(slide.abs_tick, 384);
    assert_eq!(slide.end_abs_tick, 384 + 288);
    // Authentic `SlidePreCalc`: strictly piecewise-linear (3 segments -> 4 knots, zero Catmull-Rom).
    assert_eq!(slide.path.len(), 4);
    assert!(slide.path.iter().any(|p| p.is_curve));
    // Slide dur 288 at step 48 with tail AUR attached (`PROGJUDGE_AER = 0.999`, margin = 47):
    // prog_judge_ticks = [432(T), 480(T), 528(T), 576(T), 624(T), 672(F)] -> 1 head + 5 body = 6 units!
    assert_eq!(slide.prog_judge_ticks.len(), 6);
    assert!(!slide.prog_judge_ticks.last().unwrap().is_judge);
    assert_eq!(slide.prog_judge_ticks.last().unwrap().kind, 4);
    assert_eq!(slide.judge_ticks_ms.len(), 6);

    let air = chart.notes.iter().find(|n| n.kind == NoteKind::AirUpRight).unwrap();
    assert_eq!(air.parent_id, Some(slide.id));
    assert_eq!(air.air_parent_kind, Some(NoteKind::Slide));

    // Mine contributes +1 judge unit: 6 (slide) + 1 (air) + 1 (mine) = 8
    assert_eq!(chart.meta.total_judge_count, 8);
}

#[test]
fn test_mirror_and_offset_opts_and_serde() {
    let opts = ChartCompileOpts {
        offset_ms: 25.0,
        mirror: true,
        curve_subdivisions: 6,
        override_progjudge_bpm: None,
        override_progjudge_aer: None,
    };
    let json = serde_json::to_string(&opts).unwrap();
    let roundtrip: ChartCompileOpts = serde_json::from_str(&json).unwrap();
    assert!((roundtrip.offset_ms - 25.0).abs() < 1e-9);
    assert!(roundtrip.mirror);
    assert_eq!(roundtrip.curve_subdivisions, 6);

    let raw = "\
BPM_DEF\t120\t120\t120\t120
MET_DEF\t4\t4
RESOLUTION\t384
TAP\t1\t0\t0\t4
AUL\t1\t0\t0\t4\tTAP
";
    let chart = compile_c2s(raw, 1, 0, 1.0, &roundtrip).unwrap();
    let tap = chart.notes.iter().find(|n| n.kind == NoteKind::Tap).unwrap();
    assert_eq!(tap.lane, 12); // 16 - 0 - 4 = 12
    assert!((tap.time_ms - 2025.0).abs() < 1e-9);
    let air = chart.notes.iter().find(|n| n.kind == NoteKind::AirUpRight).unwrap();
    assert_eq!(air.lane, 12);
}

#[test]
fn test_real_corpus_exact_verification_0003_and_aleph0() {
    let c0003 = Path::new(r"E:\Game\mate\data\A000\music\music0003\0003_00.c2s");
    if !c0003.exists() {
        return; // Skip gracefully on environments without local game data
    }

    // 1. Verify 0003_00.c2s exact match against official footer T_JUDGE_ALL=333, T_FIRST_MSEC=7058, T_FINAL_MSEC=125647
    let bytes = std::fs::read(c0003).unwrap();
    let chart = parse_and_compile_c2s(&bytes, 3, 0, 3.0, &ChartCompileOpts::default()).unwrap();
    assert!(chart.warnings.is_empty(), "unexpected warnings: {:?}", chart.warnings);
    assert_eq!(chart.meta.total_judge_count, 333);
    assert!((chart.notes[0].time_ms.floor() - 7058.0).abs() <= 1.0);
    assert!((chart.meta.duration_ms.floor() - 125647.0).abs() <= 1.0);

    // 2. Verify Aleph-0 Ultima (0428_04.c2s: 155 BPM changes, 38 MET changes, 176 SFL events)
    let aleph0 = Path::new(r"E:\Game\mate\data\A000\music\music0428\0428_04.c2s");
    if aleph0.exists() {
        let bytes = std::fs::read(aleph0).unwrap();
        let raw_str = std::str::from_utf8(&bytes).unwrap();
        let parsed = parse_c2s(raw_str);
        let chart = compile_raw_chart(&parsed, 428, 4, 15.0, &ChartCompileOpts::default());
        assert!(chart.warnings.is_empty(), "Aleph-0 warnings: {:?}", chart.warnings);
        assert_eq!(chart.bpm_segments.len(), 155);
        assert_eq!(chart.meter_segments.len(), 38);
        assert_eq!(chart.speed_events.len(), 176);

        let expected_first = parsed.footer_stats["T_FIRST_MSEC"] as f64;
        let expected_final = parsed.footer_stats["T_FINAL_MSEC"] as f64;
        let actual_first = chart.notes.first().unwrap().time_ms;
        let actual_final = chart.meta.duration_ms;
        assert!(
            (actual_first - expected_first).abs() <= 2.0,
            "Aleph-0 first ms mismatch: actual={} expected={}",
            actual_first,
            expected_first
        );
        assert!(
            (actual_final - expected_final).abs() <= 2.0,
            "Aleph-0 final ms mismatch: actual={} expected={}",
            actual_final,
            expected_final
        );
    }
}

#[test]
fn test_real_corpus_complex_charts_zero_panic_zero_warning() {
    let candidates = [
        r"E:\Game\mate\data\A000\music\music0003\0003_04.c2s",
        r"E:\Game\mate\data\A000\music\music0006\0006_04.c2s",
        r"E:\Game\mate\data\A000\music\music0059\0059_04.c2s",
        r"E:\Game\mate\data\A000\music\music0167\0167_04.c2s",
        r"E:\Game\mate\bin\option\A900\music\music8001\8001_04.c2s",
        r"E:\Game\mate\bin\option\A900\music\music8086\8086_04.c2s",
        r"E:\Game\mate\bin\option\A900\music\music8206\8206_05.c2s",
    ];
    for p in candidates {
        let path = Path::new(p);
        if !path.exists() {
            continue;
        }
        let bytes = std::fs::read(path).unwrap();
        let chart = parse_and_compile_c2s(&bytes, 0, 4, 14.0, &ChartCompileOpts::default())
            .unwrap_or_else(|e| panic!("failed to compile {}: {}", p, e));
        assert!(
            chart.warnings.is_empty(),
            "unexpected warnings in {}: {:?}",
            p,
            chart.warnings
        );
        assert!(!chart.notes.is_empty(), "no notes in {}", p);
        assert!(chart.meta.duration_ms > 0.0, "zero duration in {}", p);
    }
}

#[test]
#[ignore]
fn test_real_corpus_all_8205_c2s_sweep() {
    let roots = [
        Path::new(r"E:\Game\mate\data\A000\music"),
        Path::new(r"E:\Game\mate\bin\option\A001\music"),
        Path::new(r"E:\Game\mate\bin\option\A900\music"),
    ];
    let mut files = Vec::new();
    for root in roots {
        if !root.exists() {
            continue;
        }
        for entry in std::fs::read_dir(root).unwrap() {
            let entry = entry.unwrap();
            let path = entry.path();
            if path.is_dir() {
                for sub in std::fs::read_dir(&path).unwrap() {
                    let sub_path = sub.unwrap().path();
                    if sub_path.extension().and_then(|e| e.to_str()) == Some("c2s") {
                        files.push(sub_path);
                    }
                }
            }
        }
    }

    assert!(!files.is_empty(), "no .c2s files found under E:/Game/mate");
    let opts = ChartCompileOpts::default();
    let mut total = 0usize;
    let mut warnings_total = 0usize;
    let mut timing_err_gt_5ms = 0usize;
    let mut exact_judge_matches = 0usize;
    let mut judge_checked = 0usize;
    let mut max_timing_err: f64 = 0.0;
    let mut worst_timing_file = String::new();
    let mut sample_judge_diffs: Vec<(String, u32, i64)> = Vec::new();

    for file in &files {
        let bytes = std::fs::read(file).unwrap();
        let (decoded, _, _) = decode_c2s_bytes(&bytes);
        let parsed = parse_c2s(&decoded);
        let tl = Timeline::build(&parsed);
        let chart = compile_raw_chart(&parsed, 0, 0, 0.0, &opts);
        total += 1;
        warnings_total += chart.warnings.len();

        // Soflan / SLA / SLP / DCM corpus-wide invariants:
        let expected_timeline_speed_count = parsed
            .speed_events
            .iter()
            .filter(|s| !s.opcode.eq_ignore_ascii_case("DCM") && !s.opcode.eq_ignore_ascii_case("DCS"))
            .count();
        assert_eq!(
            chart.speed_events.len(),
            expected_timeline_speed_count,
            "DCM/DCS contamination or dropped speed event in {}",
            file.display()
        );
        let raw_nonzero_slp = parsed
            .speed_events
            .iter()
            .filter(|s| s.group.unwrap_or(0) != 0)
            .count();
        let compiled_nonzero_slp = chart
            .speed_events
            .iter()
            .filter(|s| s.hi_speed_group != 0)
            .count();
        assert_eq!(
            compiled_nonzero_slp,
            raw_nonzero_slp,
            "SLP group != 0 dropped to group 0 in {}",
            file.display()
        );
        for n in &chart.notes {
            assert!(n.time_ms.is_finite() && n.end_time_ms.is_finite(), "non-finite time in {}", file.display());
            assert!(n.scroll_speed.is_finite(), "non-finite scroll_speed in {}", file.display());
            assert!(n.hi_speed_group >= 0, "negative hi_speed_group in {}", file.display());
            for pt in &n.path {
                assert!(pt.time_ms.is_finite() && pt.scroll_speed.is_finite(), "non-finite path pt in {}", file.display());
                assert!(pt.hi_speed_group >= 0, "negative path hi_speed_group in {}", file.display());
            }
        }
        let last_tick = chart.notes.iter().map(|n| n.end_abs_tick).max().unwrap_or(0);
        assert!(tl.visual_scroll_tick(last_tick).is_finite(), "non-finite Y_0 in {}", file.display());

        if let Some(&t_final) = parsed.footer_stats.get("T_FINAL_MSEC") {
            let err = (chart.meta.duration_ms - (t_final as f64)).abs();
            if err > max_timing_err {
                max_timing_err = err;
                worst_timing_file = format!(
                    "{} (calc={:.2}, official={})",
                    file.display(),
                    chart.meta.duration_ms,
                    t_final
                );
            }
            if err > 5.0 {
                timing_err_gt_5ms += 1;
            }
        }

        if let Some(&t_judge) = parsed.footer_stats.get("T_JUDGE_ALL") {
            judge_checked += 1;
            if chart.meta.total_judge_count as i64 == t_judge {
                exact_judge_matches += 1;
            } else if sample_judge_diffs.len() < 10 {
                sample_judge_diffs.push((
                    file.file_name().unwrap().to_string_lossy().into_owned(),
                    chart.meta.total_judge_count,
                    t_judge,
                ));
            }
        }
    }

    println!(
        "Corpus sweep: total={}, warnings={}, timing_err>5ms={}, max_timing_err={:.2}ms ({}), exact_judge={}/{}",
        total, warnings_total, timing_err_gt_5ms, max_timing_err, worst_timing_file, exact_judge_matches, judge_checked
    );
    if !sample_judge_diffs.is_empty() {
        println!("Sample judge diffs (file, calc, official): {:?}", sample_judge_diffs);
    }
    assert_eq!(warnings_total, 0, "expected 0 parse warnings across all {} charts", total);
}

#[test]
fn test_gv1_met_bpm_and_visual_scroll_integral() {
    let raw = "\
VERSION\t1.08.00\t1.08.00
BPM_DEF\t120.0\t120.0\t240.0\t120.0
MET_DEF\t4\t4
RESOLUTION\t384
BPM\t0\t0\t120.0
BPM\t2\t0\t240.0
BPM\t3\t96\t180.0
MET\t0\t0\t4\t4
MET\t1\t0\t4\t3
MET\t2\t0\t8\t7
MET\t3\t0\t4\t4
SFL\t1\t0\t288\t0.0
STP\t2\t0\t96
SLP\t2\t96\t96\t2.0\t0
DCM\t3\t0\t1\t2.5
TAP\t1\t0\t0\t4
TAP\t2\t0\t4\t4
TAP\t3\t0\t8\t4
TAP\t3\t192\t12\t4
";
    let parsed = parse_c2s(raw);
    let tl = Timeline::build(&parsed);
    let chart = compile_raw_chart(&parsed, 1, 3, 14.0, &ChartCompileOpts::default());

    assert_eq!(chart.notes[0].abs_tick, 384);
    assert!((chart.notes[0].time_ms - 2000.0).abs() < 1e-6);
    assert_eq!(chart.notes[1].abs_tick, 768);
    assert!((chart.notes[1].time_ms - 4000.0).abs() < 1e-6);
    assert_eq!(chart.notes[2].abs_tick, 1152);
    assert!((chart.notes[2].time_ms - 5000.0).abs() < 1e-6);
    assert!((chart.notes[2].scroll_speed - 2.5).abs() < 1e-9);
    assert_eq!(chart.notes[3].abs_tick, 1344);
    assert!((chart.notes[3].time_ms - (5250.0 + 1000.0 / 3.0)).abs() < 1e-6);
    assert!((chart.notes[3].scroll_speed - 1.0).abs() < 1e-9);

    // GV-1 visual scroll tick integral Y_0(t) (unaffected by DCM!)
    assert!((tl.visual_scroll_tick(0) - 0.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(384) - 384.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(672) - 384.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(768) - 480.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(864) - 480.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(960) - 672.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(1152) - 864.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(1344) - 1056.0).abs() < 1e-9);
}

#[test]
fn test_gv2_real_corpus_benchmarks_8206_05() {
    let p = Path::new(r"E:\Game\mate\bin\option\A900\music\music8206\8206_05.c2s");
    if !p.exists() {
        return;
    }
    let bytes = std::fs::read(p).unwrap();
    let chart = parse_and_compile_c2s(&bytes, 8206, 5, 0.0, &ChartCompileOpts::default()).unwrap();
    assert!(chart.warnings.is_empty());
    assert_eq!(chart.bpm_segments.len(), 18);
    assert_eq!(chart.meter_segments.len(), 3);
    assert_eq!(chart.speed_events.len(), 493);
    let first_ms = chart
        .notes
        .iter()
        .filter(|n| !n.judge_ticks_ms.is_empty())
        .map(|n| n.time_ms)
        .fold(f64::INFINITY, f64::min);
    assert!((first_ms - 16235.294118).abs() < 0.01, "first_ms={}", first_ms);
    assert!(
        (chart.meta.duration_ms - 173025.137868).abs() < 0.01,
        "duration_ms={}",
        chart.meta.duration_ms
    );
}

#[test]
fn test_gv3_progjudge_steps_and_long_note_ticks() {
    // GV-3 octave folding table at PROGJUDGE_BPM=240.0, PROGJUDGE_AER=0.999
    assert_eq!(compute_progjudge_step_ticks(55.0, 240.0, 0.999, 384), 12);
    assert_eq!(compute_progjudge_step_ticks(110.0, 240.0, 0.999, 384), 24);
    assert_eq!(compute_progjudge_step_ticks(120.0, 240.0, 0.999, 384), 48);
    assert_eq!(compute_progjudge_step_ticks(170.0, 240.0, 0.999, 384), 48);
    assert_eq!(compute_progjudge_step_ticks(240.0, 240.0, 0.999, 384), 96);
    assert_eq!(compute_progjudge_step_ticks(300.0, 240.0, 0.999, 384), 96);
    assert_eq!(compute_progjudge_step_ticks(500.0, 240.0, 0.999, 384), 192);
    assert_eq!(compute_progjudge_step_ticks(1360.0, 240.0, 0.999, 384), 384);

    // GV-3 long-note tick counts at BPM=170.0 (step=48)
    let raw = "\
BPM_DEF\t170.0\t170.0\t170.0\t170.0
MET_DEF\t4\t4
RESOLUTION\t384
PROGJUDGE_BPM\t240.0
PROGJUDGE_AER\t0.999
BPM\t0\t0\t170.0
HLD\t1\t0\t0\t4\t192
SLD\t2\t0\t0\t4\t192\t8\t4
SLD\t3\t0\t0\t4\t192\t8\t4
AUR\t3\t192\t8\t4\tSLD
ALD\t5\t0\t8\t2\t0\t1.0\t768\t9\t2\t1.0\tCYN
ALD\t12\t96\t13\t3\t6\t5.0\t2\t13\t3\t5.0\tNON
";
    let chart = compile_c2s(raw, 1, 0, 1.0, &ChartCompileOpts::default()).unwrap();
    let hld = chart.notes.iter().find(|n| n.kind == NoteKind::Hold).unwrap();
    // Authentic `0x011f2b50`: standalone Hold ALWAYS includes `kind=1, is_judge=true` tail tick!
    // Head(384) + prog_ground {432(0), 480(0), 528(0), 576(1)} => 5 judge ticks!
    assert_eq!(hld.prog_judge_ticks.len(), 4);
    assert_eq!(hld.prog_judge_ticks.last().unwrap().kind, 1);
    assert!(hld.prog_judge_ticks.last().unwrap().is_judge);
    assert_eq!(hld.judge_ticks_ms.len(), 5);

    let slides: Vec<&NoteEvent> = chart.notes.iter().filter(|n| n.kind == NoteKind::Slide).collect();
    assert_eq!(slides.len(), 2);
    assert_eq!(slides[0].judge_ticks_ms.len(), 5); // standalone SLD: head + {48, 96, 144, 192}
    assert_eq!(slides[1].judge_ticks_ms.len(), 4); // tail AUR attached: head + {48, 96, 144} (192 excluded by AER)
    assert!(!slides[1].prog_judge_ticks.last().unwrap().is_judge);

    let crushes: Vec<&NoteEvent> = chart.notes.iter().filter(|n| n.kind == NoteKind::AirCrush).collect();
    assert_eq!(crushes.len(), 2);
    assert_eq!(crushes[0].judge_ticks_ms.len(), 0); // density=0 visual-only
    assert_eq!(crushes[1].judge_ticks_ms.len(), 1); // density=6, dur=2 -> 1 unit

    // Total = 5 (HLD) + 5 (SLD) + 4 (SLD) + 1 (AUR) + 0 (ALD) + 1 (ALD) = 16
    assert_eq!(chart.meta.total_judge_count, 16);
}

#[test]
fn test_gv4_linear_slide_polyline_and_catmull_rom_export() {
    // Standalone catmull_rom math export check (kept for API compatibility)
    assert!((catmull_rom(0.0, 0.0, 4.0, 12.0, 0.5) - 1.5).abs() < 1e-9);
    assert!((catmull_rom(0.0, 4.0, 12.0, 12.0, 0.5) - 8.25).abs() < 1e-9);

    // Authentic `SlidePreCalc`: compiled SLC chain is strictly piecewise-linear (ZERO Catmull-Rom bulge!)
    let raw = "\
BPM_DEF\t120.0\t120.0\t120.0\t120.0
MET_DEF\t4\t4
RESOLUTION\t384
BPM\t0\t0\t120.0
SLC\t0\t0\t0\t4\t96\t4\t4\tSLD
SLC\t0\t96\t4\t4\t96\t12\t4\tSLD
";
    let opts = ChartCompileOpts {
        curve_subdivisions: 2,
        ..Default::default()
    };
    let chart = compile_c2s(raw, 1, 0, 1.0, &opts).unwrap();
    let slide = chart.notes.iter().find(|n| n.kind == NoteKind::Slide).unwrap();
    // Exact 3 knots: t=0 (0ms, lane=0), t=96 (500ms, lane=4), t=192 (1000ms, lane=12)
    assert_eq!(slide.path.len(), 3);
    assert!((slide.path[0].lane - 0.0).abs() < 1e-9);
    assert!((slide.path[1].lane - 4.0).abs() < 1e-9);
    assert!((slide.path[2].lane - 12.0).abs() < 1e-9);

    // interpolate_path runtime lookup is strictly linear between segment knots
    let (l_mid0, w_mid0, _) = interpolate_path(&slide.path, 250.0).unwrap();
    assert!((l_mid0 - 2.0).abs() < 1e-9);
    assert!((w_mid0 - 4.0).abs() < 1e-9);
    let (l_mid1, _, _) = interpolate_path(&slide.path, 750.0).unwrap();
    assert!((l_mid1 - 8.0).abs() < 1e-9);
}

#[test]
fn test_p1_8_air_hold_tick_placement_chaining_and_corpus_invariants() {
    // 1. Authentic AHD+AHD chaining (with initial AirUp head, first-tick skip, intermediate & tail AirAction)
    //    and AHX (NO tail AirAction, air PROGJUDGE_AER active, NO fictitious suppressor).
    let raw = "\
BPM_DEF\t170.0\t170.0\t170.0\t170.0
MET_DEF\t4\t4
RESOLUTION\t384
PROGJUDGE_BPM\t240.0
PROGJUDGE_AER\t0.999
BPM\t0\t0\t170.0
TAP\t1\t0\t4\t4
AHD\t1\t0\t4\t4\tTAP\t144
AHD\t1\t144\t4\t4\tAHD\t144
TAP\t2\t0\t12\t4
AHX\t2\t0\t12\t4\tTAP\t144\tDEF
";
    let chart = compile_c2s(raw, 1, 3, 14.0, &ChartCompileOpts::default()).unwrap();
    let air_holds: Vec<&NoteEvent> = chart.notes.iter().filter(|n| n.kind == NoteKind::AirHold).collect();
    assert_eq!(air_holds.len(), 2);

    // AHD(384..528) + AHD(528..672):
    // prog_air:
    //   432 (kind=5, is_judge=false, skipped first body tick)
    //   480 (kind=5, is_judge=true)
    //   528 (kind=6, is_judge=false, intermediate AirAction joint)
    //   576 (kind=5, is_judge=false, skipped first body tick after AirAction)
    //   624 (kind=5, is_judge=true)
    //   672 (kind=7, is_judge=false, end control point)
    let chained = air_holds[0];
    assert_eq!(chained.abs_tick, 384);
    assert_eq!(chained.end_abs_tick, 384 + 288);
    assert!(chained.has_end_action);
    assert_eq!(chained.air_parent_kind, Some(NoteKind::Tap));
    assert_eq!(chained.prog_judge_ticks.len(), 6);
    assert!(!chained.prog_judge_ticks[0].is_judge); // 432 skipped
    assert!(chained.prog_judge_ticks[1].is_judge);  // 480 judged
    assert_eq!(chained.prog_judge_ticks[2].kind, 6);
    assert!(!chained.prog_judge_ticks[2].is_judge); // 528 joint reset
    assert!(!chained.prog_judge_ticks[3].is_judge); // 576 skipped after action
    assert!(chained.prog_judge_ticks[4].is_judge);  // 624 judged
    assert_eq!(chained.prog_judge_ticks[5].kind, 7);
    assert!(!chained.prog_judge_ticks[5].is_judge); // 672 end reset
    // judge_ticks_ms = [head(384), 480, 624] -> 3 units
    assert_eq!(chained.judge_ticks_ms.len(), 3);
    assert!((chained.judge_ticks_ms[0] - chained.time_ms).abs() < 1e-6);

    // AHX(768..912): has_end_action == false -> NO AirAction, air AER (margin=47):
    //   816 (kind=5, skipped first -> false)
    //   864 (kind=5, 864 + 47 = 911 < 912 -> KEPT true!)
    //   912 (kind=7, is_judge=false)
    let ahx = air_holds[1];
    assert!(!ahx.has_end_action);
    assert_eq!(ahx.prog_judge_ticks.len(), 3);
    assert!(!ahx.prog_judge_ticks[0].is_judge);
    assert!(ahx.prog_judge_ticks[1].is_judge);
    assert!(!ahx.prog_judge_ticks[2].is_judge);
    assert_eq!(ahx.judge_ticks_ms.len(), 2); // head(768) + 864

    // Emitted AirAction notes: ONLY from AHD (1:144 and 1:288), ZERO from AHX!
    let air_actions: Vec<&NoteEvent> = chart.notes.iter().filter(|n| n.kind == NoteKind::AirAction).collect();
    assert_eq!(air_actions.len(), 2);
    assert_eq!(air_actions[0].abs_tick, 384 + 144);
    assert_eq!(air_actions[0].parent_id, Some(chained.id));
    assert_eq!(air_actions[1].abs_tick, 384 + 288);
    assert_eq!(air_actions[1].parent_id, Some(chained.id));

    // 2. Real corpus verification on 0003_00.c2s, 0428_04.c2s, 8206_05.c2s (if present)
    let p0003 = Path::new(r"E:\Game\mate\data\A000\music\music0003\0003_00.c2s");
    if p0003.exists() {
        let bytes = std::fs::read(p0003).unwrap();
        let c = parse_and_compile_c2s(&bytes, 3, 0, 3.0, &ChartCompileOpts::default()).unwrap();
        assert_eq!(c.meta.total_judge_count, 333);
        let ah: Vec<&NoteEvent> = c.notes.iter().filter(|n| n.kind == NoteKind::AirHold).collect();
        let aa: Vec<&NoteEvent> = c.notes.iter().filter(|n| n.kind == NoteKind::AirAction).collect();
        assert_eq!(ah.len(), 6);
        assert_eq!(aa.len(), 6);
        // Every AirHold retains its +1 initial AirUp head at start_tick!
        assert!(ah.iter().all(|h| !h.judge_ticks_ms.is_empty() && (h.judge_ticks_ms[0] - h.time_ms).abs() < 1e-6));
    }

    let p0428 = Path::new(r"E:\Game\mate\data\A000\music\music0428\0428_04.c2s");
    if p0428.exists() {
        let bytes = std::fs::read(p0428).unwrap();
        let c = parse_and_compile_c2s(&bytes, 428, 4, 15.0, &ChartCompileOpts::default()).unwrap();
        // AHX NEVER emits ghost AirActions at 8:96 (3168) or 12:96 (4704).
        let ghost_8_96 = c.notes.iter().any(|n| n.kind == NoteKind::AirAction && n.abs_tick == 8 * 384 + 96);
        let ghost_12_96 = c.notes.iter().any(|n| n.kind == NoteKind::AirAction && n.abs_tick == 12 * 384 + 96);
        assert!(!ghost_8_96, "AHX at 8:96 must not emit ghost AirAction");
        assert!(!ghost_12_96, "AHX at 12:96 must not emit ghost AirAction");
    }

    let p8206 = Path::new(r"E:\Game\mate\bin\option\A900\music\music8206\8206_05.c2s");
    if p8206.exists() {
        let bytes = std::fs::read(p8206).unwrap();
        let c = parse_and_compile_c2s(&bytes, 8206, 5, 0.0, &ChartCompileOpts::default()).unwrap();
        let ah_count = c.notes.iter().filter(|n| n.kind == NoteKind::AirHold).count();
        assert_eq!(ah_count, 152, "8206_05.c2s T_NOTE_AHD must equal 152 after AHD..AHD chaining");
    }
}

#[test]
fn test_slp_sla_dcm_isolation_containment_and_mirror_invariance() {
    let raw = "\
VERSION\t1.15.00\t1.15.00
BPM_DEF\t120.0\t120.0\t120.0\t120.0
MET_DEF\t4\t4
RESOLUTION\t384
BPM\t0\t0\t120.0
MET\t0\t0\t4\t4
SLP\t1\t0\t384\t0.0\t1
SLA\t1\t0\t4\t4\t96\t1
SLA\t1\t96\t4\t4\t96\t2
DCM\t2\t96\t1\t-1.5
DCM\t3\t96\t1\t2.0
TAP\t1\t0\t4\t4
TAP\t1\t0\t2\t4
TAP\t1\t96\t4\t4
HLD\t2\t0\t0\t4\t96
TAP\t3\t0\t8\t4
AHD\t3\t0\t8\t4\tTAP\t96
ALD\t1\t0\t4\t4\t0\t2.0\t96\t4\t4\t5.0\tCYN
";
    let parsed = parse_c2s(raw);
    let tl = Timeline::build(&parsed);

    // Group 0 is completely unaffected by group-1 SLP freeze!
    assert!((tl.visual_scroll_tick(768) - 768.0).abs() < 1e-9);
    // Group 1 freezes across [384, 768) -> Y_1(768) = 384.
    assert!((tl.visual_scroll_tick_for_group(768, 1) - 384.0).abs() < 1e-9);
    // Unlisted group 2 integrates at identity 1.0x (NOT group 0 and NOT group 1).
    assert!((tl.visual_scroll_tick_for_group(768, 2) - 768.0).abs() < 1e-9);

    let normal = compile_raw_chart(&parsed, 1, 3, 14.0, &ChartCompileOpts::default());
    // Only the SLP event belongs in speed_events (DCM is per-note/vertex).
    assert_eq!(normal.speed_events.len(), 1);
    assert_eq!(normal.speed_events[0].hi_speed_group, 1);

    // SLA containment + half-open [start, end):
    // - TAP 1:0 lane=4 w=4 is fully inside SLA(1:0..1:96, lane=4 w=4, grp=1) -> grp 1
    // - TAP 1:0 lane=2 w=4 partially overlaps [4, 8) -> MUST stay grp 0!
    // - TAP 1:96 lane=4 w=4 is at half-open end of SLA grp=1 and start of SLA grp=2 -> grp 2
    let tap_contained = normal
        .notes
        .iter()
        .find(|n| n.kind == NoteKind::Tap && n.abs_tick == 384 && n.lane == 4)
        .unwrap();
    let tap_partial = normal
        .notes
        .iter()
        .find(|n| n.kind == NoteKind::Tap && n.abs_tick == 384 && n.lane == 2)
        .unwrap();
    let tap_boundary = normal
        .notes
        .iter()
        .find(|n| n.kind == NoteKind::Tap && n.abs_tick == 384 + 96 && n.lane == 4)
        .unwrap();
    assert_eq!(tap_contained.hi_speed_group, 1);
    assert_eq!(tap_partial.hi_speed_group, 0);
    assert_eq!(tap_boundary.hi_speed_group, 2);

    // Split-group ALD: head at 1:0 in grp 1, tail at 1:96 in grp 2.
    let ald = normal
        .notes
        .iter()
        .find(|n| n.kind == NoteKind::AirCrush)
        .unwrap();
    assert_eq!(ald.hi_speed_group, 1);
    assert_eq!(ald.path.len(), 2);
    assert_eq!(ald.path[0].hi_speed_group, 1);
    assert_eq!(ald.path[1].hi_speed_group, 2);

    // Per-vertex DCM on Hold tail (2:96 -> -1.5) and AirHold tail + implicit AirAction (3:96 -> 2.0).
    let hold = normal
        .notes
        .iter()
        .find(|n| n.kind == NoteKind::Hold)
        .unwrap();
    assert!((hold.scroll_speed - 1.0).abs() < 1e-9);
    assert!((hold.path[0].scroll_speed - 1.0).abs() < 1e-9);
    assert!((hold.path[1].scroll_speed - (-1.5)).abs() < 1e-9);

    let air_hold = normal
        .notes
        .iter()
        .find(|n| n.kind == NoteKind::AirHold)
        .unwrap();
    assert!((air_hold.path[0].scroll_speed - 1.0).abs() < 1e-9);
    assert!((air_hold.path[1].scroll_speed - 2.0).abs() < 1e-9);
    let aac = normal
        .notes
        .iter()
        .find(|n| n.kind == NoteKind::AirAction)
        .unwrap();
    assert!((aac.scroll_speed - 2.0).abs() < 1e-9);

    // Mirror invariance: SLA MUST resolve before mirror flips lanes!
    let mirrored = compile_raw_chart(
        &parsed,
        1,
        3,
        14.0,
        &ChartCompileOpts {
            mirror: true,
            ..Default::default()
        },
    );
    // lane=4 w=4 mirrors to lane=8 w=4 and MUST keep hi_speed_group=1!
    let m_contained = mirrored
        .notes
        .iter()
        .find(|n| n.kind == NoteKind::Tap && n.abs_tick == 384 && n.lane == 8)
        .unwrap();
    // lane=2 w=4 mirrors to lane=10 w=4 and MUST keep hi_speed_group=0!
    let m_partial = mirrored
        .notes
        .iter()
        .find(|n| n.kind == NoteKind::Tap && n.abs_tick == 384 && n.lane == 10)
        .unwrap();
    assert_eq!(m_contained.hi_speed_group, 1);
    assert_eq!(m_partial.hi_speed_group, 0);
}

#[test]
fn test_real_corpus_soflan_slp_sla_dcm_isolation() {
    // 1. Garakuta Doll Play (sasakure.UK clutter remix) MAS 15.6 (0242_03.c2s):
    //    SLP 10 108 39024 0.0 1 belongs strictly to group 1; group 0 MUST NOT freeze!
    let p0242 = Path::new(r"E:\Game\mate\bin\option\A001\music\music0242\0242_03.c2s");
    if p0242.exists() {
        let bytes = std::fs::read(p0242).unwrap();
        let (decoded, _, _) = decode_c2s_bytes(&bytes);
        let parsed = parse_c2s(&decoded);
        let tl = Timeline::build(&parsed);
        let chart = compile_raw_chart(&parsed, 242, 3, 15.6, &ChartCompileOpts::default());
        assert!(chart.warnings.is_empty());
        assert!(
            chart
                .speed_events
                .iter()
                .any(|e| e.hi_speed_group == 1 && e.speed == 0.0 && e.duration_ticks >= 39_000),
            "expected long group-1 freeze SLP in 0242_03.c2s"
        );
        // Between measure 10 and measure 112, group 0 must have zero 0.0x freeze events.
        let m10_tick = 10 * 384;
        let m112_tick = 112 * 384;
        assert!(
            !chart.speed_events.iter().any(|e| {
                e.hi_speed_group == 0 && e.speed == 0.0 && e.abs_tick >= m10_tick && e.abs_tick < m112_tick
            }),
            "group 0 must not be contaminated by group-1 SLP freeze in 0242_03.c2s"
        );
        // Group 0 scroll displacement over [m10, m112] must progress linearly (~39,168 ticks).
        let delta_g0 = tl.visual_scroll_tick(m112_tick) - tl.visual_scroll_tick(m10_tick);
        assert!(
            delta_g0 > 30_000.0,
            "0242_03 group-0 highway froze unexpectedly: delta_g0={}",
            delta_g0
        );
    }

    // 2. シリウスの輝きのように ULT 14.9 (2717_04.c2s):
    //    Multi-group SLP (1..8) must not contaminate group 0; split-group ALD at 66:287..288.
    let p2717 = Path::new(r"E:\Game\mate\data\A000\music\music2717\2717_04.c2s");
    if p2717.exists() {
        let bytes = std::fs::read(p2717).unwrap();
        let chart = parse_and_compile_c2s(&bytes, 2717, 4, 14.9, &ChartCompileOpts::default()).unwrap();
        assert!(chart.warnings.is_empty());
        assert!(chart.speed_events.iter().any(|e| e.hi_speed_group == 1));
        assert!(chart.speed_events.iter().any(|e| e.hi_speed_group >= 4));
        assert!(
            !chart.speed_events.iter().any(|e| e.hi_speed_group == 0 && e.speed.abs() >= 100.0),
            "2717_04 group 0 must not inherit group >=1 1000x SLP warps"
        );
        let split_ald = chart.notes.iter().find(|n| {
            n.kind == NoteKind::AirCrush
                && n.path.len() >= 2
                && n.path[0].hi_speed_group != n.path.last().unwrap().hi_speed_group
        });
        assert!(
            split_ald.is_some(),
            "2717_04 should resolve split-group ALD endpoints via per-vertex SLA"
        );
    }

    // 3. 唱 ULT (2586_04.c2s): SLA assigns notes to unlisted group 1 (exempt from group-0 freeze).
    let p2586 = Path::new(r"E:\Game\mate\data\A000\music\music2586\2586_04.c2s");
    if p2586.exists() {
        let bytes = std::fs::read(p2586).unwrap();
        let (decoded, _, _) = decode_c2s_bytes(&bytes);
        let parsed = parse_c2s(&decoded);
        let tl = Timeline::build(&parsed);
        let chart = compile_raw_chart(&parsed, 2586, 4, 13.5, &ChartCompileOpts::default());
        assert!(chart.warnings.is_empty());
        assert!(chart.notes.iter().any(|n| n.hi_speed_group == 1));
        assert!(!chart.speed_events.iter().any(|e| e.hi_speed_group == 1));
        // Unlisted group 1 must stay 1.0x even while group 0 freezes.
        assert!((tl.visual_scroll_tick_for_group(20_000, 1) - 20_000.0).abs() < 1e-9);
    }

    // 4. LAMIA (2400_03.c2s), DETARAME WE (8056_04.c2s), LINK LINK FEVER WE (8212_05.c2s):
    //    DCM must stamp note/vertex scroll_speed and NEVER enter speed_events.
    let p2400 = Path::new(r"E:\Game\mate\data\A000\music\music2400\2400_03.c2s");
    if p2400.exists() {
        let bytes = std::fs::read(p2400).unwrap();
        let chart = parse_and_compile_c2s(&bytes, 2400, 3, 15.0, &ChartCompileOpts::default()).unwrap();
        assert!(chart.warnings.is_empty());
        assert!(
            !chart.speed_events.iter().any(|e| (e.speed - 750.0).abs() < 1e-6),
            "2400_03 DCM 750.0 must not pollute timeline speed_events"
        );
        let has_750_vertex = chart.notes.iter().any(|n| {
            (n.scroll_speed - 750.0).abs() < 1e-6
                || n.path.iter().any(|p| (p.scroll_speed - 750.0).abs() < 1e-6)
        });
        assert!(has_750_vertex, "2400_03 must stamp DCM 750.0 onto covered note/vertices");
    }

    let p8056 = Path::new(r"E:\Game\mate\bin\option\A900\music\music8056\8056_04.c2s");
    if p8056.exists() {
        let bytes = std::fs::read(p8056).unwrap();
        let chart = parse_and_compile_c2s(&bytes, 8056, 4, 0.0, &ChartCompileOpts::default()).unwrap();
        assert!(chart.speed_events.is_empty(), "8056_04 has only DCM, so speed_events must be empty");
        assert!(chart.notes.iter().any(|n| (n.scroll_speed - 1.5).abs() < 1e-6));
    }

    let p8212 = Path::new(r"E:\Game\mate\bin\option\A900\music\music8212\8212_05.c2s");
    if p8212.exists() {
        let bytes = std::fs::read(p8212).unwrap();
        let chart = parse_and_compile_c2s(&bytes, 8212, 5, 0.0, &ChartCompileOpts::default()).unwrap();
        assert!(chart.notes.iter().any(|n| (n.scroll_speed - (-1.0)).abs() < 1e-6));
    }
}

/// Computes `(T_JUDGE_TAP, T_JUDGE_HLD, T_JUDGE_SLD, T_JUDGE_AIR, T_JUDGE_FLK, T_JUDGE_ALL)`
/// directly from a compiled [`CompiledChart`].
fn count_compiled_judge_categories(chart: &CompiledChart) -> (i64, i64, i64, i64, i64, i64) {
    let mut j_tap = 0i64;
    let mut j_hld = 0i64;
    let mut j_sld = 0i64;
    let mut j_air = 0i64;
    let mut j_flk = 0i64;

    for n in &chart.notes {
        match n.kind {
            NoteKind::Tap | NoteKind::ExTap | NoteKind::Mine => {
                j_tap += 1;
            }
            NoteKind::Flick => {
                j_flk += 1;
            }
            NoteKind::Hold => {
                j_tap += 1;
                j_hld += n.prog_judge_ticks.iter().filter(|t| t.is_judge).count() as i64;
            }
            NoteKind::Slide => {
                j_tap += 1;
                j_sld += n.prog_judge_ticks.iter().filter(|t| t.is_judge).count() as i64;
            }
            NoteKind::AirUp
            | NoteKind::AirDown
            | NoteKind::AirUpLeft
            | NoteKind::AirUpRight
            | NoteKind::AirDownLeft
            | NoteKind::AirDownRight
            | NoteKind::AirAction => {
                j_air += 1;
            }
            NoteKind::AirHold => {
                j_air += 1; // Initial AirUp head judge
                j_air += n.prog_judge_ticks.iter().filter(|t| t.is_judge).count() as i64;
            }
            NoteKind::AirCrush => {
                if !n.is_air_solid {
                    j_air += n.prog_judge_ticks.iter().filter(|t| t.is_judge).count() as i64;
                }
            }
        }
    }
    let j_all = j_tap + j_hld + j_sld + j_air + j_flk;
    (j_tap, j_hld, j_sld, j_air, j_flk, j_all)
}

#[test]
fn test_authentic_headers_hhd_aso_flk_aer_tutorial_ald_chain() {
    // 1. Default BPM_DEF = 150.0, RESOLUTION no-op (always 384), PROGJUDGE_AER = 0.0 valid!
    let raw_hdr = "\
RESOLUTION\t192
PROGJUDGE_AER\t0.0
TAP\t1\t0\t0\t4
HLD\t2\t0\t0\t4\t96
AIR\t2\t96\t0\t4\tHLD
";
    let c_hdr = compile_c2s(raw_hdr, 1, 0, 1.0, &ChartCompileOpts::default()).unwrap();
    assert_eq!(c_hdr.meta.resolution, 384);
    assert!((c_hdr.meta.bpm_def[0] - 150.0).abs() < 1e-9);
    assert!((c_hdr.meta.progjudge_aer - 0.0).abs() < 1e-9);
    // At 150 BPM, 1 measure (384 ticks = 4 beats) = 1600.0 ms.
    let tap = c_hdr.notes.iter().find(|n| n.kind == NoteKind::Tap).unwrap();
    assert_eq!(tap.abs_tick, 384);
    assert!((tap.time_ms - 1600.0).abs() < 1e-6);
    // HLD dur 96 at 150 BPM (step=48) with AIR and AER=0.0:
    // prog_ground = [48(kind=0), 96(kind=1)]; margin = floor(48 * 0.0) = 0 -> ONLY 96 is excluded, 48 is KEPT!
    let hld = c_hdr.notes.iter().find(|n| n.kind == NoteKind::Hold).unwrap();
    assert_eq!(hld.prog_judge_ticks.len(), 2);
    assert!(hld.prog_judge_ticks[0].is_judge);
    assert!(!hld.prog_judge_ticks[1].is_judge);

    // 2. FLK NEVER triggers ground PROGJUDGE_AER; SLD joint resets grid; HHD/HHX & ASO & ALD chaining; ASD vs ASC.
    let raw = "\
BPM_DEF\t150.0\t150.0\t150.0\t150.0
PROGJUDGE_BPM\t240.0
PROGJUDGE_AER\t0.999
BPM\t0\t0\t150.0
SLD\t1\t0\t0\t4\t30\t4\t4\tSLD
SLD\t1\t30\t4\t4\t48\t8\t4\tSLD
FLK\t1\t78\t8\t4
HHD\t2\t0\t0\t4\t1.0\t96\t2\t4\t2.0\t1
HHD\t2\t96\t2\t4\t2.0\t96\t4\t4\t3.0\t1
ASO\t3\t0\t0\t8\t1.0\t3.0\t192\t4\t8\t2.0\t4.0\tCYN
ALD\t4\t0\t0\t4\t48\t2.0\t96\t4\t4\t4.0\tCYN
ALD\t4\t96\t4\t4\t48\t4.0\t96\t8\t4\t2.0\tCYN
ALD\t5\t0\t0\t4\t48\t2.0\t0\t0\t4\t2.0\tCYN
TAP\t6\t0\t0\t4
ASD\t6\t0\t0\t4\tTAP\t5.0\t96\t4\t4\t5.0\tDEF
ASC\t6\t96\t4\t4\tASD\t5.0\t120\t8\t4\t5.0\tDEF
";
    let c = compile_c2s(raw, 2, 3, 13.0, &ChartCompileOpts::default()).unwrap();
    assert!(c.warnings.is_empty(), "warnings: {:?}", c.warnings);

    // Slide: seg0(384..414, is_joint=true) -> no interior (384+48 >= 414),
    // seg1(414..462) emits kind=3 joint at 414 & resets cur = 414+48 = 462, tail kind=4 at 462.
    // FLK at 462 MUST NOT suppress tail 462!
    let sld = c.notes.iter().find(|n| n.kind == NoteKind::Slide).unwrap();
    assert_eq!(sld.prog_judge_ticks.len(), 2);
    assert_eq!(sld.prog_judge_ticks[0].kind, 3);
    assert_eq!(sld.prog_judge_ticks[0].abs_tick, 384 + 30);
    assert!(sld.prog_judge_ticks[0].is_judge);
    assert_eq!(sld.prog_judge_ticks[1].kind, 4);
    assert_eq!(sld.prog_judge_ticks[1].abs_tick, 384 + 78);
    assert!(sld.prog_judge_ticks[1].is_judge);

    // HHD chained into 1 HeavenHold (NoteKind::Hold + is_heaven_hold = true, dur = 192 -> 4 prog ticks)
    let hhd = c.notes.iter().find(|n| n.kind == NoteKind::Hold).unwrap();
    assert!(hhd.is_heaven_hold);
    assert_eq!(hhd.slide_group, 1);
    assert_eq!(hhd.end_abs_tick, 2 * 384 + 192);
    assert_eq!(hhd.prog_judge_ticks.len(), 4);
    assert_eq!(hhd.judge_ticks_ms.len(), 5);

    // ASO -> AirCrush + is_air_solid = true, 0 judge units
    let aso = c.notes.iter().find(|n| n.is_air_solid).unwrap();
    assert_eq!(aso.kind, NoteKind::AirCrush);
    assert!(aso.judge_ticks_ms.is_empty());
    assert!(aso.prog_judge_ticks.is_empty());

    // ALD merged chain (4:0..4:192, density=48) -> 5 ticks {0, 48, 96, 144, 192} (junction 96 NOT duplicated!)
    // Zero-dur ALD (5:0..5:0) -> 0 ticks!
    let alds: Vec<&NoteEvent> = c
        .notes
        .iter()
        .filter(|n| n.kind == NoteKind::AirCrush && !n.is_air_solid)
        .collect();
    assert_eq!(alds.len(), 2);
    assert_eq!(alds[0].prog_judge_ticks.len(), 5);
    assert_eq!(alds[0].judge_ticks_ms.len(), 5);
    assert_eq!(alds[1].prog_judge_ticks.len(), 0);
    assert_eq!(alds[1].judge_ticks_ms.len(), 0);

    // ASD(0..96) + ASC(96..216): is_air_slide = true, has_end_action = false (ends on ASC!)
    // Only ASD emits AirAction (at 6:96); ASC does NOT emit AirAction and triggers air AER (margin=47):
    // seg0: 48(skipped), seg1: 96(kind=6,F), 144(skipped), 192(192+47=239 >= 216 -> EXCLUDED by air AER!), 216(kind=7,F)
    let as_note = c.notes.iter().find(|n| n.kind == NoteKind::AirHold).unwrap();
    assert!(as_note.is_air_slide);
    assert!(!as_note.has_end_action);
    assert_eq!(as_note.air_parent_kind, Some(NoteKind::Tap));
    assert_eq!(as_note.prog_judge_ticks.iter().filter(|t| t.is_judge).count(), 0);
    assert_eq!(as_note.judge_ticks_ms.len(), 1); // initial AirUp head only
    let aacs: Vec<&NoteEvent> = c.notes.iter().filter(|n| n.kind == NoteKind::AirAction).collect();
    assert_eq!(aacs.len(), 1);
    assert_eq!(aacs[0].abs_tick, 6 * 384 + 96);

    // 3. TUTORIAL 1 + SFL == 0 strict open-interval suppression (`start_ms < t < end_ms`)
    let raw_tut = "\
BPM_DEF\t150.0\t150.0\t150.0\t150.0
TUTORIAL\t1
BPM\t0\t0\t150.0
SFL\t1\t48\t96\t0.0
HLD\t1\t0\t0\t4\t192
";
    let c_tut = compile_c2s(raw_tut, 3, 0, 1.0, &ChartCompileOpts::default()).unwrap();
    assert!(c_tut.is_tutorial);
    assert!(c_tut.meta.tutorial);
    let th = c_tut.notes.iter().find(|n| n.kind == NoteKind::Hold).unwrap();
    // Ticks at +48 (== sfl.start -> NOT suppressed), +96 (strictly inside -> suppressed!),
    // +144 (== sfl.end -> NOT suppressed), +192 (outside -> NOT suppressed).
    assert_eq!(th.prog_judge_ticks.len(), 4);
    assert!(th.prog_judge_ticks[0].is_judge);
    assert!(!th.prog_judge_ticks[1].is_judge);
    assert!(th.prog_judge_ticks[2].is_judge);
    assert!(th.prog_judge_ticks[3].is_judge);
}

#[test]
fn test_official_1132_corpus_zero_error_all_6_judge_categories() {
    let root = Path::new(r"E:\Game\mate\data\A000\music");
    if !root.exists() {
        return; // Skip gracefully on environments without local game data
    }

    let mut all_c2s = Vec::new();
    for entry in std::fs::read_dir(root).unwrap() {
        let dir = entry.unwrap().path();
        if dir.is_dir() {
            for sub in std::fs::read_dir(&dir).unwrap() {
                let p = sub.unwrap().path();
                if p.extension().and_then(|e| e.to_str()) == Some("c2s") {
                    all_c2s.push(p);
                }
            }
        }
    }
    all_c2s.sort();

    // Exact 1,132-chart corpus: all special charts (TUTORIAL 1 / MNE / HHD / HHX / ASO /
    // custom PROGJUDGE_BPM or AER) + every 6th chart across A000, deduplicated.
    let mut special = Vec::new();
    for p in &all_c2s {
        let bytes = std::fs::read(p).unwrap();
        let txt = String::from_utf8_lossy(&bytes);
        let is_special = txt.contains("TUTORIAL\t1")
            || txt.contains("TUTORIAL 1")
            || txt.contains("\nMNE\t")
            || txt.contains("\nHHD\t")
            || txt.contains("\nHHX\t")
            || txt.contains("\nASO\t")
            || (txt.contains("PROGJUDGE_BPM") && !txt.contains("240.000"))
            || (txt.contains("PROGJUDGE_AER") && !txt.contains("0.999"));
        if is_special {
            special.push(p.clone());
        }
    }

    let mut seen = std::collections::HashSet::new();
    let mut corpus = Vec::new();
    for p in special.into_iter().chain(all_c2s.iter().step_by(6).cloned()) {
        if seen.insert(p.clone()) {
            corpus.push(p);
        }
    }
    assert_eq!(
        corpus.len(),
        1132,
        "expected exact 1,132 official charts in A000 verification corpus"
    );

    let opts = ChartCompileOpts::default();
    let mut exact = 0usize;
    let mut diffs = Vec::new();

    for p in &corpus {
        let bytes = std::fs::read(p).unwrap();
        let (decoded, _, _) = decode_c2s_bytes(&bytes);
        let parsed = parse_c2s(&decoded);
        let chart = compile_raw_chart(&parsed, 0, 0, 0.0, &opts);
        assert!(
            chart.warnings.is_empty(),
            "unexpected parse warnings in {}: {:?}",
            p.display(),
            chart.warnings
        );

        let calc = count_compiled_judge_categories(&chart);
        assert_eq!(
            calc.5 as u32,
            chart.meta.total_judge_count,
            "total_judge_count mismatch vs category sum in {}",
            p.display()
        );
        let expected = (
            *parsed.footer_stats.get("T_JUDGE_TAP").unwrap_or(&-1),
            *parsed.footer_stats.get("T_JUDGE_HLD").unwrap_or(&-1),
            *parsed.footer_stats.get("T_JUDGE_SLD").unwrap_or(&-1),
            *parsed.footer_stats.get("T_JUDGE_AIR").unwrap_or(&-1),
            *parsed.footer_stats.get("T_JUDGE_FLK").unwrap_or(&-1),
            *parsed.footer_stats.get("T_JUDGE_ALL").unwrap_or(&-1),
        );
        if calc == expected {
            exact += 1;
        } else {
            diffs.push((
                p.file_name().unwrap().to_string_lossy().into_owned(),
                calc,
                expected,
            ));
        }
    }

    assert!(
        diffs.is_empty(),
        "Official 1,132-chart corpus had {} mismatches (exact {}/{}): {:?}",
        diffs.len(),
        exact,
        corpus.len(),
        &diffs[..diffs.len().min(20)]
    );
    assert_eq!(exact, 1132);
}
