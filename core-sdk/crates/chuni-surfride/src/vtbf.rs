//! Zero-panic SEGA `VTBF` / `SRFF` / `vtc0` binary container & TLV field parser.

use crate::types::SrdColor;
use chuni_types::{ChuniError, ChuniResult};

/// Maximum allowed `vtc0` nesting depth (empirical corpus max is 8).
pub const MAX_TREE_DEPTH: usize = 32;

/// Struct-array control marker `field_id` values (`type_desc == 0x00`).
pub const FIELD_ARRAY_BEGIN: u8 = 0xFC;
pub const FIELD_ARRAY_END: u8 = 0xFD;
pub const FIELD_ARRAY_NEXT: u8 = 0xFE;

#[derive(Debug, Clone)]
pub enum VtbfValue {
    Marker,
    Bool(bool),
    Str(String),
    I8(i8),
    U8(u8),
    I16(i16),
    U16(u16),
    I32(i32),
    U32(u32),
    F32(f32),
    Bam(i32),
    Color(SrdColor),
    I64(i64),
    U64(u64),
    F64(f64),
    Bytes(Vec<u8>),
    VecI8(Vec<i8>),
    VecI16(Vec<i16>),
    VecU16(Vec<u16>),
    VecI32(Vec<i32>),
    VecU32(Vec<u32>),
    VecF32(Vec<f32>),
    VecBam(Vec<i32>),
    VecColor(Vec<SrdColor>),
    VecI64(Vec<i64>),
    VecU64(Vec<u64>),
    VecF64(Vec<f64>),
    VecBool(Vec<bool>),
}

#[derive(Debug, Clone)]
pub struct VtbfField {
    pub field_id: u8,
    pub type_desc: u8,
    pub value: VtbfValue,
}

#[derive(Debug, Clone)]
pub struct RawChunk {
    pub tag: [u8; 4],
    pub subchunk_count: u16,
    pub field_count: u16,
    pub fields: Vec<VtbfField>,
    pub children: Vec<RawChunk>,
}

impl RawChunk {
    #[inline]
    pub fn tag_str(&self) -> &str {
        std::str::from_utf8(&self.tag).unwrap_or("????")
    }
}

/// Read a Big-Endian 2-bit-prefix variable-length integer used by `type_desc == 0x02` strings.
pub fn read_vtbf_be_varint(buf: &[u8], cursor: &mut usize) -> ChuniResult<usize> {
    let b0 = *buf
        .get(*cursor)
        .ok_or_else(|| ChuniError::Parse("unexpected EOF in VTBF varint".to_string()))?;
    *cursor += 1;
    match b0 & 0xC0 {
        0x00 | 0x40 => Ok(b0 as usize),
        0x80 => {
            let b1 = *buf
                .get(*cursor)
                .ok_or_else(|| ChuniError::Parse("unexpected EOF in 2B VTBF varint".to_string()))?;
            *cursor += 1;
            Ok((((b0 & 0x3F) as usize) << 8) | (b1 as usize))
        }
        0xC0 => {
            if *cursor + 3 > buf.len() {
                return Err(ChuniError::Parse(
                    "unexpected EOF in 4B VTBF varint".to_string(),
                ));
            }
            let val = (((b0 & 0x3F) as usize) << 24)
                | ((buf[*cursor] as usize) << 16)
                | ((buf[*cursor + 1] as usize) << 8)
                | (buf[*cursor + 2] as usize);
            *cursor += 3;
            Ok(val)
        }
        _ => unreachable!(),
    }
}

/// Decode SurfRide string bytes: UTF-8 first, falling back to Shift-JIS (`cp932`).
pub fn decode_srd_string(raw: &[u8]) -> String {
    if let Ok(s) = std::str::from_utf8(raw) {
        s.to_string()
    } else {
        let (cow, _, _) = encoding_rs::SHIFT_JIS.decode(raw);
        cow.into_owned()
    }
}

#[inline]
fn read_bytes<'a>(buf: &'a [u8], cursor: &mut usize, len: usize) -> ChuniResult<&'a [u8]> {
    let end = cursor
        .checked_add(len)
        .ok_or_else(|| ChuniError::Parse("VTBF cursor overflow".to_string()))?;
    if end > buf.len() {
        return Err(ChuniError::Parse(format!(
            "unexpected EOF reading {len} bytes at offset {} (len {})",
            *cursor,
            buf.len()
        )));
    }
    let slice = &buf[*cursor..end];
    *cursor = end;
    Ok(slice)
}

#[inline]
fn read_u8(buf: &[u8], cursor: &mut usize) -> ChuniResult<u8> {
    Ok(read_bytes(buf, cursor, 1)?[0])
}

#[inline]
fn read_i16(buf: &[u8], cursor: &mut usize) -> ChuniResult<i16> {
    let b = read_bytes(buf, cursor, 2)?;
    Ok(i16::from_le_bytes([b[0], b[1]]))
}

#[inline]
fn read_u16(buf: &[u8], cursor: &mut usize) -> ChuniResult<u16> {
    let b = read_bytes(buf, cursor, 2)?;
    Ok(u16::from_le_bytes([b[0], b[1]]))
}

#[inline]
fn read_i32(buf: &[u8], cursor: &mut usize) -> ChuniResult<i32> {
    let b = read_bytes(buf, cursor, 4)?;
    Ok(i32::from_le_bytes([b[0], b[1], b[2], b[3]]))
}

#[inline]
fn read_u32(buf: &[u8], cursor: &mut usize) -> ChuniResult<u32> {
    let b = read_bytes(buf, cursor, 4)?;
    Ok(u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
}

#[inline]
fn read_f32(buf: &[u8], cursor: &mut usize) -> ChuniResult<f32> {
    let b = read_bytes(buf, cursor, 4)?;
    Ok(f32::from_le_bytes([b[0], b[1], b[2], b[3]]))
}

#[inline]
fn read_i64(buf: &[u8], cursor: &mut usize) -> ChuniResult<i64> {
    let b = read_bytes(buf, cursor, 8)?;
    Ok(i64::from_le_bytes([
        b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
    ]))
}

#[inline]
fn read_u64(buf: &[u8], cursor: &mut usize) -> ChuniResult<u64> {
    let b = read_bytes(buf, cursor, 8)?;
    Ok(u64::from_le_bytes([
        b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
    ]))
}

#[inline]
fn read_f64(buf: &[u8], cursor: &mut usize) -> ChuniResult<f64> {
    let b = read_bytes(buf, cursor, 8)?;
    Ok(f64::from_le_bytes([
        b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
    ]))
}

fn scalar_elem_size(base: u8) -> ChuniResult<usize> {
    match base {
        0x01 | 0x03 | 0x04 => Ok(1),
        0x05 | 0x06 => Ok(2),
        0x08 | 0x09 | 0x0A | 0x0B | 0x0C => Ok(4),
        0x0D | 0x0E | 0x0F => Ok(8),
        _ => Err(ChuniError::Parse(format!(
            "unsupported VTBF fixed-element base type 0x{base:02X}"
        ))),
    }
}

fn read_repeated_scalars(
    buf: &[u8],
    cursor: &mut usize,
    base: u8,
    count: usize,
) -> ChuniResult<VtbfValue> {
    let elem_sz = scalar_elem_size(base)?;
    let total_bytes = count
        .checked_mul(elem_sz)
        .ok_or_else(|| ChuniError::Parse("VTBF array byte length overflow".to_string()))?;
    if *cursor + total_bytes > buf.len() {
        return Err(ChuniError::Parse(format!(
            "VTBF array/vec of {count} x {elem_sz}B exceeds field stream bounds"
        )));
    }

    match base {
        0x01 => {
            let raw = read_bytes(buf, cursor, count)?;
            Ok(VtbfValue::VecBool(raw.iter().map(|&b| b != 0).collect()))
        }
        0x03 => {
            let raw = read_bytes(buf, cursor, count)?;
            Ok(VtbfValue::VecI8(raw.iter().map(|&b| b as i8).collect()))
        }
        0x04 => {
            let raw = read_bytes(buf, cursor, count)?;
            Ok(VtbfValue::Bytes(raw.to_vec()))
        }
        0x05 => {
            let mut out = Vec::with_capacity(count);
            for _ in 0..count {
                out.push(read_i16(buf, cursor)?);
            }
            Ok(VtbfValue::VecI16(out))
        }
        0x06 => {
            let mut out = Vec::with_capacity(count);
            for _ in 0..count {
                out.push(read_u16(buf, cursor)?);
            }
            Ok(VtbfValue::VecU16(out))
        }
        0x08 => {
            let mut out = Vec::with_capacity(count);
            for _ in 0..count {
                out.push(read_i32(buf, cursor)?);
            }
            Ok(VtbfValue::VecI32(out))
        }
        0x09 => {
            let mut out = Vec::with_capacity(count);
            for _ in 0..count {
                out.push(read_u32(buf, cursor)?);
            }
            Ok(VtbfValue::VecU32(out))
        }
        0x0A => {
            let mut out = Vec::with_capacity(count);
            for _ in 0..count {
                out.push(read_f32(buf, cursor)?);
            }
            Ok(VtbfValue::VecF32(out))
        }
        0x0B => {
            let mut out = Vec::with_capacity(count);
            for _ in 0..count {
                out.push(read_i32(buf, cursor)?);
            }
            Ok(VtbfValue::VecBam(out))
        }
        0x0C => {
            let mut out = Vec::with_capacity(count);
            for _ in 0..count {
                let b = read_bytes(buf, cursor, 4)?;
                out.push(SrdColor::from_argb_bytes([b[0], b[1], b[2], b[3]]));
            }
            Ok(VtbfValue::VecColor(out))
        }
        0x0D => {
            let mut out = Vec::with_capacity(count);
            for _ in 0..count {
                out.push(read_i64(buf, cursor)?);
            }
            Ok(VtbfValue::VecI64(out))
        }
        0x0E => {
            let mut out = Vec::with_capacity(count);
            for _ in 0..count {
                out.push(read_u64(buf, cursor)?);
            }
            Ok(VtbfValue::VecU64(out))
        }
        0x0F => {
            let mut out = Vec::with_capacity(count);
            for _ in 0..count {
                out.push(read_f64(buf, cursor)?);
            }
            Ok(VtbfValue::VecF64(out))
        }
        _ => Err(ChuniError::Parse(format!(
            "unsupported VTBF repeated base type 0x{base:02X}"
        ))),
    }
}

fn read_vtbf_field(buf: &[u8], cursor: &mut usize) -> ChuniResult<VtbfField> {
    let field_id = read_u8(buf, cursor)?;
    let type_desc = read_u8(buf, cursor)?;
    let modifier = type_desc & 0xC0;
    let base = type_desc & 0x3F;

    let value = match modifier {
        0x00 => match base {
            0x00 => VtbfValue::Marker,
            0x01 => VtbfValue::Bool(read_u8(buf, cursor)? != 0),
            0x02 => {
                let len = read_vtbf_be_varint(buf, cursor)?;
                let raw = read_bytes(buf, cursor, len)?;
                VtbfValue::Str(decode_srd_string(raw))
            }
            0x03 => VtbfValue::I8(read_u8(buf, cursor)? as i8),
            0x04 => VtbfValue::U8(read_u8(buf, cursor)?),
            0x05 => VtbfValue::I16(read_i16(buf, cursor)?),
            0x06 => VtbfValue::U16(read_u16(buf, cursor)?),
            0x08 => VtbfValue::I32(read_i32(buf, cursor)?),
            0x09 => VtbfValue::U32(read_u32(buf, cursor)?),
            0x0A => VtbfValue::F32(read_f32(buf, cursor)?),
            0x0B => VtbfValue::Bam(read_i32(buf, cursor)?),
            0x0C => {
                let b = read_bytes(buf, cursor, 4)?;
                VtbfValue::Color(SrdColor::from_argb_bytes([b[0], b[1], b[2], b[3]]))
            }
            0x0D => VtbfValue::I64(read_i64(buf, cursor)?),
            0x0E => VtbfValue::U64(read_u64(buf, cursor)?),
            0x0F => VtbfValue::F64(read_f64(buf, cursor)?),
            _ => {
                return Err(ChuniError::Parse(format!(
                    "unknown VTBF scalar type_desc 0x{type_desc:02X} for field 0x{field_id:02X}"
                )));
            }
        },
        0x40 => {
            let vec_sub = read_u8(buf, cursor)?;
            let elem_count = match vec_sub {
                0x00 => 2,
                0x01 => 3,
                0x02 => 4,
                0x03 => 16,
                n => (n as usize) + 2,
            };
            read_repeated_scalars(buf, cursor, base, elem_count)?
        }
        0x80 => {
            let count_bits = read_u8(buf, cursor)?;
            let count = match count_bits {
                0x08 => (read_u8(buf, cursor)? as usize) + 1,
                0x10 => (read_u16(buf, cursor)? as usize) + 1,
                0x20 => (read_u32(buf, cursor)? as usize)
                    .checked_add(1)
                    .ok_or_else(|| ChuniError::Parse("VTBF 32-bit array count overflow".into()))?,
                _ => {
                    return Err(ChuniError::Parse(format!(
                        "unsupported VTBF array count_bits 0x{count_bits:02X}"
                    )));
                }
            };
            read_repeated_scalars(buf, cursor, base, count)?
        }
        _ => {
            return Err(ChuniError::Parse(format!(
                "unsupported VTBF type_desc modifier 0x{type_desc:02X}"
            )));
        }
    };

    Ok(VtbfField {
        field_id,
        type_desc,
        value,
    })
}

/// Parse an entire `.srd` (`VTBF` / `SRFF` / `vtc0`) byte buffer into a validated root `RawChunk`
/// (`SRCK`), returning `(root, total_chunks, total_fields)`.
pub fn parse_vtbf_tree(bytes: &[u8]) -> ChuniResult<(RawChunk, usize, usize)> {
    if bytes.len() < 16 {
        return Err(ChuniError::Parse(format!(
            "SRD file too short ({} bytes, need >= 16)",
            bytes.len()
        )));
    }
    if &bytes[0..4] != b"VTBF" {
        return Err(ChuniError::Parse(
            "invalid SRD magic: expected 'VTBF'".to_string(),
        ));
    }
    let header_len = u32::from_le_bytes([bytes[4], bytes[5], bytes[6], bytes[7]]) as usize;
    if header_len < 16 || header_len > bytes.len() {
        return Err(ChuniError::Parse(format!(
            "invalid VTBF header_len {header_len} (file len {})",
            bytes.len()
        )));
    }
    if &bytes[8..12] != b"SRFF" {
        return Err(ChuniError::Parse(
            "invalid SRD sub-magic: expected 'SRFF'".to_string(),
        ));
    }
    if bytes[15] != b'L' {
        return Err(ChuniError::Parse(format!(
            "unsupported SRD endianness marker 0x{:02X} (expected 'L')",
            bytes[15]
        )));
    }

    let mut pos = header_len;
    let mut stack: Vec<(RawChunk, usize)> = Vec::with_capacity(16);
    let mut roots: Vec<RawChunk> = Vec::new();
    let mut total_chunks = 0usize;
    let mut total_fields = 0usize;

    while pos < bytes.len() {
        if pos + 16 > bytes.len() {
            return Err(ChuniError::Parse(format!(
                "truncated vtc0 chunk header at offset 0x{pos:X}"
            )));
        }
        if &bytes[pos..pos + 4] != b"vtc0" {
            return Err(ChuniError::Parse(format!(
                "expected 'vtc0' magic at offset 0x{pos:X}, got {:02X?}",
                &bytes[pos..pos + 4]
            )));
        }
        let payload_len =
            u32::from_le_bytes([bytes[pos + 4], bytes[pos + 5], bytes[pos + 6], bytes[pos + 7]])
                as usize;
        if payload_len < 8 {
            return Err(ChuniError::Parse(format!(
                "invalid vtc0 payload_len {payload_len} (< 8) at offset 0x{pos:X}"
            )));
        }
        let chunk_end = pos
            .checked_add(8)
            .and_then(|v| v.checked_add(payload_len))
            .ok_or_else(|| ChuniError::Parse("vtc0 chunk end offset overflow".to_string()))?;
        if chunk_end > bytes.len() {
            return Err(ChuniError::Parse(format!(
                "vtc0 chunk at offset 0x{pos:X} extends beyond EOF ({chunk_end} > {})",
                bytes.len()
            )));
        }

        let tag = [
            bytes[pos + 8],
            bytes[pos + 9],
            bytes[pos + 10],
            bytes[pos + 11],
        ];
        let subchunk_count = u16::from_le_bytes([bytes[pos + 12], bytes[pos + 13]]);
        let field_count = u16::from_le_bytes([bytes[pos + 14], bytes[pos + 15]]);

        let field_stream = &bytes[pos + 16..chunk_end];
        let mut cursor = 0usize;
        let mut fields = Vec::with_capacity(field_count as usize);
        for _ in 0..field_count {
            fields.push(read_vtbf_field(field_stream, &mut cursor)?);
        }
        if cursor != field_stream.len() {
            return Err(ChuniError::Parse(format!(
                "vtc0 chunk '{}' at 0x{pos:X} left {} unconsumed bytes after {} fields",
                std::str::from_utf8(&tag).unwrap_or("????"),
                field_stream.len() - cursor,
                field_count
            )));
        }

        total_chunks += 1;
        total_fields += fields.len();
        pos = chunk_end;

        let chunk = RawChunk {
            tag,
            subchunk_count,
            field_count,
            fields,
            children: Vec::with_capacity(subchunk_count as usize),
        };

        if subchunk_count > 0 {
            if stack.len() + 1 > MAX_TREE_DEPTH {
                return Err(ChuniError::Parse(format!(
                    "vtc0 tree depth exceeds MAX_TREE_DEPTH ({MAX_TREE_DEPTH})"
                )));
            }
            stack.push((chunk, subchunk_count as usize));
        } else {
            let mut completed = chunk;
            loop {
                if let Some((parent, rem)) = stack.last_mut() {
                    parent.children.push(completed);
                    *rem -= 1;
                    if *rem == 0 {
                        completed = stack.pop().expect("stack non-empty").0;
                    } else {
                        break;
                    }
                } else {
                    roots.push(completed);
                    break;
                }
            }
        }
    }

    if !stack.is_empty() {
        return Err(ChuniError::Parse(format!(
            "unclosed vtc0 parent chunks at EOF (stack depth {})",
            stack.len()
        )));
    }
    if roots.len() != 1 {
        return Err(ChuniError::Parse(format!(
            "expected exactly 1 root vtc0 chunk, found {}",
            roots.len()
        )));
    }
    let root = roots.pop().expect("1 root");
    if &root.tag != b"SRCK" {
        return Err(ChuniError::Parse(format!(
            "expected root chunk tag 'SRCK', got '{}'",
            root.tag_str()
        )));
    }

    Ok((root, total_chunks, total_fields))
}

/// Split a struct-array field stream (`NODE`, `TRS2`, `TRS3`, or `SLIC` which omits leading `0xFC`)
/// into slices of fields per record.
pub fn split_struct_records(fields: &[VtbfField]) -> Vec<&[VtbfField]> {
    let mut records = Vec::new();
    let mut start = 0usize;

    // Optional leading 0xFC (ARRAY_BEGIN); omitted by all 983 SLIC chunks!
    if let Some(first) = fields.first() {
        if first.type_desc == 0x00 && first.field_id == FIELD_ARRAY_BEGIN {
            start = 1;
        }
    }

    let mut cur_start = start;
    for (i, f) in fields.iter().enumerate().skip(start) {
        if f.type_desc == 0x00 && f.field_id == FIELD_ARRAY_NEXT {
            records.push(&fields[cur_start..i]);
            cur_start = i + 1;
        } else if f.type_desc == 0x00 && f.field_id == FIELD_ARRAY_END {
            if cur_start < i {
                records.push(&fields[cur_start..i]);
            }
            return records;
        }
    }

    if cur_start < fields.len() {
        records.push(&fields[cur_start..]);
    }
    records
}
