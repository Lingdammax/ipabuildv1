//! Clean-room pure Rust DDS (RGBA8/BGRA8/RGB565/DXT1-5/BC4/BC5/BC7) & PNG/WebP/JPEG
//! image decoder plus concurrent-safe SHA-256 disk thumbnail cache.
//!
//! Owned by `neon-media-img`.

#![forbid(unsafe_code)]

pub mod bcn;
pub mod cache;
pub mod dds;

pub use cache::{CacheFormat, ImageCache};
pub use chuni_types::{ChuniError, ChuniResult};
pub use dds::decode_dds_bytes;

use image::imageops::FilterType;
use image::{ImageFormat, RgbaImage};
use serde::{Deserialize, Serialize};
use std::io::Cursor;
use std::path::Path;

/// Unified RGBA8888 decoded pixel buffer.
///
/// Invariant: `rgba.len() == (width as usize) * (height as usize) * 4`, with `width > 0` and `height > 0`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DecodedRgba {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

impl DecodedRgba {
    /// Verify non-zero dimensions and exact RGBA8888 byte length.
    pub fn validate(&self) -> ChuniResult<()> {
        if self.width == 0 || self.height == 0 {
            return Err(ChuniError::Media(format!(
                "invalid image dimensions: {}x{}",
                self.width, self.height
            )));
        }
        let expected = (self.width as usize)
            .checked_mul(self.height as usize)
            .and_then(|n| n.checked_mul(4))
            .ok_or_else(|| ChuniError::Media("RGBA size overflow".to_string()))?;
        if self.rgba.len() != expected {
            return Err(ChuniError::Media(format!(
                "RGBA buffer length mismatch: got {}, expected {} for {}x{}",
                self.rgba.len(),
                expected,
                self.width,
                self.height
            )));
        }
        Ok(())
    }

    /// Downscale (preserving aspect ratio) so neither width nor height exceeds `max_dim`.
    /// If already within `max_dim`, returns a clone.
    pub fn resize_max_dim(&self, max_dim: u32) -> ChuniResult<Self> {
        self.validate()?;
        if max_dim == 0 || (self.width <= max_dim && self.height <= max_dim) {
            return Ok(self.clone());
        }

        let (new_w, new_h) = if self.width >= self.height {
            let h = ((self.height as u64 * max_dim as u64) / self.width as u64).max(1) as u32;
            (max_dim, h)
        } else {
            let w = ((self.width as u64 * max_dim as u64) / self.height as u64).max(1) as u32;
            (w, max_dim)
        };

        let img = RgbaImage::from_raw(self.width, self.height, self.rgba.clone())
            .ok_or_else(|| ChuniError::Media("failed to wrap RGBA image for resize".to_string()))?;
        let resized = image::imageops::resize(&img, new_w, new_h, FilterType::Triangle);

        Ok(Self {
            width: resized.width(),
            height: resized.height(),
            rgba: resized.into_raw(),
        })
    }

    /// Encode this RGBA8888 buffer into lossless PNG bytes.
    pub fn to_png_bytes(&self) -> ChuniResult<Vec<u8>> {
        self.validate()?;
        let img = RgbaImage::from_raw(self.width, self.height, self.rgba.clone())
            .ok_or_else(|| ChuniError::Media("failed to wrap RGBA image for PNG".to_string()))?;
        let mut cursor = Cursor::new(Vec::new());
        img.write_to(&mut cursor, ImageFormat::Png)
            .map_err(|e| ChuniError::Media(format!("PNG encode failed: {e}")))?;
        Ok(cursor.into_inner())
    }
}

/// Decode standard unencrypted `.dds` (`DDS ` magic), `.png`, `.webp`, or `.jpg` bytes into RGBA8888.
pub fn decode_image_bytes(bytes: &[u8]) -> ChuniResult<DecodedRgba> {
    if bytes.is_empty() {
        return Err(ChuniError::Media("empty image buffer".to_string()));
    }

    if bytes.len() >= 4 && &bytes[0..4] == b"DDS " {
        return decode_dds_bytes(bytes);
    }

    let dyn_img = image::load_from_memory(bytes)
        .map_err(|e| ChuniError::Media(format!("failed to decode image: {e}")))?;
    let rgba_img = dyn_img.to_rgba8();
    let width = rgba_img.width();
    let height = rgba_img.height();
    let rgba = rgba_img.into_raw();

    let decoded = DecodedRgba {
        width,
        height,
        rgba,
    };
    decoded.validate()?;
    Ok(decoded)
}

/// Read an image file from disk and decode it into RGBA8888.
pub fn decode_image_file(path: impl AsRef<Path>) -> ChuniResult<DecodedRgba> {
    let bytes = std::fs::read(path.as_ref())?;
    decode_image_bytes(&bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use ddsfile::{AlphaMode, D3D10ResourceDimension, Dds, DxgiFormat, NewDxgiParams};
    use std::path::PathBuf;
    use std::sync::Arc;
    use std::thread;

    fn build_dx9_dds(
        width: u32,
        height: u32,
        pf_flags: u32,
        fourcc: [u8; 4],
        rgb_bits: u32,
        r_mask: u32,
        g_mask: u32,
        b_mask: u32,
        a_mask: u32,
        pitch: u32,
        payload: &[u8],
    ) -> Vec<u8> {
        let mut buf = Vec::with_capacity(128 + payload.len());
        buf.extend_from_slice(b"DDS ");
        // DDS_HEADER (124 bytes)
        buf.extend_from_slice(&124u32.to_le_bytes()); // dwSize
        let flags: u32 = 0x1 | 0x2 | 0x4 | 0x1000 | if pitch > 0 { 0x8 } else { 0 };
        buf.extend_from_slice(&flags.to_le_bytes()); // dwFlags
        buf.extend_from_slice(&height.to_le_bytes());
        buf.extend_from_slice(&width.to_le_bytes());
        buf.extend_from_slice(&pitch.to_le_bytes());
        buf.extend_from_slice(&0u32.to_le_bytes()); // dwDepth
        buf.extend_from_slice(&0u32.to_le_bytes()); // dwMipMapCount
        buf.extend_from_slice(&[0u8; 44]); // dwReserved1[11]
        // DDS_PIXELFORMAT (32 bytes)
        buf.extend_from_slice(&32u32.to_le_bytes());
        buf.extend_from_slice(&pf_flags.to_le_bytes());
        buf.extend_from_slice(&fourcc);
        buf.extend_from_slice(&rgb_bits.to_le_bytes());
        buf.extend_from_slice(&r_mask.to_le_bytes());
        buf.extend_from_slice(&g_mask.to_le_bytes());
        buf.extend_from_slice(&b_mask.to_le_bytes());
        buf.extend_from_slice(&a_mask.to_le_bytes());
        // dwCaps..dwReserved2 (20 bytes)
        buf.extend_from_slice(&0x1000u32.to_le_bytes()); // DDSCAPS_TEXTURE
        buf.extend_from_slice(&[0u8; 16]);
        assert_eq!(buf.len(), 128);
        buf.extend_from_slice(payload);
        buf
    }

    #[test]
    fn decode_synthetic_png_webp_jpeg() {
        let mut img = RgbaImage::new(8, 6);
        for y in 0..6 {
            for x in 0..8 {
                img.put_pixel(x, y, image::Rgba([(x * 30) as u8, (y * 40) as u8, 200, 255]));
            }
        }
        let orig = DecodedRgba {
            width: 8,
            height: 6,
            rgba: img.clone().into_raw(),
        };

        // PNG lossless roundtrip
        let png_bytes = orig.to_png_bytes().expect("encode png");
        let decoded_png = decode_image_bytes(&png_bytes).expect("decode png");
        assert_eq!(decoded_png, orig);

        // WebP lossless roundtrip
        let mut webp_buf = Cursor::new(Vec::new());
        img.write_to(&mut webp_buf, ImageFormat::WebP)
            .expect("encode webp");
        let decoded_webp = decode_image_bytes(&webp_buf.into_inner()).expect("decode webp");
        assert_eq!(decoded_webp, orig);

        // JPEG decode
        let rgb_img = image::DynamicImage::ImageRgba8(img).to_rgb8();
        let mut jpg_buf = Cursor::new(Vec::new());
        rgb_img
            .write_to(&mut jpg_buf, ImageFormat::Jpeg)
            .expect("encode jpeg");
        let decoded_jpg = decode_image_bytes(&jpg_buf.into_inner()).expect("decode jpeg");
        assert_eq!(decoded_jpg.width, 8);
        assert_eq!(decoded_jpg.height, 6);
        assert_eq!(decoded_jpg.rgba.len(), 8 * 6 * 4);
    }

    #[test]
    fn decode_synthetic_dds_uncompressed_formats() {
        // 1) 16-bit RGB565 (exact match for A900 uncompressed jackets!)
        // Pure red (0xF800), pure green (0x07E0), pure blue (0x001F), white (0xFFFF)
        let mut rgb565_payload = Vec::new();
        for p in [0xF800u16, 0x07E0, 0x001F, 0xFFFF] {
            rgb565_payload.extend_from_slice(&p.to_le_bytes());
        }
        let dds_565 = build_dx9_dds(
            2,
            2,
            0x40, // DDPF_RGB
            [0; 4],
            16,
            0xF800,
            0x07E0,
            0x001F,
            0x0000,
            4,
            &rgb565_payload,
        );
        let dec = decode_image_bytes(&dds_565).expect("decode RGB565");
        assert_eq!(dec.width, 2);
        assert_eq!(dec.height, 2);
        assert_eq!(
            dec.rgba,
            vec![
                255, 0, 0, 255, // red
                0, 255, 0, 255, // green
                0, 0, 255, 255, // blue
                255, 255, 255, 255, // white
            ]
        );

        // 2) 32-bit A8R8G8B8 (BGRA little-endian)
        let bgra_payload = [
            10u8, 20, 30, 200, // B=10, G=20, R=30, A=200
            255, 128, 64, 255,
        ];
        let dds_argb = build_dx9_dds(
            2,
            1,
            0x41, // DDPF_RGB | DDPF_ALPHAPIXELS
            [0; 4],
            32,
            0x00FF_0000,
            0x0000_FF00,
            0x0000_00FF,
            0xFF00_0000,
            8,
            &bgra_payload,
        );
        let dec = decode_image_bytes(&dds_argb).expect("decode A8R8G8B8");
        assert_eq!(dec.rgba, vec![30, 20, 10, 200, 64, 128, 255, 255]);

        // 3) 32-bit X8R8G8B8 (alpha mask = 0 -> forced 255)
        let dds_xrgb = build_dx9_dds(
            2,
            1,
            0x40,
            [0; 4],
            32,
            0x00FF_0000,
            0x0000_FF00,
            0x0000_00FF,
            0,
            8,
            &bgra_payload,
        );
        let dec = decode_image_bytes(&dds_xrgb).expect("decode X8R8G8B8");
        assert_eq!(dec.rgba, vec![30, 20, 10, 255, 64, 128, 255, 255]);

        // 4) 24-bit R8G8B8 (BGR byte order in DX9 D3DFMT_R8G8B8)
        let bgr24 = [5u8, 10, 15, 25, 50, 75];
        let dds_rgb24 = build_dx9_dds(
            2,
            1,
            0x40,
            [0; 4],
            24,
            0x00FF_0000,
            0x0000_FF00,
            0x0000_00FF,
            0,
            6,
            &bgr24,
        );
        let dec = decode_image_bytes(&dds_rgb24).expect("decode 24-bit RGB");
        assert_eq!(dec.rgba, vec![15, 10, 5, 255, 75, 50, 25, 255]);

        // 5) 16-bit A4R4G4B4
        let argb4444 = 0x8F0Au16.to_le_bytes(); // A=8, R=15, G=0, B=10
        let dds_4444 = build_dx9_dds(
            1,
            1,
            0x41,
            [0; 4],
            16,
            0x0F00,
            0x00F0,
            0x000F,
            0xF000,
            2,
            &argb4444,
        );
        let dec = decode_image_bytes(&dds_4444).expect("decode A4R4G4B4");
        assert_eq!(dec.rgba, vec![255, 0, 170, 136]);
    }

    #[test]
    fn decode_synthetic_dds_bcn_all_formats() {
        // DXT1 (BC1) 5x3 non-multiple-of-4: 2x1 blocks = 16 bytes
        // Block: c0=0xF800 (red), c1=0x001F (blue), c0 > c1 => 4-color opaque; indices all 0 => pure red
        let mut dxt1_block = [0u8; 8];
        dxt1_block[0..2].copy_from_slice(&0xF800u16.to_le_bytes());
        dxt1_block[2..4].copy_from_slice(&0x001Fu16.to_le_bytes());
        // Block 2: indices all 1 (0x55555555) => pure blue
        let mut dxt1_block2 = dxt1_block;
        dxt1_block2[4..8].copy_from_slice(&0x5555_5555u32.to_le_bytes());
        let mut payload = Vec::new();
        payload.extend_from_slice(&dxt1_block);
        payload.extend_from_slice(&dxt1_block2);

        let dds_dxt1 = build_dx9_dds(5, 3, 0x4, *b"DXT1", 0, 0, 0, 0, 0, 0, &payload);
        let dec = decode_image_bytes(&dds_dxt1).expect("decode DXT1 5x3");
        assert_eq!(dec.width, 5);
        assert_eq!(dec.height, 3);
        assert_eq!(dec.rgba.len(), 5 * 3 * 4);
        // Pixel (0,0) = red, pixel (4,0) = blue
        assert_eq!(&dec.rgba[0..4], &[255, 0, 0, 255]);
        assert_eq!(&dec.rgba[16..20], &[0, 0, 255, 255]);

        // DXT3 (BC2) 4x4: explicit 4-bit alpha = 0x8 (136), color = green
        let mut dxt3_block = [0u8; 16];
        dxt3_block[0..8].fill(0x88);
        dxt3_block[8..10].copy_from_slice(&0x07E0u16.to_le_bytes());
        dxt3_block[10..12].copy_from_slice(&0x0000u16.to_le_bytes());
        let dds_dxt3 = build_dx9_dds(4, 4, 0x4, *b"DXT3", 0, 0, 0, 0, 0, 0, &dxt3_block);
        let dec = decode_image_bytes(&dds_dxt3).expect("decode DXT3");
        assert_eq!(&dec.rgba[0..4], &[0, 255, 0, 136]);

        // DXT5 (BC3) 4x4: alpha0=200, alpha1=100, indices all 0 -> alpha=200
        let mut dxt5_block = [0u8; 16];
        dxt5_block[0] = 200;
        dxt5_block[1] = 100;
        dxt5_block[8..10].copy_from_slice(&0xFFFFu16.to_le_bytes());
        let dds_dxt5 = build_dx9_dds(4, 4, 0x4, *b"DXT5", 0, 0, 0, 0, 0, 0, &dxt5_block);
        let dec = decode_image_bytes(&dds_dxt5).expect("decode DXT5");
        assert_eq!(&dec.rgba[0..4], &[255, 255, 255, 200]);

        // ATI1 (BC4) & ATI2 (BC5)
        let mut bc4_block = [0u8; 8];
        bc4_block[0] = 180;
        bc4_block[1] = 20;
        let dds_bc4 = build_dx9_dds(4, 4, 0x4, *b"ATI1", 0, 0, 0, 0, 0, 0, &bc4_block);
        let dec = decode_image_bytes(&dds_bc4).expect("decode BC4");
        assert_eq!(&dec.rgba[0..4], &[180, 180, 180, 255]);

        let mut bc5_block = [0u8; 16];
        bc5_block[0] = 220;
        bc5_block[8] = 90;
        let dds_bc5 = build_dx9_dds(4, 4, 0x4, *b"ATI2", 0, 0, 0, 0, 0, 0, &bc5_block);
        let dec = decode_image_bytes(&dds_bc5).expect("decode BC5");
        assert_eq!(&dec.rgba[0..4], &[220, 90, 0, 255]);

        // DX10 BC7 Mode 6 (single subset, 7-bit RGBA + 1 p-bit = 8-bit exact!)
        // Mode 6 prefix = 0b0100_0000 (bit 6 = 1), followed by R0,R1,G0,G1,B0,B1,A0,A1 (7 bits each),
        // P0,P1 (1 bit each), 63 index bits (all 0 -> selects endpoint 0).
        let mut dds_bc7 = Dds::new_dxgi(NewDxgiParams {
            height: 4,
            width: 4,
            depth: None,
            format: DxgiFormat::BC7_UNorm,
            mipmap_levels: Some(1),
            array_layers: Some(1),
            caps2: None,
            is_cubemap: false,
            resource_dimension: D3D10ResourceDimension::Texture2D,
            alpha_mode: AlphaMode::Straight,
        })
        .expect("create DX10 BC7");

        // Build a mode 6 block with E0 = (254, 128, 64, 254), P0 = 0 (since 7-bit << 1 | 0)
        // R0=127 (0x7F), R1=0, G0=64 (0x40), G1=0, B0=32 (0x20), B1=0, A0=127 (0x7F), A1=0
        let mut bits: u128 = 0;
        let mut pos = 0u32;
        let mut push = |val: u128, n: u32| {
            bits |= (val & ((1u128 << n) - 1)) << pos;
            pos += n;
        };
        push(0b100_0000, 7); // mode 6
        push(127, 7); // R0 -> 254
        push(0, 7);   // R1
        push(64, 7);  // G0 -> 128
        push(0, 7);   // G1
        push(32, 7);  // B0 -> 64
        push(0, 7);   // B1
        push(127, 7); // A0 -> 254
        push(0, 7);   // A1
        push(1, 1);   // P0 = 1 -> R0=255, G0=129, B0=65, A0=255
        push(0, 1);   // P1
        // remaining 63 index bits = 0
        dds_bc7.data.copy_from_slice(&bits.to_le_bytes());

        let mut bc7_bytes = Vec::new();
        dds_bc7.write(&mut bc7_bytes).expect("write DX10 BC7");
        let dec = decode_image_bytes(&bc7_bytes).expect("decode DX10 BC7");
        assert_eq!(dec.width, 4);
        assert_eq!(dec.height, 4);
        for px in dec.rgba.chunks_exact(4) {
            assert_eq!(px, &[255, 129, 65, 255]);
        }
    }

    #[test]
    fn reject_corrupt_or_truncated_inputs_without_panic() {
        assert!(decode_image_bytes(&[]).is_err());
        assert!(decode_image_bytes(b"DDS ").is_err());
        assert!(decode_image_bytes(b"not an image at all").is_err());

        // Truncated DXT1 payload
        let bad_dxt1 = build_dx9_dds(300, 300, 0x4, *b"DXT1", 0, 0, 0, 0, 0, 0, &[0u8; 16]);
        assert!(decode_image_bytes(&bad_dxt1).is_err());
    }

    #[test]
    fn image_cache_raw_png_thumbnail_and_concurrency() {
        let tmp = tempfile::tempdir().expect("tempdir");

        // Create a 32x16 test PNG
        let mut img = RgbaImage::new(32, 16);
        for y in 0..16 {
            for x in 0..32 {
                img.put_pixel(x, y, image::Rgba([(x * 8) as u8, (y * 16) as u8, 128, 255]));
            }
        }
        let orig = DecodedRgba {
            width: 32,
            height: 16,
            rgba: img.into_raw(),
        };
        let png_bytes = Arc::new(orig.to_png_bytes().expect("encode png"));

        // Raw cache hit/miss + thumbnail
        let raw_cache = ImageCache::new(tmp.path().join("raw")).expect("init raw cache");
        let key = ImageCache::compute_key(&png_bytes, Some(16));
        assert!(raw_cache.get(&key).expect("miss check").is_none());

        let thumb = raw_cache
            .decode_or_get(&png_bytes, Some(16))
            .expect("decode+cache");
        assert_eq!(thumb.width, 16);
        assert_eq!(thumb.height, 8);
        assert_eq!(thumb.rgba.len(), 16 * 8 * 4);

        let hit = raw_cache
            .get(&key)
            .expect("hit check")
            .expect("expected cache hit");
        assert_eq!(hit, thumb);

        // PNG cache format
        let png_cache =
            ImageCache::with_format(tmp.path().join("png"), CacheFormat::Png).expect("png cache");
        let dec1 = png_cache
            .decode_or_get(&png_bytes, None)
            .expect("png cache populate");
        let dec2 = png_cache
            .decode_or_get(&png_bytes, None)
            .expect("png cache hit");
        assert_eq!(dec1, orig);
        assert_eq!(dec2, orig);

        // Concurrent multi-thread stress test on same key
        let conc_cache = Arc::new(ImageCache::new(tmp.path().join("conc")).expect("conc cache"));
        let mut handles = Vec::new();
        for _ in 0..8 {
            let c = Arc::clone(&conc_cache);
            let b = Arc::clone(&png_bytes);
            handles.push(thread::spawn(move || {
                for _ in 0..5 {
                    let res = c.decode_or_get(&b, None).expect("concurrent decode_or_get");
                    assert_eq!(res.width, 32);
                    assert_eq!(res.height, 16);
                    assert_eq!(res.rgba.len(), 32 * 16 * 4);
                }
            }));
        }
        for h in handles {
            h.join().expect("thread join");
        }

        // Verify zero leftover .tmp files
        for entry in std::fs::read_dir(conc_cache.cache_dir()).expect("read_dir") {
            let p = entry.expect("entry").path();
            assert_ne!(
                p.extension().and_then(|e| e.to_str()),
                Some("tmp"),
                "found leftover tmp file: {}",
                p.display()
            );
        }
    }

    #[test]
    fn real_corpus_50_plus_dds_jackets_and_edge_formats() {
        let a000_music = PathBuf::from("E:/Game/mate/data/A000/music");
        if !a000_music.exists() {
            // Skip cleanly only on environments without local game assets.
            return;
        }

        // Collect at least 60 real .dds jackets from A000/music (deterministic sorted order)
        let mut dds_paths = Vec::new();
        let mut dirs: Vec<PathBuf> = std::fs::read_dir(&a000_music)
            .expect("read A000/music")
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| p.is_dir())
            .collect();
        dirs.sort();

        for dir in dirs {
            if let Ok(entries) = std::fs::read_dir(&dir) {
                for entry in entries.flatten() {
                    let p = entry.path();
                    if p.extension()
                        .and_then(|e| e.to_str())
                        .is_some_and(|ext| ext.eq_ignore_ascii_case("dds"))
                    {
                        dds_paths.push(p);
                    }
                }
            }
            if dds_paths.len() >= 60 {
                break;
            }
        }

        assert!(
            dds_paths.len() >= 50,
            "expected >= 50 real DDS jackets in A000/music, found {}",
            dds_paths.len()
        );

        let tmp = tempfile::tempdir().expect("tempdir");
        let cache = ImageCache::new(tmp.path()).expect("init cache");

        for (i, path) in dds_paths.iter().enumerate() {
            let bytes = std::fs::read(path).expect("read real DDS");
            let img = decode_image_bytes(&bytes)
                .unwrap_or_else(|e| panic!("failed to decode {}: {e}", path.display()));
            assert!(img.width > 0 && img.height > 0);
            assert_eq!(img.rgba.len(), (img.width as usize) * (img.height as usize) * 4);
            assert!(
                img.rgba.iter().any(|&b| b != 0),
                "decoded image {} was all zeros",
                path.display()
            );

            // Exercise disk cache on first 10 real jackets
            if i < 10 {
                let cached = cache
                    .decode_or_get(&bytes, Some(128))
                    .expect("cache real jacket");
                assert_eq!(cached.width, 128);
                assert_eq!(cached.height, 128);
                let hit = cache
                    .decode_or_get(&bytes, Some(128))
                    .expect("cache hit real jacket");
                assert_eq!(cached, hit);
            }
        }

        // Also explicitly verify all real edge-case formats discovered in corpus_audit:
        // 1) 16-bit uncompressed RGB565 jacket (A900)
        let rgb565_jacket =
            PathBuf::from("E:/Game/mate/bin/option/A900/music/music0043/CHU_UI_Jacket_0043.dds");
        if rgb565_jacket.exists() {
            let img = decode_image_file(&rgb565_jacket).expect("decode real 16-bit RGB565 jacket");
            assert_eq!((img.width, img.height), (300, 300));
            assert_eq!(img.rgba.len(), 300 * 300 * 4);
            assert!(img.rgba.iter().any(|&b| b != 0));
        }

        // 2) DXT5 jacket (A900)
        let dxt5_jacket =
            PathBuf::from("E:/Game/mate/bin/option/A900/music/music0647/CHU_UI_Jacket_0647.dds");
        if dxt5_jacket.exists() {
            let img = decode_image_file(&dxt5_jacket).expect("decode real DXT5 jacket");
            assert_eq!((img.width, img.height), (300, 300));
            assert_eq!(img.rgba.len(), 300 * 300 * 4);
        }

        // 3) Mipmap=9 DXT1 jacket (A900)
        let mip9_jacket =
            PathBuf::from("E:/Game/mate/bin/option/A900/music/music0014/CHU_UI_Jacket_0014.dds");
        if mip9_jacket.exists() {
            let img = decode_image_file(&mip9_jacket).expect("decode real mip9 jacket");
            assert_eq!((img.width, img.height), (300, 300));
            assert_eq!(img.rgba.len(), 300 * 300 * 4);
        }

        // 4) Non-multiple-of-4 DXT1 stage texture (960x450)
        let stage_960x450 =
            PathBuf::from("E:/Game/mate/bin/option/A001/stage/stage000012/CHU_UI_Stage_00012.dds");
        if stage_960x450.exists() {
            let img = decode_image_file(&stage_960x450).expect("decode real 960x450 DXT1 stage");
            assert_eq!((img.width, img.height), (960, 450));
            assert_eq!(img.rgba.len(), 960 * 450 * 4);
        }
    }

    #[test]
    fn real_corpus_note_skins_portraits_and_stages() {
        let data_dds_dir = PathBuf::from("E:/Game/mate/data/dds");
        if !data_dds_dir.exists() {
            return;
        }

        // 1) All note/lane skin DDS files in E:/Game/mate/data/dds/
        let required_skins = [
            "chu_notes_holdjoint_v10.dds",
            "chu_notes_slide_line_v10.dds",
            "chu_notes_airhold_slidejoint_v10.dds",
            "ntt_ahline.dds",
            "ntt_ahline_pink.dds",
            "ntt_ahline_sky.dds",
            "ntt_airlad_line.dds",
        ];
        for name in required_skins {
            let p = data_dds_dir.join(name);
            assert!(p.exists(), "missing expected note skin: {}", p.display());
            let img = decode_image_file(&p)
                .unwrap_or_else(|e| panic!("failed to decode note skin {}: {e}", p.display()));
            assert!(img.width > 0 && img.height > 0);
            assert_eq!(img.rgba.len(), (img.width as usize) * (img.height as usize) * 4);
            assert!(
                img.rgba.iter().any(|&b| b != 0),
                "decoded note skin {} was all zeros",
                p.display()
            );
        }

        let mut all_skin_files: Vec<PathBuf> = std::fs::read_dir(&data_dds_dir)
            .expect("read data/dds")
            .flatten()
            .map(|e| e.path())
            .filter(|p| {
                p.is_file()
                    && p.extension()
                        .and_then(|e| e.to_str())
                        .is_some_and(|ext| ext.eq_ignore_ascii_case("dds"))
            })
            .collect();
        all_skin_files.sort();
        assert!(
            all_skin_files.len() >= 16,
            "expected >= 16 DDS files in data/dds, found {}",
            all_skin_files.len()
        );
        for p in &all_skin_files {
            let img = decode_image_file(p)
                .unwrap_or_else(|e| panic!("failed to decode {}: {e}", p.display()));
            assert!(img.width > 0 && img.height > 0);
            assert_eq!(img.rgba.len(), (img.width as usize) * (img.height as usize) * 4);
            assert!(img.rgba.iter().any(|&b| b != 0));
        }

        // 2) Sample character portraits in E:/Game/mate/data/A000/ddsImage/ (DXT5 1080/512/128)
        let dds_image_dir = PathBuf::from("E:/Game/mate/data/A000/ddsImage");
        if dds_image_dir.exists() {
            let mut dirs: Vec<PathBuf> = std::fs::read_dir(&dds_image_dir)
                .expect("read A000/ddsImage")
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.is_dir())
                .collect();
            dirs.sort();
            let mut portrait_count = 0usize;
            for dir in dirs.into_iter().take(10) {
                let mut files: Vec<PathBuf> = std::fs::read_dir(&dir)
                    .expect("read ddsImage subdir")
                    .flatten()
                    .map(|e| e.path())
                    .filter(|p| {
                        p.extension()
                            .and_then(|e| e.to_str())
                            .is_some_and(|ext| ext.eq_ignore_ascii_case("dds"))
                    })
                    .collect();
                files.sort();
                for p in files {
                    let img = decode_image_file(&p)
                        .unwrap_or_else(|e| panic!("failed to decode portrait {}: {e}", p.display()));
                    assert!(img.width > 0 && img.height > 0);
                    assert_eq!(img.rgba.len(), (img.width as usize) * (img.height as usize) * 4);
                    assert!(img.rgba.iter().any(|&b| b != 0));
                    portrait_count += 1;
                }
            }
            assert!(
                portrait_count >= 20,
                "expected >= 20 portrait DDS decoded, got {portrait_count}"
            );
        }

        // 3) Sample stages in E:/Game/mate/data/A000/stage/ (DXT1 960x450 non-4-multiple height)
        let stage_dir = PathBuf::from("E:/Game/mate/data/A000/stage");
        if stage_dir.exists() {
            let mut dirs: Vec<PathBuf> = std::fs::read_dir(&stage_dir)
                .expect("read A000/stage")
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.is_dir())
                .collect();
            dirs.sort();
            let mut stage_count = 0usize;
            for dir in dirs.into_iter().take(25) {
                for entry in std::fs::read_dir(&dir).expect("read stage subdir").flatten() {
                    let p = entry.path();
                    if p.extension()
                        .and_then(|e| e.to_str())
                        .is_some_and(|ext| ext.eq_ignore_ascii_case("dds"))
                    {
                        let img = decode_image_file(&p)
                            .unwrap_or_else(|e| panic!("failed to decode stage {}: {e}", p.display()));
                        assert!(img.width > 0 && img.height > 0);
                        assert_eq!(img.rgba.len(), (img.width as usize) * (img.height as usize) * 4);
                        assert!(img.rgba.iter().any(|&b| b != 0));
                        stage_count += 1;
                    }
                }
            }
            assert!(
                stage_count >= 20,
                "expected >= 20 stage DDS decoded, got {stage_count}"
            );
        }
    }

    #[test]
    #[ignore = "full 2,253-jacket corpus sweep across A000 + A001 + A900"]
    fn real_corpus_all_2253_jackets_sweep() {
        let roots = [
            PathBuf::from("E:/Game/mate/data/A000/music"),
            PathBuf::from("E:/Game/mate/bin/option/A001/music"),
            PathBuf::from("E:/Game/mate/bin/option/A900/music"),
        ];
        let mut decoded_count = 0usize;
        for root in &roots {
            if !root.exists() {
                continue;
            }
            for entry in std::fs::read_dir(root).expect("read music dir").flatten() {
                let dir = entry.path();
                if !dir.is_dir() {
                    continue;
                }
                for file in std::fs::read_dir(&dir).expect("read song dir").flatten() {
                    let p = file.path();
                    if p.extension()
                        .and_then(|e| e.to_str())
                        .is_some_and(|ext| ext.eq_ignore_ascii_case("dds"))
                    {
                        let img = decode_image_file(&p)
                            .unwrap_or_else(|e| panic!("failed on {}: {e}", p.display()));
                        assert!(img.width > 0 && img.height > 0);
                        assert_eq!(
                            img.rgba.len(),
                            (img.width as usize) * (img.height as usize) * 4
                        );
                        decoded_count += 1;
                    }
                }
            }
        }
        assert!(
            decoded_count >= 2200,
            "expected >= 2200 jackets, decoded {decoded_count}"
        );
        println!("Decoded all {decoded_count} real DDS jackets across A000+A001+A900 with 0 failures!");
    }
}
