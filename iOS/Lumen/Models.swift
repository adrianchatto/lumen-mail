import Foundation

enum Mailbox:String,CaseIterable,Identifiable,Codable {
    case inbox="Inbox", pins="Pinned", snoozed="Snoozed", drafts="Drafts", sent="Sent", archive="Archive", trash="Trash"
    var id:String { rawValue }
    var systemName:String {
        switch self {
        case .inbox:return "tray"
        case .pins:return "pin"
        case .snoozed:return "clock"
        case .drafts:return "doc"
        case .sent:return "paperplane"
        case .archive:return "archivebox"
        case .trash:return "trash"
        }
    }
    var server:String {
        switch self {
        case .sent:return "Sent Messages"
        case .trash:return "Deleted Messages"
        case .archive:return "Archive"
        default:return "INBOX"
        }
    }
    var source:Mailbox { self == .pins || self == .snoozed ? .inbox : self }
}

enum Swipe:String,Codable,CaseIterable,Identifiable {
    case archive="Archive",trash="Delete",read="Read / unread",pin="Pin / unpin",later="Snooze",off="Off"
    var id:String {rawValue}
    var icon:String {
        switch self {
        case .archive:return "archivebox"
        case .trash:return "trash"
        case .read:return "envelope"
        case .pin:return "pin"
        case .later:return "clock"
        case .off:return "minus"
        }
    }
}
enum Grouping:String,CaseIterable,Identifiable,Codable {
    case pinned="Pinned",people="People",alerts="Notifications",news="Newsletters"
    var id:String {rawValue}
    var icon:String {
        switch self {
        case .pinned:return "pin.fill"
        case .people:return "person.2.fill"
        case .alerts:return "bell.fill"
        case .news:return "newspaper.fill"
        }
    }
}

struct Login:Codable,Equatable {
    let user:String
    let password:String
    func validate() throws {
        guard user.match(#"^[a-zA-Z0-9._+-]+@(icloud|me|mac)\.com$"#) != nil,
              password.match(#"^[a-zA-Z0-9]{4}(-?[a-zA-Z0-9]{4}){3}$"#) != nil else {
            throw MailProblem("Use your primary iCloud Mail address and a 16-character app-specific password from Apple.")
        }
    }
}
struct Enclosure:Identifiable, Codable {
    var id=UUID()
    let name:String
    let bytes:Data
}
struct Draft:Identifiable,Codable {
    var id=UUID()
    var to="",cc="",bcc="",subject="",body="",original="",inReplyTo=""
    var includeOriginal=true
    var files:[Enclosure]=[]
    var modified=Date()
    var empty:Bool { to+cc+bcc+subject+body == "" && files.isEmpty }
}
enum ReplyMode {case reply,all,forward}
struct Message:Identifiable {
    var folder:Mailbox
    var uid:Int,validity:Int
    var id:String { "\(folder.rawValue)-\(validity)-\(uid)" }
    var subject:String
    var sender:String
    var address:String
    var to:String
    var cc:String=""
    var replyTo:String=""
    var mid:String=""
    var date:Date
    var body:String
    var read=false, partial=false, bulk=false, flagged=false
    var files:[Enclosure]=[]
    var links:[URL]=[]
    var label:String {folder == .sent ? to : (sender.isEmpty ? address : sender)}
    var summary:String { String(body.prefix(250)).split(whereSeparator:{$0.isWhitespace}).joined(separator:" ") }
    var group:Grouping {
        let s=(address+" "+subject).lowercased()
        if ["receipt","order","payment","invitation","statement","delivery","verification","password","notification","alert","linkedin.com","code "].contains(where:s.contains){return .alerts}
        if bulk || ["newsletter","weekly","offer","sale","deals","digest","news@","@email."].contains(where:s.contains) || body.suffix(1000).lowercased().contains("unsubscribe"){return .news}
        if ["noreply","no-reply","support@","account@"].contains(where:s.contains){return .alerts}
        return .people
    }
    func respond(_ mode:ReplyMode,as user:String)->Draft {
        var d=Draft()
        let forward=mode == .forward
        let prefix=forward ? "Fwd: " : "Re: "
        d.subject=(subject.lowercased().hasPrefix(prefix.lowercased()) ? "" : prefix)+subject
        if !forward {
            d.to=folder == .sent ? to : (replyTo.isEmpty ? address : replyTo)
            d.inReplyTo=mid
            if mode == .all {
                var skip=Set(MIME.addresses(d.to).map{$0.lowercased()}+[user.lowercased()])
                d.cc=MIME.addresses(to+","+cc).filter{skip.insert($0.lowercased()).inserted}.joined(separator:", ")
            }
        }
        if forward {
            d.original="---------- Forwarded message ----------\nFrom: \(address)\nDate: \(date.formatted())\nTo: \(to)\nSubject: \(subject)\n\n\(body)"
            d.files=files
        } else {
            d.original="On \(date.formatted()), \(address) wrote:\n"+body.components(separatedBy:"\n").map{"> "+$0}.joined(separator:"\n")
        }
        return d
    }
}
struct Preferences:Codable {
    var left:Swipe = .archive
    var right:Swipe = .trash
    var smart=true
    var pins=[String:Bool]()
    var snoozes=[String:Date]()
    var categories=[String:Grouping]()
    var drafts=[Draft]()
}
struct Page { var rows:[Message];var before:Int?;var validity:Int }

extension String {
    func match(_ pattern:String, _ index:Int=0)->String? {
        guard let exp=try? NSRegularExpression(pattern:pattern,options:.caseInsensitive),
              let hit=exp.firstMatch(in:self,range:NSRange(startIndex...,in:self)),
              index<hit.numberOfRanges,let range=Range(hit.range(at:index),in:self) else{return nil}
        return String(self[range])
    }
    func replacing(_ pattern:String,_ value:String)->String {
        replacingOccurrences(of:pattern,with:value,options:[.regularExpression,.caseInsensitive])
    }
    var trimmed:String {trimmingCharacters(in:.whitespacesAndNewlines)}
    var plainLine:String {components(separatedBy:.newlines).joined(separator:" ").trimmed}
}
