// Synthetic mailbox. No live credentials or network calls.
import {chromium} from 'playwright-core';
import assert from 'node:assert/strict';
const browser=await chromium.launch({channel:'chrome',headless:true});
try {
  const page=await browser.newPage({viewport:{width:1260,height:800}});
  page.setDefaultTimeout(5000);
  const errors=[];
  page.on('pageerror',e=>errors.push(e.message));
  await page.addInitScript(()=>{
    window.calls=[];
    const rows=[6,5,4,3,2,1].map(uid=>({
      uid,id:'message-'+uid,mid:'<'+uid+'@example.test>',valid:'17',box:'Inbox',name:'Maya',
      fromAddr:'maya@example.test',subject:'Print proof '+uid,body:'Please check the cover before Friday.',
      date:Date.now()-uid*60000,read:false,flagged:false,to:['sample@example.test'],cc:[],links:[],files:[],htmlAvailable:false
    }));
    window.webkit={messageHandlers:{lumen:{postMessage:async request=>{
      window.calls.push(request);
      if(request.action==='boot')return {user:'sample@example.test',rows,connected:true};
      if(request.action==='page')return {rows,matched:rows.length,more:false,valid:'17',cursor:1};
      if(request.action==='domainSync')return {records:request.records};
      if(request.action==='zenPreferences')return {preferences:request.value};
      if(request.action==='zenHint')return '';
      if(request.action==='send')return {ok:true,sentID:'<out@example.test>'};
      if(request.action==='batch')return {results:request.items.map(()=>({ok:true}))};
      if(request.action==='pinnedFiles')return [];
      return true;
    }}}};
  });
  await page.goto(new URL('../macOS/ui/index.html',import.meta.url).href);
  const click=op=>page.locator('[data-do="'+op+'"]:visible').first().click();
  try {
    await page.waitForFunction(()=>typeof loaded!=='undefined' && loaded && !syncing);
    assert.equal(await page.locator('#zenToggle').getAttribute('aria-pressed'),'false');
    await click('settings'); await page.locator('#experience1').check();await click('applySettings');
    await page.locator('[data-do="zenHome"]').waitFor();
    await click('zenHome');
    assert.equal(await page.locator('[data-do=zenToday]').count(),3);
    const suggestionId=await page.evaluate(()=>zen.today()[0].id);
    await click('zenDismissSuggestion');
    assert.equal(await page.evaluate(id=>!!state.zenWork.dismissed?.[id],suggestionId),true,'A suggested priority can be dismissed');
    await page.locator('#overlay [data-do=zenFocus]').waitFor();
    assert.equal(await page.locator('body').evaluate(el=>el.classList.contains('zenFocus')),false,'Opening My day must not start focus automatically');
    await page.locator('#overlay [data-do=zenFocus]').click();
    assert.equal(await page.locator('body').evaluate(el=>el.classList.contains('zenFocus')),true,'Focus starts only after choosing One at a time');
    assert.equal(await page.locator('aside').isVisible(),false);
    assert.match(await page.locator('#zenBar').innerText(),/1 of 6/);
    await click('zenRemember');
    assert.equal(await page.evaluate(()=>state.zenWork.tasks.length),1);
    await click('zenHint');
    assert.match(await page.locator('#zenStep').inputValue(),/check the cover/);
    await click('zenSaveStep');await click('zenStop');await click('close');
    await click('compose');await page.locator('#to').fill('sam@example.test');
    await page.locator('#body').fill('How is the artwork?');
    assert.equal(await page.locator('#zenTrack').isChecked(),false,'Follow-up tracking starts unchecked');
    await page.locator('#zenTrack').check();
    await click('send');
    await page.waitForFunction(()=>!editing);
    assert.equal(await page.evaluate(()=>state.zenWork.waiting.length),1);
    const result=await page.evaluate(()=>{
       const m={...state.rows[0],id:'new-mail',uid:70,replyIDs:['<out@example.test>']};
       zen.ingest({rows:[m]},true);
       const held=zen.held(m);
       state.zenWork.vip=[m.fromAddr];
       const vip=zen.held(m);
       return [held,vip,state.zenWork.waiting.length,zen.serialize(zen.config())];
    });
    assert.deepEqual(result.slice(0,3),[true,false,0]);
    assert.match(result[3],/^1-[0-9]{13}-111111111111-3-30$/);
    await click('zenToggle');
    assert.match(await page.locator('#overlay').innerText(),/Turn off Zen Mode\?/,'Turning off Zen Mode asks for confirmation');
    assert.equal(await page.locator('#zenToggle').getAttribute('aria-pressed'),'true','Zen stays enabled until confirmed');
    await click('zenDisable');
    assert.equal(await page.locator('[data-do=zenHome]').count(),0);
    assert.equal(await page.evaluate(()=>state.zenWork.tasks.length),2);
    await click('zenToggle');
    assert.match(await page.locator('#overlay').innerText(),/Turn on Zen Mode\?/,'Turning on Zen Mode asks for confirmation');
    await click('zenEnable');
    await click('zenFocus');await click('zenDone');await click('undoMove');
    assert.equal(await page.evaluate(()=>state.zenWork.tasks.length),2);
    await page.keyboard.press('Escape');
    assert.equal(await page.locator('aside').isVisible(),true);
    await click('compose');
    await page.locator('#subject').fill('Save a draft for tomorrow');
    await page.locator('#body').fill('Half a reply');
    await page.locator('#zenTrack').uncheck();
    await page.evaluate(()=>finish());
    await click('zenHome');
    await click('zenDraft');
    assert.equal(await page.locator('#composer').isVisible(),true,'My day must reopen the draft');
    assert.equal(await page.locator('#body').inputValue(),'Half a reply');
    assert.equal(await page.locator('#zenTrack').isChecked(),false);
    assert.equal(await page.evaluate(()=>state.drafts.length),1);
    assert.deepEqual(errors,[]);
    console.log('PASS Classic, Zen, focus, next steps, follow-ups, batching, VIPs, persistence, Undo and resuming a draft');
  } catch (error) {
    console.error(errors,(await page.locator('body').innerText()).slice(0,1100));
    throw error;
  }
  await checkQuietReview(browser);
} finally { await browser.close() }

async function checkQuietReview(browser){
  const page=await browser.newPage({viewport:{width:980,height:720}});
  page.setDefaultTimeout(5000);
  const errors=[];
  page.on('pageerror',e=>errors.push(e.message));
  // Keep the test away from a scheduled batch boundary.
  await page.clock.setFixedTime(new Date('2026-12-20T09:04:00Z'));
  await page.addInitScript(()=>{
    window.incoming=[];
    window.remote=[];
    window.rounds=0;
    window.webkit={messageHandlers:{lumen:{postMessage:async request=>{
      if(request.action==='boot')return {
        user:'example@icloud.com',connected:true,rows:[],smart:false,zen:{enabled:true},
        domainReview:{seeded:true,seededInbox:true,cursor:{uid:10,valid:'17'},
          decisions:{'declined.test':'declined'},known:{'batch.test':true}}
      };
      if(request.action==='page')return {rows:structuredClone(window.incoming),matched:window.incoming.length,more:false,valid:'17',cursor:11};
      if(request.action==='domainSync'){window.rounds++;return {records:window.remote}}
      if(request.action==='save')return true;
      throw new Error('Unexpected sample request: '+request.action);
    }}}};
  });
  await page.goto(new URL('../macOS/ui/index.html',import.meta.url).href);
  const idle=()=>page.waitForFunction(()=>window.rounds>0&&!syncing&&!domainSyncing&&!domainSaving);
  const refresh=async (arrivals,records)=>{
    await idle();
    const previous=await page.evaluate(({arrivals,records})=>{
      for(const [uid,host,snoozed] of arrivals){
        window.incoming.push({uid,id:'mail-'+uid,mid:'<'+uid+'@example.test>',valid:'17',box:'Inbox',
          name:'Sample sender',fromAddr:'sender@'+host,subject:'Message '+uid,body:'Sample text',
          date:Date.now()+uid,read:true,flagged:false,to:['example@icloud.com'],cc:[],links:[],files:[],
          snoozeKeyword:snoozed?'$LumenSnooze-v1-1-'+(Math.floor(Date.now()/1000)+3600):''});
      }
      if(records)window.remote=records;
      const before=window.rounds;
      window.dispatchEvent(new Event('online'));
      return before;
    },{arrivals,records});
    await page.waitForFunction(before=>window.rounds>before,previous);
    await idle();
  };
  const visible=()=>page.locator('#list .row .sub').allTextContents();
  const held=()=>page.evaluate(()=>state.rows.filter(zen.held).map(m=>m.uid).sort());
  const folder=async name=>{
    const target=page.locator('#folders [data-do=nav-'+name+']');
    if(!await target.isVisible())await page.locator('#folderToggle').click();
    await target.click();await idle();
  };
  const inbox=()=>folder('Inbox');
  await refresh([[11,'new.test'],[12,'declined.test'],[13,'batch.test',true]]);
  assert.deepEqual(await held(),[],'Pending, declined and snoozed mail are not quiet-delivery items');
  assert.equal(await page.locator('#reader .zero-review').isVisible(),true);
  assert.equal(await page.locator('#folders [data-do=nav-Review] small').innerText(),'1');
  await page.locator('#reader .zero-review').click();await idle();
  assert.deepEqual(await visible(),['Message 11']);
  await inbox();
  await refresh([[14,'batch.test']]);
  assert.deepEqual(await held(),[14]);
  await page.locator('#filter').click();
  await page.locator('[data-do=filter-Unread]').click();
  assert.doesNotMatch(await page.locator('#notice').innerText(),/read hidden|Show all/);
  assert.equal(await page.locator('#reader [data-do=zenRelease]').count(),0);
  await refresh([],[{host:'new.test',decision:'allowed',ms:1,id:'0'.repeat(32)}]);
  assert.deepEqual(await held(),[14]);
  assert.deepEqual(await visible(),[]);
  assert.match(await page.locator('#notice').innerText(),/Unread only · 1 read hidden/);
  await page.locator('#notice').getByText('Show all').click();
  assert.deepEqual(await visible(),['Message 11']);
  await refresh([[15,'new.test'],[16,'local.test']]);
  assert.deepEqual(await held(),[14,15],'Repeated approvals leave later mail in its batch');
  await folder('Review');
  await page.locator('#reader [data-domain="local.test"][data-decision="allowed"]').click();
  assert.match(await page.locator('#overlay').innerText(),/Allow mail from local\.test\?/,'Allowing a domain requires an explicit confirmation');
  await page.locator('#overlay [data-do=confirmDomain]').click();await idle();
  await inbox();
  assert.deepEqual(await visible(),['Message 16','Message 11'],'Local approval releases its held message');
  assert.deepEqual(await held(),[14,15]);
  assert.deepEqual(errors,[]);
  console.log('PASS Inbox Zero review, quiet delivery, local and synced approvals, read filters, snoozes and future batches');
}
