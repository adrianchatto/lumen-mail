#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
plutil -lint Lumen.xcodeproj/project.pbxproj
xcrun swiftc -swift-version 5 -parse-as-library Lumen/{MIME,MailClient,Models,Store,Transport}.swift Checks/Tests.swift -o "$work/tests"
"$work/tests"
if xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  xcodebuild -project Lumen.xcodeproj -scheme Lumen -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$work/Derived" CODE_SIGNING_ALLOWED=NO build
else
  echo "No iPhone SDK. Only the shared checks ran."
fi
