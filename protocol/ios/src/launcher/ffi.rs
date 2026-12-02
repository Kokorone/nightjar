use super::*;
use std::ffi::{CStr, c_char, c_void};
#[cfg(test)]
mod tests;
mod touch;
pub use touch::*;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct UiVertex {
    x: f32,
    y: f32,
    u: f32,
    v: f32,
    color: [u8; 4],
}
#[repr(C)]
pub struct UiCallbacks {
    context: *mut c_void,
    texture: extern "C" fn(*mut c_void, u64, u32, u32, *const u8, i32, i32),
    free_texture: extern "C" fn(*mut c_void, u64),
    mesh: extern "C" fn(
        *mut c_void,
        u64,
        *const UiVertex,
        usize,
        *const u32,
        usize,
        f32,
        f32,
        f32,
        f32,
    ),
}
fn texture_id(id: egui::TextureId) -> u64 {
    match id {
        egui::TextureId::Managed(n) => n,
        egui::TextureId::User(n) => n | (1 << 63),
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_new(directory: *const c_char) -> *mut Shell {
    if directory.is_null() {
        return std::ptr::null_mut();
    }
    let dir = unsafe { CStr::from_ptr(directory) }
        .to_string_lossy()
        .into_owned();
    let display = Display {
        width: 1920,
        height: 1080,
        refresh_hz: 60.0,
        refresh_reported: false,
    };
    match Shell::new(PathBuf::from(dir), display) {
        Ok(ui) => Box::into_raw(Box::new(ui)),
        Err(_) => std::ptr::null_mut(),
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_event(shell: *mut Shell, event: *const c_char) {
    if let Some(shell) = unsafe { shell.as_mut() }
        && !event.is_null()
        && let Ok(value) = serde_json::from_slice(unsafe { CStr::from_ptr(event) }.to_bytes())
    {
        shell.input(value);
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_frame(
    shell: *mut Shell,
    width: f32,
    height: f32,
    scale: f32,
    time: f64,
    callbacks: UiCallbacks,
) -> *mut c_char {
    let Some(shell) = (unsafe { shell.as_mut() }) else {
        return crate::reply(Err("UI not initialized".into()));
    };
    let (mut output, reply) = shell.frame(width, height, scale, time);
    for (id, changes) in &output.textures_delta.set {
        for change in changes {
            let egui::ImageData::Color(image) = &change.image;
            let bytes = unsafe {
                std::slice::from_raw_parts(
                    image.pixels.as_ptr().cast::<u8>(),
                    image.pixels.len() * 4,
                )
            };
            let [x, y] = change
                .pos
                .map(|[x, y]| [x as i32, y as i32])
                .unwrap_or([-1, -1]);
            (callbacks.texture)(
                callbacks.context,
                texture_id(*id),
                image.size[0] as u32,
                image.size[1] as u32,
                bytes.as_ptr(),
                x,
                y,
            );
        }
    }
    let factor = output.pixels_per_point / scale;
    let primitives = shell.ctx.tessellate(output.shapes, output.pixels_per_point);
    for primitive in primitives {
        if let egui::epaint::Primitive::Mesh(mesh) = primitive.primitive {
            // The callback consumes vertices synchronously. Keep capacity across
            // meshes and frames instead of allocating once for every draw call.
            shell.vertex_scratch.clear();
            shell
                .vertex_scratch
                .extend(mesh.vertices.iter().map(|v| UiVertex {
                    x: v.pos.x * factor,
                    y: v.pos.y * factor,
                    u: v.uv.x,
                    v: v.uv.y,
                    color: v.color.to_array(),
                }));
            let c = primitive.clip_rect;
            (callbacks.mesh)(
                callbacks.context,
                texture_id(mesh.texture_id),
                shell.vertex_scratch.as_ptr(),
                shell.vertex_scratch.len(),
                mesh.indices.as_ptr(),
                mesh.indices.len(),
                c.min.x * factor,
                c.min.y * factor,
                c.max.x * factor,
                c.max.y * factor,
            );
        }
    }
    for id in &output.textures_delta.free {
        (callbacks.free_texture)(callbacks.context, texture_id(*id));
    }
    output.textures_delta.clear();
    crate::reply(Ok(reply))
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_free(shell: *mut Shell) {
    if !shell.is_null() {
        drop(unsafe { Box::from_raw(shell) });
    }
}

#[repr(C)]
#[derive(Default)]
pub struct UiPadReport {
    buttons: u32,
    lt: u8,
    rt: u8,
    lx: i16,
    ly: i16,
    rx: i16,
    ry: i16,
    number: u16,
    mask: u16,
}

/// Apple GameController uses Moonlight flags; the original mapping expects SDL button order.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nj_ui_pad(
    shell: *mut Shell,
    index: u16,
    mask: u16,
    name: *const c_char,
    buttons: u32,
    lt: u8,
    rt: u8,
    lx: i16,
    ly: i16,
    rx: i16,
    ry: i16,
) -> UiPadReport {
    let Some(shell) = (unsafe { shell.as_mut() }) else {
        return UiPadReport::default();
    };
    let name = if name.is_null() {
        "Controller".into()
    } else {
        unsafe { CStr::from_ptr(name) }
            .to_string_lossy()
            .into_owned()
    };
    let key = format!("apple-{name}");
    use nightjar_desktop_config::{
        gamepad_types as pads,
        pads_view::{PadBrand, PadEntry},
    };
    let raw = pads::BUTTON_MAP
        .iter()
        .enumerate()
        .fold(
            0u32,
            |b, (i, flag)| if buttons & flag != 0 { b | (1 << i) } else { b },
        );
    let axes = [
        lx,
        ly.saturating_neg(),
        rx,
        ry.saturating_neg(),
        (u32::from(lt) * 32767 / 255) as i16,
        (u32::from(rt) * 32767 / 255) as i16,
    ];
    shell.pads.pads.retain(|p| mask & (1 << p.index) != 0);
    let brand = if name.contains("DualSense") || name.contains("DualShock") {
        PadBrand::PlayStation
    } else if name.contains("Nintendo") {
        PadBrand::Nintendo
    } else {
        PadBrand::Xbox
    };
    let entry = PadEntry {
        index: index as u8,
        key: key.clone(),
        name,
        brand,
        read_raw: Some(Arc::new(move || (raw, axes))),
    };
    if let Some(at) = shell.pads.pads.iter().position(|p| p.index == index as u8) {
        shell.pads.pads[at] = entry;
    } else {
        shell.pads.pads.push(entry);
    }
    let settings = shell
        .stream_settings
        .as_ref()
        .unwrap_or(&shell.launcher.settings);
    if !settings.controllers {
        return UiPadReport::default();
    }
    let report = shell
        .pads
        .mappings
        .get(&key)
        .cloned()
        .unwrap_or_default()
        .apply(raw, axes, settings.into());
    let one = pads::one_player(settings);
    UiPadReport {
        buttons: report.buttons,
        lt: report.lt,
        rt: report.rt,
        lx: report.ls.0,
        ly: report.ls.1,
        rx: report.rs.0,
        ry: report.rs.1,
        number: if one { 0 } else { index },
        mask: if one { 1 } else { mask },
    }
}
