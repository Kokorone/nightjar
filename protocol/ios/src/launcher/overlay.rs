use super::*;
use nightjar_desktop_ui::{theme, ui::control_center_cards};

impl Shell {
    pub(super) fn overlay(&mut self, root: &mut egui::Ui) {
        let ctx = root.ctx().clone();
        theme::set_over_video(&ctx, true);
        if ctx.input(|i| i.key_pressed(egui::Key::Escape)) {
            self.menu_open = !self.menu_open;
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
            return;
        }
        let rect = ctx.content_rect();
        let size = egui::vec2(rect.width().min(440.0), rect.height().min(650.0));
        egui::Window::new("Control Center").id(egui::Id::unique("ios-control-center")).title_bar(false).resizable(false).collapsible(false)
            .fixed_pos(egui::pos2(rect.right()-size.x,rect.bottom()-size.y)).fixed_size(size)
            .frame(egui::Frame::new().fill(egui::Color32::from_rgba_unmultiplied(12,11,16,248)).stroke(egui::Stroke::new(1.0,egui::Color32::from_rgb(65,56,65))).corner_radius(24).inner_margin(18))
            .show(&ctx,|ui|{
                ui.heading("Control Center");ui.label(format!("{} · {} fps · {} ms",self.stats["codec"].as_str().unwrap_or("Stream"),self.stats["fps"].as_u64().unwrap_or(0),self.stats["rtt_ms"].as_u64().unwrap_or(0)));
                ui.add_space(12.0);
                ui.horizontal(|ui|{for (i,label) in ["Quick","Picture","Audio","Controls & PC"].iter().enumerate(){if ui.selectable_label(self.overlay_tab==i,*label).clicked(){self.overlay_tab=i;}}});
                ui.separator();
                egui::ScrollArea::vertical().max_height((size.y-180.0).max(120.0)).show(ui,|ui|{
                    match self.overlay_tab {
                        0=>{
                            if ui.checkbox(&mut self.launcher.settings.overlay,"Performance overlay").changed(){let _=self.store.save_settings(&self.launcher.settings);}
                            if ui.button("PC keyboard").clicked(){self.actions.push(json!({"action":"keyboard"}));}
                            if ui.button("On-screen controller").clicked(){self.actions.push(json!({"action":"touch_controls"}));}
                            self.bitrate(ui);
                        }
                        1=>{
                            self.bitrate(ui);ui.label("Resolution, codec and HDR changes apply when reconnecting.");
                            if ui.button("Reconnect with saved settings").clicked(){self.actions.push(json!({"action":"reconnect"}));}
                            if ui.button("Video fit / fill").clicked(){self.actions.push(json!({"action":"video_fit"}));}
                            if ui.button("Export stream statistics").clicked(){self.actions.push(json!({"action":"share_diagnostics"}));}
                        }
                        2=>{
                            if ui.checkbox(&mut self.launcher.settings.mute_audio,"Mute audio").changed(){self.actions.push(json!({"action":"mute","value":self.launcher.settings.mute_audio}));}
                            if ui.button("Microphone").clicked(){self.actions.push(json!({"action":"microphone"}));}
                            ui.label("Game audio uses the selected stereo or surround layout.");
                        }
                        _=>{
                            if ui.button("Send clipboard to PC").clicked(){self.actions.push(json!({"action":"clipboard_send"}));}
                            if ui.button("Copy clipboard from PC").clicked(){self.actions.push(json!({"action":"clipboard_receive"}));}
                            if ui.button("Send files").clicked(){self.actions.push(json!({"action":"choose_files"}));}
                            if ui.button("Controller settings").clicked(){self.actions.push(json!({"action":"disconnect_settings"}));}
                            if let Some(id)=self.current_host {
                                let native=self.hosts.get(id).and_then(|h|h.info.as_ref()).is_some_and(|i|i.capabilities.has(nightjar_core::http::Feature::NativeApi));
                                if native {
                                    for (label,operation) in [("Suspend game","suspend"),("Resume game","resume_game"),("Save clip","save_clip"),("Guests & invitations","guests"),("Couch Party Audio","party_audio"),("Session & graphics","session")]{
                                        if ui.button(label).clicked(){self.actions.push(json!({"action":"host_panel","panel":operation}));}
                                    }
                                }
                            }
                        }
                    }
                });
                ui.separator();
                if ui.add(egui::Button::new(egui::RichText::new("Return to stream").color(egui::Color32::WHITE)).fill(control_center_cards::ruby_fill()).min_size(egui::vec2(ui.available_width(),40.0))).clicked(){self.menu_open=false;}
                ui.horizontal(|ui|{
                    if ui.button("Disconnect").clicked(){self.actions.push(json!({"action":"disconnect"}));}
                    if ui.add(egui::Button::new(egui::RichText::new("Quit game").color(egui::Color32::from_rgb(255,150,160)))).clicked(){self.actions.push(json!({"action":"quit_game"}));}
                });
            });
    }
    fn bitrate(&mut self, ui: &mut egui::Ui) {
        let mut mbps = self.launcher.settings.bitrate_kbps.max(1000) / 1000;
        if ui
            .add(egui::Slider::new(&mut mbps, 1..=200).text("Mbps"))
            .drag_stopped()
        {
            self.launcher.settings.bitrate_kbps = mbps * 1000;
            let _ = self.store.save_settings(&self.launcher.settings);
            self.actions
                .push(json!({"action":"bitrate","kbps":mbps*1000}));
        }
    }
}
