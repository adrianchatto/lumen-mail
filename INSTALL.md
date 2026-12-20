# Install Lumen Mail 1.2.1

[Open the private release](https://github.com/adrianchatto/lumen-mail/releases/tag/v1.2.1) while signed in to a GitHub account with access. Quit Lumen before updating. Install from your normal desktop account. Only the Linux dependency step needs administrator privileges.

## Linux desktop

On Ubuntu 24.04 or Debian 12 with a graphical desktop, open a terminal and install the dependencies. The desktop keyring must be unlocked when you sign in to iCloud. If you just installed the keyring, you may need to sign out of the desktop and back in.

```bash
sudo apt-get update
sudo apt-get install -y gh python3 python3-gi gir1.2-gtk-3.0 gir1.2-webkit2-4.1 python3-cryptography libsecret-tools gnome-keyring
```

[Install from GitHub](#install-from-github) below. Launch **Lumen Mail** from your applications menu or run the following command.

```bash
"$HOME/.local/bin/lumen-mail"
```

The package installs the app in `~/.local/share/lumen-mail/app` and an entry in `~/.local/share/applications`. It honours custom `XDG_DATA_HOME` and `XDG_BIN_HOME` directories. The Linux app uses GTK 3, WebKitGTK 4.1, system Python 3 and Secret Service. It requires a desktop session.

## macOS

Use macOS 13 or later on Apple silicon or Intel. With [Homebrew](https://brew.sh/) installed, run the following command. You can also use the [GitHub CLI installer](https://cli.github.com/).

```bash
brew install gh
```

[Install from GitHub](#install-from-github) below. To launch the installed copy, run this command.

```bash
open "$HOME/Applications/Lumen Mail.app"
```

The installer checks the DMG, app signature and startup before replacing your copy in `~/Applications`. It moves a previous copy to a uniquely named `Lumen Backup` folder there. If there is also a copy in the system-wide `/Applications` folder, it stays in place. The app is locally signed and has no Apple notarisation. If macOS blocks it, [review Apple's guidance](https://support.apple.com/en-us/102445) before approving it. A replacement may need permission to use existing Keychain items.

## Install from GitHub

These commands work on **both Linux and macOS** after the steps above. Sign in once per computer with your GitHub account. No Git clone or compiler is needed.

```bash
gh auth login --hostname github.com --web
```

Download and run the installer as your own user. It chooses the correct package and verifies its SHA-256 checksum against the release manifest.

```bash
folder="$(mktemp -d)" &&
gh release download v1.2.1 --repo adrianchatto/lumen-mail --pattern install.sh --dir "$folder" &&
bash "$folder/install.sh"
```

To inspect the installer before running it, [read the script](install.sh). To verify a downloaded file manually, compare `shasum -a 256 FILE` on macOS or `sha256sum FILE` on Linux with the matching line in the release's `SHA256SUMS.txt`.

### Alternative for a Mac with iCloud Drive

If you already have the trusted personal DMG in **iCloud Drive → Codex Apps**, download `install.sh` from the release to your Downloads folder, quit Lumen and run the command below. This uses the local image and needs no GitHub CLI. The personal image may include a suggested sender address and has a different checksum from the generic release. The local-file option skips comparison with GitHub's manifest.

```bash
bash "$HOME/Downloads/install.sh" "$HOME/Library/Mobile Documents/com~apple~CloudDocs/Codex Apps/Lumen-Mail-1.2.1.dmg"
```

## Windows

On 64-bit Windows 10 or 11, download **Lumen-Mail-1.2.1-windows-x64.exe** from the [private release](https://github.com/adrianchatto/lumen-mail/releases/download/v1.2.1/Lumen-Mail-1.2.1-windows-x64.exe). The installer is unsigned. Compare its hash with `SHA256SUMS.txt` before running it. In PowerShell, use the command below if the EXE is in Downloads.

```powershell
Get-FileHash "$HOME\Downloads\Lumen-Mail-1.2.1-windows-x64.exe" -Algorithm SHA256
```

Run the EXE and confirm installation. Setup installs for the current Windows account in `%LOCALAPPDATA%\Programs\Lumen Mail\1.2.1` and adds a Start menu shortcut. It includes the mail runtime and requires .NET Framework 4.8 and [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/en-us/microsoft-edge/webview2/). If WebView2 is missing, install the Evergreen Runtime from Microsoft.

## Connect your mailbox

Choose **Enter app-specific password** and use your primary iCloud Mail address. Create a separate [Apple app-specific password](https://support.apple.com/en-us/102654) for each device. Enter it only in the app. Add any authorised iCloud sending aliases in Settings. The generic downloads include no personal address, passwords or mail.

Lumen uses iCloud Mail for messages and mailbox changes. Drafts created in Lumen, pins, snoozes, sender-domain choices and preferences stay on each computer. Windows protects the saved profile with DPAPI. Linux stores the profile encryption key in your desktop keyring. macOS uses the login Keychain. Keep the profile and keyring together when updating.

Mail, domain review and the changing Inbox Zero pictures are available on all three desktop platforms. Windows and Linux open Notes and Reminders on iCloud.com in your browser. Native Apple Notes and Reminders integration is available on [macOS](macOS/README.md).
