use super::*;
use nightjar_core::http::Feature;
use nightjar_desktop_ui::{
    glyphs::Icon,
    input_source::InputSource,
    menu_style, session_page, session_ui,
    stream_menu::{self, Chosen, Leave},
    theme,
    ui::{control_center as center, control_center_cards as cards},
};
use nightjar_policy::control_center::{Gates, Surface};
impl Shell {
    pub(super) fn back_to_controls(&mut self) {
        self.overlay_page.clear();
        self.session_page = None;
    }
    pub(super) fn close_menu(&mut self) {
        self.menu_open = false;
        self.back_to_controls();
        self.center.closed();
        nightjar_desktop_ui::stream_overlay_widgets::take_pending_bitrate_slider(&self.ctx);
        if !self.bitrate_pending {
            self.bitrate_draft = None;
        }
    }
    pub(super) fn has(&self, feature: Feature) -> bool {
        self.current_host
            .and_then(|id| self.hosts.get(id))
            .and_then(|h| h.info.as_ref())
            .is_some_and(|i| i.capabilities.has(feature))
    }
    pub(super) fn overlay(&mut self, root: &mut egui::Ui) {
        let ctx = root.ctx().clone();
        theme::set_over_video(&ctx, true);
        if ctx.input(|i| i.key_pressed(egui::Key::Escape)) {
            if !self.overlay_page.is_empty() {
                self.back_to_controls();
            } else {
                self.close_menu();
            }
        }
        if self.launcher.settings.overlay {
            egui::Area::new(egui::Id::unique("stream-hud"))
                .fixed_pos(egui::pos2(12.0, 12.0))
                .show(&ctx, |ui| {
                    egui::Frame::new()
                        .fill(egui::Color32::from_black_alpha(180))
                        .corner_radius(8)
                        .inner_margin(8)
                        .show(ui, |ui| {
                            ui.label(
                                egui::RichText::new(format!(
                                    "{} fps · {} ms · {}",
                                    self.stats["fps"].as_u64().unwrap_or(0),
                                    self.stats["rtt_ms"].as_u64().unwrap_or(0),
                                    self.stats["codec"].as_str().unwrap_or("VideoToolbox")
                                ))
                                .color(egui::Color32::WHITE),
                            );
                        });
                });
        }
        if !self.menu_open {
            self.close_menu();
            return;
        }
        let available = stream_menu::Available {
            overlay: self.launcher.settings.overlay,
            shortcuts: true,
            microphone: self.stats["microphone_available"]
                .as_bool()
                .unwrap_or(false)
                .then_some(self.launcher.settings.microphone),
            quality: true,
            clipboard: self.has(Feature::Clipboard),
            session: self.has(Feature::NativeApi),
            controller_settings: true,
            suspend: self.has(Feature::QuickSuspend).then_some(false),
            dvr: self.has(Feature::StreamDvr).then_some(false),
            party_audio: self.has(Feature::PartyAudio),
            exits: vec![session_page::HostExit::QuitApp],
            ..Default::default()
        };
        let gates = Gates {
            quick_suspend: available.suspend.is_some(),
            stream_dvr: available.dvr.is_some(),
            party_audio: available.party_audio,
            ..Default::default()
        };
        let mut buttons = nightjar_policy::stream_menu::Buttons::default();
        buttons.insert(
            nightjar_policy::stream_menu::Hotkey::Lb,
            nightjar_policy::stream_menu::NO_TILE.into(),
        );
        buttons.insert(
            nightjar_policy::stream_menu::Hotkey::Rb,
            nightjar_policy::stream_menu::NO_TILE.into(),
        );
        let mut dock = stream_menu::dock(
            &available,
            self.launcher.shortcuts.data.len(),
            &buttons,
            &gates,
        );
        // Native client audio is available even when the PC has no audio extension.
        if dock
            .page(nightjar_policy::control_center::Module::Audio)
            .is_none()
        {
            dock.pages.push(nightjar_policy::control_center::Page {
                module: nightjar_policy::control_center::Module::Audio,
                cards: Vec::new(),
                rows: vec!["client_mute"],
            });
        }
        let title = self
            .current_host
            .and_then(|id| self.hosts.get(id))
            .and_then(|h| {
                if let nightjar_desktop_ui::hosts_model::Apps::Loaded(a) = &h.apps {
                    a.iter()
                        .find(|a| Some(a.id) == self.current_app)
                        .map(|a| a.name.clone())
                } else {
                    None
                }
            })
            .unwrap_or_else(|| "Nightjar".into());
        let line = format!(
            "{} FPS · {} ms · {}",
            self.stats["fps"].as_u64().unwrap_or(0),
            self.stats["rtt_ms"].as_u64().unwrap_or(0),
            self.stats["codec"].as_str().unwrap_or("Stream")
        );
        let sub_page = self.overlay_page.clone();
        let frame = center::Frame {
            title: if sub_page.is_empty() {
                &title
            } else {
                &sub_page
            },
            line: &line,
            telemetry_dot: Some([69, 224, 160]),
            surface: Surface::Baked,
            input: InputSource::None,
            sub_page: !sub_page.is_empty(),
        };
        let mut state = std::mem::take(&mut self.center);
        let (mut chosen, mut leave, mut shortcut) = (None, None, None);
        let mut back = false;
        let shown = center::show(
            &ctx,
            &mut state,
            &dock,
            &frame,
            |ui, tab| {
                if sub_page == "Party audio" {
                    let edits = nightjar_desktop_ui::ui::party_audio::show(
                        ui,
                        self.party.as_ref(),
                        self.party_busy,
                        self.party_error.as_deref(),
                        false,
                    );
                    for edit in edits {
                        use nightjar_desktop_ui::ui::party_audio::Action;
                        let write = match edit {
                            Action::SetOwnMix {
                                game_volume_pct,
                                voice_volume_pct,
                                ducking,
                                muted,
                                ..
                            } => {
                                json!({
                                    "own_mix":{
                                        "game_volume_pct":game_volume_pct,"voice_volume_pct":voice_volume_pct,"ducking":ducking,"muted":muted}
                                }
                                )
                            }
                            Action::SetGuestSlot {
                                slot_id,
                                muted_for_me,
                                volume_pct,
                                pan,
                                ..
                            } => {
                                json!({
                                    "slot_updates":[{
                                        "slot_id":slot_id,"muted_for_me":muted_for_me,"volume_pct":volume_pct,"pan":pan}
                                    ]}
                                )
                            }
                            Action::SetHostOutput { couch_mirror } => {
                                json!({
                                    "host_output_mode":if couch_mirror{
                                        "couch_mirror"}
                                    else{
                                        "remote_only"}
                                }
                                )
                            }
                        };
                        self.party(Some(write));
                    }
                    if menu_style::button(ui, "Refresh").clicked() {
                        self.party(None);
                    }
                    return;
                }
                if let Some(page) = &mut self.session_page {
                    match session_ui::show(
                        ui,
                        page,
                        &[],
                        session_page::Hints {
                            launch: true,
                            host_control: false,
                        },
                    ) {
                        session_ui::Outcome::Resume => self.close_menu(),
                        session_ui::Outcome::Back => {
                            self.back_to_controls();
                        }
                        session_ui::Outcome::Disconnect | session_ui::Outcome::Leave => {
                            self.actions.push(json!({
                                "action":"disconnect"}
                            ))
                        }
                        session_ui::Outcome::HostMenu => {
                            if let Some(id) = self.current_host {
                                self.task(id, |c| {
                                    c.couch_menu(true)
                                        .map(|_| String::new())
                                        .map_err(|e| e.to_string())
                                });
                            }
                            self.close_menu();
                        }
                        _ => {}
                    }
                    return;
                }
                if sub_page == "Shortcuts" {
                    if let Some(stream_menu::ShortcutChoice::Send(s)) =
                        stream_menu::shortcuts_page(ui, &self.launcher.shortcuts, false)
                    {
                        shortcut = Some(s.keys);
                    }
                    return;
                }
                chosen =
                    stream_menu::tab_cards(ui, &dock, tab, &self.launcher.shortcuts, None, false);
                ui.add_space(cards::GAP);
                if matches!(tab, center::DrawerTab::Quick | center::DrawerTab::Picture) {
                    cards::wide(ui, Icon::Gauge, "Bitrate", None, |ui| self.bitrate(ui));
                    if tab == center::DrawerTab::Quick {
                        if menu_style::action(ui, Icon::Keyboard, "PC keyboard", None).clicked() {
                            self.actions.push(json!({
                                "action":"keyboard"}
                            ));
                            self.close_menu();
                        }
                        if menu_style::action(ui, Icon::Controller, "On-screen controller", None)
                            .clicked()
                        {
                            self.actions.push(json!({
                                "action":"touch_controls"}
                            ));
                            self.close_menu();
                        }
                        if menu_style::action(ui, Icon::Sliders, "Edit on-screen controls", None)
                            .clicked()
                        {
                            self.actions.push(json!({"action":"edit_touch_controls"}));
                            self.close_menu();
                        }
                    } else {
                        if menu_style::action(ui, Icon::Screen, "Video fit / fill", None).clicked()
                        {
                            self.actions.push(json!({
                                "action":"video_fit"}
                            ));
                        }
                        menu_style::note(
                            ui,
                            "Resolution, HDR and codec changes apply on the next stream.",
                        );
                    }
                }
                if tab == center::DrawerTab::Audio
                    && menu_style::switch(
                        ui,
                        Icon::Speaker,
                        "Mute game audio",
                        &mut self.launcher.settings.mute_audio,
                    )
                    .changed()
                {
                    self.actions.push(json!({
                        "action":"mute","value":self.launcher.settings.mute_audio}
                    ));
                    let _ = self.store.save_settings(&self.launcher.settings);
                }
                if tab == center::DrawerTab::ControlsPc
                    && self.has(Feature::QuickSuspend)
                    && menu_style::action(ui, Icon::Play, "Resume suspended game", None).clicked()
                    && let Some(host) = self.current_host
                {
                    self.task(host, |c| {
                        c.resume_game()
                            .map(|s| {
                                s.message
                                    .unwrap_or_else(|| format!("Game state: {:?}", s.state))
                            })
                            .map_err(|e| e.to_string())
                    });
                }
            },
            |ui| {
                if !sub_page.is_empty()
                    && menu_style::action(ui, Icon::Back, "Back to controls", None).clicked()
                {
                    back = true;
                }
                leave = stream_menu::dock_footer(ui, &dock, None);
            },
        );
        self.center = state;
        if back {
            self.back_to_controls();
        }
        if shown.scrim_clicked {
            self.close_menu();
        }
        if self.overlay_page.is_empty() {
            self.session_page = None;
        }
        if let Some(keys) = shortcut {
            self.actions.push(json!({
                "action":"shortcut","keys":keys}
            ));
        }
        if let Some(chosen) = chosen {
            match chosen {
                Chosen::Shortcut(n)=>{
                    if let Some(s)=self.launcher.shortcuts.data.get(n){
                        self.actions.push(json!({
                            "action":"shortcut","keys":s.keys}
                        ));
                    }
                }
                ,
                Chosen::Add=>self.actions.push(json!({
                    "action":"disconnect_shortcuts"}
                )),
                Chosen::Tile(id)=>match id {
                    "overlay"=>{
                        self.launcher.settings.overlay = !self.launcher.settings.overlay;
                        let _=self.store.save_settings(&self.launcher.settings);
                    }
                    ,
                    "microphone"=>{
                        self.launcher.settings.microphone = !self.launcher.settings.microphone;
                        self.actions.push(json!({
                            "action":"microphone","enabled":self.launcher.settings.microphone}
                        ));
                    }
                    ,
                    "shortcuts"=>self.overlay_page="Shortcuts".into(),
                    "native_page"=>{
                        if let Some(id)=self.current_host && let Ok(c)=self.client(id){
                            self.session_page=Some(session_page::Page::open(move||Ok(native::Api(c.detached())),Arc::new(||{
                            }
                            )));
                            self.overlay_page="Session and graphics".into();
                        }
                    }
                    ,
                    "picture"=>self.center.tab=center::DrawerTab::Picture,
                    "bitrate"=>{
                    }
                    ,
                    "clipboard_send"|"clipboard_receive"|"reconnect"=>self.actions.push(json!({
                        "action":id}
                    )),
                    "controller_settings"=>self.actions.push(json!({
                        "action":"disconnect_settings"}
                    )),
                    "export_statistics"=>self.actions.push(json!({
                        "action":"share_diagnostics"}
                    )),
                    "party_audio"=>{
                        self.overlay_page="Party audio".into();
                        self.party(None);
                    }
                    ,
                    "suspend_game"|"resume_game"=>{
                        if let Some(host)=self.current_host{
                            let resume=id=="resume_game";
                            self.task(host,move|c|{
                                let s=if resume{
                                    c.resume_game()}
                                else{
                                    c.suspend_game()}
                                .map_err(|e|e.to_string())?;
                                Ok(format!("Game state: {:?}",s))}
                            );
                        }
                    }
                    ,
                    "save_clip"=>{
                        if let Some(host)=self.current_host{
                            self.task(host,|c|c.save_dvr_clip(None).map(|s|format!("Clip saved on PC: {s:?}")).map_err(|e|e.to_string()));
                        }
                    }
                    ,
                    "record"=>{
                        if let Some(host)=self.current_host{
                            self.task(host,|c|{
                                use nightjar_core::http::native_api::dvr::RecordAction;
                                let status=c.dvr_status().map_err(|e|e.to_string())?;
                                let action=if status.recording{
                                    RecordAction::Stop}
                                else{
                                    RecordAction::Start}
                                ;
                                c.dvr_record(action).map(|s|format!("Recording: {s:?}")).map_err(|e|e.to_string())}
                            );
                        }
                    }
                    ,
                    "help"=>self.actions.push(json!({
                        "action":"url","url":"https://github.com/Kokorone/nightjar/blob/ios-port/ios/README.md"}
                    )),
                    _=>{
                    }
                }
            }
        }
        if let Some(leave) = leave {
            match leave {
                Leave::Close => {
                    self.close_menu();
                }
                Leave::Disconnect => self.actions.push(json!({
                    "action":"disconnect"}
                )),
                Leave::Exit(_) => self.actions.push(json!({
                    "action":"quit_game"}
                )),
            }
        }
    }
    pub(super) fn stream_bitrate_kbps(&self) -> u32 {
        self.applied_bitrate
            .or_else(|| {
                self.stats["kbps"]
                    .as_u64()
                    .filter(|v| (1..=2_000_000).contains(v))
                    .map(|v| v as u32)
            })
            .unwrap_or_else(|| {
                nightjar_desktop_config::stream_types::stream_mode(
                    self.stream_settings
                        .as_ref()
                        .unwrap_or(&self.launcher.settings),
                    self.launcher.display,
                )
                .3
            })
    }
    fn bitrate(&mut self, ui: &mut egui::Ui) {
        let mut kbps = self
            .bitrate_draft
            .unwrap_or_else(|| self.stream_bitrate_kbps());
        let before = kbps;
        let supported = self.has(Feature::RuntimeBitrate);
        let commit = nightjar_desktop_ui::stream_overlay_widgets::bitrate_slider_bar(
            ui,
            &mut kbps,
            supported && !self.bitrate_pending,
        );
        if kbps != before {
            self.bitrate_draft = Some(kbps);
            self.bitrate_error = None;
        }
        if commit {
            self.bitrate_pending = true;
            self.actions.push(json!({"action":"bitrate","kbps":kbps}));
        }
        menu_style::note(
            ui,
            "Target bitrate; actual network traffic varies with the picture and protocol overhead.",
        );
        if !supported {
            menu_style::note(
                ui,
                "This PC cannot change bitrate during a stream. Set it in Video settings, then reconnect.",
            );
        } else if self.bitrate_pending {
            menu_style::note(ui, "Applying bitrate…");
        } else {
            menu_style::note(
                ui,
                "Changes here apply to this stream. Saved automatic and profile settings stay in effect for the next connection.",
            );
        }
        if let Some(error) = &self.bitrate_error {
            menu_style::note(ui, error);
        }
    }
}
