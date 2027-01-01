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

    var body: some View {
        if status == .pending {
            VStack(alignment: .leading, spacing: 10) {
                Label("Review this sender", systemImage: "person.crop.circle.badge.questionmark")
                    .font(.subheadline.weight(.semibold))
                Text("This choice applies to all mail from \(domain).").font(.footnote).foregroundStyle(.secondary)
                HStack {
                    Button("Allow") { store.decide(domain, .allowed) }.buttonStyle(.borderedProminent)
                    Button("Decline", role: .destructive) { store.decide(domain, .declined) }.buttonStyle(.bordered)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(14).background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        } else {
            Menu {
                Button("Allow") { store.decide(domain, .allowed) }
                Button("Decline", role: .destructive) { store.decide(domain, .declined) }
                Button("Review again") { store.decide(domain, .pending) }
            } label: {
                HStack {
                    Image(systemName: status == .allowed ? "checkmark.circle" : "minus.circle")
                    Text(verbatim: domain)
                    Text(status == .allowed ? "Allowed" : "Declined").foregroundStyle(.secondary)
                    Image(systemName: "chevron.down").font(.caption2)
                }.font(.footnote.weight(.medium)).frame(minHeight: 32)
            }.accessibilityHint("Change how this sender domain is handled.")
        }
    }
}

struct ReaderView:View {
    let id:String
    @EnvironmentObject var store:InboxStore
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var details=false
    @State private var link:URL?
    @State private var loading=false
    @State private var showReminder = false
    private var message:Message?{store.message(id)}
    var body:some View {
        Group{
            if let m=message {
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
                                html: html,
                                inlineImages: m.inlineImages,
                                plain: m.body,
                                canLoadRemoteImages: !store.offline,
                                senderDomainApproved: store.remoteImagesApproved(for: m),
                                senderDomainDeclined: store.remoteImagesDeclined(for: m)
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
                    }.padding(20)
                }
                .safeAreaInset(edge:.bottom) {
                    if UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular {
                        IPadInlineReply(message: m)
                    } else {
                        HStack {
                            Button{respond(.reply,m)}label:{Label("Reply",systemImage:"arrowshape.turn.up.left.fill")}.buttonStyle(.borderedProminent)
                            Spacer()
                            Button("Reply all"){respond(.all,m)}
                            Spacer()
                            Button("Forward"){respond(.forward,m)}
                        }.font(.subheadline.weight(.semibold)).disabled(m.partial || store.busy)
                            .padding(.horizontal,20).padding(.vertical,12).background(.bar)
                    }
                }
                .toolbar {
                    ToolbarItemGroup(placement:.primaryAction){
                        Button{apply(.pin,m)}label:{Label(store.pinned(m) ? "Unpin":"Pin",systemImage:store.pinned(m) ? "pin.fill":"pin")}
                        if m.folder == .inbox {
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
    func respond(_ mode: ReplyMode, _ message: Message) {
        let recipients = Set(MIME.addresses(message.to + "," + message.cc).map { $0.lowercased() })
        let delivery = message.deliveryAddress.flatMap { address in
            store.senderAddresses.first { $0.caseInsensitiveCompare(address) == .orderedSame }
        }
        let receiving = delivery ?? store.senderAddresses.first { recipients.contains($0.lowercased()) }
        var draft = message.respond(mode, as: receiving ?? store.user)
        draft.from = mode == .forward || message.folder == .sent ? store.defaultSender : receiving ?? store.defaultSender
        if mode == .all {
            let own = Set(store.senderAddresses.map { $0.lowercased() })
            draft.cc = MIME.addresses(draft.cc).filter { !own.contains($0.lowercased()) }.joined(separator: ", ")
        }
        store.composer = draft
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

private struct IPadInlineReply: View {
    @EnvironmentObject private var store: InboxStore
    let message: Message
    @State private var expanded = false
    @State private var sending = false
    @State private var draft: Draft
    @State private var error: String?
    @State private var attachmentReminder = false

    init(message: Message) {
        self.message = message
        _draft = State(initialValue: Self.replyDraft(message, store: nil))
    }

    var body: some View {
        VStack(spacing: 8) {
            if expanded {
                TextField("To", text: $draft.to).addressInput().font(.footnote)
                    .textFieldStyle(.roundedBorder)
                TextField("Subject", text: $draft.subject).font(.footnote)
                    .textFieldStyle(.roundedBorder)
                TextEditor(text: $draft.body)
                    .frame(minHeight: 92, maxHeight: 180)
                    .padding(6)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Reply message")
            }
            HStack(spacing: 12) {
                Image(systemName: "arrowshape.turn.up.left").foregroundStyle(.secondary)
                if expanded {
                    Text("Reply to \(message.sender.isEmpty ? message.address : message.sender)")
                        .lineLimit(1).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("Cancel") { expanded = false }
                        .buttonStyle(.plain)
                } else {
                    TextField("Reply to \(message.sender.isEmpty ? message.address : message.sender)…", text: $draft.body, axis: .vertical)
                        .lineLimit(1...3)
                        .onTapGesture { expanded = true }
                        .accessibilityHint("Opens the inline reply editor")
                    Button("Reply") { expanded = true }
                        .buttonStyle(.plain)
                        .keyboardShortcut("r", modifiers: .command)
                    Button { expanded = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .buttonStyle(.plain).accessibilityLabel("Expand reply")
                }
                if expanded {
                    Button { send() } label: {
                        if sending { ProgressView() } else { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    }
                    .disabled(sending || store.busy || store.demo || draft.body.trimmed.isEmpty)
                    .accessibilityLabel("Send reply")
                    .keyboardShortcut(.return, modifiers: .command)
                } else {
                    Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .disabled(sending || store.busy || store.demo || draft.body.trimmed.isEmpty)
                        .accessibilityLabel("Send reply")
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(.regularMaterial, in: Capsule())
        }
        .padding(.horizontal, 20).padding(.vertical, 10).background(.bar)
        .onAppear { draft = Self.replyDraft(message, store: store) }
        .onChange(of: draft.body) { _, _ in if !sending { store.keep(draft) } }
        .alert("Forgot an attachment?", isPresented: $attachmentReminder) {
            Button("Send anyway") { send(ignoreReminder: true) }
            Button("Cancel", role: .cancel) { }
        } message: { Text("You mentioned an attachment, but no files are attached.") }
        .alert("Couldn’t send reply", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func send(ignoreReminder: Bool = false) {
        guard !sending, !store.busy, !store.demo else { return }
        if !ignoreReminder && draft.needsAttachmentReminder {
            do { _ = try Outgoing(draft, from: draft.from ?? store.defaultSender); attachmentReminder = true }
            catch { self.error = error.localizedDescription }
            return
        }
        do { _ = try Outgoing(draft, from: draft.from ?? store.defaultSender) }
        catch { self.error = error.localizedDescription; return }
        sending = true
        Task {
            do {
                let copied = try await store.send(draft)
                if !copied { store.notice = "The message was accepted, but the copy in Sent could not be confirmed." }
                expanded = false
                draft = Self.replyDraft(message, store: store)
            } catch { self.error = error.localizedDescription }
            sending = false
        }
    }

    private static func replyDraft(_ message: Message, store: InboxStore?) -> Draft {
        guard let store else { return message.respond(.reply, as: message.deliveryAddress ?? message.address) }
        let recipients = Set(MIME.addresses(message.to + "," + message.cc).map { $0.lowercased() })
        let delivery = message.deliveryAddress.flatMap { address in
            store.senderAddresses.first { $0.caseInsensitiveCompare(address) == .orderedSame }
        }
        let receiving = delivery ?? store.senderAddresses.first { recipients.contains($0.lowercased()) }
        var draft = message.respond(.reply, as: receiving ?? store.user)
        draft.from = message.folder == .sent ? store.defaultSender : receiving ?? store.defaultSender
        return draft
    }
}

struct ComposeView:View {
    @EnvironmentObject var store:InboxStore
    @Environment(\.scenePhase) private var phase
    @State var draft:Draft
    @State private var copies=false
    @State private var sending=false
    @State private var picker=false
    @State private var missingAttachment = false
    @State private var choosePin = false
    @State private var importing = false
    @State private var deleting=false
    @State private var error:String?
    @State private var quoted=false
    @State private var saved=false
    @FocusState private var focus:Field?
    enum Field {case to,body}
    var body:some View {
        NavigationStack {
            VStack(spacing:0){
                HStack{
                    Text("From").foregroundStyle(.secondary)
                    if store.senderAddresses.count > 1 || draft.from.map({ !store.senderAddresses.contains($0) }) == true {
                        Picker("From", selection: Binding(
                            get: { draft.from ?? store.defaultSender },
                            set: { draft.from = $0 }
                        )) {
                            ForEach(store.senderAddresses + (draft.from.map { store.senderAddresses.contains($0) ? [] : [$0] } ?? []), id: \.self) {
                                Text(verbatim: $0).tag($0)
                            }
                        }.labelsHidden()
                    } else {
                        Text(draft.from ?? store.defaultSender).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Cc / Bcc"){copies.toggle()}
                }.font(.subheadline).padding(.vertical,12)
                Divider()
                recipient("To",$draft.to).focused($focus,equals:.to)
                if copies {
                    recipient("Cc",$draft.cc)
                    recipient("Bcc",$draft.bcc)
                }
                if store.zen(.wait) {
                    Toggle("Follow up in \(store.prefs.zen.options.days) days if no reply",isOn:Binding(get:{ draft.trackReply ?? true },set:{ draft.trackReply=$0 }))
                        .font(.footnote).padding(.vertical,4)
                }
                TextField("Subject",text:$draft.subject).font(.headline).padding(.vertical,12)
                Divider()
                if !draft.files.isEmpty {
                    ScrollView(.horizontal,showsIndicators:false){
                        HStack{
                            ForEach(draft.files){file in
                                Button{draft.files.removeAll{$0.id==file.id}}label:{
                                    HStack{Text(verbatim:file.name).lineLimit(1);Image(systemName:"xmark.circle.fill")}
                                }.buttonStyle(.bordered).font(.caption)
                            }
                        }.padding(.vertical,6)
                    }
                }
                ZStack(alignment:.topLeading){
                    TextEditor(text:$draft.body).focused($focus,equals:.body).scrollContentBackground(.hidden)
                        .padding(.horizontal,-4).padding(.vertical,6)
                    if draft.body.isEmpty{Text("Write a message…").foregroundStyle(.tertiary).padding(.top,14).allowsHitTesting(false)}
                }.frame(minHeight:80)
                if !draft.original.isEmpty {
                    Divider()
                    DisclosureGroup("Original message",isExpanded:$quoted){
                        Toggle("Include in outgoing message",isOn:$draft.includeOriginal)
                        ScrollView{
                            Text(verbatim:draft.original).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
                        }.frame(maxHeight:135)
                    }.font(.subheadline).padding(.vertical,8)
                }
                Divider()
                HStack(spacing:20) {
                    Menu {
                        Button("iCloud Drive & Files", systemImage: "icloud") { picker = true }
                        Button("Pinned files", systemImage: "pin") { choosePin = true }
                    } label: { Label("Attach", systemImage: "paperclip") }
                    if importing { ProgressView() }
                    Spacer()
                    if store.demo{Text("Preview only").font(.caption).foregroundStyle(.secondary)}
                    else if saved{Text("Draft saved").font(.caption).foregroundStyle(.secondary)}
                    Button(role:.destructive){deleting=true}label:{Image(systemName:"trash")}.accessibilityLabel("Discard draft")
                }.padding(.vertical,11)
            }
            .padding(.horizontal,18).disabled(sending || importing)
            .navigationTitle(draft.original.isEmpty ? "New message":draft.inReplyTo.isEmpty ? "Forward":"Reply")
            .compactTitle()
            .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("Close"){store.keep(draft);store.composer=nil}.disabled(sending || importing)}
                ToolbarItem(placement:.confirmationAction){
                    Button { requestSend() } label: { if sending { ProgressView() } else { Text("Send").bold() } }
                        .disabled(sending || importing || missingAttachment || store.demo || store.busy)
                }
            }
        }
        .interactiveDismissDisabled()
        .onAppear{copies = !draft.cc.isEmpty || !draft.bcc.isEmpty;focus=draft.to.isEmpty ? .to:.body}
        .onChange(of:phase){_,p in if p != .active && !sending{store.keep(draft)}}
        .onChange(of:draft.body){_,_ in saved=false}
        .task {
            while !Task.isCancelled{
                do{try await Task.sleep(nanoseconds:4_000_000_000)}catch{return}
                if !sending && !draft.empty{store.keep(draft);saved=true}
            }
        }
        .sheet(isPresented: $choosePin) {
            MailFilesView { file in
                guard draft.files.reduce(0, { $0 + $1.bytes.count }) + file.bytes.count <= Enclosure.sendLimit else {
                    throw MailProblem("Attachments must total 14 MB or less.")
                }
                draft.files.append(Enclosure(name: file.safeName, bytes: file.bytes))
                saved = false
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
                    saved = false
                } catch { self.error = error.localizedDescription }
            }
        }
        .alert("Forgot an attachment?", isPresented: $missingAttachment) {
            Button("Attach a file") { picker = true }
            Button("Send anyway") { requestSend(ignoreReminder: true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You mentioned an attachment, but no files are attached.") }
        .alert("Check your message",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){
            Button("OK"){error=nil}
        }message:{Text(error ?? "")}
        .confirmationDialog("Discard this draft?",isPresented:$deleting,titleVisibility:.visible){
            Button("Discard draft",role:.destructive){store.discard(draft)}
        }
    }
    func recipient(_ title:String,_ value:Binding<String>)->some View {
        VStack(spacing:0){
            HStack{
                Text(title).foregroundStyle(.secondary).frame(width:32,alignment:.leading)
                TextField("Email address",text:value).addressInput()
            }.padding(.vertical,11)
            Divider()
        }
    }
    private func requestSend(ignoreReminder: Bool = false) {
        guard !sending, !importing, !store.busy, !store.demo else { return }
        if !ignoreReminder && draft.needsAttachmentReminder {
            do {
                _ = try Outgoing(draft, from: draft.from ?? store.defaultSender)
                missingAttachment = true
            } catch { self.error = error.localizedDescription }
            return
        }
        // Take the lock before scheduling the task, even on a rapid double tap.
        sending = true
        let outgoing = draft
        Task {
            do {
                let copied = try await store.send(outgoing)
                if !copied { store.notice = "The message was accepted, but the copy in Sent could not be confirmed." }
            } catch {
                self.error = error.localizedDescription
                sending = false
            }
        }
    }
}
