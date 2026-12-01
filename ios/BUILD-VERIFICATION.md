# iOS 0.2.1 build verification

Device binary built on December 1, 2026 (Pacific time). This update fixes settings touch scrolling, stream-menu return state, bitrate target display and controller presentation, adds the original app icon, and removes the 30 FPS UI cap. It also replaces per-mesh GPU buffer allocation with reusable packed uploads. Physical-device UI FPS has not been measured in this session.

| Check | Result |
| --- | --- |
| Binary source commit | `f7a816e05c4c480fdeb32195e0958f09d763ca5c` |
| Workflow | [iOS IPA run 46603477040](https://github.com/Kokorone/nightjar/actions/runs/46603477040) |
| Runner | macOS 15 Intel; arm64 iPhoneOS device target, separate x86_64 Simulator target |
| Version / build | 0.2.1 / 4 |
| Rust bridge/UI tests | 10 passed locally and on macOS; includes settings scrolling after release/cancel, settling and another touch, mesh/texture ABI, rotation, keyboard focus and controller mapping |
| Shared AV1 configuration test | Passed on macOS |
| Packaging / C checks | 3 packaging tests; Annex B, HID mapping and vertex/controller ABI checks passed |
| Rust Clippy | Passed locally with warnings denied |
| Native device build | Optimized Rust arm64 library and Xcode iPhoneOS app built successfully |
| Simulator smoke | Installed/launched; at least 60 native Metal frames submitted; process remained alive; screenshot visually reviewed |
| Virtual controller | Native simulator connected and disconnected the system on-screen controller twice; gamepad profile appeared; process remained alive |
| Navigation / bitrate regression | Actual touch Resume → reopen → Picture tab and Back to controls → Audio tab passed; automatic/profile/negotiated/acknowledged bitrate and refusal paths passed |
| App icon / scenes | Compiled AppIcon resources and scene manifest verified in the device IPA |
| Metal buffer reuse | 8 total buffer allocations at the steady sample; 0 growths during its latest 30 frames, with visible mesh submissions |
| UI refresh | Requests attached display maximum; ProMotion plist flag retained. Requested refresh is not a measured FPS result |
| IPA layout / CRC | Valid `Payload/Nightjar.app/`; executable/plist and ZIP CRCs checked |
| Executable / bundle | arm64 iPhoneOS Mach-O; `com.butterpollo.client` |
| Minimum iOS / SDK | 16.0.0 / 18.5.0 |
| Signature / profile | Unsigned; no embedded provisioning profile or enterprise credentials |
| Dynamic dependencies | Apple system libraries/frameworks only |
| Notices | Nightjar GPL-3.0, Opus BSD, Figtree OFL |
| Static metadata | Project/workflow YAML, plist and committed shell-script LF endings checked |

Unsigned IPA: **6,801,114 bytes**. SHA-256:

```text
d19ea3bc090c8969bdbbd3e2018530e287b8b5f5abb42b454d8ae0d7271190e0
```

[Direct IPA](https://github.com/Kokorone/nightjar/releases/download/ios-v0.2.1/Nightjar-0.2.1-unsigned.ipa) · [ZIP wrapper](https://github.com/Kokorone/nightjar/releases/download/ios-v0.2.1/Nightjar-iOS-0.2.1-download.zip). The ZIP contains the exact same IPA, its checksum and signing instructions. Extract the IPA before signing.

## Scope of the evidence

The first attempt, [run 46595702447](https://github.com/Kokorone/nightjar/actions/runs/46595702447), failed before executing any steps because GitHub could not acquire a hosted ARM Mac runner. Pinning the official `macos-15-intel` label allowed the completed run above to start; the distributed device architecture remains arm64.

The touch regression failed before `PointerGone` was sent on release/cancellation and passes with the fix. The simulator's `--ui-diagnostics` samples verify steady GPU buffer reuse. Its CPU timings use a development Rust library and are not performance measurements from the optimized device IPA or a phone.

No stream or UI FPS has been measured on the user's iPhone 18 Pro Max / iOS 27.2.1 in this session. Negotiated stream FPS is unchanged. HEVC/AV1/HDR, surround, microphone, haptics, host integrations and recovery still need the [device acceptance checklist](DEVICE-TESTING.md). Feature completeness remains in the [parity matrix](FEATURE-PARITY.md).

Signing or rebuilding changes the checksum. The release tag includes later verification documentation; use the binary source commit above to reproduce this exact executable. The source archive includes the complete corresponding code and documentation.

Use the [build/signing guide](README.md) and the same working enterprise signing setup. No JIT/private entitlements are required or added.
