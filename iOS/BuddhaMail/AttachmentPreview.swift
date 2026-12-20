import Foundation
import PDFKit

/// Classify original bytes before handing anything to a system preview extension.
/// Call on a worker task. A loaded PDFDocument is transferred once to its PDFView.
enum AttachmentPreview {
    case pdf(PDFDocument)
    case text(String, truncated: Bool)
    case quickLook
    case unavailable(String)

    static let textLimit = 256 * 1024
    static let pdfLimit = 64 * 1024 * 1024
    static let maximumPages = 2_000

    static func prepare(_ file: Enclosure) -> Self {
        let ext = (file.safeName as NSString).pathExtension.lowercased()
        let type = file.mediaType?.lowercased()
        if file.bytes.starts(with: "%PDF-".utf8) || type == "application/pdf" || ext == "pdf" {
            return openPDF(file.bytes)
        }
        if type == "text/plain" || ext == "txt" { return openText(file) }
        return .quickLook
    }

    private static func openPDF(_ data: Data) -> Self {
        guard data.count <= pdfLimit else {
            return .unavailable("This PDF is over 64 MB. Save or share it to open it in another app.")
        }
        guard data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil,
              let document = PDFDocument(data: data) else {
            return .unavailable("This file isn’t a readable PDF. You can still save or share the original.")
        }
        guard !document.isLocked else {
            return .unavailable("This PDF is password protected. Save it to Files to unlock it.")
        }
        guard document.pageCount <= maximumPages else {
            return .unavailable("This PDF has too many pages for an in-app preview. Save or share it to open it elsewhere.")
        }
        guard document.pageCount > 0, let page = document.page(at: 0) else {
            return .unavailable("This PDF has no readable pages. You can still save or share the original.")
        }
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0,
              bounds.width <= 25_000, bounds.height <= 25_000 else {
            return .unavailable("This PDF’s page size can’t be displayed safely. Save or share the original to open it elsewhere.")
        }
        return .pdf(document)
    }

    private static func openText(_ file: Enclosure) -> Self {
        let truncated = file.bytes.count > textLimit
        var bytes = file.bytes.prefix(textLimit)
        let encoding: String.Encoding
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            bytes = bytes.dropFirst(3)
            encoding = .utf8
        } else if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            encoding = .utf16
        } else {
            switch file.charset?.lowercased() {
            case "iso-8859-1", "latin1": encoding = .isoLatin1
            case "windows-1252": encoding = .windowsCP1252
            case "utf-16le": encoding = .utf16LittleEndian
            case "utf-16be": encoding = .utf16BigEndian
            case "utf-16": encoding = .utf16
            default: encoding = .utf8
            }
        }
        // A bounded preview may end partway through a Unicode scalar. Never alter the file.
        for cut in 0...(truncated ? 3 : 0) {
            guard let text = String(data: bytes.dropLast(cut), encoding: encoding) else { continue }
            guard !text.unicodeScalars.contains(where: { $0.value < 32 && ![9, 10, 12, 13].contains($0.value) }) else { break }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .unavailable(truncated ? "No text in the first 256 KB. Save or share the complete file to read more."
                                              : "This file has no visible text.")
            }
            return .text(text, truncated: truncated)
        }
        return .unavailable("This text encoding couldn’t be read. Save or share the original to open it in another app.")
    }
}
