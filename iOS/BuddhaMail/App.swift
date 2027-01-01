import SwiftUI
import UIKit

@main struct BuddhaMailApp: App {
    @StateObject private var store=InboxStore()
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store)
                .tint(.accentColor)
        }
    }
}

struct RootView:View {
    @EnvironmentObject private var store:InboxStore
    @Environment(\.scenePhase) private var phase
    @State private var settings=false
    var body:some View {
        let nextWake = [store.nextSnoozeWake,store.nextZenWake].compactMap { $0 }.min()
        Group {
            if store.signedIn {
                let focusedSession = store.zen(.focus) ? store.zenSession : nil
                ZStack {
                    Group {
                        if UIDevice.current.userInterfaceIdiom == .pad {
                            IPadMailView(showSettings: $settings)
                        } else {
                            NavigationStack(path: $store.path) {
                                PhoneMailboxView(showSettings: $settings)
                                    .navigationDestination(for: String.self) { id in ReaderView(id: id) }
                            }
                        }
                    }
                    .opacity(focusedSession == nil ? 1 : 0)
                    .allowsHitTesting(focusedSession == nil)
                    .disabled(focusedSession != nil)
                    .accessibilityHidden(focusedSession != nil)

                    if let focusedSession { ZenSessionView(session: focusedSession) }
                }
            }else{ConnectView()}
        }
        .preferredColorScheme(store.prefs.appearance == .light ? .light : store.prefs.appearance == .dark ? .dark : nil)
        .safeAreaInset(edge: .bottom) {
            if store.signedIn { MailActionFeedback() }
        }
        .task{await store.start()}
        .onChange(of: phase, initial: true) { _, phase in
            store.setSenderSyncActive(phase == .active)
        }
        .task(id: nextWake) {
            guard let nextWake else { return }
            do { try await Task.sleep(for: .seconds(max(0, nextWake.timeIntervalSinceNow))) }
            catch { return }
            store.objectWillChange.send()
        }
        .task(id:phase){
            guard phase == .active else{return}
            await store.refreshWhileActive()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                await store.refreshWhileActive()
                if store.demo {store.objectWillChange.send()}
            }
        }
        .task(id:store.zenSession?.end) {
            guard let end=store.zenSession?.end else { return }
            do { try await Task.sleep(for:.seconds(max(0,end.timeIntervalSinceNow))) } catch { return }
            guard store.zenSession?.end==end else { return }
            store.endZen("Five minutes complete. Continue whenever you like.")
        }
        .sheet(isPresented:$settings){ SettingsView() }
        .editor(item:$store.composer)
        .environmentObject(store.fileShelf)
        .alert("Buddha Mail",isPresented:Binding(get:{store.notice != nil},set:{if !$0{store.notice=nil}})){
            Button("OK"){store.notice=nil}
        }message:{Text(store.notice ?? "")}
    }
}

private struct IPadMailView: View {
    private enum Layout: Equatable {
        case wide, split, stacked

        init(width: CGFloat, compact: Bool, accessibilityText: Bool) {
            // A split must still leave roughly 440 points for the reader. At
            // accessibility sizes the list and reader both need more room.
            if !compact && width >= (accessibilityText ? 1_350 : 1_050) { self = .wide }
            else if !compact && width >= (accessibilityText ? 950 : 720) { self = .split }
            else { self = .stacked }
        }
    }

    @EnvironmentObject private var store: InboxStore
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var showSettings: Bool
    @State private var selectedID: String?
    @State private var compactPath = [String]()
    @State private var foldersVisible = true
    @State private var showFolders = false
    @State private var fullScreenReading = false
    @State private var showDay = false
    @State private var showReview = false
    @State private var showReminders = false
    @State private var showFiles = false

    private var selectedMessage: Message? { selectedID.flatMap(store.message) }

    var body: some View {
        GeometryReader { geometry in
            let layout = Layout(width: geometry.size.width, compact: sizeClass == .compact,
                                accessibilityText: typeSize.isAccessibilitySize)
            let reading = layout != .stacked && fullScreenReading && selectedMessage != nil
            let rail = layout == .wide && foldersVisible && !reading
            NavigationStack(path: $compactPath) {
                HStack(spacing: 0) {
                    if rail {
                        MailboxRail().frame(width: 214)
                        Divider()
                    }
                    if !reading {
                        MailboxList(
                            phone: false,
                            showDay: $showDay,
                            showReview: $showReview,
                            selectedID: selectedID,
                            openMessage: { open($0, layout: layout) }
                        ) {
                            HStack(spacing: 8) {
                                BrandMark(size: 28)
                                if layout == .wide {
                                    Text(store.folderTitle)
                                        .font(.title.bold())
                                        .accessibilityAddTraits(.isHeader)
                                } else {
                                    Button { showFolders = true } label: { MailboxTitle() }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Mailboxes")
                                        .accessibilityValue(store.folderTitle)
                                        .accessibilityAddTraits(.isHeader)
                                        .accessibilityIdentifier("mailboxPicker")
                                        .keyboardShortcut("1", modifiers: [.command, .option])
                                        .disabled(store.busy)
                                }
                            }
                        }
                        .frame(width: layout == .stacked ? nil : layout == .wide ? 322 : 278)
                        .frame(maxWidth: layout == .stacked ? .infinity : nil)
                    }
                    if layout != .stacked {
                        if !reading { Divider() }
                        if let selectedID, selectedMessage != nil {
                            ReaderView(id: selectedID, inlineReplyEnabled: true).id(selectedID)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ContentUnavailableView(
                                "Select a message", systemImage: "envelope",
                                description: Text("Your selected message will open here.")
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                .background(Color(uiColor: .systemBackground))
                .searchable(text: $store.query, prompt: searchPrompt(store))
                .navigationTitle(store.folderTitle)
                .compactTitle()
                .navigationDestination(for: String.self) { id in
                    ReaderView(id: id, inlineReplyEnabled: false).id(id)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) { composeButton }
                        }
                }
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                    }
                    if layout == .wide && !reading {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { foldersVisible.toggle() } label: {
                                Label(foldersVisible ? "Hide folders" : "Show folders", systemImage: "sidebar.left")
                            }
                            .keyboardShortcut("1", modifiers: [.command, .option])
                        }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if reading {
                            Button("Exit full-screen reading", systemImage: "arrow.down.right.and.arrow.up.left") {
                                fullScreenReading = false
                            }
                            .keyboardShortcut(.escape, modifiers: [])
                        } else if layout != .stacked && selectedMessage != nil {
                            Button("Read full screen", systemImage: "arrow.up.left.and.arrow.down.right") {
                                fullScreenReading = true
                            }
                        }
                        composeButton
                        MailboxTools(showSettings: $showSettings, showReview: $showReview,
                                     showReminders: $showReminders, showFiles: $showFiles,
                                     showDay: $showDay, showsZenToggle: true)
                    }
                }
            }
            .onChange(of: layout, initial: true) { _, layout in
                if layout == .stacked {
                    fullScreenReading = false
                    compactPath = selectedMessage.map { [$0.id] } ?? []
                } else {
                    compactPath = []
                }
            }
            .onChange(of: store.folder) { _, _ in clearReader() }
            .onChange(of: store.customFolder) { _, _ in clearReader() }
            .onChange(of: store.query) { _, query in
                if !query.trimmed.isEmpty {
                    fullScreenReading = false
                    compactPath = []
                }
            }
            .onChange(of: selectedMessage?.id) { _, availableID in
                if availableID == nil && selectedID != nil { clearReader() }
            }
            .mailboxSheets(showFiles: $showFiles, showReview: $showReview, showReminders: $showReminders)
            .zenDaySheet(show: $showDay) { open($0, layout: layout) }
            .sheet(isPresented: $showFolders) {
                NavigationStack {
                    MailboxRail(onChoose: { showFolders = false })
                        .navigationTitle("Mailboxes")
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showFolders = false }
                            }
                        }
                }
            }
        }
    }

    private var composeButton: some View {
        Button("Compose message", systemImage: "square.and.pencil") { store.composer = Draft() }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(store.busy)
    }

    private func open(_ id: String, layout: Layout) {
        selectedID = id
        if layout == .stacked { compactPath = [id] }
    }

    private func clearReader() {
        selectedID = nil
        compactPath = []
        fullScreenReading = false
    }
}

private struct MailboxRail: View {
    @EnvironmentObject private var store: InboxStore
    var onChoose: () -> Void = {}

    var body: some View {
        List {
            ForEach(Mailbox.allCases) { box in
                item(box.rawValue, icon: box.systemName, selected: store.customFolder == nil && store.folder == box) {
                    await store.choose(box)
                }
            }
            ForEach(store.customFolders, id: \.self) { name in
                item(IMAP.folderName(name), icon: "folder", selected: store.customFolder == name) {
                    await store.choose(.inbox, custom: name)
                }
            }
        }
        .listStyle(.plain)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private func item(_ name: String, icon: String, selected: Bool, action: @escaping () async -> Void) -> some View {
        Button {
            onChoose()
            Task { await action() }
        } label: {
            Label(name, systemImage: icon)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .listRowBackground(selected ? Color.accentColor.opacity(0.14) : Color.clear)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(store.busy)
    }
}

private struct MailActionFeedback: View {
    @EnvironmentObject private var store: InboxStore
    @State private var showUncertainArchiveOptions = false

    var body: some View {
        if store.archiveStatus != nil || !store.archiveUndos.isEmpty || store.undoTitle != nil || store.canUndoReview {
            VStack(spacing: 0) {
                Divider()
                if let status = store.archiveStatus {
                    archiveStatus(status)
                }
                if !store.archiveUndos.isEmpty {
                    ArchiveUndoStrip(actions: store.archiveUndos) { store.undoArchive($0) }
                }
                if let title = store.undoTitle {
                    feedbackRow(title, icon: "arrow.uturn.backward", button: "Undo", action: store.undo)
                }
                if store.canUndoReview {
                    feedbackRow("Sender review updated", icon: "person.crop.circle.badge.checkmark", button: "Undo", action: store.undoSenderDecision)
                }
            }
            .font(.subheadline)
            .background(.bar)
            .confirmationDialog("Show unresolved mail in Inbox?", isPresented: $showUncertainArchiveOptions, titleVisibility: .visible) {
                Button("Show in Inbox") { store.dismissUncertainArchives() }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Buddha Mail will refresh the Inbox. Messages that are still there will reappear.")
            }
        }
    }

    private func archiveStatus(_ title: String) -> some View {
        HStack(spacing: 12) {
            Label(title, systemImage: store.archiveNeedsReview ? "exclamationmark.circle" : "icloud")
            Spacer(minLength: 0)
            if store.archiveNeedsReview {
                Menu {
                    Button("Check again", action: store.retryArchives)
                    Button("Show in Inbox") { showUncertainArchiveOptions = true }
                } label: {
                    Text("Options").frame(minWidth: 44, minHeight: 44)
                }
            } else if store.archiveNeedsRetry {
                Button(action: store.retryArchives) {
                    Text("Retry").frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func feedbackRow(_ title: String, icon: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Label(title, systemImage: icon)
            Spacer(minLength: 0)
            Button(action: action) {
                Text(button).frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .fontWeight(.semibold)
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .contain)
    }
}

private struct ArchiveUndoStrip: View {
    let actions: [ArchiveUndo]
    let undoArchive: (UUID) -> Void

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(actions) { action in
                        card(action)
                            .containerRelativeFrame(.horizontal) { width, _ in
                                actions.count == 1 ? width : width * 0.83
                            }
                            .id(action.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .onChange(of: actions.first?.id) { _, id in
                if let id { scroll.scrollTo(id, anchor: .leading) }
            }
        }
        .padding(.vertical, 6)
        .accessibilityLabel("Recent archives")
    }

    private func card(_ action: ArchiveUndo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "archivebox").foregroundStyle(.tint).accessibilityHidden(true)
            Text(action.title).lineLimit(1)
            Spacer(minLength: 0)
            Button { undoArchive(action.id) } label: {
                Text("Undo").frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .fontWeight(.semibold)
            .accessibilityLabel("Undo \(action.title)")
            .accessibilityIdentifier("archiveUndo")
        }
        .padding(.horizontal, 12)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }
}

extension View {
    @ViewBuilder func editor(item:Binding<Draft?>)->some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            self.sheet(item: item) { draft in
                ComposeView(draft: draft)
                    .presentationDetents([.large])
            }
        } else {
            self.fullScreenCover(item: item) { draft in ComposeView(draft: draft) }
        }
    }
    @ViewBuilder func addressInput()->some View {
        #if os(iOS)
        self.keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        self.autocorrectionDisabled()
        #endif
    }
    @ViewBuilder func compactTitle()->some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

struct BrandMark:View {
    var size: CGFloat = 88

    var body:some View {
        Image("BrandMark")
            .resizable().scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
            .shadow(color: Color.orange.opacity(0.18), radius: size * 0.16, y: size * 0.07)
            .accessibilityHidden(true)
    }
}

private struct InboxZeroView: View {
    @EnvironmentObject private var store: InboxStore
    @Environment(\.colorScheme) private var scheme
    let scene: InboxZeroScene

    var body: some View {
        VStack(spacing: 10) {
            Image("InboxZero-" + scene.rawValue)
                .resizable()
                .scaledToFit()
                .brightness(scheme == .dark ? -0.13 : 0)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .accessibilityLabel(Text(scene.description))
                .padding(.bottom, 10)
            Text("Inbox zero. Inner peace.")
                .font(.system(.title2, design: .serif, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(scene == .stillness ? "Your inbox is clear. Take a breath." : "Your inbox is clear. Time for tea.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if store.mail.contains(where: { $0.isInbox }) {
                Text("Snoozed messages and mail held for sender review stay in their own views.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if store.demo {
                Button {
                    store.switchPreviewScene()
                } label: {
                    Label(scene == .stillness ? "See the tea break" : "See the lotus pond",
                          systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }
}

struct ConnectView:View {
    @EnvironmentObject private var store:InboxStore
    @State private var user=""
    @State private var password=""
    var body:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:20){
                VStack(spacing:8){
                    BrandMark().padding(.bottom,8)
                    Text("Buddha Mail").font(.system(.largeTitle, design: .rounded, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Inbox zero. Inner peace.")
                        .font(.system(.title3, design: .serif).italic()).foregroundStyle(Color.accentColor)
                }.multilineTextAlignment(.center).frame(maxWidth:.infinity).padding(.bottom,8)
                VStack(spacing:0){
                    TextField("iCloud Mail address",text:$user).addressInput().textContentType(.username).padding()
                    Divider().padding(.horizontal)
                    SecureField("App-specific password",text:$password).textContentType(.password).padding()
                }
                .background(.quaternary.opacity(0.55),in:RoundedRectangle(cornerRadius:16))
                Button {
                    let details=Login(user:user.trimmed.lowercased(),password:password.trimmed)
                    Task{await store.connect(details);password=""}
                } label:{
                    HStack{
                        if store.busy {ProgressView().tint(.white)}
                        Text(store.busy ? "Connecting…":"Connect iCloud Mail").font(.headline)
                    }.frame(maxWidth:.infinity).padding(.vertical,9)
                }.buttonStyle(.borderedProminent).disabled(store.busy || user.trimmed.isEmpty || password.trimmed.isEmpty)
                Label("Your password stays in this device’s Keychain. Buddha Mail connects directly to Apple.",systemImage:"lock.shield")
                    .font(.subheadline).foregroundStyle(.secondary)
                Divider()
                Text("Use Sign-In and Security → App-Specific Passwords in your Apple Account. Generate a password for Buddha Mail on this device.")
                    .font(.subheadline)
                Link("Open Apple Account",destination:URL(string:"https://account.apple.com/")!).font(.headline)
                Button("Explore with sample mail"){store.preview()}.disabled(store.busy).frame(maxWidth:.infinity).padding(.vertical,12)
            }.frame(maxWidth:500).padding(.horizontal,26).padding(.vertical,32)
        }
        .background(LinearGradient(colors: [Color.orange.opacity(0.09), .clear],
                                   startPoint: .top, endPoint: .center).ignoresSafeArea())
    }
}

extension Grouping {
    var color:Color {
        switch self {case .people:return .teal;case .pinned:return .accentColor;case .alerts:return .purple;case .news:return .orange}
    }
}
struct Avatar:View {
    let name:String
    private var color:Color {
        let colors:[Color]=[.blue,.purple,.orange,.teal,.indigo,.pink,.cyan]
        return colors[name.utf8.reduce(0){($0*31+Int($1))%colors.count}]
    }
    var body:some View {
        let short=name.split(separator:"@").first ?? "?"
        let initials=short.split(whereSeparator:{" ._-".contains($0)}).prefix(2).compactMap{$0.first}
        Text(String(initials).uppercased()).font(.subheadline.bold()).foregroundStyle(color)
            .frame(width:40,height:40).background(color.opacity(0.13),in:Circle())
    }
}
struct MessageRow: View {
    let m: Message
    @EnvironmentObject var store: InboxStore
    @Environment(\.dynamicTypeSize) private var typeSize

    private var status: String {
        var labels = [m.read ? "Read" : "Unread"]
        if store.pinned(m) { labels.append("Pinned") }
        if !m.files.isEmpty { labels.append("Has attachments") }
        if store.zen(.desk) && m.desk == true { labels.append("Back at my desk") }
        if store.snoozed(m) { labels.append("Snoozed") }
        return labels.joined(separator: ", ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            if !typeSize.isAccessibilitySize {
                Avatar(name: m.label)
                    .overlay(alignment: .topLeading) {
                        if !m.read {
                            Circle().fill(Color.accentColor).frame(width: 9, height: 9).offset(x: -3)
                        }
                    }
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                if typeSize.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if !m.read {
                            Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                        }
                        Text(m.label.isEmpty ? "Unknown sender" : m.label).fontWeight(m.read ? .medium : .bold)
                    }
                    metadata
                } else {
                    HStack(spacing: 6) {
                        Text(m.label.isEmpty ? "Unknown sender" : m.label)
                            .fontWeight(m.read ? .medium : .bold).lineLimit(1)
                            .layoutPriority(1)
                        Spacer(minLength: 0)
                        metadata
                    }
                }
                Text(m.subject.isEmpty ? "(No subject)" : m.subject)
                    .font(.subheadline).fontWeight(m.read ? .regular : .semibold)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                if store.isArchiveSearchResult(m) {
                    Label("iCloud Archive", systemImage: "archivebox")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                Text(m.summary.isEmpty ? (m.partial ? "Tap to load the message" : "No message text") : m.summary)
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(status)
    }

    private var metadata: some View {
        HStack(spacing: 6) {
            if store.zen(.desk) && m.desk == true {
                Image(systemName: "desktopcomputer").accessibilityHidden(true)
            }
            if store.pinned(m) {
                Image(systemName: "pin.fill").foregroundStyle(Color.accentColor).accessibilityHidden(true)
            }
            if !m.files.isEmpty { Image(systemName: "paperclip").accessibilityHidden(true) }
            if let wake = store.snoozeWake(m), wake > .now {
                Image(systemName: "clock").accessibilityHidden(true)
                Text(wake, style: .relative)
            } else if m.date != .distantPast {
                Text(Calendar.current.isDateInToday(m.date)
                     ? m.date.formatted(date: .omitted, time: .shortened)
                     : m.date.formatted(.dateTime.month(.abbreviated).day()))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }
}

@MainActor private func searchPrompt(_ store: InboxStore) -> String {
    if store.folder == .drafts { return "Search drafts on this device" }
    return store.demo ? "Search sample mail" : "Search iCloud Mail"
}

private struct MailboxTitle: View {
    @EnvironmentObject private var store: InboxStore

    var body: some View {
        HStack(spacing: 8) {
            Text(store.folderTitle)
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
            Image(systemName: "chevron.down")
                .font(.subheadline.weight(.semibold))
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct PhoneMailboxView: View {
    @EnvironmentObject private var store: InboxStore
    @Binding var showSettings: Bool
    @State private var showDay = false
    @State private var showReview = false
    @State private var showReminders = false
    @State private var showFiles = false

    var body: some View {
        MailboxList(phone: true, showDay: $showDay, showReview: $showReview) {
            Menu {
                ForEach(Mailbox.allCases) { box in
                    folderButton(box.rawValue, icon: box.systemName, selected: store.customFolder == nil && store.folder == box) {
                        await store.choose(box)
                    }
                }
                if !store.customFolders.isEmpty {
                    Divider()
                    ForEach(store.customFolders, id: \.self) { name in
                        folderButton(IMAP.folderName(name), icon: "folder", selected: store.customFolder == name) {
                            await store.choose(.inbox, custom: name)
                        }
                    }
                }
            } label: { MailboxTitle() }
            .foregroundStyle(Color.primary)
            .accessibilityLabel("Mailboxes")
            .accessibilityValue(store.folderTitle)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("mailboxPicker")
            .disabled(store.busy)
        }
        .navigationTitle(store.folderTitle)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $store.query, prompt: searchPrompt(store))
        .toolbar {
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
            ToolbarItem(placement: .topBarTrailing) {
                MailboxTools(showSettings: $showSettings, showReview: $showReview,
                             showReminders: $showReminders, showFiles: $showFiles,
                             showDay: $showDay, showsZenToggle: false)
            }
        }
        .mailboxSheets(showFiles: $showFiles, showReview: $showReview, showReminders: $showReminders)
        .zenDaySheet(show: $showDay) { store.path = [$0] }
    }

    private func folderButton(_ title: String, icon: String, selected: Bool, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: selected ? "checkmark" : icon)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MailboxTools: View {
    @EnvironmentObject private var store: InboxStore
    @Binding var showSettings: Bool
    @Binding var showReview: Bool
    @Binding var showReminders: Bool
    @Binding var showFiles: Bool
    @Binding var showDay: Bool
    let showsZenToggle: Bool

    var body: some View {
        Menu {
            Button("Sender Review", systemImage: "person.crop.rectangle") { showReview = true }
            Button("Files", systemImage: "folder") { showFiles = true }
            if !store.demo {
                Button("Tasks & Reminders", systemImage: "checklist") { showReminders = true }
            }
            if store.prefs.zen.options.enabled {
                Button("My day", systemImage: "sun.max") { showDay = true }
            }
            if showsZenToggle {
                Button(zenToggleTitle, systemImage: "leaf", action: toggleZen)
            }
            Button("Settings", systemImage: "gearshape") { showSettings = true }
        } label: { Label("Mailbox tools", systemImage: "ellipsis.circle") }
    }

    private var zenToggleTitle: String {
        store.prefs.zen.options.enabled ? "Switch to Classic" : "Turn on Zen Mode"
    }

    private func toggleZen() {
        store.updateZen { $0.enabled.toggle() }
        Task { await store.uploadZen() }
    }
}

private extension View {
    func mailboxSheets(showFiles: Binding<Bool>, showReview: Binding<Bool>, showReminders: Binding<Bool>) -> some View {
        self.sheet(isPresented: showFiles) { MailFilesView() }
            .sheet(isPresented: showReview) { NavigationStack { DomainReviewView() } }
            .sheet(isPresented: showReminders) {
                NavigationStack {
                    RemindersView().toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showReminders.wrappedValue = false }
                        }
                    }
                }
            }
    }
}

private struct MailboxList<Heading: View>: View {
    @EnvironmentObject private var store: InboxStore
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.isSearching) private var isSearching
    @Environment(\.dynamicTypeSize) private var typeSize
    let phone: Bool
    @Binding var showDay: Bool
    @Binding var showReview: Bool
    var selectedID: String? = nil
    var openMessage: ((String) -> Void)? = nil
    @ViewBuilder var heading: () -> Heading
    @State private var collapsed = Set<Grouping>()
    @State private var selecting = false
    @State private var selected = Set<String>()

    private var selectedRows: [Message] { store.visible.filter { selected.contains($0.id) } }
    private var grouped: Bool { isInboxMailbox && store.prefs.smart && store.query.trimmed.isEmpty && !selecting }
    private var isInboxMailbox: Bool { store.folder == .inbox && store.customFolder == nil }
    private var inboxHome: Bool { isInboxMailbox && store.query.trimmed.isEmpty && !selecting }
    private var archivingInbox: Bool {
        isInboxMailbox && store.query.isEmpty && (store.archiveStatus != nil || !store.archiveUndos.isEmpty)
    }
    private var rightSwipeEdge: HorizontalEdge { layoutDirection == .rightToLeft ? .trailing : .leading }
    private var leftSwipeEdge: HorizontalEdge { layoutDirection == .rightToLeft ? .leading : .trailing }

    var body: some View {
        VStack(spacing: 0) {
            if !phone || !isSearching { mailboxHeading }
            if store.busy && !store.quietRefresh { ProgressView().progressViewStyle(.linear) }
            if selecting { selectionBar }
            if store.folder == .drafts { draftList } else { messages }
        }
        .onChange(of: store.folder) { _, _ in finishSelection() }
        .onChange(of: store.customFolder) { _, _ in finishSelection() }
        .onChange(of: store.query) { _, _ in finishSelection() }
        .safeAreaInset(edge: .bottom) {
            if phone && !selecting && !isSearching { phoneActions }
        }
    }

    private var mailboxHeading: some View {
        let showsLandscape = phone && inboxHome && verticalSize != .compact && !typeSize.isAccessibilitySize
        return heading()
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, showsLandscape ? 22 : 4)
            .padding(.bottom, 4)
            .background {
                if showsLandscape {
                    GeometryReader { proxy in
                        Image("InboxLandscape")
                            .resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .overlay(Color(uiColor: .systemBackground).opacity(0.41))
                            .accessibilityHidden(true)
                    }
                }
            }
    }

    @ViewBuilder private var previewNotice: some View {
        if store.demo && store.query.trimmed.isEmpty {
            HStack {
                Label("Preview • Sample mail", systemImage: "sparkles")
                Spacer(minLength: 8)
                Button {
                    store.disconnect()
                } label: {
                    Text("Exit").frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .disabled(store.busy)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 16)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.accentColor.opacity(0.09))
            .listRowSeparator(.hidden)
        }
    }

    private var phoneActions: some View {
        HStack(spacing: 12) {
            Button {
                store.updateZen { $0.enabled.toggle() }
                Task { await store.uploadZen() }
            } label: {
                HStack(spacing: 8) {
                    ZenLotus().stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                        .frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                    Text(store.prefs.zen.options.enabled ? "Classic" : "Zen Mode")
                }
                .font(.headline)
                .padding(.horizontal, 14)
                .frame(minWidth: 44, minHeight: 44)
                .background(.regularMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.prefs.zen.options.enabled ? "Switch to Classic" : "Turn on Zen Mode")
            Spacer(minLength: 4)
            Button { store.composer = Draft() } label: {
                Image(systemName: "square.and.pencil")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Color.accentColor.gradient, in: Circle())
            }
            .accessibilityLabel("Compose message")
            .keyboardShortcut("n", modifiers: .command)
            .disabled(store.busy)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial)
    }

    @ViewBuilder private var inboxFilters: some View {
        if inboxHome {
            if typeSize.isAccessibilitySize {
                Picker("Inbox view", selection: $store.prefs.smart) {
                    Text("Smart").tag(true)
                    Text("All mail").tag(false)
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                .onChange(of: store.prefs.smart) { _, _ in store.save() }
            } else {
                Picker("Inbox view", selection: $store.prefs.smart) {
                    Text("Smart").tag(true)
                    Text("All mail").tag(false)
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 5)
                .onChange(of: store.prefs.smart) { _, _ in store.save() }
            }
        }
        if !selecting {
            Menu {
                Button(store.unread ? "Show all" : "Unread only",
                       systemImage: store.unread ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
                    store.unread.toggle()
                }
                if !store.visible.isEmpty {
                    Button("Select messages", systemImage: "checkmark.circle") { selecting = true }
                }
            } label: {
                Label(store.unread ? "Unread only" : "Filter and select", systemImage: "line.3.horizontal.decrease.circle")
                    .frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private var offlineStatus: some View {
        if store.offline && store.folder != .drafts {
            VStack(alignment: .leading, spacing: 4) {
                Label(store.syncFailure == nil ? "Downloaded mail" : "Mailbox refresh failed", systemImage: "icloud.slash")
                if let detail = store.syncFailure?.errorDescription {
                    Text(detail).foregroundStyle(.secondary)
                }
                Button {
                    Task { await store.refresh() }
                } label: {
                    Text("Retry").frame(minWidth: 44, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .disabled(store.busy)
                .accessibilityLabel("Retry mailbox refresh")
            }
            .font(.footnote)
        }
    }

    private var draftList: some View {
        let term = store.query.trimmed
        let drafts = store.prefs.drafts.filter { draft in
            term.isEmpty || ([draft.to, draft.cc, draft.bcc, draft.subject, draft.body, draft.from ?? ""] +
                             draft.files.map(\.name)).contains { $0.localizedCaseInsensitiveContains(term) }
        }
        return List {
            previewNotice
            if drafts.isEmpty {
                ContentUnavailableView(
                    term.isEmpty ? "No drafts" : "No matching drafts",
                    systemImage: term.isEmpty ? "doc" : "magnifyingglass",
                    description: Text(term.isEmpty ? "Saved messages and replies appear here." : "Try a different search term.")
                )
                .listRowSeparator(.hidden)
            }
            ForEach(drafts) { draft in
                Button {
                    store.composer = store.prefs.drafts.first { $0.id == draft.id }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(draft.to.isEmpty ? "New message" : draft.to).bold()
                        Text(draft.subject.isEmpty ? "(No subject)" : draft.subject)
                        if !draft.body.isEmpty {
                            Text(draft.body).foregroundStyle(.secondary).lineLimit(2)
                        }
                        if !draft.files.isEmpty {
                            Label(draft.files.count == 1 ? "1 attachment" : "\(draft.files.count) attachments",
                                  systemImage: "paperclip")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.plain)
    }

    var messages:some View {
        let visible=store.visible
        return List {
            previewNotice
            offlineStatus
            inboxFilters
            if inboxHome {
                if store.prefs.zen.options.enabled {
                    ZenInboxStrip(showDay: $showDay)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                }
                reviewSummary
            }
            if !store.query.trimmed.isEmpty && !selecting { serverSearchControls }
            if grouped {
                ForEach(Grouping.allCases){g in
                    let rows=visible.filter{store.group($0)==g}
                    if !rows.isEmpty {
                        Section{
                            if !collapsed.contains(g){ForEach(rows){row($0)}}
                        }header:{
                            Button{
                                if collapsed.contains(g){collapsed.remove(g)}else{collapsed.insert(g)}
                            }label:{
                                HStack{
                                    Label(g.rawValue,systemImage:g.icon).foregroundStyle(g.color)
                                    if !store.zen(.counts) { Text("\(rows.count)").foregroundStyle(.secondary) }
                                    Spacer()
                                    Image(systemName:collapsed.contains(g) ? "chevron.right":"chevron.down").font(.caption)
                                }.font(.subheadline.bold()).textCase(nil)
                                    .frame(minHeight: 44).contentShape(Rectangle())
                            }
                        }
                    }
                }
            }else{ForEach(visible){row($0)}}
            if visible.isEmpty && !archivingInbox && store.showInboxZero, let scene = store.zeroScene {
                InboxZeroView(scene: scene).listRowSeparator(.hidden)
            } else if visible.isEmpty && store.folder == .inbox && store.customFolder == nil && store.query.isEmpty && store.hiddenReadCount == 0 && store.mail.contains(where:store.isHeld) {
                ContentUnavailableView("Quiet delivery",systemImage:"clock",description:Text("New mail will appear in the next batch."))
            } else if visible.isEmpty && !store.busy && !store.searching {
                if store.hiddenReadCount > 0 || store.searchHidesReadMatches {
                    ContentUnavailableView("No unread messages", systemImage: "envelope.open",
                                           description: Text("Choose Show all to see mail you’ve already read.")).listRowSeparator(.hidden)
                } else if store.offline && store.query.isEmpty {
                    ContentUnavailableView("No downloaded messages", systemImage: "icloud.slash",
                                           description: Text("Reconnect to check this mailbox.")).listRowSeparator(.hidden)
                } else if store.more && store.query.isEmpty && !store.unread {
                    ContentUnavailableView("No recent messages", systemImage: "tray",
                                           description: Text("Load older messages to check the rest of this mailbox.")).listRowSeparator(.hidden)
                } else if !archivingInbox {
                    ContentUnavailableView(store.query.isEmpty ? "No messages" : "No matches",
                                           systemImage: store.query.isEmpty ? "tray" : "magnifyingglass",
                                           description: Text(emptyMessagesDescription)).listRowSeparator(.hidden)
                }
            }
            if store.more && store.query.isEmpty {
                Button { Task { await store.refresh(older: true) } } label: {
                    Text("Load older messages").frame(minHeight: 44)
                }
                .disabled(store.busy)
            }
        }.listStyle(.plain).refreshable {
            store.requestSenderSync()
            await store.refresh()
        }
    }

    private var emptyMessagesDescription: String {
        if store.query.trimmed.isEmpty { return "Pull down to refresh or try another folder." }
        switch store.searchOutcome {
        case .complete(.archive): return "No matches in downloaded mail or iCloud Archive."
        case .complete(.allFolders): return "No matches in downloaded mail or the searched iCloud folders."
        default: return "Try a different search term."
        }
    }

    @ViewBuilder private var serverSearchControls: some View {
        if let scope = store.searchingScope {
            ProgressView("Searching \(scope.title)…").font(.subheadline)
        } else {
            searchStatus
            if store.canSearchServer {
                if shouldOfferArchiveSearch {
                    Button {
                        Task { await store.searchServer(.archive) }
                    } label: {
                        Label("Search iCloud Archive", systemImage: "archivebox").frame(minHeight: 44)
                    }
                }
                if store.searchOutcome?.scope != .allFolders {
                    Button {
                        Task { await store.searchServer(.allFolders) }
                    } label: {
                        Label("Search all iCloud folders", systemImage: "magnifyingglass").frame(minHeight: 44)
                    }
                    .accessibilityHint("Includes attachment names and can take longer.")
                }
            }
        }
    }

    private var shouldOfferArchiveSearch: Bool {
        if case .complete(.allFolders) = store.searchOutcome { return false }
        return store.searchOutcome?.scope != .archive
    }

    @ViewBuilder private var searchStatus: some View {
        switch store.searchOutcome {
        case .complete(let scope):
            Text(scope == .archive ? "Searched downloaded mail and iCloud Archive."
                 : "Searched downloaded mail and iCloud folders.")
                .font(.footnote).foregroundStyle(.secondary)
        case .partial(let scope):
            searchRetry(scope, message: "iCloud returned only some results.")
        case .unavailable(let scope):
            searchRetry(scope, message: "Couldn’t search \(scope.title). Showing available results.")
        case nil:
            Text(store.demo ? "Searching sample mail." : "Searching downloaded mail.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func searchRetry(_ scope: MailSearchScope, message: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(message).foregroundStyle(.secondary)
            Button { Task { await store.searchServer(scope) } } label: {
                Text("Retry").frame(minWidth: 44, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Retry searching \(scope.title)")
        }.font(.subheadline)
    }

    @ViewBuilder private var reviewSummary: some View {
        let held = store.pendingReviewCount
        if held > 0 {
            Button { showReview = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.badge.questionmark").font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Sender review").font(.subheadline.weight(.semibold))
                        Text(held == 1 ? "1 message waiting" : "\(held) messages waiting")
                            .font(.footnote).foregroundStyle(Color.primary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.borderless)
            .accessibilityHint("Open held messages to allow or decline their sender domains.")
            .listRowSeparator(.hidden)
        }
        let hidden = store.hiddenReadCount
        if hidden > 0 {
            HStack {
                Text(hidden == 1 ? "Unread only hides 1 read message." : "Unread only hides \(hidden) read messages.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button { store.unread = false } label: {
                    Text("Show all").frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless)
            }.font(.footnote).listRowSeparator(.hidden)
        }
        if let warning = store.reviewSyncWarning {
            SenderSyncWarningRow(reason: warning).listRowSeparator(.hidden)
        }
    }
    private var selectionBar: some View {
        HStack {
            Button(selected.count == store.visible.count ? "Clear" : "Select all") {
                selected = selected.count == store.visible.count ? [] : Set(store.visible.map(\.id))
            }
            Spacer()
            Menu("\(selectedRows.count) selected") {
                Button("Archive", systemImage: "archivebox") {
                    let rows = selectedRows
                    finishSelection()
                    store.move(rows, to: .archive)
                }
                Group {
                    Button("Move to Trash", systemImage: "trash", role: .destructive) { bulk(.trash) }
                    Button("Mark read", systemImage: "envelope.open") { bulk(.read, read: true) }
                    Button("Mark unread", systemImage: "envelope") { bulk(.read, read: false) }
                    Button("Toggle pins", systemImage: "pin") { bulk(.pin) }
                }.disabled(store.busy)
                Menu("Move to Folder", systemImage: "folder") {
                    MoveTargets { box, name in
                        store.move(selectedRows, to: box, custom: name)
                        finishSelection()
                    }
                }.disabled(store.busy)
            }.disabled(selectedRows.isEmpty)
            Spacer()
            Button("Done") { finishSelection() }
        }.padding(.horizontal).padding(.vertical, 8).background(.bar)
    }
    private func finishSelection() {
        selecting = false
        selected.removeAll()
    }
    private func bulk(_ action: Swipe, read: Bool? = nil) {
        let rows = selectedRows
        finishSelection()
        Task { await store.apply(action, to: rows, markRead: read) }
    }
    @ViewBuilder func row(_ m:Message)->some View {
        if selecting {
            Button {
                if !selected.insert(m.id).inserted { selected.remove(m.id) }
            } label: {
                HStack {
                    Image(systemName: selected.contains(m.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(.tint)
                    MessageRow(m: m)
                }
            }.buttonStyle(.plain)
                .accessibilityAddTraits(selected.contains(m.id) ? .isSelected : [])
        } else {
            messageLink(m)
                .swipeActions(edge:rightSwipeEdge, allowsFullSwipe:isInboxMailbox && store.prefs.right == .archive && m.isInbox) {
                    swipe(store.prefs.right,m)
                }
                .swipeActions(edge:leftSwipeEdge,allowsFullSwipe:false) {
                    if store.zen(.desk) && m.isInbox && store.prefs.left != .off { atDesk(m).tint(.blue) }
                    swipe(store.prefs.left,m)
                }
                .accessibilityActions {
                    if m.isInbox { Button("Archive") { store.move([m], to: .archive) } }
                }
                .contextMenu {
                    if m.isInbox { Button("Archive", systemImage: "archivebox") { store.move([m], to: .archive) } }
                    if openMessage != nil {
                        Button(store.pinned(m) ? "Unpin" : "Pin", systemImage: "pin") {
                            Task { await store.apply(.pin, to: m) }
                        }
                    }
                    Button("Select message", systemImage: "checkmark.circle") {
                        selecting = true; selected = [m.id]
                    }
                    Menu("Move to Folder", systemImage: "folder") {
                        MoveTargets { box, name in store.move([m], to: box, custom: name) }
                    }
                    if store.zen(.desk) && m.isInbox { atDesk(m) }
                    if m.folder != .trash {
                        Button("Move to Trash", systemImage: "trash", role: .destructive) {
                            Task { await store.apply(.trash, to: m) }
                        }.disabled(store.busy)
                    }
                }
        }
    }

    @ViewBuilder private func messageLink(_ message: Message) -> some View {
        if let openMessage {
            Button { openMessage(message.id) } label: { MessageRow(m: message) }
                .buttonStyle(.plain)
                .listRowBackground(selectedID == message.id ? Color.accentColor.opacity(0.14) : Color.clear)
                .accessibilityAddTraits(selectedID == message.id ? .isSelected : [])
        } else {
            NavigationLink(value: message.id) { MessageRow(m: message) }
        }
    }

    private func atDesk(_ message: Message) -> some View {
        Button(message.desk == true ? "Clear hand-off" : "At desk", systemImage: "desktopcomputer") {
            Task { await store.handOff(message) }
        }.disabled(store.busy || store.offline)
    }

    @ViewBuilder func swipe(_ action:Swipe,_ m:Message)->some View {
        if action == .archive && m.isInbox {
            Button("Archive", systemImage: "archivebox") { store.move([m], to: .archive) }
                .tint(.teal)
        } else if action != .off && action != .archive && !(action == .trash && m.folder == .trash) && !(action == .later && !m.isInbox) {
            let label=action == .pin ? (store.pinned(m) ? "Unpin":"Pin") : action == .read ? (m.read ? "Unread":"Read") : action == .later ? (store.snoozed(m) ? "Unsnooze":"1 hour") : action == .trash ? "Trash" : action.rawValue
            Button(label, systemImage: action.icon) { Task { await store.apply(action,to:m) } }
                .tint(action == .trash ? .red : action == .later ? .orange : .accentColor).disabled(store.busy)
        }
    }
}

struct SettingsView:View {
    @EnvironmentObject var store:InboxStore
    @Environment(\.dismiss) var dismiss
    @State private var confirm=false
    @State private var alias = ""
    @State private var updateSignIn = false
    @State private var replacementPassword = ""
    var body:some View {
        NavigationStack {
            Form {
                ZenSettings()
                Section("iCloud Mail"){
                    Label(store.user,systemImage:"icloud")
                    if !store.demo {
                        Button("Update iCloud sign-in") { updateSignIn = true }.disabled(store.busy)
                    }
                    Text(store.demo ? "Preview mail is fictional. Leaving preview clears its drafts.":"Refresh with a pull in any mailbox. Buddha Mail checks the open mailbox and sender decisions every minute while active.").font(.footnote).foregroundStyle(.secondary)
                }
                Section{
                    if store.prefs.showSwipeMigrationNotice {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Swipe right now archives mail from the Inbox. To put Trash back on the right, choose it below. Trash requires a tap.")
                                .font(.footnote).foregroundStyle(.secondary)
                            Button("Got it") { store.prefs.showSwipeMigrationNotice = false; store.save() }
                        }
                    }
                    Picker("Swipe left",selection:$store.prefs.left){ForEach(Swipe.allCases){Text($0 == .trash ? "Trash" : $0.rawValue).tag($0)}}
                    Picker("Swipe right",selection:$store.prefs.right){ForEach(Swipe.allCases){Text($0 == .trash ? "Trash" : $0.rawValue).tag($0)}}
                    Button("Restore defaults") {
                        store.prefs.left = .trash
                        store.prefs.right = .archive
                        store.prefs.showSwipeMigrationNotice = false
                        store.save()
                    }
                } header: { Text("Swipe actions") } footer: {
                    Text("A full right swipe archives from the Inbox when Archive is selected. Other swipe actions require a tap. Snoozes sync through iCloud Mail. New pins use iCloud flags. Drafts stay on this iPhone.")
                }
                Section("Appearance") {
                    Picker("Theme", selection: $store.prefs.appearance) {
                        Text("System").tag(Appearance.system)
                        Text("Light").tag(Appearance.light)
                        Text("Dark").tag(Appearance.dark)
                    }
                    Toggle("Mark archived mail as read", isOn: $store.prefs.archiveMarksRead)
                }
                if !store.demo {
                    Section {
                        Picker("Default From", selection: Binding(
                            get: { store.defaultSender },
                            set: { store.prefs.defaultFrom = $0; store.save() }
                        )) {
                            ForEach(store.senderAddresses, id: \.self) { Text(verbatim: $0).tag($0) }
                        }
                        ForEach(store.prefs.aliases, id: \.self) { address in
                            HStack {
                                Text(verbatim: address)
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    store.prefs.aliases.removeAll { $0 == address }
                                    if store.prefs.defaultFrom == address { store.prefs.defaultFrom = nil }
                                    store.save()
                                }
                            }
                        }
                        TextField("Email alias", text: $alias).addressInput()
                        Button("Add alias") {
                            if store.addAlias(alias) { alias = "" }
                        }.disabled(alias.trimmed.isEmpty)
                    } header: { Text("Sending addresses") } footer: {
                        Text("Use addresses already authorised to send in iCloud Mail.")
                    }
                }
                Section {
                    Button(store.demo ? "Exit preview":"Disconnect iCloud",role:.destructive){confirm=true}
                }
            }.formStyle(.grouped)
            .navigationTitle("Settings").compactTitle()
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}}}
            .sheet(isPresented: $updateSignIn, onDismiss: { replacementPassword = "" }) {
                NavigationStack {
                    Form {
                        Text(verbatim: store.user)
                        SecureField("New app-specific password", text: $replacementPassword).textContentType(.password)
                        Button("Verify and save") {
                            let details = Login(user: store.user, password: replacementPassword.trimmed)
                            Task {
                                if await store.connect(details) { updateSignIn = false }
                            }
                        }.disabled(store.busy || replacementPassword.trimmed.isEmpty)
                        if store.busy { ProgressView("Checking iCloud Mail…") }
                    }
                    .navigationTitle("Update iCloud sign-in")
                    .toolbar { ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { updateSignIn = false }.disabled(store.busy)
                    } }
                    .alert("Couldn’t update sign-in", isPresented: Binding(
                        get: { store.notice != nil }, set: { if !$0 { store.notice = nil } }
                    )) { Button("OK") { store.notice = nil } } message: { Text(store.notice ?? "") }
                }.interactiveDismissDisabled(store.busy)
            }
            .confirmationDialog("Remove the saved sign-in from this device?",isPresented:$confirm,titleVisibility:.visible){
                Button("Disconnect",role:.destructive){dismiss();store.disconnect()}
            }
        }.onDisappear{store.save();Task { await store.uploadZen() }}
    }
}
