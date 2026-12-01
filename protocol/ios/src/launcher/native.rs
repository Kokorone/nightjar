use nightjar_core::http::*;
use nightjar_desktop_ui::{
    coop_page, folders_page, host_page, neural_page, session_page, ui::files,
};
use std::{
    io::Read,
    path::{Path, PathBuf},
};

pub struct Api(pub HostClient);
impl host_page::RemoteProbe for Api {
    fn check(&self, id: &str) -> Result<RemoteCheck, Error> {
        self.0.remote_check(id)
    }
    fn cancel(&self) {
        self.0.cancel_pending_requests();
    }
}
impl coop_page::CoopSource for Api {
    fn coop(&self) -> Result<Coop, Error> {
        self.0.coop()
    }
    fn join(&self, id: u32) -> Result<CoopJoined, Error> {
        self.0.join_coop(id)
    }
    fn cancel(&self) {
        self.0.cancel_pending_requests();
    }
}
impl neural_page::NeuralSource for Api {
    fn neural(&self, app: &str) -> Result<Neural, Error> {
        self.0.neural(app)
    }
    fn write(&self, w: &NeuralWrite) -> Result<Neural, Error> {
        self.0.write_neural(w)
    }
    fn cancel(&self) {
        self.0.cancel_pending_requests();
    }
}
impl folders_page::FolderSource for Api {
    fn folders(&self) -> Result<Vec<SharedFolder>, FileError> {
        self.0.shared_folders()
    }
    fn entries(&self, id: &str, path: &str) -> Result<FolderEntries, FileError> {
        self.0.folder_entries(id, path)
    }
    fn save(
        &self,
        id: &str,
        path: &str,
        listed: u64,
        dir: &Path,
        p: &mut dyn FnMut(u64, u64),
        stop: &TransferCancel,
    ) -> Result<PathBuf, FileError> {
        self.0.save_folder_file(id, path, listed, dir, p, stop)
    }
    fn upload(
        &self,
        id: &str,
        path: &str,
        file: &mut dyn Read,
        length: u64,
        p: &mut dyn FnMut(u64, u64),
        stop: &TransferCancel,
    ) -> Result<Uploaded, FileError> {
        self.0.upload_folder_file(id, path, file, length, p, stop)
    }
    fn cancel(&self) {
        self.0.cancel_pending_requests();
    }
}
impl files::FileHost for Api {
    fn capabilities(&self) -> Result<NativeCapabilities, Error> {
        self.0.native_capabilities_with_files()
    }
    fn list(&self) -> Result<FileList, FileError> {
        self.0.list_files()
    }
    fn upload(
        &self,
        name: &str,
        file: &mut dyn Read,
        length: u64,
        p: &mut dyn FnMut(u64, u64),
        stop: &TransferCancel,
    ) -> Result<Uploaded, FileError> {
        self.0.upload_file(name, file, length, p, stop)
    }
    fn download(
        &self,
        name: &str,
        listed: u64,
        dest: &Path,
        p: &mut dyn FnMut(u64, u64),
        stop: &TransferCancel,
    ) -> Result<u64, FileError> {
        self.0.download_to_path(name, listed, dest, p, stop)
    }
}
impl session_page::Api for Api {
    fn capabilities(&self) -> Result<native_api::capabilities::Capabilities, Error> {
        self.0.native_capabilities()
    }
    fn session(&self) -> Result<native_api::session::Session, Error> {
        self.0.session()
    }
    fn session_action(
        &self,
        a: native_api::session::ActionId,
    ) -> Result<native_api::session::Session, Error> {
        self.0.session_action(a)
    }
    fn quit_app(&self) -> Result<bool, Error> {
        self.0.cancel()
    }
    fn radeon(&self) -> Result<native_api::radeon::Radeon, Error> {
        self.0.radeon()
    }
    fn write_radeon(
        &self,
        w: &native_api::radeon::SettingsWrite,
    ) -> Result<native_api::radeon::Radeon, Error> {
        self.0.write_radeon(w)
    }
}
