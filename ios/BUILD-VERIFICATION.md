# iOS 0.2 build verification

Final device binary built on November 30, 2026 (Pacific time). The user reported the earlier 0.1 IPA signed and working. The expanded 0.2 media/input paths still require their own physical-device acceptance.

| Check | Result |
| --- | --- |
| Binary source commit | `85614486fa8733900477ffc3fe4662135533dde6` |
| Workflow | [iOS IPA run 46589507036](https://github.com/Kokorone/nightjar/actions/runs/46589507036) |
| Version / build | 0.2.0 / 2 |
| Rust bridge/UI tests | 6 passed locally and on macOS, including controller mapping, native mesh/texture ABI, rotation and keyboard-focus regression |
| Shared AV1 configuration test | Passed on macOS; moved from the macOS frontend to the shared engine |
| Packaging tests | 3 passed locally and on macOS |
| C parser/input/ABI checks | Annex B, HID→VK mapping, C vertex/report sizes and field offsets passed |
| Rust Clippy | Passed locally with warnings denied |
| Native device build | Optimized Rust arm64 library and Xcode iPhoneOS app built successfully |
| Simulator smoke | Passed on the exact source commit: installed/launched, process stayed alive, screenshot visually checked; no unsolicited keyboard |
| UI visual review | Original Home, phone settings and Control Center previews reviewed; fixed portrait navigation/hero/control overlap |
| IPA layout / CRC | Valid `Payload/Nightjar.app/`, executable and plist; ZIP CRCs checked |
| Executable | arm64 Mach-O, iPhoneOS platform (not simulator), unencrypted |
| Bundle ID | `com.butterpollo.client` |
| Minimum iOS / SDK | 16.0.0 / 18.5.0 |
| Signature / profile | Unsigned; no embedded provisioning profile or enterprise credentials |
| Dynamic dependencies | Apple system libraries/frameworks only |
| Notices in app | Nightjar GPL-3.0, Opus BSD, Figtree OFL |
| Static metadata | Project/workflow YAML, plist, guide links and committed shell-script LF endings checked |

Unsigned IPA: **6,611,140 bytes**. SHA-256:

```text
ac69da0cced46e8552e74938167fdf395f5436549eec01cae0bdf859e8483972
```

Signing or rebuilding changes the checksum. Later documentation-only commits do not change the binary source commit recorded above. The companion source archive includes the complete corresponding code and updated documentation; use the recorded commit when reproducing this exact build.

## Scope of the evidence

The full workflow completed successfully. CI verifies compilation, packaging, shared bridge tests, and simulator startup. A simulator smoke test uses the production native UI with a development Rust library; it does not establish release streaming performance. Demo screenshots are a separate capture executable and its fixtures are excluded from the device IPA.

No 0.2 stream has been tested on the user's iPhone 18 Pro Max / iOS 27.2.1 in this session. New HEVC/AV1/HDR, surround, microphone, haptics, host integrations and network recovery need the [device acceptance checklist](DEVICE-TESTING.md). Feature completeness is tracked honestly in the [parity matrix](FEATURE-PARITY.md).

Use the [build and signing guide](README.md) and the same working enterprise signing setup. No JIT/private entitlements are required or added.
