//! Frozen 10-group C-ABI FFI layer for ChuniPort Core SDK (`chuni_core`).
//! Strictly aligned with `E:/ChuniPort/contracts/ffi_contract.h`.

mod bridge;
mod error;
mod handles;
mod memory;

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
}
