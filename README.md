<p align="center"><img src="site/dist/icon.png" width="88" alt="Buddha Mail icon"></p>
<h1 align="center">Buddha Mail</h1>
<p align="center"><strong>Inbox zero. Inner peace.</strong></p>

Buddha Mail is an independent iCloud Mail client for Mac, Windows, Linux and iPhone. Its optional **Zen Mode** offers ADHD-friendly email management. Choose a few priorities, work one message at a time and return to unfinished replies without searching through the inbox.

[Try Zen Mode in the interactive demo](https://adrianchatto.github.io/lumen-mail/#zen)

[Download Buddha Mail](https://github.com/adrianchatto/lumen-mail/releases/tag/v1.5.1) · [Installation and upgrades](INSTALL.md) · [What changed](releases/v1.5.1.md)

![Buddha Mail for Mac with the Stillness illustration at Inbox Zero](Previews/Mac-Stillness.png)

## Choose your device

| Platform | Download | Setup |
| --- | --- | --- |
| Mac 1.5.1 | [Universal DMG](https://github.com/adrianchatto/lumen-mail/releases/download/v1.5.1/Buddha-Mail-1.5.1.dmg) | [macOS 13 or later](macOS/README.md) |
| Windows 1.5.1 | [x64 installer](https://github.com/adrianchatto/lumen-mail/releases/download/v1.5.1/Buddha-Mail-1.5.1-windows-x64.exe) | [Windows 10 or 11](INSTALL.md#windows) |
| Linux 1.5.1 | [Desktop package](https://github.com/adrianchatto/lumen-mail/releases/download/v1.5.1/Buddha-Mail-1.5.1-linux.tar.gz) | [Ubuntu or Debian](INSTALL.md#linux) |
| iPhone 1.3 | [Xcode project](https://github.com/adrianchatto/lumen-mail/releases/download/v1.5.1/Buddha-Mail-iPhone-1.3.zip) | [Build and sign on a Mac](iOS/Start%20Here.txt) |

The Mac app is ad hoc signed and has no Apple notarisation. The Windows installer is unsigned. Check the [SHA-256 manifest](https://github.com/adrianchatto/lumen-mail/releases/download/v1.5.1/SHA256SUMS.txt) before opening a download. The iPhone download requires Xcode and your own signing team.

## Zen Mode

Classic is the default. Choose **Settings → Mail experience → Zen Mode** or use the lotus in the toolbar. **Customise Zen Mode** lets you adjust each tool. Switching to Classic keeps saved work.

- Open **My day** for three priorities, saved next steps, unfinished drafts and follow-ups. Use **Today** on a message to put it ahead of suggestions. Use **To do** to keep a reminder until you mark it done.
- Work through one message at a time or start a five-minute clear. Skip leaves the message unchanged. **Done & archive** completes the saved step after a successful archive. You can undo the move before it commits.
- On iPhone, swipe right and choose **At desk**. Refresh the desktop inbox and open **My day → Back at my desk**. A marker on the inbox message carries the hand-off without forwarding mail.
- Quiet delivery batches new arrivals during automatic inbox checks every 15, 30 or 60 minutes. Pinned messages and VIPs appear at the next check. A manual refresh shows new mail immediately.
- When you send, leave follow-up tracking on for a reminder after 1, 2, 3, 5 or 7 days. This is an in-app reminder. It never sends a follow-up for you. Replies detected in downloaded inbox mail clear the matching reminder using thread headers. A reply without those headers, or outside the downloaded inbox, can leave a reminder to dismiss manually.
- **Find next step** uses on-device Apple Intelligence on supported Macs and iPhones when available. Otherwise you can edit a suggested line from the message or write your own. After repeated snoozes, look for **Try a smaller step**. Nothing is saved until you choose Save.

A separate `Buddha Mail Settings` mailbox stores numeric Zen switches and intervals for devices using the same iCloud account. It can appear in other mail clients. It contains no message text, VIP addresses or saved tasks. The first time you enable Zen Mode, the app creates that mailbox if needed. Follow-ups, saved steps, VIPs and drafts stay local. There is no separate Buddha Mail server for your inbox.

## How it works

- Open PDFs, images and text from a message. Pin a copy for quick access and attach it again from Files.
- On iPhone, open Files and choose **Browse iCloud Drive & Files** to browse Apple’s document picker.
- Send immediately. A reminder appears only when the subject or message suggests you meant to include a file and none is attached.
- On iPhone, tap the pending review count to open a held message and decide whether to allow its domain. A cleared inbox can still have reviews waiting.
- Allow, Decline and Review again sync through the same iCloud Mail account. Existing approvals are included. Declined messages stay recoverable.
- Select several messages at once. Archive, move or delete them with a four-second Undo window.
- Snoozes sync through iCloud Mail. Drafts, pins, appearance and swipe preferences stay on the device.
- On Mac, work with Apple Notes and Reminders directly. Windows and Linux open their iCloud web apps. On iPhone, create a reminder or share a message to Notes.
- A complete inbox check triggers the illustrations. A filtered list, a search with no matches or an incomplete fetch cannot trigger them.

Buddha Mail stores explicit sender decisions in a mailbox named `Buddha Mail Decisions`. Other email apps may show it. Leave the mailbox in place so your devices can exchange updates. These records contain a sender domain and the decision, never a copy of the held email. Automatically recognised senders stay local. When you reconnect, the latest explicit choice wins. If **Unread only** is active, an approved message that’s already read stays hidden until you turn off the filter.

The two Inbox Zero illustrations are [Stillness](Brand/stillness.png) and [Tea break](Brand/tea.png). Try them in the [interactive website](site/dist/index.html) by opening that file in a browser and choosing **Clear inbox**. Its messages are fictional and never connect to a mailbox.

## Build and verify

Use Python 3.11 or later and Node.js 20 or later. Windows builds also require a recent .NET SDK. The Windows build downloads pinned versions of the embeddable Python runtime, WebView2 SDK and .NET reference assemblies, then checks their SHA-256 digests.

Run the following from the repository root.

```sh
python3 macOS/tests/test_mail.py
node --test macOS/tests/domains.test.js
python3 desktop/test_backend.py
python3 desktop/build.py
python3 desktop/check_packages.py
```

For Linux alone, run `python3 desktop/build.py --linux-only` followed by `python3 desktop/check_packages.py --linux-only`. Packages appear in `desktop/build/artifacts`. On Mac with Xcode, the following commands check the native apps and package a universal desktop DMG.

```sh
bash iOS/Checks/verify.sh
python3 tests/test_decision_exchange.py
bash macOS/build.sh --test
bash macOS/distribution/package.sh
```

The Mac interface test uses synthetic mail and services on Apple silicon. The optional `BUDDHA_MAIL_SENDER` setting embeds a suggested From address in personal packages. Leave it and the legacy `LUMEN_SENDER` unset for distribution. Keep personal details, profiles, credentials and signing identities out of source control.

## Website

Open `site/dist/index.html` directly or run `node site/server.mjs` and visit [the local preview](http://127.0.0.1:8765/). A clean checkout links to GitHub Releases. To use local packages, place the iPhone project ZIP in `iOS/build`, build the desktop installers and run `node site/refresh.mjs`. The command copies the available packages, recalculates the checksums and updates the download buttons.

To host the public site, run `docker compose -f site/compose.yaml up -d --build --wait` from a clean checkout. Point your HTTPS reverse proxy or tunnel at `http://127.0.0.1:18765` on the same host. Change the loopback port with `BUDDHA_SITE_PORT` if needed. The read-only container serves only the nine static web assets. The image build checks that the download links use GitHub Releases. It excludes local installers, account data and source files.

For browser tests, install Chrome and run `npm install` followed by `npm test` and `node zen.test.mjs` inside `site`. Set `BUDDHA_URL` to the local preview URL to exercise local downloads as well.

The project used to be called Lumen Mail. Its repository URL, internal account identifiers and storage locations remain compatible with earlier installations.
