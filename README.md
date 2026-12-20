# Lumen Mail

Lumen is a personal iCloud Mail client for Mac, Windows, Linux and iPhone.

[Download the desktop installers](https://github.com/adrianchatto/lumen-mail/releases/tag/v1.2.1) · [Install from the command line](INSTALL.md)

The desktop apps share the mail engine, sender-domain review and rotating Inbox Zero artwork. Windows and Linux open Notes and Reminders in your browser. The Mac integrates with both Apple apps directly.

| Project | Version | Getting started |
| --- | --- | --- |
| macOS | 1.2.1, build 6 | [Install, connect and use Lumen](macOS/README.md) |
| Windows x64 | 1.2.1 | [Run the EXE](INSTALL.md#windows) |
| Linux desktop | 1.2.1 | [Install on Linux](INSTALL.md#linux-desktop) |
| iPhone | 1.0 | [Build and sign in Xcode](iOS/Start%20Here.txt) |

## Mac 1.2.1 highlights

- **Review** groups new sender domains and remembers your accept or decline choices on this Mac. Declined messages stay recoverable.
- **Inbox Zero** celebrates a clear inbox with three original landscapes. Each new celebration randomly selects a different scene.
- Mail slides away on archive or delete. Use **Undo** within four seconds to cancel the move. Archiving marks messages as read by default.
- Drag the sender’s initials to a mailbox. Use ⌘-click, Shift-click or ⌘A to act on multiple loaded messages.
- Use **Tasks** for Apple Reminders and **Notes** for Apple Notes. The message toolbar’s **…** menu can start either from a message.
- Choose System, Light or Dark in Settings. The Mac app and installer use a warm orange accent.
- Choose a From address for a new message or reply. Additional addresses must be enabled in iCloud Mail.

## Building and testing

Run these commands on a Mac with Apple Command Line Tools and Python 3.11 or later. The domain tests also require Node.js 20 or later.

```sh
cd macOS
node --test tests/domains.test.js
python3 tests/test_mail.py -v
./build.sh --test
./distribution/package.sh
```

The interface test uses simulated mail and Apple services on Apple silicon. The package script builds a universal, locally signed DMG with its own mail runtime. Set the optional LUMEN_SENDER environment variable to suggest one custom address in a personal build. That address will be readable inside the installer. Leave it unset for a generic build.

Keep personal configuration, account credentials, mailbox data, signing identities and installers out of source control.

### Windows and Linux builds

Use Python 3.11 or later and a recent .NET SDK. Run the following from the repository root. The build downloads the pinned Windows Python runtime, WebView2 SDK and .NET reference assemblies and verifies their checksums. Packages appear in `desktop/build/artifacts`.

```sh
python3 desktop/test_backend.py
python3 desktop/build.py
```

For Linux alone, `python3 desktop/build.py --linux-only` needs just Python. The installed Linux launcher and Windows setup EXE each support `--check-setup`. This mode uses an empty test profile and exits when the sign-in interface and mail worker are ready.

GitHub Actions runs desktop checks on pushes to the desktop code. For the 1.2.1 release, a main-branch change to the release notes with the exact commit message `Publish Lumen Mail 1.2.1` also builds the Mac app, publishes all three packages once the checks pass, and re-downloads and verifies the assets. Publication requires a private repository and will stop if the release already exists.
