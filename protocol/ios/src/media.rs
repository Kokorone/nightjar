use std::ffi::{CString, c_char, c_void};

use nightjar_core::session::{
    AudioRenderer, AudioSetup, DecodeStatus, Listener, Stage, VideoDecoder, VideoSetup,
};
use nightjar_core::video::Frame;

#[derive(Clone, Copy)]
#[repr(C)]
pub struct Callbacks {
    pub context: *mut c_void,
    pub video_setup: extern "C" fn(*mut c_void, u32, i32, i32) -> i32,
    pub video_frame: extern "C" fn(*mut c_void, *const u8, usize) -> i32,
    pub audio_setup: extern "C" fn(*mut c_void, u32, u8, u8, u8, *const u8, u32) -> i32,
    pub audio_packet: extern "C" fn(*mut c_void, *const u8, usize),
    pub media_stop: extern "C" fn(*mut c_void),
    pub event: extern "C" fn(*mut c_void, *const c_char),
}

// The C owner keeps context alive through nj_free, and each native media backend
// synchronizes its own state. Callback data is consumed before returning.
unsafe impl Send for Callbacks {}
unsafe impl Sync for Callbacks {}

impl Callbacks {
    pub fn emit(&self, value: serde_json::Value) {
        if let Ok(text) = CString::new(value.to_string()) {
            (self.event)(self.context, text.as_ptr());
        }
    }
}

pub struct Video(pub Callbacks);
impl VideoDecoder for Video {
    fn setup(&mut self, s: &VideoSetup) -> Result<(), i32> {
        match (self.0.video_setup)(self.0.context, s.format, s.width, s.height) {
            0 => Ok(()),
            code => Err(code),
        }
    }
    fn submit(&mut self, frame: &Frame) -> DecodeStatus {
        let data = frame.data();
        if (self.0.video_frame)(self.0.context, data.as_ptr(), data.len()) == 0 {
            DecodeStatus::Ok
        } else {
            DecodeStatus::NeedIdr
        }
    }
    fn recovers_with_rfi(&self) -> bool {
        false
    }
}

pub struct Audio(pub Callbacks);
impl AudioRenderer for Audio {
    fn init(&mut self, s: &AudioSetup) -> Result<(), i32> {
        // Opus stereo and surround; native output downmixes for stereo routes.
        if s.configuration.channel_count < 2 || s.opus.channel_count > 12 {
            return Err(-1);
        }
        let p = s.opus;
        match (self.0.audio_setup)(
            self.0.context,
            p.sample_rate,
            p.channel_count,
            p.streams,
            p.coupled_streams,
            p.mapping.as_ptr(),
            s.samples_per_frame,
        ) {
            0 => Ok(()),
            code => Err(code),
        }
    }
    fn play(&mut self, packet: Option<&[u8]>) {
        let p = packet.unwrap_or_default();
        (self.0.audio_packet)(self.0.context, p.as_ptr(), p.len());
    }
}

pub struct Events(pub Callbacks);
impl Listener for Events {
    fn control_event(&self, event: nightjar_core::control::ControlEvent) {
        use nightjar_core::control::ControlEvent;
        match event {
            ControlEvent::Rumble {
                controller,
                low_frequency,
                high_frequency,
            } => self.0.emit(
                serde_json::json!({"rumble":controller,"low":low_frequency,"high":high_frequency}),
            ),
            ControlEvent::SetControllerLed {
                controller,
                r,
                g,
                b,
            } => self
                .0
                .emit(serde_json::json!({"led":controller,"r":r,"g":g,"b":b})),
            _ => {}
        }
    }
    fn stage_starting(&self, stage: Stage) {
        self.0.emit(serde_json::json!({"stage": stage.name()}));
    }
    fn connection_terminated(&self, error: i32) {
        self.0.emit(serde_json::json!({"terminated": error}));
    }
}
