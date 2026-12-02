use super::*;
use nightjar_desktop_config::config;
use nightjar_desktop_ui::ui::{Dialog, Screen};
impl Shell {
    pub(super) fn command(&mut self, c: Command) {
        match c {
            Command::ControlAction{host,app}=>self.control_action(host,app),
            Command::AddHost(address)=>{
                match nightjar_desktop_ui::hosts_model::parse_entry(&address) {
                    Ok(nightjar_desktop_ui::hosts_model::Entry::Address(host,port))=>self.add_host(host.clone(),port.unwrap_or(47989),host),
                    Ok(nightjar_desktop_ui::hosts_model::Entry::Link(link))=>self.command(Command::PairLink(link)),
                    Ok(nightjar_desktop_ui::hosts_model::Entry::Invite(link))=>self.command(Command::RedeemInvite(link)),
                    Err(e)=>self.launcher.message("Add PC",e),
                }
            }
            Command::SearchAgain=>self.actions.push(json!({
                "action":"discover"}
            )),
            Command::AddFromClipboard=>self.actions.push(json!({
                "action":"paste_host"}
            )),
            Command::Refresh(id)|Command::ReadAppsAgain(id)|Command::LoadApps(id)=>self.refresh(id),
            Command::OpenApps(id)=>{
                self.launcher.go(Screen::Apps(id));
                self.refresh(id);
            }
            Command::Pair(id)=>{
                let bytes=nightjar_core::http::random_ri_key();
                let n=u16::from_be_bytes([bytes[0],bytes[1]])%10000;
                self.pair(id,format!("{n:04}"),None);
            }
            Command::PairOtp {
                host,pin,passphrase}
            =>self.pair(host,pin,Some(passphrase)),
            Command::CancelPair=>{
                for client in self.clients.values(){
                    client.cancel_pending_requests();
                }
                self.clients.clear();
                self.launcher.dialog=Dialog::None;
            }
            Command::PairLink(link)=>{
                self.add_host(link.host.clone(),link.port,link.host.clone());
                let Some(id)=self.hosts.list.iter().find(|h|h.record.address==link.host&&h.record.http_port==link.port).map(|h|h.id) else{
                    return;
                }
                ;
                let known=self.hosts.list.iter().filter_map(|h|h.record.server_certificate.as_ref().and_then(|pem|nightjar_core::http::certificate_sha256_pem(pem)).filter(|hash|hash!=&link.cert_sha256).map(|_|h.record.unique_id.clone())).collect::<Vec<_>>();
                let Ok(c)=HostClient::new(&link.host,link.port,self.identity.clone()) else{
                    return;
                }
                ;
                let c=Arc::new(c);
                self.clients.insert(id,c.clone());
                self.launcher.dialog=Dialog::Pairing{
                    host:id,pin:String::new()}
                ;
                let tx=self.tx.clone();
                std::thread::spawn(move||{
                    let result=nightjar_core::hosts::pairing::execute_pair(&c,&nightjar_core::hosts::pairing::PairSecret::Link(link),&known).map_err(|e|format!("{e:?}"));
                    let _=tx.send(hosts::Answer::Pair(id,result));
                }
                );
            }
            Command::SleepOffer{
                host,ask}
            =>self.sleep(host,ask,None),
            Command::Sleep{
                host,ask,token,at}
            =>self.sleep(host,ask,Some((token,at))),
            Command::PcPowerOffer{
                host,ask,action}
            =>self.pc_power(host,ask,action,None),
            Command::PcPower{
                host,ask,action,token,at}
            =>self.pc_power(host,ask,action,Some((token,at))),
            Command::ApprovePairing{
                host,request,pin,..}
            =>self.task(host,move|c|c.approve_pairing(&request,&pin).map(|_|"Device paired".into()).map_err(|e|e.to_string())),
            Command::DenyPairing{
                host,request,..}
            =>self.task(host,move|c|c.deny_pairing(&request).map(|_|"Pairing denied".into()).map_err(|e|e.to_string())),
            Command::InstallUpdate{
                host}
            =>self.task(host,|c|c.install_host_update().map(|_|"The PC is installing its update. It may briefly go offline.".into()).map_err(|e|e.to_string())),
            Command::Remove(id)=>{
                self.clients.remove(&id);
                self.hosts.list.retain(|h|h.id!=id);
                self.save_hosts();
            }
            Command::Unpair(id)=>{
                self.task(id,|c|c.unpair().map(|_|"Unpaired".into()).map_err(|e|e.to_string()));
                if let Some(h)=self.hosts.get_mut(id){
                    h.record.server_certificate=None;
                    let _=std::fs::remove_file(crate::requests::pin_path(self.store.dir(),&h.record.address,h.record.http_port.max(1)));
                }
                self.clients.remove(&id);
                self.save_hosts();
            }
            Command::Rename {
                host,alias}
            =>{
                if let Some(h)=self.hosts.get_mut(host){
                    h.record.set_alias(&alias);
                }
                self.save_hosts();
            }
            Command::PinAddress {
                host,address}
            =>{
                if let Some(h)=self.hosts.get_mut(host){
                    h.record.pinned_address=address;
                }
                self.clients.remove(&host);
                self.save_hosts();
                self.refresh(host);
            }
            Command::WakeAddresses {
                host,macs}
            =>{
                if let Some(h)=self.hosts.get_mut(host){
                    h.record.own_wake_macs=macs;
                }
                self.save_hosts();
            }
            Command::HostSettings(id)=>{
                if let Some(h)=self.hosts.get(id){
                    self.launcher.open_host_settings(id,h);
                }
            }
            Command::AppSettings {
                host,app}
            =>{
                if let Some(h)=self.hosts.get(host){
                    self.launcher.open_app_settings(host,h,app);
                }
            }
            Command::SaveHostSettings(id)=>{
                if let Some(h)=self.hosts.get_mut(id){
                    h.record.settings=(!self.launcher.edit_overrides.is_empty()).then(||self.launcher.edit_overrides.clone());
                }
                self.save_hosts();
            }
            Command::SaveAppSettings(id)=>{
                if let (Some(h),Some(a))=(self.hosts.get_mut(id),self.launcher.editing_app.as_ref()){
                    h.record.save_app_settings(&a.uuid,a.id,self.launcher.edit_overrides.clone());
                }
                self.save_hosts();
            }
            Command::ResetKeptSettings=>{
                for h in &mut self.hosts.list{
                    h.record.clear_own_settings();
                }
                self.save_hosts();
            }
            Command::SaveSettings=>{
                if let Err(e)=self.store.save_settings(&self.launcher.settings){
                    self.launcher.message("Save settings",e.to_string());
                }
            }
            Command::SaveProfiles=>{
                let _=self.store.save_profiles(&self.launcher.profiles);
            }
            Command::ProfileSettings(id)=>{
                if let Some(p)=self.launcher.profiles.entries.iter().find(|p|p.id==id){
                    self.launcher.inherited_settings=self.launcher.settings.clone();
                    self.launcher.edit_overrides=p.settings.clone();
                    self.launcher.edit_settings=p.settings.apply(&self.launcher.inherited_settings);
                    self.launcher.edit_name=p.name.clone();
                    self.launcher.go(Screen::ProfileSettings(id));
                }
            }
            Command::SaveProfile(id)=>{
                if let Some(p)=self.launcher.profiles.entries.iter_mut().find(|p|p.id==id){
                    p.settings=self.launcher.edit_overrides.clone();
                }
                let _=self.store.save_profiles(&self.launcher.profiles);
            }
            Command::ToggleFavourite(entry)=>{
                config::toggle_favourite(&mut self.launcher.favourites,entry);
                let _=self.store.save_favourites(&self.launcher.favourites);
            }
            Command::SetHidden {
                games,hidden}
            =>{
                config::set_hidden(&mut self.launcher.hidden_games,games,hidden);
                let _=self.store.save_hidden_games(&self.launcher.hidden_games);
            }
            Command::SetQuitOnLeave {
                host,uuid,id,enabled}
            =>{
                if let Some(h)=self.hosts.get_mut(host){
                    h.record.set_quit_on_leave(&uuid,id,enabled);
                }
                self.save_hosts();
            }
            Command::OpenOnStart(game)=>{
                self.launcher.open_game=game.clone();
                let _=self.store.save_open_play(&config::OpenPlayState {
                    game,armed:false}
                );
            }
            Command::RequestArt {
                host,app,version}
            =>self.art(host,app,version),
            Command::Launch {
                host,app,resume}
            |Command::LaunchUnasked {
                host,app,resume}
            |Command::StreamHereToo {
                host,app,resume}
            =>self.launch(host,app,resume,false),
            Command::LaunchInputOnly {
                host,app,resume}
            =>self.launch(host,app,resume,true),
            Command::QuitAndLaunch{
                host,app,named}
            =>self.then_command(host,move|c|{
                let info=c.server_info_https().map_err(|e|e.to_string())?;
                if named.is_some_and(|id|info.current_game!=id){
                    return Err("The running game changed. Refresh and try again.".into());
                }
                if !c.cancel().map_err(|e|e.to_string())?{
                    return Err("The PC refused to quit the game".into());
                }
                Ok(Command::LaunchUnasked{
                    host,app,resume:false}
                )}
            ),
            Command::QuitApp {
                host,named}
            =>{
                self.task(host,move|c|{
                    let info=c.server_info_https().map_err(|e|e.to_string())?;
                    if named.is_some_and(|id|info.current_game!=id){
                        return Err("The running game changed. Refresh and try again.".into());
                    }
                    c.cancel().map_err(|e|e.to_string()).and_then(|ok|if ok{
                        Ok("Game quit".into())}
                    else{
                        Err("The PC refused to quit the game".into())}
                    )
                }
                );
            }
            Command::ContinueHere {
                host,app}
            =>self.then_command(host,move|c|c.continue_here().map(|_|Command::LaunchUnasked{
                host,app,resume:true}
            ).map_err(|e|e.to_string())),
            Command::StreamTooAfterFailedMove{
                host,app}
            =>self.launch(host,app,true,false),
            Command::CloseGame(host)=>self.task(host,|c|c.session_action(nightjar_core::http::native_api::session::ActionId::CloseGame).map(|_|"Game closed".into()).map_err(|e|e.to_string())),
            Command::Wake(id)=>self.wake(id),
            Command::RemoteCheck(id)=>{
                if let Ok(c)=self.client(id){
                    let unique=self.hosts.get(id).map(|h|h.record.unique_id.clone()).unwrap_or_default();
                    self.launcher.remote.start(id,Arc::new(native::Api(c.detached())),unique,Arc::new(||{
                    }
                    ));
                }
            }
            Command::SharedFolders(id)=>{
                if let Ok(c)=self.client(id){
                    self.launcher.folders.open(id,Arc::new(native::Api(c.detached())),Arc::new(||{
                    }
                    ));
                }
            }
            Command::FolderDownload {
                host,name,size}
            =>{
                if let Some(open)=self.launcher.folders.state_for(host){
                    let at=open.place.clone();
                    self.launcher.folders.download(host,&at,&name,size,self.downloads.clone());
                }
            }
            Command::FolderUpload(host)=>self.actions.push(json!({
                "action":"choose_folder_file","host":host}
            )),
            Command::Coop(id)=>{
                if let Ok(c)=self.client(id){
                    self.launcher.coop.open(id,Arc::new(native::Api(c.detached())),Arc::new(||{
                    }
                    ));
                }
            }
            Command::Neural {
                host,game,app}
            =>{
                if let Ok(c)=self.client(host){
                    self.launcher.neural.open(host,game,app,Arc::new(native::Api(c.detached())),Arc::new(||{
                    }
                    ));
                }
            }
            Command::OpenFiles(id)=>{
                if let Ok(c)=self.client(id){
                    let Some(caps)=self.hosts.get(id).and_then(|h|h.info.as_ref()).map(|i|i.capabilities.clone()) else{
                        return;
                    }
                    ;
                    self.launcher.files.page=Some(nightjar_desktop_ui::ui::files::Page::new(id,Arc::new(native::Api(c.detached())),caps,Ok(self.downloads.clone()),Arc::new(||{
                    }
                    )));
                    self.launcher.go(Screen::Files(id));
                }
            }
            Command::ChooseFiles=>self.actions.push(json!({
                "action":"choose_files"}
            )),
            Command::ControllerSettings=>self.launcher.go(Screen::Controllers),
            Command::EditController {
                key,name}
            =>{
                self.launcher.controller_key=key.clone();
                self.launcher.controller_mapping=self.pads.mappings.get(&key).cloned().unwrap_or_default();
                self.launcher.controller_mapping.name=name;
            }
            Command::SaveControllerMapping=>{
                self.pads.mappings.insert(self.launcher.controller_key.clone(),self.launcher.controller_mapping.clone());
                let _=self.store.save_controller_mappings(&self.pads.mappings);
            }
            Command::Shortcuts=>self.launcher.go(Screen::Shortcuts),
            Command::StreamHotkeys=>self.launcher.go(Screen::StreamHotkeys),
            Command::SaveShortcuts=>{
                let _=self.store.save_shortcuts(&self.launcher.shortcuts);
            }
            Command::SaveHotkeys=>{
                let _=self.store.save_hotkeys(&nightjar_desktop_config::shortcuts::hotkey_bindings());
            }
            Command::OpenWebUi(url)=>self.actions.push(json!({
                "action":"url","url":url}
            )),
            Command::OpenGuide(page)=>self.actions.push(json!({
                "action":"url","url":format!("{}{page}",nightjar_desktop_ui::ui::GUIDES)}
            )),
            Command::OpenSource=>self.actions.push(json!({
                "action":"url","url":"https://github.com/Kokorone/nightjar"}
            )),
            Command::OpenLogs|Command::ReportProblem|Command::ExportLatencyCsv=>self.actions.push(json!({
                "action":"share_diagnostics"}
            )),
            Command::CheckUpdatesNow=>self.actions.push(json!({
                "action":"url","url":"https://github.com/Kokorone/nightjar/actions/workflows/ios.yml"}
            )),
            Command::CancelConnect=>self.actions.push(json!({
                "action":"disconnect"}
            )),
            Command::WantFacts(games)=>self.hosts.want_facts(games),
            Command::Quit=>{
            }
            ,
            _=>self.launcher.message("iOS support", "This operation still needs an iOS adapter. The parity checklist in this fork lists remaining platform work."),
        }
    }
    fn launch(&mut self, id: u64, app: i32, resume: bool, input_only: bool) {
        let Some(host) = self.hosts.get(id) else {
            return;
        };
        let profile = self.launcher.profiles.settings(
            &self.launcher.settings,
            self.launcher
                .network
                .kind(&self.launcher.profiles.home_wifi),
        );
        let chosen = match &host.apps {
            nightjar_desktop_ui::hosts_model::Apps::Loaded(apps) => {
                apps.iter().find(|a| a.id == app).cloned()
            }
            _ => None,
        };
        let Some(chosen) = chosen else {
            self.refresh(id);
            return;
        };
        let mut settings = host.record.settings(&profile);
        if let Some(overrides) = host.record.app_settings(&chosen.uuid, app) {
            settings = overrides.apply(&settings);
        }
        self.current_host = Some(id);
        self.current_app = Some(app);
        self.stream_settings = Some(settings.clone());
        self.actions.push(json!({
            "action":"launch","address":host.connect_address(),"port":host.record.http_port,
            "touch_profile":format!("{}:{}",host.record.unique_id,if chosen.uuid.is_empty(){app.to_string()}else{chosen.uuid.clone()}),
            "id":app,"resume":resume,"input_only":input_only,"directory":self.store.dir(),"server_certificate":host.record.server_certificate,"settings":settings,
            "display":{
                "width":self.launcher.display.width,"height":self.launcher.display.height,"hz":self.launcher.display.refresh_hz}
            ,
            "quit_on_leave":host.record.quits_on_leave(&chosen.uuid,app)}
        ));
        let entry = config::Recent {
            host: host.record.unique_id.clone(),
            install_id: chosen.uuid,
            title: chosen.name,
            app_id: app as u32,
            at: std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap_or_default()
                .as_secs(),
        };
        self.launcher.recents.retain(|e| !e.same_game(&entry));
        self.launcher.recents.insert(0, entry);
        self.launcher.recents.truncate(20);
        let _ = self.store.save_recents(&self.launcher.recents);
    }
    fn wake(&mut self, id: u64) {
        let Some(h) = self.hosts.get(id) else {
            return;
        };
        let macs = h
            .record
            .mac
            .iter()
            .chain(h.record.wake_macs.iter())
            .chain(h.record.own_wake_macs.iter())
            .cloned()
            .collect::<Vec<_>>();
        self.actions.push(json!({
            "action":"wake","macs":macs,"address":h.record.address}
        ));
    }
}
