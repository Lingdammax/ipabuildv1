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
DCM\t2\t96\t96\t2.0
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
    assert_eq!(chart.speed_events.len(), 3);
    assert_eq!(chart.notes.len(), 4);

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
    // Resolution 384 -> quarter = 96, eighth = 48, sixteenth = 24
    // PROGJUDGE_BPM = 240.0, PROGJUDGE_AER = 0.999 -> threshold = 239.76
    assert_eq!(compute_progjudge_step_ticks(110.0, 240.0, 0.999, 384), 24);
    assert_eq!(compute_progjudge_step_ticks(120.0, 240.0, 0.999, 384), 48);
    assert_eq!(compute_progjudge_step_ticks(170.0, 240.0, 0.999, 384), 48);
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
    // 2 curved segments (4 subdivs each = 8 points) + 1 straight segment (1 point) + 1 start knot = 10 points
    assert_eq!(slide.path.len(), 10);
    assert!(slide.path.iter().any(|p| p.is_curve));
    // Slide dur 288 at step 48 with tail AUR attached: head(0) + 48,96,144,192,240 => 6 judge ticks
    // (tail 288 is replaced by the attached AUR note!)
    assert_eq!(slide.judge_ticks_ms.len(), 6);

    let air = chart.notes.iter().find(|n| n.kind == NoteKind::AirUpRight).unwrap();
    assert_eq!(air.parent_id, Some(slide.id));

    // Per specs/c2s_judge_math.md §1.1 & §2.2: Mine contributes +1 judge unit:
    // 6 (slide) + 1 (air) + 1 (mine) = 8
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
        let chart = compile_raw_chart(&parsed, 0, 0, 0.0, &opts);
        total += 1;
        warnings_total += chart.warnings.len();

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
DCM\t2\t96\t96\t2.0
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
    assert_eq!(chart.notes[3].abs_tick, 1344);
    assert!((chart.notes[3].time_ms - (5250.0 + 1000.0 / 3.0)).abs() < 1e-6);

    // GV-1 visual scroll tick integral Y(t)
    assert!((tl.visual_scroll_tick(0) - 0.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(384) - 384.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(672) - 384.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(768) - 480.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(864) - 480.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(960) - 672.0).abs() < 1e-9);
    assert!((tl.visual_scroll_tick(1152) - 864.0).abs() < 1e-9);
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
    assert_eq!(hld.judge_ticks_ms.len(), 4); // {384, 432, 480, 528}

    let slides: Vec<&NoteEvent> = chart.notes.iter().filter(|n| n.kind == NoteKind::Slide).collect();
    assert_eq!(slides.len(), 2);
    assert_eq!(slides[0].judge_ticks_ms.len(), 5); // standalone SLD: {0, 48, 96, 144, 192}
    assert_eq!(slides[1].judge_ticks_ms.len(), 4); // tail AUR attached: {0, 48, 96, 144}

    let crushes: Vec<&NoteEvent> = chart.notes.iter().filter(|n| n.kind == NoteKind::AirCrush).collect();
    assert_eq!(crushes.len(), 2);
    assert_eq!(crushes[0].judge_ticks_ms.len(), 0); // density=0 visual-only
    assert_eq!(crushes[1].judge_ticks_ms.len(), 1); // density=6, dur=2 -> 1 unit

    // Total = 4 (HLD) + 5 (SLD) + 4 (SLD) + 1 (AUR) + 0 (ALD) + 1 (ALD) = 15
    assert_eq!(chart.meta.total_judge_count, 15);
}

#[test]
fn test_gv4_catmull_rom_curved_slide_exact() {
    // GV-4 direct formula check
    assert!((catmull_rom(0.0, 0.0, 4.0, 12.0, 0.5) - 1.5).abs() < 1e-9);
    assert!((catmull_rom(0.0, 4.0, 12.0, 12.0, 0.5) - 8.25).abs() < 1e-9);

    // End-to-end compiled SLC chain midpoint verification (subdivisions = 2 -> u = 0.5 exact)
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
    // Knots at t=0 (0ms), t=48 (250ms), t=96 (500ms), t=144 (750ms), t=192 (1000ms)
    assert_eq!(slide.path.len(), 5);
    assert!((slide.path[1].lane - 1.5).abs() < 1e-9);
    assert!((slide.path[3].lane - 8.25).abs() < 1e-9);

    // interpolate_path runtime lookup verification
    let (l_mid0, w_mid0, _) = interpolate_path(&slide.path, 250.0).unwrap();
    assert!((l_mid0 - 1.5).abs() < 1e-9);
    assert!((w_mid0 - 4.0).abs() < 1e-9);
    let (l_mid1, _, _) = interpolate_path(&slide.path, 750.0).unwrap();
    assert!((l_mid1 - 8.25).abs() < 1e-9);
}

#[test]
fn test_p1_8_air_hold_tick_placement_chaining_and_corpus_invariants() {
    // 1. Synthetic chained AHD + tail suppression by playable ALD
    let raw = "\
BPM_DEF\t170.0\t170.0\t170.0\t170.0
MET_DEF\t4\t4
RESOLUTION\t384
PROGJUDGE_BPM\t240.0
PROGJUDGE_AER\t0.999
BPM\t0\t0\t170.0
TAP\t1\t0\t4\t4
AHD\t1\t0\t4\t4\tTAP\t96
AHD\t1\t96\t4\t4\tAHD\t96
TAP\t2\t0\t12\t4
AHX\t2\t0\t12\t4\tTAP\t96\tDEF
ALD\t2\t96\t12\t4\t6\t5.0\t2\t12\t4\t5.0\tNON
";
    let chart = compile_c2s(raw, 1, 3, 14.0, &ChartCompileOpts::default()).unwrap();
    let air_holds: Vec<&NoteEvent> = chart.notes.iter().filter(|n| n.kind == NoteKind::AirHold).collect();
    // Chained AHD (1:0 -> 1:192) + AHX (2:0 -> 2:96) = 2 AirHold notes!
    assert_eq!(air_holds.len(), 2);
    let chained = air_holds[0];
    assert_eq!(chained.abs_tick, 384);
    assert_eq!(chained.end_abs_tick, 384 + 192);
    // No judge tick at start_tick (384); strictly interior ticks {384+48, 384+144} excluding joint 384+96!
    assert_eq!(chained.judge_ticks_ms.len(), 2);
    assert!(chained.judge_ticks_ms.iter().all(|&t| t > chained.time_ms + 0.5));

    // Emitted AirAction notes: 1 joint at 1:96 + 1 tail at 1:192 = 2!
    // AHX tail at 2:96 is suppressed by attached playable ALD!
    let air_actions: Vec<&NoteEvent> = chart.notes.iter().filter(|n| n.kind == NoteKind::AirAction).collect();
    assert_eq!(air_actions.len(), 2);
    assert_eq!(air_actions[0].abs_tick, 384 + 96);
    assert_eq!(air_actions[1].abs_tick, 384 + 192);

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
        // Zero AirHold ticks at start_tick!
        assert!(ah.iter().all(|h| h.judge_ticks_ms.iter().all(|&t| t > h.time_ms + 0.5)));
    }

    let p0428 = Path::new(r"E:\Game\mate\data\A000\music\music0428\0428_04.c2s");
    if p0428.exists() {
        let bytes = std::fs::read(p0428).unwrap();
        let c = parse_and_compile_c2s(&bytes, 428, 4, 15.0, &ChartCompileOpts::default()).unwrap();
        // Verify AHX tails at 8:96 (3168) and 12:96 (4704) are suppressed by playable ALDs!
        let suppressed_8_96 = c.notes.iter().any(|n| n.kind == NoteKind::AirAction && n.abs_tick == 8 * 384 + 96);
        let suppressed_12_96 = c.notes.iter().any(|n| n.kind == NoteKind::AirAction && n.abs_tick == 12 * 384 + 96);
        assert!(!suppressed_8_96, "AHX tail at 8:96 must be suppressed by attached playable ALD");
        assert!(!suppressed_12_96, "AHX tail at 12:96 must be suppressed by attached playable ALD");
    }

    let p8206 = Path::new(r"E:\Game\mate\bin\option\A900\music\music8206\8206_05.c2s");
    if p8206.exists() {
        let bytes = std::fs::read(p8206).unwrap();
        let c = parse_and_compile_c2s(&bytes, 8206, 5, 0.0, &ChartCompileOpts::default()).unwrap();
        let ah_count = c.notes.iter().filter(|n| n.kind == NoteKind::AirHold).count();
        assert_eq!(ah_count, 152, "8206_05.c2s T_NOTE_AHD must equal 152 after AHD..AHD chaining");
    }
}
