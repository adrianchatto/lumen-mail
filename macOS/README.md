# Lumen Mail

A Mac email client with a Spark-inspired layout for one iCloud Mail account. This independent app uses its own design and has no affiliation with Spark or Apple.

## Install on another Mac

The Lumen Mail 1.1.2 disk image supports Apple silicon and Intel Macs running macOS 13 or later. It includes the mail runtime. The receiving Mac needs no Python installation or developer tools.

1. Transfer **Lumen-Mail-1.1.2.dmg** with AirDrop, iCloud Drive or a USB drive. Keep the existing copy of Lumen on the original Mac to avoid another Keychain prompt.
2. Open the disk image and drag **Lumen Mail** onto **Applications**. If your Mac requires administrator approval to install there, you can instead use the Applications folder inside your home folder.
3. Eject the disk image. Launch Lumen from the folder you copied it to. This personal build is locally signed and has no Apple notarisation. If macOS blocks first launch, see [Apple’s instructions](https://support.apple.com/en-us/102445) and check the app’s source before approving it.
4. Sign in on this Mac with a new app-specific password. Give each password a name that identifies the Mac, so that you can revoke it separately.

The installer includes no messages or account information. A fresh installation starts with the iCloud connection screen. Mailbox operations sync through iCloud after sign-in. Local drafts, pins, snoozes and preferences stay on the Mac that created them.

## Connect to iCloud

1. Open **Lumen Mail** in your home folder’s **Applications** folder. Choose **Connect for live mail** in the lower left.
2. At [Apple Account](https://account.apple.com/), choose **Sign-In and Security → App-Specific Passwords**. Generate one for Lumen Mail. Apple requires two-factor authentication for this feature.
3. Back in Lumen, choose **Enter app-specific password** and paste it into the secure Mac prompt. Keep your usual Apple Account password private. Sign-in is checked against iCloud before the app saves the app-specific password in your Mac’s login Keychain.

See [Apple’s app-specific password guide](https://support.apple.com/en-us/102654) and [Apple’s iCloud Mail settings](https://support.apple.com/en-la/102525). If you revoke the password, use the iCloud Mail button in the sidebar to disconnect, then reconnect with a new one.

The original Mac has an encrypted snapshot of recent messages. Some long messages have only an excerpt until connected. The app checks Inbox every two minutes while running and refreshes other mailboxes when opened. The left-hand counts refer to mail currently loaded. Use **Load older messages** to go further back.

## Swipe actions

Swipe across an Inbox message with two fingers on the trackpad or drag it with the mouse. Release once the action lights up. Drag back towards the centre before releasing to cancel. A left swipe archives by default and a right swipe moves the message to Trash. To recover a message, open Archive or Trash and choose **Move to Inbox**. Mailbox moves require a live connection.

Click the sliders beside Lumen or press **⌘,**. Choose each direction under **Swipe actions** and click **Done**. You can select Archive, Delete, Read / unread, Pin / unpin, Snooze 1 hour or Off. Archive and Snooze apply to Inbox messages. Local drafts ignore swipes. The choices are saved on this Mac. **Restore defaults** followed by **Done** returns to the original directions.

## Writing mail

New messages open across the workspace beside the sidebar. Replies and forwards fill the reading pane. The diagonal arrows in the toolbar switch between these two sizes. The app remembers the size you choose. Selecting another message saves the draft. The original text appears under **Original message** and goes with the reply unless you clear **Include in message**.

## Using your inbox

- **Smart** groups Inbox into Pinned, People, Notifications and Newsletters. Click the category above a subject to change the rule for that sender. **All mail** displays Inbox in date order.
- Search checks downloaded text, names, attachments and addresses. Once connected, **Search iCloud** checks the sender, recipient and subject in the current mailbox, returning the latest 50 matches for an ASCII query.
- Reading uses previews without automatically marking mail read. Use the envelope button to change that status. Archive and Trash move the selected message on iCloud. Opening a link requires confirmation and launches the browser. Mail displays as text with links, without loading remote images.
- Choose **Compose**, **Reply**, **Reply all** or **Forward**. The app presents a confirmation before sending. You can attach up to 14 MB of files per message. Forwarding includes the message text. Add any files separately.
- Closing the composer saves a draft on this Mac. When reopening a draft, reattach any files before sending. Your local drafts, grouping choices, pins and snoozes stay on this Mac. A snoozed message reappears in Lumen when due while the app is running, or when it next opens.
- **Disconnect this Mac** removes the saved iCloud password. The encrypted cache and local drafts remain under `~/Library/Application Support/Lumen Mail/`. The original profile uses `Mailbox.sealed`. If a second profile was imported, Lumen opens `Mailbox-2.sealed` by default. Each uses separate login Keychain entries. For access to the original profile after you have recovered Keychain access, quit Lumen and launch it with `open "$HOME/Applications/Lumen Mail.app" --args --original-profile`. Changes to one profile do not change the other profile’s local drafts or settings. Rebuilding the app can cause macOS to request access again.

## Keyboard shortcuts

| Keys | Action |
| --- | --- |
| ⌘N | Compose |
| ⌘K or ⌘F | Search mail |
| ⌘R | Refresh |
| ⌘, | Swipe settings and account access |
| J and K | Next and previous message |
| R and F | Reply and forward |
| E | Archive the selected Inbox message |
| U | Toggle read state |
| P | Pin or unpin |
| ⌘Return | Request send confirmation |
| Escape | Dismiss a panel or save and close the composer |

## Source and tests

The portable disk image includes Swift, AppKit and WebKit client code with a separate mail worker, a bundled subset of CPython 3.14.11 and OpenSSL 3.5.10. The worker uses TLS for IMAP and STARTTLS for SMTP. The app supplies credentials through a private pipe. See the third-party licences inside Contents/Resources/Notices in the app bundle.

To build a new disk image from source, use a build Mac with Apple Command Line Tools and Python 3.11 or later. From the unzipped source directory, run **./distribution/package.sh**. The build script downloads the official CPython package for extraction, verifies its signature and digest, and installs disk imaging tools into a temporary environment. It produces **build/Lumen-Mail-1.1.2.dmg**. Distribute the same image to all your Macs. Rebuilding can change the app signature and trigger another Keychain request.

The following commands run local tests on an Apple silicon build machine.

```sh
/usr/bin/python3 -IB tests/test_mail.py -v
./build.sh --test
```

The UI tests use fictional mail. Transport tests use simulated servers. The original development command **./build.sh** makes a local Apple silicon build that depends on command line tools. Use the disk image for installation on other Macs.
