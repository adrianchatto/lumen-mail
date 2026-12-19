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

@MainActor final class InboxStore:ObservableObject {
    @Published var prefs=Preferences()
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
    private var previous:Int?
    private var validity:Int?
    private var login:Login?
    private var started=false
    private var session=UUID()
    private var nextUID=200
    var signedIn:Bool {demo || login != nil}
    var current:[Message] {mail.filter{$0.folder==folder.source}}
    var visible:[Message] {
        let q=query.trimmed
        return current.filter { m in
            if folder == .pins && !pinned(m){return false}
            if folder == .snoozed && !snoozed(m){return false}
            if folder == .inbox && snoozed(m){return false}
            if unread && m.read{return false}
            return q.isEmpty || [m.sender,m.address,m.to,m.subject,m.body].contains{$0.localizedCaseInsensitiveContains(q)}
        }.sorted{$0.date>$1.date}
    }
    func pinned(_ m:Message)->Bool {prefs.pins[m.id] ?? m.flagged}
    func snoozed(_ m:Message)->Bool {(prefs.snoozes[m.id] ?? .distantPast)>Date()}
    func group(_ m:Message)->Grouping {pinned(m) ? .pinned : (prefs.categories[m.address.lowercased()] ?? m.group)}
    func save() {
        guard login != nil && !demo else{return}
        do{try PhoneStorage.save(prefs,user:user)}catch{notice="Changes could not be saved on this iPhone. \(error.localizedDescription)"}
    }
    func start() async {
        guard !started else{return}
        started=true
        do{
            if let value=try PhoneStorage.loadLogin(){
                prefs=try PhoneStorage.preferences(value.user)
                login=value;user=value.user
                await refresh()
            }
        }catch{notice=error.localizedDescription}
    }
    func connect(_ value:Login) async {
        guard !busy else{return}
        busy=true;defer{busy=false}
        do {
            try value.validate()
            let page=try await MailClient(login:value).imap{try await $0.page(.inbox)}
            let preferences=try PhoneStorage.preferences(value.user)
            try PhoneStorage.setLogin(value)
            session=UUID();login=value;user=value.user;prefs=preferences;folder = .inbox
            accept(page,box:.inbox,older:false)
        }catch{notice=error.localizedDescription}
    }
    func preview(){
        guard !busy else{return}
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
    }
    func disconnect(){
        guard !busy else{return}
        do{
            if !demo{try PhoneStorage.setLogin(nil)}
            session=UUID();login=nil;user="";demo=false;mail=[];prefs=Preferences();folder = .inbox
            composer=nil;query="";unread=false;more=false;path=[];notice=nil
        }catch{notice=error.localizedDescription}
    }
    func choose(_ box:Mailbox) async {
        guard !busy else{return}
        folder=box;query="";unread=false;path=[];more=false
        await refresh()
    }
    private func accept(_ page:Page,box:Mailbox,older:Bool) {
        let retained=Set(page.rows.map(\.id))
        mail.removeAll{$0.folder==box && (!older || retained.contains($0.id))}
        mail+=page.rows
        previous=page.before;validity=page.validity;more=previous != nil
    }
    func refresh(older:Bool=false) async {
        guard let login,!busy,folder != .drafts,path.isEmpty,composer==nil else{return}
        let box=folder.source,token=session,limit=older ? previous:nil,expected=older ? validity:nil
        busy=true;defer{busy=false}
        do {
            let page=try await MailClient(login:login).imap {try await $0.page(box,before:limit,expected:expected)}
            if token==session {accept(page,box:box,older:older)}
        }catch{notice=error.localizedDescription}
    }
    func full(_ message:Message) async {
        guard message.partial,let login else{return}
        let token=session
        do{
            let result=try await MailClient(login:login).imap{try await $0.open(message)}
            guard token==session,let index=mail.firstIndex(where:{$0.id==message.id}) else{return}
            var full=result;full.read=mail[index].read
            mail[index]=full
        }catch{notice=error.localizedDescription}
    }
    func apply(_ action:Swipe,to m:Message,restore:Bool=false,hours:Int=1) async {
        guard !busy,action != .off else{return}
        if action == .pin {prefs.pins[m.id] = !pinned(m);save();return}
        if action == .later {
            prefs.snoozes[m.id]=snoozed(m) ? nil:Date().addingTimeInterval(Double(hours*3600))
            save();if path.last==m.id{path.removeLast()};return
        }
        let destination:Mailbox?=restore ? .inbox : action == .read ? nil : action == .trash ? .trash : .archive
        guard destination != m.folder else{return}
        busy=true;defer{busy=false}
        do{
            if let login {try await MailClient(login:login).imap{try await $0.apply(m,target:destination)}}
            else if !demo{return}
            if let target=destination {
                mail.removeAll{$0.id==m.id}
                if demo{var copy=m;copy.folder=target;nextUID+=1;copy.uid=nextUID;mail.append(copy)}
                prefs.snoozes[m.id]=nil;prefs.pins[m.id]=nil;save()
                if path.last==m.id{path.removeLast()}
            }else if let index=mail.firstIndex(where:{$0.id==m.id}){mail[index].read = !m.read}
        }catch{notice=error.localizedDescription}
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
        let saved=try await MailClient(login:login).send(draft)
        discard(draft)
        return saved
    }
}
