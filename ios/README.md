# Nightjar for iOS — experimental port

This branch adds a native UIKit client around the existing `nightjar-core` Rust
engine. It is an initial implementation, not an upstream release or a verified
replacement for the Android/desktop clients. The macOS workflow has successfully
built an arm64 device IPA. Streaming behavior still needs verification on a real
iPhone or iPad; see the [build verification record](BUILD-VERIFICATION.md).

This port lives on [Kokorone/nightjar, branch ios-port](https://github.com/Kokorone/nightjar/tree/ios-port).
Use the [iOS IPA workflow](https://github.com/Kokorone/nightjar/actions/workflows/ios.yml)
to build it and inspect the latest build result. The source and documentation are
published together; signing credentials are not part of the repository.

## Current scope

- Manual PC address and configurable HTTP port.
- Existing Nightjar PIN pairing, persistent client identity and pinned host TLS.
- Host application list; launch a game or resume that same running game.
- H.264, 1920×1080 at 60 fps, 20 Mbps; native sample-buffer video playback.
- Stereo Opus through libopus and RemoteIO, including packet loss concealment.
- One physical controller through Apple's GameController framework.
- Touch trackpad, one-finger left click and two-finger right click.
- Disconnect/cancel and stop when entering the background or losing audio.

The stream engine still performs Nightjar's transport, decryption, FEC and input.
This initial native frontend does not expose the full settings/policy UI. It does
not implement automatic PC discovery, touch gamepad overlays, HDR, HEVC/AV1,
PyroWave, microphone, controller rumble, clipboard, USB forwarding or the full
Control Center. It refuses to replace a different running game.

## Build an IPA without owning a Mac

1. Fork [RamazanKara/nightjar](https://github.com/RamazanKara/nightjar/fork).
2. Push this `ios-port` branch to your fork. If you received a patch, apply it to
   the exact base listed in `PORT-STATUS.txt`, then commit the changes.
3. In the fork's **Actions** tab, enable workflows if GitHub requests it.
4. Select **iOS IPA**, choose `ios-port`, and select **Run workflow**.
5. A successful run provides **Nightjar-iOS-unsigned** under Artifacts. Download
   and extract the artifact ZIP to get `Nightjar-unsigned.ipa`.
6. Sign that IPA using your existing iOS signing tool, your enterprise certificate
   **and its matching provisioning profile**, then install it on your device.

The workflow uses GitHub's macOS runner and Xcode. It never needs a certificate,
private key or provisioning profile, and does not upload signing credentials.
The default bundle identifier stays `com.butterpollo.client`, as required by the
repository's agent instructions. Your provisioning profile must permit it; if it
does not, the signing tool must consistently rewrite and sign the bundle ID.

For a patch download, run these commands in PowerShell after creating your fork
(replace `YOUR-ACCOUNT` and the patch path):

```powershell
git clone https://github.com/YOUR-ACCOUNT/nightjar.git nightjar-ios
cd nightjar-ios
git switch -c ios-port b931bf1ab20ea43812b6ba10ede2fb28bf12c339
git apply --check C:\Downloads\nightjar-ios-port.patch
git apply C:\Downloads\nightjar-ios-port.patch
git add .github/workflows/ios.yml .gitignore docs/code-map.md ios protocol
git commit -m "Add experimental native iOS client and IPA workflow"
git push -u origin ios-port
```

An unsigned IPA cannot be installed until signed. A successful compile alone does
not prove pairing, decoding, input or performance on an actual iPhone. The stated
target is the user's iPhone 18 Pro Max / iOS 27.2.1; this combination has not been
independently confirmed or tested. The deployment target is iOS 16, and the build
uses the Xcode SDK installed on the runner rather than claiming SDK 27 support.

JIT is not required by this implementation: Rust, Objective-C and libopus are
compiled ahead of time and iOS handles H.264 decoding. No JIT or private
entitlements are added. A certificate's advertised “JIT enabled” or “PPQless”
status is not a guarantee of installation or execution, and neither capability
is assumed by the app. Do not put signing keys or passwords into the repository.

## Local macOS build

Install Xcode (including its iOS platform), Rust stable, CMake and XcodeGen, then:

```sh
bash ios/build.sh
```

Output: `ios/build/Nightjar-unsigned.ipa`. The build uses only the Rust engine and
the pinned libopus dependency; no SDL, desktop FFmpeg or Android SDK is needed.

## Checks and device acceptance

```sh
cd protocol
cargo check --locked -p nightjar-ios
cargo test --locked -p nightjar-ios
cd ..
python3 -m unittest discover -s ios/tests -v
clang -std=c11 -Wall -Wextra -Werror ios/tests/annexb.c -o /tmp/nightjar-annexb
/tmp/nightjar-annexb
```

The workflow also builds the Rust library for `aarch64-apple-ios` and compiles the
native application with Xcode. Inspect a run's logs for SDK or platform errors
before distributing its artifact.

Device acceptance still required:

- Sign/install, first launch, allow Local Network access.
- Pair with the PC, restart the app and confirm the saved identity still works.
- Confirm the host certificate remains pinned and that a changed certificate is
  refused rather than silently trusted.
- Stream a game with video and audio for at least ten minutes; check lip sync,
  responsiveness, controller mapping, touch clicks and thermal behavior.
- Cancel pairing and startup; disconnect and reconnect; repeat after Wi-Fi loss.
- Lock/background the phone and interrupt audio; verify the stream stops cleanly.
- Verify resume of the selected running game and refusal to stop a different one.

## Code and license

`protocol/ios/` contains the C bridge and `ios/Nightjar/` contains the UIKit,
video/audio and device input frontend. `Bridge.h` defines ownership/thread rules.
The app serializes blocking host requests on one worker queue. Engine callbacks
consume borrowed data synchronously; stop joins engine threads before disposing
the media backend. A bounded SPSC audio ring keeps work off the real-time thread.

Nightjar is GPL-3.0-only; keep `LICENSE.txt` and the corresponding source with any
distribution. libopus is BSD-licensed; its license and notices are included in
the app bundle by `build.sh`.
