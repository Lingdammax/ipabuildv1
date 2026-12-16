//! Text decoding helpers for `.c2s` chart payloads (UTF-8, UTF-8 BOM, Shift-JIS).

use encoding_rs::SHIFT_JIS;

/// Decodes raw `.c2s` bytes into a UTF-8 `String`.
///
/// Strategy:
/// 1. Strip UTF-8 BOM (`0xEF 0xBB 0xBF`) if present.
/// 2. Try strict UTF-8 decoding first (all 8,205 official corpus charts are UTF-8).
/// 3. Fallback to Shift-JIS (`encoding_rs::SHIFT_JIS`) for legacy / custom Japanese charts.
/// 4. Returns `(decoded_text, encoding_name, had_replacement_chars)`.
pub fn decode_c2s_bytes(input: &[u8]) -> (String, &'static str, bool) {
    let bytes = input.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(input);

    if let Ok(s) = std::str::from_utf8(bytes) {
        let enc = if bytes.len() != input.len() {
            "utf-8-bom"
        } else {
            "utf-8"
        };
        return (s.to_owned(), enc, false);
    }

    let (cow, _, had_errors) = SHIFT_JIS.decode(bytes);
    (cow.into_owned(), "shift_jis", had_errors)
}
