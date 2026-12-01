//! iOS owns rendering and device input; Nightjar owns the protocol and identity.
//! See ios/Nightjar/Bridge.h for the C ABI and threading/lifetime contract.
#![allow(clippy::missing_safety_doc)]

mod media;
mod requests;
#[cfg(test)]
mod tests;

pub use media::Callbacks;
use nightjar_core::http::{HostClient, HostClientCanceller};
use nightjar_core::session::{InputHandle, Interrupt, Session};
use std::ffi::{CStr, CString, c_char};
use std::sync::Mutex;

#[derive(Default)]
struct State {
    client: Option<HostClient>,
    address: String,
    port: u16,
    directory: std::path::PathBuf,
    session: Option<Session>,
}

pub struct NjBridge {
    state: Mutex<State>,
    input: Mutex<Option<InputHandle>>,
    cancel: Mutex<(Interrupt, Option<HostClientCanceller>)>,
    callbacks: Callbacks,
}

#[unsafe(no_mangle)]
pub extern "C" fn nj_new(callbacks: Callbacks) -> *mut NjBridge {
    Box::into_raw(Box::new(NjBridge {
        state: Mutex::new(State::default()),
        input: Mutex::new(None),
        cancel: Mutex::new((Interrupt::default(), None)),
        callbacks,
    }))
}

fn reply(result: Result<serde_json::Value, String>) -> *mut c_char {
    let value = match result {
        Ok(value) => serde_json::json!({"ok": true, "value": value}),
        Err(error) => serde_json::json!({"ok": false, "error": error}),
    };
    CString::new(value.to_string())
        .expect("JSON escapes NUL")
        .into_raw()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_request(bridge: *mut NjBridge, json: *const c_char) -> *mut c_char {
    if bridge.is_null() || json.is_null() {
        return reply(Err("Missing request".into()));
    }
    // C holds the bridge until its serial worker has finished.
    let b = unsafe { &*bridge };
    let result = (|| {
        let text = unsafe { CStr::from_ptr(json) }
            .to_str()
            .map_err(|e| e.to_string())?;
        let request = serde_json::from_str(text).map_err(|e| e.to_string())?;
        requests::execute(b, request)
    })();
    reply(result)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_string_free(text: *mut c_char) {
    if !text.is_null() {
        drop(unsafe { CString::from_raw(text) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_cancel(bridge: *mut NjBridge) {
    if let Some(b) = unsafe { bridge.as_ref() } {
        let c = b.cancel.lock().unwrap_or_else(|e| e.into_inner());
        c.0.interrupt();
        if let Some(client) = &c.1 {
            client.cancel();
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_mouse(bridge: *mut NjBridge, dx: i16, dy: i16) {
    if let Some(b) = unsafe { bridge.as_ref() }
        && let Some(input) = b.input.lock().unwrap_or_else(|e| e.into_inner()).as_ref()
    {
        input.input(|q| {
            let _ = q.send_mouse_move(dx, dy);
        });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_button(bridge: *mut NjBridge, button: u8, down: bool) {
    if let Some(b) = unsafe { bridge.as_ref() }
        && let Some(input) = b.input.lock().unwrap_or_else(|e| e.into_inner()).as_ref()
    {
        input.input(|q| {
            let _ = q.send_mouse_button(button, down);
        });
    }
}

#[unsafe(no_mangle)]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn nj_controller(
    bridge: *mut NjBridge,
    number: u16,
    mask: u16,
    buttons: u32,
    lt: u8,
    rt: u8,
    lx: i16,
    ly: i16,
    rx: i16,
    ry: i16,
) {
    if let Some(b) = unsafe { bridge.as_ref() }
        && let Some(input) = b.input.lock().unwrap_or_else(|e| e.into_inner()).as_ref()
    {
        input.input(|q| {
            let _ = q.send_controller(number, mask, buttons, lt, rt, (lx, ly), (rx, ry));
        });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_free(bridge: *mut NjBridge) {
    if !bridge.is_null() {
        let b = unsafe { Box::from_raw(bridge) };
        drop(
            b.state
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .session
                .take(),
        );
        (b.callbacks.media_stop)(b.callbacks.context);
    }
}
