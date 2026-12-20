#!/bin/bash
# Recreate the personal, ad-hoc signed universal disk image without modifying a running installation.
set -euo pipefail
sourceDir="$(cd "$(dirname "$0")/.." && pwd)"
destination="$sourceDir/build"
mkdir -p "$destination" "$HOME/Library/Caches"
stage="$(mktemp -d "$HOME/Library/Caches/BuddhaDistribution.XXXXXX")"
cd "$stage"
mkdir project
cp -RX "$sourceDir"/{distribution,ui,src,Info.plist} project/
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' project/Info.plist)"
output="Buddha-Mail-$version.dmg"
function release_build_directory {
  if [[ -d "$stage/mounted" ]] && /sbin/mount | grep -Fq " on $stage/mounted "; then
    hdiutil detach "$stage/mounted" || return 1
  fi
  cd "$sourceDir"
  if [[ "$stage" == "$HOME/Library/Caches/BuddhaDistribution."* ]]; then
    /bin/rm -rf "$stage"
  fi
}
trap release_build_directory EXIT
curl -fsSL --retry 2 https://www.python.org/ftp/python/3.14.11/python-3.14.11-macos11.pkg -o python.pkg
curl -fsSL --retry 2 https://raw.githubusercontent.com/openssl/openssl/openssl-3.5.10/LICENSE.txt -o openssl-license.txt
echo 'ce89b7aaf6567e80fb08ff2e99626c5779ebf40cba81bcae477060a4b7eefbf9  python.pkg' | shasum -a 256 -c -
echo '7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a  openssl-license.txt' | shasum -a 256 -c -
pkgutil --check-signature python.pkg | grep 'Python Software Foundation (BMM5U3QVKW)'
pkgutil --expand-full python.pkg expanded
"${PYTHON:-python3}" -m venv tools
tools/bin/python3 -m pip install --disable-pip-version-check 'dmgbuild==2.0.0' 'mac-alias==2.2.4' 'ds-store==1.3.4'
tools/bin/python3 project/distribution/assemble.py
swift project/distribution/Installer.swift "$version"
tools/bin/dmgbuild -s project/distribution/layout.py 'Buddha Mail' "$output"
hdiutil verify "$output"
mkdir mounted check
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$stage/mounted" "$output"
ditto 'mounted/Buddha Mail.app' 'check/Buddha Mail.app'
hdiutil detach "$stage/mounted"
codesign --verify --strict --deep 'check/Buddha Mail.app'
'check/Buddha Mail.app/Contents/MacOS/BuddhaMail' --check-setup
cp "$output" "$destination/$output"
echo "Created $destination/$output"
