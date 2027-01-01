import Cocoa
import WebKit
import PDFKit
import CryptoKit
extension App {
    func qaMailbox()->Dict {
        let fixtures=[
            ("Freya Wilson","Design review on Thursday","Hello Alex,\n\nThe updated layouts are ready. Can we walk through them on Thursday morning? I have set aside half an hour before our team meeting.\n\nI’ve attached the notes from the last review. Let me know if you need anything else before we meet.\n\nThanks,\nFreya"),
            ("Marcus Tan","Re: Weekend in Cornwall","Sunday sounds great. Let’s meet at the station around ten."),
            ("Nina Bell","Feedback on the outline","I really enjoyed the opening section and have a few thoughts on the next one."),
            ("Rail Club","Your tickets are ready · receipt","Download your tickets before boarding the train."),
            ("Calendar","Invitation · Studio catch-up","Freya has sent a meeting invitation for Thursday morning."),
            ("Good Type","The weekly edit","The most beautiful books and posters we have seen this week."),
            ("Field Notes","December newsletter","New trails and the best views to look out for this winter.")
        ]
        let rows:[Dict]=fixtures.enumerated().map{(i,t) in
            return ["name":t.0,"fromAddr":"person\(i)@example.org","subject":t.1,"body":t.2,"to":["demo@example.org"],"cc":["test@example.org"],"id":"test\(i)","box":"Inbox","read":i%2==1,"date":Int(Date().timeIntervalSince1970*1000)-i*4853000,"files":i==0 ? [["name":"Review notes.pdf","size":5678]]:[],"links":[]]
        }
        return ["user":"demo@example.org","rows":rows,"aliases":["other@example.org"],"boxes":["Inbox","Archive","Work/Projects & Design"]]
    }
    func testIMAPUsernamePolicy() {
        let domain="Lumen.IMAPUsername.QA."+UUID().uuidString
        let prefs=UserDefaults(suiteName:domain)!
        defer {prefs.removePersistentDomain(forName:domain)}
        let preference="username"
        let profile=UUID()
        let rejected=MailFailure(code:"auth-rejected",phase:"login",message:"Synthetic rejection")
        let limited=MailFailure(code:"imap-throttled",phase:"login",message:"Synthetic limit")
        var gate=IMAPLoginGate()
        func allows(_ mode:IMAPUsername,_ profile:UUID,_ explicit:Bool) -> Bool {
            do {try gate.authorize(mode,session:profile,explicit:explicit);return true}
            catch {return false}
        }
        precondition(IMAPUsername.saved(in:prefs,key:preference) == .full)
        precondition(allows(.full,profile,false))
        gate.record(rejected,mode:.full)
        precondition(!allows(.full,profile,false) && !allows(.short,profile,false))
        precondition(!allows(.full,profile,true) && allows(.short,profile,true))
        precondition(IMAPUsername.saved(in:prefs,key:preference) == .full)
        gate.record(rejected,mode:.short)
        precondition(!allows(.full,profile,true) && !allows(.short,profile,true))
        let newProfile=UUID()
        precondition(allows(.full,newProfile,false))
        gate.record(limited,mode:.full)
        precondition(!allows(.full,newProfile,false) && !allows(.short,newProfile,true))
        let later=UUID()
        precondition(allows(.full,later,false))
        gate.record(rejected,mode:.full)
        precondition(allows(.short,later,true))
        gate.didSucceed()
        IMAPUsername.short.save(in:prefs,key:preference)
        let reopened=UserDefaults(suiteName:domain)!
        precondition(IMAPUsername.saved(in:reopened,key:preference) == .short)
        precondition(allows(IMAPUsername.saved(in:reopened,key:preference),later,false))
        precondition(IMAPUsername.saved(in:reopened,key:"Other profile") == .full)
        print("IMAP full default, explicit alternative, retry limits and per-profile persistence passed")
    }
    func testReconnectAddress() {
        do {
            let address=try reconnectMailAddress(saved:"sample@me.com",entered:" SAMPLE@iCloud.com ")
            precondition(address=="sample@icloud.com")
        } catch {preconditionFailure("A matching legacy iCloud alias was rejected")}
        for address in ["other@icloud.com","sample@example.invalid"] {
            do {
                _=try reconnectMailAddress(saved:"sample@me.com",entered:address)
                preconditionFailure("An unrelated account was accepted")
            } catch {}
        }
        print("Editable reconnect address accepts legacy aliases and rejects unrelated mailboxes")
    }
    func testNativeFiles() throws {
        let dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? fm.removeItem(at:dir)}
        let shelf=FileShelf(directory:dir,key:SymmetricKey(size:.bits256))
        let sample=NSView(frame:NSRect(x:0,y:0,width:220,height:100))
        let file=FileCopy("../../Review.pdf",sample.dataWithPDF(inside:sample.bounds))
        let preview=try FilePreview.view(for:file)
        precondition(file.name=="Review.pdf" && preview is PDFView)
        let html=Data("<script>throw Error()</script>".utf8)
        for name in ["index.html","script.command","fake.pdf","fake.jpg"] {
            precondition((try? FilePreview.view(for:FileCopy(name,html))) == nil)
        }
        let list=try shelf.add([file,file],source:"mail")
        precondition(list.count==1)
        let id=list[0].id.uuidString
        let reopened=FileShelf(directory:dir,key:shelf.key)
        let saved=try reopened.copy(id)
        let raw=try Data(contentsOf:dir.appendingPathComponent(id+".sealed"))
        let index=try Data(contentsOf:dir.appendingPathComponent("Index.sealed"))
        precondition(saved.bytes==file.bytes && raw.range(of:Data("%PDF-".utf8))==nil)
        precondition(index.range(of:Data(file.name.utf8))==nil)
        precondition((try? FileShelf(directory:dir,key:SymmetricKey(size:.bits256)).entries())==nil)
        let parts=try reopened.attachments([id])
        precondition(parts[0]["data"] as? String==file.bytes.base64EncodedString())
        let local=dir.appendingPathComponent("Shopping.txt")
        try Data("Tea and milk".utf8).write(to:local)
        let picked=try reopened.pick([local])
        try fm.removeItem(at:local)
        let text=try reopened.copy(picked[0].id.uuidString)
        let textView=try FilePreview.view(for:text)
        precondition(picked.count==2 && textView is NSScrollView)
        let rest=try reopened.unpin(id)
        precondition(rest.count==1 && (try? shelf.copy(id))==nil)
        print("Native PDF and text previews, unsupported files, encrypted pin persistence, deduplication, attachment and unpin passed")
    }
    func startTests() {
        do {try testNativeFiles()} catch {print(error);exit(1)}
        testReconnectAddress()
        testIMAPUsernamePolicy()
        do {
            let sample="Line 1\n<test> \"quoted\" · ☀"
            let response=try AppleServices.invokeNotes(["probe",sample])
            precondition(response.stringValue==sample)
            print("Notes script and argument round trip passed without accessing Notes")
        } catch {print("Notes script error: \(error)");exit(1)}
        var tracker=Trackpad()
        var phases=[String]()
        func record(_ p:String,_ x:CGFloat,_ y:CGFloat){phases.append(p)}
        tracker.handle(.began,.zero,CGPoint(x:1,y:5),record)
        tracker.handle(.changed,.zero,CGPoint(x:1,y:12),record)
        tracker.handle(.changed,.zero,CGPoint(x:99,y:1),record)
        tracker.handle(.ended,.zero,.zero,record)
        precondition(phases.isEmpty)
        tracker.handle(.began,.zero,CGPoint(x:-12,y:1),record)
        tracker.handle(.changed,.zero,CGPoint(x:-85,y:0),record)
        tracker.handle(.ended,.zero,.zero,record)
        precondition(phases==["begin","move","move","end"])
        tracker.handle(.began,.zero,CGPoint(x:12,y:1),record)
        tracker.handle(.cancelled,.zero,.zero,record)
        precondition(phases.last=="cancel")
        print("Trackpad phase tests passed")
        window.setContentSize(NSSize(width:1320,height:815))
        window.orderBack(nil)
        waitForMailbox()
        DispatchQueue.main.asyncAfter(deadline:.now()+36) {print("QA timed out");exit(1)}
    }
    func waitForMailbox(){
        web.evaluateJavaScript("typeof loaded !== 'undefined' && loaded && !!document.querySelector('.chosen')") { result,err in
            if (result as? Bool)==true {
                if CommandLine.arguments.contains("--formatted-only") { self.testFormattedMail() }
                else { self.capture("inbox"){ self.testFiles() } } }
            else {DispatchQueue.main.asyncAfter(deadline:.now()+0.25){self.waitForMailbox()}}
        }
    }
    func capture(_ name:String,_ then:@escaping ()->Void) {
        let c=WKSnapshotConfiguration()
        c.snapshotWidth=NSNumber(value:Double(web.bounds.width)/((window.screen?.backingScaleFactor) ?? 1.0))
        web.takeSnapshot(with:c){image,error in
            if let image=image,let data=image.tiffRepresentation,let rep=NSBitmapImageRep(data:data),let png=rep.representation(using:.png,properties:[:]){
                try? png.write(to:URL(fileURLWithPath:"build/"+name+".png"))
            } else {print(error ?? "Snapshot failed")}
            then()
        }
    }
    func testFiles() {
        let js=#"""
        const ok=(c,label)=>{if(!c)throw Error(label)};
        const invoke=op=>run(op,document.querySelector('[data-do="'+op+'"]'));
        for(const body of ['I have attached the agenda','I’m attaching our plans','Please find the PDF','Enclosed is a map','See attachments']){
          ok(mentionsAttachment({body}),body);
        }
        for(const body of ['Thanks!','No attachments here','I haven’t attached anything','Please attach it','Can you attach a map?',
           'Would you mind attaching it?','Please send this as an attachment','Thanks\n> See attached','Okay\n-- \nAttached is a PDF',
           'Thanks\nOn Monday Pat wrote:\nFile attached','Begin forwarded message:\nEnclosed is a map']){
          ok(!mentionsAttachment({body}),body);
        }
        ok(mentionsAttachment({subject:'Agenda attached'}),'subject mention');
        ok(!mentionsAttachment({subject:'Re: attached',inheritedSubject:'Re: attached',quote:'Please see attached'}),'old subject and quote');
        const orig=api,oldRows=state.rows,oldSelected=selected,oldWide=state.wideEditor,oldDrafts=state.drafts;
        const sent=[],operations=[],pins=[{id:'p1',name:'Review notes.pdf',size:5678,source:'mail'}];
        api=async(action,p)=>{
          if(action==='send'){sent.push(p);return {ok:true}}
          if(action==='file'){operations.push([p.index,p.mode]);return p.mode==='pin'?pins:true}
          if(action==='pinnedFiles'){
            if(p.op==='pick')pins.push({id:'p2',name:'Travel itinerary.txt',size:1203,source:'local'});
            if(p.op==='attach')return {id:'handle',name:pins[0].name};
            if(p.op==='unpin')pins.splice(pins.findIndex(f=>f.id===p.id),1);
            return pins;
          }
          return orig(action,p);
        };
        connected=true;
        const msg={...current(),valid:'42',uid:123,files:[{name:'Review notes.pdf',size:5678,index:3}]};
        state.rows=[msg];selected=key(msg);render();
        await invoke('file-0');await invoke('saveFile-0');await invoke('pinFile-0');
        ok(JSON.stringify(operations)==='[[3,"preview"],[3,"save"],[3,"pin"]]','attachment handling and MIME index');
        await invoke('Files');await invoke('pickFiles');
        ok(fileShelf.visible()&&document.querySelectorAll('.shelf-results .file-row').length===2,'two file sources');
        const filterInput=document.querySelector('.shelf-search input');
        filterInput.value='review';filterInput.dispatchEvent(new Event('input'));
        ok(document.querySelectorAll('.shelf-results .file-row').length===1,'search pins');
        await invoke('mailPin-0');
        ok(editing&&attachments[0].id==='handle','compose from pin');
        $('to').value='recipient@example.test';$('body').value='Here’s the attached file.';
        await send();ok(sent.length===1&&sent[0].ids[0]==='handle','deliver with pin');
        compose();$('to').value='recipient@example.test';$('body').value='Hi there!';
        await Promise.all([send(),send()]);ok(sent.length===2&&!editing,'direct send only once');
        compose();$('to').value='recipient@example.test';$('body').value='See attached.';
        await send();ok(sent.length===2&&!$('overlay').hidden&&!!document.querySelector('[data-do=sendAnyway]'),'missing attachment reminder');
        await invoke('sendAnyway');ok(sent.length===3&&!editing,'send anyway');
        compose();await invoke('attachPin');await invoke('choosePin-0');
        ok(attachments[0].id==='handle','attach from composer');finish(true);
        await invoke('Files');await invoke('removePin-1');await invoke('confirmUnpin');
        ok(document.querySelectorAll('.shelf-results .file-row').length===1,'unpin');
        await invoke('pickFiles');
        api=orig;connected=false;state.rows=oldRows;selected=oldSelected;state.drafts=oldDrafts;state.wideEditor=oldWide;
        $('toast').hidden=true;render();
        return 'File controls, composer pins, send reminder exceptions and double-send prevention passed';
        """#
        web.callAsyncJavaScript(js,arguments:[:],in:nil,in:.page){result in
            switch result {
            case .failure(let error):print((error as NSError).userInfo);exit(1)
            case .success(let answer):print(answer);self.capture("files"){
                self.web.evaluateJavaScript("showMail();render()"){_,_ in self.runTests()}
            }
            }
        }
    }
    func runTests(){
        let js=#"""
        const ok=(cond,label)=>{if(!cond)throw new Error(label);};
        const hit=op=>document.querySelector('[data-do="'+op+'"]').click();
        ok(loaded&&shown.length===7,'Boot');ok(document.querySelectorAll('.group').length===3,'Smart groups');
        hit('all');ok(!state.smart,'All mail');hit('smart');hit('filter');hit('filter-Unread');ok(shown.length===4,'Unread filter');hit('filter-All');
        hit('mailMore');hit('pin');ok(isPin(current()),'Pin');hit('nav-Pins');ok(shown.length===1,'Pinned view');hit('nav-Inbox');hit('mailMore');hit('pin');
        hit('mailMore');hit('snooze');hit('later-1');ok(shown.length===7&&$('toast').textContent.includes('Reconnect'),'Disconnected snooze blocked');
        const originalApi=api;
        api=async(action,p)=>{
          if(action==='batch'&&p.op==='snooze'){
            const {wake}=p.items[0];
            return {results:[{ok:true,snoozeKeyword:wake?'$LumenSnooze-v1-123-'+wake:''}]};
          }
          return originalApi(action,p);
        };
        const toSnooze=current();
        toSnooze.uid=55;toSnooze.valid='42';selected=key(toSnooze);connected=true;
        await run('later-1');ok(shown.length===6&&sleepy(toSnooze),'Snooze');
        hit('nav-Snoozed');await run('snooze');ok(!sleepy(toSnooze),'Unsnooze');
        api=originalApi;connected=false;hit('nav-Inbox');
        hit('archive');ok(!$('overlay').hidden&&shown.length===7,'Disconnected archive blocked');hit('close');
        $('search').value='Marcus';$('search').dispatchEvent(new Event('input'));ok(shown.length===1&&current().name==='Marcus Tan','Search');hit('nav-Inbox');
        const start=()=>{const r=document.querySelector('.row').getBoundingClientRect();trackpad('begin',r.left+67,r.top+32)};
        const swipe=async(dx,dy=0,phase='end')=>{start();trackpad('move',dx,dy);trackpad(phase);await new Promise(done=>setTimeout(done,300))};
        ok(preference('left')==='trash'&&preference('right')==='archive','Default swipes');
        await swipe(120);ok(!$('overlay').hidden&&shown.length===7,'Offline action gated');hit('close');
        hit('settings');$('swipe-right').value='pin';$('swipe-left').value='off';hit('applySettings');
        await new Promise(done=>setTimeout(done,100));ok($('overlay').hidden&&preference('right')==='pin','Apply settings');
        await swipe(118,160);await swipe(38);await swipe(120,0,'cancel');
        start();trackpad('move',120,0);trackpad('move',-95,0);trackpad('end');
        ok(!isPin(current()),'Ignore diagonal, short, reversed or cancelled gesture');
        await swipe(120);ok(isPin(current()),'Right pin');
        await swipe(-121);ok($('overlay').hidden&&isPin(current()),'Left disabled');
        const row=document.querySelector('.row');
        const mouse=(t,x)=>row.dispatchEvent(new PointerEvent(t,{buttons:1,button:0,clientX:x,bubbles:true,isPrimary:true,pointerId:123}));
        mouse('pointerdown',100);mouse('pointerup',228);await new Promise(done=>setTimeout(done,300));ok(!isPin(current()),'Mouse drag unpins');
        hit('settings');hit('resetSwipes');hit('applySettings');await new Promise(done=>setTimeout(done,100));
        ok(preference('left')==='trash'&&preference('right')==='archive','Restore defaults');
        hit('settings');$('theme-choice').value='dark';$('mark-read-archive').checked=false;hit('applySettings');await new Promise(done=>setTimeout(done,100));
        ok(document.documentElement.dataset.theme==='dark'&&state.theme==='dark'&&state.markReadOnArchive===false,'Theme and archive preference');
        hit('settings');$('theme-choice').value='system';$('mark-read-archive').checked=true;hit('applySettings');await new Promise(done=>setTimeout(done,100));
        const mailbox=state.rows,transport=api,moves=[];
        let failSecond=false,orgWrites=[];
        api=async(a,p)=>{
         if(a==='pending')return true;
         if(a==='batch'){moves.push(p);return {results:p.items.map((_,i)=>failSecond&&i===1?{ok:false,error:'Mock failure'}:{ok:true})}}
         if(a==='organizer'){
          if(p.op==='note.read')return {body:'<img src=x onerror=alert(1)>\nLine 2'};
          if(p.op.match(/create|update|complete/))orgWrites.push(p);
          if(p.op==='task.lists'||p.op==='note.folders')return [{id:'example',title:'Sample'}];
          if(p.op==='note.list')return {items:[{id:'one',title:'Plan',body:'Line 1 & <b>Line 2</b>'}]};
          if(p.op==='task.list')return {items:[{id:'one',title:'Offline reminder',completed:false}]};
          return {ok:true}
         }
         return transport(a,p)
        };
        state.rows=mailbox.map((m,i)=>({...m,uid:i+55,valid:'42'}));connected=true;render();
        const selectRows=()=>Array.from(document.querySelectorAll('#list .row[data-key]'));
        const press=(i,mods)=>selectRows()[i].dispatchEvent(new MouseEvent('click',{bubbles:true,...mods}));
        press(0,{metaKey:true});press(2,{metaKey:true});
        ok(selection.selected().length===2&&!$('bulk').hidden,'Command multi-select');
        press(1,{shiftKey:true});ok(selection.selected().length===3,'Shift range selection');
        document.querySelector('[data-bulk="archive"]').click();
        ok(shown.length===4&&moves.length===0&&!$('undoBar').hidden,'Instant bulk archive');
        hit('undoMove');ok(shown.length===7&&!busy,'Undo optimistic move');
        ok(selectAllMail()&&selection.selected().length===7,'Select all mail');
        document.querySelector('[data-bulk="read"]').click();await flushMoves();
        ok(moves.at(-1).op==='read'&&shown.every(m=>m.read),'Bulk mark read');
        const custom=document.querySelector('[data-folder="Work/Projects & Design"]');
        ok(custom&&selectRows()[0].querySelector('.av').draggable,'Draggable message and custom destination');
        const dataTransfer=new DataTransfer();
        selectRows()[0].querySelector('.av').dispatchEvent(new DragEvent('dragstart',{dataTransfer,bubbles:true}));
        custom.dispatchEvent(new DragEvent('drop',{dataTransfer,bubbles:true}));
        ok(shown.length===6,'Drop onto a custom folder');undoMove();
        moves.length=0;
        await swipe(120);
        ok(shown.length===6&&$('undoBar').textContent.includes('Archive')&&moves.length===0,'Right swipe queues an archive');
        await swipe(-115);
        ok(shown.length===6&&document.querySelector('[data-do=confirmSwipeTrash]'),'Left swipe requires confirmation');
        hit('close');ok(shown.length===6,'Cancelling a Trash swipe keeps the message');
        await swipe(-115);hit('confirmSwipeTrash');
        ok(shown.length===5&&$('undoBar').textContent.includes('Trash'),'Confirmed Trash has Undo');
        hit('undoMove');ok(shown.length===6&&$('undoBar').textContent.includes('Archive'),'Undo restores the swiped message');
        await swipe(-115);hit('confirmSwipeTrash');await flushMoves();
        ok(moves.length===2&&moves[0].target==='Archive'&&moves[0].markRead&&moves[0].items[0].uid===55&&moves[1].target==='Trash'&&!moves[1].markRead&&moves[1].items[0].uid===56&&shown.length===5,'Directional moves');
        failSecond=true;const survivors=shown.slice(0,2);
        await performMail(survivors,'archive');await flushMoves();
        ok(shown.length===4&&!shown.includes(survivors[0])&&shown.includes(survivors[1]),'Partial failure rollback');
        hit('tools');hit('Tasks');await new Promise(done=>setTimeout(done,60));ok($('organizer').textContent.includes('Offline reminder'),'Reminders view');
        hit('tools');hit('Notes');await new Promise(done=>setTimeout(done,60));ok($('organizer').textContent.includes('Plan'),'Notes view');const orgClick=op=>document.querySelector('[data-org="'+op+'"]').click();
        const tick=()=>new Promise(done=>setTimeout(done,45));
        orgClick('edit');await tick();ok(document.querySelector('.orgOriginal').innerText.includes('Line 2')&&!document.querySelector('.orgOriginal img'),'Plain text note');
        document.querySelector('.orgForm textarea').value='New line';document.querySelector('.orgSave').click();await tick();
        ok(orgWrites.at(-1)?.op==='note.update'&&orgWrites.at(-1).append==='New line','Append note');
        hit('Mail');hit('mailMore');hit('createTask');await tick();
        const taskForm=document.querySelector('.orgForm');
        ok(!taskForm.hidden&&taskForm.elements.title.value===current().subject,'Reminder linked from email');
        taskForm.elements.due.value='2028-01-03T11:45';taskForm.querySelector('.orgSave').click();await tick();
        ok(orgWrites.at(-1)?.op==='task.create'&&orgWrites.at(-1).due.endsWith(':00Z')&&orgWrites.at(-1).context.includes(current().fromAddr),'Reminder with due date and source');
        orgClick('edit');document.querySelector('.orgForm [name=title]').value='Updated';document.querySelector('.orgSave').click();await tick();
        ok(orgWrites.at(-1)?.op==='task.update'&&!('due' in orgWrites.at(-1)),'Edit preserves reminder alerts');
        orgClick('complete');await tick();ok(orgWrites.at(-1)?.op==='task.complete','Complete reminder');
        hit('Mail');hit('mailMore');hit('createNote');await tick();
        ok(document.querySelector('.orgForm textarea').value.includes(current().fromAddr),'Save email context to note');
        document.querySelector('.orgSave').click();await tick();ok(orgWrites.at(-1)?.op==='note.create','Create note');
        hit('Mail');
        api=transport;connected=false;state.rows=mailbox;selected='';render();$('toast').hidden=true;
        hit('compose');ok($('from').options.length===2,'Alias menu');
        $('from').value='other@example.org';ok(draftData().fromAddress==='other@example.org','Selected From');
        hit('closeDraft');
        hit('mailMore');hit('replyAll');ok($('to').value==='person0@example.org'&&$('cc').value==='test@example.org'&&$('subject').value.startsWith('Re: '),'Reply all');
        ok($('reader').hidden&&$('composer').clientHeight>innerHeight*.8&&!document.body.classList.contains('wide'),'Full pane reply');
        ok(outgoingBody(draftData()).includes('Thursday morning'),'Includes quoted reply');hit('quoteToggle');ok(!$('quotedText').hidden,'View original');
        $('includeQuote').checked=false;ok(!outgoingBody(draftData()).includes('Thursday morning'),'Exclude quote');
        $('body').value='Looking forward to it!';hit('closeDraft');hit('nav-Drafts');ok(shown.length===1,'Draft saved');hit('edit');ok($('body').value==='Looking forward to it!','Reopen');
        hit('discard');document.querySelector('[data-do^="discardYes-"]').click();ok(state.drafts.length===0,'Discard');
        hit('nav-Inbox');hit('compose');ok(!$('composer').hidden&&$('to').value==='','New message');ok(document.body.classList.contains('wide')&&$('composer').offsetWidth>innerWidth*.75,'Expanded compose');hit('closeDraft');hit('mailMore');hit('forward');ok(outgoingBody(draftData()).includes('Forwarded message'),'Forward');
        hit('closeDraft');hit('reply');$('toast').hidden=true;
        hit('expand');ok(state.wideEditor&&document.body.classList.contains('wide'),'Wide toggle');hit('expand');
        ok(!state.wideEditor,'Remember pane');hit('quoteToggle');
        return 'Interaction tests passed';
        """#
        web.callAsyncJavaScript(js,arguments:[:],in:nil,in:.page){result in
            switch result {
            case .failure(let error):
                print((error as NSError).userInfo);exit(1)
            case .success(let answer):
                print(answer)
                self.capture("replyLarge"){
                    self.web.evaluateJavaScript("applyTheme(\u{27}light\u{27})")
                    self.window.setContentSize(NSSize(width:958,height:630))
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {
                        self.capture("reply"){
                            self.web.evaluateJavaScript("finish();compose();editorSize(true)") {_,_ in self.capture("compose"){
                                self.web.evaluateJavaScript("finish();settings()"){_,_ in self.capture("settings"){
                                    self.web.evaluateJavaScript("closeDialog(true); startSwipe(document.querySelector('.row'),'pad');updateSwipe(-115,0,'pad')"){_,_ in
                                        DispatchQueue.main.asyncAfter(deadline:.now()+0.25){self.capture("swipe"){self.testDomains()}}
                                    }
                                }}
                            }}
                        }
                    }
                }
            }
        }
    }

    func testDomains() {
        window.setContentSize(NSSize(width:1260,height:790))
        let tests=#"""
        cancelSwipe();applyTheme('light');
        const ok=(c,why)=>{if(!c)throw Error(why)};
        const click=selector=>{const el=document.querySelector(selector);ok(!!el,selector);el.click()};
        const settle=()=>new Promise(resolve=>setTimeout(resolve,100));
        const existing=state.rows[0];
        const specimen=(fromAddr,uid)=>({...existing,id:'fixture'+uid,fromAddr,box:'Inbox',valid:'56',uid,read:false,
            name:'Harper Lane',files:[],subject:'Proposed itinerary for next week',
            body:'Hi Alex,\n\nHere’s a first look at our plans for next week. Is Friday still a good day for you?\n\nHarper'});
        const a=specimen('harper@studio-mail.test',9),b=specimen('info@STUDIO-MAIL.TEST',8),c=specimen('hello@another.test',7);
        const initial=specimen('first@example.org',6);
        const page=rows=>({rows,matched:rows.length,more:false,valid:'56'});
        const writes=[];
        api=async(action,p)=>{
          if(action==='save'){writes.push(JSON.parse(JSON.stringify(p.state.domainReview)));return true}
          throw Error('Unexpected live operation: '+action)
        };
        connected=false;offline=false;
        integrate('Inbox',page([a,b,c,initial]));navigate('Inbox');
        ok(shown.length===1&&current()===initial,'Inbox excludes pending mail');
        ok($('notice').textContent.includes('2 new domains'),'New domains notice in Inbox');
        ok(document.querySelector('[data-do=nav-Review] small').textContent==='2','Badge counts domains');
        navigate('Unread');ok(shown.length===1,'Quick views respect review');
        navigate('Review');ok(shown.length===3&&document.querySelectorAll('.domain-group').length===2,'Grouped review');
        ok(document.querySelector('.sender-review strong').textContent==='studio-mail.test','Shows real sender domain');
        const allow=selector=>{
          click(selector);
          const disclosure=$('overlay').textContent;
          ok(disclosure.includes('remote images')&&disclosure.includes('opened the message')&&disclosure.includes('iCloud Mail'),'Disclose tracking, domain scope and sync before Allow');
          click('[data-do=confirmDomain]');
        };
        allow('[data-domain="studio-mail.test"][data-decision=allowed]');await settle();
        ok(shown.length===1&&current()===c,'One decision covers held mail from both senders');
        click('[data-decision=declined]');await settle();
        ok(shown.length===0&&state.rows.length===4,'Decline keeps mail recoverable');
        navigate('Declined');ok(current()===c,'Declined view');
        allow('.sender-review [data-decision=allowed]');await settle();ok(!shown.length,'Allow again');
        click('[data-do=undoDomain]');await settle();ok(current()===c,'Undo decision');
        navigate('Inbox');ok(shown.length===3,'Accepted mail visible');
        const later=specimen('updates@another.test',10);
        integrate('Inbox',page([later,a,b,c,initial]));render();
        ok(shown.length===3&&domainGate.status(state,later)==='declined','New declined mail stays out of Inbox');
        ok(writes.at(-1).decisions['another.test']==='declined','Decisions persisted');
        settings();click('[data-do=manageDomains]');ok(document.querySelectorAll('.sr-domain').length===2,'Manager');
        const input=document.querySelector('[data-sender-filter]');input.value='studio';input.dispatchEvent(new Event('input'));
        ok(document.querySelectorAll('.sr-domain:not([hidden])').length===1,'Manager filter');
        closeDialog();ok(!!$('theme-choice'),'Return to settings');closeDialog();
        const next=specimen('new@sunrise-studio.test',11);
        integrate('Inbox',page([next,later,a,b,c,initial]));navigate('Review');$('toast').hidden=true;
        await settle();
        const saveAPI=api;
        connected=true;next.read=true;box='Inbox';filter='Unread';render();
        const event={host:'sunrise-studio.test',decision:'allowed',ms:1,id:'0'.repeat(32)};
        let shared=[event],syncCalls=0,transportOffline=false;
        api=async(action,p)=>{
          if(action==='save')return saveAPI(action,p);
          if(action==='domainSync'){
            ok(p.account===state.user,'native sync scoped to primary account');syncCalls++;
            return transportOffline?{senderSyncFailure:'network'}:{records:shared}
          }
          if(action==='page')return page([next,later,a,b,c,initial]);
          throw Error('Unexpected operation: '+action)
        };
        await syncDomains();
        ok(filter==='Unread'&&!shown.includes(next)&&$('notice').textContent.includes('read hidden'),'Intentional Unread filter retained');
        click('[data-do=filter-All]');ok(shown.includes(next)&&next.read,'Approved message appears, still read');
        select(key(next));click('[data-do=mailMore]');
        ok(!!document.querySelector('#pop [data-decision=pending]'),'Review again available from email');
        $('pop').hidden=true;
        shared=[{...event,ms:1234567890000,id:'1'.repeat(32),decision:'declined'}];
        await syncDomains();
        ok(!shown.includes(next)&&domainGate.status(state,next)==='declined','Remote decline re-evaluates visible list');
        offline=true;transportOffline=true;
        await applyDomain(event.host,'pending');await settle();
        const local=state.domainReview.records[event.host];
        ok(local.decision==='pending'&&syncCalls===3&&domainSyncError==='network','Offline choice saved and immediate sync reports the failure');
        transportOffline=false;
        shared=[{...event,ms:local.ms-1,id:'2'.repeat(32)}];
        // QA windows may be behind another app. Model an online foreground
        // event explicitly, then wait for both asynchronous requests to settle.
        Object.defineProperty(document,'hidden',{configurable:true,value:false});
        try { window.dispatchEvent(new Event('online')) }
        finally { delete document.hidden }
        for(let i=0;i<20&&(offline||syncCalls<4||domainSyncing||syncing);i++)await settle();
        ok(!offline&&syncCalls===4&&domainGate.status(state,next)==='pending','Reconnect retries without resurrecting older allow');
        transportOffline=true;
        await syncDomains();ok(!domainSyncError&&!offline,'First sender failure stays quiet');
        await syncDomains();ok(!domainSyncError&&!offline,'Second sender failure stays quiet');
        await syncDomains();
        ok(!offline&&!domainSyncError&&domainFailures===3,'Repeated background sender failures keep the Inbox online');
        settings();click('[data-do=manageDomains]');
        ok($('overlay').textContent.includes('retry automatically'),'Background failures are visible in the sender manager');
        transportOffline=false;
        click('#overlay [data-do=retryDomainSync]');await settle();
        ok(!domainSyncError&&!offline&&domainFailures===0&&syncCalls===8,'Retry clears the separate sender sync warning');
        closeDialog(true);
        connected=false;resetDomainSession();api=saveAPI;
        navigate('Review');$('toast').hidden=true;
        return 'Sender review, cross-device changes, read filters, offline retry and local persistence passed';
        """#
        web.callAsyncJavaScript(tests,arguments:[:],in:nil,in:.page){result in
            switch result {
            case .failure(let error): print((error as NSError).userInfo);exit(1)
            case .success(let answer):print(answer);self.capture("review"){self.testArchiveSearch()}
            }
        }
    }
    func testArchiveSearch() {
        let tests=#"""
        const ok=(x,label)=>{if(!x)throw Error(label)};
        const delay=ms=>new Promise(r=>setTimeout(r,ms));
        const until=async(condition,label)=>{
          for(let i=0;i<60;++i){if(condition())return;await delay(50)}
          throw Error(label);
        };
        const input=value=>{$('search').value=value;$('search').dispatchEvent(new Event('input'))};
        const native=api, calls=[], saved=state.rows.slice();
        const archived={...state.rows[0],box:'Archive',uid:807,valid:'81',id:'archive-only',
          name:'Jo Samples',fromAddr:'jo@sample.test',subject:'Old reservation',files:[],read:true,
          body:'The meeting was held at Orchard Road.',partial:false,links:[]};
        let release;
        api=async(op,p)=>{
          if(op==='page'&&p.query){
            calls.push([p.box,p.query]);
            if(p.query==='obsolete')await new Promise(done=>{release=done});
            return {rows:[archived],matched:1,more:false,valid:'81'};
          }
          if(op==='page')return {rows:saved,matched:saved.length,more:false,valid:'56'};
          if(op==='save')return true;
          if(op==='domainSync')return {records:[]};
          throw Error('Unexpected operation during search '+op);
        };
        navigate('Inbox');connected=true;liveMailReady=true;offline=false;
        const priorFolder=box;
        input('orch');input('orchard road');
        await until(()=>current()?.uid===807,'iCloud Archive did not fill a miss');
        ok(calls.length===1&&calls[0][0]==='Archive'&&calls[0][1]==='orchard road','Archive query must be debounced');
        ok(box===priorFolder&&current().box==='Archive'&&current().read,'Wrong folder or read state');
        ok($('reader').textContent.includes('Orchard Road'),'Older Archive result must open in reader');
        ok(!state.rows.some(m=>m.id===archived.id),'Search modified the saved mailbox');
        input('obsolete');
        await until(()=>!!release,'Second search did not start');
        input('');release();await delay(150);
        ok(!query()&&!shown.some(m=>m.uid===807)&&!searchRows().length,'Clearing search must discard late mail');
        connected=false;resetDomainSession();api=native;navigate('Review');
        return 'Archive fallback, read result, reader, debouncing and stale response checks passed';
        """#
        web.callAsyncJavaScript(tests,arguments:[:],in:nil,in:.page){result in
            switch result {
            case .failure(let error): print((error as NSError).userInfo);exit(1)
            case .success(let answer): print(answer);self.testZero()
            }
        }
    }
    func testZero(){
        let tests=#"""
        const ok=(c,why)=>{if(!c)throw Error(why)};
        const message=state.rows.find(m=>domainGate.status(state,m)==='allowed');
        const page=rows=>({rows,matched:rows.length,more:false,valid:'56'});
        navigate('Inbox');connected=true;offline=false;filter='Attachments';render();
        ok(!shown.length&&!inboxGoal(),'Empty filter does not show zero');
        filter='All';$('search').value='absent';render();ok(!inboxGoal(),'Search does not show zero');$('search').value='';
        integrate('Inbox',{...page([]),more:true,matched:100});render();ok(!inboxGoal(),'Older pages remain');
        const held={...message,id:'pending-zero',uid:100,fromAddr:'new@hold-for-review.test'};
        integrate('Inbox',page([held]));render();
        ok(inboxGoal()&&document.querySelector('.zero-review').textContent.includes('1 new domain'),'Review count stays visible');
        integrate('Inbox',page([]));render();ok(inboxGoal(),'Clear after sync');
        ok(artwork.length===2,'Two Buddha Mail illustrations');
        for(const index of [2,-1,'constructor',null]) {
          state.zeroArt={index,clear:true};render();
          ok([0,1].includes(state.zeroArt.index),'Legacy image index reset');
          ok(document.querySelector('.zero-art').getAttribute('src')===artwork[state.zeroArt.index][0],'New illustration selected');
        }
        ok(document.querySelector('.inbox-zero h2').textContent==='Inbox zero. Inner peace.','Buddha Mail tagline');
        const first=state.zeroArt.index;
        busy=true;render();ok(!inboxGoal(),'Pending changes do not count');busy=false;
        for(let i=0;i<10;i++){
          integrate('Inbox',page([]));render();ok(first===state.zeroArt.index,'Image stable on refresh')
        }
        offline=true;render();ok(!document.querySelector('.zero-art'),'No celebration while offline');offline=false;
        for(let i=0;i<20;i++){
          const old=state.zeroArt.index;
          integrate('Inbox',page([message]));render();ok(!inboxGoal(),'Real mail removes zero');
          integrate('Inbox',page([]));render();
          ok(inboxGoal()&&old!==state.zeroArt.index,'No immediate repetition');
        }
        for(const [name] of artwork){const img=new Image();img.src=name;await img.decode();ok(img.naturalWidth>1000,'Local artwork '+name)}
        const original=api;
        api=async(action,p)=>{
          if(action==='batch'&&p.op==='snooze')return {results:[{ok:true,snoozeKeyword:'$LumenSnooze-v1-123-'+p.items[0].wake}]};
          return original(action,p);
        };
        const last={...message,uid:12,valid:'56'};
        integrate('Inbox',page([last]));render();await later(current(),1);
        ok(!busy&&!!document.querySelector('.zero-art'),'Snoozing the last message immediately shows zero');
        api=original;integrate('Inbox',page([]));state.zeroArt={index:0,clear:true};render();$('toast').hidden=true;
        await document.querySelector('.zero-art').decode();
        return 'Inbox Zero eligibility, two bundled illustrations, legacy preferences and rotation passed';
        """#
        web.callAsyncJavaScript(tests,arguments:[:],in:nil,in:.page){result in
            switch result {
            case .failure(let error): print((error as NSError).userInfo);exit(1)
            case .success(let answer):print(answer);self.capture("zero"){self.captureTea()}
            }
        }
    }
    func captureTea() {
        let script=#"""
        state.zeroArt={index:1,clear:true};render();
        await document.querySelector('.zero-art').decode();
        """#
        web.callAsyncJavaScript(script,arguments:[:],in:nil,in:.page){result in
            if case .failure(let error)=result {print(error);exit(1)}
            self.capture("zero-tea"){self.testFormattedMail()}
        }
    }
    func testFormattedMail() {
        window.setContentSize(NSSize(width:960,height:700))
        let canary=ProcessInfo.processInfo.environment["LUMEN_QA_CANARY"] ?? "http://127.0.0.1:9/fixture.png"
        let tests=#"""
        const ok=(c,why)=>{if(!c)throw Error(why)};
        const pause=()=>new Promise(resolve=>setTimeout(resolve,50));
        const wait=async(test,why)=>{const until=performance.now()+4500;do{if(test())return;await pause()}while(performance.now()<until);throw Error(why)};
        const hit=op=>{const button=document.querySelector('[data-do="'+op+'"]');ok(button,op);button.click()};
        const sample={fromAddr:'reader@formatted.test',name:'Synthetic sender',subject:'Synthetic receipt',box:'Archive',valid:'56',date:Date.now(),to:[],cc:[],files:[],links:[]};
        const m={...sample,uid:501,id:'formatted-fixture',read:false,flagged:false,partial:true,htmlAvailable:true,body:'Synthetic plain text'};
        const other={...sample,uid:502,id:'plain-fixture',read:true,partial:false,htmlAvailable:false,body:'Separate plain message'};
        const png='data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGN4mm4EAAOzAX84CMP0AAAAAElFTkSuQmCC';
        const calls=[];
        api=async(action,params)=>{
          calls.push(action);
          if(action==='open')return {...m,partial:false,read:true,flagged:true,rich:{
            body:'<table width="640"><tr><td class="receipt">Synthetic formatted receipt</td><td>12 GBP</td></tr></table><a href="#" data-mail-link="https://example.org/">Receipt</a><img data-mail-cid="0" alt="Logo"><img data-mail-image="0" alt="Remote image">',
            css:'.receipt{color:rgb(12,34,56)}',remote:['https://example.invalid/photo.png'],embedded:[png]
          }};
          if(action==='save'){ok(!params.state.rows.some(row=>'rich' in row),'Saved rows contain no HTML');return true}
          if(action==='mailImages')return [png];
          throw Error('Unexpected bridge request '+action)
        };
        connected=false;offline=false;busy=false;box='Archive';filter='All';
        const senderHost=domainGate.domain(m);
        state.domainReview.known[senderHost]=true;
        state.rows=[m,other];selected=key(m);connected=true;liveMailReady=true;render();
        const frame=()=>$('mail-content');
        const doc=()=>frame()?.contentDocument;
        const image=()=>doc()?.querySelector('[data-mail-image]');
        const ready=()=>doc()?.querySelector('.receipt')&&parseFloat(frame().style.height)>10;
        await wait(ready,'Formatted frame did not load');
        ok(frame().getAttribute('sandbox')==='allow-same-origin','Frame sandbox');
        const widths=[frame().clientWidth,doc().documentElement.clientWidth,doc().querySelector('table').getBoundingClientRect().width,$('reader').clientWidth];
        ok(widths[0]<640&&widths[2]<=widths[0],'Narrow receipt table '+widths);
        ok(doc().defaultView.getComputedStyle(doc().querySelector('.receipt')).color==='rgb(12, 34, 56)','Message stylesheet');
        ok(!image().hasAttribute('src')&&!calls.includes('mailImages'),'Familiar sender never loads remote images automatically');
        await wait(()=>doc().querySelector('[data-mail-cid]').naturalWidth===1,'Embedded CID data image');
        const external=doc().createElement('img');
        doc().body.append(external);
        external.src=canary;
        await wait(()=>external.complete,'External image must finish without loading');
        ok(external.naturalWidth===0,'Frame CSP must block arbitrary remote image sources');
        doc().querySelector('a').click();
        ok(!calls.includes('link'),'Synthetic link clicks cannot open a browser');
        ok(!m.read&&!m.flagged,'Full fetch preserved flags');
        hit('mailFormat');
        ok(!frame()&&document.querySelector('.message').textContent.includes('Synthetic plain text'),'Plain text toggle');
        hit('mailFormat');await wait(ready,'Restore formatted body');
        hit('mailImages');
        await wait(()=>image()?.src?.startsWith('data:image/png'),'Per-message opt-in image');
        select(key(other));
        ok(!frame()&&document.querySelector('.message').textContent==='Separate plain message','Plain-only message');
        select(key(m));await wait(ready,'Return to formatted message');
        ok(!image().hasAttribute('src')&&calls.filter(op=>op==='mailImages').length===1,'Selection resets remote image permission');
        domainGate.decide(state,senderHost,'allowed');render();
        await wait(()=>image()?.src?.startsWith('data:image/png'),'Approved sender images load automatically');
        ok(calls.filter(op=>op==='mailImages').length===2,'Domain approval refreshes the open message and fetches existing images');
        offline=true;render();
        await wait(()=>image()&&!image().hasAttribute('src'),'Offline Archive clears remote images');
        ok(calls.filter(op=>op==='mailImages').length===2,'Approved Archive makes no offline request');
        offline=false;domainGate.decide(state,senderHost,'declined');render();
        await wait(()=>image()&&!image().hasAttribute('src'),'Declining a sender prevents previously approved remote images');
        ok(!document.querySelector('[data-do="mailImages"]'),'Declined sender cannot manually load remote images');
        let pageCalls=0;
        api=async(action)=>{if(action==='page')pageCalls++;throw Error('Mock refresh failure')};
        for(const code of ['auth-rejected','password-expired','imap-throttled']){
            applyConnectionFailure({connectionFailure:code,phase:'login',message:'Synthetic sign-in result'});
            ok($('account').textContent.includes(connectionLabels[code]),'Persistent sign-in status '+code);
            await sync('Inbox','',true);
            await sync('Inbox','refresh');
        }
        ok(pageCalls===0,'Definitive sign-in failures suppress repeated requests');
        for(const code of ['imap-session-lost','imap-unavailable','imap-connect-failed','imap-protocol-error']){
            applyConnectionFailure({connectionFailure:code,phase:'connect',message:'Synthetic network result'});
            ok($('account').textContent.includes(connectionLabels[code]),'Persistent refresh status '+code);
            await sync('Inbox','',true);
        }
        ok(pageCalls===0,'Transient failures suppress automatic retries');
        await sync('Inbox','refresh');
        ok(pageCalls===1,'Transient failure allows a deliberate refresh');
        usernameMode='full';
        applyConnectionFailure({connectionFailure:'auth-rejected',phase:'login',message:'Synthetic sign-in result'});
        account();
        ok(document.querySelector('[data-do=tryUsername]').textContent==='Try short username','Alternate username action');
        const attempts=[];
        api=async(action,params)=>{
            if(action==='save'){
                ok(!('usernameMode' in params.state),'Username preference stays outside the mailbox cache');
                return true
            }
            if(action==='domainSync')return {records:params.records};
            attempts.push([action,params.mode]);
            return {rows:[other],valid:'56',more:false,usernameMode:'short'}
        };
        hit('tryUsername');
        await wait(()=>usernameMode==='short','Successful short choice became the preferred mode');
        ok(JSON.stringify(attempts)==='[["tryUsername","short"]]','Exactly one explicitly selected short attempt');
        await sync('Inbox','refresh');
        ok(attempts.length===2&&attempts[1][0]==='page','Regular refresh uses stored mode through the standard page route');
        applyConnectionFailure({connectionFailure:'imap-throttled',phase:'login',message:'Synthetic limit'});
        account();
        ok(!document.querySelector('[data-do=tryUsername]'),'Throttling hides the alternate action');
        closeDialog();
        reconnectMode=true;
        state.user='sample@me.com';
        const drafts=state.drafts;
        const localRules=state.rules;
        api=async(action)=>{
            ok(action==='reconnect','Reconnect uses the dedicated native prompt');
            throw Error('Synthetic new credential rejection');
        };
        await login(true);
        ok(state.user==='sample@me.com'&&state.drafts===drafts&&state.rules===localRules,'Failed reconnect keeps the original profile');
        const reconnectCalls=[];
        api=async(action)=>{
            reconnectCalls.push(action);
            if(action==='reconnect')return {
                user:'sample@icloud.com',usernameMode:'full',page:{rows:[other],valid:'56',more:false}
            };
            if(action==='save')return true;
            if(action==='domainSync')return {records:[]};
            throw Error('Unexpected additional request');
        };
        await login(true);
        ok(state.user==='sample@icloud.com'&&state.drafts===drafts&&state.rules===localRules,'Successful alias reconnect preserves drafts and rules');
        ok(JSON.stringify(reconnectCalls)==='["reconnect","save","domainSync"]','Reconnect refreshes mail and syncs the established account');
        return 'Formatted reader, network policy, unread state, IMAP statuses and Mac reconnect passed';
        """#
        web.callAsyncJavaScript(tests,arguments:["canary":canary],in:nil,in:.page){result in
            switch result {
            case .failure(let error): print((error as NSError).userInfo);exit(1)
            case .success(let answer):
                print(answer)
                self.capture("formatted"){
                    if let raw=ProcessInfo.processInfo.environment["LUMEN_QA_POSITIVE"], let url=URL(string:raw) {
                        let config=WKWebViewConfiguration()
                        config.websiteDataStore = .nonPersistent()
                        let browser=WKWebView(frame:self.web.bounds,configuration:config)
                        browser.load(URLRequest(url:url))
                        self.verifyNetworkControl(browser)
                    } else {exit(0)}
                }
            }
        }
    }

    func verifyNetworkControl(_ browser:WKWebView,_ attempts:Int=25) {
        guard attempts>0 else {print("Unrestricted WebKit image control did not load.");exit(1)}
        browser.evaluateJavaScript("document.images[0]?.naturalWidth === 1") {result,_ in
            if result as? Bool == true {print("Unrestricted WebKit image control loaded.");exit(0)}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.2) {
                self.verifyNetworkControl(browser,attempts-1)
            }
        }
    }

}
