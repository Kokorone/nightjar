#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'An iOS build needs macOS and Xcode. Use the iOS IPA GitHub workflow.' >&2
  exit 1
fi
xcrun --sdk iphoneos --show-sdk-path >/dev/null
command -v xcodegen >/dev/null
command -v cmake >/dev/null
command -v cargo >/dev/null
export IPHONEOS_DEPLOYMENT_TARGET=16.0
rustup target add aarch64-apple-ios
# Build from protocol/ so its ARM crypto configuration is picked up.
(cd protocol && cargo build --locked --release --target aarch64-apple-ios -p nightjar-ios)

# Pin the exact upstream Opus revision, including the iOS ARM64 build.
opus_commit=ddbe48383984d56acd9e1ab6a090c54ca6b735a6
mkdir -p ios/build
if [[ ! -d ios/build/opus-src/.git ]]; then
  git clone --no-checkout https://github.com/xiph/opus.git ios/build/opus-src
fi
git -C ios/build/opus-src checkout --detach "$opus_commit"
cmake -S ios/build/opus-src -B ios/build/opus-cmake -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
  -DCMAKE_INSTALL_PREFIX="$root/ios/build/opus" \
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO \
  -DOPUS_BUILD_TESTING=OFF -DOPUS_BUILD_PROGRAMS=OFF -DBUILD_SHARED_LIBS=OFF
cmake --build ios/build/opus-cmake --config Release --target install
(cd ios && xcodegen generate)
xcodebuild -project ios/Nightjar.xcodeproj -scheme Nightjar -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath ios/build/xcode \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build
app=ios/build/xcode/Build/Products/Release-iphoneos/Nightjar.app
cp LICENSE.txt "$app/Nightjar-LICENSE.txt"
cp ios/build/opus-src/COPYING "$app/Opus-LICENSE.txt"
python3 ios/package.py ios/build/xcode/Build/Products/Release-iphoneos/Nightjar.app ios/build/Nightjar-unsigned.ipa
echo "IPA: $root/ios/build/Nightjar-unsigned.ipa"
