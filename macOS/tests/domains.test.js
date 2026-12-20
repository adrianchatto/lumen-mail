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
