## Install, update and sign in

Buddha Mail connects to **iCloud Mail**. The app was previously called Lumen Mail. Existing account and storage identifiers remain compatible.

This guide describes the current source. The packaged desktop downloads are version **1.5.9**, and the iPhone project is **2.0.5**. They predate some features and the new identity described here. iPad is a source preview, not a separate published release.

Try sample mail before connecting. On iPhone or iPad choose **Explore with sample mail**. On the Windows or Linux setup screen choose **Try a sample inbox**. Practice does not send real mail. On portable desktop, exit the preview or cancel sign-in to return to setup.

### Choose your device

- **Mac** — Open the [downloads](#downloads), choose Mac and open the disk image. Drag Buddha Mail into Applications. If you have a ZIP instead, double-click it and drag the extracted app into Applications. To update, quit with **⌘Q**, replace the existing app and reopen it from Applications. Choose **Buddha Mail → About Buddha Mail** to check the running version.
- **Windows** — Download the x64 installer, check its checksum against the release manifest, run it under your usual account and open Buddha Mail from Start.
- **Linux** — Choose Linux in Downloads for the package and dependency list. After installing dependencies, paste the full block in step 2 as your regular user. It downloads, checks and installs the package in one go. Open Buddha Mail from your desktop app menu.
- **iPhone** — The public ZIP contains an Xcode project. On a Mac, extract it, open the project, select your signing team and connected iPhone, then run it. Keep the same team and bundle identifier for updates. If the signing profile expires, rebuild with Xcode. See the [iPhone walkthrough](https://github.com/adrianchatto/lumen-mail/blob/main/iOS/Start%20Here.txt).
- **iPad** — The iPad version is available as a source preview. You’ll need iPadOS 17 or later, a Mac with compatible Xcode and an Apple Account for signing. In Downloads choose iPad, download the source ZIP, unzip it and open `iOS/BuddhaMail.xcodeproj`. Select your Apple development team, choose the iPad run destination and press **⌘R**. The archive is pinned to the reviewed source commit.

The Mac app is locally signed without Apple notarisation. The Windows installer is unsigned. Review the [installation guide and checksum instructions](https://github.com/adrianchatto/lumen-mail/blob/main/INSTALL.md) before opening a download.

### Connect your mailbox

1. At [Apple Account](https://account.apple.com/), open **Sign-In and Security → App-Specific Passwords**. Two-factor authentication is required.
2. Generate a password for this device. Give it a recognisable label, such as Buddha Mail Mac.
3. In Buddha Mail enter your primary iCloud Mail address and the generated password. Keep your regular Apple Account password private.
4. Use the same primary address on your other devices. For another sending address, add an alias already authorised in iCloud and check **From** before sending.

## Read mail, change views and reach Inbox Zero

**Desktop and iPad in a roomy landscape layout** show mailboxes on the left, messages in the middle and a reader on the right. Select a message to open it. In a narrower desktop window, use **Folders** to choose a mailbox and **Messages** to go back to the list. On iPad, the folder rail can be hidden, and full-screen Zen focus hides both navigation panes. **iPhone and compact iPad layouts** open the mailbox list from **Mailboxes**. Tap a message to read it and go back to return to the list. Open **Tools** for Tasks, Notes and Files on desktop.

- **Smart** groups mail into Pinned, People, Notifications and Newsletters. Expand a group to see its messages. Choose **All mail** for a single list.
- **Unread** hides messages you have read. The attachments and pinned filters narrow the list further. Choose **All**, **Show all** or **Clear filter** to restore the view.
- **Read status** changes when you open a message. The unread dot should disappear immediately. Use the envelope action to mark it unread again. If iCloud rejects the change, the dot can return.
- **Formatted mail** shows HTML and embedded pictures. On desktop choose **Show plain text** for a simpler view. **Load remote images** contacts the image host and may reveal that you opened the message. While online, an explicit **Allow domain** decision permits automatic remote images in all desktop folders, but only in the Inbox on iPhone and iPad. A sender recognised only from history still requires manual loading.

Inbox Zero means the active inbox has cleared. Check **Review** for held senders and **Snoozed** for mail due later. If the app offers **Load older messages**, there is more mail to fetch. An empty filtered view alone does not establish Inbox Zero.

## Screen new senders and recover declined mail

A sender decision covers the **exact domain** after the @ sign. For example, approving news.example.com applies to other addresses at news.example.com. Check the spelling before deciding.

1. On desktop open **Review**. On iPhone or iPad tap the pending count or choose **Sender Review** from **Mailbox tools**, even at Inbox Zero.
2. Open the held email. Choose **Allow domain**, review the disclosure and confirm to admit that domain, or choose **Decline** to keep its messages out of the normal Buddha Mail inbox.
3. From an open message, desktop also offers **More → Allow domain** with a confirmation. To reverse a decision, open **Review → Declined** and choose **Allow again**, or open **Manage** to change the domain rule. **Review again** returns it to screening.

**Where did the email go?** Decline leaves the original in your iCloud Inbox. It does not delete the message, stop future delivery or move it to Junk. Other mail clients can still show it. Declined displays downloaded messages. Manage lists rules, including domains with no downloaded mail.

Explicit decisions sync between updated devices using the same account. If mail seems missing after approval, check Unread only, search, snoozes and Quiet delivery. A read message stays read. If a decision fails to sync, reconnect and choose **Retry**.

## Pin an email and find it on another device

Use a message pin for an email you want to return to, such as an order confirmation. Use a file pin to keep a separate copy of an attachment.

1. Open the inbox message. Click the pin on desktop or use **Pin** in the iPhone or iPad message actions. The pin icon should remain beside the message.
2. Choose **Pins** on desktop or **Pinned** on iPhone and iPad. Smart view also groups pinned mail near the top. The date alongside it is the message date.
3. On the other device, open the same iCloud account, refresh the Inbox and check Pins. New message pins use the iCloud flagged state, so another mail app may show a flag.
4. Use **Unpin** to remove the marker. This leaves the email in its mailbox.

Older local pins may need to be unpinned and pinned again on an updated device. If the app reports that iCloud did not confirm a pin, the change is local. Reconnect, check the message and retry. The iPhone and iPad Pinned view uses Inbox messages. If you archived the email, search Archive too.

## Hand off an email with At Desk

**At desk** marks a message for attention on a computer. A useful example is a job alert you want to open beside your CV later.

1. Enable **Zen Mode** and **Back at my desk** on both devices. On desktop, open **Settings → Mail experience → Customise Zen Mode** to check the tool.
2. On iPhone, swipe left on an Inbox message and tap **At desk**. A small computer appears. You can do this without opening the email.
3. Refresh the desktop Inbox. Open **My day → Back at my desk** and select the message. The ordinary Inbox row can look unchanged.
4. When finished, choose **Clear hand-off** in the message, or use the same action on the phone.

The swipe alone leaves read status unchanged. It adds a marker without moving, forwarding, pinning or scheduling the email. Opening the email separately can mark it read. If the section is missing, check that the message is still in the Inbox, both devices are online and the tool is enabled. Empty sections can disappear.

## Archive, move, delete and undo

### On iPhone and iPad

Swipe an Inbox message fully **right** to archive when Archive is assigned to that direction. Each archive has a four-second **Undo** window. If you lose the connection, pending archives resume when you reconnect. Check **Settings → Swipe actions** if a swipe behaves differently. Other swipe actions require a tap.

For several messages, choose **Filter and select → Select messages**, select the rows and use the selection menu. Check your selection before using **Select all**. The **Mark archived mail as read** setting controls what happens to unread messages when archived.

### On desktop

Select a message and choose **Archive**, or press **E** in the Inbox. Use **Undo** before the move commits. After that, open Archive, select the message and use the move back to Inbox action. Use the message’s **More** menu to move it to another folder. Use **Folders** to choose a custom iCloud mailbox when it is not in the sidebar.

Use selection mode for a batch. Shift selects a range, and Command on Mac or Control on Windows and Linux lets you select individual rows. Check the destination before moving a batch. On desktop, drag the sender’s initials onto a mailbox to move the message. For a swipe, drag the row with the mouse or use two fingers on a Mac trackpad. Release when the action lights up, or slide back to cancel. **The desktop defaults are right to archive and left to move to Trash.** Trash asks for confirmation. Check Settings before your first swipe.

**Archive** keeps mail for later searches. **Trash** moves it to the trash mailbox. To recover a message still there, move it back to Inbox. **Decline** changes sender screening instead.

## Search saved mail and iCloud Archive

Start with a distinctive sender, subject fragment or phrase. For example, try an order number before searching a retailer’s name.

1. Search downloaded mail first. On desktop press **⌘K** on Mac or **Ctrl+K** on Windows and Linux. On iPhone and iPad use the search field.
2. If nothing visible matches, pause typing. The app checks iCloud Archive automatically in supported mailbox views. Opening an Archive result leaves it in Archive.
3. If local results already exist, choose **Search iCloud Archive** to include older mail. Desktop also offers a current-folder server search. On iPhone and iPad, **Search all iCloud folders** widens the search and can match attachment names.
4. If you still cannot find it, clear filters and try a shorter phrase. Check Review, Declined, Junk and Trash separately. Switch out of sender review before trying automatic Archive search.

A single Archive lookup returns up to 50 recent matches on desktop or 35 on iPhone and iPad. A server failure leaves downloaded results available. Reconnect and choose **Retry**.

## Write, reply, forward and save drafts

Choose **Compose** or the pencil icon for new mail. For existing mail, choose **Reply** for the sender, **Reply all** to include other recipients or **Forward** to send the contents to someone else.

1. Check **From**, especially when using an alias. Review To, Cc and Bcc before sending.
2. Add a subject and write the message. Expand quoted text if you need to check what is included. When forwarding, attach any files you want the new recipient to receive.
3. Choose **Attach** or a pinned file. The combined attachment limit is **14 MB**.
4. Choose **Send**. After validation, delivery starts immediately. If the subject or new text suggests a missing attachment, choose **Attach a file**, **Send anyway** or cancel to edit.

On desktop, use **Settings → Sending addresses** to add an authorised alias and choose your default. Replies prefer the address that received the original. Replies can be written inline in the reading pane or expanded with the diagonal arrows into the full composer, then brought back to the reading pane. Open **Original message** to review quoted text. Clear **Include in message** if you want to leave it out.

To pause a reply on desktop, close the composer or press Escape. Reopen it from **Drafts** or **My day**. Check the attachment list and reattach files before sending a reopened draft. Drafts created in the app stay on the device where you wrote them. **Discard** removes the draft.

## Open PDFs, use iCloud Drive and pin files

### On iPhone and iPad

Tap an attachment to download and preview it. Zoom or scroll a PDF, select text in a plain-text document, or use Quick Look for other supported formats. **Save to Files** and **Share** preserve the original. For a password-protected or very large PDF, save it and open it in a suitable reader.

Open **Mailbox tools → Files → Browse iCloud Drive & Files**. Tap **Browse** in Apple’s picker, then choose **iCloud Drive**, **On My iPhone**, **On My iPad** or another enabled provider. The picker gives the app the documents you select. It does not copy your entire drive into the Files screen.

### On desktop

Open the attachment in the reader to preview supported documents, images and text. Use the save action to keep an external copy. Open **Files** to browse available files or return to a pinned document.

### Keep a reusable copy

Choose the pin on an attachment or preview. Find it under **Files → Pinned files**. In the composer choose **Pinned** on desktop or **Attach → Pinned files** on iPhone and iPad. A pinned file is a protected copy for this account on this device. Later edits to the original do not update the copy. Unpinning removes the copy and leaves the original alone.

## Snooze a message or batch incoming mail

**Snooze** is for one message you want to see later. **Quiet delivery** controls when groups of new messages appear. **At desk** leaves the message in place for your computer.

- On desktop, open an Inbox message and choose the clock. Pick **In an hour**, **Tomorrow at 09:00** or **Next Monday at 09:00**. To bring it back early, open **Snoozed** and choose **Return to inbox**.
- On iPhone or iPad, use the snooze action on an Inbox message. The one-hour swipe option is useful when you are between meetings. Open **Snoozed** to check what is waiting.
- In **Customise Zen Mode**, enable **Quiet delivery** and choose a 15, 30 or 60-minute interval. Add VIP email addresses for senders you want to see at the next check. Pinned messages and desk hand-offs also bypass batching.

For an early batch, refresh manually or choose **Show the next batch now** in My day. Snoozes sync through iCloud Mail. The message returns when the app is running and the time arrives, or the next time you open it. For a timed alert, set a reminder instead.

## Set up Zen Mode and plan My day

Start in **Classic** for the regular inbox. Choose **Settings → Mail experience → Zen Mode** or use the leaf control. On desktop, review the disclosure and confirm the choice when prompted. Open **Customise Zen Mode**, turn on the tools you want and save. Switching back to Classic preserves saved work.

### Plan three priorities

1. Open **My day** to see the tools with work waiting. Empty lists may be omitted.
2. Open an important message and choose **Today**. Your choices take precedence over suggestions in **Today · up to three**.
3. Choose a priority to open the email. **Remove priority** takes it off the shortlist without deleting the email. Dismiss an unwanted suggestion, or on iPhone and iPad choose **Add to Today** to keep it.
4. For a commitment you need to keep until it is done, choose **To do**. Find saved items in **Don’t let me forget**. Mark the item complete when finished.

**Pick up a draft** returns you to unfinished replies. **Waiting for replies** is for mail you have sent. **Back at my desk** is for hand-offs from iPhone. These lists answer different questions, so an email marked At desk is not automatically a task or priority.

### Find the next small action

Open a message and choose **Find next step**. On supported Apple devices this can use on-device Apple Intelligence when available. Otherwise review a suggested line or type your own action. Change “Deal with invoice” to something concrete like “Check the invoice number against the order”, then save. Repeated snoozes can prompt **Try a smaller step**.

## Run a focus session and track replies

Open **My day** and choose **One at a time** to work through messages without a timer, or **Five-minute clear** to set a stopping point. Enable these tools in Customise Zen Mode if missing.

- **Skip** moves on without filing the message.
- **To do** records work to return to. **Snooze** brings the email back later.
- **Done & archive** completes the saved step after the archive succeeds. Use Undo promptly to cancel a mistaken move.
- At the end of a timed session, take a break or begin another round. You can leave the rest of the mail for later.

### Follow up after sending

Enable **Follow up on sent mail** in Zen Mode and set the delay in Customise Zen Mode to **1, 2, 3, 5 or 7 days**. When composing a message that needs a reply, opt in by selecting **Follow up** for that message. Check the disclosure before sending.

Open **My day → Waiting for replies** to check due items on the device where you sent the message. Desktop checks for replies and shows due alerts in the app while it is open, visible and online. On iPhone and iPad, follow-ups appear in My day when you open the app and do not send notifications. The reminder is for you. Buddha Mail never sends a follow-up automatically. A reply in downloaded Inbox mail with matching thread information clears its reminder. If the recipient starts a new conversation or replies from another system, dismiss the reminder manually after checking the mail.

## Create tasks, scheduled reminders and notes

Use a **task** for something without a deadline, a **reminder** for a particular date and time, and a **Zen To do** for a next step you want inside My day.

### Mac

1. Open **Tasks** and grant Reminders access when prompted. Choose the destination list. If there is no editable list, create one in Apple Reminders and refresh.
2. Choose **+ Task** for an undated item or **+ Reminder** for a scheduled one. Enter a title and check **Remind me at** before saving.
3. To start from an email, open its More menu and choose **Create reminder**. Edit the suggested title and add a date if you need an alert.
4. Use **Edit** to change an item. Tick the circle to finish. The active count excludes completed items. Choose **Show completed** to find and reopen one, then **Hide completed** to return to active work.

Changing a scheduled time on Mac replaces existing timed alerts with one at the new time. Leave the time unchanged to keep those alerts. Refresh the list after edits in Apple Reminders.

For a longer reference, open **Notes**, select a folder and choose **New note**. From an email use **Save to Notes**. Open a saved note to read it or append text. Use **Open Apple Notes** for protected notes, rich formatting and attachments. If access is denied, check **System Settings → Privacy & Security** for Reminders and Automation permissions, then return to Buddha Mail and choose **Retry access**.

### iPhone and iPad

Open **Mailbox tools → Tasks & Reminders**. Allow access, select a writable destination list, tap **+** and choose **New task** or **New reminder**. For a reminder, confirm the date and time before saving. If access was denied, enable full Reminders access in device Settings and try again. You can also choose **Create Reminder** from an email. Tap **Show completed** to review finished items. Use the share action to send material to Notes.

### Windows and Linux

Open **Tasks** to create items on this computer. Scheduled alerts appear inside Buddha Mail while it is open, connected and visible. For Apple’s online list, choose **iCloud Reminders**. The local list and the web list are separate. Notes opens on the web.

## Customise appearance, gestures and keyboard shortcuts

In **Settings**, choose **System**, **Light** or **Dark**, review your sending addresses and adjust swipe actions. Start with frequently used actions such as Archive and Read/Unread. Set a direction to Off if you trigger it by accident. Check **Mark archived mail as read** separately from the swipe assignments.

### Desktop keyboard reference

Use the single-letter keys while the message list or reader has focus. If you are typing in Search or a draft, leave the text field first.

- **J / K** — next or previous message. **↓ / ↑** moves focus in the list or changes the message in the reader.
- **R** — reply. **F** — forward. **C** — compose.
- **E** — archive the selected Inbox message. **U** — toggle read status. **P** — pin or unpin.
- **/** — jump to Search. On Mac, **⌘K** or **⌘F** also works.
- On Mac, **⌘A** selects visible mail when the list has focus. **⌘N** composes, **⌘R** replies, **⌃⌘A** archives, **⇧⌘R** refreshes, **⌘,** opens settings and **⌘Return** sends. The native **Mail** menu shows its available commands.
- **Escape** — dismiss a panel or save and close the desktop composer.

On Windows and Linux, **Ctrl+N** composes, **Ctrl+K** or **Ctrl+F** finds mail, **Ctrl+R** refreshes and **Ctrl+,** opens settings. On iPhone and iPad use the toolbar, swipe controls and selection menu.

## Understand sync, privacy and offline behaviour

Buddha Mail connects directly to iCloud Mail. Use the same primary address across devices. Desktop normally checks mail about every 30 seconds when the mailbox is available. On iPhone and iPad, the app checks the open mailbox periodically while active when you are not reading or composing. Sender decisions sync separately and retry quietly after a connection problem. Manual refresh checks sooner. The iPhone and iPad apps do not provide continuous background push. Open the app and pull down to refresh when testing a change.

### What travels with you

- **iCloud Mail** carries read status, mailbox moves, new message flags, snoozes and At Desk markers. Archive and Trash affect the real mailbox.
- **Sender choices** use small draft records in the **Buddha Mail Decisions** mailbox. These records contain the domain, decision and sync information. They are never emailed. Leave the mailbox in place.
- **Zen switches and intervals** use **Buddha Mail Settings**. This mailbox stores preferences without message bodies, VIP addresses or task text. Other mail clients may show both special mailboxes.
- **Apple Reminders and Notes** follow the account and list or folder you choose in Apple’s apps. Check Apple’s sync settings if those items differ between a Mac and an iPhone.

### What stays on this device

App drafts, pinned file copies, appearance, swipe choices, VIPs, saved next steps and follow-up reminders are local. Save an important file to iCloud Drive if you need the actual document elsewhere. Credentials use Apple Keychain, Windows DPAPI or the Linux desktop keyring.

A cached message can still be readable offline. Server searches, downloads and sending need a connection. iPhone and iPad queue pending archives, and sender decisions retry when connectivity returns. If an operation reports a failure, refresh before repeating it. Disconnecting a Mac removes its saved mailbox password but can leave the encrypted cache and drafts on disk.

## Troubleshoot missing mail, alerts and updates

### A message disappeared

Clear Search and any **Unread** or **Pinned** filter. Expand Smart groups or choose All mail. Check **Review → Declined**, **Snoozed**, Quiet delivery, Archive, Junk and Trash. Search iCloud Archive with a distinctive phrase. If a rule is listed in Manage, that alone does not mean a matching message has downloaded.

### The phone and computer disagree

Open both apps online and confirm the primary account. Refresh the Inbox on both. Check the original mailbox and remove any filter temporarily. A computer icon means At Desk, a pin means a flagged message, and an unread dot is independent of both. For sender sync errors use **Retry**. Keep the two Buddha Mail sync mailboxes in iCloud.

### A reminder did not alert

Check that it has a date and time. On Apple devices, check Reminders access, notification permissions and the destination list. A Zen follow-up appears in My day. A Windows or Linux local reminder appears in the open, visible app.

### Sign-in or an update fails

Use **Update sign-in** where available and enter a fresh app-specific password if the previous one was revoked. Check that iCloud Mail is enabled. After replacing a Mac app, quit any older running copy and reopen the one in Applications. On iPhone or iPad, check signing in Xcode if the app will not launch.

For help, [report an issue on GitHub](https://github.com/adrianchatto/lumen-mail/issues). Include the platform, app version, steps and expected result. Use sample mail or a redacted screenshot. Leave out addresses, message contents, passwords and personal attachments.
