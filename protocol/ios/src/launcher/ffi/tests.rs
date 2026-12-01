use super::*;
use std::collections::HashSet;

#[derive(Default)]
struct Render {
    textures: HashSet<u64>,
    meshes: usize,
    vertices: usize,
}
extern "C" fn texture(p: *mut c_void, id: u64, w: u32, h: u32, bytes: *const u8, x: i32, _y: i32) {
    let r = unsafe { &mut *p.cast::<Render>() };
    assert!(w > 0 && h > 0 && !bytes.is_null());
    if x < 0 {
        r.textures.insert(id);
    } else {
        assert!(r.textures.contains(&id));
    }
}
extern "C" fn free_texture(p: *mut c_void, id: u64) {
    unsafe { &mut *p.cast::<Render>() }.textures.remove(&id);
}
extern "C" fn mesh(
    p: *mut c_void,
    id: u64,
    v: *const UiVertex,
    n: usize,
    indices: *const u32,
    ni: usize,
    _x: f32,
    _y: f32,
    _r: f32,
    _b: f32,
) {
    let r = unsafe { &mut *p.cast::<Render>() };
    assert!(r.textures.contains(&id));
    for vertex in unsafe { std::slice::from_raw_parts(v, n) } {
        assert!(
            vertex.x.is_finite()
                && vertex.y.is_finite()
                && vertex.u.is_finite()
                && vertex.v.is_finite()
        );
    }
    for i in unsafe { std::slice::from_raw_parts(indices, ni) } {
        assert!((*i as usize) < n);
    }
    r.meshes += 1;
    r.vertices += n;
}
fn shell() -> (Shell, PathBuf) {
    let path = std::env::temp_dir().join(format!(
        "nightjar-ios-ui-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    let shell = Shell::new(
        path.clone(),
        Display {
            width: 1920,
            height: 1080,
            refresh_hz: 120.0,
            refresh_reported: true,
        },
    )
    .unwrap();
    (shell, path)
}
#[test]
fn native_renderer_receives_fonts_meshes_and_valid_rotated_frames() {
    let (mut s, path) = shell();
    let mut rendered = Render::default();
    for (i, (w, h)) in [
        (430.0, 900.0),
        (900.0, 430.0),
        (430.0, 900.0),
        (900.0, 430.0),
    ]
    .into_iter()
    .enumerate()
    {
        if i == 2 {
            s.launcher.open_settings();
        }
        let callbacks = UiCallbacks {
            context: (&mut rendered as *mut Render).cast(),
            texture,
            free_texture,
            mesh,
        };
        let raw = unsafe { nj_ui_frame(&mut s, w, h, 3.0, i as f64 / 30.0, callbacks) };
        let value: Value =
            serde_json::from_slice(unsafe { CStr::from_ptr(raw) }.to_bytes()).unwrap();
        assert_eq!(value["ok"], true);
        if i == 0 {
            assert_eq!(
                value["value"]["keyboard"], false,
                "navigation focus must not summon the iOS software keyboard"
            );
        }
        unsafe { crate::nj_string_free(raw) };
    }
    assert!(
        rendered.meshes > 10 && rendered.vertices > 1000,
        "original launcher must produce visible geometry"
    );
    drop(s);
    let _ = std::fs::remove_dir_all(path);
}
#[test]
fn apple_pad_uses_saved_original_mapping_and_player_settings() {
    use nightjar_desktop_config::gamepad_types::Mapping;
    let (mut s, path) = shell();
    s.launcher.settings.controllers = true;
    s.launcher.settings.multi_controller = true;
    let mut mapping = Mapping::default();
    mapping.buttons[0] = Some(0x2000);
    s.pads.mappings.insert("apple-Test Pad".into(), mapping);
    let name = std::ffi::CString::new("Test Pad").unwrap();
    let report = unsafe { nj_ui_pad(&mut s, 1, 3, name.as_ptr(), 0x1000, 255, 0, 32767, 0, 0, 0) };
    assert_eq!(report.buttons, 0x2000);
    assert_eq!(report.lt, 255);
    assert_eq!(report.number, 1);
    assert_eq!(report.mask, 3);
    assert_eq!(s.pads.pads[0].name, "Test Pad");
    s.launcher.settings.multi_controller = false;
    let report = unsafe { nj_ui_pad(&mut s, 1, 3, name.as_ptr(), 0, 0, 0, 0, 0, 0, 0) };
    assert_eq!((report.number, report.mask), (0, 1));
    assert_eq!(std::mem::size_of::<UiVertex>(), 20);
    assert_eq!(std::mem::size_of::<UiPadReport>(), 20);
    drop(s);
    let _ = std::fs::remove_dir_all(path);
}

#[test]
fn settings_touch_scroll_stays_scrolled_between_gestures() {
    for release in ["end", "cancel"] {
        let (mut s, path) = shell();
        s.launcher.open_settings_section("Video");
        let mut tick = 0;
        let frame = |s: &mut Shell, tick: &mut u32| {
            let (mut output, _) = s.frame(430.0, 900.0, 3.0, f64::from(*tick) / 60.0);
            output.textures_delta.clear();
            *tick += 1;
            s.launcher.scroll_offset()
        };
        // Like a prior tap on the Settings navigation item, establish a touch
        // device before the scroll area registers its touch-drag hit target.
        s.input(json!({"type":"pointer","x":0,"y":0,"phase":release,"down":false}));
        for _ in 0..8 {
            frame(&mut s, &mut tick);
        }
        let top = frame(&mut s, &mut tick);
        s.input(json!({"type":"pointer","x":100,"y":820,"phase":"start","down":true}));
        frame(&mut s, &mut tick);
        let mut dragged = top;
        for y in (200..800).rev().step_by(30) {
            s.input(json!({"type":"pointer","x":100,"y":y,"phase":"move"}));
            dragged = frame(&mut s, &mut tick);
        }
        s.input(json!({"type":"pointer","x":100,"y":200,"phase":release,"down":false}));
        for _ in 0..60 {
            frame(&mut s, &mut tick);
        }
        let settled = frame(&mut s, &mut tick);
        assert!(
            dragged > top + 100.0,
            "touch drag must scroll the settings: {release}"
        );
        assert!(
            settled > top + 100.0,
            "settings must not snap back after release: {release}"
        );
        assert!(
            !s.ctx.input(|i| i.pointer.has_pointer()),
            "lifted touch must leave no mouse pointer"
        );
        // Placing the finger back near the bottom must not become a 620 pt drag.
        s.input(json!({"type":"pointer","x":100,"y":820,"phase":"start","down":true}));
        let next = frame(&mut s, &mut tick);
        assert!(
            (next - settled).abs() < 2.0,
            "new touch must preserve offset: {settled} -> {next}"
        );
        s.input(json!({"type":"pointer","x":100,"y":820,"phase":release,"down":false}));
        frame(&mut s, &mut tick);
        drop(s);
        let _ = std::fs::remove_dir_all(path);
    }
}
