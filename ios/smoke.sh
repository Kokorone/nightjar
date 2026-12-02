#!/bin/bash
set -euo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)"
bash ios/build.sh simulator
xcrun simctl list devices available -j > ios/build/simulator-devices.json
device="$(python3 -c 'import json; d=json.load(open("ios/build/simulator-devices.json")); print(next(v["udid"] for group in d["devices"].values() for v in group if "iPhone" in v["name"]))')"
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" ios/build/xcode-simulator/Build/Products/Release-iphonesimulator/Nightjar.app
xcrun simctl launch --stderr="$(pwd)/ios/build/ui-diagnostics.log" "$device" com.butterpollo.client --ui-diagnostics
for _ in {1..30}; do
  if grep -q 'frames=60 ' ios/build/ui-diagnostics.log; then break; fi
  sleep 1
done
xcrun simctl spawn "$device" launchctl list | grep 'com.butterpollo.client'
python3 - <<'PY'
import re
from pathlib import Path
log = Path('ios/build/ui-diagnostics.log').read_text()
print(log)
samples = [tuple(map(int, s)) for s in re.findall(
    r'NJUI_DIAGNOSTICS frames=(\d+) buffers=(\d+) growths=(\d+) cpu_ms=[\d.]+ requested_fps=(\d+) meshes=(\d+)', log)]
assert any(frame >= 60 and buffers >= 6 and growths == 0 and fps >= 60 and meshes > 0
           for frame, buffers, growths, fps, meshes in samples), 'no steady buffer reuse sample'
PY
xcrun simctl io "$device" screenshot ios/build/simulator-launcher.png
xcrun simctl terminate "$device" com.butterpollo.client
for mode in resting pressed; do
  extra=()
  output=touch-controls.png
  if [[ "$mode" == pressed ]]; then extra=(--pressed-preview); output=touch-controls-pressed.png; fi
  xcrun simctl launch --stderr="$(pwd)/ios/build/touch-controls-$mode.log" "$device" com.butterpollo.client --test-touch-controls "${extra[@]}"
  for _ in {1..30}; do
    if grep -q 'NJ_TOUCH_SMOKE passed=1' "ios/build/touch-controls-$mode.log"; then break; fi
    sleep 1
  done
  cat "ios/build/touch-controls-$mode.log"
  xcrun simctl spawn "$device" launchctl list | grep 'com.butterpollo.client'
  grep -q 'NJ_TOUCH_SMOKE passed=1' "ios/build/touch-controls-$mode.log"
  xcrun simctl io "$device" screenshot "ios/build/$output"
  xcrun simctl terminate "$device" com.butterpollo.client
done
cat ios/build/touch-controls-resting.log ios/build/touch-controls-pressed.log > ios/build/touch-controls-smoke.log
