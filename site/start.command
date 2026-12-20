#!/bin/zsh
# Start the loopback-only copy from a local cache, so iCloud can optimise the project folder.
set -eu
cd "${0:A:h}"
nodebin="$(command -v node || true)"
if [[ -z "$nodebin" ]]; then
  for p in /opt/homebrew/bin/node /usr/local/bin/node; do
    if [[ -x "$p" ]]; then nodebin="$p"; break; fi
  done
fi
if [[ ! -x "$nodebin" ]]; then echo "Install Node.js 22 or later to preview this site."; exit 1; fi
if [[ -d node_modules/markdown-it ]]; then
  "$nodebin" build.mjs
elif [[ -s dist/index.html ]]; then
  echo "Using the packaged preview. To rebuild from Markdown, run npm ci --ignore-scripts in site."
else
  echo "Run npm ci --ignore-scripts in site first."
  exit 1
fi
runtime="$HOME/Library/Caches/com.local.buddhamail.preview"
mkdir -p "$runtime/dist/downloads"
chmod 700 "$runtime"
cp server.mjs platforms.mjs "$runtime/"
cp dist/{index.html,main.js,packages.js,style.css,icon.png,stillness.png,tea.png,mist.png,bonsai.png} "$runtime/dist/"
for file in dist/downloads/Buddha-Mail-*(.N) dist/downloads/SHA256SUMS.txt dist/downloads/install.sh; do
  if [[ -f "$file" ]]; then cp "$file" "$runtime/dist/downloads/"; fi
done
launchctl remove com.local.buddhamail.preview 2>/dev/null || true
sleep 1
launchctl submit -l com.local.buddhamail.preview -o "$runtime/server.log" -e "$runtime/errors.log" -- "$nodebin" "$runtime/server.mjs"
for i in {1..20}; do
  if curl -fsS http://127.0.0.1:8765/ 2>/dev/null | grep -q 'Buddha Mail'; then
    echo 'Buddha Mail is running at http://127.0.0.1:8765/'
    exit 0
  fi
  sleep 0.5
done
echo "Check $runtime/errors.log and whether another process is using port 8765."
exit 1
