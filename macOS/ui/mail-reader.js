const mailReader = (() => {
 const formats = new Map(), pending = new Set(), failures = new Map();
 let active = '', plain = false, images = null, loading = false, imageError = false, autoTried = false, lastPolicy = null;
 const id = m => domainEpoch + '/' + key(m) + '/' + (m.valid ?? '');
 const senderDecision = m => {
  const host = m && domainGate.domain(m);
  if (!host) return 'unapproved';
  if (m.box === 'Inbox') return domainGate.status(state, m);
  return state.domainReview?.decisions?.[host] || 'unapproved';
 };
 const opening = m => connected && m.uid && (m.partial || m.htmlAvailable !== false) &&
  !formats.has(id(m)) && ((liveMailReady && !offline) || searchSession()?.pages.get(m.box)?.rows?.includes(m));

 function select(m) {
  const next = m ? id(m) : '';
  if (active === next) return;
  active = next;
  plain = false;
  images = null;
  loading = false;
  imageError = false;
  autoTried = false;
  lastPolicy = null;
  failures.delete(next);
 }

 async function open(m) {
  const identity = id(m);
  if (pending.has(identity)) return;
  pending.add(identity);
  try {
   const {rich, ...result} = await api('open', refs(m));
   if (id(m) !== identity) return;
   if (id(result) !== identity) throw Error('Message changed. Please refresh.');
   const saved = state.rows.find(v => id(v) === identity);
   for (const row of new Set([m, saved, searchRows().find(v => id(v) === identity)])) {
    if (row) Object.assign(row, result, {read: row.read, flagged: row.flagged});
   }
   formats.set(identity, rich || null);
   if (formats.size > 4) formats.delete(formats.keys().next().value);
   if (saved) save().catch(() => {});
  } catch (error) {
   if (active !== identity) return;
   failures.set(identity, error.message);
  } finally {
   pending.delete(identity);
   if (active === identity && current() && id(current()) === identity) reader();
  }
 }

 function markup(m) {
  const format = formats.get(id(m));
  const show = !!format && !plain;
  const failure = failures.get(id(m));
  const status = opening(m) && failure
   ? '<div class="source">' + esc(failure) + ' ' + action('retryFormat', 'Retry') + '</div>'
   : m.partial
    ? '<div class="source">' + (opening(m) ? 'Loading the full message…' : 'This saved copy is incomplete. ' + action('account', 'Connect to load the rest')) + '</div>'
    : '';
  const policy = senderDecision(m);
  if (active === id(m) && lastPolicy !== policy) {
   images = null;
   loading = false;
   imageError = false;
   autoTried = false;
   lastPolicy = policy;
  }
  const approved = policy === 'allowed';
  const declined = policy === 'declined';
  const canLoad = show && !declined && window.lumenClient?.remoteImages !== false && format.remote.length && !images && !loading && !imageError;
  const remote = canLoad && !approved ? '<button class="stroke" data-do="mailImages" title="Loading images may tell the sender you opened this message">Load remote images</button>' : '';
  const controls = format ? '<div class="format-controls">' +
   action('mailFormat', plain ? 'Show formatted' : 'Show plain text', 'stroke') + remote +
   (show && (loading || imageError) ? '<span role="status">' + (loading ? 'Loading images…' : 'Some remote images could not be loaded.') + '</span>' : '') +
   '</div>' : '';
  return controls + (show
   ? '<iframe id="mail-content" title="Formatted message" sandbox="allow-same-origin" referrerpolicy="no-referrer"></iframe>'
   : '<div class="message" dir="auto">' + messageText(m) + '</div>') + status;
 }

 function mount(m) {
  const identity = id(m);
  const frame = $('mail-content');
  const format = formats.get(identity);
  const approved = senderDecision(m) === 'allowed';
  if (approved && format?.remote.length && !images && !loading && !autoTried && !plain) {
   autoTried = true;
   queueMicrotask(() => handle('mailImages', m));
  }
  if (opening(m) && !failures.has(identity)) open(m);
  if (!frame || !format) return;
  frame.addEventListener('load', () => {
   const doc = frame.contentDocument;
   if (!doc?.querySelector('meta[data-mail-content]') || !frame.isConnected) return;
   const css = doc.createElement('style');
   css.textContent = format.css;
   doc.head.append(css);
   for (const img of doc.querySelectorAll('img')) {
    const src = img.hasAttribute('data-mail-cid')
     ? format.embedded[Number(img.dataset.mailCid)]
     : img.hasAttribute('data-mail-image') && images?.[Number(img.dataset.mailImage)];
    if (src && /^data:image\/(png|jpeg|gif|webp);base64,/.test(src)) img.src = src;
   }
   const layout = doc.getElementById('mail-layout');
   const tables = Array.from(doc.querySelectorAll('table'), table =>
    [table, table.style.getPropertyValue('width'), table.style.getPropertyPriority('width')]);
   let viewportWidth = 0;
   const resize = () => {
    if (!frame.isConnected) return;
    const available = layout.clientWidth;
    if (available !== viewportWidth) {
     viewportWidth = available;
     // WebKit can ignore max-width on tables with a fixed width attribute.
     for (const [table, width, priority] of tables) {
      table.style.setProperty('width', width, priority);
      if (table.offsetWidth > available) table.style.setProperty('width', '100%', 'important');
     }
    }
    frame.style.height = Math.min(30000, Math.ceil(doc.body.getBoundingClientRect().height) + 1) + 'px';
   };
   doc.addEventListener('load', resize, true);
   doc.addEventListener('error', resize, true);
   frame.resizeMail = resize;
   resize();
   doc.addEventListener('click', event => {
    const link = event.target.closest('a');
    if (!link) return;
    event.preventDefault();
    if (event.isTrusted && link.dataset.mailLink && active === identity) {
     api('link', {url: link.dataset.mailLink}).catch(fail);
    }
   });
   doc.addEventListener('auxclick', event => { if (event.target.closest('a')) event.preventDefault(); });
   doc.addEventListener('contextmenu', event => { if (event.target.closest('a')) event.preventDefault(); });
  });
  frame.srcdoc = '<!doctype html><html><head><meta charset="utf-8" data-mail-content>' +
   '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; style-src \'unsafe-inline\'; img-src data:; base-uri \'none\'; form-action \'none\'">' +
   '<meta name="viewport" content="width=device-width, initial-scale=1">' +
   '<style>html{color-scheme:light}body{margin:0;padding:12px;box-sizing:border-box;background:white;color:#242424;font:15px/1.45 -apple-system,sans-serif;overflow-wrap:anywhere;display:flow-root}a{color:#1654a4}img{max-width:100%!important;object-fit:contain}img:not([src]){height:auto!important}pre{white-space:pre-wrap}table{max-width:100%!important}#mail-layout{max-width:100%;overflow-x:auto}</style></head>' +
   '<body><div id="mail-layout">' + format.body + '</div></body></html>';
 }

 async function handle(op, m) {
  const identity = id(m);
  if (op === 'mailFormat') { plain = !plain; reader(); return; }
  if (op === 'retryFormat') { failures.delete(identity); reader(); return; }
  const format = formats.get(identity);
  if (!format?.remote.length || loading || images || plain) return;
  loading = true;
  imageError = false;
  reader();
  try {
   const response = await api('mailImages', {urls: format.remote});
   if (active !== identity || !loading) return;
   images = response;
   imageError = images.some(data => !data);
  } catch {
   if (active !== identity || !loading) return;
   imageError = true;
  } finally {
   if (active === identity && loading) { loading = false; reader(); }
  }
 }

 window.addEventListener('DOMContentLoaded', () => {
  new ResizeObserver(() => $('mail-content')?.resizeMail?.()).observe($('reader'));
 }, {once: true});
 return {select, markup, mount, handle};
})();
