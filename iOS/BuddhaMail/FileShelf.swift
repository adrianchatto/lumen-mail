import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

extension Enclosure {
    static let sendLimit = 14 * 1024 * 1024

    var safeName: String {
        let rejected = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"))
        var text = name.components(separatedBy: rejected).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        if text.isEmpty { text = "Attachment" }
        let suffix = (text as NSString).pathExtension
        if text.utf8.count > 220 {
            let ext = suffix.utf8.count <= 18 && !suffix.isEmpty ? "." + suffix : ""
            var base = (text as NSString).deletingPathExtension
            while base.utf8.count > 190 { base.removeLast() }
            text = (base.isEmpty ? "Attachment" : base) + ext
        }
        if (text as NSString).pathExtension.isEmpty && bytes.starts(with: "%PDF-".utf8) { text += ".pdf" }
        return text
    }

    var fingerprint: String {
        var digest = SHA256()
        digest.update(data: Data(safeName.utf8))
        digest.update(data: Data([0]))
        digest.update(data: bytes)
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // A coordinated read allows the Files provider to download an iCloud placeholder first.
    static func importFile(_ url: URL, remaining: Int? = nil) throws -> Enclosure {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<Enclosure, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { file in
            result = Result {
                let info = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard info.isRegularFile == true else { throw MailProblem("Select an individual file.") }
                if let remaining, (info.fileSize ?? 0) > remaining {
                    throw MailProblem("Attachments must total 14 MB or less.")
                }
                let bytes: Data
                if let remaining {
                    let handle = try FileHandle(forReadingFrom: file)
                    defer { try? handle.close() }
                    var data = Data()
                    while let chunk = try handle.read(upToCount: min(256 * 1024, remaining + 1 - data.count)), !chunk.isEmpty {
                        data.append(chunk)
                        if data.count > remaining { throw MailProblem("Attachments must total 14 MB or less.") }
                    }
                    bytes = data
                } else {
                    // Avoid allocating an entire large document when browsing Files.
                    bytes = try Data(contentsOf: file, options: .mappedIfSafe)
                }
                return Enclosure(name: url.lastPathComponent, bytes: bytes)
            }
        }
        if let error { throw error }
        guard let result else { throw MailProblem("Couldn’t open the selected file. Try downloading it in Files first.") }
        return try result.get()
    }

    static func importForDraft(_ urls: [URL], used: Int) throws -> [Enclosure] {
        var remaining = sendLimit - used
        guard remaining >= 0 else { throw MailProblem("Attachments must total 14 MB or less.") }
        return try urls.map { url in
            let file = try importFile(url, remaining: remaining)
            remaining -= file.bytes.count
            return file
        }
    }
}

struct FilePin: Codable, Identifiable {
    let id: UUID
    let name: String
    let size: Int
    let source: String
    let fingerprint: String
    let date: Date
    var mediaType: String?
    var charset: String?
}

/// A folder per account, with one atomically published document and metadata pair per pin.
/// The original message and the file provider's copy are never edited.
struct FilePinStorage {
    let root: URL
    init(account: String, base: URL? = nil) throws {
        let base = try base ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
        let key = SHA256.hash(data: Data(account.trimmed.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
        root = base.appendingPathComponent("PinnedFiles").appendingPathComponent(key, isDirectory: true)
        try Self.createDirectory(root)
    }

    static func createDirectory(_ url: URL) throws {
        var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        #if os(iOS)
        attributes[.protectionKey] = FileProtectionType.complete
        #endif
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: attributes)
    }

    func list() throws -> [FilePin] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles]).compactMap { path -> FilePin? in
            guard let id = UUID(uuidString: path.lastPathComponent) else { return nil }
            let pin = try JSONDecoder().decode(FilePin.self, from: Data(contentsOf: path.appendingPathComponent("info.json")))
            guard pin.id == id else { throw MailProblem("Couldn’t verify a pinned file.") }
            return pin
        }.sorted { $0.date > $1.date }
    }

    func save(_ file: Enclosure, pin: FilePin) throws {
        let staging = root.appendingPathComponent("." + UUID().uuidString, isDirectory: true)
        try Self.createDirectory(staging)
        do {
            try file.bytes.write(to: staging.appendingPathComponent("document"), options: [.atomic, .completeFileProtection])
            try JSONEncoder().encode(pin).write(to: staging.appendingPathComponent("info.json"), options: [.atomic, .completeFileProtection])
            try FileManager.default.moveItem(at: staging, to: root.appendingPathComponent(pin.id.uuidString))
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    func read(_ pin: FilePin) throws -> Enclosure {
        let url = root.appendingPathComponent(pin.id.uuidString).appendingPathComponent("document")
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        let file = Enclosure(name: pin.name, bytes: bytes, mediaType: pin.mediaType, charset: pin.charset)
        guard file.fingerprint == pin.fingerprint else { throw MailProblem("Couldn’t verify this file. Pin it again from its original location.") }
        return file
    }

    func remove(_ pin: FilePin) throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent(pin.id.uuidString))
    }
}

@MainActor final class FileShelf: ObservableObject {
    @Published private(set) var pins = [FilePin]()
    @Published private(set) var loadError: String?
    private var storage: FilePinStorage?
    private var samples = [UUID: Enclosure]()
    private let demo: Bool

    init(account: String? = nil, base: URL? = nil) {
        demo = account == nil
        if let account {
            do {
                let disk = try FilePinStorage(account: account, base: base)
                pins = try disk.list()
                storage = disk
            } catch { loadError = "Couldn’t load pinned files. Unlock your iPhone and reopen Buddha Mail." }
        }
    }

    func pin(for fingerprint: String) -> FilePin? { pins.first { $0.fingerprint == fingerprint } }

    func add(_ file: Enclosure, source: String, fingerprint: String) async throws {
        guard pin(for: fingerprint) == nil else { return }
        let pin = FilePin(id: UUID(), name: file.safeName, size: file.bytes.count, source: source,
                          fingerprint: fingerprint, date: .now, mediaType: file.mediaType, charset: file.charset)
        if demo { samples[pin.id] = file }
        else if let storage {
            try await Task.detached(priority: .userInitiated) { try storage.save(file, pin: pin) }.value
            if self.pin(for: fingerprint) != nil { try storage.remove(pin); return }
        } else { throw MailProblem(loadError ?? "Your files are unavailable.") }
        pins.insert(pin, at: 0)
    }

    func open(_ pin: FilePin) async throws -> Enclosure {
        guard pins.contains(where: { $0.id == pin.id }) else { throw MailProblem("This file is no longer pinned.") }
        if let file = samples[pin.id] { return file }
        guard let storage else { throw MailProblem("This file is unavailable.") }
        return try await Task.detached(priority: .userInitiated) { try storage.read(pin) }.value
    }

    func unpin(_ pin: FilePin) throws {
        guard pins.contains(where: { $0.id == pin.id }) else { return }
        try storage?.remove(pin)
        samples[pin.id] = nil
        pins.removeAll { $0.id == pin.id }
    }
}
