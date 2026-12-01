use super::*;
use std::ffi::{CStr, c_char, c_void};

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
        && let Ok(value) = serde_json::from_slice(unsafe { CStr::from_ptr(event) }.to_bytes()) {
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
            let vertices: Vec<_> = mesh
                .vertices
                .iter()
                .map(|v| UiVertex {
                    x: v.pos.x * factor,
                    y: v.pos.y * factor,
                    u: v.uv.x,
                    v: v.uv.y,
                    color: v.color.to_array(),
                })
                .collect();
            let c = primitive.clip_rect;
            (callbacks.mesh)(
                callbacks.context,
                texture_id(mesh.texture_id),
                vertices.as_ptr(),
                vertices.len(),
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
