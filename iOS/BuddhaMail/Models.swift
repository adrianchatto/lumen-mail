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
    var mediaType: String?
    var charset: String?
}
struct Draft:Identifiable,Codable {
    var id=UUID()
    var to="",cc="",bcc="",subject="",body="",original="",inReplyTo=""
    var trackReply: Bool?
    var from:String?
    var inheritedSubject: String?
    var sourceMessageID: String?
    var responseMode: ReplyMode?
    var includeOriginal=true
    var files:[Enclosure]=[]
    var modified=Date()
    var empty:Bool {
        to.isEmpty && cc.isEmpty && bcc.isEmpty && subject.isEmpty && body.isEmpty
            && original.isEmpty && from == nil && trackReply != true && files.isEmpty
    }
}
extension Draft {
    var needsAttachmentReminder: Bool {
        guard files.isEmpty else { return false }
        var text = [String]()
        let legacyReply = inheritedSubject == nil && !original.isEmpty &&
            subject.range(of: #"(?i)^\s*(?:re|fwd?):"#, options: .regularExpression) != nil
        if subject != inheritedSubject && !legacyReply { text.append(subject) }
        // The original reply/forward is held separately. Also ignore pasted
        // quotation blocks, signatures and inherited headers in the editor.
        for line in body.components(separatedBy: .newlines) {
            let trimmed = line.trimmed
            if trimmed.hasPrefix(">") { continue }
            if trimmed == "--" || trimmed.range(of: #"(?i)^(?:on .+ wrote:|[- ]*(?:original|forwarded) message[- ]*|begin forwarded message:)$"#, options: .regularExpression) != nil { break }
            text.append(trimmed)
        }
        let negative = #"(?i)\b(?:no (?:files? )?attach(?:ed|ments?)|without (?:an? |any )?attachments?|not (?:an? )?attach(?:ed|ing|ments?)|nothing (?:is )?attached|(?:do not|don’t|don't) attach|(?:haven't|haven’t|didn't|didn’t) attach(?:ed)?)\b"#
        let requests = #"(?i)\b(?:(?:please|kindly|(?:could|would|can|will) you(?: please)?(?: mind)?)\s+(?:attach(?:ing)?\b|(?:send|forward|share|include)\b[^.?!\n]{0,100}\bas (?:an? )?attachments?\b)|(?:please |kindly )?(?:let me know|tell me) if (?:you|i) should attach\b)"#
        let mention = #"(?i)\b(?:attach(?:ed|ing|ments?)?|enclos(?:ed|ing|ures?)|please find (?:the |my |our |your )?(?:file|document|pdf|spreadsheet|invoice|report)|(?:i[’']?ve |i have |we have |we[’']?ve )?included (?:an? |the |my |our )?(?:files?|pdfs?|documents?|spreadsheets?))\b"#
        return text.contains { line in
            let clean = line.replacingOccurrences(of: requests, with: "", options: .regularExpression)
                .replacingOccurrences(of: negative, with: "", options: .regularExpression)
            return clean.range(of: mention, options: .regularExpression) != nil
        }
    }
}

enum ReplyMode: String, Codable {case reply,all,forward}
struct Message:Identifiable, Codable {
    var folder:Mailbox
    var uid:Int,validity:Int
    var id: String {
        let location = serverFolder.map { "custom:" + Data($0.utf8).base64EncodedString() } ?? folder.rawValue
        return "\(location)-\(validity)-\(uid)"
    }
    var subject:String
    var sender:String
    var address:String
    var to:String
    var cc:String=""
    var replyTo:String=""
    var deliveryAddress: String? = nil
    var mid:String=""
    var date:Date
    var body:String
    // Keep body as the plain-text fallback. HTML is an optional rendering input.
    var htmlBody:String? = nil
    var inlineImages:[String:Data] = [:]
    // Server folder is retained separately from the UI mailbox so custom folders
    // never collapse to a built-in folder or change the message identity.
    var serverFolder:String? = nil
    var sourceServerPath: String? = nil
    var snoozeKeyword: String? = nil
    var desk: Bool? = nil
    var replyIDs: [String]? = nil
    var isInbox: Bool { folder == .inbox && serverFolder == nil }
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
        d.sourceMessageID = id
        d.responseMode = mode
        let prefix=forward ? "Fwd: " : "Re: "
        d.subject=(subject.lowercased().hasPrefix(prefix.lowercased()) ? "" : prefix)+subject
        d.inheritedSubject = d.subject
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
struct SharedSnooze {
    static let prefix = "$LumenSnooze-v1-"
    let keyword: String
    let revision: Int64
    let wakeSeconds: Int64

    var wake: Date? { wakeSeconds == 0 ? nil : Date(timeIntervalSince1970: Double(wakeSeconds)) }

    init?(keyword: String) {
        guard keyword.lowercased().hasPrefix(Self.prefix.lowercased()) else { return nil }
        let parts = keyword.dropFirst(Self.prefix.count).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0 >= "0" && $0 <= "9" } }),
              let revision = Int64(parts[0]), (1...9_999_999_999_999).contains(revision),
              let wake = Int64(parts[1]), (0...4_102_444_800).contains(wake) else { return nil }
        self.init(revision: revision, wakeSeconds: wake)
    }

    init(revision: Int64, wakeSeconds: Int64) {
        self.revision = revision
        self.wakeSeconds = wakeSeconds
        keyword = Self.prefix + "\(revision)-\(wakeSeconds)"
    }

    static func states(in flags: String) -> [Self] {
        guard let flagList = flags.match(#"\bFLAGS[ ]*\(([^)]*)\)"#, 1) else { return [] }
        return flagList.split(whereSeparator: \.isWhitespace).compactMap { Self(keyword: String($0)) }
            .sorted { ($0.revision, $0.wakeSeconds) < ($1.revision, $1.wakeSeconds) }
    }
}

struct Preferences:Codable {
    var zen = ZenWork()
    var left:Swipe = .trash
    var right:Swipe = .archive
    var showSwipeMigrationNotice = false
    var smart=true
    var pins=[String:Bool]()
    var snoozes=[String:Date]()
    var categories=[String:Grouping]()
    var drafts=[Draft]()
    var archiveMarksRead=true
    var aliases=[String]()
    var defaultFrom:String?
    var appearance:Appearance = .system
    // Sender history stays local. Explicit choices sync by exact sender domain.
    // decisions are "allowed", "declined", or "pending".
    var domainReview=DomainReview()

    enum CodingKeys:String, CodingKey {
        case left,right,smart,pins,snoozes,categories,drafts,zen
        case swipeLayoutVersion, showSwipeMigrationNotice
        case archiveMarksRead, aliases, defaultFrom, appearance
        // Existing macOS-shaped names are accepted during migration.
        case markReadOnArchive, theme, domainReview
    }

    init() {}

    init(from decoder:Decoder) throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        zen=(try? c.decode(ZenWork.self,forKey:.zen)) ?? ZenWork()
        if (try c.decodeIfPresent(Int.self,forKey:.swipeLayoutVersion) ?? 0) >= 1 {
            left=try c.decodeIfPresent(Swipe.self,forKey:.left) ?? .trash
            right=try c.decodeIfPresent(Swipe.self,forKey:.right) ?? .archive
            showSwipeMigrationNotice=try c.decodeIfPresent(Bool.self,forKey:.showSwipeMigrationNotice) ?? false
        } else {
            left=try c.decodeIfPresent(Swipe.self,forKey:.left) ?? .archive
            right=try c.decodeIfPresent(Swipe.self,forKey:.right) ?? .trash
            // Older preferences stored the default and an explicitly selected Trash alike.
            // Move the gesture to Archive and let users restore tap-only Trash in Settings.
            if left == .archive && right == .trash {
                right = .archive
                left = .trash
                showSwipeMigrationNotice = true
            }
        }
        smart=try c.decodeIfPresent(Bool.self,forKey:.smart) ?? true
        pins=try c.decodeIfPresent([String:Bool].self,forKey:.pins) ?? [:]
        snoozes=try c.decodeIfPresent([String:Date].self,forKey:.snoozes) ?? [:]
        categories=try c.decodeIfPresent([String:Grouping].self,forKey:.categories) ?? [:]
        drafts=try c.decodeIfPresent([Draft].self,forKey:.drafts) ?? []
        archiveMarksRead=try c.decodeIfPresent(Bool.self,forKey:.archiveMarksRead)
            ?? c.decodeIfPresent(Bool.self,forKey:.markReadOnArchive) ?? true
        aliases=(try c.decodeIfPresent([String].self,forKey:.aliases) ?? []).compactMap(Self.validAlias)
        defaultFrom=Self.validAlias(try c.decodeIfPresent(String.self,forKey:.defaultFrom) ?? "")
        if let value=try c.decodeIfPresent(Appearance.self,forKey:.appearance) { appearance=value }
        else if let value=try c.decodeIfPresent(String.self,forKey:.theme), let parsed=Appearance(rawValue:value.lowercased()) { appearance=parsed }
        else { appearance = .system }
        if let value=try? c.decode(DomainReview.self,forKey:.domainReview) {
            domainReview=value
        } else if let legacy=try? c.decode(LegacyDomainReview.self,forKey:.domainReview) {
            domainReview=DomainReview(decisions:legacy.decisions,known:Set(legacy.known.keys),seeded:legacy.seeded || legacy.seededInbox)
        } else {
            domainReview=DomainReview()
        }
    }

    func encode(to encoder:Encoder) throws {
        var c=encoder.container(keyedBy:CodingKeys.self)
        try c.encode(zen,forKey:.zen)
        try c.encode(left,forKey:.left); try c.encode(right,forKey:.right)
        try c.encode(1,forKey:.swipeLayoutVersion)
        try c.encode(showSwipeMigrationNotice,forKey:.showSwipeMigrationNotice)
        try c.encode(smart,forKey:.smart); try c.encode(pins,forKey:.pins)
        try c.encode(snoozes,forKey:.snoozes); try c.encode(categories,forKey:.categories)
        try c.encode(drafts,forKey:.drafts); try c.encode(archiveMarksRead,forKey:.archiveMarksRead)
        try c.encode(aliases,forKey:.aliases); try c.encodeIfPresent(defaultFrom,forKey:.defaultFrom)
        try c.encode(appearance,forKey:.appearance); try c.encode(domainReview,forKey:.domainReview)
    }

    private static func validAlias(_ raw:String?) -> String? {
        guard let raw else { return nil }
        let value=raw.trimmed.lowercased()
        return ReviewAddress.isValid(value) ? value : nil
    }
}

enum Appearance:String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id:String { rawValue }
}

struct DomainReview:Codable, Equatable {
    var decisions=[String:String]()
    var known=Set<String>()
    var seeded=false
    var seededInbox=false
    var cursorValidity=""
    var cursorUID=0
    var sharedDecisions: [String: SenderDecision]?
    var restoredFamiliar: Set<String>?

    func status(sender:String, ownAddresses:[String]=[]) -> String {
        guard let host=ReviewAddress.domain(of:sender) else { return "allowed" }
        let own=Set(ownAddresses.compactMap{ReviewAddress.validAddress($0)})
        if own.contains(sender.trimmed.lowercased()) { return "allowed" }
        if decisions[host] == "pending", restoredFamiliar?.contains(host) == true { return "allowed" }
        if let value=decisions[host] { return value }
        return known.contains(host) ? "allowed" : "pending"
    }

    mutating func decide(_ domain:String, _ decision:String) {
        guard let host=ReviewAddress.normalizeDomain(domain), ["allowed","declined","pending"].contains(decision) else { return }
        var events = sharedDecisions ?? [:]
        let prior = events[host]?.ms ?? 0
        let timestamp = max(SenderDecision.now, prior < Int64.max ? prior + 1 : 0)
        events[host] = SenderDecision(domain: host, decision: decision, ms: timestamp,
                                      id: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased())
        sharedDecisions = events
        decisions[host] = decision
        restoredFamiliar?.remove(host)
    }

    mutating func ingest(_ rows: [Message], box: String, customFolder: Bool = false,
                         older: Bool = false, ownAddresses: [String] = [],
                         validity: Int? = nil, priorRows: [Message] = []) {
        let own = Set(ownAddresses.map { $0.trimmed.lowercased() })
        func senderDomain(_ row: Message) -> String? {
            guard !own.contains(row.address.trimmed.lowercased()) else { return nil }
            return ReviewAddress.domain(of: row.address)
        }
        func historyEligible(_ name: String) -> Bool {
            !["trash", "deleted messages", "junk", "spam", "sent", "sent messages", "drafts", "local"].contains(name.lowercased())
        }

        if !seeded {
            for row in priorRows where historyEligible(row.serverFolder ?? row.folder.rawValue) {
                if let domain = senderDomain(row) { known.insert(domain) }
            }
            seeded = true
        }
        guard !customFolder, box.caseInsensitiveCompare("Inbox") == .orderedSame else {
            if historyEligible(box) {
                for row in rows {
                    if let domain = senderDomain(row), decisions[domain] == nil { known.insert(domain) }
                }
            }
            return
        }

        let currentValidity = validity.map(String.init) ?? ""
        let priorInbox = priorRows.filter { $0.folder == .inbox && $0.serverFolder == nil }
        let fresh = !older && !seededInbox && cursorValidity.isEmpty && priorInbox.isEmpty
        let sameValidity = currentValidity == cursorValidity
        for row in rows {
            guard let domain = senderDomain(row), decisions[domain] == nil else { continue }
            if fresh || older {
                known.insert(domain)
            } else if (!sameValidity || row.uid > cursorUID) && !known.contains(domain) {
                decisions[domain] = "pending"
            }
        }
        let priorUID = priorInbox.filter { String($0.validity) == currentValidity }.map(\.uid).max() ?? 0
        cursorUID = max(sameValidity ? cursorUID : 0, priorUID, rows.map(\.uid).max() ?? 0)
        cursorValidity = currentValidity
        seededInbox = true
    }
}

private struct LegacyDomainReview:Codable {
    var decisions=[String:String](), known=[String:Bool](), seeded=false, seededInbox=false
    enum CodingKeys:String,CodingKey { case decisions,known,seeded,seededInbox }
    init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        decisions=try c.decodeIfPresent([String:String].self,forKey:.decisions) ?? [:]
        known=try c.decodeIfPresent([String:Bool].self,forKey:.known) ?? [:]
        seeded=try c.decodeIfPresent(Bool.self,forKey:.seeded) ?? false
        seededInbox=try c.decodeIfPresent(Bool.self,forKey:.seededInbox) ?? false
    }
}

enum ReviewAddress {
    static func normalizeDomain(_ value: String) -> String? {
        let candidate = value.lowercased()
        let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
            .union(CharacterSet(charactersIn: "%/@\\:?#[ ]<>"))
        guard !candidate.isEmpty, candidate.rangeOfCharacter(from: forbidden) == nil else { return nil }
        let input = candidate.hasSuffix(".") ? String(candidate.dropLast()) : candidate
        guard !input.contains(".."), !input.hasPrefix("."), !input.hasSuffix("."),
              let host = URL(string: "http://" + input + "/")?.host?.lowercased(),
              host.utf8.count <= 253, host.contains("."),
              host.split(separator: ".").allSatisfy({
                  String($0).match(#"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$"#) != nil
              }) else { return nil }
        return host
    }
    static func validAddress(_ value: String) -> String? { isValid(value) ? value.trimmed.lowercased() : nil }
    static func domain(of address: String) -> String? {
        let parts = address.trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[0].contains(where: {
            $0.isWhitespace || $0 == "<" || $0 == ">"
        }) else { return nil }
        return normalizeDomain(String(parts[1]))
    }
    static func isValid(_ address: String) -> Bool {
        guard domain(of: address) != nil else { return false }
        return address.trimmed.match(#"^[a-z0-9.!#$&'*+/=?^_`{|}~-]+@[a-z0-9.-]+$"#) != nil
    }
    static func validatedAliases(_ values:[String], limit:Int=20) -> [String] {
        Array(values.map{$0.trimmed.lowercased()}.filter(isValid).reduce(into:[String]()) { result,value in
            if !result.contains(where:{$0.caseInsensitiveCompare(value) == .orderedSame}) { result.append(value) }
        }.prefix(limit))
    }
    static func receivingAddress(user:String, aliases:[String], preferred:String?=nil) -> String {
        let available=validatedAliases(([user]+aliases))
        if let preferred, let exact=available.first(where:{$0.caseInsensitiveCompare(preferred) == .orderedSame}) { return exact }
        return available.first ?? user
    }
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

enum ZenFeature: String, CaseIterable, Identifiable {
    // Keep this order identical to the desktop settings wire format.
    case focus = "One message at a time", today = "Today’s three priorities"
    case wait = "Follow up on sent mail", remember = "Don’t let me forget", desk = "Back at my desk"
    case timer = "Five-minute sessions", quiet = "Quiet delivery", drafts = "Unfinished drafts"
    case art = "Progress illustrations", counts = "Hide inbox counts", smart = "Next steps and smart snooze"
    var id: String { rawValue }
}
struct ZenOptions: Codable, Equatable {
    var enabled = false
    var disabled = Set<String>()
    var days = 3, minutes = 30
    var revision: Int64 = 0
    func has(_ feature: ZenFeature) -> Bool { enabled && !disabled.contains(feature.rawValue) }
    init() {}
    var wire: String {
        let bits = (enabled ? "1" : "0") + ZenFeature.allCases.map { disabled.contains($0.rawValue) ? "0" : "1" }.joined()
        return "1-\(revision)-\(bits)-\(days)-\(minutes)"
    }
    init?(wire: String) {
        guard wire.match(#"^1-[0-9]{13}-[01]{12}-(1|2|3|5|7)-(15|30|60)$"#) == wire else { return nil }
        let fields = wire.split(separator: "-")
        guard fields.count == 5, let stamp = Int64(fields[1]), let delay = Int(fields[3]), let interval = Int(fields[4]),
              stamp < Int64(Date().timeIntervalSince1970*1000)+86_400_000 else { return nil }
        revision=stamp; days=delay; minutes=interval; enabled=fields[2].first == "1"
        for (feature,bit) in zip(ZenFeature.allCases,fields[2].dropFirst()) where bit == "0" { disabled.insert(feature.rawValue) }
    }
}
struct ZenEntry: Codable, Identifiable {
    let id: String
    let subject: String
    var mid = ""
    var note = ""
    var priority: Date?
    var due: Date?
}
struct ZenWork: Codable {
    var options = ZenOptions()
    var pending = false
    var todos: [ZenEntry] = []
    var dismissedPriorities: Set<String>?
    var waiting: [ZenEntry] = []
    var snoozes = [String:Int]()
    var deferred = [String:Date]()
    var vip = ""
    var vipAddresses: Set<String> {
        Set(vip.lowercased().split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init))
    }
    func held(_ m: Message, pinned: Bool) -> Bool {
        options.has(.quiet) && !pinned && m.desk != true && !vipAddresses.contains(m.address.lowercased())
        && (deferred[m.id] ?? .distantPast) > Date()
    }
    mutating func receive(_ value: ZenOptions) {
        guard !pending, value.revision > options.revision else { return }
        options=value
        if !options.has(.quiet) { deferred.removeAll() }
    }
    mutating func reconcile(_ rows: [Message], seen: Set<String>, quiet: Bool, pinned: Set<String>) {
        let answers = Set(rows.flatMap { $0.replyIDs ?? [] })
        waiting.removeAll { answers.contains($0.id) }
        guard options.has(.quiet),quiet else { deferred.removeAll(); return }
        let now=Date(), interval=Double(options.minutes*60)
        let next=Date(timeIntervalSince1970:(floor(now.timeIntervalSince1970/interval)+1)*interval)
        deferred=deferred.filter { $0.value > now }
        for row in rows where row.isInbox && !seen.contains(row.id) && !pinned.contains(row.id)
            && row.desk != true && !vipAddresses.contains(row.address.lowercased()) { deferred[row.id]=next }
    }
}
extension Message {
    var possibleStep: String {
        let lines=body.prefix(4000).split(separator:"\n").prefix { !$0.hasPrefix(">") && !$0.hasSuffix("wrote:") }
        let line=lines.first { String($0).match(#"(?i)\b(please|can you|could you|would you|deadline|due|by (mon|tue|wed|thu|fri))\b"#) != nil }
        return String((line ?? "").prefix(180)).trimmed
    }
}
