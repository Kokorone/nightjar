use crate::{NjBridge, media};
use nightjar_core::hosts::IdentityStore;
use nightjar_core::http::{AppRole, ClientIdentity, HostClient, LaunchRequest, PairResult};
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

pub(crate) fn pin_path(
    directory: &std::path::Path,
    address: &str,
    port: u16,
) -> std::path::PathBuf {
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
        s.bitrate_kbps = None;
        (b.callbacks.media_stop)(b.callbacks.context);
        return Ok(json!({}));
    }
    if op == "stats" {
        let session = s.session.as_ref().ok_or("No active stream")?;
        let stats = session.stats();
        let stream = &session.outcome().config;
        return Ok(
            json!({"type":"stats","frames":stats.frames_submitted,"rtt_ms":stats.rtt.map(|v|v.0.as_millis() as u64).unwrap_or(0),
            "width":stream.width,"height":stream.height,"target_fps":stream.fps,"kbps":s.bitrate_kbps.unwrap_or(stream.bitrate_kbps as u32),
            "codec":match session.outcome().negotiated_video_format {n if n&sdp::VIDEO_FORMAT_MASK_AV1!=0=>"AV1",n if n&sdp::VIDEO_FORMAT_MASK_H265!=0=>"HEVC",_=>"H.264"},
            "queue":stats.decode_queue_len,"video_drops":stats.video.frame_drops,"decoder_drops":stats.video.decoder_drops,
            "packets":stats.video.packets_received,"recovered":stats.video.packets_recovered,"bytes":session.wire_bytes(),"microphone_available":session.microphone_available()}),
        );
    }
    if op == "microphone" {
        let bytes = r["bytes"]
            .as_array()
            .ok_or("Missing microphone packet")?
            .iter()
            .map(|v| v.as_u64().unwrap_or(0) as u8)
            .collect::<Vec<_>>();
        s.session
            .as_ref()
            .ok_or("No active stream")?
            .send_microphone(&bytes)
            .map_err(|e| e.to_string())?;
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
        match r["server_certificate"]
            .as_str()
            .map(|p| Ok(p.to_owned()))
            .unwrap_or_else(|| fs::read_to_string(path))
        {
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
    if op == "bitrate" {
        let kbps = r["kbps"]
            .as_u64()
            .filter(|v| (1..=2_000_000).contains(v))
            .ok_or("Invalid bitrate")? as u32;
        let applied = client.set_bitrate(kbps).map_err(|e| e.to_string())?;
        s.bitrate_kbps = Some(applied);
        return Ok(json!({"kbps":applied}));
    }
    if op == "clipboard_receive" {
        return client
            .clipboard()
            .map(|v| json!(v))
            .map_err(|e| e.to_string());
    }
    if op == "clipboard_send" {
        client
            .send_clipboard(r["text"].as_str().unwrap_or(""))
            .map_err(|e| e.to_string())?;
        return Ok(json!({}));
    }
    if op == "quit" {
        if let Some(id) = r["id"].as_i64()
            && info.current_game != id as i32
        {
            return Err("The running game changed. Refresh before quitting it.".into());
        }
        return client.cancel().map(|v| json!(v)).map_err(|e| e.to_string());
    }
    if op == "host" {
        if !info
            .capabilities
            .has(nightjar_core::http::Feature::NativeApi)
        {
            return Err("This PC does not offer the native API".into());
        }
        let value = match r["panel"].as_str().unwrap_or("") {
            "session" => serde_json::to_value(client.session().map_err(|e| e.to_string())?),
            "guests" => serde_json::to_value(client.session_guests().map_err(|e| e.to_string())?),
            "audio" => serde_json::to_value(client.audio().map_err(|e| e.to_string())?),
            "radeon" => serde_json::to_value(client.radeon().map_err(|e| e.to_string())?),
            "save_clip" => {
                serde_json::to_value(client.save_dvr_clip(None).map_err(|e| e.to_string())?)
            }
            "doctor" => serde_json::to_value(client.stream_doctor().map_err(|e| e.to_string())?),
            _ => return Err("This host action needs its specific capability adapter".into()),
        };
        return value.map_err(|e| e.to_string());
    }
    if op == "apps" {
        let apps = client
            .app_list(&info.capabilities)
            .map_err(|e| e.to_string())?;
        let games: Vec<_> = apps
            .into_iter()
            .filter(|a| !a.is_control_action())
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
        .find(|a| a.id == id && !a.is_control_action())
        .ok_or("This game is no longer in the PC's app list")?;
    if target.role(false) == AppRole::Stream && info.current_game != 0 && info.current_game != id {
        return Err("Another game is running. Quit it on the PC before starting this one.".into());
    }
    if r["resume_only"].as_bool().unwrap_or(false) && info.current_game != id {
        return Err(
            "The game is no longer running. Automatic reconnection will not launch it again."
                .into(),
        );
    }
    let key = nightjar_core::http::random_ri_key();
    let key_id_bytes = nightjar_core::http::random_ri_key();
    let key_id = i32::from_be_bytes(key_id_bytes[..4].try_into().expect("four bytes"));
    let mut iv = [0; 16];
    iv[..4].copy_from_slice(&key_id.to_be_bytes());
    let settings = if let Some(value) = r.get("settings") {
        serde_json::from_value::<nightjar_desktop_config::config::Settings>(value.clone())
            .map_err(|e| e.to_string())?
    } else {
        nightjar_desktop_config::config::Settings {
            width: 1920,
            height: 1080,
            fps: 60,
            bitrate_kbps: 20000,
            ..Default::default()
        }
    };
    let display = nightjar_desktop_config::stream_types::Display {
        width: r["display"]["width"].as_u64().unwrap_or(1920) as u32,
        height: r["display"]["height"].as_u64().unwrap_or(1080) as u32,
        refresh_hz: r["display"]["hz"].as_f64().unwrap_or(60.0) as f32,
        refresh_reported: true,
    };
    let (width, height, fps, kbps) =
        nightjar_desktop_config::stream_types::stream_mode(&settings, display);
    let decoder_formats = r["decoder_formats"]
        .as_u64()
        .unwrap_or(sdp::VIDEO_FORMAT_H264 as u64) as u32;
    let formats = match settings.codec {
        nightjar_desktop_config::config::CodecPreference::H264 => sdp::VIDEO_FORMAT_H264,
        nightjar_desktop_config::config::CodecPreference::Hevc => {
            sdp::VIDEO_FORMAT_H264 | (decoder_formats & sdp::VIDEO_FORMAT_MASK_H265)
        }
        nightjar_desktop_config::config::CodecPreference::Av1 => {
            sdp::VIDEO_FORMAT_H264
                | (decoder_formats & (sdp::VIDEO_FORMAT_MASK_AV1 | sdp::VIDEO_FORMAT_MASK_H265))
        }
        _ => decoder_formats,
    };
    let formats = if settings.hdr || settings.sdr_10bit {
        formats
    } else {
        formats & !sdp::VIDEO_FORMAT_MASK_10BIT
    };
    let audio = match settings.audio {
        nightjar_desktop_config::config::AudioChannels::Surround51 => {
            sdp::AudioConfiguration::SURROUND_51
        }
        nightjar_desktop_config::config::AudioChannels::Surround71 => {
            sdp::AudioConfiguration::SURROUND_71
        }
        _ => sdp::AudioConfiguration::STEREO,
    };
    let request = LaunchRequest {
        app_id: id,
        app_uuid: target.uuid.clone(),
        role: target.role(false),
        ri_key: key,
        ri_key_id: key_id,
        gamepad_mask: 1,
        width,
        height,
        fps,
        hdr: settings.hdr,
        ten_bit_sdr: settings.sdr_10bit,
        audio,
        play_local_audio: settings.play_audio_on_host,
        virtual_display: settings.virtual_display,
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
        width: width as i32,
        height: height as i32,
        fps: fps as i32,
        bitrate_kbps: kbps as i32,
        supported_video_formats: formats,
        audio,
        microphone: settings.microphone,
        remote_input_aes_key: key,
        remote_input_aes_iv: iv,
        encryption_flags: sdp::ENCFLG_ALL,
        client_wireless: true,
        client_refresh_rate_x100: (display.refresh_hz * 100.0) as i32,
        ..Default::default()
    };
    let interrupt = b.cancel.lock().unwrap_or_else(|e| e.into_inner()).0.clone();
    let config = SessionConfig {
        stream,
        network_grace: Duration::from_millis(settings.network_grace_ms as u64),
        network_priority: settings.network_priority,
        input_only: r["input_only"].as_bool().unwrap_or(false)
            || target.role(false) == AppRole::InputOnly,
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
            s.bitrate_kbps = Some(session.outcome().config.bitrate_kbps as u32);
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
