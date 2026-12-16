use crate::error::sanitize_for_cstring;
use chuni_types::{ChuniError, ChuniResult};
use serde::Serialize;
use std::ffi::{c_char, CStr, CString};

/// Allocates a NUL-terminated UTF-8 C string that MUST be freed with `chuni_string_free`.
pub fn string_to_raw(s: impl AsRef<str>) -> *mut c_char {
    let clean = sanitize_for_cstring(s.as_ref());
    CString::new(clean)
        .expect("sanitized string has no interior NUL")
        .into_raw()
}

/// Serializes a value as UTF-8 JSON and returns a heap-allocated C string.
pub fn json_to_raw<T: Serialize>(value: &T) -> ChuniResult<*mut c_char> {
    let json = serde_json::to_string(value)
        .map_err(|e| ChuniError::Internal(format!("json serialize failed: {e}")))?;
    Ok(string_to_raw(json))
}

/// Frees a C string allocated by `string_to_raw`. Passing NULL is a safe no-op.
///
/// # Safety
/// `ptr` must either be NULL or have been returned by `string_to_raw` and not freed previously.
pub unsafe fn free_string(ptr: *mut c_char) {
    if ptr.is_null() {
        return;
    }
    drop(CString::from_raw(ptr));
}

/// Transfers ownership of a byte vector across FFI as a `Box<[u8]>` (exact `len == cap`)
/// so that `free_buffer(ptr, len)` can deallocate it with zero leak and zero UB.
pub fn bytes_to_raw(bytes: Vec<u8>) -> (*mut u8, usize) {
    let boxed: Box<[u8]> = bytes.into_boxed_slice();
    let len = boxed.len();
    let raw_slice: *mut [u8] = Box::into_raw(boxed);
    (raw_slice as *mut u8, len)
}

/// Frees a byte buffer allocated by `bytes_to_raw`. Passing NULL is a safe no-op.
///
/// # Safety
/// `ptr` and `len` must match a pair previously returned by `bytes_to_raw` and not freed before.
pub unsafe fn free_buffer(ptr: *mut u8, len: usize) {
    if ptr.is_null() {
        return;
    }
    let slice_ptr = std::ptr::slice_from_raw_parts_mut(ptr, len);
    drop(Box::from_raw(slice_ptr));
}

/// Borrows a required UTF-8 C string argument.
///
/// # Safety
/// If non-null, `ptr` must point to a valid NUL-terminated string for the duration of the call.
pub unsafe fn cstr_to_str<'a>(ptr: *const c_char, arg_name: &str) -> ChuniResult<&'a str> {
    if ptr.is_null() {
        return Err(ChuniError::InvalidArg(format!(
            "argument `{arg_name}` is null"
        )));
    }
    CStr::from_ptr(ptr)
        .to_str()
        .map_err(|e| ChuniError::InvalidArg(format!("argument `{arg_name}` is not valid UTF-8: {e}")))
}

/// Borrows an optional UTF-8 C string argument (NULL -> `Ok(None)`).
///
/// # Safety
/// If non-null, `ptr` must point to a valid NUL-terminated string for the duration of the call.
pub unsafe fn cstr_opt_to_str<'a>(
    ptr: *const c_char,
    arg_name: &str,
) -> ChuniResult<Option<&'a str>> {
    if ptr.is_null() {
        return Ok(None);
    }
    let s = cstr_to_str(ptr, arg_name)?;
    Ok(Some(s))
}
