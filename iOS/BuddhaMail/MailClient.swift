import Foundation

struct Response {
    var lines=[String]()
    var parts=[(String,Data)]()
    var status=""
    var ok=false
}

enum InboxSyncError: LocalizedError {
    case connection, signIn, throttled, inbox, search, fetch

    var errorDescription: String? {
        switch self {
        case .connection: "Couldn’t reach iCloud Mail. Try refreshing again."
        case .signIn: "iCloud Mail rejected the saved sign-in. Update the app-specific password in Buddha Mail settings."
        case .throttled: "iCloud Mail is limiting sign-in attempts. Wait a few minutes before retrying."
        case .inbox: "iCloud Mail signed in but couldn’t open this mailbox."
        case .search: "iCloud Mail couldn’t list messages in this mailbox."
        case .fetch: "iCloud Mail couldn’t download the latest messages."
        }
    }
}

struct UncertainMailMutation:LocalizedError {
    let errorDescription:String?
    init(_ message:String){errorDescription=message}
}

final class IMAP {
    let wire:MailWire
    var counter=0
    var capabilities=Set<String>()
    var names=[Mailbox:String]()
    private(set) var folders=[String]()
    private var available=true
    private(set) var hasZenFolder=false
    init(_ wire:MailWire){self.wire=wire}
    func quote(_ s:String)->String {"\""+s.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")+"\""}
    func command(_ value:String,literal:Data?=nil,allowFailure:Bool=false) async throws -> Response {
        guard available else {throw MailProblem("The iCloud session ended. Refresh before continuing.")}
        try Task.checkCancellation()
        counter+=1
        let tag="A\(counter)"
        available=false
        try await wire.say("\(tag) \(value)")
        var result=Response(),sent=false,bytes=0
        for _ in 0..<10000 {
            let line=try await wire.line()
            if line.hasPrefix(tag+" ") {
                available=true
                result.status=line
                result.ok=line.uppercased().hasPrefix(tag+" OK")
                if !allowFailure && !result.ok {throw MailProblem("iCloud declined a mailbox request. Refresh and try again.")}
                return result
            }
            if line.uppercased().hasPrefix("* BYE"){throw MailProblem("iCloud ended the session. Check the account and try again.")}
            if line.hasPrefix("+"),let literal,!sent {
                try await wire.write(literal)
                try await wire.say("")
                sent=true;continue
            }
            if let n=line.match(#"\{([0-9]{1,10})\}$"#,1).flatMap(Int.init) {
                bytes+=n
                guard bytes<=35_000_000 else{throw MailProblem("This message is too large. Use iCloud.com to read it.")}
                let payload=try await wire.take(n)
                var tail=try await wire.line()
                if line.uppercased().hasPrefix("* LIST ") {
                    result.lines.append(line.replacing(#"\{\d+\}$"#,"")+quote(String(decoding:payload,as:UTF8.self)))
                } else if value.hasSuffix("(UID BODYSTRUCTURE)") {
                    var structure=line.replacing(#"\{\d+\}$"#,"")+quote(String(decoding:payload,as:UTF8.self))
                    while let size=tail.match(#"\{([0-9]{1,10})\}$"#,1).flatMap(Int.init) {
                        bytes+=size
                        guard bytes<=35_000_000 else{throw MailProblem("Attachment metadata is too large.")}
                        let next=try await wire.take(size)
                        structure+=tail.replacing(#"\{\d+\}$"#,"")+quote(String(decoding:next,as:UTF8.self))
                        tail=try await wire.line()
                    }
                    result.lines.append(structure+tail)
                } else {result.parts.append((line+" "+tail,payload))}
            } else {result.lines.append(line)}
        }
        throw MailProblem("This mailbox returned too many responses.")
    }
    func authenticate(_ login: Login, discover: Bool = true) async throws {
        try login.validate()
        let short = String(login.user.split(separator: "@")[0])
        do {
            try await imapGreeting(wire)
            var signedIn = false
            for address in [login.user, short] {
                let reply = try await command("LOGIN " + quote(address) + " " + quote(login.password), allowFailure: true)
                if reply.ok {
                    signedIn = true
                    break
                }
                let status = reply.status.lowercased()
                if ["[limit]", "[unavailable]", "rate limit", "too many", "try again later"].contains(where: status.contains) {
                    throw InboxSyncError.throttled
                }
            }
            guard signedIn else { throw InboxSyncError.signIn }
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw error as? InboxSyncError ?? .connection
        }
        guard discover else { return }
        let cap = try await command("CAPABILITY")
        capabilities = Set(cap.lines.joined(separator: " ").uppercased().split(separator: " ").map(String.init))
        try await discoverFolders()
    }

    func discoverFolders() async throws {
        let list = try await command(#"LIST "" "*""#)
        names[.inbox]="INBOX"
        var selectable=[String](),special=[Mailbox:String]()
        for line in list.lines where line.uppercased().hasPrefix("* LIST ") {
            guard let attributes=line.match(#"^\* LIST \(([^)]*)\)"#,1),
                  let part=line.match(#"^\* LIST \([^)]*\) (?:"(?:[^"\\]|\\.)*"|NIL) (.*)$"#,1) else{continue}
            let flags=Set(attributes.uppercased().split(separator:" "))
            guard !flags.contains("\\NOSELECT"),!flags.contains("\\NONEXISTENT") else{continue}
            let path=Self.unquote(part)
            guard !path.isEmpty, path.rangeOfCharacter(from:.controlCharacters)==nil else{continue}
            guard path.caseInsensitiveCompare(SenderDecision.mailbox) != .orderedSame else { continue }
            selectable.append(path)
            for box in [Mailbox.sent,.trash,.archive] {
                if flags.contains("\\"+box.rawValue.uppercased()){special[box]=path}
                if path.caseInsensitiveCompare(box.server) == .orderedSame{names[box]=path}
            }
        }
        hasZenFolder=selectable.contains(Self.zenFolder)
        selectable.removeAll { $0 == Self.zenFolder }
        names.merge(special) { _, flagged in flagged }
        let used=Set(names.values)
        folders=Array(Set(selectable.filter{!used.contains($0) && $0.uppercased() != "INBOX"})).sorted {
            Self.folderName($0).localizedStandardCompare(Self.folderName($1)) == .orderedAscending
        }
    }
    private static func unquote(_ value:String)->String {
        guard value.hasPrefix("\""),value.hasSuffix("\"") else{return value}
        return String(value.dropFirst().dropLast()).replacing(#"\\(["\\])"#,"$1")
    }
    static func folderName(_ path:String)->String {
        var rest=path[...],display=""
        while let start=rest.firstIndex(of:"&"),let end=rest[start...].firstIndex(of:"-") {
            display+=rest[..<start]
            var encoded=String(rest[rest.index(after:start)..<end]).replacingOccurrences(of:",",with:"/")
            if encoded.isEmpty {
                display+="&"
            } else {
                encoded+=String(repeating:"=",count:(4-encoded.count%4)%4)
                guard let data=Data(base64Encoded:encoded),let decoded=String(data:data,encoding:.utf16BigEndian) else{return path}
                display+=decoded
            }
            rest=rest[rest.index(after:end)...]
        }
        return display+rest
    }
    func path(_ folder:Mailbox) -> String {quote(names[folder] ?? folder.server)}
    private func mailboxName(_ box:Mailbox,serverFolder:String?) throws -> String {
        if let serverFolder {
            guard folders.contains(serverFolder) else{throw MailProblem("This folder is unavailable on iCloud.")}
            return serverFolder
        }
        return names[box] ?? box.server
    }
    private func sourcePath(_ message:Message) throws -> String {
        let current=try mailboxName(message.folder,serverFolder:message.serverFolder)
        let frozen=message.sourceServerPath ?? message.serverFolder ?? (message.folder == .inbox ? "INBOX":nil)
        guard current==frozen else{throw MailProblem("The message’s iCloud folder changed. Refresh its mailbox before continuing.")}
        return current
    }
    func select(_ box:Mailbox,write:Bool=false,expected:Int?=nil,serverFolder:String?=nil,expectedPath:String?=nil) async throws -> Int {
        let current=try mailboxName(box,serverFolder:serverFolder)
        guard expectedPath==nil || current==expectedPath else{throw MailProblem("The iCloud folder changed. Refresh its mailbox before continuing.")}
        let r=try await command((write ? "SELECT ":"EXAMINE ")+quote(current))
        let v=r.lines.compactMap{$0.match(#"UIDVALIDITY\s+(\d+)"#,1).flatMap(Int.init)}.first
        guard let v,v>0,expected==nil || v==expected else{throw MailProblem("Mailbox changed. Please refresh before continuing.")}
        return v
    }
    private func searchIDs(_ response:Response) -> [Int] {
        var ids=Set<Int>()
        for line in response.lines where line.uppercased().hasPrefix("* SEARCH") {
            let words=line.split(separator:" ")
            for word in words.dropFirst(2) {
                if let uid=Int(word),uid>0{ids.insert(uid)}
            }
        }
        return ids.sorted()
    }
    private func parseMessage(_ data:Data,folder:Mailbox,serverFolder:String?,uid:Int,validity:Int,flags:String,partial:Bool)->Message {
        var message=MIME.parse(data,folder:folder,uid:uid,validity:validity,flags:flags,partial:partial)
        let (headers,_)=MIME.split(Data(data.prefix(49_152)))
        message.deliveryAddress=MIME.addresses(headers["x-original-to"] ?? "").first
            ?? MIME.addresses(headers["delivered-to"] ?? "").first
        message.desk = flags.lowercased().match(#"\$buddhadesk(?=[ )])"#) != nil
        let refs = (headers["in-reply-to"] ?? "") + " " + (headers["references"] ?? "")
        message.replyIDs = refs.split(whereSeparator: \.isWhitespace).suffix(30).map(String.init)
        message.serverFolder=serverFolder
        message.sourceServerPath=serverFolder ?? names[folder] ?? folder.server
        if message.isInbox { message.snoozeKeyword = SharedSnooze.states(in: flags).last?.keyword }
        return message
    }
    private func readRows(_ ids:[Int],folder:Mailbox,serverFolder:String?,validity:Int) async throws -> [Message] {
        guard !ids.isEmpty else{return []}
        let wanted=ids.map(String.init).joined(separator:",")
        let raw=try await command("UID FETCH \(wanted) (UID FLAGS RFC822.SIZE BODY.PEEK[]<0.49152>)")
        return raw.parts.compactMap { head,data in
            guard let uid=head.match(#"\bUID (\d+)"#,1).flatMap(Int.init),ids.contains(uid),!head.lowercased().contains("\\deleted") else{return nil}
            let size=head.match(#"RFC822.SIZE (\d+)"#,1).flatMap(Int.init) ?? Int.max
            return parseMessage(data,folder:folder,serverFolder:serverFolder,uid:uid,validity:validity,flags:head,partial:size>data.count)
        }.sorted{$0.uid>$1.uid}
    }
    func page(_ folder: Mailbox, before: Int? = nil, expected: Int? = nil,
              serverFolder: String? = nil, expectedPath: String? = nil) async throws -> Page {
        let validity = try await inboxStage(.inbox) {
            try await select(folder, expected: expected, serverFolder: serverFolder, expectedPath: expectedPath)
        }
        if let before, before <= 1 { return Page(rows: [], before: nil, validity: validity) }
        let scope = before.map { "UID 1:\($0 - 1) " } ?? ""
        let ids = try await inboxStage(.search) { searchIDs(try await command("UID SEARCH " + scope + "UNDELETED")) }
        let pick = Array(ids.suffix(35))
        var rows = try await inboxStage(.fetch) {
            try await readRows(pick, folder: folder, serverFolder: serverFolder, validity: validity)
        }
        guard ids.isEmpty || !rows.isEmpty else { throw InboxSyncError.fetch }
        if folder == .inbox, serverFolder == nil, before == nil, ids.count > pick.count,
           let response = try? await command("UID SEARCH UNDELETED FLAGGED") {
            let extra = Array(searchIDs(response).filter { !pick.contains($0) }.suffix(100))
            for start in stride(from: 0, to: extra.count, by: 20) {
                let batch = Array(extra[start..<min(start+20, extra.count)])
                rows += try await readRows(batch, folder: folder, serverFolder: nil, validity: validity)
            }
        }
        return Page(rows: rows, before: ids.count > pick.count ? pick.first : nil, validity: validity)
    }

    private func inboxStage<T>(_ stage: InboxSyncError, run: () async throws -> T) async throws -> T {
        do { return try await run() }
        catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw stage
        }
    }
    func search(_ query:String,folder:Mailbox?=nil,serverFolder:String?=nil) async throws -> [Message] {
        try await searchResults(query,folder:folder,serverFolder:serverFolder).rows
    }
    func searchResults(_ query:String,folder:Mailbox?=nil,serverFolder:String?=nil) async throws -> (rows:[Message],partial:Bool) {
        guard let term = try searchTerm(query) else { return ([], false) }
        var locations=[(Mailbox,String?)]()
        if let folder {
            locations=[(folder.source,serverFolder)]
        } else if let serverFolder {
            locations=[(.inbox,serverFolder)]
        } else {
            locations=[(.inbox,nil)]
            locations += [Mailbox.sent,.archive,.trash].filter{names[$0] != nil}.map{($0,nil)}
            locations += folders.map{(.inbox,$0)}
        }
        var rows=[Message]()
        var partial=false
        for (box,custom) in locations {
            try Task.checkCancellation()
            do {
                let found=try await searchFolder(term,box:box,custom:custom)
                rows+=found.rows
                partial=partial || found.partial
            } catch {
                try Task.checkCancellation()
                partial=true
                if !available{break}
            }
        }
        return (Array(rows.sorted{$0.date>$1.date}.prefix(150)),partial)
    }

    func searchArchive(_ query: String) async throws -> (rows: [Message], partial: Bool) {
        guard let term = try searchTerm(query) else { return ([], false) }
        let validity = try await select(.archive)
        let ids = try verifiedSearchIDs(await searchText(term))
        let wanted = Array(ids.suffix(35))
        let rows = try await readRows(wanted, folder: .archive, serverFolder: nil, validity: validity)
        return (rows, rows.count != wanted.count || Set(rows.map(\.uid)).count != wanted.count)
    }

    private func verifiedSearchIDs(_ response: Response) throws -> [Int] {
        let searches = response.lines.map { $0.split(whereSeparator: \.isWhitespace) }.filter {
            $0.first == "*" && $0.dropFirst().first?.uppercased() == "SEARCH"
        }
        guard response.ok, searches.count == 1, let tokens = searches.first?.dropFirst(2) else {
            throw InboxSyncError.search
        }
        var ids = Set<Int>()
        for token in tokens {
            guard token.utf8.allSatisfy({ (48...57).contains($0) }), let uid = UInt32(token), uid > 0,
                  ids.insert(Int(uid)).inserted else { throw InboxSyncError.search }
        }
        return ids.sorted()
    }

    private func searchTerm(_ query: String) throws -> String? {
        let term = query.plainLine
        guard !term.isEmpty else { return nil }
        guard term.utf8.count <= 8192, term.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw InboxSyncError.search
        }
        return term
    }

    private func searchText(_ term: String) async throws -> Response {
        if term.utf8.count <= 200, term.utf8.allSatisfy({ $0 < 128 }) {
            return try await command("UID SEARCH UNDELETED TEXT " + quote(term), allowFailure: true)
        }
        let bytes = Data(term.utf8)
        return try await command("UID SEARCH CHARSET UTF-8 UNDELETED TEXT {\(bytes.count)}", literal: bytes, allowFailure: true)
    }

    private func searchFolder(_ term:String,box:Mailbox,custom:String?) async throws -> (rows:[Message],partial:Bool) {
        let validity=try await select(box,serverFolder:custom)
        let all = try verifiedSearchIDs(await command("UID SEARCH UNDELETED"))
        if all.isEmpty{return ([],false)}
        let response = try await searchText(term)
        let textMatches = try? verifiedSearchIDs(response)
        var partial = textMatches == nil
        var matches = Set(textMatches ?? []).intersection(all)
        let candidates=all.reversed().filter{!matches.contains($0)}
        // BODYSTRUCTURE carries MIME filenames without transferring attachment contents.
        for offset in stride(from:0,to:candidates.count,by:200) {
            let batch=candidates[offset..<min(offset+200,candidates.count)]
            if matches.count>=35,let newest=batch.first,let oldestMatch=matches.sorted().suffix(35).first,
               newest<oldestMatch{break}
            let wanted=batch.map(String.init).joined(separator:",")
            let structures=try await command("UID FETCH \(wanted) (UID BODYSTRUCTURE)",allowFailure:true)
            var returned=Set<Int>()
            for line in structures.lines {
                guard line.range(of:"BODYSTRUCTURE",options:.caseInsensitive) != nil,
                      let uid=line.match(#"\bUID (\d+)"#,1).flatMap(Int.init),batch.contains(uid) else{continue}
                returned.insert(uid)
                if Self.attachmentMatches(line,term:term){matches.insert(uid)}
            }
            if !structures.ok || returned.count != batch.count{partial=true}
            if !structures.ok{break}
        }
        let wanted=Array(matches.sorted().suffix(35))
        let found=try await readRows(wanted,folder:box,serverFolder:custom,validity:validity)
        return (found,partial || found.count != wanted.count)
    }
    private static func attachmentMatches(_ structure:String,term:String)->Bool {
        let expression=#""(?:FILENAME|NAME)(?:\*\d+)?(\*)?"\s+("(?:[^"\\]|\\.)*"|[^\s()]+)"#
        guard let pattern=try? NSRegularExpression(pattern:expression,options:.caseInsensitive) else{return false}
        return pattern.matches(in:structure,range:NSRange(structure.startIndex...,in:structure)).contains { match in
            guard let span=Range(match.range(at:2),in:structure) else{return false}
            let raw=unquote(String(structure[span]))
            let encodedTail=raw.range(of:"''").map{String(raw[$0.upperBound...])} ?? raw
            let decoded=match.range(at:1).location == NSNotFound ? raw : encodedTail.removingPercentEncoding ?? raw
            return MIME.decoded(decoded).localizedCaseInsensitiveContains(term)
        }
    }
    func open(_ m:Message) async throws -> Message {
        guard m.uid>0 else{throw MailProblem("Invalid message. Refresh the mailbox.")}
        let source=try sourcePath(m)
        _=try await select(m.folder,expected:m.validity,serverFolder:m.serverFolder,expectedPath:source)
        let r=try await command("UID FETCH \(m.uid) (UID FLAGS RFC822.SIZE BODY.PEEK[])")
        guard let (head,data)=r.parts.first(where:{$0.0.match(#"\bUID (\d+)"#,1).flatMap(Int.init)==m.uid}),
              !head.lowercased().contains("\\deleted") else{throw MailProblem("This message has moved. Refresh the mailbox.")}
        return parseMessage(data,folder:m.folder,serverFolder:m.serverFolder,uid:m.uid,validity:m.validity,flags:head,partial:false)
    }
    func setSnooze(_ message: Message, wake: Date?, onlyIfUnset: Bool = false) async throws -> String {
        guard message.isInbox, message.uid > 0, message.validity > 0 else {
            throw MailProblem("Refresh Inbox before updating this snooze.")
        }
        let path = try sourcePath(message)
        _ = try await select(.inbox, write: true, expected: message.validity, expectedPath: path)
        func readState() async throws -> [SharedSnooze] {
            let response = try await command("UID FETCH \(message.uid) (UID FLAGS)")
            guard let row = response.lines.first(where: {
                $0.match(#"\bUID (\d+)"#, 1).flatMap(Int.init) == message.uid
            }), !row.lowercased().contains("\\deleted"), row.match(#"\bFLAGS[ ]*\("#) != nil else {
                throw MailProblem("This message moved. Refresh the Inbox.")
            }
            return SharedSnooze.states(in: row)
        }

        let old = try await readState()
        if onlyIfUnset, let existing = old.last { return existing.keyword }
        let seconds = wake.map { Int64(ceil($0.timeIntervalSince1970)) } ?? 0
        guard seconds == 0 || (seconds > Int64(Date.now.timeIntervalSince1970) && seconds <= 4_102_444_800) else {
            throw MailProblem("Choose a future time to snooze this message.")
        }
        let revision = max(Int64(Date.now.timeIntervalSince1970 * 1_000), (old.last?.revision ?? 0) + 1)
        let requested = SharedSnooze(revision: revision, wakeSeconds: seconds)
        _ = try await command("UID STORE \(message.uid) +FLAGS.SILENT (\(requested.keyword))")
        guard let confirmed = try await readState().last, confirmed.revision >= requested.revision else {
            throw MailProblem("iCloud Mail didn’t save the snooze. Refresh and try again.")
        }
        let obsolete = old.map(\.keyword).filter { $0 != confirmed.keyword }
        if !obsolete.isEmpty {
            _ = try? await command("UID STORE \(message.uid) -FLAGS.SILENT (\(obsolete.joined(separator: " ")))")
        }
        return confirmed.keyword
    }

    func setPin(_ m: Message, on: Bool) async throws {
        guard m.uid > 0, m.validity > 0 else { throw MailProblem("Refresh this mailbox first.") }
        let source = try sourcePath(m)
        _ = try await select(m.folder, write:true, expected:m.validity, serverFolder:m.serverFolder, expectedPath:source)
        _ = try await command("UID STORE \(m.uid) " + (on ? "+" : "-") + "FLAGS.SILENT (\\Flagged)")
        let result = try await command("UID FETCH \(m.uid) (UID FLAGS)")
        guard let line = result.lines.first(where: { $0.match(#"\bUID (\d+)"#,1).flatMap(Int.init) == m.uid && $0.uppercased().contains("FLAGS (") }),
              line.lowercased().contains("\\flagged") == on else { throw MailProblem("iCloud did not confirm the pin.") }
    }

    func apply(_ m:Message,target:Mailbox?,serverTarget:String?=nil,markRead:Bool=false,
               verifyExists:Bool=false,read:Bool?=nil) async throws {
        guard m.uid>0,m.validity>0 else{throw MailProblem("Invalid message. Refresh the mailbox.")}
        let source=try sourcePath(m)
        let destination:String?
        if target != nil || serverTarget != nil {
            let folder=target ?? .inbox
            guard serverTarget != nil || [.inbox,.sent,.archive,.trash].contains(folder) else{throw MailProblem("Invalid destination.")}
            let candidate=try mailboxName(folder,serverFolder:serverTarget)
            guard candidate != source else{throw MailProblem("Invalid destination.")}
            destination=candidate
        } else {
            destination=nil
        }
        _=try await select(m.folder,write:true,expected:m.validity,serverFolder:m.serverFolder,expectedPath:source)
        var wasRead=m.read
        if markRead || verifyExists {
            let response=try await command("UID FETCH \(m.uid) (UID FLAGS)")
            guard let flags=response.lines.first(where:{$0.match(#"\bUID (\d+)"#,1).flatMap(Int.init)==m.uid}),
                  !flags.lowercased().contains("\\deleted") else {throw MailProblem("This message has moved. Refresh the mailbox.")}
            wasRead=flags.lowercased().contains("\\seen")
        }
        guard let destination else {
            let desired=read ?? !m.read
            if desired != wasRead {
                do {
                    _=try await command("UID STORE \(m.uid) "+(desired ? "+":"-")+"FLAGS.SILENT (\\Seen)")
                } catch {
                    if !available {
                        throw UncertainMailMutation("iCloud did not confirm the read status. Refresh the mailbox before retrying.")
                    }
                    throw error
                }
            }
            return
        }
        guard capabilities.contains("MOVE") || capabilities.contains("UIDPLUS") else {
            throw MailProblem("iCloud did not advertise support for moving a single message.")
        }
        let restoreUnread=markRead && !wasRead
        if restoreUnread {
            do {
                _=try await command("UID STORE \(m.uid) +FLAGS.SILENT (\\Seen)")
            } catch {
                if !(await restoreFlags(m.uid,flags:"\\Seen")) {
                    throw UncertainMailMutation("The move was never requested, and iCloud did not confirm the read status. Refresh the mailbox before retrying.")
                }
                throw error
            }
        }
        let move=capabilities.contains("MOVE")
        let transferred:Response
        do {
            transferred=try await command("UID "+(move ? "MOVE":"COPY")+" \(m.uid) "+quote(destination),allowFailure:true)
        } catch {
            if restoreUnread && available{_=await restoreFlags(m.uid,flags:"\\Seen")}
            let readNote=restoreUnread ? " Its read status may also have changed.":""
            throw UncertainMailMutation("iCloud did not confirm where this message is."+readNote+" Refresh both folders before retrying.")
        }
        if !transferred.ok {
            let restored = restoreUnread ? await restoreFlags(m.uid,flags:"\\Seen") : true
            let reportedCopy=([transferred.status]+transferred.lines).contains {
                $0.match(#"\[COPYUID \d+ "#) != nil
            }
            if move || reportedCopy || !restored {
                let readNote=restored ? "":" The original read status may also have changed."
                throw UncertainMailMutation("iCloud declined the move and its final location could not be confirmed."+readNote+" Refresh both folders before retrying.")
            }
            throw MailProblem("iCloud declined to copy the message. Refresh before retrying.")
        }
        if !move {
            do {
                _=try await command("UID STORE \(m.uid) +FLAGS.SILENT (\\Deleted)")
                _=try await command("UID EXPUNGE \(m.uid)")
            }catch{
                let flags=restoreUnread ? "\\Deleted \\Seen":"\\Deleted"
                _=await restoreFlags(m.uid,flags:flags)
                throw UncertainMailMutation("iCloud confirmed the copy but did not confirm removal of the original. Check both folders before retrying to avoid a duplicate.")
            }
        }
    }
    private func restoreFlags(_ uid:Int,flags:String) async -> Bool {
        guard available,!Task.isCancelled else{return false}
        return (try? await command("UID STORE \(uid) -FLAGS.SILENT (\(flags))",allowFailure:true))?.ok == true
    }
    func fileSent(_ outgoing:Outgoing) async throws {
        _=try await select(.sent)
        let found=try await command("UID SEARCH HEADER Message-ID "+quote(outgoing.id))
        if searchIDs(found).isEmpty {
            _=try await command("APPEND "+path(.sent)+" (\\Seen) {\(outgoing.data.count)}",literal:outgoing.data)
        }
    }
}

extension IMAP {
    struct ArchiveItem: Codable, Equatable {
        let uid: Int
        let uidValidity: Int
        let sourceServerPath: String
        let messageID: String?
        let markRead: Bool
    }

    enum ArchiveResult: Equatable {
        case archived
        case safeToRetry
        case reviewRequired
        case rejected(String)
    }

    func beginArchiveBatch() async throws -> ArchiveBatch {
        try Task.checkCancellation()
        return ArchiveBatch(self)
    }

    // Use on a dedicated connection, with one outstanding operation at a time.
    final class ArchiveBatch {
        private struct Selection {
            let path: String
            let validity: Int
            let write: Bool
            let readOnly: Bool
            var counter: Int
        }

        private enum Source {
            case absent, present(seen: Bool), ambiguous
        }

        private enum ArchiveMatch {
            case absent, present(seen: Bool), ambiguous
        }

        private let imap: IMAP
        private let inboxServerPath: String
        let archiveServerPath: String?
        private let supportsMove: Bool
        private let supportsUIDPlus: Bool
        private var selection: Selection?

        fileprivate init(_ imap: IMAP) {
            self.imap = imap
            inboxServerPath = imap.names[.inbox] ?? "INBOX"
            archiveServerPath = imap.names[.archive]
            supportsMove = imap.capabilities.contains("MOVE")
            supportsUIDPlus = imap.capabilities.contains("UIDPLUS")
        }

        func move(_ item: ArchiveItem) async throws -> ArchiveResult {
            guard validSource(item) else { return .reviewRequired }
            guard let archiveServerPath, archiveServerPath != inboxServerPath else {
                return .rejected("Archive is unavailable on iCloud Mail.")
            }
            guard supportsMove || supportsUIDPlus else {
                return .rejected("iCloud Mail did not offer a way to move a single message safely.")
            }
            guard let selected = try await select(inboxServerPath, write: true),
                  selected.validity == item.uidValidity else { return .reviewRequired }
            guard !selected.readOnly else { return .rejected("iCloud Mail opened Inbox read-only.") }
            guard case let .present(seen) = try await source(item.uid) else { return .reviewRequired }

            let setSeen = item.markRead && !seen
            if setSeen {
                do {
                    let response = try await command("UID STORE \(item.uid) +FLAGS.SILENT (\\Seen)")
                    guard response.ok else { return .rejected("iCloud Mail declined to mark the message as read.") }
                } catch {
                    throw UncertainMailMutation("iCloud Mail did not confirm the read status. Check both folders before retrying.")
                }
            }

            let verb = supportsMove ? "MOVE" : "COPY"
            let transfer: Response
            do {
                transfer = try await command("UID \(verb) \(item.uid) " + imap.quote(archiveServerPath))
            } catch {
                throw UncertainMailMutation("iCloud Mail did not confirm the move. Check both folders before retrying.")
            }
            let reportedCopy = ([transfer.status] + transfer.lines).contains {
                $0.range(of: "[COPYUID ", options: .caseInsensitive) != nil
            }
            guard transfer.ok else {
                // MOVE may have copied a message even if the command failed.
                if supportsMove || reportedCopy {
                    throw UncertainMailMutation("iCloud Mail declined the move. Check both folders before retrying.")
                }
                if setSeen {
                    let restored = try? await command("UID STORE \(item.uid) -FLAGS.SILENT (\\Seen)")
                    guard restored?.ok == true else {
                        throw UncertainMailMutation("iCloud Mail declined the copy and did not confirm the read status.")
                    }
                }
                return .rejected("iCloud Mail declined to copy the message to Archive.")
            }

            let copyCodes = ([transfer.status] + transfer.lines).compactMap {
                $0.match(#"(?i)\[COPYUID ([^]]+)\]"#, 1)
            }
            let copied = copyCodes.count == 1 && Self.confirmsCopy(copyCodes[0], of: item.uid)
            if supportsMove {
                if copied { return .archived }
                // A successful UID command can also mean that its UID no longer exists.
                do {
                    if try await verify(item, expectedArchivePath: archiveServerPath) == .archived {
                        return .archived
                    }
                } catch {
                    throw UncertainMailMutation("iCloud Mail did not confirm the archived message.")
                }
                return .reviewRequired
            }

            // A confirmed single-UID copy is required before deleting the original.
            guard copied else { return .reviewRequired }
            do {
                let store = try await command("UID STORE \(item.uid) +FLAGS.SILENT (\\Deleted)")
                guard store.ok else { throw MailProblem("iCloud Mail did not confirm removal from Inbox.") }
                let expunge = try await command("UID EXPUNGE \(item.uid)")
                if !expunge.ok {
                    // Keep the original visible when deletion can be undone on the same selection.
                    _ = try? await command("UID STORE \(item.uid) -FLAGS.SILENT (\\Deleted)")
                    throw MailProblem("iCloud Mail did not confirm removal from Inbox.")
                }
            } catch {
                throw UncertainMailMutation("iCloud Mail confirmed the copy. Check both folders before retrying removal.")
            }
            return .archived
        }

        func verify(_ item: ArchiveItem, expectedArchivePath: String? = nil) async throws -> ArchiveResult {
            guard validSource(item), let archiveServerPath, archiveServerPath != inboxServerPath,
                  expectedArchivePath == nil || archiveServerPath == expectedArchivePath,
                  let messageID = item.messageID.flatMap(Self.messageID) else { return .reviewRequired }
            guard let selected = try await select(inboxServerPath, write: false),
                  selected.validity == item.uidValidity else { return .reviewRequired }
            let original = try await source(item.uid)
            if case .ambiguous = original { return .reviewRequired }
            guard try await select(archiveServerPath, write: false) != nil else { return .reviewRequired }
            switch (original, try await archived(messageID)) {
            case (.absent, .present(let seen)) where !item.markRead || seen:
                return .archived
            case (.present, .absent):
                return .safeToRetry
            default:
                return .reviewRequired
            }
        }

        private func validSource(_ item: ArchiveItem) -> Bool {
            item.uid > 0 && item.uid <= Int(UInt32.max) && item.uidValidity > 0 &&
                item.uidValidity <= Int(UInt32.max) && item.sourceServerPath == inboxServerPath
        }

        private func select(_ path: String, write: Bool) async throws -> Selection? {
            if let selection, selection.counter == imap.counter, selection.path == path,
               selection.write || !write { return selection }
            self.selection = nil
            let response = try await imap.command((write ? "SELECT " : "EXAMINE ") + imap.quote(path), allowFailure: true)
            let validities = Self.validities(response)
            guard response.ok, validities.count == 1, let validity = validities.first, validity > 0,
                  validity <= Int(UInt32.max) else { return nil }
            let readOnly = ([response.status] + response.lines).contains {
                $0.range(of: "[READ-ONLY]", options: .caseInsensitive) != nil
            }
            let selection = Selection(path: path, validity: validity, write: write, readOnly: readOnly, counter: imap.counter)
            self.selection = selection
            return selection
        }

        private func command(_ value: String) async throws -> Response {
            guard var selected = selection, selected.counter == imap.counter else {
                throw MailProblem("The selected iCloud Mail folder changed.")
            }
            selection = nil
            let response = try await imap.command(value, allowFailure: true)
            let validities = Self.validities(response)
            guard validities.isEmpty || validities == [selected.validity] else {
                throw MailProblem("The selected iCloud Mail folder changed.")
            }
            selected.counter = imap.counter
            selection = selected
            return response
        }

        private static func confirmsCopy(_ code: String, of uid: Int) -> Bool {
            let tokens = code.split(whereSeparator: \.isWhitespace)
            let numbers = tokens.compactMap { UInt32($0) }
            return tokens.count == 3 && numbers.count == 3 && !numbers.contains(0) && Int(numbers[1]) == uid
        }

        private static func validities(_ response: Response) -> Set<Int> {
            Set(([response.status] + response.lines).compactMap {
                $0.match(#"(?i)\[UIDVALIDITY\s+(\d+)\]"#, 1).flatMap(Int.init)
            })
        }

        private func source(_ uid: Int) async throws -> Source {
            let response = try await command("UID FETCH \(uid) (UID FLAGS)")
            guard response.ok, response.parts.isEmpty else { return .ambiguous }
            let fetches = response.lines.filter { $0.match(#"(?i)^\* [0-9]+ FETCH "#) != nil }
            let returned = fetches.compactMap { row in Self.fetchUID(row).map { ($0, row) } }
            guard returned.count == fetches.count else { return .ambiguous }
            let rows = returned.filter { $0.0 == uid }.map(\.1)
            guard let row = rows.first else { return .absent }
            guard rows.count == 1, let flags = Self.flags(row), !flags.contains("\\DELETED") else {
                return .ambiguous
            }
            return .present(seen: flags.contains("\\SEEN"))
        }

        private func archived(_ messageID: String) async throws -> ArchiveMatch {
            let response = try await command("UID SEARCH HEADER Message-ID " + imap.quote(messageID))
            let searches = response.lines.filter { $0.uppercased() == "* SEARCH" || $0.uppercased().hasPrefix("* SEARCH ") }
            guard response.ok, searches.count == 1, let search = searches.first else { return .ambiguous }
            let tokens = search.split(whereSeparator: \.isWhitespace).dropFirst(2)
            let ids = Set(tokens.compactMap { Int($0) }.filter { $0 > 0 && $0 <= Int(UInt32.max) })
            guard ids.count == tokens.count, ids.count <= 32 else { return .ambiguous }
            guard !ids.isEmpty else { return .absent }
            let wanted = ids.sorted().map(String.init).joined(separator: ",")
            let headers = try await command("UID FETCH \(wanted) (UID FLAGS BODY.PEEK[HEADER.FIELDS (MESSAGE-ID)]<0.2048>)")
            guard headers.ok else { return .ambiguous }

            var inspected = Set<Int>()
            var found: Set<String>?
            let terminator = Data("\r\n\r\n".utf8)
            let emptyHeader = Data("\r\n".utf8)
            for (row, payload) in headers.parts {
                guard let uid = Self.fetchUID(row), ids.contains(uid) else { continue }
                guard row.range(of: "BODY[HEADER.FIELDS (MESSAGE-ID)]<0>", options: .caseInsensitive) != nil,
                      inspected.insert(uid).inserted, let flags = Self.flags(row),
                      payload == emptyHeader || payload.suffix(4) == terminator else { return .ambiguous }
                guard let raw = MIME.split(payload).0["message-id"],
                      let candidate = Self.messageID(raw) else { return .ambiguous }
                guard candidate == messageID else { continue }
                guard found == nil, !flags.contains("\\DELETED") else { return .ambiguous }
                found = flags
            }
            guard inspected == ids else { return .ambiguous }
            return found.map { .present(seen: $0.contains("\\SEEN")) } ?? .absent
        }

        private static func fetchUID(_ row: String) -> Int? {
            row.match(#"(?i)^\* [0-9]+ FETCH \(.*\bUID\s+(\d+)\b"#, 1).flatMap(Int.init)
        }

        private static func flags(_ row: String) -> Set<String>? {
            row.match(#"(?i)\bFLAGS\s*\(([^)]*)\)"#, 1).map {
                Set($0.uppercased().split(whereSeparator: \.isWhitespace).map(String.init))
            }
        }

        private static func messageID(_ value: String) -> String? {
            let trimmed = value.trimmed
            guard trimmed.utf8.count <= 512, trimmed.utf8.allSatisfy({ (33...126).contains($0) }),
                  trimmed.match(#"^<[^<>]+@[^<>]+>$"#) != nil else { return nil }
            return trimmed
        }
    }
}

struct Outgoing {
    let id:String
    let data:Data
    let recipients:[String]
    let sender:String
    init(_ draft:Draft,from user:String) throws {
        func list(_ field:String) throws -> [String] {
            let addresses=field.split(whereSeparator:{$0=="," || $0==";"}).map{String($0).trimmed}
            guard addresses.allSatisfy({ $0.count<255 && $0.match("^"+MIME.addrPattern+"$") != nil }) else{
                throw MailProblem("Use complete email addresses separated by commas.")
            }
            return addresses
        }
        let to=try list(draft.to),cc=try list(draft.cc),bcc=try list(draft.bcc)
        guard user.utf8.count<255,user.rangeOfCharacter(from:.controlCharacters)==nil,
              user.match("^"+MIME.addrPattern+"$") == user else{throw MailProblem("Check the selected sending address.")}
        sender=user
        var known=Set<String>()
        recipients=(to+cc+bcc).filter{known.insert($0.lowercased()).inserted}
        guard !recipients.isEmpty else{throw MailProblem("Add at least one recipient.")}
        guard draft.files.reduce(0,{$0+$1.bytes.count})<=14*1024*1024 else{throw MailProblem("Keep attachments under 14 MB in total.")}
        let boundary="BuddhaMail-"+UUID().uuidString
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
        try await wire.say("MAIL FROM:<\(outgoing.sender)>")
        do {try await expect([250])}
        catch {throw MailProblem("iCloud did not accept the From address. Check that this alias or custom domain is enabled in iCloud Mail.")}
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
    // A decision poll never shares a selected mailbox, timeout or failure with the Inbox.
    // Bound individual stalled reads without shortening large attachment transfers.
    func senderSession<T>(_ job: (IMAP) async throws -> T) async throws -> T {
        let wire = StreamWire(smtp:false, timeout:8)
        defer { wire.close() }
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            let sender = IMAP(wire)
            try await sender.authenticate(login, discover:false)
            try Task.checkCancellation()
            return try await job(sender)
        }, onCancel: { wire.close() })
    }
    func imap<T>(discover: Bool = true, cancelConnection: Bool = false, _ job: (IMAP) async throws -> T) async throws -> T {
        let wire=StreamWire(smtp:false)
        defer{wire.close()}
        return try await withTaskCancellationHandler(operation: {
            let session = IMAP(wire)
            try await session.authenticate(login, discover: discover)
            return try await job(session)
        }, onCancel: {
            if cancelConnection { wire.close() }
        })
    }
    func send(_ draft:Draft,aliases:[String]=[],submitted: (String)->Void = { _ in }) async throws -> Bool {
        let requested=draft.from?.trimmed ?? ""
        let allowed=[login.user]+aliases
        guard let sender=allowed.first(where:{$0.caseInsensitiveCompare(requested.isEmpty ? login.user:requested) == .orderedSame}) else {
            throw MailProblem("Choose an enabled sending address.")
        }
        let outgoing=try Outgoing(draft,from:sender)
        let wire=StreamWire(smtp:true)
        defer{wire.close()}
        try await SMTP(wire).submit(outgoing,login:login)
        submitted(outgoing.id)
        do{try await imap{try await $0.fileSent(outgoing)};return true}
        catch{return false}
    }
}

extension IMAP {
    static let zenFolder = "Buddha Mail Settings"
    static func zenRecord(_ value: ZenOptions) -> Data {
        let text = "From: Buddha Mail <settings@buddhamail.invalid>\r\nSubject: Mail preferences\r\nX-Buddha-Preferences: " + value.wire + "\r\n\r\nApp settings for your devices. No email content is stored here.\r\n"
        return Data(text.utf8)
    }
    func zenPreferences(_ outgoing: ZenOptions? = nil) async throws -> ZenOptions? {
        let folder = quote(Self.zenFolder)
        if let value=outgoing {
            guard ZenOptions(wire:value.wire) != nil else { throw MailProblem("Invalid Zen preferences.") }
            if !hasZenFolder {
                _ = try await command("CREATE " + folder,allowFailure:true)
            }
            let bytes=Self.zenRecord(value)
            _ = try await command("APPEND \(folder) (\\Draft \\Seen) {\(bytes.count)}",literal:bytes)
            return value
        }
        guard hasZenFolder else { return nil }
        let selected = try await command("EXAMINE " + folder)
        guard !selected.lines.contains(where: { $0.uppercased() == "* 0 EXISTS" }) else { return nil }
        let latest = try await command("FETCH * (FLAGS BODY.PEEK[]<0.512>)")
        guard let (flags,data)=latest.parts.last,flags.lowercased().contains("\\draft"),!flags.lowercased().contains("\\deleted"),
              let raw=MIME.split(data).0["x-buddha-preferences"],let value=ZenOptions(wire:raw.trimmed),
              Self.zenRecord(value)==data else { return nil }
        return value
    }
    func desk(_ message: Message, on: Bool) async throws {
        guard message.isInbox, message.uid>0, message.validity>0 else { throw MailProblem("Refresh Inbox first.") }
        let path=try sourcePath(message)
        _ = try await select(.inbox,write:true,expected:message.validity,expectedPath:path)
        func check() async throws -> Bool {
            let response=try await command("UID FETCH \(message.uid) (UID FLAGS)")
            guard let row=response.lines.first(where: { $0.match(#"\bUID (\d+)"#,1).flatMap(Int.init)==message.uid }),
                  !row.lowercased().contains("\\deleted"),row.match(#"\bFLAGS[ ]*\("#) != nil else {
                throw MailProblem("This message has moved. Refresh Inbox.")
            }
            return row.lowercased().match(#"\$buddhadesk(?=[ )])"#) != nil
        }
        if try await check() != on {
            _ = try await command("UID STORE \(message.uid) "+(on ? "+" : "-")+"FLAGS.SILENT ($BuddhaDesk)")
            guard try await check() == on else { throw MailProblem("iCloud did not confirm the hand-off. Please try again.") }
        }
    }
}
