#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
device=""
cleanup() {
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
    xcrun simctl delete "$device" >/dev/null
  fi
  rm -rf "$work"
}
trap cleanup EXIT
runtime=${RUNTIME:-$(xcrun simctl list runtimes -j | python3 -c 'import sys,json; print(max((r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"]), key=lambda r:tuple(map(int,r["version"].split("."))))["identifier"])')}
kind=${DEVICE_TYPE:-com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro}
cd "$work"
cp -R "$here/../../iOS/BuddhaMail" "$here/../../iOS/BuddhaMail.xcodeproj" .
cp "$here/UIProbe.swift" .
plutil -convert xml1 -o app.xml BuddhaMail.xcodeproj/project.pbxproj
python3 "$here/project.py"
plutil -lint BuddhaMail.xcodeproj/project.pbxproj
if [[ "${1:-}" == --check-project ]]; then exit 0; fi
device=$(xcrun simctl create "Buddha Mail sample $RANDOM" "$kind" "$runtime")
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcodebuild test -project BuddhaMail.xcodeproj -scheme BuddhaMail -derivedDataPath build \
    -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO -jobs 3 CODE_SIGNING_ALLOWED=NO "$@"
