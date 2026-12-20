#!/bin/bash
# Installs the private Lumen release for the current user.
set -euo pipefail
version=1.2.1
repo=adrianchatto/lumen-mail
base="Lumen-Mail-$version"
case "$(uname -s)" in
  Darwin) asset="$base.dmg" ;;
  Linux) asset="$base-linux.tar.gz" ;;
  *) echo "Use the Windows x64 setup EXE on Windows." >&2; exit 1 ;;
esac
if [[ "$EUID" -eq 0 ]]; then
  echo "Run this script from your regular desktop account without sudo." >&2
  exit 1
fi
work="$(mktemp -d)"
mounted=''
cleanup() {
  if [[ -n "$mounted" ]]; then
    hdiutil detach "$mounted" >/dev/null || return 1
  fi
  if [[ -n "$work" && -d "$work" ]]; then
    rm -rf -- "$work"
  fi
}
trap cleanup EXIT
if [[ $# -eq 0 ]]; then
  if ! command -v gh >/dev/null; then
    echo "Install GitHub CLI and run gh auth login first. See INSTALL.md." >&2
    exit 1
  fi
  gh release download "v$version" --repo "$repo" --pattern "$asset" --pattern SHA256SUMS.txt --dir "$work"
  (
    cd "$work"
    awk -v name="$asset" '$2==name {print $1 "  " name; n++} END{if(n!=1)exit 1}' SHA256SUMS.txt > check.txt
    if [[ "$asset" == *.dmg ]]; then shasum -a 256 -c check.txt; else sha256sum -c check.txt; fi
  )
  package="$work/$asset"
elif [[ $# -eq 1 && -f "$1" && "$(basename "$1")" == "$asset" ]]; then
  # For a trusted local copy, e.g. a personal disk image in iCloud Drive.
  package="$1"
else
  echo "Run bash install.sh or supply the path to your own $asset." >&2
  exit 1
fi

if [[ "$asset" == *.dmg ]]; then
  if pgrep -u "$UID" -x LumenMail >/dev/null; then
    echo "Finish pending changes, quit Lumen Mail and run this command again." >&2
    exit 1
  fi
  hdiutil verify "$package" >/dev/null
  mkdir "$work/disk"
  hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$work/disk" "$package" >/dev/null
  mounted="$work/disk"
  app="Lumen Mail.app"
  target="$HOME/Applications"
  mkdir -p "$target"
  codesign --verify --strict --deep "$mounted/$app"
  ditto "$mounted/$app" "$work/$app"
  codesign --verify --strict --deep "$work/$app"
  "$work/$app/Contents/MacOS/LumenMail" --check-setup
  backup=''
  if [[ -e "$target/$app" || -L "$target/$app" ]]; then
    backup="$(mktemp -d "$target/Lumen Backup.XXXXXX")"
    mv "$target/$app" "$backup/$app"
    echo "The previous application is in $backup"
  fi
  if ! mv "$work/$app" "$target/$app"; then
    if [[ -n "$backup" && ! -e "$target/$app" ]]; then mv "$backup/$app" "$target/$app"; fi
    exit 1
  fi
  echo "Installed $target/$app"
  echo 'To start Lumen, run open "$HOME/Applications/Lumen Mail.app"'
else
  /usr/bin/python3 - <<'PY'
import gi, cryptography
gi.require_version("Gtk","3.0")
gi.require_version("WebKit2","4.1")
from gi.repository import Gtk, WebKit2
PY
  [[ -x /usr/bin/secret-tool ]] || { echo "Install libsecret-tools before continuing." >&2; exit 1; }
  tar xzf "$package" -C "$work"
  sh "$work/$base/install.sh"
  echo "Start Lumen Mail from your desktop app menu."
fi
