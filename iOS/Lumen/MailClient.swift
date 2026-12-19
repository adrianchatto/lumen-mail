import Foundation

struct Response {
    var lines=[String]()
    var parts=[(String,Data)]()
    var ok=false
}

final class IMAP {
    let wire:MailWire
    var counter=0
    var capabilities=Set<String>()
    var names=[Mailbox:String]()
    init(_ wire:MailWire){self.wire=wire}
    func quote(_ s:String)->String {"\""+s.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")+"\""}
    func command(_ value:String,literal:Data?=nil,allowFailure:Bool=false) async throws -> Response {
        counter+=1
        let tag="A\(counter)"
        try await wire.say("\(tag) \(value)")
        var result=Response(),sent=false,bytes=0
        for _ in 0..<10000 {
            let line=try await wire.line()
            if line.hasPrefix(tag+" ") {
                result.ok=line.uppercased().hasPrefix(tag+" OK")
                if !allowFailure && !result.ok {throw MailProblem("iCloud declined a mailbox request. Refresh and try again.")}
                return result
            }
            if line.hasPrefix("* BYE"){throw MailProblem("iCloud ended the session. Check the account and try again.")}
            if line.hasPrefix("+"),let literal,!sent {
                try await wire.write(literal)
                try await wire.say("")
                sent=true;continue
            }
            if let n=line.match(#"\{([0-9]{1,10})\}$"#,1).flatMap(Int.init) {
                bytes+=n
                guard bytes<=35_000_000 else{throw MailProblem("This message is too large. Use iCloud.com to read it.")}
                let payload=try await wire.take(n)
                let tail=try await wire.line()
                if line.uppercased().hasPrefix("* LIST ") {
                    result.lines.append(line.replacing(#"\{\d+\}$"#,"")+quote(String(decoding:payload,as:UTF8.self)))
                } else {result.parts.append((line+" "+tail,payload))}
            } else {result.lines.append(line)}
        }
        throw MailProblem("This mailbox returned too many responses.")
    }
    func authenticate(_ login:Login) async throws {
        try login.validate()
        try await imapGreeting(wire)
        let short=String(login.user.split(separator:"@")[0])
        for address in [short,login.user] {
            let reply=try await command("LOGIN "+quote(address)+" "+quote(login.password),allowFailure:true)
            if reply.ok {break}
            if address==login.user {throw MailProblem("Apple could not sign in. Check your primary iCloud Mail address and app-specific password.")}
        }
        let cap=try await command("CAPABILITY")
        capabilities=Set(cap.lines.joined(separator:" ").uppercased().split(separator:" ").map(String.init))
        let list=try await command("LIST \"\" \"*\"")
        names[.inbox]="INBOX"
        for line in list.lines where line.uppercased().hasPrefix("* LIST ") {
            guard let part=line.match(#"^\* LIST \([^)]*\) (?:"[^"]*"|NIL) (.*)$"#,1) else{continue}
            let path=part.trimmingCharacters(in:CharacterSet(charactersIn:"\""))
            for box in [Mailbox.sent,.trash,.archive] {
                if line.lowercased().contains("\\"+box.rawValue.lowercased()) || path.lowercased()==box.server.lowercased(){names[box]=path}
            }
        }
    }
    func path(_ folder:Mailbox) -> String {quote(names[folder] ?? folder.server)}
    func select(_ box:Mailbox,write:Bool=false,expected:Int?=nil) async throws -> Int {
        let r=try await command((write ? "SELECT ":"EXAMINE ")+path(box))
        let v=r.lines.compactMap{$0.match(#"UIDVALIDITY\s+(\d+)"#,1).flatMap(Int.init)}.first
        guard let v,expected==nil || v==expected else{throw MailProblem("Mailbox changed. Please refresh before continuing.")}
        return v
    }
    func page(_ folder:Mailbox,before:Int?=nil,expected:Int?=nil) async throws -> Page {
        let validity=try await select(folder,expected:expected)
        let scope=before.map{"UID 1:\(max(1,$0-1)) "} ?? ""
        let result=try await command("UID SEARCH "+scope+"UNDELETED")
        let ids=result.lines.filter{$0.hasPrefix("* SEARCH")}.flatMap{$0.split(separator:" ").dropFirst(2).compactMap{Int($0)}}.sorted()
        let pick=ids.suffix(35)
        guard !pick.isEmpty else{return Page(rows:[],before:nil,validity:validity)}
        let wanted=pick.map(String.init).joined(separator:",")
        let raw=try await command("UID FETCH \(wanted) (UID FLAGS RFC822.SIZE BODY.PEEK[]<0.49152>)")
        var rows=[Message]()
        for (head,data) in raw.parts {
            guard let uid=head.match(#"\bUID (\d+)"#,1).flatMap(Int.init),pick.contains(uid),!head.lowercased().contains("\\deleted") else{continue}
            let size=head.match(#"RFC822.SIZE (\d+)"#,1).flatMap(Int.init) ?? Int.max
            rows.append(MIME.parse(data,folder:folder,uid:uid,validity:validity,flags:head,partial:size>data.count))
        }
        return Page(rows:rows.sorted{$0.uid>$1.uid},before:ids.count>pick.count ? pick.first:nil,validity:validity)
    }
    func open(_ m:Message) async throws -> Message {
        _=try await select(m.folder,expected:m.validity)
        let r=try await command("UID FETCH \(m.uid) (UID FLAGS RFC822.SIZE BODY.PEEK[])")
        guard let (head,data)=r.parts.first(where:{$0.0.match(#"\bUID (\d+)"#,1).flatMap(Int.init)==m.uid}) else{throw MailProblem("This message has moved. Refresh the mailbox.")}
        return MIME.parse(data,folder:m.folder,uid:m.uid,validity:m.validity,flags:head,partial:false)
    }
    func apply(_ m:Message,target:Mailbox?) async throws {
        _=try await select(m.folder,write:true,expected:m.validity)
        if let target {
            guard [.archive,.inbox,.trash].contains(target),target != m.folder else{throw MailProblem("Invalid destination.")}
            if capabilities.contains("MOVE"){
                _=try await command("UID MOVE \(m.uid) "+path(target))
            } else if capabilities.contains("UIDPLUS") {
                _=try await command("UID COPY \(m.uid) "+path(target))
                do {
                    _=try await command("UID STORE \(m.uid) +FLAGS.SILENT (\\Deleted)")
                    _=try await command("UID EXPUNGE \(m.uid)")
                }catch{throw MailProblem("A copy was made. Refresh both folders before trying again.")}
            }else{throw MailProblem("iCloud did not advertise support for moving a single message.")}
        }else{
            _=try await command("UID STORE \(m.uid) "+(m.read ? "-":"+")+"FLAGS.SILENT (\\Seen)")
        }
    }
    func fileSent(_ outgoing:Outgoing) async throws {
        _=try await select(.sent)
        let found=try await command("UID SEARCH HEADER Message-ID "+quote(outgoing.id))
        if !found.lines.contains(where:{$0.match(#"^\* SEARCH \d+"#) != nil}) {
            _=try await command("APPEND "+path(.sent)+" (\\Seen) {\(outgoing.data.count)}",literal:outgoing.data)
        }
    }
}

struct Outgoing {
    let id:String
    let data:Data
    let recipients:[String]
    init(_ draft:Draft,from user:String) throws {
        func list(_ field:String) throws -> [String] {
            let addresses=field.split(whereSeparator:{$0=="," || $0==";"}).map{String($0).trimmed}
            guard addresses.allSatisfy({ $0.count<255 && $0.match("^"+MIME.addrPattern+"$") != nil }) else{
                throw MailProblem("Use complete email addresses separated by commas.")
            }
            return addresses
        }
        let to=try list(draft.to),cc=try list(draft.cc),bcc=try list(draft.bcc)
        var known=Set<String>()
        recipients=(to+cc+bcc).filter{known.insert($0.lowercased()).inserted}
        guard !recipients.isEmpty else{throw MailProblem("Add at least one recipient.")}
        guard draft.files.reduce(0,{$0+$1.bytes.count})<=14*1024*1024 else{throw MailProblem("Keep attachments under 14 MB in total.")}
        let boundary="Lumen-"+UUID().uuidString
        id="<"+UUID().uuidString+"@"+String(user.split(separator:"@").last ?? "icloud.com")+">"
        let formatter=DateFormatter()
        formatter.locale=Locale(identifier:"en_US_POSIX");formatter.dateFormat="EEE, dd MMM yyyy HH:mm:ss Z"
        let nl="\r\n"
        var headers=["From: \(user)","Message-ID: \(id)","Date: \(formatter.string(from:Date()))","MIME-Version: 1.0"]
        if !to.isEmpty{headers.append("To: "+to.joined(separator:",\r\n "))}
        if !cc.isEmpty{headers.append("Cc: "+cc.joined(separator:",\r\n "))}
        if draft.inReplyTo.match(#"^<[^<>\s]{1,500}>$"#) != nil {
            headers+=["In-Reply-To: "+draft.inReplyTo,"References: "+draft.inReplyTo]
        }
        var words=[String](),piece=""
        for scalar in draft.subject.plainLine.unicodeScalars {
            if piece.utf8.count+scalar.utf8.count>42{words.append(piece);piece=""}
            piece.unicodeScalars.append(scalar)
        }
        if !piece.isEmpty{words.append(piece)}
        headers.append("Subject: "+words.map{"=?UTF-8?B?"+Data($0.utf8).base64EncodedString()+"?="}.joined(separator:nl+" "))
        let body=draft.body+((draft.includeOriginal && !draft.original.isEmpty) ? "\n\n"+draft.original : "")
        func encoded(_ d:Data)->String { d.base64EncodedString(options:[.lineLength76Characters,.endLineWithCarriageReturn,.endLineWithLineFeed]) }
        var content="Content-Type: text/plain; charset=UTF-8"+nl+"Content-Transfer-Encoding: base64"+nl+nl+encoded(Data(body.utf8))
        if !draft.files.isEmpty {
            headers.append("Content-Type: multipart/mixed; boundary=\"\(boundary)\""+nl)
            content="--\(boundary)"+nl+content
            for file in draft.files {
                let name=file.name.replacing(#"[^a-zA-Z0-9._ -]"#,"_")
                content+=nl+"--\(boundary)"+nl+"Content-Type: application/octet-stream"+nl
                content+="Content-Disposition: attachment; filename=\"\(String(name.prefix(160)))\""+nl
                content+="Content-Transfer-Encoding: base64"+nl+nl+encoded(file.bytes)
            }
            content+=nl+"--\(boundary)--"
        }
        data=Data((headers.joined(separator:nl)+nl+content+nl).utf8)
    }
}

extension SMTP {
    func submit(_ outgoing:Outgoing,login:Login) async throws {
        try login.validate()
        let features=try await negotiate().uppercased()
        guard features.contains("AUTH") else {throw MailProblem("Secure authentication unavailable.")}
        if features.contains("PLAIN") {
            try await wire.say("AUTH PLAIN "+Data(("\0"+login.user+"\0"+login.password).utf8).base64EncodedString())
        } else if features.contains("LOGIN") {
            try await wire.say("AUTH LOGIN");try await expect([334])
            try await wire.say(Data(login.user.utf8).base64EncodedString());try await expect([334])
            try await wire.say(Data(login.password.utf8).base64EncodedString())
        } else {throw MailProblem("No supported SMTP authentication method.")}
        try await expect([235])
        try await wire.say("MAIL FROM:<\(login.user)>");try await expect([250])
        for address in outgoing.recipients {
            try await wire.say("RCPT TO:<\(address)>");try await expect([250,251])
        }
        try await wire.say("DATA");try await expect([354])
        do {
            try await wire.write(outgoing.data)
            try await wire.say(".")
            try await expect([250])
        } catch {throw MailProblem("Delivery could not be confirmed. Check Sent before trying again.")}
    }
}

struct MailClient {
    let login:Login
    func imap<T>(_ job:(IMAP) async throws -> T) async throws -> T {
        let wire=StreamWire(smtp:false)
        defer{wire.close()}
        let session=IMAP(wire)
        try await session.authenticate(login)
        return try await job(session)
    }
    func send(_ draft:Draft) async throws -> Bool {
        let outgoing=try Outgoing(draft,from:login.user)
        let wire=StreamWire(smtp:true)
        defer{wire.close()}
        try await SMTP(wire).submit(outgoing,login:login)
        do{try await imap{try await $0.fileSent(outgoing)};return true}
        catch{return false}
    }
}
