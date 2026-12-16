use chuni_types::{ChuniError, ChuniResult};

#[inline]
pub(crate) fn read_u16_le(buf: &[u8], off: usize) -> ChuniResult<u16> {
    let slice = buf
        .get(off..off + 2)
        .ok_or_else(|| ChuniError::Parse(format!("unexpected EOF reading u16 at 0x{off:x}")))?;
    Ok(u16::from_le_bytes([slice[0], slice[1]]))
}

#[inline]
pub(crate) fn read_i16_le(buf: &[u8], off: usize) -> ChuniResult<i16> {
    let slice = buf
        .get(off..off + 2)
        .ok_or_else(|| ChuniError::Parse(format!("unexpected EOF reading i16 at 0x{off:x}")))?;
    Ok(i16::from_le_bytes([slice[0], slice[1]]))
}

#[inline]
pub(crate) fn read_u32_le(buf: &[u8], off: usize) -> ChuniResult<u32> {
    let slice = buf
        .get(off..off + 4)
        .ok_or_else(|| ChuniError::Parse(format!("unexpected EOF reading u32 at 0x{off:x}")))?;
    Ok(u32::from_le_bytes([slice[0], slice[1], slice[2], slice[3]]))
}

#[inline]
pub(crate) fn read_f32_le(buf: &[u8], off: usize) -> ChuniResult<f32> {
    let slice = buf
        .get(off..off + 4)
        .ok_or_else(|| ChuniError::Parse(format!("unexpected EOF reading f32 at 0x{off:x}")))?;
    Ok(f32::from_le_bytes([slice[0], slice[1], slice[2], slice[3]]))
}

/// Decode a NUL-terminated byte slice as UTF-8, falling back to Shift-JIS.
pub(crate) fn decode_cstr_bytes(bytes: &[u8]) -> String {
    let end = bytes.iter().position(|&b| b == 0).unwrap_or(bytes.len());
    let raw = &bytes[..end];
    match std::str::from_utf8(raw) {
        Ok(s) => s.to_string(),
        Err(_) => {
            let (cow, _, _) = encoding_rs::SHIFT_JIS.decode(raw);
            cow.into_owned()
        }
    }
}

/// Strip the last file extension (if any) and lowercase ASCII for case-insensitive lookup.
pub(crate) fn stem_lower(name: &str) -> String {
    let base = name.rsplit(['/', '\\']).next().unwrap_or(name);
    let stem = match base.rsplit_once('.') {
        Some((s, _)) if !s.is_empty() => s,
        _ => base,
    };
    stem.to_ascii_lowercase()
}

/// Calculate exact byte length of an embedded or standalone `DDS ` payload from its header.
///
/// Follows the frozen specification in `specs/svo_afb_uvc_spec.md` Section 2.1.4.
pub fn calc_dds_byte_len(buf: &[u8], dds_offset: usize) -> ChuniResult<usize> {
    let hdr_end = dds_offset
        .checked_add(128)
        .ok_or_else(|| ChuniError::Parse("DDS offset overflow".to_string()))?;
    if hdr_end > buf.len() {
        return Err(ChuniError::Parse(format!(
            "truncated DDS header at 0x{dds_offset:x} (buf len {})",
            buf.len()
        )));
    }
    if &buf[dds_offset..dds_offset + 4] != b"DDS " {
        return Err(ChuniError::Parse(format!(
            "invalid DDS magic at 0x{dds_offset:x}: {:02X?}",
            &buf[dds_offset..dds_offset + 4]
        )));
    }

    let dw_size = read_u32_le(buf, dds_offset + 4)?;
    if dw_size != 124 {
        return Err(ChuniError::Parse(format!(
            "invalid DDS_HEADER.dwSize {dw_size} (expected 124) at 0x{dds_offset:x}"
        )));
    }
    let dw_flags = read_u32_le(buf, dds_offset + 8)?;
    let height = read_u32_le(buf, dds_offset + 12)?;
    let width = read_u32_le(buf, dds_offset + 16)?;
    if !(1..=32768).contains(&width) || !(1..=32768).contains(&height) {
        return Err(ChuniError::Parse(format!(
            "invalid DDS dimensions {width}x{height} at 0x{dds_offset:x}"
        )));
    }
    let depth = read_u32_le(buf, dds_offset + 24)?;
    let mip_map_count = read_u32_le(buf, dds_offset + 28)?;

    let pf_size = read_u32_le(buf, dds_offset + 76)?;
    if pf_size != 32 {
        return Err(ChuniError::Parse(format!(
            "invalid DDS_PIXELFORMAT.dwSize {pf_size} (expected 32) at 0x{dds_offset:x}"
        )));
    }
    let pf_flags = read_u32_le(buf, dds_offset + 80)?;
    let fourcc = &buf[dds_offset + 84..dds_offset + 88];
    let rgb_bit_count = read_u32_le(buf, dds_offset + 88)?;
    let caps2 = read_u32_le(buf, dds_offset + 112)?;

    let (hdr_len, array_size, is_block, block_bytes, bpp): (usize, u32, bool, usize, u32) =
        if (pf_flags & 0x4) != 0 && fourcc == b"DX10" {
            let dx10_end = dds_offset
                .checked_add(148)
                .ok_or_else(|| ChuniError::Parse("DDS DX10 offset overflow".to_string()))?;
            if dx10_end > buf.len() {
                return Err(ChuniError::Parse(format!(
                    "truncated DDS DX10 header at 0x{dds_offset:x}"
                )));
            }
            let dxgi_format = read_u32_le(buf, dds_offset + 128)?;
            let array_size = read_u32_le(buf, dds_offset + 140)?.max(1);
            let (is_block, block_bytes, bpp) = match dxgi_format {
                70..=72 | 79..=81 => (true, 8, 0),
                73..=78 | 82..=84 | 94..=99 => (true, 16, 0),
                9..=14 => (false, 0, 64),
                24..=32 | 87..=93 => (false, 0, 32),
                48..=59 | 85..=86 | 115 => (false, 0, 16),
                60..=65 => (false, 0, 8),
                other => {
                    return Err(ChuniError::Parse(format!(
                        "unsupported DDS DXGI format {other} at 0x{dds_offset:x}"
                    )));
                }
            };
            (148, array_size, is_block, block_bytes, bpp)
        } else if (pf_flags & 0x4) != 0 {
            let (is_block, block_bytes, bpp) = match fourcc {
                b"DXT1" | b"ATI1" | b"BC4U" | b"BC4S" => (true, 8, 0),
                b"DXT2" | b"DXT3" | b"DXT4" | b"DXT5" | b"ATI2" | b"BC5U" | b"BC5S" => {
                    (true, 16, 0)
                }
                [36, 0, 0, 0] => (false, 0, 64),
                other => {
                    return Err(ChuniError::Parse(format!(
                        "unsupported DDS FourCC {:02X?} at 0x{dds_offset:x}",
                        other
                    )));
                }
            };
            (128, 1, is_block, block_bytes, bpp)
        } else {
            if !matches!(rgb_bit_count, 8 | 16 | 24 | 32) {
                return Err(ChuniError::Parse(format!(
                    "unsupported uncompressed DDS rgb_bit_count {rgb_bit_count} at 0x{dds_offset:x}"
                )));
            }
            (128, 1, false, 0, rgb_bit_count)
        };

    let faces: u32 = if (caps2 & 0x0200) != 0 {
        let mask = (caps2 >> 10) & 0x3F;
        if mask > 0 {
            mask.count_ones()
        } else {
            6
        }
    } else {
        1
    };

    let levels = if mip_map_count > 0 { mip_map_count } else { 1 };
    let mut cw = width.max(1);
    let mut ch = height.max(1);
    let mut cd = if (dw_flags & 0x0080_0000) != 0 && depth > 0 {
        depth
    } else {
        1
    };
    let mut chain_bytes: usize = 0;

    for _ in 0..levels {
        let level_bytes = if is_block {
            let bw = (cw as usize).div_ceil(4).max(1);
            let bh = (ch as usize).div_ceil(4).max(1);
            bw.checked_mul(bh)
                .and_then(|v| v.checked_mul(block_bytes))
                .and_then(|v| v.checked_mul(cd as usize))
                .ok_or_else(|| ChuniError::Parse("DDS block size overflow".to_string()))?
        } else {
            let row_bytes = ((cw as usize) * (bpp as usize)).div_ceil(8);
            row_bytes
                .checked_mul(ch as usize)
                .and_then(|v| v.checked_mul(cd as usize))
                .ok_or_else(|| ChuniError::Parse("DDS uncompressed size overflow".to_string()))?
        };
        chain_bytes = chain_bytes
            .checked_add(level_bytes)
            .ok_or_else(|| ChuniError::Parse("DDS mip chain size overflow".to_string()))?;
        cw = (cw >> 1).max(1);
        ch = (ch >> 1).max(1);
        cd = (cd >> 1).max(1);
    }

    let total_surface = chain_bytes
        .checked_mul(faces as usize)
        .and_then(|v| v.checked_mul(array_size as usize))
        .ok_or_else(|| ChuniError::Parse("DDS surface array overflow".to_string()))?;
    hdr_len
        .checked_add(total_surface)
        .ok_or_else(|| ChuniError::Parse("DDS total byte len overflow".to_string()))
}

/// Detect a concise canonical pixel format label from raw DDS bytes (e.g. `"A8R8G8B8"`, `"R8G8B8"`, `"DXT1"`, `"DXT3"`, `"DXT5"`).
pub fn detect_dds_pixel_format(dds_bytes: &[u8]) -> String {
    if dds_bytes.len() < 128 || &dds_bytes[0..4] != b"DDS " {
        return "UNKNOWN".to_string();
    }
    let pf_flags = read_u32_le(dds_bytes, 80).unwrap_or(0);
    let fourcc = &dds_bytes[84..88];
    let rgb_bits = read_u32_le(dds_bytes, 88).unwrap_or(0);
    let a_mask = read_u32_le(dds_bytes, 104).unwrap_or(0);

    if (pf_flags & 0x4) != 0 {
        if fourcc == b"DX10" && dds_bytes.len() >= 148 {
            let dxgi = read_u32_le(dds_bytes, 128).unwrap_or(0);
            return format!("DX10({dxgi})");
        }
        if fourcc.iter().all(|b| b.is_ascii_graphic()) {
            return String::from_utf8_lossy(fourcc).into_owned();
        }
        return format!(
            "FOURCC({:02X}{:02X}{:02X}{:02X})",
            fourcc[0], fourcc[1], fourcc[2], fourcc[3]
        );
    }

    match (rgb_bits, a_mask != 0) {
        (32, true) => "A8R8G8B8".to_string(),
        (32, false) => "X8R8G8B8".to_string(),
        (24, _) => "R8G8B8".to_string(),
        (16, true) => "A4R4G4B4".to_string(),
        (16, false) => "R5G6B5".to_string(),
        (8, _) => "A8".to_string(),
        _ => format!("RAW_{rgb_bits}BPP"),
    }
}
