'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const gate = require('../ui/domains.js');

const message = (fromAddr, box = 'Inbox', uid = 1, valid = 'v') => ({ fromAddr, box, uid, valid });

test('normalizes exact domains, case, trailing dots and IDNs', () => {
  assert.equal(gate.domain({ fromAddr: 'A@BÜCHER.de.' }), 'xn--bcher-kva.de');
  assert.equal(gate.domain({ fromAddr: 'x@Sub.Example.com' }), 'sub.example.com');
  assert.equal(gate.domain({ fromAddr: 'x@sub.example.com' }), 'sub.example.com');
  assert.equal(gate.domain({ fromAddr: 'broken' }), '');
});

test('rejects URL syntax, paths, query strings, fragments, backslashes and injected ports', () => {
  for (const host of ['https://example.com', 'example.com/path', 'example.com?q=x', 'example.com#x', 'example.com\\evil', 'example.com:443']) {
    assert.equal(gate.domain({ fromAddr: `x@${host}` }), '', host);
    assert.equal(gate.decide({ rows: [] }, host, 'allowed'), false, host);
  }
});

test('own address excludes only that exact address, not provider domain', () => {
  const state = { user: 'me@gmail.com', aliases: ['alias@icloud.com'], rows: [
    message('me@gmail.com', 'Inbox'), message('other@gmail.com', 'Inbox'),
    message('alias@icloud.com', 'Archive'), message('someone@icloud.com', 'Archive')
  ] };
  gate.initialize(state);
  assert.equal(gate.status(state, message('other@gmail.com')), 'allowed');
  assert.equal(gate.status(state, message('someone@icloud.com')), 'allowed');
  assert.deepEqual(gate.domains(state, 'allowed'), []);
  const fresh = { user: 'me@gmail.com', rows: [] };
  gate.initialize(fresh);
  gate.ingest(fresh, 'Inbox', { valid: 'v', rows: [message('other@gmail.com')] });
  assert.equal(gate.status(fresh, message('other@gmail.com')), 'allowed');
  gate.ingest(fresh, 'Inbox', { valid: 'v', rows: [message('later@other.test', 'Inbox', 2)] });
  assert.equal(gate.status(fresh, message('later@other.test')), 'pending');
});

test('historical known domains are separate from manual decisions', () => {
  const state = { rows: [message('old@old.test'), message('arc@arc.test', 'Archive')] };
  gate.initialize(state);
  assert.equal(gate.status(state, message('new@old.test')), 'allowed');
  assert.deepEqual(gate.domains(state, 'allowed'), []);
  gate.decide(state, 'old.test', 'declined');
  assert.deepEqual(gate.domains(state, 'declined'), ['old.test']);
  gate.decide(state, 'old.test', 'pending');
  assert.deepEqual(gate.domains(state, 'declined'), []);
});


test('undoing a choice for familiar mail revokes remote approval across devices and keeps local routing', () => {
  const row = message('sender@familiar.test');
  const origin = { rows: [row] };
  const receiver = { rows: [row] };
  gate.initialize(origin);
  gate.initialize(receiver);
  assert.equal(gate.status(origin, row), 'allowed');
  assert.equal(gate.choice(origin, row), 'pending');

  gate.decide(origin, 'familiar.test', 'allowed');
  const approval = gate.records(origin)[0];
  gate.merge(receiver, [approval]);
  assert.equal(gate.choice(receiver, row), 'allowed');

  gate.decide(origin, 'familiar.test', 'pending', {restoreFamiliar: true});
  const [revocation] = gate.records(origin);
  assert.equal(revocation.decision, 'pending');
  assert.deepEqual(Object.keys(revocation), ['host', 'decision', 'ms', 'id']);
  const reopened = JSON.parse(JSON.stringify(origin));
  assert.equal(gate.merge(reopened, [approval, revocation]), false);
  assert.equal(gate.status(reopened, row), 'allowed');
  assert.equal(gate.choice(reopened, row), 'pending');
  assert.equal(gate.choice(reopened, message(row.fromAddr, 'Archive')), 'pending');

  assert.equal(gate.merge(receiver, [revocation]), true);
  assert.equal(gate.status(receiver, row), 'pending');
  assert.equal(gate.choice(receiver, row), 'pending');

  const winning = {...revocation, ms: revocation.ms + 1, id: 'a'.repeat(32)};
  assert.equal(gate.merge(reopened, [winning]), true);
  assert.equal(gate.status(reopened, row), 'pending');
  assert.deepEqual(reopened.domainReview.restoredFamiliar, {});

  gate.decide(origin, 'familiar.test', 'declined');
  assert.equal(gate.status(origin, row), 'declined');
  assert.deepEqual(origin.domainReview.restoredFamiliar, {});
});

test('fresh install seeds initial Inbox page; subsequent new domains require review', () => {
  const state = { rows: [] };
  gate.initialize(state);
  gate.ingest(state, 'Inbox', { valid: 'v', rows: [message('old@x.test', 'Inbox', 10)] });
  assert.equal(gate.status(state, message('old@x.test')), 'allowed');
  gate.ingest(state, 'Inbox', { valid: 'v', rows: [message('new@y.test', 'Inbox', 11)] });
  assert.equal(gate.status(state, message('new@y.test')), 'pending');
  gate.decide(state, 'y.test', 'declined');
  assert.equal(gate.status(state, message('new@y.test')), 'declined');
  gate.decide(state, 'y.test', 'pending');
  assert.equal(gate.status(state, message('new@y.test')), 'pending');
});

test('saved snapshot without UID prevents blindly trusting first refresh', () => {
  const state = { rows: [{ box: 'Inbox', fromAddr: 'saved@saved.test', snapshotID: 's' }] };
  gate.initialize(state);
  gate.ingest(state, 'Inbox', { valid: 'v', rows: [message('new@new.test', 'Inbox', 50)] });
  assert.equal(gate.status(state, message('new@new.test')), 'pending');
  assert.equal(state.domainReview.cursor.uid, 50);
});

test('older historical page records known domain without prompting; unknown domain remains pending', () => {
  const state = { rows: [message('known@known.test', 'Inbox', 3)] };
  gate.initialize(state);
  gate.ingest(state, 'Inbox', { valid: 'v', rows: [message('historical@history.test', 'Inbox', 1)] }, true);
  assert.equal(gate.status(state, message('historical@history.test')), 'allowed');
  gate.ingest(state, 'Inbox', { valid: 'v', rows: [message('fresh@fresh.test', 'Inbox', 4)] });
  assert.equal(gate.status(state, message('fresh@fresh.test')), 'pending');
});

test('UID cursor advances on first load, never lowers, and validity changes reset safely', () => {
  const state = { rows: [] };
  gate.initialize(state);
  gate.ingest(state, 'Inbox', { valid: 'v1', rows: [message('a@a.test', 'Inbox', 90)] });
  assert.equal(state.domainReview.cursor.uid, 90);
  gate.ingest(state, 'Inbox', { valid: 'v1', rows: [message('b@b.test', 'Inbox', 12)] });
  assert.equal(state.domainReview.cursor.uid, 90);
  gate.ingest(state, 'Inbox', { valid: 'v2', rows: [message('c@c.test', 'Inbox', 5)] });
  assert.equal(state.domainReview.cursor.valid, 'v2');
  assert.equal(state.domainReview.cursor.uid, 5);
  assert.equal(gate.status(state, message('c@c.test')), 'pending');
});

test('older pages and non-Inbox folders do not create review; invalid sender stays visible', () => {
  const state = { rows: [] };
  gate.initialize(state);
  gate.ingest(state, 'Archive', { valid: 'v', rows: [message('a@x.test', 'Archive')] });
  gate.ingest(state, 'Inbox', { valid: 'v', rows: [message('old@x.test', 'Inbox', 2)] }, true);
  assert.equal(gate.status(state, message('old@x.test')), 'allowed');
  assert.equal(gate.status(state, message('bad-address')), 'allowed');
  assert.equal(gate.status(state, message('old@x.test', 'Archive')), 'allowed');
});

test('exact aliases pass, others from the same unreviewed provider are held',()=>{
  const state={user:'me@icloud.com',aliases:['other@my.test'],rows:[message('old@known.test')]};
  gate.initialize(state);
  assert.equal(gate.status(state,message('OTHER@my.test')),'allowed');
  assert.equal(gate.status(state,message('someone@my.test')),'pending');
  assert.equal(gate.status(state,message('stranger@icloud.com')),'pending');
});
test('decisions survive reopening and older mail without moving any messages',()=>{
  const state={rows:[message('alex@known.test')]};
  gate.initialize(state);
  gate.decide(state,'Example.test','declined');
  const copy=JSON.parse(JSON.stringify(state));
  gate.ingest(copy,'Inbox',{valid:'1',rows:[message('amy@example.test')]},true);
  assert.equal(gate.status(copy,message('frank@example.test')),'declined');
  assert.equal(gate.status(copy,message('frank@uk.example.test')),'pending');
  assert.deepEqual(copy.rows,state.rows);
  gate.decide(copy,'example.test','allowed');
  assert.equal(gate.status(copy,message('someone@example.test')),'allowed');
});
test('inbox previously synced to zero still flags a new domain',()=>{
  const state={rows:[],pages:{Inbox:{valid:'1'}}};
  gate.ingest(state,'Inbox',{valid:'1',rows:[message('amy@fresh.test')]});
  assert.equal(gate.status(state,message('amy@fresh.test')),'pending');
});

test('only explicit legacy choices migrate and Review again is a durable decision',()=>{
  const row={...message('team@example.org'),read:true};
  const mac={user:'owner@icloud.com',rows:[row],domainReview:{
    version:1,decisions:{'example.org':'allowed','old.test':'declined','new.test':'pending'},known:{'history.test':true}}};
  const phone={user:'owner@me.com',rows:[row],domainReview:{decisions:{'example.org':'pending'}}};
  const legacy=gate.records(mac);
  assert.equal(legacy.length,2);
  assert.ok(legacy.every(item=>item.id==='0'.repeat(32)&&item.ms===1));
  assert.equal(gate.records(phone).length,0);
  assert.equal(gate.status(phone,row),'pending');
  assert.ok(gate.merge(phone,legacy));
  assert.equal(gate.status(phone,row),'allowed');
  assert.equal(row.read,true);
  assert.equal(gate.merge(phone,legacy),false);
  gate.decide(phone,'example.org','pending');
  const reconnected=JSON.parse(JSON.stringify(phone));
  assert.ok(gate.merge(mac,gate.records(reconnected)));
  assert.equal(gate.status(mac,row),'pending');
  assert.equal(gate.merge(mac,legacy),false);
  assert.equal(gate.status(mac,row),'pending');
  gate.decide(mac,'example.org','declined');
  assert.ok(gate.merge(phone,gate.records(mac)));
  assert.equal(gate.status(phone,row),'declined');
});

test('review owner follows iCloud aliases but never a different account',()=>{
  const state={user:'shared@me.com',rows:[]};
  gate.decide(state,'fixture.test','allowed');
  const orig=gate.records(state);
  state.user='SHARED@icloud.com';
  assert.deepEqual(gate.records(state),orig);
  assert.equal(state.domainReview.account,state.user);
  state.user='second@icloud.com';
  assert.deepEqual(gate.records(state),[]);
  assert.equal(gate.status(state,message('sender@fixture.test')),'pending');
});

test('a stale device, equal-time conflicts and an in-flight reply cannot undo a later edit',()=>{
  const state={user:'sample@icloud.com',rows:[]};
  const old={host:'a.test',decision:'allowed',ms:100,id:'2'.repeat(32)};
  const newer={...old,decision:'declined',id:'3'.repeat(32)};
  for (const order of [[old,newer],[newer,old]]){
    const other={rows:[]};
    gate.merge(other,order);
    assert.deepEqual(gate.records(other),[newer]);
  }
  gate.merge(state,[old]);
  gate.decide(state,'a.test','pending');
  assert.equal(gate.merge(state,[newer]),false);
  assert.equal(gate.status(state,message('sender@a.test')),'pending');
  assert.equal(gate.merge(state,[null,{...newer,ms:Date.now()+86400001},{...newer,host:'evil.test/path'}]),false);
});

const {readFileSync}=require('node:fs');
const {createContext,runInContext}=require('node:vm');
const inboxScript=readFileSync(require.resolve('../ui/inbox.js'),'utf8');

function senderScheduler(respond) {
  const requests=[],timers=new Map(),renders=[],mailboxChecks=[];
  let now=1000000,sequence=0,saves=0;
  const scope=createContext({
    state:{user:'sample@icloud.com',rows:[]},domainGate:gate,loaded:true,connected:true,offline:true,
    filter:'Unread',box:'Inbox',busy:false,syncing:false,queuedBox:null,
    document:{hidden:false},signInPaused:()=>false,sync:(...args)=>mailboxChecks.push(args),
    Date:{now:()=>now},setTimeout:(callback,delay)=>{
      timers.set(++sequence,{callback,delay});return sequence;
    },clearTimeout:id=>timers.delete(id),
    api:(action,data)=>{requests.push({action,data});return respond(data)},
    mailReader:{policyChanged:()=>{}},zen:{reviewBatch:()=>[],releaseApproved:()=>{}},render:changed=>renders.push(changed),
    save:()=>{saves++},$:()=>({hidden:true})
  });
  const run=code=>runInContext(code,scope);
  run(inboxScript);
  const flush=()=>new Promise(resolve=>setImmediate(resolve));
  return {
    requests,renders,mailboxChecks,run,flush,get saves(){return saves},
    delays:()=>Array.from(timers.values(), timer=>timer.delay),
    async tick() {
      assert.equal(timers.size,1);
      const [id,{callback,delay}]=timers.entries().next().value;
      timers.delete(id);now+=delay;callback();await flush();
    }
  };
}

test('dedicated sync runs when the Inbox is offline, polls while visible and preserves Unread only',async()=>{
  const event={host:'example.test',decision:'allowed',ms:1,id:'0'.repeat(32)};
  const h=senderScheduler(()=>({records:[event]}));
  await h.run('syncDomains()');
  assert.equal(h.requests[0].data.account,'sample@icloud.com');
  assert.equal(h.run('domainGate.status(state,{box:"Inbox",fromAddr:"x@example.test"})'),'allowed');
  assert.equal(h.run('filter'),'Unread');
  assert.equal(h.run('offline'),true);
  assert.deepEqual(h.renders,[true]);
  assert.deepEqual(h.mailboxChecks,[['Inbox','resume',true]]);
  assert.equal(h.saves,1);
  assert.deepEqual(h.delays(),[15000]);
  await h.tick();
  assert.equal(h.requests.length,2);
  assert.equal(h.mailboxChecks.length,1,'A remote echo of the same decision does not fetch the Inbox again');
  h.run('document.hidden=true;stopDomainTimer()');
  assert.deepEqual(h.delays(),[]);
  await h.run('document.hidden=false;resumeSenderSync()');
  await h.flush();
  assert.equal(h.requests.length,3);
  assert.deepEqual(h.delays(),[15000]);
});

test('sender retry delays are bounded and routine failures stay quiet with a manual retry available',async()=>{
  let result={senderSyncFailure:'read'};
  const h=senderScheduler(()=>result);
  await h.run('syncDomains()');
  for (const delay of [2000,5000,15000,30000,60000,60000]){
    assert.deepEqual(h.delays(),[delay]);
    assert.equal(h.run('domainSyncError'),'');
    assert.ok(h.run('domainFailures')>0,'failure stays recorded for the sender manager');
    await h.tick();
  }
  assert.equal(h.run('offline'),true);
  result={records:[]};
  await h.run('retrySenderSync()');
  assert.equal(h.run('domainSyncError'),'');
  assert.deepEqual(h.delays(),[15000]);
});

test('old account responses are ignored and a new request waits until the in-flight request settles',async()=>{
  let finish;
  const old={host:'old.test',decision:'allowed',ms:1,id:'0'.repeat(32)};
  const h=senderScheduler(data=>data.account==='sample@icloud.com'
    ?new Promise(resolve=>{finish=resolve})
    :{records:[]});
  const first=h.run('syncDomains()');
  await h.run('syncDomains()');
  await h.run('resetDomainSession();state.user="second@icloud.com";syncDomains(true)');
  assert.equal(h.requests.length,1);
  finish({records:[old]});await first;await h.flush();
  assert.deepEqual(h.requests.map(r=>r.data.account),['sample@icloud.com','second@icloud.com']);
  assert.equal(h.run('domainGate.records(state).length'),0);
  assert.equal(h.saves,0);
});

test('confirmed throttling stops automatic sender requests and manual Retry recovers',async()=>{
  let result={senderSyncFailure:'throttled'};
  const h=senderScheduler(()=>result);
  await h.run('syncDomains()');
  assert.equal(h.run('domainSyncError'),'');
  assert.ok(h.run('domainFailures')>0);
  assert.deepEqual(h.delays(),[]);
  await h.run('resumeSenderSync(true)');
  assert.equal(h.requests.length,1);
  result={records:[]};
  await h.run('retrySenderSync()');
  assert.equal(h.run('domainSyncError'),'');
  assert.deepEqual(h.delays(),[15000]);
});

test('remote changes queue a quiet Inbox refresh only while Inbox is current',async()=>{
  const event={host:'example.test',decision:'allowed',ms:1,id:'0'.repeat(32)};
  const h=senderScheduler(()=>({records:[event]}));
  h.run('syncing=true');
  await h.run('syncDomains()');
  assert.equal(h.run('queuedBox'),'Inbox');
  assert.equal(h.mailboxChecks.length,0);
  const archive=senderScheduler(()=>({records:[event]}));
  archive.run('box="Archive"');
  await archive.run('syncDomains()');
  assert.equal(archive.run('queuedBox'),null);
  assert.equal(archive.mailboxChecks.length,0);
});

test('server echo of an explicitly migrated local choice does not fetch the Inbox',async()=>{
  const h=senderScheduler(data=>({records:data.records}));
  h.run('state.domainReview={version:1,decisions:{"legacy.test":"allowed"}}');
  await h.run('syncDomains()');
  assert.equal(h.requests[0].data.records.length,1);
  assert.equal(h.mailboxChecks.length,0);
});
