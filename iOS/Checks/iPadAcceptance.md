# iPad acceptance checks

Use the universal build on 11- and 13-inch iPad simulators and at least one touch device. Use fictional messages and a local scripted mail account with multiple pages, older Archive results, pending senders, quiet-delivery mail, a custom folder, an attachment and a remote image served by a local test server. Keep real credentials and delivery disabled. Record device, OS, window dimensions, orientation, text size, input method and observed result. The boxes are release checks to run on Apple platforms.

## Layout and interaction

- [ ] At wide size, see folders, message list and a reader with room for the message. Choose a folder and an item. The list stays in the same mailbox and visibly selects the opened row. Hide and restore the folder rail using its toolbar button and Command-Option-1.
- [ ] In portrait or an intermediate window, use the heading’s Mailboxes button to choose a built-in and a custom folder. The list and reader fit beside each other. At compact width, the list fills the window. Opening a message pushes a full-width reader, and Back returns to the same mailbox with the previous row selected.
- [ ] With a message and reply in progress, rotate and resize through all three layouts, including Split View and Stage Manager. Verify the selected subject and saved reply persist. Check largest Dynamic Type, VoiceOver selected and unread announcements, Full Keyboard Access, and touch targets.
- [ ] With a message selected in a split layout, enter Read full screen and leave by its visible control and by Escape. The same message remains selected. With no message selected, the action is absent and the list remains usable.
- [ ] Compose with Command-N, open Reply with Command-R, and exercise Command-Return through the configured fixture. Verify equivalent controls without a keyboard.
- [ ] On a small iPhone, use the heading menu to open a custom folder. Move a sample message there, pick that folder, and return it to Inbox. Verify the current folder is announced and the menu shows its checkmark. Repeat with VoiceOver and largest Dynamic Type. Verify one visible Compose and one visible Zen control in normal mailbox browsing.

## Mailbox completeness and recovery

- [ ] From a short Inbox list, choose Load older messages and verify an older page appears. Repeat in a non-Inbox folder with multiple pages.
- [ ] Search for a local result, then request Archive and all-folder searches. Verify local scope, progress, remote completeness and an older Archive result. With an interrupted connection, observe downloaded mail, partial or unavailable search status and an operable Retry. Reconnect and recover both search and ordinary refresh.
- [ ] Verify the pending sender count is visible from Inbox, including at Inbox Zero. Open a held message, use the sender decision controls, and check the released message and independent Undo. Exercise the sender-sync warning and retry with the offline fixture.
- [ ] Discover Mailbox tools, Sender Review and Files in wide and narrow windows. Verify archive, undo, pin, unread filtering and batch selection stay reachable.

## Drafts and reply

- [ ] Save a new message with recipient, Cc, subject, body and a file using Close. Open Drafts, search by subject or filename, and reopen it. Relaunch the account fixture and recover the same single draft with exact fields and attachment.
- [ ] Begin replying inline to A. Edit body, then To and Subject. Open B and return to A, rotate, background and relaunch. Drafts contains one exact copy of the reply, and returning to A resumes it. Change To or Subject again without touching the body and verify both persist.
- [ ] Expand the inline reply, change sender, add Cc or Bcc and an attachment, and Close. Reopen the same draft from Drafts and from A, then intentionally Discard it. Verify it disappears. Exercise Reply All and Forward in both wide and compact layouts and verify the recipients or original quotation.
- [ ] With the onscreen keyboard open in portrait and landscape, reach recipient, Cc/Bcc, subject, attachment, body, Close, draft status and Send. Repeat at the largest accessibility text setting and in a narrow iPad window with a hardware keyboard. Verify scrolling, focus and draft retention. On iPad, use Apple Pencil Scribble in To, Subject and Body.
- [ ] Reject malformed recipients and empty inline replies. Check the missing-attachment prompt and Sent-copy feedback against the fixture. Verify visible sample mode cannot send.

## Zen and image choices

- [ ] Turn on Zen Mode and verify it stays at the mailbox. Open My day, accept or dismiss a suggestion, and verify it is reflected after closing and reopening. Follow-up is opt-in for each send, and My day explains when follow-ups appear.
- [ ] Start a five-minute session by choice, then end it using the visible action and Escape. End another session by expiry. After closing the summary, the original folder and selected message are still available. Repeat with no initial selection.
- [ ] Use Show new mail now from Inbox or My day and verify deferred messages appear. Distinguish quiet delivery from sender review and verify both are reachable without a keyboard.
- [ ] With a local image server, open messages from a history-only domain and confirm no remote requests. Review the explicit domain approval language, allow the domain, then verify permitted image loads and the per-message Load/Hide controls in Inbox and Archive. Check offline behavior and Decline.
