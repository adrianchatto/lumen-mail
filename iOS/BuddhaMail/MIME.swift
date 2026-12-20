import Foundation

enum MIME {
    static let addrPattern = #"[A-Za-z0-9_%+.!#$&'*/=?^~-]+@[a-zA-Z0-9.-]+\.[A-Za-z]{2,63}"#
    static func addresses(_ value:String)->[String] {
        guard let rx=try? NSRegularExpression(pattern:addrPattern) else{return []}
        return rx.matches(in:value,range:NSRange(value.startIndex...,in:value)).compactMap { hit in
            Range(hit.range,in:value).map{String(value[$0])}
        }
    }
    static func text(_ raw:Data,_ charset:String="")->String {
        let encoding:String.Encoding
        switch charset.lowercased() {
        case "iso-8859-1","latin1":encoding = .isoLatin1
        case "windows-1252":encoding = .windowsCP1252
        case "utf-16":encoding = .utf16
        default:encoding = .utf8
        }
        return String(data:raw,encoding:encoding) ?? String(decoding:raw,as:UTF8.self)
    }
    static func qp(_ source:Data)->Data {
        let a=[UInt8](source)
        var result=Data(),i=0
        func digit(_ c:UInt8)->UInt8? {
            switch c {case 48...57:return c-48;case 65...70:return c-55;case 97...102:return c-87;default:return nil}
        }
        while i<a.count {
            if a[i]==61 && i+1<a.count {
                if a[i+1]==10{i+=2;continue}
                if i+2<a.count {
                    if a[i+1]==13 && a[i+2]==10{i+=3;continue}
                    if let h=digit(a[i+1]),let l=digit(a[i+2]){result.append(h*16+l);i+=3;continue}
                }
            }
            result.append(a[i]);i+=1
        }
        return result
    }
    static func decoded(_ value:String)->String {
        var s=value.replacing(#"(\?=)\s+(=\?)"#,"$1$2")
        guard let rx=try? NSRegularExpression(pattern:#"=\?([^? ]+)\?([bBqQ])\?([^?]*)\?="#) else{return value}
        let original=s
        let found=rx.matches(in:original,range:NSRange(original.startIndex...,in:original))
        let ns=original as NSString
        let output=NSMutableString(string:s)
        for hit in found.prefix(300).reversed(){
            let payload=ns.substring(with:hit.range(at:3))
            let base=ns.substring(with:hit.range(at:2)).lowercased()=="b"
            let raw=base ? Data(base64Encoded:payload) : qp(Data(payload.replacingOccurrences(of:"_",with:" ").utf8))
            if let raw{output.replaceCharacters(in:hit.range,with:text(raw,ns.substring(with:hit.range(at:1))))}
        }
        s=output as String
        return s.plainLine
    }
    static func split(_ data:Data)->([String:String],Data){
        let header = data.prefix(131_076)
        let crlf = header.range(of: Data("\r\n\r\n".utf8))
        let lf = header.range(of: Data("\n\n".utf8))
        guard let mark = [crlf, lf].compactMap({ $0 }).min(by: { $0.lowerBound < $1.lowerBound })
        else { return ([:], data) }
        let lines=text(Data(data[..<mark.lowerBound])).replacing(#"\r?\n[ \t]+"#," ")
        var h=[String:String]()
        for l in lines.split(whereSeparator:{$0.isNewline}) {
            guard let idx=l.firstIndex(of:":") else{continue}
            let key=l[..<idx].lowercased()
            if h[key]==nil {h[key]=String(l[l.index(after:idx)...]).trimmed}
        }
        return (h,Data(data[mark.upperBound...]))
    }
    static func date(_ s:String)->Date {
        let date=s.replacing(#"^\w{3},\s*"#,"").replacing(#"\s*\(.*\)$"#,"").trimmed
        let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX")
        for fmt in ["d MMM yyyy HH:mm:ss Z","d MMM yyyy HH:mm Z","d MMM yyyy HH:mm:ss z"] {
            f.dateFormat=fmt
            if let d=f.date(from:date){return d}
        }
        return .distantPast
    }
    static func htmlText(_ s:String)->String {
        var v=s.replacing(#"(?is)<(script|style|head|svg|noscript)\b[^>]*>.*?</\1\s*>"#,"")
            .replacing(#"(?is)<!--.*?-->"#,"").replacing(#"\s+"#," ")
            .replacing(#"(?i)<(?:br|/p|/tr|/div|/li|/h[1-6])\b[^>]*>"#,"\n")
            .replacing(#"<[^>]{0,4096}>"#," ")
        for (find,value) in [("&nbsp;"," "),("&gt;",">"),("&lt;","<"),("&quot;","\""),("&apos;","'"),("&rsquo;","’"),("&ndash;","–"),("&mdash;","—"),("&amp;","&")] {
            v=v.replacingOccurrences(of:find,with:value)
        }
        if let rx=try? NSRegularExpression(pattern:#"&#(x?[a-fA-F0-9]{1,8});"#){
            let ns=v as NSString, out=NSMutableString(string:v)
            for m in rx.matches(in:v,range:NSRange(v.startIndex...,in:v)).prefix(8000).reversed() {
                let digits=ns.substring(with:m.range(at:1))
                let hex=digits.hasPrefix("x")
                if let n=UInt32(hex ? String(digits.dropFirst()):digits,radix:hex ? 16:10),let code=UnicodeScalar(n){
                    out.replaceCharacters(in:m.range,with:String(code))
                }
            }
            v=out as String
        }
        return v.replacing(#"[ \t]+"#," ").replacing(#" *\n *"#,"\n").replacing(#"\n{3,}"#,"\n\n").trimmed
    }
    static let maximumHTMLBytes = 1_500_000
    static let maximumInlineImageBytes = 3_000_000
    static let maximumInlineImageTotal = 8_000_000
    private static let inlineTypes: Set<String> = ["image/png", "image/jpeg", "image/jpg", "image/gif", "image/webp"]

    private struct HTMLPart {
        let text: String
        let fitsReader: Bool
    }

    private struct BodyParts {
        var plain = ""
        var html: HTMLPart?
        var inlineImages: [String: Data] = [:]

        mutating func keepImages(_ images: [String: Data]) {
            inlineImages.merge(images) { first, _ in first }
        }
    }

    private static func kind(_ header: String) -> String {
        header.components(separatedBy: ";")[0].trimmed.lowercased()
    }

    private static func parameter(_ name: String, in header: String) -> String? {
        let key = NSRegularExpression.escapedPattern(for: name)
        let prefix = #"(?:^|;)\s*"# + key + #"\s*=\s*"#
        if let quoted = header.match(prefix + #""((?:\\.|[^"\\])*)""#, 1) {
            return quoted.replacing(#"\\(.)"#, "$1")
        }
        return header.match(prefix + #"([^;\r\n]+)"#, 1)?.trimmed
    }

    private static func contentID(_ raw: String) -> String {
        let trimmed = raw.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        return trimmed.utf8.count <= 512 ? trimmed.lowercased() : ""
    }

    private static func transferDecoded(_ bytes: Data, _ fields: [String: String], partial: Bool) -> Data? {
        switch fields["content-transfer-encoding"]?.trimmed.lowercased() {
        case "base64":
            var base = Data(bytes.filter { $0 != 9 && $0 != 10 && $0 != 13 && $0 != 32 })
            if partial { base.removeLast(base.count % 4) }
            return Data(base64Encoded: base, options: .ignoreUnknownCharacters)
        case "quoted-printable":
            return qp(bytes)
        default:
            return bytes
        }
    }

    private static func nextBoundary(in bytes: Data, delimiter: Data, from start: Int)
        -> (start: Int, after: Int, closing: Bool)? {
        var cursor = start
        while cursor < bytes.endIndex,
              let marker = bytes.range(of: delimiter, in: cursor..<bytes.endIndex) {
            cursor = marker.upperBound
            guard marker.lowerBound == bytes.startIndex || bytes[marker.lowerBound - 1] == 10 else { continue }
            var end = marker.upperBound
            let closing = bytes[end...].starts(with: [45, 45])
            if closing { end += 2 }
            while end < bytes.endIndex && (bytes[end] == 32 || bytes[end] == 9) { end += 1 }
            if bytes[end...].starts(with: [13, 10]) { return (marker.lowerBound, end + 2, closing) }
            if bytes[end...].starts(with: [10]) { return (marker.lowerBound, end + 1, closing) }
            if end == bytes.endIndex && closing { return (marker.lowerBound, end, true) }
        }
        return nil
    }

    static func parse(_ data:Data,folder:Mailbox,uid:Int,validity:Int,flags:String,partial:Bool)->Message {
        let (headers,body)=split(data)
        func field(_ name:String)->String {decoded(headers[name] ?? "")}
        let source=field("from")
        let addr=addresses(source).last ?? ""
        let name=source.components(separatedBy:"<").first?.trimmingCharacters(in:CharacterSet(charactersIn:"\" \t")) ?? ""
        var message=Message(folder:folder,uid:uid,validity:validity,subject:field("subject").isEmpty ? "(No subject)":field("subject"),sender:name,address:addr,to:addresses(field("to")).joined(separator:", "),cc:addresses(field("cc")).joined(separator:", "),replyTo:addresses(field("reply-to")).joined(separator:", "),mid:field("message-id"),date:date(field("date")),body:"",read:flags.lowercased().contains("\\seen"),partial:partial,bulk:headers["list-unsubscribe"] != nil || headers["list-id"] != nil,flagged:flags.lowercased().contains("\\flagged"))
        var parts = 0
        var inlineBytes = 0
        func part(_ fields: [String: String], _ bytes: Data, _ depth: Int, related: Bool, root: Bool = false) -> BodyParts {
            guard depth < 10, parts < 160 else { return BodyParts() }
            parts += 1
            let type = fields["content-type"] ?? "text/plain"
            let media = kind(type)
            let disposition = fields["content-disposition"] ?? ""
            let file = parameter("filename*", in: disposition) ?? parameter("filename", in: disposition)
                ?? parameter("name*", in: type) ?? parameter("name", in: type)
            let cid = contentID(fields["content-id"] ?? "")
            let attached = kind(disposition) == "attachment"
            let inline = !attached && !cid.isEmpty && inlineTypes.contains(media)
                && (related || kind(disposition) == "inline" || file == nil)
            if attached || media == "application/pdf" || (file != nil && !inline && !root) {
                guard let raw = partial ? Data() : transferDecoded(bytes, fields, partial: false) else { return BodyParts() }
                let hint = decoded((file ?? (media == "application/pdf" ? "Attachment.pdf" : "Attachment")).replacing(#"^utf-8'[^']*'"#, ""))
                let safe = (hint.removingPercentEncoding ?? hint).replacing(#"[/\\:\x00-\x1f]"#, "_")
                message.files.append(Enclosure(name: safe.isEmpty ? "Attachment" : String(safe.prefix(150)), bytes: raw,
                                               mediaType: media, charset: parameter("charset", in: type)))
                return BodyParts()
            }
            if media.hasPrefix("multipart/"), let boundary = parameter("boundary", in: type),
               !boundary.isEmpty, boundary.utf8.count <= 200, !boundary.contains(where: \.isNewline) {
                var result = BodyParts()
                let isRelated = media == "multipart/related"
                let start = parameter("start", in: type).map(contentID)
                var foundRoot = false
                var fallbackRoot: BodyParts?
                let delimiter = Data(("--" + boundary).utf8)
                var marker = nextBoundary(in: bytes, delimiter: delimiter, from: bytes.startIndex)
                while let current = marker, !current.closing, parts < 160 {
                    marker = nextBoundary(in: bytes, delimiter: delimiter, from: current.after)
                    var end = marker?.start ?? bytes.endIndex
                    if end > current.after && bytes[end - 1] == 10 { end -= 1 }
                    if end > current.after && bytes[end - 1] == 13 { end -= 1 }
                    let (h, b) = split(Data(bytes[current.after..<end]))
                    let rootID = contentID(h["content-id"] ?? "")
                    let childIsRoot = isRelated && !foundRoot && (start == nil || start == rootID)
                    let child = part(h, b, depth + 1, related: isRelated || related, root: childIsRoot)
                    if isRelated {
                        if childIsRoot {
                            foundRoot = true
                            result.plain = child.plain
                            result.html = child.html
                        }
                        if fallbackRoot == nil && (!child.plain.isEmpty || child.html != nil) {
                            fallbackRoot = child
                        }
                        result.keepImages(child.inlineImages)
                    } else if media == "multipart/alternative" {
                        if !child.plain.isEmpty { result.plain = child.plain }
                        if child.html != nil {
                            result.html = child.html
                            result.inlineImages = child.inlineImages
                        }
                    } else {
                        // A mixed body keeps its original first plain and HTML representations.
                        if result.plain.isEmpty { result.plain = child.plain }
                        if result.html == nil { result.html = child.html }
                        result.keepImages(child.inlineImages)
                    }
                }
                if isRelated, result.plain.isEmpty, result.html == nil, let fallbackRoot {
                    result.plain = fallbackRoot.plain
                    result.html = fallbackRoot.html
                }
                return result
            }
            if inline {
                guard !partial, bytes.count <= maximumInlineImageBytes * 2,
                      let raw = transferDecoded(bytes, fields, partial: false),
                      !raw.isEmpty, raw.count <= maximumInlineImageBytes,
                      inlineBytes + raw.count <= maximumInlineImageTotal else { return BodyParts() }
                inlineBytes += raw.count
                return BodyParts(inlineImages: [cid: raw])
            }
            guard media == "text/plain" || media == "text/html",
                  let raw = transferDecoded(Data(bytes.prefix(maximumHTMLBytes * 4)), fields, partial: partial || bytes.count > maximumHTMLBytes * 4)
            else { return BodyParts() }
            let charset = parameter("charset", in: type) ?? ""
            let content = text(Data(raw.prefix(maximumHTMLBytes)), charset)
                .replacingOccurrences(of: "\r\n", with: "\n")
            if media == "text/html", !content.trimmed.isEmpty {
                let fitsReader = raw.count <= maximumHTMLBytes && content.utf8.count <= maximumHTMLBytes
                return BodyParts(html: HTMLPart(text: content, fitsReader: fitsReader))
            }
            return media == "text/plain" ? BodyParts(plain: content.trimmed) : BodyParts()
        }
        let bodyParts = part(headers, body, 0, related: false)
        let plain = bodyParts.plain
        let html = bodyParts.html?.text ?? ""
        message.body = plain.isEmpty ? htmlText(html) : plain
        if !partial, let rich = bodyParts.html, rich.fitsReader {
            message.htmlBody = rich.text
            message.inlineImages = bodyParts.inlineImages
        }
        let linkText=plain.isEmpty ? html.replacingOccurrences(of:"&amp;",with:"&") : plain
        if let rx=try? NSRegularExpression(pattern:plain.isEmpty ? #"(?i)href\s*=\s*["'](https?://[^"'\s]{1,2048})"# : #"(https?://[^\s<>"']{1,2048})"#) {
            for hit in rx.matches(in:linkText,range:NSRange(linkText.startIndex...,in:linkText)).prefix(24) {
                if let r=Range(hit.range(at:1),in:linkText),let url=URL(string:String(linkText[r])),url.host != nil,url.user==nil,url.password==nil,!message.links.contains(url){message.links.append(url)}
            }
        }
        return message
    }
}
