#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
project="$here/../../iOS/BuddhaMail"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
cp "$project"/{ArchiveEngine,AttachmentPreview,FileShelf,HTMLDocument,MIME,MailClient,Models,ParityStorage,SenderSync,Store,Transport}.swift .
cp "$here/Integration.swift" .
patch -s -F 0 -p0 < "$here/SampleTransport.patch"
grep -q 'Network is disabled' Transport.swift
grep -q 'ArchiveTestEnvironment.makeWire' MailClient.swift
export CLANG_MODULE_CACHE_PATH="$work/modules"
export SWIFT_MODULECACHE_PATH="$work/modules"
xcrun swiftc -swift-version 5 -parse-as-library *.swift -o checks
./checks
