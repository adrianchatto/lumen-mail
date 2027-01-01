import CryptoKit
import Foundation

/// An account-scoped, explicit choice. Automatically detected senders never produce events.
struct SenderDecision: Codable, Equatable {
    let domain: String
    let decision: String
    let ms: Int64
    let id: String
    static let mailbox = "Buddha Mail Decisions"
    static let legacyID = String(repeating: "0", count: 32)
    static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    func supersedes(_ other: SenderDecision) -> Bool {
        (ms, id, decision) > (other.ms, other.id, other.decision)
    }

    private static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func accountID(_ address: String) -> String? {
        // iCloud's primary login also works with its legacy me.com and mac.com suffixes.
        let login = address.trimmed.lowercased()
        guard login.utf8.allSatisfy({ $0 < 128 }),
              login.match(#"^[a-z0-9._+-]+@(icloud|me|mac)\.com$"#) != nil else { return nil }
        return digest(String(login.prefix { $0 != "@" }))
    }

    func wire(account: String) -> Data {
        guard let key = Self.accountID(account) else { return Data() }
        let line = "BMD1 \(key) \(domain) \(decision) \(ms) \(id)"
        let source = "From: Buddha Mail <decisions@buddhamail.invalid>\r\n"
            + "Subject: Buddha Mail decision v1\r\n"
            + "Message-ID: <\(Self.digest(line))@buddhamail.invalid>\r\n\r\n"
            + line + "\r\n"
        return Data(source.utf8)
    }

    func valid(now: Int64) -> Bool {
        guard domain.utf8.count <= 253, domain.utf8.allSatisfy({ $0 < 128 }),
              domain == ReviewAddress.normalizeDomain(domain),
              ["allowed", "declined", "pending"].contains(decision),
              id.utf8.count == 32, id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { return false }
        if ms == 1 { return id == Self.legacyID && decision != "pending" }
        return ms > 1 && ms - 86_400_000 <= now && id != Self.legacyID
    }

    static func parse(_ data: Data, account: String, now: Int64 = SenderDecision.now) -> SenderDecision? {
        guard data.count < 2048, let text = String(data: data, encoding: .ascii),
              let split = text.range(of: "\r\n\r\n"), text.hasSuffix("\r\n") else { return nil }
        let fields = text[split.upperBound...].dropLast().split(separator: " ", omittingEmptySubsequences: false)
        guard fields.count == 6, fields[0] == "BMD1", let ms = Int64(fields[4]) else { return nil }
        let record = Self(domain: String(fields[2]), decision: String(fields[3]), ms: ms, id: String(fields[5]))
        // Require the exact canonical bytes, including the account and digest. In particular,
        // mail routed through SMTP has transport headers and cannot be mistaken for a choice.
        guard record.valid(now: now), data == record.wire(account: account) else { return nil }
        return record
    }
}

extension DomainReview {
    /// Merge all remote choices before uploading anything. An explicit Review again is
    /// retained so that reconnecting an old device cannot resurrect an earlier approval.
    @discardableResult
    mutating func merge(_ records: [SenderDecision]) -> [SenderDecision] {
        let now = SenderDecision.now
        var winners = sharedDecisions ?? [:]
        for (domain, value) in decisions where winners[domain] == nil && (value == "allowed" || value == "declined") {
            guard let host = ReviewAddress.normalizeDomain(domain) else { continue }
            let imported = SenderDecision(domain: host, decision: value, ms: 1, id: SenderDecision.legacyID)
            if winners[host].map({ imported.supersedes($0) }) ?? true { winners[host] = imported }
        }
        var server = [String: SenderDecision]()
        for record in records where record.valid(now: now) {
            if server[record.domain].map({ record.supersedes($0) }) ?? true { server[record.domain] = record }
        }
        for (domain, remote) in server where winners[domain].map({ remote.supersedes($0) }) ?? true {
            winners[domain] = remote
        }
        for (domain, record) in winners {
            if record != sharedDecisions?[domain] { restoredFamiliar?.remove(domain) }
            decisions[domain] = record.decision
        }
        sharedDecisions = winners
        return winners.values.filter { server[$0.domain] != $0 }.sorted { $0.domain < $1.domain }
    }
}

/// UIDs remain meaningful only within one login, mailbox and UIDVALIDITY.
/// Keep this cache in memory. Missing UIDs and changed flags are reconciled on every poll.
struct SenderDecisionSnapshot {
    let account: String
    let validity: Int
    var records: [Int: SenderDecision]
}

enum SenderSyncIssue: LocalizedError, Equatable {
    case open, list, create, read, save, confirm, flags

    var userMessage: String {
        switch self {
        case .open: "Couldn’t open the sender choices folder in iCloud Mail."
        case .list: "Couldn’t list the sender choices in iCloud Mail."
        case .create: "Couldn’t set up the sender choices folder in iCloud Mail."
        case .read: "Couldn’t read every sender choice in iCloud Mail."
        case .save: "Couldn’t save a sender choice to iCloud Mail."
        case .confirm: "iCloud Mail didn’t confirm the saved sender choice."
        case .flags: "iCloud Mail didn’t retain a sender choice as a draft."
        }
    }

    var errorDescription: String? { userMessage }
}

extension IMAP {
    private struct DecisionMessage {
        let uid: Int
        let flags: Set<String>
        let bytes: Data

        var isDraft: Bool { flags.contains("\\DRAFT") }
        var isDeleted: Bool { flags.contains("\\DELETED") }
    }

    private struct DecisionProbe {
        var narrowSearch = true
        var inventory: [DecisionMessage]?
        var nextUID: Int?
        var reportedCount: Int?
    }

    func readDecisions(account: String) async throws -> [SenderDecision] {
        let snapshot = try await readDecisionSnapshot(account: account, cached: nil, canCreate: true)
        return snapshot.records.sorted { $0.key < $1.key }.map(\.value)
    }

    func readDecisionSnapshot(account: String, cached: SenderDecisionSnapshot?, canCreate: Bool) async throws -> SenderDecisionSnapshot {
        guard SenderDecision.accountID(account) != nil else { throw SenderSyncIssue.open }
        let folder = quote(SenderDecision.mailbox)
        let opened = try await senderCommand("EXAMINE " + folder, issue: .open, allowFailure: true)
        let selected: Response
        if opened.ok {
            selected = opened
        } else {
            guard Self.decisionStatus(opened) == "NO" else { throw SenderSyncIssue.open }
            let listing = try await senderCommand("LIST \"\" " + folder, issue: .list)
            let exists = listing.lines.contains { $0.range(of: #"(?i)^\*\s+LIST\s"#, options: .regularExpression) != nil }
            if !exists {
                guard canCreate else { return SenderDecisionSnapshot(account: account, validity: 0, records: [:]) }
                let created = try await senderCommand("CREATE " + folder, issue: .create, allowFailure: true)
                // Another device may have created it moments earlier.
                guard created.ok || Self.decisionStatus(created) == "NO" else { throw SenderSyncIssue.create }
            }
            let issue: SenderSyncIssue = exists ? .open : .create
            selected = try await senderCommand("EXAMINE " + folder, issue: issue)
        }
        let validity = try decisionValidity(selected, issue: .open)
        let reportedCount = Self.decisionFolderCount(selected)
        if reportedCount == 0 {
            return SenderDecisionSnapshot(account: account, validity: validity, records: [:])
        }

        var records = [Int: SenderDecision]()
        if let cached, cached.account == account, cached.validity == validity { records = cached.records }
        for _ in 0..<2 {
            let ids = try await decisionInventoryIDs(validity: validity, issue: .list, reportedCount: reportedCount)
            records = records.filter { ids.contains($0.key) }
            let missing = ids.filter { records[$0] == nil }
            // SEARCH ALL includes messages whose Draft flag changed since the last poll.
            let known = try await decisionMessages(Set(records.keys), validity: validity, issue: .read, includeBytes: false)
            let drafts = Set(known.messages.filter { $0.isDraft && !$0.isDeleted }.map(\.uid))
            records = records.filter { drafts.contains($0.key) }
            let fetched = try await decisionMessages(missing, validity: validity, issue: .read)
            for message in fetched.messages where message.isDraft && !message.isDeleted {
                records[message.uid] = SenderDecision.parse(message.bytes, account: account)
            }
            if known.complete && fetched.complete {
                return SenderDecisionSnapshot(account: account, validity: validity, records: records)
            }
            // A message may have disappeared between SEARCH and FETCH. Reconcile once
            // before judging a remote choice absent.
        }
        throw SenderSyncIssue.read
    }

    func appendDecision(_ record: SenderDecision, account: String) async throws {
        try await appendDecisions([record], account: account)
    }

    func appendDecisions(_ records: [SenderDecision], account: String,
                         shouldAppend: (SenderDecision) -> Bool = { _ in true }) async throws {
        guard !records.isEmpty else { return }
        guard SenderDecision.accountID(account) != nil else { throw SenderSyncIssue.save }
        let folder = quote(SenderDecision.mailbox)
        let selected = try await senderCommand("SELECT " + folder, issue: .save)
        let validity = try decisionValidity(selected, issue: .save)
        let selectionLines = selected.lines + [selected.status]
        guard !selectionLines.contains(where: { $0.match(#"(?i)\[READ-ONLY\]"#) != nil }) else {
            throw SenderSyncIssue.save
        }
        let permanent = selectionLines.compactMap {
            $0.match(#"(?i)\[PERMANENTFLAGS\s+\(([^)]*)\)\]"#, 1).map(Self.decisionFlags)
        }.first
        if let permanent, !permanent.contains("\\DRAFT") { throw SenderSyncIssue.flags }
        let flags = permanent?.contains("\\SEEN") == false ? "\\Draft" : "\\Draft \\Seen"
        let reportedCount = Self.decisionFolderCount(selected)
        var initiallyEmpty = reportedCount == 0
        var probe = DecisionProbe(inventory: initiallyEmpty ? [] : nil,
                                  nextUID: selectionLines.compactMap {
                                      $0.match(#"(?i)\[UIDNEXT\s+(\d+)\]"#, 1).flatMap(UInt32.init).map(Int.init)
                                  }.first ?? (initiallyEmpty ? 1 : nil), reportedCount: reportedCount)

        for record in records where shouldAppend(record) {
            guard record.valid(now: SenderDecision.now) else { throw SenderSyncIssue.save }
            let data = record.wire(account: account)
            guard let messageID = String(decoding: data, as: UTF8.self).match(#"(?m)^Message-ID: (<[^>\r\n]+>)"#, 1) else {
                throw SenderSyncIssue.save
            }

            // A previous APPEND may have committed even when its reply was lost.
            // Search without DRAFT to recognize writes whose draft flag was stripped.
            if !initiallyEmpty,
               let prior = try await findDecision(data, messageID: messageID, validity: validity, probe: &probe) {
                guard prior.isDraft else { throw SenderSyncIssue.flags }
                continue
            }
            guard shouldAppend(record) else { continue }
            initiallyEmpty = false

            let appended = try await senderCommand("APPEND \(folder) (\(flags)) {\(data.count)}",
                                                   issue: .confirm, allowFailure: true, literal: data)
            guard appended.ok else { throw SenderSyncIssue.save }
            var confirmed: DecisionMessage?
            if let uid = Self.appendedDecisionUID(appended, validity: validity) {
                let fetched = try await decisionMessages([uid], validity: validity, issue: .confirm)
                confirmed = fetched.messages.first { $0.bytes == data && !$0.isDeleted }
            }
            if confirmed == nil {
                confirmed = try await findDecision(data, messageID: messageID, validity: validity, probe: &probe, afterAppend: true)
            }
            guard let confirmed else { throw SenderSyncIssue.confirm }
            guard confirmed.isDraft else { throw SenderSyncIssue.flags }
            if probe.inventory?.contains(where: { $0.uid == confirmed.uid }) == false { probe.inventory?.append(confirmed) }
            probe.nextUID = max(probe.nextUID ?? 1, confirmed.uid + 1)
        }
    }

    private func findDecision(_ bytes: Data, messageID: String, validity: Int,
                              probe: inout DecisionProbe, afterAppend: Bool = false) async throws -> DecisionMessage? {
        let issue = SenderSyncIssue.confirm
        if probe.narrowSearch {
            let search = "UID SEARCH UNDELETED HEADER Message-ID " + quote(messageID)
            if let ids = try await decisionIDs(search, validity: validity, issue: issue) {
                let fetched = try await decisionMessages(ids, validity: validity, issue: issue)
                guard fetched.complete else { throw issue }
                if let match = try Self.matchingDecision(bytes, in: fetched.messages) { return match }
                // An empty or incomplete index hit does not prove the message is absent.
            } else {
                // Remember an unsupported HEADER search for the rest of the batch.
                probe.narrowSearch = false
            }
        }

        if afterAppend, let next = probe.nextUID {
            guard next <= Int(UInt32.max),
                  let ids = try await decisionIDs("UID SEARCH UID \(next):\(UInt32.max)", validity: validity, issue: issue)
            else { throw issue }
            let fetched = try await decisionMessages(ids, validity: validity, issue: issue)
            guard fetched.complete else { throw issue }
            probe.inventory?.append(contentsOf: fetched.messages)
            return try Self.matchingDecision(bytes, in: fetched.messages)
        }
        if probe.inventory == nil || afterAppend {
            let ids = try await decisionInventoryIDs(validity: validity, issue: issue, reportedCount: probe.reportedCount)
            let fetched = try await decisionMessages(ids, validity: validity, issue: issue)
            guard fetched.complete else { throw issue }
            probe.inventory = fetched.messages
            probe.nextUID = max(probe.nextUID ?? 1, (ids.max() ?? 0) + 1)
        }
        return try Self.matchingDecision(bytes, in: probe.inventory ?? [])
    }

    private static func matchingDecision(_ bytes: Data, in messages: [DecisionMessage]) throws -> DecisionMessage? {
        // Prefer a valid draft if a previous client already left more than one exact copy.
        let matches = messages.filter { !$0.isDeleted && $0.bytes == bytes }
        if let match = matches.first(where: \.isDraft) ?? matches.first { return match }
        // Never keep appending the same ID when a provider rewrites a draft in
        // an unrecognized way. It may not be used as an approval, either.
        let idPattern = #"(?im)^Message-ID:\s*(<[^>\r\n]+>)"#
        if let id = String(decoding: bytes, as: UTF8.self).match(idPattern, 1),
           messages.contains(where: { !$0.isDeleted && String(decoding: $0.bytes, as: UTF8.self).match(idPattern, 1) == id }) {
            throw SenderSyncIssue.confirm
        }
        return nil
    }

    private func decisionInventoryIDs(validity: Int, issue: SenderSyncIssue, reportedCount: Int?) async throws -> Set<Int> {
        // iCloud can return a successful but empty result for compound or size filters.
        for search in ["UID SEARCH ALL", "UID SEARCH UNDELETED"] {
            if let ids = try await decisionIDs(search, validity: validity, issue: issue),
               !ids.isEmpty || (reportedCount ?? 0) == 0 { return ids }
        }
        throw issue
    }

    private func decisionIDs(_ value: String, validity: Int, issue: SenderSyncIssue) async throws -> Set<Int>? {
        let response = try await senderCommand(value, issue: issue, allowFailure: true)
        try checkDecisionValidity(response, expected: validity, issue: issue)
        guard response.ok else { return nil }
        var ids = Set<Int>()
        var sawSearch = false
        for line in response.lines {
            let tokens = line.split(whereSeparator: \.isWhitespace)
            guard tokens.count >= 2, tokens[0] == "*", tokens[1].uppercased() == "SEARCH" else { continue }
            sawSearch = true
            for token in tokens.dropFirst(2) {
                guard let uid = UInt32(token), uid > 0, token == String(uid) else { throw issue }
                ids.insert(Int(uid))
            }
        }
        return sawSearch ? ids : nil
    }

    private func decisionMessages(_ ids: Set<Int>, validity: Int, issue: SenderSyncIssue, includeBytes: Bool = true) async throws
        -> (messages: [DecisionMessage], complete: Bool) {
        var messages = [DecisionMessage]()
        var complete = true
        let requested = ids.sorted()
        for start in stride(from: 0, to: requested.count, by: 80) {
            let chunk = requested[start..<min(start + 80, requested.count)]
            let wanted = chunk.map(String.init).joined(separator: ",")
            let fields = includeBytes ? "UID FLAGS BODY.PEEK[]<0.2048>" : "UID FLAGS"
            let raw = try await senderCommand("UID FETCH \(wanted) (\(fields))", issue: issue)
            try checkDecisionValidity(raw, expected: validity, issue: issue)
            var outstanding = Set(chunk)
            let rows = includeBytes ? raw.parts : raw.lines.map { ($0, Data()) }
            for (head, bytes) in rows {
                guard let uid = head.match(#"(?i)\bUID\s+(\d+)\b"#, 1).flatMap(Int.init),
                      let flags = head.match(#"(?i)\bFLAGS\s+\(([^)]*)\)"#, 1),
                      outstanding.remove(uid) != nil else { continue }
                // iCloud can add exactly one CRLF to a saved draft. Accept only
                // that storage variation before the full account and byte checks.
                var stored = bytes
                let parsedFlags = Self.decisionFlags(flags)
                if bytes.count < 2048 && bytes.suffix(4) == Data("\r\n\r\n".utf8),
                   head.match(#"\{(\d+)\}"#, 1).flatMap(Int.init) == bytes.count {
                    stored.removeLast(2)
                }
                messages.append(DecisionMessage(uid: uid, flags: parsedFlags, bytes: stored))
            }
            complete = complete && outstanding.isEmpty
        }
        return (messages, complete)
    }

    private func senderCommand(_ value: String, issue: SenderSyncIssue, allowFailure: Bool = false,
                               literal: Data? = nil) async throws -> Response {
        do {
            return try await command(value, literal: literal, allowFailure: allowFailure)
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw issue
        }
    }

    private func decisionValidity(_ response: Response, issue: SenderSyncIssue) throws -> Int {
        let validities = Self.decisionValidities(response)
        guard validities.count == 1, let validity = validities.first, validity > 0 else { throw issue }
        return Int(validity)
    }

    private func checkDecisionValidity(_ response: Response, expected: Int, issue: SenderSyncIssue) throws {
        let validities = Self.decisionValidities(response)
        guard validities.isEmpty || validities == [UInt32(expected)] else { throw issue }
    }

    private static func decisionValidities(_ response: Response) -> Set<UInt32> {
        Set((response.lines + [response.status]).compactMap {
            $0.match(#"(?i)\[UIDVALIDITY\s+(\d+)\]"#, 1).flatMap(UInt32.init)
        })
    }

    private static func decisionFolderCount(_ response: Response) -> Int? {
        response.lines.compactMap {
            $0.match(#"(?i)^\*\s+(\d+)\s+EXISTS$"#, 1).flatMap(Int.init)
        }.last
    }

    private static func decisionStatus(_ response: Response) -> String? {
        response.status.split(whereSeparator: \.isWhitespace).dropFirst().first?.uppercased()
    }

    private static func decisionFlags(_ flags: String) -> Set<String> {
        Set(flags.uppercased().split(whereSeparator: \.isWhitespace).map(String.init))
    }

    private static func appendedDecisionUID(_ response: Response, validity: Int) -> Int? {
        for line in response.lines + [response.status] {
            guard let value = line.match(#"(?i)\[APPENDUID\s+(\d+)\s+(\d+)\]"#, 1),
                  Int(value) == validity,
                  let uid = line.match(#"(?i)\[APPENDUID\s+(\d+)\s+(\d+)\]"#, 2).flatMap(UInt32.init),
                  uid > 0 else { continue }
            return Int(uid)
        }
        return nil
    }
}
