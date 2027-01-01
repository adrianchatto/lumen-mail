'use strict';
(function (root) {
  const parsed = new Map();

  function domainFromAddress(value) {
    if (typeof value !== 'string') return '';
    const address = value.trim();
    const at = address.lastIndexOf('@');
    if (at <= 0 || at === address.length - 1 || address.slice(0, at).includes('@')) return '';
    const raw = address.slice(at + 1);
    if (!raw || /[%\x00-\x1f]/.test(raw) || /[\s<>]/.test(address.slice(0,at)) || /[\s/@\\:?#[\]<>]/.test(raw) || raw.includes('://') || /:\d/.test(raw)) return '';
    const key = raw.toLowerCase();
    if (parsed.has(key)) return parsed.get(key);
    let result = '';
    try {
      const hostInput = raw.endsWith('.') ? raw.slice(0, -1) : raw;
      if (hostInput && !hostInput.includes('..')) {
        const host = new URL('http://' + hostInput + '/').hostname.toLowerCase();
        if (host.length <= 253 && host.includes('.') && host.split('.').every(label =>
          /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label))) result = host;
      }
    } catch (_) {}
    parsed.set(key, result);
    return result;
  }

  function domain(message) { return message ? domainFromAddress(message.fromAddr) : ''; }

  const legacyID = '0'.repeat(32);
  function accountKey(user) {
    return (user || '').trim().toLowerCase().replace(/@(icloud|mac|me)\.com$/,'@icloud.com');
  }

  function ensure(state) {
    const owner = state.user || '';
    const prior = state.domainReview;
    if (!prior || typeof prior !== 'object' || Array.isArray(prior) ||
        (typeof prior.account === 'string' && prior.account !== owner && accountKey(prior.account) !== accountKey(owner))) {
      state.domainReview = { version: 1, decisions: {}, known: {}, cursor: { valid: '', uid: 0 }, seeded: false };
    }
    const review = state.domainReview;
    if (!review.decisions || typeof review.decisions !== 'object') review.decisions = {};
    if (!review.known || typeof review.known !== 'object') review.known = {};
    if (!review.restoredFamiliar || typeof review.restoredFamiliar !== 'object' || Array.isArray(review.restoredFamiliar)) {
      review.restoredFamiliar = {};
    }
    if (!review.cursor || typeof review.cursor !== 'object') review.cursor = { valid: '', uid: 0 };
    review.account = owner;
    if (review.version !== 2 || !review.records || typeof review.records !== 'object' || Array.isArray(review.records)) {
      review.records = {};
      // A legacy 'pending' might be an automatically held message. Only the
      // two explicit choices can migrate. Never upload known sender history.
      for (const [value,decision] of Object.entries(review.decisions)) {
        const host=normalizeDomain(value);
        if (!['allowed','declined'].includes(decision) || !host) continue;
        if (value !== host) delete review.decisions[value];
        const legacy={host,decision,ms:1,id:legacyID};
        if (newer(legacy,review.records[host])) {
          review.records[host] = legacy;
          review.decisions[host] = decision;
        }
      }
      review.version = 2;
    }
    return review;
  }

  function ownAddresses(state) {
    return new Set([state.user, ...(Array.isArray(state.aliases) ? state.aliases : [])]
      .filter(value => typeof value === 'string').map(value => value.trim().toLowerCase()).filter(Boolean));
  }

  function isOwn(state, message) {
    return typeof message.fromAddr === 'string' && ownAddresses(state).has(message.fromAddr.trim().toLowerCase());
  }

  function recordKnown(review, value) {
    if (value && !Object.hasOwn(review.known, value)) review.known[value] = true;
  }

  function initialize(state) {
    const review = ensure(state);
    if (!review.seeded) {
      for (const message of state.rows || []) {
        if (['Trash','Junk','Sent','Drafts','Local'].includes(message.box) || isOwn(state, message)) continue;
        recordKnown(review, domain(message));
      }
      review.seeded = true;
    }
    return review;
  }

  function ingest(state, folder, page, older = false) {
    const review = initialize(state);
    const rows = Array.isArray(page && page.rows) ? page.rows : [];
    if (folder !== 'Inbox') {
      if (!['Trash','Junk','Sent','Drafts','Local'].includes(folder)) {
        for (const m of rows) if (!isOwn(state,m)) recordKnown(review,domain(m));
      }
      return review;
    }

    const valid = String(page && page.valid || '');
    const uidRows = rows.filter(message => Number.isFinite(Number(message.uid)) && Number(message.uid) > 0);
    const pageMax = uidRows.reduce((max, message) => Math.max(max, Number(message.uid)), 0);
    const savedInbox = (state.rows || []).filter(message => message.box === 'Inbox');
    const hasSavedSnapshot = savedInbox.length > 0 || !!state.pages?.Inbox?.valid;
    const sameValidityRows = savedInbox.filter(message => String(message.valid || '') === valid && Number.isFinite(Number(message.uid)));
    const freshBootstrap = !review.seededInbox && !hasSavedSnapshot && !review.cursor.valid && !older;

    for (const message of rows) {
      const host = domain(message);
      if (!host || isOwn(state, message)) continue;
      // Only the original unreviewed history can establish a known domain.
      // An existing pending or declined decision wins over later history.
      if (freshBootstrap) {
        recordKnown(review, host);
      } else if (older) {
        if (!Object.hasOwn(review.decisions, host)) recordKnown(review, host);
      } else if (valid !== review.cursor.valid || Number(message.uid) > Number(review.cursor.uid || 0)) {
        if (!Object.hasOwn(review.known, host) && !Object.hasOwn(review.decisions, host)) review.decisions[host] = 'pending';
      }
    }

    const previousMax=sameValidityRows.reduce((max,m)=>Math.max(max,Number(m.uid)||0),0);
    if (!review.cursor.valid || valid !== review.cursor.valid) {
      review.cursor = { valid, uid: Math.max(pageMax, previousMax) };
    } else {
      review.cursor.uid = Math.max(Number(review.cursor.uid) || 0, pageMax, ...sameValidityRows.map(message => Number(message.uid) || 0));
    }
    review.seededInbox = true;
    return review;
  }

  function status(state, message) {
    if (!message || message.box !== 'Inbox') return 'allowed';
    const host = domain(message);
    if (!host || isOwn(state, message)) return 'allowed';
    const review = ensure(state);
    if (familiar(state, host)) return 'allowed';
    return choice(state, message);
  }

  function choice(state, message) {
    const host = domain(message);
    const decisions = ensure(state).decisions;
    return host && Object.hasOwn(decisions, host) ? decisions[host] : 'pending';
  }

  function familiar(state, host) {
    const review = ensure(state);
    return Object.hasOwn(review.known, host) && (!Object.hasOwn(review.decisions, host) ||
      (review.decisions[host] === 'pending' && Object.hasOwn(review.restoredFamiliar, host) &&
        review.restoredFamiliar[host] === review.records[host]?.id));
  }

  function normalizeDomain(value) {
    if (typeof value !== 'string' || !value || /[@\s/\\:?#[\]<>]/.test(value) || value.includes('://') || /:\d/.test(value)) return '';
    return domainFromAddress('x@' + value);
  }

  function decide(state, value, decision, {restoreFamiliar = false} = {}) {
    const review = initialize(state);
    const host = normalizeDomain(value);
    if (!host || !['allowed', 'declined', 'pending'].includes(decision)) return false;
    const ms = Math.max(Date.now(), (review.records[host]?.ms || 0) + 1);
    review.records[host] = {host,decision,ms,id:crypto.randomUUID().replaceAll('-','')};
    review.decisions[host] = decision;
    delete review.restoredFamiliar[host];
    if (decision === 'pending' && restoreFamiliar && Object.hasOwn(review.known, host)) {
      // Tie the local Inbox exception to this revocation. It is never sent to iCloud.
      review.restoredFamiliar[host] = review.records[host].id;
    }
    return true;
  }

  function valid(record) {
    if (!record || typeof record !== 'object') return false;
    const {host,decision,ms,id} = record;
    return !!host && normalizeDomain(host) === host && ['allowed','declined','pending'].includes(decision) &&
      Number.isSafeInteger(ms) && ms >= 1 && ms <= Date.now() + 86400000 &&
      typeof id === 'string' && /^[0-9a-f]{32}$/.test(id) &&
      (ms === 1 ? id === legacyID && decision !== 'pending' : id !== legacyID);
  }

  function newer(a,b) {
    if (!b || a.ms !== b.ms) return !b || a.ms > b.ms;
    return a.id !== b.id ? a.id > b.id : a.decision > b.decision;
  }

  function records(state) {
    const review = ensure(state);
    return Object.values(review.records).filter(valid).map(({host,decision,ms,id})=>({host,decision,ms,id}));
  }

  function merge(state, incoming) {
    const review = ensure(state);
    let changed = false;
    for (const item of incoming) {
      if (!valid(item) || !newer(item,review.records[item.host])) continue;
      const {host,decision,ms,id} = item;
      review.records[host] = {host,decision,ms,id};
      review.decisions[host] = decision;
      delete review.restoredFamiliar[host];
      changed = true;
    }
    return changed;
  }

  function domains(state, decision) {
    const decisions = ensure(state).decisions;
    return Object.keys(decisions).filter(host => Object.hasOwn(decisions, host) && decisions[host] === decision).sort();
  }

  const api = { domain, initialize, ingest, status, choice, familiar, decide, domains, records, merge };
  root.domainGate = api;
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
})(typeof window !== 'undefined' ? window : globalThis);
