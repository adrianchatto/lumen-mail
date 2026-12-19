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
        return ["user":"demo@example.org","rows":rows]
    }
    func startTests() {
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
        DispatchQueue.main.asyncAfter(deadline:.now()+18) {print("QA timed out");exit(1)}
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
        const swipe=async(dx,dy=0,phase='end')=>{start();trackpad('move',dx,dy);trackpad(phase);await Promise.resolve()};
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
        mouse('pointerdown',100);mouse('pointerup',228);ok(!isPin(current()),'Mouse drag unpins');
        hit('settings');hit('resetSwipes');hit('applySettings');await new Promise(done=>setTimeout(done,100));
        ok(preference('left')==='archive'&&preference('right')==='trash','Restore defaults');
        const mailbox=state.rows,transport=api,moves=[];
        api=async(a,p)=>{if(a==='move'){moves.push(p);return {ok:true}}return transport(a,p)};
        state.rows=mailbox.map((m,i)=>({...m,uid:i+55,valid:'test'}));connected=true;render();
        await swipe(-120);await swipe(115);
        ok(moves.length===2&&moves[0].target==='Archive'&&moves[0].uid===55&&moves[1].target==='Trash'&&moves[1].uid===56&&shown.length===5,'Directional moves');
        api=transport;connected=false;state.rows=mailbox;render();$('toast').hidden=true;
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
                    self.window.setContentSize(NSSize(width:958,height:630))
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {
                        self.capture("reply"){
                            self.web.evaluateJavaScript("finish();compose();editorSize(true)") {_,_ in self.capture("compose"){
                                self.web.evaluateJavaScript("finish();settings()"){_,_ in self.capture("settings"){
                                    self.web.evaluateJavaScript("$('overlay').hidden=true; startSwipe(document.querySelector('.row'),'pad');updateSwipe(-115,0,'pad')"){_,_ in
                                        DispatchQueue.main.asyncAfter(deadline:.now()+0.25){self.capture("swipe"){exit(0)}}
                                    }
                                }}
                            }}
                        }
                    }
                }
            }
        }
    }
}
