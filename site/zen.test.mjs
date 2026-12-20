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
    await page.locator('.zenArt').evaluate(img=>img.decode());
    assert.ok(await page.locator('#overlay [data-do=zenStart]').evaluate(b=>b.scrollHeight<=b.clientHeight+1));
    await page.locator('#overlay [data-do=zenStart]').click();
    assert.equal(await page.locator('aside').isVisible(),false);
    assert.match(await page.locator('#zenBar').innerText(),/1 of 6/);
    await click('zenRemember');
    assert.equal(await page.evaluate(()=>state.zenWork.tasks.length),1);
    await click('zenHint');
    assert.match(await page.locator('#zenStep').inputValue(),/check the cover/);
    await click('zenSaveStep');await click('zenStop');await click('close');
    await click('compose');await page.locator('#to').fill('sam@example.test');
    await page.locator('#body').fill('How is the artwork?');await click('send');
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
    assert.equal(await page.locator('[data-do=zenHome]').count(),0);
    assert.equal(await page.evaluate(()=>state.zenWork.tasks.length),2);
    await click('zenToggle');await click('zenFocus');await click('zenDone');await click('undoMove');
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
} finally { await browser.close() }
