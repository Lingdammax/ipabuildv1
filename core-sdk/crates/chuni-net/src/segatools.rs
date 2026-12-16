use chuni_types::{ChuniError, ChuniResult, SegatoolsProfile};
use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

const DEFAULT_AIME_PORT: u16 = 22345;

/// Decode raw text bytes as UTF-8 (stripping UTF-8 BOM if present), falling back to Shift-JIS.
pub fn decode_text_lossless(bytes: &[u8]) -> String {
    let stripped = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(bytes);
    if let Ok(s) = std::str::from_utf8(stripped) {
        return s.to_string();
    }
    let (cow, _, _) = encoding_rs::SHIFT_JIS.decode(stripped);
    cow.into_owned()
}

/// Normalize and validate a virtual card ID read from `DEVICE/felica.txt` or `DEVICE/aime.txt`.
///
/// Accepts:
/// - 20-digit decimal virtual Aime access code (e.g. `12345678901234567890`)
/// - 16-character hexadecimal FeliCa IDm (e.g. `0077B0F971829381`, normalized to uppercase)
pub fn normalize_and_validate_card_id(raw: &str) -> ChuniResult<String> {
    let trimmed_bom = raw.trim_start_matches('\u{feff}');
    // Use first non-empty line if multiple lines exist
    let first_line = trimmed_bom
        .lines()
        .map(str::trim)
        .find(|line| !line.is_empty() && !line.starts_with(';') && !line.starts_with('#'))
        .unwrap_or("");
    let compact: String = first_line
        .chars()
        .filter(|c| !c.is_whitespace() && *c != '-')
        .collect();

    if compact.is_empty() {
        return Err(ChuniError::Parse(
            "card id file is empty after stripping whitespace".to_string(),
        ));
    }

    if compact.len() == 20 && compact.chars().all(|c| c.is_ascii_digit()) {
        return Ok(compact);
    }

    if compact.len() == 16 && compact.chars().all(|c| c.is_ascii_hexdigit()) {
        return Ok(compact.to_ascii_uppercase());
    }

    Err(ChuniError::Parse(format!(
        "invalid card id format (expected 20 decimal digits or 16 hex FeliCa IDm, got len={})",
        compact.len()
    )))
}

fn get_ini_value<'a>(
    sections: &'a BTreeMap<String, BTreeMap<String, String>>,
    section_name: &str,
    key_name: &str,
) -> Option<&'a str> {
    for (sec, map) in sections {
        if sec.eq_ignore_ascii_case(section_name) {
            for (k, v) in map {
                if k.eq_ignore_ascii_case(key_name) {
                    return Some(v.as_str());
                }
            }
        }
    }
    None
}

fn split_host_and_port(raw: &str) -> (String, Option<u16>) {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return (String::new(), None);
    }

    // Preserve URL scheme if present (e.g. http://127.0.0.1:18080)
    if let Some(scheme_pos) = trimmed.find("://") {
        let rest = &trimmed[scheme_pos + 3..];
        let host_part = rest.split('/').next().unwrap_or(rest);
        if let Some((h, p)) = host_part.rsplit_once(':') {
            if let Ok(port) = p.parse::<u16>() {
                return (h.to_string(), Some(port));
            }
        }
        return (host_part.to_string(), None);
    }

    if let Some((h, p)) = trimmed.rsplit_once(':') {
        if !h.contains(':') {
            if let Ok(port) = p.parse::<u16>() {
                return (h.trim().to_string(), Some(port));
            }
        }
    }

    (trimmed.to_string(), None)
}

fn parse_ini_sections(content: &str) -> BTreeMap<String, BTreeMap<String, String>> {
    let mut sections: BTreeMap<String, BTreeMap<String, String>> = BTreeMap::new();
    let mut current_section = String::new();

    for raw_line in content.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with(';') || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') {
            if let Some(end_idx) = line.find(']') {
                let sec = line[1..end_idx].trim().to_string();
                if !sec.is_empty() {
                    current_section = sec.clone();
                    sections.entry(sec).or_default();
                }
                continue;
            }
        }
        if let Some((raw_key, raw_val)) = line.split_once('=') {
            let key = raw_key.trim().to_string();
            let val = raw_val.trim().to_string();
            if !key.is_empty() {
                sections
                    .entry(current_section.clone())
                    .or_default()
                    .insert(key, val);
            }
        }
    }

    sections
}

fn resolve_card_file(ini_dir: &Path, sections: &BTreeMap<String, BTreeMap<String, String>>) -> Option<PathBuf> {
    // 1. Explicit [aime] felicaPath / aimePath if configured
    for key in ["felicaPath", "felica_path", "aimePath", "aime_path"] {
        if let Some(custom) = get_ini_value(sections, "aime", key) {
            let custom = custom.trim();
            if !custom.is_empty() {
                let p = PathBuf::from(custom);
                let resolved = if p.is_absolute() { p } else { ini_dir.join(p) };
                if resolved.is_file() {
                    return Some(resolved);
                }
            }
        }
    }

    // 2. Standard sibling DEVICE/felica.txt (and case-insensitive fallback for Linux/Android)
    let candidates = [
        ini_dir.join("DEVICE").join("felica.txt"),
        ini_dir.join("device").join("felica.txt"),
        ini_dir.join("DEVICE").join("aime.txt"),
        ini_dir.join("device").join("aime.txt"),
    ];

    candidates.into_iter().find(|p| p.is_file())
}

fn normalize_path_string(p: &Path) -> String {
    p.to_string_lossy().replace('\\', "/")
}

/// Parse plaintext `segatools.ini` content directly with a base path reference.
pub fn parse_segatools_ini(content: &str, ini_path: &Path) -> ChuniResult<SegatoolsProfile> {
    let raw_sections = parse_ini_sections(content);
    let ini_dir = ini_path.parent().unwrap_or_else(|| Path::new("."));

    let default_server = get_ini_value(&raw_sections, "dns", "default")
        .unwrap_or("")
        .trim()
        .to_string();

    let raw_aime = get_ini_value(&raw_sections, "dns", "AimeDB")
        .or_else(|| get_ini_value(&raw_sections, "aime", "host"))
        .or_else(|| get_ini_value(&raw_sections, "aime", "server"))
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(default_server.as_str());

    let (aime_host, parsed_port) = split_host_and_port(raw_aime);

    let explicit_port = get_ini_value(&raw_sections, "aime", "port")
        .or_else(|| get_ini_value(&raw_sections, "dns", "aime_port"))
        .and_then(|s| s.trim().parse::<u16>().ok());

    let aime_port = explicit_port
        .or(parsed_port)
        .unwrap_or_else(|| if aime_host.is_empty() { 0 } else { DEFAULT_AIME_PORT });

    let keychip_id = get_ini_value(&raw_sections, "keychip", "id")
        .unwrap_or("")
        .trim()
        .to_string();

    let subnet = get_ini_value(&raw_sections, "keychip", "subnet")
        .unwrap_or("")
        .trim()
        .to_string();

    let felica_access_code = if let Some(card_path) = resolve_card_file(ini_dir, &raw_sections) {
        let bytes = fs::read(&card_path).map_err(|e| {
            ChuniError::Io(format!(
                "failed to read card file '{}': {e}",
                card_path.display()
            ))
        })?;
        let text = decode_text_lossless(&bytes);
        Some(normalize_and_validate_card_id(&text)?)
    } else {
        None
    };

    let offline_db_path = get_ini_value(&raw_sections, "chuniport", "offline_db_path")
        .or_else(|| get_ini_value(&raw_sections, "chuniport", "offline_db"))
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(|raw| {
            let p = PathBuf::from(raw);
            let resolved = if p.is_absolute() { p } else { ini_dir.join(p) };
            normalize_path_string(&resolved)
        });

    let network_codec_path = get_ini_value(&raw_sections, "chuniport", "network_codec_path")
        .or_else(|| get_ini_value(&raw_sections, "chuniport", "network_codec"))
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(|raw| {
            let p = PathBuf::from(raw);
            let resolved = if p.is_absolute() { p } else { ini_dir.join(p) };
            normalize_path_string(&resolved)
        })
        .or_else(|| {
            let candidate = ini_dir.join("network_codec.json");
            if candidate.is_file() {
                Some(normalize_path_string(&candidate))
            } else {
                None
            }
        });

    Ok(SegatoolsProfile {
        ini_path: normalize_path_string(ini_path),
        default_server,
        aime_host,
        aime_port,
        keychip_id,
        subnet,
        felica_access_code,
        offline_db_path,
        network_codec_path,
        raw_sections,
    })
}

/// Read and parse a plaintext `segatools.ini` file along with sibling `DEVICE/felica.txt`.
pub fn load_segatools_profile(ini_path: &Path) -> ChuniResult<SegatoolsProfile> {
    if !ini_path.is_file() {
        return Err(ChuniError::NotFound(format!(
            "segatools.ini not found at '{}'",
            ini_path.display()
        )));
    }
    let bytes = fs::read(ini_path).map_err(|e| {
        ChuniError::Io(format!(
            "failed to read segatools.ini '{}': {e}",
            ini_path.display()
        ))
    })?;
    let content = decode_text_lossless(&bytes);
    parse_segatools_ini(&content, ini_path)
}
