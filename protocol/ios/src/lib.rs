//! iOS owns rendering and device input; Nightjar owns the protocol and identity.
//! See ios/Nightjar/Bridge.h for the C ABI and threading/lifetime contract.
#![allow(clippy::missing_safety_doc)]

pub mod launcher;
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
    bitrate_kbps: Option<u32>,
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

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_av1c(
    data: *const u8,
    length: usize,
    out: *mut u8,
    capacity: usize,
) -> usize {
    if data.is_null() || out.is_null() {
        return 0;
    }
    let bytes = unsafe { std::slice::from_raw_parts(data, length) };
    if let Some(config) = nightjar_core::video::apple::extract_av1c_config(bytes)
        && config.bytes.len() <= capacity
    {
        unsafe {
            std::ptr::copy_nonoverlapping(config.bytes.as_ptr(), out, config.bytes.len());
        }
        return config.bytes.len();
    }
    0
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_input(bridge: *mut NjBridge, json: *const c_char) {
    if bridge.is_null() || json.is_null() {
        return;
    }
    let b = unsafe { &*bridge };
    let Ok(value) =
        serde_json::from_slice::<serde_json::Value>(unsafe { CStr::from_ptr(json) }.to_bytes())
    else {
        return;
    };
    if let Some(input) = b.input.lock().unwrap_or_else(|e| e.into_inner()).as_ref() {
        input.input(|q| {
            let n = |k: &str| value[k].as_i64().unwrap_or(0);
            match value["kind"].as_str().unwrap_or("") {
                "key" => {
                    let _ = q.send_keyboard(
                        n("code") as u16,
                        value["down"].as_bool().unwrap_or(false),
                        n("modifiers") as u8,
                        0,
                    );
                }
                "text" => {
                    let _ = q.send_text(value["text"].as_str().unwrap_or(""));
                }
                "shortcut" => {
                    let keys = value["keys"]
                        .as_array()
                        .map(|a| {
                            a.iter()
                                .filter_map(|v| {
                                    v.as_str().and_then(nightjar_policy::shortcuts::key_code)
                                })
                                .collect::<Vec<_>>()
                        })
                        .unwrap_or_default();
                    for code in &keys {
                        let _ = q.send_keyboard(*code, true, 0, 0);
                    }
                    for code in keys.iter().rev() {
                        let _ = q.send_keyboard(*code, false, 0, 0);
                    }
                }
                "scroll" => {
                    let _ = q.send_high_res_scroll(n("delta") as i16);
                }
                "position" => {
                    let _ = q.send_mouse_position(
                        n("x") as i16,
                        n("y") as i16,
                        n("width") as i16,
                        n("height") as i16,
                    );
                }
                _ => {}
            }
        });
    }
}
