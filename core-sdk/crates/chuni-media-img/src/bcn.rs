//! Clean-room pure Rust BCn (BC1/DXT1, BC2/DXT3, BC3/DXT5, BC4, BC5, BC7) block decoders.
//! Zero C/C++ dependencies; safe for cross-compilation on Windows, Android NDK, and iOS.

use chuni_types::{ChuniError, ChuniResult};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BcFormat {
    /// DXT1 / BC1 (8 bytes per 4x4 block)
    Bc1,
    /// DXT3 / BC2 (16 bytes per 4x4 block; optional unpremultiply for DXT2)
    Bc2 { premultiplied: bool },
    /// DXT5 / BC3 (16 bytes per 4x4 block; optional unpremultiply for DXT4)
    Bc3 { premultiplied: bool },
    /// ATI1 / BC4 (8 bytes per 4x4 block)
    Bc4 { signed: bool },
    /// ATI2 / BC5 (16 bytes per 4x4 block)
    Bc5 { signed: bool },
    /// BPTC / BC7 (16 bytes per 4x4 block)
    Bc7,
}

impl BcFormat {
    pub fn block_bytes(self) -> usize {
        match self {
            Self::Bc1 | Self::Bc4 { .. } => 8,
            Self::Bc2 { .. } | Self::Bc3 { .. } | Self::Bc5 { .. } | Self::Bc7 => 16,
        }
    }
}

/// Decode a BCn-compressed surface (mip level 0) into tightly packed RGBA8888 bytes.
/// Handles arbitrary non-multiple-of-4 dimensions by cropping edge blocks cleanly.
pub fn decode_bcn(
    src: &[u8],
    width: u32,
    height: u32,
    format: BcFormat,
) -> ChuniResult<Vec<u8>> {
    if width == 0 || height == 0 {
        return Err(ChuniError::Media(
            "DDS image dimensions must be non-zero".to_string(),
        ));
    }

    let w = width as usize;
    let h = height as usize;
    let blocks_x = w.div_ceil(4);
    let blocks_y = h.div_ceil(4);
    let block_bytes = format.block_bytes();

    let required_bytes = blocks_x
        .checked_mul(blocks_y)
        .and_then(|n| n.checked_mul(block_bytes))
        .ok_or_else(|| ChuniError::Media("DDS block count overflow".to_string()))?;

    if src.len() < required_bytes {
        return Err(ChuniError::Media(format!(
            "DDS {format:?} buffer truncated: got {} bytes, need at least {} bytes for {}x{}",
            src.len(),
            required_bytes,
            width,
            height
        )));
    }

    let out_len = w
        .checked_mul(h)
        .and_then(|n| n.checked_mul(4))
        .ok_or_else(|| ChuniError::Media("RGBA output buffer size overflow".to_string()))?;
    let mut out = vec![0u8; out_len];

    let mut block_rgba = [[0u8; 4]; 16];
    let mut offset = 0usize;

    for by in 0..blocks_y {
        let py_base = by * 4;
        let copy_h = (h - py_base).min(4);
        for bx in 0..blocks_x {
            let block = &src[offset..offset + block_bytes];
            offset += block_bytes;

            match format {
                BcFormat::Bc1 => decode_bc1_block(block, &mut block_rgba),
                BcFormat::Bc2 { premultiplied } => {
                    decode_bc2_block(block, premultiplied, &mut block_rgba);
                }
                BcFormat::Bc3 { premultiplied } => {
                    decode_bc3_block(block, premultiplied, &mut block_rgba);
                }
                BcFormat::Bc4 { signed } => decode_bc4_block(block, signed, &mut block_rgba),
                BcFormat::Bc5 { signed } => decode_bc5_block(block, signed, &mut block_rgba),
                BcFormat::Bc7 => decode_bc7_block(block, &mut block_rgba),
            }

            let px_base = bx * 4;
            let copy_w = (w - px_base).min(4);

            for row in 0..copy_h {
                let dst_row_start = ((py_base + row) * w + px_base) * 4;
                for col in 0..copy_w {
                    let px = block_rgba[row * 4 + col];
                    let dst = dst_row_start + col * 4;
                    out[dst] = px[0];
                    out[dst + 1] = px[1];
                    out[dst + 2] = px[2];
                    out[dst + 3] = px[3];
                }
            }
        }
    }

    Ok(out)
}

#[inline]
fn rgb565_to_rgb888(c: u16) -> [u8; 3] {
    let r5 = ((c >> 11) & 0x1F) as u8;
    let g6 = ((c >> 5) & 0x3F) as u8;
    let b5 = (c & 0x1F) as u8;
    [
        (r5 << 3) | (r5 >> 2),
        (g6 << 2) | (g6 >> 4),
        (b5 << 3) | (b5 >> 2),
    ]
}

#[inline]
fn unpremultiply_rgba(px: &mut [u8; 4]) {
    let a = px[3] as u32;
    if a > 0 && a < 255 {
        px[0] = ((px[0] as u32 * 255 + a / 2) / a).min(255) as u8;
        px[1] = ((px[1] as u32 * 255 + a / 2) / a).min(255) as u8;
        px[2] = ((px[2] as u32 * 255 + a / 2) / a).min(255) as u8;
    }
}

fn decode_bc1_block(block: &[u8], out: &mut [[u8; 4]; 16]) {
    let c0_raw = u16::from_le_bytes([block[0], block[1]]);
    let c1_raw = u16::from_le_bytes([block[2], block[3]]);
    let bits = u32::from_le_bytes([block[4], block[5], block[6], block[7]]);

    let c0 = rgb565_to_rgb888(c0_raw);
    let c1 = rgb565_to_rgb888(c1_raw);

    let mut palette = [[0u8; 4]; 4];
    palette[0] = [c0[0], c0[1], c0[2], 255];
    palette[1] = [c1[0], c1[1], c1[2], 255];

    if c0_raw > c1_raw {
        palette[2] = [
            ((2 * c0[0] as u16 + c1[0] as u16 + 1) / 3) as u8,
            ((2 * c0[1] as u16 + c1[1] as u16 + 1) / 3) as u8,
            ((2 * c0[2] as u16 + c1[2] as u16 + 1) / 3) as u8,
            255,
        ];
        palette[3] = [
            ((c0[0] as u16 + 2 * c1[0] as u16 + 1) / 3) as u8,
            ((c0[1] as u16 + 2 * c1[1] as u16 + 1) / 3) as u8,
            ((c0[2] as u16 + 2 * c1[2] as u16 + 1) / 3) as u8,
            255,
        ];
    } else {
        palette[2] = [
            ((c0[0] as u16 + c1[0] as u16) / 2) as u8,
            ((c0[1] as u16 + c1[1] as u16) / 2) as u8,
            ((c0[2] as u16 + c1[2] as u16) / 2) as u8,
            255,
        ];
        palette[3] = [0, 0, 0, 0];
    }

    for i in 0..16 {
        let idx = ((bits >> (i * 2)) & 0x3) as usize;
        out[i] = palette[idx];
    }
}

/// Decode 4-color RGB block (used by BC2 and BC3, where 4-color interpolation is always used).
fn decode_bc_color4(block: &[u8], out: &mut [[u8; 4]; 16]) {
    let c0_raw = u16::from_le_bytes([block[0], block[1]]);
    let c1_raw = u16::from_le_bytes([block[2], block[3]]);
    let bits = u32::from_le_bytes([block[4], block[5], block[6], block[7]]);

    let c0 = rgb565_to_rgb888(c0_raw);
    let c1 = rgb565_to_rgb888(c1_raw);

    let palette = [
        c0,
        c1,
        [
            ((2 * c0[0] as u16 + c1[0] as u16 + 1) / 3) as u8,
            ((2 * c0[1] as u16 + c1[1] as u16 + 1) / 3) as u8,
            ((2 * c0[2] as u16 + c1[2] as u16 + 1) / 3) as u8,
        ],
        [
            ((c0[0] as u16 + 2 * c1[0] as u16 + 1) / 3) as u8,
            ((c0[1] as u16 + 2 * c1[1] as u16 + 1) / 3) as u8,
            ((c0[2] as u16 + 2 * c1[2] as u16 + 1) / 3) as u8,
        ],
    ];

    for i in 0..16 {
        let idx = ((bits >> (i * 2)) & 0x3) as usize;
        out[i][0] = palette[idx][0];
        out[i][1] = palette[idx][1];
        out[i][2] = palette[idx][2];
    }
}

fn decode_bc2_block(block: &[u8], premultiplied: bool, out: &mut [[u8; 4]; 16]) {
    decode_bc_color4(&block[8..16], out);
    let alpha_bits = u64::from_le_bytes([
        block[0], block[1], block[2], block[3], block[4], block[5], block[6], block[7],
    ]);
    for i in 0..16 {
        let a4 = ((alpha_bits >> (i * 4)) & 0xF) as u8;
        out[i][3] = (a4 << 4) | a4;
        if premultiplied {
            unpremultiply_rgba(&mut out[i]);
        }
    }
}

/// Decode an 8-byte BC3 alpha / BC4 unsigned channel block into 16 u8 values.
fn decode_bc4_unorm_channel(block: &[u8]) -> [u8; 16] {
    let a0 = block[0] as u16;
    let a1 = block[1] as u16;

    let mut lut = [0u8; 8];
    lut[0] = a0 as u8;
    lut[1] = a1 as u8;

    if a0 > a1 {
        lut[2] = ((6 * a0 + a1 + 3) / 7) as u8;
        lut[3] = ((5 * a0 + 2 * a1 + 3) / 7) as u8;
        lut[4] = ((4 * a0 + 3 * a1 + 3) / 7) as u8;
        lut[5] = ((3 * a0 + 4 * a1 + 3) / 7) as u8;
        lut[6] = ((2 * a0 + 5 * a1 + 3) / 7) as u8;
        lut[7] = ((a0 + 6 * a1 + 3) / 7) as u8;
    } else {
        lut[2] = ((4 * a0 + a1 + 2) / 5) as u8;
        lut[3] = ((3 * a0 + 2 * a1 + 2) / 5) as u8;
        lut[4] = ((2 * a0 + 3 * a1 + 2) / 5) as u8;
        lut[5] = ((a0 + 4 * a1 + 2) / 5) as u8;
        lut[6] = 0;
        lut[7] = 255;
    }

    let mut idx_bits: u64 = 0;
    for k in 0..6 {
        idx_bits |= (block[2 + k] as u64) << (k * 8);
    }

    let mut values = [0u8; 16];
    for i in 0..16 {
        let idx = ((idx_bits >> (i * 3)) & 0x7) as usize;
        values[i] = lut[idx];
    }
    values
}

/// Decode an 8-byte BC4 signed channel block into 16 u8 values (mapped from [-127, 127] to [0, 255]).
fn decode_bc4_snorm_channel(block: &[u8]) -> [u8; 16] {
    let a0 = (block[0] as i8).max(-127) as i32;
    let a1 = (block[1] as i8).max(-127) as i32;

    let mut lut = [0i32; 8];
    lut[0] = a0;
    lut[1] = a1;

    if a0 > a1 {
        lut[2] = (6 * a0 + a1) / 7;
        lut[3] = (5 * a0 + 2 * a1) / 7;
        lut[4] = (4 * a0 + 3 * a1) / 7;
        lut[5] = (3 * a0 + 4 * a1) / 7;
        lut[6] = (2 * a0 + 5 * a1) / 7;
        lut[7] = (a0 + 6 * a1) / 7;
    } else {
        lut[2] = (4 * a0 + a1) / 5;
        lut[3] = (3 * a0 + 2 * a1) / 5;
        lut[4] = (2 * a0 + 3 * a1) / 5;
        lut[5] = (a0 + 4 * a1) / 5;
        lut[6] = -127;
        lut[7] = 127;
    }

    let mut idx_bits: u64 = 0;
    for k in 0..6 {
        idx_bits |= (block[2 + k] as u64) << (k * 8);
    }

    let mut values = [0u8; 16];
    for i in 0..16 {
        let idx = ((idx_bits >> (i * 3)) & 0x7) as usize;
        values[i] = (((lut[idx] + 127) * 255 + 127) / 254).clamp(0, 255) as u8;
    }
    values
}

fn decode_bc3_block(block: &[u8], premultiplied: bool, out: &mut [[u8; 4]; 16]) {
    let alphas = decode_bc4_unorm_channel(&block[0..8]);
    decode_bc_color4(&block[8..16], out);
    for i in 0..16 {
        out[i][3] = alphas[i];
        if premultiplied {
            unpremultiply_rgba(&mut out[i]);
        }
    }
}

fn decode_bc4_block(block: &[u8], signed: bool, out: &mut [[u8; 4]; 16]) {
    let vals = if signed {
        decode_bc4_snorm_channel(block)
    } else {
        decode_bc4_unorm_channel(block)
    };
    for i in 0..16 {
        out[i] = [vals[i], vals[i], vals[i], 255];
    }
}

fn decode_bc5_block(block: &[u8], signed: bool, out: &mut [[u8; 4]; 16]) {
    let r = if signed {
        decode_bc4_snorm_channel(&block[0..8])
    } else {
        decode_bc4_unorm_channel(&block[0..8])
    };
    let g = if signed {
        decode_bc4_snorm_channel(&block[8..16])
    } else {
        decode_bc4_unorm_channel(&block[8..16])
    };
    for i in 0..16 {
        out[i] = [r[i], g[i], 0, 255];
    }
}

// ============================================================================
// Pure Rust BC7 (BPTC) Decoder — All 8 Modes (0..=7) per Direct3D 11 / Khronos
// ============================================================================

struct BitReader128 {
    lo: u64,
    hi: u64,
    pos: u32,
}

impl BitReader128 {
    fn new(block: &[u8]) -> Self {
        let lo = u64::from_le_bytes([
            block[0], block[1], block[2], block[3], block[4], block[5], block[6], block[7],
        ]);
        let hi = u64::from_le_bytes([
            block[8], block[9], block[10], block[11], block[12], block[13], block[14], block[15],
        ]);
        Self { lo, hi, pos: 0 }
    }

    #[inline]
    fn read(&mut self, bits: u32) -> u8 {
        if bits == 0 {
            return 0;
        }
        let val = if self.pos < 64 {
            let low_part = self.lo >> self.pos;
            if self.pos + bits <= 64 {
                low_part
            } else {
                let low_bits = 64 - self.pos;
                low_part | (self.hi << low_bits)
            }
        } else {
            self.hi >> (self.pos - 64)
        };
        self.pos += bits;
        (val & ((1u64 << bits) - 1)) as u8
    }
}

#[derive(Clone, Copy)]
struct Bc7ModeInfo {
    subsets: usize,
    partition_bits: u32,
    rotation_bits: u32,
    index_sel_bits: u32,
    color_bits: u32,
    alpha_bits: u32,
    endpoint_pbits: bool,
    shared_pbits: bool,
    index_bits: u32,
    alpha_index_bits: u32,
}

const BC7_MODES: [Bc7ModeInfo; 8] = [
    // Mode 0
    Bc7ModeInfo {
        subsets: 3,
        partition_bits: 4,
        rotation_bits: 0,
        index_sel_bits: 0,
        color_bits: 4,
        alpha_bits: 0,
        endpoint_pbits: true,
        shared_pbits: false,
        index_bits: 3,
        alpha_index_bits: 0,
    },
    // Mode 1
    Bc7ModeInfo {
        subsets: 2,
        partition_bits: 6,
        rotation_bits: 0,
        index_sel_bits: 0,
        color_bits: 6,
        alpha_bits: 0,
        endpoint_pbits: false,
        shared_pbits: true,
        index_bits: 3,
        alpha_index_bits: 0,
    },
    // Mode 2
    Bc7ModeInfo {
        subsets: 3,
        partition_bits: 6,
        rotation_bits: 0,
        index_sel_bits: 0,
        color_bits: 5,
        alpha_bits: 0,
        endpoint_pbits: false,
        shared_pbits: false,
        index_bits: 2,
        alpha_index_bits: 0,
    },
    // Mode 3
    Bc7ModeInfo {
        subsets: 2,
        partition_bits: 6,
        rotation_bits: 0,
        index_sel_bits: 0,
        color_bits: 7,
        alpha_bits: 0,
        endpoint_pbits: true,
        shared_pbits: false,
        index_bits: 2,
        alpha_index_bits: 0,
    },
    // Mode 4
    Bc7ModeInfo {
        subsets: 1,
        partition_bits: 0,
        rotation_bits: 2,
        index_sel_bits: 1,
        color_bits: 5,
        alpha_bits: 6,
        endpoint_pbits: false,
        shared_pbits: false,
        index_bits: 2,
        alpha_index_bits: 3,
    },
    // Mode 5
    Bc7ModeInfo {
        subsets: 1,
        partition_bits: 0,
        rotation_bits: 2,
        index_sel_bits: 0,
        color_bits: 7,
        alpha_bits: 8,
        endpoint_pbits: false,
        shared_pbits: false,
        index_bits: 2,
        alpha_index_bits: 2,
    },
    // Mode 6
    Bc7ModeInfo {
        subsets: 1,
        partition_bits: 0,
        rotation_bits: 0,
        index_sel_bits: 0,
        color_bits: 7,
        alpha_bits: 7,
        endpoint_pbits: true,
        shared_pbits: false,
        index_bits: 4,
        alpha_index_bits: 0,
    },
    // Mode 7
    Bc7ModeInfo {
        subsets: 2,
        partition_bits: 6,
        rotation_bits: 0,
        index_sel_bits: 0,
        color_bits: 5,
        alpha_bits: 5,
        endpoint_pbits: true,
        shared_pbits: false,
        index_bits: 2,
        alpha_index_bits: 0,
    },
];

const BC7_WEIGHTS2: [u16; 4] = [0, 21, 43, 64];
const BC7_WEIGHTS3: [u16; 8] = [0, 9, 18, 27, 37, 46, 55, 64];
const BC7_WEIGHTS4: [u16; 16] = [
    0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64,
];

#[inline]
fn bc7_weight(bits: u32, idx: usize) -> u16 {
    match bits {
        2 => BC7_WEIGHTS2[idx],
        3 => BC7_WEIGHTS3[idx],
        4 => BC7_WEIGHTS4[idx],
        _ => 0,
    }
}

#[inline]
fn bc7_interp(e0: u8, e1: u8, weight: u16) -> u8 {
    (((64 - weight) * e0 as u16 + weight * e1 as u16 + 32) >> 6) as u8
}

#[inline]
fn bc7_unquantize(val: u8, bits: u32) -> u8 {
    if bits >= 8 {
        val
    } else {
        let shifted = val << (8 - bits);
        shifted | (shifted >> bits)
    }
}

/// 64 2-subset partition masks (bit `i` = subset 0 or 1 for texel `i`).
const BC7_PARTITION2: [u16; 64] = [
    0xCCCC, 0x8888, 0xEEEE, 0xECC8, 0xC880, 0xFEEC, 0xFEC8, 0xEC80, 0xC800, 0xFFEC, 0xFE80,
    0xE800, 0xFFE8, 0xFF00, 0xFFF0, 0xF000, 0xF710, 0x008E, 0x7100, 0x08CE, 0x008C, 0x7310,
    0x3100, 0x8CCE, 0x088C, 0x3110, 0x6666, 0x366C, 0x17E8, 0x0FF0, 0x718E, 0x399C, 0xAAAA,
    0xF0F0, 0x5A5A, 0x33CC, 0x3C3C, 0x55AA, 0x9696, 0xA55A, 0x73CE, 0x13C8, 0x324C, 0x3BDC,
    0x6996, 0xC33C, 0x9966, 0x0660, 0x0272, 0x04E4, 0x4E40, 0x2720, 0xC936, 0x936C, 0x39C6,
    0x639C, 0x9336, 0x9CC6, 0x817E, 0xE718, 0xCCF0, 0x0FCC, 0x7744, 0xEE22,
];

/// Second anchor index for 2-subset partitions (first anchor is always 0).
const BC7_ANCHOR2: [u8; 64] = [
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 2, 8, 2, 2, 8, 8, 15, 2,
    8, 2, 2, 8, 8, 2, 2, 15, 15, 6, 8, 2, 8, 15, 15, 2, 8, 2, 2, 2, 15, 15, 6, 6, 2, 6, 8, 15, 15,
    2, 2, 15, 15, 15, 15, 15, 2, 2, 15,
];

/// 64 3-subset partition tables (2 bits per texel, packed into u32).
const BC7_PARTITION3: [u32; 64] = [
    0xAA685050, 0x6A5A5040, 0x5A5A4200, 0x5450A0A8, 0xA5A50000, 0xA0A05050, 0x5555A0A0,
    0x5A5A5050, 0xAA550000, 0xAA555500, 0xAAAA5500, 0x90909090, 0x94949494, 0xA4A4A4A4,
    0xA9A59450, 0x2A0A4250, 0xA5945040, 0x0A425054, 0xA5A5A500, 0x55A0A0A0, 0xA8A85454,
    0x6A6A4040, 0xA4A45000, 0x1A1A0500, 0x0050A4A4, 0xAAA59090, 0x14696914, 0x69691400,
    0xA08585A0, 0xAA821414, 0x50A4A450, 0x6A5A0200, 0xA9A58000, 0x5090A0A8, 0xA8A09050,
    0x24242424, 0x00AA5500, 0x24924924, 0x24499224, 0x50A50A50, 0x500AA550, 0xAAAA4444,
    0x66660000, 0xA5A0A5A0, 0x50A050A0, 0x69286928, 0x44AAAA44, 0x66666600, 0xAA444444,
    0x54A854A8, 0x95809580, 0x96969600, 0xA85454A8, 0x80959580, 0xAA141414, 0x96960000,
    0xAAAA1414, 0xA05050A0, 0xA0A5A5A0, 0x96000000, 0x40804080, 0xA9A8A9A8, 0xAAAAAA44,
    0x2A4A5254,
];

/// Second anchor index (subset 1) for 3-subset partitions.
const BC7_ANCHOR3_1: [u8; 64] = [
    3, 3, 15, 15, 8, 3, 15, 15, 8, 8, 6, 6, 6, 5, 3, 3, 3, 3, 8, 15, 3, 3, 6, 10, 5, 8, 8, 6, 8,
    5, 15, 15, 8, 15, 3, 5, 6, 10, 8, 15, 15, 3, 15, 5, 15, 15, 15, 15, 3, 15, 5, 5, 5, 8, 5, 10,
    5, 10, 8, 13, 15, 12, 3, 3,
];

/// Third anchor index (subset 2) for 3-subset partitions.
const BC7_ANCHOR3_2: [u8; 64] = [
    15, 8, 8, 3, 15, 15, 3, 8, 15, 15, 15, 15, 15, 15, 15, 8, 15, 8, 15, 3, 15, 8, 15, 8, 3, 15,
    6, 10, 15, 15, 10, 8, 15, 3, 15, 10, 10, 8, 9, 10, 6, 15, 8, 15, 3, 6, 6, 8, 15, 3, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 3, 15, 15, 8,
];

fn bc7_subset_of(subsets: usize, partition: usize, texel: usize) -> usize {
    match subsets {
        1 => 0,
        2 => ((BC7_PARTITION2[partition] >> texel) & 1) as usize,
        3 => ((BC7_PARTITION3[partition] >> (texel * 2)) & 3) as usize,
        _ => 0,
    }
}

fn bc7_is_anchor(subsets: usize, partition: usize, texel: usize) -> bool {
    if texel == 0 {
        return true;
    }
    match subsets {
        2 => texel == BC7_ANCHOR2[partition] as usize,
        3 => {
            texel == BC7_ANCHOR3_1[partition] as usize
                || texel == BC7_ANCHOR3_2[partition] as usize
        }
        _ => false,
    }
}

fn decode_bc7_block(block: &[u8], out: &mut [[u8; 4]; 16]) {
    let mode = block[0].trailing_zeros() as usize;
    if mode >= 8 {
        // Reserved mode -> transparent black per D3D11 spec.
        *out = [[0, 0, 0, 0]; 16];
        return;
    }

    let info = BC7_MODES[mode];
    let mut reader = BitReader128::new(block);
    // Consume leading zeros + single 1 mode bit
    let _ = reader.read((mode + 1) as u32);

    let partition = reader.read(info.partition_bits) as usize;
    let rotation = reader.read(info.rotation_bits);
    let index_sel = reader.read(info.index_sel_bits);

    // Endpoints: up to 3 subsets * 2 endpoints = 6 endpoints, each [R, G, B, A]
    let ep_count = info.subsets * 2;
    let mut ep = [[0u8; 4]; 6];

    // Read R, G, B, A in planar channel order per BC7 spec
    for ch in 0..3 {
        for e in ep.iter_mut().take(ep_count) {
            e[ch] = reader.read(info.color_bits);
        }
    }
    if info.alpha_bits > 0 {
        for e in ep.iter_mut().take(ep_count) {
            e[3] = reader.read(info.alpha_bits);
        }
    } else {
        for e in ep.iter_mut().take(ep_count) {
            e[3] = 255;
        }
    }

    // Apply P-bits and unquantize to 8 bits
    let color_total_bits = info.color_bits + u32::from(info.endpoint_pbits || info.shared_pbits);
    let alpha_total_bits = if info.alpha_bits > 0 {
        info.alpha_bits + u32::from(info.endpoint_pbits || info.shared_pbits)
    } else {
        8
    };

    if info.endpoint_pbits {
        for e in ep.iter_mut().take(ep_count) {
            let p = reader.read(1);
            for ch in 0..3 {
                e[ch] = (e[ch] << 1) | p;
            }
            if info.alpha_bits > 0 {
                e[3] = (e[3] << 1) | p;
            }
        }
    } else if info.shared_pbits {
        for s in 0..info.subsets {
            let p = reader.read(1);
            for k in 0..2 {
                let e = &mut ep[s * 2 + k];
                for ch in 0..3 {
                    e[ch] = (e[ch] << 1) | p;
                }
            }
        }
    }

    for e in ep.iter_mut().take(ep_count) {
        for ch in 0..3 {
            e[ch] = bc7_unquantize(e[ch], color_total_bits);
        }
        if info.alpha_bits > 0 {
            e[3] = bc7_unquantize(e[3], alpha_total_bits);
        }
    }

    // Read primary indices (and optional secondary indices for modes 4 & 5)
    let mut primary_idx = [0usize; 16];
    for (t, slot) in primary_idx.iter_mut().enumerate() {
        let bits = if bc7_is_anchor(info.subsets, partition, t) {
            info.index_bits - 1
        } else {
            info.index_bits
        };
        *slot = reader.read(bits) as usize;
    }

    let mut secondary_idx = [0usize; 16];
    if info.alpha_index_bits > 0 {
        for (t, slot) in secondary_idx.iter_mut().enumerate() {
            let bits = if t == 0 {
                info.alpha_index_bits - 1
            } else {
                info.alpha_index_bits
            };
            *slot = reader.read(bits) as usize;
        }
    }

    for t in 0..16 {
        let subset = bc7_subset_of(info.subsets, partition, t);
        let e0 = ep[subset * 2];
        let e1 = ep[subset * 2 + 1];

        let (cw, aw) = if info.alpha_index_bits == 0 {
            let w = bc7_weight(info.index_bits, primary_idx[t]);
            (w, w)
        } else if index_sel == 0 {
            (
                bc7_weight(info.index_bits, primary_idx[t]),
                bc7_weight(info.alpha_index_bits, secondary_idx[t]),
            )
        } else {
            (
                bc7_weight(info.alpha_index_bits, secondary_idx[t]),
                bc7_weight(info.index_bits, primary_idx[t]),
            )
        };

        let mut px = [
            bc7_interp(e0[0], e1[0], cw),
            bc7_interp(e0[1], e1[1], cw),
            bc7_interp(e0[2], e1[2], cw),
            if info.alpha_bits == 0 {
                255
            } else {
                bc7_interp(e0[3], e1[3], aw)
            },
        ];

        // Channel rotation (modes 4 & 5)
        match rotation {
            1 => px.swap(0, 3),
            2 => px.swap(1, 3),
            3 => px.swap(2, 3),
            _ => {}
        }

        out[t] = px;
    }
}
