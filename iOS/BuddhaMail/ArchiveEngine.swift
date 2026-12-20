import Foundation
import CryptoKit
import SQLite3

/// One undoable action can cover multiple rows. Only the display layer sees the subject.
struct ArchiveUndo: Identifiable {
    let id: UUID
    let title: String
    let count: Int
}

/// The journal lives under a hashed account directory. No body, subject, attachments
/// or credentials are needed for recovery. A UID alone is never a message key.
struct ArchiveEntry: Codable, Equatable, Identifiable {
    enum Phase: String, Codable {
        case waiting, checking, review, confirmed
    }

    let id: String
    let group: UUID
    let uid: Int
    let validity: Int
    let source: String
    let messageID: String?
    let markRead: Bool
    let completeStep: Bool
    let deadline: Date
    var phase = Phase.waiting
    var dispatches = 0
    var destination: String?

    init(_ row: Message, group: UUID, deadline: Date, markRead: Bool, completeStep: Bool) {
        id = row.id
        uid = row.uid
        validity = row.validity
        source = row.sourceServerPath ?? Mailbox.inbox.server
        messageID = row.mid.isEmpty ? nil : row.mid
        self.group = group
        self.deadline = deadline
        self.markRead = markRead
        self.completeStep = completeStep
    }

    func matches(_ row: Message) -> Bool {
        row.isInbox && row.id == id && row.validity == validity && row.uid == uid &&
        (row.sourceServerPath ?? Mailbox.inbox.server) == source
    }
}

enum ArchiveStorageError: LocalizedError {
    case unavailable
    var errorDescription: String? {
        "Couldn’t save archive changes on this iPhone. Unlock the phone, check available storage and try again."
    }
}

/// A small single-writer ledger. Each replacement is a transaction. The snapshot
/// and its visible rows change only if the corresponding SQLite commit succeeds.
final class ArchiveJournal {
    private let db: OpaquePointer
    private(set) var entries = [String:ArchiveEntry]()

    static func url(account: String, root: URL? = nil) throws -> URL {
        let account = account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !account.isEmpty else { throw ArchiveStorageError.unavailable }
        let base = try root ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let digest = SHA256.hash(data: Data(account.utf8)).map { String(format:"%02x", $0) }.joined()
        var directory = base.appendingPathComponent("ArchiveQueue",isDirectory:true).appendingPathComponent(digest,isDirectory:true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: directory.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        #endif
        return directory.appendingPathComponent("actions.sqlite")
    }

    init(file: URL? = nil) throws {
        var connection: OpaquePointer?
        let code = sqlite3_open_v2(file?.path ?? ":memory:", &connection,
                                   SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard code == SQLITE_OK, let connection else {
            if let connection { sqlite3_close(connection) }
            throw ArchiveStorageError.unavailable
        }
        db = connection
        #if os(iOS)
        if let file { try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete], ofItemAtPath:file.path) }
        #endif
        try execute("PRAGMA journal_mode=DELETE")
        try execute("PRAGMA synchronous=FULL")
        try execute("PRAGMA secure_delete=ON")
        try execute("CREATE TABLE IF NOT EXISTS actions (row_id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL)")
        let stmt = try prepare("SELECT row_id,payload FROM actions")
        defer { sqlite3_finalize(stmt) }
        while true {
            let result = sqlite3_step(stmt)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW, let key = sqlite3_column_text(stmt,0), let bytes = sqlite3_column_blob(stmt,1) else {
                throw ArchiveStorageError.unavailable
            }
            let entry = try JSONDecoder().decode(ArchiveEntry.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt,1))))
            guard entry.id == String(cString:key), entry.uid > 0, entry.validity > 0,
                  entry.id == "Inbox-\(entry.validity)-\(entry.uid)" else { throw ArchiveStorageError.unavailable }
            entries[entry.id] = entry
        }
    }

    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw ArchiveStorageError.unavailable }
    }
    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw ArchiveStorageError.unavailable
        }
        return statement
    }

    func write(_ changed: [ArchiveEntry] = [], removing: [String] = []) throws {
        guard !changed.isEmpty || !removing.isEmpty else { return }
        let values = try changed.map { ($0.id, try JSONEncoder().encode($0)) }
        let upsert = try prepare("INSERT OR REPLACE INTO actions(row_id,payload) VALUES(?,?)")
        defer { sqlite3_finalize(upsert) }
        let delete = try prepare("DELETE FROM actions WHERE row_id=?")
        defer { sqlite3_finalize(delete) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        try execute("BEGIN IMMEDIATE")
        do {
            for key in removing {
                sqlite3_reset(delete)
                guard sqlite3_bind_text(delete,1,key,-1,transient) == SQLITE_OK, sqlite3_step(delete) == SQLITE_DONE else {
                    throw ArchiveStorageError.unavailable
                }
            }
            for (key,data) in values {
                sqlite3_reset(upsert)
                guard sqlite3_bind_text(upsert,1,key,-1,transient) == SQLITE_OK,
                      data.withUnsafeBytes({ sqlite3_bind_blob(upsert,2,$0.baseAddress,Int32($0.count),transient) }) == SQLITE_OK,
                      sqlite3_step(upsert) == SQLITE_DONE else { throw ArchiveStorageError.unavailable }
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
        for key in removing { entries.removeValue(forKey:key) }
        for entry in changed { entries[entry.id] = entry }
    }

    func ready(at now: Date) -> [ArchiveEntry] {
        entries.values.filter { $0.phase == .checking || ($0.phase == .waiting && $0.deadline <= now) }
            .sorted { ($0.deadline,$0.uid) < ($1.deadline,$1.uid) }
    }
    func cancel(_ group: UUID, now: Date) throws -> Bool {
        let matching = entries.values.filter { $0.group == group && $0.phase == .waiting && $0.deadline > now }
        guard !matching.isEmpty else { return false }
        try write(removing:matching.map(\.id))
        return true
    }
}
