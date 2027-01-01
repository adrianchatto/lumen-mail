'use strict';
window.senderReview = (() => {
 const esc = value => String(value ?? '').replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll("'", '&#39;');
 const approvalCopy = 'Allow loads remote images automatically when you open formatted messages online. This can tell the sender you’ve opened the message. Your choice covers everyone at that domain and syncs through iCloud Mail.';
 const button = (decision, domain, manage, label) => '<button class="sr-action ' + (decision === 'allowed' ? 'sr-accept' : 'sr-decline') + '" data-do="decideDomain" data-domain="' + esc(domain) + '" data-decision="' + decision + '"' + (manage ? ' data-manage="true"' : '') + '>' + esc(label) + '</button>';

 function banner(mail) {
  const domain = domainGate.domain(mail);
  const status = domainGate.status(state, mail);
  if (!domain || status === 'allowed') return '';
  const declined = status === 'declined';
  const count = state.rows.filter(item => domainGate.domain(item) === domain && domainGate.status(state, item) === status).length;
  const title = declined ? 'DECLINED SENDER' : 'NEW SENDER';
  const copy = 'Allowing lets messages from this domain appear in your inbox immediately. ' + approvalCopy;
  return '<section class="sender-review ' + (declined ? 'is-declined' : '') + '" aria-label="' + title + '">' +
   '<div class="sr-mark">' + (declined ? '↘' : '✦') + '</div><div class="sr-copy"><div class="sr-eyebrow">' + title + ' · ' + count + ' MESSAGE' + (count === 1 ? '' : 'S') + '</div>' +
   '<strong>' + esc(domain) + '</strong><p>' + copy + '</p></div><div class="sr-actions">' +
   (declined ? button('allowed', domain, false, 'Allow again') : button('allowed', domain, false, 'Allow domain') + button('declined', domain, false, 'Decline domain')) +
   '</div></section>';
 }

 function syncWarning(className='') {
  if(!domainSyncError) {
   if(!domainFailures)return '';
   return '<div class="'+className+'" role="status"><span>Sender choices will retry automatically.</span> '+action('retryDomainSync','Retry')+'</div>';
  }
  const copy={
   auth:'Update iCloud sign-in to sync sender choices.',
   throttled:'iCloud is limiting sender sync. Try again later.',
   network:'Sender choices haven’t synced. Check your connection.',
   open:'Couldn’t open sender storage in iCloud.',
   read:'Couldn’t read sender choices from iCloud.',
   write:'Couldn’t save sender choices to iCloud.',
   verify:'Couldn’t verify sender choices in iCloud.',
   server:'Sender choices haven’t synced with iCloud.'
  };
  return '<div class="'+className+'" role="status"><span>'+esc(copy[domainSyncError])+'</span> '+
   action('retryDomainSync',domainSyncError==='auth'?'Update sign-in':'Retry')+'</div>';
 }

 function manage() {
  const rows = domainGate.domains(state, 'allowed').map(domain => [domain, 'allowed'])
   .concat(domainGate.domains(state, 'declined').map(domain => [domain, 'declined']))
   .sort((a, b) => a[0].localeCompare(b[0]));
  const list = rows.map(([domain, status]) => '<div class="sr-domain" data-domain-name="' + esc(domain.toLowerCase()) + '"><div><strong>' + esc(domain) + '</strong><small>' +
   (status === 'allowed' ? 'Allowed' : 'Declined') + '</small></div>' + (status === 'allowed' ? button('declined', domain, true, 'Decline') : button('allowed', domain, true, 'Allow again')) + button('pending',domain,true,'Review again') + '</div>').join('');
  modal('<div class="sr-manage-head"><div><div class="sr-eyebrow">SENDER DOMAINS</div><h3>Domain decisions</h3></div><button class="icon" data-do="close" aria-label="Close">×</button></div>' +
   '<p class="sr-manage-intro">' + approvalCopy + '</p>' +
   syncWarning('sr-sync') +
   '<input class="sr-filter" type="search" placeholder="Filter domains" aria-label="Filter domains" data-sender-filter>' +
   '<div class="sr-domain-list">' + (rows.length ? list + '<div class="sr-no-match" hidden>No matching decisions.</div>' : '<div class="sr-empty">No saved domain decisions yet.</div>') + '</div>');
  const input = document.querySelector('[data-sender-filter]');
  if (input) input.addEventListener('input', () => {
   const query = input.value.trim().toLowerCase();
   let visible = 0;
   document.querySelectorAll('.sr-domain').forEach(row => {
    const show = row.dataset.domainName.includes(query);
    row.hidden = !show;
    if (show) visible++;
   });
   const noMatch = document.querySelector('.sr-no-match');
   if (noMatch) noMatch.hidden = visible > 0 || !query;
  });
 }

 function settings() {
  return '<button class="sr-settings" data-do="manageDomains">Manage sender domains <span>›</span></button>';
 }
 function actions(mail){
  if(mail.box!=='Inbox'||senders().some(v=>v.toLowerCase()===mail.fromAddr?.toLowerCase()))return '';
  const domain=domainGate.domain(mail);
  if(!domain)return '';
  const decision=domainGate.status(state,mail);
  const canAllow=domainGate.choice(state,mail)!=='allowed';
  return '<small class="sr-menu-domain">'+esc(domain)+'</small>'+
   (canAllow?'<p class="sr-menu-copy">'+approvalCopy+'</p>'+button('allowed',domain,false,'Allow domain'):'')+
   (decision==='declined'?'':button('declined',domain,false,'Decline domain'))+
   (decision==='pending'?'':button('pending',domain,false,'Review again'));
 }
 function confirmAllow(domain, manage, undoID = '') {
  modal('<h3>Allow mail from '+esc(domain)+'?</h3><p id="allow-domain-details">Messages from this domain can appear in your inbox immediately. '+
   approvalCopy+'</p><button class="primary" data-do="confirmDomain" data-domain="'+esc(domain)+'" data-manage="'+manage+'" data-undo-id="'+esc(undoID)+'">Allow domain</button>'+
   action('close','Cancel','stroke'));
  $('overlay').firstElementChild.setAttribute('aria-describedby','allow-domain-details');
 }
 async function handle(op, el) {
  if (op==='undoDomain') {
   const change=lastDomainChange;
   if (change?.previous==='allowed') return confirmAllow(change.host,true,change.id);
   return undoDomain();
  }
  const {domain, decision, manage, undoId} = el.dataset;
  if (op==='confirmDomain') {
   const overlay=$('overlay');
   if (overlay.hidden||!overlay.contains(el)) return;
   closeDialog();
   return undoId ? undoDomain(undoId) : applyDomain(domain,'allowed',manage==='true');
  }
  if (decision==='allowed') return confirmAllow(domain,manage==='true');
  return applyDomain(domain,decision,manage==='true');
 }
 return { banner, manage, settings, actions, syncWarning, handle };
})();
