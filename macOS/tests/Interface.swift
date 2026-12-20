import Cocoa
import WebKit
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
    func startTests() {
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
            if (result as? Bool)==true { self.capture("inbox"){ self.runTests() } }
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
    func runTests(){
        let js=#"""
        const ok=(cond,label)=>{if(!cond)throw new Error(label);};
        const hit=op=>document.querySelector('[data-do="'+op+'"]').click();
        ok(loaded&&shown.length===7,'Boot');ok(document.querySelectorAll('.group').length===3,'Smart groups');
        hit('all');ok(!state.smart,'All mail');hit('smart');hit('filter');hit('filter-Unread');ok(shown.length===4,'Unread filter');hit('filter-All');
        hit('pin');ok(isPin(current()),'Pin');hit('nav-Pins');ok(shown.length===1,'Pinned view');hit('nav-Inbox');hit('pin');
        hit('snooze');hit('later-1');ok(shown.length===6,'Snooze');hit('nav-Snoozed');hit('snooze');hit('nav-Inbox');
        hit('archive');ok(!$('overlay').hidden&&shown.length===7,'Disconnected archive blocked');hit('close');
        $('search').value='Marcus';$('search').dispatchEvent(new Event('input'));ok(shown.length===1&&current().name==='Marcus Tan','Search');hit('nav-Inbox');
        const start=()=>{const r=document.querySelector('.row').getBoundingClientRect();trackpad('begin',r.left+67,r.top+32)};
        const swipe=async(dx,dy=0,phase='end')=>{start();trackpad('move',dx,dy);trackpad(phase);await new Promise(done=>setTimeout(done,300))};
        ok(preference('left')==='archive'&&preference('right')==='trash','Default swipes');
        await swipe(-120);ok(!$('overlay').hidden&&shown.length===7,'Offline action gated');hit('close');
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
        ok(preference('left')==='archive'&&preference('right')==='trash','Restore defaults');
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
        moves.length=0;await swipe(-120);await swipe(115);await flushMoves();
        ok(moves.length===2&&moves[0].target==='Archive'&&moves[0].markRead&&moves[0].items[0].uid===55&&moves[1].target==='Trash'&&!moves[1].markRead&&moves[1].items[0].uid===56&&shown.length===5,'Directional moves');
        failSecond=true;const survivors=shown.slice(0,2);
        await performMail(survivors,'archive');await flushMoves();
        ok(shown.length===4&&!shown.includes(survivors[0])&&shown.includes(survivors[1]),'Partial failure rollback');
        hit('Tasks');await new Promise(done=>setTimeout(done,60));ok($('organizer').textContent.includes('Offline reminder'),'Reminders view');
        hit('Notes');await new Promise(done=>setTimeout(done,60));ok($('organizer').textContent.includes('Plan'),'Notes view');const orgClick=op=>document.querySelector('[data-org="'+op+'"]').click();
        const tick=()=>new Promise(done=>setTimeout(done,45));
        orgClick('edit');await tick();ok(document.querySelector('.orgOriginal').innerText.includes('Line 2')&&!document.querySelector('.orgOriginal img'),'Plain text note');
        document.querySelector('.orgForm textarea').value='New line';document.querySelector('.orgSave').click();await tick();
        ok(orgWrites.at(-1)?.op==='note.update'&&orgWrites.at(-1).append==='New line','Append note');
        hit('Mail');hit('mailMore');hit('createTask');await tick();
        const taskForm=document.querySelector('.orgForm');
        ok(!taskForm.hidden&&taskForm.elements.title.value===current().subject,'Reminder linked from email');
        taskForm.elements.due.value='2028-01-03T11:45';taskForm.querySelector('.orgSave').click();await tick();
        ok(orgWrites.at(-1)?.op==='task.create'&&orgWrites.at(-1).due.endsWith(':00Z')&&orgWrites.at(-1).context.includes(current().fromAddr),'Reminder with due date and source');
        orgClick('edit');document.querySelector('.orgForm input').value='Updated';document.querySelector('.orgSave').click();await tick();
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
        hit('replyAll');ok($('to').value==='person0@example.org'&&$('cc').value==='test@example.org'&&$('subject').value.startsWith('Re: '),'Reply all');
        ok($('reader').hidden&&$('composer').clientHeight===innerHeight&&!document.body.classList.contains('wide'),'Full pane reply');
        ok(outgoingBody(draftData()).includes('Thursday morning'),'Includes quoted reply');hit('quoteToggle');ok(!$('quotedText').hidden,'View original');
        $('includeQuote').checked=false;ok(!outgoingBody(draftData()).includes('Thursday morning'),'Exclude quote');
        $('body').value='Looking forward to it!';hit('closeDraft');hit('nav-Drafts');ok(shown.length===1,'Draft saved');hit('edit');ok($('body').value==='Looking forward to it!','Reopen');
        hit('discard');document.querySelector('[data-do^="discardYes-"]').click();ok(state.drafts.length===0,'Discard');
        hit('nav-Inbox');hit('compose');ok(!$('composer').hidden&&$('to').value==='','New message');ok(document.body.classList.contains('wide')&&$('composer').offsetWidth>innerWidth*.75,'Expanded compose');hit('closeDraft');hit('forward');ok(outgoingBody(draftData()).includes('Forwarded message'),'Forward');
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
                                    self.web.evaluateJavaScript("$('overlay').hidden=true; startSwipe(document.querySelector('.row'),'pad');updateSwipe(-115,0,'pad')"){_,_ in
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
        click('[data-domain="studio-mail.test"][data-decision=allowed]');await settle();
        ok(shown.length===1&&current()===c,'One decision covers held mail from both senders');
        click('[data-decision=declined]');await settle();
        ok(shown.length===0&&state.rows.length===4,'Decline keeps mail recoverable');
        navigate('Declined');ok(current()===c,'Declined view');
        click('.sender-review [data-decision=allowed]');await settle();ok(!shown.length,'Allow again');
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
        await settle();return 'Domain review, undo and local persistence passed';
        """#
        web.callAsyncJavaScript(tests,arguments:[:],in:nil,in:.page){result in
            switch result {
            case .failure(let error): print((error as NSError).userInfo);exit(1)
            case .success(let answer):print(answer);self.capture("review"){self.testZero()}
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
        await document.querySelector('.zero-art').decode();
        return 'Inbox Zero eligibility, three bundled images and rotation passed';
        """#
        web.callAsyncJavaScript(tests,arguments:[:],in:nil,in:.page){result in
            switch result {
            case .failure(let error): print((error as NSError).userInfo);exit(1)
            case .success(let answer):print(answer);self.capture("zero"){exit(0)}
            }
        }
    }
}
