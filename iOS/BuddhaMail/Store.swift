import SwiftUI
import Security
import CryptoKit

enum PhoneStorage {
    private static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "Lumen")+".icloud",
         kSecAttrAccount as String:"mail"]
    }
    static func loadLogin() throws -> Login? {
        var q=query
        q[kSecReturnData as String]=true
        var item:CFTypeRef?
        let code=SecItemCopyMatching(q as CFDictionary,&item)
        if code==errSecItemNotFound{return nil}
        guard code==errSecSuccess,let data=item as? Data else{throw MailProblem("Unlock your iPhone to use Keychain.")}
        return try JSONDecoder().decode(Login.self,from:data)
    }
    static func setLogin(_ value:Login?) throws {
        var q=query
        if let value {
            let data=try JSONEncoder().encode(value)
            q[kSecValueData as String]=data
            q[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            var code=SecItemAdd(q as CFDictionary,nil)
            if code==errSecDuplicateItem {
                code=SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
            }
            guard code==errSecSuccess else{throw MailProblem("Unable to save the sign-in in Keychain.")}
        }else{
            let code=SecItemDelete(query as CFDictionary)
            guard code==errSecSuccess || code==errSecItemNotFound else{throw MailProblem("Unable to remove the saved sign-in.")}
        }
    }
    static func url(for user:String) throws -> URL {
        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let name=SHA256.hash(data:Data(user.utf8)).map{String(format:"%02x",$0)}.joined()
        return root.appendingPathComponent(name+".json")
    }
    static func preferences(_ user:String)throws -> Preferences {
        let file=try url(for:user)
        if !FileManager.default.fileExists(atPath:file.path){return Preferences()}
        return try JSONDecoder().decode(Preferences.self,from:Data(contentsOf:file))
    }
    static func save(_ data:Preferences,user:String) throws {
        let file=try url(for:user)
        try JSONEncoder().encode(data).write(to:file,options:[.atomic,.completeFileProtection])
    }
}

enum DomainDecision: String { case pending, allowed, declined }

enum InboxZeroScene: String {
    case stillness, tea

    var next: Self { self == .stillness ? .tea : .stillness }

    var description: String {
        switch self {
        case .stillness:
            return "A smiling Buddha meditates beside a lotus pond as an envelope floats away at sunrise."
        case .tea:
            return "A smiling Buddha enjoys a cup of tea beneath a pine tree, with a sealed letter by his side."
        }
    }
}

@MainActor final class InboxStore:ObservableObject {
    @Published private(set) var fileShelf = FileShelf()
    @Published var prefs=Preferences()
    @Published var zenSession: ZenSession?
    @Published var zenSummary: String?
    @Published var zenSyncWarning = false
    private var zenWriting = false
    private var zenLoaded = false
    @Published var demo=false
    @Published var user=""
    @Published var folder:Mailbox = .inbox
    @Published var mail=[Message]()
    @Published var query=""
    @Published var unread=false
    @Published var busy=false
    @Published var notice:String?
    @Published var composer:Draft?
    @Published var path=[String]()
    @Published var more=false
    @Published private(set) var customFolders = [String]()
    @Published private(set) var customFolder: String?
    @Published private(set) var offline = false
    @Published private(set) var syncFailure: InboxSyncError?
    @Published private(set) var searchResults: [Message]?
    @Published private(set) var searching = false
    @Published private(set) var searchNotice: String?
    @Published private(set) var zeroScene: InboxZeroScene?
    @Published private(set) var reviewSyncFailed = false
    @Published private(set) var syncingReview = false
    private var syncReviewAgain = false
    private var decisionCache: SenderDecisionSnapshot?
    private var inboxComplete = false
    @Published private(set) var undoTitle: String?
    private var pendingMove: Task<Void, Never>?
    private var undoReview: (() -> Void)?
    private var searchRequest = UUID()
    private var previous:Int?
    private var validity:Int?
    private var pagePath: String?
    private var login:Login?
    private var started=false
    private var session=UUID()
    private var nextUID=200
    private var lastZeroScene: InboxZeroScene?
    private let moveDelay: Double
    init(moveDelay: Double = 4) { self.moveDelay = moveDelay }
    var signedIn:Bool {demo || login != nil}
    var folderTitle: String { customFolder.map(IMAP.folderName) ?? folder.rawValue }
    var senderAddresses: [String] {
        var seen = Set<String>()
        return ([user] + prefs.aliases).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
    var defaultSender: String {
        senderAddresses.first { $0.caseInsensitiveCompare(prefs.defaultFrom ?? "") == .orderedSame } ?? user
    }
    var showInboxZero: Bool {
        signedIn && zeroScene != nil && inboxComplete && folder == .inbox && customFolder == nil
            && query.isEmpty && !unread && !offline && !searching && !more && pendingMove == nil && visible.isEmpty
    }
    private func updateZeroScene() {
        // Review and snoozed mail are outside the working inbox. Never infer
        // completion from a search, cache, paginated subset or failed refresh.
        guard inboxComplete, !offline, !mail.contains(where: {
            $0.isInbox && !snoozed($0) && reviewStatus($0) == .allowed
        }) else { zeroScene = nil; return }
        guard zeroScene == nil else { return }
        zeroScene = lastZeroScene?.next ?? .stillness
        lastZeroScene = zeroScene
    }
    func switchPreviewScene() {
        guard demo, showInboxZero, let scene = zeroScene else { return }
        zeroScene = scene.next
        lastZeroScene = zeroScene
    }
    var current: [Message] { mail.filter { $0.folder == folder.source && $0.serverFolder == customFolder } }
    func message(_ id: String) -> Message? {
        searchResults?.first { $0.id == id } ?? mail.first { $0.id == id }
    }
    var visible: [Message] {
        let term = query.trimmed
        let candidates = term.isEmpty ? current : Self.mergeSearch(local: mail, remote: searchResults ?? [], term: term)
        return candidates.filter { message in
            if term.isEmpty && folder == .pins && !pinned(message) { return false }
            if term.isEmpty && folder == .snoozed && !snoozed(message) { return false }
            if folder == .inbox && term.isEmpty && (snoozed(message) || reviewStatus(message) != .allowed || isHeld(message)) { return false }
            return !unread || !message.read
        }.sorted { $0.date > $1.date }
    }
    static func mergeSearch(local: [Message], remote: [Message], term: String) -> [Message] {
        var matched = [String: Message]()
        for message in local {
            let text = [message.sender, message.address, message.to, message.subject, message.body] + message.files.map(\.name)
            if text.contains(where: { $0.localizedCaseInsensitiveContains(term) }) {
                matched[message.id] = message
            }
        }
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for message in remote {
            if message.partial, var cached = localByID[message.id], !cached.partial,
               cached.sourceServerPath == message.sourceServerPath {
                cached.read = message.read
                cached.flagged = message.flagged
                cached.snoozeKeyword = message.snoozeKeyword
                cached.desk=message.desk; cached.replyIDs=message.replyIDs
                matched[message.id] = cached
            } else { matched[message.id] = message }
        }
        return Array(matched.values)
    }
    func searchServer() async {
        let term = query.trimmed
        let request = UUID()
        searchRequest = request
        searchResults = nil
        searchNotice = nil
        searching = false
        guard !term.isEmpty, folder != .drafts, let login else { return }
        searching = true
        defer { if searchRequest == request { searching = false } }
        do {
            try await Task.sleep(for: .milliseconds(450))
            let result = try await MailClient(login: login).imap { try await $0.searchResults(term) }
            guard request == searchRequest, query.trimmed == term, !Task.isCancelled else { return }
            searchResults = Self.mergeSearch(local: mail, remote: result.rows, term: term)
            searchNotice = result.partial
                ? "Some server searches failed. Showing available server matches and downloaded mail."
                : nil
        } catch {
            guard request == searchRequest, !Task.isCancelled else { return }
            searchNotice = "Server search unavailable. Showing downloaded messages."
        }
    }
    func pinned(_ m:Message)->Bool {prefs.pins[m.id] ?? m.flagged}
    func snoozeWake(_ message: Message) -> Date? {
        guard message.isInbox else { return nil }
        if let keyword = message.snoozeKeyword, let shared = SharedSnooze(keyword: keyword) { return shared.wake }
        return prefs.snoozes[message.id]
    }
    func snoozed(_ message: Message) -> Bool { (snoozeWake(message) ?? .distantPast) > Date() }
    var nextSnoozeWake: Date? { mail.compactMap(snoozeWake).filter { $0 > .now }.min() }
    func group(_ m:Message)->Grouping {pinned(m) ? .pinned : (prefs.categories[m.address.lowercased()] ?? m.group)}
    func save() {
        guard login != nil && !demo else{return}
        do{try PhoneStorage.save(prefs,user:user)}catch{notice="Changes could not be saved on this iPhone. \(error.localizedDescription)"}
    }
    func start() async {
        guard !started else{return}
        started=true
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--sample-mail") { preview(); return }
        #endif
        do{
            if let value=try PhoneStorage.loadLogin(){
                prefs=try PhoneStorage.preferences(value.user)
                login=value;user=value.user
                fileShelf = FileShelf(account: value.user)
                loadCache()
                await refresh()
            }
        }catch{notice=error.localizedDescription}
    }
    @discardableResult func connect(_ value: Login) async -> Bool {
        guard !busy else { return false }
        busy=true;defer{busy=false}
        do {
            try value.validate()
            try await MailClient(login: value).imap(discover: false) { imap in
                let page = try await imap.page(.inbox)
                let preferences = try PhoneStorage.preferences(value.user)
                try PhoneStorage.setLogin(value)
                session = UUID()
                resetReviewSync()
                login = value
                user = value.user
                fileShelf = FileShelf(account: value.user)
                prefs = preferences
                folder = .inbox
                loadCache()
                accept(page, box: .inbox, older: false, name: nil)
                if (try? await imap.discoverFolders()) != nil {
                    customFolders = imap.folders
                    await syncZen(imap)
                }
                await syncSenderDecisions(using: imap)
            }
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }
    func preview(){
        guard !busy, login == nil else{return}
        resetNavigation()
        session=UUID();demo=true;user="alex@example.com";folder = .inbox;prefs=Preferences()
        let sample=[
            ("Freya Wilson","Studio review on Thursday","Hi Alex,\n\nCan we review the new layouts on Thursday morning? I’ve set aside half an hour before our team meeting.\n\nThanks,\nFreya"),
            ("Marcus Tan","A weekend by the coast","Sunday sounds great. I’ll meet you by the station at ten."),
            ("Nina Bell","Feedback on your draft","The opening section reads really well. I added a few thoughts on the next chapter."),
            ("Rail Club","Your ticket receipt","Your ticket is ready to download."),
            ("Field Notes","The weekly edit","Three new routes to explore this weekend.")
        ]
        mail=sample.enumerated().map{ i,s in
            Message(folder:.inbox,uid:i+1,validity:1,subject:s.1,sender:s.0,address:"preview\(i)@example.com",to:user,date:Date().addingTimeInterval(-Double(i+1)*1860),body:s.2,read:i==1)
        }
        mail[0].files = [Enclosure(name: "Studio agenda.txt", bytes: Data("Studio review\n\n1. Layouts and type\n2. Print samples\n3. Next steps".utf8))]
        ingestReview(Page(rows: mail, before: nil, validity: 1), box: .inbox, name: nil, older: false)
        inboxComplete = true
    }
    func disconnect(){
        guard !busy else{return}
        do{
            if !demo{try PhoneStorage.setLogin(nil)}
            session=UUID();login=nil;user="";demo=false;mail=[];prefs=Preferences();folder = .inbox
            resetNavigation()
            customFolders = []; composer=nil; notice=nil
        }catch{notice=error.localizedDescription}
    }
    private func resetReviewSync() {
        decisionCache = nil
        reviewingDomain = nil
        syncingReview = false
        syncReviewAgain = false
        reviewSyncFailed = false
    }
    private func resetNavigation() {
        resetReviewSync()
        pendingMove?.cancel()
        pendingMove = nil
        undoReview = nil
        undoTitle = nil
        zenSession=nil; zenSummary=nil; zenSyncWarning=false; zenLoaded=false
        customFolder = nil
        fileShelf = FileShelf()
        inboxComplete = false
        zeroScene = nil
        offline = false
        syncFailure = nil
        resetFolderFilters()
    }
    private func resetFolderFilters() {
        searchRequest = UUID()
        searchResults = nil
        searchNotice = nil
        searching = false
        query = ""
        path = []
        unread = false
        more = false
        previous = nil
        validity = nil
        pagePath = nil
    }
    func choose(_ box: Mailbox, custom name: String? = nil) async {
        guard !busy else { return }
        folder = box
        customFolder = name
        resetFolderFilters()
        await refresh()
    }
    func accept(_ page: Page, box: Mailbox, older: Bool, name: String?, quiet: Bool = false) {
        if box == .inbox, name == nil, !older {
            let pins = Set(page.rows.filter { pinned($0) }.map(\.id))
            prefs.zen.reconcile(page.rows, seen: Set(mail.map(\.id)), quiet: quiet && zenLoaded, pinned: pins)
            zenLoaded = true
            save()
        }
        offline = false
        syncFailure = nil
        let cached = mail.filter { $0.folder == box && $0.serverFolder == name }
        ingestReview(page, box: box, name: name, older: older)
        let retained = Set(page.rows.map(\.id))
        let firstUID = page.rows.map(\.uid).min()
        let serverPath = page.rows.first?.sourceServerPath
        mail.removeAll { message in
            guard message.folder == box, message.serverFolder == name else { return false }
            if message.validity != page.validity || retained.contains(message.id) { return true }
            if let serverPath, message.sourceServerPath != serverPath { return true }
            return !older && (page.before == nil || (firstUID.map { message.uid >= $0 } ?? true))
        }
        let oldByID = Dictionary(uniqueKeysWithValues: cached.map { ($0.id, $0) })
        mail += page.rows.map { row in
            guard row.partial, var existing = oldByID[row.id], !existing.partial,
                  row.sourceServerPath == existing.sourceServerPath else { return row }
            existing.read = row.read
            existing.flagged = row.flagged
            existing.snoozeKeyword = row.snoozeKeyword
            existing.desk=row.desk; existing.replyIDs=row.replyIDs
            return existing
        }
        previous = page.before
        validity = page.validity
        pagePath = serverPath ?? pagePath
        more = previous != nil
        if name == nil && box == .inbox {
            inboxComplete = page.before == nil
            updateZeroScene()
        }
        persistCache()
    }
    func refresh(older: Bool = false, quiet: Bool = false) async {
        guard let login, !busy, folder != .drafts, path.isEmpty, composer == nil else { return }
        let box = folder.source, name = customFolder, token = session
        let limit = older ? previous : nil, expected = older ? validity : nil
        let expectedPath = older ? pagePath : nil
        busy = true
        defer { busy = false }
        let mainInbox = box == .inbox && name == nil
        do {
            try await MailClient(login: login).imap(discover: !mainInbox) { imap in
                let page = try await imap.page(box, before: limit, expected: expected,
                                               serverFolder: name, expectedPath: expectedPath)
                guard token == session, !Task.isCancelled else { return }
                accept(page, box: box, older: older, name: name, quiet: quiet)
                if mainInbox { await migrateSnoozes(in: page.rows, using: imap) }
                reportSync("success")
                if mainInbox {
                    if !older, (try? await imap.discoverFolders()) != nil {
                        customFolders = imap.folders
                        await syncZen(imap)
                    }
                } else { customFolders = imap.folders }
                if !older { await syncSenderDecisions(using: imap) }
            }
        } catch {
            guard token == session, !Task.isCancelled, !(error is CancellationError) else { return }
            recordFailure(error as? InboxSyncError ?? .inbox)
        }
    }

    func recordFailure(_ failure: InboxSyncError) {
        offline = true
        inboxComplete = false
        zeroScene = nil
        syncFailure = failure
        reportSync(String(describing: failure))
    }

    private func reportSync(_ stage: String) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--sync-status") {
            if stage == "success" {
                let inbox = mail.filter(\.isInbox)
                let shared = inbox.filter { $0.snoozeKeyword != nil && snoozed($0) }
                print("BUDDHA_MAIL_SNOOZE inbox=\(inbox.count) shared=\(shared.count) visible=\(visible.count)")
            }
            print("BUDDHA_MAIL_SYNC \(stage)")
            fflush(stdout)
        }
        #endif
    }
    func full(_ message: Message) async {
        guard message.partial, let login, !offline else { return }
        let token = session
        do {
            let result = try await MailClient(login: login).imap { try await $0.open(message) }
            guard token == session, let current = self.message(message.id) else { return }
            var full = result
            full.read = current.read
            update(full)
            persistCache()
        } catch {
            if !Task.isCancelled { notice = error.localizedDescription }
        }
    }
    private func update(_ message: Message) {
        if let index = mail.firstIndex(where: { $0.id == message.id && $0.sourceServerPath == message.sourceServerPath }) { mail[index] = message }
        if let index = searchResults?.firstIndex(where: { $0.id == message.id && $0.sourceServerPath == message.sourceServerPath }) { searchResults?[index] = message }
    }
    func apply(_ action: Swipe, to message: Message, restore: Bool = false, hours: Int = 1) async {
        await apply(action, to: [message], restore: restore, hours: hours)
    }
    func apply(_ action: Swipe, to rows: [Message], restore: Bool = false, hours: Int = 1, markRead: Bool? = nil) async {
        guard !busy, action != .off, !rows.isEmpty else { return }
        if action == .pin {
            for message in rows { prefs.pins[message.id] = !pinned(message) }
            save()
        } else if action == .later {
            let inbox = rows.filter(\.isInbox)
            guard !inbox.isEmpty else { return }
            let wake = Date().addingTimeInterval(Double(hours) * 3_600)
            if demo {
                for message in inbox {
                    if !snoozed(message) { noteSnooze(message) }
                    prefs.snoozes[message.id] = snoozed(message) ? nil : wake
                    if path.last == message.id { path.removeLast() }
                }
                updateZeroScene()
                return
            }
            guard let login, !offline else { notice = "Reconnect to iCloud Mail before updating a snooze."; return }
            busy = true
            defer { busy = false }
            do {
                try await MailClient(login: login).imap(discover: false) { imap in
                    for message in inbox {
                        let keyword = try await imap.setSnooze(message, wake: snoozed(message) ? nil : wake)
                        if !snoozed(message) { noteSnooze(message) }
                        applySharedSnooze(keyword, to: message)
                        if path.last == message.id { path.removeLast() }
                    }
                }
            } catch {
                if !Task.isCancelled { notice = error.localizedDescription }
            }
        } else if action == .read {
            await perform(rows, target: nil, name: nil, read: markRead)
        } else {
            move(rows, to: restore ? .inbox : action == .trash ? .trash : .archive)
        }
    }
    private func applySharedSnooze(_ keyword: String, to message: Message) {
        var fresh = self.message(message.id) ?? message
        fresh.snoozeKeyword = keyword
        update(fresh)
        prefs.snoozes[message.id] = nil
        updateZeroScene()
        save()
        persistCache()
    }
    private func migrateSnoozes(in rows: [Message], using imap: IMAP) async {
        for message in rows where message.isInbox {
            guard let wake = prefs.snoozes[message.id] else { continue }
            if let keyword = message.snoozeKeyword {
                applySharedSnooze(keyword, to: message)
            } else if wake > .now,
                      let keyword = try? await imap.setSnooze(message, wake: wake, onlyIfUnset: true) {
                applySharedSnooze(keyword, to: message)
            }
        }
    }

    func move(_ rows: [Message], to target: Mailbox, custom name: String? = nil, completeStep: Bool=false) {
        guard !busy else { return }
        guard pendingMove == nil else {
            notice = "Finish or undo the current move first."
            return
        }
        guard !offline || demo else {
            notice = "Reconnect to iCloud Mail before moving messages."
            return
        }
        let eligible = rows.filter { $0.folder != target || $0.serverFolder != name }
        guard !eligible.isEmpty else { return }
        undoReview = nil
        undoTitle = eligible.count == 1 ? "Move 1 message" : "Move \(eligible.count) messages"
        pendingMove = Task {
            do { try await Task.sleep(for: .seconds(moveDelay)) } catch { return }
            while busy && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled else { return }
            pendingMove = nil
            undoTitle = nil
            await perform(eligible, target: target, name: name, read: nil,completeStep:completeStep)
            await refresh()
        }
    }
    func undo() {
        pendingMove?.cancel()
        pendingMove = nil
        undoReview?()
        undoReview = nil
        undoTitle = nil
    }
    private func perform(_ rows: [Message], target: Mailbox?, name: String?, read: Bool?, completeStep: Bool=false) async {
        guard !Task.isCancelled, signedIn else { return }
        let latest = rows.map { row in
            guard let current = message(row.id), current.sourceServerPath == row.sourceServerPath else { return row }
            return current
        }
        let items = latest
        guard !items.isEmpty else { return }
        busy = true
        defer { busy = false }
        var succeeded = [Message]()
        var failures = [String]()
        var uncertain = [String]()
        if let login {
            do {
                try await MailClient(login: login).imap { imap in
                    for item in items {
                        do {
                            try await imap.apply(item, target: target, serverTarget: name,
                                                 markRead: name == nil && target == .archive && prefs.archiveMarksRead,
                                                 verifyExists: true, read: read)
                            succeeded.append(item)
                        } catch let error as UncertainMailMutation {
                            uncertain.append(error.localizedDescription)
                        } catch {
                            failures.append(error.localizedDescription)
                        }
                    }
                }
            } catch { failures += Array(repeating: error.localizedDescription, count: items.count) }
        } else if demo { succeeded = items }
        for item in succeeded {
            if let target {
                mail.removeAll { $0.id == item.id && $0.sourceServerPath == item.sourceServerPath }
                searchResults?.removeAll { $0.id == item.id && $0.sourceServerPath == item.sourceServerPath }
                if demo {
                    var copy = item
                    copy.folder = target
                    copy.serverFolder = name
                    nextUID += 1
                    copy.uid = nextUID
                    if name == nil && target == .archive && prefs.archiveMarksRead { copy.read = true }
                    mail.append(copy)
                }
                if completeStep && target == .archive { self.completeStep(item.id) }
                prefs.zen.snoozes[item.id] = nil; prefs.zen.deferred[item.id] = nil
                prefs.pins[item.id] = nil
                prefs.snoozes[item.id] = nil
                if path.last == item.id { path.removeLast() }
            } else {
                var changed = item
                changed.read = read ?? !item.read
                update(changed)
            }
        }
        // Sample mail is the complete local mailbox. Real mail requires server confirmation.
        if target != nil {
            if !demo && items.contains(where: \.isInbox) { inboxComplete = false }
            updateZeroScene()
        }
        save()
        persistCache()
        if let detail = uncertain.first {
            notice = "\(uncertain.count) of \(items.count) updates need verification. \(detail)"
        } else if let failure = failures.first {
            notice = "\(failures.count) of \(items.count) messages could not be updated. \(failure)"
        }
    }
    private func loadCache() {
        mail = (try? RecentMessageCache.load(account: user)) ?? []
        offline = !mail.isEmpty
    }
    private func persistCache() {
        guard login != nil, !demo else { return }
        try? RecentMessageCache.save(mail, account: user)
    }
    private func ingestReview(_ page: Page, box: Mailbox, name: String?, older: Bool) {
        let previousReview = prefs.domainReview
        let senders = senderAddresses
        let priorRows = mail
        prefs.domainReview.ingest(page.rows, box: name ?? box.rawValue, customFolder: name != nil,
                                  older: older, ownAddresses: senders, validity: page.validity, priorRows: priorRows)
        if previousReview != prefs.domainReview { save() }
    }
    func reviewStatus(_ message: Message) -> DomainDecision {
        guard message.folder == .inbox, message.serverFolder == nil else { return .allowed }
        return DomainDecision(rawValue: prefs.domainReview.status(sender: message.address, ownAddresses: senderAddresses)) ?? .allowed
    }
    func reviewDomain(of message: Message) -> String? {
        guard message.isInbox, !senderAddresses.contains(where: {
            $0.caseInsensitiveCompare(message.address.trimmed) == .orderedSame
        }) else { return nil }
        return ReviewAddress.domain(of: message.address)
    }
    var pendingReviewCount: Int { mail.filter { reviewStatus($0) == .pending }.count }
    var hiddenReadCount: Int {
        guard unread, folder == .inbox, customFolder == nil, query.isEmpty else { return 0 }
        return current.filter { $0.read && !snoozed($0) && reviewStatus($0) == .allowed && !isHeld($0) }.count
    }
    func reviewDomains(_ decision: DomainDecision) -> [String] {
        var domains = Set(prefs.domainReview.decisions.filter { $0.value == decision.rawValue }.keys)
        if decision == .pending {
            let pending = mail.filter { reviewStatus($0) == .pending }
            domains.formUnion(pending.compactMap { ReviewAddress.domain(of: $0.address) })
        }
        return domains.sorted()
    }
    func reviewMessages(_ domain: String) -> [Message] {
        mail.filter {
            reviewDomain(of: $0) == domain
        }.sorted { $0.date > $1.date }
    }
    private var reviewingDomain: String?
    var canUndoReview: Bool { undoReview != nil }
    func decide(_ domain: String, _ decision: DomainDecision) {
        guard pendingMove == nil else { notice = "Finish or undo the current move first."; return }
        guard let host = ReviewAddress.normalizeDomain(domain) else { return }
        let previous = prefs.domainReview.decisions[host] ?? (prefs.domainReview.known.contains(host) ? "allowed" : "pending")
        applyChoice(host, decision.rawValue)
        reviewingDomain = host
        undoReview = { [weak self] in
            self?.applyChoice(host, previous)
            self?.reviewingDomain = nil
        }
        undoTitle = "Sender review updated"
    }

    // An approval releases mail already waiting for this choice. Other new arrivals
    // retain their quiet delivery times, including later arrivals from the same domain.
    private func releaseApprovedMail(previous: DomainReview) {
        guard !prefs.zen.deferred.isEmpty else { return }
        let own = senderAddresses
        for row in mail where row.isInbox && prefs.zen.deferred[row.id] != nil {
            if previous.status(sender: row.address, ownAddresses: own) != "allowed", reviewStatus(row) == .allowed {
                prefs.zen.deferred[row.id] = nil
            }
        }
    }

    private func applyChoice(_ domain: String, _ value: String) {
        let prior = prefs.domainReview
        prefs.domainReview.decide(domain, value)
        releaseApprovedMail(previous: prior)
        updateZeroScene()
        save()
        guard login != nil, !demo else { return }
        if syncingReview { syncReviewAgain = true }
        else { Task { await syncSenderDecisions() } }
    }

    /// Merging never changes the active mailbox, search, unread filter or message flags.
    @discardableResult
    func mergeSenderDecisions(_ records: [SenderDecision]) -> [SenderDecision] {
        let previous = prefs.domainReview
        let uploads = prefs.domainReview.merge(records)
        if previous != prefs.domainReview {
            releaseApprovedMail(previous: previous)
            if let host = reviewingDomain, undoReview != nil,
               previous.sharedDecisions?[host] != prefs.domainReview.sharedDecisions?[host] {
                // A later choice on another device supersedes the local Undo affordance.
                reviewingDomain = nil
                undoTitle = nil
                undoReview = nil
            }
            updateZeroScene()
            save()
        }
        return uploads
    }

    /// Refreshes reuse the authenticated mailbox session. A local action or a foreground
    /// poll while reading can also run independently. A failed pass leaves revisions on disk.
    func syncSenderDecisions(using existing: IMAP? = nil) async {
        guard let login, !demo, !syncingReview else { return }
        let token = session
        syncingReview = true
        defer {
            if token == session {
                syncingReview = false
                if syncReviewAgain {
                    syncReviewAgain = false
                    Task { await syncSenderDecisions() }
                }
            }
        }
        do {
            if let existing { try await exchangeDecisions(existing, account: login.user, token: token) }
            else {
                try await MailClient(login: login).imap(discover: false) { imap in
                    try await exchangeDecisions(imap, account: login.user, token: token)
                }
            }
            if token == session { reviewSyncFailed = false }
        } catch {
            if token == session, !Task.isCancelled { reviewSyncFailed = true }
        }
    }

    private func exchangeDecisions(_ imap: IMAP, account: String, token: UUID) async throws {
        guard token == session, !Task.isCancelled else { return }
        let review = prefs.domainReview
        let hasChoices = !(review.sharedDecisions ?? [:]).isEmpty ||
            review.decisions.values.contains { $0 == "allowed" || $0 == "declined" }
        let snapshot = try await imap.readDecisionSnapshot(account: account, cached: decisionCache, canCreate: hasChoices)
        guard token == session, !Task.isCancelled else { return }
        decisionCache = snapshot
        let uploads = mergeSenderDecisions(Array(snapshot.records.values))
        for choice in uploads {
            guard token == session, !Task.isCancelled else { return }
            guard prefs.domainReview.sharedDecisions?[choice.domain] == choice else { continue }
            try await imap.appendDecision(choice, account: account)
        }
    }

    func refreshWhileActive() async {
        if path.isEmpty && composer == nil && folder != .drafts && zenSession == nil { await refresh(quiet:true) }
        else if !busy { await syncSenderDecisions() }
    }
    func addAlias(_ value: String) -> Bool {
        guard let address = ReviewAddress.validAddress(value) else {
            notice = "Enter a valid email address already enabled in iCloud Mail."
            return false
        }
        guard !senderAddresses.contains(where: { $0.caseInsensitiveCompare(address) == .orderedSame }) else { return true }
        guard prefs.aliases.count < 20 else { notice = "Remove an alias before adding another."; return false }
        prefs.aliases.append(address)
        save()
        return true
    }
    func keep(_ d:Draft){
        var draft=d;draft.modified=Date()
        prefs.drafts.removeAll{$0.id==d.id}
        if !draft.empty{prefs.drafts.insert(draft,at:0)}
        save()
    }
    func discard(_ d:Draft){prefs.drafts.removeAll{$0.id==d.id};save();composer=nil}
    func send(_ draft:Draft) async throws -> Bool {
        guard !busy else{throw MailProblem("A mailbox update is in progress. Please try again shortly.")}
        guard let login,!demo else{throw MailProblem("Preview mode keeps drafts on screen and cannot send email.")}
        busy=true;defer{busy=false}
        keep(draft)
        var outgoing = draft
        if outgoing.from == nil { outgoing.from = defaultSender }
        let saved = try await MailClient(login: login).send(outgoing, aliases: prefs.aliases) { id in
            if self.zen(.wait), draft.trackReply != false {
                let deadline = Date().addingTimeInterval(Double(self.prefs.zen.options.days)*86_400)
                self.prefs.zen.waiting.append(ZenEntry(id:id,subject:draft.subject.isEmpty ? "(No subject)" : draft.subject,due:deadline))
                self.save()
            }
        }
        if let current=zenCurrent, !current.mid.isEmpty, current.mid == draft.inReplyTo { advanceZen() }
        discard(draft)
        return saved
    }
}

struct ZenSession {
    var ids: [String]
    var index = 0
    var end: Date?
}
extension InboxStore {
    func zen(_ feature: ZenFeature) -> Bool { prefs.zen.options.has(feature) }
    func updateZen(_ change: (inout ZenOptions) -> Void) {
        var value=prefs.zen.options
        change(&value)
        guard value != prefs.zen.options else { return }
        value.revision=max(value.revision+1,Int64(Date().timeIntervalSince1970*1000))
        prefs.zen.options=value; prefs.zen.pending=true
        if !zen(.quiet) { prefs.zen.deferred.removeAll() }
        if !value.enabled { zenSession=nil; zenSummary=nil }
        save()
    }
    func uploadZen() async {
        guard !zenWriting, prefs.zen.pending, let login, !demo, !offline else { return }
        let token=session
        do {
            try await MailClient(login:login).imap { imap in
                guard token == session else { return }
                await syncZen(imap)
            }
        } catch { if token==session { zenSyncWarning=true } }
    }
    private func syncZen(_ imap: IMAP) async {
        guard !zenWriting, prefs.zen.pending || imap.hasZenFolder else { return }
        zenWriting=true; defer { zenWriting=false }
        let token=session
        let sent=prefs.zen.pending ? prefs.zen.options : nil
        do {
            let value=try await imap.zenPreferences(sent)
            guard token==session else { return }
            if let sent, sent==prefs.zen.options, value==sent { prefs.zen.pending=false }
            if let value { prefs.zen.receive(value) }
            if !prefs.zen.options.enabled { zenSession=nil; zenSummary=nil }
            zenSyncWarning=false; save()
        } catch { if token==session { zenSyncWarning=true } }
    }
    func isHeld(_ m: Message) -> Bool {
        m.isInbox && prefs.zen.held(m, pinned: pinned(m)) && !snoozed(m) && reviewStatus(m) == .allowed
    }
    var nextZenWake: Date? {
        guard prefs.zen.options.enabled else { return nil }
        return (Array(prefs.zen.deferred.values)+prefs.zen.waiting.compactMap(\.due)).filter { $0 > Date() }.min()
    }
    var zenRows: [Message] {
        mail.filter { $0.isInbox && !snoozed($0) && !isHeld($0) && reviewStatus($0) == .allowed }.sorted { $0.date > $1.date }
    }
    var priorities: [ZenEntry] {
        let saved=prefs.zen.todos.filter { entry in
            guard let row=message(entry.id) else { return true }
            return !isHeld(row) && !snoozed(row) && reviewStatus(row) == .allowed
        }.sorted { ($0.priority ?? .distantPast) > ($1.priority ?? .distantPast) }
        func score(_ m: Message) -> Int {
            (m.desk == true ? 8 : 0) + (pinned(m) ? 4 : 0) + (group(m) == .people ? 2 : 0) + (m.read ? 0 : 1)
        }
        let chosen=Set(saved.map(\.id))
        let suggested=zenRows.filter { !chosen.contains($0.id) }.sorted { score($0)>score($1) }.map { ZenEntry(id:$0.id,subject:$0.subject,mid:$0.mid) }
        return Array((saved+suggested).prefix(3))
    }
    func todo(_ m: Message) -> ZenEntry? { prefs.zen.todos.first { $0.id==m.id } }
    func keepStep(_ m: Message, priority: Bool=false, note: String?=nil) {
        var item=todo(m) ?? ZenEntry(id:m.id,subject:m.subject,mid:m.mid)
        if priority { item.priority=item.priority == nil ? Date() : nil }
        if let note { item.note=String(note.prefix(200)); item.priority=Date() }
        prefs.zen.todos.removeAll { $0.id==item.id }
        prefs.zen.todos.insert(item,at:0)
        save()
    }
    func completeStep(_ id: String) {
        prefs.zen.todos.removeAll { $0.id==id }
        save()
    }
    func noteSnooze(_ m: Message) {
        if zen(.smart) { prefs.zen.snoozes[m.id,default:0]+=1 }
    }
    func handOff(_ m: Message) async {
        guard m.isInbox,!busy,!offline else { notice="Refresh the inbox and try again."; return }
        let on=m.desk != true
        busy=true; defer { busy=false }
        do {
            if let login { try await MailClient(login:login).imap(discover:false) { try await $0.desk(m,on:on) } }
            else if !demo { return }
            guard var row=message(m.id) else { return }
            row.desk=on; update(row);persistCache()
            if zenCurrent?.id==m.id { advanceZen() }
        } catch { notice=error.localizedDescription }
    }
    var zenCurrent: Message? {
        guard zen(.focus),let s=zenSession,s.ids.indices.contains(s.index) else { return nil }
        return message(s.ids[s.index])
    }
    func beginZen(timed: Bool) {
        let rows=zenRows, ids=rows.map(\.id)
        let chosen=zen(.today) ? priorities.map(\.id).filter(ids.contains) : []
        let batch=chosen+ids.filter { !chosen.contains($0) }
        guard !batch.isEmpty else { zenSummary="There’s nothing in this batch."; return }
        zenSummary=nil; path=[]
        zenSession=ZenSession(ids:batch,end:timed ? Date().addingTimeInterval(300) : nil)
    }
    func advanceZen() {
        guard var value=zenSession else { return }
        let remaining=Set(zenRows.map(\.id))
        repeat { value.index+=1 } while value.index<value.ids.count && !remaining.contains(value.ids[value.index])
        if value.index>=value.ids.count { endZen("You reached the end of this batch. Take a breath.") }
        else { zenSession=value }
    }
    func endZen(_ text: String) { zenSession=nil; zenSummary=text }
}
