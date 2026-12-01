use nightjar_desktop_config::stream_types::Display;
use nightjar_desktop_ui::{shot::Canvas, ui::Screen};
use nightjar_ios::launcher::Shell;
fn main() {
    let directory = std::path::PathBuf::from(
        std::env::args()
            .nth(1)
            .unwrap_or_else(|| "ios-captures".into()),
    );
    std::fs::create_dir_all(&directory).unwrap();
    for (label, w, h, screen) in [
        ("home", 1200, 800, Screen::Home),
        ("settings", 1200, 800, Screen::Settings),
        ("phone", 430, 900, Screen::Home),
        ("phone-settings", 430, 900, Screen::Settings),
        ("control-center", 900, 430, Screen::Home),
    ] {
        let mut shell = Shell::new(
            directory.join(format!("state-{label}")),
            Display {
                width: 1920,
                height: 1080,
                refresh_hz: 120.0,
                refresh_reported: true,
            },
        )
        .unwrap();
        shell.hosts = nightjar_desktop_ui::hosts_model::Hosts::without_discovery(
            nightjar_desktop_ui::ui::demo::records(),
            std::sync::Arc::new(|| {}),
        );
        nightjar_desktop_ui::ui::demo::fill(&mut shell.hosts, &mut shell.launcher, &shell.ctx);
        shell.launcher.screen = screen;
        let mut canvas = Canvas::new(w, h);
        if label == "control-center" {
            let (mut warm,_) = shell.frame(w as f32,h as f32,1.0,0.0);
            canvas.update_textures(&warm.textures_delta);
            warm.textures_delta.clear();
            shell.streaming = true;
            shell.menu_open = true;
            shell.input(serde_json::json!({"type":"stats","fps":120,"rtt_ms":4,"codec":"HEVC"}));
        }
        for frame in 0..3 {
            let (mut out, _) = shell.frame(w as f32, h as f32, 1.0, frame as f64 / 30.0);
            canvas.update_textures(&out.textures_delta);
            out.textures_delta.clear();
            let shapes = shell.ctx.tessellate(out.shapes, out.pixels_per_point);
            canvas.paint(&shapes, out.pixels_per_point);
        }
        canvas.save(&directory.join(format!("{label}.png")));
    }
}
