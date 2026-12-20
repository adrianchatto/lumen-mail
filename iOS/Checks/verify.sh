#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export CLANG_MODULE_CACHE_PATH="$work/ModuleCache"
export SWIFT_MODULECACHE_PATH="$work/SwiftModuleCache"
plutil -lint BuddhaMail.xcodeproj/project.pbxproj
core=(BuddhaMail/{MIME,MailClient,Models,Transport,HTMLDocument,SenderSync}.swift)
xcrun swiftc -swift-version 5 -parse-as-library "${core[@]}" BuddhaMail/{Store,ParityStorage,FileShelf,AttachmentPreview,ArchiveEngine}.swift Checks/{Tests,PreviewChecks,ArchiveChecks,SenderScheduling}.swift -o "$work/tests"
"$work/tests"
xcrun swiftc -swift-version 5 -parse-as-library "${core[@]}" Checks/ProtocolParity.swift -o "$work/protocol"
"$work/protocol"
shopt -s nullglob
for check in Checks/HTML*.swift; do
  xcrun swiftc -swift-version 5 -parse-as-library "${core[@]}" "$check" -o "$work/html"
  "$work/html"
done
if xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  xcodebuild -quiet -project BuddhaMail.xcodeproj -scheme BuddhaMail -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$work/Derived" CODE_SIGNING_ALLOWED=NO build
fi
