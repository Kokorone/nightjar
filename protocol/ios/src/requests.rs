use crate::{NjBridge, media};
use nightjar_core::hosts::IdentityStore;
use nightjar_core::http::{
    AppControl, AppRole, ClientIdentity, HostClient, LaunchRequest, PairResult,
};
use nightjar_core::sdp::{self, StreamConfig};
use nightjar_core::session::{HostInfo, Interrupt, Session, SessionConfig};
use serde_json::{Value, json};
use std::fs;
use std::sync::Arc;
use std::time::Duration;

fn string<'a>(r: &'a Value, key: &str) -> Result<&'a str, String> {
    r[key]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or_else(|| format!("Missing {key}"))
}

fn pin_path(directory: &std::path::Path, address: &str, port: u16) -> std::path::PathBuf {
    // Hex encoding keeps IPv6/hostnames out of filesystem path syntax, without collisions.
    let name: String = address.bytes().map(|b| format!("{b:02x}")).collect();
    directory.join(format!("host-{name}-{port}.pem"))
}

pub fn execute(b: &NjBridge, r: Value) -> Result<Value, String> {
    let mut s = b.state.lock().unwrap_or_else(|e| e.into_inner());
    let op = string(&r, "op")?;
    if op == "stop" {
        *b.input.lock().unwrap_or_else(|e| e.into_inner()) = None;
        drop(s.session.take());
        (b.callbacks.media_stop)(b.callbacks.context);
        return Ok(json!({}));
    }
    if op == "open" {
        if s.session.is_some() {
            return Err("Disconnect the stream first".into());
        }
        let address = string(&r, "address")?;
        let port = match r.get("port") {
            None => 47989,
            Some(value) => value.as_u64().ok_or("Invalid HTTP port")?,
        };
        if !(1..=65535).contains(&port) {
            return Err("Invalid HTTP port".into());
        }
        let directory = std::path::PathBuf::from(string(&r, "directory")?);
        fs::create_dir_all(&directory).map_err(|e| e.to_string())?;
        let loaded = IdentityStore::open(&directory).load_or_create(None, None, None)?;
        let identity = ClientIdentity::from_pem(
            loaded.unique_id,
            &loaded.certificate_pem,
            &loaded.private_key_pem,
        )
        .map_err(|e| e.to_string())?;
        let mut client = HostClient::new(address, port as u16, Arc::new(identity))
            .map_err(|e| e.to_string())?
            .with_device_name("Nightjar iOS");
        let path = pin_path(&directory, address, port as u16);
        match fs::read_to_string(path) {
            Ok(pem) => {
                client = client
                    .with_server_certificate_pem(&pem)
                    .map_err(|e| e.to_string())?;
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
            Err(e) => return Err(e.to_string()),
        }
        *b.cancel.lock().unwrap_or_else(|e| e.into_inner()) =
            (Interrupt::default(), Some(client.canceller()));
        // Replace the old client only once identity and certificate loading succeed.
        s.address = address.to_owned();
        s.port = port as u16;
        s.directory = directory;
        s.client = Some(client);
    }
    let client = s.client.as_ref().ok_or("Connect to a PC first")?;
    if op == "open" || op == "info" {
        let (info, path) = client
            .server_info_checked(false)
            .map_err(|e| e.to_string())?;
        return Ok(json!({"name": info.hostname,
            "paired": path == nightjar_core::http::InfoPath::Pinned && info.paired}));
    }
    if op == "pair" {
        let pin = string(&r, "pin")?;
        if pin.len() != 4 || !pin.bytes().all(|x| x.is_ascii_digit()) {
            return Err("Use a four-digit PIN".into());
        }
        let info = client
            .server_info_checked(false)
            .map_err(|e| e.to_string())?
            .0;
        let pem = match client.pair(&info, pin).map_err(|e| e.to_string())? {
            PairResult::Paired {
                server_certificate_pem,
            } => server_certificate_pem,
            other => return Err(format!("Pairing failed: {other:?}")),
        };
        fs::write(pin_path(&s.directory, &s.address, s.port), pem).map_err(|e| e.to_string())?;
        return Ok(json!({"paired": true}));
    }
    let info = client.server_info_https().map_err(|e| e.to_string())?;
    if !info.paired {
        return Err("Pair with this PC first".into());
    }
    if op == "apps" {
        let apps = client
            .app_list(&info.capabilities)
            .map_err(|e| e.to_string())?;
        let games: Vec<_> = apps
            .into_iter()
            .filter(|a| a.control == AppControl::None && a.role(false) == AppRole::Stream)
            .map(|a| json!({"id": a.id, "uuid": a.uuid, "name": a.name}))
            .collect();
        return Ok(json!(games));
    }
    if op != "start" {
        return Err(format!("Unknown operation: {op}"));
    }
    if s.session.is_some() {
        return Err("A stream is already running".into());
    }
    let id = r["id"]
        .as_i64()
        .filter(|v| *v > 0 && *v <= i32::MAX as i64)
        .ok_or("Invalid game ID")? as i32;
    let apps = client
        .app_list(&info.capabilities)
        .map_err(|e| e.to_string())?;
    let target = apps
        .iter()
        .find(|a| a.id == id && a.control == AppControl::None && a.role(false) == AppRole::Stream)
        .ok_or("This game is no longer in the PC's app list")?;
    if info.current_game != 0 && info.current_game != id {
        return Err("Another game is running. Quit it on the PC before starting this one.".into());
    }
    let key = nightjar_core::http::random_ri_key();
    let key_id_bytes = nightjar_core::http::random_ri_key();
    let key_id = i32::from_be_bytes(key_id_bytes[..4].try_into().expect("four bytes"));
    let mut iv = [0; 16];
    iv[..4].copy_from_slice(&key_id.to_be_bytes());
    let request = LaunchRequest {
        app_id: id,
        app_uuid: target.uuid.clone(),
        ri_key: key,
        ri_key_id: key_id,
        gamepad_mask: 1,
        ..Default::default()
    };
    let launched = if info.current_game == id {
        client.resume(&request, &info)
    } else {
        client.launch(&request, &info)
    }
    .map_err(|e| e.to_string())?
    .ok_or("The PC declined the launch")?;
    let host = HostInfo {
        address: s.address.clone(),
        app_version: info
            .app_version
            .clone()
            .ok_or("The PC omitted its protocol version")?,
        rtsp_session_url: launched.rtsp_session_url,
        server_codec_mode_support: info.trusted_codec_mode_support(),
    };
    let stream = StreamConfig {
        remote_input_aes_key: key,
        remote_input_aes_iv: iv,
        encryption_flags: sdp::ENCFLG_ALL,
        client_wireless: true,
        client_refresh_rate_x100: 6000,
        ..Default::default()
    };
    let interrupt = b.cancel.lock().unwrap_or_else(|e| e.into_inner()).0.clone();
    let config = SessionConfig {
        stream,
        network_grace: Duration::from_secs(10),
        decode_queue_bound: 3,
        ..Default::default()
    };
    let started = Session::start(
        &host,
        config,
        Box::new(media::Video(b.callbacks)),
        Box::new(media::Audio(b.callbacks)),
        Arc::new(media::Events(b.callbacks)),
        &interrupt,
    );
    match started {
        Ok(session) => {
            *b.input.lock().unwrap_or_else(|e| e.into_inner()) = Some(session.input_handle());
            s.session = Some(session);
            Ok(json!({}))
        }
        Err(error) => {
            (b.callbacks.media_stop)(b.callbacks.context);
            Err(error.to_string())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn certificate_paths_do_not_alias_ipv6_and_host_names() {
        let dir = std::path::Path::new("saved");
        assert_ne!(pin_path(dir, "a:b", 47989), pin_path(dir, "a_b", 47989));
        assert_ne!(pin_path(dir, "pc", 47989), pin_path(dir, "pc", 48000));
        assert_eq!(pin_path(dir, "::1", 47989).parent(), Some(dir));
    }
}
