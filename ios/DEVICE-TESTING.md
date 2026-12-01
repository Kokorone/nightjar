# Device acceptance for iOS 0.2

The user reports the first IPA signed and worked. Repeat these checks after upgrading: the launcher and native adapters changed substantially. Record the exact IPA source commit/hash, device, OS, host version and result. A simulator screenshot does not validate streaming.

- Install over the existing app with the same signing identity/bundle ID. Confirm the original saved PC and pairing still work. Restart twice and confirm persistence.
- With permission denied, then allowed, test Bonjour and manual IPv4/IPv6/hostname:port. A changed PC certificate must be refused. Cancel pairing/startup and verify no late result silently establishes a new pairing.
- Review Home/library, PC/game pages, settings/profiles, search, fonts/art and portrait/landscape layouts. Try non-English text, large UI zoom, dark/light and reduced motion.
- In Settings → Video, swipe up, lift the finger, wait for scrolling to settle, and repeat from the bottom. Confirm the page retains its position. Repeat in landscape, at larger UI zoom, after a cancelled touch and with the software keyboard shown/hidden. Compare launcher/Control Center smoothness with Low Power Mode off and on. Record observed FPS separately from requested refresh rate; this update changes UI rendering, not negotiated stream FPS.
- Enable, disable, and re-enable the on-screen controller during a stream. Check both sticks, ABXY and shoulders/triggers, then connect a physical controller. Background/foreground and retry; connection refusal must show an error instead of terminating the app.
- In Session and graphics, use Resume, reopen the menu, and select Picture/Audio. Use Back to controls without leaving the stream. Repeat via Return to stream and an outside tap; no stale page may lock the tabs.
- Compare automatic and manual bitrate, global/profile/per-PC/per-game overrides, the current target and network traffic. On a host supporting live changes, drag/release and verify the acknowledged target, including refusal. On a host without live changes, the control must be disabled and saved settings must remain intact.
- Baseline: H.264 1080p60 stereo for ten minutes. Check video, lip sync, responsiveness, thermal state and network counters. Repeat at device-native size and 120 FPS when the PC/network support it.
- Separately test HEVC, HEVC 10-bit SDR/HDR, and AV1 where hardware/host support them. Compare HDR brightness/colors to the PC; inspect failed-decoder behavior and fallback. These new paths are not assumed verified by the old IPA report.
- Test stereo speakers, Bluetooth, wired output and available surround routes. Verify channel order/downmix, mute/unmute, interruption, route changes and recovery.
- Enable microphone before connecting. Test permission refusal/acceptance, voice reaching the PC, mute/re-enable, headphones, feedback and disconnect cleanup.
- Test physical and on-screen controllers, multiple slots, full trigger range, dead zones, remapping/face swap, menu navigation, basic haptics/LEDs, disconnect/reconnect and neutral state when opening a menu.
- Test physical keyboard/mouse and soft text entry, shortcut chords, Enter/Backspace, relative/absolute pointer, tap/right click and two-finger scroll. Check held keys across menu/background transitions.
- Verify original Control Center panels and host permission refusals. Exercise Radeon edits, Party Audio writes, suspend/resume, DVR save/record, and PC power only on a disposable test session where those features are offered.
- Upload/download a small and large file through the original Files/shared-folder panels. Check progress, cancel, retry, unique filenames, host refusal, and downloaded files in the Files app.
- Disconnect must keep the game running unless Quit on leave is selected. Confirmed Quit must affect only the game named in the prompt. Test another device changing the running game before confirmation.
- Drop Wi-Fi and restore it; check bounded resume-only reconnect. End the game on the PC during an outage and confirm the app does not launch it again. Background/lock and interrupt audio; confirm cleanup and no continuing microphone/haptics.

Report failures with the IPA hash, reproducible steps and redacted diagnostics. Do not include certificates, private keys, pairing PINs or provisioning profiles.
