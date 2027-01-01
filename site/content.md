<!--
This file supplies the public website. Edit the text and commit to main to publish.
Keep the section markers below. See site/README.md for adding tools and questions.
The build fills in {{desktop}} with the current desktop version.
-->

<!-- title -->
Buddha Mail · A calmer inbox for iCloud Mail

<!-- description -->
An independent iCloud Mail app with an optional ADHD-friendly Zen Mode. Available for Mac, Windows, Linux and iPhone, with an iPad source preview.

<!-- label -->
Made for iCloud Mail

<!-- hero -->
# A calmer *inbox.*

Email at your own pace. Turn on Zen Mode to focus on one message at a time.

<!-- primary -->
Get Buddha Mail

<!-- secondary -->
Try the demo

<!-- preview-hint -->
Choose **Clear inbox** to see the Inbox Zero artwork.

<!-- zen -->
## One email at a time.

Classic is the default. Switch on Zen Mode when you want fewer distractions, a short list of priorities or a place to save your next step.

Use the leaf next to Search on desktop, tap the lotus on iPhone or open **Settings → Mail experience**. You can choose which Zen tools to keep on. Try making one decision at a time in the sample session.

<!-- examples -->
### Maya Patel

A table for Thursday

Can you confirm whether 7 pm works? I’ll book the table this afternoon.

### Jamie Wright

The print proofs are ready

Could you check the cover before we send it to the printer on Friday?

### The garden team

Saturday morning

We’re meeting at the allotment at ten. Bring a mug for tea.

<!-- features -->
## Find your focus.

Pick the Zen tools that suit the way you work.

### Getting started

#### Today’s three priorities

Open **My day** for up to three suggestions. Mark a message **Today** to put it ahead of the suggestions.

#### One email at a time

Hide the surrounding inbox while you read. Reply, save a task or choose **Skip** to leave the message as it is.

#### Five-minute clear

Start a short session with a visible timer. When the five minutes are up, take a break or start another round.

### Staying focused

#### Quiet delivery

Group new arrivals into 15, 30 or 60-minute batches while the app is open. A manual refresh brings the next batch forward.

#### Let VIPs through

Add the people you want to hear from straight away. VIPs and pinned mail appear at the next inbox check.

#### Hide the counts

Turn off inbox counts and work through the batch in front of you. A small watercolour marks your progress as you go.

### Following up

#### Don’t let me forget

Choose **To do** to keep a reminder after you read a message. Write a next step like “Check the train time” and find it in **My day**.

#### Waiting for replies

When you send, choose whether to track a reply. After 1, 2, 3, 5 or 7 days, **My day** reminds you if it hasn’t found an answer. You decide whether to send a follow-up.

#### A smarter snooze

Snoozed the same email twice? **Try a smaller step** helps you break it down. On supported Apple devices, on-device AI can suggest a next step for you to review.

### Picking up later

#### Back at my desk

Swipe left on an Inbox message on iPhone and choose **At desk**. Refresh the inbox on your computer, then find the message under **My day → Back at my desk**.

#### Unfinished drafts

Interrupted halfway through a reply? Open **My day** on the same device and select the draft to carry on where you stopped.

#### Keep your preferences

Your Zen Mode switches and timing sync through iCloud Mail. Switch back to **Classic** whenever you like. Your saved work stays on the device.

<!-- everyday -->
## The everyday essentials.

### Choose who gets in

Allow, decline or review a sender’s domain again. Your decision syncs across updated devices signed in to the same iCloud Mail account. Open the sender review list to revisit held or declined mail.

### Keep files close

Open PDFs and images right in the message. Pin a copy for quick access, or browse iCloud Drive from your iPhone. Buddha Mail checks for a missing attachment when your email mentions one.

### Swipes that suit you

Set the swipe actions you want in Settings. When Archive is assigned to the right swipe, a full right swipe on an iPhone Inbox message archives it with four seconds to undo. On desktop, use a two-finger swipe or drag the message.

<!-- downloads -->
## Get Buddha Mail

Choose your device for setup instructions and the latest packaged release. The refreshed interface is available in the current source, which includes the iPad preview.

<!-- mac -->
### Install on Mac

The packaged release is for Apple silicon and Intel Macs running macOS 13 or later. The mail runtime is included.

1. Quit the previous version. Check `Buddha-Mail-{{desktop}}.dmg` against the supplied checksum and open it in Finder.
2. Drag Buddha Mail to Applications. Eject the disk image and open the installed app.
3. This build is locally signed without Apple notarisation. If blocked, review [Apple’s guidance](https://support.apple.com/en-us/102445) and verify the source before approving it. Keep your existing Keychain entries.

<!-- windows -->
### Install on Windows

The packaged release is for Windows 10 or 11 x64 with .NET Framework 4.8 and the [Edge WebView2 Evergreen Runtime](https://developer.microsoft.com/en-us/microsoft-edge/webview2/).

1. Quit the previous version. This installer is unsigned. In PowerShell, compare the result with the supplied checksum before running it.

   ```powershell
   Get-FileHash .\Buddha-Mail-{{desktop}}-windows-x64.exe -Algorithm SHA256
   ```

2. Run the verified installer for your Windows account and confirm installation.
3. Open Buddha Mail from Start. If WebView2 is missing, install the Evergreen Runtime from Microsoft.

<!-- linux -->
### Install on Linux

The packaged release is for Ubuntu 24.04 or Debian 12 with a graphical desktop and an unlocked keyring.

1. Install the desktop dependencies in Terminal.

   ```sh
   sudo apt-get update && sudo apt-get install -y python3 python3-gi gir1.2-gtk-3.0 gir1.2-webkit2-4.1 gir1.2-poppler-0.18 python3-gi-cairo python3-cryptography libsecret-tools gnome-keyring
   ```

2. Quit Buddha Mail and paste this entire block into Terminal as your regular user. It downloads and verifies a fresh copy automatically. If verification fails, installation stops.

   ```sh
   (
     set -e
     work=$(mktemp -d)
     cd "$work"
     file=Buddha-Mail-1.5.9-linux.tar.gz
     python3 -c 'import sys, urllib.request; urllib.request.urlretrieve("https://github.com/adrianchatto/lumen-mail/releases/download/v1.5.9/" + sys.argv[1], sys.argv[1])' "$file"
     printf '%s  %s\n' ea885868f01b68c7538467399a2fc7ca1ae9ac9ad5e9cc544cd17b8a1ee50043 "$file" | sha256sum -c -
     tar -xzf "$file"
     sh Buddha-Mail-1.5.9/install.sh
   )
   ```

3. Open Buddha Mail from Applications. If you just installed a desktop keyring, you may need to sign out and back in.

<!-- iphone -->
### Build for iPhone

The iPhone release ZIP contains the earlier Xcode project. Use **Get the current source ZIP** for the refreshed universal iPhone and iPad project under `iOS/`. Both options need an Apple Account, an iPhone running iOS 17 or later and a Mac with compatible Xcode.

1. On your Mac, unzip your download and open **BuddhaMail.xcodeproj** in Xcode. If you chose the iPhone release ZIP, check it against the release checksums before unpacking.
2. Pick the BuddhaMail target. Under **Signing & Capabilities**, select your Apple development team. Keep the same bundle ID and team when updating.
3. Connect your iPhone, select it as the destination and press **⌘R**. The included Start Here guide covers device setup and signing.

<!-- ipad -->
### Preview the iPad build from source

The iPad version is available as a source preview. It includes the universal iOS project and an iPad layout designed for a landscape view, full-screen reading, Zen focus, inline replies and keyboard shortcuts. iPadOS 17 or later is required. Building and running it needs a Mac with a compatible Xcode version and an Apple Account for signing.

1. On your Mac, choose **Download the source ZIP** and unzip it. The archive also includes the current iPhone and desktop source.
2. Open `iOS/BuddhaMail.xcodeproj` in Xcode. Select the BuddhaMail target and your Apple development team under **Signing & Capabilities**.
3. Choose your iPad as the run destination and press **⌘R**. Xcode builds and installs the preview on your device.

<!-- faq -->
## Good to know

### Is there a released iPad app?

The iPad version is available as a source preview. You’ll need iPadOS 17 or later, a Mac with compatible Xcode and an Apple Account to sign the build. Choose iPad in Downloads for the universal iPhone and iPad source and setup steps.

### How do I turn on the ADHD-friendly tools?

Classic is the default. Use the leaf next to Search on desktop, tap the lotus on iPhone or choose **Settings → Mail experience → Zen Mode**. Open **Customise Zen Mode** to choose individual tools. You can return to Classic at any time.

### How does Buddha Mail know someone replied?

Buddha Mail checks the thread information in the messages it has downloaded to your inbox. A reply in another folder or a new conversation can be missed. Mark a reminder **Done** to clear it yourself. Reminders appear inside the app and never send an email for you.

### Does Find next step send my email to an AI service?

No. On compatible Macs and iPhones, **Find next step** can use Apple’s on-device model when it’s available. Otherwise, Buddha Mail can pick out a line from the message for you to edit. You can always write your own step. Check the suggestion before saving it.

### What syncs between my phone and computer?

Messages, sender decisions, snoozes, desktop hand-offs and Zen preferences sync between updated apps using the same iCloud Mail account. Existing explicit sender decisions sync from the device where you made them on its first successful sync. Changes made offline sync when you reconnect. Two folders called **Buddha Mail Decisions** and **Buddha Mail Settings** can appear in other mail apps. Leave them in place for syncing.

New message pins use iCloud Mail flags. Drafts, VIP addresses, saved next steps and follow-up reminders stay on the device where you create them. Your credentials are protected by Apple Keychain, Windows DPAPI or the Linux desktop keyring.

### How do I connect my iCloud account?

Turn on two-factor authentication for your [Apple Account](https://account.apple.com/). Go to Sign-In and Security, then App-Specific Passwords. Make one for each device. Enter your primary iCloud Mail address and that password in Buddha Mail. Keep your regular Apple password private.

### When do remote images load?

In the current source, remote images can load automatically while you read online after you explicitly choose **Allow** for the sender’s domain. On iPhone and iPad, automatic loading applies in the Inbox. On desktop, it applies in all folders. You can choose to load images manually. An image request can reveal to the sender that you opened the message.

### Where are my iCloud Drive files on iPhone?

Open **Files → Browse iCloud Drive & Files**. In Apple’s picker, tap Browse and choose iCloud Drive under Locations. Pin a copy to open it again or attach it to a new message. If the original changes, pin the updated file again.

### Will I get a reminder if I forget an attachment?

Yes. If your subject or message mentions an attachment and you haven’t added a file, you can go back and attach it or send anyway. Other messages send as soon as you choose Send.

### Where did a message from a new sender go?

Tap **Sender review** in your iPhone inbox to see how many messages are waiting and open them, even at Inbox Zero. Tap **Allow** or **Decline** in a held email to decide for its domain. You can reopen declined mail and choose **Review again**.

The inbox updates automatically while the app is open and online. If you already allowed the domain on another device, open that updated app online so it can sync. The email keeps its read status and your filters stay active. Choose **Show all** if **Unread only** is hiding it.

### Can I search for archived mail?

Yes. If your search has no visible matches in downloaded mail, Buddha Mail automatically checks iCloud Archive while you’re online. To include older archived messages when there are already matches, choose **Search iCloud Archive**. Open an Archive result to read it in place.

### What happens when I reach Inbox Zero?

Once Buddha Mail confirms that your inbox is clear, one of two illustrations appears. The next time you clear it, the scene changes. Filtering or hiding a list of messages won’t trigger it.

### Can I switch from Lumen Mail?

Yes. Quit the previous app before you start Buddha Mail. On the same device, the new version keeps the previous profile and credential identifiers. Keep your existing app data and Keychain entries. For iPhone, sign with the same team and bundle identifier when updating.

### Can I use Apple Notes and Reminders?

On Mac, use Notes and Tasks to work with Apple Notes and Reminders. Windows and Linux open them on iCloud.com. On iPhone, a message’s More menu lets you create a reminder or share the message to Notes.

### How do I check a download?

Save the checksums beside your download. In that folder, run `shasum -a 256 FILENAME` on Mac, `sha256sum FILENAME` on Linux or `Get-FileHash FILENAME -Algorithm SHA256` in PowerShell. Substitute the downloaded filename and compare the entire result with its entry in SHA256SUMS.txt. Stop if they differ.

### Can I install from Terminal?

On Mac or Linux, save the [terminal installer](downloads/install.sh), the desktop package and the checksums in Downloads. Verify both files first. Quit the app and install the Linux dependencies if applicable. Run the command for your system as your usual user.

**Mac**

```sh
cd "$HOME/Downloads" && bash install.sh Buddha-Mail-{{desktop}}.dmg
```

This installs in your home Applications folder. If you use the system-wide Applications folder, follow the Finder instructions above.

**Linux**

```sh
cd "$HOME/Downloads" && bash install.sh Buddha-Mail-{{desktop}}-linux.tar.gz
```

### Can I build from source?

Choose **Get the current source ZIP** in Downloads. The archive includes the desktop projects and the universal Xcode project under `iOS/`. Use Python 3.11 or later for desktop builds. Windows also needs a recent .NET SDK and an internet connection.

**Linux only**

```sh
python3 desktop/build.py --linux-only
```

**Windows and Linux**

```sh
python3 desktop/test_backend.py && python3 desktop/build.py
```

**Mac with Apple Command Line Tools**

```sh
cd macOS && ./build.sh --test && ./distribution/package.sh
```

<!-- footer -->
Independent iCloud Mail client
