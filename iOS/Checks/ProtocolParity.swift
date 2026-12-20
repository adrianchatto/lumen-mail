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
    var senderFolderSelected=false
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
        if text.contains(" EXAMINE ") || text.contains(" SELECT ") {
            senderFolderSelected = text.contains("Buddha Mail Decisions")
        }
        if senderFolderSelected && text.contains(" UID SEARCH ") && text.contains(" SMALLER ") {
            throw ProtocolCheck(failure:"Sender decisions must not use iCloud's unreliable size search")
        }
        written.append(text)
    }
}

@main struct ProtocolParity {
    private static func expectDecisionIssue(_ issue: SenderSyncIssue, _ action: () async throws -> Void) async throws {
        do {
            try await action()
            throw ProtocolCheck(failure:"Sender sync unexpectedly succeeded")
        } catch let failure as SenderSyncIssue {
            guard failure == issue, !failure.userMessage.isEmpty else {
                throw ProtocolCheck(failure:"Sender sync reported \(failure) instead of \(issue)")
            }
        }
    }

    private static func verifyDecisionWire() async throws {
        let account = "sample@icloud.com"
        let item = SenderDecision(domain: "example.org", decision: "allowed", ms: 1, id: SenderDecision.legacyID)
        let payload = item.wire(account: account)
        let literal = "{\(payload.count)}"
        let start = ["A1 ok [uidvalidity 81]", "* search 7", "A2 OK"]
        let first = ParityWire(start + ["* 1 FETCH (BODY[]<0> \(literal)", " flags (\\draft) uid 7)", "A3 OK",
                                         "* OK [UIDVALIDITY 81] current", "A4 OK", "* SEARCH 7", "A5 OK",
                                         "* 1 FETCH (UID 7 FLAGS (\\Draft))", "A6 OK",
                                         "* OK [UIDVALIDITY 88] changed", "A7 OK", "* SEARCH 7", "A8 OK",
                                         "* 1 FETCH (UID 7 FLAGS (\\Draft \\Seen) BODY[]<0> \(literal)", ")", "A9 OK"],
                               literals: [payload, payload])
        try first.secure()
        let imap = IMAP(first)
        let result = try await imap.readDecisionSnapshot(account: account, cached: nil, canCreate: true)
        try require(result.records[7] == item && first.written[0].contains("EXAMINE \"Buddha Mail Decisions\"") &&
                    first.written[1] == "A2 UID SEARCH ALL\r\n" &&
                    first.written[2].contains("BODY.PEEK[]<0.2048>"),
                    "Parse tagged UIDVALIDITY and case-insensitive flags/UID after a bounded read-only literal")
        let cached = try await imap.readDecisionSnapshot(account: account, cached: result, canCreate: true)
        try require(cached.records[7] == item && first.written.last == "A6 UID FETCH 7 (UID FLAGS)\r\n",
                    "Polling verifies flags without downloading unchanged bodies")
        let changed = try await imap.readDecisionSnapshot(account: account, cached: cached, canCreate: true)
        try require(changed.records[7] == item && first.written.count == 9, "Changing UIDVALIDITY forces a fresh read")

        let removed = ParityWire(start + ["A3 OK", "* SEARCH", "A4 OK"])
        try removed.secure()
        let raced = try await IMAP(removed).readDecisions(account: account)
        try require(raced.isEmpty && removed.written[3].contains("UID SEARCH"),
                    "A UID removed between SEARCH and FETCH is reconciled once")
        let incomplete = ParityWire(start + ["* 1 FETCH (UID 7 BODY[]<0> \(literal)", ")", "A3 OK",
                                            "* SEARCH 7", "A4 OK", "A5 OK"], literals: [payload])
        try incomplete.secure()
        try await expectDecisionIssue(.read) { _ = try await IMAP(incomplete).readDecisions(account: account) }
        try require(incomplete.written.count == 5, "Still-incomplete FETCH blocks reconciliation after one retry")

        let fallbackFixtures: [(String, Data)] = [
            ("\\Draft", payload), ("\\Seen", payload), ("\\Draft \\Deleted", payload),
            ("\\Draft", item.wire(account: "other@icloud.com")),
            ("\\Draft", Data("Received: by gateway\r\n".utf8) + payload)
        ]
        for (flags, data) in fallbackFixtures {
            let fallback = ParityWire(["A1 OK [UIDVALIDITY 81]", "A2 BAD unsupported", "* SEARCH 7", "A3 OK",
                                       "* 1 FETCH (UID 7 FLAGS (\(flags)) BODY[]<0> {\(data.count)}", ")", "A4 OK"], literals: [data])
            try fallback.secure()
            let records = try await IMAP(fallback).readDecisions(account: account)
            let accepted = flags == "\\Draft" && data == payload
            try require(records == (accepted ? [item] : []) && fallback.written[2] == "A3 UID SEARCH UNDELETED\r\n",
                        "Fallback search still requires Draft, no Deleted flag and canonical bytes for this account")
        }
        let noLongerDraft = ParityWire(["A1 OK [UIDVALIDITY 81]", "A2 BAD unsupported", "* SEARCH 7", "A3 OK",
                                             "* 1 FETCH (UID 7 FLAGS (\\Seen))", "A4 OK"])
        try noLongerDraft.secure()
        let rechecked = try await IMAP(noLongerDraft).readDecisionSnapshot(account: account, cached: result, canCreate: true)
        try require(rechecked.records.isEmpty && noLongerDraft.written.last == "A4 UID FETCH 7 (UID FLAGS)\r\n",
                    "UID inventory rechecks cached Draft flags without fetching the same body again")
        let silentSearch = ParityWire(["A1 OK [UIDVALIDITY 81]", "A2 OK", "* SEARCH", "A3 OK"])
        try silentSearch.secure()
        let emptySearch = try await IMAP(silentSearch).readDecisions(account: account)
        try require(emptySearch.isEmpty && silentSearch.written.count == 3,
                    "Tagged OK without a SEARCH line falls back instead of silently dropping choices")
        let wrongUID = ParityWire(["A1 OK [UIDVALIDITY 81]", "* SEARCH 7 xyz", "A2 OK"])
        try wrongUID.secure()
        try await expectDecisionIssue(.list) { _ = try await IMAP(wrongUID).readDecisions(account: account) }
        try require(wrongUID.written.count == 2, "A malformed SEARCH cannot trigger a stale upload")

        let retry = ParityWire(["A1 NO missing", "A2 OK", "A3 NO already exists", "* 0 EXISTS", "A4 OK [UIDVALIDITY 12]",
                                "* 0 EXISTS", "* OK [PERMANENTFLAGS (\\Draft \\Seen \\*)]", "A5 OK [UIDVALIDITY 12]",
                                "+ ready", "A6 OK [appenduid 12 90]",
                                "* 1 FETCH (UID 90 FLAGS (\\Draft \\Seen) BODY[]<0> \(literal)", ")", "A7 OK"], literals: [payload])
        try retry.secure()
        let writer = IMAP(retry)
        let empty = try await writer.readDecisions(account: account)
        try await writer.appendDecision(item, account: account)
        try require(empty.isEmpty && retry.written[2].contains("CREATE") && retry.written[3].contains("EXAMINE") &&
                    retry.written[4] == "A5 SELECT \"Buddha Mail Decisions\"\r\n" &&
                    retry.written[5] == "A6 APPEND \"Buddha Mail Decisions\" (\\Draft \\Seen) \(literal)\r\n" &&
                    Data(retry.written[6].utf8) == payload && retry.written[7] == "\r\n" &&
                    retry.written[8].contains("UID FETCH 90"),
                    "Concurrent creation and empty folder fast path write a counted literal and confirm APPENDUID")
        let noChoices = ParityWire(["A1 NO missing", "A2 OK"])
        try noChoices.secure()
        _ = try await IMAP(noChoices).readDecisionSnapshot(account: account, cached: nil, canCreate: false)
        try require(noChoices.written.count == 2, "No remote folder is created before the first explicit decision")
        let appeared = ["A1 NO missing", "* list () \"/\" \"Buddha Mail Decisions\"", "A2 OK"]
        let racedListing = ParityWire(appeared + ["* 0 EXISTS", "A3 OK [UIDVALIDITY 12]"])
        try racedListing.secure()
        _ = try await IMAP(racedListing).readDecisions(account: account)
        try require(racedListing.written.count == 3 && racedListing.written.last?.contains("EXAMINE") == true,
                    "A folder that appears during LIST is reopened without CREATE")
        let inaccessible = ParityWire(appeared + ["A3 NO denied"])
        try inaccessible.secure()
        try await expectDecisionIssue(.open) { _ = try await IMAP(inaccessible).readDecisions(account: account) }
        try require(inaccessible.written.count == 3, "A denied folder cannot trigger an upload")

        try await verifyDecisionWrites(account: account, item: item, payload: payload)
    }

    private static func verifyDecisionWrites(account: String, item: SenderDecision, payload: Data) async throws {
        let literal = "{\(payload.count)}"
        let lost = ParityWire(["* 0 EXISTS", "A1 OK [UIDVALIDITY 12]", "+ ready"])
        try lost.secure()
        try await expectDecisionIssue(.confirm) { try await IMAP(lost).appendDecision(item, account: account) }
        let recovered = ParityWire(["* 1 EXISTS", "A1 OK [UIDVALIDITY 12]", "* SEARCH 90", "A2 OK",
                                   "* 1 FETCH (UID 90 FLAGS (\\Draft) BODY[]<0> \(literal)", ")", "A3 OK"], literals: [payload])
        try recovered.secure()
        try await IMAP(recovered).appendDecision(item, account: account)
        try require(lost.written.filter { $0.contains(" APPEND ") }.count == 1 &&
                    recovered.written.count == 3 && recovered.written[1].contains("HEADER Message-ID"),
                    "A lost APPEND reply is recovered by exact bytes without replay")

        let falseEmpty = ParityWire(["* 1 EXISTS", "A1 OK [UIDVALIDITY 12]", "* SEARCH", "A2 OK",
                                     "* SEARCH 90", "A3 OK",
                                     "* 1 FETCH (UID 90 FLAGS (\\Draft) BODY[]<0> \(literal)", ")", "A4 OK"], literals: [payload])
        try falseEmpty.secure()
        try await IMAP(falseEmpty).appendDecision(item, account: account)
        try require(falseEmpty.written.contains("A3 UID SEARCH ALL\r\n") &&
                    !falseEmpty.written.contains { $0.contains(" APPEND ") || $0.contains(" SMALLER ") },
                    "A false-empty header search uses the actual inventory and cannot duplicate a draft")

        let allFalseEmpty = ParityWire(["* 15 EXISTS", "A1 OK [UIDVALIDITY 12]", "* SEARCH", "A2 OK",
                                        "* SEARCH", "A3 OK", "* SEARCH", "A4 OK"])
        try allFalseEmpty.secure()
        try await expectDecisionIssue(.confirm) { try await IMAP(allFalseEmpty).appendDecision(item, account: account) }
        try require(allFalseEmpty.written.count == 4 && !allFalseEmpty.written.contains { $0.contains(" APPEND ") },
                    "All search variants returning zero in a nonempty folder cannot authorize an upload")

        let stored = (1...15).map {
            SenderDecision(domain: "synthetic-\($0).example.org", decision: "allowed", ms: 1, id: SenderDecision.legacyID)
        }
        let storedData = stored.map { $0.wire(account: account) + Data("\r\n".utf8) }
        let list = "* SEARCH " + (1...15).map(String.init).joined(separator: " ")
        let rows = storedData.enumerated().flatMap { offset, data in
            ["* \(offset + 1) FETCH (UID \(offset + 1) FLAGS (\\Draft) BODY[]<0> {\(data.count)}", ")"]
        }
        let fifteen = ParityWire(["* 15 EXISTS", "A1 OK [UIDVALIDITY 12]", list, "A2 OK"] + rows + ["A3 OK"],
                                 literals: storedData)
        try fifteen.secure()
        let received = try await IMAP(fifteen).readDecisions(account: account)
        try require(received == stored && fifteen.written[1] == "A2 UID SEARCH ALL\r\n" &&
                    fifteen.written[2].contains("BODY.PEEK[]<0.2048>"),
                    "Fifteen stored choices are discovered without any size predicate and validated with bounded reads")

        let cloudBytes = payload + Data("\r\n".utf8)
        let cloudAck = ParityWire(["* 0 EXISTS", "A1 OK [UIDVALIDITY 12]", "+ ready", "A2 OK [APPENDUID 12 90]",
                                  "* 1 FETCH (UID 90 FLAGS (\\Draft \\Seen) BODY[]<0> {\(cloudBytes.count)}", ")", "A3 OK"], literals: [cloudBytes])
        try cloudAck.secure()
        try await IMAP(cloudAck).appendDecision(item, account: account)
        try require(cloudAck.written.filter { $0.contains(" APPEND ") }.count == 1, "A saved iCloud draft with one added CRLF verifies without resubmission")
        for bad in [cloudBytes + Data("\r\n".utf8), Data("Received: external\r\n".utf8) + cloudBytes,
                    item.wire(account: "other@icloud.com") + Data("\r\n".utf8)] {
            let altered = ParityWire(["A1 OK [UIDVALIDITY 81]", "* SEARCH 7", "A2 OK", "* 1 FETCH (UID 7 FLAGS (\\Draft) BODY[]<0> {\(bad.count)}", ")", "A3 OK"], literals: [bad])
            try altered.secure()
            let rejected = try await IMAP(altered).readDecisions(account: account)
            try require(rejected.isEmpty, "Extra blank lines, relayed messages and other accounts remain invalid")
        }

        let rewritten = Data("Received: external\r\n".utf8) + cloudBytes
        let conflict = ParityWire(["* 1 EXISTS", "A1 OK [UIDVALIDITY 12]", "* SEARCH 90", "A2 OK",
                                  "* 1 FETCH (UID 90 FLAGS (\\Draft) BODY[]<0> {\(rewritten.count)}", ")", "A3 OK"], literals:[rewritten])
        try conflict.secure()
        try await expectDecisionIssue(.confirm) { try await IMAP(conflict).appendDecision(item,account:account) }
        try require(!conflict.written.contains { $0.contains(" APPEND ") }, "Conflicting headers never authorize a duplicate upload")
        let stripped = ParityWire(["* 0 EXISTS", "A1 OK [UIDVALIDITY 12]", "+ ready", "A2 OK [APPENDUID 12 90]",
                                   "* 1 FETCH (UID 90 FLAGS (\\Seen) BODY[]<0> \(literal)", ")", "A3 OK"], literals: [payload])
        try stripped.secure()
        try await expectDecisionIssue(.flags) { try await IMAP(stripped).appendDecision(item, account: account) }
        let strippedRetry = ParityWire(["A1 OK [UIDVALIDITY 12]", "* SEARCH 90", "A2 OK",
                                        "* 1 FETCH (UID 90 FLAGS (\\Seen) BODY[]<0> \(literal)", ")", "A3 OK"], literals: [payload])
        try strippedRetry.secure()
        try await expectDecisionIssue(.flags) { try await IMAP(strippedRetry).appendDecision(item, account: account) }
        try require(!strippedRetry.written.contains { $0.contains(" APPEND ") || $0.contains(" UID STORE ") },
                    "A stripped Draft flag is diagnosed without appending or changing an existing message")

        let rejected = ParityWire(["* 0 EXISTS", "A1 OK [UIDVALIDITY 12]", "A2 NO [OVERQUOTA]"])
        try rejected.secure()
        try await expectDecisionIssue(.save) { try await IMAP(rejected).appendDecision(item, account: account) }
        let noDraft = ParityWire(["* OK [PERMANENTFLAGS (\\Seen)]", "A1 OK [UIDVALIDITY 12]"])
        try noDraft.secure()
        try await expectDecisionIssue(.flags) { try await IMAP(noDraft).appendDecision(item, account: account) }
        let readOnly = ParityWire(["* OK [UIDVALIDITY 12]", "A1 OK [READ-ONLY]"])
        try readOnly.secure()
        try await expectDecisionIssue(.save) { try await IMAP(readOnly).appendDecision(item, account: account) }
        try require(rejected.written.count == 2 && noDraft.written.count == 1 && readOnly.written.count == 1,
                    "Save diagnostics distinguish rejected writes from unsupported flags and read-only mailboxes")

        let absent = ParityWire(["* 0 EXISTS", "A1 OK [UIDVALIDITY 12]", "+ ready", "A2 OK",
                                 "* SEARCH", "A3 OK", "* SEARCH", "A4 OK"])
        try absent.secure()
        try await expectDecisionIssue(.confirm) { try await IMAP(absent).appendDecision(item, account: account) }
        try require(absent.written.filter { $0.contains(" APPEND ") }.count == 1,
                    "A tagged APPEND with no discoverable record never reports success or blindly repeats")

        let next = SenderDecision(domain: "other.example.org", decision: "declined", ms: 1, id: SenderDecision.legacyID)
        let nextPayload = next.wire(account: account)
        let batch = ParityWire(["* 0 EXISTS", "* OK [UIDNEXT 90]", "A1 OK [UIDVALIDITY 12]", "+ ready", "A2 OK",
                                "A3 BAD unsupported", "* SEARCH 90", "A4 OK",
                                "* 1 FETCH (UID 90 FLAGS (\\Draft) BODY[]<0> \(literal)", ")", "A5 OK",
                                "+ ready", "A6 OK", "* SEARCH 91", "A7 OK",
                                "* 2 FETCH (UID 91 FLAGS (\\Draft) BODY[]<0> {\(nextPayload.count)}", ")", "A8 OK"],
                               literals: [payload, nextPayload])
        try batch.secure()
        try await IMAP(batch).appendDecisions([item, next], account: account)
        try require(batch.written.filter { $0.contains(" SELECT ") }.count == 1 &&
                    batch.written.filter { $0.contains("HEADER Message-ID") }.count == 1 &&
                    batch.written.contains("A4 UID SEARCH UID 90:4294967295\r\n") &&
                    batch.written.contains("A7 UID SEARCH UID 91:4294967295\r\n"),
                    "Without APPENDUID or HEADER search, an empty batch confirms new UIDs without a full rescan")
    }

    private static func archiveSession(_ wire: ParityWire, capabilities: Set<String> = ["MOVE", "UIDPLUS"]) throws -> IMAP {
        try wire.secure()
        let session = IMAP(wire)
        session.names[.inbox] = "INBOX"
        session.names[.archive] = "iCloud Archive"
        session.capabilities = capabilities
        return session
    }

    private static func verifyArchiveWire() async throws {
        let item = IMAP.ArchiveItem(uid: 12, uidValidity: 42, sourceServerPath: "INBOX",
                                    messageID: "<original@example.test>", markRead: true)
        let second = IMAP.ArchiveItem(uid: 15, uidValidity: 42, sourceServerPath: "INBOX",
                                      messageID: nil, markRead: true)
        let selected = ["* OK [UIDVALIDITY 42]", "A1 OK [READ-WRITE]"]
        let source = ["* 1 FETCH (UID 12 FLAGS ())", "A2 OK"]
        let moved = ParityWire([
            "* OK IMAP", "A1 OK", "* CAPABILITY IMAP4rev1 MOVE UIDPLUS", "A2 OK",
            "* LIST () \"/\" \"INBOX\"", "* LIST (\\Archive) \"/\" \"iCloud Archive\"", "A3 OK",
            "* OK [UIDVALIDITY 42]", "A4 OK [READ-WRITE]",
            "* 1 FETCH (UID 12 FLAGS ())", "A5 OK", "A6 OK",
            "* OK [COPYUID 77 12 91]", "A7 OK",
            "* 2 FETCH (FLAGS (\\Seen) UID 15)", "A8 OK", "A9 OK [COPYUID 77 15 92]"
        ])
        let imap = IMAP(moved)
        try await imap.authenticate(Login(user: "test@icloud.com", password: "aaaa-bbbb-cccc-dddd"))
        let batch = try await imap.beginArchiveBatch()
        let first = try await batch.move(item)
        let next = try await batch.move(second)
        try require(first == .archived && next == .archived && batch.archiveServerPath == "iCloud Archive" &&
                    Array(moved.written.suffix(6)) == [
                        "A4 SELECT \"INBOX\"\r\n", "A5 UID FETCH 12 (UID FLAGS)\r\n",
                        "A6 UID STORE 12 +FLAGS.SILENT (\\Seen)\r\n", "A7 UID MOVE 12 \"iCloud Archive\"\r\n",
                        "A8 UID FETCH 15 (UID FLAGS)\r\n", "A9 UID MOVE 15 \"iCloud Archive\"\r\n"
                    ], "Archive batch uses one discovered Inbox selection and moves only the requested UIDs")

        let wrongPath = IMAP.ArchiveItem(uid: 12, uidValidity: 42, sourceServerPath: "Former Inbox",
                                         messageID: item.messageID, markRead: true)
        let invalid = ParityWire(["* OK [UIDVALIDITY 43]", "A1 OK"])
        let invalidBatch = try await archiveSession(invalid).beginArchiveBatch()
        let pathResult = try await invalidBatch.move(wrongPath)
        let validityResult = try await invalidBatch.move(item)
        try require(pathResult == .reviewRequired && validityResult == .reviewRequired && invalid.written.count == 1,
                    "Source path and UID validity are checked before changing read flags or moving")

        for rows in [["A2 OK"], ["* 1 FETCH (UID 12)", "A2 OK"],
                     ["* 1 FETCH (UID 12 FLAGS (\\Deleted))", "A2 OK"],
                     ["* 1 FETCH (FLAGS ())", "A2 OK"]] {
            let vanished = ParityWire(selected + rows)
            let vanishedBatch = try await archiveSession(vanished).beginArchiveBatch()
            let status = try await vanishedBatch.move(item)
            try require(status == .reviewRequired && vanished.written.count == 2,
                        "Missing, incomplete and deleted source rows cannot trigger a mutation")
        }

        let readOnly = ParityWire(["* OK [UIDVALIDITY 42]", "A1 OK [READ-ONLY]"])
        let readOnlyBatch = try await archiveSession(readOnly).beginArchiveBatch()
        guard case .rejected = try await readOnlyBatch.move(item) else {
            throw ProtocolCheck(failure: "Read-only Inbox must reject the archive")
        }
        try require(readOnly.written.count == 1, "Read-only Inbox stops before any flag update")

        let noSupport = ParityWire([])
        let unsupported = try await archiveSession(noSupport, capabilities: []).beginArchiveBatch()
        guard case .rejected = try await unsupported.move(item) else {
            throw ProtocolCheck(failure: "Missing MOVE and UIDPLUS must reject the archive")
        }
        try require(noSupport.written.isEmpty, "Server without MOVE or UIDPLUS is left untouched")

        let disconnected = ParityWire(selected + source + ["A3 OK"])
        let disconnectBatch = try await archiveSession(disconnected).beginArchiveBatch()
        var uncertain = false
        do { _ = try await disconnectBatch.move(item) }
        catch is UncertainMailMutation { uncertain = true }
        try require(uncertain && disconnected.written.count == 4 && disconnected.written.last?.contains("UID MOVE 12") == true,
                    "Lost MOVE leaves an uncertain outcome without a second transfer")

        let newInbox = ["* OK [UIDVALIDITY 42]", "A1 OK [READ-ONLY]"]
        let newArchive = ["* OK [UIDVALIDITY 77]", "A3 OK [READ-ONLY]"]
        let header = Data("Message-ID: <original@example.test>\r\n\r\n".utf8)
        let fetched = ["* 1 FETCH (BODY[HEADER.FIELDS (MESSAGE-ID)]<0> {\(header.count)}",
                       " FLAGS (\\Seen) UID 91)", "A5 OK"]
        let search = ["* SEARCH 91", "A4 OK"]
        let reconciled = ParityWire(newInbox + ["A2 OK"] + newArchive + search + fetched, literals: [header])
        let reconnect = try await archiveSession(reconciled).beginArchiveBatch()
        let archived = try await reconnect.verify(item, expectedArchivePath: "iCloud Archive")
        try require(archived == .archived && reconciled.written == [
            "A1 EXAMINE \"INBOX\"\r\n", "A2 UID FETCH 12 (UID FLAGS)\r\n", "A3 EXAMINE \"iCloud Archive\"\r\n",
            "A4 UID SEARCH HEADER Message-ID \"<original@example.test>\"\r\n",
            "A5 UID FETCH 91 (UID FLAGS BODY.PEEK[HEADER.FIELDS (MESSAGE-ID)]<0.2048>)\r\n"
        ], "Reconnecting recognizes a completed move using bounded, read-only Message-ID checks")

        let ambiguous = ParityWire(newInbox + source + newArchive + search + fetched, literals: [header])
        let ambiguousBatch = try await archiveSession(ambiguous).beginArchiveBatch()
        let both = try await ambiguousBatch.verify(item)
        try require(both == .reviewRequired && !ambiguous.written.contains { $0.contains(" MOVE ") || $0.contains(" STORE ") },
                    "An Inbox original and matching Archive copy require review without replay")

        let substringHeader = Data("Message-ID: <prefix-original@example.test>\r\n\r\n".utf8)
        let substringMatch = ["* 1 FETCH (UID 91 FLAGS (\\Seen) BODY[HEADER.FIELDS (MESSAGE-ID)]<0> {\(substringHeader.count)}",
                              ")", "A5 OK"]
        let substring = ParityWire(newInbox + source + newArchive + search + substringMatch, literals: [substringHeader])
        let substringBatch = try await archiveSession(substring).beginArchiveBatch()
        let retry = try await substringBatch.verify(item)
        try require(retry == .safeToRetry && substring.written.count == 5,
                    "A substring match cannot be confused with the exact Message-ID on recovery")

        let incomplete = ParityWire(newInbox + source + newArchive + ["A4 OK"])
        let incompleteBatch = try await archiveSession(incomplete).beginArchiveBatch()
        let unreadable = try await incompleteBatch.verify(item)
        try require(unreadable == .reviewRequired && incomplete.written.count == 4,
                    "A missing SEARCH response cannot prove the earlier move was never applied")

        let remapped = ParityWire([])
        let remappedBatch = try await archiveSession(remapped).beginArchiveBatch()
        let wrongArchive = try await remappedBatch.verify(item, expectedArchivePath: "Old Archive")
        let noMessageID = try await remappedBatch.verify(second)
        try require(wrongArchive == .reviewRequired && noMessageID == .reviewRequired && remapped.written.isEmpty,
                    "A remapped Archive or missing Message-ID cannot authorize an uncertain retry")

        let legacyItem = IMAP.ArchiveItem(uid: 12, uidValidity: 42, sourceServerPath: "INBOX",
                                          messageID: item.messageID, markRead: false)
        let legacy = ParityWire(selected + source + ["A3 OK [COPYUID 77 12 91]", "A4 OK", "A5 OK"])
        let legacyBatch = try await archiveSession(legacy, capabilities: ["UIDPLUS"]).beginArchiveBatch()
        let copied = try await legacyBatch.move(legacyItem)
        try require(copied == .archived && Array(legacy.written.suffix(3)) == [
            "A3 UID COPY 12 \"iCloud Archive\"\r\n", "A4 UID STORE 12 +FLAGS.SILENT (\\Deleted)\r\n", "A5 UID EXPUNGE 12\r\n"
        ], "UIDPLUS fallback expunges only the original proven to have been copied")
        let missingCopyUID = ParityWire(selected + source + ["A3 OK"])
        let missingCopyBatch = try await archiveSession(missingCopyUID, capabilities: ["UIDPLUS"]).beginArchiveBatch()
        let noCopyProof = try await missingCopyBatch.move(legacyItem)
        try require(noCopyProof == .reviewRequired && missingCopyUID.written.count == 3,
                    "An unproven copy never deletes the original")

        let noGlobalExpunge = ParityWire(selected + source + ["A3 OK [COPYUID 77 12 91]", "A4 OK", "A5 NO", "A6 OK"])
        let removalFailed = try await archiveSession(noGlobalExpunge, capabilities: ["UIDPLUS"]).beginArchiveBatch()
        uncertain = false
        do { _ = try await removalFailed.move(legacyItem) }
        catch is UncertainMailMutation { uncertain = true }
        try require(uncertain && noGlobalExpunge.written.last == "A6 UID STORE 12 -FLAGS.SILENT (\\Deleted)\r\n" &&
                    !noGlobalExpunge.written.contains { $0.hasSuffix(" EXPUNGE\r\n") },
                    "Failed UID expunge restores Inbox visibility without a global expunge")

        let taggedOnly = ParityWire(selected + source + ["A3 OK", "A4 OK", "A5 OK"] +
                                    ["* OK [UIDVALIDITY 77]", "A6 OK", "* SEARCH 91", "A7 OK",
                                     "* 1 FETCH (BODY[HEADER.FIELDS (MESSAGE-ID)]<0> {\(header.count)}",
                                     " FLAGS (\\Seen) UID 91)", "A8 OK"], literals: [header])
        let taggedOnlyBatch = try await archiveSession(taggedOnly).beginArchiveBatch()
        let taggedOnlyResult = try await taggedOnlyBatch.move(item)
        try require(taggedOnlyResult == .archived && taggedOnly.written.filter { $0.contains(" UID MOVE ") }.count == 1,
                    "A tagged MOVE without COPYUID verifies the destination without repeating the move")

        let rejectedCopy = ParityWire(selected + source + ["A3 OK", "A4 NO denied", "A5 OK"])
        let rejectedBatch = try await archiveSession(rejectedCopy, capabilities: ["UIDPLUS"]).beginArchiveBatch()
        guard case .rejected = try await rejectedBatch.move(item) else {
            throw ProtocolCheck(failure: "A definitive COPY rejection must be reported")
        }
        try require(rejectedCopy.written.last == "A5 UID STORE 12 -FLAGS.SILENT (\\Seen)\r\n",
                    "A definitive COPY rejection restores a read flag changed by this attempt")
    }

    static func main() async throws {
        try await verifyDecisionWire()
        try await verifyArchiveWire()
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

        let archiveCandidates = (1...80).map(String.init).joined(separator: " ")
        let archivePreviews = (46...80).map(String.init).joined(separator: ",")
        let archiveWire = ParityWire([
            "* OK [UIDVALIDITY 123] archive", "A1 OK",
            "+ send literal", "* SEARCH \(archiveCandidates)", "A2 OK",
            "* 1 FETCH (UID 79 FLAGS (\\Seen) RFC822.SIZE \(message.count + 10) BODY[]<0> {\(message.count)}", ")", "A3 OK",
            "* OK [UIDVALIDITY 123] archive", "A4 OK",
            "* 1 FETCH (UID 79 FLAGS (\\Seen) RFC822.SIZE \(message.count) BODY[] {\(message.count)}", ")", "A5 OK"
        ], literals: [message, message])
        try archiveWire.secure()
        let archiveIMAP = IMAP(archiveWire)
        archiveIMAP.names[.archive] = "My Archive"
        let archiveSearch = try await archiveIMAP.searchArchive("café")
        guard let archivedMatch = archiveSearch.rows.first else {
            throw ProtocolCheck(failure: "Missing Archive search preview")
        }
        try require(archiveSearch.partial && archivedMatch.partial && archivedMatch.read
                    && archivedMatch.folder == .archive && archivedMatch.sourceServerPath == "My Archive",
                    "Archive search retains source, read state and successful previews when a partial fetch occurs")
        let openedArchiveMatch = try await archiveIMAP.open(archivedMatch)
        try require(!openedArchiveMatch.partial && openedArchiveMatch.id == archivedMatch.id
                    && archiveWire.written.map(\.trimmed) == [
                        #"A1 EXAMINE "My Archive""#,
                        "A2 UID SEARCH CHARSET UTF-8 UNDELETED TEXT {5}", "café", "",
                        "A3 UID FETCH \(archivePreviews) (UID FLAGS RFC822.SIZE BODY.PEEK[]<0.49152>)",
                        #"A4 EXAMINE "My Archive""#, "A5 UID FETCH 79 (UID FLAGS RFC822.SIZE BODY.PEEK[])"
                    ],
                    "Archive-only UTF-8 search uses one TEXT request, bounded previews and the correct reader mailbox")
        let longTerm = String(repeating: "A", count: 220) + " end"
        let longArchiveWire = ParityWire(["* OK [UIDVALIDITY 123] archive", "A1 OK", "+", "* SEARCH", "A2 OK"])
        try longArchiveWire.secure()
        let longArchiveSearch = try await IMAP(longArchiveWire).searchArchive(longTerm)
        try require(longArchiveSearch.rows.isEmpty && !longArchiveSearch.partial && longArchiveWire.written.count == 4
                    && longArchiveWire.written[2] == longTerm,
                    "Long searches send the entire term and an empty Archive search fetches no messages")
        for malformed in [[], ["* SEARCH 79 bad"], ["* SEARCH 0"], ["* SEARCH 3", "* SEARCH 4"]] {
            let badArchiveWire = ParityWire(["* OK [UIDVALIDITY 123] archive", "A1 OK"] + malformed + ["A2 OK"])
            try badArchiveWire.secure()
            do {
                _ = try await IMAP(badArchiveWire).searchArchive("archive")
                throw ProtocolCheck(failure: "Invalid Archive SEARCH response reported a completed search")
            } catch InboxSyncError.search {
                try require(badArchiveWire.written.count == 2, "Invalid Archive SEARCH responses fail without fetching")
            }
        }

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
