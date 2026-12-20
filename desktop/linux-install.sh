#!/bin/sh
set -eu

SOURCE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
APP_DIR=${XDG_DATA_HOME:-"$HOME/.local/share"}/buddha-mail/app
BIN_DIR=${XDG_BIN_HOME:-"$HOME/.local/bin"}
DATA_DIR=${XDG_DATA_HOME:-"$HOME/.local/share"}
mkdir -p "$APP_DIR" "$BIN_DIR" "$DATA_DIR/applications"
for file in linux.py backend.py documents.py engine.py mail_html.py vault.py; do
    cp "$SOURCE_DIR/$file" "$APP_DIR/$file"
done
if [ -d "$SOURCE_DIR/ui" ]; then
    mkdir -p "$APP_DIR/ui"
    cp -R "$SOURCE_DIR/ui/." "$APP_DIR/ui/"
fi
[ ! -f "$SOURCE_DIR/icon.png" ] || cp "$SOURCE_DIR/icon.png" "$APP_DIR/icon.png"
cat > "$BIN_DIR/buddha-mail" <<EOF
#!/bin/sh
exec /usr/bin/python3 "$APP_DIR/linux.py" "\$@"
EOF
chmod 755 "$BIN_DIR/buddha-mail" "$APP_DIR/linux.py"
cat > "$DATA_DIR/applications/buddha-mail.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Buddha Mail
GenericName=Email client
Comment=Inbox zero. Inner peace.
Keywords=Mail;iCloud;Email;
Exec="$BIN_DIR/buddha-mail"
Terminal=false
Categories=Network;Email;
EOF
if [ -f "$APP_DIR/icon.png" ]; then
    printf 'Icon=%s\n' "$APP_DIR/icon.png" >> "$DATA_DIR/applications/buddha-mail.desktop"
fi
printf 'Installed Buddha Mail to %s\n' "$APP_DIR"
