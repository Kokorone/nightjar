//! Main-thread bridge to Nightjar's original touch layout/input model.
use super::*;
use nightjar_policy::touch_pad::{Layout, Spec};

#[repr(C)]
#[derive(Default, Clone, Copy)]
pub struct TouchSpec {
    cx: f32,
    cy: f32,
    width: f32,
    height: f32,
    opacity: f32,
    reach: f32,
    hidden: u32,
}
#[repr(C)]
#[derive(Default)]
pub struct TouchBox {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    spec: TouchSpec,
}
#[repr(C)]
#[derive(Default)]
pub struct TouchVisual {
    flags: u32,
    active: u32,
    x: f32,
    y: f32,
    origin_x: f32,
    origin_y: f32,
    press: [f32; 4],
    animating: u32,
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_resize(s: *mut Shell, w: f32, h: f32) {
    if let Some(s) = unsafe { s.as_mut() }
        && w.is_finite()
        && h.is_finite()
        && w > 0.0
        && h > 0.0
        && (s.touch_pad.width != w || s.touch_pad.height != h)
    {
        s.touch_pad.clear();
        s.touch_pad.width = w;
        s.touch_pad.height = h;
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_box(s: *const Shell, i: u32) -> TouchBox {
    let Some(s) = (unsafe { s.as_ref() }) else {
        return TouchBox::default();
    };
    let i = i as usize;
    if i >= nightjar_policy::touch_pad::COUNT {
        return TouchBox::default();
    }
    let b = s
        .touch_pad
        .layout
        .bounds(i, s.touch_pad.width, s.touch_pad.height);
    let p = s.touch_pad.layout.specs[i];
    let (cx, cy) = p.center.unwrap_or((f32::NAN, f32::NAN));
    TouchBox {
        x: b.x,
        y: b.y,
        w: b.w,
        h: b.h,
        spec: TouchSpec {
            cx,
            cy,
            width: p.width,
            height: p.height,
            opacity: p.opacity as f32,
            reach: p.reach,
            hidden: u32::from(!s.touch_pad.layout.shown(i)),
        },
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_config(s: *mut Shell, i: u32, p: TouchSpec) {
    if let Some(s) = unsafe { s.as_mut() }
        && (i as usize) < nightjar_policy::touch_pad::COUNT
        && [p.width, p.height, p.opacity, p.reach]
            .iter()
            .all(|v| v.is_finite())
    {
        s.touch_pad.clear();
        s.touch_pad.layout.specs[i as usize] = Spec {
            center: if p.cx.is_finite() && p.cy.is_finite() {
                Some((p.cx.clamp(0.0, 1.0), p.cy.clamp(0.0, 1.0)))
            } else {
                None
            },
            width: p.width.clamp(0.5, 100.0),
            height: p.height.clamp(0.5, 100.0),
            opacity: p.opacity.clamp(0.0, 100.0) as u32,
            reach: p.reach.clamp(1.0, 3.0),
            hidden: p.hidden != 0,
        };
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_event(
    s: *mut Shell,
    i: u32,
    id: u64,
    phase: u32,
    x: f32,
    y: f32,
    time: f64,
) -> bool {
    unsafe { s.as_mut() }.is_some_and(|s| s.touch_pad.event(i as usize, id, phase, x, y, time))
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_visual(s: *const Shell, i: u32, time: f64) -> TouchVisual {
    let Some(s) = (unsafe { s.as_ref() }) else {
        return TouchVisual::default();
    };
    let v = s.touch_pad.visual(i as usize, time);
    TouchVisual {
        flags: v.flags,
        active: u32::from(v.active),
        x: v.x,
        y: v.y,
        origin_x: v.origin.0,
        origin_y: v.origin.1,
        press: v.press,
        animating: u32::from(v.animating),
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_release(s: *mut Shell) {
    if let Some(s) = unsafe { s.as_mut() } {
        s.touch_pad.clear();
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_glyph(s: *mut Shell, g: i32) -> u32 {
    let Some(s) = (unsafe { s.as_mut() }) else {
        return 0;
    };
    if (0..3).contains(&g) {
        s.touch_pad.layout.glyph = g as u32;
    }
    s.touch_pad.layout.glyph
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_options(s: *mut Shell, floating: bool, deadzone: f32) {
    if let Some(s) = unsafe { s.as_mut() }
        && deadzone.is_finite()
    {
        s.touch_pad.clear();
        s.touch_pad.floating = floating;
        s.touch_pad.deadzone = deadzone.clamp(0.0, 0.5);
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_preset(s: *mut Shell, minimal: bool) {
    if let Some(s) = unsafe { s.as_mut() } {
        s.touch_pad.clear();
        s.touch_pad.layout.preset(minimal);
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_cluster(s: *mut Shell, i: u32, split: bool) {
    if let Some(s) = unsafe { s.as_mut() }
        && matches!(i, 2 | 3)
    {
        s.touch_pad.clear();
        if split {
            s.touch_pad
                .layout
                .split(i as usize, s.touch_pad.width, s.touch_pad.height);
        } else {
            s.touch_pad.layout.join(i as usize);
        }
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_save(s: *const Shell) -> *mut c_char {
    let text = unsafe { s.as_ref() }
        .map(|s| s.touch_pad.layout.encode())
        .unwrap_or_default();
    std::ffi::CString::new(text)
        .expect("layout has no nul")
        .into_raw()
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_load(s: *mut Shell, text: *const c_char) -> bool {
    let Some(s) = (unsafe { s.as_mut() }) else {
        return false;
    };
    if text.is_null() {
        return false;
    }
    let text = unsafe { CStr::from_ptr(text) }.to_string_lossy();
    match Layout::decode(&text) {
        Ok(l) => {
            s.touch_pad.clear();
            s.touch_pad.layout = l;
            true
        }
        Err(_) => false,
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_touch_report(s: *const Shell) -> UiPadReport {
    let Some(s) = (unsafe { s.as_ref() }) else {
        return UiPadReport::default();
    };
    let r = s.touch_pad.report();
    let settings = s.stream_settings.as_ref().unwrap_or(&s.launcher.settings);
    if !settings.controllers {
        return UiPadReport::default();
    }
    // ControllerHandler.reportOscState forwards the layout's axes directly:
    // its own stick deadzone is already applied, independently of hardware pads.
    UiPadReport {
        buttons: r.buttons,
        lt: r.lt,
        rt: r.rt,
        lx: r.lx,
        ly: r.ly,
        rx: r.rx,
        ry: r.ry,
        number: 0,
        mask: 1,
    }
}
