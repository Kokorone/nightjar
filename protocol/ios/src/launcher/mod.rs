//! The original Nightjar launcher, rendered by the iOS Metal shell. No duplicate UI.
mod commands;
mod ffi;
mod hosts;
mod native;
mod operations;
mod overlay;
pub use ffi::*;

use egui::{Context, Event, RawInput};
use nightjar_core::http::{ClientIdentity, HostClient};
use nightjar_desktop_config::{
    config::{HostRecord, Store},
    pads_view::PadsView,
    stream_types::Display,
};
use nightjar_desktop_ui::{
    hosts_model::{Host, Hosts},
    ui::{Command, Launcher, Screen, View},
};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, mpsc},
    time::{Duration, Instant},
};

pub struct Shell {
    pub ctx: Context,
    pub launcher: Launcher,
    pub hosts: Hosts,
    store: Store,
    identity: Arc<ClientIdentity>,
    clients: HashMap<u64, Arc<HostClient>>,
    tx: mpsc::Sender<hosts::Answer>,
    rx: mpsc::Receiver<hosts::Answer>,
    events: Vec<Event>,
    vertex_scratch: Vec<ffi::UiVertex>,
    touch_pad: nightjar_policy::touch_pad::Deck,
    actions: Vec<Value>,
    pads: PadsView,
    last_poll: Instant,
    pub downloads: PathBuf,
    pub streaming: bool,
    pub current_host: Option<u64>,
    pub current_app: Option<i32>,
    pub menu_open: bool,
    center: nightjar_desktop_ui::ui::control_center::State,
    overlay_page: String,
    session_page: Option<nightjar_desktop_ui::session_page::Page>,
    stats: Value,
    applied_bitrate: Option<u32>,
    bitrate_draft: Option<u32>,
    bitrate_pending: bool,
    bitrate_error: Option<String>,
    stream_settings: Option<nightjar_desktop_config::config::Settings>,
    party: Option<nightjar_core::http::native_api::party_audio::PartyAudioState>,
    party_error: Option<String>,
    party_busy: bool,
    art_active: usize,
}

impl Shell {
    pub fn new(directory: PathBuf, display: Display) -> Result<Self, String> {
        let store = Store::at(directory.clone()).map_err(|e| e.to_string())?;
        // Keep the first IPA's identity and host certificate files, so upgrading
        // the signed app does not require pairing again.
        let loaded = nightjar_core::hosts::IdentityStore::open(&directory)
            .load_or_create(None, None, None)?;
        let identity = ClientIdentity::from_pem(
            loaded.unique_id,
            &loaded.certificate_pem,
            &loaded.private_key_pem,
        )
        .map_err(|e| e.to_string())?;
        let mut launcher = Launcher::new(
            store.settings(),
            store.profiles(),
            store.shortcuts(),
            display,
        );
        launcher.recents = store.recents();
        launcher.favourites = store.favourites();
        launcher.hidden_games = store.hidden_games();
        launcher.open_game = store.open_play().game;
        launcher.identity_ready = true;
        launcher.screen_keyboard = true;
        launcher.system_languages = vec!["en".into()];
        launcher.screen = Screen::Home;
        let mut hosts = Hosts::without_discovery(store.hosts(), Arc::new(|| {}));
        hosts.has_identity = true;
        hosts.discovering = true;
        let (tx, rx) = mpsc::channel();
        let downloads = directory.join("Downloads");
        std::fs::create_dir_all(&downloads).map_err(|e| e.to_string())?;
        nightjar_desktop_ui::platform_hooks::register(
            nightjar_desktop_ui::platform_hooks::PlatformHooks {
                pyrowave_probe: |_, _, _| {
                    Some(Err(
                        "PyroWave needs an iOS GPU decoder; use HEVC or H.264 on this build."
                            .into(),
                    ))
                },
                offers_714: || false,
                self_update_checks: || false,
                video_driver: || "iOS Metal / VideoToolbox".into(),
                ..Default::default()
            },
        );
        nightjar_desktop_ui::platform_hooks::register_supported_settings(|key| {
            matches!(
                key,
                "width"
                    | "height"
                    | "native_scale"
                    | "fps"
                    | "bitrate_kbps"
                    | "codec"
                    | "hdr"
                    | "sdr_10bit"
                    | "audio"
                    | "play_audio_on_host"
                    | "mute_audio"
                    | "video_scaling"
                    | "overlay"
                    | "mouse_mode"
                    | "mouse_speed"
                    | "controllers"
                    | "multi_controller"
                    | "swap_face_buttons"
                    | "back_as_guide"
                    | "deadzone"
                    | "stick_outer_deadzone"
                    | "trigger_deadzone"
                    | "microphone"
                    | "network_grace_ms"
                    | "network_priority"
                    | "auto_reconnect"
                    | "virtual_display"
                    | "home_layout"
                    | "home_group"
                    | "home_card_size"
                    | "home_sort"
                    | "home_order"
                    | "ui_zoom"
                    | "high_contrast"
                    | "theme"
                    | "reduce_motion"
                    | "language"
                    | "input_only_any_host"
                    | "shortcuts"
                    | "controllers_page"
                    | "help"
                    | "about"
                    | "report_problem"
                    | "open_logs"
            )
        });
        let mut shell = Self {
            ctx: Context::default(),
            launcher,
            hosts,
            store,
            identity: Arc::new(identity),
            clients: HashMap::new(),
            tx,
            rx,
            events: Vec::new(),
            vertex_scratch: Vec::new(),
            touch_pad: Default::default(),
            actions: vec![json!({"action":"discover"})],
            pads: PadsView::default(),
            last_poll: Instant::now() - Duration::from_secs(30),
            downloads,
            streaming: false,
            current_host: None,
            current_app: None,
            menu_open: false,
            center: Default::default(),
            overlay_page: String::new(),
            session_page: None,
            stats: json!({}),
            applied_bitrate: None,
            bitrate_draft: None,
            bitrate_pending: false,
            bitrate_error: None,
            stream_settings: None,
            party: None,
            party_error: None,
            party_busy: false,
            art_active: 0,
        };
        shell.pads.mappings = shell.store.controller_mappings();
        for id in shell.hosts.list.iter().map(|h| h.id).collect::<Vec<_>>() {
            shell.refresh(id);
        }
        Ok(shell)
    }

    fn save_hosts(&self) {
        let _ = self.store.save_hosts(
            &self
                .hosts
                .list
                .iter()
                .map(|h| h.record.clone())
                .collect::<Vec<_>>(),
        );
    }
    fn client(&mut self, id: u64) -> Result<Arc<HostClient>, String> {
        if let Some(client) = self.clients.get(&id) {
            return Ok(client.clone());
        }
        let h = self.hosts.get(id).ok_or("PC not found")?;
        let port = if h.record.http_port == 0 {
            47989
        } else {
            h.record.http_port
        };
        let mut client = HostClient::new(h.connect_address(), port, self.identity.clone())
            .map_err(|e| e.to_string())?
            .with_device_name("Nightjar iOS");
        let saved = h.record.server_certificate.clone().or_else(|| {
            std::fs::read_to_string(crate::requests::pin_path(
                self.store.dir(),
                &h.record.address,
                port,
            ))
            .ok()
        });
        if let Some(pem) = saved {
            client = client
                .with_server_certificate_pem(&pem)
                .map_err(|e| e.to_string())?;
        }
        if h.record.https_port != 0 {
            client.set_https_port(h.record.https_port);
        }
        let client = Arc::new(client);
        self.clients.insert(id, client.clone());
        Ok(client)
    }

    pub fn add_host(&mut self, address: String, port: u16, name: String) {
        if let Some(h) = self.hosts.list.iter().find(|h| {
            h.record.address == address && (h.record.http_port == port || h.record.http_port == 0)
        }) {
            self.refresh(h.id);
            return;
        }
        let id = self.hosts.list.iter().map(|h| h.id).max().unwrap_or(0) + 1;
        self.hosts.list.push(Host::new(
            id,
            HostRecord {
                name,
                address,
                http_port: port,
                manual: true,
                ..Default::default()
            },
        ));
        self.save_hosts();
        self.refresh(id);
    }

    pub fn input(&mut self, value: Value) {
        let pos = egui::pos2(
            value["x"].as_f64().unwrap_or(0.0) as f32,
            value["y"].as_f64().unwrap_or(0.0) as f32,
        ) / self.ctx.zoom_factor();
        match value["type"].as_str().unwrap_or("") {
            "pointer" => {
                self.events.push(Event::PointerMoved(pos));
                if let Some(down) = value["down"].as_bool() {
                    self.events.push(Event::PointerButton {
                        pos,
                        button: egui::PointerButton::Primary,
                        pressed: down,
                        modifiers: egui::Modifiers::NONE,
                    });
                }
                if let Some(phase) = value["phase"].as_str() {
                    let phase = match phase {
                        "start" => egui::TouchPhase::Start,
                        "end" => egui::TouchPhase::End,
                        "cancel" => egui::TouchPhase::Cancel,
                        _ => egui::TouchPhase::Move,
                    };
                    self.events.push(Event::Touch {
                        device_id: egui::TouchDeviceId(1),
                        id: egui::TouchId(1),
                        phase,
                        pos,
                        force: None,
                    });
                    // A lifted finger is not a mouse parked at its last position. Keeping
                    // it there makes the next touch's initial jump look like a drag.
                    if matches!(phase, egui::TouchPhase::End | egui::TouchPhase::Cancel) {
                        self.events.push(Event::PointerGone);
                    }
                }
            }
            "text" => self
                .events
                .push(Event::Text(value["text"].as_str().unwrap_or("").into())),
            "key" => {
                let key = match value["key"].as_str().unwrap_or("") {
                    "up" => egui::Key::ArrowUp,
                    "down" => egui::Key::ArrowDown,
                    "left" => egui::Key::ArrowLeft,
                    "right" => egui::Key::ArrowRight,
                    "enter" => egui::Key::Enter,
                    "backspace" => egui::Key::Backspace,
                    _ => egui::Key::Escape,
                };
                self.events
                    .extend(self.launcher.controller_key(&self.ctx, key));
            }
            "tab" => {
                if self.streaming {
                    self.center
                        .request_step(value["forward"].as_bool().unwrap_or(true));
                    return;
                }
                let mut commands = Vec::new();
                self.launcher.step_destination(
                    &self.ctx,
                    value["forward"].as_bool().unwrap_or(true),
                    &mut commands,
                );
                for c in commands {
                    self.command(c);
                }
            }
            "entry" => self.command(Command::AddHost(
                value["address"].as_str().unwrap_or("").into(),
            )),
            "host" => self.add_host(
                value["address"].as_str().unwrap_or("").into(),
                value["port"].as_u64().unwrap_or(47989) as u16,
                value["name"].as_str().unwrap_or("PC").into(),
            ),
            "languages" => {
                self.launcher.system_languages = value["values"]
                    .as_array()
                    .map(|a| {
                        a.iter()
                            .filter_map(|v| v.as_str().map(str::to_owned))
                            .collect()
                    })
                    .unwrap_or_default()
            }
            "appearance" => self.launcher.system_light = value["light"].as_bool().unwrap_or(false),
            "display" => {
                self.launcher.display = Display {
                    width: value["width"].as_u64().unwrap_or(1920) as u32,
                    height: value["height"].as_u64().unwrap_or(1080) as u32,
                    refresh_hz: value["hz"].as_f64().unwrap_or(60.0) as f32,
                    refresh_reported: true,
                };
                self.launcher.hdr_display = value["hdr"].as_bool().unwrap_or(false);
            }
            "stream" => {
                self.streaming = value["running"].as_bool().unwrap_or(false);
                self.close_menu();
                self.stats = json!({});
                self.applied_bitrate = None;
                self.bitrate_draft = None;
                self.bitrate_pending = false;
                self.bitrate_error = None;
                if let Some(error) = value["error"].as_str() {
                    self.launcher.message("Stream ended", error);
                }
                if !self.streaming
                    && let Some(id) = self.current_host
                {
                    self.refresh(id);
                }
            }
            "menu" => {
                if self.menu_open {
                    self.close_menu();
                } else {
                    self.menu_open = true;
                }
            }
            "bitrate_result" => {
                self.bitrate_pending = false;
                self.bitrate_draft = None;
                self.bitrate_error = value["error"].as_str().map(str::to_owned);
                if let Some(kbps) = value["kbps"]
                    .as_u64()
                    .filter(|v| (1..=2_000_000).contains(v))
                {
                    self.applied_bitrate = Some(kbps as u32);
                }
            }
            "stats" => self.stats = value,
            "files" => {
                if let Some(page) = &mut self.launcher.files.page {
                    page.send(
                        value["paths"]
                            .as_array()
                            .map(|a| {
                                a.iter()
                                    .filter_map(|v| v.as_str().map(PathBuf::from))
                                    .collect()
                            })
                            .unwrap_or_default(),
                    );
                }
            }
            "folder_file" => {
                let host = value["host"].as_u64().unwrap_or(0);
                if let (Some(at), Some(path)) = (
                    self.launcher
                        .folders
                        .state_for(host)
                        .map(|o| o.place.clone()),
                    value["paths"][0].as_str(),
                ) {
                    self.launcher.folders.upload(host, &at, PathBuf::from(path));
                }
            }
            "downloads" => {
                if let Some(dir) = value["directory"].as_str() {
                    self.downloads = PathBuf::from(dir);
                }
            }
            "settings" => self.launcher.open_settings(),
            "shortcuts" => self.launcher.go(Screen::Shortcuts),
            "message" => self.launcher.message(
                value["title"].as_str().unwrap_or("Nightjar"),
                value["body"].as_str().unwrap_or(""),
            ),
            _ => {}
        }
    }

    pub fn frame(
        &mut self,
        width: f32,
        height: f32,
        scale: f32,
        time: f64,
    ) -> (egui::FullOutput, Value) {
        self.pump();
        if !cfg!(feature = "ui-capture")
            && !self.streaming
            && self.last_poll.elapsed() > Duration::from_secs(15)
        {
            self.last_poll = Instant::now();
            for id in self.hosts.list.iter().map(|h| h.id).collect::<Vec<_>>() {
                self.refresh(id);
            }
        }
        let mut input = RawInput {
            screen_rect: Some(egui::Rect::from_min_size(
                egui::Pos2::ZERO,
                egui::vec2(width, height) / self.ctx.zoom_factor(),
            )),
            time: Some(time),
            events: std::mem::take(&mut self.events),
            ..Default::default()
        };
        if let Some(view) = input.viewports.get_mut(&egui::ViewportId::ROOT) {
            view.native_pixels_per_point = Some(scale);
            view.inner_rect = input.screen_rect;
        }
        let ctx = self.ctx.clone();
        let mut commands = Vec::new();
        let output = ctx.run_ui(input, |root| {
            if self.streaming {
                self.overlay(root);
            } else {
                nightjar_desktop_ui::theme::set_over_video(&ctx, false);
                egui::CentralPanel::default()
                    .frame(egui::Frame::NONE)
                    .show(root, |ui| {
                        commands = self.launcher.ui(
                            ui,
                            View {
                                hosts: &self.hosts,
                                pads: &self.pads,
                                connecting: None,
                                waking: None,
                            },
                        );
                    });
            }
        });
        for command in commands {
            self.command(command);
        }
        let copied = output
            .platform_output
            .commands
            .iter()
            .filter_map(|c| match c {
                egui::OutputCommand::CopyText(t) => Some(t.clone()),
                _ => None,
            })
            .next_back();
        let urls: Vec<_> = output
            .platform_output
            .commands
            .iter()
            .filter_map(|c| match c {
                egui::OutputCommand::OpenUrl(url) => Some(url.url.clone()),
                _ => None,
            })
            .collect();
        let reply = json!({"actions":std::mem::take(&mut self.actions),"keyboard":ctx.text_edit_focused(),"copy":copied,"urls":urls,"menu":self.menu_open,"overlay":self.launcher.settings.overlay,"streaming":self.streaming});
        (output, reply)
    }
}
