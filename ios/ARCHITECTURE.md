# Architecture

`protocol/ios` links the existing `nightjar-core`, `nightjar-policy`, `nightjar-desktop-config` and `nightjar-desktop-ui` crates. The original Launcher and Control Center produce egui meshes/textures. `LauncherView.m` uploads them to Metal; its touch/text/controller events return through the C ABI. There is no replacement HTML frontend and no second copy of the launcher design.

`launcher/hosts.rs` adapts identity, certificate pinning, host polling, pairing, app/native library snapshots, and cover loading. Covers decode and bake upstream ambience on at most four background workers. `commands.rs` persists shared settings/profiles/library choices and dispatches work. `native.rs` implements the original session, files, shared-folder, co-op, neural and remote-check traits. Host requests run off the UI thread.

`ShellController.m` owns the engine and serial operation queue. `requests.rs` maps layered settings through the shared stream sizing policy, negotiates hardware-supported formats, starts/stops sessions, exposes statistics and sends input. Cancellation can interrupt startup without taking its state lock. Automatic reconnect is bounded to five attempts and uses resume-only requests, so a vanished game is not launched again automatically.

`Media.m` adapts compressed frames into CoreMedia sample buffers for H.264, HEVC and AV1. The pure AV1 configuration parser is shared with macOS at `client/src/video/apple.rs`. Audio uses libopus multistream decoding and a bounded SPSC ring feeding RemoteIO; multichannel output is selected where possible, otherwise surround is downmixed. Microphone capture uses AVAudioEngine/AVAudioConverter, a serial encoding queue and 20 ms mono Opus packets.

The GameController bridge converts Apple input into the original mapping/dead-zone pipeline. The Rust/C vertex and controller-report layouts have explicit tests. Keyboard usages map through a bounds-checked C table. Engine control callbacks forward basic rumble and controller light changes to Apple APIs; advanced controller transport remains in the parity backlog.

Application Support/Nightjar holds pairing identity, host pins, settings and library cache. Documents/Downloads is exposed to Files. The first IPA's identity and pins are retained, and the old manually entered PC is migrated from user defaults. The same signed app identifier must be retained for an in-place upgrade to keep this sandbox.

The `ui-capture` feature enables a separate desktop capture executable using upstream fixtures. Production build commands never enable it. Simulator smoke testing uses the production UI and an empty real app sandbox, not demo hosts.

The device build is arm64/iPhoneOS; simulator builds choose the runner's architecture. These are separate artifacts. The build packages an unsigned IPA only for the device target and never imports enterprise credentials. See `Bridge.h` for synchronous callback lifetime and threading contracts.
