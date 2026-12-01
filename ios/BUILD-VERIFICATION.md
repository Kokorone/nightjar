# iOS build verification

The first native iOS build passed on the fork's GitHub macOS runner on
November 30, 2026 (Pacific time).

| Check | Result |
| --- | --- |
| Source commit used for this binary | `7f681946e8275e5d6f089af64942162d704ce50a` |
| Workflow run | [iOS IPA — successful run](https://github.com/Kokorone/nightjar/actions/runs/46578244350) |
| Download | Open that run's Artifacts section and extract `Nightjar-iOS-unsigned` |
| Rust bridge tests | 4 passed on Windows and macOS |
| Packaging tests | 3 passed on Windows and macOS |
| Annex B parser test | Passed on Windows and macOS |
| Rust Clippy | Passed locally with warnings denied |
| Rust device library | Release build for `aarch64-apple-ios` passed |
| Native app | Xcode device build passed |
| IPA layout | `Payload/Nightjar.app/` with executable and Info.plist |
| Executable | arm64 Mach-O application; iPhoneOS platform, not simulator |
| Bundle identifier | `com.butterpollo.client` |
| Deployment target | iOS 16.0 |
| SDK used | iOS 18.5 |
| Code signature and provisioning profile | Absent, as expected for an unsigned IPA |
| Dynamic dependencies | Apple system libraries and frameworks only |
| License notices | Nightjar GPL-3.0 and Opus BSD included in the app |
| Documentation | Local link and anchor checks passed |

The IPA is named `Nightjar-unsigned.ipa`, is 1,426,047 bytes, and has SHA-256:

```text
6dc14f1f9deb7a9c1f8c48fc78ea5dbc91189297c4e2bd8f1d27c27e5edf61b3
```

This checksum applies to the downloaded unsigned binary from this run. Signing
or rebuilding it changes the checksum. Later documentation commits do not change
the source commit recorded above for this binary.

## What still needs checking

No actual iPhone/iPad execution has been verified. In particular, installation,
local-network permission, pairing, video presentation, audio synchronization,
controller input, touch input and disconnect/reconnect behavior still need device
testing. The stated target is the user's iPhone 18 Pro Max on iOS 27.2.1; this
build does not establish compatibility with that device/OS combination.

Follow the [signing instructions and device acceptance checklist](README.md).
Use an enterprise certificate and its matching provisioning profile in your
existing signing tool. The app does not require JIT and adds no JIT/private
entitlements. This repository contains no enterprise signing credentials.
