#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$HOME/Library/Caches/com.local.lumenmail.build"
mkdir -p "$out" build
app="$out/Lumen Mail.app"
flags=(-O src/main.swift src/Trackpad.swift src/AppleServices.swift)
if [[ "${1-}" == "--test" ]]; then
  app="$out/Lumen Test.app"
  flags=(-D QA src/main.swift src/Trackpad.swift src/AppleServices.swift tests/Interface.swift)
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/ui"
cp Info.plist "$app/Contents/"
cp src/engine.py "$app/Contents/Resources/"
cp ui/* "$app/Contents/Resources/ui/"
mkdir -p "$out/Lumen.iconset"
if [[ ! -e "$out/Lumen.icns" || src/icon.swift -nt "$out/Lumen.icns" ]]; then
   /usr/bin/swift src/icon.swift "$out/Lumen.iconset"
   /usr/bin/iconutil -c icns "$out/Lumen.iconset"
fi
cp "$out/Lumen.icns" "$app/Contents/Resources/"
/usr/bin/swiftc -target arm64-apple-macosx13.0 "${flags[@]}" -o "$app/Contents/MacOS/LumenMail"
if [[ "${1-}" == "--test" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.local.lumenmail.test" "$app/Contents/Info.plist"
fi
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --deep --strict "$app"
if [[ "${1-}" == "--test" ]]; then
  "$app/Contents/MacOS/LumenMail"
fi
