'use strict';
const $=id=>document.getElementById(id), bridge=window.webkit.messageHandlers.lumen;
const connectionLabels={
 'auth-rejected':'iCloud sign-in rejected','password-expired':'iCloud password expired',
 'imap-throttled':'iCloud sign-in limited','imap-unavailable':'iCloud Mail unavailable',
 'imap-session-lost':'iCloud connection dropped','imap-connect-failed':'Could not connect to iCloud',
 'imap-protocol-error':'iCloud IMAP error'
};
let connectionIssue=null, liveMailReady=false, usernameMode='full', reconnectMode=false;
const rejectedUsernameModes=new Set();
const alternateUsername=()=>usernameMode==='full'?'short':'full';
const canTryUsername=()=>connected&&connectionIssue&&
 !['password-expired','imap-throttled'].includes(connectionIssue.code)&&!rejectedUsernameModes.has(alternateUsername());
function rememberUsername(result) {
 if(['full','short'].includes(result.usernameMode))usernameMode=result.usernameMode;
 rejectedUsernameModes.clear();
}
const signInPaused=()=>['auth-rejected','password-expired','imap-throttled'].includes(connectionIssue?.code);
function applyConnectionFailure(result) {
 connectionIssue=Object.assign(new Error(result.message),{code:result.connectionFailure,phase:result.phase});
 offline=true;
 liveMailReady=false;
 if(loaded)sidebar();
 return connectionIssue
}
async function api(action,data={}) {
 const result=await bridge.postMessage({...data,action});
 if(action==='domainSync')return result;
 if(result?.connectionFailure&&(action==='zenPreferences'||(action==='page'&&data.query)))throw Error(result.message);
 if(result?.connectionFailure)throw applyConnectionFailure(result);
 return result
}
const paths={
review:'M3 12a9 9 0 1 0 18 0 9 9 0 1 0-18 0 M9 9a3 3 0 1 1 4 2.8c-.9.4-1 1.2-1 2.2 M12 17h.01',
declined:'M3 12a9 9 0 1 0 18 0 9 9 0 1 0-18 0 M8 12h8',
tasks:'M4 6l1.5 1.5L9 4m2 2h9M4 13l1.5 1.5L9 11m2 2h9M4 20l1.5 1.5L9 18m2 2h9',
folder:'M3 6q0-2 2-2h5l2 3h7q2 0 2 2v9q0 2-2 2H5q-2 0-2-2z',
left:'M15 6l-6 6 6 6',
settings:'M4 6h6m4 0h6M4 12h2m4 0h10M4 18h10m4 0h2 M14 6a2 2 0 1 1-4 0 2 2 0 1 1 4 0M10 12a2 2 0 1 1-4 0 2 2 0 1 1 4 0M18 18a2 2 0 1 1-4 0 2 2 0 1 1 4 0',
expand:'M14 4h6v6M20 4l-7 7M10 20H4v-6M4 20l7-7',
shrink:'M20 4l-7 7m0-6v6h6M4 20l7-7M5 13h6v6',
compose:'M14 5H5a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-9 M17 4l3 3 M19 2l3 3-11 11-4 1 1-4Z',
inbox:'M3 13l3-9h12l3 9v6a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z M3 13h5l2 3h4l2-3h5',
send:'M3 3l19 9-19 9 3-9zM6 12h16',
star:'M12 2l3.2 6.6 7.1 1-5.1 5 1.2 7.1-6.4-3.4-6.4 3.4 1.2-7.1-5.1-5 7.1-1z',
pin:'M14 3l7 7-3 1-4 4-1 5-9-9 5-1 4-4z M8.5 15.5L2 22',
clock:'M21.5 12a9.5 9.5 0 1 1-19 0 9.5 9.5 0 1 1 19 0M12 6v6l4 2',
draft:'M6 2h8l5 5v13a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2M13 2v6h6M8 12h7M8 16h5',
archive:'M3 4h18v5H3zM5 9v11h14V9M10 13h4',
trash:'M3 6h18M9 6V3h6v3M5 6l1 15h12l1-15M10 10v7M14 10v7',
junk:'M8 2h8l6 6v8l-6 6H8l-6-6V8z M12 7v6M12 17h.01',
clip:'M20 11L11 20A5.7 5.7 0 1 1 3 12l9-9a4 4 0 0 1 6 6L9 18a2.12 2.12 0 1 1-3-3l8-8',
search:'M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 1 1 15 0 M16 16l5 5',refresh:'M4 11a8 8 0 0 1 14-4l2 2m0-5v5h-5M20 13a8 8 0 0 1-14 4l-2-2m0 5v-5h5',
filter:'M3 6h18M6 12h12M9 18h6',cloud:'M7 19a5 5 0 1 1-.8-9.9A7 7 0 0 1 20 11a4.2 4.2 0 0 1-1 8Z',
more:'M5 12h.2 M12 12h.2 M19 12h.2',
down:'M6 9l6 6 6-6',up:'M6 15l6-6 6 6',right:'M9 6l6 6-6 6',
people:'M14 8a4 4 0 1 1-8 0 4 4 0 1 1 8 0 M2 20v-1a5 5 0 0 1 5-5h6a5 5 0 0 1 5 5v1M17 4q6 4 0 8M19 14q4 1 3 6',
bell:'M5 11a7 7 0 0 1 14 0v3l2 3H3l2-3zM10 20q2 3 4 0M12 4V2',
news:'M3 3h15v16a2 2 0 0 0 4 0V8h-4M3 3v16a2 2 0 0 0 2 2h15M7 7h7M7 11h7M7 15h4',
mail:'M4 5h16a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1M3 6l9 7 9-7',
open:'M3 10l9-7 9 7v10H3z M3 10l9 5 9-5',spark:'M10 3l2.4 7.6L20 13l-7.6 2.4L10 23l-2.4-7.6L0 13l7.6-2.4zM19 1v6M16 4h6',
reply:'M10 5L3 12l7 7v-5q8-1 11 5 0-10-11-10z',all:'M12 6l-6 6 6 6v-4q7 0 10 5 0-10-10-10zM7 6l-6 6 6 6',
forward:'M14 5l7 7-7 7v-5Q6 13 3 19q0-10 11-10z',minus:'M5 12h14',x:'M6 6l12 12M6 18L18 6',check:'M4 12l5 5L20 6',link:'M10 13a5 5 0 0 0 7 0l4-4a5 5 0 0 0-7-7l-2 2 M14 11a5 5 0 0 0-7 0l-4 4a5 5 0 0 0 7 7l2-2',
download:'M12 3v12m-5-5 5 5 5-5M4 15v5h16v-5',list:'M4 6h1m4 0h12M4 12h1m4 0h12M4 18h1m4 0h12'
};
const esc=v=>String(v??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;').replaceAll("'",'&#39;');
function icon(name,size=18){return '<i><svg width="'+size+'" height="'+size+'" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="'+(name==='more'?4:1.8)+'" stroke-linecap="round" stroke-linejoin="round"><path d="'+(paths[name]||paths.mail)+'"/></svg></i>'}
document.querySelectorAll('[data-i]').forEach(i=>i.outerHTML=icon(i.dataset.i));
const button=(op,glyph,title,cls='')=>'<button class="icon '+cls+'" data-do="'+op+'" title="'+esc(title)+'" aria-label="'+esc(title)+'">'+icon(glyph)+'</button>';
const action=(op,label,cls='',glyph='')=>'<button data-do="'+op+'" class="'+cls+'">'+(glyph?icon(glyph,16):'')+esc(label)+'</button>';
const empty=(name,title,info='')=>'<div class="empty">'+icon(name,30)+'<strong>'+esc(title)+'</strong>'+esc(info)+'</div>';
const tones=[['#fcebd8','#9f5521'],['#ffe7dd','#b5512e'],['#ebe4ff','#7446c6'],['#d7f4ef','#087b70'],['#ffe5ef','#b33d6e'],['#fcecc6','#946515'],['#e6eddb','#4b6f34']];
function avatar(name){
 let idx=Array.from(name||'').reduce((n,c)=>(n*31+c.codePointAt(0))%tones.length,1);
 let [a,b]=tones[idx],words=(name||'?').split('@')[0].trim().split(/[ ._-]+/).filter(Boolean);
 let initials=words.slice(0,2).map(s=>Array.from(s)[0]).join('').toUpperCase();
 return '<div class="av" style="--tint:'+a+';--shade:'+b+'">'+esc(initials||'?')+'</div>'
}
const nav={Inbox:'inbox',Review:'review',Pins:'pin',Snoozed:'clock',Sent:'send',Drafts:'draft',Archive:'archive',Junk:'junk',Trash:'trash',Unread:'mail',Attachments:'clip'};
const groups={Pinned:['pin','#d65b26'],People:['people','#188c81'],Notifications:['bell','#8660df'],Newsletters:['news','#d97a20']};
const categories=['People','Notifications','Newsletters'];
const category=m=>{
 let addr=(m.fromAddr||'').toLowerCase(),s=addr+' '+m.subject;
 if(categories.includes(state.rules[addr]))return state.rules[addr];
 if(/receipt|statement|security|login|sign.in|invoice|your order|dispatch|code\b|alert|password|verification|purchase|shipping|delivery|notification|linkedin\.com|calendar|meeting|invitation|payment/i.test(s))return 'Notifications';
 if(m.listMail||/newsletter|digest|promot|weekly|deals?|sale\b|offers?|discount|save \d|% off|etsy\.|amazon\.|updates@|@e\.|@email\.|marketing|substack|news\.|news@|unsubscribe/i.test(s+' '+m.body.slice(-1100)))return 'Newsletters';
 return /no.?reply|do.?not.?reply|automated|@mail\.|accounts@|support@|info@|service@/i.test(addr)?'Notifications':'People'
};
const when=(v,full=false)=>{
 if(!v)return '';
 const d=new Date(v),now=new Date(),time=d.toLocaleTimeString('en-GB',{hour:'2-digit',minute:'2-digit'});
 if(full)return d.toLocaleDateString('en-GB',{day:'numeric',month:'short',year:'numeric'})+' · '+time;
 if(d.toDateString()===now.toDateString())return time;
 now.setDate(now.getDate()-1);if(d.toDateString()===now.toDateString())return 'Yesterday';
 return d.toLocaleDateString('en-GB',{day:'numeric',month:'short',...(new Date().getFullYear()===d.getFullYear()?{}:{year:'2-digit'})})
};
let queuedBox=null;
let state={rows:[],rules:{},snooze:{},pins:{},drafts:[],pages:{},aliases:[],theme:'system',markReadOnArchive:true,smart:true,synced:0}, connected=false,box='Inbox',filter='All',shown=[],selected='',collapsed=new Set(),editing=null,attachments=[],syncing=false,busy=false,loaded=false,offline=false;
const key=m=>m.box+'/'+m.id+'/'+(m.uid||m.snapshotID||'');
const current=()=>shown.find(m=>key(m)===selected);
// IMAP identity survives a change in the parsed header or cached body.
const pinKey=m=>m.uid&&m.valid?JSON.stringify([state.user||'',m.box,String(m.valid),String(m.uid)]):key(m);
const isPin=m=>state.pins[pinKey(m)]??state.pins[key(m)]??m.flagged;
function migratePin(m){
 const old=key(m),id=pinKey(m);
 if(old!==id && Object.hasOwn(state.pins,old)){
  if(!Object.hasOwn(state.pins,id))state.pins[id]=state.pins[old];
  delete state.pins[old];
 }
}
const snoozeWake = m => {
 if(m.box !== 'Inbox') return 0;
 const shared = /^\$LumenSnooze-v1-[0-9]{1,13}-([0-9]{1,10})$/i.exec(m.snoozeKeyword || '');
 return shared ? Number(shared[1]) * 1000 : state.snooze[key(m)] || 0;
};
const sleepy = m => snoozeWake(m) > Date.now();
const fieldIDs=['to','cc','bcc','subject','body'];
const query=()=>$('search').value.trim().toLowerCase();
const realBox=()=>box.startsWith('folder:')?box.slice(7):standardFolders.includes(box)?box:'Inbox';
const merge=(a,b)=>{let seen=new Set();return [...a,...b].filter(m=>!seen.has(key(m))&&seen.add(key(m)))};
const localDraft=d=>({...d,box:'Local',name:d.to||'New message',fromAddr:state.user,to:[d.to],cc:[d.cc],files:[],read:true,links:[]});
let toastID;
function toast(msg,op,label){
 clearTimeout(toastID);$('toast').innerHTML=esc(msg)+(op?action(op,label):'');$('toast').hidden=false;
 toastID=setTimeout(()=>$('toast').hidden=true,op?7600:5200);
}
const fail=e=>toast(e.message||String(e));
async function save(){
 if(!loaded)return;
 try{await api('save',{state})}catch(e){toast('Unable to save locally. '+e.message);throw e}
}
function menu(el,html){
 let pop=$('pop');pop.innerHTML=html;pop.hidden=false;
 let r=el.getBoundingClientRect();
 pop.style.left=Math.max(8,Math.min(innerWidth-pop.offsetWidth-10,r.left))+'px';
 pop.style.top=Math.max(8,r.bottom+pop.offsetHeight+8>innerHeight?r.top-pop.offsetHeight-6:r.bottom+5)+'px';
}
function sidebar(){
 const all=state.rows.filter(mailVisible),available=all.filter(isAccepted);
 const pending=domainGroups(all.filter(m=>domainGate.status(state,m)==='pending'));
 let nums={Review:pending.size,Inbox:available.filter(m=>m.box==='Inbox'&&!m.read&&!sleepy(m)).length,Pins:available.filter(m=>isPin(m)&&!['Junk','Trash'].includes(m.box)).length,Snoozed:available.filter(sleepy).length,Drafts:state.drafts.length+available.filter(m=>m.box==='Drafts').length};
 $('folders').innerHTML=zen.navHTML()+Object.entries(nav).map(([k,v])=>(k==='Sent'?'<div class="cap">Mailboxes</div>':k==='Unread'?'<div class="cap">Quick views</div>':'')+action('nav-'+k,k,'nav'+((box===k||k==='Review'&&box==='Declined')&&!query()?' active':''),v).replace('</button>',(nums[k]?'<small>'+nums[k]+'</small>':'')+'</button>')).join('');
 for(const el of $('folders').querySelectorAll('.nav')){
  const name=el.dataset.do.slice(4);
  if(standardFolders.includes(name))el.dataset.folder=name;
  if(name==='Review'){
   el.title='Review new sender domains';
   el.classList.toggle('waiting',pending.size>0);
  }
 }
 $('account').innerHTML='<button class="person" data-do="account"><div class="cloud">'+icon('cloud',21)+'</div><div><b>iCloud Mail</b><small class="cut">'+esc(state.user||'Set up your account')+'</small></div>'+icon('more',16)+'</button>'+(connected?'<div class="connected"><span class="dot" style="'+(offline?'background:#f29c47':'')+'"></span>'+(offline?(connectionLabels[connectionIssue?.code]||'Refresh needed'):'Connected')+'</div>':action('account','Connect for live mail','connect'));
}
function matchesFilter(m){
 if(filter==='Unread')return !m.read||key(m)===selected;
 if(filter==='Attachments')return m.files.length>0;
 if(filter==='Pinned')return isPin(m);
 return true;
}
let mailSearch=null, searchTimer=null;
function resetSearch(){
 clearTimeout(searchTimer);
 searchTimer=null;
 mailSearch=null;
}
function searchSession(){
 const term=query(),account=state.user;
 if(mailSearch&&(mailSearch.term!==term||mailSearch.view!==box||mailSearch.account!==account))resetSearch();
 if(term&&!mailSearch)mailSearch={term,view:box,account,pages:new Map(),linked:null};
 return mailSearch;
}
function searchRows(){
 const s=searchSession();
 if(!s)return [];
 return [...(s.linked?[s.linked]:[]),...Array.from(s.pages.values()).flatMap(page=>page.rows||[])];
}
function removeSearchRows(ids){
 const s=searchSession();
 if(!s)return;
 if(s.linked&&ids.has(key(s.linked)))s.linked=null;
 for(const page of s.pages.values())if(page.rows)page.rows=page.rows.filter(m=>!ids.has(key(m)));
}
function searchScope(m){
 return mailVisible(m)&&(isReviewView()?domainGate.status(state,m)===(box==='Review'?'pending':'declined'):isAccepted(m));
}
function savedMatches(term){
 const drafts=isReviewView()?[]:state.drafts.map(localDraft);
 return state.rows.concat(drafts).filter(m=>searchScope(m)&&
  [m.subject,m.name,m.fromAddr,...m.to,...m.cc,m.body,...m.files.map(f=>f.name)].join(' ').toLowerCase().includes(term));
}
const archiveFallback=()=>standardFolders.includes(box)||box.startsWith('folder:');
const usableSearch=()=>loaded&&connected&&!!state.user&&!signInPaused()&&!isReviewView();
const searchPending=session=>Array.from(session.pages.values()).some(page=>page.pending);
function needsArchive(session,saved=savedMatches(session.term)){
 return usableSearch()&&!offline&&$('organizer').hidden&&archiveFallback()&&!session.linked&&!session.pages.has('Archive')&&
  !saved.some(matchesFilter);
}
function scheduleArchiveSearch(session,saved){
 if(!session||!needsArchive(session,saved)){
  clearTimeout(searchTimer);
  searchTimer=null;
  return;
 }
 if(searchTimer!==null||searchPending(session)||syncing||busy||activeSend)return;
 searchTimer=setTimeout(()=>{
  searchTimer=null;
  if(searchSession()===session&&needsArchive(session)&&!syncing&&!busy&&!activeSend)searchCloud('Archive',true);
 },300);
}
async function searchCloud(folder,automatic=false){
 const session=searchSession();
 if(!session||!usableSearch()||searchPending(session)||busy||activeSend)return;
 const page={pending:true};
 const epoch=changeEpoch;
 const useResult=()=>searchSession()===session&&usableSearch()&&epoch===changeEpoch&&!busy&&
  (!automatic||!savedMatches(session.term).some(matchesFilter));
 session.pages.set(folder,page);
 render(false);
 try{
  const result=await api('page',{box:folder,limit:50,query:session.term});
  if(!useResult())return;
  page.rows=result.rows.filter(m=>m.box===folder);
  page.valid=result.valid;
  page.more=result.more;
 }catch(error){
  if(useResult())page.error=error.message||'iCloud Mail could not complete this search.';
 }finally{
  page.pending=false;
  if(!page.rows&&!page.error)session.pages.delete(folder);
  if(searchSession()===session)render();
 }
}
function searchNotice(session,saved){
 const archive=session.pages.get('Archive'),folder=realBox(),currentPage=session.pages.get(folder);
 const currentLabel='iCloud '+folder;
 const statuses=[],buttons=[];
 if(filter!=='All'){
  statuses.push(esc(filter)+' only');
  buttons.push(action('filter-All','Clear filter'));
 }
 if(isReviewView())return statuses.concat(buttons).join(' ');
 for(const [which,label] of new Map([['Archive','iCloud Archive'],[folder,currentLabel]])){
  const page=session.pages.get(which);
  if(page?.pending)statuses.push('Searching '+esc(label)+'…');
  else if(page?.error)statuses.push(esc(label)+' search failed');
  else if(page?.rows)statuses.push(page.more?'50 newest '+esc(label)+' matches checked':esc(label)+' searched');
 }
 const automatic=needsArchive(session,saved);
 if(automatic)statuses.push('Searching iCloud Archive…');
 else if(!archive&&!saved.some(matchesFilter)&&archiveFallback()){
  if(!connected)statuses.push('Connect to search iCloud Archive');
  else if(offline||signInPaused())statuses.push('iCloud Archive search unavailable');
 }
 if(!statuses.length)statuses.push('Saved mail');
 if(usableSearch()&&!searchPending(session)&&!busy){
  if((!currentPage||currentPage.error)&&(folder!=='Archive'||!automatic)){
   buttons.push(action('remote',currentPage?.error?'Retry '+currentLabel:'Search '+currentLabel));
  }
  if(folder!=='Archive'&&(!archive||archive.error)&&!automatic){
   buttons.push(action('remoteArchive',archive?.error?'Retry iCloud Archive':'Search iCloud Archive'));
  }
 }else if(!connected||signInPaused()){
  buttons.push(action('account',connected?'Update sign-in':'Connect'));
 }
 return '<div class="search-notice"><span role="status">'+statuses.join(' · ')+'</span>'+
  (buttons.length?'<div class="search-actions">'+buttons.join('')+'</div>':'')+'</div>';
}
function emptySearch(session,saved){
 const pages=Array.from(session.pages.values());
 if(pages.some(page=>page.pending)||needsArchive(session,saved))return empty('search','Searching iCloud Mail…');
 const failed=pages.find(page=>page.error);
 const hidden=filter!=='All'&&(saved.length||searchRows().some(searchScope));
 if(failed)return empty('search',hidden?'No matches with this filter':'iCloud search failed',failed.error);
 if(hidden)return empty('search','No matches with this filter','Clear the filter to see other results.');
 if(pages.some(page=>page.more))return empty('search','No visible matches','Only the newest iCloud results were checked.');
 const checked=[...session.pages.entries()].filter(([,page])=>page.rows).map(([folder])=>'iCloud '+folder);
 if(checked.length)return empty('search','No matches','No results in saved mail or '+checked.join(' or ')+'.');
 return empty('search','No matches in saved mail','Try another search.');
}
function chooseRows(){
 const screening=isReviewView();
 let rows=state.rows.filter(searchScope),visible=rows.filter(m=>!['Trash','Junk'].includes(m.box));
 if(screening){ /* Already scoped by domain status. */ }
 else if(box==='Pins')rows=visible.filter(isPin);
 else if(box==='Snoozed')rows=rows.filter(sleepy);
 else if(box==='Unread')rows=visible.filter(m=>!m.read||key(m)===selected);
 else if(box==='Attachments')rows=visible.filter(m=>m.files.length);
 else {rows=rows.filter(m=>m.box===(box.startsWith('folder:')?realBox():box)&&(box!=='Inbox'||(!sleepy(m)&&!zen.held(m))));if(box==='Drafts')rows=state.drafts.map(localDraft).concat(rows)}
 if(filter!=='All')rows=rows.filter(matchesFilter);
 return rows.sort((a,b)=>box==='Snoozed'?snoozeWake(a)-snoozeWake(b):b.date-a.date)
}
function displayName(m){return m.box==='Sent'||m.box==='Drafts'?(m.to.join(', ')||'No recipient'):m.name||m.fromAddr||'Unknown sender'}
function row(m) {
 const label=displayName(m),id=key(m),local=m.box==='Local';
 const location=query()&&!local?'<span class="search-folder">'+esc(m.box)+'</span> · ':'';
 return '<div class="row '+(m.read?'':'unread ')+(id===selected?'chosen':'')+'" data-do="select" data-key="'+esc(id)+'">'+avatar(label)+'<div class="meta"><div class="flex"><div class="who cut">'+esc(label)+'</div>'+(m.files.length?icon('clip',13):'')+(isPin(m)?'<span class="pin">'+icon('pin',13)+'</span>':'')+'<span class="when">'+when(sleepy(m)?snoozeWake(m):m.date)+'</span></div><div class="sub cut">'+esc(m.subject||'(No subject)')+'</div><div class="snippet">'+location+esc(m.body.replace(/\s+/g,' ').slice(0,170)|| (m.partial?'Connect to load this message':'No message text'))+'</div></div>'+(local?'':'<div class="fast">'+button('quickpin','pin',isPin(m)?'Unpin':'Pin')+(m.box==='Inbox'?button('quickarchive','archive','Archive'):'')+'</div>')+'</div>'
}
function render(refreshReader=true){
 trackSnoozeWake();
 if(window.cancelSwipe)cancelSwipe();
 const searching=searchSession(),q=searching?.term;
 const saved=q?savedMatches(q):[];
 const smart=box==='Inbox'&&!q&&state.smart;
 const rows=q?merge(searchRows().filter(searchScope),saved).filter(matchesFilter).sort((a,b)=>b.date-a.date):chooseRows();
 scheduleArchiveSearch(searching,saved);
 const screening=isReviewView(),zero=inboxGoal();
 const sections=screening?Array.from(domainGroups(rows)):smart?Object.keys(groups).map(k=>[k,rows.filter(m=>(isPin(m)?'Pinned':category(m))===k)]).filter(a=>a[1].length):[['',rows]];
 shown=sections.flatMap(([k,v])=>isFolded(k)?[]:v);
 if(!current()) {selected=shown.length?key(shown[0]):'';refreshReader=true}
 $('heading').textContent=q?'Search':box.startsWith('folder:')?realBox():box;$('count').textContent=rows.length;
 $('filter').classList.toggle('on',filter!=='All');
 $('tabs').innerHTML=screening?reviewTabs():box==='Inbox'&&!q?action('smart','Smart',smart?'selected':'','spark')+action('all','All mail',smart?'':'selected','list'):'';
 $('notice').innerHTML=searching?searchNotice(searching,saved):filter!=='All'?esc(filter)+' only'+action('filter-All','Clear'):'';
 if(box==='Inbox'&&!q&&filter==='Unread'){
  const read=state.rows.filter(m=>m.read&&mailVisible(m)&&activeInbox(m)&&!zen.held(m)).length;
  if(read)$('notice').innerHTML='Unread only · '+read+' read hidden'+action('filter-All','Show all');
 }
 if(box==='Inbox'&&!q&&filter==='All'&&!zero){
  const count=domainGroups(state.rows.filter(m=>mailVisible(m)&&domainGate.status(state,m)==='pending')).size;
  if(count)$('notice').innerHTML=icon('review',16)+count+(count===1?' new domain':' new domains')+action('nav-Review','Review');
 }
 if(screening&&!q&&filter==='All')$('notice').innerHTML=(box==='Review'?'New domains':'Declined domains')+action('manageDomains','Manage');
 if(box==='Inbox'||screening)$('notice').insertAdjacentHTML('beforeend',senderReview.syncWarning());
 sidebar();
 const y=$('list').scrollTop;
 const list=sections.map(([k,v])=>{
  let title='';
  if(k)title=screening?domainHeader(k,v):'<button data-do="group-'+k+'" class="group '+(collapsed.has(k)?'closed':'')+'" style="--accent:'+groups[k][1]+'">'+icon(groups[k][0],16)+k+'<small>'+v.length+'</small><span class="space"></span>'+icon('down',14)+'</button>';
  return title+(isFolded(k)?'':v.map(m=>'<div class="swipeSlot">'+row(m)+'</div>').join(''))
 }).join('');
 const loadMore=!q&&(box===realBox()||box.startsWith('folder:'));
 $('list').innerHTML=(rows.length?list:searching?emptySearch(searching,saved):emptyList(zero))+
  (loadMore&&connected&&state.pages[realBox()]?.more?action('older','Load older messages','more'):loadMore&&!connected&&rows.length?action('account','Connect for more mail','more','cloud'):'');
 $('list').scrollTop=y;window.selection?.refresh();
 if(!syncing)document.querySelector('[data-do="refresh"]').classList.remove('loading');
 if(refreshReader||!current()||screening)reader();
 zen.paint();
}

function messageText(m){
 let body=m.body||(!m.partial?'No message text.':'');
 let cursor=0,spans=[];
 for(let [i,link] of (m.links||[]).entries()){
  if(!link.title||link.title.length<4)continue;
  const index=body.indexOf(link.title,cursor);
  if(index<0)continue;
  spans.push(esc(body.slice(cursor,index)));
  spans.push('<a role="link" tabindex="0" title="'+esc(link.host)+'" data-do="link-'+i+'">'+esc(link.title)+'</a>');
  cursor=index+link.title.length;
 }
 return spans.join('')+esc(body.slice(cursor))
}
function reader(){
 let m=current(),r=$('reader');
 mailReader.select(m);
 if(!m&&box==='Inbox'&&!query()&&state.rows.some(row=>zen.held(row)&&matchesFilter(row))){r.innerHTML=empty('clock','Quiet delivery','New mail is waiting for the next batch.')+action('zenRelease','Show now','more');return}
 if(!m&&inboxGoal()){r.innerHTML=goalArtwork();return}
 if(!m&&isReviewView()){r.innerHTML=empty('review','Sender review','Select a message to decide about its domain.');return}
 if(!m){r.innerHTML=empty('mail','Select a message',!connected?'Connect iCloud Mail for a live inbox.':'Use J and K to move between messages.');return}
 let local=m.box==='Local',cat=category(m),pin=isPin(m),tag=groups[cat];
 const controls=local?button('edit','compose','Edit draft')+button('deleteDraft','trash','Discard draft','danger'):
 (m.box==='Inbox'?button('archive','archive','Archive (E)'):button('restore','inbox','Move to Inbox'))+
 button('read',m.read?'mail':'open',m.read?'Mark unread (U)':'Mark read (U)')+
 button('pin','pin',pin?'Unpin (P)':'Pin (P)',pin?'on':'')+
 (m.box==='Inbox'||sleepy(m)?button('snooze','clock',sleepy(m)?'Return to inbox':'Snooze',sleepy(m)?'on':''):'')+
 (m.box==='Trash'?'':button('trash','trash','Move to Trash','danger'))+
 '<div class="sep"></div>'+button('reply','reply','Reply (R)')+button('forward','forward','Forward (F)')+button('mailMore','more','Move, create reminder or save note');
 let links=m.links?.length?'<details><summary>Links in this message ('+m.links.length+')</summary>'+m.links.map((l,i)=>'<button class="link" data-do="link-'+i+'">'+icon('link',16)+'<span class="cut">'+esc(l.title)+'</span><small class="cut">'+esc(l.host)+'</small></button>').join('')+'</details>':'';
 let files=fileShelf.markup(m.files);
 let recipients=m.to.map(v=>senders().some(a=>a.toLowerCase()===v.toLowerCase())?'me':v).join(', ');
 let sender=local?'Local draft':m.name||m.fromAddr||'Unknown sender';
 const tags='<div class="tags">'+(m.box==='Inbox'?'<button class="pill color" data-do="category" style="--accent:'+tag[1]+'">'+icon(tag[0],14)+cat+icon('down',12)+'</button>':'<span class="pill">'+(local?'Draft':esc(m.box))+'</span>')+(pin?'<span class="pill pin">'+icon('pin',12)+'Pinned</span>':'')+(sleepy(m)?'<span class="pill">Until '+when(snoozeWake(m),true)+'</span>':'')+'</div>';
 r.innerHTML='<header class="bar">'+controls+'<div class="rest">'+button('prev','up','Previous (K)')+button('next','down','Next (J)')+'</div></header><div class="scroll"><article class="letter">'+senderReview.banner(m)+tags+zen.controls(m)+'<h2>'+esc(m.subject||'(No subject)')+'</h2><div class="sender">'+avatar(sender)+'<div class="meta"><strong class="cut" title="'+esc(m.fromAddr)+'">'+esc(sender)+'</strong><button class="to" data-do="details"><span class="cut">to '+esc(recipients||'undisclosed recipients')+'</span>'+icon('down',13)+'</button></div><span class="when">'+when(m.date,true)+'</span></div>'+
 '<div class="details" id="details" hidden>From &nbsp; '+esc(m.fromAddr)+'<br>To &nbsp; '+esc(m.to.join(', '))+(m.cc.length?'<br>Cc &nbsp; '+esc(m.cc.join(', ')):'')+(m.replyTo?.length?'<br>Reply to &nbsp; '+esc(m.replyTo.join(', ')):'')+'</div>'+mailReader.markup(m)+files+links+
 '<div class="buttons">'+(local?action('edit','Edit draft','stroke','compose'):action('reply','Reply','stroke','reply')+action('replyAll','Reply all','stroke','all')+action('forward','Forward','stroke','forward'))+'</div></article></div>';
 mailReader.mount(m);
}
const refs=m=>({box:m.box,valid:m.valid,uid:m.uid});
function modal(content){$('overlay').innerHTML='<div class="dialog">'+content+'</div>';$('overlay').hidden=false}
function account(msg=connectionIssue?.message||''){
 const choice=canTryUsername()?action('tryUsername',alternateUsername()==='short'?'Try short username':'Try full email address','stroke'):'';
 modal('<div class="flex welcome"><img src="icon.png" class="app-mark" width="52" height="52" alt=""><div><strong>Buddha Mail</strong><small>Inbox zero. Inner peace.</small></div><div class="space"></div>'+button('close','x','Close')+'</div><h3>'+(connected?'iCloud Mail':reconnectMode?'Reconnect iCloud Mail':'Connect iCloud Mail')+'</h3>'+(state.user?'<div class="address">'+esc(state.user)+'</div>':'')+(msg?'<div class="source">'+esc(msg)+'</div>':'')+
 (connected?'<p>Last sync '+when(state.synced,true)+'. Buddha Mail checks your inbox every 30 seconds while active. New pins use iCloud flags. Snoozes and sender decisions sync through iCloud Mail. Smart groups and new drafts stay on this Mac.</p>'+choice+action('reconnect','Update sign-in','stroke')+action('disconnect','Disconnect this Mac','stroke'):
 '<p>'+(state.rows.length?'Saved on this Mac · '+when(state.synced||state.snapshot,true)+'. ':'')+'Use an app-specific password to read and send mail. Keep your regular Apple Account password private.</p><ol><li>Open your Apple Account and go to <b>Sign-In and Security</b>.</li><li>Choose <b>App-Specific Passwords</b> and generate one for Buddha Mail.</li><li>Enter it in the secure Mac dialog. Your login Keychain stores it.</li></ol>'+action('apple','Open Apple Account','stroke','link')+action(reconnectMode?'reconnect':'login','Enter app-specific password','primary','cloud'))+
 action('icloud','Open iCloud Mail online','more'))
}
async function login(reconnect=false){
 if(syncing)return;
 syncing=true;sidebar();$('overlay').hidden=true;
 try{
  let auth=await api(reconnect?'reconnect':'connect');
  if(!auth){if(reconnect)account();return}
  const returning=!!state.user;
  resetDomainSession();resetSearch();
  state.user=auth.user;connected=true;offline=false;liveMailReady=false;reconnectMode=false;connectionIssue=null;
  rememberUsername(auth);
  zen.ingest(auth.page,false);integrate('Inbox',auth.page);await save();
  if(!returning){box='Inbox';filter='All';$('search').value='';selected=''}
  liveMailReady=true;render();toast('Connected to iCloud Mail.');syncDomains(true);
 }catch(e){account(e.message)}
 finally{syncing=false;sidebar();scheduleArchiveSearch(searchSession())}
}
function integrate(folder,page,older=false){
 domainGate.ingest(state,folder,page,older);
 if(folder==='Inbox'&&!older)inboxTotal=page.matched??(page.more?null:page.rows.length);
 if(Array.isArray(page.boxes))state.boxes=page.boxes;
 let now=state.rows.filter(m=>m.box===folder);
 let others=state.rows.filter(m=>m.box!==folder);
 now.forEach(migratePin);
 const updated=page.rows.map(m=>{
  const identity=pinKey(m),receipt=state.pinReceipts?.[identity];
  if(receipt && (receipt.on===m.flagged || Date.now()-receipt.at>120000)){
   delete state.pinReceipts[identity];
   delete state.pins[identity];
  }
  const last=now.find(o=>o.uid===m.uid&&o.valid===m.valid&&!o.partial);
  return (last&&m.partial)?{...last,read:m.read,flagged:m.flagged,desk:m.desk,replyIDs:m.replyIDs,snoozeKeyword:m.snoozeKeyword}:m
 });
 let same=now.filter(m=>m.valid===page.valid&&m.uid);
 for(let m of updated){
  // A refresh can replace an imported row or reassign a UID. Only transfer
  // a choice when a single old and new row identify the same message.
  const prior=now.filter(v=>v.id===m.id);
  const copy=prior.length===1?prior[0]:null;
  if(!copy||key(copy)===key(m)||updated.filter(v=>v.id===m.id).length!==1)continue;
  if(!copy.snapshotID&&(!m.mid||m.mid!==copy.mid||copy.fromAddr!==m.fromAddr))continue;
  if(older&&!copy.snapshotID)continue;
  if(String(copy.valid)===String(m.valid)||copy.snapshotID){
   const from=pinKey(copy),to=pinKey(m);
   if(from!==to && Object.hasOwn(state.pins,from)&&!Object.hasOwn(state.pins,to)){
    state.pins[to]=state.pins[from];delete state.pins[from];
   }
  }
  if(copy)for(let map of [state.snooze]){
   if(key(copy) in map){if(!(key(m) in map))map[key(m)]=map[key(copy)];delete map[key(copy)]}
  }
 }
 let rows=older?merge(same,updated):merge(updated,page.more?same.filter(m=>m.uid<page.cursor):[]);
 let last=state.pages[folder];
 let contiguous=!older&&page.more&&last?.valid===page.valid&&same.some(o=>o.uid===page.cursor);
 state.pages[folder]=contiguous?last:{cursor:page.cursor||0,valid:page.valid||'',more:page.more};
 state.rows=others.concat(rows);state.synced=Date.now();updateGoal();
 const session=searchSession(),searchPage=session?.pages.get(folder);
 if(searchPage?.valid&&page.valid&&searchPage.valid!==page.valid)session.pages.delete(folder);
 else if(searchPage?.rows){
  const refreshed=new Map(updated.map(m=>[key(m),m]));
  for(const hit of searchPage.rows){
   const latest=refreshed.get(key(hit));
   if(latest)Object.assign(hit,{read:latest.read,flagged:latest.flagged});
  }
 }
}
async function sync(folder=realBox(),mode='',quiet=false){
 const tryUsername=mode==='tryUsername';
 const alternate=tryUsername?alternateUsername():null;
 const forSender=senderInboxRefresh&&folder==='Inbox'&&box==='Inbox'&&mode!=='older';
 if(!connected){if(!quiet)account();return}
 if(tryUsername?!canTryUsername():signInPaused()){if(!quiet&&connectionIssue)fail(connectionIssue);return}
 if(quiet&&offline&&mode!=='resume'&&!forSender)return;
 if(busy){queuedBox=folder;if(!quiet)toast('Refreshing after your mail changes.');return}
 if(syncing){if(!quiet)toast('Mail is updating. Please try again in a moment.');return}
 if(forSender)senderInboxRefresh=false;
 syncing=true;if(!quiet)document.querySelector('[data-do="refresh"]').classList.add('loading');
 const epoch=changeEpoch,param={box:folder,limit:50,desk:zen.on('desk')};
 if(mode==='older'){param.before=state.pages[folder].cursor;param.valid=state.pages[folder].valid}
 let previous=current();
 try {
  let page=tryUsername?await api('tryUsername',{mode:alternate}):await api('page',param);
  if(busy||epoch!==changeEpoch){queuedBox=realBox();return}
  const firstLivePage=!liveMailReady;
  offline=false;connectionIssue=null;rememberUsername(page);
  if(folder==='Inbox'&&mode!=='older')zen.ingest(page,quiet);
  integrate(folder,page,mode==='older');
  if(folder==='Inbox')await migrateSnoozes(page.rows);
  save();
  let fresh=state.rows.find(m=>key(m)===selected);
  liveMailReady=true;
  render(firstLivePage||!quiet||!!previous&&!!fresh&&(previous.read!==fresh.read||previous.flagged!==fresh.flagged));
  if(mode!=='older'&&folder==='Inbox')lastMailboxCheck=Date.now();
  if(tryUsername)syncDomains(true);
 }catch(e){
  offline=true;liveMailReady=false;
  if(e.code==='auth-rejected')rejectedUsernameModes.add(alternate||usernameMode);
  if(folder==='Inbox')inboxTotal=null;
  if(query()||(folder==='Inbox'&&box==='Inbox'&&!current()))render();
  // Keep routine connection hiccups in the account status; interrupt only for
  // a failed user refresh or an authentication/rate-limit condition that needs
  // the user to take action.
  if(!quiet||['auth-rejected','password-expired','imap-throttled'].includes(e.code))fail(e)
 }
 finally{
  syncing=false;sidebar();document.querySelector('[data-do="refresh"]').classList.remove('loading');
  if(queuedBox){let next=queuedBox;queuedBox=null;if(next===realBox())sync(next,'',true)}
  scheduleArchiveSearch(searchSession());
 }
}
function navigate(k){
 zen.stop(false);
 showMail();selection.clear();
 if(k!=='Inbox')senderInboxRefresh=false;
 if(editing)finish();
 box=k;filter='All';$('search').value='';resetSearch();selected='';$('list').scrollTop=0;render();
 if(connected&&(box===realBox()||box.startsWith('folder:')||isReviewView())){if(syncing||busy)queuedBox=realBox();else sync(realBox(),'',true)}
}
async function change(m,op){
 if(!m||m.box==='Local')return;
 if(op==='read'&&m.read)op='unread';
 return window.performMail([m],op);
}
function markDisplayedRead(){
 const opened=current();
 if(connected && opened && !opened.read && opened.uid && opened.valid && opened.box!=='Local' && !isReviewView()){
  window.performMail([opened],'read').catch(fail);
 }
}
$('reader').addEventListener('pointerdown',e=>{
 if(!e.target.closest('button,a,input,textarea'))markDisplayedRead();
});
$('reader').addEventListener('wheel',markDisplayedRead,{passive:true});
function select(id,withScroll=false){
 if(editing)finish();
 selected=id;render();
 markDisplayedRead();
 if(withScroll)document.querySelector('.chosen')?.scrollIntoView({block:'nearest'})
}
let nextSnoozeWake = 0;
function trackSnoozeWake() {
 nextSnoozeWake = state.rows.reduce((next, row) => {
  const wake = snoozeWake(row);
  return wake > Date.now() && (next === 0 || wake < next) ? wake : next;
 }, 0);
}
function acceptSharedSnooze(message, keyword) {
 message.snoozeKeyword = keyword;
 for(const row of state.rows) {
  if(key(row) === key(message) && row.valid === message.valid) row.snoozeKeyword = keyword;
 }
 delete state.snooze[key(message)];
}
async function migrateSnoozes(rows) {
 const pending = [];
 for(const message of rows) {
  const legacy = state.snooze[key(message)];
  if(!legacy) continue;
  if(message.snoozeKeyword || legacy <= Date.now()) delete state.snooze[key(message)];
  else pending.push(message);
 }
 const selected = pending.slice(0, 10);
 if(!selected.length) return;
 try {
  const response = await api('batch', {
   op: 'snooze',
   items: selected.map(m => ({...refs(m),wake:Math.ceil(state.snooze[key(m)]/1000),onlyIfUnset:true}))
  });
  response.results.forEach((result, i) => {
   if(result.ok) acceptSharedSnooze(selected[i], result.snoozeKeyword);
  });
 } catch (_) {
  // Keep the local snooze if iCloud is temporarily unavailable.
 }
}
async function setSnooze(message, wake) {
 if(!connected || offline || !message.uid) {
  toast('Reconnect to iCloud Mail before updating this snooze.');
  return;
 }
 if(busy || syncing) {
  toast('Wait for the current mailbox update, then try again.');
  return;
 }
 busy = true;
 try {
  const response = await api('batch', {op:'snooze',items:[{...refs(message),wake}]});
  const result = response.results[0];
  if(!result.ok) throw new Error(result.error);
  acceptSharedSnooze(message, result.snoozeKeyword);
  zen.snoozed(message,snoozeWake(message));
  await save();
  const savedWake = snoozeWake(message);
  if(savedWake > Date.now()) toast('Snoozed until '+when(savedWake,true),'nav-Snoozed','View');
  else toast('Returned to your inbox.');
 } finally {
  // Eligibility for Inbox Zero needs the confirmed response and a released queue.
  busy = false;
  render();
  resumeSync();
 }
}
async function later(m,n) {
 let stamp=new Date();
 if(n===1)stamp.setTime(stamp.getTime()+3600000);
 else{stamp.setDate(stamp.getDate()+(n===2?1:((8-stamp.getDay())%7||7)));stamp.setHours(9,0,0,0)}
 await setSnooze(m, Math.ceil(stamp.getTime()/1000));
}

let savingTimer,activeSend=false;
function editorSize(wide){
 document.body.classList.toggle('wide',wide);
 const b=$('expand');
 b.title=wide?'Show message list':'Expand editor';
 b.setAttribute('aria-label',b.title);
 b.innerHTML=icon(wide?'shrink':'expand')
}
function showQuote(visible){
 $('quotedText').hidden=!visible;
 $('quoteToggle').innerHTML=icon(visible?'up':'right',15)+'Original message';
 $('quoteToggle').setAttribute('aria-expanded',String(visible))
}
function outgoingBody(d){
 return d.body+(d.quote&&d.includeQuote?'\n\n'+d.quote:'')
}
function draftData(){
 if(!editing)return null;
 let draft={trackReply:$('zenTrack')?.checked,fromAddress:$('from').value,id:editing.id,mid:editing.mid,date:Date.now(),files:attachments.map(f=>f.name),
 quote:editing.quote,inheritedSubject:editing.inheritedSubject,includeQuote:$('includeQuote').checked};
 for(let k of fieldIDs)draft[k]=$(k).value;
 return draft;
}
async function persist(duringSend=false){
 if(!editing||activeSend&&duringSend!==true)return;
 let d=draftData();
 if(!fieldIDs.some(k=>d[k])&&!d.files.length&&!state.drafts.some(v=>v.id===d.id))return;
 state.drafts=[d,...state.drafts.filter(v=>v.id!==d.id)];
 await save();sidebar();if(editing?.id===d.id)$('draftStatus').textContent='Saved on this Mac';
}
function compose(kind='new',m){
 showMail();selection.clear();
 if(activeSend)return;
 if(editing){persist();clearTimeout(savingTimer)}
 let d={id:crypto.randomUUID(),mid:''};
 if(kind==='edit'){
  d=state.drafts.find(v=>v.id===m.id);
  if(!d)return;
 }else if(kind!=='new'){
  if(!m||m.box==='Local')return;
  let fwd=kind==='forward';
  let reply=m.box==='Sent'?m.to:m.replyTo?.length?m.replyTo:[m.fromAddr];
  d.to=fwd?'':reply.join(', ');
  if(kind==='replyAll'){
   let skip=[...reply,...senders()].map(s=>(s||'').toLowerCase());
   d.cc=[...new Set([...m.to,...m.cc])].filter(s=>!skip.includes(s.toLowerCase())).join(', ');
  }
  d.subject=((fwd?/^fw(d)?:/i:/^re:/i).test(m.subject)?'':fwd?'Fwd: ':'Re: ')+m.subject;
  d.inheritedSubject=d.subject;
  if(!fwd)d.mid=m.mid;
  d.quote=fwd?'---------- Forwarded message ----------\nFrom: '+m.fromAddr+'\nDate: '+when(m.date,true)+'\nSubject: '+m.subject+'\nTo: '+m.to.join(', ')+'\n\n'+m.body:
  'On '+when(m.date,true)+', '+(m.name||m.fromAddr)+' <'+m.fromAddr+'> wrote:\n'+m.body.split('\n').map(s=>'> '+s).join('\n');
  if(m.partial||fwd&&m.files.length)toast((m.partial?'Only the saved excerpt is included. ':'')+(fwd&&m.files.length?'Add any attachments manually.':''));
 }
 editing={id:d.id,mid:d.mid||'',quote:d.quote||'',inheritedSubject:d.inheritedSubject||''};
 $('quote').hidden=!editing.quote;$('quotedText').textContent=editing.quote;
 $('includeQuote').checked=d.includeQuote!==false;showQuote(false);
 attachments=(d.files||[]).map(name=>({name,id:''}));
 chooseSender(d,m);$('composeTitle').textContent=({new:'New message',edit:'Draft',reply:'Reply',replyAll:'Reply all',forward:'Forward'})[kind];
 $('reader').hidden=true;$('composer').hidden=false;zen.compose();if($('zenTrack')&&d.trackReply===false)$('zenTrack').checked=false;zen.bar();
 editorSize(state.wideEditor??(kind==='new'||kind==='edit'&&!d.quote));
 $('copies').hidden=!(d.cc||d.bcc);
 $('draftStatus').textContent='';for(let k of fieldIDs)$(k).value=d[k]||'';
 showAttachments();
 let focus=d.to?'body':'to';$(focus).focus();$(focus).setSelectionRange(0,0);
}
function showAttachments(){
 $('included').innerHTML=attachments.map((a,i)=>'<button data-do="remove-'+i+'" title="Remove file">'+icon('clip',13)+'<span class="cut">'+esc((a.id?'':'Reattach · ')+a.name)+'</span>'+icon('x',13)+'</button>').join('')
}
function finish(discard=false){
 clearTimeout(savingTimer);
 if(discard){state.drafts=state.drafts.filter(v=>v.id!==editing.id);save()}
 else persist();
 editing=null;attachments=[];$('composer').hidden=true;$('reader').hidden=false;document.body.classList.remove('wide');
 $('quotedText').textContent='';$('included').replaceChildren();
 for(let k of fieldIDs)$(k).value='';
 render(box==='Drafts')
}
async function send(override=false){
 if(!editing||activeSend||!$('overlay').hidden)return;
 const d=draftData();
 if(!d.to.trim()&&!d.cc.trim()&&!d.bcc.trim()){toast('Enter at least one recipient.');return}
 if(attachments.some(f=>!f.id)){toast('Remove and reattach saved files before sending.');return}
 if(!connected){await persist();account('Your draft is saved. Connect to iCloud, then click Send again.');return}
 if(!override&&!attachments.length&&mentionsAttachment(d)){
  modal('<div class="flex"><div class="cloud">'+icon('clip',24)+'</div><span class="space"></span>'+button('close','x','Back to message')+'</div>'+
   '<h3>Forgot an attachment?</h3><p>You mentioned an attachment, but no files are attached.</p>'+
   action('browseDisk','Attach a file','primary','clip')+action('sendAnyway','Send anyway','more'));
  $('overlay').querySelector('[data-do=browseDisk]').focus();
  return;
 }
 // Claim this send synchronously, before even the first draft save yields.
 activeSend=true;clearTimeout(savingTimer);$('composer').inert=true;
 try{
  await persist(true);
  $('draftStatus').textContent='Sending…';
  const {quote,includeQuote,inheritedSubject,...message}=d;
  const res=await api('send',{...message,body:outgoingBody(d),ids:attachments.map(f=>f.id)});
  if(res?.ok){zen.sent(d,res);finish(true);toast(res.warning||'Message sent.');if(box==='Sent')sync('Sent','',true)}
 }catch(e){fail(e)}
 finally{activeSend=false;$('composer').inert=false;$('draftStatus').textContent=editing?'Draft':' ';scheduleArchiveSearch(searchSession())}
}
async function pickAttachment(){
 const draft=editing;
 if(!draft)return;
 const chosen=await api('attach');
 if(editing!==draft||activeSend||!chosen?.length)return;
 attachments=attachments.concat(chosen);showAttachments();await persist();
}
function confirmDiscard(id){
 modal('<h3>Discard this draft?</h3><p>This removes the draft from this Mac.</p>'+action('discardYes-'+id,'Discard draft','primary')+action('close','Keep draft','more'))
}
async function run(op,el){
 let m=current(),[cmd,arg]=op.split('-');
 if(activeSend)return;
 if(op.startsWith('zen'))return zen.run(op,el,m);
 if(fileShelf.actions.has(cmd))return fileShelf.handle(cmd,arg,el);
 if(op==='browseDisk'){closeDialog();await pickAttachment();return}
 if(op==='sendAnyway'){if($('overlay').hidden||!$('overlay').contains(el))return;closeDialog();await send(true);return}
 if(op==='retryDomainSync'){await retrySenderSync();return}
 if(op==='manageDomains'){openDomainManager();return}
 if(op==='decideDomain'){await applyDomain(el.dataset.domain,el.dataset.decision,el.dataset.manage==='true');return}
 if(op==='undoDomain'){await undoDomain();return}
 if(op==='toggleDomain'){toggleDomain(el.dataset.domain);return}
 if(op==='undoMove'){window.undoMove();return}
 if(op==='Mail'){showMail();return}
 if(op==='Tasks'||op==='Notes'){showOrganizer(op);return}
 if(op==='folder'){navigate('folder:'+el.dataset.folder);return}
 if(op==='mailMore'){mailMenu(el,m);return}
 if(op==='createTask'||op==='createNote'){showOrganizer(op==='createTask'?'Tasks':'Notes',m);return}
 if(op==='moveTo'){await performMail([m],'move',el.dataset.to);return}
 if(cmd==='nav'){navigate(arg);return}
 if(cmd==='select'){select(el.dataset.key);return}
 if(cmd==='group'){if(collapsed.has(arg))collapsed.delete(arg);else collapsed.add(arg);render(false);return}
 if(op==='filter'){menu(el,'<small>Filter mail</small>'+['All','Unread','Attachments','Pinned'].map(v=>action('filter-'+v,v,v===filter?'on':'',v===filter?'check':'')).join(''));return}
 if(cmd==='filter'){filter=arg;render();return}
 if(op==='smart'||op==='all'){state.smart=op==='smart';save();render();return}
 if(op==='remote'||op==='remoteArchive'){await searchCloud(op==='remoteArchive'?'Archive':realBox());return}
 if(op==='refresh'||op==='older'){await sync(realBox(),op);return}
 if(op==='settings'){settings();return}
 if(op==='resetSwipes'){
  for(let side of ['left','right'])$('swipe-'+side).value=defaults[side];
  paintChoices();return
 }
 if(op==='applySettings'){await applySettings();return}
 if(op==='account'){account();return}
 if(op==='tryUsername'){$('overlay').hidden=true;await sync('Inbox',op);return}
 if(op==='close'){closeDialog();return}
 if(op==='apple'||op==='icloud'){await api('accountLink',{apple:op==='apple'});return}
 if(op==='login'||op==='reconnect'){await login(op==='reconnect');return}
 if(op==='disconnect'){
  if(await api('disconnect')){resetDomainSession();resetSearch();connected=false;offline=false;liveMailReady=false;connectionIssue=null;inboxTotal=null;$('overlay').hidden=true;render();toast('Disconnected. Your saved mail remains on this Mac.')}
  return
 }
 if(op==='compose'){compose();return}
 if(op==='copies'){$('copies').hidden=!$('copies').hidden;return}
 if(op==='expand'){
  state.wideEditor=!document.body.classList.contains('wide');editorSize(state.wideEditor);save();return
 }
 if(op==='quoteToggle'){showQuote($('quotedText').hidden);return}
 if(op==='closeDraft'){finish();return}
 if(op==='discard'){confirmDiscard(editing.id);return}
 if(cmd==='discardYes'){
  let id=op.slice(11);$('overlay').hidden=true;
  if(editing?.id===id)finish(true);
  else{state.drafts=state.drafts.filter(v=>v.id!==id);save();render()}
  return
 }
 if(op==='attach'){await pickAttachment();return}
 if(cmd==='remove'){attachments.splice(+arg,1);showAttachments();persist();return}
 if(op==='send'){await send();return}
 if(op==='quickarchive'||op==='quickpin'){await change(shown.find(v=>key(v)===el.closest('.row').dataset.key),op.slice(5));return}
 if(!m)return;
 if(['mailFormat','mailImages','retryFormat'].includes(op)){await mailReader.handle(op,m);return}
 if(op==='deleteDraft'){confirmDiscard(m.id);return}
 if(zen.active()&&(op==='next'||op==='prev'))return zen.run(op==='next'?'zenSkip':'zenPrev');
 if(op==='next'||op==='prev'){let item=shown[shown.indexOf(m)+(op==='next'?1:-1)];if(item)select(key(item),true);return}
 if(op==='details'){$('details').hidden=!$('details').hidden;return}
 if(op==='category'){menu(el,'<small>Group this sender under</small>'+categories.map(k=>action('category-'+k,k,category(m)===k?'on':'',groups[k][0])).join('')+action('category-reset','Automatic'));return}
 if(cmd==='category'){let addr=m.fromAddr.toLowerCase();if(arg==='reset')delete state.rules[addr];else state.rules[addr]=arg;collapsed.clear();save();render();return}
 if(['archive','read','pin','restore','trash'].includes(op)){await change(m,op);return}
 if(op==='snooze'){
  if(sleepy(m)){await setSnooze(m, 0);return}
  menu(el,'<small>Snooze</small>'+action('later-1','In an hour')+action('later-2','Tomorrow at 09:00')+action('later-3','Next Monday at 09:00'));return
 }
 if(cmd==='later'){await later(m,+arg);return}
 if(['reply','replyAll','forward','edit'].includes(op)){compose(op,m);return}
 if(cmd==='link'){await api('link',{url:m.links[+arg].url});return}

}
document.addEventListener('click',e=>{
 let el=e.target.closest('[data-do]');
 if(!el||!$('pop').contains(el))$('pop').hidden=true;
 if(e.target===$('overlay'))closeDialog();
 if(!el||!loaded||!$('overlay').hidden&&!$('overlay').contains(el))return;
 if($('pop').contains(el))$('pop').hidden=true;
 if($('toast').contains(el))$('toast').hidden=true;
 run(el.dataset.do,el).catch(fail)
});
$('search').addEventListener('input',()=>{if(activeSend)return;zen.stop(false);selection.clear();if(editing)finish();resetSearch();selected='';$('list').scrollTop=0;render()});
$('composer').addEventListener('input',()=>{clearTimeout(savingTimer);$('draftStatus').textContent='Saving…';savingTimer=setTimeout(persist,280)});
window.addEventListener('resize',()=>$('pop').hidden=true);
function shortcut(k){
 if(!loaded||activeSend)return;
 if(!$('overlay').hidden&&k!==',')return;
 if(k==='n')compose();
 if(k==='k'||k==='f'){showMail();if(editing)finish();$('search').focus();$('search').select()}
 if(k==='r'&&$('organizer').hidden)run('refresh').catch(fail);
 if(k===',')settings()
}
document.addEventListener('keydown',e=>{
 if(!loaded||activeSend)return;
 if(!$('organizer').hidden&&$('overlay').hidden){if(e.key==='Escape'&&fileShelf.visible())showMail();return}
 if(e.key==='Enter'&&e.target.matches('a[role=link]')){e.target.click();return}
 if(e.key==='Escape'){
  if(!$('overlay').hidden)closeDialog();
  else if(!$('pop').hidden)$('pop').hidden=true;
  else if(editing)finish();
  else if(zen.active())zen.stop();
  else if(query()||document.activeElement===$('search')){$('search').value='';$('search').blur();resetSearch();render()}
  return
 }
 if(!$('overlay').hidden)return;
 if(e.metaKey&&e.key==='Enter'&&editing){e.preventDefault();send().catch(fail);return}
 if(editing||e.target.matches('input, textarea, select')||e.altKey||e.metaKey||e.ctrlKey)return;
 if(e.key==='/'){e.preventDefault();shortcut('k');return}
 let op={j:'next',k:'prev',ArrowUp:'prev',ArrowDown:'next',r:'reply',f:'forward',e:'archive',u:'read',p:'pin',c:'compose'}[e.key];
 if(op){e.preventDefault();run(op).catch(fail)}
});
async function boot(){
 const {connected:configured,usernameMode:mode,reconnectMode:repair,...data}=await api('boot');
 connected=!!configured;reconnectMode=!!repair;rememberUsername({usernameMode:mode});
 Object.assign(state,data);state.pins={...(state.pins||{})};state.rows.forEach(migratePin);state.pages=Object.assign(Object.create(null),state.pages);
 // Drop cached metadata that an older app might have indexed as ordinary mail.
 state.rows=state.rows.filter(m=>m.box?.toLowerCase()!=='buddha mail decisions');
 domainGate.initialize(state);
 applyTheme(state.theme);loaded=true;render();
 if(connected){sync('Inbox','',true);syncDomains()}
 else if(reconnectMode)login(true);
 else if(!state.rows.length)account();
 setInterval(()=>{if(!document.hidden)resumeMailbox(true)},30000);
 window.addEventListener('online',()=>{resumeMailbox(true);resumeSenderSync(true)});
 window.addEventListener('focus',()=>{resumeMailbox();resumeSenderSync()});
 document.addEventListener('visibilitychange',()=>{
  if(document.hidden)stopDomainTimer();
  else {resumeMailbox();resumeSenderSync()}
 });
 setInterval(()=>{
  const expired = Object.keys(state.snooze).filter(k => state.snooze[k] <= Date.now());
  if(expired.length) {
   expired.forEach(k => delete state.snooze[k]);
   save();
  }
  if(expired.length || (nextSnoozeWake && nextSnoozeWake <= Date.now())) render(false);
 }, 5000)
}
async function openMailbox(){
 const view=$('reader');
 view.innerHTML=empty('cloud','Opening your mailbox…');
 try{await boot()}catch(e){
  view.innerHTML=empty('cloud','Mailbox locked',e.message);
  const retry=document.createElement('button');
  retry.className='primary';retry.textContent='Unlock mailbox';
  retry.addEventListener('click',openMailbox,{once:true});
  view.querySelector('.empty').append(retry)
 }
}
window.addEventListener('DOMContentLoaded',openMailbox,{once:true});
