'use strict';

const assert=require('node:assert/strict');
const {execFileSync}=require('node:child_process');
const {mkdirSync,mkdtempSync,rmSync}=require('node:fs');
const {tmpdir}=require('node:os');
const {join,resolve}=require('node:path');
const {pathToFileURL}=require('node:url');
const {test}=require('node:test');

// Supply Chromium and Playwright Core to run against both real UI variants.
// BUDDHA_TEST_SCREENSHOTS optionally saves images of the fictional mailbox.
const chrome=process.env.BUDDHA_TEST_BROWSER;
const playwright=process.env.BUDDHA_TEST_PLAYWRIGHT;
const screenshots=process.env.BUDDHA_TEST_SCREENSHOTS;
const repo=resolve(__dirname,'../..');

function installFixture(portable){
 const user='sam@icloud.com';
 const boxes=['Inbox','Archive','Drafts','Sent','Trash','Projects'];
 let rows=[
  ['Freya Wilson','Design review on Thursday','Hi Sam,\n\nThe revised layouts are ready. Can we walk through them on Thursday morning?\n\nFreya','Inbox'],
  ['Marcus Tan','Weekend in Cornwall','Sunday sounds great. Let’s meet at the station.','Inbox'],
  ['Rail Club','Your tickets are ready · receipt','Download your tickets before boarding.','Inbox'],
  ['Field Notes','December newsletter','New routes and the best views this winter.','Inbox'],
  ['Kai Smith','Custom-folder example','The project notes live here.','Projects']
 ].map(([name,subject,body,box],i)=>({
  name,subject,body,box,fromAddr:'sender'+i+'@example.test',to:[user],cc:[],id:'fixture'+i,
  uid:i+1,valid:'v1',mid:'m'+i,read:i%2===1,date:Date.now()-i*4800000,files:[],links:[]
 }));
 window.fixture={requests:[],batches:[],sent:[],failSave:false,nativeMenu:null,
  organizerRequests:[],organizerWrites:[],organizerAccess:{task:true,note:true}};
 function respond(request){
  window.fixture.requests.push(request.action);
  if(request.action==='boot')return {connected:true,rows,user,boxes};
  if(request.action==='domainSync')return {records:[]};
  if(request.action==='open')return rows.find(message=>message.uid===request.uid);
  if(request.action==='pinnedFiles')return [];
  if(request.action==='mailMenu'){window.fixture.nativeMenu=request;return true}
  if(request.action==='organizer'){
   const [service,op]=request.op.split('.');
   window.fixture.organizerRequests.push(request);
   if(['settings','open'].includes(op))return {ok:true};
   if(!window.fixture.organizerAccess[service])return {failure:'permission',message:'Allow access in System Settings, then Retry access.'};
   if(op==='lists')return [
    {id:'shared',title:'Subscribed reminders',writable:false},
    {id:'today',title:'Today',account:'On My Mac',writable:true},
    {id:'work',title:'Work',account:'iCloud',writable:true}
   ];
   if(op==='folders')return [{id:'inbox',title:'On My Mac › Notes'},{id:'projects',title:'iCloud › Projects'}];
   if(op==='list')return {items:[]};
   if(op==='create')window.fixture.organizerWrites.push(request);
   return {ok:true};
  }
  if(request.action==='save'&&window.fixture.failSave)throw Error('Fixture disk error');
  if(request.action==='page'){
   const matching=rows.filter(message=>message.box===request.box&&
    (!request.query||message.subject.toLowerCase().includes(request.query)));
   return {rows:matching,boxes,matched:matching.length,more:false,valid:'v1'};
  }
  if(request.action==='send'){
   window.fixture.sent.push(request);
   return {ok:true,sentID:'sent-'+window.fixture.sent.length};
  }
  if(request.action==='batch'){
   window.fixture.batches.push(request);
   for(const {box,uid} of request.items){
    const message=rows.find(message=>message.box===box&&message.uid===uid);
    if(request.op==='read')message.read=request.on;
    if(request.op==='move')message.box=request.target;
   }
   return {results:request.items.map(()=>({ok:true}))};
  }
  return true;
 }
 if(portable){
  let receive;
  window.chrome={webview:{
   addEventListener:(_name,listener)=>{receive=listener},
   postMessage(packet){
    const {id,request}=JSON.parse(packet);
    queueMicrotask(()=>{
     try{receive({data:{id,result:respond(request)}})}
     catch(error){receive({data:{id,error:error.message}})}
    });
   }
  }};
 }else{
  window.webkit={messageHandlers:{lumen:{postMessage:async request=>structuredClone(respond(request))}}};
 }
}

async function focusAttribute(page,name){
 return page.evaluate(name=>document.activeElement.getAttribute(name),name);
}
async function assertFocus(page,selector){
 await page.waitForFunction(value=>document.activeElement.matches(value),selector);
}

async function takeScreenshot(page,name){
 if(!screenshots)return;
 mkdirSync(screenshots,{recursive:true});
 await page.screenshot({path:join(screenshots,name+'.png')});
}

async function checkContrast(page){
 const ratios=await page.evaluate(()=>{
  function rgb(css){
   const color=document.createElement('span');
   color.style.color=css;document.body.append(color);
   const computed=getComputedStyle(color).color;color.remove();
   return computed.match(/[\d.]+/g).slice(0,3).map(Number);
  }
  function luminance(color){
   const channels=color.map(value=>{
    const unit=value/255;
    return unit<=.04045?unit/12.92:((unit+.055)/1.055)**2.4;
   });
   return .2126*channels[0]+.7152*channels[1]+.0722*channels[2];
  }
  function contrast(a,b){
   const values=[luminance(rgb(a)),luminance(rgb(b))].sort((a,b)=>b-a);
   return (values[0]+.05)/(values[1]+.05);
  }
  const shade=document.documentElement;
  const palette=getComputedStyle(shade);
  const color=name=>palette.getPropertyValue('--'+name).trim();
  return [
   ['sender and selected row',color('ink'),color('selected')],
   ['muted text and sidebar',color('muted'),color('side')],
   ['muted text and selected row',color('muted'),color('selected')],
   ['accent text and selected row',color('blue'),color('selected')],
   ['message text and reader',color('text'),color('bg')],
   ['white Reply text and button','#ffffff',getComputedStyle(document.querySelector('.bar .primary')).backgroundColor]
  ].map(([name,foreground,background])=>[name,contrast(foreground,background)]);
 });
 for(const [name,ratio] of ratios)assert.ok(ratio>=4.5,name+' contrast is '+ratio.toFixed(2));
}

async function swipe(page,row,distance){
 const bounds=await row.boundingBox();
 const x=bounds.x+bounds.width/2;
 const y=bounds.y+bounds.height/2;
 await page.mouse.move(x,y);
 await page.mouse.down();
 await page.mouse.move(x+distance,y,{steps:6});
 await page.mouse.up();
}

async function checkDesktopChoices(page){
 const row=page.getByRole('button',{name:/Freya Wilson, Design review on Thursday/});
 await row.waitFor();
 await page.waitForFunction(()=>liveMailReady);
 const undo=page.locator('#undoBar');
 const trash=page.getByRole('dialog',{name:'Move message to Trash?'});

 await swipe(page,row,112);
 await undo.getByText('Message moved to Archive').waitFor();
 assert.equal(await row.count(),0);
 await undo.getByRole('button',{name:'Undo'}).click();
 await row.waitFor();

 await swipe(page,row,-112);
 await trash.waitFor();
 await assertFocus(page,'#overlay [data-do=close]');
 assert.equal(await page.locator('#list [data-key*="/fixture0/"]').count(),1);
 await page.keyboard.press('Escape');
 await row.waitFor();
 await swipe(page,row,-112);
 await trash.getByRole('button',{name:'Move to Trash',exact:true}).click();
 await undo.getByText('Message moved to Trash').waitFor();
 // A later read update must leave the pending move available for Undo.
 await page.evaluate(()=>performMail([state.rows.find(m=>m.uid===2)],'unread'));
 await undo.getByRole('button',{name:'Undo'}).click();
 await row.waitFor();
 assert.equal(await page.evaluate(()=>window.fixture.batches.some(p=>p.op==='move')),false);

 const settings=page.getByRole('button',{name:'Settings',exact:true});
 await settings.click();
 await page.locator('#swipe-left').selectOption('off');
 await page.getByRole('button',{name:'Done',exact:true}).click();
 await assertFocus(page,'[data-do=settings]');
 await swipe(page,row,-112);
 assert.equal(await trash.count(),0);
 await settings.click();
 await page.getByRole('button',{name:'Reset swipes'}).click();
 assert.equal(await page.locator('#swipe-left').inputValue(),'trash');
 assert.equal(await page.locator('#swipe-right').inputValue(),'archive');
 await page.getByRole('button',{name:'Done',exact:true}).click();

 await row.click();
 const more=page.getByRole('button',{name:'More',exact:true});
 const popup=page.getByRole('group',{name:'Message actions'});
 await more.click();
 assert.match(await popup.innerText(),/remote images.*opened the message.*iCloud Mail/s);
 await popup.getByRole('button',{name:'Allow domain',exact:true}).click();
 const allow=page.getByRole('dialog',{name:'Allow mail from example.test?'});
 await allow.waitFor();
 assert.equal(await page.evaluate(()=>domainGate.choice(state,current())), 'pending');
 await allow.getByRole('button',{name:'Cancel'}).click();
 await more.click();
 await popup.getByRole('button',{name:'Allow domain',exact:true}).click();
 await allow.getByRole('button',{name:'Allow domain',exact:true}).click();
 const undoSender=page.locator('#toast').getByRole('button',{name:'Undo'});
 await undoSender.click();
 await row.waitFor();
 const sender=await page.evaluate(()=>({
  routing:domainGate.status(state,current()), imagePolicy:domainGate.choice(state,current()),
  decision:domainGate.records(state).find(record=>record.host==='example.test')?.decision
 }));
 assert.deepEqual(sender,{routing:'allowed',imagePolicy:'pending',decision:'pending'});

 await more.click();
 await popup.getByRole('button',{name:'Allow domain',exact:true}).click();
 await allow.getByRole('button',{name:'Allow domain',exact:true}).click();
 await more.click();
 await popup.getByRole('button',{name:'Decline domain',exact:true}).click();
 await undoSender.click();
 await allow.waitFor();
 assert.equal(await page.evaluate(()=>domainGate.domains(state,'allowed').length),0);
 await allow.getByRole('button',{name:'Allow domain',exact:true}).click();
 await row.waitFor();

 const turnOn=page.getByRole('button',{name:'Turn on Zen Mode',exact:true});
 await turnOn.click();
 const consent=page.getByRole('dialog',{name:'Turn on Zen Mode?'});
 await consent.waitFor();
 assert.equal(await page.locator('#zenToggle').getAttribute('aria-pressed'),'false');
 await consent.getByRole('button',{name:'Turn on Zen Mode',exact:true}).click();
 const day=page.getByRole('dialog',{name:'My day'});
 await day.waitFor();
 const suggestions=day.getByRole('button',{name:/^Dismiss suggestion/});
 const dismissed=await suggestions.first().getAttribute('aria-label');
 await suggestions.first().click();
 assert.equal(await day.getByRole('button',{name:dismissed,exact:true}).count(),0);
 await day.getByRole('button',{name:'One at a time',exact:true}).click();
 await page.getByRole('button',{name:'End session',exact:true}).click();
 await page.getByRole('dialog',{name:'A moment to pause'}).waitFor();
 await page.keyboard.press('Escape');

 const compose=page.locator('#appHeader [data-do=compose]');
 await compose.click();
 const checkbox=page.getByRole('checkbox',{name:/^Follow up in/});
 assert.equal(await checkbox.isChecked(),false);
 assert.match(await page.locator('#zen-follow-up-details').innerText(),/My day on this device.*open, visible and online/s);
 await page.locator('#to').fill('receiver@example.test');
 await page.locator('#subject').fill('A note');
 await page.locator('#composer [data-do=send]').click();
 await page.waitForFunction(()=>window.fixture.sent.length===1&&!editing);
 assert.equal(await page.evaluate(()=>zen.work().waiting.length),0);
 await compose.click();
 assert.equal(await checkbox.isChecked(),false);
 await checkbox.check();
 await page.locator('#to').fill('receiver@example.test');
 await page.locator('#subject').fill('Track this reply');
 await page.locator('#composer [data-do=send]').click();
 await page.waitForFunction(()=>window.fixture.sent.length===2&&!editing);
 assert.deepEqual(await page.evaluate(()=>zen.work().waiting.map(item=>item.subject)),['Track this reply']);

 await page.getByRole('button',{name:'Turn off Zen Mode',exact:true}).click();
 await page.getByRole('dialog',{name:'Turn off Zen Mode?'}).getByRole('button',{name:'Turn off Zen Mode'}).click();
 await turnOn.waitFor();
}

const browserOptions={skip:!chrome||!playwright?'Set BUDDHA_TEST_BROWSER and BUDDHA_TEST_PLAYWRIGHT to run browser checks':false};
async function desktopBrowser(t){
  const build=mkdtempSync(join(tmpdir(),'buddha-ui-'));
  t.after(()=>rmSync(build,{recursive:true,force:true}));
  execFileSync('python3',['-c','from pathlib import Path; from desktop.build import shared; import sys; shared(Path(sys.argv[1]))',join(build,'portable')],{
   cwd:repo,env:{...process.env,BUDDHA_MAIL_BUILD:join(build,'output')}
  });
  const {chromium}=require(playwright);
  const browser=await chromium.launch({headless:true,executablePath:chrome,args:['--no-sandbox']});
  t.after(()=>browser.close());
  return {browser,build};
}

test('desktop mail is operable by keyboard on wide and tiled layouts',browserOptions,async t=>{
  const {browser,build}=await desktopBrowser(t);
  for(const portable of [false,true]){
   await t.test(portable?'Linux and Windows UI':'macOS UI',async()=>{
    const page=await browser.newPage({viewport:{width:1440,height:820}});
    try{
     const errors=[];
     page.on('pageerror',error=>errors.push(error.message));
     await page.route(/^https?:/,route=>route.abort());
     await page.addInitScript(installFixture,portable);
     const ui=portable?join(build,'portable/ui'):join(repo,'macOS/ui');
     await page.goto(pathToFileURL(join(ui,'index.html')).href);
     const row=page.getByRole('button',{name:/Freya Wilson, Design review on Thursday, Unread/});
     await row.waitFor();
     assert.equal(await row.getAttribute('aria-current'),'true');
     assert.equal(await page.locator('#list .row[tabindex="0"]').count(),1);
     await takeScreenshot(page,portable?'portable-light':'mac-light');
     await checkContrast(page);
     await page.evaluate(()=>document.documentElement.dataset.theme='dark');
     await checkContrast(page);
     await takeScreenshot(page,portable?'portable-dark':'mac-dark');
     await page.evaluate(()=>document.documentElement.dataset.theme='light');

     await row.focus();
     await page.keyboard.press('ArrowDown');
     assert.match(await focusAttribute(page,'aria-label'),/^Marcus Tan, Weekend in Cornwall, Read/);
     await page.keyboard.press('r');
     assert.equal(await page.locator('#subject').inputValue(),'Re: Weekend in Cornwall');
     assert.equal(await page.locator('#to').inputValue(),'sender1@example.test');
     await assertFocus(page,'#body');
     await page.keyboard.type('Exact draft body');
     await page.keyboard.press(process.platform==='darwin'?'Meta+a':'Control+a');
     assert.equal(await page.locator('#body').evaluate(el=>el.selectionEnd-el.selectionStart),16);
     await page.evaluate(()=>{window.fixture.failSave=true});
     if(portable)await page.keyboard.press('Control+f');
     else await page.evaluate(()=>shortcut('f'));
     await page.getByRole('status').filter({hasText:'Fixture disk error'}).waitFor();
     await assertFocus(page,'#body');
     assert.equal(await page.locator('#body').inputValue(),'Exact draft body');
     await page.evaluate(()=>{window.fixture.failSave=false});
     if(portable)await page.keyboard.press('Control+f');
     else await page.evaluate(()=>shortcut('f'));
     await assertFocus(page,'#search');
     await page.evaluate(()=>{document.getElementById('toast').hidden=true});
     await page.getByRole('button',{name:/^Drafts/}).click();
     await page.getByRole('button',{name:/Re: Weekend in Cornwall/}).click();
     await page.getByRole('button',{name:'Edit draft',exact:true}).click();
     assert.equal(await page.locator('#body').inputValue(),'Exact draft body');
     await page.keyboard.press('Escape');
     await page.getByRole('button',{name:/^Inbox/}).click();
     await row.focus();
     await page.keyboard.press('ArrowDown');
     await page.keyboard.press('e');
     await page.getByRole('button',{name:'Undo',exact:true}).waitFor();
     assert.equal(await page.getByRole('button',{name:/Marcus Tan, Weekend in Cornwall/}).count(),0);
     await page.getByRole('button',{name:'Undo',exact:true}).click();
     await page.getByRole('button',{name:/Marcus Tan, Weekend in Cornwall/}).waitFor();

     const settings=page.getByRole('button',{name:'Settings',exact:true});
     await settings.click();
     const dialog=page.getByRole('dialog',{name:'Settings',exact:true});
     await dialog.waitFor();
     await assertFocus(page,'#overlay .settingsTitle');
     await page.keyboard.press('Tab');
     await assertFocus(page,'#overlay [data-do=close]');
     await page.keyboard.press('Shift+Tab');
     await assertFocus(page,'#overlay [data-do=applySettings]');
     if(portable)await page.keyboard.press('Control+n');
     else await page.evaluate(()=>shortcut('n'));
     assert.equal(await page.locator('#composer').isVisible(),false);
     await dialog.getByRole('button',{name:/Manage sender domains/}).click();
     await page.getByRole('dialog',{name:'Domain decisions',exact:true}).waitFor();
     await page.keyboard.press('Escape');
     await dialog.waitFor();
     await assertFocus(page,'[data-do=manageDomains]');
     await page.keyboard.press('Escape');
     await assertFocus(page,'[data-do=settings]');

     const tools=page.getByRole('button',{name:'Tools',exact:true});
     await tools.click();
     const toolMenu=page.getByRole('group',{name:'Tools',exact:true});
     await toolMenu.getByRole('button',{name:'Tasks',exact:true}).waitFor();
     await toolMenu.getByRole('button',{name:'Notes',exact:true}).waitFor();
     await toolMenu.getByRole('button',{name:'Files',exact:true}).click();
     await page.getByRole('heading',{name:'Pinned files'}).waitFor();
     await page.locator('#mailSpace').click();

     await page.setViewportSize({width:760,height:520});
     await page.getByRole('button',{name:'Folders',exact:true}).click();
     await page.getByRole('button',{name:'Projects',exact:true}).click();
     await assertFocus(page,'#list .row');
     await page.getByRole('button',{name:'Folders',exact:true}).click();
     await page.getByRole('button',{name:/^Inbox/}).click();
     await page.getByRole('button',{name:/Freya Wilson, Design review on Thursday/}).focus();
     await page.keyboard.press('ArrowDown');
     await takeScreenshot(page,portable?'portable-tiled-list':'mac-tiled-list');
     await page.keyboard.press('Enter');
     await assertFocus(page,'#messageSubject');
     await page.getByRole('heading',{name:'Weekend in Cornwall',exact:true}).waitFor();
     const previous=page.getByRole('button',{name:'Previous',exact:true});
     await previous.click();
     await page.getByRole('heading',{name:'Design review on Thursday',exact:true}).waitFor();
     await page.getByRole('button',{name:'Next',exact:true}).click();
     await page.getByRole('heading',{name:'Weekend in Cornwall',exact:true}).waitFor();
     assert.ok((await page.locator('#reader').boundingBox()).width>=740);
     await page.getByRole('button',{name:'More',exact:true}).click();
     await page.getByRole('group',{name:'Message actions'}).getByRole('button',{name:'Move to Trash',exact:true}).waitFor();
     await page.keyboard.press('Escape');
     await assertFocus(page,'[data-do=mailMore]');
     await takeScreenshot(page,portable?'portable-tiled-reader':'mac-tiled-reader');
     await page.getByRole('button',{name:'Messages',exact:true}).click();
     await assertFocus(page,'#list .row');
     assert.match(await focusAttribute(page,'aria-label'),/^Marcus Tan/);
     await page.keyboard.press('F1');
     await page.getByRole('dialog',{name:'Keyboard shortcuts',exact:true}).waitFor();
     await page.keyboard.press('Escape');
     await assertFocus(page,'#list .row');
     await page.setViewportSize({width:506,height:347});
     await page.getByRole('button',{name:/Marcus Tan, Weekend in Cornwall/}).click();
     await page.getByRole('button',{name:'Next',exact:true}).waitFor();
     await takeScreenshot(page,portable?'portable-compact-zoom':'mac-compact-zoom');
     assert.deepEqual(errors,[]);
    }finally{await page.close()}
   });
   await t.test(portable?'Linux and Windows consent and swipe choices':'macOS consent and swipe choices',async()=>{
    const page=await browser.newPage({viewport:{width:1440,height:820}});
    try{
     const errors=[];
     page.on('pageerror',error=>errors.push(error.message));
     await page.route(/^https?:/,route=>route.abort());
     await page.addInitScript(installFixture,portable);
     const ui=portable?join(build,'portable/ui'):join(repo,'macOS/ui');
     await page.goto(pathToFileURL(join(ui,'index.html')).href);
     await checkDesktopChoices(page);
     assert.deepEqual(errors,[]);
    }finally{await page.close()}
   });
  }
 });

async function pressButton(page,button){
 await button.focus();
 await page.keyboard.press('Enter');
}
async function followUp(page,name){
 await pressButton(page,page.getByRole('button',{name:'More',exact:true}));
 await pressButton(page,page.getByRole('group',{name:'Message actions'}).getByRole('button',{name,exact:true}));
}

test('desktop follow-ups disclose where they save and retain proposals through permission recovery',browserOptions,async t=>{
 const {browser,build}=await desktopBrowser(t);
 for(const portable of [false,true]){
  await t.test(portable?'local task destination':'native commands and Apple permission recovery',async()=>{
   const page=await browser.newPage({viewport:{width:935,height:600}});
   const errors=[];
   page.on('pageerror',error=>errors.push(error.message));
   try{
    await page.route(/^https?:/,route=>route.abort());
    await page.addInitScript(installFixture,portable);
    const ui=portable?join(build,'portable/ui'):join(repo,'macOS/ui');
    await page.goto(pathToFileURL(join(ui,'index.html')).href);
    const freya=page.getByRole('button',{name:/Freya Wilson, Design review on Thursday/});
    await freya.waitFor();
    const region=page.locator('#organizer');
    const title=region.getByLabel('Title',{exact:true});
    const due=region.getByLabel('Remind me at',{exact:true});
    if(portable){
     await freya.click();
     await followUp(page,'Create reminder…');
     await assertFocus(page,'#orgHeading');
     assert.equal(await title.inputValue(),'Design review on Thursday');
     assert.equal(await region.getByRole('button',{name:'Save task',exact:true}).isEnabled(),true);
     assert.match(await region.locator('#orgAlertConditions').innerText(),/open, visible and connected to iCloud Mail/);
     assert.equal(await region.locator('#orgSaveDestination').innerText(),'Saves on this computer.');
     await due.fill('2028-01-03T11:45');
     await pressButton(page,region.getByRole('button',{name:'Save reminder',exact:true}));
     await region.getByRole('status').getByText('Saved on this computer.',{exact:true}).waitFor();
     assert.deepEqual(await page.evaluate(()=>state.localTasks.map(task=>[task.title,!!task.due])),[['Design review on Thursday',true]]);
     assert.deepEqual(await page.evaluate(()=>fixture.organizerRequests),[]);
    }else{
     const nativeMode=(reply,archive,find=true)=>page.waitForFunction(
      ([reply,archive,find])=>fixture.nativeMenu?.reply===reply&&fixture.nativeMenu.archive===archive&&fixture.nativeMenu.find===find,
      [reply,archive,find]);
     await page.locator('#search').focus();
     await nativeMode(false,false);
     await page.evaluate(()=>shortcut('reply'));
     assert.equal(await page.locator('#composer').isVisible(),false);
     const marcus=page.getByRole('button',{name:/Marcus Tan, Weekend in Cornwall/});
     await marcus.focus();
     await nativeMode(true,true);
     await page.evaluate(()=>shortcut('reply'));
     assert.equal(await page.locator('#subject').inputValue(),'Re: Weekend in Cornwall');
     await nativeMode(false,false);
     await page.locator('#body').fill('Saved from the native Find Mail command.');
     await page.evaluate(()=>shortcut('archive'));
     assert.equal(await page.locator('#composer').isVisible(),true);
     await page.evaluate(()=>shortcut('k'));
     await assertFocus(page,'#search');
     assert.deepEqual(await page.evaluate(()=>state.drafts.map(draft=>draft.body)),['Saved from the native Find Mail command.']);
     await marcus.focus();
     await page.evaluate(()=>shortcut('archive'));
     await page.locator('#undoBar').getByText('Message moved to Archive').waitFor();
     assert.equal(await marcus.count(),0);
     await page.locator('#undoBar').getByRole('button',{name:'Undo'}).click();
     await marcus.waitFor();

     await freya.click();
     await page.evaluate(()=>{fixture.organizerAccess.task=false});
     await followUp(page,'Create Apple Reminder…');
     await assertFocus(page,'#orgHeading');
     await region.getByRole('alert').filter({hasText:'Retry access'}).waitFor();
     assert.equal(await title.inputValue(),'Design review on Thursday');
     await title.fill('Send the design follow-up');
     await due.fill('2028-01-03T11:45');
     const saveReminder=region.getByRole('button',{name:'Save reminder',exact:true});
     assert.equal(await saveReminder.isEnabled(),false);
     await pressButton(page,region.getByRole('button',{name:'Open System Settings',exact:true}));
     await page.waitForFunction(()=>fixture.organizerRequests.some(request=>request.op==='task.settings'));
     await pressButton(page,region.getByRole('button',{name:'Open message',exact:true}));
     await assertFocus(page,'#messageSubject');
     assert.equal(await page.locator('#messageSubject').innerText(),'Design review on Thursday');
     await followUp(page,'Create Apple Reminder…');
     assert.equal(await title.inputValue(),'Send the design follow-up');
     assert.equal(await due.inputValue(),'2028-01-03T11:45');
     await page.evaluate(()=>{fixture.organizerAccess.task=true});
     await pressButton(page,region.getByRole('button',{name:'Retry access',exact:true}));
     await assertFocus(page,'#organizer [name=destination]');
     const list=region.getByLabel('Reminder list',{exact:true});
     assert.deepEqual(await list.locator('option').allTextContents(),['Today · On My Mac','Work · iCloud']);
     await page.keyboard.press('ArrowDown');
     assert.equal(await list.inputValue(),'work');
     assert.match(await region.locator('#orgSaveDestination').innerText(),/Apple Reminders · Work · iCloud/);
     await pressButton(page,saveReminder);
     await region.getByRole('status').getByText('Saved in Apple Reminders · Work · iCloud.',{exact:true}).waitFor();
     const reminder=await page.evaluate(()=>fixture.organizerWrites.at(-1));
     assert.deepEqual([reminder.op,reminder.listId,reminder.title],['task.create','work','Send the design follow-up']);
     assert.match(reminder.context,/Design review on Thursday[\s\S]*sender0@example.test/);
     assert.ok(reminder.due.endsWith(':00Z'));

     await pressButton(page,region.getByRole('button',{name:'Open message',exact:true}));
     await followUp(page,'Save to Apple Notes…');
     const folder=region.getByLabel('Notes folder',{exact:true});
     await folder.selectOption('projects');
     const body=region.getByLabel('Note text',{exact:true});
     await body.fill((await body.inputValue())+'Discuss the revised layout.');
     await page.evaluate(()=>{fixture.organizerAccess.note=false});
     const saveNote=region.getByRole('button',{name:'Save note',exact:true});
     await pressButton(page,saveNote);
     await region.getByRole('alert').filter({hasText:'Retry access'}).waitFor();
     await assertFocus(page,'#organizer [data-org=settings]');
     assert.match(await body.inputValue(),/Discuss the revised layout\.$/);
     await pressButton(page,region.getByRole('button',{name:'Open System Settings',exact:true}));
     await page.waitForFunction(()=>fixture.organizerRequests.some(request=>request.op==='note.settings'));
     await page.evaluate(()=>{fixture.organizerAccess.note=true});
     await pressButton(page,region.getByRole('button',{name:'Retry access',exact:true}));
     await assertFocus(page,'#organizer [name=destination]');
     assert.equal(await folder.inputValue(),'projects');
     assert.equal(await page.evaluate(()=>fixture.organizerWrites.length),1);
     await pressButton(page,saveNote);
     await region.getByRole('status').getByText('Saved in Apple Notes · iCloud › Projects.',{exact:true}).waitFor();
     const note=await page.evaluate(()=>fixture.organizerWrites.at(-1));
     assert.equal(note.folderId,'projects');
     assert.match(note.body,/Discuss the revised layout\.$/);
    }
    assert.deepEqual(errors,[]);
   }finally{await page.close()}
  });
 }
});
