//! High-speed concurrent-safe SHA-256 disk image/thumbnail cache.
//! Writes atomically via unique `.tmp` + `rename` so readers never observe partial files.

use crate::{decode_image_bytes, DecodedRgba};
use chuni_types::{ChuniError, ChuniResult};
use sha2::{Digest, Sha256};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

const RAW_MAGIC: &[u8; 8] = b"CRGBA001";
static TMP_COUNTER: AtomicU64 = AtomicU64::new(1);

/// Storage encoding on disk for [`ImageCache`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum CacheFormat {
    /// Uncompressed lightweight RGBA8888 with 16-byte header (fastest read, zero decode CPU).
    #[default]
    Raw,
    /// Lossless PNG file on disk (smaller footprint, standard inspectable image).
    Png,
}

/// Content-addressed (SHA-256) concurrent-safe disk cache for decoded images and thumbnails.
#[derive(Debug, Clone)]
pub struct ImageCache {
    cache_dir: PathBuf,
    format: CacheFormat,
}

impl ImageCache {
    /// Create or open an `ImageCache` in `cache_dir` using fast raw RGBA storage.
    pub fn new(cache_dir: impl AsRef<Path>) -> ChuniResult<Self> {
        Self::with_format(cache_dir, CacheFormat::Raw)
    }

    /// Create or open an `ImageCache` with explicit on-disk storage format (`Raw` or `Png`).
    pub fn with_format(cache_dir: impl AsRef<Path>, format: CacheFormat) -> ChuniResult<Self> {
        let dir = cache_dir.as_ref().to_path_buf();
        fs::create_dir_all(&dir)?;
        Ok(Self {
            cache_dir: dir,
            format,
        })
    }

    pub fn cache_dir(&self) -> &Path {
        &self.cache_dir
    }

    pub fn format(&self) -> CacheFormat {
        self.format
    }

    /// Compute the deterministic SHA-256 cache key for source image bytes and optional max dimension.
    pub fn compute_key(source_bytes: &[u8], max_dim: Option<u32>) -> String {
        let mut hasher = Sha256::new();
        hasher.update(source_bytes);
        let digest = hex::encode(hasher.finalize());
        match max_dim {
            Some(dim) if dim > 0 => format!("{digest}_s{dim}"),
            _ => format!("{digest}_orig"),
        }
    }

    /// Compute the cache file path for a given key.
    pub fn entry_path(&self, key: &str) -> PathBuf {
        let ext = match self.format {
            CacheFormat::Raw => "crgba",
            CacheFormat::Png => "png",
        };
        self.cache_dir.join(format!("{key}.{ext}"))
    }

    /// Look up a cached image by key. Returns `Ok(None)` on cache miss or corrupted entry.
    pub fn get(&self, key: &str) -> ChuniResult<Option<DecodedRgba>> {
        let path = self.entry_path(key);
        let bytes = match fs::read(&path) {
            Ok(b) => b,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
            Err(e) => return Err(ChuniError::Io(e.to_string())),
        };

        match self.format {
            CacheFormat::Raw => match decode_raw_cache_bytes(&bytes) {
                Ok(img) => Ok(Some(img)),
                Err(_) => Ok(None), // Treat corrupt cache entry as miss so caller regenerates cleanly
            },
            CacheFormat::Png => match decode_image_bytes(&bytes) {
                Ok(img) => Ok(Some(img)),
                Err(_) => Ok(None),
            },
        }
    }

    /// Store a decoded image under `key` using atomic `.tmp` write + rename.
    pub fn put(&self, key: &str, image: &DecodedRgba) -> ChuniResult<PathBuf> {
        image.validate()?;
        let payload = match self.format {
            CacheFormat::Raw => encode_raw_cache_bytes(image),
            CacheFormat::Png => image.to_png_bytes()?,
        };
        let final_path = self.entry_path(key);
        atomic_write_file(&self.cache_dir, &final_path, key, &payload)?;
        Ok(final_path)
    }

    /// Decode `source_bytes` (with optional `max_dim` thumbnail downscale), using the disk cache.
    /// On cache hit, returns directly from disk without decoding the original DDS/PNG/WebP.
    pub fn decode_or_get(
        &self,
        source_bytes: &[u8],
        max_dim: Option<u32>,
    ) -> ChuniResult<DecodedRgba> {
        let key = Self::compute_key(source_bytes, max_dim);
        if let Some(hit) = self.get(&key)? {
            return Ok(hit);
        }

        let mut decoded = decode_image_bytes(source_bytes)?;
        if let Some(dim) = max_dim {
            if dim > 0 && (decoded.width > dim || decoded.height > dim) {
                decoded = decoded.resize_max_dim(dim)?;
            }
        }

        // Best-effort atomic populate (if another thread raced us, atomic_write_file handles it).
        let _ = self.put(&key, &decoded)?;
        Ok(decoded)
    }

    /// Remove cached entries in `cache_dir`, returning how many files were deleted.
    pub fn clear(&self) -> ChuniResult<usize> {
        let mut removed = 0usize;
        for entry in fs::read_dir(&self.cache_dir)? {
            let entry = entry?;
            let path = entry.path();
            if path.is_file() {
                if let Some(ext) = path.extension().and_then(|s| s.to_str()) {
                    if matches!(ext, "crgba" | "png" | "tmp") && fs::remove_file(&path).is_ok() {
                        removed += 1;
                    }
                }
            }
        }
        Ok(removed)
    }
}

fn encode_raw_cache_bytes(image: &DecodedRgba) -> Vec<u8> {
    let mut buf = Vec::with_capacity(16 + image.rgba.len());
    buf.extend_from_slice(RAW_MAGIC);
    buf.extend_from_slice(&image.width.to_le_bytes());
    buf.extend_from_slice(&image.height.to_le_bytes());
    buf.extend_from_slice(&image.rgba);
    buf
}

fn decode_raw_cache_bytes(bytes: &[u8]) -> ChuniResult<DecodedRgba> {
    if bytes.len() < 16 || &bytes[0..8] != RAW_MAGIC {
        return Err(ChuniError::Media("invalid raw cache header".to_string()));
    }
    let width = u32::from_le_bytes([bytes[8], bytes[9], bytes[10], bytes[11]]);
    let height = u32::from_le_bytes([bytes[12], bytes[13], bytes[14], bytes[15]]);
    let expected = (width as usize)
        .checked_mul(height as usize)
        .and_then(|n| n.checked_mul(4))
        .ok_or_else(|| ChuniError::Media("raw cache size overflow".to_string()))?;

    if width == 0 || height == 0 || bytes.len() != 16 + expected {
        return Err(ChuniError::Media("corrupted raw cache payload".to_string()));
    }

    Ok(DecodedRgba {
        width,
        height,
        rgba: bytes[16..].to_vec(),
    })
}

fn atomic_write_file(
    cache_dir: &Path,
    final_path: &Path,
    key: &str,
    payload: &[u8],
) -> ChuniResult<()> {
    fs::create_dir_all(cache_dir)?;
    let seq = TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
    let pid = std::process::id();
    let tmp_path = cache_dir.join(format!("{key}.{pid}.{seq}.tmp"));

    {
        let mut f = fs::File::create(&tmp_path)?;
        f.write_all(payload)?;
        f.flush()?;
    }

    match fs::rename(&tmp_path, final_path) {
        Ok(()) => Ok(()),
        Err(err) => {
            // On Windows, concurrent rename to an already-existing immutable content-addressed
            // cache file can return AlreadyExists or PermissionDenied while another reader/writer
            // owns the destination. If final_path exists with valid non-zero size, clean up tmp.
            let _ = fs::remove_file(&tmp_path);
            if let Ok(meta) = fs::metadata(final_path) {
                if meta.is_file() && meta.len() > 0 {
                    return Ok(());
                }
            }
            Err(ChuniError::Io(format!(
                "atomic cache rename failed for {}: {err}",
                final_path.display()
            )))
        }
    }
}
