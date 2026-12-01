#!/bin/bash
set -euo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)"
bash ios/build.sh simulator
xcrun simctl list devices available -j > ios/build/simulator-devices.json
device="$(python3 -c 'import json; d=json.load(open("ios/build/simulator-devices.json")); print(next(v["udid"] for group in d["devices"].values() for v in group if "iPhone" in v["name"]))')"
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" ios/build/xcode-simulator/Build/Products/Release-iphonesimulator/Nightjar.app
xcrun simctl launch "$device" com.butterpollo.client
sleep 5
xcrun simctl spawn "$device" launchctl list | grep 'com.butterpollo.client'
xcrun simctl io "$device" screenshot ios/build/simulator-launcher.png
xcrun simctl terminate "$device" com.butterpollo.client
