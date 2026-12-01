use super::*;
use std::ffi::c_void;

extern "C" fn video_setup(_: *mut c_void, _: u32, _: i32, _: i32) -> i32 {
    0
}
extern "C" fn video_frame(_: *mut c_void, _: *const u8, _: usize) -> i32 {
    0
}
extern "C" fn audio_setup(
    _: *mut c_void,
    _: u32,
    _: u8,
    _: u8,
    _: u8,
    _: *const u8,
    _: u32,
) -> i32 {
    0
}
extern "C" fn audio_packet(_: *mut c_void, _: *const u8, _: usize) {}
extern "C" fn media_stop(_: *mut c_void) {}
extern "C" fn event(_: *mut c_void, _: *const c_char) {}

fn bridge() -> *mut NjBridge {
    nj_new(Callbacks {
        context: std::ptr::null_mut(),
        video_setup,
        video_frame,
        audio_setup,
        audio_packet,
        media_stop,
        event,
    })
}

unsafe fn call(b: *mut NjBridge, request: &str) -> serde_json::Value {
    let request = CString::new(request).unwrap();
    let result = unsafe { nj_request(b, request.as_ptr()) };
    let value = serde_json::from_str(unsafe { CStr::from_ptr(result) }.to_str().unwrap()).unwrap();
    unsafe {
        nj_string_free(result);
    }
    value
}

#[test]
fn malformed_requests_and_null_handles_return_json_errors() {
    unsafe {
        let b = bridge();
        assert_eq!(call(b, "not JSON")["ok"], false);
        assert_eq!(call(b, "{}")["error"], "Missing op");
        assert_eq!(call(std::ptr::null_mut(), "{}")["error"], "Missing request");
        nj_free(b);
    }
}

#[test]
fn invalid_ports_do_not_create_identity_or_connect() {
    unsafe {
        let b = bridge();
        for port in [-1, 0, 65536] {
            let request = serde_json::json!({"op":"open", "address":"localhost", "port":port, "directory":"unused"});
            assert_eq!(call(b, &request.to_string())["error"], "Invalid HTTP port");
        }
        assert!((*b).state.lock().unwrap().client.is_none());
        nj_free(b);
    }
}

#[test]
fn stopping_without_a_session_is_idempotent_and_input_is_safe() {
    unsafe {
        let b = bridge();
        nj_cancel(b);
        nj_mouse(b, 1, 2);
        nj_button(b, 1, true);
        nj_controller(b, 0, 1, 0, 0, 0, 0, 0, 0, 0);
        assert_eq!(call(b, r#"{"op":"stop"}"#)["ok"], true);
        assert_eq!(call(b, r#"{"op":"stop"}"#)["ok"], true);
        nj_free(b);
    }
}
