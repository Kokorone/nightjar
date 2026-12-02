# Nightjar iOS 0.2.2 — Nightjar touch controls and quit fix

This fork runs Nightjar's **original shared launcher and Control Center** on iPhone/iPad, using a native Metal renderer. It replaces the first IPA's UIKit PC/game tables. Home, library, PC pages, artwork, Figtree typography, Obsidian Ruby / Alabaster themes, translations, profiles, and settings come from the upstream Rust UI.

[Download iOS 0.2.2](https://github.com/Kokorone/nightjar/releases/tag/ios-v0.2.2) · [Source branch](https://github.com/Kokorone/nightjar/tree/ios-port) · [Build/download](https://github.com/Kokorone/nightjar/actions/workflows/ios.yml) · [Feature parity](FEATURE-PARITY.md) · [Build verification](BUILD-VERIFICATION.md)

This is a substantial experimental port, **not complete feature parity**. The matrix records implemented adapters and remaining work. The user reports that 0.2.1 signs successfully, streams well and displays 50 Mbps. The new touch adapter and quit fix still need the same device check.

## Changes in 0.2.2 (build 5)

- The on-screen gamepad now ports Nightjar's original Android modern controls, including its default geometry, Obsidian Ruby rendering, multi-touch rules and core layout editing. See [touch controls and source mapping](TOUCH-CONTROLS.md) for usage and remaining Pad Studio extensions.
- Successful Quit no longer gets interrupted by its own stream-termination cleanup before the host can return success. Genuine host errors remain visible.
- UIKit control views update only when input or release animation changes; physical and touch input are merged before reports are sent.
- Scrolling, navigation, bitrate display, app icon and Metal buffer reuse fixes from 0.2.1 are retained.

### Earlier 0.2.1 changes

- The app uses a scene-backed window and a GameController event view controller for physical controller input.
- Session and graphics has a pinned Back to controls action. Resume and Return to stream clear the subpage, so other tabs work after reopening.
- The in-stream bitrate control starts from the resolved automatic/profile/negotiated target, sends edits on commit, and displays the host-acknowledged target. PCs without live bitrate support get a disabled control and a reconnect explanation. Runtime edits do not overwrite saved automatic or profile settings.
- The home-screen icon comes from the upstream Nightjar store icon, compiled as an iOS AppIcon asset.
- Settings scrolling stays in place after lifting the finger and starting another swipe. Touch release/cancellation now clears the simulated pointer, so a new touch cannot become a large unintended drag.
- The launcher and Control Center request the screen's refresh rate instead of being capped at 30 FPS. Actual FPS still depends on device load, power mode and system scheduling.
- Metal reuses three sets of vertex/index buffers, growing them only when necessary. Meshes share packed uploads, and Rust reuses its vertex conversion storage. Layout/tessellation happens before acquiring the drawable.
- The simulator check renders at least 60 frames and checks that GPU buffer allocations stop growing after warm-up. Its CPU timings are diagnostic samples from a simulator with a development Rust library, not phone performance measurements.

**[Direct unsigned IPA](https://github.com/Kokorone/nightjar/releases/download/ios-v0.2.2/Nightjar-0.2.2-unsigned.ipa)** · **[ZIP download](https://github.com/Kokorone/nightjar/releases/download/ios-v0.2.2/Nightjar-iOS-0.2.2-download.zip)** (extract the IPA before signing).

## Interface previews

These are reproducible CPU renders of the original UI with upstream demo fixtures. The device IPA has real hosts only.

<img src="previews/home-phone.png" width="260" alt="Original Nightjar Home on a phone"> <img src="previews/settings-phone.png" width="260" alt="Phone settings layout">

![Original Control Center](previews/control-center.png)

[Actual native simulator first launch](previews/simulator-first-launch.png) (empty sandbox, no demo games).

The original modern touch gamepad, captured from the actual iOS adapter over a blank stream surface:

![Nightjar touch controls at rest](previews/touch-controls.png)
![Nightjar touch controls with a stick, face chord and trigger held](previews/touch-controls-pressed.png)

## Download and install without a Mac

1. Download the IPA or ZIP from [the iOS 0.2.2 release](https://github.com/Kokorone/nightjar/releases/tag/ios-v0.2.2). For a fresh build, open **Actions → iOS IPA** on this fork. Select the latest successful run for `ios-port` (or choose **Run workflow**).
2. Download **Nightjar-iOS-unsigned** from Artifacts and extract `Nightjar-unsigned.ipa`.
3. Sign it with your existing enterprise signing tool, certificate, **and matching provisioning profile**. Install it using that tool.
4. Keep the same bundle identifier and signing identity when upgrading to preserve the app's saved pairing/configuration. The repository uses `com.butterpollo.client`; a signing tool that rewrites it must do so consistently.
5. Allow Local Network access. Enable microphone permission only if you want to send voice to the PC.

The workflow builds on GitHub's Mac runner; your computer needs no Xcode. Signing remains local to your signing tool. No certificate, private key, profile, password, or signing service is committed or sent to Actions.

The code is compiled ahead of time and does not require JIT. No private/JIT entitlements are added. Use the same signing setup that worked with the first IPA.

If an earlier in-stream slider saved **1 Mbps** into Video settings, turn **Automatic bitrate** back on or choose your desired manual bitrate before reconnecting. This update preserves explicitly saved settings; the active stream's target and actual network traffic are different quantities.

## Using this build

- **PCs:** Bonjour discovers hosts advertising `_nvstream._tcp`; Add PC also accepts a hostname/IP, optional port, or a confirmed pairing link. Enter the generated PIN on the PC, or use OTP pairing where offered. Pairing identity and host certificate pins from the first IPA are reused.
- **Home/library:** Original merged library, Continue, favorites, hidden games, store filters, collections and game/PC pages. Host-supplied cover art is cached; original ambient color washes are baked on background workers.
- **Settings/profiles:** Set resolution, refresh rate/FPS, bitrate, H.264/HEVC/AV1, HDR/10-bit SDR, audio layout, microphone, scaling, controller mappings/dead zones, language and appearance. Per-PC, per-game and manual profile settings are persisted. Unimplemented media settings are omitted.
- **Streaming:** The `•••` button opens the original Control Center. Start+Back on a controller also opens it; bumpers change its tabs. Disconnect leaves the game running, unless you explicitly enabled Quit on leave for it. Quit game asks before closing the PC game.
- **Input:** Physical controllers and the original Nightjar touch gamepad, touch trackpad, tap clicks, two-finger scrolling, absolute pointer mode, physical keyboard/mouse, and portable keyboard shortcuts. Controller Studio stores mappings used by the native input bridge. [Touch layout editing](TOUCH-CONTROLS.md) supports the standard gamepad controls; advanced controller extensions remain in the parity matrix.
- **Files:** On a host offering Files/shared folders, use its original PC page. iOS's document picker selects uploads. Downloads appear in **Files → On My iPhone/iPad → Nightjar → Downloads**. Files transfer workers provide progress/cancel/retry.
- **Host extras:** Original Session and graphics and Party Audio panels; cooperative sessions, neural rendering and shared folders from PC/game pages. Host permissions and capabilities determine availability. Power actions use upstream confirmation/token flows.

H.264 is the baseline. HEVC/AV1 are advertised only when VideoToolbox reports hardware decode support. The host must offer the selected format. HDR presentation, surround routes/downmix, microphone and controller haptics require device testing. Change codec/resolution/HDR/audio-layout settings before reconnecting. Microphone must be enabled before starting to negotiate its channel.

## Build and checks

On macOS, install Xcode with its iOS platform, Rust stable, CMake and XcodeGen:

```sh
bash ios/build.sh              # unsigned arm64 device IPA
bash ios/smoke.sh              # simulator build, launch, process check and screenshot
cd protocol
cargo test --locked -p nightjar-ios
cargo test --locked -p nightjar-policy touch_pad::
cargo test --locked -p nightjar-core video::apple::tests
cargo clippy --locked -p nightjar-ios --all-targets -- -D warnings
cd ..
python3 -m unittest discover -s ios/tests -v
clang -std=c11 -Wall -Wextra -Werror ios/tests/annexb.c -o /tmp/annexb && /tmp/annexb
clang -std=c11 -Wall -Wextra -Werror ios/tests/keyboard.c -o /tmp/keyboard && /tmp/keyboard
clang -std=c11 -Wall -Wextra -Werror ios/tests/quit_request.c -o /tmp/quit && /tmp/quit
clang -std=c11 -Wall -Wextra -Werror ios/tests/pad_merge.c -o /tmp/pad-merge && /tmp/pad-merge
```

The deployment target is iOS 16. Xcode uses the runner's installed SDK. The requested device is an iPhone 18 Pro Max running iOS 27.2.1; a CI build or simulator launch does not verify that physical combination.

Optional reproducible UI previews use upstream demo fixtures **only in a separate capture executable**:

```sh
cd protocol
cargo run --locked -p nightjar-ios --features ui-capture --bin capture-ios-ui -- /tmp/nightjar-previews
```

The device IPA is built without `ui-capture`; no fake PCs/games are installed. Preview PNGs illustrate layout, not a tested live stream.

## Architecture and acceptance

See [architecture](ARCHITECTURE.md), [feature matrix](FEATURE-PARITY.md), and [device acceptance](DEVICE-TESTING.md). The C ABI specifies pointer ownership and thread rules in `ios/Nightjar/Bridge.h`. The shell serializes engine operations, runs host panels/transfers separately, and keeps audio rendering allocation-free through a bounded ring.

Nightjar is GPL-3.0-only. Preserve `LICENSE.txt` and corresponding source when distributing. The app bundles Nightjar, Opus and Figtree notices. Original desktop/Android features described in the root README apply to iOS only as recorded in the matrix.
