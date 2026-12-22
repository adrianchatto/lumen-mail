# Install Buddha Mail

[Choose a download for desktop 1.5.9 or iPhone 2.0.5](https://github.com/adrianchatto/lumen-mail/releases/tag/v1.5.9). The Mac app is build 24. The iPhone download is an Xcode project for build 16. The apps include both Inbox Zero illustrations.

## Before updating

Finish any pending moves and quit any older copy of Buddha Mail or Lumen Mail. Keep your existing app data, credentials and keyring. The new app reuses them on the same device. The name change can leave an old shortcut behind. Launch only the new version.

Download [SHA256SUMS.txt](https://github.com/adrianchatto/lumen-mail/releases/download/v1.5.9/SHA256SUMS.txt) alongside the package. Check the entire hash against the matching line before running an installer. Stop if the values differ.

## macOS

Use macOS 13 or later on Intel or Apple silicon. In the download folder, run the following command.

```sh
shasum -a 256 Buddha-Mail-1.5.9.dmg
```

Open the disk image, drag **Buddha Mail** to Applications and eject the image. The app is locally signed without Apple notarisation. If macOS blocks it, review [Apple’s guidance](https://support.apple.com/en-us/102445) and verify the source before approving it. Keep your Keychain entries when prompted. See the [Mac guide](macOS/README.md) for detailed setup.

## Windows

Use 64-bit Windows 10 or 11, .NET Framework 4.8 and the [Microsoft Edge WebView2 Evergreen Runtime](https://developer.microsoft.com/en-us/microsoft-edge/webview2/). This installer is unsigned. From the download folder in PowerShell, run the following command.

```powershell
Get-FileHash .\Buddha-Mail-1.5.9-windows-x64.exe -Algorithm SHA256
```

Run the verified installer for your Windows account and open **Buddha Mail** from Start. Setup puts the application under `%LOCALAPPDATA%\Programs\Buddha Mail\1.5.9`.

## Linux

Use Ubuntu 24.04 or Debian 12 with a graphical desktop and an unlocked desktop keyring. Install the dependencies, then run the remaining commands as your regular user to download, verify and install the package automatically.

```sh
sudo apt-get update
sudo apt-get install -y python3 python3-gi gir1.2-gtk-3.0 gir1.2-webkit2-4.1 gir1.2-poppler-0.18 python3-gi-cairo python3-cryptography libsecret-tools gnome-keyring
(
  set -e
  work=$(mktemp -d)
  cd "$work"
  file=Buddha-Mail-1.5.9-linux.tar.gz
  python3 -c 'import sys, urllib.request; urllib.request.urlretrieve("https://github.com/adrianchatto/lumen-mail/releases/download/v1.5.9/" + sys.argv[1], sys.argv[1])' "$file"
  printf '%s  %s\n' ea885868f01b68c7538467399a2fc7ca1ae9ac9ad5e9cc544cd17b8a1ee50043 "$file" | sha256sum -c -
  tar -xzf "$file"
  sh Buddha-Mail-1.5.9/install.sh
)
```

Launch **Buddha Mail** from the desktop menu or run `"$HOME/.local/bin/buddha-mail"`. The installer honours `XDG_DATA_HOME` and `XDG_BIN_HOME`. If you installed a new keyring, you may need to sign out and back in.

## Terminal installer for Mac and Linux

Save [install.sh](https://github.com/adrianchatto/lumen-mail/releases/download/v1.5.9/install.sh), the matching desktop package and `SHA256SUMS.txt` together. Verify the script and package with `shasum -a 256` on Mac or `sha256sum` on Linux. Run one command for your system.

```sh
bash install.sh Buddha-Mail-1.5.9.dmg
```

```sh
bash install.sh Buddha-Mail-1.5.9-linux.tar.gz
```

On Mac, the script checks the DMG and app signature, runs an isolated startup test and installs into your home Applications folder. Use Finder for a system-wide installation. With no path, the script looks beside itself first, then uses the GitHub CLI to download the release and verify its manifest.

## iPhone

Use an iPhone running iOS 17 or later. On a Mac with Xcode, verify `Buddha-Mail-iPhone-2.0.5.zip`, extract the project and open `BuddhaMail.xcodeproj`. Choose your signing team, select your connected iPhone and press ⌘R. Updates require the original bundle identifier and team to keep local data. See [Start Here](iOS/Start%20Here.txt) for the full instructions, including the free Personal Team signing period.

## Connect your mailbox

Use your primary iCloud Mail address. Generate a separate [app-specific password](https://support.apple.com/en-us/102654) for each device. Enter it in Buddha Mail and keep your main Apple Account password private. Only add aliases authorised by iCloud Mail.

Messages, snoozes, explicit sender decisions, Zen settings and desktop hand-offs sync through iCloud Mail. To try Zen Mode, select it under **Settings → Mail experience**. Leave the Buddha Mail Settings folder in place for syncing. New message pins use iCloud Mail flags. Drafts made in the app and display preferences stay local. Credentials are protected by Apple Keychain, Windows DPAPI or the Linux desktop keyring.


## Open, pin and send files

Open a message and select its attachment to preview a supported file. Pin a copy to keep it handy after you archive the message. You can also choose a file directly from your device. On iPhone, choose **Files** in the inbox, then **Browse iCloud Drive & Files**. Tap **Browse** in the picker to find **iCloud Drive** under **Locations**.

Pins are separate copies for the current account on this device. Pin a new copy to pick up later changes. Unpinning leaves the original alone. Outgoing attachments can total up to 14 MiB per message.

**Send** sends immediately unless the subject or text suggests an attachment is missing. You can go back to add a file or send anyway.

## See an approved message on a second device

Update both devices and open Buddha Mail on each using the same iCloud Mail account. Open the app online on the device where you made the original decision so it can share previously saved approvals and declines. A new decision starts syncing immediately. The receiving app checks about every 15 seconds while visible and online and updates the inbox with the latest decision. Temporary failures retry automatically. The original approval is enough.

On iPhone, open the pending reviews from the Inbox to read a held message and allow or decline its domain. If a read message is missing, check **Unread only**, the selected mailbox and any active search. Your choice of filter is preserved.

Buddha Mail uses a dedicated `Buddha Mail Decisions` folder within the account. It may show up in other mail clients. Leave it in place. It stores small decision records for explicit choices, including **Review again**. Your held emails stay in their original mailbox. Offline changes are merged when the app reconnects.

## Recover pending iPhone archives

In Classic or Zen, swipe an Inbox message all the way right to archive it. Each swipe has its own four-second Undo. Scroll the Undo cards sideways to choose which message to bring back.

Pending archives are saved for each account. If you go offline, reopen Buddha Mail while connected and let it finish. If the app cannot confirm a move, check Inbox and Archive, then use **Options → Check again** or **Options → Show in Inbox**. Keep the app installed while moves are pending.
