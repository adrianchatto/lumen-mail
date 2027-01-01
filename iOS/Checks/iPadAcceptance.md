# iPad acceptance checks

Run these checks on iPad simulators and at least one touch device after building the universal iOS target.

## Layout and interaction

- [ ] At a wide landscape size, folders, message list and reader stay visible as three columns. Choosing a folder refreshes the list; choosing a message opens it in the reader without changing the selected folder.
- [ ] At portrait and narrow split-view widths, selecting a message keeps the message list beside the reader. The folder toolbar opens mailbox selection; selecting a folder returns to its message list.
- [ ] At wide landscape size, the folder rail control hides and restores the folder column while preserving the message list and reader.
- [ ] The iPhone build retains its existing single-column navigation and reply buttons.
- [ ] The message list still supports pull to refresh, search, and the existing archive and pin actions.
- [ ] Zen focus hides both navigation panes. Escape exits it. Starting the existing Zen focus session continues to show the focused reader.
- [ ] Compose with Command-N, collapse/restore folders with Command-Option-1, reply with Command-Return, and verify the visible controls remain usable without a keyboard.

## Reply and text input

- [ ] Expand the inline reply, edit the recipient and body, and send a valid reply. Confirm normal sender selection, outgoing validation, and Sent-copy feedback are used.
- [ ] A malformed recipient or empty reply is rejected; no send starts. A message mentioning an attachment shows the existing confirmation before sending without one.
- [ ] Backgrounding while editing keeps the draft. Replies in preview mode remain unsendable.
- [ ] Scribble into recipient, subject, and reply text inputs with Apple Pencil. Confirm handwriting converts through the native iOS text controls.

## iPad-specific presentation

- [ ] Confirm the folder menu, Sender Review and Files sheets fit portrait and landscape, and the reader’s More menu and sender details remain reachable.
- [ ] Rotate while a message is open and while a reply is expanded. Selection and draft text remain intact.
- [ ] Verify VoiceOver labels for folder visibility, message selection, Zen focus, and inline reply send.
