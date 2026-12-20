import Cocoa
import CryptoKit
import ImageIO
import PDFKit

struct FileCopy {
    let name: String
    let bytes: Data
    init(_ filename: String, _ data: Data) {
        let leaf = filename.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
        var clean = leaf.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) &&
            $0.properties.generalCategory != .format && $0 != ":"
        }.map(String.init).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        while clean.hasPrefix(".") { clean.removeFirst() }
        if clean.isEmpty { clean = "Attachment" }
        if clean.utf8.count > 240 {
            let suffix = (clean as NSString).pathExtension
            clean = "Attachment" + (suffix.isEmpty || suffix.utf8.count > 20 ? "" : "." + suffix)
        }
        name = clean
        bytes = data
    }
    static func read(_ url: URL) throws -> FileCopy {
        let props = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard props.isRegularFile == true, props.isSymbolicLink != true else {
            throw Failure("Choose a regular file, not a folder or shortcut.")
        }
        guard (props.fileSize ?? 0) <= FileShelf.fileLimit else { throw FileShelf.tooLarge }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let data = try input.read(upToCount: FileShelf.fileLimit + 1) ?? Data()
        guard data.count <= FileShelf.fileLimit else { throw FileShelf.tooLarge }
        return FileCopy(url.lastPathComponent, data)
    }
}

// Native-only encrypted snapshots. The web view can request a known ID but
// cannot supply a path, insert an index entry, or read the decrypted bytes.
struct FileShelf {
    static let fileLimit = 25 * 1024 * 1024
    static let totalLimit = 100 * 1024 * 1024
    static let tooLarge = Failure("Pin files up to 25 MB each.")
    let directory: URL
    let key: SymmetricKey
    struct Entry: Codable {
        let id: UUID
        let name: String
        let size: Int
        let source: String
        let digest: Data
        var display: Dict { ["id":id.uuidString, "name":name, "size":size, "source":source] }
    }
    private var index: URL { directory.appendingPathComponent("Index.sealed") }
    private func url(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".sealed") }
    private func context(_ file: URL) -> Data {
        Data(("BuddhaMail.Files.v1/" + directory.lastPathComponent + "/" + file.lastPathComponent).utf8)
    }
    private func write(_ data: Data, to file: URL) throws {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions:0o700])
        let sealed = try AES.GCM.seal(data, using: key, authenticating: context(file)).combined!
        try sealed.write(to: file, options: .atomic)
    }
    private func read(_ file: URL) throws -> Data {
        let sealed = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        return try AES.GCM.open(sealed, using: key, authenticating: context(file))
    }
    func entries() throws -> [Entry] {
        if !fm.fileExists(atPath: index.path) { return [] }
        return try JSONDecoder().decode([Entry].self, from: read(index))
    }
    func entry(_ id: String) throws -> Entry {
        guard let match = try entries().first(where: { $0.id.uuidString == id }) else {
            throw Failure("This file is no longer pinned. Refresh Files and try again.")
        }
        return match
    }
    func copy(_ id: String) throws -> FileCopy {
        let item = try entry(id)
        return try FileCopy(item.name, read(url(item.id)))
    }
    func unpin(_ id: String) throws -> [Entry] {
        let item = try entry(id)
        let rest = try entries().filter { $0.id != item.id }
        try write(JSONEncoder().encode(rest), to: index)
        let location = url(item.id)
        if fm.fileExists(atPath: location.path) { try fm.removeItem(at: location) }
        return rest
    }
    func add(_ files: [FileCopy], source: String) throws -> [Entry] {
        var entries = try self.entries()
        var total = entries.reduce(0) { $0 + $1.size }
        var added = [URL]()
        do {
            for file in files {
                guard file.bytes.count <= Self.fileLimit else { throw Self.tooLarge }
                let digest = Data(SHA256.hash(data: file.bytes))
                if entries.contains(where: { $0.name == file.name && $0.digest == digest }) { continue }
                total += file.bytes.count
                guard entries.count < 100, total <= Self.totalLimit else {
                    throw Failure("Files holds up to 100 pins or 100 MB. Unpin a file and try again.")
                }
                let item = Entry(id: UUID(), name: file.name, size: file.bytes.count, source: source, digest: digest)
                try write(file.bytes, to: url(item.id))
                added.append(url(item.id))
                entries.insert(item, at: 0)
            }
            if !added.isEmpty { try write(JSONEncoder().encode(entries), to: index) }
            return entries
        } catch {
            for file in added { try? fm.removeItem(at: file) }
            throw error
        }
    }
    func pick(_ urls: [URL]) throws -> [Entry] {
        guard urls.count <= 100 else { throw Failure("Select up to 100 files.") }
        var copies = [FileCopy]()
        var total = 0
        for url in urls {
            let file = try FileCopy.read(url)
            total += file.bytes.count
            guard total <= FileShelf.totalLimit else { throw Failure("Choose up to 100 MB of files.") }
            copies.append(file)
        }
        return try add(copies,source:"local")
    }
    func attachments(_ ids: [String]) throws -> [Dict] {
        var total = 0
        return try ids.map { id in
            let item = try entry(id)
            total += item.size
            guard total <= 14 * 1024 * 1024 else { throw Failure("Attachments must total 14 MB or less.") }
            return try ["name":item.name, "data":read(url(item.id)).base64EncodedString()]
        }
    }
}

// Allow internal page navigation only. Never let a document launch another
// application or navigate out of the preview through a PDF action.
private final class MailPDFView: PDFView {
    override func perform(_ action: PDFAction) {
        if action is PDFActionGoTo { super.perform(action) }
    }
}

enum FilePreview {
    static let unsupported = Failure("Preview is unavailable for this file. Use Save As to keep a copy.")
    static func view(for file: FileCopy) throws -> NSView {
        let ext = (file.name as NSString).pathExtension.lowercased()
        let bytes = file.bytes
        let rect = NSRect(x: 0, y: 0, width: 790, height: 610)
        guard bytes.count <= FileShelf.fileLimit else { throw Failure("Files over 25 MB must be saved before opening.") }
        if ext == "pdf", bytes.starts(with: Data("%PDF-".utf8)), let document = PDFDocument(data: bytes) {
            guard !document.isLocked, document.pageCount > 0 else {
                throw Failure("This PDF is locked or has no pages. Use Save As to keep a copy.")
            }
            let view = MailPDFView(frame: rect)
            view.document = document
            view.displayMode = .singlePageContinuous
            view.autoScales = true
            return view
        }
        let types = ["png":"public.png", "jpg":"public.jpeg", "jpeg":"public.jpeg", "gif":"com.compuserve.gif",
                     "webp":"org.webmproject.webp", "heic":"public.heic", "tif":"public.tiff", "tiff":"public.tiff"]
        if let expected = types[ext],
           let image = CGImageSourceCreateWithData(bytes as CFData, nil),
           CGImageSourceGetType(image) as String? == expected,
           let thumbnail = CGImageSourceCreateThumbnailAtIndex(image, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways:true,
               kCGImageSourceCreateThumbnailWithTransform:true,
               kCGImageSourceThumbnailMaxPixelSize:4096
           ] as CFDictionary) {
            let view = NSImageView(frame: rect)
            view.image = NSImage(cgImage: thumbnail, size: .zero)
            view.imageScaling = .scaleProportionallyUpOrDown
            return view
        }
        if ["txt","csv","md","log","json"].contains(ext), bytes.count <= 2 * 1024 * 1024,
           !bytes.contains(0), let text = String(data: bytes, encoding: .utf8) {
            let scroll = NSTextView.scrollableTextView()
            let view = scroll.documentView as! NSTextView
            view.isEditable = false
            view.isRichText = false
            view.isAutomaticLinkDetectionEnabled = false
            view.textContainerInset = NSSize(width: 20, height: 18)
            view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
            view.string = text
            return scroll
        }
        throw unsupported
    }
}

extension App {
    func preview(_ file: FileCopy) throws {
        let view = try FilePreview.view(for: file)
        let panel = NSWindow(contentRect: NSRect(x:0,y:0,width:790,height:610),
                             styleMask:[.titled,.closable,.resizable,.miniaturizable], backing:.buffered, defer:false)
        panel.title = file.name
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        panel.minSize = NSSize(width:360,height:280)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        previewWindow?.close()
        previewWindow = panel
    }
    func saveCopy(_ file: FileCopy, reply: @escaping Reply) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.name
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let url = panel.url else { reply(false,nil);return }
            do { try file.bytes.write(to:url, options:.atomic);reply(true,nil) }
            catch { reply(nil,"Could not save this file. Choose another destination.") }
        }
    }
    func shelf() throws -> FileShelf {
        guard !user.isEmpty else { throw Failure("Connect your iCloud account before pinning files.") }
        // The local part is shared by the accepted iCloud, me.com and mac.com aliases.
        let mailbox = user.lowercased().split(separator:"@").first.map(String.init) ?? user
        let scope = SHA256.hash(data:Data((vaultID+"/"+mailbox).utf8)).map { String(format:"%02x",$0) }.joined()
        return try FileShelf(directory:cacheDir.appendingPathComponent("Files-"+scope,isDirectory:true),
                             key:store.unlock(create:true))
    }
    func fileTask<T>(_ operation: @escaping (FileShelf) throws -> T, reply: @escaping Reply,
                     success: @escaping (T) throws -> Void) throws {
        let shelf = try self.shelf(), token = session
        fileQueue.async {
            let result = Result { try operation(shelf) }
            DispatchQueue.main.async {
                guard self.session == token else { reply(nil,"Account disconnected.");return }
                do { try success(result.get()) }
                catch let error as Failure { reply(nil,error.message) }
                catch { reply(nil,"Unable to read or update your pinned files. Check local storage and try again.") }
            }
        }
    }
    func presentFile(_ file: FileCopy, mode: String, reply: @escaping Reply) throws {
        switch mode {
        case "preview": try preview(file);reply(true,nil)
        case "save": saveCopy(file,reply:reply)
        case "pin":
            try fileTask({try $0.add([file],source:"mail")},reply:reply){reply($0.map(\.display),nil)}
        default: throw Failure("Unknown file action.")
        }
    }
    func pinnedFiles(_ request: Dict, reply: @escaping Reply) throws {
        let id = request["id"] as? String ?? "", op = request["op"] as? String ?? ""
        switch op {
        case "list":
            try fileTask({try $0.entries()},reply:reply){reply($0.map(\.display),nil)}
        case "pick":
            guard !user.isEmpty else { throw Failure("Connect your iCloud account before pinning files.") }
            let picker = NSOpenPanel()
            picker.title = "Pin files"; picker.prompt = "Pin"
            picker.allowsMultipleSelection = true
            picker.canChooseDirectories = false
            picker.beginSheetModal(for:window) { result in
                let urls = result == .OK ? picker.urls : []
                do {
                    try self.fileTask({try $0.pick(urls)},reply:reply){entries in
                        reply(entries.map(\.display),nil)
                    }
                } catch { reply(nil,error.localizedDescription) }
            }
        case "unpin":
            try fileTask({try $0.unpin(id)},reply:reply){ reply($0.map(\.display),nil) }
        case "preview","save":
            try fileTask({try $0.copy(id)},reply:reply){try self.presentFile($0,mode:op,reply:reply)}
        case "attach":
            try fileTask({try $0.entry(id)},reply:reply){item in
                let handle = UUID().uuidString
                self.attachedPins[handle] = item.id.uuidString
                reply(["id":handle,"name":item.name],nil)
            }
        default: throw Failure("Unknown pinned file action.")
        }
    }
}
