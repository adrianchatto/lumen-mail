# Buddha Mail for iPhone parity checks

Run `bash Checks/verify.sh` from the iPhone project with full Xcode. The shared checks use sample messages and scripted IMAP and SMTP responses. The HTML checks render in WebKit with a local network observer. The script does not contact iCloud Mail or install on a device.

| Area | Regression case |
| --- | --- |
| Folders and bulk moves | Select multiple sample messages and move them. Undo before four seconds and check that every message stays in its original folder. Let the next move finish and check Archive. Repeat with mark-as-read disabled. Scripted IMAP covers custom paths and a rejected or missing UID. |
| Sender review | Seed an existing inbox, then load messages from a new domain and its subdomain. Allow one and decline the other. Check Declined, return it to Pending, then undo. Verify exact aliases, IDNs, older pages and UID validity changes. |
| Sender sync | Test an existing Mac approval with a read message held at Inbox Zero on iPhone, preserve Unread only, then Show all. Simulate iPhone decline offline, restart, reconnect and merge on desktop. Return the domain to Pending and allow it on the phone. Check account isolation, canonical bytes, malformed and reordered IMAP responses, UIDVALIDITY, conflicts, duplicate events, undo and retry. |
| Search and sending | Script a server match older than the loaded page and a filename-only hit. Verify the From header and SMTP envelope sender for an enabled alias. Check that replying to a delivered alias selects that address and reply-all excludes all configured addresses. |
| Cached mail and preferences | Decode legacy preferences with custom swipes, pins and drafts. Verify System, Light and Dark. On a test account with downloaded mail, reopen offline, read cached content and check that no move is queued. |
| Files | Open a PDF, check Quick Look, save and share. Pin a downloaded document and one chosen from iCloud Drive. Reopen the app, verify the pins, attach a pin to an unsent draft and unpin it. Verify that the original is intact, another account has separate files, and sample pins disappear on exit. |
| Attachment reminder | Check authored text and subject, excluded requests, negations, quoted replies, inherited subjects and attached files with the automated fixtures. Confirm that Attach a file, Send anyway and Cancel appear only for missing attachments. |
| Inbox Zero | Confirm an empty Inbox from a successful unfiltered refresh. Snooze or hold the remaining senders for review and verify the scene appears. Undo and confirm the working inbox returns. Clear it again after receiving a sample message and confirm the artwork alternates between the lotus pond and tea. Check both descriptions with VoiceOver and review Light, Dark and large type. Search, Unread only, empty folders and network errors must not trigger the artwork. |
| Reminders and Notes | On a test device, check permission denial, list selection, message-seeded creation, editing, completion and opening the share sheet from a sample message. |
| HTML reader | Read multipart and HTML-only synthetic mail. Verify local inline images, receipt layout, text fallback, remote images blocked by default, and explicit opt-in. |
| Upgrade | On a test device with an existing build, install with the original team and bundle ID. Check the saved sign-in, draft, pin, snooze and swipe settings. |

iCloud compatibility and the physical-device upgrade, Reminders permission flow, and share destination need a device test. The automated build uses code signing disabled and does not install the app.
