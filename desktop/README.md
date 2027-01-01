# Buddha Mail on Windows and Linux

On first run, choose **Try a sample inbox** to read, archive, undo and write a practice reply using fictional mail. Exit the preview to return to setup. The preview keeps changes in memory for that visit.

To connect, open the Apple Account steps above the credential fields and generate an app-specific password. The form stays available while you use your browser. If iCloud rejects the sign-in, check the address and password. **Username format** lets you retry with the full email address or the part before `@`. Buddha Mail saves the format after a successful sign-in.

Use **Keyboard shortcuts** in the toolbar or press **F1**. In a draft, **Ctrl+F** or **Ctrl+K** saves the draft before opening mail search. You can reopen it from **Drafts**. **Ctrl+A**, **Ctrl+C**, **Ctrl+V** and **Ctrl+Z** work in the focused text editor.

If Linux cannot preview a PDF, use **Save As…** in the preview error. Cancelling the save returns to the preview error, and closing it returns to your message.

If Windows reports that the runtime is missing, choose **Open Microsoft download**, run the Evergreen Bootstrapper, then open Buddha Mail again from Start. [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/en-us/microsoft-edge/webview2/#download-section)

## Verify the packages

Run from the repository root with Python 3 and the .NET SDK available. The package check verifies the Windows payload and installs the Linux package into a temporary home.

```sh
python3 desktop/build.py
python3 desktop/check_packages.py
PYTHONPATH=macOS/src:desktop python3 -m unittest discover -s desktop -p test_backend.py
```

Set `BUDDHA_TEST_BROWSER` to a Chromium executable and `BUDDHA_TEST_PLAYWRIGHT` to the Playwright Core module. Run `node --test desktop/test_portable_ui.cjs macOS/tests/desktop-ui.test.js` to exercise the same generated interface with synthetic bridges.

For native verification, launch from Start on a clean Windows fixture and tile the GTK client to 760 × 520. Test at increased display scale with Narrator or Orca. Open a fictional message, start a reply, and cancel and reopen **Attach**. Focus should return to **Attach**, and closing the draft should return to the message. On Linux, repeat with a synthetic PDF and either optional PDF binding unavailable. Test both cancellation and saving a copy. On Windows, repeat setup on a fixture without WebView2 and verify that the launcher opens the Microsoft download page.
