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
        let store=InboxStore()
        store.preview()
        let first=store.visible[0]
        try check(store.visible.count==5 && store.prefs.left == .archive && store.prefs.right == .trash,"Preview inbox and swipe defaults")
        await store.apply(.pin,to:first);try check(store.pinned(first),"Pin")
        await store.apply(.later,to:first);try check(store.visible.count==4,"Snooze")
        await store.apply(.later,to:first)
        await store.apply(.archive,to:first);await store.choose(.archive)
        try check(store.visible.count==1 && store.visible[0].subject==first.subject,"Preview archive")
        await store.apply(.trash,to:store.visible[0]);await store.choose(.trash)
        try check(store.visible.count==1,"Preview delete")
        let saved=Draft(to:"zoe@example.org",subject:"Plan",body:"Hello")
        store.keep(saved)
        let data=try JSONEncoder().encode(store.prefs)
        let restored=try JSONDecoder().decode(Preferences.self,from:data)
        try check(restored.drafts.first?.body=="Hello","Draft state round trip")
        refused=false
        do{_=try await store.send(saved)}catch{refused=true}
        store.disconnect()
        try check(refused && store.user.isEmpty && store.mail.isEmpty,"Preview cannot send or retain credentials")
    }
    static func main()async{
        do{try await run()}catch{print("FAIL",error);exit(1)}
    }
}
