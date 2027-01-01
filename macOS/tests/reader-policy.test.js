'use strict';

const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {test} = require('node:test');
const {createContext, runInContext} = require('node:vm');
const {webcrypto} = require('node:crypto');

const scripts = ['domains', 'mail-reader'].map(name => readFileSync(require.resolve('../ui/' + name + '.js'), 'utf8'));
const settle = () => new Promise(resolve => setImmediate(resolve));

function mailbox({box = 'Inbox', choice = 'known', waitForImages = false} = {}) {
 const actions = [], responses = [];
 const context = createContext({
  URL, queueMicrotask, crypto:webcrypto, box, choice, actions, waitForImages,
  window:{lumenClient:{}, addEventListener(){}},
  fetchImages:() => new Promise(resolve => responses.push(resolve))
 });
 const run = code => runInContext(code, context);
 for (const script of scripts) run(script);
 run(`
  const domainGate = window.domainGate;
  let domainEpoch = 1, connected = true, liveMailReady = true, offline = false;
  const message = {box, id:'image', uid:1, valid:'v', fromAddr:'sender@example.test', read:true};
  const state = {user:'reader@example.invalid', rows:[message]};
  const review = domainGate.initialize(state);
  if (choice !== 'known') domainGate.decide(state, 'example.test', choice);
  let shown = message, markup = '';
  const current = () => shown, searchRows = () => [], searchSession = () => null;
  const key = row => row.box + '/' + row.uid;
  const refs = row => ({box:row.box, uid:row.uid, valid:row.valid});
  const save = () => Promise.resolve(), $ = () => null;
  const esc = String, action = (_op, label) => label, messageText = () => 'Fictional message';
  async function api(name) {
   actions.push(name);
   if (name === 'open') return {...message, rich:{remote:['https://images.invalid/sample.png'], body:'', css:'', embedded:[]}};
   if (name === 'mailImages') return waitForImages ? fetchImages() : ['data:image/png;base64,AAA'];
  }
  function reader() {
   mailReader.select(shown);
   if (!shown) return;
   markup = mailReader.markup(shown);
   mailReader.mount(shown);
  }
  function decide(decision) {
   domainGate.decide(state, 'example.test', decision);
   mailReader.policyChanged();
  }
  reader();
 `);
 return {
  run, responses,
  get requests() { return actions.filter(name => name === 'mailImages').length; },
  get markup() { return run('markup'); }
 };
}

for (const box of ['Inbox', 'Archive']) {
 for (const choice of ['known', 'allowed', 'pending', 'declined']) {
  test(box + ' image behavior for ' + choice + ' domains', async () => {
   const fixture = mailbox({box, choice});
   await settle();
   assert.equal(fixture.requests, choice === 'allowed' ? 1 : 0);
   assert.equal(fixture.markup.includes('Load remote images'), ['known', 'pending'].includes(choice));
   await fixture.run('mailReader.handle("mailImages", message)');
   assert.equal(fixture.requests, choice === 'declined' ? 0 : 1);
  });
 }
}

test('offline approval waits until connection recovery', async () => {
 const fixture = mailbox();
 await settle();
 fixture.run('offline = true; decide("allowed")');
 await fixture.run('mailReader.handle("mailImages", message)');
 await settle();
 assert.equal(fixture.requests, 0);
 assert.doesNotMatch(fixture.markup, /Load remote images/);
 fixture.run('offline = false; mailReader.policyChanged()');
 await settle();
 assert.equal(fixture.requests, 1);
});

test('revocation before a queued dispatch prevents a request', async () => {
 const fixture = mailbox();
 await settle();
 fixture.run('decide("allowed"); decide("pending")');
 await settle();
 assert.equal(fixture.requests, 0);
 assert.match(fixture.markup, /Load remote images/);
});

test('revocation and reselection discard in-flight replies', async () => {
 const fixture = mailbox({box:'Archive', choice:'allowed', waitForImages:true});
 await settle();
 assert.equal(fixture.requests, 1);

 fixture.run(`
  shown = null;
  reader();
  shown = message;
  reader();
 `);
 await settle();
 assert.equal(fixture.requests, 2);
 fixture.responses.shift()(['']);
 await settle();
 assert.match(fixture.markup, /Loading images/);

 fixture.run('decide("declined")');
 assert.doesNotMatch(fixture.markup, /Loading images|Load remote images/);
 fixture.responses.shift()(['']);
 await settle();
 assert.doesNotMatch(fixture.markup, /Loading images|Load remote images|could not be loaded/);
});

test('a newer remote approval and revocation reevaluate the same open message', async () => {
 const fixture = mailbox({waitForImages:true});
 await settle();
 fixture.run(`
  const incoming = {host:'example.test', ms:Date.now(), decision:'allowed', id:'a'.repeat(32)};
  domainGate.merge(state, [incoming]);
  mailReader.policyChanged();
 `);
 await settle();
 assert.equal(fixture.requests, 1);
 fixture.run(`
  domainGate.merge(state, [{...incoming, ms:incoming.ms+1, decision:'pending', id:'b'.repeat(32)}]);
  mailReader.policyChanged();
 `);
 fixture.responses.shift()(['']);
 await settle();
 assert.match(fixture.markup, /Load remote images/);
 assert.doesNotMatch(fixture.markup, /could not be loaded/);
 assert.equal(fixture.requests, 1);
});
