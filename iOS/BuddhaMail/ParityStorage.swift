import Foundation
import CryptoKit

/// A small, file-protected recent-message cache. It is deliberately separate
/// from mailbox preferences so an offline read cannot make the IMAP store stale.
/// Account identifiers are hashed before becoming path components.
enum RecentMessageCache {
    static let capacity=100
    static let maxBytes=2 * 1024 * 1024

    private static func file(for account:String) throws -> URL {
        let root=try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("Lumen",isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:nil)
        let digest=SHA256.hash(data:Data(account.utf8)).map{String(format:"%02x",$0)}.joined()
        return root.appendingPathComponent("recent-\(digest).json")
    }

    static func load(account:String) throws -> [Message] {
        let file=try file(for:account)
        guard let data=try? Data(contentsOf:file) else { return [] }
        guard data.count <= maxBytes else { return [] }
        return Array((try JSONDecoder().decode([Message].self,from:data)).prefix(capacity))
    }

    static func save(_ messages:[Message], account:String) throws {
        let file=try file(for:account)
        let sorted = messages.sorted { $0.date > $1.date }.prefix(capacity)
        let encoder = JSONEncoder()
        var encoded = Data("[".utf8)
        for message in sorted {
            var snapshot = message
            var entry = try encoder.encode(snapshot)
            if entry.count > 200_000 {
                snapshot.partial = true
                snapshot.body = String(snapshot.body.prefix(35_000))
                snapshot.files = []
                snapshot.inlineImages = [:]
                snapshot.htmlBody = nil
                entry = try encoder.encode(snapshot)
            }
            if encoded.count + entry.count + 2 > maxBytes { continue }
            if encoded.count > 1 { encoded.append(44) }
            encoded.append(entry)
        }
        encoded.append(93)
        try encoded.write(to: file, options: [.atomic, .completeFileProtection])
    }

    static func clear(account:String) throws {
        let file=try file(for:account)
        try? FileManager.default.removeItem(at:file)
    }
}
