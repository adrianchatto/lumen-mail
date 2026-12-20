import Foundation
import CoreGraphics
import CoreText
import PDFKit

extension Tests {
    /// A real, searchable PDF, generated locally without network access or sample downloads.
    private static func sampleDocument(locked: Bool = false) throws -> Data {
        let buffer = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 420, height: 300)
        var metadata: [String: Any] = [kCGPDFContextTitle as String: "Studio agenda",
                                      kCGPDFContextAuthor as String: "Buddha Mail sample"]
        if locked {
            metadata[kCGPDFContextOwnerPassword as String] = "sample-owner"
            metadata[kCGPDFContextUserPassword as String] = "sample-reader"
        }
        guard let output = CGDataConsumer(data: buffer as CFMutableData),
              let page = CGContext(consumer: output, mediaBox: &box, metadata as CFDictionary)
        else { throw BrokenTest(label: "Create synthetic PDF") }
        page.beginPDFPage(nil)
        page.setFillColor(red: 1, green: 0.978, blue: 0.94, alpha: 1)
        page.fill(box)
        page.setFillColor(red: 0.82, green: 0.29, blue: 0.07, alpha: 1)
        page.fill(CGRect(x: 32, y: 246, width: 72, height: 7))
        func draw(_ value: String, y: CGFloat, size: CGFloat, bold: Bool = false) {
            let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
            let ink = CGColor(red: 0.14, green: 0.16, blue: 0.17, alpha: 1)
            let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                              NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink] as [NSAttributedString.Key: Any]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: attributes))
            page.textPosition = CGPoint(x: 32, y: y)
            CTLineDraw(line, page)
        }
        draw("Studio agenda", y: 195, size: 30, bold: true)
        draw("1. Layouts and type", y: 142, size: 17)
        draw("2. Print samples", y: 107, size: 17)
        draw("3. Next steps", y: 72, size: 17)
        page.endPDFPage()
        page.closePDF()
        return buffer as Data
    }

    private static func verifyPixels(_ page: PDFPage) throws {
        let width = 420, height = 300
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            guard let canvas = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                         bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw BrokenTest(label: "Create PDF preview bitmap") }
            page.draw(with: .cropBox, to: canvas)
        }
        var ink = 0, orange = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let (r, g, b) = (pixels[i], pixels[i + 1], pixels[i + 2])
            if r < 100 && g < 100 && b < 100 { ink += 1 }
            if r > 165 && g < 120 && b < 75 { orange += 1 }
        }
        try check(ink > 800 && orange > 350, "PDFKit renders the text and coloured rule into real pixels")
    }

    static func verifyDocumentPreviews() throws {
        let data = try sampleDocument()
        if let path = ProcessInfo.processInfo.environment["BUDDHA_SAMPLE_PDF_DIRECTORY"] {
            try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("Studio agenda.pdf"), options: .atomic)
        }
        guard case .pdf(let document) = AttachmentPreview.prepare(Enclosure(name: "agenda.bin", bytes: data)),
              let page = document.page(at: 0) else { throw BrokenTest(label: "Recognise PDF signature") }
        try check(document.pageCount == 1 && !document.isLocked && page.bounds(for: .cropBox).size == CGSize(width: 420, height: 300),
                  "A PDF with a generic extension is recognised by its bytes and has the expected page bounds")
        try check(document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Studio agenda" &&
                  document.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String == "Buddha Mail sample",
                  "Read the sample PDF title and author")
        try check(page.string?.contains("Print samples") == true && page.string?.contains("Next steps") == true,
                  "PDFKit extracts searchable text from the same page it renders")
        try verifyPixels(page)
        let locked = try sampleDocument(locked: true)
        try check(PDFDocument(data: locked)?.isLocked == true, "The synthetic PDF requires a password before preview")
        guard case .unavailable(let reason) = AttachmentPreview.prepare(Enclosure(name: "secure.pdf", bytes: locked))
        else { throw BrokenTest(label: "Password-protected document") }
        try check(reason.contains("password protected"), "Locked PDF explains why a preview is unavailable")
        guard case .unavailable = AttachmentPreview.prepare(Enclosure(name: "invalid.PDF", bytes: Data("not a PDF".utf8))),
              case .unavailable = AttachmentPreview.prepare(Enclosure(name: "invalid", bytes: Data(), mediaType: "application/pdf")),
              case .unavailable = AttachmentPreview.prepare(Enclosure(name: "broken.pdf", bytes: Data("%PDF-1.4\n%%EOF".utf8)))
        else { throw BrokenTest(label: "Reject broken PDF") }
        try check(true, "A filename, MIME declaration or header alone cannot make malformed content a PDF")
        let large = Data(repeating: 0, count: AttachmentPreview.pdfLimit + 1)
        guard case .unavailable(let largeReason) = AttachmentPreview.prepare(Enclosure(name: "large.pdf", bytes: large))
        else { throw BrokenTest(label: "Bound PDF size") }
        try check(largeReason.contains("64 MB"), "Oversized PDFs avoid parsing without altering the original")
        let agenda = "Studio review\n\n1. Layouts and type\n2. Print samples\n3. Next steps"
        let file = Enclosure(name: "Studio agenda.txt", bytes: Data(agenda.utf8))
        guard case .text(let text, false) = AttachmentPreview.prepare(file) else { throw BrokenTest(label: "Plain text preview") }
        try check(text == agenda, "Studio agenda.txt opens directly with all line breaks and content intact")
        let mime = Data("Content-Type: text/plain; charset=iso-8859-1\r\nContent-Disposition: attachment; filename=notes\r\nContent-Transfer-Encoding: base64\r\n\r\nQ2Fm6Q==".utf8)
        let mail = MIME.parse(mime, folder: .inbox, uid: 2, validity: 1, flags: "", partial: false)
        guard let attachment = mail.files.first, case .text(let latin, false) = AttachmentPreview.prepare(attachment)
        else { throw BrokenTest(label: "Typed plain text preview") }
        try check(latin == "Café" && attachment.mediaType == "text/plain", "An extensionless text/plain attachment honours its MIME charset")
        let unicode = Data([0xFF, 0xFE, 65, 0, 66, 0])
        guard case .text(let unicodeValue, false) = AttachmentPreview.prepare(Enclosure(name: "notes.TXT", bytes: unicode))
        else { throw BrokenTest(label: "UTF-16 text preview") }
        try check(unicodeValue == "AB", "UTF-16 text with a byte-order mark opens natively")
        var long = Data(repeating: 65, count: AttachmentPreview.textLimit - 1)
        long.append(Data("🌿 end".utf8))
        guard case .text(let excerpt, true) = AttachmentPreview.prepare(Enclosure(name: "report.txt", bytes: long))
        else { throw BrokenTest(label: "Long text preview") }
        try check(excerpt.utf8.count == AttachmentPreview.textLimit - 1 && !excerpt.contains("�"),
                  "A bounded text preview does not split a Unicode scalar")
        guard case .unavailable = AttachmentPreview.prepare(Enclosure(name: "binary.txt", bytes: Data([65, 0, 70]))),
              case .unavailable = AttachmentPreview.prepare(Enclosure(name: "empty.txt", bytes: Data())),
              case .quickLook = AttachmentPreview.prepare(Enclosure(name: "photo.jpg", bytes: Data([0xFF, 0xD8])))
        else { throw BrokenTest(label: "Fallback handling") }
        try check(true, "Empty or binary text reports a reason while other formats retain Quick Look")
    }
}
