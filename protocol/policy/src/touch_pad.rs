//! Nightjar's standard touch gamepad, ported from Android's PadLayoutDefaults,
//! PadLayoutCodec, PadInput and PadStickHandler. Coordinates are logical points
//! (Android dp); stick geometry/mapping uses the existing shared `stick` spec.
use crate::stick;

pub const COUNT: usize = 24;
pub const NAMES: [&str; COUNT] = [
    "LEFT_STICK",
    "RIGHT_STICK",
    "DPAD",
    "FACE",
    "LB",
    "RB",
    "LT",
    "RT",
    "L3",
    "R3",
    "SELECT",
    "START",
    "HOME",
    "TOUCHPAD",
    "WASD",
    "POINTER_PAD",
    "A",
    "B",
    "X",
    "Y",
    "DPAD_UP",
    "DPAD_DOWN",
    "DPAD_LEFT",
    "DPAD_RIGHT",
];
pub const FACE_CENTERS: [(f32, f32); 4] = [(0.5, 0.78), (0.78, 0.5), (0.22, 0.5), (0.5, 0.22)];
pub const FACE_FLAGS: [u32; 4] = [0x1000, 0x2000, 0x4000, 0x8000];
pub const FLAGS: [u32; COUNT] = [
    0x40, 0x80, 0, 0, 0x100, 0x200, 0, 0, 0x40, 0x80, 0x20, 0x10, 0x400, 0x100000, 0, 0, 0x1000,
    0x2000, 0x4000, 0x8000, 1, 2, 4, 8,
];

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Spec {
    pub center: Option<(f32, f32)>,
    pub width: f32,
    pub height: f32,
    pub opacity: u32,
    pub hidden: bool,
    pub reach: f32,
}
impl Spec {
    pub fn default_for(i: usize) -> Self {
        Self {
            center: None,
            width: 1.0,
            height: 1.0,
            opacity: 100,
            hidden: i >= 14,
            reach: 1.0,
        }
    }
}
#[derive(Clone, Debug, PartialEq)]
pub struct Layout {
    pub specs: [Spec; COUNT],
    pub glyph: u32,
    pub swapped: bool,
}
impl Default for Layout {
    fn default() -> Self {
        Self {
            specs: std::array::from_fn(Spec::default_for),
            glyph: 0,
            swapped: false,
        }
    }
}
#[derive(Default, Clone, Copy, Debug, PartialEq)]
pub struct BoxRect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}
impl Layout {
    pub fn preset(&mut self, minimal: bool) {
        self.specs = std::array::from_fn(Spec::default_for);
        if minimal {
            for (i, spec) in self.specs.iter_mut().enumerate() {
                spec.hidden = !matches!(i, 0..=3 | 10 | 11);
            }
        }
    }
    pub fn shown(&self, i: usize) -> bool {
        i < COUNT
            && i != 14
            && i != 15
            && !self.specs[i].hidden
            && (!(16..20).contains(&i) || self.specs[3].hidden)
            && (!(20..24).contains(&i) || self.specs[2].hidden)
    }
    pub fn base(i: usize) -> (f32, f32) {
        match i {
            0 => (0.42, 0.42),
            1 => (0.34, 0.34),
            2 => (0.30, 0.30),
            3 => (0.40, 0.40),
            4..=7 | 13 => (0.25, 0.12),
            8 | 9 => (0.13, 0.13),
            16..=19 => (0.40 * 2.0 * 0.19, 0.40 * 2.0 * 0.19),
            20 | 21 => (0.30 * 0.34, 0.30 * ((1.0 - 0.34) / 2.0 + 0.07)),
            22 | 23 => (0.30 * ((1.0 - 0.34) / 2.0 + 0.07), 0.30 * 0.34),
            _ => (0.11, 0.11),
        }
    }
    fn size(i: usize, u: f32, s: Spec) -> (f32, f32) {
        let (w, h) = Self::base(i);
        (
            (w * u * s.width).max(if matches!(i, 4..=7 | 13) { 72.0 } else { 48.0 }),
            (h * u * s.height).max(48.0),
        )
    }
    pub fn bounds(&self, i: usize, width: f32, height: f32) -> BoxRect {
        if i >= COUNT || width <= 0.0 || height <= 0.0 {
            return BoxRect::default();
        }
        let u = width.min(height).min(440.0).min(width / 1.75);
        let spec = self.specs[i];
        let (w, h) = Self::size(i, u, spec);
        let (w, h) = (w.min(width), h.min(height));
        let (cx, cy) = spec
            .center
            .map(|(x, y)| (x * width, y * height))
            .unwrap_or_else(|| Self::center(i, width, height, u));
        BoxRect {
            x: (cx - w / 2.0).clamp(0.0, width - w),
            y: (cy - h / 2.0).clamp(0.0, height - h),
            w,
            h,
        }
    }
    fn center(i: usize, w: f32, h: f32, u: f32) -> (f32, f32) {
        let sz = |i| Self::size(i, u, Spec::default_for(i));
        let (pw, ph) = sz(6);
        let round = sz(12).0;
        let click = sz(8).0;
        let row = (0.17 * u).max(round + 8.0);
        let click_top = h - 0.035 * u - click - 0.02 * u;
        let stick_top = (h - 0.44 * u).min(click_top - sz(0).1 / 2.0) - sz(0).1 / 2.0;
        let top = (0.06 * u)
            .max(64.0)
            .min((0.04 * u).max(stick_top - 2.0 * ph - 6.0));
        let gap = 4.0_f32.max((0.03 * u).min(stick_top - top - 2.0 * ph - 2.0));
        match i {
            0 => (0.28 * u, (h - 0.44 * u).min(click_top - sz(i).1 / 2.0)),
            1 => (w - 0.68 * u, h - 0.19 * u),
            2 => (0.66 * u, h - 0.17 * u),
            3 => (w - 0.27 * u, (h - 0.44 * u).min(click_top - sz(i).1 / 2.0)),
            6 => (0.045 * u + pw / 2.0, top + ph / 2.0),
            4 => (0.045 * u + pw / 2.0, top + ph + gap + ph / 2.0),
            7 => (w - 0.045 * u - pw / 2.0, top + ph / 2.0),
            5 => (w - 0.045 * u - pw / 2.0, top + ph + gap + ph / 2.0),
            8 => (0.035 * u + click / 2.0, h - 0.035 * u - click / 2.0),
            9 => (w - 0.035 * u - click / 2.0, h - 0.035 * u - click / 2.0),
            10 => (w / 2.0 - row, 0.035 * u + round / 2.0),
            11 => (w / 2.0 + row, 0.035 * u + round / 2.0),
            12 => (w / 2.0, 0.035 * u + round / 2.0),
            13 => (w / 2.0, 0.035 * u + round + (0.02 * u).max(8.0) + ph / 2.0),
            16..=19 => {
                let (c, cy) = Self::center(3, w, h, u);
                let (fx, fy) = FACE_CENTERS[i - 16];
                let (sx, sy) = sz(3);
                (c + (fx - 0.5) * sx, cy + (fy - 0.5) * sy)
            }
            20..=23 => {
                let (c, cy) = Self::center(2, w, h, u);
                let (sx, sy) = sz(2);
                let dx = if i == 22 {
                    -1.0
                } else if i == 23 {
                    1.0
                } else {
                    0.0
                };
                let dy = if i == 20 {
                    -1.0
                } else if i == 21 {
                    1.0
                } else {
                    0.0
                };
                (c + dx * sx * 0.335, cy + dy * sy * 0.335)
            }
            _ => (w / 2.0, h / 2.0),
        }
    }
    pub fn split(&mut self, cluster: usize, w: f32, h: f32) {
        let members = if cluster == 3 { 16..20 } else { 20..24 };
        let b = self.bounds(cluster, w, h);
        for (n, i) in members.enumerate() {
            let (fx, fy) = if cluster == 3 {
                FACE_CENTERS[n]
            } else {
                [(0.5, 0.165), (0.5, 0.835), (0.165, 0.5), (0.835, 0.5)][n]
            };
            self.specs[i] = Spec {
                center: Some(((b.x + fx * b.w) / w, (b.y + fy * b.h) / h)),
                hidden: false,
                ..Spec::default_for(i)
            };
        }
        self.specs[cluster].hidden = true;
    }
    pub fn join(&mut self, cluster: usize) {
        for i in if cluster == 3 { 16..20 } else { 20..24 } {
            self.specs[i].hidden = true;
        }
        self.specs[cluster].hidden = false;
    }
    pub fn encode(&self) -> String {
        let mut s = String::from("v1");
        if self.glyph != 0 {
            s.push_str(if self.glyph == 1 {
                "|glyph=playstation"
            } else {
                "|glyph=nintendo"
            });
        }
        if self.swapped {
            s.push_str("|faces=swapped");
        }
        for (i, p) in self.specs.iter().enumerate() {
            if *p == Spec::default_for(i) {
                continue;
            }
            let (x, y) = p
                .center
                .map(|(x, y)| (format!("{x:.4}"), format!("{y:.4}")))
                .unwrap_or(("-".into(), "-".into()));
            s.push_str(&format!(
                "|{},{x},{y},{:.3},{},{},{:.3},{:.3},{:.2}",
                NAMES[i],
                p.width.max(p.height),
                p.opacity,
                u8::from(p.hidden),
                p.width,
                p.height,
                p.reach
            ));
        }
        s
    }
    pub fn decode(text: &str) -> Result<Self, &'static str> {
        if text.len() > 65536 {
            return Err("Layout exceeds 64 KiB");
        }
        let mut parts = text.split('|');
        if !matches!(parts.next(), Some("v1" | "v2")) {
            return Err("Not a Nightjar controller layout");
        }
        let mut l = Self::default();
        for token in parts {
            if token.starts_with("zone=") || token.starts_with("kbm=") {
                return Err(
                    "Custom touch zones and keyboard/mouse bindings are not supported on iOS yet",
                );
            }
            if let Some(g) = token.strip_prefix("glyph=") {
                l.glyph = match g {
                    "playstation" => 1,
                    "nintendo" => 2,
                    _ => 0,
                };
                continue;
            }
            if token == "faces=swapped" {
                l.swapped = true;
                continue;
            }
            let f: Vec<_> = token.split(',').collect();
            if f.len() < 6 {
                continue;
            }
            if matches!(
                f[0],
                "LEFT_PAD" | "RIGHT_PAD" | "L4" | "L5" | "R4" | "R5" | "LEFT_GRIP" | "RIGHT_GRIP"
            ) && f[5] != "1"
            {
                return Err("Steam Controller touch extensions are not supported on iOS yet");
            }
            let Some(i) = NAMES.iter().position(|n| *n == f[0]) else {
                continue;
            };
            let num = |n: usize| {
                f.get(n)
                    .and_then(|v| v.parse::<f32>().ok())
                    .filter(|v| v.is_finite())
            };
            let Some(scale) = num(3) else {
                continue;
            };
            let Some(opacity) = num(4) else {
                continue;
            };
            if matches!(i, 14 | 15) && f[5] != "1" {
                return Err(
                    "This layout includes keyboard or mouse controls not yet supported on iOS",
                );
            }
            let center = num(1)
                .zip(num(2))
                .map(|(x, y)| (x.clamp(0.0, 1.0), y.clamp(0.0, 1.0)));
            l.specs[i] = Spec {
                center,
                width: num(6).unwrap_or(scale).clamp(0.5, 100.0),
                height: num(7).unwrap_or(scale).clamp(0.5, 100.0),
                opacity: opacity.clamp(0.0, 100.0) as u32,
                hidden: f[5] == "1",
                reach: num(8).unwrap_or(1.0).clamp(1.0, 3.0),
            };
        }
        Ok(l)
    }
}

pub fn face(x: f32, y: f32, w: f32, h: f32, swapped: bool) -> u32 {
    if w <= 0.0 || h <= 0.0 {
        return 0;
    }
    let (x, y) = (x / w, y / h);
    if (x - 0.5).hypot(y - 0.5) < 0.10 {
        return 0;
    }
    let mut ds = [(0usize, 0.0); 4];
    for (i, (cx, cy)) in FACE_CENTERS.iter().enumerate() {
        ds[i] = (i, (x - cx).hypot(y - cy));
    }
    ds.sort_by(|a, b| a.1.total_cmp(&b.1));
    if ds[0].1 > 0.30 {
        return 0;
    }
    let order = if swapped { [1, 0, 3, 2] } else { [0, 1, 2, 3] };
    let mut flags = FACE_FLAGS[order[ds[0].0]];
    if ds[1].1 <= 0.30 && ds[1].1 - ds[0].1 < 0.07 {
        flags |= FACE_FLAGS[order[ds[1].0]];
    }
    flags
}
pub fn dpad(x: f32, y: f32, w: f32, h: f32) -> u32 {
    if w <= 0.0 || h <= 0.0 {
        return 0;
    }
    let (x, y) = ((x - w / 2.0) / (w / 2.0), (h / 2.0 - y) / (h / 2.0));
    if x.hypot(y) < 0.25 {
        return 0;
    }
    let angle = y.atan2(x).to_degrees();
    let mut f = 0;
    for (target, flag) in [(90.0, 1), (-90.0, 2), (180.0, 4), (0.0, 8)] {
        let delta = (angle - target + 180.0).rem_euclid(360.0) - 180.0;
        if delta.abs() < 67.5 {
            f |= flag;
        }
    }
    f
}
#[derive(Clone, Copy, Default, Debug, PartialEq)]
pub struct Report {
    pub buttons: u32,
    pub lt: u8,
    pub rt: u8,
    pub lx: i16,
    pub ly: i16,
    pub rx: i16,
    pub ry: i16,
}
#[derive(Clone, Copy, Default)]
pub struct Visual {
    pub flags: u32,
    pub x: f32,
    pub y: f32,
    pub origin: (f32, f32),
    pub active: bool,
    pub press: [f32; 4],
    pub animating: bool,
}
struct Finger {
    id: u64,
    control: usize,
    origin: (f32, f32),
    point: (f32, f32),
    down: f64,
    push: f32,
    click: bool,
}
pub struct Deck {
    pub layout: Layout,
    pub width: f32,
    pub height: f32,
    pub floating: bool,
    pub deadzone: f32,
    fingers: Vec<Finger>,
    last_tap: [f64; 2],
    released: [[f64; 4]; COUNT],
}
impl Default for Deck {
    fn default() -> Self {
        Self {
            layout: Layout::default(),
            width: 1.0,
            height: 1.0,
            floating: true,
            deadzone: 0.08,
            fingers: Vec::new(),
            last_tap: [0.0; 2],
            released: [[-10.0; 4]; COUNT],
        }
    }
}
impl Deck {
    pub fn clear(&mut self) {
        self.fingers.clear();
        self.last_tap = [0.0; 2];
        self.released = [[-10.0; 4]; COUNT];
    }
    fn input(&self, f: &Finger) -> (u32, f32, f32) {
        let b = self.layout.bounds(f.control, self.width, self.height);
        match f.control {
            0 | 1 => {
                let (x, y) = stick::deflection(
                    f.point.0 - f.origin.0,
                    f.origin.1 - f.point.1,
                    stick::travel(b.w.min(b.h)),
                    self.deadzone,
                );
                (if f.click { FLAGS[f.control] } else { 0 }, x, y)
            }
            2 => (dpad(f.point.0, f.point.1, b.w, b.h), 0.0, 0.0),
            3 => (
                face(f.point.0, f.point.1, b.w, b.h, self.layout.swapped),
                0.0,
                0.0,
            ),
            i => (FLAGS[i], 0.0, 0.0),
        }
    }
    fn flags(&self, i: usize) -> u32 {
        self.fingers
            .iter()
            .filter(|f| f.control == i)
            .fold(0, |flags, f| flags | self.input(f).0)
    }
    fn held_parts(&self, i: usize) -> u32 {
        let flags = self.flags(i);
        match i {
            3 => {
                let o = if self.layout.swapped {
                    [1, 0, 3, 2]
                } else {
                    [0, 1, 2, 3]
                };
                o.iter().enumerate().fold(0, |bits, (n, j)| {
                    bits | if flags & FACE_FLAGS[*j] != 0 {
                        1 << n
                    } else {
                        0
                    }
                })
            }
            2 => [1, 2, 4, 8].iter().enumerate().fold(0, |bits, (n, f)| {
                bits | if flags & f != 0 { 1 << n } else { 0 }
            }),
            6 | 7 => u32::from(self.fingers.iter().any(|f| f.control == i)),
            _ => u32::from(flags != 0),
        }
    }
    /// phase: 0 down, 1 move, 2 up, 3 cancel; coordinates are local to the control box.
    pub fn event(&mut self, i: usize, id: u64, phase: u32, x: f32, y: f32, time: f64) -> bool {
        if i >= COUNT || !x.is_finite() || !y.is_finite() || !time.is_finite() {
            return false;
        }
        let before = self.held_parts(i);
        if phase == 0 {
            if !self.layout.shown(i)
                || self.fingers.len() >= 32
                || self.fingers.iter().any(|f| f.id == id)
                || i < 2 && self.fingers.iter().any(|f| f.control == i)
            {
                return false;
            }
            let b = self.layout.bounds(i, self.width, self.height);
            let origin = if i < 2 && self.floating {
                (x, y)
            } else {
                (b.w / 2.0, b.h / 2.0)
            };
            let click = i < 2
                && self.last_tap[i] > 0.0
                && time >= self.last_tap[i]
                && time - self.last_tap[i] <= 0.3;
            self.fingers.push(Finger {
                id,
                control: i,
                origin,
                point: (x, y),
                down: time,
                push: 0.0,
                click,
            });
        } else {
            let Some(n) = self
                .fingers
                .iter()
                .position(|f| f.id == id && f.control == i)
            else {
                return false;
            };
            if phase == 1 {
                self.fingers[n].point = (x, y);
            } else {
                let f = self.fingers.remove(n);
                if i < 2 {
                    self.last_tap[i] =
                        if phase == 2 && !f.click && time - f.down <= 0.2 && f.push < 0.5 {
                            time
                        } else {
                            0.0
                        };
                }
            }
        }
        if let Some(n) = self
            .fingers
            .iter()
            .position(|f| f.id == id && f.control < 2)
        {
            let (_, x, y) = self.input(&self.fingers[n]);
            self.fingers[n].push = self.fingers[n].push.max(x.hypot(y));
        }
        let after = self.held_parts(i);
        for (n, released) in self.released[i].iter_mut().enumerate() {
            if before & (1 << n) != 0 && after & (1 << n) == 0 {
                *released = time;
            }
        }
        true
    }
    pub fn visual(&self, i: usize, time: f64) -> Visual {
        if i >= COUNT {
            return Visual::default();
        }
        let mut v = Visual {
            flags: self.flags(i),
            ..Visual::default()
        };
        let held = self.held_parts(i);
        if let Some(f) = self.fingers.iter().find(|f| f.control == i) {
            let (_, x, y) = self.input(f);
            v.x = x;
            v.y = y;
            v.origin = f.origin;
            v.active = true;
        }
        for n in 0..4 {
            v.press[n] = if held & (1 << n) != 0 {
                1.0
            } else {
                let rest = (1.0 - ((time - self.released[i][n]) / 0.12) as f32).clamp(0.0, 1.0);
                rest * rest
            };
            v.animating |= held & (1 << n) == 0 && v.press[n] > 0.0;
        }
        v
    }
    pub fn report(&self) -> Report {
        let mut r = Report::default();
        for f in &self.fingers {
            let (flags, x, y) = self.input(f);
            r.buttons |= flags;
            match f.control {
                0 => {
                    r.lx = (x * 32767.0) as i16;
                    r.ly = (y * 32767.0) as i16
                }
                1 => {
                    r.rx = (x * 32767.0) as i16;
                    r.ry = (y * 32767.0) as i16
                }
                6 => r.lt = 255,
                7 => r.rt = 255,
                _ => {}
            }
        }
        r
    }
}

#[cfg(test)]
mod tests;
