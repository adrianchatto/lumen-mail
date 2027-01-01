import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct SavedAttachment:FileDocument {
    static var readableContentTypes:[UTType]{[.data]}
    let data:Data
    init(_ data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{data=configuration.file.regularFileContents ?? Data()}
    func fileWrapper(configuration:WriteConfiguration)throws -> FileWrapper{FileWrapper(regularFileWithContents:data)}
}
private struct SenderDomainActions: View {
    @EnvironmentObject var store: InboxStore
    let domain: String
    let status: DomainDecision
    @State private var confirmAllow = false

    private var explicitlyAllowed: Bool { store.prefs.domainReview.decisions[domain] == "allowed" }

    var body: some View {
        Group {
          if status == .pending {
            VStack(alignment: .leading, spacing: 10) {
                Label("Review this sender", systemImage: "person.crop.circle.badge.questionmark")
                    .font(.subheadline.weight(.semibold))
                Text("This choice applies to all mail from \(domain).").font(.footnote).foregroundStyle(.secondary)
                HStack {
                    Button("Allow domain…") { confirmAllow = true }.buttonStyle(.borderedProminent)
                    Button("Decline", role: .destructive) { store.decide(domain, .declined) }.buttonStyle(.bordered)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(14).background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
          } else {
            Menu {
                if !explicitlyAllowed { Button("Allow domain…") { confirmAllow = true } }
                if status != .declined { Button("Decline", role: .destructive) { store.decide(domain, .declined) } }
                Button("Review again") { store.decide(domain, .pending) }
            } label: {
                HStack {
                    Image(systemName: status == .allowed ? "checkmark.circle" : "minus.circle")
                    Text(verbatim: domain)
                    Text(status == .declined ? "Declined" : explicitlyAllowed ? "Allowed" : "Known").foregroundStyle(.secondary)
                    Image(systemName: "chevron.down").font(.caption2)
                }.font(.footnote.weight(.medium)).frame(minHeight: 44)
            }.accessibilityHint("Change how this sender domain is handled.")
          }
        }
        .senderDomainApproval(domain: Binding(get: { confirmAllow ? domain : nil }, set: { confirmAllow = $0 != nil }))
    }
}

struct ReaderView:View {
    let id:String
    var inlineReplyEnabled: Bool? = nil
    @EnvironmentObject var store:InboxStore
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var details=false
    @State private var link:URL?
    @State private var loading=false
    @State private var showReminder = false
    private var message:Message?{store.message(id)}
    private var usesInlineReply: Bool {
        inlineReplyEnabled ?? (UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular)
    }
    private var inlineExpanded: Bool { usesInlineReply && store.openInlineReplies.contains(id) }

    var body:some View {
        Group{
            if let m=message {
              ScrollViewReader { scroll in
                ScrollView{
                    VStack(alignment:.leading,spacing:18){
                        if m.isInbox {classification(m)}
                        if m.isInbox && store.prefs.zen.options.enabled { ZenReaderTools(message:m) }
                        Text(verbatim:m.subject).font(.title2.bold()).textSelection(.enabled)
                        if store.isArchiveSearchResult(m) {
                            Label("iCloud Archive", systemImage: "archivebox")
                                .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                        }
                        HStack(spacing:12){
                            Avatar(name:m.sender)
                            VStack(alignment:.leading,spacing:4){
                                Text(verbatim:m.sender.isEmpty ? m.address:m.sender).fontWeight(.semibold).lineLimit(2)
                                if m.date != .distantPast{Text(m.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)}
                            }
                            Spacer()
                            Button{details.toggle()}label:{Image(systemName:details ? "chevron.up.circle":"info.circle")}.accessibilityLabel("Sender details")
                        }
                        if details{
                            VStack(alignment:.leading,spacing:6){
                                Text(verbatim:"From  "+m.address)
                                Text(verbatim:"To  "+m.to)
                                if !m.cc.isEmpty{Text(verbatim:"Cc  "+m.cc)}
                                if !m.replyTo.isEmpty{Text(verbatim:"Reply to  "+m.replyTo)}
                            }.font(.footnote).textSelection(.enabled).foregroundStyle(.secondary)
                        }
                        if let domain = store.reviewDomain(of: m) {
                            SenderDomainActions(domain: domain, status: store.reviewStatus(m))
                        }
                        Divider()
                        if m.partial {
                            if !store.canLoadMessage(m) { Text("Downloaded excerpt").font(.footnote).foregroundStyle(.secondary) }
                            else if loading{ProgressView("Loading full message…")}
                            else{Button("Load full message"){Task{await expand(m)}}}
                        }
                        if !m.partial, let html = m.htmlBody {
                            HTMLMessageBody(
                                messageID: m.id,
                                html: html,
                                inlineImages: m.inlineImages,
                                plain: m.body,
                                remoteImagePolicy: store.remoteImagePolicy(for: m)
                            ) { url in
                                link = url
                            }
                            .id(m.id)
                        } else {
                            Text(verbatim:m.body.isEmpty && !m.partial ? "No message text.":m.body)
                                .lineSpacing(5).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                        }
                        if !m.partial && !m.files.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(m.files.count == 1 ? "Attachment" : "Attachments").font(.headline)
                                ForEach(m.files) { file in
                                    AttachmentRow(file: file).padding(12)
                                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
                                }
                            }
                        }
                        if !m.links.isEmpty{
                            DisclosureGroup("Links in message (\(m.links.count))"){
                                ForEach(m.links,id:\.self){url in
                                    Button{link=url}label:{
                                        Label(url.host ?? "Link",systemImage:"link").lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,5)
                                    }
                                }
                            }.font(.subheadline)
                        }
                        if !m.partial && inlineExpanded, let draft = store.responseDraft(for: m) {
                            InlineReplyFields(message: m, draft: draft)
                                .id("inline-reply")
                        }
                    }.padding(20)
                }
                .onChange(of: inlineExpanded, initial: true) { _, expanded in
                    if expanded { scroll.scrollTo("inline-reply", anchor: .bottom) }
                }
              }
                .safeAreaInset(edge: .bottom) {
                    if !m.partial { ReplyControls(message: m, inline: usesInlineReply, expanded: inlineExpanded) }
                }
                .toolbar {
                    ToolbarItemGroup(placement:.primaryAction){
                        Button{apply(.pin,m)}label:{Label(store.pinned(m) ? "Unpin":"Pin",systemImage:store.pinned(m) ? "pin.fill":"pin")}
                        if m.isInbox {
                            Button("Archive", systemImage: "archivebox") { store.move([m], to: .archive) }
                        }else{
                            Button{Task{await store.apply(.archive,to:m,restore:true)}}label:{Label("Return to inbox",systemImage:"tray.and.arrow.down")}
                        }
                        Menu{
                            Menu("Move to Folder", systemImage: "folder") {
                                MoveTargets { box, name in store.move([m], to: box, custom: name) }
                            }
                            if !store.demo {
                                Button("Create Reminder", systemImage: "checklist") { showReminder = true }
                                MessageNotesShare(message: m)
                            }
                            Button{apply(.read,m)}label:{Label(m.read ? "Mark unread":"Mark read",systemImage:m.read ? "envelope":"envelope.open")}
                            if m.isInbox {
                                if store.snoozed(m){Button("Unsnooze"){apply(.later,m)}}
                                else{
                                    Button("Snooze for 1 hour"){apply(.later,m)}
                                    Button("Snooze for 1 day"){Task{await store.apply(.later,to:m,hours:24)}}
                                }
                            }
                            if m.folder != .trash {
                                Button(role:.destructive){apply(.trash,m)}label:{Label("Move to Trash",systemImage:"trash")}
                            }
                        }label:{Label("More",systemImage:"ellipsis.circle")}
                    }
                }
                .sheet(isPresented: $showReminder) {
                    NavigationStack {
                        RemindersView(message: m).toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { showReminder = false }
                            }
                        }
                    }
                }
                .task(id:id){store.opened(m);if m.partial{await expand(m)}}
            } else {
                ContentUnavailableView("Message unavailable", systemImage: "envelope",
                                       description: Text("The message may have moved."))
            }
        }
        .compactTitle()
        .onChange(of: message != nil) { _, available in
            if !available { dismiss() }
        }
        .confirmationDialog("Open \(link?.host ?? "link") in your browser?",isPresented:Binding(get:{link != nil},set:{if !$0{link=nil}}),titleVisibility:.visible,presenting:link){url in
            Button("Open link"){openURL(url)}
        }message:{url in Text(verbatim:String(url.absoluteString.prefix(220)))}
    }
    func expand(_ m:Message)async{
        loading=true;await store.full(m);loading=false
    }
    func apply(_ op:Swipe,_ m:Message){Task{await store.apply(op,to:m)}}
    func classification(_ m:Message)->some View {
        let group=store.group(m)
        return Menu {
            ForEach(Grouping.allCases.filter{$0 != .pinned}){g in
                Button(g.rawValue){store.prefs.categories[m.address.lowercased()]=g;store.save()}
            }
            Button("Automatic"){store.prefs.categories[m.address.lowercased()]=nil;store.save()}
        }label:{Label(group.rawValue,systemImage:group.icon).font(.subheadline.bold()).foregroundStyle(group.color).padding(.horizontal,11).padding(.vertical,6).background(group.color.opacity(0.12),in:Capsule())}
    }
}

private struct InlineReplyFields: View {
    @EnvironmentObject private var store: InboxStore
    @Environment(\.scenePhase) private var phase
    let message: Message
    let draft: Draft

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reply").font(.headline).accessibilityAddTraits(.isHeader)
            TextField("To", text: field(\.to)).addressInput()
                .textFieldStyle(.roundedBorder).accessibilityLabel("To")
            TextField("Subject", text: field(\.subject))
                .textFieldStyle(.roundedBorder).accessibilityLabel("Subject")
            TextEditor(text: field(\.body))
                .frame(minHeight: 120, maxHeight: 190)
                .scrollContentBackground(.hidden).padding(6)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("Reply message")
            if needsFullComposer(draft, sender: store.replySender(to: message)) {
                Text("Review recipients, attachments, and other options in the composer before sending.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text(store.demo ? "Preview draft" : store.isDraftSaved(draft.id) ? "Draft saved" : "Draft needs saving")
                .font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("inline-draft-status")
        }
        .disabled(store.busy)
        .onChange(of: phase) { _, value in
            if value != .active, !store.busy, !store.isDraftSaved(draft.id),
               let current = store.responseDraft(for: message) { store.keep(current) }
        }
    }

    private func field(_ key: WritableKeyPath<Draft, String>) -> Binding<String> {
        Binding(
            get: { (store.responseDraft(for: message) ?? draft)[keyPath: key] },
            set: { value in
                guard var latest = store.responseDraft(for: message) else { return }
                latest[keyPath: key] = value
                store.keep(latest)
            }
        )
    }
}

private func needsFullComposer(_ draft: Draft, sender: String) -> Bool {
    !draft.cc.isEmpty || !draft.bcc.isEmpty || !draft.files.isEmpty || draft.trackReply == true
        || !draft.includeOriginal || (draft.from != nil && draft.from != sender)
}

private struct ReplyControls: View {
    @EnvironmentObject private var store: InboxStore
    let message: Message
    let inline: Bool
    let expanded: Bool

    @State private var sending = false
    @State private var error: String?
    @State private var attachmentReminder = false
    @State private var discard = false

    private var saved: Draft? { store.responseDraft(for: message) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { actions }
            VStack(alignment: .leading, spacing: 4) { actions }
        }
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(.bar)
        .disabled(sending || store.busy)
        .confirmationDialog("Discard this reply?", isPresented: $discard, titleVisibility: .visible) {
            if let saved { Button("Discard draft", role: .destructive) { store.discard(saved) } }
        } message: { Text("This removes your draft from this device.") }
        .alert("Forgot an attachment?", isPresented: $attachmentReminder) {
            Button("Open in Composer") { openComposer() }
            Button("Send anyway") { send(ignoreReminder: true) }
            Button("Cancel", role: .cancel) { }
        } message: { Text("You mentioned an attachment, but no files are attached.") }
        .alert("Couldn’t send reply", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    @ViewBuilder private var actions: some View {
        if expanded, let saved {
            if needsFullComposer(saved, sender: store.replySender(to: message)) {
                Button("Review in Composer") { store.showComposer(for: saved) }
                    .buttonStyle(.borderedProminent)
            } else {
                Button { send() } label: {
                    if sending { ProgressView() } else { Label("Send", systemImage: "arrow.up.circle.fill") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.demo || saved.body.trimmed.isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
            }
            Button("Close") { store.closeInlineReply(saved, messageID: message.id) }.frame(minHeight: 44)
        } else {
            Button { store.startResponse(.reply, to: message, inline: inline) } label: {
                Label(saved == nil ? "Reply" : "Resume reply", systemImage: "arrowshape.turn.up.left")
                    .frame(minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("r", modifiers: .command)
        }
        if inline {
            Button { openComposer() } label: {
                Image(systemName: "paperclip").frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("Open Composer and attachments")
        }
        Menu {
            Button("Reply All", systemImage: "arrowshape.turn.up.left.2") { store.startResponse(.all, to: message) }
            Button("Forward", systemImage: "arrowshape.turn.up.right") { store.startResponse(.forward, to: message) }
            if expanded {
                Button("Open in Composer", systemImage: "arrow.up.left.and.arrow.down.right") { openComposer() }
                Button(role: .destructive) { discard = true } label: { Label("Discard draft…", systemImage: "trash") }
            }
        } label: {
            Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
        }.accessibilityLabel("Reply options")
    }

    private func openComposer() {
        if let saved { store.showComposer(for: saved) }
        else { store.startResponse(.reply, to: message) }
    }

    private func send(ignoreReminder: Bool = false) {
        guard let draft = saved, !sending, !store.busy, !store.demo,
              !draft.body.trimmed.isEmpty, !needsFullComposer(draft, sender: store.replySender(to: message)) else { return }
        if !ignoreReminder && draft.needsAttachmentReminder {
            do { _ = try Outgoing(draft, from: draft.from ?? store.defaultSender); attachmentReminder = true }
            catch { self.error = error.localizedDescription }
            return
        }
        sending = true
        Task {
            defer { sending = false }
            do {
                let copied = try await store.send(draft)
                if !copied { store.notice = "The message was accepted, but the copy in Sent could not be confirmed." }
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct ComposeView: View {
    @EnvironmentObject var store: InboxStore
    @Environment(\.scenePhase) private var phase
    @State var draft: Draft
    @State private var copies = false
    @State private var sending = false
    @State private var picker = false
    @State private var missingAttachment = false
    @State private var choosePin = false
    @State private var importing = false
    @State private var deleting = false
    @State private var error: String?
    @State private var quoted = false
    @FocusState private var focus: Field?
    enum Field { case to, subject, body }

    private var title: String {
        switch draft.responseMode {
        case .forward: return "Forward"
        case .all: return "Reply All"
        case .reply: return "Reply"
        case nil:
            if !draft.original.isEmpty { return draft.inReplyTo.isEmpty ? "Forward" : "Reply" }
            return "New message"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    draftStatus
                    sender
                    recipient("To", field(\.to)).focused($focus, equals: .to).onSubmit { focus = .subject }
                    DisclosureGroup("Cc / Bcc", isExpanded: $copies) {
                        recipient("Cc", field(\.cc))
                        recipient("Bcc", field(\.bcc))
                    }
                    if store.zen(.wait) || draft.trackReply == true {
                        Toggle("Follow up in \(store.prefs.zen.options.days) days if no reply", isOn: Binding(
                            get: { draft.trackReply == true },
                            set: { draft.trackReply = $0; persist() }
                        ))
                        Text("Shows in My day on this device.").font(.footnote).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Subject").font(.subheadline)
                        TextField("Subject", text: field(\.subject)).textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Subject").focused($focus, equals: .subject)
                            .onSubmit { focus = .body }
                    }
                    attachmentControls
                    Text("Message").font(.subheadline)
                    TextEditor(text: field(\.body)).focused($focus, equals: .body)
                        .scrollContentBackground(.hidden).frame(minHeight: 160).padding(6)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel("Message body")
                    if !draft.original.isEmpty {
                        DisclosureGroup("Original message", isExpanded: $quoted) {
                            Toggle("Include in outgoing message", isOn: field(\.includeOriginal))
                            Text(verbatim: draft.original).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    Button(role: .destructive) { deleting = true } label: { Label("Discard draft…", systemImage: "trash") }
                        .padding(.vertical, 8)
                }.padding(18).disabled(sending || importing)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .compactTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { store.closeComposer(draft) }.disabled(sending || importing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { requestSend() } label: {
                        if sending { ProgressView() } else { Text("Send").bold() }
                    }
                    .disabled(sending || importing || missingAttachment || store.demo || store.busy)
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .interactiveDismissDisabled()
        .onAppear { copies = !draft.cc.isEmpty || !draft.bcc.isEmpty }
        .onChange(of: phase) { _, value in
            if value != .active, !sending, !draft.empty, !store.isDraftSaved(draft.id) { persist() }
        }
        .sheet(isPresented: $choosePin) {
            MailFilesView { file in
                guard draft.files.reduce(0, { $0 + $1.bytes.count }) + file.bytes.count <= Enclosure.sendLimit else {
                    throw MailProblem("Attachments must total 14 MB or less.")
                }
                draft.files.append(Enclosure(name: file.safeName, bytes: file.bytes))
                persist()
            }
        }
        .fileImporter(isPresented: $picker, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            importing = true
            let used = draft.files.reduce(0, { $0 + $1.bytes.count })
            Task {
                defer { importing = false }
                do {
                    let urls = try result.get()
                    let files = try await Task.detached(priority: .userInitiated) {
                        try Enclosure.importForDraft(urls, used: used)
                    }.value
                    draft.files.append(contentsOf: files)
                    persist()
                } catch { self.error = error.localizedDescription }
            }
        }
        .alert("Forgot an attachment?", isPresented: $missingAttachment) {
            Button("Attach a file") { picker = true }
            Button("Send anyway") { requestSend(ignoreReminder: true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You mentioned an attachment, but no files are attached.") }
        .alert("Check your message", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .confirmationDialog("Discard this draft?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Discard draft", role: .destructive) { store.discard(draft) }
        } message: { Text("This removes your draft from this device.") }
    }

    private var draftStatus: some View {
        let saved = store.isDraftSaved(draft.id)
        return Text(store.demo ? (saved ? "Preview draft saved" : "Preview only") : saved ? "Draft saved on this device" : draft.empty ? "Draft saves as you type" : "Draft needs saving")
            .font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("composer-draft-status")
    }

    private var sender: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("From").font(.subheadline)
            if store.senderAddresses.count > 1 || draft.from.map({ !store.senderAddresses.contains($0) }) == true {
                Picker("From", selection: Binding(
                    get: { draft.from ?? store.defaultSender },
                    set: { draft.from = $0; persist() }
                )) {
                    ForEach(store.senderAddresses + (draft.from.map { store.senderAddresses.contains($0) ? [] : [$0] } ?? []), id: \.self) {
                        Text(verbatim: $0).tag($0)
                    }
                }.labelsHidden().accessibilityLabel("From")
            } else {
                Text(verbatim: draft.from ?? store.defaultSender)
            }
        }
    }

    private var attachmentControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Menu {
                Button("iCloud Drive & Files", systemImage: "icloud") { picker = true }
                Button("Pinned files", systemImage: "pin") { choosePin = true }
            } label: { Label("Attach", systemImage: "paperclip").frame(minHeight: 44) }
            if importing { ProgressView("Importing attachments…") }
            ForEach(draft.files) { file in
                HStack {
                    Text(verbatim: file.name)
                    Spacer(minLength: 6)
                    Button(role: .destructive) {
                        draft.files.removeAll { $0.id == file.id }
                        persist()
                    } label: {
                        Image(systemName: "xmark.circle").frame(minWidth: 44, minHeight: 44)
                    }.accessibilityLabel("Remove attachment \(file.name)")
                }
            }
        }
    }

    private func recipient(_ title: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline)
            TextField("Email address", text: value)
                .addressInput().textFieldStyle(.roundedBorder).accessibilityLabel(title)
        }
    }

    private func field<Value>(_ key: WritableKeyPath<Draft, Value>) -> Binding<Value> {
        Binding(get: { draft[keyPath: key] }, set: {
            draft[keyPath: key] = $0
            persist()
        })
    }

    private func persist() { store.keep(draft) }

    private func requestSend(ignoreReminder: Bool = false) {
        guard !sending, !importing, !store.busy, !store.demo else { return }
        if !ignoreReminder && draft.needsAttachmentReminder {
            do {
                _ = try Outgoing(draft, from: draft.from ?? store.defaultSender)
                missingAttachment = true
            } catch { self.error = error.localizedDescription }
            return
        }
        sending = true
        let outgoing = draft
        Task {
            defer { sending = false }
            do {
                let copied = try await store.send(outgoing)
                if !copied { store.notice = "The message was accepted, but the copy in Sent could not be confirmed." }
            } catch { self.error = error.localizedDescription }
        }
    }
}
