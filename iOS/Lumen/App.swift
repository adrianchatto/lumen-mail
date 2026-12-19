import SwiftUI

@main struct LumenApp: App {
    @StateObject private var store=InboxStore()
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store)
                .tint(Color(red:0.18,green:0.43,blue:0.98))
        }
    }
}

struct RootView:View {
    @EnvironmentObject private var store:InboxStore
    @Environment(\.scenePhase) private var phase
    @State private var settings=false
    var body:some View {
        Group {
            if store.signedIn {
                NavigationStack(path:$store.path){
                    InboxView(showSettings:$settings)
                        .navigationDestination(for:String.self){id in ReaderView(id:id)}
                }
            }else{ConnectView()}
        }
        .task{await store.start()}
        .task(id:phase){
            guard phase == .active else{return}
            while !Task.isCancelled {
                do{try await Task.sleep(nanoseconds:120_000_000_000)}catch{return}
                await store.refresh()
                if store.demo {store.objectWillChange.send()}
            }
        }
        .sheet(isPresented:$settings){ SettingsView() }
        .editor(item:$store.composer)
        .alert("Lumen Mail",isPresented:Binding(get:{store.notice != nil},set:{if !$0{store.notice=nil}})){
            Button("OK"){store.notice=nil}
        }message:{Text(store.notice ?? "")}
    }
}

extension View {
    @ViewBuilder func editor(item:Binding<Draft?>)->some View {
        #if os(iOS)
        self.fullScreenCover(item:item){d in ComposeView(draft:d)}
        #else
        self.sheet(item:item){d in ComposeView(draft:d).frame(minWidth:540,minHeight:650)}
        #endif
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
    var body:some View {
        RoundedRectangle(cornerRadius:22,style:.continuous)
            .fill(LinearGradient(colors:[.cyan,.blue,.indigo],startPoint:.topLeading,endPoint:.bottomTrailing))
            .frame(width:82,height:82)
            .overlay{Image(systemName:"paperplane.fill").font(.system(size:40)).foregroundStyle(.white)}
            .shadow(color:.blue.opacity(0.2),radius:16,y:8)
    }
}
struct ConnectView:View {
    @EnvironmentObject private var store:InboxStore
    @State private var user=""
    @State private var password=""
    var body:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:20){
                BrandMark().padding(.bottom,8)
                VStack(alignment:.leading,spacing:7){
                    Text("Lumen Mail").font(.largeTitle.bold())
                    Text("Connect your iCloud inbox").font(.title3).foregroundStyle(.secondary)
                }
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
                Label("Your password stays in this device’s Keychain. Lumen connects directly to Apple.",systemImage:"lock.shield")
                    .font(.subheadline).foregroundStyle(.secondary)
                Divider()
                Text("Use Sign-In and Security → App-Specific Passwords in your Apple Account. Generate a password for Lumen on this iPhone.")
                    .font(.subheadline)
                Link("Open Apple Account",destination:URL(string:"https://account.apple.com/")!).font(.headline)
                Button("Explore with sample mail"){store.preview()}.disabled(store.busy).frame(maxWidth:.infinity).padding(.vertical,12)
            }.frame(maxWidth:500).padding(.horizontal,26).padding(.top,42)
        }
    }
}

extension Grouping {
    var color:Color {
        switch self {case .people:return .teal;case .pinned:return .blue;case .alerts:return .purple;case .news:return .orange}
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
struct MessageRow:View {
    let m:Message
    @EnvironmentObject var store:InboxStore
    var body:some View {
        HStack(alignment:.top,spacing:11){
            Avatar(name:m.label)
                .overlay(alignment:.topLeading){if !m.read{Circle().fill(.blue).frame(width:9,height:9).offset(x:-3,y:0)}}
            VStack(alignment:.leading,spacing:4){
                HStack(spacing:6){
                    Text(m.label.isEmpty ? "Unknown sender":m.label).fontWeight(m.read ? .medium:.bold).lineLimit(1)
                    Spacer(minLength:0)
                    if store.pinned(m){Image(systemName:"pin.fill").foregroundStyle(.blue).font(.caption)}
                    if !m.files.isEmpty{Image(systemName:"paperclip").font(.caption)}
                    if let wake=store.prefs.snoozes[m.id],wake>Date() {
                        Image(systemName:"clock").font(.caption)
                        Text(wake,style:.relative).font(.caption)
                    }else if m.date != .distantPast {
                        Text(Calendar.current.isDateInToday(m.date) ? m.date.formatted(date:.omitted,time:.shortened):m.date.formatted(.dateTime.month(.abbreviated).day())).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(m.subject).font(.subheadline).fontWeight(m.read ? .regular:.semibold).lineLimit(1)
                Text(m.summary.isEmpty ? (m.partial ? "Tap to load the message":"No message text"):m.summary)
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }.padding(.vertical,7)
    }
}

struct InboxView:View {
    @EnvironmentObject var store:InboxStore
    @Binding var showSettings:Bool
    @State private var collapsed=Set<Grouping>()
    private var grouped:Bool {store.folder == .inbox && store.prefs.smart && store.query.isEmpty}
    var body:some View {
        VStack(spacing:0) {
            if store.demo {
                HStack{
                    Label("Preview • Sample mail",systemImage:"sparkles")
                    Spacer()
                    Button("Exit"){store.disconnect()}
                }.font(.subheadline.weight(.medium)).padding(.horizontal).padding(.vertical,8).background(.blue.opacity(0.09))
            }
            if store.folder == .inbox && store.query.isEmpty {
                Picker("Inbox view",selection:$store.prefs.smart){
                    Text("Smart").tag(true)
                    Text("All mail").tag(false)
                }.pickerStyle(.segmented).padding(.horizontal).padding(.vertical,8)
                    .onChange(of:store.prefs.smart){_,_ in store.save()}
            }
            if store.busy {ProgressView().progressViewStyle(.linear)}
            if store.folder == .drafts {draftList}
            else {messages}
        }
        .navigationTitle(store.folder.rawValue)
        .searchable(text:$store.query,prompt:"Search loaded mail")
        .toolbar {
            ToolbarItem(placement:.navigation){
                Menu{
                    ForEach(Mailbox.allCases){box in
                        Button{Task{await store.choose(box)}} label:{Label(box.rawValue,systemImage:box.systemName)}
                    }
                    Divider()
                    Button{showSettings=true} label:{Label("Settings",systemImage:"gearshape")}
                }label:{Label("Mailboxes",systemImage:"line.3.horizontal")}
                .disabled(store.busy)
            }
            ToolbarItemGroup(placement:.primaryAction){
                if store.folder != .drafts {
                    Button{store.unread.toggle()} label:{Label(store.unread ? "Show all":"Unread only",systemImage:store.unread ? "line.3.horizontal.decrease.circle.fill":"line.3.horizontal.decrease.circle")}
                }
                Button{showSettings=true}label:{Label("Settings",systemImage:"slider.horizontal.3")}.disabled(store.busy)
                Button{store.composer=Draft()}label:{Label("Compose",systemImage:"square.and.pencil")}.disabled(store.busy)
            }
        }
    }
    var draftList:some View {
        List {
            ForEach(store.prefs.drafts.filter{store.query.isEmpty || ($0.to+" "+$0.subject+" "+$0.body).localizedCaseInsensitiveContains(store.query)}){draft in
                Button{store.composer=draft}label:{
                    VStack(alignment:.leading,spacing:5) {
                        Text(draft.to.isEmpty ? "New message":draft.to).bold()
                        Text(draft.subject.isEmpty ? "(No subject)":draft.subject)
                        Text(draft.body).foregroundStyle(.secondary).lineLimit(2)
                    }.padding(.vertical,5)
                }.buttonStyle(.plain)
            }
        }.listStyle(.plain).overlay{if store.prefs.drafts.isEmpty{ContentUnavailableView("No drafts",systemImage:"doc")}}
    }
    var messages:some View {
        let visible=store.visible
        return List {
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
                                    Text("\(rows.count)").foregroundStyle(.secondary)
                                    Spacer()
                                    Image(systemName:collapsed.contains(g) ? "chevron.right":"chevron.down").font(.caption)
                                }.font(.subheadline.bold()).textCase(nil)
                            }
                        }
                    }
                }
            }else{ForEach(visible){row($0)}}
            if visible.isEmpty && !store.busy{
                ContentUnavailableView(store.query.isEmpty ? "No messages":"No matches",systemImage:store.query.isEmpty ? "tray":"magnifyingglass",description:Text("Pull down to refresh or try another folder.")).listRowSeparator(.hidden)
            }
            if store.more {
                Button("Load older messages"){Task{await store.refresh(older:true)}}.disabled(store.busy)
            }
        }.listStyle(.plain).refreshable{await store.refresh()}
    }
    func row(_ m:Message)->some View {
        NavigationLink(value:m.id){MessageRow(m:m)}
            .swipeActions(edge:.trailing,allowsFullSwipe:true){swipe(store.prefs.left,m)}
            .swipeActions(edge:.leading,allowsFullSwipe:true){swipe(store.prefs.right,m)}
    }
    @ViewBuilder func swipe(_ action:Swipe,_ m:Message)->some View {
        if action != .off && !(action == .archive && m.folder != .inbox) && !(action == .trash && m.folder == .trash) && !(action == .later && m.folder != .inbox) {
            let label=action == .pin ? (store.pinned(m) ? "Unpin":"Pin") : action == .read ? (m.read ? "Unread":"Read") : action == .later ? (store.snoozed(m) ? "Unsnooze":"1 hour") : action.rawValue
            Button{Task{await store.apply(action,to:m)}}label:{Label(label,systemImage:action.icon)}
                .tint(action == .trash ? .red : action == .archive ? .teal : action == .later ? .orange : .blue).disabled(store.busy)
        }
    }
}

struct SettingsView:View {
    @EnvironmentObject var store:InboxStore
    @Environment(\.dismiss) var dismiss
    @State private var confirm=false
    var body:some View {
        NavigationStack {
            Form {
                Section("iCloud Mail"){
                    Label(store.user,systemImage:"icloud")
                    Text(store.demo ? "Preview mail is fictional. Leaving preview clears its drafts.":"Refresh with a pull in any mailbox. Lumen also checks the open mailbox every two minutes while active.").font(.footnote).foregroundStyle(.secondary)
                }
                Section{
                    Picker("Swipe left",selection:$store.prefs.left){ForEach(Swipe.allCases){Text($0.rawValue).tag($0)}}
                    Picker("Swipe right",selection:$store.prefs.right){ForEach(Swipe.allCases){Text($0.rawValue).tag($0)}}
                    Button("Restore defaults"){store.prefs.left = .archive;store.prefs.right = .trash}
                }header:{Text("Swipe actions")}footer:{Text("Delete moves messages to Trash. Swipe to snooze for one hour. Pins, snoozes and drafts are local to this iPhone.")}
                Section {
                    Button(store.demo ? "Exit preview":"Disconnect iCloud",role:.destructive){confirm=true}
                }
            }.formStyle(.grouped)
            .navigationTitle("Settings").compactTitle()
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}}}
            .confirmationDialog("Remove the saved sign-in from this device?",isPresented:$confirm,titleVisibility:.visible){
                Button("Disconnect",role:.destructive){dismiss();store.disconnect()}
            }
        }.onDisappear{store.save()}
    }
}
