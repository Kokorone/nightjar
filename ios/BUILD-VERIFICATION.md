# iOS 0.2.2 build verification

This build replaces Apple's on-screen controller with a port of Nightjar's original Android modern gamepad and fixes the false error after a successful Quit. The user reports that 0.2.1 signs successfully, streams well and displays 50 Mbps. The new touch controls and quit fix have not yet been validated on that physical device.

| Check | Result |
| --- | --- |
| Binary source commit | `8172240cbfb5d579a6ab7edcc5668dfd9963de44` |
| Workflow | [macOS iOS IPA run](https://github.com/Kokorone/nightjar/actions/runs/46788647880) |
| Runner / targets | macOS 15 Intel; arm64 iPhoneOS device; separate x86_64 Simulator |
| Version / build | 0.2.2 / 5 |
| Rust bridge/UI tests | 11 passed locally and on macOS; includes prior scrolling/navigation/bitrate regressions and native touch ABI |
| Original touch policy | 4 tests passed locally and on macOS: Android default geometry, face chords/D-pad, independent contacts/release/stick clicks, layout codec/presets |
| Quit lifecycle | C test passed: intentional termination before HTTP response, duplicate confirmation and normal termination |
| Controller merge | C test passed: buttons OR, maximum triggers, stronger whole stick vector, minimum signed axis |
| Other checks | Shared AV1 test, 3 packaging tests, Annex B parser, HID and native ABI checks passed |
| Rust Clippy | Passed locally with warnings denied |
| Native syntax | Both device and Simulator adapters checked against Apple SDK |
| Device build | Optimized arm64 Rust library and Xcode iPhoneOS app succeeded |
| Simulator launch | Native Metal UI rendered at least 60 frames and remained alive |
| Touch adapter smoke | Resting and pressed modes passed simultaneous stick/face/trigger, independent release, layout round trip, real editor Save/Cancel, Figtree registration and landscape captures |
| Visual review | Actual native resting/pressed control screenshots reviewed against the original source geometry and skin |
| Metal buffer reuse | 8 buffer allocations at steady sample; 0 recent growths; visible meshes submitted |
| Icon / font / scenes | Compiled AppIcon, original Figtree font bytes, UIAppFonts and NJScene manifest verified in IPA |
| IPA / executable | Valid ZIP CRC, Payload/Nightjar.app, arm64 iPhoneOS Mach-O, com.butterpollo.client |
| Minimum iOS / SDK | 16.0.0 / 18.5.0 |
| Signature / profile | Unsigned; no provisioning profile or enterprise credentials |
| Dependencies / notices | Apple system libraries only; Nightjar GPL-3.0, Opus BSD and Figtree OFL bundled |

Unsigned IPA: **6,857,175 bytes**. SHA-256:

```text
9b36d5cb160f2a69e079be1d3c87333a9b944a56de7a3ade3959f14b905aa9cf
```

[Direct IPA](https://github.com/Kokorone/nightjar/releases/download/ios-v0.2.2/Nightjar-0.2.2-unsigned.ipa) · [ZIP wrapper](https://github.com/Kokorone/nightjar/releases/download/ios-v0.2.2/Nightjar-iOS-0.2.2-download.zip). Extract the IPA before signing. Use the same working signing identity and bundle identifier to preserve pairing/settings.

## Evidence and limits

The simulator harness is excluded from the device target. Its captures show the real UIKit controls over a blank stream surface, with no test PCs or games. The touch previews are rotated into landscape for reading; the controls are unaltered. Raw captures remain in the linked workflow artifact. The build retains the 0.2.1 scrolling, navigation, bitrate, icon and Metal improvements. Simulator timings and requested refresh do not measure phone FPS or stream performance.

The standard modern gamepad and core layout editor are ported. Full Pad Studio cluster reconstruction, Steam touch/back/grip controls, pointer/WASD/custom bindings and per-controller layouts remain pending; see [touch controls](TOUCH-CONTROLS.md) and [feature parity](FEATURE-PARITY.md). Physical-device acceptance, including a real host Quit response, remains in [device testing](DEVICE-TESTING.md).

Signing/rebuilding changes the checksum. The release tag includes later verification documentation; reproduce the executable from the binary source commit above. The source archive contains complete corresponding source and documentation. No JIT/private entitlement is required or added. See the [build/signing guide](README.md).
