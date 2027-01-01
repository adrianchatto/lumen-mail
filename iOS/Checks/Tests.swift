import Foundation
struct BrokenTest:Error {let label:String}
func check(_ ok:Bool,_ name:String)throws{
    if !ok {throw BrokenTest(label:name)}
    print("PASS",name)
}
final class ScriptedWire:MailWire {
    var answers:[String]
    var data:Data
    var writes=[String]()
    var tls=false
    init(_ lines:[String],data:Data=Data()){answers=lines;self.data=data}
    func secure()throws{tls=true}
    func line()async throws->String{
        guard !answers.isEmpty else{throw BrokenTest(label:"Unexpected input")}
        return answers.removeFirst()
    }
    func take(_ count:Int)async throws -> Data{
        guard data.count==count else{throw BrokenTest(label:"Literal length")}
        return data
    }
    func write(_ d:Data)async throws{
        let s=String(decoding:d,as:UTF8.self)
        if !tls && !s.hasPrefix("EHLO ") && !s.hasPrefix("STARTTLS"){throw BrokenTest(label:"Unsafe clear text")}
        writes.append(s)
    }
    func close(){}
}
@main struct Tests {
    @MainActor static func run()async throws{
        let auth=Login(user:"alex@icloud.com",password:"aaaa-bbbb-cccc-dddd")
        let sample=Data("From: =?UTF-8?Q?Zo=C3=AB_Jones?= <zoe@example.com>\r\nSubject: =?UTF-8?B?SGVsbG8=?=\r\nMessage-ID: <abc@example.com>\r\nTo: alex@icloud.com, bob@example.com\r\nCc: Hana <hana@example.com>\r\nDate: Sat, 19 Dec 2026 15:10:20 +0000\r\nContent-Type: multipart/alternative; boundary=\"xyz\"\r\n\r\n--xyz\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\nHi =F0=9F=8C=8D\r\n--xyz\r\nContent-Type: text/html\r\n\r\n<b>HTML</b>\r\n--xyz--\r\n".utf8)
        let wire=ScriptedWire(["* OK IMAP","A1 OK","* CAPABILITY IMAP4REV1 MOVE UIDPLUS","A2 OK","* LIST (\\Archive) \"/\" \"My Archive\"","A3 OK","* OK [UIDVALIDITY 42] identifier","A4 OK","* SEARCH 87","A5 OK","* 1 FETCH (UID 87 FLAGS (\\Flagged) RFC822.SIZE \(sample.count) BODY[]<0> {\(sample.count)}",")","A6 OK","* OK [UIDVALIDITY 42] identifier","A7 OK","A8 OK"],data:sample)
        let imap=IMAP(wire)
        try await imap.authenticate(auth)
        let page=try await imap.page(.inbox)
        guard let m=page.rows.first else{throw BrokenTest(label:"Empty inbox")}
        try check(m.sender=="Zoë Jones" && m.subject=="Hello" && m.body=="Hi 🌍","MIME header, alternate body and quoted-printable decoding")
        try check(m.date != .distantPast && m.uid==87 && m.flagged && !m.read && !m.partial && wire.writes.last!.contains("BODY.PEEK"),"Non-mutating preview, UID, date and flags")
        try await imap.apply(m,target:.archive)
        try check(wire.writes.last!.contains("UID MOVE 87 \"My Archive\""),"Move to discovered Archive folder")
        let safe=ScriptedWire(["* OK [UIDVALIDITY 44] changed","A1 OK"])
        try safe.secure();var refused=false
        do {try await IMAP(safe).apply(m,target:.trash)} catch{refused=true}
        try check(refused && safe.writes.count==1,"Reject changes to a mailbox with stale IDs")
        let fallback=ScriptedWire(["* OK [UIDVALIDITY 42] identifier","A1 OK","A2 OK","A3 OK","A4 OK"])
        try fallback.secure();let legacy=IMAP(fallback);legacy.capabilities=["UIDPLUS"]
        try await legacy.apply(m,target:.trash)
        try check(fallback.writes[1].contains("UID COPY 87 \"Deleted Messages\"") && fallback.writes[3].contains("UID EXPUNGE 87"),"Trash fallback stays scoped to one UID")
        let html=MIME.htmlText("<html><head>ignore</head><script>bad()</script><img src=\"https://example.org/tracker\"><p>Hello &amp; &#x1f600;</p></html>")
        try check(html=="Hello & 😀","Read HTML as plain text without remote images")
        var draft=m.respond(.all,as:auth.user)
        try check(draft.to=="zoe@example.com" && draft.cc=="bob@example.com, hana@example.com","Reply all excludes self")
        draft.bcc="private@example.org";draft.subject="Hello 👋"
        draft.body="Hi!\n.A line starting with a dot."
        draft.files=[Enclosure(name:"notes.txt",bytes:Data("notes".utf8))]
        let outgoing=try Outgoing(draft,from:auth.user)
        let message=String(decoding:outgoing.data,as:UTF8.self)
        try check(!message.contains(draft.bcc) && outgoing.recipients.contains(draft.bcc) && message.contains("In-Reply-To: <abc@example.com>"),"Bcc stays out of the message, reply headers retained")
        let parsed=MIME.parse(outgoing.data,folder:.sent,uid:1,validity:42,flags:"",partial:false)
        try check(parsed.subject==draft.subject && parsed.files.first?.bytes==draft.files.first?.bytes && parsed.body.contains(draft.body),"Compose and read back UTF-8 text and an attachment")
        let fake=ScriptedWire(["220 Hello","250-hello","250 STARTTLS","220 ready","250-hello","250 AUTH PLAIN LOGIN","235 signed in","250 from","250 to","250 cc","250 cc","250 bcc","354 ready","250 accepted"])
        try await SMTP(fake).submit(outgoing,login:auth)
        try check(fake.answers.isEmpty && fake.writes.last==".\r\n","Simulated SMTP delivery with STARTTLS")
        let insecure=ScriptedWire(["220 hello","250 AUTH PLAIN"])
        refused=false
        do{try await SMTP(insecure).submit(outgoing,login:auth)}catch{refused=true}
        try check(refused && insecure.writes.count==1,"No credentials sent if STARTTLS unavailable")
        draft.to="zoe@example.com\r\nBcc: injected@example.com";refused=false
        do{_=try Outgoing(draft,from:auth.user)}catch{refused=true}
        try check(refused,"Reject recipient header injection")
        let store=InboxStore(moveDelay: 0.25)
        store.preview()
        let first=store.visible[0]
        try check(store.visible.count==5 && store.prefs.left == .trash && store.prefs.right == .archive,"Preview inbox and swipe defaults")
        await store.apply(.pin,to:first);try check(store.pinned(first),"Pin")
        await store.apply(.later,to:first);try check(store.visible.count==4,"Snooze")
        await store.apply(.later,to:first)
        await store.apply(.archive, to: first)
        try check(!store.visible.contains { $0.id == first.id } && store.archiveUndos.count == 1, "Archive immediately hides the row and offers Undo")
        if let id = store.archiveUndos.first?.id { store.undoArchive(id) }
        try check(store.archiveUndos.isEmpty && store.visible.contains { $0.id == first.id }, "Undo leaves source untouched")
        store.path = [first.id]
        await store.apply(.archive, to: first)
        try check(store.path.isEmpty && store.message(first.id) == nil && store.mail.contains { $0.id == first.id },
                  "Queueing Archive closes the reader while the source remains available for Undo")
        try await waitForState("the message to reach Archive") {
            store.mail.contains { $0.folder == .archive && $0.subject == first.subject }
        }
        await store.choose(.archive)
        try check(!first.read && !store.mail.contains { $0.id == first.id }
                  && store.visible.count == 1 && store.visible.first?.subject == first.subject && store.visible.first?.read == true,
                  "Preview archive marks read by default")
        await store.apply(.trash, to: store.visible[0])
        try await waitForState("the archived message to reach Trash") {
            store.mail.contains { $0.folder == .trash && $0.subject == first.subject }
        }
        await store.choose(.trash)
        try check(store.visible.count == 1 && store.visible.first?.subject == first.subject, "Preview delete")
        await store.choose(.inbox)
        store.prefs.archiveMarksRead = false
        let batch = Array(store.visible.filter { !$0.read }.prefix(2))
        try check(batch.count == 2, "The bulk archive fixture has two unread messages")
        await store.apply(.archive, to: batch)
        let expectedSubjects = Set(batch.map(\.subject))
        try await waitForState("both unread messages to reach Archive") {
            expectedSubjects.isSubset(of: Set(store.mail.filter { $0.folder == .archive }.map(\.subject)))
        }
        await store.choose(.archive)
        try check(store.visible.count == batch.count && Set(store.visible.map(\.subject)) == expectedSubjects
                  && store.visible.allSatisfy { !$0.read }, "Bulk archive respects read opt-out")
        let legacyJSON = Data(#"{"left":"Off","right":"Archive","smart":false,"pins":{"Inbox-1-1":true}}"#.utf8)
        let migrated = try JSONDecoder().decode(Preferences.self, from: legacyJSON)
        try check(migrated.left == .off && !migrated.smart && migrated.pins["Inbox-1-1"] == true
                  && migrated.archiveMarksRead && migrated.appearance == .system, "Old preferences keep values and gain defaults")
        var a = first
        var b = first
        a.serverFolder = "A"
        a.sourceServerPath = "A"
        b.serverFolder = "B"
        try check(Set([first.id, a.id, b.id]).count == 3, "Custom folder identities are distinct")
        await store.apply(.later, to: a)
        try check(!store.snoozed(a), "Snooze is restricted to Inbox")
        a.body = "local keyword match"
        b.body = "server-only attachment hit"
        let combined = InboxStore.mergeSearch(local: [a], remote: [b], term: "keyword")
        try check(Set(combined.map(\.id)) == [a.id, b.id], "Keep local matches beside successful partial server results")
        try await verifyArchiveSearch(first)
        try check(ReviewAddress.domain(of: "A@BÜCHER.de.") == "xn--bcher-kva.de"
                  && ReviewAddress.domain(of: "a@example.com:443") == nil, "Exact domain normalization")
        var review = DomainReview()
        review.ingest([], box: "Inbox", validity: 10)
        var newcomer = first
        newcomer.address = "person@new.test"
        review.ingest([newcomer], box: "Inbox", validity: 10)
        try check(review.status(sender: newcomer.address) == "pending", "Previously clear inbox reviews new domains")
        review.decide("new.test", "declined")
        review.ingest([newcomer], box: "Inbox", older: true, validity: 10)
        try check(review.status(sender: newcomer.address) == "declined"
                  && review.status(sender: "person@sub.new.test") == "pending"
                  && review.status(sender: newcomer.address, ownAddresses: [newcomer.address]) == "allowed",
                  "Declined survives history, exact subdomain and own-address rules")
        review.decide("new.test", "pending")
        try check(review.status(sender: newcomer.address) == "pending", "Review again is explicit")
        let saved=Draft(to:"zoe@example.org",subject:"Plan",body:"Hello")
        store.keep(saved)
        let data=try JSONEncoder().encode(store.prefs)
        let restored=try JSONDecoder().decode(Preferences.self,from:data)
        try check(restored.drafts.first?.body=="Hello","Draft state round trip")
        try verifyDraftFiles()
        try verifyResponseDrafts()
        try verifyImagePolicy()
        refused=false
        do{_=try await store.send(saved)}catch{refused=true}
        store.disconnect()
        try check(refused && store.user.isEmpty && store.mail.isEmpty,"Preview cannot send or retain credentials")
        try await verifyZen()
        try await verifyArchiveEngine()
        try verifyQuietReview()
        try verifyDocumentPreviews()
        try await verifyFiles()
        try verifyAttachmentReminder(first)
        try await verifyDefaultInbox()
        try verifySenderSync()
        try verifySenderScheduling()
        let preview = InboxStore(moveDelay: 0.25)
        preview.preview()
        await preview.apply(.archive, to: preview.visible)
        try check(!preview.showInboxZero, "Inbox Zero waits for the Undo window to close")
        try await waitForState("Inbox Zero after the archive completes") { preview.showInboxZero }
        try check(preview.showInboxZero && preview.zeroScene == .stillness, "A cleared sample inbox shows the lotus pond")
        preview.unread = true
        try check(!preview.showInboxZero, "Unread only hides Inbox Zero")
        preview.unread = false
        preview.switchPreviewScene()
        try check(preview.zeroScene == .tea, "The sample preview can show the tea illustration")
        await preview.choose(.archive)
        try check(!preview.showInboxZero, "Inbox Zero stays out of other folders")
        guard let returning = preview.visible.first else { throw BrokenTest(label: "Missing archived message to return") }
        preview.move([returning], to: .inbox)
        try await waitForState("the archived message to return to Inbox") {
            preview.mail.contains { $0.isInbox && $0.subject == returning.subject }
        }
        await preview.choose(.inbox)
        try check(preview.zeroScene == nil && !preview.showInboxZero, "Returning a message clears the artwork")
        await preview.apply(.archive, to: preview.visible)
        try await waitForState("Inbox Zero after the returning message is archived") { preview.showInboxZero }
        try check(preview.showInboxZero && preview.zeroScene == .stillness, "A new clear alternates the scene")
        preview.disconnect()
    }

    private static func verifyDraftFiles() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let account = "fixture@icloud.com"
        let secondAccount = "other-fixture@icloud.com"
        let files = try PhoneStorage.drafts(for: account, base: base)
        var first = Draft(to: "one@example.test", cc: "two@example.test", bcc: "three@example.test", subject: "Original subject",
                          body: "Original content", original: "> Quoted", inReplyTo: "original@example.test", trackReply: true,
                          from: account, sourceMessageID: "Inbox-1-2", responseMode: .all, includeOriginal: false)
        let enclosure = Enclosure(name: "notes.txt", bytes: Data("Previous contents".utf8), mediaType: "text/plain", charset: "utf-8")
        first.files = [enclosure]
        let second = Draft(subject: "Independent draft")
        var old = Preferences()
        old.drafts = [first, second]
        let legacy = try JSONEncoder().encode(old)
        let oldURL = try PhoneStorage.url(for: account, base: base)
        try legacy.write(to: oldURL)

        let staging = DraftFiles(root: files.root.appendingPathExtension("migration"))
        try staging.save(second)
        let imported = try PhoneStorage.preferences(account, base: base)
        let restored = imported.values.drafts.first { $0.id == first.id }
        try check(!imported.unreadableDrafts && imported.values.drafts.count == 2 && restored?.files.first?.bytes == enclosure.bytes
                  && restored?.files.first?.charset == "utf-8" && restored?.files.first?.id == enclosure.id,
                  "Recover an interrupted legacy migration without losing attachment bytes or identity")
        let cleaned = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: oldURL))
        try check(cleaned.drafts.isEmpty, "Committed migration removes embedded copies from the preferences file")
        try check(restored?.to == first.to && restored?.cc == first.cc && restored?.bcc == first.bcc && restored?.subject == first.subject
                  && restored?.body == first.body && restored?.from == first.from && restored?.trackReply == true
                  && restored?.includeOriginal == false && restored?.original == first.original && restored?.inReplyTo == first.inReplyTo
                  && restored?.sourceMessageID == first.sourceMessageID && restored?.responseMode == .all,
                  "Restore every editable field and response identity after relaunch")

        let folder = files.root.appendingPathComponent(first.id.uuidString, isDirectory: true)
        let obstructed = Enclosure(name: "broken.bin", bytes: Data([1, 2, 3]))
        let blocked = folder.appendingPathComponent(obstructed.id.uuidString).appendingPathExtension("attachment")
        try fm.createDirectory(at: blocked, withIntermediateDirectories: false)
        var edited = first
        edited.subject = "Changed subject"
        edited.to = "edited@example.test"
        edited.files = [Enclosure(name: "new.txt", bytes: Data([9])), obstructed]
        var failed = false
        do { try files.save(edited) } catch { failed = true }
        let afterFailure = try files.load()
        try check(failed && afterFailure.drafts.first(where: { $0.id == first.id })?.files.first?.bytes == enclosure.bytes,
                  "Failed multi-file save leaves the complete earlier draft recoverable")
        try fm.removeItem(at: blocked)
        try files.save(edited)
        let committed = try PhoneStorage.preferences(account, base: base).values.drafts.first { $0.id == first.id }
        try check(committed?.to == edited.to && committed?.subject == edited.subject && committed?.files.last?.bytes == obstructed.bytes,
                  "Retry commits exact fields and all selected attachments together")

        let secondLibrary = try PhoneStorage.preferences(secondAccount, base: base)
        let otherFiles = try PhoneStorage.drafts(for: secondAccount, base: base)
        try otherFiles.save(first)
        let secondManifest = files.root.appendingPathComponent(second.id.uuidString).appendingPathComponent("draft.plist")
        try Data("unreadable manifest".utf8).write(to: secondManifest)
        let healthy = try PhoneStorage.preferences(account, base: base)
        try check(secondLibrary.values.drafts.isEmpty && healthy.unreadableDrafts && healthy.values.drafts.map(\.id) == [first.id]
                  && fm.fileExists(atPath: secondManifest.path), "A damaged draft leaves readable drafts and the damaged file intact")
        try files.remove(first.id)
        let reloaded = try PhoneStorage.preferences(account, base: base)
        let other = try PhoneStorage.preferences(secondAccount, base: base)
        try check(reloaded.values.drafts.isEmpty && reloaded.unreadableDrafts && other.values.drafts.map(\.id) == [first.id],
                  "Discard removes one draft, leaves other accounts untouched, and never restores the legacy copy")
    }

    @MainActor private static func verifyResponseDrafts() throws {
        let store = InboxStore()
        store.preview()
        var a = store.current[0]
        let b = store.current[1]
        store.prefs.aliases = ["studio@example.test"]
        a.deliveryAddress = "STUDIO@example.test"
        a.cc = "studio@example.test, colleague@example.test"
        guard var draft = store.startResponse(.reply, to: a, inline: true) else { throw BrokenTest(label: "Start inline reply") }
        try check(draft.from == "studio@example.test" && draft.trackReply == nil, "Reply preserves receiving alias and starts without follow-up")
        draft.body = "My reply"
        store.keep(draft)
        draft.to = "changed@example.test"
        store.keep(draft)
        draft.subject = "Changed subject"
        store.keep(draft)
        let other = store.startResponse(.reply, to: b, inline: true)
        let reopened = store.startResponse(.reply, to: a, inline: true)
        try check(reopened?.id == draft.id && reopened?.body == draft.body && reopened?.to == draft.to && reopened?.subject == draft.subject
                  && other?.id != draft.id && store.prefs.drafts.count == 2,
                  "Switch messages after editing body, recipient and subject without duplicating replies")
        store.closeInlineReply(draft, messageID: a.id)
        try check(!store.openInlineReplies.contains(a.id) && store.responseDraft(for: a)?.id == draft.id, "Close preserves a resumable reply")
        guard var replyAll = store.startResponse(.all, to: a) else { throw BrokenTest(label: "Expand Reply All from inline") }
        try check(replyAll.id == draft.id && replyAll.to == draft.to && replyAll.subject == draft.subject
                  && MIME.addresses(replyAll.cc).contains("colleague@example.test") && !replyAll.cc.contains("studio@example.test"),
                  "Reply All retains the same draft and adds recipients without the user’s alias")
        replyAll.files = [Enclosure(name: "sample.txt", bytes: Data([1, 2]))]
        store.closeComposer(replyAll)
        store.showComposer(for: draft)
        try check(store.composer?.id == draft.id && store.composer?.files.first?.bytes == Data([1, 2]), "Reopen an expanded draft with its attachment")
        store.closeComposer(replyAll)
        let forwarded = store.startResponse(.forward, to: a)
        try check(forwarded?.id != draft.id && forwarded?.files.first?.bytes == a.files.first?.bytes
                  && forwarded?.inReplyTo.isEmpty == true, "Forward preserves original files and uses a distinct draft")
        store.discard(replyAll)
        try check(store.responseDraft(for: a) == nil && store.responseDraft(for: b)?.id == other?.id && store.composer?.id == forwarded?.id,
                  "Discard removes only the confirmed inline draft")
        if let forwarded { store.discard(forwarded) }
        a.mid = "legacy-reply@example.test"
        var legacy = a.respond(.reply, as: store.user)
        legacy.sourceMessageID = nil
        legacy.responseMode = nil
        legacy.original = "On 17/12/2026 3:30 PM, \(a.address) wrote:\n"
            + legacy.original.split(separator: "\n", maxSplits: 1)[1]
        legacy.body = "Saved before upgrading"
        store.keep(legacy)
        var differentSender = legacy
        differentSender.id = UUID()
        differentSender.original = legacy.original.replacingOccurrences(of: a.address, with: "other@example.test")
        store.keep(differentSender)
        let recoveredLegacy = store.startResponse(.reply, to: a, inline: true)
        try check(recoveredLegacy?.id == legacy.id && recoveredLegacy?.body == legacy.body
                  && recoveredLegacy?.sourceMessageID == a.id && store.prefs.drafts.count == 3,
                  "Recover the original legacy reply across date formatting changes without adopting a different sender’s draft")
        a.partial = true
        try check(store.startResponse(.reply, to: a) == nil && store.startResponse(.forward, to: a) == nil,
                  "Partial content cannot produce a reply or forward")
        store.disconnect()
        store.preview()
        try check(store.prefs.drafts.isEmpty && store.openInlineReplies.isEmpty, "Preview drafts clear between sessions")
    }

    @MainActor private static func verifyImagePolicy() throws {
        let phone = InboxStore()
        phone.preview()
        let sample = phone.current[0]
        let domain = "example.com"
        try check(phone.reviewStatus(sample) == .allowed && phone.remoteImagePolicy(for: sample) == .manual,
                  "A history-only Inbox sender stays in Inbox without automatic remote images")
        phone.decide(domain, .allowed)
        try check(phone.remoteImagePolicy(for: sample).allows(nil) && !phone.remoteImagePolicy(for: sample).allows(false),
                  "An explicit Inbox approval permits online images and honors per-message Hide")
        phone.setRemoteImagesHidden(true, for: sample.id)
        let another = phone.current[1]
        try check(phone.hiddenRemoteImages.contains(sample.id) && !phone.hiddenRemoteImages.contains(another.id),
                  "Recreating an iPad reader can recover Hide for the same message without affecting another message")
        phone.setRemoteImagesHidden(false, for: sample.id)
        try check(!phone.hiddenRemoteImages.contains(sample.id), "Choosing Load again clears the saved Hide for that message")
        var archived = sample
        archived.folder = .archive
        var custom = sample
        custom.serverFolder = "Studio Projects"
        var subdomain = sample
        subdomain.address = "person@studio.example.com"
        try check(phone.remoteImagePolicy(for: archived) == .manual && phone.remoteImagePolicy(for: custom) == .manual
                  && phone.remoteImagePolicy(for: subdomain) == .manual && phone.remoteImagePolicy(for: archived).allows(true),
                  "Archive, custom folders, and unapproved subdomains require a manual image decision")
        phone.recordFailure(.inbox)
        try check(phone.remoteImagePolicy(for: sample) == .unavailable && !phone.remoteImagePolicy(for: sample).allows(true),
                  "Offline prevents automatic and manual remote image loads")
        phone.accept(Page(rows: phone.current, before: nil, validity: sample.validity), box: .inbox, older: false, name: nil)
        phone.undoSenderDecision()
        let undoRecord = phone.prefs.domainReview.sharedDecisions?[domain]
        try check(phone.reviewStatus(sample) == .allowed && phone.remoteImagePolicy(for: sample) == .manual && undoRecord?.decision == "pending",
                  "Undo restores familiar routing without granting image consent or syncing an approval")
        let other = InboxStore()
        other.preview()
        other.decide(domain, .allowed)
        guard let current = other.prefs.domainReview.sharedDecisions?[domain] else { throw BrokenTest(label: "Explicit decision") }
        let external = SenderDecision(domain: domain, decision: "pending", ms: current.ms + 1, id: String(repeating: "f", count: 32))
        other.mergeSenderDecisions([external])
        try check(other.reviewStatus(sample) == .pending && !other.remoteImagePolicy(for: sample).allows(nil), "A synced Review again revokes automatic images")
        phone.decide(domain, .declined)
        try check(!phone.remoteImagePolicy(for: sample).allows(true), "Declined Inbox domains reject even a stale local override")
        let customized = try JSONDecoder().decode(Preferences.self, from: Data(#"{"left":"Pin / unpin","right":"Delete"}"#.utf8))
        try check(Preferences().right == .archive && customized.right == .trash && customized.left == .pin,
                  "Fresh swipes default to Archive and preserve a legacy custom layout")
    }

    @MainActor private static func verifyArchiveSearch(_ sample: Message) async throws {
        var archived = sample
        archived.folder = .archive
        archived.sourceServerPath = "My Archive"
        archived.uid = 90
        archived.partial = true
        archived.read = true
        var sent = sample
        sent.folder = .sent
        sent.uid = 72
        var calls = [String]()
        var unavailable = false
        var partial = false
        var delayedTerm: String?
        var pending: CheckedContinuation<Void, Never>?
        let store = InboxStore(searchDelay: .zero) { term, scope in
            calls.append("\(scope.title): \(term)")
            if delayedTerm == term { await withCheckedContinuation { pending = $0 } }
            if unavailable { throw InboxSyncError.connection }
            var result = scope == .archive ? archived : sent
            result.subject = term
            return ([result], partial)
        }
        store.preview()
        let localTerm = sample.subject
        store.query = localTerm
        try check(store.visible.first?.id == sample.id && !store.searching && calls.isEmpty,
                  "A downloaded search hit prevents automatic server search")
        await store.searchServer(.archive)
        try check(calls == ["iCloud Archive: " + localTerm]
                    && Set(store.visible.map(\.id)) == [sample.id, archived.id],
                  "An explicit Archive search adds Archive results beside local matches")
        try check(store.message(archived.id)?.sourceServerPath == "My Archive" && store.isArchiveSearchResult(archived),
                  "An Archive search result can open by its own mailbox identity")
        await store.searchServer(.allFolders)
        try check(calls.last == "all iCloud folders: " + localTerm && store.visible.contains { $0.id == sent.id },
                  "Search all iCloud folders remains available explicitly")

        store.unread = true
        store.query = "a term superseded before search starts"
        store.query = "archive-only result"
        try check(store.searchingScope == .archive && store.searchResults.isEmpty,
                  "Changing terms clears stale results and starts the Archive fallback")
        try await waitForSearch { !store.searching }
        try check(calls.suffix(1) == ["iCloud Archive: archive-only result"] && calls.count == 3,
                  "Only the latest term reaches Archive")
        try check(store.visible.isEmpty && store.unread && store.searchHidesReadMatches,
                  "The read Archive result respects Unread only")
        store.unread = false
        try check(store.visible.map(\.id) == [archived.id], "Show all reveals the read Archive result")

        partial = true
        await store.searchServer(.allFolders)
        let partialShown: Bool
        if case .partial(.allFolders) = store.searchOutcome { partialShown = true }
        else { partialShown = false }
        try check(partialShown && Set(store.visible.map(\.id)) == [archived.id, sent.id],
                  "A partial search keeps earlier results and can be retried")
        partial = false
        unavailable = true
        store.recordFailure(.connection)
        await store.searchServer(.archive)
        let failureShown: Bool
        if case .unavailable(.archive) = store.searchOutcome { failureShown = true }
        else { failureShown = false }
        try check(failureShown && store.visible.contains { $0.id == archived.id },
                  "An offline search failure preserves available matches")
        unavailable = false
        await store.searchServer(.archive)
        try check(store.visible.map(\.id) == [archived.id] && store.canLoadMessage(archived),
                  "Retry after reconnect returns a readable result even if Inbox refresh is still offline")

        store.query = localTerm
        delayedTerm = localTerm
        let stale = Task { await store.searchServer(.archive) }
        try await waitForSearch { pending != nil }
        await store.choose(.sent)
        pending?.resume()
        pending = nil
        await stale.value
        try check(store.query.isEmpty && store.searchResults.isEmpty && !store.searching,
                  "An old search response cannot reappear after changing mailboxes")

        store.query = localTerm
        let previousTerm = Task { await store.searchServer(.archive) }
        try await waitForSearch { pending != nil }
        store.query = "updated Archive search"
        try await waitForSearch { !store.searching }
        pending?.resume()
        pending = nil
        await previousTerm.value
        try check(store.searchResults.first?.subject == store.query,
                  "A slow response for the previous term cannot replace the latest result")

        store.query = localTerm
        let previousAccount = Task { await store.searchServer(.archive) }
        try await waitForSearch { pending != nil }
        store.disconnect()
        store.preview()
        pending?.resume()
        pending = nil
        await previousAccount.value
        try check(store.searchResults.isEmpty && store.searchOutcome == nil,
                  "Signing out prevents an old search from publishing into the next session")
        store.disconnect()
    }

    @MainActor private static func waitForSearch(_ condition: () -> Bool) async throws {
        try await waitForState("Archive search to reach the expected state", until: condition)
    }

    @MainActor static func waitForState(_ expected: String, until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard condition() else { throw BrokenTest(label: "Timed out waiting for \(expected)") }
    }

    @MainActor static func verifySenderSync() throws {
        let account = "sample@icloud.com"
        let domain = "example.org"
        let id = String(repeating: "4", count: 32)
        let legacy = SenderDecision(domain: domain, decision: "allowed", ms: 1, id: SenderDecision.legacyID)
        let bytes = legacy.wire(account: account)
        let source = String(decoding: bytes, as: UTF8.self)
        try check(source.contains("<c1d2fd01e23c57bbe6ce307b0f0cce50f52e30d78875a46dedefa4401c4af46f@buddhamail.invalid>") &&
                  source.contains("BMD1 af2bdbe1aa9b6ec1e2ade1d694f41fc71a831d0268e9891562113d8a62add1bf example.org allowed 1 "),
                  "iPhone writes the exact desktop sender-decision fixture")
        try check(SenderDecision.parse(bytes, account: "SAMPLE@me.com") == legacy &&
                  SenderDecision.parse(bytes, account: "sample@mac.com") == legacy,
                  "Primary iCloud login and its legacy suffixes agree")
        try check(SenderDecision.parse(bytes, account: "other@icloud.com") == nil &&
                  SenderDecision.parse(bytes, account: "sample@example.org") == nil &&
                  SenderDecision.accountID("sample@example.org") == nil &&
                  legacy.wire(account: "sample@example.org").isEmpty,
                  "Another account and an unsupported login cannot share a sender decision")
        let tampered = source.replacingOccurrences(of: "allowed", with: "declined")
        for text in ["Received: by bad.example\r\n" + source, source + "extra", tampered, source.replacingOccurrences(of: "\r\n", with: "\n")] {
            try check(SenderDecision.parse(Data(text.utf8), account: account) == nil, "Only an exact canonical record can change a choice")
        }
        let now = SenderDecision.now
        let invalid = [
            SenderDecision(domain: domain, decision: "pending", ms: 1, id: SenderDecision.legacyID),
            SenderDecision(domain: domain, decision: "allowed", ms: 1, id: id),
            SenderDecision(domain: domain, decision: "allowed", ms: 10, id: SenderDecision.legacyID),
            SenderDecision(domain: domain, decision: "allowed", ms: now + 86_400_001, id: id),
            SenderDecision(domain: domain, decision: "invalid", ms: 10, id: id),
            SenderDecision(domain: "example.org/evil", decision: "allowed", ms: 10, id: id)
        ]
        try check(invalid.allSatisfy { SenderDecision.parse($0.wire(account: account), account: account, now: now) == nil },
                  "Reject invalid domains, legacy pending, invalid ids, unknown statuses and future records")
        let oldData = Data(#"{"decisions":{"example.org":"allowed","skip.test":"pending"},"known":["history.test"],"seeded":true,"seededInbox":true,"cursorValidity":"1","cursorUID":20}"#.utf8)
        var desktop = try JSONDecoder().decode(DomainReview.self, from: oldData)
        let oldUploads = desktop.merge([])
        try check(oldUploads == [legacy], "Migrate existing approvals without uploading history or automatic pending")
        let phone = InboxStore()
        phone.preview()
        var read = phone.current[0]
        read.address = "person@example.org"
        read.sender = "Taylor"
        read.read = true
        read.uid = 100
        phone.accept(Page(rows: [read], before: nil, validity: read.validity), box: .inbox, older: false, name: nil)
        try check(phone.pendingReviewCount == 1 && phone.showInboxZero && phone.reviewMessages(domain).first?.id == read.id,
                  "Open a held read message from the pending count at Inbox Zero")
        try check(phone.remoteImagePolicy(for: read) == .manual,
                  "Pending sender domains do not load remote images automatically")
        phone.unread = true
        let reply = phone.mergeSenderDecisions(oldUploads)
        try check(reply.isEmpty && phone.pendingReviewCount == 0 && phone.visible.isEmpty &&
                  phone.unread && phone.hiddenReadCount == 1 && !phone.showInboxZero,
                  "A Mac approval preserves Unread only and identifies the exact hidden read count")
        try check(phone.remoteImagePolicy(for: read) == .automatic,
                  "An explicit approval synced from Mac enables automatic Inbox images")
        phone.unread = false
        try check(phone.visible.first?.id == read.id && phone.visible.first?.read == true && !phone.showInboxZero,
                  "The previously approved Mac message appears on iPhone without being marked unread")
        phone.query = "Taylor"
        phone.decide(domain, .declined)
        let offline = try JSONEncoder().encode(phone.prefs)
        let rebooted = try JSONDecoder().decode(Preferences.self, from: offline)
        var returning = rebooted.domainReview
        let changes = returning.merge(oldUploads)
        try check(changes.count == 1 && changes[0].decision == "declined" && phone.query == "Taylor",
                  "An offline iPhone choice survives restart and the search filter stays intact")
        let sentBack = desktop.merge(changes)
        try check(sentBack.isEmpty && desktop.status(sender: read.address) == "declined",
                  "Reconnecting propagates the newer iPhone decline to desktop")
        desktop.decide(domain, "pending")
        let again = desktop.merge(changes)
        phone.query = ""
        phone.mergeSenderDecisions(again)
        try check(phone.pendingReviewCount == 1 && phone.canUndoReview == false && phone.showInboxZero,
                  "Remote Review again restores the count and supersedes an older Undo")
        phone.decide(domain, .allowed)
        let newer = phone.mergeSenderDecisions(again)
        desktop.merge(newer)
        try check(newer.count == 1 && desktop.status(sender: read.address) == "allowed" && phone.visible.count == 1,
                  "Allowing a held email on iPhone returns the message on both devices")
        phone.undo()
        let undone = phone.mergeSenderDecisions(newer)
        try check(undone.count == 1 && undone[0].decision == "pending" && undone[0].ms > newer[0].ms,
                  "Undo is a newer Review again event even during a rapid edit")
        var other = DomainReview(decisions: [domain: "declined"])
        let migrationConflict = other.merge([legacy])
        try check(migrationConflict.first?.decision == "declined", "Conflicting legacy choices resolve to decline")
        let a = SenderDecision(domain: domain, decision: "pending", ms: now, id: String(repeating: "a", count: 32))
        let b = SenderDecision(domain: domain, decision: "allowed", ms: now, id: String(repeating: "b", count: 32))
        other.merge([b, a, a, legacy])
        try check(other.sharedDecisions?[domain] == b && other.merge([a, b]).isEmpty,
                  "Duplicate and out-of-order events converge deterministically without re-uploading")
        phone.disconnect()
        phone.preview()
        try check(phone.pendingReviewCount == 0 && phone.prefs.domainReview.sharedDecisions == nil, "Sample mode clears decision state")
        phone.disconnect()
    }

    @MainActor static func verifyDefaultInbox() async throws {
        let inbox = InboxStore()
        inbox.preview()
        inbox.query = "no matching message"
        try check(inbox.visible.isEmpty && !inbox.showInboxZero, "An empty search cannot trigger Inbox Zero")
        inbox.query = ""
        await inbox.apply(.later, to: inbox.visible)
        try check(inbox.visible.isEmpty && inbox.showInboxZero, "Snoozed mail leaves a clear working inbox")
        await inbox.apply(.later, to: inbox.current)
        try check(!inbox.showInboxZero, "Unsnoozing a message hides the artwork")
        inbox.decide("example.com", .declined)
        try check(inbox.visible.isEmpty && inbox.showInboxZero, "Sender review does not suppress the artwork")
        inbox.undo()
        try check(!inbox.showInboxZero, "Undoing sender review restores the working inbox")
        let first = inbox.visible[0]
        inbox.accept(Page(rows: [], before: nil, validity: 2), box: .inbox, older: false, name: nil)
        try check(inbox.showInboxZero && inbox.zeroScene != nil, "A successful empty inbox page shows the Buddha immediately")
        inbox.query = "test"
        try check(!inbox.showInboxZero, "An active query hides the artwork after a clear")
        inbox.query = ""
        inbox.unread = true
        try check(!inbox.showInboxZero, "Unread only cannot show a false clear")
        inbox.unread = false
        await inbox.choose(.inbox, custom: "Customer")
        try check(!inbox.showInboxZero, "A custom folder never gets Inbox Zero")
        await inbox.choose(.inbox)
        inbox.recordFailure(.fetch)
        try check(inbox.offline && !inbox.showInboxZero, "A failed refresh invalidates Inbox Zero")
        var snoozed = first
        snoozed.snoozeKeyword = SharedSnooze(revision: 1, wakeSeconds: Int64(Date.now.timeIntervalSince1970) + 3600).keyword
        inbox.accept(Page(rows: [snoozed], before: 10, validity: first.validity), box: .inbox, older: false, name: nil)
        try check(!inbox.showInboxZero, "A partial mailbox cannot confirm a clear")
        inbox.accept(Page(rows: [], before: nil, validity: first.validity), box: .inbox, older: true, name: nil)
        try check(inbox.showInboxZero, "The final older page confirms a snoozed-only inbox")
        inbox.accept(Page(rows: [first], before: nil, validity: first.validity), box: .inbox, older: false, name: nil)
        try check(!inbox.showInboxZero, "A newly returned message suppresses the scene")
        inbox.disconnect()
    }

    static func verifyAttachmentReminder(_ message: Message) throws {
        for body in ["I've attached the report.", "Please see the ATTACHMENTS.", "I’m attaching my notes.", "Please find the PDF.", "Invoice enclosed."] {
            try check(Draft(body: body).needsAttachmentReminder, "Reminder for “\(body)”")
        }
        for body in ["Please attach the report.", "Could you attach it?", "Would you mind attaching the file?", "Please send the report as an attachment.", "I haven’t attached anything.", "There’s no attachment.", "Lunch at noon?", "No attachments needed.", "The file is not attached.", "Send without an attachment.", "> See attached PDF", "Thanks!\nOn Wed, Alex wrote:\nPlease see the attached notes.", "Thanks\n-- \nAttachments", "-----Original Message-----\nAttached is a report."] {
            try check(!Draft(body: body).needsAttachmentReminder, "No warning for ordinary, negative or quoted content")
        }
        try check(Draft(body: "Please attach your comments. I’ve attached my draft.").needsAttachmentReminder, "An incoming request does not conceal an outgoing attachment")
        var draft = Draft(subject: "Attachment enclosed")
        try check(draft.needsAttachmentReminder, "An authored subject can request a reminder")
        draft.files = [Enclosure(name: "report.pdf", bytes: Data([1, 2]))]
        try check(!draft.needsAttachmentReminder, "An actual attachment suppresses the warning")
        var received = message
        received.subject = "Report attached"
        received.body = "Please see the attached file."
        var reply = received.respond(.reply, as: "alex@example.com")
        try check(!reply.needsAttachmentReminder, "A reply's inherited subject and original text stay out of the reminder")
        reply.subject = "New report attached"
        try check(reply.needsAttachmentReminder, "Changing a reply subject is detected")
        let retrieved = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(reply))
        try check(retrieved.inheritedSubject == "Re: Report attached", "Draft restoration retains the inherited subject")
    }

    @MainActor static func verifyQuietReview() throws {
        let store = InboxStore()
        store.preview()
        store.updateZen { $0.enabled = true }
        var held = store.mail[0]
        held.uid = 100
        held.read = true
        var pending = held
        pending.uid = 101
        pending.address = "pat@new.test"
        func accept(_ rows: [Message], quiet: Bool) {
            store.accept(Page(rows: rows, before: nil, validity: held.validity), box: .inbox,
                         older: false, name: nil, quiet: quiet)
        }
        accept([], quiet: false)
        accept([held, pending], quiet: true)
        store.unread = true
        try check(store.isHeld(held) && store.hiddenReadCount == 0 && store.visible.isEmpty,
                  "A read message in the quiet batch does not produce a misleading Show all button")
        try check(store.pendingReviewCount == 1 && store.reviewMessages("new.test").first?.id == pending.id && !store.isHeld(pending),
                  "Quiet delivery cannot hide pending reviews or classify them as waiting for the next batch")
        let remote = SenderDecision(domain: "new.test", decision: "allowed", ms: 1, id: SenderDecision.legacyID)
        store.mergeSenderDecisions([remote])
        try check(store.unread && store.hiddenReadCount == 1 && !store.isHeld(pending) && store.isHeld(held),
                  "An existing Mac approval releases only the previously pending mail and preserves Unread only")
        store.unread = false
        try check(store.visible.map(\.id) == [pending.id], "Show all reveals exactly the approved read message")
        var later = pending
        later.uid = 102
        accept([held, pending, later], quiet: true)
        try check(store.isHeld(later) && store.visible.count == 1, "Later arrivals from an allowed sender still respect quiet delivery")
        store.decide("new.test", .pending)
        try check(store.pendingReviewCount == 2 && !store.isHeld(later), "Review again stays accessible during a quiet batch")
        store.decide("new.test", .allowed)
        try check(store.visible.count == 2 && store.isHeld(held), "Local approval leaves unrelated quiet mail waiting")
        accept([held, pending, later], quiet: false)
        try check(store.visible.count == 3 && store.prefs.zen.deferred.isEmpty, "Manual refresh releases the quiet batch and keeps approved read mail visible")
        store.prefs.zen.deferred[held.id] = Date().addingTimeInterval(300)
        store.prefs.snoozes[held.id] = Date().addingTimeInterval(300)
        try check(!store.isHeld(held), "Snoozed mail is not counted as a quiet arrival")
        store.disconnect()
    }

    @MainActor static func verifyZen() async throws {
        let store=InboxStore()
        store.preview()
        let message=store.mail[0]
        try check(!store.prefs.zen.options.enabled,"Classic is the default")
        store.updateZen { $0.enabled=true }
        let config=store.prefs.zen.options
        try check(config.wire.hasSuffix("-111111111111-3-30") && ZenOptions(wire:config.wire)==config,"All Zen features and desktop wire format")
        try check(ZenOptions(wire:config.wire+" other")==nil,"Malformed settings cannot activate a mode")
        let record=IMAP.zenRecord(config)
        let wire=ScriptedWire([#"* LIST () "/" "Buddha Mail Settings""#,"A1 OK","* 1 EXISTS","A2 OK","* 1 FETCH (FLAGS (\\Draft \\Seen) BODY[]<0> {\(record.count)}",")","A3 OK"],data:record)
        wire.tls=true
        let server=IMAP(wire)
        try await server.discoverFolders()
        let remote=try await server.zenPreferences()
        try check(remote==config && server.folders.isEmpty,"Zen settings sync through their own mailbox")
        try check(store.priorities.count==3,"Today shows only three priorities")
        store.keepStep(message,priority:true,note:"Check the meeting time")
        store.mail[0].read=true
        try check(store.todo(message)?.note=="Check the meeting time","Reading does not complete a task")
        await store.handOff(message)
        try check(store.message(message.id)?.desk==true,"Hand off without forwarding or removing mail")
        let command=ScriptedWire(["* OK [UIDVALIDITY 1] current","A1 OK","* 1 FETCH (UID 1 FLAGS (\\Seen))","A2 OK","A3 OK","* 1 FETCH (UID 1 FLAGS (\\Seen $BuddhaDesk))","A4 OK"])
        command.tls=true
        var ready=message;ready.sourceServerPath="INBOX"
        try await IMAP(command).desk(ready,on:true)
        try check(command.writes.contains(where: { $0.contains("+FLAGS.SILENT ($BuddhaDesk)") }),"Verified one-keyword hand-off")
        store.beginZen(timed:true)
        try check(store.zenCurrent?.id==message.id && store.zenSession?.end != nil,"Five-minute session starts with a priority")
        store.advanceZen()
        try check(store.zenCurrent?.id != message.id,"Skip advances the focus session")
        store.endZen("Pause")
        var work=store.prefs.zen
        work.waiting=[ZenEntry(id:"<sent@test>",subject:"Reply due")]
        var answer=message;answer.replyIDs=["<sent@test>"]
        work.reconcile([answer],seen:[],quiet:true,pinned:[])
        try check(work.waiting.isEmpty && work.held(answer,pinned:false),"Thread reply clears follow-up and quiet arrival waits")
        work.vip=answer.address
        try check(!work.held(answer,pinned:false),"VIP senders bypass quiet delivery")
        store.updateZen { $0.enabled=false }
        let restored=try JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(store.prefs))
        try check(restored.zen.todos.count==1 && !restored.zen.options.enabled,"Switching to Classic keeps tasks across restarts")
        store.move([message],to:.archive,completeStep:true)
        if let id = store.archiveUndos.first?.id { store.undoArchive(id) }
        try check(store.todo(message) != nil,"Undo keeps a task until the archive is confirmed")
        store.completeStep(message.id)
        try check(store.prefs.zen.todos.isEmpty,"Explicit completion clears a task")
    }
    @MainActor static func verifyFiles() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let pdf = Data("%PDF-1.4\n%%EOF".utf8)
        let body = Data("Content-Type: application/pdf\r\nContent-Transfer-Encoding: base64\r\n\r\n\(pdf.base64EncodedString())".utf8)
        let message = MIME.parse(body, folder: .inbox, uid: 123, validity: 45, flags: "", partial: false)
        try check(message.files.first?.safeName == "Attachment.pdf" && message.files.first?.bytes == pdf, "An unnamed MIME PDF receives a usable filename")
        let attachment = Enclosure(name: "../../Contract.pdf", bytes: pdf)
        try check(!attachment.safeName.contains("/") && attachment.safeName.hasSuffix(".pdf"), "Untrusted names stay inside the preview directory")
        let long = Enclosure(name: String(repeating: "桜", count: 240) + ".pdf", bytes: pdf)
        try check(long.safeName.utf8.count <= 220 && long.safeName.hasSuffix(".pdf"), "Long Unicode filenames retain their extension")
        let original = base.appendingPathComponent("Contract.pdf")
        try pdf.write(to: original)
        let picked = try Enclosure.importFile(original)
        try check(picked.bytes == pdf, "Coordinated file import preserves document contents")
        do {
            _ = try Enclosure.importForDraft([original, original], used: Enclosure.sendLimit - pdf.count)
            throw BrokenTest(label: "The cumulative limit was ignored")
        } catch is MailProblem { print("PASS Multiple imports observe the existing 14 MB draft limit") }
        let owner = FileShelf(account: "one@icloud.com", base: base)
        let other = FileShelf(account: "two@icloud.com", base: base)
        let demo = FileShelf()
        try await owner.add(picked, source: "Files", fingerprint: picked.fingerprint)
        try await owner.add(picked, source: "Mail", fingerprint: picked.fingerprint)
        try check(owner.pins.count == 1, "Pinning the same file twice does not duplicate it")
        let pin = owner.pins[0]
        let restart = FileShelf(account: "ONE@icloud.com", base: base)
        let reopened = try await restart.open(pin)
        try check(restart.pins.count == 1 && reopened.bytes == pdf, "Pins survive restart and reopen from protected account storage")
        try check(other.pins.isEmpty && demo.pins.isEmpty, "Other accounts and sample mail do not inherit pins")
        do {
            _ = try await other.open(pin)
            throw BrokenTest(label: "Cross-account file access")
        } catch is MailProblem { print("PASS A foreign pin cannot be read") }
        let changed = Enclosure(name: picked.name, bytes: Data([42]))
        try await restart.add(changed, source: "Mail", fingerprint: changed.fingerprint)
        try check(restart.pins.count == 2, "Different files with the same name remain independent")
        try restart.unpin(pin)
        let after = FileShelf(account: "one@icloud.com", base: base)
        let originalBytes = try Data(contentsOf: original)
        try check(after.pins.count == 1 && originalBytes == pdf, "Unpinning persists without deleting the original")
        let text = Enclosure(name: "notes", bytes: Data([67, 97, 102, 233]), mediaType: "text/plain", charset: "iso-8859-1")
        try await after.add(text, source: "Mail", fingerprint: text.fingerprint)
        let reload = FileShelf(account: "one@icloud.com", base: base)
        guard let note = reload.pin(for: text.fingerprint),
              case .text(let value, false) = AttachmentPreview.prepare(try await reload.open(note)) else {
            throw BrokenTest(label: "Reopen plain-text pin")
        }
        try check(value == "Café", "An extensionless pin retains its MIME type and encoding across restart")
        try await demo.add(attachment, source: "Mail", fingerprint: attachment.fingerprint)
        try check(FileShelf().pins.isEmpty, "Sample pins never persist")
    }
    static func main()async{
        do{try await run()}catch{print("FAIL",error);exit(1)}
    }
}
