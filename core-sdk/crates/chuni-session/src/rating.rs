/// Authentic `chusanApp.exe` (`0x00bb12f0`, `0x0190e510`) IEEE-754 `f32::EPSILON` (`2^-23`)
/// added prior to 2-decimal floor truncation so exact hundredths and `1,008,999` (`C + 2.1501` slope)
/// truncate identically to the arcade binary.
pub const RATING_FLOOR_EPSILON: f64 = 1.1920928955078125e-7;

/// Official 11 score anchors from `RatingCalcTblTableRecord.bin` (NO `925,000` kink!).
pub const RATING_SCORE_ANCHORS: [u32; 11] = [
    0,
    500_000,
    800_000,
    900_000,
    975_000,
    990_000,
    1_000_000,
    1_005_000,
    1_007_500,
    1_009_000,
    1_010_000,
];

/// 2-decimal floor truncation operator (`trunc2`) matching `chusanApp.exe` `0x00bb12f0`:
/// `floor((val + 1.1920928955078125e-7) * 100.0) / 100.0`.
#[inline]
pub fn trunc2(x: f64) -> f64 {
    if !x.is_finite() || x <= 0.0 {
        return 0.0;
    }
    ((x + RATING_FLOOR_EPSILON) * 100.0).floor() / 100.0
}

/// Exact 1,010,000-scale integer truncation score formula (`ScoreCalc::update`, `0x00bb2d40`):
///
/// `score = min(1_010_000, floor(((101 * jcr_plus_jhv + 100 * jus + 50 * atk) * 10_000) / total_units))`
#[inline]
pub fn calc_score(jcr: u32, jus: u32, atk: u32, total_units: u32) -> u32 {
    if total_units == 0 {
        return 0;
    }
    let weighted = (jcr as u128) * 101 + (jus as u128) * 100 + (atk as u128) * 50;
    let scaled = (weighted * 10_000) / (total_units as u128);
    (scaled as u32).min(1_010_000)
}

/// Compute the CHUNITHM grade rank string for a 1,010,000-scale score.
pub fn calc_rank(score: u32) -> &'static str {
    match score {
        1_009_000.. => "SSS+",
        1_007_500..=1_008_999 => "SSS",
        1_005_000..=1_007_499 => "SS+",
        1_000_000..=1_004_999 => "SS",
        990_000..=999_999 => "S+",
        975_000..=989_999 => "S",
        950_000..=974_999 => "AAA",
        925_000..=949_999 => "AA",
        900_000..=924_999 => "A",
        800_000..=899_999 => "BBB",
        700_000..=799_999 => "BB",
        600_000..=699_999 => "B",
        500_000..=599_999 => "C",
        _ => "D",
    }
}

/// Compute single-chart Rating from chart decimal `constant` (`C`) and `score` using the
/// authentic 11-anchor `RatingCalcTblTableRecord.bin` / `RatingCalcValueTableRecord.bin` table
/// (`chusanApp.exe` `0x00bb12f0`):
///
/// | Score anchor | Rating anchor value |
/// |---:|---|
/// | `0` | `0.0` |
/// | `500,000` | `0.0` |
/// | `800,000` | `max(0.0, C - 5.0) * 0.5` |
/// | `900,000` | `max(0.0, C - 5.0)` |
/// | `975,000` | `C` *(single straight line from `900k`; NO `925k` kink!)* |
/// | `990,000` | `C + 0.6` |
/// | `1,000,000` | `C + 1.0` |
/// | `1,005,000` | `C + 1.5` |
/// | `1,007,500` | `C + 2.0` |
/// | `1,009,000` | `C + 2.1501` |
/// | `1,010,000` | `C + 2.1501` |
///
/// Linearly interpolated between neighboring anchors, then floored with `RATING_FLOOR_EPSILON`.
pub fn calc_single_rating(constant: f64, score: u32) -> f64 {
    if !constant.is_finite() || constant <= 0.0 || score <= RATING_SCORE_ANCHORS[1] {
        return 0.0;
    }

    let a_val = (constant - 5.0).max(0.0);
    let values: [f64; 11] = [
        0.0,
        0.0,
        a_val * 0.5,
        a_val,
        constant,
        constant + 0.6,
        constant + 1.0,
        constant + 1.5,
        constant + 2.0,
        constant + 2.1501,
        constant + 2.1501,
    ];

    if score >= RATING_SCORE_ANCHORS[10] {
        return trunc2(values[10]);
    }

    let mut raw = 0.0;
    for i in 1..10 {
        let s0 = RATING_SCORE_ANCHORS[i];
        let s1 = RATING_SCORE_ANCHORS[i + 1];
        if score >= s0 && score <= s1 {
            let t = (score - s0) as f64 / (s1 - s0) as f64;
            raw = values[i] + (values[i + 1] - values[i]) * t;
            break;
        }
    }

    trunc2(raw)
}

/// Compute overall Player Rating using Best30 + New20:
/// `trunc2((sum(top 30 trunc2(best)) + sum(top 20 trunc2(new))) / 50.0)`.
///
/// Missing slots count as `0.00`; non-finite or negative values are ignored.
pub fn calc_best30_new20_rating(best_entries: &[f64], new_entries: &[f64]) -> f64 {
    let best_sum = sum_top_n_trunc2(best_entries, 30);
    let new_sum = sum_top_n_trunc2(new_entries, 20);
    trunc2((best_sum + new_sum) / 50.0)
}

fn sum_top_n_trunc2(entries: &[f64], n: usize) -> f64 {
    let mut vals: Vec<f64> = entries
        .iter()
        .copied()
        .filter(|v| v.is_finite() && *v > 0.0)
        .map(trunc2)
        .collect();
    vals.sort_by(|a, b| b.total_cmp(a));
    vals.into_iter().take(n).sum()
}
