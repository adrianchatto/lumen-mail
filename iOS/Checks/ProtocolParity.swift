import Foundation

private struct ProtocolCheck: Error {
    let failure:String
}

private func require(_ condition:Bool,_ label:String) throws {
    guard condition else{throw ProtocolCheck(failure:label)}
    print("PASS",label)
}

private final class ParityWire:MailWire {
    var lines:[String]
    var literals:[Data]
    var written=[String]()
    var secured=false
    init(_ lines:[String],literals:[Data]=[]){
        self.lines=lines
        self.literals=literals
    }
    func secure()throws{secured=true}
    func close(){}
    func line()async throws -> String {
        guard !lines.isEmpty else{throw ProtocolCheck(failure:"Unexpected read")}
        return lines.removeFirst()
    }
    func take(_ length:Int)async throws -> Data {
        guard literals.first?.count==length else{throw ProtocolCheck(failure:"Unexpected literal")}
        return literals.removeFirst()
    }
    func write(_ data:Data)async throws {
        let text=String(decoding:data,as:UTF8.self)
        guard secured || text.hasPrefix("EHLO ") || text=="STARTTLS\r\n" else{
            throw ProtocolCheck(failure:"Data transmitted before TLS")
        }
        written.append(text)
    }
}

@main struct ProtocolParity {
    private static func verifyDecisionWire() async throws {
        let account = "sample@icloud.com"
        let item = SenderDecision(domain: "example.org", decision: "allowed", ms: 1, id: SenderDecision.legacyID)
        let payload = item.wire(account: account)
        let literal = "{\(payload.count)}"
        let start = ["* OK [UIDVALIDITY 81] current", "A1 OK", "* SEARCH 7", "A2 OK"]
        let first = ParityWire(start + ["* 1 FETCH (BODY[]<0> \(literal)", " FLAGS (\\Draft) UID 7)", "A3 OK",
                                         "* OK [UIDVALIDITY 81] current", "A4 OK", "* SEARCH 7", "A5 OK",
                                         "* OK [UIDVALIDITY 88] changed", "A6 OK", "* SEARCH 7", "A7 OK",
                                         "* 1 FETCH (UID 7 FLAGS (\\Draft \\Seen) BODY[]<0> \(literal)", ")", "A8 OK"],
                               literals: [payload, payload])
        try first.secure()
        let imap = IMAP(first)
        let result = try await imap.readDecisionSnapshot(account: account, cached: nil, canCreate: true)
        try require(result.records[7] == item && first.written[0].contains("EXAMINE \"Buddha Mail Decisions\"") &&
                    first.written[1].contains("UID SEARCH UNDELETED DRAFT SMALLER 2048") &&
                    first.written[2].contains("BODY.PEEK[]<0.2048>"),
                    "Parse a decision with flags and UID after its literal using bounded, read-only IMAP")
        let cached = try await imap.readDecisionSnapshot(account: account, cached: result, canCreate: true)
        try require(cached.records[7] == item && first.written.count == 5, "Polling skips unchanged UIDs")
        let changed = try await imap.readDecisionSnapshot(account: account, cached: cached, canCreate: true)
        try require(changed.records[7] == item && first.written.count == 8, "Changing UIDVALIDITY forces a fresh read")
        for attributes in ["UID 7", "FLAGS (\\Draft)"] {
            let broken = ParityWire(start + ["* 1 FETCH (\(attributes) BODY[]<0> \(literal)", ")", "A3 OK"], literals: [payload])
            try broken.secure()
            let records = try? await IMAP(broken).readDecisions(account: account)
            try require(records == nil && broken.written.count == 3, "Incomplete FETCH metadata stops reconciliation before any stale upload")
        }
        for flags in ["\\Draft \\Deleted", "\\Seen"] {
            let unsafe = ParityWire(start + ["* 1 FETCH (UID 7 FLAGS (\(flags)) BODY[]<0> \(literal)", ")", "A3 OK"], literals: [payload])
            try unsafe.secure()
            let records = try await IMAP(unsafe).readDecisions(account: account)
            try require(records.isEmpty, "Ignore deleted and non-draft messages in the decision folder")
        }
        let wrongUID = ParityWire(["* OK [UIDVALIDITY 81]", "A1 OK", "* SEARCH 7 xyz", "A2 OK"])
        try wrongUID.secure()
        let malformed = try? await IMAP(wrongUID).readDecisions(account: account)
        try require(malformed == nil && wrongUID.written.count == 2, "A malformed SEARCH cannot trigger a stale upload")
        let retry = ParityWire(["A1 NO missing", "A2 OK", "A3 NO already exists", "* OK [UIDVALIDITY 12]", "A4 OK",
                                "* SEARCH", "A5 OK", "+ ready", "A6 OK"])
        try retry.secure()
        let writer = IMAP(retry)
        let empty = try await writer.readDecisions(account: account)
        try await writer.appendDecision(item, account: account)
        try require(empty.isEmpty && retry.written[2].contains("CREATE") && retry.written[3].contains("EXAMINE") &&
                    retry.written[5].contains("APPEND \"Buddha Mail Decisions\" (\\Draft \\Seen) \(literal)") &&
                    Data(retry.written[6].utf8) == payload,
                    "Concurrent creation recovers and writes one canonical draft with no SMTP delivery")
        let noChoices = ParityWire(["A1 NO missing", "A2 OK"])
        try noChoices.secure()
        _ = try await IMAP(noChoices).readDecisionSnapshot(account: account, cached: nil, canCreate: false)
        try require(noChoices.written.count == 2, "No remote folder is created before the first explicit decision")
        let inaccessible = ParityWire(["A1 NO denied", "* LIST () \"/\" \"Buddha Mail Decisions\"", "A2 OK"])
        try inaccessible.secure()
        let unavailable = try? await IMAP(inaccessible).readDecisions(account: account)
        try require(unavailable == nil && inaccessible.written.count == 2, "A denied folder cannot trigger an upload")
    }

    static func main() async throws {
        try await verifyDecisionWire()
        let login=Login(user:"test@icloud.com",password:"aaaa-bbbb-cccc-dddd")
        let message=Data("From: Test <test@example.test>\r\nX-Original-To: alias@example.test\r\nDelivered-To: test@icloud.com\r\nSubject: Older message\r\n\r\nHello".utf8)
        let inboxFirst = ParityWire(["* OK IMAP", "A1 OK", "* OK [UIDVALIDITY 8]", "A2 OK",
                                     "* SEARCH 12", "A3 OK",
                                     "* 1 FETCH (UID 12 FLAGS () RFC822.SIZE \(message.count) BODY[]<0> {\(message.count)}",
                                     ")", "A4 OK", "A5 NO folder listing unavailable"], literals: [message])
        let inboxSession = IMAP(inboxFirst)
        try await inboxSession.authenticate(login, discover: false)
        let downloaded = try await inboxSession.page(.inbox)
        try require(downloaded.rows.first?.uid == 12 && inboxFirst.written[0].contains("test@icloud.com"),
                    "Inbox signs in with the full address and downloads before folder discovery")
        let discovered: Void? = try? await inboxSession.discoverFolders()
        try require(discovered == nil && !downloaded.rows.isEmpty, "Folder-list failure leaves Inbox results usable")
        let rejected = ParityWire(["* OK IMAP", "A1 NO [AUTHENTICATIONFAILED]", "A2 NO [AUTHENTICATIONFAILED]"])
        var correctlyClassified = false
        do { try await IMAP(rejected).authenticate(login, discover: false) }
        catch InboxSyncError.signIn { correctlyClassified = true }
        try require(correctlyClassified, "Distinguish rejected credentials from a connection error")
        let throttled = ParityWire(["* OK IMAP", "A1 NO [LIMIT] too many attempts"])
        correctlyClassified = false
        do { try await IMAP(throttled).authenticate(login, discover: false) }
        catch InboxSyncError.throttled { correctlyClassified = true }
        try require(correctlyClassified && throttled.written.count == 1, "Throttling stops further sign-in attempts")
        let durable = "$LumenSnooze-v1-1700000000000-1900000000"
        let cleared = "$LumenSnooze-v1-1700000000001-0"
        let ordered = SharedSnooze.states(in: "* 1 FETCH (UID 12 FLAGS (\\Flagged \(cleared) \(durable)))")
        try require(ordered.count == 2 && ordered.last?.keyword == cleared && ordered.last?.wake == nil,
                    "Latest cancellation wins over an older shared snooze")
        guard let inboxMessage = downloaded.rows.first else { throw ProtocolCheck(failure: "Missing Inbox fixture") }
        let migrate = ParityWire(["* OK [UIDVALIDITY 8]", "A1 OK", "* 1 FETCH (UID 12 FLAGS (\(cleared)))", "A2 OK"])
        try migrate.secure()
        let shared = try await IMAP(migrate).setSnooze(inboxMessage, wake: Date().addingTimeInterval(3600), onlyIfUnset: true)
        try require(shared == cleared && migrate.written.count == 2, "Migration respects the other device’s cancellation")
        let server=ParityWire([
            "* OK IMAP","A1 OK","* CAPABILITY IMAP4REV1 MOVE UIDPLUS","A2 OK",
            "* LIST () \"/\" \"Buddha Mail Decisions\"",
            "* LIST (\\Noselect) \"/\" \"Parent\"",
            "* LIST () \"/\" \"Parent/Project &AOk-\"",
            "* LIST () \"/\" \"Team \\\"Notes\\\"\"",
            "* LIST (\\Archive) \"/\" \"My Archive\"","A3 OK",
            "* OK [UIDVALIDITY 42] identifier","A4 OK",
            "* SEARCH 12 600 999","A5 OK",
            "* SEARCH","A6 OK",
            "* 1 FETCH (UID 12 BODYSTRUCTURE (\"APPLICATION\" \"PDF\" (\"NAME\" \"=?UTF-8?Q?March_invoice.pdf?=\") NIL NIL \"BASE64\" 80 NIL (\"ATTACHMENT\" (\"FILENAME\" \"March invoice.pdf\"))))",
            "* 2 FETCH (UID 600 BODYSTRUCTURE (\"TEXT\" \"PLAIN\" NIL NIL NIL \"7BIT\" 20 2))","A7 OK",
            "* 1 FETCH (UID 12 FLAGS () RFC822.SIZE \(message.count) BODY[]<0> {\(message.count)}",")","A8 OK",
            "* OK [UIDVALIDITY 42] identifier","A9 OK",
            "* 1 FETCH (UID 12 FLAGS ())","A10 OK","A11 OK","A12 NO denied","A13 OK",
            "* OK [UIDVALIDITY 42] identifier","A14 OK","A15 OK"
        ],literals:[message])
        let imap=IMAP(server)
        try await imap.authenticate(login)
        try require(imap.folders==["Parent/Project &AOk-","Team \"Notes\""],"List filters unselectable and designated mailboxes")
        try require(IMAP.folderName(imap.folders[0])=="Parent/Project é","Modified UTF-7 display name")
        let matches=try await imap.search("invoice",folder:.inbox,serverFolder:imap.folders[0])
        guard let old=matches.first else{throw ProtocolCheck(failure:"Missing old attachment-name match")}
        try require(matches.count==1 && old.uid==12 && old.serverFolder==imap.folders[0],"Find older attachment names against server metadata")
        try require(old.deliveryAddress=="alias@example.test","Original receiving address survives preview and server search")
        try require(server.written[6].contains("BODYSTRUCTURE") && !server.written[6].contains("BODY.PEEK"),"Search filenames without downloading attachments")
        var refused=false
        do{try await imap.apply(old,target:.archive,markRead:true)}catch{refused=true}
        try require(refused && server.written[10].contains("+FLAGS.SILENT (\\Seen)") && server.written[12].contains("-FLAGS.SILENT (\\Seen)"),"A rejected archive restores unread state")
        try await imap.apply(old,target:nil,serverTarget:imap.folders[1])
        try require(server.written.last?.contains("UID MOVE 12 \"Team \\\"Notes\\\"\"")==true,"Custom destination is correctly quoted")
        let vanished=ParityWire(["* OK [UIDVALIDITY 42] identifier","A1 OK","A2 OK"])
        try vanished.secure()
        let changedMailbox=IMAP(vanished)
        changedMailbox.capabilities=["MOVE"]
        var missing=old
        missing.serverFolder=nil
        missing.sourceServerPath="INBOX"
        refused=false
        do{try await changedMailbox.apply(missing,target:.trash,verifyExists:true)}catch{refused=true}
        try require(refused && vanished.written.count==2,"A missing message is reported before MOVE")
        var archived=old
        archived.folder = .archive
        archived.serverFolder=nil
        archived.sourceServerPath="Prior Archive"
        let remapped=ParityWire([])
        let newMapping=IMAP(remapped)
        newMapping.names[.archive]="New Archive"
        newMapping.capabilities=["MOVE"]
        refused=false
        do{try await newMapping.apply(archived,target:.trash,verifyExists:true)}catch{refused=true}
        try require(refused && remapped.written.isEmpty,"Changed built-in UID namespace is rejected before any write")
        let disconnected=ParityWire(["* OK [UIDVALIDITY 42] identifier","A1 OK","* 1 FETCH (UID 12 FLAGS ())","A2 OK","A3 OK"])
        try disconnected.secure()
        let unstable=IMAP(disconnected)
        unstable.capabilities=["MOVE"]
        var uncertain=false
        do{try await unstable.apply(missing,target:.archive,markRead:true)}catch is UncertainMailMutation{uncertain=true}
        try require(uncertain && disconnected.written.count==4 && disconnected.written.last?.contains("UID MOVE 12")==true,
                    "A lost MOVE response is reported as uncertain without a second transfer")
        let copied=ParityWire(["* OK [UIDVALIDITY 42] identifier","A1 OK","A2 OK","A3 NO denied","A4 OK"])
        try copied.secure()
        let legacy=IMAP(copied)
        legacy.capabilities=["UIDPLUS"]
        uncertain=false
        do{try await legacy.apply(missing,target:.trash)}catch is UncertainMailMutation{uncertain=true}
        try require(uncertain && copied.written.count==4 && copied.written.last?.contains("-FLAGS.SILENT (\\Deleted)")==true,
                    "Known copy and failed removal are reported without repeating COPY")

        let partialWire=ParityWire([
            "* OK IMAP","A1 OK","* CAPABILITY IMAP4REV1","A2 OK",
            "* LIST () \"/\" \"Gone\"","A3 OK",
            "* OK [UIDVALIDITY 42] identifier","A4 OK","* SEARCH 12","A5 OK",
            "A6 NO [BADCHARSET (US-ASCII)] unavailable",
            "* 1 FETCH (UID 12 BODYSTRUCTURE (\"APPLICATION\" \"PDF\" (\"NAME\" \"=?UTF-8?Q?caf=C3=A9.pdf?=\") NIL NIL \"BASE64\" 80))","A7 OK",
            "* 1 FETCH (UID 12 FLAGS () RFC822.SIZE \(message.count) BODY[]<0> {\(message.count)}",")","A8 OK",
            "A9 NO folder disappeared"
        ],literals:[message])
        let partialIMAP=IMAP(partialWire)
        try await partialIMAP.authenticate(login)
        let partial=try await partialIMAP.searchResults("café")
        try require(partial.partial && partial.rows.first?.uid==12 && partial.rows.first?.sourceServerPath=="INBOX",
                    "Search preserves attachment hits when a charset and another folder fail")

        var draft=Draft(to:"receiver@example.test",subject:"Hello")
        let from="alias@example.test"
        let outgoing=try Outgoing(draft,from:from)
        let smtp=ParityWire(["220 hello","250 STARTTLS","220 ready","250 AUTH PLAIN","235 auth","250 from","250 to","354 data","250 delivered"])
        try await SMTP(smtp).submit(outgoing,login:login)
        let auth=Data(("\0"+login.user+"\0"+login.password).utf8).base64EncodedString()
        try require(smtp.written.contains("AUTH PLAIN "+auth+"\r\n") && smtp.written.contains("MAIL FROM:<"+from+">\r\n"),"Alias sets SMTP envelope sender while sign-in uses primary account")
        try require(String(decoding:outgoing.data,as:UTF8.self).contains("From: "+from+"\r\n"),"Alias sets From header")
        draft.from=from
        refused=false
        do{_=try await MailClient(login:login).send(draft)}catch let error as MailProblem{
            refused=error.errorDescription=="Choose an enabled sending address."
        }
        try require(refused,"A sender outside the account's enabled aliases is refused")
    }
}
