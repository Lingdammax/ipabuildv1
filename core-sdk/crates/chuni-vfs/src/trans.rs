use crate::version::decode_text_bytes;
use std::collections::HashMap;
use std::path::Path;

/// Key-value translation dictionary parsed from `chusan_trans.txt`.
#[derive(Debug, Clone, Default)]
pub struct TranslationTable {
    entries: HashMap<String, String>,
}

impl TranslationTable {
    pub fn new() -> Self {
        Self::default()
    }

    /// Parse translation text. Supports `src|dst` (primary), `src\tdst`, and `src=dst` fallbacks.
    pub fn parse_str(text: &str) -> Self {
        let mut table = Self::new();
        table.merge_str(text);
        table
    }

    pub fn parse_bytes(bytes: &[u8]) -> Self {
        let text = decode_text_bytes(bytes);
        Self::parse_str(&text)
    }

    pub fn from_file(path: &Path) -> std::io::Result<Self> {
        let bytes = std::fs::read(path)?;
        Ok(Self::parse_bytes(&bytes))
    }

    pub fn merge_str(&mut self, text: &str) {
        let cleaned = text.trim_start_matches('\u{feff}');
        for raw_line in cleaned.lines() {
            let line = raw_line.trim();
            if line.is_empty()
                || line.starts_with('#')
                || line.starts_with(';')
                || line.starts_with("//")
            {
                continue;
            }
            let pair = line
                .split_once('|')
                .or_else(|| line.split_once('\t'))
                .or_else(|| line.split_once('='));
            if let Some((src, dst)) = pair {
                let k = src.trim();
                let v = dst.trim();
                if !k.is_empty() && !v.is_empty() {
                    self.entries.insert(k.to_string(), v.to_string());
                }
            }
        }
    }

    pub fn get(&self, key: &str) -> Option<&str> {
        self.entries.get(key).map(|s| s.as_str())
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
}
