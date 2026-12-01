#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'An iOS build needs macOS and Xcode. Use the iOS IPA GitHub workflow.' >&2
  exit 1
fi
mode="${1:-device}"
case "$mode" in
  device) sdk=iphoneos; arch=arm64; target=aarch64-apple-ios; destination='generic/platform=iOS'; suffix=iphoneos ;;
  simulator)
    sdk=iphonesimulator; arch="$(uname -m)"; destination='generic/platform=iOS Simulator'; suffix=iphonesimulator
    if [[ "$arch" == arm64 ]]; then target=aarch64-apple-ios-sim; else target=x86_64-apple-ios; fi ;;
  *) echo 'Usage: bash ios/build.sh [device|simulator]' >&2; exit 2 ;;
esac
xcrun --sdk "$sdk" --show-sdk-path >/dev/null
command -v xcodegen >/dev/null
command -v cmake >/dev/null
command -v cargo >/dev/null
export IPHONEOS_DEPLOYMENT_TARGET=16.0
rustup target add "$target"
if [[ "$mode" == device ]]; then
  rust_profile=release
  (cd protocol && cargo build --locked --release --target "$target" -p nightjar-ios)
else
  # A simulator smoke check needs functional assertions and fast compilation.
  # The distributed device library above remains a separate optimized release.
  rust_profile=debug
  (cd protocol && cargo build --locked --target "$target" -p nightjar-ios)
fi
opus_commit=ddbe48383984d56acd9e1ab6a090c54ca6b735a6
mkdir -p ios/build
if [[ ! -d ios/build/opus-src/.git ]]; then
  git clone --no-checkout https://github.com/xiph/opus.git ios/build/opus-src
fi
git -C ios/build/opus-src checkout --detach "$opus_commit"
cmake -S ios/build/opus-src -B "ios/build/opus-cmake-$mode" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" \
  -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
  -DCMAKE_INSTALL_PREFIX="$root/ios/build/opus-$mode" \
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO \
  -DOPUS_BUILD_TESTING=OFF -DOPUS_BUILD_PROGRAMS=OFF -DBUILD_SHARED_LIBS=OFF
cmake --build "ios/build/opus-cmake-$mode" --config Release --target install
(cd ios && xcodegen generate)
xcodebuild -project ios/Nightjar.xcodeproj -scheme Nightjar -configuration Release \
  -sdk "$sdk" -destination "$destination" -derivedDataPath "ios/build/xcode-$mode" \
  "NIGHTJAR_RUST_LIBRARY=$root/protocol/target/$target/$rust_profile" \
  "NIGHTJAR_OPUS_ROOT=$root/ios/build/opus-$mode" \
  CODE_SIGNING_ALLOWED=NO "ARCHS=$arch" build
app="ios/build/xcode-$mode/Build/Products/Release-$suffix/Nightjar.app"
cp LICENSE.txt "$app/Nightjar-LICENSE.txt"
cp ios/build/opus-src/COPYING "$app/Opus-LICENSE.txt"
cp protocol/desktop/assets/Figtree-OFL.txt "$app/Figtree-OFL.txt"
if [[ "$mode" == device ]]; then
  python3 ios/package.py "$app" ios/build/Nightjar-unsigned.ipa
  echo "IPA: $root/ios/build/Nightjar-unsigned.ipa"
else
  codesign --force --sign - "$app"
  echo "Simulator app: $root/$app"
fi
