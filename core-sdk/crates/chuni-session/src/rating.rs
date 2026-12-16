/// 2-decimal floor truncation operator (`trunc2`) defined in `specs/c2s_judge_math.md` §4.3.
///
/// Adds `+1e-9` before `floor` to avoid IEEE-754 underflow on exact hundredths
/// (e.g. `14.90 + 2.15 = 17.049999999999997 -> 17.05`), while strictly flooring
/// genuine fractional thousandths (e.g. `16.9729 -> 16.97`, `5.099 -> 5.09`).
#[inline]
pub fn trunc2(x: f64) -> f64 {
    if !x.is_finite() || x <= 0.0 {
        return 0.0;
    }
    (x * 100.0 + 1e-9).floor() / 100.0
}

/// Exact 1,010,000-scale integer truncation score formula (`specs/c2s_judge_math.md` §4.2).
///
/// `score = min(1_010_000, floor(((101 * jcr + 100 * jus + 50 * atk) * 10_000) / total_units))`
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

/// Compute single-chart Rating from chart decimal `constant` and `score`
/// using the CHUNITHM piecewise-linear rating curve (`specs/c2s_judge_math.md` §4.3):
/// - `>= 1_009_000` (SSS+): `constant + 2.15` (capped)
/// - `1_007_500 .. 1_009_000` (SSS -> SSS+): `constant + 2.00 + (score - 1_007_500) / 10_000`
/// - `1_005_000 .. 1_007_500` (SS+ -> SSS):  `constant + 1.50 + (score - 1_005_000) / 5_000`
/// - `1_000_000 .. 1_005_000` (SS -> SS+):   `constant + 1.00 + (score - 1_000_000) / 10_000`
/// - `  975_000 .. 1_000_000` (S -> SS):     `constant + (score - 975_000) / 25_000`
/// - `  925_000 ..   975_000` (AA -> S):     `constant - 3.00 + (score - 925_000) * 3.0 / 50_000`
/// - `  900_000 ..   925_000` (A -> AA):     `constant - 5.00 + (score - 900_000) * 2.0 / 25_000`
/// - `  800_000 ..   900_000` (BBB -> A):    linear from `(constant - 5.0) / 2.0` to `constant - 5.0`
/// - `  500_000 ..   800_000` (C -> BBB):    linear from `0.0` to `(constant - 5.0) / 2.0`
/// - `< 500_000`: `0.00`
///
/// The result is clamped to `>= 0.0` and floor-truncated to 2 decimal places (`trunc2`).
pub fn calc_single_rating(constant: f64, score: u32) -> f64 {
    if !constant.is_finite() || constant <= 0.0 || score < 500_000 {
        return 0.0;
    }

    let raw = if score >= 1_009_000 {
        constant + 2.15
    } else if score >= 1_007_500 {
        constant + 2.00 + (score - 1_007_500) as f64 / 10_000.0
    } else if score >= 1_005_000 {
        constant + 1.50 + (score - 1_005_000) as f64 / 5_000.0
    } else if score >= 1_000_000 {
        constant + 1.00 + (score - 1_000_000) as f64 / 10_000.0
    } else if score >= 975_000 {
        constant + (score - 975_000) as f64 / 25_000.0
    } else if score >= 925_000 {
        constant - 3.00 + (score - 925_000) as f64 * 3.0 / 50_000.0
    } else if score >= 900_000 {
        constant - 5.00 + (score - 900_000) as f64 * 2.0 / 25_000.0
    } else if score >= 800_000 {
        let a_rating = (constant - 5.00).max(0.0);
        let bbb_rating = a_rating * 0.5;
        bbb_rating + (a_rating - bbb_rating) * ((score - 800_000) as f64 / 100_000.0)
    } else {
        // 500_000 .. 800_000
        let bbb_rating = (constant - 5.00).max(0.0) * 0.5;
        bbb_rating * ((score - 500_000) as f64 / 300_000.0)
    };

    trunc2(raw)
}

/// Compute overall Player Rating using Best30 + New20 (`specs/c2s_judge_math.md` §4.3):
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
