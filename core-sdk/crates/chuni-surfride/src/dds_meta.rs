//! Fast pure-Rust 128-byte `.dds` header inspector for atlas manifest metadata.

use crate::types::DdsHeaderInfo;
use chuni_types::{ChuniError, ChuniResult};
use std::fs::File;
use std::io::Read;
use std::path::Path;

const DDPF_ALPHAPIXELS: u32 = 0x0000_0001;
const DDPF_FOURCC: u32 = 0x0000_0004;
const DDPF_RGB: u32 = 0x0000_0040;

/// Inspect a `.dds` buffer header (minimum 128 bytes) without decoding pixels.
pub fn inspect_dds_header(bytes: &[u8], file_size_bytes: u64) -> ChuniResult<DdsHeaderInfo> {
    if bytes.len() < 128 || &bytes[0..4] != b"DDS " {
        return Err(ChuniError::Media(
            "invalid DDS header or missing 'DDS ' magic".to_string(),
        ));
    }
    let header_size = u32::from_le_bytes([bytes[4], bytes[5], bytes[6], bytes[7]]);
    if header_size != 124 {
        return Err(ChuniError::Media(format!(
            "unexpected DDS header size {header_size} (expected 124)"
        )));
    }

    let height = u32::from_le_bytes([bytes[12], bytes[13], bytes[14], bytes[15]]);
    let width = u32::from_le_bytes([bytes[16], bytes[17], bytes[18], bytes[19]]);
    let raw_mips = u32::from_le_bytes([bytes[28], bytes[29], bytes[30], bytes[31]]);
    let mip_count = raw_mips.max(1);

    let pf_flags = u32::from_le_bytes([bytes[80], bytes[81], bytes[82], bytes[83]]);
    let fourcc = &bytes[84..88];
    let rgb_bits = u32::from_le_bytes([bytes[88], bytes[89], bytes[90], bytes[91]]);
    let r_mask = u32::from_le_bytes([bytes[92], bytes[93], bytes[94], bytes[95]]);
    let g_mask = u32::from_le_bytes([bytes[96], bytes[97], bytes[98], bytes[99]]);
    let b_mask = u32::from_le_bytes([bytes[100], bytes[101], bytes[102], bytes[103]]);
    let a_mask = u32::from_le_bytes([bytes[104], bytes[105], bytes[106], bytes[107]]);

    let pixel_format = if (pf_flags & DDPF_FOURCC) != 0 {
        if fourcc == b"DX10" && bytes.len() >= 148 {
            let dxgi = u32::from_le_bytes([bytes[128], bytes[129], bytes[130], bytes[131]]);
            format!("DX10({dxgi})")
        } else {
            String::from_utf8_lossy(fourcc).trim().to_string()
        }
    } else if (pf_flags & DDPF_RGB) != 0 {
        match (rgb_bits, r_mask, g_mask, b_mask, a_mask) {
            (32, 0x00FF_0000, 0x0000_FF00, 0x0000_00FF, 0xFF00_0000) => "A8R8G8B8".to_string(),
            (32, 0x0000_00FF, 0x0000_FF00, 0x00FF_0000, 0xFF00_0000) => "A8B8G8R8".to_string(),
            (32, 0x00FF_0000, 0x0000_FF00, 0x0000_00FF, 0) => "X8R8G8B8".to_string(),
            (24, 0x00FF_0000, 0x0000_FF00, 0x0000_00FF, 0) => "R8G8B8".to_string(),
            (16, 0xF800, 0x07E0, 0x001F, 0) => "R5G6B5".to_string(),
            (16, 0x0F00, 0x00F0, 0x000F, 0xF000) => "A4R4G4B4".to_string(),
            _ => {
                if (pf_flags & DDPF_ALPHAPIXELS) != 0 {
                    format!("RGBA{rgb_bits}")
                } else {
                    format!("RGB{rgb_bits}")
                }
            }
        }
    } else {
        "UNKNOWN".to_string()
    };

    if width == 0 || height == 0 {
        return Err(ChuniError::Media(format!(
            "invalid DDS dimensions: {width}x{height}"
        )));
    }

    Ok(DdsHeaderInfo {
        width,
        height,
        pixel_format,
        mip_count,
        file_size_bytes,
    })
}

/// Read only the first 148 bytes of a `.dds` file on disk to inspect its header.
pub fn inspect_dds_file(path: &Path) -> ChuniResult<DdsHeaderInfo> {
    let mut file = File::open(path)?;
    let file_size = file.metadata()?.len();
    let mut buf = [0u8; 148];
    let mut read_total = 0usize;
    while read_total < buf.len() {
        let n = file.read(&mut buf[read_total..])?;
        if n == 0 {
            break;
        }
        read_total += n;
    }
    inspect_dds_header(&buf[..read_total], file_size)
}
