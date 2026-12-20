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
        for (domain, record) in winners { decisions[domain] = record.decision }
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

extension IMAP {
    func readDecisions(account: String) async throws -> [SenderDecision] {
        let snapshot = try await readDecisionSnapshot(account: account, cached: nil, canCreate: true)
        return snapshot.records.sorted { $0.key < $1.key }.map(\.value)
    }

    func readDecisionSnapshot(account: String, cached: SenderDecisionSnapshot?, canCreate: Bool) async throws -> SenderDecisionSnapshot {
        guard SenderDecision.accountID(account) != nil else { throw MailProblem("Use an iCloud Mail account for sender decisions.") }
        let folder = quote(SenderDecision.mailbox)
        var opened = try await command("EXAMINE " + folder, allowFailure: true)
        if !opened.ok {
            guard opened.status.uppercased().split(separator: " ").dropFirst().first == "NO" else {
                throw MailProblem("Cannot check the sender decision folder.")
            }
            let listing = try await command("LIST \"\" " + folder)
            guard !listing.lines.contains(where: { $0.uppercased().hasPrefix("* LIST ") }) else {
                throw MailProblem("Cannot open the sender decision folder.")
            }
            guard canCreate else {
                return SenderDecisionSnapshot(account: account, validity: 0, records: [:])
            }
            // A concurrent device may create the same folder between LIST and CREATE.
            let created = try await command("CREATE " + folder, allowFailure: true)
            guard created.ok || created.status.uppercased().split(separator: " ").dropFirst().first == "NO" else {
                throw MailProblem("Cannot create the sender decision folder.")
            }
            opened = try await command("EXAMINE " + folder)
        }
        guard let validity = opened.lines.compactMap({ $0.match(#"UIDVALIDITY\s+(\d+)"#, 1).flatMap(Int.init) }).first,
              validity > 0 else { throw MailProblem("Cannot confirm the sender decision folder.") }
        let response = try await command("UID SEARCH UNDELETED DRAFT SMALLER 2048")
        let lines = response.lines.filter { $0.uppercased() == "* SEARCH" || $0.uppercased().hasPrefix("* SEARCH ") }
        guard !lines.isEmpty else { throw MailProblem("Cannot list sender decisions.") }
        let ids = try lines.flatMap { line in
            try line.split(separator: " ").dropFirst(2).map { field -> Int in
                guard let uid = UInt32(field), uid > 0, field == String(uid) else {
                    throw MailProblem("Cannot identify all sender decisions.")
                }
                return Int(uid)
            }
        }
        var result = SenderDecisionSnapshot(account: account, validity: validity, records: [:])
        if let cached, cached.account == account, cached.validity == validity {
            let present = Set(ids)
            result.records = cached.records.filter { present.contains($0.key) }
        }
        let missing = ids.filter { result.records[$0] == nil }
        for start in stride(from: 0, to: missing.count, by: 80) {
            let chunk = missing[start..<min(start + 80, missing.count)]
            let wanted = chunk.map(String.init).joined(separator: ",")
            let raw = try await command("UID FETCH \(wanted) (UID FLAGS BODY.PEEK[]<0.2048>)")
            var outstanding = Set(chunk)
            for (head, bytes) in raw.parts {
                guard let uid = head.match(#"\bUID (\d+)"#, 1).flatMap(Int.init),
                      let flags = head.match(#"\bFLAGS\s+\(([^)]*)\)"#, 1)?.lowercased().split(separator: " "),
                      outstanding.remove(uid) != nil else { continue }
                guard flags.contains("\\draft"), !flags.contains("\\deleted"),
                      let event = SenderDecision.parse(bytes, account: account)
                else { continue }
                result.records[uid] = event
            }
            // A partial read is not evidence that a choice is absent. Retry on the next poll.
            guard outstanding.isEmpty else { throw MailProblem("Some sender decisions could not be fetched.") }
        }
        return result
    }

    func appendDecision(_ record: SenderDecision, account: String) async throws {
        guard record.valid(now: SenderDecision.now) else { throw MailProblem("Invalid sender decision.") }
        let data = record.wire(account: account)
        guard !data.isEmpty else { throw MailProblem("Use an iCloud Mail account for sender decisions.") }
        _ = try await command("APPEND \(quote(SenderDecision.mailbox)) (\\Draft \\Seen) {\(data.count)}", literal: data)
    }
}
