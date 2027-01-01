# Buddha Mail

*Inbox zero. Inner peace.*

Buddha Mail 1.5.9 combines an iCloud inbox with Apple Reminders and Apple Notes. Each Mac uses its own login Keychain and encrypted mail cache.

## Update an existing installation

Finish mailbox changes and quit any running copy of **Lumen Mail** or **Buddha Mail**. In Finder, extract the local ZIP or open the disk image and drag **Buddha Mail** to the folder where you keep the app. If an older **Buddha Mail** is already there, choose **Replace**. On a first upgrade from Lumen Mail, the name changes and Finder may keep both applications. Launch only **Buddha Mail** and use its new icon for your Dock shortcut. Keep your previous installer available.

The app reuses the existing profile and Keychain entries. This is an ad hoc build. macOS may ask for your login Keychain password to grant the replacement permission. If you cannot unlock the profile, leave the existing encrypted files and Keychain entries intact.

## Install on another Mac

The Buddha Mail 1.5.9 disk image supports Apple silicon and Intel Macs running macOS 13 or later. It includes the mail runtime. The receiving Mac needs no Python installation or developer tools.

1. Transfer **Buddha-Mail-1.5.9.dmg** with AirDrop, iCloud Drive or a USB drive.
2. Open the disk image and drag **Buddha Mail** onto **Applications**. If your Mac requires administrator approval to install there, you can instead use the Applications folder inside your home folder.
3. Eject the disk image. Launch Buddha Mail from the folder you copied it to. This personal build is locally signed and has no Apple notarisation. If macOS blocks first launch, see [Apple’s instructions](https://support.apple.com/en-us/102445) and check the app’s source before approving it.
4. Sign in on this Mac with a new app-specific password. Give each password a name that identifies the Mac, so that you can revoke it separately.

The installer contains no mail or passwords. A personal build can include a suggested From address. A fresh installation starts with the iCloud connection screen. Mailbox operations sync through iCloud after sign-in. Snoozes and sender decisions sync through iCloud Mail. Choose **Settings → Mail experience → Zen Mode** or use the leaf button in the toolbar. Only Zen switches, timing and desktop hand-offs sync alongside sender decisions and mailbox changes. New message pins use iCloud Mail flags. Drafts, VIP addresses, tasks and follow-ups stay on this Mac.

## Connect to iCloud

1. Open **Buddha Mail** in your home folder’s **Applications** folder. Choose **Connect for live mail** in the lower left.
2. At [Apple Account](https://account.apple.com/), choose **Sign-In and Security → App-Specific Passwords**. Generate one for Buddha Mail. Apple requires two-factor authentication for this feature.
3. Back in Buddha Mail, choose **Enter app-specific password** and paste it into the secure Mac prompt. Keep your usual Apple Account password private. Sign-in is checked against iCloud before the app saves the app-specific password in your Mac’s login Keychain.

See [Apple’s app-specific password guide](https://support.apple.com/en-us/102654) and [Apple’s iCloud Mail settings](https://support.apple.com/en-la/102525). If you revoke the password, use the iCloud Mail button in the sidebar to disconnect, then reconnect with a new one.

A previous installation may hold an encrypted snapshot of recent messages. Some long messages have only an excerpt until connected. The app checks Inbox every two minutes while running and refreshes other mailboxes when opened. The left-hand counts refer to mail currently loaded. Use **Load older messages** to go further back.

## Review new domains

**Review** sits beneath Inbox. Its badge counts new domains. Open a held message and choose **Allow domain** or **Decline domain**. You can also use **…** on an Inbox message. The choice applies to everyone at that exact domain. A subdomain such as news.example.org gets its own choice.

**Allow** returns held mail to the Inbox and lets remote images load automatically when you open formatted messages online. Loading an image can tell the sender you opened it. The choice covers everyone at that domain and syncs through iCloud Mail. **Decline** keeps mail in **Review → Declined**, where you can choose **Allow again**. **Undo** reverses a recent decision. When you undo a decision about a familiar sender, that sender returns to the Inbox on this device and automatic image permission is revoked through iCloud. To change an earlier choice, open **Settings → Manage sender domains**. Use **Review again** to hold its Inbox messages for a new decision.

Update Buddha Mail on all your devices and open it on the Mac where you made the original choice. The first successful sync shares existing explicit approvals and declines with the same iCloud Mail account. Leave both apps open for a refresh, or click **Refresh**. A change made offline stays in the encrypted profile and syncs after reconnection. The newest explicit choice wins. If two old app versions disagree and neither recorded a date, the decline wins until you make a new choice.

An approved message keeps its read status. If **Unread only** hides it, click **Show all** to include read messages. A background refresh keeps your chosen filter active.

### How sender sync works

Buddha Mail stores small decision records in a dedicated **Buddha Mail Decisions** folder in your iCloud mailbox. Other mail apps may show this folder. Leave it in place. The records contain a domain, your choice, a time, an event identifier and an account hash. They contain no message text or individual sender addresses. The app uses IMAP to save them directly in the folder. Nothing is emailed to a third party. These records share the privacy of your iCloud mailbox, so anyone with write access to that mailbox can potentially change them.

Screening leaves received messages, their read flags and their folder locations unchanged. If the decision folder is unavailable, you can keep reading mail and retry from **Settings → Manage sender domains**. Saving a choice starts a separate sync. While the app is visible and online it checks again about every 15 seconds. Temporary connection failures retry after 2, 5, 15, 30 and then 60 seconds. A warning appears after three consecutive temporary failures. If iCloud rejects the sign-in or limits connections, follow the specific sign-in message.

Screening uses the From address. It does not authenticate a sender or replace spam protection. Familiar domains learned from local mail stay on that device. A fresh profile starts from the first Inbox page and learns additional history as it loads, excluding Junk and Trash. Older correspondence may still be flagged for review.

## Inbox Zero

A fully loaded, clear Inbox reveals one of two illustrations. The Buddha meditates by a lotus pond or pauses for tea beneath a pine. The scene stays in place through refreshes and changes the next time you clear your inbox. Both pictures are included in the app.

An empty search or filter, an offline mailbox, and pending moves never trigger the illustration. Snoozed mail and new senders stay available in their own views. If there are domains waiting for a decision, a link opens Review.

## Pinned files and attachments

Select an attachment in a message to preview a PDF, common image or plain text file in Buddha Mail. The download button opens **Save As**. Files that cannot be safely previewed can still be saved. Preview supports up to 25 MB for PDFs and images, and 2 MB for UTF-8 text.

Use the pin beside an attachment, or open **Files → Pin files** to browse your Mac and iCloud Drive. Pins are encrypted copies for this mailbox on this Mac. You can search, preview, save or attach a copy from Files. Select **Pinned** in the composer to add one to a message. Unpinning removes the saved copy and leaves the original alone.

Files holds up to 100 pins or 100 MB in total, with a 25 MB limit per file. Attachments on one outgoing message must total 14 MB or less.

## Swipe actions

Swipe across an Inbox message with two fingers on the trackpad or drag it with the mouse. Release once the action lights up. Drag back towards the centre before releasing to cancel. A rightward swipe archives by default. A leftward swipe asks you to confirm moving the message to Trash. Select **Undo** while it appears to cancel a move. After the move, open Archive or Trash and choose **Move to Inbox**. Mailbox moves require a live connection.

Click the sliders beside Buddha Mail or press **⌘,**. Choose each direction under **Swipe actions** and click **Done**. You can select Archive, Move to Trash, Read / unread, Pin / unpin, Snooze 1 hour or Off. Archive and Snooze apply to Inbox messages. Local drafts ignore swipes. The choices are saved on this Mac. **Reset swipes** followed by **Done** restores the defaults.

## Zen Mode

Use the toolbar leaf to turn Zen Mode on or off. Open **My day** to choose a focus session, dismiss suggested priorities, or see follow-ups. **End session** returns to the mailbox.

To check for a reply, select **Follow up** for that specific message in the composer. The item appears in **My day** on this device. Due alerts appear in Buddha Mail while it is open, visible and online. Buddha Mail checks downloaded Inbox mail for matching reply headers.

## Organise mail

- Click **Undo** within four seconds of a move to cancel it. Changes run in the background. A failed move leaves that item in the list. Refresh if a network interruption leaves the outcome uncertain.
- Archive marks messages read by default. To keep their previous status, turn off **Mark as read when archiving** in Settings.
- Drag the sender’s initials onto a mailbox. For custom folders, use **…** above the message to choose a destination.
- Use ⌘-click to toggle individual messages, Shift-click for a range and ⌘A for all visible messages. The selection toolbar offers Archive, Delete, Read, Unread, Pin and Move. Local drafts stay on this Mac.
- Choose **System**, **Light** or **Dark** in Settings. System follows your Mac’s appearance.

## Tasks and Notes

The first time you open **Tasks**, allow access to Reminders. Choose a list, add a reminder and optionally set a date and time to schedule an alert. Use the circle to complete or reopen a reminder. Editing a due time replaces existing time alerts with one at the chosen time. To keep existing alerts, leave the due time unchanged.

Choose **Notes** and allow Automation access to Apple Notes. Choose a folder to see titles, then open a note to read its text. You can create notes, edit a title and append text. Use Apple Notes for protected notes, rich formatting and attachments. Apple apps manage sync according to the selected accounts and lists. Changes to a shared folder or list can be visible to others.

The **…** menu on a message opens a reminder or note form with the message subject and sender context. Check the destination before saving. The original email stays in its mailbox. The refresh button reloads changes made in Apple apps. Permission controls are in System Settings under Privacy & Security.

## Writing mail

Choose an address in **From**. To add an alias or custom domain, enable it in iCloud Mail and enter it in **Settings → Sending addresses**. You can choose a default. Replies prefer the address that received the original. iCloud validates the sender when you send. The app signs in with your primary iCloud address.


New messages open across the workspace beside the sidebar. Replies and forwards fill the reading pane. The diagonal arrows in the toolbar switch between these two sizes. The app remembers the size you choose. Selecting another message saves the draft. The original text appears under **Original message** and goes with the reply unless you clear **Include in message**.

## Using your inbox

- **Smart** groups Inbox into Pinned, People, Notifications and Newsletters. Click the category above a subject to change the rule for that sender. **All mail** displays Inbox in date order.
- Type in Search. If no visible saved message matches, the app checks iCloud Archive after you pause typing. It can match words in headers or message text and retrieves up to 50 of the most recent matches. Selecting an Archive result opens it without moving it to the Inbox.
- If you already have local matches, choose **Search iCloud Archive** to include older messages. The iCloud button for your current folder is still available. **Clear filter** reveals filtered results. A failed server search offers a retry and leaves saved messages available.
- Selecting a message marks it read. A passive preview may stay unread until you interact with it. Use the envelope button to change that status. Archive and Trash move the selected message on iCloud. Opening a link requires confirmation and launches the browser. Full HTML messages open in an isolated formatted view. Use **Show plain text** to switch to the text used for previews and quotes. Embedded raster images can display automatically. Remote HTTPS images load automatically online when you have explicitly allowed the sender’s domain. This applies in the Inbox, Archive and other folders, including images served from a CDN. For familiar and pending senders, choose **Load remote images** in a formatted message to load them once. Declined domains cannot load remote images. Scripts, unsafe URLs and local-network image hosts stay blocked.
- Choose **Compose**, **Reply**, **Reply all** or **Forward**. Send delivers immediately. If your subject or message mentions a missing attachment, choose **Attach a file** or **Send anyway**. The reminder skips quoted messages. You can attach up to 14 MB of files per message. Forwarding includes the message text. Add any files separately.
- Closing the composer saves a draft on this Mac. When reopening a draft, reattach any files before sending. New message pins use iCloud Mail flags. Your drafts and grouping choices stay on this Mac. Snoozes and sender decisions sync through iCloud Mail. A snoozed message reappears in Buddha Mail when due while the app is running, or when it next opens.
- **Disconnect this Mac** removes the saved iCloud password. To preserve existing profiles, the encrypted cache and local drafts remain under `~/Library/Application Support/Lumen Mail/`. The original profile uses `Mailbox.sealed`. If a second profile was imported, Buddha Mail opens `Mailbox-2.sealed` by default. Each uses separate login Keychain entries. For access to the original profile after you have recovered Keychain access, quit Buddha Mail and launch it with `open "$HOME/Applications/Buddha Mail.app" --args --original-profile`. Changes to one profile do not change the other profile’s local drafts or settings. Rebuilding the app can cause macOS to request access again.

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
| ⌘Return | Send message |
| Escape | Dismiss a panel or save and close the composer |

## Source and tests

The portable disk image includes Swift, AppKit and WebKit client code with a separate mail worker, a bundled subset of CPython 3.14.11 and OpenSSL 3.5.10. The worker uses TLS for IMAP and STARTTLS for SMTP. The app supplies credentials through a private pipe. See the third-party licences inside Contents/Resources/Notices in the app bundle.

To build a new disk image from source, use a build Mac with Apple Command Line Tools and Python 3.11 or later. From the `macOS` source directory, run `./distribution/package.sh`. If `python3` refers to an older system interpreter, set `PYTHON` to your newer Python executable first. The build script downloads the official CPython package for extraction, verifies its signature and digest, and installs disk imaging tools into a temporary environment. It produces **build/Buddha-Mail-1.5.9.dmg**. Distribute the same image to all your Macs. Rebuilding can change the app signature and trigger another Keychain request.

The following commands run local tests on an Apple silicon build machine. The JavaScript tests use Node.js 20 or later. Set `BUDDHA_TEST_BROWSER` to a Chromium executable and `BUDDHA_TEST_PLAYWRIGHT` to a Playwright Core module to include the desktop browser tests.

```sh
node --test tests/*.test.js
/usr/bin/python3 -IB tests/test_mail.py -v
./build.sh --test
```

The UI tests use fictional mail. Transport tests use simulated servers. The original development command **./build.sh** makes a local Apple silicon build that depends on command line tools. Use the disk image for installation on other Macs.
