use chuni_types::DataVersion;
use std::cmp::Ordering;

/// Parse CHUNITHM `data.conf` text into a `DataVersion`.
///
/// Tolerates UTF-8 BOM, `#` / `;` comments, whitespace around `=`,
/// case-insensitive section/key names, and missing `[Version]` header.
pub fn parse_data_conf(text: &str) -> Option<DataVersion> {
    let cleaned = text.trim_start_matches('\u{feff}');
    let mut in_version_section = false;
    let mut saw_any_section = false;

    let mut name: Option<String> = None;
    let mut major: Option<u32> = None;
    let mut minor: Option<u32> = None;
    let mut release: Option<u32> = None;

    for raw_line in cleaned.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') || line.starts_with(';') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') {
            saw_any_section = true;
            let section = line[1..line.len() - 1].trim();
            in_version_section = section.eq_ignore_ascii_case("version");
            continue;
        }
        if saw_any_section && !in_version_section {
            continue;
        }
        let Some((k, v)) = line.split_once('=') else {
            continue;
        };
        let key = k.trim();
        // Strip inline comments if preceded by whitespace (keep values clean)
        let val = v.trim();
        if key.eq_ignore_ascii_case("Name") {
            name = Some(val.to_string());
        } else if key.eq_ignore_ascii_case("VerMajor") || key.eq_ignore_ascii_case("Major") {
            if let Ok(n) = val.parse::<u32>() {
                major = Some(n);
            }
        } else if key.eq_ignore_ascii_case("VerMinor") || key.eq_ignore_ascii_case("Minor") {
            if let Ok(n) = val.parse::<u32>() {
                minor = Some(n);
            }
        } else if key.eq_ignore_ascii_case("VerRelease") || key.eq_ignore_ascii_case("Release") {
            if let Ok(n) = val.parse::<u32>() {
                release = Some(n);
            }
        }
    }

    // Require at least VerMajor and VerMinor to avoid false positives on unrelated INI files.
    if major.is_none() || minor.is_none() {
        return None;
    }

    Some(DataVersion {
        name: name.unwrap_or_else(|| "CHUNITHM".to_string()),
        major: major.unwrap_or(0),
        minor: minor.unwrap_or(0),
        release: release.unwrap_or(0),
    })
}

/// Natural directory sort key matching Section 1.2 of `vfs_ffi_arch.md`:
/// `[A-Za-z](\d+)` (e.g. `A001`, `A900`, `A999`) sorts numerically by `(0, prefix, digits, upper)`;
/// other directory names sort after with `(1, 0, 0, upper)`.
pub fn option_nat_key(dir_name: &str) -> (u8, u8, u32, String) {
    let upper = dir_name.to_ascii_uppercase();
    let bytes = upper.as_bytes();
    if bytes.len() >= 2
        && bytes[0].is_ascii_alphabetic()
        && bytes[1..].iter().all(|b| b.is_ascii_digit())
    {
        if let Ok(num) = upper[1..].parse::<u32>() {
            return (0, bytes[0], num, upper);
        }
    }
    (1, 0, 0, upper)
}

/// Strictly validate and normalize a virtual relative path, rejecting `..` traversal or NUL bytes.
pub fn sanitize_rel_path(path: &str) -> chuni_types::ChuniResult<String> {
    if path.as_bytes().contains(&0) {
        return Err(chuni_types::ChuniError::InvalidArg(
            "vfs path contains NUL byte".to_string(),
        ));
    }
    let replaced = path.replace('\\', "/");
    let mut parts: Vec<&str> = Vec::new();
    for seg in replaced.split('/') {
        match seg {
            "" | "." => continue,
            ".." => {
                return Err(chuni_types::ChuniError::InvalidArg(format!(
                    "vfs path must not contain '..': {}",
                    path
                )));
            }
            s => parts.push(s),
        }
    }
    Ok(parts.join("/"))
}

/// Returns `true` if a file path should be skipped by the clean-room hygiene filter
/// (`.exe`, `.dll`, `.asi`, `.pdb`, `.bak`, `.tmp`, or inside `user_data/`).
pub fn is_hygiene_excluded(rel_path: &str) -> bool {
    let lower = rel_path.to_ascii_lowercase();
    if lower.starts_with("user_data/") || lower.contains("/user_data/") {
        return true;
    }
    for ext in [".exe", ".dll", ".asi", ".pdb", ".bak", ".tmp"] {
        if lower.ends_with(ext) {
            return true;
        }
    }
    false
}

/// Semantic comparison for `DataVersion`: `(major, minor, release)` first, then `name`.
///
/// NOTE: `DataVersion`'s derived `Ord` puts `name` first, so always use this comparator
/// for version precedence.
pub fn compare_data_version(a: &DataVersion, b: &DataVersion) -> Ordering {
    (a.major, a.minor, a.release)
        .cmp(&(b.major, b.minor, b.release))
        .then_with(|| a.name.cmp(&b.name))
}

/// Natural ascending order for layer directory names (e.g. `A001 < A002 < A010 < A900 < A999`).
pub fn natural_cmp(a: &str, b: &str) -> Ordering {
    let ab = a.as_bytes();
    let bb = b.as_bytes();
    let mut i = 0usize;
    let mut j = 0usize;

    while i < ab.len() && j < bb.len() {
        let ca = ab[i];
        let cb = bb[j];
        if ca.is_ascii_digit() && cb.is_ascii_digit() {
            let start_i = i;
            while i < ab.len() && ab[i].is_ascii_digit() {
                i += 1;
            }
            let start_j = j;
            while j < bb.len() && bb[j].is_ascii_digit() {
                j += 1;
            }
            let na_str = &a[start_i..i];
            let nb_str = &b[start_j..j];
            let na = na_str.parse::<u128>().ok();
            let nb = nb_str.parse::<u128>().ok();
            let ord = match (na, nb) {
                (Some(va), Some(vb)) => va.cmp(&vb).then_with(|| na_str.len().cmp(&nb_str.len())),
                _ => na_str.cmp(nb_str),
            };
            if ord != Ordering::Equal {
                return ord;
            }
        } else {
            let la = ca.to_ascii_lowercase();
            let lb = cb.to_ascii_lowercase();
            let ord = la.cmp(&lb).then_with(|| ca.cmp(&cb));
            if ord != Ordering::Equal {
                return ord;
            }
            i += 1;
            j += 1;
        }
    }

    ab.len().cmp(&bb.len()).then_with(|| a.cmp(b))
}

/// Decode raw bytes to UTF-8 `String` tolerantly.
/// Handles UTF-8 BOM, UTF-16 LE/BE BOM, valid UTF-8, and Shift-JIS fallback without panicking.
pub fn decode_text_bytes(bytes: &[u8]) -> String {
    if bytes.starts_with(&[0xEF, 0xBB, 0xBF]) {
        let rest = &bytes[3..];
        if let Ok(s) = std::str::from_utf8(rest) {
            return s.to_string();
        }
        return String::from_utf8_lossy(rest).into_owned();
    }
    if bytes.starts_with(&[0xFF, 0xFE]) {
        let (cow, _, _) = encoding_rs::UTF_16LE.decode(&bytes[2..]);
        return cow.into_owned();
    }
    if bytes.starts_with(&[0xFE, 0xFF]) {
        let (cow, _, _) = encoding_rs::UTF_16BE.decode(&bytes[2..]);
        return cow.into_owned();
    }
    if let Ok(s) = std::str::from_utf8(bytes) {
        return s.to_string();
    }
    let (cow, _, had_errors) = encoding_rs::SHIFT_JIS.decode(bytes);
    if !had_errors {
        return cow.into_owned();
    }
    // Still return Shift-JIS decoded lossy string (or UTF-8 lossy if better)
    cow.into_owned()
}

/// Normalize a virtual relative path to clean forward-slash form without leading `/` or `./`.
pub fn normalize_rel_path(path: &str) -> String {
    let replaced = path.replace('\\', "/");
    let mut parts: Vec<&str> = Vec::new();
    for seg in replaced.split('/') {
        match seg {
            "" | "." => continue,
            ".." => {
                parts.pop();
            }
            s => parts.push(s),
        }
    }
    parts.join("/")
}

/// Join a virtual parent directory path (e.g. `"music/music0003"`) with a child path
/// (e.g. `"0003_00.c2s"`). Returns empty string if child is empty.
pub fn join_rel_path(parent_dir: &str, child: &str) -> String {
    let trimmed = child.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    let norm_child = normalize_rel_path(trimmed);
    if norm_child.is_empty() {
        return String::new();
    }
    if parent_dir.is_empty() {
        return norm_child;
    }
    normalize_rel_path(&format!("{}/{}", parent_dir, norm_child))
}

/// Return the parent directory of a normalized virtual relative path.
pub fn parent_rel_dir(rel_path: &str) -> &str {
    match rel_path.rfind('/') {
        Some(idx) => &rel_path[..idx],
        None => "",
    }
}
