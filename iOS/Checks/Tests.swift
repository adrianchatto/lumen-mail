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
        let store=InboxStore(moveDelay: 0.03)
        store.preview()
        let first=store.visible[0]
        try check(store.visible.count==5 && store.prefs.left == .archive && store.prefs.right == .trash,"Preview inbox and swipe defaults")
        await store.apply(.pin,to:first);try check(store.pinned(first),"Pin")
        await store.apply(.later,to:first);try check(store.visible.count==4,"Snooze")
        await store.apply(.later,to:first)
        await store.apply(.archive, to: first)
        try check(store.visible.contains { $0.id == first.id }, "Move waits for Undo")
        store.undo()
        try await Task.sleep(for: .milliseconds(80))
        try check(store.visible.contains { $0.id == first.id }, "Undo leaves source untouched")
        store.path = [first.id]
        await store.apply(.archive, to: first)
        try await Task.sleep(for: .milliseconds(80))
        try check(store.path.isEmpty && store.message(first.id) == nil, "A moved message leaves the reader")
        await store.choose(.archive)
        try check(store.visible.count==1 && store.visible[0].subject==first.subject && store.visible[0].read,"Preview archive marks read by default")
        await store.apply(.trash, to: store.visible[0])
        try await Task.sleep(for: .milliseconds(80))
        await store.choose(.trash)
        try check(store.visible.count==1,"Preview delete")
        await store.choose(.inbox)
        store.prefs.archiveMarksRead = false
        let batch = Array(store.visible.filter { !$0.read }.prefix(2))
        await store.apply(.archive, to: batch)
        try await Task.sleep(for: .milliseconds(80))
        await store.choose(.archive)
        try check(store.visible.count == batch.count && store.visible.allSatisfy { !$0.read }, "Bulk archive respects read opt-out")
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
        refused=false
        do{_=try await store.send(saved)}catch{refused=true}
        store.disconnect()
        try check(refused && store.user.isEmpty && store.mail.isEmpty,"Preview cannot send or retain credentials")
        let preview = InboxStore(moveDelay: 0.03)
        preview.preview()
        preview.query = "no matching message"
        try check(preview.visible.isEmpty && !preview.showInboxZero, "An empty search cannot trigger Inbox Zero")
        preview.query = ""
        await preview.apply(.later, to: preview.visible)
        try check(preview.visible.isEmpty && !preview.showInboxZero, "Snoozed messages still occupy the Inbox")
        await preview.apply(.later, to: preview.current)
        await preview.apply(.archive, to: preview.visible)
        try check(!preview.showInboxZero, "Inbox Zero waits for the Undo window to close")
        try await Task.sleep(for: .milliseconds(100))
        try check(preview.showInboxZero && preview.zeroScene == .stillness, "A cleared sample inbox shows the lotus pond")
        preview.unread = true
        try check(!preview.showInboxZero, "Unread only hides Inbox Zero")
        preview.unread = false
        preview.switchPreviewScene()
        try check(preview.zeroScene == .tea, "The sample preview can show the tea illustration")
        await preview.choose(.archive)
        try check(!preview.showInboxZero, "Inbox Zero stays out of other folders")
        preview.move([preview.visible[0]], to: .inbox)
        try await Task.sleep(for: .milliseconds(100))
        await preview.choose(.inbox)
        try check(preview.zeroScene == nil && !preview.showInboxZero, "Returning a message clears the artwork")
        await preview.apply(.archive, to: preview.visible)
        try await Task.sleep(for: .milliseconds(100))
        try check(preview.showInboxZero && preview.zeroScene == .stillness, "A new clear alternates the scene")
        preview.disconnect()
    }
    static func main()async{
        do{try await run()}catch{print("FAIL",error);exit(1)}
    }
}
