//! The ISN and VISN JSON boundaries as a C ABI shared by Dart FFI and WebAssembly.

use isn::api::{Request, respond};
use std::panic::catch_unwind;

/// [`isn_respond`] returns what `isn json` exits with (docs/json.md VIII): 0 with a response.
pub const RESPONSE: i32 = 0;
/// 2: the request itself cannot be read, with the line `isn json` writes to standard error.
pub const UNREADABLE: i32 = 2;
/// 101, the code a Rust program exits with when it panics: the reader panicked, with the message.
pub const PANICKED: i32 = 101;

/// Answers one request as `isn json` does: the response, or why the request cannot be read.
pub fn answer(request: &[u8]) -> Result<String, String> {
    let req: Request =
        serde_json::from_slice(json_bytes(request)).map_err(|e| format!("invalid request: {e}"))?;
    Ok(serde_json::to_string(&respond(&req)).expect("a response serializes"))
}

fn answer_scene(request: &[u8]) -> Result<String, String> {
    let req: visn::Request =
        serde_json::from_slice(json_bytes(request)).map_err(|e| format!("invalid request: {e}"))?;
    Ok(serde_json::to_string(&visn::scene(&req)).expect("a scene serializes"))
}

fn json_bytes(request: &[u8]) -> &[u8] {
    request
        .strip_prefix("\u{feff}".as_bytes())
        .unwrap_or(request)
}

/// Answers the `len` bytes of UTF-8 JSON at `request`, and returns [`RESPONSE`], [`UNREADABLE`]
/// or [`PANICKED`]. The text that goes with it is left in `*out` and `*out_len`; the caller
/// releases it with [`isn_free`]. Neither `out` nor `out_len` needs to be aligned, so a host may
/// point both into a buffer from [`isn_alloc`].
///
/// # Safety
///
/// `request` points at `len` readable bytes, or `len` is 0. `out` and `out_len` are writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn isn_respond(
    request: *const u8,
    len: usize,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    unsafe { reply(request, len, out, out_len, answer) }
}

/// Answers a request in the shape of VISN's docs/scene.md, with the same ABI as [`isn_respond`].
///
/// # Safety
///
/// `request` points at `len` readable bytes, or `len` is 0. `out` and `out_len` are writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn visn_respond(
    request: *const u8,
    len: usize,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    unsafe { reply(request, len, out, out_len, answer_scene) }
}

unsafe fn reply(
    request: *const u8,
    len: usize,
    out: *mut *mut u8,
    out_len: *mut usize,
    answer: fn(&[u8]) -> Result<String, String>,
) -> i32 {
    let request = if len == 0 {
        &[][..]
    } else {
        unsafe { std::slice::from_raw_parts(request, len) }
    };
    let (status, text) = match catch_unwind(|| answer(request)) {
        Ok(Ok(response)) => (RESPONSE, response),
        Ok(Err(reason)) => (UNREADABLE, reason),
        Err(panic) => {
            let message = panic
                .downcast_ref::<&str>()
                .map(|s| s.to_string())
                .or_else(|| panic.downcast_ref::<String>().cloned());
            (PANICKED, message.unwrap_or_default())
        }
    };
    let text = Box::into_raw(text.into_bytes().into_boxed_slice());
    unsafe {
        out_len.write_unaligned(text.len());
        out.write_unaligned(text.cast());
    }
    status
}

/// `len` zeroed bytes for a host to write a request into, released with [`isn_free`]. A wasm host
/// cannot reach memory the module did not give it.
#[unsafe(no_mangle)]
pub extern "C" fn isn_alloc(len: usize) -> *mut u8 {
    Box::into_raw(vec![0u8; len].into_boxed_slice()).cast()
}

/// Releases `len` bytes from [`isn_alloc`] or [`isn_respond`].
///
/// # Safety
///
/// `ptr` and `len` came together from this library and are released once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn isn_free(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, len)) });
    }
}
