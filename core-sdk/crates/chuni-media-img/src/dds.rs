//! Clean-room DDS (DX9 bitmask/FourCC + DX10 DXGI) decoder to RGBA8888.

use crate::bcn::{decode_bcn, BcFormat};
use crate::DecodedRgba;
use chuni_types::{ChuniError, ChuniResult};
use ddsfile::{Dds, DxgiFormat, FourCC, PixelFormatFlags};
use std::io::Cursor;

const FOURCC_BC5U: u32 = 0x55354342; // b"BC5U"

/// Decode a standard unencrypted DDS buffer (magic `b"DDS "`) into RGBA8888.
pub fn decode_dds_bytes(bytes: &[u8]) -> ChuniResult<DecodedRgba> {
    if bytes.len() < 128 || &bytes[0..4] != b"DDS " {
        return Err(ChuniError::Media(
            "invalid DDS header or missing 'DDS ' magic".to_string(),
        ));
    }

    let dds = Dds::read(Cursor::new(bytes))
        .map_err(|e| ChuniError::Media(format!("failed to parse DDS header: {e}")))?;

    let width = dds.get_width();
    let height = dds.get_height();
    if width == 0 || height == 0 {
        return Err(ChuniError::Media(format!(
            "invalid DDS dimensions: {}x{}",
            width, height
        )));
    }
    if width > 32768 || height > 32768 {
        return Err(ChuniError::Media(format!(
            "DDS dimensions exceed safety limit: {}x{}",
            width, height
        )));
    }

    let pitch = dds.header.pitch;
    let data = &dds.data;

    let rgba = if let Some(ref h10) = dds.header10 {
        decode_dxgi(h10.dxgi_format, data, width, height, pitch)?
    } else if let Some(ref fourcc) = dds.header.spf.fourcc {
        decode_fourcc(fourcc.0, data, width, height, pitch)?
    } else {
        decode_dx9_uncompressed(&dds, bytes, width, height, pitch)?
    };

    let expected_len = (width as usize)
        .checked_mul(height as usize)
        .and_then(|n| n.checked_mul(4))
        .ok_or_else(|| ChuniError::Media("RGBA size overflow".to_string()))?;

    if rgba.len() != expected_len {
        return Err(ChuniError::Media(format!(
            "decoded DDS RGBA length mismatch: got {}, expected {} ({}x{})",
            rgba.len(),
            expected_len,
            width,
            height
        )));
    }

    Ok(DecodedRgba {
        width,
        height,
        rgba,
    })
}

fn decode_fourcc(
    fourcc: u32,
    data: &[u8],
    width: u32,
    height: u32,
    pitch: Option<u32>,
) -> ChuniResult<Vec<u8>> {
    match fourcc {
        FourCC::DXT1 => decode_bcn(data, width, height, BcFormat::Bc1),
        FourCC::DXT2 => decode_bcn(data, width, height, BcFormat::Bc2 { premultiplied: true }),
        FourCC::DXT3 => decode_bcn(data, width, height, BcFormat::Bc2 { premultiplied: false }),
        FourCC::DXT4 => decode_bcn(data, width, height, BcFormat::Bc3 { premultiplied: true }),
        FourCC::DXT5 => decode_bcn(data, width, height, BcFormat::Bc3 { premultiplied: false }),
        FourCC::ATI1 | FourCC::BC4_UNORM => {
            decode_bcn(data, width, height, BcFormat::Bc4 { signed: false })
        }
        FourCC::BC4_SNORM => decode_bcn(data, width, height, BcFormat::Bc4 { signed: true }),
        FourCC::ATI2 | FOURCC_BC5U => {
            decode_bcn(data, width, height, BcFormat::Bc5 { signed: false })
        }
        FourCC::BC5_SNORM => decode_bcn(data, width, height, BcFormat::Bc5 { signed: true }),
        FourCC::A16B16G16R16 => decode_rgba16_unorm(data, width, height, pitch),
        other => {
            let tag = other.to_le_bytes();
            let printable = String::from_utf8_lossy(&tag);
            Err(ChuniError::Media(format!(
                "unsupported DDS FourCC: 0x{other:08x} ('{printable}')"
            )))
        }
    }
}

fn decode_dxgi(
    fmt: DxgiFormat,
    data: &[u8],
    width: u32,
    height: u32,
    pitch: Option<u32>,
) -> ChuniResult<Vec<u8>> {
    match fmt {
        DxgiFormat::BC1_Typeless | DxgiFormat::BC1_UNorm | DxgiFormat::BC1_UNorm_sRGB => {
            decode_bcn(data, width, height, BcFormat::Bc1)
        }
        DxgiFormat::BC2_Typeless | DxgiFormat::BC2_UNorm | DxgiFormat::BC2_UNorm_sRGB => {
            decode_bcn(data, width, height, BcFormat::Bc2 { premultiplied: false })
        }
        DxgiFormat::BC3_Typeless | DxgiFormat::BC3_UNorm | DxgiFormat::BC3_UNorm_sRGB => {
            decode_bcn(data, width, height, BcFormat::Bc3 { premultiplied: false })
        }
        DxgiFormat::BC4_Typeless | DxgiFormat::BC4_UNorm => {
            decode_bcn(data, width, height, BcFormat::Bc4 { signed: false })
        }
        DxgiFormat::BC4_SNorm => decode_bcn(data, width, height, BcFormat::Bc4 { signed: true }),
        DxgiFormat::BC5_Typeless | DxgiFormat::BC5_UNorm => {
            decode_bcn(data, width, height, BcFormat::Bc5 { signed: false })
        }
        DxgiFormat::BC5_SNorm => decode_bcn(data, width, height, BcFormat::Bc5 { signed: true }),
        DxgiFormat::BC7_Typeless | DxgiFormat::BC7_UNorm | DxgiFormat::BC7_UNorm_sRGB => {
            decode_bcn(data, width, height, BcFormat::Bc7)
        }
        DxgiFormat::R8G8B8A8_Typeless
        | DxgiFormat::R8G8B8A8_UNorm
        | DxgiFormat::R8G8B8A8_UNorm_sRGB => decode_bitmask_rows(
            data,
            width,
            height,
            32,
            0x0000_00FF,
            0x0000_FF00,
            0x00FF_0000,
            0xFF00_0000,
            pitch,
        ),
        DxgiFormat::B8G8R8A8_Typeless
        | DxgiFormat::B8G8R8A8_UNorm
        | DxgiFormat::B8G8R8A8_UNorm_sRGB => decode_bitmask_rows(
            data,
            width,
            height,
            32,
            0x00FF_0000,
            0x0000_FF00,
            0x0000_00FF,
            0xFF00_0000,
            pitch,
        ),
        DxgiFormat::B8G8R8X8_Typeless
        | DxgiFormat::B8G8R8X8_UNorm
        | DxgiFormat::B8G8R8X8_UNorm_sRGB => decode_bitmask_rows(
            data,
            width,
            height,
            32,
            0x00FF_0000,
            0x0000_FF00,
            0x0000_00FF,
            0,
            pitch,
        ),
        DxgiFormat::B5G6R5_UNorm => decode_bitmask_rows(
            data,
            width,
            height,
            16,
            0xF800,
            0x07E0,
            0x001F,
            0,
            pitch,
        ),
        DxgiFormat::B5G5R5A1_UNorm => decode_bitmask_rows(
            data,
            width,
            height,
            16,
            0x7C00,
            0x03E0,
            0x001F,
            0x8000,
            pitch,
        ),
        DxgiFormat::B4G4R4A4_UNorm => decode_bitmask_rows(
            data,
            width,
            height,
            16,
            0x0F00,
            0x00F0,
            0x000F,
            0xF000,
            pitch,
        ),
        DxgiFormat::R10G10B10A2_Typeless | DxgiFormat::R10G10B10A2_UNorm => decode_bitmask_rows(
            data,
            width,
            height,
            32,
            0x0000_03FF,
            0x000F_FC00,
            0x3FF0_0000,
            0xC000_0000,
            pitch,
        ),
        DxgiFormat::R16G16B16A16_Typeless | DxgiFormat::R16G16B16A16_UNorm => {
            decode_rgba16_unorm(data, width, height, pitch)
        }
        DxgiFormat::R8G8_Typeless | DxgiFormat::R8G8_UNorm => decode_bitmask_rows(
            data,
            width,
            height,
            16,
            0x00FF,
            0xFF00,
            0,
            0,
            pitch,
        ),
        DxgiFormat::R8_Typeless | DxgiFormat::R8_UNorm => {
            decode_luminance_rows(data, width, height, 8, 0xFF, 0, pitch)
        }
        DxgiFormat::A8_UNorm => decode_alpha8_rows(data, width, height, pitch),
        other => Err(ChuniError::Media(format!(
            "unsupported DDS DXGI format: {other:?}"
        ))),
    }
}

fn decode_dx9_uncompressed(
    dds: &Dds,
    raw_file: &[u8],
    width: u32,
    height: u32,
    pitch: Option<u32>,
) -> ChuniResult<Vec<u8>> {
    let spf = &dds.header.spf;
    let flags = spf.flags;

    // Raw header fields at offsets 88..108 inside the 128-byte DDS header:
    // 88: dwRGBBitCount, 92: dwRBitMask, 96: dwGBitMask, 100: dwBBitMask, 104: dwABitMask
    let raw_bpp = u32::from_le_bytes([raw_file[88], raw_file[89], raw_file[90], raw_file[91]]);
    let raw_r = u32::from_le_bytes([raw_file[92], raw_file[93], raw_file[94], raw_file[95]]);
    let raw_g = u32::from_le_bytes([raw_file[96], raw_file[97], raw_file[98], raw_file[99]]);
    let raw_b = u32::from_le_bytes([raw_file[100], raw_file[101], raw_file[102], raw_file[103]]);
    let raw_a = u32::from_le_bytes([raw_file[104], raw_file[105], raw_file[106], raw_file[107]]);

    if flags.contains(PixelFormatFlags::RGB) {
        let bpp = spf.rgb_bit_count.unwrap_or(raw_bpp);
        let r_mask = spf.r_bit_mask.unwrap_or(raw_r);
        let g_mask = spf.g_bit_mask.unwrap_or(raw_g);
        let b_mask = spf.b_bit_mask.unwrap_or(raw_b);
        let a_mask = if flags.contains(PixelFormatFlags::ALPHA_PIXELS) {
            spf.a_bit_mask.unwrap_or(raw_a)
        } else {
            0
        };
        return decode_bitmask_rows(
            &dds.data, width, height, bpp, r_mask, g_mask, b_mask, a_mask, pitch,
        );
    }

    if flags.contains(PixelFormatFlags::LUMINANCE) {
        let bpp = spf.rgb_bit_count.unwrap_or(raw_bpp);
        let l_mask = if raw_r != 0 {
            raw_r
        } else if bpp == 16 && !flags.contains(PixelFormatFlags::ALPHA_PIXELS) {
            0xFFFF
        } else {
            0xFF
        };
        let a_mask = if flags.contains(PixelFormatFlags::ALPHA_PIXELS) {
            spf.a_bit_mask.unwrap_or(raw_a)
        } else {
            0
        };
        return decode_luminance_rows(&dds.data, width, height, bpp, l_mask, a_mask, pitch);
    }

    if flags.contains(PixelFormatFlags::ALPHA) {
        let bpp = if raw_bpp == 0 { 8 } else { raw_bpp };
        if bpp == 8 {
            return decode_alpha8_rows(&dds.data, width, height, pitch);
        }
    }

    Err(ChuniError::Media(format!(
        "unsupported uncompressed DDS pixel format: flags={flags:?}, bpp={raw_bpp}, masks=({raw_r:#x},{raw_g:#x},{raw_b:#x},{raw_a:#x})"
    )))
}

#[derive(Clone, Copy)]
struct MaskChannel {
    mask: u32,
    shift: u32,
    max_val: u64,
}

impl MaskChannel {
    fn from_mask(mask: u32) -> Self {
        if mask == 0 {
            return Self {
                mask: 0,
                shift: 0,
                max_val: 0,
            };
        }
        let shift = mask.trailing_zeros();
        let max_val = (mask >> shift) as u64;
        Self {
            mask,
            shift,
            max_val,
        }
    }

    #[inline]
    fn extract_u8(self, pixel: u32, default_val: u8) -> u8 {
        if self.max_val == 0 {
            return default_val;
        }
        let v = ((pixel & self.mask) >> self.shift) as u64;
        if self.max_val == 255 {
            v as u8
        } else {
            ((v * 255 + (self.max_val / 2)) / self.max_val) as u8
        }
    }
}

fn resolve_row_stride(
    data_len: usize,
    width: usize,
    height: usize,
    bytes_per_pixel: usize,
    pitch: Option<u32>,
) -> ChuniResult<usize> {
    let min_row = width
        .checked_mul(bytes_per_pixel)
        .ok_or_else(|| ChuniError::Media("DDS row size overflow".to_string()))?;

    let stride = match pitch {
        Some(p) if (p as usize) >= min_row => {
            let p_usize = p as usize;
            let total_tight = min_row.saturating_mul(height);
            if height > 1 && p_usize == total_tight {
                min_row
            } else {
                let needed_with_pitch = p_usize
                    .checked_mul(height.saturating_sub(1))
                    .and_then(|n| n.checked_add(min_row))
                    .unwrap_or(usize::MAX);
                if data_len >= needed_with_pitch {
                    p_usize
                } else {
                    min_row
                }
            }
        }
        _ => min_row,
    };

    let required = stride
        .checked_mul(height.saturating_sub(1))
        .and_then(|n| n.checked_add(min_row))
        .ok_or_else(|| ChuniError::Media("DDS buffer size overflow".to_string()))?;

    if data_len < required {
        return Err(ChuniError::Media(format!(
            "uncompressed DDS buffer truncated: got {} bytes, need at least {} bytes for {}x{} ({} Bpp)",
            data_len, required, width, height, bytes_per_pixel
        )));
    }

    Ok(stride)
}

#[allow(clippy::too_many_arguments)]
fn decode_bitmask_rows(
    data: &[u8],
    width: u32,
    height: u32,
    bpp: u32,
    r_mask: u32,
    g_mask: u32,
    b_mask: u32,
    a_mask: u32,
    pitch: Option<u32>,
) -> ChuniResult<Vec<u8>> {
    let bytes_per_pixel = match bpp {
        8 => 1usize,
        16 => 2usize,
        24 => 3usize,
        32 => 4usize,
        _ => {
            return Err(ChuniError::Media(format!(
                "unsupported uncompressed DDS bit depth: {bpp}"
            )));
        }
    };

    let w = width as usize;
    let h = height as usize;
    let stride = resolve_row_stride(data.len(), w, h, bytes_per_pixel, pitch)?;

    let out_len = w
        .checked_mul(h)
        .and_then(|n| n.checked_mul(4))
        .ok_or_else(|| ChuniError::Media("RGBA output size overflow".to_string()))?;
    let mut out = vec![0u8; out_len];

    // Fast paths for the most common layouts
    if bytes_per_pixel == 4
        && r_mask == 0x0000_00FF
        && g_mask == 0x0000_FF00
        && b_mask == 0x00FF_0000
        && a_mask == 0xFF00_0000
    {
        for y in 0..h {
            let src_row = &data[y * stride..y * stride + w * 4];
            let dst_row = &mut out[y * w * 4..(y + 1) * w * 4];
            dst_row.copy_from_slice(src_row);
        }
        return Ok(out);
    }

    if bytes_per_pixel == 4
        && r_mask == 0x00FF_0000
        && g_mask == 0x0000_FF00
        && b_mask == 0x0000_00FF
        && (a_mask == 0xFF00_0000 || a_mask == 0)
    {
        let opaque = a_mask == 0;
        for y in 0..h {
            let src_row = &data[y * stride..y * stride + w * 4];
            let dst_row = &mut out[y * w * 4..(y + 1) * w * 4];
            for x in 0..w {
                let s = x * 4;
                dst_row[s] = src_row[s + 2];
                dst_row[s + 1] = src_row[s + 1];
                dst_row[s + 2] = src_row[s];
                dst_row[s + 3] = if opaque { 255 } else { src_row[s + 3] };
            }
        }
        return Ok(out);
    }

    if bytes_per_pixel == 2
        && r_mask == 0xF800
        && g_mask == 0x07E0
        && b_mask == 0x001F
        && a_mask == 0
    {
        // Fast path for 16-bit RGB565 (seen in real A900 jackets!)
        for y in 0..h {
            let src_row = &data[y * stride..y * stride + w * 2];
            let dst_row = &mut out[y * w * 4..(y + 1) * w * 4];
            for x in 0..w {
                let p = u16::from_le_bytes([src_row[x * 2], src_row[x * 2 + 1]]);
                let r5 = ((p >> 11) & 0x1F) as u8;
                let g6 = ((p >> 5) & 0x3F) as u8;
                let b5 = (p & 0x1F) as u8;
                let d = x * 4;
                dst_row[d] = (r5 << 3) | (r5 >> 2);
                dst_row[d + 1] = (g6 << 2) | (g6 >> 4);
                dst_row[d + 2] = (b5 << 3) | (b5 >> 2);
                dst_row[d + 3] = 255;
            }
        }
        return Ok(out);
    }

    // Generic bitmask unpacker for all remaining 8/16/24/32-bit layouts
    let ch_r = MaskChannel::from_mask(r_mask);
    let ch_g = MaskChannel::from_mask(g_mask);
    let ch_b = MaskChannel::from_mask(b_mask);
    let ch_a = MaskChannel::from_mask(a_mask);

    for y in 0..h {
        let row_base = y * stride;
        let dst_row = &mut out[y * w * 4..(y + 1) * w * 4];
        for x in 0..w {
            let off = row_base + x * bytes_per_pixel;
            let pixel: u32 = match bytes_per_pixel {
                1 => data[off] as u32,
                2 => u16::from_le_bytes([data[off], data[off + 1]]) as u32,
                3 => {
                    (data[off] as u32)
                        | ((data[off + 1] as u32) << 8)
                        | ((data[off + 2] as u32) << 16)
                }
                4 => u32::from_le_bytes([data[off], data[off + 1], data[off + 2], data[off + 3]]),
                _ => unreachable!(),
            };
            let d = x * 4;
            dst_row[d] = ch_r.extract_u8(pixel, 0);
            dst_row[d + 1] = ch_g.extract_u8(pixel, 0);
            dst_row[d + 2] = ch_b.extract_u8(pixel, 0);
            dst_row[d + 3] = ch_a.extract_u8(pixel, 255);
        }
    }

    Ok(out)
}

fn decode_luminance_rows(
    data: &[u8],
    width: u32,
    height: u32,
    bpp: u32,
    l_mask: u32,
    a_mask: u32,
    pitch: Option<u32>,
) -> ChuniResult<Vec<u8>> {
    let bytes_per_pixel = match bpp {
        8 => 1usize,
        16 => 2usize,
        _ => {
            return Err(ChuniError::Media(format!(
                "unsupported DDS luminance bit depth: {bpp}"
            )));
        }
    };
    let w = width as usize;
    let h = height as usize;
    let stride = resolve_row_stride(data.len(), w, h, bytes_per_pixel, pitch)?;
    let ch_l = MaskChannel::from_mask(l_mask);
    let ch_a = MaskChannel::from_mask(a_mask);

    let mut out = vec![0u8; w * h * 4];
    for y in 0..h {
        let row_base = y * stride;
        let dst_row = &mut out[y * w * 4..(y + 1) * w * 4];
        for x in 0..w {
            let off = row_base + x * bytes_per_pixel;
            let pixel: u32 = match bytes_per_pixel {
                1 => data[off] as u32,
                2 => u16::from_le_bytes([data[off], data[off + 1]]) as u32,
                _ => unreachable!(),
            };
            let lum = ch_l.extract_u8(pixel, 0);
            let alpha = ch_a.extract_u8(pixel, 255);
            let d = x * 4;
            dst_row[d] = lum;
            dst_row[d + 1] = lum;
            dst_row[d + 2] = lum;
            dst_row[d + 3] = alpha;
        }
    }
    Ok(out)
}

fn decode_alpha8_rows(
    data: &[u8],
    width: u32,
    height: u32,
    pitch: Option<u32>,
) -> ChuniResult<Vec<u8>> {
    let w = width as usize;
    let h = height as usize;
    let stride = resolve_row_stride(data.len(), w, h, 1, pitch)?;
    let mut out = vec![0u8; w * h * 4];
    for y in 0..h {
        let src_row = &data[y * stride..y * stride + w];
        let dst_row = &mut out[y * w * 4..(y + 1) * w * 4];
        for x in 0..w {
            let d = x * 4;
            dst_row[d] = 255;
            dst_row[d + 1] = 255;
            dst_row[d + 2] = 255;
            dst_row[d + 3] = src_row[x];
        }
    }
    Ok(out)
}

fn decode_rgba16_unorm(
    data: &[u8],
    width: u32,
    height: u32,
    pitch: Option<u32>,
) -> ChuniResult<Vec<u8>> {
    let w = width as usize;
    let h = height as usize;
    let stride = resolve_row_stride(data.len(), w, h, 8, pitch)?;
    let mut out = vec![0u8; w * h * 4];
    for y in 0..h {
        let row_base = y * stride;
        let dst_row = &mut out[y * w * 4..(y + 1) * w * 4];
        for x in 0..w {
            let off = row_base + x * 8;
            let r = u16::from_le_bytes([data[off], data[off + 1]]);
            let g = u16::from_le_bytes([data[off + 2], data[off + 3]]);
            let b = u16::from_le_bytes([data[off + 4], data[off + 5]]);
            let a = u16::from_le_bytes([data[off + 6], data[off + 7]]);
            let d = x * 4;
            dst_row[d] = (r >> 8) as u8;
            dst_row[d + 1] = (g >> 8) as u8;
            dst_row[d + 2] = (b >> 8) as u8;
            dst_row[d + 3] = (a >> 8) as u8;
        }
    }
    Ok(out)
}
