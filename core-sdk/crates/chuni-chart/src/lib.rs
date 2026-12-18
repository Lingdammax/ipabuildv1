//! Plaintext `.c2s` chart parser and dual-view timeline compiler.
//!
//! Owned by `neon-chart`. Re-exports `chuni_types::*` and exposes:
//! - [`ChartCompileOpts`]
//! - [`parse_and_compile_c2s`] (raw bytes: UTF-8 / UTF-8 BOM / Shift-JIS)
//! - [`compile_c2s`] (UTF-8 `&str`)
//! - [`parse_c2s`] (low-level AST parser)

pub mod compiler;
pub mod decode;
pub mod parser;
pub mod timeline;

#[cfg(test)]
mod tests;

pub use chuni_types::*;
pub use compiler::{
    catmull_rom, compile_raw_chart, compute_progjudge_step_ticks, fold_step, interpolate_path,
    ChartCompileOpts,
};
pub use decode::decode_c2s_bytes;
pub use parser::{parse_c2s, RawChart, RawHeader, RawNote, RawNoteOp};
pub use timeline::Timeline;

/// Parses and compiles a plaintext `.c2s` chart string into a [`CompiledChart`].
pub fn compile_c2s(
    raw: &str,
    music_id: i32,
    diff_idx: i32,
    constant: f64,
    opts: &ChartCompileOpts,
) -> ChuniResult<CompiledChart> {
    if raw.trim().is_empty() {
        return Err(ChuniError::Parse("empty .c2s chart input".to_string()));
    }
    let parsed = parse_c2s(raw);
    Ok(compile_raw_chart(&parsed, music_id, diff_idx, constant, opts))
}

/// Decodes raw `.c2s` bytes (UTF-8, UTF-8 BOM, or Shift-JIS), parses all directives and notes,
/// and compiles a dual-view [`CompiledChart`].
pub fn parse_and_compile_c2s(
    input: &[u8],
    music_id: i32,
    diff_idx: i32,
    constant: f64,
    opts: &ChartCompileOpts,
) -> ChuniResult<CompiledChart> {
    if input.is_empty() {
        return Err(ChuniError::Parse("empty .c2s byte input".to_string()));
    }
    let (decoded, enc, had_errors) = decode_c2s_bytes(input);
    let mut compiled = compile_c2s(&decoded, music_id, diff_idx, constant, opts)?;
    if had_errors {
        compiled.warnings.push(format!(
            "decoder ({}) encountered invalid byte sequences and inserted replacement characters",
            enc
        ));
    }
    Ok(compiled)
}
