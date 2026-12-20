import Foundation

struct ArchiveCheck: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

enum ArchiveTestEnvironment {
    static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent("test-data", isDirectory: true)
    static var accounts = [String: SyntheticArchiveServer]()
    static func makeWire(_ identity: String) -> SyntheticArchiveWire {
        precondition(identity.hasPrefix("archive-fixture-") && identity.hasSuffix("@icloud.com"))
        return SyntheticArchiveWire(accounts[identity]!)
    }
}

final class SyntheticArchiveServer {
    let lock = NSLock()
    let commitsBeforeDisconnect: Bool
    private(set) var events = [String]()
    private var online = true
    private var original = true
    private var archived = false
    private var seen = false
    private var firstMove = true
    private(set) var completedMoves = 0
    private(set) var unexpected = [String]()

    init(commitsBeforeDisconnect: Bool) { self.commitsBeforeDisconnect = commitsBeforeDisconnect }

    func reconnect() { lock.withLock { online = true } }

    func snapshot() -> (events: [String], original: Bool, archived: Bool, seen: Bool, completedMoves: Int, unexpected: [String]) {
        lock.withLock { (events, original, archived, seen, completedMoves, unexpected) }
    }

    func respond(tag: String, command: String, selected: String?) -> (lines: [String], literal: Data?) {
        lock.withLock {
            events.append(command)
            guard online else { return ([], nil) }
            let ok = tag + " OK"
            switch command {
            case let line where line.hasPrefix("LOGIN "):
                return ([ok], nil)
            case "CAPABILITY":
                return (["* CAPABILITY IMAP4rev1 MOVE UIDPLUS", ok], nil)
            case #"LIST "" "*""#:
                return (["* LIST () \"/\" \"INBOX\"", "* LIST (\\Archive) \"/\" \"Shared Archive\"", ok], nil)
            case #"SELECT "INBOX""#:
                return (["* OK [UIDVALIDITY 420]", ok + " [READ-WRITE]"], nil)
            case #"EXAMINE "INBOX""#:
                return (["* OK [UIDVALIDITY 420]", ok + " [READ-ONLY]"], nil)
            case #"EXAMINE "Shared Archive""#:
                return (["* OK [UIDVALIDITY 700]", ok + " [READ-ONLY]"], nil)
            case #"EXAMINE "Buddha Mail Decisions""#:
                return ([tag + " NO Folder missing"], nil)
            case #"LIST "" "Buddha Mail Decisions""#:
                return ([ok], nil)
            case "UID FETCH 12 (UID FLAGS)" where selected == "INBOX":
                return (original ? ["* 1 FETCH (UID 12 FLAGS (\(seen ? "\\Seen" : "")))", ok] : [ok], nil)
            case #"UID STORE 12 +FLAGS.SILENT (\Seen)"# where selected == "INBOX" && original:
                seen = true
                return ([ok], nil)
            case #"UID MOVE 12 "Shared Archive""# where selected == "INBOX" && original:
                let commit = !firstMove || commitsBeforeDisconnect
                if commit {
                    original = false
                    archived = true
                    completedMoves += 1
                }
                if firstMove {
                    firstMove = false
                    online = false
                    return ([], nil)
                }
                return (["* OK [COPYUID 700 12 98]", ok], nil)
            case #"UID SEARCH HEADER Message-ID "<synthetic@example.test>""# where selected == "Shared Archive":
                return ([archived ? "* SEARCH 98" : "* SEARCH", ok], nil)
            case "UID FETCH 98 (UID FLAGS BODY.PEEK[HEADER.FIELDS (MESSAGE-ID)]<0.2048>)" where selected == "Shared Archive" && archived:
                let header = Data("Message-ID: <synthetic@example.test>\r\n\r\n".utf8)
                return (["* 1 FETCH (BODY[HEADER.FIELDS (MESSAGE-ID)]<0> {\(header.count)}",
                         " UID 98 FLAGS (\(seen ? "\\Seen" : "")))", ok], header)
            default:
                unexpected.append(command)
                return ([tag + " BAD Unsupported in synthetic fixture"], nil)
            }
        }
    }
}

final class SyntheticArchiveWire: MailWire {
    let server: SyntheticArchiveServer
    var lines = ["* OK synthetic"]
    var literal: Data?
    var selected: String?
    var secured = false
    init(_ server: SyntheticArchiveServer) { self.server = server }
    func secure() throws { secured = true }
    func close() {}
    func write(_ data: Data) async throws {
        guard secured else { throw ArchiveCheck("Attempted a command before simulated TLS") }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in:.newlines)
        let parts = text.split(separator:" ", maxSplits:1).map(String.init)
        guard parts.count == 2 else { throw ArchiveCheck("Invalid synthetic command") }
        let response = server.respond(tag:parts[0], command:parts[1], selected:selected)
        lines.append(contentsOf:response.lines)
        literal = response.literal
        if parts[1].hasPrefix("SELECT ") || parts[1].hasPrefix("EXAMINE ") {
            selected = parts[1].split(separator:" ",maxSplits:1).last.map { String($0.dropFirst().dropLast()) }
        }
    }
    func line() async throws -> String {
        guard !lines.isEmpty else { throw ArchiveCheck("Synthetic server dropped the acknowledgement") }
        return lines.removeFirst()
    }
    func take(_ length: Int) async throws -> Data {
        guard let literal, literal.count == length else { throw ArchiveCheck("Wrong header literal size") }
        self.literal = nil
        return literal
    }
}

@main struct Integration {
    static func require(_ value: Bool, _ message: String) throws {
        guard value else { throw ArchiveCheck(message) }
    }

    @MainActor static func waitFor(_ label: String, _ condition: () -> Bool) async throws {
        for _ in 0..<120 {
            if condition() { return }
            try await Task.sleep(for:.milliseconds(10))
        }
        throw ArchiveCheck("Timed out: " + label)
    }

    @MainActor static func run(committed: Bool) async throws {
        let server = SyntheticArchiveServer(commitsBeforeDisconnect:committed)
        let account = "archive-fixture-" + (committed ? "moved" : "retained") + "-" + UUID().uuidString + "@icloud.com"
        ArchiveTestEnvironment.accounts[account] = server
        let row = Message(folder:.inbox, uid:12, validity:420, subject:"Sample", sender:"Synthetic",
                          address:"sender@example.test", to:account, mid:"<synthetic@example.test>", date:.now,
                          body:"Fixture only", sourceServerPath:"INBOX")
        let origin = InboxStore(moveDelay:0.03)
        origin.bootSyntheticArchiveAccount(account, row:row)
        origin.move([row],to:.archive)
        try require(origin.archiveUndos.count == 1 && origin.message(row.id) == nil, "Undo and initial suppression missing")
        try await waitFor("archive worker stopped after the lost reply") { origin.archiveNeedsRetry }
        let storedURL = try ArchiveJournal.url(account:account, root:ArchiveTestEnvironment.root)
        let durable = try ArchiveJournal(file:storedURL)
        let pending = durable.entries[row.id]
        try require(pending?.phase == .checking && pending?.dispatches == 1 && pending?.destination == "Shared Archive",
                    "There is no durable uncertain entry for the original Inbox identity")
        try require(server.snapshot().completedMoves == (committed ? 1 : 0), "Wrong initial server state")

        server.reconnect()
        let receiver: InboxStore
        if committed {
            receiver = origin
            receiver.composer = Draft()
            await receiver.refreshWhileActive()
        } else {
            origin.stopSyntheticArchiveAccount()
            receiver = InboxStore(moveDelay:0.03)
            receiver.bootSyntheticArchiveAccount(account, row:row)
        }
        defer { receiver.stopSyntheticArchiveAccount() }
        try await waitFor("reconcile the archive") { receiver.archiveTestEntries.first?.phase == .confirmed }
        let outcome = server.snapshot()
        let persistedReceipt = try ArchiveJournal(file:storedURL).entries[row.id]
        try require(persistedReceipt?.phase == .confirmed && persistedReceipt?.dispatches == (committed ? 1 : 2),
                    "Unexpected dispatch count or missing persisted receipt after recovery")
        let transferIndices = outcome.events.indices.filter { outcome.events[$0].hasPrefix("UID MOVE ") }
        let recoveryIndex = outcome.events.firstIndex { $0.hasPrefix("UID SEARCH HEADER Message-ID ") }
        try require(outcome.unexpected.isEmpty, "Unexpected mail command: \(outcome.unexpected)")
        try require(outcome.completedMoves == 1 && outcome.archived && !outcome.original && outcome.seen && !receiver.mail.contains { $0.id == row.id },
                    "Reconnection did not leave exactly one read Archive copy and no Inbox original")
        if committed {
            try require(transferIndices.count == 1 && recoveryIndex != nil, "Committed move should only be verified after reconnect")
        } else {
            try require(transferIndices.count == 2 && recoveryIndex.map { $0 < transferIndices[1] } == true,
                        "Uncommitted move replayed before reconciling both folders")
        }
        print("PASS", committed ? "Server committed before disconnect. Foreground resume verified without replay." :
            "Server never committed. Reopening the persisted journal verified first and retried once.")
    }

    @MainActor static func main() async throws {
        try FileManager.default.createDirectory(at:ArchiveTestEnvironment.root, withIntermediateDirectories:true)
        try await run(committed:true)
        try await run(committed:false)
    }
}
