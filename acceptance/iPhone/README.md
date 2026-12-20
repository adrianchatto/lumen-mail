# iPhone regression checks

Run the commands below from this directory on a Mac with Xcode. The tests use sample messages.

```sh
bash ../../iOS/Checks/verify.sh
bash reconnect.sh
bash simulator.sh
```

The first command runs store, mail protocol and preview checks, then builds the iPhone app without signing. The reconnect check copies the store into a temporary directory, replaces network access with a scripted mailbox and redirects storage. It exercises both sides of a dropped connection. If the move succeeded before the connection dropped, the app must avoid repeating it. Otherwise, it must check the server before retrying.

The simulator script creates a temporary iPhone, runs the UI tests, then removes the temporary device. Set `RUNTIME` or `DEVICE_TYPE` to select an installed runtime or device type. The temporary target includes a synthetic Archive search provider. The app project and your mailbox are unchanged.

To check automatic Archive search by itself, run `bash simulator.sh -only-testing:UIProbe/UIProbe/testArchiveSearch`. The test first checks for the manual Archive option on a local match. It then searches for a word found only in an older message and opens the automatic result.
