use chuni_types::ChuniError;
use std::cell::RefCell;
use std::ffi::{c_char, CString};

thread_local! {
    static LAST_ERROR: RefCell<CString> = RefCell::new(CString::new("").expect("empty CString"));
}

/// Clears the thread-local last error string.
pub fn clear_last_error() {
    LAST_ERROR.with(|slot| {
        *slot.borrow_mut() = CString::new("").expect("empty CString");
    });
}

/// Sets the thread-local last error string, sanitizing any interior NUL bytes.
pub fn set_last_error(msg: impl AsRef<str>) {
    let sanitized = sanitize_for_cstring(msg.as_ref());
    let cstr = CString::new(sanitized).unwrap_or_else(|_| {
        CString::new("error message contained invalid bytes").expect("static CString")
    });
    LAST_ERROR.with(|slot| {
        *slot.borrow_mut() = cstr;
    });
}

/// Returns a borrowed pointer to the thread-local last error message.
/// Valid until the next FFI call on the same thread. Never returns NULL.
pub fn get_last_error_ptr() -> *const c_char {
    LAST_ERROR.with(|slot| slot.borrow().as_ptr())
}

/// Maps a `ChuniError` to a stable negative status/handle error code.
pub fn error_to_code(err: &ChuniError) -> i32 {
    match err {
        ChuniError::InvalidArg(_) => -1,
        ChuniError::NotFound(_) => -2,
        ChuniError::Parse(_) => -3,
        ChuniError::Io(_) => -4,
        ChuniError::Media(_) => -5,
        ChuniError::Network(_) => -6,
        ChuniError::Internal(_) => -7,
    }
}

pub const ERR_PANIC: i32 = -99;

/// Replaces interior NUL bytes so conversion to `CString` never fails.
pub fn sanitize_for_cstring(s: &str) -> String {
    if s.as_bytes().contains(&0) {
        s.replace('\0', "\u{FFFD}")
    } else {
        s.to_owned()
    }
}

/// Extracts a readable message from a caught panic payload.
pub fn panic_payload_to_string(payload: Box<dyn std::any::Any + Send>) -> String {
    if let Some(s) = payload.downcast_ref::<&str>() {
        format!("panic across FFI boundary: {s}")
    } else if let Some(s) = payload.downcast_ref::<String>() {
        format!("panic across FFI boundary: {s}")
    } else {
        "panic across FFI boundary: unknown payload".to_string()
    }
}
