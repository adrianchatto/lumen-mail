#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$HOME/Library/Caches/com.local.buddhamail.build"
mkdir -p "$out" build
app="$out/Buddha Mail.app"
flags=(-O src/main.swift src/Trackpad.swift src/AppleServices.swift src/MailImages.swift src/Files.swift)
if [[ "${1-}" == "--test" ]]; then
  app="$out/Buddha Test.app"
  flags=(-D QA src/main.swift src/Trackpad.swift src/AppleServices.swift src/MailImages.swift src/Files.swift tests/Interface.swift)
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/ui"
cp Info.plist "$app/Contents/"
cp src/engine.py src/mail_html.py "$app/Contents/Resources/"
cp ui/* "$app/Contents/Resources/ui/"
mkdir -p "$out/Buddha.iconset"
if [[ ! -e "$out/Buddha.icns" || src/icon.swift -nt "$out/Buddha.icns" || ui/icon.png -nt "$out/Buddha.icns" ]]; then
   /usr/bin/swift src/icon.swift ui/icon.png "$out/Buddha.iconset"
   /usr/bin/iconutil -c icns "$out/Buddha.iconset"
fi
cp "$out/Buddha.icns" "$app/Contents/Resources/"
/usr/bin/swiftc -target arm64-apple-macosx13.0 "${flags[@]}" -o "$app/Contents/MacOS/BuddhaMail"
if [[ "${1-}" == "--test" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.local.lumenmail.test" "$app/Contents/Info.plist"
fi
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --deep --strict "$app"
if [[ "${1-}" == "--test" ]]; then
  "$app/Contents/MacOS/BuddhaMail" "${@:2}"
fi
