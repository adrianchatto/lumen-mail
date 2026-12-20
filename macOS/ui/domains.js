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

  function ensure(state) {
    if (!state.domainReview || typeof state.domainReview !== 'object') {
      state.domainReview = { version: 1, decisions: {}, known: {}, cursor: { valid: '', uid: 0 }, seeded: false };
    }
    const review = state.domainReview;
    if (!review.decisions || typeof review.decisions !== 'object') review.decisions = {};
    if (!review.known || typeof review.known !== 'object') review.known = {};
    if (!review.cursor || typeof review.cursor !== 'object') review.cursor = { valid: '', uid: 0 };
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
    if (Object.hasOwn(review.decisions, host)) return review.decisions[host];
    return Object.hasOwn(review.known, host) ? 'allowed' : 'pending';
  }

  function normalizeDomain(value) {
    if (typeof value !== 'string' || !value || /[@\s/\\:?#[\]<>]/.test(value) || value.includes('://') || /:\d/.test(value)) return '';
    return domainFromAddress('x@' + value);
  }

  function decide(state, value, decision) {
    const review = initialize(state);
    const host = normalizeDomain(value);
    if (!host || !['allowed', 'declined', 'pending'].includes(decision)) return false;
    review.decisions[host] = decision;
    return true;
  }

  function domains(state, decision) {
    const decisions = ensure(state).decisions;
    return Object.keys(decisions).filter(host => Object.hasOwn(decisions, host) && decisions[host] === decision).sort();
  }

  const api = { domain, initialize, ingest, status, decide, domains };
  root.domainGate = api;
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
})(typeof window !== 'undefined' ? window : globalThis);
