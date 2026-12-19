//! Frozen 10-group C-ABI FFI layer for ChuniPort Core SDK (`chuni_core`).
//! Strictly aligned with `E:/ChuniPort/contracts/ffi_contract.h`.

mod bridge;
mod error;
mod handles;
mod memory;
pub mod step_bin;

pub use crate::step_bin::{
    ChuniBinJudgeEvent, ChuniStepBinBuffer, CHUNI_BIN_ABI_VERSION, CHUNI_BIN_MAX_ACTIVE,
    CHUNI_BIN_MAX_COMPLETED, CHUNI_BIN_MAX_EVENTS, CHUNI_BIN_MAX_LIT_SUSTAIN,
    CHUNI_BIN_OVERFLOW_ACTIVE, CHUNI_BIN_OVERFLOW_COMPLETED, CHUNI_BIN_OVERFLOW_EVENTS,
    CHUNI_BIN_OVERFLOW_LIT_SUSTAIN, CHUNI_EV_FLAG_IS_AIR, CHUNI_EV_FLAG_IS_FAST,
    CHUNI_EV_FLAG_IS_HEAVEN, CHUNI_EV_FLAG_IS_LATE, CHUNI_GRADE_ATTACK, CHUNI_GRADE_JUSTICE,
    CHUNI_GRADE_JUSTICE_CRITICAL, CHUNI_GRADE_MISS, CHUNI_STEP_FLAG_ALL_JUSTICE,
    CHUNI_STEP_FLAG_ALL_JUSTICE_CRITICAL, CHUNI_STEP_FLAG_CLEARED, CHUNI_STEP_FLAG_FINISHED,
    CHUNI_STEP_FLAG_FULL_COMBO, CHUNI_STEP_FLAG_OVERFLOW,
};

use crate::bridge::{ChartLoadOpts, SessionHandle, VfsHandle};
use crate::error::{
    clear_last_error, error_to_code, get_last_error_ptr, panic_payload_to_string, set_last_error,
    ERR_PANIC,
};
use crate::handles::HandleRegistry;
use crate::memory::{
    bytes_to_raw, cstr_opt_to_str, cstr_to_str, free_buffer, free_string, json_to_raw,
    string_to_raw,
};
use chuni_types::{
    CatalogFilter, ChuniError, ChuniResult, CompiledChart, JudgeConfig, SegatoolsProfile,
    VfsMountConfig,
};
use once_cell::sync::Lazy;
use parking_lot::Mutex;
use std::ffi::c_char;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::Path;
use std::ptr;

static VFS_REGISTRY: Lazy<HandleRegistry<VfsHandle>> = Lazy::new(HandleRegistry::new);
static SESSION_REGISTRY: Lazy<HandleRegistry<Mutex<SessionHandle>>> =
    Lazy::new(HandleRegistry::new);

fn guard_ptr<T, F>(f: F) -> *mut T
where
    F: FnOnce() -> ChuniResult<*mut T>,
{
    clear_last_error();
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(ptr)) => ptr,
        Ok(Err(err)) => {
            set_last_error(err.to_string());
            ptr::null_mut()
        }
        Err(payload) => {
            set_last_error(panic_payload_to_string(payload));
            ptr::null_mut()
        }
    }
}

fn guard_handle<F>(f: F) -> i64
where
    F: FnOnce() -> ChuniResult<i64>,
{
    clear_last_error();
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(handle)) => handle,
        Ok(Err(err)) => {
            let code = error_to_code(&err) as i64;
            set_last_error(err.to_string());
            code
        }
        Err(payload) => {
            set_last_error(panic_payload_to_string(payload));
            ERR_PANIC as i64
        }
    }
}

fn guard_status<F>(f: F) -> i32
where
    F: FnOnce() -> ChuniResult<()>,
{
    clear_last_error();
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(())) => 0,
        Ok(Err(err)) => {
            let code = error_to_code(&err);
            set_last_error(err.to_string());
            code
        }
        Err(payload) => {
            set_last_error(panic_payload_to_string(payload));
            ERR_PANIC
        }
    }
}

fn guard_void<F>(f: F)
where
    F: FnOnce(),
{
    if let Err(payload) = catch_unwind(AssertUnwindSafe(f)) {
        set_last_error(panic_payload_to_string(payload));
    }
}

// ============================================================================
// 1. Error & Memory Management
// ============================================================================

/// Returns a borrowed UTF-8 diagnostic string for the calling thread.
/// Valid until the next FFI call on the same thread.
#[no_mangle]
pub extern "C" fn chuni_last_error() -> *const c_char {
    match catch_unwind(AssertUnwindSafe(get_last_error_ptr)) {
        Ok(ptr) => ptr,
        Err(_) => b"panic in chuni_last_error\0".as_ptr() as *const c_char,
    }
}

/// Frees a UTF-8 C string returned by any `chuni_*` function.
///
/// # Safety
/// `ptr` must be NULL or a pointer previously returned by this library and not yet freed.
#[no_mangle]
pub unsafe extern "C" fn chuni_string_free(ptr: *mut c_char) {
    guard_void(|| free_string(ptr));
}

/// Frees a raw byte buffer returned by `chuni_media_decode_image`.
///
/// # Safety
/// `ptr` and `len` must match a buffer returned by this library and not yet freed.
#[no_mangle]
pub unsafe extern "C" fn chuni_buffer_free(ptr: *mut u8, len: usize) {
    guard_void(|| free_buffer(ptr, len));
}

// ============================================================================
// 2. Layered VFS Mount (A000 + option/A001..A999 + .chupack)
// ============================================================================

/// Mounts a layered VFS from JSON config (`VfsMountConfig`). Returns handle > 0 on success, <= 0 on error.
///
/// # Safety
/// `config_json` must be NULL or a valid NUL-terminated UTF-8 string.
#[no_mangle]
pub unsafe extern "C" fn chuni_vfs_mount(config_json: *const c_char) -> i64 {
    guard_handle(|| {
        let cfg: VfsMountConfig = match cstr_opt_to_str(config_json, "config_json")? {
            Some(s) if !s.trim().is_empty() => serde_json::from_str(s)
                .map_err(|e| ChuniError::InvalidArg(format!("invalid VfsMountConfig JSON: {e}")))?,
            _ => VfsMountConfig::default(),
        };
        let vfs = VfsHandle::mount(cfg)?;
        Ok(VFS_REGISTRY.insert(vfs))
    })
}

/// Unmounts and drops a mounted VFS handle. Unknown or <= 0 handles are ignored safely.
#[no_mangle]
pub extern "C" fn chuni_vfs_unmount(handle: i64) {
    guard_void(|| {
        let _ = VFS_REGISTRY.remove(handle);
    });
}

// ============================================================================
// 3. VFS Version & Layer Metadata
// ============================================================================

/// Returns JSON (`VfsVersionInfo`) describing mounted layers and effective data version.
#[no_mangle]
pub extern "C" fn chuni_vfs_version_info(handle: i64) -> *mut c_char {
    guard_ptr(|| {
        let vfs = VFS_REGISTRY
            .get(handle)
            .ok_or_else(|| ChuniError::InvalidArg(format!("invalid VFS handle: {handle}")))?;
        let info = vfs.version_info();
        json_to_raw(&info)
    })
}

// ============================================================================
// 4. Catalog Query (1,699+ songs, decimal constants, translations, modes)
// ============================================================================

/// Queries the mounted catalog with optional `CatalogFilter` JSON.
/// When `asset_kind` is omitted or `"songs"`, returns a JSON array of `MusicEntry`
/// (100% identical to v1). When `asset_kind` is `"characters"`, `"dds_images"`,
/// `"chara_roster"`, `"nameplates"`, `"frames"`, `"trophies"`, `"avatars"`, `"stages"`,
/// or `"ui_scenes"`, returns the corresponding JSON array (must be freed with `chuni_string_free`).
///
/// # Safety
/// `filter_json` must be NULL or a valid NUL-terminated UTF-8 string.
#[no_mangle]
pub unsafe extern "C" fn chuni_catalog_query(
    handle: i64,
    filter_json: *const c_char,
) -> *mut c_char {
    guard_ptr(|| {
        let vfs = VFS_REGISTRY
            .get(handle)
            .ok_or_else(|| ChuniError::InvalidArg(format!("invalid VFS handle: {handle}")))?;
        let filter: CatalogFilter = match cstr_opt_to_str(filter_json, "filter_json")? {
            Some(s) if !s.trim().is_empty() => serde_json::from_str(s)
                .map_err(|e| ChuniError::InvalidArg(format!("invalid CatalogFilter JSON: {e}")))?,
            _ => CatalogFilter::default(),
        };
        let payload = vfs.query_catalog_json(&filter)?;
        json_to_raw(&payload)
    })
}

// ============================================================================
// 5. Chart Parse & Timeline Compile (.c2s -> dual render/judge timeline JSON)
// ============================================================================

/// Loads and compiles a `.c2s` chart for `(music_id, diff_idx)` into `CompiledChart` JSON.
///
/// # Safety
/// `opts_json` must be NULL or a valid NUL-terminated UTF-8 string.
#[no_mangle]
pub unsafe extern "C" fn chuni_chart_load(
    handle: i64,
    music_id: i32,
    diff_idx: i32,
    opts_json: *const c_char,
) -> *mut c_char {
    guard_ptr(|| {
        let vfs = VFS_REGISTRY
            .get(handle)
            .ok_or_else(|| ChuniError::InvalidArg(format!("invalid VFS handle: {handle}")))?;
        let opts: ChartLoadOpts = match cstr_opt_to_str(opts_json, "opts_json")? {
            Some(s) if !s.trim().is_empty() => serde_json::from_str(s)
                .map_err(|e| ChuniError::InvalidArg(format!("invalid chart opts JSON: {e}")))?,
            _ => ChartLoadOpts::default(),
        };
        let compiled = vfs.load_chart(music_id, diff_idx, &opts)?;
        json_to_raw(&compiled)
    })
}

// ============================================================================
// 6. Real-Time Judgement Session State Machine
// ============================================================================

/// Creates a new real-time judgement session from `CompiledChart` JSON and optional `JudgeConfig` JSON.
/// Returns session handle > 0 on success, <= 0 on error.
///
/// # Safety
/// `chart_json` must be a valid NUL-terminated UTF-8 string; `judge_cfg_json` may be NULL.
#[no_mangle]
pub unsafe extern "C" fn chuni_session_create(
    chart_json: *const c_char,
    judge_cfg_json: *const c_char,
) -> i64 {
    guard_handle(|| {
        let chart_str = cstr_to_str(chart_json, "chart_json")?;
        let chart: CompiledChart = serde_json::from_str(chart_str)
            .map_err(|e| ChuniError::InvalidArg(format!("invalid CompiledChart JSON: {e}")))?;
        let judge_cfg: JudgeConfig = match cstr_opt_to_str(judge_cfg_json, "judge_cfg_json")? {
            Some(s) if !s.trim().is_empty() => serde_json::from_str(s)
                .map_err(|e| ChuniError::InvalidArg(format!("invalid JudgeConfig JSON: {e}")))?,
            _ => JudgeConfig::default(),
        };
        let session = SessionHandle::create(chart, judge_cfg)?;
        Ok(SESSION_REGISTRY.insert(Mutex::new(session)))
    })
}

/// Steps the judgement session at timestamp `now_ms` with 32-bit slider bitmask and 6-bit air sensor state.
/// Returns `SessionStepOutput` JSON (must be freed with `chuni_string_free`).
#[no_mangle]
pub extern "C" fn chuni_session_step(
    sess: i64,
    now_ms: f64,
    slider_mask32: u32,
    air_mask6: u8,
    air_motion: i8,
) -> *mut c_char {
    guard_ptr(|| {
        let entry = SESSION_REGISTRY
            .get(sess)
            .ok_or_else(|| ChuniError::InvalidArg(format!("invalid session handle: {sess}")))?;
        let output = entry
            .lock()
            .step(now_ms, slider_mask32, air_mask6, air_motion);
        json_to_raw(&output)
    })
}

/// Returns the current/final `SessionResult` JSON (must be freed with `chuni_string_free`).
#[no_mangle]
pub extern "C" fn chuni_session_result(sess: i64) -> *mut c_char {
    guard_ptr(|| {
        let entry = SESSION_REGISTRY
            .get(sess)
            .ok_or_else(|| ChuniError::InvalidArg(format!("invalid session handle: {sess}")))?;
        let res = entry.lock().result();
        json_to_raw(&res)
    })
}

/// Destroys a judgement session handle. Unknown or <= 0 handles are ignored safely.
#[no_mangle]
pub extern "C" fn chuni_session_destroy(sess: i64) {
    guard_void(|| {
        let _ = SESSION_REGISTRY.remove(sess);
    });
}

/// Optional incremental binary step fast-path (ABI v1) writing directly into a caller-owned
/// `ChuniStepBinBuffer` (zero JSON serialization / heap allocation on the hot path).
///
/// Returns `0` on success (`out_buf` populated), or a negative error code (`< 0`) on invalid
/// session handle, null/misaligned `out_buf`, or caught panic (session state is NOT stepped).
///
/// When `out_buf->overflow_flag != 0` (also mirrored in `out_buf->flags & CHUNI_STEP_FLAG_OVERFLOW`),
/// the step ALREADY succeeded; callers MUST retrieve the complete lossless `SessionStepOutput` JSON
/// via `chuni_session_take_overflow_json(sess)` rather than re-calling `chuni_session_step`.
///
/// # Safety
/// `out_buf` must be a valid, non-null, 8-byte-aligned writable pointer to `ChuniStepBinBuffer`.
#[no_mangle]
pub unsafe extern "C" fn chuni_session_step_bin(
    sess: i64,
    now_ms: f64,
    slider_mask32: u32,
    air_mask6: u8,
    air_motion: i8,
    out_buf: *mut ChuniStepBinBuffer,
) -> i32 {
    guard_status(|| {
        if out_buf.is_null() {
            return Err(ChuniError::InvalidArg(
                "out_buf must be non-null".to_string(),
            ));
        }
        if (out_buf as usize) % std::mem::align_of::<ChuniStepBinBuffer>() != 0 {
            return Err(ChuniError::InvalidArg(
                "out_buf must be 8-byte aligned".to_string(),
            ));
        }
        let entry = SESSION_REGISTRY
            .get(sess)
            .ok_or_else(|| ChuniError::InvalidArg(format!("invalid session handle: {sess}")))?;
        let mut guard = entry.lock();
        let output = guard.step(now_ms, slider_mask32, air_mask6, air_motion);
        let snap = guard.score_snapshot();
        let overflow = step_bin::write_step_bin_buffer(&output, &snap, out_buf);
        if overflow != 0 {
            guard.set_last_overflow_step(output);
        }
        Ok(())
    })
}

/// Lossless overflow fallback companion to `chuni_session_step_bin`.
///
/// Consumes and serializes the cached `SessionStepOutput` from the immediately preceding
/// `chuni_session_step_bin` call that reported `overflow_flag != 0`.
/// Returned UTF-8 JSON string MUST be freed with `chuni_string_free`.
/// Returns NULL (with `chuni_last_error()` populated) if the session handle is invalid or
/// no overflow snapshot is pending.
#[no_mangle]
pub extern "C" fn chuni_session_take_overflow_json(sess: i64) -> *mut c_char {
    guard_ptr(|| {
        let entry = SESSION_REGISTRY
            .get(sess)
            .ok_or_else(|| ChuniError::InvalidArg(format!("invalid session handle: {sess}")))?;
        let output = entry
            .lock()
            .take_last_overflow_step()
            .ok_or_else(|| ChuniError::NotFound("no pending overflow step snapshot".to_string()))?;
        json_to_raw(&output)
    })
}

// ============================================================================
// 7. Image Decode (.dds RGBA8/DXT1-5/BC7, .png, .webp -> RGBA8888 buffer)
// ============================================================================

/// Decodes a VFS image (`.dds`, `.png`, `.webp`, `.jpg`) into an RGBA8888 buffer.
/// Returned pointer MUST be freed with `chuni_buffer_free(ptr, *out_len)`.
///
/// # Safety
/// `vfs_rel_path` must be a valid NUL-terminated UTF-8 string.
/// `out_w`, `out_h`, and `out_len` must be valid non-null writable pointers.
#[no_mangle]
pub unsafe extern "C" fn chuni_media_decode_image(
    handle: i64,
    vfs_rel_path: *const c_char,
    out_w: *mut u32,
    out_h: *mut u32,
    out_len: *mut usize,
) -> *mut u8 {
    guard_ptr(|| {
        if out_w.is_null() || out_h.is_null() || out_len.is_null() {
            return Err(ChuniError::InvalidArg(
                "out_w, out_h, and out_len must be non-null".to_string(),
            ));
        }
        *out_w = 0;
        *out_h = 0;
        *out_len = 0;

        let vfs = VFS_REGISTRY
            .get(handle)
            .ok_or_else(|| ChuniError::InvalidArg(format!("invalid VFS handle: {handle}")))?;
        let rel_path = cstr_to_str(vfs_rel_path, "vfs_rel_path")?;
        let img = vfs.decode_image(rel_path)?;
        let expected_len = (img.width as usize)
            .checked_mul(img.height as usize)
            .and_then(|px| px.checked_mul(4))
            .ok_or_else(|| ChuniError::Media("decoded image dimensions overflow".to_string()))?;
        if img.rgba.len() != expected_len {
            return Err(ChuniError::Media(format!(
                "decoded RGBA buffer length mismatch: got {}, expected {expected_len}",
                img.rgba.len()
            )));
        }
        let (ptr, len) = bytes_to_raw(img.rgba);
        *out_w = img.width;
        *out_h = img.height;
        *out_len = len;
        Ok(ptr)
    })
}

// ============================================================================
// 8. Audio Transcode / Cache Pipeline (CueFile -> 48kHz PCM WAV)
// ============================================================================

/// Transcodes or synthesizes a 48kHz 16-bit PCM WAV file for `cue_id` to `out_wav_path`.
/// Returns 0 on success, negative error code on failure.
///
/// # Safety
/// `out_wav_path` must be a valid NUL-terminated UTF-8 string.
#[no_mangle]
pub unsafe extern "C" fn chuni_media_transcode_audio_to_path(
    handle: i64,
    cue_id: i32,
    out_wav_path: *const c_char,
) -> i32 {
    guard_status(|| {
        let vfs = VFS_REGISTRY
            .get(handle)
            .ok_or_else(|| ChuniError::InvalidArg(format!("invalid VFS handle: {handle}")))?;
        let out_path = cstr_to_str(out_wav_path, "out_wav_path")?;
        if out_path.trim().is_empty() {
            return Err(ChuniError::InvalidArg(
                "out_wav_path must not be empty".to_string(),
            ));
        }
        vfs.transcode_audio_to_path(cue_id, Path::new(out_path))
    })
}

// ============================================================================
// 9. Network Profile (segatools.ini / felica.txt) & Pluggable Sync Client
// ============================================================================

/// Parses a plaintext `segatools.ini` (and sibling `DEVICE/felica.txt`) into `SegatoolsProfile` JSON.
///
/// # Safety
/// `ini_path` must be a valid NUL-terminated UTF-8 string.
#[no_mangle]
pub unsafe extern "C" fn chuni_net_load_segatools(ini_path: *const c_char) -> *mut c_char {
    guard_ptr(|| {
        let path_str = cstr_to_str(ini_path, "ini_path")?;
        let profile = bridge::net_load_segatools(Path::new(path_str))?;
        json_to_raw(&profile)
    })
}

/// Executes a pluggable sync client request (online or SQLite offline-queued).
/// Returns response JSON string (must be freed with `chuni_string_free`).
///
/// # Safety
/// `profile_json` and `action` must be valid NUL-terminated UTF-8 strings; `payload_json` may be NULL.
#[no_mangle]
pub unsafe extern "C" fn chuni_net_request(
    profile_json: *const c_char,
    action: *const c_char,
    payload_json: *const c_char,
) -> *mut c_char {
    guard_ptr(|| {
        let profile_str = cstr_to_str(profile_json, "profile_json")?;
        let profile: SegatoolsProfile = serde_json::from_str(profile_str)
            .map_err(|e| ChuniError::InvalidArg(format!("invalid SegatoolsProfile JSON: {e}")))?;
        let action_str = cstr_to_str(action, "action")?;
        let payload_str = cstr_opt_to_str(payload_json, "payload_json")?.unwrap_or("{}");
        let resp_json = bridge::net_request(&profile, action_str, payload_str)?;
        Ok(string_to_raw(resp_json))
    })
}

// ============================================================================
// 10. Cross-Version Incremental Pack Importer / Upgrader (.chupack)
// ============================================================================

/// Imports or incrementally upgrades a `.chupack` directory while preserving user records.
/// Returns `PackUpgradeReport` JSON (must be freed with `chuni_string_free`).
///
/// # Safety
/// `src_path` and `dst_pack_dir` must be valid NUL-terminated UTF-8 strings; `progress_json_path` may be NULL.
#[no_mangle]
pub unsafe extern "C" fn chuni_pack_import_or_upgrade(
    src_path: *const c_char,
    dst_pack_dir: *const c_char,
    progress_json_path: *const c_char,
) -> *mut c_char {
    guard_ptr(|| {
        let src = cstr_to_str(src_path, "src_path")?;
        let dst = cstr_to_str(dst_pack_dir, "dst_pack_dir")?;
        let progress = cstr_opt_to_str(progress_json_path, "progress_json_path")?
            .filter(|s| !s.trim().is_empty())
            .map(Path::new);
        let report = bridge::pack_import_or_upgrade(Path::new(src), Path::new(dst), progress)?;
        json_to_raw(&report)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::{CStr, CString};

    unsafe fn take_string(ptr: *mut c_char) -> String {
        assert!(!ptr.is_null(), "expected non-null C string, last_error={}", last_err());
        let s = CStr::from_ptr(ptr).to_str().unwrap().to_owned();
        chuni_string_free(ptr);
        s
    }

    unsafe fn last_err() -> String {
        let ptr = chuni_last_error();
        assert!(!ptr.is_null());
        CStr::from_ptr(ptr).to_str().unwrap().to_owned()
    }

    #[test]
    fn ffi_null_frees_and_last_error_are_safe() {
        unsafe {
            chuni_string_free(ptr::null_mut());
            chuni_buffer_free(ptr::null_mut(), 0);
            chuni_buffer_free(ptr::null_mut(), 128);
            clear_last_error();
            assert_eq!(last_err(), "");
            set_last_error("hello\0world");
            assert!(last_err().contains("hello"));

            // Per vfs_ffi_arch.md: free/last_error/unmount/destroy MUST NOT clear TLS LAST_ERROR
            let tmp_str = string_to_raw("keep-err");
            let (tmp_buf, tmp_len) = bytes_to_raw(vec![1, 2, 3, 4]);
            set_last_error("preserved-error-msg");
            chuni_string_free(tmp_str);
            chuni_buffer_free(tmp_buf, tmp_len);
            chuni_vfs_unmount(-1);
            chuni_session_destroy(-1);
            assert_eq!(last_err(), "preserved-error-msg");
            assert_eq!(last_err(), "preserved-error-msg");
        }
    }

    #[test]
    fn ffi_buffer_box_roundtrip_zero_leak() {
        unsafe {
            let (p_empty, len_empty) = bytes_to_raw(Vec::new());
            assert_eq!(len_empty, 0);
            chuni_buffer_free(p_empty, len_empty);

            let data = vec![10u8, 20, 30, 40, 255];
            let (ptr, len) = bytes_to_raw(data.clone());
            assert!(!ptr.is_null());
            assert_eq!(len, 5);
            let slice = std::slice::from_raw_parts(ptr, len);
            assert_eq!(slice, data.as_slice());
            chuni_buffer_free(ptr, len);
        }
    }

    #[test]
    fn ffi_vfs_and_session_handle_lifecycle() {
        let tmp_dir = std::env::temp_dir().join(format!("chuni_ffi_life_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp_dir);
        std::fs::create_dir_all(&tmp_dir).unwrap();
        let cfg = VfsMountConfig {
            base_data_dir: Some(tmp_dir.to_string_lossy().into_owned()),
            ..VfsMountConfig::default()
        };
        let cfg_cstr = CString::new(serde_json::to_string(&cfg).unwrap()).unwrap();

        unsafe {
            // Empty config with no layers returns <= 0 with diagnostic last_error
            let h_err = chuni_vfs_mount(ptr::null());
            assert!(h_err <= 0);
            assert!(!last_err().is_empty());

            let h1 = chuni_vfs_mount(cfg_cstr.as_ptr());
            let h2 = chuni_vfs_mount(cfg_cstr.as_ptr());
            assert!(h1 > 0, "h1 failed: {}", last_err());
            assert!(h2 > h1);

            let ver_json = take_string(chuni_vfs_version_info(h1));
            let ver: chuni_types::VfsVersionInfo = serde_json::from_str(&ver_json).unwrap();
            assert_eq!(ver.catalog_mode, chuni_types::CatalogMode::FreePracticeAll);

            let cat_json = take_string(chuni_catalog_query(h1, ptr::null()));
            let _songs: Vec<chuni_types::MusicEntry> = serde_json::from_str(&cat_json).unwrap();

            chuni_vfs_unmount(h1);
            chuni_vfs_unmount(h1); // double unmount is safe no-op
            chuni_vfs_unmount(h2);

            let err_ptr = chuni_vfs_version_info(h1);
            assert!(err_ptr.is_null());
            assert!(last_err().contains("invalid VFS handle"));

            // Session lifecycle
            let chart = CompiledChart::default();
            let chart_cstr = CString::new(serde_json::to_string(&chart).unwrap()).unwrap();
            let s1 = chuni_session_create(chart_cstr.as_ptr(), ptr::null());
            assert!(s1 > 0);

            let step_json = take_string(chuni_session_step(s1, 100.0, 0, 0, 0));
            let step: chuni_types::SessionStepOutput = serde_json::from_str(&step_json).unwrap();
            assert!((step.now_ms - 100.0).abs() < 1e-6);

            let res_json = take_string(chuni_session_result(s1));
            let _res: chuni_types::SessionResult = serde_json::from_str(&res_json).unwrap();

            chuni_session_destroy(s1);
            chuni_session_destroy(s1);
            assert!(chuni_session_result(s1).is_null());
            assert!(last_err().contains("invalid session handle"));
        }

        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[test]
    fn ffi_panic_guard_catches_unwind() {
        let p: *mut c_char = guard_ptr(|| panic!("simulated panic"));
        assert!(p.is_null());
        unsafe {
            assert!(last_err().contains("simulated panic"));
        }
        let code = guard_status(|| panic!("status panic"));
        assert_eq!(code, ERR_PANIC);
    }

    #[test]
    fn ffi_thread_local_last_error_isolation() {
        set_last_error("main-thread-err");
        let handle = std::thread::spawn(|| {
            unsafe {
                assert_eq!(last_err(), "");
                set_last_error("worker-thread-err");
                assert_eq!(last_err(), "worker-thread-err");
            }
        });
        handle.join().unwrap();
        unsafe {
            assert_eq!(last_err(), "main-thread-err");
        }
    }

    #[test]
    fn ffi_m1_m2_sample_pack_end_to_end() {
        let sample_a000 = Path::new("E:/ChuniPort/contracts/sample_pack/data/A000");
        if !sample_a000.is_dir() {
            return;
        }
        let cache_tmp = std::env::temp_dir().join(format!(
            "chuni_ffi_e2e_test_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&cache_tmp);
        std::fs::create_dir_all(&cache_tmp).unwrap();

        let cfg = VfsMountConfig {
            base_data_dir: Some(sample_a000.to_string_lossy().into_owned()),
            trans_file: Some("E:/ChuniPort/contracts/sample_pack/bin/chusan_trans.txt".to_string()),
            cache_dir: Some(cache_tmp.to_string_lossy().into_owned()),
            ..VfsMountConfig::default()
        };
        let cfg_cstr = CString::new(serde_json::to_string(&cfg).unwrap()).unwrap();

        unsafe {
            let h = chuni_vfs_mount(cfg_cstr.as_ptr());
            assert!(h > 0, "chuni_vfs_mount failed: {}", last_err());

            // 1. Version info
            let ver_json = take_string(chuni_vfs_version_info(h));
            let ver: chuni_types::VfsVersionInfo = serde_json::from_str(&ver_json).unwrap();
            assert!(ver.music_count >= 5, "expected >=5 songs in sample_pack, got {}", ver.music_count);

            // 2. Catalog query
            let cat_json = take_string(chuni_catalog_query(h, ptr::null()));
            let songs: Vec<chuni_types::MusicEntry> = serde_json::from_str(&cat_json).unwrap();
            assert!(songs.len() >= 5);
            let first = &songs[0];
            let slot = first.charts.iter().find(|c| c.enabled && !c.chart_rel_path.is_empty()).unwrap();

            // 3. Chart load
            let chart_json = take_string(chuni_chart_load(h, first.id, slot.diff_idx, ptr::null()));
            let compiled: CompiledChart = serde_json::from_str(&chart_json).unwrap();
            assert!(!compiled.notes.is_empty());
            assert!(compiled.meta.duration_ms > 0.0);

            // 4. Image decode (.dds -> RGBA8888) + zero-leak free
            let jacket_cstr = CString::new(first.jaket_rel_path.as_str()).unwrap();
            let mut w: u32 = 0;
            let mut h_px: u32 = 0;
            let mut len: usize = 0;
            let img_ptr = chuni_media_decode_image(h, jacket_cstr.as_ptr(), &mut w, &mut h_px, &mut len);
            assert!(!img_ptr.is_null(), "decode image failed: {}", last_err());
            assert_eq!(w, 300);
            assert_eq!(h_px, 300);
            assert_eq!(len, (w as usize) * (h_px as usize) * 4);
            chuni_buffer_free(img_ptr, len);

            // 5. Audio transcode (CueFile -> 48kHz PCM WAV)
            let out_wav = cache_tmp.join("test_out.wav");
            let out_wav_cstr = CString::new(out_wav.to_str().unwrap()).unwrap();
            let audio_rc = chuni_media_transcode_audio_to_path(h, first.cue_id, out_wav_cstr.as_ptr());
            assert_eq!(audio_rc, 0, "transcode audio failed: {}", last_err());
            assert!(out_wav.is_file());
            let wav_hdr = std::fs::read(&out_wav).unwrap();
            assert!(wav_hdr.len() > 44 && &wav_hdr[0..4] == b"RIFF" && &wav_hdr[8..12] == b"WAVE");

            // 5b. Negative cue_id SFX export (cue_id = -(sfx_cue_id + 1), e.g. -1 -> cue 0)
            let sfx_wav = cache_tmp.join("sfx_cue0.wav");
            let sfx_wav_cstr = CString::new(sfx_wav.to_str().unwrap()).unwrap();
            let sfx_rc = chuni_media_transcode_audio_to_path(h, -1, sfx_wav_cstr.as_ptr());
            assert_eq!(sfx_rc, 0, "transcode SFX cue 0 failed: {}", last_err());
            let sfx_bytes = std::fs::read(&sfx_wav).unwrap();
            assert!(sfx_bytes.len() > 44 && &sfx_bytes[0..4] == b"RIFF" && &sfx_bytes[8..12] == b"WAVE");

            // 6. Real-time JudgeSession lifecycle
            let chart_cstr = CString::new(chart_json).unwrap();
            let sess = chuni_session_create(chart_cstr.as_ptr(), ptr::null());
            assert!(sess > 0, "session_create failed: {}", last_err());
            let step_json = take_string(chuni_session_step(sess, 0.0, 0, 0, 0));
            let _step: chuni_types::SessionStepOutput = serde_json::from_str(&step_json).unwrap();
            let res_json = take_string(chuni_session_result(sess));
            let res: chuni_types::SessionResult = serde_json::from_str(&res_json).unwrap();
            assert_eq!(res.music_id, first.id);
            chuni_session_destroy(sess);

            chuni_vfs_unmount(h);

            // 7. Pack import/upgrade via C-ABI
            let dst_pack = cache_tmp.join("dst_pack");
            let prog_json = cache_tmp.join("progress.json");
            let src_cstr = CString::new("E:/ChuniPort/contracts/sample_pack").unwrap();
            let dst_cstr = CString::new(dst_pack.to_str().unwrap()).unwrap();
            let prog_cstr = CString::new(prog_json.to_str().unwrap()).unwrap();
            let rep_json = take_string(chuni_pack_import_or_upgrade(
                src_cstr.as_ptr(),
                dst_cstr.as_ptr(),
                prog_cstr.as_ptr(),
            ));
            let rep: chuni_types::PackUpgradeReport = serde_json::from_str(&rep_json).unwrap();
            assert!(rep.added_files > 0);
            assert!(rep.music_count >= 5);
            assert!(prog_json.is_file());
        }

        let _ = std::fs::remove_dir_all(&cache_tmp);
    }

    #[test]
    fn ffi_real_sfx_and_dds_skins_portraits_stages() {
        let a000 = Path::new("E:/Game/mate/data/A000");
        let sound_dir = Path::new("E:/Game/mate/data/sound");
        if !a000.is_dir() || !sound_dir.is_dir() {
            return;
        }
        let cache_tmp = std::env::temp_dir().join(format!(
            "chuni_ffi_real_sfx_dds_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&cache_tmp);
        std::fs::create_dir_all(&cache_tmp).unwrap();

        let cfg = VfsMountConfig {
            base_data_dir: Some(a000.to_string_lossy().into_owned()),
            cache_dir: Some(cache_tmp.to_string_lossy().into_owned()),
            ..VfsMountConfig::default()
        };
        let cfg_cstr = CString::new(serde_json::to_string(&cfg).unwrap()).unwrap();

        // Discover one real ddsImage and one real stage .dds relative path
        let find_first_dds = |subdir: &str| -> String {
            let root = a000.join(subdir);
            for entry in std::fs::read_dir(&root).unwrap().flatten() {
                let p = entry.path();
                if p.is_dir() {
                    if let Ok(inner) = std::fs::read_dir(&p) {
                        for f in inner.flatten() {
                            let fp = f.path();
                            if fp.extension().and_then(|e| e.to_str()).map(|e| e.eq_ignore_ascii_case("dds")).unwrap_or(false) {
                                let rel = fp.strip_prefix(a000).unwrap().to_string_lossy().replace('\\', "/");
                                return rel;
                            }
                        }
                    }
                } else if p.extension().and_then(|e| e.to_str()).map(|e| e.eq_ignore_ascii_case("dds")).unwrap_or(false) {
                    return p.strip_prefix(a000).unwrap().to_string_lossy().replace('\\', "/");
                }
            }
            panic!("no .dds found under {}", root.display());
        };

        let portrait_rel = find_first_dds("ddsImage");
        let stage_rel = find_first_dds("stage");
        let note_skin_rel = "dds/chu_notes_holdjoint_v10.dds";

        // Pick a real canonical tap SFX cue from chu.h
        let cue_map = chuni_media_audio::SfxCueMap::from_sound_dir(sound_dir).unwrap();
        let tap_cue_id = cue_map
            .canonical_cue_id(chuni_media_audio::SfxFallbackKind::Tap)
            .unwrap_or(0);
        let neg_cue_id = -(tap_cue_id + 1);

        unsafe {
            let h = chuni_vfs_mount(cfg_cstr.as_ptr());
            assert!(h > 0, "mount real A000 failed: {}", last_err());

            // 1. Export real SFX WAV from E:/Game/mate/data/sound via frozen FFI (cue_id < 0)
            let sfx_out = cache_tmp.join("real_sfx_tap.wav");
            let sfx_out_cstr = CString::new(sfx_out.to_str().unwrap()).unwrap();
            let rc = chuni_media_transcode_audio_to_path(h, neg_cue_id, sfx_out_cstr.as_ptr());
            assert_eq!(rc, 0, "real SFX export failed: {}", last_err());
            let summary = chuni_media_audio::validate_wav_file(&sfx_out)
                .expect("exported real SFX WAV must be valid PCM WAV");
            assert_eq!(summary.sample_rate, 48_000);
            assert_eq!(summary.channels, 2);
            assert_eq!(summary.bits_per_sample, 16);

            // 2. Decode note skin, ddsImage portrait, and stage background via chuni_media_decode_image
            for rel in [note_skin_rel, portrait_rel.as_str(), stage_rel.as_str()] {
                let rel_cstr = CString::new(rel).unwrap();
                let mut w: u32 = 0;
                let mut h_px: u32 = 0;
                let mut len: usize = 0;
                let ptr = chuni_media_decode_image(h, rel_cstr.as_ptr(), &mut w, &mut h_px, &mut len);
                assert!(!ptr.is_null(), "decode `{rel}` failed: {}", last_err());
                assert!(w > 0 && h_px > 0, "zero dims for `{rel}`");
                assert_eq!(len, (w as usize) * (h_px as usize) * 4);
                let slice = std::slice::from_raw_parts(ptr, len);
                assert!(slice.iter().any(|&b| b != 0), "all-zero RGBA for `{rel}`");
                chuni_buffer_free(ptr, len);
            }

            chuni_vfs_unmount(h);
        }

        let _ = std::fs::remove_dir_all(&cache_tmp);
    }

    #[test]
    fn ffi_catalog_query_all_asset_kinds_real_corpus() {
        let a000 = Path::new("E:/Game/mate/data/A000");
        if !a000.is_dir() {
            return;
        }
        let cache_tmp = std::env::temp_dir().join(format!(
            "chuni_ffi_all_kinds_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&cache_tmp);
        std::fs::create_dir_all(&cache_tmp).unwrap();

        let cfg = VfsMountConfig {
            base_data_dir: Some(a000.to_string_lossy().into_owned()),
            cache_dir: Some(cache_tmp.to_string_lossy().into_owned()),
            ..VfsMountConfig::default()
        };
        let cfg_cstr = CString::new(serde_json::to_string(&cfg).unwrap()).unwrap();

        unsafe {
            let h = chuni_vfs_mount(cfg_cstr.as_ptr());
            assert!(h > 0, "mount real A000 failed: {}", last_err());

            // 1. Default NULL filter vs explicit asset_kind="songs" must be 100% identical
            let songs_default_json = take_string(chuni_catalog_query(h, ptr::null()));
            let songs_explicit_filter = CString::new(r#"{"asset_kind":"songs"}"#).unwrap();
            let songs_explicit_json =
                take_string(chuni_catalog_query(h, songs_explicit_filter.as_ptr()));
            assert_eq!(songs_default_json, songs_explicit_json);
            let songs: Vec<chuni_types::MusicEntry> =
                serde_json::from_str(&songs_default_json).unwrap();
            assert!(songs.len() >= 1600, "expected >=1600 songs, got {}", songs.len());

            // 2. characters / dds_images
            let chara_filter = CString::new(r#"{"asset_kind":"characters"}"#).unwrap();
            let chara_json = take_string(chuni_catalog_query(h, chara_filter.as_ptr()));
            let dds_filter = CString::new(r#"{"asset_kind":"dds_images"}"#).unwrap();
            let dds_json = take_string(chuni_catalog_query(h, dds_filter.as_ptr()));
            assert_eq!(chara_json, dds_json);
            let dds_images: Vec<chuni_types::DdsImageAssetEntry> =
                serde_json::from_str(&dds_json).unwrap();
            assert!(dds_images.len() >= 3000, "expected >=3000 dds_images, got {}", dds_images.len());

            // 2b. chara_roster
            let roster_filter = CString::new(r#"{"asset_kind":"chara_roster"}"#).unwrap();
            let roster_json = take_string(chuni_catalog_query(h, roster_filter.as_ptr()));
            let roster: Vec<chuni_types::CharacterAssetEntry> =
                serde_json::from_str(&roster_json).unwrap();
            assert!(roster.len() >= 2000, "expected >=2000 chara_roster, got {}", roster.len());

            // 3. nameplates
            let np_filter = CString::new(r#"{"asset_kind":"nameplates"}"#).unwrap();
            let np_json = take_string(chuni_catalog_query(h, np_filter.as_ptr()));
            let nameplates: Vec<chuni_types::NamePlateAssetEntry> =
                serde_json::from_str(&np_json).unwrap();
            assert!(nameplates.len() >= 800, "expected >=800 nameplates, got {}", nameplates.len());

            // 4. frames
            let fr_filter = CString::new(r#"{"asset_kind":"frames"}"#).unwrap();
            let fr_json = take_string(chuni_catalog_query(h, fr_filter.as_ptr()));
            let frames: Vec<chuni_types::FrameAssetEntry> =
                serde_json::from_str(&fr_json).unwrap();
            assert!(frames.len() >= 7, "expected >=7 frames, got {}", frames.len());

            // 5. trophies (full + rarity filter)
            let tr_filter = CString::new(r#"{"asset_kind":"trophies"}"#).unwrap();
            let tr_json = take_string(chuni_catalog_query(h, tr_filter.as_ptr()));
            let trophies: Vec<chuni_types::TrophyAssetEntry> =
                serde_json::from_str(&tr_json).unwrap();
            assert!(trophies.len() >= 7000, "expected >=7000 trophies, got {}", trophies.len());
            let tr_rainbow_filter =
                CString::new(r#"{"asset_kind":"trophies","rarity":"7"}"#).unwrap();
            let tr_rainbow_json =
                take_string(chuni_catalog_query(h, tr_rainbow_filter.as_ptr()));
            let rainbow: Vec<chuni_types::TrophyAssetEntry> =
                serde_json::from_str(&tr_rainbow_json).unwrap();
            assert!(rainbow.len() >= 40, "expected >=40 rainbow trophies, got {}", rainbow.len());

            // 6. avatars (full + category filter)
            let av_filter = CString::new(r#"{"asset_kind":"avatars"}"#).unwrap();
            let av_json = take_string(chuni_catalog_query(h, av_filter.as_ptr()));
            let avatars: Vec<chuni_types::AvatarAccessoryAssetEntry> =
                serde_json::from_str(&av_json).unwrap();
            assert!(avatars.len() >= 800, "expected >=800 avatars, got {}", avatars.len());
            let av_wear_filter =
                CString::new(r#"{"asset_kind":"avatars","category":"wear"}"#).unwrap();
            let av_wear_json = take_string(chuni_catalog_query(h, av_wear_filter.as_ptr()));
            let wear: Vec<chuni_types::AvatarAccessoryAssetEntry> =
                serde_json::from_str(&av_wear_json).unwrap();
            assert!(wear.len() >= 200, "expected >=200 wear avatars, got {}", wear.len());

            // 7. stages
            let st_filter = CString::new(r#"{"asset_kind":"stages"}"#).unwrap();
            let st_json = take_string(chuni_catalog_query(h, st_filter.as_ptr()));
            let stages: Vec<chuni_types::StageAssetEntry> =
                serde_json::from_str(&st_json).unwrap();
            assert!(stages.len() >= 100, "expected >=100 stages, got {}", stages.len());

            // 8. ui_scenes
            let ui_filter = CString::new(r#"{"asset_kind":"ui_scenes"}"#).unwrap();
            let ui_json = take_string(chuni_catalog_query(h, ui_filter.as_ptr()));
            let ui_scenes: Vec<chuni_types::UiSceneAssetEntry> =
                serde_json::from_str(&ui_json).unwrap();
            assert!(ui_scenes.len() >= 90, "expected >=90 ui_scenes, got {}", ui_scenes.len());

            // Unknown asset_kind returns NULL cleanly with diagnostic error
            let bad_filter = CString::new(r#"{"asset_kind":"nonexistent_kind"}"#).unwrap();
            assert!(chuni_catalog_query(h, bad_filter.as_ptr()).is_null());
            assert!(last_err().contains("unknown asset_kind"));

            // Also decode real cosmetic DDS paths returned by the catalog query
            let sample_paths = [
                nameplates
                    .iter()
                    .find(|n| !n.image_rel_path.is_empty())
                    .unwrap()
                    .image_rel_path
                    .as_str(),
                frames
                    .iter()
                    .find(|f| !f.image_rel_path.is_empty())
                    .unwrap()
                    .image_rel_path
                    .as_str(),
                avatars
                    .iter()
                    .find(|a| !a.icon_rel_path.is_empty())
                    .unwrap()
                    .icon_rel_path
                    .as_str(),
                "surfboard/texture/CHU_UI_Time_00_v10.dds",
            ];
            for rel in sample_paths {
                let rel_cstr = CString::new(rel).unwrap();
                let mut w: u32 = 0;
                let mut h_px: u32 = 0;
                let mut len: usize = 0;
                let ptr =
                    chuni_media_decode_image(h, rel_cstr.as_ptr(), &mut w, &mut h_px, &mut len);
                assert!(!ptr.is_null(), "decode `{rel}` failed: {}", last_err());
                assert!(w > 0 && h_px > 0);
                assert_eq!(len, (w as usize) * (h_px as usize) * 4);
                chuni_buffer_free(ptr, len);
            }

            chuni_vfs_unmount(h);
        }

        let _ = std::fs::remove_dir_all(&cache_tmp);
    }

    #[test]
    fn ffi_surfride_virtual_sprite_decode_real_corpus() {
        let a000 = Path::new("E:/Game/mate/data/A000");
        let surfboard = Path::new("E:/Game/mate/data/surfboard");
        if !a000.is_dir() || !surfboard.is_dir() {
            return;
        }
        let cache_tmp = std::env::temp_dir().join(format!(
            "chuni_ffi_surfride_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&cache_tmp);
        std::fs::create_dir_all(&cache_tmp).unwrap();

        let cfg = VfsMountConfig {
            base_data_dir: Some(a000.to_string_lossy().into_owned()),
            cache_dir: Some(cache_tmp.to_string_lossy().into_owned()),
            ..VfsMountConfig::default()
        };
        let cfg_cstr = CString::new(serde_json::to_string(&cfg).unwrap()).unwrap();

        unsafe {
            let h = chuni_vfs_mount(cfg_cstr.as_ptr());
            assert!(h > 0, "mount real A000 failed: {}", last_err());

            let sprite_cases: [(&str, Option<(u32, u32)>); 7] = [
                ("sprite://srd/CHU_UI_Advertise_00_v250/C_CHUNITHM", Some((489, 88))),
                ("sprite://srd/CHU_UI_Advertise_00_v250/48", Some((489, 88))),
                ("sprite://srd/CHU_UI_Select_musicbox_00/0", None),
                ("sprite://srd/CHU_UI_Result_Rank_00/25", None),
                ("sprite://srd/CHU_UI_Result_score_NUM_01_v250/0", Some((78, 106))),
                ("sprite://srd/CHU_UI_Time_00_v10/C_infinity", Some((152, 84))),
                (
                    "sprite://srd/CHU_UI_Common_BK_00_x_verse_x/full#crop=0,0,256,128",
                    Some((256, 128)),
                ),
            ];

            for (uri, expected_dims) in sprite_cases {
                let uri_cstr = CString::new(uri).unwrap();
                let mut w: u32 = 0;
                let mut h_px: u32 = 0;
                let mut len: usize = 0;
                let ptr =
                    chuni_media_decode_image(h, uri_cstr.as_ptr(), &mut w, &mut h_px, &mut len);
                assert!(!ptr.is_null(), "decode `{uri}` failed: {}", last_err());
                assert!(w > 0 && h_px > 0, "zero dims for `{uri}`");
                if let Some((ew, eh)) = expected_dims {
                    assert_eq!((w, h_px), (ew, eh), "dims mismatch for `{uri}`");
                }
                assert_eq!(len, (w as usize) * (h_px as usize) * 4);
                let rgba = std::slice::from_raw_parts(ptr, len);
                assert!(rgba.iter().any(|&b| b != 0), "all-zero RGBA for `{uri}`");
                chuni_buffer_free(ptr, len);
            }

            // Unsupported virtual sprite scheme returns clean diagnostic error without panicking
            let bad_uri = CString::new("sprite://unknown/foo").unwrap();
            let mut w: u32 = 99;
            let mut h_px: u32 = 99;
            let mut len: usize = 99;
            let ptr =
                chuni_media_decode_image(h, bad_uri.as_ptr(), &mut w, &mut h_px, &mut len);
            assert!(ptr.is_null());
            assert_eq!((w, h_px, len), (0, 0, 0));
            assert!(
                last_err().contains("unsupported virtual sprite URI scheme"),
                "unexpected error for unknown scheme: {}",
                last_err()
            );

            chuni_vfs_unmount(h);
        }

        let _ = std::fs::remove_dir_all(&cache_tmp);
    }

    #[test]
    fn ffi_arcade_gfx_all_schemes_desktop_and_mobile_chupack() {
        use std::io::Write;
        use zip::write::SimpleFileOptions;
        use zip::CompressionMethod;

        let a000 = Path::new("E:/Game/mate/data/A000");
        let svo_dir = Path::new("E:/Game/mate/data/svo");
        let acroarts_dir = Path::new("E:/Game/mate/data/acroarts");
        let uvc_dir = Path::new("E:/Game/mate/data/uvc");
        if !a000.is_dir() || !svo_dir.is_dir() || !acroarts_dir.is_dir() || !uvc_dir.is_dir() {
            return;
        }

        let work_dir = std::env::temp_dir().join(format!(
            "chuni_ffi_arcade_gfx_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&work_dir);
        std::fs::create_dir_all(&work_dir).unwrap();

        let arcade_uris = [
            "sprite://arcade/note/tap",
            "sprite://arcade/note/extap",
            "sprite://arcade/note/flick",
            "sprite://arcade/note/air_up",
            "sprite://arcade/note/air_down_left",
            "sprite://arcade/note/damage",
            "sprite://arcade/track/goalline",
            "sprite://arcade/judge/justice_critical",
            "sprite://arcade/judge/fast",
            "sprite://arcade/judge/late",
            "sprite://arcade/digit/combo/7",
            "sprite://arcade/digit/score/0",
            "sprite://arcade/vfx/tap_keybeam",
        ];

        let direct_container_uris = [
            "sprite://svo/ntt_tap_04/0",
            "sprite://svo/ntt_airup_04/mesh",
            "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,60,247,75",
            "sprite://afb/chu_count_combo/chu_count_number_combo_v110",
            "sprite://uvc/chu_mark_number_v10/7",
            "sprite://uvc/ntt_dmg/4:0",
        ];

        let decode_via_ffi = |h: i64, uri: &str| -> (u32, u32, Vec<u8>) {
            unsafe {
                let uri_cstr = CString::new(uri).unwrap();
                let mut w: u32 = 0;
                let mut h_px: u32 = 0;
                let mut len: usize = 0;
                let ptr =
                    chuni_media_decode_image(h, uri_cstr.as_ptr(), &mut w, &mut h_px, &mut len);
                assert!(!ptr.is_null(), "decode `{uri}` failed: {}", last_err());
                assert!(w > 0 && h_px > 0, "zero dims for `{uri}`");
                assert_eq!(len, (w as usize) * (h_px as usize) * 4, "len mismatch for `{uri}`");
                let bytes = std::slice::from_raw_parts(ptr, len).to_vec();
                chuni_buffer_free(ptr, len);
                assert!(bytes.iter().any(|&b| b != 0), "all-zero RGBA for `{uri}`");
                (w, h_px, bytes)
            }
        };

        // 1. Desktop live container extraction (svo/, acroarts/, uvc/, dds/ via A000 sibling mount)
        let desktop_cache = work_dir.join("desktop_cache");
        let desktop_cfg = VfsMountConfig {
            base_data_dir: Some(a000.to_string_lossy().into_owned()),
            cache_dir: Some(desktop_cache.to_string_lossy().into_owned()),
            ..VfsMountConfig::default()
        };
        let desktop_cfg_cstr = CString::new(serde_json::to_string(&desktop_cfg).unwrap()).unwrap();
        let mut desktop_results: std::collections::HashMap<String, (u32, u32, Vec<u8>)> =
            std::collections::HashMap::new();

        unsafe {
            let h = chuni_vfs_mount(desktop_cfg_cstr.as_ptr());
            assert!(h > 0, "mount desktop A000 failed: {}", last_err());

            for uri in arcade_uris {
                let first = decode_via_ffi(h, uri);
                // Repeat call hits ImageCache and must be byte-for-byte identical
                let cached = decode_via_ffi(h, uri);
                assert_eq!(first, cached, "ImageCache mismatch on `{uri}`");
                desktop_results.insert(uri.to_string(), first);
            }

            // Direct sprite://svo/, sprite://afb/, sprite://uvc/ container virtual paths
            for uri in direct_container_uris {
                let (w, h_px, _bytes) = decode_via_ffi(h, uri);
                assert!(w > 0 && h_px > 0);
            }

            chuni_vfs_unmount(h);
        }

        // 2. Mobile `.chupack` ZIP fast path (`extracted_ui_kit/` PNGs + `arcade_gfx_manifest.json`,
        //    ZERO raw `.svo`/`.afb`/`.uvc` files in the archive!)
        let dist_kit_dir = Path::new("E:/ChuniPort/dist/extracted_ui_kit");
        let dist_manifest = dist_kit_dir.join("arcade_gfx_manifest.json");
        if dist_manifest.is_file() {
            let manifest_bytes = std::fs::read(&dist_manifest).unwrap();
            let manifest: chuni_arcade_gfx::ArcadeGfxManifest =
                serde_json::from_slice(&manifest_bytes).unwrap();

            let pack_zip = work_dir.join("arcade_mobile_kit.chupack");
            {
                let file = std::fs::File::create(&pack_zip).unwrap();
                let mut zip_w = zip::ZipWriter::new(file);
                let stored =
                    SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
                let deflated =
                    SimpleFileOptions::default().compression_method(CompressionMethod::Deflated);

                zip_w.start_file("data.conf", deflated).unwrap();
                zip_w
                    .write_all(b"[Version]\nVerMajor = 2\nVerMinor = 50\nVerRelease = 0\n")
                    .unwrap();
                zip_w
                    .start_file("extracted_ui_kit/arcade_gfx_manifest.json", deflated)
                    .unwrap();
                zip_w.write_all(&manifest_bytes).unwrap();

                let wanted_keys: std::collections::HashSet<&str> = arcade_uris
                    .iter()
                    .filter_map(|u| u.strip_prefix("sprite://arcade/"))
                    .collect();

                for entry in &manifest.sprites {
                    if wanted_keys.contains(entry.semantic_key.as_str()) {
                        let disk_png = dist_kit_dir.join(&entry.png_rel_path);
                        let zip_rel = format!("extracted_ui_kit/{}", entry.png_rel_path);
                        zip_w.start_file(&zip_rel, stored).unwrap();
                        zip_w.write_all(&std::fs::read(&disk_png).unwrap()).unwrap();
                    }
                }
                zip_w.finish().unwrap();
            }

            let mobile_cache = work_dir.join("mobile_cache");
            let mobile_cfg = VfsMountConfig {
                pack_paths: vec![pack_zip.to_string_lossy().into_owned()],
                cache_dir: Some(mobile_cache.to_string_lossy().into_owned()),
                ..VfsMountConfig::default()
            };
            let mobile_cfg_cstr =
                CString::new(serde_json::to_string(&mobile_cfg).unwrap()).unwrap();

            unsafe {
                let h = chuni_vfs_mount(mobile_cfg_cstr.as_ptr());
                assert!(h > 0, "mount mobile arcade .chupack failed: {}", last_err());

                for uri in arcade_uris {
                    let mobile_res = decode_via_ffi(h, uri);
                    let desktop_res = desktop_results.get(uri).unwrap();
                    assert_eq!(
                        &mobile_res, desktop_res,
                        "mobile .chupack fast-path vs desktop live container parity mismatch for `{uri}`"
                    );
                }

                chuni_vfs_unmount(h);
            }
        }

        let _ = std::fs::remove_dir_all(&work_dir);
    }

    #[test]
    fn ffi_mobile_chupack_zip_ogg_native_symphonia_only() {
        use std::io::Write;
        use zip::write::SimpleFileOptions;
        use zip::CompressionMethod;

        let work_dir = std::env::temp_dir().join(format!(
            "chuni_ffi_mobile_zip_ogg_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&work_dir);
        std::fs::create_dir_all(&work_dir).unwrap();

        // Obtain genuine verified OGG bytes (prefer pre-exported authentic kit, else synthesize via ffmpeg)
        let authentic_bgm_ogg =
            Path::new("E:/ChuniPort/dist/extracted_audio_kit/ogg/bgm_select_loop.ogg");
        let authentic_tap_ogg = Path::new("E:/ChuniPort/dist/extracted_audio_kit/ogg/se_tap.ogg");
        let (song_ogg_bytes, tap_ogg_bytes) =
            if authentic_bgm_ogg.is_file() && authentic_tap_ogg.is_file() {
                (
                    std::fs::read(authentic_bgm_ogg).unwrap(),
                    std::fs::read(authentic_tap_ogg).unwrap(),
                )
            } else {
                // Fallback: generate a real 3-second 48kHz stereo OGG using hound + ffmpeg
                let tmp_wav = work_dir.join("gen_tone.wav");
                let tmp_ogg = work_dir.join("gen_tone.ogg");
                let spec = hound::WavSpec {
                    channels: 2,
                    sample_rate: 48_000,
                    bits_per_sample: 16,
                    sample_format: hound::SampleFormat::Int,
                };
                let mut writer = hound::WavWriter::create(&tmp_wav, spec).unwrap();
                for i in 0..(48_000 * 3) {
                    let t = i as f64 / 48_000.0;
                    let s = ((std::f64::consts::TAU * 440.0 * t).sin() * 0.6 * 32767.0) as i16;
                    writer.write_sample(s).unwrap();
                    writer.write_sample(s).unwrap();
                }
                writer.finalize().unwrap();
                let enc_pipe = chuni_media_audio::AudioPipeline::default();
                enc_pipe.transcode_wav_to_ogg(&tmp_wav, &tmp_ogg, 192).unwrap();
                let bytes = std::fs::read(&tmp_ogg).unwrap();
                (bytes.clone(), bytes)
            };

        let sample_png = chuni_media_img::DecodedRgba {
            width: 4,
            height: 4,
            rgba: vec![255, 64, 128, 255].repeat(16),
        }
        .to_png_bytes()
        .unwrap();

        let pack_zip = work_dir.join("mobile_test.chupack");
        let dist_manifest = Path::new("E:/ChuniPort/dist/ui_atlas_manifest.json");
        let time_dds = Path::new("E:/Game/mate/data/surfboard/texture/CHU_UI_Time_00_v10.dds");
        let has_srd_manifest_fixture = dist_manifest.is_file() && time_dds.is_file();

        {
            let file = std::fs::File::create(&pack_zip).unwrap();
            let mut zip_w = zip::ZipWriter::new(file);
            let stored = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
            let deflated =
                SimpleFileOptions::default().compression_method(CompressionMethod::Deflated);

            zip_w.start_file("data.conf", deflated).unwrap();
            zip_w
                .write_all(b"[Version]\nVerMajor = 2\nVerMinor = 50\nVerRelease = 0\n")
                .unwrap();

            let music_xml = r#"<?xml version="1.0" encoding="utf-8"?>
<MusicData>
  <dataName>music0001</dataName>
  <name><id>1</id><str>Mobile Zip OGG Test</str></name>
  <cueFileName><id>1</id><str>music0001</str></cueFileName>
  <jaketFile><path>extracted_ui_kit/ui/test_badge.png</path></jaketFile>
</MusicData>"#;
            zip_w.start_file("music/music0001/Music.xml", deflated).unwrap();
            zip_w.write_all(music_xml.as_bytes()).unwrap();

            // CueFile.xml references .acb/.awb, which are INTENTIONALLY ABSENT (--skip-raw-awb)!
            // Only `music0001.ogg` is stored inside the ZIP archive!
            let cue_xml = r#"<?xml version="1.0" encoding="utf-8"?>
<CueFileData>
  <dataName>cueFile000001</dataName>
  <name><id>1</id><str>music0001</str></name>
  <acbFile><path>music0001.acb</path></acbFile>
  <awbFile><path>music0001.awb</path></awbFile>
</CueFileData>"#;
            zip_w
                .start_file("cueFile/cueFile000001/CueFile.xml", deflated)
                .unwrap();
            zip_w.write_all(cue_xml.as_bytes()).unwrap();

            zip_w
                .start_file("cueFile/cueFile000001/music0001.ogg", stored)
                .unwrap();
            zip_w.write_all(&song_ogg_bytes).unwrap();

            // Authentic extracted_audio_kit/ inside the .chupack ZIP (no data/sound/chu.awb!)
            let audio_kit_manifest = r#"{
  "schema_version": 2,
  "slots": [
    {
      "slot": "bgm_title",
      "cue_id": 1057,
      "neg_cue_id": -1058,
      "stream_name": "bgm_entry_11_mate",
      "ogg_rel_path": "ogg/bgm_title.ogg"
    },
    {
      "slot": "se_tap",
      "cue_id": 224,
      "neg_cue_id": -225,
      "stream_name": "se_touch_tap_jcritical1",
      "ogg_rel_path": "ogg/se_tap.ogg"
    }
  ]
}"#;
            zip_w
                .start_file("extracted_audio_kit/audio_kit_manifest.json", deflated)
                .unwrap();
            zip_w.write_all(audio_kit_manifest.as_bytes()).unwrap();

            zip_w
                .start_file("extracted_audio_kit/ogg/bgm_title.ogg", stored)
                .unwrap();
            zip_w.write_all(&song_ogg_bytes).unwrap();

            zip_w
                .start_file("extracted_audio_kit/ogg/se_tap.ogg", stored)
                .unwrap();
            zip_w.write_all(&tap_ogg_bytes).unwrap();

            zip_w
                .start_file("extracted_ui_kit/ui/test_badge.png", stored)
                .unwrap();
            zip_w.write_all(&sample_png).unwrap();

            if has_srd_manifest_fixture {
                zip_w.start_file("ui_atlas_manifest.json", deflated).unwrap();
                zip_w
                    .write_all(&std::fs::read(dist_manifest).unwrap())
                    .unwrap();
                zip_w
                    .start_file("surfboard/texture/CHU_UI_Time_00_v10.dds", deflated)
                    .unwrap();
                zip_w.write_all(&std::fs::read(time_dds).unwrap()).unwrap();
            }

            zip_w.finish().unwrap();
        }

        // Pure mobile simulation: NO vgmstream-cli, NO ffmpeg, AND NO BPM synth fallback!
        // Only pure-Rust NativeSymphonia can succeed!
        let mobile_audio_cfg = work_dir.join("mobile_audio_decoder.json");
        std::fs::write(
            &mobile_audio_cfg,
            r#"{
  "vgmstream_available": false,
  "ffmpeg_available": false,
  "fallback_synth_bpm_guide": false
}"#,
        )
        .unwrap();

        let cache_dir = work_dir.join("cache");
        let cfg = VfsMountConfig {
            pack_paths: vec![pack_zip.to_string_lossy().into_owned()],
            cache_dir: Some(cache_dir.to_string_lossy().into_owned()),
            audio_decoder_config: Some(mobile_audio_cfg.to_string_lossy().into_owned()),
            ..VfsMountConfig::default()
        };
        let cfg_cstr = CString::new(serde_json::to_string(&cfg).unwrap()).unwrap();

        let assert_genuine_pcm_wav = |path: &Path, label: &str| -> chuni_media_audio::WavSummary {
            let summary = chuni_media_audio::validate_wav_file(path)
                .unwrap_or_else(|| panic!("{label}: output WAV failed validation: {}", path.display()));
            assert_eq!(summary.sample_rate, 48_000, "{label}: sample_rate");
            assert_eq!(summary.channels, 2, "{label}: channels");
            assert_eq!(summary.bits_per_sample, 16, "{label}: bits_per_sample");
            assert!(summary.is_int_pcm, "{label}: expected int PCM");

            let mut reader = hound::WavReader::open(path).unwrap();
            let peak = reader
                .samples::<i16>()
                .filter_map(Result::ok)
                .map(|s| s.unsigned_abs())
                .max()
                .unwrap_or(0);
            assert!(
                peak > 1_000,
                "{label}: expected genuine non-silent PCM waveform, peak={peak}"
            );
            summary
        };

        unsafe {
            let h = chuni_vfs_mount(cfg_cstr.as_ptr());
            assert!(h > 0, "mount mobile .chupack failed: {}", last_err());

            // 1. Song audio from ZIP-backed `.ogg` via pure NativeSymphonia (no CLIs, no synth!)
            let song_wav = work_dir.join("mobile_song_1.wav");
            let song_wav_cstr = CString::new(song_wav.to_str().unwrap()).unwrap();
            let rc = chuni_media_transcode_audio_to_path(h, 1, song_wav_cstr.as_ptr());
            assert_eq!(rc, 0, "mobile ZIP .ogg song decode failed: {}", last_err());
            let song_summary = assert_genuine_pcm_wav(&song_wav, "mobile song .ogg");
            assert!(song_summary.duration_ms >= 2_500.0);

            // 2a. Preview clip via cue_id >= 100_000_000 convention
            let prev_offset_wav = work_dir.join("mobile_song_1_offset_preview.wav");
            let prev_offset_cstr = CString::new(prev_offset_wav.to_str().unwrap()).unwrap();
            let rc_prev1 = chuni_media_transcode_audio_to_path(
                h,
                bridge::PREVIEW_CUE_ID_OFFSET + 1,
                prev_offset_cstr.as_ptr(),
            );
            assert_eq!(rc_prev1, 0, "preview offset decode failed: {}", last_err());
            let prev1_summary = assert_genuine_pcm_wav(&prev_offset_wav, "preview offset");
            assert!(prev1_summary.duration_ms <= 20_500.0);

            // 2b. Preview clip via `.preview.` filename convention
            let prev_name_wav = work_dir.join("mobile_song_1.preview.wav");
            let prev_name_cstr = CString::new(prev_name_wav.to_str().unwrap()).unwrap();
            let rc_prev2 = chuni_media_transcode_audio_to_path(h, 1, prev_name_cstr.as_ptr());
            assert_eq!(rc_prev2, 0, "preview filename decode failed: {}", last_err());
            let prev2_summary = assert_genuine_pcm_wav(&prev_name_wav, "preview filename");
            assert!(prev2_summary.duration_ms <= 20_500.0);

            // 3. Authentic system BGM & Tap SFX from ZIP-backed `extracted_audio_kit/ogg/`
            //    via negative cue_id (pure NativeSymphonia, NO data/sound/chu.awb!)
            let bgm_wav = work_dir.join("mobile_bgm_title.wav");
            let bgm_cstr = CString::new(bgm_wav.to_str().unwrap()).unwrap();
            let rc_bgm = chuni_media_transcode_audio_to_path(h, -1058, bgm_cstr.as_ptr());
            assert_eq!(rc_bgm, 0, "mobile bgm_title decode failed: {}", last_err());
            let bgm_summary = assert_genuine_pcm_wav(&bgm_wav, "mobile bgm_title");
            // Must match real song_ogg duration (not 200ms SFX synth fallback!)
            assert!(
                (bgm_summary.duration_ms - song_summary.duration_ms).abs() < 100.0,
                "expected authentic bgm_title duration ~{}ms, got {}ms",
                song_summary.duration_ms,
                bgm_summary.duration_ms
            );

            let tap_wav = work_dir.join("mobile_se_tap.wav");
            let tap_cstr = CString::new(tap_wav.to_str().unwrap()).unwrap();
            let rc_tap = chuni_media_transcode_audio_to_path(h, -225, tap_cstr.as_ptr());
            assert_eq!(rc_tap, 0, "mobile se_tap decode failed: {}", last_err());
            let _tap_summary = assert_genuine_pcm_wav(&tap_wav, "mobile se_tap");

            // 4. Direct `extracted_ui_kit/...` PNG decode from `.chupack` ZIP
            let png_rel = CString::new("extracted_ui_kit/ui/test_badge.png").unwrap();
            let mut w: u32 = 0;
            let mut h_px: u32 = 0;
            let mut len: usize = 0;
            let ptr = chuni_media_decode_image(h, png_rel.as_ptr(), &mut w, &mut h_px, &mut len);
            assert!(!ptr.is_null(), "decode extracted_ui_kit PNG failed: {}", last_err());
            assert_eq!((w, h_px, len), (4, 4, 64));
            let px = std::slice::from_raw_parts(ptr, len);
            assert_eq!(&px[0..4], &[255, 64, 128, 255]);
            chuni_buffer_free(ptr, len);

            // 5. Instant `ui_atlas_manifest.json`-backed `sprite://srd/...` decode from `.chupack` ZIP (0 .srd files!)
            if has_srd_manifest_fixture {
                let srd_uri = CString::new("sprite://srd/CHU_UI_Time_00_v10/C_infinity").unwrap();
                let mut sw: u32 = 0;
                let mut sh: u32 = 0;
                let mut slen: usize = 0;
                let sptr =
                    chuni_media_decode_image(h, srd_uri.as_ptr(), &mut sw, &mut sh, &mut slen);
                assert!(
                    !sptr.is_null(),
                    "mobile manifest sprite://srd decode failed: {}",
                    last_err()
                );
                assert_eq!((sw, sh), (152, 84));
                assert_eq!(slen, 152 * 84 * 4);
                chuni_buffer_free(sptr, slen);
            }

            chuni_vfs_unmount(h);
        }

        let _ = std::fs::remove_dir_all(&work_dir);
    }

    #[test]
    fn ffi_step_bin_repr_c_abi_layout_is_exact() {
        use std::mem::{align_of, offset_of, size_of};

        // ChuniBinJudgeEvent: 32 bytes, align 8, zero hidden padding
        assert_eq!(size_of::<ChuniBinJudgeEvent>(), 32);
        assert_eq!(align_of::<ChuniBinJudgeEvent>(), 8);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, delta_ms), 0);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, note_id), 8);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, lane), 12);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, width), 16);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, tick_seq), 20);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, note_kind), 24);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, grade), 25);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, score_category), 26);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, sfx_stage), 27);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, event_flags), 28);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, pad0), 29);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, pad1), 30);
        assert_eq!(offset_of!(ChuniBinJudgeEvent, pad2), 31);

        // ChuniStepBinBuffer: 1680 bytes, align 8, zero hidden padding
        assert_eq!(size_of::<ChuniStepBinBuffer>(), 1680);
        assert_eq!(align_of::<ChuniStepBinBuffer>(), 8);
        assert_eq!(offset_of!(ChuniStepBinBuffer, now_ms), 0);
        assert_eq!(offset_of!(ChuniStepBinBuffer, gauge_value), 8);
        assert_eq!(offset_of!(ChuniStepBinBuffer, gauge_ratio), 16);
        assert_eq!(offset_of!(ChuniStepBinBuffer, abi_version), 24);
        assert_eq!(offset_of!(ChuniStepBinBuffer, flags), 28);
        assert_eq!(offset_of!(ChuniStepBinBuffer, overflow_flag), 32);
        assert_eq!(offset_of!(ChuniStepBinBuffer, score), 36);
        assert_eq!(offset_of!(ChuniStepBinBuffer, max_possible_score), 40);
        assert_eq!(offset_of!(ChuniStepBinBuffer, combo), 44);
        assert_eq!(offset_of!(ChuniStepBinBuffer, max_combo), 48);
        assert_eq!(offset_of!(ChuniStepBinBuffer, jc), 52);
        assert_eq!(offset_of!(ChuniStepBinBuffer, jhv), 56);
        assert_eq!(offset_of!(ChuniStepBinBuffer, j), 60);
        assert_eq!(offset_of!(ChuniStepBinBuffer, a), 64);
        assert_eq!(offset_of!(ChuniStepBinBuffer, m), 68);
        assert_eq!(offset_of!(ChuniStepBinBuffer, heaven_combo), 72);
        assert_eq!(offset_of!(ChuniStepBinBuffer, max_heaven_combo), 76);
        assert_eq!(offset_of!(ChuniStepBinBuffer, fast_count), 80);
        assert_eq!(offset_of!(ChuniStepBinBuffer, late_count), 84);
        assert_eq!(offset_of!(ChuniStepBinBuffer, total_notes), 88);
        assert_eq!(offset_of!(ChuniStepBinBuffer, judged_count), 92);
        assert_eq!(offset_of!(ChuniStepBinBuffer, cat0_judge_detail), 96);
        assert_eq!(offset_of!(ChuniStepBinBuffer, event_count), 124);
        assert_eq!(offset_of!(ChuniStepBinBuffer, completed_delta_count), 128);
        assert_eq!(offset_of!(ChuniStepBinBuffer, lit_sustain_count), 132);
        assert_eq!(offset_of!(ChuniStepBinBuffer, active_count), 136);
        assert_eq!(offset_of!(ChuniStepBinBuffer, total_events_emitted), 140);
        assert_eq!(offset_of!(ChuniStepBinBuffer, events), 144);
        assert_eq!(offset_of!(ChuniStepBinBuffer, completed_delta_ids), 1168);
        assert_eq!(offset_of!(ChuniStepBinBuffer, lit_sustain_ids), 1424);
        assert_eq!(offset_of!(ChuniStepBinBuffer, active_ids), 1552);
    }

    #[test]
    fn ffi_step_bin_error_guards_and_stale_buffer_clearing() {
        let chart = CompiledChart::default();
        let chart_cstr = CString::new(serde_json::to_string(&chart).unwrap()).unwrap();
        unsafe {
            let mut buf = ChuniStepBinBuffer::default();
            // Invalid session handle
            let rc_bad_sess = chuni_session_step_bin(-42, 0.0, 0, 0, 0, &mut buf);
            assert!(rc_bad_sess < 0);
            assert!(last_err().contains("invalid session handle"));

            let sess = chuni_session_create(chart_cstr.as_ptr(), ptr::null());
            assert!(sess > 0);

            // Null out_buf
            let rc_null = chuni_session_step_bin(sess, 0.0, 0, 0, 0, ptr::null_mut());
            assert!(rc_null < 0);
            assert!(last_err().contains("out_buf"));

            // No pending overflow JSON
            let ov_ptr = chuni_session_take_overflow_json(sess);
            assert!(ov_ptr.is_null());
            assert!(last_err().contains("no pending overflow"));

            // Dirty buffer must be cleared completely on step
            buf.completed_delta_ids[0] = 0xDEADBEEF;
            buf.lit_sustain_ids[0] = 0xCAFEBABE;
            buf.active_ids[0] = 0x12345678;
            buf.overflow_flag = 99;
            let rc_ok = chuni_session_step_bin(sess, 50.0, 0, 0, 0, &mut buf);
            assert_eq!(rc_ok, 0);
            assert_eq!(buf.abi_version, CHUNI_BIN_ABI_VERSION);
            assert_eq!(buf.now_ms.to_bits(), 50.0f64.to_bits());
            assert_eq!(buf.overflow_flag, 0);
            assert_eq!(buf.completed_delta_ids[0], 0);
            assert_eq!(buf.lit_sustain_ids[0], 0);
            assert_eq!(buf.active_ids[0], 0);

            chuni_session_destroy(sess);
        }
    }

    #[test]
    fn ffi_step_bin_bit_exact_equivalence_all_note_types() {
        use chuni_session::lane_mask32;
        use chuni_types::{ChartMeta, NoteEvent, NoteKind, PathControlPoint, ProgJudgeTick};

        let mut notes = Vec::new();
        // 1. Tap JHV (hit at 100ms)
        notes.push(NoteEvent {
            id: 1,
            kind: NoteKind::Tap,
            time_ms: 100.0,
            end_time_ms: 100.0,
            lane: 0,
            width: 4,
            ..NoteEvent::default()
        });
        // 2. Tap outer-JCR FAST (hit at 200ms - 25ms = 175ms)
        notes.push(NoteEvent {
            id: 2,
            kind: NoteKind::Tap,
            time_ms: 200.0,
            end_time_ms: 200.0,
            lane: 4,
            width: 4,
            ..NoteEvent::default()
        });
        // 3. Tap Justice LATE (hit at 300ms + 45ms = 345ms)
        notes.push(NoteEvent {
            id: 3,
            kind: NoteKind::Tap,
            time_ms: 300.0,
            end_time_ms: 300.0,
            lane: 8,
            width: 4,
            ..NoteEvent::default()
        });
        // 4. Tap Attack FAST (hit at 450ms - 75ms = 375ms)
        notes.push(NoteEvent {
            id: 4,
            kind: NoteKind::Tap,
            time_ms: 450.0,
            end_time_ms: 450.0,
            lane: 12,
            width: 4,
            ..NoteEvent::default()
        });
        // 5. ExTap (hit at 550ms)
        notes.push(NoteEvent {
            id: 5,
            kind: NoteKind::ExTap,
            time_ms: 550.0,
            end_time_ms: 550.0,
            lane: 0,
            width: 4,
            ..NoteEvent::default()
        });
        // 6. Tap left untouched -> timeout MISS after 650 + 100ms
        notes.push(NoteEvent {
            id: 6,
            kind: NoteKind::Tap,
            time_ms: 650.0,
            end_time_ms: 650.0,
            lane: 12,
            width: 4,
            ..NoteEvent::default()
        });
        // 7. Hold (head at 800ms, body ticks at 950ms & 1100ms) -> tests lit_sustain_ids & active_ids
        notes.push(NoteEvent {
            id: 7,
            kind: NoteKind::Hold,
            time_ms: 800.0,
            end_time_ms: 1100.0,
            lane: 0,
            width: 4,
            judge_ticks_ms: vec![950.0, 1100.0],
            prog_judge_ticks: vec![
                ProgJudgeTick {
                    abs_tick: 950,
                    time_ms: 950.0,
                    kind: 0,
                    is_judge: true,
                },
                ProgJudgeTick {
                    abs_tick: 1100,
                    time_ms: 1100.0,
                    kind: 1,
                    is_judge: true,
                },
            ],
            ..NoteEvent::default()
        });
        // 8. Slide moving lane 4 -> lane 8 (head at 1200ms, ticks 1350ms, 1500ms)
        notes.push(NoteEvent {
            id: 8,
            kind: NoteKind::Slide,
            time_ms: 1200.0,
            end_time_ms: 1500.0,
            lane: 4,
            width: 4,
            judge_ticks_ms: vec![1350.0, 1500.0],
            prog_judge_ticks: vec![
                ProgJudgeTick {
                    abs_tick: 1350,
                    time_ms: 1350.0,
                    kind: 2,
                    is_judge: true,
                },
                ProgJudgeTick {
                    abs_tick: 1500,
                    time_ms: 1500.0,
                    kind: 4,
                    is_judge: true,
                },
            ],
            path: vec![
                PathControlPoint {
                    abs_tick: 1200,
                    time_ms: 1200.0,
                    lane: 4.0,
                    width: 4.0,
                    is_curve: false,
                    height: 0.0,
                    hi_speed_group: 0,
                    scroll_speed: 1.0,
                },
                PathControlPoint {
                    abs_tick: 1500,
                    time_ms: 1500.0,
                    lane: 8.0,
                    width: 4.0,
                    is_curve: true,
                    height: 0.0,
                    hi_speed_group: 0,
                    scroll_speed: 1.0,
                },
            ],
            ..NoteEvent::default()
        });
        // 9. Flick at 1700ms (lane 4..8) -> Stage 1 (sfx_stage=1) then Stage 2 (sfx_stage=2)
        notes.push(NoteEvent {
            id: 9,
            kind: NoteKind::Flick,
            time_ms: 1700.0,
            end_time_ms: 1700.0,
            lane: 4,
            width: 4,
            ..NoteEvent::default()
        });
        // 10. Mine untouched at 1900ms (lane 0..4) -> JHV
        notes.push(NoteEvent {
            id: 10,
            kind: NoteKind::Mine,
            time_ms: 1900.0,
            end_time_ms: 1900.0,
            lane: 0,
            width: 4,
            ..NoteEvent::default()
        });
        // 11. AirUp at 2100ms (parent Tap at 2100ms) -> tests air_mask6/air_motion & is_air flag
        notes.push(NoteEvent {
            id: 11,
            kind: NoteKind::Tap,
            time_ms: 2100.0,
            end_time_ms: 2100.0,
            lane: 6,
            width: 4,
            ..NoteEvent::default()
        });
        notes.push(NoteEvent {
            id: 12,
            kind: NoteKind::AirUp,
            time_ms: 2100.0,
            end_time_ms: 2100.0,
            lane: 6,
            width: 4,
            parent_id: Some(11),
            air_parent_kind: Some(NoteKind::Tap),
            ..NoteEvent::default()
        });
        // 13. AirHold (2300ms..2600ms)
        notes.push(NoteEvent {
            id: 13,
            kind: NoteKind::AirHold,
            time_ms: 2300.0,
            end_time_ms: 2600.0,
            lane: 6,
            width: 4,
            judge_ticks_ms: vec![2450.0, 2600.0],
            prog_judge_ticks: vec![
                ProgJudgeTick {
                    abs_tick: 2450,
                    time_ms: 2450.0,
                    kind: 5,
                    is_judge: true,
                },
                ProgJudgeTick {
                    abs_tick: 2600,
                    time_ms: 2600.0,
                    kind: 7,
                    is_judge: true,
                },
            ],
            ..NoteEvent::default()
        });

        let chart = CompiledChart {
            meta: ChartMeta {
                music_id: 777,
                diff_idx: 0, // EASY ±6F
                constant: 13.5,
                duration_ms: 2900.0,
                ..ChartMeta::default()
            },
            notes,
            ..CompiledChart::default()
        };
        let chart_cstr = CString::new(serde_json::to_string(&chart).unwrap()).unwrap();

        let l0 = lane_mask32(0.0, 4.0, 0);
        let l4 = lane_mask32(4.0, 4.0, 0);
        let l6 = lane_mask32(6.0, 4.0, 0);
        let l8 = lane_mask32(8.0, 4.0, 0);
        let l12 = lane_mask32(12.0, 4.0, 0);

        // Multi-step deterministic input stream covering every note type and judgement outcome
        let steps: Vec<(f64, u32, u8, i8)> = vec![
            (0.0, 0, 0, 0),
            (100.0, l0, 0, 0),                     // Tap 1 JHV
            (150.0, 0, 0, 0),                      // release
            (175.0, l4, 0, 0),                     // Tap 2 outer-JCR FAST (-25ms)
            (250.0, 0, 0, 0),                      // release
            (345.0, l8, 0, 0),                     // Tap 3 Justice LATE (+45ms)
            (360.0, 0, 0, 0),                      // release
            (375.0, l12, 0, 0),                    // Tap 4 Attack FAST (-75ms)
            (500.0, 0, 0, 0),                      // release
            (550.0, l0, 0, 0),                     // ExTap 5 JHV
            (600.0, 0, 0, 0),                      // release (Tap 6 untouched -> MISS later)
            (760.0, 0, 0, 0),                      // Tap 6 MISS timeout
            (800.0, l0, 0, 0),                     // Hold 7 head
            (880.0, l0, 0, 0),                     // Hold 7 lit mid-body
            (950.0, l0, 0, 0),                     // Hold 7 tick 1
            (1050.0, l0, 0, 0),                    // Hold 7 lit
            (1100.0, l0, 0, 0),                    // Hold 7 end tick + complete
            (1150.0, 0, 0, 0),                     // release
            (1200.0, l4, 0, 0),                    // Slide 8 head
            (1350.0, l6, 0, 0),                    // Slide 8 mid tick + lit
            (1420.0, l8, 0, 0),                    // Slide 8 moving
            (1500.0, l8, 0, 0),                    // Slide 8 end + complete
            (1600.0, 0, 0, 0),                     // release
            (1700.0, 1u32 << (4 * 2), 0, 0),       // Flick 9 Stage 1 (sfx_stage = 1)
            (1716.0, 1u32 << (6 * 2), 0, 0),       // Flick 9 Stage 2 slash commit (sfx_stage = 2)
            (1800.0, 0, 0, 0),                     // release
            (1950.0, 0, 0, 0),                     // Mine 10 untouched -> JHV
            (2050.0, 0, 0x03, 0),                  // Air hand low
            (2100.0, l6, 0x3C, 1),                 // Tap 11 + AirUp 12 wave up
            (2200.0, 0, 0x18, 0),                  // Air hold height ready
            (2350.0, 0, 0x18, 0),                  // AirHold 13 lit
            (2450.0, 0, 0x18, 0),                  // AirHold 13 tick 1
            (2600.0, 0, 0x18, 0),                  // AirHold 13 end + complete
            (2950.0, 0, 0, 0),                     // Finished
        ];

        unsafe {
            let mut ref_sess =
                chuni_session::JudgeSession::new(chart.clone(), JudgeConfig::default()).unwrap();
            let sess_json = chuni_session_create(chart_cstr.as_ptr(), ptr::null());
            let sess_bin = chuni_session_create(chart_cstr.as_ptr(), ptr::null());
            assert!(sess_json > 0 && sess_bin > 0);

            let mut seen_flick_stage1 = false;
            let mut seen_flick_stage2 = false;
            let mut seen_lit_sustain = false;
            let mut seen_air_event = false;
            let mut seen_miss = false;

            let mut buf = ChuniStepBinBuffer::default();
            for &(now_ms, mask32, air6, air_motion) in &steps {
                let ref_out = ref_sess.step(now_ms, mask32, air6, air_motion);
                let ref_snap = ref_sess.score_snapshot();
                let raw_json = take_string(chuni_session_step(
                    sess_json, now_ms, mask32, air6, air_motion,
                ));
                let json_out: chuni_types::SessionStepOutput =
                    serde_json::from_str(&raw_json).unwrap();
                let res_json_now: chuni_types::SessionResult =
                    serde_json::from_str(&take_string(chuni_session_result(sess_json))).unwrap();

                let rc = chuni_session_step_bin(
                    sess_bin, now_ms, mask32, air6, air_motion, &mut buf,
                );
                assert_eq!(rc, 0, "step_bin failed at t={now_ms}: {}", last_err());
                assert_eq!(buf.abi_version, CHUNI_BIN_ABI_VERSION);
                assert_eq!(buf.overflow_flag, 0, "unexpected overflow at t={now_ms}");
                assert_eq!(buf.flags & CHUNI_STEP_FLAG_OVERFLOW, 0);

                // 0-ULP bit-exact IEEE-754 comparisons against unserialized JudgeSession output
                assert_eq!(buf.now_ms.to_bits(), ref_out.now_ms.to_bits());
                assert_eq!(buf.gauge_value.to_bits(), ref_out.gauge_value.to_bits());
                let expected_ratio = (ref_out.gauge_value / 100.0).clamp(0.0, 1.0);
                assert_eq!(buf.gauge_ratio.to_bits(), expected_ratio.to_bits());
                // Also verify agreement with JSON-deserialized floats (<= 1 ULP for serde_json default parser)
                assert_eq!(buf.now_ms.to_bits(), json_out.now_ms.to_bits());
                assert!(buf.gauge_value.to_bits().abs_diff(json_out.gauge_value.to_bits()) <= 1);

                // Exact integer & flag comparisons against both JSON step and authoritative SessionResult
                assert_eq!(buf.score, json_out.score);
                assert_eq!(buf.score, ref_snap.score);
                assert_eq!(buf.max_possible_score, ref_snap.max_possible_score);
                assert_eq!(buf.combo, json_out.combo);
                assert_eq!(buf.max_combo, json_out.max_combo);
                assert_eq!(buf.heaven_combo, json_out.heaven_combo);
                assert_eq!(buf.max_heaven_combo, res_json_now.heaven_combo);
                assert_eq!(buf.jc, res_json_now.justice_critical);
                assert_eq!(buf.jhv, res_json_now.justice_heaven);
                assert_eq!(buf.j, res_json_now.justice);
                assert_eq!(buf.a, res_json_now.attack);
                assert_eq!(buf.m, res_json_now.miss);
                assert_eq!(buf.fast_count, res_json_now.fast_count);
                assert_eq!(buf.late_count, res_json_now.late_count);
                assert_eq!(buf.total_notes, res_json_now.total_notes);
                assert_eq!(
                    buf.judged_count,
                    res_json_now.justice_critical
                        + res_json_now.justice
                        + res_json_now.attack
                        + res_json_now.miss
                );
                assert_eq!(buf.cat0_judge_detail, res_json_now.cat0_judge_detail);

                assert_eq!((buf.flags & CHUNI_STEP_FLAG_CLEARED) != 0, json_out.is_cleared);
                assert_eq!(
                    (buf.flags & CHUNI_STEP_FLAG_FULL_COMBO) != 0,
                    res_json_now.is_full_combo
                );
                assert_eq!(
                    (buf.flags & CHUNI_STEP_FLAG_ALL_JUSTICE) != 0,
                    res_json_now.is_all_justice
                );
                assert_eq!(
                    (buf.flags & CHUNI_STEP_FLAG_ALL_JUSTICE_CRITICAL) != 0,
                    res_json_now.is_all_justice_critical
                );
                assert_eq!(
                    (buf.flags & CHUNI_STEP_FLAG_FINISHED) != 0,
                    json_out.is_finished
                );

                // Exact event-by-event comparison (0-ULP against ref_out, <=1 ULP vs JSON parser)
                assert_eq!(buf.event_count as usize, json_out.events.len());
                assert_eq!(buf.event_count as usize, ref_out.events.len());
                assert_eq!(buf.total_events_emitted as usize, json_out.events.len());
                for (i, (ref_ev, ev_json)) in
                    ref_out.events.iter().zip(&json_out.events).enumerate()
                {
                    let ev_bin = &buf.events[i];
                    let expected_bin = step_bin::encode_judge_event(ref_ev);
                    assert_eq!(ev_bin.delta_ms.to_bits(), ref_ev.delta_ms.to_bits());
                    assert!(ev_bin.delta_ms.to_bits().abs_diff(ev_json.delta_ms.to_bits()) <= 1);
                    assert_eq!(*ev_bin, expected_bin);
                    assert_eq!(ev_bin.note_id, ev_json.note_id);
                    assert_eq!(ev_bin.grade, step_bin::encode_judge_grade(ev_json.grade));
                    assert_eq!(ev_bin.score_category, ev_json.score_category);
                    assert_eq!(ev_bin.sfx_stage, ev_json.sfx_stage);
                    assert_eq!(ev_bin.tick_seq, ev_json.tick_seq);
                    if ev_bin.sfx_stage == 1 {
                        seen_flick_stage1 = true;
                    }
                    if ev_bin.sfx_stage == 2 {
                        seen_flick_stage2 = true;
                    }
                    if (ev_bin.event_flags & CHUNI_EV_FLAG_IS_AIR) != 0 {
                        seen_air_event = true;
                    }
                    if ev_bin.grade == CHUNI_GRADE_MISS {
                        seen_miss = true;
                    }
                }

                // Exact ID arrays comparison
                assert_eq!(
                    &buf.completed_delta_ids[..buf.completed_delta_count as usize],
                    json_out.completed_note_ids.as_slice()
                );
                assert_eq!(
                    &buf.lit_sustain_ids[..buf.lit_sustain_count as usize],
                    json_out.lit_sustain_note_ids.as_slice()
                );
                assert_eq!(
                    &buf.active_ids[..buf.active_count as usize],
                    json_out.lit_sustain_note_ids.as_slice()
                );
                if buf.lit_sustain_count > 0 {
                    seen_lit_sustain = true;
                }
            }

            assert!(seen_flick_stage1, "test must exercise Flick stage 1");
            assert!(seen_flick_stage2, "test must exercise Flick stage 2");
            assert!(seen_lit_sustain, "test must exercise lit_sustain_ids");
            assert!(seen_air_event, "test must exercise Air notes");
            assert!(seen_miss, "test must exercise Miss");

            // Final SessionResult from both sessions must be 100% identical
            let final_json = take_string(chuni_session_result(sess_json));
            let final_bin = take_string(chuni_session_result(sess_bin));
            assert_eq!(final_json, final_bin);

            chuni_session_destroy(sess_json);
            chuni_session_destroy(sess_bin);
        }
    }

    #[test]
    fn ffi_step_bin_overflow_triggers_lossless_json_fallback() {
        use chuni_types::{ChartMeta, NoteEvent, NoteKind, ProgJudgeTick};

        // Part A: >64 notes judged & completed in one catch-up jump -> events (>32) & completed (>64) overflow
        let mut notes = Vec::new();
        for i in 0..70u32 {
            notes.push(NoteEvent {
                id: i + 1,
                kind: NoteKind::Tap,
                time_ms: 100.0 + (i as f64) * 10.0,
                end_time_ms: 100.0 + (i as f64) * 10.0,
                lane: (i % 16) as i32,
                width: 1,
                ..NoteEvent::default()
            });
        }
        // Plus 1 tail note after the overflow jump to verify post-overflow binary steps stay synced
        notes.push(NoteEvent {
            id: 999,
            kind: NoteKind::Tap,
            time_ms: 2500.0,
            end_time_ms: 2500.0,
            lane: 0,
            width: 4,
            ..NoteEvent::default()
        });

        let chart = CompiledChart {
            meta: ChartMeta {
                music_id: 888,
                diff_idx: 3,
                constant: 14.5,
                duration_ms: 3000.0,
                ..ChartMeta::default()
            },
            notes,
            ..CompiledChart::default()
        };
        let mut cfg = JudgeConfig::default();
        cfg.auto_play = true;
        let chart_cstr = CString::new(serde_json::to_string(&chart).unwrap()).unwrap();
        let cfg_cstr = CString::new(serde_json::to_string(&cfg).unwrap()).unwrap();

        unsafe {
            let sess_json = chuni_session_create(chart_cstr.as_ptr(), cfg_cstr.as_ptr());
            let sess_bin = chuni_session_create(chart_cstr.as_ptr(), cfg_cstr.as_ptr());
            assert!(sess_json > 0 && sess_bin > 0);

            let mut buf = ChuniStepBinBuffer::default();
            // Step 0 at t=0
            let _ = take_string(chuni_session_step(sess_json, 0.0, 0, 0, 0));
            assert_eq!(chuni_session_step_bin(sess_bin, 0.0, 0, 0, 0, &mut buf), 0);
            assert_eq!(buf.overflow_flag, 0);

            // Huge jump t=0 -> t=1500ms: all 70 notes judged & completed in one step!
            let raw_json_jump = take_string(chuni_session_step(sess_json, 1500.0, 0, 0, 0));
            let json_jump: chuni_types::SessionStepOutput =
                serde_json::from_str(&raw_json_jump).unwrap();
            assert_eq!(json_jump.events.len(), 70);
            assert_eq!(json_jump.completed_note_ids.len(), 70);

            let rc = chuni_session_step_bin(sess_bin, 1500.0, 0, 0, 0, &mut buf);
            assert_eq!(rc, 0);
            assert_ne!(buf.overflow_flag & CHUNI_BIN_OVERFLOW_EVENTS, 0);
            assert_ne!(buf.overflow_flag & CHUNI_BIN_OVERFLOW_COMPLETED, 0);
            assert_ne!(buf.flags & CHUNI_STEP_FLAG_OVERFLOW, 0);
            assert_eq!(buf.event_count as usize, CHUNI_BIN_MAX_EVENTS);
            assert_eq!(buf.total_events_emitted, 70);
            assert_eq!(buf.completed_delta_count as usize, CHUNI_BIN_MAX_COMPLETED);
            assert_eq!(buf.score, json_jump.score);
            assert_eq!(buf.combo, json_jump.combo);
            assert_eq!(buf.jhv, 70);

            // Lossless overflow fallback MUST match chuni_session_step byte-for-byte!
            let fallback_raw = take_string(chuni_session_take_overflow_json(sess_bin));
            assert_eq!(fallback_raw, raw_json_jump);
            // Second call returns NULL (already consumed)
            assert!(chuni_session_take_overflow_json(sess_bin).is_null());

            // Subsequent normal step at t=2600ms resumes lossless binary mode!
            let raw_json_post = take_string(chuni_session_step(sess_json, 2600.0, 0, 0, 0));
            let json_post: chuni_types::SessionStepOutput =
                serde_json::from_str(&raw_json_post).unwrap();
            assert_eq!(chuni_session_step_bin(sess_bin, 2600.0, 0, 0, 0, &mut buf), 0);
            assert_eq!(buf.overflow_flag, 0);
            assert_eq!(buf.event_count, 1);
            assert_eq!(buf.events[0].note_id, 999);
            assert_eq!(buf.completed_delta_count, 1);
            assert_eq!(buf.completed_delta_ids[0], 999);
            assert_eq!(buf.score, json_post.score);
            assert_eq!(buf.score, 1_010_000);
            assert_ne!(buf.flags & CHUNI_STEP_FLAG_ALL_JUSTICE_CRITICAL, 0);

            assert_eq!(
                take_string(chuni_session_result(sess_json)),
                take_string(chuni_session_result(sess_bin))
            );

            chuni_session_destroy(sess_json);
            chuni_session_destroy(sess_bin);
        }

        // Part B: >32 concurrent lit sustains -> lit_sustain & active overflow bits set
        let mut hold_notes = Vec::new();
        for i in 0..36u32 {
            hold_notes.push(NoteEvent {
                id: 1000 + i,
                kind: NoteKind::Hold,
                time_ms: 100.0,
                end_time_ms: 1000.0,
                lane: (i % 16) as i32,
                width: 1,
                judge_ticks_ms: vec![1000.0],
                prog_judge_ticks: vec![ProgJudgeTick {
                    abs_tick: 1000,
                    time_ms: 1000.0,
                    kind: 1,
                    is_judge: true,
                }],
                ..NoteEvent::default()
            });
        }
        let hold_chart = CompiledChart {
            meta: ChartMeta {
                music_id: 889,
                diff_idx: 3,
                constant: 14.0,
                duration_ms: 1500.0,
                ..ChartMeta::default()
            },
            notes: hold_notes,
            ..CompiledChart::default()
        };
        let hold_chart_cstr = CString::new(serde_json::to_string(&hold_chart).unwrap()).unwrap();
        unsafe {
            let sess = chuni_session_create(hold_chart_cstr.as_ptr(), cfg_cstr.as_ptr());
            assert!(sess > 0);
            let mut buf = ChuniStepBinBuffer::default();
            assert_eq!(chuni_session_step_bin(sess, 500.0, 0xFFFF_FFFF, 0, 0, &mut buf), 0);
            assert_ne!(buf.overflow_flag & CHUNI_BIN_OVERFLOW_LIT_SUSTAIN, 0);
            assert_ne!(buf.overflow_flag & CHUNI_BIN_OVERFLOW_ACTIVE, 0);
            assert_ne!(buf.flags & CHUNI_STEP_FLAG_OVERFLOW, 0);
            assert_eq!(buf.lit_sustain_count as usize, CHUNI_BIN_MAX_LIT_SUSTAIN);
            assert_eq!(buf.active_count as usize, CHUNI_BIN_MAX_ACTIVE);

            let ov_json = take_string(chuni_session_take_overflow_json(sess));
            let ov_out: chuni_types::SessionStepOutput = serde_json::from_str(&ov_json).unwrap();
            assert_eq!(ov_out.lit_sustain_note_ids.len(), 36);
            chuni_session_destroy(sess);
        }
    }
}
