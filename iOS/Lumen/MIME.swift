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
        guard let mark=data.range(of:Data("\r\n\r\n".utf8)) ?? data.range(of:Data("\n\n".utf8)) else{return ([:],data)}
        let lines=text(Data(data[..<mark.lowerBound].prefix(131072))).replacing(#"\r?\n[ \t]+"#," ")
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
    static func parse(_ data:Data,folder:Mailbox,uid:Int,validity:Int,flags:String,partial:Bool)->Message {
        let (headers,body)=split(data)
        func field(_ name:String)->String {decoded(headers[name] ?? "")}
        let source=field("from")
        let addr=addresses(source).last ?? ""
        let name=source.components(separatedBy:"<").first?.trimmingCharacters(in:CharacterSet(charactersIn:"\" \t")) ?? ""
        var message=Message(folder:folder,uid:uid,validity:validity,subject:field("subject").isEmpty ? "(No subject)":field("subject"),sender:name,address:addr,to:addresses(field("to")).joined(separator:", "),cc:addresses(field("cc")).joined(separator:", "),replyTo:addresses(field("reply-to")).joined(separator:", "),mid:field("message-id"),date:date(field("date")),body:"",read:flags.lowercased().contains("\\seen"),partial:partial,bulk:headers["list-unsubscribe"] != nil || headers["list-id"] != nil,flagged:flags.lowercased().contains("\\flagged"))
        var plain="",html="",parts=0
        func part(_ fields:[String:String],_ bytes:Data,_ depth:Int) {
            parts+=1
            guard depth<10 && parts<160 else{return}
            let type=fields["content-type"] ?? "text/plain"
            let disposition=fields["content-disposition"] ?? ""
            if type.lowercased().hasPrefix("multipart/"),let boundary=type.match(#"boundary\s*=\s*"?([^";\r\n]+)"#,1)?.trimmed,!boundary.isEmpty {
                let delimiter=Data(("--"+boundary).utf8)
                var next=bytes.range(of:delimiter)
                while let marker=next,parts<160 {
                    var i=marker.upperBound
                    if bytes[i...].starts(with:[45,45]){break}
                    if bytes[i...].starts(with:[13,10]){i+=2}
                    else if bytes[i...].starts(with:[10]){i+=1}
                    next=bytes.range(of:delimiter,in:i..<bytes.endIndex)
                    var end=next?.lowerBound ?? bytes.endIndex
                    if end>i && bytes[end-1]==10{end-=1}
                    if end>i && bytes[end-1]==13{end-=1}
                    if end>i {
                        let (h,b)=split(Data(bytes[i..<end]))
                        part(h,b,depth+1)
                    }
                }
                return
            }
            var raw=bytes
            let transfer=fields["content-transfer-encoding"]?.lowercased()
            if transfer=="base64" {
                var base=Data(bytes.filter{!([9,10,13,32] as [UInt8]).contains($0)})
                if partial {base=Data(base.prefix(base.count-base.count%4))}
                guard let d=Data(base64Encoded:base,options:.ignoreUnknownCharacters) else{return}
                raw=d
            }else if transfer=="quoted-printable"{raw=qp(bytes)}
            let file=(disposition+";"+type).match(#"(?:filename|name)\*?\s*=\s*"?([^";\r\n]+)"#,1)
            if file != nil || disposition.lowercased().hasPrefix("attachment") {
                let hint=decoded((file ?? "Attachment").replacing(#"^utf-8''"#,""))
                let safe=(hint.removingPercentEncoding ?? hint).replacing(#"[/\\:\x00-\x1f]"#,"_")
                message.files.append(Enclosure(name:safe.isEmpty ? "Attachment":String(safe.prefix(150)),bytes:partial ? Data():raw))
            }else if type.lowercased().hasPrefix("text/"){
                let charset=type.match(#"charset\s*=\s*"?([^";\s]+)"#,1) ?? ""
                let content=text(Data(raw.prefix(1_500_000)),charset).replacingOccurrences(of:"\r\n",with:"\n")
                if type.lowercased().hasPrefix("text/html") && html.isEmpty {html=content}
                if type.lowercased().hasPrefix("text/plain") && plain.isEmpty {plain=content.trimmed}
            }
        }
        part(headers,body,0)
        message.body=plain.isEmpty ? htmlText(html):plain
        let linkText=plain.isEmpty ? html.replacingOccurrences(of:"&amp;",with:"&") : plain
        if let rx=try? NSRegularExpression(pattern:plain.isEmpty ? #"(?i)href\s*=\s*["'](https?://[^"'\s]{1,2048})"# : #"(https?://[^\s<>"']{1,2048})"#) {
            for hit in rx.matches(in:linkText,range:NSRange(linkText.startIndex...,in:linkText)).prefix(24) {
                if let r=Range(hit.range(at:1),in:linkText),let url=URL(string:String(linkText[r])),url.host != nil,url.user==nil,url.password==nil,!message.links.contains(url){message.links.append(url)}
            }
        }
        return message
    }
}
