use super::*;
#[test]
fn android_default_landscape_geometry_and_small_screen_bounds() {
    let l = Layout::default();
    // PadLayoutDefaults at 844 x 390 dp: the original Xbox-style staggered layout.
    for (i, expected) in [
        (0, [27.3, 136.5, 163.8, 163.8]),
        (1, [512.5, 249.6, 132.6, 132.6]),
        (2, [198.9, 265.2, 117.0, 117.0]),
        (3, [660.7, 140.4, 156.0, 156.0]),
        (6, [17.55, 34.5, 97.5, 48.0]),
    ] {
        let b = l.bounds(i, 844.0, 390.0);
        for (a, e) in [b.x, b.y, b.w, b.h].into_iter().zip(expected) {
            assert!((a - e).abs() < 0.002, "control {i}: {a} != {e}");
        }
    }
    for (w, h) in [
        (320.0, 568.0),
        (430.0, 900.0),
        (900.0, 430.0),
        (1024.0, 768.0),
    ] {
        for i in 0..COUNT {
            let b = l.bounds(i, w, h);
            assert!(b.x >= 0.0 && b.y >= 0.0 && b.x + b.w <= w + 0.001 && b.y + b.h <= h + 0.001);
            assert!(b.w >= 48.0 && b.h >= 48.0);
        }
    }
}
#[test]
fn original_face_chords_dpad_dead_middle_and_glyph_independence() {
    assert_eq!(face(50.0, 78.0, 100.0, 100.0, false), 0x1000);
    assert_eq!(face(64.0, 64.0, 100.0, 100.0, false), 0x3000);
    assert_eq!(face(50.0, 50.0, 100.0, 100.0, false), 0);
    assert_eq!(face(50.0, 78.0, 100.0, 100.0, true), 0x2000);
    assert_eq!(dpad(100.0, 0.0, 100.0, 100.0), 1 | 8);
    assert_eq!(dpad(50.0, 50.0, 100.0, 100.0), 0);
}
#[test]
fn independent_fingers_release_cancel_and_stick_click_are_not_lost() {
    let mut d = Deck {
        width: 844.0,
        height: 390.0,
        ..Deck::default()
    };
    let face = d.layout.bounds(3, d.width, d.height);
    let stick = d.layout.bounds(0, d.width, d.height);
    d.event(3, 1, 0, face.w * 0.5, face.h * 0.78, 1.0);
    d.event(6, 2, 0, 30.0, 24.0, 1.0);
    d.event(0, 3, 0, stick.w * 0.5, stick.h * 0.5, 1.0);
    d.event(0, 3, 1, stick.w * 0.8, stick.h * 0.5, 1.05);
    assert_eq!(d.report().buttons, 0x1000);
    assert_eq!(d.report().lt, 255);
    assert_eq!(d.report().lx, 32767);
    d.event(3, 1, 2, face.w * 0.5, face.h * 0.78, 1.1);
    assert_eq!(d.report().buttons, 0);
    assert_eq!(d.report().lt, 255);
    assert_eq!(d.report().lx, 32767);
    d.event(0, 3, 3, stick.w * 0.8, stick.h * 0.5, 1.2);
    assert_eq!(d.report().lx, 0);
    d.clear();
    assert_eq!(d.report(), Report::default());
    d.event(0, 4, 0, 40.0, 40.0, 2.0);
    d.event(0, 4, 2, 40.0, 40.0, 2.1);
    d.event(0, 5, 0, 40.0, 40.0, 2.2);
    assert_eq!(d.report().buttons, 0x40);
    d.event(0, 5, 3, 40.0, 40.0, 2.3);
    assert_eq!(d.report(), Report::default());
    // A cancelled touch must not arm double-tap click.
    d.event(0, 6, 0, 40.0, 40.0, 2.4);
    assert_eq!(d.report().buttons, 0);
}
#[test]
fn android_wire_layout_round_trip_and_presets_preserve_glyphs() {
    let text = "v1|glyph=playstation|LEFT_STICK,0.2500,0.7500,1.250,65,0|RT,-,-,0.800,0,1";
    let mut l = Layout::decode(text).unwrap();
    assert_eq!(l.glyph, 1);
    assert_eq!(l.specs[0].center, Some((0.25, 0.75)));
    assert_eq!(l.specs[0].opacity, 65);
    assert!(!l.shown(7));
    assert_eq!(Layout::decode(&l.encode()).unwrap(), l);
    l.preset(true);
    assert_eq!(l.glyph, 1);
    assert_eq!(
        (0..COUNT).filter(|i| l.shown(*i)).collect::<Vec<_>>(),
        vec![0, 1, 2, 3, 10, 11]
    );
    l.split(3, 844.0, 390.0);
    assert!(!l.shown(3) && l.shown(16));
    l.join(3);
    assert!(l.shown(3) && !l.shown(16));
    assert!(Layout::decode("v9").is_err());
    assert!(Layout::decode("v1|WASD,-,-,1,100,0").is_err());
}
