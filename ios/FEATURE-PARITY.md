# iOS feature parity

Compared against upstream `b931bf1ab20ea43812b6ba10ede2fb28bf12c339`. “Implemented” means a code path is connected; it is not a claim of physical-device validation. Check BUILD-VERIFICATION.md for the precise binary and tests. No host brand names gate optional features: adapters use `HostCapabilities` and host responses.

| Area | iOS 0.2.2 | Limits / remaining work |
| --- | --- | --- |
| Original launcher design | Reuses `nightjar-desktop-ui` directly | Phone navigation/hero adapt to narrow widths; baked glass, no live blur renderer |
| UI scrolling and rendering | Touch release/cancel clears pointer; display refresh requested; reusable Metal mesh buffers | Regression replay and simulator buffer-reuse check; physical-device FPS still needs measurement |
| Themes, Figtree, language, contrast, UI scale | Original shared implementation | Platform font fallbacks and accessibility/VoiceOver bridge still needed |
| Home, merged library, Continue, filters, favorites, hidden games, collections | Original models/UI and persistence | External SteamGridDB/IGDB facts enrichment adapters pending; host metadata works |
| Game artwork and ambient backdrop | Host art + disk cache; upstream ambient bake | Four background loaders; external cover-provider lookup pending; full upstream texture eviction policy pending |
| PC list, manual endpoint/port, rename, remove, pinned address, custom MACs | Implemented | Saved first-IPA identity and certificate pins retained |
| LAN discovery / Wake-on-LAN | Apple Bonjour / UDP magic packets | Wake relay, away-wake enrollment, STUN/rendezvous and route migration pending |
| PIN / OTP / pairing links | Shared pairing protocol, fingerprint-checked links | Camera QR scanning and OS deep-link registration pending; links can be entered/pasted |
| Host certificate trust | Pinned HTTPS; rejects mismatch | Cancellation-generation hardening and adversarial upgrade acceptance still needed |
| Launch, resume, replace confirmed running game, Continue Here | Implemented | Concurrent-device prompt behavior and native host refusal/replacement flows need device acceptance |
| Remote monitor / input-only host tiles | Engine roles wired | View-only native input suppression and full companion-mode UX pending |
| Host control action tiles | Revalidates tile identity before request | Some legacy completion responses may display as errors |
| Quit / disconnect / per-game Quit on leave | Implemented with current-game recheck | Must verify host session ownership and background behavior on device |
| Profiles and per-PC/per-game overrides | Original store/layering/manual selection | Automatic Wi-Fi/SSID selection, Host Hub Sync and conflict resolution pending |
| Resolution, native scale, FPS, bitrate, virtual display | Shared stream sizing and host request | Host display selection/scale/DPI, dynamic resolution/FPS and calibration pending |
| H.264 / HEVC / AV1 | Native VideoToolbox/sample-buffer path, runtime hardware checks | New HEVC/AV1 paths require physical-device acceptance |
| HDR / 10-bit SDR | 10-bit negotiation, HEVC/AV1 parameter sets, native display layer | HDR10 visual calibration/dynamic metadata, HLG/Dolby Vision selection not validated/ported |
| Full 4:4:4 / packed 4:4:4 / PyroWave | Not implemented | Needs iOS decoder/shader adapters; hidden from settings |
| Scaling fit/fill/stretch | Native display-layer gravity | 1:1 pixels, AI/FSR/MetalFX enhancement and top alignment pending |
| Presentation timing | Native sample-buffer presentation | Upstream Real VRR, scan sync, beam racing, Frame Warp and desktop pacing not ported |
| Transport / FEC / encryption | Existing shared Rust session engine | User packet/FEC controls, dynamic adaptation and full roaming policy pending |
| Opus audio | Stereo, 5.1/7.1 decode, native multichannel output or downmix | Surround route, channel-order and interruption tests required |
| Passthrough / spatial audio / 7.1.4 | Not implemented | PCM/AC3/EAC3, spatial renderer and controller audio pending |
| Microphone | Permission, native capture/resample, mono Opus, encrypted engine channel | Enable before stream; echo/noise/auto-gain/mic-only mode pending |
| Physical / virtual controllers | GameController, up to 16 slots; original Nightjar modern touch gamepad and core layout editor | Full Pad Studio cluster reconstruction, Steam touch/back/grip controls, pointer/WASD/custom bindings and per-controller layout selection pending; see TOUCH-CONTROLS.md |
| Controller Studio / mapping / dead zones / face swap | Original mapping applied to native reports | Device identity arrival, connect-as, gyro mapping, sensors, touchpad/paddles and battery transport pending |
| Rumble / LED | Basic GameController haptics and light callback | Hardware support varies; adaptive triggers/trigger rumble and PCM haptics pending |
| Keyboard / mouse / touch | USB HID → VK, text, click, scroll, relative/absolute modes | Key repeat/modifier edge cases, held-key release, full pen/multitouch protocol and pointer lock need work |
| Keyboard shortcuts | Original saved/built-in chords sent to host | Import/export, stream editor and all configurable hotkeys pending |
| Control Center | Original drawer, tabs, cards, footer, shortcuts; bitrate, mute, mic, reconnect, fit | Only connected features offered; no stream-time blur |
| Session / graphics | Original session worker/UI, host couch menu, Radeon reads/writes | Permissions continue to be enforced by host |
| Quick Suspend / DVR | Native API suspend/resume, save clip, recording start/stop | Full live state/clip browser and in-stream control-message UX pending |
| Party Audio | Original mix panel, own/guest mixes, PC output writes | Refresh is manual; audio routing hardware needs acceptance |
| Shared folders / Files | Original workers, upload/download/progress/cancel/retry, iOS document picker | Stream-menu transfer subpage and background transfer continuation pending |
| Co-op / Neural Rendering | Original PC/game panels + native API adapters | Requires host capability and permissions |
| Power / host update / pairing approval | Upstream sleep/restart/shutdown token flow; update/approval APIs | Full update return polling and remote pairing-request refresh pending |
| Clipboard | Explicit text send/receive with capability gate | Automatic sync and PNG image clipboard pending |
| Statistics / diagnostics | FPS/RTT/codec/network counters, native sharing | Full original HUD modes/positions, latency CSV/benchmark and Stream Doctor UI pending |
| USB forwarding / second display / PiP | Not implemented | Require platform-specific services/rendering and entitlements |
| App lock / autostart / self-update | Not implemented | Desktop sign-in and APK/desktop updater do not apply; install a newly signed IPA to update |

The unimplemented items above are real gaps. This build must not be advertised as feature-complete. Unsupported commands return an explanation; unsupported decoder/presentation settings are omitted rather than implying they work.
