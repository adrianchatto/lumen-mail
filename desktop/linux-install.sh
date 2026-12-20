#!/bin/sh
set -eu

SOURCE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
APP_DIR=${XDG_DATA_HOME:-"$HOME/.local/share"}/lumen-mail/app
BIN_DIR=${XDG_BIN_HOME:-"$HOME/.local/bin"}
DATA_DIR=${XDG_DATA_HOME:-"$HOME/.local/share"}
mkdir -p "$APP_DIR" "$BIN_DIR" "$DATA_DIR/applications"
for file in linux.py backend.py engine.py vault.py; do
    cp "$SOURCE_DIR/$file" "$APP_DIR/$file"
done
if [ -d "$SOURCE_DIR/ui" ]; then
    mkdir -p "$APP_DIR/ui"
    cp -R "$SOURCE_DIR/ui/." "$APP_DIR/ui/"
fi
[ ! -f "$SOURCE_DIR/icon.png" ] || cp "$SOURCE_DIR/icon.png" "$APP_DIR/icon.png"
cat > "$BIN_DIR/lumen-mail" <<EOF
#!/bin/sh
exec /usr/bin/python3 "$APP_DIR/linux.py" "\$@"
EOF
chmod 755 "$BIN_DIR/lumen-mail" "$APP_DIR/linux.py"
cat > "$DATA_DIR/applications/lumen-mail.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Lumen Mail
Comment=Local-first mail for iCloud
Exec="$BIN_DIR/lumen-mail"
Terminal=false
Categories=Network;Email;
EOF
if [ -f "$APP_DIR/icon.png" ]; then
    printf 'Icon=%s\n' "$APP_DIR/icon.png" >> "$DATA_DIR/applications/lumen-mail.desktop"
fi
printf 'Installed Lumen Mail to %s\n' "$APP_DIR"
