'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {readFileSync}=require('node:fs');
const {createContext, runInContext}=require('node:vm');

const scripts=['mail-reader','app','workspace','actions','inbox'].map(name=>
 readFileSync(require.resolve('../ui/'+name+'.js'),'utf8'));
const settle=()=>new Promise(resolve=>setImmediate(resolve));
const page=(...rows)=>({rows,valid:rows[0]?.valid||'v',matched:rows.length,more:false});
const message=(subject,fields={})=>({
 id:subject,name:'Sample sender',fromAddr:'hello@example.test',box:'Archive',uid:18,valid:'v',
 subject,date:Date.now(),read:true,body:'Sample body',to:[],cc:[],files:[],links:[],
 partial:false,htmlAvailable:false,...fields
});

function mailbox(respond){
 const elements=new Map(),timers=new Map(),requests=[];
 let timerId=0;
 const element=id=>{
  if(!elements.has(id))elements.set(id,{
   value:'',hidden:true,innerHTML:'',children:[],listeners:{},dataset:{},classList:{add(){},toggle(){},remove(){},contains(){return false}},
   addEventListener(type,listener){this.listeners[type]=listener},
   insertAdjacentHTML(_position,html){this.innerHTML+=html},
   setAttribute(){},querySelector:()=>null,
   querySelectorAll:()=>[]
  });
  return elements.get(id);
 };
 const window={
  addEventListener(){},
  webkit:{messageHandlers:{lumen:{async postMessage(request){
   requests.push(request);
   const result=respond?.(request);
   if(result!==undefined)return result;
   if(request.action==='page')return page();
   if(request.action==='domainSync')return {records:[]};
   return true;
  }}}}
 };
 const context=createContext({
  window,
  MutationObserver:class {observe(){}},
  matchMedia:()=>({matches:false}),
  document:{
   body:element('body'),getElementById:element,querySelector:element,querySelectorAll:()=>[],
   addEventListener(){}
  },
  setTimeout(callback,delay){const id=++timerId;timers.set(id,{callback,delay});return id},
  clearTimeout:id=>timers.delete(id),
  domainGate:require('../ui/domains.js'),
  zen:{stop(){},navHTML:()=>'',held:()=>false,controls:()=>'',paint(){},on:()=>false,active:()=>false,
   ingest(){},reviewBatch:()=>[]},
  selection:{clear(){}},
  senderReview:{banner:()=>'',syncWarning:()=>''},
  fileShelf:{actions:new Set(),markup:()=>''}
 });
 const run=code=>runInContext(code,context);
 for(const script of scripts)run(script);
 run('window.performMail=performMail;connected=true;loaded=true;liveMailReady=true;state.user="sample@icloud.com";inboxTotal=0;');
 return {
  context,requests,run,element,
  searches:()=>requests.filter(p=>p.action==='page'&&p.query).map(p=>({box:p.box,query:p.query})),
  input(value){element('search').value=value;element('search').listeners.input()},
  scheduled:()=>[...timers.values()].filter(({delay})=>delay===300).length,
  async debounce(){
   const timer=[...timers].find(([,value])=>value.delay===300);
   assert.ok(timer,'expected a debounced Archive search');
   timers.delete(timer[0]);
   timer[1].callback();
   await settle();
  }
 };
}

test('debounced Inbox miss opens a remote-only Archive message with its real mailbox and flags',async()=>{
 const hit=message('Train reservation',{partial:true});
 const h=mailbox(request=>{
  if(request.query)return page(hit);
  if(request.action==='open')return {...hit,body:'Complete message from Archive',partial:false};
  if(request.action==='batch')return {results:[{ok:true}]};
 });
 h.input('tra');
 h.input('train');
 assert.equal(h.scheduled(),1);
 assert.equal(h.searches().length,0);
 assert.equal(h.run('inboxGoal()'),false);
 assert.match(h.element('list').innerHTML,/Searching iCloud Mail/);
 await h.debounce();
 assert.deepEqual(h.searches(),[{box:'Archive',query:'train'}]);
 const opened=h.requests.find(req=>req.action==='open');
 assert.deepEqual({...opened},{action:'open',box:'Archive',uid:18,valid:'v'});
 assert.equal(h.run('box'), 'Inbox');
 assert.equal(h.run('current().read'),true);
 assert.equal(h.run('state.rows.length'),0);
 assert.match(h.element('reader').innerHTML,/Complete message from Archive/);
 assert.match(h.element('reader').innerHTML,/Move to Inbox/);
 assert.doesNotMatch(h.element('reader').innerHTML,/Archive \(E\)/);
 await h.run('run("read")');
 const change=h.requests.find(req=>req.action==='batch');
 assert.equal(change.op,'read');
 assert.equal(change.on,false);
 assert.equal(change.items[0].box,'Archive');
 assert.equal(h.run('current().read'),false);
 await h.run('sync("Inbox","refresh")');
 assert.equal(h.run('current().uid'),18);
});

test('a saved match stops automatic search and both manual destinations remain available',async()=>{
 const hit=message('June reservation');
 const h=mailbox(request=>request.query?page({...hit,box:request.box}):undefined);
 h.context.saved=message('June tickets');
 h.run('box="Sent";state.rows=[saved]');
 h.input('june');
 assert.equal(h.scheduled(),0);
 assert.match(h.element('notice').innerHTML,/Search iCloud Sent/);
 assert.match(h.element('notice').innerHTML,/Search iCloud Archive/);
 await h.run('run("remote")');
 await h.run('run("remoteArchive")');
 assert.deepEqual(h.searches(),[{box:'Sent',query:'june'},{box:'Archive',query:'june'}]);
 assert.equal(h.run('box'), 'Sent');
 assert.equal(h.run('shown.length'),3);
});

test('Archive, custom folders and intentional Unread filters use the same fallback',async()=>{
 for(const folder of ['Archive','folder:Work/<Projects>']){
  const h=mailbox(request=>request.query?page(message('Review notes')):undefined);
  h.context.folder=folder;
  h.run('box=folder;filter="Unread"');
  h.input('review notes');
  await h.debounce();
  assert.deepEqual(h.searches(),[{box:'Archive',query:'review notes'}]);
  assert.equal(h.run('filter'),'Unread');
  assert.equal(h.run('shown.length'),0);
  assert.match(h.element('notice').innerHTML,/Unread only/);
  assert.match(h.element('list').innerHTML,/No matches with this filter/);
  assert.doesNotMatch(h.element('notice').innerHTML,/<Projects>/);
  await h.run('run("filter-All")');
  assert.equal(h.run('current().read'),true);
  assert.equal(h.run('box'),folder);
 }
});

test('obsolete requests cannot repaint a cleared, retyped, navigated or reconnected view',async()=>{
 const replies=[];
 const h=mailbox(request=>{
  if(request.query)return new Promise(resolve=>replies.push(resolve));
  if(request.action==='reconnect')return {user:'second@icloud.com',page:page()};
 });
 h.input('repeat');
 await h.debounce();
 h.input('');
 h.input('repeat');
 await h.debounce();
 assert.equal(replies.length,2,'the previous request does not delay the latest query');
 replies[1](page(message('Current result',{uid:20})));
 await settle();
 replies[0](page(message('Old result',{uid:19})));
 await settle();
 assert.equal(h.run('current().uid'),20);
 h.input('outdated folder');
 await h.debounce();
 h.run('navigate("Sent")');
 await settle();
 replies[2](page(message('Old folder',{uid:21})));
 await settle();
 assert.equal(h.run('shown.length'),0);
 h.input('old account');
 await h.debounce();
 await h.run('run("disconnect");');
 await h.run('login(true)');
 replies[3]({connectionFailure:'imap-connect-failed',message:'Old account failure'});
 await settle();
 assert.equal(h.run('state.user'),'second@icloud.com');
 assert.equal(h.run('offline'),false);
 assert.doesNotMatch(h.element('list').innerHTML,/Old account failure/);
});

test('mailbox sync can satisfy a query while Archive search is in flight',async()=>{
 let completeArchive, completeInbox;
 const h=mailbox(request=>{
  if(request.query)return new Promise(resolve=>{completeArchive=resolve});
  if(request.action==='page')return new Promise(resolve=>{completeInbox=resolve});
 });
 h.input('pizza');
 await h.debounce();
 const refresh=h.run('sync("Inbox","refresh")');
 completeInbox(page(message('Pizza in Inbox',{box:'Inbox',uid:30})));
 await refresh;
 completeArchive(page(message('Pizza in Archive',{uid:31})));
 await settle();
 assert.equal(h.run('shown.length'),1);
 assert.equal(h.run('current().uid'),30);
 assert.equal(h.scheduled(),0);
});

test('offline and sender-review views skip automatic Archive requests; errors can be retried',async()=>{
 let fail=true;
 const h=mailbox(request=>{
  if(request.query&&fail)return Promise.reject(Error('iCloud unavailable'));
 });
 h.run('offline=true');
 h.input('missing');
 assert.equal(h.scheduled(),0);
 assert.match(h.element('notice').innerHTML,/iCloud Archive search unavailable/);
 await h.run('sync("Inbox","resume",true)');
 await h.debounce();
 assert.match(h.element('list').innerHTML,/iCloud search failed/);
 assert.match(h.element('notice').innerHTML,/Retry iCloud Archive/);
 assert.equal(h.scheduled(),0);
 fail=false;
 await h.run('run("remoteArchive")');
 assert.match(h.element('list').innerHTML,/No results in saved mail or iCloud Archive/);
 h.run('navigate("Review")');
 h.input('missing');
 assert.equal(h.scheduled(),0);
 assert.equal(h.searches().length,2);
 await settle();
});

test('Inbox pin icon and Pins survive stale page, header reparse, reload and verified unpin',async()=>{
 const row=message('Order confirmation',{box:'Inbox',uid:71,valid:'12',flagged:false});
 const h=mailbox(request=>request.action==='star'?{ok:true}:undefined);
 h.context.sample=row;
 h.run('state.rows=[sample];domainGate.initialize(state);render()');
 await h.run("change(sample,'pin')");
 assert.equal(h.requests.filter(r=>r.action==='star'&&r.on).length,1);
 h.run("box='Pins';render()");
 assert.equal(h.run('shown.length'),1);
 for(const flagged of [false,true]){
  h.context.pageData=page({...row,id:'different-header-hash',flagged});
  h.run("integrate('Inbox',pageData);state=JSON.parse(JSON.stringify(state));render()");
  assert.equal(h.run('shown.length'),1);
  assert.match(h.element('list').innerHTML,/class="pin"/);
 }
 await h.run("change(current(),'pin')");
 assert.equal(h.run('shown.length'),0);
 assert.equal(h.requests.filter(r=>r.action==='star'&&!r.on).length,1);
});

test('Unconfirmed server pin remains local with an explicit warning',async()=>{
 const h=mailbox(request=>request.action==='star'?{ok:false}:undefined);
 h.context.sample=message('Order',{box:'Inbox',flagged:false});
 h.run('state.rows=[sample];domainGate.initialize(state);render()');
 await h.run("change(sample,'pin')");
 assert.equal(h.run('isPin(sample)'),true);
 assert.match(h.element('toast').innerHTML,/iCloud did not confirm/);
});
