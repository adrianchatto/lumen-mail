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
    static func url(for user:String, base: URL? = nil) throws -> URL {
        let root = try base ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let name=SHA256.hash(data:Data(user.utf8)).map{String(format:"%02x",$0)}.joined()
        return root.appendingPathComponent(name+".json")
    }
    static func preferences(_ user:String, base: URL? = nil) throws -> (values: Preferences, unreadableDrafts: Bool) {
        let file = try url(for: user, base: base)
        var prefs = Preferences()
        if FileManager.default.fileExists(atPath: file.path) {
            prefs = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: file))
        }
        let drafts = try drafts(for: user, base: base)
        try drafts.prepare(legacy: prefs.drafts)
        let library = try drafts.load()
        if !prefs.drafts.isEmpty, !library.unreadableDrafts {
            // The new library is complete. Remove the embedded copies only after
            // publishing it so a later discard cannot leave an old second copy.
            try? writePreferences(prefs, to: file)
        }
        prefs.drafts = library.drafts
        return (prefs, library.unreadableDrafts)
    }
    static func save(_ data:Preferences,user:String) throws {
        try writePreferences(data, to: url(for: user))
    }
    private static func writePreferences(_ data: Preferences, to file: URL) throws {
        var prefs = data
        prefs.drafts.removeAll()
        try JSONEncoder().encode(prefs).write(to: file, options: [.atomic, .completeFileProtection])
    }
    static func drafts(for user: String, base: URL? = nil) throws -> DraftFiles {
        let file = try url(for: user, base: base)
        return DraftFiles(root: file.deletingPathExtension().appendingPathExtension("drafts"))
    }
}

struct DraftFiles {
    let root: URL
    private let files = FileManager.default

    private struct Manifest: Codable {
        var draft: Draft
        let attachmentSizes: [UUID: Int]
    }

    func prepare(legacy: [Draft]) throws {
        guard !files.fileExists(atPath: root.path) else { return }
        // Publish the new library in one rename, so interrupted migration always
        // leaves either the complete new library or the original preferences.
        let staged = root.appendingPathExtension("migration")
        if files.fileExists(atPath: staged.path) { try files.removeItem(at: staged) }
        try files.createDirectory(at: staged, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staged) }
        let staging = DraftFiles(root: staged)
        for draft in legacy.sorted(by: { $0.modified < $1.modified }) { try staging.save(draft) }
        try files.moveItem(at: staged, to: root)
    }

    func load() throws -> (drafts: [Draft], unreadableDrafts: Bool) {
        let folders = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        var drafts: [Draft] = []
        var unreadableDrafts = false
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent) else { continue }
            let metadata = folder.appendingPathComponent("draft.plist")
            do {
                let manifest = try PropertyListDecoder().decode(Manifest.self, from: Data(contentsOf: metadata))
                var draft = manifest.draft
                guard draft.id == id else { unreadableDrafts = true; continue }
                draft.files = try draft.files.map { file in
                    let path = attachment(file, in: folder)
                    guard let expected = manifest.attachmentSizes[file.id],
                          let bytes = try? Data(contentsOf: path), bytes.count == expected else {
                        throw MailProblem("The saved attachment could not be read completely.")
                    }
                    return Enclosure(id: file.id, name: file.name, bytes: bytes, mediaType: file.mediaType, charset: file.charset)
                }
                drafts.append(draft)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                continue // An interrupted first write has no visible draft yet.
            } catch {
                unreadableDrafts = true
            }
        }
        return (drafts.sorted { $0.modified > $1.modified }, unreadableDrafts)
    }

    func save(_ draft: Draft) throws {
        let folder = root.appendingPathComponent(draft.id.uuidString, isDirectory: true)
        let metadata = folder.appendingPathComponent("draft.plist")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var display = draft
        var sizes: [UUID: Int] = [:]
        display.files = try draft.files.map { file in
            let path = attachment(file, in: folder)
            if !files.fileExists(atPath: path.path) {
                try file.bytes.write(to: path, options: [.atomic, .completeFileProtection])
            } else {
                let info = try path.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard info.isRegularFile == true, info.fileSize == file.bytes.count else {
                    throw MailProblem("The saved attachment could not be read completely.")
                }
            }
            sizes[file.id] = file.bytes.count
            return Enclosure(id: file.id, name: file.name, bytes: Data(), mediaType: file.mediaType, charset: file.charset)
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let manifest = Manifest(draft: display, attachmentSizes: sizes)
        try encoder.encode(manifest).write(to: metadata, options: [.atomic, .completeFileProtection])
        let retained = Set(draft.files.map { attachment($0, in: folder).lastPathComponent })
        if let contents = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for path in contents where path.pathExtension == "attachment" && !retained.contains(path.lastPathComponent) {
                try? files.removeItem(at: path)
            }
        }
    }

    func remove(_ id: UUID) throws {
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let metadata = folder.appendingPathComponent("draft.plist")
        do { try files.removeItem(at: metadata) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
        // Once metadata is gone the draft won't be loaded even if cleanup is interrupted.
        try? files.removeItem(at: folder)
    }

    private func attachment(_ enclosure: Enclosure, in folder: URL) -> URL {
        folder.appendingPathComponent(enclosure.id.uuidString).appendingPathExtension("attachment")
    }
}

enum DomainDecision: String { case pending, allowed, declined }
enum RemoteImagePolicy: Equatable {
    case unavailable, blocked, manual, automatic

    func allows(_ override: Bool?) -> Bool {
        switch self {
        case .unavailable, .blocked: return false
        case .manual: return override == true
        case .automatic: return override != false
        }
    }
}

struct SenderSyncSchedule {
    private(set) var failures = 0
    private(set) var loginRejected = false
    private(set) var retryAfter: ContinuousClock.Instant?
    var shouldWarn: Bool { failures >= 3 }

    mutating func finish(success: Bool) {
        failures = success ? 0 : min(failures + 1, 5)
    }

    mutating func rejectLogin() { loginRejected = true }

    mutating func throttle(now: ContinuousClock.Instant = .now) {
        retryAfter = now.advanced(by: .seconds(300))
    }

    mutating func resumeIfReady(now: ContinuousClock.Instant = .now) -> Bool {
        guard !loginRejected else { return false }
        if let retryAfter, now < retryAfter { return false }
        retryAfter = nil
        return true
    }

    var nextDelay: Duration {
        switch failures {
        case 1: .seconds(2)
        case 2: .seconds(5)
        case 4: .seconds(30)
        case 5: .seconds(60)
        default: .seconds(15)
        }
    }
}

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

enum MailSearchScope: Equatable {
    case archive, allFolders

    var title: String {
        switch self {
        case .archive: "iCloud Archive"
        case .allFolders: "all iCloud folders"
        }
    }
}

enum MailSearchOutcome {
    case complete(MailSearchScope)
    case partial(MailSearchScope)
    case unavailable(MailSearchScope)

    var scope: MailSearchScope {
        switch self {
        case .complete(let scope), .partial(let scope), .unavailable(let scope): scope
        }
    }
}

@MainActor final class InboxStore:ObservableObject {
    typealias ServerSearch = @MainActor (String, MailSearchScope) async throws -> (rows: [Message], partial: Bool)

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
    @Published var mail=[Message]() { didSet { orderedMail = nil } }
    private var orderedMail: [Message]?
    // Messages are copied on write. Filter operations and Undo reuse one stable order.
    private var ordered: [Message] {
        if let orderedMail { return orderedMail }
        let sorted = mail.sorted { $0.date > $1.date }
        orderedMail = sorted
        return sorted
    }
    private var archiveJournal: ArchiveJournal?
    private var archiveTimer: Task<Void,Never>?
    private var archiveWorker: Task<Void,Never>?
    private var archiveRefresh: Task<Void,Never>?
    private var archivePaused = false
    private var archiveLoadFailed = false
    private var legacyMoving = Set<String>()
    @Published private(set) var archiveUndos = [ArchiveUndo]()
    @Published private(set) var archiveStatus: String?
    @Published private(set) var archiveNeedsRetry = false
    @Published private(set) var archiveNeedsReview = false
    @Published var query = "" {
        didSet {
            guard query.trimmed != oldValue.trimmed else { return }
            resetSearch()
            startAutomaticArchiveSearch()
        }
    }
    @Published var unread=false
    @Published private(set) var quietRefresh = false
    @Published var busy=false
    @Published var notice:String?
    @Published var composer:Draft?
    @Published private(set) var openInlineReplies = Set<String>()
    @Published private(set) var hiddenRemoteImages = Set<String>()
    private var unsavedDrafts = Set<UUID>()
    private var acceptedDrafts = Set<UUID>()
    @Published var path=[String]()
    @Published var more=false
    @Published private(set) var customFolders = [String]()
    @Published private(set) var customFolder: String?
    @Published private(set) var offline = false
    @Published private(set) var syncFailure: InboxSyncError?
    @Published private(set) var searchResults = [Message]()
    @Published private(set) var searchingScope: MailSearchScope?
    @Published private(set) var searchOutcome: MailSearchOutcome?
    @Published private(set) var zeroScene: InboxZeroScene?
    @Published private(set) var reviewSyncWarning: String?
    @Published private(set) var syncingReview = false
    var canRetrySenderSync: Bool { !senderSyncSchedule.loginRejected && senderSyncSchedule.retryAfter == nil }
    private var senderSyncActive = false
    private var senderSyncRequested = false
    private var senderSyncTask: Task<Void, Never>?
    private var senderSyncTimer: Task<Void, Never>?
    private var senderSyncSchedule = SenderSyncSchedule()
    private var decisionCache: SenderDecisionSnapshot?
    private var inboxComplete = false
    @Published private(set) var undoTitle: String?
    private var pendingMove: Task<Void, Never>?
    @Published private var undoReview: (() -> Bool)?
    private var searchRequest = UUID()
    private var searchTask: Task<Void, Never>?
    private let searchDelay: Duration
    private let serverSearch: ServerSearch?
    private var previous:Int?
    private var validity:Int?
    private var pagePath: String?
    private var login:Login?
    private var started=false
    private var session=UUID()
    private var nextUID=200
    private var lastZeroScene: InboxZeroScene?
    private let moveDelay: Double
    init(moveDelay: Double = 4, searchDelay: Duration = .milliseconds(450), serverSearch: ServerSearch? = nil) {
        self.moveDelay = moveDelay
        self.searchDelay = searchDelay
        self.serverSearch = serverSearch
    }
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
            && query.isEmpty && !unread && !offline && !searching && !more && pendingMove == nil && archiveStatus == nil && archiveUndos.isEmpty && visible.isEmpty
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
    var current: [Message] {
        ordered.filter { $0.folder == folder.source && $0.serverFolder == customFolder && !archiveHidden($0) }
    }
    func message(_ id: String) -> Message? {
        let cached = mail.first { $0.id == id }
        let found = searchResults.first { $0.id == id }.map { Self.withCachedBody($0, cached: cached) } ?? cached
        guard let found, !archiveHidden(found) else { return nil }
        return found
    }
    var visible: [Message] {
        let term = query.trimmed
        let candidates = term.isEmpty ? current : Self.mergeSearch(local: mail, remote: searchResults, term: term)
        let result = candidates.filter { message in
            if !term.isEmpty && archiveHidden(message) { return false }
            if term.isEmpty && folder == .pins && !pinned(message) { return false }
            if term.isEmpty && folder == .snoozed && !snoozed(message) { return false }
            if folder == .inbox && term.isEmpty && (snoozed(message) || reviewStatus(message) != .allowed || isHeld(message)) { return false }
            return !unread || !message.read
        }
        return term.isEmpty ? result : result.sorted { $0.date > $1.date }
    }
    private static func matchesSearch(_ message: Message, term: String) -> Bool {
        let text = [message.sender, message.address, message.to, message.subject, message.body] + message.files.map(\.name)
        return text.contains { $0.localizedCaseInsensitiveContains(term) }
    }

    static func mergeSearch(local: [Message], remote: [Message], term: String) -> [Message] {
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var matched = localByID.filter { matchesSearch($0.value, term: term) }
        for message in remote {
            matched[message.id] = withCachedBody(message, cached: localByID[message.id])
        }
        return Array(matched.values)
    }

    private static func withCachedBody(_ message: Message, cached: Message?) -> Message {
        guard message.partial, var cached, !cached.partial,
              cached.sourceServerPath == message.sourceServerPath else { return message }
        cached.read = message.read
        cached.flagged = message.flagged
        cached.snoozeKeyword = message.snoozeKeyword
        cached.desk = message.desk
        cached.replyIDs = message.replyIDs
        return cached
    }

    var searching: Bool { searchingScope != nil }
    var canSearchServer: Bool {
        !query.trimmed.isEmpty && folder != .drafts && (login != nil || (demo && serverSearch != nil))
    }
    var searchHidesReadMatches: Bool {
        unread && !query.trimmed.isEmpty &&
            Self.mergeSearch(local: mail, remote: searchResults, term: query.trimmed)
                .contains { $0.read && !archiveHidden($0) }
    }
    func isArchiveSearchResult(_ message: Message) -> Bool {
        canSearchServer && message.folder == .archive && message.serverFolder == nil
    }
    func canLoadMessage(_ message: Message) -> Bool {
        !offline || searchResults.contains { $0.id == message.id && $0.sourceServerPath == message.sourceServerPath }
    }

    private func hasVisibleLocalMatch(_ term: String) -> Bool {
        mail.contains { (!unread || !$0.read) && Self.matchesSearch($0, term: term) && !archiveHidden($0) }
    }

    private func startAutomaticArchiveSearch() {
        let term = query.trimmed
        guard canSearchServer, !hasVisibleLocalMatch(term) else { return }
        beginServerSearch(.archive, automatic: true)
    }

    func searchServer(_ scope: MailSearchScope) async {
        await beginServerSearch(scope, automatic: false)?.value
    }

    @discardableResult private func beginServerSearch(_ scope: MailSearchScope, automatic: Bool) -> Task<Void, Never>? {
        guard canSearchServer else { return nil }
        let operation: ServerSearch
        if let serverSearch { operation = serverSearch }
        else if let login {
            operation = { term, scope in
                try await MailClient(login: login).imap(cancelConnection: true) { imap in
                    switch scope {
                    case .archive: try await imap.searchArchive(term)
                    case .allFolders: try await imap.searchResults(term)
                    }
                }
            }
        } else { return nil }
        let term = query.trimmed
        let request = UUID()
        let accountSession = session
        searchTask?.cancel()
        searchRequest = request
        searchingScope = scope
        searchOutcome = nil
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.searchRequest == request {
                    self.searchingScope = nil
                    self.searchTask = nil
                }
            }
            do {
                if automatic {
                    try await Task.sleep(for: self.searchDelay)
                    if self.hasVisibleLocalMatch(term) { return }
                }
                try Task.checkCancellation()
                let result = try await operation(term, scope)
                guard self.searchRequest == request, self.session == accountSession, !Task.isCancelled else { return }
                let previous = Dictionary(uniqueKeysWithValues: self.searchResults.map { ($0.id, $0) })
                // Keep successful results from an earlier scope if this search was incomplete.
                var combined = result.partial ? previous : [:]
                for message in result.rows {
                    combined[message.id] = Self.withCachedBody(message, cached: previous[message.id])
                }
                self.searchResults = Array(combined.values)
                self.searchOutcome = result.partial ? .partial(scope) : .complete(scope)
            } catch {
                guard self.searchRequest == request, self.session == accountSession, !Task.isCancelled else { return }
                self.searchOutcome = .unavailable(scope)
            }
        }
        searchTask = task
        return task
    }

    private func resetSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchRequest = UUID()
        searchResults = []
        searchOutcome = nil
        searchingScope = nil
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
                let library = try PhoneStorage.preferences(value.user)
                prefs = library.values
                if library.unreadableDrafts { notice = "Some drafts couldn’t be opened. Their files are still on this device." }
                login=value;user=value.user
                fileShelf = FileShelf(account: value.user)
                loadCache()
                openArchives()
                requestSenderSync()
                await refresh()
            }
        }catch{notice=error.localizedDescription}
    }
    @discardableResult func connect(_ value: Login) async -> Bool {
        guard !busy else { return false }
        retryDraftWrites()
        guard unsavedDrafts.isEmpty, acceptedDrafts.isEmpty else {
            notice = "Finish saving your drafts before updating the sign-in."
            return false
        }
        busy=true;defer{busy=false}
        do {
            try value.validate()
            try await MailClient(login: value).imap(discover: false) { imap in
                let page = try await imap.page(.inbox)
                let library = try PhoneStorage.preferences(value.user)
                try PhoneStorage.setLogin(value)
                closeArchives()
                session = UUID()
                resetReviewSync()
                if login?.user.caseInsensitiveCompare(value.user) == .orderedSame { resetSearch() }
                else {
                    resetFolderFilters()
                    openInlineReplies.removeAll()
                    hiddenRemoteImages.removeAll()
                    composer = nil
                }
                login = value
                demo = false
                user = value.user
                fileShelf = FileShelf(account: value.user)
                prefs = library.values
                if library.unreadableDrafts { notice = "Some drafts couldn’t be opened. Their files are still on this device." }
                folder = .inbox
                loadCache()
                openArchives()
                accept(page, box: .inbox, older: false, name: nil)
                startAutomaticArchiveSearch()
                requestSenderSync(queueIfRunning: true)
                if (try? await imap.discoverFolders()) != nil {
                    customFolders = imap.folders
                    await syncZen(imap)
                }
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
        customFolders = ["Studio Projects"]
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
        mail[0].cc = "studio-team@example.net"
        ingestReview(Page(rows: mail, before: nil, validity: 1), box: .inbox, name: nil, older: false)
        inboxComplete = true
        openArchives()
    }
    func disconnect(){
        guard !busy else{return}
        retryDraftWrites()
        guard unsavedDrafts.isEmpty, acceptedDrafts.isEmpty else {
            notice = "Finish saving your drafts before disconnecting."
            return
        }
        do{
            if !demo{try PhoneStorage.setLogin(nil)}
            session=UUID();login=nil;user="";demo=false;mail=[];prefs=Preferences();folder = .inbox
            resetNavigation()
            customFolders = []; composer=nil; notice=nil
        }catch{notice=error.localizedDescription}
    }
    private func resetReviewSync() {
        senderSyncTimer?.cancel()
        senderSyncTimer = nil
        senderSyncTask?.cancel()
        senderSyncRequested = false
        senderSyncSchedule = SenderSyncSchedule()
        decisionCache = nil
        clearSenderUndo()
        reviewSyncWarning = nil
    }
    private func resetNavigation() {
        closeArchives()
        legacyMoving.removeAll()
        resetReviewSync()
        pendingMove?.cancel()
        pendingMove = nil
        undoTitle = nil
        openInlineReplies.removeAll()
        hiddenRemoteImages.removeAll()
        unsavedDrafts.removeAll()
        acceptedDrafts.removeAll()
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
        resetSearch()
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
        let firstUID = page.before ?? page.rows.map(\.uid).min()
        let serverPath = page.rows.first?.sourceServerPath
        var retainedMail = mail
        retainedMail.removeAll { message in
            guard message.folder == box, message.serverFolder == name else { return false }
            if message.validity != page.validity || retained.contains(message.id) { return true }
            if let serverPath, message.sourceServerPath != serverPath { return true }
            return !older && (page.before == nil || (firstUID.map { message.uid >= $0 } ?? true))
        }
        let oldByID = Dictionary(uniqueKeysWithValues: cached.map { ($0.id, $0) })
        retainedMail += page.rows.map { incoming in
            var row = incoming
            if openingReads[row.id] == session { row.read = true }
            guard row.partial, var existing = oldByID[row.id], !existing.partial,
                  row.sourceServerPath == existing.sourceServerPath else { return row }
            existing.read = row.read
            existing.flagged = row.flagged
            existing.snoozeKeyword = row.snoozeKeyword
            existing.desk=row.desk; existing.replyIDs=row.replyIDs
            return existing
        }
        mail = retainedMail
        previous = page.before
        validity = page.validity
        pagePath = serverPath ?? pagePath
        more = previous != nil
        if name == nil && box == .inbox {
            inboxComplete = page.before == nil
            if !older { checkArchiveEpoch(page.validity) }
            updateZeroScene()
        }
        persistCache()
        if archivePaused && !archiveLoadFailed { archivePaused = false }
        scheduleArchives()
    }
    func refresh(older: Bool = false, quiet: Bool = false) async {
        guard let login, !busy, folder != .drafts, path.isEmpty, composer == nil else { return }
        let box = folder.source, name = customFolder, token = session
        // Only a fetch started after acknowledgement may retire a receipt.
        let acknowledged = Set(archiveJournal?.entries.values.filter { $0.phase == .confirmed }.map(\.id) ?? [])
        let limit = older ? previous : nil, expected = older ? validity : nil
        let expectedPath = older ? pagePath : nil
        quietRefresh = quiet
        busy = true
        defer { busy = false; quietRefresh = false }
        let mainInbox = box == .inbox && name == nil
        do {
            try await MailClient(login: login).imap(discover: !mainInbox) { imap in
                let page = try await imap.page(box, before: limit, expected: expected,
                                               serverFolder: name, expectedPath: expectedPath)
                guard token == session, !Task.isCancelled else { return }
                accept(page, box: box, older: older, name: name, quiet: quiet)
                if mainInbox {
                    if !older { retireReceipts(acknowledged, page: page) }
                    await migrateSnoozes(in: page.rows.filter { !archiveHidden($0) }, using: imap)
                }
                reportSync("success")
                if mainInbox {
                    if !older, (try? await imap.discoverFolders()) != nil {
                        customFolders = imap.folders
                        await syncZen(imap)
                    }
                } else { customFolders = imap.folders }
            }
        } catch {
            guard token == session, !Task.isCancelled, !(error is CancellationError) else { return }
            let failure = error as? InboxSyncError ?? .inbox
            if quiet, case .signIn = failure {
                recordFailure(failure)
            } else if quiet {
                // Keep the last downloaded mail usable and retry on the normal
                // cadence. The inbox still shows its quiet "Downloaded mail"
                // status with a manual Retry control.
                offline = true
                inboxComplete = false
                zeroScene = nil
                syncFailure = nil
                reportSync("background-refresh-failed")
            } else {
                recordFailure(failure)
            }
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
    private var openingReads = [String: UUID]()
    func opened(_ row: Message) {
        guard !row.read, signedIn, row.folder != .drafts else { return }
        var seen = row
        seen.read = true
        update(seen)
        guard let login else { return }
        let token = session
        openingReads[row.id] = token
        Task {
            defer { if openingReads[row.id] == token { openingReads[row.id] = nil } }
            do {
                try await MailClient(login: login).imap { imap in
                    try await imap.apply(row, target: nil, verifyExists: true, read: true)
                }
                guard token == session else { return }
                persistCache()
            } catch {
                guard token == session, var latest = message(row.id),
                      latest.sourceServerPath == row.sourceServerPath, latest.read else { return }
                latest.read = false
                update(latest)
                persistCache()
                recordFailure(error as? InboxSyncError ?? .inbox)
            }
        }
    }

    func full(_ message: Message) async {
        guard message.partial, let login, canLoadMessage(message) else { return }
        let token = session
        do {
            let result = try await MailClient(login: login).imap(cancelConnection: true) { try await $0.open(message) }
            guard token == session, !Task.isCancelled, let current = self.message(message.id),
                  current.sourceServerPath == message.sourceServerPath else { return }
            var full = result
            full.read = current.read
            full.flagged = current.flagged
            update(full)
            persistCache()
        } catch {
            if token == session, !Task.isCancelled { notice = error.localizedDescription }
        }
    }
    private func update(_ message: Message) {
        if let index = mail.firstIndex(where: { $0.id == message.id && $0.sourceServerPath == message.sourceServerPath }) { mail[index] = message }
        if let index = searchResults.firstIndex(where: { $0.id == message.id && $0.sourceServerPath == message.sourceServerPath }) { searchResults[index] = message }
    }
    func apply(_ action: Swipe, to message: Message, restore: Bool = false, hours: Int = 1) async {
        await apply(action, to: [message], restore: restore, hours: hours)
    }
    func apply(_ action: Swipe, to rows: [Message], restore: Bool = false, hours: Int = 1, markRead: Bool? = nil) async {
        if action == .archive && !restore && rows.allSatisfy(\.isInbox) {
            enqueueArchive(rows, completeStep: false)
            return
        }
        guard !busy, action != .off, !rows.isEmpty, !rows.contains(where: archiveHidden) else { return }
        if action == .pin {
            let changes = rows.map { ($0, !pinned($0)) }
            for (message, on) in changes { prefs.pins[message.id] = on }
            save()
            guard let login, !demo else { return }
            let token = session
            busy = true
            defer { busy = false }
            do {
                try await MailClient(login: login).imap { imap in
                    for (message, on) in changes {
                        guard token == session else { return }
                        try await imap.setPin(message, on: on)
                        guard token == session else { return }
                        var latest = self.message(message.id) ?? message
                        latest.flagged = on
                        if !mail.contains(where: { $0.id == latest.id }) { mail.append(latest) }
                        update(latest)
                        prefs.pins[message.id] = nil
                        persistCache()
                        save()
                    }
                }
            } catch {
                if token == session { notice = "Pin change kept on this device. iCloud did not confirm it." }
            }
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
        if target == .archive && name == nil && rows.allSatisfy(\.isInbox) {
            enqueueArchive(rows, completeStep: completeStep)
            return
        }
        guard !busy, !rows.contains(where: archiveHidden) else { return }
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
        undoTitle = eligible.count == 1 ? "Move 1 message" : "Move \(eligible.count) messages"
        legacyMoving = Set(eligible.map(\.id))
        pendingMove = Task {
            do { try await Task.sleep(for: .seconds(moveDelay)) } catch { return }
            while busy && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled else { return }
            pendingMove = nil
            undoTitle = nil
            await perform(eligible, target: target, name: name, read: nil,completeStep:completeStep)
            legacyMoving.removeAll()
            await refresh()
        }
    }
    func undo() {
        if pendingMove == nil, canUndoReview { undoSenderDecision(); return }
        if undoTitle == nil, let newest = archiveUndos.first { undoArchive(newest.id); return }
        if pendingMove != nil { legacyMoving.removeAll() }
        pendingMove?.cancel()
        pendingMove = nil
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
                searchResults.removeAll { $0.id == item.id && $0.sourceServerPath == item.sourceServerPath }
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
    @discardableResult private func persistCache() -> Bool {
        guard login != nil && !demo else { return false }
        do {
            let cache = mail.filter { archiveJournal?.entries[$0.id]?.phase != .confirmed }
            try RecentMessageCache.save(cache, account: user)
            return true
        } catch { return false }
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
    func remoteImagePolicy(for message: Message) -> RemoteImagePolicy {
        guard !offline else { return .unavailable }
        guard message.isInbox, let domain = ReviewAddress.domain(of: message.address) else { return .manual }
        switch prefs.domainReview.decisions[domain] {
        case "allowed": return .automatic
        case "declined": return .blocked
        default: return .manual
        }
    }
    func setRemoteImagesHidden(_ hidden: Bool, for messageID: String) {
        if hidden { hiddenRemoteImages.insert(messageID) }
        else { hiddenRemoteImages.remove(messageID) }
    }
    func reviewDomain(of message: Message) -> String? {
        guard message.isInbox, !senderAddresses.contains(where: {
            $0.caseInsensitiveCompare(message.address.trimmed) == .orderedSame
        }) else { return nil }
        return ReviewAddress.domain(of: message.address)
    }
    var pendingReviewCount: Int { mail.filter { !archiveHidden($0) && reviewStatus($0) == .pending }.count }
    var hiddenReadCount: Int {
        guard unread, folder == .inbox, customFolder == nil, query.isEmpty else { return 0 }
        return current.filter { $0.read && !snoozed($0) && reviewStatus($0) == .allowed && !isHeld($0) }.count
    }
    func reviewDomains(_ decision: DomainDecision) -> [String] {
        var domains = Set(prefs.domainReview.decisions.filter {
            $0.value == decision.rawValue && prefs.domainReview.restoredFamiliar?.contains($0.key) != true
        }.keys)
        if decision == .pending {
            let pending = mail.filter { reviewStatus($0) == .pending }
            domains.formUnion(pending.compactMap { ReviewAddress.domain(of: $0.address) })
        }
        return domains.sorted()
    }
    func reviewMessages(_ domain: String) -> [Message] {
        mail.filter {
            !archiveHidden($0) && reviewDomain(of: $0) == domain
        }.sorted { $0.date > $1.date }
    }
    private var reviewingDomain: String?
    var canUndoReview: Bool { undoReview != nil }
    func decide(_ domain: String, _ decision: DomainDecision) {
        guard let host = ReviewAddress.normalizeDomain(domain) else { return }
        let previous = prefs.domainReview.decisions[host] ?? "pending"
        let wasFamiliar = prefs.domainReview.restoredFamiliar?.contains(host) == true
            || (prefs.domainReview.decisions[host] == nil && prefs.domainReview.known.contains(host))
        guard applyChoice(host, decision.rawValue) else { return }
        reviewingDomain = host
        undoReview = { [weak self] in self?.applyChoice(host, previous, restoreFamiliar: wasFamiliar) ?? false }
    }

    func undoSenderDecision() {
        if undoReview?() == true { clearSenderUndo() }
    }

    private func clearSenderUndo() {
        reviewingDomain = nil
        undoReview = nil
    }

    private func commitSenderReview(_ review: DomainReview) throws {
        let previous = prefs.domainReview
        var updated = prefs
        updated.domainReview = review
        // Release rows already waiting on this choice while preserving unrelated quiet batches.
        let own = senderAddresses
        if !updated.zen.deferred.isEmpty {
            for row in mail where row.isInbox && updated.zen.deferred[row.id] != nil {
                if previous.status(sender: row.address, ownAddresses: own) != "allowed",
                   review.status(sender: row.address, ownAddresses: own) == "allowed" {
                    updated.zen.deferred[row.id] = nil
                }
            }
        }
        if login != nil, !demo { try PhoneStorage.save(updated, user: user) }
        prefs = updated
        updateZeroScene()
    }

    private func applyChoice(_ domain: String, _ value: String, restoreFamiliar: Bool = false) -> Bool {
        var review = prefs.domainReview
        review.decide(domain, value)
        if restoreFamiliar {
            var familiar = review.restoredFamiliar ?? []
            familiar.insert(domain)
            review.restoredFamiliar = familiar
        }
        do { try commitSenderReview(review) }
        catch {
            notice = "Couldn’t save the sender choice on this iPhone. Try again."
            return false
        }
        requestSenderSync(queueIfRunning: true)
        return true
    }

    /// Merging never changes the active mailbox, search, unread filter or message flags.
    @discardableResult
    func mergeSenderDecisions(_ records: [SenderDecision]) -> [SenderDecision] {
        (try? persistSenderDecisions(records)) ?? []
    }

    private func persistSenderDecisions(_ records: [SenderDecision]) throws -> [SenderDecision] {
        let previous = prefs.domainReview
        var updated = previous
        let uploads = updated.merge(records)
        if previous != updated {
            try commitSenderReview(updated)
            if let host = reviewingDomain, previous.sharedDecisions?[host] != updated.sharedDecisions?[host] {
                clearSenderUndo()
            }
            if previous.decisions != updated.decisions, folder == .inbox, customFolder == nil, zenSession == nil {
                let token = session
                Task { [weak self] in
                    guard let self, self.session == token, self.folder == .inbox,
                          self.customFolder == nil, self.zenSession == nil else { return }
                    await self.refresh(quiet: true)
                }
            }
        }
        return uploads
    }

    func setSenderSyncActive(_ active: Bool) {
        guard senderSyncActive != active else { return }
        senderSyncActive = active
        if active {
            requestSenderSync(queueIfRunning: true)
        } else {
            senderSyncTimer?.cancel()
            senderSyncTimer = nil
            senderSyncRequested = false
            senderSyncTask?.cancel()
        }
    }

    /// Manual refresh joins an active pass. Only a newly saved choice or a new
    /// account/foreground session needs an additional pass behind that work.
    func syncSenderDecisions() async {
        await requestSenderSync()?.value
    }

    @discardableResult
    func requestSenderSync(queueIfRunning: Bool = false) -> Task<Void, Never>? {
        guard senderSyncActive, let login, !demo else { return nil }
        if let senderSyncTask {
            if queueIfRunning { senderSyncRequested = true }
            return senderSyncTask
        }
        guard senderSyncSchedule.resumeIfReady() else {
            if senderSyncTimer == nil { scheduleSenderSync() }
            return nil
        }
        senderSyncTimer?.cancel()
        senderSyncTimer = nil
        let token = session
        syncingReview = true
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.runSenderSync(login: login, token: token)
        }
        // Keep the reference until the transport finishes cancellation so polls cannot overlap.
        senderSyncTask = task
        return task
    }

    private func runSenderSync(login: Login, token: UUID) async {
        var failure: Error?
        do {
            try Task.checkCancellation()
            try await MailClient(login: login).senderSession { imap in
                try await exchangeDecisions(imap, account: login.user, token: token)
            }
        } catch { failure = error }
        let current = token == session && senderSyncActive && !Task.isCancelled
        if current, !(failure is CancellationError) {
            senderSyncSchedule.finish(success: failure == nil)
            if failure == nil {
                reviewSyncWarning = nil
            } else {
                switch failure as? InboxSyncError {
                case .signIn:
                    senderSyncSchedule.rejectLogin()
                    reviewSyncWarning = "Update your iCloud sign-in in Settings to resume sender sync."
                    reportSenderSync("failed stage=signin")
                case .throttled:
                    senderSyncSchedule.throttle()
                    // Throttling is temporary. The review screen still offers a
                    // manual refresh, but routine backoff stays out of the way.
                    reportSenderSync("failed stage=throttled")
                default:
                    let issue = failure as? SenderSyncIssue
                    reportSenderSync("failed stage=\(issue.map { String(describing: $0) } ?? "network")")
                    // Network and server hiccups retry in the background. Keep
                    // authentication failures visible because they need a fix.
                }
            }
        }

        senderSyncTask = nil
        syncingReview = false
        let again = senderSyncRequested
        senderSyncRequested = false
        guard senderSyncActive, self.login != nil, !demo else { return }
        if again && (!current || failure == nil) { requestSenderSync() }
        else { scheduleSenderSync() }
    }

    private func scheduleSenderSync() {
        guard !senderSyncSchedule.loginRejected else { return }
        let delay = senderSyncSchedule.retryAfter.map { max(.zero, ContinuousClock.now.duration(to: $0)) }
            ?? senderSyncSchedule.nextDelay
        let token = session
        senderSyncTimer = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.session == token, !Task.isCancelled else { return }
            self.senderSyncTimer = nil
            self.requestSenderSync()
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
        let uploads = try persistSenderDecisions(Array(snapshot.records.values))
        try await imap.appendDecisions(uploads, account: account) { choice in
            token == session && !Task.isCancelled && prefs.domainReview.sharedDecisions?[choice.domain] == choice
        }
        guard token == session, !Task.isCancelled else { return }
        reportSenderSync("ok remote=\(snapshot.records.count) uploads=\(uploads.count)")
    }

    private func reportSenderSync(_ result: String) {
        if ProcessInfo.processInfo.arguments.contains("--sender-sync-status") {
            print("BUDDHA_SENDER_SYNC \(result)")
            fflush(stdout)
        }
    }

    func refreshWhileActive() async {
        retryDraftWrites()
        if archiveLoadFailed && signedIn { openArchives() }
        // Inbox and archive refresh keep their normal cadence. Sender sync has its own timer.
        if !archiveLoadFailed { archivePaused = false }
        scheduleArchives()
        if path.isEmpty && composer == nil && folder != .drafts && zenSession == nil { await refresh(quiet:true) }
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
    func responseDraft(for message: Message, mode: ReplyMode = .reply) -> Draft? {
        if let exact = prefs.drafts.first(where: {
            $0.sourceMessageID == message.id && ($0.responseMode == .forward) == (mode == .forward)
        }) { return exact }
        guard mode != .forward, !message.mid.isEmpty else { return nil }
        let candidates = prefs.drafts.filter { $0.sourceMessageID == nil && $0.inReplyTo == message.mid }
        guard !candidates.isEmpty else { return nil }
        let senderSuffix = ", \(message.address) wrote:"
        let quotedBody = message.body.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
        // Legacy replies stored a locally formatted date in the quote header.
        // The message ID, sender and quoted text identify the reply across time zones.
        return candidates.first { candidate in
            guard let lineEnd = candidate.original.firstIndex(of: "\n") else { return false }
            let header = candidate.original[..<lineEnd]
            return header.hasPrefix("On ") && header.hasSuffix(senderSuffix)
                && candidate.original[candidate.original.index(after: lineEnd)...] == quotedBody
        }
    }

    @discardableResult
    func startResponse(_ mode: ReplyMode, to message: Message, inline: Bool = false) -> Draft? {
        guard !message.partial, !busy, composer == nil else { return nil }
        let receiving = replySender(to: message)
        var baseline = message.respond(mode, as: receiving)
        baseline.from = mode == .forward ? defaultSender : receiving
        let own = Set(senderAddresses.map { $0.lowercased() })
        baseline.cc = MIME.addresses(baseline.cc).filter { !own.contains($0.lowercased()) }.joined(separator: ", ")
        var draft = responseDraft(for: message, mode: mode) ?? baseline
        if mode == .all, draft.responseMode != .all {
            var existing = Set(MIME.addresses(draft.to + "," + draft.cc + "," + draft.bcc).map { $0.lowercased() })
            let additional = MIME.addresses(baseline.to + "," + baseline.cc).filter { existing.insert($0.lowercased()).inserted }
            draft.cc = ([draft.cc].filter { !$0.isEmpty } + additional).joined(separator: ", ")
        }
        draft.sourceMessageID = message.id
        if mode == .all || draft.responseMode == nil { draft.responseMode = mode }
        keep(draft)
        if inline { openInlineReplies.insert(message.id) }
        else { composer = draft }
        return draft
    }

    func replySender(to message: Message) -> String {
        guard message.folder != .sent else { return defaultSender }
        if let delivery = message.deliveryAddress,
           let matched = senderAddresses.first(where: { $0.caseInsensitiveCompare(delivery) == .orderedSame }) {
            return matched
        }
        let recipients = Set(MIME.addresses(message.to + "," + message.cc).map { $0.lowercased() })
        return senderAddresses.first { recipients.contains($0.lowercased()) } ?? defaultSender
    }

    func showComposer(for draft: Draft) {
        guard composer == nil, !busy else { return }
        composer = prefs.drafts.first { $0.id == draft.id } ?? draft
    }

    func closeInlineReply(_ draft: Draft, messageID: String) {
        guard keep(draft) else { return }
        openInlineReplies.remove(messageID)
    }

    func closeComposer(_ draft: Draft) {
        if keep(draft), composer?.id == draft.id { composer = nil }
    }

    func isDraftSaved(_ id: UUID) -> Bool {
        !unsavedDrafts.contains(id) && prefs.drafts.contains { $0.id == id }
    }

    @discardableResult
    func keep(_ value: Draft) -> Bool {
        guard signedIn, !acceptedDrafts.contains(value.id) else { return false }
        var draft = value
        draft.modified = Date()
        prefs.drafts.removeAll { $0.id == draft.id }
        if !draft.empty { prefs.drafts.insert(draft, at: 0) }
        do {
            if let login, !demo {
                let files = try PhoneStorage.drafts(for: login.user)
                if draft.empty { try files.remove(draft.id) }
                else { try files.save(draft) }
            }
            unsavedDrafts.remove(draft.id)
            return true
        } catch {
            unsavedDrafts.insert(draft.id)
            notice = "Couldn’t save this draft on this device. Your edits are available while Buddha Mail is open. Try again."
            return false
        }
    }

    func discard(_ draft: Draft) {
        do {
            if let login, !demo { try PhoneStorage.drafts(for: login.user).remove(draft.id) }
            removeDraftFromInterface(draft)
        } catch {
            notice = "Couldn’t discard this draft. Try again."
        }
    }

    private func removeDraftFromInterface(_ draft: Draft) {
        prefs.drafts.removeAll { $0.id == draft.id }
        unsavedDrafts.remove(draft.id)
        if composer?.id == draft.id { composer = nil }
        if draft.responseMode != .forward, let source = draft.sourceMessageID { openInlineReplies.remove(source) }
    }

    private func retryDraftWrites() {
        guard let login, !demo, let files = try? PhoneStorage.drafts(for: login.user) else { return }
        for id in acceptedDrafts {
            do { try files.remove(id); acceptedDrafts.remove(id) }
            catch { continue }
        }
        for id in unsavedDrafts {
            if let draft = prefs.drafts.first(where: { $0.id == id }) { _ = keep(draft) }
            else { _ = keep(Draft(id: id)) }
        }
    }

    func send(_ draft:Draft) async throws -> Bool {
        guard !busy else{throw MailProblem("A mailbox update is in progress. Please try again shortly.")}
        guard let login,!demo else{throw MailProblem("Preview mode keeps drafts on screen and cannot send email.")}
        guard !acceptedDrafts.contains(draft.id) else { throw MailProblem("This message was already accepted for delivery.") }
        guard keep(draft) else { throw MailProblem("Save this draft before sending. Your edits are still available.") }
        busy = true
        defer { busy = false }
        var outgoing = draft
        if outgoing.from == nil { outgoing.from = defaultSender }
        let saved = try await MailClient(login: login).send(outgoing, aliases: prefs.aliases) { id in
            // SMTP has accepted the message. Clear the draft before attempting the Sent copy.
            self.removeDraftFromInterface(draft)
            do { try PhoneStorage.drafts(for: login.user).remove(draft.id) }
            catch {
                self.acceptedDrafts.insert(draft.id)
                self.notice = "Mail was sent. The local draft will be removed when storage is available."
            }
            if self.zen(.wait), draft.trackReply == true {
                let deadline = Date().addingTimeInterval(Double(self.prefs.zen.options.days)*86_400)
                self.prefs.zen.waiting.append(ZenEntry(id:id,subject:draft.subject.isEmpty ? "(No subject)" : draft.subject,due:deadline))
                self.save()
            }
        }
        if let current=zenCurrent, !current.mid.isEmpty, current.mid == draft.inReplyTo { advanceZen() }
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
        ordered.filter { $0.isInbox && !archiveHidden($0) && !snoozed($0) && !isHeld($0) && reviewStatus($0) == .allowed }
    }
    var priorities: [ZenEntry] {
        let saved=prefs.zen.todos.filter { entry in
            if archiveJournal?.entries[entry.id] != nil { return false }
            guard let row=message(entry.id) else { return true }
            return !isHeld(row) && !snoozed(row) && reviewStatus(row) == .allowed
        }.sorted { ($0.priority ?? .distantPast) > ($1.priority ?? .distantPast) }
        func score(_ m: Message) -> Int {
            (m.desk == true ? 8 : 0) + (pinned(m) ? 4 : 0) + (group(m) == .people ? 2 : 0) + (m.read ? 0 : 1)
        }
        let chosen=Set(saved.map(\.id))
        let dismissed = prefs.zen.dismissedPriorities ?? []
        let suggested = zenRows.filter { !chosen.contains($0.id) && !dismissed.contains($0.id) }
            .sorted { score($0) > score($1) }.map { ZenEntry(id: $0.id, subject: $0.subject, mid: $0.mid) }
        return Array((saved+suggested).prefix(3))
    }
    func dismissPrioritySuggestion(_ id: String) {
        var dismissed = prefs.zen.dismissedPriorities ?? []
        guard dismissed.insert(id).inserted else { return }
        prefs.zen.dismissedPriorities = dismissed
        save()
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
        zenSummary = nil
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

// MARK: - Independent, durable Inbox actions
extension InboxStore {
    private func archiveHidden(_ message: Message) -> Bool {
        archiveJournal?.entries[message.id]?.matches(message) == true
    }

    private func closeArchives() {
        archiveTimer?.cancel()
        archiveWorker?.cancel()
        archiveRefresh?.cancel()
        archiveTimer = nil
        archiveWorker = nil
        archiveRefresh = nil
        archiveJournal = nil
        archivePaused = false
        archiveLoadFailed = false
        archiveUndos = []
        archiveStatus = nil
        archiveNeedsReview = false
        archiveNeedsRetry = false
    }

    private func openArchives() {
        closeArchives()
        guard signedIn else { return }
        do {
            archiveJournal = try ArchiveJournal(file: demo ? nil : ArchiveJournal.url(account:user))
            // A crash may have occurred after a confirmed server move but before cache cleanup.
            let completed = archiveJournal?.entries.values.filter { $0.phase == .confirmed } ?? []
            if !completed.isEmpty {
                for entry in completed { applyArchiveReceipt(entry) }
                save()
                persistCache()
            }
            scheduleArchives()
        } catch {
            archiveLoadFailed = true
            archiveNeedsRetry = true
            archiveStatus = "Unlock this iPhone to resume archive sync."
        }
    }

    private func enqueueArchive(_ rows: [Message], completeStep: Bool) {
        guard signedIn, !rows.isEmpty else { return }
        guard let journal = archiveJournal else {
            notice = ArchiveStorageError.unavailable.localizedDescription
            return
        }
        let group = UUID(), deadline = Date().addingTimeInterval(moveDelay)
        var seen = Set<String>()
        var entries = [ArchiveEntry]()
        for row in rows where row.isInbox && seen.insert(row.id).inserted {
            guard journal.entries[row.id] == nil, !legacyMoving.contains(row.id),
                  let local = message(row.id), local.sourceServerPath == row.sourceServerPath,
                  local.uid > 0, local.validity > 0 else { continue }
            entries.append(ArchiveEntry(local, group:group, deadline:deadline, markRead:prefs.archiveMarksRead, completeStep:completeStep))
        }
        guard !entries.isEmpty else { return }
        do {
            try journal.write(entries)
            if let selected = path.last, entries.contains(where: { $0.id == selected }) { path.removeLast() }
            if let focus = zenSession, focus.ids.indices.contains(focus.index),
               entries.contains(where: { $0.id == focus.ids[focus.index] }) { advanceZen() }
            scheduleArchives()
        } catch { notice = ArchiveStorageError.unavailable.localizedDescription }
    }

    func undoArchive(_ id: UUID) {
        guard let journal = archiveJournal else { return }
        do {
            if try journal.cancel(id, now:Date()) {
                updateZeroScene()
                // If the Inbox was paged out during Undo, re-fetch it rather than inventing a row.
                if !demo && folder == .inbox && path.isEmpty && !offline { requestArchiveRefresh() }
            }
        } catch { notice = ArchiveStorageError.unavailable.localizedDescription }
        scheduleArchives()
    }

    func retryArchives() {
        if archiveLoadFailed { openArchives(); return }
        guard let journal = archiveJournal else { return }
        do {
            var check = journal.entries.values.filter { $0.phase == .review }
            for i in check.indices { check[i].phase = .checking; check[i].dispatches = 0 }
            try journal.write(check)
            archivePaused = false
            scheduleArchives()
        } catch { notice = ArchiveStorageError.unavailable.localizedDescription }
    }

    func dismissUncertainArchives() {
        guard let journal = archiveJournal else { return }
        do {
            let ids = journal.entries.values.filter { $0.phase == .review }.map(\.id)
            try journal.write(removing:ids)
            scheduleArchives()
            requestArchiveRefresh()
        } catch { notice = ArchiveStorageError.unavailable.localizedDescription }
    }

    private func checkArchiveEpoch(_ validity: Int) {
        guard let journal = archiveJournal, validity > 0 else { return }
        let stale = journal.entries.values.filter { $0.validity != validity && $0.phase != .review }
        guard !stale.isEmpty else { return }
        do {
            var unresolved = stale.filter { $0.phase != .confirmed }
            for i in unresolved.indices { unresolved[i].phase = .review }
            try journal.write(unresolved, removing:stale.filter { $0.phase == .confirmed }.map(\.id))
            if !unresolved.isEmpty {
                notice = "iCloud changed the Inbox identifiers. Check Inbox and Archive before moving those messages again."
            }
        } catch { archivePaused = true }
    }

    private func retireReceipts(_ acknowledged: Set<String>, page: Page) {
        guard !acknowledged.isEmpty, let journal = archiveJournal else { return }
        let received = Set(page.rows.map(\.id))
        let minimum = page.before ?? page.rows.map(\.uid).min()
        let expired = journal.entries.values.filter { entry in
            entry.phase == .confirmed && acknowledged.contains(entry.id) && !received.contains(entry.id) &&
            (page.before == nil || entry.uid >= (minimum ?? Int.max) || entry.deadline < Date().addingTimeInterval(-604800))
        }
        guard !expired.isEmpty, persistCache() else { return }
        try? journal.write(removing:expired.map(\.id))
        scheduleArchives()
    }

    /// Undo timers remain independent even when another account operation is waiting on the network.
    private func scheduleArchives() {
        archiveTimer?.cancel()
        archiveTimer = nil
        guard let journal = archiveJournal else { return }
        let now = Date()
        let active = journal.entries.values.filter { $0.phase != .confirmed }
        let undoable = active.filter { $0.phase == .waiting && $0.deadline > now }
        let groups = Dictionary(grouping:undoable, by:\.group)
        archiveUndos = groups.values.sorted { $0[0].deadline > $1[0].deadline }.map { batch in
            let first = batch[0]
            let subject = (mail.first(where: { first.matches($0) }) ?? searchResults.first(where: { first.matches($0) }))?.subject.trimmed
            let title = batch.count > 1 ? "Archived \(batch.count) messages" :
                (subject?.isEmpty == false ? "Archived · " + String((subject ?? "").prefix(65)) : "Message archived")
            return ArchiveUndo(id:first.group,title:title,count:batch.count)
        }
        let ready = journal.ready(at:now)
        let review = active.filter { $0.phase == .review }.count
        archiveNeedsReview = review > 0
        archiveNeedsRetry = archivePaused && !ready.isEmpty
        if review > 0 {
            archiveStatus = review == 1 ? "Check one move in Inbox and Archive." : "Check \(review) moves in Inbox and Archive."
        } else if archiveNeedsRetry {
            archiveStatus = "Waiting to sync \(ready.count) with iCloud."
        } else if !ready.isEmpty {
            archiveStatus = "Syncing Archive…"
        } else { archiveStatus = nil }
        if let deadline = undoable.map(\.deadline).min() {
            let token = session
            archiveTimer = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(min(4, max(0.001, deadline.timeIntervalSinceNow)))) }
                catch { return }
                guard let self, self.session == token else { return }
                self.scheduleArchives()
            }
        }
        guard archiveWorker == nil, !archivePaused, !ready.isEmpty else { return }
        let token = session
        archiveWorker = Task { [weak self] in
            guard let self, self.session == token else { return }
            await self.drainArchives(journal:journal, token:token)
        }
    }

    private func drainArchives(journal: ArchiveJournal, token: UUID) async {
        var completed = false
        defer {
            if token == session && archiveJournal === journal {
                archiveWorker = nil
                if completed {
                    save()
                    persistCache()
                    if !demo { requestArchiveRefresh() }
                }
                scheduleArchives()
            }
        }
        do {
            if demo {
                let due = journal.ready(at:Date())
                try journal.write(removing:due.map(\.id))
                for entry in due { applyArchiveReceipt(entry) }
                completed = !due.isEmpty
                updateZeroScene()
                return
            }
            guard let login else { archivePaused = true; return }
            try await MailClient(login:login).imap { imap in
                let batch = try await imap.beginArchiveBatch()
                // A single session serves the burst. Each item is rechecked after any suspension.
                var handled = Set<String>()
                while let action = journal.ready(at:Date()).first(where: { !handled.contains($0.id) }) {
                    guard token == session, archiveJournal === journal, !Task.isCancelled else { return }
                    handled.insert(action.id)
                    let item = IMAP.ArchiveItem(uid:action.uid, uidValidity:action.validity, sourceServerPath:action.source,
                                                messageID:action.messageID, markRead:action.markRead)
                    var staged = action
                    var outcome: IMAP.ArchiveResult
                    if action.phase == .checking {
                        outcome = try await batch.verify(item, expectedArchivePath:action.destination)
                    } else { outcome = .safeToRetry }
                    guard token == session, archiveJournal === journal, journal.entries[action.id] == action,
                          !Task.isCancelled else { continue }
                    // Verify the final result even after repeated transport failures. A further
                    // mutation requires the user to request another check.
                    if outcome == .safeToRetry && action.dispatches >= 2 { outcome = .reviewRequired }
                    if outcome == .safeToRetry {
                        // A crash during dispatch must lead to verification on restart, never a blind replay.
                        staged.phase = .checking
                        staged.dispatches += 1
                        staged.destination = batch.archiveServerPath
                        try journal.write([staged])
                        do { outcome = try await batch.move(item) }
                        catch let issue as UncertainMailMutation { throw issue }
                        catch {
                            // Preflight failed before a mutating command was attempted.
                            if token == session, archiveJournal === journal, journal.entries[action.id] == staged {
                                try journal.write([action])
                            }
                            throw error
                        }
                    }
                    guard token == session, archiveJournal === journal, journal.entries[action.id] == staged,
                          !Task.isCancelled else { continue }
                    switch outcome {
                    case .archived:
                        staged.phase = .confirmed
                        try journal.write([staged])
                        applyArchiveReceipt(staged)
                        completed = true
                    case .reviewRequired, .safeToRetry:
                        staged.phase = .review
                        try journal.write([staged])
                    case .rejected(let explanation):
                        try journal.write(removing:[staged.id])
                        notice = explanation
                        requestArchiveRefresh()
                    }
                }
            }
        } catch {
            guard token == session, archiveJournal === journal else { return }
            archivePaused = true
        }
    }

    private func applyArchiveReceipt(_ entry: ArchiveEntry) {
        let row = mail.first(where:entry.matches) ?? searchResults.first(where:entry.matches)
        mail.removeAll(where:entry.matches)
        searchResults.removeAll(where:entry.matches)
        if demo, var copy = row {
            copy.folder = .archive
            copy.serverFolder = nil
            copy.sourceServerPath = nil
            nextUID += 1
            copy.uid = nextUID
            if entry.markRead { copy.read = true }
            mail.append(copy)
        }
        if entry.completeStep { prefs.zen.todos.removeAll { $0.id == entry.id } }
        prefs.zen.snoozes[entry.id] = nil
        prefs.zen.deferred[entry.id] = nil
        prefs.pins[entry.id] = nil
        prefs.snoozes[entry.id] = nil
        if !demo { inboxComplete = false }
        updateZeroScene()
    }

    private func requestArchiveRefresh() {
        guard !demo, archiveRefresh == nil else { return }
        let token = session
        archiveRefresh = Task { [weak self] in
            // Coalesce a run of adjacent actions, and never reset the current filter or navigation.
            do { try await Task.sleep(for:.milliseconds(350)) } catch { return }
            guard let self, self.session == token else { return }
            defer { if self.session == token { self.archiveRefresh = nil } }
            while self.busy && !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(150)) } catch { return }
            }
            guard self.session == token, !Task.isCancelled, self.folder.source == .inbox || self.folder == .archive else { return }
            await self.refresh(quiet:true)
        }
    }
}
