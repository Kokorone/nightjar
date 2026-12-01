use super::*;
use nightjar_core::http::{
    App, Feature, InfoPath, NativeCapabilities, NativeLibrary, PairResult, ServerInfo,
};
use nightjar_desktop_ui::hosts_model::{Apps, Art, Reach};

pub(super) enum Answer {
    Refresh(u64, Result<Box<Snapshot>, String>),
    Pair(u64, Result<String, String>),
    Art(u64, i32, String, Result<Vec<u8>, String>),
    Done(u64, Result<String, String>),
    Command(Result<Box<Command>, String>),
    Party(Result<Box<nightjar_core::http::native_api::party_audio::PartyAudioState>, String>),
    Sleep(
        u64,
        u64,
        String,
        bool,
        Result<nightjar_desktop_ui::hosts_model::SleepStep, String>,
    ),
    Power(
        u64,
        u64,
        String,
        nightjar_core::http::PcPower,
        bool,
        Result<nightjar_desktop_ui::hosts_model::PcPowerStep, String>,
    ),
}
pub(super) struct Snapshot {
    pub info: ServerInfo,
    pub apps: Option<Vec<App>>,
    pub native: Option<NativeCapabilities>,
    pub library: Option<NativeLibrary>,
    pub session: Option<nightjar_core::http::native_api::session::Session>,
}

impl Shell {
    pub(super) fn refresh(&mut self, id: u64) {
        if self.hosts.get(id).is_none_or(|h| h.checking) {
            return;
        }
        let client = match self.client(id) {
            Ok(c) => c,
            Err(e) => {
                self.launcher.message("PC connection", e);
                return;
            }
        };
        if let Some(h) = self.hosts.get_mut(id) {
            h.checking = true;
        }
        let tx = self.tx.clone();
        std::thread::spawn(move || {
            let result = (|| {
                let (mut info, path) = client
                    .server_info_checked(false)
                    .map_err(|e| e.to_string())?;
                info.paired &= path == InfoPath::Pinned;
                let apps = if info.paired {
                    client.app_list(&info.capabilities).ok()
                } else {
                    None
                };
                let native = if info.paired && info.capabilities.has(Feature::NativeApi) {
                    client.native_capabilities_with_files().ok()
                } else {
                    None
                };
                if let Some(n) = &native {
                    info.capabilities = info.capabilities.with_native(n);
                }
                let library = if native.is_some() {
                    client.library().ok()
                } else {
                    None
                };
                let session = if native.is_some() {
                    client.session().ok()
                } else {
                    None
                };
                Ok(Box::new(Snapshot {
                    info,
                    apps,
                    native,
                    library,
                    session,
                }))
            })();
            let _ = tx.send(Answer::Refresh(id, result));
        });
    }

    pub(super) fn pair(&mut self, id: u64, pin: String, passphrase: Option<String>) {
        let client = match self.client(id) {
            Ok(c) => c,
            Err(e) => {
                self.launcher.message("Pair PC", e);
                return;
            }
        };
        self.launcher.dialog = nightjar_desktop_ui::ui::Dialog::Pairing {
            host: id,
            pin: pin.clone(),
        };
        let tx = self.tx.clone();
        std::thread::spawn(move || {
            let result = (|| {
                let info = client
                    .server_info_checked(false)
                    .map_err(|e| e.to_string())?
                    .0;
                let answer = match passphrase {
                    Some(p) => client.pair_with_passphrase(&info, &pin, &p),
                    None => client.pair(&info, &pin),
                }
                .map_err(|e| e.to_string())?;
                match answer {
                    PairResult::Paired {
                        server_certificate_pem,
                    } => Ok(server_certificate_pem),
                    other => Err(format!("{other:?}")),
                }
            })();
            let _ = tx.send(Answer::Pair(id, result));
        });
    }

    pub(super) fn task(
        &mut self,
        id: u64,
        job: impl FnOnce(Arc<HostClient>) -> Result<String, String> + Send + 'static,
    ) {
        let client = match self.client(id) {
            Ok(c) => c,
            Err(e) => {
                self.launcher.message("PC request", e);
                return;
            }
        };
        let tx = self.tx.clone();
        std::thread::spawn(move || {
            let _ = tx.send(Answer::Done(id, job(client)));
        });
    }

    pub(super) fn art(&mut self, id: u64, app: i32, version: String) {
        let Some(h) = self.hosts.get_mut(id) else {
            return;
        };
        if h.begin_art(app, &version).is_none() {
            return;
        }
        let unique = h.record.unique_id.clone();
        let path = self.store.art_path(&unique, app, &version);
        let client = match self.client(id) {
            Ok(c) => c,
            Err(_) => return,
        };
        let tx = self.tx.clone();
        std::thread::spawn(move || {
            let result = std::fs::read(&path)
                .map_err(|e| e.to_string())
                .or_else(|_| {
                    let data = client.box_art(app).map_err(|e| e.to_string())?;
                    if let Some(parent) = path.parent() {
                        let _ = std::fs::create_dir_all(parent);
                    }
                    let _ = std::fs::write(path, &data);
                    Ok(data)
                });
            let _ = tx.send(Answer::Art(id, app, version, result));
        });
    }

    pub(super) fn pump(&mut self) {
        while let Ok(answer) = self.rx.try_recv() {
            match answer {
                Answer::Party(result) => {
                    self.party_busy = false;
                    match result {
                        Ok(state) => {
                            self.party = Some(*state);
                            self.party_error = None;
                        }
                        Err(e) => self.party_error = Some(e),
                    }
                }
                Answer::Command(result) => match result {
                    Ok(c) => self.command(*c),
                    Err(e) => self.launcher.message("PC request", e),
                },
                Answer::Sleep(id, ask, name, confirmed, result) => self
                    .launcher
                    .sleep_answered(id, ask, &name, confirmed, result),
                Answer::Power(id, ask, name, action, confirmed, result) => self
                    .launcher
                    .pc_power_answered(id, ask, &name, action, confirmed, result),
                Answer::Refresh(id, result) => {
                    let Some(host) = self.hosts.get_mut(id) else {
                        continue;
                    };
                    host.checking = false;
                    match result {
                        Err(error) => {
                            host.reach = Reach::Offline;
                            host.error = Some(error);
                        }
                        Ok(s) => {
                            host.reach = Reach::Online;
                            host.error = None;
                            host.record.name = s.info.hostname.clone();
                            host.record.unique_id = s.info.unique_id.clone();
                            host.record.https_port = s.info.https_port;
                            host.record.mac = s.info.mac_address.clone();
                            if let Some(c) = self.clients.get(&id) {
                                host.record.server_certificate = c.server_certificate_pem();
                            }
                            host.info = Some(s.info);
                            if let Some(apps) = s.apps {
                                host.apps = Apps::Loaded(Arc::new(apps.clone()));
                                // Classic hosts get the same synthesized cross-PC library as desktop.
                                let classic =
                                    nightjar_desktop_config::config::ClassicApps::of(&apps);
                                host.set_classic_apps(Some(classic));
                            }
                            host.native.capabilities = s.native;
                            host.native.session = s.session;
                            if let Some(library) = s.library {
                                let _ = self.store.save_library(&host.record.unique_id, &library);
                                host.native.last_played = Arc::new(library.last_played);
                                host.native.playtime_minutes = Arc::new(library.playtime_minutes);
                                host.native.collections = Arc::new(library.collections);
                                host.native.library = Some(Arc::new(library.library));
                                host.native.library_live = true;
                            }
                        }
                    }
                    self.save_hosts();
                }
                Answer::Pair(id, result) => match result {
                    Ok(pem) => {
                        if let Some(h) = self.hosts.get_mut(id) {
                            h.record.server_certificate = Some(pem.clone());
                            let port = if h.record.http_port == 0 {
                                47989
                            } else {
                                h.record.http_port
                            };
                            let _ = std::fs::write(
                                crate::requests::pin_path(
                                    self.store.dir(),
                                    &h.record.address,
                                    port,
                                ),
                                pem,
                            );
                        }
                        self.launcher.dialog = nightjar_desktop_ui::ui::Dialog::None;
                        self.save_hosts();
                        self.refresh(id);
                    }
                    Err(error) => self.launcher.message("Pairing failed", error),
                },
                Answer::Art(id, app, version, result) => {
                    let art = match result
                        .and_then(|data| image::load_from_memory(&data).map_err(|e| e.to_string()))
                    {
                        Ok(image) => {
                            let image = image
                                .resize(640, 960, image::imageops::FilterType::Triangle)
                                .to_rgba8();
                            let size = [image.width() as usize, image.height() as usize];
                            let color =
                                egui::ColorImage::from_rgba_unmultiplied(size, image.as_raw());
                            Art::Ready(self.ctx.load_texture(
                                format!("cover-{id}-{app}-{version}"),
                                color,
                                egui::TextureOptions::LINEAR,
                            ))
                        }
                        Err(_) => Art::Missing,
                    };
                    if let Some(h) = self.hosts.get_mut(id) {
                        Arc::make_mut(&mut h.art).insert(app, art);
                    }
                }
                Answer::Done(id, result) => {
                    if self.streaming {
                        let (title, body) = match result {
                            Ok(text) => ("PC", text),
                            Err(e) => ("PC request failed", e),
                        };
                        if !body.is_empty() {
                            self.actions
                                .push(json!({"action":"message","title":title,"body":body}));
                        }
                        continue;
                    }
                    match result {
                        Ok(text) => {
                            if !text.is_empty() {
                                self.launcher.toast(text);
                            }
                        }
                        Err(e) => self.launcher.message("PC request", e),
                    }
                    self.refresh(id);
                }
            }
        }
    }
}
